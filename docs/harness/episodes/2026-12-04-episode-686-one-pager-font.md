---
id: "01M8YGFYTPTGFT7H2B7TMAJ6VN"
title: "#686 html-one-pager の本文のフォントを BIZ UDPGothic に替える"
date: 2026-12-04
type: episode
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/686"
    reason: "本 episode の作業対象（owner が方針を承認した計画と、2026-12-02 の補足）"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/707"
    reason: "この単位の PR"
tags: [skill, html-one-pager, font]
---

# #686 html-one-pager の本文のフォントを BIZ UDPGothic に替える

## なぜこの作業が始まったか

2026-11-27 に、調査の報告を読み物のページにする試しの中で本文のフォントを4つ見比べ、owner は BIZ UDPGothic が読む気の起きる中間の書体だと判断した。そのあと見本の判断ボードを BIZ UDPGothic で見て「読みづらいところは無い。全部そろえてよい」と決めたので、`html-one-pager` が作るページの本文のフォントを IBM Plex Sans JP から BIZ UDPGothic に替える。BIZ UDPGothic には太さが 400 と 700 しか無いので、中間の太さ（500）の指定も標準か太字に寄せる。

## この単位の入力

- brief: 統括の委譲の書面（gitignored の作業層）。owner が方針を承認した見た目の小さな直しなので、認識合わせと plan は省く。設計SO も省き、実装SO（弱・Codex 1レーン）と Copilot 1ラウンドとテストは通す。
- scope: `template.html` のフォントの読み込み、`page.css` の `--font-body`、本文のフォントに当たる `font-weight: 500`、見本の作り直し（作業層に置き、artifact には公開しない）。申し送りとして、`SKILL.md` の「artifact に公開したページは1枚だけで、ほかのファイルを解決しない」という文を、Artifact の道具の説明に照らして直す（確かめきれなければ直さずに報告する）。
- 境界: 凍結した過去の文書の IBM Plex の名前は直さない。調査の報告の読み物の形（#687）は扱わない。配布先の実物を直接編集しない。sync を実行しない。
- 注入された knowledge item: 0件（統括が候補 104 件を見て採用なしとした）。

## 作業の記録

### Step 0: 着手（2026-12-04 02:51）

- baseline: `origin/master` `d6b2c24`。
- worktree: `wt switch --create 'ui/#686_one_pager_font' --base master`。接頭辞は `branch-naming` の表の「UI・表示に関わる変更」に当たる `ui/` にした。過去の `html-one-pager` の変更は部品を足すものだったので `feat` だったが、この単位は見た目だけを変える。
- 変更前のテスト: `canonical/skills/html-one-pager/tests/` を `python3 -m unittest discover -s tests` で回し、Python 3.13.5 と `/usr/bin/python3`（3.9.6）の両方で 526 件が通った。
- 変更前の描画: `examples/` の JSON 12 件を、`--tmux off --now 2026-12-04T12:00:00+09:00` を付けて、断片（artifact に公開する形）と `--standalone` の両方で作った（24 件。本文の HTML がある見本は `--body` を付けた）。置き場は手元の作業層（gitignored）で、比べた結果の要点は Step 3 に書く。
- Google Fonts の CSS を `family=BIZ+UDPGothic:wght@400;700&family=IBM+Plex+Mono:wght@400;500` で取り、BIZ UDPGothic の `font-weight: 400` と `700` の宣言が 124 件ずつ返ることを確かめた（2026-12-04 02:51 ごろ・HTTP 200）。

### Step 1: フォントの読み込みと太さを直した（2026-12-04 02:54）

- `template.html` の Google Fonts の読み込みを `family=BIZ+UDPGothic:wght@400;700` に替え、`page.css` の `--font-body` の先頭を `"BIZ UDPGothic"` にした。後ろの代わりのフォント（Hiragino Sans・Noto Sans JP・system-ui）は残した。
- `font-weight: 500` は、いまの master で数え直して `page.css` に8か所あった（issue の数と同じ）。`status.css`・`page.js`・`tabs.js`・`build.py` には無かった。見本の本文の HTML（`grasp-body.html`・`map-tabs-body.html`）にも 500 が2か所あるが、どちらも等幅のフォントの指定と組なので触らない。
- 8か所のうち1か所（カードの札 `.hp-tag`）は等幅の IBM Plex Mono で、読み込みに 500 があるので残した。残りの7か所を次のように寄せた。

