#!/usr/bin/env bash
set -uo pipefail

# test_oe_register.sh — oe-register（自己 root 登録 + 委譲 link・#259）の検証。
#
# 実 tmux / Claude は起動せず、PATH 先頭の tmux mock で list-panes / display-message を差し替える
# （test_oe_delegate.sh と同イディオム）。state dir は mktemp で隔離し、キー生成は lib の
# _oe_reg_key を共有する（手書き複製のドリフト回避・test_oe_ident.sh と同方針）。
#
# guard 真理値表（plan §4 rev.2）と設計SO が挙げた縁ケース（target 非生存 no-op / %self
# self-cycle / 自己 root の生きた親 detach）を機械検証する。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# #726: launchctl は HOME に関係なく本物のユーザーの launchd を書き換えるので、この試験では偽物を渡す。
# 偽物は既定で何もせず終了コード1を返す（偽物を渡すファイルの一覧の正本は #726 の plan の DJ-3「試験の側のガード」）。
export OE_LAUNCHCTL="$PROJECT_DIR/tests/fixtures/fake-launchctl.sh"
OE_REGISTER="$PROJECT_DIR/bin/oe-register"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# #577: lease の記録を本物の置き場へ書かない。セッションの CLAUDE_PID・session_id・lease の環境も外す
# （外さないと oe-register root などが本物の置き場に lease を作る）。
export OE_LEASE_DIR="${_TMP_DIR}/lease"
unset CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION 2>/dev/null || true
trap 'rm -rf "$_TMP_DIR"' EXIT
export OE_DELEGATE_STATE_DIR="$_TMP_DIR/oe-delegate"
export OE_PANE_ISSUE_DIR="$_TMP_DIR/pane-issue"
mkdir -p "$OE_DELEGATE_STATE_DIR" "$OE_PANE_ISSUE_DIR"

# 固定 server pid をキー名前空間に注入（本体 _oe_reg_key と同一契約）。
PID=9999
export TMUX="oe,${PID},0"
# shellcheck source=../lib/delegate-registry.sh
source "$PROJECT_DIR/lib/delegate-registry.sh"
keyfor() { _oe_reg_key "$1"; }

# --- PATH 先頭 tmux mock（MOCK_LIVE_PANES / MOCK_TMUX_FAIL / MOCK_CWD を env で受ける） ---
STUB_BIN="$_TMP_DIR/bin"; mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  list-panes)
    if [[ -n "${MOCK_TMUX_FAIL:-}" ]]; then echo "no server running" >&2; exit 1; fi
    # oe_reg_gc は '#{pane_id} #{pid}' を要求する（#270）。server pid は $TMUX から導いて
    # _oe_reg_server_pid と必ず一致させる。
    if [[ "$*" == *'#{pid}'* ]]; then
      _sp="${TMUX#*,}"; _sp="${_sp%%,*}"
      # shellcheck disable=SC2086
      for _mp in ${MOCK_LIVE_PANES:-}; do printf '%s %s\n' "$_mp" "$_sp"; done
    else
      # shellcheck disable=SC2086
      printf '%s\n' ${MOCK_LIVE_PANES:-}
    fi ;;
  display-message) printf '%s\n' "${MOCK_CWD:-/mock/cwd}" ;;
  *) : ;;
esac
exit 0
EOF
chmod +x "$STUB_BIN/tmux"
export PATH="${STUB_BIN}:${PATH}"
export MOCK_LIVE_PANES=""
export MOCK_CWD="/mock/cwd"

PASS=0; FAIL=0
ck() { # <desc> <expected> <actual>
  if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; PASS=$((PASS+1));
  else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi
}

