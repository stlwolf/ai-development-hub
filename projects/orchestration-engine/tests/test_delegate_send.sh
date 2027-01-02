#!/usr/bin/env bash
# test_delegate_send.sh — oe_send_line の単体テスト
#
# 改行拒否・pane 検証・list-panes 失敗の環境エラー区別・Enter 発火/--no-enter を
# tmux 関数モックで自動検証する（Issue #142 / Copilot 指摘）。実 tmux サーバ不要。
#
# Issue #144: 観測ベース finalize（Enter 吸収の after-the-fact 回復）の分岐を、
# capture-pane を時系列モック化して発火/不発火・warn で検証する。
# 注: lib は capture を `$(tmux capture-pane)` のサブシェルで読むため、モックの capture
# インデックス/呼び出し数は「ファイル」で持つ（サブシェルの変数代入は親に伝播しないため）。
# 注: mock は tmux 発行と finalize 分岐を見るだけ。実 submit・実 race・二重 submit 不在・
# scrape 領域×レイアウト整合は原理的にユニット検証不能＝dogfood 専管。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="${SCRIPT_DIR}/../lib/delegate-send.sh"

export OE_SEND_ENTER_DELAY=0   # テスト高速化（Enter 前の小休止を 0 に）
export OE_EVENT_LOG=0          # 活動ログ（#206）emit を無効化（本テストは transport が対象）

# --- サブシェル越しに持つ状態（capture の連続返却とコール数） ---
CAP_IDXFILE="$(mktemp)";   echo 0 > "$CAP_IDXFILE"
CAP_CALLSFILE="$(mktemp)"; echo 0 > "$CAP_CALLSFILE"
ERRFILE="$(mktemp)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -f "$CAP_IDXFILE" "$CAP_CALLSFILE" "$ERRFILE" "${READY_CALLSFILE:-}"; oe_test_exit' EXIT

# --- モック tmux: list-panes は MOCK_LIVE_PANES、send-keys は MOCK_SENDKEYS_LOG に記録 ---
# capture-pane は MOCK_CAP_SEQ（配列・各要素が1画面分）を順に返し、尽きたら最後を反復。
# インデックス/コール数はファイル（CAP_IDXFILE/CAP_CALLSFILE）に持つ＝サブシェル越しでも進む。
# 送る前に画面が空くのを待つ capture（色つきの `-e`・#486・#490）は、finalize の capture と別に数える。
# MOCK_READY_SEQ があればそれを順に返し、無ければ MOCK_CAP_SEQ のいまの画面を返す（番号は進めない）。
MOCK_LIVE_PANES="%5 %7"
MOCK_SENDKEYS_LOG=""
MOCK_CAP_SEQ=()
MOCK_READY_SEQ=()
READY_CALLSFILE="$(mktemp)"; echo 0 > "$READY_CALLSFILE"
tmux() {
  case "${1:-} ${2:-}" in
    "list-panes -a"|"list-panes"*)
      if [[ -n "${MOCK_TMUX_FAIL:-}" ]]; then echo "no server running on socket" >&2; return 1; fi
      # shellcheck disable=SC2086
      printf '%s\n' $MOCK_LIVE_PANES ;;
    "capture-pane"*)
      if [[ " $* " == *" -e "* ]]; then
        local r; r="$(cat "$READY_CALLSFILE")"; echo $((r+1)) > "$READY_CALLSFILE"
        if [[ "${MOCK_CAP_FAIL:-}" == "1" ]]; then return 1; fi
        local m="${#MOCK_READY_SEQ[@]}"
        if [[ "$m" -gt 0 ]]; then
          [[ "$r" -ge "$m" ]] && r=$((m-1))
          printf '%s\n' "${MOCK_READY_SEQ[$r]}"
        elif [[ "${#MOCK_CAP_SEQ[@]}" -gt 0 ]]; then
          r="$(cat "$CAP_IDXFILE")"; [[ "$r" -ge "${#MOCK_CAP_SEQ[@]}" ]] && r=$((${#MOCK_CAP_SEQ[@]}-1))
          printf '%s\n' "${MOCK_CAP_SEQ[$r]}"
        fi
        return 0
      fi
      local c; c="$(cat "$CAP_CALLSFILE")"; echo $((c+1)) > "$CAP_CALLSFILE"
      if [[ "${MOCK_CAP_FAIL:-}" == "1" ]]; then return 1; fi
      local n="${#MOCK_CAP_SEQ[@]}"; [[ "$n" -eq 0 ]] && return 0
      local idx; idx="$(cat "$CAP_IDXFILE")"
      local use="$idx"; [[ "$use" -ge "$n" ]] && use=$((n-1))
      printf '%s\n' "${MOCK_CAP_SEQ[$use]}"
      echo $((idx+1)) > "$CAP_IDXFILE" ;;
    "send-keys"*)
      MOCK_SENDKEYS_LOG+="tmux $*"$'\n'
      # #336: literal は通るが Enter だけ失敗する経路を作れるようにする（emit の位置を
      # 検証するのに要る。両方まとめて失敗させると「literal 失敗」としか区別できない）。
      if [[ "${MOCK_ENTER_FAIL:-}" == "1" && "$*" == *" Enter" ]]; then return 1; fi
      [[ "${MOCK_SENDKEYS_FAIL:-}" == "1" ]] && return 1 || return 0 ;;
    "display"*) printf '%s\n' "${MOCK_PANE_IN_MODE:-0}" ;;  # display / display-message: #{pane_in_mode}
    *) return 0 ;;
  esac
}
# finalize の sleep を無効化（テストは即時）。
sleep() { :; }

