#!/usr/bin/env bash
set -uo pipefail

# test_wez_no_auto_start.sh — wez が wezterm cli を呼ぶとき、`cli` の直後に必ず
# --no-auto-start を付けることを検証する (#673)
#
# 付けないと、接続先のソケットにつながらないとき、wezterm cli がそのパスで mux サーバを
# 自動で起動しうる。形は `wezterm cli --no-auto-start <COMMAND>`（#673 の下調べのコメントが
# `wezterm cli --help` の Usage `wezterm cli [OPTIONS] <COMMAND>` で確かめた位置）。
#
# 方式は test_pane_split_targeting.sh と同じ mock shim:
#   - PATH 先頭に mock `wezterm` を置き、呼び出しごとに受け取った引数を1行で CALL_LOG に追記する。
#   - lib を source し、wezterm cli を呼ぶ関数を1つずつ直接呼ぶ（呼び出し箇所ごとに1ケース）。
#     socket discovery (wez_cmd_*) は対象外のため経由しない。
#
# 実物の wezterm が --no-auto-start 付きで接続に失敗したときの終了コードは、ここでは
# 確かめられない。mock は「0 以外で終わる」と仮定している（最後のケース）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

_TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$_TMP_DIR"' EXIT
mkdir -p "$_TMP_DIR/pathbin" "$_TMP_DIR/logs"

CALL_LOG="$_TMP_DIR/logs/wezterm-calls.log"

# --- Fixture: `wezterm cli list --format json` の出力 ---
FIXTURE="$_TMP_DIR/fixture.json"
cat > "$FIXTURE" <<'JSON'
[
  {"window_id":0,"tab_id":0,"pane_id":0,"is_active":false,"tty_name":"/dev/ttys000"},
  {"window_id":0,"tab_id":0,"pane_id":1,"is_active":true,"tty_name":"/dev/ttys001"}
]
JSON

# --- mock wezterm: 受け取った引数を1行（空白区切り）で記録する ---
# `cli` の直後の --no-auto-start は読み飛ばし、続くサブコマンドで応答を分ける。
# WEZ_TEST_WEZTERM_FAIL=1 のときは、記録だけして exit 1（接続の失敗の代わり）。
cat > "$_TMP_DIR/pathbin/wezterm" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$CALL_LOG"
if [[ -n "\${WEZ_TEST_WEZTERM_FAIL:-}" ]]; then
  echo "mock wezterm: injected connection failure" >&2
  exit 1
fi
if [[ "\${1:-}" != "cli" ]]; then
  echo "mock wezterm: unexpected args: \$*" >&2
  exit 1
fi
shift
if [[ "\${1:-}" == "--no-auto-start" ]]; then
  shift
fi
case "\${1:-}" in
  list)          cat "$FIXTURE" ;;
  split-pane)    printf '%s\n' "42" ;;
  get-text)      printf 'ready\n' ;;
  send-text)     cat > /dev/null ;;
  kill-pane)     : ;;
  activate-pane) : ;;
  *)
    echo "mock wezterm: unexpected args: \$*" >&2
    exit 1
    ;;
esac
exit 0
EOF
chmod +x "$_TMP_DIR/pathbin/wezterm"

export PATH="$_TMP_DIR/pathbin:$PATH"

# shellcheck source=../lib/common.sh
source "$PROJECT_DIR/lib/common.sh"
# shellcheck source=../lib/discover.sh
source "$PROJECT_DIR/lib/discover.sh"
# shellcheck source=../lib/pane.sh
source "$PROJECT_DIR/lib/pane.sh"
# shellcheck source=../lib/layout.sh
source "$PROJECT_DIR/lib/layout.sh"
# shellcheck source=../lib/notify.sh
source "$PROJECT_DIR/lib/notify.sh"

