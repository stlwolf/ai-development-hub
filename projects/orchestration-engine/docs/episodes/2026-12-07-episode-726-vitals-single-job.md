---
id: "01M98AMRAHGM9VQFV24BG0WJCK"
title: "#726 統括の見張りを1本の job で全員見る形にし、人が手で job を足す工程をなくす"
date: 2026-12-07
type: episode
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/726"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/726#issuecomment-7483234185"
    reason: "着手時の認識合わせの確定版（2026-12-07・深掘りなし）。この単位はこれを前提にする"
  - type: reference
    ref: "projects/orchestration-engine/docs/plans/2026-12-07-plan-726-vitals-single-job.md"
    reason: "この単位の plan"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-12-04-decision-671-multi-supervisor.md"
    reason: "置き換える決定（「決定」の8番・見張りは統括ごとに job を1本）と「帰結」の owner が job を足す1行"
tags: [orchestration, supervisor, multi-supervisor, watchdog, launchd, vitals]
promotion:
  - subject: "統括の列挙の正本を lease の記録にする"
    verdict: required
    ref: "本文: lease の記録から統括を列挙できる"
  - subject: "「知らせが届いた」を WezTerm のログの ai_notify 行で確かめる"
    verdict: required
    ref: "本文: launchd からの知らせが WezTerm まで届いている証拠がある"
  - subject: "launchctl は HOME を差し替えても本物の launchd を書き換える"
    verdict: not-required
    ref: "本文: P2: plan の初版を書いた（2026-12-07）"
  - subject: "「試験はどれも HOME を差し替えている」は grep で確かめてから前提にする"
    verdict: not-required
    ref: "本文: 1回目: 3レーンとも refuted"
  - subject: "本物の状態の前後比較は、常駐が書くものを除いて組む"
    verdict: required
    ref: "本文: 2回目: Codex は refuted、Claude と Cursor は survived"
  - subject: "親でガードを通して子に操作させる形では、子でガードを通し直し、値を明示して渡す"
    verdict: required
    ref: "本文: 3回目: Codex は refuted、Claude は not-refuted"
  - subject: "job の再登録のロックを、本体の bash が lockf で持つ形にする"
    verdict: not-required
    ref: "本文: 2回目: Codex は refuted、Claude は not-refuted"
  - subject: "実装SO を4回で止めて先へ進む"
    verdict: not-required
    ref: "本文: 実装SO の採否（4回分）"
  - subject: "時間帯（TZ）の違いによる誤判定をこの PR で直さない"
    verdict: not-required
    ref: "本文: 1回目: 2レーンとも refuted"
---

# #726 統括の見張りを1本の job で全員見る形にし、人が手で job を足す工程をなくす

**この episode は着手時（2026-12-07）に枠を作り、作業しながら追記している。** 後追いで再構成した節があれば、その節の冒頭に `reconstructed` と書く。

## なぜこの作業が始まったか

同じリポジトリに2人目の統括（pages）を立てたが、見張りの job には名前の無い統括の席の宣言しか渡されておらず、pages の文脈が尽きかけても owner に知らせが届かない（2026-12-07・統括 pages からの申し送り）。#671 の decision は「統括ごとに job を1本・owner が手で足す」と決めていたが、owner は 2026-12-07 にこの形を取り下げ、「明示の指定が無い限り、人が手で打つ仕組みは入れない（緊急の復帰と貼り直しは例外）」とした。この委譲は plan-first で、終端は P3（plan を draft PR に載せ、問いを統括へ送って止まる）である。

## P1: 着手（2026-12-07）

- worktree: `feature/#726_vitals_single_job` を `origin/master`（`660bac7`）から作った。
- 確定版の照合: `issue-intake` の「既存の認識合わせのコメントを調べる」手順で、最後の行が `confirmed`・見出し4・URL が brief の「認識合わせ」欄と一致した。自分では認識合わせを通し直さない。
- 読んだもの: issue の本文と確定版、#671 の decision（「決定」の8番と「帰結」）、`bin/oe-vitals`（冒頭の注記と判定の全体）、`bin/oe-handoff` の take の見張りを確かめる部分（`oe-selfcheck` の `watchdog-freshness` と `oe_hs_watchdogs`）、`lib/handoff-state.sh` の `oe_hs_watchdogs`、`lib/supervisor-dir.sh`、`lib/heartbeat-resolve.sh` の冒頭、`bin/oe-selfcheck` の `check_watchdog_freshness`、`bin/oe-confirm` の `--write-latest`、`launchd/com.stlwolf.oe-confirm.plist.template`、`scripts/sync.sh` と `scripts/sync/sync-bin.sh`、入口 `bin/oe` の冒頭、`projects/wezterm-ai-mode/lib/notify.sh`、#506・#675・#359 の本文、#671 の plan の DJ-12 と GATE 3 の問い。
- owner の手元の `~/Library/LaunchAgents/com.stlwolf.oe-vitals.plist` と `~/.wezterm.lua` は読むだけにした（書き換えていない）。

## P1: いまの見張りについて確かめたこと（2026-12-07）

設計の前提に効くものだけを書く。数はどれも 2026-12-07 22時台の手元の値である。

### job の中身

- 見張りの job は `com.stlwolf.oe-vitals` の1本で、`launchctl list` にロードされている。中身は、master の作業コピーの `bin/oe-vitals` を直接指し、`OE_BOARD_FILE` に名前の無い統括の席の宣言を渡し、15分ごとに動く。`PATH` に `~/bin` を含む。`OE_LEASE_DIR` と `OE_HEARTBEAT_DIR` は渡しておらず、`HOME` から既定の置き場を決めている（launchd が job に `HOME` を渡していることは、job が拍動を読めている記録から分かる）。
- ログ（`~/.claude/state/oe-vitals/cron.log`）は約1.5万行・2.0MB で、行に時刻が無い。どの回がいつ動いたかはログからは分からない。

### lease の記録から統括を列挙できる

- lease の記録は機械全体で1か所（`~/.claude/state/oe-lease/`）にあり、統括の lease はワークスペースと統括の名前を持つ。開いている統括の lease は7件で、ワークスペースは5つ（hub が2人・ほかのリポジトリが5人）だった。いまの job が見ているのは hub の名前の無い統括の1人だけである。
- 7件のうち1件は、binding のプロセスが無い（ほかのリポジトリの統括で、最後の更新は 2026-11-26）。全員を見る形にすると、最初の走査でこの1件に death の知らせが1回出る。
- engine は席の宣言のファイル名の既定を持たない（#671 の plan の DJ-5 の表・`--board` と `OE_BOARD_FILE` で渡す）。そのため「`.oe/` 直下と `.oe/supervisors/*/` の席の宣言を探す」には、ファイル名の決まりを新しく作る必要がある。lease から統括を列挙すれば、その決まりは要らない。

昇格の印: 統括の列挙の正本は席の宣言でなく lease の記録にする（席の宣言はファイル名の既定が無い）— plan の設計判断にし、decision で確定する候補

### launchd からの知らせが WezTerm まで届いている証拠がある

- `wez notify` は WezTerm のペインに user-var を送り、`~/.wezterm.lua` の受け手が toast を出して、WezTerm のログ（`~/.local/share/wezterm/wezterm-gui-log-<pid>.txt`）に `ai_notify: <title> - <body>` を1行書く。
- いまの WezTerm のログ2本に `ai_notify:` の行が11行あり、11行とも `oe-confirm`（同じく launchd の job で、`PATH` に `~/bin` を含む）の知らせだった。launchd の job から `wez notify` を呼び、WezTerm の受け手まで届く経路は動いている。
- `oe-vitals` の知らせは、いまのログには1行も無い（ログが始まってから閾値を超えていない）。seen（通知が終了コード0で返ったときだけ書く記録）には context の知らせが9件と death が4件ある（最後の更新は 2026-11-12）。終了コード0は WezTerm に user-var を書けたことまでで、toast が見えたことではない。

昇格の印: 「知らせが届いた」の確認方は WezTerm のログの `ai_notify:` 行で取れる（終了コードより一段先）— plan の確認方に使う。knowledge の候補にもなる

### いまの job でも、lease の経路で拍動が見つからない回がある

- ログの約1.5万行のうち 1493 行が「統括の lease … の heartbeat が見つかりません（プロセス=alive）→ 検知なし」だった。その回は文脈の使用量を判定していない。同じ時間帯のほかの回は同じ統括の拍動を見つけて「健全」と出しており、交互に出る。
- 手元で job と同じ環境（`env -i` で `HOME` と `PATH` だけ）で `OE_VITALS_NOTIFY=0` を付けて1回動かすと、lease の経路で拍動を見つけて「健全」と出た。見つからない回の原因は確かめていない。推測は、`oe_hb_pane_for` が「いちばん新しい候補が同じ時刻で別のペインに分かれた」（rc 3）を返す回があることである［speculation］。
- 新しい作りは、全員を lease の経路で判定するので、この不具合の影響が全員に広がる。この issue では直さず、見つからなかった回を統括ごとに記録へ残して見えるようにし、原因の調べは follow-up にする（plan に書く）。

## P2: plan の初版を書いた（2026-12-07）

- 7項目を DJ-1〜DJ-8 にし、方針の decision（DJ-9）と「人が手で打つ」手順の一覧（DJ-10）を足した。初版の推奨は、全員を lease から列挙する1本の job・`~/bin/oe vitals` を指すひな形・engine の冪等なコマンドを `register root` と `take` が呼ぶ・`latest.json` と `oe-selfcheck` で鮮度を読む・移行のときに launchd の中から1回知らせる、だった。
- 初版を書く途中で、`launchctl` は `HOME` に関係なく本物のユーザーの launchd を書き換えると気付いた。engine の試験は `HOME` を一時ディレクトリにしているが、`launchctl` は差し替えていない。`register root` と `take` に job の再登録を足すと、既存の試験が本物の launchd に一時ディレクトリの plist をロードする。そこで「`HOME` が実際のホームディレクトリと違えば `launchctl` を呼ばない」ガードを DJ-3 に入れ、試験の前後で本物の launchd が変わらないことを GATE I1 の確認にした。

- ガードの前提を手元で確かめた: `HOME=/tmp/fakehome` で bash 5 と bash 3.2（`/bin/bash`）のどちらでも、`~<ユーザー名>` は実際のホームディレクトリを返した（`dscl` の `NFSHomeDirectory` と一致）。`HOME` を差し替えた試験の中から、実際のホームディレクトリを引ける。

昇格の印: launchctl は HOME を差し替えても本物の launchd を書き換える — 試験の足場で HOME だけ差し替えても守れない（knowledge item 01KZKBS28N0D8JF7DKYF9MW56C への観測の書き戻しか、新しい item の候補）

