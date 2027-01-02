#!/usr/bin/env bash
# shellcheck disable=SC2031  # lib() が lib を読む subshell は OE_LEASE_DIR などの export 済みの値を変えない（#710 で lib() を足した）
set -euo pipefail

# test_handoff_prepare.sh — bin/oe-handoff prepare と lib/handoff-state.sh の検証（#390 PR-1）
#
# 見るもの:
#   (1) 機械の節だけが毎回上書きされ、人が書いた内容は保たれる（目印も重複しない）
#   (2) pane から session_id を引く逆引きが、曖昧なときに unknown へ倒れる
#       （sidecar は掃除されないので同じ pane 番号の別世代が貯まる。誤った値を書くくらいなら書かない）
#   (3) 生きた委譲子の数え方の錨が「引数の pane」であり「自ペイン」ではない
#       （数え方は変えない。数えた結果で交代を止めないのが owner 裁定 2026-09-13）
#       （自ペインで数えると後継のセッションでは常に0件になり、fail-closed が反転する）
#   (4) prepare が書くのは引き継ぎ文書と、自分の lease の退任の申告だけ（board・登記・イベントログの mtime が動かない）
#   (5) #710: 退任の申告を書けるのは binding 本人だけで、前任のペインが自分でない・lease が引けない・同じ文書を
#       ほかの統括の有効な退任の申告が指している、のどれでも何も書かずに止まる。文書を書く前に申告を消し、最後に書く
#
# fixture は runtime に printf / jq で作る（生の制御文字をソースへ置かない）。
# liveness は PATH-stub の tmux で固定する。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OE_HANDOFF="$PROJECT_DIR/bin/oe-handoff"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# #577: lease の記録を本物の置き場へ書かない。セッションの CLAUDE_PID・session_id・lease の環境も外す
# （外さないと oe-register root などが本物の置き場に lease を作る）。
export OE_LEASE_DIR="${_TMP_DIR}/lease"
# 引き継ぎ文書の置き場の env も外す（シェルの設定で export されていると、--out の無い prepare が本物の文書に書く・実装SO の指摘）
unset CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION OE_HANDOFF_FILE 2>/dev/null || true
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT

# --- stub: tmux（%10 と %11 だけ alive）/ gh（open PR なし）---
STUB_BIN="$_TMP_DIR/bin"; mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "list-panes" ]; then printf '%%10\n%%11\n'; exit 0; fi
exit 0
EOF
chmod +x "$STUB_BIN/tmux"
cat > "$STUB_BIN/gh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$STUB_BIN/gh"
# #717: 常駐の見張りは PATH の launchctl list で読む（lib/handoff-state.sh の oe_hs_watchdogs）。本物の launchd を読まないよう、失敗するだけの偽物を置く
printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB_BIN/launchctl"; chmod +x "$STUB_BIN/launchctl"
export PATH="$STUB_BIN:$PATH"

# --- #710: prepare は自分のプロセス（CLAUDE_PID）を binding に持つ統括の lease に退任の申告を書き、前任のペインの
# フォアグラウンドのプロセスが自分であることを確かめる。ps と、ペインの端末を引く tmux は偽物（fake-proc.sh）にする。
# 前任のペインとして渡す %10・%11・%16・%98・%99 は、どれも自分（pid 910）の端末を指す（session_id の書き分けを
# 試す場合を「プロセスとペインは確かめられるが session_id だけ引けない」場合として残すため）。%12 は別の claude（912）。
# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
S910='Sat Nov  7 09:00:00 2026'; S911='Sat Nov  7 10:00:00 2026'; S912='Sat Nov  7 09:30:00 2026'
S914='Sat Nov  7 11:00:00 2026'; S915='Sat Nov  7 12:00:00 2026'; S916='Sat Nov  7 13:00:00 2026'
fake_proc_add 910 "$S910" claude ttys010 910
fake_proc_add 911 "$S911" claude ttys011 911
fake_proc_add 912 "$S912" claude ttys012 912
for _p in %10 %11 %16 %98 %99; do fake_pane_add "$_p" /dev/ttys010; done
fake_pane_add %12 /dev/ttys012
lib() { ( set +e
  # shellcheck source=../lib/lease.sh
  . "$PROJECT_DIR/lib/lease.sh"; "$@" ); }

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if grep -qF -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
nck() { if grep -qF -- "$3" <<< "$2"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }

# --- 置き場 ---
HB="$_TMP_DIR/heartbeat"; mkdir -p "$HB"
REG="$_TMP_DIR/registry";  mkdir -p "$REG"
WS="$_TMP_DIR/ws";         mkdir -p "$WS/.oe"
export OE_HEARTBEAT_DIR="$HB"
export OE_DELEGATE_STATE_DIR="$REG"
export OE_HS_SERVER_PID="900"
TR="$_TMP_DIR/transcripts"; mkdir -p "$TR"
export OE_TRANSCRIPT_DIR="$TR"
NOW_EPOCH="$(date +%s)"
export OE_HS_NOW_EPOCH="$NOW_EPOCH"

mk_beat() { # mk_beat <sid> <pane> <server_pid> <ctx> [age_sec]
  # ts は「いまから <age_sec> 秒前」。古い固定値を使うと、鮮度の欠陥をテストが固定してしまう。
  local ts=$(( NOW_EPOCH - ${5:-0} ))
  jq -cn --arg p "$2" --arg s "$3" --argjson c "$4" --argjson t "$ts" \
    '{ts:$t, context_pct:$c, pane:$p, server_pid:$s}' > "$HB/$1.json"
}
reg_key() { # reg_key <pane> — 実物と同じキー（"<server_pid>_<pane>" の非英数を _ に）
  printf '%s' "900_$1" | tr -c 'A-Za-z0-9' '_'
}
mk_child() { # mk_child <pane> <parent_pane> <label> [server_pid]
  local key
  if [ -n "${4:-}" ]; then key="$(printf '%s' "$4_$1" | tr -c 'A-Za-z0-9' '_')"; else key="$(reg_key "$1")"; fi
  jq -cn --arg p "$1" --arg par "$2" --arg l "$3" \
    '{pane:$p, label:$l, workspace:"", parent_pane:$par, role:"child"}' > "$REG/${key}.json"
}
mk_transcript() { # mk_transcript <sid> [age_sec]
  # mtime の設定は perl の utime で行う。`date -r <epoch>` は BSD 専用（GNU では
  # 第1引数がファイル名）なので、GNU 環境では黙って現在時刻へ落ちて鮮度テストが
  # 何も検証しなくなる。
  local t=$(( NOW_EPOCH - ${2:-0} ))
  printf '{"type":"x"}\n' > "$TR/$1.jsonl"
  perl -e 'utime $ARGV[0], $ARGV[0], $ARGV[1] or die' "$t" "$TR/$1.jsonl"
}

source "$PROJECT_DIR/lib/handoff-state.sh"

# 自分（pid 910）を binding に持つ統括の lease。以後の prepare は CLAUDE_PID=910 で実行する。
ME_LEASE="$(lib oe_lease_create supervisor cockpit "$WS" "" 1)"
lib oe_lease_bind "$ME_LEASE" 0 910 "$S910" claude
ME_FILE="$OE_LEASE_DIR/$ME_LEASE.json"
export CLAUDE_PID=910
decl_of() { jq -r '.current_generation as $g | .generations[] | select(.generation == $g) | .retire_declaration.handoff // "none"' "$1"; }

echo "[1] session_id 逆引き: server_pid が一致する sidecar 1件 + transcript が在る → その値"
mk_beat "sid-aaa" "%10" "900" 42
mk_transcript "sid-aaa" 0
ck "一致1件で session_id を返す" "sid-aaa" "$(oe_hs_session_for_pane '%10')"
ck "その session の context% を返す" "42" "$(oe_hs_context_for_session 'sid-aaa')"

echo "[2] pane 再利用: 同じ pane に複数の世代が貯まっていても、いちばん新しい拍動を採る"
mk_beat "sid-bbb" "%10" "900" 77 7200
mk_transcript "sid-bbb" 7200
ck "古いほうは採らない" "sid-aaa" "$(oe_hs_session_for_pane '%10')"
# 実測で最も多い pane には7件貯まっていた。件数で unknown にすると、その pane では
# 交代が永久に始められない（実装SO の指摘）。件数ではなく新しさで決める。
mk_beat "sid-c1" "%10" "900" 10 9000
mk_beat "sid-c2" "%10" "900" 11 9100
mk_beat "sid-c3" "%10" "900" 12 9200
mk_beat "sid-c4" "%10" "900" 13 9300
mk_beat "sid-c5" "%10" "900" 14 9400
ck "7件貯まっても unknown にしない" "sid-aaa" "$(oe_hs_session_for_pane '%10')"
rm -f "$HB/sid-bbb.json" "$TR/sid-bbb.jsonl" "$HB"/sid-c?.json

echo "[3] server_pid が違う sidecar しか無い → unknown（別世代を掴まない）"
mk_beat "sid-old" "%11" "111" 90
ck "server_pid 不一致は採らない" "unknown" "$(oe_hs_session_for_pane '%11')"

echo "[4] sidecar が1件も無い pane → unknown"
ck "0 件は unknown" "unknown" "$(oe_hs_session_for_pane '%99')"

