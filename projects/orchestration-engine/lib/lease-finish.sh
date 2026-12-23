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
# 差し替えの口（テスト用）: OE_LEASE_FINISH_GH（既定 gh）・OE_LEASE_FINISH_GH_TIMEOUT（秒・既定 10）・
#   OE_LEASE_FINISH_EXIT_WAIT（プロセスの終了を待つ秒・既定 10）

_OE_LF_CHECKS="caller grandchildren issue open_pr worktree process"
_OE_LF_PR_LIMIT=500

_oe_lf_set() { LF_STATE="$1"; LF_MSG="$2"; }   # ok / ng / unknown

# _oe_lf_gh <args...> — 対象の lease の workspace で gh を動かし、出力を LF_OUT に入れる。時間を超えたら止めて 124。
#   macOS には timeout が無いので、裏で起こして待つ。GH_REPO があると別のリポジトリを読むので外す。
_oe_lf_gh() {
  local tmp pid i=0 max rc=0
  LF_OUT=""
  max=$(( ${OE_LEASE_FINISH_GH_TIMEOUT:-10} * 10 ))
  tmp="$(mktemp)" || return 2
  ( cd "$LF_WS" 2>/dev/null || exit 2; unset GH_REPO; exec "${OE_LEASE_FINISH_GH:-gh}" "$@" ) >"$tmp" 2>/dev/null </dev/null &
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

# --- 条件 ---
_oe_lf_check_caller() {
  local me mid p i=0
  [ "$(printf '%s' "$LF_CUR" | jq -r .kind)" = "delegation" ] || { _oe_lf_set ng "委譲の lease ではない"; return; }
  me="$(oe_lease_whoami 2>/dev/null)" || { _oe_lf_set unknown "打った人の lease を決められない"; return; }
  mid="$(printf '%s' "$me" | jq -r .lease_id)"
  if [ "$(printf '%s' "$me" | jq -r '.lease_state + "/" + .state')" != "open/active" ]; then
    _oe_lf_set ng "打った人の lease ${mid} が閉じているか、generation が退任している"; return
  fi
  p="$(printf '%s' "$LF_CUR" | jq -r .parent_lease_id)"
  while [ -n "$p" ] && [ "$i" -lt 50 ]; do
    if [ "$p" = "$mid" ]; then _oe_lf_set ok "${mid} が親（または祖先）"; return; fi
    p="$(oe_lease_get "$p" 2>/dev/null | jq -r '.parent_lease_id // ""')" || p=""
    i=$((i + 1))
  done
  _oe_lf_set ng "打った人の lease ${mid} の子孫ではない"
}

_oe_lf_check_grandchildren() {
  local kids
  kids="$(oe_lease_open_children "$LF_ID")" || { _oe_lf_set unknown "lease の記録を読めない"; return; }
  if [ -z "$kids" ]; then _oe_lf_set ok "開いた孫は無い"
  else _oe_lf_set ng "開いた孫がいる（先に閉じる）: $(printf '%s' "$kids" | tr '\n' ' ')"; fi
}

_oe_lf_check_issue() {
  local st
  [ -n "$LF_ISSUE" ] || { _oe_lf_set unknown "ラベル「${LF_LABEL}」から issue の番号を1つに決められない"; return; }
  _oe_lf_gh issue view "$LF_ISSUE" --json state,url || { _oe_lf_set unknown "issue #${LF_ISSUE} を読めない"; return; }
  # gh issue view は PR の番号にも答えるので、URL で issue だと確かめる
  st="$(printf '%s' "$LF_OUT" | jq -r --arg n "$LF_ISSUE" 'if (.url | endswith("/issues/" + $n)) then .state else "NOT_ISSUE" end' 2>/dev/null)" || st=""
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
  hit="$(printf '%s' "$LF_OUT" | jq -r --arg n "$LF_ISSUE" '
    [ .[] | select((.headRefName | test("(^|[^0-9])" + $n + "([^0-9]|$)"))
                   or any(.closingIssuesReferences[]; (.number|tostring) == $n)) | "#\(.number)" ] | join(" ")' 2>/dev/null)" \
    || { _oe_lf_set unknown "開いた PR の一覧を読めない"; return; }
  if [ -z "$hit" ]; then _oe_lf_set ok "issue #${LF_ISSUE} の開いた PR は無い"
  else _oe_lf_set ng "開いた PR がある: ${hit}"; fi
}

# worktree 1つを見る。残りが無ければ 0、あれば 1、確かめられなければ 2（理由は LF_WHY）
_oe_lf_worktree_clean() {
  local path="$1" out head n
  LF_WHY=""
  [ -d "$path" ] || { LF_WHY="ディレクトリが無い（git worktree prune が要る）"; return 2; }
  out="$(git --no-optional-locks -C "$path" status --porcelain --untracked-files=normal 2>/dev/null)" || { LF_WHY="git status が失敗した"; return 2; }
  [ -z "$out" ] || { LF_WHY="commit していない変更がある"; return 1; }
  head="$(git -C "$path" rev-parse --verify HEAD 2>/dev/null)" || { LF_WHY="HEAD を読めない"; return 2; }
  n="$(git -C "$path" rev-list --count HEAD --not --remotes 2>/dev/null)" || { LF_WHY="commit を数えられない"; return 2; }
  [ "$n" -ne 0 ] || return 0
  # squash でマージしてブランチを消すと、commit はどのリモートのブランチにも残らない。マージ済みの PR に入っていれば届いている。
  if _oe_lf_gh api "repos/{owner}/{repo}/commits/${head}/pulls" \
     && printf '%s' "$LF_OUT" | jq -e 'any(.[]; .merged_at != null)' >/dev/null 2>&1; then return 0; fi
  LF_WHY="push もマージもされたと確かめられない commit が ${n} 件ある"; return 1
}

_oe_lf_check_worktree() {
  local list line path="" branch="" first=1 top found=0 seen="" bad="" unk="" other="" rc
  [ -n "$LF_ISSUE" ] || { _oe_lf_set unknown "issue の番号が無いので worktree を引けない"; return; }
  list="$(git -C "$LF_WS" worktree list --porcelain 2>/dev/null)" && [ -n "$list" ] || { _oe_lf_set unknown "worktree の一覧を読めない（${LF_WS}）"; return; }
  top="$(git -C "$LF_WS" rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ] || { _oe_lf_set unknown "workspace の worktree を決められない（${LF_WS}）"; return; }
  # 空行が1件の終わり。最後の1件のために空行を足す。
  while IFS= read -r line; do
    case "$line" in
      'worktree '*) path="${line#worktree }"; branch="" ;;
      'branch '*)   branch="${line#branch refs/heads/}" ;;
      '')
        [ -n "$path" ] || continue
        [ "$path" != "$top" ] || found=1
        # 本体の checkout は、番号の付いたブランチを出しているときだけ見る（番号の無い変更は、どの子のものか決められない）
        if _oe_lf_has_number "$branch" || { [ "$first" -eq 0 ] && { _oe_lf_has_number "${path##*/}" || [ "$path" = "$top" ]; }; }; then
          rc=0; _oe_lf_worktree_clean "$path" || rc=$?
          seen="${seen} ${path##*/}"
          case "$rc" in
            0) ;;
            1) bad="${bad} ${path##*/}（${LF_WHY}）" ;;
            *) unk="${unk} ${path##*/}（${LF_WHY}）" ;;
          esac
        elif [ "$first" -eq 1 ]; then
          [ -z "$(git --no-optional-locks -C "$path" status --porcelain 2>/dev/null)" ] || other="${other} ${path##*/}（本体の checkout・変更がある）"
        elif [ -z "$branch" ]; then other="${other} ${path##*/}（detached）"
        fi
        path=""; first=0 ;;
    esac
  done <<< "${list}

