# shellcheck shell=bash
# supervisor-rename.sh — 統括の名前の付け替え `oe register rename`（#727・source 専用。bin/oe-register から呼ぶ）
#
# 設計の正本は projects/orchestration-engine/docs/plans/2026-12-10-plan-727-supervisor-rename.md（DJ-2〜DJ-8・DJ-13）。
#
#   oe register rename --name <新しい名前> --board <席の宣言> [-w <ワークスペース>] [--dry-run]
#
# 統括本人が自分の Bash から実行する。統括の作業層のファイル（引き継ぎ文書・席の宣言・判断ボードのデータと台帳・見取り図）を
# 新しい名前の置き場へ写してから一度に移し、lease の名前を書き換え（ここが境）、元のファイルを閉じ、セッション名と登記の
# label を新しい名前にする。境の前に失敗したら、この回が作ったものだけを消してもとの名前のまま止まる。境のあとに止まったら、
# もう一度実行すると残りを終える。手順の番号（1〜12）は plan の DJ-3 の番号である。
#
# 終了コード: 0 付け替えた（表示の反映まで済んだ）/ 1 止まった（もとの名前のままか、名前は付け替えたが残りが済んでいない。
#   どちらかを出力に書く）/ 2 呼び方の誤り
#
# 試験用の差し替え（置き場が既定のときは効かない・lib/supervisor-dir.sh の oe_rename_hooks_on）:
#   OE_SUPERVISOR_RENAME_FAIL_AT=<点>   その点で失敗した形にして戻す（2・3c・3・4・4m・5・6）
#   OE_SUPERVISOR_RENAME_CRASH_AT=<点>  その点で付け替えのシェルを SIGKILL で落とす（2・3w・3c・3・4・5・6・7・8p・8l・8c・8・9・
#                                       10・11・rb）。3w・3c・8p・8l・8c・rb はファイルの操作の python3 の中の点
#   OE_SUPERVISOR_RENAME_PAUSE_AT=<点>  その点で OE_SUPERVISOR_RENAME_PAUSE_FILE ができるまで待つ（1〜10。1 は記録の横のロックを
#                                       取る前、4n は名前のロックの中で名前を確かめたあと移す前。lease-mv は lease を書く mv を
#                                       子のプロセスの中で待たせる・lib/lease.sh の _oe_lease_write。resume は再実行が記録の横の
#                                       ロックを取る前。root-name と root-request は oe register root の中の点）
#   OE_SUPERVISOR_RENAME_TIMES=<ファイル> 手順2の始めと手順9の終わりの時刻を書く（運用の目安の5秒を試験で見る）
#
# シェルオプションに正しさを依存させない（呼ぶ側が set +e で呼ぶ。bash 3.2 でも同じに動く書き方にする）。

_SR_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_SR_PY="${_SR_LIB_DIR}/supervisor_rename_files.py"
if ! declare -F oe_seat_resolve >/dev/null 2>&1; then
  # shellcheck source=seat.sh
  . "${_SR_LIB_DIR}/seat.sh"
fi

_sr_err()  { printf 'oe-register rename: %s\n' "$*" >&2; }
_sr_say()  { printf '%s\n' "$*"; }
_sr_q()    { printf "'%s'" "$(printf '%s' "${1:-}" | LC_ALL=C sed "s/'/'\\\\''/g")"; }
# 文字列のバイト数を _SR_NB に入れる（ファイル名の長さの上限と比べる）。判断ボードのロックの中でファイルごとに呼ぶので、
# プロセスを起こさずに測る（関数の中だけ LC_ALL=C にすると ${#…} がバイト数になる・実装SO の2回目の指摘）。
_sr_bytes() { local LC_ALL=C; _SR_NB=${#1}; }
_sr_listed() { # <フォルダ> <名前> — フォルダの一覧に、その綴りの名前がそのままあれば 0
  local e
  for e in "$1"/* "$1"/.*; do [ "${e##*/}" = "$2" ] && return 0; done
  return 1
}
_sr_same_dir() { [ -d "${1:-}" ] && [ -d "${2:-}" ] && [ "$1" -ef "$2" ]; }

_sr_usage() {
  cat >&2 <<'EOF'
usage:
  oe-register rename --name <新しい名前> --board <席の宣言> [-w WORKSPACE] [--dry-run]

  統括の名前を付ける・付け替える（#727）。統括本人が自分の Bash から実行する。
  --name <名前>       新しい名前（英小文字で始まり英小文字・数字・- の24文字まで）
  --board <パス>      いまの席の宣言（元の置き場の直下にあるもの）
  -w, --workspace DIR 統括のワークスペース（既定は Bash の cwd。lease の workspace と同じでなければ止まる）
  --dry-run           確かめた結果と移す一覧と、途中の付け替えの記録があればその状態を出す。何も書かず、ロックも取らない
  -h, --help          このヘルプを表示

  途中で止まった付け替えは、同じコマンドをもう一度実行すると、もとの名前に戻すか（境の前）、残りを終える（境のあと）。
EOF
}

# --- 試験用の差し替え ---
_sr_fail_at()  { [ "${OE_SUPERVISOR_RENAME_FAIL_AT:-}" = "$1" ] && oe_rename_hooks_on; }
_sr_crash_at() {
  if [ "${OE_SUPERVISOR_RENAME_CRASH_AT:-}" = "$1" ] && oe_rename_hooks_on; then kill -9 "$$"; fi
}
_sr_times() {
  [ -n "${OE_SUPERVISOR_RENAME_TIMES:-}" ] && oe_rename_hooks_on || return 0
  python3 -I -c 'import sys,time; print(sys.argv[1], "%.3f" % time.time())' "$1" >> "$OE_SUPERVISOR_RENAME_TIMES" 2>/dev/null || true
}
_sr_py() { # <op> ... — ファイルの操作（試験用の差し替えを渡すのは、置き場が既定でないときだけ）
  local hooks=0
  if oe_rename_hooks_on; then hooks=1; fi
  OE_SR_HOOKS="$hooks" OE_SR_SHELL_PID="$$" python3 -I "$_SR_PY" "$@"
}

# --- 引数 ---
_sr_parse() {
  SR_NAME=""; SR_BOARD=""; SR_WS=""; SR_DRY=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --name)  [ $# -ge 2 ] || { _sr_err "--name に値がありません"; return 2; }; SR_NAME="$2"; shift 2 ;;
      --board) [ $# -ge 2 ] || { _sr_err "--board に値がありません"; return 2; }; SR_BOARD="$2"; shift 2 ;;
      -w|--workspace) [ $# -ge 2 ] || { _sr_err "-w に値がありません"; return 2; }; SR_WS="$2"; shift 2 ;;
      --dry-run) SR_DRY=1; shift ;;
      -h|--help) _sr_usage; return 3 ;;
      *) _sr_err "知らない引数です: $1"; _sr_usage; return 2 ;;
    esac
  done
  [ -n "$SR_NAME" ] || { _sr_err "--name が要ります"; _sr_usage; return 2; }
  [ -n "$SR_BOARD" ] || { _sr_err "--board（いまの席の宣言）が要ります"; _sr_usage; return 2; }
  oe_supervisor_name_valid "$SR_NAME" || return 2
  case "$SR_BOARD$SR_WS" in *$'\n'*) _sr_err "パスに改行があります"; return 2 ;; esac
  return 0
}

