# shellcheck shell=bash
# exit-guard.sh — テストが最後まで進まずに終わったら、終了コードを 1 にする（#447）
#
# bash 3.2（macOS の /bin/bash）では、set -u と EXIT の trap を両方持つスクリプトが未定義の変数で止まると、
# 終了コードが 0 になる。trap に入った時点の `$?` も 0 なので、`$?` を保存して返すだけでは直らない。
# そこで、最後まで進んだことを印の変数で持ち、印が無いまま 0 で終わろうとしたら 1 に変える。
#
# 使い方（EXIT の trap を持つテストは必ずこの形にする。test_exit_guard.sh が全部のテストを見て確かめる）:
#   # shellcheck source=lib/exit-guard.sh
#   source "$SCRIPT_DIR/lib/exit-guard.sh"
#   trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
#   ...（検査）...
#   oe_test_reached_end          # 最後の判定の直前。途中で正しく終える（skip）ときは、その exit 0 の直前にも置く
#   [[ "$FAIL" -eq 0 ]]

_OE_TEST_REACHED_END=0
_OE_TEST_RC=0

# 印を立てる。その時点で EXIT の trap が外れていたら、ここまでの途中で止まっても見つけられなかったので 1 で終える
# （検査する側の関数が trap を外すことがある。例: lib/cleanup.sh の oe_cleanup。呼んだらすぐ付け直す）。
oe_test_reached_end() {
  case "$(trap -p EXIT)" in
    *oe_test_exit*) _OE_TEST_REACHED_END=1 ;;
    *) printf 'NG: EXIT の trap が途中で外れています: %s\n' "$0" >&2; exit 1 ;;
  esac
}

# trap の最初に、その時点の `$?` を渡して呼ぶ（後始末のコマンドで `$?` が変わる前に控える）。
oe_test_save_rc() { _OE_TEST_RC="$1"; }

# trap の最後に呼ぶ。0 でない終了コードはそのまま返す。
oe_test_exit() {
  if [ "$_OE_TEST_RC" -eq 0 ] && [ "$_OE_TEST_REACHED_END" != 1 ]; then
    printf 'NG: テストが最後まで進まずに終わりました: %s（oe_test_reached_end を通っていません）\n' "$0" >&2
    _OE_TEST_RC=1
  fi
  exit "$_OE_TEST_RC"
}
