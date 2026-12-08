# shellcheck shell=bash
# 利用者に見せる文で ~/bin/oe などの書き方をそのまま使う（展開しない）ので SC2088 を外す。
# shellcheck disable=SC2088
# launchd-job.sh — 統括の見張り oe-vitals の launchd job を、正本のひな形から登録し直す（#726・source 専用）
#
# 設計の正本は projects/orchestration-engine/docs/plans/2026-12-07-plan-726-vitals-single-job.md の DJ-2〜DJ-5 と、
# 同じ木の #726 の decision である。人が手で job を置く工程を無くし、engine の冪等なコマンドが登録し直す。
#
# 提供する関数:
#   oe_lj_install                 job を登録し直す。中身が同じでロードされていれば何もしない。結果を1行出す。
#                                 rc: 0 何もしない・job を登録し直した / 1 失敗（戻した・戻せなかった）/ 3 ガードに当たった
#                                     / 4 事前の確認が通らない / 5 読み込みの中身を確かめられない / 6 ほかの job の再登録が動いている
#   oe_lj_guard_real <uid> <home> <realhome> <running_engine> <entry_engine> <event_dir_given> <event_dir>
#                                 本物の形のガードの判定だけを返す（rc 0 進んでよい / 1 止まる・理由を1行出す）。
#   oe_lj_guard_test <uid> <home> <realhome> <launchctl> <agents_dir> <state_dir>
#                                 試験の形（OE_LAUNCHCTL に偽物が渡されているとき）のガードの判定だけを返す。
#   oe_lj_vitals_freshness <latest_file> <now> <max_age>
#                                 見張りの最終走査の記録（latest.json）の鮮度を "<verdict>\037<detail>" で出す（ok / broken / indeterminate）。
#   oe_lj_job_print_rc            launchctl print の終了コードだけを返す（0 ロードされている / 113 無い / ほか 読めない）。書き換えない。
#   oe_lj_job_materials           記録が古いときに並べる材料（ロードされているか・最後の終了コード・cron.log を最後に書いた時刻）を1行ずつ出す。
#
# 本物の launchd のガード（DJ-3）: launchctl は HOME に関係なく本物のユーザーの launchd を書き換える。job の再登録は
# 差し替え用の環境変数 OE_LAUNCHCTL で偽物が渡されているかで2つの形に分け、どちらの形でもガードに当たれば plist・.bak・
# reinstall-pending.json・installed-plist.sha256・ロックのどれも書かず、launchctl も呼ばない。
#
# 見張りの記録の置き場（${OE_EVENT_DIR}/oe-vitals/）に置く、この lib が書くファイル:
#   reinstall-pending.json   job を登録し直したことをまだ owner へ知らせていない、という記録。前の job を外したあと、ロードする前に
#                            書く。中身は識別子（id）・書いた時刻・未通知の分の binding の一覧で、launchd から動いた
#                            `--write-latest` の走査が処理して知らせ、知らせが届いて seen に書けたら消す（DJ-5）。
#   installed-plist.sha256   ロードして確かめた plist の中身の要約値（sha256）。次の job の再登録が差を見つけるのに使う。
#   install.lock             job の再登録を1つに絞る lockf(1) のロックのファイル（消さない）。中に、取った子の pid と取った時刻を書く。
#
# 差し替え用の環境変数（試験用）: OE_LAUNCHCTL（既定 /bin/launchctl）・OE_VITALS_PLIST_TEMPLATE（既定は engine の launchd/ のひな形）・
#   OE_LJ_RETRY_SLEEP（bootstrap をやり直す前に待つ秒・既定 1）

_OE_LJ_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OE_LJ_LABEL="com.stlwolf.oe-vitals"
# --probe が返す作りを示す文字列。古い oe-vitals は --probe を知らない引数として終了コード2で止まる。
OE_LJ_PROBE_TOKEN="oe-vitals all-v1"

declare -F _oe_home_usable >/dev/null 2>&1 || _oe_home_usable() { case "${HOME:-}" in /|//) return 1;; /*) return 0;; *) return 1;; esac; }

_oe_lj_launchctl() { printf '%s' "${OE_LAUNCHCTL:-/bin/launchctl}"; }
_oe_lj_template() { printf '%s' "${OE_VITALS_PLIST_TEMPLATE:-${_OE_LJ_LIB_DIR}/../launchd/${OE_LJ_LABEL}.plist.template}"; }

# 物理のパスを出す。無いパスは、いちばん深い有るディレクトリを物理に直して残りを足す（無い場所のガードにも使う）。
# 残りに `.` か `..` があれば 1 を返す。そのまま足すと、HOME の下に見えて外を指すパスがガードを通るため（Copilot の指摘）。
_oe_lj_phys() {
  local p="${1%/}" rest="" base
  [ -n "$p" ] || p="/"
  case "$p" in /*) ;; *) return 1 ;; esac
  while [ ! -d "$p" ]; do
    base="${p##*/}"
    case "$base" in .|..) return 1 ;; esac
    rest="/${base}${rest}"
    p="${p%/*}"
    [ -n "$p" ] || { p="/"; break; }
  done
  p="$(cd -P "$p" 2>/dev/null && pwd -P)" || return 1
  [ "$p" = "/" ] && p=""
  printf '%s%s' "$p" "$rest"
}

