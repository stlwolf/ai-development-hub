#!/usr/bin/env bash
set -euo pipefail

# test_knowledge_list.sh — scripts/knowledge-list.sh（#273 match（突合）・read-only 列挙 verb）の検証。
#
# gate 2 設計SO（3レーン・2026-07-24）で確定した契約（plan §9）を fixture で固定する:
#   - 既定は git HEAD tree snapshot 列挙（index/working-tree でなく commit tree）・蒸留木横断。
#   - path は items/ 直下 ULID .md のみ（非再帰・厳密 regex）。nested は列挙しない。
#   - malformed / 非 ULID は stdout に flagged row で surface（stderr のみに落とさない）+ skipped 計上。
#   - 既定 exit 0・--strict で skipped>0 は exit 1・環境エラー（git 非在/HEAD 不成立/usage）は exit 2。
#   - --include-uncommitted は disk（未 commit 含む）を find・.oe/tmp/node_modules を prune。
#   - explicit positional は git 不要（可搬）。
#   - discovery 整合: 列挙が surface する items/ .md 集合 == その木で validate-knowledge が対象にする集合。
# validator は test_validate_knowledge.sh と同じく subprocess で ${BASH} 起動し bash 3.2/5.x を実効化する。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LISTER="$PROJECT_DIR/scripts/knowledge-list.sh"
VALIDATOR="$PROJECT_DIR/scripts/validate-knowledge.sh"

command -v jq  >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
command -v yq  >/dev/null 2>&1 || { echo "SKIP: yq required"; exit 0; }
command -v git >/dev/null 2>&1 || { echo "SKIP: git required"; exit 0; }

_TMP_DIR="$(mktemp -d)" || { echo "FATAL: mktemp -d failed" >&2; exit 1; }
[[ -n "$_TMP_DIR" && -d "$_TMP_DIR" ]] || { echo "FATAL: mktemp -d returned an invalid path: '${_TMP_DIR}'" >&2; exit 1; }
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
ERRFILE="$_TMP_DIR/.stderr"

ULID1="01J0ABCDEFGHJKMNPQRSTVWXYZ"
ULID2="01J0ABCDEFGHJKMNPQRSTVWXY0"
ULID3="01J0ABCDEFGHJKMNPQRSTVWX11"

PASS=0; FAIL=0
ck()  { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if grep -qF -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3] in: $2)"; FAIL=$((FAIL+1)); fi; }
ncc() { if grep -qF -- "$3" <<< "$2"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }

OUT=""; ERR=""; RC=0
# run <root> [args...] — OE_KNOWLEDGE_REPO_ROOT=<root> で回し stdout/stderr/exit を分離捕捉。
run() {
  local root="$1"; shift
  RC=0
  OUT="$(env OE_KNOWLEDGE_REPO_ROOT="$root" "$BASH" "$LISTER" "$@" 2>"$ERRFILE")" || RC=$?
  ERR="$(cat "$ERRFILE")"
}

# --- fixture helpers ---
git_init() { git -C "$1" init -q; git -C "$1" config user.email t@example.com; git -C "$1" config user.name test; }
git_commit() { git -C "$1" add -A; git -C "$1" commit -qm "${2:-c}"; }

write_item() {
  # write_item <path> <ulid> <status> <landing> <bodyfirst> [observations-yaml]
  # 第6引数は "observations:" の行を含む YAML 断片（既定は空配列）。#274 の集計テスト用に足した
  # 任意引数で、既存の呼び出し（5 引数）は挙動が変わらない。
  mkdir -p "$(dirname "$1")"
  cat > "$1" <<EOF
---
id: "$2"
type: knowledge
status: $3
date: 2026-07-24
trigger: "trigger for $2"
prediction: "prediction for $2"
source:
  ref: "https://github.com/org/repo/issues/272"
landing: $4
${6:-observations: []}
exclusions:
  - "自明な知見には使わない"
---

$5
EOF
}

# ============================================================================
echo "[1] 蒸留木横断（2木・committed）→ exit0・両方列挙"
R="$_TMP_DIR/r1"; mkdir -p "$R"; git_init "$R"
write_item "$R/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "本文先頭 prose one."
write_item "$R/projects/eng/docs/knowledge/items/$ULID2.md" "$ULID2" active guard-candidate "本文先頭 prose two."
git_commit "$R"
run "$R"
ck  "exit 0" "0" "$RC"
ckc "ULID1 列挙"    "$OUT" "$ULID1"
ckc "ULID2 列挙"    "$OUT" "$ULID2"
ckc "item_ref 1木"  "$OUT" "docs/knowledge/items/$ULID1.md"
ckc "item_ref 2木"  "$OUT" "projects/eng/docs/knowledge/items/$ULID2.md"
ckc "summary 行"    "$OUT" "listed: 2 / skipped: 0 / source: git-head"

echo "[2] --json: オブジェクト形（schema_version/source/listed/skipped/items）"
run "$R" --json
ck  "exit 0" "0" "$RC"
ck  "schema_version" "1" "$(jq -r '.schema_version' <<<"$OUT")"
ck  "source"         "git-head" "$(jq -r '.source' <<<"$OUT")"
ck  "listed"         "2" "$(jq -r '.listed' <<<"$OUT")"
ck  "skipped"        "0" "$(jq -r '.skipped' <<<"$OUT")"
ck  "item exclusions 出力" "自明な知見には使わない" "$(jq -r '.items[0].exclusions[0]' <<<"$OUT")"
ck  "item source_ref 出力" "https://github.com/org/repo/issues/272" "$(jq -r '.items[0].source_ref' <<<"$OUT")"
ckc "excerpt フィールド" "$OUT" "本文先頭 prose"
ck  "head == 実 HEAD SHA（pinning）" "$(git -C "$R" rev-parse HEAD)" "$(jq -r '.head' <<<"$OUT")"

echo "[3] excerpt: 見出し行を skip して先頭 prose を採る"
R3="$_TMP_DIR/r3"; mkdir -p "$R3"; git_init "$R3"
write_item "$R3/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "## 教訓
grep 単体では配列を捕捉できない。"
git_commit "$R3"
run "$R3" --json
ck  "excerpt は見出しでなく prose" "grep 単体では配列を捕捉できない。" "$(jq -r '.items[0].excerpt' <<<"$OUT")"

echo "[4] 空 store（commit あり item 無し）→ 空リスト+exit0"
R4="$_TMP_DIR/r4"; mkdir -p "$R4"; git_init "$R4"; git -C "$R4" commit -q --allow-empty -m e
run "$R4"
ck  "exit 0" "0" "$RC"
ckc "listed 0" "$OUT" "listed: 0 / skipped: 0"

echo "[5] HEAD 不成立（commit 無し）→ exit2"
R5="$_TMP_DIR/r5"; mkdir -p "$R5"; git_init "$R5"
run "$R5"
ck  "exit 2" "2" "$RC"
ckc "HEAD メッセージ" "$ERR" "HEAD is not resolvable"

echo "[6] git 非在（非 git dir を root 指定）→ exit2"
R6="$_TMP_DIR/r6"; mkdir -p "$R6/docs/knowledge/items"
run "$R6"
ck  "exit 2" "2" "$RC"

