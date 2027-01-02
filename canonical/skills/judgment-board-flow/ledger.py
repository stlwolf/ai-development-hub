#!/usr/bin/env python3
"""判断ボードの台帳（1行1出来事の JSON Lines）を、検証して書き足す・検証する・問いごとに並べる。

使い方は同じフォルダの SKILL.md の「台帳」節にある。前提は Python 3.9 以上で、標準ライブラリだけを使う。
台帳を読んで出し忘れや取りこぼしを知らせることはしない（判定も知らせもしない）。

サブコマンド:
  add      1件の出来事を検証して書き足す（collected と cannot_judge は collect で書く）
  collect  判断ボードのデータからカードの番号・題・推奨の中身・選んだ選択肢の名前を引いて、回収した出来事を書く
           （--choice _cannot_judge なら cannot_judge を、--choice _delegate なら推奨を選んだ collected を書く）
  check    台帳のすべての行を検証する
  trace    1つのカードの key に触れた出来事を、台帳の順に並べて出す（読むだけ）

「判断できない」（#755）: html-one-pager はすべての判定カードに「任せる（推奨でよい）」（key は _delegate）と
「判断できない」（key は _cannot_judge）を足す。「判断できない」は答えでないので collected に入れず、cannot_judge の
出来事に書く。書き直したカードは asked の replaces で元の問いとつなぎ（chain）、説明を待っている問い（unresolved）が
ある作業の承認の記録と、その問いを渡した記録を止める。判定は State が1か所で持ち、collect と check が同じものを使う。

台帳に書く add と collect は、台帳が作業層（<ws>/.oe/ の直下か <ws>/.oe/supervisors/<名前>/ の直下）にあれば、そのワークスペースの
判断ボードの書き込みのロック（.oe/ のフォルダに掛ける flock。同じフォルダの boardlock.py）を、台帳のパスを確かめる前に取り、
台帳を読んで書き足し終えるまで持つ（#727）。ロックの中で、その台帳の置き場を元か新しい置き場に持つ統括の名前の付け替えが途中で
止まっていれば、また台帳の置き場が付け替えで閉じていれば、台帳を作らず書かずに止まる。作業層の外の台帳はいまと同じに書く。

終了コード:
  0  成功
  1  出来事か台帳に誤りがある（誤りを1件1行で標準エラーに出し、台帳には何も書かない）
  2  中身より前の失敗（ファイルが読めない・JSON として読めない・使い方の誤り・ロックが取れない・
     統括の名前の付け替えの途中か、付け替えで閉じた置き場）

誤りではないが知らせること（警告）は、W- で始まる1行で標準エラーに出す。警告だけなら終了コードは 0 のままで、
add は出来事を書き足す。add は書き足す出来事の警告だけを、check は台帳のすべての行の警告を出す。
"""

import argparse
import json
import os
import random
import re
import sys
import time
from datetime import datetime, timezone

_HERE = os.path.dirname(os.path.abspath(__file__))
if _HERE not in sys.path:
    sys.path.insert(0, _HERE)
import boardlock  # noqa: E402

KEY_RE = re.compile(r"^[a-z][a-z0-9_-]{0,63}$")
ID_RE = re.compile(r"^[0-9A-HJKMNP-TV-Z]{26}$")
NO_RE = re.compile(r"^Q[1-9][0-9]*$")
ROW_NO_RE = re.compile(r"^候補[1-9][0-9]*$")
URL_RE = re.compile(r"^https?://\S+$")
CROCKFORD = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
RESERVED = ("id", "at", "type")
RECOMMEND_BLOCK = "推奨の中身"
# html-one-pager の build.py が判定カードに足す選択肢の key（#755）。2つのスクリプトは同じ値を定数で持つ（tests/test_ledger.py が見る）。
CANNOT_JUDGE = "_cannot_judge"
DELEGATE = "_delegate"
RESERVED_CHOICES = (CANNOT_JUDGE, DELEGATE)
CLASS_RE = re.compile(r"^[a-z][a-z0-9_]{0,63}$")  # 問いの種類の名前（asked の classes の値）
# 問いがどの作業のものか（issue_tag）を、key の前置き（judgment-board-flow の3節と4節）から決める。
# i<issue>_ はこのリポジトリのその issue、<repo>_i<issue>_ はそのリポジトリのその issue。cockpit_ と sup_ は持たない。
ISSUE_TAG_RE = re.compile(r"^(?:([a-z0-9-]+)_)?i([0-9]+)_")
NO_TAG_PREFIXES = ("cockpit_", "sup_")

# 項目の型の名前:
#   str   空でない文字列        text  文字列（空でもよい）       bool  真偽
#   int   1以上の整数           count 0以上の整数                url   http(s) の URL
#   key   カードの key           keys  カードの key の並び（空でもよい）
#   keys+ カードの key の並び（1つ以上）                         ref   台帳の別の出来事の id
#   pick  {key, label}           recommend {key, label, content}  rows  選んだ行の並び
#   counts {名前: 0以上の整数}
#   classes  {カードの key: 種類の名前}（1つ以上）      replaces {新しい key: 元の key}（1つ以上）
#   enum:a|b  決まった値のどれか
SCHEMA = {
    "asked": {
        "required": {"keys": "keys+", "from": "str", "file": "str", "stops": "bool",
                     "route": "enum:board|held|self|request"},
        "optional": {"hold": "enum:next_publish|threshold", "issue": "int", "step": "str", "gate": "int",
                     "moved_from": "enum:conversation", "classes": "classes", "replaces": "replaces"},
    },
    "published": {
        "required": {"url": "url", "version": "str", "open": "keys", "added": "keys", "held": "keys"},
        "optional": {"counts": "counts"},
    },
    "announced": {
        "required": {"url": "url", "bulk": "keys", "added": "keys"},
        "optional": {},
    },
    "answered": {
        "required": {"where": "enum:page|conversation|child_pane", "words": "text", "keys": "keys"},
        "optional": {},
    },
    "read": {
        "required": {"round": "ref", "url": "url", "count": "count"},
        "optional": {"cannot_judge": "keys"},
    },
    "collected": {
        "required": {"round": "ref", "key": "key", "no": "str", "title": "str", "recommend": "recommend",
                     "choice": "pick", "note": "text", "via": "enum:page|conversation|bulk|child_pane"},
        "optional": {"words": "text", "rows": "rows", "delegated": "bool"},
    },
    "cannot_judge": {
        "required": {"round": "ref", "key": "key", "no": "str", "title": "str", "recommend": "recommend",
                     "note": "text", "via": "enum:page|conversation|child_pane", "signal": "enum:choice|note"},
        "optional": {"words": "text"},
    },
    "sent": {
        "required": {"keys": "keys+", "kind": "enum:answer|correction|value", "to": "str", "ref": "str"},
        "optional": {"issue": "int", "step": "str", "round": "ref"},
    },
    "received": {
        "required": {"keys": "keys+", "sent": "text", "how": "enum:reply|receipt|direct"},
        "optional": {},
    },
    "recorded": {
        "required": {"keys": "keys+", "kind": "enum:approval|intake", "ref": "str"},
        "optional": {},
    },
    "withdrawn": {
        "required": {"key": "key", "reason": "str"},
        "optional": {},
    },
    "corrected": {
        "required": {"round": "ref", "key": "key", "choice": "pick", "words": "text"},
        "optional": {"rows": "rows", "delegated": "bool"},
    },
}
# 出来事の中で、カードの key を持つ項目（trace がこれらを見る）。replaces は対応の key と値の両方を見る。
KEY_FIELDS = ("key", "keys", "open", "added", "held", "bulk", "cannot_judge", "replaces")


