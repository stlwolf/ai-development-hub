#!/usr/bin/env bash
# shellcheck disable=SC2031  # lib() が lib を読む subshell は OE_LEASE_DIR などの export 済みの値を変えない
set -euo pipefail

# test_handoff_take_declaration.sh — #710: 前任が退任を申告していない交代で、take が lease も席の宣言も書き換えずに止まる
#
# 見るもの（どれも take の終了コード・止まる文・lease の記録のファイルと席の宣言のファイルが1バイトも変わらないこと）:
#   [1]  issue の完了の条件の1つ目: 前の交代の引き継ぎ文書が残っているだけ（前任はいまの generation で申告していない）
#   [1b] 同じ状態で、機械の節がほぼ空の文書
#   [2]  完了の条件の3つ目の (a): B の後継が A の席の宣言だけを渡す（--handoff 無し）
#   [3]  完了の条件の3つ目の (b): B の後継が A の席の宣言と A の文書を --handoff で渡す
#
# この試験は陽性対照として、変更の前のコード（#710 の前）でも回す。そのため、前提の状態は変更の前からある lib の関数
# （oe_lease_create・oe_lease_bind）だけで組み、#710 で足した関数（oe_lease_declare_retire など）を使わない。
# 変更の前のコードでは take が lease を進めて 0 で終わるので、ここの期待が外れて落ちる。落ちた理由を出力で
# 確かめられるように、どの場合も take の出力のうち lease を進めた行と退任の申告の行を出す。
# 場合ごとに置き場を新しく作る（変更の前のコードで前の場合が lease を進めても、次の場合に持ち越さない）。
#
# ps・tmux・kill は偽物（tests/fixtures/fake-proc.sh）。state の置き場と HOME はすべて一時ディレクトリ。
# 外部の verb（oe-register・oe-selfcheck・oe-vitals）は OE_HANDOFF_* のノブで偽物に差し替える。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# #726: launchctl は HOME に関係なく本物のユーザーの launchd を書き換えるので、この試験では偽物を渡す。
export OE_LAUNCHCTL="$PROJECT_DIR/tests/fixtures/fake-launchctl.sh"
OE_HANDOFF="$PROJECT_DIR/bin/oe-handoff"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
REAL_HOME="${HOME:-}"
export HOME="$_TMP_DIR/home"; mkdir -p "$HOME"
START_MARK="$_TMP_DIR/.start-mark"; : > "$START_MARK"
unset CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION PARENT_TMUX_PANE OE_VITALS_LEASE_ID OE_BOARD_FILE OE_HANDOFF_FILE 2>/dev/null || true
export OE_HS_SERVER_PID=4242 TMUX="/tmp/fake-tmux,4242,0" OE_LEASE_LOCK_RETRY=3

# shellcheck source=fixtures/fake-proc.sh
. "$SCRIPT_DIR/fixtures/fake-proc.sh"
fake_proc_setup "$_TMP_DIR/fakeproc"
ST='Wed Dec  9 09:00:00 2026'
for p in 910 911 920 921; do fake_proc_add "$p" "$ST" claude "ttys${p}" "$p"; done
fake_pane_add %10 /dev/ttys910; fake_pane_add %11 /dev/ttys911
fake_pane_add %20 /dev/ttys920; fake_pane_add %21 /dev/ttys921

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
printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB/register"
printf '#!/usr/bin/env bash\nprintf "oe-vitals install: 偽物\\n"\nexit 0\n' > "$STUB/vitals"
printf '#!/usr/bin/env bash\nprintf %s\\\\n %s\nexit 1\n' "'%s'" "'[{\"check\":\"watchdog-freshness\",\"verdict\":\"ok\",\"detail\":\"x\"}]'" > "$STUB/selfcheck"
# #717: 常駐の見張りは PATH の launchctl list で読む（lib/handoff-state.sh の oe_hs_watchdogs。OE_LAUNCHCTL を通らない）。
# 本物の launchd を読まないよう、失敗するだけの偽物を置く
printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB/launchctl"
chmod +x "$STUB/tmux" "$STUB/register" "$STUB/vitals" "$STUB/selfcheck" "$STUB/launchctl"
export PATH="$STUB:$PATH" OE_HANDOFF_TMUX="$STUB/tmux" OE_HANDOFF_REGISTER="$STUB/register"
export OE_HANDOFF_SELFCHECK="$STUB/selfcheck" OE_HANDOFF_VITALS="$STUB/vitals"

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if grep -qF -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
lib() { ( set +e
  # shellcheck source=../lib/lease.sh
  . "$PROJECT_DIR/lib/lease.sh"; "$@" ); }
