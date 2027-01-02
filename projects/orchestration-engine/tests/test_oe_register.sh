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
# （外さないと oe-register root などが本物の置き場に lease を作る）。CODEX_THREAD_ID も外す。残っていると、
# Claude を模した試験で oe_agent_self が Codex を先に選び、lease を作れない（Codex の中から流したとき）。
export OE_LEASE_DIR="${_TMP_DIR}/lease"
unset CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION CODEX_THREAD_ID 2>/dev/null || true
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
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
# 偽の ps の表とペインの表を空にする。自分の行だけで始める節の頭で呼ぶ（前の節が残した同じ番号のペインの行を
# 先に読み取ると、別のプロセスを自分のペインのものと取り違える・#815 のテストを足したときに [21] で起きた）。
reset_fake_proc() { : > "$FAKE_PROC_DIR/ps.table"; : > "$FAKE_PROC_DIR/panes"; }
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
# 再実行は要求を書き直さない（hook は同じ ID の要求を適用済みとして扱うので、手で付けた名前が残る）
_tf="$(title_file sid-t3)"; jq -c '.name = "cockpit c gen4" | .requested_at = "2026-01-01T00:00:00Z"' "$_tf" > "$_tf.next" && mv "$_tf.next" "$_tf"
_before="$(cat "$_tf")"
reg17 2300 sid-t3 %23 root -w "$WS17T/c"
ck "もう一度実行しても、同じ席の要求（代つきの名前）を書き直さない" "$_before" "$(cat "$_tf")"
ck "書き直さない理由を出す"                        "yes"       "$(err17 'この席のセッション名の要求はもうあるので、書き直しません')"
# 要求が無いまま席にいる統括は、もう一度実行すると要求が書かれる
rm -f "$_tf"; reg17 2300 sid-t3 %23 root -w "$WS17T/c"
ck "要求の無い統括は、もう一度実行すると要求を書く"        "cockpit c" "$(title_of_sid sid-t3)"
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
# 退任した統括のセッションが実行しても、統括の名前は付けない（label が cockpit のときだけ、いままでどおり書く）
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
ck "job の状態を出す（偽物は既定で読めない）"   "yes" "$(grep -q '見張り（oe-vitals）: job（com.stlwolf.oe-vitals）の状態を読めない（launchctl print rc=1）' <<< "$E18" && echo yes || echo no)"
ck "鮮度を出す（記録が無ければ indeterminate）" "yes" "$(grep -q '見張り（vitals-freshness）: indeterminate' <<< "$E18" && echo yes || echo no)"
ck "自分が見張りの対象だと出す"                 "yes" "$(grep -q 'この統括は見張りの対象である（lease .*binding は自分のプロセス 707）' <<< "$E18" && echo yes || echo no)"
ck "launchctl は読み出し（print）だけ"          ""    "$(grep -v '^print ' "$L18")"
ck "launchctl の print を呼んだ"                 "yes" "$(grep -q '^print gui/' "$L18" && echo yes || echo no)"
ck "plist を書かない"                            "0"   "$(find "$HOME" -name 'com.stlwolf.oe-vitals.plist*' 2>/dev/null | grep -c . | tr -d ' ')"
# job が無いときは、実行するコマンドを出す（偽物に空の launchd を持たせる）
mkdir -p "$_TMP_DIR/lc18"
RC=0; FAKE_LAUNCHCTL_STATE="$_TMP_DIR/lc18" FAKE_LAUNCHCTL_LOG="$L18" CLAUDE_PID=707 CLAUDE_CODE_SESSION_ID=sid-b TMUX_PANE=%7 \
  bash "$OE_REGISTER" root --name beta -w "$WS17" >/dev/null 2>"$_TMP_DIR/r18b.err" || RC=$?
