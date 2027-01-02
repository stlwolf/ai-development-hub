#!/usr/bin/env bash
set -euo pipefail

# test_oe_activity.sh — bin/oe-activity（#206 増分1 read-only 投影ビュー）の検証。
#
# liveness は PATH-stub tmux で固定（%59/%66 を alive・%77 は出さない＝gone）。jq は実体。
# fixture の oe-events.jsonl を直に置いて投影（往復カウント / liveness / report/kick 向き /
# inbox フィルタ / timeline(turn 連番・全体時系列・kick 可視) / degrade / 空）を検証する。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OE_ACTIVITY="$PROJECT_DIR/bin/oe-activity"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
# 無害化の文字数上限は呼び出し元の環境から継承される。小さい値を継承すると preview / label の全文を
# 期待する検査が正しい実装でも落ちるので、既定（lib/sanitize.sh の 4000）へ戻す（#242 実装SO の指摘）。
unset OE_SANITIZE_MAX_CP

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
export OE_EVENT_DIR="$_TMP_DIR/events"; mkdir -p "$OE_EVENT_DIR"
EVENTS="$OE_EVENT_DIR/oe-events.jsonl"

# --- stub tmux: list-panes は %59 %66 を返す（%77 は不在＝gone）---
STUB_BIN="$_TMP_DIR/bin"; mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "list-panes" ]]; then printf '%%59\n%%66\n'; exit 0; fi
if [[ "${1:-}" == "display-message" ]]; then printf '%s\n' "${STUB_TMUX_START:-}"; exit 0; fi   # いまのサーバの起動時刻（#485）
exit 0
EOF
chmod +x "$STUB_BIN/tmux"