# ファイルの symlink を最後までたどり、物理のパスを出す。絶対パスだけを受け付け、たどれなければ 1（実装SO の指摘）。
_oe_lj_resolve_file() {
  local p="$1" n=0 t d
  case "$p" in /*) ;; *) return 1 ;; esac
  while [ -L "$p" ]; do
    n=$((n + 1)); [ "$n" -le 40 ] || return 1
    t="$(readlink "$p" 2>/dev/null)" || return 1
    # 相対の行き先は、リンクの親を物理のパスに直してからつなぐ（親に symlink があって行き先に .. があるときにずれない）。
    case "$t" in /*) p="$t" ;; *) d="$(_oe_lj_phys "${p%/*}")" || return 1; p="${d}/${t}" ;; esac
  done
  d="$(_oe_lj_phys "${p%/*}")" || return 1
  p="${d}/${p##*/}"
  # 実体の無いパスはたどれないものとして扱う（実装SO の2回目の指摘）。
  [ -f "$p" ] || return 1
  printf '%s' "$p"
}

# <child> が <parent> の下（同じを含む）にあれば 0。どちらも物理のパスで渡す。
_oe_lj_under() { case "$1/" in "$2"/*) return 0 ;; esac; return 1; }

# 実行しているユーザーの実際のホームディレクトリ（HOME を差し替えても変わらない・P1 で bash 5 と 3.2 で確かめた）。
_oe_lj_real_home() {
  local u
  u="$(id -un 2>/dev/null)" || return 1
  case "$u" in ''|*[!A-Za-z0-9._-]*) return 1 ;; esac
  eval "printf '%s' ~${u}"
}

# <home>/bin/oe の symlink を1段ずつたどり、指す先の engine のルートディレクトリ（bin の親）の物理のパスを出す。
_oe_lj_entry_engine() {
  local src="$1/bin/oe" t i=0 d
  [ -e "$src" ] || return 1
  while [ -L "$src" ]; do
    t="$(readlink "$src")" || return 1
    case "$t" in /*) src="$t" ;; *) src="$(dirname "$src")/$t" ;; esac
    i=$((i + 1)); [ "$i" -lt 40 ] || return 1
  done
  d="$(cd "$(dirname "$src")/.." 2>/dev/null && pwd -P)" || return 1
  printf '%s' "$d"
}

_oe_lj_running_engine() { (cd "${_OE_LJ_LIB_DIR}/.." 2>/dev/null && pwd -P); }

# --- ガード（判定だけを返す関数） ---
oe_lj_guard_real() {
  local uid="$1" home="$2" realhome="$3" running="$4" entry="$5" given="$6" evdir="$7" ph pr pe pd
  [ "$uid" != "0" ] || { echo "root で動いているので job を登録し直さない"; return 1; }
  case "$home" in /|//|'') echo "HOME が使えない値なので job を登録し直さない"; return 1 ;; /*) ;; *) echo "HOME が使えない値なので job を登録し直さない"; return 1 ;; esac
  ph="$(_oe_lj_phys "$home")" || { echo "HOME の物理のパスを決められない"; return 1; }
  pr="$(_oe_lj_phys "$realhome")" || { echo "実際のホームディレクトリを決められない"; return 1; }
  [ -n "$pr" ] && [ "$ph" = "$pr" ] || { echo "HOME（${home}）が実際のホームディレクトリと違うので job を登録し直さない"; return 1; }
  [ -n "$running" ] && [ -n "$entry" ] || { echo "動いている engine か ~/bin/oe の指す先を決められない"; return 1; }
  pe="$(_oe_lj_phys "$running")"; pd="$(_oe_lj_phys "$entry")"
  [ "$pe" = "$pd" ] || { echo "動いている engine（${running}）が ~/bin/oe の指す engine（${entry}）と違うので job を登録し直さない"; return 1; }
  if [ "$given" = "1" ]; then
    [ "$(_oe_lj_phys "$evdir")" = "$(_oe_lj_phys "${home}/.claude/state")" ] \
      || { echo "OE_EVENT_DIR が上書きされている（${evdir}）ので job を登録し直さない（job は既定の置き場を読む）"; return 1; }
  fi
  return 0
}

oe_lj_guard_test() {
  local uid="$1" home="$2" realhome="$3" lc="$4" agents="$5" state="$6" ph pr lcr real
  [ "$uid" != "0" ] || { echo "root で動いているので job を登録し直さない"; return 1; }
  case "$home" in /|//|'') echo "HOME が使えない値なので job を登録し直さない"; return 1 ;; /*) ;; *) echo "HOME が使えない値なので job を登録し直さない"; return 1 ;; esac
  ph="$(_oe_lj_phys "$home")" || { echo "HOME の物理のパスを決められない"; return 1; }
  pr="$(_oe_lj_phys "$realhome")" || { echo "実際のホームディレクトリを決められない"; return 1; }
  [ -n "$pr" ] && [ "$ph" != "$pr" ] || { echo "OE_LAUNCHCTL が渡されているが HOME が実際のホームディレクトリなので job を登録し直さない"; return 1; }
  # 相対パスや symlink で本物の launchctl を渡されても止まるように、絶対パスだけを受け付け、実体までたどって比べる。
  case "$lc" in /*) ;; *) echo "OE_LAUNCHCTL が絶対パスでない（${lc}）ので job を登録し直さない"; return 1 ;; esac
  lcr="$(_oe_lj_resolve_file "$lc")" || { echo "OE_LAUNCHCTL（${lc}）の実体を決められないので job を登録し直さない"; return 1; }
  real="$(_oe_lj_resolve_file /bin/launchctl)" || real="/bin/launchctl"
  [ "$lcr" != "$real" ] || { echo "OE_LAUNCHCTL が本物の launchctl を指しているので job を登録し直さない"; return 1; }
  _oe_lj_under "$(_oe_lj_phys "$agents")" "$ph" || { echo "plist の置き場（${agents}）が HOME の下に無いので job を登録し直さない"; return 1; }
  _oe_lj_under "$(_oe_lj_phys "$state")" "$ph" || { echo "見張りの記録の置き場（${state}）が HOME の下に無いので job を登録し直さない"; return 1; }
  return 0
}

# 見張りの記録の置き場。OE_EVENT_DIR（明示の空も含む）を尊重し、無ければ HOME から決める。
_oe_lj_state_dir() {
  local ev
  if [ -n "${OE_EVENT_DIR+x}" ]; then ev="$OE_EVENT_DIR"
  elif _oe_home_usable; then ev="${HOME}/.claude/state"
  else ev=""
  fi
  [ -n "$ev" ] || return 1
  printf '%s/oe-vitals' "$ev"
}

# 今の環境でガードを通るか。通らなければ理由を1行出して 1。
oe_lj_guard() {
  local uid realhome state agents lc
  uid="$(id -u 2>/dev/null)" || { echo "uid を決められない"; return 1; }
  _oe_home_usable || { echo "HOME が設定されていないか使えない値なので job を登録し直さない"; return 1; }
  realhome="$(_oe_lj_real_home)" || realhome=""
  state="$(_oe_lj_state_dir)" || { echo "見張りの記録の置き場が決まらないので job を登録し直さない"; return 1; }
  agents="${HOME}/Library/LaunchAgents"
  if [ -n "${OE_LAUNCHCTL:-}" ]; then
    lc="$OE_LAUNCHCTL"
    oe_lj_guard_test "$uid" "$HOME" "$realhome" "$lc" "$agents" "$state"
  else
    oe_lj_guard_real "$uid" "$HOME" "$realhome" "$(_oe_lj_running_engine)" "$(_oe_lj_entry_engine "$HOME" || true)" \
      "${OE_EVENT_DIR+1}" "${OE_EVENT_DIR:-}"
  fi
}

# --- ひな形・ロードされている中身 ---
_oe_lj_render() { # <out>
  local t home="$HOME"
  t="$(_oe_lj_template)"
  [ -r "$t" ] || return 1
  case "$home" in *'|'*|*'&'*|*\\*) return 1 ;; esac
  sed "s|__HOME__|${home}|g" "$t" > "$1" || return 1
  ! grep -qE '_{2}HOME_{2}' "$1"
}

_oe_lj_sha() { shasum -a 256 "$1" 2>/dev/null | awk '{print $1}'; }

_oe_lj_expected_args() { # <plist> — ProgramArguments を1行1件で出す
  local n i=0 v
  n="$(/usr/bin/plutil -extract ProgramArguments raw -o - "$1" 2>/dev/null)" || return 1
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  while [ "$i" -lt "$n" ]; do
    # plutil は値のあとに改行を付けるので、$( ) で外してから1行ずつ出す。
    v="$(/usr/bin/plutil -extract "ProgramArguments.$i" raw -o - "$1" 2>/dev/null)" || return 1
    printf '%s\n' "$v"
    i=$((i + 1))
  done
}

# launchctl print を読み、_OE_LJ_PRINT_RC・_OE_LJ_PROGRAM・_OE_LJ_ARGS（1行1件）・_OE_LJ_LAST_EXIT を埋める。
# rc: 0 ロードされていて program と arguments を読めた / 113 ロードされていない / 1 読めない
_oe_lj_read_loaded() {
  local out uid
  uid="$(id -u)"
  _OE_LJ_PROGRAM=""; _OE_LJ_ARGS=""; _OE_LJ_LAST_EXIT=""
  out="$("$(_oe_lj_launchctl)" print "gui/${uid}/${OE_LJ_LABEL}" 2>/dev/null)"; _OE_LJ_PRINT_RC=$?
  [ "$_OE_LJ_PRINT_RC" -ne 113 ] || return 113
  [ "$_OE_LJ_PRINT_RC" -eq 0 ] || return 1
  _OE_LJ_PROGRAM="$(printf '%s\n' "$out" | awk -F' = ' '/^\tprogram = / {print $2; exit}')"
  _OE_LJ_ARGS="$(printf '%s\n' "$out" | awk '/^\targuments = \{/ {a=1; next} a && /^\t\}/ {exit} a {sub(/^\t\t/, ""); print}')"
  _OE_LJ_LAST_EXIT="$(printf '%s\n' "$out" | awk -F' = ' '/^\tlast exit code = / {print $2; exit}')"
  [ -n "$_OE_LJ_PROGRAM" ] && [ -n "$_OE_LJ_ARGS" ] || return 1
  return 0
}

# 何もしないでよいか。rc: 0 そろっている / 1 job を登録し直す / 5 読み込みの中身を確かめられない
_oe_lj_settled() { # <rendered> <plist> <sha_file>
  local rendered="$1" plist="$2" shaf="$3" want rc
  _oe_lj_read_loaded; rc=$?
  case "$rc" in 113) return 1 ;; 0) ;; *) return 5 ;; esac
  want="$(_oe_lj_expected_args "$rendered")" || return 5
  [ "$_OE_LJ_ARGS" = "$want" ] && [ "$_OE_LJ_PROGRAM" = "$(printf '%s\n' "$want" | head -1)" ] || return 1
  [ -f "$plist" ] && [ "$(_oe_lj_sha "$plist")" = "$(_oe_lj_sha "$rendered")" ] || return 1
  [ -r "$shaf" ] && [ "$(cat "$shaf" 2>/dev/null)" = "$(_oe_lj_sha "$rendered")" ] || return 1
  return 0
}

# --- 事前の確認 ---
_oe_lj_precheck() { # <rendered> — 駄目なら理由を1行出して 1
  local r="$1" path_env logdir out
  /usr/bin/plutil -lint "$r" >/dev/null 2>&1 || { echo "ひな形から作った plist が plutil -lint を通らない"; return 1; }
  mkdir -p "${HOME}/Library/LaunchAgents" 2>/dev/null || { echo "~/Library/LaunchAgents を作れない"; return 1; }
  logdir="$(/usr/bin/plutil -extract StandardOutPath raw -o - "$r" 2>/dev/null)" || { echo "plist からログの置き場を読めない"; return 1; }
  mkdir -p "$(dirname "$logdir")" 2>/dev/null || { echo "ログの置き場（$(dirname "$logdir")）を作れない"; return 1; }
  path_env="$(/usr/bin/plutil -extract EnvironmentVariables.PATH raw -o - "$r" 2>/dev/null)" || { echo "plist から PATH を読めない"; return 1; }
  out="$(env -i HOME="$HOME" PATH="$path_env" "${HOME}/bin/oe" vitals --probe 2>/dev/null)" \
    || { echo "~/bin/oe vitals --probe が通らない（~/bin/oe が新しい作りの oe-vitals を指していない）"; return 1; }
  [ "$out" = "$OE_LJ_PROBE_TOKEN" ] || { echo "~/bin/oe vitals --probe の作りを示す文字列が違う（${out}）"; return 1; }
  env -i HOME="$HOME" PATH="$path_env" /bin/sh -c 'command -v jq >/dev/null 2>&1 && command -v wez >/dev/null 2>&1' \
    || { echo "job の PATH（${path_env}）で jq か wez が見つからない"; return 1; }
  return 0
}

# --- ロック（lockf・#726 の実装SO の2回目の指摘で mkdir のロックから置き換えた） ---
# job の再登録の本体（_oe_lj_install_locked）は子の bash で動かし、その bash 自身がロックのファイルを fd 9 で開いて、macOS の
# lockf(1) の fd の形（`lockf -s -t 0 9`）でロック（flock(2)）を取る。ロックは、その fd を持つプロセスがすべて終われば
# OS が外すので、持ち主が死んだロックは残らず、古いロックを引き取る処理も要らない。lockf にコマンドを渡す形にすると、
# lockf の側だけが落ちたときに、本体が動いたままロックが外れる（実装SO の3回目の指摘・手元で確かめた）。
# mkdir のロックに pid を書く形では、古いロックの引き取りを2人が同時に行うと両方がロックを持ちうる（実装SO の2回目の指摘）。
# 取れなければ待たない（-t 0。lockf の終了コードは 75）。ロックのファイルは消さない（-k。消すと、消したあとに開いた人と
# 消す前に開いた人が別々のファイルでロックを取りうる・lockf(1) の -k の説明）。ロックのファイルには、取った子の pid と
# 取った時刻を書く。これは飛ばしたときに理由を出すためだけで、ロックそのものではない。
OE_LJ_LOCKF_BIN="/usr/bin/lockf"

_oe_lj_lock_holder_note() { # <lockfile> — 「ほかの job の再登録（pid N）が動いている[。取ってから X 秒が過ぎている]」を出す
  local pid="" at="" now age
  read -r pid at < "$1" 2>/dev/null || true
  case "$pid" in ''|*[!0-9]*) printf 'ほかの job の再登録が動いている'; return 0 ;; esac
  printf 'ほかの job の再登録（pid %s）が動いている' "$pid"
  case "$at" in ''|*[!0-9]*) return 0 ;; esac
  now="$(date +%s)"; age=$((now - at))
  [ "$age" -le 120 ] || printf '。取ってから %s 秒が過ぎている' "$age"
}

# --- 未通知の分の binding（reinstall-pending.json を書いた時点で binding のプロセスが無いもの） ---
_oe_lj_backlog_json() {
  local lid ws nm gen pid st _sids items="[]"
  if declare -F oe_lease_open_supervisors >/dev/null 2>&1 && declare -F oe_tpi_proc_state >/dev/null 2>&1; then
    while IFS=$'\037' read -r lid ws nm gen pid st _sids; do
      [ -n "$lid" ] || continue
      [ -n "$pid" ] && [ -n "$st" ] || continue
      [ "$(oe_tpi_proc_state "$pid" "$st")" = "dead" ] || continue
      items="$(printf '%s' "$items" | jq -c --arg l "$lid" --arg w "$ws" --arg n "$nm" --argjson g "$gen" --arg p "$pid" --arg s "$st" \
        '. + [{lease_id:$l, workspace:$w, supervisor_name:$n, generation:$g, pid:$p, started:$s}]')" || return 1
    done < <(oe_lease_open_supervisors 2>/dev/null)
  fi
  printf '%s' "$items"
}

_oe_lj_write_pending() { # <state_dir> — reinstall-pending.json を書く。識別子を出す
  local st="$1" id bl tmp
  id="$(date +%Y%m%dT%H%M%S)-$(printf '%04x' "$((RANDOM % 65536))")"
  bl="$(_oe_lj_backlog_json)" || return 1
  mkdir -p "$st" 2>/dev/null || return 1
  # 置き場にファイルでないもの（ディレクトリなど）があれば、mv がその中へ入れて成功に見えるので書かない（実装SO の指摘）。
  if [ -e "${st}/reinstall-pending.json" ] && [ ! -f "${st}/reinstall-pending.json" ]; then return 1; fi
  tmp="$(mktemp "${st}/.reinstall-pending.XXXXXX" 2>/dev/null)" || return 1
  if jq -cn --arg id "$id" --argjson at "$(date +%s)" --argjson bl "$bl" '{id:$id, written_at_epoch:$at, backlog:$bl}' > "$tmp" 2>/dev/null \
     && mv -f "$tmp" "${st}/reinstall-pending.json" 2>/dev/null; then
    printf '%s' "$id"; return 0
  fi
  rm -f "$tmp" 2>/dev/null; return 1
}

_oe_lj_out() { printf 'oe-vitals install: %s — %s\n' "$1" "$2"; }

# --- job を登録し直す ---
# ガード・事前の確認・何もしないかの判定（読むだけ）をこの shell で行い、job の再登録の本体はロックの中の子の bash で行う。
oe_lj_install() {
  local reason st plist bak shaf lockfile tmpd rendered rc with_lease=0
  reason="$(oe_lj_guard)" || { _oe_lj_out "refused" "${reason}。plist も launchctl も触っていない"; return 3; }
  command -v jq >/dev/null 2>&1 || { _oe_lj_out "precheck-failed" "jq が無い"; return 4; }
  [ -x "$OE_LJ_LOCKF_BIN" ] || { _oe_lj_out "precheck-failed" "${OE_LJ_LOCKF_BIN} が無い（job の再登録を1つに絞るロックに使う）"; return 4; }
  st="$(_oe_lj_state_dir)"; plist="${HOME}/Library/LaunchAgents/${OE_LJ_LABEL}.plist"; bak="${plist}.bak"
  shaf="${st}/installed-plist.sha256"; lockfile="${st}/install.lock"
  tmpd="$(mktemp -d 2>/dev/null)" || { _oe_lj_out "precheck-failed" "一時ディレクトリを作れない"; return 4; }
  rendered="${tmpd}/${OE_LJ_LABEL}.plist"
  if ! _oe_lj_render "$rendered"; then rm -rf "$tmpd"; _oe_lj_out "precheck-failed" "ひな形から plist を作れない（$(_oe_lj_template)）"; return 4; fi
  if ! reason="$(_oe_lj_precheck "$rendered")"; then rm -rf "$tmpd"; _oe_lj_out "precheck-failed" "${reason}。いまの job に触れていない"; return 4; fi

  _oe_lj_settled "$rendered" "$plist" "$shaf"; rc=$?
  case "$rc" in
    0) rm -rf "$tmpd"; _oe_lj_out "unchanged" "中身が同じでロードされている。何もしていない"; return 0 ;;
    5) rm -rf "$tmpd"; _oe_lj_out "unconfirmed" "launchctl print の結果を読めない（rc=${_OE_LJ_PRINT_RC}）。読み込みの中身を確かめられないので job を登録し直していない"; return 5 ;;
  esac

  mkdir -p "$st" 2>/dev/null || { rm -rf "$tmpd"; _oe_lj_out "failed" "見張りの記録の置き場（${st}）を作れない。いまの job に触れていない"; return 1; }
  if [ -e "$lockfile" ] && [ ! -f "$lockfile" ]; then
    rm -rf "$tmpd"; _oe_lj_out "failed" "ロックのファイルの場所（${lockfile}）にファイルでないものがある。いまの job に触れていない"; return 1
  fi
  # 子の bash も、未通知の分を決めるために lease の lib を読む（呼んだ側が読んでいるときだけ。読んでいなければ未通知の分は空）。
  declare -F oe_lease_open_supervisors >/dev/null 2>&1 && with_lease=1
  # 子へは、ガードで確かめた値を環境に明示して渡す。export していないシェル変数のままだと子に届かず、ガードが見た HOME や
  # OE_LAUNCHCTL と、子が使う値が食い違う（実装SO の3回目の Claude のレーンの指摘から）。
  rc=0
  # shellcheck disable=SC2016  # 子の bash が展開する
  env "HOME=${HOME}" "OE_LEASE_DIR=${OE_LEASE_DIR:-}" ${OE_LAUNCHCTL+"OE_LAUNCHCTL=${OE_LAUNCHCTL}"} \
      ${OE_LJ_RETRY_SLEEP+"OE_LJ_RETRY_SLEEP=${OE_LJ_RETRY_SLEEP}"} "${BASH:-/bin/bash}" -c '
    # 呼んだ側が export した SHELLOPTS（errexit など）を外す。本体は終了コードを変数で受けて分岐する（実装SO の3回目の指摘）。
    set +e +u; set +o pipefail 2>/dev/null
    lf="$1"; lk="$2"; d="$3"; wl="$4"; shift 4
    exec 9>>"$lf" || exit 73
    "$lk" -s -t 0 9 || exit $?
    if [ "$wl" = 1 ]; then
      . "$d/lease.sh" || { printf "oe-vitals install: failed — lease の lib（%s）を読み込めない。いまの job に触れていない\n" "$d/lease.sh"; exit 1; }
    fi
    . "$d/launchd-job.sh" || { printf "oe-vitals install: failed — job の再登録の lib（%s）を読み込めない。いまの job に触れていない\n" "$d/launchd-job.sh"; exit 1; }
    _oe_lj_install_locked "$@"' _ "$lockfile" "$OE_LJ_LOCKF_BIN" "$_OE_LJ_LIB_DIR" "$with_lease" "$rendered" "$plist" "$bak" "$shaf" "$st" "$lockfile" || rc=$?
  rm -rf "$tmpd"
  case "$rc" in
    0|1|3|5) return "$rc" ;;
    75) _oe_lj_out "busy" "$(_oe_lj_lock_holder_note "$lockfile")。待たずに飛ばした（次の交代で job を登録し直す）"; return 6 ;;
  esac
  _oe_lj_out "failed" "job の再登録のロックを取れないか、本体が途中で終わった（rc=${rc}）。手元の plist と launchctl print で状態を確かめる"
  return 1
}

# .bak を、plist と同じディレクトリの一時ファイルに写し、中身が同じと確かめてから置き換える。途中で失敗しても plist を
# 部分的に写したもので壊さない（実装SO の4回目の指摘）。
_oe_lj_restore_bak() { # <bak> <plist>
  local t
  [ -f "$1" ] || return 1
  t="$(mktemp "${2%/*}/.${OE_LJ_LABEL}.restore.XXXXXX" 2>/dev/null)" || return 1
  if cp -p "$1" "$t" 2>/dev/null && cmp -s "$1" "$t" && mv -f "$t" "$2"; then return 0; fi
  rm -f "$t" 2>/dev/null
  return 1
}

# job の再登録の本体。oe_lj_install が lockf のロックの中で、子の bash として呼ぶ。
# <rendered> <plist> <bak> <sha_file> <state_dir> <lockfile>。rc: 0 job を登録し直した・何もしない / 1 失敗 / 5 確かめられない
_oe_lj_install_locked() {
  local rendered="$1" plist="$2" bak="$3" shaf="$4" st="$5" lockfile="$6" uid lc rc raw loaded=0 bak_made=0 note="" id="" tries t2="" reason unsure=0
  # 子の bash の環境でガードを通し直す。呼んだ側で通ったガードと子の環境が食い違っても（export していない OE_LAUNCHCTL など）、
  # 本物の launchd に届かないようにする（実装SO の3回目の指摘から）。
  reason="$(oe_lj_guard)" || { _oe_lj_out "refused" "${reason}（job の再登録の本体の環境で確かめた）。plist も launchctl も触っていない"; return 3; }
  uid="$(id -u)"; lc="$(_oe_lj_launchctl)"
  printf '%s %s\n' "$$" "$(date +%s)" > "$lockfile" 2>/dev/null || true
  # ロックを取る前の確認のあとに別の job の再登録が済んでいれば、ここで何もしないと分かる（ロックの前の結果で動かない）。
  _oe_lj_settled "$rendered" "$plist" "$shaf"; rc=$?
  case "$rc" in
    0) _oe_lj_out "unchanged" "中身が同じでロードされている（ロックを取ったあとに確かめ直した）。何もしていない"; return 0 ;;
    5) _oe_lj_out "unconfirmed" "launchctl print の結果を読めない（rc=${_OE_LJ_PRINT_RC}）。job を登録し直していない"; return 5 ;;
  esac
  [ "$_OE_LJ_PRINT_RC" -eq 0 ] && loaded=1

  # 前回の job の再登録の reinstall-pending.json は、いまの job に触れる前に消す。消せなければ job を登録し直さない。消せないまま job を登録し直すと、
  # 新しい job の最初の走査が前回の識別子と前回の未通知の分で「job を登録し直した」と知らせうる（実装SO の1回目と2回目の指摘）。
  rm -f "${st}/reinstall-pending.json" 2>/dev/null
  if [ -e "${st}/reinstall-pending.json" ] || [ -L "${st}/reinstall-pending.json" ]; then
    _oe_lj_out "failed" "前回の reinstall-pending.json（${st}/reinstall-pending.json）を消せない。いまの job に触れていない"; return 1
  fi

  # 手元の plist が違うときだけ .bak に写す。同じとき（前回の job の再登録が途中で止まった）は残っている .bak を上書きしない。
  if [ -f "$plist" ] && [ "$(_oe_lj_sha "$plist")" != "$(_oe_lj_sha "$rendered")" ]; then
    cp -p "$plist" "$bak" 2>/dev/null || { _oe_lj_out "failed" ".bak を作れない。いまの job に触れていない"; return 1; }
    bak_made=1
  fi
  if ! { t2="$(mktemp "${plist%/*}/.${OE_LJ_LABEL}.XXXXXX" 2>/dev/null)" \
       && cp "$rendered" "$t2" && chmod 644 "$t2" && mv -f "$t2" "$plist"; }; then
    rm -f "${t2:-}" 2>/dev/null; _oe_lj_out "failed" "plist を置けない。いまの job に触れていない"; return 1
  fi

  if [ "$loaded" -eq 1 ]; then
    "$lc" bootout "gui/${uid}/${OE_LJ_LABEL}" >/dev/null 2>&1
    # 外れたかは launchctl print の終了コードそのもので見る（出力を読めるかは問わない・実装SO の2回目の指摘）。
    _oe_lj_read_loaded; raw="$_OE_LJ_PRINT_RC"
    if [ "$raw" -ne 0 ] && [ "$raw" -ne 113 ]; then sleep "${OE_LJ_RETRY_SLEEP:-1}"; _oe_lj_read_loaded; raw="$_OE_LJ_PRINT_RC"; fi
    if [ "$raw" -eq 0 ]; then
      # 前の job を外せなかった。ロードされているのは前の job のままなので、手元の plist も前に戻す。
      [ "$bak_made" -eq 1 ] && _oe_lj_restore_bak "$bak" "$plist"
      _oe_lj_out "failed" "前の job を外せなかった（launchctl print rc=0）。前の job のまま"; return 1
    elif [ "$raw" -ne 113 ]; then
      # 外したかを確かめられない。外れていれば見張りが止まるので、前の plist（.bak）を戻せたときだけ、それをロードし直す
      # （前の job がまだロードされていれば、bootstrap が失敗するだけである）。戻せないときは新しい plist をロードしない。
      # ロードすると、reinstall-pending.json の無い新しい job が動き、結果は「job を登録し直していない」になる（実装SO の2回目の指摘）。
      if _oe_lj_restore_bak "$bak" "$plist"; then
        t2=0; "$lc" bootstrap "gui/${uid}" "$plist" >/dev/null 2>&1 || t2=$?
        _oe_lj_out "failed" "前の job を外したかを launchctl print で確かめられない（rc=${raw}）。.bak の plist を戻してロードし直した（bootstrap rc=${t2}）。job を登録し直していない"; return 1
      fi
      # 戻す plist（.bak）が無いか戻せなければ、新しい job をロードして見張りを続ける。前の job がまだロードされていれば
      # bootstrap が失敗し、下の戻す処理が、ロードされている job があるうちは手元の plist を消さずに止まる（実装SO の3回目の指摘）。
      # 前の job がまだ動いているかもしれないので、reinstall-pending.json は書かない。書くと、前の job（同じ label）の走査が
      # 処理して、失敗した job の再登録を「job を登録し直した」と知らせうる（実装SO の4回目の指摘）。
      unsure=1
      note="。前の job を外したかを launchctl print で確かめられず（rc=${raw}）、戻す plist（.bak）が無いので新しい job をロードする方へ進んだ。前の job が動いているかもしれないので reinstall-pending.json は書かず、「job を登録し直した」の知らせは出ない。開いたまま落ちている統括は最初の走査が個別の death として知らせる"
    fi
  fi

  # 前の job を外したあと、ロードする前に reinstall-pending.json を書く。書けなくても止まらない（見張りを途切れさせない）。
  # 外せたか分からないときは書かない（上の注記）。
  if [ "$unsure" -eq 1 ]; then id=""
  elif id="$(_oe_lj_write_pending "$st")"; then :
  else
    id=""; note="。reinstall-pending.json を書けなかったので「job を登録し直した」の知らせは出ず、開いたまま落ちている統括は最初の走査が個別の death として知らせる"
  fi

  tries=0
  until "$lc" bootstrap "gui/${uid}" "$plist" >/dev/null 2>&1; do
    tries=$((tries + 1))
    if [ "$tries" -ge 2 ]; then
      rm -f "${st}/reinstall-pending.json" 2>/dev/null
      [ ! -e "${st}/reinstall-pending.json" ] || note="${note}。reinstall-pending.json を消せなかった"
      if [ -f "$bak" ]; then
        # .bak を戻せたと確かめてからロードする。戻せないままロードすると、新しい plist を「前に戻した」と出しうる（実装SO の指摘）。
        if ! _oe_lj_restore_bak "$bak" "$plist"; then
          _oe_lj_out "failed" "見張りの job がロードされていない。新しい job をロードできず、.bak（${bak}）を plist に戻せなかった。手元の plist は新しいもののまま${note}"; return 1
        fi
        if "$lc" bootstrap "gui/${uid}" "$plist" >/dev/null 2>&1; then
          _oe_lj_out "rolled-back" "新しい job をロードできなかったので前の plist に戻してロードした${note}"; return 1
        fi
        _oe_lj_out "failed" "見張りの job がロードされていない。新しい job も前の plist もロードできなかった（.bak を残した: ${bak}）"; return 1
      fi
      # 戻す plist が無い。ロードされている job があれば（外せていなかった前の job）、手元の plist を消さない。
      _oe_lj_read_loaded; raw="$_OE_LJ_PRINT_RC"
      if [ "$raw" -eq 0 ]; then
        _oe_lj_out "failed" "新しい job をロードできなかった。前の job がロードされたまま（戻す plist は無く、手元の plist は新しいもの）${note}"; return 1
      elif [ "$raw" -ne 113 ]; then
        _oe_lj_out "failed" "新しい job をロードできず、job がロードされているかを launchctl print で確かめられない（rc=${raw}）。手元の plist は新しいもののまま残した${note}"; return 1
      fi
      rm -f "$plist" 2>/dev/null
      _oe_lj_out "failed" "見張りの job が無い。新しい job をロードできず、戻す前の plist も無い"; return 1
    fi
    sleep "${OE_LJ_RETRY_SLEEP:-1}"
  done

  # bootstrap が成功した時点で job はロードされ、RunAtLoad の走査が知らせうるので、ここから先は戻さない。
  if _oe_lj_settled_loaded_only "$plist"; then
    _oe_lj_sha "$plist" > "$shaf" 2>/dev/null || note="${note}。installed-plist.sha256 を書けなかった"
    _oe_lj_out "installed" "job を登録し直してロードした（識別子 ${id:-なし}${note}）。ロードしたことは job が動いたことではない（最初の走査が latest.json に識別子を書いたことで確かめる）"
    return 0
  fi
  _oe_lj_out "unconfirmed" "bootstrap は成功したが、launchctl print で読み込みを確かめられない（rc=${_OE_LJ_PRINT_RC}）。戻していない${note}"
  return 5
}

# ロードされている program と arguments が <plist> と同じなら 0。
_oe_lj_settled_loaded_only() {
  local want
  _oe_lj_read_loaded || return 1
  want="$(_oe_lj_expected_args "$1")" || return 1
  [ "$_OE_LJ_ARGS" = "$want" ] && [ "$_OE_LJ_PROGRAM" = "$(printf '%s\n' "$want" | head -1)" ]
}

# --- 読むだけ ---
oe_lj_job_print_rc() {
  "$(_oe_lj_launchctl)" print "gui/$(id -u)/${OE_LJ_LABEL}" >/dev/null 2>&1
}

oe_lj_job_materials() {
  local rc log mt
  _oe_lj_read_loaded; rc=$?
  case "$_OE_LJ_PRINT_RC" in
    0)   echo "job（${OE_LJ_LABEL}）はロードされている（last exit code = ${_OE_LJ_LAST_EXIT:-?}）" ;;
    113) echo "job（${OE_LJ_LABEL}）はロードされていない" ;;
    *)   echo "job（${OE_LJ_LABEL}）の状態を読めない（launchctl print rc=${_OE_LJ_PRINT_RC}）" ;;
  esac
  : "$rc"
  if _oe_home_usable; then
    log="${HOME}/.claude/state/oe-vitals/cron.log"
    if mt="$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$log" 2>/dev/null)"; then echo "cron.log を最後に書いた時刻: ${mt}"
    else echo "cron.log が無い（${log}）"; fi
  fi
}

oe_lj_vitals_freshness() { # <latest_file> <now> <max_age> → "<verdict>\037<detail>"
  local f="$1" now="$2" max="$3" fin age n nf freq extra=""
  if [ ! -r "$f" ]; then
    printf 'indeterminate\037%s' "oe-vitals の最終走査の記録が無い（${f}）— job が無いか一度も走っていない。ok ではない"; return 0
  fi
  fin="$(jq -r '.scan_finished_at_epoch // empty' "$f" 2>/dev/null)" || fin=""
  case "$fin" in ''|*[!0-9]*) printf 'indeterminate\037%s' "oe-vitals の最終走査の時刻を読めない（${f} が壊れている疑い）"; return 0 ;; esac
  age=$((now - fin)); [ "$age" -ge 0 ] || age=0
  n="$(jq -r '(.supervisors // []) | length' "$f" 2>/dev/null)" || n="?"
  nf="$(jq -r '[(.supervisors // [])[] | select(.verdict == "heartbeat-not-found")] | length' "$f" 2>/dev/null)" || nf=0
  freq="$(jq -r '[(.supervisors // [])[] | select((.recent_scans // 0) > 0 and ((.recent_misses // 0) * 2) >= (.recent_scans // 0) and (.recent_misses // 0) > 0)] | length' "$f" 2>/dev/null)" || freq=0
  if [ "${nf:-0}" != "0" ] || [ "${freq:-0}" != "0" ]; then
    extra="・拍動が見つからない統括 ${nf} 人・直近2時間で半分以上の回に見つからなかった統括 ${freq} 人"
  fi
  if [ "$age" -gt "$max" ]; then
    printf 'broken\037%s' "oe-vitals の最終走査から ${age} 秒（上限 ${max} 秒）— 見張りが黙っている疑い${extra}"
  else
    printf 'ok\037%s' "oe-vitals の最終走査は ${age} 秒前（上限 ${max} 秒）・統括 ${n} 人を見ている${extra}"
  fi
}
