#!/usr/bin/env bash
# shellcheck disable=SC2031  # lib() が lib を読む subshell は OE_LEASE_DIR などの export 済みの値を変えない
set -euo pipefail

# test_supervisor_rename.sh — 統括の名前の付け替え `oe register rename`（#727 の plan の I1-4・A1〜A4・A7・A10）
#
# 設計の正本は projects/orchestration-engine/docs/plans/2026-12-10-plan-727-supervisor-rename.md（DJ-2〜DJ-8・DJ-13 と
# 「確かめ方」節の完了の条件2）。名前の無い統括 A（ペイン %10・pid 910）と名前 beta の統括 B（ペイン %20・pid 920）を同じ
# ワークスペースに立て、A に名前を付ける。失敗の形は試験用の差し替え（OE_SUPERVISOR_RENAME_FAIL_AT・_CRASH_AT・_PAUSE_AT）で
# 作る。差し替えは、lease の置き場が既定（HOME の下）のときは効かない。
#
# 比べる写し（snap）から外すもの: 消さずに残すロックのファイル（.oe/.supervisor-rename-*.lock）。この試験の中では常駐
# （拍動・見張り）が動かないので、拍動の置き場と見張りの記録は写しに入れていない（knowledge item 01M9B4VDJJR45QXEBPFCSC5G6R）。
#
# ps・tmux・gh は偽物。HOME と state の置き場はすべて一時ディレクトリ。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
export OE_LAUNCHCTL="$PROJECT_DIR/tests/fixtures/fake-launchctl.sh"
REPO_DIR="$(cd "$PROJECT_DIR/../.." && pwd)"
BIN="$PROJECT_DIR/bin"
MERGE_PY="$REPO_DIR/canonical/skills/judgment-board-flow/merge.py"
LEDGER_PY="$REPO_DIR/canonical/skills/judgment-board-flow/ledger.py"
EXAMPLE="$REPO_DIR/canonical/skills/html-one-pager/examples/board.json"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 required"; exit 0; }
[ -x /usr/bin/lockf ] || { echo "SKIP: /usr/bin/lockf required"; exit 0; }

# TMPDIR の下に作る（macOS の mktemp -d は型を渡さないと TMPDIR を見ない。大文字と小文字を区別する作業層で回すときは、
# TMPDIR をそのボリュームに向ける）
_TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/oe-rename-test.XXXXXX")"
_TMP_DIR="$(cd -P "$_TMP_DIR" && pwd -P)"
BGPIDS=""
cleanup() { local p; for p in $BGPIDS; do kill "$p" 2>/dev/null || true; done; rm -rf "$_TMP_DIR"; }
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; cleanup; oe_test_exit' EXIT
export HOME="$_TMP_DIR/home"; mkdir -p "$HOME"
unset CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION PARENT_TMUX_PANE OE_VITALS_LEASE_ID OE_BOARD_FILE OE_HANDOFF_FILE 2>/dev/null || true
unset OE_SUPERVISOR_RENAME_FAIL_AT OE_SUPERVISOR_RENAME_CRASH_AT OE_SUPERVISOR_RENAME_PAUSE_AT OE_SUPERVISOR_RENAME_PAUSE_FILE 2>/dev/null || true

export OE_LEASE_DIR="$_TMP_DIR/lease" OE_DELEGATE_STATE_DIR="$_TMP_DIR/registry" OE_HEARTBEAT_DIR="$_TMP_DIR/heartbeat"
export OE_EVENT_DIR="$_TMP_DIR/events" OE_TRANSCRIPT_DIR="$_TMP_DIR/transcripts" OE_PANE_ISSUE_DIR="$_TMP_DIR/pane-issue"
export OE_SESSION_TITLE_DIR="$_TMP_DIR/titles"
export OE_HS_SERVER_PID=4242 TMUX="/tmp/fake-tmux,4242,0" OE_LEASE_LOCK_RETRY=100
mkdir -p "$OE_DELEGATE_STATE_DIR" "$OE_HEARTBEAT_DIR" "$OE_EVENT_DIR" "$OE_TRANSCRIPT_DIR" "$OE_PANE_ISSUE_DIR" "$OE_LEASE_DIR" "$OE_SESSION_TITLE_DIR"

# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
ST='Fri Dec  4 09:00:00 2026'
for p in 910 920 930 940 950 951; do fake_proc_add "$p" "$ST" claude "ttys${p}" "$p"; done
fake_pane_add %10 /dev/ttys910; fake_pane_add %20 /dev/ttys920; fake_pane_add %30 /dev/ttys930
fake_pane_add %40 /dev/ttys940; fake_pane_add %50 /dev/ttys950; fake_pane_add %51 /dev/ttys951

STUB="$_TMP_DIR/stub"; mkdir -p "$STUB"
cat > "$STUB/tmux" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  list-panes)
    if [[ "\$*" == *'#{pane_tty}'* ]]; then cat "$FAKE_PROC_DIR/panes"
    elif [[ "\$*" == *'#{pid}'* ]]; then awk '{print \$1" 4242"}' "$FAKE_PROC_DIR/panes"
    else awk '{print \$1}' "$FAKE_PROC_DIR/panes"; fi
    exit 0 ;;
  display-message) printf '4242\n'; exit 0 ;;
esac
exit 0
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB/gh"
chmod +x "$STUB/tmux" "$STUB/gh"
export PATH="$STUB:$PATH" OE_HANDOFF_TMUX="$STUB/tmux" GH_PRS=""

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; printf '%s\n' "$2" | head -8 | sed 's/^/      got| /'; FAIL=$((FAIL+1)); fi; }
nck() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }

lib() { ( set +e
  # shellcheck source=../lib/lease.sh
  . "$PROJECT_DIR/lib/lease.sh"; "$@" ); }
