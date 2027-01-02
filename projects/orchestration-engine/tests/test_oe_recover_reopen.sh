#!/usr/bin/env bash
# setup() が置き場を export してから lib を ( … ) の中で読む。外へ漏らさないのが意図した動きである（test_oe_recover.sh と同じ）。
# SC2016 は、展開されないことを確かめるために一重引用符で渡す文字列である。
# shellcheck disable=SC2016,SC2030,SC2031
set -uo pipefail

# test_oe_recover_reopen.sh — 落ちた委譲の子を、同じ会話で開き直す（#820・bin/oe-recover の hint の候補と reopen）の検証
#
#   H-*  hint は、会話の ID が lease に無い Claude Code の子について、拍動の記録から1つに決まるときだけ1行を出す
#   D-1  oe-delegate で起こした子の lease から、hint --all が1行を出す（書面の受け入れ基準）
#   R-*  reopen は、条件がそろったときだけペインを1つ作り、子が自分で復帰を終えるまで待つ。何度実行しても二重に起こさない
#
# ps・tmux・kill は偽物に差し替える。子の復帰は、本物の oe-recover を偽の環境で裏から動かして再現する。
# 本物の ~/.claude/state/ と本物の tmux に届かないことを最後に確かめる（negative knowledge 01M5T897YCWY13GFTADD3136EC）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
VERB="$PROJECT_DIR/bin/oe-recover"
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"; _TMP_DIR="$(cd "$_TMP_DIR" && pwd -P)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
START_MARK="$_TMP_DIR/.start-mark"; : > "$START_MARK"
REAL_HOME="${HOME:-}"
export HOME="$_TMP_DIR/home"; mkdir -p "$HOME"
unset TMUX TMUX_PANE PARENT_TMUX_PANE CLAUDE_PID CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID OE_LEASE_ID OE_GENERATION OE_BOARD_FILE 2>/dev/null || true

