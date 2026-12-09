---
id: "01M9D96SQM5DV4K9Q3VDK0CT1H"
title: "#715 html-one-pager のフォントの残り（太さの決まりと等幅の部分の日本語）を片づける"
date: 2026-12-09
type: plan
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/715"
    reason: "本 plan の issue"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/715#issuecomment-7549477826"
    reason: "認識合わせの確定版（やること・issue に書いていないが要ること5項目）"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/707"
    reason: "本文のフォントを BIZ UDPGothic に替えた PR。本文の「範囲外」が、この issue の2つの出どころ"
  - type: reference
    ref: "docs/harness/episodes/2026-12-04-episode-686-one-pager-font.md"
    reason: "#686 の episode。follow-up の節の2項目がこの issue になった。本文のフォントの 500 を 400 と 700 に寄せた理由の表がある"
  - type: reference
    ref: "docs/harness/episodes/2026-12-04-episode-708-one-pager-font-size.md"
    reason: "文字の大きさを決めた作業。「試しの見た目は描かれた値で確かめる」の knowledge item の出どころ"
  - type: reference
    ref: "docs/harness/episodes/2026-12-09-episode-715-one-pager-font-rest.md"
    reason: "この plan の実行記録。変更前の測定と、記号が BIZ UDPGothic に移る観測の生の表がある"
tags: [skill, html-one-pager, font]
so:
  design: weak
  impl: weak
  reason: "ページの見た目の CSS の小さな変更で、外れても読む人が困るだけで作業は止まらない。全部のページに効く配布物なので通す。設計・実装とも so-compare の Codex と Cursor の2レーン。依頼文に作業層の中身とほかのリポジトリの名前を入れない"
---

# #715 html-one-pager のフォントの残り（太さの決まりと等幅の部分の日本語）を片づける

## 背景

- #686 の作業（PR #707）で、`html-one-pager` が作るページの本文のフォントを BIZ UDPGothic に替えた。BIZ UDPGothic の太さは 400 と 700 だけで、`template.html` もこの2つだけを読み込む。PR #707 は、本文のフォントに当たる `font-weight: 500` の7か所を 400 か 700 に寄せた。
- その PR の本文の「範囲外」と #686 の episode の follow-up に、2つが残った。1つ目は、本文のフォントの太さを 400 と 700 に限る決まりが、`page.css` の注記にも `SKILL.md` にもテストにも無いことである。2つ目は、等幅のフォントの並び（`--font-mono`）に日本語の字形を持つフォントが無く、札（`.hp-tag`）・返答の文の欄（`.hp-reply-text`）・本文の `code` と `pre` の日本語が、本文と違うフォントで描かれる見込みであることである。
- 統括がこの2つを #715 として起票し、認識合わせの確定版（2026-12-09）を通してから子に任せた。

## この plan の範囲

入れるもの:

- `canonical/skills/html-one-pager/page.css` の2か所。`--font-body` の前に本文のフォントの太さの決まりの注記を、`--font-mono` の前に等幅のフォントの並びと太さの注記を置く。`--font-mono` に `"BIZ UDPGothic"` を足す。
- `canonical/skills/html-one-pager/tests/test_build.py` に、太さの決まりと `--font-mono` の値を文字で見る class を1つ足し、既存の class `BrowserLayout` の測る script と検査に、描いた要素の計算された太さを見る項目を足す（DJ-2）。
- 直す前と後をブラウザで描き、ブラウザが実際に使ったフォントの名前と、画面を PR に残す（DJ-5・DJ-6）。

入れないもの:

- `SKILL.md` は直さない（DJ-1）。#744（PR #750）が同じファイルの「公開と回収」節と「隣の指示との順序」節を直しているが、この単位はどちらとも重ならない。
- 書き手が本文（`--body`）に直接書く太さは検査しない（issue の「やらないこと」）。
- フォントの選び直しはしない。読み込むフォントと太さ（`template.html`）は変えない（issue の「やらないこと」）。
- 返答の文の欄を等幅でなくする見直しはしない（issue の「やらないこと」）。
- 太字の中の `code`（たとえば題の中の `code`）の英数字は、IBM Plex Mono に 700 が無いので近い太さで描かれる見込みである。前からの振る舞いで、継承した太さはこの issue の検査の外なので扱わない（リスクの節）。

## 変更前の測定

episode の Step 1 と「観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る」の節に生の表がある。要点は次のとおりである。

- 測り方: `examples/approve.json`（全体の承認のカードの札が「承認」）に、日本語を含む素の `code` と `pre` を置いた本文を足して作り、Playwright が動かす Chrome 158（macOS）で開いた。要素ごとに CDP の `CSS.getPlatformFontsForNode` を呼んだ。これは Chrome の開発者ツールの「Rendered Fonts」と同じ情報で、字を描いたフォントの名前と字数を返す。
- 変更前は、等幅の4か所の日本語の字（このページで 51 字）がすべてヒラギノ角ゴ ProN W3（OS のフォント）で描かれ、BIZ UDPGothic で描かれた字は 0 だった。英数字は IBM Plex Mono で描かれた。
- 札「承認」は、指定の太さが 500 でも、ヒラギノの W3（標準の太さ）で描かれていた。
- `--font-mono` を issue の本文の書き方どおり（IBM Plex Mono のすぐ後ろに BIZ UDPGothic）に替えて試すと、日本語の字はすべて BIZ UDPGothic の 400 に移った。ところが、IBM Plex Mono に無い矢印（`→`）・数式の記号（`≤`）・丸や四角の記号（`●`）も、Menlo の半角の幅（9.34px）から BIZ UDPGothic の全角の幅（15.5px）に移った。BIZ UDPGothic を Menlo の後ろに置くと、日本語だけが移り、記号は Menlo のまま残った。罫線（`├`）は IBM Plex Mono が持つので、どちらでも変わらない。
- テスト: `tests/` は、ブラウザが無いときに落とす `HP_REQUIRE_BROWSER=1` を立てて、Python 3.13.5 と `/usr/bin/python3`（3.9.6）の両方で 546 件が通った。

## 設計判断

### DJ-1 太さの決まりを書く場所（確定版の4つ目）

- `page.css` の `--font-body` と `--font-mono` の注記にだけ書く。`SKILL.md` には書かない。
- 理由: この決まりを読む必要があるのは、`page.css` と `status.css` に規則を足す人である。その人は `--font-body` の定義を見るので、注記はそこに置くのがいちばん近い。決まりを破ったときは DJ-2 のテストが止めるので、`SKILL.md` に書かなくても見落とされにくい。
- `SKILL.md` に書くと、#744（PR #750）が直している同じファイルに足すことになり、着地の順番を待つか rebase が要る。書く理由が上のとおり弱いので、待つ費用を払わない。
- 書き手が本文（`--body`）の CSS に 500 を書いたときも黙って 400 で描かれるが、issue はこれを検査しないと決めている。書き手への案内を `SKILL.md` に足すかは、この issue の外の follow-up の候補として報告に書く（実装しない）。

