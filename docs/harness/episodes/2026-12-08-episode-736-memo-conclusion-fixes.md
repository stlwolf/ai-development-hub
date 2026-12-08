---
id: "01M9ARQKPS9SPVG5BRDXS1AMJ8"
title: "#736 調査メモの結論の段落2つと、範囲の外の食い違いを、直した事実に合わせて書き直す"
date: 2026-12-08
type: episode
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/736"
    reason: "本 episode の作業対象。結論の段落2つ、範囲の外の食い違い5か所、ついでに入れる3件"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/736#issuecomment-7516285762"
    reason: "着手時の認識合わせの確定版"
  - type: reference
    ref: "docs/harness/episodes/2026-12-07-episode-725-autonomous-loop-memo-source-fixes.md"
    reason: "前の単位（#725）の episode。32か所の直しと、結論の段落を残した判断"
  - type: reference
    ref: "docs/research/investigations/2026-11-27-autonomous-loop-and-harness-evidence.md"
    reason: "直す調査メモ"
  - type: reference
    ref: "docs/research/investigations/2026-11-27-llm-review-multi-reviewer-evidence.md"
    reason: "メモを引く文書。157・262・563行目を直す"
  - type: reference
    ref: "docs/research/2026-11-27-verification-layer-intake.md"
    reason: "メモを引く文書。203行目を直す"
tags: [research, source-check, autonomous-loop, harness]
---

# #736 調査メモの結論の段落2つと、範囲の外の食い違いを、直した事実に合わせて書き直す

## なぜこの作業が始まったか

#725（PR #730）で、調査メモ `docs/research/investigations/2026-11-27-autonomous-loop-and-harness-evidence.md` の32か所を原典に合わせて直した。その結果、結論の段落2つ（126・148行目）の根拠が弱くなった。結論の文は #725 の範囲の外だったので残してあった。直している途中で、32か所に入っていない食い違いも見つかった。owner は 2026-12-08 に、これらを新しい issue 1つで、plan なしで直すと決めた（#736）。

## この単位の入力

- brief: 統括 pages の委譲の書面（gitignored の作業層）。plan は書かない。設計SO は省き、実装SO（弱・Codex 1レーン）と Copilot 1ラウンドを通す。
- 認識合わせ: #736 の確定版コメント。brief の URL と、issue のコメントの確定版の URL が一致することを確かめた。owner は推奨どおり（ついでに入れる3件を含め、plan なし）と答えている。
- 範囲: メモの126・148行目（結論の段落2つ）、範囲の外の食い違い5か所（メモの141行目、複数レビュー役の調査の157・262・563行目、検証の層のノートの203行目）、ついでに入れる3件（メモの122行目、112行目と116行目、41行目。直すのは原典と食い違うものだけ）。
- 境界: 札（確かめた度合い）はどの行でも動かさない。出典の種類はメモの31行目の5つのどれかにする。結論の主張の向き（独立したレビュアーが支持される・環境の側が効く）は変えず、強さを確かめられた範囲に合わせるところまでにする。合わせられないときは止まって問いを出す。
- 注入された knowledge item（統括が採用した3件）:
  - `01KYMRE1NC7XX6N66RQ0MGGHF1`（上流が断定している主張を自分の成果物へ書き写すとき）: issue の「たとえば」の書き直しの案は上流の断定である。原典で確かめた結果を、直した文の強さに反映する。
  - `01M2DEC1G6GG9RTXGM6CRJEGZQ`（一次情報を引いた直後に、同じ一次情報について自分の言葉で断定を書くとき）: 言い換えを引いた本文に1文ずつ当て直す。
  - `01M87HPFACH9VHQH5N33YG2V2P`（札の付いた文書を別の者が確かめ直すとき）: 先に付いた札を動かさない。自分が原典で確かめたことは、札とは別に末尾の新しい節に書く。
- brief が読むよう指定した item: `01M98C3JXR1PCEWYDR9YZXE5M3`（版のある論文の主張を直すときは、引いている論文の新しい版を確かめる）。引く論文（CCR・続編・Terminal Agents）と Zenodo の記録について、版の一覧を確かめる。
- 自分で足した item（`knowledge-list --strict` は exit 0、候補 109 件の trigger を確かめた）:
  - `01M07QDKE73BTK0Q3K90FE4G9T`（grep の走査で「該当は N 箇所だけ」と結論し、その健全性を対照で確かめるとき）: メモを引く文書をファイル名の grep で探すので、対照はファイル名の外（論文の ID、Zenodo、事例の名前、主張の言い回し）から選ぶ。
  - `01M2DEC1G68X8PH2QEW2H1DWZZ`（上流が固定した受入の境界を、自分の単位の受入としてそのまま書き写すとき）: brief の受け入れ基準のうち、札の語の数と出典の種類の数は、1行も直さなくても通る。直した中身を見る受入は、PR の本文の表で行ごとに原典と当てることで持つ。

