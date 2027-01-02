#!/usr/bin/env python3
"""統括が複数いるとき、統括ごとの判断ボードのデータを1枚のページのデータに合わせる・問いの番号を振る・最新の URL を引く。

使い方は同じフォルダの SKILL.md の「統括が複数いるとき」節にある。前提は Python 3.9 以上で、標準ライブラリだけを使う。

統括ごとのデータの置き場（ワークスペースの作業層 .oe/ の下）:
  名前の無い統括   .oe/board.json と .oe/board-ledger.jsonl（統括が1人のときの、いまの置き場）
  名前のある統括   .oe/supervisors/<名前>/board.json と .oe/supervisors/<名前>/board-ledger.jsonl
  やめた統括のデータは board.closed.json に名前を変えるので、ここでは読まない。

サブコマンド:
  merge        全員のデータを読んで1つのデータに合わせる（既定の置き場は、出し直す統括〔--header〕の置き場の
               board-merged.json。2人がほぼ同時に合わせても、互いの合わせたデータを上書きしない）。データが1つなら元と同じ
               中身をそのまま写す（タブを足さない）。2つ以上なら、部品のある統括ごとにタブを1つ置き（段は1つ）、その
               統括の部品を元の並びのまま入れる。部品のある統括が1人だけならタブを置かない。合わせたあと、隣のスキル
               html-one-pager の build.py check を通す（カードの key と Q・候補 の番号の統括どうしの重なりは、そこで止まる）。
  next-number  問いの番号（Q<数字>）か選ぶ表の候補の番号（候補<数字>）を、全員で共有のカウンタ（.oe/board-numbers.json）
               からロックの中で振る。全員のデータと台帳で使った最大の番号より小さい番号は振らない。
  latest-url   全員の台帳の published のうち、時刻が最も新しいものの URL と version を出す（読むだけ）。統括が1人なら、
               その台帳の最後の published と同じ結果になる。

3つのサブコマンドは、ワークスペースの判断ボードの書き込みのロック（.oe/ のフォルダに掛ける flock。同じフォルダの
boardlock.py）を、データを読む前に取り、書き終えるまで（latest-url は読み終えるまで）持つ（#727）。merge は、ロックの
中で、統括の名前の付け替えが途中で止まっていないこと、付け替えで閉じた置き場にデータか台帳が無いこと、--header の統括の
データがあること、出力のパスが閉じた置き場・別のワークスペースの作業層・まだ無い統括のフォルダに無いことを確かめる。

終了コード:
  0  成功
  1  中身の誤り（データが無い・種別が違う・合わせたページの検査が通らない・published が無い・決まらない・
     統括の名前の付け替えの途中か、付け替えで閉じた置き場）
  2  中身より前の失敗（ファイルが読めない・JSON として読めない・使い方の誤り・ロックが取れない）
"""

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time

_HERE = os.path.dirname(os.path.abspath(__file__))
if _HERE not in sys.path:
    sys.path.insert(0, _HERE)
import boardlock  # noqa: E402

SUPERVISORS_DIR = "supervisors"
NAME_RE = re.compile(r"[a-z][a-z0-9-]{0,23}")
RESERVED_RE = re.compile(r"cockpit|i[0-9]+")
KEY_RE = re.compile(r"^[a-z][a-z0-9_-]{0,63}$")
Q_RE = re.compile(r"^Q([1-9][0-9]*)$")
ROW_RE = re.compile(r"^候補([1-9][0-9]*)$")
MAX_TABS_PER_ROW = 6
PLAIN_TAB_NAME_RE = re.compile(r"[a-z][a-z0-9]{0,18}")
LOCK_RETRY = 50
LOCK_STALE_SEC = 600


def valid_name(name):
    """統括の名前の形（engine の lib/supervisor-dir.sh と同じ決まり）。文字列全体で照らし、予約された名前を落とす。"""
    return bool(NAME_RE.fullmatch(name)) and not RESERVED_RE.fullmatch(name)


