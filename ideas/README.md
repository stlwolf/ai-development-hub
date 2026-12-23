# Ideas

アイデア、ブレスト、素案の保管場所。

## 構成

日付ディレクトリ（YYYYMMDD形式）ごとにブレストセッションを整理。

## インデックス

### 2026-12-21

- `discussion-logs/`: エージェント群の統治を DAO の決め方から考えた議論の記録。同じ問いを Claude と Codex に別々に投げ、2往復で突き合わせ、別系統のモデルに反論を頼んだ。突き合わせの結果は `projects/orchestration-engine/docs/discussions/2026-12-21-discussion-618-agent-governance-ledger.md`（台帳）にまとめた
  - `agent-governance-claude.txt`: Claude 側の会話の記録（6つ目の問いまで。その先の統合と台帳づくりは入っていない）
  - `agent-governance-codex.md`: Codex 側の会話の記録（2往復目の回答まで）
  - `agent-governance-round1-prompt.txt` / `agent-governance-round1-codex.md`: 1往復目の問い（Q1〜Q10）と Codex の回答
  - `agent-governance-round2-prompt.txt` / `agent-governance-round2-codex.md`: 2往復目の問いと Codex の回答（台帳との照合を含む）
  - `agent-governance-rebuttal-prompt.txt` / `agent-governance-rebuttal-gemini.md`: 反論の依頼と Gemini の回答

### 2026-08-20

- `human-readable-generation-discussion.md`: 生成文章の可読性 — 会話面・4層ドキュメント・AI エコシステムの境界。Claude Code (Opus 5) との壁打ち + 純粋SO（発散型・3レーン）反証の統合。読みづらさの3軸分解（内容選択/順序/表面の癖）、生成と読解の非対称（format tax・会話面と文書生成の二分）、電報体は「走査最適レジスタの精読文脈への誤適用」（同型論法は3レーン一致で取り下げ）、3層分割（transport=schema / 意味の層=自然言語が有力な既定 / モデル内部=latent・同一系列限定）、レジスタ選択軸の三つ巴（レンダラー分離/消費者別レジスタ/アクセスパターン）。証拠束は `docs/research/2026-08-20-human-readable-generation-literature.md`（安定側・v2）に分離
- `discussion-logs/`: 純粋SO 3レーンの回答原文（codex=gpt-5.6-sol / cursor=grok-4.6-high / claude=fable-5 文脈なし対照）と投入プロンプト。3レーンが独立に同じ導出（電報体の同型論法・editor 型の構造要因説）を棄却し、最負荷箇所の特定（research 所見5）まで一致した記録

### 2026-06-18

- `remote-harness-cloud-substrate-extension.md`: remote ハーネス構想 — Claude Code (Opus 4.8) との壁打ち統合。ローカルに閉じたハーネスを Routines / Claude Code on the web のクラウド基板へ延ばす。ハーネスの4面分解（トリガ/実行/設定/ゲート）と5スロット座標系（Trigger/Driver/Work/Gate/State）、「強制力は Routine でなく branch protection から出る」核心補正、(A) 非機械的フローの強制 と (B) 持続ラフループ の2系統、remote で初めて可能な4フロー原型、「薄く大きく」原則、到達点の半径(i-iv)、要実機確認4点、SO投入用プロンプトを含む。20260414「制御ループの不在」への回答
- `discussion-logs/`: マルチAIブレスト記録（Web Claude / ChatGPT クロスレビューを今後追加予定）

### 2026-04-14

- `harness-architecture-layer-separation-control-loop.md`: ハーネスアーキテクチャの層分離と制御ループ設計 — Claude + ChatGPT のマルチAIブレスト統合。canonical 4層分離を「決定性の境界」で再整理、コマンド責務拡張の原則（機械的判断が連続する区間をcommandに吸収）、仮想環境隔離パターン（並列探索→破棄→直列再実行）、5本柱の設計原則、CLI for AI 評価フレーム
- `discussion-logs/`: マルチAIブレスト記録
  - `harness-architecture-discussion-claude.md`: Claude (Opus 4.6 Extended) との壁打ちログ。風呂場着想からの3論点（コマンド内包化・仮想環境隔離・セッション管理）、オーケストレーションの3段階コマンド化、「下から積まないと上が浮く」
  - `harness-architecture-discussion-chatgpt.md`: ChatGPT とのクロスレビュー。determinism boundary architecture、制御系5要素モデル、policy埋没リスク、仮想環境3種分離、promotion model、semantic observability、CLI for AI 4分類

### 2026-03-29

- `metadata-layer-mirror-repo-synthesis.md`: メタデータ層を使ったAI向けリポジトリ構造の自動同期 — Claude + ChatGPT のマルチAIブレスト統合。Decision Ledger を SoT とし tree を派生ビューとする設計判断、7フィールド最小スキーマ、post-commit hook + LLM による自動抽出、Ralph Loop との接続、保存の正規形/AI投影/人間投影の分離
- `discussion-logs/`: マルチAIブレスト記録
  - `metadata-layer-discussion-claude.md`: Claude (Opus 4.6 Extended) との壁打ちログ。orphan branch + worktree パターン、エピソード記憶 vs 意味記憶、「ゼロが10になるだけで劇的に違う」の洞察
  - `metadata-layer-mirror-repo-discussion.md`: ChatGPT とのブレスト議論（所感・正規形比較 ledger vs tree・仮想意味論層・北極星概念・物理層起点の議論）

### 2026-02-24

