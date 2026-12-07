---
id: "01M98AMR9SQG961CVQKEGFSKH8"
title: "#726 統括の見張りを1本の job で全員見る形にし、人が手で job を足す工程をなくす"
date: 2026-12-07
type: plan
status: draft   # ゲート3（owner の plan 承認）待ち
so:
  design: strong
  impl: strong
  reason: "owner の手元の常駐の仕組み（launchd の job）を engine が自動で書き換える形にし、engine の決まり（#671 の decision の「決定」の8番）を置き換えるため（brief の SO モード・設計3レーン・実装2レーン）"
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/726"
    reason: "本 plan の issue"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/726#issuecomment-7483234185"
    reason: "着手時の認識合わせの確定版（深掘りなし）。「issue に書いていないが要ること」の7項目はここから来た"
  - type: reference
    ref: "projects/orchestration-engine/docs/episodes/2026-12-07-episode-726-vitals-single-job.md"
    reason: "この plan の作業の記録（P1 で確かめたこと・代替の探索・設計SO の採否）"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-12-04-decision-671-multi-supervisor.md"
    reason: "置き換える決定（「決定」の8番）と、「帰結」の「owner が見張りの job を1本足す」の1行"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/506"
    reason: "同じ oe-vitals を触る別の不具合（席の宣言の経路でペインの番号を取り違える）。着手の順を DJ-8 で決める"
tags: [orchestration, supervisor, multi-supervisor, watchdog, launchd, vitals, plan]
---

# #726 統括の見張りを1本の job で全員見る形にし、人が手で job を足す工程をなくす

## 背景

統括の見張り `oe-vitals` は、統括の文脈の使用量が閾値を超えたときと、統括のプロセスが死んだときに、owner へ知らせる常駐の仕組みである。いまは launchd の job が15分ごとに動かしている。

#671 で同じリポジトリに統括を複数立てられるようになったとき、見張りは統括ごとに job を1本ずつ動かし、統括を足すたびに owner が手元の launchd に job を足す形に決めた（#671 の decision の「決定」の8番）。2人目の統括（pages）を立てたが job は足されておらず、pages は見張られていない（issue 本文・2026-12-07）。

owner は 2026-12-07 にこの形を取り下げ、「明示の指定が無い限り、人が手でコマンドを打つ仕組みは入れない。フローの中で自動で行う。どうしようもないときの手動の復帰と貼り直しは、緊急の回避として残す」とした。置き場はハーネスの決まり（`canonical/rules`）ではなく、engine 固有の決まりである。

## この plan の範囲

- やること（issue 本文の「やること」）
  - 見張りを、1本の job が統括の全員を見る作りに直す。統括を足すときもやめるときも、人の作業を要らなくする。
  - job を launchd に登録する作業を、人が手でコマンドを打たずに済むようにする。
  - owner の方針を engine の decision として同じ PR に入れ、#671 の decision の「決定」の8番を置き換える。
  - engine のほかの「人が手でコマンドを打つ」手順を一覧にする（直すものは別の issue にする）。
- やらないこと（issue 本文の「やらないこと」と brief の境界）
  - `canonical/rules` に方針を入れない。
  - 一覧にした「人が手で打つ」手順は直さない。`oe-confirm` の job は一覧に載せるだけにする。
  - plan の段階でも実装の段階でも、owner の手元の `~/Library/LaunchAgents/` と launchd を、owner の承認の前に書き換えない。テストは家のディレクトリ（`HOME`）と `launchctl` を差し替えた場所でだけ動かす。
  - sync を worktree から実行しない。
  - lease の経路で拍動が見つからない回がある件（episode の P1）の原因は、この issue では直さない。見えるようにするところまでを入れる（DJ-4）。

## いまの状態（P1 で確かめたこと）

詳しい数と確かめ方は episode の「P1: いまの見張りについて確かめたこと」にある。plan の判断に効くものだけを並べる。

- 見張りの job は1本で、master の作業コピーの `bin/oe-vitals` を直接指し、`OE_BOARD_FILE` に名前の無い統括の席の宣言だけを渡している。plist はリポジトリに無い。
- lease の記録は機械全体で1か所にあり、統括の lease はワークスペースと統括の名前を持つ。開いている統括の lease は7件・ワークスペースは5つで、見張られているのは1人である。7件のうち1件は binding のプロセスが無い。
- engine は席の宣言のファイル名の既定を持たない。
- launchd の job から `wez notify` を呼び、WezTerm の受け手が toast を出してログに `ai_notify:` の行を書く経路は、`oe-confirm` の job で動いている。`oe-vitals` の知らせはログに残っていない。
- いまの job でも、lease の経路で拍動が見つからず判定しない回が、ログの約1.5万行のうち 1493 行ある。原因は分かっていない。
- tmux サーバは1つ（ほかのソケットは試験の残りで、サーバは動いていない）。拍動の書き手（statusLine）は、一時ファイルに書いて `mv` で置き換えている。

## 言葉