| 場所（class） | 前 | 後 | 理由 |
|---|---|---|---|
| 選んだ選択肢のボタン（`.hp-opt[aria-pressed="true"]`） | 500 | 700 | issue の指定。選んでいることが色に加えて太さでも分かる |
| 選んでいないタブの名前（`.hp-tab`） | 500 | 400 | 選んだタブの名前（もとから 700）との差を残す |
| 表の見出し（`.hp-table th`） | 500 | 400 | issue の指定。色（灰色）と大きさ（12px）で区別が付いている |
| 素の表の見出し（`--body` の中の `th`） | 500 | 400 | 上と同じ部品の見た目なのでそろえる |
| 推奨の選択肢の名前（`.hp-rec-choice`） | 500 | 400 | 直前に緑の「推奨」の札があり、それで推奨の行と分かる。太字にすると、すぐ上のカードの題（16px・700）と強さを争う |
| 畳んだカードの答え（`.hp-fold-ans`） | 500 | 400 | 畳むのは答えたカードを退かせるためで、太字にすると未回答のカードより目立つ。答えは本文の色で、周りの灰色の文と色で区別が付いている |
| タブの横の件数（`.hp-tab-n`、「回答待ち 3 件」） | 500 | 400 | 11px の日本語は太字にすると字画が詰まって読みにくい。枠と背景の色で目立っている |

- 決め方の軸: 太さの指定が 500 のままでも、BIZ UDPGothic の 400 と 700 だけを読み込んだページでは、ブラウザが 400 で描く（CSS の太さの合わせ方では、500 が無いときは 500 未満を下へ探す）。前の統括の試しの写しはフォントの名前だけを替えたものなので、owner が「読みづらいところは無い」と判断した見本では、この7か所はすべて 400 で描かれていたことになる。issue が太字を指定した選んだボタンのほかは、owner が見て判断した見た目を保つ 400 を既定にした。
- 描いた結果で確かめた: Playwright でブランチの見本 `board-tabs.html` を開き、`document.fonts` で BIZ UDPGothic の 400 と 700 と IBM Plex Mono の 400 と 500 が読み込まれたことと、上の7か所の計算された太さを確かめた。選択肢を1つ押して、ボタンが太字になること、畳んだカードの答え・タブの帯・見取り図の状況の表が崩れないことを画像で見た（画像は手元の作業層に置き、コミットしない）。

昇格の印: 本文のフォントには 400 と 700 しか無いので、500 などほかの太さを書いても黙って 400 か 700 で描かれる。この制約をスキルの CSS かテストに残すかは、この単位の範囲外として報告に書く

### Step 2: SKILL.md の「artifact に公開したページは1枚だけ」の文を直した（2026-12-04 02:54）

- 申し送りの文は `SKILL.md` の「書くときの注意」節の601行目にあり、「artifact に公開したページは1枚だけで、ほかのファイルを解決しない」と書いていた。
- このセッションで読めた Artifact の道具の説明（ファイルから公開する道具 `publish_files` の説明と、`guide` の `pages` の項）に当てた。`pages` の項には「ファイルから公開したページは、自分のファイルを相対のパスで読み込める」と「どちらの公開の仕方でも、artifact のほかのファイルは残って配信され続ける」がある。`publish_files` の説明には「出し直しは名前を挙げたファイルだけを変え、ほかは残して配信する」とある。元の文は、この2つの点で事実と違っていた。
- 決まり（`--body` の本文で相対のパスを使わない）は変えず、理由を事実に合わせた。このスキルは1枚の HTML を作り、ページ1枚だけを公開するので、相対のパスで指した先は無いか、前の版に残った古いファイルになる、という形にした。
- 道具の実際の振る舞いは、公開して確かめていない（brief で artifact への公開をしない境界がある）。根拠は道具の説明の文までである。

### Step 3: 確かめ（2026-12-04 02:54）

