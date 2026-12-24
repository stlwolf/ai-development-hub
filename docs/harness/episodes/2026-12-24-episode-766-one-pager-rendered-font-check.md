---
id: "01MAM904C8E5WWN3Z3YN6Z1R9S"
title: "#766 ブラウザが実際に描いたフォントを測る検査を html-one-pager に入れる"
date: 2026-12-24
type: episode
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/766"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/766#issuecomment-8036876234"
    reason: "認識合わせの確定版"
  - type: derived_from
    ref: "docs/harness/plans/2026-12-24-plan-766-one-pager-rendered-font-check.md"
    reason: "この episode が実行する plan"
  - type: reference
    ref: "docs/harness/episodes/2026-12-09-episode-715-one-pager-font-rest.md"
    reason: "測り方の出どころ。Step 1・Step 9 と、記号の行き先の観測の節を使う"
tags: [skill, html-one-pager, font, test]
promotion: []
---

# #766 ブラウザが実際に描いたフォントを測る検査を html-one-pager に入れる

## なぜこの作業が始まったか

#715 で等幅の部分の日本語のフォントを直したとき、ブラウザが実際に使ったフォントを測る script を書いて確かめた。その script はリポジトリに入らなかったので、次にフォントの並びを変える人は同じ確認を手でやり直すことになる。2026-12-10 に owner が「検査に入れる」を選び、#766 になった。

## この単位の入力

- 認識合わせの確定版（2026-12-24）。フォントは Google Fonts から読み込むと owner が決めた。
- 注入された knowledge item 5件: `01M9DCSC12XJDMBA7QENTHJ7QK`（記号の行き先も測る）・`01M90S3SS4RKWYGJGREN12KZY5`（描かれた値を基準にする）・`01M9B8RWP28K674SXPHFNPSFCR`（測れる状態で測る）・`01M9ASJX8TZSRZZT8GQKF2F3MC`（別の経路を試す）・`01M00KCCHNMFPHP5HAGX2DZ1MK`（対照が落ちた理由まで見る）。

## 記録

### Step 0: 認識合わせの前に、測れるかを手元で試した（2026-12-24）

- 気づいたこと: いまのブラウザの検査（`BrowserLayout`）は、Google Fonts のリンクを消し、`--host-resolver-rules` で外への通信を止めてから測る。macOS に BIZ UDPGothic は入っていないので、issue の「扱いは `BrowserLayout` と同じ」をそのまま当てると、日本語はいつも別のフォントで描かれ、検査が成り立たない。フォントの用意のしかたを、認識合わせの問いの1つにした。
- 元の script は手元に無かったが、#715 の episode の Step 9 にある「測るコードの要点」で足りた。`--dump-dom` では CDP を呼べないので、Chrome を `--remote-debugging-pipe` で起こし、標準の Python だけでパイプに JSON を流した。Playwright も WebSocket のパッケージも要らなかった。
- 見本は `examples/approve.json` に、日本語を含む `code` と `pre` を足したものである。日本語の字は、いまの並びでは4か所とも BIZ UDPGothic で描かれ、並びから外した写しではすべて別のフォントになった。

| 測ったもの | 札「承認」 | `code` | `pre` | 返答の文の欄 |
|---|---|---|---|---|
| 日本語の字数（文字の範囲で数えた） | 2 | 5 | 5 | 31 |
| いまの並び: BIZ UDPGothic の字数 | 2 | 5 | 5 | 31 |
| 並びから外す: BIZ UDPGothic の字数 | 0 | 0 | 0 | 0 |
| IBM Plex Mono の直後に置く: BIZ UDPGothic の字数 | 2 | 5 | 8（記号の3字が移った） | 31 |

- 並びから外したときに代わりに使われたフォントは、Chrome 145（Playwright の headless shell）でヒラギノ角ゴ W3、Chrome 159（Google Chrome）で Osaka だった。#715 の Chrome 158 では `HiraKakuProN-W3` だった。名前を決め打ちにした検査は、Chrome を上げると壊れる。
- 1ページの測定は1〜2秒だった。

### Step 1: 確定版を受けて、読み込めないときの見分け方を試した（2026-12-24）

- 予想と違ったこと: フォントの名前や太さを間違えると Google Fonts が 400 を返すと思っていたが、どちらも 200 が返った（`BIZ+UDPGothik`・`wght@400;500`）。無いフォントは黙って抜ける。通信の成否だけでは指定の誤りを見つけられないので、「CSS は届いたのに BIZ UDPGothic の定義が0件」で見分ける。
- 通信を止めると、CSS の要求が `net::ERR_NAME_NOT_RESOLVED` で失敗し、フォントの定義は0件になった。CSS の要求の結果を一緒に見れば、指定の誤りと区別できる。

| ページ | CSS の要求 | BIZ UDPGothic の定義（読み込み済み／全部） |
|---|---|---|
| いまのページ | 200 | 42／248 |
| 読み込みの指定から BIZ UDPGothic を消す | 200 | 0／0 |
| 読み込みの指定の行ごと消す | 要求が無い | 0／0 |
| 通信を止める | 失敗（`ERR_NAME_NOT_RESOLVED`） | 0／0 |