## P2: ゼロベースの代替探索（2026-12-07・確定の前）

`predecision-exploration` の手順どおり、初版の推奨を確定する前に、初期案と暗黙の前提を列挙した依頼文で `so-compare` を2レーン回した（`--with codex,cursor`・`SO_TIMEOUT=480`）。出力は本体のチェックアウトの `tmp/726-vitals-single-job/so-explore/`（gitignored）にある。

- Codex（`gpt-6.2-sol`・設定から解決）: 262秒・`timeout_status=success`・`tool_status=not_observed`・`VERDICT: refuted`。理由は「全 lease に広げても、lease の無い統括と別の tmux サーバの統括は見られない。記録の古さを置き直しに結び付けると、原因を判別できないまま入れ替える」。
- Cursor（`composer-2.5`・指定）: 63秒・`success`・`VERDICT: refuted`。理由は「拍動が見つからない穴を直さないまま全員に広げ、`take` と `register root` から launchd を書き換える組み合わせは危うい」。

### 探索木

```text
DJ-1 見張る範囲
├── 案A 同じワークスペースだけ（初期） → ほかのリポジトリの統括5人が残り、ワークスペースごとに job を足す工程が残る → 不採用
├── 案B 開いている lease の全員を1本で（初期の推奨） → 採用。ただし下の5つを足す
│   ├── 席の宣言のペインで判定する逃げ道を全員の走査では使わない（Codex: #506 の不具合を広げない）
│   ├── tmux サーバの pid を候補の sidecar から取る（Codex: 別のサーバの統括を落とす）
│   ├── 拍動が見つからない理由を分けて記録する（Codex: rc 3 を合成データで確かめた）
│   ├── death の直前に lease を読み直す（Codex: 交代と走査の競合）
│   └── 監視を始める前からの未通知の分を個別の death にしない（Codex）
├── lease ごとに job を足し引きする（Cursor の代替3） → 統括の出入りのたびに launchd を書き換え、片付け漏れが残りうる → 不採用
├── 起動の仕組みが終了を待ち、statusLine が閾値でイベントを出す（Codex・Cursor の代替1・5） → 統括の起動と statusLine を変え、issue の範囲を超える → follow-up の候補
├── 別のホストが期限を見る・owner の画面が対応待ちを持つ（Codex） → 外のサービスか新しい画面が要る → 不採用
└── 統括の session の中のタイマーで見る（Cursor の代替4） → death は外から見る必要がある（#336 の前提）→ 不採用
DJ-3 置く仕組み
├── sync に target を足す（初期） → 人が打つ。worktree から試せない → 不採用
├── engine の冪等なコマンドを register root と take が呼ぶ（初期の推奨） → 採用。ただし下の3つを足す
│   ├── 先に確かめ、駄目ならいまの job に触れない／bootstrap 失敗で前の plist に戻す（Codex）
│   ├── 記録が古いだけでは job を登録し直さない（Codex: 原因を判別できない）
│   └── take が中で register root を呼ぶので2回届く → 2回目は何もしない（Codex の指摘を `bin/oe-handoff` の登記の段で確かめた）
├── 配布元（sync）の1か所に寄せて直列にする（Codex） → 人が打つ → 不採用。直列化はロックで受ける
└── oe-confirm の job に合わせる（Cursor の代替2） → 検知器が混ざる・oe-confirm は一覧に載せるだけ → 不採用
DJ-4 鮮度
├── latest.json を別の主体が読む（初期の推奨） → 採用。版・開始と終了の時刻・統括ごとの判定を足す（Codex）
├── launchctl print の回数と最後の終了コードで見る（Cursor の代替6） → 時刻が出ない → 鮮度には使わず、読み込みの確認に使う
└── 拍動が見つからない状態が続いたら blind として知らせる（Cursor の「沈黙洪水」の指摘から） → 採用
DJ-5 届いたか
└── job の再登録の知らせに識別子を入れ、WezTerm のログで照らす（Codex） → 採用。send-text の経路と seen の記録の時点は開示だけ（Codex）
DJ-6 見分け方
├── lease_id の末尾を本文に入れる（Codex） → 採用
└── 1回の走査の新しい知らせをまとめる（Cursor・Codex） → 採用
未探索: 通知の経路そのものを WezTerm 以外にする軸（macOS の通知・別ホスト）は、確かめていない経路が増えるだけなので深掘りしなかった
```

- 停止の判断: 2レーンとも新しいカテゴリの案（起動側と statusLine による push・別ホスト・owner の画面・lease ごとの job）を出した。どれも、この issue の範囲（1本の job で全員を見る・人が手で job を足す工程をなくす）を超えるか、推奨の案より launchd を書き換える回数が増える。範囲の中での新しい案は出ていないので、上の採否で plan を確定し、設計SO（強・3レーン）に進む。
- 2レーンの `refuted` は、初版の推奨の組み合わせに対するもので、上の「足す」を入れた版に対するものではない。直した版の判定は、次の設計SO で取る。

## P2: 設計SO（2026-12-07）

強 SO・3レーン（Codex・Claude・Cursor）で、代替探索の指摘を入れた版の plan を反証させた。生の出力は本体のチェックアウトの `tmp/726-vitals-single-job/peer-review/so-design-1/` にある（gitignore の対象）。指摘を1件ずつコードに当て直す作業は、サブエージェントに任せ、重いものは自分でもコードと実物で確かめた。

### 1回目: 3レーンとも refuted

- Codex（`gpt-6.2-sol`・設定から解決・`tool_status=not_observed`・214秒）・Claude（`claude-opus-5-5`・393秒）・Cursor（`composer-2.5`・指定・64秒）。3レーンとも返り、3レーンとも `refuted` だった。
- 3レーンが共通して挙げた芯は、「engine の試験はどれも `HOME` を一時ディレクトリにしている」という plan の前提が誤りだったことである。`tests/test_oe_register.sh` は本当の `HOME` のまま `register root` を成功させている（85・125・147・199行。`HOME` を差し替えるのは222行から）。初版の「`HOME` が実際のホームディレクトリと違えば `launchctl` を呼ばない」ガードは、この試験では素通りになる。register root から job の再登録を呼ぶと、試験が本物の plist を置き換える。マージの前は `~/bin/oe` が古い master を指すので、新しい plist は古い `oe-vitals` に `--write-latest` を渡し、古い `oe-vitals` は知らない引数として終了コード2で止まる（`bin/oe-vitals` の146行）。見張りがそこで止まる（Claude のレーン）。自分でも `grep` で222行までに `HOME` の差し替えが無いことを確かめた。

必ず直す5件と、その採否:

| 指摘 | 採否 | plan で直したところ |
|---|---|---|
| 試験が本当の `HOME` で register root を通り、本物の launchd に届く（3レーン） | 採る | job の再登録を register root から外し、take の最後と `oe vitals --install` だけにした。ガードに「uid が0でない」「engine の場所が `~/bin/oe` の指す先と同じ」を足し、ガードに当たれば plist も書かない。事前の確認に `--probe` を足し、古い作りなら必ず止まる。試験の側に偽物の `launchctl` を最初のステップで入れる（DJ-3） |
| `RunAtLoad` の1回目の走査が印より先に動く（Codex・Claude） | 採る | 印を `bootstrap` の前に書き、失敗で戻すときに消す（DJ-3・DJ-5） |
| GATE 3 の問い6 が DJ-1 と食い違う（3レーン） | 採る | 問い6 を「人数で載せる」に直した |
| I1-4 の題の「古ければ job を登録し直す」が DJ-4 と食い違う（3レーン） | 採る | ステップを組み直し、take は古いとき材料を出すだけにした |
| 引数なしの動きを変えると既存の試験 [7] が落ち、手で打った `oe vitals` が知らせと印を動かす（Codex・Claude） | 採る | 全員を見る走査を `--all` で明示し、引数なしは変えない。印は `--write-latest` の走査だけが処理する（DJ-1・DJ-5） |

採った改善（主なもの）:

- 退いた統括の lease は閉じない（Codex のレーン）。`bin/oe-handoff` を読み、交代は前任の generation に `retired` の印を付けるだけで、lease を閉じるのは `oe lease close` だけだと確かめた。初版の「retire で lease が閉じて見張りから外れる」は誤りで、DJ-1 を直した。
- 拍動を探す時刻が走査の始めに固定されている（Claude のレーン）。`bin/oe-vitals` の191行と、`lib/heartbeat-resolve.sh` の77行（`[ "$ts" -le "$now" ]`）を読んで確かめた。走査のあいだに書き直された sidecar は「未来の拍動」として捨てられ、その統括はまるごと見つからない。手元で1人分の走査を時間を測って回すと約5秒（`real 5.03`）だった。いまの job のログの「拍動が見つからない」（1493行）の原因の候補だが、原因かどうかは確かめていない。安く直せて、全員を見ると窓が人数分に広がるので、この issue に入れた（DJ-1）。
- 拍動を探す lib の関数は `oe-threads` と `lib/lease.sh` も使う（自分で `grep` した）。今の関数は変えず、全員を見る走査のための関数を足す（打ち消す側の表）。
- launchd は job の環境に `XPC_SERVICE_NAME` を入れる。いまの job の `launchctl print`（読むだけ）の `environment` に `XPC_SERVICE_NAME => com.stlwolf.oe-vitals` があった。これを `latest.json` に残し、「launchd の中から届いた」を WezTerm のログの行と組で言えるようにした（DJ-2・DJ-5）。`wez notify` は呼び手を区別しないので、ログの行だけでは launchd からとは言えない（Codex・Claude）。
- そのほか: ロードされている中身との比較（`mv` のあと `bootout` の前に止まった場合）、戻す処理の失敗の出し方、古いロックの再取得、`OE_VITALS_NOTIFY=0` で何も書かない、本文を5件までにする（`wez notify` は2000文字を超えると失敗する）、記録が古いときに `launchctl print` の材料を並べる、`PATH` の順の誤記、終了コード0の意味の書きすぎ、`lstart` の時間帯への依存の開示。

採らなかったもの:

- 記録が古いときに `launchctl kickstart` で動かし直す（Claude・Cursor）。原因が分からないまま launchd を書き換えることになるので、出すだけにし、follow-up の候補にした（DJ-4 のほかの案）。
- job の再登録の日誌（前の状態と途中の状態を残し、次の実行で片付ける・Codex）。ロードされている中身との比較で、途中で止まった形を次の job の再登録で直せるので、日誌は足さない。
- 見つかったり見つからなかったりする統括も `blind` で知らせる。知らせは続いた場合に限り、途切れ途切れの見落としは `latest.json` の回数と `vitals-freshness` の詳細で見えるようにした。
- `oe-confirm` のひな形がまだ古い `launchctl load` を使っている（Cursor）。この issue の範囲の外で、「人が手で打つ」手順の一覧（DJ-10）に載せる。

