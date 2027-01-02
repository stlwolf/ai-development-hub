#!/usr/bin/env python3
"""ledger.py の検査。標準の unittest だけを使う。

走らせ方: python3 tests/test_ledger.py （どの作業ディレクトリからでもよい）

誤りの検査は、出た誤りが「期待した規則の番号を含む」ことと、台帳に何も書かれていないことを確かめる。
落ちたことだけを見ると、別の理由で落ちたものを見逃すためである。

#727: 作業層の台帳に書く add と collect が、判断ボードの書き込みのロックを待ち、その台帳の置き場を持つ統括の名前の
付け替えが途中で止まっているときと、置き場が付け替えで閉じているときに、台帳を作らず書かずに止まることを GuardTest で見る。
"""

import contextlib
import copy
import importlib.util
import io
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

TESTS = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(TESTS)
LEDGER_PY = os.path.join(SKILL, "ledger.py")

_spec = importlib.util.spec_from_file_location("judgment_board_ledger", LEDGER_PY)
ledger = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ledger)

URL = "https://claude.example/artifact/board"
# 同じページを指す、書き方の違う2つの URL
CODE_URL = "https://claude.ai/code/artifact/0123abcd"
SHORT_URL = "https://claude.ai/artifact/0123abcd"


def board():
    """判断ボードのデータの見本（問いのカード2枚と、一覧から選ぶカード1枚と選ぶ表）。"""
    return {
        "format": 1, "title": "統括の判断ボード", "kind": "board", "status": "live",
        "why": "検査の見本", "source": {"repo": "example"},
        "sections": [
            {"type": "decisions", "title": "いま決めること（#900・止まっている）", "cards": [
                {"key": "i900_lib", "tag": "Q41", "title": "どちらのライブラリにするか", "recommend": "a",
                 "blocks": [
                     {"title": "何を決めるか", "points": ["ライブラリを1つ選ぶ。"]},
                     {"title": "推奨の中身", "points": ["A を使う。", {"text": "保守が続いている。", "evidence": "verified"}]},
                     {"title": "ほかの案", "points": ["B は更新が止まっている。"]},
                 ],
                 "options": [{"key": "a", "label": "A を使う", "kind": "go"}, {"key": "b", "label": "B を使う", "kind": "warn"}]},
                {"key": "i900_add", "tag": "Q42", "title": "追加: 名前をどうするか", "recommend": "short",
                 "blocks": [
                     {"title": "何を決めるか", "points": ["名前を決める。"]},
                     {"title": "推奨の中身", "points": ["短い名前にする。"]},
                 ],
                 "options": [{"key": "short", "label": "短い名前にする", "kind": "go"}, {"key": "long", "label": "長い名前にする", "kind": "warn"}]},
                {"key": "i900_pick", "tag": "Q43", "title": "どの店で試すか", "recommend": "chosen",
                 "select": {"max": 2, "recommend": ["候補1"], "tables": ["i900_shops"]},
                 "blocks": [
                     {"title": "何を決めるか", "points": ["試す店を2つまで選ぶ。"]},
                     {"title": "推奨の中身", "points": ["候補1 で試す。"]},
                 ],
                 "options": [{"key": "chosen", "label": "選んだ店で試す", "kind": "go"}, {"key": "none", "label": "試さない", "kind": "no"}]},
            ]},
            {"type": "table", "title": "候補の店", "key": "i900_shops",
             "columns": [{"key": "no", "label": "番号", "type": "no"}, {"key": "name", "label": "店"},
                         {"key": "refs", "label": "issue", "type": "ref"}],
             "rows": [{"no": "候補1", "name": "駅前店", "refs": ["#900"]},
                      {"no": "候補2", "name": {"text": "アウトレット", "evidence": "guess"}, "refs": []},
                      {"no": "候補3", "name": "本店", "refs": []}]},
        ],
    }


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.tmp.name, "board-ledger.jsonl")
        self.board_path = os.path.join(self.tmp.name, "board.json")
        with open(self.board_path, "w", encoding="utf-8") as f:
            json.dump(board(), f, ensure_ascii=False)

    def tearDown(self):
        self.tmp.cleanup()

    def run_main(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = ledger.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    def add(self, type_, data, expect=0):
        code, out, err = self.run_main("add", self.path, type_, "--data", json.dumps(data, ensure_ascii=False))
        self.assertEqual(code, expect, err)
        return json.loads(out) if code == 0 else err

    def lines(self):
        if not os.path.exists(self.path):
            return []
        with open(self.path, encoding="utf-8") as f:
            return [json.loads(l) for l in f.read().splitlines() if l.strip()]

    def collect(self, *extra):
        return self.run_main("collect", self.path, "--board", self.board_path, *extra)

    def answered(self, words="全部推奨。Q41 は別案"):
        return self.add("answered", {"where": "conversation", "words": words, "keys": []})["id"]

    def answered_and_read(self, words="全部推奨。Q41 は別案", cannot_judge=None):
        """答えた出来事と、その回の read（保存先を読んだ）を書いて、回の id を返す。collect は、その回の read を求める（#755）。"""
        rid = self.answered(words)
        read = {"round": rid, "url": URL, "count": 3}
        if cannot_judge is not None:
            read["cannot_judge"] = list(cannot_judge)
        self.add("read", read)
        return rid

    def assert_rejected(self, err, rule, before):
        self.assertIn(rule, err)
        self.assertEqual(self.lines(), before, "誤りのときは台帳に何も書かない")


class AddTest(Base):
    def asked(self, **over):
        d = {"keys": ["i900_lib"], "from": "子 #900", "file": ".oe/question-900-1.json", "stops": True, "route": "board"}
        if "from_" in over:
            over["from"] = over.pop("from_")
        d.update(over)
        return d

    def test_asked_is_written_with_id_and_time(self):
        ev = self.add("asked", self.asked())
        self.assertEqual(ev["type"], "asked")
        self.assertRegex(ev["id"], r"^[0-9A-HJKMNP-TV-Z]{26}$")
        self.assertTrue(ev["at"].endswith("Z"))
        self.assertEqual(self.lines(), [ev])
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 0, err)

    def test_ids_do_not_repeat(self):
        ids = {self.add("asked", self.asked())["id"] for _ in range(20)}
        self.assertEqual(len(ids), 20)

    def test_unknown_type(self):
        self.assert_rejected(self.add("asked2", {}, expect=1), "E-T1", [])

    def test_unknown_field(self):
        self.assert_rejected(self.add("asked", self.asked(extra=1), expect=1), "E-F1", [])

    def test_missing_file(self):
        d = self.asked()
        del d["file"]
        self.assert_rejected(self.add("asked", d, expect=1), "E-F2", [])

    def test_held_needs_hold(self):
        self.assert_rejected(self.add("asked", self.asked(route="held"), expect=1), "E-F2", [])
        self.add("asked", self.asked(route="held", hold="next_publish"))
        self.add("asked", self.asked(route="held", hold="threshold"))

    def test_hold_only_when_held(self):
        self.assert_rejected(self.add("asked", self.asked(hold="threshold"), expect=1), "E-F1", [])

    def test_bad_enum_and_key(self):
        self.assert_rejected(self.add("asked", self.asked(route="later"), expect=1), "E-V1", [])
        self.assert_rejected(self.add("asked", self.asked(keys=["Bad Key"]), expect=1), "E-K1", [])
        self.assert_rejected(self.add("asked", self.asked(keys=[]), expect=1), "E-F2", [])

    def test_moved_from_conversation(self):
        ev = self.add("asked", self.asked(file=".oe/question-cockpit-3.json", from_="統括", stops=False,
                                          moved_from="conversation"))
        self.assertEqual(ev["moved_from"], "conversation")
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 0, err)

    def test_moved_from_value_and_route(self):
        self.assert_rejected(self.add("asked", self.asked(moved_from="page"), expect=1), "E-V1", [])
        self.assert_rejected(self.add("asked", self.asked(route="self", moved_from="conversation"), expect=1),
                             "E-F2", [])
        self.assert_rejected(self.add("asked", self.asked(route="request", moved_from="conversation"), expect=1),
                             "E-F2", [])
        self.assert_rejected(self.add("asked", self.asked(route="held", hold="next_publish",
                                                          moved_from="conversation"), expect=1), "E-F2", [])

    def test_gate_range(self):
        self.assert_rejected(self.add("asked", self.asked(gate=9), expect=1), "E-F2", [])
        self.add("asked", self.asked(gate=7))

    def test_reserved_fields(self):
        self.assert_rejected(self.add("asked", self.asked(id="x"), expect=1), "E-A1", [])

    def test_collected_must_use_collect(self):
        self.assert_rejected(self.add("collected", {"key": "i900_lib"}, expect=1), "E-A1", [])

    def test_published_added_within_open(self):
        d = {"url": URL, "version": "2026-10-26 09:00 JST", "open": ["i900_lib"], "added": ["i900_add"], "held": []}
        self.assert_rejected(self.add("published", d, expect=1), "E-F2", [])
        d["open"].append("i900_add")
        self.add("published", d)

    def test_announced_bulk_excludes_added(self):
        d = {"url": URL, "bulk": ["i900_lib", "i900_add"], "added": ["i900_add"]}
        self.assert_rejected(self.add("announced", d, expect=1), "E-F2", [])
        d["bulk"] = ["i900_lib"]
        self.add("announced", d)

    def test_announced_matches_last_published(self):
        self.add("published", {"url": URL, "version": "v1", "open": ["i900_lib", "i900_add"], "added": ["i900_add"], "held": []})
        before = self.lines()
        self.assert_rejected(self.add("announced", {"url": URL, "bulk": ["i900_lib", "i900_pick"], "added": ["i900_add"]}, expect=1),
                             "E-R2", before)
        self.assert_rejected(self.add("announced", {"url": URL, "bulk": ["i900_lib"], "added": []}, expect=1), "E-R2", before)
        self.add("announced", {"url": URL, "bulk": ["i900_lib"], "added": ["i900_add"]})

    def publish_v1(self, url=URL):
        self.add("published", {"url": url, "version": "v1", "open": ["i900_lib", "i900_add"], "added": ["i900_add"], "held": []})

    def test_announced_with_fragment_still_matches_last_published(self):
        self.publish_v1()
        before = self.lines()
        err = self.add("announced", {"url": URL + "#now", "bulk": ["i900_lib", "i900_add"], "added": []}, expect=1)
        self.assert_rejected(err, "E-R2", before)

    def test_announced_with_other_url_form_still_matches_last_published(self):
        self.publish_v1(CODE_URL)
        before = self.lines()
        err = self.add("announced", {"url": SHORT_URL, "bulk": ["i900_lib", "i900_add"], "added": []}, expect=1)
        self.assert_rejected(err, "E-R2", before)

    def test_announced_with_other_url_form_warns(self):
        self.publish_v1(CODE_URL)
        code, out, err = self.run_main("add", self.path, "announced", "--data",
                                       json.dumps({"url": SHORT_URL, "bulk": ["i900_lib"], "added": ["i900_add"]}))
        self.assertEqual(code, 0, err)
        self.assertIn("W-R2 新しい出来事.url", err)
        self.assertNotIn("E-", err)
        self.assertEqual(self.lines()[-1]["url"], SHORT_URL, "警告だけなら書き足す")

    def test_announced_with_only_fragment_differing_is_silent(self):
        self.publish_v1()
        code, out, err = self.run_main("add", self.path, "announced", "--data",
                                       json.dumps({"url": URL + "#now", "bulk": ["i900_lib"], "added": ["i900_add"]}))
        self.assertEqual(code, 0, err)
        self.assertEqual(err, "")
        self.assertEqual(len(self.lines()), 2)

    def test_check_warns_on_announced_url(self):
        self.publish_v1(CODE_URL)
        self.add("announced", {"url": SHORT_URL, "bulk": ["i900_lib"], "added": ["i900_add"]})
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 0, err)
        self.assertIn("W-R2 2行目.url", err)
        self.assertIn("誤りは無い", out)

    def test_round_must_point_to_answered(self):
        other = self.add("asked", self.asked())["id"]
        before = self.lines()
        self.assert_rejected(self.add("read", {"round": other, "url": URL, "count": 2}, expect=1), "E-R1", before)
        rid = self.answered()
        self.add("read", {"round": rid, "url": URL, "count": 2})

    def test_received_points_to_sent(self):
        sent = self.add("sent", {"keys": ["i900_lib"], "kind": "answer", "to": "子 #900", "ref": "oe:01ABC"})
        before = self.lines()
        self.assert_rejected(self.add("received", {"keys": ["i900_lib"], "sent": "", "how": "reply"}, expect=1),
                             "E-R1", before)
        self.assert_rejected(self.add("received", {"keys": ["i900_add"], "sent": sent["id"], "how": "reply"}, expect=1),
                             "E-R1", before)
        self.add("received", {"keys": ["i900_lib"], "sent": sent["id"], "how": "receipt"})
        self.add("received", {"keys": ["i900_lib"], "sent": "", "how": "direct"})

    def test_recorded_needs_keys(self):
        self.assert_rejected(self.add("recorded", {"kind": "approval", "ref": ".oe/decision-900-gate3.md"}, expect=1),
                             "E-F2", [])
        self.add("recorded", {"keys": ["i900_lib"], "kind": "approval", "ref": ".oe/decision-900-gate3.md"})

    def test_corrected(self):
        rid = self.answered("Q41 はやっぱり B で")
        self.add("corrected", {"round": rid, "key": "i900_lib", "choice": {"key": "b", "label": "B を使う"},
                               "words": "Q41 はやっぱり B で"})

    def test_withdrawn(self):
        self.add("withdrawn", {"key": "i900_lib", "reason": "子の作業が取り消された"})

    def test_bad_data_json_is_exit_2(self):
        code, out, err = self.run_main("add", self.path, "asked", "--data", "{")
        self.assertEqual(code, 2)

    def test_data_file(self):
        p = os.path.join(self.tmp.name, "ev.json")
        with open(p, "w", encoding="utf-8") as f:
            json.dump(self.asked(), f, ensure_ascii=False)
        code, out, err = self.run_main("add", self.path, "asked", "--data-file", p)
        self.assertEqual(code, 0, err)

    def test_appends_newline_when_missing(self):
        ev = self.add("asked", self.asked())
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(json.dumps(ev, ensure_ascii=False))  # 最後の改行を落とす
        self.add("asked", self.asked())
        self.assertEqual(len(self.lines()), 2)

    def test_add_refuses_on_broken_ledger(self):
        with open(self.path, "w", encoding="utf-8") as f:
            f.write("{broken\n")
        code, out, err = self.run_main("add", self.path, "asked", "--data", json.dumps(self.asked()))
        self.assertEqual(code, 1)
        self.assertIn("E-J1", err)
        with open(self.path, encoding="utf-8") as f:
            self.assertEqual(f.read(), "{broken\n")


