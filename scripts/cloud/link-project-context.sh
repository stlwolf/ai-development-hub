#!/usr/bin/env bash
#
# link-project-context.sh — クラウドのコンテナの作業ツリーにだけ、hub の規則・スキル・エージェント・
# コマンドへのリンクを作る（#591・#780）。
#
# なぜ要るか:
#   hub の規則とスキルは sync で手元のホーム（~/.claude/ など）へ配っている。クラウドの
#   エージェントのコンテナには手元のホームが無いので、規則もスキルも届かない（#591）。
#   repo にリンクを commit すると手元の hub で二重に読まれるので、commit はしない。
#   クラウドの環境の setup（Claude）と install script（Codex）からこの script を呼び、
#   そのコンテナの作業ツリーにだけリンクを作る。
#
# 作るもの（すべて canonical/ への相対のシンボリックリンク）:
#   .claude/rules/<name>.md     canonical/rules/*.md の全部（Claude が起動時に読む）
#   .claude/skills/<name>       一覧の skill（Claude）
#   .agents/skills/<name>       一覧の skill（Codex）
#   .claude/agents/<name>.md    一覧の agent（Claude）
#   .claude/commands/<name>.md  一覧の command（Claude）
#   一覧は canonical/cloud/context.list にある。何をなぜ入れるかは canonical/cloud/README.md。
#   Claude は .agents/ を、Codex は .claude/ を読まないので、両方を作っても互いに影響しない。
#   作ったディレクトリは git の info/exclude に足し、未追跡として見えないようにする
#   （エージェントが誤って commit しないため。info/exclude 自体は commit されない）。
#
# 手元では走らせない:
#   手元の hub で走らせると、~/.claude/ の規則・スキルと二重に読まれる。誤って走らせないよう、
#   --cloud を付けたときだけ動く。
#
# Usage:
#   scripts/cloud/link-project-context.sh --cloud
#   scripts/cloud/link-project-context.sh --cloud --repo /path/to/ai-development-hub
#
# 環境の setup script からの呼び方（repo の checkout を含むディレクトリから走る前提）:
#   if [ -f ai-development-hub/scripts/cloud/link-project-context.sh ]; then
#     bash ai-development-hub/scripts/cloud/link-project-context.sh --cloud
#   fi
#
# 終了コード:
#   0 すべて作った（既に同じリンクがあったものを含む）
#   1 一部を作れなかった（正本に無いスキル・リンクでないファイルが先にある。stderr に出る）
#   2 実行できない（--cloud が無い・引数の誤り・repo が見つからない）

set -euo pipefail

# クラウドで読ませるものの一覧（repo の中の相対パス）。増やすときは一覧のファイルに足す（#780）。
CONTEXT_LIST=canonical/cloud/context.list

# 作業ツリーに作るディレクトリ。info/exclude にもこの形で足す。
LINK_DIRS=(.claude/rules .claude/skills .agents/skills .claude/agents .claude/commands)

usage() {
  sed -n '2,/^set -euo pipefail$/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'
}

err() { printf 'link-project-context: %s\n' "$*" >&2; }

