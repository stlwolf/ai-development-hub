---
id: "01MB4DDTCX0BQNAQ8CHZZW5YZW"
title: "#742 配布物・engine のコード・decision・教訓の記録に残る独自の言い回しを直す"
date: 2026-12-31
type: episode
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/742"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/742#issuecomment-8234922343"
    reason: "認識合わせの確定版"
  - type: derived_from
    ref: "docs/harness/plans/2026-12-31-plan-742-replace-coined-wording.md"
    reason: "この episode が実行する plan"
tags: [wording, docs, skill, engine]
---

# #742 配布物・engine のコード・decision・教訓の記録に残る独自の言い回しを直す

## なぜこの作業が始まったか

owner が会話で何度も直させた言い回しが、配布物・engine・decision に残っていて、AI がそれを写して新しい文にまた書く。#741 で新しい文を止める検査は入ったが、写す元は残ったままなので、それを直す作業として始まった。

## この単位の入力

- brief: 統括 artifact-viewer の委譲の書面（git の対象外の作業層）。止まる所は、認識合わせの問いを送ったところと、ゲート3（plan の承認）である。承認が届いたら、承認した plan の最後の step まで進む。
- 認識合わせ: 子が `issue-intake` を通し、3つの出力を問いのファイルで統括へ送った。owner は、直す語の範囲を「hook が指摘する語と、用語として定めた4語まで」、教訓の記録を「この issue で一緒に直す」と答えた。後者は子の推奨（別の issue に分ける）と違う。統括が投稿した確定版の URL が、issue の最後の認識合わせのコメントと一致することを確かめた。
- 注入された knowledge item: 6件（`01M579XZNAT7EXY4VPGRM9J8JW`・`01M6NTS9MJV4XGMCF1M1EXC8J4`・`01M9E2RKH4MNPCRX40QW3B93JF`・`01KYMRE1N7N0J8VP3CBZZEZ8Q3`・`01M07QDKE73BTK0Q3K90FE4G9T`・`01M50MBKVB6T9QCKEGB8ZG1SET`）。
- SO: 設計・実装とも弱。レーンは設計2・実装2（Codex と Cursor）。

## 作業の記録

### Step 1: 数え方を作り、直す前の数を取った（2026-12-31）

- 認識合わせのときは、#741 の検査の語の表を grep に写して数え、約1,900行とした。検査は「」とバッククォートの中・コードの文字列・拡張子の無い `bin/oe-*` を見ないので、そのままでは残りが0件になっても直っていない文が残る。そこで、全行を見る別のスクリプトを書いた。
- 対象の語を含む18例と含まない15例で、当たり方を先に確かめた。始めは「壁打ち」に当たっていたので除いた。
- 残す一覧は、始めは行ごとに照合していた。ゲート1 の Codex が、同じ行に別の語があるとそれも一緒に消えると指摘した。`canonical/codex/rules/oe-child.rules` の「打つ」と「入口」が同じ行にある所で再現したので、語ごとの照合に変え、片方だけを残すともう片方が残りに数えられることを確かめた。
- 数え方は、設計SO のあとにもう一度直した（Step 3）。直したあとの数は 2,189 行・293 ファイルで、plan の表に書いた。

### Step 2: ゼロベースの代替探索で、分け方を変えた（2026-12-31）

- 始めの案は「語の対応表を決め、ファイルの組ごとに直し、最後に機械で確かめる」だった。Codex（`gpt-6.2-sol`・設定から解決）は、ファイルで分けると、文を出すコード・それを照らすテスト・引用するスキルの担当が割れると指摘した。一緒に変わる文を1つの組にして先に直す形に変えた。
- 見出しの参照は、始めは題の一部で探して3件としていた。Codex が挙げた #391 の plan の例は、題の全文で指しているために漏れていた。全文でも探し直すと6件だった。

### Step 3: 設計SO を通し、用語の置き換え先と数え方を変えた（2026-12-31）

