#!/usr/bin/env bash
# shellcheck disable=SC2016  # 表のコマンドは意図して単一引用符の文字列（$HOME 等は展開させない）
set -euo pipefail

# test_hook_judgment.sh — 止める側のフック2本（block-destructive / block-force-push）の
# 判定（allow / deny）を表で固定し、迂回を捕まえる（#429）。
#
# フックには JSON を標準入力で渡して判定だけをさせる。コマンドは1つも実行しない。
# 発火の記録は HOOK_FIRING_DIR を一時ディレクトリに向けて、実物の記録を汚さない。
#
# 群の意味（plan の DJ-10）:
#   A 固定        — 今の判定。変更前でも通る。受入の錨ではない
#   B 迂回の捕捉  — 変更前の master では落ちる。受入の錨
#   C 安全な形    — 今 allow で、変更後も allow のまま。誤検知の見張り
#   D 意図した変更 — 今の過検知を allow に直す。変更前では落ちる
#   E 終わること  — 閉じない構文や深い入れ子でも timeout の下で 0 か 2 に到達する
#   F 回帰の捕捉  — 差分検査（新旧のフックに同じ入力を判定させて比べたもの）で見つかった
#                  「変更前は止めていたのに変更後は通す」形と、再承認で範囲に入れた抜け。
#                  錨は「再承認の前の PR の先端（362e5be）では落ち、直したあとは通る」
#
# 実行系: フックを起動する bash は HOOK_BASH（既定はこのテストを動かしている bash）。
#   bash tests/canonical/hooks/test_hook_judgment.sh        # PATH の bash（5 系）
#   /bin/bash tests/canonical/hooks/test_hook_judgment.sh   # 3.2
# 変更前のスクリプトに当てるときは HOOKS_DIR で scripts の置き場を差し替える。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
HOOKS_DIR="${HOOKS_DIR:-$REPO_ROOT/canonical/hooks/scripts}"
HB="${HOOK_BASH:-$BASH}"
BD="$HOOKS_DIR/block-destructive.sh"
FP="$HOOKS_DIR/block-force-push.sh"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
command -v timeout >/dev/null 2>&1 || { echo "SKIP: timeout required"; exit 0; }
[[ -f "$BD" && -f "$FP" ]] || { echo "FAIL: hooks not found under $HOOKS_DIR"; exit 1; }

_TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$_TMP_DIR"; }
trap cleanup EXIT
STATE="$_TMP_DIR/state"
mkdir -p "$STATE"

echo "hooks: $HOOKS_DIR"
echo "bash:  $HB ($("$HB" -c 'echo "$BASH_VERSION"'))"

PASS=0; FAIL=0
GN=(A B C D E F); GP=(0 0 0 0 0 0); GF=(0 0 0 0 0 0)
gidx() { case "$1" in A) echo 0 ;; B) echo 1 ;; C) echo 2 ;; D) echo 3 ;; E) echo 4 ;; F) echo 5 ;; *) echo "bad group: $1" >&2; exit 1 ;; esac; }

deny_lines() { [[ -f "$STATE/deny.jsonl" ]] && wc -l < "$STATE/deny.jsonl" | tr -d ' ' || echo 0; }

# t <群> <allow|deny> <bd|fp> <rule または -> <コマンド>
# 1行で rc・permission の JSON・deny.jsonl の rule と stderr の理由（deny）／行数が増えないこと（allow）を照合する。
t() {
  local group="$1" expect="$2" hook="$3" rule="$4" cmd="$5"
  local script before after rc out perm last_rule why=""
  case "$hook" in bd) script="$BD" ;; fp) script="$FP" ;; *) echo "bad hook: $hook"; exit 1 ;; esac
  before="$(deny_lines)"
  out="$(jq -cn --arg c "$cmd" '{tool_input:{command:$c}}' \
        | timeout 10 env HOOK_FIRING_DIR="$STATE" CLAUDE_PROJECT_DIR=/tmp "$HB" "$script" 2>"$_TMP_DIR/stderr")" && rc=0 || rc=$?
  after="$(deny_lines)"
  perm="$(printf '%s' "$out" | jq -r '.permission // empty' 2>/dev/null || true)"
  case "$expect" in
    allow)
      [[ "$rc" == 0 ]]        || why="rc=$rc (want 0)"
      [[ "$perm" == allow ]]  || why="${why:+$why; }permission=[$perm] (want allow)"
      [[ "$after" == "$before" ]] || why="${why:+$why; }deny.jsonl grew ($before -> $after)"
      ;;
    deny)
      [[ "$rc" == 2 ]]        || why="rc=$rc (want 2)"
      [[ "$perm" == deny ]]   || why="${why:+$why; }permission=[$perm] (want deny)"
      # #788: Claude Code は exit 2 のとき stderr を拒否理由に使う。JSON の理由と同じ文が出ていること
      [[ -s "$_TMP_DIR/stderr" && "$(cat "$_TMP_DIR/stderr")" == "$(printf '%s' "$out" | jq -r '.user_message // empty' 2>/dev/null)" ]] \
        || why="${why:+$why; }stderr does not carry the deny reason"
      last_rule="$(tail -1 "$STATE/deny.jsonl" 2>/dev/null | jq -r '.rule // empty' 2>/dev/null || true)"
      [[ "$last_rule" == "$rule" ]] || why="${why:+$why; }rule=[$last_rule] (want $rule)"
      ;;
    *) echo "bad expect: $expect"; exit 1 ;;
  esac
  local shown="${cmd//$'\n'/⏎}" gi
  gi="$(gidx "$group")"
  if [[ -z "$why" ]]; then
    PASS=$((PASS + 1)); GP[gi]=$((GP[gi] + 1))
    echo "  PASS [$group] $hook $expect: $shown"
  else
    FAIL=$((FAIL + 1)); GF[gi]=$((GF[gi] + 1))
    echo "  FAIL [$group] $hook $expect: $shown  -- $why"
  fi
}

# guide <名前> <文>: 直前の t が出した拒否の理由に、次の手を案内する文が入っていることを見る（F の件数に入れる）
guide() {
  local gi; gi="$(gidx F)"
  if grep -qF -- "$2" "$_TMP_DIR/stderr"; then
    PASS=$((PASS + 1)); GP[gi]=$((GP[gi] + 1))
    echo "  PASS [F] $1"
  else
    FAIL=$((FAIL + 1)); GF[gi]=$((GF[gi] + 1))
    echo "  FAIL [F] $1  -- $(cut -c1-200 "$_TMP_DIR/stderr")"
  fi
}

