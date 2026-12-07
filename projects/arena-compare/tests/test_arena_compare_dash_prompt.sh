#!/usr/bin/env bash
# test_arena_compare_dash_prompt.sh — `-` で始まるプロンプトを agent のオプションとして渡さないことの契約（#713）
#
# **なぜ要るか。** arena-compare はプロンプトを agent（Cursor CLI）に渡す。引数で渡すと、プロンプトが
# `-` で始まるとき agent はそれをオプションとして読み、起動の時点で止まりうる。`--` を挟んでも
# 足りないことがあった。agent 2026.12.02 は `--` のあとでも `-w` で始まる引数を `--worktree` として
# 拾った（#713 の作業で、so-compare の cursor のレーンで実物を走らせて見た。2026.12.04 では拾わなかった）。
# そこでプロンプトは標準入力で渡す。
#
# arena-compare 自身は位置引数の `-` を知らないオプションとして断るので、`-` で始まるプロンプトが
# agent に届く入口は `-f` のファイルである。
#
# 固定する契約:
#   - プロンプトを agent の引数のどこにも置かない。
#   - プロンプトは agent の標準入力に、全文で来る。
#   - 保存した prompt.txt は、agent に渡した内容と同じである。
#
# 実物の agent は呼ばない。PATH の stub に差し替えて、渡された引数を1つずつ（NUL 区切りで）記録し、
# 標準入力も記録して照合する。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ARENA="$SCRIPT_DIR/../arena-compare.sh"
[[ -x "$ARENA" ]] || { echo "FAIL: arena-compare.sh not found: $ARENA"; exit 1; }

_TMP="$(mktemp -d)" || { echo "FATAL: mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$_TMP"' EXIT

PASS=0; FAIL=0
ck() { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }

STUB="$_TMP/stub"; REC="$_TMP/rec"
mkdir -p "$STUB" "$REC"

# agent の stub。`create-chat` にはチャット ID を返すだけで記録しない。
# それ以外の起動では、引数を NUL 区切りで、標準入力をそのまま記録し、回答らしきものを返す。
cat > "$STUB/agent" <<STUBEOF
#!/usr/bin/env bash
if [[ "\${1:-}" == create-chat ]]; then echo '00000000-0000-0000-0000-000000000001'; exit 0; fi
printf '%s\0' "\$@" > "$REC/agent.argv"
cat > "$REC/agent.stdin"
echo ok
exit 0
STUBEOF
chmod +x "$STUB/agent"
export PATH="$STUB:$PATH"

DASH_PROMPT='-w で始まるプロンプト（#713 のテスト）'

echo "[1] -f のファイルから渡した、- で始まるプロンプト"
printf '%s\n' "$DASH_PROMPT" > "$_TMP/prompt.txt"
# arena-compare の標準入力は /dev/null にする（stub が標準入力を読むので、端末を受け継ぐと待ちになる）。
bash "$ARENA" -f "$_TMP/prompt.txt" -o "$_TMP/out" -w "$_TMP" </dev/null >"$_TMP/out.log" 2>&1; RC=$?
ck "arena-compare が exit 0 で終わる" "0" "$RC"

if [[ ! -s "$REC/agent.argv" ]]; then
  echo "  FAIL: agent の stub が起動されていない（記録が無い: $REC/agent.argv）"; FAIL=$((FAIL+1))
else
  ARGV=()
  while IFS= read -r -d '' a; do ARGV+=("$a"); done < "$REC/agent.argv"
  in_argv=0
  for a in "${ARGV[@]}"; do [[ "${a%%$'\n'*}" == "$DASH_PROMPT" ]] && in_argv=$((in_argv+1)); done
  ck "プロンプトを引数に置かない" "0" "$in_argv"
  ck "標準入力の1行目がプロンプト" "$DASH_PROMPT" "$(head -n 1 "$REC/agent.stdin" 2>/dev/null)"
  # -f のファイルは「プロンプト＋改行1つ」なので、標準入力はそれと全文で同じになる。
  if cmp -s "$REC/agent.stdin" "$_TMP/prompt.txt"; then
    echo "  PASS: 標準入力の内容が -f のファイルと全文で同じ"; PASS=$((PASS+1))
  else
    echo "  FAIL: 標準入力の内容が -f のファイルと違う"; FAIL=$((FAIL+1))
  fi
  if cmp -s "$_TMP/out/prompt.txt" "$_TMP/prompt.txt"; then
    echo "  PASS: 保存した prompt.txt が -f のファイルと全文で同じ"; PASS=$((PASS+1))
  else
    echo "  FAIL: 保存した prompt.txt が -f のファイルと違う"; FAIL=$((FAIL+1))
  fi
fi

echo
echo "=== RESULT: pass=$PASS fail=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