# --- 前提のツール（書く前に確かめる）---
_sr_prereq() {
  command -v jq >/dev/null 2>&1 || { _sr_err "jq がありません。何も書いていません"; return 1; }
  command -v python3 >/dev/null 2>&1 || { _sr_err "python3 がありません。何も書いていません"; return 1; }
  [ -f "$_SR_PY" ] || { _sr_err "ファイルの操作の部品（${_SR_PY}）がありません。何も書いていません"; return 1; }
  if [ "$SR_DRY" -eq 0 ]; then
    _oe_sd_lockf_ready || { _sr_err "ロックのツール（${OE_SUPERVISOR_LOCKF:-/usr/bin/lockf}）がありません。何も書いていません"; return 1; }
  fi
  SR_SELF="${TMUX_PANE:-}"
  [ -n "$SR_SELF" ] || { _sr_err "TMUX_PANE がありません。付け替えは統括のペインの Bash から実行します。何も書いていません"; return 1; }
  # lease の置き場は作らない（_oe_lease_ready は無ければ作る）。付け替えるのは在る lease なので、置き場が無ければ止まる。
  if [ -z "${OE_LEASE_DIR:-}" ] || [ ! -d "$OE_LEASE_DIR" ]; then
    _sr_err "lease の置き場（${OE_LEASE_DIR:-決まりません}）がありません。付け替えるのは在る統括の lease です。何も書いていません"; return 1
  fi
  return 0
}

# --- 誰の名前を変えるか（DJ-2）---
_sr_identify() {
  local me rc=0 kind lst gen st cgen cur bpid bst pst lws ws
  oe_agent_self >/dev/null 2>&1 || true
  SR_PID="${OE_AGENT_SELF_PID:-}"; SR_SID="${OE_AGENT_SELF_SID:-}"; SR_AGENT="${OE_AGENT_SELF:-}"
  case "$SR_PID" in
    ''|*[!0-9]*) _sr_err "自分のプロセスが分かりません（CLAUDE_PID が無い）。付け替えは統括のエージェントの Bash から実行します。何も書いていません"; return 1 ;;
  esac
  SR_ST="$(oe_tpi_proc_started "$SR_PID" 2>/dev/null)" \
    || { _sr_err "自分のプロセス（pid ${SR_PID}）の開始時刻を読めません。何も書いていません"; return 1; }
  me="$(oe_lease_whoami 2>/dev/null)" || rc=$?
  case "$rc" in
    0) ;;
    2) _sr_err "自分の会話の ID を持つ lease が複数あります（oe lease whoami で確かめてください）。何も書いていません"; return 1 ;;
    *) _sr_err "自分の lease を引けません（oe lease whoami で確かめてください）。何も書いていません"; return 1 ;;
  esac
  SR_LID="$(printf '%s' "$me" | jq -r '.lease_id')"
  kind="$(printf '%s' "$me" | jq -r '.kind')"; lst="$(printf '%s' "$me" | jq -r '.lease_state')"
  gen="$(printf '%s' "$me" | jq -r '.generation')"; st="$(printf '%s' "$me" | jq -r '.state')"
  cgen="$(printf '%s' "$me" | jq -r '.current_generation')"
  [ "$kind" = supervisor ] || { _sr_err "自分の lease（${SR_LID}）は統括の lease ではありません。何も書いていません"; return 1; }
  [ "$lst" = open ] || { _sr_err "自分の lease（${SR_LID}）は閉じています。何も書いていません"; return 1; }
  if [ "$gen" != "$cgen" ] || [ "$st" != active ]; then
    _sr_err "自分の generation（${gen}）は lease のいまの generation（${cgen}）ではないか、active ではありません（退任した統括）。何も書いていません"
    return 1
  fi
  cur="$(oe_lease_get "$SR_LID")" || { _sr_err "自分の lease（${SR_LID}）を読めません。何も書いていません"; return 1; }
  bpid="$(printf '%s' "$cur" | jq -r --argjson g "$cgen" '.generations[] | select(.generation==$g) | (.binding.pid // "") | tostring')"
  bst="$(printf '%s' "$cur" | jq -r --argjson g "$cgen" '.generations[] | select(.generation==$g) | (.binding.started // "")')"
  if [ "$bpid" != "$SR_PID" ] || [ "$(_oe_tpi_norm "$bst")" != "$(_oe_tpi_norm "$SR_ST")" ]; then
    _sr_err "lease（${SR_LID}）のいまの generation の binding（pid ${bpid:-無し}）が自分のプロセス（pid ${SR_PID}）ではありません。別のペインで復帰したなら oe recover を先に実行します。何も書いていません"
    return 1
  fi
  pst="$(oe_tpi_proc_state "$SR_PID" "$SR_ST")"
  [ "$pst" = alive ] || { _sr_err "自分のプロセス（pid ${SR_PID}）が生きていることを確かめられません（${pst}）。何も書いていません"; return 1; }
  rc=0; oe_tpi_verify_pane "$SR_SELF" "$SR_PID" "$SR_ST" >/dev/null 2>&1 || rc=$?
  case "$rc" in
    0) ;;
    1) _sr_err "自分のペイン（${SR_SELF}）のフォアグラウンドのプロセスが自分（pid ${SR_PID}）ではありません。TMUX_PANE が別のペインを指しています。何も書いていません"; return 1 ;;
    *) _sr_err "自分のペイン（${SR_SELF}）のフォアグラウンドのプロセスを確かめられません（rc=${rc}）。何も書いていません"; return 1 ;;
  esac
  lws="$(printf '%s' "$cur" | jq -r '.workspace // ""')"
  ws="${SR_WS:-$(pwd)}"
  if ! _sr_same_dir "$lws" "$ws"; then
    _sr_err "自分の lease（${SR_LID}）の workspace（${lws}）が、この付け替えの workspace（${ws}）と違います。-w に統括のワークスペースを渡してください。何も書いていません"
    return 1
  fi
  SR_WSR="$(_oe_lease_realdir "$lws")"
  SR_GEN="$cgen"
  SR_EPOCH="$(printf '%s' "$cur" | jq -r '.epoch')"
  SR_OLD="$(printf '%s' "$cur" | jq -r '.supervisor_name // ""')"
  SR_CUR="$cur"
  SR_JF="$(oe_supervisor_rename_journal path "$SR_WSR" "$SR_LID")"
  return 0
}

_sr_set_dirs() { # <元の名前> <新しい名前>
  SR_OLD_DIR="$(oe_supervisor_dir "$SR_WSR" "$1")"
  SR_NEW_DIR="$(oe_supervisor_dir "$SR_WSR" "$2")"
  SR_SUP_DIR="${SR_WSR}/.oe/${OE_SUPERVISOR_DIRNAME}"
}

# 同じワークスペースの、ほかの名前の無い開いた統括の lease（名前の無い統括の付け替えで、.oe/ 直下が誰のものか決まらない）
_sr_other_unnamed() {
  local f row lid lws
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    row="$(jq -r 'select(.state=="open" and .kind=="supervisor" and (.supervisor_name // "")=="") | [.lease_id, .workspace] | @tsv' "$f" 2>/dev/null)" || continue
    [ -n "$row" ] || continue
    IFS="$_OE_TPI_TAB" read -r lid lws <<< "$row"
    [ "$lid" != "$SR_LID" ] || continue
    [ "$(_oe_lease_realdir "$lws")" = "$SR_WSR" ] || continue
    printf '%s\n' "$lid"
  done
}

