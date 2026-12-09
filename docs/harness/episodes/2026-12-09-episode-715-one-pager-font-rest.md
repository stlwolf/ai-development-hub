---
id: "01M9D96SRW0JCJZWQ7V68BZPKG"
title: "#715 html-one-pager のフォントの残り（太さの決まりと等幅の部分の日本語）を片づける"
date: 2026-12-09
type: episode
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/715"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/715#issuecomment-7549477826"
    reason: "認識合わせの確定版"
  - type: derived_from
    ref: "docs/harness/plans/2026-12-09-plan-715-one-pager-font-rest.md"
    reason: "この episode が実行する plan"
tags: [skill, html-one-pager, font]
promotion:
  - subject: "等幅のフォントの並びでは、日本語のフォントを記号を持つフォントの後ろに置く"
    verdict: required
    ref: "本文: 観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る（2026-12-09 20:36）"
  - subject: "本文のフォントになる道を body の規則からの受け継ぎだけに絞り、2つの層のテストで守る"
    verdict: not-required
    ref: "本文: Step 4: ゲート1 を plan に取り込み、ゲート2 を回した（2026-12-09 20:52）"
  - subject: "札の太さを 500 のままにし、日本語が 400 で描かれるのを受け入れる"
    verdict: not-required
    ref: "本文: Step 2: plan の草稿を書き、ゲート1 を回した（2026-12-09 20:39）"
  - subject: "太さの決まりは page.css の注記にだけ書き、SKILL.md に書かない"
    verdict: not-required
    ref: "本文なし: 置き場の判断と理由は plan の DJ-1 にあり、本文の Step には書いていない"
  - subject: "検査が守る性質を、これから書かれる入力の書き方で作った反例で確かめる"
    verdict: not-required
    ref: "本文: Step 10: 実装SO で穴が見つかり、テストの読み方を直した（2026-12-09 21:22）"
  - subject: "all は拒否せず、フォントを受け継ぎに戻す宣言として数える"
    verdict: not-required
    ref: "本文: Step 12: Copilot のレビューも層1 の穴を2つ挙げ、直した（2026-12-09 21:32）"
---

# #715 html-one-pager のフォントの残り（太さの決まりと等幅の部分の日本語）を片づける

## なぜこの作業が始まったか

#686 の作業（PR #707）で `html-one-pager` の本文のフォントを BIZ UDPGothic に替えたとき、範囲の外として2つが残った。本文のフォントの太さを 400 と 700 に限る決まりがどこにも書かれていないことと、等幅のフォント（IBM Plex Mono）で描く部分の日本語が本文と違うフォントで描かれる見込みであることである。統括がこの2つを #715 として起票し、子に plan を任せた。

## この単位の入力

- brief: 統括 artifact-viewer の委譲の書面（gitignored の作業層）。終端は、plan を書いてゲート3（plan の承認）の問いを統括へ送ったところ。
- 認識合わせ: 確定版のコメント（上の related）。brief の URL と、`issue-intake` の手順で引いた最後の確定版の URL が一致することを確かめた（`confirmed`・見出し4つ）。
- 注入された knowledge item: 3件（`01M90S3SS4RKWYGJGREN12KZY5` 試しの見た目は描かれた値で確かめる・`01M50MBKVB6T9QCKEGB8ZG1SET` 文字列の検査は部分ごとに戻して確かめる・`01M00KCCHNMFPHP5HAGX2DZ1MK` 陽性対照は落ちた理由まで見る）。
- SO: 設計・実装とも弱。レーンは設計2・実装2（Codex と Cursor）。

## 作業の記録

### Step 0: 着手（2026-12-09 20:28）

- baseline: `origin/master` `bd4e2c9`。
- worktree: `wt switch --create 'fix/#715_one_pager_font_rest' --base master`。接頭辞は brief の例どおり `fix/` にした（足りなかった決まりと、意図と違うフォントで描かれる振る舞いを直す）。
- issue 本文の行番号は 2026-12-04 の master のもので、今の master では `.hp-tag` が `page.css:212`、その `font-weight: 500` が `:215`、返答の文の欄が `:387`、素の `pre` が `:368`、`--font-mono` が `:23` である。中身は確定版のとおり変わっていない。
- `font-weight` の宣言を数え直した。`page.css` と `status.css` で、本文のフォントの規則は 400 と 700 だけで、500 は等幅のフォントの `.hp-tag` の1か所だけだった。`build.py`・`page.js`・`tabs.js` には太さの指定が無い。
- 変更前のテスト: `canonical/skills/html-one-pager/tests/` を、ブラウザが無いときに落とす `HP_REQUIRE_BROWSER=1` を立てて `python3 -m unittest discover -s tests` で回し、Python 3.13.5 と `/usr/bin/python3`（3.9.6）の両方で 546 件が通った。

### Step 1: 変更前の測定と、差し替えの試し（2026-12-09 20:32）

- 見本: `examples/approve.json`（全体の承認のカードの札が「承認」）に、日本語を含む素の `code` と `pre` を置いた本文（`--body`）を足し、`--standalone --tmux off --now 2026-12-09T12:00:00+09:00` で作った。置き場は手元の作業層（gitignored）で、手元の HTTP で配り、Playwright が動かす Chrome 158（macOS）で幅 1280px で開いた。
- 測り方: Chrome の開発者ツールの「Rendered Fonts」と同じ情報を返す CDP の `CSS.getPlatformFontsForNode` を、要素ごとに呼んだ。返答の文の欄（`textarea`）は、字がブラウザの内側の shadow root の `div` にあるので、その `div` を引いて呼んだ。フォントが読み込まれるのを待ってから測った。
- 変更前（master と同じ CSS）の結果: 日本語の字は4か所ともヒラギノ角ゴ ProN W3（`HiraKakuProN-W3`・OS のフォント）で描かれ、英数字は IBM Plex Mono で描かれた。

| 部分 | 日本語の字 | 英数字 |
|---|---|---|
| 札「承認」（`.hp-tag`・太さ 500） | `HiraKakuProN-W3` が2字 | なし |
| 札「Q1」〜「Q3」 | なし | `IBMPlexMono-Medium` |
| 本文の `code`「設定の名前 payment.provider」 | `HiraKakuProN-W3` が5字 | `IBMPlexMono-Regular` が17字 |
| 本文の `pre`（2行） | `HiraKakuProN-W3` が9字 | `IBMPlexMono-Regular` が28字 |
| 返答の文の欄（「未回答」など） | `HiraKakuProN-W3` が31字 | `IBMPlexMono-Regular` が87字 |

