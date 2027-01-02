# shellcheck shell=bash
# delegate-send.sh — 親子委譲の 1 行安全送信プリミティブ（source 専用）
#
# tmux send-keys -l は改行をそのまま端末へ流すため、複数行を送ると Claude Code
# プロンプトが途中で送信される。本 lib は「1 行であること」を保証する単一の送信口。
#
# 既存 lib/spawn.sh の oe_spawn_send（wez・claude -p・非対話・envelope 経由）とは
# 別系統。こちらは対話セッションへ tmux send-keys で注入する transport。
# transport を替えるときの参考: #577 の discussion の DJ-10（Claude Code のセッション間の文を送る機能の受け取る側の制御）
# （projects/orchestration-engine/docs/discussions/2026-11-06-discussion-577-record-identity-key.md）。
# bin/oe-send / bin/oe-delegate が使う。将来 bin/oe-report も無改修で乗れるよう独立。
#
# 送信信頼化（Issue #144）: tmux send-keys → Claude Code TUI の取り込みは間欠的に
# 不安定で、自動 Enter が「吸収」され submit されないことがある（dogfood で確認）。
# transport（send-keys -l → sleep → Enter）は据え置き、送信後に「観測ベースの finalize」を
# 後段で走らせ、入力欄に payload が staged のまま残る吸収を after-the-fact で1回だけ回復する。
# finalize は Claude TUI の screen scrape ベースの best-effort・保守的判定で、transport の
# rc を一切変えない。設計経緯は docs/plans/2026-06-09-plan-oe-send-ingestion-rootfix.md。
#
# 活動ログ（#206）: 送信成功時に message_sent を best-effort emit する（永続 append-only・
# read 時 viewer 用）。event-bus.sh は delegate-registry.sh を必要に応じ自前で source する。
# 失敗しても oe_send_line の rc は変えない（emit は常に return 0）。
# shellcheck source=event-bus.sh
# 2>/dev/null は付けない（#322）。消せるのは診断だけで、未定義変数による shell の終了は
# 止められない。実際 oe-send / oe-ack / oe-report は「出力ゼロで rc=1」という最悪の
# 見え方をしていた。|| true は残す — best-effort な degrade は下の declare -F による
# no-op フォールバックとセットで意図された設計である。
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/event-bus.sh" || true
# 宛先のエージェントごとの画面の差（入力欄の行頭の記号・空の入力欄の補完の文・#562 DJ-10）。
# 宛先のエージェントは呼ぶ側が OE_SEND_TARGET_AGENT に入れる（oe-send が lease か registry の agent から引く）。
# 分からないときは claude の値で、今までと同じに動く。
# shellcheck source=agent.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/agent.sh" || true

# --- finalize 内部ヘルパー（source 専用・oe_ 接頭辞でネームスペース汚染を最小化） ---

# _oe_send_prompt_chars — 宛先のエージェントの入力欄の行頭の記号（正規表現の [] の中身）。lib/agent.sh が無ければ ❯。
_oe_send_prompt_chars() {
  if declare -F oe_agent_prompt_chars >/dev/null 2>&1; then oe_agent_prompt_chars "${OE_SEND_TARGET_AGENT:-}"; else printf '%s' '❯'; fi
}

# _oe_send_inputline <capture-text>
#   capture-pane の出力から入力欄行（最下部の入力欄の記号の行）を1行返す。
#   送信済みメッセージの echo も同じ記号で始まるが画面上方に出るため tail -1 が入力欄。
_oe_send_inputline() {
  # 入力欄プロンプトは行頭（先頭空白許容）の記号。行中に現れる記号を誤って読み取らない（Copilot 指摘）。
  # 記号は宛先のエージェントで変わる（claude: ❯ / codex: ›・effort が ultra なら »）。
  printf '%s\n' "$1" | grep "^[[:space:]]*[$(_oe_send_prompt_chars)]" | tail -n 1
}

