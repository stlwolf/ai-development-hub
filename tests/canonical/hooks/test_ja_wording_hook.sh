#!/usr/bin/env bash
set -euo pipefail

# test_ja_wording_hook.sh — ja-wording-check.sh（日本語の言い回しの検査の hook・#741）の入力の形と、
# 作業を止めないこと（受入 A4）と、発火の記録（DJ-9 の対照の1段階目）を見る。
#
# 実物のツールもホストの hook の配線も使わない（hook の入力を標準入力で渡すだけ）。
# ツールは $0 で見分けるので、配るときと同じ symlink を一時の HOME に作って呼ぶ。
# 発火の記録は HOOK_FIRING_DIR で一時の置き場に向ける。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
HOOK="$REPO_ROOT/canonical/hooks/scripts/ja-wording-check.sh"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 required"; exit 0; }

HB="${HOOK_BASH:-$BASH}"
PY="$(command -v python3)"
T="$(mktemp -d)"
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT

PASS=0
FAIL=0
ck() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  PASS: $label"; PASS=$((PASS + 1))
  else
    echo "  FAIL: $label (want=[$expected] got=[$actual])"; FAIL=$((FAIL + 1))
  fi
}

export HOOK_FIRING_DIR="$T/hf"
mkdir -p "$T/home/.claude/hooks" "$T/home/.codex/hooks"
ln -s "$HOOK" "$T/home/.claude/hooks/ja-wording-check.sh"
ln -s "$HOOK" "$T/home/.codex/hooks/ja-wording-check.sh"
CL="$T/home/.claude/hooks/ja-wording-check.sh"
CX="$T/home/.codex/hooks/ja-wording-check.sh"

# 比べる相手の default ブランチを持つ一時のリポジトリ（日本語が少ないので R5 は当たらない）
R="$T/repo"
mkdir -p "$R"
git -C "$R" init -q -b main
git -C "$R" config user.email t@example.com
git -C "$R" config user.name t
printf 'readme\n' > "$R/README.md"
git -C "$R" add README.md
git -C "$R" commit -qm init

tally() { # <tool> <slot>
  local f="$HOOK_FIRING_DIR/tally/$1/ja-wording-check.$2"
  if [ -f "$f" ]; then wc -c < "$f" | tr -d ' '; else echo 0; fi
}

OUT="$T/out"
RC=0
ELAPSED=0
run() { # <deploy> <payload>
  local start end
  start=$("$PY" -c 'import time; print(time.time())')
  set +e
  printf '%s' "$2" | "$HB" "$1" > "$OUT" 2>"$T/err"
  RC=$?
  set -e
  end=$("$PY" -c 'import time; print(time.time())')
  ELAPSED=$("$PY" -c "print(1 if $end - $start <= 3.0 else 0)")
}

ctx() { jq -r '.hookSpecificOutput.additionalContext // empty' < "$OUT"; }
no_stop_keys() { jq -r 'if (has("decision") or has("continue")) then "bad" else "ok" end' < "$OUT" 2>/dev/null || echo empty; }
out_shape() { # 何も出さないか、完全な JSON 1つだけか
  if [ ! -s "$OUT" ]; then echo none
  elif jq -e . < "$OUT" >/dev/null 2>&1 && [ "$(jq -s 'length' < "$OUT" 2>/dev/null)" = 1 ]; then echo json
  else echo broken; fi
}
payload_create() { # <path>  新しく作った Write（content はファイルの中身）
  jq -cn --arg p "$1" --rawfile c "$1" '{tool_name:"Write",tool_input:{file_path:$p,content:$c},tool_response:{type:"create"}}'
}

payload_edit() { # <path> <structuredPatch JSON>
  jq -cn --arg p "$1" --argjson sp "$2" --arg cwd "$R" \
    '{hook_event_name:"PostToolUse",tool_name:"Edit",cwd:$cwd,tool_input:{file_path:$p,old_string:"x",new_string:"y"},tool_response:{filePath:$p,structuredPatch:$sp}}'
}

