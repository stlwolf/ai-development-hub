#!/usr/bin/env bash
# 試験の名前に ~/bin/oe の書き方をそのまま使う（展開しない）ので SC2088 を外す。
# shellcheck disable=SC2088
set -uo pipefail

# test_launchd_job.sh — lib/launchd-job.sh（#726・見張りの job をひな形から登録し直す）の検証。
#
# 本物の launchd と ~/Library/LaunchAgents に届かない形で回す（knowledge item 01KZKBS28N0D8JF7DKYF9MW56C）:
#   - launchctl は偽物（tests/fixtures/fake-launchctl.sh）を OE_LAUNCHCTL で渡す。偽物はロードされた job を一時ディレクトリに持つ。
#   - job の再登録を呼ぶ場合は、HOME を一時ディレクトリにしたサブシェルの中で呼ぶ。
#   - 本物の形のガードは、判定の関数（oe_lj_guard_real）に値を渡して試す。偽物を渡さずに job の再登録を呼ぶ試験は書かない
#     （本体のチェックアウトで試験を回すと、engine の場所のガードが通ってしまうため・plan の DJ-3）。
#   - 偽物を渡して HOME を実際のホームディレクトリにした場合だけ、job の再登録を呼んで止まることを確かめる。その前後で本物の plist の
#     要約値が変わらないことも見る。実際のホームディレクトリは、試験を流す側の HOME によらず、ガードと同じ形（id -un の ~）で決める
#     （HOME を一時ディレクトリにして流しても、本物の場合を試し、本物の plist を見る）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LIB="$PROJECT_DIR/lib/launchd-job.sh"
FAKE_LC="$PROJECT_DIR/tests/fixtures/fake-launchctl.sh"
TEMPLATE="$PROJECT_DIR/launchd/com.stlwolf.oe-vitals.plist.template"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }
[ -x /usr/bin/plutil ] || { echo "SKIP: plutil required (macOS)"; exit 0; }

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); echo "  PASS: $1"; }
ng()  { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; [ -z "${2:-}" ] || printf '    %s\n' "$2"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) ng "$1" "want [$3] in: $2" ;; esac; }
hasnt() { case "$2" in *"$3"*) ng "$1" "did not want [$3] in: $2" ;; *) ok "$1" ;; esac; }
# t <名前> <検査のコマンド...> — コマンドが成功すれば PASS
t() { local n="$1"; shift; if "$@"; then ok "$n"; else ng "$n"; fi; }
eqv() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1" "want [$3] got [$2]"; fi; }

_TMP="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP"; oe_test_exit' EXIT
REAL_UID="$(id -u)"
# shellcheck disable=SC2016  # 子の bash が展開する
REAL_HOME="$(bash -c '. "$1"; _oe_lj_real_home' _ "$LIB")"
[ -n "$REAL_HOME" ] || { echo "FAIL: 実際のホームディレクトリを決められない（id -un）"; exit 1; }
REAL_PLIST="$REAL_HOME/Library/LaunchAgents/com.stlwolf.oe-vitals.plist"
real_sum() { if [ -f "$REAL_PLIST" ]; then shasum -a 256 "$REAL_PLIST" | awk '{print $1}'; else echo none; fi; }
REAL_SUM_BEFORE="$(real_sum)"

export OE_LAUNCHCTL="$FAKE_LC"
export OE_LJ_RETRY_SLEEP=0
unset OE_VITALS_PLIST_TEMPLATE 2>/dev/null || true

# 1つの場合の足場: 一時ディレクトリの HOME・偽物の launchctl の状態・入口 ~/bin/oe・wez の stub。
setup() { # setup <name>
  C="$_TMP/$1"; FH="$C/home"; mkdir -p "$FH/bin" "$C/lc" "$C/lease"
  ln -s "$PROJECT_DIR/bin/oe" "$FH/bin/oe"
  printf '#!/bin/sh\nexit 0\n' > "$FH/bin/wez"; chmod +x "$FH/bin/wez"
  LCLOG="$C/lc.log"; : > "$LCLOG"
  PLIST="$FH/Library/LaunchAgents/com.stlwolf.oe-vitals.plist"
  ST="$FH/.claude/state/oe-vitals"
  SCRIPT="$C/script"; : > "$SCRIPT"
}
# job の再登録を、HOME を一時ディレクトリにしたサブシェルで呼ぶ。OUT と RC に結果を残す。
run_install() {
  OUT="$( HOME="$FH" OE_EVENT_DIR="$FH/.claude/state" OE_LEASE_DIR="$C/lease" \
          FAKE_LAUNCHCTL_LOG="$LCLOG" FAKE_LAUNCHCTL_STATE="$C/lc" FAKE_LAUNCHCTL_SCRIPT="$SCRIPT" \
          FAKE_LAUNCHCTL_WATCH="$FH/.claude/state/oe-vitals/reinstall-pending.json" \
          bash -c '. "$1/lib/lease.sh"; . "$1/lib/launchd-job.sh"; oe_lj_install' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
}
render_for() { sed "s|__HOME__|$1|g" "${2:-$TEMPLATE}"; }
loaded_file() { printf '%s' "$C/lc/loaded.com.stlwolf.oe-vitals.plist"; }
# 前の job（#726 の前の形）をロードされている状態と手元の plist に置く。
seed_old_job() {
  mkdir -p "$(dirname "$PLIST")"
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>com.stlwolf.oe-vitals</string>
<key>ProgramArguments</key><array><string>/old/engine/bin/oe-vitals</string></array></dict></plist>
EOF
  cp "$PLIST" "$(loaded_file)"; printf '%s' "$PLIST" > "$C/lc/path.com.stlwolf.oe-vitals"
}

