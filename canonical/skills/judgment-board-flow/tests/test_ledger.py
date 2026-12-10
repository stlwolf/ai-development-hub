#!/usr/bin/env python3
"""ledger.py の検査。標準の unittest だけを使う。

走らせ方: python3 tests/test_ledger.py （どの作業ディレクトリからでもよい）

誤りの検査は、出た誤りが「期待した規則の番号を含む」ことと、台帳に何も書かれていないことを確かめる。
落ちたことだけを見ると、別の理由で落ちたものを見逃すためである。

#727: 作業層の台帳に書く add と collect が、判断ボードの書き込みのロックを待ち、その台帳の置き場を持つ統括の名前の
付け替えが途中で止まっているときと、置き場が付け替えで閉じているときに、台帳を作らず書かずに止まることを GuardTest で見る。
"""

import contextlib
import importlib.util
import io
import json
import os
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
        rid = self.answered()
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
        rid = self.answered()
        before = self.lines()
        code, out, err = self.collect("--key", "i900_zzz", "--choice", "a", "--via", "page", "--round", rid)
        self.assertEqual(code, 1)
        self.assert_rejected(err, "E-B1", before)
        code, out, err = self.collect("--key", "i900_lib", "--choice", "c", "--via", "page", "--round", rid)
        self.assertEqual(code, 1)
        self.assert_rejected(err, "E-B1", before)

    def test_select_card_needs_rows(self):
        rid = self.answered()
        before = self.lines()
        code, out, err = self.collect("--key", "i900_pick", "--choice", "chosen", "--via", "page", "--round", rid)
        self.assertEqual(code, 1)
        self.assert_rejected(err, "E-B2", before)

    def test_select_rows_content(self):
        rid = self.answered()
        code, out, err = self.collect("--key", "i900_pick", "--choice", "chosen", "--via", "page", "--round", rid,
                                      "--rows", "候補1,候補2")
        self.assertEqual(code, 0, err)
        rows = json.loads(out)["rows"]
        self.assertEqual(rows, [{"no": "候補1", "content": {"店": "駅前店", "issue": "#900"}},
                                {"no": "候補2", "content": {"店": "アウトレット", "issue": ""}}])

    def test_select_card_with_no_rows(self):
        rid = self.answered("Q43 はどれも試さない")
        code, out, err = self.collect("--key", "i900_pick", "--choice", "none", "--via", "conversation", "--round", rid,
                                      "--rows", "")
        self.assertEqual(code, 0, err)
        self.assertEqual(json.loads(out)["rows"], [])

    def test_rows_errors(self):
        rid = self.answered()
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
        rid = self.answered("全部推奨")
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
        rid = self.answered("全部推奨")
        self.announce([])
        self.announce(["i900_add"])  # 回収のあとの案内で「追加」の印が外れた
        code, out, err = self.collect("--key", "i900_add", "--choice", "short", "--via", "bulk", "--round", rid)
        self.assertEqual(code, 0, err)

    def test_card_without_tag(self):
        data = board()
        del data["sections"][0]["cards"][0]["tag"]
        with open(self.board_path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        rid = self.answered()
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid)
        self.assertEqual(code, 1)
        self.assertIn("E-B1", err)
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid, "--no", "Q41")
        self.assertEqual(code, 0, err)

    def test_no_must_match_tag(self):
        rid = self.answered()
        code, out, err = self.collect("--key", "i900_lib", "--choice", "a", "--via", "page", "--round", rid, "--no", "Q99")
        self.assertEqual(code, 1)
        self.assertIn("E-B1", err)

    def test_recommend_content_only_from_its_block(self):
        data = board()
        blocks = data["sections"][0]["cards"][0]["blocks"]
        blocks[1]["title"] = "前提"  # 「推奨の中身」の塊が無いカード
        with open(self.board_path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        rid = self.answered()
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
        rid = self.answered()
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
        rid = self.answered()
        code, out, err = self.run_main("collect", self.path, "--board", p, "--key", "pick_tools", "--choice", "chosen",
                                       "--via", "page", "--round", rid, "--no", "Q47", "--rows", "候補2,候補3")
        self.assertEqual(code, 0, err)
        self.assertEqual(json.loads(out)["rows"], [{"no": "候補2", "content": {"名前": "B"}}, {"no": "候補3", "content": {"名前": "C"}}])

    def test_corrected_may_carry_rows(self):
        rid = self.answered("Q43 は候補3 にして")
        self.add("corrected", {"round": rid, "key": "i900_pick", "choice": {"key": "chosen", "label": "選んだ店で試す"},
                               "words": "Q43 は候補3 にして", "rows": [{"no": "候補3", "content": {"店": "本店"}}]})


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
                self.assertIn("もう一度打つ", err)
                # まだ無い統括のフォルダの台帳も、在る祖先から置き場を決めて同じロックを待つ
                code, _, err = self.add_to(os.path.join(self.oe, "supervisors", "gamma", "board-ledger.jsonl"))
                self.assertEqual(code, 2, err)
                self.assertIn("もう一度打つ", err)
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
