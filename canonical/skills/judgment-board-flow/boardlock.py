"""判断ボードの書き込みのロックと、置き場の判定と、統括の名前の付け替えの記録・閉じた印を読む部品（#727）。

merge.py と ledger.py が読み込む。前提は Python 3.9 以上で、標準ライブラリだけを使う。設計の正本は engine の
projects/orchestration-engine/docs/plans/2026-12-10-plan-727-supervisor-rename.md（DJ-3 の「ロックの決まり」と DJ-9）で、
置き場の決め方は engine の lib/supervisor-dir.sh の oe_supervisor_place_of と同じ決まりにする。

- 判断ボードの書き込みのロックは、ワークスペースの .oe/ のフォルダそのものに fcntl.flock で取る（fcntl.lockf は別の種類の
  ロックで、engine の lockf(1) の fd の形と排他にならないので使わない）。持っているプロセスが死ねば OS が外す。ロックの
  ファイルを作らないので、出力先の指定でロックをすり替える形が無い。
- 置き場は、文字列でなく在るフォルダどうしを samefile（デバイスと inode）で比べて決める。無い部分は、在るうちで一番近い
  祖先から決め、名前は NFC と casefold でそろえて比べる（大文字と小文字を区別しない作業層で別の綴りが同じ置き場を指すため）。
"""

import fcntl
import json
import os
import re
import time
import unicodedata

SUPERVISORS_DIR = "supervisors"
JOURNAL_PREFIX = ".supervisor-rename-"
JOURNAL_RE = re.compile(r"^\.supervisor-rename-([0-9A-HJKMNP-TV-Z]{26})\.json$")
CLOSED_MARK = ".renamed-to"
LOCK_WAIT_SEC = 30
OWNED_FIXED = ("handoff.md", "board.json", "board-ledger.jsonl", "board-merged.json", "board.closed.json")
OWNED_RE = re.compile(r"^(question-cockpit-.*\.json|map-.*\.json|page-map-.*\.html|page-board.*\.html)$", re.S)


class LockBusy(Exception):
    """ほかのプロセスがロックを持っていて、待つ時間のうちに取れなかった。"""


class LockError(Exception):
    """ロックを確かめられない（開けない・flock を使えない・.oe が入れ替わった）。「走っている」とは読まない。"""


def fold(s):
    return unicodedata.normalize("NFC", s).casefold()


def _samefile(a, b):
    try:
        return os.path.samefile(a, b)
    except OSError:
        return False


def _abs(path):
    return path if os.path.isabs(path) else os.path.join(os.getcwd(), path)


def place_of(path, given=None):
    """パス（無くてよい）のファイルを置く場所を (ワークスペースの実のパス, 種類, 統括の名前) で返す。作業層の外なら None。

    種類: root（<ws>/.oe の直下）/ sup（<ws>/.oe/supervisors/<名前>/ の直下。名前は一覧から samefile で見つけた綴り）
    / sup-new（<ws>/.oe/supervisors/<名前>/ がまだ無い。名前は渡された綴り）/ oe-other（.oe の中のほかの場所）。
    given は、正規化する前の、受け取ったままのパス（省くと path）。作業層の .oe 自体が symlink の形を探す手掛かりに使う。
    """
    p = _abs(path)
    if "\n" in p:
        raise ValueError("パスに改行がある")
    d = os.path.dirname(p) or "/"
    rest = []
    while not os.path.isdir(d):
        rest.insert(0, os.path.basename(d))
        nd = os.path.dirname(d) or "/"
        if nd == d:
            break
        d = nd
    a = os.path.realpath(d)
    t = os.path.normpath(os.path.join(a, *rest)) if rest else a
    if t.startswith("//"):
        t = "/" + t.lstrip("/")
    e = t
    while not os.path.isdir(e):
        ne = os.path.dirname(e) or "/"
        if ne == e:
            break
        e = ne
    oe = None
    x = e
    while True:
        parent = os.path.dirname(x) or "/"
        if x != "/":
            cand = os.path.join(parent, ".oe")
            if os.path.isdir(cand) and _samefile(x, cand):
                oe = x
                break
        if x == "/" or parent == x:
            break
        x = parent
    if oe is None:
        oe, ws = _oe_by_link(p if given is None else given, t)
        if oe is None:
            return None
    else:
        ws = os.path.dirname(oe) or "/"
    rel = os.path.relpath(t, oe)
    comps = [] if rel == "." else rel.split("/")
    if not comps:
        return (ws, "root", "")
    if len(comps) == 2 and _is_supervisors(oe, comps[0]):
        d2 = os.path.join(oe, comps[0], comps[1])
        if os.path.isdir(d2):
            sd = os.path.join(oe, SUPERVISORS_DIR)
            for n in sorted(os.listdir(sd)):
                if _samefile(os.path.join(sd, n), d2):
                    return (ws, "sup", n)
            return (ws, "sup", comps[1])
        return (ws, "sup-new", comps[1])
    return (ws, "oe-other", "")