# --- 断る条件（DJ-4・何も書かない）---
_sr_checks() {
  local ds msg rc f others o bdir e fb alt
  ds="$(oe_lease_declaration_state "$SR_CUR")" || true
  if [ "$ds" = valid ]; then
    _sr_err "いまの generation に有効な退任の申告があります（交代の途中）。交代を終えるか、申告が期限を過ぎてから実行します。何も書いていません"
    return 1
  fi
  if [ -L "$SR_BOARD" ] || [ ! -f "$SR_BOARD" ]; then
    _sr_err "席の宣言（${SR_BOARD}）が通常のファイルではありません（無い・symlink・フォルダ）。何も書いていません"
    return 1
  fi
  bdir="$(cd -P "$(dirname "$SR_BOARD")" 2>/dev/null && pwd -P)" || bdir=""
  SR_BOARD_BASE="$(basename "$SR_BOARD")"
  # 大文字と小文字を区別しない作業層で、別の綴りの席の宣言を渡されたときは、フォルダの中の実際の綴りにそろえる（移す一覧は
  # 綴りで選ぶので、渡された綴りのままだと席の宣言が一覧から外れる）。渡された綴りがフォルダの一覧にそのままあれば、それを
  # 使う（同じ inode のハードリンクの別の名前を選ばない・実装SO の2回目の指摘）。
  if [ -n "$bdir" ] && ! _sr_listed "$bdir" "$SR_BOARD_BASE"; then
    # 同じファイルを指す名前のうち、綴りをそろえて渡された名前と同じものを先に選び、無いときだけほかの名前を使う（ハードリンクの
    # 別の名前を選ばない・実装SO の3回目の指摘）。
    fb="$(_oe_sd_fold "$SR_BOARD_BASE")"; alt=""
    for e in "$bdir"/* "$bdir"/.*; do
      case "${e##*/}" in .|..) continue ;; esac
      if [ -f "$e" ] && [ ! -L "$e" ] && [ "$e" -ef "$SR_BOARD" ]; then
        if [ "$(_oe_sd_fold "${e##*/}")" = "$fb" ]; then alt=""; SR_BOARD_BASE="${e##*/}"; break; fi
        [ -n "$alt" ] || alt="${e##*/}"
      fi
    done
    [ -z "$alt" ] || SR_BOARD_BASE="$alt"
  fi
  SR_BOARD_ABS="${bdir}/${SR_BOARD_BASE}"
  if [ -z "$bdir" ] || ! _sr_same_dir "$bdir" "$SR_OLD_DIR"; then
    _sr_err "席の宣言（${SR_BOARD}）が、いまの名前の置き場（${SR_OLD_DIR}）の直下にありません。何も書いていません"
    return 1
  fi
  if ! oe_supervisor_board_matches "$SR_BOARD_ABS" "$SR_OLD" "$SR_WSR"; then
    _sr_err "席の宣言（${SR_BOARD}）が、lease の名前（${SR_OLD:-名前なし}）とワークスペースに合いません。何も書いていません"
    return 1
  fi
  if [ "$(oe_seat_resolve "$SR_BOARD_ABS")" != "$SR_SELF" ]; then
    _sr_err "席の宣言（${SR_BOARD}）の「現統括」の行が自分のペイン（${SR_SELF}）を指していません。交代の途中か、別の統括の席の宣言です。何も書いていません"
    return 1
  fi
  if [ "$SR_NAME" = "$SR_OLD" ]; then
    _sr_err "統括の名前はもう「${SR_NAME}」です。何も書いていません"; return 1
  fi
  rc=0; msg="$(oe_lease_name_check "$SR_WSR" "$SR_NAME" "$SR_LID" 2>&1 >/dev/null)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    _sr_err "${msg:-名前「${SR_NAME}」は使えません}。何も書いていません"; return 1
  fi
  if [ -z "$SR_OLD" ]; then
    others="$(_sr_other_unnamed)"
    if [ -n "$others" ]; then
      for o in $others; do
        _sr_err "同じワークスペースに、ほかの名前の無い開いた統括の lease（${o}）があります。.oe/ 直下のファイルがどちらのものか決まらないので付け替えません。閉じ忘れなら oe lease close ${o} を実行します"
      done
      _sr_err "何も書いていません"
      return 1
    fi
  fi
  if [ -e "${SR_OLD_DIR}/${OE_SUPERVISOR_CLOSED_MARK}" ] || [ -L "${SR_OLD_DIR}/${OE_SUPERVISOR_CLOSED_MARK}" ]; then
    _sr_err "いまの名前の置き場（${SR_OLD_DIR}）には、付け替えで閉じた印があります。何も書いていません"; return 1
  fi
  _sr_file_checks || return 1
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if o="$(oe_lease_declarations_for "${SR_OLD_DIR}/${f}" 2>/dev/null)"; then
      o="$(printf '%s\n' "$o" | grep -vxF -- "$SR_LID" || true)"
      if [ -n "$o" ]; then
        _sr_err "移すファイル（${SR_OLD_DIR}/${f}）を、ほかの統括の lease（$(printf '%s' "$o" | tr '\n' ' ')）の退任の申告が指しています。その交代が終わってから実行します。何も書いていません"
        return 1
      fi
    fi
  done <<EOF
$SR_FILES
EOF
  return 0
}

# 移すファイルの一覧を作り、ファイルごとの断る条件（退避先がすでにある・新しい置き場がすでにある）を当てる
_sr_file_checks() {
  local f nmax n1
  SR_FILES="$(oe_supervisor_owned_files "$SR_OLD_DIR" "$SR_BOARD_ABS")" || { _sr_err "いまの名前の置き場（${SR_OLD_DIR}）がありません。何も書いていません"; return 1; }
  SR_SKIPPED="$(oe_supervisor_owned_skipped "$SR_OLD_DIR" "$SR_BOARD_ABS")" || SR_SKIPPED=""
  # 手順8 は、元のファイルを <名前>.renamed-to-<新しい名前> に変え、記録に無いファイルを一時の名前（.supervisor-rename-tmp-<nonce>-<名前>）で
  # 写す。どちらかがファイル名の長さの上限を超えると、境のあとで止まってもう一度実行しても進めないので、境の前のここで断る。
  nmax="$(getconf NAME_MAX "$SR_OLD_DIR" 2>/dev/null)" || nmax=""
  case "$nmax" in ''|*[!0-9]*) nmax=255 ;; esac
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [ -e "${SR_OLD_DIR}/${f}.renamed-to-${SR_NAME}" ] || [ -L "${SR_OLD_DIR}/${f}.renamed-to-${SR_NAME}" ]; then
      _sr_err "元のファイルの名前を変えた先（${SR_OLD_DIR}/${f}.renamed-to-${SR_NAME}）がもうあります。何も書いていません"
      return 1
    fi
    _sr_bytes "${f}.renamed-to-${SR_NAME}"; n1="$_SR_NB"
    _sr_bytes ".supervisor-rename-tmp-0123456789abcdef-${f}"
    if [ "$n1" -gt "$nmax" ] || [ "$_SR_NB" -gt "$nmax" ]; then
      _sr_err "移すファイルの名前（${f}）が長く、閉じた名前か一時の名前がファイル名の長さの上限（${nmax} バイト）を超えます。短い名前にしてから実行します。何も書いていません"
      return 1
    fi
  done <<EOF
$SR_FILES
EOF
  if [ -e "$SR_NEW_DIR" ] || [ -L "$SR_NEW_DIR" ]; then
    _sr_err "新しい名前の置き場（${SR_NEW_DIR}）がもうあります。何も書いていません"; return 1
  fi
  SR_FILES_JSON="$(printf '%s\n' "$SR_FILES" | jq -Rnc '[inputs | select(length > 0)]')"
  return 0
}