# _oe_send_has_content <input-line>
#   入力欄行にプレースホルダでない既存内容があれば 0。空 or 補完の文（claude: `Try "..."` / codex:
#   `Ask Codex to do anything`）は 1。plain capture では色が落ちるためプレースホルダ判定はヒューリスティック（best-effort）。
_oe_send_has_content() {
  local line="$1" chars ph nbsp=$'\302\240'
  chars="$(_oe_send_prompt_chars)"
  # Claude Code の空の入力欄は、記号のあとが半角の空白でなく U+00A0 である（#490）。GNU の sed の [[:space:]] は
  # U+00A0 を含まないので、先に半角の空白へ替える（替えないと、空の入力欄を「内容あり」と読んで finalize が働かない）。
  line="${line//$nbsp/ }"
  # 行頭の空白と入力欄の記号を外す（記号は宛先のエージェントの集合のどれか1文字）。
  line="$(printf '%s' "$line" | sed "s/^[[:space:]]*[${chars}]//; s/^[[:space:]]*//; s/[[:space:]]*$//")"
  [[ -n "$line" ]] || return 1
  if declare -F oe_agent_placeholder_re >/dev/null 2>&1; then
    while IFS= read -r ph; do
      [[ -n "$ph" ]] || continue
      [[ "$line" == "$ph"* ]] && return 1   # 空入力時のプレースホルダ候補 → 内容なし扱い
    done < <(oe_agent_placeholder_re "${OE_SEND_TARGET_AGENT:-}")
  else
    case "$line" in 'Try "'*) return 1 ;; esac
  fi
  return 0
}

