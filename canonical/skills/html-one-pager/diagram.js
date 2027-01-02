/* html-one-pager: 図（figure.hp-diagram）を画面いっぱいに広げて見る（#813）。build.py が図のあるページにだけ入れる。
   図ごとに「広げる」ボタンを足し、押すと <dialog> を開いて、図の SVG の要素そのものを広げた画面へ移す。閉じると元の場所へ戻す。
   SVG を複製しないのは、SVG の中の id（矢印の marker など）がページの中で重ならないようにするためである。
   広げた画面では、開いた直後は画面に収まる大きさにし、ホイールかピンチで拡大・縮小、ドラッグで移動、Esc か閉じるボタンで戻る。
   拡大は SVG の幅と高さを変えて描き直す（transform の scale で引き伸ばすと字がぼやけうるため）。位置だけを translate で動かす。
   ボタンと帯の文は、build.py が用語集の diagram.* の語で描いた型（#hp-diagram-tpl）から取る。画面の文字はここに書かない。
   JS が動かない表示と、<dialog> の無いブラウザでは何も足さず、図はページの中の表示のままである。 */
(function () {
  "use strict";
  var tpl = document.getElementById("hp-diagram-tpl");
  if (!tpl || !tpl.content || typeof HTMLDialogElement !== "function") { return; }
  var parts = tpl.content;
  var openTpl = parts.querySelector(".hp-diagram-open");
  var dialog = parts.querySelector(".hp-diagram-zoom");
  if (!openTpl || !dialog || typeof dialog.showModal !== "function") { return; }
  dialog = document.importNode(dialog, true);
  var title = dialog.querySelector(".hp-diagram-zoom-title");
  var stage = dialog.querySelector(".hp-diagram-stage");
  var fitBtn = dialog.querySelector(".hp-diagram-fit");
  var closeBtn = dialog.querySelector(".hp-diagram-close");
  if (!title || !stage || !fitBtn || !closeBtn) { return; }

  var PAD = 16;        // 画面に収めるときの、縁とのあき（px）
  var KEEP = 48;       // 動かしても画面に残す、図の幅と高さ（px）
  var FIT_MAX = 2;     // 開いた直後の大きさの上限（描いた大きさの倍数）。小さな図を巨大にしない
  var ZOOM_MAX = 6;    // 拡大の上限（描いた大きさの倍数）
  var STEP = 1.25;     // キーで拡大・縮小する1回の倍率

  var cur = null;      // 開いている図: {svg, home, next, style, button, w, h}
  var s = 1, x = 0, y = 0, fitS = 1;
  var pointers = {};   // 押している指とマウス: pointerId → {x, y}
  var gesture = null;  // ピンチの始まり: {d, mx, my, s, x, y}
  var back = null;     // 閉じたあとにフォーカスを戻すボタン

  document.body.appendChild(dialog);

  function clamp(v, lo, hi) { return Math.min(hi, Math.max(lo, v)); }
  function minS() { return Math.min(fitS, 1) / 2; }
  function local(e) {
    var r = stage.getBoundingClientRect();
    return {x: e.clientX - r.left, y: e.clientY - r.top};
  }

  function apply() {
    var w = cur.w * s, h = cur.h * s;
    var W = stage.clientWidth, H = stage.clientHeight;
    x = clamp(x, KEEP - w, W - KEEP);
    y = clamp(y, KEEP - h, H - KEEP);
    cur.svg.style.width = w + "px";
    cur.svg.style.height = h + "px";
    cur.svg.style.transform = "translate(" + Math.round(x) + "px," + Math.round(y) + "px)";
  }

  function fit() {
    if (!cur) { return; }
    var W = stage.clientWidth, H = stage.clientHeight;
    fitS = Math.max(0.01, Math.min((W - 2 * PAD) / cur.w, (H - 2 * PAD) / cur.h, FIT_MAX));
    s = fitS;
    x = (W - cur.w * s) / 2;
    y = (H - cur.h * s) / 2;
    apply();
  }

  // 画面の点 (px, py) の下にある図の点を動かさずに、倍率を factor 倍にする
  function zoomAt(px, py, factor) {
    if (!cur) { return; }
    var next = clamp(s * factor, minS(), ZOOM_MAX);
    x = px - (px - x) * (next / s);
    y = py - (py - y) * (next / s);
    s = next;
    apply();
  }

  function open(fig, button) {
    var svg = fig.querySelector(".hp-diagram-canvas svg");
    var vb = svg && svg.viewBox && svg.viewBox.baseVal;
    if (!vb || !vb.width || !vb.height || cur) { return; }
    var cap = fig.querySelector("figcaption");
    cur = {svg: svg, home: svg.parentNode, next: svg.nextSibling, style: svg.getAttribute("style"),
           button: button, w: vb.width, h: vb.height};
    title.textContent = cap ? cap.textContent : (svg.getAttribute("aria-label") || "");
    stage.appendChild(svg);
    dialog.showModal();
    // autofocus の属性は、artifact の表示（別の origin の iframe）では Chrome が止めるので、開いたあとに JS で移す
    closeBtn.focus();
    fit();
  }

  // 図を元の場所へ戻す。閉じるボタンと Esc（cancel）では閉じる前に戻し、閉じた画面の中に図が残る間を作らない。
  // close の事象は閉じたあとに遅れて届くので、ほかの道で閉じたときの受け皿にする（2回目は cur が無いので何もしない）
  function putBack() {
    if (!cur) { return; }
    var c = cur;
    cur = null;
    pointers = {};
    gesture = null;
    c.home.insertBefore(c.svg, c.next && c.next.parentNode === c.home ? c.next : null);
    if (c.style === null) { c.svg.removeAttribute("style"); } else { c.svg.setAttribute("style", c.style); }
    title.textContent = "";
    back = c.button;
  }
  dialog.addEventListener("cancel", putBack);
  // フォーカスは、閉じたあとに押したボタンへ戻す（開いている間は、広げた画面の外の要素にフォーカスを移せない）
  dialog.addEventListener("close", function () {
    putBack();
    if (back) { back.focus(); back = null; }
  });
  closeBtn.addEventListener("click", function () { putBack(); dialog.close(); });
  fitBtn.addEventListener("click", fit);

  stage.addEventListener("wheel", function (e) {
    if (!cur) { return; }
    e.preventDefault();
    var dy = e.deltaY * (e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? stage.clientHeight : 1);
    // トラックパッドのピンチは ctrlKey 付きのホイールで届き、1回の量が小さいので強めに効かせる
    var p = local(e);
    zoomAt(p.x, p.y, Math.exp(-dy * (e.ctrlKey ? 0.01 : 0.0015)));
  }, {passive: false});

  function startGesture() {
    var ids = Object.keys(pointers);
    if (ids.length < 2) { gesture = null; return; }
    var a = pointers[ids[0]], b = pointers[ids[1]];
    gesture = {d: Math.max(1, Math.hypot(a.x - b.x, a.y - b.y)), mx: (a.x + b.x) / 2, my: (a.y + b.y) / 2, s: s, x: x, y: y};
  }

  stage.addEventListener("pointerdown", function (e) {
    if (!cur || (e.pointerType === "mouse" && e.button !== 0)) { return; }
    e.preventDefault();
    try { stage.setPointerCapture(e.pointerId); } catch (err) { /* 合成の事象では捕まえられない。動きは stage で受ける */ }
    pointers[e.pointerId] = local(e);
    stage.setAttribute("data-drag", "");
    startGesture();
  });
  stage.addEventListener("pointermove", function (e) {
    var last = pointers[e.pointerId];
    if (!cur || !last) { return; }
    var p = local(e);
    pointers[e.pointerId] = p;
    if (gesture) {
      var ids = Object.keys(pointers), a = pointers[ids[0]], b = pointers[ids[1]];
      var d = Math.max(1, Math.hypot(a.x - b.x, a.y - b.y)), mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2;
      var next = clamp(gesture.s * d / gesture.d, minS(), ZOOM_MAX);
      // ピンチを始めた時の2本の指の中点の下にあった図の点を、いまの中点に置く（拡大と移動を一緒に行う）
      x = mx - (gesture.mx - gesture.x) * (next / gesture.s);
      y = my - (gesture.my - gesture.y) * (next / gesture.s);
      s = next;
    } else {
      x += p.x - last.x;
      y += p.y - last.y;
    }
    apply();
  });
  function lift(e) {
    if (!pointers[e.pointerId]) { return; }
    delete pointers[e.pointerId];
    if (!Object.keys(pointers).length) { stage.removeAttribute("data-drag"); }
    startGesture();
  }
  stage.addEventListener("pointerup", lift);
  stage.addEventListener("pointercancel", lift);

  dialog.addEventListener("keydown", function (e) {
    if (!cur || e.altKey || e.metaKey || e.ctrlKey) { return; }
    var W = stage.clientWidth, H = stage.clientHeight, used = true;
    if (e.key === "+" || e.key === "=") { zoomAt(W / 2, H / 2, STEP); }
    else if (e.key === "-" || e.key === "_") { zoomAt(W / 2, H / 2, 1 / STEP); }
    else if (e.key === "0") { fit(); }
    else if (e.key === "ArrowLeft") { x += 40; apply(); }
    else if (e.key === "ArrowRight") { x -= 40; apply(); }
    else if (e.key === "ArrowUp") { y += 40; apply(); }
    else if (e.key === "ArrowDown") { y -= 40; apply(); }
    else { used = false; }
    if (used) { e.preventDefault(); }
  });
  // 画面の向きや大きさが変わったら、収め直す
  window.addEventListener("resize", function () { if (cur) { fit(); } });

  var figs = document.querySelectorAll("figure.hp-diagram");
  Array.prototype.forEach.call(figs, function (fig) {
    var canvas = fig.querySelector(".hp-diagram-canvas");
    if (!canvas || !canvas.querySelector("svg")) { return; }
    var button = document.importNode(openTpl, true);
    button.addEventListener("click", function () { open(fig, button); });
    fig.insertBefore(button, canvas);
  });
})();
