#!/usr/bin/env bash
set -uo pipefail

# test_agent.sh — lib/agent.sh（#562）の検査。bash 5 と bash 3.2（/bin/bash）の両方で回す。
#   T-2 の一部（既定の引数・モードの上書き）・T-3 の一部（権限のモードと elevated）・T-4 の一部（許す名前の集合）・
#   T-6（oe_agent_self・mock の ps で親をたどる）・T-7 の一部（復帰の案内の1行）

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=../lib/agent.sh
. "$PROJECT_DIR/lib/agent.sh"

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT

PASS=0; FAIL=0
ck() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then echo "  PASS: $label"; PASS=$((PASS+1));
  else echo "  FAIL: $label (want=[$expected] got=[$actual])"; FAIL=$((FAIL+1)); fi
}
rc_of() { "$@" >/dev/null 2>&1; echo $?; }

echo "[1] 名前の集合"
ck "claude is valid" 0 "$(rc_of oe_agent_valid claude)"
ck "codex is valid" 0 "$(rc_of oe_agent_valid codex)"
ck "cursor is not valid (yet)" 1 "$(rc_of oe_agent_valid cursor)"
ck "empty is not valid" 1 "$(rc_of oe_agent_valid '')"

echo "[2] lease の binding で許すコマンド名（basename の完全一致）"
ck "claude allowed" 0 "$(rc_of oe_agent_comm_allowed claude)"
ck "codex allowed" 0 "$(rc_of oe_agent_comm_allowed codex)"
ck "absolute path is reduced to basename" 0 "$(rc_of oe_agent_comm_allowed /opt/homebrew/bin/codex)"
ck "bash is refused" 1 "$(rc_of oe_agent_comm_allowed bash)"
ck "partial match (codexd) is refused" 1 "$(rc_of oe_agent_comm_allowed codexd)"
ck "empty is refused" 1 "$(rc_of oe_agent_comm_allowed '')"

echo "[3] 既定の引数: claude は空（Claude の1行は変えない・受入 A-1）"
ck "claude default args are empty" "" "$(oe_agent_default_args claude)"
ck "claude default args stay empty with user args" "" "$(oe_agent_default_args claude --permission-mode auto)"

echo "[4] 既定の引数: codex は --no-daemon・更新の確認なし・--approve-for-me・developer の指示"
out="$(oe_agent_default_args codex | tr '\n' ' ')"
ck "codex has --no-daemon" yes "$([[ "$out" == *'--no-daemon '* ]] && echo yes || echo no)"
ck "codex disables the update check" yes "$([[ "$out" == *'-c check_for_update_on_startup=false '* ]] && echo yes || echo no)"
ck "codex has --approve-for-me by default" yes "$([[ "$out" == *'--approve-for-me '* ]] && echo yes || echo no)"
ck "codex carries developer_instructions" yes "$([[ "$out" == *'developer_instructions="'* ]] && echo yes || echo no)"
ck "developer_instructions text matches the constant" yes "$([[ "$out" == *"${OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS}"* ]] && echo yes || echo no)"
ck "developer_instructions has no newline" yes "$([[ "$OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS" != *$'\n'* ]] && echo yes || echo no)"
ck "developer_instructions has no double quote" yes "$([[ "$OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS" != *'"'* ]] && echo yes || echo no)"
ck "order: --no-daemon comes first" yes "$([[ "$out" == '--no-daemon '* ]] && echo yes || echo no)"

echo "[5] 承認のモードの上書き: 利用者が -a / -s / bypass / --yolo / --approve-for-me を渡したら既定の --approve-for-me を外す"
for a in "-a never" "--ask-for-approval never" "-s workspace-write" "--sandbox read-only" "--dangerously-bypass-approvals-and-sandbox" "--yolo" "--approve-for-me" "--sandbox=read-only" "--ask-for-approval=never"; do
  # shellcheck disable=SC2086
  out="$(oe_agent_default_args codex $a | tr '\n' ' ')"
  ck "override [$a] drops --approve-for-me" no "$([[ "$out" == *'--approve-for-me '* ]] && echo yes || echo no)"
  # shellcheck disable=SC2086
  ck "override [$a] keeps --no-daemon" yes "$([[ "$out" == *'--no-daemon '* ]] && echo yes || echo no)"