### DJ-2 太さの決まりを守るテスト（足す・2つの層で見る）

- 足す。規則に書いた値を見る層と、描いた要素の計算された値を見る層の2つにする。
- 規則の中だけを見る検査は、別の規則がフォントだけを上書きすると破れる（「ゲート1」節と「設計SO」節の表）。たとえば `.hp-card-head .hp-tag { font-family: var(--font-body); }` を足すと、既存の `.hp-tag` の 500 は等幅の規則として通り、足した規則には太さが無いので通るが、ブラウザは本文のフォントに 500 を求める。`status.css` の `.hp-state-waiting .hp-state-title { font-family: var(--font-body); }` のように、見本で描かないページで同じことをすると、描いた値を見る層でも見えない（設計SO の Codex の反例）。
- そこで層1 で、本文のフォントになる道を1つに絞る。本文のフォントは `body` の規則で決め、ほかの要素はそれを受け継ぐ。ほかの規則がフォントを本文のフォントへ戻すことを禁じれば、等幅の規則が書いた 500 が本文のフォントに付くことは起きない。いまの CSS は、`var(--font-body)` を `body` の規則（`page.css` の 81 行目）にだけ書き、ほかの `font-family` はすべて `var(--font-mono)` で、`font:` は3か所とも `inherit` である。この形を決まりにする。
- 層1（文字の検査）: `tests/test_build.py` に class `FontWeightCss` を足し、`StickyBarCss` と同じくファイルの文字を読んで見る（ブラウザは要らない）。描いていない状態（押したボタン・フォーカス・狭い画面）の規則と、見本で描かないページ（状況の部品）の規則も見られる。`StickyBarCss` は `page.css` だけを読むが、層1 は `page.css`・`status.css`・`template.html` を読むので、規則を分ける処理が少し重くなる。
  - `template.html` の Google Fonts の読み込みの行から、フォントごとに読み込む太さを読む（いまは BIZ UDPGothic が 400 と 700、IBM Plex Mono が 400 と 500）。テストに太さを直接書かないので、読み込みを変えたときに決まりもテストもそれに従う。
  - `page.css` の `--font-body` と `--font-mono` の最初のフォントが、読み込むフォントであることを見る。`--font-body` と `--font-mono` を定義してよいのは `:root` の規則だけにする（要素ごとに定義し直すと、`var(--font-mono)` が本文のフォントを指しうる）。`--font-mono` の値が DJ-3 で決めた並びと全文で一致することを見る。
  - `page.css` と `status.css`（`build.py` が埋め込む2つ）の規則ごとに見る。`font-family` は `var(--font-mono)` だけを許し、`var(--font-body)` は `body` の規則にだけ許す。フォントの名前を直接書いた規則と、`font-family: inherit` は落とす。
  - `font:` の一括の指定は `inherit` だけを許す。`font: inherit` はフォントと太さを一緒に受け継ぐので、フォントだけを本文のフォントに戻すことにならない。
  - `font-weight` は、同じ規則の `font-family` が `var(--font-mono)` なら等幅のフォントの太さ、それ以外（`body` の規則か、`font-family` を書いていない規則）なら本文のフォントの太さのどれかでなければ落とす。`normal` は 400、`bold` は 700 と読み、`inherit` は通す。`bolder`・`lighter`・`var(…)`・読み込んでいない数（500・600 など）は落とす。
  - フォントと太さの宣言（`font-family`・`font-weight`・`font`）に `!important` を付けた規則は落とす。付けると、`font: inherit` でフォントを受け継いだ要素に、別の規則の太さだけが残りうる。
  - `build.py`・`page.js`・`tabs.js` に `font-weight`・`fontWeight`・`font-family`・`fontFamily` の文字が無いことを見る（太さとフォントを指定する場所を CSS の2つのファイルに限る）。
- 層2（描いた要素の計算値）: 既存の class `BrowserLayout` が headless の Chrome で描いている見本を使う。測る script（`MEASURE_JS`）の `layout()` が値を取る時点（読み込みの 500ms あと、飛ぶ操作の前）に、表示されているすべての要素と、`content` のある `::before` と `::after` について、計算された `font-family` の最初のフォントと `font-weight` の組を集め、例の要素を1つ添えて返す項目を足す。
  - 判定は計算値で分け、セレクタでは分けない。最初のフォントが本文のフォント（`--font-body` の最初のフォント）の要素は、太さが本文のフォントの読み込む太さのどれかでなければ落とす。最初のフォントが IBM Plex Mono の要素は見ない。太字の中の `code` が IBM Plex Mono に無い 700 を求めるのは前からの振る舞いで、issue の範囲（本文のフォント）の外だからである。どちらでもない要素（チェックボックスは Chrome の既定で Arial）は、字を持たないので見ない。
  - 見るのは、`BrowserLayout` の既存の 58 の測定（13の見本を、幅と JS の有無と URL の # で組み合わせたもの。幅 1280px で JS が動く見本は10種類で、`map-tabs` は JS を止めた表示だけ、`rows3` と `rows6` は幅 400px だけを測る）のすべてと、足す2つの測定である。足すのは、状況の部品を持つ見本 `map-status`（幅 1280px・JS が動く表示）と、下の陽性対照のページである。計算された太さは幅や JS の有無で変わりうるので、どの測定の結果も集める。測るはずの測定の鍵の一覧をテストに書き、描けない見本や、項目が欠けた測定があれば落とす。既存の検査は結果を鍵で1つずつ引くだけなので、測定を足してもほかの検査は変わらない（`BrowserLayout.result`）。Chrome を起動する回数は2回増える。
  - 層2 は Google Fonts を読み込まずに描くが、計算された `font-family` と `font-weight` は読み込みに関わらず決まるので、判定できる。
  - 見本の本文（`map-tabs` と、足す `map-status` の `--body`）の要素も見る。見本の本文はスキルが持つものなので、決まりに従わせる。いま見本の本文（`examples/` の3つ）が書く太さは、等幅の 500 の2か所だけである。書き手一般の本文を検査しない（`build.py` に検査を足さない）という issue の範囲は変わらない。
