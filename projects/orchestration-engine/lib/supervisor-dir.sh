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
# 名前の付け替え（#727・設計の正本は projects/orchestration-engine/docs/plans/2026-12-10-plan-727-supervisor-rename.md）:
#   oe_supervisor_owned_name <名前> [<席の宣言の名前>] — 付け替えで移すファイルの集合の名前に当たれば 0（DJ-6）
#   oe_supervisor_owned_files <置き場> [<席の宣言>]   — 置き場の直下の、集合に当たる通常のファイルの名前を出す
#   oe_supervisor_owned_skipped <置き場> [<席の宣言>] — 集合の名前に当たるが通常のファイルでないもの（移さない）を出す
#   oe_supervisor_place_of <パス> [<渡されたパス>]   — パスが、どの作業層のどの置き場にあるかを -ef で決める（DJ-9）
#   oe_supervisor_rename_journal <操作> ...           — 付け替えの記録を読み書きする（DJ-3）
#   oe_supervisor_closed_read / _write / _name        — 閉じた印（.renamed-to）を読み書きし、閉じた名前かを見る（DJ-5・DJ-10）
#   oe_rename_jlock_hold / _release / _free           — 記録の横のロック（flock(2)・fd 7。DJ-3 の「ロックの決まり」）
#   oe_rename_verb_hold <ws> <lease_id>               — 名前を読んで登記かセッション名を書く verb が、記録の横のロックを持つ
#   oe_rename_state <ws> <lease_id>                   — verb が lease を決めた直後に、その lease の付け替えの状態を見る（DJ-3）
#   oe_rename_state_text <状態の行> [take]            — 付け替えの状態から、止まるときの文か診断の文を出す
#   oe_supervisor_moved_path <パス> [<渡されたパス>]  — 付け替えで閉じた置き場の閉じた名前なら、新しいパスを出す（DJ-10）
#   oe_supervisor_handoff_gate <引き継ぎ文書> [<渡されたパス>] — prepare と start が書く前に、文書の置き場を確かめる（DJ-10）
#   oe_board_lock_hold / _release                     — 判断ボードの書き込みのロック（.oe/ のフォルダに掛ける flock(2)・fd 8）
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
# 親のディレクトリがあれば実のパス（cd -P）に直し、無ければ文字列のまま `.` と `..` を解決する（読めない席の宣言でも名前を決められるように）。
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
  # 文字列のまま `..` を先に解決すると、symlink を含むパスで、実際に開くファイルと判定する統括がずれる（Copilot の指摘・PR #700）。
  d="$(dirname "$p")"; b="$(basename "$p")"
  case "$b" in .|..) d="$p"; b="" ;; esac
  if r="$(cd -P "$d" 2>/dev/null && pwd -P)"; then
    if [ -n "$b" ]; then printf '%s/%s' "${r%/}" "$b"; else printf '%s' "$r"; fi
  else
    _oe_supervisor_lexnorm "$p"
  fi
}

# 引き継ぎ文書のパスを正規化する（#710・実装SO の指摘）。_oe_supervisor_abs と違うところは2つある。
#   親のディレクトリが無ければ、在るいちばん近い祖先を実のパス（cd -P）に直し、無い部分を文字列のまま足して `.` と `..` を
#   解決する。置き場を作る前（prepare が走査するとき）と作ったあと（退任の申告に書くとき）で、同じパスになる（/tmp と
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

# --- 名前の付け替え（#727） ---------------------------------------------------------------------------------
OE_SUPERVISOR_RENAME_PREFIX=".supervisor-rename-"
OE_SUPERVISOR_CLOSED_MARK=".renamed-to"
# ロックのツール。差し替えは試験で「ツールが無い」形を作るためだけに使う。
OE_SUPERVISOR_LOCKF="${OE_SUPERVISOR_LOCKF:-/usr/bin/lockf}"

# 記録の横のロックを持っている印（"<lease_id> <fd>"）。export しない。受け継いだ値を使わないように、
# 読み込んだときに空にする（同じシェルで2回読み込んでも、持っているあいだの印は消さない）。
_oe_sd_is_exported() { case "$(declare -p "$1" 2>/dev/null)" in "declare -"*x*" $1"*) return 0 ;; esac; return 1; }
if [ -z "${_OE_SD_LOADED:-}" ] || _oe_sd_is_exported _OE_SD_LOADED || _oe_sd_is_exported _OE_RENAME_JLOCK_HELD; then
  export -n _OE_SD_LOADED _OE_RENAME_JLOCK_HELD 2>/dev/null || true
  _OE_RENAME_JLOCK_HELD=""
  _OE_SD_LOADED=1
fi

# 名前を比べるための形（NFC にそろえて casefold）。python3 が無ければ英字の小文字だけにそろえる。
_oe_sd_fold() {
  local out
  if command -v python3 >/dev/null 2>&1 \
     && out="$(python3 -I -c 'import sys,unicodedata; sys.stdout.write(unicodedata.normalize("NFC", sys.argv[1]).casefold()); sys.stdout.write("x")' "${1-}" 2>/dev/null)"; then
    printf '%s' "${out%x}"; return 0
  fi
  printf '%s' "${1-}" | LC_ALL=C tr '[:upper:]' '[:lower:]'
}

_oe_sd_valid_lease_id() { case "${1:-}" in *[!0-9A-HJKMNP-TV-Z]*|'') return 1 ;; esac; [ "${#1}" -eq 26 ]; }

