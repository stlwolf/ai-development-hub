#!/usr/bin/env bash
# 試験の名前に ~/bin/oe の書き方をそのまま使う（展開しない）ので SC2088 を外す。
# shellcheck disable=SC2088
set -uo pipefail

# test_launchd_job.sh — lib/launchd-job.sh（#726・見張りの job をひな形から置き直す）の検証。
#
# 本物の launchd と ~/Library/LaunchAgents に届かない形で回す（knowledge item 01KZKBS28N0D8JF7DKYF9MW56C）:
#   - launchctl は偽物（tests/fixtures/fake-launchctl.sh）を OE_LAUNCHCTL で渡す。偽物は読み込まれた job を一時ディレクトリに持つ。
#   - 置き直しを呼ぶ場合は、HOME を一時ディレクトリにしたサブシェルの中で呼ぶ。
#   - 本物の形の守りは、判定の関数（oe_lj_guard_real）に値を渡して試す。偽物を渡さずに置き直しを呼ぶ試験は書かない
#     （本体のチェックアウトで試験を回すと、engine の場所の守りが通ってしまうため・plan の DJ-3）。
#   - 偽物を渡して HOME が本当の家のままの場合だけ、置き直しを呼んで止まることを確かめる。その前後で本物の plist の
#     要約値が変わらないことも見る。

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
trap 'rm -rf "$_TMP"' EXIT
REAL_UID="$(id -u)"
REAL_PLIST="$HOME/Library/LaunchAgents/com.stlwolf.oe-vitals.plist"
real_sum() { if [ -f "$REAL_PLIST" ]; then shasum -a 256 "$REAL_PLIST" | awk '{print $1}'; else echo none; fi; }
REAL_SUM_BEFORE="$(real_sum)"

export OE_LAUNCHCTL="$FAKE_LC"
export OE_LJ_RETRY_SLEEP=0
unset OE_VITALS_PLIST_TEMPLATE 2>/dev/null || true

# 1つの場合の足場: 一時ディレクトリの家・偽物の launchctl の状態・入口 ~/bin/oe・wez の stub。
setup() { # setup <name>
  C="$_TMP/$1"; FH="$C/home"; mkdir -p "$FH/bin" "$C/lc" "$C/lease"
  ln -s "$PROJECT_DIR/bin/oe" "$FH/bin/oe"
  printf '#!/bin/sh\nexit 0\n' > "$FH/bin/wez"; chmod +x "$FH/bin/wez"
  LCLOG="$C/lc.log"; : > "$LCLOG"
  PLIST="$FH/Library/LaunchAgents/com.stlwolf.oe-vitals.plist"
  ST="$FH/.claude/state/oe-vitals"
  SCRIPT="$C/script"; : > "$SCRIPT"
}
# 置き直しを、HOME を一時ディレクトリにしたサブシェルで呼ぶ。OUT と RC に結果を残す。
run_install() {
  OUT="$( HOME="$FH" OE_EVENT_DIR="$FH/.claude/state" OE_LEASE_DIR="$C/lease" \
          FAKE_LAUNCHCTL_LOG="$LCLOG" FAKE_LAUNCHCTL_STATE="$C/lc" FAKE_LAUNCHCTL_SCRIPT="$SCRIPT" \
          FAKE_LAUNCHCTL_WATCH="$FH/.claude/state/oe-vitals/reinstall-pending.json" \
          bash -c '. "$1/lib/lease.sh"; . "$1/lib/launchd-job.sh"; oe_lj_install' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
}
render_for() { sed "s|__HOME__|$1|g" "${2:-$TEMPLATE}"; }
loaded_file() { printf '%s' "$C/lc/loaded.com.stlwolf.oe-vitals.plist"; }
# 前の job（#726 の前の形）を読み込まれている状態と手元の plist に置く。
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

echo "=== [1] 初めて置く: plist を置き、読み込ませ、reinstall-pending.json と要約値の記録を書く ==="
setup c1
run_install
eqv "rc 0" "$RC" "0"
has "結果は installed" "$OUT" "oe-vitals install: installed"
t "plist を置いた" [ -f "$PLIST" ]
eqv "plist はひな形から作ったもの" "$(cat "$PLIST")" "$(render_for "$FH")"
t "偽物の launchd に読み込まれた" [ -f "$(loaded_file)" ]
hasnt "読み込まれていない job は外さない" "$(cat "$LCLOG")" "bootout"
has "bootstrap を gui/<uid> と plist で呼ぶ" "$(cat "$LCLOG")" "bootstrap gui/${REAL_UID} ${PLIST}"
t "reinstall-pending.json を書いた" [ -f "$ST/reinstall-pending.json" ]
has "識別子が結果に出る" "$OUT" "識別子 $(jq -r .id "$ST/reinstall-pending.json" 2>/dev/null)"
eqv "積み残しは無い" "$(jq -c .backlog "$ST/reinstall-pending.json" 2>/dev/null)" "[]"
eqv "要約値の記録は置いた plist の sha256" "$(cat "$ST/installed-plist.sha256" 2>/dev/null)" "$(shasum -a 256 "$PLIST" | awk '{print $1}')"
t "初めて置くときは .bak が無い" [ ! -e "${PLIST}.bak" ]
t "ロックを外した" [ ! -e "$ST/install.lock" ]
t "ログの置き場を作った" [ -d "$FH/.claude/state/oe-vitals" ]