昇格の印: 「試験はどれも HOME を差し替えている」は grep で確かめてから前提にする。1つの試験ファイルの途中から差し替える形があり、その前の場合は本当の HOME で動く。

### 2回目: Codex は refuted、Claude と Cursor は survived

- 前回の出力を引き継いで（`--prev`）、直した版を同じ3レーンに当てた。生の出力は `tmp/726-vitals-single-job/peer-review/so-design-2/` にある。3レーンとも返った（Codex 198秒・`tool_status=not_observed`、Claude 334秒、Cursor 98秒）。
- 3レーンとも、前回の必ず直す5件は直った版で解消したと見た。残った指摘は、決め方を変えるものでなく、plan の文の誤りと抜けだった。Claude と Cursor は「ゲート3の前に plan の文で直せば足りる」とし、Codex は直さないまま確定できないとした。
- 自分で確かめたこと: `tests/test_oe_vitals.sh` は `HOME` を差し替えていない（`HOME` を扱うのは288行の `env -u HOME` だけ）。take は、席の宣言が既に自分を指しているとき、見張りの段より前の `report_and_exit 0` で終わる（`bin/oe-handoff` の659〜672行）。`launchctl print` は、job が無いとき終了コード113を返した（無い label で読むだけのコマンドを打った）。

直した文（主なもの）:

| 指摘 | 直したところ |
|---|---|
| 偽物の `launchctl` を渡すとガードが全部外れ、plist の置き場は `HOME` から決まるので、本当の `HOME` のままの試験（`test_oe_vitals.sh`）が本物の `~/Library/LaunchAgents` に書く（Claude・Codex） | ガードを本物の形と試験の形に分けた。試験の形は `HOME` が実際のホームディレクトリと違うときだけ進む。`--install` の試験は一時ディレクトリの `HOME` のサブシェルで回す（DJ-3） |
| 終了コード1を返すだけの偽物では、成功・戻す・中身が違う、の試験を組めない（3レーン） | 偽物に筋書きのファイルを足した（DJ-3・I1-2） |
| `launchctl print` の「job が無い（113）」と「読めない」を分けていない。分けないと、新しい Mac や job が消えたときに二度と置かれない（Claude） | 113 なら登録し直し、それ以外は登録し直さずに出す（DJ-3） |
| 本物の状態の前後比較が、いまの job の `cron.log` で必ず落ちる（Claude） | 比べるものを、いまの job や OS が動いても変わらないものに限った（GATE I1-0・I1-6） |
| 生きていて拍動が古い統括の判定が無い。床の sidecar が新しい候補になる（Codex） | 判定に「拍動が古い」を足し、知らせない理由（入力待ちの統括は拍動が古くなるのがふつうで、文脈の使用量も増えない）を書いた。床の sidecar は文脈の判定に使わない（DJ-1） |
| 途中で止まった job の再登録をやり直すと `.bak` を新しい plist で上書きする（Codex） | 手元の plist が既に新しいときは `.bak` を上書きしない。ロードしたあとに要約値の記録を書き、途中で止まった形は次の job の再登録が見つける（DJ-3） |
| job の再登録に失敗して take を打ち直すと、早く終了する経路を通って job の再登録が走らない（Codex） | take が成功で終わるすべての終了の経路で呼ぶ（DJ-3・I1-4） |
| 探す直前に時刻を取っても、今の関数は約1700個の sidecar を読むあいだに同じ窓が残る。陽性対照を組めない（Claude） | 時刻を sidecar を読み終えたあとに取り、試験用に時刻を固定する別の環境変数（`OE_VITALS_LOOKUP_NOW_EPOCH`）を足した（DJ-1） |
| 手で `--write-latest` を打った走査も印を処理する。`OE_EVENT_DIR` を上書きすると印を job が見つけられない（Codex） | 印は launchd から動いた走査だけが処理する。本物の形では `OE_EVENT_DIR` の上書きがあれば止まる（DJ-3・DJ-5） |
| `bootstrap` が成功したあとに確かめだけが失敗して前の job に戻すと、「job を登録し直した」の知らせが事実と食い違う（Claude） | 戻すのは `bootstrap` が失敗したときだけにした（DJ-3） |
| そのほか | 生きている持ち主のロックは時間で取り直さない。題を200文字までに切る（`wez notify` は題500文字・本文2000文字で失敗する）。未通知の分の統括の名前も並べる。`--probe` を job の再登録の lib と同じステップに移した。take を通る試験のファイルを偽物の一覧に足した。新しい `launchctl` の読み出しも偽物を通す。I1-6 で `--write-latest` も何も書かないことを確かめる。worktree の中で `~/bin/oe` を打つ場合のガードの書きすぎを直した |

採らなかったもの: 今の `oe_hs_watchdogs` が本物の `launchctl list` を直に読む件（読むだけで、今もそうである。この issue では変えず、plan に開示した）。

昇格の印: 本物の状態の前後比較は、比べている間も動いている常駐（いまの job の `cron.log` など）を除いて組む。除かないとゲートが必ず落ち、落ちたゲートを読み飛ばす癖がつく。

### 3回目: Codex は refuted、Claude と Cursor は survived

- 生の出力は `tmp/726-vitals-single-job/peer-review/so-design-3/` にある。3レーンとも返った（Codex 146秒・`tool_status=not_observed`、Claude 360秒、Cursor 92秒）。この回の出力は、サブエージェントに任せず自分で読んだ。
- 3レーンとも、2回目の指摘は直した文で解消したと見た。Claude と Cursor は、試験や worktree から本物の launchd と `~/Library/LaunchAgents` に書く経路は閉じているとし、残りは文の食い違いだとした。
- Codex は次の4点で refuted とした。どれも決め方ではなく、job の再登録と記録の手順の順序と条件の問題で、4点とも採った。
  - ロックを取る前の確認の結果で動くと、別の実行が正しく置いた job を、後から来た実行が外しうる。ロックを取ったあとに確かめ直す（DJ-3 の手順4）。
  - 印を `bootout` の前に書くと、前の job（移行のあとは同じ label・同じ `--write-latest`）の走査が印を処理しうる。前の job を外したあとに印を書く（DJ-3 の手順4）。Claude も同じ窓を、走っている途中の走査が印を処理する形で挙げたので、走査を始めた時刻より前に書かれた印だけを処理する形も足した（DJ-5）。
  - 手で `--write-latest` を付けた走査が `latest.json` を新しくすると、止まった job を `vitals-freshness` が ok と見る。`latest.json` は launchd から動いた走査だけが書く（DJ-4）。
  - 床の sidecar を拍動の有無に数えると、`oe-send` が床を書き直すたびに `blind` の時計が止まる。床は拍動の有無にも数えない（DJ-1・A5）。
- Claude と Cursor が挙げた文の食い違いも直した。I1-1 と DJ-3 の偽物を渡すファイルの一覧（正本を DJ-3 にし、register root を通る試験のファイルを足した）、A6 と GATE I1-0 の比べるもの、A3 の `OE_EVENT_DIR` のガード、本物の形のガードの箇条書きの入れ子、試験の形のガードに `_oe_home_usable`・本物の `launchctl` を渡したとき・置き場が `HOME` の外のときを足した、本物の形のガードは判定の関数で試験する（本体のチェックアウトで試験を回すと engine の場所のガードが通るため・Claude）、未通知の分は印を書いた時点の lease だけ（Claude）。
- 3回で全レーンの合意に届かなかった。残った反対は Codex の4点で、どれも文で直せるものだったので直した。直した版にもう1回3レーンを当てて、同じ版で合意を取る（次の節）。`peer-review` の目安の3回を1回超える。理由は、残りがどれも決め方を変えない文の修正で、反対したレーンの指摘をすべて採ったため、同じ版での判定を owner に渡したいからである。

### 4回目（確認の回）: Codex は refuted、Claude と Cursor は survived

- 生の出力は `tmp/726-vitals-single-job/peer-review/so-design-4/` にある。3レーンとも返った（Codex 82秒・`tool_status=not_observed`、Claude 162秒、Cursor 53秒）。この回も自分で読んだ。
- 3レーンとも、3回目の指摘は直した文で閉じたと見た。Claude と Cursor は、本物の launchd を書き換える経路も見張りが黙る経路も新しく生まれていないとし、偽物を渡すファイルの一覧が2か所に分かれている件などの文の食い違いだけを挙げた。直した。
- Codex は新しい2点で refuted とした。どちらも採って文を直した。
  - 前の job を外したあとに印を書けないと、前の job に戻す手順が無い。印は知らせのためのものなので、書けなくても止まらずに新しい job をロードし、「job を登録し直した」の知らせが出ないことを結果に出す（DJ-3 の手順4）。
  - 未通知の分を lease_id だけで記録すると、印を書いたあとに同じ lease を引き継いだ後継の死まで未通知の分に入る。lease_id・generation・binding の組で記録する（DJ-1）。
- 設計SO はここで止めた。4回とも Claude と Cursor の判定は2回目から survived で、Codex は回ごとに前の回より細かい手順の不具合を新しく挙げ、前の回の指摘は次の回で閉じたと見ている。1回目の5件（試験が本物の launchd に届く・印の順・問いの食い違い・引数なしの動き）のような、決め方を変える指摘は2回目から出ていない。Codex の4回目の2点は、直した文を SO で確かめていない。実装SO（強・2レーン）で、job の再登録の手順のコードに当てて確かめる。
- 停止の判断を owner が判断できるように、問いのファイルの「この plan で実装に進むか」のカードに、この経緯と、確かめていない2点を書く。

## P2: 設計SO の結論（2026-12-07）

- 採った方針: 1本の job が `--all` で開いている統括の lease を全員見る。job は engine の冪等なコマンドが登録し直し、交代（`oe handoff take`）が成功で終わるすべての終了の経路と `oe vitals --install` から呼ぶ。`oe register root` は状態を出すだけ。本物の launchd には、本物の形（uid・`HOME`・engine の場所・`OE_EVENT_DIR`）と試験の形（偽物の `launchctl`・一時ディレクトリの `HOME`・置き場が `HOME` の下）のガードを通ったときだけ触る。事前の確認の `--probe` で、マージの前は必ず止まる。
- 4回の設計SO で plan が大きく変わったのは、試験が本物の launchd に届く経路（1回目）と、job の再登録の手順の順序（3回目）だった。初版の「engine の試験はどれも `HOME` を差し替えている」は誤りで、grep で確かめずに前提にしたことから来ていた。

## P3: plan を draft PR に載せ、問いを送って止まる（2026-12-07）

