#!/usr/bin/env python3
"""supervisor_rename_files.py — 統括の名前の付け替え（#727）のファイルの操作（lib/supervisor-rename.sh から呼ぶ・直接実行しない）

設計の正本は projects/orchestration-engine/docs/plans/2026-12-10-plan-727-supervisor-rename.md の DJ-3。
ロックは呼ぶ側のシェルが持ち、このプロセスは fd を受け継ぐ（書き終えるまでロックが残る）。

  copy <work_dir> <nonce> <old_dir> <名前の JSON 配列>
      作業用のフォルダを作り、回ごとの印を置き、ファイルを1つずつ写し（shutil.copy2・cp -p と同じく時刻と権限を写す）、
      元と写しのハッシュが同じことを確かめて、{名前: sha256} を出す。rc 0 / 1 写せないか食い違った
  move <work_dir> <new_dir> <nonce>
      作業用のフォルダを rename(2) で新しい置き場へ移し、移し先の印の nonce を確かめる。rc 0 / 1 移せない / 2 印が違う
  check <old_dir> <記録の JSON> <名前の JSON 配列>
      手順5。元の置き場の集合の名前（渡された配列）が記録の一覧と同じか、元のファイルが記録のハッシュのままかを見る。
      rc 0 / 1 増えたか書き換わった（理由を JSON で出す）
  rollback <supervisors_dir> <work_dir> <new_dir> <nonce> <記録の JSON>
      境の前の戻し方。移し先の印の nonce が同じなら名前を作業用のフォルダへ戻し、作業用のフォルダの中の記録に書いた
      ファイルと印を1つずつ消して rmdir する。記録に無いファイルがあれば消さずに rc 3。.oe/supervisors/ が前に無かったなら
      空のときだけ rmdir する。rc 0 / 3 記録に無いファイルがある / 1 そのほかの失敗
  close <old_dir> <new_dir> <新しい名前> <lease_id> <記録の JSON> <名前の JSON 配列>
      手順8。元のファイルを1つずつ閉じ、全部閉じたら閉じた印を置く。結果を JSON で出す。
      rc 0 閉じた / 4 両方が変わったファイルがある（閉じた印を置かない） / 1 そのほかの失敗

試験用の差し替え: 呼ぶ側が OE_SR_HOOKS=1 を渡したときだけ（置き場が既定でないとき）、OE_SUPERVISOR_RENAME_CRASH_AT と
OE_SUPERVISOR_RENAME_FAIL_AT を読む。落ちる形は、呼んだシェルとこのプロセスを SIGKILL で止める。
"""
import hashlib
import json
import os
import shutil
import signal
import sys
import time

MARK = ".supervisor-rename-op"
CLOSED_MARK = ".renamed-to"
TMP_PREFIX = ".supervisor-rename-tmp-"


def hooks_on():
    return os.environ.get("OE_SR_HOOKS") == "1"


def crash_at(point):
    """試験用の差し替え: 付け替えの bash（OE_SR_SHELL_PID）を SIGKILL で落とし、自分も終わる。bash 3.2 は $(...) の中の
    コマンドをサブシェルの子として起こすので、親（getppid）は付け替えの bash でないことがある。pid は bash から受け取る。"""
    if hooks_on() and os.environ.get("OE_SUPERVISOR_RENAME_CRASH_AT") == point:
        try:
            pid = int(os.environ.get("OE_SR_SHELL_PID") or os.getppid())
            os.kill(pid, signal.SIGKILL)
        finally:
            os._exit(137)


def fail_at(point):
    return hooks_on() and os.environ.get("OE_SUPERVISOR_RENAME_FAIL_AT") == point


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def regular(path):
    return os.path.isfile(path) and not os.path.islink(path)