- **全員を見る走査**: `oe-vitals` が、開いている統括の lease をすべて列挙し、統括ごとに判定する1回の実行。この plan で足す。
- **1人を見る走査**: いまの `oe-vitals` の動き（`OE_BOARD_FILE` か `OE_VITALS_LEASE_ID` で1人を指す）。残す。
- **job の置き直し**: 正本のひな形から plist を作り、手元の plist と違えば置き換え、launchd に読み直させること。差が無く読み込まれていれば何もしない（冪等）。

## 設計判断

各判断の「ほかの案」は、P2 のゼロベースの代替探索（`predecision-exploration`）で出たものを含む。探索の採否は episode の「P2: ゼロベースの代替探索」にある。

### DJ-1 見張る範囲（GATE 3 の問い1）

開いている統括の lease をすべて列挙し、ワークスペースを問わず1本の job で全員を見る（推奨）。

- 引数も `OE_BOARD_FILE` も `OE_VITALS_LEASE_ID` も無いときの `oe-vitals` を、全員を見る走査にする。いまは「統括を特定できません」と出して何もしない場面である。
- 列挙の正本は lease の記録にする。席の宣言は、engine がファイル名の既定を持たないので、`.oe/` 直下と `.oe/supervisors/*/` を探すにはファイル名の決まりを新しく作る必要がある。lease は統括が席に着くとき（`oe register root`）に作られ、ワークスペースと名前を持つ。
- 統括を足すと lease が開き、次の走査から見張られる。統括をやめる（retire）と lease が閉じ、見張りから外れる。どちらも launchd を触らない。
- 1人を見る走査（`OE_BOARD_FILE`・`OE_VITALS_LEASE_ID`）は、いまの動きのまま残す。既存のテストと、1人だけを見て確かめたいときのためである。job はこれを使わない。
- 全員を見る走査は、lease の経路だけで判定する。席の宣言のペインで判定する逃げ道（いまの1人を見る走査にある）は使わない。ペインの番号だけで本人とみなす経路を全員に広げないためである（#506 の穴・代替探索の指摘）。
- 統括ごとの拍動は、その統括の lease のいまの generation の session_id（か、lease と generation の一致）で選ぶ。tmux サーバの pid は、走査が既定でつながるサーバのものでなく、候補の sidecar が自分で書いた `server_pid` のうち生きているものを使う。いまの1人を見る走査は既定のサーバの pid だけで絞るので、別のサーバで動く統括の拍動は見つからない（代替探索の指摘・いまの手元はサーバが1つ）。
- 判定の結果は統括ごとに次のどれかにする: 健全・context（閾値を超えた）・death（binding のプロセスが無いと確かめた）・拍動が見つからない（理由つき。候補なし・同じ時刻で別のペインに分かれた・サーバが生きていない）・判定できない（binding が無い・lease が読めない）。いまは「拍動が見つからない」の理由を捨てて「候補なし」と同じに扱っている（`oe_hb_pane_for` の rc 3 を Codex のレーンが合成データで確かめた）。
- death を知らせる直前に lease を読み直し、まだ開いていて generation と binding が同じであることを確かめる。走査のあいだに交代が進み、前任が正常に終わったのを death と取り違えないためである（代替探索の指摘）。
- 移行の直後の最初の走査では、binding のプロセスが無いまま開いている lease（いま1件）を、個別の death の知らせにせず、DJ-5 の「置き直した」の知らせの中に「開いたまま落ちている統括 N 人」として載せ、seen に記録する。監視を始める前からの積み残しと、始めたあとに起きた死を分けるためである（代替探索の指摘）。以後に死んだ統括は、いまの決まりどおり個別に1回知らせる。
- ほかの案:
  - 同じワークスペースだけを見る（ワークスペースごとに job）。issue 本文の文言に近いが、ほかのリポジトリの統括（いま5人）には job が無いままで、ワークスペースを足すたびに job を足す工程が残る（自動で足すなら、ワークスペースが消えたときの片付けも要る）。
  - lease ごとに job を1本、席に着く verb と退く verb が launchd に足し引きする（代替探索で出た案）。人の手は要らないが、launchd を書き換える回数が統括の出入りのたびになり、片付け漏れの job が残りうる。1本の job なら launchd を書き換えるのは置き直しのときだけである。
  - 起動の仕組みが子のプロセスの終了を待ち、statusLine が閾値を超えた時点でイベントを出す（代替探索で出た案）。閾値を最初に知る書き手と、終了を直接見られる起動側に判定を分ける案で、走査の周期より早く知らせられる。ただし統括の起動の仕方と statusLine を変えることになり、この issue（1本の job で全員を見る）の範囲を超える。follow-up の候補として残す。
  - 別のホストが期限を見る、owner の画面が対応待ちの一覧を持つ（代替探索で出た案）。Mac や WezTerm が止まっても気付ける・画面を閉じていた間の異常を後から確かめられる、という利点があるが、外のサービスか新しい画面が要る。この issue では採らない。
