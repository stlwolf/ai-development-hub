#!/usr/bin/env bash
set -uo pipefail

# test_prompt_receipt.sh — #299 P1/P3 の検証。
#   1) canonical/hooks/scripts/oe-prompt-receipt.sh（受け手側の取り込み印）
#   2) bin/oe-selfcheck（バージョンに固定された前提の点検・3値判定）
#
# 実 tmux 不要。hook は stdin の payload と env（TMUX_PANE / TMUX）だけで動くので、
# 隔離した OE_EVENT_DIR に対して直接叩く。selfcheck は env で各置き場を差し替えて
# 「陽性対照が無いときに ok を名乗らない」ことを見る。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_DIR="$(cd "$PROJECT_DIR/../.." && pwd)"
HOOK="$REPO_DIR/canonical/hooks/scripts/oe-prompt-receipt.sh"
SELFCHECK="$PROJECT_DIR/bin/oe-selfcheck"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
[[ -f "$HOOK" ]] || { echo "FAIL: hook not found: $HOOK"; exit 1; }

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

NONCE="01KZ1VQA1979K4S2MMH5YY24ZJ"
NONCE2="01KZ1VQA1979K4S2MMH5YY24ZK"

new_env() {   # 隔離した state を作り、送信 1 件（nonce 付き）を仕込む
  EVDIR="$_TMP_DIR/ev$RANDOM"; mkdir -p "$EVDIR"
  EVFILE="$EVDIR/oe-events.jsonl"
  DIAG="$EVDIR/oe-receipt-diag.jsonl"
  jq -cn --arg n "$NONCE" \
    '{ts:"2026-08-03T00:00:00+00:00",type:"message_sent",
      from:{pane:"%59",role:"parent",label:"boss"},to:{pane:"%66",role:"child",label:"kid"},
      preview:"hi",delivery_signal:"unknown",delivery_receipt:{nonce:$n}}' > "$EVFILE"
}
run_hook() { # run_hook <prompt-json-string> [env assignments...]
  printf '%s' "$1" | OE_EVENT_DIR="$EVDIR" TMUX_PANE="${HP_PANE-%66}" TMUX="${HP_TMUX-oe,9999,0}" \
    "$BASH" "$HOOK" 2>"$_TMP_DIR/err.txt"
}
last_ev() { tail -n 1 "$EVFILE"; }
nlines()  { [[ -s "$EVFILE" ]] && wc -l < "$EVFILE" | tr -d '[:space:]' || echo 0; }

echo "[1] タグ付き prompt: ペインに束縛された取り込み印が出る / stdout は汚さない"
new_env
out="$(run_hook "$(jq -cn --arg n "$NONCE" '{prompt:("やって [oe:" + $n + "]")}')")"
ck "stdout は空（モデル文脈を汚さない）" ""                 "$out"
ck "stderr は空"                        ""                 "$(cat "$_TMP_DIR/err.txt")"
ck "type"                               "prompt_received"  "$(last_ev | jq -r .type)"
ck "from=取り込んだ側のペイン"           "%66"              "$(last_ev | jq -r .from.pane)"
# 送信元は emit 時点で引けない（送信側は finalize 後に message_sent を書くので受領印が先）。
# read 側が nonce で突き合わせる。空 = 不明を honest に空で表す。
ck "to は空（送信元は read 時に nonce で解決する）" ""      "$(last_ev | jq -r .to.pane)"
ck "nonce"                              "$NONCE"           "$(last_ev | jq -r .nonce)"
ck "covers_count を持たない（report_received の意味を継がない）" "null" "$(last_ev | jq -r '.covers_count // "null"')"

echo "[2] タグ無し prompt: 何も書かない・無音（データ不在は環境エラーではない）"
new_env
before="$(nlines)"
out="$(run_hook '{"prompt":"ふつうの手で入力したプロンプト"}')"
ck "追記しない"   "$before" "$(nlines)"
ck "stdout 空"    ""        "$out"
ck "stderr 空"    ""        "$(cat "$_TMP_DIR/err.txt")"
ck "診断も書かない" "0"       "$([[ -f "$DIAG" ]] && wc -l < "$DIAG" | tr -d '[:space:]' || echo 0)"

echo "[3] TMUX_PANE が無い: 束縛できないので環境エラーとして診断に残す（黙って捨てない）"
new_env
before="$(nlines)"
out="$(printf '%s' "$(jq -cn --arg n "$NONCE" '{prompt:("x [oe:" + $n + "]")}')" \
  | OE_EVENT_DIR="$EVDIR" env -u TMUX_PANE bash "$HOOK" 2>"$_TMP_DIR/err.txt")"
ck "受領印は書かない"     "$before" "$(nlines)"
ck "stdout 空"           ""        "$out"
ck "stderr に出す"        "1"       "$(grep -c 'no-tmux-pane' "$_TMP_DIR/err.txt")"
ck "診断ファイルへ残す"    "1"       "$(jq -rs '[ .[] | select(.reason=="no-tmux-pane") ] | length' "$DIAG" 2>/dev/null)"
ck "診断は env-error 種別" "env-error" "$(jq -rs '.[0].kind' "$DIAG" 2>/dev/null)"

echo "[4] 送信ログに無い nonce でも印は出す（突き合わせは read 側の責務）"
new_env
out="$(run_hook "$(jq -cn --arg n "$NONCE2" '{prompt:("y [oe:" + $n + "]")}')")"
ck "印は出る"           "prompt_received" "$(last_ev | jq -r .type)"
ck "送信元は空"          ""                "$(last_ev | jq -r .to.pane)"
ck "nonce は保つ"        "$NONCE2"         "$(last_ev | jq -r .nonce)"
ck "環境エラーにはしない" "0"               "$([[ -f "$DIAG" ]] && wc -l < "$DIAG" | tr -d '[:space:]' || echo 0)"