class Fail(Exception):
    """中身より前の失敗（終了コード 2）。"""


def new_id(taken):
    """時刻とでたらめな文字からなる26文字の識別子（ULID と同じ文字の並び）を、台帳の中で重ならないように振る。"""
    while True:
        ms = int(time.time() * 1000)
        head = "".join(CROCKFORD[(ms >> (45 - 5 * i)) & 31] for i in range(10))
        tail = "".join(random.choice(CROCKFORD) for _ in range(16))
        value = head + tail
        if value not in taken:
            return value


def now_text():
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def read_ledger(path):
    """台帳を読み、(行番号, 出来事か None, 生の行) の並びを返す。ファイルが無ければ空の並び。"""
    if not os.path.exists(path):
        return []
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().split("\n")
    except OSError as e:
        raise Fail("台帳を読めない: %s (%s)" % (path, e))
    out = []
    for i, raw in enumerate(lines, 1):
        if raw.strip() == "":
            continue
        try:
            obj = json.loads(raw)
        except ValueError:
            obj = None
        out.append((i, obj, raw))
    return out


def check_value(kind, value, where, errors):
    """1つの項目の値を型の名前で確かめ、誤りを errors に足す。"""
    def bad(reason):
        errors.append("E-F2 %s: %s" % (where, reason))

    if kind.startswith("enum:"):
        allowed = kind[5:].split("|")
        if value not in allowed:
            errors.append("E-V1 %s: %r は %s のどれでもない" % (where, value, "・".join(allowed)))
        return
    if kind == "str":
        if not isinstance(value, str) or value.strip() == "":
            bad("空でない文字列にする")
    elif kind == "text":
        if not isinstance(value, str):
            bad("文字列にする（空でもよい）")
    elif kind == "bool":
        if not isinstance(value, bool):
            bad("true か false にする")
    elif kind in ("int", "count"):
        low = 1 if kind == "int" else 0
        if isinstance(value, bool) or not isinstance(value, int) or value < low:
            bad("%d以上の整数にする" % low)
    elif kind == "url":
        if not isinstance(value, str) or not URL_RE.match(value):
            bad("https:// か http:// で始まる URL にする")
    elif kind == "key":
        if not isinstance(value, str) or not KEY_RE.match(value):
            errors.append("E-K1 %s: %r はカードの key の形でない（英小文字で始まり、英小文字・数字・_・- が続く64文字まで）"
                          % (where, value))
    elif kind in ("keys", "keys+"):
        if not isinstance(value, list):
            bad("カードの key の並びにする")
            return
        if kind == "keys+" and not value:
            bad("カードの key を1つ以上書く")
        for j, k in enumerate(value):
            check_value("key", k, "%s[%d]" % (where, j), errors)
        if len(set(v for v in value if isinstance(v, str))) != len(value):
            bad("同じ key を2回書いている")
    elif kind == "ref":
        if not isinstance(value, str) or not ID_RE.match(value):
            bad("台帳の出来事の id（26文字）にする")
    elif kind == "pick":
        if not isinstance(value, dict) or set(value) != {"key", "label"}:
            bad("{key, label} の形にする")
            return
        if not isinstance(value["key"], str) or value["key"].strip() == "":
            bad("key を空でない文字列にする")
        if not isinstance(value["label"], str) or value["label"].strip() == "":
            bad("label を空でない文字列にする")
    elif kind == "recommend":
        if not isinstance(value, dict) or set(value) != {"key", "label", "content"}:
            bad("{key, label, content} の形にする")
            return
        check_value("pick", {"key": value["key"], "label": value["label"]}, where, errors)
        content = value["content"]
        if not isinstance(content, list) or any(not isinstance(c, str) for c in content):
            bad("content を文字列の並びにする")
    elif kind == "rows":
        if not isinstance(value, list):
            bad("選んだ行を {no, content} の並びにする（行を選ばなかったときは空の並び）")
            return
        for j, row in enumerate(value):
            if not isinstance(row, dict) or set(row) != {"no", "content"}:
                bad("[%d] を {no, content} の形にする" % j)
                continue
            if not isinstance(row["no"], str) or not ROW_NO_RE.match(row["no"]):
                bad("[%d].no を 候補<数字> の形にする" % j)
            if not isinstance(row["content"], dict):
                bad("[%d].content を {列の名前: 値} の形にする" % j)
    elif kind in ("classes", "replaces"):
        if not isinstance(value, dict) or not value:
            bad("{新しい key: 元の key} の形にする（1つ以上）" if kind == "replaces" else "{カードの key: 種類の名前} の形にする（1つ以上）")
            return
        for k, v in value.items():
            check_value("key", k, "%s.%s" % (where, k), errors)
            if kind == "classes":
                if not isinstance(v, str) or not CLASS_RE.match(v):
                    bad("%s の種類の名前 %r は、英小文字で始まり英小文字・数字・_ が続く64文字までにする" % (k, v))
            else:
                check_value("key", v, "%s.%s" % (where, k), errors)
                if k == v:
                    bad("%s: 新しい key と元の key が同じ" % k)
        if kind == "replaces":
            olds = [v for v in value.values() if isinstance(v, str)]
            if len(set(olds)) != len(olds):
                bad("同じ元の key を2回書いている")
    elif kind == "counts":
        if not isinstance(value, dict) or any(
                not isinstance(v, int) or isinstance(v, bool) or v < 0 for v in value.values()):
            bad("{名前: 0以上の整数} の形にする")
    else:  # pragma: no cover - SCHEMA の書き間違い
        raise AssertionError(kind)


