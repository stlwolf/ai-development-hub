#!/usr/bin/env python3
"""Mermaid の図（c4-architecture の graph TD と classDef）を、本文（--body）に置ける図の断片にする（#813）。

ページは Mermaid を読み込まない（artifact のサーバは Mermaid を描かず、build.py は外部の読み込みを E-B1 で止める）。
そこで、作る時点で mermaid-cli（mmdc）で SVG にし、次の3つを済ませた断片を書き出す。

  1. SVG の中の <style> と空の style を外し、classDef の色をページの色のトークン（--c-*）に置き換える。
     線・字・枠の色は diagram.css が型の色にそろえる（明るい表示と暗い表示の両方で読める）。
  2. script・foreignObject・イベントの属性・図の外を指す href と url() が残っていないかを確かめる。
  3. <figure class="hp-diagram"> に包み、題（図が言う1つのこと）・凡例（`%% 凡例:` の行から）・
     Mermaid の元（Notion・GitHub に貼る用。畳んで出す）を添える。

このスクリプトは標準ライブラリだけで動く。SVG にするところだけ、Node と Chromium の上の mermaid-cli を呼ぶ。
  MMDC   mermaid-cli を呼ぶコマンド（既定: npx -y @mermaid-js/mermaid-cli@12）
  CHROME Chrome か Chromium の実行ファイル（任意。mermaid-cli が自分の Chrome を見つけられないときに書く。--no-sandbox で起こす）

使い方:
  python3 diagram.py render <Mermaid のファイル> --id <figure の id> --caption <図が言う1つのこと> [-o <書き出す HTML>]
  python3 diagram.py clean <mermaid-cli が出した SVG> --id <figure の id> --caption <…> --source <Mermaid のファイル>
    （SVG を別に作ったとき。render と同じ断片を書き出す）
"""
import argparse
import html
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

# c4-architecture の推奨の色 → ページの色のトークン。意味で対応させる:
# 主題・移行対象=fix（黄土）/ データ=go（緑）/ 外部・共有・対象外=no（灰）/ IaC 管理済み・今ある部品=plain（青）。
# 字の黒（color:#000）は本文の色にする（暗い表示では箱の地も暗くなるため）。
COLOR_MAP = {
    "#ffe4b5": "var(--c-fix-bg)", "#ff8c00": "var(--c-fix)",
    "#fff3e0": "var(--c-fix-bg)", "#e65100": "var(--c-fix)",
    "#e8f5e9": "var(--c-go-bg)", "#2e7d32": "var(--c-go)",
    "#eceff1": "var(--c-no-bg)", "#607d8b": "var(--c-no)",
    "#e3f2fd": "var(--c-plain-bg)", "#1565c0": "var(--c-plain)",
    "#e0f7fa": "var(--c-plain-bg)", "#00838f": "var(--c-plain)",
    "#000": "var(--ink)", "#000000": "var(--ink)",
}

# 凡例の色の名前 → 色見本（`%% 凡例: オレンジ=本システム / 緑=データ` の左辺）
LEGEND_SWATCH = {
    "オレンジ": "c-fix", "黄土": "c-fix", "緑": "c-go", "グレー": "c-no", "灰": "c-no", "青": "c-plain",
}

MERMAID_CONFIG = {
    "theme": "neutral",
    "htmlLabels": False,  # foreignObject を出さず、SVG の text だけで描く
    "flowchart": {"htmlLabels": False, "curve": "basis", "padding": 12, "wrappingWidth": 400},
    "markdownAutoWrap": False,  # 折り返しは <br/> で書き手が決める（日本語を語の途中で折らない）
    "fontFamily": "BIZ UDPGothic, Hiragino Sans, Noto Sans JP, sans-serif",
}

FORBIDDEN = [
    (re.compile(r"<script\b", re.I), "script がある"),
    (re.compile(r"<foreignObject\b", re.I), "foreignObject がある"),
    (re.compile(r"<style\b", re.I), "style の要素がある"),
    (re.compile(r"\son[a-z]+\s*=", re.I), "イベントの属性がある"),
    (re.compile(r"""(?:xlink:)?href\s*=\s*["'](?!#)""", re.I), "図の外を指す href がある"),
    (re.compile(r"url\(\s*['\"]?(?!#)", re.I), "図の外を指す url() がある"),
]