done
out="$(oe_agent_default_args codex -m gpt-5 | tr '\n' ' ')"
ck "unrelated user arg keeps --approve-for-me" yes "$([[ "$out" == *'--approve-for-me '* ]] && echo yes || echo no)"
for a in "-c sandbox_mode=danger-full-access" "--config approval_policy=never" "-c approvals_reviewer=user" "--config=sandbox_mode=read-only"; do
  # shellcheck disable=SC2086
  out="$(oe_agent_default_args codex $a | tr '\n' ' ')"
  ck "override via config key [$a] drops --approve-for-me" no "$([[ "$out" == *'--approve-for-me '* ]] && echo yes || echo no)"
done
out="$(oe_agent_default_args codex -c model=gpt-5 | tr '\n' ' ')"
ck "unrelated -c key keeps --approve-for-me" yes "$([[ "$out" == *'--approve-for-me '* ]] && echo yes || echo no)"
ck "developer_instructions has no backslash" yes "$([[ "$OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS" != *'\'* ]] && echo yes || echo no)"
ck "developer_instructions has no control characters" yes "$(printf '%s' "$OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS" | LC_ALL=C grep -q '[[:cntrl:]]' && echo no || echo yes)"

echo "[6] 権限のモードの読み方と elevated"
ck "claude default" default "$(oe_agent_permission_mode claude)"
ck "claude --permission-mode auto" auto "$(oe_agent_permission_mode claude --permission-mode auto)"
ck "claude --permission-mode=plan" plan "$(oe_agent_permission_mode claude --permission-mode=plan)"
ck "claude bypass" bypassPermissions "$(oe_agent_permission_mode claude --dangerously-skip-permissions)"
ck "codex default is approve-for-me" approve-for-me "$(oe_agent_permission_mode codex)"
ck "codex -a never" never "$(oe_agent_permission_mode codex -a never)"
ck "codex --ask-for-approval=on-request" on-request "$(oe_agent_permission_mode codex --ask-for-approval=on-request)"
ck "codex -s workspace-write" sandbox:workspace-write "$(oe_agent_permission_mode codex -s workspace-write)"
ck "codex -s danger-full-access is elevated" bypassPermissions "$(oe_agent_permission_mode codex -s danger-full-access)"
ck "codex --sandbox=danger-full-access is elevated" bypassPermissions "$(oe_agent_permission_mode codex --sandbox=danger-full-access)"
ck "codex bypass flag is elevated" bypassPermissions "$(oe_agent_permission_mode codex --dangerously-bypass-approvals-and-sandbox)"
ck "codex --yolo is elevated" bypassPermissions "$(oe_agent_permission_mode codex --yolo)"
ck "codex -a never -s danger-full-access is elevated" bypassPermissions "$(oe_agent_permission_mode codex -a never -s danger-full-access)"
ck "codex -s danger-full-access -a never stays elevated" bypassPermissions "$(oe_agent_permission_mode codex -s danger-full-access -a never)"
# -c / --config で設定の鍵として指定した形も同じに読む（Copilot の指摘）
ck "codex -c sandbox_mode=danger-full-access is elevated" bypassPermissions "$(oe_agent_permission_mode codex -c sandbox_mode=danger-full-access)"
ck "codex -c 'sandbox_mode=\"danger-full-access\"' (TOML quotes) is elevated" bypassPermissions "$(oe_agent_permission_mode codex -c 'sandbox_mode="danger-full-access"')"
ck "codex --config=sandbox_mode=danger-full-access is elevated" bypassPermissions "$(oe_agent_permission_mode codex --config=sandbox_mode=danger-full-access)"
ck "codex -c sandbox_mode=read-only" sandbox:read-only "$(oe_agent_permission_mode codex -c sandbox_mode=read-only)"
ck "codex -c approval_policy=never" never "$(oe_agent_permission_mode codex -c 'approval_policy="never"')"
ck "codex -c model=x keeps the default mode" approve-for-me "$(oe_agent_permission_mode codex -c model=x)"
ck "elevated predicate: bypassPermissions" 0 "$(rc_of oe_agent_mode_is_elevated bypassPermissions)"
ck "elevated predicate: never is not elevated" 1 "$(rc_of oe_agent_mode_is_elevated never)"
ck "elevated predicate: auto is not elevated" 1 "$(rc_of oe_agent_mode_is_elevated auto)"

