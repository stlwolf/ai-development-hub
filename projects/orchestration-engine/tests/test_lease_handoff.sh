#!/usr/bin/env bash
# shellcheck disable=SC2031  # lib() が lib を読む subshell は OE_LEASE_DIR などの export 済みの値を変えない
set -euo pipefail

# test_lease_handoff.sh — #577 PR-4（統括の lease）の検証
#
# 見るもの:
#   (A) take: 前任に lease が無ければ、lease を作らずに止まる（#710 の DJ-5）。前任が lease に退任を申告していれば
#       generation を進め、自分の session_id を登録し、前任の子の lease の親が空なら埋める。2回目は飛ばす
#   (B) take: 自分のプロセスが分からない・前任のペインのプロセスに lease が無い・前任が委譲の lease に
#       座っている、のどれでも lease も board も動かさない
#   (C) take: 前任の lease を進める。親がもう書いてある子は変えない
#   (D) M1: 統括のプロセスが終わって新しいプロセスが同じ lease に戻ったとき、書き換わるのは統括の lease の
#       記録だけで、子の lease の記録は1つも書き換わらない
#   (E) prepare: 機械の節に lease の記録の表示が出て、ペインの pid の行は出ない
#   (F) oe-register root: 統括の lease ができる前に起こした子の lease の親を埋める
#   (G) oe-vitals: 統括の lease で判定する（健全・プロセスが無い・lease が決まらないときは board で判定）
#   (J) #710: take は前任の有効な退任の申告と --handoff の文書が合うときだけ進める（期限の境目・先の時刻・
#       張り替えのあと・別の文書で止まる）。本物の prepare・start から take までを通す。修正の前に prepare した
#       文書で止まった take は、前任が prepare を打ち直すと進む。lease を進めたあとで止まった take の打ち直しは
#       申告を確かめずに席の宣言とイベントを書く
#
# ps・tmux・kill は偽物（tests/fixtures/fake-proc.sh）。state の置き場と HOME はすべて一時ディレクトリ。
# 外部の verb（oe-register・oe-selfcheck）は OE_HANDOFF_* のノブで偽物に差し替える。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# #726: launchctl は HOME に関係なく本物のユーザーの launchd を書き換えるので、この試験では偽物を渡す。
# 偽物は既定で何もせず終了コード1を返す（偽物を渡すファイルの一覧の正本は #726 の plan の DJ-3「試験の側のガード」）。
export OE_LAUNCHCTL="$PROJECT_DIR/tests/fixtures/fake-launchctl.sh"
BIN="$PROJECT_DIR/bin"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
REAL_HOME="${HOME:-}"
export HOME="$_TMP_DIR/home"; mkdir -p "$HOME"
START_MARK="$_TMP_DIR/.start-mark"; : > "$START_MARK"
# #605 の T-9: OE_TEST_VIA_ENTRY=1 のときだけ、verb を入口 bin/oe 越しの呼び出しに差し替える（既定では何も変えない）。
# shellcheck source=fixtures/via-entry.sh
. "$SCRIPT_DIR/fixtures/via-entry.sh"
OE_HANDOFF_VERB="$(via_entry_verb "$BIN/oe-handoff" "$_TMP_DIR")"
unset CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION PARENT_TMUX_PANE OE_VITALS_LEASE_ID OE_HANDOFF_FILE 2>/dev/null || true

export OE_LEASE_DIR="$_TMP_DIR/lease" OE_DELEGATE_STATE_DIR="$_TMP_DIR/registry" OE_HEARTBEAT_DIR="$_TMP_DIR/heartbeat"
export OE_EVENT_DIR="$_TMP_DIR/events" OE_TRANSCRIPT_DIR="$_TMP_DIR/transcripts" OE_PANE_ISSUE_DIR="$_TMP_DIR/pane-issue"
export OE_HS_SERVER_PID=4242 TMUX="/tmp/fake-tmux,4242,0" OE_LEASE_LOCK_RETRY=3
mkdir -p "$OE_DELEGATE_STATE_DIR" "$OE_HEARTBEAT_DIR" "$OE_EVENT_DIR" "$OE_TRANSCRIPT_DIR" "$OE_PANE_ISSUE_DIR"
WS="$_TMP_DIR/ws"; mkdir -p "$WS/.oe"
git -C "$WS" init -q 2>/dev/null || true
git -C "$WS" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null || true
EVENTS="$OE_EVENT_DIR/oe-events.jsonl"

# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
S910='Sat Nov  7 09:00:00 2026'; S911='Sat Nov  7 10:00:00 2026'; S912='Sat Nov  7 09:30:00 2026'; S913='Sat Nov  7 11:00:00 2026'
reset_proc() {
  : > "$FAKE_PROC_DIR/ps.table"; : > "$FAKE_PROC_DIR/panes"
  fake_proc_add 910 "$S910" claude ttys010 910
  fake_proc_add 911 "$S911" claude ttys011 911
  fake_proc_add 912 "$S912" claude ttys012 912
  fake_pane_add %10 /dev/ttys010; fake_pane_add %11 /dev/ttys011; fake_pane_add %12 /dev/ttys012
}
reset_proc

# oe-handoff take の外部の verb と、PATH の tmux（oe-vitals の liveness と oe-register の生存確かめ）
STUB="$_TMP_DIR/stub"; mkdir -p "$STUB"
printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB/register"
printf '#!/usr/bin/env bash\nprintf %s\\\\n %s\nexit 1\n' "'%s'" "'[{\"check\":\"watchdog-freshness\",\"verdict\":\"ok\",\"detail\":\"x\"}]'" > "$STUB/selfcheck"
cat > "$STUB/tmux" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  list-panes)
    if [[ "$*" == *'#{pane_tty}'* ]]; then printf '%%10 /dev/ttys010\n%%11 /dev/ttys011\n%%12 /dev/ttys012\n'
    elif [[ "$*" == *'#{pid}'* ]]; then printf '%%10 4242\n%%11 4242\n%%12 4242\n'
    else printf '%%10\n%%11\n%%12\n'; fi
    exit 0 ;;
  display-message) printf '4242\n'; exit 0 ;;
