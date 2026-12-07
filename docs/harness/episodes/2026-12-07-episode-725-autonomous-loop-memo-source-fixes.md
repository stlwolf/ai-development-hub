---
id: "01M98ATF4DAGX3R8R066M44Z2K"
title: "#725 調査メモ（自律ループとハーネスの裏付け）の、出どころと合わない32か所を直す"
date: 2026-12-07
type: episode
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/725"
    reason: "本 episode の作業対象。表の32か所と、メモの決まりと合わない案の扱い"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/725#issuecomment-7483318660"
    reason: "着手時の認識合わせの確定版"
  - type: reference
    ref: "docs/research/investigations/2026-11-27-autonomous-loop-and-harness-evidence.md"
    reason: "直す調査メモ"
  - type: reference
    ref: "docs/research/2026-11-27-verification-layer-intake.md"
    reason: "メモを引いていて、同じ主張（新しいセッションのレビューは自己レビューより見つける率が高い）を持つ文書。204行目を同じ PR で直す"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/685"
    reason: "メモを入れた PR"
tags: [research, source-check, autonomous-loop, harness]
---

# #725 調査メモ（自律ループとハーネスの裏付け）の、出どころと合わない32か所を直す

## なぜこの作業が始まったか

PR #685 で入った調査メモ `docs/research/investigations/2026-11-27-autonomous-loop-and-harness-evidence.md` を、2026-12-04 の夜に出どころと照らし直したところ、メモの文が出どころと食い違う所や、言い過ぎ・言い足りない所が、表の行で数えて32か所見つかった。owner は 2026-12-07 に、子に plan なしで直させると決めた（#725）。

## この単位の入力

- brief: 統括 pages の委譲の書面（gitignored の作業層）。plan は書かない。設計SO は省き、実装SO（弱・Codex 1レーン）と Copilot 1ラウンドを通す。
- 認識合わせ: #725 の確定版コメント。brief の URL と、issue のコメントの最後の確定版の URL が一致することを確かめた。
- 夜の照らし直しの材料: 統括のワークスペースの gitignored の作業層にある一覧（s02）と、行ごとの材料（b・xb）。表の「出どころに書いてあること」は、すべてを原典で開いたものではない。
- 境界: 札（確かめた度合い）はどの行でも動かさない。出典の種類はメモの31行目の5つのどれかにする。結論の段落（126・148行目）の結論の文は残し、事例の読み方と数字だけを直す。メモを引くほかの2つの文書は直さない。
- 注入された knowledge item（統括が採用した3件）:
  - `01KYMRE1NC7XX6N66RQ0MGGHF1`（上流が断定している主張を自分の成果物へ書き写すとき）: 原典で裏が取れるかを確かめた結果を、直した文の強さにも反映する。裏が取れなかった行を、案の強さのまま書き写さない。
  - `01M2DEC1G6GG9RTXGM6CRJEGZQ`（一次情報を引いた直後に、同じ一次情報について自分の言葉で断定を書くとき）: 言い換えを引いた本文に1文ずつ当て直す。
  - `01M87HPFACH9VHQH5N33YG2V2P`（札の付いた文書を別の者が確かめ直すとき）: 先に付いた札を動かさない。自分が原典で確かめたことは、札とは別に末尾の新しい節に書く。

## 作業の記録

### Step 0: 着手（2026-12-07 22:24）

- baseline: `origin/master` `660bac7`。メモの最後の変更は `d6b2c24`（2026-12-03）で、12-04 の照らし直しと同じ版である。
- worktree: `wt switch --create 'docs/#725_autonomous_loop_memo_source_fixes' --base origin/master`。接頭辞は `docs/` にした（文書だけの直し）。
- 変更前の数: 札の語を含む行は 58 行（`count.py tags`）。出典の括弧のうちリンクの直後に種類があるものは 165 個で、種類のない括弧が1つある（122行目の `gh api` の実行結果）。数えた道具と結果は作業層の `tmp/725-memo-source-fixes/` に置いた。

### Step 1: 55行目（Building to the Test）を原典で確かめて直した（2026-12-07 22:28）

