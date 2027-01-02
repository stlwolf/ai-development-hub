#!/usr/bin/env bash
# lib/lease.sh は ( … ) の中で読み、lease を作る値（OE_LEASE_NOW_ISO など）を外へ漏らさないのが意図した動きである。
# OE_LEASE_DIR は setup() が先に export しているので、lease.sh の既定値の代入は通らず、外の値は変わらない（SC2030/SC2031 の誤検知）。
# 使う側の21か所に出るので、ファイル全体で止める。
# shellcheck disable=SC2030,SC2031
set -uo pipefail

# test_oe_recover.sh — bin/oe-recover（#355・統括が応答しないときの復帰）の検証
#
# plan のテスト T-1〜T-8・T-11〜T-13 を見る（T-9・T-10 は test_delegate_send.sh と test_oe_vitals.sh）。
#   T-1  落ち方 a: binding が自分なら更新せず、2回実行しても同じ結果
#   T-2  落ち方 b: 更新（rebinds）・board（復帰の註）・registry（自分と子）・event。子の lease は書き換えない
#   T-3  前の binding が生きている・分からないときは何も書かずに止まり、案内が3つに分かれる（H1 の3つの節）
#   T-4  更新のあと止まった状態から、別のプロセスでもう一度実行すると続きをやる
#   T-5  同じ lease の復帰が走っているときは止まる（復帰のロック）
#   T-6  復帰のあとの計画的な交代で、前の generation の binding が復帰した会話になる
#   T-7  退任した generation・workspace の不一致・--lease の owner の確認
#   T-8  hint は生きていない lease だけに resume のコマンドを出し、何も書かない
#   T-11 途中で binding がほかに移ると、それより後を書かずに止まる
#   T-12 tmux を起こし直した状態で、子が先・親があと・孫ありでも registry が lease と一致する
#   T-13 board が無いときは board だけ済んでいないにして、ほかは行う
#
# ps・tmux・kill・date は偽物に差し替える（OE_TPI_* と PATH の先頭）。HOME と state の置き場は一時ディレクトリ。
# 本物の ~/.claude/state/ と本物の tmux に届かないことを最後に確かめる（negative knowledge 01M5T897YCWY13GFTADD3136EC）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
VERB="$PROJECT_DIR/bin/oe-recover"
VALIDATE="$PROJECT_DIR/scripts/validate-lease.sh"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
START_MARK="$_TMP_DIR/.start-mark"; : > "$START_MARK"
# #605 の T-9: OE_TEST_VIA_ENTRY=1 のときだけ、verb をbin/oe 経由の呼び出しに差し替える（既定では何も変えない）。
# shellcheck source=fixtures/via-entry.sh
. "$SCRIPT_DIR/fixtures/via-entry.sh"
VERB="$(via_entry_verb "$VERB" "$_TMP_DIR")"
REAL_HOME="${HOME:-}"
export HOME="$_TMP_DIR/home"; mkdir -p "$HOME"
unset TMUX_PANE PARENT_TMUX_PANE CLAUDE_PID CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID OE_LEASE_ID OE_GENERATION OE_BOARD_FILE 2>/dev/null || true

# --- 偽のツール。足がかりの oe-tree も偽の bin に置き、~/bin を PATH から外す ---
FAKE="$_TMP_DIR/bin"; mkdir -p "$FAKE"
PS_TABLE="$_TMP_DIR/ps.table"   # pid|lstart|comm|tty|tpgid
PANES="$_TMP_DIR/panes"         # "%N /dev/ttysNNN"
CALLS="$_TMP_DIR/calls"; : > "$CALLS"
export PS_TABLE PANES CALLS
cat > "$FAKE/ps" <<'EOF'
#!/usr/bin/env bash
echo "fake-ps $*" >> "$CALLS"
[ -z "${FAKE_PS_FAIL:-}" ] || exit 2
mode=""; pid=""; tty=""
while [ $# -gt 0 ]; do
  case "$1" in -o) mode="$2"; shift 2 ;; -p) pid="$2"; shift 2 ;; -t) tty="$2"; shift 2 ;; *) shift ;; esac
done
if [ -n "$tty" ]; then awk -F '|' -v t="$tty" '$4==t {print $1" "$5}' "$PS_TABLE"; exit 0; fi
row="$(awk -F '|' -v p="$pid" '$1==p' "$PS_TABLE")"
[ -n "$row" ] || [ "$mode" = ppid= ] || exit 1
case "$mode" in
  ppid=) printf '%s\n' "${FAKE_CODEX_PPID:-}" ;;
  lstart=) printf '%s\n' "$(printf '%s' "$row" | cut -d'|' -f2)" ;;
  comm=)   printf '%s\n' "$(printf '%s' "$row" | cut -d'|' -f3)" ;;
  pid=)    printf '%s\n' "$pid" ;;
esac
EOF
cat > "$FAKE/tmux" <<'EOF'
#!/usr/bin/env bash
echo "fake-tmux $*" >> "$CALLS"
[ -z "${FAKE_TMUX_FAIL:-}" ] || exit 1
if [ "${1:-}" = "list-panes" ]; then
  # 書式に #{pid}（server の pid）があれば "%N 900" で、それ以外は "%N /dev/ttysNNN" で答える（registry の掃除と本人確認）。
  case "$*" in *'#{pid}'*) awk '{print $1" 900"}' "$PANES" ;; *) cat "$PANES" ;; esac
  exit 0
fi
if [ "${1:-}" = "display-message" ]; then echo 900; exit 0; fi
exit 0
EOF
cat > "$FAKE/kill" <<'EOF'
#!/usr/bin/env bash
echo "fake-kill $*" >> "$CALLS"
pid="${2:-}"
if awk -F '|' -v p="$pid" '$1==p {f=1} END {exit f?0:1}' "$PS_TABLE"; then exit 0; fi
echo "kill: ($pid) - No such process" >&2; exit 1
EOF
# 偽の date。FAKE_DATE_HOOK があれば、board の日付（+%Y-%m-%d）を作る呼び出しで1回だけ実行する
# （T-11: board を書いたあと、registry を書く前に binding をほかへ移す）。
cat > "$FAKE/date" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "+%Y-%m-%d" ] && [ -n "${FAKE_DATE_HOOK:-}" ] && [ ! -e "${FAKE_DATE_HOOK}.done" ]; then : > "${FAKE_DATE_HOOK}.done"; bash "$FAKE_DATE_HOOK"; fi
exec /bin/date "$@"
EOF
ln -s "$PROJECT_DIR/bin/oe-tree" "$FAKE/oe-tree"
chmod +x "$FAKE/ps" "$FAKE/tmux" "$FAKE/kill" "$FAKE/date"
PATH="$(printf '%s' "$PATH" | tr ':' '\n' | grep -v "^${REAL_HOME}/bin\$" | paste -sd: -)"
export PATH="$FAKE:$PATH"
export OE_TPI_PS="$FAKE/ps" OE_TPI_TMUX="$FAKE/tmux" OE_TPI_KILL="$FAKE/kill"
export OE_RECOVER_TREE="$PROJECT_DIR/bin/oe-tree"

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { case "$2" in *"$3"*) echo "  PASS: $1"; PASS=$((PASS+1)) ;; *) echo "  FAIL: $1 (missing=[$3])"; FAIL=$((FAIL+1)) ;; esac; }
nck() { case "$2" in *"$3"*) echo "  FAIL: $1 (unexpected=[$3])"; FAIL=$((FAIL+1)) ;; *) echo "  PASS: $1"; PASS=$((PASS+1)) ;; esac; }