same() { if cmp -s "$1" "$2"; then echo same; else echo changed; fi; }
show_take() { # 陽性対照で落ちた理由を読めるように、lease を進めた行と退任の申告の行を出す
  echo "    take の出力（抜粋）: $(printf '%s\n' "$1" | grep -E 'generation を|退任|--handoff|lease を進めて' | head -4 | tr '\n' '/')"; }

fresh() { # <場合の名前> — 置き場を新しく作り、WS・BOARD_A・DOC_A を決める
  local c="$_TMP_DIR/case-$1"
  mkdir -p "$c/ws/.oe" "$c/lease" "$c/registry" "$c/heartbeat" "$c/events" "$c/transcripts" "$c/pane-issue" "$c/session-title"
  export OE_LEASE_DIR="$c/lease" OE_DELEGATE_STATE_DIR="$c/registry" OE_HEARTBEAT_DIR="$c/heartbeat"
  export OE_EVENT_DIR="$c/events" OE_TRANSCRIPT_DIR="$c/transcripts" OE_PANE_ISSUE_DIR="$c/pane-issue"
  export OE_SESSION_TITLE_DIR="$c/session-title"
  WS="$c/ws"; SNAP="$c/snap"; mkdir -p "$SNAP"
  git -C "$WS" init -q
  git -C "$WS" -c user.email=t@t -c user.name=t commit -q --allow-empty -m 'chore: init'
  BOARD_A="$WS/.oe/START-HERE.md"; DOC_A="$WS/.oe/handoff.md"
}
mk_board() { # <path> <pane> <代目>
  # shellcheck disable=SC2016  # backtick は席の宣言の Markdown 記法
  printf '# START HERE\n\n鮮度: 2026-12-08 / 現統括: pane `%s`（統括%s代目・2026-12-08 着任）\n' "$2" "$3" > "$1"
}
mk_old_doc() { # <path> <前の交代の前任の lease> — 前の交代で前任が prepare を実行した文書（いまの generation の1つ前を指す）
  cat > "$1" <<EOF
# 引き継ぎ（前の交代）
<!-- oe-handoff:machine:begin -->
## 観測できる状態
- 生成時刻: 2026-12-08T09:00:00Z
- 前任の lease: \`$2\`（generation \`1\`）
- 前任の binding: pid \`909\`
<!-- oe-handoff:machine:end -->
## 前任の自己申告
| 項目 | 処分 | 理由 |
|---|---|---|
| PR #1 | 済み | 前の交代のもの |
EOF
}
snap() { cp "$OE_LEASE_DIR/$1.json" "$SNAP/lease.json"; cp "$2" "$SNAP/board.md"; }
unchanged() { # <名前の前置き> <lease_id> <席の宣言>
  ck "$1: lease の記録は1バイトも変わらない" "same" "$(same "$SNAP/lease.json" "$OE_LEASE_DIR/$2.json")"
  ck "$1: 席の宣言は1バイトも変わらない" "same" "$(same "$SNAP/board.md" "$3")"
}
take_as() { # <pid> <pane> <take の引数...>
  local pid="$1" pane="$2"; shift 2
  CLAUDE_PID="$pid" CLAUDE_CODE_SESSION_ID="sid-$pid" TMUX_PANE="$pane" bash "$OE_HANDOFF" take -w "$WS" "$@" 2>&1; }

echo "=== [1] 前の交代の引き継ぎ文書が残っているだけでは、take は止まる（完了の条件の1つ目） ==="
fresh one
# 前任（%10・pid 910）は generation 2 の統括。前の交代（generation 1 → 2）の文書が残っていて、いまの generation では申告していない
P="$(lib oe_lease_create supervisor cockpit "$WS" "" 2)"; lib oe_lease_bind "$P" 0 910 "$ST" claude
mk_board "$BOARD_A" %10 2; mk_old_doc "$DOC_A" "$P"
snap "$P" "$BOARD_A"
rc=0; out="$(take_as 911 %11 --board "$BOARD_A" --handoff "$DOC_A")" || rc=$?
show_take "$out"
ck  "[1] 1 で止まる" "1" "$rc"
ckc "[1] 前任がいまの generation で退任を申告していないと言う" "$out" "いまの generation で退任を申告していません"
ckc "[1] 前任のセッションで prepare をもう一度実行すると言う" "$out" "前任のセッションで prepare をもう一度実行してもらってから"
unchanged "[1]" "$P" "$BOARD_A"

echo "=== [1b] 機械の節がほぼ空の文書でも、take は止まる ==="
fresh oneb
P="$(lib oe_lease_create supervisor cockpit "$WS" "" 2)"; lib oe_lease_bind "$P" 0 910 "$ST" claude
mk_board "$BOARD_A" %10 2
printf '%s\n' '<!-- oe-handoff:machine:begin -->' '<!-- oe-handoff:machine:end -->' > "$DOC_A"
snap "$P" "$BOARD_A"
rc=0; out="$(take_as 911 %11 --board "$BOARD_A" --handoff "$DOC_A")" || rc=$?
show_take "$out"
ck  "[1b] 1 で止まる" "1" "$rc"
ckc "[1b] 前任がいまの generation で退任を申告していないと言う" "$out" "いまの generation で退任を申告していません"
ckc "[1b] 前任のセッションで prepare をもう一度実行すると言う" "$out" "前任のセッションで prepare をもう一度実行してもらってから"
unchanged "[1b]" "$P" "$BOARD_A"

# (a)・(b) の前提の状態: 名前の無い統括 A（%10・pid 910）と名前 beta の統括 B（%20・pid 920）。A の前の交代の文書が既定の置き場に残り、
# A はいまの generation で申告していない。B の後継（%21・pid 921）が A の席の宣言を渡す。
two() { # <場合の名前>
  fresh "$1"
  LA="$(lib oe_lease_create supervisor cockpit "$WS" "" 1)"; lib oe_lease_bind "$LA" 0 910 "$ST" claude
  LB="$(lib oe_lease_create supervisor cockpit "$WS" "" 1 "" beta)"; lib oe_lease_bind "$LB" 0 920 "$ST" claude
  mkdir -p "$WS/.oe/supervisors/beta"
  mk_board "$BOARD_A" %10 1; mk_board "$WS/.oe/supervisors/beta/START-HERE.md" %20 1
  mk_old_doc "$DOC_A" "$LA"
  snap "$LA" "$BOARD_A"
}

echo "=== [2] (a) B の後継が A の席の宣言だけを渡すと、take は止まる ==="
two a
rc=0; out="$(take_as 921 %21 --board "$BOARD_A")" || rc=$?
show_take "$out"
ck  "[2] 2 で止まる（--handoff が要る）" "2" "$rc"
ckc "[2] --handoff で渡すと言う" "$out" "--handoff で渡す"
unchanged "[2] A" "$LA" "$BOARD_A"

echo "=== [3] (b) B の後継が A の席の宣言と A の文書を渡しても、A が申告していなければ take は止まる ==="
two b
rc=0; out="$(take_as 921 %21 --board "$BOARD_A" --handoff "$DOC_A")" || rc=$?
show_take "$out"
ck  "[3] 1 で止まる" "1" "$rc"
ckc "[3] A がいまの generation で退任を申告していないと言う" "$out" "いまの generation で退任を申告していません"
unchanged "[3] A" "$LA" "$BOARD_A"

echo "=== 本物に届く経路が無い ==="
if [ -n "$REAL_HOME" ]; then
  ck "本物の lease の置き場は、この試験で書き換わっていない" "0" "$(find "$REAL_HOME/.claude/state/oe-lease" -newer "$START_MARK" 2>/dev/null | grep -c . || true)"
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ]
