#!/usr/bin/env bash
set -uo pipefail

# test_link_project_context.sh — クラウドの作業ツリーにだけリンクを作る script の検証（#591・#780）。
#
# 一時ディレクトリに偽の hub（git の作業ツリー・canonical/rules・canonical/skills）を組んで走らせる。
# 本物の作業ツリーには触らない。
# 検証する軸:
#   - --cloud が無ければ何も作らずに止まる（手元で二重に読ませない）
#   - 規則の全部と、一覧（canonical/cloud/context.list）のスキル・エージェント・コマンドを、
#     canonical/ への相対のリンクとして作る
#   - 2回流しても同じ結果になる
#   - 作ったものが git status に出ない（info/exclude）
#   - 正本から消えたものを指す壊れたリンクを外す。人が置いたファイルには触らない
#   - 正本に無いものとリンクでないファイルは、触らずに exit 1 で知らせる
#   - 一覧から外したものを外す。一覧の書き方の誤りを知らせる
#   - 本物の hub の一覧が、正本とそろっている

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
LINKER="$REPO_ROOT/scripts/cloud/link-project-context.sh"

[[ -f "$LINKER" ]] || { echo "FAIL: script not found: $LINKER"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "SKIP: git required"; exit 0; }

if ! _TMP_DIR="$(mktemp -d)" || [[ -z "$_TMP_DIR" || ! -d "$_TMP_DIR" ]]; then
  echo "FAIL: 一時ディレクトリを作れません"; exit 1
fi
trap 'rm -rf "$_TMP_DIR"' EXIT

PASS=0; FAIL=0
ck()  { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }

SKILLS=(pr-conventions branch-naming issue-conventions conventional-commits)

# <名前> — 偽の hub を作り、HUB に入れる。規則2つ・スキル4つ・エージェント1つ・コマンド1つと、
# それを全部書いた一覧を持つ。一覧に無いスキル（local-only）も1つ置く。
HUB=""
fresh() {
  HUB="$_TMP_DIR/$1/ai-development-hub"
  mkdir -p "$HUB/canonical/rules" "$HUB/canonical/skills" "$HUB/canonical/agents" \
    "$HUB/canonical/commands/review" "$HUB/canonical/cloud"
  printf 'rule a\n' > "$HUB/canonical/rules/a-rule.md"
  printf 'rule b\n' > "$HUB/canonical/rules/b-rule.md"
  local s
  for s in "${SKILLS[@]}" local-only; do
    mkdir -p "$HUB/canonical/skills/$s"
    printf -- '---\nname: %s\n---\n' "$s" > "$HUB/canonical/skills/$s/SKILL.md"
  done
  printf 'agent\n' > "$HUB/canonical/agents/researcher.md"
  printf 'command\n' > "$HUB/canonical/commands/review/pr-review.md"
  {
    printf '# comment line\n\n'
    for s in "${SKILLS[@]}"; do printf 'skill %s  # 行末の注記\n' "$s"; done
    printf 'agent researcher\n'
    printf 'command pr-review\n'
  } > "$HUB/canonical/cloud/context.list"
  git -C "$HUB" init -q
  git -C "$HUB" add -A
  git -C "$HUB" -c user.name=t -c user.email=t@example.invalid commit -q -m init
}
# shebang 任せにせず、いま走っている bash で起動する。
run() { OUT="$(bash "$LINKER" "$@" 2>&1)"; RC=$?; }
OUT=""; RC=0

echo "[1] --cloud が無ければ止まり、何も作らない"
fresh no-flag
run --repo "$HUB"
ck  "exit 2"                 "2" "$RC"
ckc "理由を言う"             "$OUT" "--cloud が無い"
ck  ".claude を作らない"     "no" "$([[ -e "$HUB/.claude" ]] && echo yes || echo no)"
ck  ".agents を作らない"     "no" "$([[ -e "$HUB/.agents" ]] && echo yes || echo no)"

echo "[2] 規則の全部と、一覧のスキル・エージェント・コマンドを、相対のリンクとして作る"
fresh basic
run --cloud --repo "$HUB"
ck "exit 0" "0" "$RC"
ck "規則 a のリンク" "../../canonical/rules/a-rule.md" "$(readlink "$HUB/.claude/rules/a-rule.md")"
ck "規則 b のリンク" "../../canonical/rules/b-rule.md" "$(readlink "$HUB/.claude/rules/b-rule.md")"
for s in "${SKILLS[@]}"; do
  ck "Claude の $s" "../../canonical/skills/$s" "$(readlink "$HUB/.claude/skills/$s")"
  ck "Codex の $s"  "../../canonical/skills/$s" "$(readlink "$HUB/.agents/skills/$s")"
  ck "$s の SKILL.md が辿れる" "yes" "$([[ -f "$HUB/.claude/skills/$s/SKILL.md" ]] && echo yes || echo no)"
done
ck "エージェントのリンク" "../../canonical/agents/researcher.md" "$(readlink "$HUB/.claude/agents/researcher.md")"
ck "コマンドは平らに張る" "../../canonical/commands/review/pr-review.md" "$(readlink "$HUB/.claude/commands/pr-review.md")"
ck "一覧に無いスキルは張らない" "no" "$([[ -e "$HUB/.claude/skills/local-only" ]] && echo yes || echo no)"