echo "=== [1] 初めて置く: plist を置き、ロードし、reinstall-pending.json と要約値の記録を書く ==="
setup c1
run_install
eqv "rc 0" "$RC" "0"
has "結果は installed" "$OUT" "oe-vitals install: installed"
t "plist を置いた" [ -f "$PLIST" ]
eqv "plist はひな形から作ったもの" "$(cat "$PLIST")" "$(render_for "$FH")"
t "偽物の launchd にロードされた" [ -f "$(loaded_file)" ]
hasnt "ロードされていない job は外さない" "$(cat "$LCLOG")" "bootout"
has "bootstrap を gui/<uid> と plist で呼ぶ" "$(cat "$LCLOG")" "bootstrap gui/${REAL_UID} ${PLIST}"
t "reinstall-pending.json を書いた" [ -f "$ST/reinstall-pending.json" ]
has "識別子が結果に出る" "$OUT" "識別子 $(jq -r .id "$ST/reinstall-pending.json" 2>/dev/null)"
eqv "未通知の分は無い" "$(jq -c .backlog "$ST/reinstall-pending.json" 2>/dev/null)" "[]"
eqv "要約値の記録は置いた plist の sha256" "$(cat "$ST/installed-plist.sha256" 2>/dev/null)" "$(shasum -a 256 "$PLIST" | awk '{print $1}')"
t "初めて置くときは .bak が無い" [ ! -e "${PLIST}.bak" ]
t "ロックを持ったままにしない" /usr/bin/lockf -k -s -t 0 "$ST/install.lock" true
t "ログの置き場を作った" [ -d "$FH/.claude/state/oe-vitals" ]

echo "=== [2] 2回目は何もしない（冪等） ==="
: > "$LCLOG"
run_install
eqv "rc 0" "$RC" "0"
has "結果は unchanged" "$OUT" "oe-vitals install: unchanged"
hasnt "bootout を呼ばない" "$(cat "$LCLOG")" "bootout"
hasnt "bootstrap を呼ばない" "$(cat "$LCLOG")" "bootstrap"

echo "=== [3] ひな形が変われば job を登録し直す: 前の plist を .bak に写し、外したあと・ロードする前に reinstall-pending.json を書く ==="
sed 's|<integer>900</integer>|<integer>600</integer>|' "$TEMPLATE" > "$C/new.template"
rm -f "$ST/reinstall-pending.json"; : > "$LCLOG"
OLD_CONTENT="$(cat "$PLIST")"
OE_VITALS_PLIST_TEMPLATE="$C/new.template" run_install
eqv "rc 0" "$RC" "0"
has "結果は installed" "$OUT" "oe-vitals install: installed"
eqv ".bak は前の plist" "$(cat "${PLIST}.bak")" "$OLD_CONTENT"
has "新しいひな形の値になった" "$(cat "$PLIST")" "<integer>600</integer>"
L="$(grep -n '' "$LCLOG")"
bo="$(grep -n '^bootout' "$LCLOG" | head -1 | cut -d: -f1)"; bs="$(grep -n '^bootstrap' "$LCLOG" | head -1 | cut -d: -f1)"
if [ -n "$bo" ] && [ -n "$bs" ] && [ "$bo" -lt "$bs" ]; then ok "bootout のあとに bootstrap"; else ng "bootout のあとに bootstrap" "$L"; fi
has "外す時点では reinstall-pending.json が無い" "$(cat "$LCLOG")" "watch bootout absent"
has "ロードする時点では reinstall-pending.json がある" "$(cat "$LCLOG")" "watch bootstrap exists"

echo "=== [4] 手元の plist と要約値の記録が同じでも、ロードされている中身が違えば job を登録し直す ==="
setup c4
run_install >/dev/null
# ロードされている中身だけを前の形に差し替える（mv のあと bootout の前に止まった場合など）。
seed_old_loaded() { cat > "$(loaded_file)" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>com.stlwolf.oe-vitals</string>
<key>ProgramArguments</key><array><string>/old/engine/bin/oe-vitals</string></array></dict></plist>
EOF
}
seed_old_loaded; : > "$LCLOG"
run_install
eqv "rc 0" "$RC" "0"
has "結果は installed" "$OUT" "oe-vitals install: installed"
has "bootout を呼ぶ" "$(cat "$LCLOG")" "bootout gui/${REAL_UID}/com.stlwolf.oe-vitals"
has "ロードされた中身が新しい形になった" "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$(loaded_file)")" "vitals"

echo "=== [5] 事前の確認: ~/bin/oe vitals --probe が通らない（古い作り）なら、いまの job に触れない ==="
setup c5
seed_old_job
rm -f "$FH/bin/oe"
# 古い作りの oe-vitals の代わり（--probe を知らない引数として終了コード2で止まる）
cat > "$FH/bin/oe" <<'EOF'
#!/bin/sh
echo "oe-vitals: unknown option: $2" >&2
exit 2
EOF
chmod +x "$FH/bin/oe"
BEFORE="$(cat "$PLIST")"
run_install
eqv "rc 4" "$RC" "4"
has "結果は precheck-failed" "$OUT" "oe-vitals install: precheck-failed"
has "理由は --probe" "$OUT" "--probe"
eqv "launchctl を呼んでいない" "$(cat "$LCLOG")" ""
eqv "手元の plist は変わらない" "$(cat "$PLIST")" "$BEFORE"
t "reinstall-pending.json を書かない" [ ! -e "$ST/reinstall-pending.json" ]

echo "=== [6] 事前の確認: job の PATH で wez が見つからなければ止まる ==="
setup c6
rm -f "$FH/bin/wez"
WEZ_REAL="$(PATH=/opt/homebrew/bin:/usr/bin:/bin command -v wez 2>/dev/null || true)"
run_install
if [ -n "$WEZ_REAL" ]; then
  echo "  (skip: この Mac の job の PATH に wez がある: ${WEZ_REAL})"
else
  eqv "rc 4" "$RC" "4"
  has "理由は jq か wez" "$OUT" "jq か wez が見つからない"
fi

echo "=== [7] bootstrap が2回とも失敗したら、reinstall-pending.json を消して前の plist に戻してロードする ==="
setup c7
seed_old_job
OLD_CONTENT="$(cat "$PLIST")"
echo "bootstrap_fail=2" > "$SCRIPT"
run_install
eqv "rc 1" "$RC" "1"
has "結果は rolled-back" "$OUT" "oe-vitals install: rolled-back"
eqv "手元の plist は前のもの" "$(cat "$PLIST")" "$OLD_CONTENT"
eqv "ロードされているのは前の job" "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$(loaded_file)")" "/old/engine/bin/oe-vitals"
t "reinstall-pending.json を消した" [ ! -e "$ST/reinstall-pending.json" ]
t "要約値の記録を書かない" [ ! -e "$ST/installed-plist.sha256" ]
eqv "bootstrap は3回（やり直し1回と戻す1回）" "$(grep -c '^bootstrap' "$LCLOG")" "3"

