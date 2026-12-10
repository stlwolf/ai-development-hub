---
name: doc-flow-guardrail
description: ドキュメントフロー全体の地図・委譲 brief の固定節テンプレ・新 repo/新統括の cold-start 手順を注入する薄い枠。統括が子へ委譲する brief を組むとき、memory の無い新 repo/新統括セッションでフローを立ち上げるとき、統括が計画的な交代を始めるとき（前任側）、応答しなくなった統括の会話を resume して復帰させるとき、蒸留5層のどの層・どの遷移・どのゲートでどのスキルを必ず通すか確認するときに使用する。中身の品質基準は個別スキルへ routing する（枠は薄く保つ）。
---

# doc-flow-guardrail — ドキュメントフロー・ガードレール枠

AI 駆動開発のドキュメントフロー全体を「注入可能な枠」として外部化する。フロー制御を統括の暗黙知に載せず、このスキル1本で立ち上がるようにするのが目的。

## いつ使うか

- 統括（親）が子へ委譲する **brief を組むとき**（固定節を手書きせず本スキルから貼る）。
- memory の無い **新 repo / 新統括セッション**でフローを立ち上げるとき（cold-start）。
- 蒸留5層の**どの層・遷移・ゲートでどのスキルを必ず通すか**を確認するとき。

## 位置づけ（二層・薄い枠）

本スキルが持つのは **(a) 各層の大原則1行** と **(b) 遷移・ゲートごとの「必ず通すスキル」routing 表** の2つのみ。**到達性の穴を塞ぐための例外が3つある。統括の計画的な交代の工程（④）・応答しない統括の復帰の工程（⑤）・`oe-*` の在り処の解決（「verb 解決規約」節）は、routing 先が同じ穴を持つため本スキルが持つ。** **中身の品質基準は個別スキルが持つ**（spec-card / kickoff-to-plan / adversarial-review / episode-retrospective / predecision-exploration / implementer-contract）。枠を薄く安定に保ち、基準は各スキルで独立にイテレートする。

3軸分離: **本スキル = 文書軸** / `orchestration-toolkit` = ツール軸（oe-*） / `delegate-task` = 操作軸（親子委譲）。

## spec 解決規約（case-C・全消費者共通）

正本仕様 `document-format.md` の参照はこの規約で解決する:

- **hub ワークスペース**: repo root から `canonical/orchestration-spec/document-format.md`。
- **sync 済ハーネス**: 各設定ルート下 `orchestration-spec/document-format.md`（例 `~/.claude/orchestration-spec/document-format.md` / `~/.cursor/…` / `~/.codex/…`）。
- **節参照は節タイトル主・番号従**（例「SO モード」節〔§4.1〕）。番号は spec 編集で drift しうるためタイトルを first-class に。

以降この doc で `document-format.md` と書くときは上記で解決する。

## skill 解決規約（スキルを名前で指されたとき・全消費者共通）

brief や固定節がスキルを名前で指す（`implementer-contract`・`episode-retrospective`・`judgment-board-flow` など）とき、エージェントのスキルの読み込みに頼らず、ファイルで解決して読む:

- **hub ワークスペース**: repo root から `canonical/skills/<名前>/SKILL.md`。
- **sync 済ハーネス**: 各設定ルート下 `skills/<名前>/SKILL.md`（例 `~/.claude/skills/…` / `$CODEX_HOME`（既定 `~/.codex`）`/skills/…` / `~/.cursor/skills/…`）。
- **読む前にファイルの有無を確かめ、無ければ依頼元に聞く**（配られていない環境のため）。どのエージェントのスキルの仕組みにも頼らないので、Claude 以外の子にも同じ書面が通る（#562）。

## verb 解決規約（`oe-*` をどこから呼ぶか・全消費者共通）

**verb は入口 `oe` から `oe <verb> [引数...]` で呼ぶ**（例: `oe send --to-parent '…'`・`oe recover hint -w .`・`oe handoff take …`）。入口は engine の `bin/` の隣の `oe-<verb>` を `exec` するだけで、引数・標準入出力・終了コードは verb のまま返る。`oe-<verb>` の素の名前（`oe-send` など）は PATH に無いので使わない。

1. **`command -v oe` で入口が PATH に在るかを見る。** 在れば `oe <verb>` で呼ぶ。
2. **無ければ engine の checkout の `bin/oe` を直接指す**（hub のワークスペースなら `projects/orchestration-engine/bin/oe <verb>`）。入口は直接のパスで呼んでも同じに動く。checkout の在り処が分からなければ owner に聞く。
3. **呼んだあとに exit code を確かめる。** 入口は verb の終了コードをそのまま返すので、終了コードだけでは入口の誤りか verb の誤りかを決められない。127 のときは標準エラーを読み、`oe: no such verb` なら入口が verb を見つけられず何も実行していない。`oe` そのものが見つからない（`command not found`）なら入口が無い。それ以外の 127 は verb の中で起きたもので、verb が途中まで進んでいることがあるので、出力を読んでから打ち直すかを決める。2 は呼び方の誤りである（入口と多くの verb で共通）。

verb の一覧は `oe --help` で出る。その1行目が engine の `bin/` の実体のパスで、各 verb の詳細を書いた `bin/README.md` はそのディレクトリにある。verb ごとの使い方は `oe <verb> --help`。配布対象の正本（`~/bin` に何が張られるか）は `orchestration-toolkit`。

## ① フロー全体地図

```text
committed 蒸留層（git 管理・正本）
    discussion ─→ kickoff(opt) ─→ plan ─→ episode ─→ decision(ADR)
                                    ↑ 昇格（「昇格義務」節・設計級 + durable な証拠/知見）
machine-local 作業層（.oe/・gitignored・使い捨て）
    brief / report / claim / handoff / board / so-prompt / 作業層 plan / …
    tmp/ : SO・探索の生出力（さらに揮発的）
raw log 層（docs/raw-logs/・gitignored・verbatim・別レイヤー）
```