echo "[5] 委譲子の数え方の錨は引数の pane（自ペインではない）"
mk_child "%11" "%10" "#123 child-of-10"
ck "%10 の子を数える" "1" "$(oe_hs_children_of '%10' | grep -c '^')"
ck "%11 を親にすると0件" "0" "$(oe_hs_children_of '%11' | grep -c '^' || true)"
ckc "子の pane と label を返す" "$(oe_hs_children_of '%10')" "%11 #123 child-of-10"

echo "[6] 死んだ子は数えない（tmux に居ない pane）"
mk_child "%77" "%10" "#124 dead-child"
ck "生存する子だけ数える" "1" "$(oe_hs_children_of '%10' | grep -c '^')"
rm -f "$REG/$(reg_key '%77').json"

echo "[7] prepare: 文書を作り、機械の節を埋める"
OUT="$WS/.oe/handoff.md"
out1="$("$OE_HANDOFF" prepare -w "$WS" --out "$OUT" --predecessor '%10' 2>&1)" || true
ckc "作成を報告する" "$out1" "引き継ぎ文書を作りました"
ckc "生きた委譲子の件数を出す" "$out1" "生きた委譲子 1 件"
# **子が居ても交代は止まらない**（owner 裁定 2026-09-13）。前は「まだ交代できません」と
# 言っていたが、子が生きたままの交代が正常系である。見るのは、子を引き渡す指示が出ることと、
# 交代を止める文言が出ないことの両方である。
ckc "子を後継へ引き渡すと言う" "$out1" "後継へ子を引き渡す"
ckc "新しい報告先を伝える必要を言う" "$out1" "報告の宛先は後継の pane である"
ckc "伝えるまで防げないと言う"     "$out1" "PARENT_TMUX_PANE は差し替えられない"
nck "交代を止めない"           "$out1" "まだ交代できません"
ckc "文書にも交代は止まらないと書く" "$(cat "$OUT")" "交代は止まらない"
ckc "機械の節に見張りの節がある" "$(cat "$OUT")" "### 常駐の見張り"

echo "[8] prepare: 人が書いた内容は保たれ、目印は重複しない"
printf '\n人の節の目印 XYZ789\n' >> "$OUT"
"$OE_HANDOFF" prepare -w "$WS" --out "$OUT" --predecessor '%10' >/dev/null 2>&1 || true
ck "machine:begin は1つ" "1" "$(grep -c 'oe-handoff:machine:begin' "$OUT" | tr -d ' ')"
ck "machine:end は1つ" "1" "$(grep -c 'oe-handoff:machine:end' "$OUT" | tr -d ' ')"
ck "人が書いた行が残る" "1" "$(grep -c '人の節の目印 XYZ789' "$OUT" | tr -d ' ')"
ck "人の節の見出しが残る" "1" "$(grep -c '^## 渡らないもの' "$OUT" | tr -d ' ')"

echo "[9] prepare: 書くのは引き継ぎ文書と、自分の lease の退任の申告だけ"
BOARD="$WS/.oe/board.md"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法で、展開させない
printf '# board\n\n鮮度: 2026-09-11 / 現統括: pane `%%10`\n' > "$BOARD"
EVENTS="$_TMP_DIR/oe-events.jsonl"; printf '{"type":"child_spawned"}\n' > "$EVENTS"
b_before="$(stat -f %m "$BOARD" 2>/dev/null || stat -c %Y "$BOARD")"
e_before="$(stat -f %m "$EVENTS" 2>/dev/null || stat -c %Y "$EVENTS")"
REG_FILE="$REG/$(reg_key '%11').json"
r_before="$(stat -f %m "$REG_FILE" 2>/dev/null || stat -c %Y "$REG_FILE")"
l_before="$(jq -c 'del(.generations[].retire_declaration)' "$ME_FILE")"
set +e
OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$_TMP_DIR" \
  "$OE_HANDOFF" prepare -w "$WS" --out "$OUT" --predecessor '%10' >/dev/null 2>&1; rc9=$?
set -e
ck "#710: 0 で終わる" "0" "$rc9"
ck "#710: lease は退任の申告の欄だけが変わる" "$l_before" "$(jq -c 'del(.generations[].retire_declaration)' "$ME_FILE")"
ck "#710: 退任の申告は文書の正規化したパスを指す" "$(cd -P "$WS/.oe" && pwd)/handoff.md" "$(decl_of "$ME_FILE")"
ck "#710: lease の置き場にほかのファイルを増やさない" "1" "$(find "$OE_LEASE_DIR" -name '*.json' | grep -c .)"
ck "board の mtime が動かない"   "$b_before" "$(stat -f %m "$BOARD" 2>/dev/null || stat -c %Y "$BOARD")"
ck "イベントログの mtime が動かない" "$e_before" "$(stat -f %m "$EVENTS" 2>/dev/null || stat -c %Y "$EVENTS")"
ck "登記の mtime が動かない"     "$r_before" "$(stat -f %m "$REG_FILE" 2>/dev/null || stat -c %Y "$REG_FILE")"

echo "[10] session_id が引けなくても交代は止めない。ただし引けなかったことは書く"
# **owner 裁定（2026-09-13・2件目）で緩めた。** 以前は「停止が取り消せない」を根拠に
# 交代そのものを止めていたが、復帰の手段は別に在る（`claude --resume` の一覧から選ぶ 等）。
# **引けなかったことは出すが、交代の可否には効かせない。**
OUT2="$WS/.oe/handoff2.md"
rc2=0; out2="$("$OE_HANDOFF" prepare -w "$WS" --out "$OUT2" --predecessor '%99' 2>&1)" || rc2=$?
ck "#710: プロセスとペインを確かめられれば 0 で終わる" "0" "$rc2"
ckc "画面で引けないと言う"   "$out2" "session_id は引けていません"
ckc "交代は止まらないと言う" "$out2" "交代は止まりません"
nck "止める言い方をしない"   "$out2" "まだ交代できません"
ckc "文書にも書く"           "$(cat "$OUT2")" "この状態でも交代は止まらない"

echo "[11] 呼び方の誤りと目印の欠落"
set +e
"$OE_HANDOFF" bogus >/dev/null 2>&1; rc_bogus=$?
"$OE_HANDOFF" >/dev/null 2>&1; rc_none=$?
"$OE_HANDOFF" -h >/dev/null 2>&1; rc_help=$?
printf '# 目印を消した文書\n' > "$WS/.oe/broken.md"
"$OE_HANDOFF" prepare -w "$WS" --out "$WS/.oe/broken.md" --predecessor '%10' >/dev/null 2>&1; rc_broken=$?
set -e
ck "未知の subcommand は 2" "2" "$rc_bogus"
ck "subcommand 無しは 2"    "2" "$rc_none"
ck "-h は 0"                "0" "$rc_help"
ck "目印の無い文書は 2"      "2" "$rc_broken"

echo "[12] 子を数えられないときは 0 件に化かさない（fail-closed のまま）"
OUT3="$WS/.oe/handoff3.md"
out3="$(OE_DELEGATE_STATE_DIR="" "$OE_HANDOFF" prepare -w "$WS" --out "$OUT3" --predecessor '%10' 2>&1)" || true
ckc "件数を unknown と言う" "$out3" "生きた委譲子 unknown 件"
# 数えられないことも交代を止めない（子が止めないので、数えられないことも止めない）。
# ただし**0 件に化かさない**ことは変わらない。
nck "数えられなくても交代を止めない" "$out3" "まだ交代できません"
nck "0 件に化かさない"               "$out3" "生きた委譲子 0 件"
ckc "文書にも数えられなかったと書く" "$(cat "$OUT3")" "数えられませんでした"

echo "[13] upstream の無いブランチで「未 push 0 件」と言わない"
NOUP="$_TMP_DIR/noup"; mkdir -p "$NOUP"
git -C "$NOUP" init -q 2>/dev/null || true
git -C "$NOUP" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null || true
ckc "unknown と言う" "$(oe_hs_repo_state "$NOUP")" "unpushed=unknown(no-upstream)"

echo "[14] 拍動だけでは足りない: transcript が無ければ unknown"
mk_beat "sid-nots" "%11" "900" 30
ck "transcript 不在は unknown" "unknown" "$(oe_hs_session_for_pane '%11')"

echo "[15] transcript が古ければ unknown（pane 再利用で残った旧世代を掴まない）"
mk_transcript "sid-nots" 999999
ck "古い transcript は採らない" "unknown" "$(OE_HS_RESUME_MAX_AGE_SEC=3600 oe_hs_session_for_pane '%11')"
ck "窓を広げれば採る" "sid-nots" "$(OE_HS_RESUME_MAX_AGE_SEC=99999999 OE_HS_BEAT_MAX_AGE_SEC=99999999 oe_hs_session_for_pane '%11')"
rm -f "$HB/sid-nots.json" "$TR/sid-nots.jsonl"

echo "[16] 旧 server の登記は子に数えない（pane 番号が再利用されている）"
mk_child "%11" "%10" "#999 old-server-child" "111"
ck "現 server の分だけ数える" "1" "$(oe_hs_children_of '%10' | grep -c '^')"
rm -f "$REG/$(printf '%s' '111_%11' | tr -c 'A-Za-z0-9' '_').json"