echo "[5] 本文に複数タグ: 末尾側を採る（引用された古いタグに引っ張られない）"
new_env
out="$(run_hook "$(jq -cn --arg a "$NONCE2" --arg b "$NONCE" \
  '{prompt:("引用 [oe:" + $a + "] のあと本物 [oe:" + $b + "]")}')")"
ck "末尾のタグを採る" "$NONCE" "$(last_ev | jq -r .nonce)"

echo "[6] 同じ nonce の重複: write は追記のみ・read でまとめると 1 件"
new_env
run_hook "$(jq -cn --arg n "$NONCE" '{prompt:("z [oe:" + $n + "]")}')" >/dev/null
run_hook "$(jq -cn --arg n "$NONCE" '{prompt:("z [oe:" + $n + "]")}')" >/dev/null
ck "2 行とも追記" "2" "$(jq -rs '[ .[] | select(.type=="prompt_received") ] | length' "$EVFILE")"
ck "read でまとめれば 1 件" "1" "$(jq -rs '[ .[] | select(.type=="prompt_received") | .nonce ] | unique | length' "$EVFILE")"

echo "[7] 壊れたタグ（ULID でない）は読み取らない"
new_env
before="$(nlines)"
out="$(run_hook '{"prompt":"w [oe:not-a-ulid]"}')"
ck "追記しない" "$before" "$(nlines)"
ck "stdout 空"  ""        "$out"

echo "[7b] #562 T-10: Codex の形の標準入力（session_id・turn_id・transcript_path・cwd・model 付き）でも同じ印が出る"
new_env
out="$(run_hook "$(jq -cn --arg n "$NONCE" '{session_id:"01a1d101-9b34-70d2-866f-c3c5a7c987ae", turn_id:"t-1", transcript_path:"/x/rollout.jsonl", cwd:"/ws", hook_event_name:"UserPromptSubmit", model:"gpt-6.1-sol", permission_mode:"on-request", prompt:("やって [oe:" + $n + "]")}')")"
ck "印は出る"  "prompt_received" "$(last_ev | jq -r .type)"
ck "nonce"    "$NONCE"           "$(last_ev | jq -r .nonce)"
ck "pane は TMUX_PANE（受け手の自分のペイン・from）" "%66" "$(last_ev | jq -r .from.pane)"
ck "stdout は空（Codex では標準出力がモデルの文脈に足される）" "" "$out"

echo "[7c] #562 マージ後: Codex のペインの主の会話でない会話（codex exec・サブエージェント）は印を記録しない"
printf '%s\n' '{"type":"session_meta","payload":{"id":"x-exec","source":"exec"}}' > "$_TMP_DIR/exec.jsonl"
printf '%s\n' '{"type":"session_meta","payload":{"id":"x-cli","source":"cli"}}' > "$_TMP_DIR/cli.jsonl"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"x"}}' > "$_TMP_DIR/claude.jsonl"
new_env; n0="$(wc -l < "$EVFILE" | tr -d ' ')"
run_hook "$(jq -cn --arg n "$NONCE" --arg t "$_TMP_DIR/exec.jsonl" '{session_id:"x-exec", transcript_path:$t, hook_event_name:"UserPromptSubmit", prompt:("引用 [oe:" + $n + "]")}')" >/dev/null
ck "codex exec の会話では記録しない" "$n0" "$(wc -l < "$EVFILE" | tr -d ' ')"
run_hook "$(jq -cn --arg n "$NONCE" --arg t "$_TMP_DIR/cli.jsonl" '{session_id:"x-sub", agent_id:"a-1", agent_type:"default", transcript_path:$t, hook_event_name:"UserPromptSubmit", prompt:("やって [oe:" + $n + "]")}')" >/dev/null
ck "サブエージェントの会話では記録しない" "$n0" "$(wc -l < "$EVFILE" | tr -d ' ')"
run_hook "$(jq -cn --arg n "$NONCE" --arg t "$_TMP_DIR/cli.jsonl" '{session_id:"x-cli", transcript_path:$t, hook_event_name:"UserPromptSubmit", prompt:("やって [oe:" + $n + "]")}')" >/dev/null
ck "主の会話（source が cli）では記録する" "prompt_received" "$(last_ev | jq -r .type)"
new_env
run_hook "$(jq -cn --arg n "$NONCE" --arg t "$_TMP_DIR/claude.jsonl" '{session_id:"c-1", transcript_path:$t, hook_event_name:"UserPromptSubmit", prompt:("やって [oe:" + $n + "]")}')" >/dev/null
ck "Claude の記録（session_meta が無い）では今までどおり記録する" "prompt_received" "$(last_ev | jq -r .type)"
new_env; n0="$(wc -l < "$EVFILE" | tr -d ' ')"
run_hook "$(jq -cn --arg n "$NONCE" '{session_id:"x-mem", turn_id:"t-9", hook_event_name:"UserPromptSubmit", prompt:("整理 [oe:" + $n + "]")}')" >/dev/null
ck "Codex の形の入力で記録が無い内部の会話では記録しない" "$n0" "$(wc -l < "$EVFILE" | tr -d ' ')"
printf '%s\n' '{"type":"session_meta","payload":{"id":"x-vs","source":"vscode"}}' > "$_TMP_DIR/vscode.jsonl"
run_hook "$(jq -cn --arg n "$NONCE" --arg t "$_TMP_DIR/vscode.jsonl" '{session_id:"x-vs", turn_id:"t-1", transcript_path:$t, hook_event_name:"UserPromptSubmit", prompt:("やって [oe:" + $n + "]")}')" >/dev/null
{ jq -cn --arg pad "$(head -c 30000 /dev/zero | tr '\0' 'a')" '{type:"session_meta",payload:{id:"x-big",source:"exec",base_instructions:{text:$pad}}}'; for i in $(seq 1 3000); do printf '{"type":"event_msg","payload":{"type":"agent_message","message":"%s"}}\n' "line-$i-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"; done; } > "$_TMP_DIR/big-exec.jsonl"
n1="$(wc -l < "$EVFILE" | tr -d ' ')"
run_hook "$(jq -cn --arg n "$NONCE" --arg t "$_TMP_DIR/big-exec.jsonl" '{session_id:"x-big", turn_id:"t-1", transcript_path:$t, hook_event_name:"UserPromptSubmit", prompt:("引用 [oe:" + $n + "]")}')" >/dev/null
ck "大きな exec の記録でも記録しない（head の SIGPIPE で値を落とさない）" "$n1" "$(wc -l < "$EVFILE" | tr -d ' ')"
ck "source が vscode の対話の会話では記録する" "prompt_received" "$(last_ev | jq -r .type)"

