#!/usr/bin/env bash
# test_so_compare_model_id.sh — claude のレーンが返すモデル ID を、ID の形が変わっても meta に残せることを
# 固定する（#298）。
#
# 場面: 1M の文脈の ID は `claude-opus-5[1m]` のように角括弧を持つ。直す前は、使ってよい文字を数え上げて
# いたので、この形が `unavailable:schema-unexpected` になり、どのモデルが答えたかが記録に残らなかった。
#
# 実物の CLI は呼ばない。claude を PATH の stub に差し替え、STUB_MODEL_USAGE の JSON を .modelUsage として返す。
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SO="${SCRIPT_DIR}/../../scripts/so-compare.sh"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
mkdir -p "$TMP_ROOT/bin"

cat > "$TMP_ROOT/bin/claude" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == --version ]]; then echo '2.1.999 (Claude Code stub)'; exit 0; fi
printf '{"type":"result","result":"stub answer","modelUsage":%s}\n' "$STUB_MODEL_USAGE"
STUB
chmod +x "$TMP_ROOT/bin/claude"
export PATH="$TMP_ROOT/bin:$PATH"

PASS=0; FAIL=0
ck() {
  if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS + 1));
  else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL + 1)); fi
}

# check_models <説明> <modelUsage の JSON> <model_resolved の期待値> <models_all の期待値>
N=0
check_models() {
  local label="$1" usage="$2" want_primary="$3" want_all="$4" out meta
  N=$((N + 1)); out="$TMP_ROOT/out$N"
  STUB_MODEL_USAGE="$usage" bash "$SO" --claude-only -o "$out" 'fixture' > "$TMP_ROOT/run.log" 2>&1 </dev/null || true
  meta="$out/claude-meta.txt"
  ck "$label: model_resolved" "$want_primary" "$(sed -n 's/^model_resolved=//p' "$meta")"
  ck "$label: models_all"     "$want_all"     "$(sed -n 's/^models_all=//p' "$meta")"
  ck "$label: 行が割れて偽のキーが入っていない" "0" "$(grep -c '^injected' "$meta" || true)"
}

BAD='unavailable:schema-unexpected'
echo "[1] 実在する形の ID は、そのまま残る"
check_models '角括弧の無い ID' '{"claude-opus-5-5":{"inputTokens":10}}' 'claude-opus-5-5' 'claude-opus-5-5'
check_models '1M の文脈の ID' '{"claude-opus-5[1m]":{"inputTokens":10}}' 'claude-opus-5[1m]' 'claude-opus-5[1m]'
check_models '補助のモデルが並ぶとき' \
  '{"claude-haiku-5-5":{"inputTokens":1},"claude-opus-5-6[1m]":{"inputTokens":10}}' \
  'claude-opus-5-6[1m]' 'claude-haiku-5-5,claude-opus-5-6[1m]'
check_models 'スラッシュとアットマークを含む ID' \
  '{"vendor/claude-opus-5-6@20261221":{"inputTokens":10}}' \
  'vendor/claude-opus-5-6@20261221' 'vendor/claude-opus-5-6@20261221'

echo "[2] meta の行を壊す ID は残さない"
check_models '改行を含む ID' '{"claude\ninjected=1":{"inputTokens":10}}' "$BAD" "$BAD"
check_models 'タブを含む ID' '{"claude\tinjected":{"inputTokens":10}}' "$BAD" "$BAD"
check_models '空白を含む ID' '{"claude opus":{"inputTokens":10}}' "$BAD" "$BAD"
check_models '= を含む ID' '{"claude=opus":{"inputTokens":10}}' "$BAD" "$BAD"
check_models '代替値と同じ接頭辞で始まり、改行を含む ID' \
  '{"unavailable:abc\ninjected=1":{"inputTokens":10}}' "$BAD" "$BAD"
check_models '主モデルは妥当で、補助の ID だけが同じ接頭辞と改行を持つとき' \
  '{"unavailable:abc\ninjected=1":{"inputTokens":1},"vendor/claude-opus-5-6":{"inputTokens":10}}' \
  'vendor/claude-opus-5-6' "$BAD"

echo "=== RESULT: PASS=$PASS FAIL=$FAIL ==="
[[ "$FAIL" -eq 0 ]]