# _oe_send_screen_state <色つきの capture（capture-pane -p -e）>
#   宛先の Claude Code の画面が、いま1行を受け取れる形かを見分けて、次のどれかを stdout に返す（#486・#490）。
#     empty    入力欄が空（薄い字の候補や補完の文だけのときも空）
#     draft    入力欄に書きかけがある
#     dialog   選択の問い（AskUserQuestion）や許可の確認が開いている
#     unknown  どれとも言えない（❯ が無い・Claude Code でない画面など）
#   見分け方（2.1.356 の画面で確かめた）:
#     - 最後の ❯ の行を見る。過去の発話も ❯ で始まるが、入力欄と選択肢はそれより下に出る。ただし、罫線のすぐ下の ❯ から
#       次の罫線までに出る ❯ は、書きかけの続きの行として読む。
#     - すぐ上が罫線なら入力欄である。中身は、次の罫線までの行から、薄い字（SGR 2）を除いて数える。候補の1文字目は
#       カーソルと重なって反転（SGR 7）だけになるので、すぐあとに薄い字が続く反転の1文字も除く。
#     - 下に「esc to cancel」があるか、罫線の下でない ❯ のあとが番号（`1.`）なら、選択肢である。
#   言い切れる根拠があるときだけ dialog・draft にする。画面の形が変わったときは unknown になり、いままでどおり送る。
_oe_send_screen_state() {
  # 色の指定は次の行へ続くことがあるので、行ごとに切らず awk 1つで画面を通して読む。
  printf '%s\n' "$1" | LC_ALL=C awk -v nbsp=$'\302\240' '
    function trim(s) { gsub(nbsp, " ", s); gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    function sgr(params,   p, n, i) {
      n = split(params, p, ";")
      if (n == 0) { dim = 0; rev = 0 }
      for (i = 1; i <= n; i++) {
        if (p[i] == 38 || p[i] == 48 || p[i] == 58) i += (p[i+1] == 2) ? 4 : 2   # 色の番号（引数の 2 や 7）を読み飛ばす
        else if (p[i] == "" || p[i] == 0) { dim = 0; rev = 0 }
        else if (p[i] == 2) dim = 1
        else if (p[i] == 22) dim = 0
        else if (p[i] == 7) rev = 1
        else if (p[i] == 27) rev = 0
      }
    }
    function add(s) {
      if (s == "") return
      all = all s
      if (dim) { held = ""; return }
      solid = solid held; held = ""
      if (rev) held = s; else solid = solid s
    }
    {
      all = ""; solid = ""; held = ""
      n = split($0, seg, "\033")
      add(seg[1])
      for (k = 2; k <= n; k++) {
        if (match(seg[k], /^\[[0-9;:]*m/)) { sgr(substr(seg[k], 2, RLENGTH - 2)); add(substr(seg[k], RLENGTH + 1)) }
        else if (index(seg[k], "\\") == 1) add(substr(seg[k], 2))   # ハイパーリンク（ESC ]8;…）の終わりのあとの文字
      }
      solid = solid held
      line = trim(all); rule = (index(line, "──────────") == 1)
      if (index(line, "❯") == 1 && !(hit && boxed && !closed)) {   # 入力欄が閉じるまでの ❯ は、書きかけの続きの行
        hit = 1; boxed = above; closed = 0; cancel = 0; more = ""
        body = trim(solid); sub(/^❯/, "", body); body = trim(body)
      } else if (hit) {
        if (rule) closed = 1
        else if (!closed) more = more trim(solid)
        if (index(tolower(line), "esc to cancel") > 0) cancel = 1
      }
      above = rule
    }
    END {
      if (!hit) print "unknown"
      else if (cancel) print "dialog"
      else if (boxed) {
        if (closed) body = body more
        if (body == "") print "empty"; else print "draft"
      }
      else if (body ~ /^[0-9]+\./) print "dialog"
      else print "unknown"
    }'
}

# _oe_send_wait_ready <pane>
#   相手の画面で選択の問い・許可の確認が開いているか、入力欄に書きかけがあるあいだ、間隔を空けて見直す。空いたら 0。
#   上限（OE_SEND_READY_TIMEOUT 秒）まで空かなければ 7 を返し、理由を OE_SEND_HELD_WHY に入れる。呼ぶ側は送らない。
#   開いている問いに文字と Enter を送ると、人が選んでいない答えが確定する（#486）。書きかけに送ると、つながった
#   1つの発話として送信される（#490）。画面を読めないとき・見分けられないときは待たない（いままでどおり送る）。
_oe_send_wait_ready() {
  local pane="$1" interval="${OE_SEND_READY_INTERVAL:-0.5}" timeout="${OE_SEND_READY_TIMEOUT:-10}" max i=0 cap st what
  # 見直す回数 = ceil(timeout/interval)。0 なら待たずに1回だけ見て決める。
  max="$(awk -v t="$timeout" -v i="$interval" 'BEGIN{ if(i+0<=0) i=0.5; n=int((t+0)/(i+0)); if(n*(i+0) < (t+0)) n++; if(n<0) n=0; print n }')" || max=0
  while :; do
    cap="$(tmux capture-pane -p -e -t "$pane" 2>/dev/null)" || return 0
    st="$(_oe_send_screen_state "$cap")" || st=""
    case "$st" in
      dialog) OE_SEND_HELD_WHY="screen_dialog"; what="選択の問いか許可の確認が開いた" ;;
      draft)  OE_SEND_HELD_WHY="screen_draft";  what="入力欄に書きかけがある" ;;
      *)      OE_SEND_HELD_WHY=""; return 0 ;;
    esac
    [[ "$i" -lt "$max" ]] || break
    i=$((i+1))
    sleep "$interval"
  done
  echo "oe_send_line: ${pane} は${what}ままなので、送りませんでした（${timeout} 秒待った・rc=7）" >&2
  return 7
}

