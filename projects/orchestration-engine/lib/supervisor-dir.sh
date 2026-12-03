# shellcheck shell=bash
# supervisor-dir.sh — 統括の名前（supervisor_name）の決まりと、統括ごとの作業層の置き場（#671・source 専用）
#
# 設計の正本は projects/orchestration-engine/docs/plans/2026-11-30-plan-671-multi-supervisor.md（DJ-2・DJ-5・DJ-16）。
#
# 同じワークスペースに統括が複数いても、統括の文書（引き継ぎ文書・席の宣言・判断ボードのデータと台帳・見取り図）が
# 混ざらないように、名前のある統括は作業層の下の統括ごとのフォルダを使う。名前の無い統括は、いまの置き場
# （<workspace>/.oe）のままにする。統括が1人のときは名前を付けなくてよいので、いまの使い方は変わらない。
#
#   名前の無い統括   <workspace>/.oe
#   名前のある統括   <workspace>/.oe/supervisors/<supervisor_name>
#
# 名前の形（DJ-2）: 英小文字で始まり、英小文字・数字・`-` が続く24文字まで（^[a-z][a-z0-9-]{0,23}$）。
#   大文字を使わないのは、macOS の既定のファイルシステムが大文字と小文字を区別せず、`Epic` と `epic` が同じフォルダに
#   なるため。`_` を使わないのは、判断ボードのカードの key で名前の区切りに `_` を使うため（`sup_<名前>_…`）。
#   `cockpit`（名前の無い統括の登記の label と重なる）と、`i` と数字だけの名前（子の問いの key の前置き `i<issue>_` と
#   重なる）は断る。
#
# 提供する関数:
#   oe_supervisor_name_valid <名前>                 — 使える名前なら 0。使えなければ 1 で、理由を stderr に1行
#   oe_supervisor_dir <workspace> [<名前>]           — 統括の作業層の置き場を出す（名前が不正なら rc 2）
#   oe_supervisor_name_of_board <席の宣言のパス>     — 席の宣言が統括ごとのフォルダの中にあればその名前、無ければ空
#   oe_supervisor_workspace_of_board <席の宣言のパス> — 席の宣言のパスから workspace を出す（最も近い `.oe` の親。無ければ rc 1）
#   oe_supervisor_board_matches <席の宣言のパス> <lease の名前> — 席の宣言の置き場と lease の名前が合えば 0、合わなければ 1（DJ-16）
#
# シェルオプションに正しさを依存させない（bash 3.2 でも同じに動く書き方にする）。

OE_SUPERVISOR_DIRNAME="supervisors"
_OE_SUPERVISOR_NAME_RE='^[a-z][a-z0-9-]{0,23}$'
_OE_SUPERVISOR_ISSUE_RE='^i[0-9]+$'

oe_supervisor_name_valid() {
  local n="${1-}"
  if [ -z "$n" ]; then
    echo "統括の名前が空です" >&2; return 1
  fi
  # [[ =~ ]] の $ は文字列の終わりに当たる（行の終わりではない）ので、改行を含む名前も止まる。
  if ! [[ "$n" =~ $_OE_SUPERVISOR_NAME_RE ]]; then
    echo "統括の名前「${n}」は使えません（英小文字で始まり、英小文字・数字・- が続く24文字まで）" >&2; return 1
  fi
  if [ "$n" = "cockpit" ]; then
    echo "統括の名前に cockpit は使えません（名前の無い統括の label と重なる）" >&2; return 1
  fi
  if [[ "$n" =~ $_OE_SUPERVISOR_ISSUE_RE ]]; then
    echo "統括の名前「${n}」は使えません（子の問いの key の前置き i<issue>_ と重なる）" >&2; return 1
  fi
  return 0
}

oe_supervisor_dir() {
  local ws="${1:-}" n="${2-}"
  [ -n "$ws" ] || return 2
  if [ -z "$n" ]; then
    printf '%s/.oe' "${ws%/}"; return 0
  fi
  oe_supervisor_name_valid "$n" 2>/dev/null || return 2
  printf '%s/.oe/%s/%s' "${ws%/}" "$OE_SUPERVISOR_DIRNAME" "$n"
}

# パスを正規化する（実装SO の指摘・`..` や `.` で名前の判定をすり抜けないように）。相対のパスは cwd を前に付ける。
# 親のディレクトリがあれば実のパス（cd -P）に直し、無ければ文字の上で `.` と `..` を畳む（読めない席の宣言でも名前を決められるように）。
_oe_supervisor_lexnorm() {
  local rest="${1#/}" seg out=""
  while :; do
    case "$rest" in
      */*) seg="${rest%%/*}"; rest="${rest#*/}" ;;
      *)   seg="$rest"; rest="" ;;
    esac
    case "$seg" in
      ''|.) ;;
      ..)   out="${out%/*}" ;;
      *)    out="${out}/${seg}" ;;
    esac
    [ -n "$rest" ] || break
  done
  printf '%s' "${out:-/}"
}
_oe_supervisor_abs() {
  local p="${1:-}" d b r
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  p="$(_oe_supervisor_lexnorm "$p")"
  d="$(dirname "$p")"; b="$(basename "$p")"
  if r="$(cd "$d" 2>/dev/null && pwd -P)"; then
    printf '%s/%s' "${r%/}" "$b"
  else
    printf '%s' "$p"
  fi
}

oe_supervisor_name_of_board() {
  local b re
  [ -n "${1:-}" ] || return 0
  b="$(_oe_supervisor_abs "$1")"
  # `.oe/supervisors/<名前>/` の下にあれば、その <名前>。最も深い一致を採る（.* は貪欲）。
  re="^.*/\\.oe/${OE_SUPERVISOR_DIRNAME}/([^/]+)/"
  if [[ "$b" =~ $re ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
  fi
  return 0
}

oe_supervisor_workspace_of_board() {
  local b re
  [ -n "${1:-}" ] || return 1
  b="$(_oe_supervisor_abs "$1")"
  re='^(.*)/\.oe/'
  if [[ "$b" =~ $re ]] && [ -n "${BASH_REMATCH[1]}" ]; then
    printf '%s' "${BASH_REMATCH[1]}"; return 0
  fi
  return 1
}

oe_supervisor_board_matches() {
  local board="${1:-}" lname="${2-}" bname
  [ -n "$board" ] || return 2
  bname="$(oe_supervisor_name_of_board "$board")"
  if [ "$bname" = "$lname" ]; then return 0; fi
  if [ -n "$bname" ]; then
    echo "席の宣言（${board}）は統括「${bname}」のフォルダにありますが、lease の統括の名前は「${lname:-なし}」です" >&2
  else
    echo "席の宣言（${board}）は統括ごとのフォルダの外にありますが、lease の統括の名前は「${lname}」です（名前のある統括の席の宣言は .oe/${OE_SUPERVISOR_DIRNAME}/${lname}/ に置く）" >&2
  fi
  return 1
}