def check_event(ev, where, known, errors, warnings=None):
    """1件の出来事を確かめ、誤りが無ければ True を返す。known は、それより前の正しい行の {id: 出来事}。

    warnings に並びを渡すと、警告（誤りではないが知らせること）をそこに足す。警告は戻り値に響かない。
    """
    if not isinstance(ev, dict):
        errors.append("E-J1 %s: 行が JSON のオブジェクトでない" % where)
        return False
    start = len(errors)
    t = ev.get("type")
    if not isinstance(t, str) or t not in SCHEMA:
        errors.append("E-T1 %s.type: %r は知らない種類（%s）" % (where, t, "・".join(SCHEMA)))
        return False
    eid = ev.get("id")
    if not isinstance(eid, str) or not ID_RE.match(eid):
        errors.append("E-I1 %s.id: 26文字の id でない" % where)
    elif eid in known:
        errors.append("E-I1 %s.id: %s は前の行と重なる" % (where, eid))
    at = ev.get("at")
    if not isinstance(at, str) or at.strip() == "":
        errors.append("E-F2 %s.at: 時刻が無い" % where)
    spec = SCHEMA[t]
    allowed = set(RESERVED) | set(spec["required"]) | set(spec["optional"])
    for name in ev:
        if name not in allowed:
            errors.append("E-F1 %s.%s: %s の出来事に無い項目" % (where, name, t))
    for name, kind in spec["required"].items():
        if name not in ev:
            errors.append("E-F2 %s.%s: %s の出来事に要る項目が無い" % (where, name, t))
        else:
            check_value(kind, ev[name], "%s.%s" % (where, name), errors)
    for name, kind in spec["optional"].items():
        if name in ev:
            check_value(kind, ev[name], "%s.%s" % (where, name), errors)
    if len(errors) > start:
        return False  # 項目の型が崩れた出来事には、型に頼る規則を当てない
    check_rules(ev, where, known, errors, warnings)
    return len(errors) == start


def issue_tag(key):
    """key の前置きから、問いがどの作業のものか（(リポジトリの前置き, issue の番号)）を返す。持たなければ None（#755）。"""
    if not isinstance(key, str) or key.startswith(NO_TAG_PREFIXES):
        return None
    m = ISSUE_TAG_RE.match(key)
    return (m.group(1) or "", m.group(2)) if m else None


class State:
    """台帳のある行までの出来事から、書き直しのつながりと「判断できない」の状態を決める（#755）。collect と check_rules が使う。

    - chain: 元の問いの key から、asked の replaces をたどって書き直したカードの key へつないだ並び。
    - 「判断できない」を受けた key: read の cannot_judge（回の「判断できない」の組）か cannot_judge の出来事に出た key。
      受けた位置は、その key が最初に出た行である。
    - unresolved: chain のどれかの key が「判断できない」を受け、chain が終わっていない問い。終わるのは、chain の最後の key に
      withdrawn があるか、最後の key が書き直したカードで（自分は受けていない）collected があるか、最後の key が自分で受けたあとに
      会話で名指しした collected（via が conversation）があるときだけである。どちらの collected も、その round の answered が
      待ち始めた位置（書き直したカードの asked・自分で受けた位置）より後で、その回の組にその key が無いものだけを数える。
      訂正（corrected）では終わらない。"""

    def __init__(self):
        self.n = 0
        self.prev = {}        # 新しい key -> 元の key
        self.next = {}        # 元の key -> 新しい key
        self.cj = {}          # key -> 「判断できない」を受けた位置
        self.collected = {}   # key -> [(位置, via, round, その round の answered の位置)]
        self.asked_at = {}    # 書き直したカードの key -> その asked の位置
        self.answered_at = {}  # answered の id -> 位置
        self.withdrawn = set()
        self.cj_events = set()  # (round, key)
        self.cj_keys = set()    # cannot_judge の出来事を書いた key
        self.read_rounds = set()
        self.answered = set()   # answered の出来事の id
        self.round_cj = {}    # round -> 回の「判断できない」の組
        self.keys = []        # asked と replaces に出た key（初めて出た順）
        self.seen = set()     # 何かの出来事に出た key

    def add(self, ev):
        i, self.n = self.n, self.n + 1
        t = ev.get("type")
        for name in KEY_FIELDS:
            v = ev.get(name)
            vals = [v] if isinstance(v, str) else list(v) if isinstance(v, list) else (
                list(v) + list(v.values()) if isinstance(v, dict) else [])
            self.seen.update(x for x in vals if isinstance(x, str))
        if t == "asked":
            for k in list(ev.get("keys") or []) + list((ev.get("replaces") or {}).keys()):
                if k not in self.keys:
                    self.keys.append(k)
            for new, old in (ev.get("replaces") or {}).items():
                self.prev[new] = old
                self.next[old] = new
                self.asked_at[new] = i
        elif t == "answered":
            self.answered.add(ev.get("id"))
            self.answered_at[ev.get("id")] = i
        elif t == "read":
            self.read_rounds.add(ev.get("round"))
            ks = ev.get("cannot_judge") or []
            self.round_cj.setdefault(ev.get("round"), set()).update(ks)
            for k in ks:
                self.cj.setdefault(k, i)
        elif t == "cannot_judge":
            self.cj.setdefault(ev.get("key"), i)
            self.cj_events.add((ev.get("round"), ev.get("key")))
            self.cj_keys.add(ev.get("key"))
        elif t == "collected":
            rnd = ev.get("round")
            self.collected.setdefault(ev.get("key"), []).append((i, ev.get("via"), rnd, self.answered_at.get(rnd)))
        elif t == "withdrawn":
            self.withdrawn.add(ev.get("key"))
        return self

    def chain(self, key):
        root, seen = key, {key}
        while root in self.prev and self.prev[root] not in seen:
            root = self.prev[root]
            seen.add(root)
        out = [root]
        while out[-1] in self.next and self.next[out[-1]] not in out:
            out.append(self.next[out[-1]])
        return out

    def collected_after_cj(self, key, vias=None):
        at = self.cj.get(key)
        if at is None:
            return False
        return any(i > at and self.after(key, rnd, rp, at) and (vias is None or via in vias)
                   for i, via, rnd, rp in self.collected.get(key, []))

    def after(self, key, rnd, rp, since):
        """round（answered の位置 rp）が since より後で、その回の組に key が無いか。"""
        return rp is not None and rp > since and key not in self.round_cj.get(rnd, set())

    def waiting_since(self, key):
        """key が答えを待ち始めた位置（書き直したカードの asked と、自分で「判断できない」を受けた位置の遅いほう）。無ければ None。"""
        at = [p for p in (self.asked_at.get(key), self.cj.get(key)) if p is not None]
        return max(at) if at else None

    def ended(self, chain):
        last = chain[-1]
        if last in self.withdrawn:
            return True
        if last in self.cj:
            return self.collected_after_cj(last, ("conversation",))
        since = self.asked_at.get(last, -1)
        return len(chain) > 1 and any(self.after(last, rnd, rp, since) for _i, _via, rnd, rp in self.collected.get(last, []))

    def unresolved(self, key):
        c = self.chain(key)
        return any(k in self.cj for k in c) and not self.ended(c)


