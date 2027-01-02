#!/usr/bin/env bash
set -euo pipefail

# このスクリプト固有の識別子（shared 区間の外に置く）
HFR_HOOK="block-destructive"

# rm の対象のうち、この名前（相対パスの名前だけ）に完全一致するものは見ずに次へ進む。
# いまの止める条件（/ で始まる・.・..・~ で始まる・$HOME の形）には、この名前はもともと当たらないので、
# この一覧は今の判定を変えていない（#714）。例外として効くのは、止める条件を名前だけの相対パスや . で始まる名前
# （.cache など）まで広げたときである。照合は名前の完全一致なので、../node_modules のように ../ で始まる対象は
# 一覧に当たらず、止める条件を ../ へ広げても一覧はそれを守らない。
# 決まり（careful-operations-rule.md の「Safe directories for rm -rf」節）が同じ一覧を持ち、食い違ったときはこちらが正本。
SAFE_DIRS_RE='^(node_modules|dist|\.next|build|coverage|__pycache__|\.cache|tmp|\.turbo|\.parcel-cache)$'

deny() {
  local msg="$1"
  # Cursor は stdout の JSON（permission / user_message）を読む。Claude Code は exit 2 のとき
  # stderr を拒否理由として使い、この JSON からは理由を取らない（#788）。Codex は stderr を読む。
  # そのため JSON の有無にかかわらず、理由は必ず stderr にも出す。
  if [[ -n "${CURSOR_PROJECT_DIR:-}" || -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
    jq -n --arg msg "$msg" '{"permission":"deny","user_message":$msg}'
  fi
  printf '%s\n' "$msg" >&2 || true
  # 記録は制御出力の後・exit の直前に置く。こうすると記録の意味が
  # 「判定が実際に配送された」になる。前に置くと配送されていない状態と区別がつかない。
  hfr deny
  hfr_deny_detail "${2:-unspecified}"
  exit 2
}

allow() {
  if [[ -n "${CURSOR_PROJECT_DIR:-}" || -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
    echo '{"permission":"allow"}'
  fi
  hfr allow
  exit 0
}

# --- shared begin (3本で byte 一致させる。変更は3本同時に) ---
# 発火記録（tally）。1イベント1バイトを追記し、ファイルサイズを件数、mtime を
# 最終発火時刻として使う。ローテーションが要らない量に収まる。
#
# HOME が無いときに /tmp へ落とさない。world-writable な場所を記録先にすると、
# 先に FIFO を置かれて deny が exit 2 に到達できなくなる（下の [ -f ] ガード参照）。
# HOME も HOOK_FIRING_DIR も無いなら **記録を諦める**（空にする）。
# ${HOME:-}/... と書くと HOME 空のとき /.claude/... へ書きに行ってしまう（実測で踏んだ）。
if   [ -n "${HOOK_FIRING_DIR:-}" ]; then HFR_DIR="$HOOK_FIRING_DIR"
elif [ -n "${HOME:-}" ];           then HFR_DIR="${HOME}/.claude/state/hook-firing"
else                                    HFR_DIR=""
fi

# ツール判別は $0 で行う。$0 は「ホストが使った呼び出しパス」であって symlink の
# 解決先ではないので、~/.codex/hooks/... と ~/.cursor/hooks/... を見分けられる。
# 環境変数（CURSOR_PROJECT_DIR / CLAUDE_PROJECT_DIR）だと Codex を識別できない。
# Codex の silent skip はこの設計がいちばん恐れている故障型なので、名指しできる形を採る。
case "$0" in
  *.codex/*)  HFR_TOOL="codex"  ;;
  *.cursor/*) HFR_TOOL="cursor" ;;
  *.claude/*) HFR_TOOL="claude" ;;
  *)          HFR_TOOL="unknown" ;;
esac
HFR_BASE="${HFR_DIR}/tally/${HFR_TOOL}/${HFR_HOOK}"

# 追記先が「存在するのに通常ファイルでない」なら触らない。
# FIFO への `>>` は reader が現れるまで open(2) でブロックし、`set +e` でも隔離でも解けない。
# ブロックすると deny が exit 2 に到達せず、Claude Code / Codex では**止めるべきものが通る**。
# **tally だけでなく deny.jsonl / diag.jsonl にも通すこと**（実装SO の2レーンが独立に指摘し、
# 実測でも deny のハングと allow のハングを再現した）。HOOK_FIRING_DIR は差し替え可能なので、
# ここを抜くと記録機構そのものが fail-open のレバーになる。
# `[ ... ] && [ ... ] && return 0` と書かないこと（偽のとき非 0 を返し set -e が発動する）。
hfr_appendable() {
  if [ -e "$1" ] && [ ! -f "$1" ]; then
    return 1
  fi
  return 0
}

# 記録は判定経路に影響してはならない。呼び出しは必ず `hfr allow` / `hfr deny` の
# リテラル引数で行う（呼び出し側で変数を展開すると、展開が隔離の外で起きて set -u に殺される）。
hfr() {
  local slot="${1:-}"
  # 記録先が決まらなかった（HOME も HOOK_FIRING_DIR も無い）なら記録しない。
  [ -n "$HFR_DIR" ] || return 0
  # スロット名を白名簿で縛る。引数を忘れると末尾がドットのファイルへ静かに追記し続ける。
  case "$slot" in allow|deny) ;; *) return 0 ;; esac
  hfr_appendable "${HFR_BASE}.${slot}" || return 0
  # fast path は builtin 1つだけ。fork も exec もしない。
  # 2>/dev/null は >> より前に置く（逆だと open 失敗のシェルエラーが stderr へ漏れる）。
  # これは握り潰しではない — 失敗は直後の || が捕まえ、fallback が診断を残す。
  printf 'x' 2>/dev/null >> "${HFR_BASE}.${slot}" || {
    ( set +e +u
      mkdir -p "${HFR_DIR}/tally/${HFR_TOOL}" 2>/dev/null
      printf 'x' 2>/dev/null >> "${HFR_BASE}.${slot}" && exit 0
      hfr_appendable "${HFR_DIR}/diag.jsonl" || exit 0
      printf '{"ts":"%s","hook":"%s","tool":"%s","kind":"env-error","reason":"tally-append-failed","slot":"%s"}\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" "$HFR_HOOK" "$HFR_TOOL" "$slot" \
        2>/dev/null >> "${HFR_DIR}/diag.jsonl"
      printf 'hook-firing: tally-append-failed (%s)\n' "$slot" >&2
    ) >/dev/null || :
  }
  # 呼び出しは素の `hfr allow`（テスト文脈でない）なので必ず 0 を返す。
  return 0
}

# deny の詳細を1行残す。deny は稀なので date の exec を許す。
# コマンドの生文字列は残さない（発火した規則・先頭トークン・長さだけ）。
# 全文はエージェントの transcript に user_message として既に残るので二重に持たない。
# 第2引数に exit code を渡すと `"exit":N` を足す（trap 収束のとき何で落ちたかを残すため）。
hfr_deny_detail() {
  [ -n "$HFR_DIR" ] || return 0
  hfr_appendable "${HFR_DIR}/deny.jsonl" || return 0
  ( set +e +u
    rule="${1:-unknown}"
    ec="${2:-}"
    c="${cmd:-}"
    argv0="${c%% *}"
    argv0="${argv0//[^A-Za-z0-9._\/-]/}"
    extra=""
    case "$ec" in ''|*[!0-9]*) ;; *) extra=",\"exit\":${ec}" ;; esac
    printf '{"ts":"%s","hook":"%s","tool":"%s","rule":"%s","argv0":"%s","cmd_len":%s%s}\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" "$HFR_HOOK" "$HFR_TOOL" "$rule" "$argv0" "${#c}" "$extra" \
      2>/dev/null >> "${HFR_DIR}/deny.jsonl"
  ) >/dev/null || :
  return 0
}

# 前提コマンドの検査。jq 不在は trap でも rc=2 へ収束するが、それだと利用者に出る
# メッセージが「hook internal error (exit 127)」という汎用文になる。入口で明示的に
# 検査して何が足りないかを伝える（trap は backstop として残す）。
# **deny() は使えない** — あれは jq で JSON を組むので、jq 不在ではそれ自体が落ちる。
require_jq() {
  command -v jq >/dev/null 2>&1 && return 0
  emit_deny_literal "hook prerequisite missing: jq is required. Blocked conservatively."
  hfr deny
  hfr_deny_detail "missing-jq"
  exit 2
}

# jq に頼らない deny の出力。trap の収束先はこれを使う。
# jq 不在こそ trap が捕まえたい死因なので、収束先が jq を要求してはならない。
# メッセージは固定リテラル + exit code（数値）だけにして JSON escape の問題を作らない。
# shellcheck disable=SC2317  # trap 経由で呼ばれるため到達不能に見える
emit_deny_literal() {
  # 理由は deny() と同じく必ず stderr にも出す（#788）。
  if [[ -n "${CURSOR_PROJECT_DIR:-}" || -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
    printf '{"permission":"deny","user_message":"%s"}\n' "$1"
  fi
  printf '%s\n' "$1" >&2 || true
}

# 想定外の終了（0/2 以外）を deny へ収束させる。
# PreToolUse で実際にブロックするのは exit 2 だけで、1 を含む他の非 0 は non-blocking。
# つまり内部エラーで落ちると、止めるべきコマンドが Claude Code / Codex では素通りする。
# EXIT trap は正常終了でも発火するので、0 と 2 は必ずそのまま通すこと。
# shellcheck disable=SC2317  # trap 経由で呼ばれるため到達不能に見える
on_unexpected_exit() {
  local ec=$?
  trap - EXIT                             # 再入を止める
  case "$ec" in 0|2) exit "$ec" ;; esac    # 正常な終了はそのまま通す
  set +e +u                               # ここから先は何があっても止まらない
  emit_deny_literal "hook internal error (exit ${ec}); blocked conservatively"
  hfr deny
  hfr_deny_detail "internal-error" "$ec"
  exit 2
}
trap on_unexpected_exit EXIT
# --- shared end ---

# --- shared-cmd begin (block-destructive / block-force-push の2本で byte 一致させる。変更は2本同時に) ---
# 行に含まれる各単純コマンドを取り出す（#429）。
#
# 流れ: cmd_analyze <コマンド全文> <判定の関数名>
#   → 仕事の列（CMD_QUEUE）を1件ずつ cmd_scan で segment（単純コマンド）に分け、
#     segment ごとに cmd_segment が既知の名前の token を見つけ、判定の関数に
#     (token の位置, 正規化した名前) を渡す。判定の関数は CMD_TOKS を読み、止めるなら
#     deny を呼ぶ。shell の -c の文字列・eval の中身・引用なしの heredoc の本文は列に
#     積み戻す（本文は「データの中の $( ) と ` ` だけ実行される」モードで走査する）。
#
# segment は token を区切りのバイト（CMD_US）でつないだ文字列で、区切りのバイトは
# コマンド全文に現れない制御文字を候補から選ぶ（どんなバイトを含む語も割れない）。
# bash 3.2 の配列は1要素ずつ積むと要素数に比例して遅くなるので、語の列は文字列で持ち、
# 判定の直前に IFS の単語分割で一度に配列にする。置換（$( )・` `）から戻るときは、
# 置換の中の segment の文字列を外側の segment に足し、置換の中の語も外側の引数として
# 判定に入れる（rm -rf $(echo /) を止めるため）。
#
# 走査器は文字列を1回だけ通す（各周回で必ず位置が進む）。扱うのは、引用符（'…'・"…"・
# $'…'）、$( )（文脈を積んで同じ走査で segment にする）、` `（bash と同じく、先に閉じの ` までを
# 切り出し、\ を解いてから、その文字列を走査する。#858）、$(( )) と (( )) と $[ ]
# （算術式。中の $( ) と ` ` だけ見る。)) が隣り合って閉じない $(( と (( は、bash と同じくコマンドとして
# 読む。#858）、配列の添字（a[…]= と a=([…]=…)。中の $( ) と ` ` だけ見る。#858）、
# ${ }（引用符と ${ の入れ子を追い、1 token に残す。中の $( ) は見る）、# の注釈（語の先頭だけ）、
# heredoc（区切り語の引用の有無・<<- のタブ・
# 引用なしの本文の \ と改行の連結）、転送（演算子と相手を token から除く）、\ と改行の連結
# である。変数・glob・標準入力・alias で決まる対象や brace expansion などは扱わない（careful-operations-rule
# で、エージェントが自分で止める）。
#
# bash 3.2 で動く書き方に限る（declare -A・mapfile・負の添字・${var,,} は使わない）。
# 空になりうる配列は ${arr[@]+"${arr[@]}"} の形で展開する（3.2 の set -u 対策）。

CMD_MAX_DEPTH=8         # shell -c / eval の入れ子の深さの上限（列の長さには上限を置かない）
CMD_MAX_NEST=32         # $( ) などの文脈の入れ子の深さの上限（超えたら nesting-limit で止める）
# 極端に長い1行は読み取らずに止める。読み取りは語の数に比例するが、短い語を
# 大量に並べた1行は 64 KB で bash 3.2 でも数秒かかり、ホストの時間切れ（判定を捨てて通す）
# から遠ざけるために上限を置く。既知の名前を含まない行は走査しないので、この上限に
# かからない。
CMD_MAX_LEN=65536
# 1つの単純コマンドに現れる git と shell の名前の数の上限。この2つは、後ろに続くオプションの
# 読み方が名前の位置で変わるので、名前ごとに後ろの引数を読み直す。上限が無いと、名前を何千回も
# 並べた1行が長さの2乗で遅くなる（#436）。ほかの名前は1回の読み取りで済むので数えない。
CMD_MAX_RESCANS=256

# 早い経路の正規表現。既知の名前の文字の間に、引用符・\・改行・$ が挟まっていても当てる
# （r\m・"r"m・r$'m'・r\<改行>m をすり抜けさせない）。sh は bash/zsh/dash/ksh も含む。
_CMD_Q=$'[\'"\\\\\n$]*'
CMD_FAST_RE="r${_CMD_Q}m|c${_CMD_Q}h${_CMD_Q}m${_CMD_Q}o${_CMD_Q}d|c${_CMD_Q}h${_CMD_Q}o${_CMD_Q}w${_CMD_Q}n|m${_CMD_Q}k${_CMD_Q}f${_CMD_Q}s|d${_CMD_Q}d|g${_CMD_Q}i${_CMD_Q}t|e${_CMD_Q}v${_CMD_Q}a${_CMD_Q}l|s${_CMD_Q}h"

# 走査器は、解釈の要らない文字の並びを窓（_C_WIN バイト）ごとにまとめて進む。1文字ずつ
# token に足すと長い token で2乗の時間がかかるためで、窓を区切るのは残りの文字列を毎回
# 写す費用を抑えるため。状態ごとの「解釈の要らない文字」は次のとおり。
_C_WIN=256
# bash の ${s:i:…} は毎回 s 全体の長さを数える（長い行では1文字読むたびに全体を舐める）。
# そこで s の一部を _C_BUF バイトの buf に写し、読むのは buf だけにする。写し直しは
# _C_BUF - _C_WIN バイトごとなので、全体の費用は語の数に比例する。
_C_BUF=1024
_C_RE_SQ=$'^[^\']*'                          # 単一引用符の中: ' 以外
_C_RE_AN=$'^[^\\\']*'                        # $'…' の中: \ と ' 以外
_C_RE_DQ=$'^[^\\"`$]*'                       # 二重引用符の中: \ " ` $ 以外
_C_RE_HD=$'^[^\\`$]*'                        # 引用なし heredoc の本文: \ ` $ 以外（" は文字）
_C_RE_AR=$'^[^()$`]*'                        # $(( )) / (( )) の中: ( ) $ ` 以外（中身は見ない）
_C_RE_AQ=$'^[^][$`]*'                        # $[ ] の中: [ ] $ ` 以外
_C_RE_BT=$'^[^\\`]*'                         # ` ` の中身の切り出し: \ ` 以外
_C_RE_VB=$'^[^}{$`"\'\\\\]*'                 # ${ } の中（引用の外）: } { $ ` " ' \ 以外
_C_RE_PL=$'^[^ \t\n\\\'"$`#&|;(){}!<>[]*'    # 引用符の外: 区切り・引用・転送などの記号と [ 以外
_C_SET_MT=$'\n\\\'"$`#&|;(){}!<>['            # 引用符の外で「語と空白だけの並び」を止める記号（空白とタブは含めない）
_C_RE_FC=$'^[^][(){}$\'"\\`]*'                # 対応する閉じを探すとき: 括弧と引用の記号・$・\ 以外
_C_RE_PB=$'^[^ \t\n\\\'"$`#&|;(){}!<>]*'     # _C_RE_PL に [ を含めたもの（添字の開きが来えない所で使う）
_C_RE_SB="^\\[[A-Za-z0-9_@*+./%:,^~?-]*\\]${_C_RE_PB#^}"   # どう読んでも同じになる [ … ]（a[1]=x・a[i+1]・[a-z]*）
_C_RE_ID='^[A-Za-z_][A-Za-z0-9_]*$'           # 変数名

# 区切りのバイトの候補（制御文字）。コマンド全文に現れないものを cmd_analyze が選ぶ。
_CMD_US_CANDIDATES=$'\037\036\035\034\001\002\003\004\005\006\016\017\020\021\022\023\024\025\026\027\030\031\032'
CMD_US=''

CMD_QUEUE=(); CMD_QDEPTH=(); CMD_QMODE=()
CMD_SEGS=(); CMD_TOKS=()
CMD_JUDGED=''           # segment の中で判定を済ませた名前（同じ名前は後ろの引数の部分集合なので1回で足りる）

# 既知の名前が1つも無い行は走査しない（早い経路）。文字列置換を使わず正規表現1回で見る
# （bash 3.2 の ${var//…} は一致が多いと極端に遅い）。
cmd_fast_skip() {
  if [[ "$1" =~ $CMD_FAST_RE ]]; then
    return 1
  fi
  return 0
}

# ---- 走査器の状態（cmd_scan の中だけで使う。関数の外から読まない） ----
# _C_SEG = いまの segment（token を CMD_US でつないだ文字列）。_C_SEGN = その token の数。
# _C_DEFER = この segment の置換の中の語（segment を閉じるときに末尾に足す）。
# 置換に入るとき、外側の _C_SEG・_C_DEFER・_C_TOK は写して積まず、外側の slot（_C_SL）の
# _C_PSEG・_C_PDEF・_C_PTOK の末尾へ足して空にする（いまの値は「slot の分 + 変数の分」）。
# 写して積むと、置換を密に並べた行で置換ごとに長い文字列を写し、長さの2乗以上に伸びる（#436）。
# slot は置換（p/b/r/q）ごとに1つで、${ } は外側の slot を使い続ける。_C_PIN は、その slot で
# 閉じた segment の語（置換を閉じるときに外側の「置換の中の語」へ足す）。
_C_TOK=''; _C_TOKQ=0; _C_SEG=''; _C_SEGN=0; _C_DEFER=''; _C_DEFERN=0; _C_Q=''; _C_DROP=0; _C_DEPTH=0; _C_CURDEPTH=0; _C_RD=0; _C_WB=1
_C_SL=0; _C_PSEG=(''); _C_PDEF=(''); _C_PTOK=(''); _C_PIN=(''); _C_PINN=(0)
_C_ST_SEGN=(); _C_ST_DEFERN=(); _C_ST_TOKQ=(); _C_ST_Q=(); _C_ST_KIND=(); _C_ST_DROP=(); _C_ST_RD=(); _C_ST_SL=()
# _C_HB = いまの文脈で積んだ heredoc が、待ち行列の何番目から始まるか。置換の中の改行で読むのは
# その置換の中で積んだ分だけで、外側の行の heredoc は、外側の改行まで待つ（#858）。
_C_HD_WORD=(); _C_HD_Q=(); _C_HD_STRIP=(); _C_HB=0; _C_ST_HB=()
# _C_CA = 開いている a=( の位置。「文脈の深さ:( の入れ子の数」を空白でつなぎ、末尾がいちばん内側。
# _C_AT・_C_NX = _cmd_find_close が見つけた閉じの位置と、その次の文字。_C_FCN = 探すのに使った歩数。
_C_CA=''; _C_AT=0; _C_NX=''; _C_FCN=0

# 今の token を segment に加える。転送の相手（_C_DROP=1）なら捨てる。
_cmd_tok_end() {
  if [[ "$_C_DROP" == 1 ]]; then
    if [[ -n "$_C_TOK" || "$_C_TOKQ" == 1 ]]; then
      _C_DROP=0
    fi
  elif [[ -n "$_C_TOK" || "$_C_TOKQ" == 1 ]]; then
    if (( _C_SEGN > 0 )); then _C_SEG+="$CMD_US${_C_PTOK[_C_SL]}$_C_TOK"; else _C_SEG="${_C_PTOK[_C_SL]}$_C_TOK"; fi
    _C_SEGN=$((_C_SEGN + 1))
  fi
  _C_TOK=''; _C_TOKQ=0; _C_PTOK[_C_SL]=''
  _C_WB=1
}

# 今の segment を閉じて登録する。置換の中の語（_C_DEFER）は segment の末尾に足す（外側の
# 語の並びと位置を崩さない。git の -C の値や subcommand の位置が置換の中の語で消費されないため）。
_cmd_seg_end() {
  _cmd_tok_end
  if (( _C_DEFERN > 0 )); then
    if (( _C_SEGN > 0 )); then _C_SEG+="$CMD_US${_C_PDEF[_C_SL]}$_C_DEFER"; else _C_SEG="${_C_PDEF[_C_SL]}$_C_DEFER"; fi
    _C_SEGN=$((_C_SEGN + _C_DEFERN))
  fi
  if (( _C_SEGN > 0 )); then
    _C_SEG="${_C_PSEG[_C_SL]}$_C_SEG"
    CMD_SEGS+=("$_C_SEG")
    if (( _C_SL > 0 )); then
      if (( _C_PINN[_C_SL] > 0 )); then _C_PIN[_C_SL]+="$CMD_US$_C_SEG"; else _C_PIN[_C_SL]="$_C_SEG"; fi
      _C_PINN[_C_SL]=$((_C_PINN[_C_SL] + _C_SEGN))
    fi
  fi
  _C_SEG=''; _C_SEGN=0; _C_DEFER=''; _C_DEFERN=0; _C_DROP=0
  _C_PSEG[_C_SL]=''; _C_PDEF[_C_SL]=''
}

# 置換や算術式や ${ } に入る。外側の状態を積む。
#   p = $( )  b = ` `  r = $(( )) / (( ))  q = $[ ]  v = ${ }
# p/b/r/q は新しい segment を始める。v は外側の語の続き（語に文字を足し続ける）。
# 入れ子が CMD_MAX_NEST を超えたら解析できないとして止める（深い入れ子は語の数を深さ倍にする）。
_cmd_push() { # $1 = 種類
  if (( _C_DEPTH >= CMD_MAX_NEST )); then
    deny "Command nesting too deep to analyze (substitutions nested over ${CMD_MAX_NEST} levels); blocked conservatively: $cmd" "nesting-limit"
  fi
  _C_ST_SEGN+=("$_C_SEGN"); _C_ST_DEFERN+=("$_C_DEFERN"); _C_ST_TOKQ+=("$_C_TOKQ"); _C_ST_SL+=("$_C_SL")
  _C_ST_Q+=("$_C_Q"); _C_ST_KIND+=("$1"); _C_ST_DROP+=("$_C_DROP"); _C_ST_RD+=("$_C_RD")
  if [[ "$1" != v ]]; then
    _C_PSEG[_C_SL]+="$_C_SEG"; _C_PDEF[_C_SL]+="$_C_DEFER"; _C_PTOK[_C_SL]+="$_C_TOK"
    _C_SL=$((_C_DEPTH + 1))
    _C_PSEG[_C_SL]=''; _C_PDEF[_C_SL]=''; _C_PTOK[_C_SL]=''; _C_PIN[_C_SL]=''; _C_PINN[_C_SL]=0
    _C_SEG=''; _C_SEGN=0; _C_DEFER=''; _C_DEFERN=0; _C_TOK=''; _C_TOKQ=0; _C_DROP=0
  fi
  _C_ST_HB+=("$_C_HB"); _C_HB=${#_C_HD_WORD[@]}
  _C_Q=''; _C_RD=0; _C_WB=1
  _C_DEPTH=$((_C_DEPTH + 1))
}

# 置換の閉じ。中身の最後の segment を閉じ、外側の状態に戻る。
# p/b/r/q: 中の segment（この slot で閉じたものだけ。さらに深い置換の語はそこに含まれている）
#   の語を外側の segment の「置換の中の語」に足す（中の語も外側の引数になる）。
#   置換を含んだ語は字面に $( ) や ` ` を残し引用扱いにする（絶対パスに見せない・既知の名前に当てない）。
#   外側の語・segment・置換の中の語の途中までは外側の slot に残っているので、変数は空から続ける。
# b: 中で積んで本文をまだ読んでいない heredoc は、bash と同じく、ここで終わったことにする（#858）。
# v: 語は続きなので segment は触らない。
_cmd_pop() {
  local k=$((_C_DEPTH - 1)) kind s
  kind="${_C_ST_KIND[k]}"
  if [[ "$kind" == v ]]; then
    _C_Q="${_C_ST_Q[k]}"; _C_RD="${_C_ST_RD[k]}"; _C_TOKQ=1
  else
    _cmd_seg_end
    s=$_C_SL; _C_SL="${_C_ST_SL[k]}"
    _C_SEG=''; _C_SEGN="${_C_ST_SEGN[k]}"; _C_DEFER=''; _C_DEFERN="${_C_ST_DEFERN[k]}"
    if (( _C_PINN[s] > 0 )); then
      if (( _C_DEFERN > 0 )); then _C_DEFER="$CMD_US${_C_PIN[s]}"; else _C_DEFER="${_C_PIN[s]}"; fi
      _C_DEFERN=$((_C_DEFERN + _C_PINN[s]))
    fi
    _C_PIN[s]=''; _C_PINN[s]=0
    _C_TOKQ=1
    case "$kind" in p) _C_TOK=')' ;; b) _C_TOK='`' ;; r) _C_TOK='))' ;; q) _C_TOK=']' ;; esac
    _C_Q="${_C_ST_Q[k]}"; _C_DROP="${_C_ST_DROP[k]}"; _C_RD="${_C_ST_RD[k]}"
  fi
  if [[ "$kind" == b ]]; then _cmd_heredoc_drop; fi
  _C_HB="${_C_ST_HB[k]}"
  unset '_C_ST_HB[k]' '_C_ST_SEGN[k]' '_C_ST_DEFERN[k]' '_C_ST_TOKQ[k]' '_C_ST_SL[k]' '_C_ST_Q[k]' '_C_ST_KIND[k]' '_C_ST_DROP[k]' '_C_ST_RD[k]'
  _C_DEPTH=$((_C_DEPTH - 1))
  _C_WB=0
}

# 以下の _cmd_* は _cmd_scan_text から呼ばれ、そのローカル変数 s（文字列）・n（長さ）・
# i（位置）・base・buf・line を動的スコープで読み書きする（bash の関数のローカル変数は
# 呼び出し先から見える）。

# buf が位置 i から $1 バイト先まで（または s の末尾まで）を含むようにする。
_cmd_fill() { # $1 = 必要なバイト数
  if (( i + $1 > base + ${#buf} && base + ${#buf} < n )); then
    base=$i; buf="${s:base:_C_BUF + $1}"
  fi
  return 0
}

# 位置を $1 に戻し、buf をそこから写し直す（buf は先へ進んでいることも、長い行を読んで広がっていることもある）。
_cmd_rewind() {
  i=$1; base=$1; buf="${s:base:_C_BUF}"
}

# 位置 i から続く「\ と改行」を読み飛ばす。bash は字句を読む前に取り除くので、演算子や $ の直後にも入る。
_cmd_skip_cont() {
  while _cmd_fill 4 && [[ "${buf:i-base:2}" == "\\"$'\n' ]]; do i=$((i + 2)); done
}

# バッククォートの中身を走査する（i は開きの ` の次。閉じの ` の次まで進める）。bash は、引用符や注釈や
# heredoc を見ずに、\ の付かない次の ` までを切り出し、\$ \` \\ と「\ と改行」を解いてから、その文字列を
# コマンドとして読む。同じ順で読まないと、中で開いた引用符・注釈・heredoc が閉じの ` を越えて、後ろの
# 行を飲み込む（#858）。二重引用符の中では \" も解く。閉じの ` が無ければ残り全部を中身とする。
_cmd_backtick() { # $1 = いまの状態（二重引用符の中なら "）
  local body='' piece='' ch nx
  while (( i < n )); do
    # _cmd_fill $((_C_WIN + 3)) と同じ（` ` を密に並べた行で効くので、関数呼び出しを省く）
    if (( i + _C_WIN + 3 > base + ${#buf} && base + ${#buf} < n )); then base=$i; buf="${s:base:_C_BUF + _C_WIN + 3}"; fi
    [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_BT ]]
    piece+="${BASH_REMATCH[0]}"; i=$((i + ${#BASH_REMATCH[0]}))
    ch="${buf:i-base:1}"
    if [[ "$ch" == '`' ]]; then break; fi
    if [[ "$ch" == "\\" ]]; then
      nx="${buf:i-base+1:1}"
      case "$nx" in
        '$'|'`'|"\\") piece+="$nx" ;;
        $'\n') ;;
        '"') if [[ "$1" == '"' ]]; then piece+='"'; else piece+='\"'; fi ;;
        *) piece+="\\$nx" ;;
      esac
      i=$((i + 2))
    fi
    # 1文字ずつ長い body に足すと長さの2乗の時間がかかるので、窓の大きさまで piece にためる
    if (( ${#piece} >= _C_WIN )); then body+="$piece"; piece=''; fi
  done
  i=$((i + 1))
  _cmd_push b
  if [[ -n "$body$piece" ]]; then _cmd_scan_text "$body$piece"; fi
  _cmd_pop
}

# 位置 i（開きの次）から、対応する閉じを探す。見つけたら位置を _C_AT に、その次の文字を _C_NX に入れて 0、
# 無ければ 1 を返す。i と buf は動かさない（同じ名前のローカル変数に写して使う）。bash が語の範囲を
# 決めるときと同じく、引用符と置換の中は飛ばし、注釈や heredoc は見ない。
# 歩数の合計に上限を置く。入れ子の (( は1段ごとに探し直すので、上限が無いと長さの2乗の時間がかかる。
_cmd_find_close() { # $1 = 開きの文字（引用符なら空）, $2 = 閉じの文字, $3 = 引用符と置換の入れ子の深さ
  local i=$i base=$base buf="$buf" lv="${3:-0}" rd=0 re="$_C_RE_FC" ch nx op cl
  if (( lv > CMD_MAX_NEST )); then
    deny "Command nesting too deep to analyze (substitutions nested over ${CMD_MAX_NEST} levels); blocked conservatively: $cmd" "nesting-limit"
  fi
  case "$2" in "'") re="$_C_RE_SQ" ;; '`') re="$_C_RE_BT" ;; esac
  while (( i < n )); do
    _C_FCN=$((_C_FCN + 1))
    if (( _C_FCN > CMD_MAX_LEN )); then
      deny "Too many nested parentheses or brackets to analyze; blocked conservatively: $cmd" "nesting-limit"
    fi
    _cmd_fill $((_C_WIN + 3))
    [[ "${buf:i-base:_C_WIN}" =~ $re ]]
    i=$((i + ${#BASH_REMATCH[0]}))
    ch="${buf:i-base:1}"; nx="${buf:i-base+1:1}"; i=$((i + 1))
    if [[ "$ch" == "$2" ]]; then
      if (( rd == 0 )); then _C_AT=$((i - 1)); _C_NX="$nx"; return 0; fi
      rd=$((rd - 1)); continue
    fi
    if [[ "$2" == "'" ]]; then continue; fi
    if [[ "$ch" == "\\" ]]; then i=$((i + 1)); continue; fi
    if [[ "$2" == '`' ]]; then continue; fi
    op=''; cl=''
    case "$ch" in
      '`'|'"') cl="$ch" ;;
      "'") if [[ "$2" != '"' ]]; then cl="'"; fi ;;
      '$') case "$nx" in '(') op='('; cl=')' ;; '{') op='{'; cl='}' ;; '[') op='['; cl=']' ;; esac ;;
      "$1") rd=$((rd + 1)) ;;
    esac
    if [[ -n "$cl" ]]; then
      if [[ "$ch" == '$' ]]; then i=$((i + 1)); fi
      if ! _cmd_find_close "$op" "$cl" $((lv + 1)); then return 1; fi
      i=$((_C_AT + 1))
    fi
  done
  return 1
}

# $(( か (( の中身（頭は $1）が算術式なら 0。bash は、中身の括弧の対応が取れて )) が隣り合って閉じるときだけ
# 算術式とし、それ以外（$((cmd) ) や ((cmd); cmd)）は、中の ( ) をサブシェルとして実行する（#858）。
# 閉じが無い行は構文の誤りで実行されないので、算術式としておく。
_cmd_is_arith() {
  local i=$1
  if _cmd_find_close '(' ')'; then [[ "$_C_NX" == ')' ]]; return; fi
  return 0
}

# $( か $(( を読む（i は $ の位置）。算術式の中（r と q）では、字面を語に足さない。
# 算術式でない $((…) …) は、bash が先に閉じの ) までを切り出してから読むので、同じ順で読む。中で開いた
# heredoc は、バッククォートと同じく、その中で終わる（$((1) + (2<<1)) の << を後ろの行まで持ち出さない。#858）。
# shellcheck disable=SC2016  # '$(' などは語の字面に残す文字列で、展開させない
_cmd_dollar_paren() {
  local lit='$(' kind=p at=-1 sub
  if [[ "${buf:i-base+2:1}" == '(' ]]; then
    if _cmd_is_arith $((i + 3)); then
      lit='$(('; kind=r
    else
      i=$((i + 2)); if _cmd_find_close '(' ')'; then at=$_C_AT; fi; i=$((i - 2))
    fi
  fi
  case "$st" in r|q) ;; *) _C_TOK+="$lit" ;; esac
  _cmd_push "$kind"; i=$((i + ${#lit}))
  if (( at >= 0 )); then
    sub="${s:i:at-i}"; i=$((at + 1))
    _cmd_scan_text "$sub"
    _cmd_heredoc_drop
    _cmd_pop
  fi
}

# いま a=( … ) の中（その ( ) の直下）なら 0。
_cmd_in_compound() {
  [[ -n "$_C_CA" && "$_C_CA" == *" $_C_DEPTH:$_C_RD" ]]
}

# 位置 i の [ が、bash が ] までを1語に読む添字の開きなら 0。コマンドの位置の a[ と、a=( の中の語の頭の [ である
# （echo a[ や declare a[ は違う）。前に並ぶ語は、予約語と代入だけであることを見る。
_cmd_at_subscript() {
  local us="$CMD_US" lead='then|do|else|elif|if|while|until|time|coproc'
  if [[ "$_C_TOKQ" != 0 || "$_C_DROP" != 0 || -n "${_C_PTOK[_C_SL]}" ]]; then return 1; fi
  if (( ${#_C_TOK} == 0 )); then _cmd_in_compound; return; fi
  # 長い語を [ のたびに写さないように、長さを先に見る（変数名がこの長さになることはない）
  if (( ${#_C_TOK} > _C_WIN )) || [[ ! "$_C_TOK" =~ $_C_RE_ID ]]; then return 1; fi
  if (( _C_SEGN == 0 )); then return 0; fi
  # 前の語をまとめて見直すので、数に上限を置く（上限が無いと、代入を並べた行で長さの2乗の時間がかかる）
  if (( _C_SEGN > CMD_MAX_RESCANS )); then return 1; fi
  lead="^(($lead|[A-Za-z_][A-Za-z0-9_]*(\\[[^$us]*\\])?\\+?=[^$us]*)$us)*\$"
  [[ "${_C_PSEG[_C_SL]}$_C_SEG$us" =~ $lead ]]
}

# [ を読む（i は [ の位置）。添字なら ] までを1語の続きとし、中身は $( ) と ` ` だけ見る。中の << や # を
# heredoc や注釈と読むと、後ろの行を飲み込む（#858）。
_cmd_bracket() {
  local at sub
  _C_WB=0
  if [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_SB ]]; then
    _C_TOK+="${BASH_REMATCH[0]}"; i=$((i + ${#BASH_REMATCH[0]}))
    return 0
  fi
  i=$((i + 1))
  if _cmd_at_subscript && _cmd_find_close '[' ']'; then
    at=$_C_AT; sub="${s:i:at-i}"; i=$((at + 1))
    _C_TOK+='['; _cmd_push q; _C_Q=h
    _cmd_scan_text "$sub"
    _C_TOK=''; _C_TOKQ=0
    _cmd_pop
  else
    # この語にはもう [ があるので、後ろの [ が添字の開きになることはない。まとめて進む
    _cmd_fill $((_C_WIN + 3))
    [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_PB ]]
    _C_TOK+="[${BASH_REMATCH[0]}"; i=$((i + ${#BASH_REMATCH[0]}))
  fi
}

# 今の token が数字だけなら fd 番号（2>&1 の 2）なので捨てる。それ以外は普通に終える。
_cmd_tok_fd_end() {
  if [[ "$_C_TOKQ" == 0 && "$_C_TOK" =~ ^[0-9]+$ ]]; then
    _C_TOK=''; _C_TOKQ=0
  else
    _cmd_tok_end
  fi
}

# 転送の演算子を読み飛ばし、相手の token を捨てる印を立てる（i は演算子の先頭）。
# << は heredoc、<<< は here-string。相手が ( なら process substitution で、入れ子の文脈として走査する。
_cmd_redirect() {
  local op="${buf:i-base:1}"
  _cmd_tok_fd_end
  case "$op" in
    '&')
      i=$((i + 2))
      if [[ "${buf:i-base:1}" == '>' ]]; then i=$((i + 1)); fi
      ;;
    '>')
      i=$((i + 1))
      case "${buf:i-base:1}" in '>'|'|'|'&') i=$((i + 1)) ;; esac
      ;;
    '<')
      i=$((i + 1)); _cmd_skip_cont
      case "${buf:i-base:1}" in
        '<')
          i=$((i + 1)); _cmd_skip_cont
          # a=( … ) の中に heredoc は書けない（構文の誤りになり、次の行から実行が続く）
          if _cmd_in_compound; then return 0; fi
          if [[ "${buf:i-base:1}" == '<' ]]; then i=$((i + 1)); _C_DROP=1; else _cmd_heredoc_start; fi
          return 0
          ;;
        '>'|'&') i=$((i + 1)) ;;
      esac
      ;;
  esac
  if [[ "${buf:i-base:1}" == '(' ]]; then
    _C_TOK+="$op("; _cmd_push p; i=$((i + 1))
    return 0
  fi
  _C_DROP=1
}

# heredoc の区切り語を読み、待ち行列に積む（i は << の次の位置）。区切り語には token と同じ
# 引用の規則（'…'・"…"・$"…"・$'…'・\）を当てる。引用符か \ が1つでもあれば「引用あり」とし、
# 値は引用を解いたものにする（空も有効）。\ と改行は連結で引用ではない。
# 置換（$( )・` `・${ }・$[ ]・<( )・>( )）を含む区切り語と、\' と \\ 以外の \ を含む $'…' は、ここで止める。
# bash はこれも1つの語として読み、値は版で変わる（$( x  y ) は 5.2 で $(x y) になり、\u は 3.2 では
# 解かない）。値を取り違えると、実行される行を本文と見て通してしまう（#858）。
# shellcheck disable=SC2016  # '$(' '${' などは字面と比べる文字列で、展開させない
_cmd_heredoc_start() {
  local strip=0 word='' wq=0 ch nx at
  if [[ "${buf:i-base:1}" == '-' ]]; then strip=1; i=$((i + 1)); fi
  while _cmd_skip_cont && [[ "${buf:i-base:1}" == ' ' || "${buf:i-base:1}" == $'\t' ]]; do i=$((i + 1)); done
  while (( i < n )); do
    _cmd_fill 3
    ch="${buf:i-base:1}"
    case "$ch" in
      ' '|$'\t'|$'\n'|';'|'|'|'&'|'('|')') break ;;
      '<'|'>')
        at=$i; i=$((i + 1)); _cmd_skip_cont
        if [[ "${buf:i-base:1}" == '(' ]]; then _cmd_heredoc_unreadable; fi
        _cmd_rewind "$at"; break
        ;;
      '`') _cmd_heredoc_unreadable ;;
      "'")
        wq=1; i=$((i + 1))
        while (( i < n )) && _cmd_fill 3 && [[ "${buf:i-base:1}" != "'" ]]; do word+="${buf:i-base:1}"; i=$((i + 1)); done
        i=$((i + 1))
        ;;
      '"')
        wq=1; i=$((i + 1))
        while (( i < n )) && _cmd_fill 3 && [[ "${buf:i-base:1}" != '"' ]]; do
          ch="${buf:i-base:1}"; nx="${buf:i-base+1:1}"
          case "$ch$nx" in
            '`'*|'$('|'${'|'$[') _cmd_heredoc_unreadable ;;
            "\\"$'\n') i=$((i + 2)); continue ;;
            "\\"[\$\`\"\\]) ch="$nx"; i=$((i + 1)) ;;
          esac
          word+="$ch"; i=$((i + 1))
        done
        i=$((i + 1))
        ;;
      '$')
        i=$((i + 1)); _cmd_skip_cont
        case "${buf:i-base:1}" in
          '('|'{'|'[') _cmd_heredoc_unreadable ;;
          '$') word+='$$'; i=$((i + 1)) ;;
          '"') ;;
          "'")
            wq=1; i=$((i + 1))
            while (( i < n )) && _cmd_fill 3 && [[ "${buf:i-base:1}" != "'" ]]; do
              ch="${buf:i-base:1}"
              if [[ "$ch" == "\\" ]]; then
                i=$((i + 1)); ch="${buf:i-base:1}"
                case "$ch" in "'"|"\\") ;; *) _cmd_heredoc_unreadable ;; esac
              fi
              word+="$ch"; i=$((i + 1))
            done
            i=$((i + 1))
            ;;
          *) word+='$' ;;
        esac
        ;;
      "\\")
        if [[ "${buf:i-base+1:1}" == $'\n' ]]; then i=$((i + 2)); else wq=1; word+="${buf:i-base+1:1}"; i=$((i + 2)); fi
        ;;
      *) word+="$ch"; i=$((i + 1)) ;;
    esac
  done
  _C_HD_WORD+=("$word"); _C_HD_Q+=("$wq"); _C_HD_STRIP+=("$strip")
}

# 値を求められない区切り語で止める。
_cmd_heredoc_unreadable() {
  deny "Heredoc delimiter too complex to analyze (a substitution or an escape inside it); use a plain word such as 'EOF'. Blocked conservatively: $cmd" "unanalyzable"
}

# いまの文脈で積んだ heredoc を、待ち行列から捨てる（末尾から外すので、配列に穴は空かない）。
_cmd_heredoc_drop() {
  local k=${#_C_HD_WORD[@]}
  while (( k > _C_HB )); do
    k=$((k - 1))
    unset '_C_HD_WORD[k]' '_C_HD_Q[k]' '_C_HD_STRIP[k]'
  done
}

# i から次の改行の手前までを line に入れ、i を改行の次へ進める（改行が無ければ末尾まで）。
# buf の中で探し、足りなければ窓を倍にして写し直す（残り全文は写さない）。
_cmd_next_line() {
  local need=$_C_WIN rest
  while :; do
    _cmd_fill "$need"
    rest="${buf:i-base}"
    if [[ "$rest" == *$'\n'* ]]; then
      line="${rest%%$'\n'*}"; i=$((i + ${#line} + 1)); return 0
    fi
    if (( base + ${#buf} >= n )); then
      line="$rest"; i=$n; return 0
    fi
    need=$((need * 2))
  done
}

# 行末の \ の数が奇数なら 0（次の行と連結する）、偶数なら 1。
_cmd_odd_trailing_backslash() {
  local t="$1" cnt=0
  while [[ "$t" == *"\\" ]]; do t="${t%"\\"}"; cnt=$((cnt + 1)); done
  if (( cnt % 2 == 1 )); then return 0; fi
  return 1
}

# i を、本文の行の頭から区切り語の直後まで進める。引用なしの本文では、途中の「\ と改行」も読み飛ばす
# （連結した行の長さからは元の位置を求められないので、元の文字列をたどる）。
_cmd_skip_word() { # $1 = 区切り語の長さ, $2 = <<- なら 1, $3 = 引用ありなら 1
  local left=$1 tabs=$2
  while :; do
    if (( $3 == 0 )); then _cmd_skip_cont; else _cmd_fill 3; fi
    if (( tabs == 1 )) && [[ "${buf:i-base:1}" == $'\t' ]]; then i=$((i + 1)); continue; fi
    tabs=0
    if (( left == 0 )); then return 0; fi
    i=$((i + 1)); left=$((left - 1))
  done
}

# 改行の直後に、いまの文脈で積んだ heredoc の本文を順に読む（i は本文の先頭）。
# 区切り語の行（<<- なら、そのままの行と、先頭のタブを除いた行の両方を比べる）まで。無ければ残り全部が本文。
# 引用ありの本文はデータで何もしない。引用なしの本文は \ と改行を連結してから区切り語と
# 比べ、本文全体を「データの中の $( ) と ` ` だけ実行される」モード（h）で列に積む。
# $( ) と <( ) の直下では、区切り語で始まり後ろに ) がある行（EOF) など）も本文の終わりで、bash は区切り語の
# 直後からコマンドとして読み直す。続く heredoc がまだあるときは、残りの読み方が版で違うので止める（#858）。
_cmd_heredoc_bodies() {
  local k=$_C_HB cnt=${#_C_HD_WORD[@]} word wq strip line cmp body tab=$'\t' paren=0 at
  if (( _C_DEPTH > 0 )) && [[ "${_C_ST_KIND[_C_DEPTH-1]}" == p ]]; then paren=1; fi
  while (( k < cnt )); do
    word="${_C_HD_WORD[k]}"; wq="${_C_HD_Q[k]}"; strip="${_C_HD_STRIP[k]}"
    body=''
    while (( i < n )); do
      at=$i
      _cmd_next_line
      if (( wq == 0 )); then
        while (( i < n )) && _cmd_odd_trailing_backslash "$line"; do
          cmp="${line%"\\"}"; _cmd_next_line; line="$cmp$line"
        done
      fi
      cmp="$line"
      if (( strip == 1 )); then cmp="${cmp#"${cmp%%[!"$tab"]*}"}"; fi
      if [[ "$cmp" == "$word" || "$line" == "$word" ]]; then break; fi
      if (( paren == 1 )) && [[ "$cmp" == "$word"*')'* ]]; then
        if (( k + 1 < cnt )); then
          deny "Heredoc closed by its delimiter followed by ')' while another heredoc is still open; put each delimiter alone on its line. Blocked conservatively: $cmd" "unanalyzable"
        fi
        _cmd_rewind "$at"; _cmd_skip_word "${#word}" "$strip" "$wq"
        break
      fi
      if (( wq == 0 )); then body+="$line"$'\n'; fi
    done
    if (( wq == 0 )) && [[ "$body" == *"\$("* || "$body" == *'`'* ]]; then
      CMD_QUEUE+=("$body"); CMD_QDEPTH+=("$_C_CURDEPTH"); CMD_QMODE+=(h)
    fi
    k=$((k + 1))
  done
  _cmd_heredoc_drop
}

# 文字列を1回走査して segment を登録する。$2 はこの文字列の入れ子の深さ、$3 はモード
# （'' = コマンド行 / h = 引用なし heredoc の本文。h では外側はデータで、$( ) と ` ` の中
# だけがコマンドになる）。
# LC_ALL=C はこの関数の中だけ（バイト単位の走査にして 3.2 でも速くする。判定するのは
# ASCII の構文だけなので、UTF-8 の文字をバイトで扱っても壊れない）。
# shellcheck disable=SC2016  # '$(' '${' などは語の字面に残す文字列で、展開させない
cmd_scan() {
  local LC_ALL=C
  _C_CURDEPTH="$2"
  _C_TOK=''; _C_TOKQ=0; _C_SEG=''; _C_SEGN=0; _C_DEFER=''; _C_DEFERN=0; _C_Q="${3:-}"; _C_DROP=0; _C_DEPTH=0; _C_RD=0; _C_WB=1
  _C_SL=0; _C_PSEG=(''); _C_PDEF=(''); _C_PTOK=(''); _C_PIN=(''); _C_PINN=(0)
  _C_ST_SEGN=(); _C_ST_DEFERN=(); _C_ST_TOKQ=(); _C_ST_Q=(); _C_ST_KIND=(); _C_ST_DROP=(); _C_ST_RD=(); _C_ST_SL=()
  _C_HD_WORD=(); _C_HD_Q=(); _C_HD_STRIP=(); _C_HB=0; _C_ST_HB=(); _C_CA=''
  _cmd_scan_text "$1"
  # h モードの外側（heredoc の本文そのもの）はデータなので segment にしない。
  if [[ "$_C_Q" == h ]]; then _C_TOK=''; _C_TOKQ=0; _C_SEG=''; _C_SEGN=0; _C_DEFER=''; _C_DEFERN=0; fi
  _cmd_seg_end
}

# 走査の本体。いまの状態のまま $1 を最後まで読む。` ` の中身（解いた文字列）も _cmd_backtick が
# ここへ渡す。位置と文字列はこの関数のローカル変数なので、戻れば外側の続きから読める。
# shellcheck disable=SC2016  # '$(' '${' などは語の字面に残す文字列で、展開させない
_cmd_scan_text() {
  local s="$1" n i=0 base=0 buf c nx k st line chunk run joined oldifs flags depth=$_C_DEPTH
  local -a words
  n=${#s}
  buf="${s:0:_C_BUF}"
  while (( i < n )); do
    # _cmd_fill $((_C_WIN + 3)) と同じ（1周ごとの関数呼び出しを省く）
    if (( i + _C_WIN + 3 > base + ${#buf} && base + ${#buf} < n )); then base=$i; buf="${s:base:_C_BUF + _C_WIN + 3}"; fi
    # いまの状態。引用の中はその引用、引用の外で算術式や ${ } の中ならその種類、それ以外は引用の外。
    st="$_C_Q"
    if [[ -z "$st" ]] && (( _C_DEPTH > 0 )); then
      case "${_C_ST_KIND[_C_DEPTH-1]}" in r) st=r ;; q) st=q ;; v) st=v ;; esac
    fi
    # 引用符の外で、語の途中でも転送の相手待ちでもなければ、「語と空白だけの並び」を窓ごとに
    # まとめて IFS の単語分割で語にする（C で動く）。短い語を大量に並べた行でも費用は窓の数に比例する。
    # 語が空かは ${#_C_TOK} で見る（"$_C_TOK" と書くと周回ごとに長い語を写し、長さの2乗になる。#436）
    if [[ -z "$st" && "$_C_TOKQ" == 0 && "$_C_DROP" == 0 ]] && (( ${#_C_TOK} == 0 )); then
      chunk="${buf:i-base:_C_WIN}"
      run="${chunk%%["$_C_SET_MT"]*}"
      # 並びが空白で終わっていなければ、最後の語は途中で切れている（窓の端か、\ $ ' " などの
      # 語の続きの記号で止まった）ので、最後の空白まで戻し、その語は普通の経路に任せる
      case "$run" in *[$' \t']) ;; *) run="${run%"${run##*[ $'\t']}"}" ;; esac
      if (( ${#run} > 0 )); then
        oldifs="$IFS"; flags="$-"
        IFS=$' \t'; set -f
        # shellcheck disable=SC2206  # 空白で意図して単語分割する
        words=($run)
        case "$flags" in *f*) ;; *) set +f ;; esac
        IFS="$CMD_US"; joined="${words[*]+"${words[*]}"}"; IFS="$oldifs"
        if (( ${#words[@]} > 0 )); then
          if (( _C_SEGN > 0 )); then _C_SEG+="$CMD_US$joined"; else _C_SEG="$joined"; fi
          _C_SEGN=$((_C_SEGN + ${#words[@]}))
        fi
        _C_WB=1
        i=$((i + ${#run})); continue
      fi
    fi
    # 解釈の要らない文字の並びは窓ごとにまとめて進む（上の _C_RE_*）。
    case "$st" in
      "'") [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_SQ ]] ;;
      a)   [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_AN ]] ;;
      '"') [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_DQ ]] ;;
      h)   [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_HD ]] ;;
      r)   [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_AR ]] ;;
      q)   [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_AQ ]] ;;
      v)   [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_VB ]] ;;
      *)   [[ "${buf:i-base:_C_WIN}" =~ $_C_RE_PL ]] ;;
    esac
    k=${#BASH_REMATCH[0]}
    if (( k > 0 )); then
      case "$st" in r|q) ;; *) _C_TOK+="${BASH_REMATCH[0]}" ;; esac
      _C_WB=0
      i=$((i + k)); continue
    fi
    c="${buf:i-base:1}"
    case "$st" in
      "'")
        _C_TOK+="$c"; i=$((i + 1))
        if [[ "$c" == "'" ]]; then
          _C_Q=''
          # ${ } の中の引用でなければ、引用符そのものは語の値に入れない
          if (( _C_DEPTH == 0 )) || [[ "${_C_ST_KIND[_C_DEPTH-1]}" != v ]]; then _C_TOK="${_C_TOK%\'}"; fi
        fi
        continue ;;
      a)
        if [[ "$c" == "\\" ]]; then
          nx="${buf:i-base+1:1}"
          case "$nx" in
            "'") _C_TOK+="'" ;;
            "\\") _C_TOK+="\\" ;;
            '') ;;
            *) _C_TOK+="\\$nx" ;;
          esac
          i=$((i + 2)); continue
        fi
        if [[ "$c" == "'" ]]; then _C_Q=''; else _C_TOK+="$c"; fi
        i=$((i + 1)); continue ;;
      '"'|h)
        case "$c" in
          "\\")
            nx="${buf:i-base+1:1}"
            case "$nx" in
              '$'|'`'|"\\") _C_TOK+="$nx"; i=$((i + 2)) ;;
              '"') if [[ "$st" == h ]]; then _C_TOK+='\"'; i=$((i + 2)); else _C_TOK+='"'; i=$((i + 2)); fi ;;
              $'\n') i=$((i + 2)) ;;
              *) _C_TOK+="\\"; i=$((i + 1)) ;;
            esac
            continue ;;
          '"')
            if [[ "$st" == h ]]; then
              _C_TOK+='"'
            else
              _C_Q=''
              # ${ } の中の引用なら引用符そのものも語の値に残す
              if (( _C_DEPTH > 0 )) && [[ "${_C_ST_KIND[_C_DEPTH-1]}" == v ]]; then _C_TOK+='"'; fi
            fi
            i=$((i + 1)); continue ;;
          '`') _C_TOK+='`'; i=$((i + 1)); _cmd_backtick "$st"; continue ;;
          '$')
            nx="${buf:i-base+1:1}"
            if [[ "$nx" == '(' ]]; then _cmd_dollar_paren; continue; fi
            if [[ "$nx" == '{' ]]; then _C_TOK+='${'; _cmd_push v; _C_TOKQ=1; i=$((i + 2)); continue; fi
            if [[ "$nx" == '[' ]]; then _C_TOK+='$['; _cmd_push q; i=$((i + 2)); continue; fi
            _C_TOK+='$'; i=$((i + 1)); continue ;;
          *) _C_TOK+="$c"; i=$((i + 1)); continue ;;
        esac ;;
      r|q)
        # 算術式の中。中身は見ず、$( ) と ` ` だけ拾う。括弧の入れ子を数え、)) か ] で抜ける。
        case "$c" in
          '('|'[') _C_RD=$((_C_RD + 1)); i=$((i + 1)) ;;
          ')'|']')
            if (( _C_RD > 0 )); then
              _C_RD=$((_C_RD - 1)); i=$((i + 1))
            else
              _cmd_pop
              if [[ "$c" == ')' && "${buf:i-base+1:1}" == ')' ]]; then i=$((i + 2)); else i=$((i + 1)); fi
            fi
            ;;
          '$')
            nx="${buf:i-base+1:1}"
            if [[ "$nx" == '(' ]]; then
              _cmd_dollar_paren
            elif [[ "$nx" == '[' ]]; then
              _cmd_push q; i=$((i + 2))
            else
              i=$((i + 1))
            fi
            ;;
          '`') i=$((i + 1)); _cmd_backtick '' ;;
          *) i=$((i + 1)) ;;
        esac
        continue ;;
      v)
        # ${ } の中（引用の外）。文字は語に足す。${ の入れ子を数え、} で抜ける。素の { は数えない。
        case "$c" in
          '}')
            _C_TOK+='}'; i=$((i + 1))
            if (( _C_RD > 0 )); then _C_RD=$((_C_RD - 1)); else _cmd_pop; fi
            ;;
          '$')
            nx="${buf:i-base+1:1}"
            if [[ "$nx" == '{' ]]; then _C_TOK+='${'; _C_RD=$((_C_RD + 1)); i=$((i + 2))
            elif [[ "$nx" == '(' ]]; then _cmd_dollar_paren
            elif [[ "$nx" == '[' ]]; then _C_TOK+='$['; _cmd_push q; i=$((i + 2))
            else _C_TOK+='$'; i=$((i + 1)); fi
            ;;
          '`') _C_TOK+='`'; i=$((i + 1)); _cmd_backtick '' ;;
          '"') _C_TOK+='"'; _C_Q='"'; i=$((i + 1)) ;;
          "'")
            # 外側が二重引用符の中なら、${ } の中の ' は文字（置換を無効にしない）
            _C_TOK+="'"; i=$((i + 1))
            if [[ "${_C_ST_Q[_C_DEPTH-1]}" != '"' ]]; then _C_Q="'"; fi
            ;;
          "\\") _C_TOK+="\\${buf:i-base+1:1}"; i=$((i + 2)) ;;
          *) _C_TOK+="$c"; i=$((i + 1)) ;;
        esac
        continue ;;
    esac
    # ここから引用符の外
    case "$c" in
      ' '|$'\t')
        # _cmd_tok_end と同じ（いちばん多く通る分岐なので関数呼び出しを省く）
        if [[ "$_C_DROP" == 1 ]]; then
          if [[ -n "$_C_TOK" || "$_C_TOKQ" == 1 ]]; then _C_DROP=0; fi
        elif [[ -n "$_C_TOK" || "$_C_TOKQ" == 1 ]]; then
          if (( _C_SEGN > 0 )); then _C_SEG+="$CMD_US${_C_PTOK[_C_SL]}$_C_TOK"; else _C_SEG="${_C_PTOK[_C_SL]}$_C_TOK"; fi
          _C_SEGN=$((_C_SEGN + 1))
        fi
        _C_TOK=''; _C_TOKQ=0; _C_PTOK[_C_SL]=''; _C_WB=1; i=$((i + 1))
        ;;
      $'\n')
        _cmd_seg_end; i=$((i + 1))
        if (( ${#_C_HD_WORD[@]} > _C_HB )); then _cmd_heredoc_bodies; fi
        ;;
      "\\")
        nx="${buf:i-base+1:1}"
        if [[ "$nx" == $'\n' ]]; then
          i=$((i + 2))
        elif [[ -z "$nx" ]]; then
          i=$((i + 1))
        else
          _C_TOK+="$nx"; _C_TOKQ=1; _C_WB=0; i=$((i + 2))
        fi
        ;;
      "'") _C_Q="'"; _C_TOKQ=1; _C_WB=0; i=$((i + 1)) ;;
      '"') _C_Q='"'; _C_TOKQ=1; _C_WB=0; i=$((i + 1)) ;;
      '$')
        nx="${buf:i-base+1:1}"
        case "$nx" in
          "'") _C_Q=a; _C_TOKQ=1; _C_WB=0; i=$((i + 2)) ;;
          '(') _cmd_dollar_paren ;;
          '{') _C_TOK+='${'; _cmd_push v; _C_TOKQ=1; i=$((i + 2)) ;;
          '[') _C_TOK+='$['; _cmd_push q; i=$((i + 2)) ;;
          *) _C_TOK+='$'; _C_WB=0; i=$((i + 1)) ;;
        esac
        ;;
      '`') _C_TOK+='`'; i=$((i + 1)); _cmd_backtick '' ;;
      '#')
        if (( _C_WB == 1 )); then
          _cmd_next_line; i=$((i - 1))
          if (( i < 0 )); then i=0; fi
          if [[ "${buf:i-base:1}" != $'\n' ]]; then i=$n; fi
        else
          _C_TOK+='#'; i=$((i + 1))
        fi
        ;;
      '&')
        nx="${buf:i-base+1:1}"
        case "$nx" in
          '&') _cmd_seg_end; i=$((i + 2)) ;;
          '>') _cmd_redirect ;;
          *) _cmd_seg_end; i=$((i + 1)) ;;
        esac
        ;;
      '|')
        _cmd_seg_end
        nx="${buf:i-base+1:1}"
        if [[ "$nx" == '|' || "$nx" == '&' ]]; then i=$((i + 2)); else i=$((i + 1)); fi
        ;;
      ';') _cmd_seg_end; i=$((i + 1)) ;;
      '(')
        if (( _C_WB == 1 )) && [[ "${buf:i-base+1:1}" == '(' ]] && _cmd_is_arith $((i + 2)); then
          # 行の先頭の (( … )) は算術式のコマンド
          _cmd_seg_end; _cmd_push r; i=$((i + 2))
        else
          # サブシェルか a=( の開き。置換の中では ( ) の入れ子を数え、対応する ) で置換を閉じない
          case "$_C_TOK" in *=) nx='=' ;; *) nx='' ;; esac
          _cmd_seg_end; _C_RD=$((_C_RD + 1)); i=$((i + 1))
          if [[ -n "$nx" ]]; then _C_CA+=" $_C_DEPTH:$_C_RD"; fi
        fi
        ;;
      ')')
        if (( _C_RD > 0 )); then
          if [[ -n "$_C_CA" ]]; then _C_CA="${_C_CA%" $_C_DEPTH:$_C_RD"}"; fi
          _C_RD=$((_C_RD - 1)); _cmd_seg_end
        elif (( _C_DEPTH > 0 )) && [[ "${_C_ST_KIND[_C_DEPTH-1]}" == p ]]; then
          _cmd_pop
        else
          _cmd_seg_end
        fi
        i=$((i + 1))
        ;;
      '[') _cmd_bracket ;;
      '{'|'}') _cmd_tok_end; _C_WB=0; i=$((i + 1)) ;;
      '!')
        if (( _C_WB == 1 )); then _C_WB=0; i=$((i + 1)); else _C_TOK+='!'; i=$((i + 1)); fi
        ;;
      '<'|'>') _cmd_redirect ;;
      *) _C_TOK+="$c"; _C_WB=0; i=$((i + 1)) ;;
    esac
  done
  # 閉じていない置換は、中身を segment として残し、外側へ戻ってから閉じる（外側を捨てない）。
  while (( _C_DEPTH > depth )); do _cmd_pop; done
}

# shell の token の後ろをオプションとして歩き、-c があればその文字列を列に積む（積んだら 0）。
# -- はオプションの終わり。-o X・+o X・-O X・+O X・--rcfile X・--init-file X は次も飛ばす。
# -c が無ければスクリプトファイルなので扱わない。
_cmd_shell_c() { # $1 = shell の token の位置, $2 = 深さ
  local seen=0 skip=0 t found='' hit=0
  for t in "${CMD_TOKS[@]:$1+1}"; do
    if (( skip == 1 )); then skip=0; continue; fi
    case "$t" in
      --) hit=1; break ;;
      -o|+o|-O|+O|--rcfile|--init-file) skip=1 ;;
      -c) seen=1 ;;
      --*) ;;
      -*c*) seen=1 ;;
      -*|+*) ;;
      *) found="$t"; hit=2; break ;;
    esac
  done
  if (( hit == 1 )); then
    # -- の次の語が文字列
    local after=0
    for t in "${CMD_TOKS[@]:$1+1}"; do
      if (( after == 1 )); then found="$t"; hit=2; break; fi
      if [[ "$t" == -- ]]; then after=1; fi
    done
  fi
  if (( seen == 1 && hit == 2 )); then
    CMD_QUEUE+=("$found"); CMD_QDEPTH+=("$(($2 + 1))"); CMD_QMODE+=('')
    return 0
  fi
  return 1
}

# eval の後ろの token を空白で連結して列に積む。
_cmd_eval() { # $1 = eval の位置, $2 = 深さ
  local joined='' t
  for t in "${CMD_TOKS[@]:$1+1}"; do
    if [[ -n "$joined" ]]; then joined+=" $t"; else joined="$t"; fi
  done
  if [[ -n "$joined" ]]; then
    CMD_QUEUE+=("$joined"); CMD_QDEPTH+=("$(($2 + 1))"); CMD_QMODE+=('')
  fi
}

# segment の token を CMD_TOKS に取り出し、既知の名前に一致する token を**すべて**判定の
# 関数に渡す。名前は先頭の \ を解いた後の値の basename で比べる。shell は、-c の
# 文字列を取れた最初の1つだけを列に積む（env -u bash sh -c '…' の bash のように文字列の
# 無いものは飛ばす）。eval は segment の最初の1つだけ。
# git と shell の名前が CMD_MAX_RESCANS 個を超えたら、解析できないとして止める。
# token の列は IFS の単語分割で一度に配列にする（C で動く）。末尾の空 token が落ちない
# ように番兵 x を足して後で外す。glob 展開は止める。
cmd_segment() { # $1 = segment（CMD_US でつないだ文字列）, $2 = 深さ, $3 = 判定の関数名
  local d="$2" judge="$3" i=0 name shell_done=0 last tok rescans=0
  local IFS="$CMD_US" flags="$-"
  set -f
  # shellcheck disable=SC2206  # IFS=CMD_US で意図して単語分割する
  CMD_TOKS=(${1}${CMD_US}x)
  case "$flags" in *f*) ;; *) set +f ;; esac
  IFS=$' \t\n'
  last=$((${#CMD_TOKS[@]} - 1))
  unset "CMD_TOKS[$last]"
  CMD_JUDGED=''
  # 添字で読まず順に歩く（bash 3.2 の配列は添字で読むと要素数に比例して遅い）
  for tok in "${CMD_TOKS[@]}"; do
    name="$tok"
    if [[ "$name" == */* ]]; then name="${name##*/}"; fi
    case "$name" in
      git|bash|sh|zsh|dash|ksh)
        rescans=$((rescans + 1))
        if (( rescans > CMD_MAX_RESCANS )); then
          deny "Too many git or shell names in one simple command for the safety hook to analyze (over ${CMD_MAX_RESCANS}); split it into smaller commands. Blocked conservatively." "too-many-names"
        fi
        ;;
    esac
    case "$name" in
      bash|sh|zsh|dash|ksh)
        if (( shell_done == 0 )) && _cmd_shell_c "$i" "$d"; then shell_done=1; fi
        ;;
      eval)
        if (( shell_done == 0 )); then shell_done=1; _cmd_eval "$i" "$d"; fi
        ;;
      rm|chmod|chown|dd|git|mkfs*)
        "$judge" "$i" "$name"
        ;;
    esac
    i=$((i + 1))
  done
  return 0
}

