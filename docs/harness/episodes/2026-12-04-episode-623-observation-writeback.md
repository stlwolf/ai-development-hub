---
id: "01M8YGEM55709T14FZYJ6D7E1J"
title: "#623 ほかのリポジトリの委譲3つで得た観測6件を、教訓2件の observations に書き戻す"
date: 2026-12-04
type: episode
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/623"
    reason: "書き戻しの記録の置き場で、観測の ref の宛先"
  - type: reference
    ref: "projects/orchestration-engine/docs/knowledge/items/01KYMRE1NC7XX6N66RQ0MGGHF1.md"
    reason: "観測を3件足す教訓（上流の断定を写す前に一次資料で確かめる）"
  - type: reference
    ref: "docs/harness/knowledge/items/01M6JR5E2G6TBZ3MZT45T4KCHN.md"
    reason: "観測を3件足す教訓（ゲート3 の答えを plan に写すときは、答えで変わる語で全文を grep する）"
  - type: reference
    ref: "projects/orchestration-engine/docs/knowledge/README.md"
    reason: "観測のレコードの形と state の定義"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/706"
    reason: "この単位の PR"
tags: [knowledge, observe, cross-repo-writeback]
promotion:
  - subject: "守れた部分と漏れた部分が混じる観測は、trigger の中での証拠で state を決める"
    verdict: not-required
    ref: "本文: 指摘: 「依存の advisory の更新」の followed には、変えた証拠が無い（採った）"
  - subject: "時点を区切った no_opportunity を outcome_unknown にする"
    verdict: not-required
    ref: "本文: 判断: 「最初の報告の時点では no_opportunity」は outcome_unknown にした"
  - subject: "Chromium の名前を残す"
    verdict: not-required
    ref: "本文: 判断: 「Chromium」は名前を残した"
  - subject: "依頼の表の観測を episode に転記する"
    verdict: not-required
    ref: "本文: 依頼の表の観測（転記）"
---

# #623 ほかのリポジトリの委譲3つで得た観測6件を、教訓2件の observations に書き戻す

## なぜこの作業が始まったか

hub の knowledge store の教訓は、hub 以外のリポジトリの委譲にも注入している。ほかのリポジトリの統括が、そこでの委譲3つ（依存の更新が2つ、ブラウザの更新が1つ）で注入した教訓2件への観測を、hub の統括に書き戻すよう頼んだ。その委譲の子は owner の指示で closure を省いたので、観測は store に入っていない。hub は公開のリポジトリなので、観測の `ref` はほかのリポジトリを指さず、記録の置き場として開けてある #623 にする。owner は 2026-12-04 に判断ボードで「PR を作って書き戻す」と決めた。

## この単位の入力

- brief: 統括の委譲の書面（gitignored の作業層）。plan は書かない小さな作業で、認識合わせは owner の指示で省く。設計SO も省き、実装SO（弱・Codex 1レーン）と Copilot 1ラウンドは通す。
- 依頼: ほかのリポジトリの統括から hub の統括へ届いた依頼の写し（gitignored の作業層・2026-12-01 着）。教訓ごとに、委譲3つの観測を表にしている。
- 境界: 教訓の本文（`observations` の外）とほかの教訓のファイルは直さない。依頼の最後の「item の候補」は教訓のファイルにせず、収穫の基準に照らした見立てを統括への報告に書く。#623 へのコメントと close はしない。
- 注入された knowledge item: 採用なし（統括が列挙を確かめた。候補 104 件）。

### 依頼の表の観測（転記）

依頼の写しは作業層にあって消えるので、note の元にした観測の列を、依頼の文のまま転記する。依頼の書き手は、会社・製品・リポジトリの名前を入れていないと断っている。依頼の冒頭の説明と最後の「item の候補」の節は転記しない。