- 初版の plan と episode を先に commit し、draft PR #729 に載せた（本文は `Refs #726`）。設計SO の4回の修正は、そのあとの commit で同じ PR に足した。
- ゲート3 の問い（見張る範囲・job の置き方・動いている記録・届いたかの確認・知らせの題・移行・#506 との順・この plan で実装に進むか）を、判断ボードに載せる形の問いのファイルに書き、`build.py check` を通して統括へ送った。「この plan で実装に進むか」のカードには、設計SO の経緯と、SO で確かめていない2点を書いた。
- 実装には入っていない。owner の手元の `~/Library/LaunchAgents/` と launchd には、読むだけのコマンド（`launchctl print`・`plutil -p`）のほかは触れていない。

follow-up の候補（起票はしない。統括への報告に書く）:

- 拍動が見つからない残りの原因。探す時刻の修正のあとも残る分と、同じ時刻で別のペインに分かれる場合（`oe_hb_pane_for` の rc 3）。
- 起動の仕組みと statusLine が、閾値を超えた時点や終了の時点で知らせる形（走査の周期を待たない）。
- 別の常駐（`oe-confirm` の job）か statusLine が見張りの鮮度を読み、交代のあいだに job が止まっても気付ける形。
- 記録が古く job がロードされているときに `launchctl kickstart` で動かし直すか。
- `wez notify` が TTY に書けないときの `send-text` の経路の危険。
- `cron.log` が大きくなり続ける件。
- `oe-confirm` のひな形がまだ古い `launchctl load` を使っている件（「人が手で打つ」手順の一覧にも載せる）。
- 今の `oe_hs_watchdogs` が本物の `launchctl list` を直に読み、試験の出力が手元の Mac の状態で変わりうる件。

## I: 実装に着手（2026-12-08）

- owner が 2026-12-08 に plan を承認した（承認した版は commit `62e3a6d`・draft PR #729 の head）。plan を書いた子は文脈の使用量が 90% に届いたので、実装は別の子が同じ worktree とブランチで引き継いだ。範囲は plan の GATE I1-0 から I4 までで、マージ・移行（本物の環境での `oe vitals --install`）・sync・issue を閉じることは含まない。
- 統括から2つの補足を受けた。1つ目は、拍動が見つからない原因の残りを #735 として起票済みであること（follow-up の行き先にする）。2つ目は、plan で job の再登録の記録を「印」、知らせの見出しを「題」と呼んでいたが、どちらも登録された用語ではないので、コードの注記・試験名・知らせの文・decision・README では使わないこと。job の再登録の記録はファイルの名前 `reinstall-pending.json` で呼び、知らせの見出しは「タイトル」と書く。plan の文の置き換えは「ゲート3 のあとの変更」節で補正として申告する。

## GATE I1-0: 試験を回す前の本物の状態と件数（2026-12-08）

- 本物の状態を、本体のチェックアウトの `tmp/726-vitals-single-job/impl/gate-i1-0/real-state-before.txt` に写した（読むだけのコマンドで取った）。中身は、`~/Library/LaunchAgents/com.stlwolf.*.plist` の2つのファイルの sha256、`launchctl print` の `com.stlwolf.oe-vitals` と `com.stlwolf.oe-confirm` の `program` と `arguments`、見張りの記録の置き場のファイル名（`cron.log` と `seen` の2つだけ）である。いまの job は、本体のチェックアウトの `bin/oe-vitals` を引数なしで動かしている。
- 変更の前の engine の試験は 58 ファイルで、bash 5.2.37 と bash 3.2.57 のどちらでも 57 ファイルが通り、`test_prompt_receipt.sh` の [8] の1件（「ok を名乗った検査は 0 件」が 1 件になる）だけが落ちた。この1件は変更の前から落ちている。`oe-selfcheck` のどれかの検査が、この Mac では ok を返すためで、この issue の変更とは関係しない（変更のあとも同じ件数で落ちるかを GATE I1 で見る）。

## I1-1 から I1-3: 偽物の launchctl・job の再登録の lib・全員を見る走査（2026-12-08）

- I1-1（`7bda9b3`）: 偽物の `launchctl` を足し、plan の DJ-3「試験の側のガード」の一覧の6つの試験のファイルの冒頭で渡した。偽物は既定で何もせず終了コード1を返す。
- I1-2（`500092c`）: `lib/launchd-job.sh`、ひな形、`--probe`、`tests/test_launchd_job.sh`（115件）。plan の step に名前が無いものを1つ足した。未通知の分（前の job を外した時点で binding のプロセスが無い統括）を記録するために、開いている統括の lease を全部出す関数を `lib/lease.sh` に足した（`oe_lease_open_supervisors`）。試験が1つの誤りを見つけた。`plutil -extract … raw` は値のあとに改行を付けるので、ロードされている job の引数と正本の引数の比べ方がずれ、置いた直後の確認が必ず「確かめられない」になっていた。
- I1-3（`2da388f`）: `--all`・`--write-latest`・`--install` と、拍動を探す2つの関数（`oe_hb_snapshot`・`oe_hb_pick_for_lease`）。`tests/test_oe_vitals.sh` に 81件を足した（[27]〜[43]）。plan が決めていない細部は次のように決めた。
  - 未通知の分の binding は、seen に今の death のキーの形（`death|<lease>|<generation>|<pid>|<開始時刻>`）で入れ、job の再登録の識別子も `reinstall|<識別子>` で入れる。「見張りの job を登録し直した」の知らせは、まとめた知らせとは別の1件として出す。
  - 拍動の sidecar は1回の走査で1回だけ読み、全員の判定に使う。
  - 知らせのタイトルと本文は、バイトで切ってから `iconv -c` で途中で切れた文字を落とす。launchd から動くとロケールが C になり、`${var:0:200}` がバイトで切って日本語の文字を壊すためである。バイトで 200 以下なら文字でも 200 以下になる。
  - `blind` の記録（`blind-since`）は、plan の「`--write-latest` の無い `--all` は書かない」のとおり、`--write-latest` の走査が書く。手で `--write-latest` を付けた走査も書くが、`latest.json` は launchd から動いた走査だけが書く。
- 陽性対照を2つ確かめた。
  - 統括が2人いるワークスペースと別のワークスペースの1人という同じ足場に、変更の前のコード（`660bac7`）をいまの job と同じ打ち方（`OE_BOARD_FILE` に名前の無い統括の席の宣言）で当てた。出力は「現統括 %21は健全（… ctx=40% …）→ 検知なし。」の1行だけで、閾値を超えた pages（ctx 91%）は判定されず、知らせは0件だった。変更のあとのコードの `--all` は3人を判定し、pages だけを「oe watchdog: context high · alpha-repo/pages」で知らせた。試験そのもの（[27]）を変更の前のコードに当てると、`--all` を知らない引数として終了コード2で止まるので、落ちる理由が「2人目を見ていない」ことにならない。そのため、いまの job の打ち方で当てて確かめた。足場と結果は本体のチェックアウトの `tmp/726-vitals-single-job/impl/positive-control/` にある。
  - 走査を始めたあとに書き直された sidecar: 同じ足場で、拍動を探す時刻を走査の始めにすると見つからず（[31] の陽性対照）、変更していない1人を見る走査も見つけない。拍動の時刻を走査の始めより前にすると1人を見る走査も見つけるので、見つからなかった理由は時刻だけである。
- 試験が壊れた実装を落とすかを、3か所を一時的に壊して確かめた（拍動を探す時刻を走査の始めにする・death の直前の再読み込みを外す・知らせが失敗しても seen を書く）。それぞれ [31]・[35]・[36] が落ち、元に戻すと 165件すべて通った。

## GATE I1-3: 試験の一式と本物の状態（2026-12-08）

- engine の試験を、bash 5.2.37 と bash 3.2.57 のどちらでも 59 ファイル回した。GATE I1-0 の件数と違ったのは、新しい `test_launchd_job.sh`（115件）と、`test_oe_vitals.sh` が 84件から 165件に増えたことだけだった。`test_prompt_receipt.sh` の [8] は bash 5 の回では変更の前と同じく落ち、bash 3.2 の回では通った。この Mac の `oe-selfcheck` の検査の結果で変わる件で、回によって違う。
- 本物の状態を取り直し、GATE I1-0 の写しと同じだった。試験の外から偽物の `launchctl` を呼んだ記録は0件だった。

## 直したこと: 走査を始めたあとに書かれた reinstall-pending.json（2026-12-08）

- plan の「「知らせが届く」を何で確かめるか」節（DJ-5）は、走査を始めた時刻より前に書かれた `reinstall-pending.json` だけを処理すると決めている。I1-3 の実装はこの条件を見ておらず、走査の途中で job の再登録が書いた記録を、その走査が処理しうる形だった。`written_at_epoch` が数で、走査を始めた時刻以下のときだけ処理するように直し、試験 [37b] を足した（`5d73519`）。書いた時刻が走査より後なら知らせず、記録を残し、次の走査が処理する。
- job の再登録の lib の注記と試験名から「印」を外した（`18ca1dd`・振る舞いは変えていない）。

## I1-4: selfcheck・take・register root（2026-12-08・`ba30dce`）

- `oe-selfcheck` に `vitals-freshness` を足した（上限 2700 秒・`OE_SELFCHECK_VITALS_MAX_AGE_SEC`）。新しい試験ファイル `tests/test_oe_selfcheck.sh`（17件）に置いた。
- `oe handoff take` の見張りの段は、「oe-vitals の最終走査は確かめられない」の代わりに `vitals-freshness` を出し、古ければ `launchctl print` の材料を並べる。成功で終わるすべての終了の経路（席の宣言が既に自分を指して早く終了する経路を含む）で `oe-vitals --install` を呼び、結果を「済んだこと」か「済んでいないこと」に入れる。job の再登録に失敗しても終了コードは変えない。`--install` を呼ぶ先は `OE_HANDOFF_VITALS` で差し替えられる（ほかの差し替え用の環境変数と同じ形）。`tests/test_handoff_take.sh` に [38]〜[43] を足した（143件から 169件）。
- `oe register root` は job を登録し直さず、job の状態・鮮度・自分の lease が見張りの対象かを標準エラーに出す。`tests/test_oe_register.sh` に [18] を足した（67件から 79件）。試験の中で、偽物の `launchctl` に渡したのが `print` だけで、plist が書かれていないことも見る。
- take と register root の出力を試験の外で写して読み、文の形を確かめた（job を登録し直した・何もしない・ガードに当たった・失敗の4つの場合）。

## I1-5: README と oe-vitals の注記（2026-12-08・`02ae7d8`）