_sr_dry_report() {
  local f
  _sr_say "確かめた結果: 付け替えられます（lease ${SR_LID}・${SR_OLD:-名前なし} から ${SR_NAME} へ）。何も書いていません"
  _sr_say "元の置き場: ${SR_OLD_DIR}"
  _sr_say "新しい置き場: ${SR_NEW_DIR}"
  _sr_say "移すファイル:"
  while IFS= read -r f; do [ -z "$f" ] || _sr_say "  ${f}"; done <<EOF
$SR_FILES
EOF
  if [ -n "$SR_SKIPPED" ]; then
    _sr_say "集合の名前に当たるが通常のファイルでないので移さないもの:"
    printf '%s\n' "$SR_SKIPPED" | sed 's/^/  /'
  fi
}

# ほかの開いた統括の lease の退任の申告を、lease を1つずつそのロックを取って読み直し、移すファイルを指していないかを見る（手順2）
_sr_other_decls_locked() {
  local f lock rec h lid p hit=""
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    lid="$(basename "$f" .json)"
    [ "$lid" != "$SR_LID" ] || continue
    # 委譲の lease と閉じた lease は読まない（判断ボードのロックを持つ時間と、関係の無い lease のロックで止まる形を減らす）。
    # lease の kind は変わらず、閉じた lease は開かないので、ロックを取らずに絞ってよい。
    jq -e 'select(.state == "open" and .kind == "supervisor")' "$f" >/dev/null 2>&1 || continue
    lock="${f}.lock"
    _oe_lease_lock "$lock" || { _sr_err "lease（${lid}）のロックを取れません"; return 2; }
    rec="$(cat "$f" 2>/dev/null)" || rec=""
    _oe_lease_unlock "$lock"
    [ -n "$rec" ] || continue
    oe_lease_declaration_state "$rec" >/dev/null 2>&1 || continue
    h="$(printf '%s' "$rec" | jq -r '.current_generation as $g | [.generations[] | select(.generation == $g) | .retire_declaration.handoff // empty] | first // empty' 2>/dev/null)" || h=""
    [ -n "$h" ] || continue
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      p="${SR_OLD_DIR}/${p}"
      if [ "$h" = "$p" ] || [ "$h" -ef "$p" ]; then hit="${hit}${lid} "; break; fi
    done <<EOF
$SR_FILES
EOF
  done
  [ -z "$hit" ] || { _sr_err "移すファイルを、ほかの統括の lease（${hit% }）の退任の申告が指しています"; return 1; }
  return 0
}

# --- 戻し方（境の前）---
# 呼ぶ前に、判断ボードの書き込みのロックと記録の横のロックを持っている。名前のロックは持たない。
_sr_rollback() { # <記録の JSON>
  local j="$1" nonce work out rc=0
  nonce="$(printf '%s' "$j" | jq -r '.nonce // ""')"; work="$(printf '%s' "$j" | jq -r '.work_dir // ""')"
  out="$(_sr_py rollback "$SR_SUP_DIR" "$work" "$SR_NEW_DIR" "$nonce" "$j")" || rc=$?
  case "$rc" in
    0) ;;
    3)
      _sr_err "作業用のフォルダ（${work}）に、付け替えの記録に無いファイルがあるので、消さずに止まりました: $(printf '%s' "$out" | jq -r '.unknown | join(" ")' 2>/dev/null)"
      _sr_err "中身を確かめてから、記録に無いファイルを別の場所へ動かし、oe register rename をもう一度実行すると戻します（ls -la $(_sr_q "$work")）"
      return 1 ;;
    *) _sr_err "この回が作ったものを消せませんでした（rc=${rc}）。oe register rename をもう一度実行すると続けます"; return 1 ;;
  esac
  rm -f "${SR_JF}".tmp.* 2>/dev/null || true
  rc=0; oe_supervisor_rename_journal remove "$SR_WSR" "$SR_LID" "$nonce" || rc=$?
  case "$rc" in 0|1) ;; *) _sr_err "付け替えの記録（${SR_JF}）を消せませんでした（rc=${rc}）"; return 1 ;; esac
  return 0
}

# 境の前に失敗した: この回が作ったものを消して、もとの名前のまま止まる
_sr_abort() { # <理由>
  local j
  [ -z "${1:-}" ] || _sr_err "$1"
  j="$(oe_supervisor_rename_journal read "$SR_WSR" "$SR_LID" 2>/dev/null)" || j=""
  if [ -n "$j" ]; then
    if _sr_rollback "$j"; then
      _sr_err "この回が作ったものを消しました。名前はもとの「${SR_OLD:-名前なし}」のままです"
    fi
  fi
  oe_board_lock_release; oe_rename_jlock_release
  return 1
}

