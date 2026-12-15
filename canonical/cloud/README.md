# cloud で読ませるもの

Claude Code の cloud セッションと Projects の cloud スレッドには、手元のホーム（`~/.claude/` など）が届かない。hub の規則・スキル・エージェント・コマンドを cloud で効かせるために、環境の setup から `scripts/cloud/link-project-context.sh --cloud` を呼び、そのコンテナの作業ツリーにだけリンクを作る（#591・#780）。何を張るかは `context.list` に書く。

## cloud のスレッドが読むもの

公式の文書（[What threads pick up from your repositories](https://code.claude.com/docs/en/claude-projects.md)・2026-12-15 に取得）による。

| リポジトリの中 | Projects の cloud スレッド |
|---|---|
| `CLAUDE.md`・`.claude/rules/` | 読む |
| `.claude/` の skills・agents・commands | 読む |
| `.claude/settings.json` の hooks・permissions・env | 読まない |
| `.mcp.json` | 読まない |

hook が動かないので、`careful-operations-rule.md` の Blocked の型は、エージェントが自分で断る（規則に書いてあるとおり）。

## 分け方

スキル・エージェント・コマンドを、手順の本筋が cloud のコンテナで回るかで分ける。コンテナには tmux・jq・git・gh・node・python3 があり、`claude` の CLI も入っているがログインしていないので `claude -p` は動かない。`so-compare`・`codex`・Cursor の CLI・`wt`・`wez`・`oe-*` は無い（2026-12-15 に確かめた）。

### そのまま使える（`context.list` に入れる）

手順の本筋に、手元だけの CLI や環境が無いもの。

- スキル: `adversarial-review`（起動例の `claude -p` は、cloud のコンテナでは Claude Code にログインしていないので動かない。同じテンプレートをサブエージェントに渡せば回る）・`branch-naming`・`conventional-commits`・`diff-audit`・`humanize-ja`・`implementer-contract`・`issue-conventions`・`kickoff-to-plan`・`markdown-conventions`・`oss-research-session`・`persistent-exploration`・`pr-conventions`・`question-driven-design`・`runbook-authoring`・`unmet-gate-check`・`x-article-archive`（Notion の connector を使う）
- エージェント: `oss-researcher`・`vendor-inspector`
- コマンド: `copilot-review-response`・`issue-debug`・`pr-review`・`pr-review-checklist`・`research-intake`

### 外部レビューのレーンが無くても回る（`context.list` に入れる）

`so-compare` や `oe-refute` を手段の1つとして使うが、使えないときの終わり方（`canonical/orchestration-spec/document-format.md` の「SO モード」節にある弱い SO の終了条件）か、代わりの手段が書いてあるもの。cloud では外部のレーンを0本として開示して進む。

- `c4-architecture`（往復理解テストの手段の1つ）・`code-path-exhaustion`・`episode-retrospective`・`html-one-pager`（tmux は無くても動くと本文にある）・`issue-intake`・`plan-to-kickoff`・`predecision-exploration`・`spec-card`

### 手元の CLI か環境が要る（入れない）

| 名前 | 要るもの |
|---|---|
| `so-compare`・`arena-compare`（スキル）・`peer-ai-review`・`arena-perspectives`（コマンド） | `so-compare`・`arena-compare` の CLI と、Codex・Cursor の CLI |
| `delegate-task`・`judgment-board-flow`・`orchestration-toolkit`・`doc-flow-guardrail` | orchestration-engine（`oe-*`）と tmux の統括の形。cloud で動く範囲は #779 の子の作業で確かめる |
| `worktrunk-worktrees`・`branch-finish` | `wt`（Worktrunk） |
| `sentry-investigation` | Sentry の API トークン |
| `playwright-browser`（スキル）・`playwright-agent`（エージェント） | Playwright MCP。cloud スレッドは `.mcp.json` を読まない |

## 足すとき・外すとき

- `context.list` に1行足すか消す。次に setup が走る新しいコンテナから効く。
- 正本に無い名前を書くと、script は張らずに exit 1 で知らせる。
- 手元の CLI が cloud で使えるようになったら（setup で入れたら）、上の表から「そのまま使える」へ移す。
