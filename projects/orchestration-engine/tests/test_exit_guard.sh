#!/usr/bin/env bash
# test_exit_guard.sh — テストが途中で止まったときに、終了コードが 0 にならないことを確かめる（#447）
#
# 1. lib/exit-guard.sh の振る舞い（未定義の変数・set -e・正しい終わり・失敗のある終わり）
# 2. このディレクトリのテストが、EXIT の trap を持つなら全部この形になっていること
#
# bash 3.2 での振る舞いは OE_TEST_BASH に 3.2 の bash を渡すと確かめられる（既定は /bin/bash。macOS では 3.2）。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TB="${OE_TEST_BASH:-/bin/bash}"
_TMP_DIR="$(mktemp -d)" || { echo "FATAL: mktemp -d failed" >&2; exit 1; }
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT

PASS=0; FAIL=0
ck() {
  if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS + 1))
  else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL + 1)); fi
}

echo "bash: $TB ($("$TB" --version | head -1))"

# --- 1. 振る舞い ---
# mk <名前> <set の行> <本体>: テストと同じ形の小さいスクリプトを作る。
mk() {
  { printf '#!/usr/bin/env bash\n%s\n' "$2"
    printf 'SCRIPT_DIR=%q\nMARK=%q\n' "$SCRIPT_DIR" "$_TMP_DIR/$1.cleaned"
    # shellcheck disable=SC2016  # 作るスクリプトの中で展開させる
    printf '%s\n' 'source "$SCRIPT_DIR/lib/exit-guard.sh"' \
      'trap '\''oe_test_save_rc "$?"; : > "$MARK"; oe_test_exit'\'' EXIT' "$3"
  } > "$_TMP_DIR/$1.sh"
}
# run <名前>: RC と ERR に入れる。後始末が走ったかは $_TMP_DIR/<名前>.cleaned で分かる。
run() { RC=0; ERR="$("$TB" "$_TMP_DIR/$1.sh" 2>&1 >/dev/null)" || RC=$?; }
yn() { if [ -e "$1" ]; then echo yes; else echo no; fi; }
nz() { if [ "$1" -ne 0 ]; then echo nonzero; else echo zero; fi; }

echo "[1] 途中で止まったら 0 で終わらない"
# shellcheck disable=SC2016  # 作るスクリプトの中で展開させる
for opts in 'set -euo pipefail' 'set -uo pipefail'; do
  mk unbound "$opts" 'echo "$no_such_var"; oe_test_reached_end; [ 0 -eq 0 ]'
  run unbound
  ck "未定義の変数（${opts}）" "nonzero" "$(nz "$RC")"
  ck "後始末は走る（${opts}）" "yes" "$(yn "$_TMP_DIR/unbound.cleaned")"
  rm -f "$_TMP_DIR/unbound.cleaned"
done
mk errexit 'set -euo pipefail' 'false; oe_test_reached_end; [ 0 -eq 0 ]'
run errexit
ck "set -e で止まった" "nonzero" "$(nz "$RC")"
mk early0 'set -euo pipefail' 'exit 0; oe_test_reached_end'
run early0
ck "印を通らずに exit 0" "1" "$RC"
ck "何が起きたかを stderr に出す" "yes" "$(grep -q '最後まで進まずに終わりました' <<< "$ERR" && echo yes || echo no)"

mk dropped 'set -euo pipefail' 'trap - EXIT; oe_test_reached_end; [ 0 -eq 0 ]'
run dropped
ck "途中で trap が外れていたら、最後まで進んでも 1" "1" "$RC"
ck "trap が外れたことを stderr に出す" "yes" "$(grep -q 'trap が途中で外れています' <<< "$ERR" && echo yes || echo no)"

echo "[2] 最後まで進んだら、終了コードを変えない"
mk ok 'set -euo pipefail' 'oe_test_reached_end; [ 0 -eq 0 ]'
run ok
ck "失敗が無い" "0" "$RC"
ck "何も出さない" "" "$ERR"
mk failed 'set -euo pipefail' 'oe_test_reached_end; [ 1 -eq 0 ]'
run failed
ck "失敗がある（最後の判定が偽）" "1" "$RC"
mk code3 'set -euo pipefail' 'exit 3'
run code3
ck "0 でない終了コードはそのまま" "3" "$RC"

