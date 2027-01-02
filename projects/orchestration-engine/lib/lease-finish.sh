# shellcheck shell=bash
# lease-finish.sh — 作業を終えた委譲子を、機械で検証してから閉じる（#821・oe-lease finish・source 専用）
#
# 閉じてよいかは、下の条件の関数だけが決める。人や AI の「終わったと判断した」は条件に入れない。
# 検証できない（読めない・時間切れ・材料が無い）は「外れた」と同じに止める。検証を飛ばす指定は作らない。
#
# 条件を足すとき: _oe_lf_check_<名前> を書き、_OE_LF_CHECKS に並べる。関数は _oe_lf_set で結果を1つ置く
# （置かずに戻れば「検証できない」のまま残るので、書き忘れは閉じる側に倒れない）。
#
# 前提: lib/lease.sh を先に読み込んでいること。
# 差し替え用の環境変数（テスト用）: OE_LEASE_FINISH_GH（既定 gh）・OE_LEASE_FINISH_GH_TIMEOUT（秒・既定 10）・
#   OE_LEASE_FINISH_EXIT_WAIT（プロセスの終了を待つ秒・既定 10）

_OE_LF_CHECKS="caller grandchildren issue open_pr worktree process"
_OE_LF_PR_LIMIT=500

_oe_lf_set() { LF_STATE="$1"; LF_MSG="$2"; }   # ok / ng / unknown

# _oe_lf_net <command...> — ネットワークを使うコマンドを対象の lease の workspace で動かし、出力を LF_OUT に入れる。
#   時間を超えたら止めて 124。macOS には timeout が無いので、裏で起こして待つ。GH_REPO があると別のリポジトリを読むので外す。
_oe_lf_net() {
  local tmp pid i=0 max rc=0
  LF_OUT=""
  max=$(( ${OE_LEASE_FINISH_GH_TIMEOUT:-10} * 10 ))
  tmp="$(mktemp)" || return 2
  ( cd "$LF_WS" 2>/dev/null || exit 2; unset GH_REPO; export GIT_TERMINAL_PROMPT=0; exec "$@" ) >"$tmp" 2>/dev/null </dev/null &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$max" ]; then
      kill -9 "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
      rm -f "$tmp"; return 124
    fi
    i=$((i + 1)); sleep 0.1
  done
  wait "$pid" || rc=$?
  LF_OUT="$(cat "$tmp")"; rm -f "$tmp"
  return "$rc"
}

_oe_lf_gh() { _oe_lf_net "${OE_LEASE_FINISH_GH:-gh}" "$@"; }

# ラベルの先頭の #N だけを issue の番号と読む。番号が2つ以上に読めるラベル（#12-13・#12・13・#12 #13）は決めない。
# 英字を挟まずに次の数字が来たら2つ目の番号と見る（「#12 retry2」は 12）。
_oe_lf_issue_number() {
  local rest n
  case "$1" in '#'[1-9]*) ;; *) return 1 ;; esac
  rest="${1#\#}"; n="${rest%%[!0-9]*}"; rest="${rest#"$n"}"
  if printf '%s' "$rest" | LC_ALL=C grep -qE '#[0-9]|^[^A-Za-z0-9]*[0-9]'; then return 1; fi
  printf '%s' "$n"
}

# 名前に番号 N が、前後が数字でない形で入っていれば 0
_oe_lf_has_number() { printf '%s' "$1" | grep -qE "(^|[^0-9])${LF_ISSUE}([^0-9]|\$)"; }

# _oe_lf_called_by <pid> — このプロセスの先祖に、その pid がいれば 0
_oe_lf_called_by() {
  local p="$$" i=0
  while [ "$i" -lt 30 ]; do
    p="$(LC_ALL=C "$OE_TPI_PS" -o ppid= -p "$p" 2>/dev/null | tr -d ' ')" || return 1
    case "$p" in ''|0|1|*[!0-9]*) return 1 ;; esac
    [ "$p" != "$1" ] || return 0
    i=$((i + 1))
  done
  return 1
}

