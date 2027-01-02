#!/usr/bin/env bash
# shellcheck disable=SC2031  # lease_lib() が lib を読む subshell は OE_LEASE_DIR などの export 済みの値を変えない
set -euo pipefail

# test_handoff_take.sh — oe-handoff take / start と lib/seat.sh の検証（#390 PR-2）
#
# **実物には一切触れない。** board も登記も拍動も、すべて一時ディレクトリの fixture で、
# 外部 verb（oe-register / oe-selfcheck / oe-send / tmux / claude）は PATH でなく
# OE_HANDOFF_* のノブで stub に差し替える。稼働中の統括の席を動かさないための境界である。
#
# 見るもの:
#   (1) 席の書き換えが DJ-8 の不変条件を満たす（最後の marker より後ろで後継の pane が前任より先）
#   (2) 前提を満たさないときは **board を1バイトも書き換えない**（fail-closed）
#   (3) 何度実行しても同じ結果になる
#   (4) 途中で落ちたとき、何が済んで何が済んでいないかが出る
#   (5) start が起こすペインが登記の子にならず、PARENT_TMUX_PANE も渡らない
#   (6) kickoff が起動より後に出る

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# #726: launchctl は HOME に関係なく本物のユーザーの launchd を書き換えるので、この試験では偽物を渡す。
# 偽物は既定で何もせず終了コード1を返す（偽物を渡すファイルの一覧の正本は #726 の plan の DJ-3「試験の側のガード」）。
export OE_LAUNCHCTL="$PROJECT_DIR/tests/fixtures/fake-launchctl.sh"
OE_HANDOFF="$PROJECT_DIR/bin/oe-handoff"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
command -v perl >/dev/null 2>&1 || { echo "SKIP: perl required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# #577: lease の記録を本物の置き場へ書かない。セッションの CLAUDE_PID・session_id・lease の環境も外す
# （外さないと oe-register root などが本物の置き場に lease を作る）。
export OE_LEASE_DIR="${_TMP_DIR}/lease"
# #576: セッション名の要求も本物の置き場へ書かない
export OE_SESSION_TITLE_DIR="${_TMP_DIR}/session-title"
unset CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION 2>/dev/null || true
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
# #605 の T-9: OE_TEST_VIA_ENTRY=1 のときだけ、verb をbin/oe 経由の呼び出しに差し替える（既定では何も変えない）。
# shellcheck source=fixtures/via-entry.sh
. "$SCRIPT_DIR/fixtures/via-entry.sh"
# 下の [11b] は実物の oe-selfcheck を直に呼ぶ。既定の回でも oe 経由の回でも HOME を一時ディレクトリへ向け、
# 実物の oe-selfcheck が本物の ~/.claude を読む経路を残さない（#605 の設計SO の指摘 2・#611）。
export HOME="$_TMP_DIR/home"; mkdir -p "$HOME"
OE_HANDOFF="$(via_entry_verb "$OE_HANDOFF" "$_TMP_DIR")"

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if grep -qF -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
nck() { if grep -qF -- "$3" <<< "$2"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }

# --- 置き場（すべて一時） ---
HB="$_TMP_DIR/heartbeat"; REG="$_TMP_DIR/registry"; TR="$_TMP_DIR/transcripts"
EV="$_TMP_DIR/events";    WS="$_TMP_DIR/ws";        STUB="$_TMP_DIR/stub"
mkdir -p "$HB" "$REG" "$TR" "$EV" "$WS/.oe" "$STUB"
export OE_HEARTBEAT_DIR="$HB" OE_DELEGATE_STATE_DIR="$REG" OE_TRANSCRIPT_DIR="$TR"
export OE_EVENT_DIR="$EV" OE_HS_SERVER_PID="900"
NOW_EPOCH="$(date +%s)"; export OE_HS_NOW_EPOCH="$NOW_EPOCH"

# --- stub（外部 verb は実物を呼ばない） ---
CALL_LOG="$_TMP_DIR/calls.log"; : > "$CALL_LOG"
cat > "$STUB/register" <<EOF
#!/usr/bin/env bash
printf 'register %s\n' "\$*" >> "$CALL_LOG"
[ -f "$_TMP_DIR/register_fails" ] && exit 1
exit 0
EOF
# **足場の形は実物と同じにする。** 実物の oe-selfcheck --json は素の配列を返す。
# 以前ここは {"checks":[...]} という object を返していたが、そのキーは実物に1つも無く、
# stub が発明した形だった。そのため下の [11] は通り続け、**実物に対しては一度も
# 読めていなかった**（#390・予行で実測）。形が実物と一致することは [11b] で機械が見る。
cat > "$STUB/selfcheck" <<'EOF'
#!/usr/bin/env bash
printf '[{"check":"watchdog-freshness","verdict":"ok","detail":"最終走査は 100 秒前"}]\n'
exit 1
EOF
cat > "$STUB/send" <<EOF
#!/usr/bin/env bash
printf 'send %s\n' "\$*" >> "$CALL_LOG"
exit 0
EOF
# 偽の tmux は、呼ばれた引数をすべて TMUX_LOG に1行ずつ足す（[11b] で、実物の oe-selfcheck が PATH の偽物を
# 通ったことを確かめるため。#605 の実装SO の指摘 3）。CALL_LOG とは分ける（CALL_LOG の行を数える検査があるため）。
TMUX_LOG="$_TMP_DIR/tmux-calls.log"; : > "$TMUX_LOG"
cat > "$STUB/tmux" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TMUX_LOG"
if [ "\${1:-}" = "split-window" ]; then printf 'split %s\n' "\$*" >> "$CALL_LOG"; printf '%%77\n'; exit 0; fi
if [ "\${1:-}" = "list-panes" ]; then printf '%%10\n%%11\n%%12\n%%77\n'; exit 0; fi
exit 0
EOF
# #717: 常駐の見張りは PATH の launchctl list で読む（lib/handoff-state.sh の oe_hs_watchdogs。OE_LAUNCHCTL を通らない）。
# 本物の launchd を読まないよう、失敗するだけの偽物を置く
printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB/launchctl"
chmod +x "$STUB"/*
export OE_HANDOFF_REGISTER="$STUB/register" OE_HANDOFF_SELFCHECK="$STUB/selfcheck"
export OE_HANDOFF_SEND="$STUB/send" OE_HANDOFF_TMUX="$STUB/tmux" OE_HANDOFF_CLAUDE="claude"
export OE_HANDOFF_START_WAIT=1 OE_HANDOFF_START_SETTLE=0
export PATH="$STUB:$PATH"

mk_beat() { # <sid> <pane> <ctx> [age]
  jq -cn --arg p "$2" --argjson c "$3" --argjson t "$(( NOW_EPOCH - ${4:-0} ))" \
    '{ts:$t, context_pct:$c, pane:$p, server_pid:"900"}' > "$HB/$1.json"
  printf '{"x":1}\n' > "$TR/$1.jsonl"
  perl -e 'utime $ARGV[0], $ARGV[0], $ARGV[1] or die' "$NOW_EPOCH" "$TR/$1.jsonl"
}
mk_child() { # <pane> <parent>
  local key; key="$(printf '%s' "900_$1" | tr -c 'A-Za-z0-9' '_')"
  jq -cn --arg p "$1" --arg par "$2" '{pane:$p, label:"child", workspace:"", parent_pane:$par, role:"child"}' \
    > "$REG/${key}.json"
}
mk_board() { # <path> — 実 board と同じ freeform 形（1行に長い散文・pane が複数）
  # shellcheck disable=SC2016  # backtick は board の Markdown 記法で、展開させない
  printf '# START HERE\n\n' > "$1"
  # shellcheck disable=SC2016  # backtick は board の Markdown 記法で、展開させない
  printf '鮮度: 2026-01-01 / 現統括: pane `%%10`（統括**14代目**・2026-01-01 着任。前任 13代目 `%%9` は交代済み）/ succession: **完了**（以前の系譜: 12代目 `%%8` / 11代目 `%%7`）\n' >> "$1"
  # shellcheck disable=SC2016  # backtick は board の Markdown 記法で、展開させない
  printf '\n## in-flight（統括は 14代目 `%%10`）\n\n本文は触られてはならない。\n' >> "$1"
}
mk_handoff() { printf '%s\n' '<!-- oe-handoff:machine:begin -->' '## 観測できる状態' '<!-- oe-handoff:machine:end -->' '人の節' > "$1"; }

# fixture の初期状態
BOARD="$WS/.oe/board.md"; HANDOFF="$WS/.oe/handoff.md"
mk_board "$BOARD"; mk_handoff "$HANDOFF"
mk_beat "sid-pred" "%10" 90 60
export TMUX_PANE="%11"
# #577 PR-4: take は統括の lease を進めてから席を動かす。前任（%10）と後継（%11）のペインのフォアグラウンドの
# プロセスを偽の ps と tmux に置く。後継の Bash にある CLAUDE_PID と session_id も偽の値にする。
# #710 の DJ-5: take は前任の lease を作らない。前任が席に着くときに作った lease（generation 14）と、前任が
# prepare で書く退任の申告を先に置く。最初の take が前任の lease を進め、以後の take は「lease は既に自分」で
# 飛ばして席の処理へ進む。
# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
fake_proc_add 910 'Sat Nov  7 09:00:00 2026' claude ttys010 910
fake_proc_add 911 'Sat Nov  7 10:00:00 2026' claude ttys011 911
fake_pane_add %10 /dev/ttys010; fake_pane_add %11 /dev/ttys011
export CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-succ
lease_lib() { ( set +e
  # shellcheck source=../lib/lease.sh
  . "$PROJECT_DIR/lib/lease.sh"; "$@" ); }
PRED_LEASE="$(lease_lib oe_lease_create supervisor cockpit "$WS" "" 14)"
lease_lib oe_lease_bind "$PRED_LEASE" 0 910 'Sat Nov  7 09:00:00 2026' claude
HAB="$(cd -P "$WS/.oe" && pwd)/handoff.md"
lease_lib oe_lease_declare_retire "$PRED_LEASE" 910 'Sat Nov  7 09:00:00 2026' "$HAB" || { echo "FAIL: 前提の状態として前任の退任の申告を書けない"; exit 1; }

echo "[1] 席の書き換えと検算（正常系）"
out="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --reason context_exhaustion 2>&1)" || true
ckc "書き換えたと言う"     "$out" "board の宣言を自分（%11）に書き換えた"
ckc "検算したと言う"       "$out" "読み直して自分が返る"
ckc "委譲子0件を確かめた"  "$out" "前任に生きた委譲子は居ない"
# 子が居ないのにつけかえを案内すると、実行する相手が無い指示になる。
nck "つけかえの案内を出さない" "$out" "登記を自分の下へつけかえていない"
ckc "session_id を確かめた" "$out" "前任の session_id を確かめた"
ckc "自己登記した"         "$out" "root として登記した"
ckc "登記の呼び出しに --force がある" "$(cat "$CALL_LOG")" "register root --label cockpit --force"
# #576: 席を取ったら、session_id ごとにセッション名の要求を書く（名前は代つき・ID は lease と generation）
ckc "セッション名の要求を書いたと言う" "$out" "セッション名の要求を書いた（cockpit ws gen15"
STR="$OE_SESSION_TITLE_DIR/sid_succ.json"
ck  "要求の名前は cockpit <リポジトリ名> gen<代>" "cockpit ws gen15" "$(jq -r '.name' "$STR" 2>/dev/null)"
SUPL="$(for f in "$OE_LEASE_DIR"/*.json; do jq -r 'select(.kind=="supervisor") | .lease_id' "$f"; done | head -1)"
ck  "要求の ID は <lease_id>:<generation>" "${SUPL}:15" "$(jq -r '.request_id' "$STR" 2>/dev/null)"

echo "[2] DJ-8 の不変条件（後継の pane が前任より先に来る）"
source "$PROJECT_DIR/lib/seat.sh"
ck "宣言は後継を指す" "%11" "$(oe_seat_resolve "$BOARD")"
line="$(grep -m1 -- '現統括:' "$BOARD")"
ck "最後の marker の後ろで後継が先頭" "%11" "$(printf '%s' "${line##*現統括}" | grep -oE '%[0-9]+' | head -1)"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法で、展開させない
ckc "前任が併記されている" "$line" '前任 `%10` は退任申告済み・停止待ち'
ckc "鮮度が更新されている" "$line" "鮮度: $(date '+%Y-%m-%d')"

echo "[3] 系譜の散文と他の行を壊さない"
ckc "系譜が残る"       "$(cat "$BOARD")" "以前の系譜: 12代目"
ckc "別の行が残る"     "$(cat "$BOARD")" "本文は触られてはならない"
ck  "行数が変わらない" "7" "$(grep -c '' "$BOARD" | tr -d ' ')"

echo "[4] 交代イベントが記録され、読み直して確かめている"
ckc "イベントを記録したと言う" "$out" "交代イベントを記録した"
ck  "ログに1行ある" "1" "$(grep -c 'supervisor_succession' "$EV/oe-events.jsonl" | tr -d ' ')"
ev="$(grep 'supervisor_succession' "$EV/oe-events.jsonl" | tail -1)"
ck "from は前任"     "%10" "$(printf '%s' "$ev" | jq -r '.from.pane')"
ck "to は後継"       "%11" "$(printf '%s' "$ev" | jq -r '.to.pane')"
ck "世代が入る"      "15"  "$(printf '%s' "$ev" | jq -r '.generation')"
ck "理由が入る"      "context_exhaustion" "$(printf '%s' "$ev" | jq -r '.reason')"
ck "server pid が入る" "900" "$(printf '%s' "$ev" | jq -r '.server_pid')"
ck "role は空（親子にしない）" "" "$(printf '%s' "$ev" | jq -r '.from.role + .to.role')"

echo "[5] 何度実行しても同じ結果になる（2回目は成功で終わる）"
before="$(cat "$BOARD")"
set +e
out2="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc2=$?
set -e
ck  "2回目は 0 で終わる"          "0" "$rc2"
ckc "既に自分を指していると言う"  "$out2" "席は既に自分"
ck  "board を書き換えない"        "$before" "$(cat "$BOARD")"
ck  "イベントを二重に書かない"    "1" "$(grep -c 'supervisor_succession' "$EV/oe-events.jsonl" | tr -d ' ')"

echo "[6] 生きた委譲子が居ても席は動く（owner 裁定 2026-09-13）"
# **子が生きたままの交代が正常系である。** 以前はここで席を止めていた（旧 DJ-11）。
# 止めていたほうが不具合だという裁定で、数えて出すが止めない形に変えた。
mk_board "$BOARD"; before="$(cat "$BOARD")"
mk_child "%12" "%10"
set +e
out3="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc3=$?
set -e
ck  "0 で終わる"            "0" "$rc3"
ckc "件数を出す"            "$out3" "生きた委譲子: 1 件"
ckc "子を一覧で出す"        "$out3" "%12"
ckc "引き受けたと言う"      "$out3" "引き受けた委譲子を確かめた（1 件・交代は止めない）"
ckc "新しい報告先を伝えていないと言う" "$out3" "新しい報告先を伝えていない"
ckc "機構では防げないと言う"         "$out3" "PARENT_TMUX_PANE は差し替えられない"
# **登記のつけかえは宛先の通知とは別の工程である。** 片方をやっても他方は動かない。
# 一覧を出すだけだと「見せられた＝処理された」と読まれる（実地で統括が飛ばした）。
ckc "登記のつけかえが未了だと言う"     "$out3" "登記を自分の下へつけかえていない"
ckc "実行する verb を言う"                 "$out3" "oe register link"
ckc "実行する時点が retire のあとだと言う"   "$out3" "retire --execute\` のあと"
ckc "席は動いた"            "$out3" "board の宣言を自分（%11）に書き換えた"
ck  "board は書き換わった"  "%11" "$(oe_seat_resolve "$BOARD")"
rm -f "$REG"/*.json

echo "[7] 委譲子を数えられなくても席は動く。ただし「確かめた」とは書かない"
mk_board "$BOARD"
set +e
out4="$(OE_DELEGATE_STATE_DIR="" "$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc4=$?
set -e
ck  "0 で終わる"             "0" "$rc4"
ckc "数えられないと言う"     "$out4" "数えられませんでした"
ckc "確かめられていないと言う" "$out4" "誰を引き受けたかは確かめられていない"
nck "0 件と言わない"          "$out4" "生きた委譲子: 0 件"
ck  "board は書き換わった"    "%11" "$(oe_seat_resolve "$BOARD")"

echo "[8] session_id が引けなくても席は動く。ただし「確かめた」とは書かない"
# **owner 裁定（2026-09-13・2件目）で緩めた。** 根拠だった「引けない＝停止が取り消せない」が
# 実態と合わない（復帰の手段は別に在る）。**前提の誤りを根拠に交代のほうを止めていた。**
mk_board "$BOARD"
set +e
out5="$(OE_HEARTBEAT_DIR="$_TMP_DIR/empty-hb" "$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc5=$?
set -e
ck  "0 で終わる"             "0" "$rc5"
ckc "引けなかったと言う"     "$out5" "前任の session_id: 引けませんでした"
ckc "済んでいないことに出す" "$out5" "前任の session_id を引けなかった"
nck "確かめたとは書かない"   "$out5" "前任の session_id を確かめた"
ck  "board は書き換わった"   "%11" "$(oe_seat_resolve "$BOARD")"

echo "[9] 引き継ぎ文書が無いときは席を動かさない"
mk_board "$BOARD"; before="$(cat "$BOARD")"
set +e
out6="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$WS/.oe/nope.md" 2>&1)"; rc6=$?
set -e
ck  "非0 で終わる"         "1" "$rc6"
ckc "理由を言う"           "$out6" "引き継ぎ文書がありません"
ck  "board を書き換えない"  "$before" "$(cat "$BOARD")"

echo "[10] 自己登記に失敗したら、そこで止めて board を触らない"
mk_board "$BOARD"; before="$(cat "$BOARD")"
touch "$_TMP_DIR/register_fails"
set +e
out7="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc7=$?
set -e
rm -f "$_TMP_DIR/register_fails"
ck  "非0 で終わる"          "1" "$rc7"
ckc "済んでいないことを出す" "$out7" "自己登記に失敗した"
ck  "board を書き換えない"   "$before" "$(cat "$BOARD")"

echo "[11] oe-selfcheck の終了コードで判定しない（stub は常に 1 を返す）"
mk_board "$BOARD"
out8="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)" || true
ckc "見張りの行を読めている" "$out8" "watchdog-freshness）: ok"

echo "[11b] テストの足場が実物の oe-selfcheck --json と同じ形である"
# **この検査は stub ではなく実物を1回走らせる。** 根は「stub が実物に無いキーを発明した」
# ことで、jq の式を直すだけでは同じ根が別の場所で出る。**値は pin しない**（最終走査の秒数は
# 走るたびに変わる）。見るのは形だけで、形が変わったら落ちればよい。
# 形は「配列か object か」と「要素が持つキーの集合」で表す。
shape_of() { # stdin: JSON → "array:k1,k2" / "object:k1,k2" / "" （JSON でなければ空）
  jq -r 'if type == "array" then "array:" + (((.[0] // {}) | keys) | sort | join(","))
         else "object:" + ((keys) | sort | join(",")) end' 2>/dev/null || true
}
# **終了コードを経路に載せない。** oe-selfcheck も stub も 1 を返すので、`pipefail` の下で
# パイプの後ろに置くと代入そのものが非0になり、`set -e` で**テストが中断する**（実測）。
# 出力を先に受け取ってから形にする。
tmux_before="$(wc -l < "$TMUX_LOG" | tr -d ' ')"
real_sc="$("$PROJECT_DIR/bin/oe-selfcheck" --json 2>/dev/null; true)"
tmux_after="$(wc -l < "$TMUX_LOG" | tr -d ' ')"
# 実物の oe-selfcheck は PATH の tmux で list-panes を呼ぶ。偽物が呼ばれていれば、本物の tmux は読んでいない。
ck  "実物の oe-selfcheck は偽の tmux を通った（本物の tmux を読まない）" "1" \
    "$([ "$tmux_after" -gt "$tmux_before" ] && sed -n "$((tmux_before+1)),\$p" "$TMUX_LOG" | grep -q '^list-panes' && echo 1 || echo 0)"
stub_sc="$("$STUB/selfcheck" 2>/dev/null; true)"
real_shape="$(printf '%s' "$real_sc" | shape_of)"
stub_shape="$(printf '%s' "$stub_sc" | shape_of)"
if [ -z "$real_shape" ]; then
  # **取れなかったことを「同じだった」として扱わない。** 形を確かめられていないなら落とす。
  echo "  FAIL: 実物の oe-selfcheck --json から形を取れない（jq が無い / 出力が JSON でない）"
  FAIL=$((FAIL+1))
else
  ck  "足場の形が実物と一致する"     "$real_shape" "$stub_shape"
  ckc "実物は素の配列である"         "$real_shape" "array:"
  ckc "要素は check を持つ"          "$real_shape" "check"
  ckc "要素は verdict を持つ"        "$real_shape" "verdict"
  ckc "要素は detail を持つ"         "$real_shape" "detail"
fi

echo "[11c] object で包まれた形も受ける（実物の形が変わっても読めるように）"
mk_board "$BOARD"
cat > "$STUB/selfcheck" <<'EOF'
#!/usr/bin/env bash
printf '{"checks":[{"check":"watchdog-freshness","verdict":"ok","detail":"包まれた形"}]}\n'
exit 1
EOF
chmod +x "$STUB/selfcheck"
out8b="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)" || true
ckc "包まれた形でも読めている" "$out8b" "watchdog-freshness）: ok"
# 素の配列の stub に戻す（以降の test が使う）
cat > "$STUB/selfcheck" <<'EOF'
#!/usr/bin/env bash
printf '[{"check":"watchdog-freshness","verdict":"ok","detail":"最終走査は 100 秒前"}]\n'
exit 1
EOF
chmod +x "$STUB/selfcheck"

echo "[12] 世代が分からないときはイベントを書かない（0 を書かない）"
mk_board "$BOARD"
perl -i -pe 's/統括\*\*14代目\*\*/統括/' "$BOARD"
rm -f "$EV/oe-events.jsonl"
out9="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)" || true
ckc "席は取れている"           "$out9" "書き換えた"
ckc "イベントは書いていないと言う" "$out9" "世代が分からない"
ck  "ログに交代イベントが無い"   "0" "$(grep -c 'supervisor_succession' "$EV/oe-events.jsonl" 2>/dev/null | tr -d ' ' || echo 0)"

echo "[13] start: 後継を登記の子にせず、PARENT_TMUX_PANE も渡さない"
: > "$CALL_LOG"; rm -f "$REG"/*.json
out10="$("$OE_HANDOFF" start -w "$WS" --handoff "$HANDOFF" 2>&1)" || true
ckc "ペインを起こしたと言う"       "$out10" "後継のペインを起こしました"
ckc "split に claude がある"       "$(cat "$CALL_LOG")" "claude"
nck "PARENT_TMUX_PANE を渡さない"  "$(cat "$CALL_LOG")" "PARENT_TMUX_PANE"
nck "oe-delegate を使わない"       "$(cat "$CALL_LOG")" "delegate"
ck  "登記を作らない"               "0" "$(find "$REG" -name '*.json' | grep -c '^' | tr -d ' ')"

echo "[14] start: kickoff は起動より後に出る"
ck "split が先" "split" "$(awk 'NR==1{print $1}' "$CALL_LOG")"
ck "send が後"  "send"  "$(awk '/^send /{print $1; exit}' "$CALL_LOG")"
ckc "送ったのは引き継ぎ文書のパス（#710: 正規化した絶対パス）" "$(cat "$CALL_LOG")" "$HAB を読んで進めて。"

echo "[15] start: 引き継ぎ文書が無ければ起こさない"
: > "$CALL_LOG"
set +e
"$OE_HANDOFF" start -w "$WS" --handoff "$WS/.oe/nope.md" >/dev/null 2>&1; rc11=$?
set -e
ck "非0 で終わる" "1" "$rc11"
ck "ペインを起こしていない" "0" "$(grep -c '^split' "$CALL_LOG" | tr -d ' ')"

echo "[16] seat: pane が無い board は書き換えない"
NOPANE="$_TMP_DIR/nopane.md"; printf '鮮度: 2026-01-01 / 現統括: まだ居ない\n' > "$NOPANE"
set +e
oe_seat_rewrite "$NOPANE" "%11" 2 "2026-01-01" ""; rc12=$?
set -e
ck "2 を返す" "2" "$rc12"
ck "中身が変わらない" "鮮度: 2026-01-01 / 現統括: まだ居ない" "$(cat "$NOPANE")"

echo "[17] 既に root として登記されているなら登記し直さない"
mk_board "$BOARD"
SELF_KEY="$(printf '%s' "900_%11" | tr -c 'A-Za-z0-9' '_')"
jq -cn '{pane:"%11", label:"cockpit", workspace:"", parent_pane:"", role:"child"}' > "$REG/${SELF_KEY}.json"
: > "$CALL_LOG"
out12="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)" || true
ckc "既に登記されていると言う" "$out12" "既に root として登記されている"
ck  "登記を呼んでいない"       "0" "$(grep -c '^register' "$CALL_LOG" | tr -d ' ')"
rm -f "$REG/${SELF_KEY}.json"

echo "[18] 見出しの printf が落ちない（format が - で始まらない）"
mk_board "$BOARD"
out13="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)" || true
ckc "済んだことの見出しが出る"     "$out13" "--- 済んだこと ---"
ckc "済んでいないことの見出しが出る" "$out13" "--- 済んでいないこと ---"
nck "printf のエラーが出ない"      "$out13" "無効なオプション"

echo "[19] board の宣言と違う前任を渡されたら席を動かさない"
mk_board "$BOARD"; before="$(cat "$BOARD")"
set +e
out14="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --predecessor '%99' 2>&1)"; rc14=$?
set -e
ck  "非0 で終わる"        "1" "$rc14"
ckc "食い違いを言う"      "$out14" "board の宣言（%10）と違います"
ck  "board を書き換えない" "$before" "$(cat "$BOARD")"

echo "[20] 検査から書き換えの間に席が動いていたら上書きしない（compare-and-swap）"
CAS="$_TMP_DIR/cas.md"; mk_board "$CAS"
cas_before="$(cat "$CAS")"   # 呼び出し**前**に控える（自分自身と比べても何も検証していない）
set +e
oe_seat_rewrite "$CAS" "%11" 15 "2026-09-12" "%10" "%98"; rc15=$?
set -e
ck "期待と違えば 3 を返す" "3" "$rc15"
ck "board を1バイトも変えない" "$cas_before" "$(cat "$CAS")"
ck "宣言は動いていない"    "%10" "$(oe_seat_resolve "$CAS")"

echo "[21] 交代イベントの読み直しが「過去の同じ行」で素通りしない"
mk_board "$BOARD"
: > "$EV/oe-events.jsonl"
jq -cn '{ts:"2026-01-01T00:00:00+00:00", type:"supervisor_succession", from:{pane:"%10",role:"",label:""}, to:{pane:"%11",role:"",label:""}, generation:15, reason:"planned", server_pid:"900"}' >> "$EV/oe-events.jsonl"
n_before="$(grep -c '' "$EV/oe-events.jsonl" | tr -d ' ')"
set +e
( OE_EVENT_LOG=0 "$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" > "$_TMP_DIR/out16.txt" 2>&1 )
set -e
ckc "書けていないと言う" "$(cat "$_TMP_DIR/out16.txt")" "交代イベントが記録されていない"
ck  "ログは増えていない"  "$n_before" "$(grep -c '' "$EV/oe-events.jsonl" | tr -d ' ')"

echo "[22] 別イベントの文字列に型名が入っていても読み取らない"
: > "$EV/oe-events.jsonl"
jq -cn '{ts:"2026-01-01T00:00:00+00:00", type:"message_sent", from:{pane:"%10",role:"",label:""}, to:{pane:"%11",role:"",label:""}, preview:"supervisor_succession の話", delivery_signal:"none"}' >> "$EV/oe-events.jsonl"
set +e
( source "$PROJECT_DIR/lib/event-bus.sh"; oe_event_succession_recorded "%10" "%11" ) >/dev/null 2>&1; rc17=$?
set -e
ck "型で選ぶので読み取らない" "1" "$rc17"

echo "[23] start: ペインが現れなければ送らない"
cat > "$STUB/tmux" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "split-window" ]; then printf 'split %s\n' "\$*" >> "$CALL_LOG"; printf '%%88\n'; exit 0; fi
if [ "\${1:-}" = "list-panes" ]; then printf '%%10\n'; exit 0; fi
exit 0
EOF
chmod +x "$STUB/tmux"
: > "$CALL_LOG"
set +e
out18="$("$OE_HANDOFF" start -w "$WS" --handoff "$HANDOFF" 2>&1)"; rc18=$?
set -e
ck  "非0 で終わる"      "1" "$rc18"
ckc "送っていないと言う" "$out18" "送っていません"
ck  "send を呼んでいない" "0" "$(grep -c '^send' "$CALL_LOG" | tr -d ' ')"

echo "[24] board の散文の backslash を壊さない"
ESC="$_TMP_DIR/esc.md"
# 中身は format でなく引数で渡す。format に置くと printf 自身が \t を TAB に変えてしまい、
# 「literal な backslash が残るか」を試したつもりで別のものを試すことになる。
# shellcheck disable=SC2016  # backtick と backslash は board の中身で、展開させない
printf '%s\n' '鮮度: 2026-01-01 / 現統括: pane `%10`（a\tb と c\\d が入っている）' > "$ESC"
oe_seat_rewrite "$ESC" "%11" 2 "2026-09-12" "%10" "%10" >/dev/null 2>&1 || true
ckc "backslash-t が残る" "$(cat "$ESC")" 'a\tb'
ckc "backslash 2つが残る" "$(cat "$ESC")" 'c\\d'

echo "[25] 席の書き換えは他のプロセスと同時に走らない（ロック）"
LK="$_TMP_DIR/lock.md"; mk_board "$LK"
mkdir -p "${LK}.lock"          # 別プロセスが握っている状態を作る
set +e
OE_SEAT_LOCK_RETRY=2 oe_seat_rewrite "$LK" "%11" 2 "2026-09-12" "%10" "%10"; rc19=$?
set -e
rmdir "${LK}.lock"
ck "握られていれば 4 を返す" "4" "$rc19"
ck "board を書き換えない"    "%10" "$(oe_seat_resolve "$LK")"
ck "ロックを解放する"        "0" "$(find "$_TMP_DIR" -maxdepth 1 -name 'lock.md.lock' | grep -c '^' | tr -d ' ')"
oe_seat_rewrite "$LK" "%11" 2 "2026-09-12" "%10" "%10" >/dev/null 2>&1 || true
ck "解放後は書き換えられる" "%11" "$(oe_seat_resolve "$LK")"

echo "[26] 別 server の時代の同じ pane 宛てイベントを「今回の記録」と誤認しない"
: > "$EV/oe-events.jsonl"
jq -cn '{ts:"2026-01-01T00:00:00+00:00", type:"supervisor_succession", from:{pane:"%9",role:"",label:""}, to:{pane:"%11",role:"",label:""}, generation:9, reason:"planned", server_pid:"111"}' >> "$EV/oe-events.jsonl"
set +e
( source "$PROJECT_DIR/lib/event-bus.sh"; oe_event_succession_recorded "" "%11" 0 "" "900" ) >/dev/null 2>&1; rc20=$?
( source "$PROJECT_DIR/lib/event-bus.sh"; oe_event_succession_recorded "" "%11" 0 "" "111" ) >/dev/null 2>&1; rc21=$?
set -e
ck "server_pid が違えば読み取らない" "1" "$rc20"
ck "server_pid が合えば読み取る"     "0" "$rc21"

echo "[27] 世代と理由の値を検証してから書き換える（board の部分更新を作らない）"
mk_board "$BOARD"; before="$(cat "$BOARD")"
set +e
"$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --generation abc >/dev/null 2>&1; rc22=$?
"$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --generation 0 >/dev/null 2>&1; rc23=$?
"$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --reason nope >/dev/null 2>&1; rc24=$?
set -e
ck "整数でない世代は 2"     "2" "$rc22"
ck "0 の世代は 2"           "2" "$rc23"
ck "未知の理由は 2"         "2" "$rc24"
ck "board を書き換えない"    "$before" "$(cat "$BOARD")"

echo "[28] 置き去りのロックで board を永久に使えなくしない"
ST="$_TMP_DIR/stale.md"; mk_board "$ST"
mkdir -p "${ST}.lock"; printf '%s' '999999' > "${ST}.lock/pid"   # 生きていない pid
set +e
OE_SEAT_LOCK_RETRY=3 oe_seat_rewrite "$ST" "%11" 2 "2026-09-12" "%10" "%10" >/dev/null 2>&1; rc25=$?
set -e
ck "持ち主が居なければ引き取る" "0" "$rc25"
ck "席は動いた"                 "%11" "$(oe_seat_resolve "$ST")"
ck "ロックを残さない"           "0" "$(find "$_TMP_DIR" -maxdepth 1 -name 'stale.md.lock' | grep -c '^' | tr -d ' ')"

echo "[29] 生きている持ち主のロックは奪わない"
LV="$_TMP_DIR/live.md"; mk_board "$LV"
mkdir -p "${LV}.lock"; printf '%s' "$$" > "${LV}.lock/pid"       # 自分＝生きている
set +e
OE_SEAT_LOCK_RETRY=2 oe_seat_rewrite "$LV" "%11" 2 "2026-09-12" "%10" "%10" >/dev/null 2>&1; rc26=$?
set -e
rm -rf "${LV}.lock"
ck "奪わずに 4 を返す" "4" "$rc26"
ck "席は動いていない"   "%10" "$(oe_seat_resolve "$LV")"

echo "[30] 世代が分からないときに「統括代目」と書かない"
NG="$_TMP_DIR/nogen.md"; mk_board "$NG"
oe_seat_rewrite "$NG" "%11" "" "2026-09-12" "%10" "%10" >/dev/null 2>&1 || true
nck "統括代目 と書かない" "$(cat "$NG")" "統括代目"
ckc "着任日は書く"        "$(cat "$NG")" "2026-09-12 着任"
ck  "席は動いた"          "%11" "$(oe_seat_resolve "$NG")"

echo "[31] schema は交代イベントの role を空に固定している"
SCH="$PROJECT_DIR/schemas/oe-events.schema.json"
ck "from.role の const が空" '""' "$(jq -c '.allOf[] | select(.if.properties.type.const == "supervisor_succession") | .then.properties.from.properties.role.const' "$SCH")"
ck "to.role の const が空"   '""' "$(jq -c '.allOf[] | select(.if.properties.type.const == "supervisor_succession") | .then.properties.to.properties.role.const' "$SCH")"

echo "[32] 書き換えた行が、人に自己矛盾して読めない"
RD="$_TMP_DIR/readable.md"; mk_board "$RD"
oe_seat_rewrite "$RD" "%11" 15 "2026-09-12" "%10" "%10" >/dev/null 2>&1 || true
rline="$(grep -m1 -- '現統括:' "$RD")"
ckc "過去の記録だと分かる印がある" "$rline" "これより後ろは前任までの記録である"
# 印は、残っている前任の parenthetical より**前**に来なければ意味がない
mark_pos="$(printf '%s' "$rline" | awk '{ print index($0, "これより後ろは前任までの記録である") }')"
old_pos="$(printf '%s' "$rline" | awk '{ print index($0, "統括**14代目**") }')"
if [ "$mark_pos" -gt 0 ] && [ "$old_pos" -gt 0 ] && [ "$mark_pos" -lt "$old_pos" ]; then
  echo "  PASS: 印が前任の記録より前に来る"; PASS=$((PASS+1))
else
  echo "  FAIL: 印が前任の記録より前に来る (mark=$mark_pos old=$old_pos)"; FAIL=$((FAIL+1))
fi
ckc "前任の散文は消していない" "$rline" "統括**14代目**"

echo "[33] ロックの解放は1回だけ（二重解放で他人のロックを消さない）"
RM_LOG="$_TMP_DIR/rmdir.log"; : > "$RM_LOG"
LC="$_TMP_DIR/lockcount.md"; mk_board "$LC"
(
  # shellcheck disable=SC2317,SC2329  # 関数で rmdir を差し替えて数える（lib の oe_seat_rewrite から間接的に呼ばれる。0.11 で SC2317 から SC2329 が分かれた）
  rmdir() { printf 'call\n' >> "$RM_LOG"; command rmdir "$@"; }
  oe_seat_rewrite "$LC" "%11" 15 "2026-09-12" "%10" "%10" >/dev/null 2>&1
)
ck "rmdir は1回" "1" "$(grep -c '^call' "$RM_LOG" | tr -d ' ')"
ck "席は動いた"   "%11" "$(oe_seat_resolve "$LC")"

echo "[34] 置き去りの引き取りが残骸を残さない"
SV="$_TMP_DIR/stale2.md"; mk_board "$SV"
mkdir -p "${SV}.lock"; printf '%s' '999999' > "${SV}.lock/pid"
oe_seat_rewrite "$SV" "%11" 15 "2026-09-12" "%10" "%10" >/dev/null 2>&1 || true
ck "席は動いた"         "%11" "$(oe_seat_resolve "$SV")"
ck "ロックが残らない"   "0" "$(find "$_TMP_DIR" -maxdepth 1 -name 'stale2.md.lock' | grep -c '^' | tr -d ' ')"
ck "持ち去った跡も残らない" "0" "$(find "$_TMP_DIR" -maxdepth 1 -name 'stale2.md.lock.stale.*' | grep -c '^' | tr -d ' ')"

echo "[35] lib は old と expect も検証する（呼び出し側のガードを当てにしない）"
VL="$_TMP_DIR/validate.md"; mk_board "$VL"; vl_before="$(cat "$VL")"
set +e
oe_seat_rewrite "$VL" "%11" 15 "2026-09-12" "not-a-pane" "%10"; rc27=$?
oe_seat_rewrite "$VL" "%11" 15 "2026-09-12" "%10" "not-a-pane"; rc28=$?
set -e
ck "old が pane でなければ 2"    "2" "$rc27"
ck "expect が pane でなければ 2" "2" "$rc28"
ck "board を書き換えない"        "$vl_before" "$(cat "$VL")"

echo "[36] 末尾に改行の無い board でも席を書き換える（#496）"
# Write のツールや手の編集では、board の最後の行が改行で終わらないことがよくある。
# 以前は行数の検査が wc -l（改行の数）で、書き換え後が1つ多く数えられて必ず rc=2 になっていた。
NL="$_TMP_DIR/nonl.md"; mk_board "$NL"
printf '%s' "$(cat "$NL")" > "$NL.tmp" && mv "$NL.tmp" "$NL"
ck "前提: 末尾に改行が無い" "0" "$(tail -c1 "$NL" | od -An -c | grep -c '\\n' | tr -d ' ')"
nl_lines="$(awk 'END { print NR }' "$NL")"
set +e
oe_seat_rewrite "$NL" "%11" 15 "2026-09-12" "%10" "%10"; rc36=$?
set -e
ck "書き換えは 0 で終わる"   "0"   "$rc36"
ck "宣言は後継を指す"     "%11" "$(oe_seat_resolve "$NL")"
ck "行数が変わらない"     "$nl_lines" "$(awk 'END { print NR }' "$NL")"
ckc "最後の行が残る"      "$(tail -n1 "$NL")" "本文は触られてはならない。"

echo "[37] 復帰の註（#355）は交代の註と書き分け、retire が閉じる相手と読まない"
RC="$_TMP_DIR/recover.md"; mk_board "$RC"
set +e
oe_seat_rewrite "$RC" "%11" 15 "2026-11-08" "%10" "%10" recover; rc37=$?
set -e
rcline="$(grep -m1 -- '現統括:' "$RC")"
ck  "書き換えは 0 で終わる"        "0"   "$rc37"
ck  "宣言は復帰したペインを指す" "%11" "$(oe_seat_resolve "$RC")"
ckc "復帰の註を書く"            "$rcline" "前のペイン \`%10\` は応答なし・復帰で書き換え"
ckc "過去の記録だと分かる印がある" "$rcline" "これより後ろは前のペインまでの記録である"
nck "交代の註を書かない"        "$rcline" "退任申告済み"
# retire は「前任 `%N`」の形の最初の一致を閉じる相手として読む（bin/oe-handoff の cmd_retire）。
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
rc_pred="$(printf '%s' "$rcline" | grep -oE '前任 `%[0-9]+`' | grep -oE '%[0-9]+' | head -1)" || rc_pred=""
if [ "$rc_pred" = "%10" ]; then
  echo "  FAIL: retire が復帰の註の前のペインを閉じる相手と読む"; FAIL=$((FAIL+1))
else
  echo "  PASS: retire が復帰の註の前のペインを閉じる相手と読まない"; PASS=$((PASS+1))
fi
KD="$_TMP_DIR/kind.md"; mk_board "$KD"; kd_before="$(cat "$KD")"
set +e
oe_seat_rewrite "$KD" "%11" 15 "2026-11-08" "%10" "%10" other; rc38=$?
set -e
ck "註の種類が handoff・recover でなければ 2" "2" "$rc38"
ck "board を書き換えない"                     "$kd_before" "$(cat "$KD")"
HD="$_TMP_DIR/handoff-explicit.md"; mk_board "$HD"
oe_seat_rewrite "$HD" "%11" 15 "2026-11-08" "%10" "%10" handoff >/dev/null 2>&1 || true
ckc "handoff を明示すると、いままでの註を書く" "$(grep -m1 -- '現統括:' "$HD")" "前任 \`%10\` は退任申告済み・停止待ち"

echo "[38] #726: 見張りの段は oe-vitals の最終走査を vitals-freshness で読み、古ければ launchctl print の材料を並べる"
mk_board "$BOARD"
cat > "$STUB/selfcheck" <<'EOF'
#!/usr/bin/env bash
printf '[{"check":"watchdog-freshness","verdict":"ok","detail":"最終走査は 100 秒前"},{"check":"vitals-freshness","verdict":"broken","detail":"oe-vitals の最終走査から 4000 秒（上限 2700 秒）— 見張りが黙っている疑い"}]\n'
exit 1
EOF
chmod +x "$STUB/selfcheck"
out38="$("$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)" || true
ckc "vitals-freshness の行を出す" "$out38" "見張り（vitals-freshness）: broken"
ckc "済んでいないことに入れる" "$out38" "見張り（oe-vitals）の最終走査が新しいことを確かめられていない（vitals-freshness=broken）"
ckc "launchctl print の材料を並べる（偽物は既定で読めない）" "$out38" "の状態を読めない（launchctl print rc=1）"
nck "「確かめられていない（登録の有無しか分からない）」の行はもう出さない" "$out38" "登録の有無しか分からない"
# vitals-freshness が ok の足場に戻す（以降の場合が使う）
cat > "$STUB/selfcheck" <<'EOF'
#!/usr/bin/env bash
printf '[{"check":"watchdog-freshness","verdict":"ok","detail":"最終走査は 100 秒前"},{"check":"vitals-freshness","verdict":"ok","detail":"oe-vitals の最終走査は 100 秒前（上限 2700 秒）・統括 2 人を見ている"}]\n'
exit 1
EOF
chmod +x "$STUB/selfcheck"

echo "[39] #726: 試験の家のままの take は、job の再登録のガードに当たって何も書かない（成功の終了の経路で呼ぶ・終了コードは変えない）"
mk_board "$BOARD"
L39="$_TMP_DIR/lc39.log"; : > "$L39"
set +e
out39="$(FAKE_LAUNCHCTL_LOG="$L39" "$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc39=$?
set -e
ck  "take は 0 で終わる" "0" "$rc39"
ckc "見張りの行が ok" "$out39" "見張り（vitals-freshness）: ok"
ckc "席を取り終えた最後の終了の経路で job の再登録を呼ぶ" "$out39" "見張りの job の再登録: oe-vitals install: refused"
ckc "置けなかったことを済んでいないことに入れる" "$out39" "見張りの job（oe-vitals）を登録し直せていない（rc=3"
ck  "launchctl を呼ばない" "" "$(cat "$L39")"
ck  "plist を書かない" "0" "$(find "$HOME" -name 'com.stlwolf.oe-vitals.plist*' 2>/dev/null | grep -c . | tr -d ' ')"

echo "[40] #726: 一時ディレクトリの HOMEと偽物の launchctl では、take の最後と早く終了する経路で job を置き、2回目は何もしない"
VH="$_TMP_DIR/vhome"; mkdir -p "$VH/bin" "$_TMP_DIR/vlc"
ln -s "$PROJECT_DIR/bin/oe" "$VH/bin/oe"
printf '#!/bin/sh\nexit 0\n' > "$VH/bin/wez"; chmod +x "$VH/bin/wez"
VLOG="$_TMP_DIR/vlc.log"; : > "$VLOG"
VPLIST="$VH/Library/LaunchAgents/com.stlwolf.oe-vitals.plist"
# 家と見張りの記録の置き場を同じ一時ディレクトリの下に置く（試験の形のガードを通す）。席の処理の記録の置き場も同じにする。
take_v() { HOME="$VH" OE_EVENT_DIR="$VH/.claude/state" OE_LJ_RETRY_SLEEP=0 FAKE_LAUNCHCTL_STATE="${VSTATE:-$_TMP_DIR/vlc}" \
  FAKE_LAUNCHCTL_LOG="$VLOG" FAKE_LAUNCHCTL_SCRIPT="${VSCRIPT:-}" "$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1; }
mk_board "$BOARD"
set +e
out40="$(take_v)"; rc40=$?
set -e
ck  "take は 0 で終わる" "0" "$rc40"
ckc "席を取った" "$out40" "board の宣言を自分（%11）に書き換えた"
ckc "最後の終了の経路で job を置いた" "$out40" "見張りの job の再登録: oe-vitals install: installed"
ckc "済んだことに入れる" "$out40" "見張りの job（oe-vitals）を確かめた（installed"
ckc "置いた plist は全員を見る走査を実行する" "$(/usr/bin/plutil -extract ProgramArguments json -o - "$VPLIST" 2>/dev/null)" '"vitals","--all","--write-latest"'
set +e
out40b="$(take_v)"; rc40b=$?
set -e
ck  "2回目（早く終了する経路）も 0" "0" "$rc40b"
ckc "早く終了する経路を通った" "$out40b" "席は既に自分"
ckc "早く終了する経路でも job の再登録を呼び、何もしない" "$out40b" "見張りの job の再登録: oe-vitals install: unchanged"
ck  "bootstrap は1回だけ" "1" "$(grep -c '^bootstrap' "$VLOG" | tr -d ' ')"

echo "[41] #726: job が消えていれば、早く終了する経路の take が登録し直す"
rm -f "$_TMP_DIR/vlc/loaded.com.stlwolf.oe-vitals.plist"
out41="$(take_v)" || true
ckc "早く終了する経路を通った" "$out41" "席は既に自分"
ckc "ロードされていない job を登録し直す" "$out41" "見張りの job の再登録: oe-vitals install: installed"

echo "[42] #726: job の再登録に失敗しても席を取ることは止めず、再実行した take（早く終了する経路）が登録し直す"
VS42="$_TMP_DIR/vlc42"; mkdir -p "$VS42"; printf 'bootstrap_fail=2\n' > "$_TMP_DIR/script42"
set +e
out42="$(VSTATE="$VS42" VSCRIPT="$_TMP_DIR/script42" take_v)"; rc42=$?
set -e
ck  "job の再登録に失敗しても take は 0" "0" "$rc42"
ckc "失敗を済んでいないことに入れる" "$out42" "見張りの job（oe-vitals）を登録し直せていない（rc=1"
: > "$_TMP_DIR/script42"
out42b="$(VSTATE="$VS42" VSCRIPT="$_TMP_DIR/script42" take_v)" || true
ckc "再実行した take が job を登録し直す" "$out42b" "見張りの job の再登録: oe-vitals install: installed"

echo "[43] #726: job の再登録の verb が無くても take は止まらない（差し替え用の環境変数 OE_HANDOFF_VITALS）"
set +e
out43="$(OE_HANDOFF_VITALS="$_TMP_DIR/no-such-vitals" "$OE_HANDOFF" take -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc43=$?
set -e
ck  "take は 0 で終わる" "0" "$rc43"
ckc "job を登録し直せなかったことを出す" "$out43" "見張りの job（oe-vitals）を登録し直せていない（rc=127"

if [ "${OE_TEST_VIA_ENTRY:-}" = "1" ]; then
  echo "=== oe 経由で呼んだ（#605 の T-9） ==="
  ck "verb を oe 経由で呼んだ回数が0でない" "1" "$([ "$(via_entry_count "$_TMP_DIR")" -gt 0 ] && echo 1 || echo 0)"
fi

echo
echo "PASS=$PASS FAIL=$FAIL"
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
