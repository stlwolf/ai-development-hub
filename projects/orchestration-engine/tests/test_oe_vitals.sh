#!/usr/bin/env bash
set -euo pipefail

# test_oe_vitals.sh — bin/oe-vitals（#239 段階1 PR-B・統括 vital 監視 consumer）の検証。
#
# read-only 前提: fixture の sidecar 群（<sid>.json = {ts, context_pct, pane}）を直に置き、board
# （OE_BOARD_FILE）の現統括 pane と突合して統括 session だけを対象化し、真理値表
# （alive×fresh×high / alive×fresh×low / gone×stale / absent / alive×stale）を検証する。
# 鮮度は決定論化のため OE_VITALS_NOW_EPOCH で now を固定する（date +%s は使わない）。
# liveness は PATH-stub tmux で固定（%158 alive・他は gone）。wez は stub で呼出記録。
# sidecar / board は jq / printf で runtime 生成し、生制御文字をソースに置かない（#239 の Write 化け罠）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# #726: launchctl は HOME に関係なく本物のユーザーの launchd を書き換えるので、この試験では偽物を渡す。
# 偽物は既定で何もせず終了コード1を返す（偽物を渡すファイルの一覧の正本は #726 の plan の DJ-3「試験の側のガード」）。
export OE_LAUNCHCTL="$PROJECT_DIR/tests/fixtures/fake-launchctl.sh"
OE_VITALS="$PROJECT_DIR/bin/oe-vitals"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
# #577 PR-4: oe-vitals は統括の lease の記録を先に読む。本物の置き場を読まないよう一時ディレクトリへ向ける
# （[25] まではこの中に lease が無いので、board のペインで判定する。lease の場面は tests/test_lease_handoff.sh が見る。
# 統括が複数いるときに board から統括の lease を選ぶ場面は [26] が見る・#671）。
export OE_LEASE_DIR="${_TMP_DIR}/lease"
unset OE_VITALS_LEASE_ID OE_LEASE_ID OE_GENERATION 2>/dev/null || true

# --- stub tmux (%158 alive・他は gone) + wez (呼出記録) ---
STUB_BIN="$_TMP_DIR/bin"; mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "list-panes" ]]; then printf '%%158\n'; exit 0; fi
if [[ "${1:-}" == "display-message" ]]; then printf '%s\n' "${STUB_TMUX_START:-}"; exit 0; fi   # いまのサーバの起動時刻（#485）
exit 0
EOF
chmod +x "$STUB_BIN/tmux"
WEZ_LOG="$_TMP_DIR/wez.log"; : > "$WEZ_LOG"
cat > "$STUB_BIN/wez" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$WEZ_LOG"
exit 0
EOF
chmod +x "$STUB_BIN/wez"