echo "[17] tmux が引けないときは「子0件」に化かさない"
NOTMUX="$_TMP_DIR/notmux"; mkdir -p "$NOTMUX"
set +e
# shellcheck disable=SC2030  # この subshell の PATH は、この行の検査のためだけに変える（#710 で、あとの [41] が PATH を読むので出るようになった）
( PATH="$NOTMUX:/usr/bin:/bin" ; export PATH ; oe_hs_children_of '%10' >/dev/null 2>&1 ) ; rc_notmux=$?
set -e
ck "tmux 不在では失敗を返す（0 件としない）" "2" "$rc_notmux"

echo "[18] 目印が壊れている文書は、書き換える前に落とす"
OUT4="$WS/.oe/handoff4.md"
{ printf '%s\n' '<!-- oe-handoff:machine:end -->'; printf '%s\n' '人の節 KEEPME'; printf '%s\n' '<!-- oe-handoff:machine:begin -->'; } > "$OUT4"
before4="$(cat "$OUT4")"
set +e
"$OE_HANDOFF" prepare -w "$WS" --out "$OUT4" --predecessor '%10' >/dev/null 2>&1; rc_order=$?
set -e
ck "順序が逆なら 2 で落ちる" "2" "$rc_order"
ck "文書を壊さない" "$before4" "$(cat "$OUT4")"
OUT5="$WS/.oe/handoff5.md"
{ printf '%s\n' '<!-- oe-handoff:machine:begin -->'; printf '%s\n' '<!-- oe-handoff:machine:begin -->'; printf '%s\n' '<!-- oe-handoff:machine:end -->'; } > "$OUT5"
before5="$(cat "$OUT5")"
set +e
"$OE_HANDOFF" prepare -w "$WS" --out "$OUT5" --predecessor '%10' >/dev/null 2>&1; rc_dup=$?
set -e
ck "目印が重複していたら 2 で落ちる" "2" "$rc_dup"
ck "重複でも文書を壊さない" "$before5" "$(cat "$OUT5")"

echo "[19] repo 節はブランチの名前を名乗り、open PR は workspace の中で引く"
ckc "branch= を出す" "$(oe_hs_repo_state "$NOUP")" "branch="
ckc "workspace が無ければ unknown" "$(oe_hs_open_prs "$_TMP_DIR/nonexistent")" "unknown workspace-not-found"

echo "[20] 拍動が古ければ unknown（pane がすぐ再利用され、新セッションがまだ拍動を書いていない場合）"
mk_beat "sid-oldbeat" "%11" "900" 55 999999
mk_transcript "sid-oldbeat" 0
ck "古い拍動は採らない" "unknown" "$(oe_hs_session_for_pane '%11')"
ck "窓を広げれば採る" "sid-oldbeat" "$(OE_HS_BEAT_MAX_AGE_SEC=99999999 oe_hs_session_for_pane '%11')"
rm -f "$HB/sid-oldbeat.json" "$TR/sid-oldbeat.jsonl"

echo "[21] 壊れた登記を「子が居ない」として扱わない"
printf 'not json at all\n' > "$REG/$(reg_key '%12').json"
set +e
oe_hs_children_of '%10' >/dev/null 2>&1; rc_broken_reg=$?
set -e
ck "読めない登記があれば失敗を返す" "2" "$rc_broken_reg"
rm -f "$REG/$(reg_key '%12').json"

echo "[22] session_id が引けなくても「次は start」と言う（owner 裁定 2026-09-13・2件目）"
# 以前は子のゲートと対称にして「次は start」と言わなかった。**両方とも緩めたので、
# ここで止める理由は無い。** 引けなかったことは併記する。
OUT6="$WS/.oe/handoff6.md"
rc6=0; out6="$("$OE_HANDOFF" prepare -w "$WS" --out "$OUT6" --predecessor '%11' 2>&1)" || rc6=$?
ck "#710: プロセスとペインを確かめられれば 0 で終わる（[22]）" "0" "$rc6"
ckc "start を勧める（-w と --handoff を付ける・#710）" "$out6" "oe handoff start -w '"
ck  "案内の start の行はoe から呼ぶ形で、PATH に無い oe-handoff の名前を使わない（Copilot）" "0" "$(printf '%s\n' "$out6" | grep -c '^ *oe-handoff start' | tr -d ' ')"
ckc "引けないことも書く"     "$out6" "session_id は引けていません"
nck "止める言い方をしない"   "$out6" "まだ交代できません"

echo "[23] 一時ファイルを残さない"
ck "tmp が残らない"     "0" "$(find "$WS/.oe" -name '*.tmp.*' 2>/dev/null | grep -c '^' | tr -d ' ')"
ck "staging が残らない" "0" "$(find "$WS/.oe" -name '*.machine.*' 2>/dev/null | grep -c '^' | tr -d ' ')"

echo "[24] 目印の判定は検査と置換で同じ規則（空白が付いた目印を受理しない）"
OUT7="$WS/.oe/handoff7.md"
{ printf '%s\n' '<!-- oe-handoff:machine:begin -->'; printf '%s\n' '人の節 KEEP7'; printf ' %s\n' '<!-- oe-handoff:machine:end -->'; } > "$OUT7"
before7="$(cat "$OUT7")"
set +e
"$OE_HANDOFF" prepare -w "$WS" --out "$OUT7" --predecessor '%10' >/dev/null 2>&1; rc_sp=$?
set -e
ck "空白付きの目印は通さない" "2" "$rc_sp"
ck "人の節を消さない" "$before7" "$(cat "$OUT7")"

echo "[25] 引き継ぎ文書の権限を umask 任せにしない"
OUT8="$WS/.oe/handoff8.md"
( umask 022; "$OE_HANDOFF" prepare -w "$WS" --out "$OUT8" --predecessor '%10' >/dev/null 2>&1 ) || true
ck "新規作成は 600" "600" "$(stat -f %Lp "$OUT8" 2>/dev/null || stat -c %a "$OUT8")"

echo "[26] 拍動の古さを文書に出す（人が判断できるように）"
ckc "古さの行がある" "$(cat "$OUT")" "前任の拍動の古さ"

echo "[27] 拍動の ts が同率なら「決められない」として unknown"
mk_beat "sid-t1" "%13" "900" 10 100
mk_beat "sid-t2" "%13" "900" 11 100
mk_transcript "sid-t1" 0; mk_transcript "sid-t2" 0
ck "同率は曖昧扱い" "unknown" "$(oe_hs_session_for_pane '%13')"
rm -f "$HB/sid-t1.json" "$HB/sid-t2.json" "$TR/sid-t1.jsonl" "$TR/sid-t2.jsonl"

echo "[27b] 登記の置き場が**存在しない**ときは「子0件」にしない"
# **「読めない」とは別の経路である。** 以前はこの分岐だけ rc=0・0件を返しており、
# `OE_DELEGATE_STATE_DIR=""` と `chmod 000` は 2 を返すのに、**path を取り違えただけのときは
# 静かに0件として通っていた**（実装SO の指摘・2026-09-13）。空のディレクトリが返す正当な0件と
# 区別できる形になっていることも、同じ節で見る。
NOSUCH="$_TMP_DIR/no-such-registry"
[ -e "$NOSUCH" ] && rm -rf "$NOSUCH"
set +e
( OE_DELEGATE_STATE_DIR="$NOSUCH" oe_hs_children_of '%10' >/dev/null 2>&1 ); rc_nodir=$?
set -e
ck "存在しない置き場は失敗を返す" "2" "$rc_nodir"
EMPTYREG="$_TMP_DIR/empty-registry"; mkdir -p "$EMPTYREG"
set +e
( OE_DELEGATE_STATE_DIR="$EMPTYREG" oe_hs_children_of '%10' >/dev/null 2>&1 ); rc_emptydir=$?
set -e
ck "空の置き場は正当な0件（rc=0）" "0" "$rc_emptydir"
ck "空の置き場の出力は空"          "0" "$(OE_DELEGATE_STATE_DIR="$EMPTYREG" oe_hs_children_of '%10' 2>/dev/null | grep -c '^' | tr -d ' ')"
# **prepare の表示でも 0 件に化かさないことを見る**（lib の rc だけでは呼ぶ側の扱いが分からない）。
OUT27B="$WS/.oe/handoff27b.md"
out27b="$(OE_DELEGATE_STATE_DIR="$NOSUCH" "$OE_HANDOFF" prepare -w "$WS" --out "$OUT27B" --predecessor '%10' 2>&1)" || true
ckc "unknown と言う"       "$out27b" "生きた委譲子 unknown 件"
nck "0 件と言わない"       "$out27b" "生きた委譲子 0 件"
ckc "文書にも0件と書かない" "$(cat "$OUT27B")" "0 件ではありません"

echo "[28] 登記の置き場が読めないときは「子0件」にしない"
UNREAD="$_TMP_DIR/unreadable"; mkdir -p "$UNREAD"; chmod 000 "$UNREAD"
set +e
( OE_DELEGATE_STATE_DIR="$UNREAD" oe_hs_children_of '%10' >/dev/null 2>&1 ); rc_unread=$?
set -e
chmod 755 "$UNREAD"
ck "読めない置き場は失敗を返す" "2" "$rc_unread"