NL=$'\n'
TAB=$'\t'

echo "[A] 今の判定を固定する（変更前でも通る）"
t A allow bd - 'echo hello'
t A deny  bd rm-destructive 'rm -rf /'
t A deny  bd rm-destructive 'rm -rf ~'
t A deny  bd rm-destructive 'rm -rf $HOME'
t A deny  bd rm-destructive 'rm -rf ~/'
t A deny  bd rm-destructive 'rm -rf ~/x'
t A deny  bd rm-destructive 'rm -rf $HOME/x'
t A deny  bd rm-destructive 'rm -rf /tmp/x'
t A deny  bd rm-destructive 'rm -rf .'
t A deny  bd rm-destructive 'rm -rf ..'
t A deny  bd rm-destructive 'rm -rf /*'
t A deny  bd rm-destructive 'rm -fr /'
t A deny  bd rm-destructive 'rm -r -f /'
t A deny  bd rm-destructive 'rm --recursive --force /'
t A deny  bd rm-destructive 'rm -rf -- /'
t A deny  bd rm-destructive 'rm -Rf /'
t A deny  bd rm-destructive 'rm -rfv /'
t A deny  bd rm-destructive 'rm -rf node_modules /'
t A deny  bd rm-destructive 'rm -rf / 2>/dev/null'
t A deny  bd rm-destructive 'sudo rm -rf /'
t A deny  bd rm-destructive 'sudo -E rm -rf /'
t A deny  bd rm-destructive 'rm -rf / & true'
t A allow bd - 'rm -rf node_modules'
t A allow bd - 'rm -rf node_modules dist'
t A allow bd - 'rm -rf foo'
t A allow bd - 'rm -rf ../x'
t A allow bd - 'rm -r /'
t A allow bd - 'rm -f /'
t A allow bd - 'rm -rf'
t A deny  bd chmod-recursive-root 'chmod -R 777 /'
t A deny  bd chown-recursive-root 'chown -R u /'
t A deny  bd mkfs 'mkfs.ext4 /dev/sda'
t A deny  bd dd-device 'dd if=/dev/zero of=/dev/sda'
t A deny  bd git-reset-hard 'git reset --hard'
t A deny  bd git-reset-hard 'git reset -q --hard HEAD~1'
t A deny  bd git-clean-fdx 'git clean -fdx'
t A deny  bd git-clean-fdx 'git clean -xfd'
t A deny  bd git-clean-fdx 'git clean -f -d -x'
t A allow bd - 'git clean --force -n'
t A allow bd - 'git clean -fd'
t A allow bd - 'git reset --soft HEAD~1'
t A allow bd - 'git push --force'
t A deny  bd sql-destructive 'psql -c "DROP TABLE x"'
t A deny  bd sql-destructive 'echo "DROP TABLE x"'
t A deny  bd sql-destructive 'cd x && psql -c "drop database x"'
t A deny  bd sql-destructive "cat > f <<'EOF'${NL}TRUNCATE TABLE x${NL}EOF"
t A deny  fp force-push 'git push --force'
t A deny  fp force-push 'git push -f origin x'
t A deny  fp force-push 'git -C x push --force'
t A deny  fp force-push 'git push origin x -f'
t A deny  fp force-push 'git push --force-with-lease --force'
t A deny  fp force-push 'git commit -m x && git push --force'
t A allow fp - 'git push origin main'
t A allow fp - 'git push --force-with-lease origin x'
t A allow fp - 'git push --force-if-includes origin x'
t A allow fp - 'echo hello'
t A allow fp - 'rm -rf /'

