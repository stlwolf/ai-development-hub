#!/usr/bin/env python3
"""ja-wording-check.py の規則と、文の取り出し方と、default ブランチの決め方の検査（#741）。

どの作業ディレクトリからでも `python3 tests/canonical/hooks/test_ja_wording_check.py` で回せる。
Python 3.9 以上の標準ライブラリだけを使う。
"""

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
SCRIPT = os.path.join(REPO, "canonical", "hooks", "scripts", "ja-wording-check.py")
FIXTURES = os.path.join(HERE, "fixtures", "ja-wording")

# スクリプトのフォルダに __pycache__ を残さない
sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location("ja_wording_check", SCRIPT)
jw = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(jw)


def read_fixture(name):
    with open(os.path.join(FIXTURES, name), encoding="utf-8") as fh:
        return fh.read()


def found(res):
    return sorted((f.line, f.rule, f.word) for f in res.findings)


def check(relpath, text, **kw):
    kw.setdefault("use_r5", False)
    return jw.check_file_text(relpath, text, **kw)


class TestA1Examples(unittest.TestCase):
    """#726 の PR の言い回しの例に、期待した規則と行から指摘が出る（指摘が出たことだけで通さない）。"""

    def test_each_example_hits_expected_rule_and_line(self):
        res = check("docs/a1.md", read_fixture("a1-examples.md"))
        expected = [
            (3, "R1", "置き直し"),
            (4, "R1", "読み込ませる"),
            (5, "R1", "積み残し"),
            (6, "R1", "受け持つ"),
            (7, "R1", "守り"),
            (8, "R2", "の確かめ"),
            (9, "R1", "穴"),
            (10, "R1", "〜の口"),
            (11, "R1", "〜の根"),
            (12, "R1", "本当の家"),
            (13, "R1", "出口"),
            (14, "R3", "→"),
            (15, "R3", "＝"),
            (16, "R3", "★"),
            (17, "R4", "重要なのは"),
            (18, "R4", "以下では"),
            (18, "R4", "以下で〜を説明します"),
            (19, "R4", "見ていきましょう"),
        ]
        self.assertEqual(found(res), sorted(expected))


class TestA2Negatives(unittest.TestCase):
    """コード・識別子・引用・英語の文・言及に指摘を返さない。"""

    def test_markdown_negatives(self):
        res = check("docs/a2.md", read_fixture("a2-negatives.md"))
        self.assertEqual(found(res), [])

    def test_comment_marker_in_inline_code_does_not_hide_prose(self):
        # インラインコードの中の `<!--` と `-->` で、コメントの中とみなしたり地の文を切ったりしない。
        src = "`<!--` の説明。\njob の置き直しをする。\n`-->` の前で受け持つ。\n<!-- 本当のコメントで穴 -->\n"
        res = check("x.md", src)
        self.assertEqual(found(res), [(2, "R1", "置き直し"), (3, "R1", "受け持つ")])

    def test_mention_does_not_hide_real_use_on_same_line(self):
        res = check("x.md", "「置き直し」の形は避けるのに、置き直しをした。\n穴埋めの手順に穴がある。\n")
        self.assertEqual(found(res), [(1, "R1", "置き直し"), (2, "R1", "穴")])

    def test_code_comment_only(self):
        src = (
            "#!/usr/bin/env bash\n"
            "# job の置き直しをする\n"
            'msg="受け持つ"  # 先の確かめ\n'
            "echo '#穴' \"# 出口\"\n"
            "受け持つ=1\n"
        )
        res = check("bin/x.sh", src)
        self.assertEqual(found(res), [(2, "R1", "置き直し"), (3, "R2", "の確かめ")])

    def test_slash_comment_and_strings(self):
        src = 'const 受け持つ = "置き直し"; // engine の根\nconst u = "http://a//穴";\n'
        res = check("web/x.ts", src)
        self.assertEqual(found(res), [(1, "R1", "〜の根")])

    def test_json_values_not_keys(self):
        src = '{\n  "受け持つ": "置き直しをする",\n  "k": ["穴がある"]\n}\n'
        res = check("data/x.json", src)
        self.assertEqual(found(res), [(2, "R1", "置き直し"), (3, "R1", "穴")])

    def test_backquote_in_comment_and_json_value(self):
        res = check("bin/x.sh", "# `置き直し` の語は使わない\n")
        self.assertEqual(found(res), [])
        res = check("data/x.json", '{"k": "`置き直し` は避ける"}\n')
        self.assertEqual(found(res), [])

    def test_unknown_extension_is_skipped(self):
        self.assertEqual(found(check("x.csv", "置き直し\n")), [])

    def test_fence_state_uses_whole_file(self):
        lines = ["```text", "置き直し", "```", "置き直し"]
        res = jw.check_lines("x.md", lines, [2, 4], use_r5=False)
        self.assertEqual(found(res), [(4, "R1", "置き直し")])