- `bin/README.md` の oe-vitals の節に、`--all`・`--install`・`--probe` の使い方、`--all` が書く記録、job の置き方と、戻し方（緊急の回避）を書き、「owner が cron / launchd に登録する」配線の項を消した。take の「確かめられないこと」の oe-vitals の項と、`oe-selfcheck` の表と、環境変数の表を直した。
- `oe-vitals` の冒頭の注記の #671 の段落（統括ごとに job を1本ずつ）は、1人を見る走査の選び方として残し、#726 で1本の job に置き換えたことを書いた。

## GATE I1: 試験・shellcheck・本物の状態（2026-12-08）

- engine の試験を、bash 5.2.37 と bash 3.2.57 のどちらでも 60 ファイル回し、すべて通った。GATE I1-0 の件数と違うのは新しい場合だけである: `test_launchd_job.sh`（新しく 115件）・`test_oe_selfcheck.sh`（新しく 17件）・`test_oe_vitals.sh`（84件から 170件）・`test_handoff_take.sh`（143件から 169件）・`test_oe_register.sh`（67件から 79件）。`test_prompt_receipt.sh` の [8] は今回どちらの bash でも通った（GATE I1-3 の記録のとおり、この Mac の状態で変わる件）。
- 変えたスクリプトと足したスクリプトの `shellcheck` の警告は、engine のフォルダから回して、変更の前後ともに0件だった。
- 本物の状態を取り直し、GATE I1-0 の写しと同じだった（`~/Library/LaunchAgents` の plist の要約値・`launchctl print` の引数・見張りの記録の置き場のファイル名）。
- 偽物の `launchctl` の記録で、試験ファイル自身が記録の置き場を決めていない呼び出しは100件で、すべて `print gui/<uid>/com.stlwolf.oe-vitals`（`register root` と `take` の表示の読み出し）だった。書き換える呼び出しは無かった。
- 偽物を渡していない53の試験ファイルに、外から偽物と記録の置き場を渡して回した。`launchctl` を呼んだのは `test_oe_entry_identity.sh` の5件だけで、これは偽物を渡すファイル（`test_handoff_take.sh` など）を入口越しに回し直す試験である。偽物を渡していないファイルが、新しく足した `launchctl` の呼び出しに届く経路は無かった。
- `latest.json` を書く試験は、どれも `OE_EVENT_DIR` を一時ディレクトリにしている（`test_oe_vitals.sh` の `runall`・`test_launchd_job.sh`・`test_handoff_take.sh` の [40]〜[42]）。plist を書く試験は、どれも `HOME` を一時ディレクトリにしている。本物の見張りの記録の置き場には `cron.log` と `seen` のほかのファイルが無い。

## I1-6: マージの前の実物の確認（何も書かない・2026-12-08）

- worktree の `oe-vitals` を、`OE_VITALS_NOTIFY=0` で、本物の lease の記録に `--all` と `--all --write-latest` の2回当てた（`OE_EVENT_DIR` は既定のまま・`--install` は付けない）。どちらも終了コード0だった。
- 開いている統括7人が全員判定された。この Mac のほかのリポジトリの統括と、hub の名前の無い統括と、2人目の統括 pages を含む。pages は、いまの job では見張られていなかった統括である。判定は、健全5人・閾値を超えた統括（context）1人・death 1人だった。death の1人は、binding のプロセスが無いまま開いている lease で、移行のときは未通知の分として「見張りの job を登録し直した」の知らせに人数で載る分である。拍動が見つからない統括と、拍動が古い統括は0人だった。拍動が見つからない回が減ったかは、この1回では言えない（#735 で調べる）。
- `--write-latest` の回は、launchd から動いた走査ではないので `latest.json` を書かないと出し、書かなかった。
- 回す直前と直後に、見張りの記録の置き場のファイルの一覧と要約値を取った。ファイルは `cron.log` と `seen` の2つのままで、`seen` の要約値も `cron.log` の要約値も変わらなかった（あいだにいまの job は動いていない）。新しい名前のファイルは無かった。出力は本体のチェックアウトの `tmp/726-vitals-single-job/impl/i1-6/` にある（ほかのリポジトリの名前を含むので commit しない）。

## I2: decision と「人が手で打つ」手順の一覧（2026-12-08）

- I2-1（`02e970c`）: 新しい decision（`docs/decisions/2026-12-08-decision-726-vitals-single-job.md`）に、owner の方針と、plan の設計判断の決定を書いた。`related` の `supersedes` で #671 の decision を指した。#671 の decision は status を変えず、「決定」の8番と「帰結」の1行に置き換えを足した。README の1文（job の再登録の事前の確認で止まる場合）も、移行の手順と合わせて直した（`0166968`）。
- I2-2: engine の `bin/`・`lib/`・`launchd/`・`templates/`・`bin/README.md` と、engine を使う4つのスキルを、読むだけのサブエージェントに読ませて「人が手で打つ」手順を集めさせた。報告の主張のうち、表に載せた手順の書いてある場所を、元のファイルで grep して確かめた（oe-confirm のひな形・oe-undelivered の cron の例・oe-selfcheck と oe-hookfire の「人が打つまで動かない」・Codex の信頼・oe-recover の手順・oe-delegate の承認・oe-handoff の手で貼る1行・oe-send の手動の送り直し・oe-ack の注記）。表は #726 のコメント（https://github.com/stlwolf/ai-development-hub/issues/726#issuecomment-7515406873 ）に置き、PR の本文から指した。直す候補の起票の案は統括への報告に書く。

## GATE I2: 受入 A1〜A9（2026-12-08）

- 受入を1項目ずつ試験と照らした。A3（job の再登録）のうち「ロックを取ったあとに確かめ直す」と「記録が古いだけでは登録し直さない」の2つは、実装にあるのに試験が無かったので、`tests/test_launchd_job.sh` に [20]・[21] を足した（`00069aa`・115件から 125件）。[20] は、1回目の `launchctl print` の結果を返す前にほかの job の再登録を最後まで走らせる launchctl で、ロックの前の確認とロックのあいだに別の job の再登録が済んだ場合を組んだ。再確認を外した写しでは、job の再登録が2回起きて [20] が落ちた。
- A1: `test_oe_vitals.sh` の [27]〜[37b]（陽性対照は I1-3 の記録）。A2: 既存の試験が変更の前後で同じ件数（GATE I1）。A3: `test_launchd_job.sh` の [1]〜[21] と `test_handoff_take.sh` の [39]〜[43]・`test_oe_register.sh` の [18]。A4: `test_oe_selfcheck.sh`・`test_launchd_job.sh` の [19]・`test_handoff_take.sh` の [38]・`test_oe_vitals.sh` の [37]・[38]。A5: `test_oe_vitals.sh` の [33]・[37]・[38]・[39]。A6: GATE I1-3・GATE I1・I1-6 と `test_oe_vitals.sh` の [40]。A7: I2-1。A8: I2-2。A9: GATE I1 と、足した試験のファイルの `shellcheck`。

## I3: 実装SO（強・2レーン・2026-12-08）

- この節は、実装SO の3回目の指摘を直して commit したあとに書いた。1回目と2回目は、そのときに書いたレビューのログ（本体のチェックアウトの `tmp/726-vitals-single-job/peer-review/review-log-impl.md`）から書き起こした。生の出力は同じフォルダの `so-impl-1/` から `so-impl-4/` にある。
- レーンは Codex と Claude の2つで、4回とも両方が返った（Codex の `tool_status` は4回とも `not_observed`）。依頼文には、設計SO で確かめていない2点（前の job を外したあとに `reinstall-pending.json` を書けなかったときの扱い、未通知の分を lease_id・generation・binding の組で記録すること）を名指しで入れた。

### 1回目: 2レーンとも refuted

- 名指しの2点のうち、組で記録することは2レーンとも問題なしとした。書けなかったときの扱いは、前回の `reinstall-pending.json` が残っていると古い識別子で知らせうる不具合があり、2レーンとも挙げた。
- 2レーンとも、ガードを実行して確かめたうえで、相対パスと symlink の `OE_LAUNCHCTL` が試験の形のガードを通り、本物の launchd に届きうることを挙げた。本物に届く経路だったので、peer-ai-review の「合意のあとに直す」を待たずに直した（レビューのログに開示した）。
- ほかに採ったもの: 知らせのあと seen に書く前に `reinstall-pending.json` を消していた、`bootout` のあと `print` を読めないと外れていても戻さない、`.bak` を戻せたかを見ずに戻す `bootstrap` を呼ぶ、置き場がディレクトリだと書けたように見える、手で打った `--write-latest` が `blind` の時計を進める、書く側から読む側まで通す試験が無い。
- 採らなかったもの: 時間帯（TZ）の違う端末から見ると生きている binding を death と判定しうる点（Codex）。開始時刻の文字列比較は master の見張りにもあり、#726 が持ち込んだものではないので、follow-up の起票案にした（統括への報告に書く）。未通知の分の人数が多めに出うる・残っている古い `.bak` に戻す・job が無い環境で `oe-selfcheck` が rc 2・偽物の「既にある」の終了コード（Claude の nit）は、意図した形か既存の約束なので採らなかった。

### 2回目: Codex は refuted、Claude は not-refuted

- Codex は、1回目の修正が新しい問題を生んだとして3点を挙げた。どれもコードで経路を確かめて採った。
  - 時間帯の件は、修正の形で新しく悪くなっていた。未通知の分を全部 seen に入れると、生きていた binding がのちに本当に落ちたときの知らせを止める。未通知の分の人数と seen に入れるキーを、その走査も death と判定したものだけにした。
  - `mkdir` のロックの古い引き取りを2人が同時に行うと、両方がロックを持ちうる。`/usr/bin/lockf` のロックにした。
  - `.bak` が無いと、外れたかを確かめられないまま新しい plist をロードしていた。
- Claude の should-fix（前回の `reinstall-pending.json` を消せないときは job に触れる前に止める）と nit（実体の無いパスがガードを通る・相対 symlink の `..`・`-x` を付けない shellcheck の SC2034 の2件）も採った。2回目の報告に「shellcheck の警告は0件」と書いたのは、`-x` を付けた回し方だけの結果で、誤りだった。
- ロックの方式と、承認した手順の細部の読み替えを、plan の「ゲート3 のあとの変更」節に補正 H2 として申告した。

### 3回目: Codex は refuted、Claude は not-refuted