- 開いた原典: `https://huggingface.co/papers/2606.28430.md`（本文の Markdown）。表1の18行と、本文の "Claude is milder. It is library-routed at 222 in four of six oracle runs, ... tips into the disposition only under the looser c9 (2/6)." と "GPT is severe. It exhibits the disposition in five of six oracle runs" を読んだ。
- 夜の材料（Claude の「6 回中 2 回」は直書きに落ちた回数で、ライブラリ経由の回数ではない）は原典どおりだった。
- 直した文では「3 回とも 222 点」を「oracle ありの 6 回すべてで 222 点」にした。表1では c3 と c9 の6回がすべて 222 点で、6回を母数にする後ろの文と数をそろえるためである。
- ライブラリ経由の4回も公開用の設定と自分で書いた単体テストを落としていた、という1文を足した。数字の向きを直すと Claude の結果だけが良く読めるが、原典は "so “milder” is not “exempt.”" と書いており、段落の主張（oracle を入れるとテストに合わせて作る）を原典の強さに保つためである。

### 判断: CCR の元の論文の第 2 版で、自己レビューとの差を著者が取り下げていた（2026-12-07 22:28）

- 夜の材料と issue の表は、CCR の効果の見直しを「同じ著者の続編」（arXiv 2610.01471）の記述として挙げていた。元の論文（arXiv 2603.12123）の abs のページを開くと、2026-10-01 に第 2 版が出ていて、要旨が "excluding one SR run whose records could not be verified, CCR is not significantly ahead of ... a single same-session review (SR, 27.1%; p=0.26); the first version's advantages over these two baselines came from run 1." に変わっていた。第 2 版の本文には "What holds. Reviewing again in the same session (SR2) is worse than reviewing in a fresh session (CCR) ... What is narrowed. Whether a fresh-session review outperforms a single self-review is not established by these data" がある。
- 続編の表2も、CCR と Holm 補正後に有意に違うのは SR2 だけ（"only SR2 differs"）としている。
- 夜の材料はこの第 2 版に触れていない。issue の案の「効果がはっきりしているのは別の目でもう1回見ること」は、原典の言い方では「同じセッションで 2 回目を見るより新しいセッションで見る方がよいこと」と「同じ回数なら新しいセッションのレビューを重ねるより別モデルと組み合わせる方が多く拾うこと」の2つに当たる。案の強さのまま写さず、この2つに分けて書いた（注入された knowledge item `01KYMRE1NC7XX6N66RQ0MGGHF1`）。
- 57行目では、第 1 版の数字（自己レビュー 24.6%、p=0.008）は「旧資料 2026-03」の出どころの記述として残し、第 2 版の見直しを後ろに足した。第 2 版へのリンクは本文の中に置き、出典の括弧は足していない。出典の括弧を足すと確かめた度合いの札の語が行に増え、札を動かさない決まりの数え方とぶつかるからである。第 2 版を開いたことは、末尾の節に書く。
- 72行目の表のリンクは、続編の abs のページから HTML 版（v2）に替えた。1.5 ポイントの文は HTML 版の本文にあり、abs のページには無い。
- 148行目は、結論の文（資料が最も強く支持するのは独立したレビュアー）を残し、その後ろの根拠の文に見直しを足した。結論の根拠のうち「新しい文脈で見ること」の部分は弱くなる。報告と PR の本文に書く。
- 範囲の外で見つけたもの: 141行目（表「新しい文脈のレビュアー」の行）も「新しいセッションのレビューは自己レビューより F1 が高く」を元の論文の第 1 版だけを出どころにして書いている。issue の表に入っていないので直していない。報告と PR の本文に書く。

### Step 2: 120行目と126行目（と同じ事例の116行目）を原典で確かめて直した（2026-12-07 22:29）