# selfcheck は引数に関わらず画面の目印の検査で tmux の全ペインを読む（bin/oe-selfcheck の check_marker_window）。
# 本物の tmux の画面で合否が変わらないよう、[8] から [13] の selfcheck は、ペインを1枚も返さず呼ばれた引数を
# 記録するだけの偽の tmux を PATH の先頭に置いて回す（#717）。
NOTMUX_BIN="$_TMP_DIR/notmux"; mkdir -p "$NOTMUX_BIN"
NOTMUX_LOG="$_TMP_DIR/notmux.log"; : > "$NOTMUX_LOG"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 0\n' "$NOTMUX_LOG" > "$NOTMUX_BIN/tmux"
chmod +x "$NOTMUX_BIN/tmux"

echo "[8] oe-selfcheck: 陽性対照が無いときに ok を名乗らない（0 件を不在の証拠にしない）"
[[ -x "$SELFCHECK" ]] || { echo "  SKIP: oe-selfcheck 不在"; }
if [[ -x "$SELFCHECK" ]]; then
  EMPTY="$_TMP_DIR/empty"; mkdir -p "$EMPTY/projects" "$EMPTY/beat" "$EMPTY/state"
  echo '{}' > "$EMPTY/settings.json"
  out="$(PATH="$NOTMUX_BIN:$PATH" OE_EVENT_DIR="$EMPTY/state" OE_HEARTBEAT_DIR="$EMPTY/beat" \
         OE_TRANSCRIPT_DIR="$EMPTY/projects" OE_CLAUDE_SETTINGS="$EMPTY/settings.json" \
         "$SELFCHECK" --json 2>/dev/null)"
  ck "画面の目印の検査は偽の tmux を読む（本物のペインを読まない）" "yes" \
     "$(grep -q '^list-panes' "$NOTMUX_LOG" && echo yes || echo no)"
  ck "transcript 0 件 → indeterminate（ok ではない）" "indeterminate" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="transcript-format") | .verdict')"
  ck "sidecar 0 件 → indeterminate"                   "indeterminate" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="pane-session-bridge") | .verdict')"
  ck "保持期間 0 件 → indeterminate"                   "indeterminate" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="retention-horizon") | .verdict')"
  ck "hook 未配線 → broken（配線の不在は判定できる）"   "broken" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="hook-contract") | .verdict')"
  ck "ok を名乗った検査は 0 件" "0" \
     "$(printf '%s' "$out" | jq -r '[ .[] | select(.verdict=="ok") ] | length')"

  echo "[9] oe-selfcheck: 送信が在るのに受領印が 0 件なら broken（陽性対照が在るときは断定する）"
  # 配備先は $HOME/.claude/hooks/ である。ここを間違えると「配線はあるが実行可能でない」で
  # broken になり、**別の理由で期待どおりの verdict が出てしまう**（最初のバージョンのテストがこれで
  # 前段だけ通っていた）。理由まで検証して取り違えを防ぐ。
  WIRED="$_TMP_DIR/wired"; mkdir -p "$WIRED/state" "$WIRED/.claude/hooks"
  cp "$HOOK" "$WIRED/.claude/hooks/oe-prompt-receipt.sh"
  chmod +x "$WIRED/.claude/hooks/oe-prompt-receipt.sh"
  jq -cn '{hooks:{UserPromptSubmit:[{hooks:[{type:"command",command:"$HOME/.claude/hooks/oe-prompt-receipt.sh"}]}]}}' \
    > "$WIRED/settings.json"
  # 時刻は過去の固定 epoch を使う。未来の ts だと猶予判定で母集団から外れ indeterminate になる
  # （最初のバージョンのテストがこれで落ちた。実装ではなく fixture の誤り）。
  # 2026-07-02T00:00:00+00:00 = 1782950400 / now は +1h の 1782954000。
  jq -cn --arg n "$NONCE" \
    '{ts:"2026-07-02T00:00:00+00:00",type:"message_sent",
      from:{pane:"%59",role:"parent",label:"b"},to:{pane:"%66",role:"child",label:"k"},
      preview:"hi",delivery_signal:"unknown",delivery_receipt:{nonce:$n}}' > "$WIRED/state/oe-events.jsonl"
  SC_NOW=1782954000
  out="$(PATH="$NOTMUX_BIN:$PATH" HOME="$WIRED" OE_EVENT_DIR="$WIRED/state" OE_HEARTBEAT_DIR="$_TMP_DIR/none" \
         OE_TRANSCRIPT_DIR="$_TMP_DIR/none" OE_CLAUDE_SETTINGS="$WIRED/settings.json" \
         OE_SELFCHECK_NOW_EPOCH="$SC_NOW" "$SELFCHECK" --json 2>/dev/null)"
  ck "送信あり受領印 0 → broken" "broken" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="hook-contract") | .verdict')"
  ck "broken の理由が「直近に受領印が無い」であること（配線不備で通っていないこと）" "1" \
     "$(printf '%s' "$out" | jq -r '[ .[] | select(.check=="hook-contract") | select(.detail | test("宛先ペインからの受領印が無い")) ] | length')"
  # 受領印を足すと ok へ変わる（同じ経路で陽性を示せる＝検査自体が生きている証明）
  jq -cn --arg n "$NONCE" \
    '{ts:"2026-07-02T00:00:01+00:00",type:"prompt_received",
      from:{pane:"%66",role:"",label:""},to:{pane:"%59",role:"",label:""},nonce:$n}' \
    >> "$WIRED/state/oe-events.jsonl"
  out="$(PATH="$NOTMUX_BIN:$PATH" HOME="$WIRED" OE_EVENT_DIR="$WIRED/state" OE_HEARTBEAT_DIR="$_TMP_DIR/none" \
         OE_TRANSCRIPT_DIR="$_TMP_DIR/none" OE_CLAUDE_SETTINGS="$WIRED/settings.json" \
         OE_SELFCHECK_NOW_EPOCH="$SC_NOW" "$SELFCHECK" --json 2>/dev/null)"
  ck "受領印を足すと ok（検査が生きている陽性対照）" "ok" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="hook-contract") | .verdict')"