- 2層 + raw log 層の定義は `document-format.md`「2層構造」節〔§2〕。
- 入口層の選び方（タスク種別 → 入口層・省略条件）は「遷移規則」節〔§10〕。**plan は実装系で必須**・kickoff はオプション層。

各層 → 個別スキル索引:

| 層 / 操作 | 必ず通す / 使うスキル |
|-----------|----------------------|
| issue 着手（issue 起点の作業の入口） | `issue-intake`（gate 0・issue 起点は必須。深掘りの合図が出たら `question-driven-design` へ） |
| discussion（設計着手前・探索） | `question-driven-design`（gate 0）/ `predecision-exploration`（gate 1）/ `research-intake`・`oss-research-session`（調査入口） |
| kickoff（オプション層） | `plan-to-kickoff` / `spec-card`（フォーマット） |
| plan（実装系で必須） | `kickoff-to-plan` / `spec-card` / 設計SO（gate 2） |
| 実装（委譲） | `implementer-contract`（返却契約）/ `delegate-task`（親子操作）/ `orchestration-toolkit`（ツール軸） |
| owner への問いと答えの回収（子の問い・ゲートの承認・SO の採否） | `judgment-board-flow`（統括ごとに1枚の判断ボードに載せ、答えを回収して渡し、受け取りまで確かめる。子の問いの書き方も持つ） |
| episode | `episode-retrospective`（closure）/ `spec-card` |
| decision / ADR | `spec-card` |
| 昇格（作業層 → committed） | `document-format.md`「昇格義務」節〔§13〕 |

## ② 委譲固定節テンプレ（brief に貼る）

**固定節はそのまま貼る**（手書きしない）。可変節の `[...]` だけ埋める。二層構造の「大原則1行」は、この固定節が実体である。

````markdown
## 規律（固定・必ず守る）

