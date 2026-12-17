#!/usr/bin/env bash
set -euo pipefail

# test_gate_hooks.sh — 知らせる側の2本（commit-gate.sh・hypothesis-gate.sh）の出力の形（#802）。
#
# 2本とも、以前は {"user_message":…} を出していて Claude Code に届いていなかった。
# ここでは、Claude Code が読む項目で出していること（hypothesis-gate は
# hookSpecificOutput.additionalContext、commit-gate は decision:"block" と reason）と、
# 知らせる条件・1回だけ知らせる仕組みを見る。payload を stdin で流すだけで、ホストの配線は要らない。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
HOOKS_DIR="$REPO_ROOT/canonical/hooks/scripts"
CG="$HOOKS_DIR/commit-gate.sh"
HG="$HOOKS_DIR/hypothesis-gate.sh"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
command -v git >/dev/null 2>&1 || { echo "SKIP: git required"; exit 0; }

# フックを起動する実行系。既定はこのテストを動かしている bash（$BASH）。
HB="${HOOK_BASH:-$BASH}"

_TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$_TMP_DIR"; }
trap cleanup EXIT

PASS=0
FAIL=0
ck() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  PASS: $label"; PASS=$((PASS + 1))
  else
    echo "  FAIL: $label (want=[$expected] got=[$actual])"; FAIL=$((FAIL + 1))
  fi
}

# フックを1回叩き、標準出力を $OUT に、終了コードを $RC に入れる。
# run <script> <payload> [TMPDIR]
OUT=""
RC=0
run() {
  local script="$1" payload="$2" tmpdir="${3:-$_TMP_DIR/state}"
  RC=0
  OUT="$(printf '%s' "$payload" | env TMPDIR="$tmpdir" "$HB" "$script" 2>/dev/null)" || RC=$?
}

mkdir -p "$_TMP_DIR/state"
MY_UID="$(id -u)"
# ファイルの権限を8進の数で返す（GNU の stat を先に、BSD の stat をあとに試す）
perm_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1" 2>/dev/null; }

# ---------------------------------------------------------------------------
echo "[1] hypothesis-gate: 仮説のファイルが3つ目になったときだけ additionalContext で知らせる"
WS="$_TMP_DIR/ws-hyp"
mkdir -p "$WS/tmp"
hpayload() { jq -cn --arg cwd "$WS" --arg p "$1" '{cwd:$cwd,hook_event_name:"PostToolUse",tool_name:"Write",tool_input:{file_path:$p}}'; }

run "$HG" "$(hpayload "$WS/src/main.sh")"
ck "仮説でないファイルでは何も出さない" "0:" "$RC:$OUT"

touch "$WS/tmp/hypothesis-001.md" "$WS/tmp/hypothesis-002.md"
run "$HG" "$(hpayload "$WS/tmp/hypothesis-002.md")"
ck "2つでは何も出さない" "0:" "$RC:$OUT"

touch "$WS/tmp/hypothesis-003.md"
run "$HG" "$(hpayload "$WS/tmp/hypothesis-003.md")"
ck "3つ目で exit 0" "0" "$RC"
ck "出力は JSON の object 1つ" "object" "$(printf '%s' "$OUT" | jq -r 'type' 2>/dev/null || echo invalid)"
ck "最上位の項目は hookSpecificOutput だけ" "hookSpecificOutput" "$(printf '%s' "$OUT" | jq -r 'keys | join(",")')"
ck "hookEventName は PostToolUse" "PostToolUse" "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.hookEventName')"
ck "additionalContext に札と数がある" "yes" \
  "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext | if (startswith("[hypothesis-gate]") and contains("3 個以上")) then "yes" else "no" end')"
ck "止める項目は出さない（decision が無い）" "null" "$(printf '%s' "$OUT" | jq -r '.decision // .hookSpecificOutput.decision // "null"')"
ck "印が残る" "yes" "$([[ -f "$WS/tmp/.hypothesis-gate.notified" ]] && echo yes || echo no)"

touch "$WS/tmp/hypothesis-004.md"
run "$HG" "$(hpayload "$WS/tmp/hypothesis-004.md")"
ck "2回目からは何も出さない" "0:" "$RC:$OUT"

# 相対パスの書き方でも当たる
WS2="$_TMP_DIR/ws-hyp2"
mkdir -p "$WS2/tmp"
touch "$WS2/tmp/hypothesis-001.md" "$WS2/tmp/hypothesis-002.md" "$WS2/tmp/hypothesis-003.md"
run "$HG" "$(jq -cn --arg cwd "$WS2" '{cwd:$cwd,tool_input:{file_path:"tmp/hypothesis-003.md"}}')"
ck "相対パスの file_path でも知らせる" "PostToolUse" "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.hookEventName' 2>/dev/null || echo none)"

