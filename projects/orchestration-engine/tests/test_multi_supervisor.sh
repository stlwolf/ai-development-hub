#!/usr/bin/env bash
# shellcheck disable=SC2031  # lib() が lib を読む subshell は OE_LEASE_DIR などの export 済みの値を変えない
set -euo pipefail

# test_multi_supervisor.sh — 同じワークスペースに統括を2人立てる通しの試験（#671 の plan の I3-3）
#
# 名前の無い統括 A（ペイン %10・pid 910）と、名前 beta の統括 B（ペイン %20・pid 920）を同じワークスペースに立て、
# 席を取る・引き継ぎ文書を書く・判断ボードのデータと台帳を書いて1枚に合わせる・B が交代する（後継はペイン %21・
# pid 921）・見張り・負の場合・B をやめる（1人に戻る）を通す。達成を見る数は plan の M1〜M8 である。
#
#   M1 互いの文書（引き継ぎ文書・席の宣言・判断ボードのデータと台帳）を書き換えた数が 0
#   M2 B の操作の前後で A の lease の epoch・generation・席の宣言の現統括が変わらない
#   M3 セッション名の要求が A と B で別の値で、B の交代のあとは代つき
#   M4 合わせたページが build.py check を通り、統括ごとのタブに自分の部品だけが元の並びで入る。key を重ねると E-C1 で止まる
#   M5 oe-vitals が統括ごとの席の宣言から自分の統括の lease を選び、A が死んでも B へ乗り換えない
#   M6 負の場合がすべて止まり、lease・登記・席の宣言が増えも変わりもしない。同時の同じ名前は1つだけ通る
#   M7 ほかの統括の key を自分の台帳に回収しようとすると断られる（誤回収 0）
#   M8 next-number が返した番号に重なりが無い
#
# #710: prepare は自分の lease に退任の申告を書き、take は前任の有効な退任の申告と --handoff の文書が合うときだけ
# lease を進める。issue の完了の条件の3つ目のうち、(c)（A が申告していても B の文書では止まる）と (d)（同じ文書を
# 指す有効な申告は1つだけ）を (2) のあとに、退任した generation と期限の切れた申告が正しい交代を止めないことを
# 最後に見る。(a)・(b) は変更の前のコードでも回す陽性対照なので、test_handoff_take_declaration.sh に分けた。
#
# ps・tmux・kill・gh は偽物。HOME と state の置き場はすべて一時ディレクトリ。判断ボードを Artifact に出す部分は
# この試験に入らない（I1-1 の (b) と I3-4 で確かめる）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# #726: launchctl は HOME に関係なく本物のユーザーの launchd を書き換えるので、この試験では偽物を渡す。
# 偽物は既定で何もせず終了コード1を返す（偽物を渡すファイルの一覧の正本は #726 の plan の DJ-3「試験の側のガード」）。
export OE_LAUNCHCTL="$PROJECT_DIR/tests/fixtures/fake-launchctl.sh"
REPO_DIR="$(cd "$PROJECT_DIR/../.." && pwd)"
BIN="$PROJECT_DIR/bin"
MERGE_PY="$REPO_DIR/canonical/skills/judgment-board-flow/merge.py"
LEDGER_PY="$REPO_DIR/canonical/skills/judgment-board-flow/ledger.py"
EXAMPLE="$REPO_DIR/canonical/skills/html-one-pager/examples/board.json"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
REAL_HOME="${HOME:-}"
export HOME="$_TMP_DIR/home"; mkdir -p "$HOME"
START_MARK="$_TMP_DIR/.start-mark"; : > "$START_MARK"
unset CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION PARENT_TMUX_PANE OE_VITALS_LEASE_ID OE_BOARD_FILE OE_HANDOFF_FILE 2>/dev/null || true

export OE_LEASE_DIR="$_TMP_DIR/lease" OE_DELEGATE_STATE_DIR="$_TMP_DIR/registry" OE_HEARTBEAT_DIR="$_TMP_DIR/heartbeat"
export OE_EVENT_DIR="$_TMP_DIR/events" OE_TRANSCRIPT_DIR="$_TMP_DIR/transcripts" OE_PANE_ISSUE_DIR="$_TMP_DIR/pane-issue"
export OE_HS_SERVER_PID=4242 TMUX="/tmp/fake-tmux,4242,0" OE_LEASE_LOCK_RETRY=100
mkdir -p "$OE_DELEGATE_STATE_DIR" "$OE_HEARTBEAT_DIR" "$OE_EVENT_DIR" "$OE_TRANSCRIPT_DIR" "$OE_PANE_ISSUE_DIR" "$OE_LEASE_DIR"
WS="$_TMP_DIR/ws"; mkdir -p "$WS/.oe"
git -C "$WS" init -q
git -C "$WS" -c user.email=t@t -c user.name=t commit -q --allow-empty -m 'chore: init'
git -C "$WS" worktree add -q "$_TMP_DIR/ws.feature-a" -b feature-a   # A が持つ worktree

# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
ST='Fri Dec  4 09:00:00 2026'
for p in 910 920 921 930 931 932; do fake_proc_add "$p" "$ST" claude "ttys${p}" "$p"; done
fake_pane_add %10 /dev/ttys910; fake_pane_add %20 /dev/ttys920; fake_pane_add %21 /dev/ttys921
fake_pane_add %30 /dev/ttys930; fake_pane_add %31 /dev/ttys931; fake_pane_add %32 /dev/ttys932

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
# shellcheck disable=SC2016  # 偽の gh の中身。${GH_PRS} は偽の gh が動くときに展開する
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${GH_PRS:-}" | grep -v "^$" || true\nexit 0\n' > "$STUB/gh"
printf '#!/usr/bin/env bash\nprintf %s\\\\n %s\nexit 1\n' "'%s'" "'[{\"check\":\"watchdog-freshness\",\"verdict\":\"ok\",\"detail\":\"x\"}]'" > "$STUB/selfcheck"
# #717: 常駐の見張りは PATH の launchctl list で読む（lib/handoff-state.sh の oe_hs_watchdogs。OE_LAUNCHCTL を通らない）。
# 本物の launchd を読まないよう、失敗するだけの偽物を置く
printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB/launchctl"
chmod +x "$STUB/tmux" "$STUB/gh" "$STUB/selfcheck" "$STUB/launchctl"
export PATH="$STUB:$PATH" OE_HANDOFF_SELFCHECK="$STUB/selfcheck" OE_HANDOFF_TMUX="$STUB/tmux"
export GH_PRS='501 draft=false A の PR'   # open PR は A のもの（作者で絞られない）

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
nck() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  FAIL: $1 (unexpected [$3])"; FAIL=$((FAIL+1)); else echo "  PASS: $1"; PASS=$((PASS+1)); fi; }

as_a()  { CLAUDE_PID=910 CLAUDE_CODE_SESSION_ID=sid-a  TMUX_PANE=%10 "$@"; }
as_b()  { CLAUDE_PID=920 CLAUDE_CODE_SESSION_ID=sid-b  TMUX_PANE=%20 "$@"; }
as_b2() { CLAUDE_PID=921 CLAUDE_CODE_SESSION_ID=sid-b2 TMUX_PANE=%21 "$@"; }
lib() { ( set +e
  # shellcheck source=../lib/lease.sh
  . "$PROJECT_DIR/lib/lease.sh"; "$@" ); }
lease_of() { lib oe_lease_find_by_session "$1" | cut -f1; }
decl_of() { jq -r '.current_generation as $g | .generations[] | select(.generation==$g) | .retire_declaration.handoff // ""' "$OE_LEASE_DIR/$1.json"; }
same() { if cmp -s "$1" "$2"; then echo same; else echo changed; fi; }
n_leases() { find "$OE_LEASE_DIR" -maxdepth 1 -name '*.json' | grep -c . || true; }
BD="$WS/.oe/supervisors/beta"
A_DOCS=("$WS/.oe/handoff.md" "$WS/.oe/START-HERE.md" "$WS/.oe/board.json" "$WS/.oe/board-ledger.jsonl")
B_DOCS=("$BD/handoff.md" "$BD/START-HERE.md" "$BD/board.json" "$BD/board-ledger.jsonl")
hashes() { local f; for f in "$@"; do if [ -f "$f" ]; then shasum -a 256 "$f" | cut -d' ' -f1; else echo "missing"; fi; done; }
n_changed() { # <前の hash の並び（改行区切り）> <ファイル...>
  local before="$1"; shift
  diff <(printf '%s\n' "$before") <(hashes "$@") | grep -c '^>' || true; }
