#!/usr/bin/env bash
set -euo pipefail

# test_oe_selfcheck.sh — oe-selfcheck の vitals-freshness（#726・統括の見張り oe-vitals の最終走査の鮮度）と、
# pane-session-bridge（#525・直近に書かれた sidecar だけで判定する）の検証。
#
# 見張りの job が止まったことを job 自身は言えないので、job が書く latest.json の古さを oe-selfcheck が読む。
# watchdog-freshness（oe-confirm の鮮度・tests/test_oe_confirm.sh の [12]）と同じ3値で、上限は 2700 秒。
# HOME と状態の置き場は一時ディレクトリにし、tmux は偽物にする（本物の ~/.claude と tmux を読まない）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OE_SELFCHECK="$PROJECT_DIR/bin/oe-selfcheck"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT

STUB_BIN="$_TMP_DIR/bin"; mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "list-panes" ]]; then printf '%%1\n'; exit 0; fi
exit 0
EOF
chmod +x "$STUB_BIN/tmux"
FH="$_TMP_DIR/home"; EV="$_TMP_DIR/state"; mkdir -p "$FH" "$EV/oe-vitals"
LATEST="$EV/oe-vitals/latest.json"

PASS=0; FAIL=0
ck()  { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if printf '%s' "$2" | grep -qE -- "$3"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }

# sc <now> [args...] — 状態の置き場を一時ディレクトリにして oe-selfcheck を回す（broken があれば 1 を返すので終了コードは見ない）
sc() { local now="$1"; shift; env PATH="$STUB_BIN:$PATH" HOME="$FH" OE_EVENT_DIR="$EV" OE_SELFCHECK_NOW_EPOCH="$now" bash "$OE_SELFCHECK" "$@" 2>/dev/null || true; }
# vf <now> [args...] — vitals-freshness の要素だけを JSON で出す
vf() { sc "$@" --json | jq -c '.[] | select(.check == "vitals-freshness")'; }
# write_latest <走査を終えた時刻> [統括の配列の JSON] — 見張りの job が書く形の latest.json を置く
write_latest() {
  jq -n --argjson f "$1" --argjson s "${2:-[]}" '{format:1, scan_started_at_epoch:($f - 5), scan_finished_at_epoch:$f, from_launchd:true, open_supervisors:($s|length), supervisors:$s}' > "$LATEST"
}
NOW=2000000000

echo "[1] 記録が無ければ indeterminate（ok にしない）"
rm -f "$LATEST"
ck  "verdict は indeterminate" "indeterminate" "$(vf "$NOW" | jq -r .verdict)"
ckc "記録が無いと言う" "$(vf "$NOW" | jq -r .detail)" "最終走査の記録が無い"

echo "[2] 走査が新しければ ok・見ている統括の数を出す"
write_latest "$((NOW - 100))" '[{"lease_id":"A","verdict":"healthy","recent_scans":8,"recent_misses":0},{"lease_id":"B","verdict":"context","recent_scans":8,"recent_misses":0}]'
ck  "verdict は ok" "ok" "$(vf "$NOW" | jq -r .verdict)"
ckc "経過と人数を出す" "$(vf "$NOW" | jq -r .detail)" "100 秒前（上限 2700 秒）・統括 2 人を見ている"
ckc "表の形でも1行出る" "$(sc "$NOW")" "vitals-freshness +ok"

echo "[3] 上限は 2700 秒（ちょうどなら ok・1秒でも超えれば broken）"
write_latest "$((NOW - 2700))"
ck  "2700 秒前は ok" "ok" "$(vf "$NOW" | jq -r .verdict)"
write_latest "$((NOW - 2701))"
ck  "2701 秒前は broken" "broken" "$(vf "$NOW" | jq -r .verdict)"
ckc "見張りが黙っている疑いと言う" "$(vf "$NOW" | jq -r .detail)" "見張りが黙っている疑い"
ck  "上限は OE_SELFCHECK_VITALS_MAX_AGE_SEC で変えられる" "ok" "$(OE_SELFCHECK_VITALS_MAX_AGE_SEC=3000 vf "$NOW" | jq -r .verdict)"

echo "[4] 走査の時刻を読めなければ indeterminate"
printf '{"format":1}\n' > "$LATEST"
ck  "時刻が無い記録は indeterminate" "indeterminate" "$(vf "$NOW" | jq -r .verdict)"
printf 'not json\n' > "$LATEST"
ck  "壊れた記録は indeterminate" "indeterminate" "$(vf "$NOW" | jq -r .verdict)"

echo "[5] 拍動が見つからない統括と、直近2時間で半分以上の回に見つからなかった統括の数を、ok でも詳細に出す"
write_latest "$((NOW - 60))" '[{"lease_id":"A","verdict":"heartbeat-not-found","recent_scans":8,"recent_misses":8},{"lease_id":"B","verdict":"healthy","recent_scans":8,"recent_misses":4},{"lease_id":"C","verdict":"healthy","recent_scans":8,"recent_misses":1}]'
ck  "verdict は ok のまま" "ok" "$(vf "$NOW" | jq -r .verdict)"
ckc "見つからない統括の数" "$(vf "$NOW" | jq -r .detail)" "拍動が見つからない統括 1 人"
ckc "半分以上見つからなかった統括の数（A と B）" "$(vf "$NOW" | jq -r .detail)" "半分以上の回に見つからなかった統括 2 人"

