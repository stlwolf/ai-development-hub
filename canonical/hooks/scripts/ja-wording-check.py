#!/usr/bin/env python3
"""AI が足した行の日本語を、決まった形で検査して指摘の一覧を返す（#741）。

hook から呼ぶときは ja-wording-check.sh を通す（指摘を返すだけで、作業は止めない）。
Python 3 の標準ライブラリだけを使う。

規則（指摘は候補であり、決まりの正本は出力の決まりの文である）:
  R1 直したことのある語   人が直した独自の和語と比喩の語の表
  R2 「の」で受ける形     他動詞の連用形を1語だけ名詞にして「の」で受ける形
  R3 記号を文のつなぎに使う形  Markdown の地の文の「→」「＝」「★」「〔〕」
  R4 AI に多い言い回し   予告・言い直し・あいまいな評価
  R5 前から無い語         default ブランチに一度も出ない語（副次の規則）

単体で使うとき:
  ja-wording-check.py --file PATH        ファイルの全行を「足した行」として検査する
  ja-wording-check.py --stdin PATH       標準入力の文を PATH の種類として検査する
"""

import fnmatch
import json
import os
import re
import subprocess
import sys
import time

# ---------------------------------------------------------------------------
# 規則の表
# ---------------------------------------------------------------------------

# R1: 人が直したことのある語。行を足すのは、owner が指摘した語か人が直した語に限る（plan の
# 「語の一覧を増やすときの決まり」）。誤って当たったときは、語を許可に足す前に、ここの当て方を狭める。
# (表示する語, 正規表現, 置き換え先の例, 直した記録)
R1_WORDS = [
    ("置き直し", r"置き直", "再登録・登録し直す（何をするかで決める）", "#726"),
    ("読み込ませる", r"読み込ま[せさ]", "ロードする", "#726"),
    ("積み残し", r"積み残", "何が残っているかを書く（例: 未通知の分）", "#726"),
    ("受け持つ", r"受け持[つちたっ]", "処理する・担当する", "#726"),
    ("守り", r"(?<![見おに])守り(?![抜神])", "ガード", "#726"),
    ("穴", r"(?<!落とし)穴(?!埋)", "不具合・抜け・何が見られていないかを書く", "#726・#742"),
    ("〜の口", r"(?<=[ぁ-んァ-ヶ一-龥ー])の口(?![調座頭元述径コ])", "実際の仕組みの名前（例: 差し替え用の環境変数）", "#726"),
    ("〜の根", r"の根(?![拠本底源幹回付強っ])", "ルートディレクトリなど、実際の名前", "#726"),
    ("本当の家", r"本当の家|家のディレクトリ", "実際のホームディレクトリ", "#726"),
    ("出口", r"出口", "終了の経路など、実際の動きを書く", "#726"),
    ("席", r"(?<![出欠即座空着客議])席(?![次巻])", "engine の部品の名前でない使い方なら、実際の役割を書く（名前は #564 で扱う）", "#742"),
    ("拾う", r"拾[うわいえっ]", "取り込む・検出する・集める", "#742"),
    ("畳む", r"畳[むまみめん]", "閉じる・終える・まとめる", "#742"),
    ("塞ぐ", r"塞[ぐがぎげい]", "防ぐ・修正する", "#742"),
    ("張り替え", r"張り(?:替え|替わ|直し|直す|直さ)", "作り直す・付け替える", "#742"),
]

# R2: 他動詞の連用形を1語だけ名詞にした形。「の」が前に付き、後ろに語が続かないときだけ当てる。
# 定着した名詞と複合語（見出し・写し・残り・動き・仕組み・見直し・選び方・知らせ・切り分け・
# 洗い出し・置き換え・入れ替え・読み・作り・つなぎ）と、後ろに語が続きやすいもの（当て: 当てはめ）は
# 一覧に入れない。
R2_NOUNS = [
    "確かめ", "戻し", "直し", "比べ", "見せ", "調べ", "探し", "試し", "消し", "書き",
    "渡し", "足し", "外し", "分け", "揃え", "そろえ", "返し", "止め", "閉じ", "開け",
    "決め", "拾い", "並べ", "数え", "集め", "伝え", "書き換え",
    "付け直し", "やり直し", "出し直し", "確かめ直し", "持ち帰り", "取り込み直し",
]
R2_HINT = "目的語と動詞で書くか（〜を確かめる）、分野の漢語の名詞にする（確認・復元・修正）"