# ---------------------------------------------------------------------------
echo "[2] commit-gate: 未コミットの変更があれば、同じタスクの1回目の完了だけを止める"
REPO="$_TMP_DIR/repo"
git init -q "$REPO"
git -C "$REPO" -c user.email=t@example.invalid -c user.name=t commit -q --allow-empty -m init
git -C "$REPO" checkout -q -b feature/x
cpayload() { # cpayload <cwd> <session_id> <task_id>
  jq -cn --arg cwd "$1" --arg s "$2" --arg t "$3" \
    '{cwd:$cwd,session_id:$s,hook_event_name:"TaskCompleted",task_id:$t,task_subject:"subject"}'
}

run "$CG" "$(cpayload "$REPO" s1 1)"
ck "変更が無ければ何も出さない" "0:" "$RC:$OUT"

echo "a" > "$REPO/changed.txt"
run "$CG" "$(cpayload "$REPO" s1 1)"
ck "変更があれば exit 0" "0" "$RC"
ck "出力は JSON の object 1つ" "object" "$(printf '%s' "$OUT" | jq -r 'type' 2>/dev/null || echo invalid)"
ck "decision は block" "block" "$(printf '%s' "$OUT" | jq -r '.decision')"
ck "最上位の項目は decision と reason だけ" "decision,reason" "$(printf '%s' "$OUT" | jq -r 'keys | join(",")')"
ck "reason に札・ブランチ・ファイル名がある" "yes" \
  "$(printf '%s' "$OUT" | jq -r '.reason | if (startswith("[commit-gate]") and contains("feature/x") and contains("changed.txt")) then "yes" else "no" end')"
ck "reason に2回目は通ることが書いてある" "yes" \
  "$(printf '%s' "$OUT" | jq -r '.reason | if contains("second completion of the same task goes through") then "yes" else "no" end')"
ck "印は作業ツリーに置かない（status が変わらない）" "?? changed.txt" "$(git -C "$REPO" status --porcelain)"

run "$CG" "$(cpayload "$REPO" s1 1)"
ck "同じタスクの2回目の完了は通す" "0:" "$RC:$OUT"

run "$CG" "$(cpayload "$REPO" s1 2)"
ck "別のタスクは1回目なので止める" "block" "$(printf '%s' "$OUT" | jq -r '.decision' 2>/dev/null || echo none)"

run "$CG" "$(cpayload "$REPO" s2 1)"
ck "別のセッションの同じ id のタスクも止める" "block" "$(printf '%s' "$OUT" | jq -r '.decision' 2>/dev/null || echo none)"

run "$CG" "$(cpayload "$REPO" 'a/../b' '1 2')"
ck "id に / や空白があっても止められる" "block" "$(printf '%s' "$OUT" | jq -r '.decision' 2>/dev/null || echo none)"
ck "印は TMPDIR/commit-gate-<uid> の下にだけできる" "" "$(find "$_TMP_DIR/state" -mindepth 1 -maxdepth 1 ! -name "commit-gate-$MY_UID")"
ck "印の置き場はほかの人が読み書きできない（700）" "700" "$(perm_of "$_TMP_DIR/state/commit-gate-$MY_UID")"

: > "$_TMP_DIR/not-a-dir"
run "$CG" "$(cpayload "$REPO" s3 1)" "$_TMP_DIR/not-a-dir"
ck "印を残せないときは止めない" "0:" "$RC:$OUT"

for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "$i" > "$REPO/f$i.txt"; done
run "$CG" "$(cpayload "$REPO" s4 1)"
ck "10件を超えると残りの件数を書く" "yes" \
  "$(printf '%s' "$OUT" | jq -r '.reason | if contains("Changed files (13)") and contains("... and 3 more") then "yes" else "no" end')"

git -C "$REPO" checkout -q -b master 2>/dev/null || git -C "$REPO" checkout -q master
run "$CG" "$(cpayload "$REPO" s5 1)"
ck "master の上では何も出さない" "0:" "$RC:$OUT"

git -C "$REPO" checkout -q --detach
run "$CG" "$(cpayload "$REPO" s6 1)"
ck "detached HEAD では何も出さない" "0:" "$RC:$OUT"

mkdir -p "$_TMP_DIR/not-a-repo"
run "$CG" "$(cpayload "$_TMP_DIR/not-a-repo" s7 1)"
ck "git の管理下でなければ何も出さない" "0:" "$RC:$OUT"

run "$CG" '{}'
ck "cwd が無ければ何も出さない" "0:" "$RC:$OUT"

# ---------------------------------------------------------------------------
echo "[3] commit-gate: 印の置き場は自分のものだけを使い、大きな一覧でも止まらない（#803 の指摘）"
REPO3="$_TMP_DIR/repo3"
git init -q "$REPO3"
git -C "$REPO3" -c user.email=t@example.invalid -c user.name=t commit -q --allow-empty -m init
git -C "$REPO3" checkout -q -b feature/y
echo "a" > "$REPO3/changed.txt"