# --- 条件 ---
_oe_lf_check_caller() {
  local me mid p i=0 b pid
  [ "$(printf '%s' "$LF_CUR" | jq -r .kind)" = "delegation" ] || { _oe_lf_set ng "委譲の lease ではない"; return; }
  me="$(oe_lease_whoami 2>/dev/null)" || { _oe_lf_set unknown "実行した人の lease を決められない"; return; }
  mid="$(printf '%s' "$me" | jq -r .lease_id)"
  if [ "$(printf '%s' "$me" | jq -r '.lease_state + "/" + .state')" != "open/active" ]; then
    _oe_lf_set ng "実行した人の lease ${mid} が閉じているか、generation が退任している"; return
  fi
  # 環境変数の lease は、別のシェルにも残りうる。その generation のプロセスから実際に呼ばれているかを確かめる。
  b="$(oe_lease_get "$mid" 2>/dev/null | jq -c --argjson g "$(printf '%s' "$me" | jq -r .generation)" '(.generations[] | select(.generation==$g) | .binding) // {}' 2>/dev/null)" || b='{}'
  pid="$(printf '%s' "$b" | jq -r '.pid // ""')"
  if [ "$(oe_tpi_proc_state "$pid" "$(printf '%s' "$b" | jq -r '.started // ""')")" != "alive" ] || ! _oe_lf_called_by "$pid"; then
    _oe_lf_set unknown "lease ${mid} の本人（pid ${pid:-なし}）から実行されたと確かめられない"; return
  fi
  p="$(printf '%s' "$LF_CUR" | jq -r .parent_lease_id)"
  while [ -n "$p" ] && [ "$i" -lt 50 ]; do
    if [ "$p" = "$mid" ]; then _oe_lf_set ok "${mid} が親（または祖先）"; return; fi
    p="$(oe_lease_get "$p" 2>/dev/null | jq -r '.parent_lease_id // ""')" || p=""
    i=$((i + 1))
  done
  _oe_lf_set ng "実行した人の lease ${mid} の子孫ではない"
}

_oe_lf_check_grandchildren() {
  local kids
  kids="$(oe_lease_open_children "$LF_ID")" || { _oe_lf_set unknown "lease の記録を読めない"; return; }
  if [ -z "$kids" ]; then _oe_lf_set ok "開いた孫は無い"
  else _oe_lf_set ng "開いた孫がいる（先に閉じる）: $(printf '%s' "$kids" | tr '\n' ' ')"; fi
}

_oe_lf_check_issue() {
  local st
  LF_ISSUE_URL=""
  [ -n "$LF_ISSUE" ] || { _oe_lf_set unknown "ラベル「${LF_LABEL}」から issue の番号を1つに決められない"; return; }
  _oe_lf_gh issue view "$LF_ISSUE" --json state,url || { _oe_lf_set unknown "issue #${LF_ISSUE} を読めない"; return; }
  # gh issue view は PR の番号にも答えるので、URL で issue だと確かめる
  st="$(printf '%s' "$LF_OUT" | jq -r --arg n "$LF_ISSUE" 'if (.url | endswith("/issues/" + $n)) then .state else "NOT_ISSUE" end' 2>/dev/null)" || st=""
  case "$st" in OPEN|CLOSED) LF_ISSUE_URL="$(printf '%s' "$LF_OUT" | jq -r .url)" ;; esac
  case "$st" in
    CLOSED) _oe_lf_set ok "issue #${LF_ISSUE} は閉じている" ;;
    OPEN)   _oe_lf_set ng "issue #${LF_ISSUE} が開いている" ;;
    *)      _oe_lf_set unknown "#${LF_ISSUE} の状態を issue として読めない" ;;
  esac
}