S1='Sun Nov  8 09:00:00 2026'; S2='Sun Nov  8 12:00:00 2026'; S3='Sun Nov  8 09:30:00 2026'; S4='Sun Nov  8 08:00:00 2026'
S5='Sun Nov  8 09:40:00 2026'; S6='Sun Nov  8 13:00:00 2026'
NOW="$(/bin/date +%s)"
export OE_HB_NOW_EPOCH="$NOW"

# 場面を作る。統括（前は pid 101 がペイン %1・いまは pid 201 がペイン %2 で resume した）・lease を持つ子（pid 301・%3）・
# 孫（pid 351・%5）・lease を持たない古い子（pid 401・%4・registry の親は %1）。tmux server の pid は 900。
setup() {
  local d="$_TMP_DIR/case-$1"
  rm -rf "$d"; mkdir -p "$d/ws/.oe" "$d/cws" "$d/gws"
  export OE_LEASE_DIR="$d/lease" OE_HEARTBEAT_DIR="$d/hb" OE_DELEGATE_STATE_DIR="$d/reg" OE_EVENT_DIR="$d/ev"
  mkdir -p "$OE_HEARTBEAT_DIR" "$OE_DELEGATE_STATE_DIR" "$OE_EVENT_DIR"
  WS="$d/ws"; BOARD="$WS/.oe/START-HERE.md"
  printf '%s\n' "# board" "- 現統括: \`%1\`（統括23代目・鮮度: 2026-11-07）" "本文" > "$BOARD"
  printf '%s\n' "101|$S1|claude|ttys001|101" "201|$S2|claude|ttys002|201" "301|$S3|claude|ttys003|301" \
    "351|$S5|claude|ttys005|351" "401|$S4|claude|ttys004|401" > "$PS_TABLE"
  printf '%s\n' "%1 /dev/ttys001" "%2 /dev/ttys002" "%3 /dev/ttys003" "%4 /dev/ttys004" "%5 /dev/ttys005" > "$PANES"
  (
    # shellcheck source=../lib/lease.sh
    . "$PROJECT_DIR/lib/lease.sh"
    export OE_LEASE_NOW_ISO="2026-11-08T00:00:00Z"
    SUP="$(oe_lease_create supervisor cockpit "$WS" "")"
    oe_lease_claim "$SUP" 0 101 "$S1" claude sid-sup
    CH="$(oe_lease_create delegation '#9 child' "$d/cws" "$SUP")"
    oe_lease_claim "$CH" 0 301 "$S3" claude sid-child
    GC="$(oe_lease_create delegation '#10 grand' "$d/gws" "$CH")"
    oe_lease_claim "$GC" 0 351 "$S5" claude sid-grand
    printf '%s %s %s\n' "$SUP" "$CH" "$GC" > "$d/ids"
  )
  read -r SUP CH GC < "$d/ids"
  mk_beat sid-sup %2 5 "$SUP" 1; mk_beat sid-child %3 5 "$CH" 1; mk_beat sid-grand %5 5 "$GC" 1
  # registry: 前の server（800）の行と、いまの server の古い子
  jq -cn '{pane:"%1", label:"cockpit", workspace:"/x", parent_pane:"", role:"child"}' > "$OE_DELEGATE_STATE_DIR/800__1.json"
  jq -cn '{pane:"%4", label:"#7 old", workspace:"/x", parent_pane:"%1", role:"child"}' > "$OE_DELEGATE_STATE_DIR/900__4.json"
  # 落ちていたあいだに子が送れなかった送信が2回（同じ brief）と、報告のファイル
  for t in 01 02; do
    jq -cn --arg ts "2026-11-08T10:${t}:00+00:00" --arg c "$CH" --arg s "$SUP" \
      '{ts:$ts, type:"delivery_held", from:{pane:"%3", role:"", label:"#9 child", lease_id:$c, generation:1},
        to:{pane:"", role:"", label:"", lease_id:$s, generation:1}, held_reason:"not_self", brief:"/ws/.oe/report-9.md", preview:"x"}' \
      >> "$OE_EVENT_DIR/oe-events.jsonl"
  done
  : > "$WS/.oe/report-9.md"
}
mk_beat() { # <sid> <pane> <age> <lease_id> <generation>
  jq -cn --argjson ts "$((NOW - $3))" --arg p "$2" --arg l "$4" --argjson g "$5" \
    '{ts:$ts, context_pct:10, pane:$p, server_pid:"900", lease_id:$l, generation:$g}' > "$OE_HEARTBEAT_DIR/$1.json"
}
kill_pid() { sed -i.bak "/^$1|/d" "$PS_TABLE"; rm -f "$PS_TABLE.bak"; }
as_sup() { env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-sup "$@"; }
run() { OUT="$("$@" 2>&1)"; RC=$?; }
lease_pid() { jq -r '.current_generation as $g | .generations[] | select(.generation==$g) | .binding.pid' "$OE_LEASE_DIR/$1.json"; }
reg_parent() { jq -r '.parent_pane' "$OE_DELEGATE_STATE_DIR/900__${1#%}.json" 2>/dev/null || echo none; }
three_sections() {
  ckc "$1: いまの状況の節" "$OUT" "--- いまの状況 ---"; ckc "$1: 書いたもの・書かなかったものの節" "$OUT" "--- 書いたもの・書かなかったもの ---"; ckc "$1: 次にやることの節" "$OUT" "--- 次にやること ---"
  # 3つの節がこの順に出る（H1）。行番号で比べる。
  local a b c
  a="$(printf '%s\n' "$OUT" | grep -n -- '--- いまの状況 ---' | head -1 | cut -d: -f1)"
  b="$(printf '%s\n' "$OUT" | grep -n -- '--- 書いたもの・書かなかったもの ---' | head -1 | cut -d: -f1)"
  c="$(printf '%s\n' "$OUT" | grep -n -- '--- 次にやること ---' | head -1 | cut -d: -f1)"
  ck "$1: 3つの節がこの順に出る" "1" "$([ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && echo 1 || echo 0)"
}