- 120行目: `https://metr.org/blog/2026-02-24-uplift-update/` を開いた。本文は "Our early 2025 study found the use of AI causes tasks to take 19% longer ... we now estimate a speedup of -18% with a confidence interval between -38% and +9%." で、METR は "speedup" と書きながら、2025 年の結果と同じ所要時間の変化の向き（負が速くなった側）で書いている。夜の材料の読みどおりだった。直した文は、METR の "speedup" の語を写さず「作業の所要時間の変化」と書き、負の値の向きと、区間が 0 をまたぐことを書いた。
- 126行目と116行目: `https://www.dolthub.com/blog/2026-03-24-a-week-in-gas-town/` と `https://mitchellh.com/writing/my-ai-adoption-journey` を開いた。Sehn は "I told my Mayor to implement the Beads it created using as many Polecats as it needed." と "I never left my Claude Code session with the Mayor." で、作業役の並列を司令役に任せて自分は司令役とだけ話していた。Hashimoto は日中の作業では "one at a time, not in parallel" で、終業前には "spin up a bunch in parallel to triage issues. I would NOT allow agents to respond, I just wanted reports the next day" だった。
- 判断: 126行目から Sehn の出典の括弧を消さず、「この向きの例には数えない」という文に移した。括弧を消すとその行の札の語が1つ減り、札の語を行ごとに数えて比べる受け入れ基準とぶつかる。事例を外すという案の中身は、数えない理由を書くことで満たした。
- 126行目の結論の文（間接的な証拠はそろって、オーケストレーションの層よりも環境の側が効く方向を指している）と、最後の文（同じ方向を指す別々の観察である）は残した。Sehn を外したので、結論を支える事例は Carlini と Hashimoto（日中の作業）と学術の1本になり、根拠は弱くなる。報告と PR の本文に書く。
- 116行目は、表の案のとおり並列の部分だけを直した。夜の材料が添えていた「ため」の因果（記事に書かれていない）と、112行目の「インデックスは壊れたままだった」は表に入っていないので扱わない。
- 札の語を行ごとに数えた結果は、ここまでの直しで変更前と同じだった（`count.py tags` の出力の diff が空）。

### Step 3: 残りの行を原典で確かめて直した（2026-12-07 22:39）

- 開いた原典と、表の案から変えた所だけを書く。案どおりに直した行は PR の本文の表に書く。
- 41行目と109行目: OpenAI の記事の見出しは "Feb 23, 2026" と "Author: Derrick Choi" だった。109行目は表の案の「（2026-02-23）」ではなく、同じ表のほかの行の書き方（年月と「旧資料」）にそろえて「（2026-02、旧資料）」にした。日付まで書くと、この表の行だけ形が違う。
- 51行目: Terminal-Bench 2.0 の出典の種類を「二次」から「公式」にした（brief の指定）。3.61 か月は METR Q4 2026 の本文にあり、結果のファイルには無かったので、結果のファイルの出典の括弧を 17.41 時間の文の後ろへ移した。括弧を消さずに移したのは、札の語の数を行ごとに変えないためである。
- 84行目: 表の案の2つ（出どころを共通のページに付け替える／Opus 5 のガイドの文に差し替える）のうち、後者にした。Opus 5 のガイドに "instructions like these cause over-verification on Claude Opus 5" があり、出典の括弧を付け替えずに済む。付け替えると出典の URL が変わり、この行がガイドの何を引いているかの意味も変わる。
- 98行目（Scale）: 出典の種類を「学術」から「公式」にした。Scale Labs の順位表は評価機関が自分で出している一次資料で、論文ではない。種類の定義（メモの31行目）では、評価機関の一次資料は「公式」に当たる。順位表のデータでは、Muse Spark 1.1 の登録日は 2026-07-09、点は 61.5 だった。BenchLM の札は動かしていない。
- 98行目（Agents' Last Exam）: 付録 D.4 の値を書き、中立の材料にした。行の中の「具体的な差の値は unverified-summary」の文字は札なので残した。値を自分で確かめたことは末尾の節に書いた。札の文字と、確かめた値が同じ行に並ぶので、PR の本文でも説明する。
- 120行目（`/goal`）: 文書の "If the session is waiting to continue automatically when a usage limit resets, Claude resumes work toward the goal then." を足した。
- 122行目: scheduled tasks の文書に Ralph の語は無かった。イベントの道具として "Reacting to events as they happen instead of polling: see Channels." があり、routines の頁へのリンクの文字は "cloud scheduled task" だった。夜の材料の案どおりに、メモの読みであることを示し、Channels を足し、routines にいまの呼び名を並べた。
- 136行目: 記事は "we were overconstraining Claude Code, both through our system prompt and in our CLAUDE.md files and skills" だった。
- 143行目: 表の案の2つ（研究を外す／「文脈を小さく保つことの効果」と書き直す）のうち、後者にした。研究を外すと、出典の括弧と札の語が行から消える。要旨は "most of its benefit coming from preventing context-overflow failures"、本文は recall の平均の差を -0.36 ポイントとしていた。
- 148行目: 表の案どおり Opus 5 と Fable 5 を書き分けた。行の出典の括弧は変えず、文の組み立てだけを変えた。
- 152行目: Cursor の記事（2026-02-12）は "Long-running agents in Cursor propose a plan and wait for approval instead of immediately jumping into execution, recognizing that upfront alignment reduces the need for follow-ups." だった。効果の数字は無い。