# oe_supervisor_owned_name <名前> [<席の宣言の名前>]
#   付け替えで移すファイルの集合（DJ-6）の名前に、ファイル名の全体で当たれば 0。`.` で始まる名前・/ や制御文字を含む名前は
#   当たらない。写し（board.json.bak-… など）は名前の全体が合わないので当たらない。
oe_supervisor_owned_name() {
  local n="${1-}" b="${2-}"
  case "$n" in ''|.*|*/*|*[[:cntrl:]]*) return 1 ;; esac
  if [ -n "$b" ] && [ "$n" = "$b" ]; then return 0; fi
  case "$n" in
    handoff.md|board.json|board-ledger.jsonl|board-merged.json|board.closed.json) return 0 ;;
    question-cockpit-*.json|map-*.json|page-map-*.html|page-board*.html) return 0 ;;
  esac
  return 1
}

_oe_sd_owned() { # <置き場> <席の宣言> <files|skipped>
  local dir="${1:-}" board="${2-}" mode="$3" bb="" f n kind
  [ -d "$dir" ] || return 1
  if [ -n "$board" ] && [ -e "$board" ] && [ "$(dirname "$board")" -ef "$dir" ]; then bb="$(basename "$board")"; fi
  for f in "$dir"/*; do
    if [ ! -e "$f" ] && [ ! -L "$f" ]; then continue; fi
    n="${f##*/}"
    oe_supervisor_owned_name "$n" "$bb" || continue
    if [ -f "$f" ] && [ ! -L "$f" ]; then
      if [ "$mode" = files ]; then printf '%s\n' "$n"; fi
    elif [ "$mode" = skipped ]; then
      if [ -L "$f" ]; then kind=symlink; elif [ -d "$f" ]; then kind=dir; else kind=other; fi
      printf '%s\t%s\n' "$n" "$kind"
    fi
  done
  return 0
}

# oe_supervisor_owned_files <置き場> [<席の宣言>]
#   置き場の直下の、集合に当たる通常のファイルの名前を1行1件で出す。席の宣言は、置き場の直下にあるとき（-ef で比べる）だけ、
#   その名前を集合に足す。rc: 0 / 1 置き場が無い
oe_supervisor_owned_files()   { _oe_sd_owned "${1:-}" "${2-}" files; }
# oe_supervisor_owned_skipped <置き場> [<席の宣言>] — 集合の名前に当たるが通常のファイルでないものを "<名前>\t<symlink|dir|other>" で出す
oe_supervisor_owned_skipped() { _oe_sd_owned "${1:-}" "${2-}" skipped; }

# oe_supervisor_place_of <パス> [<渡されたパス>]
#   パス（無くてよい）のファイルを置く場所が、どの作業層のどの置き場かを決める（DJ-9 の samefile の決まり）。
#   <渡されたパス> は、呼ぶ側が正規化する前の、人や verb から受け取ったままのパスである（省くと <パス>）。作業層の .oe 自体が
#   symlink の形は、正規化したパスからは見えないので、これを文字の上でたどって探す（下の「作業層の .oe 自体が symlink」）。
#   出力: "<ワークスペースの実のパス>\t<種類>\t<統括の名前>"。種類は
#     root（<ws>/.oe の直下）/ sup（<ws>/.oe/supervisors/<名前>/ の直下。名前は一覧から -ef で見つけた綴り）
#     / sup-new（<ws>/.oe/supervisors/<名前>/ がまだ無い。名前は渡された綴り）/ oe-other（.oe の中のほかの場所）
#   rc: 0 作業層の中 / 1 作業層の外 / 2 呼び方の誤り・改行がある・実のパスに直せない
#   文字列でなく、在るフォルダどうしを -ef（デバイスと inode）で比べる。無い部分は、在るうちで一番近い祖先から決め、
#   `.` と `..` を文字列のまま解決し、名前は NFC と casefold でそろえて比べる（大文字と小文字を区別しない作業層で、別の綴りが
#   同じ置き場を指すため）。
oe_supervisor_place_of() {
  local p="${1:-}" g="${2:-${1:-}}" d rest="" a t e r="" x oe="" ws comps c1 c2 c3 name="" kind r2
  [ -n "$p" ] || return 2
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  case "$p" in *$'\n'*) return 2 ;; esac
  d="${p%/*}"; [ -n "$d" ] || d=/
  while [ ! -d "$d" ]; do rest="${d##*/}${rest:+/$rest}"; d="${d%/*}"; [ -n "$d" ] || d=/; done
  a="$(cd -P "$d" 2>/dev/null && pwd -P && printf x)" || return 2
  a="${a%x}"; a="${a%$'\n'}"
  case "$a" in *$'\n'*) return 2 ;; esac
  t="$(_oe_supervisor_lexnorm "${a%/}/${rest}")"
  e="$t"
  while [ ! -d "$e" ]; do r="${e##*/}${r:+/$r}"; e="${e%/*}"; [ -n "$e" ] || e=/; done
  x="$e"
  while :; do
    d="${x%/*}"; [ -n "$d" ] || d=/
    if [ "$x" != / ] && [ -d "${d%/}/.oe" ] && [ "$x" -ef "${d%/}/.oe" ]; then oe="$x"; ws="$d"; break; fi
    [ "$x" != / ] || break
    x="$d"
  done
  if [ -z "$oe" ]; then
    # 作業層の .oe 自体が symlink で、実体が .oe という名前の外にある形（実装SO の1回目の指摘）。実体のパスからたどると見えない
    # ので、渡されたパスを文字の上でたどって <ws>/.oe の候補を探し、書き込む先の実体がその候補の実体の中にあるときだけ、
    # その作業層とする。`.` と `..` は解決せずにたどる（解決すると、symlink の先で `..` が指す場所と文字の上の場所が食い違い、
    # 通った .oe を見失う・実装SO の2回目の指摘）。`.` と `..` の部分は候補にしない。見つからなければ、解決したパスでもたどる
    # （まだ無いフォルダの `..` は OS がたどれないので、解決しないと .oe に届かない・実装SO の3回目の指摘）。どちらの候補も、
    # 書く先の実体が候補の実体の中にあるときだけ当たりにする。
    case "$g" in /*) x="$g" ;; *) x="$PWD/$g" ;; esac
    case "$x" in *$'\n'*) return 2 ;; esac
    for g in "$x" "$(_oe_supervisor_lexnorm "$x")"; do
      x="${g%/*}"; [ -n "$x" ] || x=/
      while [ "$x" != / ] && [ -n "$x" ]; do
        d="${x%/*}"; [ -n "$d" ] || d=/
        case "${x##*/}" in ''|.|..) x="$d"; continue ;; esac
        if [ -d "${d%/}/.oe" ] && [ -d "$x" ] && [ "$x" -ef "${d%/}/.oe" ]; then
          r2="$(cd -P "${d%/}/.oe" 2>/dev/null && pwd -P)" || r2=""
          if [ -n "$r2" ]; then
            case "$t" in "$r2"|"$r2"/*) oe="$r2"; ws="$(cd -P "$d" 2>/dev/null && pwd -P)" || ws="$d"; break ;; esac
          fi
        fi
        x="$d"
      done
      [ -z "$oe" ] || break
    done
  fi
  [ -n "$oe" ] || return 1
  comps="${t#"$oe"}"; comps="${comps#/}"
  c1="${comps%%/*}"; c2=""; c3=""
  if [ "$c1" != "$comps" ]; then c2="${comps#*/}"; c3="${c2#*/}"; [ "$c3" != "$c2" ] || c3=""; c2="${c2%%/*}"; fi
  if [ -z "$comps" ]; then kind=root
  elif [ -n "$c2" ] && [ -z "$c3" ] && _oe_sd_is_supervisors "$oe" "$c1"; then
    if [ -d "$oe/$c1/$c2" ]; then
      kind=sup
      for x in "$oe/$OE_SUPERVISOR_DIRNAME"/* "$oe/$OE_SUPERVISOR_DIRNAME"/.*; do
        case "${x##*/}" in .|..) continue ;; esac
        if [ -d "$x" ] && [ "$x" -ef "$oe/$c1/$c2" ]; then name="${x##*/}"; break; fi
      done
      [ -n "$name" ] || name="$c2"
    else
      kind="sup-new"; name="$c2"
    fi
  else
    kind="oe-other"
  fi
  printf '%s\t%s\t%s\n' "$ws" "$kind" "$name"
}
_oe_sd_is_supervisors() { # <oe> <綴り> — 綴りが <oe>/supervisors を指せば 0
  if [ -d "$1/$2" ]; then [ -d "$1/$OE_SUPERVISOR_DIRNAME" ] && [ "$1/$2" -ef "$1/$OE_SUPERVISOR_DIRNAME" ]; return; fi
  [ "$(_oe_sd_fold "$2")" = "$OE_SUPERVISOR_DIRNAME" ]
}