class CollectTest(Base):
    def announce(self, bulk):
        self.add("announced", {"url": URL, "bulk": bulk, "added": []})

    def test_collect_from_board(self):
        rid = self.answered_and_read()
        code, out, err = self.collect("--key", "i900_lib", "--choice", "b", "--via", "conversation", "--round", rid,
                                      "--note", "Q41 は別案", "--words", "全部推奨。Q41 は別案")
        self.assertEqual(code, 0, err)
        ev = json.loads(out)
        self.assertEqual(ev["no"], "Q41")
        self.assertEqual(ev["title"], "どちらのライブラリにするか")
        self.assertEqual(ev["recommend"], {"key": "a", "label": "A を使う", "content": ["A を使う。", "保守が続いている。"]})
        self.assertEqual(ev["choice"], {"key": "b", "label": "B を使う"})
        self.assertEqual(ev["words"], "全部推奨。Q41 は別案")
        self.assertNotIn("rows", ev)
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 0, err)

    def test_unknown_key_and_choice(self):
        rid = self.answered_and_read()
        before = self.lines()
        code, out, err = self.collect("--key", "i900_zzz", "--choice", "a", "--via", "page", "--round", rid)
        self.assertEqual(code, 1)
        self.assert_rejected(err, "E-B1", before)
        code, out, err = self.collect("--key", "i900_lib", "--choice", "c", "--via", "page", "--round", rid)
        self.assertEqual(code, 1)
        self.assert_rejected(err, "E-B1", before)

    def test_select_card_needs_rows(self):
        rid = self.answered_and_read()
        before = self.lines()
        code, out, err = self.collect("--key", "i900_pick", "--choice", "chosen", "--via", "page", "--round", rid)
        self.assertEqual(code, 1)
        self.assert_rejected(err, "E-B2", before)

    def test_select_rows_content(self):
        rid = self.answered_and_read()
        code, out, err = self.collect("--key", "i900_pick", "--choice", "chosen", "--via", "page", "--round", rid,
                                      "--rows", "候補1,候補2")
        self.assertEqual(code, 0, err)
        rows = json.loads(out)["rows"]
        self.assertEqual(rows, [{"no": "候補1", "content": {"店": "駅前店", "issue": "#900"}},
                                {"no": "候補2", "content": {"店": "アウトレット", "issue": ""}}])

    def test_select_card_with_no_rows(self):
        rid = self.answered_and_read("Q43 はどれも試さない")
        code, out, err = self.collect("--key", "i900_pick", "--choice", "none", "--via", "conversation", "--round", rid,
                                      "--rows", "")
        self.assertEqual(code, 0, err)
        self.assertEqual(json.loads(out)["rows"], [])

    def test_rows_errors(self):
        rid = self.answered_and_read()
        before = self.lines()
        for rows in ("候補9", "候補1,候補2,候補3", "候補1,候補1"):
            code, out, err = self.collect("--key", "i900_pick", "--choice", "chosen", "--via", "page", "--round", rid,
                                          "--rows", rows)
            self.assertEqual(code, 1, rows)
            self.assert_rejected(err, "E-B2", before)
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid,
                                      "--rows", "候補1")
        self.assertEqual(code, 1)
        self.assert_rejected(err, "E-B2", before)

    def test_bulk_needs_announced_scope(self):
        rid = self.answered_and_read("全部推奨")
        before = self.lines()
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "bulk", "--round", rid)
        self.assertEqual(code, 1)
        self.assert_rejected(err, "E-B3", before)
        self.announce(["i900_lib"])
        before = self.lines()
        code, out, err = self.collect("--key", "i900_add", "--choice", "short", "--via", "bulk", "--round", rid)
        self.assertEqual(code, 1, "「追加」の問いは一括の答えの範囲に無い")
        self.assert_rejected(err, "E-B3", before)
        code, out, err = self.collect("--key", "i900_lib", "--choice", "b", "--via", "bulk", "--round", rid)
        self.assertEqual(code, 1, "一括の答えは推奨を選んだものとして写す")
        self.assert_rejected(err, "E-B3", before)
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "bulk", "--round", rid)
        self.assertEqual(code, 0, err)

    def test_bulk_uses_last_announced(self):
        rid = self.answered_and_read("全部推奨")
        self.announce([])
        self.announce(["i900_add"])  # 回収のあとの案内で「追加」の印が外れた
        code, out, err = self.collect("--key", "i900_add", "--choice", "short", "--via", "bulk", "--round", rid)
        self.assertEqual(code, 0, err)

    def test_card_without_tag(self):
        data = board()
        del data["sections"][0]["cards"][0]["tag"]
        with open(self.board_path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        rid = self.answered_and_read()
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid)
        self.assertEqual(code, 1)
        self.assertIn("E-B1", err)
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid, "--no", "Q41")
        self.assertEqual(code, 0, err)

    def test_no_must_match_tag(self):
        rid = self.answered_and_read()
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid, "--no", "Q99")
        self.assertEqual(code, 1)
        self.assertIn("E-B1", err)

    def test_recommend_content_only_from_its_block(self):
        data = board()
        blocks = data["sections"][0]["cards"][0]["blocks"]
        blocks[1]["title"] = "前提"  # 「推奨の中身」の塊が無いカード
        with open(self.board_path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        rid = self.answered_and_read()
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid)
        self.assertEqual(code, 0, err)
        self.assertEqual(json.loads(out)["recommend"]["content"], [])

    def test_round_must_be_answered(self):
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round",
                                      "01M5QPYJ0RXFEAS3FJCYF4S6NB")
        self.assertEqual(code, 1)
        self.assertIn("E-R1", err)
        self.assertEqual(self.lines(), [])

    def test_unreadable_board_is_exit_2(self):
        rid = self.answered_and_read()
        code, out, err = self.run_main("collect", self.path, "--board", os.path.join(self.tmp.name, "none.json"),
                                       "--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid)
        self.assertEqual(code, 2)


class CheckTest(Base):
    def write_raw(self, lines):
        with open(self.path, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")

    def test_broken_line(self):
        self.write_raw(["not json"])
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 1)
        self.assertIn("E-J1 1行目", err)

    def test_duplicate_id(self):
        ev = {"id": "01M5QPYJ0RXFEAS3FJCYF4S6NB", "at": "2026-10-26T00:00:00Z", "type": "withdrawn",
              "key": "i900_lib", "reason": "要らなくなった"}
        self.write_raw([json.dumps(ev, ensure_ascii=False)] * 2)
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 1)
        self.assertIn("E-I1 2行目", err)

    def test_reference_to_later_line(self):
        sent_id = "01M5QPYJ0RXFEAS3FJCYF4S6NC"
        rec = {"id": "01M5QPYJ0RXFEAS3FJCYF4S6NB", "at": "2026-10-26T00:00:00Z", "type": "received",
               "keys": ["i900_lib"], "sent": sent_id, "how": "reply"}
        sent = {"id": sent_id, "at": "2026-10-26T00:00:01Z", "type": "sent", "keys": ["i900_lib"],
                "kind": "answer", "to": "子", "ref": "oe:1"}
        self.write_raw([json.dumps(rec, ensure_ascii=False), json.dumps(sent, ensure_ascii=False)])
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 1, "受け取りは、それより前の送信だけを指せる")
        self.assertIn("E-R1 1行目", err)

    def test_past_announced_with_other_url_is_checked(self):
        pub = {"id": "01M5QPYJ0RXFEAS3FJCYF4S6NB", "at": "2026-10-26T00:00:00Z", "type": "published", "url": URL,
               "version": "v1", "open": ["i900_lib", "i900_add"], "added": ["i900_add"], "held": []}
        ann = {"id": "01M5QPYJ0RXFEAS3FJCYF4S6NC", "at": "2026-10-26T00:00:01Z", "type": "announced",
               "url": URL + "#now", "bulk": ["i900_lib", "i900_add"], "added": []}
        self.write_raw([json.dumps(pub, ensure_ascii=False), json.dumps(ann, ensure_ascii=False)])
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 1, "前の行の announced にも、url に関係なく E-R2 を当てる")
        self.assertIn("E-R2 2行目.bulk", err)
        code, out, err = self.run_main("add", self.path, "withdrawn", "--data",
                                       json.dumps({"key": "i900_lib", "reason": "要らなくなった"}, ensure_ascii=False))
        self.assertEqual(code, 1, "誤りのある台帳には書き足さない")
        self.assertIn("E-R2 2行目.bulk", err)

    def test_missing_ledger_is_exit_2(self):
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 2)


