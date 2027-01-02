# shellcheck shell=bash
# lease.sh — 統括と委譲子の「誰か」を、こちらで作る lease の記録で持つ（#577 PR-1・source 専用）
#
# 設計の正本は projects/orchestration-engine/docs/discussions/2026-11-06-discussion-577-record-identity-key.md
# （DJ-1〜DJ-20）と、同じ木の decision の案（D1〜D19）である。この lib はその記録の読み書きだけを持つ。
# 書く側（oe-delegate・oe-register・oe-lease）は PR-2 で、統括の交代（oe-handoff）と oe-vitals は PR-4 でこの lib を使う。
# 送る側（oe-send など）と観測する側（oe-tree など）は PR-3 と PR-5 で切り替える。
#
# 言葉:
#   lease       人が入れ替わっても続く持ち場（統括の lease・委譲1件の lease）。ID は lease_id（ULID 風）。
#   generation  その lease に座った1つの会話。交代（advance）でだけ進む。resume では進まない。
#   binding     generation と、いまその会話を動かしているプロセス（pid・開始時刻・コマンド名）の結び付き。
#   epoch       binding・generation・親が変わるたびに1つ増える番号。compare-and-swap で比べる。
#
# 記録の形（1つのファイルの中の2つの表・owner の答え Q73）:
#   ~/.claude/state/oe-lease/<lease_id>.json
#   { format, lease_id, kind, label, workspace, parent_lease_id, state, created_at, closed_at, epoch,
#     current_generation, generations: [ { generation, state, started_at, retired_at, successor,
#                                          session_ids: [...], binding: { pid, started, comm, bound_at } | null,
#                                          rebinds: [ { pid, started, comm, bound_at, replaced_at } ]（任意）,
#                                          retire_declaration: { declared_at, expires_at, pid, started, handoff }（任意）,
#                                          inherited_claim_sha256（任意） } ] }
#   rebinds は、同じ generation の中で binding を別のプロセスに更新したときに、更新する前の binding を
#   更新と同じ1回の書き込みで足していく並びである（#355・復帰の verb が、更新したあとに止まっても
#   前の binding を引けるようにするため）。更新が無ければ項目ごと無い。
#   supervisor_name（任意・#671）は、統括の lease に付けた統括の名前である。名前の無い統括の lease は項目ごと無い。
#   名前の決まりは lib/supervisor-dir.sh、同じワークスペースの開いた統括の lease のあいだで名前を重ねない。
#   retire_declaration（任意・#710）は退任の申告で、下の「退任の申告」の節の関数が書き・消し・読む。
#   inherited_claim_sha256（任意・#495）は、その generation が初めて prepare を実行したときの、引き継ぎ文書の自己申告の節の
#   sha256（小文字の16進64桁）である。後継の retire が、いまの節と同じなら前任が申告を書いていないと読む。空の文字列は、
#   この仕組みの無いバージョンで prepare を実行してあった generation で、もう一度実行した印で、いまの節が引き継いだものか分からない。
#   控え直さず、比べもしない。
#   型は schemas/oe-lease.schema.json、検査は scripts/validate-lease.sh。
#
# 書き込みの決まり（DJ-5・owner の答え Q72）:
#   - 書き込みは lease ごとのロックの中で行い、epoch を比べてから書く。epoch が効くのは lease の記録への
#     書き込みだけで、古い generation の送信やファイルの編集を止める fencing は入れない。
#   - binding を更新してよいのは、前の binding が無いか、更新する側が前の binding のプロセスそのものか、
#     前の binding のプロセスが生きていないと機械で確かめられたときだけ。生きているか分からなければ断る。
#   - session_id を正本に登録するのは本人だけで、自分の pid と開始時刻が binding と一致するときに限る（DJ-18）。
#     1つの session_id は開いた lease の1か所にしか入れない。この確認は、すべての lease に共通の1つの
#     ロックの中で行う（lease ごとのロックでは、別々の lease への同時の登録を防げない）。
#   - Codex は最初の会話を同じ generation の復帰と報告に使う（#653）。Claude の /clear 後の追加登録とは扱いが異なる。
#   - 保証するのは「正本の binding が1つになる」までである。同じ会話の2つ目のプロセスが起きること自体は防がない。
#
# 置き場の env: OE_LEASE_DIR（既定 ~/.claude/state/oe-lease）
# 退任の申告の期限の env: OE_LEASE_DECLARATION_TTL_SEC（秒・既定 7200・#710）
# 差し替え用の環境変数（テスト用）: OE_LEASE_NOW_ISO・OE_LEASE_NOW_EPOCH・OE_LEASE_LOCK_RETRY・OE_LEASE_LOCK_STALE_MIN
#   OE_LEASE_NOW_EPOCH は、置き場が既定（HOME の下）のときは効かない（#710。本物の環境に残っても、退任の申告の期限と
#   gc は実際の時刻で決まる）。既定かは、いまの置き場が、読み込んだときに既定として選んだ置き場か、いまの HOME の下の
#   既定と同じディレクトリか（末尾の / や symlink の別表記も同じと読む）で決める。
#
# 戻り値の決まり（関数に共通）:
#   0 成功 / 1 対象が無い・何もしなかった / 2 呼び方の誤り・前提の不足 / 3 epoch が合わない（取り合いに負けた）
#   4 ロックが取れない / 5 更新を断った（前の binding が生きている・分からない・本人でない）
#   6 エージェント名が無効か、Codex の会話 ID が lease と不一致 / 7 lease が閉じている・generation が退任している / 8 session_id がほかの lease にある
#   11 統括の名前が使えない（同じワークスペースの開いた統括の lease が同じ名前を持つ・名前のフォルダが予約している・#671）
#   12 有効な退任の申告が無い・退任の申告の引き継ぎ文書が渡されたパスと違う（oe_lease_advance の planned・#710）
#      oe_lease_set_supervisor_name では、有効な退任の申告がある（交代の途中・#727）
#   13 その lease の統括の名前の付け替えが走っている（付け替えの記録の横のロックをほかのプロセスが持っている・#727）
#   14 引き継ぎ文書の置き場が使えない（ほかの統括のフォルダ・閉じた置き場の閉じた名前・付け替えの途中の置き場の
#      移すファイル。oe_lease_declare_retire・#727）
#
# 付け替えの記録（#727・lib/supervisor-dir.sh の oe_supervisor_rename_journal）:
#   在る lease を書き換える関数（oe_lease_create を除く _oe_lease_write の呼び手すべて）は、lease のロックの中で、その lease の
#   付け替えの記録があれば記録の横のロックを待たずに試し、取れなければ書かずに 13 を返す（_oe_lease_rename_guard）。
#   付け替えが lease を書く mv を起こした直後に付け替えの bash だけが落ちると、lease のロック（mkdir と pid）は引き取られうるが、
#   mv は記録の横のロックの fd を受け継いでいるので、mv が終わるまで試しは失敗する。記録が無ければ何も変わらない。

_OE_LEASE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=supervisor-dir.sh
. "$_OE_LEASE_LIB_DIR/supervisor-dir.sh"
# shellcheck source=session.sh
. "$_OE_LEASE_LIB_DIR/session.sh"
# shellcheck source=tmux-pane-identity.sh
. "$_OE_LEASE_LIB_DIR/tmux-pane-identity.sh"
# shellcheck source=heartbeat-resolve.sh
. "$_OE_LEASE_LIB_DIR/heartbeat-resolve.sh"
# shellcheck source=agent.sh
. "$_OE_LEASE_LIB_DIR/agent.sh"

declare -F _oe_home_usable >/dev/null 2>&1 || _oe_home_usable() { case "${HOME:-}" in /|//) return 1;; /*) return 0;; *) return 1;; esac; }
_OE_LEASE_DIR_DEFAULT="${_OE_LEASE_DIR_DEFAULT:-}"   # 読み込んだときに既定として選んだ置き場（選んでいなければ空）
if   [ -n "${OE_LEASE_DIR+x}" ]; then :
elif _oe_home_usable; then OE_LEASE_DIR="${HOME}/.claude/state/oe-lease"; _OE_LEASE_DIR_DEFAULT="$OE_LEASE_DIR"
else                       OE_LEASE_DIR=""
fi

_oe_lease_now_iso()   { printf '%s' "${OE_LEASE_NOW_ISO:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"; }
# 2つの置き場が同じディレクトリなら 0（末尾の / を落とした文字列が同じか、どちらもあって `-ef` で同じ）。
_oe_lease_same_dir() {
  local a="${1:-}" b="${2:-}"
  [ -n "$a" ] && [ -n "$b" ] || return 1
  while [ "${a%/}" != "$a" ] && [ "$a" != / ]; do a="${a%/}"; done
  while [ "${b%/}" != "$b" ] && [ "$b" != / ]; do b="${b%/}"; done
  [ "$a" = "$b" ] && return 0
  [ -d "$a" ] && [ -d "$b" ] && [ "$a" -ef "$b" ]
}
# 置き場が既定（HOME の下）かを見る（#710・実装SO の指摘）。いまの置き場が、読み込んだときに既定として選んだ置き場か、
# いまの HOME の下の既定と同じディレクトリなら 0。読み込んだあとで HOME だけを変えても既定と読み、置き場を別の
# ディレクトリに変えれば既定と読まない。
_oe_lease_dir_is_default() {
  _oe_lease_same_dir "${OE_LEASE_DIR:-}" "${_OE_LEASE_DIR_DEFAULT:-}" && return 0
  _oe_lease_same_dir "${OE_LEASE_DIR:-}" "${HOME:-}/.claude/state/oe-lease"
}
_oe_lease_now_epoch() {
  if [ -n "${OE_LEASE_NOW_EPOCH:-}" ] && [ -n "$OE_LEASE_DIR" ] && ! _oe_lease_dir_is_default; then
    printf '%s' "$OE_LEASE_NOW_EPOCH"
  else
    printf '%s' "$(date +%s)"
  fi
}

_oe_lease_valid_id() { case "${1:-}" in *[!0-9A-HJKMNP-TV-Z]*|'') return 1 ;; esac; [ "${#1}" -eq 26 ]; }

_oe_lease_file() { printf '%s/%s.json' "$OE_LEASE_DIR" "$1"; }

_oe_lease_ready() {
  [ -n "$OE_LEASE_DIR" ] || { echo "oe-lease: 置き場が決まりません（HOME 未設定・OE_LEASE_DIR も未指定）" >&2; return 2; }
  command -v jq >/dev/null 2>&1 || { echo "oe-lease: jq is required" >&2; return 2; }
  mkdir -p "$OE_LEASE_DIR" 2>/dev/null || { echo "oe-lease: cannot create ${OE_LEASE_DIR}" >&2; return 2; }
}