# shellcheck source=../lib/delegate-send.sh
source "$LIB"

pass=0; fail=0
ck() { # <desc> <expected> <actual>
  if [[ "$2" == "$3" ]]; then echo "  PASS: $1"; pass=$((pass+1));
  else echo "  FAIL: $1 (want='$2' got='$3')"; fail=$((fail+1)); fi
}

# === 既存テスト（transport）: finalize は無効化して transport の挙動のみ検証 ===
export OE_SEND_FINALIZE=0

echo "[1] 改行拒否 → rc 2 / send-keys 未呼び出し"
MOCK_SENDKEYS_LOG=""
rc=0; oe_send_line "%5" "$(printf 'a\nb')" >/dev/null 2>&1 || rc=$?
ck "newline reject rc=2" "2" "$rc"
ck "改行時は send-keys を呼ばない" "" "$MOCK_SENDKEYS_LOG"

echo "[2] pane 未指定 → rc 2"
rc=0; oe_send_line "" "x" >/dev/null 2>&1 || rc=$?
ck "empty pane rc=2" "2" "$rc"

echo "[3] 死ペイン（生存リストに無い）→ rc 1"
rc=0; oe_send_line "%999" "x" >/dev/null 2>&1 || rc=$?
ck "dead pane rc=1" "1" "$rc"

echo "[4] list-panes 失敗 → rc 2（環境エラー・ペイン無し rc1 と区別）"
MOCK_TMUX_FAIL=1; rc=0; oe_send_line "%5" "x" >/dev/null 2>&1 || rc=$?; unset MOCK_TMUX_FAIL
ck "list-panes fail rc=2" "2" "$rc"

echo "[5] 正常送信 + Enter 発火"
MOCK_SENDKEYS_LOG=""
rc=0; oe_send_line "%5" "hello" >/dev/null 2>&1 || rc=$?
ck "send rc=0" "0" "$rc"
ck "literal 'hello' を送信" "yes" "$(grep -q 'hello' <<< "$MOCK_SENDKEYS_LOG" && echo yes || echo no)"
ck "Enter 発火" "yes" "$(grep -q 'Enter' <<< "$MOCK_SENDKEYS_LOG" && echo yes || echo no)"

echo "[6] --no-enter（send_enter=0）→ Enter 撃たない"
MOCK_SENDKEYS_LOG=""
rc=0; oe_send_line "%5" "hello" "0" >/dev/null 2>&1 || rc=$?
ck "send rc=0" "0" "$rc"
ck "literal 'hello' を送信" "yes" "$(grep -q 'hello' <<< "$MOCK_SENDKEYS_LOG" && echo yes || echo no)"
ck "Enter を撃たない" "yes" "$(grep -q 'Enter' <<< "$MOCK_SENDKEYS_LOG" && echo no || echo yes)"

# === Issue #144: 観測ベース finalize の分岐テスト ===
# 画面ビルダ。本物の Claude Code（2.1.356）の画面の形に合わせる: 入力欄は `❯` の行で、上下を罫線に挟まれ、
# 記号のあとは半角の空白でなく U+00A0 である（#490）。最下部に処理インジケータ "esc to interrupt"。
RULE='────────────────────────────────────────'
NBSP=$'\302\240'
scr_box()     { printf '%s\n❯%s%s\n%s\n  %s' "$RULE" "$NBSP" "$1" "$RULE" "$2"; }
scr_staged()  { scr_box "$1" '? for shortcuts'; }
scr_empty()   { scr_box ' ' '? for shortcuts'; }
scr_proc()    { scr_box ' ' 'esc to interrupt'; }
scr_content() { scr_box "$1" '? for shortcuts'; }

# finalize を有効化し、窓を小さく（sleep は no-op なので即時）。max_iter=int(5/1)=5。
export OE_SEND_FINALIZE=1
export OE_SEND_FINALIZE_INTERVAL=1
export OE_SEND_FINALIZE_TIMEOUT=5
export OE_SEND_FINALIZE_STABLE=2

# 各シナリオ: MOCK_CAP_SEQ[0]=送信前 baseline、以降=finalize の poll/最終 capture。
enter_count() { printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'send-keys -t %5 Enter'; }
cap_calls()   { cat "$CAP_CALLSFILE"; }
cancel_fired() { grep -q -- '-X cancel' <<< "$MOCK_SENDKEYS_LOG" && echo yes || echo no; }
ready_calls() { cat "$READY_CALLSFILE"; }
reset_fin() { MOCK_SENDKEYS_LOG=""; echo 0 > "$CAP_IDXFILE"; echo 0 > "$CAP_CALLSFILE"; echo 0 > "$READY_CALLSFILE"; MOCK_READY_SEQ=(); MOCK_CAP_FAIL=""; MOCK_PANE_IN_MODE=0; MOCK_SENDKEYS_FAIL=""; }

# #299: 以降の finalize 系テストは「回復の状態機械」を見るもので、nonce タグとは直交する。
# タグを付けたまま走らせると、mock が返す画面（元 payload のみ）と実際に送る文字列（タグ込み）が
# 食い違い staged が一致しなくなる。**その結果テストが「Enter 1回」を別の理由で通してしまう**ので、
# ここではタグを切る。タグ経路そのものは末尾の [25][26] で別に検証する。
export OE_SEND_NONCE=0

