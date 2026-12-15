#!/usr/bin/env bash
set -uo pipefail

# test_cloud_setup.sh — cloud の環境の setup から呼ぶ入口（scripts/cloud/setup.sh）の検証（#779）。
#
# 本物の hub の scripts/ と canonical/ を一時ディレクトリの git の作業ツリーに写し、HOME も
# 一時ディレクトリに向けて走らせる。本物の作業ツリーと本物のホームには触らない。
# setup の shellcheck を入れる段に apt を走らせないよう、shellcheck が既にある環境でだけ流す。
# 検証する軸:
#   - --cloud が無ければ何もせずに止まる
#   - リンクを作り、hub の CLI を ~/bin に張り、~/.bashrc の先頭に PATH の行を1度だけ書く
#   - 2回流しても ~/.bashrc の行が増えない
#   - ~/bin に張った CLI を、Bash ツールの PATH の先（HUB_CLOUD_SYSTEM_BIN）にもリンクする

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

command -v git >/dev/null 2>&1 || { echo "SKIP: git required"; exit 0; }
command -v shellcheck >/dev/null 2>&1 || { echo "SKIP: shellcheck が無い環境では apt の段に入るので流さない"; exit 0; }

if ! _TMP_DIR="$(mktemp -d)" || [[ -z "$_TMP_DIR" || ! -d "$_TMP_DIR" ]]; then
  echo "FAIL: 一時ディレクトリを作れません"; exit 1
fi
trap 'rm -rf "$_TMP_DIR"' EXIT

PASS=0; FAIL=0
ck()  { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }

HUB="$_TMP_DIR/ai-development-hub"
FAKE_HOME="$_TMP_DIR/home"
mkdir -p "$HUB" "$FAKE_HOME"
# Bash ツールの PATH に乗せる先（既定は /usr/local/bin）を一時ディレクトリに差し替える。
# 本物の /usr/local/bin には書かない。
SYS_BIN="$_TMP_DIR/system-bin"
mkdir -p "$SYS_BIN"
export HUB_CLOUD_SYSTEM_BIN="$SYS_BIN"
cp -R "$REPO_ROOT/scripts" "$REPO_ROOT/canonical" "$HUB/"
mkdir -p "$HUB/projects"
# sync-bin.sh の CMD_SOURCES が指す project をそろえる（--check が全件を見るので）。
cp -R "$REPO_ROOT/projects/orchestration-engine" "$REPO_ROOT/projects/arena-compare" \
  "$REPO_ROOT/projects/wezterm-ai-mode" "$HUB/projects/"
git -C "$HUB" init -q
git -C "$HUB" add -A
git -C "$HUB" -c user.name=t -c user.email=t@example.invalid commit -q -m init

SETUP="$HUB/scripts/cloud/setup.sh"
run() { OUT="$(HOME="$FAKE_HOME" bash "$SETUP" "$@" 2>&1)"; RC=$?; }
OUT=""; RC=0

echo "[1] --cloud が無ければ止まり、何もしない"
run
ck  "exit 2" "2" "$RC"
ckc "理由を言う" "$OUT" "--cloud が無い"
ck  ".bashrc を作らない" "no" "$([[ -e "$FAKE_HOME/.bashrc" ]] && echo yes || echo no)"
ck  "リンクを作らない" "no" "$([[ -e "$HUB/.claude" ]] && echo yes || echo no)"

echo "[2] リンク・CLI・PATH をそろえる"
run --cloud
ck  "exit 0" "0" "$RC"
ck  "規則のリンク" "../../canonical/rules/behavioral-rule.md" "$(readlink "$HUB/.claude/rules/behavioral-rule.md")"
ck  "oe を HOME の bin に張る" "yes" "$([[ -L "$FAKE_HOME/bin/oe" ]] && echo yes || echo no)"
ck  "PATH の行が1つ" "1" "$(grep -c 'ai-development-hub cloud setup' "$FAKE_HOME/.bashrc")"
ck  ".bashrc を読むと HOME の bin が PATH に入る" "yes" \
  "$(HOME="$FAKE_HOME" PATH=/usr/bin:/bin bash -c '. "$HOME/.bashrc"; case ":$PATH:" in *":$HOME/bin:"*) echo yes ;; *) echo no ;; esac')"
ck  "git status が空" "" "$(git -C "$HUB" status --short)"

ckc "CLI の全件を確かめたと言う" "$OUT" "全件がそろっていることを確かめた"
ck  "oe を Bash ツールの PATH の先にもリンクする" "$FAKE_HOME/bin/oe" "$(readlink "$SYS_BIN/oe")"
ck  "CLI の全件をリンクする" "$(bash "$HUB/scripts/sync/sync-bin.sh" --list | wc -l | tr -d ' ')" \
  "$(find "$SYS_BIN" -maxdepth 1 -type l | wc -l | tr -d ' ')"
