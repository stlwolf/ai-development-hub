#!/usr/bin/env python3
"""X の記事（Articles）のデータを、Notion に貼れる Markdown に変換する。

使い方:
  python3 x_article_to_notion_md.py <fx.json> [--out <article.md>]

<fx.json> は api.fxtwitter.com/<ユーザー名>/status/<ポストの ID> が返す JSON である。
--out を付けると Markdown をそのファイルに書き、要約（ページのタイトル・画像の URL など）の
JSON を標準出力に出す。--out を省くと Markdown を標準出力に出す。

終了コード: 0 変換できた / 1 変換できない中身（記事が無い・知らない種類のブロック・入れ子の
ブロック・画像以外のメディア）/ 2 入力が読めない（ファイルが無い・JSON でない・呼び方の誤り）

Python 3.9 以上の標準ライブラリだけで動く。手順は同じフォルダの SKILL.md にある。
"""

import argparse
import json
import re
import sys
from typing import Dict, List, Optional, Set, Tuple

# Notion の Markdown で記号として読まれる文字（$ は数式になる）
ESC_RE = re.compile(r"([\\`*_\[\]<>~$])")

# Notion はドメイン名に見える語を自動でリンクにする（IMPOSSIBLE.md が http://IMPOSSIBLE.md に
# なった）。拡張子が国別などのドメインとしても実在するファイル名だけをコード表記にして守る。
# Node.js のように実在しない拡張子の語はリンクにならないので、そのまま残す。
FILE_NAME_RE = re.compile(
    r"(?<![\w./-])[A-Za-z0-9_][A-Za-z0-9_.-]*\.(?:md|py|sh|rs|pl|zip)(?![\w-])"
)

HEADINGS = {"header-one": "#", "header-two": "##", "header-three": "###"}
# 本文が空なら省いてよいブロックの種類（知らない種類は空でも止める）
TEXT_BLOCKS = set(HEADINGS) | {"blockquote", "unstyled", "paragraph"}
INLINE_TAGS = {"Bold": "b", "Italic": "i", "Strikethrough": "s"}
# 内側から順に付ける
TAG_ORDER = ("Strikethrough", "Italic", "Bold")
IMAGE_SUFFIX = "?name=orig"  # pbs.twimg.com で原寸を返させる


class ConvertError(Exception):
    """変換できない中身（終了コード 1）。"""


def esc(s: str) -> str:
    return ESC_RE.sub(r"\\\1", s)


def md_url(url: str) -> str:
    """リンク先の括弧と空白を % の形にして、Markdown の (…) の中で途中で閉じないようにする。"""
    return re.sub(r"[()\x00-\x20]", lambda m: "%{:02X}".format(ord(m.group(0))), url)


def esc_guarding_file_names(s: str) -> str:
    out = []
    pos = 0
    for m in FILE_NAME_RE.finditer(s):
        out.append(esc(s[pos:m.start()]))
        out.append(f"`{m.group(0)}`")
        pos = m.end()
    out.append(esc(s[pos:]))
    return "".join(out)


def utf16_index_map(text: str) -> Dict[int, int]:
    """Draft.js の位置（UTF-16 の単位）を Python の文字の位置に引く表を作る。"""
    m = {}
    u = 0
    for i, ch in enumerate(text):
        m[u] = i
        u += 2 if ord(ch) > 0xFFFF else 1
    m[u] = len(text)
    return m


def _runs(key, lo: int, hi: int):
    i = lo
    while i < hi:
        j = i
        while j < hi and key(j) == key(i):
            j += 1
        yield i, j
        i = j


def render_inline(block: dict, ents: dict, warnings: List[str], plain: bool = False) -> str:
    text = block["text"]
    n = len(text)
    m = utf16_index_map(text)
    styles: List[Set[str]] = [set() for _ in range(n)]
    links: List[Optional[str]] = [None] * n

    if not plain:
        for r in block.get("inlineStyleRanges", []):
            style = r["style"]
            if style not in INLINE_TAGS:
                warnings.append(f"知らない文字の書式 {style!r} は書式なしで出した（ブロック {block.get('key')}）")
                continue
            for i in range(m[r["offset"]], m[r["offset"] + r["length"]]):
                styles[i].add(style)
    for r in block.get("entityRanges", []):
        ent = ents.get(str(r["key"]))
        if not ent or ent.get("type") != "LINK":
            continue
        for i in range(m[r["offset"]], m[r["offset"] + r["length"]]):
            links[i] = ent["data"]["url"]

    def styled(seg: str, st: Set[str], linked: bool) -> str:
        out = esc(seg) if linked else esc_guarding_file_names(seg)
        if not out.strip():
            return out
        for style in TAG_ORDER:
            if style in st:
                tag = INLINE_TAGS[style]
                out = f"<{tag}>{out}</{tag}>"
        return out

    parts = []
    for ls, le in _runs(lambda k: links[k], 0, n):
        url = links[ls]
        inner = "".join(
            styled(text[s:e], styles[s], url is not None)
            for s, e in _runs(lambda k: frozenset(styles[k]), ls, le)
        )
        if url:
            lead = len(inner) - len(inner.lstrip())
            parts.append(inner[:lead] + f"[{inner[lead:]}]({md_url(url)})")
        else:
            parts.append(inner)
    return "".join(parts)


def _list_marker_guard(body: str) -> str:
    """段落の先頭が見出しや箇条書きの記号に読まれないようにする。

    バックスラッシュで打ち消せるのは記号だけで、数字の前に付けるとそのまま表示に残る。
    番号付きリストに見える段落は、数字の後ろの区切り記号（. か )）を打ち消す。
    """
    m = re.match(r"^(\d+)([.)]) ", body)
    if m:
        return f"{m.group(1)}\\{body[m.end(1):]}"
    if re.match(r"^(#|- |\+ )", body):
        return "\\" + body
    return body


