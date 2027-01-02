#!/usr/bin/env python3
"""boardlock.py の検査（#727）。標準の unittest だけを使う。

走らせ方: python3 tests/test_boardlock.py （どの作業ディレクトリからでもよい）

見るもの:
  - 名前のそろえ方（NFC と casefold）と、移すファイルの集合の名前
  - 置き場の判定: .oe の直下・統括のフォルダ（一覧の綴り・まだ無いフォルダ）・.oe の中のほかの場所・作業層の外・symlink を通った .oe・
    まだ無い部分の ..。engine の lib（supervisor-dir.sh の oe_supervisor_place_of）があれば、同じパスで同じ答えになることも見る
  - .oe/ のフォルダに掛けるロック: 取れる・持っているあいだはほかが取れない・外せば取れる・待つ時間を過ぎれば LockBusy・
    作業層が無ければ LockError・取るあいだに .oe が入れ替われば LockError。lockf(1) の fd の形（engine が使う形）とも排他になる
  - 付け替えの記録の一覧（書きかけの一時ファイルは並べない・読めない記録は中身を None）と、途中かの判定
  - 閉じた印と、閉じた名前（集合の名前・一覧の名前・別の綴り・読めない印）
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

TESTS = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(TESTS)
sys.path.insert(0, SKILL)
import boardlock  # noqa: E402

# engine の lib があれば、置き場の判定を突き合わせる（hub の中で走らせるとき）。無ければその検査を飛ばす
ENGINE_SD = os.path.join(os.path.dirname(os.path.dirname(SKILL)), "..", "projects", "orchestration-engine", "lib",
                         "supervisor-dir.sh")
LOCKF = "/usr/bin/lockf"
L1 = "01ABCDEFGHJKMNPQRSTVWXYZ01"
L2 = "01ABCDEFGHJKMNPQRSTVWXYZ02"


class Base(unittest.TestCase):
    def setUp(self):
        self.td = tempfile.mkdtemp()
        self.rtd = os.path.realpath(self.td)
        self.ws = os.path.join(self.td, "ws")
        os.makedirs(os.path.join(self.ws, ".oe", "supervisors", "alpha"))
        os.makedirs(os.path.join(self.ws, "sub"))
        self.rws = os.path.join(self.rtd, "ws")

    def tearDown(self):
        shutil.rmtree(self.td, ignore_errors=True)


class TestNames(unittest.TestCase):
    def test_fold(self):
        self.assertEqual(boardlock.fold("Board.JSON"), "board.json")
        self.assertEqual(boardlock.fold("é"), boardlock.fold("é"))

    def test_owned_name(self):
        for n in ("handoff.md", "board.json", "board-ledger.jsonl", "board-merged.json", "board.closed.json",
                  "question-cockpit-12.json", "map-a.json", "page-map-x.html", "page-board.html", "page-board-v3.html"):
            self.assertTrue(boardlock.owned_name(n), n)
        for n in ("board.json.bak-1", ".board.json", "question-12.json", "notes.md", "a/board.json", "question-cockpit-a\nb.json"):
            self.assertFalse(boardlock.owned_name(n), n)
        self.assertTrue(boardlock.owned_name("START-HERE-x.md", "START-HERE-x.md"))
        self.assertFalse(boardlock.owned_name("START-HERE-x.md"))


class TestPlace(Base):
    def test_kinds(self):
        oe = os.path.join(self.ws, ".oe")
        self.assertEqual(boardlock.place_of(os.path.join(oe, "board.json")), (self.rws, "root", ""))
        self.assertEqual(boardlock.place_of(os.path.join(oe, "supervisors", "alpha", "b.json")), (self.rws, "sup", "alpha"))
        self.assertEqual(boardlock.place_of(os.path.join(oe, "supervisors", "beta", "b.json")), (self.rws, "sup-new", "beta"))
        self.assertEqual(boardlock.place_of(os.path.join(oe, "supervisors", "missing", "..", "alpha", "b.json")),
                         (self.rws, "sup", "alpha"))
        self.assertEqual(boardlock.place_of(os.path.join(oe, "supervisors", "alpha", "x", "b.json")), (self.rws, "oe-other", ""))
        self.assertEqual(boardlock.place_of(os.path.join(oe, "tmp", "x")), (self.rws, "oe-other", ""))
        self.assertIsNone(boardlock.place_of(os.path.join(self.ws, "sub", "x")))
        link = os.path.join(self.td, "oelink")
        os.symlink(oe, link)
        self.assertEqual(boardlock.place_of(os.path.join(link, "board.json")), (self.rws, "root", ""))
        with self.assertRaises(ValueError):
            boardlock.place_of(os.path.join(oe, "a\nb"))

    def test_oe_itself_is_symlink(self):
        """作業層の .oe 自体が symlink で、実体が .oe という名前の外にある形（#727・実装SO の1回目の指摘）。"""
        real = os.path.join(self.td, "oe-real")
        os.makedirs(os.path.join(real, "supervisors", "alpha"))
        ws2 = os.path.join(self.td, "ws2")
        os.makedirs(ws2)
        os.symlink(real, os.path.join(ws2, ".oe"))
        rws2 = os.path.join(self.rtd, "ws2")
        oe2 = os.path.join(ws2, ".oe")
        paths = {os.path.join(oe2, "board-ledger.jsonl"): (rws2, "root", ""),
                 os.path.join(oe2, "supervisors", "alpha", "b.json"): (rws2, "sup", "alpha"),
                 os.path.join(oe2, "supervisors", "beta", "b.json"): (rws2, "sup-new", "beta"),
                 os.path.join(real, "board-ledger.jsonl"): None}
        for p, want in paths.items():
            self.assertEqual(boardlock.place_of(p), want, p)
        sd = os.path.realpath(ENGINE_SD)
        if os.path.isfile(sd) and shutil.which("bash"):
            for p, want in paths.items():
                r = subprocess.run(["bash", "-c", '. "$1"; oe_supervisor_place_of "$2"', "_", sd, p], capture_output=True, text=True)
                got = None if r.returncode == 1 else tuple(r.stdout.rstrip("\n").split("\t"))
                self.assertEqual(got, want, "engine: " + p)

    def test_dotdot_after_symlinked_oe(self):
        """.oe 自体が symlink で、その先で `..` を通るパス。`..` を文字列のまま解決すると通った .oe を見失う（実装SO の2回目の指摘）。"""
        data = os.path.join(self.td, "data")
        store = os.path.join(data, "store")
        os.makedirs(store)
        os.symlink(store, os.path.join(data, "again"))
        ws3 = os.path.join(self.td, "ws3")
        os.makedirs(ws3)
        os.symlink(store, os.path.join(ws3, ".oe"))
        p = os.path.join(ws3, ".oe", "..", "again", "board-ledger.jsonl")
        want = (os.path.join(self.rtd, "ws3"), "root", "")
        self.assertEqual(os.path.realpath(p), os.path.join(self.rtd, "data", "store", "board-ledger.jsonl"))
        self.assertEqual(boardlock.place_of_target(p), want)
        sd = os.path.realpath(ENGINE_SD)
        if os.path.isfile(sd) and shutil.which("bash"):
            r = subprocess.run(["bash", "-c", '. "$1"; oe_supervisor_place_of "$2" "$3"', "_", sd, os.path.realpath(p), p],
                               capture_output=True, text=True)
            self.assertEqual(tuple(r.stdout.rstrip("\n").split("\t")), want, "engine")
        # まだ無いフォルダの `..` を通るパスは、解決したパスで .oe に届く（実装SO の3回目の指摘）
        q = os.path.join(ws3, "missing", "..", ".oe", "board-ledger.jsonl")
        self.assertEqual(boardlock.place_of_target(q), want)
        if os.path.isfile(sd) and shutil.which("bash"):
            r = subprocess.run(["bash", "-c", '. "$1"; oe_supervisor_place_of "$2" "$3"', "_", sd, os.path.realpath(q), q],
                               capture_output=True, text=True)
            self.assertEqual(tuple(r.stdout.rstrip("\n").split("\t")), want, "engine: missing/..")

    def test_file_symlink_from_inside_to_outside(self):
        """作業層の中から外を指すファイルの symlink は、外と読む（書く先の実体で決める・実装SO の2回目の指摘）。"""
        outside = os.path.join(self.td, "outside-ledger.jsonl")
        open(outside, "w").close()
        link = os.path.join(self.ws, ".oe", "board-ledger-link.jsonl")
        os.symlink(outside, link)
        self.assertIsNone(boardlock.place_of_target(link))
        inside = os.path.join(self.ws, ".oe", "board-ledger.jsonl")
        open(inside, "w").close()
        alias = os.path.join(self.td, "alias-ledger.jsonl")
        os.symlink(inside, alias)
        self.assertEqual(boardlock.place_of_target(alias), (self.rws, "root", ""))

    def test_new_supervisor_dir(self):
        oe = os.path.join(self.rws, ".oe")
        self.assertEqual(boardlock.new_supervisor_dir(self.rws, os.path.join(oe, "supervisors", "beta", "x", "b.json")), "beta")
        self.assertEqual(boardlock.new_supervisor_dir(self.rws, os.path.join(oe, "supervisors", "alpha", "x", "b.json")), "")
        self.assertEqual(boardlock.new_supervisor_dir(self.rws, os.path.join(oe, "supervisors", "beta", "b.json")), "")
        self.assertEqual(boardlock.new_supervisor_dir(self.rws, os.path.join(oe, "tmp", "x", "y")), "")

    def test_case_insensitive_fs(self):
        oe = os.path.join(self.ws, ".oe")
        if not os.path.isdir(os.path.join(self.ws, ".OE")):
            self.skipTest("大文字と小文字を区別する作業層")
        self.assertEqual(boardlock.place_of(os.path.join(self.ws, ".OE", "BOARD.JSON")), (self.rws, "root", ""))
        self.assertEqual(boardlock.place_of(os.path.join(oe, "SUPERVISORS", "Alpha", "b.json")), (self.rws, "sup", "alpha"))

    def test_same_place(self):
        a = (self.rws, "sup", "Alpha")
        self.assertTrue(boardlock.same_place(a, (self.rws, "sup-new", "alpha")))
        self.assertFalse(boardlock.same_place(a, (self.rws, "root", "")))
        self.assertFalse(boardlock.same_place(a, (self.rws, "sup", "beta")))
        self.assertTrue(boardlock.same_place(None, None))
        self.assertFalse(boardlock.same_place(a, None))

    def test_matches_engine_lib(self):
        sd = os.path.realpath(ENGINE_SD)
        if not os.path.isfile(sd) or not shutil.which("bash"):
            self.skipTest("engine の lib が無い")
        oe = os.path.join(self.ws, ".oe")
        link = os.path.join(self.td, "oelink")
        os.symlink(oe, link)
        paths = [os.path.join(oe, "board.json"), os.path.join(oe, "supervisors", "alpha", "b.json"),
                 os.path.join(oe, "SUPERVISORS", "Alpha", "b.json"), os.path.join(oe, "supervisors", "beta", "b.json"),
                 os.path.join(oe, "supervisors", "beta", "x", "b.json"), os.path.join(oe, "Supervisors", "gamma", "b.json"),
                 os.path.join(oe, "tmp", "x"), os.path.join(self.ws, "sub", "x"), os.path.join(link, "board.json"),
                 os.path.join(oe, "supervisors", "alpha", "..", "beta", "b.json"),
                 os.path.join(oe, "supervisors", "missing", "..", "alpha", "b.json"), oe]
        for p in paths:
            r = subprocess.run(["bash", "-c", '. "$1"; oe_supervisor_place_of "$2"', "_", sd, p], capture_output=True, text=True)
            got = None if r.returncode == 1 else tuple(r.stdout.rstrip("\n").split("\t"))
            self.assertEqual(boardlock.place_of(p), got, p)


