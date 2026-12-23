#!/usr/bin/env bash
set -uo pipefail

# test_wez_stale_socket_env.sh — WEZTERM_UNIX_SOCKET が古いとき、wez が警告を出して
# ソケットの自動検出に戻ることを検証する (#431)
#
# 決まり（ADR-008）:
#   - WEZTERM_UNIX_SOCKET のソケットが無い、または応答しないときは、自動検出に戻る。
#     戻したことと選んだソケットを stderr に出す。
#   - ペインの番号を使う操作は戻らずに止まる。番号は起動し直した WezTerm で振り直されるので、
#     戻ると関係の無いペインを閉じたり、そこへ文字を送ったりするためである。
#   - 変数と違うソケットにつなぐときは、WEZTERM_PANE も使わない（変数と組で渡された番号のため）。
#   - WEZTERM_UNIX_SOCKET のソケットが応答するときは、これまでどおりそれを使う。
#   - --socket の明示は、これまでどおり失敗したらその場でエラーにする（自動検出に戻らない）。
#
# 方式:
#   - PATH 先頭に mock `wezterm` を置く。接続先（WEZTERM_UNIX_SOCKET）が「生きている
#     ソケットの一覧」(LIVE_SOCKETS) に載っているときだけ応答し、載っていなければ exit 1。
#   - HOME を一時ディレクトリに向け、自動検出が見る ~/.local/share/wezterm/ を作る。
#   - bin/wez を子プロセスとして呼ぶ（discover / pane / notify / layout が同じ解決を通ることを見る）。
#
# 本物の Unix ソケットのファイルを作るのに python3 を使う（test_wez_layout.sh と同じ）。
# python3 が無い環境では、全体を skip する。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WEZ="$PROJECT_DIR/bin/wez"

if ! command -v python3 >/dev/null 2>&1; then
  printf 'SKIP: python3 not installed; stale-socket tests need real Unix socket files\n' >&2
  exit 0
fi

_TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$_TMP_DIR"' EXIT
mkdir -p "$_TMP_DIR/pathbin"

FAKE_HOME="$_TMP_DIR/home"
SOCK_DIR="$FAKE_HOME/.local/share/wezterm"
ELSEWHERE="$_TMP_DIR/elsewhere"
LIVE_SOCKETS="$_TMP_DIR/live-sockets"
ERR_FILE="$_TMP_DIR/stderr.txt"
OPS_LOG="$_TMP_DIR/ops.log"   # mock に届いた list 以外の操作と、そのときの WEZTERM_PANE

# --- Fixture: `wezterm cli list --format json` の出力 ---
# tty_name は実在しないパスにする（wez notify が本物の端末へ書き込まないようにする）。
FIXTURE="$_TMP_DIR/fixture.json"
cat > "$FIXTURE" <<'JSON'
[
  {"window_id":0,"tab_id":0,"pane_id":1,"is_active":true,"tty_name":"/nonexistent/tty"}
]
JSON

# --- mock wezterm ---
cat > "$_TMP_DIR/pathbin/wezterm" <<EOF
#!/usr/bin/env bash
if ! grep -qxF -- "\${WEZTERM_UNIX_SOCKET:-}" "$LIVE_SOCKETS" 2>/dev/null; then
  echo "mock wezterm: cannot connect to \${WEZTERM_UNIX_SOCKET:-<unset>}" >&2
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
if [[ "\${1:-}" != "list" ]]; then
  printf '%s [WEZTERM_PANE=%s]\n' "\$*" "\${WEZTERM_PANE:-none}" >> "$OPS_LOG"
fi
case "\${1:-}" in
  list)          cat "$FIXTURE" ;;
  split-pane)    printf '%s\n' "42" ;;
  send-text)     cat > /dev/null ;;
  activate-pane) : ;;
  kill-pane)     : ;;
  *)
    echo "mock wezterm: unexpected args: \$*" >&2
    exit 1
    ;;
esac
exit 0
EOF
chmod +x "$_TMP_DIR/pathbin/wezterm"

export PATH="$_TMP_DIR/pathbin:$PATH"

