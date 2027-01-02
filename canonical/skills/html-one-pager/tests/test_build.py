#!/usr/bin/env python3
"""build.py の検査。標準の unittest だけを使う。

走らせ方: python3 tests/test_build.py （どの作業ディレクトリからでもよい）

壊したデータの検査は、見本のデータを1か所だけ壊し、出た誤りが「期待した規則と場所の1件だけ」で
あることを確かめる。落ちたことだけを見ると、別の理由で落ちたものを見逃すためである。
"""

import copy
import glob
import html
import html.parser
import importlib.util
import json
import os
import pathlib
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import unittest.mock
import urllib.parse

TESTS = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(TESTS)
BUILD = os.path.join(SKILL, "build.py")
EXAMPLES = os.path.join(SKILL, "examples")

_spec = importlib.util.spec_from_file_location("html_one_pager_build", BUILD)
build = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(build)


def example(name):
    with open(os.path.join(EXAMPLES, name + ".json"), encoding="utf-8") as f:
        return json.load(f)


def example_body(name):
    """見本の本文（--body に渡す HTML の断片）を読む。"""
    with open(os.path.join(EXAMPLES, name), encoding="utf-8") as f:
        return f.read()


def at(d, path):
    for p in path:
        d = d[p]
    return d


def put(path, value):
    def f(d):
        at(d, path[:-1])[path[-1]] = value
    return f


def drop(path):
    def f(d):
        del at(d, path[:-1])[path[-1]]
    return f


def both(*fs):
    def f(d):
        for g in fs:
            g(d)
    return f


def run_cli(*args, env=None):
    p = subprocess.run([sys.executable, BUILD] + list(args), stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, universal_newlines=True, encoding="utf-8", env=env)
    return p.returncode, p.stdout, p.stderr


NOW = "2026-10-19T09:05:00+00:00"


def render_page(name, mutate=None, body=None, glossary=None, now=NOW):
    """見本を（必要なら壊さずに直してから）描く。tmux はデータに書いたものだけを使う（--tmux off と同じ）。"""
    d = copy.deepcopy(example(name))
    if mutate:
        mutate(d)
    errors = build.validate(d, has_body=body is not None, body=body)
    assert errors == [], errors
    labels = build.load_glossary(glossary or build.DEFAULT_GLOSSARY)
    return build.render(d, labels, build.parse_now(now), d["source"].get("tmux"), body)


def meta_of(fragment, nth=0):
    """nth 番目の項目名と値の表を [(項目名, 値の文字)] で返す（0 はヘッダー、1 以降は束の group）。"""
    tables = re.findall(r'<dl class="hp-meta">(.*?)</dl>', fragment, re.S)
    rows = re.findall(r'<dt>(.*?)</dt><dd>(.*?)</dd>', tables[nth], re.S)
    return [(html.unescape(k), html.unescape(re.sub(r"<[^>]+>", "", v))) for k, v in rows]


def meta_hrefs(fragment, nth=0):
    tables = re.findall(r'<dl class="hp-meta">(.*?)</dl>', fragment, re.S)
    return [html.unescape(h) for h in re.findall(r'href="([^"]*)"', tables[nth])]


def embedded(fragment):
    m = re.search(r'<script type="application/json" id="hp-data">(.*?)</script>', fragment, re.S)
    return m.group(1)


CARD0 = ["sections", 0, "cards", 0]
CARD1 = ["sections", 0, "cards", 1]
GROUP0 = ["sections", 0, "groups", 0]
GROUP1 = ["sections", 0, "groups", 1]
ITEM0 = ["sections", 0, "items", 0]
COL0 = ["sections", 0, "columns", 0]
COL1 = ["sections", 0, "columns", 1]
ROW0 = ["sections", 0, "rows", 0]
TRACKER0 = ["source", "trackers", 0]
OPS = {"prefix": "OPS", "url": "https://tracker.example.com/browse/{id}"}
BLOCKS = ["sections", 0, "cards", 0, "blocks"]
BLOCK0 = BLOCKS + [0]


def append(path, value):
    def f(d):
        at(d, path).append(copy.deepcopy(value))
    return f


# 種別の検査で足す部品。中身はどれも誤りの無い形にし、出る誤りが種別の規則だけになるようにする
TABLE_SEC = {"type": "table", "title": "補足", "columns": [{"key": "what", "label": "中身"}], "rows": [{"what": "補足の行"}]}
NUMBER_TABLE_SEC = {"type": "table", "title": "番号つきの補足", "columns": [{"key": "no", "label": "番号", "type": "no"},
                                                                     {"key": "what", "label": "中身"}],
                    "rows": [{"what": "補足の行"}]}
FINDINGS_SEC = {"type": "findings", "title": "指摘", "items": [{"text": "指摘の文", "severity": "low", "adopted": "adopted",
                                                               "reason": "採った理由"}]}
# 足すカードは、認識合わせのカードとしても問いのカードとしても誤りの無い形（題は問いの形・塊は問いのカードの題の順）にする
QUESTION_BLOCKS = [{"title": "何を決めるか", "points": ["中身"]}, {"title": "推奨の中身", "points": ["中身のとおりに進める。"]}]
CONFIRM_CARD = {"key": "extra_card", "title": "足したカードの中身で進めるか", "recommend": "ok",
                "blocks": QUESTION_BLOCKS,
                "options": [{"key": "ok", "label": "この内容で確定"}, {"key": "fix", "label": "直してほしい"}]}
CONFIRM_SEC = {"type": "decisions", "title": "足した節", "cards": [CONFIRM_CARD]}
REQUEST = {"target": "PR #215", "type": "実装のレビュー", "via": "Copilot", "focus": "再試行", "why": "マージの前に見たい"}
BUNDLE_SEC = {"type": "bundle", "title": "束", "groups": [{"source": {"repo": "billing"}, "title": "作業",
                                                          "cards": [dict(CONFIRM_CARD, key="bundle_card")]}]}


# 一覧から選ぶ問いを承認のページ（decide の見本）に置くための部品。選ぶ表は key を持ち、番号は候補で必ず書く
def select_table(key, numbers, title="候補"):
    return {"type": "table", "key": key, "title": title,
            "columns": [{"key": "no", "label": "番号", "type": "no"}, {"key": "name", "label": "名前"}],
            "rows": [{"no": n, "name": "名前 " + n} for n in numbers]}


def select_card(key, tables, mx=1, recommend=None, **more):
    sel = dict({"max": mx, "tables": tables}, **more)
    if recommend:
        sel["recommend"] = recommend
    return dict(CONFIRM_CARD, key=key, select=sel)


PICK_CARD = ["sections", 0, "cards", 3]  # with_pick で足した選び方のカード


def with_pick(d):
    """decide の見本の判定カードの節の最後に選び方のカードを足し、その直後に選ぶ表を置く（正しい形）。"""
    d["sections"][0]["cards"].append(select_card("pick_tool", ["tools"], 1, ["候補1"]))
    d["sections"].insert(1, select_table("tools", ["候補1", "候補2", "候補3"]))


def with_two_picks(d):
    """decide の見本に、選び方のカードと選ぶ表の組を2つ置く（節を分け、それぞれの直後に表）。"""
    with_pick(d)
    d["sections"].insert(2, {"type": "decisions", "title": "2つ目の組",
                             "cards": [select_card("pick_shop", ["shops"], 2, ["候補4", "候補6"])]})
    d["sections"].insert(3, select_table("shops", ["候補4", "候補5", "候補6"]))


# タブ（#558）。判断ボードの見本を3つのタブに分ける。選び方のカード（2つ目の節）と選ぶ表は同じタブに置く
BOARD_TABS = [{"key": "now", "label": "いま決めること", "row": "判断"},
              {"key": "done", "label": "決まったこと", "row": "記録"},
              {"key": "values", "label": "もらう値", "row": "記録"}]


def board_tabs(d):
    d["tabs"] = copy.deepcopy(BOARD_TABS)
    for sec, key in zip(d["sections"], ("now", "now", "now", "done", "values")):
        sec["tab"] = key


def decide_tabs(d):
    """承認の見本（decide）を、問いのタブと補足の表のタブに分ける。"""
    d["tabs"] = [{"key": "ask", "label": "問い"}, {"key": "notes", "label": "補足"}]
    d["sections"][0]["tab"] = "ask"
    d["sections"].append(dict(copy.deepcopy(TABLE_SEC), tab="notes"))


def bundle_tabs(d):
    """束の見本の2つの group を、タブごとの束の部品に分ける。"""
    sec = d["sections"][0]
    d["tabs"] = [{"key": "pdf", "label": "請求書の PDF"}, {"key": "login", "label": "ログイン"}]
    d["sections"] = [dict(sec, groups=[sec["groups"][0]], tab="pdf"),
                     dict(sec, title="判断待ち（ログイン）", groups=[sec["groups"][1]], tab="login")]


def many_tabs(n, row=None):
    """見取り図（table の見本）を、表を1つずつ持つ n 個のタブにする。row を渡せば、その段の名前を全部に書く。"""
    def f(d):
        d["tabs"] = [dict({"key": "t%d" % i, "label": "タブ %d" % i}, **({"row": row} if row else {})) for i in range(n)]
        d["sections"] = [dict(copy.deepcopy(TABLE_SEC), tab="t%d" % i) for i in range(n)]
    return f


# 見取り図（grasp の見本）の本文のタブ。本文のパネル2つと、データの表のタブ1つを混ぜる
MAP_TABS = [{"key": "flow", "label": "流れ"}, {"key": "notes", "label": "メモ"}, {"key": "ops", "label": "対応"}]
MAP_BODY = ('<style>.x { color: red; }</style>\n'
            '<!-- 本文のタブ -->\n'
            '<section class="hp-tabpanel" id="flow"><h2 class="hp-sec-title hp-tab-same">流れ</h2><p>本文<br>改行</p></section>\n'
            '<div class="hp-tabpanel" id="notes"><p>閉じ忘れた段落<p id="memo">2つ目</div>\n')


def map_tabs(d):
    d["tabs"] = copy.deepcopy(MAP_TABS)
    d["sections"] = [dict(copy.deepcopy(TABLE_SEC), tab="ops")]


# 見取り図の状況の部品（#668）。状態ごとに1行ずつ。
STATUS_ROWS = [
    {"state": "waiting", "refs": ["#212"], "what": "振り返りの結論", "need": "owner の答え", "who": "統括", "since": "2026-11-17"},
    {"state": "running", "refs": "PR #215", "what": {"text": "再試行の直し", "evidence": "verified"}, "who": "子（#215 retry）", "stop": "PR を出して報告する"},
    {"state": "trigger", "refs": [], "what": "監視の閾値の見直し", "wake": "本番で2週間の実測がそろったとき", "since": "2026-11-10"},
    {"state": "done", "refs": ["#216", "OPS-42"], "what": "障害の記録", "ended": "2026-11-17"},
]


def with_status(d):
    """見本の先頭に状況の部品を足す（table の見本は見取り図である）。"""
    d["sections"].insert(0, {"type": "status", "rows": copy.deepcopy(STATUS_ROWS)})


def with_status_tabs(d):
    """状況のタブを先頭に、ほかの部品を2つ目のタブに入れる。"""
    with_status(d)
    d["tabs"] = [{"key": "now", "label": "状況"}, {"key": "items", "label": "対応"}]
    d["sections"][0]["tab"] = "now"
    for sec in d["sections"][1:]:
        sec["tab"] = "items"


STATUS_ROW0 = ["sections", 0, "rows", 0]


# (名前, 見本, 壊し方, 期待する誤り [(規則, 場所)], --body があるか。文字列なら、その本文を渡す)
BROKEN = [
    # E-F1 format
    ("f1_format_2", "decide", put(["format"], 2), [("E-F1", "format")], False),
    ("f1_format_true", "decide", put(["format"], True), [("E-F1", "format")], False),
    ("f1_format_missing", "decide", drop(["format"]), [("E-F1", "format")], False),
    # E-F2 知らない項目
    ("f2_unknown_top", "decide", put(["titel"], "x"), [("E-F2", "titel")], False),
    ("f2_unknown_card", "decide", put(CARD0 + ["colour"], "red"), [("E-F2", "sections[0].cards[0].colour")], False),
    ("f2_unknown_source", "decide", put(["source", "owner"], "x"), [("E-F2", "source.owner")], False),
    ("f2_unknown_option", "decide", put(CARD0 + ["options", 0, "color"], "x"),
     [("E-F2", "sections[0].cards[0].options[0].color")], False),
    # E-F3 必須の項目と型
    ("f3_missing_why", "decide", drop(["why"]), [("E-F3", "why")], False),
    ("f3_title_number", "decide", put(["title"], 3), [("E-F3", "title")], False),
    ("f3_sections_object", "decide", put(["sections"], {}), [("E-F3", "sections")], False),
    ("f3_cards_string", "decide", put(["sections", 0, "cards"], "x"), [("E-F3", "sections[0].cards")], False),
    ("f3_source_string_stops_children", "decide", put(["source"], "shop"), [("E-F3", "source")], False),
    ("f3_missing_card_recommend", "decide", drop(CARD0 + ["recommend"]), [("E-F3", "sections[0].cards[0].recommend")], False),
    # E-H1 ページの文字
    ("h1_title_blank", "decide", put(["title"], "   "), [("E-H1", "title")], False),
    ("h1_why_empty", "decide", put(["why"], ""), [("E-H1", "why")], False),
    ("h1_link_label_empty", "decide", put(["links", 0, "label"], ""), [("E-H1", "links[0].label")], False),
    ("h1_group_why_empty", "bundle", put(GROUP0 + ["why"], " "), [("E-H1", "sections[0].groups[0].why")], False),
    # E-H2 送り元とリンク
    ("h2_repo_empty", "decide", put(["source", "repo"], ""), [("E-H2", "source.repo")], False),
    ("h2_repo_blank", "decide", put(["source", "repo"], "  "), [("E-H2", "source.repo")], False),
    ("h2_issue_zero", "decide", put(["source", "issue"], 0), [("E-H2", "source.issue")], False),
    ("h2_issue_true", "decide", put(["source", "issue"], True), [("E-H2", "source.issue")], False),
    ("h2_issue_string", "decide", put(["source", "issue"], "212"), [("E-H2", "source.issue")], False),
    ("h2_repo_url_javascript", "decide", put(["source", "repo_url"], "javascript:alert(1)"),
     [("E-H2", "source.repo_url")], False),
    ("h2_link_url_relative", "decide", put(["links", 0, "url"], "docs/plan.md"), [("E-H2", "links[0].url")], False),
    ("h2_url_trailing_newline", "decide", put(["links", 0, "url"], "https://github.com/example-org/shop\n"),
     [("E-H2", "links[0].url")], False),
    ("h2_branch_empty", "decide", put(["source", "branch"], ""), [("E-H2", "source.branch")], False),
    ("h2_tmux_window_negative", "decide", put(["source", "tmux", "window"], -1), [("E-H2", "source.tmux.window")], False),
    ("h2_tmux_pane_true", "decide", put(["source", "tmux", "pane"], True), [("E-H2", "source.tmux.pane")], False),
    ("h2_tmux_name_empty", "decide", put(["source", "tmux", "name"], ""), [("E-H2", "source.tmux.name")], False),
    ("h2_group_repo_empty", "bundle", put(GROUP1 + ["source", "repo"], ""),
     [("E-H2", "sections[0].groups[1].source.repo")], False),
    # E-H3 決まった値。kind は前のバージョンの purpose の値（decide）を受け付けない
    ("h3_kind", "decide", put(["kind"], "decide"), [("E-H3", "kind")], False),
    ("h3_status", "decide", put(["status"], "waiting"), [("E-H3", "status")], False),
    ("h3_kind_number_is_f3", "decide", put(["kind"], 3), [("E-F3", "kind")], False),
    # kind は必須。purpose は kind に置き換えた（知らない項目として理由つきで止める）
    ("f3_kind_missing", "decide", drop(["kind"]), [("E-F3", "kind")], False),
    ("f2_purpose_is_replaced_by_kind", "decide", put(["purpose"], "decide"), [("E-F2", "purpose")], False),
    # 前のバージョンのデータ（kind が無く purpose がある）は、種別の検証をしないので、中身が種別に合わなくても2件だけ
    ("old_data_reports_only_kind_and_purpose", "confirm",
     both(drop(["kind"]), put(["purpose"], "decide"), drop(BLOCKS)), [("E-F3", "kind"), ("E-F2", "purpose")], False),
    # E-P2 状態と部品・答え
    ("p2_awaiting_without_answer_part", "review", put(["status"], "awaiting"), [("E-P2", "status")], False),
    ("p2_answers_but_awaiting", "decide",
     put(["answers"], {"retry_policy": {"choice": "go", "note": "", "at": "2026-10-19T09:00:00Z"}}),
     [("E-P2", "answers")], False),
    ("p2_answered_without_answers", "decide", put(["status"], "answered"), [("E-P2", "answers")], False),
    # E-C1 カードの key
    ("c1_key_upper", "decide", put(CARD0 + ["key"], "Retry"), [("E-C1", "sections[0].cards[0].key")], False),
    ("c1_key_digit_first", "decide", put(CARD0 + ["key"], "1retry"), [("E-C1", "sections[0].cards[0].key")], False),
    ("c1_key_trailing_newline", "decide", put(CARD0 + ["key"], "retry_policy\n"), [("E-C1", "sections[0].cards[0].key")], False),
    ("c1_key_duplicate", "decide", put(CARD1 + ["key"], "retry_policy"), [("E-C1", "sections[0].cards[1].key")], False),
    ("c1_key_duplicate_across_groups", "bundle", put(GROUP1 + ["cards", 0, "key"], "pdf_engine"),
     [("E-C1", "sections[0].groups[1].cards[0].key")], False),
    # E-C2 選択肢
    ("c2_one_option", "decide", put(CARD0 + ["options"], [{"key": "go", "label": "進める"}]),
     [("E-C2", "sections[0].cards[0].options")], False),
    ("c2_option_key_duplicate", "decide", put(CARD0 + ["options", 1, "key"], "go"),
     [("E-C2", "sections[0].cards[0].options[1].key")], False),
    ("c2_option_key_shape", "decide", put(CARD0 + ["options", 1, "key"], "Fix!"),
     [("E-C2", "sections[0].cards[0].options[1].key")], False),
    ("c2_option_key_trailing_newline", "decide", put(CARD0 + ["options", 1, "key"], "fix\n"),
     [("E-C2", "sections[0].cards[0].options[1].key")], False),
    # build.py が足す選択肢の key（#755）は、書き手の key の形の外なので、書けば形の検査で止まる
    ("c2_option_key_cannot_judge", "decide", put(CARD0 + ["options", 1, "key"], "_cannot_judge"),
     [("E-C2", "sections[0].cards[0].options[1].key")], False),
    ("c2_option_key_delegate", "decide", put(CARD0 + ["options", 1, "key"], "_delegate"),
     [("E-C2", "sections[0].cards[0].options[1].key")], False),
    # E-C3 推奨が選択肢に無い
    ("c3_recommend_missing_option", "decide", put(CARD0 + ["recommend"], "ok"),
     [("E-C3", "sections[0].cards[0].recommend")], False),
    # E-C4 根拠が空
    ("c4_reason_empty", "decide", put(CARD0 + ["reason"], " "), [("E-C4", "sections[0].cards[0].reason")], False),
    # E-C5 カードの文字
    ("c5_card_title_empty", "decide", put(CARD0 + ["title"], ""), [("E-C5", "sections[0].cards[0].title")], False),
    ("c5_point_empty", "decide", put(CARD0 + ["blocks", 0, "points", 0], ""), [("E-C5", "sections[0].cards[0].blocks[0].points[0]")], False),
    ("c5_point_text_empty", "decide", put(CARD0 + ["blocks", 1, "points", 1, "text"], ""),
     [("E-C5", "sections[0].cards[0].blocks[1].points[1].text")], False),
    ("c5_option_label_empty", "decide", put(CARD0 + ["options", 0, "label"], ""),
     [("E-C5", "sections[0].cards[0].options[0].label")], False),
    ("c5_tag_empty", "decide", put(CARD0 + ["tag"], ""), [("E-C5", "sections[0].cards[0].tag")], False),
    # E-T1 札の値
    ("t1_card_evidence", "decide", put(CARD0 + ["evidence"], "checked"), [("E-T1", "sections[0].cards[0].evidence")], False),
    ("t1_point_evidence", "decide", put(CARD0 + ["blocks", 1, "points", 1, "evidence"], "x"),
     [("E-T1", "sections[0].cards[0].blocks[1].points[1].evidence")], False),
    ("t1_option_kind", "decide", put(CARD0 + ["options", 0, "kind"], "danger"),
     [("E-T1", "sections[0].cards[0].options[0].kind")], False),
    ("t1_severity", "review", put(ITEM0 + ["severity"], "critical"), [("E-T1", "sections[0].items[0].severity")], False),
    ("t1_adopted", "review", put(ITEM0 + ["adopted"], "yes"), [("E-T1", "sections[0].items[0].adopted")], False),
    ("t1_finding_evidence", "review", put(ITEM0 + ["evidence"], "maybe"), [("E-T1", "sections[0].items[0].evidence")], False),
    # E-S1 部品
    ("s1_unknown_type", "decide", put(["sections", 0], {"type": "chart", "anything": [1, 2]}),
     [("E-S1", "sections[0].type")], False),
    ("s1_missing_type", "decide", drop(["sections", 0, "type"]), [("E-S1", "sections[0].type")], False),
    ("s1_no_cards", "decide", put(["sections", 0, "cards"], []), [("E-S1", "sections[0].cards")], False),
    ("s1_no_groups", "bundle", put(["sections", 0, "groups"], []), [("E-S1", "sections[0].groups")], False),
    ("s1_group_no_cards", "bundle", put(GROUP0 + ["cards"], []), [("E-S1", "sections[0].groups[0].cards")], False),
    ("s1_no_items", "review", put(["sections", 0, "items"], []), [("E-S1", "sections[0].items")], False),
    ("s1_no_sections_no_body", "grasp", lambda d: None, [("E-S1", "sections")], False),
    # 回答待ちのページでも、部品も本文も無ければ E-S1 だけ（E-P2 を重ねない）
    ("s1_no_sections_awaiting_is_only_s1", "decide", put(["sections"], []), [("E-S1", "sections")], False),
    ("s1_section_title_empty", "decide", put(["sections", 0, "title"], ""), [("E-S1", "sections[0].title")], False),
    ("s1_group_title_empty", "bundle", put(GROUP0 + ["title"], ""), [("E-S1", "sections[0].groups[0].title")], False),
    # E-S2 指摘
    ("s2_finding_text_empty", "review", put(ITEM0 + ["text"], ""), [("E-S2", "sections[0].items[0].text")], False),
    ("s2_finding_reason_empty", "review", put(ITEM0 + ["reason"], "  "), [("E-S2", "sections[0].items[0].reason")], False),
    ("s2_lane_empty", "review", put(["sections", 0, "lane"], ""), [("E-S2", "sections[0].lane")], False),
    # E-A1 回収した答え
    ("a1_unknown_card", "decide",
     both(put(["status"], "answered"), put(["answers"], {"nope": {"choice": None, "note": "", "at": "2026-10-19T09:00:00Z"}})),
     [("E-A1", "answers.nope")], False),
    ("a1_choice_not_option", "decide",
     both(put(["status"], "answered"), put(["answers"], {"retry_policy": {"choice": "maybe", "note": "", "at": "2026-10-19T09:00:00Z"}})),
     [("E-A1", "answers.retry_policy.choice")], False),
    ("a1_note_number", "decide",
     both(put(["status"], "answered"), put(["answers"], {"retry_policy": {"choice": "go", "note": 3, "at": "2026-10-19T09:00:00Z"}})),
     [("E-A1", "answers.retry_policy.note")], False),
    # 推奨は書き手の選択肢から選ぶので、build.py が足す選択肢は推奨にできない（#755）
    ("c3_recommend_delegate", "decide", put(CARD0 + ["recommend"], "_delegate"),
     [("E-C3", "sections[0].cards[0].recommend")], False),
    # E-A2 回答済みのページの答えに「判断できない」を残さない（#755）
    ("a2_answered_cannot_judge", "decide",
     both(put(["status"], "answered"), put(["answers"], {"retry_policy": {"choice": "_cannot_judge", "note": "", "at": "2026-10-19T09:00:00Z"}})),
     [("E-A2", "answers.retry_policy.choice")], False),
    # 「判断できない」を選んだ選び方のカードは、行の数を見ず E-A2 だけを出す
    ("a2_answered_cannot_judge_with_rows_over_max", "pick",
     both(put(["status"], "answered"),
          put(["answers"], dict({"pick_tools": {"choice": "_cannot_judge", "note": "", "at": "2026-10-23T09:00:00Z"}},
                                **{"pick_tools--%d" % n: {"choice": "pick", "note": "", "at": "2026-10-23T09:00:00Z"} for n in (1, 2, 3)}))),
     [("E-A2", "answers.pick_tools.choice")], False),
    # 行の答えの選択肢（pick）には足さない
    ("a1_pick_row_cannot_judge", "pick",
     both(put(["status"], "answered"), put(["answers"], {"pick_tools--2": {"choice": "_cannot_judge", "note": "", "at": "2026-10-23T09:00:00Z"}})),
     [("E-A1", "answers.pick_tools--2.choice")], False),
    ("a1_at_null", "decide",
     both(put(["status"], "answered"), put(["answers"], {"retry_policy": {"choice": "go", "note": "", "at": None}})),
     [("E-A1", "answers.retry_policy.at")], False),
    # 表の部品（E-S1・E-S3・E-F2・E-F3・E-T1・E-L1）
    ("s1_table_no_columns", "table", put(["sections", 0, "columns"], []), [("E-S1", "sections[0].columns")], False),
    ("s1_table_no_rows", "table", put(["sections", 0, "rows"], []), [("E-S1", "sections[0].rows")], False),
    ("s1_table_title_empty", "table", put(["sections", 0, "title"], ""), [("E-S1", "sections[0].title")], False),
    # 列の定義が壊れていると、行の key（no）を照らさない。誤りは列の1件だけ
    ("s3_column_key_shape_stops_rows", "table", put(COL0 + ["key"], "No"), [("E-S3", "sections[0].columns[0].key")], False),
    ("s3_column_key_duplicate", "table", put(COL1 + ["key"], "no"), [("E-S3", "sections[0].columns[1].key")], False),
    ("s3_column_label_blank", "table", put(COL0 + ["label"], " "), [("E-S3", "sections[0].columns[0].label")], False),
    ("s3_column_type_unknown", "table", put(COL1 + ["type"], "link"), [("E-S3", "sections[0].columns[1].type")], False),
    ("s3_cell_text_empty", "table", put(ROW0 + ["what", "text"], ""), [("E-S3", "sections[0].rows[0].what.text")], False),
    ("f2_row_unknown_key", "table", put(ROW0 + ["extra"], "x"), [("E-F2", "sections[0].rows[0].extra")], False),
    ("f2_cell_unknown_item", "table", put(ROW0 + ["what", "colour"], "x"), [("E-F2", "sections[0].rows[0].what.colour")], False),
    ("f3_row_missing_key", "table", drop(ROW0 + ["result"]), [("E-F3", "sections[0].rows[0].result")], False),
    ("f3_text_cell_number", "table", put(ROW0 + ["no"], 1), [("E-F3", "sections[0].rows[0].no")], False),
    ("f3_ref_cell_object", "table", put(ROW0 + ["refs"], {"x": 1}), [("E-F3", "sections[0].rows[0].refs")], False),
    ("f3_ref_item_number", "table", put(ROW0 + ["refs"], ["#212", 215]), [("E-F3", "sections[0].rows[0].refs[1]")], False),
    ("t1_cell_evidence", "table", put(ROW0 + ["what", "evidence"], "checked"), [("E-T1", "sections[0].rows[0].what.evidence")], False),
    ("l1_number_and_id_in_one_cell", "table", put(ROW0 + ["refs"], ["A1 #212"]), [("E-L1", "sections[0].rows[0].refs[0]")], False),
    ("l1_empty_ref_string", "table", put(ROW0 + ["tracker"], ""), [("E-L1", "sections[0].rows[0].tracker")], False),
    ("l1_issue_number_too_long", "table", put(ROW0 + ["refs"], ["#12345678"]), [("E-L1", "sections[0].rows[0].refs[0]")], False),
    ("l1_unregistered_prefix", "table", put(ROW0 + ["tracker"], "ENG-3"), [("E-L1", "sections[0].rows[0].tracker")], False),
    # 識別子の形は、送り元が壊れていても見る（送り元に頼る判定だけを省く）
    ("l1_shape_is_checked_even_if_source_is_broken", "table", both(put(["source", "repo"], ""), put(ROW0 + ["refs"], ["not-a-ref"])),
     [("E-H2", "source.repo"), ("E-L1", "sections[0].rows[0].refs[0]")], False),
    # 列が壊れていても、行がオブジェクトかは見る
    ("f3_row_not_object_even_if_columns_are_broken", "table",
     both(put(COL0 + ["label"], ""), put(["sections", 0, "rows", 1], 123)),
     [("E-S3", "sections[0].columns[0].label"), ("E-F3", "sections[0].rows[1]")], False),
    ("l1_issue_without_repo_url", "table", drop(["source", "repo_url"]),
     [("E-L1", "sections[0].rows[0].refs[0]"), ("E-L1", "sections[0].rows[0].refs[1]"), ("E-L1", "sections[0].rows[1].refs[0]")], False),
    # 別のリポジトリの番号は owner/repo#N で書く。repo_url が無ければリンクにできない
    ("l1_xrepo_without_repo_url", "table", both(drop(["source", "repo_url"]), put(ROW0 + ["refs"], []),
                                                put(["sections", 0, "rows", 1, "refs"], ["example-org/billing#31"])),
     [("E-L1", "sections[0].rows[1].refs[0]")], False),
    ("l1_repo_name_without_owner", "table", put(ROW0 + ["refs"], ["billing#31"]), [("E-L1", "sections[0].rows[0].refs[0]")], False),
    # 送り元の trackers（E-H2・E-F2・E-F3）。送り元が壊れていると、識別子をリンクにできるかは判定しない（E-L1 を重ねない）
    ("h2_tracker_prefix_lowercase_stops_l1", "table", put(TRACKER0 + ["prefix"], "ops"), [("E-H2", "source.trackers[0].prefix")], False),
    ("h2_tracker_prefix_duplicate", "table", put(["source", "trackers"], [OPS, dict(OPS)]), [("E-H2", "source.trackers[1].prefix")], False),
    ("h2_tracker_url_without_id", "table", put(TRACKER0 + ["url"], "https://tracker.example.com/browse/"),
     [("E-H2", "source.trackers[0].url")], False),
    ("h2_tracker_url_two_ids", "table", put(TRACKER0 + ["url"], "https://tracker.example.com/{id}/{id}"),
     [("E-H2", "source.trackers[0].url")], False),
    ("h2_tracker_url_javascript", "table", put(TRACKER0 + ["url"], "javascript:{id}"), [("E-H2", "source.trackers[0].url")], False),
    ("f2_tracker_unknown_item", "table", put(TRACKER0 + ["name"], "x"), [("E-F2", "source.trackers[0].name")], False),
    ("f3_trackers_object", "table", put(["source", "trackers"], {}), [("E-F3", "source.trackers")], False),
    ("h2_group_tracker_prefix", "bundle", put(GROUP0 + ["source", "trackers"], [{"prefix": "ops", "url": OPS["url"]}]),
     [("E-H2", "sections[0].groups[0].source.trackers[0].prefix")], False),
    # カードの塊（blocks）
    ("c5_blocks_empty", "confirm", put(BLOCKS, []), [("E-C5", "sections[0].cards[0].blocks")], False),
    ("c5_block_title_empty", "confirm", put(BLOCK0 + ["title"], ""), [("E-C5", "sections[0].cards[0].blocks[0].title")], False),
    ("c5_block_points_empty", "confirm", put(BLOCK0 + ["points"], []), [("E-C5", "sections[0].cards[0].blocks[0].points")], False),
    ("c5_block_point_empty", "confirm", put(BLOCK0 + ["points", 0], " "), [("E-C5", "sections[0].cards[0].blocks[0].points[0]")], False),
    ("f3_blocks_object", "confirm", put(BLOCKS, {}), [("E-F3", "sections[0].cards[0].blocks")], False),
    ("f3_block_missing_points", "confirm", drop(BLOCK0 + ["points"]), [("E-F3", "sections[0].cards[0].blocks[0].points")], False),
    ("f2_block_unknown_item", "confirm", put(BLOCK0 + ["heading"], "x"), [("E-F2", "sections[0].cards[0].blocks[0].heading")], False),
    ("t1_block_point_evidence", "confirm", put(["sections", 0, "cards", 0, "blocks", 1, "points", 0, "evidence"], "maybe"),
     [("E-T1", "sections[0].cards[0].blocks[1].points[0].evidence")], False),
    # 種別の部品（E-K1〜E-K3）。種別ごとに「要る部品が無い」「置けない部品がある」「並びが違う」を見る
    # 認識合わせ: 部品が判定カードの節1つだけなので、並びの誤りは起きない
    ("k1_confirm_card_without_blocks", "confirm", drop(BLOCKS), [("E-K1", "sections[0].cards[0]")], False),
    ("k2_confirm_table", "confirm", append(["sections"], TABLE_SEC), [("E-K2", "sections[1]")], False),
    ("k2_confirm_second_decisions", "confirm", append(["sections"], CONFIRM_SEC), [("E-K2", "sections[1]")], False),
    ("k2_confirm_body", "confirm", lambda d: None, [("E-K2", "--body")], True),
    # 判定カードの節を表に替えると、要る部品が無いことと置けない部品があることの2つになる
    ("k1_k2_confirm_decisions_replaced_by_table", "confirm", both(put(["status"], "live"), put(["sections"], [TABLE_SEC])),
     [("E-K1", "sections"), ("E-K2", "sections[0]")], False),
    # 承認
    ("k1_approve_without_decisions", "decide", both(put(["status"], "live"), put(["sections"], [TABLE_SEC])),
     [("E-K1", "sections")], False),
    ("k2_approve_findings", "decide", append(["sections"], FINDINGS_SEC), [("E-K2", "sections[1]")], False),
    ("k2_approve_number_column", "decide", append(["sections"], NUMBER_TABLE_SEC), [("E-K2", "sections[1].columns[0]")], False),
    ("k3_approve_table_before_cards", "decide", lambda d: d["sections"].insert(0, TABLE_SEC), [("E-K3", "sections[0]")], False),
    # 一覧から選ぶ
    ("k1_pick_without_card", "pick", both(put(["status"], "live"), lambda d: d["sections"].pop(0)), [("E-K1", "sections")], False),
    ("k1_pick_without_tables", "pick", lambda d: d["sections"].__delitem__(slice(1, None)), [("E-K1", "sections")], False),
    ("k1_pick_without_number_table", "pick", lambda d: d["sections"].__delitem__(slice(2, None)), [("E-K1", "sections")], False),
    ("k2_pick_second_card", "pick", append(["sections", 0, "cards"], CONFIRM_CARD), [("E-K2", "sections[0].cards[1]")], False),
    ("k2_pick_second_decisions", "pick", append(["sections"], CONFIRM_SEC), [("E-K2", "sections[4]")], False),
    ("k2_pick_findings", "pick", append(["sections"], FINDINGS_SEC), [("E-K2", "sections[4]")], False),
    ("k2_pick_body", "pick", lambda d: None, [("E-K2", "--body")], True),
    ("k2_pick_two_number_columns", "pick", append(["sections", 2, "columns"], {"key": "no2", "label": "番号2", "type": "no"}),
     [("E-K2", "sections[2].columns[4]")], False),
    ("k3_pick_card_after_tables", "pick", lambda d: d["sections"].append(d["sections"].pop(0)), [("E-K3", "sections[3]")], False),
    # 見取り図: 要る部品が無いときは E-S1（s1_no_sections_no_body）が受け持つ。部品は表だけなので並びの誤りは起きない
    ("k2_map_decisions", "table", append(["sections"], CONFIRM_SEC), [("E-K2", "sections[1]")], False),
    ("k2_map_findings", "table", append(["sections"], FINDINGS_SEC), [("E-K2", "sections[1]")], False),
    # 束: 部品は判断待ちの束1つだけなので並びの誤りは起きない
    ("k1_k2_bundle_replaced_by_table", "bundle", put(["sections"], [TABLE_SEC]),
     [("E-K1", "sections"), ("E-K2", "sections[0]")], False),
    ("k2_bundle_table", "bundle", append(["sections"], TABLE_SEC), [("E-K2", "sections[1]")], False),
    # レビュー
    ("k1_review_without_findings", "review", put(["sections"], [TABLE_SEC]), [("E-K1", "sections")], False),
    ("k2_review_bundle", "review", append(["sections"], BUNDLE_SEC), [("E-K2", "sections[2]")], False),
    ("k2_review_number_column", "review", append(["sections"], NUMBER_TABLE_SEC), [("E-K2", "sections[2].columns[0]")], False),
    ("k3_review_table_first", "review", lambda d: d["sections"].insert(0, TABLE_SEC), [("E-K3", "sections[0]")], False),
    ("k3_review_table_between_findings", "review", lambda d: d["sections"].insert(1, TABLE_SEC), [("E-K3", "sections[1]")], False),
    # ページの中の識別子（E-I1・E-I2）。承認の問いのカードの札は Q<数字>、全体の承認のカードの札は「承認」
    ("i1_approve_tag_from_another_document", "decide", put(CARD0 + ["tag"], "DJ-1"), [("E-I1", "sections[0].cards[0].tag")], False),
    ("i1_approve_tag_zero", "decide", put(CARD0 + ["tag"], "Q0"), [("E-I1", "sections[0].cards[0].tag")], False),
    ("i1_approve_tag_with_a_note", "decide", both(put(CARD0 + ["tag"], "Q1（足した問い）"), put(CARD1 + ["tag"], "Q2"),
                                                  put(["sections", 0, "cards", 2, "tag"], "Q3")),
     [("E-I1", "sections[0].cards[0].tag")], False),
    ("i1_approve_written_and_omitted_mixed", "decide", put(CARD0 + ["tag"], "Q1"), [("E-I1", "sections[0].cards[1].tag")], False),
    ("i2_approve_tag_duplicate", "decide", both(put(CARD0 + ["tag"], "Q1"), put(CARD1 + ["tag"], "Q1"),
                                                put(["sections", 0, "cards", 2, "tag"], "Q2")),
     [("E-I2", "sections[0].cards[1].tag")], False),
    # 空の札は E-C5 だけ（E-I1 を重ねない）
    ("c5_tag_empty_is_not_i1", "decide", both(put(CARD0 + ["tag"], ""), put(CARD1 + ["tag"], "Q2"),
                                              put(["sections", 0, "cards", 2, "tag"], "Q3")),
     [("E-C5", "sections[0].cards[0].tag")], False),
    ("k3_approve_approval_card_not_last", "decide", put(CARD0 + ["tag"], "承認"), [("E-K3", "sections[0].cards[0]")], False),
    ("k2_approve_two_approval_cards", "decide", both(put(CARD1 + ["tag"], "承認"), put(["sections", 0, "cards", 2, "tag"], "承認")),
     [("E-K2", "sections[0].cards[2]")], False),
    # 認識合わせの札は issue の形
    ("i1_confirm_tag_not_an_issue", "confirm", put(CARD0 + ["tag"], "intake-1"), [("E-I1", "sections[0].cards[0].tag")], False),
    # 番号の列の値は接頭辞の形で、書いたものと書かないものを混ぜない
    ("i1_pick_number_from_another_prefix", "pick", put(["sections", 2, "rows", 0, "no"], "A1"), [("E-I1", "sections[2].rows[0].no")], False),
    ("i1_pick_numbers_mixed", "pick", put(["sections", 2, "rows", 0, "no"], "候補1"), [("E-I1", "sections[2].rows[1].no")], False),
    ("i2_map_number_duplicate", "table", put(["sections", 0, "rows", 1, "no"], "ID:1"), [("E-I2", "sections[0].rows[1].no")], False),
    # 番号を並べる書き方（E-I3）。3つ以上並び、並んだ番号がすべて定義されているときだけ止める
    ("i3_pick_listed_numbers", "pick", put(["sections", 1, "rows", 0, "cands"], "候補1・2・3"),
     [("E-I3", "sections[1].rows[0].cands")], False),
    ("i3_listed_numbers_with_spaces", "pick", put(["sections", 1, "rows", 0, "cands"], "候補1 、 2 、 3 を比べる"),
     [("E-I3", "sections[1].rows[0].cands")], False),
    ("i3_approve_listed_numbers_with_a_unit", "decide", put(CARD0 + ["blocks", 0, "points", 0], "Q1・2・3件は先に決める"),
     [("E-I3", "sections[0].cards[0].blocks[0].points[0]")], False),
    # URL は句点で終わる（描くときと同じ範囲）ので、句点のすぐあとの並べる書き方も見る
    ("i3_listed_numbers_right_after_a_url", "decide", put(["why"], "https://x.example。Q1・2・3 を見る"), [("E-I3", "why")], False),
    # 判断ボード: カードの札と番号の列の値（決まったこと）は Q<数字> を必ず書く。表は判定カードの節のあと
    ("i1_board_tag_missing", "board", drop(CARD0 + ["tag"]), [("E-I1", "sections[0].cards[0].tag")], False),
    ("i1_board_number_missing", "board", drop(["sections", 3, "rows", 0, "no"]), [("E-I1", "sections[3].rows[0].no")], False),
    ("i2_board_card_and_row_share_a_number", "board", put(CARD0 + ["tag"], "Q1"), [("E-I2", "sections[3].rows[0].no")], False),
    ("k3_board_table_before_cards", "board", lambda d: d["sections"].insert(0, d["sections"].pop(3)), [("E-K3", "sections[0]")], False),
    ("k2_board_body", "board", lambda d: None, [("E-K2", "--body")], True),
    ("k2_board_findings", "board", append(["sections"], FINDINGS_SEC), [("E-K2", "sections[5]")], False),
    # 判定カードが無いときは、表が1つ以上要る（番号の列の無い表だけでもよい）
    ("k1_board_without_cards_or_tables", "board", put(["sections"], [FINDINGS_SEC]),
     [("E-K2", "sections[0]"), ("E-K1", "sections")], False),
    ("s1_board_without_parts_is_only_s1", "board", put(["sections"], []), [("E-S1", "sections")], False),
    # レビューのページの依頼したレビュー（request）。レビューでは必須、ほかの種別では置けない
    ("k1_review_without_request", "review", drop(["request"]), [("E-K1", "request")], False),
    ("k2_request_on_approve", "decide", put(["request"], REQUEST), [("E-K2", "request")], False),
    ("h1_request_field_empty", "review", put(["request", "why"], " "), [("E-H1", "request.why")], False),
    ("f3_request_field_missing", "review", drop(["request", "via"]), [("E-F3", "request.via")], False),
    ("f2_request_unknown_field", "review", put(["request", "lane"], "x"), [("E-F2", "request.lane")], False),
    # 一覧から選ぶ行の選択（select）。選び方のカードにだけ置ける・max は必須・数と推奨の行の誤り
    # 承認・束・判断ボードの選び方は、選ぶ表を tables で名指す。認識合わせとレビューのカードには置けない
    ("c7_select_on_approve_without_tables", "decide", put(CARD0 + ["select"], {"max": 1}), [("E-C7", "sections[0].cards[0].select")], False),
    ("k2_select_on_confirm", "confirm", put(["sections", 0, "cards", 0, "select"], {"max": 1}), [("E-K2", "sections[0].cards[0].select")], False),
    ("f3_select_max_missing", "pick", put(["sections", 0, "cards", 0, "select"], {"min": 1}), [("E-F3", "sections[0].cards[0].select.max")], False),
    ("f3_select_max_true", "pick", put(["sections", 0, "cards", 0, "select", "max"], True), [("E-F3", "sections[0].cards[0].select.max")], False),
    ("f2_select_unknown_item", "pick", put(["sections", 0, "cards", 0, "select", "count"], 2), [("E-F2", "sections[0].cards[0].select.count")], False),
    ("c6_select_min_over_max", "pick", put(["sections", 0, "cards", 0, "select", "min"], 3), [("E-C6", "sections[0].cards[0].select")], False),
    ("c6_select_recommend_over_max", "pick", put(["sections", 0, "cards", 0, "select", "max"], 1),
     [("E-C6", "sections[0].cards[0].select.recommend")], False),
    ("c6_select_min_over_rows", "pick", put(["sections", 0, "cards", 0, "select"], {"min": 7, "max": 7}), [("E-C6", "sections[0].cards[0].select")], False),
    ("i1_select_recommend_undefined", "pick", put(["sections", 0, "cards", 0, "select", "recommend"], ["候補2", "候補9"]),
     [("E-I1", "sections[0].cards[0].select.recommend[1]")], False),
    ("a1_pick_row_choice_not_pick", "pick",
     both(put(["status"], "answered"), put(["answers"], {"pick_tools--2": {"choice": "yes", "note": "", "at": "2026-10-23T09:00:00Z"}})),
     [("E-A1", "answers.pick_tools--2.choice")], False),
    ("a1_pick_rows_over_max", "pick",
     both(put(["status"], "answered"), put(["answers"], {"pick_tools--%d" % n: {"choice": "pick", "note": "", "at": "2026-10-23T09:00:00Z"} for n in (1, 2, 3)})),
     [("E-A1", "answers")], False),
    ("a1_pick_row_undefined", "pick",
     both(put(["status"], "answered"), put(["answers"], {"pick_tools--9": {"choice": "pick", "note": "", "at": "2026-10-23T09:00:00Z"}})),
     [("E-A1", "answers.pick_tools--9")], False),
    # 番号の列の値は文字列
    ("f3_number_cell_number", "pick", put(["sections", 2, "rows", 0, "no"], 1), [("E-F3", "sections[2].rows[0].no")], False),
    # 一覧から選ぶ問いを承認・判断ボードに置く（選び方の tables で選ぶ表を名指す）
    ("k2_select_on_review", "review", append(["sections"], dict(CONFIRM_SEC, cards=[dict(CONFIRM_CARD, select={"max": 1})])),
     [("E-K2", "sections[2].cards[0].select")], False),
    ("c7_tables_empty", "decide", both(with_pick, put(PICK_CARD + ["select", "tables"], [])),
     # 名指しが空なので表は名指されず、承認の番号の列として止まる（名指しの両端を指す2件）
     [("E-C7", "sections[0].cards[3].select.tables"), ("E-K2", "sections[1].columns[0]")], False),
    ("c7_table_named_twice_in_one_card", "decide", both(with_pick, put(PICK_CARD + ["select", "tables"], ["tools", "tools"])),
     [("E-C7", "sections[0].cards[3].select.tables[1]")], False),
    ("f3_tables_not_array", "decide", both(with_pick, put(PICK_CARD + ["select", "tables"], "tools")),
     [("E-F3", "sections[0].cards[3].select.tables"), ("E-K2", "sections[1].columns[0]")], False),
    ("c7_unknown_table", "decide", both(with_pick, put(PICK_CARD + ["select", "tables"], ["tools", "nope"])),
     [("E-C7", "sections[0].cards[3].select.tables[1]")], False),
    ("c7_table_without_number_column", "decide",
     both(with_pick, put(PICK_CARD + ["select", "tables"], ["tools", "plain"]),
          lambda d: d["sections"].insert(2, dict(TABLE_SEC, key="plain"))),
     [("E-C7", "sections[0].cards[3].select.tables[1]")], False),
    ("c7_two_cards_name_one_table", "decide",
     both(with_pick, append(["sections", 0, "cards"], select_card("pick_again", ["tools"])),
          # 全体の承認のカードは無いので、足したカードの順はどこでもよい
          lambda d: None),
     [("E-C7", "sections[0].cards[4].select.tables[0]")], False),
    ("k3_select_table_not_right_after_its_section", "decide",
     both(with_pick, lambda d: d["sections"].insert(1, TABLE_SEC)),
     [("E-K3", "sections[2]")], False),
    ("k3_select_tables_out_of_card_order", "decide",
     both(with_pick, append(["sections", 0, "cards"], select_card("pick_more", ["more"])),
          lambda d: d["sections"].insert(1, select_table("more", ["候補7"]))),
     [("E-K3", "sections[2]")], False),
    ("i1_select_number_not_candidate", "decide", both(with_pick, put(["sections", 1, "rows", 0, "no"], "A1")),
     [("E-I1", "sections[1].rows[0].no")], False),
    ("i1_select_number_missing_on_approve", "decide", both(with_pick, drop(["sections", 1, "rows", 0, "no"])),
     [("E-I1", "sections[1].rows[0].no")], False),
    ("i1_select_number_missing_on_board", "board", drop(["sections", 2, "rows", 0, "no"]), [("E-I1", "sections[2].rows[0].no")], False),
    ("i1_select_recommend_not_in_its_tables", "decide", both(with_two_picks, put(PICK_CARD + ["select", "recommend"], ["候補4"])),
     [("E-I1", "sections[0].cards[3].select.recommend[0]")], False),
    ("i2_candidate_numbers_overlap_across_pairs", "decide", both(with_two_picks, put(["sections", 3, "rows", 0, "no"], "候補1")),
     [("E-I2", "sections[3].rows[0].no")], False),
    ("c6_select_min_over_its_rows", "decide", both(with_pick, put(PICK_CARD + ["select"], {"max": 4, "min": 4, "tables": ["tools"]})),
     [("E-C6", "sections[0].cards[3].select")], False),
    ("s3_table_key_form", "decide", append(["sections"], dict(TABLE_SEC, key="Bad Key")), [("E-S3", "sections[1].key")], False),
    ("s3_table_key_duplicate", "decide",
     both(append(["sections"], dict(TABLE_SEC, key="same")), append(["sections"], dict(TABLE_SEC, key="same"))),
     [("E-S3", "sections[2].key")], False),
    ("c1_card_key_is_a_row_answer_key", "decide", both(with_pick, put(CARD0 + ["key"], "pick_tool--2")),
     [("E-C1", "sections[0].cards[0].key")], False),
    ("a1_rows_over_max_per_pair", "decide",
     both(with_two_picks, put(["status"], "answered"),
          put(["answers"], {"pick_tool--1": {"choice": "pick", "note": "", "at": "2026-10-24T09:00:00Z"},
                            "pick_tool--2": {"choice": "pick", "note": "", "at": "2026-10-24T09:00:00Z"}})),
     [("E-A1", "answers")], False),
    # 束の group の中の選ぶ表（同じ group の選び方のカードだけが名指せる・key は必須・名指されていない表は置けない）
    ("c7_table_of_another_group", "bundle", put(GROUP1 + ["cards", 0, "select"], {"max": 1, "tables": ["pdf_fonts"]}),
     [("E-C7", "sections[0].groups[1].cards[0].select.tables[0]")], False),
    ("k2_group_table_not_named", "bundle", put(GROUP1 + ["tables"], [dict(TABLE_SEC, key="extra")]),
     [("E-K2", "sections[0].groups[1].tables[0]")], False),
    ("s1_group_table_not_a_table", "bundle", put(GROUP1 + ["tables"], [CONFIRM_SEC]), [("E-S1", "sections[0].groups[1].tables[0].type")], False),
    ("f3_group_table_without_key", "bundle", put(GROUP1 + ["tables"], [TABLE_SEC]), [("E-F3", "sections[0].groups[1].tables[0].key")], False),
    ("f3_group_tables_not_array", "bundle", put(GROUP1 + ["tables"], {}), [("E-F3", "sections[0].groups[1].tables")], False),
    ("i1_group_select_number_missing", "bundle", drop(GROUP0 + ["tables", 0, "rows", 0, "no"]),
     [("E-I1", "sections[0].groups[0].tables[0].rows[0].no")], False),
    ("i2_group_numbers_overlap", "bundle",
     both(put(GROUP1 + ["cards", 0, "select"], {"max": 1, "tables": ["more_fonts"]}),
          put(GROUP1 + ["tables"], [select_table("more_fonts", ["候補1"])])),
     [("E-I2", "sections[0].groups[1].tables[0].rows[0].no")], False),
    ("k3_group_tables_out_of_card_order", "bundle",
     both(append(GROUP0 + ["cards"], select_card("pdf_other", ["other"])),
          lambda d: at(d, GROUP0 + ["tables"]).insert(0, select_table("other", ["候補7"]))),
     [("E-K3", "sections[0].groups[0].tables[1]")], False),
    ("i3_group_listed_numbers", "bundle", put(GROUP0 + ["cards", 1, "blocks", 0, "points", 0], "候補1・2・3 を比べる"),
     [("E-I3", "sections[0].groups[0].cards[1].blocks[0].points[0]")], False),
    # 実装SO の指摘から: 束の group の表の識別子は group の送り元で見る。名指しの誤りのある節は並びを見ない。
    # 番号を読めない行（型の誤り）で、推奨の行と行の数を重ねて止めない。行の答えの key の重なりは選ぶ数の誤りに隠れない
    ("l1_group_table_ref_needs_group_repo_url", "bundle", drop(GROUP0 + ["source", "repo_url"]),
     [("E-L1", "sections[0].groups[0].tables[0].rows[1].refs[0]"), ("E-L1", "sections[0].groups[0].tables[0].rows[2].refs[0]")], False),
    ("h2_broken_group_source_is_only_h2", "bundle", put(GROUP0 + ["source", "repo_url"], "not a url"),
     [("E-H2", "sections[0].groups[0].source.repo_url")], False),
    ("c7_does_not_shift_another_pairs_order", "decide",
     both(with_pick, append(["sections", 0, "cards"], select_card("pick_more", ["more"])),
          lambda d: d["sections"].insert(2, select_table("more", ["候補7"])),
          put(PICK_CARD + ["select", "tables"], ["tools", "nope"])),
     [("E-C7", "sections[0].cards[3].select.tables[1]")], False),
    ("c7_does_not_shift_another_pairs_order_in_a_group", "bundle",
     both(append(GROUP0 + ["cards"], select_card("pdf_other", ["other"])),
          append(GROUP0 + ["tables"], select_table("other", ["候補7"])),
          put(GROUP0 + ["cards", 1, "select", "tables"], ["pdf_fonts", "nope"])),
     [("E-C7", "sections[0].groups[0].cards[1].select.tables[1]")], False),
    ("f3_number_type_is_not_a_missing_row", "decide",
     both(with_pick, put(PICK_CARD + ["select"], {"max": 3, "min": 3, "tables": ["tools"], "recommend": ["候補1"]}),
          put(["sections", 1, "rows", 0, "no"], 1)),
     [("E-F3", "sections[1].rows[0].no")], False),
    ("c1_row_key_is_not_hidden_by_a_bad_max", "decide",
     both(with_pick, put(CARD0 + ["key"], "pick_tool--2"), put(PICK_CARD + ["select", "max"], 0)),
     [("E-F3", "sections[0].cards[3].select.max"), ("E-C1", "sections[0].cards[0].key")], False),
    # 名指しの誤りは、名指しに頼らない誤りを隠さない（2件とも出る）
    ("c7_and_c6_on_one_card", "decide",
     both(with_pick, put(PICK_CARD + ["select"], {"max": 1, "min": 2, "tables": ["tools", "nope"]})),
     [("E-C7", "sections[0].cards[3].select.tables[1]"), ("E-C6", "sections[0].cards[3].select")], False),
    ("c7_and_another_pairs_recommend", "decide",
     both(with_two_picks, put(PICK_CARD + ["select", "tables"], ["tools", "nope"]),
          put(["sections", 2, "cards", 0, "select", "recommend"], ["候補9"])),
     [("E-C7", "sections[0].cards[3].select.tables[1]"), ("E-I1", "sections[2].cards[0].select.recommend[0]")], False),
    # 独立した誤り2つは2件とも出る
    ("two_independent_errors", "decide", both(put(["title"], ""), put(CARD0 + ["recommend"], "ok")),
     [("E-C3", "sections[0].cards[0].recommend"), ("E-H1", "title")], False),
    # 問いのカードの書き方（E-Q1〜E-Q3）。どれも表記の規則
    ("q1_title_not_a_question", "decide", put(CARD0 + ["title"], "再試行の上限を決める"), [("E-Q1", "sections[0].cards[0].title")], False),
    ("q1_title_only_parens", "decide", put(CARD0 + ["title"], "（前の Q1）"), [("E-Q1", "sections[0].cards[0].title")], False),
    ("q1_approval_card_title", "approve", put(["sections", 0, "cards", 3, "title"], "この plan で実装に進む"),
     [("E-Q1", "sections[0].cards[3].title")], False),
    ("q1_bundle_card_title", "bundle", put(GROUP1 + ["cards", 0, "title"], "トークンを先に消す"),
     [("E-Q1", "sections[0].groups[1].cards[0].title")], False),
    ("q2_label_recommend_as_is", "decide", put(CARD0 + ["options", 0, "label"], "推奨どおり"),
     [("E-Q2", "sections[0].cards[0].options[0].label")], False),
    ("q2_label_starts_with_recommend", "decide", put(CARD0 + ["options", 0, "label"], "推奨の案で進める"),
     [("E-Q2", "sections[0].cards[0].options[0].label")], False),
    ("q2_label_only_parens", "decide", put(CARD0 + ["options", 0, "label"], "（推奨）"),
     [("E-Q2", "sections[0].cards[0].options[0].label")], False),
    ("q2_label_unpaired_paren", "decide", put(CARD0 + ["options", 0, "label"], "推奨（どおり"),
     [("E-Q2", "sections[0].cards[0].options[0].label")], False),
    ("q2_confirm_label", "confirm", put(["sections", 0, "cards", 0, "options", 0, "label"], "推奨どおり"),
     [("E-Q2", "sections[0].cards[0].options[0].label")], False),
    ("q3_blocks_missing", "decide", drop(CARD0 + ["blocks"]), [("E-Q3", "sections[0].cards[0]")], False),
    ("q3_first_title", "decide", put(CARD0 + ["blocks", 0, "title"], "前提"), [("E-Q3", "sections[0].cards[0].blocks[0].title")], False),
    ("q3_second_title", "decide", put(CARD0 + ["blocks", 1, "title"], "中身"), [("E-Q3", "sections[0].cards[0].blocks[1].title")], False),
    ("q3_both_titles", "decide", both(put(CARD0 + ["blocks", 0, "title"], "前提"), put(CARD0 + ["blocks", 1, "title"], "中身")),
     [("E-Q3", "sections[0].cards[0].blocks[0].title"), ("E-Q3", "sections[0].cards[0].blocks[1].title")], False),
    ("q3_only_one_block", "decide", lambda d: at(d, CARD0 + ["blocks"]).pop(), [("E-Q3", "sections[0].cards[0].blocks")], False),
    ("q3_alternatives_fourth", "decide", lambda d: at(d, CARD1 + ["blocks"]).insert(2, {"title": "前提", "points": ["前提の文"]}),
     [("E-Q3", "sections[0].cards[1].blocks[3].title")], False),
    ("q3_points", "decide", put(CARD0 + ["points"], ["要点"]), [("E-Q3", "sections[0].cards[0].points")], False),
    ("q3_pick_card", "pick", drop(["sections", 0, "cards", 0, "blocks"]), [("E-Q3", "sections[0].cards[0]")], False),
    ("q3_review_card", "review", append(["sections"], dict(CONFIRM_SEC, cards=[dict(CONFIRM_CARD, blocks=[{"title": "やること", "points": ["中身"]}])])),
     [("E-Q3", "sections[2].cards[0].blocks"), ("E-Q3", "sections[2].cards[0].blocks[0].title")], False),
    # 抑止は親の値に頼る判定だけを省く（重ねない）。親と関係の無い誤りは隠さない（2件とも出る）
    ("q1_empty_title_is_only_c5", "decide", put(CARD0 + ["title"], " "), [("E-C5", "sections[0].cards[0].title")], False),
    ("q2_empty_label_is_only_c5", "decide", put(CARD0 + ["options", 0, "label"], ""), [("E-C5", "sections[0].cards[0].options[0].label")], False),
    ("q3_blocks_not_array_is_only_f3", "decide", put(CARD0 + ["blocks"], "塊"), [("E-F3", "sections[0].cards[0].blocks")], False),
    ("q_empty_title_and_recommend_label", "decide",
     both(put(CARD0 + ["title"], ""), put(CARD0 + ["options", 0, "label"], "推奨どおり")),
     [("E-C5", "sections[0].cards[0].title"), ("E-Q2", "sections[0].cards[0].options[0].label")], False),
    ("q_unknown_kind_and_recommend_label", "decide",
     both(put(["kind"], "decide"), put(CARD0 + ["options", 0, "label"], "推奨どおり")),
     [("E-H3", "kind"), ("E-Q2", "sections[0].cards[0].options[0].label")], False),
    ("q3_broken_fourth_title_and_wrong_first_title", "decide",
     both(lambda d: at(d, CARD1 + ["blocks"]).append({"title": 4, "points": ["4つ目"]}), put(CARD1 + ["blocks", 0, "title"], "前提")),
     [("E-F3", "sections[0].cards[1].blocks[3].title"), ("E-Q3", "sections[0].cards[1].blocks[0].title")], False),
    # タブ（#558）。E-N1 タブの定義
    ("n1_one_tab", "board", both(board_tabs, put(["tabs"], [BOARD_TABS[0]]),
                                 lambda d: [sec.__setitem__("tab", "now") for sec in d["sections"]]),
     [("E-N1", "tabs")], False),
    ("n1_key_with_hyphen", "board", both(board_tabs, put(["tabs", 0, "key"], "now-1"),
                                         lambda d: [sec.__setitem__("tab", "now-1") for sec in d["sections"][:3]]),
     [("E-N1", "tabs[0].key")], False),
    ("n1_key_upper", "board", both(board_tabs, put(["tabs", 0, "key"], "Now"),
                                   lambda d: [sec.__setitem__("tab", "Now") for sec in d["sections"][:3]]),
     [("E-N1", "tabs[0].key")], False),
    ("n1_key_too_long", "board", both(board_tabs, put(["tabs", 0, "key"], "n" * 21),
                                      lambda d: [sec.__setitem__("tab", "n" * 21) for sec in d["sections"][:3]]),
     [("E-N1", "tabs[0].key")], False),
    ("n1_key_duplicate", "board", both(board_tabs, put(["tabs", 1, "key"], "now"), put(["sections", 3, "tab"], "now")),
     [("E-N1", "tabs[1].key")], False),
    ("n1_label_empty", "board", both(board_tabs, put(["tabs", 0, "label"], "")), [("E-N1", "tabs[0].label")], False),
    ("n1_row_blank", "board", both(board_tabs, put(["tabs", 0, "row"], " ")), [("E-N1", "tabs[0].row")], False),
    ("f3_tabs_object", "board", both(board_tabs, put(["tabs"], {})), [("E-F3", "tabs")], False),
    ("f2_tab_unknown_field", "board", both(board_tabs, put(["tabs", 0, "name"], "x")), [("E-F2", "tabs[0].name")], False),
    ("f3_tab_missing_label", "board", both(board_tabs, drop(["tabs", 0, "label"])), [("E-F3", "tabs[0].label")], False),
    ("f3_section_tab_number", "board", both(board_tabs, put(["sections", 3, "tab"], 3)),
     [("E-F3", "sections[3].tab"), ("E-N3", "tabs[1]")], False),
    ("f2_group_table_tab", "bundle", put(GROUP0 + ["tables", 0, "tab"], "x"), [("E-F2", "sections[0].groups[0].tables[0].tab")], False),
    # E-N2 段
    ("n2_row_mixed", "board", both(board_tabs, drop(["tabs", 1, "row"])), [("E-N2", "tabs[1].row")], False),
    ("n2_row_apart", "board", both(board_tabs, put(["tabs", 2, "row"], "判断")), [("E-N2", "tabs[2].row")], False),
    ("n2_seven_in_a_row", "table", many_tabs(7, "段"), [("E-N2", "tabs[6].row")], False),
    ("n2_seven_without_rows", "table", many_tabs(7), [("E-N2", "tabs")], False),
    # E-N3 タブと中身の対応（データの側）
    ("n3_section_without_tab", "board", both(board_tabs, drop(["sections", 4, "tab"])),
     [("E-N3", "sections[4]"), ("E-N3", "tabs[2]")], False),
    ("n3_tab_not_defined", "board", both(board_tabs, put(["sections", 4, "tab"], "other")),
     [("E-N3", "sections[4].tab"), ("E-N3", "tabs[2]")], False),
    ("n3_tab_without_tabs", "decide", put(["sections", 0, "tab"], "ask"), [("E-N3", "sections[0].tab")], False),
    ("n3_sections_apart", "board", both(board_tabs, put(["sections", 4, "tab"], "now"), lambda d: d["tabs"].pop()),
     [("E-N3", "sections[4].tab")], False),
    ("n3_order_differs", "board", both(board_tabs, put(["sections", 3, "tab"], "values"), put(["sections", 4, "tab"], "done")),
     [("E-N3", "sections[4].tab")], False),
    ("n3_select_table_in_another_tab", "board", both(board_tabs, put(["sections", 2, "tab"], "done")),
     [("E-N3", "sections[2].tab")], False),
    ("n3_body_panels_need_body", "grasp", map_tabs, [("E-N3", "tabs[0]"), ("E-N3", "tabs[1]")], True),
    # E-N3 本文の側と、E-N4 本文の id
    ("n3_body_panel_is_p", "grasp", map_tabs, [("E-N3", "--body")],
     MAP_BODY.replace('<div class="hp-tabpanel" id="notes"><p>閉じ忘れた段落<p id="memo">2つ目</div>',
                      '<p class="hp-tabpanel" id="notes">段落</p>')),
    ("n3_body_panel_without_tabs", "grasp", lambda d: None, [("E-N3", "--body")], MAP_BODY),
    ("n4_body_id_starts_with_hp", "grasp", map_tabs, [("E-N4", "--body")], MAP_BODY.replace('id="memo"', 'id="hp-tab-flow"')),
    ("n4_body_id_is_a_tab_key", "grasp", map_tabs, [("E-N4", "--body")], MAP_BODY.replace('id="memo"', 'id="flow"')),
    ("n4_body_id_twice", "grasp", map_tabs, [("E-N4", "--body")], MAP_BODY.replace("<br>", '<br id="memo">')),
    # タブの無いページの本文でも hp- の頭は止める（ページの JS が操作する hp-store などと取り違えるため）。
    # 同じ id を2回書いても1件にまとめる
    ("n4_body_id_starts_with_hp_without_tabs", "grasp", lambda d: None, [("E-N4", "--body")],
     example_body("grasp-body.html").replace('<ol class="grasp-flow">', '<ol class="grasp-flow" id="hp-store">', 1)),
    ("n4_body_id_starts_with_hp_twice_without_tabs", "grasp", lambda d: None, [("E-N4", "--body")],
     example_body("grasp-body.html") + '<p id="hp-store">1つ目</p><p id="hp-store">2つ目</p>'),
    # 同じ属性が2回ある要素でも、ブラウザは id を使うので止める（Copilot の指摘）。同じ属性の2回も、タブの無いページで止める（#711）
    ("n4_body_id_starts_with_hp_with_twice_attr_without_tabs", "grasp", lambda d: None, [("E-N3", "--body"), ("E-N4", "--body")],
     example_body("grasp-body.html") + '<p id="hp-store" class="a" class="b">x</p>'),
    # E-K2 タブを置けない種別・束の部品はタブごとに1つまで
    ("k2_tabs_on_confirm", "confirm", put(["tabs"], copy.deepcopy(BOARD_TABS)), [("E-K2", "tabs")], False),
    ("k2_tabs_on_pick", "pick", put(["tabs"], copy.deepcopy(BOARD_TABS)), [("E-K2", "tabs")], False),
    ("k2_tabs_on_review", "review", put(["tabs"], copy.deepcopy(BOARD_TABS)), [("E-K2", "tabs")], False),
    ("k2_two_bundles_in_one_tab", "bundle", both(bundle_tabs, put(["sections", 1, "tab"], "pdf")),
     [("E-K2", "sections[1]"), ("E-N3", "tabs[1]")], False),
    ("k1_bundle_without_tabs_still_one_part", "bundle", both(bundle_tabs, drop(["tabs"]), drop(["sections", 0, "tab"]),
                                                            drop(["sections", 1, "tab"])),
     [("E-K2", "sections[1]")], False),
    # E-U1 状況の部品の中身（#668）
    ("u1_status_state_unknown", "table", both(with_status, put(STATUS_ROW0 + ["state"], "blocked")), [("E-U1", "sections[0].rows[0].state")], False),
    ("u1_status_field_missing", "table", both(with_status, drop(STATUS_ROW0 + ["need"])), [("E-U1", "sections[0].rows[0].need")], False),
    ("u1_status_field_of_other_state", "table", both(with_status, put(["sections", 0, "rows", 1, "since"], "2026-11-18")),
     [("E-U1", "sections[0].rows[1].since")], False),
    ("u1_status_text_blank", "table", both(with_status, put(STATUS_ROW0 + ["what"], "  ")), [("E-U1", "sections[0].rows[0].what")], False),
    ("u1_status_text_object_blank", "table", both(with_status, put(STATUS_ROW0 + ["need"], {"text": " "})),
     [("E-U1", "sections[0].rows[0].need.text")], False),
    ("u1_status_who_pane", "table", both(with_status, put(STATUS_ROW0 + ["who"], "子（%5）")), [("E-U1", "sections[0].rows[0].who")], False),
    ("u1_status_who_pane_in_object", "table", both(with_status, put(STATUS_ROW0 + ["who"], {"text": "%12 の子"})),
     [("E-U1", "sections[0].rows[0].who")], False),
    ("u1_status_date_form", "table", both(with_status, put(STATUS_ROW0 + ["since"], "11-17")), [("E-U1", "sections[0].rows[0].since")], False),
    ("u1_status_date_unreal", "table", both(with_status, put(["sections", 0, "rows", 3, "ended"], "2026-02-30")),
     [("E-U1", "sections[0].rows[3].ended")], False),
    # 状況の部品の形の誤りは、共通の規則で止める
    ("f3_status_rows_not_array", "table", both(with_status, put(["sections", 0, "rows"], "x")), [("E-F3", "sections[0].rows")], False),
    ("f3_status_state_missing", "table", both(with_status, drop(STATUS_ROW0 + ["state"])), [("E-F3", "sections[0].rows[0].state")], False),
    ("f3_status_date_not_string", "table", both(with_status, put(STATUS_ROW0 + ["since"], 20261117)), [("E-F3", "sections[0].rows[0].since")], False),
    ("f2_status_title", "table", both(with_status, put(["sections", 0, "title"], "状況")), [("E-F2", "sections[0].title")], False),
    ("t1_status_evidence", "table", both(with_status, put(["sections", 0, "rows", 1, "what", "evidence"], "maybe")),
     [("E-T1", "sections[0].rows[1].what.evidence")], False),
    ("l1_status_refs", "table", both(with_status, put(STATUS_ROW0 + ["refs"], ["abc"])), [("E-L1", "sections[0].rows[0].refs[0]")], False),
    # E-U2 見取り図の中での状況の部品の置き場（#668）
    ("u2_status_twice", "table", both(with_status, append(["sections"], {"type": "status", "rows": []})), [("E-U2", "sections[2]")], False),
    # タブのあるページで2つ目を状況のタブに置いても、E-U2 の「1つにする」だけ（同じタブ・離れた部品の誤りを重ねない）
    ("u2_status_twice_on_tabs", "table", both(with_status_tabs, append(["sections"], {"type": "status", "tab": "now", "rows": []})),
     [("E-U2", "sections[2]")], False),
    # 状況の部品の tab が文字列でなくても、並びの判定で落ちない（実装SO の指摘）。中身の無くなったタブの E-N3 は、
    # 表の部品の tab が文字列でないときと同じ、いまの振る舞いである
    ("f3_status_tab_not_string", "table", both(with_status_tabs, put(["sections", 0, "tab"], [])),
     [("E-F3", "sections[0].tab"), ("E-N3", "tabs[0]")], False),
    ("f3_status_tab_object", "table", both(with_status_tabs, put(["sections", 0, "tab"], {})),
     [("E-F3", "sections[0].tab"), ("E-N3", "tabs[0]")], False),
    ("u2_status_not_first", "table", both(with_status, lambda d: d["sections"].reverse()), [("E-U2", "sections[1]")], False),
    ("u2_status_not_first_tab", "table", both(with_status_tabs, lambda d: d["tabs"].reverse()), [("E-U2", "sections[0].tab")], False),
    ("u2_status_tab_shared", "table", both(with_status_tabs, lambda d: d["sections"].insert(1, dict(copy.deepcopy(TABLE_SEC), tab="now"))),
     [("E-U2", "sections[1].tab")], False),
    # 見取り図でない種別には置けない（いまの種別の検査で止める）
    ("k2_status_on_board", "board", lambda d: d["sections"].append({"type": "status", "rows": []}),
     [("E-K2", "sections[%d]" % len(example("board")["sections"]))], False),
]


class ExamplesPass(unittest.TestCase):
    def test_examples_have_no_errors(self):
        for name, has_body in (("decide", False), ("bundle", False), ("review", False), ("grasp", True), ("table", False),
                               ("confirm", False), ("pick", False), ("board", False), ("approve", False), ("board-tabs", False)):
            with self.subTest(example=name):
                self.assertEqual(build.validate(example(name), has_body=has_body), [])
        # 本文のタブの見本は、本文の文字列を渡して見る（本文のパネルがタブの中身になる）
        self.assertEqual(build.validate(example("map-tabs"), body=example_body("map-tabs-body.html")), [])
        # 状況のタブの見本（#668）。状況のタブ → 本文の概要のタブ → 題材の表のタブ
        self.assertEqual(build.validate(example("map-status"), body=example_body("map-status-body.html")), [])

    def test_every_kind_has_an_example(self):
        kinds = {example(n)["kind"] for n in ("decide", "bundle", "review", "grasp", "table", "confirm", "pick", "board", "approve")}
        self.assertEqual(kinds, set(build.PAGE_KINDS))

    def test_body_is_allowed_only_in_body_kinds(self):
        # 本文を置ける種別は、部品の上に本文があっても読む順を壊さないもの（承認・見取り図・束・レビュー）
        for name in ("decide", "table", "bundle", "review"):
            with self.subTest(example=name):
                self.assertIn(example(name)["kind"], build.BODY_KINDS)
                self.assertEqual(build.validate(example(name), has_body=True), [])

    def test_number_column_cells_may_be_omitted(self):
        # 番号の列は、行の key を省いてよい唯一の列である（ほかの列の key が足りなければ E-F3）
        d = example("table")
        d["sections"][0]["columns"][0]["type"] = "no"
        for row in d["sections"][0]["rows"]:
            del row["no"]
        self.assertEqual(build.validate(d), [])

    def test_purpose_message_says_it_was_replaced(self):
        d = example("decide")
        d["purpose"] = "decide"
        msgs = [m for code, path, m in build.validate(d) if path == "purpose"]
        self.assertEqual(len(msgs), 1)
        self.assertIn("kind に置き換えた", msgs[0])

    def test_data_purpose_attribute_is_derived_from_kind(self):
        for name, purpose in (("decide", "decide"), ("pick", "decide"), ("confirm", "decide"), ("bundle", "decide"),
                              ("table", "grasp"), ("review", "review")):
            with self.subTest(example=name):
                self.assertIn('data-purpose="%s"' % purpose, render_page(name))

    def test_card_without_reason_is_allowed(self):
        # 根拠（reason）は任意。書いたのに空なら E-C4（BROKEN の c4_reason_empty）
        d = example("decide")
        del d["sections"][0]["cards"][0]["reason"]
        self.assertEqual(build.validate(d), [])

    def test_answered_with_null_choice_is_allowed(self):
        d = example("decide")
        d["status"] = "answered"
        d["answers"] = {"retry_policy": {"choice": None, "note": "まだ決めない", "at": "2026-10-19T09:00:00Z"},
                        "rollout": {"choice": "stage", "note": "", "at": "2026-10-19T09:01:00Z"}}
        self.assertEqual(build.validate(d), [])


class BrokenData(unittest.TestCase):
    """見本を1か所だけ壊したデータ。出た誤りが期待した規則と場所の1件だけであることを見る。"""


def _make_broken_test(base, mutate, expected, has_body):
    def test(self):
        d = copy.deepcopy(example(base))
        mutate(d)
        body = has_body if isinstance(has_body, str) else None
        got = sorted((code, path) for code, path, _ in build.validate(d, has_body=bool(has_body), body=body))
        self.assertEqual(got, sorted(expected))
    return test


for _name, _base, _mutate, _expected, _has_body in BROKEN:
    setattr(BrokenData, "test_" + _name, _make_broken_test(_base, _mutate, _expected, _has_body))


class EveryRuleIsCovered(unittest.TestCase):
    def test_every_rule_has_a_broken_case(self):
        rules = {"E-F1", "E-F2", "E-F3", "E-H1", "E-H2", "E-H3", "E-P2", "E-C1", "E-C2", "E-C3", "E-C4",
                 "E-C5", "E-C6", "E-T1", "E-S1", "E-S2", "E-S3", "E-L1", "E-A1", "E-A2", "E-K1", "E-K2", "E-K3", "E-I1", "E-I2",
                 "E-I3", "E-Q1", "E-Q2", "E-Q3", "E-C7", "E-N1", "E-N2", "E-N3", "E-N4", "E-U1", "E-U2"}
        covered = {code for _, _, _, expected, _ in BROKEN for code, _ in expected}
        self.assertEqual(rules - covered, set())


class StatusCheck(unittest.TestCase):
    """見取り図の状況の部品（#668）の検証。正しい形が通ることと、同じ原因の誤りを重ねないこと。
    1か所を壊したときの誤りは BROKEN の u1_・u2_・k2_status_ などにある。"""

    def errors(self, mutate, body=None):
        d = copy.deepcopy(example("table"))
        mutate(d)
        return sorted((code, path) for code, path, _ in build.validate(d, body=body))

    def test_correct_forms_pass(self):
        body = '<section class="hp-tabpanel" id="about"><section><h2>前の版からの変化</h2><p>本文</p></section></section>'

        def body_tab(d):
            with_status_tabs(d)
            d["tabs"].insert(1, {"key": "about", "label": "概要"})

        cases = [
            ("タブの無い見取り図", with_status, None),
            ("タブのある見取り図（状況のタブを先頭に）", with_status_tabs, None),
            ("どの状態も0件", both(with_status, put(["sections", 0, "rows"], [])), None),
            ("状況だけの見取り図", lambda d: d.update(sections=[{"type": "status", "rows": copy.deepcopy(STATUS_ROWS)}]), None),
            ("状況のタブ → 本文のタブ → データのタブ", body_tab, body),
            ("タブの無い見取り図に本文", with_status, '<section><h2>前の版からの変化</h2></section>'),
            ("refs は1つの文字列でも空の配列でもよい", both(with_status, put(STATUS_ROW0 + ["refs"], "#212")), None),
        ]
        for name, mutate, b in cases:
            with self.subTest(case=name):
                self.assertEqual(self.errors(mutate, b), [])

    def test_body_panel_on_the_status_tab_is_one_error(self):
        # 本文に状況のタブと同じパネルを書いたら、いまの E-N3（本文とデータの両方があるタブ）だけを出す
        body = '<section class="hp-tabpanel" id="now"><p>手書きの状況</p></section>'
        self.assertEqual(self.errors(with_status_tabs, body), [("E-N3", "tabs[0]")])

    def test_status_tab_must_be_first_even_with_body_tabs(self):
        # 状況のタブが本文のタブのあとにあると E-U2 だけ（並びの E-N3 は重ねない）
        body = '<section class="hp-tabpanel" id="about"><p>本文</p></section>'

        def late(d):
            with_status_tabs(d)
            d["tabs"].insert(0, {"key": "about", "label": "概要"})
        self.assertEqual(self.errors(late, body), [("E-U2", "sections[0].tab")])

    def test_other_kinds_list_status_in_unknown_type_message(self):
        # 知らない type の理由の文は、受け付ける type の一覧を並べる。status が加わったのは受け入れた違いである（plan の DJ-12）
        d = example("decide")
        d["sections"][0]["type"] = "cards"
        msgs = [m for code, path, m in build.validate(d) if code == "E-S1"]
        self.assertEqual(len(msgs), 1)
        self.assertIn("status", msgs[0])

    def test_map_k2_message_lists_status(self):
        # 見取り図に置けない部品の理由の文は、置ける部品の一覧に status が加わった。受け入れた違い（plan の DJ-12）
        d = example("table")
        d["sections"].append({"type": "findings", "title": "指摘", "items": [{"text": "x", "severity": "low", "adopted": "adopted", "reason": "y"}]})
        msgs = [m for code, path, m in build.validate(d) if code == "E-K2"]
        self.assertEqual(len(msgs), 1)
        self.assertIn("table・status", msgs[0])

    def test_states_and_fields_are_closed(self):
        self.assertEqual(build.STATUS_STATES, ("waiting", "running", "trigger", "done"))
        self.assertEqual(set(build.STATUS_FIELDS), set(build.STATUS_STATES))
        for fields in build.STATUS_FIELDS.values():
            self.assertEqual(fields[:2], ("refs", "what"))


class StatusRender(unittest.TestCase):
    """見取り図の状況の部品（#668）の描画。状態ごとの表・件数・0件・完了の日数・置く位置・埋め込むもの。"""

    NOW = "2026-11-18T03:00:00+00:00"  # JST では 2026-11-18 12:00。完了は 11-17 と 11-18 に終わった行が残る

    def titles(self, f):
        return re.findall(r'<h3 class="hp-state-title">([^<]*)</h3>', f)

    def test_four_tables_with_counts(self):
        f = render_page("table", with_status, now=self.NOW)
        self.assertEqual(self.titles(f), ["指示待ち（1件）", "実行中（1件）", "トリガー待ち（1件）", "完了（直近2日・1件）"])
        for state in build.STATUS_STATES:
            self.assertIn('class="hp-state hp-state-%s"' % state, f)
        # 列は状態ごとに決まっている（指示待ちの表の見出し）
        def part(a, b):
            return f[f.index('class="hp-state hp-state-%s"' % a):f.index('class="hp-state hp-state-%s"' % b)]
        waiting = part("waiting", "running")
        self.assertEqual(re.findall(r"<th>([^<]*)</th>", waiting), ["作業", "中身", "何を待っているか", "持っているセッション", "いつから"])
        trigger = part("trigger", "done")
        self.assertEqual(re.findall(r"<th>([^<]*)</th>", trigger), ["作業", "中身", "何が起きたら動くか", "止めた日"])
        # 識別子はリンクになり、日付はページの年と同じなら MM-DD で出る
        self.assertIn('href="https://github.com/example-org/shop/pull/215"', f)
        self.assertIn('data-label="いつから">11-17</td>', f)

    def test_zero_rows_show_none(self):
        f = render_page("table", both(with_status, put(["sections", 0, "rows"], [])), now=self.NOW)
        self.assertEqual(self.titles(f), ["指示待ち（0件）", "実行中（0件）", "トリガー待ち（0件）", "完了（直近2日・0件）"])
        self.assertEqual(f.count('<p class="hp-state-none">なし</p>'), 4)
        # 一部だけ0件でも、ほかの状態の表は出る
        f = render_page("table", both(with_status, lambda d: d["sections"][0]["rows"].pop(1)), now=self.NOW)
        self.assertEqual(f.count('<p class="hp-state-none">なし</p>'), 1)
        self.assertIn("実行中（0件）", f)

    def test_done_rows_older_than_two_days_are_dropped(self):
        old = {"state": "done", "refs": [], "what": "古い完了", "ended": "2026-11-16"}
        future = {"state": "done", "refs": [], "what": "未来の完了", "ended": "2026-11-19"}
        today = {"state": "done", "refs": [], "what": "今日の完了", "ended": "2026-11-18"}
        f = render_page("table", both(with_status, append(["sections", 0, "rows"], old), append(["sections", 0, "rows"], today),
                                      append(["sections", 0, "rows"], future)), now=self.NOW)
        self.assertIn("完了（直近2日・2件）", f)
        self.assertNotIn("未来の完了", f)  # ページを作った日より後の日付も、直近2日に入れない
        self.assertIn("今日の完了", f)
        self.assertNotIn("古い完了", f)
        # 年の違う日付は、年を付けたまま出る
        f = render_page("table", both(with_status, put(["sections", 0, "rows", 0, "since"], "2025-12-30")), now=self.NOW)
        self.assertIn('data-label="いつから">2025-12-30</td>', f)

    def test_status_comes_before_body_and_parts(self):
        body = '<section><h2 id="b">前の版からの変化</h2></section>'
        f = render_page("table", with_status, body=body, now=self.NOW)
        self.assertLess(f.index('class="hp-sec hp-status"'), f.index('id="b"'))
        self.assertLess(f.index('id="b"'), f.index("hp-sec hp-tablesec"))

    def test_panels_follow_the_tabs_order_without_js(self):
        body = '<section class="hp-tabpanel" id="about"><p>概要</p></section>'

        def tabs(d):
            with_status_tabs(d)
            d["tabs"].insert(1, {"key": "about", "label": "概要"})
        f = render_page("table", tabs, body=body, now=self.NOW)
        self.assertEqual(re.findall(r'<section class="hp-tabpanel" id="([a-z0-9]+)"', f), ["now", "about", "items"])
        # タブの名前と同じ題（状況）は、JS が動いているあいだだけ隠す
        self.assertIn('<h2 class="hp-sec-title hp-tab-same">状況</h2>', f)

    def test_no_answer_code_and_css_only_on_status_pages(self):
        f = render_page("table", with_status, now=self.NOW)
        self.assertNotIn('id="hp-data"', f)  # 答える部品の無い見取り図に保存の JS は入らない
        self.assertEqual(dict(meta_of(f))["状態"], "随時更新")  # 状況の件数を「回答待ち N 件」に数えない
        self.assertIn(".hp-state-title", f)  # status.css は状況のあるページにだけ入る
        self.assertNotIn(".hp-state-title", render_page("table", now=self.NOW))
        # 状況のタブの外の見出しの見た目（DJ-15）も status.css にあり、状況の無いページには入らない
        self.assertIn(".hp-title { color: var(--accent); }", f)
        self.assertNotIn(".hp-title { color: var(--accent); }", render_page("table", now=self.NOW))
        # 状況の語は、答えのページの JS に渡すデータに入れない（状況の無いページの HTML を変えない）
        labels = json.loads(embedded(render_page("decide")))["labels"]
        self.assertEqual([k for k in labels if k.startswith("state.")], [])


class SelectOnAnyKind(unittest.TestCase):
    """一覧から選ぶ問いを、承認・判断ボードのページに置く（選び方の tables で選ぶ表を名指す・組をいくつも置ける）。"""

    def boxes(self, f):
        return re.findall(r'<input type="checkbox" class="hp-pick-box" id="hp-pick-([a-z0-9_-]+)"', f)

    def test_two_pairs_on_an_approve_page(self):
        f = render_page("decide", with_two_picks)
        self.assertEqual(self.boxes(f), ["pick_tool--1", "pick_tool--2", "pick_tool--3", "pick_shop--4", "pick_shop--5", "pick_shop--6"])
        self.assertIn('id="hp-select-chosen-pick_tool"', f)
        self.assertIn('id="hp-select-chosen-pick_shop"', f)
        self.assertIn("表の行を 1 つまで選ぶ", f)
        self.assertIn("表の行を 2 つまで選ぶ", f)
        picks = json.loads(html.unescape(embedded(f)))["picks"]
        self.assertEqual([(p["card"], p["max"], [r["id"] for r in p["rows"]]) for p in picks],
                         [("pick_tool", 1, ["候補1", "候補2", "候補3"]), ("pick_shop", 2, ["候補4", "候補5", "候補6"])])
        # 推奨の札は、それぞれの組の推奨の行に付く
        for n in (1, 4, 6):
            self.assertRegex(f, r'<span class="hp-pick-id">候補%d</span></label><span class="hp-chip hp-chip-rec">推奨</span>' % n)
        # 承認のページの問いの札は、選び方のカードにも Q の番号が振られる
        self.assertEqual(re.findall(r'<span class="hp-tag">(.*?)</span>', f), ["Q1", "Q2", "Q3", "Q4", "Q5"])

    def test_board_example_has_a_pair_right_after_its_section(self):
        f = render_page("board")
        self.assertEqual(self.boxes(f), ["trial_shops_pick--1", "trial_shops_pick--2", "trial_shops_pick--3"])
        # 選ぶ表の題の Q7 はカードへ、カードの推奨の中身の 候補1 は選ぶ表の行へ飛ぶ
        self.assertIn(anchor("hp-card-trial_shops_pick", "Q7"), f)
        self.assertIn(anchor("hp-row-2-0", "候補1") + " と " + anchor("hp-row-2-2", "候補3"), f)
        # 選ぶ表は選び方のカードの節の直後、決まったことの表はそのあと
        self.assertLess(f.index("試しの決済をする店舗の候補"), f.index("決まったこと（選べない・記録）"))

    def test_pick_page_forms_still_pass(self):
        """今の一覧から選ぶページの書き方を狭めない。"""
        def third_number_table(d):
            d["sections"].append(copy.deepcopy(d["sections"][3]))
        def write_numbers(d):
            n = 0
            for sec in d["sections"][2:]:
                for row in sec["rows"]:
                    n += 1
                    row["no"] = "候補%d" % n
        forms = {"select_absent": drop(["sections", 0, "cards", 0, "select"]),
                 "tables_absent": lambda d: None,
                 "three_number_tables": third_number_table,
                 "numbers_omitted": lambda d: None,
                 "numbers_written": write_numbers,
                 "tables_named": both(put(["sections", 2, "key"], "logs"), put(["sections", 0, "cards", 0, "select", "tables"], ["logs"]),
                                      put(["sections", 0, "cards", 0, "select", "recommend"], ["候補2"]))}
        for name, mutate in forms.items():
            with self.subTest(form=name):
                d = copy.deepcopy(example("pick"))
                mutate(d)
                self.assertEqual(build.validate(d), [])
                render_page("pick", mutate)

    def test_group_pair_renders_inside_its_group(self):
        f = render_page("bundle")
        self.assertEqual(self.boxes(f), ["pdf_font--1", "pdf_font--2", "pdf_font--3"])
        self.assertIn('id="hp-select-chosen-pdf_font"', f)
        group0 = f[f.index('id="hp-group-0"'):f.index('id="hp-group-1"')]
        self.assertIn('<h4 class="hp-sec-title">書体の候補</h4>', group0)
        # 表の識別子は group の送り元でリンクになり、カードの文の候補2 はその行へ飛ぶ
        self.assertIn(a_tag("https://github.com/example-org/billing/issues/29", "#29"), group0)
        self.assertIn(anchor("hp-row-0-g0-t0-1", "候補2") + " を使う", group0)
        self.assertIn('<tr id="hp-row-0-g0-t0-1">', group0)
        picks = json.loads(html.unescape(embedded(f)))["picks"]
        self.assertEqual([(p["card"], [r["key"] for r in p["rows"]]) for p in picks],
                         [("pdf_font", ["pdf_font--1", "pdf_font--2", "pdf_font--3"])])

    def test_two_groups_each_with_a_pair(self):
        def second_pair(d):
            at(d, GROUP1 + ["cards"]).append(select_card("login_way", ["ways"], 1, ["候補5"]))
            at(d, GROUP1).update(tables=[select_table("ways", ["候補4", "候補5"])])
        f = render_page("bundle", second_pair)
        self.assertEqual(self.boxes(f), ["pdf_font--1", "pdf_font--2", "pdf_font--3", "login_way--4", "login_way--5"])
        picks = json.loads(html.unescape(embedded(f)))["picks"]
        self.assertEqual([p["card"] for p in picks], ["pdf_font", "login_way"])
        group1 = f[f.index('id="hp-group-1"'):]
        self.assertIn('<tr id="hp-row-0-g1-t0-1">', group1)
        self.assertIn('id="hp-select-chosen-login_way"', group1)

    def test_listed_candidate_numbers_are_stopped_on_an_approve_page(self):
        d = copy.deepcopy(example("decide"))
        with_two_picks(d)
        d["sections"][0]["cards"][0]["blocks"][0]["points"][0] = "候補4・5・6 を比べる"
        self.assertEqual([(c, p) for c, p, _ in build.validate(d)], [("E-I3", "sections[0].cards[0].blocks[0].points[0]")])


class EmptyBoard(unittest.TestCase):
    """開いた問いが0枚の判断ボードは、番号の列の無い表だけで置ける（保存のコードを持たない）。"""

    def test_board_with_only_a_plain_table(self):
        drop_all_but_values = lambda d: d["sections"].__delitem__(slice(0, 4))
        d = copy.deepcopy(example("board"))
        drop_all_but_values(d)
        self.assertEqual([s.get("type") for s in d["sections"]], ["table"])
        self.assertFalse(any(c.get("type") == "no" for c in d["sections"][0]["columns"]))
        self.assertEqual(build.validate(d), [])
        self.assertNotIn("<script", render_page("board", drop_all_but_values))


class TabsCheck(unittest.TestCase):
    """タブ（#558）の検証。正しい形が通ることと、同じ原因の誤りを重ねて出さないこと。
    1か所を壊したときの誤りは BROKEN の n1_〜n4_・k2_tabs_ にある。"""

    def test_title_and_textarea_are_read_the_same_way_on_every_python(self):
        # 標準の html.parser は、Python 3.13.6 から title と textarea を自分で文字として読む（3.9.24・3.10.19・3.11.14・3.12.12 にも
        # 入った）。build.py はどの版でも自分の判定で読むので、結果は版に依らない（#632）
        for body, ids in [
            ('<div><title><p id="x">名前</p></title></div>', []),          # HTML の title の中は文字
            ('<div><textarea><p id="x">名前</p></textarea></div>', []),    # textarea の中は文字
            ('<svg><title><p id="x">名前</p></title></svg>', ["x"]),       # SVG の中の title は要素で、中の id は実在する
            ('<math><title><p id="x">名前</p></title></math>', ["x"]),     # MathML の中も同じ
            ('<svg><title>名前</title></svg><p id="y">あと</p>', ["y"]),   # SVG の title のあとの要素を、文字として飲み込まない
        ]:
            with self.subTest(body=body):
                self.assertEqual(build.scan_body(body).ids, ids)

    def test_raw_text_elements_are_read_the_same_way_on_every_python(self):
        # 標準の html.parser は、Python 3.13.10 から xmp・iframe・noembed・noframes・plaintext の中を文字として読む（3.9.25・3.10.20・
        # 3.11.15・3.12.13 にも入った）。ブラウザも文字として読む。build.py はどの版でも自分の判定で読む（#663）
        for tag in ("xmp", "iframe", "noembed", "noframes", "script", "style"):
            with self.subTest(tag=tag):
                s = build.scan_body('<div><%s><p id="x">中</p></%s><p id="y">あと</p></div>' % (tag, tag))
                self.assertEqual((s.ids, s.stack), (["y"], []))
        # plaintext は終わりの印を持たない。あとに書いたものは、終わりの印を含めてすべて文字になり、要素は開いたまま残る
        s = build.scan_body('<div><plaintext><p id="x">中</p></plaintext><p id="y">あと</p></div>')
        self.assertEqual((s.ids, [t for t, _ in s.stack]), ([], ["div", "plaintext"]))
        # SVG・MathML の中では、これらの名前の要素は文字の要素ではないので、中の要素と id は実在する（title と同じ）
        for outer in ("svg", "math"):
            for tag in ("xmp", "iframe", "noembed", "noframes", "plaintext"):
                with self.subTest(outer=outer, tag=tag):
                    s = build.scan_body('<%s><%s><p id="x">中</p></%s></%s><p id="y">あと</p>' % (outer, tag, tag, outer))
                    self.assertEqual((s.ids, s.stack), (["x", "y"], []))
        # 終わりの印は、名前のあとに空白・/・> が来れば終わる（ブラウザと同じ）。古い版は </iframe> の形しか終わりにしなかった（Copilot の指摘）
        for end in ("</iframe/>", "</iframe >", '</iframe a="1">', "</iframe\n>", "</IFRAME>", '</iframe a=">">'):
            with self.subTest(end=end):
                s = build.scan_body('<iframe>中</iframe>'.replace("</iframe>", end) + '<p id="y">あと</p>')
                self.assertEqual((s.ids, s.stack), (["y"], []))
        for tag in ("title", "textarea", "script", "style"):
            with self.subTest(tag=tag):
                self.assertEqual(build.scan_body('<%s></%s/><p id="y">あと</p>' % (tag, tag)).ids, ["y"])
        # 名前の前に空白がある形や、名前の続く形は終わりの印ではないので、中身のまま
        for end in ("</ iframe>", "</iframex>"):
            with self.subTest(end=end):
                s = build.scan_body('<iframe>%s<p id="x">中</p>' % end)
                self.assertEqual((s.ids, [t for t, _ in s.stack]), ([], ["iframe"]))
        # SVG・MathML の中の /> で閉じた script と style はそこで閉じるので、あとの要素を文字として飲み込まない（owner のレビュー）
        for body, ids in [('<svg><script/><g id="a"></g></svg><div id="b"></div>', ["a", "b"]),
                          ('<svg><style/><g id="a"></g></svg>', ["a"]),
                          ('<math><script/><mi id="a"></mi></math>', ["a"])]:
            with self.subTest(body=body):
                s = build.scan_body(body)
                self.assertEqual((s.ids, s.stack), (ids, []))
        # HTML の script の /> は無視されるので、中は終わりの印まで文字のまま
        self.assertEqual(build.scan_body('<script/><div id="a"></div></script><div id="b"></div>').ids, ["b"])
        # 終わりの印の中に書いた < は属性の名前で、終わりの印は次の > までである
        self.assertEqual(build.scan_body('<iframe></iframe <p id="x">中</p>').ids, [])
        # template の中と、同じ属性が2回ある要素でも、中を文字として読むことは変わらない
        self.assertEqual(build.scan_body('<template><iframe><p id="x">中</p></iframe></template><p id="y">あと</p>').ids, ["y"])
        self.assertEqual(build.scan_body('<iframe class="a" class="b"><p id="x">中</p></iframe><p id="y">あと</p>').ids, ["y"])

    def errors(self, base, mutate, body=None, has_body=False):
        d = copy.deepcopy(example(base))
        mutate(d)
        return build.validate(d, has_body=has_body, body=body)

    def codes(self, base, mutate, body=None, has_body=False):
        return sorted((code, path) for code, path, _ in self.errors(base, mutate, body, has_body))

    def test_correct_forms_pass(self):
        cases = [
            ("判断ボードを段のある3つのタブに分ける", "board", board_tabs, None),
            ("承認を2つのタブに分ける", "decide", decide_tabs, None),
            ("束の部品をタブごとに1つ置く", "bundle", bundle_tabs, None),
            ("本文のパネル2つとデータの表のタブ1つを混ぜる", "grasp", map_tabs, MAP_BODY),
            ("段に分けずに6つ", "table", many_tabs(6), None),
            ("段1つに6つと、次の段に1つ", "table", both(many_tabs(7, "段"), put(["tabs", 6, "row"], "次")), None),
            ("本文だけのタブ（部品は空）", "grasp", both(map_tabs, lambda d: d["tabs"].pop(), put(["sections"], [])), MAP_BODY),
            ("閉じ忘れた p・余分な終わりの印・空の要素の />・コメント", "grasp", map_tabs,
             MAP_BODY.replace("</section>", "<br/><img alt=\"\"></section></div></span><!-- x -->")),
            ("textarea と title の中の文字（要素の形でも、パネルにも id にも数えない）", "grasp", map_tabs,
             MAP_BODY.replace("<p>本文<br>改行</p>", '<textarea><section class="hp-tabpanel" id="x"><b id="hp-store">例</b></section></textarea>'
                                                 '<p><b>題</b></p>')),
            ("template の中（文書に入らない）", "grasp", map_tabs,
             MAP_BODY.replace("<p>本文<br>改行</p>", '<template><section class="hp-tabpanel" id="x"><p id="hp-y">雛形</p></section></template>')),
            # SVG・MathML の中の /> と svg 自身の /> は、ブラウザでそこで閉じるので誤りにしない（#711。前は誤って止めていた）
            ("パネルの中の SVG・MathML の />", "grasp", map_tabs,
             MAP_BODY.replace("<p>本文<br>改行</p>", '<svg viewBox="0 0 1 1"><path d="M0 0"/></svg><math><mi/></math><svg/>')),
        ]
        for name, base, mutate, body in cases:
            with self.subTest(case=name):
                self.assertEqual(self.errors(base, mutate, body, body is not None), [])

    def test_empty_tabs_is_reported_once(self):
        self.assertEqual(self.codes("board", both(board_tabs, put(["tabs"], []))), [("E-N1", "tabs")])

    def test_label_error_keeps_the_tab_resolvable(self):
        # label や row の誤りではタブを引けなくしない（部品の tab に「定義に無い」を重ねない）
        self.assertEqual(self.codes("board", both(board_tabs, put(["tabs", 1, "label"], ""), put(["tabs", 2, "row"], ""))),
                         [("E-N1", "tabs[1].label"), ("E-N1", "tabs[2].row")])

    def test_kind_without_tabs_reports_only_k2(self):
        # 置けない種別では E-K2 だけを出し、部品の tab や中身の対応は見ない
        mutate = both(put(["tabs"], copy.deepcopy(BOARD_TABS)), put(["sections", 0, "tab"], "zzz"))
        self.assertEqual(self.codes("confirm", mutate), [("E-K2", "tabs")])

    def test_unreadable_tabs_reports_only_the_type(self):
        self.assertEqual(self.codes("board", both(board_tabs, put(["tabs"], "now"))), [("E-F3", "tabs")])

    def test_unknown_kind_still_checks_tabs(self):
        self.assertEqual(self.codes("board", both(board_tabs, put(["kind"], "decide"), put(["tabs", 0, "label"], ""))),
                         [("E-H3", "kind"), ("E-N1", "tabs[0].label")])

    def test_body_problems_are_reported_once_per_cause(self):
        cases = [
            ("/> で閉じたパネル（後ろの中身はブラウザと同じくパネルの中）", MAP_BODY.replace(
                '<section class="hp-tabpanel" id="flow">', '<section class="hp-tabpanel" id="flow"/>'), 1, []),
            ("閉じ忘れたパネル（次のパネルが中に入る）", MAP_BODY.replace("</section>", ""), 1, []),
            ("パネルの外の文字", MAP_BODY + "はみ出た文", 1, []),
            ("パネルの外の要素", MAP_BODY + "<p>外</p>", 1, []),
            ("同じ属性が2回（その要素はパネルとして数えない）", MAP_BODY.replace(
                '<section class="hp-tabpanel" id="flow">', '<section class="x" class="hp-tabpanel" id="flow">'), 1,
             [("E-N3", "tabs[0]")]),
            ("id の無いパネル", MAP_BODY.replace('<div class="hp-tabpanel" id="notes">', '<div class="hp-tabpanel">'), 1,
             [("E-N3", "tabs[1]")]),
            ("定義に無いパネル", MAP_BODY.replace('id="notes"', 'id="other"'), 1, [("E-N3", "tabs[1]")]),
            ("同じパネルが2つ", MAP_BODY + '<section class="hp-tabpanel" id="flow">2つ目</section>', 1, []),
        ]
        # textarea の中はブラウザでは文字なので、パネルにも id にも数えない（実装SO の指摘2）。flow のパネルの中の textarea が
        # notes のパネルを文字として飲み込む形では、notes のパネルはブラウザの文書に無いので、中身の無いタブとして止まる
        swallowed = MAP_BODY.replace('</section>\n<div class="hp-tabpanel" id="notes">', '<textarea></section>\n<div class="hp-tabpanel" id="notes">')
        swallowed = swallowed.replace("2つ目</div>\n", "2つ目</div></textarea></section>\n")
        self.assertEqual(self.codes("grasp", map_tabs, swallowed, True), [("E-N3", "tabs[1]")])
        cases += [
            # SVG の中の title は文字の要素ではないので、中の p#flow は実在する id として数える（Copilot の指摘）
            ("SVG の中の title の中の id", MAP_BODY.replace("<p>本文<br>改行</p>", '<svg><title><p id="flow">名前</p></title></svg>'), 0,
             [("E-N4", "--body")]),
            # 本文の終わりで閉じていないパネルは、本文のあとに描くデータの部品のパネルを中に入れてしまう（Copilot の指摘）
            ("閉じていない最後のパネル", MAP_BODY.replace("2つ目</div>\n", "2つ目\n"), 1, []),
            ("閉じていない style（本文の残りがすべて CSS になる）", MAP_BODY.replace("</style>", ""), 1,
             [("E-N3", "tabs[0]"), ("E-N3", "tabs[1]")]),
            # 本文の終わりで閉じていないコメントは、本文のあとに描く部品をコメントの中に入れる（#711）
            ("閉じていないコメント", MAP_BODY + "<!-- x", 1, []),
        ]
        for name, body, n_body, more in cases:
            with self.subTest(case=name):
                got = self.codes("grasp", map_tabs, body, True)
                self.assertEqual(got, sorted([("E-N3", "--body")] * n_body + more))

    def test_body_and_data_in_one_tab_and_order(self):
        both_in_one = both(map_tabs, lambda d: d["sections"][0].__setitem__("tab", "flow"), lambda d: d["tabs"].pop())
        self.assertEqual(self.codes("grasp", both_in_one, MAP_BODY, True), [("E-N3", "tabs[0]")])
        data_first = both(map_tabs, lambda d: d.__setitem__("tabs", [d["tabs"][2], d["tabs"][0], d["tabs"][1]]))
        self.assertEqual(self.codes("grasp", data_first, MAP_BODY, True), [("E-N3", "sections[0].tab")])

    def test_bundle_without_tabs_keeps_one_part(self):
        # タブの無い束のページは、今までどおり束の部品を1つにする
        self.assertEqual(self.codes("bundle", lambda d: d["sections"].append(copy.deepcopy(BUNDLE_SEC))),
                         [("E-K2", "sections[1]")])

    def test_check_answers_and_build_stop_on_the_same_body(self):
        # 同じ崩れた本文が、check・check --answers・build で同じ誤りで止まる（本文は3つの経路のすべてで渡る）
        tmp = tempfile.mkdtemp()
        d = copy.deepcopy(example("grasp"))
        map_tabs(d)
        data, body, answers = (os.path.join(tmp, n) for n in ("page.json", "body.html", "answers.json"))
        with open(data, "w", encoding="utf-8") as f:
            json.dump(d, f, ensure_ascii=False)
        with open(body, "w", encoding="utf-8") as f:
            f.write(MAP_BODY.replace('id="memo"', 'id="hp-store"'))
        with open(answers, "w", encoding="utf-8") as f:
            f.write("{}")
        outs = []
        for args in (("check", data, "--body", body), ("check", data, "--body", body, "--answers", answers),
                     ("build", data, "--body", body, "-o", os.path.join(tmp, "out.html"), "--tmux", "off")):
            code, _, err = run_cli(*args)
            outs.append((code, [line for line in err.splitlines() if line.startswith("E-")]))
        self.assertEqual(outs[0][0], 1)
        self.assertEqual(len(outs[0][1]), 1)
        self.assertIn("E-N4 --body:", outs[0][1][0])
        self.assertEqual(outs[1], outs[0])
        self.assertEqual(outs[2], outs[0])
        self.assertFalse(os.path.exists(os.path.join(tmp, "out.html")))


BODY_UNCLOSED = "本文の終わりで、<%s> が閉じていない（本文のあとに描く部品が、その中に入る）"
BODY_COMMENT = "本文の終わりで、コメント（<!--）が閉じていない（本文のあとに描く部品が、その中に入る）"


class BodyWithoutTabsCheck(unittest.TestCase):
    """タブの無いページの本文の検査（#711）。本文の書き方の誤り（閉じていない要素とコメント・/> で閉じる空でない HTML の要素・
    同じ属性の2回）は、タブのあるページと同じ文の E-N3 で止める。タブに関わる誤りは当てない。"""

    def check_and_build(self, base, body):
        """見本のデータと本文で check と build を走らせ、[(終了コード, E- で始まる行)] と、build が書いたかを返す。"""
        tmp = tempfile.mkdtemp()
        path, out = os.path.join(tmp, "body.html"), os.path.join(tmp, "out.html")
        with open(path, "w", encoding="utf-8") as f:
            f.write(body)
        data = os.path.join(EXAMPLES, base + ".json")
        outs = []
        for args in (("check", data, "--body", path), ("build", data, "--body", path, "-o", out, "--tmux", "off")):
            code, _, err = run_cli(*args)
            outs.append((code, [line for line in err.splitlines() if line.startswith("E-")]))
        return outs, os.path.exists(out)

    def test_unclosed_elements_and_comment_stop_check_and_build(self):
        # 閉じ忘れたまま公開すると、本文のあとの判定カードや保存のコードが、その中に入って消える
        for body, msg in [("<p>本文</p><textarea>", BODY_UNCLOSED % "textarea"),
                          ("<p>本文</p><style>", BODY_UNCLOSED % "style"),
                          ("<p>本文</p><script>", BODY_UNCLOSED % "script"),
                          ("<p>本文</p><!-- x", BODY_COMMENT)]:
            with self.subTest(body=body):
                outs, written = self.check_and_build("approve", body)
                self.assertEqual(outs, [(1, ["E-N3 --body: " + msg])] * 2)
                self.assertFalse(written)

    def test_markup_errors_stop_check_and_build(self):
        slash = "本文の要素 <div/> を /> で閉じている（空の要素でないので、ブラウザは閉じずに開いたままにする）"
        twice = "本文の要素 <p> に同じ属性（class）が2回ある（build.py とブラウザで、使う値が違う）"
        for body, msgs in [
            # /> で閉じても div は開いたままなので、本文の終わりで閉じていない要素としても止まる（タブのあるページと同じ）
            ("<div/>", [slash, BODY_UNCLOSED % "div"]),
            ("<div/><p>本文</p></div>", [slash]),
            ('<p class="a" class="b">本文</p>', [twice]),
        ]:
            with self.subTest(body=body):
                outs, written = self.check_and_build("approve", body)
                self.assertEqual(outs, [(1, ["E-N3 --body: " + m for m in msgs])] * 2)
                self.assertFalse(written)

    def test_p_left_open_and_closed_body_pass(self):
        # 本文のあとに描く最初のもの（部品の <section>、部品の無い見取り図では </main>）で、ブラウザは開いた p を閉じる
        for base, body in [("approve", "<p>本文</p>"), ("approve", "<p>a<p>b</p>"), ("approve", "<p>a"),
                           ("grasp", "<p>a<p>b"), ("grasp", example_body("grasp-body.html")),
                           # 本文の一番外のパネルでない中身は、タブのあるページだけの誤りである
                           ("approve", "はみ出た文<p>本文</p>")]:
            with self.subTest(base=base, body=body[:40]):
                self.assertEqual(build.validate(example(base), body=body), [])
        outs, written = self.check_and_build("approve", "<p>a<p>b</p>")
        self.assertEqual(outs, [(0, [])] * 2)
        self.assertTrue(written)

    def test_self_closing_in_svg_and_mathml_pass(self):
        # SVG・MathML の中の要素と svg・math 自身は、/> でそこで閉じる（HTML の仕様の "in foreign content"）。
        # /> の誤りにも、本文の終わりで閉じていない要素にもしない
        for body in ('<p>図</p><svg viewBox="0 0 1 1"><path d="M0 0"/></svg>', "<math><mi/></math>", "<svg/>", "<math/>"):
            with self.subTest(body=body):
                self.assertEqual(build.validate(example("approve"), body=body), [])
        # HTML の要素の /> は、SVG のあとでも止める
        self.assertEqual(build.validate(example("approve"), body="<svg/><div/></div>"),
                         [("E-N3", "--body", "本文の要素 <div/> を /> で閉じている（空の要素でないので、ブラウザは閉じずに開いたままにする）")])

    def test_elements_the_browser_does_not_close_stop(self):
        # <section> の開始タグが閉じるのは p だけで、li・dd などは閉じない（HTML の仕様の "in body" の挿入モード）。
        # p でない要素が1つでも残れば止め、そのうちの一番外のものを挙げる
        for body, tag in [("<p>a<textarea>", "textarea"), ("<div><p>a", "div"), ("<p>a<b>b", "b"),
                          ("<ul><li>a", "ul"), ("<li>a", "li"), ("<dd>a", "dd")]:
            with self.subTest(body=body):
                self.assertEqual(build.validate(example("approve"), body=body), [("E-N3", "--body", BODY_UNCLOSED % tag)])

    def test_unclosed_comment_is_read_the_same_way_on_every_python(self):
        # 標準の html.parser は、閉じていないコメントを close で読み、渡し方が版で違う（新しい版はコメントとして、古い版は文字として渡す）。
        # build.py は close の前に見て捨てるので、どの版でもコメントの誤り1つだけになる（パネルの外の文字を重ねない）
        s = build.scan_body('<section class="hp-tabpanel" id="a">本文</section><!-- x')
        self.assertEqual((s.problems, s.markup_problems, s.stack), ([BODY_COMMENT], [BODY_COMMENT], []))
        # 閉じたコメントは止めない。文字として読む要素の中の <!-- はコメントでないので、その要素の閉じ忘れだけを挙げる
        self.assertEqual(build.scan_body("<p>a</p><!-- x -->").markup_problems, [])
        self.assertEqual(build.scan_body("<textarea><!-- x").markup_problems, [BODY_UNCLOSED % "textarea"])
        # タブのある見本でも止まる（#711 の前は、タブのあるページでも通っていた）
        outs, written = self.check_and_build("map-tabs", example_body("map-tabs-body.html") + "<!-- x")
        self.assertEqual(outs, [(1, ["E-N3 --body: " + BODY_COMMENT])] * 2)
        self.assertFalse(written)


def tabs_data(fragment):
    m = re.search(r'<script type="application/json" id="hp-tabs-data">(.*?)</script>', fragment, re.S)
    return json.loads(html.unescape(m.group(1))) if m else None


class TabsRender(unittest.TestCase):
    """タブ（#558）の描画。帯は上に貼り付く箱の中・パネルは部品を包む・件数・埋め込みのデータ・JS の入れ方。"""

    def labels(self):
        return build.load_glossary(build.DEFAULT_GLOSSARY)

    def test_bar_has_rows_and_links(self):
        f = render_page("board", board_tabs)
        nav = re.search(r'<nav class="hp-tabbar" id="hp-tabbar" aria-label="([^"]*)">(.*?)</nav>', f, re.S)
        self.assertEqual(html.unescape(nav.group(1)), self.labels()["text.tabs"])
        self.assertEqual(re.findall(r'<span class="hp-tabrow-name" id="(hp-tabrow-\d+)" title="([^"]*)">([^<]*)</span>', nav.group(2)),
                         [("hp-tabrow-0", "判断", "判断"), ("hp-tabrow-1", "記録", "記録")])
        self.assertEqual(re.findall(r'<a class="hp-tab" id="hp-tab-(\w+)" href="#(\w+)">', nav.group(2)),
                         [("now", "now"), ("done", "done"), ("values", "values")])
        # 貼り付く箱にはタブの帯だけを入れる。全部推奨どおりの案内と保存の状態は、箱の前の貼り付かない箱に置く（#724）
        bar = re.search(r'<div class="hp-bar">(.*?)</div>\n<main', f, re.S).group(1)
        self.assertTrue(bar.startswith('<nav class="hp-tabbar" id="hp-tabbar"'))
        self.assertNotIn('class="hp-allrec"', bar)
        self.assertNotIn('id="hp-store"', bar)

    def test_rows_are_omitted_when_tabs_have_no_row(self):
        f = render_page("decide", decide_tabs)
        self.assertNotIn('class="hp-tabrow-name"', f)
        self.assertEqual(f.count('<div class="hp-tabrow">'), 1)
        self.assertEqual(tabs_data(f), {"tabs": [{"key": "ask", "row": None}, {"key": "notes", "row": None}]})

    def test_panels_wrap_the_sections_of_each_tab_in_order(self):
        main = main_of(render_page("board", board_tabs))
        found = re.findall(r'<section class="hp-tabpanel" id="(\w+)">|<section class="hp-sec (hp-\w+)"|(</section>\n?)', main)
        opened = [k for k, _, _ in found if k]
        self.assertEqual(opened, ["now", "done", "values"])
        # パネルの中の部品の数（判定カードの節2つ・選ぶ表）・（決まったこと）・（もらう値）
        panels = re.split(r'<section class="hp-tabpanel" id="\w+">', main)[1:]
        self.assertEqual([p.count('<section class="hp-sec ') for p in panels], [3, 1, 1])

    def test_same_title_is_marked_only_for_the_first_section(self):
        d = copy.deepcopy(example("board"))
        board_tabs(d)
        d["tabs"][0]["label"] = d["sections"][0]["title"]
        d["tabs"][1]["label"] = " " + d["sections"][3]["title"] + " "
        f = render_page("board", lambda x: x.update(copy.deepcopy(d)))
        same = re.findall(r'<h2 class="hp-sec-title hp-tab-same">([^<]*)</h2>', f)
        self.assertEqual(same, [d["sections"][0]["title"], d["sections"][3]["title"]])
        # 2つ目の部品の題は、タブの名前と同じでも印を付けない（印はタブの中の最初の部品だけ）
        d["sections"][1]["title"] = d["tabs"][0]["label"]
        f = render_page("board", lambda x: x.update(copy.deepcopy(d)))
        self.assertEqual(f.count('class="hp-sec-title hp-tab-same"'), 2)

    def test_counts_are_shown_on_tabs_with_cards_until_answered(self):
        awaiting = self.labels()["status.awaiting"]
        f = render_page("board", board_tabs)
        self.assertEqual(re.findall(r'<span class="hp-tab-n" id="hp-tab-(\w+)\.n">([^<]*)</span>', f),
                         [("now", awaiting.replace("{n}", "4"))])
        f = render_page("decide", decide_tabs)
        self.assertEqual(re.findall(r'id="hp-tab-(\w+)\.n"', f), ["ask"])
        answered = both(decide_tabs, put(["status"], "answered"), put(["answers"], {
            "retry_policy": {"choice": "go", "note": "", "at": "2026-10-19T09:00:00Z"}}))
        f = render_page("decide", answered)
        self.assertNotIn('class="hp-tab-n"', f)
        # 回答済みのページは、貼り付かない知らせのあとに、帯だけを入れた貼り付く箱を置く
        self.assertRegex(f, r'<p class="hp-notice">[^<]*</p>\n<div class="hp-bar"><nav class="hp-tabbar"')

    def test_zero_count_is_hidden(self):
        d = copy.deepcopy(example("decide"))
        decide_tabs(d)
        d["status"] = "answered"
        d["answers"] = {k: {"choice": None, "note": "", "at": "2026-10-19T09:00:00Z"} for k in ("retry_policy",)}
        bar = build.Renderer(d, self.labels(), build.parse_now(NOW), None, build.load_words(build.DEFAULT_GLOSSARY))
        self.assertNotIn('class="hp-tab-n"', bar.tab_bar())
        d["status"] = "live"
        del d["answers"]
        r = build.Renderer(d, self.labels(), build.parse_now(NOW), None, build.load_words(build.DEFAULT_GLOSSARY))
        r.answers = {k: {"choice": "go"} for k in ("retry_policy", "alert_rule", "rollout")}
        self.assertIn('id="hp-tab-ask.n" hidden>', r.tab_bar())

    def test_reading_page_gets_only_the_tab_script(self):
        f = render_page("grasp", map_tabs, body=MAP_BODY)
        with open(build.TABS_JS, encoding="utf-8") as fh:
            js = fh.read().rstrip("\n")
        self.assertEqual(f.count("<script"), 2)
        self.assertIn("<script>\n%s\n</script>" % js, f)
        self.assertNotIn('id="hp-data"', f)
        self.assertNotIn("claude.use", f)
        # 答える部品の無いページでも、帯だけを入れた貼り付く箱を置く
        self.assertRegex(f, r'</header>\n<div class="hp-bar"><nav class="hp-tabbar"')
        self.assertEqual(tabs_data(f), {"tabs": [{"key": k, "row": None} for k in ("flow", "notes", "ops")]})

    def test_body_is_kept_as_written_and_data_panels_follow(self):
        main = main_of(render_page("grasp", map_tabs, body=MAP_BODY))
        self.assertTrue(main.startswith("\n" + MAP_BODY.rstrip("\n")))
        self.assertIn('<section class="hp-tabpanel" id="ops">', main[len(MAP_BODY):])

    def test_answer_pages_pass_tab_cards_to_the_save_code(self):
        f = render_page("board", board_tabs)
        self.assertEqual(f.count("<script"), 4)
        self.assertEqual(json.loads(html.unescape(embedded(f)))["tabs"],
                         [{"key": "now", "keys": ["rollback_window", "notify_users", "on_call", "trial_shops_pick"]}])
        self.assertEqual(tabs_data(f)["tabs"], [{"key": "now", "row": 0}, {"key": "done", "row": 1}, {"key": "values", "row": 1}])
        # タブの無いページの埋め込みのデータには tabs を足さない
        self.assertNotIn("tabs", json.loads(html.unescape(embedded(render_page("board")))))
        self.assertIsNone(tabs_data(render_page("board")))

    def test_bundle_parts_in_tabs(self):
        f = render_page("bundle", bundle_tabs)
        main = main_of(f)
        self.assertEqual(re.findall(r'<section class="hp-tabpanel" id="(\w+)">', main), ["pdf", "login"])
        self.assertEqual(re.findall(r'id="hp-group-(\d+)"', main), ["0", "1"])
        self.assertEqual(json.loads(html.unescape(embedded(f)))["tabs"],
                         [{"key": "pdf", "keys": ["pdf_engine", "pdf_font"]}, {"key": "login", "keys": ["login_fix"]}])

    def test_ids_are_unique_on_tab_pages(self):
        for name, mutate, body in (("board", board_tabs, None), ("decide", decide_tabs, None), ("bundle", bundle_tabs, None),
                                   ("grasp", map_tabs, MAP_BODY)):
            with self.subTest(page=name):
                ids = re.findall(r'\bid="([^"]*)"', render_page(name, mutate, body=body))
                self.assertEqual(len(ids), len(set(ids)), [i for i in ids if ids.count(i) > 1])


class CollectedAnswers(unittest.TestCase):
    """check --answers: 回収した答え（保存先の文書を answers の形に写したもの）をページに当てる。判断ボードでも働く。"""

    AT = "2026-10-24T10:00:00Z"

    def ans(self, **choices):
        return {k: {"choice": v, "note": "", "at": self.AT} for k, v in choices.items()}

    def check(self, name, collected, mutate=None):
        d = copy.deepcopy(example(name))
        if mutate:
            mutate(d)
        errors, ignored = build.check_collected(d, collected)
        return [(c, p) for c, p, _ in errors], ignored

    def picks(self, *nums):
        return {"trial_shops_pick--%d" % n: "pick" for n in nums}

    def test_rows_over_the_limit_are_stopped_on_a_live_board(self):
        self.assertEqual(self.check("board", self.ans(**self.picks(1, 2, 3))), ([("E-A1", "--answers")], 0))
        self.assertEqual(self.check("board", self.ans(trial_shops_pick="chosen", **self.picks(1, 3))), ([], 0))

    def test_second_collection_ignores_keys_not_on_the_page(self):
        # 前の回収で表へ移したカードの答え・除いた表の行の答えが保存先に残っていても止めず、数だけを数える
        collected = self.ans(old_card="go", **dict(self.picks(1), **{"old_pick--9": "pick"}))
        self.assertEqual(self.check("board", collected), ([], 2))

    def test_answers_of_collected_cards_are_only_counted_after_removing_them(self):
        # 回収するカードと選ぶ表を除いたあとのデータに当てると、そのカードの答えは数えるだけになる（除く前に当てる）
        def remove_q7(d):
            d["sections"][1]["cards"].pop()
            d["sections"].pop(2)
        self.assertEqual(self.check("board", self.ans(**self.picks(1, 2, 3)), remove_q7), ([], 3))

    def test_choice_not_an_option(self):
        self.assertEqual(self.check("board", self.ans(rollback_window="year")), ([("E-A1", "--answers.rollback_window.choice")], 0))

    def test_not_an_object(self):
        self.assertEqual(self.check("board", ["x"]), ([("E-F3", "--answers")], 0))

    def test_embedded_answers_and_collected_answers_are_checked_separately(self):
        answered = both(put(["status"], "answered"), put(["answers"], self.ans(retry_policy="go")))
        self.assertEqual(self.check("decide", self.ans(alert_rule="sometimes"), answered), ([("E-A1", "--answers.alert_rule.choice")], 0))

    def test_cli(self):
        tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, tmp)
        path = os.path.join(tmp, "a.json")
        board = os.path.join(EXAMPLES, "board.json")
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(self.ans(**dict(self.picks(1, 2, 3), old_card="go")), fh, ensure_ascii=False)
        rc, _, err = run_cli("check", board, "--answers", path)
        self.assertEqual(rc, 1)
        self.assertIn("E-A1 --answers: カード trial_shops_pick の選んだ行が 3 つで、選べる数（max 2）を超える", err)
        self.assertIn("ページに無い key 1 件は見なかった", err)
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(self.ans(**self.picks(1, 3)), fh, ensure_ascii=False)
        self.assertEqual(run_cli("check", board, "--answers", path)[0], 0)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("{")
        self.assertEqual(run_cli("check", board, "--answers", path)[0], 2)


class PickRows(unittest.TestCase):
    """一覧から選ぶページの、行ごとに選ぶ答え。番号の欄にチェックが付き、選び方のカードに選ぶ数と選んだ行が出る。"""

    def test_rows_get_a_checkbox_and_recommended_rows_a_chip(self):
        f = render_page("pick")
        boxes = re.findall(r'<input type="checkbox" class="hp-pick-box" id="hp-pick-([a-z0-9_-]+)" aria-label="([^"]*)"( checked)?( disabled)?>', f)
        self.assertEqual([b[0] for b in boxes], ["pick_tools--%d" % i for i in range(1, 7)])
        self.assertEqual(boxes[1][1], "候補2 選ぶ")
        self.assertTrue(all(not b[2] and not b[3] for b in boxes))
        for n in (2, 5):
            self.assertRegex(f, r'<span class="hp-pick-id">候補%d</span></label><span class="hp-chip hp-chip-rec">推奨</span>' % n)
        self.assertNotRegex(f, r'<span class="hp-pick-id">候補1</span></label><span class="hp-chip')

    def test_select_line_shows_the_rule_and_the_chosen_rows(self):
        f = render_page("pick")
        self.assertIn('<span class="hp-select-rule">表の行を 2 つまで選ぶ</span>', f)
        self.assertIn('id="hp-select-chosen-pick_tools" aria-live="polite">選んだ行（0）: まだ選んでいない</span>', f)
        between = render_page("pick", put(["sections", 0, "cards", 0, "select", "min"], 1))
        self.assertIn("表の行を 1〜2 つ選ぶ", between)
        exact = render_page("pick", put(["sections", 0, "cards", 0, "select", "min"], 2))
        self.assertIn("表の行を 2 つ選ぶ", exact)

    def test_embedded_data_lists_the_rows(self):
        picks = json.loads(embedded(render_page("pick")))["picks"]
        self.assertEqual(picks[0]["card"], "pick_tools")
        self.assertEqual(picks[0]["max"], 2)
        self.assertEqual(picks[0]["rows"][4], {"key": "pick_tools--5", "id": "候補5"})
        # 回答待ちの件数に数えるカードは、選び方のカード1枚だけ
        self.assertEqual([c["key"] for c in json.loads(embedded(render_page("pick")))["cards"]], ["pick_tools"])
        self.assertEqual(dict(meta_of(render_page("pick")))["状態"], "回答待ち 1 件")

    def test_answered_page_shows_the_chosen_rows_locked(self):
        answers = {"pick_tools": {"choice": "chosen", "note": "", "at": "2026-10-23T09:00:00Z"},
                   "pick_tools--2": {"choice": "pick", "note": "", "at": "2026-10-23T09:00:01Z"},
                   "pick_tools--4": {"choice": "pick", "note": "", "at": "2026-10-23T09:00:02Z"},
                   "pick_tools--5": {"choice": None, "note": "", "at": "2026-10-23T09:00:03Z"}}
        f = render_page("pick", both(put(["status"], "answered"), put(["answers"], answers)))
        checked = re.findall(r'id="hp-pick-([a-z0-9_-]+)"[^>]* checked disabled>', f)
        self.assertEqual(checked, ["pick_tools--2", "pick_tools--4"])
        self.assertEqual(len(re.findall(r'class="hp-pick-box"[^>]* disabled>', f)), 6)
        self.assertIn("選んだ行（2）: 候補2、候補4", f)

    def test_row_keys_may_exceed_the_card_key_length(self):
        # 行の答えの key は、カードの key（64文字まで）に「--」と番号の数字を足したもので、64文字の決まりの外にある
        long_key = "p" * 64
        d = copy.deepcopy(example("pick"))
        d["sections"][0]["cards"][0]["key"] = long_key
        d["status"] = "answered"
        d["answers"] = {long_key + "--1": {"choice": "pick", "note": "", "at": "2026-10-23T09:00:00Z"}}
        self.assertEqual(build.validate(d), [])

    def test_every_row_has_a_save_mark(self):
        # 行の保存の成否を書く場所（判定カードと同じ hp-saved-<key>）。描かないと JS の知らせが消える
        f = render_page("pick")
        self.assertEqual(re.findall(r'<span class="hp-saved" id="hp-saved-(pick_tools--[0-9]+)" aria-live="polite"></span></td>', f),
                         ["pick_tools--%d" % i for i in range(1, 7)])

    def test_pages_without_select_have_no_checkboxes(self):
        self.assertNotIn("hp-pick-box", main_of(render_page("pick", drop(["sections", 0, "cards", 0, "select"]))))
        self.assertNotIn("hp-pick-box", main_of(render_page("table")))


class ReviewRequest(unittest.TestCase):
    """レビューのページの依頼したレビュー。ヘッダーの最後（指摘の一覧の前）に、項目名と値の表で出る。"""

    def test_request_table_comes_before_findings(self):
        f = render_page("review")
        self.assertLess(f.index('<section class="hp-request">'), f.index('class="hp-sec hp-findings"'))
        self.assertLess(f.index('class="hp-links"'), f.index('<section class="hp-request">'))
        rows = meta_of(f, 1)
        self.assertEqual([k for k, _ in rows], ["対象", "種類", "経由", "観点", "なぜ"])
        self.assertIn('<p class="hp-lbl">依頼したレビュー</p>', f)

    def test_request_values_use_the_same_conversion(self):
        self.assertIn(a_tag("https://github.com/example-org/shop/pull/215", "PR #215") + " の差分（決済の再試行）", render_page("review"))

    def test_request_strings_stay_text(self):
        a, b, c = ATTACKS
        f = render_page("review", both(put(["request", "via"], b), put(["request", "focus"], c + " " + a)))
        self.assertNotIn("<img src=x", f)
        self.assertNotIn("<script>alert(1)", f)


class Identifiers(unittest.TestCase):
    """札と番号の列の値。書かなければ、種別の接頭辞とページの中の順から振る。"""

    def tags(self, f):
        return re.findall(r'<span class="hp-tag">(.*?)</span>', f)

    def numbers(self, f):
        cells = re.findall(r'<td class="hp-no" data-label="番号">(.*?)</td>', f)
        return [html.unescape(re.sub(r"<[^>]+>", "", re.sub(r'<span class="hp-chip[^"]*">.*?</span>', "", v))) for v in cells]

    def test_question_cards_are_numbered_in_order(self):
        self.assertEqual(self.tags(render_page("decide")), ["Q1", "Q2", "Q3"])

    def test_written_tags_are_kept(self):
        mutate = both(put(CARD0 + ["tag"], "Q3"), put(CARD1 + ["tag"], "Q1"), put(["sections", 0, "cards", 2, "tag"], "Q2"))
        self.assertEqual(self.tags(render_page("decide", mutate)), ["Q3", "Q1", "Q2"])

    def test_approval_card_is_not_numbered(self):
        f = render_page("decide", put(["sections", 0, "cards", 2, "tag"], "承認"))
        self.assertEqual(self.tags(f), ["Q1", "Q2", "承認"])

    def test_rows_are_numbered_across_tables(self):
        self.assertEqual(self.numbers(render_page("pick")), ["候補%d" % i for i in range(1, 7)])

    def test_written_numbers_are_kept(self):
        self.assertEqual(self.numbers(render_page("table")), ["ID:1", "ID:2", "ID:3"])

    def test_board_keeps_written_numbers_and_links_to_decided_rows(self):
        f = render_page("board")
        self.assertEqual(self.tags(f), ["Q4", "Q5", "Q6", "Q7"])
        # 選ぶ表の番号は候補、決まったことの表の番号は Q（どちらも書いたまま）
        self.assertEqual(self.numbers(f), ["候補1", "候補2", "候補3", "Q1", "Q2", "Q3"])
        # 決まったことの表へ移した Q2 を本文で指すと、その行へ移る
        self.assertIn(anchor("hp-row-3-1", "Q2") + " で決めた日程", f)

    def test_board_with_every_card_moved_has_no_save_code(self):
        # 決まったカードをすべて表へ移したページは、答える部品の無いページとして描かれる
        # 選び方のカードを移すときは、そのカードが名指した表（選ぶ表）も一緒に除く
        d = example("board")
        del d["sections"][0:3]
        self.assertEqual(build.validate(d), [])
        f = render_page("board", lambda x: x["sections"].__delitem__(slice(0, 3)))
        self.assertNotIn("<script", f)

    def test_free_tags_stay_as_written(self):
        # 札が自由な種別（一覧から選ぶ・レビュー・束のカード）は、書いたまま出し、識別子にしない
        f = render_page("pick", put(["sections", 0, "cards", 0, "tag"], "選ぶ"))
        self.assertEqual(self.tags(f), ["選ぶ"])
        self.assertEqual(self.tags(render_page("confirm")), ["#216", "#218"])

    def test_number_cells_stay_text(self):
        a, b, c = ATTACKS
        d = copy.deepcopy(example("table"))
        d["sections"][0]["rows"][0]["no"] = b
        # 形の誤りで止まる値でも、描くときにエスケープされることを、検証を通さず描いて確かめる
        f = build.render(d, build.load_glossary(build.DEFAULT_GLOSSARY), build.parse_now(NOW), None)
        self.assertNotIn("<img src=x", f)
        self.assertIn("&quot;&gt;&lt;img src=x onerror=alert(1)&gt;", f)


def anchor(target, text):
    return '<a href="#%s">%s</a>' % (target, text)


class Anchors(unittest.TestCase):
    """ページで定義した識別子だけを、ページの中のアンカーにする。"""

    def point(self, text, name="decide"):
        f = render_page(name, put(CARD0 + ["blocks", 0, "points", 0], text))
        return re.search(r'<ul class="hp-points"><li>(.*?)</li>', f).group(1)

    def test_card_tags_link_to_the_card(self):
        self.assertEqual(self.point("Q2 を先に決める。"), anchor("hp-card-alert_rule", "Q2") + " を先に決める。")

    def test_approve_example_links_every_kind_of_number(self):
        f = render_page("approve")
        self.assertEqual(re.findall(r'<span class="hp-tag">(.*?)</span>', f), ["Q1", "Q2", "Q3", "承認"])
        self.assertIn(anchor("hp-card-alert_channel", "Q1") + " の通知の文に、", f)
        self.assertIn(a_tag("https://github.com/example-org/shop/pull/215", "PR #215"), f)
        self.assertIn(a_tag("https://github.com/example-org/billing/issues/31", "example-org/billing#31"), f)
        # 目的の文の Q2 もアンカーになる
        self.assertIn(anchor("hp-card-inquiry_number", "Q2") + " の答えで実装の順が変わる。", f)

    def test_numbers_link_to_the_row(self):
        f = render_page("pick")
        self.assertIn(anchor("hp-row-2-1", "候補2") + "・" + anchor("hp-row-3-1", "候補5"), f)
        self.assertIn('<tr id="hp-row-2-1">', f)
        self.assertIn('<tr id="hp-row-3-1">', f)

    def test_map_ids_with_a_colon_link_to_the_row(self):
        # 見取り図の番号は ID:1 の形（接頭辞の語の末尾の「:」）。本文の ID:2 はその行へのアンカーになり、ID:21 の中の ID:2 はならない
        f = render_page("table", put(["sections", 0, "rows", 2, "what", "text"], "ID:2 の続き。ID:21 は無い。"))
        self.assertIn(anchor("hp-row-0-1", "ID:2") + " の続き。ID:21 は無い。", f)

    def test_rows_without_a_number_column_have_no_id(self):
        f = render_page("pick")
        summary = re.search(r'<h2 class="hp-sec-title">上位の候補</h2>(.*?)</section>', f, re.S).group(1)
        self.assertNotIn("<tr id=", summary)
        self.assertEqual(render_page("review").count("<tr id="), 0)

    def test_anchors_do_not_open_a_new_tab(self):
        f = render_page("pick")
        for a in re.findall(r'<a href="#[^"]*"[^>]*>', f):
            self.assertNotIn("target=", a)

    def test_undefined_identifiers_and_bare_numbers_stay_text(self):
        got = self.point("DJ-4 と Q9 と 2 と #hp-card-rollout を見る。")
        self.assertNotIn('href="#', got)

    def test_boundaries(self):
        cases = {
            "FAQ2": False, "docs/Q2": False, "feature/Q2": False, "x-Q2": False, "Q2.md": False, "Q2-3": False,
            "Q2/x": False, "Q2a": False, "Q21": False, "`Q2`": False, "https://x.example/Q2": False,
            "Q2を見る": True, "Q2。": True, "(Q2)": True, "Q2.": True, "Q2 と": True,
        }
        for text, linked in cases.items():
            with self.subTest(text=text):
                self.assertEqual('href="#hp-card-alert_rule"' in self.point(text), linked)

    def test_longer_number_is_not_cut(self):
        # 候補4 を定義していても、候補43 の中の 候補4 はリンクにしない
        f = render_page("pick", put(["sections", 1, "rows", 0, "why"], "候補43 は無い。候補4 はある。"))
        self.assertIn("候補43 は無い。" + anchor("hp-row-3-0", "候補4") + " はある。", f)

    def test_anchors_work_in_every_converted_place(self):
        f = render_page("decide", both(put(["why"], "Q1 から読む。"), put(CARD1 + ["reason"], "Q3 と同じ理由。"),
                                       put(["sections", 0, "title"], "Q1〜Q3")))
        for a in (anchor("hp-card-retry_policy", "Q1"), anchor("hp-card-rollout", "Q3")):
            self.assertIn(a, f)
        self.assertIn('<h2 class="hp-sec-title">' + anchor("hp-card-retry_policy", "Q1") + "〜" + anchor("hp-card-rollout", "Q3"), f)

    def test_titles_and_buttons_are_not_converted(self):
        f = render_page("decide", both(put(["title"], "Q1 の判断"), put(CARD0 + ["options", 1, "label"], "Q2 に寄せる")))
        self.assertIn("<title>Q1 の判断</title>", f)
        self.assertRegex(f, r'<button [^>]*>Q2 に寄せる</button>')

    def test_two_listed_numbers_are_not_stopped(self):
        # 番号が2つだけの形は、普通の文（Q2・3件）と見分けられないので止めない。後ろの数字は文字のまま
        for text in ("Q2・3件", "候補は Q1・2 の2つ"):
            with self.subTest(text=text):
                self.assertEqual(build.validate(put_copy("decide", CARD0 + ["blocks", 0, "points", 0], text)), [])
        self.assertEqual(build.validate(put_copy("pick", ["sections", 1, "rows", 0, "cands"], "候補1・2・9")), [])
        self.assertIn(anchor("hp-card-alert_rule", "Q2") + "・3件", self.point("Q2・3件"))


def put_copy(name, path, value):
    d = copy.deepcopy(example(name))
    put(path, value)(d)
    return d


class LoadStage(unittest.TestCase):
    """データの中身より前の失敗は終了コード 2 と理由の文言で確かめる。"""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def write(self, name, text):
        p = os.path.join(self.tmp, name)
        with open(p, "w", encoding="utf-8") as f:
            f.write(text)
        return p

    def test_example_check_exits_0(self):
        rc, _, err = run_cli("check", os.path.join(EXAMPLES, "decide.json"))
        self.assertEqual(rc, 0, err)

    def test_check_with_body_accepts_a_reading_page(self):
        # SKILL.md のコマンドの節に載せた check --body の形。--body が無ければ、部品も本文も無いページとして止まる
        data = os.path.join(EXAMPLES, "grasp.json")
        rc, _, err = run_cli("check", data, "--body", os.path.join(EXAMPLES, "grasp-body.html"))
        self.assertEqual(rc, 0, err)
        rc, _, err = run_cli("check", data)
        self.assertEqual(rc, 1)
        self.assertIn("E-S1 sections: 部品が1つも無く、--body の本文も無い", err)

    def test_data_error_exits_1_with_rule_line(self):
        d = example("decide")
        d["sections"][0]["cards"][0]["recommend"] = "ok"
        rc, _, err = run_cli("check", self.write("d.json", json.dumps(d, ensure_ascii=False)))
        self.assertEqual(rc, 1)
        self.assertIn('E-C3 sections[0].cards[0].recommend: 推奨 "ok" が選択肢（go, fix）に無い', err)

    def test_invalid_json_exits_2(self):
        rc, _, err = run_cli("check", self.write("d.json", '{"format": 1,'))
        self.assertEqual(rc, 2)
        self.assertIn("JSON として読めない", err)

    def test_duplicate_key_exits_2(self):
        rc, _, err = run_cli("check", self.write("d.json", '{"format": 1, "title": "a", "title": "b"}'))
        self.assertEqual(rc, 2)
        self.assertIn('同じ項目名 "title" が1つのオブジェクトに2回ある', err)

    def test_missing_data_file_exits_2(self):
        rc, _, err = run_cli("check", os.path.join(self.tmp, "none.json"))
        self.assertEqual(rc, 2)
        self.assertIn("データ", err)
        self.assertIn("を読めない", err)

    def glossary_variant(self, old, new):
        with open(build.DEFAULT_GLOSSARY, encoding="utf-8") as f:
            text = f.read()
        self.assertEqual(text.count(old), 1, old)
        return self.write("glossary.md", text.replace(old, new))

    def check_glossary(self, path, expected):
        rc, _, err = run_cli("check", os.path.join(EXAMPLES, "decide.json"), "--glossary", path)
        self.assertEqual(rc, 2, err)
        self.assertIn("用語集", err)
        self.assertIn(expected, err)

    def test_glossary_missing_key_exits_2(self):
        self.check_glossary(self.glossary_variant("| `severity.low` | 低 |\n", ""), 'key "severity.low" が無い')

    def test_glossary_duplicate_key_exits_2(self):
        self.check_glossary(self.glossary_variant("| `severity.low` | 低 |\n", "| `severity.low` | 低 |\n| `severity.low` | 小 |\n"),
                            'key "severity.low" が2回ある')

    def test_glossary_unknown_key_exits_2(self):
        self.check_glossary(self.glossary_variant("| `severity.low` | 低 |\n", "| `severity.low` | 低 |\n| `severity.none` | なし |\n"),
                            '知らない key "severity.none" がある')

    def test_glossary_missing_placeholder_exits_2(self):
        self.check_glossary(self.glossary_variant("| `status.awaiting` | 回答待ち {n} 件 |", "| `status.awaiting` | 回答待ち |"),
                            'key "status.awaiting" の差し込みが {n} であるべき所が （なし） である')

    def test_words_broken_exit_2(self):
        cases = [
            ("| `prefix.item` | ID: |\n", "", 'key "prefix.item" が無い'),
            ("| `prefix.item` | ID: |", "| `prefix.item` | ID- |", '語 "ID-" が文字だけからなっていない'),
            ("| `prefix.item` | ID: |", "| `prefix.item` | I:D |", '語 "I:D" が文字だけからなっていない'),
            ("| `prefix.item` | ID: |", "| `prefix.item` | ID:: |", '語 "ID::" が文字だけからなっていない'),
            ("| `prefix.item` | ID: |", "| `prefix.item` | : |", '語 ":" が文字だけからなっていない'),
            ("| `prefix.item` | ID: |", "| `prefix.item` | A1 |", '語 "A1" が文字だけからなっていない'),
            ("| `prefix.item` | ID: |", "| `prefix.item` | QA |", '"QA"'),
            ("| `tag.approval` | 承認 |", "| `tag.approval` | 承認 |\n| `prefix.other` | 他 |", '知らない key "prefix.other" がある'),
        ]
        for old, new, expected in cases:
            with self.subTest(new=new):
                self.check_glossary(self.glossary_variant(old, new), expected)

    def test_changed_words_change_both_check_and_build(self):
        # 用語集の語を変えると、check と build の両方で、受け付ける札と振る番号が変わる
        path = self.glossary_variant("| `prefix.question` | Q |", "| `prefix.question` | 問い |")
        data = os.path.join(EXAMPLES, "decide.json")
        out = os.path.join(self.tmp, "o.html")
        self.assertEqual(run_cli("check", data, "--glossary", path)[0], 0)
        self.assertEqual(run_cli("build", data, "-o", out, "--tmux", "off", "--glossary", path)[0], 0)
        with open(out, encoding="utf-8") as fh:
            self.assertEqual(re.findall(r'<span class="hp-tag">(.*?)</span>', fh.read()), ["問い1", "問い2", "問い3"])
        d = example("decide")
        d["sections"][0]["cards"][0]["tag"] = "Q1"
        d["sections"][0]["cards"][1]["tag"] = "Q2"
        d["sections"][0]["cards"][2]["tag"] = "Q3"
        written = self.write("d.json", json.dumps(d, ensure_ascii=False))
        for cmd in (["check", written], ["build", written, "-o", out, "--tmux", "off"]):
            with self.subTest(cmd=cmd[0]):
                rc, _, err = run_cli(*(cmd + ["--glossary", path]))
                self.assertEqual(rc, 1)
                self.assertIn('E-I1 sections[0].cards[0].tag: 問いのカードの札 "Q1" が 問い<数字> の形でない', err)

    def test_glossary_extra_placeholder_exits_2(self):
        self.check_glossary(self.glossary_variant("| `status.live` | 随時更新 |", "| `status.live` | 随時更新 {n} |"),
                            'key "status.live" の差し込みが （なし） であるべき所が {n} である')

    def test_block_words_broken_exit_2(self):
        cases = [
            ("| `block.alternatives` | ほかの案 |\n", "", 'key "block.alternatives" が無い'),
            ("| `block.ask` | 何を決めるか |", "| `block.ask` |  |", 'key "block.ask" の語が空'),
            ("| `block.ask` | 何を決めるか |", "| `block.ask` | 何を{n}決めるか |", 'key "block.ask" の語に波括弧がある'),
            ("| `block.ask` | 何を決めるか |", "| `block.ask` | 推奨の中身 |", "塊の題の語が重なる"),
            ("| `block.alternatives` | ほかの案 |", "| `block.alternatives` | ほかの案 |\n| `block.other` | 他 |", '知らない key "block.other" がある'),
        ]
        for old, new, expected in cases:
            with self.subTest(new=new):
                self.check_glossary(self.glossary_variant(old, new), expected)

    def test_changed_block_words_and_recommend_word_change_check(self):
        # 塊の題の語と推奨の札の言葉を変えると、check が受け付ける塊の題と選択肢の名前も変わる
        path = self.glossary_variant("| `block.ask` | 何を決めるか |", "| `block.ask` | 問うこと |")
        rc, _, err = run_cli("check", os.path.join(EXAMPLES, "decide.json"), "--glossary", path)
        self.assertEqual(rc, 1)
        self.assertIn('E-Q3 sections[0].cards[0].blocks[0].title: 1 つ目の塊の題 "何を決めるか" が「問うこと」でない', err)
        path = self.glossary_variant("| `recommend` | 推奨 |", "| `recommend` | 冪等 |")
        rc, _, err = run_cli("check", os.path.join(EXAMPLES, "decide.json"), "--glossary", path)
        self.assertEqual(rc, 1)
        self.assertIn('E-Q2 sections[0].cards[0].options[0].label', err)


FULL_META = [("リポジトリ", "shop"), ("tmux", "2.2（CC:shop）"), ("issue", "#212"),
             ("ブランチ", "fix/#212_payment_retry"), ("版", "2026-10-19 18:05 JST（最終更新）"), ("状態", "回答待ち 3 件")]


def without(rows, *labels):
    return [r for r in rows if r[0] not in labels]


class Header(unittest.TestCase):
    """ヘッダーの表（リポジトリ・tmux・issue・ブランチ・版・状態）。無い項目は行ごと省く。"""

    def test_six_rows(self):
        self.assertEqual(meta_of(render_page("decide")), FULL_META)

    def test_source_links(self):
        self.assertEqual(meta_hrefs(render_page("decide")),
                         ["https://github.com/example-org/shop/issues/212",
                          "https://github.com/example-org/shop/tree/fix/%23212_payment_retry"])

    def test_missing_items_are_omitted_as_rows(self):
        cases = [
            (both(drop(["source", "issue"]), drop(["source", "branch"]), drop(["source", "tmux"])),
             without(FULL_META, "tmux", "issue", "ブランチ")),
            (drop(["source", "tmux"]), without(FULL_META, "tmux")),
            (drop(["source", "issue"]), without(FULL_META, "issue")),
            (drop(["source", "branch"]), without(FULL_META, "ブランチ")),
        ]
        for mutate, want in cases:
            with self.subTest(want=[r[0] for r in want]):
                self.assertEqual(meta_of(render_page("decide", mutate)), want)

    def test_tmux_value_has_no_tmux_word(self):
        rows = dict(meta_of(render_page("decide")))
        self.assertEqual(rows["tmux"], "2.2（CC:shop）")
        self.assertNotIn("tmux", rows["tmux"])

    def test_no_repo_url_means_no_links(self):
        f = render_page("decide", drop(["source", "repo_url"]))
        self.assertEqual(meta_hrefs(f), [])
        self.assertEqual(meta_of(f), FULL_META)

    def test_version_is_jst_whatever_the_offset(self):
        for now in ("2026-10-19T09:05:00+00:00", "2026-10-19T04:05:00-05:00", "2026-10-19T18:05:00+09:00",
                    "2026-10-19T09:05:00Z"):
            with self.subTest(now=now):
                self.assertEqual(dict(meta_of(render_page("decide", now=now)))["版"], "2026-10-19 18:05 JST（最終更新）")

    def test_status_labels(self):
        self.assertEqual(dict(meta_of(render_page("review")))["状態"], "随時更新")
        answered = both(put(["status"], "answered"),
                        put(["answers"], {"retry_policy": {"choice": "go", "note": "", "at": "2026-10-19T09:00:00Z"}}))
        self.assertEqual(dict(meta_of(render_page("decide", answered)))["状態"], "回答済み")

    def test_purpose_label(self):
        f = render_page("decide")
        self.assertIn('<section class="hp-why"><p class="hp-lbl">目的</p>', f)

    def test_bundle_groups_use_the_same_table(self):
        f = render_page("bundle")
        self.assertEqual(meta_of(f, 1), [("リポジトリ", "billing"), ("tmux", "3.2（CC:billing）"), ("issue", "#31"),
                                         ("ブランチ", "feature/#31_invoice_pdf"), ("状態", "回答待ち 2 件")])
        self.assertEqual(meta_of(f, 2), [("リポジトリ", "mobile"), ("issue", "#7"), ("ブランチ", "fix/#7_login_loop"),
                                         ("状態", "回答待ち 1 件")])

    def test_tmux_is_omitted_outside_tmux(self):
        tmp = tempfile.mkdtemp()
        try:
            d = example("decide")
            del d["source"]["tmux"]
            data = os.path.join(tmp, "d.json")
            with open(data, "w", encoding="utf-8") as fh:
                json.dump(d, fh, ensure_ascii=False)
            env = dict(os.environ)
            env.pop("TMUX_PANE", None)
            out = os.path.join(tmp, "o.html")
            rc, _, err = run_cli("build", data, "-o", out, "--now", NOW, env=env)
            self.assertEqual(rc, 0, err)
            self.assertIn("送り元の tmux の項目を省いた: TMUX_PANE が無い", err)
            with open(out, encoding="utf-8") as fh:
                self.assertEqual(meta_of(fh.read()), without(FULL_META, "tmux"))
        finally:
            shutil.rmtree(tmp)


class Links(unittest.TestCase):
    def test_bundle_groups_link_to_their_own_repo(self):
        f = render_page("bundle")
        self.assertIn('href="https://github.com/example-org/billing/issues/28"', f)
        self.assertIn('href="https://github.com/example-org/billing/issues/31"', f)
        # repo_url の無い group（mobile）の #5 と #7 は、ページのリポジトリへ戻してリンクにしない。
        for n in (5, 7):
            self.assertNotIn("/issues/%d\"" % n, f)
        self.assertIn("#5 のコメント", f)

    def test_issue_ref_followed_by_word_char_is_not_linked(self):
        f = render_page("decide", put(CARD0 + ["blocks", 0, "points", 0], "feature/#212_x と #212 を見る。"))
        self.assertIn("feature/#212_x と ", f)
        self.assertIn('<a href="https://github.com/example-org/shop/issues/212" target="_blank" rel="noopener">#212</a> を見る。', f)

    def test_url_in_text_is_linked_without_trailing_punctuation(self):
        f = render_page("decide")
        self.assertIn('<a href="https://github.com/example-org/shop/blob/main/docs/rollout.md" target="_blank" '
                      'rel="noopener">https://github.com/example-org/shop/blob/main/docs/rollout.md</a> にある。', f)

    def test_code_span(self):
        self.assertIn("<code>charge</code>", render_page("decide"))

    def point(self, text, mutate=None):
        f = render_page("decide", both(put(CARD0 + ["blocks", 0, "points", 0], text), mutate or (lambda d: None)))
        return re.search(r'<ul class="hp-points"><li>(.*?)</li>', f).group(1)

    def test_pr_links_to_the_pull_request(self):
        self.assertEqual(self.point("PR #215 と #212 を見る。"),
                         a_tag("https://github.com/example-org/shop/pull/215", "PR #215") + " と "
                         + a_tag("https://github.com/example-org/shop/issues/212", "#212") + " を見る。")

    def test_pr_needs_a_boundary_before_it(self):
        # XPR #3 は PR #N にならず、#3 だけが issue のリンクになる
        self.assertEqual(self.point("XPR #3"), "XPR " + a_tag("https://github.com/example-org/shop/issues/3", "#3"))

    def test_xrepo_links_to_that_repo_on_the_same_host(self):
        self.assertEqual(self.point("（example-org/billing#31）"),
                         "（" + a_tag("https://github.com/example-org/billing/issues/31", "example-org/billing#31") + "）")
        gitlab = put(["source", "repo_url"], "https://gitlab.example.com/group/shop")
        self.assertIn(a_tag("https://gitlab.example.com/other/repo/issues/3", "other/repo#3"), self.point("other/repo#3", gitlab))

    def test_paths_and_branches_are_not_xrepo(self):
        self.assertEqual(self.point("docs/a/b#3 と feature/#212_x"), "docs/a/b#3 と feature/#212_x")
        # feature/#212 の #212 は、いまと同じく issue のリンクになる（#N の境界は変えていない）
        self.assertEqual(self.point("feature/#212"), "feature/" + a_tag("https://github.com/example-org/shop/issues/212", "#212"))

    def test_broken_host_in_repo_url_does_not_break_rendering(self):
        # 検証は repo_url が http(s):// で始まることしか見ないので、形の崩れたホストでも描画が落ちない
        mutate = both(put(["source", "repo_url"], "https://[bad"), put(["why"], "a/b#3 を見る"))
        f = render_page("decide", mutate)
        self.assertIn(a_tag("https://[bad/a/b/issues/3", "a/b#3"), f)

    def test_without_repo_url_pr_and_xrepo_stay_text(self):
        self.assertEqual(self.point("PR #215 と a/b#3", drop(["source", "repo_url"])), "PR #215 と a/b#3")

    def test_bare_numbers_are_not_linked(self):
        self.assertEqual(self.point("3 と 212 番"), "3 と 212 番")


def a_tag(url, text):
    return '<a href="%s" target="_blank" rel="noopener">%s</a>' % (url, text)


TRACKER_URL = "https://tracker.example.com/browse/"


class TableAndTrackerLinks(unittest.TestCase):
    """表の識別子の列と、外部の課題管理の ID のリンク。"""

    def test_ref_cells_keep_their_text_and_link(self):
        f = render_page("table")
        self.assertIn(a_tag("https://github.com/example-org/shop/issues/212", "#212"), f)
        # PR #N は PR の URL（/pull/N）へ。表示の文字は書いたまま残す
        self.assertIn(a_tag("https://github.com/example-org/shop/pull/215", "PR #215"), f)
        self.assertIn(a_tag(TRACKER_URL + "OPS-42", "OPS-42") + a_tag(TRACKER_URL + "OPS-43", "OPS-43"), f)
        # 空の配列は空の欄になる
        self.assertIn('<td class="hp-ref-cell" data-label="外部の課題"></td>', f)
        self.assertIn('<td class="hp-ref-cell" data-label="issue / PR"></td>', f)

    def test_cells_are_labelled_for_narrow_screens(self):
        f = render_page("table")
        self.assertEqual(re.findall(r"<th>(.*?)</th>", f), ["番号", "issue / PR", "外部の課題", "中身", "結果"])
        self.assertEqual(f.count('data-label="番号"'), 3)
        self.assertIn('<td data-label="結果"></td>', f)

    def test_text_cells_use_the_same_conversion(self):
        f = render_page("table")
        self.assertIn("<code>charge</code>", f)
        self.assertIn(a_tag(TRACKER_URL + "OPS-41", "OPS-41") + " の記録を元にする。", f)
        self.assertIn('<span class="hp-chip hp-ev-sourced">出典あり・未確認</span>', f)

    def test_ids_in_text_are_linked_only_where_they_stand_alone(self):
        text = ("OPS-41 と `OPS-42` と https://x.example/OPS-43 と XOPS-44 と OPSX-45 と "
                "feature/OPS-46_x と ENG-47 と（OPS-48）。")
        f = render_page("decide", both(put(["source", "trackers"], [OPS]), put(CARD0 + ["blocks", 0, "points", 0], text)))
        point = re.search(r'<ul class="hp-points"><li>(.*?)</li>', f).group(1)
        self.assertEqual(re.findall(r'href="([^"]*)"', point),
                         [TRACKER_URL + "OPS-41", "https://x.example/OPS-43", TRACKER_URL + "OPS-48"])
        self.assertIn("<code>OPS-42</code>", point)
        for plain in ("XOPS-44", "OPSX-45", "feature/OPS-46_x", "ENG-47"):
            self.assertIn(" %s " % plain, point)

    def test_long_numbers_are_linked(self):
        # ID の数字の桁に上限は置かない（表の欄でも文字列でも）
        d = example("table")
        d["sections"][0]["rows"][0]["tracker"] = "OPS-1234567890"
        self.assertEqual(build.validate(d), [])
        f = render_page("decide", both(put(["source", "trackers"], [OPS]), put(CARD0 + ["blocks", 0, "points", 0], "OPS-1234567890 を見る")))
        self.assertIn(a_tag(TRACKER_URL + "OPS-1234567890", "OPS-1234567890"), f)

    def test_longer_prefix_is_not_cut_by_a_shorter_one(self):
        trackers = [{"prefix": "OP", "url": "https://a.example/{id}"}, {"prefix": "OPS", "url": "https://b.example/{id}"}]
        f = render_page("decide", both(put(["source", "trackers"], trackers), put(CARD0 + ["blocks", 0, "points", 0], "OP-1 と OPS-2")))
        self.assertIn(a_tag("https://a.example/OP-1", "OP-1") + " と " + a_tag("https://b.example/OPS-2", "OPS-2"), f)

    def test_groups_use_only_their_own_trackers(self):
        g0 = {"prefix": "OPS", "url": "https://billing.example/{id}"}
        mutate = both(put(["source", "trackers"], [OPS]), put(GROUP0 + ["source", "trackers"], [g0]),
                      put(GROUP0 + ["cards", 0, "blocks", 1, "points", 1], "OPS-1 を見る。"),
                      put(GROUP1 + ["cards", 0, "blocks", 1, "points", 0], "OPS-2 を見る。"))
        f = render_page("bundle", mutate)
        self.assertIn(a_tag("https://billing.example/OPS-1", "OPS-1"), f)
        # group の送り元に trackers が無ければ、ページの送り元へは戻らない
        self.assertIn("<li>OPS-2 を見る。", f)
        self.assertNotIn("OPS-2</a>", f)

    def test_titles_and_buttons_are_not_converted(self):
        mutate = both(put(["source", "trackers"], [OPS]), put(["title"], "OPS-41 の判断"),
                      put(CARD0 + ["options", 1, "label"], "OPS-41 に寄せる"))
        f = render_page("decide", mutate)
        self.assertIn("<title>OPS-41 の判断</title>", f)
        self.assertIn('<h1 class="hp-title">OPS-41 の判断</h1>', f)
        self.assertRegex(f, r'<button [^>]*>OPS-41 に寄せる</button>')

    def test_xrepo_ref_links_to_that_repo(self):
        f = render_page("table", put(ROW0 + ["refs"], ["example-org/billing#31", "#212"]))
        self.assertIn(a_tag("https://github.com/example-org/billing/issues/31", "example-org/billing#31")
                      + a_tag("https://github.com/example-org/shop/issues/212", "#212"), f)

    def test_trackers_without_ids_change_nothing(self):
        self.assertEqual(render_page("decide", put(["source", "trackers"], [OPS])), render_page("decide"))


ATTACKS =("</script><script>alert(1)</script>", "\"><img src=x onerror=alert(1)>", "`</code><b>`")


class Escaping(unittest.TestCase):
    """データと用語集の文字列は、要素にならず文字として出る。"""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def test_attack_strings_stay_text(self):
        a, b, c = ATTACKS
        with open(build.DEFAULT_GLOSSARY, encoding="utf-8") as fh:
            g = fh.read().replace("| `text.why` | 目的 |", "| `text.why` | <b>目的</b>" + a + " |")
        gpath = os.path.join(self.tmp, "glossary.md")
        with open(gpath, "w", encoding="utf-8") as fh:
            fh.write(g)
        mutate = both(put(["title"], a), put(["why"], b), put(CARD0 + ["blocks", 0, "points", 0], c + " " + a),
                      put(CARD0 + ["options", 1, "label"], b), put(["status"], "answered"),
                      put(["answers"], {"retry_policy": {"choice": "go", "note": a + b, "at": "2026-10-19T09:00:00Z"}}))
        f = render_page("decide", mutate, glossary=gpath)
        self.assertNotIn("<script>alert(1)", f)
        self.assertNotIn("<img src=x", f)
        self.assertNotIn("<b>", f)
        self.assertIn("&lt;/script&gt;&lt;script&gt;alert(1)&lt;/script&gt;", f)
        self.assertIn("<title>&lt;/script&gt;", f)
        self.assertIn("<code>&lt;/code&gt;&lt;b&gt;</code>", f)
        data = embedded(f)
        self.assertNotIn("<", data)
        self.assertIn(chr(92) + "u003c/script", data)
        self.assertEqual(json.loads(data)["title"], a)

    def test_table_strings_stay_text(self):
        # 列の見出し（th と data-label 属性）・欄の文字・trackers から作る URL（href 属性）
        a, b, c = ATTACKS
        mutate = both(put(["sections", 0, "columns", 3, "label"], b), put(ROW0 + ["what"], a),
                      put(["sections", 0, "rows", 1, "result"], c + " " + a),
                      put(TRACKER0 + ["url"], 'https://tracker.example.com/{id}"onmouseover="alert(1)'))
        f = render_page("table", mutate)
        self.assertNotIn("<script>alert(1)", f)
        self.assertNotIn("<img src=x", f)
        self.assertNotIn('"onmouseover="', f)
        self.assertIn("<th>&quot;&gt;&lt;img src=x onerror=alert(1)&gt;</th>", f)
        self.assertIn('data-label="&quot;&gt;&lt;img src=x onerror=alert(1)&gt;"', f)
        self.assertIn('href="https://tracker.example.com/OPS-41&quot;onmouseover=&quot;alert(1)"', f)
        self.assertIn("<code>&lt;/code&gt;&lt;b&gt;</code>", f)


class Contract(unittest.TestCase):
    """artifact の決まり（page contract）と、2つの出力の形。"""

    PAGES = (("decide", None), ("bundle", None), ("review", None), ("grasp", "grasp-body.html"), ("table", None), ("confirm", None),
             ("pick", None), ("board", None), ("approve", None), ("map-tabs", "map-tabs-body.html"), ("board-tabs", None))

    def pages(self):
        for name, body_file in self.PAGES:
            body = None
            if body_file:
                with open(os.path.join(EXAMPLES, body_file), encoding="utf-8") as fh:
                    body = fh.read()
            yield name, render_page(name, body=body)

    def test_fragment_has_no_document_skeleton(self):
        for name, f in self.pages():
            with self.subTest(page=name):
                self.assertIsNone(re.search(r"<!doctype|<html[\s>]|<head[\s>]|<body[\s>]", f, re.I))

    def test_title_is_in_first_8kb(self):
        for name, f in self.pages():
            with self.subTest(page=name):
                self.assertTrue(f.startswith("<title>"))
                self.assertLess(f.encode("utf-8").index(b"</title>"), 8192)

    def test_only_google_fonts_are_loaded(self):
        for name, f in self.pages():
            with self.subTest(page=name):
                loads = re.findall(r'<(?!a[\s>])[a-z]+\b[^>]*\b(?:src|href)\s*=\s*"([^"]*)"', f, re.I)
                self.assertTrue(loads)
                for u in loads:
                    self.assertTrue(u.startswith("https://fonts.googleapis.com/"), u)
                self.assertEqual(build.external_loads(f), [])

    def test_size_is_under_16mb(self):
        for name, f in self.pages():
            with self.subTest(page=name):
                self.assertLess(len(f.encode("utf-8")), 16 * 1024 * 1024)

    def test_standalone_only_wraps(self):
        for name, f in self.pages():
            with self.subTest(page=name):
                s = build.standalone(f)
                self.assertTrue(s.startswith(build.STANDALONE_HEAD))
                self.assertTrue(s.endswith(build.STANDALONE_TAIL))
                self.assertEqual(s[len(build.STANDALONE_HEAD):-len(build.STANDALONE_TAIL)], f)
                self.assertIn('<meta charset="utf-8">', build.STANDALONE_HEAD)

    def test_cli_outputs_differ_only_by_wrapping(self):
        tmp = tempfile.mkdtemp()
        try:
            a, b = os.path.join(tmp, "a.html"), os.path.join(tmp, "b.html")
            data = os.path.join(EXAMPLES, "decide.json")
            self.assertEqual(run_cli("build", data, "-o", a, "--now", NOW, "--tmux", "off")[0], 0)
            self.assertEqual(run_cli("build", data, "-o", b, "--now", NOW, "--tmux", "off", "--standalone")[0], 0)
            with open(a, encoding="utf-8") as fa, open(b, encoding="utf-8") as fb:
                self.assertEqual(build.standalone(fa.read()), fb.read())
        finally:
            shutil.rmtree(tmp)

    def test_theme_tokens(self):
        with open(build.CSS, encoding="utf-8") as fh:
            css = fh.read()
        root = re.search(r"^:root \{(.*?)^\}", css, re.S | re.M).group(1)
        defined = set(re.findall(r"(--[a-z0-9-]+):", root))
        dark_media = re.search(r'@media \(prefers-color-scheme: dark\) \{\s*:root:not\(\[data-theme="light"\]\) \{(.*?)\}', css, re.S)
        dark_attr = re.search(r':root\[data-theme="dark"\] \{(.*?)\}', css, re.S)
        self.assertIsNotNone(dark_media)
        self.assertIsNotNone(dark_attr)
        for block in (dark_media.group(1), dark_attr.group(1)):
            self.assertIn("color-scheme: dark", block)
            self.assertLessEqual(set(re.findall(r"(--[a-z0-9-]+):", block)), defined)
        self.assertEqual(set(re.findall(r"(--[a-z0-9-]+):", dark_media.group(1))),
                         set(re.findall(r"(--[a-z0-9-]+):", dark_attr.group(1))))
        # artifact の外で開いたときも hidden が効く（部品の display が hidden を上書きしない）。
        self.assertIn("[hidden] { display: none !important; }", css)
        body = re.search(r"^body \{(.*?)^\}", css, re.S | re.M).group(1)
        self.assertIn("background: var(--bg);", body)
        self.assertIn("padding-left: max(16px, env(safe-area-inset-left, 0px));", body)
        self.assertIn("padding-right: max(16px, env(safe-area-inset-right, 0px));", body)
        with open(os.path.join(EXAMPLES, "grasp-body.html"), encoding="utf-8") as fh:
            used = set(re.findall(r"var\((--[a-z0-9-]+)\)", css + fh.read()))
        self.assertEqual(used - defined, set())


def main_of(fragment):
    """部品が描く <main class="hp-main"> の中身を返す。"""
    start = fragment.index('<main class="hp-main">') + len('<main class="hp-main">')
    return fragment[start:fragment.index("</main>")]


# 部品が描く要素のうち、本文の素の要素の規則に当たりうるもの
BARE_TAGS = ("section", "h2", "h3", "p", "ul", "ol", "table", "pre")
GENERATED_PAGES = ("decide", "bundle", "review", "table", "confirm", "pick", "board", "approve", "board-tabs")


class BodyLooks(unittest.TestCase):
    """本文（--body）の素の要素の見た目と、本文で使える class の一覧。"""

    def test_listed_classes_are_defined_in_css(self):
        with open(os.path.join(SKILL, "SKILL.md"), encoding="utf-8") as fh:
            text = fh.read()
        sec = re.search(r"^## 本文（`--body`）の見た目\n(.*?)^## ", text, re.S | re.M).group(1)
        listed = set(re.findall(r"`(hp-[a-z0-9-]+)`", sec))
        self.assertGreaterEqual(len(listed), 10)
        defined = set()
        # 図の class（hp-diagram）は、図のあるページにだけ入る diagram.css が持つ
        for css in (build.CSS, build.DIAGRAM_CSS):
            with open(css, encoding="utf-8") as fh:
                defined |= set(re.findall(r"\.(hp-[a-z0-9-]+)", fh.read()))
        self.assertEqual(listed - defined, set())

    def test_bare_rules_only_touch_elements_without_class(self):
        # セレクター全体を :where() で包み（詳細度 0）、.hp-main の中の class を持たない要素だけに当てる。
        with open(build.CSS, encoding="utf-8") as fh:
            css = re.sub(r"/\*.*?\*/", "", fh.read(), flags=re.S)
        selectors = [s.strip() for s in re.findall(r"([^{}]*:not\(\[class\]\)[^{}]*)\{", css)]
        self.assertGreaterEqual(len(selectors), 9)
        # 表のセルは、表とセルの両方が class を持たないときだけ（class の付いたセルにも効かない）
        part_re = r"^\.hp-main (%s):not\(\[class\]\)( (th|td):not\(\[class\]\))?$" % "|".join(BARE_TAGS)
        for sel in selectors:
            with self.subTest(selector=sel):
                self.assertTrue(sel.startswith(":where(") and sel.endswith(")"))
                for part in sel[len(":where("):-1].split(","):
                    self.assertRegex(part.strip(), part_re)

    def test_generated_parts_do_not_meet_bare_rules(self):
        # 部品が .hp-main の中に描く要素は class を持つので、素の要素の規則は部品に効かない。
        for name in GENERATED_PAGES:
            with self.subTest(page=name):
                found = re.findall(r"<(%s)\b([^>]*)>" % "|".join(BARE_TAGS), main_of(render_page(name)))
                self.assertTrue(found)
                for tag, attrs in found:
                    self.assertIn('class="', attrs, tag)


class SkillMdExamples(unittest.TestCase):
    """SKILL.md に載せた JSON の例は、載せた形のまま検証を通る（部品・カード・送り元・保存される答え）。"""

    # カードの例の key -> 入れる見本（例の形に合った種別）
    CARD_EXAMPLES = {"intake_216": "confirm", "pick_tools": "pick", "notify_on_third": "decide"}

    def test_json_examples_validate(self):
        with open(os.path.join(SKILL, "SKILL.md"), encoding="utf-8") as fh:
            blocks = re.findall(r"^```json\n(.*?)^```", fh.read(), re.S | re.M)
        self.assertGreaterEqual(len(blocks), 3)
        for i, text in enumerate(blocks):
            with self.subTest(block=i, head=text[:40]):
                obj = json.loads(text)
                # 依頼したレビュー（request）は type の項目を持つので、部品の例より先に見分ける
                if "via" in obj:
                    d = example("review")
                    d["request"] = obj
                elif "tabs" in obj:
                    # タブの定義の例は、タブで分けた判断ボードの見本の tabs に入れる（部品の tab は見本のとおり）
                    d = example("board-tabs")
                    d["tabs"] = obj["tabs"]
                elif "type" in obj:
                    d = example("table")
                    d["sections"] = [obj]
                elif "options" in obj:
                    # カードの例は、例ごとに入れる見本を決めておく。例の中身（blocks があるか）から種別を推し量ると、
                    # 塊を持つ問いのカードの例を認識合わせの見本に入れてしまう
                    self.assertIn(obj["key"], self.CARD_EXAMPLES, "SKILL.md のカードの例は、入れる見本を CARD_EXAMPLES に書く")
                    d = example(self.CARD_EXAMPLES[obj["key"]])
                    d["sections"][0]["cards"] = [obj]
                elif "repo" in obj:
                    d = example("table")
                    d["source"] = obj
                elif "choice" in obj:
                    d = example("decide")
                    d["status"] = "answered"
                    d["answers"] = {obj["key"]: {k: obj[k] for k in ("choice", "note", "at")}}
                else:
                    self.fail("検査の知らない形の例である")
                self.assertEqual(build.validate(d), [])


class PrefixWordsAcrossTheFolder(unittest.TestCase):
    """書き方の決まり（札と番号の接頭辞）を、スキルのフォルダの見本と SKILL.md の例にも当てる。
    検査の壊したデータ（BROKEN）は、使わない書き方をわざと書いたものなので除く。"""

    def values(self, page):
        out = []
        for sec in page.get("sections", []):
            cards = sec.get("cards", []) + [c for g in sec.get("groups", []) for c in g["cards"]]
            out += [c["tag"] for c in cards if "tag" in c]
            no = [c["key"] for c in sec.get("columns", []) if c.get("type") == "no"]
            out += [r[no[0]] for r in sec.get("rows", []) if no and r.get(no[0])]
        return out

    def test_examples_and_skill_md_use_only_the_glossary_words(self):
        w = build.load_words(build.DEFAULT_GLOSSARY)
        prefixes = "|".join(re.escape(w[k]) for k in ("prefix.question", "prefix.candidate", "prefix.item"))
        ok = re.compile(r"(?:(?:%s)[1-9][0-9]*|%s)\Z" % (prefixes, re.escape(w["tag.approval"])))
        pages = [example(n) for n in sorted(f[:-5] for f in os.listdir(EXAMPLES) if f.endswith(".json"))]
        with open(os.path.join(SKILL, "SKILL.md"), encoding="utf-8") as fh:
            for text in re.findall(r"^```json\n(.*?)^```", fh.read(), re.S | re.M):
                obj = json.loads(text)
                if "via" in obj:
                    continue  # 依頼したレビューの例は札も番号も持たない
                pages.append({"sections": [obj] if "type" in obj else [{"cards": [obj]}] if "options" in obj else []})
        found = [v for page in pages for v in self.values(page)]
        self.assertTrue(found)
        for v in found:
            with self.subTest(value=v):
                self.assertTrue(ok.match(v) or build.ISSUE_TAG_RE.match(v), v)


class QuestionCardWriting(unittest.TestCase):
    """問いのカードの書き方（E-Q1〜E-Q3）の、通る形と、スキルのフォルダの見本と SKILL.md の例への当てはめ。"""

    def errors(self, mutate, base="decide"):
        d = copy.deepcopy(example(base))
        mutate(d)
        return [(code, path) for code, path, _ in build.validate(d)]

    def test_labels_with_content_pass(self):
        # 推奨の語で始まらない名前と、括弧書きの中の推奨の語は止めない（括弧書きの中は見ないので最後の形も通る）
        for label in ("非推奨 API を置き換える", "答えない（Q27 で推奨の形を選ぶ）", "答えない（Q27（推奨））", "実施する（推奨どおり）"):
            with self.subTest(label=label):
                self.assertEqual(self.errors(put(CARD0 + ["options", 0, "label"], label)), [])

    def test_question_titles_pass(self):
        for title in ("どう持つか（前の Q1 の続き）", "どれを試す？", "どれを試す?", "上限を決めるか（Q2 の続き）（急ぎ）", "どれにするか "):
            with self.subTest(title=title):
                self.assertEqual(self.errors(put(CARD0 + ["title"], title)), [])

    def test_confirm_titles_are_not_checked(self):
        self.assertEqual(self.errors(put(["sections", 0, "cards", 0, "title"], "タイムアウトの既定値"), base="confirm"), [])

    def test_approval_card_keeps_points_without_blocks(self):
        card = example("approve")["sections"][0]["cards"][-1]
        self.assertEqual(card["tag"], "承認")
        self.assertIn("points", card)
        self.assertNotIn("blocks", card)
        self.assertEqual(build.validate(example("approve")), [])

    def test_examples_and_skill_md_follow_the_writing(self):
        """見本と SKILL.md の例のすべての判定カードに、書き方の決まりを当てる（認識合わせと全体の承認のカードの例外つき）。"""
        w = build.load_words(build.DEFAULT_GLOSSARY)
        found = []  # (種別, カード)
        for name in sorted(f[:-5] for f in os.listdir(EXAMPLES) if f.endswith(".json")):
            page = example(name)
            for sec in page.get("sections", []):
                cards = sec.get("cards", []) + [c for g in sec.get("groups", []) for c in g["cards"]]
                found += [(page["kind"], c) for c in cards]
        with open(os.path.join(SKILL, "SKILL.md"), encoding="utf-8") as fh:
            for text in re.findall(r"^```json\n(.*?)^```", fh.read(), re.S | re.M):
                obj = json.loads(text)
                if "options" in obj and "via" not in obj:
                    found.append((SkillMdExamples.CARD_EXAMPLES[obj["key"]], obj))
        self.assertTrue(found)
        for kind, c in found:
            with self.subTest(card=c["key"]):
                for o in c["options"]:
                    rest = build.strip_parens(o["label"]).strip()
                    self.assertTrue(rest and not rest.startswith(w["recommend"]), o["label"])
                if kind == "confirm":
                    continue
                self.assertTrue(build.is_question(c["title"]), c["title"])
                if kind == "approve" and c.get("tag") == w["tag.approval"]:
                    continue
                self.assertNotIn("points", c)
                titles = [b["title"] for b in c["blocks"]]
                self.assertEqual(titles[:2], [w["block.ask"], w["block.recommend"]])
                if w["block.alternatives"] in titles:
                    self.assertEqual(titles.index(w["block.alternatives"]), 2)


class ExternalLoads(unittest.TestCase):
    """E-B1: 完成した HTML の外部の読み込み（--body から入ったものを含む）。"""

    def check(self, body, n):
        f = render_page("grasp", body=body)
        got = build.external_loads(f)
        self.assertEqual([(c, p) for c, p, _ in got], [("E-B1", "html")] * n, got)

    def test_external_script_in_body(self):
        self.check('<script src="https://evil.example/x.js"></script>', 1)

    def test_css_import_in_body(self):
        self.check('<style>@import "https://evil.example/x.css";</style>', 1)

    def test_css_url_in_style_attribute(self):
        self.check('<div style="background:url(https://evil.example/a.png)"></div>', 1)

    def test_allowed_loads(self):
        self.check('<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter">'
                   '<img src="data:image/png;base64,AAAA" alt="">', 0)

    def test_srcset_and_svg_images(self):
        self.check('<img srcset="data:image/png;base64,AAAA 1x, https://evil.example/a.png 2x" alt="">', 1)
        self.check('<link rel="preload" as="image" imagesrcset="https://evil.example/a.png 1x">', 1)
        self.check('<svg><image href="https://evil.example/a.svg"/></svg>', 1)
        self.check('<svg><image xlink:href="https://evil.example/a.svg"/></svg>', 1)
        self.check('<script src="//evil.example/x.js"></script>', 1)
        self.check('<base href="https://evil.example/">', 1)

    def test_quoted_greater_than_does_not_end_the_tag(self):
        self.check('<img alt=">" src="https://evil.example/a.png">', 1)
        self.check("<img alt='a>b' srcset='https://evil.example/a.png 1x'>", 1)

    def test_css_urls_without_url_function(self):
        self.check('<style>.x { background-image: image-set("https://evil.example/a.png" 1x); }</style>', 1)
        self.check('<div style="background: url(//evil.example/a.png)"></div>', 1)

    def test_empty_style_attribute(self):
        # mermaid-cli の SVG は style="" を多く持つ。空の style で落ちず、ほかの style の URL は見る
        self.check('<p style="">a</p><p style=\'\'>b</p>', 0)
        self.check('<p style="">a</p><div style="background:url(https://evil.example/a.png)"></div>', 1)

    def test_links_and_fragments_are_not_loads(self):
        self.check('<a href="https://evil.example/">リンク</a><svg><use href="#icon"/></svg>'
                   '<svg><image href="data:image/svg+xml;base64,AAAA"/></svg>', 0)

    def test_url_written_as_text_is_not_a_load(self):
        f = render_page("decide", put(["why"], "url(https://evil.example/a.png) と書いた文"))
        self.assertEqual(build.external_loads(f), [])

    def test_cli_refuses_to_write(self):
        tmp = tempfile.mkdtemp()
        try:
            body = os.path.join(tmp, "b.html")
            with open(body, "w", encoding="utf-8") as fh:
                fh.write('<script src="https://evil.example/x.js"></script>')
            out = os.path.join(tmp, "o.html")
            rc, _, err = run_cli("build", os.path.join(EXAMPLES, "grasp.json"), "--body", body, "-o", out, "--tmux", "off")
            self.assertEqual(rc, 1)
            self.assertIn("E-B1 html: 許していない外部の読み込みがある（<script src>: https://evil.example/x.js）", err)
            self.assertFalse(os.path.exists(out))
        finally:
            shutil.rmtree(tmp)


class GlossaryReachesEveryOutput(unittest.TestCase):
    """用語集の1行を直すと、静的に描く文字・JS が使う文字の両方が変わる。"""

    def test_changed_words(self):
        tmp = tempfile.mkdtemp()
        try:
            with open(build.DEFAULT_GLOSSARY, encoding="utf-8") as fh:
                g = fh.read()
            g = g.replace("| `status.awaiting` | 回答待ち {n} 件 |", "| `status.awaiting` | 答え待ち {n} 件 |")
            g = g.replace("| `evidence.verified` | 確かめた |", "| `evidence.verified` | 確認済み |")
            g = g.replace("| `text.reply_heading` | 「{title}」への答え（版 {time}） |",
                          "| `text.reply_heading` | 「{title}」の返事（{time}） |")
            path = os.path.join(tmp, "glossary.md")
            with open(path, "w", encoding="utf-8") as fh:
                fh.write(g)
            f = render_page("decide", glossary=path)
            self.assertEqual(dict(meta_of(f))["状態"], "答え待ち 3 件")
            self.assertIn(">確認済み</span>", f)
            labels = json.loads(embedded(f))["labels"]
            self.assertEqual(labels["status.awaiting"], "答え待ち {n} 件")
            self.assertEqual(labels["text.reply_heading"], "「{title}」の返事（{time}）")
        finally:
            shutil.rmtree(tmp)


class ElementIds(unittest.TestCase):
    """カードと選択肢の key がどう組み合わさっても、要素の id は重ならない。"""

    def ids(self, f):
        return re.findall(r'\bid="([^"]*)"', f)

    def test_ids_are_unique_in_every_example(self):
        for name, body in (("decide", None), ("bundle", None), ("review", None), ("table", None), ("confirm", None), ("pick", None),
                           ("board", None), ("approve", None), ("board-tabs", None), ("map-tabs", example_body("map-tabs-body.html"))):
            with self.subTest(page=name):
                ids = self.ids(render_page(name, body=body))
                self.assertEqual(len(ids), len(set(ids)))

    def test_hyphenated_keys_do_not_collide(self):
        cards = [
            {"key": "a-b", "title": "1か", "recommend": "c", "reason": "r", "blocks": QUESTION_BLOCKS,
             "options": [{"key": "c", "label": "C"}, {"key": "d", "label": "D"}]},
            {"key": "a", "title": "2か", "recommend": "b-c", "reason": "r", "blocks": QUESTION_BLOCKS,
             "options": [{"key": "b-c", "label": "BC"}, {"key": "e", "label": "E"}]},
        ]
        f = render_page("decide", put(["sections", 0, "cards"], cards))
        ids = self.ids(f)
        self.assertEqual(len(ids), len(set(ids)), [i for i in ids if ids.count(i) > 1])
        self.assertIn('id="hp-opt-a-b.c"', f)
        self.assertIn('id="hp-opt-a.b-c"', f)

    def test_fold_ids_do_not_collide(self):
        # 開閉の要素（hp-fold-<key>）と答えの行（hp-fold-<key>.ans）は、key が ans- で始まっても重ならない
        for first, second in (("ans-x", "x"), ("x", "ans-x")):
            with self.subTest(order=(first, second)):
                f = render_page("decide", both(put(CARD0 + ["key"], first), put(CARD1 + ["key"], second)))
                ids = self.ids(f)
                self.assertEqual(len(ids), len(set(ids)), [i for i in ids if ids.count(i) > 1])


def card_keys_of(d):
    """データの判定カードの key を、ページの順に返す（節のカードと束の group のカード）。"""
    out = []
    for sec in d["sections"]:
        if sec["type"] == "decisions":
            out.extend(c["key"] for c in sec["cards"])
        elif sec["type"] == "bundle":
            out.extend(c["key"] for g in sec["groups"] for c in g["cards"])
    return out


def option_buttons(fragment):
    """選択肢のボタンを、ページの順に {カードの key: [選択肢の key]} で返す。"""
    out = {}
    for card, opt in re.findall(r'<button type="button" class="hp-opt[^"]*" id="hp-opt-([a-z0-9_-]+)\.([a-z0-9_-]+)"', fragment):
        out.setdefault(card, []).append(opt)
    return out


class AddedOptions(unittest.TestCase):
    """build.py がすべての判定カードに足す「任せる（推奨でよい）」と「判断できない」（#755）。

    データには書かず、書き手の選択肢のあとに _delegate・_cannot_judge の順で足す。検証・描画・ページの JS に渡す
    選択肢は同じ並びになる。「選択肢は2つ以上」と推奨は書き手の選択肢だけで見る（BROKEN の c2_one_option・c3_recommend_delegate）。
    書き手がこの2つの key を書けば形の検査で止まる（BROKEN の c2_option_key_cannot_judge・c2_option_key_delegate）。"""

    ADDED = [build.DELEGATE, build.CANNOT_JUDGE]
    AT = "2026-10-24T10:00:00Z"
    # 判定カードを持つ見本と、レビューのページに判定カードを足したもの
    PAGES = (("decide", None), ("pick", None), ("confirm", None), ("approve", None), ("bundle", None), ("board", None),
             ("board-tabs", None), ("review", append(["sections"], CONFIRM_SEC)))

    def test_constants(self):
        self.assertEqual((build.DELEGATE, build.CANNOT_JUDGE), ("_delegate", "_cannot_judge"))
        for k in self.ADDED:
            self.assertIsNone(build.KEY_RE.match(k))  # 書き手の key の形の外にある

    def test_every_card_of_every_kind_gets_both_after_the_writers_options(self):
        L = build.load_glossary(build.DEFAULT_GLOSSARY)
        kinds = set()
        for name, mutate in self.PAGES:
            with self.subTest(page=name):
                d = copy.deepcopy(example(name))
                if mutate:
                    mutate(d)
                kinds.add(d["kind"])
                f = render_page(name, mutate)
                buttons = option_buttons(f)
                data_cards = {c["key"]: c for c in json.loads(embedded(f))["cards"]}
                v = build.Validator(False, build.load_words(build.DEFAULT_GLOSSARY))
                v.page(d)
                keys = card_keys_of(d)
                self.assertTrue(keys)
                self.assertEqual(sorted(buttons), sorted(keys))
                for c in (c for sec in d["sections"] if sec["type"] in ("decisions", "bundle")
                          for c in (sec["cards"] if sec["type"] == "decisions" else [x for g in sec["groups"] for x in g["cards"]])):
                    want = [o["key"] for o in c["options"]] + self.ADDED
                    # 描画（ボタンの並び）・ページの JS に渡す選択肢・検証の選択肢が同じ並びで、足す2つは1つずつ
                    self.assertEqual(buttons[c["key"]], want)
                    self.assertEqual([o["key"] for o in data_cards[c["key"]]["options"]], want)
                    self.assertEqual(v.card_options[c["key"]], want)
                    self.assertEqual([o["label"] for o in data_cards[c["key"]]["options"]][-2:],
                                     [L["text.delegate"], L["text.cannot_judge"]])
        self.assertEqual(kinds, {"approve", "pick", "confirm", "bundle", "board", "review"})

    def test_added_buttons_have_no_kind_color(self):
        f = render_page("decide")
        for k in self.ADDED:
            self.assertEqual(len(re.findall(r'class="hp-opt k-plain" id="hp-opt-[a-z0-9_-]+\.%s"' % k, f)), 3)

    def test_collected_answers_accept_both(self):
        # check --answers（保存先の文書の写し）は、どちらも受け付ける
        ans = {"retry_policy": {"choice": "_cannot_judge", "note": "", "at": self.AT},
               "alert_rule": {"choice": "_delegate", "note": "", "at": self.AT}}
        errors, ignored = build.check_collected(example("decide"), ans)
        self.assertEqual((errors, ignored), ([], 0))

    def test_collected_cannot_judge_on_a_selection_card_skips_the_row_count(self):
        # 「判断できない」を選んだ選び方のカードの行は回収しないので、上限を超えていても止めない。推奨を選べば止める
        rows = {"trial_shops_pick--%d" % n: {"choice": "pick", "note": "", "at": self.AT} for n in (1, 2, 3)}
        for choice, want in (("_cannot_judge", []), ("_delegate", ["E-A1"]), ("chosen", ["E-A1"])):
            with self.subTest(choice=choice):
                ans = dict(rows, trial_shops_pick={"choice": choice, "note": "", "at": self.AT})
                errors, _ = build.check_collected(example("board"), ans)
                self.assertEqual([c for c, _, _ in errors], want)

    def test_answered_page_keeps_delegate_and_folds_it_as_an_answer(self):
        # 「任せる」は答えなので、回答済みのページの answers に残ってよく、畳んだ行は答えとして出る
        f = render_page("decide", both(put(["status"], "answered"), put(["answers"], {
            "retry_policy": {"choice": "_delegate", "note": "", "at": self.AT}})))
        self.assertIn('id="hp-opt-retry_policy._delegate" aria-pressed="true" disabled', f)
        self.assertIn('<span class="hp-fold-ans" id="hp-fold-retry_policy.ans">答え: 任せる（推奨でよい）</span>', f)
        self.assertRegex(f, r'<details class="hp-fold" id="hp-fold-retry_policy">')  # 畳んで描く（open が無い）

    def test_folded_line_for_cannot_judge(self):
        # 検証を通さずに描いたときだけ来る分かれ。page.js と同じ文になる
        d = example("decide")
        r = build.Renderer(d, build.load_glossary(build.DEFAULT_GLOSSARY), build.parse_now(NOW), None,
                           build.load_words(build.DEFAULT_GLOSSARY))
        self.assertEqual(r.folded_answer(d["sections"][0]["cards"][0], "_cannot_judge"), "説明を待っています")

    def test_button_ids_do_not_collide_with_lookalike_keys(self):
        # 足す選択肢の id（hp-opt-<カード>._delegate）は、似た名前のカードと選択肢の組と重ならない
        # （knowledge item 01M5PTAXJ7H0WFZ5C83HXD4RZ4）
        def card(key, opts):
            return {"key": key, "title": key + "で進めるか", "recommend": opts[0], "blocks": QUESTION_BLOCKS,
                    "options": [{"key": o, "label": "選択肢 " + o} for o in opts]}
        cards = [card("x", ["delegate", "cannot_judge"]), card("x_", ["delegate", "cannot_judge"]),
                 card("x-", ["d", "delegate_"]), card("delegate", ["x", "cannot_judge"]), card("x_delegate", ["a", "b"])]
        f = render_page("decide", put(["sections", 0, "cards"], cards))
        ids = re.findall(r'\bid="([^"]*)"', f)
        self.assertEqual(len(ids), len(set(ids)), [i for i in ids if ids.count(i) > 1])
        for c in cards:
            for k in self.ADDED:
                self.assertEqual(ids.count("hp-opt-%s.%s" % (c["key"], k)), 1)

    def test_page_js_uses_the_same_key(self):
        # page.js は "pick" と同じく key を文字列で持つ。build.py の定数と同じ値であること
        with open(build.JS, encoding="utf-8") as fh:
            self.assertIn('var CANNOT_JUDGE = "%s";' % build.CANNOT_JUDGE, fh.read())

    def test_glossary_labels_pass_the_option_name_rule(self):
        # 足す選択肢の名前も、書き手の選択肢の名前と同じ決まり（E-Q2: 括弧書きの外が空でなく、推奨の語で始まらない）に沿う
        L = build.load_glossary(build.DEFAULT_GLOSSARY)
        for k in ("text.delegate", "text.cannot_judge"):
            rest = build.strip_parens(L[k]).strip()
            self.assertTrue(rest)
            self.assertFalse(rest.startswith(L["recommend"]))


class AnsweredPage(unittest.TestCase):
    def render(self):
        return render_page("decide", both(put(["status"], "answered"), put(["answers"], {
            "retry_policy": {"choice": "go", "note": "上限は5回にしたい", "at": "2026-10-19T09:00:00Z"},
            "rollout": {"choice": "stage", "note": "", "at": "2026-10-19T09:01:00Z"}})))

    def test_inputs_are_locked_and_show_collected_answers(self):
        f = self.render()
        buttons = re.findall(r'<button type="button" class="hp-opt[^"]*" id="hp-opt-([a-z0-9_-]+)\.([a-z0-9_-]+)" aria-pressed="(true|false)"( disabled)?>', f)
        # 書き手の選択肢7つに、build.py が足す2つ（任せる・判断できない）をカード3枚ぶん足して13（#755）
        self.assertEqual(len(buttons), 13)
        self.assertTrue(all(b[3] == " disabled" for b in buttons))
        self.assertEqual(sorted((b[0], b[1]) for b in buttons if b[2] == "true"), [("retry_policy", "go"), ("rollout", "stage")])
        self.assertEqual(f.count('<p class="hp-unanswered">未回答</p>'), 1)
        self.assertRegex(f, r'<textarea class="hp-note" id="hp-note-retry_policy"[^>]* disabled>上限は5回にしたい</textarea>')
        self.assertIn('<p class="hp-notice">', f)
        self.assertNotIn('id="hp-store"', f)
        self.assertNotIn('id="hp-reply"', f)
        self.assertEqual(json.loads(embedded(f))["answers"]["retry_policy"]["choice"], "go")

    def test_awaiting_page_is_open(self):
        f = render_page("decide")
        self.assertNotIn(" disabled", f)
        self.assertIn('id="hp-store"', f)
        self.assertIn('id="hp-reply" hidden', f)
        self.assertIsNone(json.loads(embedded(f))["answers"])


class Reason(unittest.TestCase):
    """根拠を書かないカードには根拠の行が出ず、推奨の行と選択肢はそのまま出る。"""

    def test_card_without_reason_has_no_reason_line(self):
        f = render_page("decide", drop(CARD0 + ["reason"]))
        card = re.search(r'<article class="hp-card" id="hp-card-retry_policy">(.*?)</article>', f, re.S).group(1)
        self.assertNotIn("hp-reason", card)
        self.assertIn('<p class="hp-rec"><span class="hp-chip hp-chip-rec">推奨</span><span class="hp-rec-choice">冪等キーを付けて3回までにする</span></p>', card)
        self.assertEqual(f.count('<p class="hp-reason">'), 2)

    def test_reply_and_saved_data_do_not_carry_reason(self):
        f = render_page("decide", drop(CARD0 + ["reason"]))
        self.assertEqual(json.loads(embedded(f))["cards"], json.loads(embedded(render_page("decide")))["cards"])


class Blocks(unittest.TestCase):
    """カードの小見出し付きの要点の塊。"""

    def test_blocks_follow_points_with_a_lower_heading(self):
        f = render_page("confirm")
        card = re.search(r'<article class="hp-card" id="hp-card-intake_216">(.*?)</article>', f, re.S).group(1)
        self.assertEqual(re.findall(r'<h4 class="hp-block-title">(.*?)</h4>', card),
                         ["この issue でやること", "issue に書いていないが要ること", "どの観点で見たか"])
        self.assertNotIn('<p class="hp-reason">', card)
        self.assertNotIn('<p class="hp-lbl">要点</p>', card)
        self.assertIn(a_tag(TRACKER_URL + "OPS-42", "OPS-42"), card)
        self.assertIn('<span class="hp-chip hp-ev-guess">推測</span>', card)

    def test_points_come_before_blocks(self):
        f = render_page("confirm", put(["sections", 0, "cards", 0, "points"], ["先に読む要点"]))
        card = re.search(r'<article class="hp-card" id="hp-card-intake_216">(.*?)</article>', f, re.S).group(1)
        self.assertLess(card.index("先に読む要点"), card.index('class="hp-block"'))

    def test_heading_level_follows_the_card_title_in_a_bundle(self):
        blocks = [{"title": "何を決めるか", "points": ["#31 を見る"]}, {"title": "推奨の中身", "points": ["中身"]}]
        f = render_page("bundle", put(GROUP0 + ["cards", 0, "blocks"], blocks))
        self.assertIn('<h5 class="hp-block-title">何を決めるか</h5>', f)
        self.assertIn(a_tag("https://github.com/example-org/billing/issues/31", "#31") + " を見る", f)

    def test_block_strings_stay_text(self):
        a, b, c = ATTACKS
        f = render_page("confirm", both(put(BLOCK0 + ["title"], b), put(BLOCK0 + ["points", 0], c + " " + a)))
        self.assertNotIn("<script>alert(1)", f)
        self.assertNotIn("<img src=x", f)
        self.assertIn('<h4 class="hp-block-title">&quot;&gt;&lt;img src=x onerror=alert(1)&gt;</h4>', f)
        self.assertIn("<code>&lt;/code&gt;&lt;b&gt;</code>", f)

    def test_saved_data_does_not_carry_blocks(self):
        cards = json.loads(embedded(render_page("confirm")))["cards"]
        self.assertEqual([sorted(c) for c in cards], [["key", "options"], ["key", "options"]])


class SaveCode(unittest.TestCase):
    """保存のコード（page.js）と埋め込みのデータは、答える部品のあるページにだけ入る。"""

    def test_pages_with_answer_parts_carry_the_save_code(self):
        with open(build.JS, encoding="utf-8") as fh:
            js = fh.read().rstrip("\n")
        for name in ("decide", "bundle", "confirm", "pick", "board", "approve"):
            with self.subTest(page=name):
                f = render_page(name)
                self.assertEqual(f.count("<script"), 2)
                self.assertIn("<script>\n%s\n</script>" % js, f)
                self.assertIsInstance(json.loads(embedded(f))["cards"], list)

    def test_pages_without_answer_parts_have_no_scripts(self):
        with open(os.path.join(EXAMPLES, "grasp-body.html"), encoding="utf-8") as fh:
            body = fh.read()
        for name, b in (("review", None), ("grasp", body), ("table", None)):
            with self.subTest(page=name):
                f = render_page(name, body=b)
                self.assertNotIn("<script", f)
                self.assertNotIn("claude.use", f)
                self.assertNotIn('id="hp-data"', f)

    def test_a_card_added_to_a_reading_page_brings_the_save_code(self):
        card = example("decide")["sections"][0]
        f = render_page("review", lambda d: d["sections"].append(card))
        self.assertEqual(f.count("<script"), 2)
        self.assertIn("claude.use", f)


class _Elements(html.parser.HTMLParser):
    """描いた断片から、id のある要素の初めの状態（隠す・押せる・チェック・class）を集める。"""

    VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}

    def __init__(self):
        super().__init__()
        self.found = {}
        self.stack = []  # 開いている要素の (タグ, id)。中にある要素の祖先の id を記録する（偽の contains に使う）

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if "id" in a:
            self.found[a["id"]] = {"tag": tag, "className": a.get("class") or "", "hidden": "hidden" in a,
                                   "disabled": "disabled" in a, "checked": "checked" in a, "open": "open" in a,
                                   "ancestors": [i for _, i in self.stack if i]}
        if tag not in self.VOID:
            self.stack.append((tag, a.get("id")))

    def handle_endtag(self, tag):
        for i in range(len(self.stack) - 1, -1, -1):
            if self.stack[i][0] == tag:
                del self.stack[i:]
                break


# page.js を node で走らせる台。document は getElementById だけを持つ偽物で、要素は描いた断片から作る。
# 保存先（window.claude）は検査ごとの setup が作り、after が操作して結果を返す。setup から after へ渡す値は global に置く。
PAGE_DRIVER = r"""
const input = JSON.parse(require("fs").readFileSync(0, "utf8"));
const els = {};
for (const [id, a] of Object.entries(input.elements)) {
  els[id] = { id: id, tagName: a.tag, className: a.className, hidden: a.hidden, disabled: a.disabled, checked: a.checked, open: a.open,
    textContent: "", value: "", attrs: {}, handlers: {}, ancestors: a.ancestors,
    contains(o) { return !!o && (o === this || (o.ancestors || []).indexOf(this.id) >= 0); },
    setAttribute(k, v) { this.attrs[k] = String(v); },
    addEventListener(t, f) { (this.handlers[t] = this.handlers[t] || []).push(f); },
    focus() {}, select() {},
    fire(t) { (this.handlers[t] || []).forEach(function (f) { f({}); }); } };
}
els["hp-data"].textContent = input.data;
global.window = global;
global.document = { getElementById: function (id) { return els[id] || null; }, activeElement: null };
const log = { writes: [] };
const tick = function (n) { let p = Promise.resolve(); for (let i = 0; i < (n || 20); i += 1) { p = p.then(function () { return new Promise(function (r) { setTimeout(r, 0); }); }); } return p; };
function fakeDb(subscribe, fail) {
  const col = {
    doc: function (k) { return {
      update: function (patch) { log.writes.push(k + " " + JSON.stringify(patch.choice)); const e = new Error("missing"); e.code = "invalid_argument"; return Promise.reject(e); },
      set: function (obj) { log.writes.push(k + " " + JSON.stringify(obj.choice)); return fail ? Promise.reject(new Error("down")) : Promise.resolve(); } }; },
    onSnapshot: function (onSnap, onErr) { return subscribe(onSnap, onErr); }
  };
  return { collection: function () { return col; } };
}
let openDb = null;
function useDb(subscribe, fail) {
  window.claude = { use: function () { return new Promise(function (r) { openDb = function () { r(fakeDb(subscribe, fail)); }; }); } };
}
(async function () {
  eval(input.setup);
  eval(input.js);
  const out = await (new (Object.getPrototypeOf(async function () {}).constructor)("els", "log", "tick", "openDb", input.after))(els, log, tick, function () { openDb(); });
  process.stdout.write(JSON.stringify(out));
  process.exit(0);
})().catch(function (e) { process.stderr.write(String(e && e.stack || e)); process.exit(1); });
"""


@unittest.skipUnless(shutil.which("node"), "node が無い環境では page.js の振る舞いを確かめない")
class PageScript(unittest.TestCase):
    """page.js の振る舞いを、偽物の document と保存先で確かめる。

    保存先の購読（onSnapshot）が投げるか、最初の答えより先に失敗を返すと、保存できない表示にして
    一覧の行のチェックを押せるようにし、書き込みを始めない。最初の答えのあとの失敗は今までどおり。
    行の保存の成否は、その行の印に出る。"""

    STATE = """
      const boxes = Object.keys(els).filter(function (k) { return k.indexOf("hp-pick-") === 0; });
      return { store: els["hp-store"] ? els["hp-store"].textContent : null,
               reply_hidden: els["hp-reply"].hidden,
               rows_locked: boxes.filter(function (k) { return els[k].disabled; }).length,
               rows: boxes.length, writes: log.writes,
               saved2: els["hp-saved-pick_tools--2"] ? [els["hp-saved-pick_tools--2"].textContent, els["hp-saved-pick_tools--2"].className] : null };
    """
    # 保存先が開く前にカードの選択肢を押しておく（開いたあとの書き込みの有無を見るため）
    BEFORE_OPEN = 'els["hp-opt-pick_tools.chosen"].fire("click"); openDb(); await tick();'

    def run_page(self, setup, after, name="pick", mutate=None):
        f = render_page(name, mutate)
        parser = _Elements()
        parser.feed(f)
        with open(build.JS, encoding="utf-8") as fh:
            js = fh.read()
        payload = {"elements": parser.found, "data": html.unescape(embedded(f)), "js": js, "setup": setup, "after": after}
        p = subprocess.run(["node", "-e", PAGE_DRIVER], input=json.dumps(payload), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           universal_newlines=True, encoding="utf-8", timeout=60)
        self.assertEqual(p.returncode, 0, p.stderr)
        return json.loads(p.stdout)

    def labels(self):
        return build.load_glossary(build.DEFAULT_GLOSSARY)

    def assert_unavailable(self, out):
        self.assertEqual(out["store"], self.labels()["text.store_unavailable"])
        self.assertFalse(out["reply_hidden"])
        self.assertEqual((out["rows"], out["rows_locked"]), (6, 0))

    def test_rows_wait_for_the_first_answer_and_then_unlock(self):
        # 比べの元: 購読が答えを返すまでは押せず、返すと押せて、先に押したカードを書く
        out = self.run_page("useDb(function (onSnap) { global.deliver = onSnap; });",
                            self.BEFORE_OPEN + "const before = els['hp-pick-pick_tools--1'].disabled; deliver({docs: []}); await tick();"
                            + "const s = (function () {" + self.STATE + "})(); s.before = before; return s;")
        self.assertTrue(out["before"])
        self.assertEqual(out["rows_locked"], 0)
        self.assertEqual(out["store"], "")
        self.assertEqual(out["writes"], ['pick_tools "chosen"', 'pick_tools "chosen"'])

    def test_subscription_that_throws_shows_unavailable_and_writes_nothing(self):
        out = self.run_page('useDb(function () { throw new Error("blocked"); });', self.BEFORE_OPEN + self.STATE)
        self.assert_unavailable(out)
        self.assertEqual(out["writes"], [])

    def test_error_callback_before_the_first_answer_shows_unavailable_and_writes_nothing(self):
        out = self.run_page('useDb(function (onSnap, onErr) { onErr(new Error("denied")); });', self.BEFORE_OPEN + self.STATE)
        self.assert_unavailable(out)
        self.assertEqual(out["writes"], [])

    def test_late_error_callback_before_the_first_answer_unlocks_the_rows(self):
        # 購読がいったん返り、答えより先に失敗が届く。書き込みはすでに始まっているが、行は押せるようになる
        out = self.run_page('useDb(function (onSnap, onErr) { global.fail = onErr; });',
                            self.BEFORE_OPEN + "fail(new Error('denied')); await tick();" + self.STATE)
        self.assert_unavailable(out)

    def test_error_after_the_first_answer_keeps_saving(self):
        out = self.run_page('useDb(function (onSnap, onErr) { onSnap({docs: []}); global.fail = onErr; });',
                            "openDb(); await tick(); fail(new Error('lost')); await tick();"
                            "const b = els['hp-pick-pick_tools--2']; b.checked = true; b.fire('change'); await tick();" + self.STATE)
        self.assertEqual(out["store"], self.labels()["text.store_failed"])
        self.assertFalse(out["reply_hidden"])
        self.assertEqual(out["rows_locked"], 0)
        self.assertEqual(out["writes"], ['pick_tools--2 "pick"', 'pick_tools--2 "pick"'])

    def test_row_save_result_shows_on_the_row(self):
        L = self.labels()
        pick2 = "const b = els['hp-pick-pick_tools--2']; b.checked = true; b.fire('change'); await tick();"
        ok = self.run_page("useDb(function (onSnap) { onSnap({docs: []}); });", "openDb(); await tick();" + pick2 + self.STATE)
        self.assertEqual(ok["saved2"], [L["text.store_saved"], "hp-saved is-ok"])
        bad = self.run_page("useDb(function (onSnap) { onSnap({docs: []}); }, true);", "openDb(); await tick();" + pick2 + self.STATE)
        self.assertEqual(bad["saved2"], [L["text.store_failed"], "hp-saved is-bad"])
        self.assertFalse(bad["reply_hidden"])

    # 畳む表示: 保存先の最初の答えで、答えのあるカードだけを1回畳む
    FOLD_STATE = """
      return { retry: els["hp-fold-retry_policy"].open, alert: els["hp-fold-alert_rule"].open, rollout: els["hp-fold-rollout"].open,
               ans: els["hp-fold-retry_policy.ans"].textContent, ans_alert: els["hp-fold-alert_rule.ans"].textContent };
    """

    @staticmethod
    def doc(key, choice, note=""):
        return '{id: "%s", data: function () { return {key: "%s", choice: "%s", note: "%s", at: "2026-10-24T09:00:00Z"}; }}' % (key, key, choice, note)

    def test_first_answer_folds_answered_cards_only(self):
        out = self.run_page("useDb(function (onSnap) { global.deliver = onSnap; });",
                            "openDb(); await tick(); deliver({docs: [%s]}); await tick();"
                            "deliver({docs: [%s, %s]}); await tick();" % (self.doc("retry_policy", "go"), self.doc("retry_policy", "go"),
                                                                         self.doc("alert_rule", "every"))
                            + self.FOLD_STATE, name="decide")
        # 最初の答えにあった retry_policy だけが畳まれ、あとから届いた alert_rule は開いたまま。答えの行の文字は答えに合う
        self.assertEqual((out["retry"], out["alert"], out["rollout"]), (False, True, True))
        self.assertEqual(out["ans"], "答え: 冪等キーを付けて3回までにする")
        self.assertEqual(out["ans_alert"], "答え: 毎回通知する")

    def test_tab_counts_follow_the_answers(self):
        # タブの名前の横の件数（#558）。隠れたタブのカードに保存先から答えが届く・choice が null に戻る・0件で隠れる
        state = """
          const n = els["hp-tab-now.n"];
          return [n.textContent, n.hidden];
        """
        keys = ("rollback_window", "notify_users", "on_call", "trial_shops_pick")
        opts = ("week", "three", "two", "chosen")
        out = self.run_page("useDb(function (onSnap) { global.deliver = onSnap; });",
                            "openDb(); await tick(); const a = (function () {" + state + "})();"
                            "deliver({docs: [%s]}); await tick(); const b = (function () {" % ", ".join(
                                self.doc(k, o) for k, o in zip(keys, opts)) + state + "})();"
                            "deliver({docs: [%s]}); await tick(); const c = (function () {" % self.doc(keys[0], "x").replace('"x"', "null") + state + "})();"
                            "return [a, b, c];", name="board", mutate=board_tabs)
        awaiting = self.labels()["status.awaiting"]
        self.assertEqual(out, [[awaiting.replace("{n}", "4"), False], [awaiting.replace("{n}", "0"), True],
                               [awaiting.replace("{n}", "1"), False]])

    def test_cards_touched_before_the_first_answer_stay_open(self):
        out = self.run_page("useDb(function (onSnap) { global.deliver = onSnap; });",
                            "els['hp-opt-retry_policy.fix'].fire('click');"
                            "const ta = els['hp-note-rollout']; ta.value = '先に書いた補足'; ta.fire('input');"
                            "openDb(); await tick(); deliver({docs: [%s, %s, %s]}); await tick();"
                            % (self.doc("retry_policy", "fix"), self.doc("rollout", "stage", "先に書いた補足"), self.doc("alert_rule", "go"))
                            + self.FOLD_STATE, name="decide")
        # 手元で選んだカードと補足を書いたカードは、保存先に答えがあっても畳まない（保存先の答えは手元の書き込みが届いたもの）。
        # 手を付けていない alert_rule だけ畳む
        self.assertEqual((out["retry"], out["rollout"], out["alert"]), (True, True, False))
        self.assertEqual(out["ans"], "答え: 直してほしい（補足欄に）")

    def test_card_with_a_focused_note_stays_open(self):
        # 補足欄を選んでいる（まだ書いていない）カードは、最初の答えで畳まない
        out = self.run_page("useDb(function (onSnap) { global.deliver = onSnap; });",
                            "openDb(); await tick(); document.activeElement = els['hp-note-retry_policy'];"
                            "deliver({docs: [%s, %s]}); await tick();" % (self.doc("retry_policy", "go"), self.doc("alert_rule", "go"))
                            + self.FOLD_STATE, name="decide")
        self.assertEqual((out["retry"], out["alert"]), (True, False))

    def test_card_with_a_focused_button_stays_open(self):
        # キーボードで選択肢のボタンにフォーカスがある（まだ押していない）カードも、最初の答えで畳まない
        out = self.run_page("useDb(function (onSnap) { global.deliver = onSnap; });",
                            "openDb(); await tick(); document.activeElement = els['hp-opt-retry_policy.fix'];"
                            "deliver({docs: [%s, %s]}); await tick();" % (self.doc("retry_policy", "go"), self.doc("alert_rule", "go"))
                            + self.FOLD_STATE, name="decide")
        self.assertEqual((out["retry"], out["alert"]), (True, False))

    def test_selection_card_over_its_limit_stays_open_and_says_so(self):
        # 別の画面で選んだ行が届いて選べる数（1つ）を超えた選び方のカードは、最初の答えで畳まず、畳んだときの行にも外すよう出す
        docs = ", ".join([self.doc("pick_tool", "ok"), self.doc("pick_tool--1", "pick"), self.doc("pick_tool--2", "pick"),
                          self.doc("retry_policy", "go")])
        state = ("return { pick: els['hp-fold-pick_tool'].open, retry: els['hp-fold-retry_policy'].open,"
                 " ans: els['hp-fold-pick_tool.ans'].textContent, chosen: els['hp-select-chosen-pick_tool'].textContent };")
        out = self.run_page("useDb(function (onSnap) { global.deliver = onSnap; });",
                            "openDb(); await tick(); deliver({docs: [%s]}); await tick();" % docs + state,
                            name="decide", mutate=both(with_pick, put(PICK_CARD + ["select"], {"max": 1, "tables": ["tools"]})))
        over = self.labels()["text.select_over"].replace("{n}", "1")
        self.assertEqual((out["pick"], out["retry"]), (True, False))
        self.assertTrue(out["ans"].endswith(over), out["ans"])
        self.assertTrue(out["chosen"].endswith(over), out["chosen"])

    def test_unavailable_display_folds_nothing(self):
        out = self.run_page("", "els['hp-opt-retry_policy.go'].fire('click'); await tick();" + self.FOLD_STATE, name="decide")
        self.assertEqual((out["retry"], out["alert"], out["rollout"]), (True, True, True))
        self.assertEqual(out["ans"], "答え: 冪等キーを付けて3回までにする")
        self.assertEqual(out["ans_alert"], "答え: 未回答")

    # 一覧から選ぶ問いの組が2つあるページ: 上限は組ごとに効き、返答の文には組ごとの選んだ行が出る
    def test_two_pairs_have_their_own_limits_and_reply_lines(self):
        check = "const c = function (k) { const b = els['hp-pick-' + k]; b.checked = true; b.fire('change'); };"
        out = self.run_page("", check + "c('pick_tool--1'); c('pick_shop--4'); c('pick_shop--6'); await tick();"
                            "return { tool2: els['hp-pick-pick_tool--2'].disabled, shop5: els['hp-pick-pick_shop--5'].disabled,"
                            " tool: els['hp-select-chosen-pick_tool'].textContent, shop: els['hp-select-chosen-pick_shop'].textContent,"
                            " reply: els['hp-reply-text'].value, fold: els['hp-fold-pick_shop.ans'].textContent };",
                            name="decide", mutate=with_two_picks)
        # pick_tool は1つまでなので残りが押せず、pick_shop は2つまでなので候補5 が押せない
        self.assertEqual((out["tool2"], out["shop5"]), (True, True))
        self.assertEqual(out["tool"], "選んだ行（1）: 候補1")
        self.assertEqual(out["shop"], "選んだ行（2）: 候補4、候補6")
        self.assertIn("- pick_tool: 未回答\n  選んだ行: 候補1", out["reply"])
        self.assertIn("- pick_shop: 未回答\n  選んだ行: 候補4、候補6", out["reply"])
        self.assertEqual(out["fold"], "答え: 未回答（選んだ行: 候補4、候補6）")

    # build.py が足す選択肢（#755）。「判断できない」は答えでなく説明を求める合図、「任せる」は答えとして扱う
    CJ_LABEL = "判断できない（聞かれていることか前提が分からない）"

    def awaiting(self, n):
        return self.labels()["status.awaiting"].replace("{n}", str(n))

    def test_cannot_judge_click_saves_and_keeps_the_card_open(self):
        out = self.run_page("useDb(function (onSnap) { onSnap({docs: []}); });",
                            "openDb(); await tick(); els['hp-opt-retry_policy._cannot_judge'].fire('click');"
                            "els['hp-opt-alert_rule._delegate'].fire('click'); await tick();"
                            "return { writes: log.writes, open: els['hp-fold-retry_policy'].open,"
                            " pressed: els['hp-opt-retry_policy._cannot_judge'].attrs['aria-pressed'],"
                            " other: els['hp-opt-retry_policy.go'].attrs['aria-pressed'], status: els['hp-status'].textContent };",
                            name="decide")
        # 1回押すと保存先に書かれ、押した直後はカードが開いたままで、押した状態のボタンが見える。回答待ちの件数から外れる
        self.assertEqual(sorted(set(out["writes"])), ['alert_rule "_delegate"', 'retry_policy "_cannot_judge"'])
        self.assertTrue(out["open"])
        self.assertEqual((out["pressed"], out["other"]), ("true", "false"))
        self.assertEqual(out["status"], self.awaiting(1))

    def test_reload_folds_cannot_judge_with_the_waiting_line(self):
        out = self.run_page("useDb(function (onSnap) { global.deliver = onSnap; });",
                            "openDb(); await tick(); deliver({docs: [%s, %s]}); await tick();"
                            % (self.doc("retry_policy", "_cannot_judge"), self.doc("alert_rule", "_delegate"))
                            + "const s = (function () {" + self.FOLD_STATE + "})(); s.status = els['hp-status'].textContent; return s;",
                            name="decide")
        # 読み直すと、どちらも畳まれる。「判断できない」は説明を待っている文、「任せる」は答えの行になる
        self.assertEqual((out["retry"], out["alert"], out["rollout"]), (False, False, True))
        self.assertEqual(out["ans"], self.labels()["text.folded_cannot_judge"])
        self.assertEqual(out["ans_alert"], "答え: 任せる（推奨でよい）")
        self.assertEqual(out["status"], self.awaiting(1))

    def test_cannot_judge_on_a_selection_card_over_its_limit(self):
        # 保存した「判断できない」と、上限（1つ）を超えた行が同時にある。畳む・知らせ・返答の文を一度に見る。
        # 比べの元は test_selection_card_over_its_limit_stays_open_and_says_so（choice が ok なら畳まず知らせる）
        docs = ", ".join([self.doc("pick_tool", "_cannot_judge"), self.doc("pick_tool--1", "pick"), self.doc("pick_tool--2", "pick"),
                          self.doc("retry_policy", "go")])
        state = ("return { pick: els['hp-fold-pick_tool'].open, retry: els['hp-fold-retry_policy'].open,"
                 " ans: els['hp-fold-pick_tool.ans'].textContent, chosen: els['hp-select-chosen-pick_tool'].textContent,"
                 " chosen_class: els['hp-select-chosen-pick_tool'].className,"
                 " reply_hidden: els['hp-reply'].hidden, reply: els['hp-reply-text'].value };")
        out = self.run_page("useDb(function (onSnap, onErr) { global.deliver = onSnap; global.fail = onErr; });",
                            "openDb(); await tick(); deliver({docs: [%s]}); await tick();"
                            "fail(new Error('lost')); await tick();" % docs + state,
                            name="decide", mutate=both(with_pick, put(PICK_CARD + ["select"], {"max": 1, "tables": ["tools"]})))
        over = self.labels()["text.select_over"].replace("{n}", "1")
        self.assertEqual((out["pick"], out["retry"]), (False, False))
        self.assertEqual(out["ans"], self.labels()["text.folded_cannot_judge"])
        self.assertNotIn(over, out["chosen"])
        self.assertEqual(out["chosen_class"], "hp-select-chosen")
        self.assertFalse(out["reply_hidden"])
        self.assertIn("- pick_tool: " + self.CJ_LABEL + "\n", out["reply"] + "\n")
        self.assertNotIn(self.labels()["text.reply_rows"].replace("{rows}", ""), out["reply"])

    def test_unavailable_display_reply_has_the_cannot_judge_line(self):
        out = self.run_page("", "els['hp-opt-retry_policy._cannot_judge'].fire('click'); await tick();"
                            "return { reply: els['hp-reply-text'].value, open: els['hp-fold-retry_policy'].open };", name="decide")
        self.assertIn("- retry_policy: " + self.CJ_LABEL, out["reply"])
        self.assertTrue(out["open"])

    def test_cards_and_rows_are_saved_to_their_own_documents(self):
        """ふつうのカード・選び方のカード・行を混ぜたページで、答えがそれぞれの doc id に書かれる。"""
        out = self.run_page("useDb(function (onSnap) { onSnap({docs: []}); });",
                            "openDb(); await tick(); els['hp-opt-retry_policy.go'].fire('click');"
                            "els['hp-opt-pick_tool.ok'].fire('click');"
                            "const b = els['hp-pick-pick_tool--2']; b.checked = true; b.fire('change'); await tick();"
                            "return { writes: log.writes };", name="decide", mutate=with_pick)
        self.assertEqual(sorted(set(out["writes"])), ['pick_tool "ok"', 'pick_tool--2 "pick"', 'retry_policy "go"'])


class _Tree(html.parser.HTMLParser):
    """描いた断片の要素を、id の有無にかかわらずすべて集め、親の位置と属性を残す（tabs.js の台に渡す）。
    終わりの印は、同じ名前の開いた要素まで戻る形で読む。"""

    VOID = _Elements.VOID

    def __init__(self):
        super().__init__()
        self.nodes = []
        self.stack = []

    def handle_starttag(self, tag, attrs):
        self.nodes.append({"tag": tag, "attrs": {k: (v if v is not None else "") for k, v in attrs},
                           "parent": self.stack[-1] if self.stack else -1})
        if tag not in self.VOID:
            self.stack.append(len(self.nodes) - 1)

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        if tag not in self.VOID:
            self.stack.pop()

    def handle_endtag(self, tag):
        for i in range(len(self.stack) - 1, -1, -1):
            if self.nodes[self.stack[i]]["tag"] == tag:
                del self.stack[i:]
                break


# tabs.js を node で走らせる台。document は getElementById と click の取り込みだけを持つ偽物で、要素は描いた断片の
# すべての要素から作り、親（parentNode）をつなぐ。window は location・history・hashchange・scrollBy を持つ。
# 要素の位置（getBoundingClientRect）は、既定では帯が上（下端 120）・ほかは帯の下（上端 200）で、検査ごとに rects で変えられる。
TABS_DRIVER = r"""
const input = JSON.parse(require("fs").readFileSync(0, "utf8"));
const log = { replace: [], scrolled: [], focused: [], blurred: [], prevented: 0, navigated: [], scrollBy: [] };
global.rects = {};
const nodes = input.nodes.map(function (n, i) {
  return { _i: i, tagName: n.tag.toUpperCase(), attrs: Object.assign({}, n.attrs), parentNode: null, hidden: "hidden" in n.attrs,
    handlers: {}, scrollLeft: 0, offsetHeight: 0, textContent: "",
    style: { props: {}, setProperty(k, v) { this.props[k] = v; } },
    get id() { return this.attrs.id || ""; },
    getAttribute(k) { return Object.prototype.hasOwnProperty.call(this.attrs, k) ? this.attrs[k] : null; },
    setAttribute(k, v) { this.attrs[k] = String(v); },
    addEventListener(t, f) { (this.handlers[t] = this.handlers[t] || []).push(f); },
    focus() { log.focused.push(this.id); },
    blur() { log.blurred.push(this.id); if (document.activeElement === this) { document.activeElement = null; } },
    scrollIntoView() { log.scrolled.push(this.id); },
    getBoundingClientRect() {
      const key = this.id || ("#" + this._i);
      return rects[key] || (this === box ? { top: 0, bottom: 120, left: 0, right: 1000 } : { top: 200, bottom: 300, left: 0, right: 10 });
    } };
});
input.nodes.forEach(function (n, i) { if (n.parent >= 0) { nodes[i].parentNode = nodes[n.parent]; } });
const byId = {};
nodes.forEach(function (n) { if (n.id && !byId[n.id]) { byId[n.id] = n; } });
byId["hp-tabs-data"].textContent = input.data;
const box = byId["hp-tabbar"].parentNode;
box.offsetHeight = 150;
const docHandlers = {};
const winHandlers = {};
global.window = global;
global.document = { getElementById: function (id) { return byId[id] || null; }, activeElement: null,
  documentElement: { style: { props: {}, setProperty(k, v) { this.props[k] = v; } } },
  addEventListener: function (t, f, capture) { (docHandlers[t] = docHandlers[t] || []).push([f, !!capture]); } };
global.location = { hash: input.hash || "" };
global.failReplace = false;
global.history = { replaceState: function (s, t, u) { if (failReplace) { throw new Error("no"); } log.replace.push(u); location.hash = u; } };
global.addEventListener = function (t, f) { (winHandlers[t] = winHandlers[t] || []).push(f); };
global.scrollBy = function (x, y) { log.scrollBy.push(y); };
function fireHash() { (winHandlers.hashchange || []).forEach(function (f) { f({}); }); }
function fireLoad() { (winHandlers.load || []).forEach(function (f) { f({}); }); }
// 押す: 取り込みの段階の処理を回し、止められていなければ、ブラウザの既定の移動（# の書き換えと hashchange）をまねる。
// 修飾キー付きの押し方・別の画面で開くリンク（target）・保存のリンク（download）は、いまのページを動かさない（別の画面へ行く）。
function click(id, more) {
  const el = byId[id];
  const e = Object.assign({ target: el, button: 0, defaultPrevented: false,
    preventDefault() { this.defaultPrevented = true; log.prevented += 1; } }, more || {});
  (docHandlers.click || []).forEach(function (h) { if (h[1]) { h[0](e); } });
  const href = el.getAttribute("href");
  const t = el.getAttribute("target");
  const elsewhere = e.metaKey || e.ctrlKey || e.shiftKey || (t && t !== "_self") || el.getAttribute("download") !== null;
  if (!e.defaultPrevented && href && href.charAt(0) === "#") {
    if (elsewhere) { log.navigated.push("elsewhere " + href); return; }
    log.navigated.push(href);
    if (location.hash !== href) { location.hash = href; fireHash(); }
  }
}
function key(id, k) {
  const e = { key: k, defaultPrevented: false, preventDefault() { this.defaultPrevented = true; log.prevented += 1; } };
  (byId[id].handlers.keydown || []).forEach(function (f) { f(e); });
  return e.defaultPrevented;
}
function hashTo(h) { location.hash = h; fireHash(); }
function state() {
  const out = { selected: [], visible: [] };
  input.keys.forEach(function (k) {
    if (byId["hp-tab-" + k].getAttribute("aria-selected") === "true") { out.selected.push(k); }
    if (!byId[k].hidden) { out.visible.push(k); }
  });
  out.hash = location.hash;
  return out;
}
(async function () {
  eval(input.setup);
  eval(input.js);
  const out = await (new (Object.getPrototypeOf(async function () {}).constructor)(
    "byId", "log", "click", "key", "hashTo", "state", "box", "fireLoad", input.after))(byId, log, click, key, hashTo, state, box, fireLoad);
  process.stdout.write(JSON.stringify(out));
  process.exit(0);
})().catch(function (e) { process.stderr.write(String(e && e.stack || e)); process.exit(1); });
"""


@unittest.skipUnless(shutil.which("node"), "node が無い環境では tabs.js の振る舞いを確かめない")
class TabsScript(unittest.TestCase):
    """tabs.js の振る舞い（#558）。判断ボードの見本を3つのタブ（now・done・values）に分けたページで、
    now のタブの本文の Q2 が、隠れた done のタブの表の行（hp-row-3-1）を指す。"""

    def run_tabs(self, after, setup="", hash="", name="board", mutate=board_tabs, body=None):
        f = render_page(name, mutate, body=body)
        tree = _Tree()
        tree.feed(f)
        with open(build.TABS_JS, encoding="utf-8") as fh:
            js = fh.read()
        data = tabs_data(f)
        payload = {"nodes": tree.nodes, "data": json.dumps(data), "js": js, "setup": setup, "after": after, "hash": hash,
                   "keys": [t["key"] for t in data["tabs"]]}
        p = subprocess.run(["node", "-e", TABS_DRIVER], input=json.dumps(payload), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           universal_newlines=True, encoding="utf-8", timeout=60)
        self.assertEqual(p.returncode, 0, p.stderr)
        return json.loads(p.stdout)

    def test_marks_and_first_tab(self):
        out = self.run_tabs("""
          const a = byId["hp-tab-now"], p = byId["now"];
          return { s: state(), on: byId["hp-tabbar"].getAttribute("data-on"), role: byId["hp-tabset"].getAttribute("role"),
                   label: byId["hp-tabset"].getAttribute("aria-label"),
                   tab: [a.getAttribute("role"), a.getAttribute("aria-controls"), a.getAttribute("aria-describedby"), a.getAttribute("tabindex")],
                   other: byId["hp-tab-done"].getAttribute("tabindex"), described: byId["hp-tab-values"].getAttribute("aria-describedby"),
                   rowName: byId["hp-tabrow-0"].getAttribute("aria-hidden"), rowRole: a.parentNode.parentNode.getAttribute("role"),
                   panel: [p.getAttribute("role"), p.getAttribute("aria-labelledby"), p.getAttribute("tabindex")],
                   barH: box.parentNode.style.props["--hp-bar-h"], rootBarH: document.documentElement.style.props["--hp-bar-h"],
                   replaced: log.replace };
        """)
        self.assertEqual(out["s"], {"selected": ["now"], "visible": ["now"], "hash": ""})
        self.assertEqual((out["on"], out["role"], out["label"]), ("", "tablist", build.load_glossary(build.DEFAULT_GLOSSARY)["text.tabs"]))
        self.assertEqual(out["tab"], ["tab", "now", "hp-tabrow-0", "0"])
        self.assertEqual((out["other"], out["described"], out["rowName"], out["rowRole"]), ("-1", "hp-tabrow-1", "true", "none"))
        self.assertEqual(out["panel"], ["tabpanel", "hp-tab-now", "0"])
        self.assertEqual(out["barH"], "150px")
        # ページのいちばん外の要素にも書く（page.css がページ全体の送りの上の余白にする・#724）
        self.assertEqual(out.get("rootBarH"), "150px")
        self.assertEqual(out["replaced"], [])

    def test_status_tab_first_then_body_and_data(self):
        # 状況のタブ（データ）→ 本文のタブ → データのタブ（#668）。最初に選ばれるのは状況のタブで、
        # URL の # で本文のタブも、隠れたデータのタブの行も開ける
        body = '<section class="hp-tabpanel" id="about"><p>概要</p></section>'

        def tabs(d):
            with_status_tabs(d)
            d["tabs"].insert(1, {"key": "about", "label": "概要"})
        out = self.run_tabs("return { s: state() };", name="table", mutate=tabs, body=body)
        self.assertEqual(out["s"]["selected"], ["now"])
        out = self.run_tabs("return { s: state() };", hash="#about", name="table", mutate=tabs, body=body)
        self.assertEqual(out["s"]["selected"], ["about"])
        out = self.run_tabs("return { s: state() };", hash="#hp-row-1-0", name="table", mutate=tabs, body=body)
        self.assertEqual(out["s"]["selected"], ["items"])

    def test_opening_with_a_tab_key_or_an_element_in_a_hidden_tab(self):
        # タブの key でも、切り替えてからそのパネルへ移る（隠れていたパネルへはブラウザが移れないため・実装SO の指摘3）
        out = self.run_tabs("return { s: state(), scrolled: log.scrolled };", hash="#values")
        self.assertEqual(out, {"s": {"selected": ["values"], "visible": ["values"], "hash": "#values"}, "scrolled": ["values"]})
        out = self.run_tabs("return { s: state(), scrolled: log.scrolled };", hash="#hp-row-3-1")
        self.assertEqual(out, {"s": {"selected": ["done"], "visible": ["done"], "hash": "#hp-row-3-1"}, "scrolled": ["hp-row-3-1"]})
        out = self.run_tabs("return state();", hash="#no-such-id")
        self.assertEqual(out["selected"], ["now"])

    def test_clicking_a_tab_selects_it_and_replaces_the_hash(self):
        out = self.run_tabs("""
          click("hp-tab-done");
          return { s: state(), replaced: log.replace, prevented: log.prevented, navigated: log.navigated, scrolled: log.scrolled };
        """)
        self.assertEqual(out, {"s": {"selected": ["done"], "visible": ["done"], "hash": "#done"}, "replaced": ["#done"],
                               "prevented": 1, "navigated": [], "scrolled": []})

    def test_clicking_a_tab_while_the_bar_is_stuck_brings_the_panel_under_the_bar(self):
        out = self.run_tabs("""
          rects["done"] = { top: -500, bottom: 300, left: 0, right: 10 };
          click("hp-tab-done");
          return log.scrolled;
        """)
        self.assertEqual(out, ["done"])

    def test_link_to_a_hidden_tab_switches_before_the_browser_moves(self):
        out = self.run_tabs("""
          // now のタブの中の Q2 のリンク（href="#hp-row-3-1"）を押す
          let el = null;
          for (const n of allNodes) { if (n.getAttribute("href") === "#hp-row-3-1") { el = n; break; } }
          byId["__link"] = el;
          click("__link");
          return { s: state(), prevented: log.prevented, navigated: log.navigated, replaced: log.replace };
        """, setup="global.allNodes = nodes;")
        self.assertEqual(out, {"s": {"selected": ["done"], "visible": ["done"], "hash": "#hp-row-3-1"}, "prevented": 0,
                               "navigated": ["#hp-row-3-1"], "replaced": []})

    def test_same_hash_again_after_replace_fails(self):
        # replaceState が投げて # がカードを指したまま残り、別のタブを選んだあとに同じリンクを押す（hashchange が出ない）
        out = self.run_tabs("""
          let el = null;
          for (const n of allNodes) { if (n.getAttribute("href") === "#hp-row-3-1") { el = n; break; } }
          byId["__link"] = el;
          const first = state().selected;
          click("hp-tab-now");
          const mid = state();
          click("__link");
          return { first: first, mid: mid, last: state(), navigated: log.navigated };
        """, setup="global.allNodes = nodes; global.failReplace = true;", hash="#hp-row-3-1")
        self.assertEqual(out["first"], ["done"])
        self.assertEqual(out["mid"], {"selected": ["now"], "visible": ["now"], "hash": "#hp-row-3-1"})
        self.assertEqual(out["last"], {"selected": ["done"], "visible": ["done"], "hash": "#hp-row-3-1"})
        self.assertEqual(out["navigated"], ["#hp-row-3-1"])

    def test_content_links_move_focus_to_the_destination_panel(self):
        # 本文の中のリンクで別のタブへ切り替えると、押したリンクは隠れる。フォーカスを移った先のパネルへ移す（Copilot の指摘）
        find = """
          let el = null;
          for (const n of allNodes) { if (n.getAttribute("href") === "#hp-row-3-1") { el = n; break; } }
          byId["__link"] = el;
        """
        out = self.run_tabs(find + """
          el.setAttribute("href", "#done");
          click("__link");
          return { s: state(), focused: log.focused, prevented: log.prevented, replaced: log.replace };
        """, setup="global.allNodes = nodes;")
        self.assertEqual(out, {"s": {"selected": ["done"], "visible": ["done"], "hash": "#done"}, "focused": ["done"], "prevented": 1,
                               "replaced": ["#done"]})
        out = self.run_tabs(find + """
          click("__link");
          return { s: state().selected, focused: log.focused, navigated: log.navigated };
        """, setup="global.allNodes = nodes;")
        self.assertEqual(out, {"s": ["done"], "focused": ["done"], "navigated": ["#hp-row-3-1"]})
        # 帯のタブを押したときは、フォーカスはタブのまま（パネルへ移さない）
        out = self.run_tabs('click("hp-tab-done"); return log.focused;')
        self.assertEqual(out, [])

    def test_back_to_an_empty_hash_selects_the_first_tab(self):
        # # の無いページで隠れたタブの行へのリンクを押し、戻るボタンで # の無い履歴へ戻ると、最初のタブに戻る（Copilot の指摘）
        out = self.run_tabs("""
          let el = null;
          for (const n of allNodes) { if (n.getAttribute("href") === "#hp-row-3-1") { el = n; break; } }
          byId["__link"] = el;
          click("__link");
          const moved = state();
          hashTo("");
          return { moved: moved.selected, back: state() };
        """, setup="global.allNodes = nodes;")
        self.assertEqual(out, {"moved": ["done"], "back": {"selected": ["now"], "visible": ["now"], "hash": ""}})

    def test_keys_move_across_rows_and_wrap(self):
        out = self.run_tabs("""
          const r = [];
          key("hp-tab-now", "ArrowRight"); r.push(state().selected[0]);
          key("hp-tab-done", "ArrowRight"); r.push(state().selected[0]);
          key("hp-tab-values", "ArrowRight"); r.push(state().selected[0]);
          key("hp-tab-now", "ArrowLeft"); r.push(state().selected[0]);
          key("hp-tab-values", "Home"); r.push(state().selected[0]);
          key("hp-tab-now", "End"); r.push(state().selected[0]);
          key("hp-tab-done", " "); r.push(state().selected[0]);
          const ignored = key("hp-tab-done", "ArrowDown");
          return { r: r, focused: log.focused, replaced: log.replace, ignored: ignored };
        """)
        self.assertEqual(out["r"], ["done", "values", "now", "values", "now", "values", "done"])
        self.assertEqual(out["focused"], ["hp-tab-done", "hp-tab-values", "hp-tab-now", "hp-tab-values", "hp-tab-now", "hp-tab-values", "hp-tab-done"])
        self.assertEqual(out["replaced"][-1], "#done")
        self.assertFalse(out["ignored"])

    def test_hashchange_selects_the_tab(self):
        out = self.run_tabs("""
          hashTo("#values"); const a = state();
          hashTo("#hp-row-2-1"); const b = state();
          return { a: a.selected, b: b.selected, scrolled: log.scrolled };
        """)
        self.assertEqual(out, {"a": ["values"], "b": ["now"], "scrolled": ["values", "hp-row-2-1"]})

    def test_modified_clicks_are_left_to_the_browser(self):
        # 修飾キー付きの押し方は別の画面で開くので、いまのページのタブも # も変えない（実装SO の指摘5）
        out = self.run_tabs("""
          click("hp-tab-done", { metaKey: true });
          return { s: state(), prevented: log.prevented, navigated: log.navigated };
        """)
        self.assertEqual(out, {"s": {"selected": ["now"], "visible": ["now"], "hash": ""}, "prevented": 0, "navigated": ["elsewhere #done"]})

    def test_links_opening_elsewhere_are_left_to_the_browser(self):
        # target で別の画面に開くリンクと download のリンクは、隠れたタブを指していても、いまのページを切り替えない（実装SO の指摘1）
        for attr in ('setAttribute("target", "_blank")', 'setAttribute("download", "")'):
            with self.subTest(attr=attr):
                out = self.run_tabs("""
                  let el = null;
                  for (const n of allNodes) { if (n.getAttribute("href") === "#hp-row-3-1") { el = n; break; } }
                  el.%s;
                  byId["__link"] = el;
                  click("__link");
                  return { s: state(), prevented: log.prevented, navigated: log.navigated };
                """ % attr, setup="global.allNodes = nodes;")
                self.assertEqual(out, {"s": {"selected": ["now"], "visible": ["now"], "hash": ""}, "prevented": 0,
                                       "navigated": ["elsewhere #hp-row-3-1"]})

    def test_focus_given_by_the_opening_hash_is_dropped(self):
        # ページを開いたときの # がタブの key だと、ブラウザがそのパネルにフォーカスを当てる。そのフォーカスだけを外す（実装SO の指摘4）
        out = self.run_tabs("""
          await new Promise(function (r) { setTimeout(r, 5); });
          fireLoad();
          return { blurred: log.blurred, active: document.activeElement };
        """, setup='document.activeElement = byId["values"];', hash="#values")
        self.assertEqual(out, {"blurred": ["values"], "active": None})
        # 要素を指す # では外さない。パネルにフォーカスが無ければ何もしない
        out = self.run_tabs("""
          await new Promise(function (r) { setTimeout(r, 5); }); fireLoad(); return log.blurred;
        """, setup='document.activeElement = byId["done"];', hash="#hp-row-3-1")
        self.assertEqual(out, [])
        out = self.run_tabs("""
          await new Promise(function (r) { setTimeout(r, 5); }); fireLoad(); return log.blurred;
        """, hash="#values")
        self.assertEqual(out, [])

    def test_bar_growing_soon_after_a_jump_realigns_the_target(self):
        out = self.run_tabs("""
          rects["hp-row-3-1"] = { top: 100, bottom: 140, left: 0, right: 10 };
          (global.resizeHandlers || []).forEach(function (f) { f(); });
          return log.scrollBy;
        """, setup="""
          global.ResizeObserver = function (f) { (global.resizeHandlers = global.resizeHandlers || []).push(f); };
          global.ResizeObserver.prototype.observe = function () {};
        """, hash="#hp-row-3-1")
        self.assertEqual(out, [100 - 120 - 16])

    def test_reading_page_with_body_panels(self):
        out = self.run_tabs("""
          hashTo("#memo");
          return { s: state(), role: byId["notes"].getAttribute("role") };
        """, name="grasp", mutate=map_tabs, body=MAP_BODY)
        self.assertEqual(out, {"s": {"selected": ["notes"], "visible": ["notes"], "hash": "#memo"}, "role": "tabpanel"})


class FoldedCards(unittest.TestCase):
    """答えたカードを畳む表示。頭（札・題）は外、中身は開閉の要素の中。回答済みのページは答えのあるカードを畳んで描く。"""

    def fold(self, f, key):
        m = re.search(r'<details class="hp-fold" id="hp-fold-%s"( open)?><summary class="hp-fold-toggle">'
                      r'<span class="hp-fold-ans" id="hp-fold-%s\.ans">(.*?)</span>' % (key, key), f)
        return bool(m.group(1)), html.unescape(m.group(2))

    def test_awaiting_cards_are_open_with_the_toggle_line(self):
        f = render_page("decide")
        for key in ("retry_policy", "alert_rule", "rollout"):
            with self.subTest(key=key):
                self.assertEqual(self.fold(f, key), (True, "答え: 未回答"))
        self.assertEqual(f.count('<span class="hp-fold-open">開く</span><span class="hp-fold-close">畳む</span></summary>'), 3)

    def test_head_is_outside_and_the_rest_inside(self):
        f = render_page("decide")
        card = re.search(r'<article class="hp-card" id="hp-card-retry_policy">(.*?)</article>', f, re.S).group(1)
        head, rest = card.split('<details class="hp-fold"', 1)
        self.assertIn('<h3 class="hp-card-title">', head)
        self.assertIn('<span class="hp-tag">Q1</span>', head)
        inside = rest.split('<div class="hp-fold-body">', 1)[1]
        for part in ('<p class="hp-rec">', '<div class="hp-block">', '<div class="hp-choose"', '<textarea class="hp-note"',
                     '<p class="hp-saved"'):
            with self.subTest(part=part):
                self.assertIn(part, inside)
                self.assertNotIn(part, head)
        self.assertTrue(inside.rstrip().endswith("</div></details>"))

    def test_answered_page_folds_cards_with_an_answer(self):
        f = AnsweredPage().render()
        self.assertEqual(self.fold(f, "retry_policy"), (False, "答え: 冪等キーを付けて3回までにする"))
        self.assertEqual(self.fold(f, "rollout"), (False, "答え: 1割の利用者から始める"))
        # 未回答のカードは開いたまま
        self.assertEqual(self.fold(f, "alert_rule"), (True, "答え: 未回答"))

    def test_answered_pick_card_shows_the_chosen_rows(self):
        f = render_page("pick", both(put(["status"], "answered"), put(["answers"], {
            "pick_tools": {"choice": "chosen", "note": "", "at": "2026-10-23T09:00:00Z"},
            "pick_tools--2": {"choice": "pick", "note": "", "at": "2026-10-23T09:00:00Z"},
            "pick_tools--5": {"choice": "pick", "note": "", "at": "2026-10-23T09:00:00Z"}})))
        self.assertEqual(self.fold(f, "pick_tools"), (False, "答え: 選んだ候補を試す（選んだ行: 候補2、候補5）"))

    def test_bundle_and_confirm_cards_fold_too(self):
        for name, key in (("bundle", "pdf_engine"), ("confirm", "intake_216")):
            with self.subTest(name=name):
                self.assertEqual(self.fold(render_page(name), key), (True, "答え: 未回答"))


class SourceCommand(unittest.TestCase):
    def test_remote_urls(self):
        cases = {
            "git@github.com:example-org/shop.git": "https://github.com/example-org/shop",
            "ssh://git@github.com/example-org/shop.git": "https://github.com/example-org/shop",
            "https://github.com/example-org/shop.git": "https://github.com/example-org/shop",
            "https://user@gitlab.example.com/group/shop": "https://gitlab.example.com/group/shop",
            "/srv/git/shop.git": None,
        }
        for remote, want in cases.items():
            with self.subTest(remote=remote):
                self.assertEqual(build._https_remote(remote), want)

    @unittest.skipIf(shutil.which("git") is None, "git が無い")
    def test_source_from_git(self):
        tmp = tempfile.mkdtemp()
        try:
            for args in (["init", "-q"], ["remote", "add", "origin", "git@github.com:example-org/shop.git"],
                         ["checkout", "-q", "-b", "fix/#212_payment_retry"]):
                subprocess.run(["git", "-C", tmp] + args, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            rc, out, err = run_cli("source", "--git", tmp, "--tmux", "off")
            self.assertEqual(rc, 0, err)
            self.assertEqual(json.loads(out), {"repo": "shop", "repo_url": "https://github.com/example-org/shop",
                                               "branch": "fix/#212_payment_retry"})
        finally:
            shutil.rmtree(tmp)


# --- 貼り付く帯と狭い画面（#724）------------------------------------------------------------
# 上に貼り付く帯と、ページの中のリンクで飛んだ先・ヘッダーの表・段の名前を、実際のブラウザで測る。
# 文字の検査（StickyBarCss）はブラウザが無くても走る。ブラウザの検査（BrowserLayout）は headless の Chrome を探し、
# 見つからなければ飛ばす。環境変数 HP_REQUIRE_BROWSER を立てると、見つからないときに飛ばさず落ちる。
# Chrome の場所は環境変数 HP_CHROME で渡せる。

LONG_ROW_NAME = "いま決めることと止まっている作業の判断を待つ問いの段です。"
LONG_REF = "example-organization-with-a-long-name/a-very-long-repository-name-for-billing#3131"


def rows_n(n):
    """判断ボードのタブの見本（段2つ）に、表を1つずつ持つ段を足して n 段にする。"""
    def f(d):
        board_tabs(d)
        for i in range(n - 2):
            key = "x%d" % i
            d["tabs"].append({"key": key, "label": "参考 %d" % i, "row": "参考 %d" % i})
            d["sections"].append(dict(copy.deepcopy(TABLE_SEC), tab=key))
    return f


def long_row(d):
    board_tabs(d)
    for t in d["tabs"]:
        if t.get("row") == "判断":
            t["row"] = LONG_ROW_NAME


def long_ref(d):
    """承認の見本の、issue / PR の列（type: ref）の最初の行に、長い owner/repo#N を入れる。"""
    for s in d["sections"]:
        if s.get("type") == "table":
            cols = [c["key"] for c in s["columns"] if c.get("type") == "ref"]
            if cols:
                s["rows"][0][cols[0]] = [LONG_REF]
                return
    raise AssertionError("ref の列が無い")


PER_SUPERVISOR_TABS = [{"key": "s0", "label": "統括（名前なし）"}, {"key": "sbeta", "label": "統括 beta"}]


def per_supervisor_tabs(d):
    """判断ボードの見本を、merge.py が統括2人を合わせたときの形（統括ごとに1つのタブ・段なし）にする。
    1つ目のタブに判定カードの節と選べない表、2つ目のタブに判定カードの節と選ぶ表と選べない表を、元の並びで入れる。"""
    s = d["sections"]
    d["tabs"] = copy.deepcopy(PER_SUPERVISOR_TABS)
    d["sections"] = [dict(s[0], tab="s0"), dict(s[3], tab="s0"), dict(s[1], tab="sbeta"), dict(s[2], tab="sbeta"), dict(s[4], tab="sbeta")]


class BoardOrderPerTab(unittest.TestCase):
    """判断ボードの並びの検査（E-K3）は、タブのあるページではタブごとに見る（#724）。"""

    def codes(self, mutate):
        d = copy.deepcopy(example("board"))
        mutate(d)
        return [e[0] for e in build.validate(d, has_body=False, body=None)]

    def test_each_tab_has_cards_then_tables(self):
        self.assertEqual(self.codes(per_supervisor_tabs), [])

    def test_same_order_without_tabs_stops(self):
        def f(d):
            per_supervisor_tabs(d)
            del d["tabs"]
            for s in d["sections"]:
                del s["tab"]
        self.assertIn("E-K3", self.codes(f))

    def test_table_before_cards_in_a_tab_stops(self):
        def f(d):
            per_supervisor_tabs(d)
            d["sections"][0], d["sections"][1] = d["sections"][1], d["sections"][0]
        self.assertIn("E-K3", self.codes(f))


class StickyBarCss(unittest.TestCase):
    """上に貼り付く帯と飛んだ先の余白の決まりを、page.css の文字で見る（#724）。ブラウザが無くても走る。
    固定の余白を足し戻しても、新しい形ではブラウザのテストが落ちない（詳細度で負けるか帯が無い）ので、ここで止める。"""

    @classmethod
    def setUpClass(cls):
        with open(build.CSS, encoding="utf-8") as fh:
            cls.css = fh.read()

    def block(self, selector):
        m = re.search(r"^%s \{(.*?)\}" % re.escape(selector), self.css, re.S | re.M)
        self.assertIsNotNone(m, selector)
        return m.group(1)

    def test_bar_sticks_only_while_tabs_js_runs(self):
        self.assertNotIn("sticky", self.block(".hp-bar"))
        self.assertIn("position: sticky;", self.block(".hp-bar:has(.hp-tabbar[data-on])"))
        self.assertEqual(re.findall(r"position: sticky", self.css), ["position: sticky"])

    def test_no_fixed_or_estimated_margin(self):
        # 余白は、上端の安全域＋16px と、貼り付いているときのページ全体の余白（測った帯の高さ）と 16px だけで作る
        values = re.findall(r"scroll-margin-top:\s*([^;]+);", self.css)
        self.assertEqual(sorted(set(values)), ["16px", "calc(env(safe-area-inset-top, 0px) + 16px)"])
        self.assertEqual(re.findall(r"scroll-padding-top:\s*([^;]+);", self.css),
                         ["calc(env(safe-area-inset-top, 0px) + var(--hp-bar-h, 0px))"])
        for fixed in ("104px", "148px", "160px"):
            self.assertNotIn(fixed, self.css)

    def test_margin_layers(self):
        base = "calc(env(safe-area-inset-top, 0px) + 16px)"
        self.assertIn("scroll-margin-top: %s;" % base, self.block(".hp-card:target, .hp-table tr:target"))
        # タブのあるページの基本の余白（JS が動かない表示の本文の id にも当たる）と、帯が貼り付いているときの余白
        for sel, want in ((r"\.hp:has\(\.hp-tabbar\)", base),
                          (r"\.hp:has\(\.hp-tabbar\[data-on\]\)", "16px")):
            rule = re.search(r"^%s \.hp-main \[id\],\n[^{]*\{ scroll-margin-top: ([^;]+); \}" % sel, self.css, re.M)
            self.assertIsNotNone(rule, "%s .hp-main [id] の余白の規則が無い" % sel)
            self.assertEqual(rule.group(1), want)
        # 帯が貼り付いているときは、ページ全体の送り（:root）の上の余白を測った帯の高さにする。横送りの箱の中の表の行は、
        # 行の余白が箱の上端で切られるので、帯の高さを行の余白に足すと表の最初の行が帯に隠れる（#724）
        rule = re.search(r"^:root:has\(\.hp-tabbar\[data-on\]\) \{ scroll-padding-top: ([^;]+); \}", self.css, re.M)
        self.assertIsNotNone(rule, ":root の上の余白の規則が無い")
        self.assertEqual(rule.group(1), "calc(env(safe-area-inset-top, 0px) + var(--hp-bar-h, 0px))")

    def test_bar_holds_only_the_tabs(self):
        # 全部推奨どおりの案内と保存の状態は、貼り付く箱の前の貼り付かない箱に置く
        f = render_page("board", board_tabs)
        self.assertRegex(f, r'</header>\n<div class="hp-guide"><p class="hp-allrec">[^<]*</p>'
                            r'<p class="hp-store" id="hp-store" aria-live="polite">[^<]*</p></div>\n<div class="hp-bar"><nav class="hp-tabbar"')
        bar = re.search(r'<div class="hp-bar">(.*?)</div>\n<main', f, re.S).group(1)
        self.assertNotIn("hp-allrec", bar)
        self.assertNotIn("hp-store", bar)
        # タブの無い答えるページには、貼り付く箱を置かない
        f = render_page("decide")
        self.assertIn('<div class="hp-guide">', f)
        self.assertNotIn('class="hp-bar"', f)


# ---------------------------------------------------------------- 本文のフォントの太さ（#715）

# 等幅のフォントの並び。日本語は本文と同じ BIZ UDPGothic で描き、日本語でない記号は Menlo に残す（page.css の注記）
MONO_STACK = '"IBM Plex Mono", ui-monospace, Menlo, "BIZ UDPGothic", monospace'
# ゲート1 の反例: 札の規則のフォントだけを本文のフォントへ戻す。規則の中だけを見る検査を抜け、札の 500 が本文のフォントに付く
FONT_OVERRIDE_CSS = "\n.hp-card-head .hp-tag { font-family: var(--font-body); }\n"
# CSS の読み方は build.py のものを使う（書き手の本文の CSS の太さを見る E-B2 と同じ読み方・#764）
font_loads, css_blocks, first_family = build.font_loads, build.css_blocks, build.first_family
_FONT_RESET_PROPS, _NESTED_FONT, _IMPORTANT_RE = build._FONT_RESET_PROPS, build._NESTED_FONT, build._IMPORTANT_RE
_FONT_CODE_RE = re.compile(r"font-weight|font-family|fontWeight|fontFamily")


def read_file(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def font_rule_errors(page_css, status_css, template_text, code_texts=(), mono_stack=MONO_STACK, diagram_css=""):
    """本文のフォントの太さの決まり（page.css の --font-body と --font-mono の注記）を破る宣言を、
    (ファイル, 選び方, 性質, 値, 理由) の並びで返す。本文のフォントになる道を body の規則からの受け継ぎだけに絞るので、
    規則の文字だけで、本文のフォントに読み込まない太さが付かないことを言える（#715 の plan の DJ-2）。"""
    errs = []
    loads = font_loads(template_text)
    files = (("page.css", css_blocks(page_css)), ("status.css", css_blocks(status_css)), ("diagram.css", css_blocks(diagram_css)))
    defs, body_rule = {}, False
    for fname, blocks in files:
        for path, decls in blocks:
            sel = " ".join(path)
            if decls is None:
                errs.append((fname, sel, "", "", "ブロックの外の文は読めない（@import でほかの CSS を読むと、"
                             "太さとフォントを決める場所が page.css・status.css・diagram.css の外に出る）"))
                continue
            for prop, val in decls:
                if prop in ("--font-body", "--font-mono"):
                    if path != (":root",):
                        errs.append((fname, sel, prop, val, "%s を定義してよいのは、いちばん外の :root の規則だけ"
                                     "（要素や幅の条件ごとに定義し直すと、var(--font-mono) が本文のフォントを指しうる）" % prop))
                    elif _IMPORTANT_RE.search(val) or prop in defs:
                        errs.append((fname, sel, prop, val, "%s は !important を付けずに1回だけ定義する" % prop))
                    else:
                        defs[prop] = val
                elif path == ("body",) and (prop, val) == ("font-family", "var(--font-body)"):
                    body_rule = True
    for prop in ("--font-body", "--font-mono"):
        if prop not in defs:
            errs.append(("page.css", ":root", prop, "", "%s の定義が :root に無い" % prop))
        elif first_family(defs[prop]) not in loads:
            errs.append(("page.css", ":root", prop, defs[prop], "最初のフォントを template.html で読み込んでいない（読み込むのは %s）"
                         % "・".join(sorted(loads))))
    if defs.get("--font-mono", mono_stack) != mono_stack:
        errs.append(("page.css", ":root", "--font-mono", defs["--font-mono"], "等幅のフォントの並びが %s でない"
                     "（BIZ UDPGothic を IBM Plex Mono のすぐ後ろに置くと、日本語でない記号まで全角の幅に変わる）" % mono_stack))
    if not body_rule:
        errs.append(("page.css", "body", "font-family", "", "body の規則に font-family: var(--font-body) が無い"
                     "（本文のフォントは body の規則で決め、ほかの要素に受け継がせる）"))
    body_font = first_family(defs.get("--font-body", ""))
    mono_font = first_family(defs.get("--font-mono", ""))
    for fname, blocks in files:
        for path, decls in blocks:
            if not decls:
                continue
            sel = " ".join(path)
            # フォントを決めるのは、規則の中で最後に書いた font-family・font・all か、フォントを決め直す入れ子の規則である
            # （font: inherit と all はフォントを受け継ぎに戻す）
            fam = [(p, v) for p, v in decls if p in _FONT_RESET_PROPS + (_NESTED_FONT,)]
            mono = bool(fam) and fam[-1] == ("font-family", "var(--font-mono)")
            font = mono_font if mono else body_font
            allowed = loads.get(font, set())
            for prop, val in decls:
                if prop not in ("font-family", "font-weight", "font", "all"):
                    continue
                if _IMPORTANT_RE.search(val):
                    errs.append((fname, sel, prop, val, "フォントと太さの宣言に !important を付けない"
                                 "（font: inherit で受け継いだ要素に、別の規則の太さだけが残りうる）"))
                elif prop == "font-family":
                    if val == "var(--font-body)" and path != ("body",):
                        errs.append((fname, sel, prop, val, "var(--font-body) を書いてよいのは body の規則だけ（ほかの規則で"
                                     "フォントを本文のフォントへ戻すと、等幅の規則に書いた 500 が本文のフォントに付きうる）"))
                    elif val not in ("var(--font-mono)", "var(--font-body)"):
                        errs.append((fname, sel, prop, val, "font-family は var(--font-mono) か、body の規則の var(--font-body) だけにする"
                                     "（フォントの名前や inherit を直接書かない）"))
                elif prop == "all":
                    continue
                elif prop == "font":
                    if val != "inherit":
                        errs.append((fname, sel, prop, val, "font の一括の指定は inherit だけにする（太さとフォントを一緒に決めてしまう）"))
                elif val != "inherit":
                    w = {"normal": 400, "bold": 700}.get(val, int(val) if val.isdigit() else None)
                    if w is None:
                        errs.append((fname, sel, prop, val, "font-weight は数か normal・bold・inherit で書く"
                                     "（bolder・lighter・var() では、描く太さがこの規則から決まらない）"))
                    elif w not in allowed:
                        errs.append((fname, sel, prop, val, "%s の読み込む太さ（%s）に無い。ブラウザは黙って近い太さで描く%s"
                                     % (font, "・".join(str(x) for x in sorted(allowed)),
                                        "" if mono else "（等幅の太さにするなら、font-family: var(--font-mono) を"
                                        "同じ規則の、フォントを決める最後の宣言として書く）")))
    for fname, text in code_texts:
        for m in _FONT_CODE_RE.finditer(text):
            errs.append((fname, "%d 行目" % (text.count("\n", 0, m.start()) + 1), "", m.group(0),
                         "太さとフォントは page.css・status.css・diagram.css の規則だけで指定する"))
    return errs


def font_errors_text(errs):
    return "\n".join("%s の `%s` の %s: %s … %s" % e for e in errs)


def body_font_weights():
    """本文のフォントの名前と、template.html が読み込むその太さ。"""
    defs = dict(d for path, decls in css_blocks(read_file(build.CSS)) if path == (":root",) for d in decls)
    name = first_family(defs["--font-body"])
    return name, font_loads(read_file(build.TEMPLATE)).get(name, set())


class FontWeightCss(unittest.TestCase):
    """本文のフォント（BIZ UDPGothic）に、読み込まない太さ（500 など）が付かないことを、規則の文字で見る（#715）。
    ブラウザが無くても走り、描かない状態（押したボタン・フォーカス）や描かないページの規則も見る。描いた要素の計算値は
    BrowserLayout の test_body_font_weights_are_loaded が見る。"""

    @classmethod
    def setUpClass(cls):
        cls.page = read_file(build.CSS)
        cls.status = read_file(build.STATUS_CSS)
        cls.diagram = read_file(build.DIAGRAM_CSS)  # 図のあるページにだけ入る CSS（#813）も同じ決まりで見る
        cls.template = read_file(build.TEMPLATE)
        # build.py のうち、本文の CSS の太さを見る区間（E-B2）は、性質の名前を読むために持つので除く。ページには何も描かない
        code, n = re.subn(r"# -+ 本文の CSS の太さ（E-B2）\n.*?(?=\n# -{10,} )", "", read_file(BUILD), flags=re.S)
        assert n == 1, "build.py の E-B2 の区間が1つでない"
        cls.code = (("build.py", code),) + tuple((os.path.basename(p), read_file(p)) for p in (build.JS, build.TABS_JS, build.DIAGRAM_JS))

    def errors(self, page=None, status=None, template=None, code=None, diagram=None):
        return font_rule_errors(self.page if page is None else page, self.status if status is None else status,
                                self.template if template is None else template, self.code if code is None else code,
                                diagram_css=self.diagram if diagram is None else diagram)

    def test_skill_follows_the_rule(self):
        errs = self.errors()
        self.assertEqual(errs, [], font_errors_text(errs))

    def test_loads_and_stacks(self):
        # 検査は太さを template.html の読み込みから読むが、page.css の注記は「400 と 700」と名指ししている。
        # 読み込みを変えたら注記も直すよう、いまの読み込みをここで止める
        self.assertEqual(font_loads(self.template), {"BIZ UDPGothic": {400, 700}, "IBM Plex Mono": {400, 500}})
        defs = dict(d for path, decls in css_blocks(self.page) if path == (":root",) for d in decls)
        self.assertEqual(defs["--font-mono"], MONO_STACK)

    @staticmethod
    def sub(text, pattern, repl):
        new, n = re.subn(pattern, repl, text, count=1, flags=re.M | re.S)
        assert n == 1, pattern
        return new

    def test_positive_controls(self):
        # 本物の CSS の写しを1か所ずつ壊し、期待した規則と値の誤りだけが出ることを見る
        tab_400 = r"(^\.hp-tab \{[^}]*?)font-weight: 400;"
        cases = [
            ("本文のフォントの規則に 500", {"page": self.sub(self.page, tab_400, r"\1font-weight: 500;")},
             [("page.css", ".hp-tab", "font-weight", "500")]),
            ("札の規則から等幅の指定を消す",
             {"page": self.sub(self.page, r"(^\.hp-tag \{[^}]*?)  font-family: var\(--font-mono\);\n", r"\1")},
             [("page.css", ".hp-tag", "font-weight", "500")]),
            ("状況の部品の題を 600",
             {"status": self.sub(self.status, r"(^\.hp-state-title \{[^}]*?)font-weight: 700;", r"\1font-weight: 600;")},
             [("status.css", ".hp-state-title", "font-weight", "600")]),
            ("一括の指定で太さとフォント", {"page": self.page + "\n.hp-x { font: 500 16px/1.5 var(--font-body); }\n"},
             [("page.css", ".hp-x", "font", "500 16px/1.5 var(--font-body)")]),
            ("フォントの名前を直接書く",
             {"page": self.sub(self.page, r"(^\.hp-tag \{[^}]*?)font-family: var\(--font-mono\);",
                               r'\1font-family: "IBM Plex Mono", monospace;')},
             [("page.css", ".hp-tag", "font-family", '"IBM Plex Mono", monospace'), ("page.css", ".hp-tag", "font-weight", "500")]),
            ("太さを変数で書く", {"page": self.sub(self.page, tab_400, r"\1font-weight: var(--w);")},
             [("page.css", ".hp-tab", "font-weight", "var(--w)")]),
            ("札のフォントだけを本文のフォントへ戻す（ゲート1 の反例）",
             {"page": self.page + FONT_OVERRIDE_CSS},
             [("page.css", ".hp-card-head .hp-tag", "font-family", "var(--font-body)")]),
            ("状況の部品の題のフォントだけを本文のフォントへ戻す（設計SO の反例）",
             {"status": self.status + "\n.hp-state-waiting .hp-state-title { font-family: var(--font-body); }\n"},
             [("status.css", ".hp-state-waiting .hp-state-title", "font-family", "var(--font-body)")]),
            ("フォントを inherit で受け継ぐ", {"page": self.page + "\n.hp-y { font-family: inherit; }\n"},
             [("page.css", ".hp-y", "font-family", "inherit")]),
            ("等幅の変数を要素ごとに定義し直す", {"page": self.page + "\n.hp-card { --font-mono: var(--font-body); }\n"},
             [("page.css", ".hp-card", "--font-mono", "var(--font-body)")]),
            ("太さに !important",
             {"page": self.sub(self.page, r"(^\.hp-tag \{[^}]*?)font-weight: 500;", r"\1font-weight: 500 !important;")},
             [("page.css", ".hp-tag", "font-weight", "500 !important")]),
            ("等幅の並びを issue の本文の並びにする",
             {"page": self.page.replace(MONO_STACK, '"IBM Plex Mono", "BIZ UDPGothic", ui-monospace, Menlo, monospace')},
             [("page.css", ":root", "--font-mono", '"IBM Plex Mono", "BIZ UDPGothic", ui-monospace, Menlo, monospace')]),
            # 図の CSS（#813）も同じ決まりで見る。最初の版は SVG に本文のフォントを書き直していた
            ("図の SVG のフォントを本文のフォントへ戻す",
             {"diagram": self.diagram + "\n.hp-diagram-canvas svg { font-family: var(--font-body); }\n"},
             [("diagram.css", ".hp-diagram-canvas svg", "font-family", "var(--font-body)")]),
            ("図の Mermaid の元を 500 にする（本文のフォントのまま）",
             {"diagram": self.diagram + "\n.hp-diagram-src summary { font-weight: 500; }\n"},
             [("diagram.css", ".hp-diagram-src summary", "font-weight", "500")]),
            ("script で太さを指定する", {"code": self.code + (("page.js", 'el.style.fontWeight = "500";'),)},
             [("page.js", "1 行目", "", "fontWeight")]),
            # 実装SO（Codex）の反例。どれも、前の読み方では検査を黙って通った
            ("等幅を指定したあとに font: inherit で受け継ぎに戻す",
             {"page": self.page + "\n.hp-card-head .hp-tag:hover { font-family: var(--font-mono); font: inherit; font-weight: 500; }\n"},
             [("page.css", ".hp-card-head .hp-tag:hover", "font-weight", "500")]),
            ("性質の名前を大文字で書く", {"page": self.page + "\n.hp-card-head .hp-tag:hover { FONT-FAMILY: var(--font-body); }\n"},
             [("page.css", ".hp-card-head .hp-tag:hover", "font-family", "var(--font-body)")]),
            ("入れ子の規則を持つ規則の宣言",
             {"page": self.page + '\n.hp-card-head .hp-tag:hover { font-family: var(--font-body); &::before { content: "x"; } }\n'},
             [("page.css", ".hp-card-head .hp-tag:hover", "font-family", "var(--font-body)")]),
            ("幅の条件の中の :root で等幅の変数を定義し直す",
             {"page": self.page + "\n@media (min-width: 1600px) { :root { --font-mono: var(--font-body) !important; } }\n"},
             [("page.css", "@media (min-width: 1600px) :root", "--font-mono", "var(--font-body) !important")]),
            ("引用符の中の閉じ括弧", {"page": self.page + '\n.hp-x::after { content: "}"; font-weight: 500; }\n'},
             [("page.css", ".hp-x::after", "font-weight", "500")]),
            ("ほかの CSS を読み込む", {"page": '@import url("extra.css");\n' + self.page},
             [("page.css", '@import url("extra.css")', "", "")]),
            # Copilot のレビューの反例
            ("入れ子の規則でフォントを受け継ぎに戻す",
             {"page": self.page + "\n.hp-card-head .hp-tag:hover { font-family: var(--font-mono); & { font: inherit; } font-weight: 500; }\n"},
             [("page.css", ".hp-card-head .hp-tag:hover", "font-weight", "500")]),
            ("all でフォントを受け継ぎに戻す",
             {"page": self.page + "\n.hp-card-head .hp-tag:hover { font-family: var(--font-mono); all: inherit; font-weight: 500; }\n"},
             [("page.css", ".hp-card-head .hp-tag:hover", "font-weight", "500")]),
            # 宣言の順で決めるので、入れ子の規則のあとで等幅に決め直せば誤りにしない
            ("入れ子の規則のあとで等幅に決め直す（誤りにならない）",
             {"page": self.page + "\n.hp-card-head .hp-tag:hover { & { font: inherit; } font-family: var(--font-mono); font-weight: 500; }\n"},
             []),
            ("body の規則から本文のフォントを消す",
             {"page": self.sub(self.page, r"(^body \{[^}]*?)  font-family: var\(--font-body\);\n", r"\1")},
             [("page.css", "body", "font-family", "")]),
        ]
        for name, change, want in cases:
            with self.subTest(name):
                errs = self.errors(**change)
                self.assertEqual([e[:4] for e in errs], want, font_errors_text(errs))
                self.assertTrue(all(e[4] for e in errs))

    def test_why_is_readable(self):
        # 落ちた文から、どの規則のどの値を、どのフォントの読み込む太さと比べたかが読める
        errs = self.errors(page=self.sub(self.page, r"(^\.hp-tab \{[^}]*?)font-weight: 400;", r"\1font-weight: 500;"))
        self.assertEqual(len(errs), 1)
        self.assertIn("BIZ UDPGothic の読み込む太さ（400・700）に無い", errs[0][4])
        self.assertIn("font-family: var(--font-mono) を同じ規則の、フォントを決める最後の宣言として書く", errs[0][4])
        errs = self.errors(page=self.page + FONT_OVERRIDE_CSS)
        self.assertIn("等幅の規則に書いた 500 が本文のフォントに付きうる", errs[0][4])

    def test_template_loads_bound_the_weights(self):
        # 読み込みから 700 を外すと、本文のフォントの 700 の規則がすべて落ちる（テストに太さを直接書いていない）
        errs = self.errors(template=self.template.replace("BIZ+UDPGothic:wght@400;700", "BIZ+UDPGothic:wght@400"))
        self.assertGreater(len(errs), 10)
        self.assertEqual({(e[2], e[3]) for e in errs}, {("font-weight", "700")}, font_errors_text(errs))


class BodyWeights(unittest.TestCase):
    """E-B2: --body の CSS に、読み込まない太さ（500 など）があれば止める（#764）。"""

    def got(self, body):
        d = copy.deepcopy(example("grasp"))
        errors = build.validate(d, body=body)
        self.assertEqual({(c, p) for c, p, _ in errors} - {("E-B2", "--body")}, set(), errors)
        return [m for _, _, m in errors]

    def test_stops_weights_that_are_not_loaded(self):
        cases = [
            ("本文のフォントの 500", "<style>.x { font-weight: 500; }</style>", ".x の規則の font-weight: 500"),
            ("一括の指定の 600", '<style>.x { font: 600 16px/1.5 var(--font-body); }</style>', ".x の規則の font: 600"),
            ("名前で書いた本文のフォント", '<style>.x { font: 500 16px "BIZ UDPGothic", sans-serif; }</style>', ".x の規則の font: 500"),
            ("一括の指定で、大きさは変数", "<style>.x { font: 600 var(--fs)/1.5 var(--font-body); }</style>", ".x の規則の font: 600"),
            ("幅の条件の中", "<style>@media (max-width: 600px) { .x b { font-weight: 300; } }</style>",
             "@media (max-width: 600px) .x b の規則の font-weight: 300"),
            ("入れ子の規則", "<style>.x { color: red; & b { font-weight: 800; } }</style>", ".x & b の規則の font-weight: 800"),
            ("!important と大文字", "<style>.x { FONT-WEIGHT: 500 !IMPORTANT }</style>", ".x の規則の font-weight: 500 !IMPORTANT"),
            ("style 属性", '<div>\n<b style="color: red; font-weight: 600">x</b></div>', "2 行目の <b> の style 属性の font-weight: 600"),
            ("等幅の 700", "<style>.x { font-family: var(--font-mono); font-weight: 700; }</style>", ".x の規則の font-weight: 700"),
            ("等幅のあとで受け継ぎに戻す", "<style>.x { font-family: var(--font-mono); font: inherit; font-weight: 500; }</style>",
             ".x の規則の font-weight: 500"),
            ("SVG の中の style", "<svg><style>text { font-weight: 500 }</style></svg>", "text の規則の font-weight: 500"),
            # Copilot のレビューの反例と、同じ種類のもの
            ("符号の付いた数", "<style>.x { font: +500 16px var(--font-body); }</style>", ".x の規則の font: +500"),
            ("指数で書いた数", "<style>.x { font: 5e2 16px var(--font-body); }</style>", ".x の規則の font: 5e2"),
            ("閉じていない規則", "<style>.x { font-weight: 500</style>", ".x の規則の font-weight: 500"),
            ("幅の条件の中の閉じていない規則", "<style>@media print { .x { color: red; font-weight: 500;</style>",
             "@media print .x の規則の font-weight: 500"),
            ("閉じていない引用符は、行の終わりで閉じる", '<style>.x::before { content: "a;\n} .y { font-weight: 500 }</style>',
             ".y の規則の font-weight: 500"),
            ("太さのあとに var() が続く", "<style>.x { font: 500 var(--a) var(--b) var(--font-body); }</style>", ".x の規則の font: 500"),
            ("!important のフォントは、あとの宣言に負けない",
             "<style>.x { font-family: var(--font-body) !important; font-family: var(--font-mono); font-weight: 500; }</style>",
             ".x の規則の font-weight: 500"),
            ("同じ要素を選ぶ入れ子の規則の !important",
             "<style>.x { &.y { font-family: var(--font-body) !important } font-family: var(--font-mono); font-weight: 500 }</style>",
             ".x の規則の font-weight: 500"),
            ("同じ要素を選ぶ入れ子の規則", "<style>.x { font-family: var(--font-mono); font-weight: 500; .dark & { font-family: var(--font-body) } }</style>",
             ".x の規則の font-weight: 500"),
            ("入れ子の幅の条件", "<style>.x { font-family: var(--font-mono); font-weight: 500; @media print { font-family: var(--font-body) } }</style>",
             ".x の規則の font-weight: 500"),
            # 入れ子の条件を満たすときと満たさないときの、どちらかだけで誤りになるもの
            ("条件の外だけで誤り", "<style>.x { font-family: var(--font-mono); font-weight: 700; @media print { font-family: var(--font-body) } }</style>",
             ".x の規則の font-weight: 700"),
            ("入れ子の規則の太さが、外側の等幅に付く", "<style>.x { font-family: var(--font-mono); &:hover { font-weight: 700 } }</style>",
             ".x &:hover の規則の font-weight: 700"),
            ("優先度の高い入れ子の規則は、あとの宣言に負けない",
             "<style>.x { @media print { &:hover { font-family: var(--font-body) } } font-family: var(--font-mono); font-weight: 500 }</style>",
             ".x の規則の font-weight: 500"),
            # ブラウザが捨てる宣言は、前の太さを消さない
            ("大きさとフォントの無い font", "<style>.x { font-weight: 500; font: italic; }</style>", ".x の規則の font-weight: 500"),
            ("大きさのあとの数", "<style>.x { font-weight: 500; font: 16px 700 var2; }</style>", ".x の規則の font-weight: 500"),
            ("all の知らない値", "<style>.x { font-weight: 500; all: nonsense; }</style>", ".x の規則の font-weight: 500"),
            # 優先される強さが読み切れない入れ子の規則は、どちらが勝つ場合も見る
            ("入れ子の @layer",
             "<style>.x { font-family: var(--font-body); @layer fonts { font-family: var(--font-mono); font-weight: 500 } }</style>",
             ".x @layer fonts の規則の font-weight: 500"),
            ("入れ子の :where()",
             "<style>.x { &:where(.y) { font-family: var(--font-mono); font-weight: 500 } font-family: var(--font-body) }</style>",
             ".x &:where(.y) の規則の font-weight: 500"),
            ("クラスの多い選び方は、あとの少ない選び方に負けない",
             "<style>.x { &.y.z { font-family: var(--font-body) } &.y { font-family: var(--font-mono); font-weight: 500 } }</style>",
             ".x &.y の規則の font-weight: 500"),
            ("var() の中の空白", "<style>.x { font-family: var( --font-body ); font-weight: 500 }</style>", ".x の規則の font-weight: 500"),
            ("var() の中の空白（等幅）", "<style>.x { font: 700 1em var( --font-mono , monospace) }</style>", ".x の規則の font: 700"),
        ]
        for name, body, at in cases:
            with self.subTest(name):
                got = self.got(body)
                self.assertEqual(len(got), 1, got)
                self.assertIn("（" + at, got[0])
                self.assertIn("読み込まない太さ", got[0])

    def test_stops_weights_that_the_rule_does_not_decide(self):
        for value in ("font-weight: var(--w)", "font-weight: bolder", "font-weight: lighter", "font-weight: calc(300 + 200)",
                      "font: var(--w) 16px var(--font-body)", "font: var(--f)",
                      # 太さと大きさのどちらの var() か決まらないもの、単位の無い calc()（Copilot のレビューの反例と、同じ種類のもの）
                      "font: var(--w) var(--fs) var(--font-body)", "font: var(--w) var(--fs)/1.5 var(--font-body), sans-serif",
                      'font: var(--w) var(--fs) "BIZ UDPGothic"', "font: calc(500) 16px var(--font-body)",
                      "font: calc(500) var(--fs) var(--font-body)", "font: italic var(--rest)"):
            with self.subTest(value):
                got = self.got("<style>.x { %s; }</style>" % value)
                self.assertEqual(len(got), 1, got)
                self.assertIn("この規則から決まらない", got[0])

    def test_passes_loaded_weights_and_other_fonts(self):
        cases = [
            "<style>.x { font-weight: 400 } .y { font-weight: 700 } .z { font-weight: bold } .w { font-weight: normal }</style>",
            "<style>.x { font-weight: inherit } .y { font: inherit } .z { font: italic 16px var(--font-body) }</style>",
            "<style>.x { font: oblique 10deg 700 clamp(14px, 2vw, 18px) / 1.5 var(--font-body) } .y { font: caption }</style>",
            "<style>.x { font: 700 var(--fs) var(--font-body) }</style>",
            "<style>.x { font-family: var(--font-mono); font-weight: 500 } .y { font: 500 13px var(--font-mono) }</style>",
            '<style>.x { font-family: "IBM Plex Mono", monospace; font-weight: 500 }</style>',
            # ほかのフォントは、本文が Google Fonts から自分で読み込めるので、太さを見ない
            '<style>.x { font-family: "Zen Old Mincho", serif; font-weight: 500 } .y { font: 600 20px "Noto Serif JP" }</style>',
            "<style>.x { font-family: var(--my-font); font-weight: 900 }</style>",
            '<style>@font-face { font-family: "X"; font-weight: 500; src: url(data:font/woff2;base64,AA) }</style>',
            '<style>/* font-weight: 500 */ .x::after { content: "font-weight: 500;" }</style>',
            '<p>font-weight: 500</p><template><style>.x { font-weight: 500 }</style></template><script>var s = "font-weight: 500";</script>',
            '<svg><text font-weight="500">x</text></svg>',
            # Copilot のレビューの反例と、同じ種類のもの
            "<style>.x { font-weight: +700 } .y { font: +700 16px var(--font-body) } .z { font-weight: 7e2 }</style>",
            "<style>.x { font: var(--fs) var(--font-body) } .y { font: 700 var(--v) var(--fs) var(--font-body) }</style>",
            "<style>.x { font: 700 var(--rest) } .y { font: oblique calc(5deg * 2) 700 calc(var(--u) * 2px) var(--font-body) }</style>",
            "<style>.x { font: 700 min(10vw, max(calc(var(--u) * 1px), 16px)) var(--font-body) } .y { font: 0/0 var(--font-body) }</style>",
            "<style>.x { font-family: var(--font-mono) !important; font-family: var(--font-body); font-weight: 500 }</style>",
            # 別の要素を選ぶ入れ子の規則のフォントは、外側の規則の等幅を変えない
            "<style>.x { font-family: var(--font-mono); font-weight: 500; & span { font-family: var(--font-body); font-weight: 700 } }</style>",
            "<style>.x { font-family: var(--font-mono); font-weight: 500; > b, &:hover + b { font: 700 1em var(--font-body) } }</style>",
            "<style>.x { font-family: var(--font-mono); font-weight: 500; &::before { font: 400 1em var(--font-body) } }</style>",
            "<style>.x { font-family: var(--font-mono); font-weight: 500; @media print { b { font: 400 1em var(--font-body) } } }</style>",
            # 入れ子の条件を満たすときも満たさないときも、読み込んだ太さで描く
            "<style>.x { font-family: var(--font-mono); font-weight: 500; &:hover { font-family: var(--font-mono) } }</style>",
            "<style>.x { font-family: var(--font-mono); font-weight: 500; &.y { font: 700 1em var(--font-body) } }</style>",
            "<style>.x { &:not(.y), &:nth-child(2n + 1), &[hidden], .dark &, & b { font: 500 1em var(--font-mono) } font-weight: 700 }</style>",
            "<style>.x { font-family: var(--font-mono); @media print { font-weight: 500 } &:hover { font-weight: 500 } }</style>",
            "<style>.x { @media print { font-family: var(--font-mono); font-weight: 500 !important } }</style>",
            # 名前の先頭が同じだけの、ほかの変数
            "<style>.x { font-family: var(--font-monochrome); font-weight: 700 } .y { font: 500 1em var(--FONT-BODY) }</style>",
        ]
        for body in cases:
            with self.subTest(body):
                self.assertEqual(self.got(body), [])

    def test_all_weights_are_listed_and_the_way_out_is_written(self):
        got = self.got("<style>.a { font-weight: 500 } .b { font-weight: 700 } .c { font-weight: 600 }</style>")
        self.assertEqual([re.search(r"（(\.\w)", m).group(1) for m in got], [".a", ".c"])
        self.assertIn("BIZ UDPGothic では読み込まない太さ", got[0])
        self.assertIn("400・700 のどれかで書く", got[0])
        self.assertIn("font-family: var(--font-mono) を同じ規則に書けば 400・500 が使える", got[0])

    def test_allowed_weights_come_from_the_template(self):
        # 許す太さを二重に書いていない: 型の読み込みから 700 を外すと、700 も止まる
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "template.html")
            with open(path, "w", encoding="utf-8") as f:
                f.write(read_file(build.TEMPLATE).replace("BIZ+UDPGothic:wght@400;700", "BIZ+UDPGothic:wght@400"))
            with unittest.mock.patch.object(build, "TEMPLATE", path):
                self.assertEqual(len(self.got("<style>.x { font-weight: 700 }</style>")), 1)

    def test_cli_stops_check_and_build(self):
        with tempfile.TemporaryDirectory() as tmp:
            body, out = os.path.join(tmp, "body.html"), os.path.join(tmp, "out.html")
            with open(body, "w", encoding="utf-8") as f:
                f.write("<style>.x { font-weight: 500 }</style><p class=\"x\">x</p>")
            data = os.path.join(EXAMPLES, "grasp.json")
            for args in (("check", data, "--body", body), ("build", data, "--body", body, "-o", out, "--tmux", "off")):
                with self.subTest(args[0]):
                    code, _, err = run_cli(*args)
                    self.assertEqual(code, 1, err)
                    self.assertIn("E-B2 --body: 本文の CSS の太さの誤り", err)
            self.assertFalse(os.path.exists(out))


_CHROME_GLOBS = ("~/Library/Caches/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-*/chrome-headless-shell",
                 "~/.cache/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-*/chrome-headless-shell")
_CHROME_APPS = ("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",)
_CHROME_NAMES = ("chrome-headless-shell", "google-chrome", "google-chrome-stable", "chromium", "chromium-browser")


def find_chrome():
    given = os.environ.get("HP_CHROME")
    if given:
        return given if os.path.isfile(given) and os.access(given, os.X_OK) else None
    cands = []
    for g in _CHROME_GLOBS:
        cands += sorted(glob.glob(os.path.expanduser(g)), reverse=True)
    cands += list(_CHROME_APPS)
    cands += [w for w in (shutil.which(n) for n in _CHROME_NAMES) if w]
    for c in cands:
        if os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    return None


# ページに足す測る script。飛ぶ先ごとに、先頭へ戻してから、ページの中のリンクを1つ足して押し（tabs.js は押したリンクを
# 取り込みの段階で受ける）、飛んだ先の矩形・覆っている帯の下端・その位置の一番上の要素を測る。最後に、ページを最後まで
# 送って、案内が流れて帯だけが残るかを測る。
MEASURE_JS = r"""
<script>
(function () {
  var SPEC = __SPEC__;
  function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
  function box(el) { var r = el.getBoundingClientRect(); return {top: r.top, bottom: r.bottom, left: r.left, width: r.width, height: r.height}; }
  function cover() {
    var b = document.querySelector(".hp-bar");
    if (!b || getComputedStyle(b).position !== "sticky") { return 0; }
    return Math.max(0, b.getBoundingClientRect().bottom);
  }
  function probe(el) {
    var r = el.getBoundingClientRect();
    var x = r.left + Math.min(24, r.width / 2), y = r.top + Math.min(10, r.height / 2);
    var hit = (y >= 0 && y < innerHeight) ? document.elementFromPoint(x, y) : null;
    return {rect: box(el), cover: cover(), vh: innerHeight, hit: !!hit && (hit === el || el.contains(hit)),
            hit_what: hit ? String(hit.className || hit.tagName) : null, sy: scrollY};
  }
  async function jump(id) {
    var el = document.getElementById(id);
    if (!el) { return {id: id, found: false}; }
    // ページの終わりで送りが止まると、帯に隠れる位置まで送れずに崩れを見逃す（#724 で表の最初の行を見逃した）。
    // 測るあいだだけページの下に空きを足す
    if (!document.getElementById("hp-measure-pad")) {
      var pad = document.createElement("div");
      pad.id = "hp-measure-pad"; pad.style.height = "200vh";
      document.body.appendChild(pad);
    }
    scrollTo(0, 0); await sleep(200);
    var a = document.createElement("a");
    a.href = "#" + id; a.textContent = "."; a.style.cssText = "position:fixed;left:0;bottom:0;";
    document.body.appendChild(a); a.click(); a.remove();
    await sleep(1200);
    var o = probe(el); o.id = id; o.found = true; return o;
  }
  function layout() {
    var o = {vw: innerWidth, vh: innerHeight, overflow: document.documentElement.scrollWidth - document.documentElement.clientWidth};
    var b = document.querySelector(".hp-bar");
    o.bar = b ? {h: b.offsetHeight, pos: getComputedStyle(b).position} : null;
    o.meta = [].map.call(document.querySelectorAll(".hp-meta"), function (m) {
      var cs = getComputedStyle(m), lefts = {};
      var rows = [].map.call(m.querySelectorAll(":scope > .hp-meta-row"), function (r) {
        var dt = r.querySelector("dt"), dd = r.querySelector("dd"), rs = getComputedStyle(r);
        lefts[Math.round(r.getBoundingClientRect().left)] = 1;
        var c = dd.cloneNode(true);
        c.style.cssText = "position:absolute;visibility:hidden;white-space:nowrap;width:auto;max-width:none;flex:none";
        r.appendChild(c); var nat = c.getBoundingClientRect().width; c.remove();
        // 行の数は文字の範囲の高さで数える（2列のとき、隣の行に合わせて値の箱だけが高くなることがある）
        var rg = document.createRange(); rg.selectNodeContents(dd);
        return {k: dt.textContent, dt: box(dt), dd: box(dd), dd_text_h: rg.getBoundingClientRect().height, dd_nat: nat, lh: parseFloat(getComputedStyle(dd).lineHeight),
                inner: r.clientWidth - parseFloat(rs.paddingLeft) - parseFloat(rs.paddingRight), gap: parseFloat(rs.columnGap) || 0};
      });
      return {width: m.clientWidth, em: parseFloat(cs.fontSize), gap: parseFloat(cs.columnGap) || 0, cols: Object.keys(lefts).length, rows: rows};
    });
    o.tabrows = [].map.call(document.querySelectorAll(".hp-tabrow"), function (r) {
      var n = r.querySelector(":scope > .hp-tabrow-name"), t = r.querySelector(":scope > .hp-tabrow-tabs");
      var ns = n ? getComputedStyle(n) : null;
      return {w: r.getBoundingClientRect().width, tabs_w: t ? t.getBoundingClientRect().width : null,
              box: box(r), tabs: t ? box(t) : null, line: t ? parseFloat(getComputedStyle(t).borderLeftWidth) : null, name_box: n ? box(n) : null,
              name: n ? {w: n.getBoundingClientRect().width, h: n.getBoundingClientRect().height, lh: parseFloat(ns.lineHeight) || parseFloat(ns.fontSize) * 1.2,
                         title: n.getAttribute("title"), text: n.textContent} : null};
    });
    // 要素と、content のある ::before・::after の、計算されたフォントの最初の名前と太さの組（#715）。
    // body 自身と、表示を切り替える要素の値も見るため、表示されていない要素も集める。組ごとに例の要素を1つだけ返す
    var seen = {};
    o.fonts = [];
    [].forEach.call(document.querySelectorAll("body, body *"), function (e) {
      [null, "::before", "::after"].forEach(function (ps) {
        var cs = getComputedStyle(e, ps);
        if (ps && (cs.content === "none" || cs.content === "normal")) { return; }
        var fam = cs.fontFamily.split(",")[0].trim().replace(/^["']|["']$/g, ""), k = fam + "|" + cs.fontWeight;
        if (seen[k]) { return; }
        seen[k] = 1;
        var cls = typeof e.className === "string" && e.className ? "." + e.className.split(" ")[0] : "";
        o.fonts.push({family: fam, weight: cs.fontWeight, where: e.tagName.toLowerCase() + cls + (ps || "")});
      });
    });
    return o;
  }
  async function scrolled() {
    var pad = document.getElementById("hp-measure-pad");
    if (pad) { pad.remove(); }
    var max = document.documentElement.scrollHeight - innerHeight;
    var g = document.querySelector(".hp-allrec"), b = document.querySelector(".hp-bar");
    scrollTo(0, 0); await sleep(200);
    // 先頭での位置（ページの中の位置）。ページが短いと、帯が貼り付くところまで送れない
    var guide_doc_bottom = g ? g.getBoundingClientRect().bottom : null, bar_doc_top = b ? b.getBoundingClientRect().top : null;
    scrollTo(0, max); await sleep(400);
    var stuck = [].filter.call(document.querySelectorAll("body *"), function (e) {
      var p = getComputedStyle(e).position; return p === "sticky" || p === "fixed";
    }).map(function (e) { return String(e.className || e.tagName); });
    return {max: max, sy: scrollY, guide_doc_bottom: guide_doc_bottom, bar_doc_top: bar_doc_top,
            guide_bottom: g ? g.getBoundingClientRect().bottom : null,
            bar_top: b ? b.getBoundingClientRect().top : null, stuck: stuck};
  }
  async function run() {
    await sleep(500);
    var out = {layout: layout(), jumps: []};
    if (SPEC.hash) {
      var el = document.getElementById(SPEC.hash);
      out.hash = el ? probe(el) : {found: false};
      if (el) { out.hash.found = true; }
    }
    for (var i = 0; i < SPEC.targets.length; i++) { out.jumps.push(await jump(SPEC.targets[i])); }
    if (SPEC.scroll) { out.scrolled = await scrolled(); }
    var pre = document.createElement("pre");
    pre.id = "hp-measure-out"; pre.textContent = JSON.stringify(out);
    document.documentElement.appendChild(pre);
  }
  if (document.readyState === "complete") { run(); } else { window.addEventListener("load", run); }
})();
</script>
"""

_FONT_LINK_RE = re.compile(r'<link rel="stylesheet" href="https://fonts\.googleapis\.com/[^"]*">\n?')
_RUN_SCRIPT_RE = re.compile(r"<script>(?:(?!</script>).)*</script>", re.S)


def jump_targets(page):
    """飛ぶ先: 最初と最後のカード、各表の最初の行、本文の中の最後の表の行（id のあるもの）。
    表の最初の行は、表を包む箱が行の余白を切る形で崩れやすいので、どの表のものも見る（#724 の実装SO の指摘）。"""
    cards = re.findall(r'<article class="hp-card[^"]*" id="([^"]+)"', page)
    rows = re.findall(r'<tr id="([^"]+)"', page)
    firsts = []
    for body in re.findall(r"<table\b.*?</table>", page, re.S):
        m = re.search(r'<tr id="([^"]+)"', body)
        if m:
            firsts.append(m.group(1))
    out = []
    for t in cards[:1] + cards[-1:] + firsts + rows[-1:]:
        if t not in out:
            out.append(t)
    return out


class BrowserLayout(unittest.TestCase):
    """貼り付く帯と狭い画面の崩れを、headless の Chrome で開いて測る（#724）。幅は PR #709 と同じ 1280・600・560・400px に、
    表の行を縦に積むかの境目の 561px を足す。高さは 800px。飛んだ先は、上端が貼り付く帯の下端（帯が貼り付いていなければ 0）
    以上で画面の下端より上にあり、その位置の一番上の要素が飛んだ先かその中であることを見る（帯に覆われていない）。"""

    WIDTHS = (1280, 600, 561, 560, 400)
    ANSWER_PAGES = ("decide", "approve", "board", "board-tabs", "pick", "bundle")

    @classmethod
    def setUpClass(cls):
        cls.chrome = find_chrome()
        if not cls.chrome:
            if os.environ.get("HP_REQUIRE_BROWSER"):
                raise AssertionError("HP_REQUIRE_BROWSER が立っているのに、headless の Chrome が見つからない（HP_CHROME で場所を渡せる）")
            raise unittest.SkipTest("headless の Chrome が無い環境では、帯と飛んだ先をブラウザで確かめない")
        cls.tmp = tempfile.mkdtemp()
        pages = {
            "decide": ("decide", None, None), "approve": ("approve", None, None), "board": ("board", None, None),
            "board-tabs": ("board", board_tabs, None), "pick": ("pick", None, None), "bundle": ("bundle", None, None),
            "review": ("review", None, None), "map-tabs": ("map-tabs", None, example_body("map-tabs-body.html")),
            "rows3": ("board", rows_n(3), None), "rows6": ("board", rows_n(6), None), "longrow": ("board", long_row, None),
            "longref": ("approve", long_ref, None), "per-supervisor": ("board", per_supervisor_tabs, None),
            "map-status": ("map-status", None, example_body("map-status-body.html")),
        }
        # 描けない見本（検証で止まる）は測らず、その見本を使う検査だけを「描けない」で落とす（遮蔽の再現と分ける）
        cls.pages, cls.render_errors = {}, {}
        for k, (n, m, b) in pages.items():
            try:
                cls.pages[k] = render_page(n, m, body=b)
            except AssertionError as e:
                cls.render_errors[k] = str(e)[:300]
        # 本文のフォントの太さの陽性対照（#715）: 札の規則のフォントだけを本文のフォントへ戻すと、札の 500 が本文のフォントに付く
        if "approve" in cls.pages:
            cls.pages["font-override"] = cls.pages["approve"].replace("</style>", FONT_OVERRIDE_CSS + "</style>", 1)
        else:
            cls.render_errors["font-override"] = cls.render_errors.get("approve", "approve を描けない")
        runs = []
        for w in cls.WIDTHS:
            for k in cls.ANSWER_PAGES + ("review",):
                runs.append((k, w, False, None))
            for k in ("board-tabs", "map-tabs"):
                runs.append((k, w, True, None))
        for w in (1280, 400):
            runs += [("decide", w, False, cls.hash_target("decide")), ("board-tabs", w, False, cls.hash_target("board-tabs")),
                     ("longrow", w, False, None), ("longref", w, False, None), ("per-supervisor", w, False, None)]
        runs += [("longref", 560, False, None), ("rows3", 400, False, None), ("rows6", 400, False, None)]
        # 状況の部品のあるページ（status.css を埋め込む）と、太さの陽性対照のページは、幅 1280px で1回だけ測る（#715）
        runs += [("map-status", 1280, False, None), ("font-override", 1280, False, None)]
        # 太さの検査は、描けなかった見本を飛ばさずに落とすため、絞る前の一覧で回す
        cls.all_runs = list(runs)
        runs = [r for r in runs if r[0] in cls.pages]
        from concurrent.futures import ThreadPoolExecutor
        with ThreadPoolExecutor(max_workers=4) as ex:
            cls.results = dict(zip(runs, ex.map(lambda r: cls.measure(*r), runs)))

    @classmethod
    def hash_target(cls, key):
        return jump_targets(cls.pages[key])[-1] if key in cls.pages else None

    @classmethod
    def tearDownClass(cls):
        if getattr(cls, "tmp", None):
            shutil.rmtree(cls.tmp, ignore_errors=True)

    @classmethod
    def measure(cls, key, width, nojs, hash_target):
        html_text = build.standalone(cls.pages[key])
        html_text = _FONT_LINK_RE.sub("", html_text)  # 外へ読みに行かない（測る値は代わりの字の幅になる）
        if nojs:
            html_text = _RUN_SCRIPT_RE.sub("", html_text)
        targets = ["stop-rules"] if key == "map-tabs" else jump_targets(cls.pages[key])
        spec = {"targets": [] if hash_target else targets, "hash": hash_target, "scroll": not nojs and not hash_target}
        if hash_target and "</main>" in html_text:
            # URL の # で開くときは、ページが開く前に送りが決まる。ページの終わりで送りが止まって崩れを見逃さないよう、
            # 測るための空き（ページの中のリンクで飛ぶときに足すものと同じ）を本文のすぐあとに置いておく
            html_text = html_text.replace("</main>", '</main>\n<div id="hp-measure-pad" style="height:200vh"></div>', 1)
        html_text = html_text.replace("</body>", MEASURE_JS.replace("__SPEC__", json.dumps(spec)) + "</body>", 1)
        d = tempfile.mkdtemp(dir=cls.tmp)
        p = os.path.join(d, "page.html")
        with open(p, "w", encoding="utf-8") as fh:
            fh.write(html_text)
        # パスに # などが入っていても開けるよう、URI に変えてから # を付ける
        url = pathlib.Path(p).as_uri() + ("#" + hash_target if hash_target else "")
        args = [cls.chrome, "--headless", "--disable-gpu", "--hide-scrollbars", "--no-first-run", "--user-data-dir=" + os.path.join(d, "prof"),
                "--host-resolver-rules=MAP * ~NOTFOUND", "--window-size=%d,800" % width, "--virtual-time-budget=30000",
                "--run-all-compositor-stages-before-draw", "--dump-dom", url]
        r = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True, encoding="utf-8", timeout=120)
        m = re.search(r'<pre id="hp-measure-out">(.*?)</pre>', r.stdout, re.S)
        if not m:
            return {"error": "測れなかった: %s" % r.stderr[-400:]}
        return json.loads(html.unescape(m.group(1)))

    def result(self, key, width, nojs=False, hash_target=None):
        if key in self.render_errors:
            self.fail("見本 %s を描けない（遮蔽の再現ではない）: %s" % (key, self.render_errors[key]))
        out = self.results[(key, width, nojs, hash_target)]
        self.assertNotIn("error", out, out.get("error"))
        # Chrome が画面の大きさを指定どおりに使ったか（560px と 561px が別の CSS の分岐を測っているか）
        lay = out["layout"]
        self.assertEqual((lay["vw"], lay["vh"]), (width, 800), "画面の大きさが指定（%dx800）と違う: %sx%s" % (width, lay["vw"], lay["vh"]))
        return out

    def assert_clear(self, j, where):
        # 対象が見つからずに落ちたときは、遮蔽の再現と区別できるよう、その旨だけを言う
        self.assertTrue(j.get("found"), "%s: 飛ぶ先 %s がページに無い（遮蔽の再現ではない）" % (where, j.get("id")))
        r = j["rect"]
        self.assertGreater(r["height"], 0, "%s: %s の矩形が 0" % (where, j["id"]))
        self.assertGreaterEqual(r["top"], j["cover"] - 1, "%s: %s の上端 %.0f が帯の下端 %.0f より上（帯に隠れる）" % (where, j["id"], r["top"], j["cover"]))
        self.assertLess(r["top"], j["vh"], "%s: %s が画面より下にある（送られていない）" % (where, j["id"]))
        self.assertTrue(j["hit"], "%s: %s の上の位置に別の要素（%s）がある" % (where, j["id"], j["hit_what"]))
        # 飛んだ先の上には、帯の下端（帯が無ければ画面の上端）から 16px のあきを取る。横送りの箱の中の行は、行の余白が
        # 箱の上端で切られ、あきが 0 になりうる（#724）。丸めの揺れを見込んで 12px 以上を求める
        self.assertGreaterEqual(r["top"] - j["cover"], 12, "%s: %s の上のあきが %.0fpx（16px のはず）" % (where, j["id"], r["top"] - j["cover"]))

    def test_jumps_clear_the_bar(self):
        # 2: 答える部品のあるページで、カードと表の行へページの中のリンクで飛ぶ
        for k in self.ANSWER_PAGES:
            for w in self.WIDTHS:
                with self.subTest(page=k, width=w):
                    out = self.result(k, w)
                    self.assertTrue(out["jumps"])
                    for j in out["jumps"]:
                        self.assert_clear(j, "%s・幅 %d" % (k, w))
        # 段の多い帯（帯が高い）と、統括2人の判断ボード
        for k, w in (("rows3", 400), ("rows6", 400), ("per-supervisor", 1280), ("per-supervisor", 400)):
            with self.subTest(page=k, width=w):
                out = self.result(k, w)
                self.assertTrue(out["jumps"])
                for j in out["jumps"]:
                    self.assert_clear(j, "%s・幅 %d" % (k, w))

    def test_jumps_clear_the_bar_without_js(self):
        # 3: ページ自身の JS を外す。board-tabs は表の行とカード、map-tabs は本文の id（#stop-rules）
        for k in ("board-tabs", "map-tabs"):
            for w in self.WIDTHS:
                with self.subTest(page=k, width=w):
                    out = self.result(k, w, nojs=True)
                    self.assertTrue(out["jumps"])
                    for j in out["jumps"]:
                        self.assert_clear(j, "%s・JS なし・幅 %d" % (k, w))
                    bar = out["layout"]["bar"]
                    if bar:
                        self.assertNotEqual(bar["pos"], "sticky", "JS が動かないのに帯が貼り付いている")

    def test_open_with_hash(self):
        for k in ("decide", "board-tabs"):
            target = self.hash_target(k)
            for w in (1280, 400):
                with self.subTest(page=k, width=w):
                    j = self.result(k, w, hash_target=target)["hash"]
                    j["id"] = target
                    self.assert_clear(j, "%s・# で開く・幅 %d" % (k, w))

    def test_header_values_stay_on_one_line(self):
        # 1: ヘッダーの表（board）・束の送り元（bundle）・レビューの依頼（review）
        for k in ("board", "bundle", "review"):
            for w in self.WIDTHS:
                with self.subTest(page=k, width=w):
                    metas = self.result(k, w)["layout"]["meta"]
                    self.assertTrue(metas)
                    for m in metas:
                        want = 2 if m["width"] >= 2 * 24 * m["em"] + m["gap"] - 1 else 1
                        self.assertEqual(m["cols"], min(want, len(m["rows"])), "列の数（表の幅 %d）" % m["width"])
                        for r in m["rows"]:
                            if r["dd_nat"] <= r["inner"]:
                                self.assertEqual(round(r["dd_text_h"] / r["lh"]), 1, "%s の値が1行に収まらない" % r["k"])
                            if r["dt"]["width"] + r["gap"] + r["dd_nat"] <= r["inner"]:
                                self.assertAlmostEqual(r["dd"]["top"], r["dt"]["top"], delta=1, msg="%s の値が項目名の横に無い" % r["k"])
                            else:
                                # 横に1行で収まらない値は、項目名の下に回る（横に置いたまま狭く折り返さない）
                                self.assertGreaterEqual(r["dd"]["top"], r["dt"]["bottom"] - 1, "%s の値が項目名の下に回っていない" % r["k"])

    def test_bar_ratio(self):
        # 4: 幅 400px・高さ 800px で、帯が画面の 40% 以下
        for k in ("board-tabs", "rows3", "rows6", "per-supervisor"):
            with self.subTest(page=k):
                lay = self.result(k, 400)["layout"]
                self.assertEqual(lay["bar"]["pos"], "sticky")
                self.assertLessEqual(lay["bar"]["h"] / lay["vh"], 0.40, "帯 %dpx" % lay["bar"]["h"])
        self.assertEqual(len(self.result("rows6", 400)["layout"]["tabrows"]), 6)

    def test_long_row_name(self):
        # 5: 長い段の名前でも、タブの並びの幅が残り、ページが横にはみ出さない
        for w in (1280, 400):
            with self.subTest(width=w):
                lay = self.result("longrow", w)["layout"]
                self.assertEqual(lay["overflow"], 0)
                row = lay["tabrows"][0]
                self.assertEqual(row["name"]["title"], LONG_ROW_NAME)
                self.assertLessEqual(row["name"]["w"], row["w"] * 0.40 + 1)
                self.assertEqual(round(row["name"]["h"] / row["name"]["lh"]), 1)
                self.assertGreater(row["tabs_w"], 0)

    def test_row_names_share_one_column(self):
        # #561: 段の名前の長さが違っても、タブの始まる位置が全段でそろい、縦線が段の高さいっぱいに引かれる
        # longrow は、段の1つだけ名前が長い。map-tabs は JS を止めた表示で見る
        for k, rows, nojs, widths in (("board-tabs", 2, False, (1280, 400)), ("longrow", 2, False, (1280, 400)),
                                      ("map-tabs", 3, True, (1280, 400)), ("rows6", 6, False, (400,))):
            for w in widths:
                with self.subTest(page=k, width=w):
                    lay = self.result(k, w, nojs)["layout"]
                    self.assertEqual(lay["overflow"], 0)
                    self.assertEqual(len(lay["tabrows"]), rows)
                    lefts = [r["tabs"]["left"] for r in lay["tabrows"]]
                    self.assertLessEqual(max(lefts) - min(lefts), 0.5, "タブの始まる位置がずれている: %s" % lefts)
                    for r in lay["tabrows"]:
                        self.assertEqual(r["line"], 1)
                        # 段の上の線（1px）を除いた高さに届く
                        self.assertGreaterEqual(r["tabs"]["bottom"] - r["tabs"]["top"], r["box"]["bottom"] - r["box"]["top"] - 1.5)
                        # 名前は段の縦の中央
                        self.assertAlmostEqual((r["name_box"]["top"] + r["name_box"]["bottom"]) / 2,
                                               (r["tabs"]["top"] + r["tabs"]["bottom"]) / 2, delta=1)

    def test_no_line_without_row_names(self):
        # 段の名前の無いページには、縦線も名前の列も無い
        lay = self.result("per-supervisor", 1280)["layout"]
        self.assertEqual([(r["line"], r["name"]) for r in lay["tabrows"]], [(0, None)])

    def test_long_ref_does_not_overflow(self):
        for w in (560, 400):
            with self.subTest(width=w):
                self.assertEqual(self.result("longref", w)["layout"]["overflow"], 0)

    def test_guide_scrolls_away_and_tabs_stay(self):
        # 6と7: 最後まで送ると、全部推奨どおりの案内は流れて見えなくなり、タブの帯だけが上端に残る。
        # タブの無い答えるページには、貼り付く要素が無い
        # ページが短くて、帯が貼り付くところ（帯が無ければ案内の下端）まで送れない幅は、送れる幅で見る（ページごとに1つは要る）
        for k in ("board-tabs", "per-supervisor", "decide"):
            reached = []
            for w in (1280, 400):
                with self.subTest(page=k, width=w):
                    s = self.result(k, w)["scrolled"]
                    if k == "decide":
                        self.assertEqual(s["stuck"], [])
                    else:
                        self.assertEqual(s["stuck"], ["hp-bar"])
                    if s["max"] < (s["guide_doc_bottom"] if k == "decide" else s["bar_doc_top"]):
                        continue
                    reached.append(w)
                    self.assertLessEqual(s["guide_bottom"], 0, "案内が画面に残っている")
                    if k != "decide":
                        self.assertAlmostEqual(s["bar_top"], 0, delta=1)
            self.assertTrue(reached, "%s はどの幅でも帯が貼り付くところまで送れない" % k)
        lay = self.result("per-supervisor", 400)["layout"]
        self.assertEqual(len(lay["tabrows"]), 1)

    # 太さの検査が見るはずの測定（見本, 幅, JS を止めるか）。runs から作らずに書くので、runs から測定を消すとここで落ちる（#715）
    FONT_RUNS = ({(k, w, False) for k in ("decide", "approve", "board", "board-tabs", "pick", "bundle", "review")
                  for w in (1280, 600, 561, 560, 400)}
                 | {(k, w, True) for k in ("board-tabs", "map-tabs") for w in (1280, 600, 561, 560, 400)}
                 | {(k, w, False) for k in ("longrow", "longref", "per-supervisor") for w in (1280, 400)}
                 | {("longref", 560, False), ("rows3", 400, False), ("rows6", 400, False), ("map-status", 1280, False)})

    def body_font_misses(self, run):
        """測定 run で、計算された最初のフォントが本文のフォントなのに、本文のフォントが読み込まない太さの組。"""
        name, weights = body_font_weights()
        fonts = self.result(*run)["layout"].get("fonts")
        self.assertTrue(fonts, "%s: 計算されたフォントの項目が無い" % (run,))
        # フォントの名前は大文字と小文字を区別しない（CSS と同じ）
        mine = [f for f in fonts if f["family"].lower() == name.lower()]
        self.assertTrue(mine, "%s: 本文のフォント（%s）の要素が1つも無い。body の規則のフォントが変わったか、"
                        "測る script が要素を集めていない" % (run, name))
        return name, weights, [f for f in mine if float(f["weight"]) not in weights]

    def test_body_font_weights_are_loaded(self):
        # 本文のフォントの要素の計算された太さが、本文のフォントの読み込む太さのどれかである（#715）。受け継いだ太さと、
        # ブラウザの既定の太さと、見本の本文の CSS も含めて見る。等幅のフォントの要素は見ない（計算された最初のフォントで分ける）
        measured = {r[:3] for r in self.all_runs}
        self.assertEqual(sorted(self.FONT_RUNS - measured), [], "太さの検査が見るはずの測定が無い")
        for run in self.all_runs:
            if run[0] == "font-override":
                continue
            with self.subTest(run=run):
                name, weights, bad = self.body_font_misses(run)
                self.assertEqual(bad, [], "%s: %s の要素に、読み込まない太さ（読み込むのは %s）が付いている"
                                 % (run, name, "・".join(str(w) for w in sorted(weights))))

    def test_body_font_weights_positive_control(self):
        # 札の規則のフォントだけを本文のフォントへ戻したページでは、札の 500 が本文のフォントに付き、この検査が見つける
        name, weights, bad = self.body_font_misses(("font-override", 1280, False, None))
        self.assertEqual([(f["weight"], f["where"]) for f in bad], [("500", "span.hp-tag")])



# ブラウザが実際に描いたフォントの検査（#766）。FontWeightCss は CSS に書いた値だけを見るので、書いたフォントが使われたか
# は分からない。ここでは Google Fonts を読み込んで描いたページを headless の Chrome で開き、要素ごとに使われたフォントと
# 字数を、Chrome の DevTools の命令（CSS.getPlatformFontsForNode）で読む。BrowserLayout と違って通信を使う。
JA_FONT = "BIZ UDPGothic"
MONO_FONT = '"IBM Plex Mono"'
FONT_CSS_HOST = "fonts.googleapis.com"
FONT_FILE_HOST = "fonts.gstatic.com"
# 日本語の字（かな・漢字・全角の句読点と記号・追加の漢字面）。矢印や丸などの記号は入らない
JA_CHAR_RE = re.compile(r"[\u3000-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uff00-\uffef\U00020000-\U0003ffff]")

# 判定の状態。落ちた文の頭に付くので、どの理由で落ちたかを文だけで見分けられる
FONT_OK = "BIZ UDPGothic で描かれた"
FONT_NO_CHROME = "Chrome が無い"
FONT_BAD_LINK = "読み込みの指定の誤り"
FONT_NOT_LOADED = "フォントを読み込めない"
FONT_BROKEN = "測定に失敗した"
FONT_OTHER = "別のフォントで描かれた"

# 測る本文。CDP が返すのはフォントごとの字数の合計で、どの字かは分からない。日本語の欠けがほかの字で埋め合わされないよう、
# code と pre は日本語だけにし、記号は別の pre に分ける。font-menlo は、記号を受け持つ Menlo が環境にあるかを見る字である。
# 図（#813）は diagram.py の出力と同じ形で置く。本文に figure.hp-diagram があるので diagram.css も入り、図の下の
# 「Mermaid の元」（diagram.css の .hp-diagram-src pre の中の code）の日本語を測れる。元は開いておく（畳むと描かれない）
FONT_CODE = '<code id="font-code">設定の名前</code>'
FONT_BODY = """<h2>描かれたフォントを測る本文</h2>
<p>%s</p>
<pre id="font-pre">整形済みの日本語</pre>
<pre id="font-symbols">→ ≤ ●</pre>
<p><span id="font-menlo" style="font-family: Menlo, serif">x</span></p>
<figure class="hp-diagram" id="font-fig">
<div class="hp-diagram-canvas"><svg id="font-fig-svg" viewBox="0 0 240 40" role="img" aria-label="図" style="--w:240px"><g class="node"><g class="label"><text x="120" y="26">図の中の字</text></g></g></svg></div>
<figcaption>図の題</figcaption>
<details class="hp-diagram-src" open><summary>Mermaid の元</summary><pre><code id="font-diagram-src">図の元の日本語</code></pre></details>
</figure>
""" % FONT_CODE

FONT_SYMBOLS = "記号の pre"
FONT_PLACES = {
    "札「承認」": '[...document.querySelectorAll(".hp-tag")].find(e => e.textContent === "承認")',
    "code": 'document.getElementById("font-code")',
    "pre": 'document.getElementById("font-pre")',
    "返答の文の欄": 'document.getElementById("hp-reply-text")',
    "図の Mermaid の元": 'document.getElementById("font-diagram-src")',
    FONT_SYMBOLS: 'document.getElementById("font-symbols")',
}
FONT_JA_PLACES = [p for p in FONT_PLACES if p != FONT_SYMBOLS]

FONT_REPLY_WAIT = 20  # Chrome の応答を待つ上限（秒・命令ごと）
FONT_PAGE_WAIT = 15   # ページとフォントの読み込みを待つ上限（秒・ページごと）


class _FontLinks(html.parser.HTMLParser):
    """Google Fonts を読み込む <link> から、フォントの名前を集める。注記の中のリンクは拾わず、何本あっても合わせる
    （build.font_loads は最初の1本だけを文字で探すので、ここでは使わない）。"""

    def __init__(self):
        super().__init__()
        self.names = set()

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        url = urllib.parse.urlsplit(a.get("href") or "")
        if tag != "link" or "stylesheet" not in (a.get("rel") or "").lower().split() or url.hostname != FONT_CSS_HOST:
            return
        for part in url.query.split("&"):
            key, _, value = part.partition("=")
            if key == "family":
                self.names.add(urllib.parse.unquote_plus(value).split(":")[0])


def linked_fonts(html_text):
    p = _FontLinks()
    p.feed(html_text)
    p.close()
    return p.names


def font_verdict(seen):
    """測った値から (状態, 文, {場所: 文}) を決める。上から順に当て、最初に当たったものを状態とする。

    観測そのものの失敗（Chrome が途中で切れたなど）を、通信の失敗より先に見る。記録が欠けると「要求が無い」
    「読み込みが終わらない」に見えるためである。"""
    def say(state, text, places=None):
        return state, "%s: %s" % (state, text), places or {}

    if not seen["chrome"]:
        return say(FONT_NO_CHROME, "headless の Chrome が見つからない（HP_CHROME で場所を渡せる）")
    if JA_FONT not in linked_fonts(seen["html"]):
        return say(FONT_BAD_LINK, "ページの Google Fonts のリンクに %s が無い" % JA_FONT)
    if seen["broken"]:
        return say(FONT_BROKEN, seen["broken"])

    css = [r for r in seen["requests"] if r["host"] == FONT_CSS_HOST]
    refused = [r for r in css if r["status"] in (400, 404)]
    for r in css:
        if r in refused:
            continue
        # 中身を止められたのに番号が無いと、指定の誤り（400）と通信の失敗を見分けられない
        if r["end"] == "net::ERR_BLOCKED_BY_ORB" and not r["status"]:
            return say(FONT_BROKEN, "%s の応答の番号を読めない" % FONT_CSS_HOST)
        if r["end"] != "finished":
            return say(FONT_NOT_LOADED, "%s の CSS の要求: %s" % (FONT_CSS_HOST, r["end"] or "上限の秒数までに終わらない"))
        if r["status"] != 200 or r["type"] != "text/css":
            return say(FONT_NOT_LOADED, "%s の CSS の応答が %s・%s" % (FONT_CSS_HOST, r["status"], r["type"]))
    if refused:
        return say(FONT_BAD_LINK, "%s が %s を返した（リンクの名前か太さの誤り）" % (FONT_CSS_HOST, refused[0]["status"]))
    if not css:
        return say(FONT_BAD_LINK, "%s への要求が無い" % FONT_CSS_HOST)
    faces = seen["faces"]
    if not faces["defined"] and not seen["loaded"]:
        return say(FONT_NOT_LOADED, "CSS を読み終える前に、上限の秒数が来た")
    if not faces["defined"]:
        return say(FONT_BAD_LINK, "届いた CSS に %s の定義が無い（リンクの名前か太さの誤り）" % JA_FONT)

    for r in seen["requests"]:
        if r["host"] == FONT_FILE_HOST and (r["end"] != "finished" or r["status"] != 200):
            return say(FONT_NOT_LOADED, "%s のフォントの要求: %s（応答 %s）"
                       % (FONT_FILE_HOST, r["end"] or "上限の秒数までに終わらない", r["status"]))
    if faces["failed"] or faces["loading"]:
        return say(FONT_NOT_LOADED, "フォントの定義のうち、失敗が %d 件、上限の秒数までに終わらないものが %d 件"
                   % (faces["failed"], faces["loading"]))
    if seen["ready"] and not seen["settled"]:
        return say(FONT_NOT_LOADED, "フォントの読み込みが、上限の秒数までに落ち着かない")

    if not seen["ready"]:
        return say(FONT_BROKEN, "ページの読み込みか、返答の文の欄の値が、上限の秒数までにそろわない")
    for name in FONT_PLACES:
        place = seen["places"].get(name)
        if not place or not place["visible"]:
            return say(FONT_BROKEN, "%s がページに無いか、表示されていない" % name)
        if name != FONT_SYMBOLS and not place["ja"]:
            return say(FONT_BROKEN, "%s に日本語が1字も無い" % name)
        if not place["fonts"]:
            return say(FONT_BROKEN, "%s を描いたフォントの記録が空である" % name)

    wrong = {}
    for name in FONT_PLACES:
        place = seen["places"][name]
        drawn = place["fonts"].get(JA_FONT, 0)
        used = "・".join("%s %d 字" % f for f in sorted(place["fonts"].items()))
        if name != FONT_SYMBOLS and drawn != place["ja"]:
            wrong[name] = "%s: 日本語 %d 字に対して %s が %d 字（使われたフォント: %s）" % (name, place["ja"], JA_FONT, drawn, used)
        # Menlo が無い環境では、並びのとおり記号が BIZ UDPGothic に届くのが正しいので、見ない
        if name == FONT_SYMBOLS and seen["menlo"] and drawn:
            wrong[name] = "%s: 記号の %d 字が %s で描かれた（使われたフォント: %s）" % (name, drawn, JA_FONT, used)
    if wrong:
        return say(FONT_OTHER, " / ".join(wrong.values()), wrong)
    return say(FONT_OK, "日本語の %d か所" % len(FONT_JA_PLACES))


def font_outcome(state, required):
    """状態をテストの扱いにする。環境のせいで測れないときだけ飛ばし、HP_REQUIRE_BROWSER を立てたときは落とす。"""
    if state == FONT_OK:
        return "pass"
    return "skip" if state in (FONT_NO_CHROME, FONT_NOT_LOADED) and not required else "fail"


class ChromePipeError(Exception):
    pass


class ChromePipe:
    """Chrome を --remote-debugging-pipe で起こし、NUL で区切った JSON をやり取りする。標準の Python だけで動く。

    Chrome はファイル記述子の 3 で命令を受け、4 で答える。小さな Python の中継が、渡した2本を 3 と 4 に移してから Chrome に
    替わる。preexec_fn は、スレッド（BrowserLayout が使う）と一緒に使うのが安全でないので使わない。"""

    RELAY = ("import fcntl, os, sys\n"
             "r, w = (fcntl.fcntl(int(n), fcntl.F_DUPFD, 10) for n in sys.argv[1:3])\n"
             "os.dup2(r, 3)\nos.dup2(w, 4)\nos.closerange(5, 256)\n"
             "os.execv(sys.argv[3], sys.argv[3:])\n")

    def __init__(self, chrome, tmp, offline=False):
        args = [chrome, "--headless", "--disable-gpu", "--no-first-run", "--window-size=1280,800",
                "--user-data-dir=" + tempfile.mkdtemp(dir=tmp), "--remote-debugging-pipe"]
        if offline:
            # 代理サーバーのある環境では、名前の解決を止めるだけでは通信が止まらないので、直接つなぐ形にもする
            args += ["--proxy-server=direct://", "--host-resolver-rules=MAP * ~NOTFOUND"]
        self.proc, self.buf, self.last_id, self.events = None, b"", 0, []
        # 読まないパイプは、たまると Chrome を止めるので、stderr はファイルに流す
        self.log = tempfile.TemporaryFile(dir=tmp)
        child_in, self.w = os.pipe()
        self.r, child_out = os.pipe()
        try:
            self.proc = subprocess.Popen([sys.executable, "-c", self.RELAY, str(child_in), str(child_out)] + args + ["about:blank"],
                                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=self.log,
                                         pass_fds=(child_in, child_out))
        except OSError:
            self.close()
            raise
        finally:
            os.close(child_in)
            os.close(child_out)

    def close(self):
        if self.proc:
            self.proc.kill()
            self.proc.wait()
        os.close(self.w)
        os.close(self.r)
        self.log.close()

    def _read(self, deadline, method):
        while b"\0" not in self.buf:
            left = deadline - time.monotonic()
            if left <= 0 or not select.select([self.r], [], [], left)[0]:
                raise ChromePipeError("%s の応答が %d 秒以内に無い" % (method, FONT_REPLY_WAIT))
            data = os.read(self.r, 65536)
            if not data:
                self.log.seek(0)
                raise ChromePipeError("%s の途中で Chrome が終わった: %s"
                                      % (method, self.log.read()[-300:].decode("utf-8", "replace").strip()))
            self.buf += data
        message, self.buf = self.buf.split(b"\0", 1)
        return json.loads(message.decode("utf-8"))

    def call(self, method, params=None, session=None):
        self.last_id += 1
        message = {"id": self.last_id, "method": method, "params": params or {}}
        if session:
            message["sessionId"] = session
        os.write(self.w, json.dumps(message).encode("utf-8") + b"\0")
        deadline = time.monotonic() + FONT_REPLY_WAIT
        while True:
            got = self._read(deadline, method)
            if got.get("id") == self.last_id:
                if "error" in got:
                    raise ChromePipeError("%s が誤りを返した: %s" % (method, got["error"].get("message")))
                return got["result"]
            if "method" in got:
                self.events.append(got)

    def evaluate(self, js, session, by_value=True):
        got = self.call("Runtime.evaluate", {"expression": js, "returnByValue": by_value}, session)
        if "exceptionDetails" in got:
            raise ChromePipeError("ページの中の script が落ちた: %s" % got["exceptionDetails"].get("text"))
        return got["result"]


# ページの読み込みの様子。offsetHeight は配置を済ませるために読む（フォントは、その字が置かれてから読み込まれる）
FONT_STATE_JS = """(() => {
  if (document.body) { document.body.offsetHeight; }
  const faces = [...document.fonts], reply = document.getElementById("hp-reply-text");
  const ja = faces.filter(f => f.family.replace(/["']/g, "") === %s);
  const loaded = document.readyState === "complete";
  return {opened: location.href !== "about:blank", loaded: loaded, ready: loaded && !!reply && reply.value !== "",
          defined: ja.length, failed: ja.filter(f => f.status === "error").length,
          loading: faces.filter(f => f.status === "loading").length};
})()""" % json.dumps(JA_FONT)

FONT_TEXT_JS = """function () {
  const r = this.getBoundingClientRect();
  return {text: this.tagName === "TEXTAREA" ? this.value : this.textContent, visible: r.width * r.height > 0};
}"""


def font_requests(events, session):
    """通信の記録を、要求ごとに {host, status, type, end} にまとめる。end は、終わっていなければ None、最後まで届けば
    "finished"、失敗なら理由の文字。400 の HTML は、Chrome が中身を読む前に止めて responseReceived を出さないので、
    状態の番号は responseReceivedExtraInfo からも取る。"""
    found = {}
    for e in events:
        p = e["params"]
        if e.get("sessionId") != session or "requestId" not in p:
            continue
        r = found.setdefault(p["requestId"], {"host": None, "status": None, "type": None, "end": None})
        if e["method"] == "Network.requestWillBeSent":
            r["host"] = urllib.parse.urlsplit(p["request"]["url"]).hostname
        elif e["method"] == "Network.responseReceivedExtraInfo":
            r["status"] = r["status"] or p["statusCode"]
        elif e["method"] == "Network.responseReceived":
            r["status"], r["type"] = p["response"]["status"], p["response"]["mimeType"]
        elif e["method"] == "Network.loadingFinished":
            r["end"] = "finished"
        elif e["method"] == "Network.loadingFailed":
            r["end"] = p["errorText"]
    return list(found.values())


def drawn_fonts(pipe, session, js):
    """js が指す要素の {text, visible, fonts}。要素が無ければ None。"""
    found = pipe.evaluate(js, session, by_value=False)
    if "objectId" not in found:
        return None
    place = pipe.call("Runtime.callFunctionOn", {"objectId": found["objectId"], "functionDeclaration": FONT_TEXT_JS,
                                                 "returnByValue": True}, session)["result"]["value"]
    node = pipe.call("DOM.requestNode", {"objectId": found["objectId"]}, session)["nodeId"]
    # 入力欄の字は、欄の内側の要素（ブラウザが作る div）が描く
    inner = [c for root in pipe.call("DOM.describeNode", {"nodeId": node, "depth": 2, "pierce": True}, session)["node"].get("shadowRoots", [])
             for c in root.get("children", []) if c["nodeName"] == "DIV"]
    if inner:
        node = pipe.call("DOM.pushNodesByBackendIdsToFrontend", {"backendNodeIds": [inner[0]["backendNodeId"]]}, session)["nodeIds"][0]
    place["fonts"] = {}
    for f in pipe.call("CSS.getPlatformFontsForNode", {"nodeId": node}, session)["fonts"]:
        place["fonts"][f["familyName"]] = place["fonts"].get(f["familyName"], 0) + int(f["glyphCount"])
    return place


def measure_fonts(pipe, url):
    """新しいタブで url を開き、font_verdict に渡す値を測る。"""
    pipe.events = []
    tab = pipe.call("Target.createTarget", {"url": "about:blank"})["targetId"]
    session = pipe.call("Target.attachToTarget", {"targetId": tab, "flatten": True})["sessionId"]
    for domain in ("Page", "DOM", "CSS", "Network"):
        pipe.call(domain + ".enable", session=session)
    failed = pipe.call("Page.navigate", {"url": url}, session).get("errorText")
    if failed:
        raise ChromePipeError("ページを開けない: %s" % failed)
    # 読み込み中のフォントが無い状態が続くまで待つ（1つ読み終えたあとに、次の字のフォントを読み始めることがある）
    deadline, calm = time.monotonic() + FONT_PAGE_WAIT, 0
    while True:
        state = pipe.evaluate(FONT_STATE_JS, session)["value"]
        calm = calm + 1 if state["ready"] and not state["loading"] else 0
        if calm >= 3 or time.monotonic() > deadline:
            break
        time.sleep(0.1)
    if not state["opened"]:
        raise ChromePipeError("ページが %d 秒以内に開かない" % FONT_PAGE_WAIT)
    seen = {"faces": state, "loaded": state["loaded"], "ready": state["ready"], "settled": calm >= 3, "requests": font_requests(pipe.events, session), "places": {}, "menlo": False}
    if state["ready"]:
        pipe.call("DOM.getDocument", {"depth": 0}, session)
        for name, js in FONT_PLACES.items():
            place = drawn_fonts(pipe, session, js)
            if place:
                place["ja"] = len(JA_CHAR_RE.findall(place["text"]))
            seen["places"][name] = place
        menlo = drawn_fonts(pipe, session, 'document.getElementById("font-menlo")')
        seen["menlo"] = bool(menlo) and "Menlo" in menlo["fonts"]
    return seen


def font_verdicts(chrome, pages, tmp, offline=False):
    """{名前: HTML} を1つの Chrome で順に測り、{名前: 判定} と、最初のページで測った値を返す。フォントを読み込めないか、
    Chrome とのやり取りが切れたら、残りのページは測らずに同じ判定にする（ページの数だけ上限の秒数を待たないため）。"""
    out, first, pipe, stop = {}, None, None, None
    try:
        for name, text in pages.items():
            if stop:
                out[name] = stop
                continue
            seen = {"chrome": chrome, "html": text, "broken": None}
            if JA_FONT in linked_fonts(text):
                path = os.path.join(tempfile.mkdtemp(dir=tmp), "page.html")
                with open(path, "w", encoding="utf-8") as fh:
                    fh.write(text)
                try:
                    pipe = pipe or ChromePipe(chrome, tmp, offline)
                    seen.update(measure_fonts(pipe, pathlib.Path(path).as_uri()))
                except (ChromePipeError, OSError, KeyError, ValueError) as e:
                    seen["broken"] = "%s: %s" % (type(e).__name__, e)
            first = first or seen
            out[name] = font_verdict(seen)
            if seen["broken"] or out[name][0] == FONT_NOT_LOADED:
                stop = out[name]
    finally:
        if pipe:
            pipe.close()
    return out, first


def swap_once(text, old, new):
    """old が1か所だけにあることを確かめてから書き換える（当たらない写しで、陽性対照が空回りしないため）。"""
    assert text.count(old) == 1, "書き換える所が %d か所ある（1か所のはず）: %s" % (text.count(old), old)
    return text.replace(old, new)


def with_mono_stack(page, change):
    """ページの --font-mono の並びを change で変えた写し。"""
    stacks = re.findall(r"--font-mono: ([^;]+);", page)
    assert len(stacks) == 1, "--font-mono の宣言が %d か所ある（1か所のはず）" % len(stacks)
    names = [n.strip() for n in stacks[0].split(",")]
    ja = '"%s"' % JA_FONT
    assert names.count(ja) == 1, "--font-mono に %s が無い: %s" % (JA_FONT, stacks[0])
    names.remove(ja)
    assert MONO_FONT in names, "--font-mono に %s が無い: %s" % (MONO_FONT, stacks[0])
    return swap_once(page, "--font-mono: %s;" % stacks[0], "--font-mono: %s;" % ", ".join(change(names, ja)))


class RenderedFontVerdict(unittest.TestCase):
    """描かれたフォントの判定を、作った値で確かめる（#766）。Chrome も通信も要らないので、どの環境でも走る。"""

    LINK = '<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=%s&amp;display=swap">'
    BIZ = "BIZ+UDPGothic:wght@400;700"
    PLEX = "IBM+Plex+Mono:wght@400;500"

    def seen(self, **changes):
        """正しいページで測った値。changes で一部だけを変える。"""
        good = {
            "chrome": "chrome", "html": self.LINK % (self.BIZ + "&amp;family=" + self.PLEX), "broken": None,
            "requests": [self.css(), self.file()], "faces": {"defined": 248, "failed": 0, "loading": 0},
            "loaded": True, "ready": True, "settled": True, "menlo": True,
            "places": {name: {"visible": True, "ja": 4, "fonts": {JA_FONT: 4}} for name in FONT_JA_PLACES},
        }
        good["places"][FONT_SYMBOLS] = {"visible": True, "ja": 0, "fonts": {"Menlo": 3, "IBM Plex Mono": 2}}
        good.update(changes)
        return good

    @staticmethod
    def css(**changes):
        return dict({"host": FONT_CSS_HOST, "status": 200, "type": "text/css", "end": "finished"}, **changes)

    @staticmethod
    def file(**changes):
        return dict({"host": FONT_FILE_HOST, "status": 200, "type": "font/woff2", "end": "finished"}, **changes)

    def place(self, name, **changes):
        places = self.seen()["places"]
        places[name] = dict(places[name], **changes)
        return {"places": places}

    def test_good_page(self):
        self.assertEqual(font_verdict(self.seen())[0], FONT_OK)

    def test_states(self):
        none = {"defined": 0, "failed": 0, "loading": 0}
        early = {"loaded": False, "ready": False, "settled": False, "places": {}}
        cut = dict(early, requests=[], faces=none)
        orb = "net::ERR_BLOCKED_BY_ORB"
        cases = [
            ("Chrome が無い", dict(cut, chrome=None), FONT_NO_CHROME),
            ("リンクが無い", {"html": "<p>x</p>"}, FONT_BAD_LINK),
            ("リンクに BIZ が無い", {"html": self.LINK % self.PLEX}, FONT_BAD_LINK),
            ("リンクが注記の中にある", {"html": "<!-- %s -->" % (self.LINK % self.BIZ)}, FONT_BAD_LINK),
            ("指定が無いまま通信も無い", {"html": self.LINK % self.PLEX, "requests": [self.css(status=None, end="net::ERR_FAILED")]}, FONT_BAD_LINK),
            ("途中で切れて要求の記録が無い", dict(cut, broken="Chrome が終わった"), FONT_BROKEN),
            ("CSS に届かない", {"requests": [self.css(status=None, type=None, end="net::ERR_NAME_NOT_RESOLVED")], "faces": none}, FONT_NOT_LOADED),
            ("CSS が途中で切れる", {"requests": [self.css(end="net::ERR_CONNECTION_RESET")]}, FONT_NOT_LOADED),
            ("CSS が終わらない", dict(cut, requests=[self.css(status=None, type=None, end=None)]), FONT_NOT_LOADED),
            ("CSS が 429", {"requests": [self.css(status=429, type=None, end=orb)], "faces": none}, FONT_NOT_LOADED),
            ("CSS が 503", {"requests": [self.css(status=503)], "faces": none}, FONT_NOT_LOADED),
            ("CSS でない 200", {"requests": [self.css(type="text/html")], "faces": none}, FONT_NOT_LOADED),
            ("CSS の要求が無い", {"requests": [], "faces": none}, FONT_BAD_LINK),
            ("CSS が 400", {"requests": [self.css(status=400, type=None, end=orb)], "faces": none}, FONT_BAD_LINK),
            ("CSS が 404", {"requests": [self.css(status=404)], "faces": none}, FONT_BAD_LINK),
            ("CSS の応答の番号を読めない", {"requests": [self.css(status=None, type=None, end=orb)], "faces": none}, FONT_BROKEN),
            ("届いた CSS に定義が無い", {"requests": [self.css()], "faces": none}, FONT_BAD_LINK),
            ("CSS が上限の間際に届いた", dict(cut, requests=[self.css()]), FONT_NOT_LOADED),
            ("フォントのファイルが 404", {"requests": [self.css(), self.file(status=404)]}, FONT_NOT_LOADED),
            ("フォントのファイルに届かない", {"requests": [self.css(), self.file(status=None, end="net::ERR_FAILED")]}, FONT_NOT_LOADED),
            ("フォントの中身が壊れている", {"faces": {"defined": 248, "failed": 1, "loading": 0}}, FONT_NOT_LOADED),
            ("フォントの読み込みが終わらない", dict(early, faces={"defined": 248, "failed": 0, "loading": 1}), FONT_NOT_LOADED),
            ("フォントの読み込みが落ち着かない", {"settled": False}, FONT_NOT_LOADED),
            ("返答の文の欄に値が入らない", {"ready": False, "settled": False}, FONT_BROKEN),
            ("測る要素が無い", {"places": dict(self.seen()["places"], code=None)}, FONT_BROKEN),
            ("測る要素が見えない", self.place("pre", visible=False), FONT_BROKEN),
            ("日本語が1字も無い", self.place("返答の文の欄", ja=0, fonts={"IBM Plex Mono": 4}), FONT_BROKEN),
            ("描いたフォントの記録が空", self.place("返答の文の欄", fonts={}), FONT_BROKEN),
            ("日本語が別のフォント", self.place("code", fonts={"Osaka": 4}), FONT_OTHER),
        ]
        for name, changes, state in cases:
            with self.subTest(name):
                got, text, _ = font_verdict(self.seen(**changes))
                self.assertEqual(got, state, text)
                self.assertTrue(text.startswith(state + ": "), text)

    def test_wrong_places_are_named(self):
        for name, changes, places in (
                ("1字だけ欠ける", self.place("code", fonts={JA_FONT: 3, "Osaka": 1}), ["code"]),
                ("日本語でない字まで BIZ", self.place("返答の文の欄", fonts={JA_FONT: 5}), ["返答の文の欄"]),
                ("記号が BIZ", self.place(FONT_SYMBOLS, fonts={JA_FONT: 3}), [FONT_SYMBOLS])):
            with self.subTest(name):
                state, _, wrong = font_verdict(self.seen(**changes))
                self.assertEqual((state, list(wrong)), (FONT_OTHER, places))
        # Menlo の無い環境では、記号が BIZ UDPGothic に届くのが並びのとおりである
        self.assertEqual(font_verdict(self.seen(menlo=False, **self.place(FONT_SYMBOLS, fonts={JA_FONT: 3})))[0], FONT_OK)

    def test_linked_fonts(self):
        two = self.LINK % self.PLEX + self.LINK % self.BIZ
        self.assertEqual(linked_fonts(two), {JA_FONT, "IBM Plex Mono"})
        self.assertEqual(font_verdict(self.seen(html=two))[0], FONT_OK)
        self.assertEqual(linked_fonts("<!-- %s -->%s" % (self.LINK % self.BIZ, self.LINK % self.PLEX)), {"IBM Plex Mono"})

    def test_requests_are_read_from_events(self):
        # 400 の HTML は Chrome が中身を読む前に止めるので、状態の番号は responseReceivedExtraInfo にしか出ない。この記録は、
        # 要求の記録より先に届くことがある。ほかのタブの記録は混ぜない
        def event(method, number, session="s", **params):
            return {"method": "Network." + method, "sessionId": session, "params": dict({"requestId": number}, **params)}

        def sent(number, host, session="s"):
            return event("requestWillBeSent", number, session, request={"url": "https://%s/css2?family=x" % host})

        refused = [event("responseReceivedExtraInfo", "1", statusCode=400), sent("1", FONT_CSS_HOST),
                   event("loadingFailed", "1", errorText="net::ERR_BLOCKED_BY_ORB")]
        good = [sent("2", FONT_FILE_HOST), event("responseReceivedExtraInfo", "2", statusCode=200),
                event("responseReceived", "2", response={"status": 200, "mimeType": "font/woff2"}), event("loadingFinished", "2")]
        other = [sent("3", FONT_CSS_HOST, "t"), event("loadingFailed", "3", "t", errorText="net::ERR_FAILED")]
        self.assertEqual(font_requests(refused + good + other + [sent("4", FONT_CSS_HOST)], "s"), [
            self.css(status=400, type=None, end="net::ERR_BLOCKED_BY_ORB"), self.file(), self.css(status=None, type=None, end=None)])

    def test_outcomes(self):
        # 環境のせいで測れない2つだけを飛ばし、HP_REQUIRE_BROWSER を立てたときは飛ばさずに落とす
        for state, usual in ((FONT_OK, "pass"), (FONT_NO_CHROME, "skip"), (FONT_NOT_LOADED, "skip"),
                             (FONT_BAD_LINK, "fail"), (FONT_BROKEN, "fail"), (FONT_OTHER, "fail")):
            with self.subTest(state):
                self.assertEqual(font_outcome(state, False), usual)
                self.assertEqual(font_outcome(state, True), "pass" if usual == "pass" else "fail")


class RenderedFonts(unittest.TestCase):
    """等幅の部分（札・code・pre・返答の文の欄・図の Mermaid の元）の日本語が、実際に BIZ UDPGothic で描かれたかを、Google Fonts を読み込んだ
    ページを headless の Chrome で開いて測る（#766）。通信が要る。control の付くテストは、1か所だけ崩した写しで、この検査が
    期待した理由と場所で落ちることを確かめる。"""

    @classmethod
    def setUpClass(cls):
        chrome = find_chrome()
        if not chrome:
            state, text, _ = font_verdict({"chrome": None})
            if font_outcome(state, bool(os.environ.get("HP_REQUIRE_BROWSER"))) == "fail":
                raise AssertionError("HP_REQUIRE_BROWSER が立っているのに、" + text)
            raise unittest.SkipTest(text)
        page = build.standalone(render_page("approve", body=FONT_BODY))
        pages, cls.not_made = {"now": page}, {}
        for name, make in (
                ("no-biz", lambda: with_mono_stack(page, lambda names, ja: names)),
                ("one-char", lambda: swap_once(page, FONT_CODE, FONT_CODE.replace("前", '<span style="font-family: serif">前</span>'))),
                ("biz-early", lambda: with_mono_stack(page, lambda names, ja: [m for n in names for m in ([n, ja] if n == MONO_FONT else [n])]))):
            try:
                pages[name] = make()
            except AssertionError as e:
                cls.not_made[name] = str(e)
        tmp = tempfile.mkdtemp()
        try:
            cls.verdicts, first = font_verdicts(chrome, pages, tmp)
            cls.menlo = first.get("menlo")
            cls.offline = font_verdicts(chrome, {"now": page}, tmp, offline=True)[0]["now"]
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def wrong_places(self, name):
        """ページ name で、期待と違うフォントで描かれた {場所: 文}。測れていなければ、理由に応じて飛ばすか落とす。"""
        if name in self.not_made:
            self.fail("陽性対照の写しを作れない: " + self.not_made[name])
        state, text, wrong = self.verdicts[name]
        if state != FONT_OTHER:
            outcome = font_outcome(state, bool(os.environ.get("HP_REQUIRE_BROWSER")))
            if outcome == "skip":
                self.skipTest(text)
            if outcome == "fail":
                self.fail(text)
        return wrong

    def need_menlo(self):
        if not self.menlo:
            self.skipTest("Menlo の無い環境では、記号が BIZ UDPGothic で描かれるのが並びのとおりなので、記号を見ない")

    def test_japanese_is_drawn_in_biz(self):
        wrong = [text for place, text in self.wrong_places("now").items() if place != FONT_SYMBOLS]
        if wrong:
            self.fail("%s: %s" % (FONT_OTHER, " / ".join(wrong)))

    def test_symbols_are_not_drawn_in_biz(self):
        wrong = self.wrong_places("now")
        self.need_menlo()
        if FONT_SYMBOLS in wrong:
            self.fail("%s: %s" % (FONT_OTHER, wrong[FONT_SYMBOLS]))

    def test_control_biz_removed(self):
        self.assertEqual(list(self.wrong_places("no-biz")), FONT_JA_PLACES)

    def test_control_one_character(self):
        self.assertEqual(list(self.wrong_places("one-char")), ["code"])

    def test_control_biz_right_after_plex(self):
        wrong = self.wrong_places("biz-early")
        self.need_menlo()
        self.assertEqual(list(wrong), [FONT_SYMBOLS])

    def test_control_without_network(self):
        state, text, _ = self.offline
        self.assertEqual(state, FONT_NOT_LOADED, text)
        self.assertIn("net::ERR_NAME_NOT_RESOLVED", text)


if __name__ == "__main__":
    unittest.main()