- 差し替えの試し: 同じページに `--font-mono` を `"IBM Plex Mono", "BIZ UDPGothic", ui-monospace, Menlo, monospace` にする style を足して測り直すと、上の日本語の字はすべて `BIZUDPGothic-Regular` になり、英数字の字数とフォントは変わらなかった。札「承認」は、指定の太さが 500 のままで `BIZUDPGothic-Regular`（400）で描かれた。
- わかったこと: 変更前の札「承認」は、太さの指定が 500 でも、ヒラギノの W3（標準の太さ）で描かれていた。BIZ UDPGothic に替えても、札の日本語が標準の太さで描かれることは変わらない。札の太さをどうするかの判断（plan の設計判断）はこの結果を材料にする。

### 観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る（2026-12-09 20:36）

- 気づいたきっかけ: `--font-mono` の並びを変えると、IBM Plex Mono に無い字はすべて次の候補へ流れる。日本語のほかに、IBM Plex Mono（Google Fonts が配る5つの字の範囲）に無い記号があるかを確かめた。
- 測り方: Step 1 と同じページ（Playwright が動かす Chrome 158）に、等幅の `pre` を7つ（罫線・矢印・数式の記号・ギリシャ文字・丸や四角の記号・日本語の句読点・英数字）足し、`--font-mono` を3通りに替えて、CDP の `CSS.getPlatformFontsForNode` でフォントを、隠した `span` で1字の幅（15.5px の大きさ）を測った。

| 字 | master の並び | issue の並び（Plex Mono のすぐ後ろ） | Menlo の後ろに置く並び |
|---|---|---|---|
| 罫線（`├`・`│`・`└`・`─`） | IBM Plex Mono（9.3px） | IBM Plex Mono（9.3px） | IBM Plex Mono（9.3px） |
| 矢印（`→`・`⇒`・`←`） | Menlo（`→` は 9.34px） | BIZ UDPGothic（`→` は 15.5px） | Menlo（9.34px） |
| 数式の記号（`≤`・`≠`・`≥`） | Menlo（9.34px） | BIZ UDPGothic（15.5px） | Menlo（9.34px） |
| 丸や四角の記号（`✓`・`●`・`■` など7字） | Menlo が7字 | BIZ UDPGothic が6字・Menlo が1字（`●` は 15.5px） | Menlo が7字（9.34px） |
| ギリシャ文字（`α` など） | Menlo | Menlo | Menlo |
| 日本語と全角の句読点（12字） | ヒラギノ角ゴ ProN W3 | BIZ UDPGothic | BIZ UDPGothic |
| 英数字 | IBM Plex Mono | IBM Plex Mono | IBM Plex Mono |

- わかったこと: issue の並べ方（`"IBM Plex Mono", "BIZ UDPGothic", ui-monospace, Menlo, monospace`）では、等幅の部分の矢印・数式の記号・丸や四角の記号が、Menlo の半角の幅から BIZ UDPGothic の全角の幅に変わる。たとえば `code` の中の `a → b` の矢印が、いまの約 1.7 倍の幅になる。BIZ UDPGothic を Menlo の後ろ（`"IBM Plex Mono", ui-monospace, Menlo, "BIZ UDPGothic", monospace`）に置くと、日本語だけが BIZ UDPGothic に移り、記号は今のまま Menlo で描かれる。
- Menlo が無い環境（Windows・Linux）では、2つの並べ方の結果は同じになる見込みである（測っていない）。
- 日本語の括弧（`「`）は、どちらの並べ方でも BIZ UDPGothic のプロポーショナルな幅（7.75px）になり、ヒラギノの全角（15.5px）より狭くなる。本文の日本語と同じ字形と幅になるので、issue の目的（本文と同じフォントで描く）どおりである。
- 測ったブラウザは Playwright が動かす Chrome 158（macOS）である。このブラウザでは `ui-monospace` だけを指定した `pre` が Menlo でなくヒラギノ角ゴ ProN で描かれ、`ui-monospace` は解決されなかった。そのため上の表の記号は Menlo で描かれている。Safari は `ui-monospace` を SF Mono に解決する見込みで、そのときは記号が SF Mono で描かれうるが、Menlo の後ろの BIZ UDPGothic に移らないことは変わらない見込みである（Safari では測っていない）。

昇格の印: 等幅のフォントの並びに日本語のフォントを足すと、日本語でない記号まで並びの次の候補へ流れる。並べる位置は、記号を持つフォントの後ろにする

### Step 2: plan の草稿を書き、ゲート1 を回した（2026-12-09 20:39）

- plan の草稿を `docs/harness/plans/2026-12-09-plan-715-one-pager-font-rest.md` に書いた。設計判断は6つで、理由と棄却した案は plan の「設計判断」節にある。ここには、草稿を書いたときに迷ったところだけを残す。
- `--font-mono` の並び（plan の DJ-3）: issue と確定版は「IBM Plex Mono のすぐ後ろ」と書いているが、上の観測の節の結果から、推奨を「Menlo の後ろ」にした。issue の文と違う推奨なので、子が決めずにゲート3 で owner に問う。
- 札の太さ（plan の DJ-4）: 確定版の2つ目は「札の日本語が 400 で描かれるのを受け入れるか、札の太さを変えるか」を問うていた。Step 1 で、変更前の札「承認」も標準の太さ（W3）で描かれていたことが分かったので、受け入れる側に決め、owner には問わない。plan の承認のカードの要点に書く。
- 画面を PR に残す方法（plan の DJ-6）: hub はリポジトリに画像を1つも持っておらず（`git ls-files` の画像は 0 件）、これまでの PR #707・#709・#738 の本文にも画像は無かった。前例が無いので、推奨（ブランチにコミットして SHA の URL で出し、ready の前に消す）を決めたうえで owner に問う。

昇格の印: PR に画面の画像を残すときの置き方（ブランチにコミットして SHA の URL で出し、ready の前に消す）を、hub の決まりにするか

- ゲート1: `so-compare --with codex,cursor`（`SO_TIMEOUT=480`）に、選択肢拡張のテンプレートで DJ-2・DJ-3・DJ-4・DJ-6 の初期案と前提を渡した。依頼文は手元の作業層（gitignored）に置いた。

### Step 3: ゲート1 の答えを確かめた（2026-12-09 20:44）