_NUM_RE = re.compile(r"-?\d+\.\d{2,}")


def _round(m):
    v = "%.1f" % float(m.group(0))
    v = v.rstrip("0").rstrip(".") if "." in v else v
    return "0" if v in ("-0", "") else v


ID_RE = re.compile(r"[a-z][a-z0-9-]{0,63}")


class DiagramError(Exception):
    pass


def warn(msg):
    print("注意: " + msg, file=sys.stderr)


def warn_font():
    """字の幅は描く環境のフォントで測る。ページと同じ BIZ UDPGothic が無いと、読む画面で箱から字がはみ出しうる。"""
    if shutil.which("fc-list"):
        out = subprocess.run(["fc-list", ":family=BIZ UDPGothic"], capture_output=True, text=True).stdout
        if not out.strip():
            warn("BIZ UDPGothic が入っていない。ページと字の幅が合わず、箱から字がはみ出しうる"
                 "（https://fonts.google.com/specimen/BIZ+UDPGothic）")


def run_mmdc(src, svg_id, out_svg):
    warn_font()
    cmd = shlex.split(os.environ.get("MMDC", "npx -y @mermaid-js/mermaid-cli@12"))
    with tempfile.TemporaryDirectory() as tmp:
        cfg = os.path.join(tmp, "config.json")
        with open(cfg, "w", encoding="utf-8") as f:
            json.dump(MERMAID_CONFIG, f)
        args = cmd + ["-i", src, "-o", out_svg, "-c", cfg, "-b", "transparent", "--svgId", svg_id, "-q"]
        chrome = os.environ.get("CHROME")
        if chrome:
            pp = os.path.join(tmp, "puppeteer.json")
            with open(pp, "w", encoding="utf-8") as f:
                json.dump({"executablePath": chrome, "args": ["--no-sandbox", "--headless"]}, f)
            args += ["-p", pp]
        try:
            subprocess.run(args, check=True)
        except (OSError, subprocess.CalledProcessError) as e:
            raise DiagramError("mermaid-cli で SVG にできなかった（%s）。MMDC と CHROME を確かめる" % e)


def clean_svg(svg, svg_id, label):
    """mermaid-cli の SVG を、本文に置ける形にする。(SVG, トークンに対応の無い色の並び) を返す。"""
    svg = re.sub(r"<\?xml.*?\?>", "", svg, flags=re.S)
    svg = re.sub(r"<style\b.*?</style>", "", svg, flags=re.S | re.I)
    svg = re.sub(r"""\sstyle=(""|'')""", "", svg)
    m = re.match(r"\s*<svg\b([^>]*)>", svg)
    if not m:
        raise DiagramError("SVG の開始タグが読めない")
    vb = re.search(r'viewBox="([^"]+)"', m.group(1))
    if not vb:
        raise DiagramError("SVG に viewBox が無い")
    # 開始タグを書き直す。幅は描いた幅を CSS の変数（--w）で渡し、diagram.css が縮める
    attrs = 'id="%s" viewBox="%s" role="img" aria-label="%s"' % (svg_id, vb.group(1), html.escape(label))
    mw = re.search(r"max-width:\s*([\d.]+)px", m.group(1))
    if mw:
        attrs += ' style="--w:%spx"' % mw.group(1)
    svg = "<svg %s>" % attrs + svg[m.end():]
    # 座標の小数を1桁にする（mermaid-cli は 15桁ほどで書き、図の大きさの多くを占める。1桁でも見た目は変わらない）
    svg = re.sub(r'(\s(?:d|points|transform|x|y|x1|y1|x2|y2|cx|cy|r|rx|ry|width|height|dx|dy)=")([^"]*)"',
                 lambda a: a.group(1) + _NUM_RE.sub(_round, a.group(2)) + '"', svg)
    unknown = set()

    def repl(c):
        key = c.group(2).lower()
        if key not in COLOR_MAP:
            unknown.add(c.group(2))
            return c.group(0)
        return c.group(1) + COLOR_MAP[key]

    svg = re.sub(r"((?:fill|stroke|color)\s*:\s*)(#[0-9a-fA-F]{6}|#[0-9a-fA-F]{3})\b", repl, svg)
    for pat, why in FORBIDDEN:
        if pat.search(svg):
            raise DiagramError("図に置けないものがある: " + why)
    return svg.strip(), sorted(unknown)