# 判定の関数が使う。同じ名前の判定を segment の中で1回に抑える（後ろに現れた同じ名前の
# 引数は、先に現れたものの引数の部分集合なので、先の判定で足りる。git の subcommand は
# 位置で決まるので git 自体は毎回見て、reset / clean / push の判定だけをここで1回にする）。
# shellcheck disable=SC2317  # 判定の関数（名前で間接に呼ばれる）から呼ばれる
cmd_once() { # $1 = 判定の鍵。初めてなら 0、済みなら 1
  case " $CMD_JUDGED " in *" $1 "*) return 1 ;; esac
  CMD_JUDGED+=" $1"
  return 0
}

# コマンド全文に現れない区切りのバイトを候補から選ぶ。全部現れる行は解析できないので deny。
cmd_pick_separator() {
  local i=0 c
  while (( i < ${#_CMD_US_CANDIDATES} )); do
    c="${_CMD_US_CANDIDATES:i:1}"
    if [[ "$1" != *"$c"* ]]; then CMD_US="$c"; return 0; fi
    i=$((i + 1))
  done
  deny "Command contains every control byte the hook uses as a separator; blocked conservatively: $cmd" "unanalyzable"
}

# 入口。列の深さが上限を超えたら「解析できない」として deny する（保守的）。
cmd_analyze() { # $1 = コマンド全文, $2 = 判定の関数名
  local judge="$2" qi=0 text d seg
  if (( ${#1} > CMD_MAX_LEN )); then
    deny "Command too long for the safety hook to analyze (${#1} > ${CMD_MAX_LEN}). If it writes a file, use your file-editing tool instead of a shell heredoc; otherwise split it into smaller commands. Blocked conservatively." "too-long"
  fi
  cmd_pick_separator "$1"
  CMD_QUEUE=("$1"); CMD_QDEPTH=(0); CMD_QMODE=(''); _C_FCN=0
  while (( qi < ${#CMD_QUEUE[@]} )); do
    text="${CMD_QUEUE[qi]}"; d="${CMD_QDEPTH[qi]}"
    if (( d > CMD_MAX_DEPTH )); then
      deny "Command nesting too deep to analyze (bash -c / eval); blocked conservatively: $cmd" "nesting-limit"
    fi
    CMD_SEGS=()
    cmd_scan "$text" "$d" "${CMD_QMODE[qi]}"
    qi=$((qi + 1))
    for seg in ${CMD_SEGS[@]+"${CMD_SEGS[@]}"}; do
      cmd_segment "$seg" "$d" "$judge"
    done
  done
  return 0
}
# --- shared-cmd end ---

# ---- block-destructive の判定（segment の token 配列 CMD_TOKS と既知の名前の位置を受ける） ----
# 以下の関数は cmd_analyze に名前で渡して間接に呼ばれるので、shellcheck には到達不能に見える。
# token は添字で読まず "${CMD_TOKS[@]:位置}" で順に歩く（bash 3.2 の配列は添字で読むと遅い）。

# rm の対象が危険か。末尾の / と先頭の ./ を落としてから見る。/ や ./ が何万も続く語でも
# 長さの2乗にならないように、64 文字ずつ落としてから残りを1つずつ落とす（#436）。
BD_SLASHES='////////////////////////////////////////////////////////////////'
BD_DOTSLASHES='././././././././././././././././././././././././././././././././'
# shellcheck disable=SC2317  # cmd_analyze から名前で間接に呼ばれる
bd_rm_target_danger() { # $1 = 対象。危険なら 0
  local t="$1"
  while [[ "$t" == *?"$BD_SLASHES" ]]; do t="${t%"$BD_SLASHES"}"; done
  while [[ "$t" == */ && "$t" != / ]]; do t="${t%/}"; done
  # 先頭の ./ を落とし、続く余分な / も落とす（.//node_modules は相対パスのまま）
  while [[ "$t" == "$BD_DOTSLASHES"?* ]]; do t="${t#"$BD_DOTSLASHES"}"; t="${t#"${t%%[!/]*}"}"; done
  while [[ "$t" == ./?* ]]; do t="${t#./}"; t="${t#"${t%%[!/]*}"}"; done
  if [[ "$t" =~ $SAFE_DIRS_RE ]]; then return 1; fi
  # shellcheck disable=SC2088,SC2016  # matching literal ~ and $HOME in command strings
  case "$t" in
    /*|.|..|'~'*|'$HOME'|'$HOME/'*|'${HOME}'|'${HOME}/'*) return 0 ;;
  esac
  return 1
}

# rm: -r/-R と -f がそろい、対象が1つでも危険なら deny。
# 安全ディレクトリだけなら何もしない（早期 allow はしない。後ろの segment も見る）。
# 同じ segment の rm は、最初の1つが呼ばれたときに、残りもまとめて1回の読み取りで判定する（#436）。
#   - フラグは -- の手前までにある。同じ -- の手前に現れた後ろの rm のフラグと対象は、先に見た rm の
#     ものの部分集合なので、別に判定しない。
#   - -- の後ろに現れた rm は、フラグを読み直す（env -u rm -- rm -rf / の2つ目を見るため）。
#   - 危険な対象は - で始まらないので、-- の前でも後ろでも対象である。
# shellcheck disable=SC2317  # cmd_analyze から名前で間接に呼ばれる
bd_check_rm() { # $1 = 最初の rm の位置
  local arg opts=1 has_r=0 has_f=0 danger=0
  for arg in "${CMD_TOKS[@]:$1+1}"; do
    case "$arg" in
      --) opts=0 ;;
      -*)
        if (( opts == 1 )); then
          case "$arg" in
            --recursive) has_r=1 ;;
            --force)     has_f=1 ;;
            *)
              if [[ "$arg" == *[rR]* ]]; then has_r=1; fi
              if [[ "$arg" == *f* ]]; then has_f=1; fi
              ;;
          esac
        fi
        ;;
      # 危険な対象は / . ~ $ のどれかで始まる（ほかは関数を呼ばずに飛ばす）
      [/.~\$]*) if bd_rm_target_danger "$arg"; then danger=1; fi ;;
    esac
    if (( has_r == 1 && has_f == 1 )); then
      if (( danger == 1 )); then deny "Destructive rm blocked: $cmd" "rm-destructive"; fi
    elif (( opts == 0 )); then
      case "$arg" in rm|*/rm) opts=1; has_r=0; has_f=0; danger=0 ;; esac
    fi
  done
  return 0
}

# chmod: 再帰（-R）と 777 と / で始まる対象がそろえば deny。
# shellcheck disable=SC2317  # cmd_analyze から名前で間接に呼ばれる
bd_check_chmod() {
  local t rec=0 mode=0 root=0
  for t in "${CMD_TOKS[@]:$1+1}"; do
    case "$t" in
      --recursive) rec=1 ;;
      -*R*) rec=1 ;;
      -*) ;;
      777) mode=1 ;;
      /*) root=1 ;;
    esac
  done
  if (( rec == 1 && mode == 1 && root == 1 )); then
    deny "Destructive chmod blocked: $cmd" "chmod-recursive-root"
  fi
  return 0
}

# chown: 再帰（-R）と / で始まる対象がそろえば deny。
# shellcheck disable=SC2317  # cmd_analyze から名前で間接に呼ばれる
bd_check_chown() {
  local t rec=0 root=0
  for t in "${CMD_TOKS[@]:$1+1}"; do
    case "$t" in
      --recursive) rec=1 ;;
      -*R*) rec=1 ;;
      -*) ;;
      /*) root=1 ;;
    esac
  done
  if (( rec == 1 && root == 1 )); then
    deny "Destructive chown blocked: $cmd" "chown-recursive-root"
  fi
  return 0
}

# mkfs*: /dev/ で始まる引数か、変数や置換の引数（$ で始まる）があれば位置にかかわらず deny。
# segment の先頭（コマンドの位置）に在って - で始まらない引数があるときも deny（イメージ
# ファイルへの mkfs を今までどおり止める）。名前だけでは止めない（command -v mkfs.ext4 や
# git grep mkfs.ext4 <file> を通す）。
# shellcheck disable=SC2317  # cmd_analyze から名前で間接に呼ばれる
bd_check_mkfs() {
  local pos="$1" t
  for t in "${CMD_TOKS[@]:$1+1}"; do
    case "$t" in
      /dev/*|'$'*) deny "Destructive mkfs blocked: $cmd" "mkfs" ;;
      -*) ;;
      *) if (( pos == 0 )); then deny "Destructive mkfs blocked: $cmd" "mkfs"; fi ;;
    esac
  done
  return 0
}

# dd: of=/dev/… があれば deny。
# shellcheck disable=SC2317  # cmd_analyze から名前で間接に呼ばれる
bd_check_dd() {
  local t
  for t in "${CMD_TOKS[@]:$1+1}"; do
    case "$t" in
      of=/dev/*) deny "Destructive dd blocked: $cmd" "dd-device" ;;
    esac
  done
  return 0
}

# git: git 自身のオプションを飛ばして subcommand を取る（-C・-c・--git-dir・--work-tree・
# --namespace・--config-env・--attr-source・--shallow-file・--super-prefix は次も飛ばす）。
# reset は --hard の token、clean は option の文字を集めて f・d・x がそろい dry-run でなければ
# deny。clean の -e / --exclude（省略形を含む）の値はフラグの文字として読まない。
# --no-dry-run は dry-run を打ち消す（後ろのものが勝つ）。
# shellcheck disable=SC2317  # cmd_analyze から名前で間接に呼ばれる
bd_check_git() {
  local t sub='' f=0 d=0 x=0 dry=0 letters skip=0 phase=opts
  for t in "${CMD_TOKS[@]:$1+1}"; do
    if (( skip == 1 )); then skip=0; continue; fi
    case "$phase" in
      opts)
        case "$t" in
          -C|-c|--git-dir|--work-tree|--namespace|--config-env|--attr-source|--shallow-file|--super-prefix) skip=1 ;;
          -*) ;;
          *)
            sub="$t"
            case "$sub" in
              reset) cmd_once git-reset || return 0; phase=reset ;;
              clean) cmd_once git-clean || return 0; phase=clean ;;
              *) return 0 ;;
            esac
            ;;
        esac
        ;;
      reset)
        if [[ "$t" == --hard ]]; then
          deny "Destructive git reset blocked: $cmd" "git-reset-hard"
        fi
        ;;
      clean)
        case "$t" in
          --) phase=after ;;
          --force) f=1 ;;
          --dry-run) dry=1 ;;
          --no-dry-run) dry=0 ;;
          --exclude=*|--e=*|--ex=*|--exc=*|--excl=*|--exclu=*|--exclud=*) ;;
          --exclude|--e|--ex|--exc|--excl|--exclu|--exclud) skip=1 ;;
          --*) ;;
          -?*)
            # 短オプションの束。e から後ろは除外パターンの値（無ければ次の token が値）
            letters="${t#-}"
            if [[ "$letters" == *e* ]]; then
              if [[ -z "${letters#*e}" ]]; then skip=1; fi
              letters="${letters%%e*}"
            fi
            if [[ "$letters" == *f* ]]; then f=1; fi
            if [[ "$letters" == *d* ]]; then d=1; fi
            if [[ "$letters" == *x* ]]; then x=1; fi
            if [[ "$letters" == *n* ]]; then dry=1; fi
            ;;
        esac
        ;;
      after) ;;
    esac
  done
  if [[ "$sub" == clean ]] && (( f == 1 && d == 1 && x == 1 && dry == 0 )); then
    deny "Destructive git clean blocked: $cmd" "git-clean-fdx"
  fi
  return 0
}

# shellcheck disable=SC2317  # cmd_analyze から名前で間接に呼ばれる
bd_judge() { # $1 = 既知の名前の token の位置, $2 = 正規化した名前
  case "$2" in
    rm)    cmd_once rm && bd_check_rm "$1" ;;
    chmod) cmd_once chmod && bd_check_chmod "$1" ;;
    chown) cmd_once chown && bd_check_chown "$1" ;;
    mkfs*) cmd_once mkfs && bd_check_mkfs "$1" ;;
    dd)    cmd_once dd && bd_check_dd "$1" ;;
    git)   bd_check_git "$1" ;;
  esac
  return 0
}

main() {
  local input cmd

  require_jq

  input="$(cat)"
  cmd="$(jq -r '.tool_input.command // .command' <<< "$input")"

  if [[ -z "$cmd" || "$cmd" == "null" ]]; then
    allow
  fi

  # 行に含まれる各単純コマンドを判定する（#429）。既知の名前が無い行は走査しない。
  if ! cmd_fast_skip "$cmd"; then
    cmd_analyze "$cmd" bd_judge
  fi

  # SQL は全文の部分一致のまま（README の陽性対照と heredoc 経由の psql の扱いを変えない）。
  shopt -s nocasematch
  if [[ "$cmd" =~ drop[[:space:]]+table ]] ||
     [[ "$cmd" =~ drop[[:space:]]+database ]] ||
     [[ "$cmd" =~ truncate[[:space:]]+table ]]; then
    shopt -u nocasematch
    deny "Destructive SQL blocked: $cmd" "sql-destructive"
  fi
  shopt -u nocasematch

  allow
}

main
