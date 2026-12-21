#!/usr/bin/env bash
#
# setup.sh — Claude Code の cloud 環境の setup script から呼ぶ入口（#779）。
#
# なぜ要るか:
#   環境の setup script は repo の外（claude.ai の環境の設定）にあり、中身を repo で追えない。
#   setup script には「この script を呼ぶ」だけを書き、やることは repo の中で持つ。
#
# やること（上から順に。どれかが失敗しても残りは続け、最後に終了コードで知らせる）:
#   1. scripts/cloud/link-project-context.sh --cloud
#      規則・スキル・エージェント・コマンドへのリンクを作業ツリーに作る
#   2. shellcheck が無ければ apt で入れる（CLAUDE.md がシェルスクリプトの変更で求める）
#   3. scripts/sync/sync-bin.sh で hub の CLI を ~/bin に張り、--check で全件がそろったかを
#      確かめ、~/bin を PATH に足す行を ~/.bashrc に1度だけ書く
#   4. ~/.bashrc を読まない Claude の Bash ツールでも引けるよう、~/bin の CLI へのリンクを
#      /usr/local/bin にも張る（#791。張る先は CLOUD_SETUP_SYSTEM_BIN_DIR で差し替えられる）
#
# 手元では走らせない:
#   --cloud を付けたときだけ動く。手元のホームの ~/.bashrc や ~/bin、/usr/local/bin には触らせない。
#
# Usage:
#   scripts/cloud/setup.sh --cloud
#   scripts/cloud/setup.sh --cloud --repo /path/to/ai-development-hub
#
# 環境の setup script からの呼び方（repo の checkout を含むディレクトリから走る前提）:
#   if [ -f ai-development-hub/scripts/cloud/setup.sh ]; then
#     bash ai-development-hub/scripts/cloud/setup.sh --cloud
#   fi
#
# 終了コード:
#   0 すべてできた
#   1 一部ができなかった（stderr に出る。setup 全体は止めない前提で、呼ぶ側は || true でよい）
#   2 実行できない（--cloud が無い・引数の誤り・repo が見つからない）

set -uo pipefail

usage() {
  sed -n '2,/^set -uo pipefail$/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'
}

err() { printf 'cloud-setup: %s\n' "$*" >&2; }
info() { printf 'cloud-setup: %s\n' "$*"; }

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
  err "--cloud が無いので止めます。手元で走らせると、ホームの ~/.bashrc と ~/bin、/usr/local/bin を書き換えます"
  exit 2
fi

if [[ -z "$REPO" ]]; then
  REPO="$(cd "$(dirname "$0")/../.." && pwd)"
fi
if [[ ! -f "$REPO/scripts/cloud/link-project-context.sh" ]]; then
  err "hub の repo が見つかりません: $REPO"
  exit 2
fi

FAILED=0

# 1. リンク
if bash "$REPO/scripts/cloud/link-project-context.sh" --cloud --repo "$REPO"; then
  info "リンク: できた"
else
  err "リンク: 一部を作れなかった（上の出力を見る）"
  FAILED=$((FAILED + 1))
fi

# 2. shellcheck
if command -v shellcheck >/dev/null 2>&1; then
  info "shellcheck: 入っている"
elif ! command -v apt-get >/dev/null 2>&1; then
  err "shellcheck: apt-get が無いので入れられない"
  FAILED=$((FAILED + 1))
else
  SUDO=""
  [[ "$(id -u)" -ne 0 ]] && command -v sudo >/dev/null 2>&1 && SUDO="sudo"
  if $SUDO apt-get install -y -qq shellcheck >/dev/null 2>&1 \
    || { $SUDO apt-get update -qq >/dev/null 2>&1 && $SUDO apt-get install -y -qq shellcheck >/dev/null 2>&1; }; then
    info "shellcheck: 入れた"
  else
    err "shellcheck: apt で入れられなかった"
    FAILED=$((FAILED + 1))
  fi
fi

# 3. hub の CLI
# sync-bin.sh は、正本が無いものやリンクでないファイルが先にあるものを飛ばしても 0 で終わる。
# 出力は消さずに残し、張ったあとに --check で全件がそろったかを確かめる。
if ! bash "$REPO/scripts/sync/sync-bin.sh"; then
  err "hub の CLI: sync-bin.sh が失敗した"
  FAILED=$((FAILED + 1))
elif bash "$REPO/scripts/sync/sync-bin.sh" --check; then
  info "hub の CLI: ~/bin に張り、全件がそろっていることを確かめた"
else
  err "hub の CLI: ~/bin にそろっていないものがある（上の --check の出力を見る）"
  FAILED=$((FAILED + 1))