- **plan-first**: 実装を進めるのは owner HG（ゲート3）の後。それまでは計画だけ作って STOP し、plan doc のパスを親へ報告する。HG の前に plan を **draft PR** に載せて owner に pre-review してもらうのは可（draft のまま置き、マージしない）。**plan は作業のブランチに載せ、実装の最初の PR と一緒に着地させる** — plan だけの PR を単独で default ブランチへ着地させてよいのは、owner が明示的にそう裁定したときだけ。同じブランチで作った episode・knowledge と、ブランチの作業から出た昇格（decision・discussion への追記）もそのブランチの PR に載せる（knowledge を別 PR に分けてよい条件は `episode-retrospective` の収穫フローが持ち、そちらは owner の裁定を別途要さない。ブランチの作業から出た昇格を別 PR に分けてよいのは、owner が明示的に裁定したときだけ）。
- **worktree は子が自作**（`branch-naming` に従う）・統括は hands-off（事前作成しない）。
- **episode 義務**: 着手時に枠を作成・作業中は随時追記・closure はマージ前（後追い再構成は冒頭に `reconstructed` を明示）。**追記は closure から指せる形で残す** — 判断の why・失敗と撤回の経緯・棄却した選択肢・tier のトリガに当たる出来事は、起きたその場で節を立てて書く。closure ではそれを再掲せず本文を指す（`episode-retrospective` の read/write 契約）。
- **昇格の印**: 「これは昇格を考えるべきかもしれない」と思った**その場で**、本文に `昇格の印: <1行>` を**行頭の裸行**として置く（**囲むと印にならない**）。規約は `document-format.md`「ライフサイクル規範」節。印は候補であって判定ではないので、迷ったら置く。
- **昇格規則**: ブランチの作業から出た昇格（設計級 / durable な知見）は、**遅くともマージ前に**昇格して**このブランチの PR に入れる**。**昇格先は内容の種類で選ぶ** — 探索・却下・軌跡が主なら discussion、確定した判断なら decision、実行記録なら episode、durable な証拠・知見は文脈により episode か decision、収穫基準を満たす negative knowledge は型付き knowledge store（正本は `document-format.md`「昇格先の型選択」節〔§13.3〕）。入るのはこのブランチの変更についてのもので、**このブランチと関係ない仕組みについての判断は入れない**（決めるのはその仕組みを扱う作業の担当である。気づいたことは episode の follow-up の行き先や issue に残し、作業層だけに置かない）。**実行するのはブランチの担当（委譲なら子）**で、closure の昇格の判定は最後の確認である（`required` と判定したものを「実行はゲート6」として残さない）。作業層に残った昇格は、ゲート6 で worktree 掃除の前に拾う。committed→working の参照は昇格先へ張り替える（詳細 `document-format.md`「昇格義務」節〔§13〕・1行版は同じ節の「#248 からの参照粒度」〔§13.6〕）。
- **報告の宛先**: **(1) 明示された宛先（直近の指示と brief の「報告の宛先」のうち新しいほう）→ (2) `oe send --to-parent`** の順で決める。`--to-parent` は、**`OE_LEASE_ID` がある子**なら自分の lease の親の lease へ送る。親の lease のいまの持ち主のペインを引き、そのペインのプロセスが本人であることを確かめてから送るので、**統括が交代しても後継へ届く**。本人を確かめられないときは送らずに exit 5 で止まるので、生きた統括を `oe-tree` で探して照会する。**`OE_LEASE_ID` が無い子**では、`--to-parent` は `$PARENT_TMUX_PANE` に落ちる。`$PARENT_TMUX_PANE` は**起動時に焼き込まれた値で、あとから書き換わらない**（`oe-delegate` が環境変数として渡すだけで、差し替えの口を書き出さない）ので、**統括が交代すると停止した前任を指したまま残る**。brief も前任が書いたものなら同じく古い。**明示を受けたら、その pane が `oe-tree` に生きたノードとして出ることを確かめてから採る**（遅れて届いた古い明示を掴まないため。交代の直後なら現統括は root として出るが、入れ子の委譲では親は中間ノードなので root とは限らない）。**確かめられないときは送らず、木に出ている生きた統括へ照会する。** この規則は、同じ配布物の他のスキルが書く `oe send "$PARENT_TMUX_PANE"` や `oe send --to-parent` に**優先する**。 `oe-send` は生存しない `%N` を exit 1 で弾くので**死んだ宛先へ黙って送ることはない**が、**exit 0 は配送の成功を意味しない**（取り込みの確認は受領印の層・下記）。**`oe-report` は `PARENT_TMUX_PANE` を先に読むので、交代のあとは使わない。**
- **受領の印**: 統括から届く1行の文末の `[oe:<26文字>]` は配送の受領印で、依頼の一部ではない。写さず、コマンドに含めない（Codex の子には起こしの1行の `-c developer_instructions` でも同じ決まりが入る・#562）。名前だけで指されたスキルは「skill 解決規約」節でファイルを引いて読む。
- **報告2段構え**: file が正本・`oe-send` の1行はポインタ。**呼び方は「verb 解決規約」節のとおり `oe send …` にする**（`oe-send` の素の名前は PATH に無い）。**入口が無いのに `oe` を呼ぶと `exit 127` になり、送れていないのに送ったつもりで止まる**ので、送信後に exit code を確かめる。pane 引数を変数で渡すなら double-quote・**メッセージ引数は single-quote**で literal 化し**改行バイトを含めない**。
- **返信は画面でなく `oe-send` で返す**: 親からの問い（停止してよいか・状態はどうか等）に**画面へ書くだけでは親に届かない**。答えは必ず `oe send %N` で返す（`%N` は上の「報告の宛先」で決めた宛先に置き換える）（実例2件・#336）。逆に**親からの指示が長時間来ないと感じたら**、`oe-confirm` で自分宛の送信の到達状態を確かめ、**受領を確認できないなら親へ照会する**（子が自分で切り分けた実例あり・#336）。**「受領印が無い＝落ちた」と断定しないこと** — 印が無い理由には「受け手が印を書けなかった」「計装を確認できない」が混じっており、実測ではそちらが多数派だった。`oe-confirm` はそれを分けて出すので、断定でなく「確認できていない」として照会する。
- **malform hygiene**: 子ペインの生 capture を会話へ貼らない。要約するか path（ファイル/ログの場所）で渡す。
- **問いの書き方**: 統括や owner に判断を求める問いは、`judgment-board-flow` の「子の問いの書き方」節のとおり、html-one-pager のページのデータ（種別 `approve`・カードと選ぶ表の key は `i<issue>_` で始める・札は書かない）で `.oe/question-<issue>-<n>.json`（統括のワークスペースの根の作業層。統括と別のリポジトリで作業する子は、同じ節の決まりでファイル名と key にリポジトリの名前を入れる）に書き、`build.py check` を通してから、パスを「報告の宛先」へ `oe-send` で送る。最後に「待つ」（答えが無いと先へ進めない）か「続ける」を書く。**Markdown の問いのファイルは書かない。対話の選択肢（質問のメニュー）は使わない。** owner が答えるページを出すのは統括で、子は出さない（統括が自分の判断を足して判断ボードに載せる）。
- **out-of-scope は実装せず surface**（`implementer-contract`。完了判断・レビューに影響するもののみ）。
- **指示矛盾ガード**: 親の指示が brief の終端定義または plan の step 構成と矛盾する場合は、**従う前に**矛盾を指摘して確認を取る（順序は「指摘 → 確認 → 従う」・不服従ではなく確認要求）。矛盾に当たるのは (a) 終端の再定義 (b) 未達 step の飛び越し (c) step の要件の弱体化。**step ID が書かれていること自体は免責にならない**（指された位置までの義務が履行済みかで判断する。履行済みの位置への指定・差し戻しは矛盾ではない）。正本と弁別子は `implementer-contract`。
- **承認のあとに plan が変わるとき**: ゲート3 のあとに plan を直すことは禁じない。変わり方は効果で3つの級に分ける。**記録**は、済み印・結果・status の更新で、承認した内容そのものは変わらない。子が自分で動かしてよく、申告も受け付けも要らない。**補正**は、承認の母集団と owner が決めたことを変えず、新しい結果・対応範囲・作業義務・設計判断も足さない直しである。母集団とは step 集合・要件・ゲート・終端を指す。裁定や指摘を書き込む・承認済みの結果を確かめる検査を強める・衛生の置き換え・文言や構成の整理がこれに当たる。子は申告して進めてよく、統括が次の報告で差分を確かめて受け付ける。**変更**は、step を削る・要件を弱める・ゲートを飛ばす・終端を書き換える・新しい作業義務や設計判断や対応範囲を足す直しである。**実行する前に**統括へ照会し、owner の再承認を経る。級の決め方は、記録だけの更新を先に除き、残りについてまず変更に当たるかを見て、当たらないものを補正とする。級は出どころ（裁定・SO・Copilot・照合）でなく効果で決める。1つの修正に級が混じるなら分けて見て重い側で扱い、迷ったら重い側に置く。補正と変更は末尾の「ゲート3 のあとの変更」節に置くことを推奨する。申告の形と確かめる項目は `implementer-contract`。
- **マージ・worktree 掃除・issue close はしない**（親 / owner の Human Gate＝gate 6）。
- **ephemeral-ID hygiene**: 揮発的なローカル文脈の識別子（tmux pane ID・lease_id 等）を、commit され共有される成果物（4層 doc・issue・PR・commit・comment）に durable な参照として焼き込まない。role / issue / PR / SHA を使う（例外＝gitignored 作業層 / 形式例示 / 計測 evidence / verbatim raw-log）。
- **work-routing / handoff**: 委譲 work の handoff 先を brief で明示する。ad-hoc subagent で work を stranded にしない（pipeline: plan → episode → 昇格 に乗せる）。
- **client 識別子を入れない**（org / リポ / issue 名は generic な placeholder で例示）。
- **SO を通す**: gate 2（設計SO）・gate 4（実装SO）は常に必須（「通すか」は固定。モード / レーンは可変＝下記）。
- 参照: `implementer-contract`（実装委譲時は必読契約）/ `doc-flow-guardrail`（本スキル・フロー全体）/ `document-format.md`「ゲート配置」節〔§11〕。