class Fail(Exception):
    """中身より前の失敗（終了コード 2）。"""


class Bad(Exception):
    """中身の誤り（終了コード 1）。"""


def oe_dir(ws):
    return os.path.join(ws, ".oe")


def supervisors(ws):
    """[(名前, データのパス, 台帳のパス)]。名前の無い統括が先、名前のある統括は名前の順。データのファイルがある統括だけ。"""
    out = []
    base = oe_dir(ws)
    if os.path.isfile(os.path.join(base, "board.json")):
        out.append(("", os.path.join(base, "board.json"), os.path.join(base, "board-ledger.jsonl")))
    sdir = os.path.join(base, SUPERVISORS_DIR)
    if os.path.isdir(sdir):
        for name in sorted(os.listdir(sdir)):
            if not valid_name(name):
                continue
            d = os.path.join(sdir, name)
            if os.path.isfile(os.path.join(d, "board.json")):
                out.append((name, os.path.join(d, "board.json"), os.path.join(d, "board-ledger.jsonl")))
    return out


def all_ledgers(ws):
    """全員の台帳（やめた統括も含む。番号と URL の正本は、やめた統括の台帳にも残っている）。"""
    out = []
    base = oe_dir(ws)
    p = os.path.join(base, "board-ledger.jsonl")
    if os.path.isfile(p):
        out.append(p)
    sdir = os.path.join(base, SUPERVISORS_DIR)
    if os.path.isdir(sdir):
        for name in sorted(os.listdir(sdir)):
            q = os.path.join(sdir, name, "board-ledger.jsonl")
            if valid_name(name) and os.path.isfile(q):
                out.append(q)
    return out


def all_data_files(ws):
    """番号を数えるときに読むデータ（やめた統括の board.closed.json も含む。名前の無い統括のものも）。"""
    out = [p for _, p, _ in supervisors(ws)]
    closed = os.path.join(oe_dir(ws), "board.closed.json")
    if os.path.isfile(closed):
        out.append(closed)
    sdir = os.path.join(oe_dir(ws), SUPERVISORS_DIR)
    if os.path.isdir(sdir):
        for name in sorted(os.listdir(sdir)):
            q = os.path.join(sdir, name, "board.closed.json")
            if valid_name(name) and os.path.isfile(q):
                out.append(q)
    return out


def load_json(path, what):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except OSError as e:
        raise Fail("%sを読めない: %s (%s)" % (what, path, e))
    except ValueError as e:
        raise Fail("%sが JSON として読めない: %s (%s)" % (what, path, e))


def read_events(path):
    out = []
    try:
        with open(path, encoding="utf-8") as f:
            for raw in f:
                raw = raw.strip()
                if not raw:
                    continue
                try:
                    obj = json.loads(raw)
                except ValueError:
                    continue
                if isinstance(obj, dict):
                    out.append(obj)
    except OSError as e:
        raise Fail("台帳を読めない: %s (%s)" % (path, e))
    return out


def write_atomic(path, text):
    d = os.path.dirname(os.path.abspath(path))
    os.makedirs(d, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".merge.", dir=d)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, path)
    except OSError as e:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise Fail("書けない: %s (%s)" % (path, e))


# --- merge -------------------------------------------------------------------

def tab_label(name):
    return "統括 %s" % name if name else "統括（名前なし）"


def tab_key(name):
    """統括のタブの key。並びの位置でなく名前から作るので、統括が増えても前からいる統括の key は変わらない（#724）。
    タブの key の形（英小文字で始まり英小文字と数字だけ・20文字まで）は名前の形より狭いので、3つに分けて作る。
    名前なしは s0、- を含まず19文字までの名前は s＋名前、それ以外は h＋名前の SHA-1 の先頭8文字。"""
    if not name:
        return "s0"
    if PLAIN_TAB_NAME_RE.fullmatch(name):
        return "s" + name
    return "h" + hashlib.sha1(name.encode("utf-8")).hexdigest()[:8]