- 2レーンとも返った。Codex は `gpt-6.2-sol`（設定から解決・codex-cli 0.174.0）で 157 秒・`exit_code=0`・`tool_status=not_observed`・判定は refuted。Cursor は `composer-2.5`（指定）で 175 秒・`exit_code=0`・判定は survived。生の出力は手元の作業層（gitignored）にある。
- 判定が分かれた。Cursor は、太さの検査の穴を「継承・本文・規則の分割による既知の限界」と読んで survived にした。Codex は、継承を使わなくても破れる反例を挙げて refuted にした。反例は `.hp-card-head .hp-tag { font-family: var(--font-body); }` を足す形で、既存の `.hp-tag` の 500 は等幅として通り、足した規則には太さが無いので検査は通るが、ブラウザでは本文のフォントに 500 を求める。カスケードの決まりから、この反例は成り立つと判断した（ブラウザでは走らせていない）。
- 指摘の事実を一次の材料で確かめた。
  - `gh` の画像の添付: `gh api repos/cli/cli/releases/tags/v2.99.0` の本文に「`--attach` で issue と PR の本文とコメントに画像を上げる」（`gh pr edit 456 --attach ./after.png`・`gh pr comment 456 --attach ./result.mp4`）があり、公開日は 2026-09-01 だった。手元の `gh` は Homebrew の 2.93.0 で、Homebrew の stable は 2.106.1 である。2.94.0 から 2.106.1 までの18件のリリースの本文に、「breaking」の語は無かった。plan の草稿の「`gh` には PR に画像を上げる操作が無い」は、手元の版に限った話で、誤りだった。
  - Google Fonts の別の URL: `build.py` の `ALLOWED_LOADS` は `https://fonts.gstatic.com/` も許している（`build.py` の「完成した HTML の外部の読み込み」の注記の下）。草稿の「フォントのファイルの URL はページに書けない」は言い過ぎで、正しくは「書けるが、版で変わる URL を誰が追うかの仕組みが要る」である。
  - Cursor の代替案（`@font-face` の `src: local("BIZ UDPGothic")` に `unicode-range` を付けて日本語だけに向ける）: 同じページで試すと、その `@font-face` の読み込みは `error` になり、日本語はヒラギノで描かれた。`local()` は OS に入っているフォントだけを指し、Google Fonts から読み込んだフォントは指さない。macOS には BIZ UDPGothic が入っていないので、この案は成り立たない。
  - issue と確定版の文: issue の本文は「IBM Plex Mono のすぐ後ろ」、確定版は「IBM Plex Mono の後ろ」と書いている（Codex の指摘のとおり）。草稿は両方とも「すぐ後ろ」と書いていたので直す。推奨の並べ方（Menlo の後ろ）は、確定版の文の範囲に入る。
- 採否は plan の「ゲート1」節に書く。

### Step 4: ゲート1 を plan に取り込み、ゲート2 を回した（2026-12-09 20:52）

- 採否の表と探索木は plan の「ゲート1」節に書いた。草稿から変えたのは3つである。
- 太さのテスト（plan の DJ-2）: 規則の文字を見る層に、描いた要素の計算された値を見る層を足した。Cursor は穴を既知の限界として survived にしたが、Codex の反例は継承を使わずに破れるので、限界として書くだけでは issue の完了の条件（本文のフォントに 500 を書くと落ちる）の趣旨に足りないと判断した。新しく Chrome を起動しなくて済むよう、既存のブラウザのテストが描いているページを使う。
- 画面を PR に残す方法（plan の DJ-6）: 推奨を「`gh` を上げて `--attach` で添付する」に替えた。草稿の推奨（ブランチにコミットして SHA の URL で出す）は、手元の `gh` の版を `gh` 全体のことと思い込んだ前提から出ていた。`gh` を上げると owner の環境が変わるので、ゲート3 の問いのカードで owner に聞く。
- `--font-mono` の並び（plan の DJ-3）: Step 2 では、issue と確定版の文と違うので別のカードで owner に問うつもりだった。確定版は「IBM Plex Mono の後ろ」と書いており、推奨（Menlo の後ろ）はその範囲に入ると分かったので、別のカードにはしない。issue の本文の「すぐ後ろ」との違いと理由は、承認のカードの要点に書く。記号の幅は見た目の選び方で、文で問うより、推奨で作った直す前と後の画面を見てもらうほうが判断しやすい。
- ゲート2: `so-compare --with codex,cursor`（`SO_TIMEOUT=480`）に、ゲート1 を入れた plan と照らす先のファイルを渡した。

### Step 5: ゲート2 の答えを確かめ、推奨の並びで測り直した（2026-12-09 20:55）

- ゲート2 は2レーンとも返った。Codex は refuted、Cursor は survived だった。レーンの記録と採否は plan の「設計SO」節に書いた。
- 訂正: Step 1 の変更前の表には、本文の2つ目の `code`（「承認 Q2 候補4」・日本語4字）の行が抜けていた。plan の「51 字」は、この4字を含めた数である。Codex がこの食い違い（表から数えると 47 字）を指した。抜けていた行は次のとおりである。

| 部分 | 日本語の字 | 英数字 |
|---|---|---|
| 本文の `code`「承認 Q2 候補4」 | `HiraKakuProN-W3` が4字 | `IBMPlexMono-Regular` が5字 |

- 推奨の並び（Menlo の後ろ）で、等幅の4か所を測った。Step 1 と同じページに、同じ等幅の `pre` を日本語だけ・英数字だけ・記号だけの3つ足して対照にした（CDP はフォントごとの字数を返すので、混じる要素では字の種類ごとの行き先を字数だけで決められないため）。

| 部分 | 変更前 | 推奨の並び |
|---|---|---|
| 札「承認」 | `HiraKakuProN-W3` が2字 | `BIZUDPGothic-Regular` が2字 |
| 札「Q1」〜「Q3」 | `IBMPlexMono-Medium` が2字ずつ | 変わらない |
| `code`「設定の名前 payment.provider」 | W3 が5字・Plex が17字 | BIZ が5字・Plex が17字 |
| `code`「承認 Q2 候補4」 | W3 が4字・Plex が5字 | BIZ が4字・Plex が5字 |
| `pre`（2行） | W3 が9字・Plex が28字 | BIZ が9字・Plex が28字 |
| 返答の文の欄（表示あり・値は 122 字） | W3 が31字・Plex が87字 | BIZ が31字・Plex が87字 |
| 対照の `pre`（日本語だけ） | — | BIZ が10字・Plex が2字（空白） |
| 対照の `pre`（英数字だけ） | — | Plex が29字 |
| 対照の `pre`（記号だけ `→ ≤ ● ✓ ■`） | — | `Menlo-Regular` が5字・Plex が4字（空白） |