| 教訓 | 作業 | 観測（依頼の文のまま） |
|------|------|----------------------|
| `01KYMRE1NC7XX6N66RQ0MGGHF1` | フレームワークの patch の更新 | 機会があり、効いた。issue の本文とリリースノートの文を、patch と tag の tree で確かめた。リリースノートが挙げる class の1つがその系統に無いこと、リリースノートに無い修正が1つあることを見つけた |
| `01KYMRE1NC7XX6N66RQ0MGGHF1` | Chromium の更新 | 機会があり、効いた。issue の前提（今のバージョンは修正より前）を上流の commit と取り込みの日付で確かめ、前提が誤りと分かった。作業の目的が変わった |
| `01KYMRE1NC7XX6N66RQ0MGGHF1` | 依存の advisory の更新 | 機会があり、効いた。そのうえで、逆向きの漏れが1つあった。自分の前の回のログの記憶を「file は書かれている」と報告に書き、比べた file の一覧を見ていなかった。実装の SO の指摘で分かり、採り直した。上流の文だけでなく、自分の前の回の結果を写すときにも同じ確かめが要る |
| `01M6JR5E2G6TBZ3MZT45T4KCHN` | フレームワークの patch の更新 | 機会があり、効いた。答えを写したあと、別の知らせ（隣の作業の受け持ちの変更）を写したときに、最初の直しで1節だけを直し、grep で残りの2節の古い条件を見つけて直した。教訓が、写し漏れを捕まえる方に働いた |
| `01M6JR5E2G6TBZ3MZT45T4KCHN` | Chromium の更新 | 最初の報告の時点では `no_opportunity`（答えを写す段がまだ来ていなかった）。そのあとの書き込みについての観測は、子の報告に無い |
| `01M6JR5E2G6TBZ3MZT45T4KCHN` | 依存の advisory の更新 | 機会があり、効いた。答えで変わる語で全文を grep し、古い条件の当たりを全部直した。一方で、同じ形の漏れが、設計の SO の指摘を写すときに起きていた（注記では「外した」と書いた確認の行を、表から消し忘れた）。ゲート3 の答えに限らず、採ると決めた指摘を写すときにも同じ grep が要る |

## 作業の記録

### Step 0: 着手（2026-12-04 02:50）

- baseline: `origin/master` `d6b2c24`。brief が列挙を確かめた `7ff686f` から master は2つ進んでいるが、どちらも docs/research の commit で、store は変わっていない。
- worktree: `wt switch --create 'docs/#623_observation_writeback'`。接頭辞は、前回の書き戻しの commit（`c5b1dd6`・`docs(knowledge):`）に合わせて `docs/` にした。
- 変更前の状態: `knowledge-list --strict` は listed 104・skipped 0（git-head @ `d6b2c24`）。`01KYMRE1NC7XX6N66RQ0MGGHF1` の `observations_count` は 23（followed 19・externally_verified 4）、`01M6JR5E2G6TBZ3MZT45T4KCHN` は 2（followed 2）。`validate-knowledge` は2つの store とも exit 0。

### Step 1: 観測6件を足し、state を README の定義で決めた（2026-12-04 02:52）

2つの教訓の `observations` の末尾に、3レコードずつ足した。`date` は依頼が届いた `2026-12-01`、`ref` は `"#623"` である。`note` は依頼の表の1行を1〜3文に書き直し、作業は「ほかのリポジトリの委譲（作業の種類）」と呼んだ。

| 教訓 | 作業 | state |
|------|------|-------|
| `01KYMRE1NC7XX6N66RQ0MGGHF1` | フレームワークの patch の更新 | `followed` |
| `01KYMRE1NC7XX6N66RQ0MGGHF1` | Chromium の更新 | `followed` |
| `01KYMRE1NC7XX6N66RQ0MGGHF1` | 依存の advisory の更新 | `followed`（Step 2 で `outcome_unknown` に直した） |
| `01M6JR5E2G6TBZ3MZT45T4KCHN` | フレームワークの patch の更新 | `followed` |
| `01M6JR5E2G6TBZ3MZT45T4KCHN` | Chromium の更新 | `outcome_unknown` |
| `01M6JR5E2G6TBZ3MZT45T4KCHN` | 依存の advisory の更新 | `followed` |

#### 判断: 守れた部分と漏れた部分が混じる2件は followed にした（1件目は Step 2 で撤回）

`01KYMRE1NC7XX6N66RQ0MGGHF1` の「依存の advisory の更新」は、「機会があり、効いた。そのうえで、逆向きの漏れが1つあった」という観測である。候補は `followed` と `externally_verified` の2つだった。

- 漏れたのは、自分の前の回のログの記憶を報告に写したところである。この教訓の trigger は「上流（brief / addendum / 親エージェント / issue コメント）の断定を写すとき」で、自分の前の回の結果はそこに入っていない。trigger の中（上流の文）では教訓どおりに確かめている。
- `externally_verified` は「外部の判定が予測の効果を確認した」ときの値である。実装SO が捕まえたのは trigger の外で起きた同じ形の漏れなので、この教訓の予測を確かめたとは言い切れない。
- 同じ item の 2026-08-03 の観測（#304）が、上流には教訓を当てたうえで自分の思い込みを実装SO に直された件を `followed` にしている。これに合わせた。
- note には漏れたことと、実装SO が見つけたことをそのまま残した。