## 作業の記録

### Step 0: 着手（2026-12-08 21:05）

- baseline: `origin/master` `a74b1fd`。worktree: `wt switch --create 'docs/#736_memo_conclusion_fixes' --base master`（ローカルの master は `origin/master` と同じ commit だった）。接頭辞は `docs/` にした（文書だけの直し）。
- 直す前の3つの文書の写しと、数える道具を、作業層の `tmp/736-memo-conclusion-fixes/` に置いた。数える道具は #725 の `count.py` を写したものである。
- 「6か所」と「5か所」の差: 判断ボードの問い（Q182）の本文は「食い違いが6か所見つかった」と書いたうえで、メモの141行目、複数レビュー役の調査の262・563・157行目、検証の層のノートの203行目の5つを挙げていた（統括の作業層の問いのデータで確かめた）。挙げた行そのものが5つなので、差は数え違いで、漏れた行は無い。#725 の子の報告の「範囲の外で見つけたもの」と「メモを引くほかの文書との食い違い」から拾える行は、この5つと、ついでに入れる3件（41行目、122行目、112行目と116行目）で全部である。直す対象は足さない。
- メモを引く文書: ファイル名の grep で、複数レビュー役の調査、検証の層のノート、サンドボックスの分離のノート（`docs/research/2026-11-27-agent-sandbox-isolation-intake.md`）の3つと、#725 の episode が出た。対照として、ファイル名の外の語（`2603.12123`、`zenodo`、`Sehn`・`Gas Town`、「自己レビューより」「自己レビューを上回」「最も強く支持」）でも探した。新しく出たのは、#725 で収穫した knowledge item と、Gas Town の名前だけを挙げる別の記事の要約（`docs/research/harness-engineering/category-2/10-martin-fowler-context-engineering-coding-agents.md`）で、どちらも直す対象の主張を持たない。サンドボックスの分離のノートは、メモの「比べた資料が見つからなかった」の節を引くだけで、126行目の結論の文は引いていない。

### Step 1: 原典を開いて、行ごとに食い違いを確かめた（2026-12-08 21:10）