class RobustnessTest(Base):
    def write_raw(self, objs):
        with open(self.path, "w", encoding="utf-8") as f:
            for o in objs:
                f.write(json.dumps(o, ensure_ascii=False) + "\n")

    def test_bad_types_report_rules_without_crash(self):
        self.write_raw([
            {"id": "01M5QPYJ0RXFEAS3FJCYF4S6NB", "at": "2026-10-26T00:00:00Z", "type": "announced", "url": URL, "bulk": ["i900_lib", 1], "added": []},
            {"id": "01M5QPYJ0RXFEAS3FJCYF4S6NC", "at": "2026-10-26T00:00:01Z", "type": []},
        ])
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 1)
        self.assertIn("E-K1 1行目", err)
        self.assertIn("E-T1 2行目", err)
        self.assertNotIn("Traceback", err)

    def test_invalid_line_is_not_a_reference(self):
        bad = {"id": "01M5QPYJ0RXFEAS3FJCYF4S6NB", "at": "2026-10-26T00:00:00Z", "type": "answered", "where": "page"}
        read = {"id": "01M5QPYJ0RXFEAS3FJCYF4S6NC", "at": "2026-10-26T00:00:01Z", "type": "read",
                "round": "01M5QPYJ0RXFEAS3FJCYF4S6NB", "url": URL, "count": 1}
        self.write_raw([bad, read])
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 1)
        self.assertIn("E-F2 1行目", err)
        self.assertIn("E-R1 2行目", err)

    def test_pick_page_with_omitted_numbers(self):
        page = {"format": 1, "title": "候補から選ぶ", "kind": "pick", "status": "awaiting", "why": "量が多い一覧",
                "source": {"repo": "example"}, "sections": [
                    {"type": "decisions", "title": "選び方", "cards": [
                        {"key": "pick_tools", "title": "どの候補を試すか", "recommend": "chosen", "select": {"max": 2},
                         "blocks": [{"title": "何を決めるか", "points": ["選ぶ。"]}, {"title": "推奨の中身", "points": ["候補2 を試す。"]}],
                         "options": [{"key": "chosen", "label": "選んだ候補を試す"}, {"key": "none", "label": "試さない"}]}]},
                    {"type": "table", "title": "表1", "columns": [{"key": "no", "label": "番号", "type": "no"}, {"key": "name", "label": "名前"}],
                     "rows": [{"name": "A"}, {"name": "B"}]},
                    {"type": "table", "title": "表2", "columns": [{"key": "no", "label": "番号", "type": "no"}, {"key": "name", "label": "名前"}],
                     "rows": [{"name": "C"}]}]}
        p = os.path.join(self.tmp.name, "pick.json")
        with open(p, "w", encoding="utf-8") as f:
            json.dump(page, f, ensure_ascii=False)
        rid = self.answered_and_read()
        code, out, err = self.run_main("collect", self.path, "--board", p, "--key", "pick_tools", "--choice", "chosen",
                                       "--via", "page", "--round", rid, "--no", "Q47", "--rows", "候補2,候補3")
        self.assertEqual(code, 0, err)
        self.assertEqual(json.loads(out)["rows"], [{"no": "候補2", "content": {"名前": "B"}}, {"no": "候補3", "content": {"名前": "C"}}])

    def test_corrected_may_carry_rows(self):
        rid = self.answered("Q43 は候補3 にして")
        self.add("corrected", {"round": rid, "key": "i900_pick", "choice": {"key": "chosen", "label": "選んだ店で試す"},
                               "words": "Q43 は候補3 にして", "rows": [{"no": "候補3", "content": {"店": "本店"}}]})