## negative knowledge（採用 item・可変・無ければ「採用なし（列挙完了・候補 N 件確認）」）

<!-- 手順は本スキル「negative knowledge 注入」節。列挙 → 採否 → 採用分だけ 1 item を複数行で貼る。本文 verbatim は貼らない（正本は store）。 -->

- `<item id>`
  - 適用理由: [今回のタスクとの具体的な接点]
  - 教訓（行動変更）: [「〜するな」「〜を確認せよ」の一行]
  - trigger: [効く状況] / landing: [nl | guard-candidate]
  - item: [repo-root 相対の item path（教訓全文への導線）]
  - source: [source.ref（出典＝収穫元 episode / PR / URL。教訓本文ではない）]

## タスク（可変・埋める）

- issue: #[N]
- 認識合わせ: [確定版コメントの URL（`issue-intake`）／ 省略（owner の指示）／ 対象外（issue の無い作業）]
- scope: [このタスクで作る / 変えるもの・境界]
- 受け入れ基準: [検証可能な条件]
- branch: [prefix]/#[N]_[slug]（`branch-naming`）
- SO モード: so.design=[weak|strong] / so.impl=[weak|strong] / reason=[なぜ] / lanes=[設計3・実装2 等]
- 参照（タスク固有）: [読むべき issue / doc / コード]
- 成果物の置き場: [plan / episode / 変更対象]
- 報告の宛先: [%N（統括がそのとき自分のペインを引いて書く。前の brief から写さない）。空欄なら子は `oe send --to-parent` で送る（`OE_LEASE_ID` の無い子は `$PARENT_TMUX_PANE` に落ちる）]
````

**固定 vs 可変の境界**: 「SO を通すか」「昇格するか」「報告の形」はタスクに依らず固定。「SO のモード / レーン」「scope」「受け入れ基準」はタスク risk 依存で可変。

## negative knowledge 注入（`match` と `inject`）

brief 組立時に、過去の失敗から蒸留した negative knowledge を突合（`match`）し、注入（`inject`）する（消費側の輪を閉じる）。枠は薄く保ち、コマンドの詳細は routing 先（store の README・`orchestration-toolkit`）に委ねる。

1. **列挙（`match`）**: `knowledge-list` で store の item を蒸留木横断で列挙する（read-only・全件）。`match` では完全性のため常に `--strict` を付ける（崩れ item を skip したまま成功扱いにしない）。store の置き場は関係で解く（item は収穫元 episode と同じ蒸留木の `knowledge/items/` ＝ item の `source.ref` と同じ木）。特定の repo パスを覚える必要はない。
2. **採否（`match`）**: 統括が列挙を見て、今のタスクに効く item を選ぶ（v0 は全件列挙 + 統括の意味判断・機械 matcher なし）。`landing: guard-candidate` の item は NL として注入せず guard 経路の候補として扱う。採否は brief の slot（作業層）に残し、item の `observations` には書かない（`observations` は `observe` の担当・境界を保つ）。
3. **注入（`inject`）**: 採用分を上の「negative knowledge」slot に貼る。教訓の一行は「次にどう行動を変えるか」を書く。教訓の全文へは `item`（item path）で辿り、出典へは `source`（`source.ref`）で辿る（両者は別物）。矛盾する item を同時に採用しない。
4. **往復の締め（観測記録 `observe` への引き渡し）**: slot に載せた item の集合が、そのまま観測の対象集合になる。委譲先の子は closure 時に slot の**全 item** へ観測を1レコードずつ書き戻す（手順は `episode-retrospective` の観測書き戻し Step・機会が無ければ `no_opportunity`）。統括は完了報告の fact-check で「slot の item id == 観測を足した id」を照合する。
5. **二段階のチェック**: `--strict` が見るのは「item を列挙できたか」だけで、観測台帳のスキーマ完全性は見ない。列挙のあとに `validate-knowledge` を items ディレクトリへ回す（列挙 verb は validator ではない）。列挙が制御候補フラグや `integrity` を出した item は、この2段階目のチェックで中身を確かめる。
6. コマンドのオプション・exit code・snapshot の意味論は store の `knowledge/README.md`（+ `orchestration-toolkit`）を参照する（枠にコマンド詳細を焼かない）。

## ③ cold-start（新 repo / 新統括セッション）

**統括 spawn の入口**: あなたが並列統括として起動された場合（`oe-delegate` で子登記後に `oe register root --force` で並列 root へ自己昇格した、spawn を経ず手動起動した、**または `oe-handoff` の計画的な交代で後継として起きた**）は、まずこのスキルを読んで cold-start（フロー地図・routing・固定節テンプレ・spec 解決規約）を立ち上げてから統括業務に入る。

memory が無くても、このスキル1本を読めばフロー + 参照ポインタが立ち上がる:

1. フロー地図（①）と routing 表（下記）で、いま居る層と次に通すゲートを掴む。
2. 委譲するなら固定節テンプレ（②）を brief に貼り、可変節を埋める。
3. spec の詳細は「spec 解決規約」で `document-format.md` を開く。
4. 手動起動した統括ペインは `oe register root` で自己登記する（spawn を経ないため registry に出ず oe-tree / cockpit `--pick` に現れない → 登記で root として可視化・jump 可）。既存 pane を自分の下へ委譲登記するなら `oe register link %N`。**verb は入口 `oe` から `oe <verb>` で呼ぶ（「verb 解決規約」節）。**
   - **同じリポジトリに統括がもういるとき（2人目以降）は、名前を付けて席を取る**（`oe register root --name <統括の名前>`。名前は英小文字で始まり、英小文字・数字・`-` の24文字まで）。名前のある統括の文書（引き継ぎ文書・席の宣言・判断ボードのデータと台帳・見取り図）は `.oe/supervisors/<統括の名前>/` に置き、`oe tree` には root `cockpit <統括の名前>` として出る。名前の無い統括が独立に2人いる形は、文書が混ざらないことを保証しない（`oe register root` は止めずに警告だけ出す）。**名前のある統括が開いているリポジトリと、名前の無い置き場を付け替えで閉じたリポジトリでは、名前の無い `oe register root` は止まる**（登記も lease も書かない）。出力の案内のとおり、交代の後継なら `oe handoff take` を打ち、新しく立てるなら `--name` を付ける。同じ名前や、フォルダが残っている名前では席を取れない。判断ボードは全員で1枚に合わせる（`judgment-board-flow` の「統括が複数いるとき」節）。見張りの `oe-vitals` は1本の job が開いている統括の lease を全員見るので、統括を足しても job は足さない（#726）。子への書面の「報告の宛先」には「`oe tree` に root `cockpit <統括の名前>` として出ることを確かめてから送る」と書く。
   - **いまいる統括に名前を付けるとき・名前を変えるときは、その統括が自分の Bash から `oe register rename --name <新しい名前> --board <いまの席の宣言>` を打ち、終わるまで待つ。** 文書（引き継ぎ文書・席の宣言・判断ボードのデータと台帳・見取り図）は新しい置き場へ移り、元の置き場は閉じる。打っているあいだ、判断ボードのファイルや引き継ぎ文書をほかのツールで並べて書かない。止まったら同じコマンドを打ち直す（もとの名前に戻るか、付け替えが終わる）。終わったら、出力の1行の案で、生きた子に新しい置き場を伝える。判断ボードの扱いは `judgment-board-flow` の「統括が複数いるとき」節の「名前の付け替え」にある。
5. **`take` は、前任の有効な退任の申告が無ければ止まる。止まったら前任に `prepare` の打ち直しを頼む**（`take` には `start` から受け取った引き継ぎ文書のパスを `--handoff` で渡す・#710）。**計画的な交代（`oe-handoff`）の後継として起きたなら、席を取ったあとに前任の生きた委譲子の登記を自分の下へつけかえる**（`oe register link %N`）。**任意の後片づけではなく交代の工程の一部**で、踏まないと子は停止した前任の下に残る（#390）。
   - **相手は `retire --execute` の出力の一覧から取る**（下見の `take` の一覧は古い）。**各行は `    - %N ラベル` の形なので、箇条書き記号を落とした先頭フィールドの `%N` だけを採る**（ラベルにも `%N` が入りうる）。**「数え直しができませんでした」と出たら0件に畳まず**、`oe-tree` で前任の下を拾う。
   - **順序は `retire --execute` のあと**（前任が生きているうちは guard が拒否する）。**間に別の作業を挟まず、停止の直後に打つ** — `oe register link` は相手が live かと現在の親しか見ないので、間が空くほど `%N` が別のペインに再利用されて無関係な相手を子に登記する窓が広がる。**拒否されたら `--force` を足さず、pane が再利用されていないかを確かめる。**
   - **検算は `oe-tree`。** **前任の pane が木に現れないこと**と、**引き受けた子が自分の下に出ること**を見る。**root の本数では見ない** — 前任の登記が消えても、つけかえ残しがあるかぎり前任は `?` という名前の root として木に残る。**前任が木に残っていたら、まずつけかえ残しを疑う**（再登記では子は移らない）。**子が0体なのに前任の登記が残る場合だけ**、`oe register root` を打ち直して登記への書き込みの契機を作る（冪等・`--label` と `-w` は省いてよい。**GC は掃けないことがあるので、消えたかは木で見る**）。
   - **つけかえは報告の宛先を直さない。** 子へ「報告の宛先は後継の pane である」ことを**明示して伝える**工程が別に要る（挨拶では塞がらない）。`retire --execute` が停止まで通った出力もこれを明示する。**`OE_LEASE_ID` を持つ子が `oe send --to-parent` で送る報告は、`take` が統括の lease を進めたので後継へ届く。** それでも、子が明示の宛先（前任の `%N`）で送らないよう、交代したことは伝える。
   - **自己登記は `take` が済ませている**ので、その「済んだこと」に出ていれば手順4 は要らない。**verb の呼び方は「verb 解決規約」節、`link` / `root` の guard と `--force` の可否は `delegate-task` へ。GC の挙動は engine の `bin/README.md` と `lib/delegate-registry.sh` にしかない**（スキル層に無い）。

**統括 succession は2つに分かれる。** 分かれ目は前任が自分の状態を申告できるかどうかの1点である。

- **計画的な交代（前任が応答できる）は本スキルが持つ。** verb は `oe-handoff`（`prepare` / `start` / `take` / `retire`）で実装済みである。**前任が踏む工程は下の ④**、**後継が踏む工程は上の cold-start の手順5**（登記のつけかえと、子への宛先の通知）。
- **復帰（前任が応答しない）は下の ⑤ が持つ。** verb は `oe-recover` である。同じ会話を resume した統括が自分で打つ（前任と後継が同じ会話なので、引き継ぎ文書は要らない）。

## ④ 計画的な交代を始める（前任側の工程）

**交代を始めるのは前任である。** 後継が踏むのは ③ の手順5 で、ここはその手前にあたる。**前任にできるのは3つだけ**（引き継ぎ文書を作る / 後継を起こす / 自己申告して閉じられる）で、席の紐付けと検算は後継の仕事である（材料が後継のプロセスの中にしか無いため・#390）。

**発火するのは2つ。** owner が「交代して」と言ったとき。もう1つは自分の context% が閾値に近いと気づいたときで、**この閾値は常駐の見張りが owner へ ping する値と同じ**である（既定 85%・`oe vitals --threshold`。**見張りは `context_pct > T` を超えたときに ping し、宛先は owner なので統括には来ない**）。

**owner の指示で始まったなら、その1回の指示で下の1から6まで通す。** 途中で owner に確認を取らない（**指示が1つで済むことがこの工程の狙いである**）。**自分の context% で始めたときだけ、5 の直前に画面へ1行書いてから打つ**（owner の指示を経ていないので、ペインが黙って増える形を作らない）。**返事は待たない。**