# --- Test harness ---
PASS=0
FAIL=0
fail() { printf 'FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }
ok()   { printf 'ok: %s\n' "$1"; PASS=$((PASS + 1)); }

reset_log() { rm -f "$CALL_LOG"; }

# check_calls <name> <expected-subcommand>
# 直前のケースで記録された呼び出しが、すべて `cli --no-auto-start <サブコマンド> ...` の形で
# あること、<expected-subcommand> の呼び出しが1回以上あることを見る。
check_calls() {
  local name="$1" exp_sub="$2"
  if [[ ! -s "$CALL_LOG" ]]; then
    fail "$name: wezterm was not called"
    return
  fi
  local bad
  bad="$(grep -vE '^cli --no-auto-start [a-z-]+( |$)' "$CALL_LOG" || true)"
  if [[ -n "$bad" ]]; then
    fail "$name: wezterm cli called without --no-auto-start right after cli (got: $(tr '\n' ';' <<< "$bad"))"
    return
  fi
  if ! grep -qE "^cli --no-auto-start ${exp_sub}( |\$)" "$CALL_LOG"; then
    fail "$name: expected a '${exp_sub}' call (got: $(tr '\n' ';' < "$CALL_LOG"))"
    return
  fi
  ok "$name"
}

# ============================================================
# 1) 呼び出し箇所ごとに、--no-auto-start が `cli` の直後に付くこと
# ============================================================

# discover.sh: _wez_try_connect（接続の確認と、自動検出の候補の試行で通る）
reset_log
_wez_try_connect "$_TMP_DIR/gui-sock-dummy" >/dev/null 2>&1
check_calls "discover: _wez_try_connect (list)" list

# notify.sh: _wez_notify_resolve_pane（--pane-id あり）
reset_log
_wez_notify_resolve_pane 1 >/dev/null 2>&1
check_calls "notify: resolve pane with --pane-id (list)" list

# notify.sh: _wez_notify_resolve_pane（--pane-id なし）
reset_log
_wez_notify_resolve_pane "" >/dev/null 2>&1
check_calls "notify: resolve first pane (list)" list

# notify.sh: _wez_notify_send_user_var（tty が空なので send-text の経路に落ちる）
reset_log
_wez_notify_send_user_var 1 ai_notify "dGVzdA==" "" >/dev/null 2>&1
check_calls "notify: send user-var via send-text" send-text

# layout.sh: _wez_layout_root_window
reset_log
_wez_layout_root_window 1 >/dev/null 2>&1
check_calls "layout: _wez_layout_root_window (list)" list

# pane.sh: _wez_pane_exists
reset_log
_wez_pane_exists 1 >/dev/null 2>&1
check_calls "pane: _wez_pane_exists (list)" list

# pane.sh: _wez_resolve_parent_window_pane
reset_log
export WEZTERM_PANE="0"
_wez_resolve_parent_window_pane >/dev/null 2>&1
unset WEZTERM_PANE
check_calls "pane: _wez_resolve_parent_window_pane (list)" list

# pane.sh: _wez_pane_list
reset_log
_wez_pane_list >/dev/null 2>&1
check_calls "pane: list" list

# pane.sh: _wez_pane_split
reset_log
_wez_pane_split --pane-id 1 >/dev/null 2>&1
check_calls "pane: split (split-pane)" split-pane

# pane.sh: _wez_wait_pane_ready（split --wait-ready が使う）
reset_log
_wez_wait_pane_ready 42 2 >/dev/null 2>&1
check_calls "pane: _wez_wait_pane_ready (get-text)" get-text

# pane.sh: _wez_pane_send
reset_log
_wez_pane_send 1 "echo hi" >/dev/null 2>&1
check_calls "pane: send (send-text)" send-text

# pane.sh: _wez_pane_capture
reset_log
_wez_pane_capture 1 >/dev/null 2>&1
check_calls "pane: capture (get-text)" get-text

# pane.sh: _wez_pane_kill
reset_log
_wez_pane_kill 1 >/dev/null 2>&1
check_calls "pane: kill (kill-pane)" kill-pane

# pane.sh: _wez_pane_activate
reset_log
_wez_pane_activate 1 >/dev/null 2>&1
check_calls "pane: activate (activate-pane)" activate-pane

# ============================================================
# 2) 呼び出し箇所の取りこぼしを防ぐ: bin/ と lib/ に、--no-auto-start の無い
#    `wezterm cli` の呼び出しが残っていないこと
# ============================================================
# コメントの行と、`wez pane split --help` の説明文の1行は呼び出しではないので外す。
static_hits="$(cd "$PROJECT_DIR" && grep -nE 'wezterm cli' bin/wez lib/*.sh \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' \
  | grep -vF 'wezterm cli --no-auto-start ' \
  | grep -vF '(wezterm cli split-pane -- PROG ...)' || true)"
if [[ -z "$static_hits" ]]; then
  ok "static: no wezterm cli call without --no-auto-start in bin/ and lib/"
else
  fail "static: wezterm cli call(s) without --no-auto-start:
$static_hits"
fi

# ============================================================
# 3) 接続に失敗したとき（wezterm cli が 0 以外で終わる）の扱いが、これまでと同じ
#    「接続できない」(WEZ_EXIT_CONN_FAIL=2) であること
# ============================================================
reset_log
export WEZ_TEST_WEZTERM_FAIL=1
wez_verify_connection "$_TMP_DIR/gui-sock-dummy" >/dev/null 2>&1; rc=$?
unset WEZ_TEST_WEZTERM_FAIL
if [[ "$rc" -eq 2 ]]; then
  ok "conn-fail: failed wezterm cli list maps to CONN_FAIL(2)"
else
  fail "conn-fail: expected exit 2, got $rc"
fi

# ============================================================
printf '\n=== Results: %d passed, %d failed ===\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