class TestR2(unittest.TestCase):
    def test_compound_and_established_nouns_do_not_hit(self):
        text = "確認の確かめ方を書く。ファイルの書き込みと、表の見出しと、手順の見直しと、問題の切り分け。\n"
        self.assertEqual(found(check("x.md", text)), [])

    def test_bad_forms_hit(self):
        text = "設定の戻しをする。値の比べで決める。\n"
        self.assertEqual(found(check("x.md", text)), [(1, "R2", "の戻し"), (1, "R2", "の比べ")])

    def test_compound_nouns_from_measurement_do_not_hit(self):
        # I1-4 で一覧から外した複合語（plan の DJ-2 は複合語を一覧に入れないと決めている）
        text = "本文の書き換えと、ページの出し直しと、作業のやり直しと、値の付け直し。\n"
        self.assertEqual(found(check("x.md", text)), [])

    def test_tail_symbols_count_as_end_of_word(self):
        text = "設定の確かめ・修正をする。\n値の比べ（2回）で決める。\n"
        self.assertEqual(found(check("x.md", text)), [(1, "R2", "の確かめ"), (2, "R2", "の比べ")])


class TestR3(unittest.TestCase):
    """R3 は、記号の前後が日本語の文字（か括弧）のときだけ当てる（DJ-2）。"""

    def test_symbols_inside_a_sentence_hit(self):
        res = check("x.md", "結果→次へ進む。\n手順を読む★次へ進む。\n手順〔初めの案〕を直す。\n")
        self.assertEqual(found(res), [(1, "R3", "→"), (2, "R3", "★"), (3, "R3", "〔〕")])

    def test_emphasis_does_not_hide_symbols(self):
        plain = check("x.md", "結果 → 次へ進む。\n手順を読む★次へ進む。\n手順〔初めの案〕を直す。\n")
        bold = check("x.md", "**結果** → **次へ進む**。\n*手順を読む*★__次へ進む__。\n~~手順~~〔初めの案〕**を直す**。\n")
        self.assertEqual(found(plain), [(1, "R3", "→"), (2, "R3", "★"), (3, "R3", "〔〕")])
        self.assertEqual(found(bold), found(plain))

    def test_hard_timeout_keeps_findings_found_so_far(self):
        calls = []
        orig = jw.check_segment

        def stub(relpath, no, text, prose, allow, rules):
            calls.append(no)
            if len(calls) == 2:
                raise jw.HardTimeout()
            return orig(relpath, no, text, prose, allow, rules)

        jw.check_segment = stub
        try:
            res = jw.check_file_text("x.md", "結果→次へ進む。\n手順を読む★次へ進む。\n", use_r5=False)
        finally:
            jw.check_segment = orig
        self.assertTrue(res.timed_out)
        self.assertEqual(found(res), [(1, "R3", "→")])

    def test_symbols_not_between_japanese_do_not_hit(self):
        res = check("x.md", "★ 必ず読む。\n読む ★\n「SO モード」節〔§4.1〕。\n（例〔§4.1〕）\n")
        self.assertEqual(found(res), [])