# oe_supervisor_rename_journal <操作> ...
#   付け替えの記録 <ws>/.oe/.supervisor-rename-<lease_id>.json を読み書きする（DJ-3）。<ws> は lease の workspace。
#     path <ws> <lease_id>              記録のパスを出す
#     lockfile <ws> <lease_id>          記録の横のロックのファイルのパスを出す（消さずに残す）
#     read <ws> <lease_id>              記録を出す（rc 1 無い / 2 読めない・JSON のオブジェクトでない）
#     create <ws> <lease_id> <JSON>     中身を一時ファイルに全部書いてから ln で置く（rc 1 もうある / 2 書けない）
#     update <ws> <lease_id> <JSON>     一時ファイルから rename で置き換える（rc 1 無い / 2 書けない）
#     remove <ws> <lease_id> <nonce> [<段>]  nonce（と段）が同じときだけ消す（rc 1 無い / 2 読めない / 3 違う回か段）
#     list <ws>                         ワークスペースの記録を "<lease_id>\t<パス>" で1行1件出す（一時ファイルは出さない）
oe_supervisor_rename_journal() {
  local op="${1:-}" ws="${2:-}" lid="${3:-}" p tmp cur f n
  case "$op" in
    list)
      [ -n "$ws" ] || return 2
      for f in "${ws%/}/.oe/${OE_SUPERVISOR_RENAME_PREFIX}"*.json; do
        if [ ! -e "$f" ] && [ ! -L "$f" ]; then continue; fi
        n="${f##*/}"; n="${n#"$OE_SUPERVISOR_RENAME_PREFIX"}"; n="${n%.json}"
        _oe_sd_valid_lease_id "$n" || continue
        printf '%s\t%s\n' "$n" "$f"
      done
      return 0 ;;
    path|lockfile|read|create|update|remove) ;;
    *) return 2 ;;
  esac
  [ -n "$ws" ] && _oe_sd_valid_lease_id "$lid" || return 2
  p="${ws%/}/.oe/${OE_SUPERVISOR_RENAME_PREFIX}${lid}.json"
  case "$op" in
    path)     printf '%s\n' "$p" ;;
    lockfile) printf '%s\n' "${p%.json}.lock" ;;
    read)
      if [ ! -e "$p" ] && [ ! -L "$p" ]; then return 1; fi
      [ -f "$p" ] && [ ! -L "$p" ] || return 2
      cur="$(jq -ce 'if type == "object" then . else error("not object") end' "$p" 2>/dev/null)" || return 2
      printf '%s\n' "$cur" ;;
    create|update)
      printf '%s' "${4:-}" | jq -e 'type == "object"' >/dev/null 2>&1 || return 2
      if [ "$op" = update ]; then
        [ -f "$p" ] && [ ! -L "$p" ] || return 1
      fi
      tmp="${p}.tmp.$$.${RANDOM}"
      ( umask 077; printf '%s\n' "${4}" | jq -c . > "$tmp" ) 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 2; }
      if [ "$op" = create ]; then
        if ! ln "$tmp" "$p" 2>/dev/null; then
          rm -f "$tmp" 2>/dev/null
          if [ -e "$p" ] || [ -L "$p" ]; then return 1; fi
          return 2
        fi
        rm -f "$tmp" 2>/dev/null || true
      else
        mv -f "$tmp" "$p" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 2; }
      fi ;;
    remove)
      cur="$(oe_supervisor_rename_journal read "$ws" "$lid")" || return $?
      [ "$(printf '%s' "$cur" | jq -r '.nonce // ""')" = "${4:-}" ] && [ -n "${4:-}" ] || return 3
      if [ -n "${5:-}" ] && [ "$(printf '%s' "$cur" | jq -r '.phase // ""')" != "$5" ]; then return 3; fi
      rm -f "$p" 2>/dev/null || return 2 ;;
  esac
  return 0
}

