#!/usr/bin/env python3
"""diagram.py の検査。標準の unittest だけを使い、mermaid-cli は呼ばない。

走らせ方: python3 tests/test_diagram.py （どの作業ディレクトリからでもよい）

tests/fixtures/small.svg は、tests/fixtures/small.mmd を mermaid-cli で描いたものである（--svgId fixture-svg・
diagram.py の MERMAID_CONFIG）。Mermaid の版を上げたら、描き直して、この検査（とくに test_mermaid_classes）を走らせる。
"""

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import re
import shutil
import tempfile
import time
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
# headless の Chrome を探す・動かす道具は test_build.py のものを使う（HP_CHROME・HP_REQUIRE_BROWSER の扱いも同じ）
test_build = load("html_one_pager_test_build_for_diagram", os.path.join("tests", "test_build.py"))
NOW = "2026-12-18T03:00:00+09:00"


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

    def test_zoom_parts_only_with_diagram(self):
        """図を広げる JS（diagram.js）と型（#hp-diagram-tpl）は、図のあるページにだけ入る。型の文は用語集の diagram.* の語で、
        ページの JS に渡すデータ（labels）には入れない。ボタンは型の中にだけあり、JS が動かない表示には出ない。"""
        data = build.load_data(os.path.join(SKILL, "examples", "approve.json"))
        labels = build.load_glossary(build.DEFAULT_GLOSSARY)
        now = build.parse_now(NOW)
        page = build.render(data, labels, now, None, "<section><h2>つながり</h2>%s</section>" % self.fragment())
        plain = build.render(data, labels, now, None, "<p>図なし</p>")
        tpl = re.search(r'<template id="hp-diagram-tpl">(.*?)</template>', page, re.S)
        self.assertIsNotNone(tpl)
        for key in ("diagram.open", "diagram.close", "diagram.fit", "diagram.hint"):
            self.assertIn(">%s<" % build.esc(labels[key]), tpl.group(1))
        self.assertIn('<dialog class="hp-diagram-zoom"', tpl.group(1))
        self.assertNotIn("<svg", tpl.group(1))  # SVG は型に入れない（開くときに図から移す）
        with open(build.DIAGRAM_JS, encoding="utf-8") as f:
            js = f.read().rstrip("\n")
        self.assertIn(js, page)
        main = page[page.index('<main class="hp-main">'):page.index("</main>")]
        self.assertNotIn("hp-diagram-open", main)
        page_data = json.loads(re.search(r'<script type="application/json" id="hp-data">(.*?)</script>', page, re.S).group(1))
        self.assertEqual([k for k in page_data["labels"] if k.startswith("diagram.")], [])
        self.assertNotIn("hp-diagram-tpl", plain)
        self.assertNotIn(js, plain)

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


# 見本のページを headless の Chrome で開き、図を広げる操作を CDP の入力（ホイール・マウス・指・キー）で行って測る。
# 測る図は見本の2つ目（コンテナの図・縦に長い）。SVG の要素を window に持っておき、移したあとも同じ要素かを見る
ZOOM_STATE_JS = """(() => {
  const d = document.querySelector("dialog.hp-diagram-zoom"), svg = document.getElementById("fig-l2-svg");
  const stage = d && d.querySelector(".hp-diagram-stage"), close = d && d.querySelector(".hp-diagram-close");
  const r = svg.getBoundingClientRect(), cr = close ? close.getBoundingClientRect() : null;
  return {open: !!d && d.open, same: svg === window.__svg, in_stage: !!stage && svg.parentNode === stage,
          home: svg.parentNode === window.__home, next: svg.nextSibling === window.__next,
          style: svg.getAttribute("style"), ids: document.querySelectorAll("[id='fig-l2-svg']").length,
          svgs: document.querySelectorAll("svg").length, w: r.width, h: r.height, transform: svg.style.transform,
          stage: stage ? {x: stage.getBoundingClientRect().left, y: stage.getBoundingClientRect().top,
                          w: stage.clientWidth, h: stage.clientHeight} : null,
          dialog_w: d ? d.getBoundingClientRect().width : 0, scroll_left: d ? d.scrollLeft : 0,
          close_right: cr ? cr.right : 0, vw: document.documentElement.clientWidth,
          focus: document.activeElement ? document.activeElement.className : "",
          bg: d ? getComputedStyle(d).backgroundColor : "", buttons: document.querySelectorAll(".hp-diagram-open").length};
})()"""
ZOOM_OPEN_JS = """(() => {
  const svg = document.getElementById("fig-l2-svg");
  window.__svg = svg; window.__home = svg.parentNode; window.__next = svg.nextSibling; window.__style = svg.getAttribute("style");
  document.querySelector("#fig-l2 .hp-diagram-open").click();
  return window.__style;
})()"""
DARK_BG = "rgb(21, 26, 24)"  # page.css の暗い表示の --bg（#151a18）
LIGHT_BG = "rgb(245, 246, 244)"  # 明るい表示の --bg（#f5f6f4）


