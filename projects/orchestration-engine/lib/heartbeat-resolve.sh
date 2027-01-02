# shellcheck shell=bash
# heartbeat-resolve.sh — heartbeat の sidecar からペインと session_id を引く規則を1つにまとめる（#577 PR-1・source 専用）
#
# #577 の N6。いまは読む側がそれぞれに絞り方を持っている（lib/handoff-state.sh はペインと server の両方、
# oe-tree と oe-threads は server が空でも受け、oe-vitals はペインだけ）。読む側は PR-4 と PR-5 でこの lib へ
# 切り替える。計測のスクリプト scripts/measure-delivery-arrival.py は、#299 の到達率と比べる物差しを変えないために
# 切り替えない（owner の答え Q83）。
#
# 提供する関数:
#   oe_hb_pane_for <server_pid> <max_age_sec> <lease_id> <generation> [<session_id>...]
#       lease の今の generation の候補のペインを1つ選び、"<pane>\t<session_id>" を出す。
#       候補にするのは、server の pid が一致し、鮮度の窓の中にあり（未来の拍動は外す）、
#       (a) sidecar の lease_id と generation が一致する、か (b) sidecar の session_id が渡した並びにある、もの。
#       rc: 0 選べた / 1 候補が無い / 3 いちばん新しい候補が同じ時刻で別のペインに分かれた / 2 呼び方の誤り
#       鮮度と未来の判定に使う「いま」は、sidecar を読み終えたあとに取る（#639）。置き場が大きいと走査に数秒かかり、
#       そのあいだに書き直された拍動を、走査の前の時刻と比べて「未来」として外してしまうため。
#   oe_hb_session_for_pane <server_pid> <max_age_sec> <pane>
#       そのペインのいちばん新しい sidecar の session_id を出す。rc は上と同じ。
#   oe_hb_pick_panes <server_pid> <max_age_sec> <now>
#       標準入力の行 "<ts>\t<pane>\t<server_pid>\t<session_id>" から、ペインごとに上と同じ規則で1つ選び、
#       "<pane>\t<session_id>" を出す（同じ時刻で分かれたペインは session_id を "?" にする）。すでに sidecar を
#       読んである読む側（oe-threads）が、ペインごとに置き場を読み直さずに同じ規則を当てるための関数である。
#   oe_hb_snapshot / oe_hb_pick_for_lease <now> <lease_id> <generation> [<session_id>...]
#       oe-vitals --all（#726）が統括の全員を1回の走査で判定するための関数。規則の違いは関数の前の注記にある。
#   oe_hb_rows / oe_hb_session_for_lease <lease_id> <generation>
#       落ちた子の会話の ID の候補を引く（#820・oe-recover の hint と reopen）。ペインでなく会話を引くので、鮮度と server は見ない。
#
# どちらも候補を選ぶための手がかりである。使う前には必ず lib/tmux-pane-identity.sh の oe_tpi_verify_pane で
# ペインのフォアグラウンドのプロセスを binding と照らす（DJ-6）。sidecar は session_id の登録の根拠にしない（DJ-18）。
#
# 置き場: OE_HEARTBEAT_DIR（既定 ~/.claude/state/oe-heartbeat）。now の上書き: OE_HB_NOW_EPOCH（テスト用）。