class CannotJudgeTest(Base):
    """「判断できない」（cannot_judge）と「任せる」（_delegate）と書き直したカード（replaces）（#755）。

    DJ-8 の受け付けるかどうかの表の欄を、key の状態ごとに1つずつ見る。承認の記録（recorded）と渡した記録（sent）は、
    同じ作業（issue_tag）に説明を待っている問い（unresolved）があるあいだ止まる。"""

    ASK = {"keys": ["i900_lib", "i900_add", "i900_pick", "i900_approve"], "from": "子 #900",
           "file": ".oe/question-900-1.json", "stops": True, "route": "board"}
    CLASSES = {"i900_lib": "implementation_approach", "i900_add": "record_location", "i900_pick": "pr_split"}

    def setUp(self):
        super().setUp()
        data = board()
        cards = data["sections"][0]["cards"]
        for key, tag in (("i900_lib_v2", "Q44"), ("i900_lib_v3", "Q45"), ("i900_approve", "Q46")):
            c = copy.deepcopy(cards[0])
            c["key"], c["tag"] = key, tag
            cards.append(c)
        cards[-1]["recommend"] = "b"  # 承認のカードの推奨は2つ目の選択肢（任せたときに最初の選択肢を書かないことを見る）
        with open(self.board_path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        self.add("asked", dict(self.ASK, classes=self.CLASSES))

    def fresh(self):
        self.tearDown()
        self.setUp()

    def take(self, key, choice, via, rid, *extra):
        return self.collect("--key", key, "--choice", choice, "--via", via, "--round", rid, *extra)

    def cj(self, key, rid, *extra, expect=0):
        code, out, err = self.take(key, "_cannot_judge", "page", rid, *extra)
        self.assertEqual(code, expect, err)
        return json.loads(out) if code == 0 else err

    def cj_round(self, *keys):
        rid = self.answered_and_read(cannot_judge=list(keys))
        for k in keys:
            self.cj(k, rid)
        return rid

    def rewrite(self, old, new):
        self.add("asked", dict(self.ASK, keys=[new], replaces={new: old}))

    def approve(self, keys, expect=0):
        return self.add("recorded", {"keys": keys, "kind": "approval", "ref": ".oe/decision-900-gate3.md"}, expect=expect)

    def raw(self, ev):
        """ledger.py を通さずに1行を書き足す（check が止めることを見るため）。"""
        ev = dict({"id": ledger.new_id({e["id"] for e in self.lines()}), "at": "2026-12-14T00:00:00Z"}, **ev)
        with open(self.path, "a", encoding="utf-8") as f:
            f.write(json.dumps(ev, ensure_ascii=False) + "\n")
        return ev

    def assert_check_fails(self, rule):
        code, out, err = self.run_main("check", self.path)
        self.assertEqual(code, 1, err)
        self.assertIn(rule, err)

    def assert_take_rejected(self, rule, key, choice, via, rid, *extra):
        before = self.lines()
        code, out, err = self.take(key, choice, via, rid, *extra)
        self.assertEqual(code, 1, (key, choice, via))
        self.assert_rejected(err, rule, before)

    def unresolved(self, key):
        return ledger.state_of_entries(ledger.read_ledger(self.path)).unresolved(key)

    def corrected(self, key, rid, choice="a", expect=0, **more):
        return self.add("corrected", dict({"round": rid, "key": key, "choice": {"key": choice, "label": "A を使う"},
                                           "words": "やっぱり"}, **more), expect=expect)

    def test_constants_match_the_page_tool(self):
        path = os.path.join(os.path.dirname(SKILL), "html-one-pager", "build.py")
        if not os.path.exists(path):
            self.skipTest("html-one-pager が隣のフォルダに無い")
        spec = importlib.util.spec_from_file_location("html_one_pager_build_for_ledger", path)
        build = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(build)
        self.assertEqual((ledger.CANNOT_JUDGE, ledger.DELEGATE), (build.CANNOT_JUDGE, build.DELEGATE))

    def test_collect_writes_cannot_judge_not_collected(self):
        rid = self.answered_and_read(cannot_judge=["i900_lib"])
        ev = self.cj("i900_lib", rid, "--note", "前提が分からない")
        self.assertEqual(ev["type"], "cannot_judge")
        self.assertEqual((ev["no"], ev["title"], ev["via"], ev["signal"], ev["note"]),
                         ("Q41", "どちらのライブラリにするか", "page", "choice", "前提が分からない"))
        self.assertEqual(ev["recommend"]["key"], "a")
        self.assertNotIn("choice", ev)
        self.assertNotIn("rows", ev)
        self.assertEqual(self.run_main("check", self.path)[0], 0)
        self.assertTrue(self.unresolved("i900_lib"))

    def test_signal_note_goes_only_with_page(self):
        rid = self.answered_and_read(cannot_judge=["i900_lib"])
        self.assert_take_rejected("E-B5", "i900_lib", "_cannot_judge", "conversation", rid, "--signal", "note")
        self.assert_take_rejected("E-B5", "i900_add", "a", "page", rid, "--signal", "choice")  # 組に無い問いの答えに書かない
        self.assertEqual(self.cj("i900_lib", rid, "--signal", "note")["signal"], "note")

    def test_bulk_and_rows_are_refused(self):
        rid = self.answered_and_read(cannot_judge=["i900_pick"])
        self.add("announced", {"url": URL, "bulk": ["i900_lib", "i900_pick"], "added": []})
        self.assert_take_rejected("一括の答えで _cannot_judge は書かない", "i900_pick", "_cannot_judge", "bulk", rid)
        self.assert_take_rejected("E-B2", "i900_pick", "_cannot_judge", "page", rid, "--rows", "候補1")
        self.assert_take_rejected("E-B2", "i900_pick", "_cannot_judge", "page", rid, "--rows", "")
        self.assertNotIn("rows", self.cj("i900_pick", rid))

    def test_collect_needs_the_read_of_the_round_and_the_key_in_its_set(self):
        rid = self.answered()
        for choice in ("a", "_cannot_judge", "_delegate"):
            self.assert_take_rejected("E-B4", "i900_lib", choice, "page", rid)
        self.add("read", {"round": rid, "url": URL, "count": 3, "cannot_judge": ["i900_add"]})
        self.assert_take_rejected("E-B5", "i900_lib", "_cannot_judge", "page", rid)

    def test_same_key_twice_in_a_round(self):
        rid = self.answered_and_read(cannot_judge=["i900_lib"])
        ev = self.cj("i900_lib", rid)
        self.assert_take_rejected("E-B5", "i900_lib", "_cannot_judge", "page", rid)
        self.raw({k: v for k, v in ev.items() if k not in ("id", "at")})
        self.assert_check_fails("E-R3")

    def test_check_needs_the_key_in_the_read_set_before(self):
        rid = self.answered_and_read(cannot_judge=[])
        self.raw({"type": "cannot_judge", "round": rid, "key": "i900_lib", "no": "Q41", "title": "t",
                  "recommend": {"key": "a", "label": "A", "content": []}, "note": "", "via": "page", "signal": "choice"})
        self.assert_check_fails("E-R3")

    def test_add_refuses_cannot_judge(self):
        before = self.lines()
        self.assert_rejected(self.add("cannot_judge", {"key": "i900_lib"}, expect=1), "E-A1", before)

    def test_reserved_choices_are_not_written_as_answers(self):
        rid = self.answered_and_read()
        before = self.lines()
        for key in ("_cannot_judge", "_delegate"):
            self.assert_rejected(self.corrected("i900_lib", rid, choice=key, expect=1), "E-V2", before)
        for key in ("_cannot_judge", "_delegate"):
            with self.subTest(collected_choice=key):
                self.fresh()
                rid = self.answered_and_read()
                self.raw({"type": "collected", "round": rid, "key": "i900_lib", "no": "Q41", "title": "t",
                          "recommend": {"key": "a", "label": "A", "content": []}, "choice": {"key": key, "label": "x"},
                          "note": "", "via": "page"})
                self.assert_check_fails("E-V2 ")
                self.assert_check_fails("%s は choice に書かない" % key)

    def test_read_set_shape(self):
        rid = self.answered()
        before = self.lines()
        self.assert_rejected(self.add("read", {"round": rid, "url": URL, "count": 1, "cannot_judge": "i900_lib"}, expect=1),
                             "E-F2", before)
        self.assert_rejected(self.add("read", {"round": rid, "url": URL, "count": 1, "cannot_judge": ["Bad"]}, expect=1),
                             "E-K1", before)

    # DJ-8 の表の列ごと
    def test_key_that_received_cannot_judge_itself(self):
        self.cj_round("i900_lib")
        rid = self.answered_and_read(cannot_judge=["i900_lib"])  # 次の回もページに「判断できない」が残っている
        self.assert_take_rejected("E-B5", "i900_lib", "_cannot_judge", "page", rid)  # 書き直すまで数え直さない
        for via in ("page", "child_pane"):
            self.assert_take_rejected("E-B5", "i900_lib", "a", via, rid)
            self.assert_take_rejected("E-B5", "i900_lib", "_delegate", via, rid)
        self.add("announced", {"url": URL, "bulk": ["i900_lib"], "added": []})
        self.assert_take_rejected("E-B5", "i900_lib", "a", "bulk", rid)
        before = self.lines()
        self.assert_rejected(self.corrected("i900_lib", rid, expect=1), "E-U1", before)
        # 組に書いた回には、会話の答えも書かない（その回の値は「判断できない」と決めたので）
        self.assert_take_rejected("E-B5", "i900_lib", "b", "conversation", rid, "--words", "Q41 は B")
        before = self.lines()
        self.assert_rejected(self.approve(["i900_approve"], expect=1), "E-U1", before)
        # 終わり方3: 書き直す前に、次の回で会話で名指しした答え
        rid = self.answered_and_read()
        code, out, err = self.take("i900_lib", "b", "conversation", rid, "--words", "Q41 は B")
        self.assertEqual(code, 0, err)
        self.assertFalse(self.unresolved("i900_lib"))
        self.approve(["i900_approve"])

    def test_key_that_received_cannot_judge_itself_ends_by_withdrawn(self):
        # 表の「自分で判断できないを受けた」欄の withdrawn: 受け付けて、終わり方2 で説明待ちが終わる
        self.cj_round("i900_lib")
        self.assertTrue(self.unresolved("i900_lib"))
        before = self.lines()
        self.assert_rejected(self.approve(["i900_approve"], expect=1), "E-U1", before)
        self.add("withdrawn", {"key": "i900_lib", "reason": "子の作業が取り消された"})
        self.assertFalse(self.unresolved("i900_lib"))
        self.approve(["i900_approve"])
        self.assertEqual(self.run_main("check", self.path)[0], 0)

    def test_same_round_page_answer_after_the_read_is_refused(self):
        # 同じ回: read の組に入った key には、cannot_judge を書く前でも、ページ・一括の答えを書かない
        rid = self.answered_and_read(cannot_judge=["i900_lib"])
        self.assert_take_rejected("E-B5", "i900_lib", "a", "page", rid)

    def test_rewritten_card_not_yet_collected(self):
        for end in ("page", "conversation", "child_pane", "withdrawn"):
            with self.subTest(end=end):
                self.fresh()
                self.cj_round("i900_lib")
                self.rewrite("i900_lib", "i900_lib_v2")
                rid = self.answered_and_read()
                self.add("announced", {"url": URL, "bulk": ["i900_lib_v2"], "added": []})  # 誤って一括の範囲に入れても
                self.assert_take_rejected("E-B5", "i900_lib_v2", "a", "bulk", rid)
                before = self.lines()
                self.assert_rejected(self.corrected("i900_lib_v2", rid, expect=1), "E-U1", before)
                self.assertTrue(self.unresolved("i900_lib") and self.unresolved("i900_lib_v2"))
                before = self.lines()
                self.assert_rejected(self.approve(["i900_approve"], expect=1), "E-U1", before)
                if end == "withdrawn":
                    self.add("withdrawn", {"key": "i900_lib_v2", "reason": "子の作業が取り消された"})  # 終わり方2
                else:
                    code, out, err = self.take("i900_lib_v2", "a", end, rid)  # 終わり方1
                    self.assertEqual(code, 0, err)
                self.assertFalse(self.unresolved("i900_lib"))
                self.approve(["i900_approve"])

    def test_rewritten_away_key(self):
        self.cj_round("i900_lib")
        self.rewrite("i900_lib", "i900_lib_v2")
        rid = self.answered_and_read(cannot_judge=["i900_lib"])
        self.assert_take_rejected("E-B5", "i900_lib", "_cannot_judge", "page", rid)
        for via in ("page", "conversation", "child_pane"):
            self.assert_take_rejected("E-B5", "i900_lib", "a", via, rid)
        # 一括の答え: 表の「書き直された元の key」の欄で断る（元の key は自分でも「判断できない」を受けているので、
        # 別の欄の決まりでも止まる。この欄の決まりで止まったことを、誤りの文で見る）
        rid_bulk = self.answered_and_read()
        self.add("announced", {"url": URL, "bulk": ["i900_lib"], "added": []})
        self.assert_take_rejected("E-B5 --key: i900_lib は書き直された問い", "i900_lib", "a", "bulk", rid_bulk)
        before = self.lines()
        self.assert_rejected(self.corrected("i900_lib", rid, expect=1), "E-R4", before)
        self.add("withdrawn", {"key": "i900_lib", "reason": "記録だけ"})
        self.assertTrue(self.unresolved("i900_lib"))  # 最後の key（書き直したカード）はまだ回収していない
        # 書き直したカードを回収して終わったあとも、元の key には訂正を書かない（訂正は最後の key に書く）
        code, out, err = self.take("i900_lib_v2", "a", "page", rid)
        self.assertEqual(code, 0, err)
        self.assertFalse(self.unresolved("i900_lib"))
        for more in ({}, {"choice": "b", "delegated": True}):
            with self.subTest(more=more):
                before = self.lines()
                self.assert_rejected(self.corrected("i900_lib", rid, expect=1, **more), "E-R4", before)
        before = self.lines()
        self.assert_rejected(self.corrected("i900_lib_v2", rid, choice="b", delegated=True, expect=1), "E-V2", before)
        self.corrected("i900_lib_v2", rid, choice="b")

    def test_two_stage_rewrite_and_trace(self):
        self.cj_round("i900_lib")
        self.rewrite("i900_lib", "i900_lib_v2")
        rid = self.answered_and_read(cannot_judge=["i900_lib_v2"])
        self.cj("i900_lib_v2", rid)  # 書き直したカードでも分からない
        self.rewrite("i900_lib_v2", "i900_lib_v3")
        self.assertTrue(self.unresolved("i900_lib"))
        rid = self.answered_and_read()
        code, out, err = self.take("i900_lib_v3", "a", "page", rid)
        self.assertEqual(code, 0, err)
        self.add("sent", {"keys": ["i900_lib"], "kind": "answer", "to": "子 #900", "ref": "oe:1"})  # 元の key で送る
        self.assertEqual(self.run_main("check", self.path)[0], 0)
        code, out, err = self.run_main("trace", self.path, "--key", "i900_lib")
        evs = [json.loads(l) for l in out.splitlines()]
        self.assertIn(("collected", "i900_lib_v3"), [(e["type"], e.get("key")) for e in evs])
        code, out, err = self.run_main("trace", self.path, "--key", "i900_lib_v3")
        evs = [json.loads(l) for l in out.splitlines()]
        self.assertIn(("sent", ["i900_lib"]), [(e["type"], e.get("keys")) for e in evs])
        self.assertIn(("cannot_judge", "i900_lib"), [(e["type"], e.get("key")) for e in evs])

    def test_approval_guard_sees_a_key_only_in_the_read_set(self):
        # asked を書き忘れた問いでも、回の組に書いた key は承認の記録の照合に入る
        self.answered_and_read(cannot_judge=["i900_zzz"])
        before = self.lines()
        self.assert_rejected(self.approve(["i900_approve"], expect=1), "E-U1", before)
        self.approve(["i901_approve"])

    def test_answer_of_a_round_before_the_wait_is_refused(self):
        # 前の回の答えでは、あとで「判断できない」を受けた問いも、書き直したカードも終わらせない（Copilot の指摘）
        old = self.answered_and_read()
        self.cj_round("i900_lib")
        self.assert_take_rejected("E-B5", "i900_lib", "b", "conversation", old)
        self.rewrite("i900_lib", "i900_lib_v2")
        self.assert_take_rejected("E-B5", "i900_lib_v2", "a", "page", old)
        before = self.lines()
        self.assert_rejected(self.approve(["i900_approve"], expect=1), "E-U1", before)
        # ledger.py を通さずに古い回の答えを書いても、解決したとは数えない
        self.raw({"type": "collected", "round": old, "key": "i900_lib_v2", "no": "Q44", "title": "t",
                  "recommend": {"key": "a", "label": "A を使う", "content": []},
                  "choice": {"key": "a", "label": "A を使う"}, "note": "", "via": "page"})
        self.assertTrue(self.unresolved("i900_lib"))
        new = self.answered_and_read()
        code, out, err = self.take("i900_lib_v2", "a", "page", new)
        self.assertEqual(code, 0, err)
        self.assertFalse(self.unresolved("i900_lib"))

    def test_answer_of_the_round_that_put_the_key_in_its_set_does_not_resolve(self):
        self.cj_round("i900_lib")
        rid = self.answered_and_read(cannot_judge=["i900_lib"])  # 次の回もページに「判断できない」が残っている
        self.raw({"type": "collected", "round": rid, "key": "i900_lib", "no": "Q41", "title": "t",
                  "recommend": {"key": "a", "label": "A を使う", "content": []},
                  "choice": {"key": "b", "label": "B を使う"}, "note": "", "via": "conversation"})
        self.assertTrue(self.unresolved("i900_lib"))

    def test_malformed_row_does_not_crash_collect_or_trace(self):
        rid = self.answered()  # read の無い回: 状態から決める誤り（E-B4）より先に、台帳の誤りで止まること
        self.raw({"type": "asked", "keys": ["i900_x"], "from": "x", "file": "f", "stops": True, "route": "board",
                  "replaces": ["i900_x"]})
        code, out, err = self.run_main("trace", self.path, "--key", "i900_lib")
        self.assertEqual(code, 0, err)
        code, out, err = self.take("i900_lib", "a", "page", rid)
        self.assertEqual(code, 1, err)
        self.assertIn("台帳に誤りがある", err)
        self.assertNotIn("E-B4", err)
        self.assertNotIn("Traceback", err)

    def test_two_cards_in_one_round(self):
        self.cj_round("i900_lib", "i900_add")
        self.assertTrue(self.unresolved("i900_lib") and self.unresolved("i900_add"))
        self.assertFalse(self.unresolved("i900_pick"))

    # 承認の記録と渡した記録（DJ-12 の2つ目の保護・H1）
    def test_approval_needs_an_issue_tag(self):
        before = self.lines()
        for keys in (["approve_plan"], ["cockpit_i900_go"], ["sup_engine_i900_go"], ["i900_approve", "approve_plan"]):
            self.assert_rejected(self.approve(keys, expect=1), "E-U2", before)
        self.approve(["i900_approve"])
        self.approve(["billing_i900_approve"])
        self.add("recorded", {"keys": ["approve_plan"], "kind": "intake", "ref": "https://example.com/c/1"})

    def test_approval_is_held_while_a_question_of_the_work_waits(self):
        rid = self.answered_and_read(cannot_judge=["i900_lib"])
        # 承認のカードを、cannot_judge を書く前に回収して止まった（read の組だけがある）
        code, out, err = self.take("i900_approve", "a", "page", rid)
        self.assertEqual(code, 0, err)
        before = self.lines()
        self.assert_rejected(self.approve(["i900_approve"], expect=1), "E-U1", before)
        # 承認のカードが別の問いのファイルにあっても、同じ作業なら止まる
        self.add("asked", dict(self.ASK, keys=["i900_go"], file=".oe/question-900-2.json"))
        before = self.lines()
        self.assert_rejected(self.approve(["i900_go"], expect=1), "E-U1", before)
        # ほかのリポジトリの同じ番号の作業は、別の作業として止めない
        self.approve(["billing_i900_approve"])
        # 説明を待つ問いの key を渡した記録は止める。同じ作業のほかの問いの答えは渡せる
        before = self.lines()
        err = self.add("sent", {"keys": ["i900_lib", "i900_add"], "kind": "answer", "to": "子 #900", "ref": "oe:2"}, expect=1)
        self.assert_rejected(err, "E-U1", before)
        self.add("sent", {"keys": ["i900_add"], "kind": "answer", "to": "子 #900", "ref": "oe:3"})

    def test_bundled_file_only_holds_its_own_work(self):
        self.add("asked", {"keys": ["i901_x", "cockpit_y"], "from": "統括", "file": ".oe/question-cockpit-1.json",
                           "stops": False, "route": "board"})
        self.answered_and_read(cannot_judge=["i901_x"])
        self.approve(["i900_approve"])
        before = self.lines()
        self.assert_rejected(self.approve(["i901_ok"], expect=1), "E-U1", before)

    # 問いの種類と書き直しの形（DJ-4・DJ-5）
    def test_classes_shape(self):
        before = self.lines()
        for classes in ("design", {"i900_lib": "Design"}, {"i900_zzz": "design"}, {}):
            with self.subTest(classes=classes):
                self.assert_rejected(self.add("asked", dict(self.ASK, keys=["i900_lib"], classes=classes), expect=1), "E-F2", before)
        self.add("asked", dict(self.ASK, keys=["i900_lib"], classes={"i900_lib": "design_choice"}))

    def test_replaces_rules(self):
        self.cj_round("i900_lib")
        cases = [
            ({"keys": ["i900_lib_v2", "i900_x"], "replaces": {"i900_lib_v2": "i900_lib", "i900_x": "i900_lib"}}, "E-F2"),
            ({"keys": ["i900_lib"], "replaces": {"i900_lib": "i900_lib"}}, "E-F2"),
            ({"keys": ["i900_other"], "replaces": {"i900_lib_v2": "i900_lib"}}, "E-R4"),   # 新しい key が keys に無い
            ({"keys": ["i900_add"], "replaces": {"i900_add": "i900_lib"}}, "E-R4"),        # 前の行に出た key
            ({"keys": ["i901_lib_v2"], "replaces": {"i901_lib_v2": "i900_lib"}}, "E-R4"),  # 前置き（作業）が違う
            ({"keys": ["i900_pick_v2"], "replaces": {"i900_pick_v2": "i900_pick"}}, "E-R4"),  # 元の問いが受けていない
            ({"keys": ["i900_add_v2"], "replaces": {"i900_add_v2": "i900_add"}}, "E-R4"),  # 組にあるが cannot_judge がまだ
        ]
        self.answered_and_read(cannot_judge=["i900_add"])
        for over, rule in cases:
            with self.subTest(over=over):
                before = self.lines()
                self.assert_rejected(self.add("asked", dict(self.ASK, **over), expect=1), rule, before)
        self.rewrite("i900_lib", "i900_lib_v2")
        before = self.lines()
        err = self.add("asked", dict(self.ASK, keys=["i900_lib_v9"], replaces={"i900_lib_v9": "i900_lib"}), expect=1)
        self.assert_rejected(err, "E-R4", before)  # 同じ元の key を2つの asked で書き直さない

    def test_rewritten_card_keeps_the_added_mark_until_collected(self):
        self.cj_round("i900_lib")
        self.rewrite("i900_lib", "i900_lib_v2")
        pub = {"url": URL, "version": "2026-12-14 09:00 JST", "open": ["i900_lib_v2", "i900_add"], "held": []}
        before = self.lines()
        self.assert_rejected(self.add("published", dict(pub, added=[]), expect=1), "E-R5", before)
        self.add("published", dict(pub, added=["i900_lib_v2"]))
        rid = self.answered_and_read()
        code, out, err = self.take("i900_lib_v2", "a", "page", rid)
        self.assertEqual(code, 0, err)
        self.add("published", dict(pub, added=[]))

    # 「任せる」（DJ-15）
    def test_delegate_writes_the_recommendation(self):
        rid = self.answered_and_read()
        code, out, err = self.take("i900_lib", "_delegate", "page", rid)
        self.assertEqual(code, 0, err)
        ev = json.loads(out)
        self.assertEqual((ev["type"], ev["choice"], ev["delegated"]), ("collected", {"key": "a", "label": "A を使う"}, True))
        # 推奨が選択肢の最初でないカードでも、推奨を書く
        code, out, err = self.take("i900_approve", "_delegate", "child_pane", rid)
        self.assertEqual(code, 0, err)
        self.assertEqual(json.loads(out)["choice"], {"key": "b", "label": "B を使う"})
        code, out, err = self.take("i900_pick", "_delegate", "conversation", rid, "--rows", "候補1")
        self.assertEqual(code, 0, err)
        ev = json.loads(out)
        self.assertEqual((ev["choice"]["key"], ev["delegated"], [r["no"] for r in ev["rows"]]), ("chosen", True, ["候補1"]))
        self.assertEqual(self.run_main("check", self.path)[0], 0)

    def test_delegate_rules(self):
        rid = self.answered_and_read()
        self.add("announced", {"url": URL, "bulk": ["i900_lib"], "added": []})
        self.assert_take_rejected("一括の答えで _delegate は書かない", "i900_lib", "_delegate", "bulk", rid)
        self.assert_take_rejected("E-B2", "i900_pick", "_delegate", "page", rid)  # 選んだ行を求める
        code, out, err = self.take("i900_lib", "a", "page", rid)
        self.assertEqual(code, 0, err)
        before = self.lines()
        self.assert_rejected(self.corrected("i900_lib", rid, choice="b", delegated=True, expect=1), "E-V2", before)
        self.corrected("i900_lib", rid, choice="a", delegated=True)
        before = self.lines()  # 回収の無い key は推奨が分からないので、任せた訂正を書かない
        self.assert_rejected(self.corrected("i900_add", rid, choice="short", delegated=True, expect=1), "E-V2", before)
        self.raw({"type": "collected", "round": rid, "key": "i900_add", "no": "Q42", "title": "t",
                  "recommend": {"key": "short", "label": "短い名前にする", "content": []},
                  "choice": {"key": "long", "label": "長い名前にする"}, "note": "", "via": "page", "delegated": True})
        self.assert_check_fails("E-V2")

    # 数え方のコマンド（9節・DJ-4・H2）
    def test_counting_command_in_skill(self):
        if shutil.which("jq") is None:
            self.skipTest("jq が無い")
        with open(os.path.join(SKILL, "SKILL.md"), encoding="utf-8") as f:
            m = re.search(r"```bash\n(jq -s .*?)\n```", f.read(), re.S)
        self.assertIsNotNone(m, "SKILL.md に数え方のコマンドが無い")
        cmd = m.group(1)
        self.assertEqual(cmd.count(".oe/board-ledger.jsonl"), 1)
        cmd = cmd.replace(".oe/board-ledger.jsonl", shlex.quote(self.path))
        # 1回目: Q41 は判断できない・Q42 は推奨と違う選択・Q46 は任せる（種類なし）・Q43 は一括の答え
        rid = self.answered_and_read(cannot_judge=["i900_lib"])
        self.cj("i900_lib", rid)
        for key, choice, via, extra in (("i900_add", "long", "page", ()), ("i900_approve", "_delegate", "page", ())):
            code, out, err = self.take(key, choice, via, rid, *extra)
            self.assertEqual(code, 0, err)
        self.add("announced", {"url": URL, "bulk": ["i900_pick"], "added": []})
        code, out, err = self.take("i900_pick", "chosen", "bulk", rid, "--rows", "候補1")
        self.assertEqual(code, 0, err)
        # 2回目: 書き直したカード（種類を写し忘れた）に補足だけの相談。3回目: 2段目の書き直しで推奨
        self.rewrite("i900_lib", "i900_lib_v2")
        rid = self.answered_and_read(cannot_judge=["i900_lib_v2"])
        self.cj("i900_lib_v2", rid, "--signal", "note")
        self.add("asked", dict(self.ASK, keys=["i900_lib_v3"], replaces={"i900_lib_v3": "i900_lib_v2"},
                               classes={"i900_lib_v3": "implementation_approach"}))
        rid = self.answered_and_read()
        code, out, err = self.take("i900_lib_v3", "a", "page", rid)
        self.assertEqual(code, 0, err)
        self.corrected("i900_lib_v3", rid, choice="b")  # 訂正は数えない
        code, out, err = self.take("i900_add", "short", "page", rid)  # 同じ key の2つ目の回収は数えない（最初を数える）
        self.assertEqual(code, 0, err)
        self.assertEqual(self.run_main("check", self.path)[0], 0)
        r = subprocess.run(["bash", "-c", cmd], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(json.loads(r.stdout), {
            "by_class": {"implementation_approach": {"cannot_judge": 1, "note": 1, "recommend": 1},
                         "record_location": {"not_recommend": 1}, "pr_split": {"bulk": 1}, "_unset": {"delegated": 1}},
            "by_no": {"Q41": {"cannot_judge": 1, "note": 1, "recommend": 1}, "Q42": {"not_recommend": 1},
                      "Q43": {"bulk": 1}, "Q46": {"delegated": 1}}})


class TraceTest(Base):
    def test_trace_lists_one_key(self):
        a = {"keys": ["i900_lib"], "from": "子 #900", "file": ".oe/question-900-1.json", "stops": True, "route": "board"}
        self.add("asked", a)
        self.add("asked", dict(a, keys=["i900_add"]))
        rid = self.answered()
        self.add("read", {"round": rid, "url": URL, "count": 3})
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid)
        self.assertEqual(code, 0, err)
        self.add("asked", dict(a, keys=["i900_pick"]))  # 別の問いの出来事が挟まる
        sent = self.add("sent", {"keys": ["i900_lib"], "kind": "answer", "to": "子 #900", "ref": "oe:1"})
        self.add("received", {"keys": ["i900_lib"], "sent": sent["id"], "how": "reply"})
        code, out, err = self.run_main("trace", self.path, "--key", "i900_lib")
        self.assertEqual(code, 0, err)
        types = [json.loads(l)["type"] for l in out.splitlines()]
        self.assertEqual(types, ["asked", "answered", "collected", "sent", "received"])
        self.assertNotIn("i900_add", out)
        self.assertNotIn("i900_pick", out)


L1 = "01ABCDEFGHJKMNPQRSTVWXYZ01"
HOLD_PY = """import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_RDONLY)
fcntl.flock(fd, fcntl.LOCK_EX)
open(sys.argv[2], "w").close()
time.sleep(float(sys.argv[3]))
"""


class GuardTest(unittest.TestCase):
    """#727: 作業層の台帳に書くときの、判断ボードの書き込みのロックと付け替えの検査（DJ-9）。"""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.ws = os.path.join(self.tmp.name, "ws")
        self.oe = os.path.join(self.ws, ".oe")
        os.makedirs(os.path.join(self.oe, "supervisors", "beta"))
        self.rws = os.path.realpath(self.ws)
        self.root_ledger = os.path.join(self.oe, "board-ledger.jsonl")
        self.beta_ledger = os.path.join(self.oe, "supervisors", "beta", "board-ledger.jsonl")
        self.board_path = os.path.join(self.tmp.name, "board.json")
        with open(self.board_path, "w", encoding="utf-8") as f:
            json.dump(board(), f, ensure_ascii=False)

    def tearDown(self):
        self.tmp.cleanup()

    def run_main(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = ledger.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    def add_to(self, path):
        return self.run_main("add", path, "withdrawn", "--data", json.dumps({"key": "i900_lib", "reason": "要らなくなった"}, ensure_ascii=False))

    def journal(self, phase, old="", new="engine", raw=None):
        p = os.path.join(self.oe, ".supervisor-rename-%s.json" % L1)
        with open(p, "w", encoding="utf-8") as f:
            f.write(raw if raw is not None else json.dumps(
                {"lease_id": L1, "generation": 1, "nonce": "n", "pid": 1, "phase": phase, "old_name": old, "new_name": new,
                 "board": os.path.join(self.oe, "START-HERE.md")}))
        return p

    def mark(self, d, new):
        with open(os.path.join(d, ".renamed-to"), "w", encoding="utf-8") as f:
            json.dump({"new_name": new, "lease_id": L1, "closed": ["board.json", "board-ledger.jsonl"]}, f)

    def nlines(self, path):
        if not os.path.exists(path):
            return -1
        with open(path, encoding="utf-8") as f:
            return len([l for l in f.read().splitlines() if l.strip()])

    def hold(self, secs):
        ready = os.path.join(self.tmp.name, "ready")
        p = subprocess.Popen([sys.executable, "-c", HOLD_PY, self.oe, ready, str(secs)])
        for _ in range(200):
            if os.path.exists(ready):
                break
            time.sleep(0.05)
        return p

    def test_writes_in_work_layer(self):
        """陽性対照: 付け替えの記録も閉じた印も無ければ、作業層の台帳にいままでどおり書く。"""
        for path in (self.root_ledger, self.beta_ledger):
            code, _, err = self.add_to(path)
            self.assertEqual(code, 0, err)
            self.assertEqual(self.nlines(path), 1)

    def test_stopped_rename_of_this_place_stops(self):
        for phase in ("copying", "committed"):
            self.journal(phase)
            code, _, err = self.add_to(self.root_ledger)
            self.assertEqual(code, 2, err)
            self.assertIn("統括の名前の付け替え（名前なし から engine へ・lease %s・段 %s）が途中で止まっている" % (L1, phase), err)
            self.assertIn("台帳（%s）に書いていない" % self.root_ledger, err)
            self.assertEqual(self.nlines(self.root_ledger), -1, "台帳を作らない")
        # 新しい置き場（まだ無い統括のフォルダ）の台帳も、同じ付け替えの置き場なので止まる
        new_ledger = os.path.join(self.oe, "supervisors", "engine", "board-ledger.jsonl")
        code, _, err = self.add_to(new_ledger)
        self.assertEqual(code, 2, err)
        self.assertIn("名前なし から engine へ", err)

    def test_other_supervisors_rename_does_not_stop(self):
        self.journal("copying")
        code, _, err = self.add_to(self.beta_ledger)
        self.assertEqual(code, 0, err)
        self.assertEqual(self.nlines(self.beta_ledger), 1)

    def test_unreadable_journal_stops(self):
        p = self.journal("", raw="not json")
        code, _, err = self.add_to(self.beta_ledger)
        self.assertEqual(code, 2, err)
        self.assertIn("jq . %s" % os.path.realpath(p), err)
        # 段が無い記録と、知らない段の記録も、読めない記録と同じく止まる（Copilot の指摘）
        for raw in (json.dumps({"lease_id": L1, "new_name": "engine"}), json.dumps({"lease_id": L1, "phase": "bogus"})):
            p = self.journal("", raw=raw)
            code, _, err = self.add_to(self.beta_ledger)
            self.assertEqual(code, 2, err)
            self.assertIn("jq . %s" % os.path.realpath(p), err)

    def test_closed_journal_does_not_stop(self):
        self.journal("closed")
        code, _, err = self.add_to(self.root_ledger)
        self.assertEqual(code, 0, err)

    def test_closed_place_stops_and_does_not_create(self):
        self.mark(self.oe, "engine")
        code, _, err = self.add_to(self.root_ledger)
        self.assertEqual(code, 2, err)
        self.assertIn("統括の名前の付け替えで閉じている。閉じた置き場の台帳には書かない", err)
        self.assertIn("新しいパスは %s" % os.path.join(self.rws, ".oe", "supervisors", "engine", "board-ledger.jsonl"), err)
        self.assertEqual(self.nlines(self.root_ledger), -1)

    def test_collect_is_guarded_too(self):
        self.journal("copying")
        code, _, err = self.run_main("collect", self.root_ledger, "--board", self.board_path, "--key", "i900_lib",
                                     "--choice", "a", "--via", "conversation", "--round", "x")
        self.assertEqual(code, 2, err)
        self.assertIn("名前なし から engine へ", err)
        self.assertEqual(self.nlines(self.root_ledger), -1)

    def test_case_variant_spelling_is_guarded(self):
        """大文字と小文字の違う綴りでも、置き場はフォルダで決まるので止まる（区別する作業層でも同じ置き場の別のファイル）。"""
        self.journal("copying")
        path = os.path.join(self.oe, "BOARD-LEDGER.JSONL")
        code, _, err = self.add_to(path)
        self.assertEqual(code, 2, err)
        self.assertEqual(self.nlines(path), -1)

    def test_symlink_alias_is_guarded(self):
        code, _, err = self.add_to(self.root_ledger)
        self.assertEqual(code, 0, err)
        alias = os.path.join(self.tmp.name, "alias.jsonl")
        os.symlink(self.root_ledger, alias)
        self.journal("copying")
        code, _, err = self.add_to(alias)
        self.assertEqual(code, 2, err)
        self.assertEqual(self.nlines(self.root_ledger), 1, "symlink の別名で渡しても、実体の置き場で止まる")

    def test_oe_symlink_to_outside_is_guarded(self):
        """作業層の .oe 自体が symlink で、実体が .oe という名前の外にあっても、付け替えの途中なら止まる（実装SO の1回目の指摘）。"""
        real = os.path.join(self.tmp.name, "oe-real")
        os.makedirs(real)
        ws2 = os.path.join(self.tmp.name, "ws2")
        os.makedirs(ws2)
        os.symlink(real, os.path.join(ws2, ".oe"))
        with open(os.path.join(real, ".supervisor-rename-%s.json" % L1), "w", encoding="utf-8") as f:
            json.dump({"lease_id": L1, "generation": 1, "nonce": "n", "pid": 1, "phase": "copying", "old_name": "",
                       "new_name": "engine", "board": os.path.join(ws2, ".oe", "START-HERE.md")}, f)
        path = os.path.join(ws2, ".oe", "board-ledger.jsonl")
        code, _, err = self.add_to(path)
        self.assertEqual(code, 2, err)
        self.assertIn("名前なし から engine へ", err)
        self.assertEqual(self.nlines(path), -1)

    def test_waits_for_board_lock_then_writes(self):
        p = self.hold(1.0)
        try:
            t0 = time.monotonic()
            code, _, err = self.add_to(self.beta_ledger)
            waited = time.monotonic() - t0
        finally:
            p.wait()
        self.assertEqual(code, 0, err)
        self.assertGreaterEqual(waited, 0.5)

    def test_busy_board_lock_stops(self):
        p = self.hold(5.0)
        try:
            with mock.patch.object(ledger.boardlock, "LOCK_WAIT_SEC", 0.3):
                code, _, err = self.add_to(self.beta_ledger)
                self.assertEqual(code, 2, err)
                self.assertIn("もう一度実行する", err)
                # まだ無い統括のフォルダの台帳も、在る祖先から置き場を決めて同じロックを待つ
                code, _, err = self.add_to(os.path.join(self.oe, "supervisors", "gamma", "board-ledger.jsonl"))
                self.assertEqual(code, 2, err)
                self.assertIn("もう一度実行する", err)
        finally:
            p.terminate()
            p.wait()
        self.assertEqual(self.nlines(self.beta_ledger), -1)

    def test_outside_work_layer_does_not_take_the_lock(self):
        """作業層の外の台帳は、いまと同じにロックも検査もしない。"""
        p = self.hold(5.0)
        try:
            with mock.patch.object(ledger.boardlock, "LOCK_WAIT_SEC", 0.3):
                code, _, err = self.add_to(os.path.join(self.tmp.name, "board-ledger.jsonl"))
        finally:
            p.terminate()
            p.wait()
        self.assertEqual(code, 0, err)


class CommandLineTest(Base):
    def test_runs_as_script(self):
        r = subprocess.run([sys.executable, LEDGER_PY, "add", self.path, "withdrawn", "--data",
                            json.dumps({"key": "i900_lib", "reason": "要らなくなった"}, ensure_ascii=False)],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        r = subprocess.run([sys.executable, LEDGER_PY, "check", self.path], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        r = subprocess.run([sys.executable, LEDGER_PY], capture_output=True, text=True)
        self.assertEqual(r.returncode, 2)


if __name__ == "__main__":
    unittest.main()