echo "=== T-2 落ち方 b（ペインが変わる・前のプロセスは死んでいる）==="
setup b
kill_pid 101; sed -i.bak '/^%1 /d' "$PANES"; rm -f "$PANES.bak"
CH_BEFORE="$(cat "$OE_LEASE_DIR/$CH.json")"; GC_BEFORE="$(cat "$OE_LEASE_DIR/$GC.json")"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
[ -z "${OE_TEST_DUMP:-}" ] || printf '%s\n' "$OUT"
ck "終了コードは 0" "0" "$RC"
three_sections "T-2"
ck "binding は自分（201）" "201" "$(lease_pid "$SUP")"
ck "前の binding を rebinds に残した" "1:101" "$(jq -r '.generations[0].rebinds | "\(length):\(.[0].pid)"' "$OE_LEASE_DIR/$SUP.json")"
ck "generation は進まない" "1:1" "$(jq -r '"\(.current_generation):\(.generations|length)"' "$OE_LEASE_DIR/$SUP.json")"
ck "lease の記録は検査を通る" "0" "$("$VALIDATE" "$OE_LEASE_DIR/$SUP.json" >/dev/null 2>&1; echo $?)"
ck "board は自分を指す" "%2" "$(bash -c ". '$PROJECT_DIR/lib/seat.sh'; oe_seat_resolve '$BOARD'")"
ckc "board に復帰の註" "$(cat "$BOARD")" "前のペイン \`%1\` は応答なし・復帰で書き換え"
ck "registry: 自分は root" "" "$(reg_parent %2)"
ck "registry: 子の親は自分" "%2" "$(reg_parent %3)"
ck "子の lease の記録は書き換わらない" "$CH_BEFORE" "$(cat "$OE_LEASE_DIR/$CH.json")"
ck "孫の lease の記録も書き換わらない" "$GC_BEFORE" "$(cat "$OE_LEASE_DIR/$GC.json")"
ckc "古い子の一覧" "$OUT" "古い子 #7 old（%4）"
ckc "古い子へ送るコマンド" "$OUT" "oe send %4"
ckc "送れなかった送信をまとめて出す" "$OUT" "#9 child（lease ${CH}）: 2 回"
ckc "要照合と名乗る" "$OUT" "要照合"
ckc "時刻で絞った報告のファイル" "$OUT" "report-9.md"
ckc "検算: oe tree の行が alive" "$OUT" "oe tree --lease の自分の行は alive"
ev="$(grep '"supervisor_recovery"' "$OE_EVENT_DIR/oe-events.jsonl" | tail -1)"
ck "event: complete と前の binding" "true:101:supervisor" "$(printf '%s' "$ev" | jq -r '"\(.complete):\(.prev_binding.pid):\(.kind)"')"
ck "event: role は空・lease を持つ" ":${SUP}" "$(printf '%s' "$ev" | jq -r '"\(.from.role):\(.from.lease_id)"')"
ck "event: lease_bound の rebind も書く" "1" "$(grep -c '"bind_reason":"rebind"' "$OE_EVENT_DIR/oe-events.jsonl")"

echo "=== T-9（復帰の一覧の側）: delivery_held のあとに送れた記録があれば印を付ける ==="
setup later
kill_pid 101
jq -cn --arg c "$CH" --arg s "$SUP" '{ts:"2026-11-08T10:30:00+00:00", type:"message_sent", from:{pane:"%3", role:"child", label:"#9 child", lease_id:$c, generation:1},
  to:{pane:"%2", role:"parent", label:"cockpit", lease_id:$s, generation:1}, preview:"x", delivery_signal:"none"}' >> "$OE_EVENT_DIR/oe-events.jsonl"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ckc "あとで送れた印が付く" "$OUT" "#9 child（lease ${CH}）: 2 回・最後 2026-11-08T10:02:00+00:00・not_self・brief /ws/.oe/report-9.md・あとで送れた記録あり"
setup notlater
kill_pid 101
run as_sup "$VERB" -w "$WS" --board "$BOARD"
nck "送れた記録が無ければ印を付けない" "$OUT" "あとで送れた記録あり"

echo "=== T-1 再実行（binding はもう自分）==="
BOARD_AFTER="$(cat "$BOARD")"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "終了コードは 0" "0" "$RC"
ckc "更新は要らないと言う" "$OUT" "いまの binding はもう自分です"
ck "rebinds は増えない" "1" "$(jq -r '.generations[0].rebinds | length' "$OE_LEASE_DIR/$SUP.json")"
ck "board は変わらない" "$BOARD_AFTER" "$(cat "$BOARD")"

echo "=== T-6 復帰のあとの計画的な交代 ==="
(
  . "$PROJECT_DIR/lib/lease.sh"
  printf '%s\n' "601|$S6|claude|ttys006|601" >> "$PS_TABLE"
  # #710: planned は前任の有効な退任の申告を求める。いまの binding（復帰した会話）が申告を書いてから進める
  oe_lease_declare_retire "$SUP" "$(jq -r '.generations[-1].binding.pid' "$OE_LEASE_DIR/$SUP.json")" \
    "$(jq -r '.generations[-1].binding.started' "$OE_LEASE_DIR/$SUP.json")" "$_TMP_DIR/handoff.md"
  oe_lease_advance "$SUP" "$(oe_lease_epoch "$SUP")" planned 601 "$S6" claude "$_TMP_DIR/handoff.md" >/dev/null
)
ck "前の generation の binding は復帰した会話（201）" "201:retired" "$(jq -r '.generations[0] | "\(.binding.pid):\(.state)"' "$OE_LEASE_DIR/$SUP.json")"

echo "=== T-3 前の binding が生きている ==="
setup alive
run as_sup "$VERB" -w "$WS" --board "$BOARD"
[ -z "${OE_TEST_DUMP:-}" ] || printf '%s\n' "$OUT"
ck "終了コードは 1" "1" "$RC"
three_sections "T-3 生きていてペインが分かる"
ckc "ペインを確かめて閉じるコマンドを出す" "$OUT" "tmux kill-pane -t %1"
ck "binding は変えない" "101" "$(lease_pid "$SUP")"
ck "board は変えない" "%1" "$(bash -c ". '$PROJECT_DIR/lib/seat.sh'; oe_seat_resolve '$BOARD'")"
sed -i.bak '/^%1 /d' "$PANES"; rm -f "$PANES.bak"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "ペインが無いとき: 終了コードは 1" "1" "$RC"
three_sections "T-3 生きていてペインが分からない"
nck "ペインの番号を出さない" "$OUT" "kill-pane"
ckc "pid で確かめる手順を出す" "$OUT" "ps -p 101 -o pid,lstart,command"
run env FAKE_PS_FAIL=1 TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-sup "$VERB" -w "$WS" --board "$BOARD"
ck "ps が失敗したとき: 何も書かず止まる" "1:101" "$RC:$(lease_pid "$SUP")"
three_sections "T-3 生きているか分からない"
nck "閉じるコマンドを出さない" "$OUT" "kill-pane"
nck "kill のコマンドも出さない" "$OUT" "が kill 101"

echo "=== T-4 更新したあと止まった状態から、別のプロセスでもう一度実行する ==="
setup restart
kill_pid 101
( . "$PROJECT_DIR/lib/lease.sh"; oe_lease_claim "$SUP" "$(oe_lease_epoch "$SUP")" 201 "$S2" claude sid-sup )   # 前の復帰は更新しただけで止まった
kill_pid 201
printf '%s\n' "701|$S6|claude|ttys002|701" >> "$PS_TABLE"
run env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=701 CLAUDE_CODE_SESSION_ID=sid-sup "$VERB" -w "$WS" --board "$BOARD"
ck "終了コードは 0" "0" "$RC"
ck "binding は 701" "701" "$(lease_pid "$SUP")"
ck "rebinds に 101 と 201" "101,201" "$(jq -r '[.generations[0].rebinds[].pid] | map(tostring) | join(",")' "$OE_LEASE_DIR/$SUP.json")"
ck "board は %2" "%2" "$(bash -c ". '$PROJECT_DIR/lib/seat.sh'; oe_seat_resolve '$BOARD'")"
ckc "二重に落ちても、最初に落ちていたあいだの送れなかった送信が出る（H2）" "$OUT" "#9 child（lease ${CH}）: 2 回"