- lease を持たない統括（`oe register root` が lease を作れなかった統括。lease の作成は best-effort で、作れなくても登記は続く）は、全員を見る走査では見つからない。`oe register root` が自分の lease があるかを確かめ、無ければ「この統括は見張られない」と出す（DJ-3）。

### DJ-2 plist の正本の置き場と、plist が指す先（GATE 3 の問い2 の一部）

- 正本は `projects/orchestration-engine/launchd/com.stlwolf.oe-vitals.plist.template` に置く（`oe-confirm` のひな形の隣）。置き換えるのは `__HOME__` だけにする。
- plist が指す先は `__HOME__/bin/oe` と引数 `vitals`・`--write-latest` にする（推奨）。`~/bin/oe` は sync（`sync-bin.sh`）が正本のチェックアウトへ張る入口で、verb は `oe <verb>` で呼ぶ決まり（#605）に合う。plist にリポジトリのパスを焼かないので、job を置き直す仕組みがどのチェックアウトから動いても、plist が worktree を指すことは無い。`~/bin/oe` 自体が worktree を指す事故は #675 の範囲である。
- label は `com.stlwolf.oe-vitals` のままにする。いまの job と同じ label なので、移行は置き換えで済み、古い job が残らない。
- `PATH` は `__HOME__/bin:/opt/homebrew/bin:/usr/bin:/bin`、15分ごと（`StartInterval` 900）、読み込んだときに1回動かす（`RunAtLoad`）、ログは `__HOME__/.claude/state/oe-vitals/cron.log`。いまの job と同じ値である。`HOME` は launchd が渡す（いまの job が拍動の置き場を `HOME` から決めて読めている）。
- ほかの案: `oe-confirm` と同じく `__HUB_ROOT__/projects/orchestration-engine/bin/oe-vitals` を指す。置き直す仕組みが本体のチェックアウトの場所を知る必要があり、worktree から動くと worktree のパスを焼く。

### DJ-3 job を置く仕組み（GATE 3 の問い2）

engine の冪等なコマンドで job を置き直し、統括の席に着く verb が自動で呼ぶ（推奨）。

- 置き直しの処理を lib（`lib/launchd-job.sh`）に置き、`oe vitals --install` で呼べるようにする。処理は次のとおりである。
  1. 先に確かめる: `~/bin/oe` が実行できること、ひな形から作った plist が `plutil -lint` を通ること、ログの置き場のフォルダがあること（無ければ作る。launchd はログの親フォルダを作らず、無いと job が起動しない・`oe-confirm` のひな形の注記）。どれかが駄目なら、いまの job に触れずに止まる。
  2. 手元の plist と中身が同じで、`launchctl print gui/<uid>/com.stlwolf.oe-vitals` が読み込みを示せば、何もしない。置き直すのは、中身が違うか読み込まれていないときだけである。走査の記録が古いこと（DJ-4）だけでは置き直さない。古さの原因は、置き直しで直る故障とは限らないためである（代替探索の指摘）。
  3. 違えば、手元の plist を `.bak` に写し、同じフォルダの一時ファイルに書いて `mv` で置き換え、`launchctl bootout` のあと `launchctl bootstrap` で読み直させ、`launchctl print` で読み込まれたことを確かめる。
  4. `bootstrap` か読み込みの確かめが失敗したら、`.bak` を戻して読み直させ（前の job に戻す）、失敗として報告する。古い job を外したまま見張りが途切れる形を残さない（代替探索の指摘）。
  5. 置いたことを記録に残し（DJ-5 の「置き直した」知らせの印）、結果を1行で出す。