# oe_supervisor_closed_read <置き場> — 閉じた印 <置き場>/.renamed-to を出す（rc 1 無い / 2 読めない）
oe_supervisor_closed_read() {
  local m="${1%/}/${OE_SUPERVISOR_CLOSED_MARK}" cur
  if [ ! -e "$m" ] && [ ! -L "$m" ]; then return 1; fi
  [ -f "$m" ] && [ ! -L "$m" ] || return 2
  cur="$(jq -ce 'if type == "object" then . else error("not object") end' "$m" 2>/dev/null)" || return 2
  printf '%s\n' "$cur"
}

# oe_supervisor_closed_write <置き場> <JSON> — 閉じた印を一時ファイルから rename で置く（rc 2 書けない）
oe_supervisor_closed_write() {
  local m="${1%/}/${OE_SUPERVISOR_CLOSED_MARK}" tmp
  printf '%s' "${2:-}" | jq -e 'type == "object"' >/dev/null 2>&1 || return 2
  [ ! -d "$m" ] || return 2
  tmp="${1%/}/.renamed-to.tmp.$$.${RANDOM}"
  ( umask 022; printf '%s\n' "$2" | jq -c . > "$tmp" ) 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 2; }
  mv -f "$tmp" "$m" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 2; }
}

# oe_supervisor_closed_name <置き場> <名前>
#   置き場に閉じた印があり、<名前> が閉じた名前（印の一覧の名前か、移すファイルの集合の名前）に当たれば 0。名前は NFC と
#   casefold でそろえて比べる。印が読めなければ、集合の名前だけを閉じた名前と読む（多めに止める）。
#   出力（rc 0 のとき）: 付け替えた先の名前（読めなければ空）
oe_supervisor_closed_name() {
  local dir="${1:-}" n="${2:-}" cur fn x
  [ -n "$dir" ] && [ -n "$n" ] || return 2
  if [ ! -e "${dir%/}/${OE_SUPERVISOR_CLOSED_MARK}" ] && [ ! -L "${dir%/}/${OE_SUPERVISOR_CLOSED_MARK}" ]; then return 1; fi
  fn="$(_oe_sd_fold "$n")"
  cur="$(oe_supervisor_closed_read "$dir")" || cur=""
  if oe_supervisor_owned_name "$fn"; then
    printf '%s\n' "$(printf '%s' "$cur" | jq -r '.new_name // ""' 2>/dev/null)"; return 0
  fi
  [ -n "$cur" ] || return 1
  while IFS= read -r x; do
    [ -n "$x" ] || continue
    if [ "$(_oe_sd_fold "$x")" = "$fn" ]; then
      printf '%s\n' "$(printf '%s' "$cur" | jq -r '.new_name // ""' 2>/dev/null)"; return 0
    fi
  done <<EOF2
$(printf '%s' "$cur" | jq -r '(.closed // [])[] | strings' 2>/dev/null)
EOF2
  return 1
}

# --- flock(2) のロック（DJ-3 の「ロックの決まり」）---
# 本体のシェルが、ロックのファイル（記録の横のロック）か .oe/ のフォルダ（判断ボードの書き込みのロック）を決まった番号の
# fd で開き、macOS の lockf(1) の fd の形（lockf -s -t <秒> <fd>）で取る（lib/launchd-job.sh と同じ形）。ロックは、その fd を
# 持つプロセスがすべて終われば OS が外す。fd の番号: 7 記録の横のロックを持ち続けるとき / 6 ほかの lease の記録の横のロックを
# 試してすぐ外すとき / 8 .oe/ のフォルダのロック（job の再登録の 9 と重ねない。bash 3.2 には fd の番号を変数で受ける形が無い）。
# ロックを取る関数は、いまのシェルで呼ぶ（$(...) やパイプの中で呼ぶと、fd がサブシェルで開いて閉じ、ロックがすぐ外れる）。
# 子のプロセスは既定どおり fd を受け継ぐ（書き換えている短い子が終わるまでロックが残る）。
# 戻り値: 0 取れた / 75 ほかが持っている / 2 それ以外の失敗（理由を stderr に1行）

_oe_sd_lockf_ready() {
  [ -x "$OE_SUPERVISOR_LOCKF" ] || { echo "ロックのツール（${OE_SUPERVISOR_LOCKF}）が無い。付け替えのロックは macOS の lockf(1) で取る" >&2; return 2; }
}