fi
# shellcheck disable=SC2016  # ~/.bashrc に書く行なので、ここでは展開させない
PATH_LINE='case ":$PATH:" in *":$HOME/bin:"*) ;; *) export PATH="$HOME/bin:$PATH" ;; esac  # ai-development-hub cloud setup'
BASHRC="$HOME/.bashrc"
# 行は ~/.bashrc の先頭に置く。よくある ~/.bashrc は先頭近くに「対話でなければ return」の行を持ち
# （例: [ -z "$PS1" ] && return）、末尾に足した行は非対話の bash では読まれないため。
# 先頭にあれば何もしない。ほかの場所にあれば外して先頭に置き直す。
# 新しい中身は、書き換える先と同じディレクトリの一時ファイルに全部作ってから、mv で置き換える
# （同じファイルシステムの中の rename なので、途中の形が残らない）。作る途中か置き換えで1つでも
# 失敗したら（grep の読み取りの失敗を含む）、元の ~/.bashrc は変わらない。grep -v は残す行が無いと
# 1 を返すので、0 と 1 だけを正常とみなし、2 以上は失敗とする。
# ~/.bashrc がリンクなら、リンクは残してリンク先のファイルを書き換える。リンク先が通常のファイルで
# なければ書き換えない。一時ファイルは元のファイルを cp -p で写して作り、権限（root なら持ち主も）を引き継ぐ。
prepend_path_line() {
  local target="$BASHRC" new rc
  if [[ -L "$target" ]]; then
    target="$(readlink -f "$target")" || return 1
    [[ -n "$target" ]] || return 1
  fi
  if [[ -e "$target" && ! -f "$target" ]]; then
    return 1
  fi
  new="$(mktemp "$(dirname "$target")/.bashrc.hub-setup.XXXXXX")" || return 1
  if [[ -f "$target" ]] && ! cp -p "$target" "$new"; then
    rm -f "$new"; return 1
  fi
  if ! printf '%s\n' "$PATH_LINE" > "$new"; then
    rm -f "$new"; return 1
  fi
  if [[ -f "$target" ]]; then
    grep -vxF "$PATH_LINE" "$target" >> "$new"
    rc=$?
    if [[ "$rc" -gt 1 ]]; then
      rm -f "$new"; return 1
    fi
  fi
  if ! mv -f "$new" "$target"; then
    rm -f "$new"; return 1
  fi
}
if [[ -f "$BASHRC" ]] && [[ "$(head -n 1 "$BASHRC")" == "$PATH_LINE" ]]; then
  info "PATH: ~/.bashrc の先頭に書いてある"
elif prepend_path_line; then
  info "PATH: ~/.bashrc の先頭に ~/bin を足した"
else
  err "PATH: ~/.bashrc に書けなかった（元のファイルには触っていない）"
  FAILED=$((FAILED + 1))
fi

# 4. Bash ツールの PATH（#791）
# Claude の Bash ツールのシェルは ~/.bashrc を読まないので、上の行だけでは ~/bin の CLI を名前で引けない。
# Bash ツールの PATH に入っている /usr/local/bin にも、~/bin に張った CLI へのリンクを張る。
# 張る先が書けるディレクトリでなければ何も作らない。張る先に、~/bin の同じ名前を指すリンクでないもの
# （ファイルや、ほかを指すリンク）が先にあれば触らない。どちらも知らせて 1 で終わる。
# ~/bin に無い名前は張らない（欠けていることは上の --check が知らせる）。
# ~/bin の名前が hub の正本へのリンクでなければ（sync が飛ばしたファイルや、ほかを指すリンク）、
# その名前は張らない。前の回に張ったリンクがあれば外す。別の実行ファイルを PATH に載せないため。
# hub の正本へのリンクかどうかは、リンクをたどった先が repo の中にあるファイルかで見る。sync-bin.sh は
# リンクを ln -sfn で張り直すので、sync のあとに repo の中の別のファイルを指すリンクは残らない。
SYSTEM_BIN="${CLOUD_SETUP_SYSTEM_BIN_DIR:-/usr/local/bin}"
REPO_REAL="$(cd "$REPO" && pwd -P)"
if [[ ! -d "$SYSTEM_BIN" || ! -w "$SYSTEM_BIN" ]]; then
  err "Bash ツールの PATH: $SYSTEM_BIN に書けないので、リンクを張らない"
  FAILED=$((FAILED + 1))
elif ! CMD_NAMES="$(bash "$REPO/scripts/sync/sync-bin.sh" --list)"; then
  err "Bash ツールの PATH: sync-bin.sh --list が失敗した"
  FAILED=$((FAILED + 1))
else
  SKIPPED=0
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    src="$HOME/bin/$name"
    dst="$SYSTEM_BIN/$name"
    [[ -e "$src" ]] || continue
    real=""
    [[ -L "$src" ]] && real="$(readlink -f "$src")"
    if [[ -z "$real" || ! -f "$real" || "$real" != "$REPO_REAL"/* ]]; then
      if [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]]; then
        if rm -f "$dst"; then
          err "Bash ツールの PATH: $src が hub の CLI へのリンクでないので、$dst から外した"
        else
          err "Bash ツールの PATH: $src が hub の CLI へのリンクでないのに、$dst を外せなかった"
        fi
      else
        err "Bash ツールの PATH: $src が hub の CLI へのリンクでないので、$dst に張らない"
      fi
      SKIPPED=$((SKIPPED + 1))
      continue
    fi
    if [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]]; then
      continue
    elif [[ -e "$dst" || -L "$dst" ]]; then
      err "Bash ツールの PATH: $dst にほかのものがあるので触らない"
      SKIPPED=$((SKIPPED + 1))
    elif ! ln -s "$src" "$dst"; then
      err "Bash ツールの PATH: $dst にリンクを張れなかった"
      SKIPPED=$((SKIPPED + 1))
    fi
  done <<< "$CMD_NAMES"
  if [[ "$SKIPPED" -eq 0 ]]; then
    info "Bash ツールの PATH: ~/bin の CLI を $SYSTEM_BIN にも張った"
  else
    FAILED=$((FAILED + 1))
  fi
fi

[[ "$FAILED" -eq 0 ]] || exit 1
exit 0