- 1回目の測り直しは、`html` の要素の style 属性で `--font-mono` を替えようとしたが、計算された値が元の並びのままで効かなかった（理由は調べていない）。その結果は変更前の測り直しになり、日本語の 51 字がすべて W3 で描かれることを確かめる材料になった。2回目は `:root` に `!important` を付けた style を足して替え、計算された値が推奨の並びになったことを確かめてから測った。
- 太さのテストの決まり（plan の DJ-2）を直した。Codex の反例は、`status.css` の規則でフォントだけを本文のフォントへ戻すもので、規則の文字を見る層を通り、見本に状況のページが無いので描いた値を見る層も通る。描くページを足すだけでは、描かないページや状態で同じ穴が残る。そこで、本文のフォントになる道を `body` の規則からの受け継ぎだけに絞る決まりを、規則の文字を見る層に足した。いまの CSS は、`var(--font-body)` を `body` の規則にだけ書き、ほかの `font-family` はすべて `var(--font-mono)` で、`font:` は3か所とも `inherit` なので、いまの形をそのまま決まりにできる。
- 試した: 見本の JSON 12件をすべて作り（`grasp`・`map-tabs`・`map-status` は本文つき）、Chrome 158 で幅 1280px で開いて、表示されているすべての要素と `content` のある疑似要素の、計算された最初のフォントと太さを集めた。本文のフォントの要素の太さは 400 か 700 だけで、誤りは0件だった。等幅の要素は 400 と 500 だった。チェックボックスは最初のフォントが Arial（Chrome の既定）で、字を持たないので判定の外に置く。
- 採らなかったこと: 直した plan でゲート2 を回し直すこと。弱い SO なので1周で進めてよく、直した決まりは、いまの CSS と見本のページに当てて確かめた。実装のコードは実装SO（ゲート4）で見てもらう。

### Step 6: plan を draft の PR に載せ、ゲート3 の問いを書いた（2026-12-09 20:58）

- plan と episode をコミットし、draft の PR #753 を作った（本文は `Refs #715`）。
- ゲート3 の問いを、統括のワークスペースの作業層に判断ボードの形で書き、`build.py check` で誤りが無いことを確かめた。カードは2枚である。1枚目は画面を PR に残す方法（推奨は `gh` を上げて添付する）、2枚目は「この plan で実装に進むか」で、`--font-mono` の並びが issue の本文と違うことと札の太さを推奨の中身に書いた。
- 問いのパスを統括へ送り、答えを待つ。実装（plan の S3 から）は、ゲート3 を通ってから始める。

### Step 7: ゲート3 を通り、実装に入った（2026-12-09 21:03）

- 統括から、ゲート3（plan の承認）が通ったと届いた。owner は判断ボードで2件とも推奨どおりに答えた。画面は `gh` を上げて `--attach` で添付し、失敗したらブランチにコミットする案に切り替えて統括に知らせる。plan はこのまま進める。承認した plan の版は 6c2bdfc で、ブランチの head と一致することを確かめた。
- S3 から実装に入る。

### Step 8: page.css を直し、2つの層のテストを足した（2026-12-09 21:09）

- S3（I1）: `--font-body` と `--font-mono` の前に注記を置き、`--font-mono` を `"IBM Plex Mono", ui-monospace, Menlo, "BIZ UDPGothic", monospace` にした。見本の JSON 12件を master とブランチのスキルで同じ引数で作ると、HTML の差分は12件とも2つの注記と `--font-mono` の行だけだった（A5）。既存の 546 件は2つの Python で通った。
- S4（I2）: 規則の文字を見る class `FontWeightCss`（5件）と、`BrowserLayout` の描いた値を見る検査（2件）を足した。`HP_REQUIRE_BROWSER=1` で、Python 3.13.5 と 3.9.6 の両方で 553 件が skip なしで通った。
- 描いた値を見る検査は、60 の測定（既存の 58 と、`map-status` と陽性対照）を集めた。本文のフォント（BIZ UDPGothic）の太さは 400 と 700 だけで、500 は陽性対照のページの `span.hp-tag` の1組だけだった。
- 部分ごとに戻した写し: `--font-body` の注記だけを戻した写しと、`--font-mono` の注記だけを戻した写しでは、新しいテストは通った。`--font-mono` の値だけを戻した写しでは、`test_loads_and_stacks` と `test_skill_follows_the_rule` が落ちた（陽性対照も、並びの誤りが1件増えるので落ちた）。
- plan からの補正（記録）: 3つある。
  - 描いた値を集める要素に、表示されていない要素も入れた。表示を切り替える要素の値も見るためで、見る範囲が広がる向きである。
  - 測るはずの測定の一覧は、鍵を並べて書かず、絞る前の測定の一覧で回した。描けなかった見本は `result` が落とすので、測定が黙って抜けることは無い。
  - 規則の文字を見る層の陽性対照に、`page.js` で太さを指定する13個目を足した。

### Step 9: 直す前と後を、ブラウザが使ったフォントで測った（2026-12-09 21:11）

- 見本: `examples/approve.json` に、Step 1 の本文（2つの `code` と `pre`）と、字の種類ごとの対照の `pre`（日本語だけ・英数字だけ・記号だけ）を足した本文を渡し、master のスキル（bd4e2c9 から取り出したもの）とブランチのスキルで、同じ引数（`--standalone --tmux off --now 2026-12-09T12:00:00+09:00`）で作った。2つの HTML の差分は、`page.css` の注記と `--font-mono` の行だけである。
- 測り方: Step 1 と同じく、Playwright が動かす Chrome 158（macOS）で幅 1280px で開き、フォントの読み込みを待ってから、CDP の `CSS.getPlatformFontsForNode` を要素ごとに呼んだ。返答の文の欄は内側の `div` を測り、欄が表示されていて値が 122 字入っていることを確かめた。どちらのページでも、読み込まれたフォントは BIZ UDPGothic の 400 と 700、IBM Plex Mono の 400 と 500 だった。