R3_HINT = "記号を接続や述語の代わりにせず、完全な文に書き直す"

# R4: AI に多い言い回し。(正規表現, 表示する語句, 直し方)
R4_PATTERNS = [
    (r"(?:し|て)ていきます|していきます", "〜していきます", "予告を置かず、することをそのまま書く"),
    (r"見ていきましょう|みていきましょう", "見ていきましょう", "予告を置かず、中身を書く"),
    (r"以下では", "以下では", "予告を置かず、中身を書く"),
    (r"以下で(?:は)?[^。]{0,20}(?:説明|紹介|解説)します", "以下で〜を説明します", "予告を置かず、中身を書く"),
    (r"(?:^|[。！？]\s*|^\s*[-*]\s+|^\s*\d+\.\s+)(?:つまり|言い換えると|要するに)[、，]", "つまり／言い換えると（文頭）", "言い直しをせず、1回で言い切る"),
    (r"重要なのは|大切なのは", "重要なのは", "何がどう効くかを具体的に書く"),
    (r"本質的に", "本質的に", "何がどう効くかを具体的に書く"),
    (r"しっかりと", "しっかりと", "程度を具体的に書くか、削る"),
    (r"いかがでしょうか", "いかがでしょうか", "問いを具体的に書く"),
    (r"と言えるでしょう", "と言えるでしょう", "根拠と確かさを書いて言い切る"),
]

R5_HINT = "このリポジトリで初めて出る語。その分野の人がふだん呼んでいる形かを確かめる"

JP_CHAR = r"ぁ-んァ-ヶ一-龥々ー"
HAS_JP = re.compile(r"[ぁ-んァ-ヶ一-龥]")
HAS_HIRAGANA_NO = "の"

DOC_EXT = {".md", ".markdown", ".mdc", ".txt"}
HASH_COMMENT_EXT = {".sh", ".bash", ".py", ".rb", ".yml", ".yaml", ".toml"}
SLASH_COMMENT_EXT = {".js", ".mjs", ".ts", ".tsx", ".go"}
JSON_EXT = {".json"}

SKIP_DIRS = (".git/", "node_modules/", "vendor/")
MAX_FILE_BYTES = 1024 * 1024

# R5 を当てる下限: default ブランチで「の」を含む行の数（DJ-6。I1-4 で測って決め直す）
R5_MIN_NO_LINES = 2000
R5_MAX_CANDIDATES = 200


def file_kind(path):
    """ファイルの種類（doc / hash / slash / json）を返す。対象外なら None。"""
    ext = os.path.splitext(path)[1].lower()
    if ext in DOC_EXT:
        return "doc"
    if ext in HASH_COMMENT_EXT:
        return "hash"
    if ext in SLASH_COMMENT_EXT:
        return "slash"
    if ext in JSON_EXT:
        return "json"
    return None


# ---------------------------------------------------------------------------
# 日本語の文の部分を取り出す
# ---------------------------------------------------------------------------

_INLINE_CODE = re.compile(r"(`+)(.+?)\1")
_URL = re.compile(r"https?://[^\s)>\]」]+")
_LINK_TARGET = re.compile(r"\]\([^)]*\)")
_HTML_COMMENT = re.compile(r"<!--.*?-->")
_MENTION = re.compile(r"「[^」]*」|『[^』]*』")
_FENCE = re.compile(r"^\s{0,3}(`{3,}|~{3,})")


def mask_mentions(text):
    """「」『』の中の語を外す（語に言及しているだけの箇所に当てないため）。"""
    return _MENTION.sub(lambda m: m.group(0)[0] + " " * (len(m.group(0)) - 2) + m.group(0)[-1], text)


