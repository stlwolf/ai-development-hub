# shellcheck shell=bash
# tmux-era.sh — いまの tmux サーバの起動時刻で、活動ログの記録を時代に分ける（source 専用・#485・#506・#508）
#
# tmux のペイン番号（%N）は、サーバを起動し直すと %0 から振り直される。同じサーバの中では使い回されない。
# 一方で oe-events.jsonl は消されずに溜まり、message_sent などの記録はペイン番号だけを持つ。番号だけで照らすと、
# 前のサーバの %3 といまの %3（別のペイン）が1つに混ざる。記録には必ず ts があるので、いまのサーバの起動時刻
# より前の記録を「前の時代」として分ける。書く側に項目を足さないので、すでにある記録にも効く。
#
# 起動時刻は、ペインの一覧（tmux list-panes -a）と同じサーバに尋ねる。引けないとき（tmux が無い・サーバに
# つながらない・数字でない）は空を返し、使う側はすべてをいまの時代として扱う（この lib が入る前と同じ動き）。
#
# 分けられないもの: tmux サーバを2つ同時に動かしているときの、もう一方のサーバの記録。

# oe_tmux_server_start_epoch — いまの tmux サーバの起動時刻（epoch 秒）を出す。引けなければ何も出さない。常に 0。
oe_tmux_server_start_epoch() {
  local e=""
  command -v tmux >/dev/null 2>&1 || return 0
  e="$(tmux display-message -p '#{start_time}' 2>/dev/null)" || return 0
  [[ "$e" =~ ^[1-9][0-9]{8,10}$ ]] || return 0
  printf '%s' "$e"
}

# oe_tmux_era_ts — 起動時刻を、活動ログの ts と同じ形（YYYY-MM-DDTHH:MM:SS+00:00・lib/event-bus.sh の oe_event_emit）で
#   出す。引けなければ何も出さない。常に 0。文字列の比較で前後が決まる。
oe_tmux_era_ts() {
  local e
  e="$(oe_tmux_server_start_epoch)"
  [[ -n "$e" ]] || return 0
  jq -nr --argjson e "$e" '$e | todate | sub("Z$"; "+00:00")' 2>/dev/null || return 0
}

# OE_JQ_ERA_DEF — 読む側の jq に足す述語。`--arg era "$(oe_tmux_era_ts)"` と組で使う。
#   oe_cur_era: いまの時代の記録か。起動時刻が空か、ts が文字列でない記録は、いまの時代として扱う（黙って落とさない）。
#   サーバの起動と同じ秒の記録は、いまの時代に入れる。
# shellcheck disable=SC2016,SC2034  # jq の変数なので展開しない・使うのは source した側
OE_JQ_ERA_DEF='def oe_cur_era: ($era == "") or ((.ts? // null) | if type == "string" then . >= $era else true end);'
