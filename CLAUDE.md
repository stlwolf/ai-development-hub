# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## リポジトリ概要

AI駆動開発のための統合リポジトリ。複数AIツール（Cursor / Claude Code / Codex）共通のルール・スキル・エージェント・コマンドと、各ツール連携プロジェクトを集約管理。純粋なBashスクリプトとMarkdownドキュメントで構成（ビルドシステム・パッケージマネージャなし）。

## コマンド

```bash
# 全ツールへ一括 sync（canonical/ → ~/.cursor/, ~/.claude/, ~/.codex/, ~/bin/）
./scripts/sync.sh                      # 全ターゲット実行
./scripts/sync.sh cursor               # Cursor のみ
./scripts/sync.sh claude codex         # 複数指定
./scripts/sync.sh --list               # 利用可能ターゲット一覧

# 個別 sync スクリプト
./scripts/sync/sync-cursor.sh          # canonical + cursor-specific → ~/.cursor/
./scripts/sync/sync-claude.sh          # canonical → ~/.claude/
./scripts/sync/sync-codex.sh           # canonical → ~/.codex/
./scripts/sync/sync-bin.sh             # CLI 9件（so-compare, wez, oe, oe-tree, oe-hookfire 等・正本は CMD_NAMES）→ ~/bin/

# agent-verification-flow: API検証ツール
cd projects/agent-verification-flow
./scripts/cognito_auth.sh              # JWT取得（Cognito）
./scripts/api_call.sh GET /api/users   # Bearer Token API呼び出し
./scripts/session_api.sh GET /api/me   # Session Cookie + CSRF API呼び出し

# so-compare: セカンドオピニオン（Codex + Claude）
so-compare -w "$(pwd)" "プロンプト"              # 推奨: -w でワークスペース参照
so-compare -w "$(pwd)" "プロンプト" --codex-only  # Codex のみ

# arena-compare: マルチモデル並列比較（Cursor CLI）
arena-compare -w "$(pwd)" "プロンプト"            # デフォルトは composer-2.5 の1本
arena-compare --resume-from tmp/arena-XXXXXXXX "追加質問"  # セッション継続

# wez: WezTerm AI Mode CLI（~/bin/wez として配置）
wez discover                           # ソケット自動検出
wez discover --json                    # JSON出力
wez pane list                          # ペイン一覧
wez pane split --bottom --percent 25   # ペイン分割
wez pane send <pane-id> "command"      # コマンド送信
wez pane capture <pane-id> --lines 10  # 出力キャプチャ
wez pane kill <pane-id>                # ペイン削除
wez notify "title" "body"              # 通知送信
wez notify --json "title" "body"       # JSON出力付き通知

# claude-safe: Cursor統合ターミナルからClaude CLIを安全に実行
./projects/claude-safe/claude-safe -p "prompt" --output-format text
DEBUG=1 ./projects/claude-safe/claude-safe -p "test"  # デバッグモード

# second-opinion-verification: タイムアウト付きclaude-safe
CLAUDE_TIMEOUT=60 ./projects/second-opinion-verification/src/claude-safe-with-timeout -p "prompt"
```

## アーキテクチャ

```
ai-development-hub/
├── canonical/              # ツール非依存の正本 + ツール固有拡張
│   ├── CATALOG.md          # 全リソース一覧（skills/commands/agents/rules/hooks）
│   ├── rules/              # ユーザー共通ルール（行動規範・入力・出力等）
│   ├── skills/             # スキル定義（各ディレクトリに SKILL.md）
│   ├── agents/             # エージェント定義
│   ├── commands/           # コマンド（review/, investigation/, verification/）
│   ├── hooks/              # フック定義（ツール別設定 + 共通スクリプト → sync で配布）
│   ├── mcp/                # MCP設定（cursor.json → symlink, claude.json → ~/.claude.json にマージ）
│   ├── cloud/              # cloud のコンテナの作業ツリーに張るものの一覧（context.list）と分け方
│   ├── cursor/             # Cursor 固有ファイル（archive-title 等）
│   └── codex/              # Codex 固有ファイル（AGENTS.md, commands-registry 等）
├── projects/               # 独立したツールキット（ideas/から昇格）
│   ├── agent-verification-flow/  # AI駆動API検証（JWT/Session対応、curl+jq）
│   ├── arena-compare/            # マルチモデル並列比較（Cursor CLI）
│   ├── claude-safe/              # Claude CLIラッパー（nohupでTTY競合回避）
│   ├── wezterm-ai-mode/          # WezTerm AI Mode CLI（wez discover/pane/notify）
│   └── second-opinion-verification/  # セカンドオピニオン検証（タイムアウト付き）
├── ideas/                  # アイデア（YYYYMMDD形式、凍結スナップショット）
├── docs/draft/             # ドラフトドキュメント
└── scripts/                # ユーティリティ
    ├── sync.sh             # 統合 sync ランナー
    └── sync/               # 個別 sync スクリプト（cursor, claude, codex, bin）
```

### projects/ の設計

- 各プロジェクトは独立して動作するBashツールキット
- `agent-verification-flow`: `config.yaml`（`config.yaml.example`からコピー）で設定。`.token`/`.session`は`.gitignore`対象
- `claude-safe`: `nohup`でプロセス分離し、Cursor Agentのハング問題を解決
- `second-opinion-verification`: `claude-safe`にwatchdogパターンのタイムアウトを追加。ADR・エピソード形式のドキュメント規約あり（`docs/DOCUMENT_CONVENTION.md`）

