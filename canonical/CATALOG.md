# Canonical Resource Catalog

`canonical/` 配下の全リソース一覧。AI がコンテキスト読み込みの起点に使うためのエントリポイント。

## Language Convention

- **Rules**: English — ルール/原則はモデルの学習分布（CS 概念体系が英語ベース）と一致させるため英語で記述。断定的・厳格・端的な表現を使う
- **Skills**: Japanese — スキルはドメイン知識・コンテキストを含むため、ユーザーの思考言語（日本語）で記述。description（frontmatter）も日本語

## Skills (34)

| 名前 | 説明 | パス | depends |
|------|------|------|---------|
| adversarial-review | Plan/Specの品質チェック（Plan Review）と、実装完了後の仕様照合（Compliance Review）を行う | `skills/adversarial-review/SKILL.md` | — |
| arena-compare | arena-compare.shで複数モデルに同一プロンプトを並列投入し、回答を比較する | `skills/arena-compare/SKILL.md` | cli: arena-compare |
| branch-finish | ブランチ完了判定フロー（検証→4択→実行→クリーンアップ） | `skills/branch-finish/SKILL.md` | skill: worktrunk-worktrees, skill: pr-conventions, skill: conventional-commits |
| branch-naming | ブランチ命名規則を適用する | `skills/branch-naming/SKILL.md` | — |
| c4-architecture | 構造化データからC4アーキテクチャ図（Mermaid）を生成する記述スキル（4レベル視点・graph TD/classDef・AS-IS/TO-BE・サニタイズ指針・html-one-pager のページに載せるときのレベルの選び方と題の書き方） | `skills/c4-architecture/SKILL.md` | skill: html-one-pager |
| code-path-exhaustion | バグ調査で入力→出力のコードパスに未読がある限り外部要因の仮説に進まない。仮説を tmp/hypothesis-NNN.md に外部化し read-state を可視化（exhaustion-before-conclusion のバグ調査ドメイン層2・#77 の姉妹）。hypothesis-gate フックが N=3 で advisory 誘導 | `skills/code-path-exhaustion/SKILL.md` | skill: persistent-exploration, skill: episode-retrospective |
| conventional-commits | コミットメッセージをConventional Commits規約に従って生成する | `skills/conventional-commits/SKILL.md` | — |
| delegate-task | 親子 Claude Code セッション間の委譲操作（delegate / send / list / report）を自然言語から判断して実行する。tmux 環境前提 | `skills/delegate-task/SKILL.md` | — |
| diff-audit | PR diff全体を原則ベースでレビューする。4つの問いを軸に、チェックリスト外の問題も含めて拾う。既知パターンは各問いのヒントとして残す | `skills/diff-audit/SKILL.md` | — |
| doc-flow-guardrail | ドキュメントフロー全体の地図・委譲固定節テンプレ・cold-start を注入する薄い枠（DJ-11 二層＝大原則1行 + routing 表のみ・中身は個別スキルへ routing） | `skills/doc-flow-guardrail/SKILL.md` | skill: spec-card, skill: delegate-task, skill: episode-retrospective, skill: predecision-exploration |
| episode-retrospective | Episode closure 時の構造化振り返り（closure gate checklist・出力型×消費チャネル〔構造化 FB セクション向け〕・tier 判定・本文と closure の read/write 契約＝pointer 許容で二重執筆を止める） | `skills/episode-retrospective/SKILL.md` | skill: spec-card, skill: so-compare |
| html-one-pager | 人に見せて読んでもらう・答えてもらうページ（判定・確認・回答を集めるページ、判断待ちの束、レビューの指摘の一覧、読み物）の形と部品。データ（JSON）を build.py で検証してから1枚の HTML を描く。ページの種別（認識合わせ・承認・一覧から選ぶ・見取り図・束・レビュー・判断ボード）ごとに要る部品と並び・札と番号の接頭辞を決めて検証する。問いのカードの書き方（題は問いの形・何を決めるか・推奨の中身・ほかの案・中身を書いた選択肢の名前）を検証する。一覧から選ぶ問い（表の行ごとに選ぶ）を承認・束・判断ボードにも置け、答えたカードは畳んで題と答えだけを出す。回収した答えの上限を check --answers で確かめる。構成やつながりを本文の図で見せる（c4-architecture の Mermaid を diagram.py で SVG にする・classDef の色をページの色のトークンに置き換えて明暗をそろえる・凡例の行から色見本の凡例・Mermaid の元を畳んで添える・図のあるページにだけ diagram.css と、図を画面いっぱいに広げて拡大・移動する diagram.js）。長いページや中身の区分を、URL 1つのままタブで分ける（定義はデータの tabs・部品か本文のパネルを入れる・1段6つまで・URL の #・隠れたタブへのリンクで切り替える・タブごとの未回答の件数・JS が動かない表示では縦に並ぶ）。見取り図の先頭に状況のタブを置く（status の部品・行ごとに状態を書く・指示待ち・実行中・トリガー待ち・完了の表に分けて題に件数と色・完了は直近2日・状況のあるページだけタイトルと節の題を見やすくする）。ヘッダー（送り元・版・状態）・判定カード・列と行をデータで書く表（識別子の列は issue・PR・別のリポジトリ・外部の課題管理へのリンク、番号の列は本文から飛べるページの中のアンカー）・確かめた度合いの札・答えの保存（db の decisions）と保存できないときの返答の文。持ち運べる形（フォルダの外を参照しない・Python 3.9+） | `skills/html-one-pager/SKILL.md` | — |
| humanize-ja | 公開されている推敲の規則（いもす研の humanizer）を使うたびに URL から読んで AI が書いた日本語（英語も可）の下書きに当て、説明の重複・予告と言い直し・あいまいな評価を直し、変えた箇所と理由の一覧を添えて返す。規則の本文と要約は持たず、読めないときは直さずに返す。名前で呼んだときだけ使う。Web 版の Claude や ChatGPT に貼る1段落の文を同梱 | `skills/humanize-ja/SKILL.md` | — |
| implementer-contract | サブエージェントへの実装委譲時の返却契約（ステータスenum・報告フォーマット・スコープ外報告） | `skills/implementer-contract/SKILL.md` | — |
| issue-conventions | Issue作成の規約を適用する | `skills/issue-conventions/SKILL.md` | — |
| issue-intake | issue 着手時の認識合わせ（やること・書いていないが要ること・見た観点の3つを出し、owner の応答1回で確定版を issue コメントに残す。深掘りの合図で question-driven-design へ受け渡す） | `skills/issue-intake/SKILL.md` | skill: question-driven-design, skill: so-compare |
| judgment-board-flow | owner への問いを、統括ごとに1枚の判断ボード（html-one-pager の種別 board）で受け付けて回収する手順。会話で聞いてよい問いの条件（生きた子の数・owner の言葉で始めた問答）と会話から判断ボードへ移す条件・問いが届いたときの8ステップの判断の順・閾値・待たせる問い・答えを待つあいだは出し直さない・「追加」の印・子の問いの書き方（ページのデータで書く）・依頼と知らせの表・案内の1行・回収の6ステップ・渡した先が受け取ったかを確かめる手順・交代。台帳（JSON Lines）を検証して書き足す ledger.py（add・collect・check・trace）を持つ。orchestration-engine の部品 | `skills/judgment-board-flow/SKILL.md` | skill: html-one-pager, skill: doc-flow-guardrail, skill: issue-intake, skill: delegate-task |
| kickoff-to-plan | Kickoff Documentを実行可能なプランに忠実変換する | `skills/kickoff-to-plan/SKILL.md` | skill: adversarial-review |
| markdown-conventions | Markdown記法の規約を適用する | `skills/markdown-conventions/SKILL.md` | — |
| orchestration-toolkit | oe-* オーケストレーションツール群（engine/委譲/SOゲート/選択・観測）と駆動層規律の統合概観。repo 走査でなく一貫理解する loadable パッケージ。詳細は bin/README へ routing | `skills/orchestration-toolkit/SKILL.md` | skill: delegate-task, skill: so-compare, skill: predecision-exploration, skill: episode-retrospective, skill: code-path-exhaustion |
| oss-research-session | oss-researcher 調査セッションの起動・成果保存の標準化（パス規約・注入テンプレ・チェックリスト） | `skills/oss-research-session/SKILL.md` | — |
| persistent-exploration | 原因探索の「諦めない」深掘り行動原則 | `skills/persistent-exploration/SKILL.md` | — |
| plan-to-kickoff | Cursor Plan / プランMDをKickoff Document形式に変換する | `skills/plan-to-kickoff/SKILL.md` | skill: so-compare, skill: kickoff-to-plan, command: peer-ai-review |
| playwright-browser | Playwright MCPでブラウザ操作・DOM調査・UI検証を行う | `skills/playwright-browser/SKILL.md` | — |
| pr-conventions | PR作成の規約を適用する | `skills/pr-conventions/SKILL.md` | — |
| predecision-exploration | 設計判断を確定する前にゼロベースで代替案を最低1回引き出し、探索木を確定前 artifact に残してから確定する（so-compare 選択肢拡張・確定前証跡・暫定停止条件）。exhaustion-before-conclusion-rule の設計ドメイン層2（soft forcing。hard 版は defer） | `skills/predecision-exploration/SKILL.md` | skill: so-compare, skill: kickoff-to-plan, skill: episode-retrospective, command: peer-ai-review |
| question-driven-design | 実装前に設計ツリーを質問で網羅的に掘り下げ、暗黙の前提を明示化する | `skills/question-driven-design/SKILL.md` | — |
| runbook-authoring | 手順書（ランブック）の書き方と、手順書・スキル・スクリプトの役割の分け方。人向けの粗いステップ（多くても6）と AI 向けの1ブロック1確かめの書き分け・固定する8つの節と前提の型・手順書の種類・スクリプトに包む粒度（終了コード・確認と非対話・秘密・時刻と文字）・確かめの落とし穴・用語の決まり。check_runbook.py（R1〜R10）で検査し、架空のサービスの見本を持つ。持ち運べる形（フォルダの外を参照しない・Python 3.9+・bash） | `skills/runbook-authoring/SKILL.md` | — |
| sentry-investigation | Sentry APIからエラー情報・スタックトレースを取得するパターン集 | `skills/sentry-investigation/SKILL.md` | — |
| so-compare | so-compare.shでセカンドオピニオン（Codex/Claude/Cursor）を取得し比較する。**弱 SO**（1周可・partial=disclose・0はなし）。強 SO は `peer-ai-review` | `skills/so-compare/SKILL.md` | cli: so-compare, skill: implementer-contract |
| spec-card | 蒸留パイプラインのドキュメントフォーマット適用ガイド（frontmatter・ULID・status） | `skills/spec-card/SKILL.md` | — |
| unmet-gate-check | 委譲を完了扱いにする前に未達のゲートと step を経緯抜きで照合する検出層。plan + 委譲時の書面 + ゲート表 + 観測可能な状態のみを path で渡し、会話履歴・完了報告・ACK の散文を遮断（境界は書面から導出し申告で受けない）。判定は5値（fulfilled/unmet/unknown/not-yet-due/not-applicable）で `unknown` を `fulfilled` に、`not-yet-due` を `not-applicable` に畳まない（baseline 不一致時は `invalid-baseline` のみ返し判定に入らない）。**起動は保証しない**（強制層は #291） | `skills/unmet-gate-check/SKILL.md` | skill: doc-flow-guardrail, skill: delegate-task, skill: implementer-contract |
| worktrunk-worktrees | Worktrunk (wt) ベースの worktree 運用 | `skills/worktrunk-worktrees/SKILL.md` | skill: branch-naming, cli: wt |
| x-article-archive | X の記事（Articles）を本文と画像ごと Notion のページに保存する。非公式の api.fxtwitter.com で取り、x_article_to_notion_md.py で Notion 用の Markdown に変換し（画像は原寸の X の画像 URL のまま・Notion の自動リンクに読まれるファイル名はコード表記）、画像がログインなしで取れることを確かめ、保存先（既定はタイトルが「Web Archive」の自分だけが見られるページ）の子ページとして作って読み直す。持ち運べる形（フォルダの外を参照しない・Python 3.9+） | `skills/x-article-archive/SKILL.md` | — |