- 落ちたときの文: どの規則（選び方の文字）か、層2 ならどの測定のどの要素か、どの値を、どのフォントの読み込む太さと比べたかを出す。決まりで落とすとき（`var(--font-body)` を `body` の外に書いたなど）は、その決まりがある理由（本文のフォントになる道を1つに絞るため）を文に入れる。陽性対照で、落ちた理由がこの文から読めることを見る（knowledge item `01M00KCCHNMFPHP5HAGX2DZ1MK`）。
- 陽性対照をテストの中に置く。層1 は、本物の CSS の写しを壊して、検査の関数が期待した規則と値の誤りを返すことを見る。壊し方は次の12である。
  1. `.hp-tab` の `font-weight: 400` を 500 にする（本文のフォントの規則に 500 を書く・issue の完了の条件）。
  2. `.hp-tag` の `font-family: var(--font-mono);` の行を消す（500 が本文のフォントの太さと比べられる）。
  3. `status.css` の `.hp-state-title` の 700 を 600 にする。
  4. ある規則に `font: 500 16px/1.5 var(--font-body);` を足す。
  5. `template.html` の BIZ UDPGothic の読み込みを `wght@400` だけにする（700 の規則がすべて落ちる）。
  6. `.hp-tag` の `font-family` を `"IBM Plex Mono", monospace` に書き換える（フォントの名前を直接書く）。
  7. ある規則の太さを `var(--w)` にする。
  8. `page.css` に `.hp-card-head .hp-tag { font-family: var(--font-body); }` を足す（ゲート1 の反例）。
  9. `status.css` に `.hp-state-waiting .hp-state-title { font-family: var(--font-body); }` を足す（設計SO の反例）。
  10. ある規則に `font-family: inherit;` を足す。
  11. `.hp-card { --font-mono: var(--font-body); }` を足す（変数を要素ごとに定義し直す）。
  12. `.hp-tag` の `font-weight: 500;` を `font-weight: 500 !important;` にする。
- 層2 の陽性対照: `approve` の見本に、ゲート1 の反例（`.hp-card-head .hp-tag { font-family: var(--font-body); }`）を差し込んだページを足す。`approve` の全体の承認のカードの見出しには札「承認」があるので、このページを幅 1280px で1回測ると、層2 は `.hp-tag` の 500 を誤りとして返す。ほかのすべての測定では誤りを返さないことを見る。
- 部分ごとに戻した写し（knowledge item `01M50MBKVB6T9QCKEGB8ZG1SET`）: この単位の `page.css` の変更を「`--font-body` の注記」「`--font-mono` の注記」「`--font-mono` の値」の3つに分け、1つずつ master に戻した写しに新しいテストを当てる。値を戻すとテストが落ちる。2つの注記を戻してもテストは落ちない。注記は文の言い回しを固定しないために文字で検査せず、PR の差分を読んで確かめる。この区別を表にして PR に書く。
- 試した結果（plan の段階・作業層）: いまの `page.css` と `status.css` は、層1 の決まりをすべて満たす（`font-family` の宣言は `body` の1か所の `var(--font-body)` と4か所の `var(--font-mono)`・`font:` は3か所とも `inherit`・変数の定義は `:root` だけ・フォントの宣言に `!important` は無い）。見本の JSON 12件をすべて作り、Chrome 158 で幅 1280px で開いて、層2 と同じ判定を手で走らせると、本文のフォントの要素の太さは 400 か 700 だけで、誤りは0件だった（episode の Step 5）。
- 2つの層を合わせても見えないもの:
  - 見本に無い組み合わせで、ブラウザの既定の太さが本文のフォントに当たる形。たとえば太字の見出しの中の `<strong>` は、ブラウザの既定の `bolder` で 900 になる。見本にあれば層2 が見つけるが、無ければ見えない。
  - 等幅のフォントの要素の太さ（たとえば `.hp-reply-text:focus { font-weight: 700; }` を足すと、等幅の欄に IBM Plex Mono に無い 700 を求める）。issue の範囲の外である（ゲート1 の Codex の反例の3つ目）。
  - 書き手が本文（`--body`）に書く CSS。issue のとおり見ない。
- 棄却した案:
  - 注記だけにしてテストを足さない（issue が挙げた選び方）。注記だけでは、#686 と同じく、規則を足す人が注記を読まなければ黙って寄せられる。
  - 層1 を、規則の中のフォントで判定するだけにする（草稿の案）。ゲート1 と設計SO の反例を通す。
  - 層2 だけにする。描かない状態と描かないページの規則を見られない。
  - 描いた字のフォントまでテストで見る（Cursor の代替案）。テストは外へ読みに行かないので BIZ UDPGothic が読み込まれない。DJ-5 のとおり、この単位で1回測る。

### DJ-3 `--font-mono` のどこに BIZ UDPGothic を置くか

- 推奨: Menlo の後ろに置く。値は `"IBM Plex Mono", ui-monospace, Menlo, "BIZ UDPGothic", monospace` にする。
- 理由: IBM Plex Mono のすぐ後ろに置くと、IBM Plex Mono に無い矢印・数式の記号・丸や四角の記号まで BIZ UDPGothic に移り、半角の幅から全角の幅に変わる（変更前の測定）。issue の目的は「日本語を本文と同じフォントで描く」ことで、記号の見た目を変えることではない。Menlo の後ろに置くと、目的の日本語だけが移る。
- Menlo も `ui-monospace`（測ったブラウザでは解決されない）も日本語の字を持たないので、Menlo の後ろでも日本語は BIZ UDPGothic で描かれる。この並びで等幅の4か所を測ると、日本語の 51 字がすべて BIZ UDPGothic で描かれ、英数字の字数は変わらず、記号は Menlo のままだった（episode の Step 5）。
- ゲート3 で owner が別の並びを選んだときは、I1 の値・A2・層1 の `--font-mono` の期待値・A6 の記号の項目をその並びに合わせて直し、episode に変更として記録する。
- 確定版との関係: 確定版は「IBM Plex Mono の後ろに足す」と書いており、推奨はこの文の範囲に入る。issue の本文は「すぐ後ろ」と書いているので、ゲート3 の承認のカードの要点に、違いと理由を書く。記号の幅という見た目の選び方なので、別のカードで文で問わず、推奨で作った直す前と後の画面（DJ-6）で見てもらう。
- ほかの環境: 受入で確かめるのは、Chrome 158（macOS）での描かれ方である。Menlo の無い環境（Windows・Linux）では、2つの並べ方の結果は同じになる見込みだが、`ui-monospace` の解決先しだいで違いうる（測っていない）。`ui-monospace` や Menlo が日本語の字を持つフォントに解決される環境があれば、日本語はそのフォントで描かれ、BIZ UDPGothic に届かない（ゲート1 の Codex の指摘）。そういう環境は知られておらず、測っていない（リスクの節）。
- 棄却した案:
  - issue の本文どおり、IBM Plex Mono のすぐ後ろに置く。記号が全角の幅になる。
  - `monospace` の後ろに置く。`monospace` が解決したフォントが日本語を持つ環境では BIZ UDPGothic まで届かず、日本語が本文と違うフォントのまま残る。
  - Google Fonts のフォントのファイルの URL（`fonts.gstatic.com`）を、日本語の字の範囲（`unicode-range`）を付けた `@font-face` に直接書く。`build.py` はこの URL の読み込みを許しているが、URL は版で変わり、追う仕組みが要る（ゲート1 で草稿の「書けない」を直した）。
  - `@font-face` の `src: local("BIZ UDPGothic")` で日本語の字の範囲だけを指す（Cursor の代替案）。試すと読み込みが `error` になった。`local()` は OS に入っているフォントだけを指し、macOS には BIZ UDPGothic が入っていない。
  - BIZ UDPGothic のファイルをページに埋め込んで配る（Codex の代替案）。読み込みの仕組みとページの大きさが変わり、issue の「フォントの選び直しはしない」の外である。
  - 返答の文の欄だけを本文のフォントにする（Cursor の代替案）。issue の「返答の文の欄を等幅でなくする見直しはしない」に当たる。