echo "[7] 画面: 入力欄の記号と補完の文"
ck "claude prompt chars" '❯' "$(oe_agent_prompt_chars claude)"
ck "codex prompt chars include › and »" '❯›»' "$(oe_agent_prompt_chars codex)"
ck "unknown falls back to claude" '❯' "$(oe_agent_prompt_chars '')"
ck "codex placeholder includes Ask Codex" yes "$(oe_agent_placeholder_re codex | grep -qF 'Ask Codex to do anything' && echo yes || echo no)"
ck "claude placeholder has no Ask Codex" no "$(oe_agent_placeholder_re claude | grep -qF 'Ask Codex' && echo yes || echo no)"

echo "[7b] #795: 終了コード 1 の子の分類（oe_agent_exit1_state）"
ck "claude exit 1" protocol_error "$(oe_agent_exit1_state claude)"
ck "claude-safe exit 1" protocol_error "$(oe_agent_exit1_state claude-safe)"
ck "codex exit 1" partial "$(oe_agent_exit1_state codex)"
ck "cursor-agent exit 1" partial "$(oe_agent_exit1_state cursor-agent)"
ck "no cli exit 1" partial "$(oe_agent_exit1_state "")"

echo "[8] oe_agent_self: claude の環境"
# shellcheck disable=SC2016
out="$(env -u CODEX_THREAD_ID CLAUDE_PID=4242 CLAUDE_CODE_SESSION_ID=sid-1 bash -c '. "$0"; oe_agent_self && printf "%s %s %s" "$OE_AGENT_SELF" "$OE_AGENT_SELF_PID" "$OE_AGENT_SELF_SID"' "$PROJECT_DIR/lib/agent.sh")"
ck "claude self" "claude 4242 sid-1" "$out"

echo "[9] oe_agent_self: codex の環境（mock の ps で親をたどる）"
cat > "$_TMP_DIR/ps" <<'EOF'
#!/usr/bin/env bash
# mock: ps -o ppid= -p <pid> / ps -o comm= -p <pid>。連鎖: <自分のシェル>(bash) -> 400(bash) -> 300(codex) -> 1
case "$*" in
  *"-o ppid= -p 400"*) echo " 300" ;;
  *"-o ppid= -p 300"*) echo " 1" ;;
  *"-o ppid= -p "*) echo " 400" ;;
  *"-o comm= -p 400"*) echo "/opt/homebrew/bin/bash" ;;
  *"-o comm= -p 300"*) echo "/opt/homebrew/Caskroom/codex/0.167.2/bin/codex" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$_TMP_DIR/ps"