echo "== Claude Code の Edit（structuredPatch）: 今回足した行だけに指摘が出る"
printf '既存の行で受け持つ。\njob の置き直しをする。\n' > "$R/doc.md"
run "$CL" "$(payload_edit "$R/doc.md" '[{"oldStart":1,"oldLines":1,"newStart":1,"newLines":2,"lines":[" 既存の行で受け持つ。","+job の置き直しをする。"]}]')"
ck "exit 0" 0 "$RC"
ck "出力は完全な JSON" json "$(out_shape)"
ck "hookEventName" PostToolUse "$(jq -r .hookSpecificOutput.hookEventName < "$OUT")"
ck "足した行の R1 が規則と行つきで出る" 1 "$(ctx | grep -c 'doc.md:2 \[R1\] 「置き直し」')"
ck "前からの未コミットの言い回しは出ない" 0 "$(ctx | grep -c '受け持つ' || true)"
ck "decision も continue も出さない" ok "$(no_stop_keys)"
ck "記録 claude run" 1 "$(tally claude run)"
ck "記録 claude hit" 1 "$(tally claude hit)"

echo "== Claude Code の Write（新しく作る）"
printf '先の確かめをする。\n' > "$R/new.md"
run "$CL" "$(jq -cn --arg p "$R/new.md" '{tool_name:"Write",tool_input:{file_path:$p,content:"先の確かめをする。\n"},tool_response:{type:"create",filePath:$p,structuredPatch:[]}}')"
ck "R2 が1行目から出る" 1 "$(ctx | grep -c 'new.md:1 \[R2\] 「の確かめ」')"

echo "== Claude Code の Write（上書き・差分あり／差分なし）"
printf '一行目\n穴がある。\n' > "$R/over.md"
run "$CL" "$(jq -cn --arg p "$R/over.md" '{tool_name:"Write",tool_input:{file_path:$p,content:"x"},tool_response:{type:"update",filePath:$p,structuredPatch:[{newStart:1,lines:[" 一行目","-前の行","+穴がある。"]}]}}')"
ck "差分ありは検査する" 1 "$(ctx | grep -c 'over.md:2 \[R1\] 「穴」')"
before=$(tally claude skip)
run "$CL" "$(jq -cn --arg p "$R/over.md" '{tool_name:"Write",tool_input:{file_path:$p,content:"x"},tool_response:{type:"update",filePath:$p}}')"
ck "差分なしは何も出さない" none "$(out_shape)"
ck "差分なしは skip に数える" $((before + 1)) "$(tally claude skip)"

echo "== Claude Code の Edit（structuredPatch なし）: 同じ文が引用の行と地の文にあるときは、誤った行を返さない"
printf '> 置き直しをする。\n置き直しをする。\n' > "$R/quote.md"
before=$(tally claude skip)
run "$CL" "$(jq -cn --arg p "$R/quote.md" '{tool_name:"Edit",tool_input:{file_path:$p,old_string:"前の文。",new_string:"置き直しをする。"},tool_response:{filePath:$p}}')"
ck "どちらの行を変えたかが決まらないので何も出さない" none "$(out_shape)"
ck "skip に数える" $((before + 1)) "$(tally claude skip)"
printf '> 置き直しの例を引く。\n置き直しをする。\n' > "$R/quote2.md"
run "$CL" "$(jq -cn --arg p "$R/quote2.md" '{tool_name:"Edit",tool_input:{file_path:$p,old_string:"前の文。",new_string:"置き直しをする。"},tool_response:{filePath:$p}}')"
ck "変えた文が1か所だけなら、その行（地の文の2行目）を返す" 1 "$(ctx | grep -c 'quote2.md:2 \[R1\]')"
ck "引用の1行目は返さない" 0 "$(ctx | grep -c 'quote2.md:1 ' || true)"
printf '置き直しをする。\n次の行で受け持つ。\n' > "$R/tail.md"
run "$CL" "$(jq -cn --arg p "$R/tail.md" '{tool_name:"Edit",tool_input:{file_path:$p,old_string:"",new_string:"置き直しをする。\n"},tool_response:{filePath:$p}}')"
ck "末尾に改行のある new_string: 変えた1行目を返す" 1 "$(ctx | grep -c 'tail.md:1 \[R1\] 「置き直し」')"
ck "末尾に改行のある new_string: 次の行は足した行に数えない" 0 "$(ctx | grep -c '受け持つ' || true)"