- `orchestration-design-principles-bath-brainstorm.md`: 入浴ブレストから収束したオーケストレーションツールの3設計原則（ベンダー非依存・直列プリミティブ合成によるスケーラビリティ・プラグイン的拡張性）。Claude/ChatGPT双方の議論裏付けを含む
- `hypothesis-design-ci-parallel-agents.md`: デザイン領域のCI化を観点特化エージェント群（a11y/トークン準拠/ビジュアルリグレッション等）の並列パイプラインで実現する仮説。steipeteモデルのデザイン領域への転写
- `hypothesis-json-schema-aggregation-orchestration.md`: 子スレッド出力をJSONスキーマで統一し、親スレッドが集約クエリで判断する仮説。steipeteの「50並列Codex→JSONレポート」ツイート分析（並列ETL/intent>text/RAGの前にETL）を着想元に、レポートスキーマ案・制御トークン拡張・フロー全体像を含む

### 2026-02-22

- `orchestration-tool-building-approach.md`: OSSリサーチ→要素抽出→自前オーケストレーションツール構築のアプローチ。インフラ層（OSS）とセマンティック層（自分の検証知見）の非対称性を活かす戦略。付属GUIビューワー構想（CLI SSOT + 融和的GUI）を含む
- `oss-orchestrator-analysis-agent-orchestrator.md`: ComposioHQ/agent-orchestrator の初期分析。CLAUDE.md vs CLAUDE.orchestrator.md のルール分離パターン、8スロットプラグイン設計、Reactionsパターン

### 2026-02-21

- `document-format-design-principles.md`: ドキュメントフォーマット設計原則。write:read 比率によるフォーマット必要性判断、目的指示 vs 手段指示（LLM 生成特性）、フリーフォーム + 構造化のハイブリッド構成。cursor-thread-tools 4フェーズの実践から導出

### 2026-02-20

- `context-persistence-4layer-model.md`: コンテキスト永続化の4層モデル（即時参照/構造化ナレッジ/生ログ/コード）。FWアップグレード実践から導出
- `so-prompt-formatting.md`: SO向けプロンプトのフォーマット化。タスクタイプ別テンプレートとコンテキスト添付基準の提案
- `human-input-formatting.md`: 人間→AI間の入力品質標準化。AI側が質問フォーマットを提示し人間が回答する形

### 2026-02-18

- `discussion-log-inference-ratio-domain-boundaries.md`: 風呂場思考から始まった推測比率・データ境界・ルーラーエージェントの議論ログ。Claude + ChatGPTのブレスト統合
- `hypothesis-inference-ratio-certainty-model.md`: 推測比率と確実性の構造モデルの仮説。確実性の4変数式、Truth-in-Context（SSOTの再定義）、レビュー負荷の非線形性

### 2026-02-15

- `ai-readable-code-discussion-log-chatgpt.md`: Kindleで偶然Readable Codeを開いたことから始まったChatGPT 5.2との議論ログ。可読性の対象が人間→AIに移行する過程を8段階で追跡
- `ai-readable-code-evaluation-claude.md`: 同議論の問いかけに対するClaudeの独自評価。「AI-Readableは現時点では良い設計の別名」「書くためのアンカーと読むためのアンカーは同一ではない」等の指摘
- `ai-readable-code-organic-understanding-synthesis.md`: 上記2文書の統合版。AI-Readable Code・アンカー群・有機的理解の概念整理と検証アクション

### 2026-02-12

- `hypothesis-canonical-agent-definition-format.md`: ツール非依存の正準エージェント定義フォーマットの仮説。ツール間移植性と一貫性の担保

### 2026-02-08

- `ai-orchestration-synthesis-next-steps.md`: 当日のブレスト4文書を横断分析した棚卸し。固まっている部分・曖昧な部分・次の検証を整理
- `ai-orchestration-verification-log.md`: 非ロックインと再現性の両立、文脈欠落防止の運用設計を積み上げた検証ログ
- `ai-orchestration-memo-idea-integration.md`: ChatGPT + Claude議論の統合版。最小契約の固定と昇格フローの実験駆動育成
- `hypothesis-intentional-compression-and-promotion-flow.md`: 意図的圧縮と昇格フローの仮説。Context→Decision→Episodeの三層構造
- `hypothesis-second-opinion-review-flow.md`: セカンドオピニオン・レビューフローの仮説。反証担当を固定し見落としを減らす
- `discussion-logs/`: マルチAIブレスト記録（ChatGPT統合メモ・検証ログ、Claude統合メモ・議論ログ）

### 2026-02-04

- `ai-agent-orchestration.md`: CLI経由のマルチエージェント連携 - 検証結果とフレームワーク比較
- `claude-safe.md`: Cursor統合ターミナル用Claude CLIラッパーの詳細ドキュメント
- `claude-safe`: ラッパースクリプト本体

### 2026-01-30

- `ai-middleware-cli-concept.md`: AI CLI（Cursor、Claude Code等）と人間の間に挟まるミドルウェア層の構想
- `ai-native-interface-concept.md`: 「人間向け」から「AI向け」へのインターフェース設計の転換
- `generative-ai-development-challenges.md`: 生成AI利用開発における本質的課題と現状認識

### 2026-01-21

- `ai-agent-orchestration.md`: AIエージェント・オーケストレーションに関するアイデアメモ
- `episodic_memory_data.md`: プロダクトの経緯を理解するためのエピソード記憶的データ分類
- `orchestration_ideas_feedback.md`: オーケストレーション・アイデアに対するフィードバック・所見

---

## 関連マップ

アイデア間の有機的な接続を整理したマップ: [connections.md](connections.md)