ck "job が無くても exit 0"                       "0"   "$RC"
# shellcheck disable=SC2016  # backtick は出力の文の一部で、展開させない
ck "job が無いと出し、実行するコマンドを添える"     "yes" "$(grep -q 'job（com.stlwolf.oe-vitals）が無い。`oe vitals --install` を実行すると置かれる' "$_TMP_DIR/r18b.err" && echo yes || echo no)"
ck "job が無くても登録し直さない（bootstrap を呼ばない）" "0" "$(grep -c '^bootstrap' "$L18" | tr -d ' ')"
# lease の無い統括は見張られない（CLAUDE_PID と session_id が無いと lease を作らない）
reset_state; export MOCK_LIVE_PANES="%10"
RC=0; FAKE_LAUNCHCTL_LOG="$L18" TMUX_PANE=%10 bash "$OE_REGISTER" root >/dev/null 2>"$_TMP_DIR/r18c.err" || RC=$?
ck "lease が無くても exit 0"                     "0"   "$RC"
ck "lease が無ければ「見張られない」と出す"     "yes" "$(grep -q 'この統括は見張られない（自分の lease が無い' "$_TMP_DIR/r18c.err" && echo yes || echo no)"

echo "[19] #510: link は自分の祖先（root を含む）を自分の子にしない（親子の輪を作らない・--force でも断る）"
run_reg_err() { # <self-pane> <args...> -> RC・stderr は $_TMP_DIR/r19.err
  local self="$1"; shift
  RC=0; TMUX_PANE="$self" bash "$OE_REGISTER" "$@" >/dev/null 2>"$_TMP_DIR/r19.err" || RC=$?
}
# 親（root）: %1 が root、%2 がその子。%2 の中で link %1 を実行する
reset_state; export MOCK_LIVE_PANES="%1 %2"
put_entry %1 "" "#sup"; put_entry %2 %1 "#child"
run_reg_err "%2" link %1
ck "親（root）の link は exit 1"                 "1"   "$RC"
ck "root の parent は空のまま"                   ""    "$(ent_parent %1)"
ck "自分の parent も変わらない"                  "%1"  "$(ent_parent %2)"
ck "断った理由（祖先・輪）を出す"                "yes" "$(grep -q 'ancestor' "$_TMP_DIR/r19.err" && grep -q 'cycle' "$_TMP_DIR/r19.err" && echo yes || echo no)"
run_reg_err "%2" link %1 --force
ck "--force でも親（root）の link は exit 1"     "1"   "$RC"
ck "--force でも root の parent は空のまま"      ""    "$(ent_parent %1)"
# 親の親（root）: %1 > %2 > %3。%3 の中で link %1 を実行する
reset_state; export MOCK_LIVE_PANES="%1 %2 %3"
put_entry %1 "" "#sup"; put_entry %2 %1 "#mid"; put_entry %3 %2 "#leaf"
run_reg_err "%3" link %1
ck "親の親（root）の link は exit 1"             "1"   "$RC"
ck "親の親の parent は空のまま"                  ""    "$(ent_parent %1)"
ck "たどった鎖を出す"                            "yes" "$(grep -qF '(%3 -> %2 -> %1)' "$_TMP_DIR/r19.err" && echo yes || echo no)"
# root でない祖先: %3 の中で link %2 --force を実行する（--force が無ければ横取りの guard が先に断っていた）
run_reg_err "%3" link %2 --force
ck "root でない祖先の link --force は exit 1"    "1"   "$RC"
ck "祖先の parent は元の親のまま"                "%1"  "$(ent_parent %2)"
run_reg_err "%3" link %2
ck "root でない祖先の link は exit 1"            "1"   "$RC"
ck "横取りでなく、輪になることを理由に出す"      "yes" "$(grep -q 'cycle' "$_TMP_DIR/r19.err" && echo yes || echo no)"
# あいだの祖先のペインが終わっていても、その行が残っているあいだは祖先として数える（oe-tree も残った行を辺として描く）
reset_state; export MOCK_LIVE_PANES="%1 %3"     # %2 は居ない（行は残っている）
put_entry %1 "" "#sup"; put_entry %2 %1 "#mid-gone"; put_entry %3 %2 "#leaf"
run_reg_err "%3" link %1
ck "終わった祖先の行を挟んでも exit 1"           "1"   "$RC"
ck "終わった祖先の行を挟んでも parent は空のまま" ""   "$(ent_parent %1)"
# 祖先でないペインは今までどおり: 兄弟の root を引き取る・自分の子を冪等に link する
reset_state; export MOCK_LIVE_PANES="%1 %2 %5"
put_entry %1 "" "#sup"; put_entry %2 %1 "#child"; put_entry %5 "" "#other-root"
run_reg_err "%2" link %5
ck "祖先でない root の link は今までどおり exit 0" "0"  "$RC"
ck "祖先でない root は自分の子になる"            "%2"  "$(ent_parent %5)"
run_reg_err "%1" link %2
ck "自分の子の再 link は今までどおり exit 0"     "0"   "$RC"
ck "自分の子の parent は自分のまま"              "%1"  "$(ent_parent %2)"
# もう輪になっている登記（手で直した行など）をたどっても止まる（終わらないループにしない）。
# macOS には timeout(1) が無いので、20秒で止める見張りを bash で置く（止めたら RC は 0 でなくなる）。
reset_state; export MOCK_LIVE_PANES="%1 %2 %5"
put_entry %1 %2 "#a"; put_entry %2 %1 "#b"
TMUX_PANE="%1" bash "$OE_REGISTER" link %5 >/dev/null 2>&1 & P19=$!
( sleep 20; kill "$P19" 2>/dev/null ) >/dev/null 2>&1 & W19=$!
RC=0; wait "$P19" || RC=$?
kill "$W19" 2>/dev/null; wait "$W19" 2>/dev/null
ck "輪になった登記の中からの link も止まらずに終わる" "0" "$RC"
ck "輪の外のペインは自分の子になる"              "%1"  "$(ent_parent %5)"
# 向きを入れ替える道: 先に自分を root にしてから link する（案内のとおりに実行する）
reset_state; export MOCK_LIVE_PANES="%1 %2"
put_entry %1 "" "#sup"; put_entry %2 %1 "#child"
run_reg_err "%2" link %1
ck "案内に、先に root にする実行の仕方を入れる"      "yes" "$(grep -qF "'oe register root --force'" "$_TMP_DIR/r19.err" && echo yes || echo no)"
run_reg_err "%2" root --force
run_reg_err "%2" link %1
ck "自分を root にしたあとの link は exit 0"     "0"   "$RC"
ck "向きを入れ替えた親子になる（%1 の親が %2）"  "%2"  "$(ent_parent %1)"
ck "入れ替えたあとの自分は root のまま"          ""    "$(ent_parent %2)"