echo "[3] 作ったものが git status に出ない"
ck "git status が空" "" "$(git -C "$HUB" status --short)"
ckc "exclude に .claude/rules" "$(cat "$HUB/.git/info/exclude")" "/.claude/rules/"
ckc "exclude に .agents/skills" "$(cat "$HUB/.git/info/exclude")" "/.agents/skills/"
ckc "exclude に .claude/agents" "$(cat "$HUB/.git/info/exclude")" "/.claude/agents/"
ckc "exclude に .claude/commands" "$(cat "$HUB/.git/info/exclude")" "/.claude/commands/"

echo "[4] 2回流しても同じ結果になる"
before="$(cd "$HUB" && find .claude .agents -print0 | sort -z | xargs -0 ls -ld | awk '{print $1, $NF}')"
run --cloud --repo "$HUB"
ck  "exit 0" "0" "$RC"
ckc "作ったのは0" "$OUT" "作った 0"
ck  "リンクが変わらない" "$before" "$(cd "$HUB" && find .claude .agents -print0 | sort -z | xargs -0 ls -ld | awk '{print $1, $NF}')"
ck  "exclude の行が増えない" "1" "$(grep -cxF '/.claude/rules/' "$HUB/.git/info/exclude")"

echo "[5] 正本から消えたものを指すリンクを外し、正本に足したものを張る"
git -C "$HUB" rm -q canonical/rules/b-rule.md
printf 'rule c\n' > "$HUB/canonical/rules/c-rule.md"
printf 'mine\n' > "$HUB/.claude/rules/my-note.md"
run --cloud --repo "$HUB"
ck  "exit 0" "0" "$RC"
ck  "消えた規則のリンクを外す" "no" "$([[ -L "$HUB/.claude/rules/b-rule.md" ]] && echo yes || echo no)"
ck  "足した規則を張る" "../../canonical/rules/c-rule.md" "$(readlink "$HUB/.claude/rules/c-rule.md")"
ck  "人が置いたファイルは残す" "mine" "$(cat "$HUB/.claude/rules/my-note.md")"

echo "[6] 正本に無いものと、リンクでないファイルは触らずに知らせる"
fresh problems
git -C "$HUB" rm -q -r canonical/skills/branch-naming
mkdir -p "$HUB/.agents/skills/pr-conventions"
printf 'local\n' > "$HUB/.agents/skills/pr-conventions/SKILL.md"
run --cloud --repo "$HUB"
ck  "exit 1" "1" "$RC"
ckc "無いスキルを言う" "$OUT" "canonical/skills/branch-naming/SKILL.md"
ckc "リンクでないものを言う" "$OUT" ".agents/skills/pr-conventions"
ck  "リンクでないものに触らない" "local" "$(cat "$HUB/.agents/skills/pr-conventions/SKILL.md")"
ck  "ほかのスキルは張る" "../../canonical/skills/issue-conventions" "$(readlink "$HUB/.claude/skills/issue-conventions")"

echo "[7] repo が見つからなければ止まる"
run --cloud --repo "$_TMP_DIR/nowhere"
ck "exit 2" "2" "$RC"

echo "[8] info/exclude の最後が改行で終わっていなくても、前の行につながらない"
fresh no-newline
printf '# last line without newline' > "$HUB/.git/info/exclude"
run --cloud --repo "$HUB"
ck  "exit 0" "0" "$RC"
ck  "git status が空" "" "$(git -C "$HUB" status --short)"
ck  "前の行が残る" "1" "$(grep -cxF '# last line without newline' "$HUB/.git/info/exclude")"
ck  ".claude/rules の行が独立している" "1" "$(grep -cxF '/.claude/rules/' "$HUB/.git/info/exclude")"

echo "[9] 一覧から外したものを外す。人が置いたリンクには触らない"
fresh delisted
run --cloud --repo "$HUB"
ln -s ../../elsewhere/mine "$HUB/.claude/skills/mine"
grep -v '^skill branch-naming' "$HUB/canonical/cloud/context.list" | grep -v '^agent ' > "$HUB/list.tmp"
mv "$HUB/list.tmp" "$HUB/canonical/cloud/context.list"
run --cloud --repo "$HUB"
ck  "exit 0" "0" "$RC"
ck  "外したスキル（Claude）" "no" "$([[ -L "$HUB/.claude/skills/branch-naming" ]] && echo yes || echo no)"
ck  "外したスキル（Codex）"  "no" "$([[ -L "$HUB/.agents/skills/branch-naming" ]] && echo yes || echo no)"
ck  "外したエージェント"     "no" "$([[ -L "$HUB/.claude/agents/researcher.md" ]] && echo yes || echo no)"
ck  "残したスキルはそのまま" "../../canonical/skills/pr-conventions" "$(readlink "$HUB/.claude/skills/pr-conventions")"
ck  "人が置いたリンクは残す" "../../elsewhere/mine" "$(readlink "$HUB/.claude/skills/mine")"