echo "[7] malformed frontmatter（committed）→ stdout に flagged row・skipped 計上・既定 exit0"
R7="$_TMP_DIR/r7"; mkdir -p "$R7"; git_init "$R7"
write_item "$R7/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "valid one."
cat > "$R7/docs/knowledge/items/$ULID2.md" <<EOF
---
id: "$ULID2"
type: [unclosed
---
本文
EOF
git_commit "$R7"
run "$R7"
ck  "exit 0（非 strict）" "0" "$RC"
ckc "MALFORMED は stdout" "$OUT" "MALFORMED"
ckc "MALFORMED の id 復元" "$OUT" "$ULID2"
ckc "skipped 1" "$OUT" "listed: 1 / skipped: 1"
ncc "MALFORMED は stderr のみではない" "$ERR" "MALFORMED"

echo "[8] --strict かつ skipped>0 → exit1"
run "$R7" --strict
ck  "exit 1" "1" "$RC"

echo "[9] --strict かつ clean store → exit0"
run "$R" --strict
ck  "exit 0" "0" "$RC"

echo "[10] 非 ULID 名の .md（items/ 直下・committed）→ flagged（non-ULID）+ skipped"
R10="$_TMP_DIR/r10"; mkdir -p "$R10"; git_init "$R10"
write_item "$R10/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "ok."
mkdir -p "$R10/docs/knowledge/items"
printf -- '---\nid: x\n---\nnote\n' > "$R10/docs/knowledge/items/README.md"
git_commit "$R10"
run "$R10"
ck  "exit 0" "0" "$RC"
ckc "non-ULID flagged" "$OUT" "non-ULID filename"
ckc "skipped 1" "$OUT" "listed: 1 / skipped: 1"

echo "[11] items/ の下位ディレクトリ（nested）は列挙しない（非再帰）"
R11="$_TMP_DIR/r11"; mkdir -p "$R11"; git_init "$R11"
write_item "$R11/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "direct."
write_item "$R11/docs/knowledge/items/sub/$ULID2.md" "$ULID2" active nl "nested."
git_commit "$R11"
run "$R11" --json
ck  "listed 1（nested 除外）" "1" "$(jq -r '.listed' <<<"$OUT")"
ncc "nested は列挙されない" "$OUT" "$ULID2"

echo "[12] HEAD snapshot 意味論: working-tree の dirty 変更でなく commit 内容を出す"
R12="$_TMP_DIR/r12"; mkdir -p "$R12"; git_init "$R12"
write_item "$R12/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "committed body."
git_commit "$R12"
# commit 後に trigger を dirty に書き換え（未 commit）
sed 's/^trigger: .*/trigger: "DIRTY-UNCOMMITTED"/' "$R12/docs/knowledge/items/$ULID1.md" > "$R12/.t" && mv "$R12/.t" "$R12/docs/knowledge/items/$ULID1.md"
run "$R12" --json
ck  "commit の trigger を出す" "trigger for $ULID1" "$(jq -r '.items[0].trigger' <<<"$OUT")"
ncc "dirty は出さない" "$OUT" "DIRTY-UNCOMMITTED"

echo "[13] --include-uncommitted: 未 commit item を disk 列挙・source=worktree"
R13="$_TMP_DIR/r13"; mkdir -p "$R13"; git_init "$R13"; git -C "$R13" commit -q --allow-empty -m e
write_item "$R13/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "uncommitted."
run "$R13"
ck  "既定 git-head では未 commit を出さない（listed 0）" "0" "$(env OE_KNOWLEDGE_REPO_ROOT="$R13" "$BASH" "$LISTER" --json | jq -r '.listed')"
run "$R13" --include-uncommitted
ck  "include-uncommitted で列挙" "1" "$(env OE_KNOWLEDGE_REPO_ROOT="$R13" "$BASH" "$LISTER" --include-uncommitted --json | jq -r '.listed')"
ckc "source=worktree" "$OUT" "source: worktree"

echo "[14] --include-uncommitted: .oe/ tmp/ は prune"
R14="$_TMP_DIR/r14"; mkdir -p "$R14"; git_init "$R14"; git -C "$R14" commit -q --allow-empty -m e
write_item "$R14/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "real."
write_item "$R14/.oe/knowledge/items/$ULID2.md" "$ULID2" active nl "volatile oe."
write_item "$R14/tmp/knowledge/items/$ULID3.md" "$ULID3" active nl "volatile tmp."
run "$R14" --include-uncommitted --json
ck  "listed 1（.oe/tmp prune）" "1" "$(jq -r '.listed' <<<"$OUT")"
ncc "oe item 除外" "$OUT" "$ULID2"
ncc "tmp item 除外" "$OUT" "$ULID3"

echo "[15] explicit positional（git 不要・可搬）: items dir を指定"
R15="$_TMP_DIR/r15"; mkdir -p "$R15/docs/knowledge/items"   # git init しない
write_item "$R15/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "explicit."
OUT="$("$BASH" "$LISTER" "$R15/docs/knowledge/items" 2>"$ERRFILE")"; RC=$?
ck  "exit 0（git 無し）" "0" "$RC"
ckc "explicit で列挙" "$OUT" "$ULID1"
ckc "source=explicit-paths" "$OUT" "source: explicit-paths"

echo "[16] explicit positional: 単一 item file"
OUT="$("$BASH" "$LISTER" "$R15/docs/knowledge/items/$ULID1.md" 2>/dev/null)"; RC=$?
ck  "exit 0" "0" "$RC"
ckc "単一 file 列挙" "$OUT" "$ULID1"

echo "[17] 不正フラグ → exit2 usage"
run "$R" --bogus
ck  "exit 2" "2" "$RC"
ckc "usage" "$ERR" "Usage:"

echo "[18] discovery 整合: 列挙が surface する items/ .md 集合 == validate-knowledge 対象集合"
# clean item + malformed + 非 ULID を混在させ、全 items/ .md が listed か malformed で必ず現れることを assert。
R18="$_TMP_DIR/r18"; mkdir -p "$R18"; git_init "$R18"
write_item "$R18/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "clean."
printf -- '---\nid: "%s"\ntype: [bad\n---\nx\n' "$ULID2" > "$R18/docs/knowledge/items/$ULID2.md"
printf -- '---\nid: y\n---\nz\n' > "$R18/docs/knowledge/items/note.md"
git_commit "$R18"
run "$R18" --json
# knowledge-list が surface した items/ 直下 basename 集合（listed + malformed）
KL_SET="$(jq -r '[.items[].item_ref, .malformed[].item_ref] | map(sub(".*/";"")) | sort | .[]' <<<"$OUT")"
# validate-knowledge が directory mode で実際に検査する file 集合を --verbose の "checking" ログから観測する
# （別実装の git ls-tree|grep で再実装せず、validator の実挙動を oracle にする・実装SO 指摘）。
# validator は malformed 混在で exit 1 になる（--verbose ログだけ使いたい）。pipefail+set -e で
# 落ちないよう exit code を中和する（観測目的の実行）。
VK_SET="$( { env OE_KNOWLEDGE_REPO_ROOT="$R18" "$BASH" "$VALIDATOR" "$R18/docs/knowledge/items" --verbose 2>&1 || true; } \
  | grep 'checking ' | sed 's#.*checking ##; s#.*/##' | sort)"
ck  "surface 集合 == validate 実対象集合" "$VK_SET" "$KL_SET"
# 追加: clean な items/ dir に validate-knowledge を回すと OK（同じ集合を検証している傍証）
Rc="$_TMP_DIR/r18c"; mkdir -p "$Rc"; git_init "$Rc"
write_item "$Rc/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "clean."
git_commit "$Rc"
VKRC=0; env OE_KNOWLEDGE_REPO_ROOT="$Rc" "$BASH" "$VALIDATOR" "$Rc/docs/knowledge/items" >/dev/null 2>&1 || VKRC=$?
ck  "validate-knowledge が clean 木で OK" "0" "$VKRC"
KLC="$(env OE_KNOWLEDGE_REPO_ROOT="$Rc" "$BASH" "$LISTER" --json | jq -r '.listed')"
ck  "knowledge-list も同木で 1 件" "1" "$KLC"

echo "[19] git blob 読み出し失敗（object 欠損）→ exit2（環境エラー・MALFORMED に誤分類しない）"
R19="$_TMP_DIR/r19"; mkdir -p "$R19"; git_init "$R19"
git -C "$R19" config gc.auto 0
write_item "$R19/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "committed body."
git_commit "$R19"
BLOB="$(git -C "$R19" rev-parse "HEAD:docs/knowledge/items/$ULID1.md")"
rm -f "$R19/.git/objects/${BLOB:0:2}/${BLOB:2}"   # loose blob を落とし読み出し不能にする
run "$R19"
ck  "exit 2（env error）"        "2" "$RC"
ckc "blob 失敗メッセージ"        "$ERR" "failed to read blob"
ncc "MALFORMED に誤分類しない"   "$OUT" "MALFORMED"
run "$R19" --strict
ck  "strict でも exit 2（1 でない）" "2" "$RC"

echo "[20] 閉じ '---' 欠落（以降が valid YAML でも）→ MALFORMED（偽成功しない・validator と整合）"
R20="$_TMP_DIR/r20"; mkdir -p "$R20/docs/knowledge/items"; git_init "$R20"
# opening '---' のみ・閉じ '---' なし・以降が valid YAML object（閉じ検査が無いと valid 扱いされうる）
printf -- '---\nid: "%s"\ntype: knowledge\nstatus: active\nextra: value\n' "$ULID1" > "$R20/docs/knowledge/items/$ULID1.md"
git_commit "$R20"
run "$R20" --json
ck  "listed 0（valid 扱いしない）" "0" "$(jq -r '.listed' <<<"$OUT")"
ck  "skipped 1"                    "1" "$(jq -r '.skipped' <<<"$OUT")"
ckc "delimiter 欠落 reason"        "$OUT" "frontmatter delimiter block not found"

echo "[21] 巨大な無空白 excerpt → 文字数で切り詰め argv DoS を防ぐ（exit 0・列挙成功・bound）"
R21="$_TMP_DIR/r21"; mkdir -p "$R21/docs/knowledge/items"; git_init "$R21"
BIG="$(awk 'BEGIN{for(i=0;i<500000;i++)printf "あ"}')"   # ~1.5MB の無空白日本語 1 行（argv 上限超）
write_item "$R21/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "$BIG"
git_commit "$R21"
run "$R21" --json
ck  "exit 0（argv 落ちしない）" "0" "$RC"
ck  "listed 1"                  "1" "$(jq -r '.listed' <<<"$OUT")"
EXC="$(jq -r '.items[0].excerpt' <<<"$OUT")"
ck  "excerpt が bound される（<=210 文字）" "yes" "$([[ "${#EXC}" -le 210 ]] && echo yes || echo no)"

echo "[22] 巨大 frontmatter フィールド（~1.5MB prediction）→ jq は stdin 経由で argv 落ちしない"
R22="$_TMP_DIR/r22"; mkdir -p "$R22/docs/knowledge/items"; git_init "$R22"
BIGF="$(awk 'BEGIN{for(i=0;i<1500000;i++)printf "x"}')"   # ARG_MAX 超の 1 フィールド
{ printf -- '---\nid: "%s"\ntype: knowledge\nstatus: active\ndate: 2026-07-24\ntrigger: "t"\nprediction: "' "$ULID1"
  printf '%s' "$BIGF"
  printf '"\nsource:\n  ref: "https://x/y"\nlanding: nl\nobservations: []\n---\n\nbody first line.\n'
} > "$R22/docs/knowledge/items/$ULID1.md"
git_commit "$R22"
run "$R22" --json
ck  "exit 0（argv 落ちしない）" "0" "$RC"
ck  "listed 1"                  "1" "$(jq -r '.listed' <<<"$OUT")"

echo "[23] repo-root 末尾スラッシュでも item_ref は repo 相対（絶対パス漏れなし）"
R23="$_TMP_DIR/r23"; mkdir -p "$R23/docs/knowledge/items"
write_item "$R23/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "x."
OUT="$(env OE_KNOWLEDGE_REPO_ROOT="$R23/" "$BASH" "$LISTER" --json "$R23/docs/knowledge/items")"
ck  "item_ref は repo 相対（先頭 / でない）" "docs/knowledge/items/$ULID1.md" "$(jq -r '.items[0].item_ref' <<<"$OUT")"

# ============================================================================
# observations の集計と制御候補（#274 observe と control・gate 2 設計SO で確定した契約）
# ============================================================================

# 観測レコードの YAML 断片を作る（flow 形式で 1 レコード 1 行）。
obs_yaml() {
  # obs_yaml <state> [<state> ...] — date/ref は固定、state だけ変える
  local i=0 out="observations:"
  local s
  for s in "$@"; do
    out="$out
  - {date: 2026-07-25, ref: \"#$((100 + i))\", state: $s}"
    i=$((i + 1))
  done
  printf '%s' "$out"
}

echo "[24] 観測付き item: human に集計行（宣言順・0 件 state は省略）+ control-candidate"
R24="$_TMP_DIR/r24"; mkdir -p "$R24"; git_init "$R24"
write_item "$R24/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "adverse あり。" \
  "$(obs_yaml no_opportunity followed followed harmful)"
write_item "$R24/docs/knowledge/items/$ULID2.md" "$ULID2" active nl "観測ゼロ。"
git_commit "$R24"
run "$R24"
ck  "exit 0" "0" "$RC"
ckc "集計行（宣言順）"        "$OUT" "observations: 4 (no_opportunity:1 followed:2 harmful:1)"
ckc "control-candidate 表示"  "$OUT" "control-candidate: harmful"
ckc "footer に候補件数"       "$OUT" "control-candidates: 1"
ncc "0 件 state は出さない"    "$OUT" "outcome_unknown:0"

echo "[25] 観測ゼロの item は observations 行を出さない（#273 出力との回帰ゼロ）"
R25="$_TMP_DIR/r25"; mkdir -p "$R25"; git_init "$R25"
write_item "$R25/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "観測ゼロ。"
git_commit "$R25"
run "$R25"
ck  "exit 0" "0" "$RC"
ncc "observations 行なし"      "$OUT" "observations:"
ncc "footer に候補行なし"       "$OUT" "control-candidates:"
ncc "footer に integrity なし"  "$OUT" "integrity-issues:"
ck  "footer は #273 と同形"     "listed: 1 / skipped: 0 / source: git-head @ $(git -C "$R25" rev-parse HEAD)" \
    "$(printf '%s' "$OUT" | tail -1)"

echo "[26] --json: 集計フィールドと meta（control_candidates / integrity_issues）"
run "$R24" --json
ck  "exit 0" "0" "$RC"
ck  "observations_count"  "4" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_count' <<<"$OUT")"
ck  "by_state followed"   "2" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_by_state.followed' <<<"$OUT")"
ck  "by_state harmful"    "1" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_by_state.harmful' <<<"$OUT")"
ck  "0 件 state はキーなし" "null" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_by_state.outcome_unknown' <<<"$OUT")"
ck  "control_candidate"   "true" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .control_candidate' <<<"$OUT")"
ck  "reasons"             "harmful" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .control_candidate_reasons | join(",")' <<<"$OUT")"
ck  "健全な item は崩れた adverse 0 件（#534）" "0" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_malformed_adverse' <<<"$OUT")"
ck  "malformed false"     "false" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_malformed' <<<"$OUT")"
ck  "観測ゼロ item は count 0" "0" "$(jq -r '.items[] | select(.id == "'"$ULID2"'") | .observations_count' <<<"$OUT")"
ck  "観測ゼロ item は候補外"   "false" "$(jq -r '.items[] | select(.id == "'"$ULID2"'") | .control_candidate' <<<"$OUT")"
ck  "meta control_candidates" "1" "$(jq -r '.control_candidates' <<<"$OUT")"
ck  "meta integrity_issues"   "0" "$(jq -r '.integrity_issues' <<<"$OUT")"
ck  "schema_version は据え置き（additive）" "1" "$(jq -r '.schema_version' <<<"$OUT")"

echo "[27] status が active でない item は候補にしない（制御済みを毎回候補にしない・SO C2）"
R27="$_TMP_DIR/r27"; mkdir -p "$R27"; git_init "$R27"
write_item "$R27/docs/knowledge/items/$ULID1.md" "$ULID1" disabled nl "既に無効化済み。" "$(obs_yaml harmful)"
write_item "$R27/docs/knowledge/items/$ULID2.md" "$ULID2" superseded nl "後継あり。" "$(obs_yaml contradicted)"
git_commit "$R27"
run "$R27" --json
ck  "disabled は候補外"    "false" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .control_candidate' <<<"$OUT")"
ck  "superseded は候補外"  "false" "$(jq -r '.items[] | select(.id == "'"$ULID2"'") | .control_candidate' <<<"$OUT")"
ck  "meta 候補 0 件"       "0" "$(jq -r '.control_candidates' <<<"$OUT")"
run "$R27"
ckc "集計自体は出す"        "$OUT" "observations: 1 (harmful:1)"
ncc "候補表示は出さない"     "$OUT" "control-candidate:"

echo "[28] スキーマ違反レコードは invalid に数え、そこから候補を立てない（SO C3）"
R28="$_TMP_DIR/r28"; mkdir -p "$R28"; git_init "$R28"
# 1 件目は未知キーつき harmful（validator では違反）→ invalid 扱いで候補にしない
write_item "$R28/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "壊れたレコードあり。" 'observations:
  - {date: 2026-07-25, ref: "#101", state: harmful, author: child}
  - {date: 2026-07-25, ref: "#102", state: followed}'
# enum 外 state も invalid
write_item "$R28/docs/knowledge/items/$ULID2.md" "$ULID2" active nl "enum 外。" 'observations:
  - {date: 2026-07-25, ref: "#103", state: helpful_typo}'
git_commit "$R28"
run "$R28" --json
ck  "exit 0（列挙は止めない）" "0" "$RC"
ck  "invalid に数える"         "1" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_by_state.invalid' <<<"$OUT")"
ck  "valid な followed は集計"  "1" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_by_state.followed' <<<"$OUT")"
ck  "invalid harmful から候補を立てない" "false" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .control_candidate' <<<"$OUT")"
ck  "malformed true"           "true" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_malformed' <<<"$OUT")"
ck  "enum 外も invalid"        "1" "$(jq -r '.items[] | select(.id == "'"$ULID2"'") | .observations_by_state.invalid' <<<"$OUT")"
ck  "meta integrity_issues"    "2" "$(jq -r '.integrity_issues' <<<"$OUT")"
ck  "崩れた harmful を別の件数で数える（#534）" "1" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .observations_malformed_adverse' <<<"$OUT")"
ck  "enum 外は adverse の件数に入れない（#534）" "0" "$(jq -r '.items[] | select(.id == "'"$ULID2"'") | .observations_malformed_adverse' <<<"$OUT")"
run "$R28"
ckc "human に invalid を出す"   "$OUT" "invalid:1"
ckc "human に integrity 注記"   "$OUT" "integrity: 1 invalid record(s); run validate-knowledge"
ckc "human の注記に崩れた harmful の件数を添える（#534）" "$OUT" "integrity: 1 invalid record(s), 1 with state harmful/contradicted; run validate-knowledge"
ckc "footer に integrity 件数"  "$OUT" "integrity-issues: 2"
echo "  → --strict でも exit 0（#273 の skipped>0 契約を広げない・スキーマ完全性は validate-knowledge）"
run "$R28" --strict
ck  "exit 0（--strict の契約不変）" "0" "$RC"

echo "[28b] 崩れた記録のうち state が harmful / contradicted のものを数える（候補の条件は変えない・#534）"
R28B="$_TMP_DIR/r28b"; mkdir -p "$R28B"; git_init "$R28B"
# 1 件目: 崩れた adverse が 2 件（自由文の ref・note に改行）と、adverse でない崩れが 1 件。正しい adverse は無い
write_item "$R28B/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "崩れた adverse だけ。" 'observations:
  - {date: 2026-07-25, ref: "PR #101 の再現手順", state: harmful}
  - {date: 2026-07-25, ref: "#102", state: contradicted, note: "1行目\n2行目"}
  - {date: 2026-07-25, ref: "#103", state: followed, author: child}'
# 2 件目: 正しい harmful と、崩れた contradicted。候補の理由に入るのは正しい方だけ
write_item "$R28B/docs/knowledge/items/$ULID2.md" "$ULID2" active nl "正しい adverse と混在。" 'observations:
  - {date: 2026-07-25, ref: "#104", state: harmful}
  - {date: 2026-07-25, ref: "", state: contradicted}'
# 3 件目: object でない要素・state が文字列でない要素・state の無い要素・つづりの誤り。どれも数えず、落ちない
write_item "$R28B/docs/knowledge/items/$ULID3.md" "$ULID3" active nl "state を読めない要素。" 'observations:
  - harmful
  - 42
  - null
  - [harmful]
  - {date: 2026-07-25, ref: "#105", state: [harmful]}
  - {date: 2026-07-25, ref: "#106", state: {harmful: 1}}
  - {date: 2026-07-25, ref: "#107", state: null}
  - {date: 2026-07-25, ref: "#108"}
  - {date: 2026-07-25, ref: "#109", state: harmfull}'
git_commit "$R28B"
run "$R28B" --json
ck  "exit 0" "0" "$RC"
j28b() { jq -r --arg id "$1" '.items[] | select(.id == $id) | '"$2" <<<"$OUT"; }
ck  "崩れた adverse は 2 件"             "2"     "$(j28b "$ULID1" '.observations_malformed_adverse')"
ck  "invalid は 3 件のまま"              "3"     "$(j28b "$ULID1" '.observations_by_state.invalid')"
ck  "崩れた adverse だけでは候補にしない" "false" "$(j28b "$ULID1" '.control_candidate')"
ck  "候補の理由は空のまま"               "0"     "$(j28b "$ULID1" '.control_candidate_reasons | length')"
ck  "正しい harmful は件数に入れない"    "1"     "$(j28b "$ULID2" '.observations_malformed_adverse')"
ck  "候補の理由は正しい記録だけ"         "harmful" "$(j28b "$ULID2" '.control_candidate_reasons | join(",")')"
ck  "state を読めない要素は 0 件"        "0"     "$(j28b "$ULID3" '.observations_malformed_adverse')"
ck  "state を読めない要素も invalid には数える" "9" "$(j28b "$ULID3" '.observations_by_state.invalid')"
run "$R28B"
ckc "human: 件数を添える"                "$OUT" "integrity: 3 invalid record(s), 2 with state harmful/contradicted; run validate-knowledge"
ckc "human: 候補の表示と並ぶ"            "$OUT" "control-candidate: harmful   integrity: 1 invalid record(s), 1 with state harmful/contradicted; run validate-knowledge"
ckc "human: 0 件のときは今までの文のまま" "$OUT" "integrity: 9 invalid record(s); run validate-knowledge"
run "$R28B" --strict
ck  "--strict の exit は変わらない" "0" "$RC"

echo "[29] observations が配列でない → human 行は必ず出す（黙殺しない）・count は null"
R29="$_TMP_DIR/r29"; mkdir -p "$R29"; git_init "$R29"
write_item "$R29/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "非配列。" 'observations: "nope"'
git_commit "$R29"
run "$R29"
ck  "exit 0" "0" "$RC"
ckc "human に MALFORMED 行"  "$OUT" "observations: MALFORMED (not a list; run validate-knowledge)"
run "$R29" --json
ck  "count は null"          "null" "$(jq -r '.items[0].observations_count' <<<"$OUT")"
ck  "malformed true"         "true" "$(jq -r '.items[0].observations_malformed' <<<"$OUT")"
ck  "by_state は空"          "0" "$(jq -r '.items[0].observations_by_state | length' <<<"$OUT")"
ck  "崩れた adverse の件数は null（キーはある・#534）" "true null" \
    "$(jq -r '.items[0] | "\(has("observations_malformed_adverse")) \(.observations_malformed_adverse)"' <<<"$OUT")"
ck  "skipped には数えない"    "0" "$(jq -r '.skipped' <<<"$OUT")"

echo "[30] followed のみは候補外 / harmful+contradicted は reasons を宣言順で出す"
R30="$_TMP_DIR/r30"; mkdir -p "$R30"; git_init "$R30"
write_item "$R30/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "従っただけ。" "$(obs_yaml followed externally_verified)"
write_item "$R30/docs/knowledge/items/$ULID2.md" "$ULID2" active nl "両方あり。" "$(obs_yaml harmful contradicted)"
git_commit "$R30"
run "$R30" --json
ck  "followed のみは候補外" "false" "$(jq -r '.items[] | select(.id == "'"$ULID1"'") | .control_candidate' <<<"$OUT")"
ck  "reasons は宣言順（contradicted,harmful）" "contradicted,harmful" \
    "$(jq -r '.items[] | select(.id == "'"$ULID2"'") | .control_candidate_reasons | join(",")' <<<"$OUT")"

echo "[31] JSON 回帰: #273 の既存キー集合が不変で、追加は additive のみ（SO C5）"
run "$R25" --json
ck  "meta の既存キーが不変" "head items listed malformed schema_version skipped source" \
    "$(jq -r '. | keys - ["control_candidates","integrity_issues"] | sort | join(" ")' <<<"$OUT")"
ck  "item の既存キーが不変" "date excerpt exclusions id item_ref landing prediction source_ref status trigger" \
    "$(jq -r '.items[0] | keys - ["observations_count","observations_by_state","observations_malformed","observations_malformed_adverse","control_candidate","control_candidate_reasons"] | sort | join(" ")' <<<"$OUT")"
ck  "既存キーの値も不変（trigger）" "trigger for $ULID1" "$(jq -r '.items[0].trigger' <<<"$OUT")"
ck  "新キーが存在する"      "true" "$(jq -r '.items[0] | has("observations_count") and has("control_candidate")' <<<"$OUT")"

echo "[31b] allow-list 非合致の ref から制御候補を立てない（旧 deny 迂回形の回帰も含む・#274）"
R31B="$_TMP_DIR/r31b"; mkdir -p "$R31B"; git_init "$R31B"
write_item "$R31B/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "allow 非合致 ref + harmful。" 'observations:
  - {date: 2026-07-25, ref: "/tmp/evidence.md#274", state: harmful}
  - {date: 2026-07-25, ref: "../../repo#274", state: contradicted}
  - {date: 2026-07-25, ref: " .oe/plan.md", state: harmful}
  - {date: 2026-07-25, ref: "docs/knowledge/items/X.md", state: harmful}'
git_commit "$R31B"
run "$R31B" --json
ck  "invalid に数える（4 件）"        "4" "$(jq -r '.items[0].observations_by_state.invalid' <<<"$OUT")"
ck  "adverse として集計しない"        "null" "$(jq -r '.items[0].observations_by_state.harmful' <<<"$OUT")"
ck  "制御候補にしない"                "false" "$(jq -r '.items[0].control_candidate' <<<"$OUT")"
ck  "malformed として surface する"   "true" "$(jq -r '.items[0].observations_malformed' <<<"$OUT")"
ck  "崩れた adverse の件数に出る（#534）" "4" "$(jq -r '.items[0].observations_malformed_adverse' <<<"$OUT")"

echo "[31c] note: null の harmful から制御候補を立てない（gate 4 実装SO 指摘・#274）"
R31C="$_TMP_DIR/r31c"; mkdir -p "$R31C"; git_init "$R31C"
write_item "$R31C/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "note が null / 空 / CR。" 'observations:
  - {date: 2026-07-25, ref: "#274", state: harmful, note: null}
  - {date: 2026-07-25, ref: "#275", state: harmful, note: ""}
  - {date: 2026-07-25, ref: "#276", state: contradicted, note: "a\rb"}'
git_commit "$R31C"
run "$R31C" --json
ck  "invalid に数える（3 件）" "3" "$(jq -r '.items[0].observations_by_state.invalid' <<<"$OUT")"
ck  "adverse に数えない"    "null" "$(jq -r '.items[0].observations_by_state.harmful' <<<"$OUT")"
ck  "制御候補にしない"      "false" "$(jq -r '.items[0].control_candidate' <<<"$OUT")"

echo "[32] contract: lister が integrity 判定する集合 == validator が exit 1 にする集合（述語の二重化を縛る）"
R32="$_TMP_DIR/r32"; mkdir -p "$R32/docs/knowledge/items"
# valid（空・1件・7 state 相当）と invalid（未知キー・enum 外・暦不正・ref 揮発・非配列）を混在させる
write_item "$R32/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "valid 空。"
write_item "$R32/docs/knowledge/items/$ULID2.md" "$ULID2" active nl "valid 1件。" "$(obs_yaml followed)"
write_item "$R32/docs/knowledge/items/$ULID3.md" "$ULID3" active nl "invalid 未知キー。" 'observations:
  - {date: 2026-07-25, ref: "#101", state: followed, author: child}'
ULID4="01J0ABCDEFGHJKMNPQRSTVWX22"
ULID5="01J0ABCDEFGHJKMNPQRSTVWX33"
write_item "$R32/docs/knowledge/items/$ULID4.md" "$ULID4" active nl "invalid 暦不正。" 'observations:
  - {date: 2026-02-29, ref: "#102", state: followed}'
write_item "$R32/docs/knowledge/items/$ULID5.md" "$ULID5" active nl "invalid ref（allow 非合致）。" 'observations:
  - {date: 2026-07-25, ref: ".oe/plan.md", state: followed}'
ULID6="01J0ABCDEFGHJKMNPQRSTVWX44"
ULID7="01J0ABCDEFGHJKMNPQRSTVWX55"
write_item "$R32/docs/knowledge/items/$ULID6.md" "$ULID6" active nl "invalid note null。" 'observations:
  - {date: 2026-07-25, ref: "#103", state: harmful, note: null}'
write_item "$R32/docs/knowledge/items/$ULID7.md" "$ULID7" active nl "invalid allow 非合致 ref。" 'observations:
  - {date: 2026-07-25, ref: "/tmp/evidence.md#274", state: harmful}'
lister_flagged="$(env OE_KNOWLEDGE_REPO_ROOT="$R32" "$BASH" "$LISTER" --json "$R32/docs/knowledge/items" \
  | jq -r '[.items[] | select(.observations_malformed == true) | .id] | sort | join(" ")')"
validator_flagged=""
for f in "$R32/docs/knowledge/items"/*.md; do
  if ! env OE_KNOWLEDGE_REPO_ROOT="$R32" "$BASH" "$VALIDATOR" "$f" >/dev/null 2>&1; then
    bn="${f##*/}"; validator_flagged="$validator_flagged ${bn%.md}"
  fi
done
validator_flagged="$(printf '%s' "$validator_flagged" | tr ' ' '\n' | grep -v '^$' | sort | tr '\n' ' ' | sed 's/ $//')"
ck  "両コマンドの判定集合が一致" "$validator_flagged" "$lister_flagged"
ck  "flagged は 5 件"            "5" "$(printf '%s' "$lister_flagged" | wc -w | tr -d ' ')"

echo "[33] 空・空白だけの frontmatter は MALFORMED・不正なバイトだけなら空扱いしない（#419 で書き換えた空白判定）"
# 不正な UTF-8 のバイトだけの frontmatter を「空」にしないことで、空白判定を正規表現 =~ [^[:space:]] へ
# 書き換える退行を止める（UTF-8 ロケールで「空」に倒れる）。全角空白（U+3000）は、旧い置換の判定で空白に
# 数えるロケールでだけ混ぜる（理由は test_validate_knowledge.sh の [51] と同じ）。
WSX=$'\xe3\x80\x80'
if [[ -n "${WSX//[[:space:]]/}" ]]; then
  WSX=""; echo "  NOTE: このロケールは全角空白を空白に数えないので、全角空白を混ぜずに確かめる"
fi
R33="$_TMP_DIR/r33"; mkdir -p "$R33/docs/knowledge/items"
F33="$R33/docs/knowledge/items/$ULID1.md"
printf -- '---\n---\n\n本文\n' > "$F33"
run "$R33" --json "$R33/docs/knowledge/items"
ck  "空 frontmatter → skipped 1"         "1" "$(jq -r '.skipped' <<<"$OUT")"
ckc "空 frontmatter → empty reason"      "$OUT" "missing or empty frontmatter"
printf -- '---\n \t%s\n\n---\n\n本文\n' "$WSX" > "$F33"
run "$R33" --json "$R33/docs/knowledge/items"
ck  "空白だけ → skipped 1"               "1" "$(jq -r '.skipped' <<<"$OUT")"
ckc "空白だけ → empty reason"            "$OUT" "missing or empty frontmatter"
printf -- '---\n\xff\n---\n\n本文\n' > "$F33"
run "$R33" --json "$R33/docs/knowledge/items"
ckc "不正なバイトだけ → YAML の検査まで進む"  "$OUT" "malformed YAML frontmatter"
ncc "不正なバイトだけ → empty reason にしない" "$OUT" "missing or empty frontmatter"

echo "[34] root の型を読む jq の評価失敗は exit 2（環境エラー）— 正常な item を MALFORMED に丸めない（#424）"
# test_validate_knowledge.sh の [8c] / [8d] と同じ stub。STUB_JQ_FAIL（case のパターン）に合う引数を持つ
# jq の呼び出しだけを exit 5 で失敗させ、その引数を STUB_JQ_LOG に記録する。他の呼び出しは実 jq に渡す。
_REAL_JQ="$(command -v jq)"
_STUB_DIR="$_TMP_DIR/stubbin"; mkdir -p "$_STUB_DIR"
{
  # stub の中身は literal で出す（$@ や STUB_JQ_FAIL を呼び出し側で展開させない）。
  cat <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_JQ_FAIL:-}" ]; then
  for a in "$@"; do
    # shellcheck disable=SC2254
    case "$a" in $STUB_JQ_FAIL) printf '%s\n' "$a" >> "${STUB_JQ_LOG:-/dev/null}"; exit 5 ;; esac
  done
fi
STUB
  # 実 jq のパスは %q で引用する（空白を含む配置でも1語のまま渡す・#424 の実装SO 指摘）。
  # shellcheck disable=SC2016
  printf 'exec %q "$@"\n' "$_REAL_JQ"
} > "$_STUB_DIR/jq"
chmod +x "$_STUB_DIR/jq"
R34="$_TMP_DIR/r34"; mkdir -p "$R34"; git_init "$R34"
write_item "$R34/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "valid one."
git_commit "$R34"
# run_stub <log> <root> [args...] — run と同じ捕捉で、PATH の先頭に stub を置き root の型の jq だけを失敗させる。
run_stub() {
  local log="$1" root="$2"; shift 2
  : > "$log"
  RC=0
  OUT="$(env PATH="$_STUB_DIR:$PATH" STUB_JQ_FAIL='type' STUB_JQ_LOG="$log" OE_KNOWLEDGE_REPO_ROOT="$root" "$BASH" "$LISTER" "$@" 2>"$ERRFILE")" || RC=$?
  ERR="$(cat "$ERRFILE")"
}
for _mode in default strict json; do
  _LOG34="$_TMP_DIR/stubjq-34-$_mode.log"
  case "$_mode" in
    default) run_stub "$_LOG34" "$R34" ;;
    strict)  run_stub "$_LOG34" "$R34" --strict ;;
    json)    run_stub "$_LOG34" "$R34" --json ;;
  esac
  ck  "$_mode: exit 2（環境エラー）"                "2" "$RC"
  ckc "$_mode: ERROR メッセージ"                   "$ERR" "ERROR: failed to evaluate the frontmatter root type with jq at docs/knowledge/items/$ULID1.md"
  ncc "$_mode: MALFORMED に丸めていない"            "$OUT" "MALFORMED"
  ck  "$_mode: 狙ったプログラムで stub が落とした"   "type" "$(cat "$_LOG34")"