ST3="$_TMP_DIR/state3"
mkdir -p "$ST3/elsewhere"
ln -s "$ST3/elsewhere" "$ST3/commit-gate-$MY_UID"
run "$CG" "$(cpayload "$REPO3" s1 1)" "$ST3"
ck "置き場が symlink なら止めない" "0:" "$RC:$OUT"
ck "symlink の先には書かない" "" "$(find "$ST3/elsewhere" -mindepth 1)"

ST4="$_TMP_DIR/state4"
mkdir -p "$ST4/commit-gate-$MY_UID"
chmod 777 "$ST4/commit-gate-$MY_UID"
run "$CG" "$(cpayload "$REPO3" s1 1)" "$ST4"
ck "自分の置き場が 777 でも 700 に直して使う" "block:700" \
  "$(printf '%s' "$OUT" | jq -r '.decision' 2>/dev/null || echo none):$(perm_of "$ST4/commit-gate-$MY_UID")"

if [[ "$MY_UID" == "0" ]] && id nobody >/dev/null 2>&1; then
  ST5="$_TMP_DIR/state5"
  mkdir -p "$ST5/commit-gate-$MY_UID"
  chown nobody "$ST5/commit-gate-$MY_UID"
  run "$CG" "$(cpayload "$REPO3" s1 1)" "$ST5"
  ck "置き場の持ち主がほかの人なら止めない" "0:" "$RC:$OUT"
  ck "ほかの人の置き場には書かない" "" "$(find "$ST5/commit-gate-$MY_UID" -mindepth 1)"
else
  echo "  SKIP: 持ち主がほかの人の置き場（root でないと作れない）"
fi

REPO6="$_TMP_DIR/repo6"
git init -q "$REPO6"
git -C "$REPO6" -c user.email=t@example.invalid -c user.name=t commit -q --allow-empty -m init
git -C "$REPO6" checkout -q -b feature/z
mkdir -p "$REPO6/many"
# 一覧が pipe の容量（64KB）を超えるように、長めの名前で 4096 件作る
(cd "$REPO6/many" && i=0 && while [[ $i -lt 4096 ]]; do : > "file-with-a-fairly-long-name-to-fill-the-pipe-$i.txt"; i=$((i + 1)); done)
git -C "$REPO6" config status.showUntrackedFiles all
ST6="$_TMP_DIR/state6"
mkdir -p "$ST6"
run "$CG" "$(cpayload "$REPO6" s1 1)" "$ST6"
ck "4096 件でも止めて知らせる" "block" "$(printf '%s' "$OUT" | jq -r '.decision' 2>/dev/null || echo none)"
ck "4096 件の件数と残りを書く" "yes" \
  "$(printf '%s' "$OUT" | jq -r '.reason | if contains("Changed files (4096)") and contains("... and 4086 more") then "yes" else "no" end' 2>/dev/null || echo no)"
run "$CG" "$(cpayload "$REPO6" s1 1)" "$ST6"
ck "知らせたあとの2回目は通す" "0:" "$RC:$OUT"

# ---------------------------------------------------------------------------
echo "[4] commit-gate: 同じタスクの完了が並行して届いても、止めるのは1回だけ（#803 の第三者レビュー）"
REPO7="$_TMP_DIR/repo7"
git init -q "$REPO7"
git -C "$REPO7" -c user.email=t@example.invalid -c user.name=t commit -q --allow-empty -m init
git -C "$REPO7" checkout -q -b feature/race
echo "a" > "$REPO7/changed.txt"
RACE_N=8
race_blocks=0; race_silent=0; race_other=0
for round in 1 2 3; do
  ST7="$_TMP_DIR/state7-$round"; RO="$_TMP_DIR/race-$round"
  mkdir -p "$ST7" "$RO"
  P7="$(cpayload "$REPO7" "race-s$round" 1)"
  i=0
  while [[ $i -lt $RACE_N ]]; do
    ( rc=0; printf '%s' "$P7" | env TMPDIR="$ST7" "$HB" "$CG" > "$RO/out.$i" 2>/dev/null || rc=$?; echo "$rc" > "$RO/rc.$i" ) &
    i=$((i + 1))
  done
  wait
  i=0
  while [[ $i -lt $RACE_N ]]; do
    o="$(cat "$RO/out.$i")"; r="$(cat "$RO/rc.$i")"
    if [[ "$r" == "0" && -z "$o" ]]; then race_silent=$((race_silent + 1))
    elif [[ "$r" == "0" && "$(printf '%s' "$o" | jq -r '.decision' 2>/dev/null)" == "block" ]]; then race_blocks=$((race_blocks + 1))
    else race_other=$((race_other + 1)); fi
    i=$((i + 1))
  done
done
ck "3回とも、$RACE_N 本のうち止めるのは1本だけ" "3" "$race_blocks"
ck "残りは何も出さずに exit 0" "$((3 * RACE_N - 3))" "$race_silent"
ck "そのほかの終わり方は無い" "0" "$race_other"

# ---------------------------------------------------------------------------
echo ""
echo "PASS: $PASS / FAIL: $FAIL"
[[ "$FAIL" -eq 0 ]]