def _markdown_states(lines):
    """行ごとに (コードブロックの中か, HTML のコメントの中か) を、ファイル全体で決める。"""
    states = []
    fence = None
    in_comment = False
    for line in lines:
        if fence is None:
            m = _FENCE.match(line)
            if m and not in_comment:
                fence = m.group(1)
                states.append((True, False))
                continue
            starts_in_comment = in_comment
            rest = _HTML_COMMENT.sub("", line)
            if in_comment:
                if "-->" in line:
                    in_comment = False
            elif "<!--" in rest:
                in_comment = True
            states.append((False, starts_in_comment))
        else:
            states.append((True, False))
            m = _FENCE.match(line)
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and line.strip() == m.group(1):
                fence = None
    return states


def _strip_markdown_line(line):
    text = _HTML_COMMENT.sub(" ", line)
    if "<!--" in text:
        text = text.split("<!--", 1)[0]
    if "-->" in text:
        text = text.split("-->", 1)[1]
    text = _INLINE_CODE.sub(" ", text)
    text = _LINK_TARGET.sub("]", text)
    text = _URL.sub(" ", text)
    return text


def _comment_part(line, kind):
    """コードの行から、行のコメントの部分だけを返す（文字列の中の記号は見ない）。"""
    quote = None
    i = 0
    n = len(line)
    while i < n:
        c = line[i]
        if quote:
            if c == "\\" and quote != "'":
                i += 2
                continue
            if c == quote:
                quote = None
        else:
            if c in ("'", '"') or (kind == "slash" and c == "`"):
                quote = c
            elif kind == "hash" and c == "#" and (i == 0 or line[i - 1].isspace()):
                return line[i + 1:]
            elif kind == "slash" and line.startswith("//", i):
                return line[i + 2:]
        i += 1
    return ""


_JSON_STRING = re.compile(r'"((?:[^"\\]|\\.)*)"(\s*:)?')


def _json_values(line):
    parts = []
    for m in _JSON_STRING.finditer(line):
        if m.group(2):
            continue
        try:
            parts.append(json.loads('"' + m.group(1) + '"'))
        except ValueError:
            parts.append(m.group(1))
    return " ".join(parts)


def extract_segments(path, lines, targets):
    """足した行（targets・1始まり）から、検査する文を返す。

    返り値は [(行番号, 検査する文, R3 を当てるか)]。日本語を含まない行は入れない。
    lines は書いたあとのファイルの全行（コードブロックの中かを全体で決めるため）。
    """
    kind = file_kind(path)
    if kind is None:
        return []
    out = []
    states = _markdown_states(lines) if kind == "doc" else None
    for no in sorted(set(targets)):
        if no < 1 or no > len(lines):
            continue
        line = lines[no - 1]
        if not HAS_JP.search(line):
            continue
        prose = False
        if kind == "doc":
            in_code, in_comment = states[no - 1]
            if in_code or in_comment:
                continue
            if line.lstrip().startswith(">"):
                continue
            text = _strip_markdown_line(line)
            prose = not line.lstrip().startswith("|")
        elif kind in ("hash", "slash"):
            if no == 1 and line.startswith("#!"):
                continue
            text = _comment_part(line, kind)
        else:
            text = _json_values(line)
        text = mask_mentions(text)
        if HAS_JP.search(text):
            out.append((no, text, prose))
    return out


# ---------------------------------------------------------------------------
# 規則を当てる
# ---------------------------------------------------------------------------

_R1 = [(word, re.compile(rx), hint, src) for word, rx, hint, src in R1_WORDS]
_R2 = re.compile(
    "の(" + "|".join(sorted((re.escape(w) for w in R2_NOUNS), key=len, reverse=True)) + ")"
)
_R2_PARTICLE_AFTER = re.compile(r"(?:[をがはにでもとのへや、。，．）」』\s]|$)")
_R3_ARROW = re.compile(r"[" + JP_CHAR + r"）」』]\s*([→⇒＝])\s*[" + JP_CHAR + r"（「『]")
_R3_STAR = re.compile(r"[★☆]")
_R3_BRACKET = re.compile(r"〔[^〕]*〕")
_R4 = [(re.compile(rx), label, hint) for rx, label, hint in R4_PATTERNS]