echo "=== T-5 復帰のロック ==="
setup lock
kill_pid 101
mkdir "$OE_LEASE_DIR/$SUP.json.recover.lock"; printf '%s' "$$" > "$OE_LEASE_DIR/$SUP.json.recover.lock/pid"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "走っているときは止まる" "1:101" "$RC:$(lease_pid "$SUP")"
ckc "ほかで走っていると言う" "$OUT" "ほかで走っています"
DEADPID=$(( $$ + 900000 )); while kill -0 "$DEADPID" 2>/dev/null; do DEADPID=$((DEADPID + 1)); done
printf '%s' "$DEADPID" > "$OE_LEASE_DIR/$SUP.json.recover.lock/pid"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "持ち主が死んだロックは引き取る" "0:201" "$RC:$(lease_pid "$SUP")"
ck "終わったらロックを外す" "0" "$([ -d "$OE_LEASE_DIR/$SUP.json.recover.lock" ] && echo 1 || echo 0)"
mkdir "$OE_LEASE_DIR/$SUP.json.recover.lock"; touch -t 202601010000 "$OE_LEASE_DIR/$SUP.json.recover.lock"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "pid を書く前に落ちて空のまま古くなったロックも引き取る" "0" "$RC"

echo "=== 実装SO の指摘: 本人確認が分からない・adopt の lease・閉じた lease・読めない記録 ==="
setup verify-unknown
kill_pid 101
run env FAKE_TMUX_FAIL=1 TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-sup "$VERB" -w "$WS" --board "$BOARD"
ck "自分のペインを確かめられなければ何も書かずに止まる" "1:101" "$RC:$(lease_pid "$SUP")"
ck "board は変えない" "%1" "$(bash -c ". '$PROJECT_DIR/lib/seat.sh'; oe_seat_resolve '$BOARD'")"
setup adopted
kill_pid 101
( . "$PROJECT_DIR/lib/lease.sh"
  A="$(oe_lease_create supervisor cockpit-a "$WS" "")"; oe_lease_bind "$A" 0 201 "$S2" claude; printf '%s' "$A" > "$_TMP_DIR/case-adopted/adopted" )
A="$(cat "$_TMP_DIR/case-adopted/adopted")"
( . "$PROJECT_DIR/lib/lease.sh"; oe_lease_close "$SUP" >/dev/null )
run env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-adopt "$VERB" -w "$WS" --board "$BOARD" --lease "$A" --owner-confirmed
ck "binding が自分で session_id が無い lease（adopt）は session_id を登録する" "sid-adopt" "$(jq -r '.generations[0].session_ids | join(",")' "$OE_LEASE_DIR/$A.json")"
setup closed
kill_pid 101
cat > "$_TMP_DIR/hook-close.sh" <<EOF
f="$OE_LEASE_DIR/$SUP.json"
jq '.state = "closed" | .closed_at = "2026-11-08T12:00:00Z"' "\$f" > "\$f.t" && mv "\$f.t" "\$f"
EOF
run env FAKE_DATE_HOOK="$_TMP_DIR/hook-close.sh" TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-sup "$VERB" -w "$WS" --board "$BOARD"
ck "途中で lease が閉じられたら、それより後を書かない" "1:none" "$RC:$(reg_parent %2)"
setup unreadable
kill_pid 101
printf '{broken' > "$OE_LEASE_DIR/ZZZZZZZZZZZZZZZZZZZZZZZZZZ.json"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "読めない lease の記録があれば complete にしない" "1" "$RC"
ckc "読めないと言う" "$OUT" "を読めませんでした"

echo "=== T-7 退任・workspace・--lease ==="
setup retired
kill_pid 101
( . "$PROJECT_DIR/lib/lease.sh"; printf '%s\n' "601|$S6|claude|ttys006|601" >> "$PS_TABLE"
  oe_lease_advance "$SUP" "$(oe_lease_epoch "$SUP")" recover 601 "$S6" claude >/dev/null )
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "退任した generation の会話は止まる" "1" "$RC"
ckc "退任と言う" "$OUT" "退任しています"
run env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-sup OE_GENERATION=2 "$VERB" -w "$WS" --board "$BOARD"
ck "OE_GENERATION を変えても session_id の generation で止まる" "1" "$RC"
setup lease-arg
kill_pid 101
run env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-new "$VERB" -w "$WS" --board "$BOARD"
ck "lease が決まらなければ止まる" "1" "$RC"
ckc "hint を案内する" "$OUT" "oe recover hint"
run env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-new "$VERB" -w "$WS" --board "$BOARD" --lease "$SUP"
ck "--lease で統括なら owner の確認を求める" "1:101" "$RC:$(lease_pid "$SUP")"
ckc "--owner-confirmed を案内する" "$OUT" "--owner-confirmed"
run env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-new "$VERB" -w "$_TMP_DIR" --board "$BOARD" --lease "$SUP" --owner-confirmed
ck "workspace が違えば止まる" "1:101" "$RC:$(lease_pid "$SUP")"
run env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-new "$VERB" -w "$WS" --board "$BOARD" --lease "$SUP" --owner-confirmed
ck "owner が確かめれば更新する" "201" "$(lease_pid "$SUP")"

echo "=== T-8 hint ==="
setup hint
kill_pid 101
SNAP="$(find "$_TMP_DIR/case-hint" -type f -exec shasum {} + | sort)"
run "$VERB" hint -w "$WS"
ck "終了コードは 0" "0" "$RC"
ckc "resume のコマンドを出す" "$OUT" "OE_LEASE_ID=${SUP} OE_GENERATION=1 claude --resume sid-sup"
nck "--all が無ければ子を出さない" "$OUT" "#9 child"
run "$VERB" hint -w "$WS" --all
ckc "--all で子を出す" "$OUT" "#9 child"
ckc "--all で孫を出す" "$OUT" "#10 grand"
ckc "生きている子には復帰は要らないと言う" "$OUT" "復帰は要りません"
ck "何も書いていない" "$SNAP" "$(find "$_TMP_DIR/case-hint" -type f -exec shasum {} + | sort)"
( . "$PROJECT_DIR/lib/lease.sh"
  NB="$(oe_lease_create supervisor nobind "$WS" "")"                                        # binding が無い
  NS="$(oe_lease_create supervisor nosid "$WS" "")"; oe_lease_bind "$NS" 0 101 "$S1" claude  # session_id が無い（101 は死んでいる）
  printf '%s %s\n' "$NB" "$NS" > "$_TMP_DIR/case-hint/extra" )