`01M6JR5E2G6TBZ3MZT45T4KCHN` の「依存の advisory の更新」も同じ形である。ゲート3 の答えは全文を grep して写し（trigger の中）、漏れたのは設計SO の指摘を写すところ（trigger の外）だった。漏れを誰が見つけたかは依頼に書かれていないので、外部の判定の有無も言えない。`followed` にした。

#### 判断: 「最初の報告の時点では no_opportunity」は outcome_unknown にした

`01M6JR5E2G6TBZ3MZT45T4KCHN` の「Chromium の更新」は、依頼の表が「最初の報告の時点では `no_opportunity`（答えを写す段がまだ来ていなかった）。そのあとの書き込みについての観測は、子の報告に無い」と書いている。

- 1 item に1作業1レコードなので、レコードはその委譲の全体について書く。依頼によれば作業は本番に出て閉じており、最初の報告のあとにゲート3 の答えを写す段が来たかどうかは分からない。
- `no_opportunity` の定義は「trigger の状況に一度も当たらなかった」である。作業の前半しか見ていない観測で「一度も」とは言えない。
- `outcome_unknown`（判定できない）にし、note に「依頼では no_opportunity」と時点つきで残した。依頼の語をそのままの強さで写さないのは、`01KYMRE1NC7XX6N66RQ0MGGHF1` の教訓と同じ向きの判断である。

#### 判断: 「Chromium」は名前を残した

brief は作業を種類だけで呼び、製品の名前を書かないよう求めている。Chromium は公開のオープンソースのブラウザで、hub の CLAUDE.md は公開されているツールの名前を伏せなくてよいとしている。依頼の写しも、会社・製品・リポジトリの名前を入れていないと断ったうえで「Chromium の更新」と書いている。ほかのリポジトリの製品を指す名前ではないので残した。公開してよいかは実装SO にも見させる。

#### 確かめた結果

- `validate-knowledge` は `projects/orchestration-engine/docs/knowledge/items` と `docs/harness/knowledge/items` の両方で exit 0 だった。
- `knowledge-list --strict --include-uncommitted --json` は exit 0 で、listed 104・skipped 0（変更前と同じ）。`01KYMRE1NC7XX6N66RQ0MGGHF1` の `observations_count` は 23 から 26、`01M6JR5E2G6TBZ3MZT45T4KCHN` は 2 から 5 に増えた。どちらも `control_candidate` は false のままである。
- `git diff --numstat` は2ファイルとも追加 12 行・削除 0 行だった。
- 依頼には委譲の日付が無いので、この3つが 2026-11-09 に書き戻した委譲 A・B と別の委譲であることは、依頼の文からしか言えない。依頼は「子は closure を省いたので書き戻していない」と書いており、11-09 の2件は hub の統括が代わりに書いたものなので、重複ではないと読んだ。

昇格の印: 依頼の「観測から出た、item の候補」（2つの教訓の「写す元」を広げる案と、新しい候補2件）。brief の境界でこの PR では教訓にせず、収穫の基準に照らした見立てを統括への報告に書く

### Step 2: 実装SO（弱・Codex 1レーン）— 1件の指摘を採り、state を1件直した（2026-12-04 02:57）

`so-compare --codex-only`（`SO_TIMEOUT=480`）を、worktree の未コミットの差分に当てた。依頼文には作業層の中身とほかのリポジトリの名前を入れず、note の元の文は、この episode の「依頼の表の観測（転記）」節を読ませた。Codex は `model_resolved=gpt-6.1-sol`（出所は config で、観測値ではない）・`cli_version=codex-cli 0.172.0`・91 秒・リトライなし・`tool_status=not_observed` で返った。出力は master の `tmp/623-observation-writeback/so-impl-r1/`（gitignored）にある。

見させた4点のうち3点は「問題なし」だった。

- note 6件は、転記した行の意味を変えていない。「答え」を「ゲート3 の答え」と書いたのは、item の文脈を明示したものと読めるとのことだった。
- 公開してよくない固有の名前は無い。「Chromium」は CLAUDE.md の「公開されているツールやサービスの名前は伏せなくてよい」に合う。ただし Codex は brief の原文を見ていないので、brief がそれより強く伏せる指示だった場合の適合は確かめていない、と断っている。
- 2つの item の差分は `observations` の末尾への追加だけで、削除は0行だった。