def rekey_tables(sections, prefix):
    """表の key に統括の位置の前置きを付け、選び方のカードの tables も同じに直す（表の key は保存先に入らないので付け直してよい）。"""
    mapping = {}
    for s in sections:
        if isinstance(s, dict) and s.get("type") == "table" and isinstance(s.get("key"), str):
            new = prefix + s["key"]
            if not KEY_RE.match(new):
                raise Bad("表の key に前置きを付けると形を外れる: %s" % s["key"])
            mapping[s["key"]] = new
            s["key"] = new
    for s in sections:
        if isinstance(s, dict) and s.get("type") == "decisions":
            for c in s.get("cards") or []:
                if isinstance(c, dict) and isinstance(c.get("select"), dict) and isinstance(c["select"].get("tables"), list):
                    c["select"]["tables"] = [mapping.get(t, t) for t in c["select"]["tables"]]


def merge(ws, header_name=None):
    sups = supervisors(ws)
    if not sups:
        raise Bad("判断ボードのデータが1つも無い（%s/board.json・%s/%s/<名前>/board.json）" % (oe_dir(ws), oe_dir(ws), SUPERVISORS_DIR))
    # --header の統括のデータを、データが1人分のときに早く返る道より前に照らす（#727・DJ-9）。照らさずに返ると、
    # そのあと出力のフォルダを作り、データの無い統括の名前を予約してしまう。
    if header_name is not None and header_name not in [n for n, _, _ in sups]:
        raise Bad("ヘッダーを取る統括「%s」のデータが無い" % (header_name or "名前なし"))
    if len(sups) == 1:
        with open(sups[0][1], encoding="utf-8") as f:
            return f.read(), [sups[0][0]]
    datas = []
    for name, path, _ in sups:
        d = load_json(path, "判断ボードのデータ")
        if not isinstance(d, dict) or d.get("kind") != "board":
            raise Bad("判断ボードのデータでない（kind が board でない）: %s" % path)
        if d.get("tabs"):
            raise Bad("統括ごとのデータにはタブを書かない（合わせるときにタブを作る）: %s" % path)
        if not isinstance(d.get("sections"), list):
            raise Bad("sections が並びでない: %s" % path)
        if d.get("status") != "live" or "answers" in d:
            # 判断ボードは回答済みにせず live のまま使う（judgment-board-flow の1節）。ほかの統括の未回答のカードと
            # 1枚に合わせるので、1人の状態をページ全体に当てられない（Copilot の指摘・PR #700）。
            raise Bad("判断ボードのデータは status を live にし、answers を持たない（決まった問いは表へ移す）: %s" % path)
        datas.append((name, path, d))
    if len(datas) > MAX_TABS_PER_ROW:
        raise Bad("統括が %d 人いる。1段に置けるタブは %d つまでなので、1枚に合わせられない" % (len(datas), MAX_TABS_PER_ROW))
    names = [n for n, _, _ in datas]
    if header_name is not None and header_name not in names:
        raise Bad("ヘッダーを取る統括「%s」のデータが無い" % (header_name or "名前なし"))
    base = next(d for n, _, d in datas if n == (header_name if header_name is not None else names[0]))
    out = {k: v for k, v in base.items() if k not in ("sections", "tabs", "answers")}
    # 部品のある統括ごとに1つのタブを置き、その統括の部品を元の並びのまま入れる（#724）。表の key の前置きの順は、
    # 部品の有無にかかわらずデータの並びの位置にする。ヘッダーは部品の有無にかかわらず --header の統括から取る。
    filled = []
    for i, (name, _, d) in enumerate(datas, 1):
        secs = json.loads(json.dumps(d["sections"]))
        rekey_tables(secs, "t%d_" % i)
        if secs:
            filled.append((name, secs))
    if not filled:
        raise Bad("部品のある統括が1人もいない（どの統括のデータも sections が空）")
    if len(filled) == 1:
        # 部品のある統括が1人だけなら、タブを置かない（1つだけのタブは何も分けない）
        out["sections"] = filled[0][1]
        return json.dumps(out, ensure_ascii=False, indent=2) + "\n", names
    tabs, secs_out, seen = [], [], {}
    for name, secs in filled:
        key = tab_key(name)
        if key in seen:
            raise Bad("統括「%s」と「%s」のタブの key が重なる: %s" % (seen[key] or "名前なし", name or "名前なし", key))
        seen[key] = name
        tabs.append({"key": key, "label": tab_label(name)})
        for s in secs:
            s["tab"] = key
            secs_out.append(s)
    out["tabs"] = tabs
    out["sections"] = secs_out
    return json.dumps(out, ensure_ascii=False, indent=2) + "\n", names


