#!/usr/bin/env bash
# test_so_compare_stale_meta.sh — 出力先（-o）を使い回しても、今回選んでいないレーンの古い meta で
# リトライを走らせないことを固定する（#732）。
#
# 場面: 前の回で claude のレーンが timeout_empty になった出力先を、--codex-only で使い回す。
# 直す前の so-compare は、リトライの判定を codex・claude・cursor の3本すべてについて meta から
# 読んでいたので、今回選んでいない claude のリトライが走り、claude の CLI を起動していた。
#
# 実物の CLI は呼ばない。codex と claude を PATH の stub に差し替え、claude の stub は起動された
# ことだけを記録する。
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SO="${SCRIPT_DIR}/../../scripts/so-compare.sh"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
mkdir -p "$TMP_ROOT/bin"
export CODEX_HOME="$TMP_ROOT/codex-home"
export STUB_REC="$TMP_ROOT/rec"
mkdir -p "$STUB_REC"

cat > "$TMP_ROOT/bin/codex" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == --version ]]; then echo 'codex-cli 0.163.0-stub'; exit 0; fi
mkdir -p "$CODEX_HOME/sessions"
printf '{"type":"session_meta","payload":{"id":"00000000-0000-0000-0000-000000000001"}}\n' \
  > "$CODEX_HOME/sessions/rollout-test-00000000-0000-0000-0000-000000000001.jsonl"
last=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-last-message) last="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ -n "$last" ]] && printf 'VERDICT: survived\nREASON: fixture\n' > "$last"
printf '%s\n' '{"type":"thread.started","thread_id":"00000000-0000-0000-0000-000000000001"}' '{"type":"turn.completed","usage":{}}'
exit 0
STUB
cat > "$TMP_ROOT/bin/claude" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == --version ]]; then echo '2.1.999 (Claude Code stub)'; exit 0; fi
printf 'x' >> "$STUB_REC/claude.count"
echo 'stub answer'
exit 0
STUB
chmod +x "$TMP_ROOT/bin/codex" "$TMP_ROOT/bin/claude"
export PATH="$TMP_ROOT/bin:$PATH"

PASS=0; FAIL=0
ck() {
  if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS + 1));
  else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL + 1)); fi
}

OUT="$TMP_ROOT/out"
mkdir -p "$OUT"
# 前の回の claude のレーンが timeout_empty で終わった形の meta を置く。
cat > "$OUT/claude-meta.txt" <<'META'
tool=claude
exit_code=124
elapsed_seconds=240
stdout_lines=0
stdout_bytes=0
timeout_status=timeout_empty
META
cp "$OUT/claude-meta.txt" "$TMP_ROOT/claude-meta.before"

echo "[1] 前の回の claude の meta が timeout_empty の出力先を、--codex-only で使い回す"
rc=0
bash "$SO" --codex-only -o "$OUT" 'fixture review' > "$TMP_ROOT/run.log" 2>&1 </dev/null || rc=$?
ck "exit 0 で終わる" "0" "$rc"
ck "codex のレーンは走る" "success" "$(sed -n 's/^timeout_status=//p' "$OUT/codex-meta.txt")"
ck "選んでいない claude のリトライを告げない" "0" "$(grep -c '\[claude\] タイムアウト（出力なし）→ リトライ' "$TMP_ROOT/run.log" || true)"
ck "claude の CLI を起動しない" "0" "$( [[ -f "$STUB_REC/claude.count" ]] && wc -c < "$STUB_REC/claude.count" | tr -d ' ' || echo 0)"
ck "claude の古い meta を書き換えない" "same" "$(cmp -s "$OUT/claude-meta.txt" "$TMP_ROOT/claude-meta.before" && echo same || echo changed)"
ck "claude の退避（attempt1）を作らない" "no" "$( [[ -e "$OUT/claude-meta.txt.attempt1" ]] && echo yes || echo no)"
ck "集計は codex の1者だけ" "1" "$(grep -c '期待: 1者' "$TMP_ROOT/run.log" || true)"

echo "=== stale_meta: PASS=$PASS FAIL=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