# fixture: %66 = 生存子（kick + report の 2 往復）、%77 = departed 子（report 1・suspected_miss）
cat > "$EVENTS" <<'EOF'
{"ts":"2026-06-22T12:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"#206 inbox"},"to":{"pane":"%66","role":"child","label":"#206 impl"}}
{"ts":"2026-06-22T12:01:00+00:00","type":"message_sent","from":{"pane":"%59","role":"parent","label":"#206 inbox"},"to":{"pane":"%66","role":"child","label":"#206 impl"},"preview":"increment1 を進めて","delivery_signal":"none"}
{"ts":"2026-06-22T12:02:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"#206 impl"},"to":{"pane":"%59","role":"parent","label":"#206 inbox"},"preview":"DONE-IMPL-REPORT","delivery_signal":"none"}
{"ts":"2026-06-22T12:03:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"#206 inbox"},"to":{"pane":"%77","role":"child","label":"#199 old"}}
{"ts":"2026-06-22T12:04:00+00:00","type":"message_sent","from":{"pane":"%77","role":"child","label":"#199 old"},"to":{"pane":"%59","role":"parent","label":"#206 inbox"},"preview":"PARTIAL-OLD-REPORT","delivery_signal":"suspected_miss"}
EOF

PASS=0; FAIL=0
ck() { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { # contains: <desc> <haystack> <needle>
  if grep -qF -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
ckn() { # not contains: <desc> <haystack> <needle>
  if grep -qF -- "$3" <<< "$2"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }
run() { env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" bash "$OE_ACTIVITY" "$@"; }
# %66 row / %77 row を取り出す（preview マーカで一意特定）
row_of() { printf '%s\n' "$1" | grep -F "$2"; }

echo "[1] overview: 2 関係・新しい順（%77 の最終 12:04 が先頭）"
OUT="$(run)"
ckc "has %66 child label" "$OUT" "#206 impl"
ckc "has %77 child label" "$OUT" "#199 old"
first_data="$(printf '%s\n' "$OUT" | sed -n '3p')"   # 1=title 2=header 3=first row
ckc "newest first = %77 row" "$first_data" "#199 old"

echo "[2] liveness: 生存子=alive / departed 子=gone"
ckc "%66 alive" "$(row_of "$OUT" "DONE-IMPL-REPORT")" "alive"
ckc "%77 gone"  "$(row_of "$OUT" "PARTIAL-OLD-REPORT")" "gone"

echo "[3] 往復回数: %66=2（kick+report）/ %77=1"
r66="$(row_of "$OUT" "DONE-IMPL-REPORT")"; r77="$(row_of "$OUT" "PARTIAL-OLD-REPORT")"
ck "%66 trips=2" "2" "$(printf '%s' "$r66" | awk '{print $2}')"
ck "%77 trips=1" "1" "$(printf '%s' "$r77" | awk '{print $2}')"

echo "[4] delivery（#302）: 反転期間の値（suspected_miss / none）を配送の状態として出さない → 判定不可"
# 列: LIVE TRIPS DELIVERY ... → $3=DELIVERY。この fixture の送信は nonce を持たない（反転期間の記録）。
# #302 より前は %77 に suspected_miss と件数（×N）、%66 に none をそのまま出していた。
ck  "%77 DELIVERY=判定不可（suspected_miss をそのまま出さない）" "判定不可" "$(printf '%s' "$r77" | awk '{print $3}')"
ck  "%66 DELIVERY=判定不可（none をそのまま出さない）"           "判定不可" "$(printf '%s' "$r66" | awk '{print $3}')"
ckn "overview に suspected_miss が出ない"          "$OUT" "suspected_miss"
ckn "overview に suspected_miss の件数（×N）が出ない" "$OUT" "(×"

echo "[5] preview: 直近 message が出る"
ckc "%66 latest preview" "$r66" "DONE-IMPL-REPORT"

echo "[6] inbox: 自分(%59)宛の報告を送信元ごとに（kick は出ない）"
IN="$(run --inbox)"
ckc "inbox header" "$IN" "report inbox (to %59"
ckc "inbox has %66 report" "$IN" "DONE-IMPL-REPORT"
ckc "inbox has %77 report" "$IN" "PARTIAL-OLD-REPORT"
in66="$(row_of "$IN" "DONE-IMPL-REPORT")"
ck "inbox %66 trips=1 (report のみ)" "1" "$(printf '%s' "$in66" | awk '{print $2}')"
ckc "inbox %66 alive" "$in66" "alive"

echo "[7] liveness ?: tmux 失敗時は ? に degrade"
cat > "$STUB_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$STUB_BIN/tmux"
OUT2="$(run)"
ckc "live=? on tmux fail" "$(row_of "$OUT2" "DONE-IMPL-REPORT")" "?"
# stub 復元
cat > "$STUB_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "list-panes" ]]; then printf '%%59\n%%66\n'; exit 0; fi
if [[ "${1:-}" == "display-message" ]]; then printf '%s\n' "${STUB_TMUX_START:-}"; exit 0; fi   # いまのサーバの起動時刻（#485）
exit 0
EOF
chmod +x "$STUB_BIN/tmux"

echo "[8] 空ログ: メッセージ + exit 0"
rc=0; OUT3="$(OE_EVENT_DIR="$_TMP_DIR/empty" bash "$OE_ACTIVITY" 2>&1)" || rc=$?
ck "empty exit 0" "0" "$rc"
ckc "empty message" "$OUT3" "no activity recorded yet"

echo "[9] jq 不在: degrade（件数のみ・exit 0）"
NOJQ="$_TMP_DIR/nojq"; mkdir -p "$NOJQ"
# 「jq だけ不在」の PATH を作る: 現 PATH の全実行可能ファイルを jq 以外 symlink する
# （bash や profile 依存も残るので startup を壊さない）。
IFS=':' read -ra _pdirs <<< "$PATH"
for d in "${_pdirs[@]}"; do
  [[ -d "$d" ]] || continue
  for f in "$d"/*; do
    [[ -x "$f" && ! -d "$f" ]] || continue
    b="$(basename "$f")"
    [[ "$b" == "jq" ]] && continue
    [[ -e "$NOJQ/$b" ]] || ln -s "$f" "$NOJQ/$b" 2>/dev/null || true
  done
done
rc=0; OUT4="$(PATH="$NOJQ" TMUX_PANE="%59" bash "$OE_ACTIVITY" 2>&1)" || rc=$?
ck "nojq exit 0" "0" "$rc"
ckc "nojq notice" "$OUT4" "jq not found"
ckc "nojq count" "$OUT4" "events: 5"

echo "[10] 不正オプション → usage・exit 2"
rc=0; env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" bash "$OE_ACTIVITY" --bogus >/dev/null 2>&1 || rc=$?
ck "bad opt exit 2" "2" "$rc"

echo "[11] 壊れた JSONL 行は read 時にスキップ（degrade・exit 0・実装SO cursor 指摘）"
mkdir -p "$_TMP_DIR/corrupt"
{
  printf '%s\n' 'this is not json {{{'
  printf '%s\n' '{"ts":"2026-06-22T13:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"#206 inbox"},"to":{"pane":"%66","role":"child","label":"#206 impl"}}'
  printf '%s\n' '{"ts":"2026-06-22T13:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"#206 impl"},"to":{"pane":"%59","role":"parent","label":"#206 inbox"},"preview":"VALID-AFTER-CORRUPT","delivery_signal":"none"}'
} > "$_TMP_DIR/corrupt/oe-events.jsonl"
rc=0; OUT5="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/corrupt" bash "$OE_ACTIVITY" 2>&1)" || rc=$?
ck "corrupt exit 0" "0" "$rc"
ckc "valid row survives corrupt line" "$OUT5" "VALID-AFTER-CORRUPT"

echo "[12] timeline: 1 送信 1 行・関係内 turn 連番・全体時系列（古→新）・kick も出る"
TL="$(run --timeline)"
ckc "timeline header" "$TL" "activity timeline"
ckc "timeline shows kick (inbox では出ない送信)" "$TL" "increment1"
ckc "timeline has %66 report" "$TL" "DONE-IMPL-REPORT"
ckc "timeline has %77 report" "$TL" "PARTIAL-OLD-REPORT"
# 行抽出（preview マーカで一意）。列: TURN TS DIR DELIVERY RELATION... PREVIEW → $1=turn
tl_kick="$(row_of "$TL" "increment1")"
tl_rep66="$(row_of "$TL" "DONE-IMPL-REPORT")"
tl_rep77="$(row_of "$TL" "PARTIAL-OLD-REPORT")"
ck "%66 kick turn=1"   "1" "$(printf '%s' "$tl_kick"  | awk '{print $1}')"
ck "%66 report turn=2" "2" "$(printf '%s' "$tl_rep66" | awk '{print $1}')"
ck "%77 report turn=1" "1" "$(printf '%s' "$tl_rep77" | awk '{print $1}')"
ckc "%66 kick dir=kick"     "$tl_kick"  "kick"
ckc "%66 report dir=report" "$tl_rep66" "report"
# #302: 列は TURN TS DIR DELIVERY ... → $4=DELIVERY。反転期間の値をそのまま出さない。
ck  "%77 report DELIVERY=判定不可（suspected_miss をそのまま出さない）" "判定不可" "$(printf '%s' "$tl_rep77" | awk '{print $4}')"
ck  "%66 kick DELIVERY=判定不可（none をそのまま出さない）"             "判定不可" "$(printf '%s' "$tl_kick"  | awk '{print $4}')"
ckn "timeline に suspected_miss が出ない" "$TL" "suspected_miss"
# 全体は時系列（古→新）: 先頭データ行（title+header の次）= 最古 12:01 の kick
tl_first="$(printf '%s\n' "$TL" | sed -n '3p')"
ckc "timeline oldest-first (先頭=12:01 kick)" "$tl_first" "increment1"

echo "[13] timeline: message_sent 無し（spawn のみ）→ (no messages) + exit 0"
mkdir -p "$_TMP_DIR/spawnonly"
printf '%s\n' '{"ts":"2026-06-22T14:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"p"},"to":{"pane":"%66","role":"child","label":"c"}}' > "$_TMP_DIR/spawnonly/oe-events.jsonl"
rc=0; TL2="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/spawnonly" bash "$OE_ACTIVITY" --timeline 2>&1)" || rc=$?
ck "timeline spawn-only exit 0" "0" "$rc"
ckc "timeline spawn-only no-messages msg" "$TL2" "no messages"

echo "[14] timeline: 壊れた JSONL 行は read 時にスキップ（exit 0・有効行は残る）"
rc=0; TL3="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/corrupt" bash "$OE_ACTIVITY" --timeline 2>&1)" || rc=$?
ck "timeline corrupt exit 0" "0" "$rc"
ckc "timeline valid row survives corrupt" "$TL3" "VALID-AFTER-CORRUPT"

echo "[15] 空 label でも列ズレしない（US 区切り・実装SO cursor 指摘・overview + timeline）"
mkdir -p "$_TMP_DIR/emptylabel"
{
  printf '%s\n' '{"ts":"2026-06-22T15:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":""},"to":{"pane":"%66","role":"child","label":""}}'
  printf '%s\n' '{"ts":"2026-06-22T15:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":""},"to":{"pane":"%59","role":"parent","label":""},"preview":"EMPTYLABEL-PREVIEW","delivery_signal":"none"}'
} > "$_TMP_DIR/emptylabel/oe-events.jsonl"
EL_OV="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/emptylabel" bash "$OE_ACTIVITY")"
ckc "overview 空label: preview が正しく出る" "$EL_OV" "EMPTYLABEL-PREVIEW"
ckc "overview 空label: RELATION=%59 → %66" "$(row_of "$EL_OV" "EMPTYLABEL-PREVIEW")" "%59 → %66"
EL_TL="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/emptylabel" bash "$OE_ACTIVITY" --timeline)"
ckc "timeline 空label: preview が正しく出る" "$EL_TL" "EMPTYLABEL-PREVIEW"
el_tl="$(row_of "$EL_TL" "EMPTYLABEL-PREVIEW")"
ckc "timeline 空label: RELATION=%59 → %66" "$el_tl" "%59 → %66"
ck "timeline 空label: turn=1" "1" "$(printf '%s' "$el_tl" | awk '{print $1}')"

echo "[16] preview の制御文字（ESC 等）は空白に置き換える（端末注入防止・実装SO codex 指摘）"
mkdir -p "$_TMP_DIR/ctrl"
{
  printf '%s\n' '{"ts":"2026-06-22T16:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"p"},"to":{"pane":"%66","role":"child","label":"c"}}'
  printf '%s\n' '{"ts":"2026-06-22T16:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"c"},"to":{"pane":"%59","role":"parent","label":"p"},"preview":"CTRL\u001b[31mINJECT","delivery_signal":"none"}'
} > "$_TMP_DIR/ctrl/oe-events.jsonl"
CT="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/ctrl" bash "$OE_ACTIVITY" --timeline)"
ESC="$(printf '\033')"
if printf '%s' "$CT" | LC_ALL=C grep -q "$ESC"; then echo "  FAIL: ESC を置き換えていない"; FAIL=$((FAIL+1)); else echo "  PASS: ESC folded to space"; PASS=$((PASS+1)); fi
ckc "ctrl: 周辺テキスト CTRL 残存" "$CT" "CTRL"
ckc "ctrl: 周辺テキスト INJECT 残存" "$CT" "INJECT"

echo "[17] 同一秒の複数送信でも turn は append 順で決定的（実装SO codex 指摘・idx tiebreak）"
mkdir -p "$_TMP_DIR/samesec"
{
  printf '%s\n' '{"ts":"2026-06-22T17:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"p"},"to":{"pane":"%66","role":"child","label":"c"}}'
  printf '%s\n' '{"ts":"2026-06-22T17:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"c"},"to":{"pane":"%59","role":"parent","label":"p"},"preview":"SS-FIRST","delivery_signal":"none"}'
  printf '%s\n' '{"ts":"2026-06-22T17:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"c"},"to":{"pane":"%59","role":"parent","label":"p"},"preview":"SS-SECOND","delivery_signal":"none"}'
  printf '%s\n' '{"ts":"2026-06-22T17:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"c"},"to":{"pane":"%59","role":"parent","label":"p"},"preview":"SS-THIRD","delivery_signal":"none"}'
} > "$_TMP_DIR/samesec/oe-events.jsonl"
SS="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/samesec" bash "$OE_ACTIVITY" --timeline)"
ck "same-sec FIRST turn=1"  "1" "$(printf '%s' "$(row_of "$SS" "SS-FIRST")"  | awk '{print $1}')"
ck "same-sec SECOND turn=2" "2" "$(printf '%s' "$(row_of "$SS" "SS-SECOND")" | awk '{print $1}')"
ck "same-sec THIRD turn=3"  "3" "$(printf '%s' "$(row_of "$SS" "SS-THIRD")"  | awk '{print $1}')"

echo "[18] inbox PENDING（#206A）: 未ack / 部分ack（count cap で同秒割込み除外）/ 全ack"
mkdir -p "$_TMP_DIR/acked"
{
  printf '%s\n' '{"ts":"2026-07-02T12:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"boss"},"to":{"pane":"%66","role":"child","label":"#206A"}}'
  printf '%s\n' '{"ts":"2026-07-02T12:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"#206A"},"to":{"pane":"%59","role":"parent","label":"boss"},"preview":"ACK-R1","delivery_signal":"none"}'
  printf '%s\n' '{"ts":"2026-07-02T12:05:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"#206A"},"to":{"pane":"%59","role":"parent","label":"boss"},"preview":"ACK-R2","delivery_signal":"none"}'
  # ack（covers=2・frontier=12:05）emit 後、同秒 12:05 に 3 通目が割り込んだ状況を再現
  printf '%s\n' '{"ts":"2026-07-02T12:05:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"#206A"},"to":{"pane":"%59","role":"parent","label":"boss"},"preview":"ACK-R3-SAMESEC","delivery_signal":"none"}'
  printf '%s\n' '{"ts":"2026-07-02T12:05:01+00:00","type":"report_received","from":{"pane":"%59","role":"parent","label":"boss"},"to":{"pane":"%66","role":"child","label":"#206A"},"covers_count":2,"covers_last_ts":"2026-07-02T12:05:00+00:00"}'
  # 未ack の別関係（%77）
  printf '%s\n' '{"ts":"2026-07-02T12:10:00+00:00","type":"message_sent","from":{"pane":"%77","role":"","label":""},"to":{"pane":"%59","role":"","label":""},"preview":"NOACK-X1","delivery_signal":"none"}'
} > "$_TMP_DIR/acked/oe-events.jsonl"
AIN="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/acked" bash "$OE_ACTIVITY" --inbox)"
ckc "inbox PENDING header" "$AIN" "PENDING"
a66="$(row_of "$AIN" "ACK-R3-SAMESEC")"; a77="$(row_of "$AIN" "NOACK-X1")"
# 列: LIVE TRIPS PENDING ... → $3=PENDING。count cap: K=min(2, |ts<=12:05|=3)=2 → pending=3-2=1
ck "%66 部分ack pending=1（同秒割込みは cap で未受領のまま）" "1" "$(printf '%s' "$a66" | awk '{print $3}')"
ck "%77 未ack pending=1" "1" "$(printf '%s' "$a77" | awk '{print $3}')"
# 全 ack: covers=3・frontier=12:05 を追記 → pending=0
printf '%s\n' '{"ts":"2026-07-02T12:11:00+00:00","type":"report_received","from":{"pane":"%59","role":"parent","label":"boss"},"to":{"pane":"%66","role":"child","label":"#206A"},"covers_count":3,"covers_last_ts":"2026-07-02T12:05:00+00:00"}' >> "$_TMP_DIR/acked/oe-events.jsonl"
AIN2="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/acked" bash "$OE_ACTIVITY" --inbox)"
ck "%66 全ack pending=0" "0" "$(printf '%s' "$(row_of "$AIN2" "ACK-R3-SAMESEC")" | awk '{print $3}')"

echo "[19] PENDING 続き: 複数 ack は max（戻ることはない）/ ack 後の新着 / kick は数えない"
# 古い ack（covers=1）を後から追記しても received は max のまま → pending=0 を維持
printf '%s\n' '{"ts":"2026-07-02T12:12:00+00:00","type":"report_received","from":{"pane":"%59","role":"parent","label":"boss"},"to":{"pane":"%66","role":"child","label":"#206A"},"covers_count":1,"covers_last_ts":"2026-07-02T12:01:00+00:00"}' >> "$_TMP_DIR/acked/oe-events.jsonl"
AIN3="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/acked" bash "$OE_ACTIVITY" --inbox)"
ck "古い ack 追記でも pending=0（max・戻ることはない）" "0" "$(printf '%s' "$(row_of "$AIN3" "ACK-R3-SAMESEC")" | awk '{print $3}')"
# ack 後の新着 → pending=1 に戻る。kick（%59→%66）は自分宛てでないので inbox/pending に影響しない
printf '%s\n' '{"ts":"2026-07-02T12:20:00+00:00","type":"message_sent","from":{"pane":"%59","role":"parent","label":"boss"},"to":{"pane":"%66","role":"child","label":"#206A"},"preview":"ACK-KICK","delivery_signal":"none"}' >> "$_TMP_DIR/acked/oe-events.jsonl"
printf '%s\n' '{"ts":"2026-07-02T12:21:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"#206A"},"to":{"pane":"%59","role":"parent","label":"boss"},"preview":"ACK-R4-NEW","delivery_signal":"none"}' >> "$_TMP_DIR/acked/oe-events.jsonl"
AIN4="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/acked" bash "$OE_ACTIVITY" --inbox)"
a66n="$(row_of "$AIN4" "ACK-R4-NEW")"
ck "新着後 pending=1（kick は数えない）" "1" "$(printf '%s' "$a66n" | awk '{print $3}')"
ck "trips=4（report のみ・kick 除外）"   "4" "$(printf '%s' "$a66n" | awk '{print $2}')"

echo "[20] timeline: 受領印(ack)行が interleave（turn=- / dir=ack / covers 表示）"
ATL="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/acked" bash "$OE_ACTIVITY" --timeline)"
ack_row="$(row_of "$ATL" "covers=2")"
ck  "ack 行 turn=-"   "-"   "$(printf '%s' "$ack_row" | awk '{print $1}')"
ck  "ack 行 dir=ack"  "ack" "$(printf '%s' "$ack_row" | awk '{print $3}')"
ckc "ack 行 frontier 表示" "$ack_row" "2026-07-02T12:05:00+00:00"
ckc "ack 行 受領印 preview" "$ack_row" "受領印"
# message 行の turn 連番は ack 行に影響されない
ck "R1 turn=1" "1" "$(printf '%s' "$(row_of "$ATL" "ACK-R1")" | awk '{print $1}')"
ck "R4 turn=5" "5" "$(printf '%s' "$(row_of "$ATL" "ACK-R4-NEW")" | awk '{print $1}')"

echo "[21] 回帰: report_received が混在しても overview の列構成・既存投影は不変"
AOV="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/acked" bash "$OE_ACTIVITY")"
ov66="$(row_of "$AOV" "ACK-R4-NEW")"
ck "overview に PENDING ヘッダは無い" "0" "$(printf '%s\n' "$AOV" | sed -n '2p' | grep -cF PENDING || true)"
ck  "overview trips は kick 込み 5"    "5" "$(printf '%s' "$ov66" | awk '{print $2}')"
ckc "overview 最新 preview"            "$ov66" "ACK-R4-NEW"

echo "[22] #224: read 側で raw preview の tool-call タグ列/box-drawing を無害化（legacy/破損 event 対策・実装SO 検出）"
mkdir -p "$_TMP_DIR/rawtag"
# legacy/破損で jsonl に raw <invoke> + box-drawing(U+2500 は JSON ─) が残った状況を再現。
# write-time サニタイズを経ていない raw preview が会話面へ再露出しないことを検証（ゲート要件）。
{
  printf '%s\n' '{"ts":"2026-06-22T18:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"p"},"to":{"pane":"%66","role":"child","label":"c"}}'
  printf '%s\n' '{"ts":"2026-06-22T18:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"c"},"to":{"pane":"%59","role":"parent","label":"p"},"preview":"<invoke name=\"Bash\">─BOX","delivery_signal":"none"}'
} > "$_TMP_DIR/rawtag/oe-events.jsonl"
RT="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/rawtag" bash "$OE_ACTIVITY" --timeline)"
ckc "read: tag neutralized (< invoke)" "$RT" "< invoke"
if grep -qF '<invoke' <<< "$RT"; then echo "  FAIL: raw <invoke 残存"; FAIL=$((FAIL+1)); else echo "  PASS: raw <invoke 除去"; PASS=$((PASS+1)); fi
_BOXC="$(printf '\342\224\200')"
if printf '%s' "$RT" | LC_ALL=C grep -qF "$_BOXC"; then echo "  FAIL: box-drawing 残存"; FAIL=$((FAIL+1)); else echo "  PASS: box-drawing 除去"; PASS=$((PASS+1)); fi
ckc "read: 周辺テキスト BOX 残存" "$RT" "BOX"

echo "[23] #242: label も会話到達面で無害化（俯瞰・inbox・timeline の3表示・spawn/message/受領印の3つの由来）"
mkdir -p "$_TMP_DIR/labelctrl"
# 子 label = CSI + tool-call タグ列、親 label = US（列区切り）+ OSC + BEL。JSON の \uXXXX 形で書く。
# US は jq 側の cntrl の置き換えが無いと bash の read で列がずれる（TRIPS 列で見る）。<invoke は bash 側の
# oe_sanitize_conversation でしか無害化されないので、label が bash ループで通っていることを確かめる。
{
  printf '%s\n' '{"ts":"2026-06-22T19:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"boss\u001fB\u001b]0;T\u0007"},"to":{"pane":"%66","role":"child","label":"kid\u001b[31mK<invoke X"}}'
  printf '%s\n' '{"ts":"2026-06-22T19:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"kid\u001b[31mK<invoke X"},"to":{"pane":"%59","role":"parent","label":"boss\u001fB\u001b]0;T\u0007"},"preview":"LBL-REPORT","delivery_signal":"none"}'
  printf '%s\n' '{"ts":"2026-06-22T19:02:00+00:00","type":"report_received","from":{"pane":"%59","role":"parent","label":"boss\u001fB\u001b]0;T\u0007"},"to":{"pane":"%66","role":"child","label":"kid\u001b[31mK<invoke X"},"covers_count":1,"covers_last_ts":"2026-06-22T19:01:00+00:00"}'
} > "$_TMP_DIR/labelctrl/oe-events.jsonl"
# 変更前は label の US で列がずれ、MISS 列に文字列が入って set -u の比較で何も出さずに exit 1 になって
# いた（見出しだけが残る）。各表示の終了コードを受け止め、落ちても FAIL として数える。
_ctl_esc="$(printf '\033')"; _ctl_bel="$(printf '\007')"; _ctl_us="$(printf '\037')"
for _view in overview inbox timeline; do
  case "$_view" in
    overview) _args=() ;;
    inbox)    _args=(--inbox) ;;
    timeline) _args=(--timeline) ;;
  esac
  rc=0; LC_OUT="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/labelctrl" bash "$OE_ACTIVITY" ${_args[@]+"${_args[@]}"} 2>&1)" || rc=$?
  ck "$_view: exit 0" "0" "$rc"
  case "$_view" in
    overview) LC_OV="$LC_OUT" ;;
    inbox)    LC_IN="$LC_OUT" ;;
    timeline) LC_TL="$LC_OUT" ;;
  esac
  for _pair in "ESC:$_ctl_esc" "BEL:$_ctl_bel" "US:$_ctl_us"; do
    if printf '%s' "$LC_OUT" | LC_ALL=C grep -qF "${_pair#*:}"; then
      echo "  FAIL: $_view: label の ${_pair%%:*} が生で出ている"; FAIL=$((FAIL+1))
    else
      echo "  PASS: $_view: label の ${_pair%%:*} を出さない"; PASS=$((PASS+1))
    fi
  done
  ckc "$_view: label の tag を無害化（< invoke）" "$LC_OUT" "< invoke"
  if grep -qF '<invoke' <<< "$LC_OUT"; then echo "  FAIL: $_view: label の raw <invoke 残存"; FAIL=$((FAIL+1)); else echo "  PASS: $_view: label の raw <invoke 除去"; PASS=$((PASS+1)); fi
  ckc "$_view: 子 label の周辺テキスト kid 残存" "$LC_OUT" "kid"
  ckc "$_view: preview が残る" "$LC_OUT" "LBL-REPORT"
done
ck "overview: label の US で列がずれない（TRIPS=1）" "1" "$(row_of "$LC_OV" "LBL-REPORT" | awk '{print $2}')"
ck "inbox: label の US で列がずれない（PENDING=0）" "0" "$(row_of "$LC_IN" "LBL-REPORT" | awk '{print $3}')"
ckc "timeline: 受領印の行が出る（ack 行の label も通る）" "$LC_TL" "受領印 covers=1"

echo "[24] #242: 文字列でない label（壊れた記録の数値）でも表示を続ける（jq の置き換えは文字列だけに当てる）"
mkdir -p "$_TMP_DIR/labelnum"
{
  printf '%s\n' '{"ts":"2026-06-22T20:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"p"},"to":{"pane":"%66","role":"child","label":42}}'
  printf '%s\n' '{"ts":"2026-06-22T20:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":42},"to":{"pane":"%59","role":"parent","label":"p"},"preview":"NUMLABEL-REPORT","delivery_signal":"none"}'
} > "$_TMP_DIR/labelnum/oe-events.jsonl"
rc=0; NL_OV="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/labelnum" bash "$OE_ACTIVITY" 2>&1)" || rc=$?
ck  "overview 数値 label: exit 0" "0" "$rc"
ckc "overview 数値 label: 42 (%66) と出る" "$NL_OV" "42 (%66)"
rc=0; NL_TL="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/labelnum" bash "$OE_ACTIVITY" --timeline 2>&1)" || rc=$?
ck  "timeline 数値 label: exit 0" "0" "$rc"
ckc "timeline 数値 label: 42 (%66) と出る" "$NL_TL" "42 (%66)"

echo "[25] #302: DELIVERY は取り込み印（prompt_received）で決め、delivery_signal は見ない"
# 規則は oe-undelivered / oe-confirm と同じ: 送信の nonce と一致する取り込み印を、宛先ペイン自身が
# 出していれば「取り込み印あり」。nonce は在るが印が無ければ「取り込み印なし」。nonce が無ければ
# 判定できないので「判定不可」。delivery_signal の値（none / unknown / suspected_miss）は結果に効かない。
mkdir -p "$_TMP_DIR/receipt"
RCF="$_TMP_DIR/receipt/oe-events.jsonl"
N_KICK="01KZ1VQA1979K4S2MMH5YY24ZA"; N_OK="01KZ1VQA1979K4S2MMH5YY24ZB"
N_NONE="01KZ1VQA1979K4S2MMH5YY24ZC"; N_WRONG="01KZ1VQA1979K4S2MMH5YY24ZD"
rc_run() { env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/receipt" bash "$OE_ACTIVITY" "$@"; }
# 列: overview は LIVE TRIPS DELIVERY → $3、inbox は LIVE TRIPS PENDING DELIVERY → $4、timeline は TURN TS DIR DELIVERY → $4
rc_ov() { row_of "$(rc_run)" "$1" | awk '{print $3}'; }
rc_in() { row_of "$(rc_run --inbox)" "$1" | awk '{print $4}'; }
rc_msg() { # <ts> <from> <to> <preview> <delivery_signal> [nonce]
  local frole=child trole=parent rcpt=""
  if [[ "$2" == "%59" ]]; then frole=parent; trole=child; fi
  if [[ -n "${6:-}" ]]; then rcpt=",\"delivery_receipt\":{\"nonce\":\"$6\"}"; fi
  printf '{"ts":"%s","type":"message_sent","from":{"pane":"%s","role":"%s","label":""},"to":{"pane":"%s","role":"%s","label":""},"preview":"%s","delivery_signal":"%s"%s}\n' \
    "$1" "$2" "$frole" "$3" "$trole" "$4" "$5" "$rcpt"
}
rc_rcpt() { # <ts> <取り込んだペイン> <nonce>（to.pane は emit 時に引けないので常に空）
  printf '{"ts":"%s","type":"prompt_received","from":{"pane":"%s","role":"","label":""},"to":{"pane":"","role":"","label":""},"nonce":"%s"}\n' "$1" "$2" "$3"
}
{
  printf '%s\n' '{"ts":"2026-10-02T12:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"boss"},"to":{"pane":"%66","role":"child","label":"kid"}}'
  # kick（%59→%66）: 取り込み印が送信の記録より先に書かれていても突き合わせる（#336 より前の書き込み順）
  rc_rcpt "2026-10-02T12:01:00+00:00" "%66" "$N_KICK"
  rc_msg  "2026-10-02T12:01:01+00:00" "%59" "%66" "RC-KICK-OK" "none" "$N_KICK"
  # report（%66→%59）: delivery_signal は unknown だが、宛先 %59 の取り込み印が在る
  rc_msg  "2026-10-02T12:02:00+00:00" "%66" "%59" "RC-REP-OK" "unknown" "$N_OK"
  rc_rcpt "2026-10-02T12:02:02+00:00" "%59" "$N_OK"
} > "$RCF"
ck "overview: 直近の送信に宛先の取り込み印 → 取り込み印あり" "取り込み印あり" "$(rc_ov "RC-REP-OK")"
ck "inbox: 直近の報告に自分（宛先）の取り込み印 → 取り込み印あり" "取り込み印あり" "$(rc_in "RC-REP-OK")"
# nonce は在るが、取り込み印が無い
rc_msg "2026-10-02T12:03:00+00:00" "%66" "%59" "RC-REP-NONE" "none" "$N_NONE" >> "$RCF"
ck "overview: nonce は在るが印が無い → 取り込み印なし" "取り込み印なし" "$(rc_ov "RC-REP-NONE")"
ck "inbox: nonce は在るが印が無い → 取り込み印なし"    "取り込み印なし" "$(rc_in "RC-REP-NONE")"
# 別のペイン（%77）が同じ nonce の印を出しても、宛先（%59）の印ではないので「あり」にしない
{
  rc_msg  "2026-10-02T12:04:00+00:00" "%66" "%59" "RC-REP-WRONGPANE" "none" "$N_WRONG"
  rc_rcpt "2026-10-02T12:04:02+00:00" "%77" "$N_WRONG"
} >> "$RCF"
ck "overview: 宛先でないペインの印では「あり」にしない" "取り込み印なし" "$(rc_ov "RC-REP-WRONGPANE")"
# 宛先（%59）の印があとから着けば「あり」に変わる（read のたびに記録から求め直す）
rc_rcpt "2026-10-02T12:09:00+00:00" "%59" "$N_WRONG" >> "$RCF"
ck "overview: 宛先の印があとから着けば 取り込み印あり に変わる" "取り込み印あり" "$(rc_ov "RC-REP-WRONGPANE")"
# nonce の無い送信は、delivery_signal が何であっても判定不可
rc_msg "2026-10-02T12:10:00+00:00" "%66" "%59" "RC-REP-NONONCE" "unknown" >> "$RCF"
ck "overview: nonce 無し（unknown）→ 判定不可" "判定不可" "$(rc_ov "RC-REP-NONONCE")"
rc_msg "2026-10-02T12:11:00+00:00" "%66" "%59" "RC-REP-LEGACY" "suspected_miss" >> "$RCF"
RC_OV="$(rc_run)"; RC_IN="$(rc_run --inbox)"; RC_TL="$(rc_run --timeline)"
ck "overview: nonce 無し（suspected_miss）→ 判定不可" "判定不可" "$(row_of "$RC_OV" "RC-REP-LEGACY" | awk '{print $3}')"
ck "inbox: nonce 無し（suspected_miss）→ 判定不可"    "判定不可" "$(row_of "$RC_IN" "RC-REP-LEGACY" | awk '{print $4}')"
# 取り込み印（prompt_received）は送信ではないので、往復回数にも timeline の行にも数えない
ck "overview: TRIPS は message_sent の数（kick 1 + report 5 = 6）" "6" "$(row_of "$RC_OV" "RC-REP-LEGACY" | awk '{print $2}')"
ck "timeline: 行は送信 6 件だけ（title + header + 6 + 読み方 1 行）" "9" "$(printf '%s\n' "$RC_TL" | grep -c '')"
# timeline は送信 1 件ごとに出す
rc_tl() { row_of "$RC_TL" "$1" | awk '{print $4}'; }
ck "timeline: kick・宛先 %66 の印あり → 取り込み印あり"       "取り込み印あり" "$(rc_tl "RC-KICK-OK")"
ck "timeline: report・宛先 %59 の印あり → 取り込み印あり"     "取り込み印あり" "$(rc_tl "RC-REP-OK")"
ck "timeline: nonce は在るが印が無い → 取り込み印なし"        "取り込み印なし" "$(rc_tl "RC-REP-NONE")"
ck "timeline: 宛先の印があとから着いた送信 → 取り込み印あり"  "取り込み印あり" "$(rc_tl "RC-REP-WRONGPANE")"
ck "timeline: nonce 無し（unknown）→ 判定不可"                "判定不可"       "$(rc_tl "RC-REP-NONONCE")"
ck "timeline: nonce 無し（suspected_miss）→ 判定不可"         "判定不可"       "$(rc_tl "RC-REP-LEGACY")"
# DELIVERY の値は全角なので、表示幅（全角 = 2 桁）でそろえて後ろの列（RELATION）をずらさない。
# timeline の DELIVERY は 16 桁 + 区切り 2 桁: 判定不可（8 桁）の後ろは空白 10、取り込み印あり（14 桁）の後ろは空白 4。
# （timeline の RELATION は送信の記録の label を使う。この fixture では空なので、ペインの番号から始まる）
ck "timeline: 判定不可 の後ろで RELATION の位置がそろう"       "2" "$(printf '%s\n' "$RC_TL" | grep -cE '判定不可 {10}%59 ' || true)"
ck "timeline: 取り込み印あり の後ろで RELATION の位置がそろう" "3" "$(printf '%s\n' "$RC_TL" | grep -cE '取り込み印あり {4}%59 ' || true)"
# overview の DELIVERY は 20 桁 + 区切り 2 桁: 判定不可（8 桁）の後ろは空白 14。
ck "overview: 判定不可 の後ろで RELATION の位置がそろう"       "1" "$(printf '%s\n' "$RC_OV" | grep -cE '判定不可 {14}boss ' || true)"
# 過去の値と取り込み印の結果を同じ列に混ぜない: 3 つの表示のどれにも delivery_signal の値を出さない
for _pair in "overview:$RC_OV" "inbox:$RC_IN" "timeline:$RC_TL"; do
  _v="${_pair%%:*}"; _o="${_pair#*:}"
  ckn "$_v: suspected_miss を出さない" "$_o" "suspected_miss"
  ckn "$_v: unknown を出さない"        "$_o" "unknown"
  ckn "$_v: 件数（×N）を出さない"      "$_o" "(×"
  # 読み方を 1 行添える: 「取り込み印なし」「判定不可」を未着と読ませない
  ckc "$_v: DELIVERY の読み方を添える" "$_o" "DELIVERY の読み方:"
  ckc "$_v: 判定不可は未着ではないと書く" "$(row_of "$_o" "DELIVERY の読み方:")" "判定不可=nonce が無く判定できない（未着ではない）"
done

echo "[26] #302: 壊れた記録（delivery_receipt / nonce / 取り込み印の from が期待の型でない）でも表示を続ける"
mkdir -p "$_TMP_DIR/receiptbad"
{
  printf '%s\n' '{"ts":"2026-10-03T12:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"boss"},"to":{"pane":"%66","role":"child","label":"kid"}}'
  printf '%s\n' '{"ts":"2026-10-03T12:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"kid"},"to":{"pane":"%59","role":"parent","label":"boss"},"preview":"BAD-RECEIPT-STR","delivery_signal":"none","delivery_receipt":"oops"}'
  printf '%s\n' '{"ts":"2026-10-03T12:02:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"kid"},"to":{"pane":"%59","role":"parent","label":"boss"},"preview":"BAD-NONCE-NUM","delivery_signal":"none","delivery_receipt":{"nonce":42}}'
  printf '%s\n' '{"ts":"2026-10-03T12:03:00+00:00","type":"prompt_received","from":"oops","to":{"pane":"","role":"","label":""},"nonce":"01KZ1VQA1979K4S2MMH5YY24ZE"}'
  printf '%s\n' '{"ts":"2026-10-03T12:04:00+00:00","type":"prompt_received","from":{"pane":"%59","role":"","label":""},"to":{"pane":"","role":"","label":""},"nonce":42}'
} > "$_TMP_DIR/receiptbad/oe-events.jsonl"
rc=0; RB_TL="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/receiptbad" bash "$OE_ACTIVITY" --timeline 2>&1)" || rc=$?
ck "timeline 壊れた記録: exit 0" "0" "$rc"
ck "delivery_receipt が文字列 → 判定不可" "判定不可" "$(row_of "$RB_TL" "BAD-RECEIPT-STR" | awk '{print $4}')"
ck "nonce が数値 → 判定不可"             "判定不可" "$(row_of "$RB_TL" "BAD-NONCE-NUM"   | awk '{print $4}')"
rc=0; RB_OV="$(env PATH="$STUB_BIN:$PATH" TMUX_PANE="%59" OE_EVENT_DIR="$_TMP_DIR/receiptbad" bash "$OE_ACTIVITY" 2>&1)" || rc=$?
ck "overview 壊れた記録: exit 0" "0" "$rc"
ck "overview 壊れた記録: 直近の送信は 判定不可" "判定不可" "$(row_of "$RB_OV" "BAD-NONCE-NUM" | awk '{print $3}')"

echo "[27] #508: 既定ではいまの tmux サーバの時代だけを出し、--all-eras で前の時代も別の関係として出す"
# サーバの起動 = 2026-07-02T11:00:00Z。前の時代に %66→%59 が3件（受領印は1件ぶん）と %77→%59 が1件、起動と同じ秒に1件。
# %66 はいまも在る番号（stub で alive）だが、前の時代の %66 とは別のペインである。
ERA_START=1782990000
mkdir -p "$_TMP_DIR/era" "$_TMP_DIR/eraold"
cat > "$_TMP_DIR/era/oe-events.jsonl" <<'EOF'
{"ts":"2026-07-02T10:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"oldboss"},"to":{"pane":"%66","role":"child","label":"oldkid"}}
{"ts":"2026-07-02T10:01:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"oldkid"},"to":{"pane":"%59","role":"parent","label":"oldboss"},"preview":"OLD-1","delivery_signal":"none"}
{"ts":"2026-07-02T10:02:00+00:00","type":"report_received","from":{"pane":"%59","role":"parent","label":"oldboss"},"to":{"pane":"%66","role":"child","label":"oldkid"},"covers_count":1,"covers_last_ts":"2026-07-02T10:01:00+00:00"}
{"ts":"2026-07-02T10:03:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"oldkid"},"to":{"pane":"%59","role":"parent","label":"oldboss"},"preview":"OLD-2","delivery_signal":"none"}
{"ts":"2026-07-02T10:04:00+00:00","type":"message_sent","from":{"pane":"%77","role":"child","label":"oldkid2"},"to":{"pane":"%59","role":"parent","label":"oldboss"},"preview":"OLD-77","delivery_signal":"none"}
{"ts":"2026-07-02T10:59:59+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"oldkid"},"to":{"pane":"%59","role":"parent","label":"oldboss"},"preview":"OLD-3","delivery_signal":"none"}
{"ts":"2026-07-02T11:00:00+00:00","type":"child_spawned","from":{"pane":"%59","role":"parent","label":"newboss"},"to":{"pane":"%66","role":"child","label":"newkid"}}
{"ts":"2026-07-02T11:00:00+00:00","type":"message_sent","from":{"pane":"%66","role":"child","label":"newkid"},"to":{"pane":"%59","role":"parent","label":"newboss"},"preview":"NEW-1","delivery_signal":"none"}
EOF
sed '/T11:/d' "$_TMP_DIR/era/oe-events.jsonl" > "$_TMP_DIR/eraold/oe-events.jsonl"
# runera <起動時刻> <args...> — 偽の tmux に起動時刻を渡す（ERA_DIR で記録を差し替える）
ERA_DIR="$_TMP_DIR/era"
runera() { local st="$1"; shift; env PATH="$STUB_BIN:$PATH" STUB_TMUX_START="$st" TMUX_PANE="%59" OE_EVENT_DIR="$ERA_DIR" bash "$OE_ACTIVITY" "$@" 2>&1; }
# cols <出力> <目印> <n> — 行の先頭 n 列（LIVE/TRIPS、inbox は LIVE/TRIPS/PENDING）
cols() { { row_of "$1" "$2" || true; } | awk -v n="$3" '{print $1 "/" $2 (n==3 ? "/" $3 : "")}'; }
OUT="$(runera "$ERA_START")"
ck  "俯瞰: いまの関係は1往復で alive（起動と同じ秒の送信を含む）" "alive/1" "$(cols "$OUT" "NEW-1" 2)"
ckn "俯瞰: 前の時代の関係を出さない" "$OUT" "OLD-"
ckc "俯瞰: 出していない件数を知らせる（送信4・spawn 1）" "$OUT" "前の tmux サーバの時代の記録 5 件は出していません"
IN="$(runera "$ERA_START" --inbox)"
ck  "inbox: TRIPS 1・PENDING 1（oe-ack が数える件数と同じ）" "alive/1/1" "$(cols "$IN" "NEW-1" 3)"
ckc "inbox: 出していない件数を知らせる（自分宛ての4件）" "$IN" "前の tmux サーバの時代の記録 4 件は出していません"
TL="$(runera "$ERA_START" --timeline)"
ckn "timeline: 前の時代の送信を出さない" "$TL" "OLD-"
ck  "timeline: いまの関係の TURN は1から" "1" "$(row_of "$TL" "NEW-1" | awk '{print $1}')"
ckc "timeline: 出していない件数を知らせる（送信4・受領印1）" "$TL" "前の tmux サーバの時代の記録 5 件は出していません"
OUT="$(runera "$ERA_START" --all-eras)"
ck  "--all-eras: いまの関係はそのまま" "alive/1" "$(cols "$OUT" "NEW-1" 2)"
ck  "--all-eras: 前の %66 は、番号がいま在っても gone（3往復）" "gone/3" "$(cols "$OUT" "OLD-3" 2)"
ck  "--all-eras: いまの時代の行が先" "NEW-1 OLD-3 OLD-77" "$(printf '%s\n' "$OUT" | grep -oE '(OLD|NEW)-[0-9]+' | tr '\n' ' ' | sed 's/ $//')"
ckn "--all-eras: 出していない件数の行は出さない" "$OUT" "出していません"
IN="$(runera "$ERA_START" --inbox --all-eras)"
ck  "--inbox --all-eras: 前の時代は PENDING を - と出す（受領印はもう付けられない）" "gone/3/-" "$(cols "$IN" "OLD-3" 3)"
ck  "--inbox --all-eras: いまの関係の PENDING は 1 のまま" "alive/1/1" "$(cols "$IN" "NEW-1" 3)"
ck  "--all-eras --inbox（順が逆）でも同じ" "$IN" "$(runera "$ERA_START" --all-eras --inbox)"
TL="$(runera "$ERA_START" --timeline --all-eras)"
ck  "--timeline --all-eras: 古い順に並ぶ" "OLD-1 OLD-2 OLD-77 OLD-3 NEW-1" "$(printf '%s\n' "$TL" | grep -oE '(OLD|NEW)-[0-9]+' | tr '\n' ' ' | sed 's/ $//')"
ck  "--timeline --all-eras: TURN は時代ごとに数える" "1" "$(row_of "$TL" "NEW-1" | awk '{print $1}')"
ERA_DIR="$_TMP_DIR/eraold"
rc=0; OUT="$(runera "$ERA_START" --inbox)" || rc=$?
ck  "前の時代しか無い: exit 0" "0" "$rc"
ckc "前の時代しか無い: 報告は無いと出す" "$OUT" "(no reports addressed to %59)"
ckc "前の時代しか無い: 件数を知らせる" "$OUT" "前の tmux サーバの時代の記録 4 件は出していません"
ck  "前の時代しか無い --all-eras: 出す" "gone/3/-" "$(cols "$(runera "$ERA_START" --inbox --all-eras)" "OLD-3" 3)"
ERA_DIR="$_TMP_DIR/era"
for bad in "" "no server running"; do
  OUT="$(runera "$bad" --inbox)"
  ck  "起動時刻が引けない（[$bad]）ときは、いままでどおり1つの関係にまとめる" "alive/4/3" "$(cols "$OUT" "NEW-1" 3)"
  ckn "起動時刻が引けない（[$bad]）ときは、件数の行を出さない" "$OUT" "出していません"
done
rc=0; run --inbox --timeline >/dev/null 2>&1 || rc=$?
ck "--inbox と --timeline を両方渡すと、いままでどおり 2" "2" "$rc"
rc=0; run --all-eras --bogus >/dev/null 2>&1 || rc=$?
ck "--all-eras のあとの知らない引数は 2" "2" "$rc"

echo "=== RESULT: pass=${PASS} fail=${FAIL} ==="
oe_test_reached_end
[[ "$FAIL" -eq 0 ]]