#### 指摘: 「依存の advisory の更新」の followed には、変えた証拠が無い（採った）

`01KYMRE1NC7XX6N66RQ0MGGHF1` の「依存の advisory の更新」の行は、「機会があり、効いた」と書くだけで、上流のどの主張を何と照らし、判断や記述をどう変えたかを書いていない。具体的に書かれているのは、自分の前の回のログについて実装SO が捕まえた漏れのほうである。`document-format.md` の「observations 要素スキーマ」節は、`followed` を「変えた証拠を示せるときだけ」とし、示せなければ `outcome_unknown` とする。Step 1 で書いた「trigger の中（上流の文）では教訓どおりに確かめている」は、転記した行からは裏付けられない。

- 採った。state を `outcome_unknown` に直し、note の1文目に「教訓は効いたと報告されたが、上流の何をどう確かめたかの記述は無く」を足した。漏れと実装SO の指摘と、写す元を広げる示唆は残した。
- 同じ表の残りの2行（フレームワークの patch の更新・Chromium の更新）は、確かめたものと見つけたものを書いているので `followed` のままにした。
- `01M6JR5E2G6TBZ3MZT45T4KCHN` の「依存の advisory の更新」は、「答えで変わる語で全文を grep し、古い条件の当たりを全部直した」と手順を書いているので `followed` のままにした。Codex も、設計SO の指摘を写すときの漏れは trigger の外で、見つけた人も分からないので、`externally_verified` に上げる根拠は無いとした。
- `externally_verified` にしなかった理由も残す。同じ item の #407・#478・#694 は、上流の主張を写すときに予測どおりの漏れが出て、それを外部レビューが捕まえた観測である。今回の漏れは、確かめていない自分の記憶を写したもので、「確かめた結果を主張の強さへ反映し忘れる」という予測の形とも、trigger の範囲とも違う。

この指摘は、Step 1 で依頼の「効いた」を、裏付けがあるかを見ないまま `followed` に写したことを突いている。`01KYMRE1NC7XX6N66RQ0MGGHF1` の trigger（上流の断定を自分の成果物へ書き写すとき）に当たる場面で、確かめずに写した形である。ただし、この item は今回注入されていないので、観測のレコードは足さない。

#### 直したあとの確かめ

- `validate-knowledge` は2つの store で exit 0 だった。
- `knowledge-list --strict --include-uncommitted --json` は exit 0 で、listed 104・skipped 0。`01KYMRE1NC7XX6N66RQ0MGGHF1` は 26 件（followed 21・externally_verified 4・outcome_unknown 1）、`01M6JR5E2G6TBZ3MZT45T4KCHN` は 5 件（followed 4・outcome_unknown 1）である。
- `git diff --numstat` は2ファイルとも追加 12 行・削除 0 行のままだった。

### Step 3: commit と draft PR、Copilot への依頼（2026-12-04 02:57）

- commit は2つに分けた。教訓2件への観測の追加（`f1a6e8c`）と、episode（`cf5cdea`）である。commit の前に、足した行だけを `git diff -U0` で見直し、push の前に `git log` で2つの commit の本文を見て、ほかのリポジトリ・会社・製品の名前と、依頼の写しのパスや送り元の名前が入っていないことを確かめた。
- push の前に `origin/master` を取り直し、`d6b2c24` から進んでいないことを確かめた。
- draft PR #706 を作った。本文は `Refs #623` で、`outcome_unknown` にした2件の理由と、範囲外（item の候補・#623 へのコメント）を書いた。episode へのリンクは commit `cf5cdea` に固定した。
- `gh pr edit 706 --add-reviewer @copilot` で Copilot に依頼した。timeline に `review_requested Copilot`（2026-12-03T17:57:38Z）が出た。

### Step 4: Copilot のレビュー（2026-12-04 03:00）

- 依頼から約2分で、`copilot-pull-request-reviewer[bot]` のレビュー（state は `COMMENTED`・2026-12-03T17:59:26Z）が付いた。総評は「Approval recommended・No open issues」で、行コメントは0件だった。
- PR の行コメントを `gh api repos/stlwolf/ai-development-hub/pulls/706/comments` で数えると0件で、返信の要るスレッドも0件だった。返信するものも直すものも無い。再レビューは頼んでいない（brief の S5 のとおり）。

## Closure（2026-12-04 03:00）

### tier の判定