yn() { if [ -e "$1" ] || [ -L "$1" ]; then echo yes; else echo no; fi; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
# 一時ディレクトリの下のファイルだけを消す（変数が空でも、一時ディレクトリの外は消さない）
trm() {
  local f
  [ -n "$_TMP_DIR" ] || return 1
  for f in "$@"; do
    case "$f" in
      */../*) echo "  (.. を含むパスは消さない: ${f})" >&2; return 1 ;;
      "$_TMP_DIR"/?*) rm -f -- "$f" ;;
      *) echo "  (一時ディレクトリの外は消さない: ${f})" >&2; return 1 ;;
    esac
  done
}
lease_of() { lib oe_lease_find_by_session "$1" | cut -f1; }
lname() { jq -r '.supervisor_name // ""' "$OE_LEASE_DIR/$1.json"; }
lepoch() { jq -r '.epoch' "$OE_LEASE_DIR/$1.json"; }
title_of() { cat "$OE_SESSION_TITLE_DIR/$(printf '%s' "$1" | tr -c 'A-Za-z0-9' '_').json" 2>/dev/null || true; }
reg_of() { cat "$OE_DELEGATE_STATE_DIR/4242__${1#%}.json" 2>/dev/null || true; }
# 比べる写し: lease・登記の行・セッション名の要求・置き場のファイルの一覧と中身。残すロックのファイルと、merge.py next-number が
# 書く共有の番号のカウンタ（.oe/board-numbers.json）は外す（カウンタは付け替えが触らない。結果は (7) で直に比べる）。
snap() { # <置き場> <lease_id> <pane> <sid>
  jq -S . "$OE_LEASE_DIR/$2.json"
  reg_of "$3"; title_of "$4"
  ( cd "$1" && find . \( -name '.supervisor-rename-*.lock' -o -name 'board-numbers.json' \) -prune -o -print | LC_ALL=C sort | while IFS= read -r f; do
      if [ -f "$f" ]; then printf '%s %s\n' "$f" "$(shasum -a 256 "$f" | cut -d' ' -f1)"; else printf '%s/\n' "$f"; fi
    done )
}
seat() { # <path> <pane> [<代>]
  # shellcheck disable=SC2016  # backtick は席の宣言の Markdown 記法
  printf '# START HERE\n\n鮮度: 2026-12-10 / 現統括: pane `%s`（統括%s代目・2026-12-10 着任）\n' "$2" "${3:-1}" > "$1"; }
fill() { # <dir> <tag> — 移す集合のファイルと、集合の外のファイルを置く
  local d="$1" t="$2"
  printf '# handoff %s\n' "$t" > "$d/handoff.md"
  jq --arg t "$t" '.title = ("判断ボード " + $t)' "$EXAMPLE" > "$d/board.json"
  printf '{"id":"01M9%021d%s","at":"2026-12-01T00:00:00Z","type":"published","url":"https://claude.ai/artifact/%s","version":"v1","open":[],"added":[],"held":[]}\n' 0 "$(printf '%s' "$t" | tr '[:lower:]' '[:upper:]')" "$t" > "$d/board-ledger.jsonl"
  printf '{"merged":"%s"}\n' "$t" > "$d/board-merged.json"
  printf '{"q":"%s"}\n' "$t" > "$d/question-cockpit-1.json"
  printf '{"map":"%s"}\n' "$t" > "$d/map-1.json"
  printf '<html>%s</html>\n' "$t" > "$d/page-board.html"
  printf 'brief %s\n' "$t" > "$d/brief-1.md"
  printf 'bak %s\n' "$t" > "$d/board.json.bak-1"
}
new_ws() { # <dir>
  mkdir -p "$1/.oe"
  git -C "$1" init -q
  git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m 'chore: init'
}
OWNED="START-HERE-cockpit-succession.md board-ledger.jsonl board-merged.json board.json handoff.md map-1.json page-board.html question-cockpit-1.json"

as_a() { CLAUDE_PID=910 CLAUDE_CODE_SESSION_ID=sid-a TMUX_PANE=%10 "$@"; }
as_b() { CLAUDE_PID=920 CLAUDE_CODE_SESSION_ID=sid-b TMUX_PANE=%20 "$@"; }
as_c() { CLAUDE_PID=930 CLAUDE_CODE_SESSION_ID=sid-c TMUX_PANE=%30 "$@"; }
as_d() { CLAUDE_PID=940 CLAUDE_CODE_SESSION_ID=sid-d TMUX_PANE=%40 "$@"; }
rn() { # <as_X> <ws> <新しい名前> <席の宣言> [追加の引数...] — 付け替えを打ち、RC と OUT に結果を入れる
  local who="$1" w="$2" n="$3" b="$4"; shift 4
  RC=0; OUT="$("$who" bash "$BIN/oe-register" rename --name "$n" --board "$b" -w "$w" "$@" 2>&1)" || RC=$?
}

echo "=== (1) 前置き: 名前の無い統括 A と、名前 beta の統括 B を同じワークスペースに立てる ==="
WS="$_TMP_DIR/ws"; new_ws "$WS"
rc=0; as_a bash "$BIN/oe-register" root --label cockpit -w "$WS" >/dev/null 2>&1 || rc=$?
ck  "A（名前なし）が席を取る" "0" "$rc"
rc=0; as_b bash "$BIN/oe-register" root --name beta -w "$WS" >/dev/null 2>&1 || rc=$?
ck  "B（beta）が席を取る" "0" "$rc"
LA="$(lease_of sid-a)"; LB="$(lease_of sid-b)"
BD="$WS/.oe/supervisors/beta"; mkdir -p "$BD"
A_BOARD="$WS/.oe/START-HERE-cockpit-succession.md"
seat "$A_BOARD" %10 3; seat "$BD/START-HERE.md" %20
fill "$WS/.oe" a; fill "$BD" b
printf '{"next":5}\n' > "$WS/.oe/board-numbers.json"
ck  "A の lease は名前なし" "" "$(lname "$LA")"

echo "=== (2) --dry-run は確かめた結果と移す一覧を出し、何も書かない ==="
S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
rn as_a "$WS" alpha "$A_BOARD" --dry-run
ck  "dry-run: exit 0" "0" "$RC"
ckc "dry-run: 付け替えられると出す" "$OUT" "確かめた結果: 付け替えられます（lease ${LA}・名前なし から alpha へ）"
for f in $OWNED; do ckc "dry-run: 移す一覧に ${f}" "$OUT" "  ${f}"; done
nck "dry-run: 集合の外のファイルは移さない（brief）" "$OUT" "  brief-1.md"
nck "dry-run: 写しは移さない（.bak）" "$OUT" "  board.json.bak-1"
ck  "dry-run: 何も書かない" "$S0" "$(snap "$WS/.oe" "$LA" %10 sid-a)"
ck  "dry-run: 記録を置かない" "no" "$(yn "$WS/.oe/.supervisor-rename-$LA.json")"

echo "=== (3) 断る条件（DJ-4）: どれも何も書かずに止まる ==="
refuse() { # <説明> <期待する文> — 直前の rn が exit 1 で、写しが変わらないこと
  ck  "断る: $1（exit 1）" "1" "$RC"
  ckc "断る: $1（理由）" "$OUT" "$2"
  ck  "断る: $1（何も書かない）" "$S0" "$(snap "$WS/.oe" "$LA" %10 sid-a)"
}
RC=0; OUT="$(as_a bash "$BIN/oe-register" rename --name Alpha --board "$A_BOARD" -w "$WS" 2>&1)" || RC=$?
ck  "断る: 名前の形が違えば exit 2" "2" "$RC"
RC=0; OUT="$(as_a bash "$BIN/oe-register" rename --name alpha -w "$WS" 2>&1)" || RC=$?
ck  "断る: --board が無ければ exit 2" "2" "$RC"
rn as_a "$WS" beta "$A_BOARD";                 refuse "同じワークスペースの開いた統括が使っている名前" "同じワークスペースの開いた統括の lease（${LB}）が使っています"
rn as_b "$WS" beta "$BD/START-HERE.md";         ck "断る: いまの名前と同じ（exit 1）" "1" "$RC"; ckc "断る: いまの名前と同じ（理由）" "$OUT" "統括の名前はもう「beta」です"
rn as_a "$WS" alpha "$BD/START-HERE.md";        refuse "席の宣言が元の置き場の直下に無い" "いまの名前の置き場（${WS}/.oe）の直下にありません"
ln -s "$A_BOARD" "$WS/.oe/START-HERE-link.md"; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
rn as_a "$WS" alpha "$WS/.oe/START-HERE-link.md"; refuse "席の宣言が symlink" "通常のファイルではありません"
trm "$WS/.oe/START-HERE-link.md"; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
cp "$A_BOARD" "$_TMP_DIR/seat.keep"; seat "$A_BOARD" %30 3; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
rn as_a "$WS" alpha "$A_BOARD";                 refuse "席の宣言の現統括が自分のペインでない" "「現統括」の行が自分のペイン（%10）を指していません"
cp "$_TMP_DIR/seat.keep" "$A_BOARD"; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
rn as_a "$_TMP_DIR" alpha "$A_BOARD";           refuse "ワークスペースが lease のものと違う" "この付け替えの workspace（${_TMP_DIR}）と違います"
RC=0; OUT="$(CLAUDE_PID=910 CLAUDE_CODE_SESSION_ID=sid-a TMUX_PANE=%20 bash "$BIN/oe-register" rename --name alpha --board "$A_BOARD" -w "$WS" 2>&1)" || RC=$?
refuse "TMUX_PANE がほかの生きたペインを指す" "自分のペイン（%20）のフォアグラウンドのプロセスが自分（pid 910）ではありません"
RC=0; OUT="$(CLAUDE_CODE_SESSION_ID=sid-a TMUX_PANE=%10 bash "$BIN/oe-register" rename --name alpha --board "$A_BOARD" -w "$WS" 2>&1)" || RC=$?
refuse "CLAUDE_PID が無い" "自分のプロセスが分かりません（CLAUDE_PID が無い）"
RC=0; OUT="$(OE_LEASE_ID="$LA" CLAUDE_PID=930 CLAUDE_CODE_SESSION_ID=sid-x TMUX_PANE=%30 bash "$BIN/oe-register" rename --name alpha --board "$A_BOARD" -w "$WS" 2>&1)" || RC=$?
refuse "受け継いだ OE_LEASE_ID の lease の binding が自分でない" "の binding（pid 910）が自分のプロセス（pid 930）ではありません"
mkdir -p "$WS/.oe/supervisors/alpha"; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
rn as_a "$WS" alpha "$A_BOARD";                 refuse "新しい名前のフォルダがもうある" "のフォルダ（${WS}/.oe/supervisors/alpha）がもうあります"
rmdir "$WS/.oe/supervisors/alpha"; : > "$WS/.oe/board.json.renamed-to-alpha"; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
rn as_a "$WS" alpha "$A_BOARD";                 refuse "元のファイルの名前を変えた先がもうある" "board.json.renamed-to-alpha）がもうあります"
trm "$WS/.oe/board.json.renamed-to-alpha"; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
# 有効な退任の申告（自分の lease）
lib oe_lease_declare_retire "$LA" 910 "$ST" "$WS/.oe/handoff.md" >/dev/null 2>&1; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
rn as_a "$WS" alpha "$A_BOARD";                 refuse "自分の generation に有効な退任の申告がある（交代の途中）" "有効な退任の申告があります（交代の途中）"
lib oe_lease_clear_retire "$LA" 910 "$ST" >/dev/null 2>&1; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
# 移すファイルを、ほかの統括の有効な退任の申告が指している
lib oe_lease_declare_retire "$LB" 920 "$ST" "$WS/.oe/handoff.md" >/dev/null 2>&1
rn as_a "$WS" alpha "$A_BOARD";                 refuse "移すファイルをほかの統括の退任の申告が指す" "ほかの統括の lease（${LB}）の退任の申告が指しています"
lib oe_lease_clear_retire "$LB" 920 "$ST" >/dev/null 2>&1; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"
# 同じワークスペースに、ほかの名前の無い開いた統括の lease（閉じ忘れ）がある
LX="01AAAAAAAAAAAAAAAAAAAAAAAA"
jq --arg l "$LX" '.lease_id = $l | .generations |= map(.session_ids = [] | .binding = null)' "$OE_LEASE_DIR/$LA.json" > "$OE_LEASE_DIR/$LX.json"
rn as_a "$WS" alpha "$A_BOARD";                 refuse "ほかの名前の無い開いた統括の lease がある" "ほかの名前の無い開いた統括の lease（${LX}）があります"
ckc "断る: 閉じ忘れなら oe lease close を案内する" "$OUT" "oe lease close ${LX}"
trm "$OE_LEASE_DIR/$LX.json"; S0="$(snap "$WS/.oe" "$LA" %10 sid-a)"

echo "=== (4) A に名前 alpha を付ける ==="
ep0="$(lepoch "$LA")"; BS0="$(snap "$BD" "$LB" %20 sid-b)"
declare -a H0; i=0; for f in $OWNED; do H0[i]="$(sha "$WS/.oe/$f")"; i=$((i+1)); done
rn as_a "$WS" alpha "$A_BOARD"
ck  "付け替え: exit 0" "0" "$RC"
ckc "付け替え: 名前を付けたと出す" "$OUT" "統括の名前を「alpha」にしました（lease ${LA}・もとは 名前なし）"
ck  "lease の名前が alpha" "alpha" "$(lname "$LA")"
ck  "lease の epoch が1つ増える" "$((ep0 + 1))" "$(lepoch "$LA")"
AD="$WS/.oe/supervisors/alpha"
i=0; for f in $OWNED; do
  ck "移した ${f} の中身が元と同じ" "${H0[$i]}" "$(sha "$AD/$f" 2>/dev/null || echo missing)"
  ck "元の ${f} は閉じた名前に変わる" "no:yes" "$(yn "$WS/.oe/$f"):$(yn "$WS/.oe/$f.renamed-to-alpha")"
  i=$((i+1))
done
ck  "集合の外のファイルは残る（brief・写し・番号のカウンタ）" "yes:yes:yes" "$(yn "$WS/.oe/brief-1.md"):$(yn "$WS/.oe/board.json.bak-1"):$(yn "$WS/.oe/board-numbers.json")"
ck  "集合の外のファイルは新しい置き場へ移らない" "no:no" "$(yn "$AD/brief-1.md"):$(yn "$AD/board.json.bak-1")"
ck  "閉じた印の新しい名前" "alpha" "$(jq -r '.new_name' "$WS/.oe/.renamed-to")"
ck  "閉じた印の lease" "$LA" "$(jq -r '.lease_id' "$WS/.oe/.renamed-to")"
# shellcheck disable=SC2086  # OWNED は名前を空白で並べたもの
ck  "閉じた印に閉じた名前の一覧" "$(printf '%s\n' $OWNED | LC_ALL=C sort | tr '\n' ' ')" "$(jq -r '.closed[]' "$WS/.oe/.renamed-to" | LC_ALL=C sort | tr '\n' ' ')"
ck  "付け替えの記録は消える" "no" "$(yn "$WS/.oe/.supervisor-rename-$LA.json")"
ck  "作業用のフォルダは残らない" "0" "$(find "$WS/.oe" -maxdepth 1 -name '.supervisor-rename-*.d' | grep -c . || true)"
ck  "回ごとの印は新しい置き場に残らない" "no" "$(yn "$AD/.supervisor-rename-op")"
ck  "セッション名の要求の ID は名前つき" "$LA:1:alpha" "$(title_of sid-a | jq -r '.request_id')"
ck  "セッション名は代つき" "cockpit ws alpha gen3" "$(title_of sid-a | jq -r '.name')"
ck  "登記の label は cockpit alpha" "cockpit alpha" "$(reg_of %10 | jq -r '.label')"
ck  "登記のほかの項目は変えない（親なし・workspace）" ":$WS" "$(reg_of %10 | jq -r '"\(.parent_pane):\(.workspace)"')"
ckc "新しい席の宣言のパスを出す" "$OUT" "席の宣言: ${AD}/START-HERE-cockpit-succession.md"
ckc "次にやることに合わせ直しを出す" "$OUT" "merge ${WS} --header alpha"
ckc "最初の公開は latest-url の URL へ出すと出す" "$OUT" "merge.py latest-url の URL へ出す"
ck  "B の lease・登記・要求・作業層は変わらない" "$BS0" "$(snap "$BD" "$LB" %20 sid-b)"
ckc "B の置き場は変わらない（beta の文書がある）" "$(find "$BD" -type f | LC_ALL=C sort)" "$BD/board.json"

echo "=== (5) 付け替えのあと ==="
rc=0; o="$(as_a bash "$BIN/oe-register" root -w "$WS" 2>&1)" || rc=$?
ck  "名前を省いた root の打ち直しは通る" "0" "$rc"
ck  "root の打ち直しは名前を消さない" "alpha" "$(lname "$LA")"
ck  "root の打ち直しは代つきの要求を代なしで上書きしない" "cockpit ws alpha gen3" "$(title_of sid-a | jq -r '.name')"
rn as_a "$WS" alpha "$AD/START-HERE-cockpit-succession.md"
ck  "同じ名前への付け替えは止まる" "1" "$RC"
rn as_b "$WS" alpha "$BD/START-HERE.md"
ck  "ほかの統括は alpha を使えない" "1" "$RC"
RC=0; OUT="$(CLAUDE_PID=950 CLAUDE_CODE_SESSION_ID=sid-e TMUX_PANE=%50 bash "$BIN/oe-register" root --label cockpit -w "$WS" 2>&1)" || RC=$?
ck  "名前の無い置き場を閉じたワークスペースでは、名前の無い統括を新しく立てられない" "1" "$RC"

# --- 失敗と落ちる形は、別のワークスペースの名前の無い統括 C（ペイン %30・pid 930）で作る ---
W2="$_TMP_DIR/ws2"; new_ws "$W2"
rc=0; as_c bash "$BIN/oe-register" root --label cockpit -w "$W2" >/dev/null 2>&1 || rc=$?
ck  "(6) 前置き: C（名前なし）が席を取る" "0" "$rc"
LC="$(lease_of sid-c)"
C_BOARD="$W2/.oe/START-HERE-cockpit-succession.md"; seat "$C_BOARD" %30; fill "$W2/.oe" c
CJ="$W2/.oe/.supervisor-rename-$LC.json"

echo "=== (6) 境の前で失敗したら、この回が作ったものを消して、もとの名前のまま止まる ==="
S2="$(snap "$W2/.oe" "$LC" %30 sid-c)"
for at in 2 3c 3 4 4m 5 6; do
  RC=0; OUT="$(OE_SUPERVISOR_RENAME_FAIL_AT="$at" as_c bash "$BIN/oe-register" rename --name gamma --board "$C_BOARD" -w "$W2" 2>&1)" || RC=$?
  ck  "失敗 ${at}: exit 1" "1" "$RC"
  ckc "失敗 ${at}: もとの名前のままと出す" "$OUT" "名前はもとの「名前なし」のままです"
  ck  "失敗 ${at}: lease・登記・要求・作業層が前の写しと同じ" "$S2" "$(snap "$W2/.oe" "$LC" %30 sid-c)"
done
ck  "失敗のあと .oe/supervisors/ は作らない（前に無かった）" "no" "$(yn "$W2/.oe/supervisors")"

echo "=== (7) 境の前で落ちた形: 打ち直しは戻して止まり、ほかの verb は止まる ==="
N0="$(python3 "$MERGE_PY" next-number "$W2" 2>/dev/null | grep -oE '[0-9]+' | head -1)"
U0="$(python3 "$MERGE_PY" latest-url "$W2" 2>/dev/null | cut -f1-3)"
ck  "前置き: latest-url は C の台帳の URL・版・時刻" "https://claude.ai/artifact/c	v1	2026-12-01T00:00:00Z" "$U0"
for at in 2 3w 3c 3 4 5; do
  RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT="$at" as_c bash "$BIN/oe-register" rename --name gamma --board "$C_BOARD" -w "$W2" 2>&1)" || RC=$?
  ck  "落ちる ${at}: SIGKILL で終わる" "137" "$RC"
  ck  "落ちる ${at}: 記録が残る" "yes" "$(yn "$CJ")"
  if [ "$at" = 4 ]; then
    # (iii)〜(vi): ほかの verb（記録を直に置く形は I1-3 の試験にある。ここでは付け替えが書いた記録で見る）
    st="$(lib oe_rename_state "$W2" "$LC")"
    ck  "落ちる 4: 状態は stopped（recover が読む状態）" "stopped" "${st%%$'\037'*}"
    rc=0; o="$(as_c bash "$BIN/oe-handoff" prepare -w "$W2" 2>&1)" || rc=$?
    ck  "落ちる 4: prepare は止まる" "1" "$rc"; ckc "落ちる 4: prepare の文" "$o" "（名前なし から gamma へ）が途中で止まっています"
    rc=0; o="$(as_c bash "$BIN/oe-register" root -w "$W2" 2>&1)" || rc=$?
    ck  "落ちる 4: oe register root は止まる" "1" "$rc"
    rc=0; o="$(as_c bash "$BIN/oe-lease" close "$LC" 2>&1)" || rc=$?
    ck  "落ちる 4: oe-lease close は止まる" "13" "$rc"
    rc=0; o="$(python3 "$LEDGER_PY" add "$W2/.oe/board-ledger.jsonl" asked --data '{"keys":["k9"],"from":"t","file":"q.json","stops":false,"route":"board"}' 2>&1)" || rc=$?
    ck  "落ちる 4: 元の置き場の台帳への ledger.py は止まる" "2" "$rc"
    rc=0; o="$(python3 "$MERGE_PY" merge "$W2" --header '' 2>&1)" || rc=$?
    ck  "落ちる 4: merge.py merge は止まる" "1" "$rc"; ckc "落ちる 4: merge.py の文に打ち直すコマンド" "$o" "oe register rename --name gamma --board"
    rc=0; o="$(python3 "$MERGE_PY" next-number "$W2" 2>&1)" || rc=$?
    ck  "落ちる 4: next-number は止まらず、前の続きの番号を返す" "0:$((N0 + 1))" "$rc:$(printf '%s' "$o" | grep -oE '[0-9]+' | head -1)"
    rc=0; o="$(python3 "$MERGE_PY" latest-url "$W2" 2>&1)" || rc=$?
    ck  "落ちる 4: latest-url は止まらず、前と同じ URL・版・時刻を返す（台帳のパスはどちらの置き場でもよい）" "0:$U0" "$rc:$(printf '%s' "$o" | cut -f1-3)"
  fi
  rn as_c "$W2" gamma "$C_BOARD"
  ck  "落ちる ${at}: 打ち直しは exit 1" "1" "$RC"
  ckc "落ちる ${at}: もとの名前に戻したと出す" "$OUT" "途中で止まっていたので、もとの名前に戻しました"
  ck  "落ちる ${at}: 戻したあとが前の写しと同じ" "$S2" "$(snap "$W2/.oe" "$LC" %30 sid-c)"
done
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=4 as_c bash "$BIN/oe-register" rename --name gamma --board "$C_BOARD" -w "$W2" 2>&1)" || RC=$?
rn as_c "$W2" delta "$C_BOARD"
ck  "別の名前の打ち直しも戻して止まる" "1:yes" "$RC:$(printf '%s' "$OUT" | grep -qF 'もとの名前に戻しました' && echo yes || echo no)"
ck  "別の名前の打ち直しのあとも前の写しと同じ" "$S2" "$(snap "$W2/.oe" "$LC" %30 sid-c)"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=4 as_c bash "$BIN/oe-register" rename --name gamma --board "$C_BOARD" -w "$W2" 2>&1)" || RC=$?
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=rb as_c bash "$BIN/oe-register" rename --name gamma --board "$C_BOARD" -w "$W2" 2>&1)" || RC=$?
ck  "戻し方の途中で落ちる: SIGKILL" "137" "$RC"
rn as_c "$W2" gamma "$C_BOARD"
ck  "戻し方の途中で落ちたあとも、打ち直しが戻す" "1" "$RC"
ck  "戻し方の途中で落ちたあとも、前の写しと同じ" "$S2" "$(snap "$W2/.oe" "$LC" %30 sid-c)"

echo "=== (8) 境のあとで落ちた形: 打ち直しは残りを終える ==="
cur="" ; n=0
for at in 6 7 8p 8l 8 9 10 11; do
  n=$((n+1)); nm="g${n}"
  if [ -z "$cur" ]; then b="$C_BOARD"; else b="$W2/.oe/supervisors/$cur/START-HERE-cockpit-succession.md"; fi
  RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT="$at" as_c bash "$BIN/oe-register" rename --name "$nm" --board "$b" -w "$W2" 2>&1)" || RC=$?
  ck  "落ちる ${at}: SIGKILL で終わる" "137" "$RC"
  ck  "落ちる ${at}: lease はもう新しい名前" "$nm" "$(lname "$LC")"
  if [ "$at" = 10 ]; then
    ck  "落ちる 10: 記録は段 closed で残る" "closed" "$(jq -r '.phase' "$CJ")"
    rc=0; o="$(as_c bash "$BIN/oe-register" root -w "$W2" 2>&1)" || rc=$?
    ck  "落ちる 10: oe register root は診断を出して続く" "0" "$rc"
    ckc "落ちる 10: root の診断" "$o" "表示の反映（セッション名と登記の label）が済んでいません"
    ck  "落ちる 10: root は記録を消さない" "yes" "$(yn "$CJ")"
    rc=0; o="$(as_c bash "$BIN/oe-handoff" prepare -w "$W2" --out "$_TMP_DIR/h10.md" 2>&1)" || rc=$?
    nck "落ちる 10: prepare は付け替えで止まらない" "$o" "prepare は何も書いていません"
    lib oe_lease_clear_retire "$LC" 930 "$ST" >/dev/null 2>&1 || true
  fi
  if [ "$at" = 11 ]; then
    ck  "落ちる 11: 記録はもう無い" "no" "$(yn "$CJ")"
    cur="$nm"; continue
  fi
  if [ "$at" = 7 ]; then
    rn as_c "$W2" zz "$b"
    ckc "落ちる 7: 別の名前の打ち直しは前の付け替えを終えたと出す" "$OUT" "名前は ${nm} になりました（前の付け替えの続きを終えました）。さらに zz へ変えるなら"
  else
    rn as_c "$W2" "$nm" "$b"
  fi
  ck  "落ちる ${at}: 打ち直しは exit 0" "0" "$RC"
  ck  "落ちる ${at}: 打ち直しのあと記録は無い" "no" "$(yn "$CJ")"
  ck  "落ちる ${at}: 新しい置き場に席の宣言がある" "yes" "$(yn "$W2/.oe/supervisors/$nm/START-HERE-cockpit-succession.md")"
  ck  "落ちる ${at}: 要求の ID は新しい名前" "$LC:1:$nm" "$(title_of sid-c | jq -r '.request_id')"
  ck  "落ちる ${at}: 登記の label は新しい名前" "cockpit $nm" "$(reg_of %30 | jq -r '.label')"
  cur="$nm"
done
ck  "名前の無い置き場は g1 への付け替えで閉じた" "g1" "$(jq -r '.new_name' "$W2/.oe/.renamed-to")"
prev=g1
for k in 2 3 4 5 6 7 8; do
  ck "g${prev#g} の置き場は g${k} への付け替えで閉じた" "g${k}" "$(jq -r '.new_name // ""' "$W2/.oe/supervisors/$prev/.renamed-to" 2>/dev/null)"
  left="$(for f in $OWNED; do if [ -e "$W2/.oe/supervisors/$prev/$f" ]; then echo "$f"; fi; done)"
  ck "g${prev#g} の置き場に閉じていない集合のファイルは残らない" "" "$left"
  prev="g${k}"
done

# --- ここから: 走っている形・ロック・合わせ直し・閉じる形は、別のワークスペースの名前の無い統括 D（ペイン %40・pid 940）と、
#     名前 kappa の統括 K（ペイン %50・pid 950）で作る。背景で走らせる付け替えは env から起こす（$! が付け替えの bash そのものに
#     なり、SIGKILL が当たる。関数を背景で呼ぶと $! はサブシェルになり、付け替えの bash に当たらない） ---
for p in 941 952; do fake_proc_add "$p" "$ST" claude "ttys${p}" "$p"; done
fake_pane_add %41 /dev/ttys941; fake_pane_add %52 /dev/ttys952
as_k() { CLAUDE_PID=950 CLAUDE_CODE_SESSION_ID=sid-k TMUX_PANE=%50 "$@"; }
DENV=(env CLAUDE_PID=940 CLAUDE_CODE_SESSION_ID=sid-d TMUX_PANE=%40)
W3="$_TMP_DIR/ws3"; new_ws "$W3"
rc=0; as_d bash "$BIN/oe-register" root --label cockpit -w "$W3" >/dev/null 2>&1 || rc=$?
ck  "前置き: D（名前なし）が席を取る" "0" "$rc"
rc=0; as_k bash "$BIN/oe-register" root --name kappa -w "$W3" >/dev/null 2>&1 || rc=$?
ck  "前置き: K（kappa）が席を取る" "0" "$rc"
LD="$(lease_of sid-d)"; LK="$(lease_of sid-k)"
KD="$W3/.oe/supervisors/kappa"; mkdir -p "$KD"
CK="$(jq -r '.sections[0].cards[0].key' "$EXAMPLE")"
board_data() { # <ファイル> <key の前置き> <Q の番号> — 見本から問い1枚のデータを作る（test_multi_supervisor.sh と同じ形）
  jq --arg p "$2" --arg q "$3" '.sections = [ (.sections[0] | .cards = [ .cards[0] | .key = ($p + .key) | .tag = $q ]) ]' "$EXAMPLE" > "$1"; }
asked() { python3 "$LEDGER_PY" add "$1" asked --data "{\"keys\":[\"$2\"],\"from\":\"test\",\"file\":\"q.json\",\"stops\":false,\"route\":\"board\"}" >/dev/null 2>&1; }
fill "$W3/.oe" d; board_data "$W3/.oe/board.json" i801_ Q1
fill "$KD" k; board_data "$KD/board.json" sup_kappa_ Q2
printf '{"id":"01M9%021dK","at":"2026-12-02T00:00:00Z","type":"published","url":"https://claude.ai/artifact/k","version":"v1","open":[],"added":[],"held":[]}\n' 0 > "$KD/board-ledger.jsonl"
ck  "前置き: D の台帳に問いを書ける" "0" "$(asked "$W3/.oe/board-ledger.jsonl" "i801_$CK"; echo $?)"
ck  "前置き: K の台帳に問いを書ける" "0" "$(asked "$KD/board-ledger.jsonl" "sup_kappa_$CK"; echo $?)"
seat "$W3/.oe/START-HERE-cockpit-succession.md" %40; seat "$KD/START-HERE.md" %50
DJ="$W3/.oe/.supervisor-rename-$LD.json"
DCUR=""   # D のいまの名前（空は名前なし）
dplace() { if [ -z "$DCUR" ]; then echo "$W3/.oe"; else echo "$W3/.oe/supervisors/$DCUR"; fi; }
dboard() { echo "$(dplace)/START-HERE-cockpit-succession.md"; }
dsnap() { snap "$W3/.oe" "$LD" %40 sid-d; }
PF="$_TMP_DIR/pause"
bg_paused() { # [--pg] <点> <出力のファイル> <コマンド...> — 止める点まで背景で走らせ、着くまで待つ（BG に pid。--pg は新しいプロセスグループ）
  local pg=0 at of
  if [ "$1" = --pg ]; then pg=1; shift; fi
  at="$1"; of="$2"; shift 2
  trm "$PF" "$PF".at.* || true
  if [ "$pg" -eq 1 ]; then
    OE_SUPERVISOR_RENAME_PAUSE_AT="$at" OE_SUPERVISOR_RENAME_PAUSE_FILE="$PF" \
      python3 -c 'import os,sys; os.setpgid(0, 0); os.execvp(sys.argv[1], sys.argv[1:])' "$@" > "$of" 2>&1 &
  else
    OE_SUPERVISOR_RENAME_PAUSE_AT="$at" OE_SUPERVISOR_RENAME_PAUSE_FILE="$PF" "$@" > "$of" 2>&1 &
  fi
  BG=$!; BGPIDS="$BGPIDS $BG"
  for _ in $(seq 1 300); do [ -e "$PF.at.$at" ] && return 0; sleep 0.05; done
  echo "  (止める点 ${at} に着かなかった)"; return 1
}
release() { : > "$PF"; }
wait_rc() { WRC=0; wait "$1" 2>/dev/null || WRC=$?; }   # いまのシェルで待つ（$(...) の中では親の背景のジョブを待てない）
alive() { if kill -0 "$1" 2>/dev/null; then echo running; else echo finished; fi; }
jfree() { local r=0; bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_free "$2" "$3"' _ "$PROJECT_DIR" "$W3" "$LD" 2>/dev/null || r=$?; echo "$r"; }
wait_jfree() { for _ in $(seq 1 100); do [ "$(jfree)" = 0 ] && return 0; sleep 0.05; done; return 1; }
st_of_d() { lib oe_rename_state "$W3" "$LD" | cut -d $'\037' -f1; }
wdirs() { find "$W3/.oe" -maxdepth 1 -name ".supervisor-rename-$LD-*.d" | grep -c . || true; }

echo "=== (9) 退任の申告と付け替えの順（名前の無い置き場は、ほかの統括の申告も指せる） ==="
S9="$(dsnap)"
bg_paused 1 "$_TMP_DIR/r9a.out" "${DENV[@]}" bash "$BIN/oe-register" rename --name f1 --board "$(dboard)" -w "$W3" || true
R=$BG
rc=0; lib oe_lease_declare_retire "$LK" 950 "$ST" "$W3/.oe/handoff.md" >/dev/null 2>&1 || rc=$?
ck  "記録を置く前なら、K は D の移すファイルを指す退任の申告を書ける" "0" "$rc"
release
wait_rc "$R"; ck  "付け替えは、記録を置いたあとに申告を見つけて止まる（exit 1）" "1" "$WRC"
ckc "付け替えの文: ほかの統括の申告" "$(cat "$_TMP_DIR/r9a.out")" "ほかの統括の lease（${LK}）の退任の申告が指しています"
lib oe_lease_clear_retire "$LK" 950 "$ST" >/dev/null 2>&1 || true
ck  "止まったあとは前の写しと同じ" "$S9" "$(dsnap)"
bg_paused 2 "$_TMP_DIR/r9b.out" "${DENV[@]}" bash "$BIN/oe-register" rename --name f1 --board "$(dboard)" -w "$W3" || true
R=$BG
rc=0; lib oe_lease_declare_retire "$LK" 950 "$ST" "$W3/.oe/handoff.md" >/dev/null 2>&1 || rc=$?
ck  "記録を置いたあとは、移すファイルを指す申告は断られる（14）" "14" "$rc"
printf '{"map":77}\n' > "$W3/.oe/map-77.json"
rc=0; lib oe_lease_declare_retire "$LK" 950 "$ST" "$W3/.oe/map-77.json" >/dev/null 2>&1 || rc=$?
ck  "記録を置いたあとに作られた、集合の名前のファイルを指す申告も断られる（14）" "14" "$rc"
release
wait_rc "$R"; ck  "記録を置いたあとに元が増えたので、付け替えは戻して止まる（exit 1）" "1" "$WRC"
ckc "付け替えの文: 元が増えた" "$(cat "$_TMP_DIR/r9b.out")" "写すあいだに元が増えたか書き換わりました（増えた: map-77.json"
trm "$W3/.oe/map-77.json"
ck  "増えたファイルを外すと、前の写しと同じ" "$S9" "$(dsnap)"

echo "=== (10) 走っている付け替えと、ほかの書き手 ==="
bg_paused 3 "$_TMP_DIR/r10a.out" "${DENV[@]}" bash "$BIN/oe-register" rename --name d1 --board "$(dboard)" -w "$W3" || true
R=$BG
rn as_d "$W3" d1 "$(dboard)"
ck  "2本目の付け替えは止まる（exit 1）" "1" "$RC"
ckc "2本目は1本目が走っていると出す" "$OUT" "統括の名前の付け替えが走っています（lease ${LD}・付け替えのプロセス pid ${R}）"
ck  "2本目は記録を書き換えない（記録の pid は1本目）" "$R" "$(jq -r '.pid' "$DJ")"
rn as_d "$W3" d1 "$(dboard)" --dry-run
ck  "1本目が記録の横のロックを持つあいだも、--dry-run はロックを待たずに状態を出して終える（exit 0）" "0" "$RC"
ckc "--dry-run は走っていると出す" "$OUT" "統括の名前の付け替えが走っています（lease ${LD}・付け替えのプロセス pid ${R}）"
ck  "--dry-run は記録を書き換えない（記録の pid は1本目）" "$R" "$(jq -r '.pid' "$DJ")"
release
wait_rc "$R"; ck  "1本目は止まった点から続けて終える" "0" "$WRC"
DCUR=d1
ck  "D の名前は d1" "d1" "$(lname "$LD")"

S10="$(dsnap)"
bg_paused 5 "$_TMP_DIR/r10b.out" "${DENV[@]}" bash "$BIN/oe-register" rename --name d2 --board "$(dboard)" -w "$W3" || true
R=$BG
ck  "止まっているあいだ、記録の横のロックはほかのプロセスから取れない" "75" "$(jfree)"
kill -9 "$R" 2>/dev/null || true; wait "$R" 2>/dev/null || true
wait_jfree || true
ck  "付け替えの bash を SIGKILL すると、記録の横のロックは外れる" "0" "$(jfree)"
ck  "落ちたあとの状態は stopped" "stopped" "$(st_of_d)"
release; rn as_d "$W3" d2 "$(dboard)"
ck  "SIGKILL のあとの打ち直しは戻す（exit 1）" "1" "$RC"
ck  "戻したあとは前の写しと同じ" "$S10" "$(dsnap)"

echo "  -- 手順6で lease を書く mv を止めて、付け替えの bash だけを落とす --"
bg_paused lease-mv "$_TMP_DIR/r10c.out" "${DENV[@]}" bash "$BIN/oe-register" rename --name d3 --board "$(dboard)" -w "$W3" || true
R=$BG
kill -9 "$R" 2>/dev/null || true; wait "$R" 2>/dev/null || true
sleep 0.2
ck  "mv の子が生きているあいだ、記録の横のロックは残る" "75" "$(jfree)"
rc=0; lib oe_lease_bind "$LD" "$(lepoch "$LD")" 941 "$ST" claude >/dev/null 2>&1 || rc=$?
ck  "そのあいだ binding の張り替えは、付け替えが走っているので書かない（13）" "13" "$rc"
ck  "そのあいだ状態は running" "running" "$(st_of_d)"
ck  "lease の名前はまだ d1" "d1" "$(lname "$LD")"
release; wait_jfree || true
ck  "mv が終わると、lease は新しい名前" "d3" "$(lname "$LD")"
ck  "mv が終わると、記録の横のロックは外れる" "0" "$(jfree)"
rn as_d "$W3" d3 "$(dboard)"
ck  "打ち直しは手順7から終える（exit 0）" "0:no" "$RC:$(yn "$DJ")"
DCUR=d3
ck  "新しい置き場に回ごとの印は残らない" "no" "$(yn "$(dplace)/.supervisor-rename-op")"

echo "  -- ほかの書き手の mv を止めて、その書き手を落としたあとの付け替え --"
# shellcheck disable=SC2016  # 中の $ は bash -c に渡すスクリプトのもの
bg_paused lease-mv "$_TMP_DIR/r10d.out" bash -c '. "$1/lib/lease.sh"; oe_lease_register_session "$2" sid-d9 940 "$3"' _ "$PROJECT_DIR" "$LD" "$ST" || true
R=$BG
kill -9 "$R" 2>/dev/null || true; wait "$R" 2>/dev/null || true
ck  "ほかの書き手の一時ファイルが残っている" "1" "$(find "$OE_LEASE_DIR" -name "$LD.json.tmp.*" | grep -c . || true)"
rn as_d "$W3" d4 "$(dboard)"
ck  "付け替えは、落ちた書き手の lease のロックを引き取って進む（exit 0）" "0" "$RC"
ck  "付け替えが一時ファイルを消した" "0" "$(find "$OE_LEASE_DIR" -name "$LD.json.tmp.*" | grep -c . || true)"
release; sleep 0.5
ck  "残った mv が動いても、lease は新しい名前のまま" "d4" "$(lname "$LD")"
nck "残った mv は、登録しようとした session を書かない" "$(cat "$OE_LEASE_DIR/$LD.json")" "sid-d9"
DCUR=d4

echo "  -- oe register root が名前を読んだ直後に付け替えを打つ --"
bg_paused root-name "$_TMP_DIR/r10e.out" "${DENV[@]}" bash "$BIN/oe-register" root -w "$W3" || true
R=$BG
S10="$(dsnap)"
rn as_d "$W3" d5 "$(dboard)"
ck  "付け替えは記録の横のロックを取れずに止まる（exit 1）" "1" "$RC"
ckc "付け替えは、記録がまだ無いので、ほかの処理（root など）がロックを持っていると出す（実装SO の3回目の指摘）" "$OUT" "の付け替えの記録の横のロックを、ほかの処理が持っています"
ck  "付け替えは何も書かない" "$S10" "$(dsnap)"
release
wait_rc "$R"; ck  "root は終える" "0" "$WRC"
ck  "root のあとも名前は d4" "d4" "$(lname "$LD")"

echo "  -- 段 closed の記録があるときに、root が要求を比べた直後で付け替えを打ち直す --"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=10 as_d bash "$BIN/oe-register" rename --name d5 --board "$(dboard)" -w "$W3" 2>&1)" || RC=$?
ck  "前置き: 手順10の表示の反映のあとで落とす（段 closed・代つきの要求はもうある）" "137:closed:$LD:1:d5|cockpit ws3 d5 gen1" "$RC:$(jq -r '.phase' "$DJ"):$(title_of sid-d | jq -r '"\(.request_id)|\(.name)"')"
DCUR=d5
bg_paused root-request "$_TMP_DIR/r10f.out" "${DENV[@]}" bash "$BIN/oe-register" root -w "$W3" || true
R=$BG
rn as_d "$W3" d5 "$(dboard)"
ck  "打ち直しは記録の横のロックを取れずに止まる（exit 1）" "1" "$RC"
ckc "打ち直しは走っていると出す" "$OUT" "統括の名前の付け替えが走っています"
release
wait_rc "$R"; ck  "root は終える" "0" "$WRC"
ck  "root は代つきの要求を代の無い名前で上書きしない（DJ-7）" "$LD:1:d5|cockpit ws3 d5 gen1" "$(title_of sid-d | jq -r '"\(.request_id)|\(.name)"')"
ck  "root は記録を消さない" "yes" "$(yn "$DJ")"
rn as_d "$W3" d5 "$(dboard)"
ck  "root のあとの打ち直しは記録を消して終える" "0:no" "$RC:$(yn "$DJ")"
ck  "打ち直しのあとも、代つきの要求のまま" "$LD:1:d5|cockpit ws3 d5 gen1" "$(title_of sid-d | jq -r '"\(.request_id)|\(.name)"')"
echo "  -- 段 closed で表示の反映がまだのとき（手順9のあとで落ちた）に root を打つ --"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=9 as_d bash "$BIN/oe-register" rename --name d5b --board "$(dboard)" -w "$W3" 2>&1)" || RC=$?
ck  "前置き: 手順9のあとで落とす（段 closed・要求はまだ前の名前）" "137:closed:$LD:1:d5" "$RC:$(jq -r '.phase' "$DJ"):$(title_of sid-d | jq -r '.request_id')"
DCUR=d5b
rc=0; o="$(as_d bash "$BIN/oe-register" root -w "$W3" 2>&1)" || rc=$?
ck  "root は診断を出して続く" "0" "$rc"
ck  "root は新しい形の ID の要求がまだ無いので、代の無い名前で書く（DJ-7）" "$LD:1:d5b|cockpit ws3 d5b" "$(title_of sid-d | jq -r '"\(.request_id)|\(.name)"')"
rn as_d "$W3" d5b "$(dboard)"
ck  "打ち直しは代つきの名前に書き直し、記録を消して終える" "0:no:$LD:1:d5b|cockpit ws3 d5b gen1" "$RC:$(yn "$DJ"):$(title_of sid-d | jq -r '"\(.request_id)|\(.name)"')"

echo "=== (11) 付け替えをプロセスグループごと SIGKILL した形 ==="
S11="$(dsnap)"
bg_paused --pg 4 "$_TMP_DIR/r11a.out" "${DENV[@]}" bash "$BIN/oe-register" rename --name d6 --board "$(dboard)" -w "$W3" || true
G=$BG
ck  "前置き: 作業用のフォルダ（名前に nonce）がある" "1" "$(wdirs)"
kill -9 -- "-$G" 2>/dev/null || true; wait "$G" 2>/dev/null || true
wait_jfree || true
release
rn as_d "$W3" d6 "$(dboard)"
ck  "手順4でグループごと落ちたあと: 打ち直しは戻す（exit 1）" "1" "$RC"
ck  "手順4でグループごと落ちたあと: 作業用のフォルダは残らない" "0" "$(wdirs)"
ck  "手順4でグループごと落ちたあと: 前の写しと同じ" "$S11" "$(dsnap)"
bg_paused --pg 8 "$_TMP_DIR/r11b.out" "${DENV[@]}" bash "$BIN/oe-register" rename --name d6 --board "$(dboard)" -w "$W3" || true
G=$BG
kill -9 -- "-$G" 2>/dev/null || true; wait "$G" 2>/dev/null || true
wait_jfree || true
release
rn as_d "$W3" d6 "$(dboard)"
ck  "手順8でグループごと落ちたあと: 打ち直しは終える（exit 0）" "0:no" "$RC:$(yn "$DJ")"
DCUR=d6
ck  "手順8でグループごと落ちたあと: 写し直しの一時ファイルは残らない" "0" "$(find "$(dplace)" -name '.supervisor-rename-tmp-*' | grep -c . || true)"

echo "=== (12) 付け替えが 2〜9 にいるあいだ、合わせ直し・番号・URL・台帳はロックを待つ ==="
bg_paused 5 "$_TMP_DIR/r12a.out" "${DENV[@]}" bash "$BIN/oe-register" rename --name d7 --board "$(dboard)" -w "$W3" || true
R=$BG
python3 "$MERGE_PY" merge "$W3" --header kappa > "$_TMP_DIR/m12.out" 2>&1 & M=$!; BGPIDS="$BGPIDS $M"
python3 "$MERGE_PY" next-number "$W3" > "$_TMP_DIR/n12.out" 2>&1 & N=$!; BGPIDS="$BGPIDS $N"
python3 "$MERGE_PY" latest-url "$W3" > "$_TMP_DIR/u12.out" 2>&1 & U=$!; BGPIDS="$BGPIDS $U"
python3 "$LEDGER_PY" add "$KD/board-ledger.jsonl" asked --data '{"keys":["sup_kappa_x"],"from":"t","file":"q.json","stops":false,"route":"board"}' > "$_TMP_DIR/l12.out" 2>&1 & L=$!; BGPIDS="$BGPIDS $L"
sleep 1
ck  "merge.py merge は待っている" "running" "$(alive "$M")"
ck  "next-number は待っている" "running" "$(alive "$N")"
ck  "latest-url は待っている" "running" "$(alive "$U")"
ck  "ほかの統括の台帳への ledger.py も待っている" "running" "$(alive "$L")"
release
wait_rc "$R"; ck  "付け替えは終える" "0" "$WRC"
DCUR=d7
wait_rc "$M"; ck  "merge.py merge は付け替えのあとに読んで終える" "0" "$WRC"
ck  "合わせたデータのタブは d7 と kappa" "sd7,skappa" "$(jq -r '[.tabs[].key] | sort | join(",")' "$KD/board-merged.json")"
wait_rc "$N"; ck  "next-number は終える" "0" "$WRC"
wait_rc "$U"; ck  "latest-url は終える（K の URL）" "0:https://claude.ai/artifact/k" "$WRC:$(cut -f1 "$_TMP_DIR/u12.out")"
wait_rc "$L"; ck  "ledger.py は終える" "0" "$WRC"
echo "  -- 合わせ直しがデータを読んだところで止まっているあいだに付け替えを打つ --"
trm "$PF" "$PF.at"
OE_BOARD_MERGE_PAUSE_AFTER_READ="$PF" python3 "$MERGE_PY" merge "$W3" --header kappa > "$_TMP_DIR/m12b.out" 2>&1 & M=$!; BGPIDS="$BGPIDS $M"
for _ in $(seq 1 200); do [ -e "$PF.at" ] && break; sleep 0.05; done
"${DENV[@]}" bash "$BIN/oe-register" rename --name d8 --board "$(dboard)" -w "$W3" > "$_TMP_DIR/r12b.out" 2>&1 & R=$!; BGPIDS="$BGPIDS $R"
sleep 1
ck  "付け替えは判断ボードの書き込みのロックを待つ" "running" "$(alive "$R")"
ck  "付け替えはまだ名前を変えていない" "d7" "$(lname "$LD")"
release
wait_rc "$M"; ck  "合わせ直しは終える" "0" "$WRC"
ck  "合わせたデータは付け替えの前の置き場から作る（d7 と kappa）" "sd7,skappa" "$(jq -r '[.tabs[].key] | sort | join(",")' "$KD/board-merged.json")"
wait_rc "$R"; ck  "付け替えはそのあと終える" "0" "$WRC"
DCUR=d8

echo "=== (13) 境のあとの手順8（元のファイルを閉じる）の形 ==="
crash6() { # <新しい名前> — 手順6のあとで落とす（lease は新しい名前・段 copying）。OLDP と NEWP に元と新しい置き場
  local b; b="$(dboard)"
  RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=6 as_d bash "$BIN/oe-register" rename --name "$1" --board "$b" -w "$W3" 2>&1)" || RC=$?
  OLDP="$(dplace)"; DCUR="$1"; NEWP="$(dplace)"; }
crash_at() { # <点> <新しい名前>
  local b; b="$(dboard)"
  RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT="$1" as_d bash "$BIN/oe-register" rename --name "$2" --board "$b" -w "$W3" 2>&1)" || RC=$?
  OLDP="$(dplace)"; DCUR="$2"; NEWP="$(dplace)"; }
again() { rn as_d "$W3" "$DCUR" "$OLDP/START-HERE-cockpit-succession.md"; }
crash6 e1; printf 'more\n' >> "$OLDP/board-ledger.jsonl"; H="$(sha "$OLDP/board-ledger.jsonl")"
again
ck  "元だけが変わった: 写し直して閉じる（exit 0）" "0" "$RC"
ck  "元だけが変わった: 新しい置き場は元の中身" "$H" "$(sha "$NEWP/board-ledger.jsonl")"
ck  "元だけが変わった: 閉じた名前も元の中身" "$H" "$(sha "$OLDP/board-ledger.jsonl.renamed-to-e1")"
crash6 e2; HO="$(sha "$OLDP/board-ledger.jsonl")"; printf 'new\n' >> "$NEWP/board-ledger.jsonl"; H="$(sha "$NEWP/board-ledger.jsonl")"
again
ck  "新しい置き場だけが変わった: 元を閉じる（exit 0）" "0" "$RC"
ck  "新しい置き場だけが変わった: 新しい置き場の中身を残す" "$H" "$(sha "$NEWP/board-ledger.jsonl")"
ck  "新しい置き場だけが変わった: 閉じた名前は元の中身" "$HO" "$(sha "$OLDP/board-ledger.jsonl.renamed-to-e2")"
crash6 e2c; F1="$(jq -r '.files[0]' "$DJ")"; HO="$(sha "$OLDP/$F1")"; printf 'new\n' >> "$NEWP/$F1"; H="$(sha "$NEWP/$F1")"
OE_SUPERVISOR_RENAME_CRASH_AT=8l again
ck  "新しい置き場だけが変わり、元を閉じる途中（link と unlink のあいだ）で落ちた: 元と閉じた名前が同じファイル" "137:yes" "$RC:$(if [ "$OLDP/$F1" -ef "$OLDP/$F1.renamed-to-e2c" ]; then echo yes; else echo no; fi)"
again
ck  "打ち直すと、元が記録のハッシュのままなので閉じて終える（exit 0・記録は無い・Copilot の指摘）" "0:no:no" "$RC:$(yn "$DJ"):$(yn "$OLDP/$F1")"
ck  "新しい置き場の中身を残す" "$H" "$(sha "$NEWP/$F1")"
ck  "閉じた名前は元の中身" "$HO" "$(sha "$OLDP/$F1.renamed-to-e2c")"
crash6 e3; printf 'o\n' >> "$OLDP/board-ledger.jsonl"; printf 'n\n' >> "$NEWP/board-ledger.jsonl"
again
ck  "両方が変わった: 止まる（exit 1・段 committed）" "1:committed" "$RC:$(jq -r '.phase' "$DJ")"
ckc "両方が変わった: 名前は付け替えたと出す" "$OUT" "名前は「e3」になりました（lease を書き換えた）"
ckc "両方が変わった: diff を打つコマンドを出す" "$OUT" "diff '$OLDP/board-ledger.jsonl' '$NEWP/board-ledger.jsonl'"
rc=0; o="$(python3 "$MERGE_PY" merge "$W3" --header kappa 2>&1)" || rc=$?
ck  "両方が変わった: ほかの統括の合わせ直しも止まる" "1" "$rc"
ckc "両方が変わった: 合わせ直しの文に打ち直すコマンドを出す" "$o" "oe register rename --name e3 --board"
cp "$NEWP/board-ledger.jsonl" "$OLDP/board-ledger.jsonl"
again
ck  "両方が変わった: 手で同じにして打ち直すと終える" "0:no" "$RC:$(yn "$DJ")"
crash6 e4; trm "$NEWP/map-1.json"
again
ck  "新しい置き場のファイルが無い: 止まる" "1" "$RC"
ckc "新しい置き場のファイルが無い: 写すコマンドを出す" "$OUT" "map-1.json: 新しい置き場のファイルがありません"
cp -p "$OLDP/map-1.json" "$NEWP/map-1.json"; again
ck  "新しい置き場のファイルが無い: 写してから打ち直すと終える" "0" "$RC"
crash6 e5; printf '{"map":9}\n' > "$OLDP/map-9.json"; H="$(sha "$OLDP/map-9.json")"
again
ck  "記録に無いファイル（境のあとに作られた）: 写して閉じる" "0:$H:yes" "$RC:$(sha "$NEWP/map-9.json" 2>/dev/null || echo missing):$(yn "$OLDP/map-9.json.renamed-to-e5")"
crash_at 8l e6
ck  "前置き: 手順8で元と閉じた名前をつないだあと、元を消す前に落とす" "137" "$RC"
lnk="$(for f in $(jq -r '.files[]' "$DJ"); do if [ -e "$OLDP/$f" ] && [ "$OLDP/$f" -ef "$OLDP/$f.renamed-to-e6" ]; then echo "$f"; fi; done)"
ck  "落ちたあと: 元と閉じた名前が同じファイルのものが1つある" "1" "$(printf '%s' "$lnk" | grep -c . || true)"
again
ck  "落ちたあと: 打ち直しは元の名前を消して終える" "0:no" "$RC:$(yn "$OLDP/$lnk")"
crash_at 8p e7
ck  "前置き: 手順8で1つ目を閉じたあとに落とす" "137" "$RC"
cl="$(for f in $(jq -r '.files[]' "$DJ"); do if [ ! -e "$OLDP/$f" ] && [ -e "$OLDP/$f.renamed-to-e7" ]; then echo "$f"; fi; done | head -1)"
cp -p "$NEWP/$cl" "$OLDP/$cl"; HC="$(sha "$OLDP/$cl.renamed-to-e7")"
again
ck  "閉じたあとに元を作り直した: 止まる" "1" "$RC"
ckc "閉じたあとに元を作り直した: 上書きせずに止まったと出す" "$OUT" "上書きせずに止まりました"
ck  "閉じたあとに元を作り直した: 閉じた名前は変わらない" "$HC" "$(sha "$OLDP/$cl.renamed-to-e7")"
trm "$OLDP/$cl"; again
ck  "作り直したファイルを片づけて打ち直すと終える" "0" "$RC"
crash_at 8p e8
cl="$(for f in $(jq -r '.files[]' "$DJ"); do if [ ! -e "$OLDP/$f" ] && [ -e "$OLDP/$f.renamed-to-e8" ]; then echo "$f"; fi; done | head -1)"
mv "$NEWP/$cl" "$_TMP_DIR/keep.$cl"
again
ck  "閉じたあとに新しい置き場のファイルを消した: 元が無くても止まる" "1" "$RC"
ckc "閉じたあとに新しい置き場のファイルを消した: 理由" "$OUT" "${cl}: 新しい置き場のファイルがありません"
mv "$_TMP_DIR/keep.$cl" "$NEWP/$cl"; again
ck  "新しい置き場へ戻してから打ち直すと終える" "0" "$RC"
crash6 e9; printf 'o9\n' >> "$OLDP/board-ledger.jsonl"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=8c as_d bash "$BIN/oe-register" rename --name e9 --board "$OLDP/START-HERE-cockpit-succession.md" -w "$W3" 2>&1)" || RC=$?
ck  "手順8の写し直しの途中で落ちる" "137" "$RC"
ck  "写し直しの一時ファイルが残っている" "1" "$(find "$NEWP" -name '.supervisor-rename-tmp-*' | grep -c . || true)"
again
ck  "写し直しの途中のあと: 打ち直しは一時ファイルを消して終える" "0:0" "$RC:$(find "$NEWP" -name '.supervisor-rename-tmp-*' | grep -c . || true)"
ck  "写し直しの途中のあと: 新しい置き場は元の中身" "$(sha "$OLDP/board-ledger.jsonl.renamed-to-e9")" "$(sha "$NEWP/board-ledger.jsonl")"

echo "=== (14) 運用の目安: 集合が50件ほどの置き場で、手順2〜9 が5秒を下回る ==="
for k in $(seq 10 59); do printf '{"m":%s}\n' "$k" > "$(dplace)/map-$k.json"; done
trm "$_TMP_DIR/times" || true
RC=0; OUT="$(OE_SUPERVISOR_RENAME_TIMES="$_TMP_DIR/times" as_d bash "$BIN/oe-register" rename --name g50 --board "$(dboard)" -w "$W3" 2>&1)" || RC=$?
DCUR=g50
ck  "50件ほどの付け替えも終える" "0" "$RC"
el="$(awk '$1=="2"{a=$2} $1=="9"{b=$2} END{if (a!="" && b!="") printf "%.2f", b-a; else print "x"}' "$_TMP_DIR/times" 2>/dev/null || echo x)"
echo "  (手順2〜9 にかかった秒: ${el})"
ck  "手順2〜9 が5秒を下回る" "yes" "$(awk -v e="$el" 'BEGIN{print (e!="x" && e+0 < 5) ? "yes" : "no"}')"

echo "=== (15) 生きた子と、子に伝える1行（DJ-13） ==="
CL="$(lib oe_lease_create delegation "#801" "$W3" "$LD" 2>/dev/null)"
rc=0; lib oe_lease_bind "$CL" "$(lepoch "$CL")" 951 "$ST" claude >/dev/null 2>&1 || rc=$?
ck  "前置き: D を親に持つ子の lease を pid 951 に結ぶ" "0" "$rc"
# shellcheck source=../lib/delegate-registry.sh
( . "$PROJECT_DIR/lib/delegate-registry.sh"; oe_reg_record %51 "#801" "$W3" %40; oe_reg_record %52 "#802" "$W3" %40 ) >/dev/null 2>&1 || true
rn as_d "$W3" h1 "$(dboard)"
DCUR=h1
ck  "子がいても付け替える" "0" "$RC"
ckc "この lease を親に持つ子を出す" "$OUT" "lease ${CL}（#801）"
ckc "登記にだけこのペインの下にいる子を出す" "$OUT" "%52（#802）"
nck "lease のある子を、登記にだけいる子に重ねて出さない" "$OUT" "%51（#801）"
ckc "子に伝える1行の案を出す" "$OUT" "統括の名前が h1 になった。oe tree の root は cockpit h1 と出る。宛先のペインは変わらない"
ck  "子の lease の親は変わらない" "$LD" "$(jq -r '.parent_lease_id' "$OE_LEASE_DIR/$CL.json")"
ck  "子の登記の親は変わらない" "%40" "$(reg_of %52 | jq -r '.parent_pane')"

echo "=== (16) ロックの部品と、付け替えの経路 ==="
# shellcheck disable=SC2016  # 中の $ は bash -c に渡すスクリプトのもの
probe='. "$1/lib/supervisor-dir.sh"; if [ "$4" = sub ]; then x="$(oe_rename_jlock_hold "$2" "$3" 0)"; else oe_rename_jlock_hold "$2" "$3" 0; fi; r=0; bash -c ". \"\$1/lib/supervisor-dir.sh\"; oe_rename_jlock_free \"\$2\" \"\$3\"" _ "$1" "$2" "$3" 7>&- || r=$?; echo "$r"'
ck  "ロックを取る処理をいまのシェルで呼べば、ほかのプロセスは取れない（75）" "75" "$(bash -c "$probe" _ "$PROJECT_DIR" "$W3" "$LD" now 2>/dev/null)"
ck  "陽性対照: \$(...) の中で呼ぶ誤りでは、ロックがすぐ外れ、この試験はそれを見つける（0）" "0" "$(bash -c "$probe" _ "$PROJECT_DIR" "$W3" "$LD" sub 2>/dev/null)"
S16="$(dsnap)"
RC=0; OUT="$(OE_SUPERVISOR_LOCKF=/nonexistent/lockf as_d bash "$BIN/oe-register" rename --name h2 --board "$(dboard)" -w "$W3" 2>&1)" || RC=$?
ck  "lockf が無ければ止まる（exit 1）" "1" "$RC"
ckc "lockf が無いと理由を出す" "$OUT" "ロックの道具（/nonexistent/lockf）がありません"
nck "lockf が無いのを「走っている」と言わない" "$OUT" "走っています"
ck  "lockf が無いときは何も書かない" "$S16" "$(dsnap)"
LF="$W3/.oe/.supervisor-rename-$LD.lock"; mv "$LF" "$_TMP_DIR/lf.keep"; mkdir "$LF"
rn as_d "$W3" h2 "$(dboard)"
ck  "ロックのファイルを開けなければ止まる（exit 1）" "1" "$RC"
ckc "ロックのファイルを開けないと理由を出す" "$OUT" "付け替えの記録の横のロックを取れません"
nck "開けないのを「走っている」と言わない" "$OUT" "走っています"
rmdir "$LF"; mv "$_TMP_DIR/lf.keep" "$LF"
ck  "ロックのファイルを開けないときは何も書かない" "$S16" "$(dsnap)"
paths="$PROJECT_DIR/lib/supervisor-rename.sh $PROJECT_DIR/lib/supervisor_rename_files.py"
# shellcheck disable=SC2086  # paths は2つのパスを並べたもの
ck  "付け替えの経路に nohup・setsid・disown が無い" "0" "$(grep -nE '\b(nohup|setsid|disown)\b' $paths | grep -vcE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
# shellcheck disable=SC2086
ck  "付け替えの経路に背景で起こす & が無い" "0" "$(grep -nE '[^&|>]&[[:space:]]*($|;|\))' $paths | grep -vcE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"

echo "=== (17) 記録の書き込みの途中で落ちた形（一時ファイルだけが残る） ==="
printf '{"lease_id":' > "$DJ.tmp.1.1"
ck  "一時ファイルだけでは、記録は置かれていない（状態 none）" "none" "$(st_of_d)"
rc=0; o="$(as_d bash "$BIN/oe-register" root -w "$W3" 2>&1)" || rc=$?
ck  "一時ファイルだけでは、root は止まらない" "0" "$rc"
rc=0; o="$(python3 "$MERGE_PY" merge "$W3" --header kappa 2>&1)" || rc=$?
ck  "一時ファイルだけでは、合わせ直しは止まらない" "0" "$rc"
rn as_d "$W3" h2 "$(dboard)"
DCUR=h2
ck  "一時ファイルが残っていても付け替えられる" "0" "$RC"
trm "$DJ.tmp.1.1"

echo "=== (18) 名前のロックの中で確かめたあと、移す前に、同じ名前のフォルダを作られた形 ==="
S18="$(dsnap)"
bg_paused 4n "$_TMP_DIR/r18.out" "${DENV[@]}" bash "$BIN/oe-register" rename --name h3 --board "$(dboard)" -w "$W3" || true
R=$BG
mkdir -p "$W3/.oe/supervisors/h3"; printf 'theirs\n' > "$W3/.oe/supervisors/h3/board.json"; H="$(sha "$W3/.oe/supervisors/h3/board.json")"
release
wait_rc "$R"; ck  "移せずに戻して止まる（exit 1）" "1" "$WRC"
ck  "そのフォルダのファイルは1バイトも変わらない" "$H" "$(sha "$W3/.oe/supervisors/h3/board.json")"
ck  "そのフォルダの中に入れ子のフォルダを作らない" "./board.json" "$(cd "$W3/.oe/supervisors/h3" && find . -mindepth 1 | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
ck  "名前は h2 のまま" "h2" "$(lname "$LD")"
trm "$W3/.oe/supervisors/h3/board.json"; rmdir "$W3/.oe/supervisors/h3"
ck  "そのフォルダを外すと、前の写しと同じ" "$S18" "$(dsnap)"

echo "=== (19) 大文字と小文字の違う綴りの台帳 ==="
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=4 as_d bash "$BIN/oe-register" rename --name h4 --board "$(dboard)" -w "$W3" 2>&1)" || RC=$?
ck  "前置き: 手順4で落とす" "137" "$RC"
up="$(dplace)/BOARD-LEDGER.JSONL"
if [ -e "$up" ]; then cs=no; else cs=yes; fi   # 区別しない作業層では、別の綴りが同じファイルを指す
rc=0; o="$(python3 "$LEDGER_PY" add "$up" asked --data '{"keys":["i801_z"],"from":"t","file":"q.json","stops":false,"route":"board"}' 2>&1)" || rc=$?
if [ "$cs" = no ]; then
  ck  "大文字と小文字を区別しない作業層: 別の綴りの台帳への ledger.py も止まる" "2" "$rc"
else
  ck  "大文字と小文字を区別する作業層: 別の綴りの（まだ無い）台帳への ledger.py も、置き場が同じなので止まる" "2" "$rc"
  ck  "大文字と小文字を区別する作業層: 別の綴りの台帳を作らない" "no" "$(yn "$up")"
fi
rc=0; o="$(python3 "$LEDGER_PY" add "$KD/board-ledger.jsonl" asked --data '{"keys":["sup_kappa_y"],"from":"t","file":"q.json","stops":false,"route":"board"}' 2>&1)" || rc=$?
ck  "ほかの統括の付け替えの途中でも、K の台帳への ledger.py は止まらない" "0" "$rc"
rn as_d "$W3" h4 "$(dboard)"
ck  "打ち直しは戻す（exit 1）" "1" "$RC"

echo "=== (20) 名前が . で始まるファイルへの書き込み ==="
LF="$W3/.oe/.supervisor-rename-$LD.lock"
rc=0; o="$(as_d bash "$BIN/oe-handoff" prepare -w "$W3" --out "$LF" 2>&1)" || rc=$?
ck  "prepare --out <記録の横のロックのファイル> は止まる" "yes" "$([ "$rc" -ne 0 ] && echo yes || echo no)"
rc=0; o="$(python3 "$MERGE_PY" merge "$W3" --header kappa --out "$LF" 2>&1)" || rc=$?
ck  "merge.py --out <記録の横のロックのファイル> は止まる（exit 2）" "2" "$rc"
ck  "ロックのファイルは空のまま" "no" "$(if [ -s "$LF" ]; then echo yes; else echo no; fi)"

echo "=== (21) 別のペインで復帰してから打ち直す ==="
S21="$(dsnap | grep '^\./' || true)"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=4 as_d bash "$BIN/oe-register" rename --name h5 --board "$(dboard)" -w "$W3" 2>&1)" || RC=$?
ck  "前置き: 手順4で落とす" "137" "$RC"
fake_proc_del 940
rc=0; lib oe_lease_bind "$LD" "$(lepoch "$LD")" 941 "$ST" claude >/dev/null 2>&1 || rc=$?
ck  "落ちた付け替えの記録があっても、binding は別のプロセスに張り替えられる（recover の張り替えと同じ）" "0" "$rc"
RC=0; OUT="$(CLAUDE_PID=941 CLAUDE_CODE_SESSION_ID=sid-d TMUX_PANE=%41 bash "$BIN/oe-register" rename --name h5 --board "$(dboard)" -w "$W3" 2>&1)" || RC=$?
ck  "別のペインの打ち直しは戻す（席の宣言の現統括の行は見ない）" "1" "$RC"
ckc "別のペインの打ち直しの文" "$OUT" "もとの名前に戻しました"
ck  "binding は新しいプロセス" "941" "$(jq -r '.current_generation as $g | .generations[] | select(.generation==$g) | .binding.pid' "$OE_LEASE_DIR/$LD.json")"
ck  "置き場のファイルは前の写しと同じ（binding は意図どおりに変わる）" "$S21" "$(dsnap | grep '^\./' || true)"
ck  "名前は h2 のまま" "h2" "$(lname "$LD")"

echo "=== (22) 戻したあと、元の名前のまま合わせ直しが通る ==="
rc=0; o="$(python3 "$MERGE_PY" merge "$W3" --header kappa 2>&1)" || rc=$?
ck  "戻したあとの合わせ直しは通る" "0" "$rc"
ck  "合わせたデータのタブは h2 と kappa" "sh2,skappa" "$(jq -r '[.tabs[].key] | sort | join(",")' "$KD/board-merged.json")"

echo "=== (23) 統括の名前が gen2 の形: 名前の無いころの要求を、代の無い新しい名前と取り違えない（DJ-7） ==="
# 名前の無い統括 G（2代目）の要求の名前は cockpit ws23 gen2 で、名前 gen2 の代の無い名前と全文で同じになる。
# 付け替えの記録が残っているあいだの root は、名前を見ずに古い形の ID を書き直す。
fake_proc_add 960 "$ST" claude ttys960 960; fake_pane_add %60 /dev/ttys960
as_g() { CLAUDE_PID=960 CLAUDE_CODE_SESSION_ID=sid-g TMUX_PANE=%60 "$@"; }
st_lib() { ( set +e
  # shellcheck source=../lib/session-title.sh
  . "$PROJECT_DIR/lib/session-title.sh"; "$@" ); }
W23="$_TMP_DIR/ws23"; new_ws "$W23"
rc=0; as_g bash "$BIN/oe-register" root --label cockpit -w "$W23" >/dev/null 2>&1 || rc=$?
ck  "前置き: G（名前なし）が席を取る" "0" "$rc"
LG="$(lease_of sid-g)"
G_BOARD="$W23/.oe/START-HERE-cockpit-succession.md"; seat "$G_BOARD" %60 2
st_lib oe_session_title_request sid-g "$LG:1" "cockpit ws23 gen2" >/dev/null 2>&1 || true
ck  "前置き: 名前の無いころの要求（古い形の ID）" "$LG:1|cockpit ws23 gen2" "$(title_of sid-g | jq -r '"\(.request_id)|\(.name)"')"
rc=0; st_lib oe_session_title_has_request sid-g "$LG:1:gen2" "cockpit ws23 gen2 gen2" "cockpit ws23 gen2" >/dev/null 2>&1 || rc=$?
ck  "前置き: 名前だけで比べると、古い要求を新しい名前の要求と取り違える（記録が無いときの判定）" "0" "$rc"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=9 as_g bash "$BIN/oe-register" rename --name gen2 --board "$G_BOARD" -w "$W23" 2>&1)" || RC=$?
GJ="$W23/.oe/.supervisor-rename-$LG.json"
ck  "前置き: 手順9のあとで落とす（段 closed・要求はまだ古い形の ID）" "137:closed:$LG:1" "$RC:$(jq -r '.phase' "$GJ"):$(title_of sid-g | jq -r '.request_id')"
rc=0; o="$(as_g bash "$BIN/oe-register" root -w "$W23" 2>&1)" || rc=$?
ck  "root は診断を出して続く" "0" "$rc"
ck  "root は古い形の ID の要求を、名前を見ずに新しい形の ID で書き直す" "$LG:1:gen2|cockpit ws23 gen2" "$(title_of sid-g | jq -r '"\(.request_id)|\(.name)"')"
rn as_g "$W23" gen2 "$W23/.oe/supervisors/gen2/START-HERE-cockpit-succession.md"
ck  "打ち直しは代つきの名前に書き直し、記録を消して終える" "0:no:$LG:1:gen2|cockpit ws23 gen2 gen2" "$RC:$(yn "$GJ"):$(title_of sid-g | jq -r '"\(.request_id)|\(.name)"')"

echo "=== (24) 名前のある統括の古い名前と付け替えの途中の名前（DJ-5）・同じ名前への同時の付け替え・落ちた記録への2つの打ち直し ==="
fake_proc_add 961 "$ST" claude ttys961 961; fake_pane_add %61 /dev/ttys961
as_h() { CLAUDE_PID=961 CLAUDE_CODE_SESSION_ID=sid-h TMUX_PANE=%61 "$@"; }
GENV=(env CLAUDE_PID=960 CLAUDE_CODE_SESSION_ID=sid-g TMUX_PANE=%60)
rn as_g "$W23" gen3 "$W23/.oe/supervisors/gen2/START-HERE-cockpit-succession.md"
ck  "前置き: 名前のある統括 G を gen2 から gen3 へ付け替える" "0:gen3" "$RC:$(lname "$LG")"
ck  "古い名前のフォルダは閉じた印とともに残る" "yes:yes" "$(yn "$W23/.oe/supervisors/gen2"):$(yn "$W23/.oe/supervisors/gen2/.renamed-to")"
fake_proc_add 962 "$ST" claude ttys962 962; fake_pane_add %62 /dev/ttys962
as_i() { CLAUDE_PID=962 CLAUDE_CODE_SESSION_ID=sid-i TMUX_PANE=%62 "$@"; }
rc=0; as_i bash "$BIN/oe-register" root --name iota -w "$W23" >/dev/null 2>&1 || rc=$?
ck  "前置き: 同じワークスペースに名前 iota の統括 I が席を取る" "0" "$rc"
LI="$(lease_of sid-i)"; mkdir -p "$W23/.oe/supervisors/iota"; seat "$W23/.oe/supervisors/iota/START-HERE.md" %62
nl24="$(find "$OE_LEASE_DIR" -maxdepth 1 -name '*.json' | grep -c .)"
rc=0; o="$(as_h bash "$BIN/oe-register" root --name gen2 -w "$W23" 2>&1)" || rc=$?
ck  "古い名前の root は止まる（exit 1）" "1" "$rc"
ck  "古い名前であることと付け替えた先を出し、フォルダを片づける案内を出さない" "1:1:0" "$(printf '%s' "$o" | grep -c '古い名前'):$(printf '%s' "$o" | grep -c 'gen3'):$(printf '%s' "$o" | grep -c '片づけてから' || true)"
ck  "古い名前の root は lease を作らず、登記も書かない" "$nl24|" "$(find "$OE_LEASE_DIR" -maxdepth 1 -name '*.json' | grep -c .)|$(reg_of %61)"
echo "  -- 付け替えの途中（手順5で止めた）の名前 --"
bg_paused 5 "$_TMP_DIR/r24.out" "${GENV[@]}" bash "$BIN/oe-register" rename --name gen4 --board "$W23/.oe/supervisors/gen3/START-HERE-cockpit-succession.md" -w "$W23" || true
R=$BG
rc=0; o="$(as_h bash "$BIN/oe-register" root --name gen4 -w "$W23" 2>&1)" || rc=$?
ck  "付け替えの途中の名前の root は止まる（exit 1）" "1" "$rc"
ck  "付け替えの途中と出し、フォルダを片づける案内を出さない" "1:0" "$(printf '%s' "$o" | grep -c '付け替えの途中'):$(printf '%s' "$o" | grep -c '片づけてから' || true)"
ck  "付け替えの途中の名前の root は lease を作らず、登記も書かない" "$nl24|" "$(find "$OE_LEASE_DIR" -maxdepth 1 -name '*.json' | grep -c .)|$(reg_of %61)"
SI="$(snap "$W23/.oe/supervisors/iota" "$LI" %62 sid-i)"
rn as_i "$W23" gen4 "$W23/.oe/supervisors/iota/START-HERE.md"
ck  "ほかの統括が同じ名前へ付け替えようとすると止まる（exit 1）" "1" "$RC"
ckc "ほかの統括の付け替えは、付け替えの途中の名前と出す" "$OUT" "付け替えの途中"
ck  "ほかの統括の付け替えは何も書かない" "$SI" "$(snap "$W23/.oe/supervisors/iota" "$LI" %62 sid-i)"
release
wait_rc "$R"; ck  "止めていた付け替えは終える（同じ名前へ通ったのは1つだけ）" "0:gen4:iota" "$WRC:$(lname "$LG"):$(lname "$LI")"
echo "  -- 落ちた付け替えの記録を、2つの打ち直しが同時に処理しようとする形 --"
G4B="$W23/.oe/supervisors/gen4/START-HERE-cockpit-succession.md"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=6 as_g bash "$BIN/oe-register" rename --name gen5 --board "$G4B" -w "$W23" 2>&1)" || RC=$?
ck  "前置き: 境（手順6）のあとで落とす" "137:gen5:yes" "$RC:$(lname "$LG"):$(yn "$GJ")"
bg_paused 8 "$_TMP_DIR/r24b.out" "${GENV[@]}" bash "$BIN/oe-register" rename --name gen5 --board "$G4B" -w "$W23" || true
R=$BG
rn as_g "$W23" gen5 "$G4B"
ck  "2つ目の打ち直しは止まる（exit 1）" "1" "$RC"
ckc "2つ目の打ち直しは、1つ目が走っていると出す" "$OUT" "統括の名前の付け替えが走っています（lease ${LG}・付け替えのプロセス pid ${R}）"
ck  "2つ目の打ち直しは記録を書き換えない（記録の pid は1つ目）" "$R" "$(jq -r '.pid' "$GJ")"
release
wait_rc "$R"; ck  "1つ目の打ち直しが残りを終え、記録を消す" "0:gen5:no" "$WRC:$(lname "$LG"):$(yn "$GJ")"

echo "=== (25) 付け替えのあとに古いパスを渡す: prepare・start・take・retire は何も動かさずに止まる（古いパスが無い形と、作り直した形） ==="
fake_proc_add 963 "$ST" claude ttys963 963; fake_pane_add %63 /dev/ttys963
as_g2() { CLAUDE_PID=963 CLAUDE_CODE_SESSION_ID=sid-g2 TMUX_PANE=%63 "$@"; }
OLDB="$W23/.oe/START-HERE-cockpit-succession.md"; OLDH="$W23/.oe/handoff.md"
G5="$W23/.oe/supervisors/gen5"; NEWB="$G5/START-HERE-cockpit-succession.md"; NEWH="$G5/handoff.md"
rc=0; as_g bash "$BIN/oe-handoff" prepare -w "$W23" >/dev/null 2>&1 || rc=$?
ck  "前置き: G の prepare は新しい置き場へ書く" "0:yes" "$rc:$(yn "$NEWH")"
for form in missing recreated; do
  if [ "$form" = recreated ]; then cp "$NEWB" "$OLDB"; cp "$NEWH" "$OLDH"; fi
  ck  "${form}: 前置き: 古いパスの有無" "$([ "$form" = missing ] && echo no:no || echo yes:yes)" "$(yn "$OLDB"):$(yn "$OLDH")"
  S25="$(snap "$W23/.oe" "$LG" %60 sid-g)"
  rc=0; o="$(as_g bash "$BIN/oe-handoff" prepare -w "$W23" --out "$OLDH" 2>&1)" || rc=$?
  ck  "${form}: prepare --out <古いパス> は止まる（exit 1）" "1" "$rc"
  ckc "${form}: prepare は新しいパスを出す" "$o" "新しいパスは ${NEWH} です。"
  rc=0; o="$(as_g bash "$BIN/oe-handoff" start -w "$W23" --handoff "$OLDH" --dry-run 2>&1)" || rc=$?
  ck  "${form}: start --handoff <古いパス> は止まる（exit 1）" "1" "$rc"
  ckc "${form}: start は新しいパスを出す" "$o" "新しいパスは ${NEWH} です。"
  rc=0; o="$(as_g2 bash "$BIN/oe-handoff" take -w "$W23" --board "$OLDB" --handoff "$NEWH" 2>&1)" || rc=$?
  if [ "$form" = missing ]; then
    ck  "${form}: take --board <無い古いパス> は読めないので止まる（exit 2）" "2" "$rc"
  else
    ck  "${form}: take --board <作り直した古いパス> は、置き場と lease の名前が合わないので止まる（exit 1）" "1" "$rc"
    ckc "${form}: take は名前の対応が合わないと出す" "$o" "lease の統括の名前は「gen5」です"
  fi
  ck  "${form}: take は後継を登記しない" "" "$(reg_of %63)"
  ck  "${form}: prepare・start・take のあとも、lease・登記・要求・置き場のファイルは前の写しと同じ（退任の申告は前置きの1つだけ）" "$S25" "$(snap "$W23/.oe" "$LG" %60 sid-g)"
done
trm "$OLDB" "$OLDH"
rc=0; as_g2 bash "$BIN/oe-handoff" take -w "$W23" --board "$NEWB" --handoff "$NEWH" >/dev/null 2>&1 || rc=$?
ck  "前置き: 新しいパスの take は通る" "0:2" "$rc:$(jq -r '.current_generation' "$OE_LEASE_DIR/$LG.json")"
for form in missing recreated; do
  if [ "$form" = recreated ]; then cp "$NEWB" "$OLDB"; fi
  S25="$(snap "$W23/.oe" "$LG" %63 sid-g2)"
  rc=0; o="$(as_g2 bash "$BIN/oe-handoff" retire -w "$W23" --board "$OLDB" --execute 2>&1)" || rc=$?
  if [ "$form" = missing ]; then
    ck  "${form}: retire --board <無い古いパス> --execute は読めないので止まる（exit 2）" "2" "$rc"
  else
    ck  "${form}: retire --board <作り直した古いパス> --execute は、置き場と lease の名前が合わないので止まる（exit 1）" "1" "$rc"
    ckc "${form}: retire は名前の対応が合わないと出す" "$o" "統括の名前と席の宣言の置き場が合わない"
  fi
  ck  "${form}: retire のあとも、lease・登記・要求・置き場のファイルは前の写しと同じ" "$S25" "$(snap "$W23/.oe" "$LG" %63 sid-g2)"
done

echo "=== (26) 実装SO の1回目の指摘（統括 G）: 境の mv の前に始めた打ち直し・段 closed のまま交代・席が既に自分の take・ファイルの名前・記録を消せないとき ==="
trm "$OLDB"
G2ENV=(env CLAUDE_PID=963 CLAUDE_CODE_SESSION_ID=sid-g2 TMUX_PANE=%63)
PF2="$_TMP_DIR/pause2"
gjfree() { local r=0; bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_free "$2" "$3"' _ "$PROJECT_DIR" "$W23" "$LG" 2>/dev/null || r=$?; echo "$r"; }
echo "  -- 手順6の lease を書く mv を止めて bash だけを落とし、mv が終わる前に打ち直しを始める --"
bg_paused lease-mv "$_TMP_DIR/r26a.out" "${G2ENV[@]}" bash "$BIN/oe-register" rename --name gen6 --board "$NEWB" -w "$W23" || true
R=$BG
kill -9 "$R" 2>/dev/null || true; wait "$R" 2>/dev/null || true
trm "$PF2" || true
OE_SUPERVISOR_RENAME_PAUSE_AT=resume OE_SUPERVISOR_RENAME_PAUSE_FILE="$PF2" "${G2ENV[@]}" bash "$BIN/oe-register" rename --name gen6 --board "$NEWB" -w "$W23" > "$_TMP_DIR/r26b.out" 2>&1 &
R2=$!; BGPIDS="$BGPIDS $R2"
for _ in $(seq 1 300); do [ -e "$PF2.at.resume" ] && break; sleep 0.05; done
ck  "前置き: 打ち直しは lease を読んだあと、記録の横のロックを取る前で止まる（名前はまだ gen5・mv の子がロックを持つ）" "yes:gen5:75" "$(yn "$PF2.at.resume"):$(lname "$LG"):$(gjfree)"
release
for _ in $(seq 1 100); do [ "$(gjfree)" = 0 ] && break; sleep 0.05; done
ck  "前置き: mv が終わると lease は gen6 になり、ロックは外れる" "gen6:0" "$(lname "$LG"):$(gjfree)"
: > "$PF2"
wait_rc "$R2"
ck  "打ち直しは、ロックを取ったあとで lease を読み直し、境のあととして終える（exit 0・記録を消す）" "0:gen6:no" "$WRC:$(lname "$LG"):$(yn "$GJ")"
G6="$W23/.oe/supervisors/gen6"; G6B="$G6/START-HERE-cockpit-succession.md"
ck  "席の宣言は新しい置き場へ移り、元の置き場は閉じる" "yes:yes" "$(yn "$G6B"):$(yn "$G5/.renamed-to")"

echo "  -- 段 closed の記録を残したまま交代し、後継が打ち直して終える --"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=10 as_g2 bash "$BIN/oe-register" rename --name gen7 --board "$G6B" -w "$W23" 2>&1)" || RC=$?
ck  "前置き: 手順10のあとで落とす（段 closed・lease は gen7・記録の generation は 2）" "137:closed:gen7:2" "$RC:$(jq -r '.phase' "$GJ"):$(lname "$LG"):$(jq -r '.generation' "$GJ")"
G7="$W23/.oe/supervisors/gen7"; G7B="$G7/START-HERE-cockpit-succession.md"; G7H="$G7/handoff.md"
rc=0; as_g2 bash "$BIN/oe-handoff" prepare -w "$W23" >/dev/null 2>&1 || rc=$?
ck  "前置き: G2 の prepare は新しい置き場へ書く" "0:yes" "$rc:$(yn "$G7H")"
fake_proc_add 964 "$ST" claude ttys964 964; fake_pane_add %64 /dev/ttys964
as_g3() { CLAUDE_PID=964 CLAUDE_CODE_SESSION_ID=sid-g3 TMUX_PANE=%64 "$@"; }
G3ENV=(env CLAUDE_PID=964 CLAUDE_CODE_SESSION_ID=sid-g3 TMUX_PANE=%64)
rc=0; as_g3 bash "$BIN/oe-handoff" take -w "$W23" --board "$G7B" --handoff "$G7H" >/dev/null 2>&1 || rc=$?
ck  "前置き: 段 closed の記録があっても、take は診断を出して進む（generation 3）" "0:3" "$rc:$(jq -r '.current_generation' "$OE_LEASE_DIR/$LG.json")"
# take も同じ要求を書くので、打ち直しの前に古い値にしておき、打ち直しが書き直すことを見る（実装SO の2回目の指摘）
TF3="$OE_SESSION_TITLE_DIR/sid_g3.json"
jq -c '.request_id = "stale"' "$TF3" > "$TF3.t" && mv "$TF3.t" "$TF3"
ck  "前置き: 後継のセッション名の要求を古い値にする" "stale" "$(title_of sid-g3 | jq -r '.request_id')"
rn as_g3 "$W23" gen7 "$G7B"
ck  "後継の打ち直しは、lease の名前が記録の新しい名前なので、いまの generation で表示を直して記録を消す（exit 0）" "0:no" "$RC:$(yn "$GJ")"
ck  "後継のセッション名の要求は、いまの generation と新しい名前" "$LG:3:gen7" "$(title_of sid-g3 | jq -r '.request_id')"

echo "  -- 付け替えが途中で止まっているあいだ、席が既に自分を指す take は成功で終えない --"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=4 as_g3 bash "$BIN/oe-register" rename --name gen8 --board "$G7B" -w "$W23" 2>&1)" || RC=$?
ck  "前置き: 手順4で落とす（段 copying・元の席の宣言と引き継ぎ文書は残る）" "137:copying:yes:yes" "$RC:$(jq -r '.phase' "$GJ"):$(yn "$G7B"):$(yn "$G7H")"
S26="$(snap "$G7" "$LG" %64 sid-g3)"
rc=0; o="$(as_g3 bash "$BIN/oe-handoff" take -w "$W23" --board "$G7B" --handoff "$G7H" 2>&1)" || rc=$?
ck  "席が既に自分の take は、付け替えが途中で止まっているので止まる（exit 1）" "1" "$rc"
ckc "take は付け替えが途中で止まっていると出す" "$o" "途中で止まっています"
nck "take は「席は既に自分」で成功と出さない" "$o" "何もしていません"
ck  "take は lease・登記・要求・置き場のファイルを書かない" "$S26" "$(snap "$G7" "$LG" %64 sid-g3)"
rn as_g3 "$W23" gen8 "$G7B"
ck  "打ち直しは戻す（exit 1・名前は gen7・記録は無い）" "1:gen7:no" "$RC:$(lname "$LG"):$(yn "$GJ")"

echo "  -- ファイルの名前: 長すぎる名前は境の前で断る・空白のある名前・綴りの違う席の宣言 --"
LONGN="page-board$(printf 'x%.0s' $(seq 1 230)).html"
printf 'long\n' > "$G7/$LONGN"
S26="$(snap "$G7" "$LG" %64 sid-g3)"
rn as_g3 "$W23" gen8 "$G7B"
ck  "閉じた名前か一時の名前がファイル名の長さの上限を超えるなら止まる（exit 1）" "1" "$RC"
ckc "長さの上限を超えると出す" "$OUT" "ファイル名の長さの上限"
ck  "長い名前で止まったときは何も書かない" "$S26:no" "$(snap "$G7" "$LG" %64 sid-g3):$(yn "$GJ")"
trm "$G7/$LONGN"
printf '{"q":"space"}\n' > "$G7/question-cockpit-a b.json"
G8="$W23/.oe/supervisors/gen8"
if [ -e "$G7/start-here-cockpit-succession.md" ]; then
  rn as_g3 "$W23" gen8 "$G7/start-here-cockpit-succession.md"
  ck  "綴りの違う席の宣言でも付け替える（exit 0）" "0:gen8" "$RC:$(lname "$LG")"
  ck  "席の宣言は元の綴りのまま新しい置き場へ移る" "START-HERE-cockpit-succession.md" "$(find "$G8" -maxdepth 1 -iname 'start-here*' -exec basename {} \;)"
else
  echo "  (大文字と小文字を区別する作業層なので、綴りの違う席の宣言は見ない)"
  rn as_g3 "$W23" gen8 "$G7B"
  ck  "付け替える（exit 0）" "0:gen8" "$RC:$(lname "$LG")"
fi
ck  "空白のある名前のファイルも移り、元は閉じた名前になる" "yes:yes" "$(yn "$G8/question-cockpit-a b.json"):$(yn "$G7/question-cockpit-a b.json.renamed-to-gen8")"

echo "  -- 記録を消せなかったら成功で終えない・新しい置き場の許可は元の置き場にそろう --"
G8B="$G8/START-HERE-cockpit-succession.md"; G9="$W23/.oe/supervisors/gen9"
chmod 0750 "$G8"
OEMODE="$(stat -f '%Lp' "$W23/.oe")"
bg_paused 10 "$_TMP_DIR/r26c.out" "${G3ENV[@]}" bash "$BIN/oe-register" rename --name gen9 --board "$G8B" -w "$W23" || true
R=$BG
chmod 0555 "$W23/.oe"
release
wait_rc "$R"
chmod "$OEMODE" "$W23/.oe"
ck  "記録を消せないときは exit 1 で、記録は残る" "1:yes" "$WRC:$(yn "$GJ")"
ckc "記録を消せなかったと出す" "$(cat "$_TMP_DIR/r26c.out")" "を消せませんでした"
rn as_g3 "$W23" gen9 "$G9/START-HERE-cockpit-succession.md"
ck  "打ち直しは記録を消して終える（exit 0）" "0:no" "$RC:$(yn "$GJ")"
ck  "新しい置き場の許可は元の置き場と同じ" "750" "$(stat -f '%Lp' "$G9")"

echo "  -- 生きた子の lease の label が空でも数える・委譲の lease のロックを待たない --"
fake_proc_add 967 "$ST" claude ttys967 967
GC="$(lib oe_lease_create delegation "" "$W23" "$LG" 1)"
rc=0; lib oe_lease_bind "$GC" "$(lepoch "$GC")" 967 "$ST" claude >/dev/null 2>&1 || rc=$?
ck  "前置き: label の空な子の lease を G の下に作り、生きたプロセスに結ぶ" "0:" "$rc:$(jq -r '.label' "$OE_LEASE_DIR/$GC.json")"
GCL="$OE_LEASE_DIR/$GC.json.lock"; mkdir "$GCL"; printf '%s' "$$" > "$GCL/pid"
rn as_g3 "$W23" gen10 "$G9/START-HERE-cockpit-succession.md"
ck  "委譲の lease のロックが持たれていても付け替える（exit 0）" "0:gen10" "$RC:$(lname "$LG")"
ckc "label の空な子を数える" "$OUT" "lease ${GC}（label なし）"
trm "$GCL/pid"; rmdir "$GCL"

echo "=== (27) 実装SO の1回目の指摘（lease の作成と閉じ方・--dry-run） ==="
echo "  -- --root でない統括の lease の作成は、名前のロックを残さない --"
W27="$_TMP_DIR/ws27"; new_ws "$W27"
rc=0; o="$(bash "$BIN/oe-lease" create --kind supervisor --label solo -w "$W27" 2>/dev/null)" || rc=$?
ck  "--root でない統括の lease を作れる" "0" "$rc"
ck  "作り終えたら名前のロックは残らない" "no" "$(yn "$OE_LEASE_DIR/.names.lock")"
lib oe_lease_close "$o" >/dev/null 2>&1 || true

echo "  -- 閉じた lease に段 closed の記録が残った形は、oe lease close の打ち直しで記録を消す --"
fake_proc_add 965 "$ST" claude ttys965 965; fake_pane_add %65 /dev/ttys965
as_j() { CLAUDE_PID=965 CLAUDE_CODE_SESSION_ID=sid-j TMUX_PANE=%65 "$@"; }
W27J="$_TMP_DIR/ws27j"; new_ws "$W27J"
rc=0; as_j bash "$BIN/oe-register" root --name jay --label cockpit -w "$W27J" >/dev/null 2>&1 || rc=$?
LJ="$(lease_of sid-j)"; JJ="$W27J/.oe/.supervisor-rename-$LJ.json"
mkdir -p "$W27J/.oe/supervisors/jay"; seat "$W27J/.oe/supervisors/jay/START-HERE.md" %65
ck  "前置き: 名前 jay の統括 J が席を取る" "0:jay" "$rc:$(lname "$LJ")"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=10 as_j bash "$BIN/oe-register" rename --name jay2 --board "$W27J/.oe/supervisors/jay/START-HERE.md" -w "$W27J" 2>&1)" || RC=$?
rc=0; lib oe_lease_close "$LJ" >/dev/null 2>&1 || rc=$?
ck  "前置き: 段 closed の記録を残して lease だけを閉じる（oe lease close が記録を消す前に落ちた形）" "137:0:closed:yes" "$RC:$rc:$(jq -r '.state' "$OE_LEASE_DIR/$LJ.json"):$(yn "$JJ")"
rc=0; o="$(bash "$BIN/oe-lease" close "$LJ" 2>&1)" || rc=$?
ck  "打ち直しは、もう閉じていると出して exit 1" "1" "$rc"
ckc "打ち直しは段 closed の記録を消したと出す" "$o" "付け替えの記録（段 closed）を消しました"
ck  "記録は消える" "no" "$(yn "$JJ")"

echo "  -- 付け替えが記録を置く前に lease を閉じると、付け替えは記録を置かずに止まる --"
fake_proc_add 966 "$ST" claude ttys966 966; fake_pane_add %66 /dev/ttys966
KENV=(env CLAUDE_PID=966 CLAUDE_CODE_SESSION_ID=sid-kay TMUX_PANE=%66)
W27K="$_TMP_DIR/ws27k"; new_ws "$W27K"
rc=0; "${KENV[@]}" bash "$BIN/oe-register" root --name kay --label cockpit -w "$W27K" >/dev/null 2>&1 || rc=$?
LK2="$(lease_of sid-kay)"; KJ="$W27K/.oe/.supervisor-rename-$LK2.json"
mkdir -p "$W27K/.oe/supervisors/kay"; seat "$W27K/.oe/supervisors/kay/START-HERE.md" %66
ck  "前置き: 名前 kay の統括 K が席を取る" "0:kay" "$rc:$(lname "$LK2")"
bg_paused 1 "$_TMP_DIR/r27k.out" "${KENV[@]}" OE_SUPERVISOR_RENAME_CRASH_AT=2 bash "$BIN/oe-register" rename --name kay2 --board "$W27K/.oe/supervisors/kay/START-HERE.md" -w "$W27K" || true
R=$BG
rc=0; bash "$BIN/oe-lease" close "$LK2" >/dev/null 2>&1 || rc=$?
ck  "前置き: 確かめたあとの付け替えが記録を置く前なら、lease は閉じられる" "0:closed" "$rc:$(jq -r '.state' "$OE_LEASE_DIR/$LK2.json")"
release
wait_rc "$R"
ck  "付け替えは lease のロックの中で閉じたことを見て、記録を置かずに止まる（exit 1・手順2で落とす差し替えまで進まない）" "1:no" "$WRC:$(yn "$KJ")"
ckc "閉じたか書き換わったと出す" "$(cat "$_TMP_DIR/r27k.out")" "確かめたあとで閉じたか書き換わりました"
ck  "名前の置き場は元のまま" "yes:no" "$(yn "$W27K/.oe/supervisors/kay/START-HERE.md"):$(yn "$W27K/.oe/supervisors/kay2")"

echo "  -- --dry-run は lease の置き場を作らない --"
NOLD="$_TMP_DIR/no-lease-dir"
RC=0; OUT="$(OE_LEASE_DIR="$NOLD" as_g3 bash "$BIN/oe-register" rename --name gen11 --board "$W23/.oe/supervisors/gen10/START-HERE-cockpit-succession.md" -w "$W23" --dry-run 2>&1)" || RC=$?
ck  "lease の置き場が無ければ止まる（exit 1）" "1" "$RC"
ck  "lease の置き場を作らない" "no" "$(yn "$NOLD")"

echo "=== (28) 実装SO の2回目の指摘（close と記録を置く ln・打ち直しの本人・take の候補・席の宣言のハードリンク・子の label・.oe の symlink） ==="
echo "  -- 記録がまだ無ければ、記録の横のロックをほかが持っていても、close は試さずに閉じる（既存の verb に拒否を足さない） --"
fake_proc_add 968 "$ST" claude ttys968 968; fake_pane_add %68 /dev/ttys968
W28C="$_TMP_DIR/ws28c"; new_ws "$W28C"
rc=0; env CLAUDE_PID=968 CLAUDE_CODE_SESSION_ID=sid-cee TMUX_PANE=%68 bash "$BIN/oe-register" root --name cee --label cockpit -w "$W28C" >/dev/null 2>&1 || rc=$?
LC="$(lease_of sid-cee)"; CJ="$W28C/.oe/.supervisor-rename-$LC.json"
ck  "前置き: 名前 cee の統括の lease を作る" "0:cee" "$rc:$(lname "$LC")"
HELD="$_TMP_DIR/held28"
bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_hold "$2" "$3" 0 || exit 9; : > "$4"; exec sleep 30' _ "$PROJECT_DIR" "$W28C" "$LC" "$HELD" &
H28=$!; BGPIDS="$BGPIDS $H28"
for _ in $(seq 1 100); do [ -e "$HELD" ] && break; sleep 0.05; done
ck  "前置き: 記録の横のロックをほかが持ち（root・take・recover が持つ形）、記録は無い" "yes:no" "$(yn "$HELD"):$(yn "$CJ")"
rc=0; o="$(bash "$BIN/oe-lease" close "$LC" 2>&1)" || rc=$?
ck  "close は記録の横のロックを試さずに閉じる（exit 0）" "0:closed" "$rc:$(jq -r '.state' "$OE_LEASE_DIR/$LC.json")"
ck  "ロックは持っていたプロセスが持ったまま" "75" "$(r=0; bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_free "$2" "$3"' _ "$PROJECT_DIR" "$W28C" "$LC" 2>/dev/null || r=$?; echo "$r")"
kill "$H28" 2>/dev/null || true; wait "$H28" 2>/dev/null || true
echo "  -- 記録が無ければ、ロックのファイルがあって誰も持っていなくても、close は記録の横のロックを持たない --"
LC2="$(lib oe_lease_create supervisor two "$W28C" "" 1)"
rc=0; bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_hold "$2" "$3" 0' _ "$PROJECT_DIR" "$W28C" "$LC2" >/dev/null 2>&1 || rc=$?
ck  "前置き: ロックのファイルを残す（持っていたプロセスは終わっている）" "0:yes" "$rc:$(yn "$W28C/.oe/.supervisor-rename-$LC2.lock")"
bg_paused lease-mv "$_TMP_DIR/c28.out" bash "$BIN/oe-lease" close "$LC2"
R=$BG
ck  "close が lease を書く途中でも、記録の横のロックは空いている（close はロックを取らない）" "0" "$(r=0; bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_free "$2" "$3"' _ "$PROJECT_DIR" "$W28C" "$LC2" 2>/dev/null || r=$?; echo "$r")"
release; wait_rc "$R"
ck  "close は閉じる（exit 0）" "0:closed" "$WRC:$(jq -r '.state' "$OE_LEASE_DIR/$LC2.json")"

echo "  -- 打ち直しがロックを待つあいだに binding が張り替わったら止まる --"
G10="$W23/.oe/supervisors/gen10"; G10B="$G10/START-HERE-cockpit-succession.md"; G11="$W23/.oe/supervisors/gen11"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=10 as_g3 bash "$BIN/oe-register" rename --name gen11 --board "$G10B" -w "$W23" 2>&1)" || RC=$?
ck  "前置き: 手順10のあとで落とす（段 closed・名前は gen11）" "137:closed:gen11" "$RC:$(jq -r '.phase' "$GJ"):$(lname "$LG")"
PF3="$_TMP_DIR/pause3"; trm "$PF3" || true
OE_SUPERVISOR_RENAME_PAUSE_AT=resume OE_SUPERVISOR_RENAME_PAUSE_FILE="$PF3" "${G3ENV[@]}" bash "$BIN/oe-register" rename --name gen11 --board "$G10B" -w "$W23" > "$_TMP_DIR/r28b.out" 2>&1 &
R3=$!; BGPIDS="$BGPIDS $R3"
for _ in $(seq 1 300); do [ -e "$PF3.at.resume" ] && break; sleep 0.05; done
fake_proc_add 969 "$ST" claude ttys969 969
LGF="$OE_LEASE_DIR/$LG.json"
jq -c '.current_generation as $g | .generations |= map(if .generation == $g then .binding.pid = 969 else . end)' "$LGF" > "$LGF.t" && mv "$LGF.t" "$LGF"
ck  "前置き: 打ち直しは本人を確かめたあとで止まり、そのあいだに binding を別のプロセスに張り替える" "yes:969" "$(yn "$PF3.at.resume"):$(jq -r '.current_generation as $g | .generations[] | select(.generation==$g) | .binding.pid' "$LGF")"
: > "$PF3"
wait_rc "$R3"
ck  "打ち直しは binding が自分でなくなったと見て止まる（exit 1・記録は段 closed のまま）" "1:closed" "$WRC:$(jq -r '.phase' "$GJ")"
ckc "binding が自分でなくなったと出す" "$(cat "$_TMP_DIR/r28b.out")" "自分のプロセス（pid 964）でなくなりました"
jq -c '.current_generation as $g | .generations |= map(if .generation == $g then .binding.pid = 964 else . end)' "$LGF" > "$LGF.t" && mv "$LGF.t" "$LGF"
rn as_g3 "$W23" gen11 "$G10B"
ck  "binding を戻して打ち直すと終える（exit 0・記録を消す）" "0:no" "$RC:$(yn "$GJ")"

echo "  -- 席が既に自分の take は、binding の候補が複数でも、自分の lease の付け替えを見落とさない --"
G11B="$G11/START-HERE-cockpit-succession.md"; G11H="$G11/handoff.md"
W28X="$_TMP_DIR/ws28x"; new_ws "$W28X"
GX="$(lib oe_lease_create supervisor other "$W28X" "" 1)"
rc=0; lib oe_lease_bind "$GX" "$(lepoch "$GX")" 964 "$ST" claude >/dev/null 2>&1 || rc=$?
ck  "前置き: 同じプロセスを、別のワークスペースの統括の lease にも結ぶ" "0:2" "$rc:$(lib oe_lease_find_by_binding 964 "$ST" | grep -c .)"
RC=0; OUT="$(OE_SUPERVISOR_RENAME_CRASH_AT=4 as_g3 bash "$BIN/oe-register" rename --name gen12 --board "$G11B" -w "$W23" 2>&1)" || RC=$?
ck  "前置き: 手順4で落とす（段 copying・引き継ぎ文書は元の置き場にある）" "137:copying:yes" "$RC:$(jq -r '.phase' "$GJ"):$(yn "$G11H")"
rc=0; o="$(OE_LEASE_ID="$GX" as_g3 bash "$BIN/oe-handoff" take -w "$W23" --board "$G11B" --handoff "$G11H" 2>&1)" || rc=$?
ck  "whoami が別の lease を指しても、take は自分の lease の付け替えが途中で止まっているので止まる（exit 1）" "1" "$rc"
ckc "take は付け替えが途中で止まっていると出す" "$o" "途中で止まっています"
rn as_g3 "$W23" gen12 "$G11B"
ck  "打ち直しは戻す（exit 1・名前は gen11・記録は無い）" "1:gen11:no" "$RC:$(lname "$LG"):$(yn "$GJ")"
echo "  -- 席が既に自分の take は、ほかのワークスペースの lease の付け替えでは止まらない --"
XJ="$W28X/.oe/.supervisor-rename-$GX.json"
lib oe_supervisor_rename_journal create "$W28X" "$GX" "$(jq -cn --arg l "$GX" '{lease_id:$l, generation:1, nonce:"n28x", pid:1, phase:"copying", old_name:"other", new_name:"other2", board:"/nonexistent"}')" >/dev/null 2>&1 || true
ck  "前置き: ほかのワークスペースの lease（GX）の付け替えが途中で止まっていて、ロックのファイルは無い" "yes:no" "$(yn "$XJ"):$(yn "$W28X/.oe/.supervisor-rename-$GX.lock")"
rc=0; o="$(OE_LEASE_ID="$GX" as_g3 bash "$BIN/oe-handoff" take -w "$W23" --board "$G11B" --handoff "$G11H" 2>&1)" || rc=$?
ck  "binding の候補が2つ（このワークスペースと、ほかのワークスペース）でも、take は席は既に自分で終える（exit 0）" "0" "$rc"
ckc "take は席は既に自分と出す" "$o" "席は既に自分"
ck  "ほかのワークスペースにロックのファイルを作らない" "no" "$(yn "$W28X/.oe/.supervisor-rename-$GX.lock")"
jq -c '.current_generation as $g | .generations |= map(if .generation == $g then .binding.pid = 969 else . end)' "$LGF" > "$LGF.t" && mv "$LGF.t" "$LGF"
ck  "前置き: binding で見つかるのは、ほかのワークスペースの lease（GX）1件だけにする" "$GX" "$(lib oe_lease_find_by_binding 964 "$ST")"
rc=0; o="$(OE_LEASE_ID="$LG" as_g3 bash "$BIN/oe-handoff" take -w "$W23" --board "$G11B" --handoff "$G11H" 2>&1)" || rc=$?
ck  "binding の1件がほかのワークスペースの lease でも、絞ってから whoami の lease を確かめて終える（exit 0）" "0" "$rc"
ck  "ほかのワークスペースにロックのファイルを作らない（binding が1件のとき）" "no" "$(yn "$W28X/.oe/.supervisor-rename-$GX.lock")"
jq -c '.current_generation as $g | .generations |= map(if .generation == $g then .binding.pid = 964 else . end)' "$LGF" > "$LGF.t" && mv "$LGF.t" "$LGF"
trm "$XJ"
lib oe_lease_close "$GX" >/dev/null 2>&1 || true

echo "  -- 席の宣言のハードリンクの別の名前を選ばない・label に改行のある子も数える --"
ln "$G11B" "$G11/A.md"
fake_proc_add 970 "$ST" claude ttys970 970
GD="$(lib oe_lease_create delegation "two
lines" "$W23" "$LG" 1)"
rc=0; lib oe_lease_bind "$GD" "$(lepoch "$GD")" 970 "$ST" claude >/dev/null 2>&1 || rc=$?
ck  "前置き: label に改行のある子の lease を G の下に作り、生きたプロセスに結ぶ" "0" "$rc"
rn as_g3 "$W23" gen12 "$G11B"
G12="$W23/.oe/supervisors/gen12"
ck  "席の宣言と同じ inode の別の名前があっても、渡された名前で付け替える（exit 0）" "0:gen12" "$RC:$(lname "$LG")"
ck  "席の宣言は渡された名前のまま新しい置き場へ移る" "yes:no" "$(yn "$G12/START-HERE-cockpit-succession.md"):$(yn "$G12/A.md")"
ckc "label に改行のある子を数える（改行は空白にして出す）" "$OUT" "lease ${GD}（two lines）"
G12B="$G12/START-HERE-cockpit-succession.md"
if [ -e "$G12/start-here-cockpit-succession.md" ]; then
  ln "$G12B" "$G12/A.md"
  rn as_g3 "$W23" gen13 "$G12/start-here-cockpit-succession.md"
  G13="$W23/.oe/supervisors/gen13"
  ck  "綴りの違う席の宣言でも、同じ inode の別の名前（A.md）を選ばずに付け替える（exit 0）" "0:gen13" "$RC:$(lname "$LG")"
  ck  "席の宣言は元の綴りのまま新しい置き場へ移る" "yes:no" "$(yn "$G13/START-HERE-cockpit-succession.md"):$(yn "$G13/A.md")"
else
  echo "  (大文字と小文字を区別する作業層なので、綴りの違う席の宣言とハードリンクの組は見ない)"
fi

echo "  -- 作業層の .oe 自体が symlink でも、prepare と start は . で始まる名前の引き継ぎ文書を断る --"
fake_proc_add 971 "$ST" claude ttys971 971; fake_pane_add %71 /dev/ttys971
as_s() { CLAUDE_PID=971 CLAUDE_CODE_SESSION_ID=sid-ess TMUX_PANE=%71 "$@"; }
S28="$_TMP_DIR/store28/oe"; mkdir -p "$S28"
W28S="$_TMP_DIR/ws28s"; mkdir -p "$W28S"; ln -s "$S28" "$W28S/.oe"
git -C "$W28S" init -q; git -C "$W28S" -c user.email=t@t -c user.name=t commit -q --allow-empty -m 'chore: init'
rc=0; as_s bash "$BIN/oe-register" root --name ess --label cockpit -w "$W28S" >/dev/null 2>&1 || rc=$?
mkdir -p "$W28S/.oe/supervisors/ess"; seat "$W28S/.oe/supervisors/ess/START-HERE.md" %71
ck  "前置き: .oe が symlink の作業層で、名前 ess の統括が席を取る" "0:ess" "$rc:$(lname "$(lease_of sid-ess)")"
rc=0; o="$(as_s bash "$BIN/oe-handoff" prepare -w "$W28S" --out "$W28S/.oe/supervisors/ess/.custom.md" 2>&1)" || rc=$?
ck  "prepare: . で始まる名前の出力先は exit 1" "1" "$rc"
ckc "prepare: . で始まる名前は使えないと出す" "$o" "引き継ぎ文書の名前（.custom.md）が . で始まります"
ck  "prepare: . で始まる名前のファイルを作らない" "no" "$(yn "$S28/supervisors/ess/.custom.md")"
rc=0; o="$(as_s bash "$BIN/oe-handoff" start -w "$W28S" --handoff "$W28S/.oe/supervisors/ess/.x.md" --dry-run 2>&1)" || rc=$?
ck  "start: . で始まる名前の文書は exit 1" "1" "$rc"
ckc "start: . で始まる名前は使えないと出す" "$o" "が . で始まります"
rc=0; o="$(as_s bash "$BIN/oe-handoff" prepare -w "$W28S" --out "$W28S/.oe/supervisors/other/handoff.md" 2>&1)" || rc=$?
ck  "退任の申告: ほかの統括のフォルダの文書では退任を申告しない（exit 1）" "1:" "$rc:$(jq -r '.current_generation as $g | .generations[] | select(.generation==$g) | .retire_declaration.handoff // ""' "$OE_LEASE_DIR/$(lease_of sid-ess).json")"
ckc "退任の申告: 文書のフォルダの統括の名前が lease の名前と違うと出す" "$o" "統括「other」のフォルダにありますが、lease の統括の名前は「ess」です"
LS="$(lease_of sid-ess)"
lib_sd() { ( set +e
  # shellcheck source=../lib/supervisor-dir.sh
  . "$PROJECT_DIR/lib/supervisor-dir.sh"; "$@" ); }
echo "  -- prepare は、親を作ったあとの実のパスで、. で始まる名前をもう一度確かめる --"
W28P="$_TMP_DIR/ws28p"; new_ws "$W28P"
fake_proc_add 972 "$ST" claude ttys972 972; fake_pane_add %72 /dev/ttys972
as_p() { CLAUDE_PID=972 CLAUDE_CODE_SESSION_ID=sid-pee TMUX_PANE=%72 "$@"; }
rc=0; as_p bash "$BIN/oe-register" root --name pee --label cockpit -w "$W28P" >/dev/null 2>&1 || rc=$?
P28="$W28P/.oe/supervisors/pee"; mkdir -p "$P28/sub"; seat "$P28/START-HERE.md" %72; ln -s "$P28/sub" "$W28P/jump"
ck  "前置き: 名前 pee の統括の lease を作り、統括のフォルダの下を指す symlink を置く" "0:pee" "$rc:$(lname "$(lease_of sid-pee)")"
rc=0; o="$(as_p bash "$BIN/oe-handoff" prepare -w "$W28P" --out "$W28P/missing/../jump/../.custom.md" 2>&1)" || rc=$?
ck  "無いフォルダの .. と symlink の先の .. を重ねた出力先でも、. で始まる名前の文書を書かない（exit 1）" "1:no" "$rc:$(yn "$P28/.custom.md")"
ckc "親を作ったあとの実のパスで、. で始まる名前は使えないと出す" "$o" "が . で始まります"
lib_sd oe_supervisor_closed_write "$W28S/.oe" "$(jq -cn --arg l "$LS" '{new_name:"ess", lease_id:$l, closed:["handoff.md"]}')"
rc=0; o="$(as_s bash "$BIN/oe-handoff" prepare -w "$W28S" --out "$W28S/.oe/handoff.md" 2>&1)" || rc=$?
ck  "閉じた置き場: 閉じた名前の文書には書かない（exit 1）" "1:no" "$rc:$(yn "$S28/handoff.md")"
ckc "閉じた置き場: 渡されたパスから作業層を決めて、新しいパスを出す" "$o" "新しいパスは $(cd -P "$W28S" && pwd -P)/.oe/supervisors/ess/handoff.md です。"

echo ""
echo "=== Results: PASS=${PASS} FAIL=${FAIL} ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ]
