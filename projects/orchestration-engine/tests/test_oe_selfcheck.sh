#!/usr/bin/env bash
set -euo pipefail

# test_oe_selfcheck.sh — oe-selfcheck の vitals-freshness（#726・統括の見張り oe-vitals の最終走査の鮮度）と、
# pane-session-bridge（#525・直近に書かれた sidecar だけで判定する）と、hook-contract（#526・直近の送信が続けて
# 無印なら broken・宛先が codex の送信は数えない）の検証。hook を実際に通す検証は tests/test_prompt_receipt.sh にある。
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
ckc() { if grep -qE -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }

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

echo "[14] #525: 窓の中の古い sidecar だけが pane を持ち、新しい5件の pane が続けて空なら broken"
beat_reset
# ファイル名の順と時刻の順を逆にして、名前や find の順で選んでいないことも確かめる。
beat a-old "$((NOW - 80000))" "%3"
for i in 1 2 3 4 5; do beat "z-new$i" "$((NOW - i * 10))" ""; done
ck  "verdict は broken（窓に残った古い1件で ok にしない）" "broken" "$(pb "$NOW" | jq -r .verdict)"
ckc "新しい側の5件が続けて空だと言う" "$(pb "$NOW" | jq -r .detail)" "sidecar 6 件のうち、新しい側の 5 件の pane が続けて空"
rm -f "$BD/z-new5.json"
ck  "続けて空なのが4件なら ok のまま" "ok" "$(pb "$NOW" | jq -r .verdict)"
beat z-new5 "$((NOW - 50))" "%4"; beat z-new6 "$((NOW - 60))" ""
ck  "新しい5件のうち最も古い1件が pane を持てば ok" "ok" "$(pb "$NOW" | jq -r .verdict)"
beat z-new5 "$((NOW - 50))" ""
ck  "件数は OE_SELFCHECK_BEAT_EMPTY_STREAK で変えられる" "ok" "$(OE_SELFCHECK_BEAT_EMPTY_STREAK=7 pb "$NOW" | jq -r .verdict)"
ck  "件数が 0 や数でない値なら既定の 5 に戻す" "broken broken" \
    "$(OE_SELFCHECK_BEAT_EMPTY_STREAK=0 pb "$NOW" | jq -r .verdict) $(OE_SELFCHECK_BEAT_EMPTY_STREAK=x pb "$NOW" | jq -r .verdict)"
beat fl "$((NOW - 1))" "%9" '{"floor":true}'
ck  "拍動の床が最も新しくても、続けて空の並びを切らない" "broken" "$(pb "$NOW" | jq -r .verdict)"

# --- hook-contract（#526）。配線と hook の実体は、この節だけの HOME に置く ---
HH="$_TMP_DIR/hook-home"; HE="$_TMP_DIR/hook-state"; HL="$_TMP_DIR/hook-lease"
mkdir -p "$HH/.claude/hooks"
printf '#!/usr/bin/env bash\nexit 0\n' > "$HH/.claude/hooks/oe-prompt-receipt.sh"; chmod +x "$HH/.claude/hooks/oe-prompt-receipt.sh"
jq -cn '{hooks:{UserPromptSubmit:[{hooks:[{type:"command",command:"$HOME/.claude/hooks/oe-prompt-receipt.sh"}]}]}}' > "$HH/.claude/settings.json"
SEQ=0
hc_reset() { rm -rf "$HE" "$HL"; mkdir -p "$HE" "$HL"; : > "$HE/oe-events.jsonl"; }
# snd <何秒前> <1=印あり|0=無印> [宛先の lease_id] — 送信を1件足す（古いものから順に呼ぶ）。印は宛先のペインから出す
snd() {
  SEQ=$((SEQ + 1))
  jq -cn --argjson t "$((NOW - $1))" --arg got "$2" --arg l "${3:-}" --arg n "N$SEQ" '
    def iso: strftime("%Y-%m-%dT%H:%M:%S+00:00");
    { ts:($t|iso), type:"message_sent", from:{pane:"%59",role:"parent",label:"p"},
      to:({pane:"%66",role:"child",label:"c"} + (if $l != "" then {lease_id:$l, generation:1} else {} end)),
      preview:"x", delivery_signal:"unknown", delivery_receipt:{nonce:$n} },
    ( if $got == "1" then { ts:(($t + 1)|iso), type:"prompt_received", from:{pane:"%66",role:"",label:""}, to:{pane:"%59",role:"",label:""}, nonce:$n } else empty end )
  ' >> "$HE/oe-events.jsonl"
}
# lease <lease_id> <項目の JSON> — 宛先の lease の記録を置く
lease() { jq -cn --arg id "$1" --argjson x "$2" '{format:1, lease_id:$id, kind:"delegation", state:"open", current_generation:1, generations:[{generation:1, state:"active", binding:null}]} + $x' > "$HL/$1.json"; }
# hc — hook-contract の要素だけを JSON で出す
hc() { env PATH="$STUB_BIN:$PATH" HOME="$HH" OE_EVENT_DIR="$HE" OE_LEASE_DIR="$HL" OE_SELFCHECK_NOW_EPOCH="$NOW" bash "$OE_SELFCHECK" --json 2>/dev/null | jq -c '.[] | select(.check == "hook-contract")'; }
hcv() { hc | jq -r .verdict; }
CX=01KZ1VQA1979K4S2MMH5YY24ZC; CL=01KZ1VQA1979K4S2MMH5YY24ZD; NOREC=01KZ1VQA1979K4S2MMH5YY24ZE; BAD=01KZ1VQA1979K4S2MMH5YY24ZF; CXOLD=01KZ1VQA1979K4S2MMH5YY24ZG

