#!/usr/bin/env bash
set -euo pipefail

# test_lease.sh — lib/tmux-pane-identity.sh・lib/heartbeat-resolve.sh・lib/lease.sh・bin/oe-lease・
#                 scripts/validate-lease.sh の検証（#577 PR-1）
#
# 見るもの:
#   (1) プロセスの生死を、ある・無い・分からないの3つで返す（ps の失敗を「無い」として扱わない・DJ-9）
#   (2) ペインのフォアグラウンドのプロセスの発見と、binding との照合を分けて返す（DJ-19）
#   (3) heartbeat の候補の選び方（server の一致・鮮度の窓・lease と generation か session_id・同率は分かれた）
#   (4) binding の更新の決まり（前が無い・本人・前が死んでいるときだけ。生きている・分からないは断る・epoch）
#   (5) session_id の登録は本人だけで、開いた lease のあいだで重ならない（DJ-18・DJ-5）
#   (6) generation を進める（planned・recover）・親の書き換えで epoch が増える・閉じる
#   (7) whoami（環境変数・session_id・退任）と resolve（送る前の確認）
#   (8) gc は閉じた古い lease と古い sidecar だけを消し、.hb.* と参照されている sidecar を残す
#   (9) 検査のスクリプトが正しい記録を通し、壊れた記録を落とす
#   (9d) #727: 統括の名前の書き換え（境で確かめること・落ちた書き手の一時ファイル）・付け替えが走っているあいだの lease の書き込み・
#        名前が要るかの判定・名前を確かめたときの文・退任の申告の引き継ぎ文書の置き場
#   (9e) #727: 名前が要るワークスペースでは、名前の無い統括の lease を作らない（lib と oe-lease create）・作成のロック
#   (10) 本物の ~/.claude/state/ と本物の tmux・ps に届く経路が無い
#
# ps と tmux は偽物に差し替える（OE_TPI_PS・OE_TPI_TMUX と PATH の先頭の両方）。HOME も一時ディレクトリにする。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OE_LEASE_BIN="$PROJECT_DIR/bin/oe-lease"
VALIDATE="$PROJECT_DIR/scripts/validate-lease.sh"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq required"; exit 0; }

_TMP_DIR="$(mktemp -d)"
# shellcheck source=lib/exit-guard.sh
source "$SCRIPT_DIR/lib/exit-guard.sh"
trap 'oe_test_save_rc "$?"; rm -rf "$_TMP_DIR"; oe_test_exit' EXIT
# 本物の置き場を書き換えていないかを比べる印。テストの開始時に作り、以後は触らない（偽のツールの呼び出しの記録は
# 呼ぶたびに更新されるので、比べる相手にすると途中で書いたものを見逃す・Copilot の指摘・PR #581）。
START_MARK="$_TMP_DIR/.start-mark"; : > "$START_MARK"

REAL_HOME="${HOME:-}"
export HOME="$_TMP_DIR/home"; mkdir -p "$HOME"
unset TMUX TMUX_PANE PARENT_TMUX_PANE CLAUDE_PID CLAUDE_CODE_SESSION_ID OE_LEASE_ID OE_GENERATION 2>/dev/null || true

# --- 偽の ps と tmux（呼ばれたら自分のパスを記録する） ---
FAKE="$_TMP_DIR/bin"; mkdir -p "$FAKE"
PS_TABLE="$_TMP_DIR/ps.table"   # pid|lstart|comm|tty|tpgid
PANES="$_TMP_DIR/panes"         # "%N /dev/ttysNNN"
CALLS="$_TMP_DIR/calls"; : > "$CALLS"
export PS_TABLE PANES CALLS
cat > "$FAKE/ps" <<'EOF'
#!/usr/bin/env bash
echo "fake-ps $*" >> "$CALLS"
[ -z "${FAKE_PS_FAIL:-}" ] || exit 2
if [ -n "${FAKE_PS_RC1:-}" ]; then echo "ps: cannot allocate memory" >&2; exit 1; fi
mode=""; pid=""; tty=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) mode="$2"; shift 2 ;;
    -p) pid="$2"; shift 2 ;;
    -t) tty="$2"; shift 2 ;;
    *) shift ;;
  esac
done
if [ -n "$tty" ]; then
  awk -F '|' -v t="$tty" '$4==t {print $1" "$5}' "$PS_TABLE"; exit 0
fi
row="$(awk -F '|' -v p="$pid" '$1==p' "$PS_TABLE")"
[ -n "$row" ] || exit 1
case "$mode" in
  lstart=) printf '%s\n' "$(printf '%s' "$row" | cut -d'|' -f2)" ;;
  comm=)   printf '%s\n' "$(printf '%s' "$row" | cut -d'|' -f3)" ;;
  pid=)    printf '%s\n' "$pid" ;;
esac
EOF
cat > "$FAKE/tmux" <<'EOF'
#!/usr/bin/env bash
echo "fake-tmux $*" >> "$CALLS"
[ -z "${FAKE_TMUX_FAIL:-}" ] || exit 1
if [ "${1:-}" = "list-panes" ]; then cat "$PANES"; exit 0; fi
exit 0
EOF
cat > "$FAKE/kill" <<'EOF'
#!/usr/bin/env bash
# 偽の kill -0: ps の表に pid があれば生きている。FAKE_KILL_EXISTS=1 なら表に無くても生きている（ps だけが失敗した場面）。
echo "fake-kill $*" >> "$CALLS"
pid="${2:-}"
if [ -n "${FAKE_KILL_EXISTS:-}" ] || awk -F '|' -v p="$pid" '$1==p {f=1} END {exit f?0:1}' "$PS_TABLE"; then exit 0; fi
echo "kill: ($pid) - No such process" >&2; exit 1
EOF
chmod +x "$FAKE/ps" "$FAKE/tmux" "$FAKE/kill"
export PATH="$FAKE:$PATH"
export OE_TPI_PS="$FAKE/ps" OE_TPI_TMUX="$FAKE/tmux" OE_TPI_KILL="$FAKE/kill"

export OE_LEASE_DIR="$_TMP_DIR/lease"
export OE_HEARTBEAT_DIR="$_TMP_DIR/heartbeat"; mkdir -p "$OE_HEARTBEAT_DIR"
export OE_LEASE_LOCK_RETRY=3
NOW="$(date +%s)"
export OE_HB_NOW_EPOCH="$NOW" OE_LEASE_NOW_EPOCH="$NOW"

# 開始時刻は実物の ps と同じく、日付の1桁の前に空白が2つ入る形にする（詰めて比べることを確かめる）。
S1='Fri Nov  6 02:44:37 2026'; S2='Fri Nov  6 03:00:00 2026'; S3='Fri Nov  6 04:00:00 2026'
printf '%s\n' "101|$S1|claude|ttys001|101" "102|$S1|node|ttys001|101" "201|$S2|claude|ttys002|201" \
  "301|$S3|-bash|ttys003|302" "302|$S3|claude|ttys003|302" "401|$S3|bash|ttys004|401" > "$PS_TABLE"
printf '%s\n' "%1 /dev/ttys001" "%2 /dev/ttys002" "%3 /dev/ttys003" "%4 /dev/ttys004" > "$PANES"

# shellcheck source=../lib/lease.sh
. "$PROJECT_DIR/lib/lease.sh"

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
rc_of() { local r=0; "$@" >/dev/null 2>&1 || r=$?; printf '%s' "$r"; }
ckc() { if grep -qF -- "$3" <<< "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (missing [$3])"; FAIL=$((FAIL+1)); fi; }
TAB="$(printf '\t')"

echo "=== (1) プロセスの生死は3つの値 ==="
ck "生きている" "alive" "$(oe_tpi_proc_state 101 "$S1")"
ck "空白の数が違っても同じ開始時刻なら生きている" "alive" "$(oe_tpi_proc_state 101 'Fri Nov 6 02:44:37 2026')"
ck "pid が無ければ死んでいる" "dead" "$(oe_tpi_proc_state 999 "$S1")"
ck "同じ pid で開始時刻が違えば別のプロセス（死んでいる）" "dead" "$(oe_tpi_proc_state 101 "$S2")"
ck "ps が失敗したら分からない" "unknown" "$(FAKE_PS_FAIL=1 oe_tpi_proc_state 101 "$S1")"
ck "ps が rc 1 とエラーを返しても、プロセスがあれば分からない（無いとして扱わない）" "unknown" "$(FAKE_PS_RC1=1 FAKE_KILL_EXISTS=1 oe_tpi_proc_state 999 "$S1")"
ck "ps が rc 1 で kill -0 も No such process なら死んでいる" "dead" "$(FAKE_PS_RC1=1 oe_tpi_proc_state 999 "$S1")"
ck "開始時刻が無ければ分からない" "unknown" "$(oe_tpi_proc_state 101 "")"
ck "コマンド名" "claude" "$(oe_tpi_proc_comm 101)"

echo "=== (2) ペインの発見と照合 ==="
ck "フォアグラウンドのプロセス（claude の子が同じ tpgid でも、pid と tpgid が一致する行）" "101${TAB}Fri Nov 6 02:44:37 2026" "$(oe_tpi_pane_foreground %1)"
ck "シェルで始まるペインでもフォアグラウンドは claude" "302" "$(oe_tpi_pane_foreground %3 | cut -f1)"
ck "無いペインは rc 1" "1" "$(rc_of oe_tpi_pane_foreground %9)"
ck "tmux が失敗したら rc 2" "2" "$(FAKE_TMUX_FAIL=1 rc_of oe_tpi_pane_foreground %1)"
ck "ペインの形でなければ rc 2" "2" "$(rc_of oe_tpi_pane_foreground 1)"
ck "照合: 一致" "0" "$(rc_of oe_tpi_verify_pane %1 101 "$S1")"
ck "照合: 別の pid" "1" "$(rc_of oe_tpi_verify_pane %1 201 "$S2")"
ck "照合: 同じ pid で開始時刻が違う" "1" "$(rc_of oe_tpi_verify_pane %1 101 "$S2")"
ck "照合: ps が失敗したら rc 2" "2" "$(FAKE_PS_FAIL=1 rc_of oe_tpi_verify_pane %1 101 "$S1")"

