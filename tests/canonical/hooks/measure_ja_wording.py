#!/usr/bin/env python3
"""ja-wording-check.py の当たり方を測る（#741 の I1-4・plan の DJ-10）。合否を決めるテストではない。

材料の差分・R5 の比べる相手・乱数の種は固定してあり、同じ値を出し直せる（時間の値だけは機械で変わる）。

  python3 tests/canonical/hooks/measure_ja_wording.py [--out PATH] [--scratch DIR] [--no-timing]
  python3 tests/canonical/hooks/measure_ja_wording.py --emit-samples
      ラベルを付ける前の行（規則ごとの無作為の最大20件と、集めた語の候補の最大5件）を TSV で出す

ラベルは fixtures/ja-wording/labels.tsv に1件1行で書く。列は
rule, source, path:line, word, label（fix / ok / quote）, reason, text。
集めた語の候補（R1 に足すかを決める語）の行は rule を R1cand にする。
Python 3.9 以上の標準ライブラリだけを使う。
"""

import argparse
import importlib.util
import json
import math
import os
import random
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
SCRIPT = os.path.join(REPO, "canonical", "hooks", "scripts", "ja-wording-check.py")
WRAPPER = os.path.join(REPO, "canonical", "hooks", "scripts", "ja-wording-check.sh")
LABELS = os.path.join(HERE, "fixtures", "ja-wording", "labels.tsv")

sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location("ja_wording_check", SCRIPT)
jw = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(jw)

# ---------------------------------------------------------------------------
# 固定する値
# ---------------------------------------------------------------------------

# R5 の比べる相手と CAN の材料: I1-4 で測ったときの `git merge-base master HEAD`
BASE = "b98c13a36875db42b5c338e07b37a701a0203a9a"
# PR #729 で言い回しを直した2つのコミット（重ならないように前者の親から後者まで）
M729_DIFFS = [("a80ef9aa46^", "fc6d12e655")]
# PR #573（#571 で「枝」「版」を直した）の、重ならない2つの差分
M573_DIFFS = [("8ea21a7", "0849242"), ("1c808c1^", "1c808c1")]
# R5 の参考の値: 各 PR を squash でマージする直前の master（その PR を書いていたときの default ブランチ）。
# BASE は両方の PR を含むので、足した行と CAN の語は BASE と比べると仕組みの上で必ず「前からある語」になる。
# R5 のラベルを選ぶ元は、こちらと比べた M729+ と M573+ にする。
R5_PRE = {"M729": "68a3087df7033203c397b1e8ba1f39efdaf58151", "M573": "b42c541be5e4b8198a9d35db947f57e626ef04d9"}
SEED = "741"
SAMPLE_PER_RULE = 20
SAMPLE_PER_CAND = 5
RULES = ("R1", "R2", "R3", "R4", "R5")
SOURCES = ("M729-", "M729+", "M573-", "M573+", "CAN")
LABEL_SOURCES = ("M729+", "M573+", "CAN")

# 見つけるべき箇所（plan-726 の H5 節の語・#571 の語・R2 の形）
H5_WORDS = [
    ("置き直し", r"置き直"), ("読み込ませ", r"読み込ませ"), ("積み残し", r"積み残"),
    ("受け持つ", r"受け持"), ("守り", r"守り"), ("穴", r"穴"), ("差し替えの口", r"差し替えの口"),
    ("engine の根", r"engine\s*の根"), ("本当の家", r"本当の家"), ("出口", r"出口"),
]
M571_WORDS = [("枝", r"枝"), ("版", r"版")]
R2_SHOULD = re.compile(r"の(?:確かめ|直し|戻し|比べ)")

# 集めた語の候補（plan の「ゲート3 のあとの変更」entry 1）。素朴な当て方で CAN の文の部分に当てる。
CAND_WORDS = [
    ("打つ", r"打[つちたっ]"),
    ("入口", r"入口|入り口"),
    ("道具", r"道具"),
    ("資源", r"資源"),
    ("撤去", r"撤去"),
    ("巻き戻し", r"巻き戻"),
    ("向け先", r"向け先"),
    ("小さく流す", r"小さく流"),
    ("緊張", r"緊張"),
    ("枝", r"(?<![一-龥])枝(?![一-龥])"),
    ("版", r"(?<![一-龥])版(?![一-龥])"),
]

# 時間を測る一時のリポジトリに書く文
SAMPLE_DOC = """# 作業のメモ

設定のファイルを書き換えてから、サービスを再起動する。
再起動のあとに、ログにエラーが出ていないかを確認する。
失敗したときは、前の設定に戻してから原因を調べる。
新しいオプションの名前は、ほかのツールと同じ呼び方にそろえる。
キャッシュの置き場は、環境変数で差し替えられるようにする。
"""