echo "[9b] canonical/ を指して人が別の名前で置いたリンクは、一覧から外す処理でも掃除でも残す"
fresh alias
run --cloud --repo "$HUB"
ln -s ../../canonical/skills/branch-naming "$HUB/.claude/skills/my-alias"
ln -s ../../canonical/agents/researcher.md "$HUB/.claude/agents/my-agent.md"
ln -s ../../canonical/commands/review/pr-review.md "$HUB/.claude/commands/my-review.md"
ln -s ../../canonical/skills/gone "$HUB/.claude/skills/my-broken"
grep -v '^skill branch-naming' "$HUB/canonical/cloud/context.list" | grep -v '^command ' > "$HUB/list.tmp"
mv "$HUB/list.tmp" "$HUB/canonical/cloud/context.list"
run --cloud --repo "$HUB"
ck  "exit 0" "0" "$RC"
ck  "外したスキルの通常のリンクは外す" "no" "$([[ -L "$HUB/.claude/skills/branch-naming" ]] && echo yes || echo no)"
ck  "外したコマンドの通常のリンクは外す" "no" "$([[ -L "$HUB/.claude/commands/pr-review.md" ]] && echo yes || echo no)"
ck  "スキルの別名は残す" "../../canonical/skills/branch-naming" "$(readlink "$HUB/.claude/skills/my-alias")"
ck  "エージェントの別名は残す" "../../canonical/agents/researcher.md" "$(readlink "$HUB/.claude/agents/my-agent.md")"
ck  "コマンドの別名は残す" "../../canonical/commands/review/pr-review.md" "$(readlink "$HUB/.claude/commands/my-review.md")"
ck  "壊れた別名も残す" "../../canonical/skills/gone" "$(readlink "$HUB/.claude/skills/my-broken")"

echo "[10] 一覧の書き方の誤りを知らせ、ほかの行は張る"
fresh badlist
printf 'skill\nwidget foo\nskill a b\nskill ../x\ncommand nothing\n' >> "$HUB/canonical/cloud/context.list"
run --cloud --repo "$HUB"
ck  "exit 1" "1" "$RC"
ckc "名前の無い行" "$OUT" "「種類 名前」の形ではありません: skill"
ckc "知らない種類" "$OUT" "知らない種類です: widget"
ckc "余計な語" "$OUT" "「種類 名前」の形ではありません: skill a b"
ckc "パスを書いた名前" "$OUT" "名前にパスは書けません: ../x"
ckc "無いコマンド" "$OUT" "canonical/commands/*/nothing.md"
ck  "正しい行は張る" "../../canonical/skills/pr-conventions" "$(readlink "$HUB/.claude/skills/pr-conventions")"

echo "[10b] 張れなかった行があっても、一覧に残っているもののリンクは外さない"
fresh dupcmd
run --cloud --repo "$HUB"
mkdir -p "$HUB/canonical/commands/other"
printf 'dup\n' > "$HUB/canonical/commands/other/pr-review.md"
run --cloud --repo "$HUB"
ck  "exit 1" "1" "$RC"
ckc "2件あると言う" "$OUT" "1つに決まりません（2 件）"
ck  "既存のコマンドのリンクは残す" "../../canonical/commands/review/pr-review.md" "$(readlink "$HUB/.claude/commands/pr-review.md")"

echo "[10c] 読めない行があれば、一覧から外したもののリンクも外さない"
fresh brokenlist
run --cloud --repo "$HUB"
grep -v '^agent ' "$HUB/canonical/cloud/context.list" > "$HUB/list.tmp"
printf 'widget foo\n' >> "$HUB/list.tmp"
mv "$HUB/list.tmp" "$HUB/canonical/cloud/context.list"
run --cloud --repo "$HUB"
ck  "exit 1" "1" "$RC"
ckc "外さないと言う" "$OUT" "リンクは外しません"
ck  "外したエージェントのリンクも残す" "../../canonical/agents/researcher.md" "$(readlink "$HUB/.claude/agents/researcher.md")"

echo "[11] 一覧のファイルが無ければ止まる"
fresh nolist
git -C "$HUB" rm -q canonical/cloud/context.list
run --cloud --repo "$HUB"
ck  "exit 2" "2" "$RC"
ckc "理由を言う" "$OUT" "一覧のファイルがありません"

echo "[12] 本物の hub の一覧が、正本とそろっている"
fresh real
cp "$REPO_ROOT/canonical/cloud/context.list" "$HUB/canonical/cloud/context.list"
rm -rf "$HUB/canonical/skills" "$HUB/canonical/agents" "$HUB/canonical/commands"
cp -R "$REPO_ROOT/canonical/skills" "$REPO_ROOT/canonical/agents" "$REPO_ROOT/canonical/commands" "$HUB/canonical/"
run --cloud --repo "$HUB"
ck  "本物の一覧で exit 0" "0" "$RC"
for s in "${SKILLS[@]}"; do
  ckc "規約の $s が一覧にある" "$(cat "$REPO_ROOT/canonical/cloud/context.list")" "skill $s"
done

echo
echo "=== test_link_project_context: PASS=$PASS FAIL=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