### DJ-4 札（`.hp-tag`）の太さ（確定版の2つ目）

- 500 のままにする。札の英数字（`Q2`・`#216`・`ID:3`）は IBM Plex Mono の 500 で描かれ続け、日本語（`承認` など）は BIZ UDPGothic の 400 で描かれる。このことを `--font-mono` の注記に書く。
- 理由: 変更前も、札「承認」はヒラギノの W3（標準の太さ）で描かれていた（変更前の測定）。500 のままでも、札の日本語の太さの段階は標準のままで、変わるのは書体である。書体が変わると線の見え方は変わりうるので、見た目が同じだとは言わない。直す前と後の画面を PR に残し（DJ-6）、owner が見て判断する。
- 本文のフォントの決まり（400 と 700）との両立: 決まりは「規則の最初のフォントが読み込む太さを書く」と読む。札の規則の最初のフォントは IBM Plex Mono で、500 を読み込んでいる。BIZ UDPGothic は日本語の字だけを受け持つ控えで、その字はブラウザが近い 400 で描く。DJ-2 のテストもこの読み方で判定する。
- 棄却した案:
  - 札を 400 にする。英数字の札（`Q2` など）が、いまの見た目より細くなる。読み込みの IBM Plex Mono の 500 を外すかという、この issue の外の判断も生まれる。
  - 札を 700 にする。IBM Plex Mono の 700 を読み込んでいないので、読み込みを増やすか、ブラウザが作る太字に頼ることになる。issue の「フォントの選び直しはしない」に当たり、札の見た目も変わる。
  - 札の中身の種類（識別子か語か）で、`build.py` が class を分けて太さを変える（Codex と Cursor の代替案）。`build.py` の札を作る処理を変えることになる。日本語だけの札（`承認`）の描かれ方は推奨と同じ BIZ UDPGothic の 400 で、得られるのは日本語と英数字が混じる札の扱いだけである。そういう札はいまの語の表（`glossary.md`）と見本に無い。

### DJ-5 確かめ方（確定版の3つ目と5つ目）

- ブラウザが実際に使ったフォントを、CDP の `CSS.getPlatformFontsForNode` で要素ごとに取る（変更前の測定と同じ道具）。見た目の画面だけでは、BIZ UDPGothic とヒラギノの字形を見分けにくい（確定版の3つ目）。
- 見本は、変更前の測定と同じデータと本文で、ブランチのスキルと master のスキルの両方で作る。測る要素は、札（「承認」と英数字の札）・本文の2つの `code` と `pre`・返答の文の欄である。日本語の字は、札が2字・`code` が5字と4字・`pre` が9字・返答の文の欄が31字で、合わせて 51 字である。
- CDP はフォントごとの字数を返すので、日本語と英数字と記号が混じる要素では、どの種類の字がどのフォントに行ったかを字数だけでは決められない。そこで、同じ等幅の `pre` を、日本語だけ・英数字だけ・記号だけの3つ足して対照にする。
- 返答の文の欄は、字が入る内側の `div` を測る。欄が表示されていて、値が入っていること（いまの見本で 122 字）も確かめる条件にする。
- 見ること: 日本語の字がすべて BIZ UDPGothic で描かれること（51 字のうち 51 字）、英数字が IBM Plex Mono で描かれ字数が変わらないこと（確定版の5つ目）、矢印・数式の記号・丸や四角の記号が master と同じフォントで描かれること（DJ-3）。
- この確かめはテストにしない。`tests/` のブラウザのテストは外へ読みに行かないよう Google Fonts の読み込みを外して描いており、BIZ UDPGothic が読み込まれないからである。テストで外へ読みに行かせると、テストの結果がネットワークに左右される。設定の値と計算された値は DJ-2 のテストが守り、描いた字のフォントはこの単位で1回確かめて PR に残す。
- 測るコードは episode に写し、同じ手順で測り直せるようにする。

### DJ-6 画面を PR に残す方法（owner に問う）

- 推奨: 手元の `gh` を Homebrew で 2.99.0 以上に上げ（いまの手元は 2.93.0、Homebrew の stable は 2.106.1）、`gh pr comment <番号> --attach <画像>` で PR のコメントに画像を添付する。
- 理由: `gh` は 2.99.0（2026-09-01）から、issue と PR の本文とコメントに画像を添付する `--attach` を持つ（ゲート1 で確かめた）。GitHub の普通の添付になり、git の履歴に画像が入らない。PR の会話に残るので、PR を見る人がそのまま見られる。2.94.0 から 2.106.1 までのリリースの本文に「breaking」の語は無い。
- 要ること: owner の環境の `gh` を上げることになる。ほかのセッションも同じ `gh` を使うので、子が勝手には上げない。承認されたら、S5 で子が `brew upgrade gh` を実行し、`gh --version` で 2.99.0 以上を確かめてから添付する。添付が失敗したとき（権限の不足など）に使う代わりの方法も、ゲート3 で一緒に選んでもらう（推奨は次の「ブランチにコミットする」案）。切り替えたときは統括に知らせる。
- 画像は、直す前と後の2組で、それぞれ札と本文の `code`・`pre` を含む範囲と、返答の文の欄の範囲を切り出す（4枚の見込み）。画像は見本のデータを描いたもので、ほかのリポジトリの名前や作業層の中身は入らない。
- ほかの案:
  - `gh` を上げずに、画像をこのブランチに1つのコミットで足して PR の本文から SHA を含む URL で表示し、ready の前に消すコミットを足す（草稿の推奨）。環境を変えず、squash のマージで master に画像は入らない。ただし画像は PR のコミットの記録に残り、その URL がいつまで表示されるかは GitHub の決まりとして確かめられない（ゲート1 の Codex の指摘）。
  - owner の Chrome で PR のコメントの欄に画像を上げる。owner のログインしたブラウザを操作することになり、壊れやすい。