_STATE = {"known": None, "n": 0, "state": None}


def state_of(known):
    """known（それより前の正しい行の {id: 出来事}・行の順）の State。同じ known が伸びたぶんだけ足す。"""
    if _STATE["known"] is not known or _STATE["n"] > len(known):
        _STATE.update(known=known, n=0, state=State())
    st = _STATE["state"]
    if _STATE["n"] < len(known):
        for ev in list(known.values())[_STATE["n"]:]:
            st.add(ev)
        _STATE["n"] = len(known)
    return st


def state_of_entries(entries):
    """台帳の検査を通った行だけから State を作る（誤りのある行の形を State に渡さない）。"""
    return state_of(check_ledger(entries)[1])


def check_rules(ev, where, known, errors, warnings=None):
    """種類ごとの、項目どうしと前の行への参照の決まり。warnings が None でなければ警告も足す。"""
    t = ev["type"]
    if t == "asked":
        route, hold = ev.get("route"), ev.get("hold")
        if route == "held" and hold is None:
            errors.append("E-F2 %s.hold: 待たせる問い（route が held）には、待たせる理由（next_publish か threshold）を書く"
                          % where)
        if route != "held" and hold is not None:
            errors.append("E-F1 %s.hold: route が held でない問いに、待たせる理由は書かない" % where)
        if "moved_from" in ev and route != "board":
            errors.append("E-F2 %s.moved_from: 会話から移す問いは、判断ボードに載せる（route は board）" % where)
        if "gate" in ev and isinstance(ev["gate"], int) and not 1 <= ev["gate"] <= 8:
            errors.append("E-F2 %s.gate: 判断の順のステップは 1〜8" % where)
    if t == "published":
        opened, added = ev.get("open"), ev.get("added")
        if isinstance(opened, list) and isinstance(added, list):
            extra = [k for k in added if k not in opened]
            if extra:
                errors.append("E-F2 %s.added: 開いた問い（open）に無い key がある: %s" % (where, ", ".join(map(str, extra))))
    if t == "announced":
        bulk, added = ev.get("bulk"), ev.get("added")
        if isinstance(bulk, list) and isinstance(added, list):
            both = [k for k in added if k in bulk]
            if both:
                errors.append("E-F2 %s.bulk: 「追加」の問いを一括の答えの範囲に入れている: %s"
                              % (where, ", ".join(map(str, both))))
    if t == "announced":
        # 一括の答えの範囲は、url に関係なく直前の published に照らす。url が違うだけで確かめを省くと、
        # 追加の問いに一括の答えが当たる announced が黙って書けてしまう。
        pub = next((e for e in reversed(list(known.values())) if e.get("type") == "published"), None)
        bulk, added = ev.get("bulk"), ev.get("added")
        if pub is not None and isinstance(bulk, list) and isinstance(added, list):
            expect_bulk = [k for k in pub.get("open", []) if k not in pub.get("added", [])]
            if sorted(bulk) != sorted(expect_bulk):
                errors.append("E-R2 %s.bulk: 直前の published の open から added を除いた key（%s）と合わない"
                              % (where, ", ".join(expect_bulk) or "なし"))
            if sorted(added) != sorted(pub.get("added", [])):
                errors.append("E-R2 %s.added: 直前の published の added（%s）と合わない" % (where, ", ".join(pub.get("added", [])) or "なし"))
        # url の # から後ろ（タブを開く印など）だけの違いは知らせない。それ以外の違いは警告にする。
        pub_url, url = (pub or {}).get("url"), ev.get("url")
        if (warnings is not None and isinstance(pub_url, str) and isinstance(url, str)
                and pub_url.split("#", 1)[0] != url.split("#", 1)[0]):
            warnings.append("W-R2 %s.url: 直前の published の url（%s）と、# から後ろを除いても違う。"
                            "bulk と added はその published に照らして確かめた" % (where, pub_url))
    if t in ("read", "collected", "cannot_judge", "corrected") or (t == "sent" and "round" in ev):
        ref = ev.get("round")
        if isinstance(ref, str) and ID_RE.match(ref):
            target = known.get(ref)
            if target is None or target.get("type") != "answered":
                errors.append("E-R1 %s.round: %s は、それより前の行の answered（答えた）の出来事でない" % (where, ref))
    if t in ("collected", "cannot_judge"):
        no = ev.get("no")
        if isinstance(no, str) and no.strip() and not NO_RE.match(no):
            errors.append("E-F2 %s.no: 問いの番号は Q<数字> の形にする" % where)
    check_cannot_judge_rules(ev, where, known, errors)
    if t == "received":
        how, ref = ev.get("how"), ev.get("sent")
        if how in ("reply", "receipt"):
            target = known.get(ref) if isinstance(ref, str) else None
            if target is None or target.get("type") != "sent":
                errors.append("E-R1 %s.sent: %r は、それより前の行の sent（渡した）の出来事でない（受け取ったのがどの送信かを id で書く）"
                              % (where, ref))
            elif isinstance(ev.get("keys"), list):
                missing = [k for k in ev["keys"] if k not in target.get("keys", [])]
                if missing:
                    errors.append("E-R1 %s.keys: 指した送信に無い key がある: %s" % (where, ", ".join(map(str, missing))))
        elif how == "direct" and ref not in ("", None):
            target = known.get(ref) if isinstance(ref, str) else None
            if target is None or target.get("type") != "sent":
                errors.append("E-R1 %s.sent: %r は、それより前の行の sent の出来事でない（owner が子のペインに直接答えたときは空にしてよい）"
                              % (where, ref))