def out(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")


def err(msg):
    sys.stderr.write(msg + "\n")


def read_mark(d):
    try:
        with open(os.path.join(d, MARK), encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return None


def cmd_copy(work, nonce, old_dir, names):
    try:
        os.mkdir(work, 0o700)
    except OSError as e:
        err("作業用のフォルダ（%s）を作れない: %s" % (work, e))
        return 1
    crash_at("3w")
    with open(os.path.join(work, MARK), "w", encoding="utf-8") as f:
        f.write(nonce + "\n")
    hashes = {}
    for i, n in enumerate(names):
        src = os.path.join(old_dir, n)
        dst = os.path.join(work, n)
        if not regular(src):
            err("写すファイル（%s）が通常のファイルでない" % src)
            return 1
        shutil.copy2(src, dst, follow_symlinks=False)
        if i == 0:
            crash_at("3c")
            if fail_at("3c"):
                err("試験用の差し替えで、写す途中で止めた")
                return 1
        a, b = sha256(src), sha256(dst)
        if a != b:
            err("写したファイル（%s）の中身が元と違う。写すあいだに元が書き換わった" % n)
            return 1
        hashes[n] = b
    # 作業用のフォルダは写すあいだ 0700 で作る。写し終えたら、新しい置き場になるフォルダの許可を元の置き場にそろえる
    # （実装SO の1回目の指摘）。持ち主（付け替えを実行する人）の読み書きと実行は残す。このあとも、境の前に戻すときと手順8で
    # このフォルダに書くので、元の置き場の持ち主の許可が欠けていても書けるようにする（実装SO の2回目の指摘）。
    try:
        os.chmod(work, (os.stat(old_dir).st_mode & 0o7777) | 0o700)
    except OSError as e:
        err("作業用のフォルダ（%s）の許可を元の置き場にそろえられない: %s" % (work, e))
        return 1
    out(hashes)
    return 0


def cmd_move(work, new_dir, nonce):
    try:
        os.rename(work, new_dir)
    except OSError as e:
        err("作業用のフォルダを %s へ移せない: %s" % (new_dir, e))
        return 1
    if read_mark(new_dir) != nonce:
        err("移し先（%s）の回ごとの印が、この回のものでない" % new_dir)
        return 2
    return 0


def cmd_check(old_dir, journal, names):
    files = journal.get("files") or []
    hashes = journal.get("hashes") or {}
    extra = sorted(set(names) - set(files))
    changed = []
    for n in files:
        p = os.path.join(old_dir, n)
        if not regular(p) or sha256(p) != hashes.get(n):
            changed.append(n)
    out({"extra": extra, "changed": changed})
    return 1 if (extra or changed) else 0


def cmd_rollback(sup_dir, work, new_dir, nonce, journal):
    files = set(journal.get("files") or [])
    if os.path.isdir(new_dir) and not os.path.islink(new_dir) and read_mark(new_dir) == nonce \
            and not os.path.lexists(work):
        try:
            os.rename(new_dir, work)
        except OSError as e:
            err("新しい置き場（%s）を作業用のフォルダへ戻せない: %s" % (new_dir, e))
            return 1
    crash_at("rb")
    if os.path.lexists(work):
        if not os.path.isdir(work) or os.path.islink(work):
            err("作業用のフォルダ（%s）がフォルダでない" % work)
            return 1
        names = os.listdir(work)
        unknown = sorted(n for n in names if n != MARK and n not in files)
        if unknown:
            out({"unknown": unknown, "work_dir": work})
            return 3
        for n in names:
            if n != MARK:
                os.unlink(os.path.join(work, n))
        if os.path.lexists(os.path.join(work, MARK)):
            os.unlink(os.path.join(work, MARK))
        os.rmdir(work)
    if journal.get("supervisors_existed") is False and os.path.isdir(sup_dir) and not os.path.islink(sup_dir):
        try:
            os.rmdir(sup_dir)
        except OSError:
            pass
    return 0


def place_new(src, new_path, tmp, want_hash=None, keep_hash=None):
    """src を tmp に写して確かめ、new_path を置く（keep_hash なら、置き換える直前に new_path がまだその中身かを見る）。"""
    shutil.copy2(src, tmp, follow_symlinks=False)
    h = sha256(tmp)
    if h != sha256(src) or (want_hash is not None and h != want_hash):
        os.unlink(tmp)
        return False
    crash_at("8c")
    if keep_hash is None:
        try:
            os.link(tmp, new_path)
        except OSError:
            os.unlink(tmp)
            return False
        os.unlink(tmp)
        return True
    if not regular(new_path) or sha256(new_path) != keep_hash:
        os.unlink(tmp)
        return False
    os.rename(tmp, new_path)
    return True


def close_one(orig, closed):
    os.link(orig, closed)
    crash_at("8l")
    os.unlink(orig)


def cmd_close(old_dir, new_dir, new_name, lid, journal, names):
    nonce = journal.get("nonce") or ""
    files = list(journal.get("files") or [])
    hashes = journal.get("hashes") or {}
    if nonce:
        for n in os.listdir(new_dir):
            if n.startswith(TMP_PREFIX + nonce + "-"):
                os.unlink(os.path.join(new_dir, n))
    todo = list(files) + sorted(n for n in set(names) if n not in set(files))
    res = {"closed": [], "already": [], "missing_orig": [], "copied": [], "recopied": [], "conflicts": []}
    done = 0
    for n in todo:
        orig = os.path.join(old_dir, n)
        closed = os.path.join(old_dir, "%s.renamed-to-%s" % (n, new_name))
        newp = os.path.join(new_dir, n)
        tmp = os.path.join(new_dir, "%s%s-%s" % (TMP_PREFIX, nonce, n))
        in_j = n in hashes
        o_ex, c_ex, n_ex = os.path.lexists(orig), os.path.lexists(closed), os.path.lexists(newp)
        if o_ex and c_ex:
            if os.path.samefile(orig, closed):
                # 閉じる途中（link と unlink のあいだ）で落ちた形。新しい置き場が元と同じか、元が記録のハッシュのまま
                # （新しい置き場だけが変わった形で閉じていた）なら、下の通常の分岐と同じく閉じる（Copilot の指摘）。
                if n_ex and regular(newp) and regular(orig) and (
                        sha256(newp) == sha256(orig) or (in_j and sha256(orig) == hashes.get(n))):
                    os.unlink(orig)
                    res["closed"].append(n)
                    continue
                res["conflicts"].append({"name": n, "reason": "link-but-new-differs"})
                continue
            res["conflicts"].append({"name": n, "reason": "closed-name-exists"})
            continue
        if not n_ex:
            if not in_j and o_ex and regular(orig):
                if not place_new(orig, newp, tmp):
                    res["conflicts"].append({"name": n, "reason": "copy-failed"})
                    continue
                res["copied"].append(n)
                n_ex = True
            else:
                res["conflicts"].append({"name": n, "reason": "new-missing"})
                continue
        if not o_ex:
            if c_ex:
                res["already"].append(n)
            else:
                res["missing_orig"].append(n)
            continue
        if not regular(orig) or not regular(newp):
            res["conflicts"].append({"name": n, "reason": "not-regular"})
            continue
        ho, hn = sha256(orig), sha256(newp)
        if ho == hn:
            close_one(orig, closed)
        elif in_j and hn == hashes.get(n):
            if not place_new(orig, newp, tmp, keep_hash=hashes.get(n)):
                res["conflicts"].append({"name": n, "reason": "recopy-failed"})
                continue
            res["recopied"].append(n)
            close_one(orig, closed)
        elif in_j and ho == hashes.get(n):
            close_one(orig, closed)
        else:
            res["conflicts"].append({"name": n, "reason": "both-changed"})
            continue
        res["closed"].append(n)
        done += 1
        if done == 1:
            crash_at("8p")
    if res["conflicts"]:
        out(res)
        return 4
    prev = {}
    try:
        with open(os.path.join(old_dir, CLOSED_MARK), encoding="utf-8") as f:
            v = json.load(f)
        if isinstance(v, dict):
            prev = v
    except (OSError, ValueError):
        prev = {}
    names_closed = sorted(set(prev.get("closed") or []) | set(res["closed"]) | set(res["already"]) | set(files))
    mark = {"new_name": new_name, "lease_id": lid,
            "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "closed": names_closed}
    tmpm = os.path.join(old_dir, "%s.tmp.%d" % (CLOSED_MARK, os.getpid()))
    with open(tmpm, "w", encoding="utf-8") as f:
        f.write(json.dumps(mark, ensure_ascii=False) + "\n")
    os.rename(tmpm, os.path.join(old_dir, CLOSED_MARK))
    out(res)
    return 0


def main(argv):
    if len(argv) < 2:
        err("usage: supervisor_rename_files.py <copy|move|check|rollback|close> ...")
        return 2
    op, a = argv[1], argv[2:]
    try:
        if op == "copy" and len(a) == 4:
            return cmd_copy(a[0], a[1], a[2], json.loads(a[3]))
        if op == "move" and len(a) == 3:
            return cmd_move(a[0], a[1], a[2])
        if op == "check" and len(a) == 3:
            return cmd_check(a[0], json.loads(a[1]), json.loads(a[2]))
        if op == "rollback" and len(a) == 5:
            return cmd_rollback(a[0], a[1], a[2], a[3], json.loads(a[4]))
        if op == "close" and len(a) == 6:
            return cmd_close(a[0], a[1], a[2], a[3], json.loads(a[4]), json.loads(a[5]))
    except (OSError, ValueError) as e:
        err("%s が失敗した: %s" % (op, e))
        return 1
    err("supervisor_rename_files.py: 呼び方の誤り（%s）" % op)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