- 棄却した案:
  - GitHub Actions で画像を artifact に上げる（Cursor の代替案）。hub には workflow が無く（`.github/workflows` が無い）、artifact は期限で消える。
  - 画面を SVG で描いて PR に貼る（Cursor の代替案）。フォントの描かれ方を写せない。
  - 画像を PR に置かず、測ったフォントの名前の表だけを PR に書く。issue の完了の条件（画面を PR に残す）を満たさない。

## 確定版と issue の完了の条件の、step への対応

| 項目 | 当たる設計判断 | 当たる step |
|---|---|---|
| 完了の条件: `page.css` に太さの決まりの注記がある | DJ-1 | I1 |
| 完了の条件: テストを足したときは、本文のフォントの規則に 500 を書くとテストが落ちる | DJ-2（層1 の陽性対照の1つ目） | I2・GATE I2 |
| 完了の条件: 日本語を含む札と返答の文の欄の日本語が BIZ UDPGothic で描かれ、画面を PR に残す（DJ-5 は本文の `code` と `pre` も測る） | DJ-3・DJ-5・DJ-6 | I1・I3（A6）・GATE I3・S5（A7） |
| 完了の条件: html-one-pager の既存のテストが通る | — | GATE I1・GATE I2 |
| 確定版の1つ目: 本文の行番号が今の master では動いている | — | S1 で今の行番号に当て直した（episode の Step 0）。中身は同じで、直すものは無い |
| 確定版の2つ目: 札の日本語が 400 で描かれるのを受け入れるか、札の太さを変えるか | DJ-4 | I1（注記に書く）・S5（画面で見てもらう） |
| 確定版の3つ目: どのフォントで描いたかを「Rendered Fonts」にあたる情報で確かめる | DJ-5 | I3・GATE I3 |
| 確定版の4つ目: #744 と同じ `SKILL.md` の置き場と順番 | DJ-1 | なし（`SKILL.md` を直さない） |
| 確定版の5つ目（別モデル）: 英数字が IBM Plex Mono のまま描かれることを、混じる箇所で確かめる | DJ-5 | I3・GATE I3 |

## ゲート1（ゼロベース代替探索）

- 回し方: `so-compare --with codex,cursor`（`SO_TIMEOUT=480`）に、選択肢拡張のテンプレートで、DJ-2・DJ-3・DJ-4・DJ-6 の初期案と暗黙の前提と、測った事実を渡した。2レーンとも返った。
  - Codex: `gpt-6.2-sol`（設定から解決・観測値でない）・codex-cli 0.174.0・157 秒・`exit_code=0`・`tool_status=not_observed`。判定は **refuted**。
  - Cursor: `composer-2.5`（指定）・175 秒・`exit_code=0`。判定は **survived**（太さの検査の穴を既知の限界として読んだ）。
- 判定が分かれたので、反証の中身で決めた。Codex の DJ-2 の反例は、カスケードの決まりから成り立つ（ブラウザでは走らせていない）。Codex の DJ-6 の指摘は、`gh` のリリースの本文で確かめた（episode の Step 3）。どちらも草稿を変える。

| 指摘 | 出どころ | 採否 | どこに入れたか |
|---|---|---|---|
| 規則の中だけを見る検査は、別の規則がフォントだけを上書きすると本文のフォントの 500 を見逃す（`.hp-card-head .hp-tag { font-family: var(--font-body); }`）。親子の規則で `inherit` を使う形も同じ | Codex | 採る | DJ-2（層2 を足した・層2 の陽性対照） |
| `.hp-reply-text:focus { font-weight: 700; }` は本文の規則として通るが、等幅の欄に 700 を求める | Codex | 採る（限界として書く）。層2 はフォーカスした欄を描かないので、2つの層でも見えない | DJ-2（見えないもの） |
| `gh` 2.99.0 から PR とコメントに画像を添付できる。草稿の「`gh` には画像を上げる操作が無い」は手元の版に限る | Codex | 採る（推奨を変えた・リリースの本文で確かめた） | DJ-6 |
| SHA の URL がいつまで表示されるかは、`refs/pull` を根拠に断定できない | Codex | 採る | DJ-6（ほかの案の欠点） |
| 札の見た目が同じという根拠は、使ったフォントと字数の測定からは出ない | Codex・Cursor | 採る | DJ-4（太さの段階だけを言い、見た目は画面で判断） |
| `fonts.gstatic.com` の URL は `build.py` が許している | Codex | 採る（草稿の「書けない」を直した） | DJ-3（棄却の理由） |
| issue は「すぐ後ろ」、確定版は「後ろ」と書いている | Codex | 採る（草稿の誤りを直した） | DJ-3（確定版との関係） |
| `ui-monospace` が日本語の字を持つフォントに解決される環境では、日本語が BIZ UDPGothic に届かない | Codex | 採る（リスクとして書く） | DJ-3・リスク |
| フォントの名前を直接書いた規則や、`font-weight: var(--w)` が層1 を抜けうる | Cursor | 採る | DJ-2（層1 の決まりと陽性対照の6つ目・7つ目） |
| `font-family` と `font-weight` を別の規則に分けると、層1 が誤って落とす | Cursor | 採る（そのまま）。同じ規則に書く決まりを `--font-mono` の注記に書き、落ちたときの文で直し方が分かるようにする | DJ-2・注記 |
| 書き手の本文（`--body`）の CSS は見ない | Cursor | 採らない（issue の「やらないこと」のとおり） | 範囲の「入れないもの」 |

- 選択肢拡張で出た代替案と採否:

```text
DJ-2 太さの決まりの守り方
├── 初期案: 規則の中の font-family で判定する文字の検査 → 層1 として残す（フォントの名前の直書きと var() を落とす決まりを足した）
├── 代替A（Codex・探索漏れ）: 描いた要素の計算値を見る → 層2 として採用（描いた字のフォントと計算値を一緒に扱っていた）
└── 代替B（Cursor・隠れていた前提）: 描いた字のフォントまでテストで見る → 採らない。テストは BIZ UDPGothic を読み込まない
DJ-3 --font-mono の並び
├── 初期案: Menlo の後ろ → 採用
├── 代替C（Codex・隠れていた前提）: BIZ UDPGothic を同梱し unicode-range で日本語だけに向ける → 採らない。読み込みの仕組みが変わり issue の範囲の外
├── 代替D（Cursor）: local() と unicode-range → 採らない。試して error（local() は OS のフォントだけを指す）
└── 代替E（Cursor・範囲外）: 返答の文の欄だけ本文のフォント → 採らない。issue の「やらないこと」
DJ-4 札の太さ
├── 初期案: 500 のまま → 採用（見た目が同じとは言わず、画面で判断）
└── 代替F（Codex と Cursor・探索漏れ）: build.py が札の中身で class を分ける → 採らない。日本語だけの札の結果は同じ
DJ-6 画面を PR に残す方法
├── 初期案: ブランチにコミットし SHA の URL・ready の前に消す → ほかの案に下げた
├── 代替G（Codex・隠れていた前提）: gh を上げて --attach → 推奨にした（owner に問う）
├── 代替H（Cursor）: Actions の artifact → 採らない。workflow が無く、artifact は期限で消える
└── 代替I（Cursor）: SVG → 採らない。フォントを写せない
```