echo "=== [8] 初めて置くときに bootstrap が失敗したら、置いた plist を外して「見張りの job が無い」と出す ==="
setup c8
echo "bootstrap_fail=9" > "$SCRIPT"
run_install
eqv "rc 1" "$RC" "1"
has "見張りの job が無いと出す" "$OUT" "見張りの job が無い"
t "置いた plist を外した" [ ! -e "$PLIST" ]
t "reinstall-pending.json を消した" [ ! -e "$ST/reinstall-pending.json" ]

echo "=== [9] 戻す bootstrap も失敗したら、見張りの job がロードされていないと出し、.bak を残す ==="
setup c9
seed_old_job
echo "bootstrap_fail=9" > "$SCRIPT"
run_install
eqv "rc 1" "$RC" "1"
has "ロードされていないと出す" "$OUT" "見張りの job がロードされていない"
t ".bak を残した" [ -f "${PLIST}.bak" ]

echo "=== [10] launchctl print が 113 でも 0 でもない・読めない出力なら job を登録し直さない ==="
setup c10
seed_old_job
echo "print_rc=5" > "$SCRIPT"
BEFORE="$(cat "$PLIST")"
run_install
eqv "rc 5" "$RC" "5"
has "結果は unconfirmed" "$OUT" "oe-vitals install: unconfirmed"
hasnt "bootout を呼ばない" "$(cat "$LCLOG")" "bootout"
eqv "手元の plist は変わらない" "$(cat "$PLIST")" "$BEFORE"
echo "print_garbage=1" > "$SCRIPT"; : > "$LCLOG"
run_install
eqv "読めない出力でも rc 5" "$RC" "5"
hasnt "読めない出力でも bootout を呼ばない" "$(cat "$LCLOG")" "bootout"

echo "=== [11] bootstrap のあとに確かめだけが失敗したら、戻さずに unconfirmed と出す ==="
setup c11
seed_old_job
echo "print_after_bootstrap_rc=5" > "$SCRIPT"
run_install
eqv "rc 5" "$RC" "5"
has "戻していないと出す" "$OUT" "戻していない"
has "ロードされているのは新しい job" "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$(loaded_file)")" "vitals"
t "reinstall-pending.json は残す（RunAtLoad の走査が処理する）" [ -f "$ST/reinstall-pending.json" ]
t "確かめられないので要約値の記録を書かない" [ ! -e "$ST/installed-plist.sha256" ]

echo "=== [12] 前回が途中で止まった（手元の plist が既に新しい）ときは .bak を上書きしない ==="
setup c12
seed_old_job
mkdir -p "$ST"
echo "OLDEST" > "${PLIST}.bak"
render_for "$FH" > "$PLIST"
run_install
eqv "rc 0" "$RC" "0"
eqv ".bak は前回のまま" "$(cat "${PLIST}.bak")" "OLDEST"
has "ロードされた中身が新しい形になった" "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$(loaded_file)")" "vitals"

echo "=== [13] 前の job を外せなかったら、手元の plist を前に戻して失敗と出す ==="
setup c13
seed_old_job
OLD_CONTENT="$(cat "$PLIST")"
echo "bootout_rc=5" > "$SCRIPT"
run_install
eqv "rc 1" "$RC" "1"
has "外せなかったと出す" "$OUT" "前の job を外せなかった"
eqv "手元の plist は前のもの" "$(cat "$PLIST")" "$OLD_CONTENT"
hasnt "bootstrap を呼ばない" "$(cat "$LCLOG")" "bootstrap"
t "reinstall-pending.json を書かない" [ ! -e "$ST/reinstall-pending.json" ]