- `font-family: Menlo, serif` の1字を測ると、Menlo がある環境かを同じ方法で見分けられた。

### Step 2: worktree を作り、変更前を測った（2026-12-24 23:58）

- baseline: `origin/master` `9b0810c0`。worktree は `wt switch --create 'feature/#766_rendered_font_check' --base master`。接頭辞は、issue の種別（`enhancement`）に合わせて `feature/` にした。
- 変更前のテスト: `HP_REQUIRE_BROWSER=1` で、Python 3.13.5 と `/usr/bin/python3`（3.9.6）の両方で 581 件が通った（skip は 0）。
- 開いている PR #864（C4 の図）が同じ `test_build.py` と `SKILL.md` を触っている。変える行は、この作業で足す場所（`BrowserLayout` の後ろ・「コマンド」節）と重ならない。

### Step 3: ゲート1 を回し、判定の決め方を変えた（2026-12-25）

- plan の草稿を、選択肢拡張のテンプレートで Codex と Cursor に渡した。Cursor は2回とも「Authentication required」で終わり、返らなかった。`agent status` は「Login successful」と出すので、状態の表示だけでは使えるかが分からない。書面のとおり Claude のレーンに替えた。
- 2レーンとも refuted だった。直した点と理由は plan の「ゲート1」節の表にある。ここには、草稿がどこで間違えていたかを残す。
  - 草稿の合否は「BIZ UDPGothic の字数が日本語の字数と等しい」だった。CDP の値が字ごとでなくフォントごとの合計だと知っていたのに、合計が相殺される形を考えていなかった。内訳の全体（BIZ UDPGothic と IBM Plex Mono の字数）を合わせる形に直し、いまの並びでは4か所とも一致し、外した写しでは4か所とも合わないことを測った。
  - 草稿の陽性対照は、4か所が全部落ちる形しか持たなかった。これでは「1字以上」とだけ見る弱い検査でも通る。1字だけを別のフォントにする写しを足した。
  - 草稿は、指定の誤りを通信のあとでしか見なかった。通信の無い環境では先に「読み込めない」に当たって飛ぶので、owner の決定（指定が消えたら落とす）を満たさなかった。
- Step 1 の記述の訂正: 「名前や太さを間違えても 200 が返る」は、有効な指定がほかに残っているときだけだった。残らないとき（`family=BIZ+UDPGothic:wght@500` だけ・無い名前だけ）は 400 が返る。
- 草稿が「未確認の仮定」としていた3つを測った。

| 仮定 | 測った結果 |
|---|---|
| 返答の文の欄まで待てる | 読み込みが終わった時点で欄は表示され（高さ 140px）、値は 122 字入っていた。読み込み中の定義が 0 件の状態が3回続くまで約 0.3 秒だった |
| ページを順に測っても混ざらない | 2ページ目の CSS とフォントはキャッシュから返ったが、要求の結果は 200 と記録された。BIZ UDPGothic を指定から消したページの定義は、前のページのあとでも 0 件だった |
| フォントのファイルだけが取れない形を見分けられる | `fonts.gstatic.com` だけを止めると、CSS は 200、定義は 248 件で、43 件が失敗の状態になった |

- 入れ子の要素（`<pre><code>…</code></pre>`・`span`）の字は、親の要素を測っても数えられた。Claude のレーンの「直下の文字だけを数えるはず」という推測は、Chrome 145 では違った。

昇格の印: 合計で合否を決める検査は、欠けと余りが相殺される形で通る。測る対象を1種類の字だけにするか、内訳の全体を合わせる

### Step 4: 設計SO を回し、足しすぎた条件を外した（2026-12-25）

- Codex と Claude の2レーンに当て、どちらも refuted だった。採否は plan の「設計SO」節の表にある。
- 取り消し: Step 3 で入れた「IBM Plex Mono の字数まで合わせる」を外した。相殺を防ぐために入れたが、英数字のフォントを変えただけのページも落とすようになり、確定版の合否（BIZ UDPGothic かどうか）を越えていた。相殺は、見本の `code` と `pre` を日本語だけにすれば、条件を足さずに防げる。穴を条件の追加でふさごうとして、測る対象を選び直すことを考えていなかった。
- 状態の見分け方の順番も直した。Step 3 の表は、Chrome や CDP が途中で切れると要求の記録が空になることを数えておらず、測定の失敗が「指定の誤り」や「読み込めない」に化けた。確定版が見分けるよう求めた4つのうちの1つが、ふだんの実行で黙って飛ぶところだった。
- `build.font_loads` が最初の1本のリンクだけを文字で探すことを、関数を読んで確かめた。

昇格の印: 失敗を種類ごとに見分ける検査では、観測そのものの失敗を最初に当てる。観測が欠けると、ほかの種類の「無い」「終わらない」に見える