def convert(data: dict) -> Tuple[str, dict, List[str]]:
    """fxtwitter の JSON から (Markdown, 要約, 警告の一覧) を作る。"""
    tweet = data.get("tweet")
    if not isinstance(tweet, dict):
        raise ConvertError("JSON に tweet が無い。fxtwitter の応答ではない")
    a = tweet.get("article")
    if not isinstance(a, dict):
        raise ConvertError("このポストは X の記事（Articles）ではない。外部へのリンクか普通のポスト")

    ents = {e["key"]: e["value"] for e in a["content"].get("entityMap", [])}
    media: Dict[str, Optional[str]] = {
        me["media_id"]: me.get("media_info", {}).get("original_img_url")
        for me in a.get("media_entities", [])
    }
    warnings: List[str] = []

    author = tweet["author"]["name"]
    title = a["title"]
    article_url = f"https://x.com/i/article/{a['id']}"
    post_url = tweet["url"]
    date = a.get("created_at", "")[:10]

    out = [
        '<p color="gray">\n'
        f"出典: [X の記事]({article_url}) / [元のポスト]({post_url}) / {esc(author)} / {date} 公開\n"
        "</p>"
    ]
    images: List[str] = []

    cover = (a.get("cover_media") or {}).get("media_info", {}).get("original_img_url")
    if cover:
        images.append(md_url(cover) + IMAGE_SUFFIX)
        out.append(f"![]({images[-1]})")

    blocks = a["content"]["blocks"]
    for b in blocks:
        if b.get("depth", 0):
            # 入れ子を平らにすると記事の構造が黙って変わるので、対応するまでは止める
            raise ConvertError(
                f"入れ子のブロック（depth {b['depth']}）には対応していない（ブロック {b.get('key')}）"
            )

    i = 0
    while i < len(blocks):
        b = blocks[i]
        typ = b["type"]

        if typ == "atomic":
            for r in b.get("entityRanges", []):
                ent = ents.get(str(r["key"]))
                if not ent or ent.get("type") != "MEDIA":
                    raise ConvertError(f"ブロック {b.get('key')} の参照先がメディアではない")
                for it in ent["data"]["mediaItems"]:
                    mid = it["mediaId"]
                    if mid not in media:
                        raise ConvertError(f"メディア {mid} の URL が media_entities に無い")
                    if not media[mid]:
                        raise ConvertError(f"メディア {mid} は画像ではない（動画などには対応していない）")
                    images.append(md_url(media[mid]) + IMAGE_SUFFIX)
                    out.append(f"![]({images[-1]})")
            i += 1
            continue

        if typ in ("unordered-list-item", "ordered-list-item"):
            marker = "- " if typ == "unordered-list-item" else "1. "
            items = []
            while i < len(blocks) and blocks[i]["type"] == typ:
                items.append(marker + render_inline(blocks[i], ents, warnings))
                i += 1
            out.append("\n".join(items))
            continue

        if typ == "code-block":
            code = b["text"]
            longest = max((len(x) for x in re.findall(r"`+", code)), default=0)
            fence = "`" * max(3, longest + 1)
            out.append(f"{fence}plain text\n{code}\n{fence}")
            i += 1
            continue

        if typ not in TEXT_BLOCKS:
            raise ConvertError(f"知らない種類のブロック {typ!r}（ブロック {b.get('key')}）")
        body = render_inline(b, ents, warnings, plain=typ in HEADINGS)
        i += 1
        if not body.strip():
            continue
        if typ in HEADINGS:
            out.append(f"{HEADINGS[typ]} {body}")
        elif typ == "blockquote":
            out.append(f"<quote>\n{body}\n</quote>")
        else:
            out.append(_list_marker_guard(body))

    summary = {
        "page_title": f"{title}（{author}）",
        "title": title,
        "author": author,
        "created": date,
        "article_url": article_url,
        "post_url": post_url,
        "image_count": len(images),
        "image_urls": images,
        "warnings": warnings,
    }
    return "\n\n".join(out) + "\n", summary, warnings


def main(argv: Optional[List[str]] = None) -> int:
    p = argparse.ArgumentParser(description="X の記事を Notion 用の Markdown に変換する")
    p.add_argument("input", help="api.fxtwitter.com の応答（JSON）のファイル")
    p.add_argument("--out", help="Markdown を書くファイル。省くと標準出力")
    try:
        args = p.parse_args(argv)
    except SystemExit as e:
        return 0 if e.code == 0 else 2

    try:
        with open(args.input, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        print(f"入力が読めない: {e}", file=sys.stderr)
        return 2

    try:
        md, summary, warnings = convert(data)
    except ConvertError as e:
        print(f"変換できない: {e}", file=sys.stderr)
        return 1
    except (KeyError, TypeError) as e:
        print(f"変換できない: 記事のデータの形が想定と違う（{e!r}）", file=sys.stderr)
        return 1

    for w in warnings:
        print(f"警告: {w}", file=sys.stderr)
    if args.out:
        try:
            with open(args.out, "w", encoding="utf-8") as f:
                f.write(md)
        except OSError as e:
            print(f"書き込めない: {e}", file=sys.stderr)
            return 2
        print(json.dumps(summary, ensure_ascii=False, indent=2))
    else:
        sys.stdout.write(md)
    return 0


if __name__ == "__main__":
    sys.exit(main())