- 呼ぶ場所は `oe register root`（統括が席に着くとき）と `oe handoff take`（後継が席を取るとき）にする。どちらも best-effort で、置き直しに失敗しても席に着くことは止めず、結果を出力に出す（take は「確かめられなかったこと」に入れる）。統括は交代のたびに take を打つので、job が消えても次の交代で戻る。take は席を取る途中で `oe register root` を呼ぶことがある（`bin/oe-handoff` の登記の段）ので、1回の交代で置き直しが2回届きうる。2回目は中身が同じなので何もしない。
- **本物の launchd を試験から守る**: `launchctl` は `HOME` に関係なく本物のユーザーの launchd を書き換える。そこで、`HOME` がそのユーザーの本当の家のディレクトリ（`~<ユーザー名>` で引く）と違うときは、`launchctl` を呼ばず、plist を書くところまでで止める。試験で `launchctl` の動きを見たいときだけ、差し替えの口（`OE_LAUNCHCTL`）で偽物を渡す。engine の試験はどれも `HOME` を一時ディレクトリにしているので、試験が本物の launchd に触ることは無い。加えて、試験をすべて回す前と後で本物の `~/Library/LaunchAgents` と `launchctl list` の `oe-` の行が変わらないことを確かめる（GATE I1）。
- 2人の統括がほぼ同時に席に着くと、置き直しが重なりうる。中身が同じなら何もしないので、重なるのは plist が変わった直後だけである。置き直しはロック（`mkdir` のロック。lease の lib と同じ形）の中で行い、取れなければ待たずに飛ばす（次の交代で置き直す）。
- ほかの案:
  - sync に launchd の target を足す。hub の方針「重要な設定は hub に正本を置き、sync で当てる」に素直に合う。ただし sync は owner が手で打つコマンドで、打たない限り job は置かれない。また sync を worktree から動かさない決まりがあるので、sync の側の置き直しは試験で確かめにくい。正本を hub に置き、手で書き換えないという方針の芯は、推奨の案でも満たす（正本はひな形で、置き直しが差を見つけて直す）。
  - 両方（engine のコマンドを主にし、sync からも呼ぶ）。sync を打ったときにも置き直せるが、呼ぶ場所が増えるだけで、統括の出入りで置き直す推奨の案に足すものが少ない。
  - `oe-confirm` の job に見張りを合わせて1本にする（代替探索で出た案）。常駐は1本で済むが、届いたかを見る検知器と統括の生死を見る検知器が混ざり、`oe-confirm` の作りを変えることになる（issue は `oe-confirm` を一覧に載せるだけとしている）。
  - 常駐の変更を、配布元（sync）の1か所に寄せて直列にする（Codex のレーンの指摘）。`~/bin/oe` の張り替えと job の置き直しが同じ場所で起きる利点があるが、sync は人が打つので、統括の出入りで自動に置き直す形にならない。直列化は推奨の案のロックで受ける。
- `~/bin/oe` が指す先は固定されず、sync を打ち直すと job が動かす版も変わる（Codex のレーンの指摘）。plist には版を焼かない作りなので、版は `latest.json` に記録する（DJ-4）。`~/bin/oe` が worktree を指す事故は #675 で止める。

### DJ-4 job が実際に動いている記録と、それを読む主体（GATE 3 の問い3）

- **記録**: job は `--write-latest` を付けて動き、走査のたびに `${OE_EVENT_DIR}/oe-vitals/latest.json` を一時ファイルと `mv` で置き換える。中身は、走査を始めた時刻と終えた時刻・動かした engine の版（`oe-vitals` のあるチェックアウトの commit）・開いている統括の数・統括ごとの判定（DJ-1 の5つ。lease_id・generation・binding を完全な形で持つ）・最後に知らせを出した時刻と題と終了コードである。`oe-confirm` の `latest.json` と同じ形の考え方である。ログ（`cron.log`）にも走査ごとに時刻の行を1行出す（いまはログに時刻が無い）。
- **読む主体**（job 自身には置かない・knowledge item `01KZVHE0KJ12W3NG6A4R0WSWS4` の教訓）:
  - `oe-selfcheck` に `vitals-freshness` の検査を足す。`watchdog-freshness`（`oe-confirm` の鮮度）と同じ3値で、記録が無ければ indeterminate、走査が古ければ broken、新しければ ok にする。古いとみなす上限は 2700 秒（15分の3回分）にする。拍動が見つからない統括がいれば、ok でもその数を詳細に出す。
  - `oe handoff take` は、いま「oe-vitals の最終走査は確かめられていない」と出している箇所（`bin/oe-handoff` の750〜752行）を、`vitals-freshness` の結果に置き換える。job の置き直し（DJ-3）はいつも呼ぶが、置き直すのは中身が違うか読み込まれていないときだけである。記録が古いのに job が正本どおり読み込まれていれば、置き直さずに「見張りが黙っている疑い」として出す（原因を判別できないまま入れ替えない）。
  - `oe register root` も job を置き直したあと、`vitals-freshness` の結果を出す。
- **拍動が見つからない統括を黙らせない**: 全員を見る走査は、lease の経路だけで判定するので、いまの job で見えている「拍動が見つからず判定しない回」が全員に広がる（代替探索の指摘）。そこで、同じ統括（lease と generation の組）で拍動が見つからない状態が窓（30分）より長く続いたら、owner へ「見張れていない統括がいる」と1回知らせる（新しい種類 `blind`）。最初に見つからなかった時刻は seen と同じ置き場の小さなファイルに持つ。原因の調べと直しは follow-up にする。
- 届かない穴（開示）: job が止まったことに気付くのは、次の交代・統括の着席・`oe selfcheck` を打ったときである。交代のあいだに job が止まると、次の交代まで気付かない。常に自動で拾うには、別の常駐（`oe-confirm` の job）か statusLine が鮮度を読む形が要るが、どちらもこの issue の範囲の外の仕組みを変えるので follow-up にする。
- ほかの案: `launchctl print` の実行回数と最後の終了コードで job の沈黙を見る（代替探索で出た案）。読み込まれているかは分かるが、最後に動いた時刻は出ないので、鮮度は `latest.json` で見る。読み込みの確かめ（DJ-3 の手順3と4）には `launchctl print` を使う。

### DJ-5 「知らせが届く」を何で確かめるか（GATE 3 の問い4）