ck  ".bashrc を読まないシェルでも oe が見つかる" "$SYS_BIN/oe" \
  "$(env -i HOME="$FAKE_HOME" PATH="$SYS_BIN:/usr/bin:/bin" bash --norc --noprofile -c 'command -v oe' < /dev/null)"

echo "[3] 2回流しても同じ"
run --cloud
ck  "exit 0" "0" "$RC"
ck  "PATH の行が増えない" "1" "$(grep -c 'ai-development-hub cloud setup' "$FAKE_HOME/.bashrc")"

echo "[3b] 先頭で return する ~/.bashrc でも、非対話の bash で oe が見つかる"
# よくある ~/.bashrc の形。前の版が末尾に足した行も残っている。
# shellcheck disable=SC2016  # ~/.bashrc に書く行なので、ここでは展開させない
{
  printf '%s\n' 'case $- in *i*) ;; *) return ;; esac' '[ -z "$PS1" ] && return' 'export KEEP_ME=1'
  grep -F 'ai-development-hub cloud setup' "$FAKE_HOME/.bashrc"
} > "$FAKE_HOME/bashrc.tmp"
mv "$FAKE_HOME/bashrc.tmp" "$FAKE_HOME/.bashrc"
run --cloud
ck  "exit 0" "0" "$RC"
ck  "PATH の行は1つ" "1" "$(grep -c 'ai-development-hub cloud setup' "$FAKE_HOME/.bashrc")"
ck  "PATH の行が先頭" "yes" "$(head -n 1 "$FAKE_HOME/.bashrc" | grep -qF 'ai-development-hub cloud setup' && echo yes || echo no)"
ck  "もとの行を残す" "1" "$(grep -cxF 'export KEEP_ME=1' "$FAKE_HOME/.bashrc")"
ck  "非対話の bash で oe が今回のリンクを指す" "$FAKE_HOME/bin/oe" \
  "$(HOME="$FAKE_HOME" PATH=/usr/bin:/bin bash -c '. "$HOME/.bashrc"; command -v oe')"

echo "[3c] ~/.bashrc を読めなかったら、元のファイルを変えずに 1 で終わる"
# PATH の行を外す grep -vxF だけを失敗させる偽の grep を、PATH の先頭に置く。
FAKE_BIN="$_TMP_DIR/fake-grep-bin"
mkdir -p "$FAKE_BIN"
REAL_GREP="$(command -v grep)"
cat > "$FAKE_BIN/grep" <<FAKE
#!/usr/bin/env bash
[[ "\${1:-}" == "-vxF" ]] && exit 2
exec "$REAL_GREP" "\$@"
FAKE
chmod +x "$FAKE_BIN/grep"
# shellcheck disable=SC2016  # ~/.bashrc に書く行なので、ここでは展開させない
printf '%s\n' '[ -z "$PS1" ] && return' 'export KEEP_ME=1' > "$FAKE_HOME/.bashrc"
cp "$FAKE_HOME/.bashrc" "$_TMP_DIR/bashrc.before"
OUT="$(HOME="$FAKE_HOME" PATH="$FAKE_BIN:$PATH" bash "$SETUP" --cloud 2>&1)"; RC=$?
ck  "exit 1" "1" "$RC"
ckc "書けなかったと言う" "$OUT" "書けなかった"
ck  "元のファイルがバイト単位で変わらない" "same" \
  "$(cmp -s "$_TMP_DIR/bashrc.before" "$FAKE_HOME/.bashrc" && echo same || echo changed)"

echo "[3e] 置き換えに失敗しても、元のファイルを変えずに 1 で終わる"
rm -f "$FAKE_BIN/grep"
cat > "$FAKE_BIN/mv" <<'FAKE'
#!/usr/bin/env bash
exit 1
FAKE
chmod +x "$FAKE_BIN/mv"
OUT="$(HOME="$FAKE_HOME" PATH="$FAKE_BIN:$PATH" bash "$SETUP" --cloud 2>&1)"; RC=$?
ck  "exit 1" "1" "$RC"
ck  "元のファイルがバイト単位で変わらない" "same" \
  "$(cmp -s "$_TMP_DIR/bashrc.before" "$FAKE_HOME/.bashrc" && echo same || echo changed)"
ck  "一時ファイルを残さない" "0" "$(find "$FAKE_HOME" -maxdepth 1 -name '.bashrc.hub-setup.*' | wc -l | tr -d ' ')"
rm -f "$FAKE_BIN/mv"