# _oe_sd_fd7_is <ロックのファイル>
#   fd 7 が開いていて、そのロックのファイルを指していれば 0（デバイスと inode で比べる）。親の verb が記録の横のロックを持った
#   まま子のプロセス（oe-register・oe-lease）を起こすと、子は fd 7 を受け継ぐ。印は export しないので、子は印でなくこの照合で
#   受け継いだ fd を見分け、その fd で試し直す（同じ「開いたファイル」なので、親が持っていれば成功する）。macOS の stat は、
#   ファイルを渡さないと標準入力を fstat する。
_oe_sd_fd7_is() {
  local a b
  a="$( (stat -f '%d:%i' <&7) 2>/dev/null )" || return 1
  b="$(stat -f '%d:%i' "${1:-}" 2>/dev/null)" || return 1
  [ -n "$a" ] && [ "$a" = "$b" ]
}

# oe_rename_jlock_hold <ws> <lease_id> <待つ秒>
#   記録の横のロックを fd 7 で取り、持っている印（_OE_RENAME_JLOCK_HELD）を立てる。ロックのファイルが無ければ作る。
#   もう同じ lease の印を持っていれば、その fd で取り直す（同じ「開いたファイル」なので、持っていれば成功する）。
#   印が無くても、fd 7 が同じロックのファイルを指していれば（親の verb から受け継いだ fd）、開き直さずにその fd で取る。
oe_rename_jlock_hold() {
  local ws="${1:-}" lid="${2:-}" t="${3:-0}" lf rc=0
  case "$t" in ''|*[!0-9]*) return 2 ;; esac
  lf="$(oe_supervisor_rename_journal lockfile "$ws" "$lid")" || return 2
  _oe_sd_lockf_ready || return 2
  if [ -n "$_OE_RENAME_JLOCK_HELD" ]; then
    if [ "${_OE_RENAME_JLOCK_HELD%% *}" = "$lid" ]; then
      "$OE_SUPERVISOR_LOCKF" -s -t 0 "${_OE_RENAME_JLOCK_HELD#* }" 2>/dev/null || { echo "持っているはずの記録の横のロックを取り直せない（${lf}）" >&2; return 2; }
      return 0
    fi
    echo "記録の横のロックを、もう別の lease（${_OE_RENAME_JLOCK_HELD%% *}）で持っている" >&2; return 2
  fi
  if _oe_sd_fd7_is "$lf"; then
    "$OE_SUPERVISOR_LOCKF" -s -t "$t" 7 2>/dev/null || rc=$?
    case "$rc" in
      0)  _OE_RENAME_JLOCK_HELD="$lid 7"; return 0 ;;
      75) return 75 ;;
      *)  echo "記録の横のロック（${lf}）を、受け継いだ fd で取れない（lockf の終了コード ${rc}）" >&2; return 2 ;;
    esac
  fi
  [ -d "${ws%/}/.oe" ] || { echo "作業層（${ws%/}/.oe）が無い" >&2; return 2; }
  if [ -L "$lf" ] || { [ -e "$lf" ] && [ ! -f "$lf" ]; }; then
    echo "記録の横のロックのファイルの場所（${lf}）に通常のファイルでないものがある" >&2; return 2
  fi
  { exec 7>>"$lf"; } 2>/dev/null || { echo "記録の横のロックのファイル（${lf}）を開けない" >&2; return 2; }
  "$OE_SUPERVISOR_LOCKF" -s -t "$t" 7 2>/dev/null || rc=$?
  case "$rc" in
    0)  _OE_RENAME_JLOCK_HELD="$lid 7"; return 0 ;;
    75) exec 7>&-; return 75 ;;
    *)  exec 7>&-; echo "記録の横のロック（${lf}）を取れない（lockf の終了コード ${rc}。flock を使えないファイルシステムかもしれない）" >&2; return 2 ;;
  esac
}

# oe_rename_jlock_release — 記録の横のロックを外し、印を下ろす（持っていなければ何もしない）
oe_rename_jlock_release() {
  [ -n "$_OE_RENAME_JLOCK_HELD" ] || return 0
  exec 7>&-
  _OE_RENAME_JLOCK_HELD=""
}

# oe_rename_jlock_free <ws> <lease_id>
#   その lease の付け替えが走っていないかを、記録の横のロックを待たずに試して確かめる（fd 6 で開いてすぐ外す）。持っている印が
#   その lease なら、印の fd で試し直す（自分で持っているので走っていないと読む）。印が無くても、fd 7 が同じロックのファイルを
#   指していれば（親の verb から受け継いだ fd）、その fd で試す。ロックのファイルが無ければ走っていない。
#   rc: 0 走っていない / 75 走っている（ほかが持っている）/ 2 確かめられない
oe_rename_jlock_free() {
  local ws="${1:-}" lid="${2:-}" lf rc=0
  lf="$(oe_supervisor_rename_journal lockfile "$ws" "$lid")" || return 2
  if [ -n "$_OE_RENAME_JLOCK_HELD" ] && [ "${_OE_RENAME_JLOCK_HELD%% *}" = "$lid" ]; then
    _oe_sd_lockf_ready || return 2
    "$OE_SUPERVISOR_LOCKF" -s -t 0 "${_OE_RENAME_JLOCK_HELD#* }" 2>/dev/null || return 2
    return 0
  fi
  if [ ! -e "$lf" ] && [ ! -L "$lf" ]; then return 0; fi
  [ -f "$lf" ] && [ ! -L "$lf" ] || { echo "記録の横のロックのファイルの場所（${lf}）に通常のファイルでないものがある" >&2; return 2; }
  _oe_sd_lockf_ready || return 2
  if [ -z "$_OE_RENAME_JLOCK_HELD" ] && _oe_sd_fd7_is "$lf"; then
    "$OE_SUPERVISOR_LOCKF" -s -t 0 7 2>/dev/null || rc=$?
    case "$rc" in
      0)  return 0 ;;
      75) return 75 ;;
      *)  echo "記録の横のロック（${lf}）を、受け継いだ fd で確かめられない（lockf の終了コード ${rc}）" >&2; return 2 ;;
    esac
  fi
  { exec 6>>"$lf"; } 2>/dev/null || { echo "記録の横のロックのファイル（${lf}）を開けない" >&2; return 2; }
  "$OE_SUPERVISOR_LOCKF" -s -t 0 6 2>/dev/null || rc=$?
  exec 6>&-
  case "$rc" in
    0)  return 0 ;;
    75) return 75 ;;
    *)  echo "記録の横のロック（${lf}）を確かめられない（lockf の終了コード ${rc}）" >&2; return 2 ;;
  esac
}