echo "[29] 必須の項目が欠けた登記も「数えられない」扱い"
printf '{"label":"no-pane","parent_pane":"%%10"}\n' > "$REG/$(reg_key '%14').json"
set +e
oe_hs_children_of '%10' >/dev/null 2>&1; rc_missing=$?
set -e
ck "pane が無い登記は失敗を返す" "2" "$rc_missing"
rm -f "$REG/$(reg_key '%14').json"

echo "[30] transcript の置き場は既存のノブ（OE_TRANSCRIPT_DIR）で動く"
ALT_TR="$_TMP_DIR/alt-transcripts"; mkdir -p "$ALT_TR"
mk_beat "sid-alt" "%15" "900" 20 10
printf '{"type":"x"}\n' > "$ALT_TR/sid-alt.jsonl"
perl -e 'utime $ARGV[0], $ARGV[0], $ARGV[1] or die' "$NOW_EPOCH" "$ALT_TR/sid-alt.jsonl"
ck "別の置き場を指せば引ける" "sid-alt" "$(OE_TRANSCRIPT_DIR="$ALT_TR" oe_hs_session_for_pane '%15')"
ck "既定の置き場には無いので unknown" "unknown" "$(oe_hs_session_for_pane '%15')"
rm -f "$HB/sid-alt.json"

echo "[31] unknown の理由が文書に出る（実装と食い違う説明を書かない）"
mk_beat "sid-stale" "%16" "900" 60 999999
mk_transcript "sid-stale" 0
OUT9="$WS/.oe/handoff9.md"
"$OE_HANDOFF" prepare -w "$WS" --out "$OUT9" --predecessor "%16" >/dev/null 2>&1 || true
ckc "拍動が古いと書く" "$(cat "$OUT9")" "拍動が古い"
if grep -qF '別世代が複数ある' "$OUT9"; then
  echo "  FAIL: 古い説明（別世代が複数ある）を書かない"; FAIL=$((FAIL+1))
else
  echo "  PASS: 古い説明（別世代が複数ある）を書かない"; PASS=$((PASS+1))
fi
rm -f "$HB/sid-stale.json" "$TR/sid-stale.jsonl"

echo "[32] 拍動が1件も無いときの理由も書き分ける"
OUT10="$WS/.oe/handoff10.md"
"$OE_HANDOFF" prepare -w "$WS" --out "$OUT10" --predecessor '%98' >/dev/null 2>&1 || true
ckc "拍動が1件も無いと書く" "$(cat "$OUT10")" "拍動が1件も無い"

echo "[33] repo の値が呼び出し側の pipefail に依存しない"
NOGIT="$_TMP_DIR/notgit"; mkdir -p "$NOGIT"
ck "pipefail ありで unknown" "worktrees=unknown" "$( set -o pipefail; oe_hs_repo_state "$NOGIT" | grep -oE 'worktrees=[a-z0-9(-]+' )"
ck "pipefail なしでも unknown" "worktrees=unknown" "$( set +o pipefail; oe_hs_repo_state "$NOGIT" | grep -oE 'worktrees=[a-z0-9(-]+' )"

echo "[34] 壊れた登記を読んでも生の警告を stderr に出さない"
printf 'not json\n' > "$REG/$(reg_key '%17').json"
errout="$( oe_hs_children_of '%10' 2>&1 >/dev/null )" || true
if grep -qiE 'ヌルバイト|null byte' <<< "$errout"; then
  echo "  FAIL: NUL の警告を出さない"; FAIL=$((FAIL+1))
else
  echo "  PASS: NUL の警告を出さない"; PASS=$((PASS+1))
fi
rm -f "$REG/$(reg_key '%17').json"

echo "[35] 差し替えた結果が空でないことを被せる前に確かめる"
ckc "機械の節に見出しがある" "$(cat "$OUT")" "## 観測できる状態"
ck "機械の節が空でない" "1" "$(awk '/oe-handoff:machine:begin/{f=1;next} /oe-handoff:machine:end/{f=0} f&&NF{c++} END{print (c>3)?1:0}' "$OUT")"

echo "[36] 拍動の古さが取れないときに「unknown 秒前」と書かない"
if grep -qF 'unknown 秒前' "$OUT10"; then
  echo "  FAIL: unknown に単位を付けない"; FAIL=$((FAIL+1))
else
  echo "  PASS: unknown に単位を付けない"; PASS=$((PASS+1))
fi

echo "[37] #710: 退任の申告を書けないときは、引き継ぎ文書も lease も書かずに止まる"
# 止まる場合ごとに、まだ無い文書のパスを渡し、文書ができないことと、lease の記録が1バイトも変わらないことを見る。
stop_case() { # stop_case <名前> <期待の rc> <期待の文言> <env に渡す語（空白区切り・無ければ ""）> <prepare の引数...>
  local name="$1" want_rc="$2" want_msg="$3" envs="$4" o r=0 out_path
  shift 4
  out_path="$WS/.oe/stop-$(printf '%s' "$name" | tr -c 'A-Za-z0-9' '_').md"
  cp "$ME_FILE" "$_TMP_DIR/me.before"
  # shellcheck disable=SC2086  # envs は空白で区切った env の語の並びとして分ける
  o="$(env $envs "$OE_HANDOFF" prepare -w "$WS" --out "$out_path" "$@" 2>&1)" || r=$?
  ck "$name: 終了コード" "$want_rc" "$r"
  ckc "$name: 理由を言う" "$o" "$want_msg"
  ck "$name: 文書を作らない" "absent" "$([ -e "$out_path" ] && echo present || echo absent)"
  ck "$name: lease を書き換えない" "0" "$(cmp -s "$_TMP_DIR/me.before" "$ME_FILE"; echo $?)"
}
stop_case "期限の設定が正の整数でない" 2 "OE_LEASE_DECLARATION_TTL_SEC が正の整数ではありません" "OE_LEASE_DECLARATION_TTL_SEC=abc" --predecessor %10
stop_case "CLAUDE_PID が無い" 1 "CLAUDE_PID が無い" "-u CLAUDE_PID" --predecessor %10
stop_case "binding でないプロセス（lease が無い）" 1 "oe register root で席を取り" "CLAUDE_PID=911" --predecessor %13
stop_case "前任のペインが自分でない" 1 "が自分（pid 910）ではありません" "" --predecessor %12
stop_case "前任のペインを確かめられない" 1 "フォアグラウンドのプロセスを確かめられません" "" --predecessor %55
# resume のあと: session_id で引ける lease はあるが binding が前のプロセス（910）のまま
lib oe_lease_register_session "$ME_LEASE" sid-me 910 "$S910"
cp "$ME_FILE" "$_TMP_DIR/me.sid"
fake_pane_add %13 /dev/ttys011
stop_case "resume のあと（binding が前のプロセス）" 1 "oe recover で binding を自分に更新して" "CLAUDE_PID=911 CLAUDE_CODE_SESSION_ID=sid-me" --predecessor %13
# 退任済み: 911 が binding だった generation を、後継（912）が進めたあと
RET="$(lib oe_lease_create supervisor retired-one "$WS" "" 1)"; lib oe_lease_bind "$RET" 0 911 "$S911" claude
lib oe_lease_register_session "$RET" sid-ret 911 "$S911"
lib oe_lease_declare_retire "$RET" 911 "$S911" "$WS/.oe/ret.md"
lib oe_lease_advance "$RET" "$(lib oe_lease_epoch "$RET")" planned 912 "$S912" claude "$WS/.oe/ret.md" >/dev/null
stop_case "退任した generation の binding" 1 "prepare はもう一度実行できません" "CLAUDE_PID=911" --predecessor %13
rc_ret=0; o_ret="$(CLAUDE_PID=911 "$OE_HANDOFF" prepare -w "$WS" --out "$WS/.oe/stop-ret2.md" --predecessor %13 2>&1)" || rc_ret=$?
ck  "退任した generation の binding: もう一度実行しても 1 で止まる" "1" "$rc_ret"
ckc "退任した generation の binding: 自己申告の節を手で直す案内" "$o_ret" "「前任の自己申告」の節を手で直し"
# 退任した generation の会話を claude --resume で開き直した（プロセスは新しい 914）。退任済みの案内を出す（実装SO の指摘）
fake_proc_add 914 "$S914" claude ttys014 914
stop_case "resume のあとで、session_id が退任した generation のもの" 1 "の退任した generation 1 のものです" "CLAUDE_PID=914 CLAUDE_CODE_SESSION_ID=sid-ret" --predecessor %13
lib oe_lease_close "$RET"
# 委譲の lease を binding に持つプロセス
DEL="$(lib oe_lease_create delegation '#710' "$WS" "" 1)"; lib oe_lease_bind "$DEL" 0 911 "$S911" claude
stop_case "委譲の lease の binding" 1 "統括の lease ではありません" "CLAUDE_PID=911" --predecessor %13
lib oe_lease_close "$DEL"

