#!/usr/bin/env bash
set -uo pipefail

# test_cloud_guard_plugin.sh — cloud のセッションに届ける止める側の hook の plugin の検証（#785）。
#
# 本物の Claude Code は起こさず、plugin の hook の定義から command を取り出して、hook と同じ形
# （標準入力に PreToolUse の JSON）で流す。HOOK_FIRING_DIR を一時ディレクトリに向け、手元の
# 発火記録には書かない。
# 検証する軸:
#   - マーケットプレイスと plugin の定義が JSON として読め、plugin の root と hook の定義を指す
#   - hook の command が指す script が plugin の root の中にある
#   - CLAUDE_CODE_REMOTE=true のとき、破壊コマンド・force push・形の崩れたコミットを止め、
#     ふつうのコマンドは通す
#   - CLAUDE_CODE_REMOTE が true でなければ、何も止めない（手元の hook と二重にしない）
#   - hub の外（origin がほかのリポジトリ・git の外）では、cloud でも何も止めない

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
MARKET="$REPO_ROOT/.claude-plugin/marketplace.json"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

if ! _TMP_DIR="$(mktemp -d)" || [[ -z "$_TMP_DIR" || ! -d "$_TMP_DIR" ]]; then
  echo "FAIL: 一時ディレクトリを作れません"; exit 1
fi
trap 'rm -rf "$_TMP_DIR"' EXIT

PASS=0; FAIL=0
ck() { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }

echo "[1] 定義が読め、plugin の root と hook の定義を指す"
ck "marketplace.json が JSON" "0" "$(jq empty "$MARKET" >/dev/null 2>&1; echo $?)"
SRC="$(jq -r '.plugins[] | select(.name == "hub-cloud-guard") | .source' "$MARKET")"
ck "plugin の source" "./canonical/hooks" "$SRC"
ROOT="$REPO_ROOT/${SRC#./}"
MANIFEST="$ROOT/.claude-plugin/plugin.json"
ck "plugin.json が JSON" "0" "$(jq empty "$MANIFEST" >/dev/null 2>&1; echo $?)"
ck "plugin の名前" "hub-cloud-guard" "$(jq -r .name "$MANIFEST")"
HOOKS_REL="$(jq -r .hooks "$MANIFEST")"
HOOKS="$ROOT/${HOOKS_REL#./}"
ck "hook の定義が JSON" "0" "$(jq empty "$HOOKS" >/dev/null 2>&1; echo $?)"
N="$(jq '.hooks.PreToolUse[0].hooks | length' "$HOOKS")"
ck "PreToolUse(Bash) に3本" "3" "$N"
ck "matcher は Bash" "Bash" "$(jq -r '.hooks.PreToolUse[0].matcher' "$HOOKS")"

echo "[2] command が指す script が plugin の root の中にある"
for i in $(seq 0 $((N - 1))); do
  cmd="$(jq -r ".hooks.PreToolUse[0].hooks[$i].command" "$HOOKS")"
  # shellcheck disable=SC2016  # sed の式の中の ${CLAUDE_PLUGIN_ROOT} は文字として探す
  rel="$(printf '%s' "$cmd" | sed -n 's|.*\${CLAUDE_PLUGIN_ROOT}/\([^"]*\)".*|\1|p')"
  ck "hook $i の入口（${rel}）" "yes" "$([[ -n "$rel" && -f "$ROOT/$rel" ]] && echo yes || echo no)"
  # 入口に渡す script の名前（command の最後の語）も、入口と同じディレクトリにある。
  name="${cmd##* }"
  ck "hook $i の script（${name}）" "yes" "$([[ -f "$ROOT/$(dirname "$rel")/$name" ]] && echo yes || echo no)"
done

# 走らせる場所の偽のリポジトリ。origin だけを変え、hub とほかのリポジトリを作る。
make_repo() {
  git init -q "$1"
  git -C "$1" remote add origin "$2"
}
HUB_DIR="$_TMP_DIR/hub"
OTHER_DIR="$_TMP_DIR/other"
make_repo "$HUB_DIR" "https://github.com/stlwolf/ai-development-hub.git"
make_repo "$OTHER_DIR" "https://github.com/someone/other-repo"
mkdir -p "$_TMP_DIR/no-git"