echo "[7] finalize: staged_idle（窓終端までstaged・baseline idle）→ Enter を1回再送"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged 'PAY7')" )
oe_send_line "%5" "PAY7" >/dev/null 2>&1
ck "Enter は transport+finalize で計2回" "2" "$(enter_count)"

echo "[8] finalize: staged 後に submit（空に遷移）→ 早期 exit・再送しない"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged 'PAY8')" "$(scr_empty)" )
oe_send_line "%5" "PAY8" >/dev/null 2>&1
ck "Enter は transport の1回のみ" "1" "$(enter_count)"

echo "[9] finalize: K安定後に遅延 submit（staged×2→空）→ 再送しない（読み②・二重submit防止）"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged 'PAY9')" "$(scr_staged 'PAY9')" "$(scr_empty)" )
oe_send_line "%5" "PAY9" >/dev/null 2>&1
ck "Enter は1回のみ（遅延submitを二重化しない）" "1" "$(enter_count)"

echo "[10] finalize: baseline busy → 後に staged_idle → base_proc=1 で撃たない（B1）"
reset_fin
MOCK_CAP_SEQ=( "$(scr_proc)" "$(scr_staged 'PAY10')" )
oe_send_line "%5" "PAY10" >/dev/null 2>&1
ck "baseline busy 時は finalize 撃たない" "1" "$(enter_count)"

echo "[11] finalize: processing が edge で出現 → submit 確証・撃たない"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_proc)" )
oe_send_line "%5" "PAY11" >/dev/null 2>&1
ck "edge processing は submitted 扱い・撃たない" "1" "$(enter_count)"

echo "[12] finalize: stage_miss_suspect（既定=opt-out）→ 撃たない・rc 不変・warn ノイズを出さない（#224）"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_empty)" )
# サブシェル($(...))にすると MOCK_SENDKEYS_LOG が親に伝播しないため、stderr はファイルへ。
rc=0; oe_send_line "%5" "PAY12" >/dev/null 2>"$ERRFILE" || rc=$?
ck "stage_miss でも rc=0（rc 透過）" "0" "$rc"
ck "stage_miss は撃たない（transport の1回のみ）" "1" "$(enter_count)"
# #224: 既定パス（SIGNAL_MISS 未設定）は rc も変えない no-op なので warn は純ノイズ → 抑制する。
ck "stage_miss(既定) は warn を出さない（#224 ノイズ抑制）" "no" "$(grep -q 'possible stage miss' "$ERRFILE" && echo yes || echo no)"

echo "[13] finalize: base_staged（送信前から入力欄に内容）→ 無条件 unknown・撃たない"
# 書きかけがあれば送る前に待つ（[40]）ので、ここは待ちを切った送信（OE_SEND_READY=0）で finalize だけを見る。
reset_fin
MOCK_CAP_SEQ=( "$(scr_content 'olddata')" "$(scr_staged 'PAY13')" )
OE_SEND_READY=0 oe_send_line "%5" "PAY13" >/dev/null 2>&1
ck "base_staged 時は finalize 撃たない" "1" "$(enter_count)"

echo "[14] finalize: capture-pane 失敗 → unknown・撃たない・rc 不変"
reset_fin
MOCK_CAP_FAIL=1
MOCK_CAP_SEQ=( "$(scr_empty)" )
rc=0; oe_send_line "%5" "PAY14" >/dev/null 2>&1 || rc=$?
ck "capture 失敗でも rc=0" "0" "$rc"
ck "capture 失敗時は finalize 撃たない" "1" "$(enter_count)"
MOCK_CAP_FAIL=""

echo "[15] finalize: 正規表現メタ文字 payload を grep -F でリテラル一致 → 正しく staged_idle 発火"
reset_fin
META='a.*b[x]?'
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged "$META")" )
oe_send_line "%5" "$META" >/dev/null 2>&1
ck "メタ文字 payload でも literal 一致で再送" "2" "$(enter_count)"

echo "[16] finalize: OE_SEND_FINALIZE=0 → finalize の capture も追加 Enter も発生しない"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged 'PAY16')" )
OE_SEND_FINALIZE=0 oe_send_line "%5" "PAY16" >/dev/null 2>&1
ck "FINALIZE=0 で finalize の capture-pane を呼ばない" "0" "$(cap_calls)"
ck "FINALIZE=0 で Enter は transport の1回のみ" "1" "$(enter_count)"

echo "[17] finalize: --no-enter（send_enter=0）→ finalize 不発火・capture しない"
reset_fin
MOCK_CAP_SEQ=( "$(scr_staged 'PAY17')" )
oe_send_line "%5" "PAY17" "0" >/dev/null 2>&1
ck "--no-enter で capture-pane を呼ばない" "0" "$(cap_calls)"
ck "--no-enter で送る前の待ちの capture も呼ばない" "0" "$(ready_calls)"
ck "--no-enter で Enter を撃たない" "0" "$(enter_count)"

echo "[18] finalize: staged_idle の finalize Enter は最大1回（単発ガード）"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged 'PAY18')" )
oe_send_line "%5" "PAY18" >/dev/null 2>&1
ck "finalize 追加 Enter は1回（計2回）" "2" "$(enter_count)"

echo "[19] finalize: max_iter は ceil（floor で総待機が TIMEOUT 未満にならない・Copilot 指摘）"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged 'PAY19')" )
# TIMEOUT=1/INTERVAL=0.3 → ceil=4（floor なら3）。baseline(1)+poll(4)+最終(1)=6 capture。
OE_SEND_FINALIZE_TIMEOUT=1 OE_SEND_FINALIZE_INTERVAL=0.3 OE_SEND_FINALIZE_STABLE=2 \
  oe_send_line "%5" "PAY19" >/dev/null 2>&1