board_data() { # <ファイル> <key の前置き> <Q の番号> — 見本の判断ボードから、問い1枚と作業の表1つのデータを作る
  jq --arg p "$2" --arg q "$3" '
    .sections = [ (.sections[0] | .cards = [ .cards[0] | .key = ($p + .key) | .tag = $q ]),
                  { type: "table", title: "動いている作業",
                    columns: [ {key: "what", label: "作業"}, {key: "state", label: "状態"} ],
                    rows: [ {what: ($p + " の作業"), state: "実行中"} ] } ]' "$EXAMPLE" > "$1.tmp" && mv "$1.tmp" "$1"; }
ledger_asked() { python3 "$LEDGER_PY" add "$1" asked --data "{\"keys\":[\"$2\"],\"from\":\"test\",\"file\":\"q.json\",\"stops\":false,\"route\":\"board\"}" >/dev/null; }

echo "=== (1) 2人が席を取る ==="
rc=0; as_a bash "$BIN/oe-register" root --label cockpit -w "$WS" >/dev/null 2>"$_TMP_DIR/ra.err" || rc=$?
ck  "A（名前なし）が席を取る" "0" "$rc"
rc=0; as_b bash "$BIN/oe-register" root --name beta -w "$WS" >/dev/null 2>"$_TMP_DIR/rb.err" || rc=$?
ck  "B（beta）が席を取る" "0" "$rc"
nck "名前のある2人目には警告を出さない" "$(cat "$_TMP_DIR/rb.err")" "名前の無い統括"
LA="$(lease_of sid-a)"; LB="$(lease_of sid-b)"
ck  "A と B は別々の root の lease" "yes" "$([ -n "$LA" ] && [ -n "$LB" ] && [ "$LA" != "$LB" ] && echo yes || echo no)"
ck  "B の lease の名前" "beta" "$(jq -r '.supervisor_name' "$OE_LEASE_DIR/$LB.json")"
ck  "M3: A のセッション名" "cockpit ws" "$(jq -r '.name' "$HOME/.claude/state/session-title/sid_a.json" 2>/dev/null)"
ck  "M3: B のセッション名" "cockpit ws beta" "$(jq -r '.name' "$HOME/.claude/state/session-title/sid_b.json" 2>/dev/null)"
ck  "登記の label（A）" "cockpit" "$(jq -r '.label' "$OE_DELEGATE_STATE_DIR/4242__10.json")"
ck  "登記の label（B）" "cockpit beta" "$(jq -r '.label' "$OE_DELEGATE_STATE_DIR/4242__20.json")"
mkdir -p "$BD"
# shellcheck disable=SC2016  # backtick は席の宣言の Markdown 記法
printf '# START HERE\n\n鮮度: 2026-12-04 / 現統括: pane `%%10`（統括1代目・2026-12-04 着任）\n' > "$WS/.oe/START-HERE.md"
# shellcheck disable=SC2016  # backtick は席の宣言の Markdown 記法
printf '# START HERE\n\n鮮度: 2026-12-04 / 現統括: pane `%%20`（統括1代目・2026-12-04 着任）\n' > "$BD/START-HERE.md"

echo "=== (2) 2人が引き継ぎ文書を書く（既定の置き場） ==="
# #710: (c)・(d) は (2) の退任の申告を受け継ぐので、prepare が黙って失敗していないことを終了コードと申告で見る
rc=0; as_a bash "$BIN/oe-handoff" prepare -w "$WS" >/dev/null 2>"$_TMP_DIR/pa.err" || rc=$?
ck  "#710: A の prepare は 0 で終わる" "0" "$rc"
rc=0; as_b bash "$BIN/oe-handoff" prepare -w "$WS" >/dev/null 2>"$_TMP_DIR/pb.err" || rc=$?
ck  "#710: B の prepare は 0 で終わる" "0" "$rc"
HAB_A="$(cd -P "$WS/.oe" && pwd)/handoff.md"; HAB_B="$(cd -P "$BD" && pwd)/handoff.md"
ck  "#710: A の lease に A の文書を指す退任の申告がある" "$HAB_A" "$(decl_of "$LA")"
ck  "#710: B の lease に B の文書を指す退任の申告がある" "$HAB_B" "$(decl_of "$LB")"
ckc "A の引き継ぎ文書は .oe/handoff.md" "$(cat "$WS/.oe/handoff.md" 2>/dev/null)" "前任の lease: \`${LA}\`"
ckc "B の引き継ぎ文書は .oe/supervisors/beta/handoff.md" "$(cat "$BD/handoff.md" 2>/dev/null)" "前任の lease: \`${LB}\`"

echo "=== (2c) #710 の (c): A が退任を申告していても、B の文書を渡した take は A の lease を進めない ==="
mkdir -p "$WS/.oe/b-out"; BOUT="$WS/.oe/b-out/handoff.md"; cp "$BD/handoff.md" "$BOUT"
cp "$OE_LEASE_DIR/$LA.json" "$_TMP_DIR/la.c"; cp "$WS/.oe/START-HERE.md" "$_TMP_DIR/sa.c"
rc=0; outc="$(as_b2 bash "$BIN/oe-handoff" take -w "$WS" --board "$WS/.oe/START-HERE.md" --handoff "$BOUT" 2>&1)" || rc=$?
ck  "(c) 1 で止まる" "1" "$rc"
ckc "(c) 申告の文書との食い違いで止まる（名前の検査は通り越す）" "$outc" "が、前任の退任の申告が指す文書（${HAB_A}）と違います"
ck  "(c) A の lease は1バイトも変わらない" "same" "$(same "$_TMP_DIR/la.c" "$OE_LEASE_DIR/$LA.json")"
ck  "(c) A の席の宣言は1バイトも変わらない" "same" "$(same "$_TMP_DIR/sa.c" "$WS/.oe/START-HERE.md")"
# 止まる理由が2つ重なるときは、前任の退任の申告との照合を先に言う（照らす順を逆にすると落ちる・実装SO の指摘）。
# B の lease に BOUT を指す有効な申告を置き、A の後継が BOUT を渡す
BOUT_ABS="$(cd -P "$WS/.oe/b-out" && pwd)/handoff.md"
ck  "(c) 前提: B の lease に BOUT を指す申告を置けた" "0" "$(lib oe_lease_declare_retire "$LB" 920 "$ST" "$BOUT_ABS" >/dev/null 2>&1; echo $?)"
ck  "(c) 前提: B の申告は BOUT を指す" "$BOUT_ABS" "$(decl_of "$LB")"
rc=0; outc2="$(as_b2 bash "$BIN/oe-handoff" take -w "$WS" --board "$WS/.oe/START-HERE.md" --handoff "$BOUT" 2>&1)" || rc=$?
ck  "(c) 2つ重なっても 1 で止まる" "1" "$rc"
ckc "(c) 2つ重なると、前任の退任の申告との食い違いを言う" "$outc2" "が、前任の退任の申告が指す文書（${HAB_A}）と違います"
nck "(c) 2つ重なっても、別の統括の申告の文は出さない" "$outc2" "別の統括（lease"
ck  "(c) 2つ重なっても A の lease は1バイトも変わらない" "same" "$(same "$_TMP_DIR/la.c" "$OE_LEASE_DIR/$LA.json")"
lib oe_lease_declare_retire "$LB" 920 "$ST" "$HAB_B" >/dev/null 2>&1 || true
ck  "(c) B の申告を B の文書へ戻した" "$HAB_B" "$(decl_of "$LB")"
rm -f "$BOUT"; rmdir "$WS/.oe/b-out"

echo "=== (2d) #710 の (d): 1つの文書を指す有効な退任の申告は1つだけ ==="
cp "$WS/.oe/handoff.md" "$_TMP_DIR/ha.d"; cp "$OE_LEASE_DIR/$LB.json" "$_TMP_DIR/lb.d"
rc=0; outd1="$(as_b bash "$BIN/oe-handoff" prepare -w "$WS" --out "$WS/.oe/handoff.md" 2>&1)" || rc=$?
ck  "(d) A が申告した文書を --out に渡した B の prepare は 1 で止まる" "1" "$rc"
ckc "(d) A の lease の ID を出す" "$outd1" "別の統括（lease ${LA}）の有効な退任の申告が"
ck  "(d) 共有の文書は1バイトも変わらない" "same" "$(same "$_TMP_DIR/ha.d" "$WS/.oe/handoff.md")"
ck  "(d) B の lease は1バイトも変わらない" "same" "$(same "$_TMP_DIR/lb.d" "$OE_LEASE_DIR/$LB.json")"
if [ "$WS/.oe/Handoff.md" -ef "$WS/.oe/handoff.md" ]; then
  rc=0; outd2="$(as_b bash "$BIN/oe-handoff" prepare -w "$WS" --out "$WS/.oe/Handoff.md" 2>&1)" || rc=$?
  ck  "(d) 大文字と小文字だけ違うパスでも 1 で止まる" "1" "$rc"
  ckc "(d) 大文字と小文字だけ違うパスでも A の lease の ID を出す" "$outd2" "別の統括（lease ${LA}）の有効な退任の申告が"
  ck  "(d) 大文字と小文字だけ違うパスでも共有の文書は変わらない" "same" "$(same "$_TMP_DIR/ha.d" "$WS/.oe/handoff.md")"
  ck  "(d) 大文字と小文字だけ違うパスでも B の lease は変わらない" "same" "$(same "$_TMP_DIR/lb.d" "$OE_LEASE_DIR/$LB.json")"
else
  echo "  SKIP: (d) 大文字と小文字を区別するファイルシステムなので、大文字と小文字だけ違うパスの場合は回さない"
fi
# lib の関数で、B の lease にも A の文書を指す有効な申告を置く。B の後継が A の席の宣言と A の文書を渡す take も止まる
ck  "(d) B の lease に A の文書を指す申告を置けた" "0" "$(lib oe_lease_declare_retire "$LB" 920 "$ST" "$HAB_A" >/dev/null 2>&1; echo $?)"
cp "$OE_LEASE_DIR/$LA.json" "$_TMP_DIR/la.d"; cp "$WS/.oe/START-HERE.md" "$_TMP_DIR/sa.d"
rc=0; outd3="$(as_b2 bash "$BIN/oe-handoff" take -w "$WS" --board "$WS/.oe/START-HERE.md" --handoff "$WS/.oe/handoff.md" 2>&1)" || rc=$?
ck  "(d) 2つの lease が同じ文書を指していれば take は 1 で止まる" "1" "$rc"
ckc "(d) もう1つの lease の ID を出す" "$outd3" "別の統括（lease ${LB}）の有効な退任の申告がこの文書（${HAB_A}）を指しています"
ck  "(d) A の lease は1バイトも変わらない" "same" "$(same "$_TMP_DIR/la.d" "$OE_LEASE_DIR/$LA.json")"
ck  "(d) A の席の宣言は1バイトも変わらない" "same" "$(same "$_TMP_DIR/sa.d" "$WS/.oe/START-HERE.md")"
# B の申告を B の文書へ戻す（(4) で A が prepare を打ち直すと、A の文書を指す B の申告で止まるため）
lib oe_lease_declare_retire "$LB" 920 "$ST" "$HAB_B" >/dev/null 2>&1 || true
ck  "(d) B の申告を B の文書へ戻した" "$HAB_B" "$(decl_of "$LB")"

echo "=== (3) 2人が判断ボードのデータと台帳を書き、1枚に合わせる ==="
QA="$(python3 "$MERGE_PY" next-number "$WS")"
board_data "$WS/.oe/board.json" "i901_" "$QA"; ledger_asked "$WS/.oe/board-ledger.jsonl" "i901_rollback_window"
QB="$(python3 "$MERGE_PY" next-number "$WS")"
board_data "$BD/board.json" "sup_beta_" "$QB"; ledger_asked "$BD/board-ledger.jsonl" "sup_beta_rollback_window"
ck  "M8: 2人の番号は重ならない" "yes" "$([ "$QA" != "$QB" ] && echo yes || echo no)"
rc=0; python3 "$MERGE_PY" merge "$WS" --header "" >"$_TMP_DIR/m1.out" 2>"$_TMP_DIR/m1.err" || rc=$?; [ -z "${DEBUG_671:-}" ] || cat "$_TMP_DIR/m1.out" "$_TMP_DIR/m1.err" >&2
ck  "M4: 合わせたページは build.py check を通る" "0" "$rc"
MG="$WS/.oe/board-merged.json"
ck  "M4: タブは統括ごとに1つ・段は1つ（#724）" "s0,sbeta" "$(jq -r '[.tabs[] | .key + (if has("row") then "!row" else "" end)] | join(",")' "$MG")"
ck  "M4: A のタブには A のカードだけ" "i901_rollback_window" "$(jq -r '[.sections[] | select(.tab=="s0") | .cards[]?.key] | join(",")' "$MG")"
ck  "M4: B のタブには B のカードだけ" "sup_beta_rollback_window" "$(jq -r '[.sections[] | select(.tab=="sbeta") | .cards[]?.key] | join(",")' "$MG")"
ck  "M4: A のタブには A の部品が元の並びで入る（表も A のもの）" "decisions,table:i901_ の作業" "$(jq -r '[.sections[] | select(.tab=="s0") | .type + (if .type == "table" then ":" + ([.rows[].what] | join("/")) else "" end)] | join(",")' "$MG")"
ck  "M4: B のタブには B の部品が元の並びで入る（表も B のもの）" "decisions,table:sup_beta_ の作業" "$(jq -r '[.sections[] | select(.tab=="sbeta") | .type + (if .type == "table" then ":" + ([.rows[].what] | join("/")) else "" end)] | join(",")' "$MG")"
B0="$(hashes "${B_DOCS[@]}")"
LA_EPOCH0="$(jq -r '.epoch' "$OE_LEASE_DIR/$LA.json")"; LA_GEN0="$(jq -r '.current_generation' "$OE_LEASE_DIR/$LA.json")"

echo "=== (4) A だけが動いても、B の文書は変わらない ==="
rc=0; as_a bash "$BIN/oe-handoff" prepare -w "$WS" >/dev/null 2>"$_TMP_DIR/pa4.err" || rc=$?
ck  "#710: A の2回目の prepare は 0 で終わる" "0" "$rc"
ck  "#710: A の lease に A の文書を指す退任の申告がある（2回目）" "$HAB_A" "$(decl_of "$LA")"
QA2="$(python3 "$MERGE_PY" next-number "$WS")"
jq --arg q "$QA2" '.sections[0].cards += [ .sections[0].cards[0] | .key = "i901_notify" | .tag = $q ]' "$WS/.oe/board.json" > "$WS/.oe/board.json.tmp" && mv "$WS/.oe/board.json.tmp" "$WS/.oe/board.json"
ledger_asked "$WS/.oe/board-ledger.jsonl" "i901_notify"
python3 "$MERGE_PY" merge "$WS" >/dev/null 2>&1 || true
ck  "M1: A の操作のあと、B の文書が変わった数" "0" "$(n_changed "$B0" "${B_DOCS[@]}")"
ck  "M8: 3つ目の番号も重ならない" "3" "$(printf '%s\n' "$QA" "$QB" "$QA2" | sort -u | grep -c .)"
A1="$(hashes "${A_DOCS[@]}")"

echo "=== (5) 負の場合: 何も増えず、何も変わらない ==="
nl0="$(n_leases)"; reg0="$(find "$OE_DELEGATE_STATE_DIR" -name '*.json' | grep -c .)"
rc=0; CLAUDE_PID=930 CLAUDE_CODE_SESSION_ID=sid-x TMUX_PANE=%30 bash "$BIN/oe-register" root --name beta -w "$WS" >/dev/null 2>&1 || rc=$?
ck  "M6: 同じ名前の root は止まる" "1" "$rc"
mkdir -p "$WS/.oe/supervisors/delta"
rc=0; CLAUDE_PID=930 CLAUDE_CODE_SESSION_ID=sid-x TMUX_PANE=%30 bash "$BIN/oe-register" root --name delta -w "$WS" >/dev/null 2>&1 || rc=$?
ck  "M6: フォルダが残る名前の root は止まる" "1" "$rc"
rmdir "$WS/.oe/supervisors/delta"
ck  "M6: 断った root は lease を増やさない" "$nl0" "$(n_leases)"
ck  "M6: 断った root は登記を増やさない" "$reg0" "$(find "$OE_DELEGATE_STATE_DIR" -name '*.json' | grep -c .)"
rc=0; as_b2 bash "$BIN/oe-handoff" take -w "$WS" --board "$WS/.oe/START-HERE.md" --handoff "$BD/handoff.md" >/dev/null 2>&1 || rc=$?
ck  "M6: B の後継が B の引き継ぎ文書と A の席の宣言で take すると止まる" "1" "$rc"
rc=0; as_b bash "$BIN/oe-recover" -w "$WS" --board "$WS/.oe/START-HERE.md" >"$_TMP_DIR/rec.out" 2>&1 || rc=$?
ckc "M6: B が A の席の宣言で recover すると、席の宣言を書き換えないと言う" "$(cat "$_TMP_DIR/rec.out")" "統括の席の宣言ではありません"
# 2つのペインが同時に同じ名前で席を取っても、通るのは1つだけ
( CLAUDE_PID=931 CLAUDE_CODE_SESSION_ID=sid-g1 TMUX_PANE=%31 bash "$BIN/oe-register" root --name gamma -w "$WS" >/dev/null 2>&1; echo "$?" > "$_TMP_DIR/g1.rc" ) &
( CLAUDE_PID=932 CLAUDE_CODE_SESSION_ID=sid-g2 TMUX_PANE=%32 bash "$BIN/oe-register" root --name gamma -w "$WS" >/dev/null 2>&1; echo "$?" > "$_TMP_DIR/g2.rc" ) &
wait
ck  "M6: 同時の同じ名前は1つだけ通る" "1" "$(cat "$_TMP_DIR/g1.rc" "$_TMP_DIR/g2.rc" | grep -c '^0$' | tr -d ' ')"
ck  "M6: gamma の開いた lease は1本" "1" "$(for f in "$OE_LEASE_DIR"/*.json; do jq -r 'select(.state=="open" and (.supervisor_name // "")=="gamma") | .lease_id' "$f"; done | grep -c .)"
for f in "$OE_LEASE_DIR"/*.json; do jq -e '(.supervisor_name // "")=="gamma"' "$f" >/dev/null 2>&1 && lib oe_lease_close "$(jq -r '.lease_id' "$f")" "$(jq -r '.epoch' "$f")" >/dev/null 2>&1; done
rm -f "$OE_DELEGATE_STATE_DIR/4242__31.json" "$OE_DELEGATE_STATE_DIR/4242__32.json"
# shellcheck disable=SC2016  # backtick は席の宣言の Markdown 記法
ck  "M2: 負の場合のあとも A の席の宣言は A" "1" "$(grep -c '現統括: pane `%10`' "$WS/.oe/START-HERE.md")"

echo "=== (6) B が交代する（A の PR と worktree は担当外） ==="
rc=0; as_b bash "$BIN/oe-handoff" prepare -w "$WS" >/dev/null 2>"$_TMP_DIR/pb6.err" || rc=$?
ck  "#710: B の交代の prepare は 0 で終わる" "0" "$rc"
ck  "#710: B の lease に B の文書を指す退任の申告がある（交代の前）" "$HAB_B" "$(decl_of "$LB")"
python3 - "$BD/handoff.md" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
rows = "| PR #501 | 担当外 | 統括（名前なし）の担当 |\n| ws.feature-a | 担当外 | 統括（名前なし）の担当 |\n"
s = s.replace("|  |  |  |\n", rows, 1)
open(p, "w", encoding="utf-8").write(s)
PY
outd="$(as_b bash "$BIN/oe-handoff" start -w "$WS" --dry-run 2>&1)" || true
ckc "start は B の引き継ぎ文書を送る（#710: 正規化した絶対パス）" "$outd" "${HAB_B} を読んで進めて。"
rc=0; outt="$(as_b2 bash "$BIN/oe-handoff" take -w "$WS" --board "$BD/START-HERE.md" --handoff "$HAB_B" 2>&1)" || rc=$?
ck  "B の後継の take は 0 で終わる" "0" "$rc"
ck  "B の lease を進めた" "2" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$LB.json")"
ck  "M3: 交代のあとの B のセッション名" "cockpit ws beta gen2" "$(jq -r '.name' "$HOME/.claude/state/session-title/sid_b2.json" 2>/dev/null)"
ckc "B の後継は cockpit beta として登記した" "$outt" "自分を root として登記した（label cockpit beta）"
rc=0; outr="$(as_b2 bash "$BIN/oe-handoff" retire -w "$WS" --board "$BD/START-HERE.md" 2>&1)" || rc=$?
ck  "B の retire の下見は 0 で終わる（担当外で通る）" "0" "$rc"
ckc "担当外も処分の付いた行に数える" "$outr" "申告の全項目に処分が付いている（2 件）"
nck "A の PR を未処分にしない" "$outr" "PR #501 に処分が付いていない"
nck "A の worktree を未処分にしない" "$outr" "worktree に処分が付いていない"

echo "=== (7) B の操作のあとも、A の文書と lease は変わらない ==="
ck  "M1: B の操作のあと、A の文書が変わった数" "0" "$(n_changed "$A1" "${A_DOCS[@]}")"
ck  "M2: A の lease の epoch" "$LA_EPOCH0" "$(jq -r '.epoch' "$OE_LEASE_DIR/$LA.json")"
ck  "M2: A の lease の generation" "$LA_GEN0" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$LA.json")"

echo "=== (8) 見張りは統括ごとの席の宣言から自分の統括を選ぶ ==="
NOW=2000000000
beat() { jq -cn --arg p "$2" --argjson t "$3" --argjson c "$4" '{ts:$t, context_pct:$c, pane:$p, server_pid:"4242"}' > "$OE_HEARTBEAT_DIR/$1.json"; }
beat sid-a %10 $((NOW - 60)) 41; beat sid-b2 %21 $((NOW - 60)) 22
vit() { OE_BOARD_FILE="$1" OE_VITALS_NOW_EPOCH="$NOW" OE_VITALS_NOTIFY=0 bash "$BIN/oe-vitals" 2>&1; }
outa="$(vit "$WS/.oe/START-HERE.md")"; outb="$(vit "$BD/START-HERE.md")"
ckc "M5: A の見張りは A（ctx 41）" "$outa" "ctx=41%"
ckc "M5: B の見張りは B の後継（ctx 22）" "$outb" "ctx=22%"
fake_proc_del 910
outa="$(vit "$WS/.oe/START-HERE.md")"
ckc "M5: A が死んだら、A の見張りは A の death を出す" "$outa" "lease ${LA}"
nck "M5: A の見張りは B へ乗り換えない" "$outa" "lease ${LB}"
fake_proc_add 910 "$ST" claude ttys910 910

echo "=== (9) 誤回収をしない ==="
python3 "$LEDGER_PY" add "$WS/.oe/board-ledger.jsonl" answered --data '{"where":"conversation","words":"","keys":[]}' >/dev/null
RID="$(tail -1 "$WS/.oe/board-ledger.jsonl" | jq -r '.id')"
rc=0; python3 "$LEDGER_PY" collect "$WS/.oe/board-ledger.jsonl" --board "$WS/.oe/board.json" --key sup_beta_rollback_window --choice week --via conversation --round "$RID" >/dev/null 2>&1 || rc=$?
ck  "M7: B の key を A の台帳に回収しようとすると断られる" "1" "$rc"
ck  "M7: 断ったときは A の台帳に collected が増えない" "0" "$(grep -c '"type": *"collected"' "$WS/.oe/board-ledger.jsonl" || true)"

echo "=== (10) key を重ねると合わせたページの検査で止まる ==="
cp "$BD/board.json" "$_TMP_DIR/b.keep"
jq '.sections[0].cards[0].key = "i901_rollback_window"' "$_TMP_DIR/b.keep" > "$BD/board.json"
rc=0; outm="$(python3 "$MERGE_PY" merge "$WS" 2>&1)" || rc=$?
ck  "M4: A と同じ key を B に書くと止まる" "1" "$rc"
ckc "M4: E-C1 で止まる" "$outm" "E-C1"
cp "$_TMP_DIR/b.keep" "$BD/board.json"

echo "=== (11) B をやめる（1人に戻る） ==="
A3="$(hashes "${A_DOCS[@]}")"
mv "$BD/board.json" "$BD/board.closed.json"
lib oe_lease_close "$LB" "$(jq -r '.epoch' "$OE_LEASE_DIR/$LB.json")" >/dev/null 2>&1 || true
python3 "$MERGE_PY" merge "$WS" >/dev/null 2>&1 || true
ck  "1人に戻ると、合わせたページは A のデータと同じ" "$(shasum -a 256 "$WS/.oe/board.json" | cut -d' ' -f1)" "$(shasum -a 256 "$MG" | cut -d' ' -f1)"
QN="$(python3 "$MERGE_PY" next-number "$WS")"
ck  "M8: やめた統括の番号も使い直さない" "4" "$(printf '%s\n' "$QA" "$QB" "$QA2" "$QN" | sort -u | grep -c .)"
rc=0; CLAUDE_PID=930 CLAUDE_CODE_SESSION_ID=sid-x TMUX_PANE=%30 bash "$BIN/oe-register" root --name beta -w "$WS" >/dev/null 2>&1 || rc=$?
ck  "やめた統括の名前は、フォルダが残るので使い直せない" "1" "$rc"
ck  "M1: B をやめても A の文書は変わらない" "0" "$(n_changed "$A3" "${A_DOCS[@]}")"

echo "=== (12) #710 の (d) の続き: 退任した generation の申告と期限の切れた申告は、同じ文書でも正しい交代を止めない ==="
for p in 940 941 942 943; do fake_proc_add "$p" "$ST" claude "ttys${p}" "$p"; done
fake_pane_add %40 /dev/ttys940   # A の後継のペイン
E1="$(lib oe_lease_create supervisor cockpit "$WS" "" 1 "" eta)"; lib oe_lease_bind "$E1" 0 941 "$ST" claude
OE_LEASE_NOW_EPOCH="$(( $(date +%s) - 7200 ))" lib oe_lease_declare_retire "$E1" 941 "$ST" "$HAB_A"
ck  "(12) 期限の切れた申告を置いた" "expired" "$(lib oe_lease_declaration_state "$(cat "$OE_LEASE_DIR/$E1.json")" "$HAB_A")"
T1="$(lib oe_lease_create supervisor cockpit "$WS" "" 1 "" theta)"; lib oe_lease_bind "$T1" 0 942 "$ST" claude
lib oe_lease_declare_retire "$T1" 942 "$ST" "$HAB_A"
lib oe_lease_advance "$T1" "$(lib oe_lease_epoch "$T1")" planned 943 "$ST" claude "$HAB_A" >/dev/null
ck  "(12) 退任した generation に申告が残る" "$HAB_A" "$(jq -r '.generations[] | select(.generation==1) | .retire_declaration.handoff // ""' "$OE_LEASE_DIR/$T1.json")"
rc=0; as_a bash "$BIN/oe-handoff" prepare -w "$WS" >/dev/null 2>"$_TMP_DIR/pa12.err" || rc=$?
ck  "(12) A の prepare は止まらない" "0" "$rc"
ck  "(12) 同じ文書を指す有効な申告は A のものだけ" "$LA" "$(lib oe_lease_declarations_for "$HAB_A")"
la_gen="$(jq -r '.current_generation' "$OE_LEASE_DIR/$LA.json")"
rc=0; out12="$(CLAUDE_PID=940 CLAUDE_CODE_SESSION_ID=sid-a2 TMUX_PANE=%40 bash "$BIN/oe-handoff" take -w "$WS" --board "$WS/.oe/START-HERE.md" --handoff "$HAB_A" 2>&1)" || rc=$?
ck  "(12) A の後継の take は 0 で終わる" "0" "$rc"
ckc "(12) A の退任の申告を確かめた" "$out12" "前任（lease ${LA} の generation ${la_gen}）の退任の申告を確かめた"
ck  "(12) A の lease を進めた" "$((la_gen + 1))" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$LA.json")"

echo "=== (13) #727: 名前が要るワークスペースの、名前の無い統括 ==="
# この時点で WS には名前のある開いた統括の lease（eta・theta）があるので、名前が要る。
ckc "(13) (12) の A の後継の take は、名前を付ける案内を診断として出す" "$out12" "--- 診断 ---"
ckc "(13) 診断は oe register rename を案内する" "$out12" "oe register rename --name"
for p in 950 951 952; do fake_proc_add "$p" "$ST" claude "ttys${p}" "$p"; done
fake_pane_add %50 /dev/ttys950; fake_pane_add %51 /dev/ttys951; fake_pane_add %52 /dev/ttys952
reg_has() { [ -f "$OE_DELEGATE_STATE_DIR/4242__${1#%}.json" ] && echo yes || echo no; }
n0="$(n_leases)"
rc=0; out13="$(CLAUDE_PID=950 CLAUDE_CODE_SESSION_ID=sid-n1 TMUX_PANE=%50 bash "$BIN/oe-register" root --label cockpit -w "$WS" 2>&1)" || rc=$?
ck  "(13) 新しく席を取る名前の無い root は exit 1" "1" "$rc"
ck  "(13) 断った root は登記を書かない" "no" "$(reg_has %50)"
ck  "(13) 断った root は lease を作らない" "$n0" "$(n_leases)"
ckc "(13) 交代の後継には take を先に案内する" "$out13" "oe handoff take"
ckc "(13) 新しく立てるなら --name を案内する" "$out13" "oe register root --name"
ckc "(13) 登記もしていないと出す" "$out13" "登記もしていません"
rc=0; out13b="$(env -u CLAUDE_PID -u CLAUDE_CODE_SESSION_ID TMUX_PANE=%51 bash "$BIN/oe-register" root --label cockpit -w "$WS" 2>&1)" || rc=$?
ck  "(13) lease を作れない環境では、いままでどおり登記だけで続ける" "0" "$rc"
ck  "(13) lease を作れない環境の root は登記を書く" "yes" "$(reg_has %51)"
ckc "(13) lease を作れない環境でも、名前が要るワークスペースでは警告する" "$out13b" "警告"
ck  "(13) lease を作れない環境の root は lease を作らない" "$n0" "$(n_leases)"
rc=0; out13e="$(CLAUDE_PID=940 CLAUDE_CODE_SESSION_ID=sid-a2 TMUX_PANE=%40 bash "$BIN/oe-register" root --label cockpit -w "$WS" --force 2>&1)" || rc=$?
ck  "(13) lease のある名前の無い統括が root を打ち直しても止まらない" "0" "$rc"
ckc "(13) 打ち直しには名前を付ける案内を診断として出す" "$out13e" "診断: このワークスペースでは統括に名前が要ります"
nck "(13) 名前が要るワークスペースでは、前の「2人目は --name」の警告を出さない" "$out13e" "2人目は --name を付けて"
WS13="$_TMP_DIR/ws13"; mkdir -p "$WS13/.oe"
mkdir "$OE_LEASE_DIR/.names.lock"; printf '%s' "$$" > "$OE_LEASE_DIR/.names.lock/pid"
rc=0; out13c="$(OE_LEASE_LOCK_RETRY=2 CLAUDE_PID=952 CLAUDE_CODE_SESSION_ID=sid-n3 TMUX_PANE=%52 bash "$BIN/oe-register" root --label cockpit -w "$WS13" 2>&1)" || rc=$?
ck  "(13) 名前のロックが取れなければ、名前が要らないワークスペースでも exit 1" "1" "$rc"
ck  "(13) ロックが取れなかった root は登記を書かない" "no" "$(reg_has %52)"
ckc "(13) ロックが取れなければ、もう一度打つように出す" "$out13c" "もう一度打って"
rm -rf "$OE_LEASE_DIR/.names.lock"
rc=0; out13d="$(CLAUDE_PID=952 CLAUDE_CODE_SESSION_ID=sid-n3 TMUX_PANE=%52 bash "$BIN/oe-register" root --label cockpit -w "$WS13" 2>&1)" || rc=$?
ck  "(13) 名前が要らないワークスペースでは、名前の無い root が通る" "0" "$rc"
ck  "(13) 名前の無い root も登記を書く" "yes" "$(reg_has %52)"
ckc "(13) 名前の無い root は登記の前に lease を作る" "$out13d" "を自分の lease にしました（root）"
ck  "(13) 作った lease はこのワークスペースの名前の無い統括の lease" "supervisor/" "$(CLAUDE_CODE_SESSION_ID=sid-n3 bash "$BIN/oe-lease" whoami 2>/dev/null | jq -r '[.kind, (.supervisor_name // "")] | join("/")')"
ck  "(13) lease を作ったのは登記より前（登記の出力より前に lease の行がある）" "lease-first" "$(printf '%s\n' "$out13d" | awk '/を自分の lease にしました/ && !r {print "lease-first"; exit} /registered .* as root/ {r=1}')"

echo "=== (14) #727 I1-3: 付け替えの途中と、付け替えで閉じた置き場に気付く（root・prepare・start・take・retire） ==="
# 付け替えの記録と閉じた印は lib の関数で直に置く（書き込む verb は I1-4 で入る）。別のワークスペースで、名前 rho の統括
# （ペイン %60・pid 960）と、その後継（ペイン %61・pid 961）を使う。PR は無いことにする（retire の処分の検査を通すため）。
W14="$_TMP_DIR/ws14"; mkdir -p "$W14/.oe"
git -C "$W14" init -q
git -C "$W14" -c user.email=t@t -c user.name=t commit -q --allow-empty -m 'chore: init'
W14P="$(cd -P "$W14" && pwd -P)"
for p in 960 961; do fake_proc_add "$p" "$ST" claude "ttys${p}" "$p"; done
fake_pane_add %60 /dev/ttys960; fake_pane_add %61 /dev/ttys961
as_r()  { GH_PRS="" CLAUDE_PID=960 CLAUDE_CODE_SESSION_ID=sid-r  TMUX_PANE=%60 "$@"; }
as_r2() { GH_PRS="" CLAUDE_PID=961 CLAUDE_CODE_SESSION_ID=sid-r2 TMUX_PANE=%61 "$@"; }
lib_sd() { ( set +e
  # shellcheck source=../lib/supervisor-dir.sh
  . "$PROJECT_DIR/lib/supervisor-dir.sh"; "$@" ); }
rc=0; as_r bash "$BIN/oe-register" root --name rho -w "$W14" >/dev/null 2>&1 || rc=$?
ck  "(14) 前置き: rho が席を取る" "0" "$rc"
LR="$(lease_of sid-r)"
RD="$W14/.oe/supervisors/rho"; mkdir -p "$RD"; RDP="$W14P/.oe/supervisors/rho"
# shellcheck disable=SC2016  # backtick は席の宣言の Markdown 記法
printf '# START HERE\n\n鮮度: 2026-12-04 / 現統括: pane `%%60`（統括1代目・2026-12-04 着任）\n' > "$RD/START-HERE.md"
RJ="$W14/.oe/.supervisor-rename-$LR.json"
rj() { # <段> — rho の lease の付け替えの記録を置く（前の記録は消す）
  rm -f "$RJ"
  lib_sd oe_supervisor_rename_journal create "$W14" "$LR" "$(jq -cn --arg l "$LR" --arg p "$1" --arg b "$RD/START-HERE.md" \
    '{lease_id:$l, generation:1, nonce:"n14", pid:999999, old_name:"rho", new_name:"sigma", board:$b, files:["START-HERE.md"], phase:$p}')" >/dev/null; }
hold14() { # rho の lease の記録の横のロックを、別のプロセスで持つ
  rm -f "$_TMP_DIR/h14.ready"
  bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_hold "$2" "$3" 0 || exit 9; : > "$4"; exec sleep 30' _ "$PROJECT_DIR" "$W14" "$LR" "$_TMP_DIR/h14.ready" &
  H14=$!
  for _ in $(seq 1 50); do [ -e "$_TMP_DIR/h14.ready" ] && break; sleep 0.1; done; }
unhold14() { kill "$H14" 2>/dev/null || true; wait "$H14" 2>/dev/null || true; }
yn() { if [ -e "$1" ]; then echo yes; else echo no; fi; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

echo "  -- oe register root --"
REG60="$OE_DELEGATE_STATE_DIR/4242__60.json"; R0="$(sha "$REG60")"
rj copying
rc=0; o="$(as_r bash "$BIN/oe-register" root --name rho -w "$W14" --force 2>&1)" || rc=$?
ck  "(14) root: 途中で止まった付け替えがあれば exit 1" "1" "$rc"
ckc "(14) root: 途中で止まっていると出す" "$o" "統括の名前の付け替え（rho から sigma へ）が途中で止まっています"
ckc "(14) root: 戻すか終えるコマンドを出す" "$o" "oe register rename --name sigma --board $RD/START-HERE.md を打つと"
ckc "(14) root: lease も登記も書いていないと出す" "$o" "lease も登記も書いていません"
ck  "(14) root: 登記を書き換えない" "$R0" "$(sha "$REG60")"
rm -f "$RJ"; hold14
rc=0; o="$(as_r bash "$BIN/oe-register" root --name rho -w "$W14" --force 2>&1)" || rc=$?
ck  "(14) root: 記録がまだ無くても、ロックをほかが持っていれば exit 1" "1" "$rc"
ckc "(14) root: 記録がまだ無いので、ロックをほかの処理が持っていると出す" "$o" "lease ${LR} の付け替えの記録の横のロックを、ほかの処理が持っています"
unhold14
rj closed
rc=0; o="$(as_r bash "$BIN/oe-register" root --name rho -w "$W14" --force 2>&1)" || rc=$?
ck  "(14) root: 段が closed なら止まらない" "0" "$rc"
ckc "(14) root: 表示の反映が済んでいないと診断を出す" "$o" "診断: 統括の名前の付け替え（rho から sigma へ）のあと、表示の反映"
rm -f "$RJ"

echo "  -- oe handoff prepare --"
rj copying
rc=0; o="$(as_r bash "$BIN/oe-handoff" prepare -w "$W14" 2>&1)" || rc=$?
ck  "(14) prepare: 途中で止まった付け替えがあれば exit 1" "1" "$rc"
ckc "(14) prepare: 途中で止まっていると出す" "$o" "途中で止まっています（lease ${LR}・段 copying）"
ckc "(14) prepare: 何も書いていないと出す" "$o" "prepare は何も書いていません"
ck  "(14) prepare: 引き継ぎ文書を書かない" "no" "$(yn "$RD/handoff.md")"
ck  "(14) prepare: 退任の申告を書かない" "" "$(decl_of "$LR")"
rj closed
rc=0; o="$(as_r bash "$BIN/oe-handoff" prepare -w "$W14" 2>&1)" || rc=$?
ck  "(14) prepare: 段が closed なら止まらない" "0" "$rc"
ckc "(14) prepare: 段が closed なら診断を出す" "$o" "表示の反映（セッション名と登記の label）が済んでいません"
ck  "(14) prepare: 段が closed なら引き継ぎ文書を書く" "yes" "$(yn "$RD/handoff.md")"
rm -f "$RJ"
rc=0; o="$(as_r bash "$BIN/oe-handoff" prepare -w "$W14" --out "$RD/.x.md" 2>&1)" || rc=$?
ck  "(14) prepare: 統括のフォルダの . で始まる名前の出力先は exit 1" "1" "$rc"
ckc "(14) prepare: . で始まる名前は使えないと出す" "$o" "引き継ぎ文書の名前（.x.md）が . で始まります"
ck  "(14) prepare: . で始まる名前のファイルを作らない" "no" "$(yn "$RD/.x.md")"
lib_sd oe_supervisor_closed_write "$W14/.oe" "$(jq -cn --arg l "$LR" '{new_name:"rho", lease_id:$l, closed:["START-HERE.md","handoff.md"]}')"
rc=0; o="$(as_r bash "$BIN/oe-handoff" prepare -w "$W14" --out "$W14/.oe/handoff.md" 2>&1)" || rc=$?
ck  "(14) prepare: 付け替えで閉じた置き場の文書には exit 1" "1" "$rc"
ckc "(14) prepare: 閉じた置き場の新しいパスを出す" "$o" "新しいパスは $RDP/handoff.md です。"
ck  "(14) prepare: 閉じた置き場に文書を作らない" "no" "$(yn "$W14/.oe/handoff.md")"

echo "  -- oe handoff start --"
rc=0; o="$(as_r bash "$BIN/oe-handoff" start -w "$W14" --handoff "$W14/.oe/handoff.md" --dry-run 2>&1)" || rc=$?
ck  "(14) start: 閉じた置き場の古いパス（ファイルが無い）は exit 1" "1" "$rc"
ckc "(14) start: 古いパスが無くても新しいパスを出す" "$o" "新しいパスは $RDP/handoff.md です。"
: > "$W14/.oe/handoff.md"
rc=0; o="$(as_r bash "$BIN/oe-handoff" start -w "$W14" --handoff "$W14/.oe/handoff.md" --dry-run 2>&1)" || rc=$?
ck  "(14) start: 古いパスに作り直された文書も exit 1" "1" "$rc"
ckc "(14) start: 作り直された文書でも新しいパスを出す" "$o" "新しいパスは $RDP/handoff.md です。"
rm -f "$W14/.oe/handoff.md" "$W14/.oe/.renamed-to"
rc=0; o="$(as_r bash "$BIN/oe-handoff" start -w "$W14" --handoff "$RD/.x.md" --dry-run 2>&1)" || rc=$?
ck  "(14) start: . で始まる名前の文書は exit 1" "1" "$rc"
ckc "(14) start: . で始まる名前は使えないと出す" "$o" "が . で始まります"
rj copying
rc=0; o="$(as_r bash "$BIN/oe-handoff" start -w "$W14" --dry-run 2>&1)" || rc=$?
ck  "(14) start: 自分の lease の付け替えが途中で止まっていれば exit 1" "1" "$rc"
ckc "(14) start: 途中で止まっていると出す" "$o" "途中で止まっています（lease ${LR}・段 copying）"
rm -f "$RJ"
rc=0; o="$(as_r bash "$BIN/oe-handoff" start -w "$W14" --dry-run 2>&1)" || rc=$?
ck  "(14) start: 陽性対照: 記録も閉じた印も無ければ送る" "0" "$rc"
ckc "(14) start: 陽性対照: 自分の引き継ぎ文書を送る" "$o" "$RDP/handoff.md を読んで進めて。"

echo "  -- oe handoff take --"
G0="$(jq -r '.current_generation' "$OE_LEASE_DIR/$LR.json")"; S0="$(sha "$RD/START-HERE.md")"
REG61="$OE_DELEGATE_STATE_DIR/4242__61.json"
rj copying
rc=0; o="$(as_r2 bash "$BIN/oe-handoff" take -w "$W14" --board "$RD/START-HERE.md" --handoff "$RDP/handoff.md" 2>&1)" || rc=$?
ck  "(14) take: 前任の lease の付け替えが途中で止まっていれば exit 1" "1" "$rc"
ck  "(14) take: lease を進めない" "$G0" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$LR.json")"
ck  "(14) take: 席の宣言を書き換えない" "$S0" "$(sha "$RD/START-HERE.md")"
ck  "(14) take: 登記を書かない" "no" "$(yn "$REG61")"
ckc "(14) take: 後継は付け替えを打てないので、前任に打ってもらうよう出す" "$o" "後継はこの付け替えを打てません。前任に oe register rename --name sigma"
ckc "(14) take: owner に確かめて lease を自分に結ぶ道を出す" "$o" "oe lease bind --owner-confirmed ${LR}"
rm -f "$RJ"; hold14
rc=0; o="$(as_r2 bash "$BIN/oe-handoff" take -w "$W14" --board "$RD/START-HERE.md" --handoff "$RDP/handoff.md" 2>&1)" || rc=$?
ck  "(14) take: ロックをほかが持っていれば exit 1 で lease を進めない" "1:$G0" "$rc:$(jq -r '.current_generation' "$OE_LEASE_DIR/$LR.json")"
ckc "(14) take: 記録がまだ無いので、ロックをほかの処理が持っていると出す" "$o" "lease ${LR} の付け替えの記録の横のロックを、ほかの処理が持っています"
unhold14
rj closed
rc=0; o="$(as_r2 bash "$BIN/oe-handoff" take -w "$W14" --board "$RD/START-HERE.md" --handoff "$RDP/handoff.md" 2>&1)" || rc=$?
ck  "(14) take: 段が closed なら進める" "0:$((G0 + 1))" "$rc:$(jq -r '.current_generation' "$OE_LEASE_DIR/$LR.json")"
ckc "(14) take: 段が closed なら診断を出す" "$o" "表示の反映（セッション名と登記の label）が済んでいません"
ckc "(14) take: 中で起こす oe-register は、take が持つロックを受け継いで止まらない" "$o" "自分を root として登記した（label cockpit rho）"
ck  "(14) take: 後継を登記した" "cockpit rho" "$(jq -r '.label' "$REG61" 2>/dev/null)"

echo "  -- oe handoff retire --"
rj copying
rc=0; o="$(as_r2 bash "$BIN/oe-handoff" retire -w "$W14" --board "$RD/START-HERE.md" 2>&1)" || rc=$?
ck  "(14) retire: 途中で止まった付け替えがあれば exit 1" "1" "$rc"
ckc "(14) retire: 閉じられない理由に出す" "$(printf '%s\n' "$o" | sed -n '/--- 閉じられない理由 ---/,/--- 申告と機械の検査の食い違い ---/p')" "途中で止まっています（lease ${LR}・段 copying）"
rj closed
rc=0; o="$(as_r2 bash "$BIN/oe-handoff" retire -w "$W14" --board "$RD/START-HERE.md" 2>&1)" || rc=$?
# 下見の終了コードは、引き継ぎ文書の自己申告の表（この節では書いていない）でも決まるので、付け替えの行だけを見る。
nck "(14) retire: 段が closed なら、閉じられない理由に付け替えを入れない" "$(printf '%s\n' "$o" | sed -n '/--- 閉じられない理由 ---/,/--- 申告と機械の検査の食い違い ---/p')" "統括の名前の付け替え"
ckc "(14) retire: 段が closed なら、後継が引き受けるものの節に診断を出す" "$(printf '%s\n' "$o" | sed -n '/--- 後継が引き受けるもの/,/--- 閉じられない理由 ---/p')" "表示の反映（セッション名と登記の label）が済んでいません"
rm -f "$RJ"

echo "=== (15) #727 M9: 名前の無い統括に名前 alpha を付けたあと、ふだんの操作が新しい置き場で通る ==="
# 別のワークスペースで、名前の無い統括 P（ペイン %70・pid 970）と名前 beta の統括 Q（%80・980）を立て、P に名前を付ける。
# P の子（lease のある子 %72・972 と、登記だけの子 %73・973）、P の後継（%71・971）、後継が別のペインで復帰した形（%74・974）
# を使う。PR は無いことにする。確かめる順は (c)(d)(b)(e)(a)(f)（交代の前に、P のペインで決まるものを見る）。
W15="$_TMP_DIR/ws15"; mkdir -p "$W15/.oe"
git -C "$W15" init -q
git -C "$W15" -c user.email=t@t -c user.name=t commit -q --allow-empty -m 'chore: init'
W15P="$(cd -P "$W15" && pwd -P)"
for p in 970 971 972 973 974 980; do fake_proc_add "$p" "$ST" claude "ttys${p}" "$p"; done
for p in 70 71 72 73 74 80; do fake_pane_add "%$p" "/dev/ttys9$p"; done
as_p()  { GH_PRS="" CLAUDE_PID=970 CLAUDE_CODE_SESSION_ID=sid-p  TMUX_PANE=%70 "$@"; }
as_p2() { GH_PRS="" CLAUDE_PID=971 CLAUDE_CODE_SESSION_ID=sid-p2 TMUX_PANE=%71 "$@"; }
as_q()  { GH_PRS="" CLAUDE_PID=980 CLAUDE_CODE_SESSION_ID=sid-q  TMUX_PANE=%80 "$@"; }
rc=0; as_p bash "$BIN/oe-register" root --label cockpit -w "$W15" >/dev/null 2>&1 || rc=$?
ck  "(15) 前置き: P（名前なし）が席を取る" "0" "$rc"
rc=0; as_q bash "$BIN/oe-register" root --name beta -w "$W15" >/dev/null 2>&1 || rc=$?
ck  "(15) 前置き: Q（beta）が席を取る" "0" "$rc"
LP="$(lease_of sid-p)"; LQ="$(lease_of sid-q)"
QD="$W15/.oe/supervisors/beta"; mkdir -p "$QD"
# shellcheck disable=SC2016  # backtick は席の宣言の Markdown 記法
printf '# START HERE\n\n鮮度: 2026-12-04 / 現統括: pane `%%70`（統括1代目・2026-12-04 着任）\n' > "$W15/.oe/START-HERE.md"
# shellcheck disable=SC2016  # backtick は席の宣言の Markdown 記法
printf '# START HERE\n\n鮮度: 2026-12-04 / 現統括: pane `%%80`（統括1代目・2026-12-04 着任）\n' > "$QD/START-HERE.md"
QP="$(python3 "$MERGE_PY" next-number "$W15")"
board_data "$W15/.oe/board.json" "i915_" "$QP"; ledger_asked "$W15/.oe/board-ledger.jsonl" "i915_rollback_window"
QQ="$(python3 "$MERGE_PY" next-number "$W15")"
board_data "$QD/board.json" "sup_beta_" "$QQ"; ledger_asked "$QD/board-ledger.jsonl" "sup_beta_rollback_window"
CARDS0="$(jq -r '[.sections[].cards[]? | .key + ":" + .tag] | join(",")' "$W15/.oe/board.json")"
CL15="$(lib oe_lease_create delegation "#915" "$W15" "$LP" 1)"
lib oe_lease_claim "$CL15" 0 972 "$ST" claude sid-c15 >/dev/null 2>&1 || true
# shellcheck source=../lib/delegate-registry.sh
( . "$PROJECT_DIR/lib/delegate-registry.sh"; oe_reg_record %73 "#916" "$W15" %70 ) >/dev/null 2>&1 || true
rc=0; o="$(as_p bash "$BIN/oe-register" rename --name alpha --board "$W15/.oe/START-HERE.md" -w "$W15" 2>&1)" || rc=$?
ck  "(15) P が名前 alpha を付ける" "0" "$rc"
ck  "(15) Q の lease の名前は beta のまま" "beta" "$(jq -r '.supervisor_name' "$OE_LEASE_DIR/$LQ.json")"
PD="$W15/.oe/supervisors/alpha"; PDP="$W15P/.oe/supervisors/alpha"
ck  "(15) 席の宣言と判断ボードのデータは新しい置き場にある" "yes:yes:no" "$(yn "$PD/START-HERE.md"):$(yn "$PD/board.json"):$(yn "$W15/.oe/board.json")"

echo "  -- (c) 合わせ直し --"
rc=0; python3 "$MERGE_PY" merge "$W15" --header alpha >"$_TMP_DIR/m15.out" 2>"$_TMP_DIR/m15.err" || rc=$?
ck  "(15c) merge --header alpha は通る（合わせたページは build.py check を通る）" "0" "$rc"
M15="$PD/board-merged.json"
ck  "(15c) タブは alpha と beta" "salpha,sbeta" "$(jq -r '[.tabs[].key] | sort | join(",")' "$M15" 2>/dev/null)"
ck  "(15c) alpha のタブのカードの key と番号は付け替えの前と同じ" "$CARDS0" "$(jq -r '[.sections[] | select(.tab=="salpha") | .cards[]? | .key + ":" + .tag] | join(",")' "$M15" 2>/dev/null)"

echo "  -- (d) 付け替えの前に案内したカードの答えの回収 --"
python3 "$LEDGER_PY" add "$PD/board-ledger.jsonl" answered --data '{"where":"conversation","words":"","keys":[]}' >/dev/null
RID15="$(tail -1 "$PD/board-ledger.jsonl" | jq -r '.id')"
# 回収の前に、その回の read（保存先を読んだ）を書く。read が無いと、collect は E-B4 で断る（#770）
python3 "$LEDGER_PY" add "$PD/board-ledger.jsonl" read --data "{\"round\":\"$RID15\",\"url\":\"https://example.invalid/board\",\"count\":0}" >/dev/null
rc=0; python3 "$LEDGER_PY" collect "$PD/board-ledger.jsonl" --board "$PD/board.json" --key i915_rollback_window --choice week --via conversation --round "$RID15" >/dev/null 2>&1 || rc=$?
ck  "(15d) 同じ key で、新しい置き場の台帳へ回収できる" "0" "$rc"
ck  "(15d) 新しい置き場の台帳に collected が1件" "1" "$(grep -c '"type": *"collected"' "$PD/board-ledger.jsonl" || true)"

echo "  -- (b) 子から親へ送る宛先 --"
STUB15="$_TMP_DIR/stub15"; mkdir -p "$STUB15"; SENT15="$_TMP_DIR/sent15.log"; : > "$SENT15"
cat > "$STUB15/tmux" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = send-keys ]; then printf '%s\n' "\$*" >> "$SENT15"; exit 0; fi
exec bash "$STUB/tmux" "\$@"
EOF
WEZ15="$_TMP_DIR/wez15.log"; : > "$WEZ15"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 0\n' "$WEZ15" > "$STUB15/wez"
chmod +x "$STUB15/tmux" "$STUB15/wez"
sent_to15() { awk '{for (i=1;i<=NF;i++) if ($i=="-t") {print $(i+1); exit}}' <(grep -- '-l' "$SENT15" | tail -1); }
NOW15="$(date +%s)"
jq -cn --arg p %70 --argjson t "$NOW15" '{ts:$t, context_pct:10, pane:$p, server_pid:"4242"}' > "$OE_HEARTBEAT_DIR/sid-p.json"
: > "$SENT15"; rc=0; o="$(PATH="$STUB15:$PATH" OE_SEND_FINALIZE=0 OE_SEND_ENTER_DELAY=0 OE_LEASE_ID="$CL15" OE_GENERATION=1 TMUX_PANE=%72 bash "$BIN/oe-send" --to-parent "report" 2>&1)" || rc=$?
ck  "(15b) OE_LEASE_ID を持つ子の --to-parent は P のペインへ送る" "0:%70" "$rc:$(sent_to15)"
: > "$SENT15"; rc=0; o="$(PATH="$STUB15:$PATH" OE_SEND_FINALIZE=0 OE_SEND_ENTER_DELAY=0 PARENT_TMUX_PANE=%70 TMUX_PANE=%73 bash "$BIN/oe-send" --to-parent "report" 2>&1)" || rc=$?
ck  "(15b) 登記だけの子の --to-parent も P のペインへ送る" "0:%70" "$rc:$(sent_to15)"

echo "  -- (e) 見張りの表示と、知らせの重なりの key --"
vall15() { PATH="$STUB15:$PATH" OE_VITALS_NOW_EPOCH="$NOW15" bash "$BIN/oe-vitals" --all 2>&1; }
o="$(vall15)"
ckc "(15e) 見張りの表示は <ワークスペース>/alpha" "$o" "ws15/alpha"
nck "(15e) 見張りの表示に P の名前なしの行は出ない" "$o" "ws15/名前なし"
fake_proc_del 970
: > "$WEZ15"; o="$(vall15)"
ck  "(15e) P が死んだら1回知らせる" "1" "$(grep -c 'ws15/alpha' "$WEZ15" || true)"
ckc "(15e) 知らせの重なりの key は lease・generation・binding で、名前を含まない（付け替えの前と同じ形）" "$(cat "$OE_EVENT_DIR/oe-vitals/seen" 2>/dev/null)" "death|${LP}|1|970|$(printf '%s' "$ST" | tr -s ' ')"
: > "$WEZ15"; o="$(vall15)"
ck  "(15e) 同じ死は二度知らせない" "0" "$(grep -c 'ws15/alpha' "$WEZ15" || true)"
fake_proc_add 970 "$ST" claude ttys970 970

echo "  -- (a) 交代（prepare・start・take・retire） --"
rc=0; o="$(as_p bash "$BIN/oe-handoff" prepare -w "$W15" 2>&1)" || rc=$?
ck  "(15a) P の prepare は通る" "0" "$rc"
ck  "(15a) 引き継ぎ文書は新しい置き場に書く" "yes:no" "$(yn "$PD/handoff.md"):$(yn "$W15/.oe/handoff.md")"
ck  "(15a) 退任の申告は新しい置き場の文書を指す" "$PDP/handoff.md" "$(decl_of "$LP")"
# 自己申告の表に1行書く（retire は表に項目が無いと通さない。(6) と同じ）
python3 - "$PD/handoff.md" <<'PY15'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace("|  |  |  |\n", "| 判断ボードの未回収のカード | 引き継ぐ | 新しい置き場の台帳で回収する |\n", 1)
open(p, "w", encoding="utf-8").write(s)
PY15
o="$(as_p bash "$BIN/oe-handoff" start -w "$W15" --dry-run 2>&1)" || true
ckc "(15a) start は新しい置き場の文書を送る" "$o" "${PDP}/handoff.md を読んで進めて。"
rc=0; o="$(as_p2 bash "$BIN/oe-handoff" take -w "$W15" --board "$PD/START-HERE.md" --handoff "$PDP/handoff.md" 2>&1)" || rc=$?
ck  "(15a) 後継の take は通る" "0" "$rc"
ck  "(15a) lease を進めた" "2" "$(jq -r '.current_generation' "$OE_LEASE_DIR/$LP.json")"
ck  "(15a) 後継のセッション名と要求の ID（名前つき）" "cockpit ws15 alpha gen2|$LP:2:alpha" "$(jq -r '"\(.name)|\(.request_id)"' "$HOME/.claude/state/session-title/sid_p2.json" 2>/dev/null)"
ckc "(15a) 後継は cockpit alpha として登記した" "$o" "自分を root として登記した（label cockpit alpha）"
rc=0; o="$(as_p2 bash "$BIN/oe-handoff" retire -w "$W15" --board "$PD/START-HERE.md" 2>&1)" || rc=$?
ck  "(15a) 後継の retire の下見は通る" "0" "$rc"
[ "$rc" -eq 0 ] || printf '%s\n' "$o" | sed -n '/--- 閉じられない理由 ---/,/--- 申告と機械の検査の食い違い ---/p' | head -12 | sed 's/^/      got| /'
nck "(15a) retire は付け替えを止まる理由にしない" "$o" "統括の名前の付け替え"

echo "  -- (f) 後継が別のペインで復帰する --"
fake_proc_del 971
rc=0; o="$(GH_PRS="" CLAUDE_PID=974 CLAUDE_CODE_SESSION_ID=sid-p2 TMUX_PANE=%74 bash "$BIN/oe-recover" -w "$W15" --board "$PD/START-HERE.md" 2>&1)" || rc=$?
ck  "(15f) oe recover --board <新しい置き場の席の宣言> は通る" "0" "$rc"
ck  "(15f) binding は復帰したプロセス" "974" "$(jq -r '.current_generation as $g | .generations[] | select(.generation==$g) | .binding.pid' "$OE_LEASE_DIR/$LP.json")"
ck  "(15f) 名前は alpha のまま" "alpha" "$(jq -r '.supervisor_name' "$OE_LEASE_DIR/$LP.json")"

echo "=== 本物に届く経路が無い ==="
if [ -n "$REAL_HOME" ]; then
  ck "本物の lease の置き場は、この試験で書き換わっていない" "0" "$(find "$REAL_HOME/.claude/state/oe-lease" -newer "$START_MARK" 2>/dev/null | grep -c . || true)"
  ck "本物の登記の置き場は、この試験で書き換わっていない" "0" "$(find "$REAL_HOME/.claude/state/oe-delegate" -newer "$START_MARK" 2>/dev/null | grep -c . || true)"
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