heavy である。品質ゲートとして意図的に起動した外部レビュー（`so-compare` の実装SO）を使い、その指摘で state を1件撤回した（`本文: 指摘: 「依存の advisory の更新」の followed には、変えた証拠が無い（採った）`）。

### 次の消費者

- 統括: マージのあとで #623 に「どの item に何件・どの日の委譲か」のコメントを書く人である。件数と state は `本文: Step 1: 観測6件を足し、state を README の定義で決めた（2026-12-04 02:52）` の表にあり、1件目の state は Step 2 で直した。
- この2つの教訓の制御（`control`）を考える人。`outcome_unknown` にした2件の理由は `本文: 判断: 「最初の報告の時点では no_opportunity」は outcome_unknown にした` と `本文: 指摘: 「依存の advisory の更新」の followed には、変えた証拠が無い（採った）` にある。
- 次にほかのリポジトリから観測の書き戻しを受ける人。「機会があり、効いた」だけの行と、時点を区切った `no_opportunity` をどう扱ったかの先例になる。

### 事実・失敗

- Step 1 で、依頼の「機会があり、効いた」を、上流の何を確かめたかの記述があるかを見ないまま `followed` に写した。実装SO が、`followed` は変えた証拠を示せるときだけの値だと指摘し、`outcome_unknown` に直した（`本文: 指摘: 「依存の advisory の更新」の followed には、変えた証拠が無い（採った）`）。Step 1 で書いた「trigger の中では教訓どおりに確かめている」も、転記した行からは裏付けられなかった（`本文: 判断: 守れた部分と漏れた部分が混じる2件は followed にした（1件目は Step 2 で撤回）`）。
- brief は、SO に note が依頼の表の意味を変えていないかを見させることと、SO の依頼文に作業層の中身を入れないことの両方を求めていた。依頼の表の観測の列を episode に転記し、SO にはそれを読ませて両方を満たした（`本文: 依頼の表の観測（転記）`・`本文: Step 2: 実装SO（弱・Codex 1レーン）— 1件の指摘を採り、state を1件直した（2026-12-04 02:57）`）。

### 決定と根拠

- 守れた部分と漏れた部分が混じる観測は、trigger の中での証拠で state を決めた。漏れが trigger の外なら `externally_verified` にしない（`本文: 判断: 守れた部分と漏れた部分が混じる2件は followed にした（1件目は Step 2 で撤回）`・`本文: 指摘: 「依存の advisory の更新」の followed には、変えた証拠が無い（採った）`）。
- 時点を区切った `no_opportunity` は、作業の全体の記録としては `outcome_unknown` にした（`本文: 判断: 「最初の報告の時点では no_opportunity」は outcome_unknown にした`）。
- 「Chromium」は公開のツールの名前として残した（`本文: 判断: 「Chromium」は名前を残した`）。
- 依頼の表の観測の列を episode に転記した。依頼の写しは作業層にあって消えるので、note の元をたどれる場所を残すためと、SO に作業層を読ませずに意味を照らさせるためである（`本文: 依頼の表の観測（転記）`）。

### わかったこと

- 依頼の行が「機会があり、効いた」と書くだけで、何を確かめて何を変えたかが無いと、`followed` の条件を満たせない。依頼の6行のうち5行は具体的に書いてあり、書いていない1行だけが `outcome_unknown` になった（`本文: 指摘: 「依存の advisory の更新」の followed には、変えた証拠が無い（採った）`）。

### 昇格の判定

- 「守れた部分と漏れた部分が混じる観測は、trigger の中での証拠で state を決める」は `not-required` である。`document-format.md` の「observations 要素スキーマ」節の定義（`followed` は変えた証拠を示せるときだけ・`externally_verified` は外部の判定が予測の効果を確かめたとき）を読めば決まる確認で、覆すのに議論は要らない（Q2 に当たらない）。同じ item の #304 の観測も同じ扱いをしている（`本文: 指摘: 「依存の advisory の更新」の followed には、変えた証拠が無い（採った）`）。
- 「時点を区切った no_opportunity を outcome_unknown にする」は `not-required` である。`no_opportunity` の定義の「一度も当たらなかった」を読めば決まる確認である（`本文: 判断: 「最初の報告の時点では no_opportunity」は outcome_unknown にした`）。
- 「Chromium の名前を残す」は `not-required` である。CLAUDE.md の「公開されているツールやサービスの名前は伏せなくてよい」を読めば決まる（`本文: 判断: 「Chromium」は名前を残した`）。
- 「依頼の表の観測を episode に転記する」は `not-required` である。`episode-retrospective` の closure gate checklist の「evidence anchor」が、揮発する場所を参照するときは要点を本文へ転記するよう既に決めている（`本文: 依頼の表の観測（転記）`）。

