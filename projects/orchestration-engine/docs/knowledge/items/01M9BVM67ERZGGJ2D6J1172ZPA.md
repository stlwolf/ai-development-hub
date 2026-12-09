---
id: "01M9BVM67ERZGGJ2D6J1172ZPA"
type: knowledge
status: active
date: 2026-12-09
trigger: "時間のかかる試験の全体を裏で回しながら、同じ worktree で作業を続けるとき。とくに、変更の前と後の結果を比べるための回を作るとき"
prediction: "worktree を対象にして裏で回すと、回しているあいだの自分の編集が、途中から始まる試験に混ざる。「変更の前」の回の後半が変更のあとのコードで回り、前後の比較の基準が壊れる。試験の出力には、どのコードで回ったかが出ない"
source:
  ref: "projects/orchestration-engine/docs/episodes/2026-12-09-episode-710-take-retire-declaration.md"
landing: nl
observations: []
exclusions:
  - "試験が短く、回しているあいだにその worktree を編集しない場合"
---

**裏で回す試験の対象は、worktree ではなく、commit を `git archive` でリポジトリの外に展開した写しにする。前後を比べる回は、両方とも commit の写しで回す。**

#710 の GATE I1-0 で、変更の前の回を、worktree の engine をそのまま対象にして裏で回した。そのあいだに次のステップで `lib/lease.sh` を書き換えたので、途中から先の試験は変更のあとの lib で回っていた。46本目で気づいて止め、`git archive` で変更の前の commit を展開した写しで回し直した（episode の「GATE I1-0: 変更の前の回を回し直した」節）。engine の試験はそれぞれ始まるときに lib を読み込むので、書き換えたあとに始まる試験は新しい lib で回る。

写しで回すときの注意が2つあった。写しは git のリポジトリの外にあるので、`git rev-parse` に頼る試験は前後で同じように落ちる。比べるときはその分を除く。また、1つの写しで bash 5 と bash 3.2 を同時に回すと、`/tmp` の決まったパスに書く試験（`test_envelope.sh`）が互いに書き合って落ちた。共有の決まったパスに書く試験があるときは、lane を1つずつ回す（episode の「GATE I1 を最後に」節）。

## なぜ非自明か

worktree は「いまのコード」であって、回し始めた時点のコードではない。裏で回していることを忘れて次のステップに進むのは自然な流れで、結果には混ざった印が出ないので、比べた結果がおかしくなるまで気づかない。

## 次にどうするか

- 裏で回す前に、`git archive <commit> | tar -xf - -C <リポジトリの外の一時ディレクトリ>` で写しを作り、そこを対象にする。結果の置き場の名前に commit を入れる。
- 前後の比較の両方の回を、同じ作り方の写しで回す。
- 写しの中でも、試験が共有の決まったパスに書くなら、並べて回さない。
