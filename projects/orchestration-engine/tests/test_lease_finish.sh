#!/usr/bin/env bash
set -euo pipefail

# test_lease_finish.sh — bin/oe-lease finish と lib/lease-finish.sh の検証（#821）
#
# 見るもの:
#   (1) 条件がすべて通れば、動いている子はペインと lease が閉じ、終わっている子は lease だけが閉じる
#   (2) 条件を1つずつ外す・検証できなくすると exit 10 で、ペインにも lease にも触らない
#   (3) worktree の残り（変更・commit・detached HEAD・squash でマージしたあと）
#   (4) 途中で失敗すれば lease は開いたままで、打ち直すと閉じられる
#   (5) --check は記録を1バイトも変えない
#
# ps・tmux・kill・gh は偽物、git は一時ディレクトリの本物のリポジトリを使う。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN="$PROJECT_DIR/bin/oe-lease"
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
unset TMUX TMUX_PANE PARENT_TMUX_PANE CLAUDE_PID CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID OE_LEASE_ID OE_GENERATION 2>/dev/null || true
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com; git config --global user.name t; git config --global init.defaultBranch master

FAKE="$T/bin"; mkdir -p "$FAKE"
export PS_TABLE="$T/ps" PANES="$T/panes" CALLS="$T/calls" GH_DIR="$T/gh"; mkdir -p "$GH_DIR"
cat > "$FAKE/ps" <<'X'
#!/usr/bin/env bash
mode=""; pid=""; tty=""
while [ $# -gt 0 ]; do case "$1" in -o) mode="$2"; shift 2 ;; -p) pid="$2"; shift 2 ;; -t) tty="$2"; shift 2 ;; *) shift ;; esac; done
[ -z "$tty" ] || { awk -F'|' -v t="$tty" '$4==t {print $1" "$5}' "$PS_TABLE"; exit 0; }
row="$(awk -F'|' -v p="$pid" '$1==p' "$PS_TABLE")"; [ -n "$row" ] || exit 1
case "$mode" in lstart=) f=2 ;; comm=) f=3 ;; tty=) f=4 ;; *) f=1 ;; esac
printf '%s\n' "$row" | cut -d'|' -f"$f"
X
cat > "$FAKE/tmux" <<'X'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$1" in
  list-panes) [ -z "${FAKE_LIST_FAIL_AFTER_KILL:-}" ] || ! grep -q kill-pane "$CALLS" || exit 1
              case "$*" in *pane_tty*) cat "$PANES" ;; *) cut -d' ' -f1 "$PANES" ;; esac ;;
  kill-pane)  [ -z "${FAKE_KILL_FAIL:-}" ] || exit 1
              tty="$(awk -v p="$3" '$1==p {print $2}' "$PANES")"
              grep -v "^$3 " "$PANES" > "$PANES.n"; mv "$PANES.n" "$PANES"
              [ -n "${FAKE_SURVIVE:-}" ] || { grep -v "|${tty#/dev/}|" "$PS_TABLE" > "$PS_TABLE.n"; mv "$PS_TABLE.n" "$PS_TABLE"; } ;;