class TestLock(Base):
    def lockf_try(self, path, mode="<"):
        """engine と同じ lockf(1) の fd の形で、ほかのプロセスから試す。rc を返す（0 取れた・75 ほかが持っている）。"""
        r = subprocess.run(["bash", "-c", 'exec 8%s"$1" || exit 2; "$2" -s -t 0 8' % mode, "_", path, LOCKF])
        return r.returncode

    def test_lock_and_release(self):
        fd = boardlock.lock_oe(self.ws, wait=0)
        try:
            with self.assertRaises(boardlock.LockBusy):
                boardlock.lock_oe(self.ws, wait=0.3)
        finally:
            boardlock.unlock(fd)
        fd2 = boardlock.lock_oe(self.ws, wait=0)
        boardlock.unlock(fd2)

    def test_missing_ws(self):
        with self.assertRaises(boardlock.LockError):
            boardlock.lock_oe(os.path.join(self.td, "nows"), wait=0)

    def test_swapped_oe(self):
        real_stat = os.stat
        calls = {"n": 0}

        def fake_stat(p, *a, **k):
            st = real_stat(p, *a, **k)
            if p == os.path.join(self.ws, ".oe"):
                calls["n"] += 1
                if calls["n"] >= 2:
                    return os.stat_result((st.st_mode, st.st_ino + 1) + tuple(st)[2:])
            return st

        with mock.patch.object(boardlock.os, "stat", side_effect=fake_stat):
            with self.assertRaises(boardlock.LockError):
                boardlock.lock_oe(self.ws, wait=0)
        fd = boardlock.lock_oe(self.ws, wait=0)
        boardlock.unlock(fd)

    def test_exclusive_with_lockf(self):
        if not os.access(LOCKF, os.X_OK):
            self.skipTest("lockf(1) が無い")
        oe = os.path.join(self.ws, ".oe")
        fd = boardlock.lock_oe(self.ws, wait=0)
        try:
            self.assertEqual(self.lockf_try(oe), 75)
        finally:
            boardlock.unlock(fd)
        self.assertEqual(self.lockf_try(oe), 0)
        ready = os.path.join(self.td, "ready")
        # 最後は exec sleep にする。bash 3.2 は -c の最後のコマンドを exec しないので、exec が無いと p.kill() が bash だけを
        # 殺し、fd 8 を受け継いだ sleep がロックを持ったまま残る。
        p = subprocess.Popen(["bash", "-c", 'exec 8<"$1" || exit 2; "$2" -s -t 0 8 || exit 3; : > "$3"; exec sleep 3',
                              "_", oe, LOCKF, ready])
        try:
            for _ in range(50):
                if os.path.exists(ready):
                    break
                time.sleep(0.1)
            with self.assertRaises(boardlock.LockBusy):
                boardlock.lock_oe(self.ws, wait=0.3)
        finally:
            p.kill()
            p.wait()
        fd = boardlock.lock_oe(self.ws, wait=2)
        boardlock.unlock(fd)