class TestR1Table(unittest.TestCase):
    """I1-4 で当たり方を見て直した R1 の表（足した語・外した語・狭めた当て方）。"""

    def test_added_words_hit(self):
        lines = [
            ("コマンドを打つ。", "打つ"),
            ("入口の oe を呼ぶ。", "入口"),
            ("MCP の道具を使う。", "道具"),
            ("外の資源に触れない。", "資源"),
            ("古い設定を撤去する。", "撤去"),
            ("変更を巻き戻す。", "巻き戻し"),
            ("向け先を変える。", "向け先"),
            ("まず小さく流す。", "小さく流す"),
            ("速さと正しさの緊張がある。", "緊張"),
            ("作業の枝を切る。", "枝"),
            ("前の版に戻す。", "版"),
            ("binding を自分に張り替える。", "張り替え"),
        ]
        text = "\n".join(t for t, _w in lines) + "\n"
        expected = [(i + 1, "R1", w) for i, (_t, w) in enumerate(lines)]
        self.assertEqual(found(check("x.md", text)), sorted(expected))

    def test_narrowed_forms_do_not_hit(self):
        # 「席」は表に入れない（engine の名前・#564）。「張り直し」は決まりが定めた語。
        # 「打ち切る」などの複合語と「値打ち」、漢字に挟まれた「枝」、1つの単語の「確定版」は当てない。
        text = ("席を取ってから進む。\n承認の記録を張り直した。\n処理を打ち切る。値打ちがある。\n"
                "打ち合わせをする。案を打ち出す。\n検査枝と枝分かれを見る。\n前の確定版を読む。\n")
        self.assertEqual([f for f in found(check("x.md", text)) if f[1] == "R1"], [])


class TestHookRules(unittest.TestCase):
    """hook の経路は R1〜R3 だけを返す（R4 と R5 は基準に届かなかった・ゲート3 の答え）。"""

    def test_hook_rules(self):
        self.assertEqual(jw.HOOK_RULES, ("R1", "R2", "R3"))

    def test_run_hook_skips_r4(self):
        with tempfile.TemporaryDirectory() as d:
            os.mkdir(os.path.join(d, ".git"))
            path = os.path.join(d, "doc.md")
            with open(path, "w", encoding="utf-8") as fh:
                fh.write("以下では手順を説明する。\njob の置き直しをする。\n")
            raw = json.dumps({"tool_name": "Write",
                              "tool_input": {"file_path": path,
                                             "content": "以下では手順を説明する。\njob の置き直しをする。\n"},
                              "tool_response": {"type": "create"}})
            code, out = jw.run_hook(raw, jw.Deadline(10))
            self.assertEqual(code, jw.EXIT_HIT)
            ctx = json.loads(out)["hookSpecificOutput"]["additionalContext"]
            self.assertIn("doc.md:2 [R1] 「置き直し」", ctx)
            self.assertNotIn("[R4]", ctx)
            code, out = jw.run_hook(raw, jw.Deadline(10), rules=jw.ALL_RULES)
            self.assertIn("[R4]", json.loads(out)["hookSpecificOutput"]["additionalContext"])


class TestAllowList(unittest.TestCase):
    def test_allow_word_per_rule_and_reason_required(self):
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, ".ja-wording-allow.tsv"), "w", encoding="utf-8") as fh:
                fh.write("# 規則\t語\t理由\nR1\t穴\t説明のため\nR1\t出口\t\npath:fixtures/*\t\tテストの材料\n")
            allow = jw.AllowList.load(d)
        self.assertTrue(allow.allows("R1", "穴"))
        self.assertFalse(allow.allows("R2", "穴"))
        self.assertFalse(allow.allows("R1", "出口"))  # 理由が空の行は読まない
        self.assertTrue(allow.allows_path("fixtures/a.md"))
        res = check("x.md", "穴と出口がある。\n", allow=allow)
        self.assertEqual(found(res), [(1, "R1", "出口")])

    def test_path_line_needs_empty_second_column(self):
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, ".ja-wording-allow.tsv"), "w", encoding="utf-8") as fh:
                fh.write("path:docs/*\tR1\t形が違う\n")
            allow = jw.AllowList.load(d)
        self.assertFalse(allow.allows_path("docs/a.md"))


def git(repo, *args):
    subprocess.run(["git", "-C", repo] + list(args), check=True, capture_output=True)