echo "=== [2] 2回目は何もしない（冪等） ==="
: > "$LCLOG"
run_install
eqv "rc 0" "$RC" "0"
has "結果は unchanged" "$OUT" "oe-vitals install: unchanged"
hasnt "bootout を呼ばない" "$(cat "$LCLOG")" "bootout"
hasnt "bootstrap を呼ばない" "$(cat "$LCLOG")" "bootstrap"

echo "=== [3] ひな形が変われば置き直す: 前の plist を .bak に写し、外したあと・読み込ませる前に reinstall-pending.json を書く ==="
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
has "読み込ませる時点では reinstall-pending.json がある" "$(cat "$LCLOG")" "watch bootstrap exists"

echo "=== [4] 手元の plist と要約値の記録が同じでも、読み込まれている中身が違えば置き直す ==="
setup c4
run_install >/dev/null
# 読み込まれている中身だけを前の形に差し替える（mv のあと bootout の前に止まった場合など）。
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
has "読み込まれた中身が新しい形になった" "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$(loaded_file)")" "vitals"

echo "=== [5] 先の確かめ: ~/bin/oe vitals --probe が通らない（古い作り）なら、いまの job に触れない ==="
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

echo "=== [6] 先の確かめ: job の PATH で wez が見つからなければ止まる ==="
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

echo "=== [7] bootstrap が2回とも失敗したら、reinstall-pending.json を消して前の plist に戻して読み込ませる ==="
setup c7
seed_old_job
OLD_CONTENT="$(cat "$PLIST")"
echo "bootstrap_fail=2" > "$SCRIPT"
run_install
eqv "rc 1" "$RC" "1"
has "結果は rolled-back" "$OUT" "oe-vitals install: rolled-back"
eqv "手元の plist は前のもの" "$(cat "$PLIST")" "$OLD_CONTENT"
eqv "読み込まれているのは前の job" "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$(loaded_file)")" "/old/engine/bin/oe-vitals"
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

echo "=== [9] 戻す bootstrap も失敗したら、見張りの job が読み込まれていないと出し、.bak を残す ==="
setup c9
seed_old_job
echo "bootstrap_fail=9" > "$SCRIPT"
run_install
eqv "rc 1" "$RC" "1"
has "読み込まれていないと出す" "$OUT" "見張りの job が読み込まれていない"
t ".bak を残した" [ -f "${PLIST}.bak" ]

echo "=== [10] launchctl print が 113 でも 0 でもない・読めない出力なら置き直さない ==="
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
has "読み込まれているのは新しい job" "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$(loaded_file)")" "vitals"
t "reinstall-pending.json は残す（RunAtLoad の走査が受け持つ）" [ -f "$ST/reinstall-pending.json" ]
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
has "読み込まれた中身が新しい形になった" "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$(loaded_file)")" "vitals"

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

echo "=== [14] ロック: 持ち主が生きていれば待たずに飛ばし、死んでいれば取り直す ==="
setup c14
mkdir -p "$ST/install.lock"; printf '%s' "$$" > "$ST/install.lock/pid"; echo "$(( $(date +%s) - 300 ))" > "$ST/install.lock/acquired_at"
run_install
eqv "生きている持ち主なら rc 6" "$RC" "6"
has "結果は busy" "$OUT" "oe-vitals install: busy"
has "120 秒を過ぎていればそのことを出す" "$OUT" "秒が過ぎている"
hasnt "bootstrap を呼ばない" "$(cat "$LCLOG")" "bootstrap"
( : ) & DEADPID=$!; wait "$DEADPID" 2>/dev/null
printf '%s' "$DEADPID" > "$ST/install.lock/pid"
run_install
eqv "死んだ持ち主なら取り直して rc 0" "$RC" "0"
has "結果は installed" "$OUT" "oe-vitals install: installed"
t "取り直したロックを外した" [ ! -e "$ST/install.lock" ]

echo "=== [15] 積み残し: reinstall-pending.json を書いた時点で binding のプロセスが無い統括の lease を、lease_id・generation・binding の組で記録する ==="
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
eqv "積み残しは死んだ binding の1件" "$(jq -r '.backlog | length' "$ST/reinstall-pending.json")" "1"
eqv "組は lease_id・generation・pid・開始時刻" "$(jq -r '.backlog[0] | "\(.lease_id) \(.generation) \(.pid)"' "$ST/reinstall-pending.json")" "01AAAAAAAAAAAAAAAAAAAAAAAA 3 ${DEADPID}"