read -r NB NS < "$_TMP_DIR/case-hint/extra"
run "$VERB" hint -w "$WS"
ckc "binding が無い lease は理由を出す" "$OUT" "binding が記録に無いので"
ckc "session_id が無い lease は理由を出す" "$OUT" "session_id が記録に無いので"
nck "binding が無い lease には resume のコマンドを出さない" "$OUT" "OE_LEASE_ID=${NB}"
nck "session_id が無い lease には resume のコマンドを出さない" "$OUT" "OE_LEASE_ID=${NS}"
ckc "どちらも --lease で名乗る道を出す" "$OUT" "oe recover --lease ${NS}"
echo "=== T-8b #562 T-7: agent が codex の lease には codex の resume の1行を出す。agent の無い記録は claude ==="
( . "$PROJECT_DIR/lib/lease.sh"
  CX="$(oe_lease_create delegation '#11 codex' "$_TMP_DIR/case-hint/cws" "$SUP" 1 codex)"; oe_lease_claim "$CX" 0 101 "$S1" codex sid-cx
  printf '%s\n' "$CX" > "$_TMP_DIR/case-hint/cx" )
read -r CX < "$_TMP_DIR/case-hint/cx"
run "$VERB" hint -w "$WS" --all
# codex の1行は printf %q で引用するので、文字列の形は bash のバージョンとロケールで変わる（#774）。
# bash 3.2 と、UTF-8 でないロケールの bash 5 は、ASCII でない文字を含む引数を $'…' で囲む。
# そこで文字列では比べず、1行をシェルで評価して、codex に届く環境と引数を比べる。
# cd と codex は関数に差し替え、実物は何も起こさない。
CXLINE="$(printf '%s\n' "$OUT" | grep -F "OE_LEASE_ID=${CX} " | head -n 1)"
CXLINE="${CXLINE#"${CXLINE%%[![:space:]]*}"}"
ck "codex の子に resume の1行を1つ出す" "1" "$(printf '%s\n' "$OUT" | grep -cF "OE_LEASE_ID=${CX} ")"
# shellcheck disable=SC2317  # cd と codex は eval の中から呼ばれる
CXGOT="$( cd() { :; }
          codex() { printf 'lease=%s gen=%s\n' "${OE_LEASE_ID:-}" "${OE_GENERATION:-}"; printf '[%s]\n' "$@"; }
          eval "$CXLINE" 2>&1 )"
CXWANT="$( . "$PROJECT_DIR/lib/agent.sh"
           printf 'lease=%s gen=1\n' "$CX"
           printf '[%s]\n' --no-daemon -c check_for_update_on_startup=false \
             -c "developer_instructions=\"${OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS}\"" resume sid-cx )"
ck "codex の子の resume の1行は、評価すると codex --no-daemon … resume sid-cx を起こす" "$CXWANT" "$CXGOT"
nck "codex の子に claude --resume は出さない" "$OUT" "OE_LEASE_ID=${CX} OE_GENERATION=1 claude --resume"
ckc "agent の無い統括の記録は claude --resume のまま" "$OUT" "OE_LEASE_ID=${SUP} OE_GENERATION=1 claude --resume sid-sup"
nck "セッション名の記録が無ければ名前の1行は出さない" "$OUT" "claude -r 'cockpit"
ckc "一覧から探す道を出す（#576）" "$OUT" "claude -r cockpit"
export OE_SESSION_TITLE_DIR="$_TMP_DIR/case-hint/title"; mkdir -p "$OE_SESSION_TITLE_DIR"
jq -cn '{format:1, request_id:"x:1", name:"cockpit ws gen23", requested_at:"2026-11-08T00:00:00Z"}' > "$OE_SESSION_TITLE_DIR/sid_sup.json"
run "$VERB" hint -w "$WS"
ckc "セッション名の記録があれば名前で入る1行も出す（#576）" "$OUT" "claude -r 'cockpit ws gen23'"
unset OE_SESSION_TITLE_DIR

echo "=== #653 Codex の登録と復帰 ==="
setup codex
mk_beat sid-sup %1 5 "$SUP" 1
CX_WS="$_TMP_DIR/case-codex/cws"
export CODEX_HOME="$_TMP_DIR/codex-home"
mkdir -p "$CODEX_HOME/sessions"
create_rollout() {
  jq -cn --arg id "$1" --arg source "$2" '{type:"session_meta",payload:{id:$id,source:$source}}' \
    > "$CODEX_HOME/sessions/rollout-2026-11-08T09-00-00-$1.jsonl"
}
create_rollout thread-main cli
create_rollout thread-other cli
create_rollout thread-exec exec
CX="$(. "$PROJECT_DIR/lib/lease.sh"; oe_lease_create delegation codex-child "$CX_WS" "$SUP" 1 codex; )"
( . "$PROJECT_DIR/lib/lease.sh"; oe_lease_bind "$CX" 0 501 "$S1" codex )
run "$VERB" hint -w "$WS" --all
ckc "ID が空の Codex lease は codex resume を案内する" "$OUT" "codex resume の一覧"
ckc "一覧からの復帰コマンドも workspace と lease の環境を渡す" "$OUT" "cd $CX_WS && OE_LEASE_ID=$CX OE_GENERATION=1 codex"
LVERB="$PROJECT_DIR/bin/oe-lease"
printf '%s\n' "501|$S1|codex|ttys006|501" >> "$PS_TABLE"
printf '%s\n' "%6 /dev/ttys006" >> "$PANES"
codex_child() {
  local pid="$1" sid="$2" pane="$3"; shift 3
  run env FAKE_CODEX_PPID="$pid" TMUX="/tmp/fake-sock,900,0" TMUX_PANE="$pane" \
    CODEX_THREAD_ID="$sid" OE_LEASE_ID="$CX" OE_GENERATION=1 "$@"
}
codex_child 501 thread-exec %6 "$LVERB" bind "$CX" -w "$CX_WS"
ck "exec の会話 ID は登録しない" "6" "$RC"
codex_child 501 thread-main %3 "$LVERB" bind "$CX" -w "$CX_WS"
ck "前面のプロセスが違うペインからは登録しない" "2" "$RC"
codex_child 501 thread-main "" "$LVERB" bind "$CX" -w "$CX_WS"
ck "ペインが特定できないと登録しない" "6" "$RC"
codex_child 501 thread-exec %6 "$VERB" -w "$CX_WS"
ck "対話 CLI の確認に失敗すると復帰しない" "2" "$RC"
ckc "対話 CLI の確認に失敗しても次の手順を出す" "$OUT" "oe recover hint --all"
codex_child 501 thread-main %6 "$LVERB" bind "$CX" -w "$CX_WS"
ck "初回登録は Codex の会話 ID を使う" "0:thread-main" "$RC:$(jq -r '.generations[0].session_ids | join(",")' "$OE_LEASE_DIR/$CX.json")"
SNAP="$(cat "$OE_LEASE_DIR/$CX.json")"
codex_child 501 thread-other %6 "$LVERB" bind "$CX" -w "$CX_WS"
ck "同じペインでも別の会話 ID は拒む" "6:$SNAP" "$RC:$(cat "$OE_LEASE_DIR/$CX.json")"
codex_child 501 thread-other %6 "$VERB" -w "$CX_WS"
ck "別の会話では復帰しない" "2:$SNAP" "$RC:$(cat "$OE_LEASE_DIR/$CX.json")"
ckc "誤った会話での復帰には登録済み ID を表示する" "$OUT" "thread-main"
ckc "誤った会話での復帰にも次の手順を出す" "$OUT" "oe recover hint --all"
printf '%s\n' "601|$S6|codex|ttys007|601" >> "$PS_TABLE"
printf '%s\n' "%7 /dev/ttys007" >> "$PANES"
codex_child 601 thread-main %7 "$LVERB" bind "$CX" -w "$CX_WS"
ck "旧プロセスが生きていれば更新しない" "5:$SNAP" "$RC:$(cat "$OE_LEASE_DIR/$CX.json")"
awk -F '|' '$1 != 501' "$PS_TABLE" > "$PS_TABLE.next"; mv "$PS_TABLE.next" "$PS_TABLE"
run "$VERB" hint -w "$WS" --all
ckc "落ちた Codex の会話 ID で resume を案内する" "$OUT" "resume thread-main"
codex_child 601 thread-main %7 "$VERB" -w "$CX_WS"
[ "$RC" -eq 0 ] || printf '%s\n' "$OUT"
ck "復帰して同じ generation と ID のまま binding の PID を更新する" "0:1:thread-main:601" \
  "$RC:$(jq -r '[.current_generation,.generations[0].session_ids[],.generations[0].binding.pid] | join(":")' "$OE_LEASE_DIR/$CX.json")"