### ideas/ の規約

- `YYYYMMDD/` ディレクトリで日付管理
- 追加後は凍結（frozen snapshot）、上書き禁止
- 成功したアイデアは `projects/` に昇格
- `discussion-logs/` にマルチAIブレスト記録を保存可

## 文脈の置き場（蒸留の文書）

issue に着手するときの背景・過去の判断・失敗の記録は、蒸留の文書（discussion / plan / episode / decision）に残っている。蒸留の木は `docs/{name}/` と `projects/{name}/docs/` の下にあり、issue が触る場所に対応する木を読む。木の置き方と文書型の規約は `canonical/orchestration-spec/document-format.md`（「ファイル命名規約」節）にある。

## 行動規範（canonical/rules/より）

1. **Evidence First**: 根拠は一次情報（公式ドキュメント、RFC、ソースコード、ログ）を優先。推測は明示
2. **CLI Native**: 情報収集はCLI（gh, curl, grep等）を優先
3. **Safe Operations**: 破壊的操作は実行前に停止、コマンドと影響を提示
4. **Minimal Scope**: 依頼範囲のみ対応。「ついで」の変更はしない
5. **Incremental Steps**: 大きな変更は分割し、各ステップで動作確認可能に
6. **Follow Existing Patterns**: 既存コードの規約・構造を踏襲

### 公開リポジトリとしての決まり（hub 固有）

- hub は public のリポジトリである。ほかのリポジトリ（業務のもの）の名前、社名、ドメイン、issue や PR の番号、プロジェクト名を書かない。対象はファイルの中身だけでなく、commit の本文、issue、PR、コメントの本文も含む。書く必要があるときは「ほかのリポジトリ」「別の作業」のように伏せる。
- 伏せなくてよいものは、hub 自身の issue 番号と、公開されているツールやサービスの名前である。

## issue のラベル（hub 固有）

hub の issue には、種別のラベルを必ず1つ付ける。領域のラベルは、その issue が触る場所に当たるものをすべて付け、どれにも当たらなければ付けない。ラベルの名前と短い説明は `gh label list` で見られる。ラベルを新しく作るのは、owner に確かめてからにする。

種別は、振る舞いをどうするかで選ぶ。スキルとルールはエージェントの振る舞いを決める仕組みなので、形が文書でも機能として扱う。

| 種別 | 使う場面 | PR の型の見込み |
|---|---|---|
| `bug` | いまの振る舞いが間違っている。直し方が構造の変更でも `bug` | `fix` |
| `enhancement` | 振る舞いを足す、変える。スキルやルールの手順や決まりを足す・変えるもの、新しい hook・スクリプトを作るものも含む | `feat` |
| `refactor` | 振る舞いを変えずに、構造だけを直す | `refactor` |
| `research` | 調べる、測る、決める。成果が判断か文書で終わる。作るところまで含むなら `enhancement` | PR を出さないか `docs` |
| `documentation` | 読むための資料（README・調査ノート・説明の文書など）を書く、直す | `docs` |

種別に加えて、`epic`（子 issue を束ねる親）と `pending`（着手を止めている）を付けてよい。

| 領域 | 範囲 |
|---|---|
| `area:engine` | orchestration-engine（oe-*、統括、委譲、cockpit） |
| `area:harness` | rules、hooks、sync、CLAUDE.md と AGENTS.md など、スキルより広い範囲 |
| `area:skills` | `canonical/skills/` のスキルだけを直すもの（html-one-pager や判断ボードのスキルを含む） |
| `area:4層ドキュメント` | discussion、plan、episode、decision と、その流れ |
| `area:research-notes` | `docs/research/` の調査ノートと、それを作る research-intake と oss-research-session |
| `area:second-opinion` | so-compare、arena-compare、レビューのレーン |
| `area:codex` | Codex との連携と、Codex 向けの配布 |
| `area:ui` | 人が見る画面と使い勝手（html-one-pager のページ、判断ボード、cockpit の表示、ダッシュボード） |

`area:skills` と `area:harness` は、どちらか一方を付ける。直すのがスキルだけなら `area:skills`、スキルより広い範囲に及ぶなら `area:harness` にする。部品ごとのまとまりで引きたいときは、領域のラベルでなく、Epic とそのサブ issue で引く。

## コミット規約

- Conventional Commits: `feat:`, `fix:`, `docs:`, `chore:`（スコープ付き可: `feat(verification): ...`）
- 1コミット1論理変更
- commit の前に差分を確かめ、commit のあと push の前に commit の本文（`git log -1 --format=%B`）を確かめる。どちらにも、ほかのリポジトリの名前などが入っていないことを見る

## コード品質

- シェルスクリプト変更時は `shellcheck <script>` を実行して確認

## Markdown記法

- 箇条書きは `-`（ハイフン）のみ使用（`•` `*` 禁止）
- チェックボックスは `- [ ]` 形式（ハイフン必須）
- インデントは2スペース単位
- コードブロックは言語指定必須
- ファイルパスはインラインコードで囲む

## 入力スタイル

音声入力が多いため、タイポや断片的な指示がある。意図と情報を優先し、曖昧な場合のみ確認。