ck "ceil で capture 回数 = baseline+4+final = 6（floor なら5）" "6" "$(cap_calls)"
ck "staged_idle で再送（計2回）" "2" "$(enter_count)"

# === Issue #154: copy-mode ガード + silent-failure signal（opt-in） ===

echo "[20] copy-mode ガード: pane_in_mode=1 → 送信前に -X cancel で解除し transport は継続（#154）"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged 'PAY20')" )
MOCK_PANE_IN_MODE=1
oe_send_line "%5" "PAY20" >/dev/null 2>&1
ck "copy-mode 時は -X cancel を撃つ" "yes" "$(cancel_fired)"
ck "copy-mode 解除後も literal を送信する" "yes" "$(grep -q 'PAY20' <<< "$MOCK_SENDKEYS_LOG" && echo yes || echo no)"

echo "[21] copy-mode 非該当: pane_in_mode=0 → -X cancel を撃たない（not in a mode 回避・#154）"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged 'PAY21')" )
oe_send_line "%5" "PAY21" >/dev/null 2>&1
ck "非 copy-mode 時は -X cancel を撃たない" "no" "$(cancel_fired)"

echo "[22] silent-failure signal: OE_SEND_SIGNAL_MISS=1 + stage_miss → rc=4（既定 off は[12]・#154）"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_empty)" )
rc=0; OE_SEND_SIGNAL_MISS=1 oe_send_line "%5" "PAY22" >/dev/null 2>"$ERRFILE" || rc=$?
ck "opt-in 時の未着候補は rc=4" "4" "$rc"
ck "rc=4 でも追加 submit しない（transport の Enter 1回のみ）" "1" "$(enter_count)"
# #224: genuine な失敗シグナルは opt-in 側で残す（warn を出す）。既定[12]との対比。
ck "opt-in 時は genuine signal として warn を出す（#224）" "yes" "$(grep -q 'possible stage miss' "$ERRFILE" && echo yes || echo no)"

echo "[23] transport 失敗の明示伝播: send-keys 失敗 → rc=2（|| rc=\$? 文脈でも握り潰さない・#154 SO 指摘）"
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" )
rc=0; MOCK_SENDKEYS_FAIL=1 oe_send_line "%5" "PAY23" >/dev/null 2>&1 || rc=$?
ck "send-keys 失敗は rc=2 で伝播（errexit に頼らない）" "2" "$rc"

echo "[24] #224 payload-echo guard: payload を stdout に出さない（bin/oe-send もこの primitive を通す）"
# oe-send / oe-delegate の送信実体は oe_send_line。payload を会話へ echo し返さない
# （出すのは stderr の診断のみ）ことを回帰ロックする。stdout だけ捕捉し stderr は捨てる。
reset_fin
MOCK_CAP_SEQ=( "$(scr_empty)" "$(scr_staged 'GUARDPAY24')" )
guard_out="$(oe_send_line "%5" "GUARDPAY24" 2>/dev/null)"
ck "stdout に payload を出さない" "" "$(printf '%s' "$guard_out" | grep -F 'GUARDPAY24' || true)"
# --no-enter（ステージのみ）でも stdout に出さない
reset_fin
guard_out2="$(oe_send_line "%5" "GUARDPAY24B" "0" 2>/dev/null)"
ck "--no-enter でも stdout に payload を出さない" "" "$(printf '%s' "$guard_out2" | grep -F 'GUARDPAY24B' || true)"


echo "[25] #299 P1: nonce タグは画面へ流す文字列の末尾に付く（本文は保つ）"
reset_fin
OE_SEND_NONCE=1 oe_send_line "%5" "TAGGED" >/dev/null 2>&1
sent="$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -o 'send-keys -l -t %5 -- .*' | head -1)"
if grep -qE '\[oe:[0-9A-HJKMNP-TV-Z]{26}\]$' <<< "$sent"; then
  echo "  PASS: 末尾に ULID タグが付く"; pass=$((pass+1))
else
  echo "  FAIL: タグが付かない (got=[$sent])"; fail=$((fail+1))
fi
ck "本文はそのまま残る" "TAGGED" "$(printf '%s' "$sent" | grep -o 'TAGGED')"

echo "[26] #299 P1: --no-enter にはタグを付けない（突き合わせ先の無い受領印を作らない）"
reset_fin
OE_SEND_NONCE=1 oe_send_line "%5" "STAGED-ONLY" 0 >/dev/null 2>&1
sent="$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -o 'send-keys -l -t %5 -- .*' | head -1)"
if grep -q '\[oe:' <<< "$sent"; then
  echo "  FAIL: --no-enter にタグが付いている (got=[$sent])"; fail=$((fail+1))
else
  echo "  PASS: --no-enter にはタグを付けない"; pass=$((pass+1))
fi

# === #336: message_sent を書く位置 ===
# 記録を finalize の**後**に書くと、注入も submit も済んだのにログを書く前に送り手が死んだとき、
# 配送済みなのに outstanding record が残らない（dual-write gap・finalize は既定 3 秒観測する）。
# 逆に Enter の**前**に書くと、Enter 失敗（rc=2）でも記録が残り「message_sent＝submit 済み」の
# 既存契約が静かに変わって既存 consumer が算入する。正しい位置は
# 「Enter が成功した直後・finalize の前」である。
#
# emit は送信ログと同じ列へマーカーを積む形でモックする。こうすると **順序そのもの**を
# 1 本の列で読める（別々の変数に取ると前後関係が落ちる）。
oe_event_message_sent() { MOCK_SENDKEYS_LOG+="EMIT-message_sent $*"$'\n'; return 0; }