class ZoomInBrowser(unittest.TestCase):
    """図を画面いっぱいに広げる操作（diagram.js）を、明るい表示・暗い表示（1280x800）と幅の狭い画面（390x844・指）で確かめる。
    通信は使わない（Google Fonts は読めないが、操作と配置は変わらない）。"""

    VIEWS = {"light": (1280, 800, "light", False), "dark": (1280, 800, "dark", False), "narrow": (390, 844, "light", True)}

    @classmethod
    def setUpClass(cls):
        chrome = test_build.find_chrome()
        if not chrome:
            if os.environ.get("HP_REQUIRE_BROWSER"):
                raise AssertionError("HP_REQUIRE_BROWSER が立っているのに、headless の Chrome が見つからない（HP_CHROME で場所を渡せる）")
            raise unittest.SkipTest("headless の Chrome が見つからない（HP_CHROME で場所を渡せる）")
        data = build.load_data(os.path.join(SKILL, "examples", "map-c4.json"))
        with open(os.path.join(SKILL, "examples", "map-c4-body.html"), encoding="utf-8") as f:
            body = f.read()
        page = build.standalone(build.render(data, build.load_glossary(build.DEFAULT_GLOSSARY), build.parse_now(NOW), None, body))
        cls.tmp = tempfile.mkdtemp()
        path = os.path.join(cls.tmp, "page.html")
        with open(path, "w", encoding="utf-8") as f:
            f.write(page)
        cls.url = pathlib.Path(path).as_uri()
        cls.seen = {}
        pipe = test_build.ChromePipe(chrome, cls.tmp, offline=True)
        try:
            for name in cls.VIEWS:
                cls.seen[name] = cls.run_view(pipe, name)
        finally:
            pipe.close()

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    @staticmethod
    def wait(pipe, session, js, limit=10):
        deadline = time.monotonic() + limit
        while True:
            got = pipe.evaluate(js, session)["value"]
            if got or time.monotonic() > deadline:
                return got
            time.sleep(0.05)

    @classmethod
    def run_view(cls, pipe, name):
        width, height, scheme, touch = cls.VIEWS[name]
        tab = pipe.call("Target.createTarget", {"url": "about:blank"})["targetId"]
        session = pipe.call("Target.attachToTarget", {"targetId": tab, "flatten": True})["sessionId"]
        pipe.call("Page.enable", session=session)
        pipe.call("Emulation.setDeviceMetricsOverride", {"width": width, "height": height, "deviceScaleFactor": 1, "mobile": touch}, session)
        pipe.call("Emulation.setEmulatedMedia", {"features": [{"name": "prefers-color-scheme", "value": scheme}]}, session)
        if touch:
            pipe.call("Emulation.setTouchEmulationEnabled", {"enabled": True, "maxTouchPoints": 5}, session)
        pipe.call("Page.navigate", {"url": cls.url}, session)
        cls.wait(pipe, session, 'document.readyState === "complete" && !!document.querySelector(".hp-diagram-open")')
        out = {"before": pipe.evaluate(ZOOM_STATE_JS, session)["value"]}
        out["style_before"] = pipe.evaluate(ZOOM_OPEN_JS, session)["value"]
        cls.wait(pipe, session, 'document.querySelector("dialog.hp-diagram-zoom").open')
        out["open"] = st = pipe.evaluate(ZOOM_STATE_JS, session)["value"]
        cx, cy = st["stage"]["x"] + st["stage"]["w"] / 2, st["stage"]["y"] + st["stage"]["h"] / 2
        if touch:
            # 2本の指を左右に開く（ピンチ）。そのあと1本の指で動かす
            def touches(kind, pts):
                pipe.call("Input.dispatchTouchEvent", {"type": kind, "touchPoints": [{"x": px, "y": py, "id": i} for i, (px, py) in enumerate(pts)]}, session)
            touches("touchStart", [(cx - 40, cy), (cx + 40, cy)])
            for k in range(1, 11):
                touches("touchMove", [(cx - 40 - 10 * k, cy), (cx + 40 + 10 * k, cy)])
            touches("touchEnd", [])
            out["zoomed"] = pipe.evaluate(ZOOM_STATE_JS, session)["value"]
            touches("touchStart", [(cx, cy)])
            for k in range(1, 6):
                touches("touchMove", [(cx - 20 * k, cy - 10 * k)])
            touches("touchEnd", [])
        else:
            for _ in range(3):
                pipe.call("Input.dispatchMouseEvent", {"type": "mouseWheel", "x": cx, "y": cy, "deltaX": 0, "deltaY": -300}, session)
            out["zoomed"] = pipe.evaluate(ZOOM_STATE_JS, session)["value"]
            mouse = {"button": "left", "clickCount": 1}
            pipe.call("Input.dispatchMouseEvent", dict(mouse, type="mousePressed", x=cx, y=cy, buttons=1), session)
            for k in range(1, 6):
                pipe.call("Input.dispatchMouseEvent", dict(mouse, type="mouseMoved", x=cx - 30 * k, y=cy - 15 * k, buttons=1), session)
            pipe.call("Input.dispatchMouseEvent", dict(mouse, type="mouseReleased", x=cx - 150, y=cy - 75, buttons=0), session)
        out["moved"] = pipe.evaluate(ZOOM_STATE_JS, session)["value"]
        for kind in ("keyDown", "keyUp"):
            pipe.call("Input.dispatchKeyEvent", {"type": kind, "key": "Escape", "code": "Escape", "windowsVirtualKeyCode": 27}, session)
        # 閉じて、SVG が元の場所に戻り、フォーカスがボタンに戻るまで待つ（close の事象は閉じたあとに遅れて届く）。
        # そうならなければ上限の秒数のあとに測り、検査が落ちる
        cls.wait(pipe, session, '!document.querySelector("dialog.hp-diagram-zoom").open'
                                ' && document.getElementById("fig-l2-svg").parentNode === window.__home'
                                ' && document.activeElement && document.activeElement.classList.contains("hp-diagram-open")')
        out["closed"] = pipe.evaluate(ZOOM_STATE_JS, session)["value"]
        pipe.call("Target.closeTarget", {"targetId": tab})
        return out

    def test_buttons_are_added(self):
        for name, seen in self.seen.items():
            with self.subTest(name):
                self.assertEqual(seen["before"]["buttons"], 2)  # 見本の図は2つ
                self.assertFalse(seen["before"]["open"])

    def test_open_moves_the_svg_itself(self):
        for name, seen in self.seen.items():
            with self.subTest(name):
                st = seen["open"]
                self.assertTrue(st["open"])
                self.assertTrue(st["same"] and st["in_stage"], "SVG の要素そのものが広げた画面に移っていない")
                self.assertEqual(st["ids"], 1)  # 複製しないので id は重ならない
                self.assertEqual(st["svgs"], seen["before"]["svgs"])
                # 開いた直後は画面に収まる
                self.assertLessEqual(st["w"], st["stage"]["w"])
                self.assertLessEqual(st["h"], st["stage"]["h"])
                self.assertEqual(st["focus"], "hp-diagram-close")

    def test_zoom_and_move(self):
        for name, seen in self.seen.items():
            with self.subTest(name):
                self.assertGreater(seen["zoomed"]["w"], seen["open"]["w"] * 1.5, "ホイールかピンチで大きくならない")
                self.assertAlmostEqual(seen["zoomed"]["w"] / seen["open"]["w"], seen["zoomed"]["h"] / seen["open"]["h"], places=2)
                self.assertNotEqual(seen["moved"]["transform"], seen["zoomed"]["transform"], "ドラッグで動かない")

    def test_escape_puts_it_back(self):
        for name, seen in self.seen.items():
            with self.subTest(name):
                st = seen["closed"]
                self.assertFalse(st["open"])
                self.assertTrue(st["same"] and st["home"] and st["next"], "閉じたあと、SVG が元の場所に戻っていない")
                self.assertEqual(st["style"], seen["style_before"])
                self.assertEqual(st["ids"], 1)
                self.assertEqual(st["focus"], "hp-diagram-open")

    def test_colors_follow_the_theme(self):
        self.assertEqual(self.seen["light"]["open"]["bg"], LIGHT_BG)
        self.assertEqual(self.seen["dark"]["open"]["bg"], DARK_BG)

    def test_narrow_screen_fits(self):
        # 長い題でも広げた画面は画面の幅に収まり、閉じるボタンが画面の中にある（題は「…」で切る）
        st = self.seen["narrow"]["open"]
        self.assertEqual((st["vw"], st["dialog_w"], st["stage"]["w"]), (390, 390, 390))
        self.assertEqual(st["scroll_left"], 0)
        self.assertLessEqual(st["close_right"], 390)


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