echo "=== [14] ロック（lockf）: 持ち主が生きていれば待たずに飛ばし、持ち主が死ねば次の job の再登録が取れる ==="
setup c14
mkdir -p "$ST"
HOLD_READY="$C/hold.ready"
# shellcheck disable=SC2016  # 子の sh が展開する
/usr/bin/lockf -k -s "$ST/install.lock" /bin/sh -c 'printf "%s %s\n" "$$" "$1" > "$2"; : > "$3"; exec sleep 30' _ "$(( $(date +%s) - 300 ))" "$ST/install.lock" "$HOLD_READY" &
HOLD_LF=$!
i=0; while [ ! -e "$HOLD_READY" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
run_install
eqv "生きている持ち主なら rc 6" "$RC" "6"
has "結果は busy" "$OUT" "oe-vitals install: busy"
has "持ち主の pid を出す" "$OUT" "ほかの job の再登録（pid "
has "120 秒を過ぎていればそのことを出す" "$OUT" "秒が過ぎている"
hasnt "bootstrap を呼ばない" "$(cat "$LCLOG")" "bootstrap"
read -r HOLD_PID _ < "$ST/install.lock"
kill -9 "$HOLD_PID" 2>/dev/null; wait "$HOLD_LF" 2>/dev/null
run_install
eqv "持ち主が死ねば次の job の再登録が取れて rc 0" "$RC" "0"
has "結果は installed" "$OUT" "oe-vitals install: installed"
t "ロックを持ったままにしない" /usr/bin/lockf -k -s -t 0 "$ST/install.lock" true
# job の再登録の本体が動いているあいだは、本体を呼んだプロセスが落ちても、ほかの job の再登録はロックを取れない（実装SO の3回目の指摘）。
setup c14b
seed_old_job
echo "bootout_hold=$C/release" > "$SCRIPT"
( run_install; printf '%s' "$RC" > "$C/a.rc" ) &
APID=$!
i=0; while [ ! -e "$C/release.in" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
t "本体が前の job を外すところで待っている" [ -e "$C/release.in" ]
run_install
eqv "本体が動いていれば rc 6" "$RC" "6"
has "本体の pid を出す" "$OUT" "ほかの job の再登録（pid "
read -r WPID _ < "$ST/install.lock"
CPID="$(ps -o ppid= -p "$WPID" | tr -d ' ')"
has "本体を呼んだのは job の再登録の関数" "$(ps -o command= -p "$CPID")" "oe_lj_install"
kill -9 "$CPID" 2>/dev/null
sleep 0.3
t "本体を呼んだプロセスが落ちても本体は動いている" kill -0 "$WPID"
run_install
eqv "本体を呼んだプロセスが落ちても、ほかの job の再登録は rc 6" "$RC" "6"
: > "$C/release"
i=0; while kill -0 "$WPID" 2>/dev/null && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
wait "$APID" 2>/dev/null
if kill -0 "$WPID" 2>/dev/null; then ng "本体は終わる"; else ok "本体は終わる"; fi
run_install
eqv "本体が終われば次の job の再登録が取れて rc 0" "$RC" "0"
eqv "ロードされているのは新しい job" "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$(loaded_file)")" "$FH/bin/oe"

echo "=== [15] 未通知の分: reinstall-pending.json を書いた時点で binding のプロセスが無い統括の lease を、lease_id・generation・binding の組で記録する ==="
setup c15
( : ) & DEADPID=$!; wait "$DEADPID" 2>/dev/null
ALIVE_ST="$(LC_ALL=C ps -o lstart= -p $$ | tr -s ' ' | sed -e 's/^ //' -e 's/ $//')"
mklease() { # mklease <id> <ws> <name> <gen> <pid> <started>
  jq -cn --arg id "$1" --arg ws "$2" --arg n "$3" --argjson g "$4" --argjson p "$5" --arg st "$6" '
    {format:1, lease_id:$id, kind:"supervisor", label:"cockpit", workspace:$ws, parent_lease_id:"", state:"open",
     created_at:"2026-12-01T00:00:00Z", closed_at:"", epoch:1, current_generation:$g,
     generations:[{generation:$g, state:"active", started_at:"2026-12-01T00:00:00Z", retired_at:"", successor:null,
                   session_ids:[], binding:{pid:$p, started:$st, comm:"claude", bound_at:"2026-12-01T00:00:00Z"}}]}
    + (if $n != "" then {supervisor_name:$n} else {} end)' > "$C/lease/$1.json"
}
mklease 01AAAAAAAAAAAAAAAAAAAAAAAA "$C/ws1" "" 3 "$DEADPID" "Mon Dec  1 00:00:00 2026"
mklease 01BBBBBBBBBBBBBBBBBBBBBBBB "$C/ws1" "pages" 1 "$$" "$ALIVE_ST"
run_install
eqv "rc 0" "$RC" "0"
eqv "未通知の分は死んだ binding の1件" "$(jq -r '.backlog | length' "$ST/reinstall-pending.json")" "1"
eqv "組は lease_id・generation・pid・開始時刻" "$(jq -r '.backlog[0] | "\(.lease_id) \(.generation) \(.pid)"' "$ST/reinstall-pending.json")" "01AAAAAAAAAAAAAAAAAAAAAAAA 3 ${DEADPID}"

echo "=== [16] 試験の形のガード: 偽物を渡しても HOME が実際のホームディレクトリなら、plist も書かず launchctl も呼ばない ==="
setup c16
REALHOME_LOG="$C/real.log"; : > "$REALHOME_LOG"
OUT="$( HOME="$REAL_HOME" FAKE_LAUNCHCTL_LOG="$REALHOME_LOG" FAKE_LAUNCHCTL_STATE="$C/lc" \
        bash -c '. "$1/lib/launchd-job.sh"; oe_lj_install' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
eqv "rc 3" "$RC" "3"
has "結果は refused" "$OUT" "oe-vitals install: refused"
has "理由は HOME が実際のホームディレクトリ" "$OUT" "HOME が実際のホームディレクトリなので"
eqv "launchctl を呼んでいない" "$(cat "$REALHOME_LOG")" ""
eqv "本物の plist は変わらない" "$(real_sum)" "$REAL_SUM_BEFORE"
OUT="$( unset HOME; FAKE_LAUNCHCTL_LOG="$REALHOME_LOG" FAKE_LAUNCHCTL_STATE="$C/lc" \
        bash -c '. "$1/lib/launchd-job.sh"; oe_lj_install' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
eqv "HOME が無ければ rc 3" "$RC" "3"
eqv "HOME が無くても launchctl を呼ばない" "$(cat "$REALHOME_LOG")" ""
t "/Library の下へ書かない" [ ! -e /Library/LaunchAgents/com.stlwolf.oe-vitals.plist.bak ]

echo "=== [17] 試験の形のガード（判定の関数） ==="
# shellcheck source=../lib/launchd-job.sh
. "$LIB"
RH="$(_oe_lj_real_home)"
G="$C/g"; mkdir -p "$G/home"
oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$FAKE_LC" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals" >/dev/null; eqv "一時ディレクトリの HOMEと偽物なら通る" "$?" "0"
R="$(oe_lj_guard_test 0 "$G/home" "$RH" "$FAKE_LC" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "uid 0 なら止まる" "$?" "1"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" /bin/launchctl "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "本物の launchctl を渡したら止まる" "$?" "1"
has "理由は本物の launchctl" "$R" "本物の launchctl"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$FAKE_LC" "$C/elsewhere/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "plist の置き場が HOME の外なら止まる" "$?" "1"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$FAKE_LC" "$G/home/Library/LaunchAgents" "$C/elsewhere/oe-vitals")"; eqv "記録の置き場が HOME の外なら止まる" "$?" "1"
mkdir -p "$C/elsewhere"; ln -s "$C/elsewhere" "$G/home/Library"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$FAKE_LC" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "Library が HOME の外への symlink なら止まる" "$?" "1"
R="$(oe_lj_guard_test "$REAL_UID" "$RH" "$RH" "$FAKE_LC" "$RH/Library/LaunchAgents" "$RH/.claude/state/oe-vitals")"; eqv "HOME が実際のホームディレクトリなら止まる" "$?" "1"

echo "=== [18] 本物の形のガード（判定の関数・偽物を渡さずに job の再登録を呼ぶ試験は書かない） ==="
E1="$C/engine1"; E2="$C/engine2"; mkdir -p "$E1" "$E2"
oe_lj_guard_real "$REAL_UID" "$RH" "$RH" "$E1" "$E1" "" "" >/dev/null; eqv "実際のホームディレクトリ・同じ engine・置き場の上書きなしなら通る" "$?" "0"
oe_lj_guard_real "$REAL_UID" "$RH" "$RH" "$E1" "$E1" "1" "$RH/.claude/state" >/dev/null; eqv "OE_EVENT_DIR が既定と同じなら通る" "$?" "0"
R="$(oe_lj_guard_real 0 "$RH" "$RH" "$E1" "$E1" "" "")"; eqv "uid 0 なら止まる" "$?" "1"
R="$(oe_lj_guard_real "$REAL_UID" "$G/home" "$RH" "$E1" "$E1" "" "")"; eqv "HOME が一時ディレクトリなら止まる" "$?" "1"
R="$(oe_lj_guard_real "$REAL_UID" "/" "$RH" "$E1" "$E1" "" "")"; eqv "HOME が / なら止まる" "$?" "1"
R="$(oe_lj_guard_real "$REAL_UID" "$RH" "$RH" "$E2" "$E1" "" "")"; eqv "動いている engine が ~/bin/oe の指す先と違えば止まる" "$?" "1"
has "理由は engine の場所" "$R" "~/bin/oe の指す engine"
R="$(oe_lj_guard_real "$REAL_UID" "$RH" "$RH" "$E1" "" "" "")"; eqv "~/bin/oe の指す先が決まらなければ止まる" "$?" "1"
R="$(oe_lj_guard_real "$REAL_UID" "$RH" "$RH" "$E1" "$E1" "1" "$C/other-state")"; eqv "OE_EVENT_DIR が上書きされていれば止まる" "$?" "1"
has "理由は OE_EVENT_DIR" "$R" "OE_EVENT_DIR が上書きされている"
ln -s "$E1" "$C/engine1-link"
oe_lj_guard_real "$REAL_UID" "$RH" "$RH" "$C/engine1-link" "$E1" "" "" >/dev/null; eqv "engine の場所は物理のパスで比べる" "$?" "0"
# ~/bin/oe の指す先を symlink を1段ずつたどって引く
mkdir -p "$C/eh/bin" "$C/eng/bin"; : > "$C/eng/bin/oe"; ln -s "$C/eng/bin/oe" "$C/mid-oe"; ln -s "$C/mid-oe" "$C/eh/bin/oe"
eqv "~/bin/oe の指す engine のルートディレクトリを引く" "$(_oe_lj_entry_engine "$C/eh")" "$(cd "$C/eng" && pwd -P)"

echo "=== [19] latest.json の鮮度（3値） ==="
LF="$C/latest.json"
R="$(oe_lj_vitals_freshness "$LF" 10000 2700)"; has "記録が無ければ indeterminate" "$R" "indeterminate"
echo "not json" > "$LF"
R="$(oe_lj_vitals_freshness "$LF" 10000 2700)"; has "壊れていれば indeterminate" "$R" "indeterminate"
jq -cn '{scan_finished_at_epoch: 9000, supervisors: [{verdict:"healthy", recent_scans:4, recent_misses:0},{verdict:"heartbeat-not-found", recent_scans:4, recent_misses:2}]}' > "$LF"
R="$(oe_lj_vitals_freshness "$LF" 10000 2700)"; has "新しければ ok" "$R" "ok"
has "見つからない統括の数を出す" "$R" "拍動が見つからない統括 1 人"
has "半分以上見つからなかった統括の数を出す" "$R" "半分以上の回に見つからなかった統括 1 人"
R="$(oe_lj_vitals_freshness "$LF" 20000 2700)"; has "古ければ broken" "$R" "broken"

echo "=== [20] ロックを取ったあとに確かめ直す: ロックの前の確認のあとに別の job の再登録が済んでいれば、何もしない ==="
setup c20
RACE_LC="$C/race-launchctl.sh"
# 1回目の print の結果を返す前に、ほかの job の再登録を最後まで走らせる（ロックの前の確認とロックのあいだに、別の job の再登録が済んだ場合）。
cat > "$RACE_LC" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "print" ] && [ ! -e "$RACE_MARK" ]; then
  : > "$RACE_MARK"
  out="$("$FAKE_LC_REAL" "$@")"; rc=$?
  OE_LAUNCHCTL="$FAKE_LC_REAL" bash -c '. "$1/lib/lease.sh"; . "$1/lib/launchd-job.sh"; oe_lj_install' _ "$RACE_ENGINE" > "$RACE_OUT" 2>&1
  [ -z "$out" ] || printf '%s\n' "$out"
  exit "$rc"
