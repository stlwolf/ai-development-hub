#!/usr/bin/env bash
set -uo pipefail

# test_check_claude_settings.sh — check-claude-settings.sh の判定を end-to-end で検証。
#   （#359 PR-1・検査のみ・適用側には触らない）
#
# 一時ディレクトリの settings.json の複製だけを触る（実 ~/.claude は読まない・書かない）。
# 検証する軸:
#   - 現行の形（拍動 producer そのまま / 包み済み）の両方で緑になること
#   - 宣言の1項目だけを崩したとき、その項目だけが差分に出ること
#   - 値が false / null の項目を持つ settings でも見落とさないこと
#     （jq の paths(scalars) は false と null のパスを静かに落とす。実装がそれに
#       依存していないことをここで担保する）
#   - 上位スコープの同名項目で、マージされる項目と負ける項目の文言が分かれること
#   - settings.json が無い / symlink / 壊れている場合に差分として報告すること
#   - 宣言に項目を足しても、緑の土台（build_green）を書き換えずに済むこと（#454）
#   - 宣言の項目の正本の向き先が変わったら落ちること（#454）

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CHECK="$REPO_ROOT/scripts/sync/check-claude-settings.sh"
DECL="$REPO_ROOT/canonical/claude/settings.harness.json"
SL_SRC="$REPO_ROOT/canonical/claude/statusline/claude.statusline.json"

