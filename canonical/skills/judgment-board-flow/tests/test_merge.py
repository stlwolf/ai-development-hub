#!/usr/bin/env python3
"""merge.py の検査（#671）。標準の unittest だけを使う。

走らせ方: python3 tests/test_merge.py （どの作業ディレクトリからでもよい）

見るもの:
  - データが1つなら、合わせた結果は元と同じ中身（統括が1人のときのページを変えない）
  - 2つ以上なら、部品のある統括ごとにタブを1つ置き（段は1つ）、その統括の部品を元の並びのまま入れ、build.py check を通る（#724）
  - 部品のある統括が1人だけならタブを置かない・1人もいなければ止まる・ヘッダーは --header の統括から取る
  - タブの key は名前から作り、形に収まって重ならず、統括を足しても変わらない・表の key は前置きを付けて付け直す・
    カードの key は付け直さない
  - カードの key と Q の番号が統括どうしで重なれば止まる
  - やめた統括（board.closed.json）は合わせない
  - 番号は共有のカウンタからロックの中で振り、使った番号より小さい番号を振らない・同時に振っても重ならない
  - 最新の URL は全員の台帳の published の最も新しいもの。同じ時刻に URL か version の違うものがあれば決まらない（#727）
  - #727: 判断ボードの書き込みのロックを待ち、取れなければ止まる。merge は付け替えが途中で止まっているとき・閉じた置き場に
    データか台帳があるとき・--header の統括のデータが無いとき・出力のパスが閉じた置き場か別のワークスペースの作業層か
    まだ無い統括のフォルダにあるとき・出力の名前が . で始まるときに止まる。build.py check はロックを外してから写しに当てる
"""

import contextlib
import copy
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from unittest import mock

TESTS = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(TESTS)
MERGE_PY = os.path.join(SKILL, "merge.py")
EXAMPLE = os.path.join(os.path.dirname(SKILL), "html-one-pager", "examples", "board.json")
BUILD_PY = os.path.join(os.path.dirname(SKILL), "html-one-pager", "build.py")
sys.path.insert(0, SKILL)
import merge as merge_mod  # noqa: E402
TAB_KEY_RE = re.compile(r"[a-z][a-z0-9]{0,19}")  # html-one-pager の build.py の TAB_KEY_RE と同じ形
L1 = "01ABCDEFGHJKMNPQRSTVWXYZ01"
HOLD_PY = """import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_RDONLY)
fcntl.flock(fd, fcntl.LOCK_EX)
open(sys.argv[2], "w").close()
time.sleep(float(sys.argv[3]))
"""


def hold_lock(oe, ready, secs):
    """別のプロセスで <ws>/.oe に flock を掛け、持ったことを確かめてから返す（#727）。"""
    p = subprocess.Popen([sys.executable, "-c", HOLD_PY, oe, ready, str(secs)])
    for _ in range(200):
        if os.path.exists(ready):
            break
        time.sleep(0.05)
    return p


def run(*args):
    r = subprocess.run([sys.executable, MERGE_PY] + list(args), capture_output=True, text=True)
    return r.returncode, r.stdout, r.stderr


def example():
    with open(EXAMPLE, encoding="utf-8") as f:
        return json.load(f)


def shifted(data, prefix, offset):
    """見本のカードの key に前置きを付け、Q と候補の番号をずらした、別の統括のデータを作る。"""
    d = copy.deepcopy(data)

    def fix(s):
        s = re.sub(r"(?<![A-Za-z0-9_./#-])Q(\d+)", lambda m: "Q%d" % (int(m.group(1)) + offset), s)
        return re.sub(r"候補(\d+)", lambda m: "候補%d" % (int(m.group(1)) + offset), s)

    def walk(x):
        if isinstance(x, dict):
            return {k: walk(v) for k, v in x.items()}
        if isinstance(x, list):
            return [walk(v) for v in x]
        return fix(x) if isinstance(x, str) else x

    d = walk(d)
    for s in d["sections"]:
        if s["type"] == "decisions":
            for c in s["cards"]:
                c["key"] = prefix + c["key"]
                if "select" in c and "tables" in c["select"]:
                    c["select"]["tables"] = [prefix + t for t in c["select"]["tables"]]
        if s["type"] == "table" and s.get("key"):
            s["key"] = prefix + s["key"]
    return d


class Workspace:
    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.ws = self.tmp.name
        os.makedirs(os.path.join(self.ws, ".oe"))

    def put(self, name, data, filename="board.json"):
        d = os.path.join(self.ws, ".oe") if not name else os.path.join(self.ws, ".oe", "supervisors", name)
        os.makedirs(d, exist_ok=True)
        p = os.path.join(d, filename)
        with open(p, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=1)
        return p

    def ledger(self, name, events):
        d = os.path.join(self.ws, ".oe") if not name else os.path.join(self.ws, ".oe", "supervisors", name)
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "board-ledger.jsonl"), "a", encoding="utf-8") as f:
            for ev in events:
                f.write(json.dumps(ev, ensure_ascii=False) + "\n")

    def merged(self, name=""):
        d = os.path.join(self.ws, ".oe") if not name else os.path.join(self.ws, ".oe", "supervisors", name)
        with open(os.path.join(d, "board-merged.json"), encoding="utf-8") as f:
            return json.load(f)

    def close(self):
        self.tmp.cleanup()


