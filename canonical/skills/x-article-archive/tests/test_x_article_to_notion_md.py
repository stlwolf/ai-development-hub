#!/usr/bin/env python3
"""x_article_to_notion_md.py の検査。

どの作業ディレクトリからでも `python3 tests/test_x_article_to_notion_md.py` で回せる。
Python 3.9 以上の標準ライブラリだけを使う。見本のデータは自作で、実在の記事の本文は使わない。
"""

import copy
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(HERE)
SCRIPT = os.path.join(SKILL, "x_article_to_notion_md.py")

# スキルのフォルダに __pycache__ を残さない
sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location("x_article_to_notion_md", SCRIPT)
conv = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(conv)


def block(key, text, typ="unstyled", styles=(), entities=()):
    return {
        "key": key,
        "type": typ,
        "text": text,
        "data": {},
        "inlineStyleRanges": [{"offset": o, "length": n, "style": s} for o, n, s in styles],
        "entityRanges": [{"key": k, "offset": o, "length": n} for k, o, n in entities],
    }


def image(media_id, url):
    return {"media_id": media_id, "media_info": {"__typename": "ApiImage", "original_img_url": url}}


SAMPLE = {
    "code": 200,
    "tweet": {
        "url": "https://x.com/example/status/100",
        "id": "100",
        "author": {"name": "Example Author", "screen_name": "example"},
        "article": {
            "id": "200",
            "title": "Sample Title",
            "created_at": "2026-01-02T03:04:05.000Z",
            "cover_media": {"media_info": {"original_img_url": "https://pbs.twimg.com/media/COVER.jpg"}},
            "media_entities": [
                image("m1", "https://pbs.twimg.com/media/ONE.png"),
                image("m2", "https://pbs.twimg.com/media/TWO.jpg"),
            ],
            "content": {
                "entityMap": [
                    {"key": "1", "value": {"type": "MEDIA", "data": {"mediaItems": [{"mediaId": "m2"}]}}},
                    {"key": "0", "value": {"type": "MEDIA", "data": {"mediaItems": [{"mediaId": "m1"}]}}},
                    {"key": "2", "value": {"type": "LINK", "data": {"url": "https://example.com/post"}}},
                ],
                "blocks": [
                    block("a", "Bold lead. Plain rest.", styles=[(0, 10, "Bold")]),
                    block("b", "Heading", "header-two", styles=[(0, 7, "Bold")]),
                    block("c", " ", "atomic", entities=[(0, 0, 1)]),
                    block("d", "first item", "unordered-list-item"),
                    block("e", "second item", "unordered-list-item"),
                    block("f", ""),
                    block("g", "Read the essay here.", entities=[(2, 5, 9)]),
                    block("h", " ", "atomic", entities=[(1, 0, 1)]),
                    block("i", "tail", styles=[(0, 4, "Italic")]),
                ],
            },
        },
    },
}