echo "[27] #336: emit は Enter 成功の直後に 1 回だけ（finalize では増えない）"
reset_fin
MOCK_SENDKEYS_LOG=""
OE_SEND_NONCE=1 oe_send_line "%5" "ORDERED" >/dev/null 2>&1
order="$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -nE 'send-keys -l|EMIT-message_sent|send-keys -t %5 Enter' | sed 's/:.*send-keys -l.*/:LITERAL/; s/:.*EMIT-message_sent.*/:EMIT/; s/:.*Enter.*/:ENTER/' | cut -d: -f2 | tr '\n' ',')"
ck "順序は 注入→Enter→emit" "LITERAL,ENTER,EMIT," "$order"
ck "emit は 1 回だけ" "1" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'EMIT-message_sent')"

echo "[28] #336: emit には nonce が載り delivery_signal は none"
reset_fin
MOCK_SENDKEYS_LOG=""
OE_SEND_NONCE=1 oe_send_line "%5" "WITHNONCE" >/dev/null 2>&1
emit="$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep 'EMIT-message_sent' | head -1)"
if grep -qE 'none [0-9A-HJKMNP-TV-Z]{26}$' <<< "$emit"; then
  echo "  PASS: delivery_signal=none と nonce が載る"; pass=$((pass+1))
else
  echo "  FAIL: emit の引数が想定と違う (got=[$emit])"; fail=$((fail+1))
fi

echo "[29] #336: literal 注入が失敗したら emit しない（幽霊レコードを作らない）"
reset_fin
MOCK_SENDKEYS_LOG=""
MOCK_SENDKEYS_FAIL=1
rc=0; OE_SEND_NONCE=1 oe_send_line "%5" "INJECT-FAILS" >/dev/null 2>&1 || rc=$?
MOCK_SENDKEYS_FAIL=""
ck "注入失敗は rc=2" "2" "$rc"
ck "注入失敗では emit しない" "0" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'EMIT-message_sent')"

echo "[30] #336: --no-enter では emit しない（タグも付かないので突き合わせ先が無い）"
reset_fin
MOCK_SENDKEYS_LOG=""
OE_SEND_NONCE=1 oe_send_line "%5" "STAGE-ONLY" 0 >/dev/null 2>&1
ck "--no-enter では emit しない" "0" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'EMIT-message_sent')"

echo "[31] #336: finalize が走っても emit は増えない（append-only で二重計上しない）"
reset_fin
MOCK_SENDKEYS_LOG=""
export OE_SEND_FINALIZE=1
MOCK_CAP_SEQ=("$(printf '❯ \n')" "$(printf '❯ \n')" "$(printf '❯ \n')" "$(printf '❯ \n')" "$(printf '❯ \n')")
OE_SEND_NONCE=1 oe_send_line "%5" "FINALIZED" >/dev/null 2>&1
ck "finalize 有効でも emit は 1 回" "1" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'EMIT-message_sent')"
export OE_SEND_FINALIZE=0

echo "[32] #336: Enter が失敗したら emit しない（message_sent＝submit 済みの意味を保つ）"
# ここが崩れると、rc=2 で返るのに通常の送信記録が残り、oe-ack の frontier / oe-activity /
# oe-undelivered / oe-confirm が submit 済みとして算入する。呼び出し側が再送すれば二重になる。
reset_fin
MOCK_SENDKEYS_LOG=""
MOCK_ENTER_FAIL=1
rc=0; OE_SEND_NONCE=1 oe_send_line "%5" "ENTER-FAILS" >/dev/null 2>&1 || rc=$?
MOCK_ENTER_FAIL=""
ck "Enter 失敗は rc=2" "2" "$rc"
ck "literal は流れている" "1" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'send-keys -l -t %5')"
ck "Enter 失敗では emit しない" "0" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'EMIT-message_sent')"

echo "[33] #336: emit は Enter 成功の直後・finalize の前"
reset_fin
MOCK_SENDKEYS_LOG=""
export OE_SEND_FINALIZE=1
MOCK_CAP_SEQ=("$(printf '❯ \n')" "$(printf '❯ \n')" "$(printf '❯ \n')" "$(printf '❯ \n')" "$(printf '❯ \n')")
OE_SEND_NONCE=1 oe_send_line "%5" "AFTER-ENTER" >/dev/null 2>&1
order="$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -nE 'send-keys -l|EMIT-message_sent|send-keys -t %5 Enter' | sed 's/:.*send-keys -l.*/:LITERAL/; s/:.*EMIT-message_sent.*/:EMIT/; s/:.*Enter.*/:ENTER/' | cut -d: -f2 | tr '\n' ',')"
ck "順序は 注入→Enter→emit" "LITERAL,ENTER,EMIT," "$order"
ck "emit は 1 回だけ" "1" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'EMIT-message_sent')"
export OE_SEND_FINALIZE=0