done
# 対照: yq の失敗と root の型の不一致は、従来どおり MALFORMED として skip する（exit 2 にしない）。
cat > "$R34/docs/knowledge/items/$ULID2.md" <<EOF
---
id: "$ULID2"
type: [unclosed
---
本文
EOF
printf -- '---\n- just\n- a list\n---\n\n本文\n' > "$R34/docs/knowledge/items/$ULID3.md"
git_commit "$R34"
run "$R34" --json
ck  "対照: exit 0（非 strict）"                 "0" "$RC"
ck  "対照: 正常な item は列挙される"             "1" "$(jq -r '.listed' <<<"$OUT")"
ck  "対照: yq の失敗と root が list の2件は skip" "2" "$(jq -r '.skipped' <<<"$OUT")"
ck  "対照: どちらも malformed YAML の理由"       "2" "$(jq -r '[.malformed[] | select(.reason == "malformed YAML frontmatter")] | length' <<<"$OUT")"

echo "[35] 行と出力と集計を組む jq の評価失敗も exit 2（環境エラー）— 何も出さずに終わらず、出力の一部を黙って落とさない（#427）"
# [34] の stub をそのまま使い、STUB_JQ_FAIL に箇所ごとのパターンを渡して、その箇所の jq だけを失敗させる。
# store を「正常な item だけ」と「壊れた item だけ」に分けるのは、items と MALFORMED の行を配列にまとめる
# 2つの `jq -s '.'` の引数が同じで、片方しか呼ばれない store でしか当て分けられないため。
R35V="$_TMP_DIR/r35v"; mkdir -p "$R35V"; git_init "$R35V"
write_item "$R35V/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "valid one." "$(obs_yaml harmful)"
git_commit "$R35V"
R35M="$_TMP_DIR/r35m"; mkdir -p "$R35M/docs/knowledge/items"; git_init "$R35M"
printf -- '---\nid: x\n---\n本文\n' > "$R35M/docs/knowledge/items/not-a-ulid.md"
printf -- '---\nid: x\n閉じの区切りが無い\n' > "$R35M/docs/knowledge/items/$ULID1.md"
printf -- '---\n---\n本文\n' > "$R35M/docs/knowledge/items/$ULID2.md"
printf -- '---\n- just\n- a list\n---\n本文\n' > "$R35M/docs/knowledge/items/$ULID3.md"
git_commit "$R35M"
# 対照: stub を外すと、どちらの store も従来どおり列挙され、V の footer に control-candidates が出る。
run "$R35V"
ck  "対照 V: exit 0"                     "0" "$RC"
ckc "対照 V: footer に control-candidates" "$OUT" "control-candidates: 1"
run "$R35M" --json
ck  "対照 M: exit 0"                     "0" "$RC"
ck  "対照 M: 4件とも skip"                "4" "$(jq -r '.skipped' <<<"$OUT")"
# check_site <名前> <root> <ERROR の文言> <記録の照合> <STUB_JQ_FAIL> [args...]
#   記録の照合: "=<全文>" は記録の全文と照合する。"~<固定文字列>" は、その文字列を含む行が記録にちょうど
#   1行あることを見る（複数行のプログラムは記録も複数行になるので、そのプログラムにしか無い行で1回の
#   呼び出しを見る）。どの箇所も、変更前は何も出さずに exit 5 で終わるか、footer の件数を黙って落として
#   exit 0 で終わっていた（#427 の episode）。
check_site() {
  local name="$1" root="$2" want_err="$3" want_log="$4" pat="$5"; shift 5
  local log="$_TMP_DIR/stubjq-35-$name.log"
  : > "$log"
  RC=0
  OUT="$(env PATH="$_STUB_DIR:$PATH" STUB_JQ_FAIL="$pat" STUB_JQ_LOG="$log" OE_KNOWLEDGE_REPO_ROOT="$root" "$BASH" "$LISTER" "$@" 2>"$ERRFILE")" || RC=$?
  ERR="$(cat "$ERRFILE")"
  ck  "$name: exit 2（環境エラー）"  "2" "$RC"
  ckc "$name: ERROR メッセージ"     "$ERR" "ERROR: $want_err"
  ck  "$name: stdout は空"           "" "$OUT"
  case "$want_log" in
    =*) ck "$name: 狙ったプログラムで stub が落とした" "${want_log#=}" "$(cat "$log")" ;;
    \~*) ck "$name: 狙ったプログラムで stub が1回落とした" "1" "$(grep -cF -- "${want_log#\~}" "$log" || true)" ;;
  esac
}
_ROW_ERR="failed to build the MALFORMED row with jq at docs/knowledge/items"
check_site row-non-ulid  "$R35M" "$_ROW_ERR/not-a-ulid.md" \
  "=non-ULID filename in knowledge/items/" 'non-ULID filename in knowledge/items/'