# --- ロック ---
# mkdir は原子的なので、取れた1つだけが書き手になる。置き去りのロック（持ち主が死んだ・pid を書く前に落ちた）は
# 引き取って消すが、**生きたロックを一時的にでも動かさない**（Copilot の指摘・PR #580）。引き取りは
# 「引き取りのロック」（<lock>.reclaim）を持つ1人だけが行い、その中で持ち主が死んでいることを確かめ直してから
# 消す。引き取る人は1人なので、確かめ直してから消すまでのあいだにロックの持ち主が替わることはない
# （替えられるのは持ち主の unlock だけで、持ち主は死んでいる）。ループは1回ごとに必ず再試行の数を増やし、
# 引き取りに失敗したときも上限で 4 を返す。
_oe_lease_lock_is_stale() {
  local lock="$1" owner
  owner="$(cat "${lock}/pid" 2>/dev/null)" || owner=""
  if [ -n "$owner" ]; then
    ! kill -0 "$owner" 2>/dev/null
  else
    [ -d "$lock" ] && [ -n "$(find "$lock" -maxdepth 0 -mmin "+${OE_LEASE_LOCK_STALE_MIN:-10}" 2>/dev/null)" ]
  fi
}

_oe_lease_lock() {
  local lock="$1" i=0 rl="${1}.reclaim"
  while ! mkdir "$lock" 2>/dev/null; do
    if _oe_lease_lock_is_stale "$lock"; then
      # 引き取りのロック自体が置き去りなら（引き取る人が途中で落ちた）、古さで片づける。
      if [ -d "$rl" ] && [ -n "$(find "$rl" -maxdepth 0 -mmin "+${OE_LEASE_LOCK_STALE_MIN:-10}" 2>/dev/null)" ]; then
        rmdir "$rl" 2>/dev/null || true
      fi
      if mkdir "$rl" 2>/dev/null; then
        if _oe_lease_lock_is_stale "$lock"; then rm -rf "$lock" 2>/dev/null || true; fi
        rmdir "$rl" 2>/dev/null || true
      fi
    fi
    i=$((i + 1))
    [ "$i" -lt "${OE_LEASE_LOCK_RETRY:-50}" ] || return 4
    sleep 0.1 2>/dev/null || sleep 1
  done
  printf '%s' "$$" > "${lock}/pid" 2>/dev/null || true
  return 0
}
_oe_lease_unlock() { rm -f "${1}/pid" 2>/dev/null; rmdir "$1" 2>/dev/null || true; }

# 書き換えを、同じディレクトリの一時ファイルへ書いてから mv で被せる（途中で落ちても半端なファイルを残さない）。
_oe_lease_write() {
  local file="$1" json="$2" tmp
  tmp="${file}.tmp.$$"
  ( umask 077; printf '%s\n' "$json" > "$tmp" ) || { rm -f "$tmp" 2>/dev/null; return 2; }
  jq -e . "$tmp" >/dev/null 2>&1 || { rm -f "$tmp" 2>/dev/null; return 2; }
  if oe_rename_pause_on lease-mv; then
    # 試験用の差し替え（#727）: mv を、止める点で待つ子のプロセスの中で起こす。本体のシェルを SIGKILL しても、子が書き終える
    # までロック（子が受け継いだ fd）が残る形と、残った mv があとで動く形を作る。置き場が既定のときは効かない。
    sh -c 'f="$1"; : > "$f.at.lease-mv"; i=0; while [ ! -e "$f" ] && [ "$i" -lt 1200 ]; do sleep 0.05; i=$((i + 1)); done; exec mv -f "$2" "$3"' \
      sh "$OE_SUPERVISOR_RENAME_PAUSE_FILE" "$tmp" "$file" || { rm -f "$tmp" 2>/dev/null; return 2; }
    return 0
  fi
  mv -f "$tmp" "$file" || { rm -f "$tmp" 2>/dev/null; return 2; }
}

# _oe_lease_rename_guard <lease_id> <読んだ記録> — lease のロックの中で呼ぶ（#727）。
#   その lease の付け替えの記録があり、付け替えが走っていれば（記録の横のロックが取れない）13、確かめられなければ 2、
#   それ以外は 0。記録が無ければファイルが在るかを1回見るだけで、新しいツールを使わない。
#   この関数を呼ぶ verb が記録の横のロックを持っていれば（持っている印がこの lease）、その fd で試し直すので自分に阻まれない。
_oe_lease_rename_guard() {
  local id="$1" ws jf rc=0
  ws="$(printf '%s' "${2:-}" | jq -r '.workspace // ""' 2>/dev/null)" || ws=""
  [ -n "$ws" ] || return 0
  jf="$(oe_supervisor_rename_journal path "$ws" "$id" 2>/dev/null)" || return 0
  if [ ! -e "$jf" ] && [ ! -L "$jf" ]; then return 0; fi
  oe_rename_jlock_free "$ws" "$id" || rc=$?
  case "$rc" in 0) return 0 ;; 75) return 13 ;; *) return 2 ;; esac
}

# --- 作る ---
# oe_lease_create <kind> <label> <workspace> <parent_lease_id> [<generation>] [<agent>] [<supervisor_name>]
#   新しい lease を作って lease_id を出す。generation は既定 1（統括の lease は、いまの代の番号から始めてよい）。
#   agent（#562）は claude か codex。無ければ項目ごと書かない（読む側は無い記録を claude と読む）。
#   supervisor_name（#671）は統括の lease にだけ付けられる。無ければ項目ごと書かない（名前の無い統括）。
#   名前が重ならないかはこの関数では見ない（oe_lease_name_check と oe_lease_names_lock を呼ぶ側が使う）。
#   名前の無い統括の lease は、名前が要るワークスペース（oe_lease_name_required）では作らずに rc 11 を返し、理由と目的ごとに
#   実行するコマンドを stderr に出す（#727・DJ-1）。判定から作成までを名前のロックの中で行うため、統括の lease を作る呼び手は、名前の
#   有無によらず oe_lease_names_lock を取ってから呼ぶ（bin/oe-lease の create と adopt）。
#   rc: 0 作った / 2 呼び方の誤り・前提の不足 / 11 名前が要るワークスペースで名前が無い
oe_lease_create() {
  local kind="${1:-}" label="${2:-}" ws="${3:-}" parent="${4:-}" gen="${5:-1}" agent="${6:-}" sname="${7:-}" id file now
  case "$kind" in supervisor|delegation) ;; *) echo "oe_lease_create: kind must be supervisor|delegation" >&2; return 2 ;; esac
  case "$gen" in ''|*[!0-9]*|0) echo "oe_lease_create: generation must be a positive integer" >&2; return 2 ;; esac
  if [ -n "$parent" ] && ! _oe_lease_valid_id "$parent"; then echo "oe_lease_create: bad parent_lease_id" >&2; return 2; fi
  case "$agent" in ''|claude|codex) ;; *) echo "oe_lease_create: agent must be claude|codex" >&2; return 2 ;; esac
  if [ -n "$sname" ]; then
    [ "$kind" = "supervisor" ] || { echo "oe_lease_create: supervisor_name は統括の lease にだけ付けられます" >&2; return 2; }
    oe_supervisor_name_valid "$sname" || return 2
  fi
  _oe_lease_ready || return 2
  if [ "$kind" = "supervisor" ] && [ -z "$sname" ]; then
    local why
    if why="$(oe_lease_name_required "$ws")"; then
      oe_lease_name_required_text "$ws" "$why" >&2
      return 11
    fi
  fi
  id="$(oe_generate_session_id)" || return 2
  file="$(_oe_lease_file "$id")"
  [ ! -e "$file" ] || return 2
  now="$(_oe_lease_now_iso)"
  _oe_lease_write "$file" "$(jq -cn --arg id "$id" --arg kind "$kind" --arg label "$label" --arg ws "$ws" \
      --arg parent "$parent" --arg now "$now" --argjson gen "$gen" --arg agent "$agent" --arg sname "$sname" '
    { format: 1, lease_id: $id, kind: $kind, label: $label, workspace: $ws, parent_lease_id: $parent,
      state: "open", created_at: $now, closed_at: "", epoch: 0, current_generation: $gen,
      generations: [ { generation: $gen, state: "active", started_at: $now, retired_at: "", successor: null,
                       session_ids: [], binding: null } ] }
    + (if $agent != "" then {agent: $agent} else {} end)
    + (if $sname != "" then {supervisor_name: $sname} else {} end)')" || return 2
  printf '%s\n' "$id"
}

oe_lease_get() {
  local id="${1:-}" file
  _oe_lease_valid_id "$id" || return 2
  [ -n "$OE_LEASE_DIR" ] || return 2
  file="$(_oe_lease_file "$id")"
  [ -f "$file" ] || return 1
  cat "$file"
}

oe_lease_epoch() { oe_lease_get "${1:-}" | jq -r '.epoch'; }