_oe_lf_check_open_pr() {
  local hit n
  [ -n "$LF_ISSUE" ] || { _oe_lf_set unknown "issue の番号が無いので PR を引けない"; return; }
  _oe_lf_gh pr list --state open --limit "$_OE_LF_PR_LIMIT" --json number,headRefName,closingIssuesReferences \
    || { _oe_lf_set unknown "開いた PR の一覧を読めない"; return; }
  n="$(printf '%s' "$LF_OUT" | jq -er 'if type=="array" and all(.[]; (.headRefName|type)=="string" and (.closingIssuesReferences|type)=="array") then length else error("x") end' 2>/dev/null)" || { _oe_lf_set unknown "開いた PR の一覧を読めない"; return; }
  [ "$n" -lt "$_OE_LF_PR_LIMIT" ] || { _oe_lf_set unknown "開いた PR が多く、全件を見られない"; return; }
  # 番号はリポジトリの中でしか一意でないので、閉じる先は URL で比べる。issue の URL を読めなかったときは番号で比べる（止まる側）。
  hit="$(printf '%s' "$LF_OUT" | jq -r --arg n "$LF_ISSUE" --arg u "$LF_ISSUE_URL" '
    [ .[] | select((.headRefName | test("(^|[^0-9])" + $n + "([^0-9]|$)"))
                   or any(.closingIssuesReferences[];
                          if $u == "" then (.number|tostring) == $n else (.url|ascii_downcase) == ($u|ascii_downcase) end)) | "#\(.number)" ] | join(" ")' 2>/dev/null)" \
    || { _oe_lf_set unknown "開いた PR の一覧を読めない"; return; }
  if [ -z "$hit" ]; then _oe_lf_set ok "issue #${LF_ISSUE} の開いた PR は無い"
  else _oe_lf_set ng "開いた PR がある: ${hit}"; fi
}

# 途中の rebase の状態を持つディレクトリ（無ければ 1）
_oe_lf_rebase_dir() {
  local gd d
  gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || return 1
  for d in "$gd/rebase-merge" "$gd/rebase-apply"; do [ ! -d "$d" ] || { printf '%s' "$d"; return 0; }; done
  return 1
}

# commit していない変更。submodule を無視する設定があっても出す。
_oe_lf_status() { git --no-optional-locks -C "$1" status --porcelain --untracked-files=normal --ignore-submodules=none 2>/dev/null; }

