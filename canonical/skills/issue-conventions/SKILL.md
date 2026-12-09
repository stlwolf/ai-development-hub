---
name: issue-conventions
description: Issue作成の規約を適用する。Issue作成、gh issue create 時に使用する。Issueタイトル（CCプレフィックスなし）、テンプレート選択、ラベルの付け方（Epic を含む）、CLI制約を含む。
---

# Issue 作成規約

## 基本ルール

- `--assignee @me` で自分をアサインする (MUST)
- 新しいタスクに着手する前に、まず Issue を作成する

## Issue タイトル

PR タイトル（Conventional Commits 形）と混同しないよう、次に揃える (MUST)。

- **先頭に `feat:` / `fix:` / `chore:` 等の CC 型プレフィックスは付けない**（種別はラベル・テンプレート・本文で表す）。PR 作成時にエージェントが `type` を付与する
- 1行の短い要約に限定する（目安 60 文字以内）(SHOULD)
- 文末の句点は付けない (SHOULD)
- 先頭の `[WIP]` は使わない（必要なら本文で状態を書く）

Issue から PR を作るときの対応: Issue タイトルは「何の作業か」が分かればよく、PR タイトルは `pr-conventions` の CC 形に **別途** 整形する（Issue タイトルのコピペを PR タイトルにしない）。

## ラベル

どのラベルを付けるかは、リポジトリごとの決まりに従う。

1. リポジトリの `CLAUDE.md` か `AGENTS.md` に、issue のラベルの決まりがあるかを見る
2. 決まりがあるときは、それに従ってラベルを選ぶ (MUST)
   - 先に、ラベルを全件取って名前と説明を読む。`gh label list --limit 1000`（または `gh api --paginate repos/:owner/:repo/labels`）を使う。どちらも指定しないと30件までしか返さないので、件数の指定や `--paginate` を省かない (MUST)
   - 付けるのは一覧にあるラベルだけにする。ラベルを新しく作らない (MUST NOT)。合うラベルが無いときは、付けずに起票し、そのことをユーザーに伝える
   - 選んだラベルは、`gh issue create` に `--label` で1つずつ渡す
3. 決まりが無いときは、Epic の指示があったときだけラベルを付ける。Epic の指示があったときの付け方は、決まりの有無にかかわらず次の「Epic Issue」節に従う

### Epic Issue

会話で「Epic として作成」「親 Issue」「大項目の Issue」など、Epic 扱いで作成する指示がある場合:

- 全件取ったラベルの一覧（取り方は上の「ラベル」節）に Epic に当たるラベル（`Epic`・`epic`・`type:epic` など）があれば、一覧にある名前のまま `--label` で付ける (MUST)
- 当たるラベルが無い場合はラベル付与をスキップし、ユーザーにラベル未整備である旨を伝える（存在しないラベルを渡して `gh` が失敗しないようにする）

## テンプレート選択

`.github/ISSUE_TEMPLATE/` が存在する場合、適切なテンプレートを選択する:

| テンプレート | 用途 |
|---|---|
| `bug_report.md` | 動作不具合、実装ミス |
| `feature_request.md` | 新機能追加・改修 |
| `other_task.md` | 上記以外（技術的対応、基盤作業等） |

### テンプレート参照フロー

1. `ls .github/ISSUE_TEMPLATE/` でテンプレート一覧確認
2. 適切なテンプレートを `cat` で確認
3. テンプレートの全セクションを埋める（（必須）項目は必ず）
4. `gh issue create --body-file` で作成

テンプレートが存在しない場合は、目的・作業内容を本文に記述する。

## サブ Issue（GitHub ネイティブ sub-issue）

「サブ Issue」「子 Issue」「Epic のサブ」等の指示がある場合、GitHub ネイティブの sub-issue 機能を使う (MUST)。本文中の `Refs #N` やテキストテーブルだけでは親子関係は成立しない。

### 手順

1. 子 Issue を `gh issue create` で作成（通常どおり）
2. 作成後に返される Issue 番号（または ID）を取得
3. `gh api` で親 Issue に紐づける:

```bash
# 子 Issue の ID を取得
CHILD_ID=$(gh api repos/:owner/:repo/issues/<child_number> --jq '.id')

# 親 Issue に sub-issue として追加
gh api repos/:owner/:repo/issues/<parent_number>/sub_issues \
  --method POST \
  --field sub_issue_id="$CHILD_ID"
```

### 注意

- `Refs #<parent>` を本文に書くのは参照リンクとしては有用だが、ネイティブ sub-issue 関係は作らない
- Epic 本文のサブ Issue テーブル（テキスト）は人間向けの索引として併用してよい
- 親 Issue が存在しない場合や、サブ Issue 機能が無効なリポジトリではエラーになる。その場合はテキスト参照にフォールバックし、ユーザーに通知する

## CLI 制約

- `--body` に複数行のマークダウンを直接渡さない
- 一時ファイル（`/tmp/issue_body.md`）に書き出して `--body-file` を使用
- 一時ファイルは `write` ツールで作成する

## コマンド例

```bash
gh issue create --assignee @me --body-file /tmp/issue_body.md --title "ログインエラー時にメッセージを表示する"
# ラベルの決まりがあり、種別と領域のラベルを付ける場合
gh issue create --assignee @me --body-file /tmp/issue_body.md --title "ログインエラー時にメッセージを表示する" --label bug --label area:auth
# Epic 指示があり、ラベルの一覧に epic がある場合
gh issue create --assignee @me --body-file /tmp/issue_body.md --title "ログインエラー時にメッセージを表示する" --label epic

# サブ Issue を親に紐づける
CHILD_ID=$(gh api repos/:owner/:repo/issues/76 --jq '.id')
gh api repos/:owner/:repo/issues/35/sub_issues --method POST --field sub_issue_id="$CHILD_ID"
```