- 確かめる段を3つに分ける。
  - 試験: `wez` を偽物にして、統括ごとに題と本文が正しく渡ることを見る（いまの試験と同じ形）。
  - job の記録: 知らせを出すたびに、時刻・題・`wez notify` の終了コードを `latest.json` に残す。終了コード0は、WezTerm に user-var を書けたことまでを表す。
  - 実物: WezTerm の受け手は届いた知らせをログ（`~/.local/share/wezterm/wezterm-gui-log-<pid>.txt`）に `ai_notify: <題> - <本文>` の1行で書く。launchd の job から出した知らせがこのログに出れば、WezTerm の受け手まで届いている。toast が画面に出たことは、owner が1回見て確かめる。
- 移行のときに、launchd の中から1回の知らせを出す（推奨）。job を置き直したとき（DJ-3 の手順5）に、識別子（置き直した時刻と短い乱数）を書いた印を残す。job は次の走査でその印を見つけると「見張りを置き直した（統括 N 人を見ている・開いたまま落ちている統括 M 人・識別子）」と知らせ、終了コード0なら印を消す。移行の直後に launchd の中からの知らせが1回出るので、WezTerm のログにその識別子の行があることで、その経路で届いたことを確かめられる（Codex のレーンの指摘で識別子を足した）。あとでひな形が変わって置き直したときも1回出る。
- 開示（この issue では直さない）: `wez notify` は、ペインの TTY に書けないときに、最初のペインへ `send-text` でコマンドを打ち込む経路を持つ（`projects/wezterm-ai-mode/lib/notify.sh`）。そのペインで Claude などシェル以外が動いていると、受け手まで届かず入力欄に文字が入りうる。また seen は送出が成功した時点で記録するので、届かなかった知らせは送り直されない。いまの `oe-confirm` の知らせも同じ経路で、WezTerm のログでは届いていた。
- ほかの案:
  - 終了コードだけを記録する。WezTerm まで届いたかは分からない。
  - macOS の通知（`osascript`）を2つ目の経路として足す。確かめていない経路が増えるだけになる。
  - WezTerm の受け手に受領の記録を書かせる。`~/.wezterm.lua` は hub の外（dotfiles）なので、この issue では変えない。

### DJ-6 どの統括が閾値を超えたかを見分ける（GATE 3 の問い5）

- 知らせの題に種類と統括を入れる（例: `oe watchdog: context high · <ワークスペース名>/<統括の名前>`）。名前の無い統括は `名前なし` と書く。ワークスペース名はワークスペースのパスの最後の部分である。同じ名前のワークスペースが2つ開いていれば、親のフォルダの名前を前に足す。
- 本文に、ペイン・文脈の使用量・generation・拍動の鮮度と、lease_id の末尾6文字を入れる。名前の無い統括どうしや、同じ名前のチェックアウトでも、どの lease かを指せるようにするためである（Codex のレーンの指摘）。完全な lease_id・generation・binding は `latest.json` に残す。標準出力の行にも同じものを出す。
- 1回の走査で新しく知らせることが2件以上あれば、1つの知らせにまとめ、本文に1件ずつ並べる（tmux サーバが落ちて全員が一度に死んだときに、知らせが人数分並ばないようにする・代替探索の指摘）。seen は1件ずつ記録する。
- `wez notify` は題と本文に `|` と制御文字を許さないので、`oe_sanitize_conversation` を通したうえで `|` を別の文字に置き換える。
- 知らせの文面には、ほかのリポジトリの名前（ワークスペース名）が載る。owner の手元の画面とログだけで、リポジトリには残らない。試験は架空の名前を使う。

### DJ-7 いまの job から新しい job への移行（GATE 3 の問い6）

- 移行は、PR のマージのあと、統括が行う。owner がコマンドを打つ工程は置かない。
  1. 統括が本体のチェックアウトを最新の master にする（いつもの手順）。`~/bin/oe` はそのチェックアウトを指したままでよく、新しい配布物は無いので sync は要らない（`./scripts/sync.sh --check bin` で確かめる）。
  2. 統括が `oe vitals --install` を1回打つ（次の `oe handoff take` か `oe register root` でも同じことが起きる）。いまの plist は `.bak` に写され、同じ label の新しい plist に置き換わり、launchd が読み直す。
  3. 確かめる: `launchctl print` の引数が `~/bin/oe vitals --write-latest` になっている。1分以内に新しい作りの最初の走査の `latest.json` が書かれ、開いている統括の数（いまなら7）と各統括の判定がそこに出る。`oe selfcheck` の `vitals-freshness` が ok になる。WezTerm のログに「見張りを置き直した」の行が、置き直しの識別子つきで出て、owner が toast を1回見る。最初の走査まで終えたところを移行の成功とする（Codex のレーンの指摘）。
  4. binding のプロセスが無い lease は、個別の death でなく「置き直した」の知らせの中に人数で出る（DJ-1）。
  5. 結果を統括が #726 のコメントに残す。