def place_of_target(path):
    """書き込む先のパスの置き場（ledger.py と merge.py --out が使う）。実体のパス（ファイルの symlink の別名もたどる）で決める。
    作業層の .oe 自体が symlink で、実体が .oe という名前の外にある形は、渡されたパスを手掛かりに .oe の候補を探し、実体がその
    候補の実体の中にあるときだけ作業層の中とする（作業層の中から外を指すファイルの symlink は、外と読む・実装SO の2回目の指摘）。"""
    return place_of(os.path.realpath(path), given=path)


def _oe_by_link(p, t):
    """作業層の .oe 自体が symlink で、実体が .oe という名前の外にある形の作業層を探す（#727・実装SO の1回目の指摘）。

    実体のパスから祖先をたどる探し方では、この形の作業層が見えない。渡されたパスを文字の上でたどって <ws>/.oe の候補を探し、
    書き込む先の実体（t）がその候補の実体の中にあるときだけ、その作業層とする。(.oe の実のパス, ワークスペースの実のパス) を
    返し、見つからなければ (None, None)。`.` と `..` は解決せずにたどる（解決すると、symlink の先で `..` が指す場所と文字列の上の
    場所が食い違い、通った .oe を見失う・実装SO の2回目の指摘）。`.` と `..` の部分は候補にしない。見つからなければ、解決した
    パスでもたどる（まだ無いフォルダの `..` は OS がたどれないので、解決しないと .oe に届かない・実装SO の3回目の指摘）。どちらの
    候補も、書く先の実体が候補の実体の中にあるときだけ当たりにする。
    """
    raw = p if p.startswith("/") else os.path.join(os.getcwd(), p)
    for g in (raw, os.path.normpath(raw)):
        x = os.path.dirname(g) or "/"
        while x != "/" and x:
            parent = os.path.dirname(x) or "/"
            if parent == x:
                break
            if os.path.basename(x) in ("", ".", ".."):
                x = parent
                continue
            cand = os.path.join(parent, ".oe")
            if os.path.isdir(cand) and os.path.isdir(x) and _samefile(x, cand):
                r = os.path.realpath(cand)
                if t == r or t.startswith(r.rstrip("/") + "/"):
                    return r, os.path.realpath(parent)
            x = parent
    return None, None


def new_supervisor_dir(ws, real):
    """<ws>/.oe/supervisors/<名前>/ の下の深いパス（real は実のパス）に書くと、まだ無い統括のフォルダを作ることになるなら、
    その名前を返す。そうでなければ空の文字列（統括のフォルダの直下は place_of の sup-new で見る）。"""
    oer = os.path.realpath(os.path.join(ws, ".oe"))
    rel = os.path.relpath(real, oer)
    if rel == "." or rel.startswith(".."):
        return ""
    comps = rel.split("/")
    if len(comps) >= 4 and _is_supervisors(oer, comps[0]) and not os.path.isdir(os.path.join(oer, comps[0], comps[1])):
        return comps[1]
    return ""


def _is_supervisors(oe, c1):
    p = os.path.join(oe, c1)
    if os.path.isdir(p):
        return _samefile(p, os.path.join(oe, SUPERVISORS_DIR))
    return fold(c1) == SUPERVISORS_DIR


def same_place(a, b):
    """place_of の2つの結果が同じ置き場か（名前は NFC と casefold でそろえる）。"""
    if a is None or b is None:
        return a is None and b is None
    if not _samefile(a[0], b[0]) and a[0] != b[0]:
        return False
    ka = "sup" if a[1] in ("sup", "sup-new") else a[1]
    kb = "sup" if b[1] in ("sup", "sup-new") else b[1]
    return ka == kb and fold(a[2]) == fold(b[2])


def owned_name(name, board_name=""):
    """付け替えで移すファイルの集合（engine の oe_supervisor_owned_name と同じ決まり）の名前に当たるか。"""
    if not name or name.startswith(".") or "/" in name or any(ord(c) < 32 or ord(c) == 127 for c in name):
        return False
    if board_name and name == board_name:
        return True
    return name in OWNED_FIXED or bool(OWNED_RE.match(name))


def lock_oe(ws, wait=LOCK_WAIT_SEC):
    """<ws>/.oe のフォルダに fcntl.flock で排他のロックを取り、fd を返す。取れなければ LockBusy、確かめられなければ LockError。

    開く前と取ったあとで .oe の inode が同じことを確かめる（.oe を作り直したり symlink を切り替えたりしない前提）。
    """
    oe = os.path.join(ws, ".oe")
    try:
        st0 = os.stat(oe)
        fd = os.open(oe, os.O_RDONLY)
    except OSError as e:
        raise LockError("作業層（%s）を開けない (%s)" % (oe, e))
    deadline = time.monotonic() + wait
    while True:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except BlockingIOError:
            if time.monotonic() >= deadline:
                os.close(fd)
                raise LockBusy("判断ボードの書き込みのロック（%s）を %d 秒のうちに取れない。ほかの合わせ直し・台帳への書き込み・"
                               "統括の名前の付け替えが走っている。もう一度実行する" % (oe, wait))
            time.sleep(0.1)
        except OSError as e:
            os.close(fd)
            raise LockError("判断ボードの書き込みのロック（%s）を取れない (%s)" % (oe, e))
    try:
        st1 = os.fstat(fd)
        st2 = os.stat(oe)
    except OSError as e:
        os.close(fd)
        raise LockError("作業層（%s）を読めない (%s)" % (oe, e))
    if (st0.st_dev, st0.st_ino) != (st1.st_dev, st1.st_ino) or (st1.st_dev, st1.st_ino) != (st2.st_dev, st2.st_ino):
        os.close(fd)
        raise LockError("作業層（%s）がロックを取るあいだに入れ替わった。もう一度実行する" % oe)
    return fd