class TestJournal(Base):
    def jpath(self, lid):
        return os.path.join(self.ws, ".oe", boardlock.JOURNAL_PREFIX + lid + ".json")

    def test_list(self):
        with open(self.jpath(L1), "w") as f:
            json.dump({"nonce": "n", "phase": "copying", "old_name": "", "new_name": "alpha"}, f)
        with open(self.jpath(L2) + ".tmp.99.1", "w") as f:
            f.write('{"nonce":"half')
        with open(os.path.join(self.ws, ".oe", boardlock.JOURNAL_PREFIX + "bad.json"), "w") as f:
            f.write("{}")
        js = boardlock.journals(self.ws)
        self.assertEqual([j[0] for j in js], [L1])
        self.assertEqual(js[0][2]["new_name"], "alpha")
        with open(self.jpath(L2), "w") as f:
            f.write("broken")
        js = boardlock.journals(self.ws)
        self.assertEqual([(j[0], j[2] is None) for j in js], [(L1, False), (L2, True)])

    def test_in_progress_and_places(self):
        self.assertTrue(boardlock.in_progress(None))
        self.assertTrue(boardlock.in_progress({"phase": "copying"}))
        self.assertTrue(boardlock.in_progress({"phase": "committed"}))
        self.assertFalse(boardlock.in_progress({"phase": "closed"}))
        o, n = boardlock.journal_places(self.rws, {"old_name": "", "new_name": "beta"})
        self.assertEqual(o, (self.rws, "root", ""))
        self.assertEqual(n, (self.rws, "sup", "beta"))
        o, _ = boardlock.journal_places(self.rws, {"old_name": "alpha", "new_name": "beta"})
        self.assertEqual(o, (self.rws, "sup", "alpha"))


