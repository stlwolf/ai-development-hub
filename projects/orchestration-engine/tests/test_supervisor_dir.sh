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
#
# ファイルを書かない関数だけなので、置き場は一時ディレクトリの文字の上で確かめる。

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

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ] || exit 1