fi
exec "$FAKE_LC_REAL" "$@"
EOF
chmod +x "$RACE_LC"
OE_LAUNCHCTL="$RACE_LC" FAKE_LC_REAL="$FAKE_LC" RACE_MARK="$C/race.mark" RACE_OUT="$C/race.out" RACE_ENGINE="$PROJECT_DIR" run_install
has "ほかの job の再登録が、ロックの前の確認のあとに置いた" "$(cat "$C/race.out")" "oe-vitals install: installed"
eqv "rc 0" "$RC" "0"
has "ロックを取ったあとに確かめ直して、何もしない" "$OUT" "oe-vitals install: unchanged — 中身が同じでロードされている（ロックを取ったあとに確かめ直した）"
eqv "bootstrap はほかの job の再登録の1回だけ" "$(grep -c '^bootstrap' "$LCLOG" | tr -d ' ')" "1"
t "ロックを持ったままにしない" /usr/bin/lockf -k -s -t 0 "$ST/install.lock" true

echo "=== [21] 見張りの記録（latest.json）が古いだけでは job を登録し直さない ==="
setup c21
run_install
eqv "初めて置く" "$RC" "0"
: > "$LCLOG"
jq -cn '{format:1, scan_started_at_epoch:1, scan_finished_at_epoch:2, from_launchd:true, open_supervisors:0, supervisors:[]}' > "$ST/latest.json"
run_install
eqv "rc 0" "$RC" "0"
has "結果は unchanged" "$OUT" "oe-vitals install: unchanged"
hasnt "bootout を呼ばない" "$(cat "$LCLOG")" "bootout"
hasnt "bootstrap を呼ばない" "$(cat "$LCLOG")" "bootstrap"