fi


echo "[10] hook 契約が変わった疑い（.prompt からタグを取り出せない）は環境エラーにする"
new_env
before="$(nlines)"
# 生の payload にはタグが在るが .prompt には無い（キー改名を模擬）
out="$(run_hook "$(jq -cn --arg n "$NONCE" '{prompt:"", user_text:("x [oe:" + $n + "]")}')")"
ck "受領印は書かない"       "$before"              "$(nlines)"
ck "stdout 空"             ""                     "$out"
ck "契約変更として診断へ残す" "prompt-field-missing" "$(jq -rs '.[-1].reason' "$DIAG" 2>/dev/null)"
# 一方、.prompt にタグが在るが ULID でない場合は「データの問題」なので無音のまま
new_env
out="$(run_hook '{"prompt":"y [oe:not-a-ulid]"}')"
ck "壊れたタグは無音（契約変更と区別する）" "0" \
   "$([[ -f "$DIAG" ]] && wc -l < "$DIAG" | tr -d '[:space:]' || echo 0)"

echo "[11] oe-selfcheck: 一度成功しても、直近が無印なら broken になる（緑のまま腐らない）"
if [[ -x "$SELFCHECK" ]]; then
  DEC="$_TMP_DIR/decay"; mkdir -p "$DEC/state" "$DEC/.claude/hooks"
  cp "$HOOK" "$DEC/.claude/hooks/oe-prompt-receipt.sh"; chmod +x "$DEC/.claude/hooks/oe-prompt-receipt.sh"
  jq -cn '{hooks:{UserPromptSubmit:[{hooks:[{type:"command",command:"$HOME/.claude/hooks/oe-prompt-receipt.sh"}]}]}}' \
    > "$DEC/settings.json"
  OLD=01KZ1VQA1979K4S2MMH5YY24ZN; NEW1=01KZ1VQA1979K4S2MMH5YY24ZP
  {
    # 過去: 送信 + 受領印あり（最初のバージョンはこれだけで永久に ok になっていた）
    jq -cn --arg n "$OLD" '{ts:"2026-07-01T00:00:00+00:00",type:"message_sent",from:{pane:"%59",role:"",label:""},to:{pane:"%66",role:"",label:""},preview:"old",delivery_signal:"unknown",delivery_receipt:{nonce:$n}}'
    jq -cn --arg n "$OLD" '{ts:"2026-07-01T00:00:05+00:00",type:"prompt_received",from:{pane:"%66",role:"",label:""},to:{pane:"",role:"",label:""},nonce:$n}'
    # 直近: 送信のみ（hook が死んだ状態）
    jq -cn --arg n "$NEW1" '{ts:"2026-07-02T10:00:00+00:00",type:"message_sent",from:{pane:"%59",role:"",label:""},to:{pane:"%66",role:"",label:""},preview:"new",delivery_signal:"unknown",delivery_receipt:{nonce:$n}}'
  } > "$DEC/state/oe-events.jsonl"
  # now = 直近送信の十分あと（猶予 60 秒を超える）
  # 2026-07-02T10:00:00+00:00 = 1782986400。猶予（60秒）を超える now と、超えない now を用意する。
  NOWE=1782990000    # +1h
  out="$(PATH="$NOTMUX_BIN:$PATH" HOME="$DEC" OE_EVENT_DIR="$DEC/state" OE_HEARTBEAT_DIR="$_TMP_DIR/none" \
         OE_TRANSCRIPT_DIR="$_TMP_DIR/none" OE_CLAUDE_SETTINGS="$DEC/settings.json" \
         OE_SELFCHECK_RECENT_SENDS=1 OE_SELFCHECK_NOW_EPOCH="$NOWE" \
         "$SELFCHECK" --json 2>/dev/null)"
  ck "直近が無印なら broken（過去の成功で緑にしない）" "broken" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="hook-contract") | .verdict')"

  echo "[12] oe-selfcheck: 送った直後（猶予内）は broken と読まない"
  NOWE2=1782986405   # +5s（猶予内）
  out="$(PATH="$NOTMUX_BIN:$PATH" HOME="$DEC" OE_EVENT_DIR="$DEC/state" OE_HEARTBEAT_DIR="$_TMP_DIR/none" \
         OE_TRANSCRIPT_DIR="$_TMP_DIR/none" OE_CLAUDE_SETTINGS="$DEC/settings.json" \
         OE_SELFCHECK_RECENT_SENDS=1 OE_SELFCHECK_NOW_EPOCH="$NOWE2" \
         "$SELFCHECK" --json 2>/dev/null)"
  ck "猶予内は indeterminate" "indeterminate" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="hook-contract") | .verdict')"

  echo "[13] oe-selfcheck: 受領印が別ペインからでは ok にしない"
  jq -cn --arg n "$NEW1" '{ts:"2026-07-02T10:00:01+00:00",type:"prompt_received",from:{pane:"%98",role:"",label:""},to:{pane:"",role:"",label:""},nonce:$n}' \
    >> "$DEC/state/oe-events.jsonl"
  out="$(PATH="$NOTMUX_BIN:$PATH" HOME="$DEC" OE_EVENT_DIR="$DEC/state" OE_HEARTBEAT_DIR="$_TMP_DIR/none" \
         OE_TRANSCRIPT_DIR="$_TMP_DIR/none" OE_CLAUDE_SETTINGS="$DEC/settings.json" \
         OE_SELFCHECK_RECENT_SENDS=1 OE_SELFCHECK_NOW_EPOCH="$NOWE" \
         "$SELFCHECK" --json 2>/dev/null)"
  ck "別ペインの印では broken のまま" "broken" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="hook-contract") | .verdict')"
  # 陽性対照は **hook を実際に通して**作る（fixture を直接 append すると hook 契約の
  # 陽性対照にならない＝「別の理由で通る」テストになる・実装SO codex 指摘）。
  printf '%s' "$(jq -cn --arg n "$NEW1" '{prompt:("ok [oe:" + $n + "]")}')" \
    | OE_EVENT_DIR="$DEC/state" TMUX_PANE=%66 TMUX="oe,9999,0" bash "$HOOK" >/dev/null 2>&1
  ck "hook を通すと受領印が 1 行増える" "1" \
     "$(jq -rs '[ .[] | select(.type=="prompt_received") | select(.nonce==$n) | select(.from.pane=="%66") ] | length' \
        --arg n "$NEW1" < <(jq -R 'fromjson? // empty' "$DEC/state/oe-events.jsonl") 2>/dev/null)"
  out="$(PATH="$NOTMUX_BIN:$PATH" HOME="$DEC" OE_EVENT_DIR="$DEC/state" OE_HEARTBEAT_DIR="$_TMP_DIR/none" \
         OE_TRANSCRIPT_DIR="$_TMP_DIR/none" OE_CLAUDE_SETTINGS="$DEC/settings.json" \
         OE_SELFCHECK_RECENT_SENDS=1 OE_SELFCHECK_NOW_EPOCH="$NOWE" \
         "$SELFCHECK" --json 2>/dev/null)"
  ck "宛先ペイン自身の印なら ok" "ok" \
     "$(printf '%s' "$out" | jq -r '.[] | select(.check=="hook-contract") | .verdict')"