echo "[6] --json の配列に vitals-freshness の要素が1つだけあり、ほかの要素と同じ形である"
ck  "vitals-freshness は1つ" "1" "$(sc "$NOW" --json | jq '[.[] | select(.check == "vitals-freshness")] | length')"
ck  "要素の形は check・detail・verdict" "check,detail,verdict" "$(vf "$NOW" | jq -r 'keys | sort | join(",")')"
ck  "watchdog-freshness も残る" "1" "$(sc "$NOW" --json | jq '[.[] | select(.check == "watchdog-freshness")] | length')"

# --- pane-session-bridge（#525）---
# heartbeat の sidecar は書き手が消さないので、置き場には古いものが残り続ける。判定は、直近（既定 86400 秒）に
# statusLine か hook が書いた sidecar だけで決める。sidecar の置き場は一時ディレクトリにする。
BD="$_TMP_DIR/beat"
# pb <now> [args...] — pane-session-bridge の要素だけを JSON で出す
pb() { OE_HEARTBEAT_DIR="$BD" sc "$@" --json | jq -c '.[] | select(.check == "pane-session-bridge")'; }
# beat <名前> <ts> <pane> [足す項目の JSON] — statusLine が書く形の sidecar を置く
beat() {
  local extra="${4:-}"
  [[ -n "$extra" ]] || extra='{}'
  jq -cn --argjson ts "$2" --arg pane "$3" --argjson extra "$extra" '{ts:$ts, context_pct:0, pane:$pane, server_pid:"", model:{}} + $extra' > "$BD/$1.json"
}
beat_reset() { rm -rf "$BD"; mkdir -p "$BD"; }

echo "[7] #525: 古い sidecar が pane を持っていても、直近の sidecar の pane がすべて空なら broken"
beat_reset
beat old 1000 "%3"
beat new1 "$((NOW - 10))" ""; beat new2 "$((NOW - 20))" ""; beat new3 "$((NOW - 30))" ""
ck  "verdict は broken（古い1件で ok にしない）" "broken" "$(pb "$NOW" | jq -r .verdict)"
ckc "直近の件数と、pane がすべて空であることを言う" "$(pb "$NOW" | jq -r .detail)" "sidecar 3 件の pane がすべて空"

echo "[8] #525: 直近の sidecar が1件でも pane を持てば ok（数えるのは直近の分だけ）"
beat new4 "$((NOW - 5))" "%7"
ck  "verdict は ok" "ok" "$(pb "$NOW" | jq -r .verdict)"
ckc "直近の件数で言う（古い1件を足さない）" "$(pb "$NOW" | jq -r .detail)" "sidecar 4 件中 1 件が pane を持つ"

echo "[9] #525: sidecar はあるが直近に書かれたものが無ければ indeterminate（古い sidecar で ok にも broken にもしない）"
beat_reset
beat old 1000 "%3"
ck  "古い sidecar が pane を持っていても indeterminate" "indeterminate" "$(pb "$NOW" | jq -r .verdict)"
ckc "直近に書かれたものが無いと言う" "$(pb "$NOW" | jq -r .detail)" "直近 86400 秒に.*書いたものが無い"
beat_reset
beat old 1000 ""
ck  "古い sidecar の pane が空でも indeterminate" "indeterminate" "$(pb "$NOW" | jq -r .verdict)"

echo "[10] #525: 窓は 86400 秒（ちょうどなら数える・1秒でも古ければ数えない）"
beat_reset
beat edge "$((NOW - 86400))" "%1"
ck  "86400 秒前は数える" "ok" "$(pb "$NOW" | jq -r .verdict)"
beat edge "$((NOW - 86401))" "%1"
ck  "86401 秒前は数えない" "indeterminate" "$(pb "$NOW" | jq -r .verdict)"
ck  "窓は OE_SELFCHECK_BEAT_WINDOW_SEC で変えられる" "ok" "$(OE_SELFCHECK_BEAT_WINDOW_SEC=90000 pb "$NOW" | jq -r .verdict)"

echo "[11] #525: 時刻を読めない sidecar と、未来の時刻の sidecar は、直近に数えない"
beat_reset
beat new1 "$((NOW - 10))" ""
printf '{"pane":"%%3"}\n' > "$BD/no-ts.json"
printf '{"ts":"yesterday","pane":"%%4"}\n' > "$BD/bad-ts.json"
printf 'not json\n' > "$BD/broken.json"
beat future "$((NOW + 3600))" "%5"
ck  "数えるのは直近の1件だけで、その pane が空なので broken" "broken" "$(pb "$NOW" | jq -r .verdict)"
ckc "直近の件数は 1 件" "$(pb "$NOW" | jq -r .detail)" "sidecar 1 件の pane がすべて空"

echo "[12] #525: 拍動の床（engine が lease の名前で書く sidecar）は、pane を必ず持つので数えない"
beat_reset
beat new1 "$((NOW - 10))" ""
beat 01KZ1VQA1979K4S2MMH5YY24ZJ "$((NOW - 5))" "%9" '{"lease_id":"01KZ1VQA1979K4S2MMH5YY24ZJ","generation":1,"floor":true}'
ck  "床が pane を持っていても、ほかの直近の sidecar の pane が空なら broken" "broken" "$(pb "$NOW" | jq -r .verdict)"
rm -f "$BD/new1.json"
ck  "直近にあるのが床だけなら indeterminate" "indeterminate" "$(pb "$NOW" | jq -r .verdict)"

echo "[13] #525: sidecar が1件も無いときは、今までどおり indeterminate"
beat_reset
ck  "0 件は indeterminate" "indeterminate" "$(pb "$NOW" | jq -r .verdict)"
ckc "0 件と言う" "$(pb "$NOW" | jq -r .detail)" "sidecar が 0 件"

echo "=== RESULT: pass=${PASS} fail=${FAIL} ==="
oe_test_reached_end
[[ "$FAIL" -eq 0 ]]