# oe_rename_verb_hold <ws> <lease_id>
#   統括の lease の名前を読んで登記の label かセッション名の要求を書く verb（oe register root・take・recover）が、名前を読む前に
#   記録の横のロックを待たずに試し、取れたら持つ（DJ-3 の「いつまで持つか」。登記とセッション名の要求を書き終えるまで持ち、
#   oe_rename_jlock_release で外す。外し忘れても、プロセスが終われば OS が外す）。記録があってもなくても試し、ロックのファイルが
#   無ければ作る。名前を読んだあとで付け替えが最後まで済み、そのあとで元の名前を書く形を作らないためである。
#   作業層が無いか、ロックのツールが無くて記録も無ければ、ロックなしで続ける（付け替えは作業層とこのツールが無いと走らない）。
#   rc: 0 取れた・ロックなしで続ける / 75 付け替えが走っている / 2 確かめられない（理由を stderr に1行）
oe_rename_verb_hold() {
  local ws="${1:-}" lid="${2:-}" jf
  jf="$(oe_supervisor_rename_journal path "$ws" "$lid")" || return 2
  [ -d "${ws%/}/.oe" ] || return 0
  if [ ! -x "$OE_SUPERVISOR_LOCKF" ] && [ ! -e "$jf" ] && [ ! -L "$jf" ]; then return 0; fi
  oe_rename_jlock_hold "$ws" "$lid" 0
}

# oe_rename_state <ws> <lease_id> [busy]
#   verb が lease を決めた直後に、その lease の付け替えの記録を見る（#727・DJ-3 の「落ちたあと」）。何も書かない。記録が
#   あるときだけ、記録の横のロックを待たずに試す（付け替えをしていないリポジトリの verb は新しいツールを要らない）。
#   busy は、呼ぶ側が記録の横のロックを試して取れなかったことを示す。記録の有無によらず running にする（付け替えはロックを
#   取ってから記録を置くので、ロックが取れないのに記録がまだ無い形がある）。
#   出力（1行・US 区切り。空の項目があるのでタブで区切らない）:
#     <状態> <段> <元の名前> <新しい名前> <席の宣言> <pid> <記録のパス> <lease_id>
#     状態: none 記録が無い / running 付け替えが走っている（記録の横のロックが取れない）/ stopped 段が copying か committed
#           / closed 段が closed / unknown 記録が読めないか、走っているかを確かめられない
#   rc: 0（状態は出力で見る）/ 2 呼び方の誤り
oe_rename_state() {
  local ws="${1:-}" lid="${2:-}" jf j rc=0 st ph="" old="" new="" board="" pid="" us=$'\037'
  jf="$(oe_supervisor_rename_journal path "$ws" "$lid")" || return 2
  if [ "${3:-}" = busy ] && [ ! -e "$jf" ] && [ ! -L "$jf" ]; then
    printf '%s\n' "running${us}${us}${us}${us}${us}${us}${jf}${us}${lid}"; return 0
  fi
  if [ ! -e "$jf" ] && [ ! -L "$jf" ]; then
    printf '%s\n' "none${us}${us}${us}${us}${us}${us}${jf}${us}${lid}"; return 0
  fi
  if [ "${3:-}" = busy ]; then rc=75; else oe_rename_jlock_free "$ws" "$lid" 2>/dev/null || rc=$?; fi
  j="$(oe_supervisor_rename_journal read "$ws" "$lid" 2>/dev/null)" || j=""
  if [ -n "$j" ]; then
    ph="$(printf '%s' "$j" | jq -r '(.phase // "") | tostring' | tr -d '\n\037')"
    old="$(printf '%s' "$j" | jq -r '(.old_name // "") | tostring' | tr -d '\n\037')"
    new="$(printf '%s' "$j" | jq -r '(.new_name // "") | tostring' | tr -d '\n\037')"
    board="$(printf '%s' "$j" | jq -r '(.board // "") | tostring' | tr -d '\n\037')"
    pid="$(printf '%s' "$j" | jq -r '(.pid // "") | tostring' | tr -d '\n\037')"
  fi
  if [ "$rc" -eq 75 ]; then st=running
  elif [ "$rc" -ne 0 ] || [ -z "$j" ]; then st=unknown
  else
    case "$ph" in copying|committed) st=stopped ;; closed) st=closed ;; *) st=unknown ;; esac
  fi
  printf '%s\n' "${st}${us}${ph}${us}${old}${us}${new}${us}${board}${us}${pid}${us}${jf}${us}${lid}"
}

