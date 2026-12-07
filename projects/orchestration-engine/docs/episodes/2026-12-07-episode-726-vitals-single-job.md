---
id: "01M98AMRAHGM9VQFV24BG0WJCK"
title: "#726 統括の見張りを1本の job で全員見る形にし、人が手で job を足す工程をなくす"
date: 2026-12-07
type: episode
status: draft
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

- 見張りの job は `com.stlwolf.oe-vitals` の1本で、`launchctl list` に読み込まれている。中身は、master の作業コピーの `bin/oe-vitals` を直接指し、`OE_BOARD_FILE` に名前の無い統括の席の宣言を渡し、15分ごとに動く。`PATH` に `~/bin` を含む。`OE_LEASE_DIR` と `OE_HEARTBEAT_DIR` は渡しておらず、`HOME` から既定の置き場を決めている（launchd が job に `HOME` を渡していることは、job が拍動を読めている記録から分かる）。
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

昇格の印: 「知らせが届いた」の確かめ方は WezTerm のログの `ai_notify:` 行で取れる（終了コードより一段先）— plan の確かめ方に使う。knowledge の候補にもなる

### いまの job でも、lease の経路で拍動が見つからない回がある

- ログの約1.5万行のうち 1493 行が「統括の lease … の heartbeat が見つかりません（プロセス=alive）→ 検知なし」だった。その回は文脈の使用量を判定していない。同じ時間帯のほかの回は同じ統括の拍動を見つけて「健全」と出しており、交互に出る。
- 手元で job と同じ環境（`env -i` で `HOME` と `PATH` だけ）で `OE_VITALS_NOTIFY=0` を付けて1回動かすと、lease の経路で拍動を見つけて「健全」と出た。見つからない回の原因は確かめていない。推測は、`oe_hb_pane_for` が「いちばん新しい候補が同じ時刻で別のペインに分かれた」（rc 3）を返す回があることである［speculation］。
- 新しい作りは、全員を lease の経路で判定するので、この穴の影響が全員に広がる。この issue では直さず、見つからなかった回を統括ごとに記録へ残して見えるようにし、原因の調べは follow-up にする（plan に書く）。

## P2: plan の初版を書いた（2026-12-07）

- 7項目を DJ-1〜DJ-8 にし、方針の decision（DJ-9）と「人が手で打つ」手順の一覧（DJ-10）を足した。初版の推奨は、全員を lease から列挙する1本の job・`~/bin/oe vitals` を指すひな形・engine の冪等なコマンドを `register root` と `take` が呼ぶ・`latest.json` と `oe-selfcheck` で鮮度を読む・移行のときに launchd の中から1回知らせる、だった。
- 初版を書く途中で、`launchctl` は `HOME` に関係なく本物のユーザーの launchd を書き換えると気付いた。engine の試験は `HOME` を一時ディレクトリにしているが、`launchctl` は差し替えていない。`register root` と `take` に置き直しを足すと、既存の試験が本物の launchd に一時ディレクトリの plist を読み込ませる。そこで「`HOME` が本当の家のディレクトリと違えば `launchctl` を呼ばない」守りを DJ-3 に入れ、試験の前後で本物の launchd が変わらないことを GATE I1 の確かめにした。

- 守りの前提を手元で確かめた: `HOME=/tmp/fakehome` で bash 5 と bash 3.2（`/bin/bash`）のどちらでも、`~<ユーザー名>` は本当の家のディレクトリを返した（`dscl` の `NFSHomeDirectory` と一致）。`HOME` を差し替えた試験の中から、本当の家のディレクトリを引ける。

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
│   ├── 席の宣言のペインで判定する逃げ道を全員の走査では使わない（Codex: #506 の穴を広げない）
│   ├── tmux サーバの pid を候補の sidecar から取る（Codex: 別のサーバの統括を落とす）
│   ├── 拍動が見つからない理由を分けて記録する（Codex: rc 3 を合成データで確かめた）
│   ├── death の直前に lease を読み直す（Codex: 交代と走査の競合）
│   └── 監視を始める前からの積み残しを個別の death にしない（Codex）
├── lease ごとに job を足し引きする（Cursor の代替3） → 統括の出入りのたびに launchd を書き換え、片付け漏れが残りうる → 不採用
├── 起動の仕組みが終了を待ち、statusLine が閾値でイベントを出す（Codex・Cursor の代替1・5） → 統括の起動と statusLine を変え、issue の範囲を超える → follow-up の候補
├── 別のホストが期限を見る・owner の画面が対応待ちを持つ（Codex） → 外のサービスか新しい画面が要る → 不採用
└── 統括の session の中のタイマーで見る（Cursor の代替4） → death は外から見る必要がある（#336 の前提）→ 不採用
DJ-3 置く仕組み
├── sync に target を足す（初期） → 人が打つ。worktree から試せない → 不採用
├── engine の冪等なコマンドを register root と take が呼ぶ（初期の推奨） → 採用。ただし下の3つを足す
│   ├── 先に確かめ、駄目ならいまの job に触れない／bootstrap 失敗で前の plist に戻す（Codex）
│   ├── 記録が古いだけでは置き直さない（Codex: 原因を判別できない）
│   └── take が中で register root を呼ぶので2回届く → 2回目は何もしない（Codex の指摘を `bin/oe-handoff` の登記の段で確かめた）
├── 配布元（sync）の1か所に寄せて直列にする（Codex） → 人が打つ → 不採用。直列化はロックで受ける
└── oe-confirm の job に合わせる（Cursor の代替2） → 検知器が混ざる・oe-confirm は一覧に載せるだけ → 不採用
DJ-4 鮮度
├── latest.json を別の主体が読む（初期の推奨） → 採用。版・開始と終了の時刻・統括ごとの判定を足す（Codex）
├── launchctl print の回数と最後の終了コードで見る（Cursor の代替6） → 時刻が出ない → 鮮度には使わず、読み込みの確かめに使う
└── 拍動が見つからない状態が続いたら blind として知らせる（Cursor の「沈黙洪水」の指摘から） → 採用
DJ-5 届いたか
└── 置き直しの知らせに識別子を入れ、WezTerm のログで照らす（Codex） → 採用。send-text の経路と seen の記録の時点は開示だけ（Codex）
DJ-6 見分け方
├── lease_id の末尾を本文に入れる（Codex） → 採用
└── 1回の走査の新しい知らせをまとめる（Cursor・Codex） → 採用
未探索: 通知の経路そのものを WezTerm 以外にする軸（macOS の通知・別ホスト）は、確かめていない経路が増えるだけなので深掘りしなかった
```

- 停止の判断: 2レーンとも新しいカテゴリの案（起動側と statusLine による push・別ホスト・owner の画面・lease ごとの job）を出した。どれも、この issue の範囲（1本の job で全員を見る・人が手で job を足す工程をなくす）を超えるか、推奨の案より launchd を書き換える回数が増える。範囲の中での新しい案は出ていないので、上の採否で plan を確定し、設計SO（強・3レーン）に進む。
- 2レーンの `refuted` は、初版の推奨の組み合わせに対するもので、上の「足す」を入れた版に対するものではない。直した版の判定は、次の設計SO で取る。

## P2: 設計SO（2026-12-07）

（追記する）

## P3: plan を draft PR に載せ、問いを送って止まる

（追記する）