echo "=== [22] 試験の形のガード: 相対パスと symlink の OE_LAUNCHCTL（実装SO の指摘） ==="
setup c22
G="$C/g"; mkdir -p "$G/home" "$C/links"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" launchctl "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "相対パスなら止まる" "$?" "1"
has "理由は絶対パスでない" "$R" "絶対パスでない"
ln -s /bin/launchctl "$C/links/lc1"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$C/links/lc1" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "本物への symlink なら止まる" "$?" "1"
has "理由は本物の launchctl" "$R" "本物の launchctl"
ln -s lc1 "$C/links/lc2"; ln -s "$C/links/lc2" "$C/links/lc3"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$C/links/lc3" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "symlink を2段たどった先が本物でも止まる" "$?" "1"
ln -s "$FAKE_LC" "$C/links/fake"
oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$C/links/fake" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals" >/dev/null; eqv "偽物への symlink なら通る" "$?" "0"
ln -s "$C/links/loop2" "$C/links/loop1"; ln -s "$C/links/loop1" "$C/links/loop2"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$C/links/absent" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "実体の無い絶対パスなら止まる（実装SO の2回目の指摘）" "$?" "1"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$C/links/loop1" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "たどれない symlink なら止まる" "$?" "1"
# ディレクトリの symlink の後ろの `..` は、実行するときと同じく物理のパスでたどる。論理のパスでは偽物のコピーを指し、
# 物理のパスでは本物を指す形（実装SO の3回目の指摘）。
mkdir -p "$C/dd/x" "$C/dd/bin"; ln -s /usr/bin "$C/dd/x/binlnk"; cp "$FAKE_LC" "$C/dd/bin/launchctl"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$C/dd/x/binlnk/../../bin/launchctl" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "symlink の後ろの .. で本物を指せば止まる" "$?" "1"
has "理由は本物の launchctl（..）" "$R" "本物の launchctl"
# まだ無いディレクトリの後ろの `..` で HOME の外を指す置き場は、ガードを通さない（Copilot の指摘）。
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$FAKE_LC" "$G/home/Library/LaunchAgents" "$G/home/missing/../../outside/state/oe-vitals")"; eqv "無いディレクトリの後ろの .. で外を指す置き場なら止まる" "$?" "1"
has "理由は HOME の下に無い（..）" "$R" "HOME の下に無い"
OUT="$( HOME="$FH" OE_EVENT_DIR="$FH/missing/../../outside/state" OE_LEASE_DIR="$C/lease" \
        FAKE_LAUNCHCTL_LOG="$LCLOG" FAKE_LAUNCHCTL_STATE="$C/lc" \
        bash -c '. "$1/lib/launchd-job.sh"; oe_lj_install || exit $?' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
eqv "job の再登録は rc 3（..）" "$RC" "3"
t "HOME の外に置き場を作らない" [ ! -e "$C/outside" ]
eqv "launchctl を呼んでいない（..）" "$(cat "$LCLOG")" ""
# job の再登録から呼んでも止まる。相対パスは偽物を指すので、ガードが壊れていても本物には届かない。
OUT="$( cd "$PROJECT_DIR/tests/fixtures" && HOME="$FH" OE_EVENT_DIR="$FH/.claude/state" OE_LAUNCHCTL=./fake-launchctl.sh \
        FAKE_LAUNCHCTL_LOG="$LCLOG" FAKE_LAUNCHCTL_STATE="$C/lc" \
        bash -c '. "$1/lib/launchd-job.sh"; oe_lj_install' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
eqv "job の再登録は rc 3" "$RC" "3"
has "結果は refused" "$OUT" "oe-vitals install: refused"
eqv "launchctl を呼んでいない" "$(cat "$LCLOG")" ""
# job の再登録の本体も、自分の環境でガードを通し直す。相対パスは偽物を指すので、ガードが無くても本物には届かない。
# shellcheck disable=SC2016  # 子の bash が展開する
OUT="$( cd "$PROJECT_DIR/tests/fixtures" && HOME="$FH" OE_EVENT_DIR="$FH/.claude/state" OE_LAUNCHCTL=./fake-launchctl.sh \
        FAKE_LAUNCHCTL_LOG="$LCLOG" FAKE_LAUNCHCTL_STATE="$C/lc" \
        bash -c '. "$1/lib/launchd-job.sh"; _oe_lj_install_locked "$2/r.plist" "$2/p.plist" "$2/p.bak" "$2/sha" "$2/st" "$2/st/install.lock"' _ "$PROJECT_DIR" "$C" 2>&1 )"; RC=$?
eqv "本体もガードに当たれば rc 3" "$RC" "3"
has "本体の環境で確かめたと出す" "$OUT" "job の再登録の本体の環境で確かめた"
eqv "本体も launchctl を呼んでいない" "$(cat "$LCLOG")" ""
# 呼んだ側が OE_LAUNCHCTL を export していなくても、本体はガードが見た偽物を使う（実装SO の3回目の Claude のレーンの指摘）。
# 渡し方が壊れていれば、本体のガード（本物の形・HOME が一時ディレクトリ）で止まるので、本物には届かない。
setup c22b
seed_old_job
# shellcheck disable=SC2016  # 子の bash が展開する
OUT="$( HOME="$FH" OE_EVENT_DIR="$FH/.claude/state" OE_LEASE_DIR="$C/lease" \
        FAKE_LAUNCHCTL_LOG="$LCLOG" FAKE_LAUNCHCTL_STATE="$C/lc" FAKE_LAUNCHCTL_SCRIPT="$SCRIPT" \
        bash -c 'lc="$OE_LAUNCHCTL"; unset OE_LAUNCHCTL; OE_LAUNCHCTL="$lc"; . "$1/lib/lease.sh"; . "$1/lib/launchd-job.sh"; oe_lj_install || exit $?' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
eqv "export していない OE_LAUNCHCTL でも rc 0" "$RC" "0"
has "結果は installed（export なし）" "$OUT" "oe-vitals install: installed"
has "偽物の launchctl が bootstrap を受けた" "$(cat "$LCLOG")" "bootstrap"