- SO の依頼文と生の出力は手元の作業層（git の対象外・揮発）に置いた。採否に要る中身は上の表と探索木に写した。

## 設計SO（ゲート2・弱・Codex と Cursor の2レーン）

- 回し方: `so-compare --with codex,cursor`（`SO_TIMEOUT=480`）に、ゲート1 を入れた plan・episode・照らす先のファイル（`page.css`・`status.css`・`template.html`・`build.py`・`tests/test_build.py`）・issue と確定版を渡し、事実と未検証の仮定を分けて検証させた。2レーンとも返った。
  - Codex: `gpt-6.2-sol`（設定から解決・観測値でない）・codex-cli 0.174.0・166 秒・`exit_code=0`・`tool_status=not_observed`。判定は **refuted**。
  - Cursor: `composer-2.5`（指定）・CLI 2026.12.04・163 秒・`exit_code=0`。判定は **survived**（層2 の等幅の除き方を書かないと、陽性対照と実装が両立しないという must を1つ挙げた）。
- 判定が分かれたので、反証の中身で決めた。Codex の反例（見本で描かないページでフォントだけを上書きする）は、規則を読めば成り立つ。この反例を受けて DJ-2 の層1 に「本文のフォントになる道を1つに絞る」決まりを足した。いまの CSS がこの決まりを満たすことと、見本の12ページで層2 と同じ判定が誤り0件になることを、作業層で確かめた（episode の Step 5）。取り込んだ plan は SO に当て直していない。弱い SO なので1周で進め、実装のコードは実装SO（ゲート4）で見てもらう。

| 指摘 | 出どころ・重さ | 採否 | どこに入れたか |
|---|---|---|---|
| `status.css` の規則でフォントだけを本文のフォントへ戻すと、層1 は通り、見本に状況のページが無いので層2 も通る。疑似要素（`::before`）でも同じ形を作れ、要素だけを集めると見えない | Codex・must | 採る | DJ-2（層1 の決まり・層2 の疑似要素と `map-status`・陽性対照の9つ目〜12個目） |
| episode の変更前の表の日本語は 47 字で、plan の 51 字と合わない。推奨の並びで札と返答の文の欄を測っていない | Codex・must | 採る。表に2つ目の `code`（4字）の行が抜けていた。推奨の並びで4か所を測り直し、51 字がすべて BIZ UDPGothic になった | DJ-3・DJ-5・episode の Step 5 |
| 層2 の測定の対象があいまい。既存は 58 の測定で、幅 1280px で JS が動く見本は10種類 | Codex・must | 採る（58 のすべてと、足す2つ。鍵の一覧をテストに書き、欠けたら落とす） | DJ-2（層2） |
| 層2 の等幅の要素の除き方を、セレクタでなく計算された最初のフォントで決める | Cursor・must | 採る | DJ-2（層2） |
| CDP はフォントごとの字数を返すので、混じる要素では字の種類ごとの行き先を決められない。返答の文の欄は表示と値の有無も条件にする | Codex・must の中 | 採る | DJ-5（対照の `pre`・欄の表示と値） |
| 層2 の対象に見本の本文が入る。書き手の本文を見ないという範囲との境目を決める | Codex・should | 採る（見本の本文は見る。書き手一般の本文は見ない） | DJ-2（層2） |
| 別の並びが承認されたときに、I1・A2・層1・A6 をそろえる条件が無い | Codex・should | 採る | DJ-3・I1 |
| 添付が失敗したときの代わりの方法を承認のときに決め、A7 を「PR の上で読める」にする | Codex・should・Cursor・should | 採る | DJ-6・A7 |
| A4 に両方の Python で `BrowserLayout` が走ったことと skip の数を記録する。A5 で `--body` の要る3件を書く | Codex・should | 採る | A4・A5 |
| 層2 の値は `layout()` と同じ時点（飛ぶ前）で取る | Cursor・should | 採る | DJ-2（層2） |
| 対応の表の「札と返答の文の欄」に、`code` と `pre` の測定が見えない | Cursor・should | 採る | 対応の表 |
| 層1 は `StickyBarCss` より読むファイルが多く、実装が重い | Cursor・should | 採る（一言書いた） | DJ-2（層1） |
| Menlo の後ろでどの環境でも日本語が届くとは言えない。保証する環境を書く | Codex・Cursor | 採る（受入で確かめるのは Chrome 158 の macOS と書いた） | DJ-3・リスク |

- SO の依頼文と生の出力は手元の作業層（git の対象外・揮発）に置いた。採否に要る中身は上の表に写した。

## 実装SO（ゲート4・弱・Codex と Cursor の2レーン）

- 回し方: `so-compare --with codex,cursor`（`SO_TIMEOUT=480`）に、承認した plan（6c2bdfc）・実装の差分・episode の Step 8 と Step 9・照らす先のファイル（`page.css`・`status.css`・`template.html`・`build.py`・`page.js`・`tabs.js`）を渡し、確認済みの事実と未検証の仮定を分けて、plan との食い違い・層1 の読み方の取りこぼし・層2 の誤判定・落ちたときの文を検証させた。2レーンとも返った。
  - Codex: `gpt-6.2-sol`（設定から解決・観測値でない）・codex-cli 0.174.0・166 秒・`exit_code=0`・`tool_status=not_observed`。判定は **refuted**。
  - Cursor: `composer-2.5`（指定）・CLI 2026.12.04・149 秒・`exit_code=0`。判定は **survived**（must は無し）。
- 判定が分かれたので、反証の中身で決めた。Codex の must の2つは、どちらもテストの実装の誤りで、DJ-2 が求めること（本文のフォントになる道を1つに絞る）を実装が満たしていなかった。反例を層1 の陽性対照に1つずつ足し、直した実装で期待した誤りが出ることを確かめた。直したのはテストの実装だけで、決まりと受入は変えていない（承認のあとの級は補正）。