def check_cannot_judge_rules(ev, where, known, errors):
    """「判断できない」・「任せる」・書き直したカード・問いの種類の決まり（#755）。"""
    t = ev["type"]
    if t not in ("asked", "published", "read", "cannot_judge", "collected", "corrected", "recorded", "sent"):
        return
    st = state_of(known)
    if t == "asked":
        keys = ev.get("keys") or []
        extra = [k for k in (ev.get("classes") or {}) if k not in keys]
        if extra:
            errors.append("E-F2 %s.classes: keys に無い key がある: %s" % (where, ", ".join(extra)))
        for new, old in (ev.get("replaces") or {}).items():
            w = "E-R4 %s.replaces.%s:" % (where, new)
            if new not in keys:
                errors.append("%s 書き直したカードの key が、同じ asked の keys に無い" % w)
            if new in st.seen:
                errors.append("%s 書き直したカードの key が、それより前の行に出ている（新しい key にする）" % w)
            if issue_tag(new) != issue_tag(old):
                errors.append("%s 新しい key と元の key %s の前置き（どの作業の問いか）が違う" % (w, old))
            if st.chain(old)[-1] != old:
                errors.append("%s 元の key %s は、もう %s に書き直されている" % (w, old, st.chain(old)[-1]))
            elif old not in st.cj_keys or old in st.withdrawn or st.collected_after_cj(old):
                errors.append("%s 元の key %s は、cannot_judge を書いて、そのあと collected も withdrawn も無い問いでない"
                              "（回収のステップ3 で cannot_judge を書いてから書き直す）" % (w, old))
    if t == "published":
        added = ev.get("added") or []
        missing = [k for k in ev.get("open") or [] if k in st.prev and not st.collected.get(k) and k not in added]
        if missing:
            errors.append("E-R5 %s.added: 回収前の書き直したカードは「追加」の印を付ける（added に入れる）: %s"
                          % (where, ", ".join(missing)))
    if t == "cannot_judge":
        rnd, key = ev.get("round"), ev.get("key")
        if key not in st.round_cj.get(rnd, set()):
            errors.append("E-R3 %s.key: %s は、この回（round）のそれより前の read の「判断できない」の組（cannot_judge）に無い"
                          % (where, key))
        if (rnd, key) in st.cj_events:
            errors.append("E-R3 %s.key: この回に %s の cannot_judge はもう書いてある" % (where, key))
    if t in ("collected", "corrected"):
        choice = (ev.get("choice") or {}).get("key")
        if choice in RESERVED_CHOICES:
            errors.append("E-V2 %s.choice: %s は choice に書かない（「判断できない」は collect が cannot_judge として書き、"
                          "「任せる」は推奨の選択肢を書いて delegated を true にする）" % (where, choice))
        if ev.get("delegated") is True:
            if t == "collected":
                rec = (ev.get("recommend") or {}).get("key")
            else:
                rec = next((e.get("recommend", {}).get("key") for e in reversed(list(known.values()))
                            if e.get("type") == "collected" and e.get("key") == ev.get("key")), None)
            if rec is None:
                errors.append("E-V2 %s.delegated: %s に回収（collected）が無く推奨が分からないので、delegated を書かない"
                              % (where, ev.get("key")))
            elif choice != rec:
                errors.append("E-V2 %s.delegated: 任せた答えは推奨（%s）を書く。choice が %s" % (where, rec, choice))
    if t == "corrected" and st.chain(ev.get("key"))[-1] != ev.get("key"):
        errors.append("E-R4 %s.key: %s は書き直された元の key なので、訂正は chain の最後の key（%s）に書く"
                      % (where, ev.get("key"), st.chain(ev.get("key"))[-1]))
    elif t == "corrected" and st.unresolved(ev.get("key")):
        errors.append("E-U1 %s.key: %s は説明を待っている問い（unresolved）なので訂正しない" % (where, ev.get("key")))
    if t == "recorded" and ev.get("kind") == "approval":
        keys = ev.get("keys") or []
        untagged = [k for k in keys if issue_tag(k) is None]
        if untagged:
            errors.append("E-U2 %s.keys: 承認の記録の key は、どの作業の問いかが分かる前置き（i<issue>_ か <repo>_i<issue>_）を持つ: %s"
                          % (where, ", ".join(untagged)))
        tags = {issue_tag(k) for k in keys} - {None}
        # asked を書き忘れた問いでも、回の組に書いた key は照合する
        known_keys = list(st.keys) + [k for k in st.cj if k not in st.keys]
        waiting = [k for k in known_keys if issue_tag(k) in tags and st.unresolved(k)]
        if waiting:
            errors.append("E-U1 %s.keys: 同じ作業に説明を待っている問いがあるので、承認として記録しない: %s" % (where, ", ".join(waiting)))
    if t == "sent":
        waiting = [k for k in ev.get("keys") or [] if st.unresolved(k)]
        if waiting:
            errors.append("E-U1 %s.keys: 説明を待っている問いの key を渡した記録にしない: %s" % (where, ", ".join(waiting)))


def check_ledger(entries, warnings=None):
    """台帳の行の並びを確かめ、(誤りの並び, {id: 出来事}) を返す。warnings に並びを渡すと、各行の警告を足す。"""
    errors = []
    known = {}
    for lineno, obj, _raw in entries:
        where = "%d行目" % lineno
        if obj is None:
            errors.append("E-J1 %s: JSON として読めない" % where)
            continue
        if check_event(obj, where, known, errors, warnings):
            known[obj["id"]] = obj  # 誤りのある行は、あとの行の参照先にしない
    return errors, known


def append(path, ev):
    line = json.dumps(ev, ensure_ascii=False)
    try:
        need_newline = os.path.exists(path) and os.path.getsize(path) > 0 and not _ends_with_newline(path)
        with open(path, "a", encoding="utf-8") as f:
            if need_newline:
                f.write("\n")
            f.write(line + "\n")
    except OSError as e:
        raise Fail("台帳に書けない: %s (%s)" % (path, e))


def _ends_with_newline(path):
    with open(path, "rb") as f:
        f.seek(-1, os.SEEK_END)
        return f.read(1) == b"\n"