_oe_lf_real() { ( cd "$1" 2>/dev/null && pwd -P ); }
_oe_lf_common_dir() { ( cd "$1" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null || echo /nonexistent)" 2>/dev/null && pwd -P ); }

# いまのリモートにあるブランチの先頭のうち、手元にもある commit を LF_LIVE に置く（1回の検証で1度だけ聞く）。
#   手元の追跡 ref は、リモートで消えたり書き換わったりしても残るので使わない。ls-remote は手元に何も書かない。
_oe_lf_live_refs() {
  local r
  [ -z "$LF_LIVE_DONE" ] || return 0
  LF_LIVE_DONE=1
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    _oe_lf_net git ls-remote --heads "$r" || continue
    LF_LIVE="${LF_LIVE} $(printf '%s\n' "$LF_OUT" | awk 'NF>1 {print $1}' | git -C "$LF_WS" cat-file --batch-check='%(objectname) %(objecttype)' 2>/dev/null \
      | awk '$2=="commit" {print $1}' | tr '\n' ' ')"
  done <<< "$(git -C "$LF_WS" remote 2>/dev/null)"
}

# worktree 1つを見る。残りが無ければ 0、あれば 1、確かめられなければ 2（理由は LF_WHY）
_oe_lf_worktree_clean() {
  local path="$1" out head n
  LF_WHY=""
  [ -d "$path" ] || { LF_WHY="ディレクトリが無い（git worktree prune が要る）"; return 2; }
  # 同じパスに作り直されたディレクトリだと、git は上の階層か別のリポジトリを答える
  if [ "$(_oe_lf_real "$(git -C "$path" rev-parse --show-toplevel 2>/dev/null || echo /nonexistent)")" != "$(_oe_lf_real "$path")" ] \
     || [ "$(_oe_lf_common_dir "$path")" != "$(_oe_lf_common_dir "$LF_WS")" ]; then LF_WHY="登録された worktree ではない"; return 2; fi
  out="$(_oe_lf_status "$path")" || { LF_WHY="git status が失敗した"; return 2; }
  [ -z "$out" ] || { LF_WHY="commit していない変更がある"; return 1; }
  # 途中の rebase は、まだ当てていない commit を HEAD の外に持つ
  if _oe_lf_rebase_dir "$path" >/dev/null; then LF_WHY="rebase が途中である"; return 1; fi
  head="$(git -C "$path" rev-parse --verify HEAD 2>/dev/null)" || { LF_WHY="HEAD を読めない"; return 2; }
  _oe_lf_live_refs
  # shellcheck disable=SC2086  # commit の並びを分けて渡す
  n="$(git -C "$path" rev-list --count HEAD --not $LF_LIVE 2>/dev/null)" || { LF_WHY="commit を数えられない"; return 2; }
  [ "$n" -ne 0 ] || return 0
  # squash でマージしてブランチを消すと、commit はどのリモートのブランチにも残らない。マージ済みの PR に入っていれば届いている。
  if _oe_lf_gh api "repos/{owner}/{repo}/commits/${head}/pulls" \
     && printf '%s' "$LF_OUT" | jq -e 'any(.[]; .merged_at != null)' >/dev/null 2>&1; then return 0; fi
  LF_WHY="いまのリモートのブランチにも、マージ済みの PR にも入っていると確かめられない commit がある（push 済みなら git fetch してからもう一度実行する）"; return 1
}

# issue の worktree を LF_WTS（1行に1つ）に、判定に入れないが知らせるものを LF_WT_OTHER に置く。失敗は 1（理由は LF_WHY）
_oe_lf_worktrees() {
  local list line path="" branch="" first=1 top found=0 d
  LF_WTS=""; LF_WT_OTHER=""; LF_WHY=""
  list="$(git -C "$LF_WS" worktree list --porcelain 2>/dev/null)" && [ -n "$list" ] || { LF_WHY="worktree の一覧を読めない（${LF_WS}）"; return 1; }
  top="$(git -C "$LF_WS" rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ] || { LF_WHY="workspace の worktree を決められない（${LF_WS}）"; return 1; }
  # 空行が1件の終わり。最後の1件のために空行を足す。
  while IFS= read -r line; do
    case "$line" in
      'worktree '*) path="${line#worktree }"; branch="" ;;
      'branch '*)   branch="${line#branch refs/heads/}" ;;
      '')
        [ -n "$path" ] || continue
        [ "$path" != "$top" ] || found=1
        # rebase の途中は detached と出るので、元のブランチの名前を読む
        if [ -z "$branch" ] && d="$(_oe_lf_rebase_dir "$path")"; then branch="$(sed 's,^refs/heads/,,' "$d/head-name" 2>/dev/null)" || branch=""; fi
        # 本体の checkout は、番号の付いたブランチを出しているときだけ見る（番号の無い変更は、どの子のものか決められない）
        if _oe_lf_has_number "$branch" || { [ "$first" -eq 0 ] && { _oe_lf_has_number "${path##*/}" || [ "$path" = "$top" ]; }; }; then
          LF_WTS="${LF_WTS}${path}
"
        elif [ "$first" -eq 1 ]; then
          [ -z "$(_oe_lf_status "$path")" ] || LF_WT_OTHER="${LF_WT_OTHER} ${path##*/}（本体の checkout・変更がある）"
        elif [ -z "$branch" ]; then LF_WT_OTHER="${LF_WT_OTHER} ${path##*/}（detached）"
        fi
        path=""; first=0 ;;
    esac
  done <<< "${list}

