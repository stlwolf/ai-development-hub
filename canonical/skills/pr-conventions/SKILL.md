---
name: pr-conventions
description: PR作成の規約を適用する。PR作成、gh pr create、プルリクエスト作成時に使用する。PRタイトル正規化（CC形・Issue起点時の再構成）、テンプレート参照、CLI制約、Issue連携を含む。
---

# PR 作成規約

## 基本ルール

- `--assignee @me` で自分をアサインする (MUST)
- PR タイトルは **下記「PR タイトル」に従う**（Conventional Commits の型は `conventional-commits` スキルの型表に合わせる）(MUST)
- PR 作成前に最新の master を取り込む（`git fetch origin && git rebase origin/master` 推奨）

## PR タイトル

一貫性のため、次の形に **正規化** する (MUST)。

- 形式: `<type>: <要約>` または `<type>(<scope>): <要約>`（`<type>` または `)` の直後のコロンは1つだけ、その直後は半角スペース1つ）(MUST)
  - 例: `fix: ログインエラー時のメッセージ表示`
  - 例: `feat(api): セッション検証エンドポイントを追加`
- `<type>` / `<scope>` は英小文字・ハイフン区切り（スコープは省略可）
- 要約は命令形・現在形で短く（末尾の句点は付けない）(SHOULD)
- Issue 起点の PR でも **Issue タイトルをそのまま PR タイトルにしない**。Issue は `type:` なしの要約が前提のため、作業内容に合う `type`（と必要なら `scope`）を選び、要約文は意味が対応すればよい（コピペではなく再構成）(MUST)
- 次は避ける (MUST): タイトル先頭の `[WIP]` / `WIP:`（下書きは Draft PR）、タイトルだけの `Refs #123` / `#123`（参照は本文の `Refs #xxx`）、複数行

## Issue 連携（タイトル）

- Issue 番号や背景の詳細は **本文** の `Refs #xxx` に書き、PR タイトルは変更の要約に専念する

## テンプレート参照フロー

1. `.github/PULL_REQUEST_TEMPLATE.md` が存在するか確認
2. 存在する場合、`cat` でテンプレートの内容を確認
3. テンプレートの全セクションを埋める（（必須）とある項目は必ず）
4. `gh pr create --body-file` で作成

テンプレートが存在しない場合は、変更の目的・内容・影響範囲を本文に記述する。

## CLI 制約

- `--body` に複数行のマークダウンを直接渡さない（ターミナルが固まる原因）
- 一時ファイル（`/tmp/pr_body.md`）に書き出して `--body-file` を使用
- 一時ファイルは `write` ツールで作成する（`cat << EOF` はシェル問題を起こしやすい）

## Issue 連携（本文）

- Issue 参照は `Refs #xxx` を使用（`Closes` / `Fixes` は使わない）
- `Closes` はマージ時に Issue が自動クローズされるため、スプリント運用に合わない
- Issue のクローズはデプロイ後に手動で行う

## WIP

- 作業途中の PR は Draft pull request で作成する
- レビュー可能になったら Ready for review に変更する

## 画面を残すとき

画面（直す前と後のスクリーンショット・動画など）を PR に残すかは、その都度決める（決まりにはしない）。残すときは、ブランチに画像を入れず、PR のコメントに添付する。

- `gh pr comment <番号> --attach <ファイル>` で添付する。代わりの文（alt text）はパスのあとの `#` に続けて書く。何枚かあるときは `--attach` を繰り返す（1回で50個まで）
- `--body-file` の本文に `![直す前](./before.png)` のように書いておくと、その参照がアップロードした先に書き換わる。本文が参照していないファイルは、本文の末尾に足される
- `gh` の v2.99.0 以降が要る。`gh --version` で確かめ、古ければ `gh` を上げる
- リポジトリへの push の権限が要る
- 形式は PNG・JPEG・GIF・WebP・SVG・MP4・MOV・WebM。大きさの上限は、画像と GIF が 10 MB、動画が Free のプランで 10 MB・有料のプランで 100 MB
- `gh pr create` と `gh pr edit` にも同じ `--attach` があるので、PR の本文に載せたいときはそちらを使う

```bash
# 直す前と後の2枚を、代わりの文を付けて添付する
gh pr comment 123 --body-file /tmp/screens.md \
  --attach './before.png#直す前の一覧' --attach './after.png#直したあとの一覧'
```

出典: [GitHub CLI の changelog（2026-09-01）](https://github.blog/changelog/2026-09-01-github-cli-media-in-issues-pull-requests-and-comments)・[Attaching files with GitHub CLI](https://docs.github.com/en/github-cli/github-cli/attaching-files-with-github-cli)・[gh pr comment のマニュアル](https://cli.github.com/manual/gh_pr_comment)

## コマンド例

```bash
# 通常
gh pr create --assignee @me --body-file /tmp/pr_body.md --title "fix: 説明"

# Draft
gh pr create --assignee @me --body-file /tmp/pr_body.md --title "fix: 説明" --draft
```