# --- 手順2〜6 ---
_sr_run() {
  local rc nonce j hashes out exist=false llock lcur
  oe_rename_pause 1
  _sr_times 2
  rc=0; oe_rename_jlock_hold "$SR_WSR" "$SR_LID" 2 || rc=$?
  case "$rc" in
    0) ;;
    # 記録はまだ無いので、付け替えが走っていると言い切らず、ほかの処理がロックを持っていると出す（実装SO の3回目の指摘）
    75) _sr_err "$(oe_rename_state_text "$(oe_rename_state "$SR_WSR" "$SR_LID" busy)")"; _sr_err "何も書いていません"; return 1 ;;
    *) _sr_err "付け替えの記録の横のロックを取れません（rc=${rc}）。何も書いていません"; return 1 ;;
  esac
  rc=0; oe_board_lock_hold "$SR_WSR" 30 || rc=$?
  if [ "$rc" -ne 0 ]; then
    oe_rename_jlock_release
    if [ "$rc" -eq 75 ]; then _sr_err "判断ボードの書き込みのロックが30秒で取れませんでした（合わせ直しか台帳への書き込みが続いています）。もう一度実行します。何も書いていません"
    else _sr_err "判断ボードの書き込みのロックを取れません（rc=${rc}）。何も書いていません"; fi
    return 1
  fi
  if [ -e "$SR_JF" ] || [ -L "$SR_JF" ]; then
    oe_board_lock_release; oe_rename_jlock_release
    _sr_err "確かめたあとで、この lease の付け替えの記録ができていました。もう一度実行します。何も書いていません"; return 1
  fi
  if ! _sr_file_checks; then oe_board_lock_release; oe_rename_jlock_release; return 1; fi
  nonce="$(od -An -N8 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')"
  [ -n "$nonce" ] || nonce="$$$RANDOM$RANDOM"
  SR_WORK="${SR_WSR}/.oe/${OE_SUPERVISOR_RENAME_PREFIX}${SR_LID}-${nonce}.d"
  if [ -d "$SR_SUP_DIR" ]; then exist=true; fi
  j="$(jq -cn --arg lid "$SR_LID" --argjson gen "$SR_GEN" --argjson ep "$SR_EPOCH" --arg nonce "$nonce" \
        --argjson pid "$$" --arg st "$(oe_tpi_proc_started "$$" 2>/dev/null)" --arg old "$SR_OLD" --arg new "$SR_NAME" \
        --arg od "$SR_OLD_DIR" --arg nd "$SR_NEW_DIR" --arg board "$SR_BOARD_ABS" --argjson files "$SR_FILES_JSON" \
        --arg work "$SR_WORK" --argjson ex "$exist" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '{format:1, lease_id:$lid, generation:$gen, epoch:$ep, nonce:$nonce, pid:$pid, started:$st, old_name:$old,
          new_name:$new, old_dir:$od, new_dir:$nd, board:$board, files:$files, hashes:{}, work_dir:$work,
          supervisors_existed:$ex, phase:"copying", created_at:$now}')" \
    || { oe_board_lock_release; oe_rename_jlock_release; _sr_err "付け替えの記録を組み立てられません。何も書いていません"; return 1; }
  # 記録は lease のロックの中で、lease が開いていて 1 で覚えた epoch のままであることを見てから置く（実装SO の1回目の指摘）。
  # oe-lease close は、記録が無ければ記録の横のロックを取らず、lease のロックの中で記録を見てから閉じる。記録を置くのと閉じるのを
  # lease のロックで前後に分け、閉じたあとなら記録を置かずに止まり、置いたあとなら close がロックの中で記録を見て止まるようにする
  # （閉じた lease に途中の記録が残ってもう一度実行できなくなる形を作らない）。
  llock="$(_oe_lease_file "$SR_LID").lock"
  if ! _oe_lease_lock "$llock"; then
    oe_board_lock_release; oe_rename_jlock_release
    _sr_err "lease（${SR_LID}）のロックを取れません。もう一度実行します。何も書いていません"; return 1
  fi
  lcur="$(cat "$(_oe_lease_file "$SR_LID")" 2>/dev/null)" || lcur=""
  if [ -z "$lcur" ] || [ "$(printf '%s' "$lcur" | jq -r '.state // ""')" != open ] \
     || [ "$(printf '%s' "$lcur" | jq -r '.epoch | tostring')" != "$SR_EPOCH" ]; then
    _oe_lease_unlock "$llock"; oe_board_lock_release; oe_rename_jlock_release
    _sr_err "lease（${SR_LID}）が、確かめたあとで閉じたか書き換わりました。oe lease show ${SR_LID} で確かめてからもう一度実行します。何も書いていません"
    return 1
  fi
  rc=0; oe_supervisor_rename_journal create "$SR_WSR" "$SR_LID" "$j" || rc=$?
  _oe_lease_unlock "$llock"
  if [ "$rc" -ne 0 ]; then
    oe_board_lock_release; oe_rename_jlock_release
    _sr_err "付け替えの記録（${SR_JF}）を置けません（rc=${rc}）。何も書いていません"; return 1
  fi
  _sr_crash_at 2; oe_rename_pause 2
  _sr_fail_at 2 && { _sr_abort "試験用の差し替えで、手順2で止めました"; return 1; }
  rc=0; _sr_other_decls_locked || rc=$?
  [ "$rc" -eq 0 ] || { _sr_abort "退任の申告を確かめられないか、移すファイルを指す申告がありました。もう一度実行するか、その交代が終わってから実行します"; return 1; }

  # 3: 作業用のフォルダに写し、ハッシュを確かめる
  oe_rename_pause 3
  rc=0; hashes="$(_sr_py copy "$SR_WORK" "$nonce" "$SR_OLD_DIR" "$SR_FILES_JSON")" || rc=$?
  [ "$rc" -eq 0 ] || { _sr_abort "移すファイルを作業用のフォルダへ写せませんでした（写すあいだに元が書き換わったか、書けない）。もう一度実行します"; return 1; }
  j="$(printf '%s' "$j" | jq -c --argjson h "$hashes" '.hashes = $h')"
  oe_supervisor_rename_journal update "$SR_WSR" "$SR_LID" "$j" || { _sr_abort "付け替えの記録を書き換えられません"; return 1; }
  _sr_crash_at 3
  _sr_fail_at 3 && { _sr_abort "試験用の差し替えで、手順3で止めました"; return 1; }

  # 4: 名前のロックの中で名前を確かめ直し、新しい置き場へ一度に移す
  oe_rename_pause 4
  oe_lease_names_lock || { _sr_abort "名前のロックを取れません（ほかの統括の登録が続いています）。もう一度実行します"; return 1; }
  if _sr_fail_at 4; then oe_lease_names_unlock; _sr_abort "試験用の差し替えで、手順4で止めました"; return 1; fi
  rc=0; out="$(oe_lease_name_check "$SR_WSR" "$SR_NAME" "$SR_LID" 2>&1 >/dev/null)" || rc=$?
  if [ "$rc" -ne 0 ]; then oe_lease_names_unlock; _sr_abort "${out:-名前「${SR_NAME}」は使えなくなりました}"; return 1; fi
  if [ -z "$SR_OLD" ] && [ -n "$(_sr_other_unnamed)" ]; then
    oe_lease_names_unlock; _sr_abort "同じワークスペースに、ほかの名前の無い開いた統括の lease ができました"; return 1
  fi
  oe_rename_pause 4n
  if [ ! -d "$SR_SUP_DIR" ]; then
    mkdir "$SR_SUP_DIR" 2>/dev/null || [ -d "$SR_SUP_DIR" ] \
      || { oe_lease_names_unlock; _sr_abort "統括ごとのフォルダの置き場（${SR_SUP_DIR}）を作れません"; return 1; }
  fi
  rc=0; _sr_py move "$SR_WORK" "$SR_NEW_DIR" "$nonce" || rc=$?
  oe_lease_names_unlock
  [ "$rc" -eq 0 ] || { _sr_abort "作業用のフォルダを新しい置き場（${SR_NEW_DIR}）へ移せませんでした（同じ名前のフォルダができていた）"; return 1; }
  _sr_crash_at 4
  _sr_fail_at 4m && { _sr_abort "試験用の差し替えで、手順4の移したあとで止めました"; return 1; }

  # 5: 写すあいだに元が増えたか書き換わったかを見る
  oe_rename_pause 5
  rc=0; out="$(_sr_py check "$SR_OLD_DIR" "$j" "$(oe_supervisor_owned_files "$SR_OLD_DIR" "$SR_BOARD_ABS" | jq -Rnc '[inputs | select(length > 0)]')")" || rc=$?
  if [ "$rc" -ne 0 ]; then
    _sr_abort "写すあいだに元が増えたか書き換わりました（増えた: $(printf '%s' "$out" | jq -r '.extra | join(" ")' 2>/dev/null)・書き換わった: $(printf '%s' "$out" | jq -r '.changed | join(" ")' 2>/dev/null)）。もう一度実行します"
    return 1
  fi
  _sr_crash_at 5
  _sr_fail_at 5 && { _sr_abort "試験用の差し替えで、手順5で止めました"; return 1; }

  # 6: lease の名前を書き換える（境）
  oe_rename_pause 6
  _sr_fail_at 6 && { _sr_abort "試験用の差し替えで、手順6の lease を書く前で止めました"; return 1; }
  rc=0; oe_lease_set_supervisor_name "$SR_LID" "$SR_EPOCH" "$SR_GEN" "$SR_OLD" "$SR_NAME" "$SR_PID" "$SR_ST" || rc=$?
  case "$rc" in
    0) ;;
    3)  _sr_abort "lease が、確かめたあとで書き換わりました（交代が進んだか、名前が変わった）。oe lease show ${SR_LID} で確かめてからもう一度実行します"; return 1 ;;
    4)  _sr_abort "lease のロックを取れません。もう一度実行します"; return 1 ;;
    5)  _sr_abort "lease のいまの binding が自分ではなくなりました"; return 1 ;;
    7)  _sr_abort "lease が閉じたか、いまの generation が active ではなくなりました"; return 1 ;;
    12) _sr_abort "lease に有効な退任の申告ができました（交代の途中）"; return 1 ;;
    *)  _sr_abort "lease の名前を書き換えられません（rc=${rc}）"; return 1 ;;
  esac
  _sr_crash_at 6
  SR_J="$j"
  _sr_finish_from 7
}

