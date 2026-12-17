#!/usr/bin/env bash
set -euo pipefail

# commit-gate.sh — TaskCompleted フック
# タスク完了時に未コミット変更があればエージェントに通知する。
# master/main 上では発火しない。
#
# 届け方（#802）: TaskCompleted で Claude に文を渡せるのは、exit 2 の stderr か
# {"decision":"block","reason":…} だけで、どちらもタスクを閉じさせない。止めずに Claude へ
# 渡す項目は無い（公式 hooks の「TaskCompleted decision control」節。systemMessage は人にだけ見える）。
# 以前の {"user_message":…} は Claude Code の項目ではなく、無視されて届いていなかった。
# そこで、同じタスクの1回目の完了だけを止めて reason を渡し、2回目の完了は通す。
# 止め続けると、WIP のまま閉じたいタスクで抜けられなくなるため。
# どのタスクで止めたかは、セッションとタスクの id ごとに作業ツリーの外へ印を残して覚える
# （作業ツリーに置くと、印そのものが未コミット変更になる）。
# 印の置き場は利用者ごとの ${TMPDIR:-/tmp}/commit-gate-<uid> で、自分が持ち主の本物の
# ディレクトリ（symlink でない）だけを使い、ほかの人が読み書きできない 700 にそろえる。
# 共有の /tmp で、他人が先に作った置き場や symlink を通して別の場所へ書かないためである。

block_once() {
  jq -cn --arg msg "$1" '{decision:"block",reason:$msg}'
  exit 0
}

silent_exit() {
  exit 0
}

# 印の置き場を用意して path を返す。使えないときは 1 を返す。
marker_dir() {
  local base dir
  base="${TMPDIR:-/tmp}"
  dir="${base%/}/commit-gate-$(id -u)"
  mkdir -m 700 "$dir" 2>/dev/null || true
  [[ -d "$dir" && ! -L "$dir" && -O "$dir" ]] || return 1
  chmod 700 "$dir" 2>/dev/null || return 1
  printf '%s' "$dir"
}

# 印のファイルの名前を返す。id に使えない文字は _ に置き換える。
marker_name() {
  local session_id="$1" task_id="$2" key
  key="${session_id:-no-session}__${task_id:-no-task}"
  printf '%s' "${key//[^A-Za-z0-9._-]/_}"
}

main() {
  local input cwd branch dirty file_count file_list msg session_id task_id dir marker

  input="$(cat)"
  cwd="$(jq -r '.cwd // ""' <<< "$input")"
  session_id="$(jq -r '.session_id // ""' <<< "$input")"
  task_id="$(jq -r '.task_id // ""' <<< "$input")"

  if [[ -z "$cwd" || "$cwd" == "null" ]]; then
    silent_exit
  fi

  # git リポジトリ外なら何もしない
  if ! git -C "$cwd" rev-parse --is-inside-work-tree &>/dev/null; then
    silent_exit
  fi

  # ブランチ取得（detached HEAD なら空文字列）
  branch="$(git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null || echo "")"

  # detached HEAD → 対象外
  if [[ -z "$branch" ]]; then
    silent_exit
  fi

  # master/main → 対象外
  case "$branch" in
    main|master) silent_exit ;;
  esac

  # 未コミット変更の検出
  dirty="$(git -C "$cwd" status --porcelain 2>/dev/null || echo "")"

  if [[ -z "$dirty" ]]; then
    silent_exit
  fi

  # 印の置き場を使えないと、次の完了も止めてしまうので、使えないときは止めない
  if ! dir="$(marker_dir)"; then
    silent_exit
  fi
  # 同じタスクで一度止めていれば、今回は通す
  marker="$dir/$(marker_name "$session_id" "$task_id")"
  if [[ -e "$marker" ]]; then
    silent_exit
  fi

  # 変更ファイル一覧（上限10件）。head で途中まで読むと、一覧が大きいときに書き手が
  # SIGPIPE で落ち、pipefail の下でこのフックごと止まるので、入力を最後まで読む sed で取る。
  file_count="$(printf '%s\n' "$dirty" | wc -l | tr -d ' ')"
  file_list="$(printf '%s\n' "$dirty" | sed -n '1,10p')"

  msg="[commit-gate] Task completed with uncommitted changes on branch '${branch}'.

Changed files (${file_count}):
${file_list}"

  if (( file_count > 10 )); then
    msg="${msg}
... and $((file_count - 10)) more"
  fi

  msg="${msg}

This hook keeps a task open once when it is completed with uncommitted changes. Commit these changes, or record a skip reason and mark the task completed again: the second completion of the same task goes through.
Skip-Reason format: Skip-Reason: {WIP / batch with next step / investigation only}"

  # 印は知らせる文を作り終えてから、止める直前に残す。先に残すと、途中で落ちたときに
  # 印だけが残り、知らせないまま次の完了を通してしまう。残せないときは止めない。
  # 同じタスクの完了が並行して届いても止めるのを1回にするため、印は noclobber（set -C）で
  # 排他的に作り、作れた1本だけが止める。bash の noclobber は、ファイルが無いときは O_EXCL で
  # 開くので、先に誰かが作っていれば失敗する（bash 3.2 の redir.c の noclobber_open も同じ）。
  if ! ( set -C; : > "$marker" ) 2>/dev/null; then
    silent_exit
  fi

  block_once "$msg"
}

main