def legend_html(src_text):
    """`%% 凡例:` の行を、線と色の見本つきの凡例にする。無ければ空の文字列。"""
    m = re.search(r"^\s*%%\s*凡例\s*[:：]\s*(.+)$", src_text, re.M)
    if not m:
        return ""
    items = []
    for part in re.split(r"\s*/\s*", m.group(1).strip()):
        name, _, meaning = part.partition("=")
        name, meaning = name.strip(), (meaning.strip() or name.strip())
        if name.startswith("実線"):
            items.append('<span><span class="hp-diagram-ln"></span>%s</span>' % html.escape(meaning))
        elif name.startswith("破線"):
            items.append('<span><span class="hp-diagram-ln hp-diagram-dash"></span>%s</span>' % html.escape(meaning))
        elif name in LEGEND_SWATCH:
            t = LEGEND_SWATCH[name]
            items.append('<span><span class="hp-diagram-sw" style="background:var(--%s-bg);border-color:var(--%s)"></span>%s</span>'
                         % (t, t, html.escape(meaning)))
        else:
            items.append("<span>%s</span>" % html.escape(part))
    return '<p class="hp-diagram-legend">%s</p>' % "".join(items)


def figure(svg, fig_id, caption, src_text, with_source=True):
    parts = ['<figure class="hp-diagram" id="%s">' % fig_id,
             '<div class="hp-diagram-canvas">%s</div>' % svg,
             "<figcaption>%s</figcaption>" % html.escape(caption),
             legend_html(src_text)]
    if with_source:
        parts.append('<details class="hp-diagram-src"><summary>Mermaid の元（Notion・GitHub に貼る）</summary>'
                     "<pre><code>%s</code></pre></details>" % html.escape(src_text.rstrip()))
    parts.append("</figure>")
    return "\n".join(p for p in parts if p) + "\n"


def read(path, what):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError as e:
        raise DiagramError("%sを読めない: %s" % (what, e))


def check_args(a):
    if not ID_RE.fullmatch(a.id) or a.id.startswith("hp-"):
        raise DiagramError("--id は英小文字で始め、英小文字・数字・- が続く64文字までにする（hp- で始めない）: %s" % a.id)
    if not a.caption.strip():
        raise DiagramError("--caption が空である。図が言う1つのことを1文で書く")


def write(out, path):
    if path:
        with open(path, "w", encoding="utf-8") as f:
            f.write(out)
    else:
        sys.stdout.write(out)


def finish(raw_svg, a, src_text):
    svg, unknown = clean_svg(raw_svg, a.id + "-svg", a.caption)
    if unknown:
        warn("ページの色のトークンに対応の無い色がある（暗い表示で読めないことがある）: " + ", ".join(unknown))
    write(figure(svg, a.id, a.caption, src_text, not a.no_source), a.output)


def cmd_render(a):
    check_args(a)
    src_text = read(a.input, "Mermaid のファイル")
    with tempfile.TemporaryDirectory() as tmp:
        out_svg = os.path.join(tmp, "out.svg")
        run_mmdc(a.input, a.id + "-svg", out_svg)
        raw = read(out_svg, "mermaid-cli の SVG")
    finish(raw, a, src_text)


def cmd_clean(a):
    check_args(a)
    finish(read(a.input, "SVG"), a, read(a.source, "Mermaid のファイル"))


def make_parser():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    for name, helptext in (("render", "Mermaid のファイル"), ("clean", "mermaid-cli が出した SVG")):
        s = sub.add_parser(name)
        s.add_argument("input", help=helptext)
        s.add_argument("--id", required=True, help="figure の id（英小文字・数字・-。hp- で始めない）")
        s.add_argument("--caption", required=True, help="図が言う1つのこと（題と読み上げの名前になる）")
        s.add_argument("--no-source", action="store_true", help="Mermaid の元を添えない")
        s.add_argument("-o", "--output", help="書き出す HTML の断片（省くと標準出力）")
        if name == "clean":
            s.add_argument("--source", required=True, help="元の Mermaid のファイル（凡例と元の表示に使う）")
    return p


def main(argv=None):
    a = make_parser().parse_args(argv)
    try:
        (cmd_render if a.cmd == "render" else cmd_clean)(a)
    except DiagramError as e:
        print("誤り: %s" % e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