def make_repo(d, japanese_lines=0, branch="main"):
    git(d, "init", "-q", "-b", branch)
    git(d, "config", "user.email", "t@example.com")
    git(d, "config", "user.name", "t")
    with open(os.path.join(d, "a.md"), "w", encoding="utf-8") as fh:
        fh.write("確定版の手順を確認する。\n")
        for i in range(japanese_lines):
            fh.write("これは %d 行目の文である。\n" % i)
    git(d, "add", "a.md")
    git(d, "commit", "-q", "-m", "init")


class TestDefaultRefAndR5(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.d = os.path.realpath(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def ref(self, repo):
        return jw.default_ref(repo, jw.Deadline(10))

    def test_origin_head_other_than_main_or_master(self):
        make_repo(self.d, branch="trunk")
        git(self.d, "update-ref", "refs/remotes/origin/trunk", "HEAD")
        git(self.d, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/trunk")
        self.assertEqual(self.ref(self.d), "origin/trunk")

    def test_origin_head_dangling_falls_back(self):
        make_repo(self.d, branch="trunk")
        git(self.d, "update-ref", "refs/remotes/origin/master", "HEAD")
        git(self.d, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/gone")
        self.assertEqual(self.ref(self.d), "origin/master")

    def test_no_remote_local_main(self):
        make_repo(self.d, branch="main")
        self.assertEqual(self.ref(self.d), "main")

    def test_no_ref_at_all(self):
        git(self.d, "init", "-q", "-b", "work")
        self.assertIsNone(self.ref(self.d))
        res = jw.check_file_text("x.md", "グラフェネの話。\n", repo_root=self.d)
        self.assertIn("R5（比べる default ブランチが無い）", res.skipped_rules)

    def test_few_japanese_lines_skip_r5_only(self):
        make_repo(self.d, japanese_lines=10)
        res = jw.check_file_text("x.md", "グラフェネの置き直し。\n", repo_root=self.d)
        self.assertEqual(found(res), [(1, "R1", "置き直し")])
        self.assertIn("R5（default ブランチの日本語が少ない）", res.skipped_rules)

    def test_outside_git(self):
        res = jw.check_file_text("x.md", "グラフェネの話。\n", repo_root=None)
        self.assertIn("R5（git の作業ツリーの外）", res.skipped_rules)

    def test_new_words_and_overlap(self):
        make_repo(self.d, japanese_lines=2100)
        # 「確定版」と「定版」を一緒に渡すと、git grep -o は「確定版」だけを出す。「定版」を初めての語と誤らない。
        self.assertEqual(jw.new_words(self.d, "main", ["確定版", "定版", "超伝導体"], jw.Deadline(10)), ["超伝導体"])
        res = jw.check_file_text("x.md", "確定版の超伝導体を使う。\n", repo_root=self.d)
        self.assertEqual(found(res), [(1, "R5", "超伝導体")])

    def test_word_candidates(self):
        self.assertEqual(jw.word_candidates("置き直しをする"), ["置き直し"])
        self.assertIn("グラフェネ", jw.word_candidates("グラフェネの話"))
        self.assertNotIn("確認を求", jw.word_candidates("確認を求める"))


class TestFormat(unittest.TestCase):
    def test_limit_and_r5_last(self):
        res = jw.Result()
        res.findings = [jw.Finding("a.md", 1, "R5", "新語", jw.R5_HINT)]
        res.findings += [jw.Finding("a.md", i, "R1", "穴", "h") for i in range(2, 14)]
        text = jw.format_findings(res)
        lines = text.split("\n")
        self.assertIn("13 件", lines[0])
        self.assertEqual(sum(1 for x in lines if x.startswith("- a.md")), 10)
        self.assertIn("ほかに 3 件", text)
        self.assertNotIn("[R5]", text)  # R5 は最後に回るので、上限で切れる
        self.assertTrue(lines[-1].startswith("指摘は候補である"))

    def test_empty(self):
        self.assertEqual(jw.format_findings(jw.Result()), "")


if __name__ == "__main__":
    unittest.main()