"
  [ "$found" -eq 1 ] || { _oe_lf_set unknown "workspace の worktree が一覧に無い（${LF_WS}）"; return; }
  [ -z "$other" ] || other="。どの子のものか決められず、判定に入れていない:${other}"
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
  LF_PROC="$(oe_tpi_proc_state "$LF_PID" "$LF_STARTED")"
  case "$LF_PROC" in
    dead)
      # 開始時刻は現地時刻で比べるので、記録したときと TZ が違うと、生きた子が dead に見える。同じ pid に同じ名前の
      # プロセスがいれば、終わったとは決めない。
      if [ "$(oe_tpi_proc_comm "$LF_PID" 2>/dev/null)" = "$LF_COMM" ]; then _oe_lf_set unknown "pid ${LF_PID} に同じ名前のプロセスがいるが、開始時刻が記録と違う（TZ を確かめる）"
      else _oe_lf_set ok "プロセスはもう終わっている（pid ${LF_PID}）"; fi ;;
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
  LF_ID="$1"; LF_PANE=""; LF_PROC="unknown"
  LF_CUR="$(oe_lease_get "$LF_ID" 2>/dev/null)" && [ -n "$LF_CUR" ] || return 1
  case "$(printf '%s' "$LF_CUR" | jq -r .state 2>/dev/null)" in
    open) ;; closed) return 7 ;;
    *) printf '検証できない\trecord\tlease の記録を読めない\n'; return 10 ;;
  esac
  LF_EPOCH="$(printf '%s' "$LF_CUR" | jq -r .epoch)"
  LF_LABEL="$(printf '%s' "$LF_CUR" | jq -r .label)"
  LF_WS="$(printf '%s' "$LF_CUR" | jq -r .workspace)"
  LF_ISSUE="$(_oe_lf_issue_number "$LF_LABEL")" || LF_ISSUE=""
  # 空や相対のパスで動かすと、打った人のいるリポジトリを見てしまう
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
  # gh を待つあいだに変わりうるので、閉じ始める前に確かめ直す（打った人の退任や親の付け替えは、対象の epoch に出ない）
  _oe_lf_check_caller
  [ "$LF_STATE" = "ok" ] || { echo "oe-lease: 検証のあとに親の条件が外れました（${LF_MSG}）。何も閉じていません" >&2; return 10; }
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
  fi
  oe_lease_close "$LF_ID" finished "$LF_EPOCH" || rc=$?
  case "$rc" in
    0) printf 'lease %s（%s）を閉じた\n' "$LF_ID" "$LF_LABEL"; return 0 ;;
    1) return 7 ;;
    *) echo "oe-lease: 閉じる直前の確かめが外れました（rc=${rc}）。lease は開いたままです。もう一度打つと検証からやり直します" >&2; return 1 ;;
  esac
}