| 指摘 | 出どころ・重さ | 採否 | どこに入れたか |
|---|---|---|---|
| 規則の中で `font-family: var(--font-mono)` のあとに `font: inherit` を書くと、層1 は等幅の規則と読むが、ブラウザはフォントを受け継ぎに戻し、そのあとの 500 が本文のフォントに付く | Codex・must | 採る | 層1 は、規則の中で最後に書いた `font-family` か `font` でフォントを決める。陽性対照の14個目 |
| 層1 の正規表現は、大文字の性質の名前・入れ子の規則を持つ規則の宣言・引用符の中の波括弧を取りこぼす。幅の条件の中の `:root` で `!important` を付けて `--font-mono` を定義し直すと通る | Codex・must | 採る | 層1 は、注記と引用符を飛ばし、波括弧を数えて規則ごとに宣言を分ける読み方にした。`--font-body` と `--font-mono` は、いちばん外の `:root` で、`!important` を付けずに1回だけ定義する。ブロックの外の文（`@import`）は落とす。陽性対照の15個目〜19個目 |
| 層2 は、本文のフォントの要素を1つも見なくても通る。`body` から本文のフォントを消すと、層1 も通る | Codex・should | 採る | 層2 は、測定ごとに本文のフォントの要素が1つ以上あることを見る。層1 は `body` の規則に `font-family: var(--font-body)` があることを見る（陽性対照の20個目）。フォントの名前は大文字と小文字を区別せずに比べる |
| 層2 の測定の一覧を、測る一覧（`runs`）から作ったので、測定を消すと検査からも消える。plan は鍵の一覧を書くと決めていた | Codex・should | 採る（episode の Step 8 の補正の2つ目を取り消した） | 層2 に、見るはずの測定の 55 組（見本・幅・JS を止めるか）を書き、測っていなければ落とす |
| 層2 が `body` 自身と `body::before` を集めていない。小数の太さで例外が出る | Codex・should・Cursor・nit | 採る | 層2 は `body` も集める。太さは小数として比べる |
| テストが読み込みの太さを固定しているのは、読み込みに従うという DJ-2 と食い違う。script の誤りの文に行が無い | Codex・should | 太さの固定は残す。`page.css` の注記が「400 と 700」と名指ししているので、読み込みを変えたら注記も直すよう止める（理由をテストに書いた）。行番号は採る | 層1 の `test_loads_and_stacks`・script の誤りの文 |
| `--font-mono` の行を空白まで含めて比べている | Cursor・nit | 採る | 読んだ定義の値で比べる |
| 新しい書き方（入れ子の規則など）では、層1 が取りこぼしうる | Cursor・should | 採る | 上の読み方で、入れ子の規則と引用符を読む |

- 層1 の陽性対照は、承認の版の12に、Step 8 で1つ（`page.js` で太さを指定する）、この SO で7つを足して20になった。受入の A3 の「12」は承認の版の数で、足した8つはどれも検査を強める向きである（記録）。
- 直したあとの実装は SO に当て直していない。弱い SO なので1周で進め、反例はすべて陽性対照としてテストに入った。
- SO の依頼文と生の出力は手元の作業層（git の対象外・揮発）に置いた。採否に要る中身は上の表に写した。

## ゲート表

| ゲート | 位置 | 中身 | 状態 |
|---|---|---|---|
| ゲート0（認識合わせ） | 着手前 | 確定版のコメントが brief の URL と一致 | 通過（統括が通した） |
| ゲート1（ゼロベース代替探索） | S2 | `predecision-exploration`・`so-compare` の選択肢拡張・Codex と Cursor | 通過（Codex は refuted・Cursor は survived。「ゲート1」節の表のとおり取り込んだ） |
| ゲート2（設計SO） | S2 | 弱・Codex と Cursor。plan と照らす先のファイルを渡す | 通過（Codex は refuted・Cursor は survived。「設計SO」節の表のとおり取り込んだ。取り込んだ plan は SO に当て直していない） |
| ゲート3（plan の承認・owner） | S2 のあと | DJ-6 の答え（失敗したときの代わりの方法を含む）を含めて、plan を owner が承認する。DJ-3 の並びと issue の本文の違いは、承認の要点に書く | 通過（2026-12-09・承認した plan の版は 6c2bdfc。DJ-6 は推奨の「gh を上げて添付する」） |
| GATE I1〜I3 | S3・S4 | 下のステップの各ゲート | 通過（episode の Step 8〜Step 10） |
| ゲート4（実装SO・テスト・Copilot） | S4〜S5 | 弱・Codex と Cursor。テストは2つの Python で通す。Copilot は1ラウンド | 実装SO は通過（Codex は refuted・Cursor は survived。「実装SO」節の表のとおり取り込んだ）。テストは2つの Python で 553 件。Copilot は S5 |
| ゲート5（episode の closure → owner のマージ） | S6 | closure・status をそろえて PR を ready にする | 未 |
| ゲート6（マージのあと） | 統括 | issue の close・sync・worktree の掃除 | 統括 |

## 受入

- A1: `page.css` の `--font-body` の前に、本文のフォントの太さを 400 と 700 に限ることと理由（BIZ UDPGothic が持つ太さと `template.html` の読み込み）の注記がある。`--font-mono` の前に、等幅のフォントの並びの理由（日本語は BIZ UDPGothic・記号は Menlo）と、等幅の規則の太さ（400 と 500・札の日本語は 400 で描かれる）の注記がある。
- A2: `--font-mono` の値が、DJ-3 の並び（`"IBM Plex Mono", ui-monospace, Menlo, "BIZ UDPGothic", monospace`）になっている。
- A3: 層1（`FontWeightCss`）と層2（`BrowserLayout` に足す検査）が、直したスキルで通る。層1 の陽性対照の12が、それぞれ期待した規則と値の誤りで落ちる。層2 の陽性対照のページが `.hp-tag` の 500 の誤りで落ち、ほかのすべての測定は落ちない。落ちた文を1つずつ読み、理由が壊した箇所と対応しているかを見る。部分ごとに戻した写しの表（値を戻すと落ちる・注記を戻しても落ちない）を PR に書く。
- A4: `tests/` が、`HP_REQUIRE_BROWSER=1` を立てて、Python 3.13 と `/usr/bin/python3`（3.9）の両方で通る。件数は変更前の 546 件に、足したテストの件数を足したものになる。両方の Python で `BrowserLayout` が飛ばずに走ったことを、`unittest` の出力の件数と skip の数（0）で記録する。
- A5: `examples/` の JSON の 12 件を、master とブランチのスキルで同じ引数（`--standalone --tmux off --now` を固定）で作り、HTML の差分が `page.css` の注記と `--font-mono` の行だけである。`grasp`・`map-tabs`・`map-status` は、同じ名前の `-body.html` を `--body` で渡す（渡さないと3件とも検証で止まる）。
- A6: DJ-5 の測定で、ブランチの見本の等幅の4か所の日本語の 51 字がすべて BIZ UDPGothic で描かれ、英数字が IBM Plex Mono で描かれる（字数が master と同じ）。字の種類ごとの対照の `pre` が、日本語は BIZ UDPGothic、英数字は IBM Plex Mono で描かれる。返答の文の欄は、表示されていて値が入っている状態で測る。DJ-3 で推奨を採ったときは、矢印・数式の記号・丸や四角の記号が master と同じフォントで描かれる。測った表を PR の本文に書く。
- A7: 直す前と後の画面（札・本文の `code` と `pre`・返答の文の欄）が、PR の上で開いて読める形で残っている。方法は DJ-6 で owner が選んだもの（推奨が失敗したときは、ゲート3 で選んだ代わりの方法）である。推奨のときは、`gh --version` が 2.99.0 以上で、PR のコメントに画像が添付され、ブランチの差分に画像が無い。