ck "復帰後の registry も Codex を示す" "codex" "$(jq -r .agent "$OE_DELEGATE_STATE_DIR/900__7.json")"
ck "フック無しでも復帰後の拍動が新しいペインを示す" "%7" "$(jq -r .pane "$OE_HEARTBEAT_DIR/$CX.json")"
SNAP="$(cat "$OE_LEASE_DIR/$CX.json")"
codex_child 501 thread-main %6 "$LVERB" bind "$CX" -w "$CX_WS"
ck "終了した前の子の登録は失敗する" "2" "$RC"
ck "終了した前の子は binding を更新できない" "$SNAP" "$(cat "$OE_LEASE_DIR/$CX.json")"
printf '%s\n' "701|$S6|codex|ttys008|701" >> "$PS_TABLE"
printf '%s\n' "%8 /dev/ttys008" >> "$PANES"
codex_child 701 thread-other %8 "$LVERB" create --root --label codex-root -w "$CX_WS"
ck "create --root は Codex の agent と ID を記録する" "0:codex:thread-other" \
  "$RC:$(jq -r 'select(.label == "codex-root") | [.agent,.generations[0].session_ids[]] | join(":")' "$OE_LEASE_DIR"/*.json)"
create_rollout legacy-root cli
create_rollout legacy-child cli
printf '%s\n' "801|$S6|codex|ttys009|801" "901|$S6|codex|ttys010|901" >> "$PS_TABLE"
printf '%s\n' "%9 /dev/ttys009" "%10 /dev/ttys010" >> "$PANES"
LEGACY="$(. "$PROJECT_DIR/lib/lease.sh"; oe_lease_create supervisor legacy-root "$CX_WS" "")"
( . "$PROJECT_DIR/lib/lease.sh"; oe_lease_bind "$LEGACY" 0 801 "$S6" codex )
codex_child 801 legacy-root %9 "$LVERB" create --root --label unused -w "$CX_WS"
ck "既存の root lease を再利用して Codex の種別を補う" "0:codex:legacy-root" \
  "$RC:$(jq -r '[.agent, .generations[0].session_ids[]] | join(":")' "$OE_LEASE_DIR/$LEGACY.json")"
jq 'del(.agent)' "$OE_LEASE_DIR/$LEGACY.json" > "$OE_LEASE_DIR/$LEGACY.next"
mv "$OE_LEASE_DIR/$LEGACY.next" "$OE_LEASE_DIR/$LEGACY.json"
kill_pid 801
run "$VERB" hint -w "$CX_WS"
ckc "agent がない古い root も binding が Codex なら Codex を案内する" "$OUT" "resume legacy-root"
LEGACY_CHILD="$(. "$PROJECT_DIR/lib/lease.sh"; oe_lease_create delegation legacy-child "$CX_WS" "$SUP" 1 codex)"
( . "$PROJECT_DIR/lib/lease.sh"; oe_lease_bind "$LEGACY_CHILD" 0 901 "$S6" codex )
run env FAKE_CODEX_PPID=901 TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%10 \
  CODEX_THREAD_ID=legacy-child "$VERB" --lease "$LEGACY_CHILD" -w "$CX_WS"
ck "binding 済みで会話 ID が無い子を --lease で復帰できる" "0:legacy-child" \
  "$RC:$(jq -r '.generations[0].session_ids[]' "$OE_LEASE_DIR/$LEGACY_CHILD.json")"
ckc "復帰結果に拍動の更新を出す" "$OUT" "Codex の拍動"
unset CODEX_HOME

ND="$_TMP_DIR/no-lease-dir"
run env OE_LEASE_DIR="$ND" "$VERB" hint -w "$WS"
ck "hint は lease の置き場が無くても作らない（読むだけ・Copilot の指摘）" "0:0" "$RC:$([ -e "$ND" ] && echo 1 || echo 0)"

echo "=== T-11 途中で binding がほかに移る ==="
setup lost
kill_pid 101
HOOK="$_TMP_DIR/hook.sh"
cat > "$HOOK" <<EOF
f="$OE_LEASE_DIR/$SUP.json"
jq '.generations[0].binding.pid = 888 | .epoch += 1' "\$f" > "\$f.t" && mv "\$f.t" "\$f"
EOF
run env FAKE_DATE_HOOK="$HOOK" TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-sup "$VERB" -w "$WS" --board "$BOARD"
ck "終了コードは 1" "1" "$RC"
ckc "binding が自分でなくなったと言う" "$OUT" "binding が自分でなくなりました"
ck "registry の自分の行は書かない" "none" "$(reg_parent %2)"
ck "event は complete=false" "false" "$(grep '"supervisor_recovery"' "$OE_EVENT_DIR/oe-events.jsonl" | tail -1 | jq -r '.complete')"

echo "=== T-12 tmux を起こし直した（子が先・親があと・孫あり）==="
setup restart-all
kill_pid 101
# 子が先に実行する。親（統括）はまだ復帰していないので、自分の行は書けない。
run env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%3 CLAUDE_PID=301 CLAUDE_CODE_SESSION_ID=sid-child "$VERB" -w "$_TMP_DIR/case-restart-all/cws"
ck "子が先: 終了コードは 1" "1" "$RC"
ckc "親を待つと言う" "$OUT" "親（統括）が復帰したあと"
ck "子が先: 孫の行は書く（親は子）" "%3" "$(reg_parent %5)"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "親があと: 終了コードは 0" "0" "$RC"
ck "親があと: 子の行の親は統括" "%2" "$(reg_parent %3)"
ck "前の server の行は消えている" "0" "$([ -f "$OE_DELEGATE_STATE_DIR/800__1.json" ] && echo 1 || echo 0)"
run env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%3 CLAUDE_PID=301 CLAUDE_CODE_SESSION_ID=sid-child "$VERB" -w "$_TMP_DIR/case-restart-all/cws"
ck "子がもう一度: 終了コードは 0" "0" "$RC"
ck "registry の親子が lease と一致（子→統括・孫→子）" "%2,%3" "$(reg_parent %3),$(reg_parent %5)"