# --- 手順7〜12（境のあと。もう一度実行したときもここから入る）---
_sr_finish_from() { # <手順>
  local step="$1" rc out j names nonce disp=0 jrm=0
  j="$(oe_supervisor_rename_journal read "$SR_WSR" "$SR_LID" 2>/dev/null)" || j="$SR_J"
  nonce="$(printf '%s' "$j" | jq -r '.nonce // ""')"
  if [ "$step" -le 7 ]; then
    j="$(printf '%s' "$j" | jq -c '.phase = "committed"')"
    oe_supervisor_rename_journal update "$SR_WSR" "$SR_LID" "$j" \
      || { _sr_err "付け替えの記録の段を committed にできません。名前は「${SR_NAME}」になりました。oe register rename をもう一度実行すると続けます"; oe_board_lock_release; oe_rename_jlock_release; return 1; }
    rm -f "${SR_NEW_DIR}/.supervisor-rename-op" 2>/dev/null || true
    _sr_crash_at 7; oe_rename_pause 7
  fi
  if [ "$step" -le 8 ]; then
    oe_rename_pause 8
    rm -f "${SR_NEW_DIR}/.supervisor-rename-op" 2>/dev/null || true
    rm -f "${SR_OLD_DIR}/${OE_SUPERVISOR_CLOSED_MARK}".tmp.* 2>/dev/null || true
    names="$(oe_supervisor_owned_files "$SR_OLD_DIR" "$SR_BOARD_ABS" | jq -Rnc '[inputs | select(length > 0)]')"
    rc=0; out="$(_sr_py close "$SR_OLD_DIR" "$SR_NEW_DIR" "$SR_NAME" "$SR_LID" "$j" "$names")" || rc=$?
    SR_CLOSE_OUT="$out"
    if [ "$rc" -ne 0 ]; then
      oe_board_lock_release; oe_rename_jlock_release
      _sr_close_conflict "$rc" "$out"
      return 1
    fi
    _sr_crash_at 8
  fi
  if [ "$step" -le 9 ]; then
    j="$(printf '%s' "$j" | jq -c '.phase = "closed"')"
    oe_supervisor_rename_journal update "$SR_WSR" "$SR_LID" "$j" \
      || { oe_board_lock_release; oe_rename_jlock_release; _sr_err "付け替えの記録の段を closed にできません。名前は「${SR_NAME}」になりました。oe register rename をもう一度実行すると続けます"; return 1; }
    oe_board_lock_release
    _sr_times 9
    _sr_crash_at 9
  fi
  oe_rename_pause 10
  _sr_display || disp=1
  _sr_crash_at 10
  if [ "$disp" -eq 0 ]; then
    rc=0; oe_supervisor_rename_journal remove "$SR_WSR" "$SR_LID" "$nonce" closed || rc=$?
    # rc 1 は記録がもう無いことなので、消せたのと同じに扱う（_sr_rollback と同じ・実装SO の2回目の指摘）
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then
      _sr_err "付け替えの記録（${SR_JF}）を消せませんでした（rc=${rc}）。oe register rename をもう一度実行すると消します"; jrm=1
    fi
    rm -f "${SR_JF}".tmp.* 2>/dev/null || true
  fi
  oe_rename_jlock_release
  _sr_crash_at 11
  _sr_report "$disp"
  [ "$disp" -eq 0 ] && [ "$jrm" -eq 0 ] || return 1
  return 0
}

_sr_close_conflict() { # <rc> <出力>
  local rc="$1" out="$2" n r
  _sr_err "名前は「${SR_NAME}」になりました（lease を書き換えた）。元のファイルを閉じる途中で止まりました"
  if [ "$rc" -eq 4 ]; then
    while IFS="$_OE_TPI_TAB" read -r n r; do
      [ -n "$n" ] || continue
      case "$r" in
        both-changed)
          _sr_err "  ${n}: 元と新しい置き場の両方が書き換わっています。どちらを採るかを決め、2つを同じにしてからもう一度実行します（diff $(_sr_q "${SR_OLD_DIR}/${n}") $(_sr_q "${SR_NEW_DIR}/${n}")）" ;;
        new-missing)
          _sr_err "  ${n}: 新しい置き場のファイルがありません。元を新しい置き場へ写してからもう一度実行します（cp -p $(_sr_q "${SR_OLD_DIR}/${n}") $(_sr_q "${SR_NEW_DIR}/${n}")）" ;;
        closed-name-exists)
          _sr_err "  ${n}: 元のファイルと、名前を変えた先（${n}.renamed-to-${SR_NAME}）の両方があり、別のファイルです。上書きせずに止まりました。どちらを残すかを確かめます（ls -li $(_sr_q "${SR_OLD_DIR}")）" ;;
        link-but-new-differs)
          _sr_err "  ${n}: 前の回が名前を変える途中で止まっていて、新しい置き場の中身が元と違います（diff $(_sr_q "${SR_OLD_DIR}/${n}") $(_sr_q "${SR_NEW_DIR}/${n}")）" ;;
        *)
          _sr_err "  ${n}: 閉じられません（${r}）" ;;
      esac
    done <<EOF
$(printf '%s' "$out" | jq -r '.conflicts[] | [.name, .reason] | @tsv' 2>/dev/null)
EOF
    _sr_err "このあいだ、ほかの統括の判断ボードの合わせ直しは、付け替えの記録で止まります。解けるのは、この統括が oe register rename --name ${SR_NAME} --board $(_sr_q "$SR_BOARD_ABS") をもう一度実行することです"
  else
    _sr_err "元のファイルを閉じられませんでした（rc=${rc}）。oe register rename をもう一度実行すると続けます"
  fi
}

# --- 手順10: セッション名と登記の label（DJ-7・DJ-8）---
_sr_display() {
  local nb gn nm rid rf got key lf ok=0 rc
  SR_DISP_NOTES=""
  nb="${SR_NEW_DIR}/${SR_BOARD_BASE}"
  if [ "${SR_AGENT:-claude}" = claude ]; then
    if [ -z "$SR_SID" ]; then
      SR_DISP_NOTES="${SR_DISP_NOTES}セッション名の要求を書けません（CLAUDE_CODE_SESSION_ID が無い）。"; ok=1
    else
      gn="$(grep -m1 -- '現統括:' "$nb" 2>/dev/null | grep -oE '統括\*{0,2}[0-9]+代目' | head -1 | grep -oE '[0-9]+' || true)"
      nm="$(oe_session_title_supervisor_name "$SR_WSR" "$gn" "$SR_NAME")" || nm=""
      rid="$(oe_session_title_request_id "$SR_LID" "$SR_GEN" "$SR_NAME")"
      if [ -n "$nm" ] && oe_session_title_request "$SR_SID" "$rid" "$nm"; then
        rf="${OE_SESSION_TITLE_DIR}/$(printf '%s' "$SR_SID" | tr -c 'A-Za-z0-9' '_').json"
        got="$(jq -r '.request_id // ""' "$rf" 2>/dev/null)" || got=""
        if [ "$got" = "$rid" ]; then SR_TITLE="$nm"
        else SR_DISP_NOTES="${SR_DISP_NOTES}セッション名の要求を読み直すと、別の要求（${got:-読めない}）でした。"; ok=1; fi
      else
        SR_DISP_NOTES="${SR_DISP_NOTES}セッション名の要求を書けませんでした。"; ok=1
      fi
    fi
  fi
  rc=0; oe_reg_set_label "$SR_SELF" "cockpit ${SR_NAME}" "$SR_WSR" 2>/dev/null || rc=$?
  key="$(_oe_reg_key "$SR_SELF")"; lf="${OE_DELEGATE_STATE_DIR}/${key}.json"
  if [ "$rc" -eq 0 ] && [ "$(jq -r '.label // ""' "$lf" 2>/dev/null)" = "cockpit ${SR_NAME}" ]; then :
  elif [ "$rc" -eq 3 ]; then
    SR_DISP_NOTES="${SR_DISP_NOTES}登記の行（${lf}）が読めないので label を書いていません。oe register root --label 'cockpit ${SR_NAME}' --name ${SR_NAME} --force -w $(_sr_q "$SR_WSR") を実行してから oe register rename をもう一度実行します。"
    ok=1
  else
    SR_DISP_NOTES="${SR_DISP_NOTES}登記の label を書けませんでした（rc=${rc}）。"; ok=1
  fi
  return "$ok"
}

