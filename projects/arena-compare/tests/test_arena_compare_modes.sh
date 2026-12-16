#!/usr/bin/env bash
# test_arena_compare_modes.sh — 続きのチャット（--resume-from）と --mode agent の新しいチャットで、
# agent に渡す引数と標準入力を固定する（#731）。
#
# **なぜ要るか。** bash 3.2（macOS の /bin/bash）は、set -u の下で空の配列を "${a[@]}" と展開すると
# unbound variable で止まる。arena-compare は、--mode agent の新しいチャットと続きのチャットで、
# モードの引数の配列が空になる。#713 のテストはこの場面を通らないので、3.2 で止まることを見逃した。
#
# 固定する契約:
#   - --mode agent の新しいチャット: exit 0。--mode を付けない。プロンプトは標準入力で全文。
#   - 続きのチャット: exit 0。前の回のチャット ID で --resume= を付け、--mode を付けない。
#     プロンプトは標準入力で全文。新しいチャットを作らない。
#   - 既定（ask）の新しいチャット: --mode ask を付ける（空でない配列の場面の見張り）。
#
# 実行系: arena-compare を起動する bash は ARENA_BASH（既定はこのテストを動かしている bash）。
#   bash projects/arena-compare/tests/test_arena_compare_modes.sh
#   ARENA_BASH=/bin/bash bash projects/arena-compare/tests/test_arena_compare_modes.sh   # macOS の 3.2
#
# 実物の agent は呼ばない。PATH の stub に差し替えて、引数を NUL 区切りで、標準入力をそのまま記録する。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ARENA="$SCRIPT_DIR/../arena-compare.sh"
AB="${ARENA_BASH:-$BASH}"
[[ -f "$ARENA" ]] || { echo "FAIL: arena-compare.sh not found: $ARENA"; exit 1; }

_TMP="$(mktemp -d)" || { echo "FATAL: mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$_TMP"' EXIT

# shellcheck disable=SC2016  # $BASH_VERSION は起動した bash の側で展開させる
echo "bash: $AB ($("$AB" -c 'echo "$BASH_VERSION"'))"

PASS=0; FAIL=0
ck() { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }

STUB="$_TMP/stub"; REC="$_TMP/rec"
mkdir -p "$STUB" "$REC"

# agent の stub。`create-chat` は呼ばれた回数を数えてチャット ID を返す。
# それ以外の起動では、引数を NUL 区切りで、標準入力をそのまま記録する。
cat > "$STUB/agent" <<STUBEOF
#!/usr/bin/env bash
if [[ "\${1:-}" == create-chat ]]; then
  printf 'x' >> "$REC/create-chat.count"
  echo '00000000-0000-0000-0000-000000000001'; exit 0
fi
printf '%s\0' "\$@" > "$REC/agent.argv"
cat > "$REC/agent.stdin"
echo ok
exit 0
STUBEOF
chmod +x "$STUB/agent"
export PATH="$STUB:$PATH"

# 記録を消してから arena-compare を走らせ、rc を返す。
run_arena() {
  rm -f "$REC/agent.argv" "$REC/agent.stdin" "$REC/create-chat.count"
  "$AB" "$ARENA" "$@" </dev/null >"$_TMP/out.log" 2>&1
}
# 記録した引数の中で、$1 と一致するものの数
argv_count() {
  local want="$1" a n=0
  [[ -f "$REC/agent.argv" ]] || { echo 0; return; }
  while IFS= read -r -d '' a; do [[ "$a" == "$want" ]] && n=$((n+1)); done < "$REC/agent.argv"
  echo "$n"
}
create_chat_count() { [[ -f "$REC/create-chat.count" ]] && wc -c < "$REC/create-chat.count" | tr -d ' ' || echo 0; }

PROMPT='続きのチャットとモードのテスト（#731）'
CHAT_ID='00000000-0000-0000-0000-000000000001'

echo "[1] --mode agent の新しいチャット"
run_arena --mode agent -o "$_TMP/out-agent" -w "$_TMP" "$PROMPT"; RC=$?
ck "exit 0 で終わる" "0" "$RC"
grep -q 'unbound variable' "$_TMP/out.log" && { echo "  FAIL: unbound variable が出た"; FAIL=$((FAIL+1)); }
ck "--mode を付けない" "0" "$(argv_count --mode)"
ck "新しいチャットを1つ作る" "1" "$(create_chat_count)"
ck "標準入力がプロンプト" "$PROMPT" "$(cat "$REC/agent.stdin" 2>/dev/null)"

echo "[2] 既定（ask）の新しいチャット"
run_arena -o "$_TMP/out-ask" -w "$_TMP" "$PROMPT"; RC=$?
ck "exit 0 で終わる" "0" "$RC"
ck "--mode を1つ付ける" "1" "$(argv_count --mode)"
ck "モードは ask" "1" "$(argv_count ask)"

echo "[3] 続きのチャット（[2] の出力から再開する）"
ck "前の回のチャット ID が残っている" "$CHAT_ID" "$(cat "$_TMP/out-ask/composer-2.5-chat-id.txt" 2>/dev/null)"
run_arena --resume-from "$_TMP/out-ask" -o "$_TMP/out-resume" -w "$_TMP" "$PROMPT 続き"; RC=$?
ck "exit 0 で終わる" "0" "$RC"
grep -q 'unbound variable' "$_TMP/out.log" && { echo "  FAIL: unbound variable が出た"; FAIL=$((FAIL+1)); }
ck "--resume= に前の回のチャット ID を付ける" "1" "$(argv_count "--resume=$CHAT_ID")"
ck "--mode を付けない" "0" "$(argv_count --mode)"
ck "新しいチャットを作らない" "0" "$(create_chat_count)"
ck "標準入力がプロンプト" "$PROMPT 続き" "$(cat "$REC/agent.stdin" 2>/dev/null)"

echo
echo "=== RESULT: pass=$PASS fail=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