echo "=== T-13 board が無い ==="
setup noboard
kill_pid 101
run as_sup "$VERB" -w "$WS"
ck "終了コードは 1" "1" "$RC"
ckc "board の場所を案内する" "$OUT" "oe recover --board"
ck "更新はした" "201" "$(lease_pid "$SUP")"
ck "registry は書いた" "%2" "$(reg_parent %3)"
ck "event の undone に board" "board" "$(grep '"supervisor_recovery"' "$OE_EVENT_DIR/oe-events.jsonl" | tail -1 | jq -r '.undone | join(",")')"
setup board-ro
kill_pid 101
chmod 444 "$BOARD"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "board が書けない: 終了コードは 1・更新はする" "1:201" "$RC:$(lease_pid "$SUP")"
ckc "board が書けないと言う" "$OUT" "を読めないか書けません"
ck "board が書けない: registry は書いた" "%2" "$(reg_parent %3)"
ck "board が書けない: board は変わらない" "%1" "$(bash -c ". '$PROJECT_DIR/lib/seat.sh'; oe_seat_resolve '$BOARD'")"
chmod 644 "$BOARD"
setup board-noline
kill_pid 101
printf '%s\n' "# board" "現統括の行が無い本文" > "$BOARD"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "現統括の行が無い: 終了コードは 1・更新はする" "1:201" "$RC:$(lease_pid "$SUP")"
ckc "現統括の行が無いと言う" "$OUT" "「現統括:」の行か、その行のペインが見つかりません"
ckc "行を足す案内を出す" "$OUT" "現統括: \`%2\`"
ck "現統括の行が無い: registry は書いた" "%2" "$(reg_parent %3)"
three_sections "T-13 現統括の行が無い"

echo "=== T-14 #671: 名前のある統括の復帰は、別の統括の席の宣言を書き換えない ==="
setup named
kill_pid 101; sed -i.bak '/^%1 /d' "$PANES"; rm -f "$PANES.bak"
jq '.supervisor_name = "beta"' "$OE_LEASE_DIR/$SUP.json" > "$OE_LEASE_DIR/$SUP.json.tmp" && mv "$OE_LEASE_DIR/$SUP.json.tmp" "$OE_LEASE_DIR/$SUP.json"
BEFORE="$(cat "$BOARD")"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "名前の無い統括の席の宣言は書き換えない" "$BEFORE" "$(cat "$BOARD")"
ckc "席の宣言が合わないと言う" "$OUT" "この lease（${SUP}）の統括の席の宣言ではありません"
ckc "自分の席の宣言でもう一度実行する案内を出す" "$OUT" ".oe/supervisors/<名前>/"
ck "lease の binding は更新する（席の宣言とは別の工程）" "201" "$(lease_pid "$SUP")"
BB="$WS/.oe/supervisors/beta/START-HERE.md"; mkdir -p "$(dirname "$BB")"
printf '%s\n' "# board" "- 現統括: \`%1\`（統括5代目・鮮度: 2026-11-07）" "本文" > "$BB"
run as_sup "$VERB" -w "$WS" --board "$BB"
ckc "名前のある統括の席の宣言なら書き換える" "$(cat "$BB")" "現統括: \`%2\`"
ck "復帰の登記の label は cockpit <名前>（名前を落とさない・実装SO の指摘）" "cockpit beta" "$(jq -r '.label' "$OE_DELEGATE_STATE_DIR/900__2.json" 2>/dev/null)"
run "$VERB" hint -w "$WS"
ckc "hint は統括の名前を見出しに出す" "$OUT" "cockpit beta（supervisor"
# 別のワークスペースの、同じ名前の統括の席の宣言は書き換えない（Copilot の指摘・PR #700）
OB="$_TMP_DIR/case-named/other/.oe/supervisors/beta/START-HERE.md"; mkdir -p "$(dirname "$OB")"
printf '%s\n' "# board" "- 現統括: \`%1\`（統括5代目・鮮度: 2026-11-07）" "本文" > "$OB"
OBEFORE="$(cat "$OB")"
run as_sup "$VERB" -w "$WS" --board "$OB"
ck "別のワークスペースの同じ名前の席の宣言は書き換えない" "$OBEFORE" "$(cat "$OB")"

echo "=== T-15 #727: 名前が要るワークスペースの名前の無い統括の復帰は止まらず、名前を付ける案内を診断として出す ==="
setup quiet; kill_pid 101
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ckc "T-15: 前置き: 名前が要らないワークスペースの復帰が動いた" "$OUT" "--- いまの状況 ---"
nck "T-15: 名前が要らないワークスペースでは診断を出さない" "$OUT" "統括に名前が要ります"
setup needname
kill_pid 101; sed -i.bak '/^%1 /d' "$PANES"; rm -f "$PANES.bak"
GM="$( . "$PROJECT_DIR/lib/lease.sh"; oe_lease_create supervisor cockpit "$WS" "" 1 "" gamma )"
ck "T-15: 前置き: 同じワークスペースに名前のある統括の lease がある" "gamma" "$(jq -r '.supervisor_name' "$OE_LEASE_DIR/$GM.json")"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "T-15: 終了コードは変わらない（0）" "0" "$RC"
ck "T-15: binding は自分に更新する" "201" "$(lease_pid "$SUP")"
ckc "T-15: 名前を付ける案内を診断として出す" "$OUT" "診断: このワークスペースでは統括に名前が要ります（同じワークスペースに名前のある統括「gamma」がいます）"
ckc "T-15: 診断は oe register rename を案内する" "$OUT" "oe register rename --name"
ck "T-15: 診断はいまの状況の節に出す（書いたもの・書かなかったものの節より前）" "1" "$(a="$(printf '%s\n' "$OUT" | grep -n '診断: このワークスペースでは' | head -1 | cut -d: -f1)"; b="$(printf '%s\n' "$OUT" | grep -n -- '--- 書いたもの・書かなかったもの ---' | head -1 | cut -d: -f1)"; [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && echo 1 || echo 0)"
ck "T-15: 名前のある統括の lease は書き換えない" "1" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$GM.json")"