昇格の印は1つ置いた（依頼の「item の候補」）。これはこのブランチの変更が決めることではなく、brief が統括と owner の判断としているので、`promotion` のエントリにせず、下の follow-up に行き先を書いた。

negative knowledge の収穫は無い。「事実・失敗」の1件目は、上流の断定を確かめずに写す形で、`01KYMRE1NC7XX6N66RQ0MGGHF1` の教訓に既に着地している。この単位には教訓が注入されていないので、観測のレコードも足さない。

### follow-up

- #623 へのコメントと本文の「記録」の更新: 統括がマージのあとで行う（brief のとおり）。
- 依頼の「item の候補」4件: 統括への報告に、収穫の基準に照らした見立てを候補ごとに書いた。決めるのは統括と owner である。見立ての要旨は次のとおり。
  - 上流の断定の教訓の「写す元」を自分の前の回の結果へ広げる案は、収穫に値する。台帳に同じ形の観測が繰り返し出ているので、既存の教訓の直し（後継の item で置き換えるかを含む）が合う。
    - 見立ての途中で、`document-format.md` の「status 遷移規則」節が status の動かし方と supersede の書き方は決めているが、item の trigger の文を直す手続きは書いていないと分かった。trigger をその場で直すか、後継の item で置き換えるかは、統括が決める問いとして報告に書いた。spec はこの単位では直さない（brief の境界の外）。
  - ゲート3 の教訓の「写す元」を SO の指摘へ広げる案は、`01KZVHE0KMXJF69NXS4YN3EJ0N`（外部レビューの指摘を成果物へ反映するとき）に既に着地している。
  - 新しい候補2件（共有の環境の log を読むスクリプトの作り方・統括が読み取りの指示を書くときの書き方）は、どちらも収穫に値する。ただし、ほかのリポジトリの出来事から作るので、外部由来の内容として扱うかと、置き場（教訓か brief の決まりか）を決める必要がある。
- 依頼の書き方: 観測の行に、何を確かめて何を変えたかを書いてもらうと `followed` を裏付けられる。#623 の本文の「使い方」に足すかは統括に任せる。統括への報告に書いた。
- `outcome_unknown` にした2件: ほかのリポジトリの統括から具体的な記述が届けば、新しいレコードとして足せる（既存のレコードは書き換えない）。統括への報告に書いた。
- PR #700 も `01KYMRE1NC7XX6N66RQ0MGGHF1` の `observations` に追記する予定である。あとからマージされる側が rebase で両方のレコードを残す（brief のとおり・この単位では何もしない）。

### 証拠の置き場

- 実装SO の出力は master の `tmp/623-observation-writeback/so-impl-r1/`（gitignored・揮発）にある。モデル・所要・指摘の要点は `本文: Step 2: 実装SO（弱・Codex 1レーン）— 1件の指摘を採り、state を1件直した（2026-12-04 02:57）` に写した。
- 依頼の写しは作業層にあって消える。note の元にした観測の列は `本文: 依頼の表の観測（転記）` に写し、転記が依頼の文と一致することを機械で確かめた（6行とも `diff` で一致）。

### closure の外部チェック

`so-compare --codex-only` で、closure の節だけを4点（失敗の選択的な省略・follow-up の行き先・揮発する場所だけを証拠にしていないか・ほかの文書の欠陥への反映）と、`promotion` の4件の対応を確かめた。Codex は `model_resolved=gpt-6.1-sol`（出所は config）・`cli_version=codex-cli 0.172.0`・66 秒・リトライなし・`tool_status=not_observed` で返った。出力は master の `tmp/623-observation-writeback/so-closure-r1/`（gitignored）にある。

- 4点とも「問題なし」で、`promotion` の4件の `ref` も本文の見出しと一致し、「昇格の判定」節と対応していた。
- Codex は、作業層の依頼の原文と転記の一致・統括への報告の送付・#623 の更新を確かめていないと断っている。転記の一致は `本文: 証拠の置き場` に書いたとおり機械で確かめた。
- チェックのあとで自分で見直し、spec に item の trigger を直す手続きが無いことを follow-up に書いていなかったので足した（`本文: follow-up`）。

### status

stable・達成。brief の終端（PR が ready で、Copilot の未返信が0）に向けて、この節を書いた時点で PR を ready にする。