FAKE="$_TMP_DIR/bin"; mkdir -p "$FAKE"
export PS_TABLE="$_TMP_DIR/ps.table"   # pid|lstart|comm|tty|tpgid|args
export PANES="$_TMP_DIR/panes"         # "%N /dev/ttysNNN"
export CALLS="$_TMP_DIR/calls" SPLITS="$_TMP_DIR/splits"; : > "$CALLS"; : > "$SPLITS"
cat > "$FAKE/ps" <<'X'
#!/usr/bin/env bash
echo "fake-ps $*" >> "$CALLS"
[ -z "${FAKE_PS_FAIL:-}" ] || exit 2
mode=""; pid=""; tty=""
while [ $# -gt 0 ]; do case "$1" in -o) mode="$2"; shift 2 ;; -p) pid="$2"; shift 2 ;; -t) tty="$2"; shift 2 ;; *) shift ;; esac; done
[ -z "$tty" ] || { awk -F'|' -v t="$tty" '$4==t {print $1" "$5}' "$PS_TABLE"; exit 0; }
if [ "$mode" = "pid=,args=" ]; then
  [ -z "${FAKE_PS_ARGS_FAIL:-}" ] || exit 1
  awk -F'|' '{print $1" "($6 == "" ? $3 : $6)}' "$PS_TABLE"; exit 0
fi
[ "$mode" != "ppid=" ] || { echo "${FAKE_CALLER:-201}"; exit 0; }   # 実行した人をたどる問い合わせ。既定では統括（201）
row="$(awk -F'|' -v p="$pid" '$1==p' "$PS_TABLE")"; [ -n "$row" ] || exit 1
case "$mode" in lstart=) f=2 ;; comm=) f=3 ;; tty=) f=4 ;; *) f=1 ;; esac
printf '%s\n' "$row" | cut -d'|' -f"$f"
X
cat > "$FAKE/tmux" <<'X'
#!/usr/bin/env bash
echo "fake-tmux $*" >> "$CALLS"
case "${1:-}" in
  list-panes) case "$*" in *'#{pid}'*) awk '{print $1" 900"}' "$PANES" ;; *pane_tty*) cat "$PANES" ;; *) cut -d' ' -f1 "$PANES" ;; esac ;;
  display-message) echo 900 ;;
  split-window)
    [ -z "${FAKE_SPLIT_FAIL:-}" ] || { echo "no space for new pane" >&2; exit 1; }
    n=$(( $(wc -l < "$SPLITS") + 9 )); t=""; c=""
    while [ $# -gt 1 ]; do case "$1" in -t) t="$2"; shift 2 ;; -c) c="$2"; shift 2 ;; -F) shift 2 ;; *) shift ;; esac; done
    printf '%s\t%s\t%s\n' "$t" "$c" "$1" >> "$SPLITS"
    if [ -z "${FAKE_SPLIT_DIES:-}" ]; then
      printf '%s\n' "%$n /dev/ttys00$n" >> "$PANES"
      # FAKE_SPLIT_SLOW: claude がまだ起動していないペイン（起動の1行を引数に持つシェルだけがいる）
      printf '%s\n' "90$n|Fri Dec 25 10:00:0$((n % 10)) 2026|${FAKE_SPLIT_SLOW:-claude}|ttys00$n|90$n|${FAKE_SPLIT_SLOW:+$FAKE_SPLIT_SLOW -c }$1" >> "$PS_TABLE"
    fi
    [ -z "${FAKE_CHILD:-}" ] || { FAKE_PANE="%$n" FAKE_PID="90$n" bash "$FAKE_CHILD" >/dev/null 2>&1 & }
    echo "%$n" ;;
esac
exit 0
X
cat > "$FAKE/kill" <<'X'
#!/usr/bin/env bash
awk -F'|' -v p="${2:-}" '$1==p {f=1} END {exit f?0:1}' "$PS_TABLE" && exit 0
echo "kill: (${2:-}) - No such process" >&2; exit 1
X
printf '#!/usr/bin/env bash\necho "本物の claude は起こさない" >&2; exit 97\n' > "$FAKE/claude"
chmod +x "$FAKE"/*
PATH="$(printf '%s' "$PATH" | tr ':' '\n' | grep -v "^${REAL_HOME}/bin\$" | paste -sd: -)"; export PATH="$FAKE:$PATH"
export OE_TPI_PS="$FAKE/ps" OE_TPI_TMUX="$FAKE/tmux" OE_TPI_KILL="$FAKE/kill"
export OE_RECOVER_TREE="$_TMP_DIR/no-tree" OE_RECOVER_LOCK_RETRY=20
export OE_RECOVER_REOPEN_WAIT_SEC=1 OE_RECOVER_REOPEN_POLL_SEC=1 OE_RECOVER_REOPEN_START_SEC=2

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { case "$2" in *"$3"*) echo "  PASS: $1"; PASS=$((PASS+1)) ;; *) echo "  FAIL: $1 (missing=[$3])"; FAIL=$((FAIL+1)); [ -z "${OE_TEST_DUMP:-}" ] || printf '%s\n' "$2" ;; esac; }
nck() { case "$2" in *"$3"*) echo "  FAIL: $1 (unexpected=[$3])"; FAIL=$((FAIL+1)) ;; *) echo "  PASS: $1"; PASS=$((PASS+1)) ;; esac; }

S1='Fri Dec 25 08:00:00 2026'; S2='Fri Dec 25 09:00:00 2026'
NOW="$(date +%s)"

# 落ちたあとの場面を作る。統括（pid 201・%2・sid-sup）は開き直して戻っている。子（前は pid 301）と孫（前は pid 351）は落ちていて、
# 子の lease には会話の ID が無い（oe-delegate で起こした Claude Code の子の、いまの形）。tmux サーバの pid は 900（落ちる前は 800）。
# lease を作るのは最初の1回だけで、2回目からは写しを戻す（1回の作成に約1秒かかる）。
D="$_TMP_DIR/case"; WS="$D/ws"; CWS="$D/cws"
export OE_LEASE_DIR="$D/lease" OE_HEARTBEAT_DIR="$D/hb" OE_DELEGATE_STATE_DIR="$D/reg" OE_EVENT_DIR="$D/ev" OE_TRANSCRIPT_DIR="$D/tr"
setup() {
  : > "$SPLITS"; unset FAKE_CHILD
  printf '%s\n' "201|$S2|claude|ttys002|201|claude --resume sid-sup" "900|$S2|tmux|??|0|tmux" > "$PS_TABLE"
  printf '%s\n' "%2 /dev/ttys002" > "$PANES"
  rm -rf "$D"
  if [ ! -d "$_TMP_DIR/template" ]; then
    mkdir -p "$WS/.oe" "$CWS/.oe" "$D/gws" "$OE_HEARTBEAT_DIR" "$OE_DELEGATE_STATE_DIR" "$OE_EVENT_DIR" "$OE_TRANSCRIPT_DIR/proj"
    (
      # shellcheck source=../lib/lease.sh
      . "$PROJECT_DIR/lib/lease.sh"
      SUP="$(oe_lease_create supervisor cockpit "$WS" "")"; oe_lease_claim "$SUP" 0 201 "$S2" claude sid-sup
      CH="$(oe_lease_create delegation '#9 child' "$CWS" "$SUP" 1 claude)"; oe_lease_bind "$CH" 0 301 "$S1" claude
      GC="$(oe_lease_create delegation '#10 grand' "$D/gws" "$CH" 1 claude)"; oe_lease_bind "$GC" 0 351 "$S1" claude
      printf '%s %s %s\n' "$SUP" "$CH" "$GC" > "$D/ids"
    )
    read -r SUP CH GC < "$D/ids"
    beat sid-sup %2 5 900 "$SUP" 1
    beat sid-child %3 600 800 "$CH" 1; talk sid-child
    beat sid-grand %5 600 800 "$GC" 1; talk sid-grand
    jq -cn --argjson ts "$((NOW - 9000))" --arg l "$CH" '{ts:$ts,context_pct:0,pane:"%3",server_pid:"800",model:{},lease_id:$l,generation:1,floor:true}' > "$OE_HEARTBEAT_DIR/$CH.json"
    cp -R "$D" "$_TMP_DIR/template"
  else
    cp -R "$_TMP_DIR/template" "$D"
  fi
  export OE_LEASE_ID="$SUP" OE_GENERATION=1
}
beat() { # <sid> <pane> <age> <server> [<lease_id> <generation>]
  jq -cn --argjson ts "$(( $(date +%s) - $3 ))" --arg p "$2" --arg s "$4" --arg l "${5:-}" --argjson g "${6:-0}" \
    '{ts:$ts, context_pct:10, pane:$p, server_pid:$s, model:{}} + (if $l == "" then {} else {lease_id:$l, generation:$g} end)' > "$OE_HEARTBEAT_DIR/$1.json"
}
talk() { : > "$OE_TRANSCRIPT_DIR/proj/$1.jsonl"; }
register() { jq -c --arg s "$2" '.generations[0].session_ids = [$s]' "$OE_LEASE_DIR/$1.json" > "$D/t" && mv "$D/t" "$OE_LEASE_DIR/$1.json"; }
snap() { find "$D" -type f ! -name '*.lock' -exec shasum {} + | sort; }
hint() { OUT="$(env -u OE_LEASE_ID -u OE_GENERATION "$VERB" hint -w "$WS" --all 2>&1)"; RC=$?; }
# 子の節だけを取り出す（見出しの行から、次の見出しの前まで）
child_block() { printf '%s\n' "$OUT" | awk -v l="lease $1" '/^\[[0-9]+\]/ {on = index($0, l) > 0} on'; }
reopen() { OUT="$(env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-sup "$VERB" reopen "$@" 2>&1)"; RC=$?; [ -z "${OE_TEST_DUMP:-}" ] || printf '%s\n' "$OUT"; }
splits() { wc -l < "$SPLITS" | tr -d ' '; }
binding() { jq -r '.generations[0] | "\(.binding.pid // "none")/\((.session_ids // []) | join(","))"' "$OE_LEASE_DIR/$1.json"; }

LINE='claude --resume sid-child'
echo "=== H-1 拍動の記録が1つなら、その ID で1行を出す ==="
setup; B="$(snap)"; hint; CB="$(child_block "$CH")"
ck  "終了コードは 0" 0 "$RC"
ckc "子の1行を出す" "$CB" "cd ${CWS} && OE_LEASE_ID=${CH} OE_GENERATION=1 ${LINE}"
ckc "統括の .oe を --add-dir で渡す" "$CB" "${LINE} --add-dir '${WS}/.oe'"
ckc "登録済みでなく候補だと書く" "$CB" "拍動の記録から引いた候補"
ckc "統括なら reopen で開き直せると書く" "$CB" "oe recover reopen ${CH}"
ckc "孫の1行も出す" "$(child_block "$GC")" "claude --resume sid-grand --add-dir '${CWS}/.oe'"
ck  "何も書いていない" "$B" "$(snap)"

setup; FAKE_PS_ARGS_FAIL=1 hint; CB="$(child_block "$CH")"
ckc "もう開いているかを確かめられなければ、1行に注意を添える" "$CB" "もう開いているかを確かめられませんでした"; ckc "1行は出す" "$CB" "$LINE"
setup; mv "$OE_TRANSCRIPT_DIR/proj/sid-child.jsonl" "$OE_TRANSCRIPT_DIR/"; hint; ckc "置き場の直下の会話の記録も見る" "$(child_block "$CH")" "$LINE"

echo "=== H-2 決められないときは、理由を出して1行を出さない ==="
no_line() { hint; CB="$(child_block "$CH")"; ck "$1: 終了コードは 0" 0 "$RC"; nck "$1: 1行を出さない" "$CB" "OE_LEASE_ID=${CH}"; ckc "$1: 理由" "$CB" "$2"; ckc "$1: 次の手順" "$CB" "oe recover --lease ${CH}"; }
setup; rm "$OE_HEARTBEAT_DIR/sid-child.json"; no_line "floor の記録だけ" "拍動の記録に、この子の会話がありません"
setup; beat sid-child2 %3 300 800 "$CH" 1; talk sid-child2; no_line "2つある" "拍動の記録に、この子の会話が2つ以上あります"
setup; beat sid-child %3 600 800 "$CH" 2; no_line "世代が違う" "拍動の記録に、この子の会話がありません"
setup; rm "$OE_TRANSCRIPT_DIR/proj/sid-child.jsonl"; no_line "会話の記録が無い" "会話の記録（sid-child.jsonl）が見つかりません"
setup; rm -rf "$OE_HEARTBEAT_DIR"; no_line "拍動の置き場が無い" "拍動の記録を読めません"

echo "=== H-3 当てるのは Claude Code の委譲の lease だけ ==="
setup; register "$CH" sid-reg; hint; CB="$(child_block "$CH")"
ckc "登録済みの ID があれば、それを使う" "$CB" "claude --resume sid-reg"; nck "候補とは書かない" "$CB" "候補"
( . "$PROJECT_DIR/lib/lease.sh"
  A="$(oe_lease_create supervisor nosid "$WS" "")"; oe_lease_bind "$A" 0 101 "$S1" claude
  C="$(oe_lease_create delegation '#11 codex' "$CWS" "$SUP" 1 codex)"; oe_lease_bind "$C" 0 102 "$S1" codex; echo "$A $C" > "$D/extra" )
read -r NS CX < "$D/extra"; beat sid-nosid %1 600 800 "$NS" 1; talk sid-nosid; beat sid-cx %4 600 800 "$CX" 1; talk sid-cx; hint
nck "統括の lease には当てない" "$OUT" "claude --resume sid-nosid"; ckc "統括には owner に確かめてもらう1行を出す" "$(child_block "$NS")" "--owner-confirmed"
nck "Codex の lease には当てない" "$OUT" "sid-cx"
setup; printf '{"ts":1,' > "$OE_HEARTBEAT_DIR/sid-c.json"; hint   # 名前の順で sid-child の直前に並ぶ・改行で終わらない
ckc "壊れた記録があっても、次に並ぶ子の1行は出る" "$(child_block "$CH")" "claude --resume sid-child"
jq . "$OE_HEARTBEAT_DIR/sid-child.json" > "$D/t"; mv "$D/t" "$OE_HEARTBEAT_DIR/sid-child.json"; hint
ckc "複数行の JSON も読む" "$(child_block "$CH")" "claude --resume sid-child"
if [ "$(id -u)" -ne 0 ]; then setup; chmod 000 "$OE_HEARTBEAT_DIR/sid-sup.json"; no_line "読めない記録がある" "拍動の記録を読めません"; chmod 600 "$OE_HEARTBEAT_DIR/sid-sup.json"; fi
setup; register "$CH" 'x$(id)'; no_line "登録された ID の形が壊れている" "ID の形が壊れています"
setup; printf '%s\n' "701|$S2|claude|ttys007|701|claude --resume sid-child" >> "$PS_TABLE"; printf '%s\n' "%7 /dev/ttys007" >> "$PANES"; hint; CB="$(child_block "$CH")"
nck "もう開いている会話には、開き直しの1行を出さない" "$CB" "claude --resume sid-child"; ckc "開いている場所を出す" "$CB" "もう開いています（%7・pid 701）"
setup; hint; HB_READS="$(grep -c . "$CALLS")"; ck "偽の ps と tmux を通っている" 1 "$([ "$HB_READS" -gt 0 ] && echo 1 || echo 0)"

echo "=== D-1 oe-delegate で起こした子の lease から1行が出る ==="
setup; printf '# brief\n' > "$WS/.oe/brief-9.md"
DOUT="$(env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-sup OE_DELEGATE_WAIT_SEC=0 \
  "$PROJECT_DIR/bin/oe-delegate" --label '#12 made' --workspace "$CWS" --brief "$WS/.oe/brief-9.md" 2>&1)"; DRC=$?
[ "$DRC" -eq 0 ] || printf '%s\n' "$DOUT"
MADE="$(for f in "$OE_LEASE_DIR"/*.json; do jq -r 'select(.label=="#12 made") | .lease_id' "$f"; done)"
ck "lease ができ、会話の ID は入っていない" "909/" "$(binding "$MADE")"
beat sid-made %9 5 900 "$MADE" 1; talk sid-made; grep -v '^909|' "$PS_TABLE" > "$D/t"; mv "$D/t" "$PS_TABLE"
hint   # 拍動は5秒前で、tmux サーバは生きている（子だけが落ちた直後）
ckc "落ちたあと、hint --all が1行を出す" "$(child_block "$MADE")" "OE_LEASE_ID=${MADE} OE_GENERATION=1 claude --resume sid-made --add-dir '${WS}/.oe'"

# 子の役: 起きたペインの中で、本物の oe-recover を動かす
cat > "$_TMP_DIR/child.sh" <<'X'
sleep 0.3
# 本物の statusLine と同じく、新しいペインの拍動を先に書く
jq -cn --argjson ts "$(date +%s)" --arg p "$FAKE_PANE" --arg l "$FAKE_CH" '{ts:$ts,context_pct:10,pane:$p,server_pid:"900",model:{},lease_id:$l,generation:1}' \
  > "$OE_HEARTBEAT_DIR/${FAKE_CHILD_SID:-sid-child}.json"
env TMUX="/tmp/fake-sock,900,0" TMUX_PANE="$FAKE_PANE" CLAUDE_PID="$FAKE_PID" CLAUDE_CODE_SESSION_ID="${FAKE_CHILD_SID:-sid-child}" \
  OE_LEASE_ID="$FAKE_CH" OE_GENERATION=1 "$FAKE_VERB" -w "$FAKE_CWS" > "$FAKE_D/child.out" 2>&1
echo "$?" > "$FAKE_D/child.done"
X
with_child() { export FAKE_CHILD="$_TMP_DIR/child.sh" FAKE_CH="$CH" FAKE_VERB="$VERB" FAKE_CWS="$CWS" FAKE_D="$D"; }
wait_child() { local i=0; while [ ! -e "$D/child.done" ] && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i+1)); done; }

echo "=== R-1 落ちた子を開き直し、子が自分で復帰するまで待つ ==="
setup; with_child; rm "$OE_LEASE_DIR/$GC.json"; OE_RECOVER_REOPEN_WAIT_SEC=20 reopen "$CH"; wait_child
ck "exit 0" 0 "$RC"; ck "ペインを1つ作る" 1 "$(splits)"; ck "binding と ID は、子が自分で書いた" "909/sid-child" "$(binding "$CH")"
ckc "子には、子に向けた次の手順を出す" "$(cat "$D/child.out")" "落ちる前の作業の続きに戻ります。親への報告は"
nck "統括向けの文は出さない" "$(cat "$D/child.out")" "判断ボードと引き継ぎの文書"
ck "前の binding は rebinds に残る" 301 "$(jq -r '.generations[0].rebinds[0].pid' "$OE_LEASE_DIR/$CH.json")"
IFS=$'\t' read -r ST SC SCMD < "$SPLITS"
ck "自分のペインを分割する" "%2" "$ST"; ck "子の作業ディレクトリで開く" "$CWS" "$SC"
case "$SCMD" in "exec env "*) ck "exec で起こす" 1 1 ;; *) ck "exec で起こす" 1 "0: $SCMD" ;; esac
# 文字列では比べず、シェルで評価して claude に届く環境と引数を比べる
mkdir "$D/argv"
cat > "$D/argv/claude" <<'X'
#!/usr/bin/env bash
printf 'lease=%s gen=%s\n' "$OE_LEASE_ID" "$OE_GENERATION"; printf '[%s]\n' "$@"
X
chmod +x "$D/argv/claude"; GOT="$(PATH="$D/argv:$PATH" bash -c "$SCMD" 2>&1)"
ckc "lease と世代を環境で渡す" "$GOT" "lease=${CH} gen=1"
ck "引数は --resume・ID・指示・--add-dir・置き場の5つ" "5/[--resume]/[sid-child]/[--add-dir]/[${WS}/.oe]" "$(printf '%s\n' "$GOT" | awk 'NR>1 {a[++n]=$0} END {print n"/"a[1]"/"a[2]"/"a[4]"/"a[5]}')"
ckc "指示は oe recover を名指しする" "$GOT" "oe recover -w '${CWS}'"
ckc "ペインと ID を出す" "$OUT" "%9"; ckc "ID を出す" "$OUT" "sid-child"
echo "--- 実行し直しても、ペインは増えない"
reopen "$CH"; ck "もう一度で exit 0" 0 "$RC"; ck "ペインは増えない" 1 "$(splits)"; ckc "動いていると出す" "$OUT" "動いています"

echo "=== R-2 子の復帰が間に合わなければ exit 1。実行し直すと続きから確かめる ==="
setup; reopen "$CH"; ck "exit 1" 1 "$RC"; ck "ペインは1つ" 1 "$(splits)"; ck "lease は変わらない" "301/" "$(binding "$CH")"
ckc "もう一度実行すればよいと出す" "$OUT" "oe recover reopen ${CH}"; ckc "ペインを出す" "$OUT" "%9"
reopen "$CH"; ck "まだなら、また exit 1" 1 "$RC"; ck "二重に起こさない" 1 "$(splits)"
with_child; FAKE_PANE=%9 FAKE_PID=909 bash "$FAKE_CHILD" & OE_RECOVER_REOPEN_WAIT_SEC=20 reopen "$CH"; wait
ck "子が戻れば exit 0" 0 "$RC"; ck "ペインは1つのまま" 1 "$(splits)"; ck "同じ会話が登録された" "909/sid-child" "$(binding "$CH")"

echo "=== R-3 同時に2つ実行しても、ペインは1つ ==="
setup; with_child
( OE_RECOVER_REOPEN_WAIT_SEC=20 reopen "$CH"; echo "$RC" > "$D/rc1" ) & ( OE_RECOVER_REOPEN_WAIT_SEC=20 reopen "$CH"; echo "$RC" > "$D/rc2" ) & wait
ck "ペインは1つ" 1 "$(splits)"; ck "どちらも、子が戻ったのを見て exit 0" "0 0" "$(cat "$D/rc1") $(cat "$D/rc2")"
echo "--- claude の起動が遅く、最初の reopen が待ちきれなくても、次の reopen はペインを増やさない"
setup; export FAKE_SPLIT_SLOW=bash; OE_RECOVER_REOPEN_START_SEC=1 reopen "$CH"; ck "1回目は exit 1" 1 "$RC"; ck "ペインは1つ" 1 "$(splits)"
reopen "$CH"; ck "2回目も exit 1" 1 "$RC"; ck "ペインは増えない" 1 "$(splits)"; unset FAKE_SPLIT_SLOW

echo "=== R-4 条件に合わなければ exit 10 で、何も変えない ==="
refuse() { local b; b="$(snap)"; reopen "${2:-$CH}"; ck "$1: exit 10" 10 "$RC"; ckc "$1: 理由" "$OUT" "$3"; ck "$1: ペインを作らない" 0 "$(splits)"; ck "$1: 記録は変わらない" "$b" "$(snap)"; ckc "$1: 次にやること" "$OUT" "--- 次にやること ---"; }
setup; refuse "孫（直接の親でない）" "$GC" "直接の親ではありません"
setup; refuse "統括の lease" "$SUP" "委譲の lease ではない"
setup; FAKE_CALLER=1 refuse "本人から実行されていない" "$CH" "確かめられない"
setup; export OE_LEASE_ID="$GC"; refuse "親でない" "$CH" "確かめられない"
setup; jq -c '.state="closed" | .closed_at="2026-12-25T00:00:00Z"' "$OE_LEASE_DIR/$CH.json" > "$D/t"; mv "$D/t" "$OE_LEASE_DIR/$CH.json"; refuse "閉じている" "$CH" "閉じています"
setup; jq -c '.agent="codex"' "$OE_LEASE_DIR/$CH.json" > "$D/t"; mv "$D/t" "$OE_LEASE_DIR/$CH.json"; refuse "Codex の子" "$CH" "Codex"
ckc "Codex の子: hint の1行を案内する" "$OUT" "oe recover hint --all"
setup; jq -c '.generations[0].binding=null' "$OE_LEASE_DIR/$CH.json" > "$D/t"; mv "$D/t" "$OE_LEASE_DIR/$CH.json"; refuse "binding が無い" "$CH" "生きているかを確かめられません"
setup; rm "$OE_HEARTBEAT_DIR/sid-child.json"; refuse "候補が無い" "$CH" "拍動の記録に、この子の会話がありません"
setup; beat sid-child2 %3 300 800 "$CH" 1; talk sid-child2; refuse "候補が2つ" "$CH" "2つ以上あります"
setup; rm "$OE_TRANSCRIPT_DIR/proj/sid-child.jsonl"; refuse "会話の記録が無い" "$CH" "sid-child.jsonl"
setup; register "$CH" sid-old; talk sid-old; beat sid-old %3 900 800 "$CH" 1; refuse "登録済みより新しい会話がある" "$CH" "より新しい別の会話"
setup; FAKE_PS_ARGS_FAIL=1 refuse "プロセスの一覧を読めない" "$CH" "もう開いているかを確かめられません"
setup; rm -rf "$CWS"; refuse "作業ディレクトリが無い" "$CH" "作業ディレクトリ"
setup; FAKE_SPLIT_FAIL=1 refuse "ペインを作れない" "$CH" "ペインを作れませんでした"
setup; mkdir "$OE_LEASE_DIR/$CH.json.recover.lock"; echo "$$" > "$OE_LEASE_DIR/$CH.json.recover.lock/pid"; OE_RECOVER_LOCK_RETRY=2 refuse "ほかで走っている" "$CH" "ほかで走っています"

echo "=== R-5 人が先に開いた会話を見つけ、二重に開かない ==="
opened() { printf '%s\n' "%7 /dev/ttys007" >> "$PANES"; printf '%s\n' "701|$S2|${1:-claude}|ttys007|701|${1:-claude} -r" >> "$PS_TABLE"; }
setup; register "$CH" sid-child; opened; beat sid-child %7 5 900; reopen "$CH"
ck "一覧から開かれている: exit 1" 1 "$RC"; ck "ペインを作らない" 0 "$(splits)"; ckc "開いているペインを出す" "$OUT" "%7"; ckc "その会話に lease を渡す1行を出す" "$OUT" "oe recover --lease ${CH}"
setup; register "$CH" sid-child; opened; beat sid-child %7 500 900; beat sid-other %7 5 900; reopen "$CH"
ck "そのペインが別の会話に替わっていれば、開き直す" 1 "$(splits)"
setup; register "$CH" sid-child; opened bash; beat sid-child %7 500 900; reopen "$CH"; ck "claude が終わっていれば、開き直す" 1 "$(splits)"
setup; register "$CH" sid-child; beat sid-child - 5 ""; refuse "tmux の外で動いている" "$CH" "ほかの場所"
setup; register "$CH" sid-child; beat sid-child %3 5 800; reopen "$CH"; ck "落ちたサーバの直前の拍動なら、開き直す" 1 "$(splits)"
setup; register "$CH" sid-child; printf '%s\n' "777|$S2|tmux|??|0|tmux new-session claude --resume sid-child" >> "$PS_TABLE"; reopen "$CH"; ck "tmux サーバの引数は、開いている会話と数えない" 1 "$(splits)"
setup; register "$CH" sid-child; beat sid-child - 500 ""; reopen "$CH"; ck "tmux の外の古い拍動なら、開き直す" 1 "$(splits)"

echo "=== R-6 開いたペインがすぐ閉じたら、待たずに止まる ==="
setup; FAKE_SPLIT_DIES=1 OE_RECOVER_REOPEN_WAIT_SEC=30 reopen "$CH"; ck "exit 1" 1 "$RC"; ckc "理由" "$OUT" "閉じました"; ck "lease は変わらない" "301/" "$(binding "$CH")"
ckc "先に統括がもう一度実行し、また閉じたら owner がエラーを見る" "$(printf '%s' "$OUT" | tr '\n' ' ')" "統括が oe recover reopen ${CH} をもう一度実行します。"; ckc "owner はそのあと" "$OUT" "また同じように閉じるなら、owner が"

echo "=== R-7 別の会話が登録されたら、成功にしない ==="
setup; with_child; FAKE_CHILD_SID=sid-else OE_RECOVER_REOPEN_WAIT_SEC=4 reopen "$CH"; wait_child
ck "exit 1" 1 "$RC"; ckc "理由" "$OUT" "同じ会話"
reopen "$CH"; ck "もう一度実行しても exit 0 にしない" 1 "$RC"; ckc "別の会話があると出す" "$OUT" "sid-child"; ck "ペインは増えない" 1 "$(splits)"
setup; jq -c '.generations[0].binding.pid=201 | .generations[0].binding.started="'"$S2"'"' "$OE_LEASE_DIR/$CH.json" > "$D/t"; mv "$D/t" "$OE_LEASE_DIR/$CH.json"; reopen "$CH"
ck "一度も落ちていない子（ID は未登録）: exit 0" 0 "$RC"; ck "ペインを作らない" 0 "$(splits)"
setup; ( sleep 0.7; jq -c '.state="closed"' "$OE_LEASE_DIR/$CH.json" > "$D/t2"; mv "$D/t2" "$OE_LEASE_DIR/$CH.json" ) & OE_RECOVER_REOPEN_WAIT_SEC=8 reopen "$CH"; wait
ck "待つあいだに閉じた: exit 1" 1 "$RC"; ckc "理由" "$OUT" "閉じたか"

echo "=== R-8 作業ディレクトリが統括と同じなら --add-dir を付けない・呼び方の誤り ==="
setup; jq -c --arg w "$WS" '.workspace=$w' "$OE_LEASE_DIR/$CH.json" > "$D/t"; mv "$D/t" "$OE_LEASE_DIR/$CH.json"; reopen "$CH"
nck "--add-dir は無い" "$(cat "$SPLITS")" "--add-dir"
# 作業ディレクトリの名前に、シェルと tmux の両方で意味を持つ文字が入る場合
setup; ODD="$D/o'dd #S \$(x)"; mkdir "$ODD"; jq -c --arg w "$ODD" '.workspace=$w' "$OE_LEASE_DIR/$CH.json" > "$D/t"; mv "$D/t" "$OE_LEASE_DIR/$CH.json"; reopen "$CH"
IFS=$'\t' read -r ST SC SCMD < "$SPLITS"; ck "tmux に渡すパスの # を二重にする" "$D/o'dd ##S \$(x)" "$SC"
mkdir "$D/argv"; printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$3"\n' > "$D/argv/claude"; chmod +x "$D/argv/claude"
GOT="$(PATH="$D/argv:$PATH" bash -c "$SCMD" 2>&1)"; GOT="${GOT#*oe recover -w }"; GOT="${GOT%% を実行してください*}"; ck "子への指示のパスは、シェルで元のパスに戻る" "$ODD" "$(eval "printf %s $GOT")"
setup; reopen; ck "引数なし: exit 2" 2 "$RC"; reopen "$CH" extra; ck "引数が多い: exit 2" 2 "$RC"; reopen --all; ck "知らない指定: exit 2" 2 "$RC"
reopen 01ARZ3NDEKTSV4RRFFQ69G5FAV; ck "記録の無い lease: exit 2" 2 "$RC"
OUT="$(env -u TMUX -u TMUX_PANE "$VERB" reopen "$CH" 2>&1)"; ck "tmux の外: exit 2" 2 "$?"; ck "どれもペインを作らない" 0 "$(splits)"

echo "=== G-1 統括の oe recover は、落ちた子の開き直しを統括に案内する ==="
setup; OUT="$(env TMUX="/tmp/fake-sock,900,0" TMUX_PANE=%2 CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-sup "$VERB" -w "$WS" 2>&1)"
ckc "作業が残っている子だけの reopen を案内する" "$OUT" "が落ちていて、作業が残っていれば、その子を起こしたあなたが oe recover reopen ${CH}"; nck "owner に子の resume を頼まない" "$OUT" "owner が oe recover hint --all"

echo "=== 本物に届く経路が無い ==="
ck "偽の ps と tmux が呼ばれた" "1" "$(grep -q fake-ps "$CALLS" && grep -q fake-tmux "$CALLS" && echo 1 || echo 0)"
if [ -n "$REAL_HOME" ]; then
  ck "本物の置き場は、この試験の lease を持たない" "0" "$(find "$REAL_HOME/.claude/state/oe-lease" "$REAL_HOME/.claude/state/oe-heartbeat" \( -name "$CH*" -o -name 'sid-child*' -o -name 'sid-made*' \) 2>/dev/null | grep -c .)"
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