def write_event(path, ev, entries, warnings=None):
    """前の行を確かめ、出来事に id と時刻を付けて確かめてから書き足す。書いた出来事を返す。

    warnings に並びを渡すと、書き足す出来事の警告をそこに足す（前の行の警告は足さない）。
    """
    errors, known = check_ledger(entries)
    if errors:
        return None, ["台帳に誤りがあるので書き足さない（先に check で直す）"] + errors
    ev = dict(ev)
    ev = {"id": new_id(known), "at": now_text(), **ev}
    errs = []
    check_event(ev, "新しい出来事", known, errs, warnings)
    if errs:
        return None, errs
    append(path, ev)
    return ev, []


# ---- collect ---------------------------------------------------------------------------------------------

def text_of(value):
    """表の欄やカードの要点の値を、文字だけにする。"""
    if isinstance(value, dict):
        return str(value.get("text", ""))
    if isinstance(value, list):
        return "・".join(text_of(v) for v in value)
    return "" if value is None else str(value)


def find_card(page, key):
    """ページのデータから key のカードと、そのカードと同じ場所（ページか束の group）の表の並びを探す。"""
    sections = page.get("sections") if isinstance(page, dict) else None
    if not isinstance(sections, list):
        return None, []
    page_tables = [s for s in sections if isinstance(s, dict) and s.get("type") == "table"]
    for s in sections:
        if not isinstance(s, dict):
            continue
        if s.get("type") == "decisions":
            for c in s.get("cards") or []:
                if isinstance(c, dict) and c.get("key") == key:
                    return c, page_tables
        if s.get("type") == "bundle":
            for g in s.get("groups") or []:
                for c in (g.get("cards") or []) if isinstance(g, dict) else []:
                    if isinstance(c, dict) and c.get("key") == key:
                        return c, [t for t in (g.get("tables") or []) if isinstance(t, dict)]
    return None, []


def select_rows(card, tables, page_kind, wanted, errors):
    """選び方のカードが名指した表から、選んだ行の番号と中身を引く。"""
    sel = card.get("select") or {}
    names = sel.get("tables")
    if names:
        chosen = [t for t in tables if t.get("key") in names]
    elif page_kind == "pick":
        chosen = tables
    else:
        errors.append("E-B2 --rows: 選び方のカードが選ぶ表を名指していない（select.tables）")
        return []
    index = {}
    position = 0  # 一覧から選ぶページで番号を省いたとき、html-one-pager が振る番号（表をまたいで続く）
    for t in tables:
        cols = t.get("columns") or []
        no_cols = [c.get("key") for c in cols if isinstance(c, dict) and c.get("type") == "no"]
        if not no_cols:
            continue
        no_key = no_cols[0]
        for row in t.get("rows") or []:
            if not isinstance(row, dict):
                continue
            position += 1
            no = row.get(no_key)
            if not (isinstance(no, str) and no):
                if page_kind != "pick":
                    continue
                no = "候補%d" % position
            if t in chosen:
                index[no] = {c.get("label") or c.get("key"): text_of(row.get(c.get("key")))
                             for c in cols if isinstance(c, dict) and c.get("key") != no_key}
    rows = []
    for no in wanted:
        if no not in index:
            errors.append("E-B2 --rows: %s は、選び方のカードが名指した表の番号に無い" % no)
            continue
        rows.append({"no": no, "content": index[no]})
    if len(set(wanted)) != len(wanted):
        errors.append("E-B2 --rows: 同じ行を2回書いている")
    mx, mn = sel.get("max"), sel.get("min")
    if isinstance(mx, int) and len(wanted) > mx:
        errors.append("E-B2 --rows: 選んだ行が %d つで、選べる数（%d）を超える" % (len(wanted), mx))
    if isinstance(mn, int) and wanted and len(wanted) < mn:
        errors.append("E-B2 --rows: 選んだ行が %d つで、選ぶ数の下限（%d）に届かない" % (len(wanted), mn))
    return rows


def last_announced(entries):
    for _lineno, obj, _raw in reversed(entries):
        if isinstance(obj, dict) and obj.get("type") == "announced":
            return obj
    return None


def check_collect_state(args, st, errors):
    """回収する問いの状態で、collect が書いてよいかを決める（#755・DJ-8 の受け付けるかどうかの表）。"""
    key, cj = args.key, args.choice == CANNOT_JUDGE
    # round が答えた出来事を指していなければ、書く前の検査が E-R1 で止める（ここでは見ない）
    if args.round in st.answered and args.round not in st.read_rounds:
        errors.append("E-B4 --round: この回の read（保存先を読んだ）がまだ無い。回収のステップ2 で read を書いてから回収する")
    chain = st.chain(key)
    if chain[-1] != key:
        errors.append("E-B5 --key: %s は書き直された問い（いまのカードは %s）なので、回収しない" % (key, chain[-1]))
        return
    if cj:
        if key not in st.round_cj.get(args.round, set()):
            errors.append("E-B5 --choice: %s は、この回の read の「判断できない」の組（cannot_judge）に無い" % key)
        if key in st.cj_keys:
            errors.append("E-B5 --choice: %s の cannot_judge はもう書いてある（書き直したカードを出すまで数え直さない）" % key)
    elif args.round in st.answered and st.waiting_since(key) is not None and st.answered_at[args.round] < st.waiting_since(key):
        errors.append("E-B5 --round: この回は、%s が答えを待ち始めた（「判断できない」を受けた・書き直したカードを出した）より前の"
                      "答えなので、回収しない（説明のあとに名指しされた答えは、そのあとの回で回収する）" % key)
    elif key in st.cj:
        if key in st.round_cj.get(args.round, set()):
            errors.append("E-B5 --round: %s は、この回の「判断できない」の組にあるので、同じ回に答えを書かない"
                          "（説明のあとに名指しされた答えは、そのあとの回で回収する）" % key)
        elif args.via != "conversation":
            errors.append("E-B5 --via: %s は「判断できない」を受けて説明を待っている。答えは、会話で名指しされたものだけを書く" % key)
    elif len(chain) > 1 and not st.collected.get(key) and args.via == "bulk":
        errors.append("E-B5 --via bulk: %s は回収前の書き直したカードなので、一括の答えを当てない" % key)


