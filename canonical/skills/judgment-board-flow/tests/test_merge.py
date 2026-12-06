#!/usr/bin/env python3
"""merge.py の検査（#671）。標準の unittest だけを使う。

走らせ方: python3 tests/test_merge.py （どの作業ディレクトリからでもよい）

見るもの:
  - データが1つなら、合わせた結果は元と同じ中身（統括が1人のときのページを変えない）
  - 2つ以上なら「いま決めること」と「記録」の2段に統括ごとのタブを置き、build.py check を通る
  - タブの key は位置から作る・表の key は前置きを付けて付け直す・カードの key は付け直さない
  - カードの key と Q の番号が統括どうしで重なれば止まる
  - やめた統括（board.closed.json）は合わせない
  - 番号は共有のカウンタからロックの中で振り、使った番号より小さい番号を振らない・同時に振っても重ならない
  - 最新の URL は全員の台帳の published の最も新しいもの
"""

import copy
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor

TESTS = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(TESTS)
MERGE_PY = os.path.join(SKILL, "merge.py")
EXAMPLE = os.path.join(os.path.dirname(SKILL), "html-one-pager", "examples", "board.json")
BUILD_PY = os.path.join(os.path.dirname(SKILL), "html-one-pager", "build.py")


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

    def test_two_supervisors_two_rows(self):
        self.w.put("", example())
        self.w.put("beta", shifted(example(), "sup_beta_", 100))
        rc, _, err = run("merge", self.w.ws)
        self.assertEqual(rc, 0, err)
        m = self.w.merged()
        self.assertEqual([t["key"] for t in m["tabs"]], ["d1", "d2", "r1", "r2"])
        self.assertEqual([t["row"] for t in m["tabs"]], ["いま決めること"] * 2 + ["記録"] * 2)
        self.assertEqual([t["label"] for t in m["tabs"]], ["統括（名前なし）", "統括 beta"] * 2)
        # 1段目のタブには判定カードと選ぶ表だけ、2段目には残りの表だけ
        for s in m["sections"]:
            if s["tab"].startswith("r"):
                self.assertEqual(s["type"], "table")
                self.assertFalse(s.get("key", "").endswith("trial_shops"))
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


if __name__ == "__main__":
    unittest.main()