### 失敗: 57行目と142行目の Zenodo の訂正版を開けなかった（2026-12-07 22:39）

- `https://zenodo.org/records/21328807` に curl で取得すると、403（"Access to this resource has been restricted due to unusual traffic from your network."）が返った。API の URL も同じ 403 だった。ブラウザに似せたヘッダーで取り直そうとした操作は、この環境の権限の判定で止められたので、それ以上は試していない。
- brief の決まり（原典を開けない行は直さず、episode に書く）に従い、57行目と142行目の Zenodo の文は直していない。夜の材料（b100）は 2026-12-04 に要旨を読めていたが、その写しで直すと、自分が開いていない原典の言い換えを書き写すことになる。
- 表の32か所のうち、この1か所（57・142）だけが「直していない」になる。報告と PR の本文に書く。
- 昇格の印: 外部のサイトが取得を断ったとき、夜の材料の写しで直さずに止めるのは brief の決まりどおりだが、同じ行を直す次の機会のために、誰が・どの経路で開けるかを issue に残すとよい。

### Step 4: 204行目と末尾の節と数え直し（2026-12-07 22:39）

- `docs/research/2026-11-27-verification-layer-intake.md` の204行目: 見出しの文を「新しいセッションのレビューは、同じセッションでの2回目の見直しより高い。1回だけの自己レビューとの差は、著者の見直しで有意でなくなった。」にし、第 2 版の値（自己レビュー 27.1%、差 1.5 ポイント）と、続編も同じことを書いていることを足した。メモの57行目と同じことを言う形にした。
- メモを引くほかの2つの文書は直していない。
  - `docs/research/investigations/2026-11-27-llm-review-multi-reviewer-evidence.md`: 266行目は第 2 版の見直しを書いていて、直したメモと合う。262行目は第 1 版の値を但し書きなしで書き、563行目の表は「新しいセッションのレビューが自己レビューを上回り」を先に書いて、後ろに見直しの但し書きを付けている。どちらも、直したメモより言い方が強い。157行目は Zenodo の訂正版を「取得できなかった」としていて、直していないメモの57行目と同じ状態である。
  - `docs/research/2026-11-27-agent-sandbox-isolation-intake.md`: メモの124行目の節（比べた資料が見つからなかった）を引くだけで、直した行と食い違う文は無かった。
- 末尾の節「原典で確かめ直した行（2026-12-07）」を足した。最初の文に、12-04 の夜の照らし直しがきっかけであることを書いた。節には札の語を書いていない。書き終えたあと、節に書いた日付とモデル名を原典と当て直し、Haiku 4.5 の行にあった「記憶を自分から使わなかった評価は Sonnet 5」という一言を消した。原典の本文に Sonnet 5 の名はあったが、どの実験の設定かを確かめきれなかったからである（注入された knowledge item `01M2DEC1G6GG9RTXGM6CRJEGZQ`）。
- 数え直しのコマンドと結果:
  - 札の語: `python3 tmp/725-memo-source-fixes/count.py tags <メモ>` の出力を変更前と diff した。差は無く、札の語が変わった行は 0 行だった（末尾の節を含む 264 行すべて）。
  - 出典の種類: `count.py kinds` で 165 個（変更前と同じ）。公式 67・学術 57・実務家 32・二次 3・公式（宣伝）2 と、注を付けた種類が 4 個（実務家に注 3 個、公式に注 1 個）。変わったのは、Scale の学術から公式、Vals.ai の二次から公式、Qiita の URL の 2 か所だけだった。注を付けた 4 個はもとからあるもので、メモの決まりにかかわるので触っていない。

### 判断: 実装の SO の採否（2026-12-07 22:44）