echo "[34] #562 T-5: 宛先が codex のとき、入力欄の行頭 › と » を入力欄と判定し、claude のときは読み取らない"
cap="$(printf 'some output\n› \n')"
ck "claude の宛先では › の行を読み取らない" "" "$(OE_SEND_TARGET_AGENT=claude _oe_send_inputline "$cap")"
ck "宛先が分からないときも読み取らない（今までと同じ）" "" "$(OE_SEND_TARGET_AGENT='' _oe_send_inputline "$cap")"
ck "codex の宛先では › の行を入力欄にする" "› " "$(OE_SEND_TARGET_AGENT=codex _oe_send_inputline "$cap")"
cap="$(printf 'output\n» staged text\n')"
ck "codex の宛先では »（effort が ultra）も入力欄にする" "» staged text" "$(OE_SEND_TARGET_AGENT=codex _oe_send_inputline "$cap")"
cap="$(printf '❯ old\n› new\n')"
ck "codex の宛先では最後の入力欄の行を採る" "› new" "$(OE_SEND_TARGET_AGENT=codex _oe_send_inputline "$cap")"
ck "claude の宛先では ❯ の行を採る" "❯ old" "$(OE_SEND_TARGET_AGENT=claude _oe_send_inputline "$cap")"

echo "[35] #562 T-5: 空の入力欄と補完の文を内容なしと判定する（› の記号を外してから見る）"
rc=0; OE_SEND_TARGET_AGENT=codex _oe_send_has_content "› " || rc=$?
ck "codex: 空の › は内容なし" "1" "$rc"
rc=0; OE_SEND_TARGET_AGENT=codex _oe_send_has_content "› Ask Codex to do anything" || rc=$?
ck "codex: 補完の文は内容なし" "1" "$rc"
rc=0; OE_SEND_TARGET_AGENT=codex _oe_send_has_content "› hello" || rc=$?
ck "codex: 本物の入力は内容あり" "0" "$rc"
rc=0; OE_SEND_TARGET_AGENT=codex _oe_send_has_content "» hello" || rc=$?
ck "codex: » の行の本物の入力は内容あり" "0" "$rc"
rc=0; OE_SEND_TARGET_AGENT=claude _oe_send_has_content '❯ Try "fix the bug"' || rc=$?
ck "claude: Try の補完は内容なし（今までと同じ）" "1" "$rc"
rc=0; OE_SEND_TARGET_AGENT=claude _oe_send_has_content "❯ hello" || rc=$?
ck "claude: 本物の入力は内容あり" "0" "$rc"
rc=0; OE_SEND_TARGET_AGENT=claude _oe_send_has_content "❯ " || rc=$?
ck "claude: 空は内容なし" "1" "$rc"
rc=0; OE_SEND_TARGET_AGENT=claude _oe_send_has_content "❯ Ask Codex to do anything" || rc=$?
ck "claude: Codex の補完の文は内容あり（claude の集合に無い）" "0" "$rc"

echo "[36] #562 T-5: codex の宛先で finalize が › の入力欄を見て、staged のままなら Enter をもう一度送る"
reset_fin
MOCK_SENDKEYS_LOG=""
export OE_SEND_FINALIZE=1
MOCK_CAP_SEQ=("$(printf '› \n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')")
OE_SEND_TARGET_AGENT=codex OE_SEND_NONCE=0 oe_send_line "%5" "CODEX-STAGED" >/dev/null 2>&1
ck "codex の宛先で staged_idle → Enter をもう一度送る（Enter は 2 回）" "2" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'send-keys -t %5 Enter')"
reset_fin
MOCK_SENDKEYS_LOG=""
MOCK_CAP_SEQ=("$(printf '› \n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')" "$(printf '› CODEX-STAGED\n')")
OE_SEND_TARGET_AGENT=claude OE_SEND_NONCE=0 oe_send_line "%5" "CODEX-STAGED" >/dev/null 2>&1
ck "claude の宛先では › の画面を見ないのでもう一度は送らない（Enter は 1 回・今までと同じ）" "1" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'send-keys -t %5 Enter')"
export OE_SEND_FINALIZE=0

# === #486・#490: 送る前に、相手の画面が空くのを待つ ===
# 画面は、本物の Claude Code 2.1.356 を tmux の `capture-pane -p -e` で撮ったものを、判定に要る行だけに縮めた形。
E=$'\033'
esc_empty()  { printf '%s\n' "${E}[38;5;244m${RULE}" "${E}[39m❯${NBSP}${E}[7m ${E}[0m" "${E}[38;5;244m${RULE}" "${E}[39m  ${E}[38;5;248m? for shortcuts${E}[39m"; }
esc_draft()  { printf '%s\n' "${E}[38;5;244m${RULE}" "${E}[39m❯${NBSP}${1}${E}[7m ${E}[0m" "${E}[38;5;244m${RULE}" "${E}[39m  ${E}[38;5;248m? for shortcuts${E}[39m"; }
# 次の発話の候補: カーソルの1文字だけが反転で、残りが薄い字
esc_sugg()   { printf '%s\n' "${E}[38;5;244m${RULE}" "${E}[39m❯${NBSP}${E}[7mテ${E}[0;2mストを流して${E}[0m" "${E}[38;5;244m${RULE}" "${E}[39m  ? for shortcuts"; }
# 過去の発話（❯ で始まる）と、選択の問い（AskUserQuestion）
esc_ask()    { printf '%s\n' "${E}[38;5;248m${E}[48;5;236m❯ ${E}[38;5;231m前の発話${E}[39m" "${E}[49m${RULE}" "  ${E}[1m確認${E}[0m" "  どちらにしますか?" "" \
                 "  ${E}[38;5;153m❯${E}[39m ${E}[38;5;248m1.${E}[39m ${E}[38;5;153m案A${E}[39m" "    ${E}[38;5;248m2.${E}[39m 案B" "" "  ${E}[38;5;248m↑/↓ to navigate · enter to select · esc to cancel${E}[39m"; }