class TestClosed(Base):
    def test_closed(self):
        d = os.path.join(self.ws, ".oe")
        self.assertIsNone(boardlock.closed_info(d))
        self.assertIsNone(boardlock.closed_name(d, "board.json"))
        with open(os.path.join(d, boardlock.CLOSED_MARK), "w") as f:
            json.dump({"new_name": "engine", "closed": ["START-HERE-x.md"]}, f)
        self.assertEqual(boardlock.closed_name(d, "board.json")["new_name"], "engine")
        self.assertIsNotNone(boardlock.closed_name(d, "BOARD-LEDGER.JSONL"))
        self.assertIsNotNone(boardlock.closed_name(d, "start-here-X.md"))
        self.assertIsNone(boardlock.closed_name(d, "ws48.md"))
        with open(os.path.join(d, boardlock.CLOSED_MARK), "w") as f:
            f.write("broken")
        self.assertEqual(boardlock.closed_name(d, "board.json"), {})
        self.assertIsNone(boardlock.closed_name(d, "START-HERE-x.md"))

    def test_moved_hint_follows_chain(self):
        """名前を続けて付け替えたとき（a → b → c）、新しいパスは閉じていない置き場まで印をたどる（実装SO の1回目の指摘）。"""
        sd = os.path.join(self.ws, ".oe", "supervisors")
        for n in ("a", "b", "c"):
            os.makedirs(os.path.join(sd, n), exist_ok=True)
        for d, new in (("a", "b"), ("b", "c")):
            with open(os.path.join(sd, d, boardlock.CLOSED_MARK), "w") as f:
                json.dump({"new_name": new}, f)
        want = "新しいパスは %s" % os.path.join(self.rws, ".oe", "supervisors", "c", "board.json")
        self.assertEqual(boardlock.moved_hint(self.rws, {"new_name": "b"}, "board.json"), want)
        with open(os.path.join(sd, "c", boardlock.CLOSED_MARK), "w") as f:
            json.dump({"new_name": "a"}, f)
        self.assertTrue(boardlock.moved_hint(self.rws, {"new_name": "b"}, "board.json").startswith("新しいパスは "), "輪でも止まる")


if __name__ == "__main__":
    unittest.main()