echo "== 位置が一通りに決まらないときは返さない"
printf '置き直しをする。\n置き直しをする。\n' > "$R/twice.md"
before=$(tally claude skip)
run "$CL" "$(jq -cn --arg p "$R/twice.md" '{tool_name:"Edit",tool_input:{file_path:$p,old_string:"前",new_string:"置き直しをする。"},tool_response:{filePath:$p}}')"
ck "何も出さない" none "$(out_shape)"
ck "skip に数える" $((before + 1)) "$(tally claude skip)"

echo "== Codex の apply_patch（Add と Update）"
printf '出口を決める。\n' > "$R/cx.md"
printf '# 見出し\n既存の受け持つ行。\n新しく穴がある。\n末尾\n' > "$R/up.md"
patch=$'*** Begin Patch\n*** Add File: cx.md\n+出口を決める。\n*** Update File: up.md\n@@\n 既存の受け持つ行。\n+新しく穴がある。\n 末尾\n*** End Patch'
run "$CX" "$(jq -cn --arg c "$patch" --arg cwd "$R" '{hook_event_name:"PostToolUse",tool_name:"apply_patch",cwd:$cwd,tool_input:{command:$c}}')"
ck "exit 0" 0 "$RC"
ck "Add の行" 1 "$(ctx | grep -c 'cx.md:1 \[R1\] 「出口」')"
ck "Update の足した行" 1 "$(ctx | grep -c 'up.md:3 \[R1\] 「穴」')"
ck "Update の前後の行は出ない" 0 "$(ctx | grep -c '受け持つ' || true)"
ck "記録 codex hit" 1 "$(tally codex hit)"

echo "== Codex の hunk が書いたあとのファイルに無いときは返さない"
patch=$'*** Begin Patch\n*** Update File: up.md\n@@\n 無い行\n+穴がある。\n*** End Patch'
run "$CX" "$(jq -cn --arg c "$patch" --arg cwd "$R" '{tool_name:"apply_patch",cwd:$cwd,tool_input:{command:$c}}')"
ck "何も出さない" none "$(out_shape)"
ck "skip に数える" 1 "$(tally codex skip)"

echo "== 日本語の無い行・git の外・種類の外は skip"
printf 'alpha\n' > "$R/en.md"
before=$(tally claude skip)
run "$CL" "$(payload_create "$R/en.md")"
mkdir -p "$T/nogit"
printf '置き直し\n' > "$T/nogit/x.md"
run "$CL" "$(payload_create "$T/nogit/x.md")"
printf '置き直し\n' > "$R/x.csv"
run "$CL" "$(payload_create "$R/x.csv")"
ck "3回とも skip" $((before + 3)) "$(tally claude skip)"
ck "何も出さない" none "$(out_shape)"

echo "== 名簿の path: で外したファイルは検査しない"
printf 'path:fixtures/*\t\tテストの材料\n' > "$R/.ja-wording-allow.tsv"
mkdir -p "$R/fixtures"
printf '置き直し\n' > "$R/fixtures/a.md"
run "$CL" "$(payload_create "$R/fixtures/a.md")"
ck "何も出さない" none "$(out_shape)"
ck "--file でも外す（hook と結果が合う）" 0 "$("$PY" -I "$REPO_ROOT/canonical/hooks/scripts/ja-wording-check.py" --file "$R/fixtures/a.md" 2>/dev/null | wc -l | tr -d ' ')"
ck "--stdin でも外す" 0 "$(printf '置き直し\n' | (cd "$R" && "$PY" -I "$REPO_ROOT/canonical/hooks/scripts/ja-wording-check.py" --stdin fixtures/b.md) 2>/dev/null | wc -l | tr -d ' ')"
rm -f "$R/.ja-wording-allow.tsv"
ck "名簿が無ければ --file で指摘が出る" 1 "$("$PY" -I "$REPO_ROOT/canonical/hooks/scripts/ja-wording-check.py" --file "$R/fixtures/a.md" 2>/dev/null | grep -c 'R1')"

echo "== 作業を止めない（受入 A4）"
before=$(tally claude error)
run "$CL" '{not json'
ck "壊れた入力: exit 0" 0 "$RC"
ck "壊れた入力: 3 秒以内" 1 "$ELAPSED"
ck "壊れた入力: 何も出さない" none "$(out_shape)"
ck "壊れた入力: error に数える" $((before + 1)) "$(tally claude error)"