# --- binding を書く・更新する ---
# oe_lease_bind <lease_id> <expect_epoch> <pid> <started> <comm>
#   いまの generation の binding を書く。同じ pid と開始時刻なら何もせず 0 を返す（epoch も増やさない）。
oe_lease_bind() {
  local id="${1:-}" expect="${2:-}" pid="${3:-}" started="${4:-}" comm="${5:-}" file lock rc=0 cur cur_epoch gen old_pid old_started st now
  _oe_lease_valid_id "$id" || return 2
  case "$expect" in ''|*[!0-9]*) return 2 ;; esac
  case "$pid" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$started" ] || return 2
  comm="${comm##*/}"   # 記録に残す値も basename にそろえる（schema と validate-lease の完全一致・Copilot の指摘）
  oe_agent_comm_allowed "$comm" || return 6   # 許す名前の集合（claude・codex・basename の完全一致・#562 DJ-5）
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  lock="${file}.lock"
  _oe_lease_lock "$lock" || return 4
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  if [ "$rc" -eq 0 ]; then
    cur_epoch="$(printf '%s' "$cur" | jq -r '.epoch')"
    if [ "$(printf '%s' "$cur" | jq -r '.state')" != "open" ]; then rc=7
    elif [ "$cur_epoch" != "$expect" ]; then rc=3
    else
      gen="$(printf '%s' "$cur" | jq -r '.current_generation')"
      if [ "$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | .state')" != "active" ]; then rc=7
      else
        old_pid="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.pid // "") | tostring')"
        old_started="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.started // "")')"
        started="$(_oe_tpi_norm "$started")"
        if [ -n "$old_pid" ] && [ "$old_pid" = "$pid" ] && [ "$(_oe_tpi_norm "$old_started")" = "$started" ]; then
          rc=0   # 本人がもう一度書く。何も変えない。
        else
          if [ -n "$old_pid" ]; then
            st="$(oe_tpi_proc_state "$old_pid" "$old_started")"
            [ "$st" = "dead" ] || rc=5
          fi
          if [ "$rc" -eq 0 ]; then
            now="$(_oe_lease_now_iso)"
            _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c --argjson g "$gen" --argjson pid "$pid" \
                --arg st "$started" --arg comm "$comm" --arg now "$now" '
              .epoch += 1
              | .generations |= map(if .generation == $g
                  then (if .binding != null then .rebinds = ((.rebinds // []) + [.binding + { replaced_at: $now }]) else . end)
                       | .binding = { pid: $pid, started: $st, comm: $comm, bound_at: $now } else . end)')" || rc=2
          fi
        fi
      fi
    fi
  fi
  _oe_lease_unlock "$lock"
  return "$rc"
}

# --- session_id を登録する（本人だけ・すべての lease に共通のロックの中で） ---
# oe_lease_register_session <lease_id> <session_id> <pid> <started>
oe_lease_register_session() {
  local id="${1:-}" sid="${2:-}" pid="${3:-}" started="${4:-}" file glock lock rc=0 cur gen bpid bst f other
  _oe_lease_valid_id "$id" || return 2
  case "$sid" in ''|*[!A-Za-z0-9._-]*) return 2 ;; esac
  case "$pid" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$started" ] || return 2
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  glock="${OE_LEASE_DIR}/.sessions.lock"; lock="${file}.lock"
  _oe_lease_lock "$glock" || return 4
  if ! _oe_lease_lock "$lock"; then _oe_lease_unlock "$glock"; return 4; fi
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  if [ "$rc" -eq 0 ]; then
    gen="$(printf '%s' "$cur" | jq -r '.current_generation')"
    bpid="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.pid // "") | tostring')"
    bst="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.started // "")')"
    if [ "$(printf '%s' "$cur" | jq -r '.state')" != "open" ]; then rc=7
    elif [ "$bpid" != "$pid" ] || [ "$(_oe_tpi_norm "$bst")" != "$(_oe_tpi_norm "$started")" ]; then rc=5
    else
      for f in "$OE_LEASE_DIR"/*.json; do
        [ -f "$f" ] || continue
        [ "$f" != "$file" ] || continue
        other="$(jq -r --arg s "$sid" 'select(.state=="open") | select(any(.generations[]; (.session_ids // []) | index($s))) | .lease_id' "$f" 2>/dev/null)"
        if [ -n "$other" ]; then rc=8; break; fi
      done
      if [ "$rc" -eq 0 ]; then
        if printf '%s' "$cur" | jq -e --argjson g "$gen" --arg s "$sid" 'any(.generations[]; .generation==$g and ((.session_ids // []) | index($s)))' >/dev/null; then
          rc=0  # もう入っている
        elif printf '%s' "$cur" | jq -e --arg s "$sid" 'any(.generations[]; (.session_ids // []) | index($s))' >/dev/null; then
          rc=8  # 同じ lease の別の generation（退任した代など）に入っている。2か所に入れない
        else
          _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c --argjson g "$gen" --arg s "$sid" '
            .generations |= map(if .generation == $g then .session_ids += [$s] else . end)')" || rc=2
        fi
      fi
    fi
  fi
  _oe_lease_unlock "$lock"; _oe_lease_unlock "$glock"
  return "$rc"
}

# Codex の今の generation に ID があれば、その会話だけが引き継げる。
# 初回登録の呼び出し元だけ allow-empty を渡す。親への報告には登録済みの ID を求める。
oe_lease_codex_session_matches() {
  printf '%s' "$1" | jq -e --arg sid "$2" --arg mode "${3:-}" '
    .current_generation as $g
    | any(.generations[]; .generation == $g and
        ((.session_ids // []) | ($mode == "allow-empty" and length == 0) or index($sid) != null))
  ' >/dev/null
}

# --- 本人が binding と session_id を一緒に取る（bind の verb と create --root が使う） ---
# oe_lease_claim <lease_id> <expect_epoch> <pid> <started> <comm> <session_id>
#   binding の更新（oe_lease_bind と同じ決まり）と session_id の登録（oe_lease_register_session と同じ決まり）を、
#   すべての lease に共通のロック → lease のロックの中で確かめてから、1回の書き込みで行う。session_id がほかの
#   開いた lease か、同じ lease の別の generation にあれば、binding も変えずに 8 で止まる（実装SO の指摘）。
#   別のプロセスへ更新するときは、更新する前の binding を同じ書き込みで rebinds に足す（#355）。
oe_lease_claim() {
  local id="${1:-}" expect="${2:-}" pid="${3:-}" started="${4:-}" comm="${5:-}" sid="${6:-}" file glock lock rc=0 cur gen old_pid old_started f other self=0 now
  _oe_lease_valid_id "$id" || return 2
  case "$expect" in ''|*[!0-9]*) return 2 ;; esac
  case "$pid" in ''|*[!0-9]*) return 2 ;; esac
  case "$sid" in ''|*[!A-Za-z0-9._-]*) return 2 ;; esac
  [ -n "$started" ] || return 2
  comm="${comm##*/}"   # 記録に残す値も basename にそろえる（schema と validate-lease の完全一致・Copilot の指摘）
  oe_agent_comm_allowed "$comm" || return 6   # 許す名前の集合（claude・codex・basename の完全一致・#562 DJ-5）
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  glock="${OE_LEASE_DIR}/.sessions.lock"; lock="${file}.lock"
  _oe_lease_lock "$glock" || return 4
  if ! _oe_lease_lock "$lock"; then _oe_lease_unlock "$glock"; return 4; fi
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  started="$(_oe_tpi_norm "$started")"
  if [ "$rc" -eq 0 ]; then
    gen="$(printf '%s' "$cur" | jq -r '.current_generation')"
    if [ "$(printf '%s' "$cur" | jq -r '.state')" != "open" ]; then rc=7
    elif [ "$(printf '%s' "$cur" | jq -r '.epoch')" != "$expect" ]; then rc=3
    elif [ "$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | .state')" != "active" ]; then rc=7
    fi
  fi
  if [ "$rc" -eq 0 ] && [ "$comm" = "codex" ] && ! oe_lease_codex_session_matches "$cur" "$sid" allow-empty; then
    rc=6
  fi
  if [ "$rc" -eq 0 ]; then
    for f in "$OE_LEASE_DIR"/*.json; do
      [ -f "$f" ] || continue
      [ "$f" != "$file" ] || continue
      other="$(jq -r --arg s "$sid" 'select(.state=="open") | select(any(.generations[]; (.session_ids // []) | index($s))) | .lease_id' "$f" 2>/dev/null)"
      if [ -n "$other" ]; then rc=8; break; fi
    done
  fi
  if [ "$rc" -eq 0 ] && printf '%s' "$cur" | jq -e --argjson g "$gen" --arg s "$sid" 'any(.generations[]; .generation != $g and ((.session_ids // []) | index($s)))' >/dev/null; then
    rc=8
  fi
  if [ "$rc" -eq 0 ]; then
    old_pid="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.pid // "") | tostring')"
    old_started="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.started // "")')"
    if [ -n "$old_pid" ] && [ "$old_pid" = "$pid" ] && [ "$(_oe_tpi_norm "$old_started")" = "$started" ]; then self=1
    elif [ -n "$old_pid" ] && [ "$(oe_tpi_proc_state "$old_pid" "$old_started")" != "dead" ]; then rc=5
    fi
  fi
  if [ "$rc" -eq 0 ]; then
    now="$(_oe_lease_now_iso)"
    _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c --argjson g "$gen" --argjson pid "$pid" --arg st "$started" \
        --arg comm "$comm" --arg now "$now" --arg s "$sid" --argjson self "$self" '
      (if $self == 1 then . else .epoch += 1 end)
      | (if $comm == "codex" and .agent == null then .agent = "codex" else . end)
      | .generations |= map(if .generation == $g then
          (if $self == 1 then .
           else (if .binding != null then .rebinds = ((.rebinds // []) + [.binding + { replaced_at: $now }]) else . end)
                | .binding = { pid: $pid, started: $st, comm: $comm, bound_at: $now } end)
          | (if ((.session_ids // []) | index($s)) then . else .session_ids += [$s] end)
        else . end)')" || rc=2
  fi
  _oe_lease_unlock "$lock"; _oe_lease_unlock "$glock"
  return "$rc"
}

# --- generation を進める（交代） ---
# oe_lease_advance <lease_id> <expect_epoch> <planned|recover> <pid> <started> <comm> [<handoff>]
#   planned: 前の generation が退任を申告した（計画的な交代・#710 から lib が確かめる）。<handoff> は take が使う
#            引き継ぎ文書を正規化した絶対パスで、planned では必須。ロックの中で、いまの generation に有効な退任の申告が
#            あり、その handoff が <handoff> と同じであることを oe_lease_declaration_state で確かめてから進める。
#            外れたら何も書かずに 12 を返す。
#   recover: 前の generation の binding のプロセスが生きていないと機械で確かめられたときだけ進める（<handoff> は使わない）。
#   進めたら新しい generation の番号を出す。前の generation の退任の申告は、進めたあとも記録として残す。
oe_lease_advance() {
  local id="${1:-}" expect="${2:-}" mode="${3:-}" pid="${4:-}" started="${5:-}" comm="${6:-}" handoff="${7:-}" file lock rc=0 cur gen next old_pid old_started now
  _oe_lease_valid_id "$id" || return 2
  case "$expect" in ''|*[!0-9]*) return 2 ;; esac
  case "$mode" in planned|recover) ;; *) return 2 ;; esac
  case "$pid" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$started" ] || return 2
  if [ "$mode" = "planned" ]; then case "$handoff" in /*) ;; *) return 2 ;; esac; fi
  comm="${comm##*/}"   # 記録に残す値も basename にそろえる（schema と validate-lease の完全一致・Copilot の指摘）
  oe_agent_comm_allowed "$comm" || return 6   # 許す名前の集合（claude・codex・basename の完全一致・#562 DJ-5）
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  lock="${file}.lock"
  _oe_lease_lock "$lock" || return 4
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  if [ "$rc" -eq 0 ]; then
    if [ "$(printf '%s' "$cur" | jq -r '.state')" != "open" ]; then rc=7
    elif [ "$(printf '%s' "$cur" | jq -r '.epoch')" != "$expect" ]; then rc=3
    else
      gen="$(printf '%s' "$cur" | jq -r '.current_generation')"; next=$((gen + 1))
      if [ "$mode" = "planned" ]; then
        oe_lease_declaration_state "$cur" "$handoff" >/dev/null || rc=12
      fi
      if [ "$mode" = "recover" ]; then
        old_pid="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.pid // "") | tostring')"
        old_started="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.started // "")')"
        if [ -z "$old_pid" ] || [ "$(oe_tpi_proc_state "$old_pid" "$old_started")" != "dead" ]; then rc=5; fi
      fi
      if [ "$rc" -eq 0 ]; then
        now="$(_oe_lease_now_iso)"
        _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c --argjson g "$gen" --argjson n "$next" --argjson pid "$pid" \
            --arg st "$(_oe_tpi_norm "$started")" --arg comm "$comm" --arg now "$now" '
          .epoch += 1 | .current_generation = $n
          | .generations |= map(if .generation == $g then .state = "retired" | .retired_at = $now | .successor = $n else . end)
          | .generations += [ { generation: $n, state: "active", started_at: $now, retired_at: "", successor: null,
                                session_ids: [], binding: { pid: $pid, started: $st, comm: $comm, bound_at: $now } } ]')" || rc=2
        [ "$rc" -ne 0 ] || printf '%s\n' "$next"
      fi
    fi
  fi
  _oe_lease_unlock "$lock"
  return "$rc"
}

