#!/usr/bin/env bash
set -euo pipefail

# test_handoff_retire.sh — oe-handoff retire の検証（#390）
#
# **実物には一切触れない。** board・登記・拍動・引き継ぎ文書はすべて一時ディレクトリの
# fixture で、tmux は OE_HANDOFF_TMUX のノブで stub に差し替える。**本物のペインを閉じない。**
#
# 見るもの:
#   (1) 停止の必須条件2つ（session_id が記録にある / 申告の全項目に処分）
#       生きた委譲子は**閉じない理由にしない**（owner 裁定 2026-09-13）。数えて出すだけである。
#   (2) 申告と機械の検査の食い違いを列挙し、食い違ったら閉じない
#   (3) 引数なしは下見で、**kill-pane を1度も呼ばない**
#   (4) --execute は検査をやり直してから閉じる（呼び出し順で見る）
#   (5) --execute が前任のペイン以外を変更しない（board・登記・イベントログの mtime 不変）

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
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

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if grep -qF -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
nck() { if grep -qF -- "$3" <<< "$2"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }

HB="$_TMP_DIR/heartbeat"; REG="$_TMP_DIR/registry"; TR="$_TMP_DIR/transcripts"; PIDMAP="$_TMP_DIR/pidmap"; PSMAP="$_TMP_DIR/psmap"
EV="$_TMP_DIR/events";    WS="$_TMP_DIR/ws";        STUB="$_TMP_DIR/stub"
mkdir -p "$HB" "$REG" "$TR" "$EV" "$WS/.oe" "$STUB" "$PIDMAP" "$PSMAP"
export OE_HEARTBEAT_DIR="$HB" OE_DELEGATE_STATE_DIR="$REG" OE_TRANSCRIPT_DIR="$TR"
export OE_EVENT_DIR="$EV" OE_HS_SERVER_PID="900"
NOW_EPOCH="$(date +%s)"; export OE_HS_NOW_EPOCH="$NOW_EPOCH"

CALL_LOG="$_TMP_DIR/calls.log"; : > "$CALL_LOG"
ALIVE="$_TMP_DIR/alive.txt"; printf '%%10\n%%11\n' > "$ALIVE"

# **stub は要求された format を尊重する。** 実物の tmux は `-F '#{pane_id} #{pane_pid}'` で
# 2列返すので、pane id だけを返す stub は「pid が引けない」を作ってしまい、**主張と違う条件で
# test が通る**（この単位で何度も踏んだ型）。pid は PIDMAP に在ればそれを、無ければ `9<番号>`。
# ps の stub。`oe_hs_pid_command` は `ps -o comm= -p <pid>` を使う。
# **実物と同じ契約にする**（不在の pid では非0・見つかれば comm を1行）。
# PSMAP にコマンド名を置いて切り替える（既定は claude）。
cat > "$STUB/ps" <<EOF
#!/usr/bin/env bash
pid=""; prev=""
for a in "\$@"; do
  if [ "\$prev" = "-p" ]; then pid="\$a"; fi
  prev="\$a"
done
[ -n "\$pid" ] || exit 1
[ -f "$PSMAP/\$pid" ] || exit 1
cat "$PSMAP/\$pid"
EOF
chmod +x "$STUB/ps"
printf 'claude\n' > "$PSMAP/910"

cat > "$STUB/_panes.sh" <<EOF
emit_panes() { # \$1=全引数, \$2..=追加で生きているペイン
  local args="\$1"; shift
  { cat "$ALIVE"; for x in "\$@"; do printf '%s\n' "\$x"; done; } | while read -r p; do
    [ -n "\$p" ] || continue
    if printf '%s' "\$args" | grep -q pane_pid; then
      printf '%s %s\n' "\$p" "\$(cat "$PIDMAP/\${p#%}" 2>/dev/null || printf '9%s' "\${p#%}")"
    else
      printf '%s\n' "\$p"
    fi
  done
}
EOF

cat > "$STUB/tmux" <<EOF
#!/usr/bin/env bash
printf 'tmux %s\n' "\$*" >> "$CALL_LOG"
case "\${1:-}" in
  list-panes) . "$STUB/_panes.sh"; emit_panes "\$*"; exit 0 ;;
  kill-pane)  grep -vxF -- "\${3:-}" "$ALIVE" > "$ALIVE.new" && mv "$ALIVE.new" "$ALIVE"; exit 0 ;;