check_site row-delimiter "$R35M" "$_ROW_ERR/$ULID1.md" \
  "=frontmatter delimiter block not found (opening/closing '---')" 'frontmatter delimiter block not found*'
check_site row-empty     "$R35M" "$_ROW_ERR/$ULID2.md" \
  "=missing or empty frontmatter" 'missing or empty frontmatter'
check_site row-yaml      "$R35M" "$_ROW_ERR/$ULID3.md" \
  "=malformed YAML frontmatter" 'malformed YAML frontmatter'
# shellcheck disable=SC2016  # $counts は jq のプログラムの文字列で、shell に展開させない
check_site item-json     "$R35V" "failed to build the item JSON with jq at docs/knowledge/items/$ULID1.md" \
  '~observations_by_state: $counts' '*observations_by_state: $counts*'
check_site flags         "$R35V" "failed to read the control-candidate and integrity flags with jq at docs/knowledge/items/$ULID1.md" \
  '="\(.control_candidate) \(.observations_malformed)"' '*.control_candidate) *'
check_site json-items    "$R35V" "failed to collect the items into a JSON array with jq" \
  "=." '.' --json
check_site json-rows     "$R35M" "failed to collect the MALFORMED rows into a JSON array with jq" \
  "=." '.' --json
check_site json-output   "$R35V" "failed to build the --json output with jq" \
  '~schema_version:1' '*schema_version:1*' --json