## ステップ

### S1: worktree・episode の枠・変更前の測定（完了）

- worktree を作り、episode の枠を置き、変更前のテストと描画を測った（episode の Step 0・Step 1・観測の節）。

### S2: plan を書き、ゲート1 と設計SO を通し、plan を draft PR に載せ、ゲート3 の問いを統括へ送って止まる

- ゲート1: `so-compare --with codex,cursor` に選択肢拡張のテンプレートで、DJ-2・DJ-3・DJ-4・DJ-6 の初期案と前提を渡す。結果をこの plan の「ゲート1」節に書いてから確定する（済み）。
- ゲート2: `so-compare --with codex,cursor` に、ゲート1 を入れた plan と照らす先のファイルを渡す。結果を「設計SO」節に書く（済み）。
- plan と episode をコミットし、push し、draft の PR を作る（本文は `Refs #715`）。
- ゲート3 の問いを `.oe/question-715-1.json`（統括のワークスペースの根）に書き、`build.py check` を通し、パスを統括へ `oe send` で送る。

### GATE 3: plan の承認（owner）

### S3: `page.css` を直す

- I1: `--font-body` と `--font-mono` の前に注記を置き、`--font-mono` の値を DJ-3 の並びにする（ゲート3 で別の並びが選ばれたら、DJ-3 に書いたとおり直す）。
- GATE I1: A1・A2・A5。今のテストが変わらず通る（546 件）。

### S4: テストを足し、ブラウザで確かめる

- I2: 層1 の `FontWeightCss` と、層2 の測る項目と検査と、`map-status` と陽性対照のページの測定を足す（DJ-2）。層1 の陽性対照の12をテストの中に置く。部分ごとに戻した写しに新しいテストを当て、表にする。
- GATE I2: A3・A4。
- I3: DJ-5 の測定（DJ-5 に書いた要素と、字の種類ごとの対照の `pre` のすべて）を、ブランチと master の見本で行い、画面を撮る。
- GATE I3: A6。
- 実装SO（ゲート4・弱・`so-compare --with codex,cursor`）。差分・測った表・陽性対照の結果を渡す。

### S5: PR に実装を足し、画面を残し、Copilot に1ラウンドだけ応じる

- I1〜I3 のコミットを push する。DJ-6 で推奨が選ばれたときは、`brew upgrade gh` を実行して `gh --version` を確かめ、`gh pr comment <番号> --attach <画像>` で画面を添付する。ほかの案が選ばれたときは、その方法で画面を PR に残す。PR の本文に測った表と部分ごとに戻した写しの表と、マージのあとにすること（統括が sync を実行する）を書く。
- `gh pr edit <番号> --add-reviewer @copilot` で依頼し、未返信のスレッドに1ラウンドだけ応じる（`copilot-review-response`）。再レビューは頼まない。
- GATE S5: A7。Copilot の未返信が 0。

### S6: episode を閉じ、plan・episode・PR の status をそろえて PR を ready にし、統括へ報告して止まる

- `episode-retrospective` で closure を書く。昇格の印を判定する。DJ-6 で「ブランチにコミットする」案が選ばれたときは、ready の前に画像を消すコミットを足し、PR の本文の画像が SHA の URL で表示されることを確かめる。
- マージ・worktree の掃除・issue の close はしない（ゲート6・統括と owner）。

## リスク・未確認事項

- DJ-3 の並べ方の差と、推奨の並びで日本語が BIZ UDPGothic に届くことは、Chrome 158（macOS）でだけ測った。Safari は `ui-monospace` を SF Mono に解決する見込みで、記号が SF Mono で描かれうるが、BIZ UDPGothic に移らないことは変わらない見込みである。Windows と Linux では測っていない。`ui-monospace` や Menlo が日本語の字を持つフォントに解決される環境があれば、その環境では日本語が BIZ UDPGothic に届かない（知られていない・測っていない）。
- BIZ UDPGothic はプロポーショナルな字幅なので、等幅の部分の日本語の括弧や句読点が、ヒラギノの全角より狭くなる（`「` が 15.5px から 7.75px）。本文の日本語と同じ字形と幅になるので、issue の目的どおりと読む。等幅の部分で日本語と英数字の桁がそろうことは、変更前も後も無い（日本語の字の幅は英数字の2倍でない）。
- BIZ UDPGothic は字の範囲ごとに分けて配られる。等幅の部分にだけ出てくる字があると、その範囲のファイルを1つ余分に取りに行くことがある。CSS の読み込みは増えない。
- 太字の中の `code` の英数字は、IBM Plex Mono に 700 が無いので、ブラウザが近い太さか作った太字で描く見込みである（前からの振る舞い・確かめていない・範囲外）。
- DJ-2 の2つの層でも、見本に無い組み合わせでブラウザの既定の太さ（`<strong>` の `bolder` など）が本文のフォントに当たる形と、等幅のフォントの要素の太さは見えない（DJ-2 の「見えないもの」）。層2 は Chrome が無い環境では飛ぶ（`HP_REQUIRE_BROWSER=1` を立てると落ちる）。
- 層1 の決まり（`var(--font-body)` は `body` の規則だけ）は、いまの CSS の形を決まりにしたものである。将来、等幅の部分の中で本文のフォントに戻したい規則が要るときは、テストが落ちるので、そのときに決まりを見直す。
- DJ-6 の推奨は owner の環境の `gh` を上げる。2.94.0 から 2.106.1 までのリリースの本文に「breaking」の語は無いが、ほかのセッションの `gh` の使い方への影響は確かめていない。`--attach` が手元の認証で動くかは、上げるまで確かめられない。