def unlock(fd):
    if fd is None:
        return
    try:
        os.close(fd)
    except OSError:
        pass


JOURNAL_PHASES = ("copying", "committed", "closed")


def journals(ws):
    """<ws>/.oe の付け替えの記録を [(lease_id, パス, 中身か None)] で返す（読めない記録は中身を None にする）。

    段（phase）が copying・committed・closed のどれでもない記録（段が無いものを含む）も、読めない記録と同じく None にする
    （engine の oe_rename_state はこの形を unknown として止まる。Copilot の指摘）。
    """
    out = []
    oe = os.path.join(ws, ".oe")
    try:
        names = sorted(os.listdir(oe))
    except OSError:
        return out
    for n in names:
        m = JOURNAL_RE.match(n)
        if not m:
            continue
        p = os.path.join(oe, n)
        data = None
        try:
            if os.path.isfile(p) and not os.path.islink(p):
                with open(p, encoding="utf-8") as f:
                    v = json.load(f)
                if isinstance(v, dict) and v.get("phase") in JOURNAL_PHASES:
                    data = v
        except (OSError, ValueError):
            data = None
        out.append((m.group(1), p, data))
    return out


def in_progress(j):
    """記録の段が copying か committed（読めない記録も途中と読む）なら True。"""
    return j is None or j.get("phase") in ("copying", "committed")


def journal_places(ws, j):
    """記録の元の置き場と新しい置き場を place_of と同じ形で返す。"""
    old = j.get("old_name") or ""
    new = j.get("new_name") or ""
    o = (ws, "root", "") if not old else (ws, "sup", old)
    n = (ws, "sup", new)
    return o, n


def journal_text(lid, path, j):
    """途中の付け替えの記録から、止まるときの文を作る（付け替えの途中であることと、誰が何を実行すれば解けるか）。"""
    if j is None:
        return ("統括の名前の付け替えの記録（%s）が読めないので、付け替えが途中かを確かめられない。記録の中身は jq . %s で"
                "確かめられる" % (path, path))
    old = j.get("old_name") or "名前なし"
    new = j.get("new_name") or "<新しい名前>"
    board = j.get("board") or "<席の宣言>"
    return ("統括の名前の付け替え（%s から %s へ・lease %s・段 %s）が途中で止まっている。付け替えている統括が "
            "oe register rename --name %s --board %s を実行すると、もとの名前に戻すか、付け替えを終える。自分のカードの key や"
            "番号を直す必要は無い" % (old, new, lid, j.get("phase"), new, board))


def moved_hint(ws, info, name):
    """閉じた印から、付け替えたあとの新しいパスを示す文を作る。名前を続けて付け替えていれば（a → b → c）、新しい置き場も
    また閉じているので、engine の oe_supervisor_moved_path と同じく、閉じていない置き場まで印をたどる（64回まで）。"""
    new = (info or {}).get("new_name") or ""
    if not new:
        return "新しい置き場は、閉じた印から読めない"
    np = os.path.join(ws, ".oe", SUPERVISORS_DIR, new, name)
    for _ in range(64):
        d = os.path.dirname(np)
        if not os.path.isdir(d):
            break
        nxt = closed_name(d, name)
        n2 = (nxt or {}).get("new_name") or ""
        if not n2:
            break
        np = os.path.join(ws, ".oe", SUPERVISORS_DIR, n2, name)
    return "新しいパスは %s" % np


def closed_info(dirpath):
    """置き場に閉じた印があれば、その中身（読めなければ空の dict）を返す。無ければ None。"""
    m = os.path.join(dirpath, CLOSED_MARK)
    if not os.path.lexists(m):
        return None
    try:
        with open(m, encoding="utf-8") as f:
            v = json.load(f)
        return v if isinstance(v, dict) else {}
    except (OSError, ValueError):
        return {}


def closed_name(dirpath, name):
    """置き場に閉じた印があり、名前が閉じた名前（印の一覧の名前か、移すファイルの集合の名前）に当たれば印の中身を返す。"""
    info = closed_info(dirpath)
    if info is None:
        return None
    fn = fold(name)
    if owned_name(fn):
        return info
    for c in info.get("closed") or []:
        if isinstance(c, str) and fold(c) == fn:
            return info
    return None