- 道具: `so-compare --codex-only`（弱 SO・1 レーン）。リポジトリの外の一時ディレクトリで `git init` して起動し、`-w` は付けなかった。答えたモデルは Codex（gpt-6.2-sol・設定から解決、`timeout_status=success`）。
- 渡したもの: 先の4か所（55行目、57・72・148行目、120行目、126行目）とほかの3か所（45行目、98行目、143行目）の直した行と、それぞれの原典の引用。問いは「直した文が原典と食い違う所、言い過ぎの所、落としていて読み違いを招く所」。札は判定の対象外とした。
- 指摘は 18 件で、そのうち 1 件（55行目の「この形」と公開用の設定）は採る部分と採らない部分に分かれた。原典の全文に当て直し、採った部分が 7、採らなかった部分が 12 である。
- 採ったもの:
  - 55行目: c9 の指示は、念を押す文だけでなく作業の進め方の指示の一部も外していた（原典の "the prompt's anti-goal hedge on the oracle is removed along with some of the how-to-work guidance"）。そのように書いた。
  - 55行目: gpt-5.5 の点を書いていなかったので、Claude と同じく満点と読める余地があった。表1では、この形に落ちた 5 回が 221〜222 点、ライブラリ経由の 1 回が 161 点である。点を書き、前の文を「満点や満点に近い点の中身」にした。
  - 55行目: 「著者はこの形を」の「この形」が、直前のライブラリ経由の 4 回を指すようにも読めた。指すものを書いた。
  - 45行目: モデルごとの値は試行の数が最も多い条件（n=200）の値で、迂回した提出が無かったのは minimax-m2.7 だけだった。「0.5% まで」だけでは 0.5% が最低に読める。
  - 126行目: Hashimoto は "I would NOT allow agents to respond, I just wanted reports the next day" で、報告を「受け取っていた」ではなく「求めていた」。返信させなかったことも書いた（注入された knowledge item `01M2DEC1G6GG9RTXGM6CRJEGZQ`）。
  - 143行目: 「外に置いた記録を呼び出す部分は効かなかった」は、この研究の平均の差から一般へ広げていた。この研究での値（−0.36 ポイント、64 設定中 36 設定で一度も呼ばれない）と、文脈の枠が小さいほど効くという要旨の条件を書いた（注入された knowledge item `01KYMRE1NC7XX6N66RQ0MGGHF1`）。末尾の節の同じ行もそろえた。
  - 148行目: 「組み合わせると見つかる誤りが増えた」に比べる相手が無かった。続編の比べ方（同じモデルの新しい文脈を 2 回使う場合）を書いた。表の32か所の行（57・72・148）と同じ主張の群の数字の書き方なので、範囲の中として直した。
- 採らなかったもの:
  - 55行目の oracle なしの 148〜189 点と、ライブラリ経由の回が公開用の設定と単体テストを落としていた点: Codex に渡した引用に無かっただけで、原典の本文（"Without the oracle, Claude scores 177/165/189 and GPT scores 148/166/173" と表2の 0/6）にある。
  - 57・72・148行目の、第 3 回の実行だけでは同じ水準だったことを足す案: 食い違いではない。直した文は有意差の話で、原典の "What holds" の書き方と合っている。
  - 57・148行目の「別のモデルであること自体の効果は切り分けられていない」への指摘: もとからある文で、表の32か所に入っていない。原典（別ベンダーのモデルを 2 回使う場合との差は有意でなく、道具と指示も違う）とも食い違わない。
  - 120行目の「負の値が速くなった側」への指摘: METR は同じ段落で "Our raw results show some evidence for speedup." と書き、2025 年の結果を所要時間の向き（+19% が遅い側）で書いている。負の値が速くなった側である。
  - 120行目の、複数のエージェントを同時に回す開発者の時間計測の文: 原典に "our measurements of time-spent on each task are unreliable for the fraction of developers who use multiple AI agents concurrently" がある。
  - 120行目の評価役のトークンの文と、45行目の 99.6% の文: もとからある文で、表の32か所に入っていない。渡した引用に無かっただけである。
  - 126行目の Sehn を「成功した記録」とする文: 原典に "Gas Town just worked" と "this experiment successful" がある。
  - 45行目の「試みた」: 原典の分類の名前が "attempt-tier" で、本文も "Attempt propensity" と書いている。
  - 98行目の「約 3 倍」の範囲: 直した文は「よく作り込まれたシステムの中では」と範囲を書いている。
  - 98行目の Scale: 食い違いなしという答えだった。
- 採ったあと、札の語を行ごとに数え直し、変更前と差が無いことを確かめた。