# 本物の関数は自分の pid（$$）から始める。mock は知らない pid の親を 400 と答えるので、どのシェルからでも同じ連鎖に乗る。
# shellcheck disable=SC2016  # $0 は子のシェルで展開させる
out="$(env -u CLAUDE_PID -u CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID=thr-9 OE_TPI_PS="$_TMP_DIR/ps" bash -c '. "$0"; oe_agent_self && printf "%s %s %s" "$OE_AGENT_SELF" "$OE_AGENT_SELF_PID" "$OE_AGENT_SELF_SID"' "$PROJECT_DIR/lib/agent.sh")"
ck "codex self via oe_agent_self (ancestor walk through mock ps)" "codex 300 thr-9" "$out"
# shellcheck disable=SC2016
out="$(env -u CLAUDE_PID -u CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID=thr-9 OE_TPI_PS=/usr/bin/false bash -c '. "$0"; oe_agent_self; echo "rc=$? sid=$OE_AGENT_SELF_SID pid=[$OE_AGENT_SELF_PID]"' "$PROJECT_DIR/lib/agent.sh")"
ck "codex self without a reachable codex pid fails but keeps the session id" "rc=1 sid=thr-9 pid=[]" "$out"
# 自分のペインの前面のプロセスと突き合わせる（DJ-8）: 一致すれば通り、違えば止まる。前面が読めなければ突き合わせない
# shellcheck disable=SC2016
out="$(env -u CLAUDE_PID -u CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID=thr-9 OE_TPI_PS="$_TMP_DIR/ps" TMUX_PANE=%4 bash -c '. "$0"; _OE_TPI_TAB="$(printf "\t")"; oe_tpi_pane_foreground() { printf "300\tThu Nov 13"; }; oe_agent_self; echo "rc=$? pid=$OE_AGENT_SELF_PID"' "$PROJECT_DIR/lib/agent.sh")"
ck "foreground pid matches -> ok" "rc=0 pid=300" "$out"
# shellcheck disable=SC2016
out="$(env -u CLAUDE_PID -u CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID=thr-9 OE_TPI_PS="$_TMP_DIR/ps" TMUX_PANE=%4 bash -c '. "$0"; _OE_TPI_TAB="$(printf "\t")"; oe_tpi_pane_foreground() { printf "999\tThu Nov 13"; }; oe_agent_self; echo "rc=$? pid=[$OE_AGENT_SELF_PID] sid=$OE_AGENT_SELF_SID"' "$PROJECT_DIR/lib/agent.sh")"
ck "foreground pid differs -> stop without pid (keeps sid)" "rc=1 pid=[] sid=thr-9" "$out"
# shellcheck disable=SC2016
out="$(env -u CLAUDE_PID -u CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID=thr-9 OE_TPI_PS="$_TMP_DIR/ps" TMUX_PANE=%4 bash -c '. "$0"; oe_tpi_pane_foreground() { return 2; }; oe_agent_self; echo "rc=$? pid=$OE_AGENT_SELF_PID"' "$PROJECT_DIR/lib/agent.sh")"
ck "foreground unreadable -> no cross-check" "rc=0 pid=300" "$out"
# CLAUDE_* が tmux の環境から引き継がれていても、CODEX_THREAD_ID があれば自分は codex である
# shellcheck disable=SC2016
out="$(CLAUDE_PID=1 CLAUDE_CODE_SESSION_ID=leaked CODEX_THREAD_ID=thr-9 OE_TPI_PS=/usr/bin/false bash -c '. "$0"; oe_agent_self; echo "$OE_AGENT_SELF $OE_AGENT_SELF_SID"' "$PROJECT_DIR/lib/agent.sh")"
ck "CODEX_THREAD_ID wins over leaked CLAUDE_* env" "codex thr-9" "$out"
# shellcheck disable=SC2016
out="$(env -u CLAUDE_PID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID bash -c '. "$0"; oe_agent_self; echo "rc=$?"' "$PROJECT_DIR/lib/agent.sh")"
ck "no env -> rc 1" "rc=1" "$out"

echo "[10] 復帰の案内の1行"
out="$(oe_agent_resume_hint claude /tmp/ws 01KZ1VQA1979K4S2MMH5YY24ZJ 2 abc-123)"
ck "claude hint" "cd /tmp/ws && OE_LEASE_ID=01KZ1VQA1979K4S2MMH5YY24ZJ OE_GENERATION=2 claude --resume abc-123" "$out"
out="$(oe_agent_resume_hint codex /tmp/ws 01KZ1VQA1979K4S2MMH5YY24ZJ 1 abc-123)"
ck "codex hint starts with cd and codex --no-daemon" yes "$([[ "$out" == 'cd /tmp/ws && OE_LEASE_ID=01KZ1VQA1979K4S2MMH5YY24ZJ OE_GENERATION=1 codex --no-daemon -c check_for_update_on_startup=false -c '* ]] && echo yes || echo no)"
ck "codex hint ends with resume <sid>" yes "$([[ "$out" == *' resume abc-123' ]] && echo yes || echo no)"
ck "codex hint carries developer_instructions" yes "$([[ "$out" == *'developer_instructions='* ]] && echo yes || echo no)"