declare -F _oe_home_usable >/dev/null 2>&1 || _oe_home_usable() { case "${HOME:-}" in /|//) return 1;; /*) return 0;; *) return 1;; esac; }
if   [ -n "${OE_HEARTBEAT_DIR+x}" ]; then :
elif _oe_home_usable; then OE_HEARTBEAT_DIR="${HOME}/.claude/state/oe-heartbeat"
else                       OE_HEARTBEAT_DIR=""
fi

# 1つの sidecar を "<ts>\t<pane>\t<server_pid>\t<lease_id>\t<generation>\t<floor>" に投影する（空は "-"）。読めなければ何も出さない。
# floor は、engine が lease の名前で書く拍動の床（#562 DJ-6）なら "1"、statusLine や hook が session_id の名前で書く
# 通常の sidecar なら "-"。床は lease からペインを引く候補には使うが、ペインから会話の ID を引く逆引きと、
# model / context% の表示には使わない（名前が session_id でないため・Copilot の指摘）。
_oe_hb_project() {
  # 空の値は "-" で埋める。read の区切りのタブは連続すると1つにまとめられるので、空の項目があると列がずれる。
  jq -r 'def v: (. // "" | tostring) | if . == "" then "-" else . end;
         select(type=="object") | [ (.ts|v), (.pane|v), (.server_pid|v), (.lease_id|v), (.generation|v), (if .floor == true then "1" else "-" end) ] | @tsv' "$1" 2>/dev/null
}

# 候補の行（"<ts>\t<pane>\t<sid>"）を標準入力から読み、いちばん新しいものを選ぶ。
_oe_hb_pick() {
  awk -F '\t' '
    { if ($1 > best) { best=$1; pane=$2; sid=$3; tie=0 } else if ($1 == best && $2 != pane) { tie=1 } n++ }
    END { if (n == 0) exit 1; if (tie) exit 3; printf "%s\t%s", pane, sid }'
}

_OE_HB_TAB="$(printf '\t')"

_oe_hb_now() { printf '%s' "${OE_HB_NOW_EPOCH:-$(date +%s)}"; }

oe_hb_pane_for() {
  local spid="${1:-}" maxage="${2:-}" lid="${3:-}" gen="${4:-}"
  [ $# -ge 4 ] || return 2
  shift 4
  case "$maxage" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$spid" ] || return 2
  [ -n "$OE_HEARTBEAT_DIR" ] && [ -d "$OE_HEARTBEAT_DIR" ] || return 1
  command -v jq >/dev/null 2>&1 || return 2
  local now f row ts pane rspid rlid rgen sid s hit cands=""
  for f in "$OE_HEARTBEAT_DIR"/*.json; do
    [ -f "$f" ] || continue
    row="$(_oe_hb_project "$f")" || continue
    [ -n "$row" ] || continue
    IFS="$_OE_HB_TAB" read -r ts pane rspid rlid rgen _rfloor <<EOF
$row
EOF
    # 先頭が 0 の数字（"0999" など）も外す。awk は十進で読むが、呼ぶ側の bash の算術は八進数として読んで失敗する
    # （#639 の実装SO の指摘。前は lib の中の算術がその場で失敗し、呼び出しごと止まっていた）。
    case "$ts" in ''|*[!0-9]*|0?*) continue ;; esac
    [ "$pane" != "-" ] || continue
    [ "$rspid" = "$spid" ] || continue
    sid="$(basename "$f" .json)"
    hit=0
    if [ -n "$lid" ] && [ "$rlid" = "$lid" ] && [ "$rgen" = "$gen" ]; then hit=1; fi
    if [ "$hit" -eq 0 ]; then
      for s in "$@"; do [ "$s" = "$sid" ] && { hit=1; break; }; done
    fi
    [ "$hit" -eq 1 ] || continue
    cands="${cands}${ts}${_OE_HB_TAB}${pane}${_OE_HB_TAB}${sid}
"
  done
  # 「いま」は走査のあとに取り、鮮度の窓と未来の判定をここで当てる（#639。理由は関数の一覧の注記）。
  # 未来の拍動は候補にしない。時計が戻ると、終わった session の拍動が「いちばん新しい」として勝ち続ける。
  # producer と読む側は同じマシンの時計を使うので、ふつうは未来にならない（実装SO の指摘で1分の猶予をやめた）。
  now="$(_oe_hb_now)"
  printf '%s' "$cands" | awk -F '\t' -v now="$now" -v maxage="$maxage" \
    '$1 != "" && ($1 + 0) <= (now + 0) && (now - $1) <= (maxage + 0)' | _oe_hb_pick
}

oe_hb_pick_panes() {
  local spid="${1:-}" maxage="${2:-}" now="${3:-}"
  case "$maxage" in ''|*[!0-9]*) return 2 ;; esac
  case "$now" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$spid" ] || return 2
  # 候補: server の pid が一致し、ペインがあり、鮮度の窓の中にあり、未来でないもの。ペインごとにいちばん新しい
  # ものを採り、同じ時刻で別の session に分かれたら "?" にする（未来の拍動を外す理由は oe_hb_pane_for と同じ）。
  awk -F '\t' -v spid="$spid" -v maxage="$maxage" -v now="$now" '
    $3 != spid || $2 == "" || $2 == "-" { next }
    $1 !~ /^[0-9]+$/ { next }
    ($1 + 0) > (now + 0) { next }
    (now - $1) > (maxage + 0) { next }
    { p = $2
      if (!(p in best) || ($1 + 0) > best[p]) { best[p] = $1 + 0; sid[p] = $4; tie[p] = 0 }
      else if (($1 + 0) == best[p] && $4 != sid[p]) { tie[p] = 1 } }
    END { for (p in best) printf "%s\t%s\n", p, (tie[p] ? "?" : sid[p]) }'
}

oe_hb_session_for_pane() {
  local spid="${1:-}" maxage="${2:-}" want="${3:-}"
  case "$maxage" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$spid" ] && [ -n "$want" ] || return 2
  [ -n "$OE_HEARTBEAT_DIR" ] && [ -d "$OE_HEARTBEAT_DIR" ] || return 1
  command -v jq >/dev/null 2>&1 || return 2
  local f row ts pane rspid rlid rgen rfloor rows="" hit
  for f in "$OE_HEARTBEAT_DIR"/*.json; do
    [ -f "$f" ] || continue
    row="$(_oe_hb_project "$f")" || continue
    [ -n "$row" ] || continue
    IFS="$_OE_HB_TAB" read -r ts pane rspid rlid rgen rfloor <<EOF
$row
EOF
    [ "$pane" = "$want" ] || continue
    [ "$rfloor" != "1" ] || continue   # 床の名前は lease_id で、会話の ID ではない
    rows="${rows}${ts}${_OE_HB_TAB}${pane}${_OE_HB_TAB}${rspid}${_OE_HB_TAB}$(basename "$f" .json)
"
  done
  hit="$(printf '%s' "$rows" | oe_hb_pick_panes "$spid" "$maxage" "$(_oe_hb_now)" | awk -F '\t' -v p="$want" '$1 == p { print $2; exit }')"
  [ -n "$hit" ] || return 1
  [ "$hit" != "?" ] || return 3
  printf '%s' "$hit"
}

# --- 全員を見る走査のための引き方（#726・plan の DJ-1）---
# oe-vitals --all が、統括の全員を1回の走査で判定するために使う。上の oe_hb_pane_for は変えない（oe-threads・lib/lease.sh も使う）。
# 上との違い: server の pid は呼ぶ側の既定の tmux サーバでなく、候補の sidecar が自分で書いた server_pid のうち生きているものを使う。
# sidecar の lease_id と generation が書かれていれば lease と食い違わないものだけを採る。同じ時刻で分かれたかはサーバの pid と
# ペインの組で見る。床の sidecar（floor・文脈の使用量を持たない）は候補にしない。「いま」の時刻は呼ぶ側が sidecar を読み終えたあとに
# 取って渡す（走査のあいだに書き直された sidecar を「未来の拍動」として捨てないため）。
#
# oe_hb_snapshot
#   置き場の sidecar をすべて1回ずつ読み、1行1件で
#   "<ts>\t<pane>\t<server_pid>\t<lease_id>\t<generation>\t<floor>\t<context_pct>\t<session_id>" を出す（空は "-"）。
#   rc: 0 / 1 置き場が無い / 2 jq が無い
oe_hb_snapshot() {
  local f row
  [ -n "$OE_HEARTBEAT_DIR" ] && [ -d "$OE_HEARTBEAT_DIR" ] || return 1
  command -v jq >/dev/null 2>&1 || return 2
  for f in "$OE_HEARTBEAT_DIR"/*.json; do
    [ -f "$f" ] || continue
    row="$(jq -r 'def v: (. // "" | tostring) | if . == "" then "-" else . end;
           select(type=="object") | [ (.ts|v), (.pane|v), (.server_pid|v), (.lease_id|v), (.generation|v),
             (if .floor == true then "1" else "-" end), (.context_pct|v) ] | @tsv' "$f" 2>/dev/null)" || continue
    [ -n "$row" ] || continue
    printf '%s\t%s\n' "$row" "$(basename "$f" .json)"
  done
  return 0
}

# oe_hb_pick_for_lease <now> <lease_id> <generation> [<session_id>...]
#   標準入力（oe_hb_snapshot の出力）から、その lease のいまの generation の拍動を1つ選び、
#   "<ts>\t<context_pct>\t<pane>\t<server_pid>\t<session_id>" を出す。
#   候補: 床でない・ペインがある・<now> より未来でない、かつ (a) sidecar の lease_id と generation が一致する、か
#         (b) sidecar の session_id が渡した並びにあり、sidecar の lease_id と generation が書かれていれば一致する。
#         そのうち server_pid のプロセスが生きているもの。
#   rc: 0 選べた / 1 候補が無い / 3 いちばん新しい候補が同じ時刻でサーバとペインの組の違うものに分かれた
#       / 4 候補はあるが、どの server_pid のプロセスも生きていない / 2 呼び方の誤り
oe_hb_pick_for_lease() {
  local now="${1:-}" lid="${2:-}" gen="${3:-}" cands s alive=" "
  [ $# -ge 3 ] || return 2
  shift 3
  case "$now" in ''|*[!0-9]*) return 2 ;; esac
  [ -n "$lid" ] && [ -n "$gen" ] || return 2
  cands="$(awk -F '\t' -v lid="$lid" -v gen="$gen" -v sids=" $* " -v now="$now" '
    $1 !~ /^[0-9]+$/ { next }
    $6 == "1" { next }
    $2 == "-" { next }
    ($1 + 0) > (now + 0) { next }
    { hit = 0
      if ($4 == lid && $5 == gen) hit = 1
      else if (index(sids, " " $8 " ") > 0 && ($4 == "-" || $4 == lid) && ($5 == "-" || $5 == gen)) hit = 1
      if (hit) print }')"
  [ -n "$cands" ] || return 1
  for s in $(printf '%s\n' "$cands" | cut -f3 | sort -u); do
    case "$s" in ''|-|*[!0-9]*) continue ;; esac
    if kill -0 "$s" 2>/dev/null; then alive="${alive}${s} "; fi
  done
  cands="$(printf '%s\n' "$cands" | awk -F '\t' -v alive="$alive" 'index(alive, " " $3 " ") > 0')"
  [ -n "$cands" ] || return 4
  printf '%s\n' "$cands" | awk -F '\t' '
    { t = $1 + 0; k = $3 "/" $2
      if (!n || t > best) { best = t; pick = $0; key = k; tie = 0 }
      else if (t == best && k != key) { tie = 1 }
      n++ }
    END { if (tie) exit 3; split(pick, a, "\t"); printf "%s\t%s\t%s\t%s\t%s", a[1], a[7], a[2], a[3], a[8] }'
}

# --- 落ちた子の会話の ID の候補（#820） ---
# 拍動の sidecar は、名前が会話の ID で、中に lease の ID と generation を持つ。落ちて止まった拍動を読むので、鮮度の窓も
# server の生死も見ない。引いた ID は候補であって、lease への登録の根拠にはしない（decision #577・登録するのは復帰した本人）。
#
# oe_hb_rows
#   床（floor）でない sidecar を、1行1件で "<lease_id>\t<generation>\t<session_id>\t<pane>\t<server_pid>\t<ts>" で出す（空は "-"）。
#   jq を1回だけ起こして全件を読む（1件ごとに起こすと、約1000件で7秒かかる）。JSON として壊れた sidecar は飛ばす。
#   awk で1件を1行にまとめてから渡す。jq に直接読ませると、改行で終わらないファイルの次の1件まで一緒に読めなくなる。
#   rc: 0 / 1 置き場が無い / 2 jq が無い / 3 読めないファイルがあった（出した行は全件とは限らない）
oe_hb_rows() {
  [ -n "$OE_HEARTBEAT_DIR" ] && [ -d "$OE_HEARTBEAT_DIR" ] || return 1
  command -v jq >/dev/null 2>&1 || return 2
  (
    cd "$OE_HEARTBEAT_DIR" 2>/dev/null || exit 1
    set -- *.json
    [ -e "$1" ] || exit 0
    set -o pipefail
    # shellcheck disable=SC2016  # $0 は awk、$sid は jq の変数
    printf './%s\0' "$@" \
      | xargs -0 awk 'FNR == 1 { if (n++) print ""; printf "%s\t", FILENAME } { printf "%s ", $0 } END { if (n) print "" }' 2>/dev/null \
      | jq -rR '
          def v: (. // "" | tostring) | if . == "" then "-" else . end;
          index("\t") as $i | (.[:$i] | ltrimstr("./") | rtrimstr(".json")) as $sid
          | .[$i + 1:] | fromjson? | select(type == "object" and .floor != true)
          | select($sid | test("^[A-Za-z0-9._-]+$"))
          | [ (.lease_id|v), (.generation|v), $sid, (.pane|v), (.server_pid|v), (.ts|v) ] | @tsv' 2>/dev/null || exit 3
  )
}

# oe_hb_session_for_lease <lease_id> <generation>
#   標準入力（oe_hb_rows の出力）から、その lease のその generation の会話の ID を出す。
#   rc: 0 ちょうど1つ / 1 無い / 3 2つ以上ある（/clear で会話が替わった子など。どれかを選ばない）/ 2 呼び方の誤り
oe_hb_session_for_lease() {
  [ -n "${1:-}" ] && [ -n "${2:-}" ] || return 2
  awk -F '\t' -v l="$1" -v g="$2" '
    $1 == l && $2 == g { n++; sid = $3 }
    END { if (n == 0) exit 1; if (n > 1) exit 3; printf "%s", sid }'
}

# --- 拍動の床（#562 DJ-6・hook と statusLine に依らない書き手） ---
# oe_hb_write_floor <name> <pane> <lease_id> <generation> [<agent>]
#   <name>.json の sidecar を1件書く（名前は lease_id か session_id）。context_pct は 0、model は {} で、読む側が
#   lease_id と generation の一致で候補のペインを選べる最小の形。server_pid は $TMUX から導く（statusLine の
#   書き手と同じ）。書き手は oe-delegate（起こしたとき・lease の名前）と oe-send（子が送るたび・自分の lease の名前）。
#   rc: 0 書いた / 1 書けない（置き場が無い・jq が無い・引数が足りない）。失敗を呼ぶ側に伝えるが、委譲や送信は止めない。
oe_hb_write_floor() {
  local name="${1:-}" pane="${2:-}" lid="${3:-}" gen="${4:-}" agent="${5:-}" dir="$OE_HEARTBEAT_DIR" spid ts tmp
  [ -n "$name" ] && [ -n "$pane" ] && [ -n "$lid" ] && [ -n "$gen" ] || return 1
  case "$name" in *[!A-Za-z0-9._-]*|'') return 1 ;; esac
  case "$gen" in ''|*[!0-9]*) return 1 ;; esac
  [ -n "$dir" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  spid="${TMUX:-}"; spid="${spid#*,}"; spid="${spid%%,*}"
  case "$spid" in ''|*[!0-9]*) spid="" ;; esac
  ts="$(_oe_hb_now)"
  mkdir -p "$dir" 2>/dev/null || return 1
  tmp="$(mktemp "${dir}/.hb.XXXXXX" 2>/dev/null)" || return 1
  if jq -cn --argjson ts "$ts" --arg pane "$pane" --arg spid "$spid" --arg lid "$lid" --argjson gen "$gen" --arg agent "$agent" \
       '{ts:$ts, context_pct:0, pane:$pane, server_pid:$spid, model:{}, lease_id:$lid, generation:$gen, floor:true}
        + (if $agent != "" then {agent:$agent} else {} end)' > "$tmp" 2>/dev/null; then
    mv -f "$tmp" "${dir}/${name}.json" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
  else
    rm -f "$tmp" 2>/dev/null; return 1
  fi
  return 0
}
