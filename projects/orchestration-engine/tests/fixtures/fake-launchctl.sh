#!/usr/bin/env bash
# fake-launchctl.sh — 試験で本物の launchctl の代わりに渡す偽物（#726）。
#
# 試験はファイルの冒頭で `export OE_LAUNCHCTL=<このファイル>` を渡す。engine の launchd を書き換える処理
# （lib/launchd-job.sh）と、job の状態を読む処理（take と register root の表示）は、OE_LAUNCHCTL を通して
# launchctl を呼ぶので、試験から本物のユーザーの launchd に届かない。launchctl は HOME に関係なく本物の
# launchd を書き換えるので、HOME を一時ディレクトリにするだけでは守れない（knowledge item 01KZKBS28N0D8JF7DKYF9MW56C）。
#
# 振る舞い:
#   - 呼ばれた引数を FAKE_LAUNCHCTL_LOG に1行ずつ足す（無ければ記録しない）。FAKE_LAUNCHCTL_WATCH は下の注記。
#   - FAKE_LAUNCHCTL_STATE（ディレクトリ）が無ければ、どの呼び出しにも終了コード1を返す（既定）。
#   - FAKE_LAUNCHCTL_STATE があれば、ロードされている job を <state>/loaded.<label>.plist に持つ launchd のように振る舞う:
#       print gui/<uid>/<label>      ロードされていれば 0 と、本物に似た形の program・arguments・last exit code を出す。
#                                    ロードされていなければ 113（本物で job が無いときの終了コード）。
#       bootout gui/<uid>/<label>    ロードされていれば外して 0。無ければ 113。
#       bootstrap gui/<uid> <plist>  plist の Label でロードして 0。もうロードされていれば 37（本物の「既にある」に当たる）。
#   - 筋書きのファイル FAKE_LAUNCHCTL_SCRIPT（任意・1行に `<名前>=<値>`）で場合を組む:
#       print_rc=<n>            print の終了コードを <n> にする（出力は空）。
#       print_garbage=1         print が 0 を返し、program と arguments の無い出力を出す（読めない出力の場合）。
#       bootout_rc=<n>          bootout を、外さずに終了コード <n> で失敗させる。
#       bootstrap_fail=<n>      最初の <n> 回の bootstrap を、読み込まずに終了コード 5 で失敗させる。
#       print_after_bootout_rc=<n>
#                               bootout を呼んだあと（外せたかどうかによらず）、bootstrap の前の print の終了コードを <n> にする
#                               （外したかを確かめられない場合）。
#       print_after_bootstrap_rc=<n>
#                               bootstrap が成功したあとの print の終了コードを <n> にする（確かめだけが失敗する場合）。
#       last_exit=<n>           print の last exit code に出す値（既定 0）。
#       bootout_hold=<path>     bootout の始めに <path>.in を作り、<path> ができるまで（30秒まで）待つ（job の再登録の本体の途中で
#                               ほかの job の再登録を動かす場合）。
set -u

log="${FAKE_LAUNCHCTL_LOG:-}"
[ -z "$log" ] || printf '%s\n' "$*" >> "$log"
# FAKE_LAUNCHCTL_WATCH（任意・ファイルのパス）: 呼ばれた時点でそのファイルがあったかを `watch <サブコマンド> <exists|absent>` で記録する
# （reinstall-pending.json を前の job を外したあと、ロードする前に書いたかを確かめるため）。
w="${FAKE_LAUNCHCTL_WATCH:-}"
if [ -n "$log" ] && [ -n "$w" ]; then
  if [ -e "$w" ]; then printf 'watch %s exists\n' "${1:-}" >> "$log"; else printf 'watch %s absent\n' "${1:-}" >> "$log"; fi
fi

state="${FAKE_LAUNCHCTL_STATE:-}"
[ -n "$state" ] && [ -d "$state" ] || exit 1

scr="${FAKE_LAUNCHCTL_SCRIPT:-}"
opt() { # opt <名前> — 筋書きの値を出す（無ければ空）
  [ -n "$scr" ] && [ -r "$scr" ] || return 0
  sed -n "s/^$1=//p" "$scr" | tail -1
}

label_of_target() { printf '%s' "${1##*/}"; }

case "${1:-}" in
  print)
    lab="$(label_of_target "${2:-}")"
    rc="$(opt print_rc)"
    if [ -f "$state/bootstrapped" ]; then
      r2="$(opt print_after_bootstrap_rc)"; [ -z "$r2" ] || rc="$r2"
    elif [ -f "$state/bootedout" ]; then
      r3="$(opt print_after_bootout_rc)"; [ -z "$r3" ] || rc="$r3"
    fi
    if [ -n "$rc" ]; then exit "$rc"; fi
    f="$state/loaded.${lab}.plist"
    [ -f "$f" ] || exit 113
    if [ "$(opt print_garbage)" = "1" ]; then
      printf '%s = {\n\tstate = waiting\n}\n' "${2:-}"; exit 0
    fi
    printf '%s = {\n\tactive count = 0\n\tpath = %s\n\ttype = LaunchAgent\n\tstate = not running\n\n' "${2:-}" "$(cat "$state/path.${lab}" 2>/dev/null)"
    n="$(/usr/bin/plutil -extract ProgramArguments raw -o - "$f" 2>/dev/null)"
    printf '\tprogram = %s\n' "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$f" 2>/dev/null)"
    printf '\targuments = {\n'
    i=0
    while [ "$i" -lt "${n:-0}" ]; do
      printf '\t\t%s\n' "$(/usr/bin/plutil -extract "ProgramArguments.$i" raw -o - "$f" 2>/dev/null)"
      i=$((i + 1))
    done
    printf '\t}\n\n\tlast exit code = %s\n}\n' "$(opt last_exit | grep . || echo 0)"
    exit 0 ;;
  bootout)
    lab="$(label_of_target "${2:-}")"
    h="$(opt bootout_hold)"
    if [ -n "$h" ]; then
      : > "${h}.in"; i=0
      while [ ! -e "$h" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
    fi
    : > "$state/bootedout"
    rc="$(opt bootout_rc)"; [ -z "$rc" ] || exit "$rc"
    f="$state/loaded.${lab}.plist"
    [ -f "$f" ] || exit 113
    rm -f "$f" "$state/path.${lab}"
    exit 0 ;;
  bootstrap)
    p="${3:-}"
    [ -f "$p" ] || exit 5
    n="$(opt bootstrap_fail)"; n="${n:-0}"
    c="$(cat "$state/bootstrap_count" 2>/dev/null || echo 0)"
    c=$((c + 1)); printf '%s' "$c" > "$state/bootstrap_count"
    if [ "$c" -le "$n" ]; then exit 5; fi
    lab="$(/usr/bin/plutil -extract Label raw -o - "$p" 2>/dev/null)" || exit 5
    [ ! -f "$state/loaded.${lab}.plist" ] || exit 37
    cp "$p" "$state/loaded.${lab}.plist"
    printf '%s' "$p" > "$state/path.${lab}"
    : > "$state/bootstrapped"
    exit 0 ;;
esac
exit 1