# _oe_send_finalize <pane> <payload> <base_proc> <base_staged>
#   自動送信（Enter 発火）後に呼ぶ。入力欄に payload が staged のまま残る Enter 吸収を
#   settle 窓終端まで観測し、なお staged なら Enter を1回だけ再送して回復する。
#   - settle 窓 = 中心安全パラメータ。遅延配送の Enter は窓内に着弾→submitted 判定で撃たない。
#   - 受け手状態に依存する best-effort。二重 submit を「確実に」防ぐとは主張しない（窓 < 遅延の
#     病的負荷下では残存）。原則 0 を返し transport の rc を変えない（誤再送→二重 submit 防止）。
#     例外: 未着候補（suspected miss / stage miss）のときだけ rc=3 を返す。呼び出し側が opt-in
#     （OE_SEND_SIGNAL_MISS=1）のときだけ非0へ昇格する（既定は rc 不変・#154）。
_oe_send_finalize() {
  local pane="$1" payload="$2" base_proc="$3" base_staged="$4"
  local interval="${OE_SEND_FINALIZE_INTERVAL:-0.3}"
  local stable_need="${OE_SEND_FINALIZE_STABLE:-3}"
  local timeout="${OE_SEND_FINALIZE_TIMEOUT:-3}"
  local marker="${OE_SEND_PROC_MARKER:-esc to interrupt}"

  # payload 空（直呼び等）は literal 一致が全マッチになり誤発火するため撃たない。
  [[ -z "$payload" ]] && return 0
  # 送信前から入力欄に内容あり = 元 Enter が既存内容ごと submit し得る（transport レベルの
  # 既存条件で finalize では防げない）。finalize による「追加の」誤 submit を足さないため撃たない。
  [[ "$base_staged" == "1" ]] && return 0

  # ceil(timeout/interval)。floor だと割り切れない時に総待機が TIMEOUT 未満になり安全窓を
  # 満たさない（例 timeout=1/interval=0.3 → 0.9s）。最低 TIMEOUT は待つ（Copilot 指摘）。
  local max_iter
  max_iter="$(awk -v t="$timeout" -v i="$interval" 'BEGIN{ if(i+0<=0) i=0.3; n=int((t+0)/(i+0)); if(n*(i+0) < (t+0)) n++; if(n<1)n=1; print n }')"

  local i cap input proc staged norm prev="" stable=0 saw_staged=0
  for ((i=0; i<max_iter; i++)); do
    cap="$(tmux capture-pane -p -t "$pane" 2>/dev/null)" || return 0  # capture 失敗 = unknown → 撃たない
    input="$(_oe_send_inputline "$cap")"
    if printf '%s\n' "$cap" | tail -n 3 | grep -qF -- "$marker"; then proc=1; else proc=0; fi
    if printf '%s' "$input" | grep -qF -- "$payload"; then staged=1; else staged=0; fi
    [[ "$staged" == "1" ]] && saw_staged=1

    # submit 確証 → 早期 exit（撃たない）: payload が staged 観測後に消えた / 処理が edge で開始
    [[ "$saw_staged" == "1" && "$staged" == "0" ]] && return 0
    [[ "$proc" == "1" && "$base_proc" == "0" ]] && return 0

    # quiescence（入力欄の末尾揮発を正規化して連続不変を数える）。staged_idle は窓終端まで待つ。
    norm="$(printf '%s' "$input" | sed 's/[[:space:]]*$//')"
    if [[ "$norm" == "$prev" ]]; then stable=$((stable+1)); else stable=1; fi
    prev="$norm"
    sleep "$interval"
  done

  # 窓終端の最終判定（再 capture）。終端 capture も stable 連鎖に含める＝終端で入力欄が
  # 変化していたら「終端安定」とみなさない（直前まで stable でも staged_idle 発火しない・Copilot 指摘）。
  cap="$(tmux capture-pane -p -t "$pane" 2>/dev/null)" || return 0
  input="$(_oe_send_inputline "$cap")"
  if printf '%s\n' "$cap" | tail -n 3 | grep -qF -- "$marker"; then proc=1; else proc=0; fi
  if printf '%s' "$input" | grep -qF -- "$payload"; then staged=1; else staged=0; fi
  [[ "$staged" == "1" ]] && saw_staged=1
  norm="$(printf '%s' "$input" | sed 's/[[:space:]]*$//')"
  if [[ "$norm" == "$prev" ]]; then stable=$((stable+1)); else stable=1; fi

  # staged_idle: 窓終端までなお staged・processing でない・baseline idle・終端安定 → 1回撃つ
  if [[ "$staged" == "1" && "$proc" == "0" && "$base_proc" == "0" && "$stable" -ge "$stable_need" ]]; then
    tmux send-keys -t "$pane" Enter
    return 0
  fi
  # stage_miss_suspect: 一度も staged 観測せず、入力欄が空のとき → 未着候補（suspected miss）。warn を出し
  # rc=3（suspected-miss sentinel）を返す。呼び出し側が OE_SEND_SIGNAL_MISS=1 のときだけ非0へ昇格
  # する（既定は rc 不変・#154）。fast submit を未着と誤判定し得るため opt-in（二重 submit 回避）。
  # 入力欄に内容が残る（折返し/省略で payload と完全一致しない）ケースは unknown 扱いで warn しない（Copilot 指摘）。
  if [[ "$saw_staged" == "0" && "$staged" == "0" ]] && ! _oe_send_has_content "$input"; then
    # #224: 既定（signal-miss opt-out）では warn を出さない。suspected-miss は fast-submit の
    # 誤検知を多く含み既定では rc も変えない（no-op）ため、既定パスの warn は純ノイズになる。
    # genuine な失敗シグナルは opt-in（OE_SEND_SIGNAL_MISS=1）側で warn + rc=4（oe_send_line）
    # として残す。state machine（return 3）は不変＝echo だけを opt-in にゲートする。
    if [[ "${OE_SEND_SIGNAL_MISS:-0}" == "1" ]]; then
      echo "oe_send_line: finalize: payload not observed staged or submitted on ${pane} (possible stage miss / fast submit)" >&2
    fi
    return 3
  fi
  # それ以外（base_proc=1・非安定・折返し等）= unknown → 撃たない
  return 0
}

