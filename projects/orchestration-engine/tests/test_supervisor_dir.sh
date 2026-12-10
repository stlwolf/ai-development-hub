#!/usr/bin/env bash
set -euo pipefail

# test_supervisor_dir.sh — lib/supervisor-dir.sh の検証（#671）
#
# 見るもの:
#   (1) 統括の名前の形（英小文字で始まり英小文字・数字・- の24文字まで・cockpit と i<数字> は断る・改行を通さない）
#   (2) 統括の作業層の置き場（名前が無ければ <workspace>/.oe のまま・名前があれば .oe/supervisors/<名前>）
#   (3) 席の宣言のパスから統括の名前と workspace を決める
#   (4) 席の宣言の置き場と lease の名前の対応（plan の DJ-16）
#   (6) 引き継ぎ文書のパスの正規化（#710。親が無いときと、たどった先に改行があるとき）
#   (7)〜(12) 名前の付け替えの部品（#727）: 移すファイルの集合・置き場の判定（-ef）・付け替えの記録・閉じた印・
#       記録の横のロックと判断ボードの書き込みのロック（flock(2)。持ち主が死ぬと外れる・受け継いだ短い子が終わるまで残る・
#       $(...) の中で取る誤りはロックがすぐ外れる・道具が無いときは「走っている」と言わずに止まる）
#
# (1)〜(6) はファイルを書かない関数で、置き場は一時ディレクトリの文字の上で確かめる。(7) 以降は一時ディレクトリに書く。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=../lib/supervisor-dir.sh
. "$PROJECT_DIR/lib/supervisor-dir.sh"