def stop_if_renaming(ws):
    """統括の名前の付け替えが途中で止まっていれば止まる（#727・DJ-9）。ロックの中で呼ぶ。"""
    for lid, path, j in boardlock.journals(ws):
        if boardlock.in_progress(j):
            raise Bad("%s。合わせ直していない（前の board-merged.json で公開を続けない）" % boardlock.journal_text(lid, path, j))


def stop_if_closed_data(ws):
    """付け替えで閉じた置き場に、閉じた名前の board.json か board-ledger.jsonl があれば止まる（#727・DJ-9）。ロックの中で呼ぶ。

    名前を付ける前の置き場に、統括がデータを書いた形である。古い key のカードが新しいデータに入ると、保存先の古い答えが付きうる。
    """
    dirs = [oe_dir(ws)]
    sdir = os.path.join(oe_dir(ws), SUPERVISORS_DIR)
    if os.path.isdir(sdir):
        dirs += [os.path.join(sdir, n) for n in sorted(os.listdir(sdir))]
    for d in dirs:
        if not os.path.isdir(d):
            continue
        for fn in ("board.json", "board-ledger.jsonl"):
            if not os.path.isfile(os.path.join(d, fn)):
                continue
            info = boardlock.closed_name(d, fn)
            if info is not None:
                raise Bad("置き場（%s）は統括の名前の付け替えで閉じているのに、%s がある（付け替えたあとに、古い置き場へ書いた形）。"
                          "合わせ直していない。書いた統括が中身を新しい置き場へ移してから、閉じた置き場の %s を消す。%s" %
                          (d, fn, fn, boardlock.moved_hint(ws, info, fn)))


