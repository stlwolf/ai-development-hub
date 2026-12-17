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

hook と --file・--stdin が返すのは R1〜R3 だけである（HOOK_RULES）。R4 と R5 は、当たり方を測って
返す基準に届かなかったので、環境変数 JA_WORDING_ALL_RULES=1 を付けたときだけ当てる（測り直しと試験のため）。

使い方:
  ja-wording-check.py --hook             hook の入力（JSON）を標準入力から読む
  ja-wording-check.py --file PATH        ファイルの全行を「足した行」として検査する
  ja-wording-check.py --stdin PATH       標準入力の文を PATH の種類として検査する
"""

import fnmatch
import json
import os
import re
import signal
import subprocess
import sys
import threading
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
    # 動詞の活用（守りたい・守ります・守りつつ・守り続ける・守りながら）には当てない。
    ("守り", r"(?<![見おに])守り(?![抜神方たまつ続]|ながら)", "ガード", "#726"),
    ("穴", r"(?<!落とし)穴(?!埋)", "不具合・抜け・何が見られていないかを書く", "#726・#742"),
    ("〜の口", r"(?<=[ぁ-んァ-ヶ一-龥ー])の口(?![調座頭元述径コ])", "実際の仕組みの名前（例: 差し替え用の環境変数）", "#726"),
    ("〜の根", r"の根(?![拠本底源幹回付強っ])", "ルートディレクトリなど、実際の名前", "#726"),
    ("本当の家", r"本当の家|家のディレクトリ", "実際のホームディレクトリ", "#726"),
    ("出口", r"出口", "終了の経路など、実際の動きを書く", "#726"),
    # 「席」（#742）は表に入れない。engine の部品の名前としての使い方が多く、名前は #564 で扱う。
    ("拾う", r"拾[うわいえっ]", "取り込む・検出する・集める", "#742"),
    ("畳む", r"畳[むまみめん]", "閉じる・終える・まとめる", "#742"),
    ("塞ぐ", r"塞[ぐがぎげい]", "防ぐ・修正する", "#742"),
    # 「張り直し」は implementer-contract が定めた語なので当てない（直すかは #742 で扱う）。
    ("張り替え", r"張り(?:替え|替わ)", "作り直す・付け替える", "#742"),
    ("枝", r"(?<![一-龥])枝(?![一-龥])", "ブランチ・分岐", "#571"),
    # 「確定版」は1つの単語なので当てない（owner の答え・plan の「ゲート3 のあとの変更」節）。
    ("版", r"(?<!確定)版", "バージョン（「確定版」はそのままでよい）", "#571"),
    ("打つ", r"(?<!値)打(?!ち(?:切|消|合|明|上|込|出))[つちたっ]", "実行する", "owner の指摘"),
    ("入口", r"入口|入り口", "コマンド・エントリーポイント", "owner の指摘"),
    ("道具", r"道具", "ツール", "owner の指摘"),
    ("資源", r"資源", "リソース", "owner の指摘"),
    ("撤去", r"撤去", "削除", "owner の指摘"),
    ("巻き戻し", r"巻き戻", "ロールバック", "owner の指摘"),
    ("向け先", r"向け先", "何を指しているかを書く（例: 〜を向いている）", "owner の指摘"),
    ("小さく流す", r"小さく流", "何をどう進めるかを書く", "owner の指摘"),
    ("緊張", r"緊張", "トレードオフ", "owner の指摘"),
]

# R2: 他動詞の連用形を1語だけ名詞にした形。「の」が前に付き、後ろに語が続かないときだけ当てる。
# 定着した名詞と複合語（見出し・写し・残り・動き・仕組み・見直し・選び方・知らせ・切り分け・
# 洗い出し・置き換え・入れ替え・読み・作り・つなぎ・書き換え・出し直し・やり直し）と、後ろに語が
# 続きやすいもの（当て: 当てはめ）は一覧に入れない。
R2_NOUNS = [
    "確かめ", "戻し", "直し", "比べ", "見せ", "調べ", "探し", "試し", "消し", "書き",
    "渡し", "足し", "外し", "分け", "揃え", "そろえ", "返し", "止め", "閉じ", "開け",
    "決め", "拾い", "並べ", "数え", "集め", "伝え",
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

# hook で返す規則。R4 と R5 は、当たり方を測って返す基準（plan の DJ-2）に届かなかったので、hook では
# 返さない（ゲート3 の答え）。測り直せるように、規則そのものは残し、環境変数 JA_WORDING_ALL_RULES=1
# を付けたときと、check_lines の rules に渡したときだけ当てる。
ALL_RULES = ("R1", "R2", "R3", "R4", "R5")
HOOK_RULES = ("R1", "R2", "R3")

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
# 強調の記法（`**`・`*`・`~~`・`__`）。外してから規則を当てる。強調しただけで記号の前後が日本語でなくなり、
# R3 が返らなくなるのを防ぐため。
_EMPHASIS = re.compile(r"\*{1,3}|~~|__")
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
            # インラインコードの中の `<!--` でコメントの中とみなさないよう、先にインラインコードを外す。
            rest = _HTML_COMMENT.sub("", _INLINE_CODE.sub(" ", line))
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
    # インラインコードを先に外す。インラインコードの中の `<!--` と `-->` で、地の文を切らないため。
    text = _INLINE_CODE.sub(" ", line)
    text = _HTML_COMMENT.sub(" ", text)
    if "<!--" in text:
        text = text.split("<!--", 1)[0]
    if "-->" in text:
        text = text.split("-->", 1)[1]
    text = _LINK_TARGET.sub("]", text)
    text = _URL.sub(" ", text)
    text = _EMPHASIS.sub("", text)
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
        if kind != "doc":
            # コメントと JSON の値でも、バッククォートの中の語には当てない（DJ-5）
            text = _INLINE_CODE.sub(" ", text)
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
_R2_PARTICLE_AFTER = re.compile(r"(?:[をがはにでもとのへや、。，．）」』・（(：:／/\s]|$)")
# R3 は、記号の前後が日本語の文字（か括弧）のときだけ当てる（DJ-2）。〔〕は、前の文字と、閉じたあとの
# 文字の両方が日本語のとき（文の途中に差し込んだ形）だけ当てる。
_R3_ARROW = re.compile(r"[" + JP_CHAR + r"）」』]\s*([→⇒＝★☆])\s*[" + JP_CHAR + r"（「『]")
_R3_BRACKET = re.compile(r"[" + JP_CHAR + r"）」』]\s*〔[^〕]*〕\s*[" + JP_CHAR + r"（「『]")
_R4 = [(re.compile(rx), label, hint) for rx, label, hint in R4_PATTERNS]


class Finding:
    __slots__ = ("path", "line", "rule", "word", "hint")

    def __init__(self, path, line, rule, word, hint):
        self.path, self.line, self.rule, self.word, self.hint = path, line, rule, word, hint

    def key(self):
        return (self.path, self.line, self.rule, self.word)

    def __repr__(self):
        return "Finding(%r, %d, %s, %r)" % (self.path, self.line, self.rule, self.word)


def check_segment(path, no, text, prose, allow, rules=ALL_RULES):
    """1行分の文に R1〜R4 のうち rules にあるものを当てる。"""
    found = []
    for word, rx, hint, _src in (_R1 if "R1" in rules else ()):
        if rx.search(text) and not allow.allows("R1", word):
            found.append(Finding(path, no, "R1", word, hint))
    for m in (_R2.finditer(text) if "R2" in rules else ()):
        tail = text[m.end():m.end() + 1]
        if _R2_PARTICLE_AFTER.match(tail) or tail == "":
            word = "の" + m.group(1)
            if not allow.allows("R2", word):
                found.append(Finding(path, no, "R2", word, R2_HINT))
    if prose and "R3" in rules:
        for m in _R3_ARROW.finditer(text):
            sym = "★" if m.group(1) in "★☆" else m.group(1)
            if not allow.allows("R3", sym):
                found.append(Finding(path, no, "R3", sym, R3_HINT))
        if _R3_BRACKET.search(text) and not allow.allows("R3", "〔〕"):
            found.append(Finding(path, no, "R3", "〔〕", R3_HINT))
    for rx, label, hint in (_R4 if "R4" in rules else ()):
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
    for m in _CAND_C.finditer(text):
        w = m.group(0)
        nxt = text[m.end():m.end() + 1]
        # 漢字の続きの後ろに送りがなが続くとき（「言葉選び」の「び」）、最後の漢字は動詞の語幹なので外す。
        # 「記録し」「設定す」のような、漢語に「する」が付く形は外さない。
        if nxt and "ぁ" <= nxt <= "ん" and nxt not in "しすさせ" + _TAIL_PARTICLES and len(w) >= 3:
            w = w[:-1]
        cands.append(w)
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
                        # 形は「path:<glob><TAB><TAB>理由」。2つ目の欄に何かあれば読まない（DJ-7）
                        if not cols[1]:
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


class HardTimeout(BaseException):
    """hook の期限で処理を打ち切る（標準入力の読み込み・差分の計算・検査の途中でも止める）。

    except Exception で受け止められないように BaseException から作る。
    """


def _on_alarm(_signum, _frame):
    raise HardTimeout()


def _set_alarm(seconds):
    if hasattr(signal, "setitimer"):
        signal.signal(signal.SIGALRM, _on_alarm)
        signal.setitimer(signal.ITIMER_REAL, max(seconds, 0.01))


def _cancel_alarm():
    if hasattr(signal, "setitimer"):
        signal.setitimer(signal.ITIMER_REAL, 0)


def _kill_group(proc):
    """プロセスを、その子（git が起こした別のプロセス）ごと止める。"""
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except (OSError, ProcessLookupError):
        try:
            proc.kill()
        except OSError:
            pass


class _GitResult:
    def __init__(self, returncode, stdout):
        self.returncode, self.stdout = returncode, stdout


def _git(repo_root, args, deadline):
    """git を残りの時間を上限にして呼ぶ。期限に達したら子ごと止めて Timeout を上げる。"""
    left = deadline.left()
    if left <= 0.05:
        raise Timeout()
    proc = subprocess.Popen(["git", "-C", repo_root] + args, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL, text=True,
                            start_new_session=True)
    try:
        out, _ = proc.communicate(timeout=left)
    except subprocess.TimeoutExpired:
        _kill_group(proc)
        proc.communicate()
        raise Timeout()
    except BaseException:
        # 強制の打ち切り（HardTimeout）でも、git とその子を残さない
        _kill_group(proc)
        raise
    return _GitResult(proc.returncode, out)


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
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL,
                            text=True, start_new_session=True)
    # git が出力を返さないまま止まっても読み取りで待ち続けないよう、期限で子ごと止める
    timer = threading.Timer(left, _kill_group, args=(proc,))
    timer.start()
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
        if deadline.expired():
            raise Timeout()
    except subprocess.TimeoutExpired:
        raise Timeout()
    finally:
        timer.cancel()
        if proc.poll() is None:
            _kill_group(proc)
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
        self.segments = 0  # 日本語の文として検査した行の数（0 なら対象外）


def check_lines(relpath, lines, targets, repo_root=None, allow=None, deadline=None, use_r5=True,
                rules=ALL_RULES):
    """書いたあとのファイルの全行 lines のうち、足した行 targets（1始まり）を、rules の規則で検査する。"""
    res = Result()
    allow = allow or AllowList()
    deadline = deadline or Deadline(2.0)
    segments = []
    try:
        segments = extract_segments(relpath, lines, targets)
        res.segments = len(segments)
        seen = set()
        for no, text, prose in segments:
            for f in check_segment(relpath, no, text, prose, allow, rules):
                if f.key() not in seen:
                    seen.add(f.key())
                    res.findings.append(f)
    except HardTimeout:
        # 強制の打ち切りが検査の途中で来ても、このファイルでそこまでに見つけた指摘を残して返す（DJ-8）
        res.timed_out = True
        res.skipped_rules.append("検査の残り（時間の上限）")
        return res
    if not use_r5 or "R5" not in rules or not segments:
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
    except (Timeout, HardTimeout):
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
    # 当てなかった規則は、時間の上限で飛ばしたときだけ書く（日本語が少ない・比べる相手が無いは毎回同じで、
    # 書いた AI が直すことに関係しない）。
    late = [x for x in res.skipped_rules if "時間の上限" in x]
    if late:
        lines.append("時間の上限で当てなかった規則: " + "、".join(late) + "。")
    lines.append("指摘は候補である。直さない理由があればそのままでよい。規則が外れていると思ったら、"
                 "許可に語を足す前にその旨を報告する。")
    text = "\n".join(lines)
    if len(text) > max_chars:
        text = text[:max_chars - 1] + "…"
    return text


# ---------------------------------------------------------------------------
# hook の入力から足した行と位置を取り出す（DJ-4）
# ---------------------------------------------------------------------------

# 本体の終了コード。包みのスクリプトはこれで発火の記録を分け、どの場合も exit 0 で終わる（DJ-9）。
EXIT_CLEAN, EXIT_HIT, EXIT_SKIP, EXIT_ERROR = 0, 3, 4, 5


def _added_from_patch(hunks, lines):
    """Claude Code の structuredPatch から、書いたあとのファイルで足した行の番号を返す。

    位置が書いたあとのファイルと合わない hunk は外す（返り値の2つ目に数える）。
    """
    added, bad = [], 0
    for h in hunks:
        no = h.get("newStart")
        body = h.get("lines")
        if not isinstance(no, int) or not isinstance(body, list):
            bad += 1
            continue
        mine, ok = [], True
        for raw in body:
            if not isinstance(raw, str) or raw.startswith("\\"):
                continue
            tag, text = raw[:1], _no_cr(raw[1:])
            if tag == "-":
                continue
            if no < 1 or no > len(lines) or lines[no - 1] != text:
                ok = False
                break
            if tag == "+":
                mine.append(no)
            no += 1
        if ok:
            added += mine
        else:
            bad += 1
    return added, bad


def _find_unique(lines, block):
    """block（行の並び）が lines に1か所だけ現れるなら、その始まり（0始まり）を返す。"""
    if not block:
        return None
    hit = None
    first = block[0]
    n = len(block)
    for i in range(len(lines) - n + 1):
        if lines[i] == first and lines[i:i + n] == block:
            if hit is not None:
                return None
            hit = i
    return hit


def _no_cr(text):
    """行の終わりの CR を1つ外す（ファイルは改行を LF にして読むので、比べる側をそろえる）。"""
    return text[:-1] if text.endswith("\r") else text


def _added_from_strings(old, new, lines):
    """old_string と new_string を比べて足した行を作り、new_string の位置で番号にする。

    new_string が書いたあとのファイルの文に1か所だけ現れるときだけ返す。行の途中から始まる
    一致（引用の行の中など）も数えるので、同じ文が2か所にあれば返さない。
    """
    import difflib
    new = new.replace("\r\n", "\n")
    old = old.replace("\r\n", "\n")
    if not new:
        return [], 1
    text = "\n".join(lines)
    at = text.find(new)
    if at < 0 or text.find(new, at + 1) >= 0:
        return [], 1
    start = text.count("\n", 0, at)
    new_lines = new.split("\n")
    last = len(new_lines) - 1 if new.endswith("\n") else None  # 末尾の改行のあとの空の要素は行ではない
    added = []
    sm = difflib.SequenceMatcher(a=old.split("\n"), b=new_lines, autojunk=False)
    for tag, _i1, _i2, j1, j2 in sm.get_opcodes():
        if tag in ("replace", "insert"):
            added += [start + j + 1 for j in range(j1, j2) if j != last]
    return added, 0


def parse_apply_patch(patch):
    """Codex の apply_patch の本文を、ファイルごとの [(種類, パス, hunk の並び)] にする。

    hunk は [(印, 文)] の並びで、印は " " か "+" か "-"。
    """
    files = []
    cur = None
    for raw in patch.split("\n"):
        if raw.startswith("*** Add File: "):
            cur = ("add", raw[len("*** Add File: "):].strip(), [[]])
            files.append(cur)
        elif raw.startswith("*** Update File: "):
            cur = ("update", raw[len("*** Update File: "):].strip(), [])
            files.append(cur)
        elif raw.startswith("*** Move to: ") and cur and cur[0] == "update":
            files[-1] = cur = ("update", raw[len("*** Move to: "):].strip(), cur[2])
        elif raw.startswith("*** "):
            cur = None
        elif cur is None:
            continue
        elif cur[0] == "add":
            if raw.startswith("+"):
                cur[2][0].append(("+", _no_cr(raw[1:])))
        elif raw.startswith("@@"):
            cur[2].append([])
        elif raw[:1] in (" ", "+", "-"):
            if not cur[2]:
                cur[2].append([])
            cur[2][-1].append((raw[:1], _no_cr(raw[1:])))
    return files


def _added_from_codex_hunks(kind, hunks, lines):
    if kind == "add":
        body = [text for tag, text in hunks[0] if tag == "+"] if hunks else []
        # 書いたあとのファイルの先頭が patch の本文と一致するときだけ返す（食い違えば位置が決まらない）
        if not body or lines[:len(body)] != body:
            return [], 1
        return list(range(1, len(body) + 1)), 0
    added, bad = [], 0
    for h in hunks:
        block = [text for tag, text in h if tag != "-"]
        start = _find_unique(lines, block)
        if start is None:
            bad += 1
            continue
        no = start
        for tag, _text in h:
            if tag == "-":
                continue
            no += 1
            if tag == "+":
                added.append(no)
    return added, bad


def _content_lines(content):
    """Write の content を、_read_lines と同じ形の行の並びにする。"""
    text = content.replace("\r\n", "\n")
    if text.endswith("\n"):
        text = text[:-1]
    return text.split("\n")


def targets_from_hook(data):
    """hook の入力から [(絶対パス, 足した行の番号の並び, 外した hunk の数, 書いたあとの全行)] を返す。

    ファイルは1回だけ読み、検査にも同じ行を使う（照合したあとに読み直すと、照合していない中身を
    検査することになるため）。対象外なら []。
    """
    tool = data.get("tool_name")
    tin = data.get("tool_input") or {}
    tres = data.get("tool_response")
    cwd = data.get("cwd") or os.getcwd()
    out = []
    if tool in ("Write", "Edit"):
        path = tin.get("file_path")
        if not isinstance(path, str):
            return []
        lines = _read_lines(path)
        if lines is None:
            return []
        tres = tres if isinstance(tres, dict) else {}
        patch = tres.get("structuredPatch")
        if tool == "Write" and tres.get("type") == "create":
            # 新しく作ったファイルは、入力の content と中身が一致するときだけ全行を返す
            content = tin.get("content")
            if isinstance(content, str) and _content_lines(content) == lines:
                out.append((path, list(range(1, len(lines) + 1)), 0, lines))
            else:
                out.append((path, [], 1, lines))
        elif isinstance(patch, list) and patch:
            added, bad = _added_from_patch(patch, lines)
            out.append((path, added, bad, lines))
        elif tool == "Edit" and isinstance(tin.get("new_string"), str):
            added, bad = _added_from_strings(tin.get("old_string") or "", tin["new_string"], lines)
            out.append((path, added, bad, lines))
        else:
            # 上書きの Write で差分が無いときは検査しない（承認の条件）
            out.append((path, [], 1, lines))
    elif tool == "apply_patch":
        cmd = tin.get("command")
        if isinstance(cmd, list):
            cmd = "\n".join(x for x in cmd if isinstance(x, str))
        if not isinstance(cmd, str):
            return []
        for kind, rel, hunks in parse_apply_patch(cmd):
            path = rel if os.path.isabs(rel) else os.path.join(cwd, rel)
            lines = _read_lines(path)
            if lines is None:
                continue
            added, bad = _added_from_codex_hunks(kind, hunks, lines)
            out.append((path, added, bad, lines))
    return out


def _read_lines(path):
    try:
        if not os.path.isfile(path) or os.path.getsize(path) > MAX_FILE_BYTES:
            return None
        with open(path, encoding="utf-8", errors="replace") as fh:
            text = fh.read()
    except OSError:
        return None
    if text.endswith("\n"):
        text = text[:-1]
    return text.split("\n")


def run_hook(raw, deadline, rules=HOOK_RULES):
    """hook の標準入力を受けて (終了コード, 標準出力に書く文) を返す。"""
    try:
        data = json.loads(raw)
    except ValueError:
        return EXIT_ERROR, ""
    if not isinstance(data, dict):
        return EXIT_ERROR, ""
    total = Result()
    checked = False
    allows = {}
    cwd = data.get("cwd") if isinstance(data.get("cwd"), str) else os.getcwd()
    try:
        for path, added, _bad, lines in targets_from_hook(data):
            if not added or file_kind(path) is None:
                continue
            root = repo_root_of(path)
            if not root:
                continue
            real = os.path.realpath(path)
            rel = os.path.relpath(real, os.path.realpath(root))
            if rel.startswith("..") or any(rel.startswith(d) or ("/" + d) in rel for d in SKIP_DIRS):
                continue
            if root not in allows:
                allows[root] = AllowList.load(root)
            if allows[root].allows_path(rel):
                continue
            # 指摘に書くパスは、作業の場所（cwd）からの相対にする。入れ子のリポジトリの中のファイルを
            # 内側のリポジトリからの相対で書くと、外側の同じ名前のファイルと区別できないため。
            shown = os.path.relpath(real, os.path.realpath(cwd))
            if shown.startswith(".."):
                shown = rel
            res = check_lines(shown, lines, added, repo_root=root, allow=allows[root], deadline=deadline,
                              rules=rules)
            checked = checked or res.segments > 0
            total.findings += res.findings
            for sk in res.skipped_rules:
                if sk not in total.skipped_rules:
                    total.skipped_rules.append(sk)
            total.timed_out = total.timed_out or res.timed_out
            if deadline.expired():
                total.timed_out = True
                break
    except HardTimeout:
        # 期限に達したら、そこまでの指摘だけを返す（DJ-8）
        total.timed_out = True
    _cancel_alarm()
    text = format_findings(total)
    out = ""
    if text:
        out = json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": text}},
                         ensure_ascii=False)
    if total.timed_out:
        return EXIT_ERROR, out
    if not checked:
        return EXIT_SKIP, ""
    return (EXIT_HIT, out) if out else (EXIT_CLEAN, "")


def _rules_from_env():
    return ALL_RULES if os.environ.get("JA_WORDING_ALL_RULES") == "1" else HOOK_RULES


def _cli(argv):
    if len(argv) == 2 and argv[1] == "--hook":
        seconds = float(os.environ.get("JA_WORDING_DEADLINE", "2.0"))
        deadline = Deadline(seconds)
        # 期限は、標準入力の読み込みから差分の計算と検査までの全体に掛ける（DJ-8）。git の呼び出しは
        # Deadline で先に止めるので、強制の打ち切りは少し後ろに置く。
        _set_alarm(seconds + 0.2)
        try:
            raw = sys.stdin.read()
            code, out = run_hook(raw, deadline, _rules_from_env())
        except HardTimeout:
            _cancel_alarm()
            return EXIT_ERROR
        if out:
            sys.stdout.write(out)
        return code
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
        # hook と同じく、名簿の path: の行で外したファイルは検査しない。
        if allow.allows_path(rel):
            print("# skipped: path excluded by the allow list", file=sys.stderr)
            return 0
        res = check_file_text(rel, text, repo_root=root, allow=allow, deadline=Deadline(30.0),
                              use_r5=os.environ.get("JA_WORDING_NO_R5") != "1", rules=_rules_from_env())
        for f in res.findings:
            print("%s\t%d\t%s\t%s" % (f.path, f.line, f.rule, f.word))
        for s in res.skipped_rules:
            print("# skipped: " + s, file=sys.stderr)
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(_cli(sys.argv))