# コマンドの実行の許可の確認
esc_perm()   { printf '%s\n' "${E}[38;5;153m${RULE}" "${E}[39m ${E}[1m${E}[38;5;153mBash command${E}[0m" " touch ./x" " Do you want to proceed?" \
                 " ${E}[38;5;153m❯${E}[39m ${E}[38;5;248m1. ${E}[38;5;153mYes${E}[39m" "   ${E}[38;5;248m2. ${E}[39mNo" "" " ${E}[38;5;248mtab to amend · esc to cancel${E}[39m"; }
export OE_SEND_READY_TIMEOUT=3 OE_SEND_READY_INTERVAL=1   # 3回待つ（sleep は偽物なのですぐ終わる）

echo "[37] #486・#490: 画面の見分け"
ck "空の入力欄（❯ と U+00A0 と反転のカーソル）は empty" "empty" "$(_oe_send_screen_state "$(esc_empty)")"
ck "書きかけは draft" "draft" "$(_oe_send_screen_state "$(esc_draft '書きかけ')")"
ck "1文字だけの書きかけも draft" "draft" "$(_oe_send_screen_state "$(esc_draft 'テ')")"
ck "薄い字の候補だけなら empty" "empty" "$(_oe_send_screen_state "$(esc_sugg)")"
ck "書きかけのあとに薄い字の続きが出ていても draft" "draft" "$(_oe_send_screen_state "$(printf '%s\n' "$RULE" "❯${NBSP}/co${E}[7mm${E}[0;2mpact${E}[0m" "$RULE")")"
ck "カーソルを先頭に戻した書きかけは draft" "draft" "$(_oe_send_screen_state "$(printf '%s\n' "$RULE" "❯${NBSP}${E}[7mテ${E}[0mスト" "$RULE")")"
ck "1行目が空で2行目に書いた書きかけも draft" "draft" "$(_oe_send_screen_state "$(printf '%s\n' "$RULE" "❯${NBSP}" "  二行目${E}[7m ${E}[0m" "$RULE" "  ? for shortcuts")")"
ck "❯ で始まる行が続く書きかけも draft（続きの行を新しい入力欄と読まない）" "draft" "$(_oe_send_screen_state "$(printf '%s\n' "$RULE" "❯${NBSP}この出力を見て" "  ❯ ls${E}[7m ${E}[0m" "$RULE" "  ? for shortcuts")")"
ck "1行目が空で、続きの行が ❯ で始まる書きかけも draft" "draft" "$(_oe_send_screen_state "$(printf '%s\n' "$RULE" "❯${NBSP}" "  ❯ 1. 案${E}[7m ${E}[0m" "$RULE")")"
ck "罫線のすぐ下に過去の発話があっても、下の空の入力欄を見る" "empty" "$(_oe_send_screen_state "$(printf '%s\n' "$RULE" "❯ 前の発話" "⏺ 応答" "$RULE" "❯${NBSP}${E}[7m ${E}[0m" "$RULE")")"
ck "色の番号の 2 と 7 を、薄い字・反転と取り違えない" "draft" "$(_oe_send_screen_state "$(printf '%s\n' "$RULE" "❯${NBSP}${E}[38;5;2m緑${E}[38;5;7m白${E}[39m" "$RULE")")"
ck "前の行から続く色の指定があっても見分ける（処理中の入力欄）" "empty" "$(_oe_send_screen_state "$(printf '%s\n' "${E}[2m${RULE}" "❯${NBSP}${E}[0;7m ${E}[0m" "$RULE" "  esc to interrupt")")"
ck "名前の入った罫線でも入力欄と見る" "empty" "$(_oe_send_screen_state "$(printf '%s\n' "${RULE} ws ──" "❯${NBSP}" "$RULE")")"
ck "選択の問いは dialog（上に過去の発話の ❯ があっても）" "dialog" "$(_oe_send_screen_state "$(esc_ask)")"
ck "許可の確認は dialog" "dialog" "$(_oe_send_screen_state "$(esc_perm)")"
ck "番号の無い選択肢（フォルダの信頼の確認）でも、下に esc to cancel があれば dialog" "dialog" "$(_oe_send_screen_state "$(printf '%s\n' "$RULE" " Trust this folder?" "" " ❯ No, exit" "   Yes, I trust this folder" "" " enter to confirm · esc to cancel")")"
ck "esc to cancel の頭が大文字でも dialog" "dialog" "$(_oe_send_screen_state "$(printf '%s\n' " ❯ Yes" "   No" " Enter to confirm · Esc to cancel")")"
ck "❯ の無い画面は unknown" "unknown" "$(_oe_send_screen_state 'plain output')"
ck "空の画面は unknown" "unknown" "$(_oe_send_screen_state '')"
ck "罫線も選択肢の印も無い ❯（シェルのプロンプトなど）は unknown" "unknown" "$(_oe_send_screen_state "$(printf '%s\n' "src (main)" "❯ ls")")"
ck "色の指定が無い画面でも同じに見分ける" "draft" "$(_oe_send_screen_state "$(scr_content '書きかけ')")"