class Finding:
    __slots__ = ("path", "line", "rule", "word", "hint")

    def __init__(self, path, line, rule, word, hint):
        self.path, self.line, self.rule, self.word, self.hint = path, line, rule, word, hint

    def key(self):
        return (self.path, self.line, self.rule, self.word)

    def __repr__(self):
        return "Finding(%r, %d, %s, %r)" % (self.path, self.line, self.rule, self.word)


def check_segment(path, no, text, prose, allow):
    """1行分の文に R1〜R4 を当てる。"""
    found = []
    for word, rx, hint, _src in _R1:
        if rx.search(text) and not allow.allows("R1", word):
            found.append(Finding(path, no, "R1", word, hint))
    for m in _R2.finditer(text):
        tail = text[m.end():m.end() + 1]
        if _R2_PARTICLE_AFTER.match(tail) or tail == "":
            word = "の" + m.group(1)
            if not allow.allows("R2", word):
                found.append(Finding(path, no, "R2", word, R2_HINT))
    if prose:
        for m in _R3_ARROW.finditer(text):
            if not allow.allows("R3", m.group(1)):
                found.append(Finding(path, no, "R3", m.group(1), R3_HINT))
        if _R3_STAR.search(text) and not allow.allows("R3", "★"):
            found.append(Finding(path, no, "R3", "★", R3_HINT))
        if _R3_BRACKET.search(text) and not allow.allows("R3", "〔〕"):
            found.append(Finding(path, no, "R3", "〔〕", R3_HINT))
    for rx, label, hint in _R4:
        if rx.search(text) and not allow.allows("R4", label):
            found.append(Finding(path, no, "R4", label, hint))
    return found


# R5 の語の候補（DJ-6）: (a) 漢字とかなが交互に続く複合語 (b) 3文字以上のカタカナ (c) 2文字以上の漢字
# (a) の漢字の間のかなは、動詞の連用形の送りがな1文字（い段・え段）に限る。「指摘した語」「出た語」
# のような、活用と助詞でつながった句を語の候補にしないためである。
_LINK_KANA = "きしちひみりぎじびけせねめれげべえ"
_CAND_A = re.compile(r"[一-龥々]+[" + _LINK_KANA + r"][一-龥々]+[ぁ-ん]?")
_CAND_B = re.compile(r"[ァ-ヶー]{3,}")
_CAND_C = re.compile(r"[一-龥々]{2,}")
_TAIL_PARTICLES = "のをにはがでともへやかてた"


def word_candidates(text):
    cands = []
    for m in _CAND_A.finditer(text):
        w = m.group(0)
        if w[-1] in _TAIL_PARTICLES:
            w = w[:-1]
        cands.append(w)
    cands += _CAND_B.findall(text)
    cands += _CAND_C.findall(text)
    seen = []
    for w in cands:
        if w not in seen:
            seen.append(w)
    return seen


# ---------------------------------------------------------------------------
# 許可の名簿（DJ-7）
# ---------------------------------------------------------------------------


class AllowList:
    """リポジトリのルートの .ja-wording-allow.tsv。理由の欄が空の行は読まない。"""

    def __init__(self, words=None, paths=None):
        self.words = words or set()
        self.paths = paths or []

    @classmethod
    def load(cls, repo_root):
        words, paths = set(), []
        p = os.path.join(repo_root, ".ja-wording-allow.tsv") if repo_root else None
        if p and os.path.isfile(p):
            with open(p, encoding="utf-8", errors="replace") as fh:
                for raw in fh:
                    line = raw.rstrip("\n")
                    if not line or line.startswith("#"):
                        continue
                    cols = line.split("\t")
                    if len(cols) < 3 or not cols[2].strip():
                        continue
                    if cols[0].startswith("path:"):
                        paths.append(cols[0][5:])
                    elif cols[0] in ("R1", "R2", "R3", "R4", "R5") and cols[1]:
                        words.add((cols[0], cols[1]))
        return cls(words, paths)

    def allows(self, rule, word):
        return (rule, word) in self.words

    def allows_path(self, relpath):
        return any(fnmatch.fnmatch(relpath, g) for g in self.paths)