esac
exit 0
EOF
cat > "$STUB/gh" <<'EOF'
#!/usr/bin/env bash
[ -n "${GH_PRS:-}" ] && printf '%s\n' "$GH_PRS"
exit 0
EOF
chmod +x "$STUB"/*
export OE_HANDOFF_TMUX="$STUB/tmux"
export PATH="$STUB:$PATH"
export TMUX_PANE="%11"

mk_beat() { jq -cn --arg p "$2" --argjson t "$NOW_EPOCH" '{ts:$t, context_pct:50, pane:$p, server_pid:"900"}' > "$HB/$1.json"
  printf '{"x":1}\n' > "$TR/$1.jsonl"; perl -e 'utime $ARGV[0], $ARGV[0], $ARGV[1] or die' "$NOW_EPOCH" "$TR/$1.jsonl"; }
mk_child() { local key; key="$(printf '%s' "900_$1" | tr -c 'A-Za-z0-9' '_')"
  jq -cn --arg p "$1" --arg par "$2" '{pane:$p, label:"child", workspace:"", parent_pane:$par, role:"child"}' > "$REG/${key}.json"; }
mk_board() {
  # shellcheck disable=SC2016  # backtick は board の Markdown 記法
  printf '# START HERE\n\n鮮度: 2026-09-12 / 現統括: pane `%%11`（統括15代目・2026-09-12 着任。前任 `%%10` は退任申告済み・停止待ち）/ succession: **完了**\n' > "$1"
}
# mk_handoff <path> <session_id|""> <処分> [表を空にするか]
mk_handoff() {
  # `${3:-...}` は**空文字も既定値に置き換える**ので、空の処分を作れない（fixture が主張どおりの
  # 条件を作っていないことになる）。`${3-...}` は未指定のときだけ既定値を使う。
  local sid="${2:-}" disp="${3-済んだ}" empty="${4:-0}"
  {
    printf '%s\n' '<!-- oe-handoff:machine:begin -->'
    printf '%s\n' '## 観測できる状態'
    # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
    # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
    printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
    # shellcheck disable=SC2016
    # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
    printf -- '- 前任の session_id: `%s`\n' "${sid:-unknown}"
    # shellcheck disable=SC2016
    # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
    printf -- '- 前任のペインの pid: `%s`\n' "${5:-910}"
    # shellcheck disable=SC2016
    printf -- '- 前任のペインの pid のコマンド: `%s`\n' "${6:-claude}"
    printf '%s\n' '<!-- oe-handoff:machine:end -->'
    printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
    printf '%s\n' '| 項目 | 処分 | 補足 |'
    printf '%s\n' '| --- | --- | --- |'
    if [ "$empty" != "1" ]; then
      printf '| PR #392 | %s | マージ済み |\n' "$disp"
    fi
    printf '\n%s\n' '**機械に見えない残余**:'
    printf '%s\n' '- 返信待ち: なし'
    printf '\n%s\n' '## owner が下した裁定'
    printf '%s\n' '-'
  } > "$1"
}

# workspace は実際の git repo にする。非 git のままだと repo の検査が常に「分からない」に
# 倒れ、**テストが本番と違う前提を見ることになる**（#347 の教訓）。
git -C "$WS" init -q 2>/dev/null || true
git -C "$WS" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null || true

# #577 PR-4: retire は閉じてよいかを統括の lease の記録で判定し、閉じる相手が本人かを前任のペインの
# フォアグラウンドのプロセスで確かめる。前任（%10・pid 910）と後継（%11・pid 911）を偽の ps と tmux に置き、
# 統括の lease を「generation 14 = 前任（退任）・15 = 後継」の形で作る。引き継ぎ文書の機械の節は読まない。
# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
S910='Sat Nov  7 09:00:00 2026'; S911='Sat Nov  7 10:00:00 2026'
fake_proc_add 910 "$S910" claude ttys010 910
fake_proc_add 911 "$S911" claude ttys011 911
fake_pane_add %10 /dev/ttys010; fake_pane_add %11 /dev/ttys011
export CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-succ
mk_lease() { # [前任の session_id] — 置き場を作り直して統括の lease を1つ作り、lease_id を出す
  # （workspace は LEASE_WS があればそれ・無ければ $WS。retire は lease の workspace と -w の一致を見る）
  # shellcheck disable=SC2031  # OE_LEASE_DIR は export 済みで、lib を読む subshell は値を変えない
  rm -rf "$OE_LEASE_DIR"; mkdir -p "$OE_LEASE_DIR"
  ( set +e
    # shellcheck source=../lib/lease.sh
    . "$PROJECT_DIR/lib/lease.sh"
    id="$(oe_lease_create supervisor cockpit "${LEASE_WS:-$WS}" "" 14)"
    oe_lease_bind "$id" 0 910 "$S910" claude
    [ -z "${1:-}" ] || oe_lease_register_session "$id" "$1" 910 "$S910"
    oe_lease_declare_retire "$id" 910 "$S910" "${LEASE_WS:-$WS}/.oe/handoff.md"   # #710: planned は前任の有効な退任の申告を求める
    oe_lease_advance "$id" "$(oe_lease_epoch "$id")" planned 911 "$S911" claude "${LEASE_WS:-$WS}/.oe/handoff.md" >/dev/null
    oe_lease_register_session "$id" sid-succ 911 "$S911"
    printf '%s' "$id" )
}
mk_lease sid-pred >/dev/null

BOARD="$WS/.oe/board.md"; HANDOFF="$WS/.oe/handoff.md"
mk_board "$BOARD"; mk_handoff "$HANDOFF" "sid-pred" "済んだ"
mk_beat "sid-pred" "%10"

echo "[1] 下見（引数なし）: 条件がそろえば「閉じてよい」と言い、何も停止しない"
: > "$CALL_LOG"
set +e
out1="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc1=$?
set -e
ck  "0 で終わる"            "0" "$rc1"
ckc "閉じてよいと言う"      "$out1" "判定: 閉じてよい"
ckc "下見だと言う"          "$out1" "下見なので何もしていません"
ckc "次の一手を出す"        "$out1" "oe handoff retire --execute"
ck  "kill-pane を呼ばない"  "0" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
ck  "前任はまだ生きている"  "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[2] 前任の session_id が lease の記録に無くても閉じる（owner 裁定 2026-09-13・2件目）"
# 以前はこれが必須条件1で、閉じるのを止めていた。根拠だった「開き直せない＝取り返しがつかない」
# が実態と合わない（復帰の手段は別に在る）。**止めるのは「閉じる相手を取り違える経路」と
# 「仕事が失われる経路」だけにする。** 引けなかったことは「後継が引き受けるもの」に出す。
mk_lease >/dev/null   # 前任の session_id を登録していない lease（#577 PR-4: session_id は lease の記録から読む）
: > "$CALL_LOG"
set +e
out2="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc2=$?
set -e
ck  "0 で終わる"                "0" "$rc2"
ckc "記録に無いと出す"          "$out2" "session_id が lease の記録に無い"
ckc "閉じない理由にしないと出す" "$out2" "閉じない理由にはしない"
ckc "復帰の ID が残らないと出す" "$out2" "復帰の ID は手元に残りません"
# **空の ID で「開き直せます」と言わない**（緩めたことで生じた経路・自分で見つけた）
nck "空の resume を案内しない"  "$out2" "claude --resume  で開き直せます"
ckc "一覧から選べと案内する"    "$out2" "claude --resume の一覧から選んでください"
ck  "前任は閉じた"              "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"
mk_lease sid-pred >/dev/null

echo "[3] 生きた委譲子が居ても閉じる（owner 裁定 2026-09-13）"
# 以前はここが必須条件2で、子が居ると閉じなかった。**子が生きたままの交代が正常系**であり、
# 止めているほうが不具合だという裁定で要求をやめた。数えて出し、抜けの在り処を明示して閉じる。
mk_child "%12" "%10"; printf '%%12\n' >> "$ALIVE"
set +e
# oe が PATH に在るかで案内の形が変わるので、oe だけを隠した PATH で走らせる（#621）。
# oe と同じディレクトリにある jq などは残すため、そのディレクトリは oe を除いた写し
# （ほかの実行ファイルへの symlink を並べたもの）に差し替える。
PATH_NO_OE=""; _shadow_n=0
IFS=: read -r -a _path_dirs <<< "$PATH"
for _d in "${_path_dirs[@]}"; do
  if [ -x "$_d/oe" ]; then
    _shadow_n=$((_shadow_n + 1)); _s="$_TMP_DIR/path-no-oe-$_shadow_n"; mkdir -p "$_s"
    for _f in "$_d"/*; do [ "${_f##*/}" = oe ] || ln -s "$_f" "$_s/${_f##*/}"; done
    _d="$_s"
  fi
  PATH_NO_OE="${PATH_NO_OE:+$PATH_NO_OE:}$_d"
done
out3="$(PATH="$PATH_NO_OE" "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc3=$?
set -e
ck  "隠した PATH では oe が見えず jq は見える" "no:yes" \
  "$( (PATH="$PATH_NO_OE"; command -v oe >/dev/null && echo yes || echo no) ):$( (PATH="$PATH_NO_OE"; command -v jq >/dev/null && echo yes || echo no) )"
ck  "0 で終わる"            "0" "$rc3"
ckc "件数を言う"            "$out3" "生きた委譲子が 1 件ある"
ckc "閉じない理由にしない"  "$out3" "閉じない理由にはしない"
ckc "引き受けるものとして出す" "$out3" "後継が引き受けるもの"
ckc "抜けの在り処を出す"      "$out3" "残る抜け: 生きた委譲子が自分から出す報告"
ckc "防ぎ方を出す"          "$out3" "報告の宛先は後継の pane である"
ckc "挨拶では防げないと出す" "$out3" "挨拶では防げません"
# **停止の直後がつけかえを実行する時点である。** 前任が生きているうちは guard が拒むので、
# ここでしか実行できない。間が空くほど %N が別のペインへ再利用される窓が広がる。
ckc "つけかえを実行するよう案内する" "$out3" "いま実行すること: 引き受けた子の登記を自分の下へつけかえる"
# **素の名前では案内しない。** oe-register は PATH に無いので、oe から呼ぶ形で出す。
# oe が PATH に無いときは、隣の bin/oe を指す（#621）。
ckc "実行する verb を出す"           "$out3" "oe register link"
ckc "解決できるパスで出す"       "$out3" "bin/oe register link"
ck  "PATH に無い oe-register の名前で出さない" "0" "$(printf '%s\n' "$out3" | grep -c 'oe-register link' | tr -d ' ')"
ckc "間を空けるなと言う"         "$out3" "間に別の作業を挟まないでください"
ckc "検算の見方を出す"           "$out3" "root の本数では見ません"
ck  "前任は閉じた"          "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"
rm -f "$REG"/*.json; grep -vxF -- '%12' "$ALIVE" > "$ALIVE.n" && mv "$ALIVE.n" "$ALIVE"

echo "[4] 委譲子を数えられなくても閉じる。ただし「居ない」とは書かない"
set +e
out4="$(OE_DELEGATE_STATE_DIR="" "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc4=$?
set -e
ck  "0 で終わる"          "0" "$rc4"
ckc "数えられないと言う"  "$out4" "数えられない"
nck "居ないとは言わない"  "$out4" "前任に生きた委譲子は居ない"
# **unknown を 0 として扱わない。** 数え直せていないのに案内を出さないと、
# 「確かめられていない」が「つけかえ不要」に化ける（設計SO の指摘・2026-09-14）。
ckc "unknown でもつけかえを案内する" "$out4" "いま実行すること: 引き受けた子の登記を自分の下へつけかえる"
ckc "誰を引き受けたか不明だと断る"   "$out4" "誰を引き受けたかは数え直せていません"
ckc "調べ方を示す"                   "$out4" "oe tree で前任の下を調べてから"
nck "居ない前提の文面にしない"       "$out4" "上に挙げた子の pane ごとに"
ck  "前任は閉じた"        "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"

echo "[5] 申告の項目に処分が無ければ閉じない"
mk_handoff "$HANDOFF" "sid-pred" ""
set +e
out5="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc5=$?
set -e
ck  "非0 で終わる"    "1" "$rc5"
ckc "理由を言う"      "$out5" "処分が付いていない"
ck  "前任は生きたまま" "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[6] 語彙の外の処分も通さない"
mk_handoff "$HANDOFF" "sid-pred" "たぶん済んだ"
set +e
"$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute >/dev/null 2>&1; rc6=$?
set -e
ck "非0 で終わる" "1" "$rc6"

echo "[7] 「保留ゼロ」だけ（表が空）も通さない"
mk_handoff "$HANDOFF" "sid-pred" "済んだ" 1
set +e
out7="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc7=$?
set -e
ck  "非0 で終わる" "1" "$rc7"
ckc "理由を言う"   "$out7" "項目が1つも書かれていない"
mk_handoff "$HANDOFF" "sid-pred" "済んだ"

echo "[8] 申告に出てこない open PR があれば食い違いとして閉じない"
set +e
out8="$(GH_PRS='399 draft=false 別の作業' "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc8=$?
set -e
ck  "非0 で終わる"        "1" "$rc8"
ckc "食い違いを挙げる"    "$out8" "open PR #399 に処分が付いていない"
ckc "閉じないと言う"      "$out8" "食い違っています"
ck  "前任は生きたまま"    "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[9] board の註の前任のペインに、前の generation のプロセスがいなければ閉じない"
# #577 PR-4: 以前は引き継ぎ記録（機械の節）の前任と board の註の食い違いを見ていた。いまは機械の節を
# 読まず、board の註のペインのフォアグラウンドのプロセスが lease の前の generation の binding かを見る。
BAD="$WS/.oe/badboard.md"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
printf '鮮度: 2026-09-12 / 現統括: pane `%%11`（前任 `%%77` は退任申告済み・停止待ち）\n' > "$BAD"
set +e
out9="$("$OE_HANDOFF" retire -w "$WS" --board "$BAD" --handoff "$HANDOFF" --execute 2>&1)"; rc9=$?
set -e
ck  "非0 で終わる"      "1" "$rc9"
ckc "前の generation のプロセスがいないと言う" "$out9" "前任のペイン %77 に前の generation のプロセス（pid 910）がいない"
ck  "前任は生きたまま"  "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[10] board の席が自分でなければ閉じない（先に take を通す）"
OTHER="$WS/.oe/otherseat.md"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
printf '鮮度: 2026-09-12 / 現統括: pane `%%99`（前任 `%%10` は退任申告済み・停止待ち）\n' > "$OTHER"
set +e
out10="$("$OE_HANDOFF" retire -w "$WS" --board "$OTHER" --handoff "$HANDOFF" --execute 2>&1)"; rc10=$?
set -e
ck  "非0 で終わる"    "1" "$rc10"
ckc "take を促す"     "$out10" "先に take を通す"
ck  "前任は生きたまま" "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[11] 前任と自分が同じペインなら呼び方の誤り"
set +e
TMUX_PANE='%10' "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" >/dev/null 2>&1; rc11=$?
set -e
ck "2 で終わる" "2" "$rc11"

# mtime は `date -r <file> +%s` で取る。`stat -f %m` は GNU では filesystem の情報を返して
# **成功してしまう**ので、before/after が同じ誤った値になり、書き換えを検出できない
# （lib/handoff-state.sh で同じ罠を直したのに、テストで再導入していた）。
echo "[12] --execute は検査をやり直してから閉じる（呼び出し順で見る）"
: > "$CALL_LOG"
BOARD_M_BEFORE="$(date -r "$BOARD" +%s)"
REG_FILE="$REG/$(printf '%s' '900_%11' | tr -c 'A-Za-z0-9' '_').json"
jq -cn '{pane:"%11", label:"cockpit", workspace:"", parent_pane:"", role:"child"}' > "$REG_FILE"
REG_M_BEFORE="$(date -r "$REG_FILE" +%s)"
printf '{"type":"x"}\n' > "$EV/oe-events.jsonl"
EV_M_BEFORE="$(date -r "$EV/oe-events.jsonl" +%s)"
set +e
out12="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc12=$?
set -e
ck  "0 で終わる"                "0" "$rc12"
ckc "閉じたと言う"              "$out12" "閉じました"
ckc "不在を確認したと言う"      "$out12" "不在を確認しました"
ckc "resume の案内を出す"       "$out12" "claude --resume sid-pred"
ck  "前任は不在になった"        "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
ck  "list-panes が kill-pane より先" "list-panes" "$(awk '/^tmux (list-panes|kill-pane)/{print $2; exit}' "$CALL_LOG")"
ck  "kill-pane は1回だけ"       "1" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
ckc "閉じた相手は前任だけ"      "$(grep 'kill-pane' "$CALL_LOG")" "kill-pane -t %10"

echo "[13] --execute は前任のペイン以外を変更しない"
ck "board の mtime が動かない"       "$BOARD_M_BEFORE"  "$(date -r "$BOARD" +%s)"
ck "登記の mtime が動かない"         "$REG_M_BEFORE"    "$(date -r "$REG_FILE" +%s)"
ck "イベントログの mtime が動かない" "$EV_M_BEFORE"     "$(date -r "$EV/oe-events.jsonl" +%s)"
ckc "後始末はしないと言う"           "$out12" "後始末（登記の掃除・worktree の掃除・issue の close）はしていません"
# 子0件の交代では、つけかえる相手が居ないので案内を出さない。
nck "子0件ならつけかえの案内を出さない" "$out12" "いま実行すること: 引き受けた子の登記"

echo "[14] 引き継ぎ文書が無ければ呼び方の誤り"
set +e
"$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$WS/.oe/nope.md" >/dev/null 2>&1; rc14=$?
set -e
ck "2 で終わる" "2" "$rc14"

# [12] が前任を閉じたので、ここから先のために生存状態を作り直す
printf '%%10\n%%11\n' > "$ALIVE"
mk_handoff "$HANDOFF" "sid-pred" "済んだ"

echo "[15] board が渡されなければ閉じない（観測できないまま判断しない）"
set +e
"$OE_HANDOFF" retire -w "$WS" --handoff "$HANDOFF" --execute >/dev/null 2>&1; rc15=$?
set -e
ck  "2 で終わる"       "2" "$rc15"
ck  "前任は生きたまま" "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[16] 自ペインが分からなければ閉じない（後継本人かを確かめられない）"
set +e
( unset TMUX_PANE; "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute ) >/dev/null 2>&1; rc16=$?
set -e
ck  "2 で終わる"       "2" "$rc16"
ck  "前任は生きたまま" "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[17] board の註から前任を読めなければ、閉じる相手が決まらないので呼び方の誤りとして止まる"
NONOTE="$WS/.oe/nonote.md"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
printf '鮮度: 2026-09-12 / 現統括: pane `%%11`（註に前任が書かれていない）\n' > "$NONOTE"
set +e
out17="$("$OE_HANDOFF" retire -w "$WS" --board "$NONOTE" --handoff "$HANDOFF" --execute 2>&1)"; rc17=$?
set -e
ck  "2 で終わる"        "2" "$rc17"
ckc "理由を言う"        "$out17" "board の註から前任のペインを読めません"
ck  "前任は生きたまま"  "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[18] 機械の節が PR を挙げていても読まない（照合するのは、いまの open PR）"
# #577 PR-4・owner の答え Q84: retire は機械の節を読まない。機械の節の PR は prepare の時点の値なので、
# 照合はいまの値（下の open PR の再検査）だけで行う。いまの open PR で処分を求めることは [8] と [21] が見る。
MACH="$WS/.oe/mach.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  printf -- '- 501 draft=false 機械が挙げた別の PR\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |' '| --- | --- | --- |' '| PR #392 | 済んだ | マージ済み |'
  printf '\n%s\n' '## owner が下した裁定' '-'
} > "$MACH"
set +e
out18="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$MACH" --execute 2>&1)"; rc18=$?
set -e
ck  "0 で終わる"          "0" "$rc18"
nck "機械の節の PR を照合しない" "$out18" "機械の節が挙げた PR"
ck  "前任は閉じた"        "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"

echo "[19] 閉じる直前に現れた委譲子を数え直して出す（閉じるのは止めない）"
# **最初の検査では子を見せない。** 目印を「retire の途中で必ず走る別のコマンド」に作らせる。
# 前のやり方（テストが始まる前に目印を置く）だと**最初の list-panes で既に子が見えてしまい**、
# 閉じる直前の数え直しを1度も通らないまま test が通っていた。
# retire は 子の検査 → open PR の再検査（gh を呼ぶ）→ 閉じる直前の数え直し、の順で進むので、
# gh の stub に目印を作らせれば「あとから現れた子」を作れる。
#
# **見るものが owner 裁定（2026-09-13）で変わった。** 以前は「あとから現れたら閉じない」だったが、
# 子は交代を止めないので**閉じる**。見るのは「数え直しが実際に走り、あとから現れた子を出すこと」
# である（後継が声をかける相手が変わるため）。**数え直し自体を落とすと、誰を引き受けたかが
# 出なくなる**ので、数え直しは残す。
LATE="$_TMP_DIR/late_child"
cat > "$STUB/gh" <<EOF
#!/usr/bin/env bash
touch "$LATE"
[ -n "\${GH_PRS:-}" ] && printf '%s\n' "\$GH_PRS"
exit 0
EOF
cat > "$STUB/tmux" <<EOF
#!/usr/bin/env bash
printf 'tmux %s\n' "\$*" >> "$CALL_LOG"
case "\${1:-}" in
  list-panes) . "$STUB/_panes.sh"; if [ -f "$LATE" ]; then emit_panes "\$*" '%13'; else emit_panes "\$*"; fi; exit 0 ;;
  kill-pane)  grep -vxF -- "\${3:-}" "$ALIVE" > "$ALIVE.new" && mv "$ALIVE.new" "$ALIVE"; exit 0 ;;
esac
exit 0
EOF
chmod +x "$STUB/tmux" "$STUB/gh"
rm -f "$LATE"; mk_child "%13" "%10"
: > "$CALL_LOG"
set +e
out19="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc19=$?
set -e
ck  "0 で終わる"                    "0" "$rc19"
ckc "閉じる直前の件数を出す"        "$out19" "閉じる直前の生きた委譲子: 1 件"
ckc "あとから現れた子を一覧で出す"  "$out19" "%13"
ckc "後継が引き受けると出す"        "$out19" "この子は後継が引き受ける"
ck  "kill-pane を呼ぶ"              "1" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
ck  "前任は閉じた"                  "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"
# **最初の検査では子が見えていなかったこと**を確かめる。見えていたなら、あとから現れた子を
# 数え直しで見つけたことの証拠にならない（この test は数え直しが走ることを見るためのものである）。
nck "早い方の検査には出ていない"    "$out19" "前任に生きた委譲子が 1 件ある"
rm -f "$LATE" "$REG"/*.json
cat > "$STUB/gh" <<'EOF'
#!/usr/bin/env bash
[ -n "${GH_PRS:-}" ] && printf '%s\n' "$GH_PRS"
exit 0
EOF
chmod +x "$STUB/gh"

echo "[20] 停止後の一覧が引けなければ「不在を確認した」と言わない"
FAILAFTER="$_TMP_DIR/fail_after_kill"
cat > "$STUB/tmux" <<EOF
#!/usr/bin/env bash
printf 'tmux %s\n' "\$*" >> "$CALL_LOG"
case "\${1:-}" in
  list-panes) [ -f "$FAILAFTER" ] && exit 1; . "$STUB/_panes.sh"; emit_panes "\$*"; exit 0 ;;
  kill-pane)  touch "$FAILAFTER"; exit 0 ;;
esac
exit 0
EOF
chmod +x "$STUB/tmux"
rm -f "$FAILAFTER"; : > "$CALL_LOG"
set +e
out20="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc20=$?
set -e
ck  "非0 で終わる"           "1" "$rc20"
ckc "確認できていないと言う" "$out20" "不在を確認できていません"
nck "確認したとは言わない"   "$out20" "不在を確認しました"

echo "[21] PR 番号の照合が部分一致で通らない（いまの open PR と申告）"
printf '%%10\n%%11\n' > "$ALIVE"
cat > "$STUB/tmux" <<EOF
#!/usr/bin/env bash
printf 'tmux %s\n' "\$*" >> "$CALL_LOG"
case "\${1:-}" in
  list-panes) . "$STUB/_panes.sh"; emit_panes "\$*"; exit 0 ;;
  kill-pane)  grep -vxF -- "\${3:-}" "$ALIVE" > "$ALIVE.new" && mv "$ALIVE.new" "$ALIVE"; exit 0 ;;
esac
exit 0
EOF
chmod +x "$STUB/tmux"
SUB="$WS/.oe/substr.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  printf -- '- 501 draft=false 機械が挙げた PR\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  # 申告は #3501 という**別の PR** を書いている。部分一致だと 501 に当たってしまう
  printf '%s\n' '| 項目 | 処分 | 補足 |' '| --- | --- | --- |' '| PR #3501 | 済んだ | 別の PR |'
  printf '\n%s\n' '## owner が下した裁定' '-'
} > "$SUB"
set +e
out21="$(GH_PRS='501 draft=false 機械が挙げた PR' "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$SUB" --execute 2>&1)"; rc21=$?
set -e
ck  "非0 で終わる"      "1" "$rc21"
ckc "欠落を見逃さない"  "$out21" "open PR #501 に処分が付いていない"
ck  "前任は生きたまま"  "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[22] 閉じる直前に transcript が使えなくても閉じる（表示はする）"
# 以前はここで止めていた。**「開き直せない」は取り返しのつく事象**なので、出すが止めない
# （owner 裁定 2026-09-13・2件目）。**同一性の錨は pid とコマンド名が持つ。**
mk_handoff "$HANDOFF" "sid-pred" "済んだ"
mv "$TR/sid-pred.jsonl" "$TR/sid-pred.jsonl.away"
set +e
out22="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc22=$?
set -e
mv "$TR/sid-pred.jsonl.away" "$TR/sid-pred.jsonl"
ck  "0 で終わる"            "0" "$rc22"
ckc "使えないと出す"        "$out22" "transcript: 見つからないか古すぎます"
ckc "止めないと明示する"    "$out22" "閉じるのは止めません"
ck  "前任は閉じた"          "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"

echo "[23] 前任のペインに別のプロセスがいたら閉じない（pane 番号の再利用）"
# #577 PR-4: 以前は拍動の session_id と記録を突き合わせていた。いまはペインのフォアグラウンドのプロセスが
# lease の前の generation の binding（pid と開始時刻）かを見る。拍動に頼らないので、新しいセッションが
# まだ拍動を書いていない窓でも見分けられる。
fake_proc_del 910; fake_proc_add 930 'Sat Nov  7 11:00:00 2026' claude ttys010 930
: > "$CALL_LOG"
set +e
out23="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc23=$?
set -e
ck  "非0 で終わる"            "1" "$rc23"
ckc "前任のプロセスがいないと言う" "$out23" "前任のペイン %10 に前の generation のプロセス（pid 910）がいない"
ck  "前任は生きたまま"        "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
ck  "kill-pane を呼ばない"    "0" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
fake_proc_del 930; fake_proc_add 910 "$S910" claude ttys010 910

echo "[24] 閉じる直前に session_id を引けなくても閉じる（同一性はフォアグラウンドのプロセスで見る）"
# 同じ pane に**同じ新しさ**の拍動が2つあると、拍動からは session_id を決められない。
# 閉じる相手が本人かは lease の binding とフォアグラウンドのプロセスで見るので、拍動は閉じるかどうかに効かない。
mk_beat "sid-tie-a" "%10"; mk_beat "sid-tie-b" "%10"
: > "$CALL_LOG"
set +e
out24="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc24=$?
set -e
ck  "0 で終わる"                  "0" "$rc24"
ckc "閉じる直前に確かめたと言う"  "$out24" "閉じる直前の確認: %10 のフォアグラウンドのプロセスは前の generation の binding（pid 910）である"
ck  "前任は閉じた"                "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
ck  "kill-pane を呼ぶ"            "1" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"
rm -f "$HB/sid-tie-a.json" "$HB/sid-tie-b.json" "$TR/sid-tie-a.jsonl" "$TR/sid-tie-b.jsonl"

echo "[25] 同じ pid でも開始時刻が違えば閉じない（pid の再利用）"
# pid は OS が使い回す。開始時刻まで比べるので、前任が終わって同じ pid の別のプロセスが座っても閉じない。
fake_proc_del 910; fake_proc_add 910 'Sat Nov  7 12:00:00 2026' claude ttys010 910
: > "$CALL_LOG"
set +e
out25="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc25=$?
set -e
ck  "非0 で終わる"                "1" "$rc25"
ckc "前任のプロセスがいないと言う" "$out25" "前任のペイン %10 に前の generation のプロセス（pid 910）がいない"
ck  "kill-pane を呼ばない"        "0" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
ck  "前任は生きたまま"            "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
fake_proc_del 910; fake_proc_add 910 "$S910" claude ttys010 910

echo "[26] 引き継ぎ文書に pid の行が無くても（古い形式）、lease の記録で判定して閉じる"
# #577 PR-4: 以前は pid の行が無いと閉じなかった。いまは機械の節を読まないので、文書の形に関係なく判定する。
# pid の行が無い引き継ぎ文書を作る。**「無い」を「一致した」として扱わない。**
OLDFMT="$WS/.oe/handoff-oldfmt.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  printf '%s\n' '| PR #392 | 済んだ | マージ済み |'
  printf '\n%s\n' '## owner が下した裁定'
} > "$OLDFMT"
: > "$CALL_LOG"
set +e
out26="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$OLDFMT" --execute 2>&1)"; rc26=$?
set -e
ck  "0 で終わる"                "0" "$rc26"
nck "古い形式だと言わない"      "$out26" "古い形式の引き継ぎ文書です"
ck  "kill-pane を呼ぶ"          "1" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"

echo "[27] 申告の表: escaped pipe で処分が付いたように見せられない"
# `| command \| 済んだ |  | … |` は Markdown 上では**処分欄が空**である。素朴に `-F'|'` で
# 割ると3番目の欄が `済んだ` に見えて未処分の項目が通る（実装SO の指摘・実測で再現した）。
ESCP="$WS/.oe/handoff-escpipe.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  printf '%s\n' '| command \| 済んだ |  | 処分が空である |'
  printf '\n%s\n' '## owner が下した裁定'
} > "$ESCP"
set +e
out27="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$ESCP" --execute 2>&1)"; rc27=$?
set -e
ck  "非0 で終わる"          "1" "$rc27"
ckc "処分が無いと言う"      "$out27" "処分が付いていない（または語彙の外の）項目がある"
ckc "空の処分を出して見せる" "$out27" "処分[]"
ck  "前任は生きたまま"      "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[28] 申告の表: 項目名に「項目」を含む行を見出しとして捨てない"
HDR="$WS/.oe/handoff-hdrword.md"
sed 's/| command \\| 済んだ |  | 処分が空である |/| この項目 |  | 処分が空である |/' "$ESCP" > "$HDR"
set +e
out28="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HDR" --execute 2>&1)"; rc28=$?
set -e
ck  "非0 で終わる"            "1" "$rc28"
nck "「項目が1つも無い」にしない" "$out28" "自己申告の表に項目が1つも書かれていない"
ckc "処分が無いと言う"        "$out28" "処分が付いていない（または語彙の外の）項目がある"
ck  "前任は生きたまま"        "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[29] 申告の表: 字下げされた行を黙って落とさない"
# `/^\|/` で錨を付けると、字下げされた行（Markdown では有効な表の行）が数から消える。
# **一部だけ字下げされていると、その行の未処分を見逃す**（自分で試して見つけた・2026-09-13）。
IND="$WS/.oe/handoff-indent.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  printf '%s\n' '| PR #392 | 済んだ | 字下げなし |'
  printf '%s\n' '  | PR #393 |  | 字下げあり・処分が空 |'
  printf '\n%s\n' '## owner が下した裁定'
} > "$IND"
set +e
out29="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$IND" --execute 2>&1)"; rc29=$?
set -e
ck  "非0 で終わる"            "1" "$rc29"
ckc "字下げされた行を読み取る"    "$out29" "PR #393"
ckc "処分が無いと言う"        "$out29" "処分が付いていない（または語彙の外の）項目がある"
ck  "前任は生きたまま"        "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[30] 申告の表: 項目名の literal TAB で処分が付いたように見せられない"
# 以前は「項目<TAB>処分」に直してから `awk -F'\t'` で読み直していたので、**項目名に TAB が
# あると列がずれ**、処分欄が空でも `済んだ` と読めた（実装SO の指摘・2026-09-13）。
TABP="$WS/.oe/handoff-tab.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  # **本物の TAB を1つ入れる。** `printf '%b'` で作る（`\t` を文字列のまま置くと試験にならない）。
  printf '| foo%b済んだ |  | 処分が空である |\n' '\t'
  printf '\n%s\n' '## owner が下した裁定'
} > "$TABP"
ck "fixture に本物の TAB が在る" "1" "$(grep -c "$(printf '\t')" "$TABP" | tr -d ' ')"
set +e
out30="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$TABP" --execute 2>&1)"; rc30=$?
set -e
ck  "非0 で終わる"        "1" "$rc30"
ckc "処分が無いと言う"    "$out30" "処分が付いていない（または語彙の外の）項目がある"
ck  "前任は生きたまま"    "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[31] open PR は、散文に番号を書いただけでは通らない"
# 申告の節全体を部分一致で見ていたので、**表に別の適法な行を1つ置き、散文に番号を書くだけで**
# 未処分の PR を通せた（実装SO の2レーンが独立に再現・2026-09-13）。
PROSE="$WS/.oe/handoff-prose.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '### open PR'
  printf '%s\n' '- 501 draft=false 未処分にしたい PR'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  printf '%s\n' '| PR #392 | 済んだ | これは適法な行 |'
  printf '\n%s\n' '- 返信待ち: PR #501'
  printf '\n%s\n' '## owner が下した裁定'
} > "$PROSE"
set +e
out31="$(GH_PRS='501 draft=false 未処分にしたい PR' "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$PROSE" --execute 2>&1)"; rc31=$?
set -e
ck  "非0 で終わる"                "1" "$rc31"
ckc "処分が無いと言う"            "$out31" "open PR #501 に処分が付いていない"
ckc "表の語彙の検査は通っている"  "$out31" "申告の全項目に処分が付いている（1 件）"
ck  "前任は生きたまま"            "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[32] 表の行に処分付きで書いてあれば通る（[31] の対になる確認）"
OKP="$WS/.oe/handoff-okprose.md"
sed 's/^| PR #392 | 済んだ | これは適法な行 |$/| PR #501 | 引き継ぐ | 表の行に処分付きで書いた |/' "$PROSE" > "$OKP"
set +e
out32="$(GH_PRS='501 draft=false 未処分にしたい PR' "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$OKP" 2>&1)"; rc32=$?
set -e
ck  "下見は 0 で終わる"       "0" "$rc32"
nck "PR の処分を落とさない"   "$out32" "PR #501 に処分が付いていない"

echo "[32b] #671: ほかの統括の PR は処分「担当外」で通る"
OOC="$WS/.oe/handoff-outofcharge.md"
sed 's/^| PR #392 | 済んだ | これは適法な行 |$/| PR #501 | 担当外 | 統括 beta の担当 |/' "$PROSE" > "$OOC"
set +e
out32b="$(GH_PRS='501 draft=false 未処分にしたい PR' "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$OOC" 2>&1)"; rc32b=$?
set -e
ck  "下見は 0 で終わる"               "0" "$rc32b"
ckc "担当外も処分の付いた行に数える"   "$out32b" "申告の全項目に処分が付いている（1 件）"
nck "担当外の PR を未処分にしない"     "$out32b" "PR #501 に処分が付いていない"
BADV="$WS/.oe/handoff-badvocab.md"
sed 's/^| PR #392 | 済んだ | これは適法な行 |$/| PR #501 | 担当 | 語彙の外 |/' "$PROSE" > "$BADV"
set +e
out32c="$(GH_PRS='501 draft=false 未処分にしたい PR' "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$BADV" 2>&1)"; rc32c=$?
set -e
ck  "語彙の外（担当）は通さない"       "1" "$rc32c"
ckc "語彙の外と言う"                   "$out32c" "処分が付いていない（または語彙の外の）項目がある"

echo "[33] 同一性の検査と kill のあいだに何も挟まない"
# 以前は pid の突合が子の数え直しより前にあり、**確かめてから閉じるまでに別の処理が入っていた**。
# そのあいだにペイン番号が再利用されると、確かめた相手と閉じる相手がずれる（実装SO の指摘）。
# **窓を0にはできないが、あいだに何も挟まないことは機械で見られる。**
# #577 PR-4: CALL_LOG の `kill-pane` の直前の呼び出しが、フォアグラウンドのプロセスの確認（開始時刻を
# 読む ps）であることを見る（偽の ps と tmux の呼び出しも同じ CALL_LOG に書く）。
mk_board "$BOARD"; mk_handoff "$HANDOFF" "sid-pred" "済んだ"
: > "$CALL_LOG"
set +e
FAKE_PROC_LOG="$CALL_LOG" "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute >/dev/null 2>&1
set -e
prev_call="$(awk '/^tmux kill-pane/{print prev; exit} {prev=$0}' "$CALL_LOG")"
ckc "kill の直前はフォアグラウンドのプロセスの確認" "$prev_call" "tpi-ps -o lstart= -p 910"
ck  "kill-pane は1回だけ"              "1" "$(grep -c '^tmux kill-pane' "$CALL_LOG" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"

echo "[34] 未 push の照合も散文では通らない"
# 5箇所目。**1つ取り残すと、そこだけ散文で通る**（自分で grep して見つけた・2026-09-13）。
# 未 push が在る repo 状態を作り、申告は「表に適法な行1つ + 散文に『未 push』」にする。
UP="$_TMP_DIR/ws-unpushed"; mkdir -p "$UP/.oe"
git -C "$UP" init -q 2>/dev/null || true
git -C "$UP" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null || true
git -C "$UP" branch -q -M topic 2>/dev/null || true
# 上流を持たないブランチだと「比べる相手が無い」分岐へ行くので、上流のあるブランチを作る
REMOTE="$_TMP_DIR/remote.git"; git init -q --bare "$REMOTE" 2>/dev/null || true
git -C "$UP" remote add origin "$REMOTE" 2>/dev/null || true
git -C "$UP" push -q -u origin topic 2>/dev/null || true
git -C "$UP" -c user.email=t@t -c user.name=t commit -q --allow-empty -m unpushed 2>/dev/null || true
UPH="$UP/.oe/handoff.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  printf '%s\n' '| PR #392 | 済んだ | 適法な行 |'
  printf '\n%s\n' '- 未 push のことは散文にだけ書いた'
  printf '\n%s\n' '## owner が下した裁定'
} > "$UPH"
# lib は source していないので、未 push の有無は git で直に数える（fixture が主張どおりの
# 条件を作れていることを確かめるため。ここを飛ばすと、別の理由で落ちても test が通る）。
up_ahead="$(git -C "$UP" rev-list --count '@{upstream}..HEAD' 2>/dev/null || echo 0)"
ck "fixture に未 push が1件在る" "1" "$up_ahead"
set +e
LEASE_WS="$UP" mk_lease sid-pred >/dev/null   # この場面は -w を別の workspace にするので lease も合わせる
out34="$("$OE_HANDOFF" retire -w "$UP" --board "$BOARD" --handoff "$UPH" --execute 2>&1)"; rc34=$?
mk_lease sid-pred >/dev/null
set -e
ck  "非0 で終わる"          "1" "$rc34"
ckc "散文では通らない"      "$out34" "未 push が残っているのに、処分の付いた申告の行に出てこない"
ck  "前任は生きたまま"      "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[35] PR の照合が種別をまたいで誤一致しない"
# `worktree topic-501` という処分済みの行が **PR #501 の処分としても一致**していた
# （番号だけの境界付き一致だったため・実装SO の指摘・2026-09-13）。`#<番号>` を要求する。
XK="$WS/.oe/handoff-crosskind.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '### open PR'
  printf '%s\n' '- 501 draft=false 未処分にしたい PR'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  printf '%s\n' '| worktree topic-501 | 引き継ぐ | PR の処分ではない |'
  printf '\n%s\n' '## owner が下した裁定'
} > "$XK"
set +e
out35="$(GH_PRS='501 draft=false 未処分にしたい PR' "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$XK" --execute 2>&1)"; rc35=$?
set -e
ck  "非0 で終わる"                "1" "$rc35"
ckc "PR の処分が無いと言う"       "$out35" "open PR #501 に処分が付いていない"
# shellcheck disable=SC2016  # backtick は出力に含まれる Markdown 記法で、展開させない
ckc "求める形を言う"              "$out35" '`#501` の形で書く'
ck  "前任は生きたまま"            "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[36] GFM の alignment delimiter を未処分のデータ行として数えない"
# `| :--- | :---: | ---: |` は区切り行である。以前は `^-{2,}$` だけを区切りとしていたので、
# **正当に全項目へ処分を付けた申告が恒常的に通らなかった**（fail-closed だが誤判定）。
ALGN="$WS/.oe/handoff-align.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| :--- | :---: | ---: |'
  printf '%s\n' '| PR #392 | 済んだ | 適法な行 |'
  printf '\n%s\n' '## owner が下した裁定'
} > "$ALGN"
set +e
out36="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$ALGN" 2>&1)"; rc36=$?
set -e
ck  "下見は 0 で終わる"           "0" "$rc36"
ckc "件数は1件"                   "$out36" "申告の全項目に処分が付いている（1 件）"
nck "区切り行を落とさない"        "$out36" ":---"

echo "[37] worktree を数えられなければ、無いことにしない"
# `git worktree list` の失敗を `wt_now=""` として扱っていたので、**観測できていないのに未処分の
# worktree が無いことにして閉じた**（実装SO の指摘・2026-09-13）。git でない場所を渡して作る。
NOGIT="$_TMP_DIR/not-a-repo"; mkdir -p "$NOGIT/.oe"
cp "$HANDOFF" "$NOGIT/.oe/handoff.md"
set +e
LEASE_WS="$NOGIT" mk_lease sid-pred >/dev/null   # この場面は -w を別の workspace にするので lease も合わせる
out37="$("$OE_HANDOFF" retire -w "$NOGIT" --board "$BOARD" --handoff "$NOGIT/.oe/handoff.md" --execute 2>&1)"; rc37=$?
mk_lease sid-pred >/dev/null
set -e
ck  "非0 で終わる"                "1" "$rc37"
ckc "数えられないと言う"          "$out37" "worktree を数えられなかった"
ckc "無いとは言わないと明示する"  "$out37" "未処分の worktree が無いとは言えない"
ck  "前任は生きたまま"            "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[38] 機械の節の目印が無くても、散文の値は使わず lease の記録で判定する"
# #577 PR-4: 機械の節を読まないので、目印が壊れていても止めない。散文に書かれた pid（ここでは 999）は使わない。
# 以前は `grep -m1 '^- 前任のペイン: '` を文書全体に当てていたので、**機械の節が無くても
# 同じ形の行が散文にあれば値を信用した**（実装SO の指摘・2026-09-13）。
FAKE="$WS/.oe/handoff-nomarker.md"
{
  printf '%s\n' '## 観測できる状態（目印が無い・人が手で書いた）'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `999`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  printf '%s\n' '| PR #392 | 済んだ | x |'
  printf '\n%s\n' '## owner が下した裁定'
} > "$FAKE"
: > "$CALL_LOG"
set +e
out38="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$FAKE" --execute 2>&1)"; rc38=$?
set -e
ck  "0 で終わる"                  "0" "$rc38"
nck "目印の検査をしない"          "$out38" "機械の節の目印が1組になっていません"
ckc "lease の binding で確かめる" "$out38" "前の generation の binding（pid 910）である"
ck  "kill-pane を呼ぶ"            "1" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"

echo '[39] 機械の節の open PR の書き方は判定に効かない（いまの open PR が無ければ閉じてよい）'
# `prepare` は 2026-09-13 から open PR を `- #501 draft=...` と出す（人に要求する形と揃えるため）。
# **読む側は `#` の有無どちらも受ける**（それ以前の文書も検査が走るように）。
for form in '- 501 draft=false 古い形式' '- #501 draft=false 新しい形式'; do
  FRM="$WS/.oe/handoff-form.md"
  {
    printf '%s\n' '<!-- oe-handoff:machine:begin -->'
    printf '%s\n' '## 観測できる状態'
    # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
    printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
    # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
    printf -- '- 前任の session_id: `sid-pred`\n'
    # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
    printf -- '- 前任のペインの pid: `910`\n'
    # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
    printf -- '- 前任のペインの pid のコマンド: `claude`\n'
    printf '%s\n' '### open PR'
    printf '%s\n' "$form"
    printf '%s\n' '<!-- oe-handoff:machine:end -->'
    printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
    printf '%s\n' '| 項目 | 処分 | 補足 |'
    printf '%s\n' '| --- | --- | --- |'
    printf '%s\n' '| PR #392 | 済んだ | 501 の処分は書いていない |'
    printf '\n%s\n' '## owner が下した裁定'
  } > "$FRM"
  set +e
  out39="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$FRM" 2>&1)"; rc39=$?
  set -e
  ck  "[$form] 下見は 0 で終わる" "0" "$rc39"
  nck "[$form] 機械の節の PR を照合しない" "$out39" "PR #501 に処分が付いていない"
done

echo "[40] 申告の表: 先頭パイプを省略した行も読む（未処分を黙って落とさない）"
# GFM は先頭のパイプ省略を許す。`^[ \t]*\|` で行を判定していたので、**省略した行が数から
# 消え、未処分の項目を見逃した**（実装SO の指摘・2026-09-13）。
NOLEAD="$WS/.oe/handoff-nolead.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  printf '%s\n' '| PR #392 | 済んだ | 通常の行 |'
  printf '%s\n' 'PR #501 |  | 先頭パイプ省略・処分が空'
  printf '\n%s\n' '## owner が下した裁定'
} > "$NOLEAD"
set +e
out40="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$NOLEAD" --execute 2>&1)"; rc40=$?
set -e
ck  "非0 で終わる"              "1" "$rc40"
ckc "省略形の行を読み取る"          "$out40" "PR #501 → 処分[]"
ckc "処分が無いと言う"          "$out40" "処分が付いていない（または語彙の外の）項目がある"
ck  "前任は生きたまま"          "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[41] 申告の表: コードブロック内の疑似行を実データとして受理しない"
# 4空白以上の字下げはコードブロックである。表の行として受理すると、**説明のために書いた
# 見本が申告として数えられる**（誤受理）。
CBLK="$WS/.oe/handoff-codeblock.md"
sed 's/^PR #501 |  | 先頭パイプ省略・処分が空$/    | にせの行 | 済んだ | コードブロックの中 |/' "$NOLEAD" > "$CBLK"
set +e
out41="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$CBLK" 2>&1)"; rc41=$?
set -e
ck  "下見は 0 で終わる"         "0" "$rc41"
ckc "件数は1件（にせの行を数えない）" "$out41" "申告の全項目に処分が付いている（1 件）"
nck "にせの行を読み取らない"        "$out41" "にせの行"

echo "[42] worktree の照合が部分一致で通らない"
# `grep -F` だったので、basename が別の項目の部分文字列であるだけで一致した
# （例: basename `501` が `PR #501` の行に当たる・実装SO の指摘・2026-09-13）。
# worktree を1つ足した repo を作り、申告にはその basename を含む**別の項目**だけを書く。
WTR="$_TMP_DIR/ws-wt"; mkdir -p "$WTR/.oe"
git -C "$WTR" init -q 2>/dev/null || true
git -C "$WTR" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null || true
git -C "$WTR" worktree add -q -b side "$_TMP_DIR/501" 2>/dev/null || true
wt_base="$(git -C "$WTR" worktree list | awk 'NR>1 {print $1}' | head -1 | xargs basename 2>/dev/null)"
ck "fixture の worktree の basename" "501" "$wt_base"
WTH="$WTR/.oe/handoff.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '| 項目 | 処分 | 補足 |'
  printf '%s\n' '| --- | --- | --- |'
  printf '%s\n' '| PR #501 | 済んだ | worktree の処分ではない |'
  printf '\n%s\n' '## owner が下した裁定'
} > "$WTH"
set +e
LEASE_WS="$WTR" mk_lease sid-pred >/dev/null   # この場面は -w を別の workspace にするので lease も合わせる
out42="$("$OE_HANDOFF" retire -w "$WTR" --board "$BOARD" --handoff "$WTH" --execute 2>&1)"; rc42=$?
mk_lease sid-pred >/dev/null
set -e
ck  "非0 で終わる"              "1" "$rc42"
ckc "worktree の処分が無いと言う" "$out42" "main 以外の worktree に処分が付いていない（501）"
ck  "前任は生きたまま"          "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[43] ペインの最初のプロセスがシェルでも、フォアグラウンドが前任なら閉じる（M3）"
# #577 PR-4・DJ-9: `#{pane_pid}` はペインの最初のプロセスで、シェルの中で claude を起こした形ではシェルになる。
# 以前は「確かめられない」として閉じなかった。いまはペインの端末のフォアグラウンドのプロセスを見るので、
# そこにいるのが前の generation の binding（pid と開始時刻）なら閉じてよいと判定できる。
fake_proc_add 905 'Sat Nov  7 08:59:00 2026' -bash ttys010 910
printf '905\n' > "$PIDMAP/10"; printf -- '-bash\n' > "$PSMAP/905"
mk_board "$BOARD"; mk_handoff "$HANDOFF" "sid-pred" "済んだ"
: > "$CALL_LOG"
set +e
out43="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc43=$?
set -e
ck  "0 で終わる"                    "0" "$rc43"
ckc "フォアグラウンドで確かめたと言う" "$out43" "閉じる直前の確認: %10 のフォアグラウンドのプロセスは前の generation の binding（pid 910）である"
ck  "kill-pane を呼ぶ"              "1" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"

echo "[44] シェルで始まるペインでも、フォアグラウンドの開始時刻が違えば閉じない（M3 の対）"
# 前任が終わり、同じシェルの中で別の claude が同じ pid で起きた形（pid の再利用）。開始時刻で見分ける。
fake_proc_del 910; fake_proc_add 910 'Sat Nov  7 12:00:00 2026' claude ttys010 910
: > "$CALL_LOG"
set +e
out44="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc44=$?
set -e
ck  "非0 で終わる"            "1" "$rc44"
ckc "前任のプロセスがいないと言う" "$out44" "前任のペイン %10 に前の generation のプロセス（pid 910）がいない"
ck  "kill-pane を呼ばない"    "0" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
fake_proc_del 910; fake_proc_add 910 "$S910" claude ttys010 910
fake_proc_del 905; rm -f "$PIDMAP/10" "$PSMAP/905"

echo "[45] lease の記録で交代が確かめられなければ閉じない"
# (a) lease が無い（take の前）。(b) lease に前の generation が無い（交代した記録が無い）。
# shellcheck disable=SC2031  # OE_LEASE_DIR は export 済みで、lib を読む subshell は値を変えない
rm -rf "$OE_LEASE_DIR"
# shellcheck disable=SC2031
mkdir -p "$OE_LEASE_DIR"
: > "$CALL_LOG"
set +e
out45a="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc45a=$?
set -e
ck  "(a) 非0 で終わる"          "1" "$rc45a"
ckc "(a) take を促す"           "$out45a" "自分のプロセスを binding に持つ lease が無い"
ck  "(a) kill-pane を呼ばない"  "0" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
( set +e
  # shellcheck source=../lib/lease.sh
  . "$PROJECT_DIR/lib/lease.sh"
  id="$(oe_lease_create supervisor cockpit "$WS" "" 1)"
  oe_lease_bind "$id" 0 911 "$S911" claude )
set +e
out45b="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc45b=$?
set -e
ck  "(b) 非0 で終わる"          "1" "$rc45b"
ckc "(b) 交代の記録が無いと言う" "$out45b" "前の generation（0）の記録が無い"
ck  "(b) kill-pane を呼ばない"  "0" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
mk_lease sid-pred >/dev/null

echo "[46] 申告の表: 区切り行が無い散文は表として扱わない"
# `|` を含む行が2行続くだけで表として通っていたので、**散文の行が「処分が付いた表の行」として
# 機械の照合を満たせた**（実装SO の指摘・2026-09-13。実コードで再現した）。
PROSE2="$WS/.oe/handoff-prose2.md"
{
  printf '%s\n' '<!-- oe-handoff:machine:begin -->'
  printf '%s\n' '## 観測できる状態'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペイン: `%%10`（tmux server pid `900`）\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任の session_id: `sid-pred`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid: `910`\n'
  # shellcheck disable=SC2016  # backtick は引き継ぎ文書の Markdown 記法
  printf -- '- 前任のペインの pid のコマンド: `claude`\n'
  printf '%s\n' '### open PR'
  printf '%s\n' '- #501 draft=false 未処分にしたい PR'
  printf '%s\n' '<!-- oe-handoff:machine:end -->'
  printf '\n%s\n\n' '## 前任の自己申告（人が書く）'
  printf '%s\n' '説明 a | b'
  printf '%s\n' 'PR #501 | 済んだ'
  printf '\n%s\n' '## owner が下した裁定'
} > "$PROSE2"
set +e
out46="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$PROSE2" --execute 2>&1)"; rc46=$?
set -e
ck  "非0 で終わる"              "1" "$rc46"
ckc "表として数えないと言う"    "$out46" "自己申告の表に項目が1つも書かれていない"
nck "散文を処分として扱わない"  "$out46" "申告の全項目に処分が付いている"
ck  "前任は生きたまま"          "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[47] worktree の path に空白が入っても basename を切らない"
# `git worktree list` の人間向け出力を `$1` で割っていたので、空白を含む path が途中で切れ、
# **別の basename として照合された**（実装SO の指摘・2026-09-13）。--porcelain で読む。
SPW="$_TMP_DIR/ws-space"; mkdir -p "$SPW/.oe"
git -C "$SPW" init -q 2>/dev/null || true
git -C "$SPW" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null || true
git -C "$SPW" worktree add -q -b side "$_TMP_DIR/foo bar" 2>/dev/null || true
sp_base="$(git -C "$SPW" worktree list --porcelain | sed -n 's/^worktree //p' | tail -n +2 | head -1 | xargs -0 basename 2>/dev/null || true)"
ck "fixture の basename に空白が在る" "foo bar" "$sp_base"
cp "$HANDOFF" "$SPW/.oe/handoff.md"
# 申告には `foo` だけを書く（切れた basename と一致してしまう形）。
# 入れ子の heredoc を避け、行の後ろへ1行挿す形で足す。
awk '{ print } /^\| PR #392 \| /{ print "| foo | 済んだ | 切れた basename と一致させる |" }' \
  "$SPW/.oe/handoff.md" > "$SPW/.oe/handoff.md.new" && mv "$SPW/.oe/handoff.md.new" "$SPW/.oe/handoff.md"
ck "申告に foo の行を足した" "1" "$(grep -c '^| foo | 済んだ' "$SPW/.oe/handoff.md" | tr -d ' ')"
set +e
LEASE_WS="$SPW" mk_lease sid-pred >/dev/null   # この場面は -w を別の workspace にするので lease も合わせる
out47="$("$OE_HANDOFF" retire -w "$SPW" --board "$BOARD" --handoff "$SPW/.oe/handoff.md" --execute 2>&1)"; rc47=$?
mk_lease sid-pred >/dev/null
set -e
ck  "非0 で終わる"                  "1" "$rc47"
ckc "空白込みの basename で言う"    "$out47" "main 以外の worktree に処分が付いていない（foo bar）"
ck  "前任は生きたまま"              "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[48] 閉じる直前の確認が通ったことを出す"
# 緩めたことで「引けなかった」経路が通るようになった。**一致した側も出さないと、画面で
# 区別できない**（緩めた結果を記録し損ねる形・自分で見つけた・2026-09-13）。
mk_board "$BOARD"; mk_handoff "$HANDOFF" "sid-pred" "済んだ"
set +e
out48="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc48=$?
set -e
ck  "0 で終わる"                "0" "$rc48"
ckc "確かめたと出す"            "$out48" "閉じる直前の確認: %10 のフォアグラウンドのプロセスは前の generation の binding（pid 910）である"
ckc "resume の案内を出す"       "$out48" "claude --resume sid-pred で開き直せます"
ck  "前任は閉じた"              "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"

echo "[49] 退任した generation のプロセスが retire を実行しても閉じない"
# DJ-8: 前任（退任した generation）のプロセスは、lease のいまの generation の binding ではない。
mk_board "$BOARD"; mk_handoff "$HANDOFF" "sid-pred" "済んだ"
: > "$CALL_LOG"
set +e
out49="$(CLAUDE_PID=910 "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc49=$?
set -e
ck  "非0 で終わる"              "1" "$rc49"
ckc "いまの generation でないと言う" "$out49" "自分のプロセスを binding に持つ lease が無い"
ck  "kill-pane を呼ばない"      "0" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
ck  "前任は生きたまま"          "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"

echo "[49b] lease の workspace と -w の workspace が違えば閉じない（Copilot の指摘・PR #583）"
OTHERWS="$_TMP_DIR/ws-other"; mkdir -p "$OTHERWS/.oe"
git -C "$OTHERWS" init -q 2>/dev/null || true
cp "$BOARD" "$OTHERWS/.oe/board.md"; cp "$HANDOFF" "$OTHERWS/.oe/handoff.md"
: > "$CALL_LOG"
set +e
out49b="$("$OE_HANDOFF" retire -w "$OTHERWS" --board "$OTHERWS/.oe/board.md" --handoff "$OTHERWS/.oe/handoff.md" --execute 2>&1)"; rc49b=$?
set -e
ck  "非0 で終わる"              "1" "$rc49b"
ckc "workspace が違うと言う"    "$out49b" "-w の workspace（${OTHERWS}）と違う"
ck  "kill-pane を呼ばない"      "0" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"

echo "[50] tmux server が変わっていても、プロセスの開始時刻で前任を確かめて閉じる"
# #577 PR-4・DJ-9: 以前は記録の tmux server の pid と違えば閉じなかった（ペイン番号も pid も作り直されるため）。
# いまは pid と開始時刻の組で前任のプロセスを見るので、server の世代に頼らない。
: > "$CALL_LOG"
set +e
out50="$(OE_HS_SERVER_PID="901" "$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc50=$?
set -e
ck  "0 で終わる"              "0" "$rc50"
nck "世代で止めない"          "$out50" "tmux server の世代が変わっています"
ck  "kill-pane を呼ぶ"        "1" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"

echo "[51] #495: 前任が初めて prepare を実行したときのままの申告では閉じない"
# 前の generation に控えた指紋（inherited_claim_sha256）と、いまの申告の節を比べる。前任が1文字も書いていなければ、
# 表の行に処分が付いていても、それは前の世代の申告である。
claim_sha() { awk '/^## 前任の自己申告/,/^## [^前]/' "$1" | awk 'NR == 1 || !/^## /' | { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi; } | cut -c1-64; }
note_prev() { # <sha256> — 前の generation（14）に、控えた指紋を置く
  local f
  # shellcheck disable=SC2031  # OE_LEASE_DIR は export 済みで、lib を読む subshell は値を変えない
  f="$(find "$OE_LEASE_DIR" -name '*.json' | head -1)"
  jq --arg s "$1" '.generations |= map(if .generation == 14 then .inherited_claim_sha256 = $s else . end)' "$f" > "$f.n" && mv "$f.n" "$f"
}
STOP51="自己申告の節が、前任が初めて prepare を実行したときから1文字も変わっていない"
mk_board "$BOARD"; mk_handoff "$HANDOFF" "sid-pred" "済んだ"
mk_lease sid-pred >/dev/null; note_prev "$(claim_sha "$HANDOFF")"
: > "$CALL_LOG"
set +e
out51="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc51=$?
set -e
ck  "非0 で終わる"            "1" "$rc51"
ckc "理由を言う"              "$out51" "$STOP51"
ck  "kill-pane を呼ばない"    "0" "$(grep -c 'kill-pane' "$CALL_LOG" | tr -d ' ')"
ck  "前任は生きたまま"        "1" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
# 申告の節には触らず、すぐ次の節の見出しだけを直した文書
awk '/^## 前任の自己申告/ { c = 1; print; next } c && /^## / && !d { print $0 "（直した）"; d = 1; next } { print } END { exit !d }' "$HANDOFF" > "$HANDOFF.n"; mv "$HANDOFF.n" "$HANDOFF"
set +e
out51h="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc51h=$?
set -e
ck  "次の節の見出しだけを直しても、申告を書いたとは読まない" "1" "$rc51h"
ckc "次の節の見出しだけを直したときも、理由を言う" "$out51h" "$STOP51"
mk_handoff "$HANDOFF" "sid-pred" "済んだ" 1; note_prev "$(claim_sha "$HANDOFF")"
set +e
out51b="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" 2>&1)"; rc51b=$?
set -e
ck  "表が空なら非0"           "1" "$rc51b"
ckc "表が空の理由は、いままでどおり" "$out51b" "項目が1つも書かれていない"
nck "表が空のときは、残っている申告の理由を重ねない" "$out51b" "$STOP51"
mk_handoff "$HANDOFF" "sid-pred" "引き継ぐ"
set +e
out51c="$("$OE_HANDOFF" retire -w "$WS" --board "$BOARD" --handoff "$HANDOFF" --execute 2>&1)"; rc51c=$?
set -e
ck  "申告が控えたときと違えば閉じる" "0" "$rc51c"
nck "残っている申告の理由を出さない" "$out51c" "$STOP51"
ck  "前任は閉じた"            "0" "$(grep -cxF -- '%10' "$ALIVE" | tr -d ' ')"
printf '%%10\n' >> "$ALIVE"
mk_lease sid-pred >/dev/null

echo
echo "PASS=$PASS FAIL=$FAIL"
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