echo "=== [23] 前の job を外したあとに launchctl print を読めなければ、手元の plist を前に戻してロードし直す（実装SO の指摘） ==="
setup c23
seed_old_job
OLD_CONTENT="$(cat "$PLIST")"
echo "print_after_bootout_rc=5" > "$SCRIPT"
run_install
eqv "rc 1" "$RC" "1"
has "外したかを確かめられないと出す" "$OUT" "外したかを launchctl print で確かめられない"
eqv "手元の plist は前のもの" "$(cat "$PLIST")" "$OLD_CONTENT"
eqv "ロードされているのは前の job" "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$(loaded_file)")" "/old/engine/bin/oe-vitals"
eqv "bootstrap は戻す1回だけ" "$(grep -c '^bootstrap' "$LCLOG")" "1"
t "reinstall-pending.json を書かない" [ ! -e "$ST/reinstall-pending.json" ]
# 戻す plist（.bak）が無ければ、新しい job をロードして見張りを続ける。前の job が外れていれば読み込める（実装SO の3回目の指摘）。
# 前の job が動いているかもしれないので、reinstall-pending.json は書かない（前の job の走査が処理しない・実装SO の4回目の指摘）。
setup c23b
seed_old_job
render_for "$FH" > "$PLIST"
echo "print_after_bootout_rc=5" > "$SCRIPT"
run_install
eqv ".bak が無ければ新しい job をロードして rc 0" "$RC" "0"
has "確かめられないまま新しい job の方へ進んだと出す" "$OUT" "新しい job をロードする方へ進んだ"
has "知らせは出ないと出す（.bak なし）" "$OUT" "reinstall-pending.json は書かず"
eqv "ロードされているのは新しい job（.bak なし）" "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$(loaded_file)")" "$FH/bin/oe"
t "外せたか分からなければ reinstall-pending.json を書かない" [ ! -e "$ST/reinstall-pending.json" ]
has "bootstrap のとき reinstall-pending.json は無い" "$(cat "$LCLOG")" "watch bootstrap absent"
hasnt "bootstrap のとき reinstall-pending.json があったことはない" "$(cat "$LCLOG")" "watch bootstrap exists"
# 前の job が外れていなければ、新しい job は読み込めず、手元の plist を消さずに止まる。
setup c23c
seed_old_job
render_for "$FH" > "$PLIST"
printf 'bootout_rc=5\nprint_after_bootout_rc=5\n' > "$SCRIPT"
run_install
eqv "前の job が残っていれば rc 1" "$RC" "1"
has "確かめられないまま plist を残したと出す" "$OUT" "手元の plist は新しいもののまま残した"
t "手元の plist は残る" [ -f "$PLIST" ]
eqv "ロードされているのは前の job（.bak なし）" "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$(loaded_file)")" "/old/engine/bin/oe-vitals"
t "reinstall-pending.json を残さない（.bak なし）" [ ! -e "$ST/reinstall-pending.json" ]

echo "=== [24] reinstall-pending.json を書けなくてもロードし、前回の分を残さない（実装SO の指摘・設計SO で確かめていない点） ==="
setup c24
mkdir -p "$ST" "$C/jqwrap"
echo '{"id":"20261201T000000-0001","written_at_epoch":1,"backlog":[]}' > "$ST/reinstall-pending.json"
REAL_JQ="$(command -v jq)"
cat > "$C/jqwrap/jq" <<'EOF'
#!/bin/sh
case "$*" in *'written_at_epoch:$at'*) exit 1 ;; esac
exec __REAL_JQ__ "$@"
EOF
sed -i '' "s|__REAL_JQ__|$REAL_JQ|" "$C/jqwrap/jq"; chmod +x "$C/jqwrap/jq"
SAVE_PATH="$PATH"; PATH="$C/jqwrap:$PATH"
run_install
PATH="$SAVE_PATH"
eqv "rc 0" "$RC" "0"
has "結果は installed" "$OUT" "oe-vitals install: installed"
has "知らせが出ず、落ちている統括は個別に知らせると出す" "$OUT" "個別の death として知らせる"
t "前回の reinstall-pending.json を残さない" [ ! -e "$ST/reinstall-pending.json" ]
# 前回の reinstall-pending.json を消せなければ（ここではディレクトリがある）、いまの job に触れずに止まる。
setup c24b
seed_old_job
OLD_CONTENT="$(cat "$PLIST")"
mkdir -p "$ST/reinstall-pending.json"
run_install
eqv "前回の分を消せなければ rc 1" "$RC" "1"
has "消せないと出す" "$OUT" "前回の reinstall-pending.json"
has "いまの job に触れていないと出す" "$OUT" "いまの job に触れていない"
hasnt "bootout も bootstrap も呼ばない" "$(grep -v '^print\|^watch' "$LCLOG")" "boot"
eqv "手元の plist は前のもの" "$(cat "$PLIST")" "$OLD_CONTENT"

echo "=== [25] 戻すときに .bak を plist に戻せなければ、ロードせずに失敗と出す（実装SO の指摘） ==="
setup c25
seed_old_job
mkdir -p "$ST"
echo "OLDEST" > "${PLIST}.bak"; chmod 000 "${PLIST}.bak"
render_for "$FH" > "$PLIST"
echo "bootstrap_fail=2" > "$SCRIPT"
run_install
chmod 644 "${PLIST}.bak"
eqv "rc 1" "$RC" "1"
has ".bak を戻せなかったと出す" "$OUT" "plist に戻せなかった"
hasnt "前に戻したとは出さない" "$OUT" "rolled-back"
eqv "bootstrap は2回だけ（戻す bootstrap を呼ばない）" "$(grep -c '^bootstrap' "$LCLOG")" "2"
# .bak を写している途中で失敗しても（部分的に写って cp が失敗する・cp が成功を返すが中身が違う）、plist を壊さない（実装SO の4回目の指摘）。
for cprc in 1 0; do
  setup "c25cp${cprc}"
  seed_old_job
  mkdir -p "$C/cpwrap"
  # shellcheck disable=SC2016  # 包む cp が展開する
  printf '#!/bin/sh\nsrc=""; dst=""\nfor a in "$@"; do src="$dst"; dst="$a"; done\ncase "$src" in *.bak) printf PARTIAL > "$dst"; exit %s ;; esac\nexec /bin/cp "$@"\n' "$cprc" > "$C/cpwrap/cp"
  chmod +x "$C/cpwrap/cp"
  echo "bootstrap_fail=2" > "$SCRIPT"
  SAVE_PATH="$PATH"; PATH="$C/cpwrap:$PATH"
  run_install
  PATH="$SAVE_PATH"
  eqv "写す途中で失敗すれば rc 1（cp rc=${cprc}）" "$RC" "1"
  has "plist に戻せなかったと出す（cp rc=${cprc}）" "$OUT" "plist に戻せなかった"
  eqv "plist は新しいもののまま（cp rc=${cprc}）" "$(cat "$PLIST")" "$(render_for "$FH")"
  eqv "bootstrap は2回だけ（cp rc=${cprc}）" "$(grep -c '^bootstrap' "$LCLOG")" "2"