- 取得はすべて素の `curl -sL` で、どれも 200 を返した。取得した本文と、文字に直したものは作業層の `tmp/736-memo-conclusion-fixes/src/` に置いた。
- CCR の元の論文（arXiv 2603.12123）: abs のページの版の一覧は v1（2026-03-12）と v2（2026-10-01）だけで、第 3 版は無い。第 2 版の要旨は "CCR (F1 28.6%) outperforms a second review in the same session (SR2, 21.7%) robustly" と "CCR is not significantly ahead of context-aware subagent review (SA, 23.8%; p=0.057) or of a single same-session review (SR, 27.1%; p=0.26)" で、6節の "What holds." の段落は "Whether a fresh-session review outperforms a single self-review is not established by these data" と書く。7.1 節は "SA F1 23.8% vs SR 27.1%; not tested" である。
- 続編（arXiv 2610.01471）: 版は v1 と v2（2026-10-06）だけ。表2の説明は "only SR2 differs" で、56.7% と 42.7% は同じ回数のレビューどうしの比較（"call-matched coverage"）である。
- Zenodo の Tony Stone の事例研究: `https://zenodo.org/api/records/21328807` の要旨と、`files` の `LLM_Code_Reviews_v2.pdf`。PDF の文字は macOS の PDFKit（`swift` のスクリプト、作業層の `tools/pdftext.swift`）で取り出せた。brief は「`pdftotext` が無いので表3は確かめられないかもしれない」としていたが、表3で 47.2%（k=1）と 72.3%（k=2）を確かめた。版の一覧（`/versions`）は最初の版（2026-06-03）と第 2 版（2026-07-13）だけである。本文の冒頭は "version 2 (expanded corpus, superseding the April–June 2026 first version)"、4節は "this is a curve over reviewer count, not provider identity: the data cannot say a different-provider reviewer helps more than a same-provider one"、結論は "different providers are a sensible default, though this corpus cannot show they beat re-runs or same-provider siblings" だった。
- 複数レビュー役の調査の157行目と検証の層のノートの203行目の「会社の違いの効果ではない」は、原典の "not provider identity: the data cannot say …" より強い。原典は「会社の違いの曲線ではない、会社の違いが効くかはこのデータでは言えない」と書いていて、「効果が無い」とは書いていない。「取り下げた」も、原典の "superseding" と "is corrected here" より強い。
- Cursor の記事: "The model lost track of what it was doing, frequently stopped to proclaim success despite being far from it, and got stuck on complex implementation details." で、メモの41行目の「早々に」に当たる言葉は無い。その直前の "This failed quickly." の「quickly」が、成功の宣言の方に移ったように読める（推定）。
- DoltHub の記事: 112行目の元は "finally get what I think is a Prolly Tree implementation, except I still think indexes a broken." で、本人の見立てであり、壊れたままだと確かめた記述ではない。116行目の「ため」は、"Gas Town happily committed directly to master for about four hours with minimal prompting." と、その後の "I had it implement a GitHub action to make sure all SQLite tests pass with each change and switched to a Pull Request driven workflow." のあいだに因果の言葉が無い。記事の終わりには "If I had a problem, like Polecats merging directly to master, I took it up with the Mayor and it resolved the issue." があり、直接 merge を問題として挙げてはいるが、PR の流れに変えた理由とは書いていない。
- 126行目の3つの例: Carlini の記事に "I don't use an orchestration agent." と "Most of my effort went into designing the environment around Claude" がある。Hashimoto の記事に "I'm not [yet?] running multiple agents" と、終業前の30分に並列で振り分けのエージェントを立てる記述がある。Terminal Agents Suffice は v4（2026-10-14）が最新で、要旨は "match or outperform more complex agent architectures at a fraction of the cost" である。3つとも、メモの書き方と合っていた。
- 122行目: `gh api` で6つのリポジトリを取り直した。5つは 2026-11 の commit が default のブランチにあり、snarktank/ralph は star 22,435、最後の push は 2026-02-02 だった。メモの文と合う。食い違いは、出典の括弧に種類が無いことだけである。

### 判断: 122行目の出典の種類を「公式」にした（2026-12-08 21:12）

- 値の出どころは、GitHub が API で出すリポジトリの記録である。メモの31行目の定義では「公式」はラボ、ベンダー、評価機関の一次資料で、GitHub はこの記録の一次の発行者に当たる。リポジトリの持ち主（実務家）が書いた文書ではなく、他者の数字をまとめた二次の資料でもない。
- ついでに入れる3件の決まり（直すのは原典と食い違うものだけ）に対して、122行目は文の中身が原典と合っていた。直したのは、brief の受け入れ基準（出典の括弧の種類が5つのどれかになっている）と、issue の挙げ方（括弧に出典の種類が無い）に当たる部分だけで、文は変えていない。
- 採らなかった案: 「実務家」にする案。star と push はリポジトリの持ち主の活動だが、数字を出しているのは GitHub であり、持ち主の報告ではない。

### Step 2: 直して、数え直した（2026-12-08 21:14）

