#!/usr/bin/env bash
# #515: 判定の重複と、別の判定部分から理由を読み取る不具合を検証する。
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../lib/so-verdict.sh
source "$SCRIPT_DIR/../lib/so-verdict.sh"
TMP_ROOT="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$TMP_ROOT"; oe_test_exit' EXIT
if [[ -n "${SO_TEST_AWK:-}" ]]; then
  [[ "$SO_TEST_AWK" == /* && -f "$SO_TEST_AWK" && -x "$SO_TEST_AWK" ]] || { echo 'FATAL: SO_TEST_AWK must be an absolute executable file'; exit 1; }
  mkdir -p "$TMP_ROOT/awk-bin"
  ln -s "$SO_TEST_AWK" "$TMP_ROOT/awk-bin/awk"
  export PATH="$TMP_ROOT/awk-bin:$PATH"
fi
FILE="$TMP_ROOT/codex-stdout.txt"
PASS=0; FAIL=0
ck() {
  if [[ "$2" == "$3" ]]; then PASS=$((PASS+1));
  else echo "FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi
}
check_reply() {
  local label="$1" body="$2" verdict="$3" reason="$4"
  printf '%s\n' "$body" > "$FILE"
  ck "$label verdict" "$verdict" "$(so_verdict_extract_verdict "$FILE")"
  ck "$label reason" "$reason" "$(so_verdict_extract_reason "$FILE")"
}
check_reply normal $'VERDICT: survived\nREASON: actual reason' survived 'actual reason'
check_reply refuted $'VERDICT: refuted\nREASON: actual defect' refuted 'actual defect'
check_reply mixed $'VERDICT: refuted\nREASON: actual defect\nIf fixed:\nVERDICT: survived' unknown ''
so_verdict_collect_lanes "$TMP_ROOT" codex
ck 'duplicate lane becomes error' error "${SO_VERDICT_LANE_VERDICTS[0]}"
ck 'duplicate lane explains ambiguity' yes "$(grep -q '複数' <<< "${SO_VERDICT_LANE_NOTES[0]}" && echo yes || echo no)"
so_verdict_aggregate refuted survived
ck 'duplicate lane cannot survive' refuted "$SO_VERDICT_VERDICT"
check_reply reversed $'VERDICT: survived\nREASON: example\nVERDICT: refuted\nREASON: actual defect' unknown ''
check_reply repeated $'VERDICT: survived\nREASON: first\nVERDICT: survived\nREASON: second' unknown ''
check_reply repeated-refuted $'VERDICT: refuted\nVERDICT: refuted' unknown ''
check_reply case-and-suffix $'  vErDiCt: Survived (not refuted)\n  rEaSoN: 日本語の理由\\path' survived '日本語の理由\path'
check_reply reason-before $'REASON: unrelated\nVERDICT: survived' survived ''
check_reply placeholder-after $'VERDICT: survived\nREASON: actual reason\nVERDICT: <refuted or survived>\nREASON: example' survived 'actual reason'
check_reply placeholder-only-reason $'VERDICT: survived\nVERDICT: <refuted or survived>\nREASON: example' survived ''
check_reply first-reason $'VERDICT: survived\nREASON: first\nREASON: unrelated' survived first
check_reply invalid-token $'VERDICT: survivedness\nREASON: invalid' unknown ''
check_reply no-verdict $'REASON: unrelated' unknown ''
check_reply placeholder-before $'VERDICT: <refuted or survived>\nREASON: example\nVERDICT: survived\nREASON: actual' survived actual
printf 'VERDICT: survived\nREASON: fine\n' > "$FILE"
printf 'tool_status=degraded\n' > "$TMP_ROOT/codex-meta.txt"
so_verdict_collect_lanes "$TMP_ROOT" codex
ck '#448 remains authoritative' error "${SO_VERDICT_LANE_VERDICTS[0]}"
ck '#448 diagnostic preserved' yes "$(grep -q 'ツールの障害' <<< "${SO_VERDICT_LANE_NOTES[0]}" && echo yes || echo no)"
# #516: metaの終了コードとタイムアウト状態が正常終了を示さないレーンは、本文にVERDICTが残っていても数えない。
check_meta_lane() {
  local label="$1" meta="$2" body="$3" verdict="$4" note_pattern="$5"
  printf '%s' "$body" > "$FILE"
  printf '%s' "$meta" > "$TMP_ROOT/codex-meta.txt"
  so_verdict_collect_lanes "$TMP_ROOT" codex
  ck "#516 $label verdict" "$verdict" "${SO_VERDICT_LANE_VERDICTS[0]}"
  ck "#516 $label note" yes "$(grep -qF -- "$note_pattern" <<< "${SO_VERDICT_LANE_NOTES[0]}" && echo yes || echo "no:${SO_VERDICT_LANE_NOTES[0]}")"
}
check_meta_lane timeout-partial $'tool=codex\nexit_code=124\ntimeout_status=timeout_partial\n' $'VERDICT: survived\nREASON: fine\n' error 'timeout_status=timeout_partial'
check_meta_lane error-partial $'tool=codex\nexit_code=1\ntimeout_status=error_partial\n' $'VERDICT: survived\nREASON: fine\n' error 'exit_code=1'
check_meta_lane error-partial-refuted $'tool=codex\nexit_code=1\ntimeout_status=error_partial\n' $'VERDICT: refuted\nREASON: defect\n' error 'error_partial'
check_meta_lane timeout-empty-explains-timeout $'tool=codex\nexit_code=124\ntimeout_status=timeout_empty\n' '' error 'タイムアウト'
check_meta_lane unknown-status $'tool=codex\nexit_code=0\ntimeout_status=something_new\n' $'VERDICT: survived\nREASON: fine\n' error 'something_new'
check_meta_lane exit-code-only $'tool=codex\nexit_code=2\n' $'VERDICT: survived\nREASON: fine\n' error 'exit_code=2'
check_meta_lane success $'tool=codex\nexit_code=0\ntimeout_status=success\ntool_status=not_observed\n' $'VERDICT: survived\nREASON: fine\n' survived fine
check_meta_lane legacy-meta $'tool=codex\nexit_code=0\n' $'VERDICT: survived\nREASON: fine\n' survived fine
check_meta_lane success-empty-keeps-format-note $'tool=codex\nexit_code=0\ntimeout_status=success_empty\n' '' error 'VERDICT 行を取得できませんでした'
check_meta_lane tool-status-first $'tool=codex\nexit_code=124\ntimeout_status=timeout_partial\ntool_status=degraded\n' $'VERDICT: survived\nREASON: fine\n' error 'ツールの障害'
# #516: 試行の途中で止まった meta（#298 の開始側だけが残り、timeout_status も exit_code も無い）も数えない。
check_meta_lane attempt-running $'tool=codex\nattempt=1\nattempt_state=running\ntimeout_limit_seconds=600\nso_compare_version=2026-12-15\n' $'VERDICT: survived\nREASON: fine\n' error 'attempt_state=running'
check_meta_lane attempt-finished $'tool=codex\nattempt=1\nattempt_state=finished\nexit_code=0\ntimeout_status=success\n' $'VERDICT: survived\nREASON: fine\n' survived fine
check_meta_lane before-aggregate $'tool=codex\nexit_code=124\ntimeout_status=timeout_partial\n' $'VERDICT: survived\nREASON: fine\n' error 'timeout_partial'
so_verdict_aggregate refuted survived
ck '#516 abnormal lane cannot survive' refuted "$SO_VERDICT_VERDICT"
# #446: 不正な UTF-8 のバイトがあっても、書いてある判定を数える。UTF-8 のロケールでだけ起きるので、在るものを探して使う。
UTF8_LOCALE="$(locale -a 2>/dev/null | LC_ALL=C grep -iE '^(C|en_US|ja_JP)\.utf-?8$' | head -1 || true)"
check_bytes() {
  local label="$1" body="$2" verdict="$3" loc
  # shellcheck disable=SC2059  # body は \377 などの書式を展開させる固定の文字列
  printf "$body" > "$FILE"
  for loc in C ${UTF8_LOCALE:+"$UTF8_LOCALE"}; do
    ck "#446 $label verdict ($loc)" "$verdict" "$(LC_ALL="$loc" so_verdict_extract_verdict "$FILE")"
  done
}
if [[ -n "$UTF8_LOCALE" ]]; then
  check_bytes 'invalid byte right after refuted' 'VERDICT: refuted\377\nREASON: defect\n' refuted
  check_bytes 'invalid byte in the reason'       'VERDICT: refuted\nREASON: de\377fect\n' refuted
  check_bytes 'invalid byte before the verdict'  'log \377\nVERDICT: survived\nREASON: fine\n' survived
  check_bytes 'invalid byte right after survived' 'VERDICT: survived\377\nREASON: fine\n' unknown
  check_bytes 'negated survived with an invalid byte' 'log \377\nVERDICT: survivedではない\nREASON: x\n' unknown
  check_bytes 'survived with a trailing note and an invalid byte' 'log \377\nVERDICT: survived (partial)\nREASON: x\n' survived
  # Copilot の指摘（#836）: 不正なバイトが足されただけで、判定が survived の側へ変わらない。
  check_bytes 'survived_not with an invalid byte' 'VERDICT: survived_not\nREASON: \377\n' unknown
  printf 'VERDICT:\343\200\200refuted\nVERDICT: survived\nREASON: \377\n' > "$FILE"
  ck '#446 refuted after a full-width space is still counted' unknown "$(LC_ALL="$UTF8_LOCALE" so_verdict_extract_verdict "$FILE")"
  # 壊れたバイトは理由の文でも置き換わる（呼び出し元が JSON に入れられる）。
  printf 'VERDICT: refuted\nREASON: de\377fect\n' > "$FILE"
  ck '#446 invalid byte in the reason is replaced' $'de\357\277\275fect' "$(LC_ALL="$UTF8_LOCALE" so_verdict_extract_reason "$FILE")"
  # 妥当な UTF-8 のファイルの読み方は変えない。
  printf 'VERDICT: refuted。\nREASON: 理由の文\n' > "$FILE"
  ck '#446 valid UTF-8 verdict' refuted "$(LC_ALL="$UTF8_LOCALE" so_verdict_extract_verdict "$FILE")"
  ck '#446 valid UTF-8 reason' '理由の文' "$(LC_ALL="$UTF8_LOCALE" so_verdict_extract_reason "$FILE")"
else
  echo 'SKIP: #446 の検査は UTF-8 のロケールが無いので飛ばした'
fi
echo "=== so_verdict: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[[ "$FAIL" -eq 0 ]]