# <remote の値> <コマンド> — 3本を順に流し、止めた本数を返す（止める＝exit 2・通す＝exit 0）。
# 0 と 2 のほかの終了コード（script が見つからない 127 や、中の失敗の 1 など）は hook が壊れて
# いるので、本数の代わりに「hook <番号> が exit <コード>」を返して検査を落とし、標準エラーを出す。
# 3つ目の引数は、hook の入力の cwd（走らせる場所）。省くと hub の偽のリポジトリ。
denied() {
  local remote="$1" c="$2" cwd="${3:-$HUB_DIR}" i cmd rc count=0 errs=""
  for i in $(seq 0 $((N - 1))); do
    cmd="$(jq -r ".hooks.PreToolUse[0].hooks[$i].command" "$HOOKS")"
    # 入力はファイルから渡す。パイプにすると、標準入力を読まずに抜ける hook（cloud でないとき）で
    # 書き手の jq が SIGPIPE（141）になり、pipefail でそれが終了コードに出てしまう。
    jq -nc --arg c "$c" --arg d "$cwd" \
      '{hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$d,tool_input:{command:$c}}' \
      > "$_TMP_DIR/input.json"
    HOOK_FIRING_DIR="$_TMP_DIR/hfr" CLAUDE_PROJECT_DIR="$cwd" CLAUDE_CODE_REMOTE="$remote" \
      CLAUDE_PLUGIN_ROOT="$ROOT" sh -c "$cmd" < "$_TMP_DIR/input.json" >/dev/null 2>"$_TMP_DIR/stderr"
    rc=$?
    case "$rc" in
      0) ;;
      2) count=$((count + 1)) ;;
      *)
        errs+="hook $i が exit $rc "
        sed 's/^/    stderr: /' "$_TMP_DIR/stderr" >&2
        ;;
    esac
  done
  if [[ -n "$errs" ]]; then printf '%s' "$errs"; else printf '%s' "$count"; fi
}

echo "[3] cloud（CLAUDE_CODE_REMOTE=true）では止める"
ck "rm -rf / を止める"                 "1" "$(denied true 'rm -rf /')"
ck "force push を止める"               "1" "$(denied true 'git push --force origin x')"
ck "形の崩れたコミットを止める"        "1" "$(denied true 'git commit -m "bad message"')"
ck "ふつうのコマンドは通す"            "0" "$(denied true 'ls -la')"
ck "形の合ったコミットは通す"          "0" "$(denied true 'git commit -m "fix: 直す"')"

echo "[4] cloud でなければ何も止めない"
ck "rm -rf / も通す（手元の hook が止める）" "0" "$(denied '' 'rm -rf /')"
ck "force push も通す"                       "0" "$(denied false 'git push --force origin x')"

echo "[4b] hub の外では cloud でも何も止めない（ほかのリポジトリに hub の決まりを持ち込まない）"
ck "ほかのリポジトリでは rm -rf / も通す"        "0" "$(denied true 'rm -rf /' "$OTHER_DIR")"
ck "ほかのリポジトリでは force push も通す"      "0" "$(denied true 'git push --force origin x' "$OTHER_DIR")"
ck "ほかのリポジトリでは形の崩れたコミットも通す" "0" "$(denied true 'git commit -m "bad message"' "$OTHER_DIR")"
ck "git の外でも通す"                            "0" "$(denied true 'git commit -m "bad message"' "$_TMP_DIR/no-git")"
ck "hub の下のディレクトリでは止める"            "1" "$(mkdir -p "$HUB_DIR/sub"; denied true 'git commit -m "bad message"' "$HUB_DIR/sub")"

echo "[5] hook が壊れていれば検査が落ちる（検査そのものの確かめ）"
GOOD_ROOT="$ROOT"
ROOT="$_TMP_DIR/empty-root"
mkdir -p "$ROOT"
got="$(denied true 'ls' 2>/dev/null)"
ck "script が無い（exit 127）を通したことにしない" "yes" "$([[ "$got" == *"exit 127"* ]] && echo yes || echo no)"
ROOT="$GOOD_ROOT"

echo
echo "=== test_cloud_guard_plugin: PASS=$PASS FAIL=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