## Workflow Chains

Skills テーブルの `depends` は技術的参照（このスキルが使用するスキル）を宣言する。
以下はワークフロー上の順序であり、`depends` の方向とは異なる。

| チェーン | フロー | 備考 |
|---------|--------|------|
| Issue → Branch → Worktree → Finish | `issue-conventions` → `issue-intake` → `branch-naming` → `worktrunk-worktrees` → `branch-finish` | タスク開始〜完了の全フロー |

## Commands (7)

| 名前 | 説明 | パス | depends |
|------|------|------|---------|
| peer-ai-review | 修正タスクや設計判断に対して、Codex CLIとClaude Codeにピアレビューを依頼し、3者合意に至るまでイテレーションを繰り返す。**強 SO**（全レーン合意まで iterate・0=不可） | `commands/verification/peer-ai-review.md` | skill: so-compare, skill: persistent-exploration, skill: adversarial-review, skill: implementer-contract, cli: so-compare, command: pr-review-checklist |
| arena-perspectives | 同一プロンプトを複数モデルに並列投入し、モデルごとの回答を並べて表示する | `commands/verification/arena-perspectives.md` | skill: arena-compare, skill: persistent-exploration, cli: arena-compare |
| issue-debug | Issue / Sentryエラーの調査・分析・修正を行う | `commands/investigation/issue-debug.md` | skill: sentry-investigation, skill: persistent-exploration, skill: branch-naming, skill: conventional-commits, skill: pr-conventions, command: arena-perspectives, command: peer-ai-review |
| research-intake | 外部記事/論文のURL起点で、本質抽出→既存資産マッピング→統合判断→Issue化/ドキュメント化を行う | `commands/investigation/research-intake.md` | skill: oss-research-session, skill: issue-conventions, skill: markdown-conventions |
| pr-review | 指定したPR（またはレビュー依頼が来ているPR）を一緒にレビューする | `commands/review/pr-review.md` | command: pr-review-checklist |
| pr-review-checklist | レビュー対象のdiffをチェック項目に照らして検証し、問題があれば修正を提案する | `commands/review/pr-review-checklist.md` | — |
| copilot-review-response | 未返信の Copilot レビューコメントのみ対象に、対応可否・修正・対応した／しないの返信まで行う | `commands/review/copilot-review-response.md` | skill: implementer-contract |