echo "=== [16] 試験の形の守り: 偽物を渡しても HOME が本当の家なら、plist も書かず launchctl も呼ばない ==="
setup c16
REALHOME_LOG="$C/real.log"; : > "$REALHOME_LOG"
OUT="$( FAKE_LAUNCHCTL_LOG="$REALHOME_LOG" FAKE_LAUNCHCTL_STATE="$C/lc" \
        bash -c '. "$1/lib/launchd-job.sh"; oe_lj_install' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
eqv "rc 3" "$RC" "3"
has "結果は refused" "$OUT" "oe-vitals install: refused"
has "理由は HOME が本当の家" "$OUT" "HOME が本当の家のディレクトリなので"
eqv "launchctl を呼んでいない" "$(cat "$REALHOME_LOG")" ""
eqv "本物の plist は変わらない" "$(real_sum)" "$REAL_SUM_BEFORE"
OUT="$( unset HOME; FAKE_LAUNCHCTL_LOG="$REALHOME_LOG" FAKE_LAUNCHCTL_STATE="$C/lc" \
        bash -c '. "$1/lib/launchd-job.sh"; oe_lj_install' _ "$PROJECT_DIR" 2>&1 )"; RC=$?
eqv "HOME が無ければ rc 3" "$RC" "3"
eqv "HOME が無くても launchctl を呼ばない" "$(cat "$REALHOME_LOG")" ""
t "/Library の下へ書かない" [ ! -e /Library/LaunchAgents/com.stlwolf.oe-vitals.plist.bak ]

echo "=== [17] 試験の形の守り（判定の関数） ==="
# shellcheck source=../lib/launchd-job.sh
. "$LIB"
RH="$(_oe_lj_real_home)"
G="$C/g"; mkdir -p "$G/home"
oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$FAKE_LC" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals" >/dev/null; eqv "一時ディレクトリの家と偽物なら通る" "$?" "0"
R="$(oe_lj_guard_test 0 "$G/home" "$RH" "$FAKE_LC" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "uid 0 なら止まる" "$?" "1"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" /bin/launchctl "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "本物の launchctl を渡したら止まる" "$?" "1"
has "理由は本物の launchctl" "$R" "本物の launchctl"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$FAKE_LC" "$C/elsewhere/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "plist の置き場が HOME の外なら止まる" "$?" "1"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$FAKE_LC" "$G/home/Library/LaunchAgents" "$C/elsewhere/oe-vitals")"; eqv "記録の置き場が HOME の外なら止まる" "$?" "1"
mkdir -p "$C/elsewhere"; ln -s "$C/elsewhere" "$G/home/Library"
R="$(oe_lj_guard_test "$REAL_UID" "$G/home" "$RH" "$FAKE_LC" "$G/home/Library/LaunchAgents" "$G/home/.claude/state/oe-vitals")"; eqv "Library が HOME の外への symlink なら止まる" "$?" "1"
R="$(oe_lj_guard_test "$REAL_UID" "$RH" "$RH" "$FAKE_LC" "$RH/Library/LaunchAgents" "$RH/.claude/state/oe-vitals")"; eqv "HOME が本当の家なら止まる" "$?" "1"

echo "=== [18] 本物の形の守り（判定の関数・偽物を渡さずに置き直しを呼ぶ試験は書かない） ==="
E1="$C/engine1"; E2="$C/engine2"; mkdir -p "$E1" "$E2"
oe_lj_guard_real "$REAL_UID" "$RH" "$RH" "$E1" "$E1" "" "" >/dev/null; eqv "本当の家・同じ engine・置き場の上書きなしなら通る" "$?" "0"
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
eqv "~/bin/oe の指す engine の根を引く" "$(_oe_lj_entry_engine "$C/eh")" "$(cd "$C/eng" && pwd -P)"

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

echo "=== [20] ロックを取ったあとに確かめ直す: ロックの前の確かめのあとに別の置き直しが済んでいれば、何もしない ==="
setup c20
RACE_LC="$C/race-launchctl.sh"
# 1回目の print の結果を返す前に、ほかの置き直しを最後まで走らせる（ロックの前の確かめとロックのあいだに、別の置き直しが済んだ場合）。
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
has "ほかの置き直しが、ロックの前の確かめのあとに置いた" "$(cat "$C/race.out")" "oe-vitals install: installed"
eqv "rc 0" "$RC" "0"
has "ロックを取ったあとに確かめ直して、何もしない" "$OUT" "oe-vitals install: unchanged — 中身が同じで読み込まれている（ロックを取ったあとに確かめ直した）"
eqv "bootstrap はほかの置き直しの1回だけ" "$(grep -c '^bootstrap' "$LCLOG" | tr -d ' ')" "1"
t "ロックを外した" [ ! -e "$ST/install.lock" ]

echo "=== [21] 見張りの記録（latest.json）が古いだけでは置き直さない ==="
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

echo "=== [22] 本物の plist は試験の前後で変わらない ==="
eqv "本物の plist の要約値" "$(real_sum)" "$REAL_SUM_BEFORE"

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ] || exit 1