echo "[15] #526: 窓の中で最も古い1件だけに印があり、そのあとが続けて無印なら broken"
hc_reset
snd 20000 1; for i in $(seq 19 -1 1); do snd "$((i * 100))" 0; done
ck  "verdict は broken（窓に残った古い1件の印で ok にしない）" "broken" "$(hcv)"
ckc "続けて無印の件数と、窓の件数を言う" "$(hc | jq -r .detail)" "送信 20 件のうち、新しい側の 19 件に続けて宛先ペインからの受領印が無い"

echo "[16] #526: 直近の5件が続けて無印なら broken・5件に1件でも印があれば ok"
hc_reset
for i in $(seq 20 -1 6); do snd "$((i * 100))" 1; done; for i in 5 4 3 2 1; do snd "$((i * 100))" 0; done
ck  "直近の5件が無印なら broken" "broken" "$(hcv)"
hc_reset
for i in $(seq 20 -1 6); do snd "$((i * 100))" 0; done; snd 500 1; for i in 4 3 2 1; do snd "$((i * 100))" 0; done
ck  "直近の5件のうち最も古い1件に印があれば ok" "ok" "$(hcv)"
ckc "ok の文は、今までどおり窓の件数を言う" "$(hc | jq -r .detail)" "送信 20 件中 1 件に宛先ペインからの受領印がある"
hc_reset
for i in $(seq 10 -1 1); do snd "$((i * 200))" 1; snd "$((i * 200 - 100))" 0; done
ck  "1件おきに印が欠けるだけなら ok" "ok" "$(hcv)"
ckc "窓の件数に先頭の 0 が付いても、今までどおり読む" "$(OE_SELFCHECK_RECENT_SENDS=08 hc | jq -r .detail)" "送信 8 件中 4 件"

echo "[17] #526: 送信が5件に満たないときと、送った直後の送信の扱いは変えない"
hc_reset; snd 400 1; snd 300 0; snd 200 0; snd 100 0
ck  "4件のうち新しい3件が無印でも、1件に印があれば ok" "ok" "$(hcv)"
hc_reset; snd 300 0; snd 200 0; snd 100 0
ck  "3件とも無印なら broken" "broken" "$(hcv)"
ckc "3件とも無印のときの文は、今までどおり" "$(hc | jq -r .detail)" "送信 3 件すべてに宛先ペインからの受領印が無い"
hc_reset; snd 600 1; for i in 5 4 3 2; do snd "$((i * 100))" 0; done; snd 10 0
ck  "猶予（60秒）の中の無印は、続けて無印の並びに数えない" "ok" "$(hcv)"
hc_reset; snd 700 1; for i in 6 5 4 3 2; do snd "$((i * 100))" 0; done; snd 10 1
ck  "猶予の中の送信に印があっても、母集団に入れない" "broken" "$(hcv)"

echo "[18] #526: 続けて無印と読む件数は OE_SELFCHECK_RECEIPT_MISS_STREAK で変えられる"
hc_reset; snd 600 1; for i in 5 4 3 2 1; do snd "$((i * 100))" 0; done
ck  "既定は 5 件" "broken" "$(hcv)"
ck  "6 にすると ok" "ok" "$(OE_SELFCHECK_RECEIPT_MISS_STREAK=6 hcv)"
ck  "0 や数でない値なら既定の 5 に戻す" "broken broken" "$(OE_SELFCHECK_RECEIPT_MISS_STREAK=0 hcv) $(OE_SELFCHECK_RECEIPT_MISS_STREAK=x hcv)"
hc_reset; snd 600 1; snd 100 0
ck  "0 を渡しても、無印1件だけで broken にしない" "ok" "$(OE_SELFCHECK_RECEIPT_MISS_STREAK=0 hcv)"