# --- 生きた子（DJ-13）---
_sr_children() {
  local f row cid clabel bpid bst live pane plabel fg fgp lease_pids=""
  SR_CH_LEASE=""; SR_CH_REG=""
  for f in "$OE_LEASE_DIR"/*.json; do
    [ -f "$f" ] || continue
    row="$(jq -r --arg p "$SR_LID" 'select(.state=="open" and (.parent_lease_id // "")==$p) | .current_generation as $g
      | ([.generations[] | select(.generation==$g)] | first) as $c
      | [.lease_id, ((.label // "") | gsub("[\n\r\u001f]"; " ")), (($c.binding.pid // "") | tostring), ($c.binding.started // "")] | join("\u001f")' "$f" 2>/dev/null)" || continue
    [ -n "$row" ] || continue
    IFS=$'\037' read -r cid clabel bpid bst <<< "$row"
    [ -n "$bpid" ] && [ "$(oe_tpi_proc_state "$bpid" "$bst")" = alive ] || continue
    SR_CH_LEASE="${SR_CH_LEASE}lease ${cid}（${clabel:-label なし}）
"
    lease_pids="${lease_pids} ${bpid} "
  done
  live="$(tmux list-panes -a -F '#{pane_id}' 2>/dev/null)" || live=""
  [ -n "${OE_DELEGATE_STATE_DIR:-}" ] && [ -d "$OE_DELEGATE_STATE_DIR" ] || return 0
  for f in "$OE_DELEGATE_STATE_DIR"/*.json; do
    [ -f "$f" ] || continue
    row="$(jq -r --arg s "$SR_SELF" 'select((.parent_pane // "")==$s) | [.pane, (.label // "")] | @tsv' "$f" 2>/dev/null)" || continue
    [ -n "$row" ] || continue
    IFS="$_OE_TPI_TAB" read -r pane plabel <<< "$row"
    printf '%s\n' "$live" | grep -qxF -- "$pane" || continue
    fg="$(oe_tpi_pane_foreground "$pane" 2>/dev/null)" || fg=""
    fgp="${fg%%"$_OE_TPI_TAB"*}"
    if [ -n "$fgp" ]; then case "$lease_pids" in *" ${fgp} "*) continue ;; esac; fi
    SR_CH_REG="${SR_CH_REG}${pane}（${plabel:-label なし}）
"
  done
  return 0
}

# --- 手順12: 出力 ---
_sr_report() { # <表示の反映が済まなかったら 1>
  local n
  if [ "$1" -eq 0 ]; then
    _sr_say "統括の名前を「${SR_NAME}」にしました（lease ${SR_LID}・もとは ${SR_OLD:-名前なし}）。"
  else
    _sr_say "統括の名前は「${SR_NAME}」になりました（lease ${SR_LID}）。表示の反映が済んでいません: ${SR_DISP_NOTES}"
    _sr_say "付け替えの記録（${SR_JF}）は段 closed のまま残しました。反映を直してから oe register rename --name ${SR_NAME} --board $(_sr_q "${SR_NEW_DIR}/${SR_BOARD_BASE}") をもう一度実行すると消します。"
  fi
  [ -z "${SR_TITLE:-}" ] || _sr_say "セッション名の要求を書きました（${SR_TITLE}。次のプロンプトで付きます）。登記の label は cockpit ${SR_NAME} です。"
  _sr_say "新しいパス:"
  _sr_say "  席の宣言: ${SR_NEW_DIR}/${SR_BOARD_BASE}"
  for n in handoff.md board.json board-ledger.jsonl board-merged.json; do
    if [ -f "${SR_NEW_DIR}/${n}" ]; then _sr_say "  ${n}: ${SR_NEW_DIR}/${n}"; fi
  done
  if [ -n "${SR_CLOSE_OUT:-}" ]; then
    n="$(printf '%s' "$SR_CLOSE_OUT" | jq -r '.missing_orig | join(" ")' 2>/dev/null)"
    [ -z "$n" ] || _sr_say "元の置き場に無かったので、新しい置き場のものを残したファイル: ${n}"
  fi
  if [ -n "${SR_SKIPPED:-}" ]; then
    _sr_say "集合の名前に当たるが通常のファイルでないので、元の置き場に残したもの: $(printf '%s\n' "$SR_SKIPPED" | cut -f1 | tr '\n' ' ')"
  fi
  _sr_children
  if [ -n "$SR_CH_LEASE$SR_CH_REG" ]; then
    _sr_say "生きた子（宛先のペインは変わらないので、送る先は同じです）:"
    [ -z "$SR_CH_LEASE" ] || { _sr_say "  この lease を親に持つ子:"; printf '%s' "$SR_CH_LEASE" | sed 's/^/    /'; }
    [ -z "$SR_CH_REG" ] || { _sr_say "  登記にだけこのペインの下にいる子:"; printf '%s' "$SR_CH_REG" | sed 's/^/    /'; }
    _sr_say "  子に伝える1行の案: 統括の名前が ${SR_NAME} になった。oe tree の root は cockpit ${SR_NAME} と出る。宛先のペインは変わらない"
  fi
  _sr_say "次にやること:"
  _sr_say "  - 判断ボードの合わせ直しは、judgment-board-flow スキルの merge.py で merge ${SR_WSR} --header ${SR_NAME} を実行する。付け替えのあとの最初の公開は、merge.py latest-url の URL へ出す"
  _sr_say "  - OE_BOARD_FILE か OE_HANDOFF_FILE を使っていれば、新しいパスにする。引き継ぎ文書と席の宣言の本文に書いた古いパスは、手で直す"
}

# --- 落ちたあとの再実行（DJ-3 の「落ちたあと」）---
_sr_resume() {
  local rc j ph old new nonce lname st cur2 jgen bpid2 bst2
  if [ "$SR_DRY" -eq 1 ]; then
    st="$(oe_rename_state "$SR_WSR" "$SR_LID")"
    _sr_say "この lease の付け替えの記録があります。何も書いていません。"
    oe_rename_state_text "$st"
    return 0
  fi
  oe_rename_pause resume
  rc=0; oe_rename_jlock_hold "$SR_WSR" "$SR_LID" 2 || rc=$?
  case "$rc" in
    0) ;;
    75) st="$(oe_rename_state "$SR_WSR" "$SR_LID" busy)"; _sr_err "$(oe_rename_state_text "$st")"; _sr_err "何も書いていません"; return 1 ;;
    *) _sr_err "付け替えの記録の横のロックを取れません（rc=${rc}）。何も書いていません"; return 1 ;;
  esac
  rc=0; j="$(oe_supervisor_rename_journal read "$SR_WSR" "$SR_LID")" || rc=$?
  case "$rc" in
    0) ;;
    1) oe_rename_jlock_release; _sr_err "付け替えの記録がもうありません（ほかの再実行が終えた）。oe lease show ${SR_LID} で名前を確かめます"; return 1 ;;
    *) oe_rename_jlock_release; _sr_err "付け替えの記録（${SR_JF}）が読めません。中身は jq . $(_sr_q "$SR_JF") で確かめられます。何も書いていません"; return 1 ;;
  esac
  rm -f "${SR_JF}".tmp.* 2>/dev/null || true
  ph="$(printf '%s' "$j" | jq -r '.phase // ""')"; old="$(printf '%s' "$j" | jq -r '.old_name // ""')"
  new="$(printf '%s' "$j" | jq -r '.new_name // ""')"; nonce="$(printf '%s' "$j" | jq -r '.nonce // ""')"
  # lease はロックを取ったあとで読み直す。_sr_identify はロックの前に読んだので、ロックを待つあいだに前の回の手順6（lease を
  # 書く mv を受け継いだ fd でロックを持つ子）が済み、lease が新しい名前になっていることがある。前に読んだ名前で戻し方を選ぶと、
  # lease が新しい名前のまま置き場だけを戻してしまう（実装SO の1回目の指摘）。
  cur2="$(oe_lease_get "$SR_LID" 2>/dev/null)" || cur2=""
  if [ -z "$cur2" ] || [ "$(printf '%s' "$cur2" | jq -r '.state // ""')" != open ]; then
    oe_rename_jlock_release
    _sr_err "lease（${SR_LID}）が閉じているか読めません。jq . $(_sr_q "$SR_JF") と oe lease show ${SR_LID} で確かめます。何も書いていません"
    return 1
  fi
  if [ "$(printf '%s' "$cur2" | jq -r '.current_generation | tostring')" != "$SR_GEN" ]; then
    oe_rename_jlock_release
    _sr_err "ロックを待つあいだに、lease（${SR_LID}）の generation が変わりました。何も書いていません"
    return 1
  fi
  # 同じ generation のまま binding を更新されていれば（別のペインの oe recover など）、ロックの前に確かめた本人ではないので
  # 止まる（実装SO の2回目の指摘）。
  bpid2="$(printf '%s' "$cur2" | jq -r --argjson g "$SR_GEN" '.generations[] | select(.generation==$g) | (.binding.pid // "") | tostring')"
  bst2="$(printf '%s' "$cur2" | jq -r --argjson g "$SR_GEN" '.generations[] | select(.generation==$g) | (.binding.started // "")')"
  if [ "$bpid2" != "$SR_PID" ] || [ "$(_oe_tpi_norm "$bst2")" != "$(_oe_tpi_norm "$SR_ST")" ]; then
    oe_rename_jlock_release
    _sr_err "ロックを待つあいだに、lease（${SR_LID}）の binding（pid ${bpid2:-無し}）が自分のプロセス（pid ${SR_PID}）でなくなりました。oe lease show ${SR_LID} で確かめます。何も書いていません"
    return 1
  fi
  SR_CUR="$cur2"; SR_EPOCH="$(printf '%s' "$cur2" | jq -r '.epoch')"
  jgen="$(printf '%s' "$j" | jq -r '.generation // "" | tostring')"
  if [ "$jgen" != "$SR_GEN" ]; then
    # 段が closed なら、残っているのは表示の反映（セッション名と登記の label）と記録を消すことだけで、どちらもいまの統括の
    # ものを書く。前の回のあとで交代した（段 closed では take を止めない）後継がもう一度実行したときは、lease の名前が記録の新しい名前で
    # あることを確かめて、いまの generation で終える（実装SO の1回目の指摘）。
    if [ "$ph" != closed ] || [ "$(printf '%s' "$cur2" | jq -r '.supervisor_name // ""')" != "$new" ]; then
      oe_rename_jlock_release
      _sr_err "付け替えの記録の generation（${jgen:-?}）が、lease のいまの generation（${SR_GEN}）と違います（段 ${ph}）。jq . $(_sr_q "$SR_JF") で確かめます。何も書いていません"
      return 1
    fi
    j="$(printf '%s' "$j" | jq -c --argjson g "$SR_GEN" '.generation = $g')"
  fi
  j="$(printf '%s' "$j" | jq -c --argjson pid "$$" --arg st "$(oe_tpi_proc_started "$$" 2>/dev/null)" '.pid = $pid | .started = $st')"
  oe_supervisor_rename_journal update "$SR_WSR" "$SR_LID" "$j" \
    || { oe_rename_jlock_release; _sr_err "付け替えの記録を書き換えられません。何も書いていません"; return 1; }
  _sr_set_dirs "$old" "$new"
  SR_BOARD_ABS="$(printf '%s' "$j" | jq -r '.board // ""')"; SR_BOARD_BASE="$(basename "$SR_BOARD_ABS")"
  SR_J="$j"
  lname="$(printf '%s' "$SR_CUR" | jq -r '.supervisor_name // ""')"
  if [ "$lname" = "$old" ] && [ "$ph" = copying ]; then
    rc=0; oe_board_lock_hold "$SR_WSR" 30 || rc=$?
    if [ "$rc" -ne 0 ]; then
      oe_rename_jlock_release; _sr_err "判断ボードの書き込みのロックを取れません（rc=${rc}）。もう一度実行します"; return 1
    fi
    SR_OLD="$old"
    if _sr_rollback "$j"; then
      oe_board_lock_release; oe_rename_jlock_release
      _sr_err "前の付け替え（${old:-名前なし} から ${new} へ）が途中で止まっていたので、もとの名前に戻しました。もとの席の宣言は ${SR_BOARD_ABS} です。名前を付けるなら、もう一度実行します"
      return 1
    fi
    oe_board_lock_release; oe_rename_jlock_release
    return 1
  fi
  if [ "$lname" != "$new" ]; then
    oe_rename_jlock_release
    _sr_err "lease の名前（${lname:-名前なし}）が、付け替えの記録の元の名前（${old:-名前なし}）とも新しい名前（${new}）とも合いません（段 ${ph}）。jq . $(_sr_q "$SR_JF") と oe lease show ${SR_LID} で確かめます。何も書いていません"
    return 1
  fi
  SR_OLD="$old"
  local want="$SR_NAME"
  SR_NAME="$new"
  case "$ph" in
    copying|committed)
      rc=0; oe_board_lock_hold "$SR_WSR" 30 || rc=$?
      if [ "$rc" -ne 0 ]; then
        oe_rename_jlock_release; _sr_err "判断ボードの書き込みのロックを取れません（rc=${rc}）。もう一度実行します"; return 1
      fi
      if [ "$ph" = copying ]; then rc=0; _sr_finish_from 7 || rc=$?; else rc=0; _sr_finish_from 8 || rc=$?; fi ;;
    closed) rc=0; _sr_finish_from 10 || rc=$? ;;
    *) oe_rename_jlock_release; _sr_err "付け替えの記録の段（${ph}）が読めません。何も書いていません"; return 1 ;;
  esac
  if [ "$want" != "$new" ]; then
    _sr_say "名前は ${new} になりました（前の付け替えの続きを終えました）。さらに ${want} へ変えるなら、もう一度実行します。"
  fi
  return "$rc"
}

# --- 最初に呼ぶ関数 ---
oe_register_rename() {
  local rc=0
  _sr_parse "$@" || rc=$?
  case "$rc" in 0) ;; 3) return 0 ;; *) return "$rc" ;; esac
  _sr_prereq || return 1
  _sr_identify || return 1
  SR_TITLE=""; SR_CLOSE_OUT=""; SR_SKIPPED=""; SR_DISP_NOTES=""
  if [ -e "$SR_JF" ] || [ -L "$SR_JF" ]; then
    _sr_resume
    return $?
  fi
  _sr_set_dirs "$SR_OLD" "$SR_NAME"
  _sr_checks || return 1
  if [ "$SR_DRY" -eq 1 ]; then _sr_dry_report; return 0; fi
  _sr_run
}
