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

block_once() {
  jq -cn --arg msg "$1" '{decision:"block",reason:$msg}'
  exit 0
}

silent_exit() {
  exit 0
}

# 印のファイルの path を返す。id に使えない文字は _ に置き換える。
marker_path() {
  local session_id="$1" task_id="$2" key
  key="${session_id:-no-session}__${task_id:-no-task}"
  key="${key//[^A-Za-z0-9._-]/_}"
  printf '%s/commit-gate/%s' "${TMPDIR:-/tmp}" "$key"
}

main() {
  local input cwd branch dirty file_count file_list msg session_id task_id marker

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

  # 同じタスクで一度止めていれば、今回は通す
  marker="$(marker_path "$session_id" "$task_id")"
  if [[ -e "$marker" ]]; then
    silent_exit
  fi
  # 印を残せないと次の完了も止めてしまうので、残せないときは止めない
  if ! { mkdir -p "${marker%/*}" && : > "$marker"; } 2>/dev/null; then
    silent_exit
  fi

  # 変更ファイル一覧（上限10件）
  file_count="$(echo "$dirty" | wc -l | tr -d ' ')"
  file_list="$(echo "$dirty" | head -10)"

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

  block_once "$msg"
}

main