# --- 特定ツールを欠いた PATH を作る（tmux/wez 不在・jq 不在の degrade 検証用）---
IFS=':' read -ra _pdirs <<< "$PATH"
build_path_without() {  # build_path_without <dir> <tool>...
  local dest="$1"; shift; mkdir -p "$dest"; local d f b skip t
  for d in "${_pdirs[@]}"; do
    [[ -d "$d" ]] || continue
    for f in "$d"/*; do
      [[ -x "$f" && ! -d "$f" ]] || continue
      b="$(basename "$f")"; skip=0
      for t in "$@"; do [[ "$b" == "$t" ]] && skip=1; done
      [[ "$skip" -eq 1 ]] && continue
      [[ -e "$dest/$b" ]] || ln -s "$f" "$dest/$b" 2>/dev/null || true
    done
  done
}
NOTOOLS="$_TMP_DIR/notools"; build_path_without "$NOTOOLS" tmux wez
NOJQ="$_TMP_DIR/nojq"; build_path_without "$NOJQ" jq

PASS=0; FAIL=0
ck() { if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if grep -qF -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
ncc() { if grep -qF -- "$3" <<< "$2"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }
row_of() { printf '%s\n' "$1" | grep -F "$2"; }

# mkfix <name> — sidecar dir + state dir + board を作り $SIDEDIR / $STATEDIR / $BOARD を設定
mkfix() {
  local d="$_TMP_DIR/$1"
  SIDEDIR="$d/heartbeat"; STATEDIR="$d/state"; BOARD="$d/board.md"
  mkdir -p "$SIDEDIR" "$STATEDIR"; : > "$BOARD"
}
# write_sidecar <sid> <ts> <ctx-json> <pane> — sidecar を jq で安全に書く（生制御文字を置かない）
write_sidecar() {
  jq -cn --argjson ts "$2" --argjson ctx "$3" --arg pane "$4" \
    '{ts:$ts, context_pct:$ctx, pane:$pane}' > "$SIDEDIR/$1.json"
}
# board_frontmatter <pane> <succ> — PR-C schema 形（YAML frontmatter）
board_frontmatter() { printf '%s\n' "---" "鮮度: 2026-07-10" "現統括: \"$1\"" "succession: $2" "---" "" "# board" > "$BOARD"; }
# board_freeform <pane> <succ> — 現行 board 形（frontmatter 無し・1 行に併記・前任 pane %157 も後方併記）
# backtick は board markup の literal（command 展開ではない）ゆえ single-quote 維持。
# shellcheck disable=SC2016
board_freeform() { printf '# START HERE\n\n鮮度: 2026-07-10 / 現統括: pane `%s`（統括5代目・前 seat `%%157`）/ succession: **%s**（...）\n' "$1" "$2" > "$BOARD"; }

# run <now> [args...] — 固定 now で consumer を回す（stub PATH・cron 相当・board/dir を env で隔離）
run() { local now="$1"; shift; env PATH="$STUB_BIN:$PATH" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$now" bash "$OE_VITALS" "$@"; }

NOW=1000000     # 基準 now（epoch）。fresh=age≤W / stale=age>W を offset で作る。
FRESH=$((NOW-60))       # age 60s（≤1800）
STALE=$((NOW-3600))     # age 3600s（>1800）

# ============================================================================
echo "[1] board 突合 + alive×fresh×high → FLAG context + owner ping"
mkfix f1; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 91 "%158"
: > "$WEZ_LOG"
rc=0; OUT="$(run "$NOW")" || rc=$?
ck  "exit 0（observer）" "0" "$rc"
ckc "header 出る" "$OUT" "supervisor vitals"
ckc "KIND=context の note" "$OUT" "context 肥大接近"
ckc "handoff 促し" "$OUT" "handoff"
ckc "現統括 pane %158 が行に出る" "$(row_of "$OUT" "context 肥大接近")" "%158"
ck  "wez notify 1 回" "1" "$(awk 'END{print NR}' "$WEZ_LOG")"

echo "[2] alive×fresh×low（ctx≤T）→ FLAG 無し（健全・exit 0）"
mkfix f2; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 50 "%158"
rc=0; OUT="$(run "$NOW")" || rc=$?
ck  "exit 0" "0" "$rc"
ckc "健全メッセージ" "$OUT" "は健全"
ncc "context FLAG 出ない" "$OUT" "context 肥大接近"

echo "[3] gone×stale → FLAG death + ping（board が現統括のまま pane 消滅＝crash 疑い）"
mkfix f3; board_frontmatter "%157" "進行中"; write_sidecar sup "$STALE" 40 "%157"   # %157 は stub で gone
: > "$WEZ_LOG"
OUT="$(run "$NOW")"
ckc "death FLAG" "$OUT" "プロセス死"
ckc "PLIVE=gone" "$(row_of "$OUT" "プロセス死")" "gone"
ckc "board succession 併記（進行中）" "$OUT" "board succession=進行中"
ck  "wez notify 1 回" "1" "$(awk 'END{print NR}' "$WEZ_LOG")"

echo "[4] absent: board は現統括を declare するが該当 pane の sidecar 無し → 検知なし（死に化かさない）"
mkfix f4; board_frontmatter "%158" "完了"; write_sidecar other "$FRESH" 99 "%199"   # 別 pane のみ
OUT="$(run "$NOW")"
ckc "heartbeat 見つからない" "$OUT" "heartbeat が見つかりません"
ncc "context FLAG は出ない" "$OUT" "context 肥大接近"
ncc "death FLAG も出ない" "$OUT" "プロセス死"

echo "[5] alive×stale → FLAG 無し（hang 誤検知を実装しない）"
mkfix f5; board_frontmatter "%158" "完了"; write_sidecar sup "$STALE" 40 "%158"   # %158 alive だが beat stale
OUT="$(run "$NOW")"
ckc "健全扱い（検知なし）" "$OUT" "検知なし"
ncc "death FLAG 出ない（alive なので）" "$OUT" "プロセス死"
ncc "context FLAG 出ない（stale なので）" "$OUT" "context 肥大接近"

echo "[6] 非統括 sidecar は無視（scope 化）: 統括 %158 は健全・別 session %199 が高 ctx でも FLAG しない"
mkfix f6; board_frontmatter "%158" "完了"
write_sidecar sup "$FRESH" 40 "%158"     # 統括: 健全
write_sidecar noise "$FRESH" 99 "%199"   # 非統括: 高 ctx（無視されるべき）
OUT="$(run "$NOW")"
ckc "統括は健全" "$OUT" "は健全"
ncc "非統括の高 ctx で context FLAG しない" "$OUT" "context 肥大接近"

echo "[7] board 未設定（OE_BOARD_FILE 空）→ scope できず検知なし"
mkfix f7; write_sidecar sup "$FRESH" 91 "%158"   # board は空
OUT="$(env PATH="$STUB_BIN:$PATH" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS")"
ckc "統括を特定できない旨" "$OUT" "統括を特定できません"
ncc "FLAG しない" "$OUT" "context 肥大接近"

echo "[8] sidecar dir 空 → no heartbeat（exit 0）"
mkfix f8; board_frontmatter "%158" "完了"   # sidecar 無し
rc=0; OUT="$(run "$NOW")" || rc=$?
ck  "exit 0" "0" "$rc"
ckc "no heartbeat メッセージ" "$OUT" "no heartbeat recorded yet"

echo "[9] dedup: 2 回目は notify 抑止・stdout は継続表示（durable）"
mkfix f9; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 91 "%158"
: > "$WEZ_LOG"
run "$NOW" >/dev/null   # run1: notify + seen 追記
ck  "run1: wez notify 1 回" "1" "$(awk 'END{print NR}' "$WEZ_LOG")"
ckc "run1: seen cache に key" "$(cat "$STATEDIR/oe-vitals/seen")" "context|sup"
: > "$WEZ_LOG"
OUT2="$(run "$NOW")"
ck  "run2: 新規キー無し → wez notify 0 回（二重通知抑止）" "0" "$(awk 'END{print NR}' "$WEZ_LOG")"
ckc "run2: stdout は継続表示" "$OUT2" "context 肥大接近"

echo "[10] context_pct null → 0 扱い（閾値以下・健全）・crash しない"
mkfix f10; board_frontmatter "%158" "完了"
jq -cn --argjson ts "$FRESH" --arg pane "%158" '{ts:$ts, context_pct:null, pane:$pane}' > "$SIDEDIR/sup.json"
rc=0; OUT="$(run "$NOW")" || rc=$?
ck  "exit 0" "0" "$rc"
ckc "null ctx → 健全（0 扱い）" "$OUT" "は健全"

echo "[11] --window / --threshold + env + 優先順位 + 不正値"
mkfix f11; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 80 "%158"   # ctx=80
ckc "既定 T=85 → ctx80 は健全" "$(run "$NOW")" "は健全"
ckc "--threshold 70 → ctx80 で FLAG" "$(run "$NOW" --threshold 70)" "context 肥大接近"
ckc "--threshold=70（=形式）→ FLAG" "$(run "$NOW" --threshold=70)" "context 肥大接近"
ckc "env THRESHOLD=70 → FLAG" "$(env PATH="$STUB_BIN:$PATH" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" OE_VITALS_CONTEXT_THRESHOLD=70 bash "$OE_VITALS")" "context 肥大接近"
ckc "--threshold 90 が env 70 を上書き → 健全" "$(env PATH="$STUB_BIN:$PATH" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" OE_VITALS_CONTEXT_THRESHOLD=70 bash "$OE_VITALS" --threshold 90)" "は健全"
# --window: STALE(age3600) を window で fresh/stale 切替（%158 alive なので stale でも death は出ない=健全/検知なし）
mkfix f11b; board_frontmatter "%158" "完了"; write_sidecar sup "$STALE" 91 "%158"
ckc "--window 4000 → beat fresh 扱い → 高 ctx で context FLAG" "$(run "$NOW" --window 4000)" "context 肥大接近"
ckc "既定 window 1800 → stale 扱い（alive×stale）→ 検知なし" "$(run "$NOW")" "検知なし"
# 不正値
rc=0; run "$NOW" --threshold abc >/dev/null 2>&1 || rc=$?; ck "threshold 非整数 → exit 2" "2" "$rc"
rc=0; run "$NOW" --threshold 101 >/dev/null 2>&1 || rc=$?; ck "threshold 101 → exit 2" "2" "$rc"
rc=0; run "$NOW" --window abc >/dev/null 2>&1 || rc=$?; ck "window 非整数 → exit 2" "2" "$rc"
rc=0; run "$NOW" --window 0 >/dev/null 2>&1 || rc=$?; ck "window 0 → exit 2" "2" "$rc"

echo "[12] 不正オプション / 余分引数 → usage・exit 2"
mkfix f12; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 91 "%158"
rc=0; run "$NOW" --bogus >/dev/null 2>&1 || rc=$?; ck "bad opt exit 2" "2" "$rc"
rc=0; run "$NOW" extra-arg >/dev/null 2>&1 || rc=$?; ck "余分引数 exit 2" "2" "$rc"

echo "[13] -h/--help → exit 0・usage"
mkfix f13; board_frontmatter "%158" "完了"
rc=0; H="$(run "$NOW" --help 2>&1)" || rc=$?
ck  "--help exit 0" "0" "$rc"
ckc "usage 表示" "$H" "統括の拍動鮮度"

echo "[14] jq 不在 → exit 2"
mkfix f14; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 91 "%158"
rc=0; ERRO="$(PATH="$NOJQ" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS" 2>&1)" || rc=$?
ck  "nojq exit 2" "2" "$rc"
ckc "nojq err メッセージ" "$ERRO" "jq"

echo "[15] tmux 不在 → liveness ? に degrade・検知は継続（fresh×high は context FLAG）"
mkfix f15; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 91 "%158"
rc=0; OUT="$(PATH="$NOTOOLS" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS" 2>&1)" || rc=$?
ck  "no-tmux exit 0" "0" "$rc"
ckc "検知は継続（context FLAG）" "$OUT" "context 肥大接近"
ckc "PLIVE=?（tmux 不在 degrade）" "$(row_of "$OUT" "context 肥大接近")" "?"

echo "[16] wez 不在: 通知経路なし → seen へ記録せず永続抑止しない（stdout は durable）"
mkfix f16; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 91 "%158"
r16() { PATH="$NOTOOLS" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS"; }
OUT_A="$(r16)"
ckc "wez 不在でも FLAG は stdout に出る" "$OUT_A" "context 肥大接近"
ck  "通知していないので seen cache を作らない" "1" "$([[ ! -e "$STATEDIR/oe-vitals/seen" ]] && echo 1 || echo 0)"
OUT_B="$(r16)"
ckc "2 回目も抑止されず表示" "$OUT_B" "context 肥大接近"

echo "[17] board freeform 形（frontmatter 無し・前任 %157 併記）でも現統括 %158 を解決"
mkfix f17; board_freeform "%158" "完了"; write_sidecar sup "$FRESH" 91 "%158"
OUT="$(run "$NOW")"
ckc "freeform 現統括を解決し FLAG" "$OUT" "context 肥大接近"
ckc "現統括 %158（前任 %157 でない）" "$(row_of "$OUT" "context 肥大接近")" "%158"
ncc "前任 %157 を統括と誤認しない" "$(row_of "$OUT" "context 肥大接近")" "%157"

echo "[18] pane 再利用: 現統括 pane を持つ sidecar 複数 → 最新 ts を採用"
mkfix f18; board_frontmatter "%158" "完了"
write_sidecar old "$STALE" 99 "%158"   # 古い・高 ctx（採用されない）
write_sidecar new "$FRESH" 40 "%158"   # 新しい・低 ctx（採用される）
OUT="$(run "$NOW")"
ckc "最新 ts の sidecar（低 ctx）→ 健全" "$OUT" "は健全"
ncc "古い高 ctx を採用しない" "$OUT" "context 肥大接近"

echo "[19] board succession の制御文字は無害化（death FLAG の会話到達面・#224/#233）"
mkfix f19; write_sidecar sup "$STALE" 40 "%157"   # %157 gone×stale → death
_esc="$(printf '\033')"
# succession 値に ESC を仕込む（（ の前・抽出範囲内）。生 ESC は printf runtime 生成でソースに置かない。
# backtick は board markup の literal ゆえ single-quote 維持。
# shellcheck disable=SC2016
printf '# board\n\n鮮度: 2026-07-10 / 現統括: pane `%%157` / succession: DONE%sEVIL（x）\n' "$_esc" > "$BOARD"
OUT="$(run "$NOW")"
if printf '%s' "$OUT" | LC_ALL=C grep -q "$_esc"; then echo "  FAIL: succession の ESC 未無害化"; FAIL=$((FAIL+1)); else echo "  PASS: succession ESC neutralized"; PASS=$((PASS+1)); fi
ckc "death FLAG は出る" "$OUT" "プロセス死"
ckc "succession 周辺テキスト残存" "$OUT" "EVIL"

echo "[20] ?×stale → death を出さない（設計SO 反証の回帰: tmux 不在で偽 crash ping しない）"
mkfix f20; board_frontmatter "%157" "完了"; write_sidecar sup "$STALE" 40 "%157"
rc=0; OUT="$(PATH="$NOTOOLS" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS" 2>&1)" || rc=$?
ck  "exit 0" "0" "$rc"
ncc "?×stale で death を出さない（確定 gone のみ death）" "$OUT" "プロセス死"
ckc "no-op（検知なし）" "$OUT" "検知なし"

echo "[21] gone×fresh → 即 death（旧設計の W 遅延を解消・確定 gone は鮮度非依存）"
mkfix f21; board_frontmatter "%157" "完了"; write_sidecar sup "$FRESH" 40 "%157"   # %157 は stub で gone・beat fresh
OUT="$(run "$NOW")"
ckc "gone×fresh でも death" "$OUT" "プロセス死"
ckc "beat は fresh 表示" "$(row_of "$OUT" "プロセス死")" "fresh"

echo "[22] board 見出しの（現統括 %OLD の担当）を誤 match しない（colon 宣言のみ読み取る）"
mkfix f22; write_sidecar sup "$FRESH" 91 "%158"
printf '%s\n' "# board" "" "## in-flight（現統括 %144 の担当）" "" '現統括: "%158"' "succession: 完了" > "$BOARD"
OUT="$(run "$NOW")"
ckc "declaration の %158 を解決し context FLAG" "$OUT" "context 肥大接近"
ckc "現統括=%158" "$(row_of "$OUT" "context 肥大接近")" "%158"
ncc "見出しの stale %144 を誤採用しない" "$(row_of "$OUT" "context 肥大接近")" "%144"

echo "[23] pane 未伝播（sidecar 全て pane 空）→ 明示 warn・死に化かさない"
mkfix f23; board_frontmatter "%158" "完了"
write_sidecar a "$FRESH" 91 ""   # pane 空
write_sidecar b "$FRESH" 50 ""   # pane 空
OUT="$(run "$NOW")"
ckc "heartbeat 見つからない" "$OUT" "heartbeat が見つかりません"
ckc "pane 空を明示（未伝播の疑い）" "$OUT" "pane 空"
ncc "死に化かさない" "$OUT" "プロセス死"

echo "[24] board に 現統括: 宣言はあるが %NNN 無し → graceful no-op（pipefail 落ちの回帰・実装SO 指摘）"
mkfix f24; write_sidecar sup "$FRESH" 91 "%158"
printf '%s\n' "# board" "" "現統括: （未定・pane 未記載）" "succession: 進行中" > "$BOARD"
rc=0; OUT="$(run "$NOW")" || rc=$?
ck  "exit 0（set -e で落ちない）" "0" "$rc"
ckc "統括を特定できない no-op" "$OUT" "統括を特定できません"

echo "[25] HOME 未設定 + OE_EVENT_DIR 未設定 → unbound で落ちない（exit 0・実装SO codex 指摘）"
mkfix f25; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 40 "%158"
rc=0; OUT="$(env -u HOME -u OE_EVENT_DIR PATH="$STUB_BIN:$PATH" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS" 2>&1)" || rc=$?
ck  "HOME/OE_EVENT_DIR 未設定でも exit 0" "0" "$rc"
ckc "健全（正常に判定まで到達）" "$OUT" "は健全"

echo "[26] #671: 統括ごとの board から、その統括の lease を選ぶ（名前のある統括・名前の無い統括）"
# lease を読む場面なので、ps・tmux を偽物にし（fixtures/fake-proc.sh）、lease・拍動・event の置き場を一時ディレクトリにする
# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
S26A='Sat Nov  7 10:00:00 2026'; S26B='Sat Nov  7 09:30:00 2026'
fake_proc_add 911 "$S26A" claude ttys011 911; fake_proc_add 912 "$S26B" claude ttys012 912
fake_pane_add %11 /dev/ttys011; fake_pane_add %12 /dev/ttys012
lib26() { ( set +e
  # shellcheck source=../lib/lease.sh
  . "$PROJECT_DIR/lib/lease.sh"; "$@" ); }
WS26="$_TMP_DIR/ws26"; HB26="$_TMP_DIR/hb26"; EV26="$_TMP_DIR/ev26"
# shellcheck disable=SC2031  # lib を読む subshell は、export 済みの OE_LEASE_DIR の値を変えない
mkdir -p "$WS26/.oe/supervisors/beta" "$HB26" "$EV26" "$OE_LEASE_DIR"
SUP26="$(TMUX="/tmp/fake-tmux,4242,0" lib26 oe_lease_create supervisor cockpit "$WS26" "" 1)"
TMUX="/tmp/fake-tmux,4242,0" lib26 oe_lease_claim "$SUP26" 0 911 "$S26A" claude sid-v
SUP26N="$(TMUX="/tmp/fake-tmux,4242,0" lib26 oe_lease_create supervisor cockpit "$WS26" "" 1 "" beta)"
TMUX="/tmp/fake-tmux,4242,0" lib26 oe_lease_claim "$SUP26N" 0 912 "$S26B" claude sid-n
jq -cn --argjson t "$FRESH" '{ts:$t, context_pct:40, pane:"%11", server_pid:"4242"}' > "$HB26/sid-v.json"
jq -cn --argjson t "$FRESH" '{ts:$t, context_pct:30, pane:"%12", server_pid:"4242"}' > "$HB26/sid-n.json"
B26U="$WS26/.oe/START-HERE-board.md"; B26N="$WS26/.oe/supervisors/beta/START-HERE.md"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
printf '# START HERE\n\n鮮度: 2026-11-01 / 現統括: pane `%%11`（統括1代目・2026-11-01 着任）\n' > "$B26U"
# shellcheck disable=SC2016  # backtick は board の Markdown 記法
printf '# START HERE\n\n鮮度: 2026-11-01 / 現統括: pane `%%12`（統括1代目・2026-11-01 着任）\n' > "$B26N"
run26() { env PATH="$STUB_BIN:$PATH" TMUX="/tmp/fake-tmux,4242,0" OE_HEARTBEAT_DIR="$HB26" OE_BOARD_FILE="$1" OE_EVENT_DIR="$EV26" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS" 2>&1; }
OUT="$(run26 "$B26N")"
ckc "名前のある統括の board から、その名前の統括（%12）を判定する" "$OUT" "現統括 %12は健全"
ckc "その統括の拍動を使う（ctx 30）" "$OUT" "ctx=30%"
OUT="$(run26 "$B26U")"
ckc "名前の無い統括の board（.oe 直下）からは、名前の無い統括（%11）を判定する" "$OUT" "現統括 %11は健全"
ckc "名前の無い統括の拍動を使う（ctx 40）" "$OUT" "ctx=40%"
fake_proc_del 912
OUT="$(run26 "$B26N")"
ckc "見張る統括が死んだら、その統括の death を出す" "$OUT" "binding のプロセスが無い"
ckc "生きている別の統括へ乗り換えない" "$OUT" "lease ${SUP26N} generation 1"
ncc "名前の無い統括を選ばない" "$OUT" "lease ${SUP26} generation 1"

# ============================================================================
# #726: 全員を見る走査（--all）。lease の記録を一時ディレクトリに作り、binding の生死は偽物の ps（fixtures/fake-proc.sh・[26] で用意）で、
# 拍動の server_pid は本物のプロセスの pid（生きている = この試験の $$・死んでいる = 終わらせた子の pid）で決める。
# 知らせの文面に出るワークスペース名は架空の名前にする。
ALIVE_SPID="$$"
( : ) & DEAD_SPID=$!; wait "$DEAD_SPID" 2>/dev/null || true
ALL_BASE="$_TMP_DIR/all"; mkdir -p "$ALL_BASE"
# ckf <名前> <検査のコマンド...> — コマンドが成功すれば PASS
ckf() { local n="$1"; shift; if "$@"; then ck "$n" "成り立つ" "成り立つ"; else ck "$n" "成り立つ" "成り立たない"; fi; }
# mkall <name> — lease・拍動・状態の置き場を新しく作り、LD / HB / EV に入れる
mkall() { local d="$ALL_BASE/$1"; LD="$d/lease"; HB="$d/hb"; EV="$d/ev"; mkdir -p "$LD" "$HB" "$EV"; : > "$WEZ_LOG"; }
# mksup <lease_id> <ws> <name> <gen> <pid> <started> <session_id> — 開いている統括の lease を1件書く
mksup() {
  jq -cn --arg id "$1" --arg ws "$2" --arg n "$3" --argjson g "$4" --argjson p "$5" --arg st "$6" --arg sid "$7" '
    {format:1, lease_id:$id, kind:"supervisor", label:"cockpit", workspace:$ws, parent_lease_id:"", state:"open",
     created_at:"2026-12-01T00:00:00Z", closed_at:"", epoch:1, current_generation:$g,
     generations:[{generation:$g, state:"active", started_at:"2026-12-01T00:00:00Z", retired_at:"", successor:null,
                   session_ids:(if $sid == "" then [] else [$sid] end), binding:{pid:$p, started:$st, comm:"claude", bound_at:"2026-12-01T00:00:00Z"}}]}
    + (if $n != "" then {supervisor_name:$n} else {} end)' > "$LD/$1.json"
}
# beat <sid> <ts> <ctx> <pane> <server_pid> [<lease_id> <generation>] [floor] — 拍動の sidecar を1件書く
beat() {
  jq -cn --argjson ts "$2" --argjson ctx "$3" --arg pane "$4" --arg sp "$5" --arg lid "${6:-}" --arg g "${7:-}" --arg fl "${8:-}" '
    {ts:$ts, context_pct:$ctx, pane:$pane, server_pid:$sp}
    + (if $lid != "" then {lease_id:$lid, generation:($g|tonumber)} else {} end)
    + (if $fl == "floor" then {floor:true} else {} end)' > "$HB/$1.json"
}
# runall <now> [args...] — 全員を見る走査を回す（launchd からの走査にするときは XPC=1 を前に置く）
runall() {
  local now="$1"; shift
  env PATH="${WEZBIN:+$WEZBIN:}$STUB_BIN:$PATH" OE_LEASE_DIR="$LD" OE_HEARTBEAT_DIR="$HB" OE_EVENT_DIR="$EV" OE_VITALS_NOW_EPOCH="$now" \
    OE_VITALS_LOOKUP_NOW_EPOCH="${LOOKUP:-$now}" ${XPC:+XPC_SERVICE_NAME=com.stlwolf.oe-vitals} \
    FAKE_LAUNCHCTL_LOG="$ALL_BASE/launchctl.log" bash "$OE_VITALS" --all "$@" 2>&1
}
WSA="$ALL_BASE/ws/alpha-repo"; WSB="$ALL_BASE/ws/beta-repo"; mkdir -p "$WSA" "$WSB"
SA='Tue Dec  1 10:00:00 2026'
LA1=01AAAAAAAAAAAAAAAAAAAAA001; LA2=01AAAAAAAAAAAAAAAAAAAAA002; LB1=01BBBBBBBBBBBBBBBBBBBBB001
fake_proc_add 2101 "$SA" claude ttys021 2101; fake_proc_add 2102 "$SA" claude ttys022 2102; fake_proc_add 2103 "$SA" claude ttys023 2103

echo "[27] #726: 統括が2人いるワークスペースと別のワークスペースの1人を、1回の走査で全員判定し、閾値を超えた統括だけを知らせる"
mkall a27
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1; mksup "$LA2" "$WSA" "pages" 1 2102 "$SA" sid-a2; mksup "$LB1" "$WSB" "" 2 2103 "$SA" sid-b1
beat sid-a1 "$FRESH" 40 "%21" "$ALIVE_SPID"; beat sid-a2 "$FRESH" 91 "%22" "$ALIVE_SPID"; beat sid-b1 "$FRESH" 20 "%23" "$ALIVE_SPID"
: > "$ALL_BASE/launchctl.log"
OUT="$(runall "$NOW")"
ckc "3人とも判定する（名前の無い統括）" "$OUT" "alpha-repo/名前なし"
ckc "3人とも判定する（pages）" "$OUT" "alpha-repo/pages"
ckc "3人とも判定する（別のワークスペース）" "$OUT" "beta-repo/名前なし"
ckc "開いている統括の数" "$OUT" "開いている統括 3 人"
ck  "知らせは1件" "1" "$(awk 'END{print NR}' "$WEZ_LOG")"
ckc "タイトルにワークスペース名と統括の名前" "$(cat "$WEZ_LOG")" "notify oe watchdog: context high · alpha-repo/pages"
ckc "本文に lease_id の末尾6文字" "$(cat "$WEZ_LOG")" "lease …${LA2: -6}"
ckc "本文に generation と pane と文脈の使用量" "$(cat "$WEZ_LOG")" "ctx=91% > 85%・pane %22・gen 1"
ckc "知らせたキーを seen に足す（context は session_id）" "$(cat "$EV/oe-vitals/seen")" "context|sid-a2"
ck  "lease の出入りで launchctl を呼ばない" "" "$(cat "$ALL_BASE/launchctl.log")"
OUT="$(runall "$NOW")"
ck  "2回目は同じ統括に知らせない" "1" "$(awk 'END{print NR}' "$WEZ_LOG")"

echo "[28] #726: lease を閉じれば次の走査から外れ、交代（generation が進む）では後継の binding で判定が続く"
mkall a28
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1; mksup "$LA2" "$WSA" "pages" 1 2102 "$SA" sid-a2
beat sid-a1 "$FRESH" 40 "%21" "$ALIVE_SPID"; beat sid-a2 "$FRESH" 30 "%22" "$ALIVE_SPID"
jq -c '.state = "closed"' "$LD/$LA2.json" > "$LD/x" && mv "$LD/x" "$LD/$LA2.json"
OUT="$(runall "$NOW")"
ckc "閉じた lease は数えない" "$OUT" "開いている統括 1 人"
ncc "閉じた lease の統括を判定しない" "$OUT" "alpha-repo/pages"
fake_proc_add 2111 "$SA" claude ttys031 2111
jq -c --arg st "$SA" '.current_generation = 5 | .generations += [{generation:5, state:"active", started_at:"2026-12-02T00:00:00Z", retired_at:"", successor:null,
  session_ids:["sid-a1n"], binding:{pid:2111, started:$st, comm:"claude", bound_at:"2026-12-02T00:00:00Z"}}] | .generations[0].state = "retired"' \
  "$LD/$LA1.json" > "$LD/x" && mv "$LD/x" "$LD/$LA1.json"
beat sid-a1n "$FRESH" 55 "%31" "$ALIVE_SPID"
OUT="$(runall "$NOW")"
ckc "交代のあとは後継の generation で判定する" "$(row_of "$OUT" "alpha-repo/名前なし")" "gen=5"
ckc "後継の拍動を使う" "$(row_of "$OUT" "alpha-repo/名前なし")" "ctx=55%"

echo "[29] #726: 別の tmux サーバの統括の拍動を見つけ、別のサーバの同じ番号のペインの会話を統括と取り違えない（#506 の不具合を持ち込まない）"
mkall a29
sleep 300 & OTHER_SPID=$!
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1
beat sid-a1 "$FRESH" 45 "%21" "$OTHER_SPID"
beat sid-intruder "$((FRESH + 30))" 99 "%21" "$ALIVE_SPID"
OUT="$(runall "$NOW")"
ckc "別のサーバの統括の拍動を見つける" "$(row_of "$OUT" "alpha-repo/名前なし")" "ctx=45%"
ncc "同じ番号のペインの別の会話（ctx 99）を統括に結び付けない" "$OUT" "ctx=99%"
ck  "知らせない" "0" "$(awk 'END{print NR}' "$WEZ_LOG")"
kill "$OTHER_SPID" 2>/dev/null || true; wait "$OTHER_SPID" 2>/dev/null || true

echo "[30] #726: lease や generation と食い違う sidecar を拍動として採らない"
mkall a30
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1
beat sid-a1 "$FRESH" 95 "%21" "$ALIVE_SPID" "$LB1" 1
OUT="$(runall "$NOW")"
ckc "session_id が合っても、sidecar の lease_id が別なら採らない" "$(row_of "$OUT" "alpha-repo/名前なし")" "heartbeat-not-found"
beat sid-a1 "$FRESH" 95 "%21" "$ALIVE_SPID" "$LA1" 3
OUT="$(runall "$NOW")"
ckc "generation が別でも採らない" "$(row_of "$OUT" "alpha-repo/名前なし")" "heartbeat-not-found"
beat sid-a1 "$FRESH" 35 "%21" "$ALIVE_SPID" "$LA1" 4
OUT="$(runall "$NOW")"
ckc "lease と generation が合えば採る" "$(row_of "$OUT" "alpha-repo/名前なし")" "ctx=35%"

echo "[31] #726: 走査を始めたあとに書き直された sidecar も見つける（陽性対照: 探す時刻が走査の始めなら見つからない）"
mkall a31
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1
beat sid-a1 "$((NOW + 4))" 30 "%21" "$ALIVE_SPID" "$LA1" 4
OUT="$(LOOKUP=$((NOW + 5)) runall "$NOW")"
ckc "--all は sidecar を読み終えたあとの時刻で探すので見つける" "$(row_of "$OUT" "alpha-repo/名前なし")" "healthy"
OUT="$(LOOKUP=$NOW runall "$NOW")"
ckc "陽性対照: 同じ足場で探す時刻を走査の始めにすると見つからない" "$(row_of "$OUT" "alpha-repo/名前なし")" "heartbeat-not-found"
# 1人を見る走査は変更の前と同じ探し方（走査の始めの時刻で探す）のままである。
single31() { env PATH="$STUB_BIN:$PATH" TMUX="/tmp/fake-tmux,${ALIVE_SPID},0" OE_LEASE_DIR="$LD" OE_HEARTBEAT_DIR="$HB" OE_EVENT_DIR="$EV" \
  OE_VITALS_NOW_EPOCH="$NOW" OE_VITALS_LEASE_ID="$LA1" OE_VITALS_NOTIFY=0 bash "$OE_VITALS" 2>&1; }
OUT="$(single31)"
ckc "陽性対照: 変更の前と同じ1人を見る走査は、走査の始めより新しい拍動を見つけない" "$OUT" "heartbeat が見つかりません"
beat sid-a1 "$((NOW - 10))" 30 "%21" "$ALIVE_SPID" "$LA1" 4
OUT="$(single31)"
ncc "同じ足場で拍動が走査の始めより前なら1人を見る走査も見つける（見つからなかった理由は時刻だけ）" "$OUT" "heartbeat が見つかりません"
# #639: 時刻を固定しない1人を見る走査は、走査のあとの時刻で探すので、走査のあいだに書き直された拍動も見つける。
# 偽物の date は、1回目（oe-vitals の始め）に NOW を、2回目からは NOW+5 を返す（走査に5秒かかったことにする）。
DSTUB="$_TMP_DIR/date31"; mkdir -p "$DSTUB"
cat > "$DSTUB/date" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "+%s" ]; then
  echo x >> "$DSTUB/calls"
  if [ -e "$DSTUB/first" ]; then echo $((NOW + 5)); else : > "$DSTUB/first"; echo $NOW; fi
else exec /bin/date "\$@"; fi
EOF
chmod +x "$DSTUB/date"
beat sid-a1 "$((NOW + 4))" 30 "%21" "$ALIVE_SPID" "$LA1" 4
OUT="$(env PATH="$DSTUB:$STUB_BIN:$PATH" TMUX="/tmp/fake-tmux,${ALIVE_SPID},0" OE_LEASE_DIR="$LD" OE_HEARTBEAT_DIR="$HB" OE_EVENT_DIR="$EV" \
  OE_VITALS_LEASE_ID="$LA1" OE_VITALS_NOTIFY=0 bash "$OE_VITALS" 2>&1)"
ncc "時刻を固定しない1人を見る走査は、走査を始めたあとに書き直された拍動も見つける（#639）" "$OUT" "heartbeat が見つかりません"
ckc "見つけた拍動（%21・ctx 30%）を fresh として判定する" "$OUT" "現統括 %21は健全（beat fresh/0m · ctx=30%"
ck  "偽物の date が2回以上呼ばれた（足場の確認）" "yes" "$([ "$(wc -l < "$DSTUB/calls" | tr -d ' ')" -ge 2 ] && echo yes || echo no)"

echo "[32] #726: 拍動が見つからない理由を分けて記録する（候補なし・同じ時刻で分かれた・サーバが生きていない）"
mkall a32
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1; mksup "$LA2" "$WSA" "pages" 1 2102 "$SA" sid-a2; mksup "$LB1" "$WSB" "" 2 2103 "$SA" sid-b1
beat sid-a2 "$FRESH" 30 "%22" "$ALIVE_SPID"; beat sid-a2x "$FRESH" 31 "%29" "$ALIVE_SPID" "$LA2" 1
beat sid-b1 "$FRESH" 20 "%23" "$DEAD_SPID"
OUT="$(runall "$NOW")"
ckc "候補なし" "$(row_of "$OUT" "alpha-repo/名前なし")" "候補が無い"
ckc "同じ時刻で別のペインに分かれた" "$(row_of "$OUT" "alpha-repo/pages")" "同じ時刻で別のペインに分かれた"
ckc "サーバが生きていない" "$(row_of "$OUT" "beta-repo/名前なし")" "tmux サーバが生きていない"

echo "[33] #726: 床の sidecar を拍動に数えない・生きていて拍動が古い統括は stale で知らせない"
mkall a33
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1; mksup "$LA2" "$WSA" "pages" 1 2102 "$SA" sid-a2; mksup "$LB1" "$WSB" "" 2 2103 "$SA" sid-b1
beat "$LA1" "$FRESH" 0 "%21" "$ALIVE_SPID" "$LA1" 4 floor
beat sid-a2 "$((FRESH - 100))" 70 "%22" "$ALIVE_SPID"; beat "$LA2" "$FRESH" 0 "%22" "$ALIVE_SPID" "$LA2" 1 floor
beat sid-b1 "$STALE" 99 "%23" "$ALIVE_SPID"
OUT="$(runall "$NOW")"
ckc "床しか無い統括は拍動が見つからない" "$(row_of "$OUT" "alpha-repo/名前なし")" "heartbeat-not-found"
ckc "床が本物の拍動より新しくても本物の拍動を使う" "$(row_of "$OUT" "alpha-repo/pages")" "ctx=70%"
ckc "生きていて拍動が古い統括は stale" "$(row_of "$OUT" "beta-repo/名前なし")" "stale"
ck  "stale は知らせない（ctx 99 でも）" "0" "$(awk 'END{print NR}' "$WEZ_LOG")"

echo "[34] #726: 1回の走査の新しい知らせが2件以上なら1つにまとめ、本文は5件まで・タイトルは200文字まで"
mkall a34
for k in 1 2 3 4 5 6 7; do mksup "01CCCCCCCCCCCCCCCCCCCCC00${k}" "$ALL_BASE/ws/repo${k}" "" 1 "$((2200 + k))" "$SA" ""; done
OUT="$(runall "$NOW")"
ck  "wez notify は1回" "1" "$(awk 'END{print NR}' "$WEZ_LOG")"
ckc "タイトルに件数" "$(cat "$WEZ_LOG")" "notify oe watchdog: 7 件 · death"
ckc "本文は5件までで残りは「ほか N 件」" "$(cat "$WEZ_LOG")" "ほか 2 件"
ck  "seen は1件ずつ（7件）" "7" "$(grep -c '^death|' "$EV/oe-vitals/seen")"

echo "[35] #726: death を知らせる直前に lease を読み直し、走査のあいだに交代が進んでいれば知らせない"
mkall a35
mksup "$LA1" "$WSA" "" 4 2301 "$SA" sid-a1
# 偽物の ps が binding のプロセスを1回引かれたところで、lease の generation を進める（走査のあいだの交代の代わり）
mkdir -p "$ALL_BASE/a35/bin"
cat > "$ALL_BASE/a35/bin/ps" <<EOF
#!/usr/bin/env bash
if [ ! -e "$ALL_BASE/a35/advanced" ]; then
  : > "$ALL_BASE/a35/advanced"
  jq -c '.current_generation = 5 | .generations += [{generation:5, state:"active", started_at:"x", retired_at:"", successor:null, session_ids:[], binding:null}]' "$LD/$LA1.json" > "$LD/x" && mv "$LD/x" "$LD/$LA1.json"
fi
exec "$FAKE_PROC_DIR/bin/ps" "\$@"
EOF
chmod +x "$ALL_BASE/a35/bin/ps"
OUT="$(OE_TPI_PS="$ALL_BASE/a35/bin/ps" runall "$NOW")"
ckc "判定は death" "$(row_of "$OUT" "alpha-repo/名前なし")" "death"
ckc "lease が変わったので知らせない" "$OUT" "走査のあいだに変わった"
ck  "wez notify を呼ばない" "0" "$(awk 'END{print NR}' "$WEZ_LOG")"

echo "[36] #726: 知らせが失敗した回は seen を書かず、次の走査で送り直す"
mkall a36
mksup "$LA1" "$WSA" "" 4 2302 "$SA" ""
cat > "$ALL_BASE/a36-wez" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$WEZ_LOG"
exit 1
EOF
mkdir -p "$ALL_BASE/a36bin"; cp "$ALL_BASE/a36-wez" "$ALL_BASE/a36bin/wez"; chmod +x "$ALL_BASE/a36bin/wez"
OUT="$(WEZBIN="$ALL_BASE/a36bin" runall "$NOW")"
ckc "失敗の終了コードを出す" "$OUT" "wez notify rc=1"
ckf "seen を書かない" test ! -e "$EV/oe-vitals/seen"
OUT="$(runall "$NOW")"
ck  "次の走査で送り直す（合わせて2回）" "2" "$(awk 'END{print NR}' "$WEZ_LOG")"

echo "[37] #726: job の再登録の直後の最初の走査（launchd から・--write-latest）が「job を登録し直した」を知らせ、未通知の分は個別に知らせない"
mkall a37
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1; mksup "$LA2" "$WSA" "pages" 1 2401 "$SA" sid-a2; mksup "$LB1" "$WSB" "" 2 2402 "$SA" ""
beat sid-a1 "$FRESH" 30 "%21" "$ALIVE_SPID"
# 未通知の分は LA2 の binding（2401）。LB1 の binding（2402）はreinstall-pending.json を書いたあとに死んだので個別に知らせる。
mkdir -p "$EV/oe-vitals"
jq -cn --arg l "$LA2" --arg st "$SA" '{id:"20261208T120000-ab12", written_at_epoch:1, backlog:[{lease_id:$l, generation:1, pid:"2401", started:$st}]}' > "$EV/oe-vitals/reinstall-pending.json"
OUT="$(XPC=1 runall "$NOW" --write-latest)"
ckc "job の再登録の知らせを出す" "$(cat "$WEZ_LOG")" "notify oe watchdog: 見張りの job を登録し直した 統括 3 人を見ている · 開いたまま落ちている統括 1 人（alpha-repo/pages） · 識別子 20261208T120000-ab12"
ckc "reinstall-pending.json を書いたあとに死んだ統括は個別に知らせる" "$(cat "$WEZ_LOG")" "process death · beta-repo/名前なし"
ncc "未通知の分は個別に知らせない" "$(cat "$WEZ_LOG")" "process death · alpha-repo/pages"
ckf "届いたら reinstall-pending.json を消す" test ! -e "$EV/oe-vitals/reinstall-pending.json"
ckc "未通知の分の binding を seen に入れる" "$(cat "$EV/oe-vitals/seen")" "death|${LA2}|1|2401|"
ck  "latest.json に識別子" "20261208T120000-ab12" "$(jq -r .last_reinstall_id "$EV/oe-vitals/latest.json")"
ck  "latest.json に launchd から動いた" "true" "$(jq -r .from_launchd "$EV/oe-vitals/latest.json")"
ck  "latest.json に統括ごとの判定（3人）" "3" "$(jq -r '.supervisors | length' "$EV/oe-vitals/latest.json")"
ck  "latest.json に完全な lease_id と binding" "2401" "$(jq -r --arg l "$LA2" '.supervisors[] | select(.lease_id==$l) | .binding.pid' "$EV/oe-vitals/latest.json")"
ckc "latest.json に最後の知らせ" "$(jq -c .last_notification "$EV/oe-vitals/latest.json")" '"rc":0'
ckc "ログに時刻の行" "$OUT" "oe-vitals: --all の走査を始めた"
OUT="$(XPC=1 runall "$((NOW + 900))" --write-latest)"
ck  "次の走査では未通知の分も job の再登録も知らせない（合わせて2回のまま）" "2" "$(awk 'END{print NR}' "$WEZ_LOG")"

echo "[37b] #726: 走査を始めた時刻より後に書かれた reinstall-pending.json は処理せず、次の走査に残す"
mkall a37b
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1
beat sid-a1 "$FRESH" 30 "%21" "$ALIVE_SPID"
mkdir -p "$EV/oe-vitals"
jq -cn --argjson at "$((NOW + 5))" '{id:"20261208T140000-ef56", written_at_epoch:$at, backlog:[]}' > "$EV/oe-vitals/reinstall-pending.json"
OUT="$(XPC=1 runall "$NOW" --write-latest)"
ncc "走査のあとに書かれたものは知らせない" "$(cat "$WEZ_LOG")" "見張りの job を登録し直した"
ckf "reinstall-pending.json を残す" test -e "$EV/oe-vitals/reinstall-pending.json"
ckc "次の走査に残したと出す" "$OUT" "次の走査で処理する"
OUT="$(XPC=1 runall "$((NOW + 900))" --write-latest)"
ckc "次の走査が処理して知らせる" "$(cat "$WEZ_LOG")" "見張りの job を登録し直した 統括 1 人を見ている · 開いたまま落ちている統括 0 人 · 識別子 20261208T140000-ef56"
ckf "知らせが届いたら消す" test ! -e "$EV/oe-vitals/reinstall-pending.json"

echo "[38] #726: reinstall-pending.json を処理するのは launchd から動いた --write-latest の走査だけ・手で --write-latest を付けた走査は latest.json を書かない"
mkall a38
mksup "$LA2" "$WSA" "pages" 1 2401 "$SA" sid-a2
mkdir -p "$EV/oe-vitals"
jq -cn --arg l "$LA2" --arg st "$SA" '{id:"20261208T130000-cd34", written_at_epoch:1, backlog:[{lease_id:$l, generation:1, pid:"2401", started:$st}]}' > "$EV/oe-vitals/reinstall-pending.json"
OUT="$(runall "$NOW" --write-latest)"
ckc "手で付けた --write-latest は latest.json を書かないと出す" "$OUT" "latest.json を書かず"
ckf "latest.json を書かない" test ! -e "$EV/oe-vitals/latest.json"
ckf "reinstall-pending.json を消さない" test -e "$EV/oe-vitals/reinstall-pending.json"
ncc "job の再登録を知らせない" "$(cat "$WEZ_LOG")" "見張りの job を登録し直した"
OUT="$(XPC=1 runall "$NOW")"
ckf "--write-latest の無い launchd の走査も reinstall-pending.json を処理しない" test -e "$EV/oe-vitals/reinstall-pending.json"

echo "[39] #726: 拍動が見つからない状態が窓より長く続いた統括に blind を1回だけ知らせる（sidecar を1度も書かない統括も）"
mkall a39
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1
OUT="$(runall "$((NOW - 3000))" --write-latest)"
ckf "手で --write-latest を付けた走査は blind の記録を書かない（実装SO の指摘）" test ! -e "$EV/oe-vitals/blind-since"
OUT="$(XPC=1 runall "$NOW" --write-latest)"
ck  "最初の回は知らせない" "0" "$(awk 'END{print NR}' "$WEZ_LOG")"
ckc "最初に見つからなかった時刻を残す" "$(cat "$EV/oe-vitals/blind-since")" "${LA1}|4|${NOW}"
OUT="$(XPC=1 runall "$((NOW + 1000))" --write-latest)"
ck  "窓（1800秒）より短ければ知らせない" "0" "$(awk 'END{print NR}' "$WEZ_LOG")"
OUT="$(XPC=1 runall "$((NOW + 1900))" --write-latest)"
ckc "窓より長く続いたら blind を知らせる" "$(cat "$WEZ_LOG")" "notify oe watchdog: blind · alpha-repo/名前なし"
ck  "直近2時間の走査のうち見つからなかった回数" "3" "$(jq -r '.supervisors[0].recent_misses' "$EV/oe-vitals/latest.json")"
OUT="$(XPC=1 runall "$((NOW + 2800))" --write-latest)"
ck  "blind は1回だけ" "1" "$(awk 'END{print NR}' "$WEZ_LOG")"
beat sid-a1 "$((NOW + 3600))" 30 "%21" "$ALIVE_SPID"
OUT="$(XPC=1 runall "$((NOW + 3700))" --write-latest)"
ncc "見つかれば blind の記録から外す" "$(cat "$EV/oe-vitals/blind-since")" "${LA1}|4|"

echo "[40] #726: OE_VITALS_NOTIFY=0 の走査は、seen・blind の記録・latest.json・reinstall-pending.json のどれも書かない"
mkall a40
mksup "$LA1" "$WSA" "" 4 2501 "$SA" ""
mkdir -p "$EV/oe-vitals"; echo '{"id":"x-1","written_at_epoch":1,"backlog":[]}' > "$EV/oe-vitals/reinstall-pending.json"
BEFORE="$(cd "$EV" && find . -type f | sort | xargs shasum -a 256)"
OUT="$(XPC=1 OE_VITALS_NOTIFY=0 runall "$NOW" --write-latest)"
ck  "置き場が変わらない" "$BEFORE" "$(cd "$EV" && find . -type f | sort | xargs shasum -a 256)"
ck  "知らせない" "0" "$(awk 'END{print NR}' "$WEZ_LOG")"
ckc "判定の行は出す" "$OUT" "death"

echo "[41] #726: 引数の組み合わせ・--probe"
rc=0; OUT="$(bash "$OE_VITALS" --write-latest 2>&1)" || rc=$?
ck  "--write-latest は --all と組でだけ" "2" "$rc"
rc=0; OUT="$(bash "$OE_VITALS" --install --all 2>&1)" || rc=$?
ck  "--install はほかの引数と組めない" "2" "$rc"
rc=0; OUT="$(env -i PATH=/usr/bin:/bin bash "$OE_VITALS" --probe 2>&1)" || rc=$?
ck  "--probe は終了コード0" "0" "$rc"
ck  "--probe は作りを示す文字列だけを出す" "oe-vitals all-v1" "$OUT"

echo "[42] #726: いまの seen のキーが残っている置き場で、同じ統括に二度知らせない・同じ名前のワークスペースは親のフォルダで分ける"
mkall a42
mksup "$LA1" "$ALL_BASE/ws/one/hub" "" 4 2601 "$SA" ""; mksup "$LB1" "$ALL_BASE/ws/two/hub" "" 2 2602 "$SA" ""
mkdir -p "$EV/oe-vitals"; printf 'death|%s|4|2601|%s\n' "$LA1" "$(printf '%s' "$SA" | tr -s ' ')" > "$EV/oe-vitals/seen"
OUT="$(runall "$NOW")"
ck  "seen にある death は知らせず、もう1人だけ知らせる" "1" "$(awk 'END{print NR}' "$WEZ_LOG")"
ckc "同じ名前のワークスペースは親のフォルダの名前を前に足す" "$(cat "$WEZ_LOG")" "process death · two/hub/名前なし"

echo "[43] #726: oe vitals --install は、一時ディレクトリの HOMEと偽物の launchctl でだけ job を登録し直し、2回目は何もしない"
I43="$ALL_BASE/i43"; FH43="$I43/home"; mkdir -p "$FH43/bin" "$I43/lc" "$I43/lease"
ln -s "$PROJECT_DIR/bin/oe" "$FH43/bin/oe"
printf '#!/bin/sh\nexit 0\n' > "$FH43/bin/wez"; chmod +x "$FH43/bin/wez"
inst43() { ( HOME="$FH43" OE_EVENT_DIR="$FH43/.claude/state" OE_LEASE_DIR="$I43/lease" OE_LJ_RETRY_SLEEP=0 \
             FAKE_LAUNCHCTL_STATE="$I43/lc" FAKE_LAUNCHCTL_LOG="$I43/lc.log" bash "$FH43/bin/oe" vitals --install 2>&1 ); }
rc=0; OUT="$(inst43)" || rc=$?
ck  "初めては rc 0" "0" "$rc"
ckc "初めては installed" "$OUT" "oe-vitals install: installed"
ckc "置いた plist は全員を見る走査を実行する" "$(/usr/bin/plutil -extract ProgramArguments json -o - "$FH43/Library/LaunchAgents/com.stlwolf.oe-vitals.plist")" '"vitals","--all","--write-latest"'
rc=0; OUT="$(inst43)" || rc=$?
ck  "2回目も rc 0" "0" "$rc"
ckc "2回目は unchanged" "$OUT" "oe-vitals install: unchanged"
ck  "bootstrap は1回だけ" "1" "$(grep -c '^bootstrap' "$I43/lc.log")"

echo "[44] #726: seen を書けなかった回は reinstall-pending.json を消さず、seen に知らせ済みとあれば二度は知らせない（実装SO の指摘）"
mkall a44
mksup "$LA2" "$WSA" "pages" 1 2401 "$SA" sid-a2
mkdir -p "$EV/oe-vitals/seen"
jq -cn --arg l "$LA2" --arg st "$SA" '{id:"20261208T150000-aa44", written_at_epoch:1, backlog:[{lease_id:$l, generation:1, pid:"2401", started:$st}]}' > "$EV/oe-vitals/reinstall-pending.json"
OUT="$(XPC=1 runall "$NOW" --write-latest)"
ckc "job の再登録を知らせる" "$(cat "$WEZ_LOG")" "見張りの job を登録し直した"
ckf "seen を書けなければ reinstall-pending.json を消さない" test -e "$EV/oe-vitals/reinstall-pending.json"
ckc "残したと出す" "$OUT" "reinstall-pending.json を残す"
rmdir "$EV/oe-vitals/seen"
printf '%s\n' "death|${LA2}|1|2401|$(printf '%s' "$SA" | tr -s ' ')" "reinstall|20261208T150000-aa44" > "$EV/oe-vitals/seen"
: > "$WEZ_LOG"
OUT="$(XPC=1 runall "$((NOW + 900))" --write-latest)"
ck  "seen に知らせ済みとあれば二度は知らせない" "0" "$(awk 'END{print NR}' "$WEZ_LOG")"
ckf "消し直す" test ! -e "$EV/oe-vitals/reinstall-pending.json"

echo "[45] #726: 未通知の分に入っていても、この走査で生きていると判定した binding は seen に入れず人数にも数えない（のちに落ちたら個別に知らせる・実装SO の2回目の指摘）"
mkall a45
LC1=01CCCCCCCCCCCCCCCCCCCCC001; LC2=01CCCCCCCCCCCCCCCCCCCCC002
fake_proc_add 2611 "$SA" claude ttys061 2611
mksup "$LC1" "$WSA" "" 2 2611 "$SA" sid-c1; mksup "$LC2" "$WSB" "" 1 2612 "$SA" ""
mkdir -p "$EV/oe-vitals"
jq -cn --arg a "$LC1" --arg b "$LC2" --arg st "$SA" '{id:"20261208T160000-cc45", written_at_epoch:1,
  backlog:[{lease_id:$a, generation:2, pid:"2611", started:$st}, {lease_id:$b, generation:1, pid:"2612", started:$st}]}' > "$EV/oe-vitals/reinstall-pending.json"
OUT="$(XPC=1 runall "$NOW" --write-latest)"
ckc "人数はこの走査も death と判定した1人" "$(cat "$WEZ_LOG")" "開いたまま落ちている統括 1 人（beta-repo/名前なし）"
ckc "落ちていた binding は seen に入れる" "$(cat "$EV/oe-vitals/seen")" "death|${LC2}|1|2612|"
ncc "生きていた binding は seen に入れない" "$(cat "$EV/oe-vitals/seen")" "death|${LC1}|2|2611|"
fake_proc_del 2611
: > "$WEZ_LOG"
OUT="$(XPC=1 runall "$((NOW + 900))" --write-latest)"
ckc "その binding がのちに落ちたら個別に知らせる" "$(cat "$WEZ_LOG")" "process death · alpha-repo/名前なし"

echo "[46] #726: 知らせ済み（seen に reinstall|<識別子> がある）の reinstall-pending.json が残っていても、未通知の分に使わず、落ちた binding を個別に知らせる（実装SO の3回目の指摘）"
mkall a46
LD1=01DDDDDDDDDDDDDDDDDDDDD001
mksup "$LD1" "$WSB" "" 1 2621 "$SA" ""
mkdir -p "$EV/oe-vitals"
jq -cn --arg a "$LD1" --arg st "$SA" '{id:"20261208T170000-dd46", written_at_epoch:1,
  backlog:[{lease_id:$a, generation:1, pid:"2621", started:$st}]}' > "$EV/oe-vitals/reinstall-pending.json"
printf '%s\n' "reinstall|20261208T170000-dd46" > "$EV/oe-vitals/seen"
OUT="$(XPC=1 runall "$NOW" --write-latest)"
ncc "知らせ済みなら job の再登録を二度は知らせない" "$(cat "$WEZ_LOG")" "見張りの job を登録し直した"
ckc "未通知の分に入っていた binding の death を個別に知らせる" "$(cat "$WEZ_LOG")" "process death · beta-repo/名前なし"
ckc "知らせず未通知の分にも使わないと出す" "$OUT" "知らせず未通知の分にも使わない"
ckf "消し直す（知らせ済み）" test ! -e "$EV/oe-vitals/reinstall-pending.json"

echo "[47] #507: 1人を見る走査は、wez が無くて知らせられなかったことを出す（黙って飛ばさない）"
mkfix f47; board_frontmatter "%158" "完了"; write_sidecar sup "$FRESH" 91 "%158"
OUT="$(PATH="$NOTOOLS" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS" 2>&1)"
ckc "FLAG は出る" "$OUT" "context 肥大接近"
ckc "wez が無いので知らせていないと出す" "$OUT" "知らせていない: wez が無い"
OUT="$(PATH="$NOTOOLS" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" OE_VITALS_NOTIFY=0 bash "$OE_VITALS" 2>&1)"
ncc "OE_VITALS_NOTIFY=0 なら wez の有無を言わない" "$OUT" "wez が無い"
: > "$WEZ_LOG"
OUT="$(run "$NOW" 2>&1)"
ncc "陽性対照: wez があれば言わない" "$OUT" "wez が無い"
ck  "陽性対照: wez があれば知らせる" "1" "$(awk 'END{print NR}' "$WEZ_LOG")"
OUT="$(PATH="$NOTOOLS" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS" 2>&1)"
ncc "知らせ済み（seen にある）なら wez が無くても言わない" "$OUT" "wez が無い"

echo "[48] #507: board のペインで判定する1人を見る走査は、tmux を使えないとき death を判定していないことを出す"
mkfix f48; board_frontmatter "%157" "完了"; write_sidecar sup "$STALE" 40 "%157"
OUT="$(PATH="$NOTOOLS" OE_HEARTBEAT_DIR="$SIDEDIR" OE_BOARD_FILE="$BOARD" OE_EVENT_DIR="$STATEDIR" OE_VITALS_NOW_EPOCH="$NOW" bash "$OE_VITALS" 2>&1)"
ckc "検知なしと出す（いままでどおり）" "$OUT" "検知なし"
ckc "tmux を使えないので death を判定していないと出す" "$OUT" "death は判定していない"
OUT="$(run "$NOW" 2>&1)"
ckc "陽性対照: tmux があれば同じ足場で death を出す" "$OUT" "プロセス死"
ncc "陽性対照: tmux があれば言わない" "$OUT" "death は判定していない"

echo "[49] #507: lease で判定する1人を見る走査は、tmux のサーバが分からないとき拍動を探していないことを出す"
mkall a49
mksup "$LA1" "$WSA" "" 4 2101 "$SA" sid-a1
beat sid-a1 "$FRESH" 95 "%21" "$ALIVE_SPID" "$LA1" 4
single49() { env -u TMUX "$@" OE_LEASE_DIR="$LD" OE_HEARTBEAT_DIR="$HB" OE_EVENT_DIR="$EV" \
  OE_VITALS_NOW_EPOCH="$NOW" OE_VITALS_LEASE_ID="$LA1" OE_VITALS_NOTIFY=0 bash "$OE_VITALS" 2>&1; }
OUT="$(single49 PATH="$NOTOOLS")"
ckc "拍動が見つからないと出す（いままでどおり）" "$OUT" "heartbeat が見つかりません"
ckc "tmux のサーバが分からないので context% を判定していないと出す" "$OUT" "context% は判定していない"
ncc "producer の確認へ誘導しない（原因が違う）" "$OUT" "statusLine の producer"
OUT="$(single49 PATH="$STUB_BIN:$PATH" TMUX="/tmp/fake-tmux,${ALIVE_SPID},0")"
ckc "陽性対照: tmux のサーバが分かれば同じ足場で context を出す" "$OUT" "context 肥大接近"
ncc "陽性対照: tmux のサーバが分かれば言わない" "$OUT" "context% は判定していない"

echo "[50] #506: いまの tmux サーバが起動する前に書かれた board の番号を、いまの同じ番号のペインと結び付けない"
# board の更新時刻を固定し、サーバの起動時刻を前後にずらす。%158 はいまも在る番号（stub で alive）。
BT=1782993600   # 2026-07-02T12:00:00Z
old_board() { TZ=UTC0 touch -t 202607021200.00 "$BOARD"; }
mkfix f50; board_frontmatter "%158" "完了"; write_sidecar other "$FRESH" 91 "%158"; old_board
: > "$WEZ_LOG"
rc=0; OUT="$(STUB_TMUX_START="$((BT+1))" run "$NOW" 2>&1)" || rc=$?
ck  "exit 0（observer）" "0" "$rc"
ckc "判定できないと出す" "$OUT" "判定できません（board の現統括 %158"
ckc "復帰のコマンド（oe register root）を示す" "$OUT" "oe register root"
ncc "別のペインの context% で handoff を促さない" "$OUT" "context 肥大接近"
ck  "通知しない" "0" "$(awk 'END{print NR}' "$WEZ_LOG")"
write_sidecar other "$FRESH" 12 "%158"
OUT="$(STUB_TMUX_START="$((BT+1))" run "$NOW" 2>&1)"
ncc "別のペインの拍動で健全と出さない" "$OUT" "は健全"
write_sidecar other "$FRESH" 91 "%158"
OUT="$(STUB_TMUX_START="$BT" run "$NOW" 2>&1)"
ckc "起動と同じ秒に書かれた board は、いままでどおり判定する" "$OUT" "context 肥大接近"
OUT="$(STUB_TMUX_START="$((BT-1))" run "$NOW" 2>&1)"
ckc "起動のあとに書かれた board は、いままでどおり判定する" "$OUT" "context 肥大接近"
for bad in "" "no server running"; do
  OUT="$(STUB_TMUX_START="$bad" run "$NOW" 2>&1)"
  ckc "起動時刻が引けない（[$bad]）ときは、いままでどおり判定する" "$OUT" "context 肥大接近"
done
board_frontmatter "%157" "完了"; write_sidecar sup "$STALE" 40 "%157"; old_board
OUT="$(STUB_TMUX_START="$((BT+1))" run "$NOW" 2>&1)"
ckc "同じ番号のペインが無ければ、サーバの起動の前の board でも death を出す" "$OUT" "プロセス死"
ncc "同じ番号のペインが無ければ、判定できないとは言わない" "$OUT" "判定できません"

echo "=== RESULT: pass=${PASS} fail=${FAIL} ==="
oe_test_reached_end
[[ "$FAIL" -eq 0 ]]