| 部分 | master | ブランチ |
|---|---|---|
| 札「承認」 | `HiraKakuProN-W3` が2字 | `BIZUDPGothic-Regular` が2字 |
| 札「Q1」〜「Q3」 | `IBMPlexMono-Medium` が2字ずつ | 同じ |
| `code`「設定の名前 payment.provider」 | W3 が5字・`IBMPlexMono-Regular` が17字 | BIZ が5字・Plex が17字 |
| `code`「承認 Q2 候補4」 | W3 が4字・Plex が5字 | BIZ が4字・Plex が5字 |
| `pre`（2行） | W3 が9字・Plex が28字 | BIZ が9字・Plex が28字 |
| 返答の文の欄 | W3 が31字・Plex が87字 | BIZ が31字・Plex が87字 |
| 対照の `pre`（日本語だけ） | W3 が10字・Plex が2字（空白） | BIZ が10字・Plex が2字（空白） |
| 対照の `pre`（英数字だけ） | Plex が29字 | 同じ |
| 対照の `pre`（記号だけ） | `Menlo-Regular` が5字・Plex が4字（空白） | 同じ |

- わかったこと: 等幅の4か所の日本語 51 字（2・5・4・9・31）は、master ではすべてヒラギノの W3 で、ブランチではすべて BIZ UDPGothic で描かれた。英数字の字数とフォントは変わらず、記号は Menlo のままだった（A6）。
- 画面は、札「承認」のカードの見出し・本文の節・返答の文の欄を、master とブランチで2倍の解像度で撮った（6枚・手元の作業層）。
- 測るコードの要点（Playwright の `page` を受ける関数の中で動かす）:

```js
const client = await page.context().newCDPSession(page);
await client.send('DOM.enable'); await client.send('CSS.enable');
const { root } = await client.send('DOM.getDocument', { depth: -1, pierce: true });
const fontsOf = async (nodeId) => (await client.send('CSS.getPlatformFontsForNode', { nodeId })).fonts
  .map(f => f.postScriptName + ' x' + f.glyphCount);
// 札・本文の code と pre は、選び方で引いた要素をそのまま測る
const { nodeIds } = await client.send('DOM.querySelectorAll', { nodeId: root.nodeId, selector: '.hp-tag' });
// 返答の文の欄の字は、textarea の内側の shadow root の div にある
const { nodeId } = await client.send('DOM.querySelector', { nodeId: root.nodeId, selector: '#hp-reply-text' });
const { node } = await client.send('DOM.describeNode', { nodeId, depth: 2, pierce: true });
const div = node.shadowRoots[0].children.find(c => c.nodeName === 'DIV');
const inner = await client.send('DOM.pushNodesByBackendIdsToFrontend', { backendNodeIds: [div.backendNodeId] });
```

### Step 10: 実装SO で穴が見つかり、テストの読み方を直した（2026-12-09 21:22）

- 実装SO（ゲート4）は2レーンとも返った。Codex は refuted、Cursor は survived だった。レーンの記録と採否は plan の「実装SO」節に書いた。
- 失敗: Step 8 で書いた層1 は、CSS を正規表現で規則に分けていた。Codex の反例のうち、次の4つはすべて層1 を黙って通った。
  - 規則の中で `font-family: var(--font-mono)` のあとに `font: inherit` と `font-weight: 500` を書く形。層1 は最後の `font-family` だけを見て等幅の規則と読んだが、ブラウザでは `font: inherit` がフォントを受け継ぎに戻すので、500 が本文のフォントに付く。
  - 大文字の `FONT-FAMILY`。
  - 入れ子の規則（`&::before { … }`）を持つ規則の宣言。
  - 幅の条件の中の `:root` で、`!important` を付けて `--font-mono` を定義し直す形。
- なぜそう読んだか: いまの CSS の形（入れ子が無く、`font:` は `inherit` だけ）に合わせて読み方を作り、「いまの CSS をすべて拾えている」ことで足りると考えた。検査が守るのは、これから書かれる CSS である。いまの CSS をすべて拾えることは、この検査の目的には足りない。
- 直し方: 正規表現をやめ、注記と引用符を飛ばして波括弧を数え、規則ごとに宣言を書いた順に分ける読み方にした。フォントは、規則の中で最後に書いた `font-family` か `font` で決める。Codex の反例を、そのまま層1 の陽性対照に足した（14個目〜19個目）。`body` の規則から本文のフォントを消す形（20個目）も足した。
- 取り消し: Step 8 の補正の2つ目（見るはずの測定を書かず、測る一覧から回す）を取り消した。plan は「鍵の一覧をテストに書き、欠けたら落とす」と決めていて、Codex が指したとおり、測る一覧から作ると測定を消したときに検査からも消える。見るはずの 55 組を書き、幅を1つ減らした一時の写しで落ちることを確かめた。
- 層2 は、測定ごとに本文のフォントの要素が1つ以上あることも見るようにした。陽性対照のページで `body` のフォントを Georgia にした一時の写しで、この検査が落ちることを確かめた。
- 結果: `HP_REQUIRE_BROWSER=1` で、Python 3.13.5 と 3.9.6 の両方で 553 件が通った（件数は Step 8 と同じ。陽性対照は1つのテストの中の subTest なので件数は増えない）。部分ごとに戻した写しの結果は Step 8 と同じだった。`--font-body` の注記を戻した写しと `--font-mono` の注記を戻した写しでは新しいテストが通り、`--font-mono` の値を戻した写しでは `test_loads_and_stacks`・`test_skill_follows_the_rule`・陽性対照の20の subTest などが落ちた。
- 級: どれもテストの実装を DJ-2 の決まりに合わせる直しで、決まりと受入は変えていないので、補正とした。直したあとの実装は SO に当て直していない。

昇格の印: 検査の正しさを「いまの入力をすべて拾えている」で確かめない。検査が守るのはこれから書かれる入力なので、その書き方の文法（大文字・入れ子・引用符・宣言の順）で反例を作り、陽性対照に入れる。

### Step 11: 画面を PR に添付し、本文を書き直し、Copilot に頼んだ（2026-12-09 21:25）

- `brew upgrade gh` で `gh` を 2.93.0 から 2.106.1 に上げた（ゲート3 で owner が選んだ方法）。`gh pr comment --help` に `--attach` があることを確かめた。
- 2倍の解像度で撮った札の画面は、横に 2,300 ピクセルあって札が左の端に小さく写るだけで、違いが読めなかった。札「承認」と、比べるための札「Q1」を、見出しの左から 420px の幅で3倍の解像度で撮り直した。master の「承認」はヒラギノの W3、ブランチは BIZ UDPGothic の 400 で、字の形の違いが見える。
- `gh pr comment 753 --body-file … --attach …` で7枚を添付した。コメントの画像の URL は7つとも `image/png` を返し、ブランチの差分に画像は無い（A7）。
- PR の本文に、変更・測った表・部分ごとに戻した写しの表・ゲート・この PR の外に残すもの・マージのあとにすることを書いた。
- `gh pr edit 753 --add-reviewer @copilot` で頼んだ。依頼の一覧（`requested_reviewers`）には Copilot が出ないが、PR の時系列に `review_requested`（Copilot）が記録されている。