"
  [ "$found" -eq 1 ] || { LF_WHY="workspace の worktree が一覧に無い（${LF_WS}）"; return 1; }
}

# issue の worktree の並び・HEAD・変更・rebase の有無を出す（ネットワークを使わない）。検証したときから変わっていないかを見る。
_oe_lf_worktree_snapshot() {
  local p h st
  _oe_lf_worktrees || return 1
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    h="$(git -C "$p" rev-parse --verify HEAD 2>/dev/null)" || h="?"
    st="$(_oe_lf_status "$p")" || st="?"
    printf '%s\n%s\n%s\n%s\n' "$p" "$h" "$st" "$(_oe_lf_rebase_dir "$p" || true)"
  done <<< "$LF_WTS"
}
_oe_lf_worktree_unchanged() { local now; now="$(_oe_lf_worktree_snapshot)" && [ "$now" = "$LF_WT_SNAP" ]; }

_oe_lf_check_worktree() {
  local path seen="" bad="" unk="" other="" rc
  [ -n "$LF_ISSUE" ] || { _oe_lf_set unknown "issue の番号が無いので worktree を引けない"; return; }
  _oe_lf_worktrees || { _oe_lf_set unknown "$LF_WHY"; return; }
  # 見始める前の姿を控える（見ているあいだの変化も、あとの照合で分かる）
  LF_WT_SNAP="$(_oe_lf_worktree_snapshot)" || { _oe_lf_set unknown "worktree の状態を控えられない"; return; }
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    rc=0; _oe_lf_worktree_clean "$path" || rc=$?
    seen="${seen} ${path##*/}"
    case "$rc" in
      0) ;;
      1) bad="${bad} ${path##*/}（${LF_WHY}）" ;;
      *) unk="${unk} ${path##*/}（${LF_WHY}）" ;;
    esac
  done <<< "$LF_WTS"
  [ -z "$LF_WT_OTHER" ] || other="。どの子のものか決められず、判定に入れていない:${LF_WT_OTHER}"
  if [ -n "$bad" ]; then _oe_lf_set ng "残りがある:${bad}${unk}${other}"
  elif [ -n "$unk" ]; then _oe_lf_set unknown "確かめられない:${unk}${other}"
  elif [ -n "$seen" ]; then _oe_lf_set ok "残りは無い:${seen}${other}"
  else _oe_lf_set ok "issue #${LF_ISSUE} の worktree は無い${other}"; fi
}

# プロセスの端末から、いまの tmux server のペインを1つ引く。oe_lease_resolve_pane は拍動の新しさ（既定6時間）が要るので、
# 作業を終えて長く待っている子を引けない。本人かどうかは、引いたあとで oe_tpi_verify_pane が pid と開始時刻で確かめる。
_oe_lf_pane_of_proc() {
  local tty rows hit
  tty="$(LC_ALL=C "$OE_TPI_PS" -o tty= -p "$1" 2>/dev/null | tr -d ' ')" || return 1
  case "$tty" in ''|'?'|'??') return 1 ;; esac
  rows="$("$OE_TPI_TMUX" list-panes -a -F '#{pane_id} #{pane_tty}' 2>/dev/null)" || return 1
  hit="$(printf '%s\n' "$rows" | awk -v t="/dev/${tty#/dev/}" '$2==t {print $1}' | sort -u)"
  [ -n "$hit" ] && [ "$(printf '%s\n' "$hit" | grep -c .)" -eq 1 ] || return 1
  printf '%s' "$hit"
}

