---
id: "01MAM8ZJQHWCAA35C11NZNVFQD"
title: "#820 tmux ごと落ちたあと、統括が子を同じ会話で開き直せるようにする"
date: 2026-12-24
type: plan
status: stable   # ゲート3（owner の承認）は 2026-12-25
so:
  design: weak
  impl: weak
  reason: "engine の復帰の経路で、落ちたときにしか通らないため、別の目で見る。変更は PR 1本で戻せる。設計は Codex と Claude の2レーンで回した（Cursor は未ログインで返らなかった）"
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/820"
    reason: "本 plan の issue"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/820#issuecomment-8036875711"
    reason: "着手時の認識合わせの確定版（深掘りなし）"
  - type: reference
    ref: "projects/orchestration-engine/docs/episodes/2026-12-24-episode-820-reopen-lost-children.md"
    reason: "作業の記録（実測・代替案・設計のセカンドオピニオンの採否）"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-11-06-decision-577-record-identity-key.md"
    reason: "会話の ID を登録するのは本人の verb だけで、拍動の記録は登録の根拠にしない、という決まり"
  - type: design_context
    ref: "projects/orchestration-engine/docs/plans/2026-11-08-plan-355-supervisor-recovery.md"
    reason: "oe recover と hint の設計"
tags: [orchestration, supervisor, delegation, lease, recovery, plan]
---

# #820 tmux ごと落ちたあと、統括が子を同じ会話で開き直せるようにする

## 背景

統括と子が tmux ごと落ちたとき、統括は会話を開き直して `oe recover` で戻れる。子については、`oe recover hint --all` が会話を開き直す1行を出すはずだったが、`oe-delegate` で起こした Claude Code の子では出ない。子の lease（統括と子が誰かを持つ記録）に、会話の ID が入っていないためである。2026-12-20 の復帰では、会話の記録を人手で探して ID を特定し、統括が手順の文書を見ながらペインを1つずつ開いた。

## 範囲

- 作るもの: 会話の ID を引いて1行を出すことと、統括が落ちた子を1つのコマンドで開き直すこと。PR は1つにする。
- 作らないもの:
  - 全部の子の一括復帰と、作業が残っているかの自動判定。どの子を戻すかは統括が指定する。
  - 統括そのものを開き直すコマンドと、復帰の依頼の受け方。#609 と重なるので、直さずに残す。ペインを開いて会話を開き直す部分は、#609 が後で使える。
  - 復帰した直後の子が親へ送れない不具合の修正。#639 で直っているので、落とす試験で送れることだけを確かめる。
  - Codex の子を開き直すこと。会話を開き直したときの権限の再現が #655 で決まっていないためである。

## 設計判断

### 会話の ID を、拍動の記録から引く

- 拍動の記録（heartbeat の sidecar）は、ファイル名が会話の ID で、中に lease の ID と世代（generation）を持つ。engine が lease の名前で書く記録（`floor` が付いたもの）は除く。
- `hint` は、lease に登録された ID があればそれを使う。無ければ、次の両方を満たすときだけ、拍動の記録から引いた ID で1行を出す。
  - lease と世代が一致する記録が、ちょうど1つある。
  - その ID の会話の記録（`~/.claude/projects/` の下の `<ID>.jsonl`）が残っている。
- 満たさないときは、理由（記録が無い・複数ある・会話の記録が無い）と、一覧から会話を選ぶ手順を出す。1行は出さない。
- 当てるのは、エージェントが Claude Code の委譲の lease だけである。統括の lease は、owner の確認を求める決まりがあるので当てない。
- 親は ID を登録しない。登録は、復帰した子が `oe recover` で行う。#577 の decision は変えない。
- 拍動の記録は約1900件あるので、走査は `hint` の1回につき1回にする。

採らない案は次のとおりである。