1. **`oe handoff prepare` を自分のセッションで走らせる**（Bash の cwd が worktree にあるときは `-w` に統括のワークスペースを渡す。自分の lease の workspace と違えば `prepare` は何も書かずに止まる）。機械で取れる状態（open PR・worktree・未 push・生きた委譲子・見張り・自分の session_id と context% と pid）が引き継ぎ文書の**機械が書く節**へ入る。**この節は毎回まるごと上書きされるので手で直さない。** 置き場の既定はワークスペースの `.oe/handoff.md`（名前のある統括は `.oe/supervisors/<統括の名前>/handoff.md`。`--out` か `OE_HANDOFF_FILE` で動かせる）で、**会話にしか無かったものを書く場所**なので、**その置き場がバージョン管理の対象外かを確かめる。** **exit 0 を確かめてから次へ進む** — `jq` が無い・目印が壊れている等で止まると、**古い機械の節のまま `start` してしまう。** **`prepare` は最後に、自分の lease のいまの generation へ退任の申告を書く**（後継の `take` は、前任の有効な退任の申告が無ければ lease を進めない。期限の既定は書いてから2時間・#710）。**exit 0 で終わらなかったときは、退任の申告がどの文書を指しているかを当てにせず、`prepare` を打ち直す。** 自分の lease を引けずに止まったときは、出力の案内に従う（`oe register root` で席を取る・`oe recover` で binding を自分に張り替える）。別の統括の有効な退任の申告が同じ文書を指していて止まったときは、別の置き場を `--out` で渡す（同じリポジトリの2人の統括は、同じ置き場を使えない）。
2. **人が書く節を4つとも埋める**（自己申告と残余 / owner が下した裁定と次のテーマ / 確立した運用 / 渡らないもの）。**前任にしか書けないのはここである。**
   - **自己申告の表**: **1列目に項目、2列目に処分**（`済んだ` / `引き継ぐ` / `取り消す` / `担当外`）を書く。**同じリポジトリのほかの統括が持つ PR と worktree は `担当外` と書き、3列目の補足に担当の統括の名前を書く**（後継は引き取らない。`retire` は open PR と worktree をリポジトリ全体で数えるので、書かないと止まる）。**読まれるのは自己申告の節にある表の、この2列だけ**なので、**PR 番号を3列目の補足に書くと処分にならない**（`| PR #501 | 済んだ | … |` の形にする）。未 push は項目名に `未 push`、worktree は path の最後の名前を項目名に入れる。
   - **自己申告と作業状態の照合で `retire` が止めるのは**、自己申告の節が無い / 表の行が0件 / 処分が語彙の外 / **機械の節が挙げた PR と未 push** / **実行時に在る open PR・未 push・main 以外の worktree**、が処分の付いた行に出てこないときである。**散文に書いても処分にはならない。** **open PR は作者で絞られない**ので、自分のでない PR にも処分が要る。**自己申告では直せない止まり方も別に在る**（`jq` や `gh` が無い・`git worktree list` が失敗する・board や pid の突合が合わない）。**止まる条件の正本は engine の `bin/README.md`（`oe --help` の1行目に出るディレクトリにある）。**
   - **残りの3節は機械が検査しない。** それでも**作り直せないのはここだけである**（観測できる状態は後継が何度でも取り直せる）。
3. **生きた委譲子は抱えたまま渡す。** 交代は子の数で止まらない。**後継がまるごと引き受ける**ので前任は看取らない（登記のつけかえと宛先の通知は ③ の手順5）。**件数が「数えられませんでした」と出たら0件に畳まない。**
4. **後継が席を取るのに要るものを、引き継ぎ文書の人が書く節へ書く。** **board の場所**（後継が `--board` か `OE_BOARD_FILE` で渡すもの。名前のある統括の席の宣言は `.oe/supervisors/<統括の名前>/` の中に置く。`take` と `retire` は、席の宣言の置き場と lease の統括の名前が合わなければ何も書かずに止まる）と、**文書を既定から動かしたならそのパス**（後継が `retire` に `--handoff` で渡すもの。`take` には `start` から受け取った引き継ぎ文書のパスを `--handoff` で渡す）である。同じリポジトリの2人の統括は、同じ置き場の引き継ぎ文書を使えない（1つの文書を指す有効な退任の申告は1つだけである）。**`take` と `retire` はどちらも board を要求し**、`take` は**書き込めることと、その board が `現統括:` の行で前任を宣言していること**まで要る。**渡す口は文書だけである** — `start` が送るのは文書のパス1行で、機械の節に board は入らず、前任のシェルの環境変数も後継へ渡らない。**owner への問いの判断ボードを使っているなら、その URL と、データのファイルと台帳のパスも書く**（機械の節には入らない。後継の扱いは `judgment-board-flow` の「統括が交代するとき」節）。
5. **`prepare` の出力の「次にやること」にある `start` の行（`-w` と `--handoff` が付いている）を、そのまま走らせる。** `start` は既定の置き場を `prepare` と別の方法で決めるので、`--handoff` を外さない。後継のペインが起き、引き継ぎ文書のパスが送られる。**後継は登記の子にしない**（報告の宛先がこれから閉じるペインに焼き込まれるため）。**ペインを起こしたあとの枝は2つ** — 一覧に現れなければ**送らずに exit 1**、現れたが送れなかったときは**手で貼る1行を出して exit 0** である。**終了コードだけで判断せず、出力を読む。** `start` が送るのは正規化した絶対パスで、後継の `take` はこのパスを `--handoff` で渡す。
6. **`start` のあとは新しい作業を始めない。** 自己申告のあとに open PR・未 push・worktree が動くと、**後継の `retire` がその食い違いで止まる**（下見でも `--execute` でも実状態を数え直す）。動かしたときの直し方は、後継の `take` が lease を進めたかで分かれる。見分けは `take` を打ったかではなく、前任の `oe lease whoami` が exit 7（この generation は退任している）を返すかで行う。
   - **lease が進む前なら、`prepare` を打ち直して自己申告を直す**（退任の申告も書き直される・**人が書いた節は消えない**）。`--out` を変えて打ち直したときは、起こした後継へ新しいパスを伝え直す（後継の `take` は、`start` が送った古いパスでは「文書が違う」で止まる）。
   - **lease が進んだあとなら**（`take` が席の宣言を書く前に止まって失敗を返した場合を含む）、`prepare` は打ち直せない。引き継ぎ文書の「前任の自己申告」の節を手で直し、後継に `retire` の下見を打ち直してもらう。
   - **交代をやめたときは、起こした後継のペインを閉じる。** 退任の申告は期限（既定は書いてから2時間）まで有効なので、閉じ忘れた後継が期限のうちに `take` を打つと、ふつうの交代と見分けられない。

