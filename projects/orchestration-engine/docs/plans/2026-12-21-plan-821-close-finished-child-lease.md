---
id: "01MAC05RF4SYY80AMBMYF5XJFW"
title: "#821 作業を終えた子の lease を、機械で検証してから閉じる oe lease finish を作る"
date: 2026-12-21
type: plan
status: stable   # ゲート3（owner の承認）は 2026-12-23
so:
  design: weak
  impl: weak
  reason: "lease を閉じるのは、統括が明示し、スクリプトの検証がすべて通ったときだけで、閉じた記録は消えずに残り、変更は PR 1本で戻せるため。設計・実装とも Codex と Claude の2レーンで回す"
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/821"
    reason: "本 plan の issue"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/821#issuecomment-7907986091"
    reason: "着手時の認識合わせの確定版（深掘りなし）"
  - type: reference
    ref: "projects/orchestration-engine/docs/episodes/2026-12-21-episode-821-close-finished-child-lease.md"
    reason: "作業の記録（いまの状態の数・ゼロベースの代替探索・設計SO の採否）"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-11-06-decision-577-record-identity-key.md"
    reason: "lease の記録の決まり（D4 プロセスやペインの生死では消さない・D5 epoch を比べてから書く）"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-11-08-decision-355-supervisor-recovery.md"
    reason: "復帰の決まり（D2 子の lease の記録は書き換えない・D3 送れなかった報告を探す下限）"
tags: [orchestration, supervisor, delegation, lease, recovery, plan]
---

# #821 作業を終えた子の lease を、機械で検証してから閉じる `oe lease finish` を作る

## 背景

統括が子を起こすと、子ごとに lease（子が誰かを持つ記録）が作られる。子の作業が終わっても、lease を閉じる段がどの手順にも無く、開いた子の lease が65件残っている。

## 範囲（2026-12-23 に owner が決めた方向）

- 作るのは、親（統括）が明示して子を閉じるスクリプトだけにする。拡張していく前提で、最低限にする。
- 閉じてよい条件は、スクリプトが機械で検証する。「終わったと統括が判断してから打つ」という決まりを文書に書くだけでは、ルールで縛るのと変わらない。
- 条件を検証できないときは閉じない。検証を飛ばす指定は作らない。

次のものは、この PR では作らない。

| 後に回すもの | 後に回してよい理由 |
|---|---|
| 条件がそろった子を自動で閉じること | 検証が `finish` に入るので、あとは呼び出す場所を足すだけになる |
| 閉じ忘れの知らせと、残った lease の一覧・一括の掃除 | 1件ずつなら `finish` で閉じられる |
| `oe recover` の終了コード | 終えた子が閉じていれば、終えた子を理由に失敗で終わることは無くなる。落ちた子が残るときの扱いは残る |
| 起動に失敗した子の lease を閉じること | 閉じるきっかけが違う |
| 親の lease のロック（孫ができる競合） | 閉じる直前に確かめ直す。残る窓は「危険と、残ること」に書く |
| 番号の無いラベルの子（`night-a` など）を検証すること | 作業の終わりを示す材料が、いまの記録に無い |

認識合わせの確定版より範囲が狭くなるので、実装の承認を受けたら、新しい確定版を issue に投稿する。

## 設計判断

### DJ-1 使い方

```bash
oe lease finish <lease_id>          # 検証し、すべて通れば子のペインと lease を閉じる
oe lease finish --check <lease_id>  # 検証の結果だけを出す（何も変えない）
```

- 条件ごとに「通った・外れた・検証できない」と、見た値を1行ずつ出す。
- 閉じた、または `--check` ですべて通ったら exit 0、もう閉じていれば 7、条件が1つでも外れるか検証できなければ 10、閉じる途中で失敗したら 1 で終わる。

### DJ-2 閉じてよい条件

| 条件 | 見るもの | 検証できないとき |
|---|---|---|
| 打ったのが親である | 打った人の lease が開いていて generation が退任しておらず、その generation のプロセスから実際に打たれていて、対象がその子孫である | 閉じない |
| 孫が残っていない | 対象を親に持つ、開いた lease が無い | 閉じない |
| issue が閉じている | ラベルの先頭の `#N` を、lease の workspace のリポジトリの issue として読み、`CLOSED` である | 番号が無い・読めないなら閉じない |
| 開いた PR が残っていない | 開いた PR のうち、ブランチ名に番号 N を持つか、その issue を閉じる PR が無い | 閉じない |
| 手元に残った変更が無い | ブランチ名かディレクトリ名に番号 N を持つ worktree と、lease の workspace が worktree ならその worktree に、commit していない変更も、途中の rebase も、届け先の無い commit も無い | 閉じない |
| プロセスの本人を確かめられる | binding の pid と開始時刻で `alive` か `dead` と分かる | 閉じない |

- 条件は1つずつ関数にし、並べて呼ぶ。条件を足すときは関数を1つ足す。
- 届け先の無い commit とは、いまのリモートのどのブランチにも、マージ済みの PR にも含まれないものを指す。手元の追跡 ref は、リモートで消えたブランチも残すので使わない。squash でマージしてブランチを消すと、commit は master に同じ形では残らないので、マージ済みの PR とも照らす。
- worktree はディレクトリ名でも探す。ブランチから外れた状態（detached HEAD）だと、ブランチ名では見つからないためである。どちらにも番号が無い detached の worktree は、どの子のものか決められないので、止めずに一覧で知らせる。本体の checkout の、番号の無いブランチにある変更も同じに扱う。
- 番号は前後が数字でないものだけを一致とする（`#82` が `821` に当たらない）。
- `gh` は10秒で打ち切り、失敗は「検証できない」とする。PR の一覧が上限の件数に達したときも「検証できない」とする。