fi


echo "[14] 診断行は JSON として壊れない（detail にバックスラッシュ・改行・引用符が入っても）"
new_env
# detail に危険な文字が入る経路を作る: OE_EVENT_DIR を書けない場所にして append-failed を起こす
EVIL_DIR="$_TMP_DIR/ev-\"evil\\path"$'\n'"line2"
mkdir -p "$EVIL_DIR"
printf '%s' "$(jq -cn --arg n "$NONCE" '{prompt:("x [oe:" + $n + "]")}')" \
  | OE_EVENT_DIR="$EVIL_DIR" env -u TMUX_PANE bash "$HOOK" >/dev/null 2>&1
DIAG2="$EVIL_DIR/oe-receipt-diag.jsonl"
if [[ -s "$DIAG2" ]]; then
  ck "診断行が JSON として読める" "1" "$(jq -rs 'length' "$DIAG2" 2>/dev/null || echo 0)"
  ck "kind は env-error"          "env-error" "$(jq -rs '.[0].kind' "$DIAG2" 2>/dev/null)"
else
  echo "  FAIL: 診断行が書かれていない"; FAIL=$((FAIL+1))
fi


# --- #299 3レーン目の指摘に対する回帰 -----------------------------------------

# stub tmux を作る。capture の内容を呼び出し回数で切り替えられるようにして、
# 「稼働中（内容が変わる）」も模擬できるようにする。
# #527: screen-marker はペインの前面のプロセスが claude かも見るので、ペインの端末（pane_tty）を返し、
# その端末の前面のプロセスを claude と答える stub の ps も置く（mk_ps_stub）。
mk_tmux_stub() { # mk_tmux_stub <dir> <cap1-file> [cap2-file]
  local d="$1" c1="$2" c2="${3:-$2}"
  mkdir -p "$d"
  cat > "$d/tmux" <<STUB
#!/usr/bin/env bash
case "\$1" in
  list-panes)
    case "\$*" in *pane_tty*) printf '%%1 /dev/ttys001\n' ;; *) printf '%%1\n' ;; esac
    exit 0 ;;
  capture-pane)
    n=\$(cat "$d/.n" 2>/dev/null || echo 0); echo \$((n+1)) > "$d/.n"
    if [ "\$n" -eq 0 ]; then cat "$c1"; else cat "$c2"; fi
    exit 0 ;;
esac
exit 0
STUB
  chmod +x "$d/tmux"; rm -f "$d/.n"
  mk_ps_stub "$d"
  printf '1001 claude\n' > "$d/fg_ttys001"
}
# mk_ps_stub <dir> — 端末ごとの前面のプロセスを <dir>/fg_<端末> の「<pid> <コマンド名>」で答える stub の ps。
#   ps -t <端末> -o pid=,tpgid=   → 前面のプロセスの行と、同じ tpgid に並ぶ子の行（claude の MCP のサーバなどを模す）
#   ps -o lstart= -p <pid>        → 開始時刻
#   ps -o comm= -p <pid>          → コマンド名
#   fg_<端末> が無い端末は、問い合わせを失敗させる（前面のプロセスを確かめられない）。
mk_ps_stub() {
  local d="$1"
  cat > "$d/ps" <<STUB
#!/usr/bin/env bash
if [ "\$1" = "-t" ]; then
  [ -r "$d/fg_\$2" ] || exit 1
  read -r pid _ < "$d/fg_\$2"
  printf '%6s %6s\n' "\$pid" "\$pid" "\$((pid + 1))" "\$pid"
  exit 0
fi
pid="\${!#}"
for f in "$d"/fg_*; do
  [ -r "\$f" ] || continue
  read -r p c < "\$f"
  [ "\$p" = "\$pid" ] || continue
  case "\$*" in
    *lstart=*) printf 'Fri Nov  6 02:44:37 2026\n' ;;
    *comm=*)   printf '%s\n' "\$c" ;;
  esac
  exit 0
