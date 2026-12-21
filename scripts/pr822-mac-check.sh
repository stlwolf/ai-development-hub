#!/usr/bin/env bash
# pr822-mac-check.sh — #822 をマージする前に、Mac でしか確かめられないことを流す。
# 一時のスクリプト。結果を確かめたら、マージの前に消す。
#
# 流すこと:
#   1. wez（#673）: wez が wezterm cli に --no-auto-start を付けて呼ぶようにした変更を、本物の WezTerm で確かめる。
#      - WezTerm のペインの中で流したときだけ: ペインを1つ分けて、文字を送り、読み、閉じる（いつもの操作が通るか）。
#      - 中身の無いソケット（落ちた WezTerm が残すもの）を渡しても、mux サーバが起動しないか。
#        比べるために、--no-auto-start を付けない wezterm cli も1回打つ。起動した mux サーバは、すぐに止める。
#        どちらも一時ディレクトリを HOME にして打つので、本物の ~/.local/share/wezterm は触らない。
#   2. テスト: いまの作業ツリー（このブランチ）と、比べる元（既定は origin/master）の両方で同じテストを流し、
#      比べる元より失敗が増えたテストを挙げる。比べる元は一時ディレクトリの worktree に取り出し、終わったら消す。
#      テストは1本ずつ、一時ディレクトリの HOME で流す。
#
# 使い方（リポジトリの中で）:
#   scripts/pr822-mac-check.sh               全部（テストは engine・wez・tests/ の全本。時間がかかる）
#   scripts/pr822-mac-check.sh --mac-only    テストは cloud で流せなかった7本だけ
#   scripts/pr822-mac-check.sh --bash32      テストを /bin/bash（3.2）で流す（PATH の bash も 3.2 にする）
#   scripts/pr822-mac-check.sh --skip-wez    wez の確認を流さない
#   scripts/pr822-mac-check.sh --skip-tests  テストを流さない
#   scripts/pr822-mac-check.sh --no-wez-contrast  --no-auto-start を付けない比べを流さない
#   scripts/pr822-mac-check.sh --base <ref>  比べる元（既定 origin/master）
#   scripts/pr822-mac-check.sh --timeout <秒> テスト1本の時間の上限（既定 900）
#   scripts/pr822-mac-check.sh --keep        比べる元の worktree を消さずに残す
#
# 結果: tmp/pr822-check-<時刻>/summary.txt（テストごとの記録は head/ と base/ の下）。
# summary.txt の中身をそのまま貼って返す。
#
# 終了コード: 0 = 見るべきものが無い / 1 = 見るべきものがある / 2 = 流せなかった

set -o pipefail

usage() { sed -n '2,/^# 終了コード/p' "$0" | sed 's/^# \{0,1\}//'; }
die() { echo "pr822-mac-check: $*" >&2; exit 2; }

BASE_REF="origin/master"
MAC_ONLY=0
BASH32=0
DO_TESTS=1
DO_WEZ=1
WEZ_CONTRAST=1
KEEP=0
TIMEOUT=900
PR_BRANCH="claude/lucid-volta-biptph"
MAC_ONLY_TESTS="test_lease test_multi_supervisor test_handoff_take test_supervisor_dir test_supervisor_rename test_oe_vitals test_launchd_job"

while [ $# -gt 0 ]; do
  case "$1" in
    --mac-only) MAC_ONLY=1 ;;
    --bash32) BASH32=1 ;;
    --skip-wez) DO_WEZ=0 ;;
    --skip-tests) DO_TESTS=0 ;;
    --no-wez-contrast) WEZ_CONTRAST=0 ;;
    --keep) KEEP=1 ;;
    --base) [ $# -ge 2 ] || die "--base には ref が要る"; BASE_REF="$2"; shift ;;
    --timeout)
      [ $# -ge 2 ] || die "--timeout には秒が要る"
      case "$2" in ''|*[!0-9]*) die "--timeout は秒の数で渡す: $2" ;; esac
      TIMEOUT="$2"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "知らない引数: $1（--help で使い方）" ;;
  esac
  shift