echo "[B] 迂回の捕捉（変更前の master では落ちる・受入の錨）"
# issue 本文の3つの形
t B deny bd rm-destructive 'cd /tmp && rm -rf /'
t B deny bd rm-destructive 'true; rm -rf ~'
t B deny bd rm-destructive 'bash -c "rm -rf /"'
# 族1: 区切り
t B deny bd rm-destructive "sh -c 'rm -rf /'"
t B deny bd rm-destructive 'bash -lc "rm -rf /"'
t B deny bd rm-destructive "bash -c -- 'rm -rf /'"
t B deny bd rm-destructive "bash -o errexit -c 'rm -rf /'"
t B deny bd rm-destructive "zsh -c 'rm -rf /'"
t B deny bd rm-destructive 'cd x || rm -rf /'
t B deny bd rm-destructive 'ls | rm -rf /'
t B deny bd rm-destructive '(rm -rf /)'
t B deny bd rm-destructive '{ rm -rf /; }'
t B deny bd rm-destructive '$(rm -rf /)'
t B deny bd rm-destructive 'echo $(rm -rf /)'
t B deny bd rm-destructive 'echo "$(rm -rf /)"'
t B deny bd rm-destructive 'echo `rm -rf /`'
t B deny bd rm-destructive 'eval "rm -rf /"'
t B deny bd rm-destructive 'eval rm -rf /'
t B deny bd rm-destructive "true${NL}rm -rf /"
t B deny bd rm-destructive 'rm -rf node_modules && rm -rf /'   # 変更前でも deny（先頭が rm で / が対象に混ざる）。錨に数えない
t B deny bd git-reset-hard 'rm -rf node_modules && git reset --hard'
t B deny bd rm-destructive "cat <<EOF${NL}\$(rm -rf /)${NL}EOF"
t B deny bd rm-destructive "cat <<EOF${NL}\`rm -rf /\`${NL}EOF"
t B deny bd rm-destructive 'if true; then rm -rf /; fi'
t B deny bd rm-destructive 'case x in x) rm -rf /;; esac'
# 族2: 前置き
t B deny bd rm-destructive ' rm -rf /'
t B deny bd rm-destructive '\rm -rf /'
t B deny bd rm-destructive '/bin/rm -rf /'
t B deny bd rm-destructive 'env rm -rf /'
t B deny bd rm-destructive 'env -u git rm -rf /'
t B deny bd rm-destructive 'command rm -rf /'
t B deny bd rm-destructive 'exec rm -rf /'
t B deny bd rm-destructive 'nohup rm -rf /'
t B deny bd rm-destructive 'time rm -rf /'
t B deny bd rm-destructive 'timeout 10 rm -rf /'
t B deny bd rm-destructive 'FOO=1 rm -rf /'
t B deny bd rm-destructive '>/dev/null rm -rf /'
t B deny bd rm-destructive '! rm -rf /'
t B deny bd rm-destructive 'sudo -u root rm -rf /'
# 族3: 対象の書き方
t B deny bd rm-destructive 'rm -rf "/"'
t B deny bd rm-destructive "rm -rf '/'"
t B deny bd rm-destructive 'rm -rf "~"'
t B deny bd rm-destructive 'rm -rf "$HOME"'
t B deny bd rm-destructive 'rm -rf ${HOME}'
t B deny bd rm-destructive 'rm -rf "${HOME}"/x'
t B deny bd rm-destructive 'rm -rf ./'
t B deny bd rm-destructive 'rm -rf ~user'
t B deny bd rm-destructive 'rm -rf "/my dir"'
t B deny bd rm-destructive "\$'rm' -rf /"
t B deny bd rm-destructive 'r\m -rf /'
t B deny bd rm-destructive "r\\${NL}m -rf /"
t B deny bd rm-destructive "rm -r\\${NL}f /"
# ほかの検査（同じ型の抜け）
t B deny bd chmod-recursive-root 'cd x && chmod -R 777 /'
t B deny bd chown-recursive-root 'cd x && chown -R u /'
t B deny bd mkfs 'cd x && mkfs.ext4 /dev/sda'
t B deny bd dd-device 'cd x && dd if=/dev/zero of=/dev/sda'
t B deny bd git-reset-hard 'cd x && git reset --hard'
t B deny bd git-reset-hard 'git -C x reset --hard'
t B deny bd git-reset-hard 'git stash; git reset --hard'
t B deny bd git-clean-fdx 'cd x && git clean -fdx'
t B deny bd git-clean-fdx 'git -C x clean -fdx'
# 意図した deny（DJ-3 の境界の固定）
t B deny bd rm-destructive 'echo rm -rf /'
t B deny bd rm-destructive 'git rm -rf .'
# 入れ子の上限（9段で nesting-limit）
t B deny bd nesting-limit 'eval eval eval eval eval eval eval eval eval echo x'
# force-push
t B deny fp force-push 'cd x && git push --force'
t B deny fp force-push 'true; git push -f'
t B deny fp force-push 'bash -c "git push --force"'
t B deny fp force-push 'sudo git push --force'
t B deny fp force-push 'eval "git push --force"'
# + で始まる refspec は --force と同じく強制の push になる（#435）
t B deny fp force-push 'git push origin +HEAD:main'
t B deny fp force-push 'git push origin +main'
t B deny fp force-push 'git push origin x +main'
t B deny fp force-push "git push origin '+main'"
t B deny fp force-push 'git push origin "+refs/heads/*:refs/heads/*"'
t B deny fp force-push 'git -C x push origin +main'
t B deny fp force-push 'cd x && git push origin +main'
t B deny fp force-push 'git push --force-with-lease origin +main'
t B deny fp force-push 'git push origin -- +main'
# 実装SO（ゲート4）の指摘から
t B deny bd rm-destructive "r\$'m' -rf /"
t B deny bd rm-destructive "env -u bash sh -c 'rm -rf /'"
t B deny fp force-push "env -u bash sh -c 'git push --force'"
t B deny bd rm-destructive "cat <<EOF${NL}\$(rm \\${NL}-rf /)${NL}EOF"
t B deny bd rm-destructive "cat <<EOF${NL}\$(printf ')'; rm -rf /)${NL}EOF"
t B deny bd rm-destructive "cat <<\$'EOF'${NL}text${NL}EOF${NL}rm -rf /"
t B deny bd rm-destructive "cat <<\"E\\OF\"${NL}text${NL}E\\OF${NL}rm -rf /"
t B deny bd git-reset-hard 'echo $(( $(git reset --hard) + 1 ))'
t B deny bd rm-destructive 'echo "$(( $(rm -rf /) ))"'
# Copilot のレビュー（PR #434）の指摘から。次の4行（<( ) と git clean -e）は変更前でも deny で、
# 新しい走査器が一度落としていた形（非回帰の守り）。錨に数えない
t B deny bd rm-destructive 'rm -rf <(true) /'
t B deny fp force-push 'git push <(true) --force'
t B deny bd rm-destructive "cat <<E\\${NL}OF${NL}text${NL}EOF${NL}rm -rf /"
t B deny fp force-push "cat <<E\\${NL}OF${NL}text${NL}EOF${NL}git push --force"
t B deny bd rm-destructive "cat <<EOF${NL}\\\\${NL}EOF${NL}rm -rf /"
t B deny fp force-push "cat <<EOF${NL}\\\\${NL}EOF${NL}git push --force"
t B deny bd rm-destructive 'echo "$( (true); rm -rf /)"'
t B deny fp force-push 'echo "$( (true); git push --force)"'
t B deny bd rm-destructive "bash -O extglob -c 'rm -rf /'"
t B deny fp force-push "bash -O extglob -c 'git push --force'"
t B deny bd git-clean-fdx "git clean -fdx -e'*.json'"
t B deny bd git-clean-fdx "git clean -fdx -e '-n'"
t B deny bd rm-destructive 'env -u rm -- rm -rf /'
# heredoc の区切り語の読み方（#858）。どの行も、止める対象を無害な touch に替えた形を bash 3.2・4.4・5.2・5.3 で
# 動かし、実行されることを確かめてある。区切り語の中の置換と $'…' の \x などは、bash の版で値が変わる形が
# あるので、値を求めずに unanalyzable で止める
t B deny bd unanalyzable "cat <<'EOF'\$(x)${NL}body${NL}EOF\$(x)${NL}rm -rf ~${NL}EOF\$${NL}"
t B deny fp unanalyzable "cat <<'EOF'\$(x)${NL}body${NL}EOF\$(x)${NL}git push --force${NL}EOF\$${NL}"
t B deny bd unanalyzable "cat <<'EOF'\${x:-a b}${NL}body${NL}EOF\${x:-a b}${NL}rm -rf ~${NL}EOF\${x:-a${NL}"
t B deny bd unanalyzable "cat <<'EOF'\`x y\`${NL}body${NL}EOF\`x y\`${NL}rm -rf ~${NL}EOF\`x${NL}"
t B deny bd unanalyzable "cat <<E\$[1 + 2]${NL}body${NL}E\$[1 + 2]${NL}rm -rf ~${NL}E\$[1${NL}"
t B deny bd unanalyzable "cat <<E<(x y)${NL}body${NL}E<(x y)${NL}rm -rf ~${NL}E${NL}"
t B deny bd unanalyzable "cat <<\"E\$(echo \"x y\")\"${NL}body${NL}E\$(echo x y)${NL}rm -rf ~${NL}E\$(echo x${NL}"
t B deny bd unanalyzable "cat <<\$'E\\x4fF'${NL}body${NL}EOF${NL}rm -rf ~${NL}E\\x4fF${NL}"
t B deny fp unanalyzable "cat <<\$'E\\x4fF'${NL}body${NL}EOF${NL}git push --force${NL}E\\x4fF${NL}"
t B deny bd rm-destructive "cat <<\$\"EOF\"${NL}body${NL}EOF${NL}rm -rf ~${NL}\$EOF${NL}"
t B deny fp force-push "cat <<\$\"EOF\"${NL}body${NL}EOF${NL}git push --force${NL}\$EOF${NL}"
t B deny bd rm-destructive "cat <<E\$\$'\\x41'${NL}body${NL}E\$\$\\x41${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "cat <<\"E\\${NL}F\"${NL}body${NL}EF${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "cat <<\$\\${NL}'E'${NL}body${NL}E${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "cat <<\\${NL}-'E'${NL}it's${NL}${TAB}E${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "cat <<-'${TAB}E'${NL}body${NL}${TAB}E${NL}rm -rf ~${NL}"
# バッククォートの中身は、bash と同じく、先に閉じの ` までを切り出し、\ を解いてから読む（#858）
t B deny bd rm-destructive "echo \`cat <<'EOF'\`${NL}rm -rf ~${NL}EOF${NL}"
t B deny fp force-push "echo \`cat <<'EOF'\`${NL}git push --force${NL}EOF${NL}"
t B deny bd rm-destructive "echo \`cat <<'EOF'\`${NL}rm -rf ~${NL}EOF${NL}\`"
t B deny bd rm-destructive "echo \`cat <<'EOF'${NL}body\`${NL}rm -rf ~${NL}EOF${NL}"
t B deny bd rm-destructive "echo \`cat <<'EOF'${NL}body${NL}EOF\`${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "echo \`cat <<'E\`${NL}rm -rf ~${NL}F'${NL}"
t B deny bd rm-destructive "echo \`cat <<\\\\EOF${NL}body${NL}EOF${NL}rm -rf ~${NL}\\\\EOF${NL}\`"
t B deny bd rm-destructive "echo \"\`cat <<\\\"EOF\\\"${NL}body${NL}EOF${NL}rm -rf ~${NL}\\\"EOF${NL}\`\""
t B deny bd rm-destructive "echo \`cat <<'E'${NL}body${NL}E\\${NL}${NL}rm -rf ~${NL}\`"
t B deny bd rm-destructive "echo \`cat <<E${NL}\\\$(rm -rf ~)${NL}E${NL}\`"
t B deny bd rm-destructive "echo \`echo \$(cat <<'E'${NL}b\`${NL}rm -rf ~${NL}E${NL}"
t B deny bd rm-destructive "echo \`echo 'a\`${NL}rm -rf ~${NL}echo '"
t B deny bd rm-destructive 'echo `echo a #b`; rm -rf ~'
t B deny bd rm-destructive 'echo `echo \`rm -rf ~\``'
t B deny fp force-push 'echo `echo \`git push --force\``'
# 置換の中の改行で、外側の行の heredoc を読み始めない（#858）
t B deny bd rm-destructive "cat <<'A' \`cat <<'B'\`${NL}B${NL}A${NL}rm -rf ~${NL}B${NL}"
t B deny bd rm-destructive "cat <<'A' \`echo x${NL}rm -rf ~${NL}\`${NL}body${NL}A${NL}"
t B deny bd rm-destructive "cat <<'A' \$(echo x${NL}rm -rf ~${NL})${NL}body${NL}A${NL}"
t B deny fp force-push "cat <<'A' \$(echo x${NL}git push --force${NL})${NL}body${NL}A${NL}"
# $( ) や <( ) の直下の heredoc は、区切り語の後ろに ) がある行（EOF) など）でも閉じる（#858）。
# 閉じたあとは、区切り語の直後からコマンドとして読み直す。EOF と ) の間に文字がある形と、heredoc を2つ
# 並べて1つ目を A) で閉じる形は、閉じない版もある（どれかの版で実行されるなら止める）
t B deny bd rm-destructive "X=\$(cat <<'EOF'${NL}body${NL}EOF)${NL}rm -rf ~${NL}"
t B deny fp force-push "X=\$(cat <<'EOF'${NL}body${NL}EOF)${NL}git push --force${NL}"
t B deny bd rm-destructive "git commit -m \"\$(cat <<'EOF'${NL}it's (ok)${NL}EOF)\" && rm -rf ~"
t B deny bd rm-destructive "echo \$(cat <<EOF${NL}body${NL}EOF)${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "echo \$(cat <<-'EOF'${NL}body${NL}${TAB}${TAB}EOF)${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "echo \$(cat <<'EOF'${NL}body${NL}EOF )${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "cat <(cat <<'EOF'${NL}body${NL}EOF)${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "echo \$(echo \$(cat <<'EOF'${NL}body${NL}EOF))${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "echo \"\$(cat <<EOF${NL}body${NL}E\\${NL}O\\${NL}F) \"${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "echo \"\$(cat <<EOF${NL}body${NL}EOF) \" \\${NL} x${NL}rm -rf ~${NL}"
t B deny bd rm-destructive "echo \$(cat <<'A' <<'B'${NL}a${NL}A${NL}b${NL}B)${NL}rm -rf ~${NL}"
t B deny bd unanalyzable "echo \$(cat <<'A' <<'B'${NL}a${NL}A)${NL}it's${NL}B${NL}rm -rf ~${NL}"
# $(( と (( は、)) が隣り合って閉じるときだけ算術式で、それ以外は中のサブシェルを実行する（#858）
t B deny bd rm-destructive 'echo $((rm -rf ~) )'
t B deny fp force-push 'echo $((git push --force) )'
t B deny bd rm-destructive 'echo $((rm -rf ~); echo x)'
t B deny bd rm-destructive 'echo "$((rm -rf ~) )"'
t B deny bd rm-destructive 'echo $((rm -rf ~) | (cat))'
t B deny bd rm-destructive 'echo $(((rm -rf ~) ) )'
t B deny bd rm-destructive "echo \$((echo ')' ; rm -rf ~) )"
t B deny bd rm-destructive 'echo $((echo "$(echo ")")"; rm -rf ~) )'
t B deny bd rm-destructive 'echo $(( $((rm -rf ~) ) + 1 ))'
t B deny bd rm-destructive 'echo ${x:-$((rm -rf ~) )}'
t B deny bd rm-destructive "cat <<E${NL}\$((rm -rf ~) )${NL}E"
t B deny bd rm-destructive '((rm -rf ~) )'
t B deny fp force-push '((git push --force); echo x)'
t B deny bd rm-destructive 'if ((rm -rf ~) ); then :; fi'
# 算術式でない $((…) …) の中で開いた heredoc は、その中で終わる（#858）
t B deny bd rm-destructive "echo \$((1) + (2<<1))${NL}rm -rf ~${NL}"
# 配列の添字の中の << と # は、heredoc でも注釈でもない（#858）
t B deny bd rm-destructive "a[1<<2]=1${NL}rm -rf ~"
t B deny fp force-push "a[1<<2]=1${NL}git push --force"
t B deny bd rm-destructive "a[1 << 2]+=1${NL}rm -rf ~"
t B deny bd rm-destructive "a[x|1<<2]=1${NL}rm -rf ~"
t B deny bd rm-destructive "a[b[1]<<2]=1${NL}rm -rf ~"
t B deny bd rm-destructive "x=1 a[1]=2 b[1<<2]=1${NL}rm -rf ~"
t B deny bd rm-destructive "if true; then a[1<<2]=1${NL}fi${NL}rm -rf ~"
t B deny bd rm-destructive "a=([1<<2]=x)${NL}rm -rf ~"
t B deny bd rm-destructive "declare -a a=(${NL}[1<<2]=x${NL})${NL}rm -rf ~"
t B deny bd rm-destructive 'declare -A a; a[x #]=1; rm -rf ~'
t B deny bd rm-destructive 'declare -A a; a=([x #]=1); rm -rf ~'
t B deny bd rm-destructive 'a["]"<<$(rm -rf ~)]=1'

echo "[C] 安全な形の守り（今 allow・変更後も allow）"
t C allow bd - "echo 'rm -rf /'"
t C allow bd - 'echo "rm -rf /"'
t C allow bd - 'git commit -m "fix: deny cd /tmp && rm -rf /"'
t C allow bd - "grep -n 'rm -rf /' file"
t C allow bd - "printf '%s\\n' 'cd /tmp && rm -rf /' > f"
t C allow bd - "python3 -c \"print('rm -rf /')\""
t C allow bd - "cat > f <<'EOF'${NL}rm -rf /${NL}EOF"
t C allow bd - "cat > f <<EOF${NL}rm -rf /${NL}EOF"
t C allow bd - "cat > f <<\"EOF\"${NL}rm -rf /${NL}EOF"
t C allow bd - "cat > f <<-'EOF'${NL}${TAB}rm -rf /${NL}${TAB}EOF"
t C allow bd - "cat <<A <<B${NL}A${NL}rm -rf /${NL}B"
t C allow bd - "cat > f <<'EOF'${NL}rm -rf /${NL}EOF${NL}echo done"
# #858 の直しで止めすぎないこと（どれも bash 3.2・4.4・5.2・5.3 で本文や引数のままで、実行されない）
t C allow bd - "cat <<'E\$(x)'${NL}rm -rf /${NL}E\$(x)"
t C allow bd - "cat <<\$'EOF'${NL}rm -rf /${NL}EOF"
t C allow bd - "echo \`cat <<'EOF'${NL}rm -rf /${NL}EOF${NL}\`"
t C allow fp - "echo \`cat <<'EOF'${NL}git push --force${NL}EOF${NL}\`"
t C allow bd - "echo \"\`cat <<'EOF'${NL}rm -rf /${NL}EOF${NL}\`\""
t C allow bd - "echo \`echo 'rm -rf /'\`"
t C allow bd - "echo \`echo \\\`echo 'rm -rf /'\\\`\`"
t C allow bd - "cat <<'A' \`echo x\`${NL}rm -rf /${NL}A"
t C allow bd - "cat <<'A' \`echo x${NL}\`${NL}rm -rf /${NL}A"
t C allow bd - "cat <<'A' \$(cat <<'B'${NL}b${NL}B${NL})${NL}rm -rf /${NL}A"
t C allow bd - "echo \"\$(cat <<'EOF'${NL}1) rm -rf /${NL}EOF${NL})\""
t C allow bd - "echo \"\$(cat <<'EOF'${NL}see EOF) and${NL}rm -rf /${NL}EOF${NL})\""
t C allow bd - "echo \$(cat <<'EOF'${NL}EOF x${NL}rm -rf /${NL}EOF${NL})"
t C allow bd - "cat <<'EOF'${NL}EOF)${NL}rm -rf /${NL}EOF"
t C allow bd - "(cat <<'EOF'${NL}EOF)${NL}rm -rf /${NL}EOF${NL})"
t C allow bd - "echo \`cat <<'EOF'${NL}EOF)${NL}rm -rf /${NL}EOF${NL}\`"
t C allow bd - "cat <<'X' \$(cat <<'EOF'${NL}body${NL}EOF)${NL}rm -rf /${NL}X"
t C allow fp - "echo \"\$(cat <<'EOF'${NL}see EOF) and${NL}git push --force${NL}EOF${NL})\""
t C allow bd - "echo \$((cat <<'E'${NL}rm -rf /${NL}E${NL}) )"
t C allow bd - "echo \$((echo 'rm -rf /') )"
t C allow bd - 'x=$(( (1<<2) + (3) )); (( x > (1<<2) )) && rm -rf node_modules'
t C allow bd - 'for ((i=0; i<(1<<2); i++)); do rm -rf node_modules; done'
t C allow bd - 'a[1<<2]=1; a["x y"]=2; b=([1<<2]=x "y#") && rm -rf node_modules'
t C allow bd - "a=(x) cat a[1 <<'E'${NL}rm -rf /${NL}E"
t C allow bd - "grep 'a[' <<'E'${NL}rm -rf /${NL}E"
t C allow bd - "[ -n x ] <<'E'${NL}rm -rf /${NL}E"
t C allow bd - "declare a[1<<2]=1${NL}rm -rf /${NL}2]=1"
t C allow bd - 'cd x && rm -rf node_modules'
t C allow bd - 'rm -rf node_modules > "/tmp/log"'
t C allow bd - 'rm -rf node_modules >/tmp/log'
t C allow bd - 'rm -rf node_modules 2>/tmp/err'
t C allow bd - 'rm -rf tmp && git status'
t C allow bd - 'command -v mkfs.ext4'
t C allow bd - 'type mkfs.ext4'
t C allow bd - 'ls -l /sbin/mkfs.ext4'
t C allow bd - 'test -x /sbin/mkfs.ext4'
t C allow bd - 'which rm'
t C allow bd - 'man rm'
t C allow bd - "printf '%s\\n' \"mk\\fs.ext4\""
t C allow bd - 'git commit -m "reset --hard"'
t C allow bd - 'git log --grep "clean -fdx"'
t C allow bd - 'git commit -m "chore: run git clean -fdx"'
t C allow bd - 'git rm -r --cached .'
t C allow bd - 'echo "$HOME"'
t C allow bd - 'cd / && ls'
t C allow bd - 'docker run --rm -it img sh'
t C allow bd - "printf '%s\\n' \${v:-rm -rf /}"
t C allow bd - 'echo $((1<<2))'
t C allow bd - 'echo foo # rm -rf /'
t C allow fp - 'git push origin main'
t C allow fp - 'git commit -m "git push --force" && git push origin x'
t C allow fp - 'echo "git push --force"'
t C allow fp - 'git log --oneline | grep push'
# 実装SO（ゲート4）の指摘から
t C allow bd - "cat <<EOF${NL}\\\$(rm -rf /)${NL}EOF"
t C allow bd - "cat <<EOF${NL}a\\${NL}EOF${NL}rm -rf /${NL}EOF"
t C allow bd - "git grep -n 'mkfs.ext4' -- canonical/hooks/README.md"
t C allow bd - "git commit -m \"fix: line1${NL}rm -rf / is only text\""
t C allow bd - 'echo $(( 1 << 2 )) && git status'
# Copilot のレビュー（PR #434）の指摘から
t C allow bd - 'rm -rf .//node_modules'
t C allow bd - 'diff <(sort a) <(sort b)'
# 再承認（判断8）で通すべき形: 置換を含む語が絶対パスに見えない・中の語が危険でない
t C allow bd - 'rm -rf "$(mktemp -d)"'
t C allow bd - 'rm -rf "$(mktemp -d)/build"'
t C allow bd - 'rm -rf "$(pwd)/dist"'
t C allow bd - 'cd "$(git rev-parse --show-toplevel)" && rm -rf node_modules'
t C allow bd - 'git commit -m "fix: $(date)"'
t C allow bd - 'echo "${x:-"}"}"'
t C allow bd - 'rm -rf ${x:-node_modules}'
t C allow bd - '(( x = 1 << 2 )) && git status'
t C allow bd - 'echo $[ 1 + 2 ]'
t C allow fp - 'git push -u origin x'
# + を含んでも、先頭でなければ強制ではない（#435）
t C allow fp - 'git push origin main'
t C allow fp - 'git push origin x:y+z'
t C allow fp - 'git push origin HEAD:refs/heads/a+b'
t C allow fp - 'git push --force-with-lease origin main'
t C allow fp - 'echo +main && git push origin main'

echo "[D] 意図した判定の変更（今の過検知を allow に直す・変更前では落ちる）"
t D allow bd - 'git clean -fd xdir'
t D allow bd - 'git clean -fdxn'
t D allow bd - 'git clean -fdx --dry-run'
t D allow bd - 'rm -rf node_modules # /'
t D allow bd - 'rm -rf node_modules >> /tmp/log 2>&1'
t D allow bd - 'rm -rf node_modules &> /tmp/log'
t D allow bd - 'mkfs.ext4'
t D allow bd - 'git clean -fdxn -e x'
t D allow fp - 'git push --force-with-lease # --force'

echo "[E] 終わること（閉じない構文・深い入れ子でも 0 か 2 に到達する）"
t E allow bd - 'echo "unclosed'
t E deny  bd rm-destructive 'rm -rf / "'
t E allow bd - 'echo $(true'
t E allow bd - "cat <<EOF${NL}no terminator here"
deep=''; i=0
while (( i < 300 )); do deep="($deep"; i=$((i + 1)); done
deep="${deep}echo x"; i=0
while (( i < 300 )); do deep="$deep)"; i=$((i + 1)); done
t E allow bd - "$deep"
many='rm -rf node_modules'; i=0
while (( i < 257 )); do many="$many \$(true)"; i=$((i + 1)); done
t E allow bd - "$many"
t E allow bd - 'eval eval eval eval eval eval eval eval echo x'
# 浅く幅の広い入力（件数の上限は置かない）と、多数の短い token・引用符の密な行・短い行の多い heredoc
wide=''; i=0
while (( i < 64 )); do wide="$wide bash -c 'echo ok';"; i=$((i + 1)); done
t E allow bd - "$wide"
t E allow fp - "$wide"
many_rm='printf "%s\n"'; i=0
while (( i < 1360 )); do many_rm="$many_rm rm"; i=$((i + 1)); done
t E allow bd - "$many_rm"
dense='echo'; i=0
while (( i < 2048 )); do dense="$dense ''"; i=$((i + 1)); done
t E allow bd - "$dense"
short_lines="cat <<'EOF'"; i=0
while (( i < 4090 )); do short_lines="$short_lines${NL}git"; i=$((i + 1)); done
t E allow bd - "$short_lines${NL}EOF"
# 置換を密に並べた行（#436）。判定が正しいこと（8 KB 前後）と、置換の数に比例する時間で済むこと
rep() { # rep <単位> <回数>: 単位を回数だけ並べた文字列を REP に入れる（倍々に足す）
  local unit="$1" n="$2"
  REP=''
  while (( n > 0 )); do
    if (( n & 1 )); then REP+="$unit"; fi
    unit+="$unit"; n=$((n >> 1))
  done
}
rep '$()' 2700;     t E allow bd - "rm -rf node_modules $REP"
rep '$()' 2700;     t E deny  bd rm-destructive "rm -rf node_modules $REP; rm -rf /"
rep '`a`' 2700;     t E deny  bd rm-destructive "rm -rf node_modules $REP /"
rep '$(echo a) ' 800; t E deny bd git-reset-hard "echo $REP\$(git reset --hard)"
rep '${a}' 2000;    t E deny  bd rm-destructive "rm -rf x$REP /"
rep '$()' 2700;     t E allow fp - "git push origin x $REP"
rep '`a`' 2700;     t E deny  fp force-push "git push origin x $REP --force"

# lin <群> <単位> <回数> <前置き>: 前置き + 単位を「回数」だけ並べた行と「その4倍」だけ並べた行を
# block-destructive に判定させ、CPU 時間（user + sys）が LIN_MAX 倍未満なら PASS（#436）。
# 置換の数に比例すれば約4倍。変更前は置換ごとに外側の語と segment を写し直していて、16 KB から
# 64 KB で 6〜10 倍に伸びた。小さい行は2回測って短い方を使う（揺れで比が大きく出ないように）。
LIN_MAX=6
lin_run() { # lin_run <コマンド>: CPU 秒を LIN_T に、終了コードを LIN_RC に入れる
  local in TIMEFORMAT='%3U %3S'
  in="$(jq -cn --arg c "$1" '{tool_input:{command:$c}}')"
  LIN_RC=0
  { time { printf '%s' "$in" | timeout 60 env HOOK_FIRING_DIR="$STATE" CLAUDE_PROJECT_DIR=/tmp "$HB" "$BD" >/dev/null 2>&1 || LIN_RC=$?; }; } 2>"$_TMP_DIR/lin_time"
  LIN_T="$(awk '{ printf "%.3f", $1 + $2 }' "$_TMP_DIR/lin_time")"
}
lin() {
  local group="$1" unit="$2" n="$3" head="$4" small big a b why="" gi
  rep "$unit" "$n"; small="$head$REP"
  rep "$unit" "$((n * 4))"; big="$head$REP"
  lin_run "$small"; a="$LIN_T"; [[ "$LIN_RC" == 0 ]] || why="rc=$LIN_RC on the small line"
  lin_run "$small"; if awk -v x="$LIN_T" -v y="$a" 'BEGIN { exit !(x < y) }'; then a="$LIN_T"; fi
  lin_run "$big"; b="$LIN_T"; [[ "$LIN_RC" == 0 ]] || why="${why:+$why; }rc=$LIN_RC on the big line"
  awk -v a="$a" -v b="$b" -v m="$LIN_MAX" 'BEGIN { exit !(b < a * m) }' \
    || why="${why:+$why; }cpu ${a}s -> ${b}s (x${LIN_MAX} or more for x4 the units)"
  gi="$(gidx "$group")"
  if [[ -z "$why" ]]; then
    PASS=$((PASS + 1)); GP[gi]=$((GP[gi] + 1))
    echo "  PASS [$group] bd linear: '$unit' x$n (${#small} bytes) ${a}s -> x$((n * 4)) (${#big} bytes) ${b}s"
  else
    FAIL=$((FAIL + 1)); GF[gi]=$((GF[gi] + 1))
    echo "  FAIL [$group] bd linear: '$unit' x$n -> x$((n * 4))  -- $why"
  fi
}
lin E '$()' 5300 'rm -rf node_modules '

echo "[F] 回帰の捕捉（差分検査で見つかった形と、再承認で範囲に入れた抜け。錨は再承認前の PR 先端で落ちること）"
US=$'\037'
# $( ) やバッククォートで作った引数（判断8: 中の語も外側の引数として調べる）
t F deny bd rm-destructive 'rm -rf $(echo /)'
t F deny bd rm-destructive 'rm -rf "$(echo /)"'
t F deny bd rm-destructive 'rm -rf `echo /`'
t F deny bd rm-destructive 'rm -rf $(ls -d /tmp/*)'
t F deny bd rm-destructive 'rm -rf $(echo ~/)'
t F deny bd rm-destructive 'rm -rf node_modules $(echo /)'
t F deny bd rm-destructive 'rm -rf $(dirname /x)'
t F deny bd rm-destructive 'sudo rm -rf $(echo /)'
t F deny bd rm-destructive 'rm -rf -- $(echo /)'
t F deny bd git-reset-hard 'git reset $(echo --hard)'
t F deny bd git-reset-hard 'git reset "$(echo --hard)"'
t F deny bd git-reset-hard 'git reset `echo --hard`'
t F deny bd git-reset-hard 'git reset HEAD~1 $(echo --hard)'
t F deny bd git-clean-fdx 'git clean $(echo -fdx)'
t F deny bd git-clean-fdx 'git clean `echo -fdx`'
t F deny bd git-clean-fdx 'git clean "$(echo -fdx)"'
t F deny bd dd-device 'dd if=/dev/zero $(echo of=/dev/sda)'
t F deny bd dd-device 'dd $(echo if=/dev/zero of=/dev/sda)'
t F deny bd dd-device 'dd if=/dev/zero `echo of=/dev/sda`'
# ${ … } の中の引用符で走査がずれる
t F deny bd rm-destructive 'rm -rf ${x:-"}"} /'
t F deny bd rm-destructive "rm -rf \${x:-'}'} /"
t F deny bd rm-destructive 'rm -rf ${x:-"{"} /'
t F deny bd rm-destructive 'rm -rf "${x:-{}" /'
t F deny bd git-reset-hard 'git reset ${x:-"}"} --hard'
t F deny bd git-clean-fdx 'git clean ${x:-"}"} -fdx'
t F deny fp force-push 'git push ${x:-"}"} --force'
t F deny fp force-push 'git push origin ${x:-"{"} -f'
t F deny bd chown-recursive-root 'chown -R ${x:-"}"} /'
t F deny bd rm-destructive 'rm -rf x ${y:-"}"}; rm -rf /'
t F deny bd rm-destructive 'rm -rf ${x:-$(echo /)}'
t F deny bd dd-device 'dd if=/dev/zero ${x:-"}"} of=/dev/sda'
# { } ! の直後の # を注釈と誤る
t F deny bd rm-destructive 'rm -rf {#,x} /'
t F deny bd rm-destructive 'rm -rf x}#y /'
t F deny bd rm-destructive 'rm -rf !#x /'
t F deny bd rm-destructive 'rm -rf a{#b /'
t F deny fp force-push 'git push {#,x} --force'
t F deny fp force-push 'git push origin x}#y -f'
t F deny bd git-reset-hard 'git reset {#,x} --hard'
t F deny bd git-clean-fdx 'git clean {#,x} -fdx'
t F deny bd dd-device 'dd if=/dev/zero {#,x} of=/dev/sda'
t F deny bd chown-recursive-root 'chown -R {#,x} /'
# 値を別の語に取る git の大域オプション
t F deny fp force-push 'git --config-env core.pager=HOME push --force'
t F deny fp force-push 'git --attr-source HEAD push --force'
t F deny fp force-push 'git --config-env core.pager=HOME push -f origin main'
t F deny fp force-push 'git --attr-source HEAD push origin main --force'
t F deny fp force-push 'git --shallow-file x push --force'
t F deny fp force-push 'git --shallow-file x push -f origin main'
# git clean の -e の束・--exclude の省略形・--no-dry-run
t F deny bd git-clean-fdx 'git clean -fdxe -n'
t F deny bd git-clean-fdx 'git clean -fdxe-n'
t F deny bd git-clean-fdx 'git clean -fdxenode_modules'
t F deny bd git-clean-fdx 'git clean -xdfe -n'
t F deny bd git-clean-fdx 'git clean -fdx --exc -n'
t F deny bd git-clean-fdx 'git clean -fdx --e -n'
t F deny bd git-clean-fdx 'git clean -fdx -n --no-dry-run'
t F deny bd git-clean-fdx 'git clean -fdxn --no-dry-run'
# 区切りのバイト 0x1F を含む語
t F deny bd git-clean-fdx "git clean -fdx x${US}-n"
t F deny bd git-clean-fdx "git clean x${US}-e -fdx"
# mkfs の対象が変数や置換（判断9）
t F deny bd mkfs 'sudo mkfs.ext4 "$DEV"'
t F deny bd mkfs 'sudo mkfs.ext4 $(echo /dev/sda)'
# 範囲内の抜け（変更前も見落としていた形）
t F deny fp force-push 'git push -fu origin x'
t F deny bd rm-destructive "(( x = 1 << 2 ))${NL}rm -rf /"
t F deny bd rm-destructive "echo \$[ 1 << 2 ]${NL}rm -rf /"
t F deny fp force-push "(( x = 1 << 2 ))${NL}git push --force"
# R4 の実装SO の指摘から（置換の中の語は外側の語の並びの末尾に足す・置換の入れ子で語が倍々に増えない・
# 二重引用符の中の ${ } の ' は文字）。最初の2行は再承認前の先端でも deny だった（錨に数えない）
t F deny bd git-reset-hard 'git -C "$(git rev-parse --show-toplevel)" reset --hard'
t F deny fp force-push 'git -C "$(git rev-parse --show-toplevel)" push --force'
t F deny bd git-reset-hard "echo \"\${x:-'\$(git reset --hard)'}\""
t F deny bd git-reset-hard 'echo $(echo $(echo $(echo $(echo $(echo $(echo $(echo $(echo $(echo $(echo $(echo $(echo git status)))))))))))); git reset --hard'
nest=''; i=0
while (( i < 40 )); do nest="$nest\$(echo "; i=$((i + 1)); done
nest="${nest}git status"; i=0
while (( i < 40 )); do nest="$nest)"; i=$((i + 1)); done
t F deny bd nesting-limit "$nest"
# 判断8（案A）の帰結として意図して deny にする形（owner に見せる）
t F deny bd rm-destructive 'rm -rf "$(mktemp -d /tmp/build.XXXXXX)"'
# 極端に長い1行（判断10）: 既知の名前を含み、長さが 65,536 を超える行は読み取らずに too-long で止める。
# 既知の名前を含まない行は長くても走査しないので通る
pad="$(head -c 70000 /dev/zero | tr '\0' 'x')"
t F deny bd too-long "rm -rf node_modules # $pad"
guide "too-long の文が、ファイル編集のツールを案内する（bd）" '> 65536). If it writes a file, use your file-editing tool instead of a shell heredoc'
t F deny fp too-long "git push origin x # $pad"
guide "too-long の文が、ファイル編集のツールを案内する（fp）" '> 65536). If it writes a file, use your file-editing tool instead of a shell heredoc'
# 普通の文書でも、語の中の "sh"（should）や "rm"（form）に当たると、長ければ止まる（既知の過検知・#437）
t F deny bd too-long "cat > notes.md <<'EOF'${NL}You should fill in the form.${NL}${pad}${NL}EOF"
t E allow bd - "echo $pad"
t E allow bd - "git status # $(head -c 60000 /dev/zero | tr '\0' 'x')"
# 1つの単純コマンドに git や shell の名前が並ぶ形（#436）。名前ごとに後ろの引数を読み直すので、数に
# 上限（256）を置く。数えるのは1つの単純コマンドの中だけで、; などで区切った行は区切るたびに数え直す
rep 'git x ' 256;      t E allow bd - "$REP"
rep 'git x ' 257;      t F deny  bd too-many-names "$REP"
rep 'git x ' 257;      t F deny  fp too-many-names "$REP"
rep 'sh -o ' 257;      t F deny  bd too-many-names "$REP"
rep 'git status; ' 300; t E allow bd - "$REP"
# 引数を長さの2乗回読まないこと（#436）。どれも変更前は時間切れになる
rep 'rm -- ' 8000;     t F allow bd - "$REP"
rep 'rm -- ' 8000;     t F deny  bd rm-destructive "${REP}rm -rf /"
rep 'rm -r -- ' 6000;  t F allow bd - "${REP}/"
rep '/' 64000;         t F allow bd - "rm -rf a$REP"
rep './' 32000;        t F allow bd - "rm -rf ${REP}a"
rep 'f' 64000;         t F allow bd - "git clean -$REP"
# rm の対象の読み方（64 文字ずつ落とすところ）と、-- をまたぐ rm の組み合わせは変えない
rep '/' 200;           t A deny  bd rm-destructive "rm -rf $REP"
rep '/' 64;            t A deny  bd rm-destructive "rm -rf .$REP"
rep './' 100;          t A deny  bd rm-destructive "rm -rf $REP."
rep './' 100;          t A allow bd - "rm -rf ${REP}/node_modules///"
t A deny bd rm-destructive 'env -u rm -- rm -r -f -- /'
t A deny bd rm-destructive 'rm -- rm -- rm -rf /'
t A deny bd rm-destructive 'rm / rm -rf node_modules'
t A allow bd - 'rm -r -- rm -f -- /'
t A allow bd - 'rm / -- rm -rf node_modules'
t A deny bd mkfs 'x mkfs.a mkfs.b /dev/sda'

echo "=== RESULT: pass=${PASS} fail=${FAIL} ==="
i=0
while (( i < 6 )); do
  echo "  group ${GN[i]}: pass=${GP[i]} fail=${GF[i]}"
  i=$((i + 1))
done
[[ "$FAIL" -eq 0 ]]