echo "[38] #710: 文書を書く前に退任の申告を消し、最後のステップで書く（再実行は書き直す）"
OUTA="$WS/.oe/handoff-a.md"
set +e
OE_LEASE_NOW_EPOCH=$((NOW_EPOCH - 60)) "$OE_HANDOFF" prepare -w "$WS" --out "$OUTA" --predecessor %10 >/dev/null 2>&1; rca=$?
set -e
ck "1回目は 0" "0" "$rca"
OUTA_ABS="$(cd -P "$WS/.oe" && pwd)/handoff-a.md"
ck "1回目の退任の申告は文書 A を指す" "$OUTA_ABS" "$(decl_of "$ME_FILE")"
d1="$(jq -r '.generations[-1].retire_declaration.declared_at' "$ME_FILE")"
printf '\n人の節の目印 A1\n' >> "$OUTA"
set +e
"$OE_HANDOFF" prepare -w "$WS" --out "$OUTA" --predecessor %10 >/dev/null 2>&1; rca2=$?
set -e
ck "再実行も 0" "0" "$rca2"
ck "再実行は退任の申告を書き直す（declared_at が新しくなる）" "1" "$([ "$(jq -r '.generations[-1].retire_declaration.declared_at' "$ME_FILE")" != "$d1" ] && echo 1 || echo 0)"
ck "再実行でも人が書いた節は残る" "1" "$(grep -c '人の節の目印 A1' "$OUTA" | tr -d ' ')"
# 消したあとに止まった: 目印の壊れた文書で止まると、申告は消えたまま（前の文書 A も指さない）
printf '# 目印を消した文書\n' > "$WS/.oe/broken2.md"
set +e
"$OE_HANDOFF" prepare -w "$WS" --out "$WS/.oe/broken2.md" --predecessor %10 >/dev/null 2>&1; rcb=$?
set -e
ck "目印の壊れた文書は 2" "2" "$rcb"
ck "消したあとに止まると、退任の申告は無い" "none" "$(decl_of "$ME_FILE")"
set +e
"$OE_HANDOFF" prepare -w "$WS" --out "$OUTA" --predecessor %10 >/dev/null 2>&1; rca3=$?
set -e
ck "もう一度実行すると退任の申告がまた文書 A を指す" "0:$OUTA_ABS" "$rca3:$(decl_of "$ME_FILE")"

echo "[39] #710: 同じ文書を、ほかの統括の有効な退任の申告が指していれば、消す前に止まる"
OTH="$(lib oe_lease_create supervisor other "$WS" "" 1)"; lib oe_lease_bind "$OTH" 0 912 "$S912" claude
OUTS="$WS/.oe/shared.md"; cp "$PROJECT_DIR/templates/handoff.md.template" "$OUTS"; printf '\nA の人の節\n' >> "$OUTS"
OUTS_ABS="$(cd -P "$WS/.oe" && pwd)/shared.md"
OE_LEASE_NOW_EPOCH="$NOW_EPOCH" lib oe_lease_declare_retire "$OTH" 912 "$S912" "$OUTS_ABS"
cp "$OUTS" "$_TMP_DIR/shared.before"; cp "$ME_FILE" "$_TMP_DIR/me.before39"; cp "$OE_LEASE_DIR/$OTH.json" "$_TMP_DIR/oth.before"
rcs=0; os="$("$OE_HANDOFF" prepare -w "$WS" --out "$OUTS" --predecessor %10 2>&1)" || rcs=$?
ck "1 で止まる" "1" "$rcs"
ckc "相手の lease の ID を出す" "$os" "$OTH"
ckc "別の置き場を --out で渡すよう言う" "$os" "別の置き場を --out で渡して"
ck "共有の文書を1バイトも書き換えない" "0" "$(cmp -s "$_TMP_DIR/shared.before" "$OUTS"; echo $?)"
ck "自分の lease を書き換えない（前の退任の申告は文書 A を指したまま）" "0:$OUTA_ABS" "$(cmp -s "$_TMP_DIR/me.before39" "$ME_FILE"; echo $?):$(decl_of "$ME_FILE")"
ck "相手の lease を書き換えない" "0" "$(cmp -s "$_TMP_DIR/oth.before" "$OE_LEASE_DIR/$OTH.json"; echo $?)"
OUTS_UP="$WS/.oe/SHARED.md"
if [ "$OUTS_UP" -ef "$OUTS" ]; then
  rcu=0; ou="$("$OE_HANDOFF" prepare -w "$WS" --out "$OUTS_UP" --predecessor %10 2>&1)" || rcu=$?
  ck "大文字と小文字だけ違うパスでも止まる" "1:0" "$rcu:$(cmp -s "$_TMP_DIR/shared.before" "$OUTS"; echo $?)"
  ckc "大文字と小文字だけ違うパスでも相手の lease を出す" "$ou" "別の統括（lease ${OTH}）の有効な退任の申告が"
else
  echo "  SKIP: 大文字と小文字を区別するファイルシステムなので、大文字と小文字だけ違うパスの場合は回さない"
fi
ck "期限の切れた申告は止めない" "0" "$(OE_LEASE_NOW_EPOCH=$((NOW_EPOCH + 7200)) "$OE_HANDOFF" prepare -w "$WS" --out "$OUTS" --predecessor %10 >/dev/null 2>&1; echo $?)"
lib oe_lease_close "$OTH"

echo "[40] #710: symlink の直後に .. があるパスでは、mv が書いた場所を退任の申告に書く"
mkdir -p "$WS/real/sub"; ln -s "$WS/real/sub" "$WS/lnk"
set +e
"$OE_HANDOFF" prepare -w "$WS" --out "$WS/lnk/../via-link.md" --predecessor %10 >/dev/null 2>&1; rcl=$?
set -e
ck "0 で終わる" "0" "$rcl"
ck "文書は symlink の先の親（real）に置かれる" "present" "$([ -f "$WS/real/via-link.md" ] && echo present || echo absent)"
ck "退任の申告は mv が書いた場所を指す" "$(cd -P "$WS/real" && pwd)/via-link.md" "$(decl_of "$ME_FILE")"

echo "[41] #710: ひな形は cp で直に書かない（在れば失敗する作り方で置く）"
# ここで見るのは作り方である。在れば失敗する作り方（noclobber）では、在るかを確かめるのと開くのが1回の open で済むので、
# 間に割り込む形は試験で作れない。作り方を外すと、在る文書の人の節がひな形で消えるので、「人の節を消さない」の
# 確かめ（[1] ほか）が落ちる（実装SO の1回目で、作り方を外した写しで確かめた）。cp の偽物は、呼ばれると先に人の節の
# 入った文書を書いてから本物の cp を呼ぶ。ひな形を cp で直に書く作りなら、人の節がひな形で消える。
CPSHIM="$_TMP_DIR/cpshim"; mkdir -p "$CPSHIM"
cat > "$CPSHIM/cp" <<'EOF'
#!/usr/bin/env bash
printf 'cp %s\n' "$*" >> "$CP_LOG"
dst="${*: -1}"
{ cat "$CP_HUMAN_SRC"; } > "$dst" 2>/dev/null || true
exec /bin/cp "$@"
EOF
chmod +x "$CPSHIM/cp"
OUTR="$WS/.oe/race.md"
cp "$PROJECT_DIR/templates/handoff.md.template" "$_TMP_DIR/human.md"; printf '\n人の節の目印 RACE\n' >> "$_TMP_DIR/human.md"
set +e
CP_LOG="$_TMP_DIR/cp.log" CP_HUMAN_SRC="$_TMP_DIR/human.md" PATH="$CPSHIM:$PATH" "$OE_HANDOFF" prepare -w "$WS" --out "$OUTR" --predecessor %10 >/dev/null 2>&1; rcr=$?
set -e
ck "0 で終わる" "0" "$rcr"
ck "ひな形を置くときに cp を呼ばない" "" "$(cat "$_TMP_DIR/cp.log" 2>/dev/null || true)"
ck "文書ができる" "present" "$([ -f "$OUTR" ] && echo present || echo absent)"

echo "[42] #710: 退任の申告を消せないときは、lib の終了コードと次の手を出す（実装SO の指摘）"
mkdir "$ME_FILE.lock"; cp "$ME_FILE" "$_TMP_DIR/me.before42"
rc42=0; o42="$(OE_LEASE_LOCK_RETRY=1 "$OE_HANDOFF" prepare -w "$WS" --out "$WS/.oe/lock42.md" --predecessor %10 2>&1)" || rc42=$?
rmdir "$ME_FILE.lock"
ck  "ロックを取れなければ 1 で止まる" "1" "$rc42"
ckc "lib の終了コード 4 を出す" "$o42" "rc 4"
ckc "少し待ってもう一度実行する案内" "$o42" "少し待ってから prepare をもう一度実行して"
ck  "文書を作らない" "absent" "$([ -e "$WS/.oe/lock42.md" ] && echo present || echo absent)"
ck  "lease を書き換えない" "0" "$(cmp -s "$_TMP_DIR/me.before42" "$ME_FILE"; echo $?)"