JA_README = """# サンプルのツール

このリポジトリは、ログのファイルを読み、決まった形の集計を出す小さなツールである。

## 使い方

1. 設定のファイルを `config.yaml` に置く。
2. `python3 -m sample run` を実行する。
3. 結果は `out/` の下に日付ごとのファイルとして書き出される。

## 設定

- `input`: 読むログのファイルの置き場。
- `output`: 結果を書き出す置き場。
- `window`: 集計の幅（分）。既定は 5 分である。

## 開発

テストは `python3 -m unittest` で回す。変更を入れる前に、テストが通ることを確認する。
質問や不具合の報告は issue に書く。
"""

# ---------------------------------------------------------------------------
# 材料を作る
# ---------------------------------------------------------------------------


def git(args, cwd=REPO, check=True):
    r = subprocess.run(["git", "-c", "core.quotepath=false", "-C", cwd] + list(args),
                       capture_output=True, encoding="utf-8", errors="replace")
    if check and r.returncode != 0:
        raise RuntimeError("git %s failed: %s" % (" ".join(args), r.stderr.strip()))
    return r


_HUNK = re.compile(r"^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@")


def diff_lines(a, b):
    """git diff --unified=0 の削った行と足した行を [(パス, 行番号, 文)] で返す。

    ヘッダー（diff --git から最初の @@ まで）の行だけを除く。中身の行が「--」で始まっていても落とさない。
    """
    out = git(["diff", "--unified=0", "--no-color", "--no-ext-diff", "--src-prefix=a/",
               "--dst-prefix=b/", a, b]).stdout
    removed, added = [], []
    old_path = new_path = None
    old_no = new_no = 0
    in_header = False
    for line in out.split("\n"):
        if line.startswith("diff --git "):
            in_header, old_path, new_path = True, None, None
            continue
        if in_header:
            if line.startswith("--- "):
                p = line[4:]
                old_path = p[2:] if p.startswith("a/") else None
            elif line.startswith("+++ "):
                p = line[4:]
                new_path = p[2:] if p.startswith("b/") else None
            elif line.startswith("@@"):
                in_header = False
            else:
                continue
            if in_header:
                continue
        m = _HUNK.match(line)
        if m:
            old_no, new_no = int(m.group(1)), int(m.group(2))
            continue
        if line.startswith("-"):
            removed.append((old_path or new_path, old_no, line[1:]))
            old_no += 1
        elif line.startswith("+"):
            added.append((new_path or old_path, new_no, line[1:]))
            new_no += 1
    return removed, added


class Rec:
    """材料の1行。findings は [(規則, 語)]、cands は R5 の語の候補。"""
    __slots__ = ("source", "path", "no", "text", "seg", "findings", "cands", "diff", "r5pre")

    def __init__(self, source, path, no, text, diff=""):
        self.source, self.path, self.no, self.text, self.diff = source, path, no, text, diff
        self.seg, self.findings, self.cands, self.r5pre = None, [], [], []


NOALLOW = jw.AllowList()


def check_single(rec):
    """材料の行1つを「足した行」として検査する（前後の文脈は無い）。"""
    lines = [rec.text]
    segs = jw.extract_segments(rec.path, lines, [1])
    res = jw.check_lines(rec.path, lines, [1], allow=NOALLOW, deadline=jw.Deadline(60), use_r5=False)
    rec.seg = segs[0][1] if segs else None
    rec.findings = [(f.rule, f.word) for f in res.findings]
    rec.cands = jw.word_candidates(rec.seg) if rec.seg else []


def diff_material(name, diffs):
    removed, added = [], []
    for a, b in diffs:
        r, ad = diff_lines(a, b)
        tag = "%s..%s" % (a, b)
        removed += [Rec(name + "-", p, n, t, tag) for p, n, t in r if jw.HAS_JP.search(t)]
        added += [Rec(name + "+", p, n, t, tag) for p, n, t in ad if jw.HAS_JP.search(t)]
    for rec in removed + added:
        check_single(rec)
    return removed, added


def can_files(ref):
    names = git(["ls-tree", "-r", "--name-only", ref, "canonical/"]).stdout.split("\n")
    return sorted(n for n in names if n.endswith(".md"))


def blob_lines(ref, path):
    text = git(["show", "%s:%s" % (ref, path)]).stdout
    if text.endswith("\n"):
        text = text[:-1]
    return text.split("\n")