[[ -x "$CHECK" ]] || { echo "FAIL: check script not found: $CHECK"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

# mktemp の失敗を握り潰すと _TMP_DIR が空になり、fresh() が / 直下に
# ディレクトリを作りにいく。trap でも回収されないのでホストを汚す。
if ! _TMP_DIR="$(mktemp -d)" || [[ -z "$_TMP_DIR" || ! -d "$_TMP_DIR" ]]; then
  echo "FAIL: 一時ディレクトリを作れません"; exit 1
fi
trap 'rm -rf "$_TMP_DIR"' EXIT

PASS=0; FAIL=0
ck()  { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
ncc() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }

CASE=""; ST=""; PROJ=""; OUT=""; RC=0
fresh() {
  CASE="$_TMP_DIR/$1"; mkdir -p "$CASE/.claude"
  ST="$CASE/settings.json"; PROJ="$CASE"
}
run() { OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" 2>&1)"; RC=$?; }

# shellcheck disable=SC2016  # jq プログラムなのでシェルに展開させない
JQ_PTR='def ptr2path($p): $p | ltrimstr("/") | split("/") | map(gsub("~1"; "/") | gsub("~0"; "~"));'

# build_green [宣言] — 宣言どおりの settings.json を $ST に組み立てる。
#   項目は宣言から導く。名指しで並べると、宣言に項目を足すたびにここを書き換えることになる（#454）。
#   - replace / merge-object / union-array: 正本の値をそのまま置く。
#   - handler: 正本の値をそのまま置く。statusline-wrap なら拍動 producer がそのまま入った形で、
#     手元に statusLine が無いときに apply が書く形と同じになる。check の一致の述語を写して
#     期待を作ると、check と同じ誤りを共有するので写さない。述語が正本そのままを一致と
#     認めない handler を足したら、[1] が落ちて知らせる。
#   - absent: 置かない。
#   正本を引けなければ FAIL を数え、$ST は書かない（緑の土台を黙って欠けさせない）。
build_green() {
  local decl="${1:-$DECL}" doc='{}' ptr op file sptr src val
  while IFS=$'\t' read -r ptr op file sptr; do
    [[ "$op" == "absent" ]] && continue
    src="$file"; [[ "$src" != /* ]] && src="$REPO_ROOT/$src"
    # source.pointer が空か省いてあれば（下の読み出しで "-" にしてある）、check・apply と同じく
    # 正本のファイル全体を値にする。paths は文書全体の [] を出さないので、長さ 0 は別に通す。
    [[ "$sptr" == "-" ]] && sptr=""
    # 値が false / null のときも引けたことにする。パスが無いときだけ失敗にする。
    if ! val="$(jq -c --arg p "$sptr" "$JQ_PTR"' ptr2path($p) as $path
                | if ($path | length) == 0 or any(paths; . == $path) then getpath($path) else error("no path") end' "$src" 2>/dev/null)"; then
      echo "  FAIL: build_green: 正本を引けない: $ptr → $file#$sptr"; FAIL=$((FAIL+1)); return 1
    fi
    if ! doc="$(jq -c --arg p "$ptr" --argjson v "$val" "$JQ_PTR"' setpath(ptr2path($p); $v)' <<< "$doc")"; then
      echo "  FAIL: build_green: 組み立てられない: $ptr"; FAIL=$((FAIL+1)); return 1
    fi
  done < <(jq -r '.items[] | [.pointer, .op, (.source.file // "-"),
                              (if (.source.pointer // "") == "" then "-" else .source.pointer end)] | @tsv' "$decl")
  printf '%s\n' "$doc" > "$ST"
}

# ============================================================================
echo "[1] 宣言どおり（拍動 producer がそのまま）→ 緑"
fresh c1; build_green
run
ck  "exit 0" "0" "$RC"
ckc "宣言どおりと出る" "$OUT" "宣言どおり"
ckc "hooks が一致" "$OUT" "一致 /hooks"
ckc "statusLine が一致" "$OUT" "一致 /statusLine"
ckc "disableAgentView が一致" "$OUT" "一致 /disableAgentView"
ckc "idleCompaction が一致" "$OUT" "一致 /idleCompaction"
ckc "cleanupPeriodDays が一致" "$OUT" "一致 /cleanupPeriodDays"

echo "[2] statusLine が包まれた形 → 緑（値の一致では判定しない）"
fresh c2; build_green
our_cmd="$(jq -r '.statusLine.command' "$SL_SRC")"
wrapped="OE_HEARTBEAT_WRAP_CMD=/Users/someone/mybar.sh ${our_cmd}"
jq --arg c "$wrapped" '.statusLine.command = $c' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 0" "0" "$RC"
ckc "包んでいても一致" "$OUT" "一致 /statusLine"

echo "[3] 包んだ元コマンドが失われている → 差分"
fresh c3; build_green
jq --arg c "OE_HEARTBEAT_WRAP_CMD= $(jq -r '.statusLine.command' "$SL_SRC")" \
   '.statusLine.command = $c' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "元コマンド喪失を指摘" "$OUT" "包んだ元のコマンドが失われています"

echo "[4] hooks だけ崩す → その項目だけが差分に出る"
fresh c4; build_green
jq '.hooks.Stop = []' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "hooks が差分" "$OUT" "差分 /hooks"
ncc "statusLine は巻き込まれない" "$OUT" "差分 /statusLine"

echo "[5] statusLine だけ崩す → その項目だけが差分に出る"
fresh c5; build_green
jq '.statusLine.command = "/bin/echo hi"' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "statusLine が差分" "$OUT" "差分 /statusLine"
ncc "hooks は巻き込まれない" "$OUT" "差分 /hooks"

echo "[6] 値が false / null の項目が同居していても見落とさない"
fresh c6; build_green
jq '. + {remoteControlAtStartup: false, someNullKey: null}' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 0（宣言外の項目は無視）" "0" "$RC"
fresh c6b; build_green
jq '. + {remoteControlAtStartup: false, someNullKey: null} | .hooks.Stop = []' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "false/null 同居でも hooks の差分を拾う" "1" "$RC"
ckc "hooks が差分" "$OUT" "差分 /hooks"

echo "[7] 宣言した項目が丸ごと無い → 未適用として報告"
fresh c7
jq -n --argjson sl "$(jq -c '.statusLine' "$SL_SRC")" '{statusLine: $sl}' > "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "未適用と出る" "$OUT" "未適用 /hooks"

echo "[8] settings.json が無い → 一度も適用されていないと報告"
fresh c8
run
ck  "exit 1" "1" "$RC"
ckc "ファイルが無いと出る" "$OUT" "一度も適用されていません"

echo "[9] settings.json が symlink → 適用できないと報告"
fresh c9; build_green
mv "$ST" "$CASE/real.json"; ln -s "$CASE/real.json" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "symlink を指摘" "$OUT" "symlink なので適用できません"

echo "[10] settings.json が壊れている → 読めないと報告"
fresh c10
printf '%s' '{ not json' > "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "JSON として読めないと出る" "$OUT" "JSON として読めません"

echo "[11] 上位スコープの同名項目 — マージされる項目と負ける項目で文言が違う"
fresh c11; build_green
mkdir -p "$PROJ/.claude"
printf '%s' '{"hooks":{"Stop":[]}}' > "$PROJ/.claude/settings.local.json"
run
ckc "hooks はマージされると伝える" "$OUT" "この項目はスコープをまたいでマージされるので"
ck  "マージ側だけでは差分にしない" "0" "$RC"
fresh c11b; build_green
mkdir -p "$PROJ/.claude"
printf '%s' '{"statusLine":{"type":"command","command":"x"}}' > "$PROJ/.claude/settings.local.json"
run
ckc "statusLine は負けると伝える" "$OUT" "この項目は上位が勝つので"
ck  "上書き側は差分として数える" "1" "$RC"

echo "[12] 宣言が空 → 緑を名乗らせない"
fresh c12; build_green
printf '%s' '{"version":1,"items":[]}' > "$CASE/empty-decl.json"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/empty-decl.json" 2>&1)"; RC=$?
ck  "exit 2" "2" "$RC"
ckc "母集団が空だと言う" "$OUT" "宣言に項目がありません"

echo "[13] 見ていないスコープを必ず印字する"
fresh c13; build_green
run
ckc "managed を挙げる" "$OUT" "managed settings"
ckc "起動フラグを挙げる" "$OUT" "--settings"
ckc "セッションの実値は取れないと書く" "$OUT" "走っているセッションの実際の値"

echo "[14] replace の一致判定がキーの順に依存しない（実装SO 指摘の回帰）"
fresh c14; build_green
# hooks のキーを逆順に並べ替えた settings。中身は同じなので一致であるべき。
jq '.hooks |= (to_entries | reverse | from_entries)' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "並べ替えても一致" "0" "$RC"
ckc "hooks が一致" "$OUT" "一致 /hooks"

echo "[15] merge-object が値 false / null の葉を見落とさない（実装SO 指摘の回帰）"
fresh c15
cat > "$CASE/decl.json" <<'DECLEOF'
{
  "version": 1,
  "items": [
    { "pointer": "/autoMode", "op": "merge-object", "scope_behavior": "override",
      "source": { "file": "SRCFILE", "pointer": "/autoMode" } }
  ],
  "unchecked_scopes": ["managed settings", "--settings", "走っているセッションの実際の値"]
}
DECLEOF
printf '%s' '{"autoMode":{"flagFalse":false,"flagNull":null,"flagTrue":true}}' > "$CASE/src.json"
sed -i.bak "s|SRCFILE|$CASE/src.json|" "$CASE/decl.json" && rm -f "$CASE/decl.json.bak"
# 正本どおり → 緑
printf '%s' '{"autoMode":{"flagFalse":false,"flagNull":null,"flagTrue":true,"extra":1}}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "正本の葉をすべて含む → 緑" "0" "$RC"
# false の葉だけ壊す → 差分でなければ見落とし
printf '%s' '{"autoMode":{"flagFalse":true,"flagNull":null,"flagTrue":true}}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "false の葉の違いを拾う" "1" "$RC"
# null の葉だけ壊す
printf '%s' '{"autoMode":{"flagFalse":false,"flagNull":"x","flagTrue":true}}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "null の葉の違いを拾う" "1" "$RC"
# 葉ごと欠けている
printf '%s' '{"autoMode":{"flagTrue":true}}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "葉の欠落を拾う" "1" "$RC"

echo "[16] op と正本の型が噛み合わないとき緑を名乗らせない（実装SO 指摘の回帰）"
fresh c16
printf '%s' '{"effortLevel":"high"}' > "$CASE/src.json"
cat > "$CASE/decl.json" <<'DECLEOF'
{"version":1,
 "items":[{"pointer":"/effortLevel","op":"merge-object","scope_behavior":"override",
           "source":{"file":"SRCFILE","pointer":"/effortLevel"}}],
 "unchecked_scopes":["x"]}
DECLEOF
sed -i.bak "s|SRCFILE|$CASE/src.json|" "$CASE/decl.json" && rm -f "$CASE/decl.json.bak"
printf '%s' '{"effortLevel":"low"}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "スカラーに merge-object → exit 2" "2" "$RC"
ckc "型が噛み合わないと言う" "$OUT" "merge-object の正本がオブジェクトではありません"

cat > "$CASE/decl2.json" <<'DECLEOF'
{"version":1,
 "items":[{"pointer":"/effortLevel","op":"union-array","scope_behavior":"override",
           "source":{"file":"SRCFILE","pointer":"/effortLevel"}}],
 "unchecked_scopes":["x"]}
DECLEOF
sed -i.bak "s|SRCFILE|$CASE/src.json|" "$CASE/decl2.json" && rm -f "$CASE/decl2.json.bak"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl2.json" 2>&1)"; RC=$?
ck  "スカラーに union-array → exit 2" "2" "$RC"

cat > "$CASE/decl3.json" <<'DECLEOF'
{"version":1,
 "items":[{"pointer":"/effortLevel","op":"nonsense","scope_behavior":"override",
           "source":{"file":"SRCFILE","pointer":"/effortLevel"}}],
 "unchecked_scopes":["x"]}
DECLEOF
sed -i.bak "s|SRCFILE|$CASE/src.json|" "$CASE/decl3.json" && rm -f "$CASE/decl3.json.bak"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl3.json" 2>&1)"; RC=$?
ck  "知らない op → exit 2" "2" "$RC"
ckc "扱えない op と言う" "$OUT" "扱えない op です"

echo "[17] 正本に値が無い項目は検査を止める（母集団を静かに縮めない）"
fresh c17; build_green
printf '%s' '{"somethingElse":1}' > "$CASE/src.json"
cat > "$CASE/decl.json" <<'DECLEOF'
{"version":1,
 "items":[{"pointer":"/hooks","op":"replace","scope_behavior":"merge",
           "source":{"file":"SRCFILE","pointer":"/hooks"}}],
 "unchecked_scopes":["x"]}
DECLEOF
sed -i.bak "s|SRCFILE|$CASE/src.json|" "$CASE/decl.json" && rm -f "$CASE/decl.json.bak"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "正本に値が無い → exit 2" "2" "$RC"
ckc "正本にそのパスが無いと言う" "$OUT" "正本にそのパスがありません"

echo "[18] 解決先が消えた symlink を「未適用」と誤らない（実装SO 指摘の回帰）"
fresh c18; build_green
mv "$ST" "$CASE/real.json"; ln -s "$CASE/real.json" "$ST"; rm -f "$CASE/real.json"
run
ck  "exit 1" "1" "$RC"
ckc "symlink と言う" "$OUT" "symlink なので適用できません"
ncc "未適用とは言わない" "$OUT" "一度も適用されていません"

echo "[19] statusLine.command が文字列でなくても判定が途中で終わらない（実装SO 指摘の回帰）"
for bad in '123' '{"a":1}' '["x"]' 'null'; do
  fresh "c19-$(printf '%s' "$bad" | tr -cd 'a-z0-9')"
  build_green
  jq --argjson v "$bad" '.statusLine.command = $v' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
  run
  ck  "command=$bad → 差分として扱う" "1" "$RC"
  ncc "宣言どおりと言わない" "$OUT" "宣言どおり"
  ckc "hooks の判定は出る" "$OUT" "/hooks"
  ckc "statusLine の判定も出る" "$OUT" "/statusLine"
done

echo "[20] statusLine が丸ごとスカラーでも落ちない"
fresh c20; build_green
jq '.statusLine = "nonsense"' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "差分として扱う" "1" "$RC"
ncc "宣言どおりと言わない" "$OUT" "宣言どおり"

echo "[21] merge-object の正本が配列を含んでいても落ちない（実装SO 指摘の回帰）"
fresh c21
printf '%s' '{"autoMode":{"environment":["a","b"],"flag":false}}' > "$CASE/src.json"
cat > "$CASE/decl.json" <<'DECLEOF'
{"version":1,
 "items":[{"pointer":"/autoMode","op":"merge-object","scope_behavior":"override",
           "source":{"file":"SRCFILE","pointer":"/autoMode"}}],
 "unchecked_scopes":["x"]}
DECLEOF
sed -i.bak "s|SRCFILE|$CASE/src.json|" "$CASE/decl.json" && rm -f "$CASE/decl.json.bak"
printf '%s' '{"autoMode":{"environment":["a","b"],"flag":false,"extra":1}}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "配列を含む正本と一致 → 緑" "0" "$RC"
printf '%s' '{"autoMode":{"environment":["a","ZZZ"],"flag":false}}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "配列の要素の違いを拾う" "1" "$RC"
printf '%s' '{"autoMode":{"environment":["a"],"flag":false}}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "配列が短いのを拾う" "1" "$RC"
ncc "判定できなかったとは言わない" "$OUT" "判定を計算できませんでした"

echo "[22] 正本の値が null でも検査できる（適用側と契約を揃える・実装SO 指摘の回帰）"
fresh c22
printf '%s' '{"nullable":null}' > "$CASE/src.json"
cat > "$CASE/decl.json" <<DECLEOF
{"version":1,
 "items":[{"pointer":"/nullable","op":"replace","scope_behavior":"override",
           "source":{"file":"$CASE/src.json","pointer":"/nullable"}}],
 "unchecked_scopes":["x"]}
DECLEOF
printf '%s' '{"nullable":null}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "一致として緑" "0" "$RC"
ncc "解決失敗にしない" "$OUT" "正本にそのパスがありません"
printf '%s' '{"nullable":1}' > "$ST"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "違えば差分" "1" "$RC"

echo "[23] disableAgentView だけ崩す → その項目だけが差分に出る（#338）"
fresh c23; build_green
jq '.disableAgentView = false' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "disableAgentView が差分" "$OUT" "差分 /disableAgentView"
ncc "hooks は巻き込まれない" "$OUT" "差分 /hooks"
ncc "statusLine は巻き込まれない" "$OUT" "差分 /statusLine"

echo "[24] disableAgentView のキーが無い → 未適用（値が違う場合と区別する・#338）"
fresh c24; build_green
jq 'del(.disableAgentView)' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "未適用として出る" "$OUT" "未適用 /disableAgentView"
ncc "値の差分とは言わない" "$OUT" "差分 /disableAgentView"

echo "[25] idleCompaction だけ崩す → その項目だけが差分に出る（#415）"
fresh c25; build_green
jq '.idleCompaction = true' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "idleCompaction が差分" "$OUT" "差分 /idleCompaction"
ncc "disableAgentView は巻き込まれない" "$OUT" "差分 /disableAgentView"
ncc "hooks は巻き込まれない" "$OUT" "差分 /hooks"

echo "[26] idleCompaction のキーが無い → 未適用（値が false なので、無いことと取り違えない・#415）"
fresh c26; build_green
jq 'del(.idleCompaction)' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "未適用として出る" "$OUT" "未適用 /idleCompaction"
ncc "値の差分とは言わない" "$OUT" "差分 /idleCompaction"

echo "[27] 公式の一覧に無いキーは警告だけで、緑を妨げない（#415）"
# 以前は、公式に載っていなかった idleCompaction でこの場面を見ていた。#796 で公式の一覧を
# 取り直して idleCompaction が載ったので、一覧から idleCompaction だけを抜いた写しを
# --known-keys に渡して、同じ場面を作る。
fresh c27; build_green
grep -vxF idleCompaction "$REPO_ROOT/canonical/claude/settings-known-keys.txt" > "$_TMP_DIR/c27-known-keys.txt"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --known-keys "$_TMP_DIR/c27-known-keys.txt" 2>&1)"; RC=$?
ck  "exit 0" "0" "$RC"
ckc "公式の一覧に無いと警告する" "$OUT" "idleCompaction は公式の一覧にありません"
ncc "公式の一覧にあるとは言わない" "$OUT" "idleCompaction は公式の一覧にあります"

echo "[27b] 宣言したキーは、どれも取り直した公式の一覧にある（#796）"
fresh c27b; build_green
run
ck  "exit 0" "0" "$RC"
ncc "公式の一覧に無いという警告が出ない" "$OUT" "は公式の一覧にありません"
ckc "idleCompaction は公式の一覧にある" "$OUT" "idleCompaction は公式の一覧にあります"

echo "[28] cleanupPeriodDays だけ崩す → その項目だけが差分に出る（#694）"
fresh c28; build_green
jq '.cleanupPeriodDays = 30' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "cleanupPeriodDays が差分" "$OUT" "差分 /cleanupPeriodDays"
ncc "idleCompaction は巻き込まれない" "$OUT" "差分 /idleCompaction"
ncc "disableAgentView は巻き込まれない" "$OUT" "差分 /disableAgentView"
ncc "hooks は巻き込まれない" "$OUT" "差分 /hooks"

echo "[29] cleanupPeriodDays のキーが無い → 未適用（既定の 30 日で動いている状態を、値の差分と取り違えない・#694）"
fresh c29; build_green
jq 'del(.cleanupPeriodDays)' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "未適用として出る" "$OUT" "未適用 /cleanupPeriodDays"
ncc "値の差分とは言わない" "$OUT" "差分 /cleanupPeriodDays"

echo "[30] 公式の一覧にあるキーは警告しない（#694）"
# cleanupPeriodDays は公式の settings reference にあり、settings-known-keys.txt に
# 載っている。[27] の逆で、一覧にあるキーを「ありません」と言わないことを見る。
fresh c30; build_green
run
ck  "exit 0" "0" "$RC"
ckc "公式の一覧にあると言う" "$OUT" "cleanupPeriodDays は公式の一覧にあります"
ncc "公式の一覧に無いとは言わない" "$OUT" "cleanupPeriodDays は公式の一覧にありません"

echo "[31] cleanupPeriodDays が文字列の \"90\" → 差分（公式の型は整数なので、同じ数に読めても一致にしない・#694）"
fresh c31; build_green
jq '.cleanupPeriodDays = "90"' "$ST" > "$ST.t" && mv "$ST.t" "$ST"
run
ck  "exit 1" "1" "$RC"
ckc "cleanupPeriodDays が差分" "$OUT" "差分 /cleanupPeriodDays"
ncc "一致とは言わない" "$OUT" "一致 /cleanupPeriodDays"

echo "[32] 上位スコープに cleanupPeriodDays がある → 上書きとして出る（最上位の値だけが効くキーなので、マージと取り違えない・#694）"
fresh c32; build_green
printf '%s' '{"cleanupPeriodDays":30}' > "$PROJ/.claude/settings.local.json"
run
ck  "exit 1" "1" "$RC"
ckc "上書きとして出る" "$OUT" "上書き cleanupPeriodDays が settings.local.json にもあります"
ncc "マージされるとは言わない" "$OUT" "追加 cleanupPeriodDays"

echo "[33] 宣言に項目を足しても、build_green を書き換えずに緑の settings を作る（#454）"
# 宣言の写しに、op の違う項目を足す。正本は一時ディレクトリに置き、絶対パスで指す。
# build_green が項目を名指しで並べていると、足した項目が「未適用」になってここが落ちる。
fresh c33
printf '%s' '{"probeReplace":{"nested":{"k":[1,"two",null,false]}},"probeMerge":{"a":false,"b":null,"c":[1]},"probeUnion":["x",{"y":false}]}' > "$CASE/probe.values.json"
# source.pointer を省いた項目と空文字の項目は、check・apply と同じく正本のファイル全体を値にする。
printf '%s' '{"whole":[1,{"z":null}]}' > "$CASE/probe.whole.json"
jq --arg f "$CASE/probe.values.json" --arg w "$CASE/probe.whole.json" '.items += [
    {pointer: "/hub454Replace", op: "replace", scope_behavior: "override",
     source: {file: $f, pointer: "/probeReplace"}},
    {pointer: "/hub454Nest/inner", op: "replace", scope_behavior: "override",
     source: {file: $f, pointer: "/probeReplace"}},
    {pointer: "/hub454Merge", op: "merge-object", scope_behavior: "override",
     source: {file: $f, pointer: "/probeMerge"}},
    {pointer: "/hub454Union", op: "union-array", scope_behavior: "merge",
     source: {file: $f, pointer: "/probeUnion"}},
    {pointer: "/hub454Absent", op: "absent", scope_behavior: "override"},
    {pointer: "/hub454WholeOmitted", op: "replace", scope_behavior: "override",
     source: {file: $w}},
    {pointer: "/hub454WholeEmpty", op: "replace", scope_behavior: "override",
     source: {file: $w, pointer: ""}}
  ]' "$DECL" > "$CASE/decl.json"
ck  "宣言の写しが7項目増えた" "$(( $(jq '.items | length' "$DECL") + 7 ))" "$(jq '.items | length' "$CASE/decl.json")"
build_green "$CASE/decl.json"
OUT="$("$CHECK" --settings "$ST" --project-root "$PROJ" --declaration "$CASE/decl.json" 2>&1)"; RC=$?
ck  "exit 0" "0" "$RC"
# absent の行の「宣言どおり存在しません」と取り違えないよう、結論の行で見る。
ckc "結論が宣言どおり" "$OUT" "claude settings: 宣言どおり"
ncc "未適用の項目が無い" "$OUT" "未適用 "
while IFS= read -r p; do
  ckc "$p が一致" "$OUT" "一致 $p"
done < <(jq -r '.items[].pointer' "$CASE/decl.json")
ck  "absent の項目は置かない" "false" "$(jq -r 'has("hub454Absent")' "$ST")"
ck  "入れ子の pointer にも正本の値が入る" '{"nested":{"k":[1,"two",null,false]}}' "$(jq -c '.hub454Nest.inner' "$ST")"
ck  "source.pointer を省くと、正本のファイル全体が入る" '{"whole":[1,{"z":null}]}' "$(jq -c '.hub454WholeOmitted' "$ST")"
ck  "source.pointer が空文字でも、正本のファイル全体が入る" '{"whole":[1,{"z":null}]}' "$(jq -c '.hub454WholeEmpty' "$ST")"

echo "[34] 宣言の各項目の正本の向き先を名指しで固定する（#454）"
# build_green も check も、正本を宣言の source から引く。宣言が別の正本（たとえば
# codex.hooks.json）を指しても、両方が同じ誤った値を読むので緑のままになる（実測）。
# 名指しで組み立てていたころの build_green はこれで落ちていたので、向き先をここで固定する。
# 挙げた項目だけを見るので、宣言に項目を足しても落ちない。向き先を変えるときは、
# ここも一緒に直す（apply のテストの [50]〜[52] と同じ考え方）。
while IFS=' ' read -r p want; do
  ck  "$p の正本は $want" "$want" \
      "$(jq -r --arg p "$p" '[.items[] | select(.pointer == $p) | "\(.source.file)#\(.source.pointer)"] | join(",")' "$DECL")"
done <<'PINEOF'
/hooks canonical/hooks/claude.hooks.json#/hooks
/statusLine canonical/claude/statusline/claude.statusline.json#/statusLine
/disableAgentView canonical/claude/settings.values.json#/disableAgentView
/idleCompaction canonical/claude/settings.values.json#/idleCompaction
/cleanupPeriodDays canonical/claude/settings.values.json#/cleanupPeriodDays
PINEOF

echo ""
echo "=== PASS=$PASS FAIL=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