mkdir -p "$T/lonely/.claude"
cp "$HOOK" "$T/lonely/.claude/ja-wording-check.sh"
before=$(tally claude error)
run "$T/lonely/.claude/ja-wording-check.sh" "$(payload_edit "$R/doc.md" '[]')"
ck "本体が無い: exit 0" 0 "$RC"
ck "本体が無い: 3 秒以内" 1 "$ELAPSED"
ck "本体が無い: 何も出さない" none "$(out_shape)"
ck "本体が無い: error に数える" $((before + 1)) "$(tally claude error)"

# 本体が無いときは入力を読まずに終わる。書き手が標準入力を閉じなくても、包みのスクリプトは待たない。
before=$(tally claude error)
start=$("$PY" -c 'import time; print(time.time())')
set +e
{ payload_edit "$R/doc.md" '[]'; sleep 5; } | { "$HB" "$T/lonely/.claude/ja-wording-check.sh" > "$OUT" 2>/dev/null; "$PY" -c 'import time; print(time.time())' > "$T/lonely-end"; }
set -e
ck "本体が無い・閉じない標準入力: 包みのスクリプトは 3 秒以内に終わる" 1 "$("$PY" -c "print(1 if $(cat "$T/lonely-end") - $start <= 3.0 else 0)")"
ck "本体が無い・閉じない標準入力: 何も出さない" none "$(out_shape)"
ck "本体が無い・閉じない標準入力: error に数える" $((before + 1)) "$(tally claude error)"

mkdir -p "$T/nopy"
for c in cat dirname readlink date mkdir; do ln -s "$(command -v "$c")" "$T/nopy/$c"; done
before=$(tally claude error)
start_path="$PATH"
PATH="$T/nopy" run "$CL" "$(payload_edit "$R/doc.md" '[]')"
PATH="$start_path"
ck "python3 が無い: exit 0" 0 "$RC"
ck "python3 が無い: 3 秒以内" 1 "$ELAPSED"
ck "python3 が無い: 何も出さない" none "$(out_shape)"
ck "python3 が無い: error に数える" $((before + 1)) "$(tally claude error)"

for mode in crash partial; do
  mkdir -p "$T/$mode/.claude"
  cp "$HOOK" "$T/$mode/.claude/ja-wording-check.sh"
  if [ "$mode" = crash ]; then
    printf 'raise SystemExit(1 / 0)\n' > "$T/$mode/.claude/ja-wording-check.py"
  else
    printf 'import sys\nsys.stdout.write("{\\"hookSpecificOutput\\": {")\nsys.exit(3)\n' > "$T/$mode/.claude/ja-wording-check.py"
  fi
  before=$(tally claude error)
  run "$T/$mode/.claude/ja-wording-check.sh" "$(payload_edit "$R/doc.md" '[]')"
  ck "本体が落ちる（${mode}）: exit 0" 0 "$RC"
  ck "本体が落ちる（${mode}）: 3 秒以内" 1 "$ELAPSED"
  ck "本体が落ちる（${mode}）: 何も出さない" none "$(out_shape)"
  ck "本体が落ちる（${mode}）: error に数える" $((before + 1)) "$(tally claude error)"
done

# 5秒待つ git を PATH の先頭に置く。hook が返す規則（R1〜R3）は git を呼ばないので、すぐに終わる。
mkdir -p "$T/slowgit"
real_git="$(command -v git)"
printf '#!/bin/bash\nsleep 5\nexec "%s" "$@"\n' "$real_git" > "$T/slowgit/git"
chmod +x "$T/slowgit/git"
before=$(tally claude hit)
PATH="$T/slowgit:$PATH" run "$CL" "$(payload_edit "$R/doc.md" '[{"newStart":1,"lines":[" 既存の行で受け持つ。","+job の置き直しをする。"]}]')"
ck "遅い git（R1〜R3）: exit 0" 0 "$RC"
ck "遅い git（R1〜R3）: 3 秒以内" 1 "$ELAPSED"
ck "遅い git（R1〜R3）: 指摘を返す" 1 "$(ctx | grep -c 'doc.md:2 \[R1\]')"
ck "遅い git（R1〜R3）: R5 を書かない" 0 "$(ctx | grep -c 'R5')"
ck "遅い git（R1〜R3）: hit に数える" $((before + 1)) "$(tally claude hit)"