done
exit 1
STUB
  chmod +x "$d/ps"
}
# mk_tmux_panes <dir> — ペインを複数持つ stub の tmux。<dir>/panes に「<ペイン> <端末>」を1行ずつ置き、
#   <dir>/cap1_<番号> を1回目の capture、<dir>/cap2_<番号>（無ければ cap1）を2回目以降の capture として返す。
mk_tmux_panes() {
  local d="$1"
  mkdir -p "$d"
  cat > "$d/tmux" <<STUB
#!/usr/bin/env bash
case "\$1" in
  list-panes)
    case "\$*" in *pane_tty*) cat "$d/panes" ;; *) awk '{print \$1}' "$d/panes" ;; esac
    exit 0 ;;
  capture-pane)
    t=""; while [ \$# -gt 0 ]; do [ "\$1" = "-t" ] && t="\$2"; shift; done
    k="\${t#%}"
    n=\$(cat "$d/.n_\$k" 2>/dev/null || echo 0); echo \$((n+1)) > "$d/.n_\$k"
    if [ "\$n" -gt 0 ] && [ -r "$d/cap2_\$k" ]; then cat "$d/cap2_\$k"; else cat "$d/cap1_\$k"; fi
    exit 0 ;;
esac
exit 0
STUB
  chmod +x "$d/tmux"; rm -f "$d"/.n_* "$d"/fg_* "$d"/cap1_* "$d"/cap2_* "$d/panes"
  mk_ps_stub "$d"
}
sc_run() { # sc_run <stubdir> — 空の state で selfcheck を回し screen-marker の verdict を返す
  local d="$1"
  PATH="$d:$PATH" OE_EVENT_DIR="$d/none" OE_HEARTBEAT_DIR="$d/none" \
    OE_TRANSCRIPT_DIR="$d/none" OE_CLAUDE_SETTINGS="$d/none.json" \
    OE_SELFCHECK_ACTIVITY_INTERVAL=0.05 \
    "$SELFCHECK" --json 2>/dev/null | jq -r '.[] | select(.check=="screen-marker") | .verdict'
}

echo "[15] #299: screen-marker は目印の位置を仮定しない（fixture が示す「入力欄より下」でも ok になる）"
if [[ -x "$SELFCHECK" ]]; then
  SD="$_TMP_DIR/sc"; mkdir -p "$SD"
  # (a) 目印が最下部（走査窓の中）= リポジトリの scr_proc と同じ配置 → ok
  printf '── ws ──\n❯ \n──────\n  esc to interrupt\n' > "$_TMP_DIR/cap_bottom"
  mk_tmux_stub "$SD" "$_TMP_DIR/cap_bottom"
  ck "目印が下3行に在れば ok（最初のバージョンはここへ到達できなかった）" "ok" "$(sc_run "$SD")"

  # (b) 目印が入力欄より上（走査窓の外）→ broken
  printf '  esc to interrupt\n(a)\n(b)\n(c)\n── ws ──\n❯ \n──────\n' > "$_TMP_DIR/cap_top"
  mk_tmux_stub "$SD" "$_TMP_DIR/cap_top"
  ck "目印が窓の外なら broken" "broken" "$(sc_run "$SD")"

  # (c) 目印が無く、画面も動かない（idle）→ indeterminate（不在の証拠にしない）
  printf '── ws ──\n❯ \n──────\n  ? for shortcuts\n' > "$_TMP_DIR/cap_idle"
  mk_tmux_stub "$SD" "$_TMP_DIR/cap_idle"
  ck "目印が無く idle なら indeterminate" "indeterminate" "$(sc_run "$SD")"

  # (d) 目印は無いが画面が動いている（稼働中）→ broken（このバージョンに目印が無い）
  printf '── ws ──\n❯ \n──────\n  spinner A\n' > "$_TMP_DIR/cap_act1"
  printf '── ws ──\n❯ \n──────\n  spinner B\n' > "$_TMP_DIR/cap_act2"
  mk_tmux_stub "$SD" "$_TMP_DIR/cap_act1" "$_TMP_DIR/cap_act2"
  ck "稼働中なのに目印が無ければ broken" "broken" "$(sc_run "$SD")"
fi

# sc_marker_detail <stubdir> — sc_run と同じ回し方で screen-marker の detail を返す
sc_marker_detail() {
  local d="$1"
  PATH="$d:$PATH" OE_EVENT_DIR="$d/none" OE_HEARTBEAT_DIR="$d/none" \
    OE_TRANSCRIPT_DIR="$d/none" OE_CLAUDE_SETTINGS="$d/none.json" \
    OE_SELFCHECK_ACTIVITY_INTERVAL=0.05 \
    "$SELFCHECK" --json 2>/dev/null | jq -r '.[] | select(.check=="screen-marker") | .detail'
}