# _oe_send_nonce
#   この送信に一意な相関 ID（ULID・Crockford base32 26 桁）を stdout へ返す。#299 P1。
#   payload 末尾のタグとして受け手へ渡り、受け手側の UserPromptSubmit hook が同じ ID で
#   prompt_received を撃つ。送信と受領を1対1で突き合わせるための鍵である。
#
#   外部コマンドに依存しない（`ulid` / `uuidgen` を要求しない）。時刻 48bit + 乱数 80bit を
#   bash の算術と $RANDOM で組む。厳密な ULID 仕様互換ではなく「一意な 26 桁」で足りる用途。
#   生成に失敗したら空を返す — 呼び出し側は「タグ無しで送る」へ縮退し、受領印が付かないだけで
#   送信自体は落とさない（best-effort）。
_oe_send_nonce() {
  local c="0123456789ABCDEFGHJKMNPQRSTVWXYZ" out="" ms i v
  # epoch ミリ秒。date +%s%3N は BSD date で使えないので秒 + 3 桁乱数で代用する
  # （単調性は要らない。要るのは衝突しないことだけである）。
  ms="$(( $(date +%s) * 1000 + RANDOM % 1000 ))" || return 0
  for ((i = 9; i >= 0; i--)); do
    v=$(( (ms >> (i * 5)) & 31 ))
    out+="${c:$v:1}"
  done
  for ((i = 0; i < 16; i++)); do
    v=$(( RANDOM % 32 ))
    out+="${c:$v:1}"
  done
  # 26 桁に満たなければ壊れた ID を流さず空を返す（黙って短い ID を後段へ渡さない）。
  if [[ ${#out} -ne 26 ]]; then
    echo "oe_send_line: nonce の生成に失敗した（タグ無しで送る）" >&2
    return 0
  fi
  printf '%s' "$out"
}

# oe_send_line <pane_id> <text> [send_enter]
#   <text> に改行（LF / CR）が含まれていれば送信せず非 0 で失敗する（途中送信の根本封じ）。
#   対象ペインが存在しなければ非 0 で失敗する（死んだペインへの無言送信を防ぐ）。
#   send_enter（既定 "1"）が "0" のときは Enter を発火せずテキスト投入のみ（ステージ）。
#   自動送信で宛先が Claude Code なら、送る前に相手の画面が空くのを待つ。選択の問い・許可の確認が開いたままか、
#   入力欄に書きかけが残ったままなら、送らずに 7 を返す（#486・#490。`OE_SEND_READY=0` で待たない）。
#   送信前に受け手が copy-mode なら解除する（copy-mode 吸収による不達の防止・#154）。
#   成功時は tmux send-keys -l でリテラル注入し、既定では続けて Enter を発火する。
#   自動送信時は送信後に観測ベース finalize（Enter 吸収の after-the-fact 回復）を走らせる
#   （`OE_SEND_FINALIZE=0` で無効化可。finalize は既定では rc を変えない best-effort）。
#   `OE_SEND_SIGNAL_MISS=1` のときのみ、finalize が未着候補（suspected miss / stage miss）を観測したら
#   rc=4 を返す（呼び出し側のフォールバック/リトライ用。既定 off は二重 submit 回避のため・#154）。
oe_send_line() {
  local pane="${1:-}"
  local text="${2:-}"
  local send_enter="${3:-1}"

  if [[ -z "$pane" ]]; then
    echo "oe_send_line: pane_id is required" >&2
    return 2
  fi
  # 改行（LF / CR）を含む payload は送信前に拒否する。今回の再設計の根本原因なので
  # 除去ではなく fail-fast にして、呼び出し側に 1 行化を強制する。
  if [[ "$text" == *$'\n'* || "$text" == *$'\r'* ]]; then
    echo "oe_send_line: refusing to send multi-line text (contains newline) to ${pane}" >&2
    return 2
  fi
  # tmux 不在は環境エラー（exit 2）として「ペイン無し (exit 1)」と区別する。
  # これが無いと list-panes の失敗が握りつぶされ「target pane not found」と誤表示する。
  if ! command -v tmux >/dev/null 2>&1; then
    echo "oe_send_line: tmux not found in PATH (required to send to a pane)" >&2
    return 2
  fi
  # 対象ペインの生存確認。list-panes 自体の失敗（サーバ未起動/接続不可）は
  # 「ペイン無し (exit 1)」と区別し、環境エラー (exit 2) で落とす（原因調査のため）。
  local live rc
  live="$(tmux list-panes -a -F '#{pane_id}' 2>&1)"; rc=$?
  if [[ "$rc" -ne 0 ]]; then
    echo "oe_send_line: tmux list-panes failed (rc=${rc}): ${live}" >&2
    return 2
  fi
  if ! printf '%s\n' "$live" | grep -qxF "$pane"; then
    echo "oe_send_line: target pane not found: ${pane}" >&2
    return 1
  fi

  # 相手の画面が空くのを待つ（#486・#490）。Enter を撃たない投入（--no-enter）は、人が画面を見て送るためのもので
  # 答えも発話も確定しないので待たない。Codex の画面は確かめていないので、見分けずにいままでどおり送る。
  # copy-mode の解除より前に置く（capture は copy-mode の中でも元の画面を返すので判定に影響せず、送らないときに
  # 相手のスクロールを動かさない）。
  # shellcheck disable=SC2034  # 呼ぶ側（bin/oe-send）が、送らずに返ったときに delivery_held の理由として読む
  OE_SEND_HELD_WHY=""
  if [[ "$send_enter" != "0" && "${OE_SEND_READY:-1}" != "0" && "${OE_SEND_TARGET_AGENT:-claude}" == "claude" ]]; then
    _oe_send_wait_ready "$pane" || return $?
    # 待つあいだに相手のプロセスが終わってペインがシェルに戻ると、画面は「見分けられない」になり、待ちを抜ける。
    # 呼ぶ側が宛先の本人を確かめてから呼んでいるなら（bin/oe-send の oe_send_recheck）、ここで確かめ直し、
    # 替わっていれば送らずにその終了コードを返す。確かめ方を持たない呼び出し元では何もしない。
    if declare -F oe_send_recheck >/dev/null 2>&1; then
      oe_send_recheck || return $?
    fi
  fi

  # 受け手ペインが copy-mode（trackpad スクロール等で意図せず混入）だと、send-keys -l /
  # Enter がコピーモードのキーテーブルで吸収されプロンプトに届かない（#154 の間欠不達の主因）。
  # 送信前に #{pane_in_mode} を確認し、何らかの mode（主因は copy-mode）のときだけ解除する。
  # baseline capture より前に抜けることで baseline が settled な画面を反映する。
  # in_mode=0 で無条件に -X cancel を撃つと `not in a mode` が出るため、必ず条件付き（#154）。
  local in_mode
  in_mode="$(tmux display-message -p -t "$pane" '#{pane_in_mode}' 2>/dev/null)" || in_mode=""
  if [[ "$in_mode" == "1" ]]; then
    tmux send-keys -t "$pane" -X cancel 2>/dev/null || true
  fi

  # finalize 用の送信前 baseline（自動送信 かつ finalize 有効時のみ）。
  # base_proc: 送信前から処理中か（子がビジー）／ base_staged: 入力欄に既存内容があるか。
  local fin_on=0 base_proc=0 base_staged=0
  if [[ "$send_enter" != "0" && "${OE_SEND_FINALIZE:-1}" != "0" ]]; then
    fin_on=1
    local bcap binput brc bmarker="${OE_SEND_PROC_MARKER:-esc to interrupt}"
    bcap="$(tmux capture-pane -p -t "$pane" 2>/dev/null)"; brc=$?
    if [[ "$brc" -ne 0 ]]; then
      # baseline が取れない＝送信前状態が不明 → finalize 無効化（idle と誤認して撃つのを防ぐ・Copilot 指摘）。
      fin_on=0
    else
      if printf '%s\n' "$bcap" | tail -n 3 | grep -qF -- "$bmarker"; then base_proc=1; fi
      binput="$(_oe_send_inputline "$bcap")"
      if _oe_send_has_content "$binput"; then base_staged=1; fi
    fi
  fi

  # #299 P1: 相関 ID（nonce）を payload 末尾のタグとして載せる。受け手側の UserPromptSubmit
  # hook が同じ ID で prompt_received を撃つので、送信と受領が1対1で突き合う。
  #
  # 自動送信（Enter を撃つ）ときだけ載せる。`--no-enter`（ステージのみ）は message_sent を
  # emit しないため、タグだけ載せると突き合わせ先の無い受領印（dangling）を作ってしまう。
  #
  # 画面へ流す文字列（wire_text）と、ログの preview に残す文字列（text）を分ける。preview は
  # 人が読む面なのでタグを載せない。nonce は delivery_receipt として構造化フィールドに入る。
  local wire_text="$text" nonce=""
  if [[ "$send_enter" != "0" && "${OE_SEND_NONCE:-1}" != "0" ]]; then
    nonce="$(_oe_send_nonce)"
    [[ -n "$nonce" ]] && wire_text="${text} [oe:${nonce}]"
  fi

  # -- で text のオプション誤解釈を防ぐ。-l はリテラル送信。Enter は別途発火（任意）。
  # transport は据え置き（#144: 機構未確定ゆえ送信経路は賭けない）。
  # 呼び出し側が `oe_send_line ... || rc=$?` で受けると関数内 set -e が無効化されるため、
  # transport 失敗（送信中の pane 死など）は errexit に頼らず明示伝播する（silent 化防止・#154 SO 指摘）。
  if ! tmux send-keys -l -t "$pane" -- "$wire_text"; then
    echo "oe_send_line: tmux send-keys (literal) failed on ${pane}" >&2
    return 2
  fi

  if [[ "$send_enter" != "0" ]]; then
    # リテラル送信の直後に Enter を撃つと、Claude Code TUI の paste 検知で Enter が
    # 「paste 内の改行」として吸収され submit されないことがある（dogfood で間欠確認）。
    # 小休止で paste 検知窓を閉じてから Enter を撃つ。OE_SEND_ENTER_DELAY で上書き可。
    sleep "${OE_SEND_ENTER_DELAY:-0.3}"
    if ! tmux send-keys -t "$pane" Enter; then
      echo "oe_send_line: tmux send-keys Enter failed on ${pane}" >&2
      return 2
    fi

    # #336: 活動ログ（#206）への記録を **Enter が成功した直後・finalize の前** に置く。
    #
    # なぜ finalize の前か（dual-write gap）: 旧実装は finalize の**後**に emit していた。finalize は
    # 既定 3 秒ほど画面を観測するので、その間に送り手が死ぬと **submit 済みなのに outstanding
    # record が無い**状態が残り、常駐の照合器（oe-confirm）はそもそも存在しない送信を監視でき
    # なかった。emit を前へ寄せると、この窓が約 3.3 秒（Enter 前の小休止 + finalize）から
    # 「Enter が返ってから追記するまで」へ縮む。
    #
    # なぜ Enter の**前**ではないか: 前に置くと Enter が失敗した送信（rc=2）にも記録が残り、
    # `message_sent` の意味が「submit 済み」から「literal を流した」へ静かに変わる。既存 consumer
    # （`oe-ack` の frontier / `oe-activity` / `oe-undelivered` / `oe-confirm`）はそれを通常の
    # 送信として算入するので、呼び出し側が再送すると二重レコードになる（実装SO codex の指摘）。
    # **契約を変えずに窓だけ縮めるのが正しい位置である。**
    #
    # `send_enter=0`（--no-enter・ステージのみ）では従来どおり emit しない。nonce を載せていない
    # ので突き合わせ先の無い受領印（dangling）を作らないためである。
    #
    # delivery_signal は常に `none`。finalize より前に書くので finalize の観測は載らない。#299 の
    # 実測でこの signal は配送の成否と**逆**を指していた（rc=3 側の 97.6% が到達確認済み）ため、
    # 判定に使う consumer は無い（oe-undelivered は明示的に不使用）。表示していた oe-activity の
    # DELIVERY 列も、#302 でこの値を読むのをやめ、取り込み印（prompt_received）で決めている。
    if declare -F oe_event_message_sent >/dev/null 2>&1; then
      oe_event_message_sent "${TMUX_PANE:-}" "$pane" "$text" "none" "$nonce" || true
    fi
    # 観測ベース finalize（best-effort）。Enter 吸収の after-the-fact 回復。
    # finalize は未着候補（suspected miss / stage miss）で rc=3 を返す。OE_SEND_SIGNAL_MISS=1 のときだけ
    # それを rc=4（suspected non-delivery / stage miss）へ昇格し、呼び出し側のフォールバック/
    # リトライを可能にする（既定は従来どおり rc を変えない・#154）。「confirmed」ではなく「suspected」
    # なのは fast-submit を未着と誤判定し得るため（SO 指摘）。
    if [[ "$fin_on" == "1" ]]; then
      local fin_rc=0
      # finalize は画面を見るので、実際に流した文字列（タグ込み）で照合する。
      _oe_send_finalize "$pane" "$wire_text" "$base_proc" "$base_staged" || fin_rc=$?
      # #336: ここに在った message_sent の emit は注入直後へ移した（上記）。**再度 emit しない。**
      # append-only のイベントバスでは後から書き換えられないので、2 回書くと frontier が二重に
      # 計上する（設計SO cursor の指摘）。finalize は rc だけを返す best-effort のままにする。
      #
      # これに伴い finalize の観測を `delivery_signal` へ焼く経路は消えた（値は常に `none`）。
      # 惜しくはない: #299 の実測でこの観測は配送の成否と**逆**を指していた（最も厳しい突合で
      # rc=3 側は 244/250=97.6% が到達確認・rc=0 側は 162/217=74.7%）。原因は (a) finalize が
      # Enter の後から観測を始める (b) marker が現行 claude の画面に無い (c) 折返した payload が
      # `❯` 行と全文一致しない、の3点。**到達の判定は受け手側の prompt_received を見ること**で、
      # それを送信単位で読むのが `oe-confirm`（#336）である。
      #
      # 据え置く2点（別判断）:
      #   - OE_SEND_SIGNAL_MISS=1 のときの rc=4（呼び出し側のフォールバック）
      #   - finalize の回復状態機械そのもの（staged_idle の Enter 撃ち直し）
      if [[ "$fin_rc" == "3" && "${OE_SEND_SIGNAL_MISS:-0}" == "1" ]]; then
        echo "oe_send_line: signaling suspected non-delivery (stage miss) on ${pane} (rc=4; OE_SEND_SIGNAL_MISS=1)" >&2
        return 4
      fi
    else
      # #336: finalize 無効時の emit も注入直後へ移した（上記）。ここでは何もしない。
      :
    fi
  fi
}