echo "[H10] #562: oe_agent_codex_sandbox_args — git でない workspace と tmux の外"
mkdir -p "$_TMP_DIR/h10/state" "$_TMP_DIR/h10/sock" "$_TMP_DIR/h10/plain"
_st="$(cd "$_TMP_DIR/h10/state" && pwd -P)"; _sk="$(cd "$_TMP_DIR/h10/sock" && pwd -P)/default"
out="$(OE_AGENT_CODEX_STATE_DIR="$_TMP_DIR/h10/state" OE_AGENT_CODEX_TMUX_SOCKET="$_TMP_DIR/h10/sock/default" oe_agent_codex_sandbox_args "$_TMP_DIR/h10/plain" | tr '\n' ' ')"
ck "git でなければ状態の置き場とソケットだけ" "--add-dir ${_st} -c sandbox_workspace_write.network_access=true -c features.network_proxy.enabled=true -c features.network_proxy.unix_sockets={\"${_sk}\"=\"allow\"} " "$out"
out="$(TMUX="" OE_AGENT_CODEX_TMUX_SOCKET="" OE_AGENT_CODEX_STATE_DIR="$_TMP_DIR/h10/state" oe_agent_codex_sandbox_args "$_TMP_DIR/h10/plain" | tr '\n' ' ')"
ck "tmux の外ではネットワークの指定を出さない（外への通信を開かない）" "--add-dir ${_st} " "$out"
out="$(TMUX="" OE_AGENT_CODEX_TMUX_SOCKET="" OE_AGENT_CODEX_STATE_DIR="$_TMP_DIR/h10/none" oe_agent_codex_sandbox_args "$_TMP_DIR/h10/plain" | tr '\n' ' ')"
ck "状態の置き場が無ければ足さない" "" "$out"
# 実装SO の指摘: ソケットのパスは TOML の文字列として正しく逃がす（" と \ を含む置き場）
mkdir -p "$_TMP_DIR/h10/q\"b\\c"
_qk="$(cd "$_TMP_DIR/h10/q\"b\\c" && pwd -P)/sock"
out="$(OE_AGENT_CODEX_STATE_DIR="$_TMP_DIR/h10/none" OE_AGENT_CODEX_TMUX_SOCKET="$_TMP_DIR/h10/q\"b\\c/sock" oe_agent_codex_sandbox_args "$_TMP_DIR/h10/plain" | tail -1)"
if python3 -c 'import tomllib' 2>/dev/null; then
  got="$(printf '%s' "${out#features.network_proxy.unix_sockets=}" | python3 -c 'import sys,tomllib; v=tomllib.loads("v = "+sys.stdin.read())["v"]; print(list(v.keys())[0] + "=" + v[list(v.keys())[0]])' 2>&1)"
  ck "引用符とバックスラッシュを含むソケットのパスが TOML として元のパスに戻る" "${_qk}=allow" "$got"
else
  echo "  SKIP: tomllib が無いので TOML の解析は見ない"
fi
# 実装SO の指摘: 利用者の引数がネットワークの設定に触れていたら、ネットワークの3つを出さない
for ua in "-c features.network_proxy.enabled=false" "--config sandbox_workspace_write.network_access=false" "--config=features.network_proxy.unix_sockets={}" "-c sandbox_workspace_write={network_access=true}"; do
  # shellcheck disable=SC2086  # 利用者の引数を語に分けて渡す
  out="$(OE_AGENT_CODEX_STATE_DIR="$_TMP_DIR/h10/state" OE_AGENT_CODEX_TMUX_SOCKET="$_TMP_DIR/h10/sock/default" oe_agent_codex_sandbox_args "$_TMP_DIR/h10/plain" $ua | tr '\n' ' ')"
  ck "利用者の引数（${ua}）があればネットワークの指定を出さない" "--add-dir ${_st} " "$out"
done
out="$(OE_AGENT_CODEX_STATE_DIR="$_TMP_DIR/h10/state" OE_AGENT_CODEX_TMUX_SOCKET="$_TMP_DIR/h10/sock/default" oe_agent_codex_sandbox_args "$_TMP_DIR/h10/plain" -m gpt-5 -c model_reasoning_effort=high | grep -c network_access)"
ck "ネットワークに触れない利用者の引数なら出す" "1" "$out"
# #562 のレビュー: Codex が受け付ける値をつなげた書き方も拾う（-cKEY=V・-c=KEY=V・--config=KEY=V・鍵の前後の空白）
for ua in "-cfeatures.network_proxy.enabled=false" "-c=features.network_proxy.enabled=false" "--config=features.network_proxy.enabled=false" "-csandbox_workspace_write.network_access=true"; do
  out="$(OE_AGENT_CODEX_STATE_DIR="$_TMP_DIR/h10/state" OE_AGENT_CODEX_TMUX_SOCKET="$_TMP_DIR/h10/sock/default" oe_agent_codex_sandbox_args "$_TMP_DIR/h10/plain" "$ua" | grep -c network_access)"
  ck "つなげた形（${ua}）でもネットワークの指定を出さない" "0" "$out"
done
out="$(OE_AGENT_CODEX_STATE_DIR="$_TMP_DIR/h10/state" OE_AGENT_CODEX_TMUX_SOCKET="$_TMP_DIR/h10/sock/default" oe_agent_codex_sandbox_args "$_TMP_DIR/h10/plain" -c " features.network_proxy.enabled =false" | grep -c network_access)"
ck "鍵の前後に空白があっても拾う" "0" "$out"
ck "-sdanger-full-access は bypassPermissions" "bypassPermissions" "$(oe_agent_permission_mode codex -sdanger-full-access)"
ck "-s=danger-full-access は bypassPermissions" "bypassPermissions" "$(oe_agent_permission_mode codex -s=danger-full-access)"
ck "-csandbox_mode=danger-full-access は bypassPermissions" "bypassPermissions" "$(oe_agent_permission_mode codex -csandbox_mode=danger-full-access)"
ck "--sandbox=danger-full-access は bypassPermissions" "bypassPermissions" "$(oe_agent_permission_mode codex --sandbox=danger-full-access)"
ck "-anever は never" "never" "$(oe_agent_permission_mode codex -anever)"
r=no; oe_agent_has_mode_override codex -sworkspace-write && r=yes
ck "-sworkspace-write はモードの指定（既定の --approve-for-me を外す）" "yes" "$r"
r=no; oe_agent_has_mode_override codex -capproval_policy=never && r=yes
ck "-capproval_policy=never はモードの指定" "yes" "$r"
r=no; oe_agent_has_mode_override codex -cmodel=gpt-5 && r=yes
ck "-cmodel=gpt-5 はモードの指定でない" "no" "$r"
r=no; oe_agent_mode_is_elevated "$(oe_agent_permission_mode codex -sdanger-full-access)" && r=yes
ck "-sdanger-full-access は elevated" "yes" "$r"
case "$OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS" in *"委譲の書面で頼まれた作業についてだけ"*"書面を受け取っていない会話は報告しない"*) r=yes ;; *) r=no ;; esac
ck "決まりの文は報告を書面の作業に絞る（Q120）" "yes" "$r"
case "$OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS" in *"oe は、ほかのコマンドとつながず"*) r=yes ;; *) r=no ;; esac
ck "決まりの文に単独で打つ1文がある" "yes" "$r"