CLOUD=0
REPO=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cloud) CLOUD=1; shift ;;
    --repo)
      [[ $# -ge 2 && -n "$2" ]] || { err "--repo には repo のパスが要ります"; exit 2; }
      REPO="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) err "知らない引数です: $1"; exit 2 ;;
  esac
done

if [[ "$CLOUD" -ne 1 ]]; then
  err "--cloud が無いので止めます。手元で走らせると、~/.claude/ の規則・スキルと二重に読まれます"
  exit 2
fi

if [[ -z "$REPO" ]]; then
  REPO="$(cd "$(dirname "$0")/../.." && pwd)"
fi
if [[ ! -d "$REPO/canonical/rules" || ! -d "$REPO/canonical/skills" ]]; then
  err "hub の repo が見つかりません（canonical/rules と canonical/skills が要ります）: $REPO"
  exit 2
fi
if [[ ! -f "$REPO/$CONTEXT_LIST" ]]; then
  err "一覧のファイルがありません: $REPO/$CONTEXT_LIST"
  exit 2
fi
cd "$REPO"

EXCLUDE=""
if ! EXCLUDE="$(git rev-parse --git-path info/exclude 2>/dev/null)" || [[ -z "$EXCLUDE" ]]; then
  err "git の作業ツリーではありません: $REPO"
  exit 2
fi

PROBLEMS=0
CREATED=0
KEPT=0

# <リンクの場所> <リンクの中身（相対）>
# 既に同じリンクがあれば何もしない。違うリンクなら張り替える。リンクでないものは触らない。
place_link() {
  local link="$1" target="$2" current
  if [[ -L "$link" ]]; then
    current="$(readlink "$link")"
    if [[ "$current" == "$target" ]]; then
      KEPT=$((KEPT + 1))
      return 0
    fi
    ln -sfn "$target" "$link"
    CREATED=$((CREATED + 1))
    return 0
  fi
  if [[ -e "$link" ]]; then
    err "リンクでないものが先にあるので触りません: $link"
    PROBLEMS=$((PROBLEMS + 1))
    return 0
  fi
  ln -s "$target" "$link"
  CREATED=$((CREATED + 1))
}

for d in "${LINK_DIRS[@]}"; do
  mkdir -p "$d"
done

# このスクリプトが作る形のリンクかを見る。リンクの名前とリンク先が、種類ごとの張り方に合うものだけを
# 外す対象にする。人が canonical/ を指して別の名前で置いたリンク（別名）は、この形に合わないので残る。
generated_shape() {
  local link="$1" dir base target
  dir="$(dirname "$link")"
  base="$(basename "$link")"
  target="$(readlink "$link")"
  case "$dir" in
    .claude/skills|.agents/skills) [[ "$target" == "../../canonical/skills/$base" ]] ;;
    .claude/agents) [[ "$base" == *.md && "$target" == "../../canonical/agents/$base" ]] ;;
    .claude/rules) [[ "$base" == *.md && "$target" == "../../canonical/rules/$base" ]] ;;
    .claude/commands)
      # コマンドは canonical/commands/<分類>/<名前>.md を平らに張る。分類は1段だけ。
      [[ "$base" == *.md && "$target" == ../../canonical/commands/*/"$base" ]] || return 1
      local category="${target#../../canonical/commands/}"
      category="${category%/"$base"}"
      [[ -n "$category" && "$category" != */* ]]
      ;;
    *) return 1 ;;
  esac
}