echo "=== T-16 #727 I1-3: 付け替えの途中と、付け替えで閉じた置き場に気付く ==="
# 付け替えの記録と閉じた印は lib の関数で直に置く（書き込む verb は I1-4 で入る）。
jset() { # <段> — SUP の付け替えの記録を置く。前の記録は消してから置く。
  rm -f "$WS/.oe/.supervisor-rename-$SUP.json"
  ( . "$PROJECT_DIR/lib/supervisor-dir.sh"
    oe_supervisor_rename_journal create "$WS" "$SUP" "$(jq -cn --arg l "$SUP" --arg p "$1" --arg b "$BOARD" \
      '{lease_id:$l, generation:1, nonce:"n16", pid:999999, started:"2026-11-08T10:00:00Z", old_name:"", new_name:"engine", board:$b, files:["START-HERE.md"], phase:$p}')" >/dev/null )
}
has_reg() { [ -f "$OE_DELEGATE_STATE_DIR/900__${1#%}.json" ] && echo yes || echo no; }
hold_bg() { # <ready のファイル> — SUP の記録の横のロックを別のプロセスで持つ（30秒）
  bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_hold "$2" "$3" 0 || exit 9; : > "$4"; exec sleep 30' _ "$PROJECT_DIR" "$WS" "$SUP" "$1" &
  HOLDER=$!
  for _ in $(seq 1 50); do [ -e "$1" ] && break; sleep 0.1; done
}
setup rn-stop; kill_pid 101
jset copying
BEFORE="$(cat "$BOARD")"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "T-16 stopped: exit 1" "1" "$RC"
ck "T-16 stopped: binding は自分に更新する（同じ会話で付け替えをもう一度実行できる）" "201" "$(lease_pid "$SUP")"
ck "T-16 stopped: 席の宣言は書き換えない" "$BEFORE" "$(cat "$BOARD")"
ck "T-16 stopped: 登記は書かない" "no" "$(has_reg %2)"
ckc "T-16 stopped: 途中で止まった付け替えを出す" "$OUT" "統括の名前の付け替え（名前なし から engine へ）が途中で止まっています（lease ${SUP}・段 copying）"
ckc "T-16 stopped: 戻すか終えるコマンドを出す" "$OUT" "oe register rename --name engine --board ${BOARD} を実行すると"
ckc "T-16 stopped: そのあと出たパスの席の宣言でもう一度実行するよう出す" "$OUT" "出たパスの席の宣言を --board に渡して oe recover をもう一度実行します"
ckc "T-16 stopped: 済んでいない工程に rename を入れる" "$OUT" "board と registry（統括の名前の付け替えが途中なので書かない）"
three_sections "T-16 stopped"
jset committed
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "T-16 committed も止まる（exit 1・席の宣言は書き換えない）" "1:same" "$RC:$([ "$BEFORE" = "$(cat "$BOARD")" ] && echo same || echo changed)"
ck "T-16: 記録は消さない（付け替えの verb が戻すか終える）" "yes" "$([ -f "$WS/.oe/.supervisor-rename-$SUP.json" ] && echo yes || echo no)"

setup rn-run; kill_pid 101
jset copying
hold_bg "$_TMP_DIR/rn-run.ready"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "T-16 running: exit 1" "1" "$RC"
ck "T-16 running: binding を更新しない" "101" "$(lease_pid "$SUP")"
ck "T-16 running: 登記は書かない" "no" "$(has_reg %2)"
ckc "T-16 running: 走っていると出す" "$OUT" "統括の名前の付け替えが走っています（lease ${SUP}"
ckc "T-16 running: 何も書いていないと出す" "$OUT" "何も書いていません（binding も更新していません）"
ckc "T-16 running: 記録の pid が死んでいれば、ロックを持つプロセスを探すコマンドを出す" "$OUT" "lsof $WS/.oe/.supervisor-rename-$SUP.lock"
rm -f "$WS/.oe/.supervisor-rename-$SUP.json"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "T-16 running: 記録がまだ無くても、ロックをほかが持っていれば止まる" "1:101" "$RC:$(lease_pid "$SUP")"
kill "$HOLDER" 2>/dev/null || true; wait "$HOLDER" 2>/dev/null || true
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "T-16 running: ロックが外れて記録も無ければ、いつもの復帰に戻る" "0:201" "$RC:$(lease_pid "$SUP")"

setup rn-unk; kill_pid 101
printf 'not json' > "$WS/.oe/.supervisor-rename-$SUP.json"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "T-16 unknown: 読めない記録では exit 1 で binding を更新しない" "1:101" "$RC:$(lease_pid "$SUP")"
ckc "T-16 unknown: 記録を確かめるコマンドを出す" "$OUT" "jq . $WS/.oe/.supervisor-rename-$SUP.json"

setup rn-closed; kill_pid 101
jset closed
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "T-16 closed: 止まらない（exit 0）" "0" "$RC"
ckc "T-16 closed: 表示の反映が済んでいないと診断を出す" "$OUT" "診断: 統括の名前の付け替え（名前なし から engine へ）のあと、表示の反映（セッション名と登記の label）が済んでいません"
ckc "T-16 closed: 席の宣言は書き換える" "$(cat "$BOARD")" "現統括: \`%2\`"

setup rn-moved; kill_pid 101
jq '.supervisor_name = "engine"' "$OE_LEASE_DIR/$SUP.json" > "$OE_LEASE_DIR/$SUP.json.tmp" && mv "$OE_LEASE_DIR/$SUP.json.tmp" "$OE_LEASE_DIR/$SUP.json"
( . "$PROJECT_DIR/lib/supervisor-dir.sh"
  oe_supervisor_closed_write "$WS/.oe" "$(jq -cn --arg l "$SUP" '{new_name:"engine", lease_id:$l, closed:["START-HERE.md"]}')" )
WSP="$(cd -P "$WS" && pwd -P)"; NB="$WSP/.oe/supervisors/engine/START-HERE.md"
BEFORE="$(cat "$BOARD")"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ck "T-16 moved: 閉じた置き場の席の宣言は書き換えない" "$BEFORE" "$(cat "$BOARD")"
ckc "T-16 moved: 新しい席の宣言のパスを出す" "$OUT" "board（${BOARD}）は、統括の名前の付け替えで移りました。新しい席の宣言は ${NB} です。"
ckc "T-16 moved: 新しいパスでもう一度実行するよう出す" "$OUT" "oe recover --board ${NB} をもう一度実行します"
ck "T-16 moved: exit 1（済んでいない工程が残る）" "1" "$RC"
rm -f "$BOARD"
run as_sup "$VERB" -w "$WS" --board "$BOARD"
ckc "T-16 moved: 古いパスが無くても、新しいパスを出す" "$OUT" "新しい席の宣言は ${NB} です。"
ck "T-16 moved: 古いパスに席の宣言を作り直さない" "no" "$([ -e "$BOARD" ] && echo yes || echo no)"
mkdir -p "$(dirname "$NB")"; printf '%s\n' "# board" "- 現統括: \`%1\`（統括23代目・鮮度: 2026-11-07）" "本文" > "$NB"
run as_sup "$VERB" -w "$WS" --board "$NB"
ck "T-16 moved: 新しい席の宣言を渡せば通る" "0" "$RC"
ckc "T-16 moved: 新しい席の宣言を書き換える" "$(cat "$NB")" "現統括: \`%2\`"

echo "=== 本物に届く経路が無い ==="
ck "偽の ps と tmux が呼ばれた" "1" "$([ -s "$CALLS" ] && echo 1 || echo 0)"
if [ -n "$REAL_HOME" ]; then
  ck "本物の置き場は書いていない" "ok" "$(find "$REAL_HOME/.claude/state/oe-lease" "$REAL_HOME/.claude/state/oe-delegate" "$REAL_HOME/.claude/state/oe-events.jsonl" -newer "$START_MARK" 2>/dev/null | grep -c . | sed 's/^0$/ok/')"
fi

if [ "${OE_TEST_VIA_ENTRY:-}" = "1" ]; then
  echo "=== oe 経由で呼んだ（#605 の T-9） ==="
  ck "verb を oe 経由で呼んだ回数が0でない" "1" "$([ "$(via_entry_count "$_TMP_DIR")" -gt 0 ] && echo 1 || echo 0)"
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