- Codex と同じように、最初の指示で子に `oe lease bind` を実行させる。いま動いている子と、すでに落ちた子に効かない。登録に失敗すると作業が始まらない。
- `oe-delegate` が `claude --session-id` で ID を先に決めて登録する。本人だけが登録する決まりを変えることになり、`/clear` のあとは古い ID が残る。
- 会話の記録の中身を、依頼の書面の名前で検索する。統括やほかの子の会話も当たることが、2026-12-20 の復帰で分かっている。

### 子を開き直すコマンド `oe recover reopen <lease_id>`

統括が自分の Bash から、子を1体ずつ指定して実行する。順は次のとおりである。

1. 復帰のロック（`oe recover` と同じもの）を取る。以下の確認は、すべてこのロックの中で行う。
2. コマンドを実行したのが、子の直接の親の本人であることを確かめる。`oe lease finish` の確認の関数を使う。孫は、戻った子が自分で開き直す。
3. 子の binding（いまのプロセスの記録）を見る。プロセスが生きていれば「動いているので、開き直しは要らない」と出して exit 0 で終わる。生死が分からなければ止まる。
4. 会話の ID を、上の引き方で決める。決まらなければ止まる。
5. 同じ会話がもう開いていないかを、2つの方法で見る。開いていればペインを作らず、場所を出して手順7へ進む。
   - その ID を起動の引数に持つプロセスがある（自分が前に起こして、復帰が終わっていないもの）。
   - その ID の拍動の記録が指すペインで、エージェントが前面で動いている（人が一覧から開いたもの）。
6. 統括のペインを分割し、`exec env OE_LEASE_ID=… OE_GENERATION=… claude --resume <ID> '<oe recover を実行する指示>'` を起こす。子の作業ディレクトリが統括と違うときは、統括の `.oe` を `--add-dir` で渡す。
7. 子が `oe recover` を終えるまで、約90秒待つ。binding が新しいプロセスになり、同じ ID が登録されたら exit 0 で終わる。

| exit | 意味 |
|---|---|
| 0 | 子が同じ会話で戻った（前から戻っていた場合を含む） |
| 1 | ペインは開いたが、子の復帰をまだ確かめられない。もう一度実行すると続きから確かめる |
| 2 | 呼び方の誤り・前提の不足 |
| 10 | 条件に合わないので、何も変えていない |

- binding は子が自分で書き換える。親が書かないので、「binding が新しく、ID も登録済み」なら、子が自分で `oe recover` を実行したと言える。
- 会話を開き直すときに確認の画面が出ることがある（長い会話を長い休みのあとに開いたとき）。engine は答えずに待ちを終え、ペインの場所と、owner に見てもらう案内を出す。
- 待つ時間を約90秒にするのは、Bash の既定の時間切れ（120秒）より前に結果を出すためである。

### 起動時の引数

Claude Code の公式文書（https://code.claude.com/docs/en/sessions.md ）では、`--resume` でモデルと権限のモードが戻り、`--add-dir` は戻らない。そこで `--add-dir` だけを補う。`bypassPermissions` は戻らないので、権限を広げて起こした子は、広げない状態で戻る。広げ直すには、いまの承認の手順を通す。

## 変えるファイル

| ファイル | 変更 |
|---|---|
| `projects/orchestration-engine/lib/heartbeat-resolve.sh` | lease と世代から会話の ID の候補を引く関数 |
| `projects/orchestration-engine/lib/agent.sh` | 会話を開き直す1行に、`--add-dir` と最初の指示を足せるようにする |
| `projects/orchestration-engine/bin/oe-recover` | `hint` の候補の表示、`reopen`、「子が落ちていれば」の案内 |
| `projects/orchestration-engine/tests/test_oe_recover.sh`・`tests/test_agent.sh` | 下のテスト |
| `projects/orchestration-engine/bin/README.md` | `hint` と `reopen` の使い方 |
| `canonical/skills/doc-flow-guardrail/SKILL.md` | 「応答しない統括の復帰」の節。子を戻すのは owner でなく統括で、`reopen` を使う |

確定版の修正範囲に挙げた `oe-delegate` は、上の設計では変えずに済む。

## 手順

### I0: 作業の準備をする