- レーンは Codex と Cursor の予定だった。Cursor は、`agent status` ではログイン済みと出るのに、実行すると「Authentication required」で1秒もかからずに終わった。ログインは対話の操作で、子からはできない。替わりに Claude のレーンを使った。
- Codex と Claude のどちらも refuted を返した。Claude には、Codex の指摘を取り込んだあとの草稿を読ませた。採否の表は plan の「設計SO」節にある。
- Codex の指摘のうち事実に関わるものはファイルで確かめ、次の3つはそのとおりだった。
  - 数え方が「張替」（送り仮名の無い形）を見落としていた。`document-format.md` の見出しにもあった。当て方を広げると20行ほど増えた。
  - `html-one-pager` の `test_build.py` に、`glossary.md` の行を文字列で探して置き換える所がある。行の文が変わると、置き換えが起きないままテストが進む。日本語を除いてコードを比べる方法では見つからないので、照合に使う文字列を1件ずつ対にして確かめる手順を足した。
  - 「張り直し」は、承認の記録に entry を足す手続きの名前である。始めの案の「更新」では、前の記録を書き換えてよいと読める。
- Claude の指摘で分かったこと。「テストのほかに照合している所は無い」という見立ては、文字列の定数と `grep` の行だけを探したものだった。`oe-handoff` は、引き継ぎ文書の節とひな形の節をハッシュで比べていて、この探し方では見つからない。`shasum`・`sha256`・`cmp`・`diff` でも探すと、見張りの launchd の job も、plist のひな形と手元の plist を比べていた。直すと、job が1回登録し直される。どちらも、直してはいけない理由にはならないので、起きることを plan に書いた。
- 「出どころ」は、欄ごとに分かりやすい語にする案に変えたところ、今度は同じ値の名前が3つに割れた。採否の表・申告・承認の記録の entry を順に読むと、同じ値を受け渡していた。この3つは「指摘元」にそろえた。
- 置き換え先を決めるときは、語の意味でなく、その語が指す手続きと、値がどこからどこへ渡るかを先に読む必要があった。用語として定めた4語のうち3語で、始めの案を変えた。

昇格の印: 用語として定めた語を置き換えるときは、語の近い言い換えでなく、その語が指す手続きや欄が何を記録するかから選ぶ

### Step 4: ゲート3 の問いを書いた（2026-12-31）

- 問いは5つにした。用語として定めた4語の置き換え先・ページのヘッダーの「版」・見出しと decision の題・PR を1本にするか・この plan で実装に進むか。
- plan は draft の PR #875 に載せた。承認が届くまで、置き換えは始めない。

### Step 5: ゲート3 の承認を受けた（2027-01-03）

- 承認された plan の commit は dd2307ee で、終端は I11 である。答えは統括から届いた。
- 用語の3語は、この子が推奨した語と違う語に決まった。「級」は「レベル」（推奨は「区分」）、「入口層」は「最初に書く文書」（推奨は「始める層」）、「張り直し」は用語を作らず「受け付けた内容を承認の記録に書き足す」（推奨は「承認の記録への追記」と「受け付けの entry」）である。ほかの4問は推奨どおりだった。
- owner の答えは、どれも説明が要らない言い方である。この子の案のうち「始める層」と「受け付けの entry」は、新しい用語を作っていた。言い回しを直す作業で、別の独自の語を作るところだった。
- PR #872 はまだ master に入っていない。重なる10ファイルには、入るまで触らない。

昇格の印: 独自の用語を直すときは、別の用語に替える前に、用語を作らずに文で書けないかを先に見る

### Step 6: 直す前のテストの結果を取り、スクリプトの種類ごとに直し始めた（I1・I2）

- テストは、本物の tmux・launchd・`~/.claude` に触らないように、環境変数を空にした sandbox の中で流した。直す前の commit を別の作業ツリーに出し、93本を bash 5 と 3.2 で1回ずつ流した。
- 直す前から落ちるものが3本あった。`test_build.py` は、sandbox の中で Chrome を起こせないためである。sandbox の外では593件がすべて通るので、こちらを比べる元にした。`test_launchd_job.sh` は、sandbox の中で `/bin/ps` を起こせないためである。`test_exit_guard.sh` は、`test_lease_finish.sh` に終了の見張りが無いためで、この作業の前から master で落ちている。この issue の範囲の外なので直していない。
- 始めは2つの bash のテストを同時に流し、機械の負荷の平均が138まで上がった。直したあとのテストは、片方ずつ、並列を4本までにして流した。

