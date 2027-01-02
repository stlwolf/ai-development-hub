#!/usr/bin/env bash
# shellcheck disable=SC2031  # lib() が lib を読む subshell は OE_LEASE_DIR などの export 済みの値を変えない
set -euo pipefail

# test_target_resolve.sh — #577 PR-3（送る側）の検証
#
# 見るもの:
#   (A) oe-send <lease_id>: lease から宛先を引き、ペインのフォアグラウンドのプロセスが binding なら送る。
#       活動ログの to に lease を残す
#   (B) oe-send <ラベル>: lease の記録を registry より先に引く。lease で引けなければ registry に落とす（Q77）。
#       binding の無い lease・終わった lease は候補にしない。生きた候補が2つなら決めない
#   (C) 本人を確かめられないとき（フォアグラウンドのプロセスが違う・heartbeat の候補が無い）は送らずに 5。
#       閉じた lease は 1（宛先が無い）
#   (D) oe-send --to-parent: 親の lease へ送る。統括が交代して lease が進んでも、後継のペインへ届く。
#       OE_LEASE_ID が無い子・親が空の子は PARENT_TMUX_PANE に落とす
#   (E) oe-jump: lease のラベルで飛ぶ。本人を確かめられなければ飛ばない
#   (F) oe-select: 選んだペインに lease があれば、lease_id で oe-send に渡す
#   (G) 本物の ~/.claude/state/ と本物の tmux・ps・ペインに届く経路が無い
#
# ps・kill と、lib/tmux-pane-identity.sh が呼ぶ tmux は偽物（tests/fixtures/fake-proc.sh）。
# 送る側の tmux（send-keys など）も PATH の先頭の偽物で、呼ばれた引数を記録するだけである。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN="$PROJECT_DIR/bin"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
REAL_HOME="${HOME:-}"
export HOME="$_TMP_DIR/home"; mkdir -p "$HOME"
# Codex の中で回しても既存の --to-parent の検査が Codex の判定に当たらないように外す（#562・Q120）
unset CODEX_THREAD_ID CODEX_HOME
START_MARK="$_TMP_DIR/.start-mark"; : > "$START_MARK"
unset CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION PARENT_TMUX_PANE 2>/dev/null || true

export OE_LEASE_DIR="$_TMP_DIR/lease" OE_DELEGATE_STATE_DIR="$_TMP_DIR/registry" OE_HEARTBEAT_DIR="$_TMP_DIR/heartbeat"
export OE_EVENT_DIR="$_TMP_DIR/events" OE_PANE_ISSUE_DIR="$_TMP_DIR/pane-issue" OE_JUMP_STATE_DIR="$_TMP_DIR/jump"
export TMUX="/tmp/fake-tmux,4242,0" TMUX_PANE="%1" OE_LEASE_LOCK_RETRY=3
export OE_SEND_FINALIZE=0 OE_SEND_ENTER_DELAY=0
mkdir -p "$OE_LEASE_DIR" "$OE_DELEGATE_STATE_DIR" "$OE_HEARTBEAT_DIR" "$OE_EVENT_DIR" "$OE_PANE_ISSUE_DIR"
EVENTS="$OE_EVENT_DIR/oe-events.jsonl"
WS="$_TMP_DIR/ws"; mkdir -p "$WS"

# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
S1='Sat Nov  7 09:00:00 2026'; S2='Sat Nov  7 09:10:00 2026'; S3='Sat Nov  7 09:20:00 2026'; S4='Sat Nov  7 09:30:00 2026'
reset_proc() {
  : > "$FAKE_PROC_DIR/ps.table"; : > "$FAKE_PROC_DIR/panes"
  fake_proc_add 901 "$S1" claude ttys001 901
  fake_proc_add 902 "$S2" claude ttys002 902
  fake_proc_add 903 "$S3" claude ttys003 903
  fake_proc_add 904 "$S4" claude ttys004 904
  for n in 1 2 3 4; do fake_pane_add "%$n" "/dev/ttys00$n"; done
}
reset_proc

STUB="$_TMP_DIR/stub"; mkdir -p "$STUB"
SENT="$_TMP_DIR/sent.log"; : > "$SENT"
cat > "$STUB/tmux" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  list-panes)
    if [[ "\$*" == *'#{pid}'* ]]; then printf '%%1 4242\n%%2 4242\n%%3 4242\n%%4 4242\n'
    else printf '%%1\n%%2\n%%3\n%%4\n'; fi; exit 0 ;;
  send-keys) printf '%s\n' "\$*" >> "$SENT"; exit 0 ;;
  capture-pane)
    [[ -n "\${FAKE_SCREEN:-}" ]] && cat "\$FAKE_SCREEN"
    [[ -n "\${FAKE_AFTER_CAPTURE:-}" ]] && . "\$FAKE_AFTER_CAPTURE"   # 画面を1回読ませたあとに、宛先の側を変える
    exit 0 ;;
  display-message)
    if [[ "\$*" == *'#{session_id}'* ]]; then printf '\$0 @0\n'; else printf '0\n'; fi; exit 0 ;;
  select-pane|select-window|switch-client) printf 'focus %s\n' "\$*" >> "$SENT"; exit 0 ;;