reset_state() { rm -f "$OE_DELEGATE_STATE_DIR"/*.json 2>/dev/null; }
put_entry() { # <pane> <parent_pane> [label]
  jq -cn --arg p "$1" --arg pp "$2" --arg l "${3:-}" \
    '{pane:$p,label:$l,workspace:"/w",parent_pane:$pp,role:"child"}' \
    > "$OE_DELEGATE_STATE_DIR/$(keyfor "$1").json"
}
ent_exists() { [[ -f "$OE_DELEGATE_STATE_DIR/$(keyfor "$1").json" ]] && echo yes || echo no; }
ent_parent() { jq -r '.parent_pane // "MISSING"' "$OE_DELEGATE_STATE_DIR/$(keyfor "$1").json" 2>/dev/null || echo MISSING; }
run_reg() { # <self-pane> <args...>  -> sets global RC
  local self="$1"; shift
  RC=0
  TMUX_PANE="$self" bash "$OE_REGISTER" "$@" >/dev/null 2>&1 || RC=$?
}

echo "[1] root: 引数なし相当 -> 自 entry が parent_pane 空で書かれる"
reset_state; export MOCK_LIVE_PANES="%1"
run_reg "%1" root
ck "root exit 0"        "0"  "$RC"
ck "root entry exists"  "yes" "$(ent_exists %1)"
ck "root parent empty"  ""   "$(ent_parent %1)"

echo "[2] link %5: %5 entry が parent_pane=self(%1) で書かれる"
reset_state; export MOCK_LIVE_PANES="%1 %5"
run_reg "%1" link %5 --label "#259 child"
ck "link exit 0"          "0"   "$RC"
ck "link entry exists"    "yes" "$(ent_exists %5)"
ck "link parent = self"   "%1"  "$(ent_parent %5)"

echo "[3] guard: 生存する別親を持つ %5 -> 拒否・entry 不変"
reset_state; export MOCK_LIVE_PANES="%1 %5 %9"
put_entry %5 %9 "#other"        # %5 は生存 %9 の子
run_reg "%1" link %5
ck "steal rejected exit 1" "1"  "$RC"
ck "parent unchanged (%9)"  "%9" "$(ent_parent %5)"

echo "[4] guard: orphan（親 %9 が gone）-> 引き取り可・reparent"
reset_state; export MOCK_LIVE_PANES="%1 %5"   # %9 は非生存
put_entry %5 %9 "#orphan"
run_reg "%1" link %5
ck "orphan adopt exit 0"   "0"  "$RC"
ck "reparented to self"    "%1" "$(ent_parent %5)"

echo "[5] guard: --force で生存別親を上書き（reparent）"
reset_state; export MOCK_LIVE_PANES="%1 %5 %9"
put_entry %5 %9 "#other"
run_reg "%1" link %5 --force
ck "force reparent exit 0"  "0" "$RC"
ck "force parent = self"    "%1" "$(ent_parent %5)"

echo "[6] 冪等: 既に自分の子 %5 を再 link / 既に root を再 root"
reset_state; export MOCK_LIVE_PANES="%1 %5"
put_entry %5 %1 "#mine"
run_reg "%1" link %5
ck "idempotent link exit 0" "0"  "$RC"
ck "still my child"          "%1" "$(ent_parent %5)"
put_entry %1 "" "#sup"          # %1 は既に root
run_reg "%1" root
ck "idempotent root exit 0"  "0" "$RC"
ck "root stays empty parent"  "" "$(ent_parent %1)"

echo "[7] guard: target %5 が非生存 -> 拒否・record しない（無言 no-op 防止・SO 抜け1）"
reset_state; export MOCK_LIVE_PANES="%1"        # %5 は居ない
run_reg "%1" link %5
ck "dead target exit 1"    "1"  "$RC"
ck "no entry written"      "no" "$(ent_exists %5)"

echo "[8] guard: link %self -> 拒否（self-cycle・SO 抜け2）"
reset_state; export MOCK_LIVE_PANES="%1"
run_reg "%1" link %1
ck "self-link exit 1"      "1"  "$RC"
ck "no self-cycle entry"   "no" "$(ent_exists %1)"

echo "[9] guard: 生きた親を持つ委譲子が自己 root -> 拒否（detach 防止・SO 抜け3）/ --force で許可"
reset_state; export MOCK_LIVE_PANES="%1 %9"
put_entry %1 %9 "#delegated"    # %1 は生存 %9 の子
run_reg "%1" root
ck "self-root detach rejected" "1"  "$RC"
ck "parent unchanged (%9)"     "%9" "$(ent_parent %1)"
run_reg "%1" root --force
ck "force re-root exit 0"      "0"  "$RC"
ck "force re-rooted (empty)"   ""   "$(ent_parent %1)"

echo "[10] --label に LF/CR -> exit 2・書込なし"
reset_state; export MOCK_LIVE_PANES="%1 %5"
run_reg "%1" link %5 --label $'bad\nlabel'
ck "LF label exit 2"       "2"  "$RC"
ck "no entry on LF label"  "no" "$(ent_exists %5)"

echo "[11] 形式エラー: 不正 target / 未知 subcommand -> exit 2（typo を silently 通さない・DJ-6）"
reset_state; export MOCK_LIVE_PANES="%1 %5"
run_reg "%1" link 5           ; ck "non-%N target exit 2" "2" "$RC"
run_reg "%1" link "%5x"       ; ck "malformed %N exit 2"  "2" "$RC"
run_reg "%1" bogus            ; ck "unknown subcommand 2" "2" "$RC"
run_reg "%1"                  ; ck "missing subcommand 2" "2" "$RC"

echo "[12] tmux list-panes 失敗 -> exit 2・書込なし"
reset_state; export MOCK_LIVE_PANES="%1 %5"; export MOCK_TMUX_FAIL=1
run_reg "%1" link %5
ck "list-panes fail exit 2" "2"  "$RC"
ck "no entry on tmux fail"  "no" "$(ent_exists %5)"
unset MOCK_TMUX_FAIL

echo "[13] TMUX_PANE 未設定 -> 明示エラー（exit 1）"
reset_state
RC=0; TMUX_PANE="" bash "$OE_REGISTER" root >/dev/null 2>&1 || RC=$?
ck "no TMUX_PANE exit 1" "1" "$RC"

echo "[14] SELF（TMUX_PANE）が非生存 -> 拒否（stale/spoofed TMUX_PANE・実装SO codex 指摘）"
reset_state; export MOCK_LIVE_PANES="%5"        # %1(self) が live 一覧に居ない
run_reg "%1" root
ck "dead self root exit 1"  "1"  "$RC"
ck "no root entry written"  "no" "$(ent_exists %1)"
run_reg "%1" link %5
ck "dead self link exit 1"  "1"  "$RC"
ck "no link entry written"  "no" "$(ent_exists %5)"

echo "[15] 既存 entry が corrupt -> fail-closed（--force で上書き・実装SO codex 指摘）"
reset_state; export MOCK_LIVE_PANES="%1 %5"
printf 'not-json{{{' > "$OE_DELEGATE_STATE_DIR/$(keyfor %5).json"
run_reg "%1" link %5
ck "corrupt target reject exit 1" "1"   "$RC"
ck "corrupt entry not overwritten" "yes" "$(ent_exists %5)"
run_reg "%1" link %5 --force
ck "corrupt target --force exit 0" "0"  "$RC"
ck "force wrote valid parent"      "%1" "$(ent_parent %5)"
# root 側: 自 entry が corrupt
reset_state; export MOCK_LIVE_PANES="%1"
printf 'broken' > "$OE_DELEGATE_STATE_DIR/$(keyfor %1).json"
run_reg "%1" root
ck "corrupt self root reject"   "1" "$RC"
run_reg "%1" root --force
ck "corrupt self root --force"  "0" "$RC"
ck "force wrote valid root"     ""  "$(ent_parent %1)"

echo "[16] 冪等再登録で --label/-w 省略時に既存 label/workspace を保つ（空で潰さない・実装SO cursor 指摘）"
reset_state; export MOCK_LIVE_PANES="%1 %5"
put_entry %5 %1 "#keep"        # 既存 label=#keep / workspace=/w / parent=%1（自分の子）
run_reg "%1" link %5           # --label / -w 省略の再 link
ck "re-link preserves label"     "#keep" "$(jq -r '.label' "$OE_DELEGATE_STATE_DIR/$(keyfor %5).json")"
ck "re-link preserves workspace" "/w"    "$(jq -r '.workspace' "$OE_DELEGATE_STATE_DIR/$(keyfor %5).json")"
run_reg "%1" link %5 --label "#new"   # 明示指定は更新
ck "re-link updates label w/ --label" "#new" "$(jq -r '.label' "$OE_DELEGATE_STATE_DIR/$(keyfor %5).json")"
# root 側: 既存 label を --label 無しで保持
put_entry %1 "" "#sup"
run_reg "%1" root
ck "re-root preserves label" "#sup" "$(jq -r '.label' "$OE_DELEGATE_STATE_DIR/$(keyfor %1).json")"

echo "[17] #671: root --name（名前の確保・同じ名前を断る・登記の label・名前の無い登記は今のまま）"
# 名前のある root は lease を作るので、ps・tmux を偽物にし（fixtures/fake-proc.sh）、HOME・セッション名の要求・
# event の置き場を一時ディレクトリにする（本物の置き場に書かない）。
# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
export HOME="$_TMP_DIR/home" OE_SESSION_TITLE_DIR="$_TMP_DIR/session-title" OE_EVENT_DIR="$_TMP_DIR/events" OE_HEARTBEAT_DIR="$_TMP_DIR/heartbeat"
mkdir -p "$HOME" "$OE_SESSION_TITLE_DIR" "$OE_EVENT_DIR" "$OE_HEARTBEAT_DIR" "$OE_LEASE_DIR"
S17='Sat Nov  7 11:00:00 2026'
fake_proc_add 707 "$S17" claude ttys007 707; fake_proc_add 808 "$S17" claude ttys008 808; fake_proc_add 1010 "$S17" claude ttys010 1010
fake_pane_add %7 /dev/ttys007; fake_pane_add %8 /dev/ttys008; fake_pane_add %10 /dev/ttys010
reset_state; export MOCK_LIVE_PANES="%7 %8 %10"
WS17="$_TMP_DIR/ws17"; WS17U="$_TMP_DIR/ws17u"; mkdir -p "$WS17" "$WS17U"
reg17() { # <pid> <sid> <pane> <args...> -> RC・stderr は $_TMP_DIR/r17.err
  local pid="$1" sid="$2" pane="$3"; shift 3
  RC=0; CLAUDE_PID="$pid" CLAUDE_CODE_SESSION_ID="$sid" TMUX_PANE="$pane" bash "$OE_REGISTER" "$@" >/dev/null 2>"$_TMP_DIR/r17.err" || RC=$?
}
label_of() { jq -r '.label' "$OE_DELEGATE_STATE_DIR/$(keyfor "$1").json" 2>/dev/null || echo MISSING; }
name_of_sid() { CLAUDE_CODE_SESSION_ID="$1" bash "$PROJECT_DIR/bin/oe-lease" whoami 2>/dev/null | jq -r '.supervisor_name // ""'; }
nopen17() { local f n=0; for f in "$OE_LEASE_DIR"/*.json; do [ -f "$f" ] && jq -e '.state=="open"' "$f" >/dev/null 2>&1 && n=$((n+1)); done; printf '%s' "$n"; }
reg17 707 sid-b %7 root --name beta -w "$WS17"
ck "名前のある root は exit 0"               "0"            "$RC"
ck "登記の label は cockpit <名前>"          "cockpit beta" "$(label_of %7)"
ck "名前を lease に確保する"                 "beta"         "$(name_of_sid sid-b)"
n17="$(nopen17)"
reg17 808 sid-c %8 root --name beta -w "$WS17"
ck "同じワークスペースの同じ名前は exit 1"   "1"            "$RC"
ck "断った root は登記を書かない"            "no"           "$(ent_exists %8)"
ck "断った root は lease を作らない"         "$n17"         "$(nopen17)"
ck "断った理由を出す"                        "yes"          "$(grep -q '使っています' "$_TMP_DIR/r17.err" && echo yes || echo no)"
reg17 707 sid-b %7 root -w "$WS17"
ck "--name を省いた再登記は名前を引き継ぐ"   "cockpit beta" "$(label_of %7)"
reg17 707 sid-b %7 root --name other -w "$WS17"
ck "違う名前での再登記は exit 1（付け替えない）" "1"        "$RC"
ck "付け替えを断ったあとも登記の label は元のまま" "cockpit beta" "$(label_of %7)"
reg17 808 sid-x %8 root --name Beta -w "$WS17"
ck "--name の形が違えば exit 2"              "2"            "$RC"
run_reg "%7" link %8 --name beta
ck "--name は link に付けられない（exit 2）" "2"            "$RC"
# 名前の無い登記は今のまま（label は渡したとおり・lease に名前は無い・統括ごとのフォルダは作らない）
reg17 808 sid-u1 %8 root --label cockpit -w "$WS17U"
ck "名前の無い root は exit 0"               "0"            "$RC"
ck "名前の無い root の登記の label は今のまま" "cockpit"     "$(label_of %8)"
ck "名前の無い root の lease に名前は無い"   ""             "$(name_of_sid sid-u1)"
ck "名前の無い root は統括ごとのフォルダを作らない" "no"     "$([ -d "$WS17U/.oe/supervisors" ] && echo yes || echo no)"
ck "1人目の名前の無い root に警告は出ない"   "no"           "$(grep -q '名前の無い統括' "$_TMP_DIR/r17.err" && echo yes || echo no)"
reg17 1010 sid-u2 %10 root --label cockpit -w "$WS17U"
ck "2人目の名前の無い root も止めない"       "0"            "$RC"
ck "2人目の名前の無い root には警告が出る"   "yes"          "$(grep -q '名前の無い統括' "$_TMP_DIR/r17.err" && echo yes || echo no)"

echo "[17b] #815: root のセッション名の要求は、label でなく自分の lease が統括のものかで決める"
# label なし・#N・作業名のどれで席を取っても要求を書く。label は登記と lease に渡したまま残し、名前には入れない。
for _n in 21 22 23 24 25; do fake_proc_add "${_n}00" "$S17" claude "ttys0${_n}" "${_n}00"; fake_pane_add "%${_n}" "/dev/ttys0${_n}"; done
export MOCK_LIVE_PANES="%7 %8 %10 %21 %22 %23 %24 %25"
WS17T="$_TMP_DIR/ws17t"; mkdir -p "$WS17T/a" "$WS17T/b" "$WS17T/c" "$WS17T/d" "$WS17T/e"
title_file() { printf '%s/%s.json' "$OE_SESSION_TITLE_DIR" "$(printf '%s' "$1" | tr -c 'A-Za-z0-9' '_')"; }
title_of_sid() { jq -r '.name // ""' "$(title_file "$1")" 2>/dev/null || true; }
lease_label_of_sid() { CLAUDE_CODE_SESSION_ID="$1" bash "$PROJECT_DIR/bin/oe-lease" whoami 2>/dev/null | jq -r '.label // ""'; }
err17() { grep -qF -- "$1" "$_TMP_DIR/r17.err" && echo yes || echo no; }
reg17 2100 sid-t1 %21 root -w "$WS17T/a"
ck "--label を省いた root も要求を書く"            "cockpit a" "$(title_of_sid sid-t1)"
reg17 2200 sid-t2 %22 root --label "#815" -w "$WS17T/b"
ck "label が #N の root も要求を書く"              "cockpit b" "$(title_of_sid sid-t2)"
ck "登記の label は #N のまま"                     "#815"      "$(label_of %22)"
reg17 2300 sid-t3 %23 root --label "作業の名前" -w "$WS17T/c"
ck "label が作業名の root も要求を書く"            "cockpit c" "$(title_of_sid sid-t3)"
ck "登記の label は作業名のまま"                   "作業の名前" "$(label_of %23)"
ck "lease の label も作業名のまま"                 "作業の名前" "$(lease_label_of_sid sid-t3)"
# 打ち直しは要求を書き直さない（hook は同じ ID の要求を適用済みとして扱うので、手で付けた名前が残る）
_tf="$(title_file sid-t3)"; jq -c '.name = "cockpit c gen4" | .requested_at = "2026-01-01T00:00:00Z"' "$_tf" > "$_tf.next" && mv "$_tf.next" "$_tf"
_before="$(cat "$_tf")"
reg17 2300 sid-t3 %23 root -w "$WS17T/c"
ck "打ち直しても、同じ席の要求（代つきの名前）を書き直さない" "$_before" "$(cat "$_tf")"
ck "書き直さない理由を出す"                        "yes"       "$(err17 'この席のセッション名の要求はもうあるので、書き直しません')"
# 要求が無いまま席にいる統括は、打ち直すと要求が書かれる
rm -f "$_tf"; reg17 2300 sid-t3 %23 root -w "$WS17T/c"
ck "要求の無い統括は、打ち直すと要求を書く"        "cockpit c" "$(title_of_sid sid-t3)"
# 委譲の lease のまま root になった子は書かない。理由を出し、終了コードは変えない
C17="$(CLAUDE_PID=2400 CLAUDE_CODE_SESSION_ID=sid-t4 bash -c '. "$1/lib/lease.sh"; oe_lease_create delegation "#9" "$2" "$3"' _ "$PROJECT_DIR" "$WS17T/d" "$(basename "$(find "$OE_LEASE_DIR" -name '*.json' | head -1)" .json)")"
ck "委譲の lease を用意できた"                     "delegation" "$(jq -r '.kind' "$OE_LEASE_DIR/$C17.json" 2>/dev/null)"
export OE_LEASE_ID="$C17"
reg17 2400 sid-t4 %24 root --label "#9" -w "$WS17T/d"
ck "委譲の lease の root も exit 0"                "0"         "$RC"
ck "委譲の lease で label が #N なら要求を書かない" ""          "$(title_of_sid sid-t4)"
ck "書かない理由を出す"                            "yes"       "$(err17 '自分の lease が統括の lease でない（delegation）ので、セッション名の要求を書きません')"
reg17 2400 sid-t4 %24 root --label cockpit -w "$WS17T/d"
ck "委譲の lease でも label が cockpit なら要求を書く（いままでどおり）" "cockpit d" "$(title_of_sid sid-t4)"
unset OE_LEASE_ID
# 自分の lease が1つに決まらない・session_id が無いときも、理由を出す
reg17 2500 sid-t5 %25 root --label "#5" -w "$WS17T/e"
_lf="$(grep -l '"sid-t5"' "$OE_LEASE_DIR"/*.json | head -1)"; _dup="ZZZZZZZZZZZZZZZZZZZZZZZZZZ"
jq -c --arg i "$_dup" '.lease_id = $i' "$_lf" > "$OE_LEASE_DIR/$_dup.json"; rm -f "$(title_file sid-t5)"
reg17 2500 sid-t5 %25 root --label "#5" -w "$WS17T/e"
ck "自分の lease が1つに決まらなければ書かない"    ""          "$(title_of_sid sid-t5)"
ck "1つに決まらない理由を出す"                     "yes"       "$(err17 '自分の lease が1つに決まらないので、セッション名の要求を書きません')"
rm -f "$OE_LEASE_DIR/$_dup.json"
# 退任した統括のセッションが打っても、統括の名前は付けない（label が cockpit のときだけ、いままでどおり書く）
jq -c '.generations[0].state = "retired" | .current_generation = 2 | .generations += [.generations[0] | .generation = 2 | .state = "active" | .session_ids = ["sid-next"] | .binding = null]' "$_lf" > "$_lf.next" && mv "$_lf.next" "$_lf"
reg17 2500 sid-t5 %25 root --label "#5" -w "$WS17T/e"
ck "退任した統括の root も exit 0"                 "0"         "$RC"
ck "退任した統括には要求を書かない"                ""          "$(title_of_sid sid-t5)"
ck "退任したという理由を出す"                      "yes"       "$(err17 '自分の席（generation 1）は退任済みなので、セッション名の要求を書きません')"
RC=0; TMUX_PANE=%25 bash "$OE_REGISTER" root --label "#5" -w "$WS17T/e" >/dev/null 2>"$_TMP_DIR/r17.err" || RC=$?
ck "session_id が無くても exit 0"                  "0"         "$RC"
ck "session_id が無い理由を出す"                   "yes"       "$(err17 'CLAUDE_CODE_SESSION_ID が無いので、セッション名の要求を書きません')"
export MOCK_LIVE_PANES="%7 %8 %10"

echo "[18] #726: root は見張りの job の状態と鮮度と、自分が見張りの対象かを出すだけで、登録し直さない"
L18="$_TMP_DIR/lc18.log"; : > "$L18"
reg18() { # <pid> <sid> <pane> <args...> -> RC・stderr は $_TMP_DIR/r18.err（偽物の launchctl の呼び出しは $L18）
  local pid="$1" sid="$2" pane="$3"; shift 3
  RC=0; FAKE_LAUNCHCTL_LOG="$L18" CLAUDE_PID="$pid" CLAUDE_CODE_SESSION_ID="$sid" TMUX_PANE="$pane" bash "$OE_REGISTER" "$@" >/dev/null 2>"$_TMP_DIR/r18.err" || RC=$?
}
reg18 707 sid-b %7 root --name beta -w "$WS17"
E18="$(cat "$_TMP_DIR/r18.err")"
ck "root は exit 0 のまま"                     "0"   "$RC"
ck "job の状態を出す（偽物は既定で読めない）"   "yes" "$(printf '%s' "$E18" | grep -q '見張り（oe-vitals）: job（com.stlwolf.oe-vitals）の状態を読めない（launchctl print rc=1）' && echo yes || echo no)"
ck "鮮度を出す（記録が無ければ indeterminate）" "yes" "$(printf '%s' "$E18" | grep -q '見張り（vitals-freshness）: indeterminate' && echo yes || echo no)"
ck "自分が見張りの対象だと出す"                 "yes" "$(printf '%s' "$E18" | grep -q 'この統括は見張りの対象である（lease .*binding は自分のプロセス 707）' && echo yes || echo no)"
ck "launchctl は読み出し（print）だけ"          ""    "$(grep -v '^print ' "$L18")"
ck "launchctl の print を呼んだ"                 "yes" "$(grep -q '^print gui/' "$L18" && echo yes || echo no)"
ck "plist を書かない"                            "0"   "$(find "$HOME" -name 'com.stlwolf.oe-vitals.plist*' 2>/dev/null | grep -c . | tr -d ' ')"
# job が無いときは、打つコマンドを出す（偽物に空の launchd を持たせる）
mkdir -p "$_TMP_DIR/lc18"
RC=0; FAKE_LAUNCHCTL_STATE="$_TMP_DIR/lc18" FAKE_LAUNCHCTL_LOG="$L18" CLAUDE_PID=707 CLAUDE_CODE_SESSION_ID=sid-b TMUX_PANE=%7 \
  bash "$OE_REGISTER" root --name beta -w "$WS17" >/dev/null 2>"$_TMP_DIR/r18b.err" || RC=$?
ck "job が無くても exit 0"                       "0"   "$RC"
# shellcheck disable=SC2016  # backtick は出力の文の一部で、展開させない
ck "job が無いと出し、打つコマンドを添える"     "yes" "$(grep -q 'job（com.stlwolf.oe-vitals）が無い。`oe vitals --install` を打つと置かれる' "$_TMP_DIR/r18b.err" && echo yes || echo no)"
ck "job が無くても登録し直さない（bootstrap を呼ばない）" "0" "$(grep -c '^bootstrap' "$L18" | tr -d ' ')"
# lease の無い統括は見張られない（CLAUDE_PID と session_id が無いと lease を作らない）
reset_state; export MOCK_LIVE_PANES="%10"
RC=0; FAKE_LAUNCHCTL_LOG="$L18" TMUX_PANE=%10 bash "$OE_REGISTER" root >/dev/null 2>"$_TMP_DIR/r18c.err" || RC=$?
ck "lease が無くても exit 0"                     "0"   "$RC"
ck "lease が無ければ「見張られない」と出す"     "yes" "$(grep -q 'この統括は見張られない（自分の lease が無い' "$_TMP_DIR/r18c.err" && echo yes || echo no)"

echo "=== RESULT: pass=${PASS} fail=${FAIL} ==="
[[ "$FAIL" -eq 0 ]]