# --- 退任の申告（#710） ---
# 退任の申告は、前任が「この generation で交代のために席を空ける」と、いまの generation の項目に書く記録である
# （retire_declaration: { declared_at, expires_at, pid, started, handoff }）。書くのは prepare の最後のステップで、書けるのは
# いまの generation の binding 本人だけである。書いても消しても epoch は増やさない（epoch は binding・generation・親が
# 変わるたびに増える番号で、退任の申告はそのどれでもない。どの書き手もロックの中で記録を読み直してから全体を書くので、
# epoch を増やさなくても退任の申告がほかの書き込みに消されることはない）。
# 有効かを決める規則は oe_lease_declaration_state の1か所に置き、take が確かめるときと oe_lease_advance の planned の両方が使う。
# 時刻は書く側も比べる側も _oe_lease_now_epoch から計算し、ISO 8601 との行き来は jq の todate と fromdateiso8601 で行う。
OE_LEASE_DECLARATION_TTL_DEFAULT=7200

# oe_lease_declaration_ttl — 退任の申告の期限の長さ（秒）を出す。OE_LEASE_DECLARATION_TTL_SEC（空なら既定の 7200）が
#   正の整数でなければ何も出さずに rc 2。先頭の 0 は落とす。
oe_lease_declaration_ttl() {
  local t="${OE_LEASE_DECLARATION_TTL_SEC:-$OE_LEASE_DECLARATION_TTL_DEFAULT}"
  case "$t" in *[!0-9]*) return 2 ;; esac
  t="${t#"${t%%[!0]*}"}"
  [ -n "$t" ] || return 2
  printf '%s\n' "$t"
}

# oe_lease_declaration_state <record_json> [<handoff>]
#   記録のいまの generation の退任の申告が有効かを1語で出す。rc 0 は valid のときだけ、ほかは rc 1。
#   not-open（lease が閉じている・統括の lease でない）/ not-active（いまの generation が active でない）/ none（申告が無い）
#   / malformed（形が読めない）/ rebound（申告の binding がいまの binding と違う）/ future（declared_at が今より先）
#   / expired（今が expires_at 以降）/ handoff-mismatch（<handoff> を渡したとき、申告の handoff が文字列で違う）/ valid
oe_lease_declaration_state() {
  local rec="${1:-}" want="${2:-}" now out
  now="$(_oe_lease_now_epoch)"
  case "$now" in ''|*[!0-9]*) printf 'malformed\n'; return 1 ;; esac
  out="$(printf '%s' "$rec" | jq -r --argjson now "$now" --arg want "$want" '
    def ep: if type == "string" then (try fromdateiso8601 catch null) else null end;
    def norm: if type == "string" then (gsub(" +"; " ") | ltrimstr(" ") | rtrimstr(" ")) else null end;
    if .state != "open" or .kind != "supervisor" then "not-open"
    else .current_generation as $g | ([.generations[] | select(.generation == $g)] | first) as $c
      | if $c == null or $c.state != "active" then "not-active"
        elif ($c.retire_declaration // null) == null then "none"
        else $c.retire_declaration as $d | ($d.declared_at | ep) as $da | ($d.expires_at | ep) as $ea
          | if $da == null or $ea == null or ($d.pid | type) != "number" or ($d.handoff | type) != "string"
               or ($d.started | type) != "string" then "malformed"
            elif $c.binding == null or $c.binding.pid != $d.pid or ($c.binding.started | norm) != ($d.started | norm) then "rebound"
            elif $da > $now then "future"
            elif $now >= $ea then "expired"
            elif $want != "" and $d.handoff != $want then "handoff-mismatch"
            else "valid" end
        end
    end' 2>/dev/null)" || out=""
  [ -n "$out" ] || out="malformed"
  printf '%s\n' "$out"
  [ "$out" = "valid" ]
}

# いまの generation の binding 本人かを、ロックの中で読んだ記録で確かめる（退任の申告を書く・消す関数の共通の前提）。
#   rc: 0 本人 / 2 統括の lease でない / 5 binding が無い・本人でない / 7 lease が閉じている・いまの generation が active でない
_oe_lease_decl_owner_rc() {
  local cur="$1" pid="$2" started="$3"
  printf '%s' "$cur" | jq -r --argjson p "$pid" --arg st "$(_oe_tpi_norm "$started")" '
    def norm: if type == "string" then (gsub(" +"; " ") | ltrimstr(" ") | rtrimstr(" ")) else null end;
    if .state != "open" then 7
    elif .kind != "supervisor" then 2
    else .current_generation as $g | ([.generations[] | select(.generation == $g)] | first) as $c
      | if $c == null or $c.state != "active" then 7
        elif $c.binding == null or $c.binding.pid != $p or ($c.binding.started | norm) != $st then 5
        else 0 end
    end' 2>/dev/null || printf '2'
}

# _oe_lease_handoff_place_check <読んだ記録> <引き継ぎ文書の正規化した絶対パス> [<渡されたパス>]（#727・DJ-10）
#   退任の申告に書く引き継ぎ文書の置き場を確かめる。作業層の外の文書は、いまと同じく置き場を問わない。
#   - 統括ごとのフォルダの中なら、そのフォルダの名前が lease のいまの名前と同じであること（take が確かめるのと同じ規則）。
#   - 文書のフォルダに閉じた印があれば、文書の名前が閉じた名前でないこと。
#   - 文書の置き場が、段 copying か committed の付け替えの記録の元の置き場か新しい置き場なら、文書の名前が記録の移すファイルの
#     一覧の名前にも、移すファイルの集合の名前にも当たらないこと。記録は、申告する lease のワークスペースでなく、文書のパスから
#     samefile の決まりで決めた作業層で探す（文書はほかのワークスペースの .oe/ の中にもありうる）。読めない記録は当たると読む。
#   rc: 0 使える / 14 使えない（理由を stderr に1行）
_oe_lease_handoff_place_check() {
  local cur="$1" h="$2" g="${3:-}" pl pws pkind pname lname base hdir lid jf j ph jold jnew jb fb fp match x
  pl="$(oe_supervisor_place_of "$h" "$g" 2>/dev/null)" || return 0
  IFS="$_OE_TPI_TAB" read -r pws pkind pname <<< "$pl"
  lname="$(printf '%s' "$cur" | jq -r '.supervisor_name // ""' 2>/dev/null)" || lname=""
  base="${h##*/}"; hdir="${h%/*}"
  case "$pkind" in
    sup|sup-new)
      if [ -z "$lname" ] || { [ "$pname" != "$lname" ] && [ "$(_oe_sd_fold "$pname")" != "$(_oe_sd_fold "$lname")" ]; }; then
        echo "引き継ぎ文書（${h}）は統括「${pname}」のフォルダにありますが、lease の統括の名前は「${lname:-なし}」です" >&2
        return 14
      fi ;;
  esac
  if [ -d "$hdir" ] && x="$(oe_supervisor_closed_name "$hdir" "$base" 2>/dev/null)"; then
    echo "引き継ぎ文書（${h}）は、統括の名前の付け替え（→${x:-?}）で閉じた置き場の閉じた名前です。新しい置き場の文書を使ってください" >&2
    return 14
  fi
  case "$pkind" in root|sup|sup-new) ;; *) return 0 ;; esac
  fb="$(_oe_sd_fold "$base")"; fp=""
  [ -z "$pname" ] || fp="$(_oe_sd_fold "$pname")"
  while IFS="$_OE_TPI_TAB" read -r lid jf; do
    [ -n "$lid" ] || continue
    if ! j="$(oe_supervisor_rename_journal read "$pws" "$lid" 2>/dev/null)"; then
      echo "付け替えの記録（${jf}）が読めないので、引き継ぎ文書（${h}）の置き場を確かめられません" >&2
      return 14
    fi
    ph="$(printf '%s' "$j" | jq -r '.phase // ""')"
    case "$ph" in copying|committed) ;; *) continue ;; esac
    jold="$(printf '%s' "$j" | jq -r '.old_name // ""')"; jnew="$(printf '%s' "$j" | jq -r '.new_name // ""')"
    match=0
    if [ "$pkind" = root ] && [ -z "$jold" ]; then match=1; fi
    if [ -n "$fp" ]; then
      if [ -n "$jold" ] && [ "$fp" = "$(_oe_sd_fold "$jold")" ]; then match=1; fi
      if [ "$fp" = "$(_oe_sd_fold "$jnew")" ]; then match=1; fi
    fi
    [ "$match" -eq 1 ] || continue
    jb="$(printf '%s' "$j" | jq -r '(.board // "") | split("/") | last // ""')"
    if oe_supervisor_owned_name "$fb" "$(_oe_sd_fold "$jb")"; then match=2
    else
      while IFS= read -r x; do
        [ -n "$x" ] || continue
        if [ "$(_oe_sd_fold "$x")" = "$fb" ]; then match=2; break; fi
      done <<EOF