echo "[20] #510: link は lease の親子でも輪を作らない（登記の行が消えて、lease の親だけが残っているときも）"
# 親（%11）と子（%12）がそれぞれ自分の lease を持ち、親が子を link した形から始める（[17] の偽の ps・tmux を使う）。
S20='Sat Nov  7 12:00:00 2026'
reset_fake_proc
fake_proc_add 1111 "$S20" claude ttys011 1111; fake_proc_add 1212 "$S20" claude ttys012 1212
fake_pane_add %11 /dev/ttys011; fake_pane_add %12 /dev/ttys012
reset_state; export MOCK_LIVE_PANES="%11 %12"
WS20A="$_TMP_DIR/ws20a"; WS20B="$_TMP_DIR/ws20b"; mkdir -p "$WS20A" "$WS20B"
lid_of_sid() { CLAUDE_CODE_SESSION_ID="$1" bash "$PROJECT_DIR/bin/oe-lease" whoami 2>/dev/null | jq -r '.lease_id // ""'; }
lease_parent() { jq -r '.parent_lease_id // ""' "$OE_LEASE_DIR/$1.json" 2>/dev/null || echo MISSING; }
reg17 1111 sid-p20 %11 root --label cockpit -w "$WS20A"
reg17 1212 sid-c20 %12 root --label "#c20" -w "$WS20B"
reg17 1111 sid-p20 %11 link %12
P20="$(lid_of_sid sid-p20)"; C20="$(lid_of_sid sid-c20)"
ck "前置き: 親と子の lease がある"               "yes" "$([ -n "$P20" ] && [ -n "$C20" ] && [ "$P20" != "$C20" ] && echo yes || echo no)"
ck "前置き: 子の登記の親は親のペイン"            "%11" "$(ent_parent %12)"
ck "前置き: 子の lease の親は親の lease"         "$P20" "$(lease_parent "$C20")"
# 登記に鎖があるとき: 登記の guard が先に断り、lease の親も書かない
reg17 1212 sid-c20 %12 link %11
ck "登記に鎖があれば exit 1"                     "1"   "$RC"
ck "親の登記の parent は空のまま"                ""    "$(ent_parent %11)"
ck "親の lease の親は空のまま"                   ""    "$(lease_parent "$P20")"
# 登記の子の行だけが消えたとき: 登記からは祖先と分からないが、lease の親子では祖先なので、登記を書く前に断る
rm -f "$OE_DELEGATE_STATE_DIR/$(keyfor %12).json"
reg17 1212 sid-c20 %12 link %11
ck "lease の親子で祖先なら exit 1"               "1"   "$RC"
ck "親の登記は書かない（登記と lease が食い違わない）" "" "$(ent_parent %11)"
ck "lease の親は書き換えない（lease の輪を作らない）" "" "$(lease_parent "$P20")"
ck "子の lease の親は親の lease のまま"          "$P20" "$(lease_parent "$C20")"
ck "断った理由（lease の祖先・輪）を出す"        "yes" "$(grep -q "lease ${P20} は自分の lease ${C20} の祖先" "$_TMP_DIR/r17.err" && grep -q '輪' "$_TMP_DIR/r17.err" && echo yes || echo no)"
ck "登記から親を確かめられないので、効かない root --force を勧めない" "no" "$(grep -q 'root --force' "$_TMP_DIR/r17.err" && echo yes || echo no)"
ck "登記からは親を確かめられないことを出す"     "yes" "$(grep -q '登記からはこのペインの親を確かめられない' "$_TMP_DIR/r17.err" && echo yes || echo no)"
reg17 1212 sid-c20 %12 link %11 --force
ck "--force でも lease の祖先なら exit 1"        "1"   "$RC"
ck "--force でも親の登記は書かない"              ""    "$(ent_parent %11)"
# 第三者レビューの再現: 登記の行が無いまま root --force を実行しても、lease の親は外れない（生きた親の登記が無い）。
# そのあとの link も同じ理由で断り、やはり root --force は勧めない。
reg17 1212 sid-c20 %12 root --force
ck "登記の行が無い root --force は exit 0"      "0"   "$RC"
ck "登記の行が無い root --force は lease の親を外さない" "$P20" "$(lease_parent "$C20")"
reg17 1212 sid-c20 %12 link %11
ck "root --force のあとの link も exit 1"        "1"   "$RC"
ck "root --force のあとも、効かない root --force を勧めない" "no" "$(grep -q 'root --force' "$_TMP_DIR/r17.err" && echo yes || echo no)"
# 登記に生きた親（%13）があり、登記の鎖は相手に届かないが、lease では祖先のとき: root --force が効くので勧め、
# 案内どおりに実行すると向きを入れ替えられる。
fake_proc_add 1313 "$S20" claude ttys013 1313; fake_pane_add %13 /dev/ttys013
export MOCK_LIVE_PANES="%11 %12 %13"
put_entry %12 %13 "#c20"
reg17 1212 sid-c20 %12 link %11
ck "登記に生きた親があり lease で祖先なら exit 1" "1"  "$RC"
ck "このときは root --force を勧める"            "yes" "$(grep -qF "'oe register root --force'" "$_TMP_DIR/r17.err" && echo yes || echo no)"
reg17 1212 sid-c20 %12 root --force
ck "生きた親からの root --force は lease の親を外す" "" "$(lease_parent "$C20")"
reg17 1212 sid-c20 %12 link %11
ck "案内どおりに実行すると link は exit 0"           "0"   "$RC"
ck "向きを入れ替えた登記（%11 の親が %12）"      "%12" "$(ent_parent %11)"
ck "向きを入れ替えた lease（親の lease の親が子の lease）" "$C20" "$(lease_parent "$P20")"