### Step 12: Copilot のレビューも層1 の穴を2つ挙げ、直した（2026-12-09 21:32）

- Copilot のレビューは2つのスレッドで、どちらも規則の文字を見る層1 が黙って通す形だった。
  - 入れ子の規則で `& { font: inherit; }` と書いて、外側の規則の `font-family: var(--font-mono)` を受け継ぎに戻し、そのあとに外側で `font-weight: 500` を書く形。Step 10 の読み方は入れ子の規則を外側の規則と分けて読むので、外側の宣言の順の中に入れ子の規則の位置が無かった。
  - `all: inherit` でフォントを受け継ぎに戻す形。層1 は `all` を見ていなかった。
- Step 10 の失敗と同じ型である。Step 10 で「これから書かれる CSS の文法で反例を作る」と書いたのに、その文法の中で入れ子の規則の位置と `all` を数えていなかった。反例を作る側（SO と Copilot）が、作る側の自分より多くの形を挙げた。
- 直し方: 入れ子の規則がフォントを決め直すとき（`font-family`・`font`・`all`）は、外側の規則の宣言の並びのその位置に印を置いて、宣言の順でフォントを決める。`all` は `font: inherit` と同じく、フォントを受け継ぎに戻す宣言として数える。拒否にしなかったのは、`all` がフォントを本文のフォントにする道は受け継ぎだけで、受け継ぎは `body` の規則からの道そのものだからである。
- 反例2つを陽性対照に足し、入れ子の規則のあとで等幅に決め直す形が誤りにならないことも陽性対照に入れた（層1 の陽性対照は23）。2段の入れ子の `all: unset` も落ちることを手元で確かめた。
- 結果: 2つの Python で 553 件が skip なしで通った。部分ごとに戻した写しの結果は Step 10 と同じだった。

## Closure（2026-12-09 21:36）

### tier の判定

heavy である。品質ゲートとして意図的に起動した外部レビュー（ゲート1・設計SO・実装SO の `so-compare`）を使い、実装の途中で検査の読み方を2度直し、自分の補正を1つ取り消した（`本文: Step 10: 実装SO で穴が見つかり、テストの読み方を直した（2026-12-09 21:22）`・`本文: Step 12: Copilot のレビューも層1 の穴を2つ挙げ、直した（2026-12-09 21:32）`）。棄却した案のある設計判断も6つある（plan の「設計判断」節）。

### 次の消費者

- 統括: マージのあとに `./scripts/sync.sh` を実行し、#715 を閉じるかを決める人である。することは PR の本文の「マージのあとにすること」と、plan のゲート表のゲート6 にある。
- 次に `page.css` や `status.css` に規則を足す人: 太さの検査が落ちたら、落ちた文と `page.css` の注記に直し方と理由がある。検査が読めない書き方（`@import` などのブロックの外の文）を足すときは、検査も広げる（`本文: Step 10: 実装SO で穴が見つかり、テストの読み方を直した（2026-12-09 21:22）`）。
- 次にフォントの並びを変える人: 記号の行き先が変わることは `本文: 観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る（2026-12-09 20:36）` と、knowledge item `01M9DCSC12XJDMBA7QENTHJ7QK` にある。

### 事実・失敗

- issue の本文の並べ方（IBM Plex Mono のすぐ後ろ）では、矢印・数式の記号・丸や四角の記号まで BIZ UDPGothic の全角の幅に変わることを、plan を書く前の測定で見つけた（`本文: 観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る（2026-12-09 20:36）`）。
- plan の草稿の太さの検査は、規則ごとに太さとフォントを見るだけだった。ゲート1 で Codex が、別の規則がフォントだけを本文のフォントへ戻す反例（`.hp-card-head .hp-tag { font-family: var(--font-body); }`）で破れることを示し、描いた値を見る層を足した（`本文: Step 3: ゲート1 の答えを確かめた（2026-12-09 20:44）`・`本文: Step 4: ゲート1 を plan に取り込み、ゲート2 を回した（2026-12-09 20:52）`）。ゲート2 では、同じ形を見本で描かない `status.css` の規則に書くと、足した層でも見えないことを示された。本文のフォントになる道を `body` の規則からの受け継ぎだけに絞る決まりを足した（`本文: Step 5: ゲート2 の答えを確かめ、推奨の並びで測り直した（2026-12-09 20:55）`）。
- 変更前の測定の表から、2つ目の `code` の行（日本語4字）が抜けており、plan の 51 字と合わなかった。設計SO が指し、訂正した（`本文: Step 5: ゲート2 の答えを確かめ、推奨の並びで測り直した（2026-12-09 20:55）`）。
- 推奨の並びで測り直す1回目は、`html` の style 属性で `--font-mono` を替えようとして効かなかった（`本文: Step 5: ゲート2 の答えを確かめ、推奨の並びで測り直した（2026-12-09 20:55）`）。
- plan の草稿の画面の残し方の推奨は、手元の `gh` の版を `gh` 全体のことと思い込んだ前提から出ていた。ゲート1 の指摘をリリースの本文で確かめて直した（`本文: Step 3: ゲート1 の答えを確かめた（2026-12-09 20:44）`・`本文: Step 4: ゲート1 を plan に取り込み、ゲート2 を回した（2026-12-09 20:52）`）。
- 規則の文字を見る検査の最初の版は、CSS を正規表現で規則に分けていて、実装SO の反例4つ（`font: inherit` をあとに書く・大文字の性質の名前・入れ子の規則・幅の条件の中の `:root`）を黙って通した。Step 8 で置いた補正の2つ目（見るはずの測定を書かない）は plan の要件を弱めていたので取り消した（`本文: Step 10: 実装SO で穴が見つかり、テストの読み方を直した（2026-12-09 21:22）`）。
- Step 10 で教訓を書いたあとも、Copilot が同じ層の穴を2つ（入れ子の規則の位置・`all`）挙げた（`本文: Step 12: Copilot のレビューも層1 の穴を2つ挙げ、直した（2026-12-09 21:32）`）。
- 札の画面を2倍の解像度でカードの見出しごと撮ったら、札が小さくて違いが読めず、切り出して撮り直した（`本文: Step 11: 画面を PR に添付し、本文を書き直し、Copilot に頼んだ（2026-12-09 21:25）`）。
- 部分ごとに戻した写しを作り直すとき、作業層の写しを変数で指して消すコマンドが、安全の検査で止められた。消さずに別の名前の写しを作って進めた（`本文なし: 作業層の写しを作る操作で、成果物に関わらないので本文に書かなかった`）。

