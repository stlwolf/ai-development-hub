#!/usr/bin/env bash
# test_so_compare_dash_prompt.sh — `-` で始まる依頼文が、どのレーンでも CLI のオプションとして読まれないことの契約（#713）
#
# **なぜ要るか。** so-compare は依頼文を各レーンの CLI に渡す。引数の最後に `--` を挟まずに置くと、
# 依頼文が `-` で始まるとき CLI はそれをオプションとして読み、起動の時点で止まる。実際に codex の
# レーンが依頼文の先頭の `-w` を読んで `error: unexpected argument '-w' found` で0秒で止まり、
# so-compare は exit 2（全レーンの失敗）を返した（#686 の作業の episode）。
#
# so-compare 自身は位置引数の `-` を知らないオプションとして断るので、`-` で始まる依頼文が
# レーンに届く入口は `-f` のファイルと標準入力（`-`）の2つである。両方を通す。
#
# 固定する契約:
#   - **codex** は依頼文の直前に `--` を置き、依頼文を引数の最後に置く。`--` は1つだけである。
#   - **claude** と **cursor** は依頼文を引数に置かず、標準入力で渡す。この2つの CLI は `--` の
#     あとでも `-w` で始まる引数を `--worktree` として拾うことがあった（#713 の作業で実物を走らせて
#     見た。拾うかどうかは版や時によって変わった）ので、`--` では足りない。標準入力に来る内容は、
#     so-compare が保存した prompt.txt と同じである。
#
# 実物の AI は呼ばない。PATH の stub に差し替えて、渡された引数を1つずつ（NUL 区切りで）記録し、
# 標準入力も記録して照合する。空白や改行を含む依頼文の区切りを失わないように、`$*` ではなく
# NUL 区切りで残す。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SO="$SCRIPT_DIR/../../scripts/so-compare.sh"
[[ -x "$SO" ]] || { echo "FAIL: so-compare.sh not found: $SO"; exit 1; }

_TMP="$(mktemp -d)" || { echo "FATAL: mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$_TMP"' EXIT
export CODEX_HOME="$_TMP/codex-home"

PASS=0; FAIL=0
ck() { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }

STUB="$_TMP/stub"
mkdir -p "$STUB"

# 各レーンの stub。`--version` には版を返すだけで記録しない（記録を上書きしないため）。
# それ以外の起動では、引数を NUL 区切りで $STUB_ARGS_DIR/<tool>.argv に、標準入力を
# $STUB_ARGS_DIR/<tool>.stdin に残し、回答らしきものを返す。
for tool in codex claude agent; do
  cat > "$STUB/$tool" <<STUBEOF
#!/usr/bin/env bash
if [[ "\${1:-}" == --version ]]; then echo '$tool-stub 0.0.0'; exit 0; fi
printf '%s\0' "\$@" > "\$STUB_ARGS_DIR/$tool.argv"
cat > "\$STUB_ARGS_DIR/$tool.stdin"
case "$tool" in
  codex)
    mkdir -p "\$CODEX_HOME/sessions"
    printf '%s\\n' '{"type":"session_meta","payload":{"id":"00000000-0000-0000-0000-000000000001"}}' > "\$CODEX_HOME/sessions/rollout-test-00000000-0000-0000-0000-000000000001.jsonl"
    while [[ \$# -gt 0 ]]; do
      case "\$1" in
        --output-last-message) printf 'ok\\n' > "\$2"; shift 2 ;;
        *) shift ;;
      esac
    done
    echo '{"type":"thread.started","thread_id":"00000000-0000-0000-0000-000000000001"}'
    echo '{"type":"turn.completed"}'
    ;;
  claude) echo '{"type":"result","result":"ok"}' ;;
  *) echo ok ;;