check_site human-items   "$R35V" "failed to render the item list with jq" \
  '~"    excerpt:    "' '*"    excerpt:    "*'
check_site human-rows    "$R35M" "failed to render the MALFORMED rows with jq" \
  '="! MALFORMED " + (.id // "?") + "  (" + .reason + ")  item: " + .item_ref' '*! MALFORMED *'

echo "[36] frontmatter・本文・excerpt を切り出す awk の失敗も exit 2（環境エラー）— MALFORMED に丸めず、空の excerpt で進まず、何も出さずに終わらない（#442）"
# [34] の jq の stub を awk に写したもの。STUB_AWK_FAIL に合う引数を持つ awk の呼び出しだけを exit 5 で失敗させ、
# その引数を STUB_AWK_LOG に、そのときの LC_ALL を STUB_AWK_ENVLOG に、stdin を STUB_AWK_INLOG に記録する
# （stdin のあとに区切りの行 `--` を置く）。他の呼び出しは実 awk に渡す。
_REAL_AWK="$(command -v awk)"
{
  cat <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_AWK_FAIL:-}" ]; then
  for a in "$@"; do
    # shellcheck disable=SC2254
    case "$a" in $STUB_AWK_FAIL)
      printf '%s\n' "$a" >> "${STUB_AWK_LOG:-/dev/null}"
      printf '%s\n' "${LC_ALL-<unset>}" >> "${STUB_AWK_ENVLOG:-/dev/null}"
      cat >> "${STUB_AWK_INLOG:-/dev/null}"
      printf '%s\n' '--' >> "${STUB_AWK_INLOG:-/dev/null}"
      exit 5 ;;
    esac
  done