done

echo "=== [26] ロックのファイルの場所にファイルでないもの（前の形の install.lock/ など）があれば、いまの job に触れずに止まる ==="
setup c26
mkdir -p "$ST/install.lock"
run_install
eqv "rc 1" "$RC" "1"
has "ファイルでないものがあると出す" "$OUT" "ファイルでないものがある"
hasnt "bootstrap を呼ばない" "$(cat "$LCLOG")" "bootstrap"
t "plist を置かない" [ ! -e "$PLIST" ]

echo "=== [27] job の再登録が書いた未通知の分を、最初の走査がそのまま処理する（書く側と読む側を通す・実装SO の指摘） ==="
setup c27
( : ) & DEADPID=$!; wait "$DEADPID" 2>/dev/null
( : ) & DEADPID2=$!; wait "$DEADPID2" 2>/dev/null
ALIVE_ST="$(LC_ALL=C ps -o lstart= -p $$ | tr -s ' ' | sed -e 's/^ //' -e 's/ $//')"
mklease 01AAAAAAAAAAAAAAAAAAAAAAAA "$C/ws1" "" 3 "$DEADPID" "Mon Dec  1 00:00:00 2026"
mklease 01BBBBBBBBBBBBBBBBBBBBBBBB "$C/ws1" "pages" 1 "$$" "$ALIVE_ST"
WEZLOG="$C/wez.log"; : > "$WEZLOG"
# shellcheck disable=SC2016
printf '#!/bin/sh\n[ "$1" = notify ] && printf "%%s\\n" "$*" >> "%s"\nexit 0\n' "$WEZLOG" > "$FH/bin/wez"; chmod +x "$FH/bin/wez"
run_install
eqv "job の再登録は rc 0" "$RC" "0"
# env で渡す（この試験を回す端末では、前に置いた代入の XPC_SERVICE_NAME が子の bash に届かないことがあった。test_oe_vitals.sh の runall と同じ形）。
scan() {
  env HOME="$FH" PATH="$FH/bin:$PATH" OE_EVENT_DIR="$FH/.claude/state" OE_LEASE_DIR="$C/lease" OE_HEARTBEAT_DIR="$C/hb" \
    OE_VITALS_NOW_EPOCH="$(( $(date +%s) + 5 ))" XPC_SERVICE_NAME=com.stlwolf.oe-vitals \
    FAKE_LAUNCHCTL_LOG="$LCLOG" FAKE_LAUNCHCTL_STATE="$C/lc" bash "$PROJECT_DIR/bin/oe-vitals" --all --write-latest 2>&1
}
mkdir -p "$C/hb"
SOUT="$(scan)"
has "最初の走査は launchd から動いた走査として回る" "$SOUT" "launchd から"
has "最初の走査が「job を登録し直した」を知らせる" "$(cat "$WEZLOG")" "見張りの job を登録し直した"
has "落ちている統括は1人" "$(cat "$WEZLOG")" "開いたまま落ちている統括 1 人"
hasnt "未通知の分を個別の death として知らせない" "$(cat "$WEZLOG")" "process death"
t "seen に未通知の分の完全なキー（開始時刻の空白を詰めたもの）を書く" grep -qxF "death|01AAAAAAAAAAAAAAAAAAAAAAAA|3|${DEADPID}|Mon Dec 1 00:00:00 2026" "$ST/seen"
t "reinstall-pending.json を消した" [ ! -e "$ST/reinstall-pending.json" ]
# 同じ lease を後継が引き継ぎ（generation 4）、後継も落ちたら、個別に知らせる。
mklease 01AAAAAAAAAAAAAAAAAAAAAAAA "$C/ws1" "" 4 "$DEADPID2" "Tue Dec  2 00:00:00 2026"
: > "$WEZLOG"
SOUT="$(scan)"
hasnt "後継の回は「job を登録し直した」を知らせない" "$SOUT" "job の再登録の知らせ"
has "後継の death は個別に知らせる" "$(cat "$WEZLOG")" "process death"
t "後継の death のキーを seen に書く" grep -qxF "death|01AAAAAAAAAAAAAAAAAAAAAAAA|4|${DEADPID2}|Tue Dec 2 00:00:00 2026" "$ST/seen"

echo "=== [27b] 呼んだ側が errexit を export していても、job の再登録の本体は結果の行を出して終わる（実装SO の3回目の指摘） ==="
# 呼ぶ側は bin/oe-vitals と同じく `oe_lj_install || ...` で呼ぶ（その形なら呼んだ側の関数の中では errexit が効かない）。
# 子の bash は、export された SHELLOPTS から errexit を受け取って始まる。
setup c27b
seed_old_job
# shellcheck disable=SC2016  # 子の bash が展開する
OUT="$( env SHELLOPTS=braceexpand:errexit:hashall:interactive-comments HOME="$FH" OE_EVENT_DIR="$FH/.claude/state" OE_LEASE_DIR="$C/lease" \
        FAKE_LAUNCHCTL_LOG="$LCLOG" FAKE_LAUNCHCTL_STATE="$C/lc" FAKE_LAUNCHCTL_SCRIPT="$SCRIPT" \
        bash -c '. "$1/lib/lease.sh"; . "$1/lib/launchd-job.sh"; oe_lj_install || exit $?' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
eqv "errexit を export していても rc 0" "$RC" "0"
has "結果は installed（errexit）" "$OUT" "oe-vitals install: installed"

echo "=== [28] 本物の plist は試験の前後で変わらない ==="
eqv "本物の plist の要約値" "$(real_sum)" "$REAL_SUM_BEFORE"

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