_oe_lf_check_process() {
  local comm
  LF_PROC="$(oe_tpi_proc_state "$LF_PID" "$LF_STARTED")"
  case "$LF_PROC" in
    dead)
      # 開始時刻は現地時刻で比べるので、記録したときと TZ が違うと、生きた子が dead に見える。その pid が
      # 無いか、名前の違うプロセスだと読めたときだけ、終わったと決める。
      if _oe_tpi_absent "$LF_PID"; then _oe_lf_set ok "プロセスはもう終わっている（pid ${LF_PID}）"
      elif comm="$(oe_tpi_proc_comm "$LF_PID" 2>/dev/null)" && [ -n "$comm" ] && [ -n "$LF_COMM" ] && [ "$comm" != "$LF_COMM" ]; then
        _oe_lf_set ok "プロセスはもう終わっている（pid ${LF_PID} は別のプロセス ${comm}）"
      else _oe_lf_set unknown "pid ${LF_PID} のプロセスがいて、子とは別だと確かめられない（開始時刻は記録と違う。TZ を確かめる）"; fi ;;
    alive)
      if LF_PANE="$(_oe_lf_pane_of_proc "$LF_PID")" && oe_tpi_verify_pane "$LF_PANE" "$LF_PID" "$LF_STARTED"; then
        _oe_lf_set ok "ペイン ${LF_PANE} の前面にいる（pid ${LF_PID}）"
      else LF_PANE=""; _oe_lf_set unknown "動いている（pid ${LF_PID}）が、いまの tmux server のペインと照らせない"; fi ;;
    *) _oe_lf_set unknown "binding が無いか、生死が分からない" ;;
  esac
}