def build_collected(page, args, entries):
    """collect の引数と判断ボードのデータから collected（--choice _cannot_judge なら cannot_judge）の出来事を組み立てる。
    (出来事, 誤りの並び) を返す。--choice _delegate は、推奨を選んだ collected に delegated: true を付けて書く。"""
    errors = []
    card, tables = find_card(page, args.key)
    if card is None:
        return None, ["E-B1 --key: %s のカードが判断ボードのデータに無い" % args.key]
    options = {o.get("key"): o.get("label") for o in card.get("options") or [] if isinstance(o, dict)}
    cj, delegated = args.choice == CANNOT_JUDGE, args.choice == DELEGATE
    if args.choice not in options and not (cj or delegated):
        errors.append("E-B1 --choice: %r は %s の選択肢（%s）に無い" % (args.choice, args.key, "・".join(map(str, options))))
    signal = getattr(args, "signal", None)
    if signal is not None and not cj:
        errors.append("E-B5 --signal: --choice %s のときだけ書く" % CANNOT_JUDGE)
    if cj and signal == "note" and args.via != "page":
        errors.append("E-B5 --signal note: 補足だけのカード（ページ）を相談と判断したときに書く。--via page と組む")
    rec = card.get("recommend")
    blocks = [b for b in card.get("blocks") or [] if isinstance(b, dict)]
    rec_block = next((b for b in blocks if b.get("title") == RECOMMEND_BLOCK), None)
    content = [text_of(p) for p in (rec_block or {}).get("points") or []]
    no = args.no or card.get("tag")
    if args.no and card.get("tag") and args.no != card.get("tag"):
        errors.append("E-B1 --no: %s は、カードの札 %s と違う" % (args.no, card.get("tag")))
    if not no:
        errors.append("E-B1 --key: %s のカードに札（Q<数字>）が無い。--no で番号を渡す" % args.key)
    if args.via == "bulk" and (cj or delegated):
        errors.append("E-B3 --via bulk: 一括の答えで %s は書かない（一括の答えは推奨を選んだものとして写す）" % args.choice)
    elif args.via == "bulk":
        ann = last_announced(entries)
        if ann is None:
            errors.append("E-B3 --via bulk: 台帳に announced（案内を送った）が無いので、一括の答えの範囲が決まらない")
        elif args.key not in (ann.get("bulk") or []):
            errors.append("E-B3 --via bulk: %s は、最後の announced の bulk（一括の答えを当ててよい問い）に無い" % args.key)
        if args.choice != rec:
            errors.append("E-B3 --via bulk: 一括の答えは推奨（%s）を選んだものとして写す。--choice が %r" % (rec, args.choice))
    rows = None
    wanted = [r.strip() for r in args.rows.split(",") if r.strip()] if args.rows else []
    if cj:
        if args.rows is not None:
            errors.append("E-B2 --rows: 「判断できない」では選んだ行を回収しない")
    elif card.get("select"):
        if args.rows is None:
            errors.append("E-B2 --rows: 一覧から選ぶカード（select がある）では、選んだ行を --rows で書く"
                          "（行を選ばなかったときは --rows ''）")
        else:
            rows = select_rows(card, tables, page.get("kind"), wanted, errors)
    elif args.rows is not None:
        errors.append("E-B2 --rows: %s は一覧から選ぶカードでない（select が無い）" % args.key)
    ledger_errors, known = check_ledger(entries)
    if ledger_errors:
        return None, ["台帳に誤りがあるので書き足さない（先に check で直す）"] + ledger_errors
    check_collect_state(args, state_of(known), errors)
    if errors:
        return None, errors
    head = {"round": args.round, "key": args.key, "no": no, "title": card.get("title", ""),
            "recommend": {"key": rec, "label": options.get(rec, ""), "content": content}}
    if cj:
        ev = dict({"type": "cannot_judge"}, **head, note=args.note, via=args.via, signal=signal or "choice")
    else:
        chosen = rec if delegated else args.choice
        ev = dict({"type": "collected"}, **head, choice={"key": chosen, "label": options[chosen]}, note=args.note, via=args.via)
    if args.words is not None:
        ev["words"] = args.words
    if rows is not None:
        ev["rows"] = rows
    if delegated:
        ev["delegated"] = True
    return ev, []


# ---- trace -----------------------------------------------------------------------------------------------

def mentions(ev, key):
    for name in KEY_FIELDS:
        v = ev.get(name)
        if v == key or (isinstance(v, list) and key in v) or (isinstance(v, dict) and (key in v or key in v.values())):
            return True
    return False


def trace(entries, key):
    """key の chain（書き直しでつないだ key の並び）のどれかに触れた出来事と、それらが round で指す answered の出来事を、
    台帳の順に返す。"""
    events = [obj for _l, obj, _r in entries if isinstance(obj, dict)]
    keys = state_of_entries(entries).chain(key)
    hit = [i for i, obj in enumerate(events) if any(mentions(obj, k) for k in keys)]
    rounds = {events[i].get("round") for i in hit if isinstance(events[i].get("round"), str)}
    keep = set(hit) | {i for i, obj in enumerate(events) if obj.get("type") == "answered" and obj.get("id") in rounds}
    return [events[i] for i in sorted(keep)]


# ---- コマンド -----------------------------------------------------------------------------------------

def load_json_file(path, what):
    try:
        if path == "-":
            return json.loads(sys.stdin.read())
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except OSError as e:
        raise Fail("%sを読めない: %s (%s)" % (what, path, e))
    except ValueError as e:
        raise Fail("%sが JSON として読めない: %s (%s)" % (what, path, e))