# oe_rename_state_text <状態の行> [take]
#   oe_rename_state の行から、止まるときの文（running・stopped・unknown）か診断の文（closed。先頭は「診断:」）を1行ずつ出す。
#   none なら何も出さない。take を渡すと、stopped の文を後継向けにする（後継は付け替えを実行できない）。
oe_rename_state_text() {
  local line="${1:-}" mode="${2:-}" st ph old new board pid jf lid lf oldd cmd
  IFS=$'\037' read -r st ph old new board pid jf lid <<EOF
$line
EOF
  oldd="${old:-名前なし}"
  cmd="oe register rename --name ${new:-<新しい名前>} --board ${board:-<席の宣言>}"
  case "$st" in
    running)
      lf="${jf%.json}.lock"
      if [ -z "$ph" ] && [ -z "$pid" ] && [ ! -e "$jf" ] && [ ! -L "$jf" ]; then
        # 記録が無いのにロックが取れない形（実装SO の1回目の指摘）。付け替えが記録を置く前か、同じロックを持つほかの verb である。
        printf '%s\n' "lease ${lid} の付け替えの記録の横のロックを、ほかの処理が持っています（統括の名前の付け替えが記録を置く前か、同じロックを持つ oe register root・oe handoff take・oe recover・oe lease close のどれか）。持っているプロセスは lsof ${lf} で探せます。"
        printf '%s\n' "終わるのを待ってから、もう一度実行してください。"
        return 0
      fi
      printf '%s\n' "統括の名前の付け替えが走っています（lease ${lid}・付け替えのプロセス pid ${pid:-不明}）。"
      case "$pid" in
        ''|*[!0-9]*) ;;
        *) if ! kill -0 "$pid" 2>/dev/null; then
             printf '%s\n' "付け替えのプロセスは終わっていますが、ほかの処理が付け替えのロックを持っています。持っているプロセスは lsof ${lf} で探せます。"
           fi ;;
      esac
      printf '%s\n' "終わるのを待ってから、もう一度実行してください。" ;;
    stopped)
      printf '%s\n' "統括の名前の付け替え（${oldd} から ${new:-?} へ）が途中で止まっています（lease ${lid}・段 ${ph}）。"
      if [ "$mode" = take ]; then
        printf '%s\n' "後継はこの付け替えを実行できません。前任に ${cmd} を実行してもらってください（もとの名前に戻すか、付け替えを終えます）。"
        printf '%s\n' "前任が終わっていれば、owner に確かめてから oe lease bind --owner-confirmed ${lid} で lease を自分に結び、そのあとで同じ行を実行します。"
      else
        printf '%s\n' "${cmd} を実行すると、もとの名前に戻すか、付け替えを終えます。そのあとで、もう一度実行してください。"
      fi ;;
    closed)
      printf '%s\n' "診断: 統括の名前の付け替え（${oldd} から ${new:-?} へ）のあと、表示の反映（セッション名と登記の label）が済んでいません。${cmd} をもう一度実行してください。" ;;
    unknown)
      printf '%s\n' "統括の名前の付け替えの記録（${jf}）が読めないか、付け替えが走っているかを確かめられません。記録の中身は jq . ${jf} で確かめられます。" ;;
  esac
  return 0
}