echo "[3f] ~/.bashrc がリンクなら、リンクを残してリンク先を書き換える"
mkdir -p "$FAKE_HOME/dotfiles"
cp "$_TMP_DIR/bashrc.before" "$FAKE_HOME/dotfiles/bashrc"
chmod 600 "$FAKE_HOME/dotfiles/bashrc"
rm -f "$FAKE_HOME/.bashrc"
ln -s dotfiles/bashrc "$FAKE_HOME/.bashrc"
run --cloud
ck  "exit 0" "0" "$RC"
ck  "リンクのまま" "dotfiles/bashrc" "$(readlink "$FAKE_HOME/.bashrc")"
ck  "リンク先の先頭に PATH の行" "yes" "$(head -n 1 "$FAKE_HOME/dotfiles/bashrc" | grep -qF 'ai-development-hub cloud setup' && echo yes || echo no)"
ck  "リンク先のもとの行を残す" "1" "$(grep -cxF 'export KEEP_ME=1' "$FAKE_HOME/dotfiles/bashrc")"
ck  "リンク先の権限を引き継ぐ" "600" "$(stat -c %a "$FAKE_HOME/dotfiles/bashrc" 2>/dev/null || stat -f %Lp "$FAKE_HOME/dotfiles/bashrc")"
rm -f "$FAKE_HOME/.bashrc"

echo "[3d] 空の ~/.bashrc でも PATH の行を書く"
: > "$FAKE_HOME/.bashrc"
run --cloud
ck  "exit 0" "0" "$RC"
ck  "行は PATH の行の1つだけ" "1" "$(wc -l < "$FAKE_HOME/.bashrc" | tr -d ' ')"
ck  "PATH の行が先頭" "yes" "$(head -n 1 "$FAKE_HOME/.bashrc" | grep -qF 'ai-development-hub cloud setup' && echo yes || echo no)"

echo "[3g] Bash ツールの PATH の先に、ほかのものが先にあれば触らずに 1 で終わる"
rm -f "$SYS_BIN/oe-tree"
printf 'mine\n' > "$SYS_BIN/oe-tree"
run --cloud
ck  "exit 1" "1" "$RC"
ckc "触らないと言う" "$OUT" "ほかのものが先にあるので触りません"
ck  "先にあったファイルはそのまま" "mine" "$(cat "$SYS_BIN/oe-tree")"
ck  "ほかのリンクはそろう" "$FAKE_HOME/bin/oe" "$(readlink "$SYS_BIN/oe")"
rm -f "$SYS_BIN/oe-tree"

echo "[3i] ~/bin のものが hub を指すリンクでなければ、Bash ツールの PATH の先に張らない"
rm -f "$SYS_BIN/oe-tree" "$FAKE_HOME/bin/oe-tree"
printf '#!/bin/sh\necho other\n' > "$FAKE_HOME/bin/oe-tree"
chmod +x "$FAKE_HOME/bin/oe-tree"
run --cloud
ck  "exit 1" "1" "$RC"
ckc "張らないと言う" "$OUT" "hub の repo を指すリンクでないので張りません"
ck  "Bash ツールの PATH の先に出さない" "no" "$([[ -L "$SYS_BIN/oe-tree" || -e "$SYS_BIN/oe-tree" ]] && echo yes || echo no)"
ck  "ほかのリンクはそろう" "$FAKE_HOME/bin/oe" "$(readlink "$SYS_BIN/oe")"
rm -f "$FAKE_HOME/bin/oe-tree"
run --cloud
ck  "HOME の bin を張り直すとそろう" "$FAKE_HOME/bin/oe-tree" "$(readlink "$SYS_BIN/oe-tree")"

echo "[3h] Bash ツールの PATH の先が無ければ、1 で終わる"
OUT="$(HOME="$FAKE_HOME" HUB_CLOUD_SYSTEM_BIN="$_TMP_DIR/no-such-dir" bash "$SETUP" --cloud 2>&1)"; RC=$?
ck  "exit 1" "1" "$RC"
ckc "書けないと言う" "$OUT" "に書けない"

echo "[4] CLI の正本が欠けていれば、0 で終わらせずに知らせる"
rm -rf "$HUB/projects/wezterm-ai-mode"
run --cloud
ck  "exit 1" "1" "$RC"
ckc "そろっていないと言う" "$OUT" "そろっていないものがある"
ckc "sync-bin.sh の出力を残す" "$OUT" "wez"

echo
echo "=== test_cloud_setup: PASS=$PASS FAIL=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