def can_material(context=True):
    """master の canonical/ の Markdown の全行。context=True ならファイル全体を渡す（コードブロックを外す）。"""
    recs, total = [], 0
    for path in can_files(BASE):
        lines = blob_lines(BASE, path)
        total += len(lines)
        jp = [i + 1 for i, t in enumerate(lines) if jw.HAS_JP.search(t)]
        if context:
            segs = {no: text for no, text, _p in jw.extract_segments(path, lines, range(1, len(lines) + 1))}
            res = jw.check_lines(path, lines, range(1, len(lines) + 1), allow=NOALLOW,
                                 deadline=jw.Deadline(60), use_r5=False)
            by_line = {}
            for f in res.findings:
                by_line.setdefault(f.line, []).append((f.rule, f.word))
            for no in jp:
                rec = Rec("CAN", path, no, lines[no - 1])
                rec.seg = segs.get(no)
                rec.findings = by_line.get(no, [])
                rec.cands = jw.word_candidates(rec.seg) if rec.seg else []
                recs.append(rec)
        else:
            for no in jp:
                rec = Rec("CAN", path, no, lines[no - 1])
                check_single(rec)
                recs.append(rec)
    return recs, total


def r5_missing(ref, words, repo=REPO):
    """words のうち ref に一度も出ない語の集合。本体の new_words を 400 語ずつ呼ぶ。"""
    missing = set()
    words = sorted(set(words))
    for i in range(0, len(words), 400):
        m = jw.new_words(repo, ref, words[i:i + 400], jw.Deadline(900))
        if m is None:
            raise RuntimeError("git grep failed")
        missing.update(m)
    return missing


def apply_r5(recs, missing):
    for rec in recs:
        rec.findings = [x for x in rec.findings if x[0] != "R5"]
        rec.findings += [("R5", w) for w in rec.cands if w in missing]


# ---------------------------------------------------------------------------
# 数える
# ---------------------------------------------------------------------------


def pct(a, b):
    return "%.1f%%" % (100.0 * a / b) if b else "-"


def hit_lines(recs, rule=None):
    return sum(1 for r in recs if any(rule is None or f[0] == rule for f in r.findings))


def rate_table(mats, out):
    out.append("| 材料 | 日本語の行 | " + " | ".join(RULES) + " | 合計（どれか） |")
    out.append("|---|---|" + "---|" * (len(RULES) + 1))
    for name, recs in mats:
        cells = ["%d (%s)" % (hit_lines(recs, r), pct(hit_lines(recs, r), len(recs))) for r in RULES]
        tot = hit_lines(recs)
        out.append("| %s | %d | %s | %d (%s) |" % (name, len(recs), " | ".join(cells), tot, pct(tot, len(recs))))


def sample_key(rec, word, rule):
    return (rule, rec.source, "%s:%d" % (rec.path, rec.no), word)


def short(text, n=120):
    t = text.replace("\t", " ").replace("\r", " ")
    return t if len(t) <= n else t[:n]


def label_samples(pool_recs):
    """規則ごとに、当たった箇所（行と語）から無作為に最大20件を選ぶ。"""
    out = {}
    for rule in RULES:
        pool = []
        for rec in pool_recs:
            found = [("R5", w) for w in rec.r5pre] if rule == "R5" else rec.findings
            for r, w in found:
                if r == rule:
                    pool.append((SOURCES.index(rec.source), rec.path, rec.no, w, rec))
        pool.sort(key=lambda x: x[:4])
        k = min(SAMPLE_PER_RULE, len(pool))
        picked = random.Random(SEED + ":" + rule).sample(pool, k) if k else []
        out[rule] = (len(pool), [(p[4], p[3]) for p in picked])
    return out


def cand_samples(can_recs):
    """集めた語の候補ごとに、CAN の文の部分で当たった行と、そこから無作為に最大5件。"""
    out = []
    for word, rx in CAND_WORDS:
        c = re.compile(rx)
        hits = [r for r in can_recs if r.seg and c.search(r.seg)]
        k = min(SAMPLE_PER_CAND, len(hits))
        picked = random.Random(SEED + ":cand:" + word).sample(hits, k) if k else []
        out.append((word, rx, hits, picked))
    return out


def read_labels(path):
    labels = {}
    if not os.path.isfile(path):
        return labels
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.rstrip("\n")
            if not line or line.startswith("#") or line.startswith("rule\t"):
                continue
            cols = line.split("\t")
            if len(cols) < 6:
                continue
            labels[(cols[0], cols[1], cols[2], cols[3])] = (cols[4], cols[5])
    return labels


# ---------------------------------------------------------------------------
# 時間
# ---------------------------------------------------------------------------