# 全部の規則（R5 を含む）を当てると git を呼ぶ。2 秒の期限で打ち切り、そこまでの指摘だけを返す。
before=$(tally claude error)
JA_WORDING_ALL_RULES=1 PATH="$T/slowgit:$PATH" run "$CL" "$(payload_edit "$R/doc.md" '[{"newStart":1,"lines":[" 既存の行で受け持つ。","+job の置き直しをする。"]}]')"
ck "遅い git: exit 0" 0 "$RC"
ck "遅い git: 3 秒以内" 1 "$ELAPSED"
ck "遅い git: 完全な JSON" json "$(out_shape)"
ck "遅い git: そこまでの指摘を返す" 1 "$(ctx | grep -c 'doc.md:2 \[R1\]')"
ck "遅い git: 飛ばした規則を書く" 1 "$(ctx | grep -c 'R5（時間の上限）')"
ck "遅い git: decision も continue も出さない" ok "$(no_stop_keys)"
ck "遅い git: error に数える" $((before + 1)) "$(tally claude error)"

echo "== 指摘の無い日本語の行は clean"
printf '設定を確認する。\n' > "$R/ok.md"
run "$CL" "$(payload_create "$R/ok.md")"
ck "何も出さない" none "$(out_shape)"
ck "記録 claude clean" 1 "$(tally claude clean)"

echo "== 呼び出し元から errexit を受け継いでも exit 0（SHELLOPTS）"
for p in "$R/ok.md" "$R/en.md"; do
  set +e
  payload_create "$p" | env SHELLOPTS=errexit "$HB" "$CL" > "$OUT" 2>/dev/null
  RC=$?
  set -e
  ck "SHELLOPTS=errexit（${p##*/}）: exit 0" 0 "$RC"
done
set +e
payload_edit "$R/doc.md" '[{"newStart":1,"lines":[" 既存の行で受け持つ。","+job の置き直しをする。"]}]' | env SHELLOPTS=errexit "$HB" "$CL" > "$OUT" 2>/dev/null
RC=$?
set -e
ck "SHELLOPTS=errexit（指摘あり）: exit 0" 0 "$RC"
ck "SHELLOPTS=errexit（指摘あり）: 指摘を返す" 1 "$(ctx | grep -c 'doc.md:2 \[R1\]')"

echo "== 標準入力が閉じられなくても 3 秒以内に終わる"
before=$(tally claude error)
start=$("$PY" -c 'import time; print(time.time())')
set +e
# パイプの右側で、hook が終わった時刻と終了コードを書き残す（左側の書き手は 5 秒待つので、
# パイプ全体の時間では hook がいつ終わったかが分からない）
{ payload_create "$R/ok.md"; sleep 5; } | {
  "$HB" "$CL" > "$OUT" 2>/dev/null
  echo "$?" > "$R/hook-rc"
  "$PY" -c 'import time; print(time.time())' > "$R/hook-end"
}
set -e
end=$("$PY" -c 'import time; print(time.time())')
RC=$(cat "$R/hook-rc")
hook_end=$(cat "$R/hook-end")
ck "閉じない標準入力: exit 0" 0 "$RC"
ck "閉じない標準入力: error に数える" $((before + 1)) "$(tally claude error)"
ck "閉じない標準入力: 本体は 3 秒以内に終わる" 1 "$("$PY" -c "print(1 if $hook_end - $start <= 3.0 else 0)")"
ck "閉じない標準入力: 何も出さない" none "$(out_shape)"
ck "閉じない標準入力: 全体は 5 秒の書き手と同じ程度で終わる" 1 "$("$PY" -c "print(1 if $end - $start <= 6.0 else 0)")"

