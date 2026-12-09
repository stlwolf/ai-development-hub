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
#   oe_supervisor_board_matches <席の宣言のパス> <lease の名前> [<lease の workspace>] — 席の宣言の置き場と lease の名前
#                                                     （と、渡されれば workspace）が合えば 0、合わなければ 1（DJ-16）
#   oe_handoff_path_abs <引き継ぎ文書のパス>          — 引き継ぎ文書のパスを正規化する（#710。改行があれば rc 1）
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
  # 先に、親のディレクトリを symlink をたどって実のパスに直す（cd -P は `..` も実のディレクトリで解く）。
  # 文字の上で `..` を先に畳むと、symlink を含むパスで、実際に開くファイルと判定する統括がずれる（Copilot の指摘・PR #700）。
  d="$(dirname "$p")"; b="$(basename "$p")"
  case "$b" in .|..) d="$p"; b="" ;; esac
  if r="$(cd -P "$d" 2>/dev/null && pwd -P)"; then
    if [ -n "$b" ]; then printf '%s/%s' "${r%/}" "$b"; else printf '%s' "$r"; fi
  else
    _oe_supervisor_lexnorm "$p"
  fi
}

# 引き継ぎ文書のパスを正規化する（#710・実装SO の指摘）。_oe_supervisor_abs と違うところは2つある。
#   親のディレクトリが無ければ、在るいちばん近い祖先を実のパス（cd -P）に直し、無い部分を文字の上で足して `.` と `..` を
#   畳む。置き場を作る前（prepare が走査するとき）と作ったあと（退任の申告に書くとき）で、同じパスになる（/tmp と
#   /private/tmp のように、親が symlink の別表記でも）。
#   パスか、実のパスに改行があれば、何も出さずに rc 1。コマンド置換は末尾の改行を落とすので、改行で終わるディレクトリが、
#   改行の無い別のディレクトリと同じパスになるため。
# 出力: 正規化したパス / rc: 0 決まった・1 改行がある、またはファイルのパスでない（末尾が / や . や ..）
oe_handoff_path_abs() {
  local p="${1:-}" d b rest="" r
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  case "$p" in *$'\n'*) return 1 ;; esac
  d="${p%/*}"; b="${p##*/}"
  case "$b" in ''|.|..) return 1 ;; esac
  [ -n "$d" ] || d=/
  while [ ! -d "$d" ]; do
    rest="${d##*/}${rest:+/$rest}"
    d="${d%/*}"; [ -n "$d" ] || d=/
  done
  r="$(cd -P "$d" 2>/dev/null && pwd -P && printf x)" || return 1
  r="${r%x}"; r="${r%$'\n'}"
  case "$r" in *$'\n'*) return 1 ;; esac
  _oe_supervisor_lexnorm "${r%/}/${rest:+$rest/}$b"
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
  local board="${1:-}" lname="${2-}" lws="${3-}" bname bws lr br
  [ -n "$board" ] || return 2
  bname="$(oe_supervisor_name_of_board "$board")"
  # 名前だけでは、別のワークスペースの同じ名前の統括の席の宣言を区別できない（Copilot の指摘・PR #700）。
  # 名前のある統括が絡むとき（席の宣言が統括ごとのフォルダにあるか、lease に名前がある）で、席の宣言が作業層（.oe）の
  # 中にあり、lease の workspace が渡されたら、実のパスで照らす。名前の無い統括どうしは、いまと同じく照らさない
  # （worktree を -w に渡して元のワークスペースの席の宣言を使う、いまの使い方を変えない）。
  if [ -n "$lws" ] && { [ -n "$bname" ] || [ -n "$lname" ]; } && bws="$(oe_supervisor_workspace_of_board "$board")"; then
    lr="$( (cd -P "$lws" 2>/dev/null && pwd -P) || printf '%s' "${lws%/}")"
    br="$( (cd -P "$bws" 2>/dev/null && pwd -P) || printf '%s' "${bws%/}")"
    if [ "$lr" != "$br" ]; then
      echo "席の宣言（${board}）はワークスペース ${br} のものですが、lease のワークスペースは ${lr} です" >&2
      return 1
    fi
  fi
  if [ "$bname" = "$lname" ]; then return 0; fi
  if [ -n "$bname" ]; then
    echo "席の宣言（${board}）は統括「${bname}」のフォルダにありますが、lease の統括の名前は「${lname:-なし}」です" >&2
  else
    echo "席の宣言（${board}）は統括ごとのフォルダの外にありますが、lease の統括の名前は「${lname}」です（名前のある統括の席の宣言は .oe/${OE_SUPERVISOR_DIRNAME}/${lname}/ に置く）" >&2
  fi
  return 1
}