echo "[#653] Codex のログ照合"
log_home="$_TMP_DIR/no-zstd-home"
commands="$_TMP_DIR/no-zstd-bin"
mkdir -p "$log_home/sessions" "$commands"
for tool in find head sed jq; do ln -s "$(command -v "$tool")" "$commands/$tool"; done
log_base="$log_home/sessions/rollout-2026-12-01T00-00-00-thread-test"
: > "$log_base.jsonl.zst"
printf '%s\n' '{"type":"session_meta","payload":{"id":"thread-test","source":"cli"}}' > "${log_base}_rollout.jsonl"
source_without_zstd() {
  PATH="$commands" CODEX_HOME="$log_home" CODEX_THREAD_ID=thread-test oe_agent_codex_caller_source
}
ck "zstd が無くても、平文の巻き戻しログは読める" "cli" "$(source_without_zstd)"
mv "${log_base}_rollout.jsonl" "$log_home/backup"
ck "zstd が無く、圧縮ログだけなら rc 4" "4" "$(rc_of source_without_zstd)"
printf '%s\n' '{"type":"session_meta","payload":{"id":"wrong-thread","source":"cli"}}' > "${log_base}_rollout.jsonl"
ck "ファイル名と session_meta.id が不一致なら拒む" "4" "$(rc_of source_without_zstd)"
mv "$log_home/backup" "${log_base}_rollout.jsonl"
printf '%s\n' '{"type":"session_meta","payload":{"id":"thread-test","source":"exec"}}' > "$log_base.jsonl"
ck "複数の読み取れるログで source が一致しなければ拒む" "4" "$(rc_of source_without_zstd)"