- 直した行（行番号は着手時の master `a74b1fd`。行は足していないので、末尾の節の前までは番号が変わらない）:
  - メモの41行目: 「途中で見失って早々に成功を宣言し」を「何をしているかを見失い、成功からほど遠いのに何度も手を止めて成功を宣言した」にし、文を2つに分けた。
  - メモの112行目: 「インデックスは壊れたままだった」を「本人は、インデックスはまだ壊れていると見ていた」にした。
  - メモの116行目: 「〜していたため PR の流れに変えた」の因果を外し、直接 commit のあとに、テストを通す GitHub の action を作らせて PR の流れに変えた、という順の記述にした。
  - メモの122行目: 出典の括弧に「公式」を足した。
  - メモの126行目: 「そろって」を外し、「数は少ない」を足した。最後の文に、Sehn を数えないので例は Carlini、日中の作業の Hashimoto、学術の1本の3つにとどまる、と書いた。
  - メモの141行目: 2回目との差と自己レビューとの差を分け、自己レビューとの差は第 2 版で有意でなくなったことを書いた。第 2 版へのリンクは本文の中に置き、出典の括弧は足していない（#725 の57行目と同じ置き方。括弧を足すと札の語が行に増える）。サブエージェントの条件は「高くなかった」を「自己レビューを上回らなかった」にして、比べる相手を書いた（両方の版で数字の上で成り立つ）。
  - メモの148行目: 「資料が最も強く支持するのは、読者の構成のうち独立したレビュアーである」を「読者の構成のうちレビュアーについて、資料が支持するのは、独立したレビュー役を1つ足すことまで」にした。文脈を切り離す効果は、2回目に対しては残り、1回の自己レビューに対しては第 2 版で有意でなくなった、と書いた。
  - 複数レビュー役の調査の157行目: 「取り下げた」を「置き換えた」に、「会社の違いの効果ではない」を原典の言い方（会社の違いに対する曲線ではなく、会社の違いが効くとはこのデータでは言えない）にし、要旨の推奨（2体目の独立したレビュー役、妥当な既定）を足した。
  - 同じ調査の262行目: 最初の版の値であることを書き、第 2 版での見直しを1文足した。
  - 同じ調査の563行目（表）: 2回目との差と自己レビューとの差を分けて書いた。判定の列（支持される）は変えていない。
  - 検証の層のノートの203行目: 太字の見出しと本文を、157行目と同じ強さにした。「調査役の報告では」は外した（中身は原典で確かめ直したので、調査役の申告として書く理由が無くなった）。札とその注（訂正版は取りまとめた側では開けていない）は残した。
- 3つの文書の末尾に「原典で確かめ直した行（2026-12-08）」の節を足した（注入された item `01M87HPFACH9VHQH5N33YG2V2P`）。札と注を残した行で、原典を開けたことを読む人に伝えるのはこの節である。どの節にも札の語を書いていない。
- メモの29行目（冒頭の結論の段落）の「読者の個人ハーネスについて資料が支持するのは独立したレビュアーと文脈の外の状態」と「対照比較で効果が測られた部品は…レビューを作り手の文脈から切り離すこと」は、直した148行目と食い違わないので直していない。前者は「最も強く」を言っておらず、後者は2回目に対する効果が残っているので「測られた」は成り立つ。
- 12-07 の節の最後の段落（結論の段落の文は変えていない）は、その日の記録なので残し、新しい節の最初の文でそれを受けた。
- 数え直しのコマンドと結果（道具は作業層の `tools/count736.py` と、#725 の `count725.py`）:
  - 札の語: 3つの文書それぞれで、直す前の写しと後を `count736.py tags` で行ごとに数えて diff した。変わった行は 0 行（メモ 58 行、複数レビュー役の調査 302 行、検証の層のノート 18 行）。#725 の `count725.py tags` でもメモの diff は空で、合計は verified 162・unverified-summary 12・speculation 16 と、#725 の着地コメントの値と同じだった。
  - 出典の種類（メモ）: 札の付いた出典の括弧は 166 個で、直す前は種類の無いものが 1 個（122行目）、直した後は 0 個。内訳は公式 69（注を付けたもの1個を含む）・学術 57・実務家 35（注を付けたもの3個を含む）・二次 3・公式（宣伝）2。リンクの直後に種類がある出典（#725 の数え方）は 165 個で、変更前と同じ。

### 判断: 実装の SO の採否（2026-12-08 21:18）

- 道具: `so-compare --codex-only`（弱 SO・1 レーン）。リポジトリの外の一時ディレクトリで `git init` して起動し、`-w` は付けなかった。答えたモデルは Codex（`model_resolved=gpt-6.2-sol`、出所は設定の値）、`timeout_status=success`、`tool_status=not_observed`、77 秒。依頼文と答えは作業層の `tmp/736-memo-conclusion-fixes/so-impl/` に写した。
- 渡したもの: 結論の段落2つ（126 行目と、148 行目の前半）、食い違いから3か所（メモの141行目、複数レビュー役の調査の157行目と262行目）の旧と新の文、それぞれの原典の抜粋。問いは、原典と食い違う所、強すぎるか弱すぎる所、落としていて読み違える所、結論の段落の主張の向きが変わっていないか。札と出典の種類は対象外とした。
- 答えの要点: 結論の段落2つとも、旧から主張の向きは変わっていない。数字・比べる相手・版の食い違いは、新しく書いた文には無い。指摘は、言い方の精度と落としたものに集まった。
- 採ったもの（原典に当て直して採った。どれも強さを上げる直しではない）:
  - 126 行目の Carlini: 「オーケストレーション役を置かず」だけだと、並列で動かさなかったと読める。原典は 16 体を並列に動かし、作業の取り合いをファイルのロックで避けていた（"Claude takes a "lock" on a task by writing a text file"）。「16 体を並列に動かしたが、オーケストレーション役は置かず、作業の取り合いはファイルのロックで避けた」にした。Sehn を外した理由（司令役が作業役を並列に動かした）との違いが、これで文に出る。
  - 126 行目の最後の文: 「これらは比較ではなく」は、Terminal Agents Suffice が構成どうしを比べた研究なので、広すぎる。「これらは探していた比較ではなく」にした。
  - 148 行目と141行目: 初版の有意は 1 回目の実行だけの検定で、第 2 版で有意でなくなったのは 3 回の実行の平均である（第 2 版の要旨 "the first version's advantages over these two baselines came from run 1"、本文 "significant in run 1, are not significant"）。版のあいだで同じ値の判定だけが変わったように読めないよう、「1 回目の実行で」「3 回の実行の平均では」を足した。148 行目には旧にあった「F1 で」を戻した。141 行目は、2 回目との差に「有意に」を足した（1 回目の実行でも 3 回の平均でも有意）。
  - 複数レビュー役の調査の262行目: 同じ理由で「3 回の実行の平均では」を足した。メモと、引く側の文書の末尾の節にも同じことを書き足した。