**ここから先は後継である。** 後継は `take` → `retire`（下見）→ `retire --execute` → **③ の手順5**（登記のつけかえと宛先の通知）の順に進む。**`take` と `retire` には、文書に書いた board を `--board` で渡す**（`OE_BOARD_FILE` でも同じ）。**`take` には `start` から受け取った引き継ぎ文書のパスを `--handoff` で渡す**（既定は無い）。**`take` は前任の有効な退任の申告が無ければ止まる。止まったら前任に `prepare` の打ち直しを頼む**（退任の申告の期限の既定は書いてから2時間）。`retire` にも、文書を既定から動かしてあるなら `--handoff` を渡す。lease を進めたあと、席の宣言やイベントを書く前に止まった `take` は、打ち直すと lease を飛ばして席の宣言とイベントを書く（退任の申告は確かめない）。 **前任は自分のペインを閉じない。** verb の呼び方は「verb 解決規約」節、各 verb の詳細は engine の `bin/README.md`（`oe --help` の1行目に出るディレクトリにある）。

## ⑤ 応答しない統括の復帰（resume のあとの工程）

**統括のセッションが落ちた・ペインが消えた・tmux ごと再起動した**あと、owner が同じ会話を resume して「復帰して」と頼んだら、resume した統括が踏む工程である。前任が申告できる交代（④）とは別で、引き継ぎ文書は使わない。

**owner の側（統括が落ちているあいだは人にしかできない）**: 普通のシェルで `oe recover hint -w <workspace>` を打つと（入口 `oe` が PATH に無ければ「verb 解決規約」節のとおり engine の checkout の `bin/oe` を指す）、生きていない統括の lease ごとに `OE_LEASE_ID=… OE_GENERATION=… claude --resume <session_id>` の1行が出る。その1行をペインで打ち、resume した会話に「復帰して」と頼む。tmux ごと再起動したときは `--all` で子のコマンドも出る。

**統括の側**（「復帰して」を受けたら、その1回の指示で 1〜4 を通す）:

1. **`oe recover --board <board のパス>` を自分の Bash から打つ。** **呼び方は「verb 解決規約」節のとおり入口 `oe` から**（`oe-recover` の素の名前は PATH に無く、呼ぶと exit 127 で何もせずに止まる）。同じ会話なので generation は進めず、binding を自分に張り替え、board の現統括の表示と registry を lease の記録から作り直し、検算して event を書く。**何度打っても同じ結果になる**ので、止まったら出力の「次にやること」に従って直し、もう一度打つ。名前のある統括は、自分の席の宣言（`.oe/supervisors/<統括の名前>/` の中）を渡す。別の統括の席の宣言を渡すと、verb は書き換えずに止まる。**統括の名前の付け替えの途中で落ちていたら**、`oe recover` は binding だけを張り替えて止まり、`oe register rename` の打ち直しを案内する。打ち直して付け替えを戻すか終えてから、出たパスの席の宣言を `--board` に渡して `oe recover` を打ち直す。渡した席の宣言の置き場が付け替えで閉じていれば、verb は書き換えずに新しい席の宣言のパスを出すので、そのパスで打ち直す。
2. **止まったら、出力の3つの節（いまの状況・書いたもの／書かなかったもの・次にやること）をそのまま owner に伝える。** 前の claude が生きて残っているときは verb は閉じない。**閉じるのは owner で、統括は閉じるコマンドを打たない**（作業の途中のプロセスかを verb は見分けられない）。
3. **済んだら、出た一覧を読む。** 「送れなかった送信の履歴（要照合）」の brief・時刻で絞った報告と問いのファイル・古い子（lease を持たず、宛先が前のペインのままの子）。**要照合の一覧は未回収の報告の一覧ではない**ので、空でも子に照会してよい。古い子へ宛先を伝えるかは統括が決め、出たコマンドで送る。
4. **判断ボードと引き継ぎの文書を読み直して作業に戻る。** 判断ボードは `judgment-board-flow` の「統括が交代するとき」節の読み方で、台帳の最後の版から続ける。

**子も落ちていれば**、子ごとに owner が resume して「復帰して」と頼み、子も `oe recover` を打つ（子は `--board` 不要）。親と子のどちらが先でもよい（registry は lease の記録から作り直すので、あとから戻ったほうがそろえる）。各 verb の詳細と exit は engine の `bin/README.md`（`oe --help` の1行目に出るディレクトリにある）。

## routing 表（遷移・ゲート → 必ず通すスキル・二層構造の routing の層）

正本は `document-format.md`「ゲート配置」節〔§11〕。本表はその索引（1:1）。gate (0) のうち認識合わせは issue 起点の作業で必須（`issue-intake`）、`question-driven-design` は必要時のみ挿入する soft gate。(3)/(5)/(6) の owner HG は必須ゲート。

