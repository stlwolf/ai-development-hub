#!/usr/bin/env bash
set -euo pipefail

# test_tmux_era.sh — lib/tmux-era.sh の単体テスト（#485・#506・#508）
#
# 起動時刻は PATH-stub tmux で固定する。使う側（oe-ack / oe-activity / oe-undelivered / oe-vitals）での効き方は、
# それぞれのテストが見る。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
STUB_BIN="$_TMP_DIR/bin"; mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_TMUX_LOG"
[[ "${STUB_TMUX_RC:-0}" -eq 0 ]] || { echo "no server running on /tmp/x" >&2; exit "$STUB_TMUX_RC"; }
printf '%s\n' "${STUB_TMUX_START:-}"
EOF
chmod +x "$STUB_BIN/tmux"
export STUB_TMUX_LOG="$_TMP_DIR/tmux.log"; : > "$STUB_TMUX_LOG"
export PATH="$STUB_BIN:$PATH"

# shellcheck source=../lib/tmux-era.sh
source "$PROJECT_DIR/lib/tmux-era.sh"

PASS=0; FAIL=0
ck() { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }

echo "[1] 起動時刻を epoch と、活動ログの ts と同じ形で出す"
export STUB_TMUX_START=1782993600
ck "epoch" "1782993600" "$(oe_tmux_server_start_epoch)"
ck "ts の形（+00:00）" "2026-07-02T12:00:00+00:00" "$(oe_tmux_era_ts)"
ck "start_time を尋ねる" "display-message -p #{start_time}" "$(tail -n1 "$STUB_TMUX_LOG")"
# 書く側（event-bus）の ts と同じ形であること（文字列の比較で前後が決まるため）
ts="$(OE_EVENT_DIR="$_TMP_DIR/ev" bash -c 'source "$1/lib/event-bus.sh"; oe_event_report_received %1 %2 1 x; tail -n1 "$OE_EVENT_DIR/oe-events.jsonl"' _ "$PROJECT_DIR" | jq -r .ts)"
shape() { printf '%s' "$1" | sed 's/[0-9]/9/g'; }
ck "event-bus が書く ts と同じ形" "$(shape "$ts")" "$(shape "$(oe_tmux_era_ts)")"

echo "[2] 引けないとき・数字でないときは空で、0 を返す"
for bad in "" "abc" "0" "12345" "1782993600x" "-1782993600" "178299360012345"; do
  export STUB_TMUX_START="$bad"; rc=0; got="$(oe_tmux_era_ts)" || rc=$?
  ck "[$bad] → 空・0" "/0" "$got/$rc"
done
export STUB_TMUX_START=1782993600
rc=0; got="$(STUB_TMUX_RC=1 oe_tmux_era_ts 2>&1)" || rc=$?
ck "tmux が失敗 → 空・0（stderr にも出さない）" "/0" "$got/$rc"
mkdir -p "$_TMP_DIR/empty"
rc=0
# shellcheck disable=SC2123  # tmux も jq も見つからない PATH を、この中だけで使う
got="$(PATH="$_TMP_DIR/empty"; oe_tmux_era_ts 2>&1)" || rc=$?
ck "tmux が無い → 空・0" "/0" "$got/$rc"

echo "[3] oe_cur_era: 起動と同じ秒からがいまの時代"
in_era() { jq -r --arg era "$2" "$OE_JQ_ERA_DEF"'oe_cur_era' <<< "$1"; }
E=2026-07-02T12:00:00+00:00
ck "1秒前は前の時代"             "false" "$(in_era '{"ts":"2026-07-02T11:59:59+00:00"}' "$E")"
ck "同じ秒はいまの時代"           "true"  "$(in_era '{"ts":"2026-07-02T12:00:00+00:00"}' "$E")"
ck "1秒後はいまの時代"           "true"  "$(in_era '{"ts":"2026-07-02T12:00:01+00:00"}' "$E")"
ck "起動時刻が空なら、すべていまの時代" "true"  "$(in_era '{"ts":"2020-01-01T00:00:00+00:00"}' "")"
ck "ts が無い記録は、いまの時代として扱う" "true"  "$(in_era '{"type":"message_sent"}' "$E")"
ck "ts が文字列でない記録も同じ"   "true"  "$(in_era '{"ts":42}' "$E")"
ck "記録がオブジェクトでなくても落ちない" "true" "$(in_era '"oops"' "$E")"

echo "=== RESULT: pass=${PASS} fail=${FAIL} ==="
oe_test_reached_end
[[ "$FAIL" -eq 0 ]]