# --- 検証 ---
# oe_lease_finish_check <lease_id> — 条件ごとに1行出す。rc: 0 すべて通った / 1 lease が無い / 7 閉じている / 10 通らない
oe_lease_finish_check() {
  local c b failed=0 word
  LF_ID="$1"; LF_PANE=""; LF_PROC="unknown"; LF_ISSUE_URL=""; LF_LIVE=""; LF_LIVE_DONE=""; LF_WT_SNAP=""
  # 無いのはファイルが無いときだけ。空や読めない記録は、下で「検証できない」にする
  [ -n "$OE_LEASE_DIR" ] && [ -e "$(_oe_lease_file "$LF_ID")" ] || return 1
  LF_CUR="$(oe_lease_get "$LF_ID" 2>/dev/null)" || LF_CUR=""
  case "$(printf '%s' "$LF_CUR" | jq -r .state 2>/dev/null)" in
    open) ;; closed) return 7 ;;
    *) printf '検証できない\trecord\tlease の記録を読めない\n'; return 10 ;;
  esac
  LF_EPOCH="$(printf '%s' "$LF_CUR" | jq -r .epoch)"
  LF_LABEL="$(printf '%s' "$LF_CUR" | jq -r .label)"
  LF_WS="$(printf '%s' "$LF_CUR" | jq -r .workspace)"
  LF_ISSUE="$(_oe_lf_issue_number "$LF_LABEL")" || LF_ISSUE=""
  # 空や相対のパスで動かすと、実行した人のいるリポジトリを見てしまう
  case "$LF_WS" in /*) ;; *) LF_WS=/nonexistent ;; esac
  b="$(printf '%s' "$LF_CUR" | jq -c '.current_generation as $g | (.generations[] | select(.generation==$g) | .binding) // {}')"
  LF_PID="$(printf '%s' "$b" | jq -r '.pid // ""')"; LF_STARTED="$(printf '%s' "$b" | jq -r '.started // ""')"
  LF_COMM="$(printf '%s' "$b" | jq -r '.comm // ""')"
  for c in $_OE_LF_CHECKS; do
    _oe_lf_set unknown "結果が返らない"
    "_oe_lf_check_${c}" || true
    case "$LF_STATE" in ok) word="通った" ;; ng) word="外れた"; failed=1 ;; *) word="検証できない"; failed=1 ;; esac
    printf '%s\t%s\t%s\n' "$word" "$c" "$LF_MSG"
  done
  [ "$failed" -eq 0 ] || return 10
}

# --- 閉じる ---
# oe_lease_finish <lease_id> — 検証し、すべて通ればペインと lease を閉じる。
#   rc: 0 閉じた / 1 lease が無い・途中で失敗した（lease は開いたまま） / 7 閉じている / 10 条件が通らない（何も変えていない）
oe_lease_finish() {
  local rc=0 kids panes i=0 max
  oe_lease_finish_check "$1" || return $?
  # gh を待つあいだに変わりうるので、閉じ始める前に確かめ直す（実行した人の退任や親の付け替えは、対象の epoch に出ない）
  _oe_lf_check_caller
  [ "$LF_STATE" = "ok" ] || { echo "oe-lease: 検証のあとに親の条件が外れました（${LF_MSG}）。何も閉じていません" >&2; return 10; }
  _oe_lf_worktree_unchanged || { echo "oe-lease: 検証のあいだに worktree が変わりました。何も閉じていません" >&2; return 10; }
  if [ "$LF_PROC" = "alive" ]; then
    if [ "$(oe_lease_get "$LF_ID" | jq -r '"\(.state)/\(.epoch)"')" != "open/${LF_EPOCH}" ]; then
      echo "oe-lease: 検証のあとに lease が書き換わりました。何も閉じていません" >&2; return 10
    fi
    kids="$(oe_lease_open_children "$LF_ID")" || { echo "oe-lease: 孫の有無を確かめ直せません。何も閉じていません" >&2; return 10; }
    [ -z "$kids" ] || { echo "oe-lease: 検証のあとに孫ができました。何も閉じていません" >&2; return 10; }
    # 照合と kill-pane のあいだに何も挟まない（oe-handoff retire と同じ・#577 DJ-9）
    oe_tpi_verify_pane "$LF_PANE" "$LF_PID" "$LF_STARTED" || { echo "oe-lease: ペイン ${LF_PANE} の前面が子のプロセスではありません。何も閉じていません" >&2; return 10; }
    "$OE_TPI_TMUX" kill-pane -t "$LF_PANE" 2>/dev/null || { echo "oe-lease: ペイン ${LF_PANE} を閉じられませんでした。lease は開いたままです" >&2; return 1; }
    panes="$("$OE_TPI_TMUX" list-panes -a -F '#{pane_id}' 2>/dev/null)" && [ -n "$panes" ] \
      || { echo "oe-lease: ペイン ${LF_PANE} が無くなったことを確かめられません。lease は開いたままです" >&2; return 1; }
    if printf '%s\n' "$panes" | grep -qxF -- "$LF_PANE"; then echo "oe-lease: ペイン ${LF_PANE} が残っています。lease は開いたままです" >&2; return 1; fi
    printf 'ペイン %s を閉じた\n' "$LF_PANE"
    max=$(( ${OE_LEASE_FINISH_EXIT_WAIT:-10} * 5 ))
    while [ "$(oe_tpi_proc_state "$LF_PID" "$LF_STARTED")" != "dead" ]; do
      if [ "$i" -ge "$max" ]; then
        echo "oe-lease: プロセスが終わったことを確かめられません（ps -p ${LF_PID} -o pid,lstart,command）。lease は開いたままです" >&2; return 1
      fi
      i=$((i + 1)); sleep 0.2
    done
    # 終わる間際に子が書いたものを見落とさない
    _oe_lf_worktree_unchanged || { echo "oe-lease: 子が終わるまでに worktree が変わりました。lease は開いたままです。残りを片付けてからもう一度実行してください" >&2; return 1; }
  fi
  oe_lease_close "$LF_ID" finished "$LF_EPOCH" || rc=$?
  case "$rc" in
    0) printf 'lease %s（%s）を閉じた\n' "$LF_ID" "$LF_LABEL"; return 0 ;;
    1) return 7 ;;
    *) echo "oe-lease: 閉じる直前の確認が外れました（rc=${rc}）。lease は開いたままです。もう一度実行すると検証からやり直します" >&2; return 1 ;;
  esac
}