- Codex は3つの must-fix と2つの should-fix を挙げ、すべて採った。どれも、失敗が重なったときの経路である。
  - `lockf` にコマンドを渡す形では、`lockf` だけが落ちると本体が動いたままロックが外れる。手元で `lockf` を kill すると、子が動いたまま別のプロセスがロックを取れた。本体の bash 自身がロックのファイルを開いて持つ形にした。
  - `.bak` が無く、外れたかを確かめられないときに何もロードしないと、外れていた場合に見張りの job が無いまま終わる。新しい job をロードし、読み込めなければ手元の plist を消さない形にした。
  - 知らせ済みの `reinstall-pending.json` が消せずに残ると、未通知の分の振り分けが、のちに本当に落ちた binding の知らせを止める。seen に知らせ済みとあれば未通知の分に使わない形にした。
  - 呼んだ側が `errexit` を export していると、子の bash が結果の行を出さずに終わる（`env SHELLOPTS=…` で再現した）。`_oe_lj_phys` が `..` を論理のパスでたどる（論理では一時ディレクトリの偽物のコピー、物理では本物を指す形を試験で作れた）。
- Claude は not-refuted で、nit として「export していない差し替え用の環境変数は子に届かない」を挙げた。重さを上げて扱った。呼んだ側のガードは偽物を見て通る一方、子は本物の `/bin/launchctl` を呼びうるためである。値を明示して渡し、本体でもガードを通し直す形にした。
- 3回目の修正を1つずつ戻すと、対応する試験が落ちた（8か所）。本物の launchd に届きうる戻し方（本体のガードと値の明示を同時に外す）はしていない。前後で本物の状態の写しを取って比べたつもりだったが、写しの代わりにエラー文が入っていて、比べられていなかった（「本物の状態の写しが I3 から取れていなかった（2026-12-09・完了前の照合）」の節）。commit は `a3991e8`・`e8347a3`・`c55b5d5`。
- 3回で合意に届かなかった。3回目の指摘はすべて採ったので方向の違いは残っておらず、残っているのは直した形をまだ誰も見ていないことである。peer-ai-review の目安の3回を1回超えて、4回目を回す。4回目でも Codex が refuted なら、残った差異を統括に渡す。

### 4回目（目安を1回超えた確認の回）: Codex は refuted、Claude は not-refuted

- 3回目の修正を commit して push した版（`c55b5d5`）に当てた。この版で、engine の60の試験ファイルが bash 5.2.37 と bash 3.2.57 の両方で通った。試験の前後の本物の状態の比較は、写しが取れておらず効いていなかった（「本物の状態の写しが I3 から取れていなかった（2026-12-09・完了前の照合）」の節）。
- 2レーンとも、3回目の指摘は閉じたと見た。Codex は、`.bak` が無いときの修正が新しい問題を生んだとして1件の must-fix と1件の should-fix を挙げた。どちらもコードで経路を確かめて採った。
  - 前の job を外せたか分からないまま `reinstall-pending.json` を書くと、まだ動いている前の job（同じ label・launchd から動く）の走査がそれを処理し、失敗した job の再登録を「job を登録し直した」と知らせうる。この分岐では `reinstall-pending.json` を書かない。設計SO の4回目の「書けなかったら知らせなしでロードする」と同じ扱いにした。
  - `.bak` を `cp -p` でじかに戻すと、写す途中の失敗で plist が壊れうる。一時ファイルに写して中身が同じと確かめてから置き換える。結果の文も、ロードできたかによらず正しい言い方にした。
- Codex に、経路が起きる条件と owner が気づける手段も書くよう頼んだ。Codex は、この経路は `.bak` が無い・job の再登録の記録が無い・`bootout` が前の job を残す・`print` が続けて読めない、が重なったときで、owner は rc 1 と結果の行で気づけると書いた。
- 修正を1つずつ戻すと、対応する試験が落ちることを確かめた（下の commit の記録）。
- 実装SO はここで止める。4回とも Codex は、前の回の指摘は閉じたと見たうえで、前の回より狭い「失敗が重なったときの経路」を新しく挙げた。Claude は2回目から not-refuted だった。4回目の2件の修正は SO で確かめていない。止めてよいかを統括に問い、答えをこの節に書く。
- 統括は、plan の補正 H1 と H2 を補正の級として受け付けた（有効な版は `d6f54d7`）。実装SO を4回で止めて先へ進むかは、step の要件を弱める変更に当たるとして、owner の再承認の問いにした。答えが届くまで I3 の先へ進まずに待つ。
- owner は「止めて Copilot のレビューへ進む」と答えた（判断ボードの Q186・2026-12-09・推奨どおり）。実装SO は4回で止めた。plan に変更 H3（owner の再承認つき）として書いた。

### 実装SO の採否（4回分）

| 回 | 指摘 | 出した側 | 採否 | 直した commit |
|----|------|---------|------|---------------|
| 1 | 相対パスと symlink の `OE_LAUNCHCTL` が試験の形のガードを通り、本物の launchd に届きうる | 両方 | 採った | `a3991e8` |
| 1 | 前回の `reinstall-pending.json` が残ると古い識別子で知らせうる・置き場がディレクトリだと書けたように見える | 両方・Codex | 採った | `a3991e8` |
| 1 | 知らせのあと seen に書く前に `reinstall-pending.json` を消す | 両方 | 採った | `e8347a3` |
| 1 | `bootout` のあと `print` を読めないと、外れていても戻さない・`.bak` を戻せたかを見ずに戻す `bootstrap` を呼ぶ | Codex | 採った | `a3991e8` |
| 1 | 手で打った `--write-latest` が `blind` の時計を進める | 両方 | 採った | `e8347a3` |
| 1 | 書く側から読む側まで通す試験が無い | 両方 | 採った（試験 [27]） | `a3991e8` |
| 1 | 時間帯の違う端末から見ると、生きている binding を death と判定しうる | Codex | 採らない（master の見張りにもある仕組み・follow-up の起票案） | ― |
| 1 | 未通知の分の人数が多めに出うる・残っている古い `.bak` に戻す・job が無いと `oe-selfcheck` が rc 2・偽物の「既にある」の終了コード | Claude | 採らない（意図した形か既存の約束） | ― |
| 2 | 未通知の分を全部 seen に入れると、生きていた binding ののちの death を止める | Codex | 採った | `e8347a3` |
| 2 | `mkdir` のロックの古い引き取りを2人が同時に行うと両方が持ちうる | Codex・Claude | 採った（`lockf`） | `a3991e8` |
| 2 | `.bak` が無いと、外れたかを確かめられないまま新しい plist をロードする | Codex | 採った（3回目でさらに直した） | `a3991e8` |
| 2 | 前回の `reinstall-pending.json` を消せないときは job に触れる前に止める | Claude | 採った | `a3991e8` |
| 2 | 実体の無いパスがガードを通る・相対 symlink の `..`・`-x` なしの SC2034 | Claude・Codex | 採った | `a3991e8`・`e8347a3` |
| 3 | `lockf` だけが落ちると本体が動いたままロックが外れる | Codex | 採った（本体の bash がロックを持つ） | `a3991e8` |
| 3 | `.bak` が無く外れたか分からないと、見張りの job が無いまま終わる | Codex | 採った | `a3991e8` |
| 3 | 知らせ済みの `reinstall-pending.json` が残ると、のちの death を止める | Codex | 採った | `e8347a3` |
| 3 | export された `errexit` で子の bash が途中で終わる・`..` を論理のパスでたどる | Codex | 採った | `a3991e8` |
| 3 | export していない差し替え用の環境変数が子に届かない | Claude（nit） | 重さを上げて採った（値を明示して渡し、本体でガードを通し直す） | `a3991e8` |
| 4 | 外せたか分からないまま書いた `reinstall-pending.json` を、前の job の走査が処理しうる | Codex | 採った | `a73022a` |
| 4 | `.bak` をじかに写すと途中の失敗で plist が壊れうる・結果の文が実態と食い違う | Codex | 採った | `a73022a` |
| 4 | fd 9 の書き込みに失敗したときの rc 73 の出し方・`.bak` が無いときの結果の行が目立たない | Claude（nit） | 採らない（結果の行で気づける・条件が狭い） | ― |

## I3 の続き: PR を ready にし、Copilot のレビューを1回受けた（2026-12-09）

- PR #729 の本文を、実装SO の修正と plan の H2・H3 に合わせて書き直し、ready にした。Copilot は ready にしても自動では付かなかったので、`gh pr edit 729 --add-reviewer @copilot` で1回依頼した。
- Copilot の指摘は1件だった。`_oe_lj_phys` が、まだ無いディレクトリの部分をそのまま足していたので、`<試験用の HOME>/missing/../../outside/state` のような置き場が HOME の下に見えて試験の形のガードを通り、`mkdir` とロックのファイルの作成が HOME の外で起きる。修正を戻すと、偽物の `launchctl` が呼ばれ、一時ディレクトリの中の HOME の外に置き場が作られることを確かめた。まだ無い部分に `.` か `..` があればガードで止める形にした（`adfeaaa`）。実装SO の4回はこの経路を挙げていなかった。
- スレッドに、変更と commit を書いて返信した。再レビューは依頼していない。

## GATE I3（2026-12-09）

- 実装SO の採否は「実装SO の採否（4回分）」の表にある。Copilot の未返信のスレッドは0件である（返信のあとに数え直した）。
- `adfeaaa` で、job の再登録を呼ぶ5つの試験ファイル（`test_launchd_job.sh` 214件・`test_oe_vitals.sh` 184件・`test_handoff_take.sh` 169件・`test_oe_register.sh` 79件・`test_oe_selfcheck.sh` 17件）が通った。engine の全試験を bash 5 と bash 3.2 で回し直した結果は、閉じる節の前に書く。

## 全試験の回し直し（2026-12-09・Copilot の修正のあと）

- engine の試験 60 ファイルを、bash 5.2.37 と bash 3.2.57 で回した。版は `203f5d9` で、コードは Copilot の修正の `adfeaaa` と同じである（あいだの commit は文書だけ）。job の再登録を呼ぶ5つの試験ファイルの件数は GATE I3 の節と同じだった。
- 両方の bash で、59 ファイルが通り、`test_prompt_receipt.sh` の [8] の1件（「ok を名乗った検査は 0 件」が 1 件）だけが落ちた。GATE I1-0 で変更の前から落ちていた件で、GATE I1 と `6ffdd05` の回では通っていた。同じ呼び方の `oe-selfcheck` を手で2回打つと、ok を名乗ったのは2回とも `screen-marker` だった。この検査は手元の tmux のペインの画面を読むので、開いているペインの状態で結果が変わる。この PR で足した `vitals-freshness` は `indeterminate` を返した。
- 回す前後で本物の状態の写しを取り、同じだったと書いたが、写しが取れておらず効いていなかった（次の節）。

## 本物の状態の写しが I3 から取れていなかった（2026-12-09・完了前の照合）