esac
exit 0
EOF
# #717: PATH から呼ばれるほかの外の道具も、初めから偽物にする。oe-vitals は PATH の wez で owner に知らせる（(G) は
# 知らせる場面を通る）。prepare と take は open PR を PATH の gh で、常駐の見張りを PATH の launchctl list で読む
# （lib/handoff-state.sh。この launchctl は OE_LAUNCHCTL を通らない）。wez は呼ばれた引数を記録するだけで、(H) は
# この記録で回数を数える。gh は open PR を返さず、launchctl は失敗する。
WEZ_LOG="$_TMP_DIR/wez.log"; : > "$WEZ_LOG"
printf '#!/usr/bin/env bash\necho "wez $*" >> "%s"\nexit 0\n' "$WEZ_LOG" > "$STUB/wez"
printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB/gh"
printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB/launchctl"
chmod +x "$STUB/register" "$STUB/selfcheck" "$STUB/tmux" "$STUB/wez" "$STUB/gh" "$STUB/launchctl"
export PATH="$STUB:$PATH" OE_HANDOFF_REGISTER="$STUB/register" OE_HANDOFF_SELFCHECK="$STUB/selfcheck" OE_HANDOFF_TMUX="$STUB/tmux"

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
nck() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }

BOARD="$WS/.oe/START-HERE-board.md"; HANDOFF="$WS/.oe/handoff.md"
mk_board() {
  # shellcheck disable=SC2016  # backtick は board の Markdown 記法
  printf '# START HERE\n\n鮮度: 2026-11-01 / 現統括: pane `%%10`（統括**14代目**・2026-11-01 着任）/ succession: **完了**\n' > "$BOARD"
}
mk_handoff() { printf '%s\n' '<!-- oe-handoff:machine:begin -->' '## 観測できる状態' '<!-- oe-handoff:machine:end -->' '人の節' > "$HANDOFF"; }
reg_child() { # <pane> <parent_pane>
  local key; key="$(printf '%s' "4242_$1" | tr -c 'A-Za-z0-9' '_')"
  jq -cn --arg p "$1" --arg par "$2" --arg ws "$WS" '{pane:$p, label:"#900", workspace:$ws, parent_pane:$par, role:"child"}' > "$OE_DELEGATE_STATE_DIR/${key}.json"
}
lib() { ( set +e
  # shellcheck source=../lib/lease.sh
  . "$PROJECT_DIR/lib/lease.sh"; "$@" ); }