esac
exit 0
EOF
chmod +x "$STUB/tmux"
export PATH="$STUB:$PATH"

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if grep -qF -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }

lib() { ( set +e
  # shellcheck source=../lib/lease.sh
  . "$PROJECT_DIR/lib/lease.sh"; "$@" ); }
NOW="$(date +%s)"
beat() { jq -cn --arg p "$2" --argjson t "$NOW" '{ts:$t, context_pct:10, pane:$p, server_pid:"4242"}' > "$OE_HEARTBEAT_DIR/$1.json"; }
# mk_lease <kind> <label> <pid> <started> <session_id> [parent] — binding と session_id を持つ lease を作る
mk_lease() {
  local id; id="$(lib oe_lease_create "$1" "$2" "$WS" "${6:-}" 1)"
  lib oe_lease_claim "$id" 0 "$3" "$4" claude "$5"; printf '%s' "$id"; }
sent_to() { awk '{for (i=1;i<=NF;i++) if ($i=="-t") {print $(i+1); exit}}' <(grep -- '-l' "$SENT" | tail -1); }
# 送る側は統括（自分の lease は SUP）。ラベルは自分の lease を親に持つ子だけから引く。
send() { : > "$SENT"; set +e; OUT="$(OE_LEASE_ID="$SUP" "$BASH" "$BIN/oe-send" "$@" 2>&1)"; RC=$?; set -e; }

SUP="$(mk_lease supervisor cockpit 901 "$S1" sid-sup)"; beat sid-sup %1
C2="$(mk_lease delegation '#900' 902 "$S2" sid-c2 "$SUP")"; beat sid-c2 %2

echo "=== (A) lease_id で送る ==="
send "$C2" "hello"
ck  "0 で終わる" "0" "$RC"
ck  "lease のペインへ送る" "%2" "$(sent_to)"
ckc "lease を名乗る" "$OUT" "lease ${C2} generation 1"
ck  "活動ログの to に lease を残す" "${C2}:1" "$(jq -r 'select(.type=="message_sent") | "\(.to.lease_id):\(.to.generation)"' "$EVENTS" | tail -1)"

echo "=== (B) ラベルで送る ==="
# registry と pane-issue は古いペイン（%3）を指しているが、lease の記録が先に効く
printf '{"name":"#900"}\n' > "$OE_PANE_ISSUE_DIR/4242__3"
send '#900' "hi"
ck  "(1) lease のペインへ送る" "%2" "$(sent_to)"
rm -f "$OE_PANE_ISSUE_DIR/4242__3"
printf '{"name":"#701"}\n' > "$OE_PANE_ISSUE_DIR/4242__3"
send '#701' "hi"
ck  "(2) lease で引けなければ古い引き方で送る" "%3" "$(sent_to)"
U="$(lib oe_lease_create delegation '#702' "$WS" "$SUP" 1)"
printf '{"name":"#702"}\n' > "$OE_PANE_ISSUE_DIR/4242__3"
send '#702' "hi"
ck  "(3) binding の無い lease しか無ければ古い引き方で送る" "%3" "$(sent_to)"
ckc "(3) そう言う" "$OUT" "binding が無い（${U}"
D="$(mk_lease delegation '#703' 904 "$S4" sid-d "$SUP")"; beat sid-d %4
fake_proc_del 904
L3="$(mk_lease delegation '#703' 903 "$S3" sid-l3 "$SUP")"; beat sid-l3 %3
send '#703' "hi"
ck  "(4) 終わった lease は候補にせず、生きている方へ送る" "%3" "$(sent_to)"
ckc "(4) 生きている方の lease を名乗る" "$OUT" "lease ${L3}"
reset_proc
send '#703' "hi"
ck  "(5) 生きた候補が2つなら決めない（1）" "1" "$RC"
ckc "(5) そう言う" "$OUT" "1つに決まりません"
ck  "(5) 送らない" "0" "$(grep -c -- '-l' "$SENT" || true)"
lib oe_lease_close "$D" "$(lib oe_lease_epoch "$D")" >/dev/null || true
OTHER="$(mk_lease supervisor other 904 "$S4" sid-other)"
O6="$(mk_lease delegation '#706' 903 "$S3" sid-o6 "$OTHER")"; beat sid-o6 %3
send '#706' "hi"
ck  "(6) 別の統括の子のラベルは lease から引かない（registry にも無いので 1）" "1" "$RC"
ck  "(6) 別の統括の子へ送らない" "0" "$(grep -c -- '-l' "$SENT" || true)"
: > "$SENT"; set +e; OUT="$(OE_LEASE_ID="$OTHER" "$BASH" "$BIN/oe-send" '#706' "hi" 2>&1)"; RC=$?; set -e
ck  "(6) その統括からは引ける" "%3" "$(sent_to)"
lib oe_lease_close "$O6" "$(lib oe_lease_epoch "$O6")" >/dev/null || true
lib oe_lease_close "$OTHER" "$(lib oe_lease_epoch "$OTHER")" >/dev/null || true