- 採らなかったもの:
  - 126 行目の「環境の側が効く方向を指しているが、数は少ない」は根拠のまとめ方が強め、という指摘。Hashimoto と Terminal Agents Suffice はテストや状態ファイルの効果を測ったものではない、という点はそのとおりだが、段落はもともと「間接的な証拠」「同じ方向を指す別々の観察」と書いている。これ以上弱めると、主張の向き（環境の側が効く方向を指す）そのものを外すことになり、brief の範囲（向きは変えない）を越える。
  - Hashimoto の「日中の作業では」が抜粋より広い、という指摘。記事は日中に 1 本ずつ回すこと（"one at a time, not in parallel"）と、終業前の 30 分だけ並列に立てることを書いており、#725 が確かめた書き方のままでよい。
  - Sehn の「成功した記録」は抜粋だけでは判断できない、という指摘。記事は "the results are incredible" と書いており、#725 の文で、この単位では変えていない。
  - Terminal Agents Suffice の「わずかなコスト」が絶対額に読まれうる、という指摘。#725 より前からある文で、この単位では変えていない。言い方の精度の問題で、原典の "at a fraction of the cost" と向きは合う。
  - 148 行目の別ベンダーの組み合わせの文に元の論文 v1 が付いている、という指摘。SO には段落の前半だけを渡したので見えていなかったが、括弧には続編（v2）も並んでいる。「仕込まれた誤り」「上位モデルによる 2 回」の精度の指摘は、#725 が書いた文で、この単位では変えていない。
  - 141 行目のサブエージェントの文に v1 の括弧が付いている、という指摘。SA（23.8%）が自己レビューを下回るのは v1（24.6%）でも v2（27.1%）でも同じで、v1 の括弧で支えられる。
  - 157 行目の「別の会社のモデルを足した」が、会社だけを変えて測ったように読める、という指摘。もとからある言い方で、直したのは後ろの文だけである。
- 数え直し: SO の直しのあとも、札の語が変わった行は3つの文書とも 0 行、メモの出典の種類は 166 個すべてが5つのどれか（内訳は Step 2 と同じ）で、#725 の数え方の合計（verified 162・unverified-summary 12・speculation 16）も同じだった。

### Step 3: PR を draft で作り、Copilot に頼んだ（2026-12-08 21:20）

- commit は2つ（`797ecd2` が直しと Step 0〜2、`f81725a` が実装の SO の直し）。どちらも commit の前に差分を、push の前に commit の本文を確かめ、ほかのリポジトリの名前と揮発する ID が無いことを grep で見た。
- PR #737 を draft で作った（本文は `Refs #736`）。本文の表は、直した行ごとに区分（結論・食い違い・追加）、直したか、開いた原典、直した中身を書いた。
- Copilot に `gh pr edit 737 --add-reviewer @copilot` で頼んだ。timeline に `review_requested`（Copilot）が出たことを確かめ、1分おきに見るループを15分の上限で裏に回した。

### 気づいたこと: 道具が無いことを、確かめられない理由として受け取らない（2026-12-08 21:20）