- 戻し方（緊急の回避・人の手で打ってよい例外）: `.bak` を plist に戻して `launchctl bootout` と `launchctl bootstrap` を打つ。手順を decision と `bin/README.md` に書く。
- owner の承認: owner の手元の plist と launchd を engine が自動で書き換えることを、このゲート3 で承認してもらう。実装の段階（マージの前）は本物の launchd に触れない。新しい plist は `~/bin/oe`（マージ前は古い master）を指すので、マージ前に本物の launchd に置いても新しいコードは動かない。マージの前の実物の確かめは、読むだけの走査（`OE_VITALS_NOTIFY=0`）を本物の lease の記録に当てるところまでにする。
- 試験は `HOME` を一時ディレクトリにし、`launchctl` を偽物にする（knowledge item `01KZKBS28N0D8JF7DKYF9MW56C` の教訓）。DJ-3 の守りで、`HOME` が本当の家のディレクトリと違えば本物の `launchctl` は呼ばれない。

### DJ-8 #506 との着手の順（GATE 3 の問い7）

この issue を先にし、#506 はそのあとで範囲を見直す（推奨）。

- #506 は、席の宣言の経路でペインの番号だけで照合し、tmux サーバが立ち直ったあとに別のペインを統括と取り違える件である。全員を見る走査は lease の経路（binding のプロセスと、拍動の session_id）で判定し、席の宣言の経路を使わないので、job の判定はこの不具合に当たらない。この issue のあと、#506 が残るのは1人を見る走査（`OE_BOARD_FILE`）だけになる。
- #506 を先にすると、この issue が組み替える `oe-vitals` の同じ箇所を先に直すことになり、ぶつかる。
- 全員を見る走査が #506 の穴を持ち込まないことを、試験で確かめる（Codex のレーンの指摘）。統括と同じペインの番号を、別の tmux サーバの別の会話の sidecar に持たせ、その会話の文脈の使用量が統括の判定にも知らせにも結び付かないことを見る。
- 代替探索は「拍動が見つからない穴（lease の経路）を先に直すべき」と指摘した。原因が分かっていないので、この issue では DJ-4 の `blind` の知らせで黙らせない形にし、原因の調べは follow-up にする。#506 とは別の穴である。

### DJ-9 方針の decision と、#671 の decision の置き換え

- 新しい decision を `projects/orchestration-engine/docs/decisions/` に置く。中身は、owner の方針（明示の指定が無い限り、人が手で打つ工程を engine の仕組みに入れない。緊急の復帰と貼り直しは例外）と、DJ-1〜DJ-7 の決定である。`related` に `type: supersedes` で #671 の decision を指し、置き換えるのは「決定」の8番と「帰結」の1行だけと書く。
- #671 の decision は status を `stable` のまま、「決定」の8番と「帰結」の「owner が見張りの job を1本足す」の行の末尾に、#726 の decision で置き換えたことを1文で足す。両方の文書から置き換えが分かるようにする（issue の完了の条件の4つ目）。
- 昇格は実装のブランチで行い、この PR に入れる。

### DJ-10 「人が手で打つ」手順の一覧

- engine の `bin/`・`lib/`・`launchd/`・`bin/README.md` と、engine を使うスキル（`doc-flow-guardrail`・`judgment-board-flow`・`orchestration-toolkit`・`delegate-task`）を読み、owner が手で打つことになっている手順を集める。統括や子（AI）が打つ手順は、人の手ではないので数えない。
- 1行に、手順・誰が打つか・方針の例外（緊急の復帰・貼り直し）に当たるか・直すなら何をするか、を書いた表にする。わかっている候補は、`oe-confirm` の job のひな形の置き換えと登録、`oe recover hint`（例外に当たる見込み）、sync の実行である。
- 表は #726 の issue のコメントに置き、PR の本文から指す。直すものの issue を起こすのは統括で、子は起票の案を報告に書く。

## 確定版の「issue に書いていないが要ること」7項目の扱い

| 項目 | 扱い |
|---|---|
| 見張る範囲（同じワークスペースだけか、ほかのワークスペースも見るか） | DJ-1 |
| plist の置き場と指す先（worktree を指さない） | DJ-2・DJ-3 |
| job が実際に動いているかを確かめる記録 | DJ-4 |
| 「知らせが届く」を何で確かめるか | DJ-5 |
| ［別モデル］どの統括が閾値を超えたかを見分けられること | DJ-6 |
| 移行の手順と、テストで本物の launchd と家のディレクトリに触れないこと | DJ-7・DJ-3 の守り |
| #506 との着手の順 | DJ-8 |

## 打ち消す側（いまの使い方で壊しうるもの）