# ---------------------------------------------------------------------------
# R5: default ブランチと比べる
# ---------------------------------------------------------------------------


class Deadline:
    def __init__(self, seconds):
        self.end = time.monotonic() + seconds

    def left(self):
        return self.end - time.monotonic()

    def expired(self):
        return self.left() <= 0


class Timeout(Exception):
    pass


def _git(repo_root, args, deadline, check=False):
    left = deadline.left()
    if left <= 0.05:
        raise Timeout()
    try:
        return subprocess.run(["git", "-C", repo_root] + args, capture_output=True, text=True,
                              timeout=left, check=check)
    except subprocess.TimeoutExpired:
        raise Timeout()


def default_ref(repo_root, deadline):
    """比べる相手の default ブランチを決める。手元の参照だけを読み、fetch はしない。無ければ None。"""
    def exists(ref):
        r = _git(repo_root, ["rev-parse", "-q", "--verify", ref + "^{commit}"], deadline)
        return r.returncode == 0

    r = _git(repo_root, ["symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD"], deadline)
    head = r.stdout.strip()
    if r.returncode == 0 and head and exists(head):
        return head
    for ref in ("origin/main", "origin/master", "main", "master"):
        if exists(ref):
            return ref
    return None


def has_enough_japanese(repo_root, ref, deadline, minimum=R5_MIN_NO_LINES):
    """default ブランチで「の」を含む行が minimum 行以上あるか。届いた時点で打ち切る。"""
    left = deadline.left()
    if left <= 0.05:
        raise Timeout()
    proc = subprocess.Popen(["git", "-C", repo_root, "grep", "-c", "-F", "-e", HAS_HIRAGANA_NO, ref],
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    total = 0
    try:
        for line in proc.stdout:
            try:
                total += int(line.rsplit(":", 1)[1])
            except (IndexError, ValueError):
                continue
            if total >= minimum:
                return True
            if deadline.expired():
                raise Timeout()
        proc.wait(timeout=max(deadline.left(), 0.01))
    except subprocess.TimeoutExpired:
        raise Timeout()
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        proc.stdout.close()
    return total >= minimum


def new_words(repo_root, ref, words, deadline):
    """words のうち ref に一度も出ない語を返す。git grep が失敗したら None。"""
    if not words:
        return []
    args = ["grep", "-o", "-h", "-F"]
    for w in words:
        args += ["-e", w]
    args.append(ref)
    r = _git(repo_root, args, deadline)
    if r.returncode not in (0, 1):
        return None
    seen = set(r.stdout.split("\n"))
    missing = []
    for w in words:
        if w in seen:
            continue
        # -o は重なる語のうち長いほうだけを出す。出た語の一部なら、前からある語である。
        if any(w in s for s in seen if len(s) > len(w)):
            continue
        q = _git(repo_root, ["grep", "-q", "-F", "-e", w, ref], deadline)
        if q.returncode == 1:
            missing.append(w)
        elif q.returncode != 0:
            return None
    return missing


# ---------------------------------------------------------------------------
# まとめて検査する（ファイルのパスとテキストを渡すと指摘の一覧を返す・DJ-3）
# ---------------------------------------------------------------------------


class Result:
    def __init__(self):
        self.findings = []
        self.skipped_rules = []  # 期限などで当てなかった規則の説明
        self.timed_out = False


def check_lines(relpath, lines, targets, repo_root=None, allow=None, deadline=None, use_r5=True):
    """書いたあとのファイルの全行 lines のうち、足した行 targets（1始まり）を検査する。"""
    res = Result()
    allow = allow or AllowList()
    deadline = deadline or Deadline(2.0)
    segments = extract_segments(relpath, lines, targets)
    seen = set()
    for no, text, prose in segments:
        for f in check_segment(relpath, no, text, prose, allow):
            if f.key() not in seen:
                seen.add(f.key())
                res.findings.append(f)
    if not use_r5 or not segments:
        return res
    if not repo_root:
        res.skipped_rules.append("R5（git の作業ツリーの外）")
        return res
    try:
        if deadline.expired():
            raise Timeout()
        ref = default_ref(repo_root, deadline)
        if ref is None:
            res.skipped_rules.append("R5（比べる default ブランチが無い）")
            return res
        if not has_enough_japanese(repo_root, ref, deadline):
            res.skipped_rules.append("R5（default ブランチの日本語が少ない）")
            return res
        by_word = {}
        for no, text, _prose in segments:
            for w in word_candidates(text):
                if allow.allows("R5", w):
                    continue
                by_word.setdefault(w, no)
        words = list(by_word)[:R5_MAX_CANDIDATES]
        missing = new_words(repo_root, ref, words, deadline)
        if missing is None:
            res.skipped_rules.append("R5（git grep が失敗した）")
            return res
        for w in missing:
            res.findings.append(Finding(relpath, by_word[w], "R5", w, R5_HINT))
    except Timeout:
        res.timed_out = True
        res.skipped_rules.append("R5（時間の上限）")
    return res


def check_file_text(relpath, text, **kw):
    lines = text.split("\n")
    return check_lines(relpath, lines, range(1, len(lines) + 1), **kw)


def repo_root_of(path):
    d = path if os.path.isdir(path) else os.path.dirname(os.path.abspath(path))
    while True:
        if os.path.exists(os.path.join(d, ".git")):
            return d
        parent = os.path.dirname(d)
        if parent == d:
            return None
        d = parent


def format_findings(res, limit=10, max_chars=4000):
    """指摘の文。直す候補を先に、R5 を最後にまとめる。0件なら空の文字列。"""
    if not res.findings:
        return ""
    main = [f for f in res.findings if f.rule != "R5"]
    r5 = [f for f in res.findings if f.rule == "R5"]
    ordered = main + r5
    lines = ["日本語の言い回しの検査（#741）が、いま書いた行に %d 件の候補を見つけた。" % len(ordered)]
    shown = 0
    for f in ordered[:limit]:
        lines.append("- %s:%d [%s] 「%s」: %s" % (f.path, f.line, f.rule, f.word, f.hint))
        shown += 1
    if len(ordered) > shown:
        lines.append("- ほかに %d 件ある。" % (len(ordered) - shown))
    if res.skipped_rules:
        lines.append("当てなかった規則: " + "、".join(res.skipped_rules) + "。")
    lines.append("指摘は候補である。直さない理由があればそのままでよい。規則が外れていると思ったら、"
                 "許可に語を足す前にその旨を報告する。")
    text = "\n".join(lines)
    if len(text) > max_chars:
        text = text[:max_chars - 1] + "…"
    return text


def _cli(argv):
    if len(argv) == 3 and argv[1] in ("--file", "--stdin"):
        path = argv[2]
        if argv[1] == "--file":
            with open(path, encoding="utf-8", errors="replace") as fh:
                text = fh.read()
        else:
            text = sys.stdin.read()
        root = repo_root_of(path) if os.path.exists(path) else repo_root_of(os.getcwd())
        rel = os.path.relpath(os.path.abspath(path), root) if root else path
        allow = AllowList.load(root)
        res = check_file_text(rel, text, repo_root=root, allow=allow, deadline=Deadline(30.0),
                              use_r5=os.environ.get("JA_WORDING_NO_R5") != "1")
        for f in res.findings:
            print("%s\t%d\t%s\t%s" % (f.path, f.line, f.rule, f.word))
        for s in res.skipped_rules:
            print("# skipped: " + s, file=sys.stderr)
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(_cli(sys.argv))
