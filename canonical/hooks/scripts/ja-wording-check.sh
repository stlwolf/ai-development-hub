#!/bin/bash
# ja-wording-check.sh — AI が足した行の日本語を検査し、指摘を返すだけの PostToolUse の hook（#741）
#
# 本体は同じ置き場の ja-wording-check.py（Python 3 の標準ライブラリだけ）。sync は .sh だけを
# 各ツールの hooks/ に symlink で張るので、自分の symlink をたどって正本の置き場を求める。
# 作業は止めない: どの場合も exit 0 で終わり、出すのは何も無いか完全な JSON 1つだけ。
#   - Claude Code: PostToolUse の matcher Write|Edit
#   - Codex: PostToolUse の matcher apply_patch
# 指摘は hookSpecificOutput.additionalContext で AI に返す。decision も continue も出さない。
#
# 発火の記録（DJ-9）: 起動したときに .run、終わるときに結果を1つだけ書く。
#   skip  対象外（git の外・種類・日本語なし・差分が無い・位置が一通りに決まらない）
#   clean 検査を終えて指摘が0件
#   hit   検査を終えて指摘を返した
#   error 検査を終えられなかった（入力が壊れている・例外・期限切れ・python3 か本体が無い）
# 記録の守り方は cc-lint.sh の hfr と同じ（通常のファイルでなければ触らない・失敗しても結果に効かない）。
# cc-lint.sh などの3本が byte 一致で持つ共有の節とは別に、スロットの名前を変えて写している。

set -u
# 呼び出し元から SHELLOPTS で errexit を受け継いでも、本体の終了コードを受けて exit 0 まで進む。
set +e

HFR_HOOK="ja-wording-check"
if   [ -n "${HOOK_FIRING_DIR:-}" ]; then HFR_DIR="$HOOK_FIRING_DIR"
elif [ -n "${HOME:-}" ];           then HFR_DIR="${HOME}/.claude/state/hook-firing"
else                                    HFR_DIR=""
fi
# ツールは呼び出されたパス（$0）で見分ける。sync で張った symlink から呼ばれれば claude か codex になる。
case "$0" in
  *.codex/*)  HFR_TOOL="codex"  ;;
  *.cursor/*) HFR_TOOL="cursor" ;;
  *.claude/*) HFR_TOOL="claude" ;;
  *)          HFR_TOOL="unknown" ;;
esac
HFR_BASE="${HFR_DIR}/tally/${HFR_TOOL}/${HFR_HOOK}"

hfr_appendable() {
  if [ -e "$1" ] && [ ! -f "$1" ]; then
    return 1
  fi
  return 0
}

hfr() {
  local slot="${1:-}"
  [ -n "$HFR_DIR" ] || return 0
  case "$slot" in run|skip|clean|hit|error) ;; *) return 0 ;; esac
  hfr_appendable "${HFR_BASE}.${slot}" || return 0
  printf 'x' 2>/dev/null >> "${HFR_BASE}.${slot}" || {
    ( set +e +u
      mkdir -p "${HFR_DIR}/tally/${HFR_TOOL}" 2>/dev/null
      printf 'x' 2>/dev/null >> "${HFR_BASE}.${slot}" && exit 0
      hfr_appendable "${HFR_DIR}/diag.jsonl" || exit 0
      printf '{"ts":"%s","hook":"%s","tool":"%s","kind":"env-error","reason":"tally-append-failed","slot":"%s"}\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" "$HFR_HOOK" "$HFR_TOOL" "$slot" \
        2>/dev/null >> "${HFR_DIR}/diag.jsonl"
    ) >/dev/null 2>&1 || :
  }
  return 0
}

hfr run

# 自分の symlink をたどって正本の置き場を求める（macOS の readlink -f の有無に頼らない）。
self="$0"
hops=0
while [ -L "$self" ] && [ "$hops" -lt 20 ]; do
  link=$(readlink "$self" 2>/dev/null) || break
  case "$link" in
    /*) self="$link" ;;
    *)  self="$(dirname "$self")/${link}" ;;
  esac
  hops=$((hops + 1))
done
body="$(cd "$(dirname "$self")" 2>/dev/null && pwd)/ja-wording-check.py"

# 本体を呼べないときは、入力を読まずにすぐ終わる（標準入力が閉じられないと、読むあいだ待ち続けるため）。
if ! command -v python3 >/dev/null 2>&1 || [ ! -f "$body" ]; then
  hfr error
  exit 0
fi

out=$(python3 -I "$body" --hook 2>/dev/null)
rc=$?

# 出すのは完全な JSON 1つだけ。本体が異常な終わり方をしたときと、JSON として読めないときは何も出さない。
valid=0
if [ "$rc" -eq 3 ] || [ "$rc" -eq 5 ]; then
  if [ -n "$out" ] && printf '%s' "$out" | python3 -I -c 'import json,sys; json.load(sys.stdin)' >/dev/null 2>&1; then
    valid=1
  fi
fi

case "$rc" in
  0) hfr clean ;;
  3) if [ "$valid" -eq 1 ]; then hfr hit; else hfr error; fi ;;
  4) hfr skip ;;
  *) hfr error ;;
esac

if [ "$valid" -eq 1 ]; then
  printf '%s\n' "$out"
fi
exit 0