## Agents (3)

| 名前 | 説明 | パス |
|------|------|------|
| oss-researcher | OSS・ライブラリの深層調査エージェント。GitHubリポジトリのソースコード直接解析、設計パターン抽出、実装詳細の調査を行う | `agents/oss-researcher.md` |
| playwright-agent | Playwright MCPでブラウザ操作を実行し、結果を要約して報告するエージェント | `agents/playwright-agent.md` |
| vendor-inspector | Dependency and vendor code deep-reading agent. Investigates local vendor/, node_modules/, and external repository code | `agents/vendor-inspector.md` |

## Rules (12)

各 rule は frontmatter に `review-when` を1行持つ。何が変わったら見直すかを書いた行で、世代やモデルの名前は本文に焼かない。

| Name | Description | Path |
|------|-------------|------|
| behavioral-rule | Core principles: Evidence First, CLI Native, Safe Operations, Minimal Scope (WHAT/HOW separation), Incremental Steps, Follow Existing Patterns, Root Cause (address root causes; report which existing behavior you touched and how you checked it) | `rules/behavioral-rule.md` |
| careful-operations-rule | Destructive command guardrails — three tiers (blocked / requires confirmation / exceptions); the rule names the blocked families and the safe-directory list itself, and the hook scripts are authoritative for the exact matching | `rules/careful-operations-rule.md` |
| decision-pacing-rule | Reporting a problem is not a decision to fix it; separate analysis from action proposals | `rules/decision-pacing-rule.md` |
| evidence-verification-rule | Checking claims against external sources, not re-checking your own output; concretizes Evidence First into a checkable protocol: claim-level verification status (verified/unverified-summary/speculation) + source, and risk-proportional consumer spot-check | `rules/evidence-verification-rule.md` |
| execution-policy-rule | Read-only before mutations; gates, checkpoints, and reviews as separate items between steps; execution obligations | `rules/execution-policy-rule.md` |
| exhaustion-before-conclusion-rule | Complements Evidence First with exploration breadth: do not conclude while reachable paths or options remain unexamined. Illustrated by design (option) / bug-investigation (code-path) cases; design-domain soft layer landed as predecision-exploration (#77) + soft floor reframe-on-stall-rule (#161); deterministic hard gates (#77/#78) deferred; includes a minimal high-stakes discipline | `rules/exhaustion-before-conclusion-rule.md` |
| implementation-gate-rule | Propose a planning phase before any code change; takes precedence over harness defaults that encourage proceeding on your own (rules and distributed artifacts count as code changes); agent MUST NOT self-apply exceptions | `rules/implementation-gate-rule.md` |
| input-style-rule | Voice input and translated English are common; read for meaning, not syntax | `rules/input-style-rule.md` |
| output-format-rule | Conclusion → evidence → steps → risks → links output structure; related links required when the turn created or updated an Issue / PR / in-repo doc (§5: a line-head label, not a heading, pinned by the report's language, comments optional, bare `#N` insufficient, no padding, read-only turns exempt; operator-facing block, distinct from a subagent's `Links` field); URL form by destination (§6: bare URL to the terminal, `[label](url)` to Markdown renderers); plain-Japanese wording (§8: no decorative English, keep work-object names); operator-facing plain prose (§9: no telegram compression; chat + human-gate; reasoning / agent-channels / board exempt); references by number or code (§10: name what has a name, add the name to an ordered number, cite another document's section by name, write the content of a document-local code such as `DJ-N` outside its document, no citing `.oe/`; frozen docs exempt; general rule behind `html-one-pager`'s page rules) | `rules/output-format-rule.md` |
| reframe-on-stall-rule | Always-on soft floor under exhaustion-before-conclusion: when exploration stalls (no material new information, lateral repetition), consider a zero-base rebuild before continuing. Qualitative trigger via observable signs (not a count); reconcile against discarded premises; low-risk carve-out; model-dependent (hard gate #77 backs high-stakes once it lands) | `rules/reframe-on-stall-rule.md` |
| subagent-strategy-rule | Subagent delegation: custom agents first, one task per subagent, implementer-contract; concurrency / nesting limits belong to the harness, not to the rule; routing gate (new thread escalation signal, PR-unit) | `rules/subagent-strategy-rule.md` |
| workflow-awareness-rule | GitHub Flow; autonomously start branching for issue-driven work | `rules/workflow-awareness-rule.md` |

## Hooks

フック名・目的の一行サマリ。詳細は [`hooks/README.md`](hooks/README.md) を参照。

| フック | スクリプト | 目的 |
|--------|-----------|------|
| 破壊コマンドブロック | `hooks/scripts/block-destructive.sh` | `rm -rf /`, `DROP TABLE` 等の破壊的コマンドをブロック |
| force push ブロック | `hooks/scripts/block-force-push.sh` | `git push --force` をブロック（`--force-with-lease` は許可） |
| CC 形式チェック | `hooks/scripts/cc-lint.sh` | `git commit -m` の Conventional Commits 形式を検証（3ツール共通） |
| コミットゲート | `hooks/scripts/commit-gate.sh` | タスク完了時に未コミット変更があれば、そのタスクの1回目の完了だけを止めて知らせる（Claude Code のみ・#802） |
| 仮説ゲート | `hooks/scripts/hypothesis-gate.sh` | バグ調査で `tmp/hypothesis-*.md` が N=3 に達したら外部要因の結論前にコードパス未読確認を advisory 通知（Claude Code PostToolUse・ブロックしない・#78 code-path-exhaustion） |
| 取り込み印 | `hooks/scripts/oe-prompt-receipt.sh` | 注入された 1 行を受け手セッションが取り込んだ瞬間に、ペインに束縛された受領印（`prompt_received`）を活動ログへ追記（Claude Code UserPromptSubmit・stdout を汚さない・#299 P1） |
| 通知 | `hooks/scripts/notify.sh` | エージェントの完了・入力待ちを macOS 通知（advisory、並走時のポーリング解消）。loc にセッション名を表示 |
| セッション命名 | `hooks/scripts/session-name.sh` | セッション名を自動設定（Claude Code のみ・UserPromptSubmit）。worktree は `#<issue> <slug>`（`scripts/wt/wt-pane-issue.sh`＝worktrunk post-switch と連携）、非 wt は現在 git ブランチ名（issue規約→`#<issue> <slug>` / デフォルト・非git→リポ名）でブランチ変化に追従。並列セッション識別用 |

## Output Styles (1)

会話面（main conversation）の応答の書き方を指定する設定文。`~/.claude/output-styles/` へ配られ、`settings.json` の `outputStyle` で選ぶ。**セッション開始時にだけ読まれる**（起動中の切り替えは次のセッションから効く）。適用先は main conversation だけで、subagent には乗らない。

| 名前 | 説明 | パス |
|------|------|------|
| readable-conversation | 会話面の応答を、作業を見ていない運用者が一度読んで次の一手を選べる形で書く | `output-styles/readable-conversation.md` |

**2026-09-10 時点で暫定採用である**（#348）。実運用で観察しており、採否は確定していない。

## ツール固有拡張

canonical/ 内のツール固有レイヤー。各ディレクトリの README を参照。

| ディレクトリ | 対象ツール | 内容 |
|-------------|-----------|------|
| `cursor/` | Cursor | Cursor 固有コマンド (`command/`)、User Rule (`rules/cursor-first-turn.mdc`)、Agent Skill (`skills/cursor-kickoff/`) |
| `codex/` | Codex | Codex 固有 AGENTS.md、commands-registry |
| `mcp/` | Cursor, Claude Code | MCP サーバー設定（`cursor.json`, `claude.json`） |