hub の開いた子20件に、issue・PR・worktree の有無の3つを手で当てた結果（2026-12-23）は次のとおりである。親子・孫・プロセスの条件は、ここでは当てていない。

| 結果 | 件数 | 中身 |
|---|---|---|
| 通る | 10 | #585・#602・#605・#607・#713・#724・#725・#726・#736・#765 |
| 外れる | 2 | #763（issue が開いている）・#764（issue と PR が開いている） |
| 検証できない | 8 | ラベルに番号が無い |

### DJ-3 閉じる順

1. すべての条件を検証する。1つでも通らなければ、ペインにも lease にも触らない。
2. プロセスが動いていれば、`oe handoff retire` と同じ手順で子のペインを閉じる。ペインは、プロセスの端末から引く（既存の `oe_lease_resolve_pane` は6時間以内の拍動が要り、作業を終えて待っている子を引けないため。実装のときに変えた）。`gh` を待つあいだに変わりうるので、先に、lease が開いていること・`epoch` が変わっていないこと・孫が無いことを確かめ直す。打ったのが親であることと、worktree が検証したときから変わっていないことも確かめ直す。続けて前面のプロセスを pid と開始時刻で照らし、`tmux kill-pane` のあと、一覧でペインが無いことを確かめる。
3. プロセスが終わったことを、10秒まで待って確かめ、worktree が変わっていないことをもう一度照らす。
4. lease のロックの中で、開いていること・`epoch` が変わっていないこと・孫が無いこと・プロセスが動いていないことを確かめ直してから閉じる。
5. 途中で失敗したら lease は開いたままにし、どこまで進んだかを出す。もう一度打つと、条件を検証し直し、通れば続きから閉じる。

### DJ-4 手順の側に書くこと

`delegate-task` とゲート6（マージ後の後始末）の行に、「子を閉じるときは `oe lease finish` を打つ。exit 10 なら、外れた条件を片付けてから打ち直す」と書く。打つのは worktree を消す前にする（消すと検証できなくなる子がいるため）。検証する材料をそろえられない子は、閉じずに理由を owner に伝えると書く。終わったかの判断基準は文書に書かず、スクリプトを正とする。

既存の `oe lease close` は条件を検証しないまま残る。番号の無い子と、binding の無い子の逃げ道になるためである。手順からは案内しない。

## 変えるファイル

| ファイル | 変更 |
|---|---|
| `projects/orchestration-engine/lib/lease-finish.sh`（新規） | 条件の関数と、閉じる処理 |
| `projects/orchestration-engine/lib/lease.sh` | `oe_lease_close` に、閉じる直前の確かめ直しを足す |
| `projects/orchestration-engine/bin/oe-lease` | `finish` を足す |
| `projects/orchestration-engine/tests/test_lease_finish.sh`（新規） | 下のテスト |
| `projects/orchestration-engine/bin/README.md`・`canonical/orchestration-spec/document-format.md`・`canonical/skills/delegate-task/SKILL.md` | 使い方と、手順の1行 |

## 合格条件とテスト

- 条件がすべて通る子は、動いていればペインが閉じ、プロセスが終わり、lease が閉じる。動いていなければ lease だけが閉じる。
- 条件を1つずつ外したとき、また1つずつ検証できなくしたとき（`gh` が無い・失敗・時間切れを含む）、exit 10 になり、ペインと lease が変わらない。
- `--check` は記録を1バイトも変えない。
- ペインの前面が別のプロセス・閉じたあとに一覧を引けない・プロセスが終わらない・途中で `epoch` が進んだ、のどれでも lease は開いたままになる。打ち直すと閉じられる。
- 手元の変更の条件は、detached HEAD の worktree の変更を見つける。squash でマージしてブランチを消したあとの worktree は通る。
- 検証のあと、ペインを閉じる前に孫ができたら、ペインに触らずに止まる。
- `#82` と `#821` を取り違えない。
- 既存のテストが通り、`shellcheck` の指摘が増えない。bash 3.2 と 5 で確かめる。
- 専用の tmux server で、`claude` と `codex` の子を1つずつ実際に閉じる。
- 本物の記録には `--check` だけを打ち、上の20件の表と、issue・PR・worktree の結果が合う。

## 手順

1. 条件の関数を、テストを先に書いてから作る。
2. 閉じる処理と `finish` を作る。
3. 専用の tmux server と、本物の記録への `--check` で確かめる。
4. 文書を直す。
5. 全テストと `shellcheck` を通し、実装のレビューを1周して、採否を episode に書く。
6. PR を作って止まる。本物の子の lease を閉じるのは、マージのあとに owner の承認を受けてからにする。

## 危険と、残ること

- 条件が見るのは issue・PR・worktree に現れた作業だけである。どこにも書かれていない残り（会話の中だけの約束など）は検証できない。
- PR の本文で issue に触れているだけの PR（`Refs #N`）は、ブランチ名に番号が無ければ拾えない。
- 確かめてからペインを閉じるまでと、孫が無いことを確かめてから lease を閉じるまでに、ごく短い窓が残る。
- 開いた統括から親子をたどって届かない子（65件のうち22件）は、親がいないので `finish` では閉じられない。
- 戻し方は PR の revert である。閉じた lease を開き直す道具は無い。