def run_wrapper(path, hfdir, env_extra=None):
    # 新しく作った Write は、入力の content とファイルが一致するときだけ検査される（DJ-4）
    with open(path, encoding="utf-8", errors="replace") as fh:
        content = fh.read()
    payload = json.dumps({"tool_name": "Write", "tool_input": {"file_path": path, "content": content},
                          "tool_response": {"type": "create"}})
    env = dict(os.environ)
    env["HOOK_FIRING_DIR"] = hfdir
    env.pop("JA_WORDING_DEADLINE", None)
    if env_extra:
        env.update(env_extra)
    tally = os.path.join(hfdir, "tally", "unknown")

    def sizes():
        d = {}
        for s in ("skip", "clean", "hit", "error"):
            p = os.path.join(tally, "ja-wording-check." + s)
            d[s] = os.path.getsize(p) if os.path.isfile(p) else 0
        return d

    before = sizes()
    t0 = time.perf_counter()
    r = subprocess.run([WRAPPER], input=payload, capture_output=True, text=True, env=env)
    dt = time.perf_counter() - t0
    after = sizes()
    slot = ",".join(s for s in after if after[s] > before[s]) or "none"
    return dt, slot, r.stdout


def p95(values):
    s = sorted(values)
    return s[max(0, math.ceil(0.95 * len(s)) - 1)]


def count_no_lines(repo, ref):
    r = git(["grep", "-c", "-F", "-e", "の", ref], cwd=repo, check=False)
    total = 0
    for line in r.stdout.split("\n"):
        try:
            total += int(line.rsplit(":", 1)[1])
        except (IndexError, ValueError):
            pass
    return total