### Step 7: `canonical/`・engine・decision を直した（I3〜I6）

- 1か所ずつ「行・前の文・後の文」を書いたファイルを作り、スクリプトで当てた。1つでも当たらなければ何も書かない作りにしたので、行のずれで別の文を変えることは起きなかった。後の文に対象の語が残っているときと、英数字の並びが変わるときも断るようにした。断られた所は読んで、意味が変わらないことを確かめてから通した。
- コードは、コメントと日本語を除いて直す前と比べた。違いは36か所で、どれも画面の文やコメントの中の英数字（`oe` などの名前を補ったもの）だった。1か所ずつ理由を書いて通した。
- 一緒に変わる文の組は、下の「一緒に直した文の組」にある。
- 引き継ぎ文書のひな形と、見張りの launchd の job のひな形を直した。sync のあとに2つのことが1回ずつ起きる。前のひな形で作った書きかけの引き継ぎ文書では、「前の世代が書いた申告が残っています」の案内が、申告を書いていなくても出る。見張りの job は、ひな形と手元の plist が違うので登録し直される。

### Step 8: 教訓の記録を直した（I7）

- 教訓の記録は、`trigger`・`prediction`・`exclusions`・本文の文だけを直し、`id`・日付・出典・`observations` は変えない。PR #872 と重なる記録（直したのは Step 9 のあと）の1件で、ファイルの全行に語の置き換えを当てたため、`observations` の中まで変わった。差分を読んで気づき、欄ごとに直す前と比べるスクリプトを作って戻した。同じスクリプトで教訓の記録と decision の207件を確かめ、変えてはいけない欄に違いは無い。
- `validate-knowledge` は、`observations` の文が変わっても通る。形を見る検査なので、書き換えてはいけない文が変わったことは見つけられない。

昇格の印: 書き換えてはいけない欄のある記録をまとめて直すときは、形の検査とは別に、その欄が直す前と同じであることを比べる

### Step 9: PR #872 が入ったので master を取り込み、用語の組を直した（I8）

- 取り込みは merge で行った。統括の承認の記録が plan の commit を指しているので、rebase で commit を作り直すと、記録と合わなくなるためである。
- 用語の4語を、定める文書（`document-format.md`・`implementer-contract`・`unmet-gate-check`・`doc-flow-guardrail`）と使う文書で、同じコミットで直した。owner が決めた3語が文に合わない所は無かった。
- 表の「張り直しの entry」は、owner の答えのとおり「受け付けた内容を承認の記録に書き足す」という文にした。`entry` という名前は照合の手順の中で何度も使うので、最初に出る所に「書き足した1件を entry と呼ぶ」と書いた。
- `unmet-gate-check` の読み替えの1文は、規則の説明と、照合を頼むときに渡すプロンプトのひな形の2か所に同じ文で置いた。照合する側が読むのはひな形だけで、規則の説明だけに書いても届かないためである。
- `document-format.md` の「補完マーカーを塞がない」は、意味を確かめると「補完マーカーも使える」だったので、そう書いた。
- `so-compare.sh` は画面の文が3行変わった。`test_so_compare_version.sh` は、このスクリプトのハッシュを期待値に持っていて落ちた。テストに書かれた手順のとおり、期待値を新しいハッシュに変えた。振る舞いは変えていないので、宣言したバージョンは上げていない。
- `oe recover` の画面の文は、README が `lib/seat.sh` の書く文を引用していた。README だけを先に直して、引用が1か所食い違った。引用の元を探して直した。

## 一緒に直した文の組

画面に出す文を変えると、それを照らすテストと、その文を引用する文書も変わる。次の組は、同じコミットで直した。