echo "[43] #710: 既定の置き場は、自分のプロセスを binding に持つ lease の名前から決める（実装SO の指摘）"
# 名前のある統括がいるワークスペースで、--out を渡さず、OE_LEASE_ID も session_id も無い（whoami では引けない）
WSN="$_TMP_DIR/wsn"; mkdir -p "$WSN/.oe"
fake_proc_add 915 "$S915" claude ttys015 915; fake_pane_add %15 /dev/ttys015
fake_proc_add 916 "$S916" claude ttys016 916; fake_pane_add %16b /dev/ttys016
LNA="$(lib oe_lease_create supervisor cockpit "$WSN" "" 1 "" alpha)"; lib oe_lease_bind "$LNA" 0 915 "$S915" claude
rc43=0; o43="$(CLAUDE_PID=915 "$OE_HANDOFF" prepare -w "$WSN" --predecessor %15 2>&1)" || rc43=$?
ck  "名前のある統括の prepare は --out が無くても 0 で終わる" "0" "$rc43"
ckc "名前のある統括の prepare は退任の申告を書いたと言う" "$o43" "退任の申告を lease ${LNA} に書きました"
ckc "start には -w と --handoff を付け、引用符で囲んで案内する（実装SO の2回目と3回目）" "$o43" "oe handoff start -w '$(cd -P "$WSN" && pwd)' --handoff '$(cd -P "$WSN/.oe/supervisors/alpha" && pwd)/handoff.md'"
ck  "文書は名前のフォルダに置かれる" "present" "$([ -f "$WSN/.oe/supervisors/alpha/handoff.md" ] && echo present || echo absent)"
ck  "退任の申告は名前のフォルダの文書を指す" "$(cd -P "$WSN/.oe/supervisors/alpha" && pwd)/handoff.md" "$(decl_of "$OE_LEASE_DIR/$LNA.json")"
rc43b=0; o43b="$(CLAUDE_PID=916 "$OE_HANDOFF" prepare -w "$WSN" --predecessor %16b 2>&1)" || rc43b=$?
ck  "lease の無いプロセスは、名前のある統括がいても 1 で止まる（置き場を決める前に本人を確かめる）" "1" "$rc43b"
ckc "lease の無いプロセスには oe register root を案内する" "$o43b" "oe register root で席を取り"
lib oe_lease_close "$LNA"

echo "[44] #710: 改行のあるパスは使わない（正規化で末尾の改行が落ちて別のファイルと同じパスになるため・実装SO の指摘）"
cp "$ME_FILE" "$_TMP_DIR/me.before44"
rc44=0; o44="$("$OE_HANDOFF" prepare -w "$WS" --out "$WS/.oe/nl44.md"$'\n' --predecessor %10 2>&1)" || rc44=$?
ck  "改行のあるパスは 2 で止まる" "2" "$rc44"
ckc "改行があると言う" "$o44" "引き継ぎ文書のパスに改行があります"
ck  "文書を作らない" "absent" "$([ -e "$WS/.oe/nl44.md" ] || [ -e "$WS/.oe/nl44.md"$'\n' ] && echo present || echo absent)"
ck  "lease を書き換えない" "0" "$(cmp -s "$_TMP_DIR/me.before44" "$ME_FILE"; echo $?)"

echo "[45] #710: 置き場の親が無くても、ほかの統括の退任の申告と同じ文書かを実のパスで照らす（実装SO の2回目）"
# 別の統括 X が、いまは無いディレクトリの文書を指す退任の申告を持つ（実のパスで書かれている）。自分は symlink の
# 別表記のパスで prepare を実行する。親が無いので、文字列のまま解決するだけでは X の退任の申告を見落とす
RT="$(cd -P "$_TMP_DIR" && pwd)"; mkdir -p "$_TMP_DIR/realdir"; ln -s "$_TMP_DIR/realdir" "$_TMP_DIR/lnkdir"
fake_proc_add 917 "$S916" claude ttys017 917
LX="$(lib oe_lease_create supervisor other-x "$WS" "" 1)"; lib oe_lease_bind "$LX" 0 917 "$S916" claude
lib oe_lease_declare_retire "$LX" 917 "$S916" "$RT/realdir/gone/handoff.md" >/dev/null
cp "$ME_FILE" "$_TMP_DIR/me.before45"
rc45=0; o45="$("$OE_HANDOFF" prepare -w "$WS" --out "$_TMP_DIR/lnkdir/gone/handoff.md" --predecessor %10 2>&1)" || rc45=$?
ck  "1 で止まる" "1" "$rc45"
ckc "別の統括の退任の申告を言う" "$o45" "別の統括（lease ${LX}）の有効な退任の申告が"
ck  "置き場を作らない" "absent" "$([ -e "$_TMP_DIR/realdir/gone" ] && echo present || echo absent)"
ck  "lease を書き換えない" "0" "$(cmp -s "$_TMP_DIR/me.before45" "$ME_FILE"; echo $?)"
lib oe_lease_close "$LX"

echo "[46] #710: たどった先の実のパスに改行があれば使わない（実装SO の2回目）"
mkdir "$_TMP_DIR/nld"$'\n'; ln -s "$_TMP_DIR/nld"$'\n' "$_TMP_DIR/nlk"
cp "$ME_FILE" "$_TMP_DIR/me.before46"
rc46=0; o46="$("$OE_HANDOFF" prepare -w "$WS" --out "$_TMP_DIR/nlk/handoff.md" --predecessor %10 2>&1)" || rc46=$?
ck  "2 で止まる" "2" "$rc46"
ckc "正規化できないと言う" "$o46" "正規化できません"
ck  "文書を作らない" "absent" "$([ -e "$_TMP_DIR/nld"$'\n'"/handoff.md" ] && echo present || echo absent)"
ck  "lease を書き換えない" "0" "$(cmp -s "$_TMP_DIR/me.before46" "$ME_FILE"; echo $?)"

echo "[47] #710: 文書を置いたあとで退任の申告だけを書けないときは、1 で止まり、退任の申告は無い（実装SO の2回目）"
# mv の偽物は、本物の mv を呼んだあと、宛先が引き継ぎ文書のときだけ自分の lease のロックを取る。文書は置かれ、
# 続く退任の申告の書き込みだけがロックを取れずに失敗する（lib の lease の書き込みも mv を使うが、宛先が違う）
MVSHIM="$_TMP_DIR/mvshim"; mkdir -p "$MVSHIM"
cat > "$MVSHIM/mv" <<'EOF'
#!/usr/bin/env bash
/bin/mv "$@" || exit $?
if [ "${*: -1}" = "$MV_TRIGGER_DST" ]; then mkdir "$MV_LOCK"; fi
EOF
chmod +x "$MVSHIM/mv"
OUT47="$WS/.oe/mv47.md"
rc47=0; o47="$(MV_TRIGGER_DST="$OUT47" MV_LOCK="$ME_FILE.lock" OE_LEASE_LOCK_RETRY=1 PATH="$MVSHIM:$PATH" "$OE_HANDOFF" prepare -w "$WS" --out "$OUT47" --predecessor %10 2>&1)" || rc47=$?
rmdir "$ME_FILE.lock" 2>/dev/null || true
ck  "1 で止まる" "1" "$rc47"
ckc "文書は書いたが退任の申告を書けなかったと言う" "$o47" "引き継ぎ文書は書きましたが、退任の申告を lease ${ME_LEASE} に書けませんでした（rc 4）"
ckc "prepare をもう一度実行する案内" "$o47" "prepare をもう一度実行してください"
ck  "文書は置かれている" "present" "$([ -f "$OUT47" ] && echo present || echo absent)"
ck  "退任の申告は無い（前の退任の申告も消えている）" "none" "$(decl_of "$ME_FILE")"

echo "[48] #710: 自分の lease の workspace と、prepare の workspace が違えば止まる（実装SO の2回目）"
cp "$ME_FILE" "$_TMP_DIR/me.before48"
rc48=0; o48="$("$OE_HANDOFF" prepare -w "$WSN" --out "$WSN/.oe/ws48.md" --predecessor %10 2>&1)" || rc48=$?
ck  "1 で止まる" "1" "$rc48"
ckc "workspace が違うと言う" "$o48" "この prepare の workspace（${WSN}）と違います"
ck  "文書を作らない" "absent" "$([ -e "$WSN/.oe/ws48.md" ] && echo present || echo absent)"
ck  "lease を書き換えない" "0" "$(cmp -s "$_TMP_DIR/me.before48" "$ME_FILE"; echo $?)"

echo "[49] #710: 置き場の親を作ったあとの照合で、ほかの統括の退任の申告の文書と同じなら、文書を書かずに止まる（実装SO の3回目と4回目）"
# 無い部分の .. の先に symlink がある形。初めの走査は文字列のまま解決するので alias のパスになるが、文書は symlink の先
# （real）に置かれる。別の統括 X の退任の申告は、いまは無い real の文書を指している
mkdir -p "$_TMP_DIR/w49/real"; ln -s "$_TMP_DIR/w49/real" "$_TMP_DIR/w49/alias"
fake_proc_add 918 "$S916" claude ttys018 918
LX9="$(lib oe_lease_create supervisor other-x9 "$WS" "" 1)"; lib oe_lease_bind "$LX9" 0 918 "$S916" claude
lib oe_lease_declare_retire "$LX9" 918 "$S916" "$RT/w49/real/handoff.md" >/dev/null
rc49=0; o49="$("$OE_HANDOFF" prepare -w "$WS" --out "$_TMP_DIR/w49/missing/../alias/handoff.md" --predecessor %10 2>&1)" || rc49=$?
ck  "1 で止まる" "1" "$rc49"
ckc "別の統括の退任の申告がこの文書を指すと言う" "$o49" "別の統括（lease ${LX9}）の有効な退任の申告が、この文書（${RT}/w49/real/handoff.md）を指しています。文書は書いていません"
ck  "文書を作らない" "absent" "$([ -e "$_TMP_DIR/w49/real/handoff.md" ] && echo present || echo absent)"
ck  "自分の退任の申告は無い" "none" "$(decl_of "$ME_FILE")"
ck  "X の退任の申告はそのまま" "$RT/w49/real/handoff.md" "$(decl_of "$OE_LEASE_DIR/$LX9.json")"