| # | 位置 | ゲート | routing スキル / ルール |
|---|------|--------|------------------------|
| 0 | 着手前（認識合わせは issue 起点で必須・`question-driven-design` は必要時） | issue 起点: 認識合わせの3つの出力を owner とすり合わせ、確定版を issue コメントに残す（親は作業に入る前と子へ渡す前に通す）。設計判断が多いとき: scope・考慮漏れ・着手可能性を人間とすり合わせ | `issue-intake`（合図で `question-driven-design`）/ `question-driven-design` + `implementation-gate-rule` |
| 1 | 設計判断の確定前 | ゼロベース代替探索を最低1回 | `predecision-exploration` |
| 2 | plan 確定前 | 設計SO（`so.design`） | `so-compare` / `oe-refute` / `oe-review`（弱）・`peer-ai-review`（強） |
| 3 | plan → 実装 | owner HG（人間ゲート） | `implementation-gate-rule` |
| 4 | 実装 → PR | 実装SO（`so.impl`）+ テスト実行 + Copilot | `so-compare` / `peer-ai-review` + `copilot-review-response` |
| 5 | PR → merge | episode closure（マージ前・後追いは `reconstructed`。ブランチの作業から出た昇格が同じ PR に入っているかの最後の確認を含む・`document-format.md`「昇格義務」節のトリガーの (1)）→ owner マージ | `episode-retrospective` + `document-format.md`「昇格義務」節〔§13〕 |
| 6 | merge 後 | issue close 判断（keep-open 明示）+ 作業層に残った昇格の拾い上げ（worktree 掃除の前・`document-format.md`「昇格義務」節のトリガーの (2)）+ worktree 掃除（親） | `branch-finish` + `document-format.md`「昇格義務」節〔§13〕 |
| S | elevated 子 spawn 時（委譲操作軸・別軸） | owner 承認ハンドシェイク: 分類器 block を見越して整形済み承認パッケージ + ダイジェストを spawn 前に先出しし、承認↔実行を binding | `delegate-task`（手順）+ `orchestration-toolkit`（規範） |
| C | 委譲を完了扱いにする前（委譲操作軸・別軸） | 未達のゲートと step を経緯抜きで照合（plan・委譲時の書面・ゲート表・観測可能な状態のみ／会話履歴・完了報告・ACK の散文は渡さない・境界は書面から導出し申告で受けない）。判定は5値・`unknown` を `fulfilled` に、`not-yet-due` を `not-applicable` に畳まない。baseline 不一致時は `invalid-baseline` のみで判定に入らない | `unmet-gate-check` |

- 行 **S** は蒸留フロー軸（0-6・「ゲート配置」節）ではなく**委譲操作軸**のゲート（「ゲート配置」節との 1:1 索引の対象外・番号を持たない）。子が **elevated**（`bypassPermissions` / 本番・機微アクセス）のときだけ発火し、通常のローカル auto 委譲は対象外。分類器は尊重する（迂回しない）。#262。
- 行 **C** も蒸留フロー軸ではなく**委譲操作軸**のゲート（「ゲート配置」節との 1:1 索引の対象外・番号を持たない）。人間の承認ゲートを越えた委譲アークの終わりに発火し、調査・plan 単位は対象外（終端が書面1箇所で足るため）。**この行は routing 上の位置であって発火機構ではない。** 起動を依頼側が覚えている必要がある限り、依頼側が完了扱いを誤る故障では同じ依頼側が起動も省略できる（規範と機械強制の分離は `document-format.md`「ライフサイクル規範」節を参照）。**起動を保証する層は #291 に park 済みで、行 C はそれを代替しない。** #289。
- **gate 3 の baseline 記録（委譲時のみ・委譲操作軸・「ゲート配置」節との 1:1 索引の対象外）**: 委譲アークで owner HG を通すとき、統括は **baseline を承認の記録と同じ場所に残す**。対象は3つ（**承認した plan / 委譲時の書面〔brief・固定節〕/ ゲート表の版**）。plan だけを守っても、固定節の義務やゲート表の版が入れ替われば同じ穴が開く。承認後に step が削られると、完了前の照合が**縮小された母集団を忠実に照合して「未達なし」を返す**ため、母集団の同一性を承認時に固定する。#289・#391。
  - **初回の記録**: **plan は承認時の commit で固定する**（内容は git が持つので digest を別に計算しない。作業層にあって commit できない plan は、書面と同じく全体の digest で固定する）。委譲時の書面は全体の digest をアルゴリズムと一緒に記録する。ゲート表はその版が入っている commit で固定し、照合はその commit から取り出した内容で行う。
  - **張り直し**: 承認のあとに plan か委譲時の書面が変わったら、統括は差分を見て級（記録・補正・変更。固定節の「承認のあとに plan が変わるとき」）を判定し、受け付けた版を entry として同じ場所に足す。entry には対象・変更前後の版・級・出どころ・確かめた項目それぞれの結果（`implementer-contract` の一覧）・受け付けた主体を書き、級が変更なら owner の再承認の参照も書く（欠けた entry は照合で無効になる）。entry は承認時の版から途切れずにつなげる（変更前の版は直前の版）。書面を変えるときは、変える前の全文の写しを承認の記録と同じ場所に残してから変える（digest から旧本文は復元できず、8項目の差分を確かめられなくなる）。**有効な版は対象ごとに、その対象を更新した最後の entry の変更後の版**で、無ければ承認時の版である。**owner の再承認を求めるのは「変更」の級だけ**で、記録と補正は統括の受け付けで足り、owner には完了の報告で entry の一覧を見せる（統括の級の判定の誤りは、ここで owner が捕まえる）。
  - **照合**: 完了前の照合は有効な版と比べ、entry の形式と連続性を承認時の版から辿って確かめる。この注記より前の形の記録（digest だけ）を持つ進行中の委譲には遡及せず、照合は記録のアルゴリズムで digest を比べる。照合手順と不一致時の扱い（`invalid-baseline` で判定に入らない）は `unmet-gate-check` が持つ。**gate 3 そのものの性質（plan → 実装の owner HG）は変わらない**（「ゲート配置」節は不変。再承認の条件を「変更」の級に限るのは、承認の対象を変えないものに再承認を求めないだけである）。

## 関連

- `canonical/orchestration-spec/document-format.md` — フロー定義の正本（2層 / 遷移 / ゲート / ライフサイクル / 昇格）
- `orchestration-toolkit`（ツール軸・oe-*）/ `delegate-task`（操作軸・親子委譲）/ `implementer-contract`（実装委譲の返却契約）
- `spec-card`（フォーマット適用）/ `episode-retrospective`（closure）/ `predecision-exploration`（gate 1）
- 棚卸し discussion `projects/orchestration-engine/docs/discussions/2026-07-12-discussion-doc-flow-stocktake.md`