BS="$(mk_lease delegation 'a\b' 903 "$S3" sid-bs "$SUP")"; beat sid-bs %3
send 'a\b' "hi"
ck  "(7) バックスラッシュを含むラベルも lease から引く（Copilot の指摘）" "%3" "$(sent_to)"
ckc "(7) lease を名乗る" "$OUT" "lease ${BS}"
lib oe_lease_close "$BS" "$(lib oe_lease_epoch "$BS")" >/dev/null || true

echo "=== (C) 本人を確かめられなければ送らない ==="
fake_proc_del 902; fake_proc_add 950 'Sat Nov  7 12:00:00 2026' claude ttys002 950
send "$C2" "hi"
ck  "(1) フォアグラウンドのプロセスが違えば 5" "5" "$RC"
ckc "(1) 理由を言う" "$OUT" "binding（pid と開始時刻）と一致しません"
ckc "(1) 逃げ道を言う" "$OUT" "oe send %N"
ck  "(1) 送らない" "0" "$(grep -c -- '-l' "$SENT" || true)"
reset_proc
mv "$OE_HEARTBEAT_DIR/sid-c2.json" "$_TMP_DIR/away.json"
send "$C2" "hi"
ck  "(2) heartbeat の候補が無ければ 5" "5" "$RC"
mv "$_TMP_DIR/away.json" "$OE_HEARTBEAT_DIR/sid-c2.json"
X="$(mk_lease delegation '#704' 903 "$S3" sid-x)"; lib oe_lease_close "$X" "$(lib oe_lease_epoch "$X")" >/dev/null || true
send "$X" "hi"
ck  "(3) 閉じた lease は 1" "1" "$RC"

echo "=== (D) --to-parent ==="
send --to-parent "report"
ck  "(0) 親が分からなければ 1" "1" "$RC"
: > "$SENT"; set +e; OUT="$(OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e
ck  "(1) 親の lease のペインへ送る" "%1" "$(sent_to)"
ck  "(1) 活動ログの from と to に lease を残す" "${C2}:1>${SUP}:1" "$(jq -r 'select(.type=="message_sent") | "\(.from.lease_id):\(.from.generation)>\(.to.lease_id):\(.to.generation)"' "$EVENTS" | tail -1)"
# 統括が交代した: lease を進め、後継（pid 903・%3）が持ち主になる
# #710: planned は前任の有効な退任の申告を求める。いまの binding が申告を書いてから進める
lib oe_lease_declare_retire "$SUP" "$(jq -r '.generations[-1].binding.pid' "$OE_LEASE_DIR/$SUP.json")" \
  "$(jq -r '.generations[-1].binding.started' "$OE_LEASE_DIR/$SUP.json")" "$_TMP_DIR/handoff.md"