def make_repo(root, with_ja_readme):
    os.makedirs(root)
    git(["init", "-q", "-b", "main"], cwd=root)
    for i in range(40):
        os.makedirs(os.path.join(root, "docs"), exist_ok=True)
        os.makedirs(os.path.join(root, "src"), exist_ok=True)
        with open(os.path.join(root, "docs", "guide-%02d.md" % i), "w", encoding="utf-8") as fh:
            fh.write("# Guide %d\n\nThis page explains how to configure step %d of the pipeline.\n"
                     "Run the command, check the log for errors, and roll back if the result is wrong.\n"
                     "The cache directory can be overridden with an environment variable.\n" % (i, i))
        with open(os.path.join(root, "src", "mod_%02d.py" % i), "w", encoding="utf-8") as fh:
            fh.write("# Module %d: reads the input and writes a summary.\n\ndef run(x):\n"
                     "    # return the doubled value\n    return x * 2\n" % i)
    if with_ja_readme:
        with open(os.path.join(root, "README.md"), "w", encoding="utf-8") as fh:
            fh.write(JA_README)
    else:
        with open(os.path.join(root, "README.md"), "w", encoding="utf-8") as fh:
            fh.write("# Sample tool\n\nThis repository reads log files and writes a fixed summary.\n")
    git(["add", "-A"], cwd=root)
    git(["-c", "user.name=measure", "-c", "user.email=measure@example.invalid", "-c", "commit.gpgsign=false",
         "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "init"], cwd=root)


def measure_sample_repo(name, root, sample_path, hfdir, out, runs=5):
    times, slots = [], []
    for _ in range(runs):
        dt, slot, _o = run_wrapper(sample_path, hfdir)
        times.append(dt)
        slots.append(slot)
    lines = SAMPLE_DOC.rstrip("\n").split("\n")
    rel = os.path.relpath(os.path.realpath(sample_path), os.path.realpath(root))
    segs = jw.extract_segments(rel, lines, range(1, len(lines) + 1))
    cands = []
    for _no, text, _p in segs:
        for w in jw.word_candidates(text):
            if w not in cands:
                cands.append(w)
    cands = cands[:jw.R5_MAX_CANDIDATES]
    t0 = time.perf_counter()
    res = jw.check_lines(rel, lines, range(1, len(lines) + 1), repo_root=root,
                         allow=jw.AllowList.load(root), deadline=jw.Deadline(2.0))
    api_dt = time.perf_counter() - t0
    ref = jw.default_ref(root, jw.Deadline(10))
    forced = jw.new_words(root, ref, cands, jw.Deadline(30)) if ref else None
    r5 = [f.word for f in res.findings if f.rule == "R5"]
    out.append("| %s | %.3f | %.3f | %s | %s | %d | %d | %s | %s | %d |" % (
        name, statistics.median(times), max(times), "/".join(sorted(set(slots))),
        "、".join(res.skipped_rules) or "なし", len(cands), len(r5),
        "-" if forced is None else str(len(forced)), ref, count_no_lines(root, ref) if ref else 0))
    return api_dt


# ---------------------------------------------------------------------------
# 本体
# ---------------------------------------------------------------------------


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out")
    ap.add_argument("--scratch", help="一時のリポジトリと発火の記録を置く場所（既定は一時のディレクトリ）")
    ap.add_argument("--no-timing", action="store_true")
    ap.add_argument("--emit-samples", action="store_true")
    ap.add_argument("--labels", default=LABELS)
    args = ap.parse_args()

    t_start = time.perf_counter()
    m729_rm, m729_add = diff_material("M729", M729_DIFFS)
    m573_rm, m573_add = diff_material("M573", M573_DIFFS)
    can, can_total = can_material(context=True)
    can_single, _ = can_material(context=False)
    mats = [("M729-", m729_rm), ("M729+", m729_add), ("M573-", m573_rm), ("M573+", m573_add), ("CAN", can)]

    # R5: 比べる相手は BASE に固定し、材料ごとに候補をまとめて数える
    r5_cands = {}
    for name, recs in mats:
        words = {w for r in recs for w in r.cands}
        r5_cands[name] = len(words)
        apply_r5(recs, r5_missing(BASE, words))
    # 参考: 各 PR の直前の master と比べた R5
    r5pre_cands = {}
    for name, recs in mats:
        if name == "CAN":
            continue
        words = {w for r in recs for w in r.cands}
        missing = r5_missing(R5_PRE[name[:4]], words)
        r5pre_cands[name] = (len(words), len(missing))
        for r in recs:
            r.r5pre = [w for w in r.cands if w in missing]

    pool_recs = m729_add + m573_add + can
    samples = label_samples(pool_recs)
    cands = cand_samples(can)

    if args.emit_samples:
        rows = ["rule\tsource\tpath:line\tword\tlabel\treason\ttext"]
        for rule in RULES:
            for rec, word in samples[rule][1]:
                rows.append("\t".join(sample_key(rec, word, rule)) + "\t\t\t" + short(rec.text))
        for word, _rx, _hits, picked in cands:
            for rec in picked:
                rows.append("\t".join(sample_key(rec, word, "R1cand")) + "\t\t\t" + short(rec.text))
        print("\n".join(rows))
        return 0

    out = []
    out.append("# ja-wording-check の当たり方（#741・I1-4）")
    out.append("")
    out.append("- R5 の比べる相手と CAN: `%s`（I1-4 のときの merge-base）" % BASE)
    out.append("- M729: %s / M573: %s" % (M729_DIFFS, M573_DIFFS))
    out.append("- 材料の行は、元のパスの拡張子で種類を決めて1行ずつ渡す。CAN はファイル全体を渡す（コードブロックを外す）")
    out.append("- 乱数の種: %s" % SEED)
    out.append("")
    out.append("## 1. 当たった行の数と、日本語の行に対する割合")
    out.append("")
    rate_table(mats, out)
    out.append("")
    out.append("- R5 の候補の語の数（材料ごと・重なりを除く）: " + "、".join("%s %d" % kv for kv in r5_cands.items()))
    out.append("- R5 は BASE と比べると、BASE に入っている行（M729+・M573+・CAN）の語は仕組みの上で必ず前からある語になる。")
    out.append("- 参考: 各 PR の直前の master（%s）と比べた R5 の当たった行: %s" % (
        "、".join("%s=%s" % (k, v[:9]) for k, v in R5_PRE.items()),
        "、".join("%s %d (%s・初めて出る語 %d / 候補 %d)" % (
            n, sum(1 for r in recs if r.r5pre), pct(sum(1 for r in recs if r.r5pre), len(recs)),
            r5pre_cands[n][1], r5pre_cands[n][0]) for n, recs in mats if n in r5pre_cands)))
    for n, recs in mats:
        if n in ("M729-", "M729+"):
            ws = {}
            for r in recs:
                for w in r.r5pre:
                    ws[w] = ws.get(w, 0) + 1
            out.append("  - %s の初めて出る語（行の数）: %s" % (n, "、".join(
                "%s %d" % kv for kv in sorted(ws.items(), key=lambda x: (-x[1], x[0])))))
    a, b = hit_lines(m729_rm), hit_lines(m729_add)
    ra, rb = a / len(m729_rm), b / len(m729_add)
    out.append("- M729 の削った行と足した行の割合の比（参考・合計）: %.1f%% / %.1f%% = %s" % (
        100 * ra, 100 * rb, ("%.2f" % (ra / rb)) if rb else "-"))
    for rule in RULES:
        x, y = hit_lines(m729_rm, rule) / len(m729_rm), hit_lines(m729_add, rule) / len(m729_add)
        out.append("  - %s: %.1f%% / %.1f%% = %s" % (rule, 100 * x, 100 * y, ("%.2f" % (x / y)) if y else "-"))
    kinds = {}
    for name, recs in mats:
        for r in recs:
            k = jw.file_kind(r.path) or "対象外"
            kinds.setdefault(name, {}).setdefault(k, 0)
            kinds[name][k] += 1
    out.append("- 日本語の行の種類の内訳: " + "; ".join(
        "%s %s" % (n, ", ".join("%s=%d" % kv for kv in sorted(d.items()))) for n, d in kinds.items()))
    out.append("")
    out.append("### CAN（master の canonical/ の Markdown %d ファイル・全 %d 行・日本語の行 %d）" % (
        len(can_files(BASE)), can_total, len(can)))
    out.append("")
    out.append("| 規則 | 当たった行 | 日本語の行 1,000 行あたり | 全行 1,000 行あたり | 1行ずつ渡したとき（参考） |")
    out.append("|---|---|---|---|---|")
    for rule in RULES + (None,):
        n = hit_lines(can, rule)
        n1 = hit_lines(can_single, rule) if rule != "R5" else "-"
        out.append("| %s | %d | %.1f | %.1f | %s |" % (rule or "合計", n, 1000.0 * n / len(can),
                                                       1000.0 * n / can_total, n1))
    out.append("")
    out.append("R1 の語ごとの当たった行（CAN）:")
    out.append("")
    for word, _rx, _h, _s in jw.R1_WORDS:
        n = sum(1 for r in can if ("R1", word) in r.findings)
        out.append("- %s: %d" % (word, n))
    for rule in ("R2", "R3", "R4"):
        cnt = {}
        for r in can:
            for ru, w in r.findings:
                if ru == rule:
                    cnt[w] = cnt.get(w, 0) + 1
        out.append("- %s の語ごと（CAN）: %s" % (rule, "、".join("%s %d" % kv for kv in
                                                         sorted(cnt.items(), key=lambda x: -x[1]))))
    out.append("")

    # ---- 2. 見つけるべき箇所
    out.append("## 2. 見つけるべき箇所に当たる割合")
    out.append("")

    R1_TABLE_WORDS = {w for w, _rx, _h, _s in jw.R1_WORDS}

    def should(recs, words, label):
        rx = re.compile("|".join(r for _w, r in words))
        target = [r for r in recs if rx.search(r.text)]
        hit = [r for r in target if any(f[0] == "R1" for f in r.findings)]
        inseg = [r for r in target if r.seg and rx.search(r.seg)]
        hit_in = [r for r in inseg if any(f[0] == "R1" for f in r.findings)]
        out.append("- %s: 直した箇所 %d 行、R1 が当たった行 %d（%s）。語が検査する文の部分にある行に限ると %d 行中 %d（%s）" % (
            label, len(target), len(hit), pct(len(hit), len(target)), len(inseg), len(hit_in),
            pct(len(hit_in), len(inseg))))
        for w, wr in words:
            c = re.compile(wr)
            t = [r for r in target if c.search(r.text)]
            # 語ごとの数は、その語の指摘だけを数える（同じ行のほかの R1 の語を混ぜない）
            mine = w if w in R1_TABLE_WORDS else None
            h = [r for r in t if any(f[0] == "R1" and (mine is None or f[1] == mine) for f in r.findings)]
            out.append("  - %s: %d 行中 %d" % (w, len(t), len(h)))
        miss = [r for r in target if r not in hit]
        why = {}
        for r in miss:
            kind = jw.file_kind(r.path)
            if kind is None:
                k = "種類が対象外（拡張子なしのスクリプトなど）"
            elif r.seg and rx.search(r.seg):
                k = "文の部分にあるが当て方で外れた"
            elif kind == "hash":
                k = "コードの文字列（画面に出る文）"
            else:
                k = "「」・インラインコード・引用の中"
            why[k] = why.get(k, 0) + 1
        out.append("  - 当たらなかった %d 行の内訳: %s" % (len(miss), "、".join(
            "%s %d" % kv for kv in sorted(why.items(), key=lambda x: -x[1]))))
        return miss

    miss_h5 = should(m729_rm, H5_WORDS, "R1（M729 の削った行・H5 の語・表を作った材料なので参考）")
    miss_571 = should(m573_rm, M571_WORDS, "R1（M573 の削った行・「枝」「版」・「枝」と「版」は表にある）")
    r2_target = [r for r in m729_rm if R2_SHOULD.search(jw.mask_mentions(r.text))]
    r2_hit = [r for r in r2_target if any(f[0] == "R2" for f in r.findings)]
    out.append("- R2（M729 の削った行・「の確かめ／の直し／の戻し／の比べ」・「」の中を除く）: 直した箇所 %d 行、"
               "R2 が当たった行 %d（%s）" % (len(r2_target), len(r2_hit), pct(len(r2_hit), len(r2_target))))
    why = {}
    for r in r2_target:
        if r in r2_hit:
            continue
        m = R2_SHOULD.search(r.seg) if r.seg else None
        if not m:
            k = "検査の外（種類が対象外・コードの文字列・インラインコード）"
        else:
            nxt = r.seg[m.end():m.end() + 1]
            k = "複合語（後ろに「%s」）" % nxt if re.match(r"[ぁ-んァ-ヶ一-龥]", nxt) else "後ろの文字「%s」が助詞の一覧に無い" % nxt
        why[k] = why.get(k, 0) + 1
    out.append("  - 当たらなかった %d 行の内訳: %s" % (len(r2_target) - len(r2_hit), "、".join(
        "%s %d" % kv for kv in sorted(why.items(), key=lambda x: -x[1]))))
    # 複合語でない: 後ろが漢字・カタカナでなく、ひらがななら助詞（確かめ方・確かめ直し・確かめる を除く）
    r2_in = [r for r in r2_target if r.seg and re.search(
        r"の(?:確かめ|直し|戻し|比べ)(?![一-龥ァ-ヶ]|[ぁ-ん](?<![をがはにでもとのへやか]))", r.seg)]
    r2_in_hit = [r for r in r2_in if r in r2_hit]
    out.append("  - 形が検査する文の部分にあり、複合語でない行に限ると %d 行中 %d（%s）" % (
        len(r2_in), len(r2_in_hit), pct(len(r2_in_hit), len(r2_in))))
    out.append("")
    out.append("当たらなかった行（理由を見るため）:")
    out.append("")
    for tag, miss in (("R1/H5", miss_h5), ("R2", [r for r in r2_target if r not in r2_hit])):
        for r in miss:
            out.append("- [%s] %s:%d (%s) %s" % (tag, r.path, r.no, jw.file_kind(r.path) or "対象外", short(r.text)))
    out.append("- [R1/571] %d 行（今の表に無い語なので全部当たらない見込み。一覧は省く）" % len(miss_571))
    out.append("")

    # ---- 3. ラベル
    labels = read_labels(args.labels)
    out.append("## 3. 正しい用法に当たる割合（ラベル・%s）" % os.path.relpath(args.labels, REPO))
    out.append("")
    out.append("| 規則 | 当たった箇所（選ぶ元） | 選んだ | fix | ok | quote | 未記入 | ok の割合 | 基準（ok が半分以下） |")
    out.append("|---|---|---|---|---|---|---|---|---|")
    missing_labels = []
    for rule in RULES:
        npool, picked = samples[rule]
        c = {"fix": 0, "ok": 0, "quote": 0, "": 0}
        for rec, word in picked:
            lab = labels.get(sample_key(rec, word, rule))
            if lab is None or lab[0] not in c:
                c[""] += 1
                missing_labels.append(sample_key(rec, word, rule))
            else:
                c[lab[0]] += 1
        n = c["fix"] + c["ok"] + c["quote"]
        verdict = "-" if not n else ("満たす" if c["ok"] * 2 <= n else "満たさない")
        out.append("| %s | %d | %d | %d | %d | %d | %d | %s | %s |" % (
            rule, npool, len(picked), c["fix"], c["ok"], c["quote"], c[""], pct(c["ok"], n), verdict))
    out.append("")
    for rule in RULES:
        out.append("### %s の選んだ箇所" % rule)
        out.append("")
        for rec, word in samples[rule][1]:
            lab = labels.get(sample_key(rec, word, rule), ("?", ""))
            out.append("- %s %s %s:%d 「%s」 %s — %s" % (lab[0], rec.source, rec.path, rec.no, word,
                                                     short(rec.text, 80), lab[1]))
        out.append("")

    # ---- 4. 集めた語の候補
    out.append("## 4. 集めた語の候補を CAN の文の部分に当てる")
    out.append("")
    out.append("| 語 | 正規表現 | 当たった行 | 選んだ | fix | ok | quote |")
    out.append("|---|---|---|---|---|---|---|")
    for word, rx, hits, picked in cands:
        c = {"fix": 0, "ok": 0, "quote": 0}
        for rec in picked:
            lab = labels.get(sample_key(rec, word, "R1cand"))
            if lab and lab[0] in c:
                c[lab[0]] += 1
            else:
                missing_labels.append(sample_key(rec, word, "R1cand"))
        out.append("| %s | `%s` | %d | %d | %d | %d | %d |" % (word, rx, len(hits), len(picked), c["fix"], c["ok"],
                                                             c["quote"]))
    out.append("")
    for word, _rx, _hits, picked in cands:
        for rec in picked:
            lab = labels.get(sample_key(rec, word, "R1cand"), ("?", ""))
            out.append("- %s 「%s」 %s:%d %s — %s" % (lab[0], word, rec.path, rec.no, short(rec.text, 80), lab[1]))
    out.append("")
    if missing_labels:
        out.append("ラベルの無い箇所: %d 件（--emit-samples で出す行と labels.tsv を突き合わせる）" % len(missing_labels))
        out.append("")

    # ---- 5. 時間
    if not args.no_timing:
        out += measure_timing(args.scratch)

    out.append("（測った時間の合計: %.1f 秒）" % (time.perf_counter() - t_start))
    text = "\n".join(out) + "\n"
    if args.out:
        with open(args.out, "w", encoding="utf-8") as fh:
            fh.write(text)
    sys.stdout.write(text)
    return 0


def measure_timing(scratch):
    out = ["## 5. 時間", ""]
    owned = scratch is None
    base = tempfile.mkdtemp(prefix="measure-ja-") if owned else tempfile.mkdtemp(prefix="measure-ja-", dir=scratch)
    hfdir = os.path.join(base, "hook-firing")
    try:
        changed = set(git(["diff", "--name-only", BASE, "HEAD", "--", "canonical/"]).stdout.split("\n"))
        files = [p for p in can_files(BASE) if p not in changed and os.path.isfile(os.path.join(REPO, p))]
        times, slots = [], {}
        slow = []
        for p in files:
            dt, slot, _o = run_wrapper(os.path.join(REPO, p), hfdir)
            times.append(dt)
            slots[slot] = slots.get(slot, 0) + 1
            slow.append((dt, p, slot))
        out.append("- CAN の Markdown %d ファイル（master と同じ中身のもの）を包みのスクリプトに「新しく作った Write」で"
                   "1回ずつ渡した: 中央値 %.3f 秒、95%%点 %.3f 秒、最大 %.3f 秒。結果: %s" % (
                       len(files), statistics.median(times), p95(times), max(times),
                       "、".join("%s %d" % kv for kv in sorted(slots.items()))))
        out.append("- 遅い5本: " + "、".join("%s %.2f秒(%s)" % (p, dt, s) for dt, p, s in sorted(slow)[-5:]))
        # どの段が遅いか: 候補の数を変えて R5 の git grep（new_words）だけの時間を測る
        probe = "canonical/skills/so-compare/SKILL.md"
        if probe in files:
            lines = blob_lines(BASE, probe)
            t0 = time.perf_counter()
            segs = jw.extract_segments(probe, lines, range(1, len(lines) + 1))
            jw.check_lines(probe, lines, range(1, len(lines) + 1), use_r5=False)
            t14 = time.perf_counter() - t0
            cands = []
            for _no, text, _p in segs:
                for w in jw.word_candidates(text):
                    if w not in cands:
                        cands.append(w)
            ref = jw.default_ref(REPO, jw.Deadline(10))
            cells = []
            for k in (10, 20, 40, 80, 200):
                t0 = time.perf_counter()
                jw.new_words(REPO, ref, cands[:k], jw.Deadline(120))
                cells.append("%d 語 %.2f 秒" % (k, time.perf_counter() - t0))
            out.append("- 段ごとの時間（%s・%d 行）: R1〜R4 と文の取り出し %.3f 秒。R5 の git grep（%s と比べる）: %s" % (
                probe, len(lines), t14, ref, "、".join(cells)))
        out.append("")
        out.append("| リポジトリの形 | 中央値（秒・5回） | 最大 | 結果 | 当てなかった規則 | R5 の候補 | R5 の指摘 | "
                   "下限を外したときの R5 の指摘 | default ブランチ | 「の」を含む行 |")
        out.append("|---|---|---|---|---|---|---|---|---|---|")
        small = os.path.join(base, "repo-ja-small")
        eng = os.path.join(base, "repo-en-only")
        make_repo(small, True)
        make_repo(eng, False)
        for name, root in (("日本語の少ない形", small), ("英語だけの形", eng)):
            sp = os.path.join(root, "notes", "sample.md")
            os.makedirs(os.path.dirname(sp), exist_ok=True)
            with open(sp, "w", encoding="utf-8") as fh:
                fh.write(SAMPLE_DOC)
            measure_sample_repo(name, root, sp, hfdir, out)
        hub_dir = os.path.join(REPO, "tmp", "741-ja-wording")
        os.makedirs(hub_dir, exist_ok=True)
        # 実行ごとに別の名前にする。同じ worktree で測定を並べて回しても、互いのファイルを消さず、
        # 前からある同じ名前のファイルも上書きしない。
        fd, hub_sample = tempfile.mkstemp(prefix="_measure-sample-", suffix=".md", dir=hub_dir)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write(SAMPLE_DOC)
            measure_sample_repo("hub（worktree）", REPO, hub_sample, hfdir, out)
        finally:
            os.remove(hub_sample)
        out.append("")
        out.append("- hub の「の」を含む行（`git grep -c -F の` の合計）: BASE %d、master %d" % (
            count_no_lines(REPO, BASE), count_no_lines(REPO, "master")))
        out.append("")
    finally:
        shutil.rmtree(base, ignore_errors=True)
    return out


if __name__ == "__main__":
    sys.exit(main())