echo "=== (3) heartbeat の候補 ==="
mk_beat() { # mk_beat <sid> <pane> <server_pid> <age> [lease_id] [generation]
  jq -cn --argjson ts "$((NOW - $4))" --arg p "$2" --arg s "$3" --arg l "${5:-}" --arg g "${6:-}" \
    '{ts:$ts, context_pct:10, pane:$p, server_pid:$s} + (if $l != "" then {lease_id:$l, generation:($g|tonumber)} else {} end)' \
    > "$OE_HEARTBEAT_DIR/$1.json"
}
L0="AAAAAAAAAAAAAAAAAAAAAAAAAA"
mk_beat sid-a %1 900 10
mk_beat sid-b %2 900 5 "$L0" 1
mk_beat sid-c %3 800 1
mk_beat sid-d %4 900 99999
ck "session_id で選ぶ" "%1${TAB}sid-a" "$(oe_hb_pane_for 900 3600 "" "" sid-a)"
ck "lease と generation で選ぶ（lease_id が無い sidecar と混ざっても列がずれない）" "%2${TAB}sid-b" "$(oe_hb_pane_for 900 3600 "$L0" 1)"
ck "より新しいほうを選ぶ" "%2${TAB}sid-b" "$(oe_hb_pane_for 900 3600 "$L0" 1 sid-a)"
ck "server が違えば外す" "1" "$(rc_of oe_hb_pane_for 900 3600 "" "" sid-c)"
ck "鮮度の窓の外は外す" "1" "$(rc_of oe_hb_pane_for 900 3600 "" "" sid-d)"
ck "generation が違えば外す" "1" "$(rc_of oe_hb_pane_for 900 3600 "$L0" 2)"
mk_beat sid-e %4 900 5
ck "同じ時刻で別のペインに分かれたら rc 3" "3" "$(rc_of oe_hb_pane_for 900 3600 "$L0" 1 sid-e)"
ck "ペインから session_id" "sid-a" "$(oe_hb_session_for_pane 900 3600 %1)"
rm -f "$OE_HEARTBEAT_DIR"/*.json

# #639: 走査のあいだに書き直された拍動を「未来」として外さない（いまの時刻は走査のあとに取る）。
# 偽物の date は時計のファイルを読み、偽物の jq は対象の sidecar を読む直前に時計を1秒進めて拍動を書き直す。
REALJQ="$(command -v jq)"; RACE="$_TMP_DIR/race"; mkdir -p "$RACE/bin"
cat > "$RACE/bin/date" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "+%s" ]; then cat "$RACE/clock"; else exec /bin/date "\$@"; fi
EOF
cat > "$RACE/bin/jq" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do
  if [ "\$a" = "$OE_HEARTBEAT_DIR/sid-r.json" ] && [ ! -e "$RACE/done" ]; then
    : > "$RACE/done"; printf '1001' > "$RACE/clock"
    "$REALJQ" -cn '{ts:1001, context_pct:10, pane:"%7", server_pid:"900"}' > "\$a"
  fi
done
exec "$REALJQ" "\$@"
EOF
chmod +x "$RACE/bin/date" "$RACE/bin/jq"
race() { # <走査の前の時計> <拍動の ts> <書き直すか yes|no> -> "rc <出力>"
  local out r=0
  printf '%s' "$1" > "$RACE/clock"; rm -f "$RACE/done"; [ "$3" = yes ] || : > "$RACE/done"
  "$REALJQ" -cn --argjson t "$2" '{ts:$t, context_pct:10, pane:"%7", server_pid:"900"}' > "$OE_HEARTBEAT_DIR/sid-r.json"
  # shellcheck disable=SC2016  # $1 は子のシェルで展開させる
  out="$(env -u OE_HB_NOW_EPOCH PATH="$RACE/bin:$PATH" bash -c '. "$1"; oe_hb_pane_for 900 3600 "" "" sid-r' _ "$PROJECT_DIR/lib/heartbeat-resolve.sh")" || r=$?
  printf '%s %s' "$r" "$out"
}
ck "走査のあいだに書き直された拍動も候補にする" "0 %7${TAB}sid-r" "$(race 1000 990 yes)"
ck "本当に未来の拍動は外したまま" "1 " "$(race 1000 1005 no)"
ck "窓の外の拍動は外したまま" "1 " "$(race 10000 990 no)"
printf '{"ts":"0999","context_pct":10,"pane":"%%8","server_pid":"900"}' > "$OE_HEARTBEAT_DIR/sid-z.json"
ck "先頭が 0 の時刻の拍動は外す（呼ぶ側の算術が八進数として読むため）" "1" "$(OE_HB_NOW_EPOCH=1000 rc_of oe_hb_pane_for 900 3600 "" "" sid-z)"
rm -f "${OE_HEARTBEAT_DIR:?}/sid-z.json"
rm -f "${OE_HEARTBEAT_DIR:?}/sid-r.json"

echo "=== (4) binding の更新 ==="
L1="$(oe_lease_create delegation '#577' /ws "")"
ck "作った記録が検査を通る" "0" "$(rc_of "$VALIDATE" "$OE_LEASE_DIR/$L1.json")"
ck "作った直後の epoch は 0" "0" "$(oe_lease_epoch "$L1")"
ck "claude でなければ断る" "6" "$(rc_of oe_lease_bind "$L1" 0 401 "$S3" bash)"
ck "前が無ければ書ける" "0" "$(rc_of oe_lease_bind "$L1" 0 101 "$S1" claude)"
ck "書くと epoch が増える" "1" "$(oe_lease_epoch "$L1")"
ck "本人がもう一度書いても何も変えない" "0" "$(rc_of oe_lease_bind "$L1" 1 101 'Fri Nov 6 02:44:37 2026' claude)"
ck "本人のときは epoch を増やさない" "1" "$(oe_lease_epoch "$L1")"
ck "epoch が合わなければ rc 3" "3" "$(rc_of oe_lease_bind "$L1" 0 201 "$S2" claude)"
ck "前が生きていれば断る" "5" "$(rc_of oe_lease_bind "$L1" 1 201 "$S2" claude)"
ck "前が生きているか分からなければ断る" "5" "$(FAKE_PS_FAIL=1 rc_of oe_lease_bind "$L1" 1 201 "$S2" claude)"
sed -i.bak "s/^101|/111|/" "$PS_TABLE"
ck "前が死んでいれば更新できる" "0" "$(rc_of oe_lease_bind "$L1" 1 201 "$S2" claude)"
ck "更新した binding" "201" "$(oe_lease_get "$L1" | jq -r '.generations[0].binding.pid')"
ck "更新する前の binding を rebinds に残す（#355）" "1:101:Fri Nov 6 02:44:37 2026" "$(oe_lease_get "$L1" | jq -r '.generations[0].rebinds | "\(length):\(.[0].pid):\(.[0].started)"')"
ck "rebinds の要素に更新した時刻がある" "1" "$(oe_lease_get "$L1" | jq -r '.generations[0].rebinds[0] | if (.replaced_at | length) > 0 and (.bound_at | length) > 0 then 1 else 0 end')"
mv "$PS_TABLE.bak" "$PS_TABLE"
ck "更新したあとも検査を通る" "0" "$(rc_of "$VALIDATE" "$OE_LEASE_DIR/$L1.json")"

echo "=== (4b) ロックの引き取り ==="
L7="$(oe_lease_create delegation '#lock' /ws "")"
LK="$OE_LEASE_DIR/$L7.json.lock"
DEADPID=$(( $$ + 900000 )); while kill -0 "$DEADPID" 2>/dev/null; do DEADPID=$((DEADPID + 1)); done
mkdir "$LK"; printf '%s' "$DEADPID" > "$LK/pid"
E0="$(oe_lease_epoch "$L7")"
ck "持ち主が死んだロックは引き取って書ける" "0" "$(rc_of oe_lease_set_parent "$L7" "$E0" "")"
mkdir "$LK"; printf '%s' "$$" > "$LK/pid"
ck "持ち主が生きているロックは引き取らず、上限で 4 を返す" "4" "$(rc_of oe_lease_set_parent "$L7" "$((E0 + 1))" "")"
ck "生きたロックは残っている" "$$" "$(cat "$LK/pid")"
rm -rf "$LK"
mkdir "$LK"; printf '%s' "$DEADPID" > "$LK/pid"; mkdir "$LK.reclaim"; touch -t 202601010000 "$LK.reclaim"
ck "引き取りのロックが置き去りでも詰まらない" "0" "$(rc_of oe_lease_set_parent "$L7" "$((E0 + 1))" "")"
ck "引き取りのロックも片づいている" "0" "$([ -d "$LK.reclaim" ] && echo 1 || echo 0)"
oe_lease_close "$L7"

echo "=== (5) session_id の登録 ==="
ck "binding と一致しなければ登録しない" "5" "$(rc_of oe_lease_register_session "$L1" sid-1 101 "$S1")"
ck "本人なら登録できる" "0" "$(rc_of oe_lease_register_session "$L1" sid-1 201 "$S2")"
ck "同じものをもう一度は何もしない" "0" "$(rc_of oe_lease_register_session "$L1" sid-1 201 "$S2")"
ck "重ねて入らない" "1" "$(oe_lease_get "$L1" | jq '.generations[0].session_ids | length')"
ck "登録で epoch は増えない" "2" "$(oe_lease_epoch "$L1")"
L2="$(oe_lease_create delegation '#578' /ws "")"
oe_lease_bind "$L2" 0 302 "$S3" claude
ck "ほかの開いた lease にある session_id は入れない" "8" "$(rc_of oe_lease_register_session "$L2" sid-1 302 "$S3")"
ck "/clear のあとの session_id も本人なら足せる" "0" "$(rc_of oe_lease_register_session "$L1" sid-2 201 "$S2")"
L6="$(oe_lease_create delegation '#580' /ws "")"
ck "claim: ほかの lease にある session_id なら 8" "8" "$(rc_of oe_lease_claim "$L6" 0 201 "$S2" claude sid-1)"
ck "claim: 8 で止まったときは binding も epoch も変えない" "null:0" "$(oe_lease_get "$L6" | jq -r '"\(.generations[0].binding):\(.epoch)"')"
ck "claim: binding と session_id を一緒に書く" "0" "$(rc_of oe_lease_claim "$L6" 0 302 "$S3" claude sid-6)"
ck "claim のあと" "302:sid-6:1" "$(oe_lease_get "$L6" | jq -r '"\(.generations[0].binding.pid):\(.generations[0].session_ids[0]):\(.epoch)"')"
ck "claim: binding が無いところに書いたときは rebinds を作らない" "absent" "$(oe_lease_get "$L6" | jq -r 'if .generations[0] | has("rebinds") then "present" else "absent" end')"
ck "claim: 本人がもう一度取っても rebinds は増えない" "0:absent" "$(r="$(rc_of oe_lease_claim "$L6" 1 302 "$S3" claude sid-6)"; printf '%s:%s' "$r" "$(oe_lease_get "$L6" | jq -r 'if .generations[0] | has("rebinds") then "present" else "absent" end')")"
sed -i.bak "s/^302|/312|/" "$PS_TABLE"
ck "claim: 前が死んでいれば別のプロセスのものに更新する（#355 の復帰の形）" "0" "$(rc_of oe_lease_claim "$L6" 1 201 "$S2" claude sid-6)"
ck "claim: 更新する前の binding が rebinds に1つ入る" "1:302:201" "$(oe_lease_get "$L6" | jq -r '.generations[0] | "\(.rebinds | length):\(.rebinds[0].pid):\(.binding.pid)"')"
ck "claim: 更新したあとも generation は進まない" "1:1" "$(oe_lease_get "$L6" | jq -r '"\(.current_generation):\(.generations | length)"')"
ck "claim: rebinds のある記録も検査を通る" "0" "$(rc_of "$VALIDATE" "$OE_LEASE_DIR/$L6.json")"
mv "$PS_TABLE.bak" "$PS_TABLE"
oe_lease_close "$L6"
ck "session_id で探す" "${L1}${TAB}1" "$(oe_lease_find_by_session sid-2)"

echo "=== (6) generation を進める・親・閉じる ==="
# #710: planned は統括の lease の有効な退任の申告を lib が確かめる。L1 は委譲の lease なので planned では進まない。
# L1 を進める場合は recover で組み、planned の場合は (6b) の統括の lease で組む。
ck "#710: 委譲の lease は planned で進まない（退任の申告は統括の lease にしか無い）" "12" "$(rc_of oe_lease_advance "$L1" 2 planned 302 "$S3" claude "$_TMP_DIR/h.md")"
ck "#710: planned で引き継ぎ文書のパスが無ければ呼び方の誤り" "2" "$(rc_of oe_lease_advance "$L1" 2 planned 302 "$S3" claude)"
ck "#710: planned で引き継ぎ文書のパスが相対なら呼び方の誤り" "2" "$(rc_of oe_lease_advance "$L1" 2 planned 302 "$S3" claude h.md)"
sed -i.bak "s/^201|/211|/" "$PS_TABLE"
ck "前の binding が死んでいれば recover で進める" "2" "$(oe_lease_advance "$L1" 2 recover 302 "$S3" claude)"
mv "$PS_TABLE.bak" "$PS_TABLE"
ck "前の generation は退任" "retired" "$(oe_lease_get "$L1" | jq -r '.generations[0].state')"
ck "前の generation の後任" "2" "$(oe_lease_get "$L1" | jq -r '.generations[0].successor')"
ck "いまの generation" "2" "$(oe_lease_get "$L1" | jq -r '.current_generation')"
ck "進めたあとも検査を通る" "0" "$(rc_of "$VALIDATE" "$OE_LEASE_DIR/$L1.json")"
ck "同じ lease の退任した generation の session_id は、いまの generation に登録しない" "8" "$(rc_of oe_lease_register_session "$L1" sid-1 302 "$S3")"
ck "recover は前の binding が生きていれば断る" "5" "$(rc_of oe_lease_advance "$L1" 3 recover 201 "$S2" claude)"
sed -i.bak "s/^302|/312|/" "$PS_TABLE"
ck "recover は前の binding が死んでいれば進める" "3" "$(oe_lease_advance "$L1" 3 recover 201 "$S2" claude)"
mv "$PS_TABLE.bak" "$PS_TABLE"
E1="$(oe_lease_epoch "$L1")"
ck "親を書き換えると epoch が増える" "0" "$(rc_of oe_lease_set_parent "$L1" "$E1" "$L2")"
ck "親" "$L2" "$(oe_lease_get "$L1" | jq -r '.parent_lease_id')"
ck "epoch が1つ増えた" "$((E1 + 1))" "$(oe_lease_epoch "$L1")"
ck "古い epoch で親を書き換えようとすると rc 3" "3" "$(rc_of oe_lease_set_parent "$L1" "$E1" "")"
ck "自分を親にできない" "2" "$(rc_of oe_lease_set_parent "$L1" "$((E1 + 1))" "$L1")"
ck "閉じる" "0" "$(rc_of oe_lease_close "$L2")"
ck "閉じたものは書けない" "7" "$(rc_of oe_lease_bind "$L2" 1 302 "$S3" claude)"
ck "閉じたあとも検査を通る" "0" "$(rc_of "$VALIDATE" "$OE_LEASE_DIR/$L2.json")"
ck "label で探すと開いたものだけ" "$L1" "$(oe_lease_find_by_label '#577')"
ck "閉じた lease の label は見つからない" "1" "$(rc_of oe_lease_find_by_label '#578')"

echo "=== (6b) #710: 退任の申告と planned ==="
# 統括の lease LS に、binding 201（S2）を置く。退任の申告は binding 本人だけが書け、planned はロックの中で確かめる。
LS="$(oe_lease_create supervisor 'cockpit' /ws "")"
oe_lease_bind "$LS" 0 201 "$S2" claude
S2n="$(_oe_tpi_norm "$S2")"
H1="$_TMP_DIR/ws/.oe/handoff.md"; H2="$_TMP_DIR/ws/.oe/handoff-other.md"
mkdir -p "$_TMP_DIR/ws/.oe"; : > "$H1"; : > "$H2"
LSF="$OE_LEASE_DIR/$LS.json"
decl() { oe_lease_get "$LS" | jq -c '.generations[-1].retire_declaration // null'; }
ck "退任の申告が無ければ none" "none:1" "$(st="$(oe_lease_declaration_state "$(oe_lease_get "$LS")" "$H1")"; printf '%s:%s' "$st" "$(rc_of oe_lease_declaration_state "$(oe_lease_get "$LS")" "$H1")")"
cp "$LSF" "$_TMP_DIR/ls.before"
ck "申告が無ければ planned は 12" "12" "$(rc_of oe_lease_advance "$LS" 1 planned 302 "$S3" claude "$H1")"
ck "12 のときは記録を1バイトも書き換えない" "0" "$(rc_of cmp -s "$_TMP_DIR/ls.before" "$LSF")"
ck "binding でないプロセスは書けない（rc 5）" "5" "$(rc_of oe_lease_declare_retire "$LS" 302 "$S3" "$H1")"
ck "開始時刻が違えば本人でない（rc 5）" "5" "$(rc_of oe_lease_declare_retire "$LS" 201 "$S3" "$H1")"
LD="$(oe_lease_create delegation '#710' /ws "")"; oe_lease_bind "$LD" 0 201 "$S2" claude
ck "委譲の lease には書けない（rc 2）" "2" "$(rc_of oe_lease_declare_retire "$LD" 201 "$S2" "$H1")"
oe_lease_close "$LD"
ck "引き継ぎ文書のパスが相対なら呼び方の誤り" "2" "$(rc_of oe_lease_declare_retire "$LS" 201 "$S2" h.md)"
ck "期限の設定が正の整数でなければ rc 2（abc）" "2" "$(OE_LEASE_DECLARATION_TTL_SEC=abc rc_of oe_lease_declare_retire "$LS" 201 "$S2" "$H1")"
ck "期限の設定が正の整数でなければ rc 2（0）" "2" "$(OE_LEASE_DECLARATION_TTL_SEC=0 rc_of oe_lease_declare_retire "$LS" 201 "$S2" "$H1")"
ck "期限の設定が正の整数でなければ rc 2（-5）" "2" "$(OE_LEASE_DECLARATION_TTL_SEC=-5 rc_of oe_lease_declare_retire "$LS" 201 "$S2" "$H1")"
ck "断ったときは申告を書かない" "null" "$(decl)"
E0="$(oe_lease_epoch "$LS")"
ck "本人は書ける（開始時刻の空白の数が違っても同じプロセス）" "0" "$(rc_of oe_lease_declare_retire "$LS" 201 'Fri Nov 6 03:00:00 2026' "$H1")"
ck "書いても epoch は増えない" "$E0" "$(oe_lease_epoch "$LS")"
ck "申告の形（期限は既定の2時間・binding の値・文書のパス）" "$(jq -nc --argjson n "$NOW" --arg st "$S2n" --arg h "$H1" '{declared_at: ($n|todate), expires_at: (($n+7200)|todate), pid: 201, started: $st, handoff: $h}' 2>/dev/null || true)" "$(decl)"
ck "申告のある記録も検査を通る" "0" "$(rc_of "$VALIDATE" "$LSF")"
ck "有効な申告で文書が同じなら valid" "valid" "$(oe_lease_declaration_state "$(oe_lease_get "$LS")" "$H1")"
ck "文書を渡さなければ文書を照らさない" "valid" "$(oe_lease_declaration_state "$(oe_lease_get "$LS")")"
ck "文書が違えば handoff-mismatch" "handoff-mismatch" "$(oe_lease_declaration_state "$(oe_lease_get "$LS")" "$H2")"
ck "期限の境目の1秒前は valid" "valid" "$(OE_LEASE_NOW_EPOCH=$((NOW + 7199)) oe_lease_declaration_state "$(oe_lease_get "$LS")" "$H1")"
ck "期限ちょうどは expired" "expired" "$(OE_LEASE_NOW_EPOCH=$((NOW + 7200)) oe_lease_declaration_state "$(oe_lease_get "$LS")" "$H1")"
ck "期限を過ぎた申告では planned は 12" "12" "$(OE_LEASE_NOW_EPOCH=$((NOW + 7200)) rc_of oe_lease_advance "$LS" "$E0" planned 302 "$S3" claude "$H1")"
ck "期限の長さは書くときに決める（読む側の設定で変わらない）" "expired" "$(OE_LEASE_DECLARATION_TTL_SEC=99999 OE_LEASE_NOW_EPOCH=$((NOW + 7200)) oe_lease_declaration_state "$(oe_lease_get "$LS")" "$H1")"
ck "declared_at が今より先なら future" "future" "$(OE_LEASE_NOW_EPOCH=$((NOW - 1)) oe_lease_declaration_state "$(oe_lease_get "$LS")" "$H1")"
ck "文書が違えば planned は 12" "12" "$(rc_of oe_lease_advance "$LS" "$E0" planned 302 "$S3" claude "$H2")"
ck "12 のときは記録を1バイトも書き換えない（文書の違い）" "0" "$(cp "$LSF" "$_TMP_DIR/ls.b2"; oe_lease_advance "$LS" "$E0" planned 302 "$S3" claude "$H2" >/dev/null 2>&1 || true; rc_of cmp -s "$_TMP_DIR/ls.b2" "$LSF")"
ck "ほかの lease が同じ文書を指していなければ、走査はこの lease だけを出す" "$LS" "$(oe_lease_declarations_for "$H1")"
ck "走査は別の文書を指す申告を出さない" "1" "$(rc_of oe_lease_declarations_for "$H2")"
H1U="$_TMP_DIR/ws/.oe/HANDOFF.md"
if [ "$H1U" -ef "$H1" ]; then
  ck "走査は大文字と小文字だけ違うパスも同じ文書として出す（-ef）" "$LS" "$(oe_lease_declarations_for "$H1U")"
else
  ck "走査は大文字と小文字だけ違うパスを別の文書として扱う（大文字と小文字を区別するファイルシステム）" "1" "$(rc_of oe_lease_declarations_for "$H1U")"
fi
ck "走査は期限の切れた申告を出さない" "1" "$(OE_LEASE_NOW_EPOCH=$((NOW + 7200)) rc_of oe_lease_declarations_for "$H1")"
ck "走査のパスが相対なら呼び方の誤り" "2" "$(rc_of oe_lease_declarations_for h.md)"
ck "消すのも本人だけ（rc 5）" "5" "$(rc_of oe_lease_clear_retire "$LS" 302 "$S3")"
ck "本人は消せる" "0:null" "$(r="$(rc_of oe_lease_clear_retire "$LS" 201 "$S2")"; printf '%s:%s' "$r" "$(decl)")"
ck "消しても epoch は増えない" "$E0" "$(oe_lease_epoch "$LS")"
ck "申告が無いときに消しても 0（何もしない）" "0" "$(rc_of oe_lease_clear_retire "$LS" 201 "$S2")"
ck "期限を短くして書ける" "0" "$(OE_LEASE_DECLARATION_TTL_SEC=060 rc_of oe_lease_declare_retire "$LS" 201 "$S2" "$H1")"
ck "期限の設定の先頭の 0 は落とす" "$(jq -nr --argjson n "$NOW" '($n+60)|todate')" "$(oe_lease_get "$LS" | jq -r '.generations[-1].retire_declaration.expires_at')"
ck "もう一度書くと上書きする（文書も新しくなる）" "0:$H2" "$(r="$(rc_of oe_lease_declare_retire "$LS" 201 "$S2" "$H2")"; printf '%s:%s' "$r" "$(oe_lease_get "$LS" | jq -r '.generations[-1].retire_declaration.handoff')")"

echo "  -- 写しの epoch を取ったあとの競合（どれも記録を書き換えない） --"
# 写しの epoch E を取ったあとに状況を変えてから、写しの epoch で planned を呼ぶ（take の写しとロックのあいだの形）。
race_lease() { # 統括の lease を作って binding 201 と H1 を指す有効な申告を置き、lease_id を出す
  local id; id="$(oe_lease_create supervisor 'race' /ws "")"; oe_lease_bind "$id" 0 201 "$S2" claude
  oe_lease_declare_retire "$id" 201 "$S2" "$H1"; printf '%s' "$id"
}
R1="$(race_lease)"; ER="$(oe_lease_epoch "$R1")"
oe_lease_advance "$R1" "$ER" planned 302 "$S3" claude "$H1" >/dev/null
cp "$OE_LEASE_DIR/$R1.json" "$_TMP_DIR/r1.before"
ck "別の planned が先に進めたら 3" "3" "$(rc_of oe_lease_advance "$R1" "$ER" planned 101 "$S1" claude "$H1")"
ck "3 のときは記録を書き換えない（先の planned）" "0" "$(rc_of cmp -s "$_TMP_DIR/r1.before" "$OE_LEASE_DIR/$R1.json")"
R2="$(race_lease)"; ER="$(oe_lease_epoch "$R2")"
sed -i.bak "s/^201|/211|/" "$PS_TABLE"
oe_lease_bind "$R2" "$ER" 101 "$S1" claude
mv "$PS_TABLE.bak" "$PS_TABLE"
cp "$OE_LEASE_DIR/$R2.json" "$_TMP_DIR/r2.before"
ck "recover が binding を更新したら 3" "3" "$(rc_of oe_lease_advance "$R2" "$ER" planned 302 "$S3" claude "$H1")"
ck "3 のときは記録を書き換えない（更新）" "0" "$(rc_of cmp -s "$_TMP_DIR/r2.before" "$OE_LEASE_DIR/$R2.json")"
ck "更新したあとの申告は rebound" "rebound" "$(oe_lease_declaration_state "$(oe_lease_get "$R2")" "$H1")"
R3="$(race_lease)"; ER="$(oe_lease_epoch "$R3")"
oe_lease_clear_retire "$R3" 201 "$S2"
cp "$OE_LEASE_DIR/$R3.json" "$_TMP_DIR/r3.before"
ck "申告が消されたら 12" "12" "$(rc_of oe_lease_advance "$R3" "$ER" planned 302 "$S3" claude "$H1")"
ck "12 のときは記録を書き換えない（消去）" "0" "$(rc_of cmp -s "$_TMP_DIR/r3.before" "$OE_LEASE_DIR/$R3.json")"
R4="$(race_lease)"; ER="$(oe_lease_epoch "$R4")"
oe_lease_declare_retire "$R4" 201 "$S2" "$H2"
cp "$OE_LEASE_DIR/$R4.json" "$_TMP_DIR/r4.before"
ck "別の置き場で書き直されたら 12" "12" "$(rc_of oe_lease_advance "$R4" "$ER" planned 302 "$S3" claude "$H1")"
ck "12 のときは記録を書き換えない（書き直し）" "0" "$(rc_of cmp -s "$_TMP_DIR/r4.before" "$OE_LEASE_DIR/$R4.json")"

echo "  -- 進める・退任した generation・閉じた lease --"
ELS="$(oe_lease_epoch "$LS")"
oe_lease_declare_retire "$LS" 201 "$S2" "$H1"
ck "有効な申告と同じ文書なら planned で進める" "2" "$(oe_lease_advance "$LS" "$ELS" planned 302 "$S3" claude "$H1")"
ck "前の generation の申告は記録として残る" "$H1" "$(oe_lease_get "$LS" | jq -r '.generations[0].retire_declaration.handoff')"
ck "新しい generation には申告が無い" "none" "$(oe_lease_declaration_state "$(oe_lease_get "$LS")" "$H1")"
ck "進めたあとの記録（退任した generation の申告）も検査を通る" "0" "$(rc_of "$VALIDATE" "$LSF")"
ck "走査は退任した generation の申告を出さない" "1" "$(rc_of oe_lease_declarations_for "$H1")"
ck "退任した generation の binding は書けない（rc 5）" "5" "$(rc_of oe_lease_declare_retire "$LS" 201 "$S2" "$H1")"
LC="$(oe_lease_create supervisor 'closed' /ws "")"; oe_lease_bind "$LC" 0 401 "$S3" claude 2>/dev/null || true
oe_lease_close "$LC"
ck "閉じた lease には書けない（rc 7）" "7" "$(rc_of oe_lease_declare_retire "$LC" 401 "$S3" "$H1")"
ck "閉じた lease は not-open" "not-open" "$(oe_lease_declaration_state "$(oe_lease_get "$LC")" "$H1")"
ck "読めない記録は malformed" "malformed" "$(oe_lease_declaration_state "not json" "$H1")"
# 文書が消えていて -ef で確かめられないときも、英字の大文字と小文字だけが違えば同じ文書と読む（止まる側に倒れる・実装SO の指摘）
printf '%s\n' "601|$S3|claude|ttys061|601" >> "$PS_TABLE"
LCI="$(oe_lease_create supervisor 'ci' /ws "")"; oe_lease_bind "$LCI" 0 601 "$S3" claude
oe_lease_declare_retire "$LCI" 601 "$S3" "$_TMP_DIR/ci-gone/handoff.md"
ck "文書が無くても、大文字と小文字だけ違うパスは同じ文書と読む" "$LCI" "$(oe_lease_declarations_for "$_TMP_DIR/ci-gone/Handoff.md")"
ck "英字のほかが違えば別の文書" "1" "$(rc_of oe_lease_declarations_for "$_TMP_DIR/ci-gone/handoff2.md")"
oe_lease_close "$LCI"
# 両方のファイルがあれば -ef の答えを使う（大文字と小文字だけの違いで止めすぎない・実装SO の2回目）
printf '%s\n' "602|$S3|claude|ttys062|602" >> "$PS_TABLE"
LCB="$(oe_lease_create supervisor 'cb' /ws "")"; oe_lease_bind "$LCB" 0 602 "$S3" claude
mkdir -p "$_TMP_DIR/ci-both"; : > "$_TMP_DIR/ci-both/handoff.md"
oe_lease_declare_retire "$LCB" 602 "$S3" "$_TMP_DIR/ci-both/handoff.md"
if [ -e "$_TMP_DIR/ci-both/HANDOFF.md" ]; then
  ck "大文字と小文字を区別しないファイルシステムでは、両方あれば同じファイル（-ef）なので同じ文書" "$LCB" "$(oe_lease_declarations_for "$_TMP_DIR/ci-both/HANDOFF.md")"
  echo "  SKIP: 大文字と小文字を区別しないファイルシステムなので、両方あって別のファイルの場合は回さない"
else
  : > "$_TMP_DIR/ci-both/HANDOFF.md"
  ck "両方あって別のファイルなら、大文字と小文字だけの違いでも別の文書" "1" "$(rc_of oe_lease_declarations_for "$_TMP_DIR/ci-both/HANDOFF.md")"
fi
oe_lease_close "$LCB"
# 試験用の時刻は、置き場が既定（HOME の下）のときは効かない（実装SO の指摘・本物の環境に残っても期限が効く）
ck "置き場を動かしていれば OE_LEASE_NOW_EPOCH が効く" "5" "$(OE_LEASE_NOW_EPOCH=5 _oe_lease_now_epoch)"
# now_with <HOME> <OE_LEASE_DIR> [<読み込んだときに既定として選んだ置き場>] — 実際の時刻なら real、試験用の時刻ならその値
now_with() { local HOME="$1" OE_LEASE_DIR="$2" _OE_LEASE_DIR_DEFAULT="${3:-}" t
  t="$(OE_LEASE_NOW_EPOCH=5 _oe_lease_now_epoch)"; if [ "$t" -gt 1000000000 ]; then echo real; else echo "$t"; fi; }
ck "置き場が既定（HOME の下）なら OE_LEASE_NOW_EPOCH は効かない" "real" "$(now_with /no-such-home /no-such-home/.claude/state/oe-lease)"
mkdir -p "$_TMP_DIR/h1/.claude/state/oe-lease"; ln -s "$_TMP_DIR/h1" "$_TMP_DIR/h1link"
ck "既定の置き場を末尾の / 付きで明示しても効かない（実装SO の2回目）" "real" "$(now_with "$_TMP_DIR/h1" "$_TMP_DIR/h1/.claude/state/oe-lease/")"
ck "既定の置き場を symlink の別表記で明示しても効かない" "real" "$(now_with "$_TMP_DIR/h1" "$_TMP_DIR/h1link/.claude/state/oe-lease")"
ck "読み込んだときに既定を選んでいれば、あとで HOME だけ変えても効かない" "real" "$(now_with /no-such-home "$_TMP_DIR/h1/.claude/state/oe-lease" "$_TMP_DIR/h1/.claude/state/oe-lease")"
ck "読み込んだときに既定を選んでいても、置き場を別のディレクトリに変えれば効く（実装SO の3回目）" "5" "$(now_with /no-such-home "$_TMP_DIR/lease-elsewhere" "$_TMP_DIR/h1/.claude/state/oe-lease")"
ck "既定と別のディレクトリなら効く" "5" "$(now_with "$_TMP_DIR/h1" "$_TMP_DIR/lease-elsewhere")"
# この節で作った lease を閉じる（あとの節は、開いた lease の binding から自分の lease を引くため）
for _l in "$LS" "$R1" "$R2" "$R3" "$R4"; do oe_lease_close "$_l"; done

echo "=== (7) whoami と resolve ==="
ck "環境変数で名乗る" "3" "$(OE_LEASE_ID="$L1" OE_GENERATION=3 oe_lease_whoami | jq -r '.generation')"
ck "session_id で名乗る（方法2）" "${L1}:session" "$(CLAUDE_CODE_SESSION_ID=sid-2 oe_lease_whoami | jq -r '"\(.lease_id):\(.source)"')"
ck "退任した generation で名乗ると retired" "retired" "$(CLAUDE_CODE_SESSION_ID=sid-1 oe_lease_whoami | jq -r '.state')"
ck "どちらも無ければ rc 1" "1" "$(rc_of oe_lease_whoami)"
mk_beat sid-x %2 900 3 "$L1" 3
ck "resolve: binding と一致するペイン" "%2" "$(OE_LEASE_SERVER_PID=900 oe_lease_resolve_pane "$L1")"
mk_beat sid-x %1 900 3 "$L1" 3
ck "resolve: 候補のペインにいるのが binding でなければ rc 5（送らない）" "5" "$(OE_LEASE_SERVER_PID=900 rc_of oe_lease_resolve_pane "$L1")"
ck "resolve: ps が失敗したら rc 6" "6" "$(FAKE_PS_FAIL=1 OE_LEASE_SERVER_PID=900 rc_of oe_lease_resolve_pane "$L1")"
ck "resolve: server の pid が分からなければ rc 6" "6" "$(rc_of oe_lease_resolve_pane "$L1")"
ck "resolve: 閉じた lease は rc 7" "7" "$(OE_LEASE_SERVER_PID=900 rc_of oe_lease_resolve_pane "$L2")"
L3="$(oe_lease_create delegation '#579' /ws "")"
ck "resolve: binding が無ければ rc 9" "9" "$(OE_LEASE_SERVER_PID=900 rc_of oe_lease_resolve_pane "$L3")"
rm -f "$OE_HEARTBEAT_DIR"/*.json

echo "=== verb: oe-lease ==="
mkdir -p "$_TMP_DIR/wsx"
out="$(CLAUDE_PID=302 CLAUDE_CODE_SESSION_ID=sid-root "$OE_LEASE_BIN" create --root --label cockpit -w "$_TMP_DIR/wsx" --generation 22)"
ck "create --root は lease_id を出す" "26" "${#out}"
ck "create --root は自分を binding に書く" "302" "$(oe_lease_get "$out" | jq -r '.generations[0].binding.pid')"
ck "create --root は自分の session_id を登録する" "sid-root" "$(oe_lease_get "$out" | jq -r '.generations[0].session_ids[0]')"
ck "create --root は generation を渡した番号から始める" "22" "$(oe_lease_get "$out" | jq -r '.current_generation')"
ck "create --root は CLAUDE_PID が無ければ止まる" "2" "$(rc_of "$OE_LEASE_BIN" create --root --label cockpit2)"
ck "whoami（session_id）" "$out" "$(CLAUDE_CODE_SESSION_ID=sid-root "$OE_LEASE_BIN" whoami | jq -r '.lease_id')"
ck "whoami: 退任した generation は exit 7" "7" "$(CLAUDE_CODE_SESSION_ID=sid-1 rc_of "$OE_LEASE_BIN" whoami)"
ck "bind: 前が生きていれば exit 5" "5" "$(CLAUDE_PID=101 CLAUDE_CODE_SESSION_ID=sid-new rc_of "$OE_LEASE_BIN" bind "$out" -w "$_TMP_DIR/wsx" --owner-confirmed)"
sed -i.bak "s/^302|/322|/" "$PS_TABLE"
ck "bind: 前が死んでいれば更新して session_id を登録する" "0" "$(CLAUDE_PID=101 CLAUDE_CODE_SESSION_ID=sid-new rc_of "$OE_LEASE_BIN" bind "$out" -w "$_TMP_DIR/wsx" --owner-confirmed)"
ck "bind（方法2）: もう記録にある session_id なら確かめを求めない" "0" "$(CLAUDE_PID=101 CLAUDE_CODE_SESSION_ID=sid-new rc_of "$OE_LEASE_BIN" bind "$out" -w /nonexistent)"
ck "bind のあとの session_id" "sid-root,sid-new" "$(oe_lease_get "$out" | jq -r '.generations[0].session_ids | join(",")')"
mv "$PS_TABLE.bak" "$PS_TABLE"
RL="$(oe_lease_find_by_session sid-root | cut -f1)"
ck "bind（方法3）: workspace が違えば exit 10" "10" "$(CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-m3 rc_of "$OE_LEASE_BIN" bind "$RL" -w "$_TMP_DIR")"
ck "bind（方法3）: workspace のディレクトリが無いときに一致と読まない" "10" "$(CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-m3 rc_of "$OE_LEASE_BIN" bind "$RL" -w /nonexistent-a)"
ck "bind（方法3）: 統括の lease は --owner-confirmed が無ければ exit 10" "10" "$(CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-m3 rc_of "$OE_LEASE_BIN" bind "$RL" -w "$_TMP_DIR/wsx")"
ck "bind（方法3）: 確かめを付けても、前の binding が生きていれば exit 5" "5" "$(CLAUDE_PID=201 CLAUDE_CODE_SESSION_ID=sid-m3 rc_of "$OE_LEASE_BIN" bind "$RL" -w "$_TMP_DIR/wsx" --owner-confirmed)"
ck "create --root: もう開いた lease にある session_id なら exit 8" "8" "$(CLAUDE_PID=302 CLAUDE_CODE_SESSION_ID=sid-root rc_of "$OE_LEASE_BIN" create --root --label cockpit3)"
ck "resolve: label が無ければ exit 1" "1" "$(rc_of "$OE_LEASE_BIN" resolve '#nothing')"
ck "show" "cockpit" "$("$OE_LEASE_BIN" show "$out" | jq -r '.label')"
ck "unknown subcommand は exit 2" "2" "$(rc_of "$OE_LEASE_BIN" frobnicate)"

echo "=== (8) gc ==="
OLD=$((NOW - 40 * 86400))
OLDISO="$(jq -rn --argjson t "$OLD" '$t | todate')"
L4="$(oe_lease_create delegation '#old' /ws "")"
jq --arg c "$OLDISO" '.state="closed" | .closed_at=$c' "$OE_LEASE_DIR/$L4.json" > "$_TMP_DIR/x" && mv "$_TMP_DIR/x" "$OE_LEASE_DIR/$L4.json"
L5="$(oe_lease_create delegation '#recent' /ws "")"; oe_lease_close "$L5"
mk_beat sid-old 0 900 $((40 * 86400))
mk_beat sid-new %1 900 $((40 * 86400))   # 古いが、開いた lease のいまの generation が参照している
printf 'x' > "$OE_HEARTBEAT_DIR/.hb.ABCDEF"
touch -t 202601010000 "$OE_HEARTBEAT_DIR/.hb.ABCDEF"
dry="$(oe_lease_gc 30 dry-run)"
ck "dry-run は消すはずのものを出す（閉じた古い lease と、参照されない古い sidecar）" "2" "$(printf '%s\n' "$dry" | grep -c .)"
ck "dry-run は消さない" "1" "$([ -f "$OE_LEASE_DIR/$L4.json" ] && echo 1 || echo 0)"
oe_lease_gc 30 >/dev/null
ck "閉じた古い lease を消す" "0" "$([ -f "$OE_LEASE_DIR/$L4.json" ] && echo 1 || echo 0)"
ck "閉じたばかりの lease は残す" "1" "$([ -f "$OE_LEASE_DIR/$L5.json" ] && echo 1 || echo 0)"
ck "参照されない古い sidecar を消す" "0" "$([ -f "$OE_HEARTBEAT_DIR/sid-old.json" ] && echo 1 || echo 0)"
ck "参照されている sidecar は古くても残す" "1" "$([ -f "$OE_HEARTBEAT_DIR/sid-new.json" ] && echo 1 || echo 0)"
ck ".hb.* は触らない（別 issue）" "1" "$([ -f "$OE_HEARTBEAT_DIR/.hb.ABCDEF" ] && echo 1 || echo 0)"
ck "gc: 日数が数でなければ rc 2" "2" "$(rc_of oe_lease_gc abc)"

echo "=== (6c) #495: 引き継いだ申告の節の指紋（inherited_claim_sha256） ==="
# 指紋は、いまの generation に1度だけ控える。書き方の決まり（本人・ロック・epoch）は退任の申告と同じ。
SHA_A="$(printf 'a%.0s' $(seq 64))"; SHA_B="$(printf 'b%.0s' $(seq 64))"
LN="$(oe_lease_create supervisor 'claim' /ws "")"; oe_lease_bind "$LN" 0 201 "$S2" claude
LNF="$OE_LEASE_DIR/$LN.json"
claim_of() { jq -r --argjson g "$1" '.generations[] | select(.generation == $g) | .inherited_claim_sha256 // "none"' "$LNF"; }
EN="$(oe_lease_epoch "$LN")"; cp "$LNF" "$_TMP_DIR/ln.before"
ck "本人でなければ書けない（rc 5）" "5" "$(rc_of oe_lease_note_inherited_claim "$LN" 302 "$S3" "$SHA_A")"
ck "指紋が64桁の16進でなければ呼び方の誤り（短い）" "2" "$(rc_of oe_lease_note_inherited_claim "$LN" 201 "$S2" abc)"
ck "指紋が64桁の16進でなければ呼び方の誤り（16進でない）" "2" "$(rc_of oe_lease_note_inherited_claim "$LN" 201 "$S2" "${SHA_A%?}g")"
ck "断ったときは記録を1バイトも書き換えない" "0" "$(rc_of cmp -s "$_TMP_DIR/ln.before" "$LNF")"
LND="$(oe_lease_create delegation '#495' /ws "")"; oe_lease_bind "$LND" 0 201 "$S2" claude
ck "委譲の lease には書けない（rc 2）" "2" "$(rc_of oe_lease_note_inherited_claim "$LND" 201 "$S2" "$SHA_A")"
oe_lease_close "$LND"
ck "本人は書ける" "0:$SHA_A" "$(r="$(rc_of oe_lease_note_inherited_claim "$LN" 201 "$S2" "$SHA_A")"; printf '%s:%s' "$r" "$(claim_of 1)")"
ck "書いても epoch は増えない" "$EN" "$(oe_lease_epoch "$LN")"
ck "指紋のある記録も検査を通る" "0" "$(rc_of "$VALIDATE" "$LNF")"
ck "同じ generation でもう一度書いても、初めの指紋のまま（rc 0）" "0:$SHA_A" "$(r="$(rc_of oe_lease_note_inherited_claim "$LN" 201 "$S2" "$SHA_B")"; printf '%s:%s' "$r" "$(claim_of 1)")"
oe_lease_declare_retire "$LN" 201 "$S2" "$H1"; oe_lease_clear_retire "$LN" 201 "$S2"; oe_lease_declare_retire "$LN" 201 "$S2" "$H1"
ck "退任の申告を消しても書いても、指紋は残る" "$SHA_A" "$(claim_of 1)"
LM="$(oe_lease_create supervisor 'mark' /ws-mark "")"; oe_lease_bind "$LM" 0 201 "$S2" claude; LMF="$OE_LEASE_DIR/$LM.json"
oe_lease_clear_retire "$LM" 201 "$S2"
ck "退任の申告が無いときに消しても、指紋の項目を足さない" "false" "$(jq '.generations[0] | has("inherited_claim_sha256")' "$LMF")"
oe_lease_declare_retire "$LM" 201 "$S2" "$H1"; oe_lease_clear_retire "$LM" 201 "$S2"
ck "指紋の無いまま退任の申告を消したら、空の指紋を残す" '""' "$(jq -c '.generations[0].inherited_claim_sha256' "$LMF")"
ck "空の指紋のある記録も検査を通る" "0" "$(rc_of "$VALIDATE" "$LMF")"
ck "空の指紋のあとでは、もう控えない（rc 0）" '0:""' "$(r="$(rc_of oe_lease_note_inherited_claim "$LM" 201 "$S2" "$SHA_A")"; printf '%s:%s' "$r" "$(jq -c '.generations[0].inherited_claim_sha256' "$LMF")")"
oe_lease_close "$LM"
oe_lease_advance "$LN" "$(oe_lease_epoch "$LN")" planned 302 "$S3" claude "$H1" >/dev/null
ck "lease を進めると、前の generation に残り、新しい generation には無い" "$SHA_A:none" "$(claim_of 1):$(claim_of 2)"
ck "進めたあとの記録も検査を通る" "0" "$(rc_of "$VALIDATE" "$LNF")"
ck "進めたあとは、前の generation の binding は書けない（rc 5）" "5" "$(rc_of oe_lease_note_inherited_claim "$LN" 201 "$S2" "$SHA_B")"
ck "ロックが取れなければ 4" "4" "$(mkdir "$LNF.lock"; printf '%s\n' "$$" > "$LNF.lock/pid"; OE_LEASE_LOCK_RETRY=1 rc_of oe_lease_note_inherited_claim "$LN" 302 "$S3" "$SHA_B"; rm -rf "$LNF.lock")"
oe_lease_close "$LN"
ck "閉じた lease には書けない（rc 7）" "7" "$(rc_of oe_lease_note_inherited_claim "$LN" 302 "$S3" "$SHA_B")"

echo "=== (9) 検査のスクリプトが壊れた記録を落とす ==="
G="$OE_LEASE_DIR/$L1.json"
bad() { jq "$1" "$G" > "$_TMP_DIR/bad.json"; rc_of "$VALIDATE" "$_TMP_DIR/bad.json"; }
ck "知らない項目" "1" "$(bad '.extra=1')"
ck "kind の値" "1" "$(bad '.kind="x"')"
ck "current_generation が並びに無い" "1" "$(bad '.current_generation=99')"
ck "active が2つ" "1" "$(bad '.generations |= map(.state="active" | .retired_at="")')"
ck "binding のコマンドが claude でない" "1" "$(bad '.generations[-1].binding.comm="bash"')"
ck "session_id が2つの generation に重なる" "1" "$(bad '.generations[1].session_ids = .generations[0].session_ids')"
ck "閉じていないのに closed_at がある" "1" "$(bad '.closed_at="2026-11-06T00:00:00Z"')"
ck "started_at が文字列でない" "1" "$(bad '.generations[0].started_at=123')"
ck "rebinds の要素に知らない項目" "1" "$(bad '.generations[0].rebinds=[{pid:1,started:"x",comm:"claude",bound_at:"",replaced_at:"",extra:1}]')"
ck "rebinds の要素に replaced_at が無い" "1" "$(bad '.generations[0].rebinds=[{pid:1,started:"x",comm:"claude",bound_at:""}]')"
ck "rebinds が並びでない" "1" "$(bad '.generations[0].rebinds={}')"
ck "rebinds の形が正しければ通る" "0" "$(bad '.generations[0].rebinds=[{pid:1,started:"x",comm:"claude",bound_at:"",replaced_at:""}]')"
ck "successor が整数でない" "1" "$(bad '.generations[0].successor=1.5')"
# #710: 退任の申告の型（受入 A8）。正しい形は、いまの generation にも退任した generation にも置ける
DECL='{declared_at:"2026-12-09T00:00:00Z",expires_at:"2026-12-09T02:00:00Z",pid:1,started:"x",handoff:"/w/.oe/handoff.md"}'
ck "退任の申告: 正しい形なら通る" "0" "$(bad ".generations[-1].retire_declaration=$DECL")"
ck "退任の申告: 退任した generation に置いても通る" "0" "$(bad ".generations[0].retire_declaration=$DECL")"
ck "退任の申告: 知らない項目" "1" "$(bad ".generations[-1].retire_declaration=($DECL + {extra:1})")"
ck "退任の申告: handoff が相対パス" "1" "$(bad ".generations[-1].retire_declaration=($DECL + {handoff:\"w/handoff.md\"})")"
ck "退任の申告: declared_at が UTC の形でない" "1" "$(bad ".generations[-1].retire_declaration=($DECL + {declared_at:\"2026-12-09T09:00:00+09:00\"})")"
ck "退任の申告: expires_at が無い" "1" "$(bad ".generations[-1].retire_declaration=($DECL | del(.expires_at))")"
ck "退任の申告: pid が整数でない" "1" "$(bad ".generations[-1].retire_declaration=($DECL + {pid:1.5})")"
ck "退任の申告: オブジェクトでない" "1" "$(bad '.generations[-1].retire_declaration="x"')"
# #495: 引き継いだ申告の節の指紋
ck "申告の節の指紋: 64桁の16進なら通る" "0" "$(bad ".generations[-1].inherited_claim_sha256=\"$SHA_A\"")"
ck "申告の節の指紋: 退任した generation に置いても通る" "0" "$(bad ".generations[0].inherited_claim_sha256=\"$SHA_A\"")"
ck "申告の節の指紋: 空（引き継いだ節か分からない）なら通る" "0" "$(bad '.generations[-1].inherited_claim_sha256=""')"
ck "申告の節の指紋: 短い" "1" "$(bad '.generations[-1].inherited_claim_sha256="abc"')"
ck "申告の節の指紋: 大文字" "1" "$(bad ".generations[-1].inherited_claim_sha256=(\"$SHA_A\" | ascii_upcase)")"
ck "申告の節の指紋: 末尾に改行" "1" "$(bad ".generations[-1].inherited_claim_sha256=(\"$SHA_A\" + \"\\n\")")"
ck "申告の節の指紋: 文字列でない" "1" "$(bad '.generations[-1].inherited_claim_sha256=1')"

echo "=== (9b) #562: 許す名前の集合（claude・codex）と agent の項目 ==="
ck "binding のコマンドが codex なら通る" "0" "$(bad '.generations[-1].binding.comm="codex"')"
ck "binding のコマンドが codexd（部分一致）は落ちる" "1" "$(bad '.generations[-1].binding.comm="codexd"')"
ck "rebinds のコマンドが codex なら通る" "0" "$(bad '.generations[0].rebinds=[{pid:1,started:"x",comm:"codex",bound_at:"",replaced_at:""}]')"
ck "agent: codex は通る" "0" "$(bad '.agent="codex"')"
ck "agent: claude は通る" "0" "$(bad '.agent="claude"')"
ck "agent: cursor は落ちる" "1" "$(bad '.agent="cursor"')"
L9="$(oe_lease_create delegation '#562' /ws "" 1 codex)"
ck "create に agent を渡すと記録に入る" "codex" "$(jq -r '.agent' "$OE_LEASE_DIR/$L9.json")"
ck "create は agent の値を検査する" "2" "$(rc_of oe_lease_create delegation x /ws "" 1 cursor)"
L10="$(oe_lease_create delegation '#562b' /ws "" 1)"
ck "agent を渡さなければ項目ごと無い（読む側は claude と読む）" "null" "$(jq -r '.agent' "$OE_LEASE_DIR/$L10.json")"
ck "bind: comm が codex なら書ける" "0" "$(rc_of oe_lease_bind "$L9" 0 777 "Thu Nov 13 03:00:00 2026" codex)"
ck "bind: comm が bash なら rc 6" "6" "$(rc_of oe_lease_bind "$L10" 0 778 "Thu Nov 13 03:00:00 2026" bash)"
ck "bind: comm が codexd（部分一致）なら rc 6" "6" "$(rc_of oe_lease_bind "$L10" 0 778 "Thu Nov 13 03:00:00 2026" codexd)"
ck "bind: comm が絶対パスの codex なら basename で通る" "0" "$(rc_of oe_lease_bind "$L10" 0 778 "Thu Nov 13 03:00:00 2026" /opt/homebrew/bin/codex)"
ck "bind: 記録に残る comm は basename（Copilot の指摘）" "codex" "$(jq -r '.generations[-1].binding.comm' "$OE_LEASE_DIR/$L10.json")"
ck "絶対パスで bind した記録も検査を通る" "0" "$(rc_of "$VALIDATE" "$OE_LEASE_DIR/$L10.json")"
ck "codex の binding の記録が検査を通る" "0" "$(rc_of "$VALIDATE" "$OE_LEASE_DIR/$L9.json")"
# 拍動の床（lease_id の名前の sidecar）は、開いた lease のものなら古くても gc で残す
jq -cn '{ts:1, context_pct:0, pane:"%9", server_pid:"900", lease_id:"'"$L9"'", generation:1}' > "$OE_HEARTBEAT_DIR/$L9.json"
jq -cn '{ts:1, context_pct:0, pane:"%8", server_pid:"900"}' > "$OE_HEARTBEAT_DIR/stale-floor.json"
oe_lease_gc 1 >/dev/null 2>&1
ck "開いた lease の床は古くても残す" "1" "$([ -f "$OE_HEARTBEAT_DIR/$L9.json" ] && echo 1 || echo 0)"
ck "どの lease にも当たらない古い sidecar は消える" "0" "$([ -f "$OE_HEARTBEAT_DIR/stale-floor.json" ] && echo 1 || echo 0)"
ck "ファイルが無ければ exit 2" "2" "$(rc_of "$VALIDATE" "$_TMP_DIR/none.json")"

echo "=== (9c) #671: 統括の名前（supervisor_name） ==="
S5='Fri Dec  4 05:00:00 2026'
printf '%s\n' "501|$S5|claude|ttys011|501" "502|$S5|claude|ttys012|502" "503|$S5|claude|ttys013|503" \
  "504|$S5|claude|ttys014|504" "505|$S5|claude|ttys015|505" >> "$PS_TABLE"
WSA="$_TMP_DIR/ws-a"; WSB="$_TMP_DIR/ws-b"; mkdir -p "$WSA" "$WSB"
# 名前の無い統括を先に作る（#727 から、名前のある統括がいるワークスペースには名前の無い統括の lease を作れない）
LN0="$(oe_lease_create supervisor cockpit "$WSA" "" 1)"
LN1="$(oe_lease_create supervisor cockpit "$WSA" "" 1 "" alpha)"
ck "create に名前を渡すと記録に入る" "alpha" "$(jq -r '.supervisor_name' "$OE_LEASE_DIR/$LN1.json")"
ck "名前のある lease の label は cockpit のまま" "cockpit" "$(jq -r '.label' "$OE_LEASE_DIR/$LN1.json")"
ck "名前のある lease の記録は検査を通る" "0" "$(rc_of "$VALIDATE" "$OE_LEASE_DIR/$LN1.json")"
ck "名前を渡さなければ項目ごと無い（名前の無い統括）" "null" "$(jq -r '.supervisor_name' "$OE_LEASE_DIR/$LN0.json")"
ck "create は名前の形を検査する（大文字）" "2" "$(rc_of oe_lease_create supervisor cockpit "$WSA" "" 1 "" Alpha)"
ck "create は委譲の lease に名前を付けない" "2" "$(rc_of oe_lease_create delegation '#9' "$WSA" "" 1 "" alpha)"
G2="$OE_LEASE_DIR/$LN1.json"
bad2() { jq "$1" "$G2" > "$_TMP_DIR/bad2.json"; rc_of "$VALIDATE" "$_TMP_DIR/bad2.json"; }
ck "検査: 名前の形が違えば落ちる" "1" "$(bad2 '.supervisor_name="a_b"')"
ck "検査: 委譲の lease に名前があれば落ちる" "1" "$(bad2 '.kind="delegation"')"
ck "検査: 名前が文字列でなければ落ちる" "1" "$(bad2 '.supervisor_name=1')"
ck "検査: 末尾に改行のある名前は落ちる（実装SO の指摘）" "1" "$(bad2 '.supervisor_name="beta\n"')"
ck "検査: 予約された名前 cockpit は落ちる" "1" "$(bad2 '.supervisor_name="cockpit"')"
ck "検査: 予約された名前 i<数字> は落ちる" "1" "$(bad2 '.supervisor_name="i900"')"
oe_lease_bind "$LN1" 0 501 "$S5" claude >/dev/null 2>&1 || true
oe_lease_register_session "$LN1" sid-alpha 501 "$S5" >/dev/null 2>&1 || true
ck "whoami は統括の名前を出す" "alpha" "$(CLAUDE_CODE_SESSION_ID=sid-alpha oe_lease_whoami | jq -r '.supervisor_name')"
ck "whoami: 名前の無い lease は空の文字列" "" "$(CLAUDE_CODE_SESSION_ID=sid-root oe_lease_whoami | jq -r '.supervisor_name')"
ck "名前の確認: 同じワークスペースの開いた lease と重なれば rc 11" "11" "$(rc_of oe_lease_name_check "$WSA" alpha)"
ck "名前の確認: 別のワークスペースなら使える" "0" "$(rc_of oe_lease_name_check "$WSB" alpha)"
ck "名前の確認: 名前の形が違えば rc 2" "2" "$(rc_of oe_lease_name_check "$WSA" cockpit)"
mkdir -p "$WSB/.oe/supervisors/delta"
ck "名前の確認: フォルダが残っている名前は予約として rc 11" "11" "$(rc_of oe_lease_name_check "$WSB" delta)"
ck "名前のある統括がいるワークスペース（lease）" "0" "$(rc_of oe_lease_named_in_workspace "$WSA")"
ck "名前のある統括がいるワークスペース（フォルダ）" "0" "$(rc_of oe_lease_named_in_workspace "$WSB")"
WSC="$_TMP_DIR/ws-c"; mkdir -p "$WSC"
ck "名前のある統括がいないワークスペース" "1" "$(rc_of oe_lease_named_in_workspace "$WSC")"
oe_lease_close "$LN0" >/dev/null 2>&1 || true

nlease() { local f n=0; for f in "$OE_LEASE_DIR"/*.json; do jq -e --arg n "$1" '.state=="open" and (.supervisor_name // "")==$n' "$f" >/dev/null 2>&1 && n=$((n+1)); done; printf '%s' "$n"; }
outb="$(CLAUDE_PID=502 CLAUDE_CODE_SESSION_ID=sid-beta "$OE_LEASE_BIN" create --root --label cockpit -w "$WSC" --name beta)"
ck "create --root --name は名前つきの lease を作る" "beta" "$(oe_lease_get "$outb" | jq -r '.supervisor_name')"
ck "create --root --name は自分を binding に書く" "502" "$(oe_lease_get "$outb" | jq -r '.generations[0].binding.pid')"
ck "同じワークスペースの同じ名前は exit 11" "11" "$(CLAUDE_PID=503 CLAUDE_CODE_SESSION_ID=sid-beta2 rc_of "$OE_LEASE_BIN" create --root --label cockpit -w "$WSC" --name beta)"
ck "断ったときは lease を作らない" "1" "$(nlease beta)"
ck "同じ session_id でもう一度実行すると、いまと同じく exit 8（名前を見る前に止まる）" "8" "$(CLAUDE_PID=502 CLAUDE_CODE_SESSION_ID=sid-beta rc_of "$OE_LEASE_BIN" create --root --label cockpit -w "$WSC" --name beta)"
# 同じプロセスが別の session_id で実行する（自分のプロセスを binding に持つ lease を使う経路）
ck "同じプロセスが違う名前で実行すると exit 11（付け替えない）" "11" "$(CLAUDE_PID=502 CLAUDE_CODE_SESSION_ID=sid-beta-r rc_of "$OE_LEASE_BIN" create --root --label cockpit -w "$WSC" --name other)"
ck "同じプロセスが同じ名前で実行すると同じ lease（冪等）" "$outb" "$(CLAUDE_PID=502 CLAUDE_CODE_SESSION_ID=sid-beta-r "$OE_LEASE_BIN" create --root --label cockpit -w "$WSC" --name beta)"
ck "付け替えを断ったあとも名前は元のまま" "beta" "$(oe_lease_get "$outb" | jq -r '.supervisor_name')"
ck "--name は --root が無ければ exit 2" "2" "$(rc_of "$OE_LEASE_BIN" create --label '#9' --name beta)"
ck "--name の形が違えば exit 2" "2" "$(CLAUDE_PID=503 CLAUDE_CODE_SESSION_ID=sid-x rc_of "$OE_LEASE_BIN" create --root --label cockpit -w "$WSC" --name i900)"
ck "予約されたフォルダの名前は exit 11" "11" "$(CLAUDE_PID=503 CLAUDE_CODE_SESSION_ID=sid-x rc_of "$OE_LEASE_BIN" create --root --label cockpit -w "$WSB" --name delta)"
# 自分を binding に書けなかったら、作った名前つきの lease を閉じる（作りかけの lease が名前を使えなくしない・実装SO の指摘）
ck "claude でないプロセスの名前つきの作成は失敗する" "6" "$(CLAUDE_PID=401 CLAUDE_CODE_SESSION_ID=sid-eps rc_of "$OE_LEASE_BIN" create --root --label cockpit -w "$WSC" --name eps)"
ck "失敗したときは名前つきの開いた lease を残さない" "0" "$(nlease eps)"
ck "同じ名前でやり直せる" "eps" "$(oe_lease_get "$(CLAUDE_PID=503 CLAUDE_CODE_SESSION_ID=sid-eps2 "$OE_LEASE_BIN" create --root --label cockpit -w "$WSC" --name eps)" | jq -r '.supervisor_name')"
# 2つのプロセスが同時に同じ名前で作っても、通るのは1つだけ（名前の確認と作成を共通のロックで囲む）
WSD="$_TMP_DIR/ws-d"; mkdir -p "$WSD"
( CLAUDE_PID=504 CLAUDE_CODE_SESSION_ID=sid-g1 OE_LEASE_LOCK_RETRY=100 "$OE_LEASE_BIN" create --root --label cockpit -w "$WSD" --name gamma >/dev/null 2>&1; echo "$?" > "$_TMP_DIR/g1.rc" ) &
( CLAUDE_PID=505 CLAUDE_CODE_SESSION_ID=sid-g2 OE_LEASE_LOCK_RETRY=100 "$OE_LEASE_BIN" create --root --label cockpit -w "$WSD" --name gamma >/dev/null 2>&1; echo "$?" > "$_TMP_DIR/g2.rc" ) &
wait
ck "同時に同じ名前を作っても、開いた lease は1本" "1" "$(nlease gamma)"
ck "同時の2つのうち、成功は1つ" "1" "$(cat "$_TMP_DIR/g1.rc" "$_TMP_DIR/g2.rc" | grep -c '^0$' | tr -d ' ')"
ck "名前のロックは残らない" "0" "$([ -d "$OE_LEASE_DIR/.names.lock" ] && echo 1 || echo 0)"

echo "=== (9d) #727: 統括の名前の付け替えの部品 ==="
S6='Thu Dec 10 06:00:00 2026'
printf '%s\n' "601|$S6|claude|ttys021|601" "602|$S6|claude|ttys022|602" "603|$S6|claude|ttys023|603" "604|$S6|claude|ttys024|604" >> "$PS_TABLE"
WSR="$_TMP_DIR/ws-r"; mkdir -p "$WSR/.oe"
RU="$(oe_lease_create supervisor cockpit "$WSR" "" 3)"; oe_lease_bind "$RU" 0 601 "$S6" claude
# 同じワークスペースの2本目の名前の無い統括は、RU に名前を付ける前に作る（I1-2 で、名前のある統括がいるワークスペースには
# 名前の無い統括の lease を作れなくなるため）
OX="$(oe_lease_create supervisor cockpit "$WSR" "" 1)"; oe_lease_bind "$OX" 0 603 "$S6" claude
RUF="$OE_LEASE_DIR/$RU.json"
E="$(oe_lease_epoch "$RU")"
cp "$RUF" "$_TMP_DIR/ru.before"
ck "書き換え: epoch が覚えたものと違えば 3" "3" "$(rc_of oe_lease_set_supervisor_name "$RU" $((E + 5)) 3 "" alpha 601 "$S6")"
ck "書き換え: generation が覚えたものと違えば 3" "3" "$(rc_of oe_lease_set_supervisor_name "$RU" "$E" 2 "" alpha 601 "$S6")"
ck "書き換え: 名前が元の名前のままでなければ 3" "3" "$(rc_of oe_lease_set_supervisor_name "$RU" "$E" 3 beta alpha 601 "$S6")"
ck "書き換え: binding 本人でなければ 5" "5" "$(rc_of oe_lease_set_supervisor_name "$RU" "$E" 3 "" alpha 602 "$S6")"
ck "書き換え: 新しい名前の形が違えば 2" "2" "$(rc_of oe_lease_set_supervisor_name "$RU" "$E" 3 "" Alpha 601 "$S6")"
ck "書き換え: 予約された名前は 2" "2" "$(rc_of oe_lease_set_supervisor_name "$RU" "$E" 3 "" cockpit 601 "$S6")"
RD="$(oe_lease_create delegation '#727' "$WSR" "")"; oe_lease_bind "$RD" 0 601 "$S6" claude
ck "書き換え: 委譲の lease は 2" "2" "$(rc_of oe_lease_set_supervisor_name "$RD" 1 1 "" alpha 601 "$S6")"
oe_lease_close "$RD"
RHO="$WSR/.oe/handoff.md"; : > "$RHO"
oe_lease_declare_retire "$RU" 601 "$S6" "$RHO"
cp "$RUF" "$_TMP_DIR/ru.decl"
ck "書き換え: 有効な退任の申告があれば 12（交代の途中）" "12" "$(rc_of oe_lease_set_supervisor_name "$RU" "$E" 3 "" alpha 601 "$S6")"
ck "断ったときは記録を1バイトも書き換えない" "0" "$(rc_of cmp -s "$_TMP_DIR/ru.decl" "$RUF")"
oe_lease_clear_retire "$RU" 601 "$S6"
ck "申告を消したあとも epoch は同じ" "$E" "$(oe_lease_epoch "$RU")"
# ほかの書き手が mv を起こした直後に落ち、一時ファイルが残っている形（設計SO の6回目の指摘）
jq -c '.supervisor_name = "stale"' "$RUF" > "$RUF.tmp.99999"
ck "書き換えられる" "0" "$(rc_of oe_lease_set_supervisor_name "$RU" "$E" 3 "" alpha 601 "$S6")"
ck "名前が新しくなる" "alpha" "$(jq -r '.supervisor_name' "$RUF")"
ck "epoch が1つ増える" "$((E + 1))" "$(oe_lease_epoch "$RU")"
ck "ロックを取ったあと、読む前に、残った一時ファイルを消す" "no" "$([ -e "$RUF.tmp.99999" ] && echo yes || echo no)"
ck "消したあとで残った mv が動いても失敗し、名前を元に戻さない" "1:alpha" "$(r=0; mv "$RUF.tmp.99999" "$RUF" 2>/dev/null || r=1; printf '%s:%s' "$r" "$(jq -r '.supervisor_name' "$RUF")")"
ck "名前を書き換えた記録も検査を通る" "0" "$(rc_of "$VALIDATE" "$RUF")"
ck "名前のある統括から別の名前へも書き換えられる" "0" "$(rc_of oe_lease_set_supervisor_name "$RU" "$((E + 1))" 3 alpha alpha2 601 "$S6")"
ck "元と新しい名前が同じなら 2" "2" "$(rc_of oe_lease_set_supervisor_name "$RU" "$((E + 2))" 3 alpha2 alpha2 601 "$S6")"

echo "  -- 付け替えが走っているあいだの lease の書き込み（記録の横のロック） --"
JL="$(oe_supervisor_rename_journal path "$WSR" "$RU")"
# 持ち主は最後に exec sleep で自分を sleep に替える。bash 3.2 は -c の最後のコマンドを exec しないので、exec が無いと
# 持ち主の bash を殺しても子の sleep が fd を持ったまま残り、ロックが外れない（bash 5 は exec するので気付かない）。
bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_hold "$2" "$3" 0 || exit 9; : > "$4"; exec sleep 30' _ "$PROJECT_DIR" "$WSR" "$RU" "$_TMP_DIR/hold.ready" &
HOLD=$!
for _ in $(seq 1 50); do [ -e "$_TMP_DIR/hold.ready" ] && break; sleep 0.1; done
ck "記録が無ければ、記録の横のロックを持つプロセスがいても書ける" "0" "$(rc_of oe_lease_register_session "$RU" sid-r1 601 "$S6")"
printf '{"nonce":"x","phase":"copying","old_name":"alpha2","new_name":"alpha3"}\n' > "$JL"
cp "$RUF" "$_TMP_DIR/ru.run"
ER="$(oe_lease_epoch "$RU")"
ck "付け替えが走っていれば bind は 13" "13" "$(rc_of oe_lease_bind "$RU" "$ER" 602 "$S6" claude)"
ck "付け替えが走っていれば session の登録は 13" "13" "$(rc_of oe_lease_register_session "$RU" sid-r2 601 "$S6")"
ck "付け替えが走っていれば claim は 13" "13" "$(rc_of oe_lease_claim "$RU" "$ER" 601 "$S6" claude sid-r3)"
ck "付け替えが走っていれば advance（recover）は 13" "13" "$(rc_of oe_lease_advance "$RU" "$ER" recover 602 "$S6" claude)"
ck "付け替えが走っていれば退任の申告は 13" "13" "$(rc_of oe_lease_declare_retire "$RU" 601 "$S6" "$RHO")"
ck "付け替えが走っていれば申告を消すのも 13" "13" "$(rc_of oe_lease_clear_retire "$RU" 601 "$S6")"
ck "付け替えが走っていれば申告の節の指紋を控えるのも 13" "13" "$(rc_of oe_lease_note_inherited_claim "$RU" 601 "$S6" "$SHA_A")"
ck "付け替えが走っていれば親の書き換えは 13" "13" "$(rc_of oe_lease_set_parent "$RU" "$ER" "")"
ck "付け替えが走っていれば閉じるのも 13" "13" "$(rc_of oe_lease_close "$RU")"
ck "13 のときは記録を1バイトも書き換えない" "0" "$(rc_of cmp -s "$_TMP_DIR/ru.run" "$RUF")"
kill "$HOLD" 2>/dev/null || true; wait "$HOLD" 2>/dev/null || true
ck "付け替えのプロセスが死んでいれば、記録があっても lib は書く（再実行は verb が扱う）" "0" "$(rc_of oe_lease_register_session "$RU" sid-r4 601 "$S6")"
oe_rename_jlock_hold "$WSR" "$RU" 0
bash -c '. "$1/lib/supervisor-dir.sh"; sleep 0' _ "$PROJECT_DIR"
ck "このシェルが記録の横のロックを持っていれば、自分に阻まれない" "0" "$(rc_of oe_lease_set_parent "$RU" "$(oe_lease_epoch "$RU")" "")"
oe_rename_jlock_release
printf '{"nonce":"y","phase":"copying"}\n' > "$(oe_supervisor_rename_journal path "$WSR" "$OX")"
bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_hold "$2" "$3" 0 || exit 9; : > "$4"; exec sleep 30' _ "$PROJECT_DIR" "$WSR" "$OX" "$_TMP_DIR/hold2.ready" &
HOLD2=$!
for _ in $(seq 1 50); do [ -e "$_TMP_DIR/hold2.ready" ] && break; sleep 0.1; done
oe_rename_jlock_hold "$WSR" "$RU" 0
ck "自分の lease の印を持っていても、別の lease の記録の横のロックはふつうに試す（13）" "13" "$(rc_of oe_lease_close "$OX")"
oe_rename_jlock_release
kill "$HOLD2" 2>/dev/null || true; wait "$HOLD2" 2>/dev/null || true
rm -f "$JL" "$(oe_supervisor_rename_journal path "$WSR" "$OX")"; oe_lease_close "$OX"

echo "  -- 名前が要るかの判定（DJ-1） --"
WQ="$_TMP_DIR/ws-q"; mkdir -p "$WQ/.oe"
nreq() { local r=0 o; o="$(oe_lease_name_required "$1")" || r=$?; printf '%s:%s' "$r" "$o"; }
ck "誰もいなければ名前は要らない" "1:" "$(nreq "$WQ")"
mkdir -p "$WQ/.oe/supervisors/old"
ck ".oe/supervisors/ が残っているだけでは名前は要らない" "1:" "$(nreq "$WQ")"
QN="$(oe_lease_create supervisor cockpit "$WQ" "" 1 "" qname)"
ck "名前のある開いた統括の lease があれば要る" "0:named qname $QN" "$(nreq "$WQ")"
ck "symlink の別表記のワークスペースでも同じ" "0" "$(ln -s "$WQ" "$_TMP_DIR/ws-q-link"; rc_of oe_lease_name_required "$_TMP_DIR/ws-q-link")"
mkdir -p "$_TMP_DIR/ws-q2"
ck "別のワークスペースには効かない" "1:" "$(nreq "$_TMP_DIR/ws-q2")"
oe_lease_close "$QN"
ck "名前のある lease を閉じれば要らない" "1:" "$(nreq "$WQ")"
QJ="01M9ZZZZZZZZZZZZZZZZZZZZZZ"; QJF="$WQ/.oe/.supervisor-rename-$QJ.json"
printf '{"nonce":"q","phase":"copying","old_name":"","new_name":"q2"}\n' > "$QJF"
ck "名前の無い統括の付け替えの途中（copying）なら要る" "0:renaming $QJ" "$(nreq "$WQ")"
printf '{"nonce":"q","phase":"committed","old_name":"","new_name":"q2"}\n' > "$QJF"
ck "名前の無い統括の付け替えの途中（committed）なら要る" "0:renaming $QJ" "$(nreq "$WQ")"
printf '{"nonce":"q","phase":"closed","old_name":"","new_name":"q2"}\n' > "$QJF"
ck "段が closed の記録では要らない（閉じた印で決まる）" "1:" "$(nreq "$WQ")"
printf '{"nonce":"q","phase":"copying","old_name":"zz","new_name":"q2"}\n' > "$QJF"
ck "名前のある統括の付け替えの記録では要らない" "1:" "$(nreq "$WQ")"
printf 'broken' > "$QJF"
ck "読めない記録は途中と読む" "0:renaming $QJ" "$(nreq "$WQ")"
rm -f "$QJF"; printf '{"new_name":"q2"}\n' > "$WQ/.oe/.renamed-to"
ck "名前の無い置き場を付け替えで閉じたあとは要る" "0:closed" "$(nreq "$WQ")"
# 読む順は、付け替えの記録・名前のある lease・閉じた印（実装SO の1回目の指摘）。付け替えは記録・lease の名前・印の順に状態を
# 進めるので、この順に読めば、読むあいだに付け替えが進んでもどれか1つが見える。記録と印が両方あれば、記録を先に見る。
printf '{"nonce":"q","phase":"copying","old_name":"","new_name":"q2"}\n' > "$QJF"
ck "記録と閉じた印が両方あれば、記録を先に見る" "0:renaming $QJ" "$(nreq "$WQ")"
QN2="$(oe_lease_create supervisor cockpit "$WQ" "" 1 "" qname2)"
rm -f "$QJF"
ck "名前のある lease と閉じた印が両方あれば、lease を先に見る" "0:named qname2 $QN2" "$(nreq "$WQ")"
oe_lease_close "$QN2"
rm -f "$WQ/.oe/.renamed-to"

echo "  -- 名前を確かめたときの文（DJ-5） --"
WN="$_TMP_DIR/ws-n"; mkdir -p "$WN/.oe/supervisors"
printf '{"nonce":"n","phase":"copying","old_name":"","new_name":"nu"}\n' > "$WN/.oe/.supervisor-rename-$QJ.json"
out="$(oe_lease_name_check "$WN" nu 2>&1)" && r=0 || r=$?
ck "付け替えの記録が指す名前は 11" "11" "$r"
ck "付け替えの途中と出し、フォルダを片づける案内を出さない" "1:0" "$(printf '%s' "$out" | grep -c '付け替えの途中'):$(printf '%s' "$out" | grep -c '片づけてから' || true)"
rm -f "$WN/.oe/.supervisor-rename-$QJ.json"
mkdir -p "$WN/.oe/supervisors/old1"; printf '{"new_name":"newer"}\n' > "$WN/.oe/supervisors/old1/.renamed-to"
out="$(oe_lease_name_check "$WN" old1 2>&1)" && r=0 || r=$?
ck "付け替えた統括の古い名前は 11" "11" "$r"
ck "古い名前であることと付け替えた先を出し、片づける案内を出さない" "1:1:0" "$(printf '%s' "$out" | grep -c '古い名前'):$(printf '%s' "$out" | grep -c 'newer'):$(printf '%s' "$out" | grep -c '片づけてから' || true)"
mkdir -p "$WN/.oe/supervisors/plain"
ck "閉じた印の無いフォルダは前の文のまま（片づける案内）" "1" "$(oe_lease_name_check "$WN" plain 2>&1 | grep -c '片づけてから' || true)"

echo "  -- 退任の申告の引き継ぎ文書の置き場（DJ-10） --"
WP="$_TMP_DIR/ws-p"; mkdir -p "$WP/.oe/supervisors/pa" "$WP/.oe/supervisors/pb"
# 名前の無い統括を先に作る（I1-2 の判定のあとも同じ形を作れるように）
PU="$(oe_lease_create supervisor cockpit "$WP" "" 1)"; oe_lease_bind "$PU" 0 603 "$S6" claude
PA="$(oe_lease_create supervisor cockpit "$WP" "" 1 "" pa)"; oe_lease_bind "$PA" 0 602 "$S6" claude
PZ="$(oe_lease_create supervisor cockpit "$WP" "" 1 "" pz)"; oe_lease_bind "$PZ" 0 604 "$S6" claude
decl_rc() { rc_of oe_lease_declare_retire "$1" "$2" "$S6" "$3"; }
ck "自分のフォルダの文書は書ける" "0" "$(decl_rc "$PA" 602 "$WP/.oe/supervisors/pa/handoff.md")"
cp "$OE_LEASE_DIR/$PA.json" "$_TMP_DIR/pa.before"
ck "ほかの統括のフォルダの文書は 14" "14" "$(decl_rc "$PA" 602 "$WP/.oe/supervisors/pb/handoff.md")"
ck "14 のときは記録を1バイトも書き換えない" "0" "$(rc_of cmp -s "$_TMP_DIR/pa.before" "$OE_LEASE_DIR/$PA.json")"
ck "14 のときは理由を出す" "1" "$(oe_lease_declare_retire "$PA" 602 "$S6" "$WP/.oe/supervisors/pb/handoff.md" 2>&1 | grep -c 'フォルダにありますが' || true)"
ck "まだ無いほかの統括のフォルダも 14" "14" "$(decl_rc "$PA" 602 "$WP/.oe/supervisors/pc/handoff.md")"
ck "名前の無い統括が統括のフォルダの文書を指すと 14" "14" "$(decl_rc "$PU" 603 "$WP/.oe/supervisors/pa/handoff.md")"
ck "作業層の外の文書はいまと同じく問わない" "0" "$(decl_rc "$PU" 603 "$WP/notes/h.md")"
ck "名前のある統括の .oe 直下のほかの名前の文書もいまと同じく通る" "0" "$(decl_rc "$PA" 602 "$WP/.oe/ws48.md")"
printf '{"new_name":"pnew","closed":["START-HERE-u.md"]}\n' > "$WP/.oe/.renamed-to"
ck "閉じた置き場の閉じた名前（集合の名前）は 14" "14" "$(decl_rc "$PU" 603 "$WP/.oe/handoff.md")"
ck "閉じた置き場の閉じた名前（一覧の名前）は 14" "14" "$(decl_rc "$PU" 603 "$WP/.oe/START-HERE-u.md")"
ck "閉じた置き場でも、閉じた名前でなければ通る（.oe/ws48.md）" "0" "$(decl_rc "$PU" 603 "$WP/.oe/ws48.md")"
ck "閉じた置き場のときは、新しい置き場を使うように出す" "1" "$(oe_lease_declare_retire "$PU" 603 "$S6" "$WP/.oe/handoff.md" 2>&1 | grep -c '閉じた置き場' || true)"
rm -f "$WP/.oe/.renamed-to"
JX="01M9YYYYYYYYYYYYYYYYYYYYYY"; JXF="$WP/.oe/.supervisor-rename-$JX.json"
printf '{"nonce":"j","phase":"copying","old_name":"","new_name":"pz","files":["notes-u.md"],"board":"/x/START-HERE-u.md"}\n' > "$JXF"
ck "付け替えの途中の元の置き場の、集合の名前は 14" "14" "$(decl_rc "$PU" 603 "$WP/.oe/handoff.md")"
ck "付け替えの途中の元の置き場の、記録の一覧の名前は 14（記録を置いたあとに作られた文書も含む）" "14" "$(decl_rc "$PU" 603 "$WP/.oe/notes-u.md")"
ck "付け替えの途中の元の置き場の、席の宣言の名前は 14" "14" "$(decl_rc "$PU" 603 "$WP/.oe/START-HERE-u.md")"
ck "別の綴りでも同じ文書と読む" "14" "$(decl_rc "$PU" 603 "$WP/.oe/HANDOFF.MD")"
ck "付け替えの途中でも、集合と一覧に当たらない名前は通る" "0" "$(decl_rc "$PU" 603 "$WP/.oe/ws48.md")"
ck "付け替えの途中の新しい置き場（まだ無い）の文書も 14" "14" "$(decl_rc "$PZ" 604 "$WP/.oe/supervisors/pz/handoff.md")"
ck "記録は、申告する lease のワークスペースでなく、文書のパスから決めた作業層で探す" "14" "$(decl_rc "$RU" 601 "$WP/.oe/handoff.md")"
ck "付け替えの途中のときは理由を出す" "1" "$(oe_lease_declare_retire "$PU" 603 "$S6" "$WP/.oe/handoff.md" 2>&1 | grep -c '付け替え（名前なし→pz）の途中' || true)"
printf '{"nonce":"j","phase":"closed","old_name":"","new_name":"pz","files":["notes-u.md"]}\n' > "$JXF"
ck "段が closed の記録では止めない" "0" "$(decl_rc "$PU" 603 "$WP/.oe/handoff.md")"
printf 'broken' > "$JXF"
ck "読めない記録があれば 14（確かめられない）" "14" "$(decl_rc "$PU" 603 "$WP/.oe/handoff.md")"
rm -f "$JXF"
ck "記録を消せば通る" "0" "$(decl_rc "$PU" 603 "$WP/.oe/handoff.md")"
for l in "$PA" "$PU" "$PZ"; do oe_lease_close "$l" >/dev/null 2>&1 || true; done

echo "=== (9e) #727: 名前が要るワークスペースでは名前の無い統括の lease を作らない ==="
S7='Thu Dec 10 07:00:00 2026'
printf '%s\n' "701|$S7|claude|ttys031|701" "702|$S7|claude|ttys032|702" "703|$S7|claude|ttys033|703" "704|$S7|bash|ttys034|704" >> "$PS_TABLE"
nfiles() { find "$OE_LEASE_DIR" -maxdepth 1 -name '*.json' | grep -c . || true; }
# 開いた名前の無い統括の lease の数（ワークスペースは実のパスどうしで比べる。lease には渡された表記のまま入るため）
nopen_unnamed() { local f n=0 w lw; w="$(cd -P "$1" && pwd -P)"; for f in "$OE_LEASE_DIR"/*.json; do
  lw="$(jq -r 'select(.state=="open" and .kind=="supervisor" and (.supervisor_name // "")=="") | .workspace' "$f" 2>/dev/null)" || continue
  [ -n "$lw" ] && [ "$(cd -P "$lw" 2>/dev/null && pwd -P)" = "$w" ] && n=$((n+1)); done; printf '%s' "$n"; }
WE="$_TMP_DIR/ws-e"; mkdir -p "$WE/.oe"; WE="$(cd -P "$WE" && pwd -P)"
EN="$(oe_lease_create supervisor cockpit "$WE" "" 1 "" ena)"
ck "前置き: 名前のある統括の lease を作った" "ena" "$(jq -r '.supervisor_name' "$OE_LEASE_DIR/$EN.json")"
n0="$(nfiles)"
out="$(oe_lease_create supervisor cockpit "$WE" "" 1 2>&1)" && r=0 || r=$?
ck "lib: 名前のある統括がいるワークスペースでは名前の無い統括の lease を作らない（rc 11）" "11" "$r"
ck "lib: 断ったときは lease を作らない" "$n0" "$(nfiles)"
ck "lib: 理由に名前のある統括の名前を出す" "1" "$(printf '%s' "$out" | grep -c '名前のある統括「ena」' || true)"
ck "lib: 交代の後継には take を先に案内する" "1" "$(printf '%s' "$out" | grep -c 'oe handoff take' || true)"
ck "lib: 名前を付けるには oe register rename を案内する" "1" "$(printf '%s' "$out" | grep -c 'oe register rename --name' || true)"
ck "lib: 委譲の lease は作れる" "0" "$(rc_of oe_lease_create delegation '#9' "$WE" "" 1)"
ck "lib: 名前のある統括の lease は作れる" "0" "$(rc_of oe_lease_create supervisor cockpit "$WE" "" 1 "" enb)"
WN2="$_TMP_DIR/ws-n2"; mkdir -p "$WN2/.oe"
ck "lib: 名前が要らないワークスペースでは、いままでどおり作れる" "0" "$(rc_of oe_lease_create supervisor cockpit "$WN2" "" 1)"
WC2="$_TMP_DIR/ws-c2"; mkdir -p "$WC2/.oe"; printf '{"new_name":"x"}\n' > "$WC2/.oe/.renamed-to"
ck "lib: 名前の無い置き場を付け替えで閉じたワークスペースでも作らない" "11" "$(rc_of oe_lease_create supervisor cockpit "$WC2" "" 1)"
WG2="$_TMP_DIR/ws-g2"; mkdir -p "$WG2/.oe"
printf '{"nonce":"g","phase":"copying","old_name":"","new_name":"x"}\n' > "$WG2/.oe/.supervisor-rename-01M9XXXXXXXXXXXXXXXXXXXXXX.json"
ck "lib: 名前の無い統括の付け替えの途中のワークスペースでも作らない" "11" "$(rc_of oe_lease_create supervisor cockpit "$WG2" "" 1)"
echo "  -- oe-lease create --"
n0="$(nfiles)"
out="$(CLAUDE_PID=701 CLAUDE_CODE_SESSION_ID=sid-e1 "$OE_LEASE_BIN" create --root --label cockpit -w "$WE" 2>&1)" && r=0 || r=$?
ck "create --root: 名前が無ければ exit 11" "11" "$r"
ck "create --root: 断ったときは lease を作らない" "$n0" "$(nfiles)"
ck "create --root: 目的ごとに実行するコマンドを出す" "3" "$(printf '%s' "$out" | grep -c '^  - ' || true)"
out="$("$OE_LEASE_BIN" create --kind supervisor --label cockpit -w "$WE" 2>&1)" && r=0 || r=$?
ck "create --kind supervisor: 名前が要るワークスペースでは exit 11" "11" "$r"
ck "create --kind supervisor: --root --name を案内する" "1" "$(printf '%s' "$out" | grep -c 'oe lease create --root --label cockpit --name' || true)"
ck "create --kind delegation は変わらない" "0" "$(rc_of "$OE_LEASE_BIN" create --label '#10' -w "$WE")"
ck "create --root --name は作れる" "enc" "$(oe_lease_get "$(CLAUDE_PID=702 CLAUDE_CODE_SESSION_ID=sid-e2 "$OE_LEASE_BIN" create --root --label cockpit -w "$WE" --name enc)" | jq -r '.supervisor_name')"
WN3="$_TMP_DIR/ws-n3"; mkdir -p "$WN3/.oe"
mkdir "$OE_LEASE_DIR/.names.lock"; printf '%s' "$$" > "$OE_LEASE_DIR/.names.lock/pid"
out="$(OE_LEASE_LOCK_RETRY=2 CLAUDE_PID=703 CLAUDE_CODE_SESSION_ID=sid-e3 "$OE_LEASE_BIN" create --root --label cockpit -w "$WN3" 2>&1)" && r=0 || r=$?
ck "create --root: 名前の無い統括でも、名前のロックが取れなければ exit 4" "4" "$r"
ck "create --root: ロックが取れなければ、もう一度実行するように出す" "1" "$(printf '%s' "$out" | grep -c 'もう一度実行して' || true)"
ck "create --root: ロックが取れなければ lease を作らない" "0" "$(nopen_unnamed "$WN3")"
ck "create --kind supervisor も名前のロックを取る（取れなければ exit 4）" "4" "$(OE_LEASE_LOCK_RETRY=2 rc_of "$OE_LEASE_BIN" create --kind supervisor --label cockpit -w "$WN3")"
ck "委譲の lease の作成は名前のロックを取らない" "0" "$(OE_LEASE_LOCK_RETRY=2 rc_of "$OE_LEASE_BIN" create --label '#11' -w "$WN3")"
rm -rf "$OE_LEASE_DIR/.names.lock"
ck "create --root: 名前が要らないワークスペースではいままでどおり作れる" "1" "$(CLAUDE_PID=703 CLAUDE_CODE_SESSION_ID=sid-e3 "$OE_LEASE_BIN" create --root --label cockpit -w "$WN3" >/dev/null 2>&1; nopen_unnamed "$WN3")"
WN4="$_TMP_DIR/ws-n4"; mkdir -p "$WN4/.oe"
ck "前置き: 数え方の陽性対照（名前の無い lease を1本作ると1）" "1" "$(L4="$(oe_lease_create supervisor cockpit "$WN4" "" 1)"; n="$(nopen_unnamed "$WN4")"; oe_lease_close "$L4"; printf '%s' "$n")"
ck "create --root: 自分を binding に書けなければ失敗する（claude でない）" "6" "$(CLAUDE_PID=704 CLAUDE_CODE_SESSION_ID=sid-e4 rc_of "$OE_LEASE_BIN" create --root --label cockpit -w "$WN4")"
ck "create --root: 書けなかった名前の無い lease も、開いたまま残さない" "0" "$(nopen_unnamed "$WN4")"
ck "create --root: 作ってから閉じた（陽性対照の1本と合わせて閉じた lease が2本）" "2" "$(w="$(cd -P "$WN4" && pwd -P)"; for f in "$OE_LEASE_DIR"/*.json; do lw="$(jq -r 'select(.state=="closed" and .kind=="supervisor") | .workspace' "$f")"; [ -n "$lw" ] && [ "$(cd -P "$lw" && pwd -P)" = "$w" ] && echo x; done | grep -c . || true)"
ck "名前のロックは残らない" "0" "$([ -d "$OE_LEASE_DIR/.names.lock" ] && echo 1 || echo 0)"

echo "=== (9f) #727 I1-3: oe-lease close は、付け替えが走っているか途中で止まっている統括の lease を閉じない ==="
WF="$_TMP_DIR/ws-f"; mkdir -p "$WF/.oe"
nf() { oe_lease_create supervisor cockpit "$WF" "" 1 "" "$1"; }
fstate() { jq -r '.state' "$OE_LEASE_DIR/$1.json"; }
fjp() { oe_supervisor_rename_journal path "$WF" "$1"; }
fj() { # <lease_id> <段> — 付け替えの記録を lib の関数で置く（前の記録は消す）
  rm -f "$(fjp "$1")"
  oe_supervisor_rename_journal create "$WF" "$1" "$(jq -cn --arg l "$1" --arg p "$2" \
    '{lease_id:$l, generation:1, nonce:"nf", pid:999999, old_name:"fa", new_name:"fb", board:"/w/.oe/supervisors/fa/START-HERE.md", phase:$p}')" >/dev/null; }
fclose() { local o r=0; o="$("$OE_LEASE_BIN" close "$1" 2>&1)" || r=$?; FOUT="$o"; printf '%s:%s' "$r" "$(fstate "$1")"; }
F1="$(nf fa)"
fj "$F1" copying
ck "段 copying の記録があれば exit 13 で閉じない" "13:open" "$(fclose "$F1")"
fclose "$F1" >/dev/null
ckc "途中で止まっていると出す" "$FOUT" "統括の名前の付け替え（fa から fb へ）が途中で止まっています（lease ${F1}・段 copying）"
ckc "閉じていないと出す" "$FOUT" "lease ${F1} を閉じていません"
fj "$F1" committed
ck "段 committed も exit 13 で閉じない" "13:open" "$(fclose "$F1")"
fj "$F1" weird
ck "知らない段も exit 13 で閉じない" "13:open" "$(fclose "$F1")"
printf 'not json' > "$(fjp "$F1")"
ck "読めない記録も exit 13 で閉じない" "13:open" "$(fclose "$F1")"
fj "$F1" closed
bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_hold "$2" "$3" 0 || exit 9; : > "$4"; exec sleep 30' _ "$PROJECT_DIR" "$WF" "$F1" "$_TMP_DIR/hold-f.ready" &
HOLDF=$!
for _ in $(seq 1 50); do [ -e "$_TMP_DIR/hold-f.ready" ] && break; sleep 0.1; done
ck "記録の横のロックをほかが持っていれば、段が closed でも exit 13 で閉じない（走っている）" "13:open" "$(fclose "$F1")"
fclose "$F1" >/dev/null
ckc "走っていると出す" "$FOUT" "統括の名前の付け替えが走っています（lease ${F1}"
kill "$HOLDF" 2>/dev/null || true; wait "$HOLDF" 2>/dev/null || true
ck "段 closed の記録なら閉じる" "0:closed" "$(fclose "$F1")"
ck "閉じたら段 closed の記録を消す" "no" "$([ -e "$(fjp "$F1")" ] && echo yes || echo no)"
ck "記録の横のロックのファイルは消さずに残す" "yes" "$([ -f "$(oe_supervisor_rename_journal lockfile "$WF" "$F1")" ] && echo yes || echo no)"
F2="$(nf fc)"
ck "記録が無ければ、いままでどおり閉じる" "0:closed" "$(fclose "$F2")"
ck "記録が無ければ、記録の横のロックのファイルを作らない" "no" "$([ -e "$(oe_supervisor_rename_journal lockfile "$WF" "$F2")" ] && echo yes || echo no)"
F3="$(nf fd)"; fj "$F3" copying
ck "lib: stopped-rename を付けると、段 copying の記録では閉じない（15）" "15:open" "$(r=0; oe_lease_close "$F3" stopped-rename >/dev/null 2>&1 || r=$?; printf '%s:%s' "$r" "$(fstate "$F3")")"
ck "lib: 付けなければ、いままでどおり閉じる（再実行は verb が扱う）" "0:closed" "$(r=0; oe_lease_close "$F3" >/dev/null 2>&1 || r=$?; printf '%s:%s' "$r" "$(fstate "$F3")")"
rm -f "$(fjp "$F3")"

echo "=== (9g) #449: ID を作れないときは、欠けた ID を返さず、lease も作らない ==="
# date は ID の時刻の部分を作る呼び方だけを落とす（ほかの呼び出しは本物に渡す）。head は落とすと /dev/urandom を読めない形になる。
REAL_DATE="$(command -v date)"; export REAL_DATE
NOID="$_TMP_DIR/noid"; mkdir -p "$NOID/date" "$NOID/date-empty" "$NOID/head"
cat > "$NOID/date/date" <<'EOF'
#!/usr/bin/env bash
case "$*" in *+%Y%m%d%H%M%S*) exit 1 ;; esac
exec "$REAL_DATE" "$@"
EOF
cat > "$NOID/date-empty/date" <<'EOF'
#!/usr/bin/env bash
case "$*" in *+%Y%m%d%H%M%S*) exit 0 ;; esac
exec "$REAL_DATE" "$@"
EOF
printf '%s\n' '#!/usr/bin/env bash' 'exit 1' > "$NOID/head/head"
chmod +x "$NOID"/*/date "$NOID/head/head"
gid="$(oe_generate_session_id)" && r=0 || r=$?
ck "作れたとき: 0 で、26文字の ID" "0 ok" "$r $(_oe_lease_valid_id "$gid" && echo ok || echo ng)"
n0="$(find "$OE_LEASE_DIR" -type f | grep -c . || true)"
# shellcheck disable=SC2030,SC2031  # PATH を差し替えるのは、それぞれの $( ) の中だけでよい
for how in date date-empty head; do
  gid="$(PATH="$NOID/$how:$PATH"; oe_generate_session_id 2>"$_TMP_DIR/gid.err")" && r=0 || r=$?
  ck "$how が使えない: 1 で、stdout は空" "1 []" "$r [$gid]"
  ckc "$how が使えない: 理由を stderr に出す" "$(cat "$_TMP_DIR/gid.err")" "ID を作れませんでした"
  out="$(PATH="$NOID/$how:$PATH"; oe_lease_create delegation '#449' "$_TMP_DIR/ws-449" "" 2>/dev/null)" && r=0 || r=$?
  ck "$how が使えない: oe_lease_create は 2 で、ID を出さない" "2 []" "$r [$out]"
  out="$(PATH="$NOID/$how:$PATH" "$OE_LEASE_BIN" create --kind delegation --label '#449' -w "$_TMP_DIR/ws-449" 2>/dev/null)" && r=0 || r=$?
  ck "$how が使えない: oe-lease create も 2 で、ID を出さない" "2 []" "$r [$out]"