echo "[50] #710: ファイルシステムが同じ名前と読む別の綴り（Unicode の正規化の違い）でも、置いたあとで見つける（実装SO の3回目）"
mkdir -p "$_TMP_DIR/u50"
NFC="$(printf '\303\251')"; NFD="$(printf 'e\314\201')"
: > "$_TMP_DIR/u50/probe-$NFD"
if [ -e "$_TMP_DIR/u50/probe-$NFC" ]; then
  rm -f "$_TMP_DIR/u50/probe-$NFD"
  lib oe_lease_declare_retire "$LX9" 918 "$S916" "$RT/u50/$NFC.md" >/dev/null
  rc50=0; o50="$("$OE_HANDOFF" prepare -w "$WS" --out "$_TMP_DIR/u50/$NFD.md" --predecessor %10 2>&1)" || rc50=$?
  ck  "1 で止まる" "1" "$rc50"
  ckc "別の統括の退任の申告が同じ文書を指すと言う" "$o50" "別の統括（lease ${LX9}）の有効な退任の申告が、同じ文書"
  ck  "作った文書は残っていない" "absent" "$([ -e "$_TMP_DIR/u50/$NFD.md" ] && echo present || echo absent)"
  ck  "自分の退任の申告は無い" "none" "$(decl_of "$ME_FILE")"
else
  echo "  SKIP: Unicode の正規化の違いを同じ名前と読まないファイルシステムなので回さない"
fi

echo "[52] #710: 在るほかの統括の文書を、.. と symlink を重ねたパスで指しても、機械の節を書き換えない（実装SO の4回目）"
# 初めの走査は無い部分を文字列のまま解決するので w/docs のパスになるが、親を作ると other/docs の在る文書を指す
mkdir -p "$_TMP_DIR/w52/w" "$_TMP_DIR/w52/other/sub" "$_TMP_DIR/w52/other/docs"; ln -s "$_TMP_DIR/w52/other/sub" "$_TMP_DIR/w52/w/link"
cp "$PROJECT_DIR/templates/handoff.md.template" "$_TMP_DIR/w52/other/docs/handoff.md"; printf '\n人の節の目印 X52\n' >> "$_TMP_DIR/w52/other/docs/handoff.md"
cp "$_TMP_DIR/w52/other/docs/handoff.md" "$_TMP_DIR/x52.before"
lib oe_lease_declare_retire "$LX9" 918 "$S916" "$RT/w52/other/docs/handoff.md" >/dev/null
rc52=0; o52="$("$OE_HANDOFF" prepare -w "$WS" --out "$_TMP_DIR/w52/w/missing/../link/../docs/handoff.md" --predecessor %10 2>&1)" || rc52=$?
ck  "1 で止まる" "1" "$rc52"
ckc "別の統括の退任の申告がこの文書を指すと言う" "$o52" "別の統括（lease ${LX9}）の有効な退任の申告が、この文書（${RT}/w52/other/docs/handoff.md）を指しています。文書は書いていません"
ck  "ほかの統括の文書は1バイトも変わらない" "0" "$(cmp -s "$_TMP_DIR/x52.before" "$_TMP_DIR/w52/other/docs/handoff.md"; echo $?)"
ck  "自分の退任の申告は無い" "none" "$(decl_of "$ME_FILE")"

echo "[53] #710: 置いたあとで別のプロセスが置き換えた文書は消さない（実装SO の4回目）"
# Unicode の正規化の違いで、置いたあとの照合まで届く形を使う。stat の偽物は、置いた文書の同一性（%d:%i）を初めて
# 答えた直後に、同じ中身の別のファイルで置き換える（inode が変わる）。prepare が記録した同一性と、消す前に見る同一性が
# 食い違う形になる
mkdir -p "$_TMP_DIR/u53"; : > "$_TMP_DIR/u53/probe-$NFD"
if [ -e "$_TMP_DIR/u53/probe-$NFC" ]; then
  rm -f "$_TMP_DIR/u53/probe-$NFD"
  lib oe_lease_declare_retire "$LX9" 918 "$S916" "$RT/u53/$NFC.md" >/dev/null
  SWSHIM="$_TMP_DIR/swshim"; mkdir -p "$SWSHIM"
  cat > "$SWSHIM/stat" <<'EOF'
#!/usr/bin/env bash
f="${*: -1}"
out="$(/usr/bin/stat "$@" 2>/dev/null)"; rc=$?
case "$*" in
  *'%d:%i'*)
    if [ "$rc" -eq 0 ] && [ "$f" = "$STAT_TRIGGER" ] && [ ! -e "$STAT_DONE" ]; then
      : > "$STAT_DONE"; /bin/cp -p "$f" "$f.swap" && /bin/mv -f "$f.swap" "$f"
    fi ;;
esac
[ "$rc" -eq 0 ] && printf '%s\n' "$out"
exit "$rc"
EOF
  chmod +x "$SWSHIM/stat"
  OUT53="$_TMP_DIR/u53/$NFD.md"
  rc53=0; o53="$(STAT_TRIGGER="$OUT53" STAT_DONE="$_TMP_DIR/stat53.done" PATH="$SWSHIM:$PATH" "$OE_HANDOFF" prepare -w "$WS" --out "$OUT53" --predecessor %10 2>&1)" || rc53=$?
  ck  "1 で止まる" "1" "$rc53"
  ckc "消せなかったと言う" "$o53" "この prepare が作った文書を消せませんでした"
  ck  "置き換えられた文書は残る" "present" "$([ -e "$OUT53" ] && echo present || echo absent)"
  ck  "自分の退任の申告は無い" "none" "$(decl_of "$ME_FILE")"
else
  echo "  SKIP: Unicode の正規化の違いを同じ名前と読まないファイルシステムなので回さない"
fi
lib oe_lease_close "$LX9"

echo "[51] #710: workspace は実のディレクトリで比べる（symlink の直後の .. を文字の上で解かない・実装SO の3回目）"
mkdir -p "$_TMP_DIR/other51/sub"; ln -s "$_TMP_DIR/other51/sub" "$WS/link51"
cp "$ME_FILE" "$_TMP_DIR/me.before51"
rc51=0; o51="$("$OE_HANDOFF" prepare -w "$WS/link51/.." --out "$_TMP_DIR/ws51.md" --predecessor %10 2>&1)" || rc51=$?
rm -f "$WS/link51"
ck  "1 で止まる" "1" "$rc51"
ckc "workspace が違うと言う" "$o51" "この prepare の workspace（${WS}/link51/..）と違います"
ck  "文書を作らない" "absent" "$([ -e "$_TMP_DIR/ws51.md" ] && echo present || echo absent)"
ck  "lease を書き換えない" "0" "$(cmp -s "$_TMP_DIR/me.before51" "$ME_FILE"; echo $?)"

echo "[54] #495: 前の世代の申告が残ったままなら、prepare が知らせ、retire が閉じない"
# 同じ引き継ぎ文書を世代をまたいで使い回す。前任が申告を書かないと、前の世代の申告が残ったまま retire を通っていた。
WS54="$_TMP_DIR/ws54"; mkdir -p "$WS54/.oe"
git -C "$WS54" init -q; git -C "$WS54" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
S921='Sat Nov  7 14:00:00 2026'; S922='Sat Nov  7 15:00:00 2026'; S923='Sat Nov  7 16:00:00 2026'
fake_proc_add 921 "$S921" claude ttys021 921; fake_proc_add 922 "$S922" claude ttys022 922; fake_proc_add 923 "$S923" claude ttys023 923
fake_pane_add %21 /dev/ttys021; fake_pane_add %22 /dev/ttys022; fake_pane_add %23 /dev/ttys023
OUT54="$WS54/.oe/handoff.md"; TPL54="$PROJECT_DIR/templates/handoff.md.template"
LEFT54="前の世代が書いた申告が残っています"
claim_sha() { awk '/^## 前任の自己申告/,/^## [^前]/' "$1" | awk 'NR == 1 || !/^## /' | { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi; } | cut -c1-64; }
new_lease54() { # <pid> <started> — 統括の lease を1つ作って L54・F54 に置く
  L54="$(lib oe_lease_create supervisor cockpit "$WS54" "" 1)"; F54="$OE_LEASE_DIR/$L54.json"
  lib oe_lease_bind "$L54" 0 "$1" "$2" claude
}
noted() { jq -r --argjson g "$1" '.generations[] | select(.generation == $g) | .inherited_claim_sha256 // "none"' "$F54"; }
prep54() { # <pid> <pane> [<文書>] — prepare の出力を O54、終了コードを RC54 に置く
  RC54=0; O54="$(CLAUDE_PID="$1" "$OE_HANDOFF" prepare -w "$WS54" --out "${3:-$OUT54}" --predecessor "$2" 2>&1)" || RC54=$?
}
adv54() { # <次の pid> <開始時刻> [<文書>] — 後継が席を取る（take が lease を進めるのと同じ関数）
  local h; h="$(cd -P "$(dirname "${3:-$OUT54}")" && pwd)/$(basename "${3:-$OUT54}")"
  lib oe_lease_advance "$L54" "$(lib oe_lease_epoch "$L54")" planned "$1" "$2" claude "$h" >/dev/null
}
retire54() { # <後継の pid> <後継のペイン> <前任のペイン> [<文書>] — retire の下見の出力を O54、終了コードを RC54 に置く
  # shellcheck disable=SC2016  # backtick は board の Markdown 記法で、展開させない
  printf '# START HERE\n\n鮮度: 2026-12-23 / 現統括: pane `%s`（統括。前任 `%s` は退任申告済み・停止待ち）/ succession: **完了**\n' "$2" "$3" > "$WS54/.oe/board.md"
  RC54=0; O54="$(CLAUDE_PID="$1" TMUX_PANE="$2" "$OE_HANDOFF" retire -w "$WS54" --board "$WS54/.oe/board.md" --handoff "${4:-$OUT54}" 2>&1)" || RC54=$?
}
# 申告の表の行を書く（まだ空の行を埋めるか、在る行を書き換える）
claim54() { # <文書> <元の行> <新しい行>
  awk -v a="$2" -v b="$3" '$0 == a && !d { print b; d = 1; next } { print }' "$1" > "$1.n" && mv "$1.n" "$1"
}
STOP54="自己申告の節が、前任が初めて prepare を実行したときから1文字も変わっていない"