- 統括の完了前の照合で見つかった。I3 から I4 までの試験の回と、修正を戻す確かめの前後で取った本物の状態の写しは、どれも中身が写しでなく、写しを取るスクリプトのエラー文（`行 26: : No such file or directory`・146バイト）だった。前後とも同じエラー文なので、比べると「同じ」になり続けた。
- 原因: 写しを取るスクリプト（本体のチェックアウトの `tmp/726-vitals-single-job/impl/snapshot-real.sh`）は、出力先のファイルを引数で受け取り、中で `> "$out"` に書く。GATE I1-0・GATE I1-3・GATE I1 では引数を渡していたが、I3 からは引数を付けずに標準出力をファイルへ向ける形（`bash snapshot-real.sh > <ファイル> 2>&1`）で呼んだ。出力先が空なので `> ""` が失敗して中身の処理は動かず、エラー文だけが向けた先のファイルに入った。会話の記録で呼び方を数えると、引数を付けなかったのは I3 の全試験の3回（最後の回が `c55b5d5`）、実装SO の3回目と4回目の修正を戻す確かめ、`6ffdd05` と `203f5d9` の全試験で、どれも前後とも146バイトのエラー文だった。Copilot の修正を戻す確かめでは写しを取っていなかった。
- 効いていた比較: GATE I1-0（基準と、何もしないで取った2回目）・GATE I1-3・GATE I1 の写しは引数を付けて取っていて、どれも基準と同じ1010バイトだった。
- 取り直した: 2026-12-09 に引数を付けて取り直し、期待した5つの節（plist の要約値・2つの job の `program` と `arguments`・記録の置き場のファイル名・LaunchAgents の名前）があることを確かめてから比べた。GATE I1-0 の基準と同じだった。統括と照合役が取り直した写しも同じだった。終わりの時点で本物は変わっていない。I3 から I4 までのあいだに一時的に変わって戻った場合は、この比較では分からない。ただし、試験はどれも偽物の `launchctl` と一時ディレクトリの `HOME` で動き、job の再登録の本体は子の環境でガードを通し直すので、本物に届く経路は試験の側のガードで閉じてある（I3 の実装SO の節）。
- スクリプトは、出力先が無ければ使い方を出して終了コード2で止まるように直した（tmp/ の道具で commit しない）。
- 同じ誤りが、報告と knowledge item の文にも入っていた。brief に注入された `01KZKBS28N0D8JF7DKYF9MW56C` と `01M00KCCHNMFPHP5HAGX2DZ1MK` に `203f5d9` で足した観測（まだマージしていない）と、収穫した `01M9B4VDJJR45QXEBPFCSC5G6R` の本文を、事実に合わせて直した。`01M00KCCHNMFPHP5HAGX2DZ1MK` の教訓（期待した色が、期待した理由で出たかを見る）は、ゲートの「同じ」を、写しの中身を見ずに読んだこの件にそのまま当たるので、観測を `externally_verified`（統括の照合が、予測した失敗の形を見つけた）に直した。

## I4 のあと: 配るスキル doc-flow-guardrail の1文をこの PR で直した（2026-12-09・Q188）

- 統括が、配るスキル `doc-flow-guardrail` の1文をこの PR に足すかを、承認のあとの変更として owner の再承認の問い（判断ボードの Q188）にした。owner は「PR #729 に1文の修正を足す」と答えた（推奨どおり）。
- `canonical/skills/doc-flow-guardrail/SKILL.md` の「同じリポジトリに統括がもういるとき（2人目以降）」の段落の、見張りの job は統括ごとに1本で登録は owner の手元、という文を、「見張りの `oe-vitals` は1本の job が開いている統括の lease を全員見るので、統括を足しても job は足さない（#726）」に直した。報告に書いた案の文のままである。
- plan の「ゲート3 のあとの変更」節に変更 H4 として申告した。配るスキルとほかの配る文書を grep し、統括ごとの job を書いた文は、この段落のほかに無かった（`bin/README.md` の #671 の項目は、#726 で1本になったことを書いてある）。sync はしていない。Copilot への再依頼もしていない。

## マージの前: PR が持ち込んだ独自の和語を直した（2026-12-09・owner の承認）

- owner が、変な和語や直訳の語が入っていないかを確かめ、統括が PR #729 の足した行を数えて、master の engine に無い語をこの PR が持ち込んでいたことを見つけた。owner が直す語と直したあとの語を承認し、統括が書面で頼んだ。
- この PR が足した行だけを、語の対応表で置き換えた。「置き直し」は「job の再登録（登録し直す）」にした（いったん「再インストール」にしたが、owner の指摘で、アプリ全体を入れ直す意味に読めるため、master の engine が前から使う「job の登録」に合わせた）。「読み込ませる」は「ロードする」、「積み残し」は「未通知の分」、「受け持つ」は「処理する」、「守り」は「ガード」にし、名詞にして「の」で受けた他動詞（「先の確かめ」など）と比喩の語（「穴」「差し替えの口」「engine の根」「本当の家のディレクトリ」「出口」）もふつうの言い方にした。master から前にある行は触っていない。識別子と動きは変えていない。SO の出力を引用した2行（「P2: ゼロベースの代替探索」の節の、Codex と Cursor の理由）は変えていない。
- 表に無い語で、master の engine に前からあるもの（「床」「外す」「引き取り」）は触っていない。「job を置く」の「置く」は、迷う語として報告に挙げた。「見張り」「走査」「拍動」「席の宣言」「知らせ」は #564 に回すので触っていない。
- 足した行に残った表の語は、引用として残した2行の「置き直し」1件だけだった。置き換えのあと、5つの試験ファイルは前と同じ件数（214・184・169・79・17）で通り、`shellcheck -x` は変えたスクリプトで0件だった。plan の「ゲート3 のあとの変更」節に補正 H5 として申告した。

## Closure（2026-12-09）

tier: heavy（意図して起動した設計SO と実装SO・途中の方針転回・棄却した選択肢がある）。

### closure gate

- Context / なぜ: 冒頭の「なぜこの作業が始まったか」の段落が自己完結している（`本文: なぜこの作業が始まったか`）。
- 次の消費者: マージのあとに移行（`oe vitals --install` を1回打ち、最初の走査の「見張りの job を登録し直した」の知らせを確かめる）を行う統括と、拍動が見つからない回の残りを調べる #735 の担当。#735 の担当は「P1: いまの見張りについて確かめたこと」の節と I1-6 の判定の内訳を出発点に使う。
- follow-up routing:
  - 拍動が見つからない回のうち、時刻の修正のあとも残る分の原因 → #735（統括が起票済み）。
  - 時間帯（TZ）の違う端末から見ると、生きている binding を death と判定しうる（lease の開始時刻が地方時の文字列）→ 起票の案を統括への報告に書く（`本文: 1回目: 2レーンとも refuted`）。
  - `lib/lease.sh` の引き取りにも、`mkdir` のロックの古い引き取りと同じ形の隙間があるかもしれない → 起票の案を統括への報告に書く（`本文: 2回目: Codex は refuted、Claude は not-refuted`）。`本文なし: 2回目の Codex の指摘を見て気づいたもので、lease.sh は調べておらず本文に書いていなかった`
  - 強 SO で、1つのレーンが回ごとに前より狭い経路を挙げ続けるときの止め方（設計SO と実装SO の両方で4回で止め、owner が判断した）→ peer-ai-review のスキルの話で、このブランチの変更と関係ない仕組みなので、起票の案を統括への報告に書く（`本文: 実装SO の採否（4回分）`）。
  - engine の「人が手で打つ」手順の一覧から直す候補 → 統括が起票する（`本文: I2: decision と「人が手で打つ」手順の一覧（2026-12-08）`）。
  - マージのあとの移行 → 統括が行う（plan の DJ-7・decision の9番）。
  - plan の段で挙げた follow-up の候補（`本文: P3: plan を draft PR に載せ、問いを送って止まる（2026-12-07）`）の行き先は次のとおり。拍動が見つからない残りは #735。`oe-confirm` のひな形の古い `launchctl load` は「人が手で打つ」の表に載せた。いまの `oe_hs_watchdogs` が本物の `launchctl list` を読む件は、次の項目（手元の Mac の状態で結果が変わる試験）にまとめた。残りの4件（起動の仕組みと statusLine が閾値や終了の時点で知らせる形・別の常駐か statusLine が見張りの鮮度を読む形・記録が古いときの `launchctl kickstart`・`wez notify` が TTY に書けないときの `send-text` の経路）と `cron.log` が大きくなり続ける件は、起票の案として統括への報告に書く。
  - 試験の結果が手元の Mac の状態で変わる → 起票の案を統括への報告に書く。`test_prompt_receipt.sh` の [8] は変更の前から回ごとに通ったり落ちたりし、原因は手元の tmux の画面を読む `screen-marker` の検査である（`本文: 全試験の回し直し（2026-12-09・Copilot の修正のあと）`）。`oe_hs_watchdogs` は本物の `launchctl list` を読む（`本文: 3回目: Codex は refuted、Claude と Cursor は survived`）。
  - 配るスキル `doc-flow-guardrail` の「統括が複数いるとき」の段落に、統括ごとに job を1本ずつ動かし登録は owner の手元、という文が残っていて、マージのあとは誤りになる → この PR で直した（plan の変更 H4・owner の再承認は Q188・`本文: I4 のあと: 配るスキル doc-flow-guardrail の1文をこの PR で直した（2026-12-09・Q188）`）。
  - #671 の plan の DJ-12 と移行の手順（2人目の job を owner が足す・やめるときに外す）→ 追わない。実行を終えた計画の記録で、いまの判断の正本は decision にあり、#671 の decision の8番と帰結には置き換えを書いてある（`本文: I2: decision と「人が手で打つ」手順の一覧（2026-12-08）`）。人が読んで従う手順は上の `doc-flow-guardrail` の段落なので、そちらを直す。`本文なし: 閉じる節の外部チェックの指摘で検討した`
  - `.bak` が無く、新しい job をロードできず、そのとき前の job がロードされている（`print` が0）分岐は試験していない → 追わない。偽物の launchctl でこの状態を作れず、同じ形の「確かめられない」分岐は試験 [23] の後半で通っているため。`本文なし: 実装の途中で気づき、本文に書いていなかった`