echo "[15b] #527: screen-marker は前面のプロセスが claude のペインだけを見る（シェルのペインの文字列で ok にも broken にもしない）"
if [[ -x "$SELFCHECK" ]]; then
  PD="$_TMP_DIR/panes"
  # (a) issue の再現: シェル（プロンプトの記号が ❯）で目印の文字列を grep した出力が下3行に残っている
  mk_tmux_panes "$PD"
  printf '%%3 /dev/ttys003\n' > "$PD/panes"
  printf '❯ grep -rn "esc to interrupt" lib\nlib/delegate-send.sh:84:  local marker=\"esc to interrupt\"\n❯ \n' > "$PD/cap1_3"
  printf '2003 -zsh\n' > "$PD/fg_ttys003"
  ck "シェルのペインの目印の文字列で ok にしない（対象が無いので indeterminate）" "indeterminate" "$(sc_run "$PD")"

  # (b) シェルで tail -f が流れ続けている（❯ の行が画面に残る）→ 稼働中の claude と数えず、broken にしない
  mk_tmux_panes "$PD"
  printf '%%4 /dev/ttys004\n' > "$PD/panes"
  printf '❯ tail -f app.log\nline 1\nline 2\n' > "$PD/cap1_4"
  printf '❯ tail -f app.log\nline 2\nline 3\n' > "$PD/cap2_4"
  printf '2004 tail\n' > "$PD/fg_ttys004"
  ck "流れ続けるシェルのペインで broken にしない" "indeterminate" "$(sc_run "$PD")"

  # (c) claude のペインは idle で目印が無い。隣のシェルのペインに目印の文字列がある → claude の画面の目印は観測できていない
  mk_tmux_panes "$PD"
  printf '%%1 /dev/ttys001\n%%3 /dev/ttys003\n' > "$PD/panes"
  printf '── ws ──\n❯ \n──────\n  ? for shortcuts\n' > "$PD/cap1_1"
  printf '❯ grep -rn "esc to interrupt" lib\nlib/delegate-send.sh:84:  local marker=\"esc to interrupt\"\n❯ \n' > "$PD/cap1_3"
  printf '1001 claude\n' > "$PD/fg_ttys001"
  printf '2003 zsh\n' > "$PD/fg_ttys003"
  ck "シェルの文字列で、claude の画面の目印の不在を隠さない" "indeterminate" "$(sc_run "$PD")"

  # (d) 陽性対照: claude のペインの下3行に目印がある → ok。数える対象は claude のペインの1枚だけ
  mk_tmux_panes "$PD"
  printf '%%1 /dev/ttys001\n%%3 /dev/ttys003\n' > "$PD/panes"
  printf '── ws ──\n❯ \n──────\n  esc to interrupt\n' > "$PD/cap1_1"
  printf '❯ ls\nREADME.md\n❯ \n' > "$PD/cap1_3"
  printf '1001 /usr/local/bin/claude\n' > "$PD/fg_ttys001"
  printf '2003 zsh\n' > "$PD/fg_ttys003"
  ck "claude のペインの目印なら ok" "ok" "$(sc_run "$PD")"
  case "$(sc_marker_detail "$PD")" in *"対象 1 枚"*) r=1 ;; *) r=0 ;; esac
  ck "対象は claude のペインの1枚だけ" "1" "$r"

  # (e) 前面のプロセスを確かめられないペイン（ps が答えない）は対象にしない。その枚数を detail に出す
  mk_tmux_panes "$PD"
  printf '%%5 /dev/ttys005\n' > "$PD/panes"
  printf '── ws ──\n❯ \n──────\n  esc to interrupt\n' > "$PD/cap1_5"
  ck "前面のプロセスを確かめられないペインの目印で ok にしない" "indeterminate" "$(sc_run "$PD")"
  case "$(sc_marker_detail "$PD")" in *"確かめられないペイン 1 枚"*) r=1 ;; *) r=0 ;; esac
  ck "確かめられなかった枚数を言う" "1" "$r"

  # (f) Codex のペイン（入力欄の記号に ❯ を使うことがある）は、この検査の対象に入れない（claude の画面の目印の検査）
  mk_tmux_panes "$PD"
  printf '%%6 /dev/ttys006\n' > "$PD/panes"
  printf '── ws ──\n❯ \n──────\n  esc to interrupt\n' > "$PD/cap1_6"
  printf '2006 codex\n' > "$PD/fg_ttys006"
  ck "Codex のペインの目印で ok にしない" "indeterminate" "$(sc_run "$PD")"
fi

echo "[16] #299: 測定器は delivery_signal の実在値を全部出す（unknown を落とさない）"
MEASURE="$PROJECT_DIR/scripts/measure-delivery-arrival.py"
if [[ -r "$MEASURE" ]] && command -v python3 >/dev/null 2>&1; then
  MD="$_TMP_DIR/measure"; mkdir -p "$MD/ev" "$MD/beat" "$MD/proj/p"
  jq -cn '{ts:"2026-07-10T00:00:00+00:00",type:"message_sent",from:{pane:"%1",role:"",label:""},to:{pane:"%2",role:"",label:""},preview:"UUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUU",delivery_signal:"unknown"}' > "$MD/ev/oe-events.jsonl"
  jq -cn '{ts:"2026-07-10T00:02:00+00:00",type:"message_sent",from:{pane:"%1",role:"",label:""},to:{pane:"%2",role:"",label:""},preview:"短いkick",delivery_signal:"unknown"}' >> "$MD/ev/oe-events.jsonl"
  jq -cn '{ts:1,context_pct:0,pane:"%2"}' > "$MD/beat/s1.json"
  : > "$MD/proj/p/s1.jsonl"
  OUT_M="$(OE_MEASURE_EVENTS="$MD/ev/oe-events.jsonl" OE_MEASURE_TRANSCRIPTS="$MD/proj" \
           OE_MEASURE_HEARTBEAT="$MD/beat" OE_MEASURE_CUT=2026-07-01 python3 "$MEASURE" 2>&1)"
  ck "unknown の行が出る"               "1" "$(printf '%s\n' "$OUT_M" | grep -c 'unknown ')"
  ck "短文で落ちた件数を可視化する"      "1" "$(printf '%s\n' "$OUT_M" | grep -c '本文が短く突合鍵を作れない=1')"
fi

# === #336: 診断行に突き合わせ鍵（nonce / pane）を載せる ===
# これが無いと送り手は「どの送信が印を書けなかったか」を時刻の近さでしか推し量れない。
# 同時刻に複数の送信があると多対多になり、「届いたが印を書けなかった」の一次証拠にならない
# （#336 の設計SO で反証された）。nonce を載せて初めて送信 1 件ごとに判定できる。
echo "[#336-1] no-tmux-pane の診断は nonce を持つ（pane は取れないので空）"
new_env
printf '%s' "$(jq -cn --arg n "$NONCE" '{prompt:("x [oe:" + $n + "]")}')" \
  | OE_EVENT_DIR="$EVDIR" env -u TMUX_PANE bash "$HOOK" 2>/dev/null
