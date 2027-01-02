---
id: "01MAMB96AVAPMAPWYT2050HWTV"
title: "落ちた子は、起こした統括が同じ会話で開き直す。会話の ID は拍動の記録から候補として引き、登録するのは戻った子だけにする"
date: 2026-12-25
type: decision
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/820"
    reason: "本 decision のきっかけの issue"
  - type: derived_from
    ref: "projects/orchestration-engine/docs/plans/2026-12-24-plan-820-reopen-lost-children.md"
    reason: "owner が承認した設計（2026-12-25）"
  - type: reference
    ref: "projects/orchestration-engine/docs/episodes/2026-12-24-episode-820-reopen-lost-children.md"
    reason: "実測・試しの結果・セカンドオピニオンの採否"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-11-06-decision-577-record-identity-key.md"
    reason: "会話の ID を登録するのは本人の verb だけ、という決まり。本 decision はそれを変えずに、開き直すときの引き方を決める"
tags: [orchestration, delegation, lease, recovery, heartbeat]
---

# 落ちた子は、起こした統括が同じ会話で開き直す

## コンテキスト

`oe-delegate` で起こした Claude Code の子は、lease（委譲した子が誰かを持つ記録）に会話の ID を持たない。decision #577 が「会話の ID を登録するのは、本人が動かす verb だけ」と決めていて、子が自分で登録するのは復帰のときだからである。その結果、tmux ごと落ちると、`oe recover hint` は子の会話を開き直すコマンドを出せず、owner が一覧から会話を探して1つずつ開き直していた。

一方で、拍動の記録（statusLine が書く heartbeat）は、ファイル名が会話の ID で、中に lease の ID と generation を持つ。

## 決定

1. **会話の ID は、拍動の記録から候補として引いてよい。登録の根拠にはしない。** lease の ID と generation が合う記録がちょうど1つで、会話の記録も残っているときだけ使う。1つに決まらなければ、どれかを選ばずに止まる。
2. **開き直すのは、その子を直接起こした統括である。** 子を名指しして `oe recover reopen` を実行する。孫は、戻った子が開き直す。まとめて復元することも、作業が残っているかの自動の判定もしない。
3. **`reopen` は lease に書かない。** binding と会話の ID は、戻った子が自分の `oe recover` で書く。だから「binding が新しいプロセスになり、同じ ID が登録された」ことが、子が自分で戻ったことの証拠になる。開き直しを成功とするのはこのときだけである（はじめから落ちていない子には何もせず、開き直しは要らないと返す）。
4. **子への指示は、会話を開き直すコマンドの引数で渡す。** 開いたあとの画面に文字を送らない。

## 根拠

- **`oe-delegate` が会話の ID を先に決めて登録する案を採らなかった理由**: 本人だけが登録するという決まりを変えることになる。`/clear` で会話が替わると、古い ID が残る。
- **最初の指示で子に登録させる案を採らなかった理由**: すでに落ちた子に効かない。登録に失敗すると、作業そのものが始まらない。
- **候補を owner が毎回確かめる案を採らなかった理由**: 人の操作を無くすのが目的で、それに反する。実測では、世代まで合う記録は委譲の lease 113件のうち104件でちょうど1つだった。複数あったのは1件で、その場合は止まる。
- **統括が binding を書き、画面が空くのを待って「復帰して」を送る案を採らなかった理由**: 親が書くと、子が復帰を終えたかを記録から言えなくなる。画面を見分けられないときは、確認の画面に文字が入りうる。途中で失敗すると、やり直しても止まる。

## 結果

- 会話が1つに決まる子については、戻すために人が実行するコマンドは無くなる。人が開き直すのは統括だけである。決まらない子は、いままでどおり owner が会話を選ぶ。
- `/clear` を使った子は、記録が複数になりうるので、自動では開き直せないことがある。
- 会話の記録は既定で30日で消える。それより長く止まっていた子は戻せない。
- Codex の子は対象にしない。会話を開き直すときの権限の扱いが決まっていない（#655）。

## 見直す条件

- 拍動の記録の形が変わり、lease の ID か generation を持たなくなったら、引き方を考え直す。
- `/clear` を使う子が増えて止まる件数が目立つなら、いちばん新しい記録を選んでよいかを考え直す。
- Claude Code が、会話を開き直すときの最初の指示の扱いを変えたら、指示の渡し方を考え直す。
