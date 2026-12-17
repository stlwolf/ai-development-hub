#!/usr/bin/env python3
"""diagram.py の検査。標準の unittest だけを使い、mermaid-cli は呼ばない。

走らせ方: python3 tests/test_diagram.py （どの作業ディレクトリからでもよい）

tests/fixtures/small.svg は、tests/fixtures/small.mmd を mermaid-cli で描いたものである（--svgId fixture-svg・
diagram.py の MERMAID_CONFIG）。Mermaid の版を上げたら、描き直して、この検査（とくに test_mermaid_classes）を走らせる。
"""

import contextlib
import importlib.util
import io
import os
import re
import tempfile
import unittest

TESTS = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(TESTS)
FIXTURES = os.path.join(TESTS, "fixtures")


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, os.path.join(SKILL, file))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


diagram = load("html_one_pager_diagram", "diagram.py")
build = load("html_one_pager_build_for_diagram", "build.py")


def fixture(name):
    with open(os.path.join(FIXTURES, name), encoding="utf-8") as f:
        return f.read()


class CleanSvg(unittest.TestCase):
    def setUp(self):
        self.svg, self.unknown = diagram.clean_svg(fixture("small.svg"), "fig-a-svg", "API が DB と話す")

    def test_no_style_or_foreign_object(self):
        for bad in ("<style", "<foreignObject", "<script", 'style=""', "<?xml"):
            self.assertNotIn(bad, self.svg)

    def test_root_tag(self):
        m = re.match(r"<svg ([^>]*)>", self.svg)
        self.assertIsNotNone(m)
        self.assertIn('id="fig-a-svg"', m.group(1))
        self.assertIn('role="img"', m.group(1))
        self.assertIn('aria-label="API が DB と話す"', m.group(1))
        self.assertRegex(m.group(1), r'viewBox="[^"]+"')
        self.assertRegex(m.group(1), r'style="--w:[\d.]+px"')
        self.assertNotIn("width=", m.group(1).replace("--w", ""))

    def test_colors_become_tokens(self):
        for token in ("var(--c-fix-bg)", "var(--c-fix)", "var(--c-go-bg)", "var(--c-no-bg)", "var(--ink)"):
            self.assertIn(token, self.svg)
        for raw in ("#FFE4B5", "#ffe4b5", "#2E7D32", "#ECEFF1", "color:#000 "):
            self.assertNotIn(raw, self.svg)
        self.assertEqual(self.unknown, [])

    def test_numbers_are_rounded(self):
        self.assertIsNone(re.search(r'\sd="[^"]*\d\.\d{2,}', self.svg))
        self.assertLess(len(self.svg), len(fixture("small.svg")) * 0.6)

    def test_mermaid_classes(self):
        # diagram.css が頼る class。Mermaid の版で名前が変わると、線や字が型の色にならない
        for cls in ("node", "cluster", "flowchart-link", "edgeLabel", "edge-pattern-dotted", "marker"):
            self.assertRegex(self.svg, r'class="[^"]*\b%s\b' % re.escape(cls), cls)

    def test_unknown_color_is_reported(self):
        svg, unknown = diagram.clean_svg(fixture("small.svg").replace("#FFE4B5", "#123456"), "x-svg", "x")
        self.assertEqual(unknown, ["#123456"])
        self.assertIn("#123456", svg)

    def test_forbidden_content(self):
        base = fixture("small.svg")
        for bad in ('<script>alert(1)</script>', '<image href="https://evil.example/a.png"/>',
                    '<rect onclick="x()"/>', '<rect fill="url(https://evil.example/a)"/>',
                    '<foreignObject><div>x</div></foreignObject>'):
            with self.subTest(bad=bad), self.assertRaises(diagram.DiagramError):
                diagram.clean_svg(base.replace("</svg>", bad + "</svg>"), "x-svg", "x")

    def test_fragment_refs_are_allowed(self):
        self.assertIn('marker-end="url(#', self.svg)


class Legend(unittest.TestCase):
    def test_lines_and_swatches(self):
        h = diagram.legend_html("%% 凡例: 実線=同期 / 破線(-.->)=非同期 / オレンジ=本システム / 灰=外部 / 太線=重い")
        self.assertEqual(h.count('class="hp-diagram-ln"'), 1)
        self.assertEqual(h.count("hp-diagram-dash"), 1)
        self.assertIn("var(--c-fix-bg)", h)
        self.assertIn("var(--c-no)", h)
        self.assertIn("<span>太線=重い</span>", h)

    def test_no_legend(self):
        self.assertEqual(diagram.legend_html("graph TD\n a --> b"), "")

    def test_escaped(self):
        self.assertNotIn("<b>", diagram.legend_html("%% 凡例: 緑=<b>データ</b>"))