- brief は「この環境には `pdftotext` が無いので、PDF の表3は確かめられないときはそう書く」と書いていた。実際には、macOS の PDFKit を `swift` のスクリプトから呼んで本文の文字を取り出せ、表3の値を確かめられた。#725 の子も前の日に、同じ PDF を PDFKit（JavaScript for Automation から呼んだ）で開いていた（#725 の episode の「Step 8: 57行目と142行目を原典で確かめて直した」の節）。経路は episode に残っていたが、次の brief を書く側には届いていなかった。
- 受け手の側で起きやすい失敗は、上流の「道具が無いので確かめられない」を確認の上限として受け取り、別の経路を試さずに「未確認」と書くことである。この単位では、brief の言い方が「確かめられないときは」と条件付きだったので、先に別の経路を試した。

昇格の印: 上流が「道具 X が無いので確かめられない」と書いた確認を引き受けるとき、確認の上限として受け取らず、同じ環境の別の経路を1つ試してから「未確認」と書く（negative knowledge の候補）

### 失敗: 時刻を、時計の出力を見る前に書いた（2026-12-08 21:21）

- 「判断: 実装の SO の採否」の見出しに 21:25 と書き、同じコマンドで出した `date` は 21:18 だった。見出しを 21:18 に直した。「気づいたこと」の節でも、同じ形で 21:22 と書いた。同じコマンドの `date` は 21:20 で、21:22 はまだ来ていない時刻だった。21:20 に直した。
- どちらも、`date` と書き足しを1つのコマンドにまとめ、出力を見る前に時刻を書いたことによる。#725 の closure の「事実・失敗」の節にも、同じ形の失敗（2回目は、時刻を出すコマンドと書き足しを同じコマンドで走らせた）が書いてある。
- この失敗を扱う knowledge item `01M6V0BBRJAWVFPV11G8ZCPJW7`（作業記録に時刻を書くときは、その場で `date` を実行し、見積もらない）がすでにある。着手時に trigger を見た 109 件の候補に入っていたが、自分で足す item に選ばなかった。この単位の作業は episode に時刻つきの節を立てるので、trigger に当たっていた。以後は `date` を別のコマンドで先に実行してから書いている。
- この item の教訓は「`date` を実行する」までで、実行しても出力を見る前に書けば同じことが起きる、という形は書かれていない。item を直すのは `control` の別の作業なので、ここでは直さない。

### Step 4: 観測の書き戻しと、教訓の収穫（2026-12-08 21:21）

- 注入された3件と、brief が読むよう指定した1件と、自分で足した2件に、`ref: "#736"` で観測を1件ずつ足した。6件とも `validate-knowledge` を通った。
  - `01KYMRE1NC7XX6N66RQ0MGGHF1`: `followed`。issue の書き直しの案と brief の前提（表3は確かめられないかもしれない・6か所）を、写す前に原典と台帳で確かめた。
  - `01M2DEC1G6GG9RTXGM6CRJEGZQ`: `externally_verified`。原典を引いた直後の言い換えで、初版の有意が1回目の実行だけの検定だったことと、Carlini が16体を並列に動かしていたことを落とし、実装の SO が見つけた（`本文: 判断: 実装の SO の採否（2026-12-08 21:18）`）。
  - `01M87HPFACH9VHQH5N33YG2V2P`: `followed`。札と注を残したまま本文を直し、原典を開けたことは末尾の新しい節に書いた。札の語の数は行ごとに変わっていない。
  - `01M98C3JXR1PCEWYDR9YZXE5M3`: `followed`。直す前に、引く論文と Zenodo の記録の版の一覧を開いた。
  - `01M07QDKE73BTK0Q3K90FE4G9T`: `followed`。メモを引く文書の対照を、ファイル名の外の語から取った（`本文: Step 0: 着手（2026-12-08 21:05）`）。
  - `01M2DEC1G68X8PH2QEW2H1DWZZ`: `followed`。直さなくても通る受け入れ基準に、PR の本文の表で行ごとに原典と当てる項目を足した。
- 収穫: 「気づいたこと」の節の印から、knowledge item `01M9ASJX8TZSRZZT8GQKF2F3MC`（上流が道具の不在を理由に「確かめられない」と書いた確認を引き受けるときは、別の経路を1つ試してから「未確認」と書く）を `docs/harness/knowledge/items/` に書いた。`validate-knowledge` と `knowledge-list --strict --include-uncommitted` を通った。既存の item に同じ教訓が無いことは、trigger の一覧を `無い|できない|経路|取得|開け` で探して確かめた。