# oe_supervisor_moved_path <パス> [<渡されたパス>]（渡されたパスは oe_supervisor_place_of と同じ使い方）
#   パス（無くてよい）のフォルダに閉じた印があり、名前が閉じた名前に当たれば 0 で、付け替えたあとの新しいパスを出す
#   （<ws>/.oe/supervisors/<新しい名前>/<同じ名前>）。新しい名前かワークスペースが読めなければ、0 で何も出さない。
#   閉じた名前でなければ 1。ファイルが在っても無くても同じに見る（古いパスに作り直されたファイルも、閉じた名前に当たる）。
#   名前を続けて付け替えていれば（名前なし → a → b）、新しい置き場もまた閉じているので、閉じていない置き場まで印をたどる。
#   古い名前のフォルダは名前の予約として残り、同じ名前に戻れないので印は輪にならないが、たどる回数に上限を置く。
oe_supervisor_moved_path() {
  local p="${1:-}" g="${2:-}" d b newn pl pws np hops=0
  [ -n "$p" ] || return 1
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  d="${p%/*}"; b="${p##*/}"; [ -n "$d" ] || d=/
  [ -d "$d" ] || return 1
  newn="$(oe_supervisor_closed_name "$d" "$b" 2>/dev/null)" || return 1
  [ -n "$newn" ] || return 0
  pl="$(oe_supervisor_place_of "$p" "$g" 2>/dev/null)" || return 0
  pws="${pl%%$'\t'*}"
  [ -n "$pws" ] || return 0
  np="${pws%/}/.oe/${OE_SUPERVISOR_DIRNAME}/${newn}/${b}"
  while [ "$hops" -lt 64 ] && [ -d "${np%/*}" ]; do
    newn="$(oe_supervisor_closed_name "${np%/*}" "$b" 2>/dev/null)" || break
    [ -n "$newn" ] || break
    np="${pws%/}/.oe/${OE_SUPERVISOR_DIRNAME}/${newn}/${b}"
    hops=$((hops + 1))
  done
  printf '%s\n' "$np"
}

# oe_supervisor_handoff_gate <引き継ぎ文書の正規化した絶対パス> [<渡されたパス>]
#   oe handoff prepare と start が、引き継ぎ文書を書く・送る前に置き場を確かめる（#727・DJ-10）。何も書かない。
#   - 文書が作業層の .oe/ の直下か統括ごとのフォルダの中にあり、名前が . で始まれば止まる（付け替えの記録・記録の横のロック・
#     閉じた印を、引き継ぎ文書の書き込みですり替えないため）。
#   - 文書のフォルダに閉じた印があり、名前が閉じた名前に当たれば止まり、新しいパスを出す（閉じた置き場にひな形を作り直さない）。
#   rc: 0 使える / 1 使えない（理由を stdout に1行・閉じた名前なら2行目に新しいパス）
oe_supervisor_handoff_gate() {
  local h="${1:-}" g="${2:-}" pl pkind base hdir np
  [ -n "$h" ] || return 1
  base="${h##*/}"; hdir="${h%/*}"; [ -n "$hdir" ] || hdir=/
  if pl="$(oe_supervisor_place_of "$h" "$g" 2>/dev/null)"; then
    pkind="${pl#*$'\t'}"; pkind="${pkind%%$'\t'*}"
    case "$pkind" in
      root|sup|sup-new)
        case "$base" in
          .*) printf '%s\n' "引き継ぎ文書の名前（${base}）が . で始まります。作業層の中では、. で始まる名前は付け替えの記録と印に使うので、引き継ぎ文書には使えません。"
              return 1 ;;
        esac ;;
    esac
  fi
  if np="$(oe_supervisor_moved_path "$h" "$g")"; then
    printf '%s\n' "引き継ぎ文書（${base}）の置き場（${hdir}）は、統括の名前の付け替えで閉じています。閉じた置き場には書きません。"
    if [ -n "$np" ]; then
      printf '%s\n' "新しいパスは ${np} です。"
    else
      printf '%s\n' "新しいパスは、閉じた印（${hdir}/${OE_SUPERVISOR_CLOSED_MARK}）から読めませんでした。"
    fi
    return 1
  fi
  return 0
}

# oe_board_lock_hold <ws> <待つ秒>
#   判断ボードの書き込みのロックを取る（<ws>/.oe のフォルダを fd 8 で開いて flock(2)。merge.py と ledger.py は同じフォルダに
#   fcntl.flock で取るので排他になる）。開く前と取ったあとで .oe の inode が同じことを確かめる（.oe を作り直したり symlink を
#   切り替えたりしない前提が崩れていれば止まる）。
oe_board_lock_hold() {
  local ws="${1:-}" t="${2:-0}" oe i0 i1 rc=0
  case "$t" in ''|*[!0-9]*) return 2 ;; esac
  oe="${ws%/}/.oe"
  [ -d "$oe" ] || { echo "作業層（${oe}）が無い" >&2; return 2; }
  _oe_sd_lockf_ready || return 2
  i0="$(stat -f '%d:%i' "$oe" 2>/dev/null)" || { echo "作業層（${oe}）の inode を読めない" >&2; return 2; }
  { exec 8<"$oe"; } 2>/dev/null || { echo "作業層（${oe}）を開けない" >&2; return 2; }
  "$OE_SUPERVISOR_LOCKF" -s -t "$t" 8 2>/dev/null || rc=$?
  case "$rc" in
    0)  ;;
    75) exec 8<&-; return 75 ;;
    *)  exec 8<&-; echo "判断ボードの書き込みのロック（${oe}）を取れない（lockf の終了コード ${rc}）" >&2; return 2 ;;
  esac
  i1="$(stat -f '%d:%i' "$oe" 2>/dev/null)" || i1=""
  if [ "$i0" != "$i1" ]; then
    exec 8<&-; echo "作業層（${oe}）がロックを取るあいだに入れ替わった。もう一度実行する" >&2; return 2
  fi
  return 0
}

# oe_board_lock_release — 判断ボードの書き込みのロックを外す（`exec 8<&- 2>/dev/null` と書くと、2>/dev/null も exec でシェルに
#   残り、そのあとの標準エラーがすべて消える。リダイレクトは中かっこの外に置く）
oe_board_lock_release() { { exec 8<&-; } 2>/dev/null || true; }

# --- 試験用の差し替え（#727・付け替えの試験だけが使う）---
# OE_SUPERVISOR_RENAME_PAUSE_AT（止める点をカンマで区切る）と OE_SUPERVISOR_RENAME_PAUSE_FILE（このファイルができるまで待つ）、
# OE_SUPERVISOR_RENAME_CRASH_AT と OE_SUPERVISOR_RENAME_FAIL_AT（点を1つ）。lease の置き場が既定（HOME の下）のときは効かない
# （#710 の OE_LEASE_NOW_EPOCH と同じ決まり。本物の環境に残っても、付け替えを止めたり落としたりしない）。止める点に着いたら
# <PAUSE_FILE>.at.<点> を作る（試験が着いたことを知るため）。待つのは60秒まで。
oe_rename_hooks_on() {
  [ -n "${OE_LEASE_DIR:-}" ] && declare -F _oe_lease_dir_is_default >/dev/null 2>&1 && ! _oe_lease_dir_is_default
}
oe_rename_pause_on() { # <点>
  [ -n "${1:-}" ] || return 1
  case ",${OE_SUPERVISOR_RENAME_PAUSE_AT:-}," in *",$1,"*) ;; *) return 1 ;; esac
  [ -n "${OE_SUPERVISOR_RENAME_PAUSE_FILE:-}" ] && oe_rename_hooks_on
}
oe_rename_pause() { # <点>
  oe_rename_pause_on "${1:-}" || return 0
  local f="$OE_SUPERVISOR_RENAME_PAUSE_FILE" i=0
  : > "${f}.at.$1" 2>/dev/null || true
  while [ ! -e "$f" ] && [ "$i" -lt 1200 ]; do sleep 0.05 2>/dev/null || sleep 1; i=$((i + 1)); done
  return 0
}