echo "[19] #526: 宛先が codex の送信は母集団に入れない（lease の記録で確かめられたものだけ）"
hc_reset; lease "$CX" '{"agent":"codex"}'; lease "$CL" '{"agent":"claude"}'
for i in 10 9 8 7 6; do snd "$((i * 100))" 1 "$CL"; done; for i in 5 4 3 2 1; do snd "$((i * 100))" 0 "$CX"; done
ck  "codex 宛てだけが無印なら ok" "ok" "$(hcv)"
ckc "件数に codex 宛てを入れず、除いた数を言う" "$(hc | jq -r .detail)" "送信 5 件中 5 件に宛先ペインからの受領印がある.*宛先が codex の送信 5 件は数えていない"
hc_reset; lease "$CX" '{"agent":"codex"}'; snd 300 1; for i in 5 4 3; do snd "$((i * 40))" 0 "$CX"; done
for i in 1 2 3; do snd 100 1 "$CX"; done
ckc "codex 宛てに印があっても数えない（claude の hook の配線を見る検査なので）" "$(hc | jq -r .detail)" "送信 1 件中 1 件"
hc_reset; lease "$CX" '{"agent":"codex"}'; snd 200 0 "$CX"; snd 100 0 "$CX"
ck  "codex 宛てしか無ければ indeterminate" "indeterminate" "$(hcv)"
hc_reset; lease "$CX" '{"agent":"codex"}'
snd 9000 1; for i in 5 4 3 2 1; do snd "$((5000 + i * 100))" 0; done; for i in $(seq 25 -1 1); do snd "$((i * 100))" 0 "$CX"; done
ck  "codex 宛てが窓の 20 件を埋めても、その前の送信で判定する" "broken" "$(hcv)"
ckc "窓は codex 宛てを除いてから切り出す" "$(hc | jq -r .detail)" "送信 6 件のうち、新しい側の 5 件"
hc_reset; lease "$CXOLD" '{"generations":[{"generation":1,"state":"active","binding":{"comm":"codex"}}]}'
snd 900 1; for i in 5 4 3 2 1; do snd "$((i * 100))" 0 "$CXOLD"; done
ck  "agent の項目が無い記録は、いまの代の binding の comm で見分ける" "ok" "$(hcv)"

echo "[20] #526: 宛先が codex だと確かめられない送信は、今までどおり母集団に入れる"
hc_reset; printf 'not json\n' > "$HL/$BAD.json"; lease "$CL" '{}'
# 形の違う lease_id でパスを組むと届く場所に、codex の記録を置く（置き場の外を読んでいないことを確かめる）。
printf '%s\n' '{"agent":"codex"}' > "$_TMP_DIR/outside.json"
snd 900 1; snd 500 0; snd 400 0 "$NOREC"; snd 300 0 "$BAD"; snd 200 0 "$CL"; snd 100 0 "../outside"
ck  "lease の無い送信・記録が無い・読めない・agent の無い記録・形の違う lease_id のどれも数える" "broken" "$(hcv)"
ckc "5件とも数えている" "$(hc | jq -r .detail)" "送信 6 件のうち、新しい側の 5 件"
rm -rf "$HL"
ck  "lease の置き場が無くても判定は同じ" "broken" "$(hcv)"
ck  "lease の置き場を作らない（read-only）" "no" "$([[ -e "$HL" ]] && echo yes || echo no)"

echo "[21] #526: 時刻の無い古い記録が1件あっても、直近の送信の判定を止めない"
hc_reset
printf '%s\n' '{"type":"message_sent","from":{"pane":"%59"},"to":{"pane":"%66"},"delivery_receipt":{"nonce":"NOTS"}}' > "$HE/oe-events.jsonl"
printf '%s\n' '{"ts":12345,"type":"message_sent","from":{"pane":"%59"},"to":{"pane":"%66"},"delivery_receipt":{"nonce":"NUMTS"}}' >> "$HE/oe-events.jsonl"
for i in 3 2 1; do snd "$((i * 100))" 1; done
ck  "ts が無い・文字列でない記録は数えずに ok" "ok" "$(hcv)"
ckc "時刻を読める送信だけを数える" "$(hc | jq -r .detail)" "送信 3 件中 3 件"

echo "=== RESULT: pass=${PASS} fail=${FAIL} ==="
oe_test_reached_end
[[ "$FAIL" -eq 0 ]]