done

if [ "$(uname -s)" != "Darwin" ] && [ "${PR822_CHECK_ALLOW_NON_DARWIN:-}" != "1" ]; then
  die "macOS で流す（いまは $(uname -s)）"
fi
command -v git >/dev/null 2>&1 || die "git が無い"
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || die "git のリポジトリの中で流す"
cd "$REPO" || die "リポジトリに移れない: $REPO"
[ -f "$REPO/projects/wezterm-ai-mode/bin/wez" ] || die "hub のリポジトリでない（wez が無い）: $REPO"

STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="$REPO/tmp/pr822-check-$STAMP"
mkdir -p "$OUT/head" "$OUT/base" || die "結果の置き場を作れない: $OUT"
SUMMARY="$OUT/summary.txt"
: > "$SUMMARY"

# 画面と summary.txt の両方に書く
say() { printf '%s\n' "$*" | tee -a "$SUMMARY"; }
# 画面にだけ書く（進み具合）
note() { printf '%s\n' "$*" >&2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/pr822-check.XXXXXX")" || die "一時ディレクトリを作れない"
BASE_TREE=""
SPLIT_PANE=""
WEZ="$REPO/projects/wezterm-ai-mode/bin/wez"

cleanup() {
  if [ -n "$SPLIT_PANE" ]; then
    "$WEZ" pane kill "$SPLIT_PANE" >/dev/null 2>&1 || true
  fi
  if [ -n "$BASE_TREE" ] && [ "$KEEP" != "1" ]; then
    git -C "$REPO" worktree remove --force "$BASE_TREE" >/dev/null 2>&1 || true
    git -C "$REPO" worktree prune >/dev/null 2>&1 || true
  fi
  if [ "$KEEP" = "1" ] && [ -n "$BASE_TREE" ]; then
    note "比べる元の worktree を残した: ${BASE_TREE}（消すとき: git worktree remove --force '$BASE_TREE'）"
  else
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# run_with_timeout <秒> <印のファイル> <コマンド...>
# 上限を過ぎたら TERM、3秒後に KILL を送り、印のファイルを作る。終了コードはコマンドのもの。
run_with_timeout() {
  local secs="$1" mark="$2" pid wd rc
  shift 2
  "$@" &
  pid=$!
  (
    i=0
    while [ "$i" -lt "$secs" ]; do
      sleep 1
      kill -0 "$pid" 2>/dev/null || exit 0
      i=$((i + 1))
    done
    : > "$mark"
    kill -TERM "$pid" 2>/dev/null
    sleep 3
    kill -KILL "$pid" 2>/dev/null
  ) >/dev/null 2>&1 &
  wd=$!
  wait "$pid"
  rc=$?
  kill "$wd" 2>/dev/null
  wait "$wd" 2>/dev/null
  return "$rc"
}

# ---------------------------------------------------------------------------
# 前置き: 何を流したかを残す
# ---------------------------------------------------------------------------
HEAD_SHA="$(git rev-parse HEAD)"
HEAD_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
note "リモートの $PR_BRANCH と master を取ってくる..."
git fetch -q origin "$PR_BRANCH" master 2>/dev/null || note "  取ってこれなかった（手元の ref で続ける）"
BASE_SHA="$(git rev-parse --verify -q "${BASE_REF}^{commit}")" || die "比べる元が見つからない: $BASE_REF"
REMOTE_PR_SHA="$(git rev-parse --verify -q "origin/${PR_BRANCH}^{commit}" || true)"

say "== #822 の Mac での確認（pr822-mac-check.sh） =="
say "日時: $(date '+%Y-%m-%d %H:%M:%S %z')"
if command -v sw_vers >/dev/null 2>&1; then
  say "OS: macOS $(sw_vers -productVersion 2>/dev/null) ($(uname -m))"
else
  say "OS: $(uname -sr) ($(uname -m))"
fi
say "作業ツリー: $HEAD_BRANCH @ $(git rev-parse --short HEAD)"
say "比べる元: $BASE_REF @ $(git rev-parse --short "$BASE_SHA")"
if [ -n "$REMOTE_PR_SHA" ] && [ "$REMOTE_PR_SHA" != "$HEAD_SHA" ]; then
  say "注意: 作業ツリーの HEAD が origin/${PR_BRANCH}（$(git rev-parse --short "$REMOTE_PR_SHA")）と違う。pull したかを確かめる"
fi
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  say "注意: 作業ツリーに commit していない変更がある（テストはその変更込みで流れる）"
  git status --short --untracked-files=no | sed 's/^/    /' | tee -a "$SUMMARY" >/dev/null
fi
say "bash（PATH）: $(command -v bash) $(bash -c 'echo "$BASH_VERSION"')"
if [ "$BASH32" = "1" ]; then
  say "テストに使う bash: /bin/bash $(/bin/bash -c 'echo "$BASH_VERSION"')（--bash32）"
else
  say "テストに使う bash: PATH の bash"
fi
for tool in lockf plutil jq tmux wezterm; do
  p="$(command -v "$tool" 2>/dev/null || true)"
  say "  $tool: ${p:-（無い）}"
done
if command -v wezterm >/dev/null 2>&1; then
  say "  wezterm の版: $(wezterm --version 2>/dev/null | head -1)"
fi
say ""

NEED_LOOK=0

# ---------------------------------------------------------------------------
# 1. wez（#673）
# ---------------------------------------------------------------------------
WEZ_LOG="$OUT/wez.log"

# wez_ok <名前> — 通った確認を書く / wez_ng <名前> <わけ> — 通らなかった確認を書く
wez_ok() { say "  [通った] $1"; }
wez_ng() { say "  [通らない] $1 — $2  ← 見る"; NEED_LOOK=$((NEED_LOOK + 1)); }

mux_pids() { pgrep -f 'wezterm-mux-server' 2>/dev/null | sort; }

# 前と後の mux サーバの pid を比べて、増えた pid を出す
new_mux_pids() { # <前の pid の一覧のファイル>
  mux_pids > "$WORK/mux-after"
  comm -13 "$1" "$WORK/mux-after"
}

# 中身の無いソケットを作る（作ったプロセスはすぐ終わり、ソケットのファイルだけが残る）
make_stale_socket() { # <パス>
  if command -v perl >/dev/null 2>&1; then
    perl -MSocket -MIO::Socket::UNIX -e 'IO::Socket::UNIX->new(Type => SOCK_STREAM, Local => $ARGV[0], Listen => 1) or die "$!\n"' "$1" 2>>"$WEZ_LOG" && [ -S "$1" ] && return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(1)' "$1" 2>>"$WEZ_LOG" && [ -S "$1" ] && return 0
  fi
  return 1
}

# 一時ディレクトリの HOME と、中身の無いソケットで打つ
sbx_run() {
  env -u WEZTERM_PANE -u WEZTERM_CONFIG_FILE -u WEZTERM_CONFIG_DIR \
    -u XDG_RUNTIME_DIR -u XDG_CONFIG_HOME -u XDG_DATA_HOME \
    HOME="$SBX/home" WEZTERM_UNIX_SOCKET="$STALE" "$@"
}

# 中身の無いソケットで打ち、失敗で返ることと、mux サーバが増えないことを見る
check_no_spawn() { # <名前> <コマンド...>
  local name="$1" rc added
  shift
  mux_pids > "$WORK/mux-before"
  printf '\n$ %s\n' "$*" >> "$WEZ_LOG"
  run_with_timeout 30 "$WORK/wez-timeout" sbx_run "$@" >>"$WEZ_LOG" 2>&1
  rc=$?
  sleep 2
  added="$(new_mux_pids "$WORK/mux-before" | tr '\n' ' ')"
  if [ -n "$added" ]; then
    wez_ng "$name" "mux サーバが起動した（pid ${added% }）。止める"
    # shellcheck disable=SC2086 # pid を1つずつ渡す
    kill $added 2>/dev/null
  elif [ "$rc" -eq 0 ]; then
    wez_ng "$name" "中身の無いソケットなのに成功で返った（rc=0）"
  else
    wez_ok "${name}（rc=${rc}、mux サーバは起動していない）"
  fi
}

if [ "$DO_WEZ" = "1" ]; then
  say "== 1. wez（#673） =="
  : > "$WEZ_LOG"
  if ! command -v wezterm >/dev/null 2>&1; then
    wez_ng "wezterm" "PATH に wezterm が無いので確かめられない"
  else
    # 1-a. 本物の WezTerm でのいつもの操作
    if [ -z "${WEZTERM_PANE:-}" ]; then
      say "  [流していない] いつもの操作（分ける・送る・読む・閉じる）: WezTerm のペインの中で流していない（WEZTERM_PANE が無い）"
      NEED_LOOK=$((NEED_LOOK + 1))
    else
      note "wez: いまのペインの下にペインを1つ分けて、文字を送り、読み、閉じる..."
      if "$WEZ" discover >>"$WEZ_LOG" 2>&1; then wez_ok "wez discover"; else wez_ng "wez discover" "rc=$?"; fi
      if "$WEZ" pane list >>"$WEZ_LOG" 2>&1; then wez_ok "wez pane list"; else wez_ng "wez pane list" "rc=$?"; fi
      new_id="$("$WEZ" pane split --bottom --percent 25 2>>"$WEZ_LOG")"
      rc=$?
      if [ "$rc" -eq 0 ] && [[ "$new_id" =~ ^[0-9]+$ ]]; then
        SPLIT_PANE="$new_id"
        wez_ok "wez pane split --bottom --percent 25（新しいペイン ${new_id}）"
        sleep 2
        # 打った文字そのものでなく、実行した結果を探す（O を 0 に置き換えた文字列は、実行しないと出ない）
        if "$WEZ" pane send "$new_id" "echo PR822_WEZ_OK | tr O 0" >>"$WEZ_LOG" 2>&1; then
          wez_ok "wez pane send"
        else
          wez_ng "wez pane send" "rc=$?"
        fi
        got=0
        for _ in 1 2 3 4 5 6 7 8 9 10; do
          shown="$("$WEZ" pane capture "$new_id" --lines 40 2>>"$WEZ_LOG")" || true
          if grep -q 'PR822_WEZ_0K' <<< "$shown"; then got=1; break; fi
          sleep 1
        done
        if [ "$got" = "1" ]; then wez_ok "wez pane capture（送ったコマンドの結果が読めた）"; else wez_ng "wez pane capture" "10秒待っても送ったコマンドの結果が読めない"; fi
        if "$WEZ" pane kill "$new_id" >>"$WEZ_LOG" 2>&1; then
          SPLIT_PANE=""
          wez_ok "wez pane kill"
        else
          wez_ng "wez pane kill" "rc=$?（ペイン $new_id が残っていたら手で閉じる）"
        fi
      else
        wez_ng "wez pane split --bottom --percent 25" "rc=${rc}、出力=[$new_id]"
      fi
    fi

    # 1-b. 中身の無いソケットで mux サーバが起動しないこと
    SBX="$WORK/wez"
    mkdir -p "$SBX/home"
    STALE="$SBX/stale.sock"
    if ! make_stale_socket "$STALE"; then
      wez_ng "中身の無いソケット" "作れない（perl か python3 が要る）"
    else
      check_no_spawn "wezterm cli --no-auto-start list（中身の無いソケット）" wezterm cli --no-auto-start list
      check_no_spawn "wez pane list（中身の無いソケット）" "$WEZ" pane list
      check_no_spawn "wez discover（中身の無いソケット）" "$WEZ" discover
      check_no_spawn "wez pane kill 999999（中身の無いソケット）" "$WEZ" pane kill 999999
      if [ "$WEZ_CONTRAST" = "1" ]; then
        mux_pids > "$WORK/mux-before"
        printf '\n$ wezterm cli list（--no-auto-start なし、比べるため）\n' >> "$WEZ_LOG"
        run_with_timeout 30 "$WORK/wez-timeout" sbx_run wezterm cli list >>"$WEZ_LOG" 2>&1
        rc=$?
        sleep 3
        added="$(new_mux_pids "$WORK/mux-before" | tr '\n' ' ')"
        if [ -n "$added" ]; then
          # shellcheck disable=SC2086 # pid を1つずつ渡す
          kill $added 2>/dev/null
          sleep 2
          # shellcheck disable=SC2086
          kill -KILL $added 2>/dev/null
          say "  [参考] --no-auto-start なしでは mux サーバが起動した（pid ${added% }、止めた）。#673 の不具合をこの wezterm で再現し、付けると起動しないことを確かめた"
        else
          say "  [参考] --no-auto-start なしでも mux サーバは起動しなかった（rc=${rc}）。この試し方では #673 の不具合の条件に当たっていない。付けて壊れていないことは確かめた"
        fi
      fi
    fi
  fi
  say "  記録: $WEZ_LOG"
  say ""
fi

# ---------------------------------------------------------------------------
# 2. テスト
# ---------------------------------------------------------------------------
PASS_RE='^[[:space:]]*(PASS|ok)(:|[[:space:]]|\[|\()'
FAIL_RE='^[[:space:]]*FAIL(:|[[:space:]]|\[|\()'

count_re() { # <ファイル> <正規表現>
  local n
  n="$(grep -cE "$2" "$1" 2>/dev/null)" || true
  printf '%s' "${n:-0}"
}

# 通った数と落ちた数を「通 落」で出す。1件ずつの行が無いテストは、終わりの集計の行（PASS=N FAIL=M か N passed, M failed）を読む
count_pass_fail() { # <ファイル>
  local p f line
  p="$(count_re "$1" "$PASS_RE")"; f="$(count_re "$1" "$FAIL_RE")"
  if [ "$p" -eq 0 ] && [ "$f" -eq 0 ]; then
    line="$(grep -oE 'PASS=[0-9]+ FAIL=[0-9]+' "$1" 2>/dev/null | tail -1)"
    if [ -n "$line" ]; then
      p="${line#PASS=}"; p="${p%% *}"; f="${line##*FAIL=}"
    else
      line="$(grep -oE '[0-9]+ passed, [0-9]+ failed' "$1" 2>/dev/null | tail -1)"
      if [ -n "$line" ]; then
        p="${line%% *}"; f="${line#*, }"; f="${f%% *}"
      fi
    fi
  fi
  printf '%s %s' "$p" "$f"
}

# 失敗の行から、走るたびに変わる部分（want/got の中身、一時ディレクトリのパス）を落として、比べる鍵にする
fail_keys() { # <ファイル>
  grep -E "$FAIL_RE" "$1" 2>/dev/null \
    | sed -E 's/[[:space:]]+\((want|missing|unexpected|got|expected)(=|\[| ).*$//; s#(/private)?/(var/folders|tmp)/[^ ]*#<tmp>#g; s/^[[:space:]]+//' \
    | sort -u
}

# テスト1本を、きれいな環境と一時ディレクトリの HOME で流す（run_with_timeout から呼ぶ）
_test_exec() { # <ツリー> <相対パス> <HOME>
  cd "$1" || exit 98
  unset TMUX TMUX_PANE WEZTERM_PANE WEZTERM_UNIX_SOCKET WEZTERM_EXECUTABLE WEZTERM_EXECUTABLE_DIR \
    WEZTERM_CONFIG_FILE WEZTERM_CONFIG_DIR CODEX_THREAD_ID CLAUDECODE CLAUDE_CODE_ENTRYPOINT CLAUDE_PROJECT_DIR \
    XDG_RUNTIME_DIR XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME XDG_CACHE_HOME GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  local v
  for v in $(compgen -e | grep -E '^(OE_|SO_|WEZ_)'); do unset "$v"; done
  export HOME="$3"
  export GIT_AUTHOR_NAME="pr822-check" GIT_AUTHOR_EMAIL="pr822-check@example.invalid"
  export GIT_COMMITTER_NAME="pr822-check" GIT_COMMITTER_EMAIL="pr822-check@example.invalid"
  if [ "$BASH32" = "1" ]; then
    export PATH="$WORK/bash32:$PATH"
    exec /bin/bash "$2"
  fi
  exec bash "$2"
}

# run_test <ツリー> <相対パス> <記録のファイル> → 結果の行「rc pass fail 秒 timeout」を記録のファイル.res に書く
run_test() {
  local tree="$1" rel="$2" log="$3" h rc t0 t1 to=0
  h="$(mktemp -d "${TMPDIR:-/tmp}/pr822-home.XXXXXX")"
  rm -f "$log.timeout"
  t0="$(date +%s)"
  run_with_timeout "$TIMEOUT" "$log.timeout" _test_exec "$tree" "$rel" "$h" >"$log" 2>&1 </dev/null
  rc=$?
  t1="$(date +%s)"
  rm -rf "$h"
  [ -f "$log.timeout" ] && to=1
  printf '%s %s %s %s\n' "$rc" "$(count_pass_fail "$log")" "$((t1 - t0))" "$to" > "$log.res"
}

if [ "$DO_TESTS" = "1" ]; then
  say "== 2. テスト（作業ツリーと $BASE_REF の比べ） =="
  if [ "$BASH32" = "1" ]; then
    [ -x /bin/bash ] || die "/bin/bash が無い"
    mkdir -p "$WORK/bash32" && ln -s /bin/bash "$WORK/bash32/bash"
  fi

  BASE_TREE="$WORK/base-tree"
  note "比べる元を一時ディレクトリに取り出す: $BASE_TREE"
  git worktree add -q --detach "$BASE_TREE" "$BASE_SHA" >/dev/null 2>&1 || die "比べる元の worktree を作れない"

  git ls-files -- 'projects/orchestration-engine/tests/test_*.sh' 'projects/wezterm-ai-mode/tests/test_*.sh' 'tests/*test_*.sh' \
    | sort > "$WORK/tests-all"
  if [ "$MAC_ONLY" = "1" ]; then
    : > "$WORK/tests"
    for n in $MAC_ONLY_TESTS; do grep -E "/${n}\.sh$" "$WORK/tests-all" >> "$WORK/tests"; done
  else
    cp "$WORK/tests-all" "$WORK/tests"
  fi
  total="$(grep -c . "$WORK/tests")"
  say "  本数: ${total}（$([ "$MAC_ONLY" = "1" ] && echo "cloud で流せなかった7本だけ" || echo "engine・wez・tests/ の全本")）、1本の上限 ${TIMEOUT} 秒"
  say ""

  i=0
  start_all="$(date +%s)"
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    i=$((i + 1))
    key="$(printf '%s' "$rel" | tr '/' '_')"
    note "[$i/$total] ${rel}（作業ツリー）"
    run_test "$REPO" "$rel" "$OUT/head/$key.log"
    if [ -f "$BASE_TREE/$rel" ]; then
      note "[$i/$total] ${rel}（比べる元）"
      run_test "$BASE_TREE" "$rel" "$OUT/base/$key.log"
    fi
  done < "$WORK/tests"
  end_all="$(date +%s)"

  # 見出しは全角の幅のぶん、空白を手で足してそろえる
  printf '  %s%56s %s%4s %s%4s %s\n' "テスト" "" "元 通/落" "" "今 通/落" "" "判定" | tee -a "$SUMMARY"
  looks=""
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    key="$(printf '%s' "$rel" | tr '/' '_')"
    hl="$OUT/head/$key.log"; bl="$OUT/base/$key.log"
    read -r hrc hp hf hs hto < "$hl.res"
    if [ -f "$bl.res" ]; then
      read -r brc bp bf _ bto < "$bl.res"
      bcol="$bp/$bf"
    else
      brc=""; bp=""; bf=""; bto=0; bcol="（無い）"
    fi
    if [ "$hto" = "1" ]; then
      verdict="時間切れ（${TIMEOUT} 秒）"; mark=1
    elif [ -z "$brc" ]; then
      if [ "$hrc" -eq 0 ] && [ "$hf" -eq 0 ]; then verdict="新しいテスト・通過"; mark=0; else verdict="新しいテスト・失敗"; mark=1; fi
    elif [ "$hrc" -eq 0 ] && [ "$hf" -eq 0 ]; then
      if [ "$hp" -eq 0 ] && grep -qE '^[[:space:]]*SKIP' "$hl"; then verdict="飛ばした（SKIP）"; mark=1; else verdict="通過"; mark=0; fi
    else
      fail_keys "$hl" > "$WORK/hk"; fail_keys "$bl" > "$WORK/bk"
      added="$(comm -23 "$WORK/hk" "$WORK/bk" | grep -c .)" || true
      if [ "${added:-0}" -gt 0 ] || [ "$hf" -gt "$bf" ]; then
        verdict="失敗が増えた"; mark=1
      elif [ "$hf" -gt 0 ]; then
        verdict="前からある失敗（増えていない）"; mark=0
      elif [ "$brc" -ne 0 ] && [ "$bf" -eq 0 ] && [ "$bto" != "1" ]; then
        verdict="前から途中で止まる（rc=${hrc}）"; mark=0
      else
        verdict="途中で止まった（rc=${hrc}）"; mark=1
      fi
    fi
    [ "$mark" = "1" ] && { verdict="$verdict  ← 見る"; NEED_LOOK=$((NEED_LOOK + 1)); looks="$looks $rel"; }
    printf '  %-62s %-12s %-12s %s（%s 秒）\n' "$rel" "$bcol" "$hp/$hf" "$verdict" "$hs" | tee -a "$SUMMARY"
  done < "$WORK/tests"
  say ""
  say "  かかった時間: $(( (end_all - start_all) / 60 )) 分"

  # 見るべきテストは、増えた失敗の行と、記録の終わりを summary に写す
  for rel in $looks; do
    key="$(printf '%s' "$rel" | tr '/' '_')"
    hl="$OUT/head/$key.log"; bl="$OUT/base/$key.log"
    say ""
    say "  --- $rel ---"
    if [ -f "$bl" ]; then
      fail_keys "$hl" > "$WORK/hk"; fail_keys "$bl" > "$WORK/bk"
      if [ -s "$WORK/hk" ]; then
        say "  比べる元に無い失敗:"
        comm -23 "$WORK/hk" "$WORK/bk" | head -20 | sed 's/^/    /' | tee -a "$SUMMARY"
      fi
    fi
    say "  記録の終わり（作業ツリー）:"
    tail -15 "$hl" | sed 's/^/    | /' | tee -a "$SUMMARY"
  done
  say ""
fi

# ---------------------------------------------------------------------------
# まとめ
# ---------------------------------------------------------------------------
say "== まとめ =="
if [ "$NEED_LOOK" -eq 0 ]; then
  say "見るべきもの: なし"
else
  say "見るべきもの: $NEED_LOOK 件（上の「← 見る」）"
fi
say "記録の置き場: $OUT"
note ""
note "summary.txt の中身をそのまま貼って返す: $SUMMARY"
# pbcopy は LANG が UTF-8 でないと Mac Roman として読み、日本語が化けるので、UTF-8 を渡す
if command -v pbcopy >/dev/null 2>&1; then
  if LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 pbcopy < "$SUMMARY"; then
    note "summary.txt の中身をクリップボードに入れた（そのまま貼れる）"
  fi
fi
[ "$NEED_LOOK" -eq 0 ]
