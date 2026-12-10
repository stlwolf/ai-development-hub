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
#   oe_supervisor_place_of <パス>                    — パスが、どの作業層のどの置き場にあるかを -ef で決める（DJ-9）
#   oe_supervisor_rename_journal <操作> ...           — 付け替えの記録を読み書きする（DJ-3）
#   oe_supervisor_closed_read / _write / _name        — 閉じた印（.renamed-to）を読み書きし、閉じた名前かを見る（DJ-5・DJ-10）
#   oe_rename_jlock_hold / _release / _free           — 記録の横のロック（flock(2)・fd 7。DJ-3 の「ロックの決まり」）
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

# --- 名前の付け替え（#727） ---------------------------------------------------------------------------------
OE_SUPERVISOR_RENAME_PREFIX=".supervisor-rename-"
OE_SUPERVISOR_CLOSED_MARK=".renamed-to"
# ロックの道具。差し替えは試験で「道具が無い」形を作るためだけに使う。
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

# oe_supervisor_place_of <パス>
#   パス（無くてよい）のファイルを置く場所が、どの作業層のどの置き場かを決める（DJ-9 の samefile の決まり）。
#   出力: "<ワークスペースの実のパス>\t<種類>\t<統括の名前>"。種類は
#     root（<ws>/.oe の直下）/ sup（<ws>/.oe/supervisors/<名前>/ の直下。名前は一覧から -ef で見つけた綴り）
#     / sup-new（<ws>/.oe/supervisors/<名前>/ がまだ無い。名前は渡された綴り）/ oe-other（.oe の中のほかの場所）
#   rc: 0 作業層の中 / 1 作業層の外 / 2 呼び方の誤り・改行がある・実のパスに直せない
#   文字列でなく、在るフォルダどうしを -ef（デバイスと inode）で比べる。無い部分は、在るうちで一番近い祖先から決め、
#   `.` と `..` を文字の上で畳み、名前は NFC と casefold でそろえて比べる（大文字と小文字を区別しない作業層で、別の綴りが
#   同じ置き場を指すため）。
oe_supervisor_place_of() {
  local p="${1:-}" d rest="" a t e r="" x oe="" ws comps c1 c2 c3 name="" kind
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
  [ -x "$OE_SUPERVISOR_LOCKF" ] || { echo "ロックの道具（${OE_SUPERVISOR_LOCKF}）が無い。付け替えのロックは macOS の lockf(1) で取る" >&2; return 2; }
}

# oe_rename_jlock_hold <ws> <lease_id> <待つ秒>
#   記録の横のロックを fd 7 で取り、持っている印（_OE_RENAME_JLOCK_HELD）を立てる。ロックのファイルが無ければ作る。
#   もう同じ lease の印を持っていれば、その fd で取り直す（同じ「開いたファイル」なので、持っていれば成功する）。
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
#   その lease なら、印の fd で試し直す（自分で持っているので走っていないと読む）。ロックのファイルが無ければ走っていない。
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
  { exec 6>>"$lf"; } 2>/dev/null || { echo "記録の横のロックのファイル（${lf}）を開けない" >&2; return 2; }
  "$OE_SUPERVISOR_LOCKF" -s -t 0 6 2>/dev/null || rc=$?
  exec 6>&-
  case "$rc" in
    0)  return 0 ;;
    75) return 75 ;;
    *)  echo "記録の横のロック（${lf}）を確かめられない（lockf の終了コード ${rc}）" >&2; return 2 ;;
  esac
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
    exec 8<&-; echo "作業層（${oe}）がロックを取るあいだに入れ替わった。もう一度打つ" >&2; return 2
  fi
  return 0
}

# oe_board_lock_release — 判断ボードの書き込みのロックを外す
oe_board_lock_release() { exec 8<&- 2>/dev/null || true; }