echo "[21] #510: 案内どおりに向きを入れ替え、root をもう一度実行しても、登記と lease の親子が輪にならず、向きがそろう"
# [20] と同じ偽の ps・tmux で、親 %21 と子 %22 から始める（第三者レビューの再現の手順）。
reset_fake_proc
fake_proc_add 2121 "$S20" claude ttys021 2121; fake_proc_add 2222 "$S20" claude ttys022 2222
fake_pane_add %21 /dev/ttys021; fake_pane_add %22 /dev/ttys022
reset_state; export MOCK_LIVE_PANES="%21 %22"
WS21A="$_TMP_DIR/ws21a"; WS21B="$_TMP_DIR/ws21b"; mkdir -p "$WS21A" "$WS21B"
reg17 2121 sid-p21 %21 root --label cockpit -w "$WS21A"
reg17 2222 sid-c21 %22 root --label "#c21" -w "$WS21B"
reg17 2121 sid-p21 %21 link %22
P21="$(lid_of_sid sid-p21)"; C21="$(lid_of_sid sid-c21)"
ck "前置き: 子の登記の親は親のペイン"            "%21" "$(ent_parent %22)"
ck "前置き: 子の lease の親は親の lease"         "$P21" "$(lease_parent "$C21")"
reg17 2222 sid-c21 %22 root --force
ck "root --force は exit 0"                      "0"   "$RC"
ck "root --force で自分の登記は root"            ""    "$(ent_parent %22)"
ck "root --force で自分の lease の親も外す"      ""    "$(lease_parent "$C21")"
ck "lease の親を外したことを出す"                "yes" "$(grep -q "lease ${C21} の親（${P21}）を外しました" "$_TMP_DIR/r17.err" && echo yes || echo no)"
reg17 2222 sid-c21 %22 link %21
ck "入れ替えの link は exit 0"                   "0"   "$RC"
ck "入れ替えたあと: 親だったペインの登記の親は %22" "%22" "$(ent_parent %21)"
ck "入れ替えたあと: 親だった lease の親は子の lease" "$C21" "$(lease_parent "$P21")"
reg17 2222 sid-c21 %22 root
ck "root の再実行は exit 0"                    "0"   "$RC"
ck "再実行したあと: %22 の登記は root のまま"    ""    "$(ent_parent %22)"
ck "再実行したあと: %21 の登記の親は %22 のまま" "%22" "$(ent_parent %21)"
ck "再実行したあと: 子だった lease の親は空のまま" "" "$(lease_parent "$C21")"
ck "再実行したあと: 親だった lease の親は子の lease のまま" "$C21" "$(lease_parent "$P21")"
# root の補完の経路: 登記と lease が食い違ったまま（登記では %21 が %22 の子、lease では %22 の lease の親が %21 の lease）
# root を実行しても、%21 の lease の親に %22 の lease を補わない（補うと lease の親子が輪になる）。
reset_state; export MOCK_LIVE_PANES="%21 %22"
put_entry %22 "" "#c21"; put_entry %21 %22 "cockpit"
set_lease_parent() { # <lease_id> <parent_lease_id>（試験の前置きとして記録を直に書く）
  jq -c --arg p "$2" '.parent_lease_id = $p' "$OE_LEASE_DIR/$1.json" > "$_TMP_DIR/lease-edit.json" \
    && mv "$_TMP_DIR/lease-edit.json" "$OE_LEASE_DIR/$1.json"
}
set_lease_parent "$P21" ""; set_lease_parent "$C21" "$P21"
ck "前置き: 親だった lease の親は空"             ""    "$(lease_parent "$P21")"
ck "前置き: 子の lease の親は親の lease"         "$P21" "$(lease_parent "$C21")"
reg17 2222 sid-c21 %22 root
ck "食い違ったままの root も exit 0"             "0"   "$RC"
ck "補完で lease の輪を作らない（親だった lease の親は空のまま）" "" "$(lease_parent "$P21")"
ck "補わなかった理由を出す"                      "yes" "$(grep -q '輪' "$_TMP_DIR/r17.err" && echo yes || echo no)"

echo "=== RESULT: pass=${PASS} fail=${FAIL} ==="
oe_test_reached_end
[[ "$FAIL" -eq 0 ]]