# --- 2. このディレクトリのテストの形 ---
# exit_traps <ファイル>: EXIT の trap を置く行を出す。同じ行の手前にほかのコマンドがある形（TD=...; trap ... EXIT）と、
# 字下げした形も検出する。ヒアドキュメントの中（テストが作るスタブ）・注記・引用符の中の文字は数えない。
exit_traps() {
  awk '
    here != "" { t = $0; sub(/^\t+/, "", t); if (t == here) here = ""; next }
    /^[[:space:]]*#/ { next }
    /(^|[;&|({[:space:]])trap[[:space:]]+(\047[^\047]*\047|"[^"]*"|[A-Za-z_][A-Za-z0-9_]*)([[:space:]]+[A-Z0-9]+)*[[:space:]]+EXIT([[:space:];)]|$)/ { print }
    match($0, /<<-?[[:space:]]*[\047"]?[A-Za-z_][A-Za-z0-9_]*/) && substr($0, RSTART, 3) != "<<<" {
      here = substr($0, RSTART, RLENGTH); gsub(/[^A-Za-z0-9_]/, "", here)
    }' "$1"
}
# check_file <ファイル>: 形が足りなければ、足りないものを1行に出す。EXIT の trap が無いテストは対象外（bash 3.2
# でも、trap が無ければ未定義の変数で止まったときに 1 で終わる）。
check_file() {
  local f="$1" traps guarded miss=""
  traps="$(exit_traps "$f" | grep -c . || true)"
  [ "$traps" -gt 0 ] || return 0
  # shellcheck disable=SC2016  # テストに書かれた文字そのものを探す
  guarded="$(exit_traps "$f" | grep -cE '^[[:space:]]*trap '\''oe_test_save_rc "\$\?"; .*; oe_test_exit'\'' EXIT$' || true)"
  [ "$traps" = "$guarded" ] || miss="$miss trap"
  # shellcheck disable=SC2016  # 同上
  grep -qxF 'source "$SCRIPT_DIR/lib/exit-guard.sh"' "$f" || miss="$miss source"
  # 印は最後の判定の直前に置く。途中に置くと、そのあとで止まったのを見逃す。
  # 判定は長くて 4 行（if・exit 1・fi・exit 0）なので、終わりの 5 行の中にあることを見る。
  tail -n 5 "$f" | grep -qx 'oe_test_reached_end' || miss="$miss reached_end"
  printf '%s' "${miss# }"
}

echo "[3] 検査そのものが、足りない形を見つける"
{ echo "trap 'rm -rf x' EXIT"; echo '[ 0 -eq 0 ]'; } > "$_TMP_DIR/bad.sh"
ck "素の trap" "trap source reached_end" "$(check_file "$_TMP_DIR/bad.sh")"
# shellcheck disable=SC2016  # テストに書かれる文字そのもの
{ echo 'source "$SCRIPT_DIR/lib/exit-guard.sh"'
  echo 'trap '\''oe_test_save_rc "$?"; rm -rf x; oe_test_exit'\'' EXIT'
  echo 'oe_test_reached_end'; echo 1; echo 2; echo 3; echo 4; echo '[ 0 -eq 0 ]'; } > "$_TMP_DIR/early.sh"
ck "印が途中にある" "reached_end" "$(check_file "$_TMP_DIR/early.sh")"
# shellcheck disable=SC2016  # 同上
{ echo 'TD="$(mktemp -d)"; trap '\''rm -rf "$TD"'\'' EXIT'; echo '[ 0 -eq 0 ]'; } > "$_TMP_DIR/sameline.sh"
ck "同じ行の手前にほかのコマンドがある trap" "trap source reached_end" "$(check_file "$_TMP_DIR/sameline.sh")"
{ echo 'f() {'; echo '  trap cleanup INT EXIT'; echo '}'; } > "$_TMP_DIR/indent.sh"
ck "字下げした trap" "trap source reached_end" "$(check_file "$_TMP_DIR/indent.sh")"
# shellcheck disable=SC2016  # 同上
{ echo "cat > stub <<'EOF'"; echo 'trap cleanup EXIT'; echo 'EOF'; echo '# trap x EXIT'; echo 'grep x <<< "$y"'; } > "$_TMP_DIR/stub.sh"
ck "ヒアドキュメントの中と注記は数えない" "" "$(check_file "$_TMP_DIR/stub.sh")"
{ echo 'set -u'; echo '[ 0 -eq 0 ]'; } > "$_TMP_DIR/notrap.sh"
ck "trap が無ければ対象外" "" "$(check_file "$_TMP_DIR/notrap.sh")"

echo "[4] このディレクトリのテストが全部この形になっている"
n=0
for f in "$SCRIPT_DIR"/test_*.sh; do
  [ -n "$(exit_traps "$f")" ] || continue
  n=$((n + 1))
  miss="$(check_file "$f")"
  [ -z "$miss" ] || ck "${f##*/}: 足りないものが無い" "" "$miss"
done
ck "EXIT の trap を持つテストを1つ以上見た" "yes" "$([ "$n" -gt 0 ] && echo yes || echo no)"
echo "  見たテスト: ${n} 本"

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ]