echo "[#493] claude: bypass に届く別の書き方も bypassPermissions と読み、elevated にする"
# claude_elev <args...> — claude の子のモードを読み、elevated なら yes を出す
claude_elev() { if oe_agent_mode_is_elevated "$(oe_agent_permission_mode claude "$@")"; then echo yes; else echo no; fi; }
BYPASS_JSON='{"permissions":{"defaultMode":"bypassPermissions"}}'
printf '%s\n' "$BYPASS_JSON" > "$_TMP_DIR/bypass-settings.json"
# 塞ぐ側: --settings は JSON の文字列でもファイルのパスでも、= でつないでも、中身を読まずに在るだけで elevated
ck "--settings <JSON の文字列> は bypassPermissions" bypassPermissions "$(oe_agent_permission_mode claude --settings "$BYPASS_JSON")"
ck "--settings=<JSON の文字列> は bypassPermissions" bypassPermissions "$(oe_agent_permission_mode claude "--settings=${BYPASS_JSON}")"
ck "--settings <絶対パス> は elevated" yes "$(claude_elev --settings "$_TMP_DIR/bypass-settings.json")"
ck "--settings <相対パス> は elevated（子の workspace から読まれるので中身を確かめない）" yes "$(claude_elev --settings ./settings.json)"
ck "--settings=<パス> は elevated" yes "$(claude_elev "--settings=$_TMP_DIR/bypass-settings.json")"
ck "--settings の値の大文字小文字は問わない" yes "$(claude_elev --settings '{"permissions":{"defaultMode":"BYPASSPERMISSIONS"}}')"
ck "--settings で hooks や allow を渡す形も elevated" yes "$(claude_elev --settings '{"permissions":{"allow":["Bash"]},"disableAllHooks":true}')"
ck "flag の名前の大文字小文字も問わない（--Settings）" yes "$(claude_elev --Settings "$BYPASS_JSON")"
# 塞ぐ側: 起動のあとで bypass に切り替えられる形
ck "--allow-dangerously-skip-permissions は bypassPermissions" bypassPermissions "$(oe_agent_permission_mode claude --allow-dangerously-skip-permissions)"
ck "--allow-dangerously-skip-permissions --permission-mode auto も elevated" yes "$(claude_elev --allow-dangerously-skip-permissions --permission-mode auto)"
ck "--ALLOW-DANGEROUSLY-SKIP-PERMISSIONS も elevated" yes "$(claude_elev --ALLOW-DANGEROUSLY-SKIP-PERMISSIONS)"
# 塞ぐ側: --permission-mode との組み合わせ。後ろの --permission-mode で bypass を下げない
ck "--dangerously-skip-permissions --permission-mode auto は elevated のまま" yes "$(claude_elev --dangerously-skip-permissions --permission-mode auto)"
ck "--permission-mode bypassPermissions --permission-mode=auto は elevated のまま" yes "$(claude_elev --permission-mode bypassPermissions --permission-mode=auto)"
ck "--settings <bypass> --permission-mode default は elevated" yes "$(claude_elev --settings "$BYPASS_JSON" --permission-mode default)"
ck "--permission-mode auto --settings <bypass> は elevated" yes "$(claude_elev --permission-mode auto --settings "$BYPASS_JSON")"
ck "--permission-mode の値に flag を食わせても elevated（--permission-mode --dangerously-skip-permissions）" yes "$(claude_elev --permission-mode --dangerously-skip-permissions)"
ck "--permission-mode の値の大文字小文字は問わない（BYPASSPERMISSIONS）" bypassPermissions "$(oe_agent_permission_mode claude --permission-mode BYPASSPERMISSIONS)"
ck "--permission-mode=bypasspermissions も bypassPermissions" bypassPermissions "$(oe_agent_permission_mode claude --permission-mode=bypasspermissions)"
# 広げすぎない側: 権限に触れない引数と、bypass でないモードは今までどおり
ck "引数なしは default のまま" default "$(oe_agent_permission_mode claude)"
ck "--model と --effort は default のまま" default "$(oe_agent_permission_mode claude --model opus --effort high)"
ck "--permission-mode auto --add-dir は auto のまま" auto "$(oe_agent_permission_mode claude --permission-mode auto --add-dir /tmp/x)"
ck "--permission-mode acceptEdits の表示は渡した値のまま" acceptEdits "$(oe_agent_permission_mode claude --permission-mode acceptEdits)"
ck "--setting-sources は --settings と読まない" no "$(claude_elev --setting-sources user,project)"
ck "ほかの引数の値の中の文字（--settings・bypassPermissions）は読まない" no "$(claude_elev --append-system-prompt 'see --settings and bypassPermissions' --model bypassPermissions)"
ck "--permission-mode plan は elevated でない" no "$(claude_elev --permission-mode plan)"

echo
echo "PASS=$PASS FAIL=$FAIL"
oe_test_reached_end
[[ "$FAIL" -eq 0 ]]