# --- ソケットの用意 ---
# make_socket <path>: 本物の Unix ソケットのファイルを作る（listen はしない）。
# 相対パスで bind する（ソケットのパスの長さの上限に当たらないようにする）。
make_socket() {
  mkdir -p "$(dirname "$1")"
  python3 - "$1" <<'PY'
import os
import socket
import sys

d, name = os.path.split(sys.argv[1])
os.chdir(d)
s = socket.socket(socket.AF_UNIX)
s.bind(name)
s.close()
PY
}
# 生きているソケット（mock が応答する）と、ファイルだけが残ったソケット（応答しない）
add_live() { make_socket "$1"; printf '%s\n' "$1" >> "$LIVE_SOCKETS"; }
add_dead() { make_socket "$1"; }
reset_world() {
  rm -rf "$SOCK_DIR" "$ELSEWHERE"
  mkdir -p "$SOCK_DIR" "$ELSEWHERE"
  : > "$LIVE_SOCKETS"
}

# --- Test harness ---
PASS=0
FAIL=0
fail() { printf 'FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }
ok()   { printf 'ok: %s\n' "$1"; PASS=$((PASS + 1)); }

# run_wez <WEZTERM_UNIX_SOCKET の値 | UNSET> <wez の引数...>
# 結果は RC（終了コード）・OUT（stdout）・ERR（stderr）に入る。
RC=0
OUT=""
ERR=""
run_wez() {
  local env_sock="$1"
  shift
  : > "$OPS_LOG"
  if [[ "$env_sock" == "UNSET" ]]; then
    OUT="$(unset WEZTERM_UNIX_SOCKET; HOME="$FAKE_HOME" WEZTERM_PANE=1 "$WEZ" "$@" 2>"$ERR_FILE")"
    RC=$?
  else
    OUT="$(HOME="$FAKE_HOME" WEZTERM_PANE=1 WEZTERM_UNIX_SOCKET="$env_sock" "$WEZ" "$@" 2>"$ERR_FILE")"
    RC=$?
  fi
  ERR="$(cat "$ERR_FILE")"
}

# 自動検出に戻る操作（ペインの番号を使わない）
SUBCOMMANDS=("discover" "pane list" "notify title body")
# 戻らずに止まる操作（ペインの番号か WEZTERM_PANE を使う）。どれも mock の list にある番号 1 を指す。
# layout apply は jq が要るので、jq が無い環境では外す。
PANE_OPS=("pane split --bottom" "pane split --bottom --pane-id 1" "pane send 1 hello" "pane capture 1"
          "pane kill 1" "pane activate 1" "notify --pane-id 1 title body")
if command -v jq >/dev/null 2>&1; then
  PANE_OPS+=("layout apply parent-children")
else
  printf 'skip: layout apply cases (jq absent)\n'
fi

# expect_fallback <name> <古い値> <選ばれるはずのソケット>
# 直前の run_wez が成功し、stderr に、変数の名前・古い値・選んだソケットが出ていることを見る。
expect_fallback() {
  local name="$1" stale="$2" chosen="$3"
  if [[ "$RC" -ne 0 ]]; then
    fail "$name: expected exit 0 (fallback to auto-detect), got $RC (stderr: $ERR)"
    return
  fi
  if [[ "$ERR" != *"WEZTERM_UNIX_SOCKET"* || "$ERR" != *"$stale"* || "$ERR" != *"$chosen"* ]]; then
    fail "$name: stderr must name WEZTERM_UNIX_SOCKET, the stale path and the chosen socket (stderr: $ERR)"
    return
  fi
  ok "$name"
}

# ============================================================
# 1) 変数が、存在しないパスを指している → 警告を出して自動検出に戻る（全サブコマンド）
# ============================================================
reset_world
LIVE="$SOCK_DIR/gui-sock-200"
STALE="$SOCK_DIR/gui-sock-100"   # ファイルは無い（前の WezTerm のソケット）
add_live "$LIVE"

for sub in "${SUBCOMMANDS[@]}"; do
  # shellcheck disable=SC2086  # サブコマンドと引数に分けるため、わざと分割させる
  run_wez "$STALE" $sub
  expect_fallback "missing path: wez $sub falls back to auto-detect" "$STALE" "$LIVE"
done

# discover は、選んだソケットを stdout に返す
run_wez "$STALE" discover
if [[ "$RC" -eq 0 && "$OUT" == "$LIVE" ]]; then
  ok "missing path: wez discover prints the auto-detected socket"
else
  fail "missing path: wez discover expected stdout '$LIVE' (rc=$RC out='$OUT')"
fi

# ============================================================
# 2) 変数のパスにソケットのファイルは残っているが、応答しない → 同じく自動検出に戻る
# ============================================================
reset_world
LIVE="$SOCK_DIR/gui-sock-200"
DEAD="$ELSEWHERE/gui-sock-100"   # 自動検出が見ない場所に残ったファイル
add_live "$LIVE"
add_dead "$DEAD"

for sub in "${SUBCOMMANDS[@]}"; do
  # shellcheck disable=SC2086
  run_wez "$DEAD" $sub
  expect_fallback "dead socket file: wez $sub falls back to auto-detect" "$DEAD" "$LIVE"
done

# 残ったファイルが自動検出の置き場にあっても、応答するほうを選ぶ
reset_world
LIVE="$SOCK_DIR/gui-sock-200"
DEAD="$SOCK_DIR/gui-sock-100"
add_live "$LIVE"
add_dead "$DEAD"
run_wez "$DEAD" pane list
expect_fallback "dead socket file in socket dir: wez pane list picks the live socket" "$DEAD" "$LIVE"

# ============================================================
# 2b) ペインの番号を使う操作は、自動検出に戻らずに止まる（全操作・変数のパスが無いときと、応答しないとき）
# ============================================================
# expect_refused <name> <古い値> <見つかったソケット>
# 直前の run_wez が exit 1 で止まり、mock に操作が1つも届かず、stderr に変数の名前・古い値・
# 見つかったソケット・直し方が出ていることを見る。直し方は、起点のペインを WEZTERM_PANE からしか
# 取らない layout apply だけ、両方の変数を入れ直す形である。
expect_refused() {
  local name="$1" stale="$2" found="$3" recover="unset WEZTERM_UNIX_SOCKET WEZTERM_PANE"
  [[ "$name" != *"layout apply"* ]] || recover="export WEZTERM_UNIX_SOCKET=$found WEZTERM_PANE="
  if [[ "$RC" -ne 1 ]]; then
    fail "$name: expected exit 1 (refused), got $RC (stderr: $ERR)"
    return
  fi
  if [[ -s "$OPS_LOG" ]]; then
    fail "$name: an operation reached another GUI: $(cat "$OPS_LOG")"
    return
  fi
  if [[ "$ERR" != *"$stale"* || "$ERR" != *"$found"* || "$ERR" != *"$recover"* ]]; then
    fail "$name: stderr must name the stale path, the found socket and how to recover (stderr: $ERR)"
    return
  fi
  ok "$name"
}

reset_world
LIVE="$SOCK_DIR/gui-sock-200"
STALE="$SOCK_DIR/gui-sock-100"
DEAD="$ELSEWHERE/gui-sock-100"
add_live "$LIVE"
add_dead "$DEAD"
for op in "${PANE_OPS[@]}"; do
  # shellcheck disable=SC2086
  run_wez "$STALE" $op
  expect_refused "missing path: wez $op is refused" "$STALE" "$LIVE"
  # shellcheck disable=SC2086
  run_wez "$DEAD" $op
  expect_refused "dead socket file: wez $op is refused" "$DEAD" "$LIVE"
done

# 2c) --socket で接続先を名指ししたときは、番号を使う操作も通る。ただし、変数と違うソケットなので
#     WEZTERM_PANE は渡さない（番号を省いた split が、起動し直す前の番号のペインを分割しない）
run_wez "$STALE" pane --socket "$LIVE" split --bottom
if [[ "$RC" -eq 0 && "$(cat "$OPS_LOG")" == "split-pane --bottom [WEZTERM_PANE=none]" ]]; then
  ok "explicit --socket: split drops WEZTERM_PANE from another GUI"
else
  fail "explicit --socket: split expected no pane id and no WEZTERM_PANE (rc=$RC ops: $(cat "$OPS_LOG") stderr: $ERR)"
fi
run_wez "$STALE" pane --socket "$LIVE" kill 1
if [[ "$RC" -eq 0 && "$(cat "$OPS_LOG")" == "kill-pane --pane-id 1 "* ]]; then
  ok "explicit --socket: kill with an explicit pane id is allowed"
else
  fail "explicit --socket: kill expected to reach the named GUI (rc=$RC ops: $(cat "$OPS_LOG") stderr: $ERR)"
fi

# layout apply は、--socket だけでは起点のペインが決まらず exit 3 で止まる。直し方が出て、
# そのとおりに両方の変数を入れ直すと通る
if command -v jq >/dev/null 2>&1; then
  run_wez "$STALE" layout --socket "$LIVE" apply parent-children
  if [[ "$RC" -eq 3 && ! -s "$OPS_LOG" && "$ERR" == *"export WEZTERM_UNIX_SOCKET=$LIVE WEZTERM_PANE="* ]]; then
    ok "explicit --socket: layout apply tells how to name the root pane"
  else
    fail "explicit --socket: layout apply expected exit 3 and how to recover (rc=$RC ops: $(cat "$OPS_LOG") stderr: $ERR)"
  fi
  run_wez "$LIVE" layout apply parent-children
  if [[ "$RC" -eq 0 && "$(cat "$OPS_LOG")" == *"split-pane"*"--pane-id 1 "* ]]; then
    ok "recovered variables: layout apply starts from the named root pane"
  else
    fail "recovered variables: layout apply expected to split pane 1 (rc=$RC ops: $(cat "$OPS_LOG") stderr: $ERR)"
  fi
fi

# 2d) --socket が、変数のソケットへの symlink のとき（WezTerm は gui-sock-<番号> への symlink を置く）は
#     同じ GUI なので、WEZTERM_PANE をこれまでどおり使う
ln -s "$LIVE" "$SOCK_DIR/default-link"
printf '%s\n' "$SOCK_DIR/default-link" >> "$LIVE_SOCKETS"
run_wez "$LIVE" pane --socket "$SOCK_DIR/default-link" split --bottom
if [[ "$RC" -eq 0 && "$(cat "$OPS_LOG")" == "split-pane --bottom --pane-id 1 [WEZTERM_PANE=1]" ]]; then
  ok "explicit --socket: a symlink to the variable's socket keeps WEZTERM_PANE"
else
  fail "explicit --socket: symlink expected --pane-id 1 (rc=$RC ops: $(cat "$OPS_LOG") stderr: $ERR)"
fi

# ============================================================
# 3) discover の --quiet / --json は、戻ったときも stderr を出さない（DJ-3）
# ============================================================
reset_world
LIVE="$SOCK_DIR/gui-sock-200"
STALE="$SOCK_DIR/gui-sock-100"
add_live "$LIVE"

run_wez "$STALE" discover --quiet
if [[ "$RC" -eq 0 && "$OUT" == "$LIVE" && -z "$ERR" ]]; then
  ok "quiet: wez discover --quiet falls back silently"
else
  fail "quiet: expected rc=0, stdout '$LIVE', empty stderr (rc=$RC out='$OUT' stderr='$ERR')"
fi

run_wez "$STALE" discover --json
if [[ "$RC" -eq 0 && "$OUT" == *"$LIVE"* && -z "$ERR" ]]; then
  ok "json: wez discover --json falls back silently"
else
  fail "json: expected rc=0, socket '$LIVE' in JSON, empty stderr (rc=$RC out='$OUT' stderr='$ERR')"
fi

# ============================================================
# 4) 戻った先にも使えるソケットが無い → これまでどおりの終了コードで止まり、
#    stderr に変数の名前と古い値が出る（原因が読み取れる）
# ============================================================
# 4a) 自動検出の置き場が空 → exit 1
reset_world
STALE="$SOCK_DIR/gui-sock-100"
for sub in "${SUBCOMMANDS[@]}" "${PANE_OPS[@]}"; do
  # shellcheck disable=SC2086
  run_wez "$STALE" $sub
  if [[ "$RC" -eq 1 && "$ERR" == *"WEZTERM_UNIX_SOCKET"* && "$ERR" == *"$STALE"* ]]; then
    ok "nothing to fall back to: wez $sub exits 1 and names the variable"
  else
    fail "nothing to fall back to: wez $sub expected exit 1 + WEZTERM_UNIX_SOCKET and '$STALE' in stderr (rc=$RC stderr: $ERR)"
  fi
done

# 4b) 置き場のソケットがどれも応答しない → exit 2
reset_world
STALE="$ELSEWHERE/gui-sock-100"
add_dead "$SOCK_DIR/gui-sock-201"
add_dead "$SOCK_DIR/gui-sock-202"
run_wez "$STALE" pane list
if [[ "$RC" -eq 2 && "$ERR" == *"WEZTERM_UNIX_SOCKET"* && "$ERR" == *"$STALE"* ]]; then
  ok "only dead sockets: wez pane list exits 2 and names the variable"
else
  fail "only dead sockets: expected exit 2 + WEZTERM_UNIX_SOCKET and '$STALE' in stderr (rc=$RC stderr: $ERR)"
fi

# 4c) 変数のソケットが応答せず、置き場にあるのもそのファイルだけ → exit 2（接続できない）。原因の変数の名前も出る
reset_world
DEAD="$SOCK_DIR/gui-sock-100"
add_dead "$DEAD"
for sub in "${SUBCOMMANDS[@]}" "${PANE_OPS[@]}"; do
  # shellcheck disable=SC2086
  run_wez "$DEAD" $sub
  if [[ "$RC" -eq 2 && "$ERR" == *"WEZTERM_UNIX_SOCKET is stale"*"$DEAD"* ]]; then
    ok "only the variable's own dead socket: wez $sub exits 2 and names the variable"
  else
    fail "only the variable's own dead socket: wez $sub expected exit 2 + WEZTERM_UNIX_SOCKET and '$DEAD' in stderr (rc=$RC stderr: $ERR)"
  fi
done
for opt in --quiet --json; do
  run_wez "$DEAD" discover "$opt"
  if [[ "$RC" -eq 2 && -z "$OUT$ERR" ]]; then
    ok "only the variable's own dead socket: wez discover $opt stays silent"
  else
    fail "only the variable's own dead socket: wez discover $opt expected exit 2 without output (rc=$RC out='$OUT' stderr: $ERR)"
  fi
done
# 変数が無ければ、同じ失敗でも変数の名前は出さない
run_wez UNSET discover
if [[ "$RC" -eq 2 && "$ERR" == *"Failed to connect to socket"* && "$ERR" != *"WEZTERM_UNIX_SOCKET"* ]]; then
  ok "dead socket without the variable: wez discover does not blame the variable"
else
  fail "dead socket without the variable: expected exit 2 and no mention of WEZTERM_UNIX_SOCKET (rc=$RC stderr: $ERR)"
fi

# ============================================================
# 5) 変数のソケットが応答する → これまでどおりそれを使う（警告なし）
# ============================================================
reset_world
ENV_LIVE="$ELSEWHERE/gui-sock-100"
OTHER_LIVE="$SOCK_DIR/gui-sock-200"
add_live "$ENV_LIVE"
add_live "$OTHER_LIVE"
run_wez "$ENV_LIVE" discover
if [[ "$RC" -eq 0 && "$OUT" == "$ENV_LIVE" && "$ERR" != *"WARNING"* ]]; then
  ok "live variable: wez discover keeps using WEZTERM_UNIX_SOCKET without a warning"
else
  fail "live variable: expected rc=0, stdout '$ENV_LIVE', no warning (rc=$RC out='$OUT' stderr: $ERR)"
fi

# ============================================================
# 6) --socket の明示は、失敗したらその場でエラー（自動検出に戻らない）
# ============================================================
reset_world
LIVE="$SOCK_DIR/gui-sock-200"
MISSING="$SOCK_DIR/gui-sock-100"
DEAD="$ELSEWHERE/gui-sock-300"
add_live "$LIVE"
add_dead "$DEAD"

run_wez UNSET discover --socket "$MISSING"
if [[ "$RC" -eq 1 && "$ERR" == *"Specified socket not found"* ]]; then
  ok "explicit --socket: missing path is an immediate error (no fallback)"
else
  fail "explicit --socket: expected exit 1 + 'Specified socket not found' (rc=$RC stderr: $ERR)"
fi

run_wez UNSET pane --socket "$DEAD" list
if [[ "$RC" -eq 2 ]]; then
  ok "explicit --socket: dead socket is a connection error (no fallback)"
else
  fail "explicit --socket: expected exit 2 for a dead socket (rc=$RC stderr: $ERR)"
fi

# --socket があるときは、変数が古くても警告を出さない（--socket が優先）
run_wez "$MISSING" discover --socket "$LIVE"
if [[ "$RC" -eq 0 && "$OUT" == "$LIVE" && "$ERR" != *"WARNING"* ]]; then
  ok "explicit --socket: wins over a stale variable without a warning"
else
  fail "explicit --socket: expected rc=0, stdout '$LIVE', no warning (rc=$RC out='$OUT' stderr: $ERR)"
fi

# ============================================================
printf '\n=== Results: %d passed, %d failed ===\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
