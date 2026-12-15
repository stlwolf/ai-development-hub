#!/usr/bin/env bash
# cloud-gate.sh — plugin hub-cloud-guard の hook の入口（#785）。
#
# 使い方: cloud-gate.sh <同じディレクトリの hook の script の名前>
#
# 次の2つがそろうときだけ、標準入力をそのまま渡して hook の script を走らせる。そろわなければ
# 何もせず通す（exit 0）。
#   - CLAUDE_CODE_REMOTE が true（cloud のセッション）。手元では sync で配った ~/.claude の hook が
#     動くので、二重にしない。
#   - コマンドを走らせる場所が hub のリポジトリの中。アカウントで有効にした plugin は、ほかの
#     リポジトリの cloud のセッションにも届くので、hub の決まり（コミットの形など）をそこへ持ち込まない。
#     場所は hook の入力の cwd で見て、無ければ CLAUDE_PROJECT_DIR、それも無ければいまの場所で見る。
#     hub かどうかは、その場所の git の origin がリポジトリ stlwolf/ai-development-hub を指すかで見る。
#
# 限界: コマンドの中で別のリポジトリへ cd してから走らせるもの（cd ../other && git commit ...）は、
# 入力の cwd が hub なので hub として扱う。

set -uo pipefail

HUB_REPO_RE='[/:]stlwolf/ai-development-hub(\.git)?/?$'

script="${1:-}"
case "$script" in
  ''|*/*) echo "cloud-gate: hook の script の名前が正しくない: $script" >&2; exit 0 ;;
esac

[ "${CLAUDE_CODE_REMOTE:-}" = true ] || exit 0

input="$(cat)"

dir=""
if command -v jq >/dev/null 2>&1; then
  dir="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null || true)"
fi
[ -n "$dir" ] || dir="${CLAUDE_PROJECT_DIR:-$PWD}"

origin="$(git -C "$dir" remote get-url origin 2>/dev/null || true)"
printf '%s' "$origin" | grep -Eq "$HUB_REPO_RE" || exit 0

# パイプでなく here-string で渡す。標準入力を読まずに抜ける script でも、書き手が SIGPIPE で
# 落ちて終了コードが変わることがない。
exec bash "$(dirname "$0")/$script" <<< "$input"