def guard(path):
    """台帳に書く前に呼ぶ（#727・DJ-9）。ロックの fd（作業層の外の台帳なら None）を返す。止まるときは Fail を投げる。

    置き場を在るフォルダどうしの samefile で決める（symlink の別名や、大文字と小文字の
    違う綴りでロックを迂回させない）。実体のパスで作業層の外と出たときは、作業層の .oe 自体が symlink の形を、渡されたパスから探す。<ws>/.oe/ の直下か <ws>/.oe/supervisors/<名前>/ の直下（まだ無い統括のフォルダも）
    なら、そのワークスペースのロックを取り、ロックの中で置き場をもう一度同じ決まりで照らしてから、付け替えの記録と閉じた印を
    確かめる。ほかの統括の付け替えの記録では止まらない（付け替えが動かすのは、その統括の2つの置き場だけである）。
    """
    try:
        pl = boardlock.place_of_target(path)
    except ValueError:
        raise Fail("台帳のパスに改行がある: %r" % path)
    if pl is None or pl[1] not in ("root", "sup", "sup-new"):
        return None
    try:
        fd = boardlock.lock_oe(pl[0], boardlock.LOCK_WAIT_SEC)
    except (boardlock.LockBusy, boardlock.LockError) as e:
        raise Fail(str(e))
    try:
        pl2 = boardlock.place_of_target(path)
        if not boardlock.same_place(pl, pl2):
            raise Fail("台帳（%s）の置き場が、ロックを取るあいだに変わった。台帳に書いていない。もう一度実行する" % path)
        for lid, jp, j in boardlock.journals(pl2[0]):
            if not boardlock.in_progress(j):
                continue
            if j is not None:
                o, n = boardlock.journal_places(pl2[0], j)
                if not (boardlock.same_place(pl2, o) or boardlock.same_place(pl2, n)):
                    continue
            raise Fail("%s。台帳（%s）に書いていない" % (boardlock.journal_text(lid, jp, j), path))
        if pl2[1] in ("root", "sup"):
            d = os.path.dirname(os.path.realpath(path))
            info = boardlock.closed_info(d)
            if info is not None:
                raise Fail("台帳の置き場（%s）は、統括の名前の付け替えで閉じている。閉じた置き場の台帳には書かない（台帳を作らない）。%s" %
                           (d, boardlock.moved_hint(pl2[0], info, os.path.basename(path))))
    except BaseException:
        boardlock.unlock(fd)
        raise
    return fd


def report(errors):
    for e in errors:
        print(e, file=sys.stderr)


def cmd_add(args):
    if args.type not in SCHEMA:
        report(["E-T1 type: %r は知らない種類（%s）" % (args.type, "・".join(SCHEMA))])
        return 1
    if args.type in ("collected", "cannot_judge"):
        report(["E-A1 type: %s は collect で書く（判断ボードのデータから題と推奨の中身を引くため。"
                "cannot_judge は --choice %s）" % (args.type, CANNOT_JUDGE)])
        return 1
    if (args.data is None) == (args.data_file is None):
        raise Fail("--data か --data-file のどちらか1つを渡す")
    if args.data is not None:
        try:
            data = json.loads(args.data)
        except ValueError as e:
            raise Fail("--data が JSON として読めない (%s)" % e)
    else:
        data = load_json_file(args.data_file, "--data-file ")
    if not isinstance(data, dict):
        raise Fail("--data は JSON のオブジェクトにする")
    clash = [k for k in RESERVED if k in data]
    if clash:
        report(["E-A1 --data: %s は台帳のツールが書く項目なので渡さない" % "・".join(clash)])
        return 1
    fd = guard(args.ledger)
    try:
        entries = read_ledger(args.ledger)
        warnings = []
        ev, errors = write_event(args.ledger, {"type": args.type, **data}, entries, warnings)
    finally:
        boardlock.unlock(fd)
    if errors:
        report(errors + warnings)
        return 1
    report(warnings)
    print(json.dumps(ev, ensure_ascii=False))
    return 0


def cmd_collect(args):
    page = load_json_file(args.board, "判断ボードのデータ")
    fd = guard(args.ledger)
    try:
        entries = read_ledger(args.ledger)
        ev, errors = build_collected(page, args, entries)
        if not errors:
            ev, errors = write_event(args.ledger, ev, entries)
    finally:
        boardlock.unlock(fd)
    if errors:
        report(errors)
        return 1
    print(json.dumps(ev, ensure_ascii=False))
    return 0


def cmd_check(args):
    if not os.path.exists(args.ledger):
        raise Fail("台帳が無い: %s" % args.ledger)
    entries = read_ledger(args.ledger)
    warnings = []
    errors, known = check_ledger(entries, warnings)
    if errors:
        report(errors + warnings)
        return 1
    report(warnings)
    print("誤りは無い: %s（出来事 %d 件）" % (args.ledger, len(known)))
    return 0


def cmd_trace(args):
    if not os.path.exists(args.ledger):
        raise Fail("台帳が無い: %s" % args.ledger)
    for ev in trace(read_ledger(args.ledger), args.key):
        print(json.dumps(ev, ensure_ascii=False))
    return 0


def parser():
    p = argparse.ArgumentParser(prog="ledger.py", description="判断ボードの台帳を検証して書き足す・検証する・問いごとに並べる。")
    sub = p.add_subparsers(dest="cmd")
    a = sub.add_parser("add", help="1件の出来事を検証して書き足す")
    a.add_argument("ledger")
    a.add_argument("type")
    a.add_argument("--data", help="出来事の項目（JSON のオブジェクト）")
    a.add_argument("--data-file", help="出来事の項目を書いたファイル（- で標準入力）")
    c = sub.add_parser("collect", help="判断ボードのデータから回収した出来事を書く")
    c.add_argument("ledger")
    c.add_argument("--board", required=True, help="判断ボードのデータ（JSON）")
    c.add_argument("--key", required=True, help="カードの key")
    c.add_argument("--choice", required=True, help="選んだ選択肢の key（「判断できない」は _cannot_judge・「任せる」は _delegate）")
    c.add_argument("--via", required=True, choices=("page", "conversation", "bulk", "child_pane"))
    c.add_argument("--round", required=True, help="この回収のきっかけの answered の id")
    c.add_argument("--note", default="", help="補足（owner の言葉を含む）")
    c.add_argument("--words", help="会話の答えなら owner の言葉のまま")
    c.add_argument("--rows", help="一覧から選ぶカードの選んだ行（候補2,候補5 のようにカンマで区切る。選ばなかったときは空の文字列）")
    c.add_argument("--no", help="カードに札が無いときの問いの番号（Q<数字>）")
    c.add_argument("--signal", choices=("choice", "note"),
                   help="--choice _cannot_judge のとき、何から分かったか（既定は choice。補足だけのカードを相談と判断したら note）")
    k = sub.add_parser("check", help="台帳のすべての行を検証する")
    k.add_argument("ledger")
    t = sub.add_parser("trace", help="1つのカードの key に触れた出来事を並べる")
    t.add_argument("ledger")
    t.add_argument("--key", required=True)
    return p


def main(argv=None):
    p = parser()
    args = p.parse_args(argv)
    if args.cmd is None:
        p.print_usage(sys.stderr)
        return 2
    try:
        return {"add": cmd_add, "collect": cmd_collect, "check": cmd_check, "trace": cmd_trace}[args.cmd](args)
    except Fail as e:
        print("ledger.py: %s" % e, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