lib oe_lease_advance "$SUP" "$(lib oe_lease_epoch "$SUP")" planned 903 "$S3" claude "$_TMP_DIR/handoff.md" >/dev/null
lib oe_lease_register_session "$SUP" sid-sup2 903 "$S3"; beat sid-sup2 %3
: > "$SENT"; set +e; OUT="$(OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e
ck  "(2) 交代のあとは後継のペインへ送る" "%3" "$(sent_to)"
ckc "(2) 進んだ generation を名乗る" "$OUT" "generation 2"
: > "$SENT"; set +e; OUT="$(PARENT_TMUX_PANE=%4 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e
ck  "(3) OE_LEASE_ID が無い子は PARENT_TMUX_PANE へ送る" "%4" "$(sent_to)"
ckc "(3) そう言う" "$OUT" "OE_LEASE_ID が無い子なので PARENT_TMUX_PANE"
NP="$(mk_lease delegation '#705' 904 "$S4" sid-np)"
: > "$SENT"; set +e; OUT="$(OE_LEASE_ID="$NP" OE_GENERATION=1 PARENT_TMUX_PANE=%1 TMUX_PANE=%4 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e
ck  "(4) 自分の lease に親が無ければ PARENT_TMUX_PANE へ送る" "%1" "$(sent_to)"
ckc "(4) そう言う" "$OUT" "親の lease が書かれていない"
set +e; OUT="$("$BASH" "$BIN/oe-send" --to-parent 2>&1)"; RC=$?; set -e
ck  "(5) 送る文が無ければ 2（呼び方の誤り）" "2" "$RC"
: > "$SENT"; set +e; OUT="$(OE_LEASE_ID=00000000000000000000000000 PARENT_TMUX_PANE=%1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e
ck  "(6) 自分の lease の記録を読めなければ PARENT_TMUX_PANE に落とさず 2（Copilot の指摘）" "2" "$RC"
ck  "(6) 送らない" "0" "$(grep -c -- '-l' "$SENT" || true)"
ckc "(6) そう言う" "$OUT" "記録を読めないので、送りません"
# (7) #562・Q120: Codex の子では、実行した会話（CODEX_THREAD_ID）の記録の source が cli のときだけ親へ送る
CH="$_TMP_DIR/codex-home"; mkdir -p "$CH/sessions/2026/11/15"
printf '%s\n' '{"type":"session_meta","payload":{"id":"01a1dafa-0000-7000-8000-00000000c11a","source":"cli"}}' > "$CH/sessions/2026/11/15/rollout-2026-11-15T01-00-00-01a1dafa-0000-7000-8000-00000000c11a.jsonl"
printf '%s\n' '{"type":"session_meta","payload":{"id":"01a1dafa-0000-7000-8000-0000000e8ec0","source":"exec"}}' > "$CH/sessions/2026/11/15/rollout-2026-11-15T01-00-01-01a1dafa-0000-7000-8000-0000000e8ec0.jsonl"
printf '%s\n' '{"type":"session_meta","payload":{"id":"01a1dafa-0000-7000-8000-0000000005ab","source":{"subagent":"review"}}}' > "$CH/sessions/2026/11/15/rollout-2026-11-15T01-00-02-01a1dafa-0000-7000-8000-0000000005ab.jsonl"
cx() { : > "$SENT"; set +e; OUT="$(CODEX_HOME="$CH" CODEX_THREAD_ID="$1" OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e; }
cx 01a1dafa-0000-7000-8000-00000000c11a
ck  "(7) 主の会話（source が cli）からは親へ送る" "0" "$RC"
ck  "(7) 親のいまのペインへ" "%3" "$(sent_to)"
cx 01a1dafa-0000-7000-8000-0000000e8ec0
ck  "(7) codex exec の会話（source が exec）からは 6 で断る" "6" "$RC"
ck  "(7) 送らない" "0" "$(grep -c -- '-l' "$SENT" || true)"
ckc "(7) 主の会話でないと言う" "$OUT" "主の会話ではないので、親へ送りません"
cx 01a1dafa-0000-7000-8000-0000000005ab
ck  "(7) サブエージェントの会話からは 6 で断る" "6" "$RC"
ck  "(7) サブエージェントのときも送らない" "0" "$(grep -c -- '-l' "$SENT" || true)"
cx 01a1dafa-0000-7000-8000-0000000ae63a
ck  "(7) 記録の無い内部の会話（記憶の整理など）からは 6 で断る" "6" "$RC"
ck  "(7) 記録の無い会話のときも送らない" "0" "$(grep -c -- '-l' "$SENT" || true)"
ckc "(7) 記録が見つからないと言う（主の会話でないと断定しない）" "$OUT" "主の会話だと確かめられない（記録が見つからない"
# 記録の置き場が symlink でも、主の会話の記録をたどって送る（実装SO の指摘）
CHL="$_TMP_DIR/codex-home-link"; mkdir -p "$CHL"; ln -s "$CH/sessions" "$CHL/sessions"
: > "$SENT"; set +e; OUT="$(CODEX_HOME="$CHL" CODEX_THREAD_ID=01a1dafa-0000-7000-8000-00000000c11a OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e
ck  "(7) 置き場が symlink でも主の会話からは送る" "0" "$RC"
# 先頭が session_meta でない（書きかけなど）記録は、読めないと言って断る
printf '%s\n' '{"type":"event_msg","payload":{}}' > "$CH/sessions/2026/11/15/rollout-2026-11-15T01-00-03-01a1dafa-0000-7000-8000-0000000b10c0.jsonl"
cx 01a1dafa-0000-7000-8000-0000000b10c0
ck  "(7) 先頭の session_meta を読めない記録は 6 で断る" "6" "$RC"
ckc "(7) 読めないと言う" "$OUT" "先頭の session_meta を読めない"
cx 'bad id*'
ck  "(7) thread の ID の形が違えば 6 で断る" "6" "$RC"
: > "$SENT"; set +e; OUT="$(CODEX_HOME="$CH" CODEX_THREAD_ID=01a1dafa-0000-7000-8000-0000000e8ec0 "$BASH" "$BIN/oe-send" %3 "x" 2>&1)"; RC=$?; set -e
ck  "(7) --to-parent でない送信は判定しない（生のペイン番号へは送る）" "0" "$RC"
# #653: 以前の形式とロールバックしたあとの形式をたどる。
cp "$CH/sessions/2026/11/15/rollout-2026-11-15T01-00-00-01a1dafa-0000-7000-8000-00000000c11a.jsonl" \
  "$CH/sessions/rollout-2026-11-15T01-00-05-01a1dafa-0000-7000-8000-00000000c11a_rollout-id.jsonl"
cx 01a1dafa-0000-7000-8000-00000000c11a
ck "(7) 同じ thread のロールバックの前と後の記録を読める" "0" "$RC"
mv "$CH/sessions/2026/11/15/rollout-2026-11-15T01-00-00-01a1dafa-0000-7000-8000-00000000c11a.jsonl" "$CH/original.jsonl"
cx 01a1dafa-0000-7000-8000-00000000c11a
ck "(7) ロールバックしたあとの記録だけでも送れる" "0" "$RC"
if command -v zstd >/dev/null 2>&1; then
  rewound="$CH/sessions/rollout-2026-11-15T01-00-05-01a1dafa-0000-7000-8000-00000000c11a_rollout-id.jsonl"
  zstd -q -o "$rewound.zst" "$rewound"
  mv "$rewound" "$CH/rewound.jsonl"
  cx 01a1dafa-0000-7000-8000-00000000c11a
  ck "(7) 圧縮されたロールバックしたあとの記録も読める" "0" "$RC"
  mv "$CH/rewound.jsonl" "$rewound"
fi
codex_record="$OE_LEASE_DIR/$C2.json"
jq '.agent = "codex"' "$codex_record" > "$codex_record.next"
mv "$codex_record.next" "$codex_record"
cx 01a1dafa-0000-7000-8000-00000000c11a
ck "(7) source が cli でも登録された Codex の会話と違えば送らない" "6" "$RC"
ckc "(7) 登録された会話と違うと伝える" "$OUT" "登録された会話と違います"
jq '.generations[0].session_ids = []' "$codex_record" > "$codex_record.next"
mv "$codex_record.next" "$codex_record"
cx 01a1dafa-0000-7000-8000-00000000c11a
ck "(7) Codex の会話が未登録なら送らない" "6" "$RC"
jq '.generations[0].session_ids = ["01a1dafa-0000-7000-8000-00000000c11a"]' "$codex_record" > "$codex_record.next"
mv "$codex_record.next" "$codex_record"
cx 01a1dafa-0000-7000-8000-00000000c11a
ck "(7) 登録済みの主の会話から送れる" "0" "$RC"
ck "(7) 親のいまのペインへ" "%3" "$(sent_to)"
# (7)(8) #355 T-9: 親の lease へ送れなかったときだけ delivery_held を残す
held_n() { jq -s '[.[] | select(.type=="delivery_held")] | length' "$EVENTS"; }
H0="$(held_n)"
fake_proc_del 903   # 後継の統括（generation 2）が落ちた
: > "$SENT"; set +e; OUT="$(OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent --brief /ws/.oe/report-703.md "report" 2>&1)"; RC=$?; set -e
ck  "(7) 親の統括が落ちていれば送らない" "0" "$(grep -c -- '-l' "$SENT" || true)"
ck  "(7) 失敗の終了コードはいままでどおり（0 でない）" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
ck  "(7) delivery_held を1つ残す" "$((H0 + 1))" "$(held_n)"
ck  "(7) from は子の lease・to は親の lease と generation・brief を持つ" "${C2}:1>${SUP}:2:/ws/.oe/report-703.md" \
    "$(jq -r 'select(.type=="delivery_held") | "\(.from.lease_id):\(.from.generation)>\(.to.lease_id):\(.to.generation):\(.brief)"' "$EVENTS" | tail -1)"
ck  "(7) held_reason は決まった値のどれか" "1" "$(jq -r 'select(.type=="delivery_held") | .held_reason' "$EVENTS" | tail -1 | grep -cE '^(closed|no_lease_record|no_heartbeat|ambiguous_heartbeat|not_self|no_binding|unknown)$')"
ckc "(7) 残したと言う" "$OUT" "delivery_held として残しました"
# (7) #654: 書けなかったのに「残しました」と言わない。置き場をファイルにして、作れない・追記できない状態にする。
: > "$_TMP_DIR/not-a-dir"
set +e; OUT="$(OE_EVENT_DIR="$_TMP_DIR/not-a-dir" OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e
ckc "(7) 記録を書けなければ、残せなかったと言う" "$OUT" "記録に残せませんでした"
ck  "(7) 記録を書けなければ、残したとは言わない" "0" "$(grep -c 'として残しました' <<< "$OUT" || true)"
ck  "(7) 記録を書けなくても、失敗の終了コードは変わらない" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
mkdir -p "$_TMP_DIR/ev-ro/oe-events.jsonl"   # 追記の先がディレクトリなので、置き場はあっても書けない
set +e; OUT="$(OE_EVENT_DIR="$_TMP_DIR/ev-ro" OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; set -e
ckc "(7) 追記だけが失敗しても、残せなかったと言う" "$OUT" "記録に残せませんでした"
reset_proc
# (7) #639: 宛先を引けなかった理由を3つに分けて残す（いままでは3つとも unresolved だった）
last_held() { jq -r 'select(.type=="delivery_held") | .held_reason' "$EVENTS" | tail -1; }
send_up() { : > "$SENT"; set +e; OUT="$(OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e; }
ASIDE="$_TMP_DIR/aside"; mkdir -p "$ASIDE"
mv "$OE_HEARTBEAT_DIR"/*.json "$ASIDE"/; send_up
ck  "(7) 拍動の候補が無ければ no_heartbeat" "no_heartbeat" "$(last_held)"
mv "$ASIDE"/*.json "$OE_HEARTBEAT_DIR"/
SG="$(jq -r '.current_generation' "$OE_LEASE_DIR/$SUP.json")"
for _p in %3 %4; do jq -cn --arg p "$_p" --argjson t "$NOW" --arg l "$SUP" --argjson g "$SG" '{ts:$t, context_pct:10, pane:$p, server_pid:"4242", lease_id:$l, generation:$g}' > "$OE_HEARTBEAT_DIR/sid-amb${_p#%}.json"; done
send_up
ck  "(7) いちばん新しい候補が同じ時刻で分かれたら ambiguous_heartbeat" "ambiguous_heartbeat" "$(last_held)"
rm -f "${OE_HEARTBEAT_DIR:?}/sid-amb3.json" "${OE_HEARTBEAT_DIR:?}/sid-amb4.json"
mv "$OE_LEASE_DIR/$SUP.json" "$ASIDE/"; send_up
ck  "(7) 親の lease の記録が無ければ no_lease_record" "no_lease_record" "$(last_held)"
mv "$ASIDE/$SUP.json" "$OE_LEASE_DIR/"
send_up
ck  "(7) 戻せば送れる" "0" "$RC"
H1="$(held_n)"
: > "$SENT"; set +e; OUT="$(OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e
ck  "(8) 送れたときは delivery_held を残さない" "$H1" "$(held_n)"
: > "$SENT"; set +e; OUT="$(PARENT_TMUX_PANE=%9 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent "report" 2>&1)"; RC=$?; set -e
ck  "(8) OE_LEASE_ID の無い子は残さない（親の lease が無い）" "$H1" "$(held_n)"
# (9) #486・#490: 宛先は引けたが、親の画面で問いが開いたまま・書きかけが残ったままなら、送らずに 7 で返して残す
RULE='────────────────────────────────────────'
printf '%s\n' "どちらにしますか?" "  ❯ 1. 案A" "    2. 案B" "  ↑/↓ to navigate · enter to select · esc to cancel" > "$_TMP_DIR/scr-dialog"
printf '%s\n' "$RULE" "❯ 書きかけ" "$RULE" "  ? for shortcuts" > "$_TMP_DIR/scr-draft"
for kind in dialog draft; do
  H2="$(held_n)"
  : > "$SENT"; set +e; OUT="$(FAKE_SCREEN="$_TMP_DIR/scr-$kind" OE_SEND_READY_TIMEOUT=0 OE_LEASE_ID="$C2" OE_GENERATION=1 TMUX_PANE=%2 "$BASH" "$BIN/oe-send" --to-parent --brief /ws/.oe/report-486.md 2>&1)"; RC=$?; set -e
  ck  "(9) ${kind}: exit 7" "7" "$RC"
  ck  "(9) ${kind}: 文字も Enter も送らない" "" "$(cat "$SENT")"
  ck  "(9) ${kind}: delivery_held を1つ残す" "$((H2 + 1))" "$(held_n)"
  ck  "(9) ${kind}: 理由・子の lease・親の lease と generation・brief" "screen_${kind}:${C2}:1>${SUP}:${SG}:/ws/.oe/report-486.md" \
      "$(jq -r 'select(.type=="delivery_held") | "\(.held_reason):\(.from.lease_id):\(.from.generation)>\(.to.lease_id):\(.to.generation):\(.brief)"' "$EVENTS" | tail -1)"
  ckc "(9) ${kind}: 送っていないと言う" "$OUT" "送っていません"
done
H2="$(held_n)"
: > "$SENT"; set +e; OUT="$(FAKE_SCREEN="$_TMP_DIR/scr-dialog" OE_SEND_READY_TIMEOUT=0 "$BASH" "$BIN/oe-send" "$C2" "追加の指示" 2>&1)"; RC=$?; set -e
ck  "(9) lease の agent が codex の宛先は、いままでどおり送る" "0" "$RC"
jq '.agent = "claude"' "$codex_record" > "$codex_record.next"; mv "$codex_record.next" "$codex_record"
: > "$SENT"; set +e; OUT="$(FAKE_SCREEN="$_TMP_DIR/scr-dialog" OE_SEND_READY_TIMEOUT=0 "$BASH" "$BIN/oe-send" "$C2" "追加の指示" 2>&1)"; RC=$?; set -e
ck  "(9) claude の宛先なら、親→子の送信も同じに止まる（exit 7）" "7" "$RC"
ck  "(9) --to-parent でなければ delivery_held は残さない" "$H2" "$(held_n)"
: > "$SENT"; set +e; OUT="$(FAKE_SCREEN="$_TMP_DIR/scr-dialog" OE_SEND_READY_TIMEOUT=0 "$BASH" "$BIN/oe-send" --no-enter "$C2" "追加の指示" 2>&1)"; RC=$?; set -e
ck  "(9) --no-enter は待たずに投入だけする" "0:1" "$RC:$(grep -c -- '-l' "$SENT" || true)"
# (10) #486: 相手の画面が空くのを待つあいだに宛先が替わったら、送らずに戻す（Codex の指摘・PR #852）。
# 1回目の画面は書きかけで待ちに入り、そのあと宛先の側を変えて、2回目からは入力欄の無い画面（シェル）か空の入力欄を見せる。
SCR="$_TMP_DIR/scr-now"; AFTER="$_TMP_DIR/after-capture"; NEXT="$_TMP_DIR/scr-next"
printf '%s\n' "user@host ~ $ " > "$_TMP_DIR/scr-shell"
printf '%s\n' "$RULE" "❯ " "$RULE" "  ? for shortcuts" > "$_TMP_DIR/scr-empty"
# wait_send <2回目からの画面> <宛先の側を変えるコマンド> <oe-send の引数...> — 送り手は統括（--to-parent のときは子）
wait_send() {
  local next="$1" change="$2"; shift 2
  cp "$_TMP_DIR/scr-draft" "$SCR"; cp "$_TMP_DIR/$next" "$NEXT"
  printf '%s\n' '[[ -e "'"$NEXT"'" ]] || return 0' 'mv "'"$NEXT"'" "'"$SCR"'"' "$change" > "$AFTER"
  local me="$SUP" gen="$SG" pane=%3
  [[ "$1" == "--to-parent" ]] && { me="$C2"; gen=1; pane=%2; }
  : > "$SENT"; set +e
  OUT="$(FAKE_SCREEN="$SCR" FAKE_AFTER_CAPTURE="$AFTER" OE_SEND_READY_INTERVAL=0.01 OE_SEND_READY_TIMEOUT=1 \
    OE_LEASE_ID="$me" OE_GENERATION="$gen" TMUX_PANE="$pane" "$BASH" "$BIN/oe-send" "$@" 2>&1)"; RC=$?; set -e
}
T="$FAKE_PROC_DIR/ps.table"
to_shell() { printf "awk -F '|' '\$1!=%s' '%s' > '%s.next'; mv '%s.next' '%s'; printf '%%s\\n' '950|Sat Nov  7 12:00:00 2026|%s|%s|950' >> '%s'" "$1" "$T" "$T" "$T" "$T" "$3" "$2" "$T"; }
wait_send scr-empty ':' "$C2" "追加の指示"
ck  "(10) 待ったあとも宛先が同じなら送る" "0:%2" "$RC:$(sent_to)"
wait_send scr-shell "$(to_shell 902 ttys002 zsh)" "$C2" "追加の指示"
ck  "(10) 待つあいだに claude が終わってシェルに戻ったら 5" "5" "$RC"
ck  "(10) 文字も Enter も送らない" "" "$(cat "$SENT")"
ckc "(10) 待つあいだに替わったと言う" "$OUT" "待つあいだに"
reset_proc
H3="$(held_n)"
wait_send scr-shell "$(to_shell 903 ttys003 zsh)" --to-parent --brief /ws/.oe/report-486.md
ck  "(10) --to-parent でも 5 で、送らない" "5:" "$RC:$(cat "$SENT")"
ck  "(10) 送れなかったことを not_self で残す" "$((H3 + 1)):not_self" "$(held_n):$(last_held)"
reset_proc
# 待つあいだに記録の側が替わった（ペインと画面は、どれも送れる形のまま）
cp "$OE_LEASE_DIR/$C2.json" "$_TMP_DIR/c2.json"; cp "$OE_LEASE_DIR/$SUP.json" "$_TMP_DIR/sup.json"
edit_lease() { printf "jq '%s' '%s' > '%s.next'; mv '%s.next' '%s'" "$2" "$1" "$1" "$1" "$1"; }
wait_send scr-empty "$(to_shell 902 ttys002 claude); $(edit_lease "$OE_LEASE_DIR/$C2.json" '.epoch += 1 | .generations[0].binding.pid = 950 | .generations[0].binding.started = "Sat Nov  7 12:00:00 2026"')" "$C2" "追加の指示"
ck  "(10) 同じペインで binding が別のプロセスに更新されていたら 5 で、送らない" "5:" "$RC:$(cat "$SENT")"
cp "$_TMP_DIR/c2.json" "$OE_LEASE_DIR/$C2.json"; reset_proc
G3=$((SG + 1)); cp "$OE_HEARTBEAT_DIR/sid-sup2.json" "$_TMP_DIR/away.json"
wait_send scr-empty "$(edit_lease "$OE_LEASE_DIR/$SUP.json" ".epoch += 1 | .current_generation = $G3 | .generations += [.generations[-1] | .generation = $G3 | .session_ids = [\"sid-sup3\"] | .binding.pid = 904 | .binding.started = \"$S4\"]"); sed 's/%3/%4/' '$OE_HEARTBEAT_DIR/sid-sup2.json' > '$OE_HEARTBEAT_DIR/sid-sup3.json'" --to-parent "報告"
ck  "(10) 待つあいだに統括が交代したら 5 で、前のペインにも後継のペインにも送らない" "5:" "$RC:$(cat "$SENT")"
ck  "(10) 送れなかったことを target_changed で残す" "target_changed" "$(last_held)"
ck  "(10) 残した宛先は交代のあとの generation" "${SUP}:${G3}" "$(jq -r 'select(.type=="delivery_held") | "\(.to.lease_id):\(.to.generation)"' "$EVENTS" | tail -1)"
wait_send scr-empty ':' --to-parent "報告"
ck  "(10) もう一度実行すれば後継のペインへ届く" "0:%4" "$RC:$(sent_to)"
cp "$_TMP_DIR/sup.json" "$OE_LEASE_DIR/$SUP.json"; rm -f "${OE_HEARTBEAT_DIR:?}/sid-sup3.json"
wait_send scr-empty "$(edit_lease "$OE_LEASE_DIR/$C2.json" '.epoch += 1 | .state = "closed"')" "$C2" "追加の指示"
ck  "(10) 待つあいだに lease が閉じたら 1 で、送らない" "1:" "$RC:$(cat "$SENT")"
cp "$_TMP_DIR/c2.json" "$OE_LEASE_DIR/$C2.json"
wait_send scr-shell "$(to_shell 902 ttys002 zsh)" %2 "追加の指示"
ck  "(10) 生のペイン番号は本人を確かめないので、いままでどおり送る" "0:%2" "$RC:$(sent_to)"
reset_proc

echo "=== (E) oe-jump ==="
: > "$SENT"; set +e; OUT="$(OE_LEASE_ID="$SUP" "$BASH" "$BIN/oe-jump" '#900' 2>&1)"; RC=$?; set -e
ck  "(1) lease のペインへ飛ぶ" "0" "$RC"
ckc "(1) select-pane は lease のペイン" "$(cat "$SENT")" "select-pane -t %2"
fake_proc_del 902; fake_proc_add 950 'Sat Nov  7 12:00:00 2026' claude ttys002 950
# lease_id で指すと、プロセスが替わったペインには飛ばない（ラベルで指すと、プロセスが終わった lease は
# 候補にならず、古い引き方に落ちる・(B)(4)）。
: > "$SENT"; set +e; OUT="$("$BASH" "$BIN/oe-jump" "$C2" 2>&1)"; RC=$?; set -e
ck  "(2) 本人を確かめられなければ 5" "5" "$RC"
ck  "(2) 飛ばない" "0" "$(grep -c 'select-pane' "$SENT" || true)"
reset_proc

echo "=== (F) oe-select ==="
SB="$_TMP_DIR/selbin"; mkdir -p "$SB"
cp "$BIN/oe-select" "$SB/oe-select"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" > "%s"\n' "$_TMP_DIR/select-args" > "$SB/oe-send"
chmod +x "$SB/oe-select" "$SB/oe-send"
ln -s "$PROJECT_DIR/lib" "$_TMP_DIR/lib"
printf '#!/usr/bin/env bash\ngrep -m1 -- "^%%2 "\n' > "$STUB/fzf"; chmod +x "$STUB/fzf"
bash "$SB/oe-select" "msg" >/dev/null 2>&1 || true
ck  "選んだペインに lease があれば lease_id で送る" "-- ${C2} msg" "$(cat "$_TMP_DIR/select-args" 2>/dev/null)"
printf '#!/usr/bin/env bash\ngrep -m1 -- "^%%4 "\n' > "$STUB/fzf"
fake_proc_del 904
bash "$SB/oe-select" "msg" >/dev/null 2>&1 || true
ck  "lease が無いペインはペイン番号で送る" "-- %4 msg" "$(cat "$_TMP_DIR/select-args" 2>/dev/null)"
reset_proc

echo "=== (G) 本物に届く経路が無い ==="
if [ -n "$REAL_HOME" ]; then
  ck "本物の lease の置き場は、このテストで書き換わっていない" "0" "$(find "$REAL_HOME/.claude/state/oe-lease" -newer "$START_MARK" 2>/dev/null | grep -c . || true)"
fi
ck "送った文は偽の tmux にだけ届いた（記録がある）" "1" "$([ -s "$SENT" ] || [ -s "$_TMP_DIR/select-args" ] && echo 1 || echo 0)"

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