| 壊しうるもの | 守り方 | 確かめ方 |
|---|---|---|
| 1人を見る走査（`OE_BOARD_FILE`・`OE_VITALS_LEASE_ID`）の判定と出力 | 判定の処理を統括1人分の関数に移すが、1人を見る走査はその関数を1回呼ぶだけにし、出力の形を変えない | 既存の `test_oe_vitals.sh`・`test_multi_supervisor.sh`（M5）・`test_lease_handoff.sh` の vitals の場合が、変更の前後で bash 5 と bash 3.2 の両方で同じ件数で通る |
| seen のキー（二重の知らせを抑える） | context と death のキーの形は変えない。`blind` と「置き直した」の知らせ、最初の走査の積み残しの記録だけ新しいキーを足す。いまの seen に残っているキーはそのまま効く | 既存の seen の場合が通る。新しい場合を足す |
| `oe register root` と `oe handoff take` の成否 | 置き直しは best-effort で、失敗しても終了コードを変えない | `test_oe_register.sh`・`test_handoff_take.sh` の既存の場合が通る。置き直しが失敗する場合を足す |
| take の出力（見張りの段） | 行を置き換えるだけで、ほかの段は変えない | `test_handoff_take.sh` |
| `oe-selfcheck` のほかの検査と `--json` の形 | 検査を1つ足すだけ。配列の要素が1つ増える | `oe-selfcheck` を読む take の試験が通る |
| 本物の launchd と家のディレクトリ | DJ-3 の守り（`HOME` が本当の家と違えば `launchctl` を呼ばない） | GATE I1 で、試験をすべて回す前後の本物の `~/Library/LaunchAgents` と `launchctl list` を比べる |

## 確かめ方（issue の完了の条件ごと）

| 完了の条件 | 確かめ方 |
|---|---|
| 統括が2人いるワークスペースで、1本の job が2人の文脈の使用量をどちらも見て、閾値を超えた統括について owner へ知らせる | 試験: 一時ディレクトリの lease の記録に、同じワークスペースの統括2人（名前なしと名前あり）と別のワークスペースの1人を置き、名前のある統括だけ閾値を超える拍動にする。全員を見る走査で、3人とも判定の行が出て、知らせは名前のある統括の1件だけ、題にその名前が入る。陽性対照: 変更の前のコードに同じ足場を当てると、2人目が判定されないことで落ちることを出力で確かめる（knowledge item `01M00KCCHNMFPHP5HAGX2DZ1MK` の教訓）。実物: マージの前に、本物の lease の記録に読むだけの走査（`OE_VITALS_NOTIFY=0`）を当て、開いている統括が全員判定されることを見る |
| 統括を足すとき・やめるときに、人が launchd のコマンドを打たなくてよい | 試験: lease を開くと次の走査で判定され、閉じると外れる。そのあいだ偽物の `launchctl` が1回も呼ばれない |
| 見張りの job の登録が、人の手のコマンドなしに済む | 試験: `HOME` を一時ディレクトリにし、偽物の `launchctl` を渡して、`oe register root` と `oe handoff take` が plist を置き、`bootout` と `bootstrap` を呼ぶ。2回目は何もしない。ひな形が変われば置き直す。`~/bin/oe` が無ければ置かない。`HOME` が本当の家と違い偽物も無ければ `launchctl` を呼ばない。実物: 移行（DJ-7）で統括が確かめ、#726 のコメントに残す |
| 方針の decision が入り、#671 の decision の8番を置き換えたことが、両方の文書から分かる | 文書: 新しい decision の `related` の `supersedes` と本文、#671 の decision の8番と「帰結」の注記 |
| engine の「人が手で打つ」手順の一覧が、PR か issue のコメントに残っている | 文書: #726 のコメントの表と、PR の本文からのリンク |

## 受入

- A1: 全員を見る走査が、開いている統括の lease を全部判定し、閾値を超えた統括だけを、ワークスペース名と統括の名前の入った題で知らせる（I1-2 の試験・陽性対照つき）。加えて、I1-2 の試験で次を確かめる: 別の tmux サーバで動く統括の拍動を見つける。別のサーバの同じ番号のペインの会話を統括と取り違えない。拍動が見つからない理由（候補なし・同じ時刻で分かれた）を分けて記録する。death の直前に lease を読み直し、交代が進んでいれば知らせない。1回の走査の新しい知らせが2件以上なら1つにまとめる。置き直しの直後の最初の走査は、落ちたまま開いている lease を個別に知らせず「置き直した」の知らせに人数で載せる。
- A2: 1人を見る走査の判定と出力が変わらない（既存の試験が変更の前後で bash 5 と bash 3.2 の両方で同じ件数で通る）。
- A3: `oe vitals --install` が冪等に job を置き直し、`oe register root` と `oe handoff take` が自動で呼び、失敗しても席に着くことを止めない。先の確かめで駄目なら今の job に触れず、`bootstrap` が失敗すれば前の plist に戻す。記録が古いだけでは置き直さない（I1-1・I1-3・I1-4 の試験）。
- A4: `latest.json` と `oe-selfcheck` の `vitals-freshness` が3値で鮮度を出し、take と register root がそれを出す（I1-3・I1-4 の試験）。
- A5: 拍動が見つからない状態が窓より長く続いた統括について、`blind` の知らせが1回出る（I1-2 の試験）。
- A6: 試験をすべて回す前後で、本物の `~/Library/LaunchAgents` と `launchctl list` の `oe-` の行が変わらない（GATE I1）。
- A7: 新しい decision と #671 の decision の注記が入っている（I2-1）。
- A8: 「人が手で打つ」手順の一覧が #726 のコメントにあり、PR の本文から指している（I2-2）。
- A9: `shellcheck` が新しい警告を出さない。