fi
STUB
  # shellcheck disable=SC2016
  printf 'exec %q "$@"\n' "$_REAL_AWK"
} > "$_STUB_DIR/awk"
chmod +x "$_STUB_DIR/awk"
R36="$_TMP_DIR/r36"; mkdir -p "$R36"; git_init "$R36"
write_item "$R36/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "valid one."
git_commit "$R36"
# check_awk_site <名前> <ERROR の文言> <記録の照合> <STUB_AWK_FAIL> <落とした回数>
#   記録の照合は check_site と同じ（"=<全文>" か、"~<そのプログラムにしか無い行>" が <落とした回数> 行あるか）。
#   どの箇所も、変更前は frontmatter が MALFORMED として skip され exit 0、本文は何も出さずに exit 5、excerpt は
#   空のまま exit 0 で終わっていた（#442 の episode）。
#   LC_ALL は POSIX にして起動する（C と同じ意味で、名前だけが違う）。テストを回す環境が LC_ALL=C でも、再実行が
#   自分で LC_ALL=C を付けたことを記録の名前で見分けるため（実装SO 指摘）。
check_awk_site() {
  local name="$1" want_err="$2" want_log="$3" pat="$4" times="$5"
  local log="$_TMP_DIR/stubawk-36-$name.log" envlog="$_TMP_DIR/stubawk-36-$name.env" inlog="$_TMP_DIR/stubawk-36-$name.in"
  : > "$log"; : > "$envlog"; : > "$inlog"
  RC=0
  OUT="$(env LC_ALL=POSIX PATH="$_STUB_DIR:$PATH" STUB_AWK_FAIL="$pat" STUB_AWK_LOG="$log" STUB_AWK_ENVLOG="$envlog" STUB_AWK_INLOG="$inlog" OE_KNOWLEDGE_REPO_ROOT="$R36" "$BASH" "$LISTER" 2>"$ERRFILE")" || RC=$?
  ERR="$(cat "$ERRFILE")"
  ck  "$name: exit 2（環境エラー）"  "2" "$RC"
  ckc "$name: ERROR メッセージ"     "$ERR" "ERROR: $want_err at docs/knowledge/items/$ULID1.md"
  ck  "$name: stdout は空"           "" "$OUT"
  case "$want_log" in
    =*) ck "$name: 狙ったプログラムで stub が落とした" "${want_log#=}" "$(cat "$log")" ;;
    \~*) ck "$name: 狙ったプログラムで stub が${times}回落とした" "$times" "$(grep -cF -- "${want_log#\~}" "$log" || true)" ;;
  esac
}
# shellcheck disable=SC2016  # $0 は awk のプログラムの文字列で、shell に展開させない
check_awk_site frontmatter "failed to extract the frontmatter with awk" \
  '~!closed && $0=="---" { closed=1; next }' '*!closed && $0=="---"*' 1