$(printf '%s' "$j" | jq -r '(.files // [])[] | strings')
EOF
    fi
    if [ "$match" -eq 2 ]; then
      echo "引き継ぎ文書（${h}）は、統括の名前の付け替え（${jold:-名前なし}→${jnew}）の途中で移すファイルです。付け替えが終わるか戻るまで退任を申告できません" >&2
      return 14
    fi
  done <<EOF
$(oe_supervisor_rename_journal list "$pws")
EOF
  return 0
}

# oe_lease_declare_retire <lease_id> <pid> <started> <handoff> [<渡されたパス>]
#   いまの generation に退任の申告を書く。<pid> と <started> がいまの binding と同じとき（本人）だけ書く。<handoff> は
#   引き継ぎ文書を置いた場所を正規化した絶対パス。同じ generation にもう申告があれば上書きする。epoch は増やさない。
#   ロックの中で、引き継ぎ文書の置き場も確かめる（#727・DJ-10・_oe_lease_handoff_place_check）。<渡されたパス> は、正規化する
#   前のパスで、置き場を決めるときだけ使う（作業層の .oe 自体が symlink の形・申告に書くのは <handoff>）。
#   rc: 0 書いた / 1 lease が無い / 2 呼び方の誤り・統括の lease でない・期限の設定が正の整数でない / 4 ロック
#       / 5 本人でない / 7 lease が閉じている・いまの generation が active でない / 13 付け替えが走っている
#       / 14 引き継ぎ文書の置き場が使えない（理由を stderr に1行）
oe_lease_declare_retire() {
  local id="${1:-}" pid="${2:-}" started="${3:-}" handoff="${4:-}" given="${5:-}" ttl file lock rc=0 cur now
  _oe_lease_valid_id "$id" || return 2
  case "$pid" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$started" ] || return 2
  case "$handoff" in /*) ;; *) return 2 ;; esac
  ttl="$(oe_lease_declaration_ttl)" || return 2
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  now="$(_oe_lease_now_epoch)"
  case "$now" in ''|*[!0-9]*) return 2 ;; esac
  lock="${file}.lock"
  _oe_lease_lock "$lock" || return 4
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  [ "$rc" -ne 0 ] || rc="$(_oe_lease_decl_owner_rc "$cur" "$pid" "$started")"
  [ "$rc" -ne 0 ] || _oe_lease_handoff_place_check "$cur" "$handoff" "$given" || rc=$?
  if [ "$rc" -eq 0 ]; then
    _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c --argjson now "$now" --argjson ttl "$ttl" --arg h "$handoff" '
      .current_generation as $g
      | .generations |= map(if .generation == $g
          then .retire_declaration = { declared_at: ($now | todate), expires_at: (($now + $ttl) | todate),
                                       pid: .binding.pid, started: .binding.started, handoff: $h }
          else . end)')" || rc=2
  fi
  _oe_lease_unlock "$lock"
  return "$rc"
}

# oe_lease_clear_retire <lease_id> <pid> <started>
#   いまの generation の退任の申告を消す（無ければ何もしない）。確かめは oe_lease_declare_retire と同じ。epoch は増やさない。
#   rc: oe_lease_declare_retire と同じ（期限の設定は見ない）
oe_lease_clear_retire() {
  local id="${1:-}" pid="${2:-}" started="${3:-}" file lock rc=0 cur
  _oe_lease_valid_id "$id" || return 2
  case "$pid" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$started" ] || return 2
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  lock="${file}.lock"
  _oe_lease_lock "$lock" || return 4
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  [ "$rc" -ne 0 ] || rc="$(_oe_lease_decl_owner_rc "$cur" "$pid" "$started")"
  if [ "$rc" -eq 0 ] && [ "$(printf '%s' "$cur" | jq -r '.current_generation as $g
        | any(.generations[]; .generation == $g and has("retire_declaration"))')" = "true" ]; then
    _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c '.current_generation as $g
      | .generations |= map(if .generation == $g then del(.retire_declaration) | .inherited_claim_sha256 //= "" else . end)')" || rc=2
  fi
  _oe_lease_unlock "$lock"
  return "$rc"
}

# oe_lease_note_inherited_claim <lease_id> <pid> <started> <sha256>
#   いまの generation に、引き継いだ自己申告の節の指紋（inherited_claim_sha256・#495）を控える。もう控えてあれば何もしない
#   （前任が書いたあとの節で上書きすると、retire が前任の書いた申告を「書いていない」と読むため）。確かめは
#   oe_lease_declare_retire と同じ（引き継ぎ文書の置き場は見ない）。epoch は増やさない。
#   rc: 0 控えた・もう控えてある / 1 lease が無い / 2 呼び方の誤り・統括の lease でない / 4 ロック / 5 本人でない
#       / 7 lease が閉じている・いまの generation が active でない / 13 付け替えが走っている
oe_lease_note_inherited_claim() {
  local id="${1:-}" pid="${2:-}" started="${3:-}" sha="${4:-}" file lock rc=0 cur
  _oe_lease_valid_id "$id" || return 2
  case "$pid" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$started" ] || return 2
  case "$sha" in *[!0-9a-f]*) return 2 ;; esac
  [ "${#sha}" -eq 64 ] || return 2
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  lock="${file}.lock"
  _oe_lease_lock "$lock" || return 4
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  [ "$rc" -ne 0 ] || rc="$(_oe_lease_decl_owner_rc "$cur" "$pid" "$started")"
  if [ "$rc" -eq 0 ] && [ "$(printf '%s' "$cur" | jq -r '.current_generation as $g
        | any(.generations[]; .generation == $g and has("inherited_claim_sha256"))')" != "true" ]; then
    _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c --arg s "$sha" '.current_generation as $g
      | .generations |= map(if .generation == $g then .inherited_claim_sha256 = $s else . end)')" || rc=2
  fi
  _oe_lease_unlock "$lock"
  return "$rc"
}

# oe_lease_declarations_for <handoff>
#   開いている統括の lease のうち、いまの generation に、<handoff> と同じ文書を指す有効な退任の申告を持つものの lease_id を
#   1行1件で出す。同じ文書かは、正規化したパスの文字列が同じか、`-ef`（同じファイル）か、どちらかのファイルが無く、
#   英字の大文字と小文字だけが違うかで決める（大文字と小文字を区別しないファイルシステムでは文字列が違っても同じファイルに
#   なり、文書が消えていると `-ef` では確かめられないため。両方のファイルがあれば `-ef` の答えを使う）。ほかの lease の
#   ロックは取らない（読むだけ）。
#   rc: 0 1件以上 / 1 無い / 2 呼び方の誤り
oe_lease_declarations_for() {
  local want="${1:-}" f rec h out="" want_lc
  case "$want" in /*) ;; *) return 2 ;; esac
  want_lc="$(printf '%s' "$want" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
  [ -n "$OE_LEASE_DIR" ] && [ -d "$OE_LEASE_DIR" ] || return 1
  command -v jq >/dev/null 2>&1 || return 2
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    rec="$(cat "$f" 2>/dev/null)" || continue
    h="$(printf '%s' "$rec" | jq -r 'select(.state == "open" and .kind == "supervisor") | .current_generation as $g
      | [.generations[] | select(.generation == $g) | .retire_declaration.handoff // empty] | first // empty' 2>/dev/null)" || h=""
    [ -n "$h" ] || continue
    if [ "$h" = "$want" ] || [ "$h" -ef "$want" ] \
       || { { [ ! -e "$h" ] || [ ! -e "$want" ]; } \
            && [ "$(printf '%s' "$h" | LC_ALL=C tr '[:upper:]' '[:lower:]')" = "$want_lc" ]; }; then
      oe_lease_declaration_state "$rec" >/dev/null || continue
      out="${out}$(printf '%s' "$rec" | jq -r '.lease_id')
"
    fi
  done
  [ -n "$out" ] || return 1
  printf '%s' "$out"
}

# --- 親を書き換える（子を自分の下に付ける）。epoch を増やす ---
oe_lease_set_parent() {
  local id="${1:-}" expect="${2:-}" parent="${3:-}" file lock rc=0 cur
  _oe_lease_valid_id "$id" || return 2
  case "$expect" in ''|*[!0-9]*) return 2 ;; esac
  if [ -n "$parent" ]; then _oe_lease_valid_id "$parent" || return 2; [ "$parent" != "$id" ] || return 2; fi
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  lock="${file}.lock"
  _oe_lease_lock "$lock" || return 4
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  if [ "$rc" -eq 0 ]; then
    if [ "$(printf '%s' "$cur" | jq -r '.state')" != "open" ]; then rc=7
    elif [ "$(printf '%s' "$cur" | jq -r '.epoch')" != "$expect" ]; then rc=3
    else
      _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c --arg p "$parent" '.epoch += 1 | .parent_lease_id = $p')" || rc=2
    fi
  fi
  _oe_lease_unlock "$lock"
  return "$rc"
}

# --- 閉じる ---
# oe_lease_open_children <lease_id> — その lease を親に持つ、開いた lease の ID を1行ずつ出す（無ければ何も出さない）。
#   読めない・空・項目の欠けた記録が1つでもあれば 2（「子が無い」としては扱わない）。jq は空のファイルに成功を返すので、
#   どのファイルにも記録がちょうど1件あり、lease_id がファイルの名前と同じで、親の ID も所定の形かを見る。
oe_lease_open_children() {
  local files
  _oe_lease_valid_id "${1:-}" || return 2
  [ -n "$OE_LEASE_DIR" ] || return 2
  files=("$OE_LEASE_DIR"/*.json)
  jq -rn --arg p "$1" --argjson n "${#files[@]}" '
    def id: type == "string" and test("^[0-9A-HJKMNP-TV-Z]{26}$");
    [inputs | {f: (input_filename | split("/") | last), r: .}] as $a
    | if ($a|length) != $n or ($a|map(.f)|unique|length) != $n
         or any($a[]; (.r.lease_id|id|not) or .f != .r.lease_id + ".json" or (.r.parent_lease_id != "" and (.r.parent_lease_id|id|not))
                      or (.r.state != "open" and .r.state != "closed")) then error("bad")
      else $a[].r | select(.parent_lease_id == $p and .state == "open") | .lease_id end' "${files[@]}" 2>/dev/null || return 2
}

# oe_lease_close <lease_id> [stopped-rename | finished <epoch>]
#   finished を渡すと（oe-lease finish が渡す・#821）、lease のロックの中で、epoch が検証したときのまま・いまの generation の
#   プロセスが終わっている・開いた子が無い、を確かめ直してから閉じる。外れれば 3 / 5 / 16 を返して閉じない。
#   stopped-rename を渡すと（oe-lease close のコマンドが渡す）、lease のロックの中で、その lease の付け替えの記録を見て、段が
#   copying か committed か、記録が読めなければ、閉じずに 15 を返す（#727・DJ-3。記録を確かめてから lease を閉じるまでの
#   あいだに、付け替えが lease の名前を書き換える形を作らないため）。lease を作れなかったときに中から閉じる処理は渡さない。
#   rc: 0 閉じた / 1 無いか、もう閉じている / 2 / 4 ロック / 13 付け替えが走っている / 15 付け替えが途中で止まっている
#       / 3 epoch が進んだ / 5 プロセスが終わったと確かめられない / 16 開いた子がある・確かめられない（finished のとき）
oe_lease_close() {
  local id="${1:-}" file lock rc=0 cur cws jf ph b kids
  _oe_lease_valid_id "$id" || return 2
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  lock="${file}.lock"
  _oe_lease_lock "$lock" || return 4
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  if [ "$rc" -eq 0 ] && [ "${2:-}" = "stopped-rename" ]; then
    cws="$(printf '%s' "$cur" | jq -r '.workspace // ""' 2>/dev/null)" || cws=""
    if [ -n "$cws" ] && jf="$(oe_supervisor_rename_journal path "$cws" "$id" 2>/dev/null)" && { [ -e "$jf" ] || [ -L "$jf" ]; }; then
      ph="$(oe_supervisor_rename_journal read "$cws" "$id" 2>/dev/null | jq -r '.phase // ""' 2>/dev/null)" || ph=""
      case "$ph" in closed) ;; *) rc=15 ;; esac
    fi
  fi
  if [ "$rc" -eq 0 ] && [ "${2:-}" = "finished" ] && [ "$(printf '%s' "$cur" | jq -r '.state')" != "closed" ]; then
    b="$(printf '%s' "$cur" | jq -c '.current_generation as $g | (.generations[] | select(.generation==$g) | .binding) // {}')" || b='{}'
    if [ -z "${3:-}" ] || [ "$(printf '%s' "$cur" | jq -r '.epoch')" != "$3" ]; then rc=3
    elif [ "$(oe_tpi_proc_state "$(printf '%s' "$b" | jq -r '.pid // ""')" "$(printf '%s' "$b" | jq -r '.started // ""')")" != "dead" ]; then rc=5
    elif ! kids="$(oe_lease_open_children "$id")" || [ -n "$kids" ]; then rc=16
    fi
  fi
  if [ "$rc" -eq 0 ]; then
    if [ "$(printf '%s' "$cur" | jq -r '.state')" = "closed" ]; then rc=1
    else
      _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c --arg now "$(_oe_lease_now_iso)" '.state = "closed" | .closed_at = $now')" || rc=2
    fi
  fi
  _oe_lease_unlock "$lock"
  return "$rc"
}

# --- 統括の名前を書き換える（#727・付け替えの手順6。ここが境） ---
# oe_lease_set_supervisor_name <lease_id> <expect_epoch> <expect_generation> <元の名前> <新しい名前> <pid> <started>
#   <元の名前> は名前の無い統括なら空。lease のロックを取ったあと、読む前に、その lease の一時ファイル（_oe_lease_write の作る
#   <lease_id>.json.tmp.*）を消す。在る lease の書き込みはどれも lease のロックを持ってから一時ファイルを作り、mv で置き換えるまで
#   持つので、ロックを取った時点で残っている一時ファイルは、ロックを引き取られた（落ちた）書き手のものである。消したあとで
#   残った mv が動いても、元のファイルが無いので失敗し、上書きしない。消す前に mv が済んでいれば epoch が変わっているので 3 で
#   止まる。消すのはこの関数だけで、ほかの書き手の振る舞いは変えない。
#   ロックの中で、閉じていない・統括の lease・epoch と generation が覚えたものと同じ・いまの generation が active で binding が
#   本人・有効な退任の申告が無い・名前が元の名前のまま、を確かめてから書き、epoch を1つ増やす。
#   rc: 0 書いた / 1 lease が無い / 2 呼び方の誤り・統括の lease でない / 3 epoch・generation・名前が覚えたものと違う / 4 ロック
#       / 5 本人でない / 7 閉じている・generation が active でない / 12 有効な退任の申告がある / 13 付け替えが走っている
oe_lease_set_supervisor_name() {
  local id="${1:-}" expect="${2:-}" egen="${3:-}" old="${4-}" new="${5:-}" pid="${6:-}" started="${7:-}" file lock rc=0 cur
  _oe_lease_valid_id "$id" || return 2
  case "$expect" in ''|*[!0-9]*) return 2 ;; esac
  case "$egen" in ''|*[!0-9]*) return 2 ;; esac
  case "$pid" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$started" ] || return 2
  oe_supervisor_name_valid "$new" 2>/dev/null || return 2
  if [ -n "$old" ]; then oe_supervisor_name_valid "$old" 2>/dev/null || return 2; fi
  [ "$old" != "$new" ] || return 2
  _oe_lease_ready || return 2
  file="$(_oe_lease_file "$id")"; [ -f "$file" ] || return 1
  lock="${file}.lock"
  _oe_lease_lock "$lock" || return 4
  rm -f "$file".tmp.* 2>/dev/null || true
  cur="$(cat "$file")" || rc=2
  [ "$rc" -ne 0 ] || _oe_lease_rename_guard "$id" "$cur" || rc=$?
  [ "$rc" -ne 0 ] || rc="$(_oe_lease_decl_owner_rc "$cur" "$pid" "$started")"
  if [ "$rc" -eq 0 ]; then
    if [ "$(printf '%s' "$cur" | jq -r '.epoch')" != "$expect" ] \
       || [ "$(printf '%s' "$cur" | jq -r '.current_generation')" != "$egen" ] \
       || [ "$(printf '%s' "$cur" | jq -r '.supervisor_name // ""')" != "$old" ]; then rc=3
    elif oe_lease_declaration_state "$cur" >/dev/null; then rc=12
    else
      _oe_lease_write "$file" "$(printf '%s' "$cur" | jq -c --arg n "$new" '.epoch += 1 | .supervisor_name = $n')" || rc=2
    fi
  fi
  _oe_lease_unlock "$lock"
  return "$rc"
}

# --- 探す ---
# oe_lease_find_by_session <session_id> — 開いた lease のうち、その session_id を持つものを "<lease_id>\t<generation>" で出す
oe_lease_find_by_session() {
  local sid="${1:-}" f out=""
  [ -n "$sid" ] && [ -n "$OE_LEASE_DIR" ] && [ -d "$OE_LEASE_DIR" ] || return 1
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    out="${out}$(jq -r --arg s "$sid" 'select(.state=="open") | .lease_id as $l
      | .generations[] | select((.session_ids // []) | index($s)) | "\($l)\t\(.generation)"' "$f" 2>/dev/null)"
  done
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}

# oe_lease_find_by_label <label> — 開いた lease のうち、label が一致するものの lease_id を1行1件で出す
oe_lease_find_by_label() {
  local label="${1:-}" f out=""
  [ -n "$label" ] && [ -n "$OE_LEASE_DIR" ] && [ -d "$OE_LEASE_DIR" ] || return 1
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    out="${out}$(jq -r --arg l "$label" 'select(.state=="open" and .label==$l) | .lease_id' "$f" 2>/dev/null)
"
  done
  out="$(printf '%s' "$out" | grep -v '^$')" || return 1
  printf '%s\n' "$out"
}

# --- 統括の名前（#671・plan の DJ-3・DJ-4）---
# 実のパスに直す（無いディレクトリは文字のまま比べる）。
_oe_lease_realdir() { (cd "${1:-}" 2>/dev/null && pwd -P) || printf '%s' "${1%/}"; }

# oe_lease_names_lock / oe_lease_names_unlock — 統括の名前を確かめてから lease を作るまでを囲む、全 lease に共通のロック。
#   2つのペインが同時に同じ名前で席を取っても、確かめと作成のあいだに割り込ませない（設計SO の指摘11）。
oe_lease_names_lock()   { _oe_lease_ready || return 2; _oe_lease_lock "${OE_LEASE_DIR}/.names.lock"; }
oe_lease_names_unlock() { [ -n "$OE_LEASE_DIR" ] || return 0; _oe_lease_unlock "${OE_LEASE_DIR}/.names.lock"; }

# oe_lease_name_check <workspace> <supervisor_name> [<自分の lease_id>]
#   その名前で新しく統括の lease を作ってよいかを見る（読むだけ・ロックは呼ぶ側が持つ）。<自分の lease_id> を渡すと、その
#   lease の付け替えの記録は見ない（付け替えが名前のロックの中で名前を確かめ直すとき、自分の記録で止まらないため・#727）。
#   rc: 0 使える / 11 使えない（理由を stderr に1行）/ 2 呼び方の誤り・名前の形が違う
#   - 同じワークスペース（実のパスで比べる）の開いた統括の lease が同じ名前を持てば 11。
#   - 付け替えの記録がその名前を指していれば 11（付け替えの途中・#727）。
#   - <workspace>/.oe/supervisors/<名前>/ がすでにあれば 11（前にその名前を使った統括の問いの key と台帳が残っているので、
#     名前を使い直すと保存先の古い答えが新しい問いに付きうる。フォルダを名前の予約として扱う）。フォルダに閉じた印があれば、
#     付け替えた統括の古い名前であることを出し、フォルダを片づける案内は出さない（#727・DJ-5）。
oe_lease_name_check() {
  local ws="${1:-}" n="${2:-}" self="${3:-}" wsr f row lid lws jf j dir to
  [ -n "$ws" ] && [ -n "$n" ] || return 2
  oe_supervisor_name_valid "$n" || return 2
  wsr="$(_oe_lease_realdir "$ws")"
  if [ -n "$OE_LEASE_DIR" ] && [ -d "$OE_LEASE_DIR" ]; then
    for f in "$OE_LEASE_DIR"/*.json; do
      [ -f "$f" ] || continue
      row="$(jq -r --arg n "$n" 'select(.state=="open" and .kind=="supervisor" and (.supervisor_name // "")==$n)
        | [.lease_id, .workspace] | @tsv' "$f" 2>/dev/null)" || continue
      [ -n "$row" ] || continue
      IFS="$_OE_TPI_TAB" read -r lid lws <<< "$row"
      [ "$(_oe_lease_realdir "$lws")" = "$wsr" ] || continue
      echo "統括の名前「${n}」は、同じワークスペースの開いた統括の lease（${lid}）が使っています" >&2
      return 11
    done
  fi
  # 付け替えの記録がこの名前を指していれば、付け替えの途中（#727・DJ-5）。名前のフォルダはまだ無いか、現れたばかりである。
  while IFS="$_OE_TPI_TAB" read -r lid jf; do
    [ -n "$lid" ] || continue
    [ "$lid" != "$self" ] || continue
    j="$(oe_supervisor_rename_journal read "$wsr" "$lid" 2>/dev/null)" || continue
    if [ "$(printf '%s' "$j" | jq -r '.new_name // ""')" = "$n" ]; then
      echo "統括の名前「${n}」は、名前の付け替えの途中の統括（lease ${lid}）が付けようとしている名前です。付け替えが終わるか戻るまで使えません（フォルダを片づけないでください。付け替えが頼る名前の予約が外れます）" >&2
      return 11
    fi
  done <<EOF
$(oe_supervisor_rename_journal list "$wsr")
EOF
  dir="$(oe_supervisor_dir "$wsr" "$n")"
  if [ -d "$dir" ]; then
    if [ -e "${dir}/${OE_SUPERVISOR_CLOSED_MARK}" ] || [ -L "${dir}/${OE_SUPERVISOR_CLOSED_MARK}" ]; then
      to="$(oe_supervisor_closed_read "$dir" 2>/dev/null | jq -r '.new_name // ""' 2>/dev/null)" || to=""
      echo "統括の名前「${n}」は、統括「${to:-?}」へ名前を付け替えた統括の古い名前です。保存先に古い名前の答えが残っているので、別の名前にしてください（古いフォルダは名前の予約として残します）" >&2
      return 11
    fi
    echo "統括の名前「${n}」のフォルダ（${dir}）がもうあります。前にこの名前を使った統括の記録が残っているので、別の名前にするか、owner がフォルダを片づけてから使ってください" >&2
    return 11
  fi
  return 0
}

# oe_lease_name_required_reason <oe_lease_name_required の出力>（#727・DJ-1）
#   名前が要る理由を、人が読む1句で出す。
oe_lease_name_required_reason() {
  case "${1:-}" in
    closed)       printf '名前の無い統括の置き場を、名前の付け替えで閉じたワークスペースです' ;;
    named\ *)     local r="${1#named }"; printf '同じワークスペースに名前のある統括「%s」がいます' "${r%% *}" ;;
    renaming\ *)  printf '名前の無い統括の名前の付け替えが途中です' ;;
    *)            printf '名前が要るワークスペースです' ;;
  esac
}

# oe_lease_name_required_text <workspace> <oe_lease_name_required の出力>（#727・DJ-1・DJ-11）
#   名前が要るワークスペースで、名前の無い統括の lease を作らないときに出す文（複数行）。目的ごとに実行するコマンドを出す。
#   交代の後継が take の前に oe register root を実行することがあるので、take を先に挙げる。
oe_lease_name_required_text() {
  local ws="${1:-}" why="${2:-}"
  printf 'このワークスペース（%s）では、統括に名前が要ります（%s）。名前の無い統括の lease は作りません。\n' "$ws" "$(oe_lease_name_required_reason "$why")"
  printf '  - 交代の後継なら、先に oe handoff take を実行します（前任の lease を引き継ぐので、新しく作りません）。\n'
  printf '  - 新しく統括を立てるなら、名前を付けて席を取ります（oe register root --name <名前>。lease だけを作るなら oe lease create --root --label cockpit --name <名前>）。\n'
  printf '  - いまいる名前の無い統括に名前を付けるなら、その統括が oe register rename --name <名前> --board <席の宣言> を実行します。\n'
}

# oe_lease_name_required_hint <workspace> <oe_lease_name_required の出力>（#727・DJ-1・DJ-11）
#   名前が要るワークスペースで、名前の無い統括が oe register root・take・recover を実行したときの診断の文（1行）。止めない。
oe_lease_name_required_hint() {
  printf 'このワークスペースでは統括に名前が要ります（%s）が、この統括には名前がありません。名前を付けるには oe register rename --name <名前> --board <席の宣言> を実行します' \
    "$(oe_lease_name_required_reason "${2:-}")"
}

# oe_lease_name_required <workspace>（#727・DJ-1）
#   そのワークスペースで統括の lease を新しく作るときに名前が要れば 0、要らなければ 1。名前が要るのは次のどれかのとき:
#   <ws>/.oe/.renamed-to がある（名前の無い置き場を付け替えで閉じた）/ 名前のある開いた統括の lease が同じワークスペース
#   （実のパスで比べる）にある / 名前の無い統括の付け替えの記録（段が copying か committed・読めない記録を含む）がある。
#   `.oe/supervisors/` があるかは使わない（統括をやめたあともフォルダを残すので、一度2人目がいたリポジトリが名前の無い1人に
#   戻れなくなるため）。読むだけで、ロックは呼ぶ側が持つ（名前のロック）。
#   出力（rc 0 のとき）: 理由を1行（closed / named <名前> <lease_id> / renaming <lease_id>）
#   読む順は、付け替えの記録・名前のある lease・閉じた印の順にする（実装SO の1回目の指摘）。付け替えは手順4のあと名前のロックを
#   持たずに、記録（手順2〜9 で copying か committed）・lease の名前（手順6〜）・閉じた印（手順8〜）の順に状態を進める。この順に
#   読めば、読むあいだに付け替えが進んでも、どれか1つは必ず見える。逆の順に読むと、印と lease を読んだあとで付け替えが終わり、
#   記録を消してしまう形で、3つとも見えない。
oe_lease_name_required() {
  local ws="${1:-}" wsr f row lid lws nm jf j ph
  [ -n "$ws" ] || return 1
  wsr="$(_oe_lease_realdir "$ws")"
  while IFS="$_OE_TPI_TAB" read -r lid jf; do
    [ -n "$lid" ] || continue
    if ! j="$(oe_supervisor_rename_journal read "$wsr" "$lid" 2>/dev/null)"; then printf 'renaming %s\n' "$lid"; return 0; fi
    ph="$(printf '%s' "$j" | jq -r '.phase // ""')"; nm="$(printf '%s' "$j" | jq -r '.old_name // ""')"
    case "$ph" in copying|committed) if [ -z "$nm" ]; then printf 'renaming %s\n' "$lid"; return 0; fi ;; esac
  done <<EOF
$(oe_supervisor_rename_journal list "$wsr")
EOF
  if [ -n "$OE_LEASE_DIR" ] && [ -d "$OE_LEASE_DIR" ]; then
    for f in "$OE_LEASE_DIR"/*.json; do
      [ -f "$f" ] || continue
      row="$(jq -r 'select(.state=="open" and .kind=="supervisor" and (.supervisor_name // "") != "")
        | [.lease_id, .workspace, .supervisor_name] | @tsv' "$f" 2>/dev/null)" || continue
      [ -n "$row" ] || continue
      IFS="$_OE_TPI_TAB" read -r lid lws nm <<< "$row"
      [ "$(_oe_lease_realdir "$lws")" = "$wsr" ] || continue
      printf 'named %s %s\n' "$nm" "$lid"; return 0
    done
  fi
  if [ -e "${wsr}/.oe/${OE_SUPERVISOR_CLOSED_MARK}" ] || [ -L "${wsr}/.oe/${OE_SUPERVISOR_CLOSED_MARK}" ]; then
    printf 'closed\n'; return 0
  fi
  return 1
}

# oe_lease_named_in_workspace <workspace> — そのワークスペースに名前のある統括がいれば 0（開いた統括の lease に
#   supervisor_name を持つものがあるか、<workspace>/.oe/supervisors/ がある）。いなければ 1。
#   引き継ぎ文書の既定を決めるとき、名前が取れなかったことを「名前が無い」と取り違えないために使う（plan の DJ-6）。
oe_lease_named_in_workspace() {
  local ws="${1:-}" wsr f row
  [ -n "$ws" ] || return 1
  wsr="$(_oe_lease_realdir "$ws")"
  [ ! -d "${wsr}/.oe/${OE_SUPERVISOR_DIRNAME}" ] || return 0
  [ -n "$OE_LEASE_DIR" ] && [ -d "$OE_LEASE_DIR" ] || return 1
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    row="$(jq -r 'select(.state=="open" and .kind=="supervisor" and (.supervisor_name // "") != "") | .workspace' "$f" 2>/dev/null)" || continue
    [ -n "$row" ] || continue
    [ "$(_oe_lease_realdir "$row")" != "$wsr" ] || return 0
  done
  return 1
}

# oe_lease_open_supervisors — 開いている統括の lease を、ワークスペースを問わずすべて1行1件で出す（#726・見張りの全員を見る走査）。
#   行は US（\037）区切りの "<lease_id> <workspace> <supervisor_name> <generation> <binding の pid> <binding の開始時刻> <session_id をカンマでつないだもの>"。
#   binding が無ければ pid と開始時刻は空。読めないファイルは飛ばす。置き場が無ければ何も出さずに rc 1。
oe_lease_open_supervisors() {
  local f
  [ -n "$OE_LEASE_DIR" ] && [ -d "$OE_LEASE_DIR" ] || return 1
  command -v jq >/dev/null 2>&1 || return 2
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    jq -r 'select(.state=="open" and .kind=="supervisor") | .current_generation as $g
      | (.generations[] | select(.generation==$g)) as $c
      | [ .lease_id, (.workspace // ""), (.supervisor_name // ""), ($g | tostring),
          (($c.binding.pid // "") | tostring), ($c.binding.started // ""), (($c.session_ids // []) | join(",")) ] | join("\u001f")' "$f" 2>/dev/null || true
  done
}

# oe_lease_find_by_binding <pid> <started> — 開いた lease のうち、いまの generation の binding がそのプロセスのものを出す
#   （adopt が同じプロセスを2回取り込まないため・oe-register link が相手の lease を見つけるため）
oe_lease_find_by_binding() {
  local pid="${1:-}" started="${2:-}" f out=""
  case "$pid" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$started" ] && [ -n "$OE_LEASE_DIR" ] && [ -d "$OE_LEASE_DIR" ] || return 1
  started="$(_oe_tpi_norm "$started")"
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    out="${out}$(jq -r --argjson p "$pid" --arg st "$started" 'select(.state=="open") | .current_generation as $g
      | select(any(.generations[]; .generation==$g and .binding != null and .binding.pid==$p and .binding.started==$st))
      | .lease_id' "$f" 2>/dev/null)
"
  done
  out="$(printf '%s' "$out" | grep -v '^$')" || return 1
  printf '%s\n' "$out"
}

# oe_lease_is_ancestor <lease_id> <start_lease_id> — <start_lease_id> から parent_lease_id を上へたどり、<lease_id> に
#   当たれば rc 0、当たらなければ rc 1（#510。登記の self_ancestor_chain と同じ判定を lease の親子に当てる）。
#   記録が無い・読めない・親が空のところで鎖は切れる。もう輪になっている記録でも終わるように、一度通った lease に
#   戻ったら打ち切る。
oe_lease_is_ancestor() {
  local want="${1:-}" cur="${2:-}" seen p
  [ -n "$want" ] && [ -n "$cur" ] || return 1
  seen=" ${cur} "
  while :; do
    p="$(oe_lease_get "$cur" 2>/dev/null | jq -r '.parent_lease_id // ""' 2>/dev/null)" || return 1
    [ -n "$p" ] || return 1
    [ "$p" != "$want" ] || return 0
    case "$seen" in *" ${p} "*) return 1 ;; esac
    seen="${seen}${p} "
    cur="$p"
  done
}

# oe_lease_fill_children <parent_lease_id> <parent_pane> <server_pid>
#   registry の記録のうち、いまの server の分で親のペインが <parent_pane> のものについて、子のペインの
#   フォアグラウンドのプロセスから子の lease を見つけ、子の lease の親が空なら <parent_lease_id> を書く
#   （#577 PR-4。統括の lease ができる前に起こした子は、親が空のまま残るため）。親がもう書いてある子は変えない。
#   出力（1行1件）: "parented <pane> <child_lease_id>" / "kept <pane> <child_lease_id>" / "skipped <pane> <理由>"。
#   best-effort なので、子ごとの失敗では止まらず rc 0 を返す。呼び方の誤りだけ rc 2。
oe_lease_fill_children() {
  local parent="${1:-}" ppane="${2:-}" spid="${3:-}" f pane fg cpid cst child cur rc
  _oe_lease_valid_id "$parent" || return 2
  [ -n "$ppane" ] && [ -n "$spid" ] || return 2
  [ -n "${OE_DELEGATE_STATE_DIR:-}" ] && [ -d "$OE_DELEGATE_STATE_DIR" ] || return 0
  for f in "$OE_DELEGATE_STATE_DIR/${spid}"_*.json; do
    [ -f "$f" ] || continue
    [ "$(jq -r '.parent_pane // ""' "$f" 2>/dev/null)" = "$ppane" ] || continue
    pane="$(jq -r '.pane // ""' "$f" 2>/dev/null)" || continue
    case "$pane" in %[0-9]*) ;; *) continue ;; esac
    if ! fg="$(oe_tpi_pane_foreground "$pane" 2>/dev/null)"; then
      printf 'skipped %s フォアグラウンドのプロセスを確かめられない\n' "$pane"; continue
    fi
    cpid="${fg%%"$_OE_TPI_TAB"*}"; cst="${fg#*"$_OE_TPI_TAB"}"
    if ! child="$(oe_lease_find_by_binding "$cpid" "$cst" 2>/dev/null)"; then
      printf 'skipped %s lease が無い\n' "$pane"; continue
    fi
    if [ "$(printf '%s\n' "$child" | grep -c .)" -ne 1 ]; then
      printf 'skipped %s 同じプロセスを binding に持つ lease が複数ある\n' "$pane"; continue
    fi
    [ "$child" != "$parent" ] || continue
    cur="$(oe_lease_get "$child")" || continue
    if [ -n "$(printf '%s' "$cur" | jq -r '.parent_lease_id // ""')" ]; then
      printf 'kept %s %s\n' "$pane" "$child"; continue
    fi
    # 輪の guard（#510）: 登記では子でも、lease の親子で子の lease が親の lease の祖先なら、補うと輪になるので書かない。
    if oe_lease_is_ancestor "$child" "$parent"; then
      printf 'skipped %s 子の lease %s が親の lease %s の祖先で、補うと lease の親子が輪になる\n' "$pane" "$child" "$parent"; continue
    fi
    rc=0; oe_lease_set_parent "$child" "$(printf '%s' "$cur" | jq -r '.epoch')" "$parent" || rc=$?
    if [ "$rc" -eq 0 ]; then printf 'parented %s %s\n' "$pane" "$child"
    else printf 'skipped %s 親を書けない（rc=%s）\n' "$pane" "$rc"; fi
  done
  return 0
}

# --- 名乗る ---
# oe_lease_whoami — 自分の lease と generation を、環境変数（方法1）か自分の session_id（方法2）で決めて JSON で出す。
#   どちらでも決まらなければ rc 1。方法3（会話の記録の lease_id を bind に渡す）は verb の側で扱う。
#   退任した generation なら state に "retired" と、いまの generation を出す（D8）。
oe_lease_whoami() {
  local id="${OE_LEASE_ID:-}" gen="${OE_GENERATION:-}" src="env" hit cur
  if [ -z "$id" ]; then
    # 自分の会話の ID はエージェントごとに違う（claude: CLAUDE_CODE_SESSION_ID / codex: CODEX_THREAD_ID・#562 DJ-8）。
    oe_agent_self >/dev/null 2>&1 || true
    [ -n "$OE_AGENT_SELF_SID" ] || return 1
    hit="$(oe_lease_find_by_session "$OE_AGENT_SELF_SID")" || return 1
    [ "$(printf '%s\n' "$hit" | grep -c .)" -eq 1 ] || return 2
    id="${hit%%"$_OE_TPI_TAB"*}"; gen="${hit#*"$_OE_TPI_TAB"}"; src="session"
  fi
  cur="$(oe_lease_get "$id")" || return 1
  [ -n "$gen" ] || gen="$(printf '%s' "$cur" | jq -r '.current_generation')"
  printf '%s' "$cur" | jq -c --argjson g "$gen" --arg src "$src" '
    { lease_id, kind, label, supervisor_name: (.supervisor_name // ""), workspace, parent_lease_id, lease_state: .state, generation: $g,
      state: ((.generations[] | select(.generation==$g) | .state) // "unknown"),
      current_generation, source: $src }'
}

# --- いまのペインを引く（送る前の確認・DJ-6） ---
# oe_lease_resolve_pane <lease_id> — いまの generation の binding と照らしたペインを出す。
#   rc: 0 引けた / 1 候補が無い / 3 候補が分かれた / 5 本人を確かめられない（不一致）/ 6 確かめられない（ps や tmux）
#       / 7 lease が閉じている / 9 binding が無い / 2 呼び方の誤り
oe_lease_resolve_pane() {
  local id="${1:-}" cur gen bpid bst spid maxage cand rc pane sids=()
  cur="$(oe_lease_get "$id")" || return $?
  [ "$(printf '%s' "$cur" | jq -r '.state')" = "open" ] || return 7
  gen="$(printf '%s' "$cur" | jq -r '.current_generation')"
  bpid="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.pid // "") | tostring')"
  bst="$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.binding.started // "")')"
  [ -n "$bpid" ] && [ -n "$bst" ] || return 9
  while IFS= read -r s; do [ -n "$s" ] && sids+=("$s"); done <<EOF
$(printf '%s' "$cur" | jq -r --argjson g "$gen" '.generations[] | select(.generation==$g) | (.session_ids // [])[]')
EOF
  spid="${OE_LEASE_SERVER_PID:-}"
  if [ -z "$spid" ]; then spid="${TMUX:-}"; spid="${spid#*,}"; spid="${spid%%,*}"; fi
  [ -n "$spid" ] || return 6
  maxage="${OE_LEASE_BEAT_MAX_AGE_SEC:-21600}"
  cand="$(oe_hb_pane_for "$spid" "$maxage" "$id" "$gen" ${sids[@]+"${sids[@]}"})"; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  pane="${cand%%"$_OE_TPI_TAB"*}"
  oe_tpi_verify_pane "$pane" "$bpid" "$bst"; rc=$?
  case "$rc" in 0) printf '%s\n' "$pane" ;; 1) return 5 ;; *) return 6 ;; esac
}

# --- 掃除（DJ-4・owner の答え Q78） ---
# oe_lease_gc <days> [dry-run]
#   閉じてから <days> 日を過ぎた lease と、<days> 日より古く、開いた lease のいまの generation の session_id に
#   当たらない heartbeat の sidecar を消す。書き込みの途中の一時ファイル（.hb.*）は触らない（別 issue）。
#   消した（dry-run なら消すはずの）パスを1行1件で出す。
oe_lease_gc() {
  local days="${1:-}" dry="${2:-}" now cutoff f closed keep sid ts
  case "$days" in ''|*[!0-9]*) return 2 ;; esac
  _oe_lease_ready || return 2
  now="$(_oe_lease_now_epoch)"; cutoff=$((now - days * 86400))
  keep=""
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    closed="$(jq -r 'if .state=="closed" and (.closed_at // "") != "" then (.closed_at | fromdateiso8601 | tostring) else "" end' "$f" 2>/dev/null)" || continue
    if [ -n "$closed" ] && [ "$closed" -lt "$cutoff" ]; then
      printf '%s\n' "$f"; [ "$dry" = "dry-run" ] || rm -f "$f"
      continue
    fi
    keep="${keep}$(jq -r 'select(.state=="open") | .current_generation as $g | .generations[] | select(.generation==$g) | (.session_ids // [])[]' "$f" 2>/dev/null)
"
    # 拍動の床（#562 DJ-6）は lease_id の名前で書かれる。開いた lease の床は、古くても残す（session_id の sidecar と同じ扱い）。
    keep="${keep}$(jq -r 'select(.state=="open") | .lease_id' "$f" 2>/dev/null)
"
  done
  [ -n "$OE_HEARTBEAT_DIR" ] && [ -d "$OE_HEARTBEAT_DIR" ] || return 0
  for f in "$OE_HEARTBEAT_DIR"/*.json; do
    [ -f "$f" ] || continue
    sid="$(basename "$f" .json)"
    if printf '%s' "$keep" | grep -qxF -- "$sid"; then continue; fi
    ts="$(jq -r '(.ts // "") | tostring' "$f" 2>/dev/null)" || continue
    case "$ts" in ''|*[!0-9]*) continue ;; esac
    if [ "$ts" -lt "$cutoff" ]; then
      printf '%s\n' "$f"; [ "$dry" = "dry-run" ] || rm -f "$f"
    fi
  done
  return 0
}