class TestMerge(unittest.TestCase):
    def setUp(self):
        self.w = Workspace()

    def tearDown(self):
        self.w.close()

    def test_no_data(self):
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 1)
        self.assertIn("1つも無い", err)

    def test_single_is_identical(self):
        p = self.w.put("", example())
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 0, err)
        with open(p, encoding="utf-8") as f, open(os.path.join(self.w.ws, ".oe", "board-merged.json"), encoding="utf-8") as g:
            self.assertEqual(f.read(), g.read())

    def test_single_named_is_identical(self):
        p = self.w.put("beta", example())
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 0, err)
        with open(p, encoding="utf-8") as f, open(os.path.join(self.w.ws, ".oe", "board-merged.json"), encoding="utf-8") as g:
            self.assertEqual(f.read(), g.read())

    def test_two_supervisors_one_tab_each(self):
        a = example()
        b = shifted(example(), "sup_beta_", 100)
        self.w.put("", a)
        self.w.put("beta", b)
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 0, err)
        m = self.w.merged()
        # 段は1つ（row を書かない）で、統括ごとにタブが1つ。key は名前から作る（#724）
        self.assertEqual(m["tabs"], [{"key": "s0", "label": "統括（名前なし）"}, {"key": "sbeta", "label": "統括 beta"}])
        # 各タブには、その統括の部品（判定カードの節と表）が元の並びのまま入る
        def shape(secs, prefix=""):
            return [(s["type"], s.get("title"), s.get("key") and s["key"][len(prefix):]) for s in secs]
        for key, prefix, src in (("s0", "t1_", a), ("sbeta", "t2_", b)):
            got = [s for s in m["sections"] if s["tab"] == key]
            self.assertTrue(all(s["key"].startswith(prefix) for s in got if s.get("key")))
            self.assertEqual(shape(got, prefix), shape(src["sections"]))
        self.assertEqual([s["tab"] for s in m["sections"]], ["s0"] * len(a["sections"]) + ["sbeta"] * len(b["sections"]))
        # カードの key は付け直さない・表の key は位置の前置き・選び方の tables も同じに直す
        keys = [c["key"] for s in m["sections"] if s["type"] == "decisions" for c in s["cards"]]
        self.assertIn("rollback_window", keys)
        self.assertIn("sup_beta_rollback_window", keys)
        tables = [s.get("key") for s in m["sections"] if s["type"] == "table" and s.get("key")]
        self.assertIn("t1_trial_shops", tables)
        self.assertIn("t2_sup_beta_trial_shops", tables)
        sel = [c["select"]["tables"] for s in m["sections"] if s["type"] == "decisions" for c in s["cards"] if "select" in c]
        self.assertIn(["t1_trial_shops"], sel)
        self.assertIn(["t2_sup_beta_trial_shops"], sel)

    def test_only_one_with_parts_has_no_tabs(self):
        empty = example()
        empty["sections"] = []
        empty["title"] = "部品の無い統括の判断ボード"
        b = shifted(example(), "sup_beta_", 100)
        self.w.put("", empty)
        self.w.put("beta", b)
        rc, _, err = run("merge", self.w.ws)          # build.py check まで通る
        self.assertEqual(rc, 0, err)
        m = self.w.merged()
        self.assertNotIn("tabs", m)
        self.assertFalse(any("tab" in s for s in m["sections"]))
        # ヘッダーは部品が0でも --header の統括（既定は先頭の名前なし）から取る。表の key の前置きはデータの並びの位置
        self.assertEqual(m["title"], "部品の無い統括の判断ボード")
        self.assertIn("t2_sup_beta_trial_shops", [s.get("key") for s in m["sections"] if s["type"] == "table"])
        self.assertEqual(len(m["sections"]), len(b["sections"]))

    def test_none_with_parts_stops(self):
        for name in ("", "beta"):
            d = example()
            d["sections"] = []
            self.w.put(name, d)
        rc, _, err = run("merge", self.w.ws, "--no-check")
        self.assertEqual(rc, 1)
        self.assertIn("1人もいない", err)

    def test_tab_keys_fit_and_do_not_collide(self):
        names = ["", "pages", "a" * 19, "a" * 20, "b" * 24, "a-b", "ab", "x-" + "y" * 22]
        keys = [merge_mod.tab_key(n) for n in names]
        for n, k in zip(names, keys):
            self.assertTrue(TAB_KEY_RE.fullmatch(k), (n, k))
            self.assertTrue(merge_mod.valid_name(n) or n == "", n)
        self.assertEqual(len(set(keys)), len(keys))
        self.assertEqual(keys[:3], ["s0", "spages", "s" + "a" * 19])

    def test_tab_keys_do_not_move_when_a_supervisor_is_added(self):
        self.w.put("", example())
        self.w.put("pages", shifted(example(), "sup_pages_", 100))
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 0, err)
        before = {t["label"]: t["key"] for t in self.w.merged()["tabs"]}
        self.w.put("docs", shifted(example(), "sup_docs_", 200))   # 名前の並びで pages より前に入る
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 0, err)
        after = {t["label"]: t["key"] for t in self.w.merged()["tabs"]}
        self.assertEqual(len(after), 3)
        for label, key in before.items():
            self.assertEqual(after[label], key)

    def test_tab_key_overlap_stops(self):
        self.w.put("", example())
        self.w.put("beta", shifted(example(), "sup_beta_", 100))
        with mock.patch.object(merge_mod, "tab_key", lambda name: "same"):
            with self.assertRaises(merge_mod.Bad) as cm:
                merge_mod.merge(self.w.ws)
        self.assertIn("重なる", str(cm.exception))

    def test_header_from_named(self):
        a = example()
        b = shifted(example(), "sup_beta_", 100)
        b["title"] = "統括 beta の判断ボード"
        self.w.put("", a)
        self.w.put("beta", b)
        rc, _, err = run("merge", self.w.ws, "--header", "beta")
        self.assertEqual(rc, 0, err)
        # 合わせたデータは出し直す統括の置き場に書く（2人がほぼ同時に合わせても上書きし合わない・Copilot の指摘）
        self.assertEqual(self.w.merged("beta")["title"], "統括 beta の判断ボード")
        self.assertFalse(os.path.exists(os.path.join(self.w.ws, ".oe", "board-merged.json")))
        rc, _, _ = run("merge", self.w.ws, "--header", "gamma", "--no-check")
        self.assertEqual(rc, 1)

    def test_key_collision_stops(self):
        self.w.put("", example())
        self.w.put("beta", shifted(example(), "", 100))   # カードの key が同じ
        rc, out, err = run("merge", self.w.ws)
        self.assertEqual(rc, 1)
        self.assertIn("E-C1", out + err)

    def test_number_collision_stops(self):
        self.w.put("", example())
        self.w.put("beta", shifted(example(), "sup_beta_", 0))   # 番号が同じ
        rc, out, err = run("merge", self.w.ws)
        self.assertEqual(rc, 1)
        self.assertIn("E-I2", out + err)

    def test_closed_supervisor_is_not_merged(self):
        p = self.w.put("", example())
        self.w.put("beta", shifted(example(), "sup_beta_", 100), filename="board.closed.json")
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 0, err)
        with open(p, encoding="utf-8") as f, open(os.path.join(self.w.ws, ".oe", "board-merged.json"), encoding="utf-8") as g:
            self.assertEqual(f.read(), g.read())

    def test_bad_folder_name_is_ignored(self):
        p = self.w.put("", example())
        d = os.path.join(self.w.ws, ".oe", "supervisors", "Bad_Name")
        os.makedirs(d)
        with open(os.path.join(d, "board.json"), "w", encoding="utf-8") as f:
            json.dump(example(), f)
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 0, err)
        with open(p, encoding="utf-8") as f, open(os.path.join(self.w.ws, ".oe", "board-merged.json"), encoding="utf-8") as g:
            self.assertEqual(f.read(), g.read())

    def test_reserved_folder_names_are_ignored(self):
        p = self.w.put("", example())
        for bad in ("cockpit", "i900"):
            d = os.path.join(self.w.ws, ".oe", "supervisors", bad)
            os.makedirs(d)
            with open(os.path.join(d, "board.json"), "w", encoding="utf-8") as f:
                json.dump(shifted(example(), "sup_x_", 500), f)
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 0, err)
        with open(p, encoding="utf-8") as f, open(os.path.join(self.w.ws, ".oe", "board-merged.json"), encoding="utf-8") as g:
            self.assertEqual(f.read(), g.read())

    def test_answered_input_stops(self):
        a = example()
        a["status"] = "answered"
        a["answers"] = {}
        self.w.put("", a)
        self.w.put("beta", shifted(example(), "sup_beta_", 100))
        rc, _, err = run("merge", self.w.ws, "--no-check")
        self.assertEqual(rc, 1)
        self.assertIn("live", err)

    def test_tabs_in_input_stop(self):
        a = example()
        a["tabs"] = [{"key": "a", "label": "a"}, {"key": "b", "label": "b"}]
        self.w.put("", a)
        self.w.put("beta", shifted(example(), "sup_beta_", 100))
        rc, _, err = run("merge", self.w.ws, "--no-check")
        self.assertEqual(rc, 1)
        self.assertIn("タブを書かない", err)

    def test_too_many_supervisors(self):
        for i, n in enumerate(["a1", "a2", "a3", "a4", "a5", "a6", "a7"]):
            self.w.put(n, shifted(example(), "sup_%s_" % n, 100 * (i + 1)))
        rc, _, err = run("merge", self.w.ws, "--no-check")
        self.assertEqual(rc, 1)
        self.assertIn("7 人", err)

    def test_merged_passes_build_check_directly(self):
        self.w.put("", example())
        self.w.put("beta", shifted(example(), "sup_beta_", 100))
        rc, _, err = run("merge", self.w.ws, "--no-check")
        self.assertEqual(rc, 0, err)
        r = subprocess.run([sys.executable, BUILD_PY, "check", os.path.join(self.w.ws, ".oe", "board-merged.json")],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


class TestNextNumber(unittest.TestCase):
    def setUp(self):
        self.w = Workspace()

    def tearDown(self):
        self.w.close()

    def test_starts_after_used(self):
        self.w.put("", example())           # 見本は Q1〜Q7 と候補1〜候補4 を使う
        rc, out, err = run("next-number", self.w.ws)
        self.assertEqual(rc, 0, err)
        used_q = max(int(n) for n in re.findall(r'"Q(\d+)"', json.dumps(example(), ensure_ascii=False)))
        self.assertEqual(out.strip(), "Q%d" % (used_q + 1))
        rc, out, _ = run("next-number", self.w.ws)
        self.assertEqual(out.strip(), "Q%d" % (used_q + 2))

    def test_counts_other_supervisors_and_ledgers(self):
        self.w.put("", example())
        self.w.put("beta", shifted(example(), "sup_beta_", 100))
        self.w.ledger("gamma", [{"id": "X", "at": "2026-12-01T00:00:00Z", "type": "collected", "no": "Q300"}])
        rc, out, _ = run("next-number", self.w.ws)
        self.assertEqual(out.strip(), "Q301")
        used_row = max(int(n) for n in re.findall(r"候補(\d+)", json.dumps(shifted(example(), "x", 100), ensure_ascii=False)))
        rc, out, _ = run("next-number", self.w.ws, "--kind", "row", "--count", "2")
        self.assertEqual(out.split(), ["候補%d" % (used_row + 1), "候補%d" % (used_row + 2)])

    def test_counts_closed_supervisor(self):
        self.w.put("", example())
        self.w.put("beta", shifted(example(), "sup_beta_", 200), filename="board.closed.json")
        rc, out, _ = run("next-number", self.w.ws)
        self.assertTrue(int(out.strip()[1:]) > 200, out)

    def test_counts_closed_unnamed_supervisor(self):
        """名前の無い統括をやめたあと（.oe/board.closed.json）も、その番号を使い直さない（実装SO の指摘）。"""
        self.w.put("", shifted(example(), "", 300), filename="board.closed.json")
        self.w.put("beta", shifted(example(), "sup_beta_", 0))
        rc, out, _ = run("next-number", self.w.ws)
        self.assertTrue(int(out.strip()[1:]) > 300, out)

    def test_first_counter_reads_history(self):
        """カウンタを初めて作るときは、出したページに残る番号（取り下げた問いを含む）も数える（Copilot の指摘）。"""
        self.w.put("", example())
        with open(os.path.join(self.w.ws, ".oe", "page-board-personal.html"), "w", encoding="utf-8") as f:
            f.write("<p>Q150 は取り下げた</p><p>候補80</p>")
        rc, out, _ = run("next-number", self.w.ws)
        self.assertEqual(out.strip(), "Q151")
        rc, out, _ = run("next-number", self.w.ws, "--kind", "row")
        self.assertEqual(out.strip(), "候補81")

    def test_at_least(self):
        self.w.put("", example())
        rc, out, _ = run("next-number", self.w.ws, "--at-least", "200")
        self.assertEqual(out.strip(), "Q200")
        rc, out, _ = run("next-number", self.w.ws)
        self.assertEqual(out.strip(), "Q201")

    def test_stale_lock_is_reclaimed(self):
        self.w.put("", example())
        lk = os.path.join(self.w.ws, ".oe", "board-numbers.lock")
        os.mkdir(lk)
        with open(os.path.join(lk, "pid"), "w") as f:
            f.write("999999")   # 生きていない pid
        rc, out, err = run("next-number", self.w.ws)
        self.assertEqual(rc, 0, err)
        self.assertFalse(os.path.exists(lk))

    def test_live_lock_of_another_is_not_removed(self):
        self.w.put("", example())
        lk = os.path.join(self.w.ws, ".oe", "board-numbers.lock")
        os.mkdir(lk)
        with open(os.path.join(lk, "pid"), "w") as f:
            f.write(str(os.getpid()))   # 生きている別のプロセス（この試験のプロセス）が持っている
        r = subprocess.run([sys.executable, MERGE_PY, "next-number", self.w.ws], capture_output=True, text=True,
                           env=dict(os.environ))
        self.assertEqual(r.returncode, 2)
        self.assertTrue(os.path.exists(os.path.join(lk, "pid")))
        os.unlink(os.path.join(lk, "pid")); os.rmdir(lk)

    def test_concurrent_numbers_do_not_overlap(self):
        self.w.put("", example())
        with ThreadPoolExecutor(max_workers=6) as ex:
            outs = list(ex.map(lambda _: run("next-number", self.w.ws)[1].strip(), range(12)))
        self.assertEqual(len(outs), len(set(outs)), outs)
        self.assertFalse(os.path.exists(os.path.join(self.w.ws, ".oe", "board-numbers.lock")))


class TestLatestUrl(unittest.TestCase):
    def setUp(self):
        self.w = Workspace()

    def tearDown(self):
        self.w.close()

    def pub(self, at, url, version="2026-12-01 10:00 JST"):
        return {"id": at, "at": at, "type": "published", "url": url, "version": version, "open": [], "added": [], "held": []}

    def test_none(self):
        rc, _, _ = run("latest-url", self.w.ws)
        self.assertEqual(rc, 1)

    def test_single_ledger_is_last_published(self):
        self.w.ledger("", [self.pub("2026-12-01T00:00:00Z", "https://claude.ai/artifact/old"),
                           self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/new")])
        rc, out, _ = run("latest-url", self.w.ws)
        self.assertEqual(rc, 0)
        self.assertEqual(out.split("\t")[0], "https://claude.ai/artifact/new")

    def test_same_second_in_one_ledger_takes_last_line(self):
        """1つの台帳の中は行の順が正本（同じ秒に2回出しても最後の行を採る・実装SO の指摘）。"""
        self.w.ledger("", [self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/a"),
                           self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/b")])
        rc, out, err = run("latest-url", self.w.ws)
        self.assertEqual(rc, 0, err)
        self.assertEqual(out.split("\t")[0], "https://claude.ai/artifact/b")

    def test_newest_across_supervisors(self):
        self.w.ledger("", [self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/u1")])
        self.w.ledger("beta", [self.pub("2026-12-03T00:00:00Z", "https://claude.ai/artifact/u2")])
        rc, out, _ = run("latest-url", self.w.ws)
        self.assertEqual(rc, 0)
        self.assertEqual(out.split("\t")[0], "https://claude.ai/artifact/u2")
        self.assertTrue(out.strip().endswith(os.path.join("supervisors", "beta", "board-ledger.jsonl")))

    def test_tie_with_different_urls_is_undecided(self):
        self.w.ledger("", [self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/u1")])
        self.w.ledger("beta", [self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/u2")])
        rc, _, err = run("latest-url", self.w.ws)
        self.assertEqual(rc, 1)
        self.assertIn("決まらない", err)

    def test_tie_with_same_url_and_different_versions_is_undecided(self):
        """#727: version を台帳のパスの順で選ぶと、付け替えでパスの順が変わったときに返る version が変わる。"""
        self.w.ledger("", [self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/u1", "v1")])
        self.w.ledger("beta", [self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/u1", "v2")])
        rc, _, err = run("latest-url", self.w.ws)
        self.assertEqual(rc, 1)
        self.assertIn("URL か version の違う published が 2 件", err)

    def test_tie_with_same_url_and_version_is_one(self):
        """#727: 付け替えが途中で止まり、両方の置き場に同じ台帳があっても、同じ URL と version は1件と数える。"""
        self.w.ledger("", [self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/u1", "v1")])
        self.w.ledger("engine", [self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/u1", "v1")])
        rc, out, err = run("latest-url", self.w.ws)
        self.assertEqual(rc, 0, err)
        self.assertEqual(out.split("\t")[:2], ["https://claude.ai/artifact/u1", "v1"])


class TestRenameGuard(unittest.TestCase):
    """#727: 判断ボードの書き込みのロックと、統括の名前の付け替えの途中・閉じた置き場の検査（DJ-9）。

    付け替えの記録と閉じた印は、付け替えの verb（engine の oe register rename）が書く形をここで直に置く。
    """

    def setUp(self):
        self.w = Workspace()
        self.oe = os.path.join(self.w.ws, ".oe")
        self.rws = os.path.realpath(self.w.ws)

    def tearDown(self):
        self.w.close()

    def journal(self, phase, old="", new="engine", raw=None):
        p = os.path.join(self.oe, ".supervisor-rename-%s.json" % L1)
        with open(p, "w", encoding="utf-8") as f:
            f.write(raw if raw is not None else json.dumps(
                {"lease_id": L1, "generation": 1, "nonce": "n", "pid": 1, "phase": phase, "old_name": old, "new_name": new,
                 "board": os.path.join(self.oe, "START-HERE.md")}))
        return p

    def mark(self, d, new, closed=("board.json", "board-ledger.jsonl")):
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, ".renamed-to"), "w", encoding="utf-8") as f:
            json.dump({"new_name": new, "lease_id": L1, "closed": list(closed)}, f)

    def two(self):
        self.w.put("", example())
        self.w.put("beta", shifted(example(), "sup_beta_", 100))

    def beta_merged(self):
        return os.path.join(self.oe, "supervisors", "beta", "board-merged.json")

    def test_stopped_rename_stops_merge(self):
        self.two()
        for phase in ("copying", "committed"):
            self.journal(phase)
            rc, _, err = run("merge", self.w.ws, "--header", "beta", "--no-check")
            self.assertEqual(rc, 1, err)
            self.assertIn("統括の名前の付け替え（名前なし から engine へ・lease %s・段 %s）が途中で止まっている" % (L1, phase), err)
            self.assertIn("付け替えている統括が oe register rename --name engine --board", err)
            self.assertIn("自分のカードの key や番号を直す必要は無い", err)
            self.assertFalse(os.path.exists(self.beta_merged()), "止まったときは合わせたデータを書かない")

    def test_unreadable_journal_stops_merge(self):
        self.two()
        p = self.journal("", raw="not json")
        rc, _, err = run("merge", self.w.ws, "--header", "beta", "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("jq . %s" % p, err)
        # 段が無い記録と、知らない段の記録も、読めない記録と同じく止まる（engine は unknown として止まる・Copilot の指摘）
        for raw in (json.dumps({"lease_id": L1, "new_name": "engine"}), json.dumps({"lease_id": L1, "phase": "bogus"})):
            p = self.journal("", raw=raw)
            rc, _, err = run("merge", self.w.ws, "--header", "beta", "--no-check")
            self.assertEqual(rc, 1, err)
            self.assertIn("jq . %s" % p, err)
            self.assertFalse(os.path.exists(self.beta_merged()))

    def test_closed_journal_does_not_stop_merge(self):
        self.two()
        self.journal("closed")
        rc, _, err = run("merge", self.w.ws, "--header", "beta", "--no-check")
        self.assertEqual(rc, 0, err)
        self.assertTrue(os.path.exists(self.beta_merged()))

    def test_numbers_and_url_are_not_stopped_by_rename(self):
        self.two()
        self.w.ledger("beta", [{"id": "x", "at": "2026-12-02T00:00:00Z", "type": "published", "url": "https://claude.ai/artifact/u",
                                "version": "v", "open": [], "added": [], "held": []}])
        self.journal("copying")
        rc, out, err = run("next-number", self.w.ws)
        self.assertEqual(rc, 0, err)
        self.assertRegex(out.strip(), r"^Q[0-9]+$")
        rc, out, err = run("latest-url", self.w.ws)
        self.assertEqual(rc, 0, err)
        self.assertTrue(out.startswith("https://claude.ai/artifact/u\t"))

    def test_data_in_closed_place_stops_merge(self):
        # 名前の無い統括を engine に付け替えたあとの形。古い置き場（.oe/ の直下）にデータが無ければ通る（陽性対照）
        self.w.put("engine", example())
        self.mark(self.oe, "engine")
        rc, _, err = run("merge", self.w.ws, "--header", "engine", "--no-check")
        self.assertEqual(rc, 0, err)
        # 付け替えたあとに、名前を付ける前の習慣で古い置き場へ board.json を書いた形
        self.w.put("", shifted(example(), "old_", 100))
        rc, _, err = run("merge", self.w.ws, "--header", "engine", "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("統括の名前の付け替えで閉じているのに、board.json がある", err)
        self.assertIn("新しいパスは %s" % os.path.join(self.w.ws, ".oe", "supervisors", "engine", "board.json"), err)
        # 台帳だけが古い置き場にある形も止まる
        os.remove(os.path.join(self.oe, "board.json"))
        self.w.ledger("", [{"id": "y", "at": "2026-12-02T00:00:00Z", "type": "withdrawn", "key": "k", "reason": "r"}])
        rc, _, err = run("merge", self.w.ws, "--header", "engine", "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("board-ledger.jsonl がある", err)

    def test_header_without_data_stops_even_with_one_supervisor(self):
        """データが1人分のときも、--header の照合を早く返る道より前に行い、名前のフォルダを作らない（DJ-9）。"""
        self.w.put("beta", example())
        rc, _, err = run("merge", self.w.ws, "--header", "gamma", "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("ヘッダーを取る統括「gamma」のデータが無い", err)
        self.assertFalse(os.path.exists(os.path.join(self.oe, "supervisors", "gamma")))

    def test_header_of_closed_unnamed_place_stops(self):
        self.w.put("engine", example())
        self.mark(self.oe, "engine")
        rc, _, err = run("merge", self.w.ws, "--header", "", "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("ヘッダーを取る統括「名前なし」のデータが無い", err)
        self.assertFalse(os.path.exists(os.path.join(self.oe, "board-merged.json")))

    def test_out_dot_name_stops(self):
        self.w.put("", example())
        target = os.path.join(self.oe, ".supervisor-rename-%s.lock" % L1)
        rc, _, err = run("merge", self.w.ws, "--out", target, "--no-check")
        self.assertEqual(rc, 2, err)
        self.assertIn("が . で始まる", err)
        self.assertFalse(os.path.exists(target))
        # symlink の別名で、実体の名前が . で始まるファイルを指しても止まる
        alias = os.path.join(self.w.ws, "alias.json")
        os.symlink(target, alias)
        rc, _, err = run("merge", self.w.ws, "--out", alias, "--no-check")
        self.assertEqual(rc, 2, err)
        self.assertFalse(os.path.exists(target))

    def test_out_in_other_workspace_stops(self):
        self.w.put("", example())
        other = Workspace()
        try:
            out = os.path.join(other.ws, ".oe", "board-merged.json")
            rc, _, err = run("merge", self.w.ws, "--out", out, "--no-check")
            self.assertEqual(rc, 2, err)
            self.assertIn("別のワークスペースの作業層の中にある", err)
            self.assertFalse(os.path.exists(out))
        finally:
            other.close()

    def test_out_outside_work_layer_passes(self):
        self.w.put("", example())
        with tempfile.TemporaryDirectory() as t:
            out = os.path.join(t, "merged.json")
            rc, _, err = run("merge", self.w.ws, "--out", out, "--no-check")
            self.assertEqual(rc, 0, err)
            self.assertTrue(os.path.exists(out))

    def test_out_creating_supervisor_folder_stops(self):
        self.w.put("", example())
        out = os.path.join(self.oe, "supervisors", "newname", "board-merged.json")
        rc, _, err = run("merge", self.w.ws, "--out", out, "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("統括のフォルダ（newname）を新しく作ることになる", err)
        self.assertFalse(os.path.exists(os.path.dirname(out)))

    def test_out_creating_supervisor_folder_deeper_stops(self):
        """統括のフォルダの直下でなく、その下の深いパスでも、まだ無い統括のフォルダを作るなら止まる（実装SO の1回目の指摘）。"""
        self.w.put("", example())
        out = os.path.join(self.oe, "supervisors", "newname", "sub", "board-merged.json")
        rc, _, err = run("merge", self.w.ws, "--out", out, "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("統括のフォルダ（newname）を新しく作ることになる", err)
        self.assertFalse(os.path.exists(os.path.join(self.oe, "supervisors", "newname")))

    def test_out_through_symlinked_oe_stops(self):
        """作業層の .oe 自体が symlink の形でも、--out の検査が効く（実装SO の2回目の指摘）。"""
        parent = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, parent)
        store = os.path.join(parent, "store")
        os.rename(self.oe, store)
        os.symlink(store, self.oe)
        self.w.put("", example())
        out = os.path.join(self.oe, "supervisors", "newname", "sub", "board-merged.json")
        rc, _, err = run("merge", self.w.ws, "--out", out, "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("統括のフォルダ（newname）を新しく作ることになる", err)
        self.assertFalse(os.path.exists(os.path.join(store, "supervisors", "newname")))
        os.remove(os.path.join(store, "board.json"))
        self.w.put("engine", example())
        self.mark(self.oe, "engine")
        rc, _, err = run("merge", self.w.ws, "--header", "engine", "--out", os.path.join(self.oe, "board-merged.json"), "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("統括の名前の付け替えで閉じている。閉じた置き場には書かない", err)
        self.assertFalse(os.path.exists(os.path.join(store, "board-merged.json")))
        # まだ無いフォルダの `..` を通る出力先でも、閉じた置き場の検査が効く（実装SO の3回目の指摘）
        out = os.path.join(self.w.ws, "missing", "..", ".oe", "board-merged.json")
        rc, _, err = run("merge", self.w.ws, "--header", "engine", "--out", out, "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("統括の名前の付け替えで閉じている。閉じた置き場には書かない", err)
        self.assertFalse(os.path.exists(os.path.join(store, "board-merged.json")))
        # 無いフォルダの `..` と、symlink の先での `..` を重ねて、文字の上では .oe に届かない出力先でも、書く先の実体が
        # このワークスペースの .oe の中なら閉じた置き場の検査が効く（実装SO の4回目の指摘）
        os.makedirs(os.path.join(self.w.ws, "sub"), exist_ok=True)
        os.symlink(os.path.join(self.w.ws, "sub"), os.path.join(parent, "link"))
        out = os.path.join(parent, "missing", "..", "link", "..", ".oe", "board-merged.json")
        self.assertEqual(os.path.realpath(out), os.path.join(os.path.realpath(store), "board-merged.json"))
        rc, _, err = run("merge", self.w.ws, "--header", "engine", "--out", out, "--no-check")
        self.assertEqual(rc, 1, err)
        self.assertIn("統括の名前の付け替えで閉じている。閉じた置き場には書かない", err)
        self.assertFalse(os.path.exists(os.path.join(store, "board-merged.json")))

    def test_out_in_closed_place_stops(self):
        self.w.put("engine", example())
        self.mark(self.oe, "engine")
        for name in ("board-merged.json", "Board-Merged.JSON"):
            out = os.path.join(self.oe, name)
            rc, _, err = run("merge", self.w.ws, "--header", "engine", "--out", out, "--no-check")
            self.assertEqual(rc, 1, err)
            self.assertIn("統括の名前の付け替えで閉じている。閉じた置き場には書かない", err)
            self.assertIn("新しいパスは %s" % os.path.join(self.rws, ".oe", "supervisors", "engine", os.path.basename(os.path.realpath(out))), err)
            self.assertFalse(os.path.exists(out))

    def test_merge_waits_for_board_lock(self):
        self.w.put("", example())
        p = hold_lock(self.oe, os.path.join(self.w.ws, "ready"), 1.0)
        try:
            t0 = time.monotonic()
            rc, _, err = run("merge", self.w.ws, "--no-check")
            waited = time.monotonic() - t0
        finally:
            p.wait()
        self.assertEqual(rc, 0, err)
        self.assertGreaterEqual(waited, 0.5, "ロックを持つプロセスが外すまで待つ")

    def test_busy_board_lock_stops_without_writing(self):
        self.w.put("", example())
        p = hold_lock(self.oe, os.path.join(self.w.ws, "ready"), 5.0)
        try:
            with mock.patch.object(merge_mod.boardlock, "LOCK_WAIT_SEC", 0.3):
                for argv in (["merge", self.w.ws, "--no-check"], ["next-number", self.w.ws], ["latest-url", self.w.ws]):
                    err = io.StringIO()
                    with contextlib.redirect_stderr(err), contextlib.redirect_stdout(io.StringIO()):
                        rc = merge_mod.main(argv)
                    self.assertEqual(rc, 2, argv)
                    self.assertIn("もう一度実行する", err.getvalue())
        finally:
            p.terminate()
            p.wait()
        self.assertFalse(os.path.exists(os.path.join(self.oe, "board-merged.json")))
        self.assertFalse(os.path.exists(os.path.join(self.oe, "board-numbers.json")))

    def test_build_check_runs_after_unlock_on_a_copy(self):
        self.w.put("", example())
        rec = os.path.join(self.w.ws, "rec.json")
        fake = os.path.join(self.w.ws, "fake_build.py")
        out = os.path.join(self.oe, "board-merged.json")
        with open(fake, "w", encoding="utf-8") as f:
            f.write("import fcntl, json, os, sys\n"
                    "fd = os.open(%r, os.O_RDONLY)\n"
                    "try:\n"
                    "    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB); got = True\n"
                    "except BlockingIOError:\n"
                    "    got = False\n"
                    "same = open(sys.argv[2], encoding='utf-8').read() == open(%r, encoding='utf-8').read()\n"
                    "json.dump({'got': got, 'path': sys.argv[2], 'same': same}, open(%r, 'w'))\n" % (self.oe, out, rec))
        rc, _, err = run("merge", self.w.ws, "--build", fake)
        self.assertEqual(rc, 0, err)
        with open(rec, encoding="utf-8") as f:
            r = json.load(f)
        self.assertTrue(r["got"], "検査のときはロックを外している")
        self.assertNotEqual(os.path.realpath(r["path"]), os.path.realpath(out), "検査は写しに当てる")
        self.assertTrue(r["same"], "写しは書いた内容と同じ")
        self.assertFalse(os.path.exists(r["path"]), "写しは検査のあとで消す")


class TestAfterRename(unittest.TestCase):
    """#727 A11: 付け替えのあとの形で、データを読み、番号を数え、最新の URL を引ける。

    形は付け替えの verb（engine の oe register rename）が残すものを直に置く: 元の置き場（.oe/ の直下）の集合のファイルは
    閉じた名前（<名前>.renamed-to-engine）になり、閉じた印（.oe/.renamed-to）があり、新しい置き場に同じ中身がある。
    付け替えを通しで実行するテストは engine の tests/test_multi_supervisor.sh の M9 にある。
    """

    def setUp(self):
        self.w = Workspace()
        self.oe = os.path.join(self.w.ws, ".oe")
        self.data = example()
        self.pub1 = self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/u1", "v1")
        self.w.put("engine", self.data)
        self.w.ledger("engine", [self.pub1])
        for name, body in (("board.json", json.dumps(self.data, ensure_ascii=False, indent=1)),
                           ("board-ledger.jsonl", json.dumps(self.pub1, ensure_ascii=False) + "\n")):
            with open(os.path.join(self.oe, name + ".renamed-to-engine"), "w", encoding="utf-8") as f:
                f.write(body)
        with open(os.path.join(self.oe, ".renamed-to"), "w", encoding="utf-8") as f:
            json.dump({"new_name": "engine", "lease_id": L1, "closed": ["board.json", "board-ledger.jsonl"]}, f)

    def tearDown(self):
        self.w.close()

    @staticmethod
    def pub(at, url, version):
        return {"id": at, "at": at, "type": "published", "url": url, "version": version, "open": [], "added": [], "held": []}

    @staticmethod
    def cards(sections, tab=None):
        return [(c["key"], c.get("tag")) for s in sections if tab is None or s.get("tab") == tab for c in s.get("cards", [])]

    def test_merge_reads_new_place_with_same_keys(self):
        self.w.put("beta", shifted(example(), "sup_beta_", 100))
        rc, _, err = run("merge", self.w.ws, "--header", "engine", "--no-check")
        self.assertEqual(rc, 0, err)
        m = self.w.merged("engine")
        self.assertEqual(sorted(t["key"] for t in m["tabs"]), ["sbeta", "sengine"])
        self.assertEqual(self.cards(m["sections"], "sengine"), self.cards(self.data["sections"]),
                         "カードの key と番号は付け替えの前と同じ")
        self.assertFalse(os.path.exists(os.path.join(self.oe, "board-merged.json")), "閉じた置き場には書かない")

    def test_numbers_continue_after_rename(self):
        used_q = max(int(n) for n in re.findall(r'"Q(\d+)"', json.dumps(self.data, ensure_ascii=False)))
        rc, out, err = run("next-number", self.w.ws)
        self.assertEqual(rc, 0, err)
        self.assertEqual(out.strip(), "Q%d" % (used_q + 1), "新しい置き場のデータの番号を使い直さない")

    def test_latest_url_after_rename(self):
        rc, out, err = run("latest-url", self.w.ws)
        self.assertEqual(rc, 0, err)
        self.assertEqual(out.split("\t")[:2], ["https://claude.ai/artifact/u1", "v1"])
        self.assertTrue(out.strip().endswith(os.path.join("supervisors", "engine", "board-ledger.jsonl")), out)
        # 閉じた名前の台帳は数えない。同じ時刻に別の URL を書いても、決まらない形にならない
        with open(os.path.join(self.oe, "board-ledger.jsonl.renamed-to-engine"), "a", encoding="utf-8") as f:
            f.write(json.dumps(self.pub("2026-12-02T00:00:00Z", "https://claude.ai/artifact/old", "v0"), ensure_ascii=False) + "\n")
        rc, out, err = run("latest-url", self.w.ws)
        self.assertEqual(rc, 0, err)
        self.assertEqual(out.split("\t")[0], "https://claude.ai/artifact/u1")
        # 新しい置き場で出し直すと、その URL を引く
        self.w.ledger("engine", [self.pub("2026-12-03T00:00:00Z", "https://claude.ai/artifact/u2", "v2")])
        rc, out, err = run("latest-url", self.w.ws)
        self.assertEqual(rc, 0, err)
        self.assertEqual(out.split("\t")[:2], ["https://claude.ai/artifact/u2", "v2"])


if __name__ == "__main__":
    unittest.main()