# 正本から消えたものを指して壊れたリンクを外す。このスクリプトが作る形のリンクだけを対象にし、
# 人が置いたほかのリンク（canonical/ を指す別名を含む）やファイルには触らない。
REMOVED=0
for d in "${LINK_DIRS[@]}"; do
  for link in "$d"/* "$d"/.[!.]*; do
    [[ -L "$link" ]] || continue
    [[ -e "$link" ]] && continue
    generated_shape "$link" || continue
    rm -f "$link"
    REMOVED=$((REMOVED + 1))
  done
done

# 規則は canonical/rules/*.md の全部を張る。正本に足した規則は、次に走らせたときに入る。
for rule in canonical/rules/*.md; do
  [[ -f "$rule" ]] || continue
  place_link ".claude/rules/$(basename "$rule")" "../../$rule"
done

# 一覧に書いてあるもののリンクの場所。正本が見つからず張れなかったものも入れる。
# 一覧から外したものだけを外し、張れなかったものの既存のリンクを巻き添えで消さないため。
REQUESTED=$'\n'
# 種類か形の読めない行があれば、一覧が壊れている見込みなので、外す処理をしない。
LIST_BROKEN=0
# 一覧を1行ずつ読む。# から行末までと空行は読まない。
LINE_NO=0
while IFS= read -r line || [[ -n "$line" ]]; do
  LINE_NO=$((LINE_NO + 1))
  line="${line%%#*}"
  read -r kind name extra <<< "$line" || true
  [[ -z "${kind:-}" ]] && continue
  if [[ -z "${name:-}" || -n "${extra:-}" ]]; then
    err "$CONTEXT_LIST:$LINE_NO: 「種類 名前」の形ではありません: $line"
    PROBLEMS=$((PROBLEMS + 1))
    LIST_BROKEN=1
    continue
  fi
  if [[ "$name" == */* || "$name" == .* ]]; then
    err "$CONTEXT_LIST:$LINE_NO: 名前にパスは書けません: $name"
    PROBLEMS=$((PROBLEMS + 1))
    LIST_BROKEN=1
    continue
  fi
  case "$kind" in
    skill)   REQUESTED+=".claude/skills/$name"$'\n'".agents/skills/$name"$'\n' ;;
    agent)   REQUESTED+=".claude/agents/$name.md"$'\n' ;;
    command) REQUESTED+=".claude/commands/$name.md"$'\n' ;;
  esac
  case "$kind" in
    skill)
      if [[ ! -f "canonical/skills/$name/SKILL.md" ]]; then
        err "正本にスキルがありません: canonical/skills/$name/SKILL.md"
        PROBLEMS=$((PROBLEMS + 1))
        continue
      fi
      place_link ".claude/skills/$name" "../../canonical/skills/$name"
      place_link ".agents/skills/$name" "../../canonical/skills/$name"
      ;;
    agent)
      if [[ ! -f "canonical/agents/$name.md" ]]; then
        err "正本にエージェントがありません: canonical/agents/$name.md"
        PROBLEMS=$((PROBLEMS + 1))
        continue
      fi
      place_link ".claude/agents/$name.md" "../../canonical/agents/$name.md"
      ;;
    command)
      # コマンドは canonical/commands/<分類>/<名前>.md にある。手元の sync と同じく平らに張る。
      found=()
      for f in canonical/commands/*/"$name".md; do
        [[ -f "$f" ]] && found+=("$f")
      done
      if [[ ${#found[@]} -ne 1 ]]; then
        err "正本のコマンドが1つに決まりません（${#found[@]} 件）: canonical/commands/*/$name.md"
        PROBLEMS=$((PROBLEMS + 1))
        continue
      fi
      place_link ".claude/commands/$name.md" "../../${found[0]}"
      ;;
    *)
      err "$CONTEXT_LIST:$LINE_NO: 知らない種類です: $kind"
      PROBLEMS=$((PROBLEMS + 1))
      LIST_BROKEN=1
      ;;
  esac
done < "$CONTEXT_LIST"

# 一覧から外したものを外す。このスクリプトが作る形のリンクで、一覧に書いていないものだけを対象にする。
# 規則は一覧に書かず全部を張るので、ここでは見ない（消えた規則は上の壊れたリンクの掃除で外れる）。
if [[ "$LIST_BROKEN" -ne 0 ]]; then
  err "一覧に読めない行があるので、一覧から外したもののリンクは外しません"
fi
for d in .claude/skills .agents/skills .claude/agents .claude/commands; do
  [[ "$LIST_BROKEN" -eq 0 ]] || break
  for link in "$d"/* "$d"/.[!.]*; do
    [[ -L "$link" ]] || continue
    generated_shape "$link" || continue
    case "$REQUESTED" in
      *$'\n'"$link"$'\n'*) continue ;;
    esac
    rm -f "$link"
    REMOVED=$((REMOVED + 1))
  done
done

# 作ったディレクトリを未追跡として見せない。行が既にあれば足さない。
mkdir -p "$(dirname "$EXCLUDE")"
touch "$EXCLUDE"
# 最後の行が改行で終わっていないと、足した行が前の行につながって除外が効かない。
# $(...) は末尾の改行を落とすので、空でなければ最後の1バイトは改行ではない。
if [[ -s "$EXCLUDE" && -n "$(tail -c 1 "$EXCLUDE")" ]]; then
  printf '\n' >> "$EXCLUDE"
fi
for d in "${LINK_DIRS[@]}"; do
  grep -qxF "/$d/" "$EXCLUDE" || printf '/%s/\n' "$d" >> "$EXCLUDE"
done

printf 'link-project-context: 作った %d・そのまま %d・外したリンク %d・問題 %d（%s）\n' \
  "$CREATED" "$KEPT" "$REMOVED" "$PROBLEMS" "$REPO"

[[ "$PROBLEMS" -eq 0 ]] || exit 1
exit 0