| 文を出す所 | 照らすテスト | 引用する所 |
|---|---|---|
| `bin/oe`（sandbox の中で止まる案内・help） | `test_oe_entry.sh` | `bin/README.md` |
| `bin/oe-handoff`（`prepare`・`take`・`retire` の案内） | `test_handoff_prepare.sh`・`test_handoff_take.sh`・`test_handoff_take_declaration.sh`・`test_handoff_retire.sh`・`test_lease_handoff.sh` | `doc-flow-guardrail`・`bin/README.md` |
| `bin/oe-register`・`lib/lease.sh`（名前が要るときの案内） | `test_lease.sh`・`test_multi_supervisor.sh`・`test_oe_register.sh` | `doc-flow-guardrail` |
| `bin/oe-recover`・`lib/seat.sh`（復帰の案内・席の註） | `test_oe_recover.sh`・`test_handoff_take.sh` | `bin/README.md` |
| `bin/oe-lease`・`lib/lease-finish.sh`（閉じる前の検証の結果） | `test_lease_finish.sh`・`test_supervisor_rename.sh` | `delegate-task` |
| `lib/supervisor-rename.sh`・`lib/supervisor-dir.sh`・`lib/supervisor_rename_files.py`（名前の付け替え） | `test_supervisor_rename.sh`・`test_supervisor_dir.sh`・`test_merge.py`・`test_ledger.py` | `judgment-board-flow`・`bin/README.md` |
| `bin/oe-confirm`（検知器の鮮度） | `test_oe_confirm.sh` | `bin/README.md` |
| `scripts/so-compare.sh`・`lib/so-verdict.sh`（Codex のツールの障害） | `test_so_verdict.sh`・`test_so_compare_version.sh` | `so-compare`・`peer-ai-review` |
| `lib/agent.sh`（Codex の子に渡す決まりの文） | `test_agent.sh` | `bin/README.md` |

## 変えた見出しと題

owner の答え（GATE 3）のとおり、見出しと decision の題も直した。前の題で探す人のために、対応を残す。過去の plan・episode・discussion は前の題のまま指している。