- テスト: 変更後も Python 3.13.5 と `/usr/bin/python3`（3.9.6）の両方で 526 件が通った。変更前と同じ件数である。
- master とブランチの描画の比べ: 見本の JSON 12 件を、断片と `--standalone` の両方で、同じ `--tmux off --now 2026-12-04T12:00:00+09:00` で作って比べた。24 件のどれも、`diff` の差分の行は 18 行（変わった行が9行で、前と後で1回ずつ数える）で、中身はフォントの読み込みの行1・`--font-body` の行1・太さの行7だけだった。タブの CSS はタブの無いページにも埋め込まれるので、タブの2か所の太さはすべてのページの差分に出る。
- 残った `font-weight: 500` は、等幅のフォントの `.hp-tag` の1か所だけである。
- 見本: 判断ボード（`board.json`・`board-tabs.json`）と、状況の部品のある見取り図（`map-status.json` と `map-status-body.html`）を `build.py check` に通し（3件とも「誤りは無い」）、ブランチのスキルで `--standalone --tmux off` で作って、統括のワークスペースの作業層（gitignored）に置いた。artifact には公開していない。

### Step 4: 実装SO（2026-12-04 02:57）

- 弱 SO・Codex 1レーン（`so-compare --codex-only`）。答えたモデルは `gpt-6.1-sol`（`~/.codex/config.toml` の既定）、codex-cli 0.172.0、90 秒、`exit_code=0`・`timeout_status=success`・`tool_status=not_observed`。依頼文には差分の読み方・確かめた事実・未検証の仮定（7か所を 400 にしても色・札・枠で区別が付く）・検証してほしい5点を書き、作業層の中身とほかのリポジトリの名前は入れなかった。
- 答えは5点とも「指摘無し」（must・should・nit とも0件）だった。根拠として、`font` の短縮形と継承元を含めて検索したこと、7か所それぞれの区別の手がかり（推奨の札・「答え:」と「開く」・選んだタブの下線・件数の枠と背景）、Google Fonts の公式のメタデータとの一致、12 件の見本をメモリの上で描いて差分が3種類に限られることを挙げた。
- 採否: 採る指摘は無い。SO は「ブラウザでの実際の表示は確かめていない」と書いており、`tool_status=not_observed` は道具の障害が見つからなかったことしか表さない（読んだファイルの証明ではない）。表示は Step 1 で Playwright を使って確かめたので、SO の静的な確認とこちらの描画の確認は別の経路で同じ結論になった。

### Step 5: PR と Copilot のレビューの依頼（2026-12-04 03:00）

- 差分とコミットの本文を見て、ほかのリポジトリの名前・社名・作業層のパスが入っていないことを確かめてから push し、draft の PR #707 を作った（本文は `Refs #686`）。
- `gh pr edit 707 --add-reviewer @copilot` で依頼した。`requested_reviewers` は空のままだが、過去の実測ではこの状態でもレビューは届くので、1分おきに見るループ（上限15分）で待つ。

### 撤回: episode に作業層のパスを書き、外した（2026-12-04 02:55・この節は 03:01 に後から書いた）

- Step 0・Step 1・Step 3 の初稿に、手元の作業層のパス（hub の根の `tmp/` の下と、統括の作業層の下）を書いてコミットした（3d32bd6 まで）。
- コミットした文書には、ほかの人が開けない場所を書かない決まり（`output-format-rule` の「References by number or code」の項）に当たる。次のコミット（bef8587）で「手元の作業層（gitignored）」という書き方に替え、件数や差分の行数などの要点は本文に残した。push の前に直したので、master に入る文書には残らないが、PR のコミット列には初稿が残る。
- 書いたその場で気づいて直したが、そのときに節を立てなかった。この節は closure の前に後から書いたもので、作業中の追記ではない。

### Step 6: Copilot のレビュー（2026-12-04 03:01）

- 依頼から数分で、Copilot（`copilot-pull-request-reviewer`）が eb088a9 にレビューを付けた。総評は「No actionable issues were found」で、行コメントは0件だった。
- 未返信のスレッドは0件で、直すものも返信するものも無い。再レビューは頼まない（brief の決まり）。