def check_out_path(ws, out, early=False):
    """合わせたデータの置き場を確かめ、書き込む実体のパスを返す（#727・DJ-9）。ロックの前（early）と、書く直前のロックの中で呼ぶ。

    名前が . で始まる（渡された名前と実体の名前の両方）・別のワークスペースの作業層の中・まだ無い統括のフォルダを作る
    （統括のフォルダの直下でなく、その下の深いパスでも）・
    付け替えで閉じた置き場の閉じた名前なら止まる。作業層の外（一時ディレクトリなど）はいまのまま通す。ロックの前は、
    使い方の誤り（. で始まる名前と別のワークスペース）だけを見る（--header の統括のデータが無い形は、ロックの中の
    データの照合で止める）。
    """
    real = os.path.realpath(out)
    for n in (os.path.basename(out), os.path.basename(real)):
        if n.startswith("."):
            raise Fail("合わせたデータの置き場の名前（%s）が . で始まる。作業層の中では . で始まる名前を付け替えの記録と印に使うので、"
                       "この名前には書かない" % n)
    try:
        pl = boardlock.place_of_target(out)
    except ValueError:
        raise Fail("合わせたデータの置き場のパスに改行がある: %r" % out)
    if pl is None:
        # 渡されたパスの文字から .oe を見つけられなくても、書く先の実体がこのワークスペースの .oe の実体の中なら、
        # `<ws>/.oe/...` の形に直して照らす（無いフォルダの `..` と、symlink の先での `..` を重ねたパス・実装SO の4回目の指摘）
        roe = os.path.realpath(os.path.join(ws, ".oe"))
        if os.path.isdir(roe) and real.startswith(roe.rstrip("/") + "/"):
            try:
                pl = boardlock.place_of_target(os.path.join(ws, ".oe", os.path.relpath(real, roe)))
            except ValueError:
                raise Fail("合わせたデータの置き場のパスに改行がある: %r" % out)
    if pl is None:
        return real
    if not os.path.samefile(pl[0], ws):
        raise Fail("合わせたデータの置き場（%s）が、別のワークスペースの作業層の中にある。そのワークスペースのロックを持たないので書かない" % out)
    if early:
        return real
    newsup = pl[2] if pl[1] == "sup-new" else boardlock.new_supervisor_dir(pl[0], real)
    if newsup:
        raise Bad("合わせたデータの置き場（%s）に書くと、統括のフォルダ（%s）を新しく作ることになる。名前を予約してしまうので書かない" %
                  (out, newsup))
    info = boardlock.closed_name(os.path.dirname(real), os.path.basename(real))
    if info is not None:
        raise Bad("合わせたデータの置き場（%s）は、統括の名前の付け替えで閉じている。閉じた置き場には書かない。%s" %
                  (out, boardlock.moved_hint(pl[0], info, os.path.basename(real))))
    return real


def lock_ws(ws):
    try:
        return boardlock.lock_oe(ws, boardlock.LOCK_WAIT_SEC)
    except (boardlock.LockBusy, boardlock.LockError) as e:
        raise Fail(str(e))


def find_build_py():
    here = os.path.dirname(os.path.abspath(__file__))
    p = os.path.join(os.path.dirname(here), "html-one-pager", "build.py")
    return p if os.path.isfile(p) else None


def pause_after_read(ws):
    """試験用の差し替え（#727）: OE_BOARD_MERGE_PAUSE_AFTER_READ=<ファイル> なら、データを読んだあと、ロックを持ったまま、その
    ファイルができるまで待つ（60秒まで）。着いたら <ファイル>.at を作る。ワークスペースがホームディレクトリの下なら効かない
    （本物の環境に残っても、合わせ直しを止めない）。"""
    f = os.environ.get("OE_BOARD_MERGE_PAUSE_AFTER_READ")
    if not f:
        return
    home = os.path.realpath(os.path.expanduser("~"))
    real = os.path.realpath(ws)
    if real == home or real.startswith(home + os.sep):
        return
    open(f + ".at", "w").close()
    for _ in range(1200):
        if os.path.exists(f):
            return
        time.sleep(0.05)


def cmd_merge(args):
    ws = os.path.abspath(args.workspace)
    if not os.path.isdir(oe_dir(ws)):
        raise Fail("作業層が無い: %s" % oe_dir(ws))
    if args.out:
        out = args.out
    elif args.header:
        if not valid_name(args.header):
            raise Fail("--header の統括の名前の形が違う: %s" % args.header)
        out = os.path.join(oe_dir(ws), SUPERVISORS_DIR, args.header, "board-merged.json")
    else:
        out = os.path.join(oe_dir(ws), "board-merged.json")
    check_out_path(ws, out, early=True)
    # 判断ボードの書き込みのロックを、データを読む前に取り、書き終えるまで持つ（#727・DJ-9）。build.py check は、
    # 書いた内容の写しに対して、ロックを外してから行う（ロックを持ったまま検査を待たず、次の merge が置いた内容を検査しない）。
    fd = lock_ws(ws)
    try:
        stop_if_renaming(ws)
        stop_if_closed_data(ws)
        text, names = merge(ws, args.header)
        pause_after_read(ws)
        real = check_out_path(ws, out)
        write_atomic(real, text)
    finally:
        boardlock.unlock(fd)
    print("合わせた: %s（統括 %d 人: %s）" % (out, len(names), "・".join(n or "名前なし" for n in names)), file=sys.stderr)
    if args.no_check:
        return 0
    build = args.build or find_build_py()
    if not build:
        print("merge.py: html-one-pager の build.py が見つからないので、合わせたデータを検査していない（--build で渡す）", file=sys.stderr)
        return 1
    tfd, tmp = tempfile.mkstemp(prefix="board-merged-check.", suffix=".json")
    try:
        with os.fdopen(tfd, "w", encoding="utf-8") as f:
            f.write(text)
        r = subprocess.run([sys.executable, build, "check", tmp])
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass
    return 0 if r.returncode == 0 else 1