| 文書 | 前 | 後 |
|---|---|---|
| `cloud/README.md` | 一覧に入れたものの既知の穴 | 一覧に入れたものの既知の問題 |
| `document-format.md` | 10. 遷移規則（タスク種別 → 入口層） | 10. 遷移規則（タスク種別 → 最初に書く文書） |
| `document-format.md` | 13.4 dead-pointer の張替（昇格の1単位） | 13.4 dead-pointer の更新（昇格の1単位） |
| `humanize-ja/SKILL.md` | Web 版の Claude や ChatGPT で使うとき | Web の Claude や ChatGPT で使うとき |
| `paste-prompt.md` | Web 版の Claude や ChatGPT に貼る文 | Web の Claude や ChatGPT に貼る文 |
| `runbook-authoring/SKILL.md` | AI の入口のスキルに書く文 | AI が最初に読み込むスキルに書く文 |
| `so-compare/SKILL.md` | Codex の道具の障害（#448） | Codex のツールの障害（#448） |
| `unmet-gate-check/SKILL.md` | 判定は5値で返す（畳まない） | 判定は5値で返す（別の値にまとめない） |
| `2026-10-24-decision-536-one-pager-question-cards.md` | 題: html-one-pager の問いのカードと答え方 — 書き方は塊のまま検査で止め、答えたカードはブラウザの開閉で畳み、一覧から選ぶ問いは表を名指してどの判断のページにも置く | 題: html-one-pager の問いのカードと答え方 — 書き方は塊のまま検査で止め、答えたカードはブラウザの開閉で折りたたみ、一覧から選ぶ問いは表を名指してどの判断のページにも置く |
| `2026-10-24-decision-536-one-pager-question-cards.md` | 決定2（ブラウザの開閉で畳み、JS は答えに応じた1回だけ） | 決定2（ブラウザの開閉で折りたたみ、JS は答えに応じた1回だけ） |
| `2026-10-24-decision-536-one-pager-question-cards.md` | 決定4（回収の確かめと表の除き方） | 決定4（回収の確認と表の除き方） |
| `2026-10-29-decision-558-one-pager-tabs.md` | 題: html-one-pager のタブ — 定義はデータの tabs に1つだけ置き、本文はパネルだけを書き、帯は答える部品の帯と同じ貼り付く箱に入れ、切り替えは別の小さな JS が1つの入口で受け持つ | 題: html-one-pager のタブ — 定義はデータの tabs に1つだけ置き、本文はパネルだけを書き、帯は答える部品の帯と同じ貼り付く箱に入れ、切り替えは別の小さな JS が1か所で処理する |
| `2026-10-29-decision-558-one-pager-tabs.md` | 決定4（帯の置き場・静的に描く・別の小さな JS・1つの入口） | 決定4（帯の置き場・静的に描く・別の小さな JS・1か所での処理） |
| `bin/README.md` | oe — 入口（verb をサブコマンドで振り分ける・#605） | oe — verb をサブコマンドで振り分けるコマンド（#605） |
| `2026-07-09-decision-238-239-succession-watchdog-lean-arch.md` | 注意点・残る穴（段階1 でカバーしない） | 注意点・残る抜け（段階1 でカバーしない） |
| `2026-10-07-decision-411-branch-promotion-in-same-pr.md` | 題: 枝の作業から出た昇格は同じ PR に入れてマージ前に着地させる — ゲート6 の昇格は作業層に残ったものに絞る | 題: ブランチの作業から出た昇格は同じ PR に入れてマージ前に着地させる — ゲート6 の昇格は作業層に残ったものに絞る |
| `2026-10-07-decision-411-branch-promotion-in-same-pr.md` | 枝の作業から出た昇格の範囲（owner の裁定・2026-10-07 の2回目） | ブランチの作業から出た昇格の範囲（owner の裁定・2026-10-07 の2回目） |
| `2026-10-18-decision-391-post-approval-plan-change-classes.md` | 題: 承認のあとの plan の変化は効果で3つの級に分け、owner の再承認は「変更」だけに求める — baseline は承認時の commit で固定し、一致は変化の検知にだけ使う | 題: 承認のあとの plan の変化は効果で3つのレベルに分け、owner の再承認は「変更」だけに求める — baseline は承認時の commit で固定し、一致は変化の検知にだけ使う |
| `2026-10-25-decision-538-judgment-board-flow.md` | 題: 判断ボードの流れは engine の部品のスキルに書き、待たせた問いは台帳で持ち、「追加」の印は回収のあとの案内で外し、台帳には書き足す道具を足す | 題: 判断ボードの流れは engine の部品のスキルに書き、待たせた問いは台帳で持ち、「追加」の印は回収のあとの案内で外し、台帳には書き足すツールを足す |
| `2026-11-08-decision-355-supervisor-recovery.md` | 題: #355 応答しない統括の復帰は、同じ会話のまま binding を張り替え、派生の記録を lease から作り直す | 題: #355 応答しない統括の復帰は、同じ会話のまま binding を更新し、派生の記録を lease から作り直す |
| `2026-11-08-decision-355-supervisor-recovery.md` | D1 同じ会話の復帰では generation を進めず、binding だけを張り替える | D1 同じ会話の復帰では generation を進めず、binding だけを更新する |
| `2026-11-10-decision-605-single-entry-command.md` | 題: engine の入口を oe の1本にし、verb はファイル名 oe-<verb> のとおり平らに並べ、束ねるのは verb の中のサブコマンドにする | 題: engine のコマンドを oe の1本にし、verb はファイル名 oe-<verb> のとおり平らに並べ、束ねるのは verb の中のサブコマンドにする |
| `2026-11-10-decision-605-single-entry-command.md` | 決定1 入口の名前は oe にし、1サイクルの本体は oe run に移す（Q103） | 決定1 コマンドの名前は oe にし、1サイクルの本体は oe run に移す（Q103） |
| `2026-11-10-decision-605-single-entry-command.md` | 決定3 入口は振り分け役に徹し、呼び出し元の状態を何も変えない | 決定3 oe は振り分け役に徹し、呼び出し元の状態を何も変えない |
| `2026-12-08-decision-726-vitals-single-job.md` | 題: engine は人が手で打つ工程を仕組みに入れず、統括の見張りは1本の launchd の job が開いている統括の全員を見て、その job は engine のコマンドが登録し直す | 題: engine は人が手で実行する工程を仕組みに入れず、統括の見張りは1本の launchd の job が開いている統括の全員を見て、その job は engine のコマンドが登録し直す |