### 決定と根拠

- 等幅のフォントの並びは、BIZ UDPGothic を Menlo の後ろに置いた。issue の本文の並べ方を棄却した理由は記号の幅で、確定版の「IBM Plex Mono の後ろ」の範囲に入る（`本文: 観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る（2026-12-09 20:36）`・`本文: Step 4: ゲート1 を plan に取り込み、ゲート2 を回した（2026-12-09 20:52）`）。
- 太さの決まりは、規則の文字を見る層と描いた値を見る層の2つで守り、本文のフォントになる道を `body` の規則からの受け継ぎだけに絞った。描くページを足すだけの案は、描かないページと状態に穴が残るので棄却した（`本文: Step 4: ゲート1 を plan に取り込み、ゲート2 を回した（2026-12-09 20:52）`・`本文: Step 5: ゲート2 の答えを確かめ、推奨の並びで測り直した（2026-12-09 20:55）`）。
- 札の太さは 500 のままにし、札の日本語が 400 で描かれるのを受け入れた。変更前も札の日本語は標準の太さで描かれていたからである（`本文: Step 2: plan の草稿を書き、ゲート1 を回した（2026-12-09 20:39）`）。
- 画面は `gh` を上げて `--attach` で PR のコメントに添付した。owner がゲート3 で選んだ（`本文: Step 7: ゲート3 を通り、実装に入った（2026-12-09 21:03）`）。
- `all` は拒否せず、フォントを受け継ぎに戻す宣言として数えた（`本文: Step 12: Copilot のレビューも層1 の穴を2つ挙げ、直した（2026-12-09 21:32）`）。
- 直したあとの plan と実装は、SO に当て直していない。弱い SO なので1周で進め、反例はすべて陽性対照に入れた（`本文: Step 5: ゲート2 の答えを確かめ、推奨の並びで測り直した（2026-12-09 20:55）`・`本文: Step 10: 実装SO で穴が見つかり、テストの読み方を直した（2026-12-09 21:22）`）。

### わかったこと

- `@font-face` の `src: local("BIZ UDPGothic")` は、Google Fonts から読み込んだフォントを指さない。OS に BIZ UDPGothic が無い macOS では読み込みが `error` になる（`本文: Step 3: ゲート1 の答えを確かめた（2026-12-09 20:44）`）。
- Playwright が動かす Chrome 158（macOS）は `ui-monospace` を解決しない（`本文: 観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る（2026-12-09 20:36）`）。
- `gh pr edit --add-reviewer @copilot` で頼んだあと、依頼の一覧（`requested_reviewers`）に Copilot は出ないが、PR の時系列には `review_requested` が残り、レビューも届いた（`本文: Step 11: 画面を PR に添付し、本文を書き直し、Copilot に頼んだ（2026-12-09 21:25）`）。

### 原則と蒸留シグナル

- フォントの並びにフォントを足すときは、狙った字のほかに記号の行き先も測る。収穫の基準（非自明・再発しうる・行動を変える）を満たし、既存の item の trigger に同じものが無いので、knowledge item `01M9DCSC12XJDMBA7QENTHJ7QK` に収穫した（`本文: 観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る（2026-12-09 20:36）`）。
- 検査が守る性質を、いまの入力をすべて拾えることで確かめない。これは既存の knowledge item `01M579XYN3N1XMP66YZGWHYWE2`（陽性対照の1つの欠陥への感度を、性質の守りと取り違える）に着地しているので収穫しない（`本文: Step 10: 実装SO で穴が見つかり、テストの読み方を直した（2026-12-09 21:22）`・`本文: Step 12: Copilot のレビューも層1 の穴を2つ挙げ、直した（2026-12-09 21:32）`）。
- decision・skill・rule への昇格は無い（下の「昇格の判定」）。

### 昇格の判定

- 「等幅のフォントの並びでは、日本語のフォントを記号を持つフォントの後ろに置く」は `required` である。層は knowledge item で、同じ PR に入れた（`docs/harness/knowledge/items/01M9DCSC12XJDMBA7QENTHJ7QK.md`）。decision にはしない。この並びの理由は `page.css` の `--font-mono` の注記にあり、テストが並びを止めるので、注記を読めば正しく扱える（ステップ1 の対象外）。覆すのも測り直しで決まる（Q2 に当たらない）（`本文: 観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る（2026-12-09 20:36）`）。
- 「本文のフォントになる道を body の規則からの受け継ぎだけに絞り、2つの層のテストで守る」は `not-required` である。決まりと理由は `page.css` の `--font-body` の注記とテストの落ちた文にあり、それを読めば正しく使える。棄却した案は plan の DJ-2 にある（`本文: Step 4: ゲート1 を plan に取り込み、ゲート2 を回した（2026-12-09 20:52）`）。
- 「札の太さを 500 のままにし、日本語が 400 で描かれるのを受け入れる」は `not-required` である。`page.css` の注記に書いてあり、変更前と後の測定で決まる確認である（`本文: Step 2: plan の草稿を書き、ゲート1 を回した（2026-12-09 20:39）`）。
- 「太さの決まりは page.css の注記にだけ書き、SKILL.md に書かない」は `not-required` である。置き場の判断で、理由は plan の DJ-1 にあり、次に `SKILL.md` を直す作業が見直せば済む（`本文なし: 置き場の判断と理由は plan の DJ-1 にあり、本文の Step には書いていない`）。
- 「検査が守る性質を、これから書かれる入力の書き方で作った反例で確かめる」は `not-required` である。既存の knowledge item `01M579XYN3N1XMP66YZGWHYWE2` に同じ教訓がある（`本文: Step 10: 実装SO で穴が見つかり、テストの読み方を直した（2026-12-09 21:22）`）。
- 「all は拒否せず、フォントを受け継ぎに戻す宣言として数える」は `not-required` である。理由はテストの注記と Copilot への返信にあり、CSS の決まりを読めば決まる確認である（`本文: Step 12: Copilot のレビューも層1 の穴を2つ挙げ、直した（2026-12-09 21:32）`）。

昇格の印は3つ置いた。1つ目は上の1件目、3つ目は上の5件目に当たる。2つ目（PR に画面を残す置き方を hub の決まりにするか）は、このブランチが直すスキルではなく PR の進め方についての判断なので、`promotion` のエントリにせず、下の follow-up に行き先を書いた。