# --- next-number -------------------------------------------------------------

def used_numbers(ws):
    """全員のデータと台帳で使った Q と候補の最大の番号。"""
    mq, mr = 0, 0

    def see(v):
        nonlocal mq, mr
        if not isinstance(v, str):
            return
        m = Q_RE.match(v)
        if m:
            mq = max(mq, int(m.group(1)))
        m = ROW_RE.match(v)
        if m:
            mr = max(mr, int(m.group(1)))

    for p in all_data_files(ws):
        d = load_json(p, "判断ボードのデータ")
        for s in (d.get("sections") or []) if isinstance(d, dict) else []:
            if not isinstance(s, dict):
                continue
            for c in s.get("cards") or []:
                if isinstance(c, dict):
                    see(c.get("tag"))
            if s.get("type") == "table":
                cols = [c.get("key") for c in s.get("columns") or [] if isinstance(c, dict) and c.get("type") == "no"]
                for row in s.get("rows") or []:
                    if isinstance(row, dict):
                        for k in cols:
                            see(row.get(k))
    for p in all_ledgers(ws):
        for ev in read_events(p):
            see(ev.get("no"))
            for r in ev.get("rows") or []:
                if isinstance(r, dict):
                    see(r.get("no"))
    return mq, mr


def _lock_owner(path):
    try:
        with open(os.path.join(path, "pid")) as f:
            return int(f.read().strip() or "0")
    except (OSError, ValueError):
        return 0


def _lock_is_stale(path):
    """持ち主が生きていない（pid を書く前に落ちたなら、古さで判定する）ロックか。"""
    owner = _lock_owner(path)
    if owner:
        try:
            os.kill(owner, 0)
            return False
        except ProcessLookupError:
            return True
        except PermissionError:
            return False
    try:
        return time.time() - os.path.getmtime(path) > LOCK_STALE_SEC
    except OSError:
        return False


def _remove_dir(path):
    for n in os.listdir(path):
        os.unlink(os.path.join(path, n))
    os.rmdir(path)


def numbers_in_history(ws):
    """作業層に残る出したページ（page-board*.html）とデータの写し（board*.json*）から、Q と候補の最大の番号を読み取る。"""
    mq, mr = 0, 0
    dirs = [oe_dir(ws)]
    sdir = os.path.join(oe_dir(ws), SUPERVISORS_DIR)
    if os.path.isdir(sdir):
        dirs += [os.path.join(sdir, n) for n in sorted(os.listdir(sdir)) if valid_name(n)]
    qre = re.compile(r"(?<![A-Za-z0-9_])Q([1-9][0-9]*)(?![0-9])")
    rre = re.compile(r"候補([1-9][0-9]*)(?![0-9])")
    for d in dirs:
        if not os.path.isdir(d):
            continue
        for n in sorted(os.listdir(d)):
            if not (n.startswith("page-board") or n.startswith("board")):
                continue
            p = os.path.join(d, n)
            if not os.path.isfile(p) or n.endswith(".jsonl"):
                continue
            try:
                with open(p, encoding="utf-8", errors="replace") as f:
                    text = f.read()
            except OSError:
                continue
            for m in qre.finditer(text):
                mq = max(mq, int(m.group(1)))
            for m in rre.finditer(text):
                mr = max(mr, int(m.group(1)))
    return mq, mr