- [x] ブランチを push し、この plan と episode を載せた draft PR を作る。
- [x] この plan の status を `in-development` にする。

### I1: 最初の指示つきの resume を、先に試す

- [x] 専用の tmux サーバ（`tmux -L`）と一時の置き場で、短い会話を作って閉じ、`exec env … claude --resume <ID> '<指示>'` で開き直す。
- [x] 指示が1つの発言として届くこと、会話の ID が変わらないこと、前面のプロセスが `claude` であることを見る。
- [x] 確認の画面が出たとき、指示が残るかを見る。画面を再現できなければ、確かめられなかったと episode に書く。
- [x] 確認: 指示が届かないなら、I3 の手順6を「開いてから、入力欄が空だと確かめて `oe send` で送る」に替える。この入れ替えは plan の「変更」に当たるので、統括へ照会してから進む。

### I2: 会話の ID を引き、`hint` の1行を出す

- [x] テストを先に書く: 候補が1つ・0・複数・会話の記録なし・`floor` の記録だけ・世代が違う・統括の lease・Codex の lease。
- [x] `lib/heartbeat-resolve.sh` に関数を足し、`hint` から使う。
- [x] 確認: `bash projects/orchestration-engine/tests/test_oe_recover.sh` が通り、`hint` の前後で記録が1バイトも変わらない。
- [x] 確認: 本物の記録に `oe recover hint --all` を実行し、1行が出る子の数を、直す前の実測（ID の無い開いた子33件のうち29件）と比べる。

### I3: `reopen` を作る

- [x] テストを先に書く: 手順2〜5のそれぞれで止まり、記録とペインが変わらないこと。二度目の実行と、同時に2つ実行したときに、ペインが1つしかできないこと。人が先に開いた会話を見つけること。待ちが時間切れになり、もう一度実行すると exit 0 になること。
- [x] `bin/oe-recover` に `reopen` を足す。
- [x] 確認: `tests/test_oe_recover.sh`・`tests/test_agent.sh`・`tests/test_lease_finish.sh` が、bash 3.2 と 5 で通る。`shellcheck` の指摘が増えない。

### I4: 案内と文書を直す

- [x] `oe recover` の「子が落ちていれば」の案内、`bin/README.md`、`doc-flow-guardrail` の節を直す。
- [x] 確認: 「owner が子を resume する」という案内が残っていないことを `grep` で見る。

### I5: 子のいる統括を、tmux ごと落とす試験を通す

- [x] 専用の tmux サーバを、記録の置き場（`OE_LEASE_DIR`・`OE_HEARTBEAT_DIR`・`OE_DELEGATE_STATE_DIR`・`OE_EVENT_DIR`）を一時ディレクトリに向けて起こす。
- [x] 本物の Claude Code の統括を立て、`oe-delegate` で子を起こす。子に作業の印を1つ覚えさせる。
- [x] 専用のサーバを `kill-server` で落とし、起こし直す。統括を `hint` の1行で開き直し、`oe recover` のあと `oe recover reopen <子の lease>` を実行する。
- [x] 合格条件:
  - 落ちる前と同じ会話の ID が、同じ lease に登録されている。
  - 子が `oe tree` で統括の下に alive として出て、覚えさせた印を答える。
  - 子の `oe send --to-parent` が、新しい統括のペインに届く。
  - もう一度 `reopen` を実行しても、ペインが増えない。
  - 子を戻すために人が実行したコマンドが0である。
  - 本物の記録に、試験の lease が1件も無い（常駐が書く拍動の記録は、比較から外したと書く）。

### I6: 仕上げて報告する

- [x] engine の全テストを、独立した組に分けて並列に通す。
- [x] 実装のセカンドオピニオンを1周し、採否を episode に書く。
- [x] PR の本文を書き、Copilot のレビューに1ラウンド対応する。
- [x] 昇格を判定し、注入された教訓への観測を書き、episode を閉じる。文書の status をそろえる。
- [x] PR を ready にして、統括へ報告する。ここが終端である。マージ・worktree の掃除・issue の close はしない。

## 認識合わせとの対応