class ConvertTest(unittest.TestCase):
    def convert(self, data=None):
        md, summary, warnings = conv.convert(copy.deepcopy(data or SAMPLE))
        return md, summary, warnings

    def test_source_line_and_cover_come_first(self):
        md, _, _ = self.convert()
        parts = md.split("\n\n")
        self.assertIn("出典: [X の記事](https://x.com/i/article/200)", parts[0])
        self.assertIn("[元のポスト](https://x.com/example/status/100)", parts[0])
        self.assertIn("Example Author / 2026-01-02 公開", parts[0])
        self.assertEqual(parts[1], "![](https://pbs.twimg.com/media/COVER.jpg?name=orig)")

    def test_images_follow_atomic_block_order_not_entity_map_order(self):
        md, summary, _ = self.convert()
        one = md.index("ONE.png")
        two = md.index("TWO.jpg")
        self.assertLess(one, two)
        self.assertLess(md.index("first item"), md.index("TWO.jpg"))
        self.assertGreater(md.index("TWO.jpg"), md.index("essay"))
        self.assertEqual(summary["image_count"], 3)
        self.assertTrue(all(u.endswith("?name=orig") for u in summary["image_urls"]))

    def test_inline_styles_and_plain_headings(self):
        md, _, _ = self.convert()
        self.assertIn("<b>Bold lead.</b> Plain rest.", md)
        self.assertIn("\n## Heading\n", md)
        self.assertNotIn("## <b>", md)
        self.assertIn("<i>tail</i>", md)

    def test_list_items_are_grouped(self):
        md, _, _ = self.convert()
        self.assertIn("- first item\n- second item", md)

    def test_link_and_empty_paragraph(self):
        md, _, _ = self.convert()
        self.assertIn("Read [the essay](https://example.com/post) here.", md)
        self.assertNotIn("\n\n\n", md)

    def test_summary_page_title(self):
        _, summary, _ = self.convert()
        self.assertEqual(summary["page_title"], "Sample Title（Example Author）")

    def test_markdown_symbols_are_escaped(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["content"]["blocks"] = [
            block("x", "costs $5 and $6, a < b, [date], *star* _under_"),
            block("y", "# not a heading"),
            block("z", "1. not a list"),
        ]
        md, _, _ = self.convert(data)
        self.assertIn(r"costs \$5 and \$6, a \< b, \[date\], \*star\* \_under\_", md)
        self.assertIn("\\# not a heading", md)
        # 数字はバックスラッシュで打ち消せない（そのまま表示に残る）ので、区切り記号の側を打ち消す
        self.assertIn("\n1\\. not a list\n", md)
        self.assertNotIn("\\1", md)

    def test_numbered_paragraph_with_parenthesis(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["content"]["blocks"] = [block("x", "12) twelve")]
        md, _, _ = self.convert(data)
        self.assertIn("\n12\\) twelve\n", md)

    def test_link_url_with_parentheses_stays_intact(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["content"]["entityMap"].append(
            {"key": "3", "value": {"type": "LINK", "data": {"url": "https://example.com/wiki/A_(b)?q=a)b c"}}}
        )
        data["tweet"]["article"]["content"]["blocks"] = [block("x", "see this", entities=[(3, 4, 4)])]
        md, _, _ = self.convert(data)
        self.assertIn("see [this](https://example.com/wiki/A_%28b%29?q=a%29b%20c)", md)

    def test_image_url_with_parentheses_stays_intact(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["media_entities"][0]["media_info"]["original_img_url"] = "https://pbs.twimg.com/media/A(1).png"
        md, summary, _ = self.convert(data)
        self.assertIn("![](https://pbs.twimg.com/media/A%281%29.png?name=orig)", md)
        self.assertIn("https://pbs.twimg.com/media/A%281%29.png?name=orig", summary["image_urls"])

    def test_file_names_that_look_like_domains_become_code(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["content"]["blocks"] = [
            block("x", "Keep an IMPOSSIBLE.md and run build.sh, but Node.js stays."),
        ]
        md, _, _ = self.convert(data)
        self.assertIn("Keep an `IMPOSSIBLE.md` and run `build.sh`, but Node.js stays.", md)

    def test_file_name_inside_link_text_is_left_alone(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["content"]["blocks"] = [
            block("x", "see notes.md", entities=[(2, 4, 8)]),
        ]
        md, _, _ = self.convert(data)
        self.assertIn("see [notes.md](https://example.com/post)", md)

    def test_offsets_are_utf16_units(self):
        # 😀 は UTF-16 で2単位。後ろの太字の位置がずれないこと
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["content"]["blocks"] = [
            block("x", "😀 hi bold", styles=[(6, 4, "Bold")]),
        ]
        md, _, _ = self.convert(data)
        self.assertIn("😀 hi <b>bold</b>", md)

    def test_unknown_inline_style_warns(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["content"]["blocks"] = [
            block("x", "odd", styles=[(0, 3, "Sparkle")]),
        ]
        md, _, warnings = self.convert(data)
        self.assertIn("\n\nodd\n", md)
        self.assertEqual(len(warnings), 1)

    def test_other_block_types(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["content"]["blocks"] = [
            block("p", "one", "ordered-list-item"),
            block("q", "two", "ordered-list-item"),
            block("r", "quoted", "blockquote"),
            block("s", "x = `a`", "code-block"),
        ]
        md, _, _ = self.convert(data)
        self.assertIn("1. one\n1. two", md)
        self.assertIn("<quote>\nquoted\n</quote>", md)
        self.assertIn("```plain text\nx = `a`\n```", md)

    def test_not_an_article(self):
        data = copy.deepcopy(SAMPLE)
        del data["tweet"]["article"]
        with self.assertRaises(conv.ConvertError):
            conv.convert(data)

    def test_unknown_block_type(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["content"]["blocks"] = [block("x", "?", "mystery")]
        with self.assertRaises(conv.ConvertError):
            conv.convert(data)

    def test_unknown_block_type_with_empty_text_is_not_dropped(self):
        data = copy.deepcopy(SAMPLE)
        b = block("x", "", "mystery")
        b["data"] = {"payload": "something"}
        data["tweet"]["article"]["content"]["blocks"] = [b]
        with self.assertRaises(conv.ConvertError):
            conv.convert(data)

    def test_nested_list_item_stops_instead_of_flattening(self):
        data = copy.deepcopy(SAMPLE)
        child = block("y", "child", "unordered-list-item")
        child["depth"] = 1
        data["tweet"]["article"]["content"]["blocks"] = [block("x", "parent", "unordered-list-item"), child]
        with self.assertRaises(conv.ConvertError):
            conv.convert(data)

    def test_depth_zero_is_accepted(self):
        data = copy.deepcopy(SAMPLE)
        item = block("x", "flat", "unordered-list-item")
        item["depth"] = 0
        data["tweet"]["article"]["content"]["blocks"] = [item]
        md, _, _ = self.convert(data)
        self.assertIn("- flat", md)

    def test_non_image_media(self):
        data = copy.deepcopy(SAMPLE)
        data["tweet"]["article"]["media_entities"][0]["media_info"] = {"__typename": "ApiVideo"}
        with self.assertRaises(conv.ConvertError):
            conv.convert(data)


class CliTest(unittest.TestCase):
    def run_cli(self, *args):
        return subprocess.run(
            [sys.executable, "-I", SCRIPT, *args],
            capture_output=True,
            text=True,
        )

    def test_out_writes_markdown_and_prints_summary(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "fx.json")
            out = os.path.join(d, "article.md")
            with open(src, "w", encoding="utf-8") as f:
                json.dump(SAMPLE, f)
            r = self.run_cli(src, "--out", out)
            self.assertEqual(r.returncode, 0, r.stderr)
            summary = json.loads(r.stdout)
            self.assertEqual(summary["image_count"], 3)
            with open(out, encoding="utf-8") as f:
                self.assertIn("## Heading", f.read())

    def test_exit_1_when_not_an_article(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "fx.json")
            data = copy.deepcopy(SAMPLE)
            del data["tweet"]["article"]
            with open(src, "w", encoding="utf-8") as f:
                json.dump(data, f)
            r = self.run_cli(src)
            self.assertEqual(r.returncode, 1)
            self.assertIn("X の記事（Articles）ではない", r.stderr)

    def test_exit_2_when_input_is_unreadable(self):
        with tempfile.TemporaryDirectory() as d:
            bad = os.path.join(d, "bad.json")
            with open(bad, "w", encoding="utf-8") as f:
                f.write("not json")
            self.assertEqual(self.run_cli(bad).returncode, 2)
            self.assertEqual(self.run_cli(os.path.join(d, "missing.json")).returncode, 2)
        self.assertEqual(self.run_cli().returncode, 2)


if __name__ == "__main__":
    unittest.main()