## ステップ

### P1: worktree・episode の枠・参照を読む・いまの見張りを確かめる（完了・結果は episode の P1）

### P2: plan を書き、ゼロベースの代替探索と設計SO（強・3レーン）を当て、採否を plan と episode に書く

### P3: plan を commit して draft PR に載せ（本文は `Refs #726`）、GATE 3 の問いを `.oe/question-726-<n>.json` に書き、パスを統括へ送って止まる

### GATE 3: owner の plan 承認

### I1-1: `lib/launchd-job.sh`（ひな形から plist を作る・比べる・ロック・置き換え・`bootout` と `bootstrap`・`launchctl print` で確かめる・本物の launchd の守り）と `launchd/com.stlwolf.oe-vitals.plist.template`。試験を新しい `tests/test_launchd_job.sh` に足す（1コミット）

### I1-2: `oe-vitals` の全員を見る走査（統括1人分の判定を関数に移す・lease の列挙・統括ごとの行・題と本文に統括を入れる・`blind`・`--write-latest`・`latest.json`・ログの時刻の行・「置き直した」の知らせ）と `--install`。試験を `tests/test_oe_vitals.sh` に足す（陽性対照を含む）（1〜2コミット）

### I1-3: `oe-selfcheck` の `vitals-freshness` と、`oe register root` の置き直しと鮮度の表示。試験を `tests/test_oe_register.sh` と、`oe-selfcheck` の試験の置き場（無ければ新しいファイル）に足す（1コミット）

### I1-4: `oe handoff take` の見張りの段（`vitals-freshness` を読む・古ければ置き直す）。試験を `tests/test_handoff_take.sh` に足す（1コミット）

### I1-5: `bin/README.md`（`oe vitals` の使い方・job の置き方・戻し方）と、`oe-vitals` の冒頭の注記（#671 の DJ-12 の段落を、この決定に合わせて直す）（1コミット）

### GATE I1: engine の試験がすべて、変更の前後で bash 5 と bash 3.2 の両方で同じ件数で通り（新しい場合を除く）、`shellcheck` が新しい警告を出さない。試験をすべて回す前と後で、本物の `~/Library/LaunchAgents` の一覧と更新時刻、`launchctl list` の `oe-` の行が同じである。HOME を一時ディレクトリにしていない試験が、新しい記録の置き場（`oe-vitals/latest.json`・`LaunchAgents`）に書かないことを grep で確かめる

### I1-6: マージの前の実物の確かめ（読むだけ）: 本物の lease の記録に、全員を見る走査を `OE_VITALS_NOTIFY=0` で当て、開いている統括が全員判定されることを見る。`--write-latest` と `--install` は付けない。結果を episode に写す

### I2-1: 新しい decision と、#671 の decision の注記（DJ-9）（1コミット）

### I2-2: 「人が手で打つ」手順の一覧（DJ-10）を #726 のコメントに置く

### GATE I2: A1〜A9 がすべて満たされている

### I3: 実装SO（強・2レーン）・PR を ready にする・Copilot 1ラウンド

### GATE I3: 実装SO の採否が episode にあり、Copilot の未返信が0件である

### I4: episode を閉じ、報告して止まる（マージ・移行・worktree の掃除・issue の close・sync はしない。移行は DJ-7 のとおりマージのあとに統括が行う）

## GATE 3 の問い

1. 見張る範囲を、開いている統括の lease の全員（ワークスペースを問わず1本の job）にしてよいか（DJ-1）。
2. job の正本をひな形にし、plist が `~/bin/oe vitals` を指し、engine の冪等なコマンドが置き直して、`oe register root` と `oe handoff take` が自動で呼ぶ形にしてよいか（DJ-2・DJ-3）。owner の手元の plist と launchd を engine が自動で書き換えることの承認を含む。
3. job の記録を `latest.json` にし、`oe-selfcheck`・take・register root が鮮度を読み、拍動が見つからない状態が続いた統括を `blind` として知らせる形にしてよいか（DJ-4）。
4. 移行のときに launchd の中から「置き直した」の知らせを1回出し、WezTerm のログと owner の目で届いたことを確かめる形にしてよいか（DJ-5）。
5. 知らせの題にワークスペース名と統括の名前を入れてよいか（DJ-6）。
6. 移行をマージのあとに統括が行い、binding のプロセスが無い lease に death の知らせが1回出ることを受け入れてよいか（DJ-7・DJ-1）。
7. この issue を #506 より先にしてよいか（DJ-8）。
8. この plan で実装に進むか。

## ゲート3 のあとの変更

（なし）
