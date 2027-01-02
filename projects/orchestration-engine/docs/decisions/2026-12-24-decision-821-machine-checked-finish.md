---
id: "01MAHQ4NMFE924PEC1SN9Y7ZTD"
title: "終えた子は親が明示して閉じ、閉じてよいかはスクリプトが検証する。検証を飛ばす指定は作らない"
date: 2026-12-24
type: decision
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/821"
    reason: "本 decision が記録する owner の判定（2026-12-23）の issue"
  - type: derived_from
    ref: "projects/orchestration-engine/docs/plans/2026-12-21-plan-821-close-finished-child-lease.md"
    reason: "判定の材料。条件の一覧と、後に回したもの"
  - type: reference
    ref: "projects/orchestration-engine/docs/episodes/2026-12-21-episode-821-close-finished-child-lease.md"
    reason: "作業の記録。代替案の探索・設計SO・実装SO・PR のレビューの採否"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-11-06-decision-577-record-identity-key.md"
    reason: "プロセスやペインの生死では lease を消さない決定。本 decision はその上で、閉じてよい条件を決める"
tags: [orchestration, lease, delegation, guardrail]
---

# 終えた子は親が明示して閉じ、閉じてよいかはスクリプトが検証する

## コンテキスト

作業を終えた子の lease（委譲した子が誰かを持つ記録）を閉じる手順が無く、開いたままの lease が溜まっていた。最初の案は、終えた子を自動で閉じるものだった。次の案は統括が `finish` を実行する形にしたが、作業が終わったかの判断は「統括が判断してから実行する」という文書の決まりに任せていた。

owner は 2026-12-23 に「親が明示して閉じる。条件が機械で検証できないと意味が無い。スクリプトに閉じ込めないと、ルールで縛るのと変わらない」と答え、拡張していく前提で最低限を作ることを決めた。

## 決定

1. **閉じるのは親で、明示して実行する。** 自動では閉じない。
2. **閉じてよいかは `oe lease finish` が検証する。** 条件は、実行したのが本人である親か祖先・開いた孫が無い・issue が閉じている・その issue の開いた PR が無い・worktree に残りが無い・プロセスの本人を確かめられる、の6つである。すべて通ったときだけ、ペインと lease を閉じる。
3. **検証できないときは、外れたときと同じく閉じない。** 読めない・空・時間切れ・材料が無いことを「無い」と読まない。
4. **`finish` に検証を飛ばす指定を作らない。** 検証しない既存の `oe lease close` は、番号や binding の無い子の逃げ道として残すが、手順からは案内しない。検証する材料が無い子は閉じずに、理由を owner に伝える。

## 根拠

- **自動で閉じる案を採らなかった理由**: 作業を終えた子のプロセスは、ふつう動いたまま残る。「プロセスが終わった」を条件にすると、終えた子は検出できず、tmux ごと落ちて作業が残る子のほうを閉じてしまう。
- **文書の決まりに任せる案を採らなかった理由**: 判断が人や AI に残るので、守られなかったときに止めるものが無い。
- **成果を受理した記録を根拠にする案を採らなかった理由**: 受理を表す出来事が engine にまだ無い。

## 結果

- ラベルの先頭が `#番号` でない子は閉じられず、開いたまま残る。
- 会話の中だけの約束のように、issue・PR・worktree に現れない残りは検証できない。
- 親が実行し忘れると、lease は開いたまま残る。閉じ忘れの知らせと一括の掃除は、後に回した。

## 見直す条件

- engine が成果の受理を出来事として記録するようになったら、自動で閉じる案を考え直す。
- 番号の無い子が増えて溜まるなら、その子を検証する条件を足す。検証を飛ばす指定は足さない。