class Figure(unittest.TestCase):
    def fragment(self, **kw):
        svg, _ = diagram.clean_svg(fixture("small.svg"), "fig-a-svg", "題")
        return diagram.figure(svg, "fig-a", "題 <と> 記号", fixture("small.mmd"), **kw)

    def test_parts(self):
        f = self.fragment()
        self.assertTrue(f.startswith('<figure class="hp-diagram" id="fig-a">'))
        self.assertIn("<figcaption>題 &lt;と&gt; 記号</figcaption>", f)
        self.assertIn('class="hp-diagram-legend"', f)
        self.assertIn('class="hp-diagram-src"', f)
        self.assertIn("classDef focus", f)

    def test_without_source(self):
        self.assertNotIn("hp-diagram-src", self.fragment(with_source=False))

    def test_page_with_diagram(self):
        """本文に図のあるページは build を通り（E-B1 も見る）、diagram.css が入る。図の無いページには入らない。"""
        data = build.load_data(os.path.join(SKILL, "examples", "grasp.json"))
        labels = build.load_glossary(build.DEFAULT_GLOSSARY)
        body = "<section><h2>つながり</h2>%s</section>" % self.fragment()
        self.assertEqual(build.validate(data, has_body=True, body=body), [])
        now = build.parse_now("2026-12-18T03:00:00+09:00")
        page = build.render(data, labels, now, None, body)
        self.assertEqual(build.external_loads(page), [])
        self.assertIn(".hp-diagram-canvas svg", page)
        plain = build.render(data, labels, now, None, "<p>図なし</p>")
        self.assertNotIn(".hp-diagram-canvas svg", plain)

    def test_example_body_builds(self):
        """見本（examples/map-c4.json と map-c4-body.html）が check と build を通る。"""
        data = build.load_data(os.path.join(SKILL, "examples", "map-c4.json"))
        with open(os.path.join(SKILL, "examples", "map-c4-body.html"), encoding="utf-8") as f:
            body = f.read()
        self.assertEqual(build.validate(data, has_body=True, body=body), [])
        page = build.render(data, build.load_glossary(build.DEFAULT_GLOSSARY), build.parse_now("2026-12-18T03:00:00+09:00"),
                            None, body)
        self.assertEqual(build.external_loads(page), [])
        self.assertEqual(page.count('class="hp-diagram"'), 2)


class Cli(unittest.TestCase):
    def run_main(self, *argv):
        err = io.StringIO()
        with contextlib.redirect_stderr(err), contextlib.redirect_stdout(io.StringIO()):
            code = diagram.main(list(argv))
        return code, err.getvalue()

    def test_clean_writes_fragment(self):
        out = os.path.join(tempfile.mkdtemp(), "f.html")
        code, err = self.run_main("clean", os.path.join(FIXTURES, "small.svg"), "--id", "fig-a", "--caption", "題",
                                  "--source", os.path.join(FIXTURES, "small.mmd"), "-o", out)
        self.assertEqual((code, err), (0, ""))
        with open(out, encoding="utf-8") as f:
            self.assertIn('id="fig-a-svg"', f.read())

    def test_bad_id(self):
        for bad in ("Fig", "hp-fig", "1fig", "fig_a"):
            with self.subTest(bad=bad):
                code, err = self.run_main("clean", os.path.join(FIXTURES, "small.svg"), "--id", bad, "--caption", "題",
                                          "--source", os.path.join(FIXTURES, "small.mmd"))
                self.assertEqual(code, 1)
                self.assertIn("--id", err)

    def test_empty_caption(self):
        code, err = self.run_main("clean", os.path.join(FIXTURES, "small.svg"), "--id", "fig", "--caption", " ",
                                  "--source", os.path.join(FIXTURES, "small.mmd"))
        self.assertEqual(code, 1)
        self.assertIn("--caption", err)

    def test_missing_mmdc(self):
        os.environ["MMDC"] = "/nonexistent/mmdc"
        try:
            code, err = self.run_main("render", os.path.join(FIXTURES, "small.mmd"), "--id", "fig", "--caption", "題")
        finally:
            del os.environ["MMDC"]
        self.assertEqual(code, 1)
        self.assertIn("mermaid-cli", err)


if __name__ == "__main__":
    unittest.main()