done
# head が使える文字を出してから落ちても、呼ぶ側が pipefail を立てているかによらず失敗にする
mkdir -p "$NOID/head-late"
printf '%s\n' '#!/usr/bin/env bash' 'printf "ABCDEFGHJKMNPQRSTVWXYZ"' 'exit 1' > "$NOID/head-late/head"
chmod +x "$NOID/head-late/head"
# shellcheck disable=SC2030,SC2031  # 同上
gid="$(set +o pipefail; PATH="$NOID/head-late:$PATH"; oe_generate_session_id 2>/dev/null)" && r=0 || r=$?
ck "head が途中で落ちる・呼ぶ側に pipefail が無い: 1 で、stdout は空" "1 []" "$r [$gid]"
ck "lease のファイルは増えていない（名前の欠けたものも含めて）" "$n0" "$(find "$OE_LEASE_DIR" -type f | grep -c . || true)"

echo "=== (10) 本物に届く経路が無い ==="
ck "ps と tmux は偽物だけが呼ばれた（記録がある）" "1" "$([ -s "$CALLS" ] && echo 1 || echo 0)"
in_tmp=0; [ "${OE_LEASE_DIR#"$_TMP_DIR"/}" != "$OE_LEASE_DIR" ] && in_tmp=1
ck "置き場は一時ディレクトリ" "1" "$in_tmp"
if [ -n "$REAL_HOME" ]; then
  ck "本物の置き場は作っていない（このテストの前から無ければ無いまま）" "ok" "$(find "$REAL_HOME/.claude/state/oe-lease" -newer "$START_MARK" 2>/dev/null | grep -c . | sed 's/^0$/ok/')"
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
oe_test_reached_end
[ "$FAIL" -eq 0 ] || exit 1