echo "  -- 第1世代: 文書を新しく作る --"
new_lease54 921 "$S921"
prep54 921 %21
ck  "0 で終わる" "0" "$RC54"
ck  "初めの prepare で、テンプレートの申告の節の指紋を控える" "$(claim_sha "$TPL54")" "$(noted 1)"
nck "新しく作った文書では知らせない" "$O54" "$LEFT54"
prep54 921 %21
nck "表が空のままもう一度実行しても知らせない" "$O54" "$LEFT54"
adv54 922 "$S922"
retire54 922 %22 %21
ck  "テンプレートのままなら閉じない" "1" "$RC54"
ckc "テンプレートのままの理由は、いままでどおり" "$O54" "自己申告の表に項目が1つも書かれていない"
nck "テンプレートのままのときは、残っている申告の理由を重ねない" "$O54" "$STOP54"

echo "  -- 第1世代: 作った文書に申告を書いてからもう一度実行する --"
rm -f "$OUT54"; lib oe_lease_close "$L54"; new_lease54 921 "$S921"
prep54 921 %21
claim54 "$OUT54" "|  |  |  |" "| #501 の修正 | 済んだ | 第1世代の申告 |"
prep54 921 %21
ck  "書いてからもう一度実行しても 0" "0" "$RC54"
ck  "再実行では控え直さない" "$(claim_sha "$TPL54")" "$(noted 1)"
nck "前任が書いた申告を、残っている申告と言わない" "$O54" "$LEFT54"
adv54 922 "$S922"
retire54 922 %22 %21
ck  "第1世代が書いた申告なら閉じてよい" "0" "$RC54"
ckc "閉じてよいと言う" "$O54" "判定: 閉じてよい"

echo "  -- 第2世代: 申告を書かずに渡す --"
sha1="$(claim_sha "$OUT54")"
prep54 922 %22
ck  "知らせるだけで、prepare は 0 で終わる" "0" "$RC54"
ck  "引き継いだ申告の節の指紋を控える" "$sha1" "$(noted 2)"
ck  "第1世代の指紋はそのまま" "$(claim_sha "$TPL54")" "$(noted 1)"
ckc "前の世代の申告が残っていると知らせる" "$O54" "$LEFT54"
ck  "人が書く節は書き換えない" "$sha1" "$(claim_sha "$OUT54")"
prep54 922 %22
ckc "書かないままもう一度実行しても知らせる" "$O54" "$LEFT54"
ck  "指紋のある記録が検査を通る" "0" "$(bash "$PROJECT_DIR/scripts/validate-lease.sh" "$F54" >/dev/null 2>&1; echo $?)"
adv54 923 "$S923"
retire54 923 %23 %22
ck  "第1世代の申告のままなら閉じない" "1" "$RC54"
ckc "理由を言う" "$O54" "$STOP54"
nck "閉じてよいと言わない" "$O54" "判定: 閉じてよい"
# 前任が書けないときは、後継が確かめて書き直せば進める
claim54 "$OUT54" "| #501 の修正 | 済んだ | 第1世代の申告 |" "| #502 の調査 | 引き継ぐ | 後継が確かめて書いた |"
retire54 923 %23 %22
ck  "申告の節を書き直せば閉じてよい" "0" "$RC54"
nck "書き直したら、残っている申告の理由を出さない" "$O54" "$STOP54"

echo "  -- 修正の前のバージョンで prepare を実行してあった generation・ほかの統括の古い文書 --"
lib oe_lease_close "$L54"; new_lease54 921 "$S921"
prep54 921 %21
jq '.generations |= map(del(.inherited_claim_sha256))' "$F54" > "$F54.n" && mv "$F54.n" "$F54"
prep54 921 %21
ck  "退任の申告だけがあり指紋が無い generation では、再実行で控えない" "0:" "$RC54:$(noted 1)"
nck "いつ書かれたか分からない申告を、残っている申告と言わない" "$O54" "$LEFT54"
adv54 922 "$S922"
retire54 922 %22 %21
ck  "指紋の無い lease では、いままでどおり閉じてよい" "0" "$RC54"
# 指紋の無い generation で、再実行が退任の申告を消したあとに止まり、もう一度実行する。前任が書いた申告を引き継いだものとして控えない。
lib oe_lease_close "$L54"; new_lease54 921 "$S921"
prep54 921 %21
jq '.generations |= map(del(.inherited_claim_sha256))' "$F54" > "$F54.n" && mv "$F54.n" "$F54"
lib oe_lease_clear_retire "$L54" 921 "$S921"
prep54 921 %21
ck  "再実行が途中で止まっても、次の prepare は控え直さない" "0:" "$RC54:$(noted 1)"
adv54 922 "$S922"
retire54 922 %22 %21
ck  "再実行が途中で止まったあとでも、前任の申告で閉じてよい" "0" "$RC54"
lib oe_lease_close "$L54"; new_lease54 921 "$S921"
prep54 921 %21
ckc "別の lease の統括が書いた申告が残っていても知らせる" "$O54" "$LEFT54"
claim54 "$OUT54" "| #502 の調査 | 引き継ぐ | 後継が確かめて書いた |" "| #503 の確認 | 済んだ | 自分で書いた |"
prep54 921 %21
nck "書き直したあとの再実行では知らせない" "$O54" "$LEFT54"
adv54 922 "$S922"
retire54 922 %22 %21
ck  "別の lease の古い文書でも、書き直せば閉じてよい" "0" "$RC54"

echo "  -- 指紋を控えられないとき --"
NOSHA="$_TMP_DIR/nosha"; mkdir -p "$NOSHA"
for _t in shasum sha256sum; do printf '#!/usr/bin/env bash\nexit 127\n' > "$NOSHA/$_t"; chmod +x "$NOSHA/$_t"; done
lib oe_lease_close "$L54"; new_lease54 921 "$S921"
sha3="$(claim_sha "$OUT54")"
PATH="$NOSHA:$PATH" prep54 921 %21
ck  "指紋を計算できなければ 1 で止まり、指紋も退任の申告も書かない" "1:none:none" "$RC54:$(noted 1):$(decl_of "$F54")"
ckc "退任の申告を書いていないと言う" "$O54" "退任の申告は書いていません"
ckc "要るものを言う" "$O54" "shasum か sha256sum"
nck "次にやること（後継を起こす行）を出さない" "$O54" "oe handoff start"
ADV54=0; adv54 922 "$S922" || ADV54=$?
ck  "退任の申告が無いので、後継は席を取れない（12）" "12:1" "$ADV54:$(jq -r '.current_generation' "$F54")"
# 計算はできても控えられないとき（ここでは、指紋の形でない値が返ってきて lib が断る）も同じに止まる
BADSHA="$_TMP_DIR/badsha"; mkdir -p "$BADSHA"
printf '#!/usr/bin/env bash\ncat >/dev/null; printf "%%064d  -\\n" 0 | tr 0 Z\n' > "$BADSHA/shasum"; chmod +x "$BADSHA/shasum"
PATH="$BADSHA:$PATH" prep54 921 %21
ck  "指紋を控えられなければ 1 で止まり、退任の申告を書かない" "1:none:none" "$RC54:$(noted 1):$(decl_of "$F54")"
prep54 921 %21
ck  "使えるようにしてもう一度実行すれば、初めの prepare として控えて 0 で終わる" "0:${sha3}" "$RC54:$(noted 1)"
ckc "再実行で、前の世代の申告が残っていると知らせる" "$O54" "$LEFT54"
adv54 922 "$S922"
retire54 922 %22 %21
ck  "止まったあとの再実行でも、別の lease の申告のままなら閉じない" "1" "$RC54"
ckc "その理由を言う" "$O54" "$STOP54"
lib oe_lease_close "$L54"

echo
echo "PASS=$PASS FAIL=$FAIL"
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