esac
exit 0
STUBEOF
done
chmod +x "$STUB"/*
export PATH="$STUB:$PATH"

DASH_PROMPT='-w で始まる依頼文（#713 のテスト）'

# 記録した引数を ARGV へ読み込む。記録が無ければ 1 を返す。
load_argv() {
  local file="$1" a
  ARGV=()
  [[ -s "$file" ]] || return 1
  while IFS= read -r -d '' a; do ARGV+=("$a"); done < "$file"
}

# 保存した prompt.txt が、依頼文の頭から読み取り専用の制約の最後の行まで揃っていること。
# レーンへ渡した内容はこのファイルと全文で比べるので、ここで欠けていないことを独立に見る。
check_saved_prompt() {
  local out="$1"
  ck "prompt.txt の1行目が依頼文" "$DASH_PROMPT" "$(head -n 1 "$out/prompt.txt" 2>/dev/null)"
  ck "prompt.txt の最後の行が読み取り専用の制約の最後の行" "1" "$(tail -n 1 "$out/prompt.txt" 2>/dev/null | grep -c '読む操作')"
}

# codex: 依頼文が `--` の直後で、引数の最後にあること。依頼文は prompt.txt と全文で同じであること。
check_dashdash_lane() {
  local label="$1" dir="$2" tool="$3" out="$4"
  if ! load_argv "$dir/$tool.argv"; then
    echo "  FAIL: $label の stub が起動されていない（記録が無い: $dir/$tool.argv）"; FAIL=$((FAIL+1)); return
  fi
  local n=${#ARGV[@]} a dashdash=0
  local last="${ARGV[$((n-1))]}" before_last=""
  (( n >= 2 )) && before_last="${ARGV[$((n-2))]}"
  for a in "${ARGV[@]}"; do [[ "$a" == "--" ]] && dashdash=$((dashdash+1)); done
  ck "$label: 依頼文が引数の最後に在る" "$DASH_PROMPT" "${last%%$'\n'*}"
  if [[ "$last" == "$(cat "$out/prompt.txt" 2>/dev/null)" ]]; then
    echo "  PASS: $label: 引数の依頼文が prompt.txt と全文で同じ"; PASS=$((PASS+1))
  else
    echo "  FAIL: $label: 引数の依頼文が prompt.txt と違う"; FAIL=$((FAIL+1))
  fi
  ck "$label: 依頼文の直前が --" "--" "$before_last"
  ck "$label: -- は1つだけ" "1" "$dashdash"
}

# claude / cursor: 依頼文が引数のどこにも無く、標準入力に prompt.txt と同じ内容が来ること。
check_stdin_lane() {
  local label="$1" dir="$2" tool="$3" out="$4"
  if ! load_argv "$dir/$tool.argv"; then
    echo "  FAIL: $label の stub が起動されていない（記録が無い: $dir/$tool.argv）"; FAIL=$((FAIL+1)); return
  fi
  local a in_argv=0
  for a in "${ARGV[@]}"; do [[ "${a%%$'\n'*}" == "$DASH_PROMPT" ]] && in_argv=$((in_argv+1)); done
  ck "$label: 依頼文を引数に置かない" "0" "$in_argv"
  ck "$label: 標準入力の1行目が依頼文" "$DASH_PROMPT" "$(head -n 1 "$dir/$tool.stdin" 2>/dev/null)"
  if cmp -s "$dir/$tool.stdin" "$out/prompt.txt"; then
    echo "  PASS: $label: 標準入力の内容が prompt.txt と同じ"; PASS=$((PASS+1))
  else
    echo "  FAIL: $label: 標準入力の内容が prompt.txt と違う"; FAIL=$((FAIL+1))
  fi
}

echo "[1] -f のファイルから渡した、- で始まる依頼文"
printf '%s\n' "$DASH_PROMPT" > "$_TMP/prompt.txt"
ARGS1="$_TMP/args-f"; mkdir -p "$ARGS1"
# so-compare の標準入力は /dev/null にする（stub が標準入力を読むので、端末を受け継ぐと待ちになる）。
STUB_ARGS_DIR="$ARGS1" bash "$SO" --with codex,claude,cursor -f "$_TMP/prompt.txt" -o "$_TMP/out-f" \
  </dev/null >"$_TMP/out-f.log" 2>&1; RC1=$?
ck "so-compare が exit 0 で終わる" "0" "$RC1"
check_saved_prompt "$_TMP/out-f"
check_dashdash_lane codex  "$ARGS1" codex  "$_TMP/out-f"
check_stdin_lane    claude "$ARGS1" claude "$_TMP/out-f"
check_stdin_lane    cursor "$ARGS1" agent  "$_TMP/out-f"

echo "[2] 標準入力（-）から渡した、- で始まる依頼文"
ARGS2="$_TMP/args-stdin"; mkdir -p "$ARGS2"
printf '%s\n' "$DASH_PROMPT" | STUB_ARGS_DIR="$ARGS2" bash "$SO" --with codex,claude,cursor -o "$_TMP/out-stdin" - \
  >"$_TMP/out-stdin.log" 2>&1; RC2=$?
ck "so-compare が exit 0 で終わる" "0" "$RC2"
check_saved_prompt "$_TMP/out-stdin"
check_dashdash_lane codex  "$ARGS2" codex  "$_TMP/out-stdin"
check_stdin_lane    claude "$ARGS2" claude "$_TMP/out-stdin"
check_stdin_lane    cursor "$ARGS2" agent  "$_TMP/out-stdin"

echo
echo "=== RESULT: pass=$PASS fail=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