ncc "frontmatter: MALFORMED に丸めていない" "$OUT" "MALFORMED"
# shellcheck disable=SC2016  # 同上
check_awk_site body "failed to extract the body with awk" \
  '=NR==1&&$0=="---"{f=1;next} f==1&&$0=="---"{f=2;next} f==2{print}' '*f==2{print}*' 1
# excerpt は、失敗したときだけ同じ入力を LC_ALL=C でもう1回走らせ、そちらでも失敗したときだけ exit 2 にする。
# stub はどちらも落とすので記録は2回で、1回目は起動したときの POSIX、2回目は C であることと、2回とも同じ本文を
# stdin で受けたことで、分ける経路を同じ入力で通ったことを見る（実装SO 指摘）。
check_awk_site excerpt "failed to extract the excerpt with awk" \
  '~result=l; found=1 }' '*result=l; found=1*' 2
ck  "excerpt: 1回目は起動時のロケール・2回目は LC_ALL=C で走らせた" "POSIX C" "$(tr '\n' ' ' <"$_TMP_DIR/stubawk-36-excerpt.env" | sed 's/ $//')"
ck  "excerpt: 2回とも同じ本文を stdin で受けた" "$(printf '\nvalid one.\n--\n\nvalid one.\n--')" "$(cat "$_TMP_DIR/stubawk-36-excerpt.in")"
# 対照: 本文の先頭の内容行に文字として読めないバイトがある item は、UTF-8 ロケールでは excerpt の awk がデータで
# 失敗する。LC_ALL=C でもう1回走らせると成功するので、データの不備として従来どおり excerpt を空にして列挙を続け、
# exit 2 にしない。この awk がそのロケールで不正なバイトに失敗しないなら、この経路は無いので見ない。
R36D="$_TMP_DIR/r36d"; mkdir -p "$R36D"; git_init "$R36D"
write_item "$R36D/docs/knowledge/items/$ULID1.md" "$ULID1" active nl "valid one."
write_item "$R36D/docs/knowledge/items/$ULID2.md" "$ULID2" active nl "$(printf 'bad \377 first line')"
git_commit "$R36D"
# ロケールは、正常な行では成功し、不正なバイトの行でだけ失敗するものを選ぶ（ロケールが無いなどの別の理由で
# 失敗するものを選ばないため・実装SO 指摘）。
_LOC36=""
for _l in C.UTF-8 en_US.UTF-8 ja_JP.UTF-8; do
  if printf 'good first line\n' | LC_ALL="$_l" awk '{ sub(/^[[:space:]]+/, "") }' >/dev/null 2>&1 \
    && ! printf 'bad \377 first line\n' | LC_ALL="$_l" awk '{ sub(/^[[:space:]]+/, "") }' >/dev/null 2>&1; then
    _LOC36="$_l"; break
  fi
done
if [[ -z "$_LOC36" ]]; then
  echo "  SKIP: この awk は UTF-8 ロケールでも不正なバイトで失敗しないので、データで失敗する経路の対照は見ない"
else
  RC=0
  OUT="$(env LC_ALL="$_LOC36" OE_KNOWLEDGE_REPO_ROOT="$R36D" "$BASH" "$LISTER" --json 2>"$ERRFILE")" || RC=$?
  ERR="$(cat "$ERRFILE")"
  ck  "対照（${_LOC36}）: exit 0"                    "0" "$RC"
  ncc "対照: ERROR を出さない"                      "$ERR" "ERROR:"
  ck  "対照: 2件とも列挙される"                      "2" "$(jq -r '.listed' <<<"$OUT")"
  ck  "対照: 不正なバイトの item の excerpt は空"    "" "$(jq -r --arg id "$ULID2" '.items[] | select(.id == $id) | .excerpt' <<<"$OUT")"
  ck  "対照: ほかの item の excerpt は従来どおり"     "valid one." "$(jq -r --arg id "$ULID1" '.items[] | select(.id == $id) | .excerpt' <<<"$OUT")"
fi

# --- サマリ ---
echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