PASS=0; FAIL=0
ck()  { if [ "$2" = "$3" ]; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1 (want=[$2] got=[$3])"; FAIL=$((FAIL+1)); fi; }
rc_of() { local r=0; "$@" >/dev/null 2>&1 || r=$?; printf '%s' "$r"; }

echo "=== (1) 名前の形 ==="
ck "英小文字だけ" "0" "$(rc_of oe_supervisor_name_valid beta)"
ck "数字と - を含む" "0" "$(rc_of oe_supervisor_name_valid epic-12)"
ck "24文字まで" "0" "$(rc_of oe_supervisor_name_valid abcdefghijklmnopqrstuvwx)"
ck "25文字は断る" "1" "$(rc_of oe_supervisor_name_valid abcdefghijklmnopqrstuvwxy)"
ck "空は断る" "1" "$(rc_of oe_supervisor_name_valid "")"
ck "大文字は断る（大文字と小文字を区別しないファイルシステムで重なる）" "1" "$(rc_of oe_supervisor_name_valid Epic)"
ck "_ は断る（key の区切りに使う）" "1" "$(rc_of oe_supervisor_name_valid epic_12)"
ck "数字で始まる名前は断る" "1" "$(rc_of oe_supervisor_name_valid 12epic)"
ck "- で始まる名前は断る" "1" "$(rc_of oe_supervisor_name_valid -epic)"
ck "空白は断る" "1" "$(rc_of oe_supervisor_name_valid 'epic 12')"
ck "/ は断る" "1" "$(rc_of oe_supervisor_name_valid 'a/b')"
ck "改行を含む名前は断る" "1" "$(rc_of oe_supervisor_name_valid "$(printf 'abc\nxyz')")"
ck "cockpit は断る（名前の無い統括の label と重なる）" "1" "$(rc_of oe_supervisor_name_valid cockpit)"
ck "i と数字だけは断る（子の問いの key の前置きと重なる）" "1" "$(rc_of oe_supervisor_name_valid i900)"
ck "i と数字のあとに文字があれば使える" "0" "$(rc_of oe_supervisor_name_valid i900x)"
ck "断る理由を1行出す" "1" "$(oe_supervisor_name_valid Epic 2>&1 | grep -c .)"

echo "=== (2) 置き場 ==="
ck "名前が無ければ .oe のまま（いまの置き場）" "/w/.oe" "$(oe_supervisor_dir /w)"
ck "空の名前も .oe のまま" "/w/.oe" "$(oe_supervisor_dir /w "")"
ck "workspace の末尾の / は落とす" "/w/.oe" "$(oe_supervisor_dir /w/)"
ck "名前があれば統括ごとのフォルダ" "/w/.oe/supervisors/beta" "$(oe_supervisor_dir /w beta)"
ck "名前の形が違えば rc 2" "2" "$(rc_of oe_supervisor_dir /w Beta)"
ck "workspace が無ければ rc 2" "2" "$(rc_of oe_supervisor_dir "")"

echo "=== (3) 席の宣言のパスから名前と workspace ==="
ck "統括ごとのフォルダの中なら、その名前" "beta" "$(oe_supervisor_name_of_board /w/.oe/supervisors/beta/START-HERE.md)"
ck ".oe 直下なら名前は空" "" "$(oe_supervisor_name_of_board /w/.oe/START-HERE-cockpit-succession.md)"
ck ".oe の外なら名前は空" "" "$(oe_supervisor_name_of_board /w/notes/board.md)"
ck "supervisors の直下のファイルは名前にしない" "" "$(oe_supervisor_name_of_board /w/.oe/supervisors/board.md)"
ck "相対のパスも cwd から決める" "gamma" "$(cd /tmp && oe_supervisor_name_of_board .oe/supervisors/gamma/b.md)"
ck "「..」は畳んでから名前を決める（実装SO の指摘）" "gamma" "$(oe_supervisor_name_of_board /w/.oe/supervisors/beta/../gamma/board.md)"
ck "「.」は畳んでから名前を決める" "beta" "$(oe_supervisor_name_of_board /w/.oe/./supervisors/beta/board.md)"
ck "「..」でフォルダの外に出れば名前は空" "" "$(oe_supervisor_name_of_board /w/.oe/supervisors/beta/../../board.md)"
ck "「..」で別の統括のフォルダを指せば統括の名前の対応も変わる" "1" "$(rc_of oe_supervisor_board_matches /w/.oe/supervisors/beta/../gamma/S.md beta)"
ck "workspace: 「..」を畳む" "/w" "$(oe_supervisor_workspace_of_board /w/x/../.oe/supervisors/beta/S.md)"
ck "workspace: .oe 直下の席の宣言" "/w" "$(oe_supervisor_workspace_of_board /w/.oe/START-HERE.md)"
ck "workspace: 統括ごとのフォルダの席の宣言（親の親ではない）" "/w" "$(oe_supervisor_workspace_of_board /w/.oe/supervisors/beta/START-HERE.md)"
ck "workspace: .oe の外なら rc 1" "1" "$(rc_of oe_supervisor_workspace_of_board /w/notes/board.md)"

echo "=== (4) 席の宣言の置き場と lease の名前の対応 ==="
ck "名前の無い lease と .oe 直下の席の宣言" "0" "$(rc_of oe_supervisor_board_matches /w/.oe/START-HERE.md "")"
ck "名前の無い lease と .oe の外の席の宣言（いまの使い方を変えない）" "0" "$(rc_of oe_supervisor_board_matches /w/notes/board.md "")"
ck "名前のある lease と同じ名前のフォルダの席の宣言" "0" "$(rc_of oe_supervisor_board_matches /w/.oe/supervisors/beta/S.md beta)"
ck "名前の無い lease に、名前のある統括の席の宣言" "1" "$(rc_of oe_supervisor_board_matches /w/.oe/supervisors/beta/S.md "")"
ck "名前のある lease に、.oe 直下の席の宣言" "1" "$(rc_of oe_supervisor_board_matches /w/.oe/START-HERE.md beta)"
ck "名前のある lease に、別の名前のフォルダの席の宣言" "1" "$(rc_of oe_supervisor_board_matches /w/.oe/supervisors/gamma/S.md beta)"
ck "合わないときは理由を1行出す" "1" "$(oe_supervisor_board_matches /w/.oe/START-HERE.md beta 2>&1 | grep -c .)"
ck "席の宣言が空なら rc 2" "2" "$(rc_of oe_supervisor_board_matches "" beta)"

echo "=== (5) symlink を含むパスと、ワークスペースの照合（Copilot の指摘・PR #700） ==="
TD="$(mktemp -d)"; trap 'rm -rf "$TD"' EXIT
mkdir -p "$TD/w/.oe/supervisors/gamma/sub" "$TD/w/.oe/supervisors/beta" "$TD/v/.oe/supervisors/beta"
ln -s ../gamma/sub "$TD/w/.oe/supervisors/beta/link"
ck "symlink をたどってから名前を決める（beta/link/.. は gamma）" "gamma" "$(oe_supervisor_name_of_board "$TD/w/.oe/supervisors/beta/link/../board.md")"
ck "symlink のパスは beta の lease との対応を通さない" "1" "$(rc_of oe_supervisor_board_matches "$TD/w/.oe/supervisors/beta/link/../board.md" beta)"
ck "同じワークスペースの同じ名前なら通る" "0" "$(rc_of oe_supervisor_board_matches "$TD/w/.oe/supervisors/beta/S.md" beta "$TD/w")"
ck "別のワークスペースの同じ名前は通さない" "1" "$(rc_of oe_supervisor_board_matches "$TD/v/.oe/supervisors/beta/S.md" beta "$TD/w")"
ck "名前の無い統括どうしは、ワークスペースを照らさない（いまの使い方のまま）" "0" "$(rc_of oe_supervisor_board_matches "$TD/v/.oe/S.md" "" "$TD/w")"
ck "名前のある lease に、別のワークスペースの .oe 直下の席の宣言は通さない" "1" "$(rc_of oe_supervisor_board_matches "$TD/v/.oe/S.md" beta "$TD/w")"
ck "作業層の外の席の宣言は、ワークスペースを照らさない（いまの使い方のまま）" "0" "$(rc_of oe_supervisor_board_matches "$TD/notes/board.md" "" "$TD/w")"

echo "=== (6) 引き継ぎ文書のパスの正規化（#710・実装SO の指摘） ==="
RD="$(cd -P "$TD" && pwd)"
mkdir -p "$TD/real"; ln -s "$TD/real" "$TD/lnk"
ck "親があれば実のパスに直す" "$RD/real/handoff.md" "$(oe_handoff_path_abs "$TD/lnk/handoff.md")"
ck "親が無ければ、在る祖先を実のパスに直して無い部分を足す" "$RD/real/gone/deep/handoff.md" "$(oe_handoff_path_abs "$TD/lnk/gone/deep/handoff.md")"
ck "無い部分の .. は文字の上で畳む" "$RD/real/b/handoff.md" "$(oe_handoff_path_abs "$TD/lnk/a/../b/handoff.md")"
ck "相対のパスは cwd を前に付ける" "$RD/real/handoff.md" "$(cd "$TD/lnk" && oe_handoff_path_abs handoff.md)"
before="$(oe_handoff_path_abs "$TD/lnk/made/handoff.md")"; mkdir -p "$TD/lnk/made"
ck "置き場を作る前と作ったあとで同じパスになる" "$before" "$(oe_handoff_path_abs "$TD/lnk/made/handoff.md")"
mkdir "$TD/nl"$'\n'; ln -s "$TD/nl"$'\n' "$TD/nllink"
ck "たどった先の実のパスに改行があれば rc 1" "1" "$(rc_of oe_handoff_path_abs "$TD/nllink/handoff.md")"
ck "改行のあるパスは rc 1" "1" "$(rc_of oe_handoff_path_abs "$TD/real/handoff.md"$'\n')"
ck "ファイルのパスでなければ rc 1" "1" "$(rc_of oe_handoff_path_abs "$TD/real/")"

echo "=== (7) #727: 移すファイルの集合 ==="
for n in handoff.md board.json board-ledger.jsonl board-merged.json board.closed.json question-cockpit-12.json map-a.json page-map-x.html page-board.html page-board-v3.html; do
  ck "集合に当たる: $n" "0" "$(rc_of oe_supervisor_owned_name "$n")"
done
for n in board.json.bak-1 handoff.md.bak .board.json question-12.json notes.md board.jsonl "a/board.json" "$(printf 'question-cockpit-a\nb.json')"; do
  ck "集合に当たらない: $(printf '%s' "$n" | tr '\n' '?')" "1" "$(rc_of oe_supervisor_owned_name "$n")"
done
ck "席の宣言の名前を渡せば当たる" "0" "$(rc_of oe_supervisor_owned_name START-HERE-x.md START-HERE-x.md)"
OD="$TD/own"; mkdir -p "$OD/sub/board.json" "$OD/other"
for n in handoff.md board.json board-ledger.jsonl notes.md board.json.bak-1 START-HERE-x.md page-board.html; do printf '%s\n' "$n" > "$OD/$n"; done
ln -s "$OD/notes.md" "$OD/board-merged.json"; mkdir "$OD/map-dir.json"; printf 'x\n' > "$OD/other/START-HERE-x.md"
ck "通常のファイルだけを名前の順で出す" "board-ledger.jsonl board.json handoff.md page-board.html" "$(LC_ALL=C oe_supervisor_owned_files "$OD" | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
ck "置き場の直下の席の宣言の名前を足す" "1" "$(oe_supervisor_owned_files "$OD" "$OD/START-HERE-x.md" | grep -cx 'START-HERE-x.md')"
ck "別のフォルダの席の宣言の名前は足さない" "0" "$(oe_supervisor_owned_files "$OD" "$OD/other/START-HERE-x.md" | grep -cx 'START-HERE-x.md' || true)"
ck "symlink とフォルダは移さずに並べる" "board-merged.json:symlink map-dir.json:dir" "$(oe_supervisor_owned_skipped "$OD" | LC_ALL=C sort | tr '\t' ':' | tr '\n' ' ' | sed 's/ $//')"
ck "置き場が無ければ rc 1" "1" "$(rc_of oe_supervisor_owned_files "$OD/none")"

echo "=== (8) #727: 置き場の判定（在るフォルダどうしを -ef で比べる） ==="
PW="$TD/pw"; mkdir -p "$PW/.oe/supervisors/alpha" "$PW/sub"; ln -s "$PW/.oe" "$TD/oelink"
RPW="$(cd -P "$PW" && pwd -P)"
place() { local r=0 o; o="$(oe_supervisor_place_of "$1")" || r=$?; printf '%s|%s' "$r" "$(printf '%s' "$o" | tr '\t' ':')"; }
ck ".oe の直下" "0|$RPW:root:" "$(place "$PW/.oe/board.json")"
ck "symlink を通った .oe の直下" "0|$RPW:root:" "$(place "$TD/oelink/board.json")"
ck "統括のフォルダの直下は一覧の綴りの名前" "0|$RPW:sup:alpha" "$(place "$PW/.oe/supervisors/alpha/b.json")"
ck "まだ無い統括のフォルダ" "0|$RPW:sup-new:beta" "$(place "$PW/.oe/supervisors/beta/board-ledger.jsonl")"
ck "まだ無い部分の .. を畳む" "0|$RPW:sup:alpha" "$(place "$PW/.oe/supervisors/missing/../alpha/b.json")"
ck "統括のフォルダのさらに下は oe-other" "0|$RPW:oe-other:" "$(place "$PW/.oe/supervisors/alpha/x/b.json")"
ck ".oe の中のほかの場所は oe-other" "0|$RPW:oe-other:" "$(place "$PW/.oe/tmp/x")"
ck "作業層の外は rc 1" "1|" "$(place "$PW/sub/x")"
ck "改行のあるパスは rc 2" "2|" "$(place "$PW/.oe/a"$'\n'"b")"
if [ -d "$PW/.OE" ] && [ "$PW/.OE" -ef "$PW/.oe" ]; then
  ck "大文字と小文字を区別しない作業層: 別の綴りの .oe も同じ置き場" "0|$RPW:root:" "$(place "$PW/.OE/BOARD-LEDGER.JSONL")"
  ck "大文字と小文字を区別しない作業層: 別の綴りの統括のフォルダも一覧の綴り" "0|$RPW:sup:alpha" "$(place "$PW/.oe/SUPERVISORS/Alpha/b.json")"
else
  echo "  SKIP: 大文字と小文字を区別する作業層なので、別の綴りの形はこの環境で確かめない"
fi

echo "=== (9) #727: 付け替えの記録 ==="
L1="01ABCDEFGHJKMNPQRSTVWXYZ01"; L2="01ABCDEFGHJKMNPQRSTVWXYZ02"
JW="$TD/jw"; mkdir -p "$JW/.oe"
ck "記録のパス" "$JW/.oe/.supervisor-rename-$L1.json" "$(oe_supervisor_rename_journal path "$JW" "$L1")"
ck "ロックのファイルのパス" "$JW/.oe/.supervisor-rename-$L1.lock" "$(oe_supervisor_rename_journal lockfile "$JW" "$L1")"
ck "lease_id の形が違えば rc 2" "2" "$(rc_of oe_supervisor_rename_journal path "$JW" bad)"
ck "無ければ read は rc 1" "1" "$(rc_of oe_supervisor_rename_journal read "$JW" "$L1")"
ck "create で置く" "0" "$(rc_of oe_supervisor_rename_journal create "$JW" "$L1" '{"nonce":"n1","phase":"copying","new_name":"alpha"}')"
ck "置いた記録を読める" "copying" "$(oe_supervisor_rename_journal read "$JW" "$L1" | jq -r .phase)"
ck "もうあれば create は rc 1（ln で置くので在れば失敗する）" "1" "$(rc_of oe_supervisor_rename_journal create "$JW" "$L1" '{"nonce":"n2"}')"
ck "在る記録は前の中身のまま" "n1" "$(oe_supervisor_rename_journal read "$JW" "$L1" | jq -r .nonce)"
ck "JSON のオブジェクトでなければ create は rc 2" "2" "$(rc_of oe_supervisor_rename_journal create "$JW" "$L2" '[1]')"
ck "update で段を書き換える" "committed" "$(oe_supervisor_rename_journal update "$JW" "$L1" '{"nonce":"n1","phase":"committed","new_name":"alpha"}' && oe_supervisor_rename_journal read "$JW" "$L1" | jq -r .phase)"
ck "無い記録の update は rc 1" "1" "$(rc_of oe_supervisor_rename_journal update "$JW" "$L2" '{"nonce":"x"}')"
printf '{"nonce":"half' > "$JW/.oe/.supervisor-rename-$L2.json.tmp.999.1"
ck "書きかけの一時ファイルは記録として並べない" "$L1" "$(oe_supervisor_rename_journal list "$JW" | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
ck "書きかけの一時ファイルが残っても記録は無い" "1" "$(rc_of oe_supervisor_rename_journal read "$JW" "$L2")"
printf 'not json' > "$JW/.oe/.supervisor-rename-$L2.json"
ck "読めない記録は rc 2" "2" "$(rc_of oe_supervisor_rename_journal read "$JW" "$L2")"
ck "読めない記録も並べる" "2" "$(oe_supervisor_rename_journal list "$JW" | grep -c .)"
rm -f "$JW/.oe/.supervisor-rename-$L2.json"
ck "nonce が違えば消さない" "3" "$(rc_of oe_supervisor_rename_journal remove "$JW" "$L1" n9)"
ck "段が違えば消さない" "3" "$(rc_of oe_supervisor_rename_journal remove "$JW" "$L1" n1 closed)"
ck "nonce と段が同じなら消す" "0" "$(rc_of oe_supervisor_rename_journal remove "$JW" "$L1" n1 committed)"
ck "消した" "1" "$(rc_of oe_supervisor_rename_journal read "$JW" "$L1")"

echo "=== (10) #727: 閉じた印 ==="
CD="$TD/closed"; mkdir -p "$CD"
ck "印が無ければ閉じた名前でない" "1" "$(rc_of oe_supervisor_closed_name "$CD" board.json)"
ck "印を置く" "0" "$(rc_of oe_supervisor_closed_write "$CD" '{"new_name":"engine","lease_id":"L","closed":["START-HERE-x.md","handoff.md"]}')"
ck "印を読める" "engine" "$(oe_supervisor_closed_read "$CD" | jq -r .new_name)"
ck "集合の名前は閉じた名前（付け替えた先の名前を出す）" "engine" "$(oe_supervisor_closed_name "$CD" board.json)"
ck "一覧の名前は閉じた名前" "0" "$(rc_of oe_supervisor_closed_name "$CD" START-HERE-x.md)"
ck "大文字と小文字の違う綴りも閉じた名前" "0" "$(rc_of oe_supervisor_closed_name "$CD" BOARD-LEDGER.JSONL)"
ck "一覧の名前の別の綴りも閉じた名前" "0" "$(rc_of oe_supervisor_closed_name "$CD" start-here-X.md)"
ck "集合にも一覧にも無い名前は閉じた名前でない（.oe/ws48.md など）" "1" "$(rc_of oe_supervisor_closed_name "$CD" ws48.md)"
printf 'broken' > "$CD/.renamed-to"
ck "読めない印でも集合の名前は閉じた名前と読む" "0" "$(rc_of oe_supervisor_closed_name "$CD" board.json)"
ck "読めない印は rc 2" "2" "$(rc_of oe_supervisor_closed_read "$CD")"

echo "=== (11) #727: 記録の横のロック（flock(2)・fd 7） ==="
LW="$TD/lw"; mkdir -p "$LW/.oe"; LF="$LW/.oe/.supervisor-rename-$L1.lock"
other_free() { local r=0; bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_free "$2" "$3"' _ "$PROJECT_DIR" "$LW" "$L1" 2>/dev/null || r=$?; printf '%s' "$r"; }
ck "ロックのファイルが無ければ走っていない" "0" "$(other_free)"
rc=0; oe_rename_jlock_hold "$LW" "$L1" 0 || rc=$?
ck "取れる" "0" "$rc"
ck "持っている印は lease_id と fd" "$L1 7" "$_OE_RENAME_JLOCK_HELD"
ck "ロックのファイルを作る" "yes" "$([ -f "$LF" ] && echo yes || echo no)"
ck "ほかのプロセスからは走っていると見える（75）" "75" "$(other_free)"
ck "python3 の fcntl.flock とも排他になる" "busy" "$(python3 -c 'import fcntl,os,sys
fd=os.open(sys.argv[1],os.O_WRONLY|os.O_APPEND)
try:
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB); print("got")
except BlockingIOError:
    print("busy")' "$LF")"
rc=0; oe_rename_jlock_free "$LW" "$L1" || rc=$?
ck "持っている印の lease なら自分に阻まれない" "0" "$rc"
rc=0; oe_rename_jlock_hold "$LW" "$L1" 0 || rc=$?
ck "同じ lease をもう一度取ると、印の fd で取り直して成功する" "0" "$rc"
rc=0; oe_rename_jlock_hold "$LW" "$L2" 0 2>/dev/null || rc=$?
ck "別の lease を fd 7 で重ねて取らない" "2" "$rc"
oe_rename_jlock_release
ck "外すと印を下ろす" "" "$_OE_RENAME_JLOCK_HELD"
ck "外したあとはほかのプロセスが取れる" "0" "$(other_free)"
# 持ち主が死ぬと外れる。受け継いだ短い子が生きているあいだは残る
# 持ち主は最後に exec sleep で自分を sleep に替える。bash 3.2 は -c の最後のコマンドを exec しないので、exec が無いと
# 持ち主の bash を殺しても子の sleep が fd を持ったまま残り、ロックが外れない（bash 5 は exec するので気付かない）。
bash -c '. "$1/lib/supervisor-dir.sh"; oe_rename_jlock_hold "$2" "$3" 0 || exit 9; sleep 1.5 & echo $! > "$4/child.pid"; exec sleep 30' _ "$PROJECT_DIR" "$LW" "$L1" "$TD" &
HOLDER=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$TD/child.pid" ] && break; sleep 0.1; done
ck "持ち主が生きているあいだは走っていると見える" "75" "$(other_free)"
kill -9 "$HOLDER" 2>/dev/null || true; wait "$HOLDER" 2>/dev/null || true
ck "持ち主の bash だけを殺しても、fd を受け継いだ短い子が生きていればロックは残る" "75" "$(other_free)"
cpid="$(cat "$TD/child.pid")"; for _ in $(seq 1 40); do kill -0 "$cpid" 2>/dev/null || break; sleep 0.1; done
ck "子が終わるとロックは外れる" "0" "$(other_free)"
# 陽性対照: ロックを取る関数を $(...) の中で呼ぶと、fd がサブシェルで開いて閉じるのでロックはすぐ外れる
_x="$(oe_rename_jlock_hold "$LW" "$L1" 0 && echo held)"
ck "陽性対照: \$(...) の中で取った印は呼び手に残らない" "" "$_OE_RENAME_JLOCK_HELD"
ck "陽性対照: \$(...) の中で取ったロックはすぐ外れる（試験がこの誤りを見つける）" "held|0" "${_x}|$(other_free)"
rc=0; out="$(OE_SUPERVISOR_LOCKF=/nonexistent/lockf oe_rename_jlock_free "$LW" "$L1" 2>&1)" || rc=$?
ck "ロックの道具が無ければ rc 2（走っているとは言わない）" "2" "$rc"
ck "道具が無いときは理由を出す" "1" "$(printf '%s' "$out" | grep -c 'ロックの道具')"
ck "道具が無いときに走っていると言わない" "0" "$(printf '%s' "$out" | grep -c '走って' || true)"
rm -f "$LF"; mkdir "$LF"
rc=0; out="$(oe_rename_jlock_hold "$LW" "$L1" 0 2>&1)" || rc=$?
ck "ロックのファイルの場所にフォルダがあれば rc 2" "2" "$rc"
rc=0; oe_rename_jlock_free "$LW" "$L1" 2>/dev/null || rc=$?
ck "ロックのファイルの場所にフォルダがあれば、試しも rc 2（走っているとは読まない）" "2" "$rc"
rmdir "$LF"

echo "=== (12) #727: 判断ボードの書き込みのロック（.oe/ のフォルダに掛ける flock(2)・fd 8） ==="
BW="$TD/bw"; mkdir -p "$BW/.oe"
other_board() { local r=0; bash -c '. "$1/lib/supervisor-dir.sh"; oe_board_lock_hold "$2" 0' _ "$PROJECT_DIR" "$BW" 2>/dev/null || r=$?; printf '%s' "$r"; }
py_board() { python3 -c 'import fcntl,os,sys
fd=os.open(sys.argv[1],os.O_RDONLY)
try:
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB); print("got")
except BlockingIOError:
    print("busy")' "$BW/.oe"; }
rc=0; oe_board_lock_hold "$BW" 0 || rc=$?
ck "取れる" "0" "$rc"
ck "ほかのプロセスの bash は取れない（75）" "75" "$(other_board)"
ck "python3 の fcntl.flock とも排他になる" "busy" "$(py_board)"
oe_board_lock_release
ck "外すとほかのプロセスが取れる" "0" "$(other_board)"
python3 -c 'import fcntl,os,sys,time
fd=os.open(sys.argv[1],os.O_RDONLY); fcntl.flock(fd,fcntl.LOCK_EX); open(sys.argv[2],"w").close(); time.sleep(2)' "$BW/.oe" "$TD/pyheld" &
PYH=$!
for _ in $(seq 1 30); do [ -e "$TD/pyheld" ] && break; sleep 0.1; done
ck "python3 が持っているあいだ bash は取れない（逆向きも排他）" "75" "$(other_board)"
rc=0; oe_board_lock_hold "$BW" 5 || rc=$?
ck "待てば、python3 が外したあとに取れる" "0" "$rc"
oe_board_lock_release; wait "$PYH" 2>/dev/null || true
rc=0; oe_board_lock_hold "$TD/nows" 0 2>/dev/null || rc=$?
ck "作業層が無ければ rc 2" "2" "$rc"

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ] || exit 1