child_lease() { # 子（%12・pid 912）の委譲の lease を親なしで作る
  local id; id="$(lib oe_lease_create delegation "#900" "$WS" "" 1)"; lib oe_lease_bind "$id" 0 912 "$S912" claude; printf '%s' "$id"; }
take() { CLAUDE_PID="${1:-911}" CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 bash "$OE_HANDOFF_VERB" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1; }
n_leases() { find "$OE_LEASE_DIR" -name '*.json' 2>/dev/null | grep -c . || true; }
sup_of() { for f in "$OE_LEASE_DIR"/*.json; do jq -r 'select(.kind=="supervisor") | .lease_id' "$f"; done | head -1; }

echo "=== (A) take: 前任に lease が無ければ止まり、前任が退任を申告していれば進める ==="
mk_board; mk_handoff; reg_child %12 %10
CHILD="$(child_lease)"
before="$(cat "$BOARD")"
# #710 の DJ-5: 前任の lease が無ければ、take は lease を作らずに止まる（作ると、退任の申告を確かめる相手の記録を take が作ることになる）
set +e; out="$(take)"; rc=$?; set -e
ck  "#710: 前任に lease が無ければ 1 で止まる" "1" "$rc"
ckc "#710: lease が無いと言う" "$out" "のプロセス（pid 910）を binding に持つ統括の lease がありません"
ckc "#710: 次の手を言う" "$out" "前任のセッションで oe register root を打ち"
ck  "#710: lease を作らない（子の lease だけ）" "1" "$(n_leases)"
ck  "#710: board を変えない" "$before" "$(cat "$BOARD")"
# 前任が席に着くときに作った lease（generation 14）に、前任が退任を申告してから take する
SUP="$(lib oe_lease_create supervisor cockpit "$WS" "" 14)"; lib oe_lease_bind "$SUP" 0 910 "$S910" claude
HAB="$(cd -P "$WS/.oe" && pwd)/handoff.md"
ck  "#710: 前任の退任の申告を書けた" "0" "$(lib oe_lease_declare_retire "$SUP" 910 "$S910" "$HAB" >/dev/null 2>&1; echo $?)"
out="$(take)"; rc=$?
ck  "0 で終わる" "0" "$rc"
ckc "#710: 退任の申告を確かめたと言う" "$out" "前任（lease ${SUP} の generation 14）の退任の申告を確かめた"
ck  "番号は前任の lease の次（前任 14・後継 15）" "15" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$SUP.json")"
ck  "前の generation は退任" "retired" "$(jq -r '.generations[] | select(.generation==14) | .state' "$OE_LEASE_DIR/$SUP.json")"
ck  "前の generation の binding は前任" "910" "$(jq -r '.generations[] | select(.generation==14) | .binding.pid' "$OE_LEASE_DIR/$SUP.json")"
ck  "いまの generation の binding は自分" "911" "$(jq -r '.generations[] | select(.generation==15) | .binding.pid' "$OE_LEASE_DIR/$SUP.json")"
ck  "自分の session_id を登録した" "sid-succ" "$(jq -r '.generations[] | select(.generation==15) | .session_ids[0]' "$OE_LEASE_DIR/$SUP.json")"
ck  "子の lease の親を埋めた" "$SUP" "$(jq -r '.parent_lease_id' "$OE_LEASE_DIR/$CHILD.json")"
ckc "埋めたと言う" "$out" "子 %12 ${CHILD} の lease の親を ${SUP} にした"
ckc "lease の書き込みが board より先" "$(printf '%s' "$out" | grep -nE 'generation を 15 に進めた|board の宣言を自分' | head -1)" "generation を 15 に進めた"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
ck  "board も張り替わった" "1" "$(grep -c '現統括: pane `%11`' "$BOARD")"
nck "#710: lease を作った記録（lease_bound の adopt）を残さない" "$(jq -r --arg l "$SUP" 'select(.type=="lease_bound" and .lease_id==$l) | .bind_reason' "$EVENTS" 2>/dev/null)" "adopt"
n1="$(n_leases)"; e1="$(jq -r '.epoch' "$OE_LEASE_DIR/$SUP.json")"
# lease を進めたあと board を書く前に止まった形（board はまだ前任）。もう一度走らせると lease は飛ばして board を直す。
mk_board
out2="$(take)"
ckc "2回目は lease を飛ばす" "$out2" "のいまの generation は既に自分で、前の generation は前任（%10）である（進めていない）"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
ck  "2回目で board を直す" "1" "$(grep -c '現統括: pane `%11`' "$BOARD")"
ck  "2回目で lease は増えない" "$n1" "$(n_leases)"
ck  "2回目で epoch は動かない" "$e1" "$(jq -r '.epoch' "$OE_LEASE_DIR/$SUP.json")"
for f in "$OE_LEASE_DIR"/*.json; do ck "記録が検査を通る（$(basename "$f" .json | cut -c1-8)）" "0" "$(bash "$PROJECT_DIR/scripts/validate-lease.sh" "$f" >/dev/null 2>&1; echo $?)"; done

echo "=== (B) take: 前提を満たさないときは lease も board も動かさない ==="
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"; mk_board; before="$(cat "$BOARD")"
set +e; out="$(CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 bash "$OE_HANDOFF_VERB" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc=$?; set -e
ck  "(1) CLAUDE_PID が無ければ 1" "1" "$rc"
ckc "(1) 理由を言う" "$out" "CLAUDE_PID がありません"
ck  "(1) lease を作らない" "0" "$(n_leases)"
ck  "(1) board を変えない" "$before" "$(cat "$BOARD")"
fake_proc_del 910; fake_proc_add 910 "$S910" -bash ttys010 910
set +e; out="$(take)"; rc=$?; set -e
# #710 の DJ-5: lease を作る経路が無いので、プロセスが claude かを見る前に、lease が無いことで止まる
ck  "(2) 前任のペインのプロセスに lease が無ければ 1" "1" "$rc"
ckc "(2) 理由を言う" "$out" "を binding に持つ統括の lease がありません"
ck  "(2) lease を作らない" "0" "$(n_leases)"
ck  "(2) board を変えない" "$before" "$(cat "$BOARD")"
reset_proc
D="$(lib oe_lease_create delegation "#5" "$WS" "" 1)"; lib oe_lease_bind "$D" 0 910 "$S910" claude
set +e; out="$(take)"; rc=$?; set -e
ck  "(3) 前任が委譲の lease に座っていれば 1" "1" "$rc"
ckc "(3) 理由を言う" "$out" "統括でなく delegation の lease"
ck  "(3) 委譲の lease を進めない" "1" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$D.json")"
ck  "(3) board を変えない" "$before" "$(cat "$BOARD")"

echo "=== (C) take: 前任の lease を進める・親がある子は変えない ==="
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"; mk_board
P="$(lib oe_lease_create supervisor cockpit "$WS" "" 1)"; lib oe_lease_bind "$P" 0 910 "$S910" claude
ck  "#710: 前任の退任の申告を書けた" "0" "$(lib oe_lease_declare_retire "$P" 910 "$S910" "$HAB" >/dev/null 2>&1; echo $?)"
OTHER="$(lib oe_lease_create supervisor other "$WS" "" 1)"
CHILD="$(child_lease)"; lib oe_lease_set_parent "$CHILD" "$(lib oe_lease_epoch "$CHILD")" "$OTHER"
out="$(take)"
ck  "lease を作らない" "3" "$(n_leases)"
ck  "前任の lease を進めた" "2" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$P.json")"
ck  "親がある子は変えない" "$OTHER" "$(jq -r '.parent_lease_id' "$OE_LEASE_DIR/$CHILD.json")"
ckc "#710: 退任の申告を確かめたと言う" "$out" "の退任の申告を確かめた"

echo "=== (C2) take: 引き継ぐ相手を取り違えない（実装SO の指摘） ==="
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"; mk_board; before="$(cat "$BOARD")"
# (1) 前任は別の後継（pid 920）に既に退任させられている。lease を作り直さない
P="$(lib oe_lease_create supervisor cockpit "$WS" "" 14)"; lib oe_lease_bind "$P" 0 910 "$S910" claude
lib oe_lease_declare_retire "$P" 910 "$S910" "$WS/.oe/handoff.md"   # #710: planned は前任の有効な退任の申告を求める
lib oe_lease_advance "$P" "$(lib oe_lease_epoch "$P")" planned 920 'Sat Nov  7 10:30:00 2026' claude "$WS/.oe/handoff.md" >/dev/null
set +e; out="$(take)"; rc=$?; set -e
ck  "(1) 1 で終わる" "1" "$rc"
ckc "(1) 既に退任していると言う" "$out" "既に退任しています"
ck  "(1) lease を作らない" "1" "$(n_leases)"
ck  "(1) board を変えない" "$before" "$(cat "$BOARD")"
# (2) 後継が take の前に自分の lease を作っていた（前の generation が無い）
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"
OWN="$(lib oe_lease_create supervisor cockpit "$WS" "" 1)"; lib oe_lease_bind "$OWN" 0 911 "$S911" claude
set +e; out="$(take)"; rc=$?; set -e
ck  "(2) 1 で終わる" "1" "$rc"
ckc "(2) 引き継いだ lease でないと言う" "$out" "前任から引き継いだ lease ではありません"
ck  "(2) board を変えない" "$before" "$(cat "$BOARD")"
# (3) 前任の lease が別の workspace のもの（ペイン番号の使い回し）
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR" "$_TMP_DIR/other-ws"
P="$(lib oe_lease_create supervisor cockpit "$_TMP_DIR/other-ws" "" 3)"; lib oe_lease_bind "$P" 0 910 "$S910" claude
set +e; out="$(take)"; rc=$?; set -e
ck  "(3) 1 で終わる" "1" "$rc"
ckc "(3) workspace が違うと言う" "$out" "workspace（"
ck  "(3) 別の workspace の lease を進めない" "3" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$P.json")"
ck  "(3) board を変えない" "$before" "$(cat "$BOARD")"
# (3b) 前任の lease の workspace は WS だが、-w に symlink の直後の .. を渡すと、実のディレクトリは別のもの（実装SO の3回目）
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR" "$_TMP_DIR/other-ws/sub"; ln -s "$_TMP_DIR/other-ws/sub" "$WS/link3b"
P="$(lib oe_lease_create supervisor cockpit "$WS" "" 3)"; lib oe_lease_bind "$P" 0 910 "$S910" claude
set +e; out="$(CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 bash "$OE_HANDOFF_VERB" take -w "$WS/link3b/.." --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc=$?; set -e
rm -f "$WS/link3b"
ck  "(3b) 1 で終わる" "1" "$rc"
ckc "(3b) workspace が違うと言う（実のディレクトリで比べる）" "$out" "この交代の workspace（${WS}/link3b/..）と違います"
ck  "(3b) lease を進めない" "3" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$P.json")"
ck  "(3b) board を変えない" "$before" "$(cat "$BOARD")"

echo "=== (D) M1: 統括のプロセスが新しいプロセスで戻っても、子の lease の記録は書き換わらない ==="
# 統括の lease に記録に無い session_id で戻るのは owner の確かめが要る（--owner-confirmed・PR-1 の決まり）。
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"
SUP="$(lib oe_lease_create supervisor cockpit "$WS" "" 1)"; lib oe_lease_bind "$SUP" 0 911 "$S911" claude
C1="$(lib oe_lease_create delegation "#1" "$WS" "$SUP" 1)"; lib oe_lease_bind "$C1" 0 912 "$S912" claude
C2="$(lib oe_lease_create delegation "#2" "$WS" "$SUP" 1)"
snap() { for f in "$OE_LEASE_DIR"/*.json; do printf '%s %s\n' "$(basename "$f")" "$(shasum "$f" | cut -d' ' -f1)"; done; }
before="$(snap)"
fake_proc_del 911; fake_proc_add 913 "$S913" claude ttys011 913
out="$(CLAUDE_PID=913 CLAUDE_CODE_SESSION_ID=sid-resumed TMUX_PANE=%11 bash "$BIN/oe-lease" bind "$SUP" -w "$WS" --owner-confirmed 2>&1)" || true
after="$(snap)"
changed="$( (diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") || true) | { grep '^>' || true; } | cut -d' ' -f2 | sed 's/\.json$//' | tr '\n' ' ')"
ck  "書き換わったのは統括の lease だけ" "$SUP " "$changed"
ck  "binding は新しいプロセス" "913" "$(jq -r '.generations[0].binding.pid' "$OE_LEASE_DIR/$SUP.json")"
ck  "generation は進まない（resume は交代ではない）" "1" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$SUP.json")"
ck  "子の親はそのまま" "$SUP" "$(jq -r '.parent_lease_id' "$OE_LEASE_DIR/$C1.json")"
ck  "binding の無い子もそのまま" "$SUP" "$(jq -r '.parent_lease_id' "$OE_LEASE_DIR/$C2.json")"
reset_proc

echo "=== (E) prepare: 機械の節に lease の記録の表示が出る ==="
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"
P="$(lib oe_lease_create supervisor cockpit "$WS" "" 7)"; lib oe_lease_bind "$P" 0 910 "$S910" claude
rm -f "$HANDOFF"
# #710: prepare は自分のプロセス（CLAUDE_PID）を binding に持つ統括の lease に退任の申告を書く。CLAUDE_PID が無ければ止まる
set +e; oute="$(TMUX_PANE=%10 bash "$OE_HANDOFF_VERB" prepare -w "$WS" --out "$HANDOFF" 2>&1)"; rce=$?; set -e
ck  "#710: CLAUDE_PID が無ければ 1 で止まる" "1" "$rce"
ckc "#710: 理由を言う" "$oute" "CLAUDE_PID が無い"
ck  "#710: 文書を作らない" "no" "$([ -f "$HANDOFF" ] && echo yes || echo no)"
set +e; CLAUDE_PID=910 TMUX_PANE=%10 bash "$OE_HANDOFF_VERB" prepare -w "$WS" --out "$HANDOFF" >/dev/null 2>&1; rce=$?; set -e
ck  "#710: CLAUDE_PID を渡せば 0 で終わる" "0" "$rce"
m="$(sed -n '/oe-handoff:machine:begin/,/oe-handoff:machine:end/p' "$HANDOFF")"
ckc "lease_id と generation を出す" "$m" "- 前任の lease: \`${P}\`（generation \`7\`）"
ckc "binding を出す" "$m" "- 前任の binding: pid \`910\`"
ckc "表示だと書く" "$m" "この節は表示である"
nck "ペインの pid の行は出さない" "$m" "前任のペインの pid"
ck  "#710: 退任の申告を書く" "valid" "$(lib oe_lease_declaration_state "$(cat "$OE_LEASE_DIR/$P.json")" "$(cd -P "$(dirname "$HANDOFF")" && pwd)/$(basename "$HANDOFF")")"
fake_proc_del 910
rm -f "$HANDOFF"
set +e; oute="$(CLAUDE_PID=910 TMUX_PANE=%10 bash "$OE_HANDOFF_VERB" prepare -w "$WS" --out "$HANDOFF" 2>&1)"; rce=$?; set -e
ck  "#710: 自分のプロセスを確かめられなければ 1 で止まる" "1" "$rce"
ckc "#710: 理由を言う（開始時刻を読めない）" "$oute" "開始時刻を読めません"
ck  "#710: 文書を作らない" "no" "$([ -f "$HANDOFF" ] && echo yes || echo no)"
reset_proc

echo "=== (F) oe-register root: 統括の lease ができる前に起こした子の lease の親を埋める ==="
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"; rm -f "$OE_DELEGATE_STATE_DIR"/*.json
reg_child %12 %11
CHILD="$(child_lease)"
out="$(CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-root TMUX_PANE=%11 bash "$BIN/oe-register" root --label cockpit -w "$WS" 2>&1)" || true
SUP="$(sup_of)"
ck  "統括の lease を作った" "26" "${#SUP}"
ck  "子の lease の親を埋めた" "$SUP" "$(jq -r '.parent_lease_id' "$OE_LEASE_DIR/$CHILD.json")"
ckc "埋めたと言う" "$out" "の lease の親を ${SUP} にしました"
out="$(CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-root TMUX_PANE=%11 bash "$BIN/oe-register" root --label cockpit -w "$WS" 2>&1)" || true
ck  "もう一度打っても lease は増えない" "2" "$(n_leases)"

echo "=== (G) oe-vitals: 統括の lease で判定する ==="
NOW=2000000000
beat() { jq -cn --arg p "$2" --argjson t "$3" --argjson c "$4" '{ts:$t, context_pct:$c, pane:$p, server_pid:"4242"}' > "$OE_HEARTBEAT_DIR/$1.json"; }
rm -rf "$OE_LEASE_DIR" "$OE_HEARTBEAT_DIR"; mkdir -p "$OE_LEASE_DIR" "$OE_HEARTBEAT_DIR"
SUP="$(lib oe_lease_create supervisor cockpit "$WS" "" 1)"; lib oe_lease_claim "$SUP" 0 911 "$S911" claude sid-v
beat sid-v %11 $((NOW - 60)) 40
beat sid-old %10 $((NOW - 30)) 99
mk_board   # board はまだ前任（%10）を指している。lease が正本なので、こちらは見ない
vit() { OE_BOARD_FILE="$BOARD" OE_VITALS_NOW_EPOCH="$NOW" bash "$BIN/oe-vitals" 2>&1; }
out="$(vit)"
ckc "健全と判定する" "$out" "現統括 %11は健全"
ckc "lease の拍動を使う（ctx 40）" "$out" "ctx=40%"
nck "board のペインの拍動は使わない" "$out" "ctx=99%"
beat sid-v %11 $((NOW - 60)) 95
ckc "context の閾値を超えれば出す" "$(vit)" "context 肥大接近"
fake_proc_del 911
out="$(vit)"
ckc "binding のプロセスが無ければ death" "$out" "binding のプロセスが無い"
ckc "lease を名指す" "$out" "lease ${SUP} generation 1"
rm -f "$OE_HEARTBEAT_DIR/sid-v.json"
ckc "拍動が無くてもプロセスが無ければ death" "$(vit)" "death"
rm -f "$OE_HEARTBEAT_DIR"/*.json
ckc "拍動が1件も無くてもプロセスが無ければ death（実装SO の指摘）" "$(vit)" "binding のプロセスが無い"
reset_proc; beat sid-v %11 $((NOW - 60)) 40; beat sid-old %10 $((NOW - 30)) 99
S2="$(lib oe_lease_create supervisor cockpit2 "$WS" "" 1)"; lib oe_lease_bind "$S2" 0 912 "$S912" claude
out="$(vit)"
ckc "lease が2つでも、生きているのが2つなら決めずに board で判定する" "$out" "1つに決まらない"
ckc "board のペイン（%10）の拍動で判定する" "$out" "sid-old"
out="$(OE_VITALS_LEASE_ID="$SUP" vit)"
ckc "OE_VITALS_LEASE_ID で指せる" "$out" "現統括 %11は健全"

# #671 の「統括ごとの board から自分の統括の lease を選ぶ」場面は tests/test_oe_vitals.sh の [26] が見る

echo "=== (H) oe-vitals: death の重複抑止のキーは lease と binding の組（#355 T-10）==="
: > "$WEZ_LOG"   # 偽の wez はファイルの初めに置いてある。(G) までの知らせは数えない
wez_n() { awk 'END{print NR}' "$WEZ_LOG"; }
rm -rf "$OE_LEASE_DIR" "$OE_HEARTBEAT_DIR" "$OE_EVENT_DIR/oe-vitals"; mkdir -p "$OE_LEASE_DIR" "$OE_HEARTBEAT_DIR"
reset_proc
SUPH="$(lib oe_lease_create supervisor cockpit "$WS" "" 1)"; lib oe_lease_claim "$SUPH" 0 911 "$S911" claude sid-h
beat sid-h %11 $((NOW - 60)) 40
fake_proc_del 911
vit >/dev/null
ck  "落ちたら1回知らせる" "1" "$(wez_n)"
ckc "キーは lease・generation・binding" "$(cat "$OE_EVENT_DIR/oe-vitals/seen")" "death|${SUPH}|1|911|Sat Nov 7 10:00:00 2026"
rm -f "$OE_HEARTBEAT_DIR/sid-h.json"
vit >/dev/null
ck  "heartbeat が無くなっても、同じ binding の death は2回目を知らせない" "1" "$(wez_n)"
# 復帰: 同じ会話を resume した 913 が binding を張り替え、そのあとまた落ちた
fake_proc_add 913 "$S913" claude ttys011 913
lib oe_lease_claim "$SUPH" "$(lib oe_lease_epoch "$SUPH")" 913 "$S913" claude sid-h
beat sid-h %11 $((NOW - 60)) 40
fake_proc_del 913
vit >/dev/null
ck  "復帰のあとにまた落ちたら、同じ会話でも知らせる" "2" "$(wez_n)"
rm -rf "$OE_EVENT_DIR/oe-vitals"
out="$(OE_VITALS_NOTIFY=0 vit)"
ck  "OE_VITALS_NOTIFY=0 なら知らせない" "2" "$(wez_n)"
ckc "OE_VITALS_NOTIFY=0 でも判定の行は出す" "$out" "death"

echo "=== (I) #671: 名前のある統括の交代（引き継ぎ文書の既定・席の宣言と lease の対応・label・セッション名） ==="
rm -rf "$OE_LEASE_DIR" "$OE_DELEGATE_STATE_DIR" "$HOME/.claude/state/session-title"; mkdir -p "$OE_LEASE_DIR" "$OE_DELEGATE_STATE_DIR"
reset_proc
BDIR="$WS/.oe/supervisors/beta"; mkdir -p "$BDIR"
BOARD_B="$BDIR/START-HERE.md"; HANDOFF_B="$BDIR/handoff.md"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
printf '# START HERE\n\n鮮度: 2026-11-01 / 現統括: pane `%%10`（統括3代目・2026-11-01 着任）\n' > "$BOARD_B"
printf '%s\n' '<!-- oe-handoff:machine:begin -->' '## 観測できる状態' '<!-- oe-handoff:machine:end -->' '人の節（beta）' > "$HANDOFF_B"
rm -f "$HANDOFF"   # 名前の無い統括の引き継ぎ文書は置かない（既定がそちらを指せば take は止まる）
SUPB="$(lib oe_lease_create supervisor cockpit "$WS" "" 3 "" beta)"; lib oe_lease_bind "$SUPB" 0 910 "$S910" claude
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 0\n' "$_TMP_DIR/register.log" > "$STUB/register-log"; chmod +x "$STUB/register-log"
# 名前の無い統括の席の宣言を渡すと、名前のある前任の lease を進めない（DJ-16）
mk_board; e_before="$(jq -r '.epoch' "$OE_LEASE_DIR/$SUPB.json")"
set +e; outm="$(CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 bash "$OE_HANDOFF_VERB" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF_B" 2>&1)"; rcm=$?; set -e
ck  "別の統括の席の宣言では 1 で止まる" "1" "$rcm"
ckc "合わないと言う" "$outm" "の統括のものではない"
ck  "前任の lease を進めない" "$e_before" "$(jq -r '.epoch' "$OE_LEASE_DIR/$SUPB.json")"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
ck  "名前の無い統括の席の宣言を書き換えない" "1" "$(grep -c '現統括: pane `%10`' "$BOARD")"
# #710 の DJ-9: take は既定を使わないので、--handoff が無ければ（OE_HANDOFF_FILE があっても）何も書かずに止まる
e_before="$(jq -r '.epoch' "$OE_LEASE_DIR/$SUPB.json")"
set +e; outh="$(CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 OE_HANDOFF_FILE="$HANDOFF_B" bash "$OE_HANDOFF_VERB" take -w "$WS" --board "$BOARD_B" 2>&1)"; rch=$?; set -e
ck  "#710: --handoff が無ければ 2 で止まる（OE_HANDOFF_FILE は読まない）" "2" "$rch"
ckc "#710: --handoff で渡すと言う" "$outh" "--handoff で渡す"
ck  "#710: 前任の lease を進めない" "$e_before" "$(jq -r '.epoch' "$OE_LEASE_DIR/$SUPB.json")"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
ck  "#710: 名前のある統括の席の宣言を書き換えない" "1" "$(grep -c '現統括: pane `%10`' "$BOARD_B")"
# 前任（beta）が自分の名前のフォルダの引き継ぎ文書で退任を申告し、後継はそのパスを --handoff で渡す
HAB_B="$(cd -P "$BDIR" && pwd)/handoff.md"
ck  "#710: beta の退任の申告を書けた" "0" "$(lib oe_lease_declare_retire "$SUPB" 910 "$S910" "$HAB_B" >/dev/null 2>&1; echo $?)"
set +e; outb="$(CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 OE_HANDOFF_REGISTER="$STUB/register-log" bash "$OE_HANDOFF_VERB" take -w "$WS" --board "$BOARD_B" --handoff "$HANDOFF_B" 2>&1)"; rcb=$?; set -e
ck  "名前のある統括の交代は 0 で終わる" "0" "$rcb"
ckc "自分を root として登記したと言う（label に名前）" "$outb" "自分を root として登記した（label cockpit beta）"
ck  "lease を進めた（3 → 4）" "4" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$SUPB.json")"
ck  "lease の名前は残る（後継は打ち直さない）" "beta" "$(jq -r '.supervisor_name' "$OE_LEASE_DIR/$SUPB.json")"
ck  "セッション名は cockpit <リポジトリ名> <名前> gen<N>" "cockpit ws beta gen4" "$(jq -r '.name' "$HOME/.claude/state/session-title/sid_succ.json" 2>/dev/null)"
ckc "自己登記に名前を渡す" "$(cat "$_TMP_DIR/register.log" 2>/dev/null)" "root --label cockpit --name beta --force"
ck  "交代のイベントの label は cockpit <名前>" "cockpit beta" "$(jq -r 'select(.type=="supervisor_succession") | .to.label // ""' "$EVENTS" | tail -1)"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
ck  "名前のある統括の席の宣言を張り替えた" "1" "$(grep -c '現統括: pane `%11`' "$BOARD_B")"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
ck  "名前の無い統括の席の宣言は触らない" "1" "$(grep -c '現統括: pane `%10`' "$BOARD")"
# 次の交代の前任になった後継が、--out を省いて prepare を打つと、自分の lease の名前のフォルダに書く
rm -f "$HANDOFF"
# #710: 後継（911）は lease のいまの binding なので、CLAUDE_PID を渡せば prepare が通る。成功と文書の書き換えを明示して見る
set +e; CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 bash "$OE_HANDOFF_VERB" prepare -w "$WS" >/dev/null 2>&1; rcp=$?; set -e
ck  "#710: 次の交代の prepare は 0 で終わる" "0" "$rcp"
ckc "#710: 機械の節を書き換えた（生成時刻が入る）" "$(cat "$HANDOFF_B")" "- 生成時刻: "
ckc "#710: 人の節は残る" "$(cat "$HANDOFF_B")" "人の節（beta）"
ckc "prepare の既定は名前のフォルダの引き継ぎ文書" "$(sed -n '/oe-handoff:machine:begin/,/oe-handoff:machine:end/p' "$HANDOFF_B")" "前任の lease: \`${SUPB}\`"
ck  "prepare は名前の無い統括の引き継ぎ文書を作らない" "no" "$([ -f "$HANDOFF" ] && echo yes || echo no)"
outs="$(CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 bash "$OE_HANDOFF_VERB" start -w "$WS" --dry-run 2>&1)" || true
# #710 の DJ-9: start は正規化した絶対パスを送る（後継の take はこのパスを --handoff で渡す）
ckc "start の既定も名前のフォルダの引き継ぎ文書（正規化した絶対パス）" "$outs" "${HAB_B} を読んで進めて。"
# 名前のある統括がいるワークスペースで、引き継ぐ lease を確かめられなければ止まる（#710: --handoff を渡しても lease は作らない）
rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
printf '# START HERE\n\n鮮度: 2026-11-01 / 現統括: pane `%%10`（統括3代目・2026-11-01 着任）\n' > "$BOARD_B"
mk_handoff
set +e; outn="$(CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 bash "$OE_HANDOFF_VERB" take -w "$WS" --board "$BOARD_B" --handoff "$HANDOFF_B" 2>&1)"; rcn=$?; set -e
ck  "lease を確かめられなければ 1 で止まる" "1" "$rcn"
ckc "lease が無いと言う" "$outn" "を binding に持つ統括の lease がありません"
ck  "lease を作らない" "0" "$(n_leases)"
rm -rf "$WS/.oe/supervisors"

echo "=== (J) #710: take は前任の有効な退任の申告と --handoff の文書が合うときだけ進める ==="
reset_proc
same() { if cmp -s "$1" "$2"; then echo same; else echo changed; fi; }
jfresh() { # 前任（%10・pid 910）の lease を generation 14 で作り直し、席の宣言と引き継ぎ文書を置く
  rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"; : > "$EVENTS"; mk_board; mk_handoff
  P="$(lib oe_lease_create supervisor cockpit "$WS" "" 14)"; lib oe_lease_bind "$P" 0 910 "$S910" claude; }
jsnap() { cp "$OE_LEASE_DIR/$P.json" "$_TMP_DIR/j.lease"; cp "$BOARD" "$_TMP_DIR/j.board"; }
junchanged() {
  ck "$1: lease の記録は1バイトも変わらない" "same" "$(same "$_TMP_DIR/j.lease" "$OE_LEASE_DIR/$P.json")"
  ck "$1: 席の宣言は1バイトも変わらない" "same" "$(same "$_TMP_DIR/j.board" "$BOARD")"; }
jtake() { # [<env の割り当て>...] — 後継（%11・pid 911）の take。--handoff は JDOC（既定は HANDOFF）
  env "$@" CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-succ TMUX_PANE=%11 bash "$OE_HANDOFF_VERB" take -w "$WS" --board "$BOARD" --handoff "${JDOC:-$HANDOFF}" 2>&1; }
T0="$(date +%s)"
# 改行のあるパスは使わない（正規化で末尾の改行が落ちて別のファイルと同じパスになるため・実装SO の指摘）
jfresh; lib oe_lease_declare_retire "$P" 910 "$S910" "$HAB"; jsnap
set +e; out="$(JDOC="$HANDOFF"$'\n' jtake)"; rc=$?; set -e
ck  "改行のあるパスは 2 で止まる" "2" "$rc"
ckc "改行があると言う" "$out" "引き継ぎ文書のパスに改行があります"
junchanged "改行のあるパス"
# 期限の境目: 書いてから 7199 秒は有効、7200 秒で期限切れ（lib の決まりは now >= expires_at で期限切れ）
jfresh; OE_LEASE_NOW_EPOCH="$T0" lib oe_lease_declare_retire "$P" 910 "$S910" "$HAB"; jsnap
set +e; out="$(jtake OE_LEASE_NOW_EPOCH="$((T0 + 7200))")"; rc=$?; set -e
ck  "期限ちょうど（7200 秒）は 1 で止まる" "1" "$rc"
ckc "期限を過ぎたと言う" "$out" "退任の申告は期限を過ぎています"
junchanged "期限ちょうど"
set +e; out="$(jtake OE_LEASE_NOW_EPOCH="$((T0 + 7199))")"; rc=$?; set -e
ck  "期限の1秒前（7199 秒）は 0 で進む" "0" "$rc"
ck  "期限の1秒前は lease を進めた" "15" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$P.json")"
# 先の時刻: 書いた時刻が今より先（時計の食い違い）
jfresh; OE_LEASE_NOW_EPOCH="$T0" lib oe_lease_declare_retire "$P" 910 "$S910" "$HAB"; jsnap
set +e; out="$(jtake OE_LEASE_NOW_EPOCH="$((T0 - 60))")"; rc=$?; set -e
ck  "書いた時刻が今より先なら 1 で止まる" "1" "$rc"
ckc "時刻が今より先だと言う" "$out" "退任の申告の時刻が今より先です"
junchanged "先の時刻"
# 張り替えのあと: 前任が申告したあと、前任のペインの新しいプロセスが同じ generation に binding を張り替えた
jfresh; lib oe_lease_declare_retire "$P" 910 "$S910" "$HAB"
fake_proc_del 910; fake_proc_add 913 "$S913" claude ttys010 913
lib oe_lease_bind "$P" "$(lib oe_lease_epoch "$P")" 913 "$S913" claude; jsnap
ck  "張り替えたあとの申告は rebound" "rebound" "$(lib oe_lease_declaration_state "$(cat "$OE_LEASE_DIR/$P.json")" "$HAB")"
set +e; out="$(jtake)"; rc=$?; set -e
ck  "張り替えのあとは 1 で止まる" "1" "$rc"
ckc "いまの binding が書いた申告ではないと言う" "$out" "いまの binding が書いたものではありません"
junchanged "張り替えのあと"
reset_proc
# 別の文書: 前任の申告が指す文書と違う文書（前の交代の写し）を --handoff で渡す
jfresh; lib oe_lease_declare_retire "$P" 910 "$S910" "$HAB"; jsnap
OLD="$WS/.oe/handoff-old.md"; mk_handoff; cp "$HANDOFF" "$OLD"
set +e; out="$(JDOC="$OLD" jtake)"; rc=$?; set -e
ck  "別の文書なら 1 で止まる" "1" "$rc"
ckc "両方のパスを出す" "$out" "渡された引き継ぎ文書（$(cd -P "$WS/.oe" && pwd)/handoff-old.md）が、前任の退任の申告が指す文書（${HAB}）と違います"
junchanged "別の文書"
rm -f "$OLD"
# 修正の前に prepare した文書（申告の無い lease）で止まり、前任が本物の prepare を打ち直すと、同じ後継の take が進む（A12）
jfresh; jsnap
set +e; out="$(jtake)"; rc=$?; set -e
ck  "A12: 申告の無い lease では 1 で止まる" "1" "$rc"
ckc "A12: 前任のセッションで prepare を打ち直すと言う" "$out" "前任のセッションで prepare を打ち直してもらってから"
junchanged "A12"
set +e; outp="$(CLAUDE_PID=910 TMUX_PANE=%10 bash "$OE_HANDOFF_VERB" prepare -w "$WS" --out "$HANDOFF" 2>&1)"; rcp=$?; set -e
ck  "A12: 前任の prepare の打ち直しは 0 で終わる" "0" "$rcp"
ckc "A12: 退任の申告を書いたと言う" "$outp" "退任の申告を lease ${P} に書きました（generation 14"
ckc "A12: 人の節は残る" "$(cat "$HANDOFF")" "人の節"
set +e; outs="$(CLAUDE_PID=910 TMUX_PANE=%10 bash "$OE_HANDOFF_VERB" start -w "$WS" --handoff "$HANDOFF" --dry-run 2>&1)"; set -e
SENT="$(printf '%s\n' "$outs" | sed -n 's/^送るもの *: \(.*\) を読んで進めて。$/\1/p')"
ck  "通し: start が送るのは正規化した絶対パス" "$HAB" "$SENT"
set +e; outr="$(cd "$WS" && CLAUDE_PID=910 TMUX_PANE=%10 bash "$OE_HANDOFF_VERB" start -w "$WS" --handoff .oe/handoff.md --dry-run 2>&1)"; set -e
ck  "通し: 相対のパスを渡しても、start が送るのは正規化した絶対パス（実装SO の指摘）" "$HAB" "$(printf '%s\n' "$outr" | sed -n 's/^送るもの *: \(.*\) を読んで進めて。$/\1/p')"
set +e; out="$(JDOC="$SENT" jtake)"; rc=$?; set -e
ck  "通し: start から受け取ったパスで take は 0 で終わる" "0" "$rc"
ckc "通し: 退任の申告を確かめたと言う" "$out" "前任（lease ${P} の generation 14）の退任の申告を確かめた"
ck  "通し: lease を進めた（14 → 15）" "15" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$P.json")"
ck  "通し: いまの generation の binding は後継" "911" "$(jq -r '.generations[] | select(.generation==15) | .binding.pid' "$OE_LEASE_DIR/$P.json")"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
ck  "通し: 席の宣言は後継を指す" "1" "$(grep -c '現統括: pane `%11`' "$BOARD")"
ck  "通し: 交代のイベントを書いた（%10 → %11・generation 15）" "1" "$(jq -r 'select(.type=="supervisor_succession" and .from.pane=="%10" and .to.pane=="%11" and ((.generation // 0) | tostring)=="15") | "x"' "$EVENTS" | grep -c x || true)"
# lease を進めたあと、席の宣言とイベントを書く前に止まった take の打ち直し（いまの generation は後継のもので、申告は確かめない）
mk_board; : > "$EVENTS"
ck  "打ち直し: いまの generation には申告が無い" "" "$(jq -r '.current_generation as $g | .generations[] | select(.generation==$g) | .retire_declaration.handoff // ""' "$OE_LEASE_DIR/$P.json")"
e_before="$(jq -r '.epoch' "$OE_LEASE_DIR/$P.json")"
set +e; out="$(JDOC="$SENT" jtake)"; rc=$?; set -e
ck  "打ち直し: 0 で終わる" "0" "$rc"
ckc "打ち直し: lease は既に自分だと言う" "$out" "のいまの generation は既に自分で、前の generation は前任（%10）である（進めていない）"
ck  "打ち直し: lease の epoch は動かない" "$e_before" "$(jq -r '.epoch' "$OE_LEASE_DIR/$P.json")"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
ck  "打ち直し: 席の宣言を書いた" "1" "$(grep -c '現統括: pane `%11`' "$BOARD")"
ck  "打ち直し: 交代のイベントを書いた" "1" "$(jq -r 'select(.type=="supervisor_succession" and .to.pane=="%11") | "x"' "$EVENTS" | grep -c x || true)"
# 完了の条件の1つ目を、実際に起きる形で: 交代が済んだあと（いまの generation 15 は後継のもの・generation 14 の退任の
# 申告が記録に残っている）、別の claude（%12・pid 912）が、後継（%11）を前任として、前の交代の文書で take を打つ（実装SO の指摘）
jsnap
set +e; out="$(CLAUDE_PID=912 CLAUDE_CODE_SESSION_ID=sid-third TMUX_PANE=%12 bash "$OE_HANDOFF_VERB" take -w "$WS" --board "$BOARD" --handoff "$SENT" 2>&1)"; rc=$?; set -e
ck  "前の交代の文書だけ: 1 で止まる" "1" "$rc"
ckc "前の交代の文書だけ: いまの generation で退任を申告していないと言う" "$out" "（lease ${P} の generation 15）は、いまの generation で退任を申告していません"
junchanged "前の交代の文書だけ"
# 修正の前の take が lease だけを進めて止まった形（どちらの generation にも退任の申告が無い）からの打ち直しも、席の宣言と
# イベントを書いて終わる（マージをまたぐ交代・実装SO の指摘）
jq '.generations |= map(del(.retire_declaration))' "$OE_LEASE_DIR/$P.json" > "$_TMP_DIR/j.nodecl" && mv "$_TMP_DIR/j.nodecl" "$OE_LEASE_DIR/$P.json"
mk_board; : > "$EVENTS"
set +e; out="$(JDOC="$SENT" jtake)"; rc=$?; set -e
ck  "移行: 退任の申告が無くても、打ち直しは 0 で終わる" "0" "$rc"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
ck  "移行: 席の宣言を書いた" "1" "$(grep -c '現統括: pane `%11`' "$BOARD")"
ck  "移行: 交代のイベントを書いた" "1" "$(jq -r 'select(.type=="supervisor_succession" and .to.pane=="%11") | "x"' "$EVENTS" | grep -c x || true)"

echo "=== 本物に届く経路が無い ==="
if [ -n "$REAL_HOME" ]; then
  ck "本物の lease の置き場は、このテストで書き換わっていない" "0" "$(find "$REAL_HOME/.claude/state/oe-lease" -newer "$START_MARK" 2>/dev/null | grep -c . || true)"
fi

if [ "${OE_TEST_VIA_ENTRY:-}" = "1" ]; then
  echo "=== 入口越しに呼んだ（#605 の T-9） ==="
  ck "verb を入口越しに呼んだ回数が0でない" "1" "$([ "$(via_entry_count "$_TMP_DIR")" -gt 0 ] && echo 1 || echo 0)"
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