def lock(path):
    """mkdir で取る。置き去りのロックの引き取りは、引き取りのロック（<path>.reclaim）を持つ1人だけが、
    その中で置き去りであることを確かめ直してから行う（取ったばかりの他人のロックを消さないため・実装SO の指摘）。"""
    reclaim = path + ".reclaim"
    for _ in range(LOCK_RETRY):
        try:
            os.mkdir(path)
            with open(os.path.join(path, "pid"), "w") as f:
                f.write(str(os.getpid()))
            return
        except FileExistsError:
            if _lock_is_stale(path):
                try:
                    os.mkdir(reclaim)
                except FileExistsError:
                    try:
                        if time.time() - os.path.getmtime(reclaim) > LOCK_STALE_SEC:
                            os.rmdir(reclaim)
                    except OSError:
                        pass
                else:
                    try:
                        if _lock_is_stale(path):
                            _remove_dir(path)
                    except OSError:
                        pass
                    finally:
                        try:
                            os.rmdir(reclaim)
                        except OSError:
                            pass
                    continue
            time.sleep(0.1)
    raise Fail("番号のロックを取れない: %s" % path)


def unlock(path):
    """自分が持っているロックだけを外す。"""
    if _lock_owner(path) != os.getpid():
        return
    try:
        _remove_dir(path)
    except OSError:
        pass


def cmd_next_number(args):
    ws = os.path.abspath(args.workspace)
    if not os.path.isdir(oe_dir(ws)):
        raise Fail("作業層が無い: %s" % oe_dir(ws))
    if args.count < 1:
        raise Fail("--count は1以上")
    counter = os.path.join(oe_dir(ws), "board-numbers.json")
    lk = os.path.join(oe_dir(ws), "board-numbers.lock")
    # 判断ボードの書き込みのロックのあとに、番号のロックを取る（#727・ロックの取る順）。付け替えの記録では止めない。
    fd = lock_ws(ws)
    try:
        lock(lk)
    except BaseException:
        boardlock.unlock(fd)
        raise
    try:
        cur = {"q": 0, "row": 0}
        if os.path.exists(counter):
            c = load_json(counter, "番号のカウンタ")
            if isinstance(c, dict):
                for k in ("q", "row"):
                    if isinstance(c.get(k), int) and c[k] >= 0:
                        cur[k] = c[k]
        mq, mr = used_numbers(ws)
        if not os.path.exists(counter):
            # カウンタを初めて作るときは、取り下げた問いなど、いまのデータと台帳に番号が残っていないものも数える。
            # 出したページと、データの写し（*.bak*）に残る番号を読み取る（多めに数えても番号を飛ばすだけで害は無い・
            # Copilot の指摘・PR #700）。それでも読み取れない過去の番号は --at-least で渡す。Q と候補の両方をカウンタに残す。
            pq, pr = numbers_in_history(ws)
            cur["q"] = max(cur["q"], mq, pq)
            cur["row"] = max(cur["row"], mr, pr)
        floor = (args.at_least - 1) if args.at_least else 0
        last = max(cur[args.kind], mq if args.kind == "q" else mr, floor)
        got = list(range(last + 1, last + 1 + args.count))
        cur[args.kind] = got[-1]
        write_atomic(counter, json.dumps(cur, ensure_ascii=False) + "\n")
    finally:
        unlock(lk)
        boardlock.unlock(fd)
    prefix = "Q" if args.kind == "q" else "候補"
    for n in got:
        print("%s%d" % (prefix, n))
    return 0


# --- latest-url --------------------------------------------------------------