| 確定版の項目 | 手順 |
|---|---|
| `hint --all` が1行を出す | I2 |
| 統括が1つのコマンドで開き直す | I3・I4 |
| tmux ごと落とす試験 | I5 |
| 拍動の記録を候補に足して比べる | 設計判断「会話の ID を、拍動の記録から引く」・I2 |
| 起動時の引数 | 設計判断「起動時の引数」・I3 |
| 専用の tmux サーバ | I1・I5 |
| ID を決められない子は、理由を出して止める | I2・I3 |
| もう一度実行でき、二重に起こさない | I3・I5 |
| 同じ会話の ID が同じ lease に登録される | I5 |
| 親へ送れることの確認 | I5 |

## 注入された教訓の当て方

- tmux で claude を起こす1行は `exec` の形にする: `reopen` の手順6。
- 偽物に差し替えたら、本物に届く経路が残っていないことを確かめる: I2・I3 のテストは、偽の tmux と ps の呼び出しの記録を最後に確かめる既存の足場を使う。
- 子のプロセスに書き換えを任せるなら、子の側で確かめ直す: binding と ID は、子の `oe recover` が自分で確かめて書く。
- 本物の環境の前後の比較から、常駐が書くものを外す: I5 の合格条件。
- 会話の記録を探すときは、自分の会話を除く: 中身の検索はしない。ID の名前のファイルがあるかだけを見る。
- 上流から受け取った識別子は、原文から写して実在を確かめる: この plan のパスと issue・PR の番号。

## 危険と、残ること

- `/clear` の直後、新しい拍動の記録が書かれる前の数秒に落ちると、古い会話を開きうる。
- `/clear` を使った子は、拍動の記録が複数になるので自動では開き直せない。委譲の lease 113件のうち、複数だったのは1件である。
- 人が一覧から会話を開いた直後の数秒は、二重に開いたことを検出できない。
- 会話の記録は既定で30日で消える。それより長く止まっていた子は戻せない。
- 戻し方は PR の revert である。記録の形（schema）は変えない。

## 設計のセカンドオピニオン

Codex（gpt-6.2-sol・設定から解決）と Claude（claude-sonnet-5-6）に1回ずつ見せた。Cursor は未ログインで返らなかったので、Claude に替えた。

- 採ったもの:
  - 確認をすべてロックの中で行う。
  - 人が開いた会話を、拍動の記録のペインでも見つける。
  - 実行できる人を直接の親に限る。
  - 子が自分で復帰を終えたことを見てから成功とする。
  - 最初の指示つきで会話を開き直し、画面の待ちと送信を省く。
- 採らなかったもの:
  - 拍動の記録から引いた ID を、owner が毎回確かめる。人の操作が増え、望む結果に反する。
  - 掃除（`oe lease gc`）で30日で消える拍動の記録を残す。会話の記録も同じ日数で消えるので、残しても開けない。

## ゲート3 のあとの変更

どれも補正で、作るものと合格条件は変えていない。

- I2 と I3 のテストを、`tests/test_oe_recover.sh` に足さず、`tests/test_oe_recover_reopen.sh` に分けた。既存のファイルが1回90秒かかるためである。
- `reopen` が止まる条件に、「登録済みの会話より新しい別の会話が拍動の記録にある」と「子の作業ディレクトリが無い」を足した。
- `reopen` のロックは、ペインを作ったあと `claude` が前面に出るまで（最大10秒）持つ。それより長く持つと、子の `oe recover` が同じロックを取れない。
- 実装のレビューを受けて、終わり方を細かくした。生きている子でも、登録された会話と違う会話が同じ子の拍動の記録にあれば exit 1 にする。待つあいだに lease が閉じるか generation が進んでも exit 1 にする。`hint` は、もう開いている子に1行を出さない。開いているかを確かめられないときは、1行に注意を添える（Copilot のレビュー）。
- 復帰した子に出る「次にやること」を、子に向けた文に分けた。落ちた子の案内には「作業が残っていれば」を入れた（I5 の試験で見つかった）。