ck "診断の nonce"  "$NONCE" "$(jq -rs '[ .[] | select(.reason=="no-tmux-pane") ][0].nonce' "$DIAG" 2>/dev/null)"
ck "診断の pane は空" ""     "$(jq -rs '[ .[] | select(.reason=="no-tmux-pane") ][0].pane' "$DIAG" 2>/dev/null)"
ck "既存の reason は変えない" "no-tmux-pane" "$(jq -rs '.[0].reason' "$DIAG" 2>/dev/null)"

echo "[#336-2] nonce を取り出せない経路では空のまま（嘘の確証を作らない）"
new_env
printf '%s' '{"prompt":"タグの形が違う [oe:NOT-A-ULID]"}' \
  | OE_EVENT_DIR="$EVDIR" env -u TMUX_PANE bash "$HOOK" 2>/dev/null
# ULID の形でないタグは「データの問題」として無音で抜ける（診断も出ない）のが従来の契約。
ck "形の違うタグでは診断も出さない" "0" "$([[ -f "$DIAG" ]] && wc -l < "$DIAG" | tr -d '[:space:]' || echo 0)"

echo "[#336-3] 診断行は 1 行の壊れていない JSON のままである（後段の集計対象）"
new_env
printf '%s' "$(jq -cn --arg n "$NONCE" '{prompt:("x [oe:" + $n + "]")}')" \
  | OE_EVENT_DIR="$EVDIR" env -u TMUX_PANE bash "$HOOK" 2>/dev/null
ck "全行が JSON として読める" "1" "$(jq -rs 'length' "$DIAG" 2>/dev/null)"

echo "[#336-4] 診断の detail に制御文字が混じっても JSONL を壊さない（実際に踏ませる）"
# detail には環境由来の任意の文字列（パス等）が入る。素の printf で書く経路で生の制御バイトを
# JSON 文字列へ入れると 1 行が壊れ、以後この診断ファイルを読めなくなる。
#
# **踏ませる経路の選び方**: event-dir-unwritable は診断そのものも書けない（note_env_error が
# 同じ event_dir へ mkdir するため）ので、そこを狙っても診断は残らない。代わりに
# **append-failed** を踏ませる。ディレクトリは書けるがイベントログへの追記だけが失敗する状態を
# 作れば、detail にそのパス（＝制御文字入り）が載った診断が実際に書かれる。
# 最初のバージョンはここを踏ませておらず、書き込める EVDIR を渡したまま「受領印が読める」ことだけを
# 見ていた＝通るが何も確かめていないテストだった（Copilot 指摘）。
EVIL_DIR="$_TMP_DIR/$(printf 'evil\033x\010y')"
if ! mkdir -p "$EVIL_DIR" 2>/dev/null; then
  EVIL_DIR="$_TMP_DIR/evil-plain"; mkdir -p "$EVIL_DIR"
  echo "  NOTE: 制御文字を含むディレクトリ名を作れないため通常名で代替（escape 単体は [#336-5]）"
fi
# oe-events.jsonl をディレクトリにして追記を失敗させる（append-failed を踏ませる）
mkdir -p "$EVIL_DIR/oe-events.jsonl"
EVIL_DIAG="$EVIL_DIR/oe-receipt-diag.jsonl"
printf '%s' "$(jq -cn --arg n "$NONCE" '{prompt:("x [oe:" + $n + "]")}')" \
  | OE_EVENT_DIR="$EVIL_DIR" TMUX_PANE="%66" TMUX="oe,9999,0" bash "$HOOK" >/dev/null 2>&1 || true
ck "append-failed の診断が実際に書かれる" "1" \
  "$(jq -rs '[ .[] | select(.reason=="append-failed") ] | length' "$EVIL_DIAG" 2>/dev/null || echo 0)"
ck "その診断に nonce が載る" "$NONCE" \
  "$(jq -rs '[ .[] | select(.reason=="append-failed") ][0].nonce' "$EVIL_DIAG" 2>/dev/null)"
ck "診断は全行が壊れていない JSON" "0" \
  "$(jq -e -s 'length > 0' "$EVIL_DIAG" >/dev/null 2>&1; echo $?)"
# grep -c は 0 件でも exit 1 を返すので `|| echo 0` を足すと 0 が二重に出る。
# パイプの終端を head にして終了状態を 0 にし、値だけを取る。
ck "detail に生の ESC が残らない" "0" \
  "$(LC_ALL=C grep -c "$(printf '\033')" "$EVIL_DIAG" 2>/dev/null | head -1)"

echo "[#336-5] _json_escape 単体: 制御文字を落として有効な JSON にする"
# 関数だけを取り出して直接叩く（hook 本体の分岐に依存しない検証）。
ESCTEST="$_TMP_DIR/esctest.sh"
{
  sed -n '/^_json_escape() {/,/^}/p' "$HOOK"
  # 生成するスクリプトの本文なので、ここでは展開させない（意図的な単一引用）。
  # shellcheck disable=SC2016
  printf '%s\n' 'printf "{\"d\":\"%s\"}\n" "$(_json_escape "$1")"'
} > "$ESCTEST"
raw="$(printf 'a\033[31mb\010c"d\\e\tf')"
out="$(bash "$ESCTEST" "$raw")"
ck "有効な JSON になる" "0" "$(printf '%s' "$out" | jq -e . >/dev/null 2>&1; echo $?)"
ck "引用符は escape される" "1" "$(printf '%s' "$out" | grep -c '\\"')"
ck "生の ESC は残らない"   "0" "$(printf '%s' "$out" | LC_ALL=C grep -c "$(printf '\033')" || true)"

echo "=== RESULT: pass=${PASS} fail=${FAIL} ==="
oe_test_reached_end
[[ "$FAIL" -eq 0 ]]