echo "== 入力と書いたあとのファイルが食い違うときは返さない"
printf '受け持つ行がある。\n' > "$R/mismatch.md"
before=$(tally claude skip)
run "$CL" "$(jq -cn --arg p "$R/mismatch.md" '{tool_name:"Write",tool_input:{file_path:$p,content:"設定を確認する。\n"},tool_response:{type:"create"}}')"
ck "Write の content と食い違う: 何も出さない" none "$(out_shape)"
ck "Write の content と食い違う: skip に数える" $((before + 1)) "$(tally claude skip)"
printf '受け持つ行がある。\n' > "$R/cxmis.md"
patch=$'*** Begin Patch\n*** Add File: cxmis.md\n+設定を確認する。\n*** End Patch'
before=$(tally codex skip)
run "$CX" "$(jq -cn --arg c "$patch" --arg cwd "$R" '{tool_name:"apply_patch",cwd:$cwd,tool_input:{command:$c}}')"
ck "Codex の Add と食い違う: 何も出さない" none "$(out_shape)"
ck "Codex の Add と食い違う: skip に数える" $((before + 1)) "$(tally codex skip)"

echo "== patch の行の終わりに CR があっても照合する"
printf '一行目\n穴がある。\n' > "$R/crlf.md"
run "$CL" "$(payload_edit "$R/crlf.md" '[{"newStart":1,"lines":[" 一行目\r","+穴がある。\r"]}]')"
ck "CR つきの structuredPatch: 指摘を返す" 1 "$(ctx | grep -c 'crlf.md:2 \[R1\] 「穴」')"

echo "== 入れ子のリポジトリの中のファイルは、作業の場所からのパスで書く"
mkdir -p "$R/child"
git -C "$R/child" init -q -b main
printf '出口を決める。\n' > "$R/child/guide.md"
run "$CL" "$(jq -cn --arg p "$R/child/guide.md" --arg cwd "$R" --rawfile c "$R/child/guide.md" '{tool_name:"Write",cwd:$cwd,tool_input:{file_path:$p,content:$c},tool_response:{type:"create"}}')"
ck "入れ子: child/guide.md と書く" 1 "$(ctx | grep -c 'child/guide.md:1 \[R1\]')"
rm -rf "$R/child"

echo "== #726 の例（受入 A1）を、hook の経路で1行ずつ足して、本体と同じ規則と語が返る"
a1="$REPO_ROOT/tests/canonical/hooks/fixtures/ja-wording/a1-examples.md"
a1_ok=0
a1_n=0
while IFS= read -r line; do
  case "$line" in ''|'#'*) continue ;; esac
  printf '前の行。\n%s\n' "$line" > "$R/a1.md"
  want=$(printf '%s\n' "$line" | (cd "$R" && "$PY" -I "$REPO_ROOT/canonical/hooks/scripts/ja-wording-check.py" --stdin a1.md) | awk -F'\t' '{print "a1.md:2 [" $3 "] 「" $4 "」"}' | sort)
  run "$CL" "$(payload_edit "$R/a1.md" "$(jq -cn --arg l "$line" '[{newStart:1,lines:[" 前の行。",("+" + $l)]}]')")"
  got=$(ctx | grep -o 'a1.md:[0-9]* \[R[0-9]\] 「[^」]*」' | sort || true)
  a1_n=$((a1_n + 1))
  if [ -n "$want" ] && [ "$want" = "$got" ]; then a1_ok=$((a1_ok + 1)); fi
done < <(grep -v '^\(重要なのは\|以下では\|ここから見て\)' "$a1")
ck "A1 の例の数（H5 の11行と R3 の3行）" 14 "$a1_n"
ck "A1 の H5 と R3 の例（R4 を除く）が、hook でも同じ行・規則・語で返る" "$a1_n" "$a1_ok"
rm -f "$R/a1.md"

echo "== 1回に結果を1つだけ書く"
runs=$(tally claude run)
sum=$(( $(tally claude skip) + $(tally claude clean) + $(tally claude hit) + $(tally claude error) ))
ck "claude の run と結果の合計が等しい" "$runs" "$sum"
runs=$(tally codex run)
sum=$(( $(tally codex skip) + $(tally codex clean) + $(tally codex hit) + $(tally codex error) ))
ck "codex の run と結果の合計が等しい" "$runs" "$sum"

echo
echo "PASS: $PASS  FAIL: $FAIL"
[ "$FAIL" -eq 0 ]