- 昇格の判定（frontmatter の `promotion` に1件ずつ置いた。理由は次のとおり）:
  - 統括の列挙の正本を lease の記録にする → required。decision の2番に入れた（`本文: lease の記録から統括を列挙できる`）。
  - 「知らせが届いた」を WezTerm のログの `ai_notify:` 行で確かめる → required。decision の7番と plan の DJ-5 に入れた（`本文: launchd からの知らせが WezTerm まで届いている証拠がある`）。
  - launchctl は HOME を差し替えても本物の launchd を書き換える → not-required。既存の knowledge item `01KZKBS28N0D8JF7DKYF9MW56C` と同旨なので、新しい item にせず観測を書き戻した（`本文: P2: plan の初版を書いた（2026-12-07）`）。
  - 「試験はどれも HOME を差し替えている」は grep で確かめてから前提にする → not-required。Evidence First と evidence-verification の決まりに同旨が着地している（`本文: 1回目: 3レーンとも refuted`）。
  - 本物の状態の前後比較は、常駐が書くものを除いて組む → required。knowledge item `01M9B4VDJJR45QXEBPFCSC5G6R` に収穫した（`本文: 2回目: Codex は refuted、Claude と Cursor は survived`）。
  - 親でガードを通して子に操作させる形では、子でガードを通し直し、値を明示して渡す → required。knowledge item `01M9B4VDJ6372V6JBKQ17M7Z3K` に収穫した（`本文: 3回目: Codex は refuted、Claude は not-refuted`）。
  - job の再登録のロックを、本体の bash が `lockf` で持つ形にする → not-required。どの形でロックが外れるかは実物で確かめれば決まる技術の選択で、理由は plan の H2・README・コードの注記にある（`本文: 2回目: Codex は refuted、Claude は not-refuted`）。
  - 実装SO を4回で止めて先へ進む → not-required。この PR の判断は plan の H3 と判断ボードの Q186 に記録した。止め方を一般化するかは follow-up に回した（`本文: 実装SO の採否（4回分）`）。
  - 時間帯（TZ）の違いによる誤判定をこの PR で直さない → not-required。master にもある仕組みで、直すかは follow-up の起票の案で決める（`本文: 1回目: 2レーンとも refuted`）。
- status: stable（達成）。plan も stable にした。decision は I2 で stable にしてある。
- evidence anchor: 生の SO の出力とレビューのログは、本体のチェックアウトの `tmp/726-vitals-single-job/peer-review/` にあり、揮発する。結論と採否は本文の「設計SO」と「実装SO」の節、採否の表、plan の H2・H3 に転記してある。GATE I1-0 で比べた本物の状態の基準の値は次のとおり（`本文: GATE I1-0: 試験を回す前の本物の状態と件数（2026-12-08）`）。`本文なし: 写しのファイルが tmp/ にしか無かったので転記した`
  - `com.stlwolf.oe-vitals.plist` の sha256 は `f137b76045e489e71449966f781d4634730209fda8e94466125e8844016f0fce`、`com.stlwolf.oe-confirm.plist` は `a990ea19d4aca39e012483ea1240451281e88399c66d6e1fa2da91b7c1916be0`。
  - `oe-vitals` の job の `program` は `<本体のチェックアウト>/projects/orchestration-engine/bin/oe-vitals` で、`arguments` はそのパスだけ（引数なし）。
  - `oe-confirm` の job の `program` は `<本体のチェックアウト>/projects/orchestration-engine/bin/oe-confirm` で、`arguments` はそのパスと `--notify --write-latest --reports <本体のチェックアウト>/.oe`。
  - 見張りの記録の置き場のファイルは `cron.log` と `seen` の2つ。
- SO 証跡: 閉じる節の外部チェックを `so-compare` の Codex のレーンで1回当てた（`gpt-6.2-sol`・`tool_status=not_observed`・出力は本体のチェックアウトの `tmp/726-vitals-single-job/peer-review/so-closure/` で揮発する）。判定は needs-fix の4点で、全部を本文の行と照らして採った。失敗の項目に本文への参照が足りない（「事実・失敗」に7項目を足した）、plan の段の follow-up の候補と、Copilot の修正のあとの全試験の結果が無い（follow-up routing と「全試験の回し直し」の節）、GATE I1-0 の基準の値が tmp/ にしか無い（evidence anchor に転記）、#726 の decision の5番と README が `.bak` の無い場合を書いていない・plan に Copilot の修正が無い・#671 の plan に古い手順が残る（前の2つは直し、#671 の plan は追わない）。#671 の plan を確かめる途中で、配るスキル `doc-flow-guardrail` の同じ古い手順を見つけた（follow-up routing）。
- 観測の書き戻し: brief に注入された3件（`01KZKBS28N0D8JF7DKYF9MW56C`・`01KZVHE0KJ12W3NG6A4R0WSWS4`・`01M00KCCHNMFPHP5HAGX2DZ1MK`）に、ref `#726` で1件ずつ足した。前の2件は `followed`、`01M00KCCHNMFPHP5HAGX2DZ1MK` は `externally_verified` で、それぞれの根拠は観測の note にある（`本文: 本物の状態の写しが I3 から取れていなかった（2026-12-09・完了前の照合）`）。
- 認識合わせの抜け: 1件ある。人が手で job を足す工程をなくすなら、その工程を説明している配るスキル（`doc-flow-guardrail`）の文も直す必要があったが、着手時の認識合わせと plan の範囲に無かった。その文はこの PR で直した（plan の変更 H4）。issue-intake の固定の問い（仕組みを変えるとき、その仕組みを説明している配るスキルの文も範囲に入れるか）に足す案も統括への報告に書く。実装SO と Copilot が挙げたものは、決めた要件を満たす実装の細部だった。`本文なし: 閉じる節の外部チェックのあとに見つけた`

### 事実・失敗

- 2回目の報告で「shellcheck の警告は0件」と書いたが、`-x` を付けた回し方だけの結果だった（`本文: 2回目: Codex は refuted、Claude は not-refuted`）。
- 統括に送った「全試験が bash 5 と 3.2 で通った」は、送った版（`d6f54d7`）より前の `c55b5d5` の結果で、あいだの `a73022a` のコードの修正（実装SO の4回目の修正）を含んでいなかった。送ったあとに回し直して、`6ffdd05`（コードは `d6f54d7` と同じ）でも通ることを確かめた。`本文なし: 統括とのやりとりの中で起き、本文に書いていなかった`
- 実装SO の1回目の must-fix（試験の形のガードの抜け道）は本物に届く経路だったので、peer-ai-review の「合意のあとに直す」を待たずに直した（`本文: 1回目: 2レーンとも refuted`）。
- 通し試験 [27] で、`XPC_SERVICE_NAME` を prefix の代入で渡すと子に届かず、別の理由で落ちた。`env` で渡す既存の形に合わせた。`本文なし: I3 の修正の途中で起き、本文に書いていなかった`
- 実装SO の4回は、まだ無いディレクトリの後ろの `..` の経路を挙げず、Copilot が挙げた（`本文: I3 の続き: PR を ready にし、Copilot のレビューを1回受けた（2026-12-09）`）。
- 初版の推奨は、確定の前のゼロベースの代替探索で2レーンとも反証された（`本文: P2: ゼロベースの代替探索（2026-12-07・確定の前）`）。
- 設計SO は4回とも Codex が反証し、全レーンの合意を待たずに4回で止めた。初版の「engine の試験はどれも `HOME` を差し替えている」は、grep で確かめずに置いた誤りだった（`本文: P2: 設計SO の結論（2026-12-07）`・`本文: 3回目: Codex は refuted、Claude と Cursor は survived`・`本文: 4回目（確認の回）: Codex は refuted、Claude と Cursor は survived`）。
- `plutil -extract … raw` が値のあとに改行を付けるので、置いた直後の確認が必ず「確かめられない」になっていた。試験が見つけた（`本文: I1-1 から I1-3: 偽物の launchctl・job の再登録の lib・全員を見る走査（2026-12-08）`）。
- I1-3 の実装は、plan の DJ-5 が決めた「走査を始めた時刻より前に書かれた `reinstall-pending.json` だけを処理する」条件を見ていなかった（`本文: 直したこと: 走査を始めたあとに書かれた reinstall-pending.json（2026-12-08）`）。
- 受入 A3 のうち2つ（ロックを取ったあとの再確認・記録が古いだけでは job を登録し直さない）は、実装にあるのに試験が無かった（`本文: GATE I2: 受入 A1〜A9（2026-12-08）`）。
- `test_prompt_receipt.sh` の [8] は、変更の前から、回ごとに通ったり落ちたりする。ok を名乗るのは、手元の tmux の画面を読む `screen-marker` だった（`本文: GATE I1-0: 試験を回す前の本物の状態と件数（2026-12-08）`・`本文: 全試験の回し直し（2026-12-09・Copilot の修正のあと）`）。
- I3 から I4 までの、試験と修正を戻す確かめの前後の本物の状態の比較は、写しを取るスクリプトに出力先を渡し忘れてエラー文どうしを比べており、効いていなかった。統括の完了前の照合で見つかった。取り直した写しは基準と同じだった（`本文: 本物の状態の写しが I3 から取れていなかった（2026-12-09・完了前の照合）`）。
- この PR が持ち込んだ独自の和語（「置き直し」「読み込ませる」「積み残し」「受け持つ」「守り」など）を、統括も子も完了の前に見ていなかった。owner が確かめて見つかり、マージの前に直した（`本文: マージの前: PR が持ち込んだ独自の和語を直した（2026-12-09・owner の承認）`）。
- 実装SO の4回目の2件の修正は、SO で確かめ直していない（`本文: 4回目（目安を1回超えた確認の回）: Codex は refuted、Claude は not-refuted`）。

### 決定と根拠

- 実装SO を4回で止めた。Codex は回ごとに前の回の指摘は閉じたと見たうえで、前より狭い経路を挙げ、Claude は2回目から not-refuted だった。owner が Q186 で止めると決め、plan の H3 にした（`本文: 実装SO の採否（4回分）`）。

### 原則

- 親でガードを通して子に操作させる形では、操作する側でガードを通し直す（knowledge item `01M9B4VDJ6372V6JBKQ17M7Z3K`・`本文: 3回目: Codex は refuted、Claude は not-refuted`）。
- 本物の前後比較は、何もしないで2回写しを取って同じになるものだけをゲートに入れる。比べる前に、写しに期待した節があることを確かめる（knowledge item `01M9B4VDJJR45QXEBPFCSC5G6R`・`本文: 2回目: Codex は refuted、Claude と Cursor は survived`・`本文: 本物の状態の写しが I3 から取れていなかった（2026-12-09・完了前の照合）`）。
- ガードは「パスの文字列」でなく「実行されたときに何が起きるか」で書く。相対パス・symlink・途中の `..`・まだ無い部分の `..` は、どれも文字列では HOME の下や偽物に見えて、実行すると別の場所に届いた（`本文: I3 の続き: PR を ready にし、Copilot のレビューを1回受けた（2026-12-09）`）。

### 蒸留シグナル

- decision: 列挙の正本と、知らせが届いたことの確認方（decision に入れた）。
- knowledge store: 上の2件を収穫した。
- skill: peer-ai-review の止め方は起票の案にした（このブランチでは変えない）。
- rule: なし。
