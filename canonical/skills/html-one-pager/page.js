/* html-one-pager: 答えの保存・保存できないときの返答の文・回答待ちの件数と、答えに応じた畳む表示を受け持つ。
   カードの開閉そのものはブラウザ（details と summary）が受け持つ。JS が動かすのは、保存先の答えを最初に読んだときに
   答えのあるカードを1回だけ畳むことと、畳んだときに見える答えの行の文字だけである。
   画面の文字は textContent と value だけで書き、innerHTML を使わない。
   保存の形は collection "decisions" の、doc id がカードの key の文書 {key, choice, note, at}。
   一覧から選ぶページの行の選択も同じ形で、doc id は <カードの key>--<番号の数字>、choice は "pick" か null。 */
(function () {
  "use strict";
  var dataEl = document.getElementById("hp-data");
  if (!dataEl) { return; }
  var D;
  try { D = JSON.parse(dataEl.textContent); } catch (e) { return; }
  var L = D.labels || {};
  // build.py の CANNOT_JUDGE と同じ値（#755）。「判断できない」は答えでなく説明を求める合図なので、選び方のカードでも
  // 選んだ行を答えに添えず、上限を超えた知らせも出さない。畳んだときの行は説明を待っている文にする。
  var CANNOT_JUDGE = "_cannot_judge";
  var cards = D.cards || [];
  if (!cards.length) { return; }

  // key はデータから来るので、constructor のような名前でもプロトタイプを拾わない表にする。
  function table() { return Object.create(null); }
  function own(obj, key) { return !!obj && Object.prototype.hasOwnProperty.call(obj, key); }
  var byKey = table();
  cards.forEach(function (c) { byKey[c.key] = c; });
  // 一覧から選ぶページの行。選択肢が1つ（"pick"）のカードとして同じ保存の仕組みに載せ、回答待ちの件数には数えない。
  var picks = D.picks || [];
  var rowKeys = [];
  picks.forEach(function (p) {
    p.rows.forEach(function (r) {
      byKey[r.key] = { key: r.key, options: [{ key: "pick", label: L["text.pick"] }] };
      rowKeys.push(r.key);
    });
  });

  function $(id) { return document.getElementById(id); }
  function fill(template, values) {
    return String(template).replace(/\{([a-z_]+)\}/g, function (m, name) {
      return Object.prototype.hasOwnProperty.call(values, name) ? String(values[name]) : m;
    });
  }
  function isOption(key, choice) {
    var c = byKey[key];
    for (var i = 0; i < c.options.length; i += 1) {
      if (c.options[i].key === choice) { return true; }
    }
    return false;
  }

  var state = table();
  cards.concat(rowKeys.map(function (k) { return byKey[k]; })).forEach(function (c) {
    var a = own(D.answers, c.key) ? D.answers[c.key] : null;
    state[c.key] = {
      choice: a && typeof a.choice === "string" ? a.choice : null,
      note: a && typeof a.note === "string" ? a.note : ""
    };
  });
  function chosenIds(p) {
    return p.rows.filter(function (r) { return state[r.key].choice === "pick"; }).map(function (r) { return r.id; });
  }
  function rowsText(ids) {
    return ids.length ? ids.join("、") : L["text.select_none"];
  }

  var answered = D.status === "answered";
  var mode = answered ? "answered" : "connecting"; // connecting | ready | unavailable | answered
  // 保存先の答えを一度読み終えたか。読み終えるまで、一覧の行のチェックは押せない（別の画面で選んだ行が
  // 遅れて届き、上限を超えて選べてしまうのを防ぐ）。保存できない表示では待たない。
  var synced = false;
  var col = null;
  var rev = table();    // key -> {choice, note}: 手元で変えた回数
  var saved = table();  // key -> {choice, note}: 保存できた回数
  var chains = table(); // key -> Promise: 同じ文書への書き込みを1つずつ順に行う
  var noteTimers = table();
  var queued = table();   // key -> true: 書き込みが列に入っていて、まだ始まっていない
  var incoming = table(); // key -> 保存先から最後に届いた補足

  function counters(map, key) {
    if (!map[key]) { map[key] = { choice: 0, note: 0 }; }
    return map[key];
  }
  function isDirty(key, field) {
    return counters(rev, key)[field] !== counters(saved, key)[field];
  }

  function setStore(text, bad) {
    var el = $("hp-store");
    if (!el) { return; }
    el.textContent = text;
    el.className = "hp-store" + (bad ? " is-bad" : "");
  }
  function setSaved(key, text, cls) {
    var el = $("hp-saved-" + key);
    if (!el) { return; }
    el.textContent = text;
    el.className = "hp-saved" + (cls ? " " + cls : "");
  }

  function replyText() {
    var lines = [fill(L["text.reply_heading"], { title: D.title, time: D.time })];
    cards.forEach(function (c) {
      var s = state[c.key];
      var label = L["text.unanswered"];
      c.options.forEach(function (o) { if (o.key === s.choice) { label = o.label; } });
      lines.push("- " + c.key + ": " + label);
      if (s.note && s.note.trim()) {
        lines.push("  " + fill(L["text.reply_note"], { note: s.note.replace(/\r?\n/g, "\n    ") }));
      }
      if (s.choice === CANNOT_JUDGE) { return; }
      picks.forEach(function (p) {
        if (p.card === c.key) { lines.push("  " + fill(L["text.reply_rows"], { rows: rowsText(chosenIds(p)) })); }
      });
    });
    return lines.join("\n");
  }
  function paintReply() {
    var box = $("hp-reply");
    var ta = $("hp-reply-text");
    if (!box || !ta || box.hidden) { return; }
    ta.value = replyText();
  }
  function showReply() {
    var box = $("hp-reply");
    if (box) { box.hidden = false; }
    paintReply();
  }

  // 選び方のカードで、選んだ行が選べる数を超えている組があるか（別の画面で選んだ行が届いたとき）。
  function overLimit(c) {
    return picks.some(function (p) { return p.card === c.key && chosenIds(p).length > p.max; });
  }
  // 畳んだカードの開閉の行に出す答えの文（build.py の folded_answer と同じ形）。選べる数を超えていれば、外すよう知らせる文を
  // 足す（畳んだあとに届いた行で超えたときも、畳んだまま分かるように。回答済みのページは検査で超えないので build.py には無い）。
  function foldedAnswer(c) {
    var s = state[c.key];
    if (s.choice === CANNOT_JUDGE) { return L["text.folded_cannot_judge"]; }
    var label = L["text.unanswered"];
    c.options.forEach(function (o) { if (o.key === s.choice) { label = o.label; } });
    var text = fill(L["text.folded_answer"], { label: label });
    picks.forEach(function (p) {
      if (p.card !== c.key) { return; }
      var ids = chosenIds(p);
      text += "（" + fill(L["text.reply_rows"], { rows: rowsText(ids) }) + "）";
      if (ids.length > p.max) { text += " " + fill(L["text.select_over"], { n: ids.length - p.max }); }
    });
    return text;
  }
  // 保存先の答えを最初に読み終えたときに1回だけ、答えのあるカードを畳む。読む前に手元で選んだか補足を書いたカード、
  // 中の要素（補足欄・選択肢のボタン・リンク）にフォーカスがあるカード、選んだ行が選べる数を超えているカードは畳まない
  // （入力中や操作中の要素と、外すよう知らせる文を隠さないため）。そのあとに届いた答えでは畳まない。
  // 「判断できない」を選んだカードは、選んだ行が上限を超えていても畳む（行は回収せず、知らせも出さないため）。
  function foldAnswered() {
    var focused = document.activeElement;
    cards.forEach(function (c) {
      var r = counters(rev, c.key);
      var d = $("hp-fold-" + c.key);
      if (d && state[c.key].choice && r.choice === 0 && r.note === 0 && !(focused && d.contains(focused)) &&
          (state[c.key].choice === CANNOT_JUDGE || !overLimit(c))) {
        d.open = false;
      }
    });
  }

  function paint() {
    var open = 0;
    cards.forEach(function (c) {
      var s = state[c.key];
      c.options.forEach(function (o) {
        var b = $("hp-opt-" + c.key + "." + o.key);
        if (b) { b.setAttribute("aria-pressed", s.choice === o.key ? "true" : "false"); }
      });
      var fa = $("hp-fold-" + c.key + ".ans");
      if (fa) { fa.textContent = foldedAnswer(c); }
      var ta = $("hp-note-" + c.key);
      if (ta && document.activeElement !== ta && !isDirty(c.key, "note") && ta.value !== s.note) {
        ta.value = s.note;
      }
      if (!s.choice) { open += 1; }
    });
    if (!answered && D.status === "awaiting") {
      var st = $("hp-status");
      if (st) { st.textContent = fill(L["status.awaiting"], { n: open }); }
    }
    // 一覧から選ぶ行: チェックの状態・上限に達したら選んでいない行を押せなくする・選んだ行の文。
    var waiting = !answered && mode !== "unavailable" && !synced;
    picks.forEach(function (p) {
      var ids = chosenIds(p);
      var full = ids.length >= p.max;
      p.rows.forEach(function (r) {
        var box = $("hp-pick-" + r.key);
        if (!box) { return; }
        var on = state[r.key].choice === "pick";
        box.checked = on;
        box.disabled = answered || waiting || (full && !on);
      });
      // 別の画面で選んだ行が届いて上限を超えたときは、外すよう知らせる（ここでは外さない）。
      // カードで「判断できない」を選んでいれば、行は回収しないので知らせない。
      var over = state[p.card] && state[p.card].choice === CANNOT_JUDGE ? 0 : ids.length - p.max;
      var chosen = $("hp-select-chosen-" + p.card);
      if (chosen) {
        chosen.textContent = fill(L["text.select_chosen"], { n: ids.length, rows: rowsText(ids) }) +
          (over > 0 ? " " + fill(L["text.select_over"], { n: over }) : "");
        chosen.className = "hp-select-chosen" + (over > 0 ? " is-bad" : "");
      }
    });
    if (!answered) {
      (D.groups || []).forEach(function (g) {
        var el = $("hp-group-status-" + g.id);
        if (!el) { return; }
        var n = 0;
        g.keys.forEach(function (k) { if (!state[k].choice) { n += 1; } });
        el.textContent = fill(L["status.awaiting"], { n: n });
      });
      // タブの名前の横の未回答の件数（タブのあるページだけ・#558）。0件なら隠す。
      (D.tabs || []).forEach(function (t) {
        var el = $("hp-tab-" + t.key + ".n");
        if (!el) { return; }
        var n = 0;
        t.keys.forEach(function (k) { if (!state[k].choice) { n += 1; } });
        el.textContent = fill(L["status.awaiting"], { n: n });
        el.hidden = n === 0;
      });
    }
    paintReply();
  }

  // その key の、まだ保存できていない項目（choice・note）をまとめて1回で書く。
  // 文書がまだ無くて update が断られたときだけ、4つの項目を set で書く。
  function dirtyFields(key) {
    return ["choice", "note"].filter(function (f) { return isDirty(key, f); });
  }
  function write(key) {
    var fields = dirtyFields(key);
    if (!fields.length) { return null; }
    var s = state[key];
    var r = { choice: counters(rev, key).choice, note: counters(rev, key).note };
    var at = new Date().toISOString();
    var patch = { at: at };
    fields.forEach(function (f) { patch[f] = f === "choice" ? (s.choice || null) : (s.note || ""); });
    var ref = col.doc(key);
    var wroteAll = false;
    setSaved(key, L["text.store_saving"], "");
    return Promise.resolve().then(function () {
      return ref.update(patch);
    }).catch(function (e) {
      if (e && e.code === "invalid_argument") {
        wroteAll = true;
        return ref.set({ key: key, choice: s.choice || null, note: s.note || "", at: at });
      }
      throw e;
    }).then(function () {
      var sv = counters(saved, key);
      (wroteAll ? ["choice", "note"] : fields).forEach(function (f) { if (sv[f] < r[f]) { sv[f] = r[f]; } });
      // 書いているあいだに変わった項目があれば、次の書き込みが続く。全部そろったときだけ「保存しました」と出す。
      if (dirtyFields(key).length) { queue(key); } else { setSaved(key, L["text.store_saved"], "is-ok"); }
    }, function () {
      setSaved(key, L["text.store_failed"], "is-bad");
      showReply();
    });
  }
  function queue(key) {
    if (queued[key]) { return; }
    queued[key] = true;
    chains[key] = (chains[key] || Promise.resolve()).then(function () {
      queued[key] = false;
      return write(key);
    });
  }
  function flush() {
    cards.forEach(function (c) { if (dirtyFields(c.key).length) { queue(c.key); } });
    rowKeys.forEach(function (k) { if (dirtyFields(k).length) { queue(k); } });
  }

  function change(key, value) {
    state[key].choice = value;
    counters(rev, key).choice += 1;
    paint();
    if (mode === "ready") { queue(key); } else if (mode === "unavailable") { showReply(); }
  }
  function rowChange(p, key, box) {
    // 上限に達しているのに選ぼうとしたときは、選ばずに戻す（押せない状態にしているので、ふつうは起きない）。
    if (box.checked && chosenIds(p).length >= p.max) { box.checked = false; return; }
    state[key].choice = box.checked ? "pick" : null;
    counters(rev, key).choice += 1;
    paint();
    if (mode === "ready") { queue(key); } else if (mode === "unavailable") { showReply(); }
  }
  function noteInput(key, ta) {
    state[key].note = ta.value;
    counters(rev, key).note += 1;
    paint();
    clearTimeout(noteTimers[key]);
    noteTimers[key] = setTimeout(function () {
      if (mode === "ready") { queue(key); }
    }, 900);
  }
  // 入力欄を選んでいるあいだに届いた補足は捨てずに持っておき、欄を離れたときに映す。
  function noteBlur(key) {
    if (own(incoming, key) && !isDirty(key, "note") && state[key].note !== incoming[key]) {
      state[key].note = incoming[key];
      paint();
    }
  }

  function onSnapshot(snap) {
    (snap && snap.docs ? snap.docs : []).forEach(function (d) {
      var v = d && typeof d.data === "function" ? d.data() : null;
      if (!v) { return; }
      var key = typeof v.key === "string" ? v.key : d.id;
      if (!own(byKey, key)) { return; }
      var s = state[key];
      if (!isDirty(key, "choice") && (v.choice === null || (typeof v.choice === "string" && isOption(key, v.choice)))) {
        s.choice = v.choice;
      }
      if (typeof v.note === "string") {
        incoming[key] = v.note;
        var ta = $("hp-note-" + key);
        if (!isDirty(key, "note") && !(ta && document.activeElement === ta)) { s.note = v.note; }
      }
    });
    if (!synced) { foldAnswered(); }
    synced = true;
    paint();
  }

  function unavailable() {
    if (mode === "unavailable") { return; }
    mode = "unavailable";
    setStore(L["text.store_unavailable"], true);
    showReply();
    paint();
  }
  // 保存先の答えを読み始められなかった（購読が投げた・最初の答えより先に失敗が届いた）ときは、保存できない表示にする。
  // 一覧の行のチェックが読み込み待ちのまま押せなくなるのを防ぐ。最初の答えが届いたあとの失敗は、今までどおり知らせと返答の文を出す。
  function syncFailed() {
    if (synced) {
      setStore(L["text.store_failed"], true);
      showReply();
      return;
    }
    unavailable();
  }
  function connect() {
    var claude = window.claude;
    if (!claude || typeof claude.use !== "function") { unavailable(); return; }
    setStore(L["text.store_connecting"], false);
    var done = false;
    var guard = setTimeout(function () {
      if (!done) { done = true; unavailable(); }
    }, 12000);
    var p;
    try { p = claude.use("db"); } catch (e) { done = true; clearTimeout(guard); unavailable(); return; }
    Promise.resolve(p).then(function (db) {
      if (done) { return; }
      done = true;
      clearTimeout(guard);
      if (!db) { unavailable(); return; }
      try { col = db.collection("decisions"); } catch (e) { unavailable(); return; }
      mode = "ready";
      setStore("", false);
      try {
        col.onSnapshot(onSnapshot, syncFailed);
      } catch (e) {
        syncFailed();
      }
      // 購読がその場で失敗して保存できない表示になったときは、書き込みを始めない。
      if (mode === "ready") { flush(); }
    }, function () {
      if (done) { return; }
      done = true;
      clearTimeout(guard);
      unavailable();
    });
  }

  function onCopy() {
    var ta = $("hp-reply-text");
    var msg = $("hp-copy-msg");
    var text = replyText();
    if (ta) { ta.value = text; }
    function done(ok) {
      if (!ok && ta) { ta.focus(); ta.select(); }
      if (msg) {
        msg.textContent = ok ? L["text.copied"] : L["text.copy_failed"];
        msg.className = "hp-copy-msg" + (ok ? "" : " is-bad");
      }
    }
    try {
      if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
        navigator.clipboard.writeText(text).then(function () { done(true); }, function () { done(false); });
      } else {
        done(false);
      }
    } catch (e) {
      done(false);
    }
  }

  cards.forEach(function (c) {
    c.options.forEach(function (o) {
      var b = $("hp-opt-" + c.key + "." + o.key);
      if (b) { b.addEventListener("click", function () { if (!answered) { change(c.key, o.key); } }); }
    });
    var ta = $("hp-note-" + c.key);
    if (ta) {
      ta.addEventListener("input", function () { if (!answered) { noteInput(c.key, ta); } });
      ta.addEventListener("blur", function () { if (!answered) { noteBlur(c.key); } });
    }
  });
  picks.forEach(function (p) {
    p.rows.forEach(function (r) {
      var box = $("hp-pick-" + r.key);
      if (box) { box.addEventListener("change", function () { if (!answered) { rowChange(p, r.key, box); } }); }
    });
  });
  var copy = $("hp-copy");
  if (copy) { copy.addEventListener("click", onCopy); }

  paint();
  if (!answered) { connect(); }
})();