def cmd_latest_url(args):
    ws = os.path.abspath(args.workspace)
    if not os.path.isdir(oe_dir(ws)):
        raise Fail("作業層が無い: %s" % oe_dir(ws))
    # 台帳ごとに最後の published（行の順）を取り、台帳どうしを時刻で比べる。1つの台帳の中は行の順が正本である
    # （時刻は秒までなので、同じ秒に2回出すと時刻では決まらない・実装SO の指摘）。読み終えるまで判断ボードの書き込みの
    # ロックを持つ（#727・付け替えの記録では止めない）。
    best = []
    fd = lock_ws(ws)
    try:
        for p in all_ledgers(ws):
            last = None
            for ev in read_events(p):
                if ev.get("type") == "published" and isinstance(ev.get("url"), str) and isinstance(ev.get("at"), str):
                    last = (ev["at"], ev["url"], ev.get("version", ""), p)
            if last:
                best.append(last)
    finally:
        boardlock.unlock(fd)
    if not best:
        print("merge.py: どの台帳にも published が無い", file=sys.stderr)
        return 1
    best.sort(key=lambda t: t[0])
    top = best[-1]
    # 同じ時刻の候補の中で、URL か version のどちらかが食い違えば決まらない（#727・DJ-9）。version を台帳のパスの順で選ぶと、
    # 付け替えでパスの順が変わったときに返る version が変わるため。同じ URL と version は1件と数える（付け替えが途中で止まり、
    # 両方の置き場に同じ台帳があるとき）。
    ties = {(b[1], b[2]) for b in best if b[0] == top[0]}
    if len(ties) > 1:
        print("merge.py: 同じ時刻（%s）に URL か version の違う published が %d 件ある。最新の URL が決まらない" % (top[0], len(ties)), file=sys.stderr)
        return 1
    print("%s\t%s\t%s\t%s" % (top[1], top[2], top[0], top[3]))
    return 0


def parser():
    p = argparse.ArgumentParser(prog="merge.py", description="統括ごとの判断ボードのデータを1枚に合わせる・番号を振る・最新の URL を引く。")
    sub = p.add_subparsers(dest="cmd")
    m = sub.add_parser("merge", help="全員のデータを1つのデータに合わせ、build.py check を通す")
    m.add_argument("workspace", help="統括のワークスペース（作業層 .oe/ の親）")
    m.add_argument("-o", "--out", help="合わせたデータの置き場（既定は出し直す統括の置き場の board-merged.json）")
    m.add_argument("--header", help="ページのヘッダー（題・目的・送り元）を取る統括の名前（名前の無い統括は空の文字列。既定は並びの先頭）")
    m.add_argument("--build", help="html-one-pager の build.py のパス（既定は隣のスキルのフォルダ）")
    m.add_argument("--no-check", action="store_true", help="合わせたデータを build.py check に通さない")
    n = sub.add_parser("next-number", help="問いか候補の番号を、共有のカウンタからロックの中で振る")
    n.add_argument("workspace")
    n.add_argument("--kind", choices=("q", "row"), default="q", help="q は Q<数字>、row は 候補<数字>")
    n.add_argument("--count", type=int, default=1)
    n.add_argument("--at-least", type=int, default=0, help="この番号より小さい番号は振らない（カウンタを初めて作るとき、前に案内した番号の続きを渡す）")
    u = sub.add_parser("latest-url", help="全員の台帳の published のうち最も新しい URL と version を出す")
    u.add_argument("workspace")
    return p


def main(argv=None):
    p = parser()
    args = p.parse_args(argv)
    if args.cmd is None:
        p.print_usage(sys.stderr)
        return 2
    try:
        return {"merge": cmd_merge, "next-number": cmd_next_number, "latest-url": cmd_latest_url}[args.cmd](args)
    except Bad as e:
        print("merge.py: %s" % e, file=sys.stderr)
        return 1
    except Fail as e:
        print("merge.py: %s" % e, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