### 注入された knowledge の観測

brief は3つの item を注入した（`01M90S3SS4RKWYGJGREN12KZY5`・`01M50MBKVB6T9QCKEGB8ZG1SET`・`01M00KCCHNMFPHP5HAGX2DZ1MK`）。3つとも `observations` に `#715` の `followed` を1件ずつ足した。

- `01M90S3SS4RKWYGJGREN12KZY5`: 値を書き換えるたびにブラウザが使ったフォントを測り、記号の行き先の変化を見つけて並びを変えた（`本文: 観測: issue の並べ方では、日本語でない記号まで BIZ UDPGothic に移る（2026-12-09 20:36）`）。
- `01M50MBKVB6T9QCKEGB8ZG1SET`: 変更を3つに分けて戻した写しで表を作った。ただし部分戻しでは、検査が守る性質の穴（大文字・入れ子・`all`）は見つからなかった。同じ item の #391・#450 の観測と同じ形である（`本文: Step 10: 実装SO で穴が見つかり、テストの読み方を直した（2026-12-09 21:22）`）。
- `01M00KCCHNMFPHP5HAGX2DZ1MK`: 陽性対照は落ちた組を期待の並びと完全に比べ、落ちた文の理由も別のテストで見た（`本文: Step 8: page.css を直し、2つの層のテストを足した（2026-12-09 21:09）`）。

### follow-up

- 書き手が本文（`--body`）の CSS に 500 を書いたときも、黙って 400 で描かれる。書き手への案内を `SKILL.md` に足すかは、統括への報告に候補として書く（plan の DJ-1 のとおり・実装しない）。
- PR に画面を残す置き方（`gh pr comment --attach`）を hub の決まりにするか: 統括への報告に書く。決めるのは統括と owner である。
- `gh` を Homebrew で 2.93.0 から 2.106.1 に上げた。owner の手元の環境の変更なので、統括への報告に書く。
- brief の採用 item に、trigger がこの作業に当たる `01M579XYN3N1XMP66YZGWHYWE2` が入っていなかった。item の選び方の材料として統括への報告に書く。
- Windows・Linux・Safari では測っていない。plan のリスクに、受入で確かめる環境は Chrome 158 の macOS だと書いたので、この単位では追わない。
- 見本に無い組み合わせで、ブラウザの既定の太さ（太字の見出しの中の `<strong>` の `bolder` など）が本文のフォントに当たる形は、規則の文字を見る層には見えず、描いた値を見る層も見本にあるときだけ見つける。plan の DJ-2 に限界として書いたので、この単位では追わない（`本文なし: plan の DJ-2 の「2つの層を合わせても見えないもの」にある`）。
- 描いていない状態（フォーカスした欄など）の等幅の太さは、2つの層のどちらでも見えない。plan の DJ-2 に限界として書いたので、この単位では追わない。
- `page.css` の2つの注記はテストで見ていない（部分戻しの表）。注記は人が読む理由で、値はテストが止めるので追わない。
- マージのあとの `./scripts/sync.sh`: 統括が行う（PR の本文）。
- plan への反映: 受入の A3 の「陽性対照の12」は承認の版の数で、実装で23（22個は誤りを期待し、1個は誤りが無いことを期待する）になった。DJ-2 の「テストに太さを直接書かない」も、実装SO で太さの固定を残すことにした。どちらも plan の「実装SO」節に理由があるが、A3 と DJ-2 からたどれなかったので、両方に「実装SO」節への注記を足した（記録・`本文なし: closure の外部チェックの指摘で足した`）。

### 証拠の置き場

- SO の依頼文と生の出力は、worktree の作業層（`tmp/715-font-rest/` の下・gitignored・揮発）にある。採否に要る中身は plan の「ゲート1」「設計SO」「実装SO」節に写した。
- ブラウザの測定の表は、本文の Step 5 と Step 9、PR の本文に写した。直す前と後の画面は PR のコメントに添付した（https://github.com/stlwolf/ai-development-hub/pull/753#issuecomment-7550876983）。
- 部分ごとに戻した写しと見本の HTML の写しは作業層にある。結果は本文の Step 8・Step 10・Step 12 と PR の本文に写した。

### closure の外部チェック

`so-compare --codex-only`（`SO_TIMEOUT=480`）で、closure の節だけを4点（失敗の選択的な省略・follow-up の行き先・揮発する場所だけを証拠にしていないか・ほかの文書の欠陥への反映）と、`promotion` の6件の対応を確かめた。Codex は `model_resolved=gpt-6.2-sol`（出所は config）・`cli_version=codex-cli 0.174.0`・183 秒・リトライなし・`exit_code=0`・`tool_status=not_observed` で返り、判定は refuted だった。依頼文と出力は worktree の作業層の `tmp/715-font-rest/so-closure/`（gitignored・揮発）にある。指摘は5つで、すべて採った。

- must: ゲート1 とゲート2 で見つかった検査の穴（別の規則がフォントだけを本文のフォントへ戻す形と、同じ形を見本で描かない `status.css` に書く形）が、「事実・失敗」に項目として無かった。項目を足した（`本文: 事実・失敗`）。
- should: plan の DJ-2 にある限界のうち、ブラウザの既定の太さが本文のフォントに当たる形に行き先が無かった。follow-up に「追わない」と理由を足した（`本文: follow-up`）。
- should: plan の受入の A3（陽性対照の12）と DJ-2（テストに太さを直接書かない）から、実装で変わったことをたどれなかった。両方に「実装SO」節への注記を足した（`本文: follow-up`）。
- should: 新しい knowledge item の「最初のフォントに無いすべての字を受け取る」は広すぎ、「issue を書いた人は記号の行き先を考えていなかった」は本文から確かめられなかった。前者を「前のフォントに無く、自分が持つ字」に直し、後者を issue の本文に書いてあることだけに直した。
- nit: `promotion` の4件目の `ref` が指す Step 2 には、置き場の判断が書いていなかった。`本文なし:` の印に替えた。

Codex は、PR の本文と添付の現物は見ていないと断っている。指摘を直したあとの closure は、Codex に当て直していない。closure と `promotion` が本文を指す印は、どれも同じファイルの見出しに1つずつあることを、直したあとにも機械で確かめた。

### status

stable・達成。issue の2つ（太さの決まりを `page.css` に書いてテストで止めることと、等幅の部分の日本語を BIZ UDPGothic で描くこと）は、どちらも PR に入った。brief の終端（PR が ready で、Copilot の未返信が0）に向けて、この節を書いた時点で PR を ready にする。