echo "[38] #486: 選択の問い・許可の確認が開いているあいだは、上限まで待って送らずに 7"
for kind in ask perm; do
  reset_fin; MOCK_READY_SEQ=( "$("esc_${kind}")" )
  rc=0; oe_send_line "%5" "PAY38" >/dev/null 2>"$ERRFILE" || rc=$?
  ck "(${kind}) rc=7" "7" "$rc"
  ck "(${kind}) 文字も Enter も送らない" "" "$MOCK_SENDKEYS_LOG"
  ck "(${kind}) 見た回数は 上限÷間隔＋1" "4" "$(ready_calls)"
  ck "(${kind}) 理由を呼ぶ側へ渡す" "screen_dialog" "${OE_SEND_HELD_WHY:-}"
  ck "(${kind}) 送らなかったと言う" "yes" "$(grep -q '送りませんでした' "$ERRFILE" && echo yes || echo no)"
done

echo "[39] #486: 待っているあいだに問いが閉じたら送る"
reset_fin; MOCK_READY_SEQ=( "$(esc_ask)" "$(esc_ask)" "$(esc_empty)" )
rc=0; oe_send_line "%5" "PAY39" >/dev/null 2>&1 || rc=$?
ck "rc=0" "0" "$rc"
ck "3回目に見て空いたので送る" "3" "$(ready_calls)"
ck "本文を1回送る" "1" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'send-keys -l -t %5 -- PAY39')"
ck "Enter は1回" "1" "$(enter_count)"
ck "送れたら理由は空" "" "${OE_SEND_HELD_WHY:-}"

echo "[40] #490: 書きかけがあるあいだは待ち、残っていれば送らずに 7。消えたら送る"
reset_fin; MOCK_READY_SEQ=( "$(esc_draft '書きかけ')" )
rc=0; oe_send_line "%5" "PAY40" >/dev/null 2>&1 || rc=$?
ck "rc=7" "7" "$rc"
ck "書きかけに文字も Enter も足さない" "" "$MOCK_SENDKEYS_LOG"
ck "理由は screen_draft" "screen_draft" "${OE_SEND_HELD_WHY:-}"
reset_fin; MOCK_READY_SEQ=( "$(esc_draft '書きかけ')" "$(esc_empty)" )
rc=0; oe_send_line "%5" "PAY40" >/dev/null 2>&1 || rc=$?
ck "消えたら送る（rc=0）" "0" "$rc"
ck "消えたら Enter を1回" "1" "$(enter_count)"

echo "[41] #486・#490: 待たずに送る場面（空・薄い字の候補・見分けられない・画面を読めない・Codex・--no-enter・無効）"
now_send() { # <説明> <send_enter>  — いまの MOCK_READY_SEQ で、待たずに送ることを見る
  rc=0; oe_send_line "%5" "PAY41" "${2:-1}" >/dev/null 2>&1 || rc=$?
  ck "$1: rc=0" "0" "$rc"
  ck "$1: 本文を送る" "1" "$(printf '%s' "$MOCK_SENDKEYS_LOG" | grep -c 'send-keys -l -t %5 -- PAY41')"
}
reset_fin; MOCK_READY_SEQ=( "$(esc_empty)" );  now_send "空の入力欄";       ck "空の入力欄: 1回だけ見る" "1" "$(ready_calls)"
reset_fin; MOCK_READY_SEQ=( "$(esc_sugg)" );   now_send "薄い字の候補";     ck "薄い字の候補: 1回だけ見る" "1" "$(ready_calls)"
reset_fin; MOCK_READY_SEQ=( 'plain output' );  now_send "見分けられない画面"; ck "見分けられない画面: 1回だけ見る" "1" "$(ready_calls)"
reset_fin; MOCK_CAP_FAIL=1; MOCK_READY_SEQ=( "$(esc_ask)" ); now_send "画面を読めない"
reset_fin; MOCK_READY_SEQ=( "$(esc_ask)" ); OE_SEND_TARGET_AGENT=codex now_send "宛先が Codex"; ck "宛先が Codex: 見ない" "0" "$(ready_calls)"
reset_fin; MOCK_READY_SEQ=( "$(esc_ask)" ); now_send "--no-enter" 0;       ck "--no-enter: 見ない" "0" "$(ready_calls)"
reset_fin; MOCK_READY_SEQ=( "$(esc_ask)" ); OE_SEND_READY=0 now_send "OE_SEND_READY=0"; ck "OE_SEND_READY=0: 見ない" "0" "$(ready_calls)"

echo "[42] #486: 上限が 0 なら待たずに1回だけ見て決める・copy-mode の相手に送らないときは解除もしない"
reset_fin; MOCK_READY_SEQ=( "$(esc_ask)" "$(esc_empty)" ); MOCK_PANE_IN_MODE=1
rc=0; OE_SEND_READY_TIMEOUT=0 oe_send_line "%5" "PAY42" >/dev/null 2>&1 || rc=$?
ck "rc=7" "7" "$rc"
ck "1回だけ見る" "1" "$(ready_calls)"
ck "copy-mode を解除しない（読んでいる人の画面を動かさない）" "no" "$(cancel_fired)"

echo "[43] #490: 空の入力欄の U+00A0 を内容と数えない（finalize の判定）"
rc=0; _oe_send_has_content "❯${NBSP}" || rc=$?
ck "❯ と U+00A0 だけなら内容なし" "1" "$rc"
rc=0; _oe_send_has_content "❯${NBSP}hello" || rc=$?
ck "U+00A0 のあとに文字があれば内容あり" "0" "$rc"
rc=0; _oe_send_has_content "❯${NBSP}Try \"fix the bug\"" || rc=$?
ck "U+00A0 のあとの Try の補完は内容なし" "1" "$rc"

echo "=== RESULT: pass=${pass} fail=${fail} ==="
oe_test_reached_end
[[ "$fail" -eq 0 ]]