esac
exit 0
X
cat > "$FAKE/kill" <<'X'
#!/usr/bin/env bash
awk -F'|' -v p="$2" '$1==p {f=1} END {exit f?0:1}' "$PS_TABLE" && exit 0
echo "kill: No such process" >&2; exit 1
X
cat > "$FAKE/gh" <<'X'
#!/usr/bin/env bash
[ -z "${GH_REPO:-}" ] || exit 9
case "$1" in issue) f=issue ;; pr) f=pr ;; api) f=commit ;; esac
[ ! -f "$GH_DIR/$f.hook" ] || . "$GH_DIR/$f.hook"
[ ! -f "$GH_DIR/$f.sleep" ] || exec sleep 30
[ -f "$GH_DIR/$f" ] || exit 1
cat "$GH_DIR/$f"
X
chmod +x "$FAKE"/*
export OE_TPI_PS="$FAKE/ps" OE_TPI_TMUX="$FAKE/tmux" OE_TPI_KILL="$FAKE/kill" OE_LEASE_FINISH_GH="$FAKE/gh"
export OE_LEASE_FINISH_GH_TIMEOUT=5 OE_LEASE_FINISH_EXIT_WAIT=1 OE_LEASE_DIR="$T/lease" OE_LEASE_LOCK_RETRY=3 GH_REPO=other/repo
# shellcheck source=../lib/lease.sh
. "$PROJECT_DIR/lib/lease.sh"
# shellcheck source=../lib/lease-finish.sh
. "$PROJECT_DIR/lib/lease-finish.sh"

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
ckc() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3] in [$2])"; FAIL=$((FAIL+1)); fi; }

S='Fri Nov  6 02:44:37 2026'
git init -q --bare "$T/remote.git"
git init -q "$T/repo"; REPO="$T/repo"
( cd "$REPO"; echo a > a; git add a; git commit -qm a; git remote add origin "$T/remote.git"; git push -q origin master )

# 毎回、動いている子（#82・%2・pid 201）がいて、すべての条件が通る状態に戻す
reset() {
  rm -rf "$OE_LEASE_DIR" "$GH_DIR"; mkdir -p "$GH_DIR"; : > "$CALLS"
  printf '%s\n' "101|$S|claude|ttys001|101" "201|$S|claude|ttys002|201" "202|$S|node|ttys002|201" > "$PS_TABLE"
  printf '%s\n' "%1 /dev/ttys001" "%2 /dev/ttys002" > "$PANES"
  P="$(oe_lease_create supervisor root "$REPO" "" 1)"; oe_lease_bind "$P" 0 101 "$S" claude
  C="$(oe_lease_create delegation "${1:-#82}" "${2:-$REPO}" "$P" 1)"; oe_lease_bind "$C" 0 201 "$S" claude
  export OE_LEASE_ID="$P" OE_GENERATION=1
  echo '{"state":"CLOSED","url":"https://github.com/o/r/issues/82"}' > "$GH_DIR/issue"
  echo '[{"number":900,"headRefName":"fix/#821_x","closingIssuesReferences":[{"number":821}]}]' > "$GH_DIR/pr"
}
run() { RC=0; OUT="$("$BIN" finish "$@" 2>&1)" || RC=$?; }
dead() { grep -v ttys002 "$PS_TABLE" > "$PS_TABLE.n"; mv "$PS_TABLE.n" "$PS_TABLE"; }
state() { oe_lease_get "$C" | jq -r .state; }
kills() { grep -c kill-pane "$CALLS" || true; }
# refuse <説明> <外れる条件の行>: exit 10・その1行だけが通らない・何も変わらない
refuse() {
  local before; before="$(cat "$OE_LEASE_DIR"/*.json)"
  run "$C"
  ck "$1: exit 10" 10 "$RC"
  ckc "$1: 理由" "$OUT" "$2"
  ck "$1: 通らないのは1つ" 1 "$(printf '%s\n' "$OUT" | grep -cE '^(外れた|検証できない)')"
  ck "$1: 記録もペインも変わらない" "same/0" "$([ "$before" = "$(cat "$OE_LEASE_DIR"/*.json)" ] && echo same || echo changed)/$(kills)"
}
TAB="$(printf '\t')"

echo "== (1) 閉じる"
reset; run "$C"
ck "動いている子: exit 0" 0 "$RC"; ck "lease が閉じる" closed "$(state)"
ck "ペイン %2 だけを閉じる" "kill-pane -t %2" "$(grep kill-pane "$CALLS")"
run "$C"; ck "もう一度打つと 7" 7 "$RC"
reset; dead; run "$C"; ck "終わっている子: exit 0・ペインに触らない" "0/closed/0" "$RC/$(state)/$(kills)"
reset; G="$(oe_lease_create delegation "#82" "$REPO" "$C" 1)"; oe_lease_bind "$G" 0 999 "$S" claude; run "$G"
ck "祖先も閉じられる（孫）" 0 "$RC"

echo "== (2) 条件"
reset; O="$(oe_lease_create supervisor other "$REPO" "" 1)"; OE_LEASE_ID="$O"; refuse "ほかの統括" "外れた${TAB}caller"
reset; OE_LEASE_ID="$C"; refuse "子が自分で打つ" "外れた${TAB}caller"
reset; unset OE_LEASE_ID OE_GENERATION; refuse "打った人が分からない" "検証できない${TAB}caller"
reset; f="$OE_LEASE_DIR/$P.json"; jq '.generations[0].state="retired"' "$f" > "$f.x"; mv "$f.x" "$f"; refuse "退任した統括" "外れた${TAB}caller"
reset; oe_lease_create delegation "#83" "$REPO" "$C" 1 >/dev/null; refuse "孫がいる" "外れた${TAB}grandchildren"
reset; echo '{broken' > "$OE_LEASE_DIR/zz.json"; refuse "読めない記録がある" "検証できない${TAB}grandchildren"
for v in '' '{}'; do reset; printf '%s' "$v" > "$OE_LEASE_DIR/zz.json"; refuse "空か欠けた記録がある「${v}」" "検証できない${TAB}grandchildren"; done
reset; echo '{"state":"OPEN","url":"https://github.com/o/r/issues/82"}' > "$GH_DIR/issue"; refuse "issue が開いている" "外れた${TAB}issue"
reset; echo '{"state":"CLOSED","url":"https://github.com/o/r/pull/82"}' > "$GH_DIR/issue"; refuse "番号が PR" "検証できない${TAB}issue"
reset; rm "$GH_DIR/issue"; refuse "issue を読めない" "検証できない${TAB}issue"
reset; : > "$GH_DIR/issue.sleep"; export OE_LEASE_FINISH_GH_TIMEOUT=1; refuse "gh の時間切れ" "検証できない${TAB}issue"; export OE_LEASE_FINISH_GH_TIMEOUT=5
reset; echo '[{"number":5,"headRefName":"fix/#82_x","closingIssuesReferences":[]}]' > "$GH_DIR/pr"; refuse "ブランチ名の PR" "外れた${TAB}open_pr"
reset; echo '[{"number":5,"headRefName":"x","closingIssuesReferences":[{"number":82}]}]' > "$GH_DIR/pr"; refuse "issue を閉じる PR" "外れた${TAB}open_pr"
reset; echo 'oops' > "$GH_DIR/pr"; refuse "PR の一覧が壊れている" "検証できない${TAB}open_pr"
reset; echo '[{"number":5,"headRefName":"x"}]' > "$GH_DIR/pr"; refuse "PR の issue の参照を読めない" "検証できない${TAB}open_pr"
reset; jq -n '[range(500)|{number:.,headRefName:"x",closingIssuesReferences:[]}]' > "$GH_DIR/pr"; refuse "PR が上限の件数" "検証できない${TAB}open_pr"
reset; echo "%9 /dev/ttys009" > "$PANES"; refuse "ペインが無い" "検証できない${TAB}process"
reset; printf '%s\n' "201|$S|claude|ttys002|777" "777|$S|vim|ttys002|777" > "$PS_TABLE"; refuse "前面が別のプロセス" "検証できない${TAB}process"
reset; C="$(oe_lease_create delegation "#82" "$REPO" "$P" 1)"; refuse "binding が無い" "検証できない${TAB}process"
reset; printf '%s\n' "201|$S|claude|ttys002|201" | sed 's/02:44/11:44/' > "$PS_TABLE"; refuse "TZ が違う（同じ名前のプロセスがいる）" "検証できない${TAB}process"
reset; echo '{}' > "$OE_LEASE_DIR/$C.json"; run "$C"; ck "対象の記録が壊れていれば 7 でなく 10" 10 "$RC"
for l in night-a '#82-83' '#82 #83' '#82・83' '#82と83' '#82 83' 'x #82'; do reset "$l"; run "$C"; ck "ラベル「${l}」は検証できない" "10/open" "$RC/$(state)"; done
ck "ラベル「#82 retry2」は 82" 82 "$(_oe_lf_issue_number '#82 retry2')"
# shellcheck disable=SC2329  # 名前を組み立てて呼ばれる
( _oe_lf_check_issue() { :; }; reset; oe_lease_finish_check "$C" >/dev/null ) && r=0 || r=$?
ck "結果を置かない条件は通らない" 10 "$r"

echo "== (3) worktree"
WT="$T/repo.fix-#82_x"
git -C "$REPO" worktree add -q -b 'fix/#82_x' "$WT"
git -C "$REPO" worktree add -q -b 'fix/#821_y' "$T/repo.fix-#821_y"; echo dirty > "$T/repo.fix-#821_y/z"
reset; run "$C"; ck "残りの無い worktree は通る（#821 の変更は見ない）" 0 "$RC"
echo b > "$WT/b"; reset; refuse "commit していない変更" "外れた${TAB}worktree"
git -C "$WT" add b; git -C "$WT" commit -qm b; reset; refuse "push していない commit" "外れた${TAB}worktree"
reset; echo '[{"merged_at":null}]' > "$GH_DIR/commit"; refuse "マージされていない PR の commit" "外れた${TAB}worktree"
reset; echo '[{"merged_at":"2026-12-01T00:00:00Z"}]' > "$GH_DIR/commit"; run "$C"; ck "squash でマージしてブランチを消したあとは通る" 0 "$RC"
git -C "$WT" checkout -q --detach; reset; refuse "detached HEAD の commit" "外れた${TAB}worktree"
git -C "$WT" push -q origin 'HEAD:refs/heads/fix/#82_x'; reset; run "$C"; ck "push 済みなら通る" 0 "$RC"
rm -rf "$WT"; reset; refuse "worktree のディレクトリが無い" "検証できない${TAB}worktree"
git -C "$REPO" worktree prune
git -C "$REPO" worktree add -q --detach "$T/scratch"; echo d > "$T/scratch/d"
reset "#82" "$T/scratch"; refuse "lease の workspace が番号の無い worktree" "外れた${TAB}worktree"
reset; run "$C"; ck "番号の無い detached は止めない" 0 "$RC"; ckc "番号の無い detached を知らせる" "$OUT" "scratch（detached）"
reset "#82" "$T/none"; run "$C"; ck "workspace が無ければ閉じない" "10/open" "$RC/$(state)"
for w in "" .; do reset "#82" "$REPO"; f="$OE_LEASE_DIR/$C.json"; jq --arg w "$w" '.workspace=$w' "$f" > "$f.x"; mv "$f.x" "$f"
  RC=0; OUT="$(cd "$REPO" && "$BIN" finish "$C" 2>&1)" || RC=$?; ck "workspace が「${w}」なら、いまの場所を見て通さない" "10/open" "$RC/$(state)"; done
reset; echo x > "$REPO/main-dirty"; run "$C"; rm "$REPO/main-dirty"; ck "本体の checkout の変更は止めない" 0 "$RC"; ckc "本体の checkout の変更を知らせる" "$OUT" "本体の checkout・変更がある"

echo "== (4) 途中の失敗"
reset; export FAKE_KILL_FAIL=1; run "$C"; unset FAKE_KILL_FAIL; ck "kill-pane の失敗" "1/open" "$RC/$(state)"
run "$C"; ck "打ち直すと閉じる" "0/closed" "$RC/$(state)"
reset; export FAKE_LIST_FAIL_AFTER_KILL=1; run "$C"; unset FAKE_LIST_FAIL_AFTER_KILL; ck "閉じたあとに一覧を引けない" "1/open" "$RC/$(state)"
run "$C"; ck "一覧の失敗のあとも、打ち直すと閉じる" "0/closed" "$RC/$(state)"
reset; export FAKE_SURVIVE=1; run "$C"; unset FAKE_SURVIVE; ck "プロセスが終わらない" "1/open" "$RC/$(state)"
# 検証（gh）のあいだに変わった場合
reset; cat > "$GH_DIR/pr.hook" <<X
f2="$OE_LEASE_DIR/$C.json"; jq '.epoch+=1' "\$f2" > "\$f2.x"; mv "\$f2.x" "\$f2"
X
run "$C"; ck "検証のあいだに epoch が進むとペインに触らない" "10/open/0" "$RC/$(state)/$(kills)"
reset; cat > "$GH_DIR/pr.hook" <<X
jq '.lease_id="01MAC05RF4SYY80AMBMYF5XJFW"|.parent_lease_id="$C"' "$OE_LEASE_DIR/$C.json" > "$OE_LEASE_DIR/01MAC05RF4SYY80AMBMYF5XJFW.json"
X
run "$C"; ck "検証のあいだに孫ができるとペインに触らない" "10/open/0" "$RC/$(state)/$(kills)"
for d in no yes; do reset; [ "$d" = no ] || dead; cat > "$GH_DIR/pr.hook" <<X
f2="$OE_LEASE_DIR/$P.json"; jq '.state="closed"' "\$f2" > "\$f2.x"; mv "\$f2.x" "\$f2"
X
run "$C"; ck "検証のあいだに親が閉じると何も閉じない（終わっている子=${d}）" "10/open/0" "$RC/$(state)/$(kills)"; done
reset; dead; E="$(oe_lease_epoch "$C")"
r=0; oe_lease_close "$C" finished $((E+1)) || r=$?; ck "閉じる直前: epoch" 3 "$r"
r=0; oe_lease_close "$C" finished || r=$?; ck "閉じる直前: epoch を渡さない" 3 "$r"
X="$(oe_lease_create delegation "#9" "$REPO" "$C" 1)"; r=0; oe_lease_close "$C" finished "$E" || r=$?; ck "閉じる直前: 孫" 16 "$r"
oe_lease_close "$X"; r=0; oe_lease_close "$C" finished "$E" || r=$?; ck "孫が閉じれば閉じる" "0/closed" "$r/$(state)"
reset; r=0; oe_lease_close "$C" finished "$(oe_lease_epoch "$C")" || r=$?; ck "閉じる直前: 動いている" "5/open" "$r/$(state)"

echo "== (5) --check と呼び方"
reset; b="$(cat "$OE_LEASE_DIR"/*.json)"; run --check "$C"
ck "--check: exit 0・何も変えない" "0/0/same" "$RC/$(kills)/$([ "$b" = "$(cat "$OE_LEASE_DIR"/*.json)" ] && echo same)"
ck "--check: 6つの条件を出す" 6 "$(printf '%s\n' "$OUT" | grep -c '^通った')"
run 01MAC05RF4P5A7NWH34CSDP774; ck "無い lease は 1" 1 "$RC"
run; ck "lease_id なしは 2" 2 "$RC"; run bad; ck "形の違う lease_id は 2" 2 "$RC"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
