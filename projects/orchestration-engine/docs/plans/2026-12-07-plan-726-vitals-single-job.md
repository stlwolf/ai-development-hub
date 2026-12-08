---
id: "01M98AMR9SQG961CVQKEGFSKH8"
title: "#726 統括の見張りを1本の job で全員見る形にし、人が手で job を足す工程をなくす"
date: 2026-12-07
type: plan
status: in-development   # ゲート3 承認は 62e3a6d の版（2026-12-08・owner）。承認のあとの直しは「ゲート3 のあとの変更」節（H1 は補正）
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
  - lease の経路で拍動が見つからない回がある件（episode の P1）は、設計SO が挙げた原因の候補（拍動を探す時刻を走査の始めに固定している）だけをこの issue で直し、見えるようにするところまでを入れる（DJ-1・DJ-4）。直したあとも残る分の原因の調べは follow-up にする。

## いまの状態（P1 で確かめたこと）

詳しい数と確かめ方は episode の「P1: いまの見張りについて確かめたこと」にある。plan の判断に効くものだけを並べる。

- 見張りの job は1本で、master の作業コピーの `bin/oe-vitals` を直接指し、`OE_BOARD_FILE` に名前の無い統括の席の宣言だけを渡している。plist はリポジトリに無い。
- lease の記録は機械全体で1か所にあり、統括の lease はワークスペースと統括の名前を持つ。開いている統括の lease は7件・ワークスペースは5つで、見張られているのは1人である。7件のうち1件は binding のプロセスが無い。
- engine は席の宣言のファイル名の既定を持たない。
- launchd の job から `wez notify` を呼び、WezTerm の受け手が toast を出してログに `ai_notify:` の行を書く経路は、`oe-confirm` の job で動いている。`oe-vitals` の知らせはログに残っていない。
- いまの job でも、lease の経路で拍動が見つからず判定しない回が、ログの約1.5万行のうち 1493 行ある。原因は確かめていない。候補は DJ-1 にある。
- tmux サーバは1つ（ほかのソケットは試験の残りで、サーバは動いていない）。拍動の書き手（statusLine）は、一時ファイルに書いて `mv` で置き換えている。

## 言葉

- **全員を見る走査**: `oe-vitals --all` が、開いている統括の lease をすべて列挙し、統括ごとに判定する1回の実行。この plan で足す。
- **1人を見る走査**: いまの `oe-vitals` の動き（`OE_BOARD_FILE` か `OE_VITALS_LEASE_ID` で1人を指す）。残す。
- **job の置き直し**: 正本のひな形から plist を作り、手元の plist か launchd が読み込んでいる中身と違えば置き換え、launchd に読み直させること。差が無く読み込まれていれば何もしない（冪等）。

## 設計判断

各判断の「ほかの案」は、P2 のゼロベースの代替探索（`predecision-exploration`）で出たものを含む。探索の採否は episode の「P2: ゼロベースの代替探索」にある。

### DJ-1 見張る範囲（GATE 3 の問い1）

開いている統括の lease をすべて列挙し、ワークスペースを問わず1本の job で全員を見る（推奨）。

- 全員を見る走査は、新しい引数 `--all` で明示して動かす。job は `oe vitals --all --write-latest` を打つ。引数も `OE_BOARD_FILE` も `OE_VITALS_LEASE_ID` も無いときの動き（「統括を特定できません」と出して何もしない）は変えない。手で `oe vitals` を打ったときに知らせや記録が動き出さないようにし、既存の試験（`tests/test_oe_vitals.sh` の [7]）をそのまま通すためである（設計SO の指摘）。`--write-latest` は `--all` と組でだけ受け付ける。
- 列挙の正本は lease の記録にする。席の宣言は、engine がファイル名の既定を持たないので、`.oe/` 直下と `.oe/supervisors/*/` を探すにはファイル名の決まりを新しく作る必要がある。lease は統括が席に着くとき（`oe register root`）に作られ、ワークスペースと名前を持つ。
- 統括を足すと lease が開き、次の走査から見張られる。launchd は触らない。交代（retire）では lease は閉じず、前任の generation に `retired` の印が付き、同じ lease が後継の generation で続く（`bin/oe-handoff` の `_lease_retired_by_proc`）。統括を交代なしでやめるときは、lease を `oe lease close` で閉じると次の走査から外れる。閉じずに終えた統括は、binding のプロセスが無いので death を1回だけ知らせ（seen が binding ごとに抑える）、以後は黙る。どちらの場合も launchd のコマンドは要らない（初版は「retire で lease が閉じる」と書いていたが誤りで、設計SO の指摘で直した）。
- 1人を見る走査（`OE_BOARD_FILE`・`OE_VITALS_LEASE_ID`）は、いまの動きのまま残す。既存のテストと、1人だけを見て確かめたいときのためである。job はこれを使わない。
- 全員を見る走査は、lease の経路だけで判定する。席の宣言のペインで判定する逃げ道（いまの1人を見る走査にある）は使わない。ペインの番号だけで本人とみなす経路を全員に広げないためである（#506 の穴・代替探索の指摘）。
- 統括ごとの拍動は、その統括の lease のいまの generation の session_id（か、lease と generation の一致）で選ぶ。tmux サーバの pid は、走査が既定でつながるサーバのものでなく、候補の sidecar が自分で書いた `server_pid` のうち生きているものを使う。いまの1人を見る走査は既定のサーバの pid だけで絞るので、別のサーバで動く統括の拍動は見つからない（代替探索の指摘・いまの手元はサーバが1つ）。
- 拍動の候補は、sidecar の lease_id と generation が lease と一致するもの、または sidecar の session_id がいまの generation の session_ids にあり、sidecar の lease_id と generation が書かれていれば lease と食い違わないものに限る。同じ時刻で分かれたかの判定は、ペインの番号だけでなく、サーバの pid とペインの組で見る。床の sidecar（`floor` の印つき。会話の ID が分かる前にペインを引くために書く仮の拍動で、文脈の使用量を持たない）は、文脈の使用量の判定にも、「拍動が見つかった」にも数えない。床しか無い統括は「拍動が見つからない」として `blind` の時計を進める。`oe-send` は statusLine と関係なく床を書き直すので、床を数えると、文脈を1度も見られない統括の `blind` が出なくなる（`bin/oe-send` の185行付近・設計SO の3回目の指摘）。いまの探し方は session_id が合えば sidecar の generation を見ず、分かれたかをペインの番号だけで見る（`lib/heartbeat-resolve.sh` の46・73・80〜82行・設計SO の指摘）。この選び方は、同じ `lib/heartbeat-resolve.sh` に新しい関数として足し、探し方の決まりを1つのファイルにまとめる今の形（同じファイルの2行目）を保つ。
- 拍動を探すときの「いま」の時刻を、走査の始めでなく、sidecar を読み終えたあとに取る。読んだ sidecar はどれも読む前に書かれたものなので、同じ時計なら「未来の拍動」にならない。拍動の古さもこの時刻で測る。試験は新しい `OE_VITALS_LOOKUP_NOW_EPOCH` でこの時刻を固定できるようにし、走査の始めの時刻（`OE_VITALS_NOW_EPOCH`）とは別に決められるようにする（陽性対照を組むため・設計SO の2回目の指摘。初版の「探す直前に取る」では、今の関数がディレクトリの約1700個の sidecar を読むあいだに同じ窓が残る・`lib/heartbeat-resolve.sh` の63行）。いまは走査の始めの時刻（`bin/oe-vitals` の191行）を探し方に渡し、それより新しい拍動を「未来の拍動」として捨てる（`lib/heartbeat-resolve.sh` の77行）。走査のあいだに statusLine が sidecar を書き直すと、その統括の拍動は1つしかないので、まるごと見つからなくなる。手元の1人分の走査は約5秒かかり、全員を見ると窓は人数分に広がる。いまの job のログの「拍動が見つからない」（1493行）の原因の候補である（設計SO の指摘。原因かどうかは確かめていない）。直したあと、見つからない割合が下がるかを `latest.json` で見る。
- 判定の結果は統括ごとに次のどれかにする: 健全・context（閾値を超えた）・death（binding のプロセスが無いと確かめた）・拍動が古い（プロセスは生きているが、最後の拍動が判定の窓より古い。経過つき）・拍動が見つからない（理由つき。候補なし・同じ時刻で別のペインに分かれた・サーバが生きていない）・判定できない（binding が無い・lease が読めない）。「拍動が古い」は知らせない。統括が入力を待って止まっているあいだは statusLine が描き直されず、拍動が古くなるのがふつうで、そのあいだ文脈の使用量も増えないためである。いまの1人を見る走査も、生きていて拍動が古いときは何もしない（`bin/oe-vitals` の冒頭の注記の32行）。`latest.json` と `vitals-freshness` の詳細に経過を出して見えるようにする（設計SO の2回目の指摘で、判定の種類として明示した）。いまは「拍動が見つからない」の理由を捨てて「候補なし」と同じに扱っている（`oe_hb_pane_for` の rc 3 を Codex のレーンが合成データで確かめた）。
- death を知らせる直前（いくつかの知らせを1つにまとめるときは、まとめて送る直前）に lease を読み直し、まだ開いていて generation と binding が同じであることを確かめる。走査のあいだに交代が進み、前任が正常に終わったのを death と取り違えないためである（代替探索の指摘）。
- 置き直しの直後の最初の走査（DJ-5 の印があるとき）では、binding のプロセスが無いまま開いている lease（いま1件）を、個別の death の知らせにせず、DJ-5 の「置き直した」の知らせの中に「開いたまま落ちている統括 N 人」として載せ（統括の名前も、まとめた知らせと同じく5件まで本文に並べる）、seen に記録する。監視を始める前からの積み残しと、始めたあとに起きた死を分けるためである（代替探索の指摘）。以後に死んだ統括は、いまの決まりどおり個別に1回知らせる。積み残しに数えるのは、印を書いた時点で binding のプロセスが無かった binding だけで、その lease_id・generation・binding（pid と開始時刻）の組の一覧を印に入れる。印を書いたあとに同じ lease を後継が引き継ぎ、その binding が死んだときは、組が違うので個別に知らせる（設計SO の4回目の指摘で、lease_id だけから組に直した）。印が消えずに残っていても、印を書いたあとに死んだ統括は個別に知らせる（設計SO の3回目の指摘）。印は前の job を外したあと、`bootstrap` の前に書くので、読み込んだときの1回目の走査（`RunAtLoad`）がこれを受け持つ（DJ-3・設計SO の指摘）。
- ほかの案:
  - 同じワークスペースだけを見る（ワークスペースごとに job）。issue 本文の文言に近いが、ほかのリポジトリの統括（いま5人）には job が無いままで、ワークスペースを足すたびに job を足す工程が残る（自動で足すなら、ワークスペースが消えたときの片付けも要る）。
  - lease ごとに job を1本、席に着く verb と退く verb が launchd に足し引きする（代替探索で出た案）。人の手は要らないが、launchd を書き換える回数が統括の出入りのたびになり、片付け漏れの job が残りうる。1本の job なら launchd を書き換えるのは置き直しのときだけである。
  - 起動の仕組みが子のプロセスの終了を待ち、statusLine が閾値を超えた時点でイベントを出す（代替探索で出た案）。閾値を最初に知る書き手と、終了を直接見られる起動側に判定を分ける案で、走査の周期より早く知らせられる。ただし統括の起動の仕方と statusLine を変えることになり、この issue（1本の job で全員を見る）の範囲を超える。follow-up の候補として残す。
  - 別のホストが期限を見る、owner の画面が対応待ちの一覧を持つ（代替探索で出た案）。Mac や WezTerm が止まっても気付ける・画面を閉じていた間の異常を後から確かめられる、という利点があるが、外のサービスか新しい画面が要る。この issue では採らない。
- lease を持たない統括（`oe register root` が lease を作れなかった統括。lease の作成は best-effort で、作れなくても登記は続く）は、全員を見る走査では見つからない。`oe register root` が、自分の lease があり、いまの generation の binding が自分のプロセスであることを確かめ、そうでなければ「この統括は見張られない」と出す（DJ-4）。

### DJ-2 plist の正本の置き場と、plist が指す先（GATE 3 の問い2 の一部）

- 正本は `projects/orchestration-engine/launchd/com.stlwolf.oe-vitals.plist.template` に置く（`oe-confirm` のひな形の隣）。置き換えるのは `__HOME__` だけにする。
- plist が指す先は `__HOME__/bin/oe` と引数 `vitals`・`--all`・`--write-latest` にする（推奨）。`~/bin/oe` は sync（`sync-bin.sh`）が正本のチェックアウトへ張る入口で、verb は `oe <verb>` で呼ぶ決まり（#605）に合う。plist にリポジトリのパスを焼かないので、job を置き直す仕組みがどのチェックアウトから動いても、plist が worktree を指すことは無い。`~/bin/oe` 自体が worktree を指す事故は #675 の範囲である。
- label は `com.stlwolf.oe-vitals` のままにする。いまの job と同じ label なので、移行は置き換えで済み、古い job が残らない。
- `PATH` は `/opt/homebrew/bin:__HOME__/bin:/usr/bin:/bin`、15分ごと（`StartInterval` 900）、読み込んだときに1回動かす（`RunAtLoad`）、ログは `__HOME__/.claude/state/oe-vitals/cron.log`。いまの job と同じ値である（`launchctl print` で確かめた。初版は `PATH` の順を `oe-confirm` のひな形の順で書いていた・設計SO の指摘）。`HOME` は launchd が渡す（いまの job が拍動の置き場を `HOME` から決めて読めている）。`OE_EVENT_DIR` などの置き場の上書きは plist に書かず、job と対話の側（`oe-selfcheck`）が同じ既定の置き場を読むようにする。
- launchd は job の環境に `XPC_SERVICE_NAME`（job の label）を入れる（いまの job の `launchctl print` の `environment` で確かめた）。走査はこれを読み、launchd から動いた走査かを `latest.json` に記録する（DJ-5）。
- ほかの案: `oe-confirm` と同じく `__HUB_ROOT__/projects/orchestration-engine/bin/oe-vitals` を指す。置き直す仕組みが本体のチェックアウトの場所を知る必要があり、worktree から動くと worktree のパスを焼く。

### DJ-3 job を置く仕組み（GATE 3 の問い2）

engine の冪等なコマンドで job を置き直し、交代の verb（`oe handoff take`）が最後に自動で呼ぶ（推奨）。

- 置き直しの処理を lib（`lib/launchd-job.sh`）に置き、`oe vitals --install` で呼べるようにする。処理は次のとおりである。
  1. 本物の launchd に触ってよいかを確かめる（下の「本物の launchd の守り」）。駄目なら、plist も書かず、`launchctl` も呼ばずに、理由を1行出して終える。
  2. 先に確かめる: ひな形から作った plist が `plutil -lint` を通ること、`~/Library/LaunchAgents` とログの置き場のフォルダがあること（無ければ作る。launchd はログの親フォルダを作らず、無いと job が起動しない・`oe-confirm` のひな形の注記）、job と同じ環境（`env -i` で `HOME` と plist の `PATH` だけを渡す）で `~/bin/oe vitals --probe` が終了コード0で新しい作りの印を返し、`jq` と `wez` がその `PATH` で見つかること。`--probe` は何も読まず何も書かずに作りの印を出すだけの新しい引数で、古い `oe-vitals` は知らない引数として終了コード2で止まる（`bin/oe-vitals` の146行）。どれかが駄目なら、いまの job に触れずに止まる。マージの前は `~/bin/oe` が古い master を指すので、ここで必ず止まる。新しい plist が古い `oe-vitals` に `--write-latest` を渡して見張りが止まる形を、手順の中で起こさない（設計SO の指摘）。
  3. 何もしないかを決める: 次の3つがそろえば何もしない。手元の plist の中身がひな形から作ったものと同じ。置き直しを終えたときに残す記録（読み込ませた plist の中身の要約値）が、ひな形から作ったものと同じ。`launchctl print gui/<uid>/com.stlwolf.oe-vitals` が終了コード0で、その `program` と `arguments` がひな形と同じ。`launchctl print` の終了コードが113（job が無い。手元で確かめた）なら、読み込まれていないとして置き直す。それ以外の0でない終了コードや、出力から `program` と `arguments` を読めないときは、置き直さずに「読み込みの中身を確かめられない」と出す。要約値の記録は読み込ませて確かめたあとにだけ書くので、`mv` のあと読み込ませる前に止まった場合や、`PATH` や間隔だけが変わったひな形でも、次の置き直しが差を見つける（設計SO の2回目の指摘）。走査の記録が古いこと（DJ-4）だけでは置き直さない。古さの原因は、置き直しで直る故障とは限らないためである（代替探索の指摘）。
  4. 置き直す: ロックを取り、取ったあとに手順3の確かめ（手元の plist・要約値の記録・`launchctl print`）をやり直す。ロックを待つあいだに別の置き直しが済んでいれば、ここで何もしないと分かる。ロックの前の確かめの結果で動くと、別の実行が正しく置いた job を、後から来た実行が外しうる（設計SO の3回目の指摘）。手元の plist があり、ひな形から作ったものと違うときだけ、それを `.bak` に写す。手元の plist が既にひな形から作ったものと同じとき（前回の置き直しが途中で止まった場合）は、残っている `.bak` を上書きしない。初めて置くときは `.bak` は無い。同じフォルダの一時ファイルに書いて `mv` で置き換える。読み込まれていれば `launchctl bootout` で外し、`launchctl print` の終了コード113で外れたことを確かめる。そのあとで DJ-5 の「置き直した」知らせの印（識別子・書いた時刻・積み残しの binding の一覧）を書き、印を書けなくても止まらずに`launchctl bootstrap` で読み込ませ、`launchctl print` で読み込まれたことを確かめる。印を書けなかったときは「置き直した」の知らせが出ないことを結果に出す。印は知らせのためのもので、前の job を外したあとに印のために止まると見張りが途切れるためである（設計SO の4回目の指摘）。印を `bootout` の前に書くと、前の job（移行のあとの置き直しでは同じ label・同じ `--write-latest` の job）の走査が印を受け持ち、そのあと `bootstrap` が失敗して戻すと、知らせが事実と食い違う（設計SO の3回目の指摘）。`bootout` の直後の `bootstrap` が失敗したら、1秒待って1回だけやり直す（直後に失敗することがあるという指摘で、確かめてはいない）。
  5. `bootstrap` が（やり直しのあとも）失敗したら、印を消し、`.bak` を戻して読み込ませ（前の job に戻す）、失敗として報告する。`.bak` が無ければ（初めて置いたとき）、置いた plist を外し、「見張りの job が無い」と報告する。戻す処理も失敗したら、「見張りの job が読み込まれていない」と目立つ形で出し、`.bak` を残す。`bootstrap` が成功したあとに `launchctl print` での確かめだけが失敗したときは、戻さずに「読み込みを確かめられない」と出す。`bootstrap` が成功した時点で job は読み込まれ、`RunAtLoad` の走査が印を受け持って「置き直した」と知らせうるので、そのあとで前の job に戻すと、知らせが事実と食い違う（設計SO の2回目の指摘）。読み込ませて確かめたら、要約値の記録を書く。古い job を外したまま見張りが途切れる形を、黙って残さない（代替探索と設計SO の指摘）。
  6. 結果を1行で出す。読み込んだことは、job が動いたことを意味しない（`oe-confirm` のひな形の注記）。job が動いたことは、最初の走査が `latest.json` に印の識別子を書いたことで確かめる（DJ-4・DJ-5）。
- 呼ぶ場所は `oe handoff take` が成功で終わるすべての出口と、`oe vitals --install` にする。take の出口には、席を取り終えた最後のほかに、席の宣言が既に自分を指していて早く終わる出口（`bin/oe-handoff` の659〜672行の `report_and_exit 0`）と、既に root として登記されていて登記の段を飛ばす場合がある。置き直しに失敗して take を打ち直すと早く終わる出口を通るので、ここでも呼ばないと置き直しが二度と走らない（設計SO の2回目の指摘）。take は best-effort で呼び、置き直しに失敗しても席を取ることは止めず、結果を出力に出す（「確かめられなかったこと」に入れる）。統括は交代のたびに take を打つので、job が消えても、ひな形が変わっても、次の交代で戻る。
- `oe register root` は置き直さず、job が読み込まれているかと鮮度を読んで出すだけにする（DJ-4）。job は1本で全員を見るので、統括が席に着くたびに置く必要は無い。初版は register root からも呼ぶとしていたが、既存の試験（`tests/test_oe_register.sh`）が本当の `HOME` のまま register root を成功させており（85・125・147・199行。`HOME` を一時ディレクトリにするのは222行から）、試験が本物の launchd に届く穴になる。take は登記の段で register root を呼び、その出力を捨てる（`bin/oe-handoff` の973行）ので、register root から呼ぶと take の中で置き直しが2回起き、1回目の結果が見えない（設計SO の指摘）。job がまだ無い新しい Mac では、最初の統括が席に着いたときに register root が「見張りの job が無い。`oe vitals --install` を打つ」と出し、統括（AI）が打つ。owner の手の工程にはしない。
- **本物の launchd の守り**: `launchctl` は `HOME` に関係なく本物のユーザーの launchd を書き換える。置き直しは、差し替えの口（`OE_LAUNCHCTL`）で偽物が渡されているかで2つの形に分ける。どちらの形でも、守りに当たれば plist・`.bak`・印・要約値の記録のどれも書かず、`launchctl` も呼ばない。
  - 偽物が渡されているとき（試験の形）: 次のすべてを満たすときだけ進む。uid が0でない。`HOME` が使える値で（`_oe_home_usable`）、その物理のパスが本当の家のディレクトリの物理のパスと**違う**。`OE_LAUNCHCTL` の物理のパスが本物の `launchctl`（`/bin/launchctl`）でない。plist の置き場（`HOME` の下の `Library/LaunchAgents`）と見張りの記録の置き場（`OE_EVENT_DIR` の下）の物理のパスが、どちらも `HOME` の物理のパスの下にある（設計SO の3回目の指摘。差し替えの口に本物を渡したときや、`OE_EVENT_DIR` だけ本物を向いたときに止める）。偽物を渡しても `HOME` が本当の家のままなら止まる。plist の置き場は `HOME` から決まるので、偽物を渡しただけでは本物の `~/Library/LaunchAgents` に書いてしまうためである（設計SO の2回目の指摘。初版の守りは、偽物があれば守りをすべて外していた）。
  - 偽物が渡されていないとき（本物の形）: 次のすべてを満たすときだけ進む。
    - 実行しているユーザーが root でない（uid が0でない）。
    - `HOME` が使える値で（`_oe_home_usable`）、物理のパス（`pwd -P`）が、そのユーザーの本当の家のディレクトリ（`~<ユーザー名>` で引く）の物理のパスと同じである。`HOME` が一時ディレクトリの試験はここで止まる。
    - いま動いている engine の場所の物理のパスが、`~/bin/oe` が指す engine の場所の物理のパスと同じである。worktree の engine を直に動かした試験や手の操作はここで止まる（設計SO の指摘で足した）。worktree の中で `~/bin/oe` を打つと本体のチェックアウトの engine が動くので、ここでは止まらないが、そのときに置かれるのは本体の engine のひな形である。
    - `OE_EVENT_DIR` が上書きされていない。job は既定の置き場で印を探すので、上書きした置き場に印を書くと job が見つけられないためである（設計SO の2回目の指摘）。
- **試験の側の守り**: 偽物の `launchctl`（`tests/fixtures/fake-launchctl.sh`）は、呼ばれた引数を記録し、既定では終了コード1を返す。試験の場合ごとに、筋書きのファイル（`FAKE_LAUNCHCTL_SCRIPT`）で、`print` の出力と終了コード（0・113・読めない出力）と、`bootout`・`bootstrap` の成否を決められるようにする。成功・戻す・読み込まれている中身が違う、の場合はこれで組む（設計SO の2回目の指摘。既定のまま終了コード1を返すだけの偽物では、受入の成功の場合を組めない）。take を通る試験のファイル（`test_handoff_take.sh`・`test_lease_handoff.sh`・`test_multi_supervisor.sh`。`test_oe_entry_identity.sh` がこれらを入口越しに回し直す）、register root を通る試験のファイル（`test_oe_register.sh`・`test_lease_writers.sh`。新しく足す `launchctl` の読み出しに届くため・設計SO の3回目の指摘）と `test_oe_vitals.sh` は、ファイルの冒頭で `OE_LAUNCHCTL` に偽物を渡す。偽物を渡すファイルの一覧の正本はここで、I1-1 はこれに従う。`test_oe_vitals.sh` は `HOME` を差し替えていない（`HOME` を扱うのは288行の `env -u HOME` だけ）ので、`--install` の場合は一時ディレクトリの `HOME` を渡したサブシェルで回す。偽物は、置き直しの呼び出しを足すステップより前に入れる。
- 本物の形の守りは、判定だけを返す関数（入力は uid・`HOME`・本当の家・動いている engine の場所・`~/bin/oe` の指す先・`OE_EVENT_DIR`）として試験する。偽物を渡さず本当の `HOME` のまま置き直しを呼ぶ試験は書かない。本体のチェックアウトで試験を回すと、engine の場所の守りが通ってしまうためである（設計SO の3回目の指摘）。
- 新しく足す `launchctl` の読み出し（register root と take の表示の `launchctl print`）も `OE_LAUNCHCTL` を通す（偽物を渡すファイルは「試験の側の守り」の一覧にある）。今の `oe_hs_watchdogs`（`lib/handoff-state.sh` の292行）は本物の `launchctl list` を直に読むが、読むだけで書き換えないので、この issue では変えない。そのため take の試験の出力の一部は手元の Mac の状態で変わりうる（今もそうである）。
- 2人の統括がほぼ同時に交代すると、置き直しが重なりうる。中身が同じなら何もしないので、重なるのは plist が変わった直後だけである。置き直しはロック（`mkdir` のロックに、持ち主の pid と取った時刻を書く）の中で行い、取れなければ待たずに飛ばす（次の交代で置き直す）。持ち主の pid が生きていないロックは取り直す。持ち主の pid が生きていれば、取ってからの時間にかかわらず取り直さずに飛ばし、120秒を過ぎていればそのことを出す（設計SO の2回目の指摘。時間だけで取り直すと、生きている持ち主と置き直しが重なる）。lease の lib のロックは、待つ繰り返しの中でだけ古いロックを取り直すので、待たずに飛ばす形でそのまま使うと、古いロックが残ったまま置き直しが永久に飛ぶ（`lib/lease.sh` の95〜112行・設計SO の指摘）。
- ほかの案:
  - sync に launchd の target を足す。hub の方針「重要な設定は hub に正本を置き、sync で当てる」に素直に合う。ただし sync は owner が手で打つコマンドで、打たない限り job は置かれない。また sync を worktree から動かさない決まりがあるので、sync の側の置き直しは試験で確かめにくい。正本を hub に置き、手で書き換えないという方針の芯は、推奨の案でも満たす（正本はひな形で、置き直しが差を見つけて直す）。
  - 両方（engine のコマンドを主にし、sync からも呼ぶ）。sync を打ったときにも置き直せるが、呼ぶ場所が増えるだけで、統括の出入りで置き直す推奨の案に足すものが少ない。
  - `oe-confirm` の job に見張りを合わせて1本にする（代替探索で出た案）。常駐は1本で済むが、届いたかを見る検知器と統括の生死を見る検知器が混ざり、`oe-confirm` の作りを変えることになる（issue は `oe-confirm` を一覧に載せるだけとしている）。
  - 常駐の変更を、配布元（sync）の1か所に寄せて直列にする（Codex のレーンの指摘）。`~/bin/oe` の張り替えと job の置き直しが同じ場所で起きる利点があるが、sync は人が打つので、統括の出入りで自動に置き直す形にならない。直列化は推奨の案のロックで受ける。
- `~/bin/oe` が指す先は固定されず、sync を打ち直すと job が動かす版も変わる（Codex のレーンの指摘）。plist には版を焼かない作りなので、版は `latest.json` に記録する（DJ-4）。`~/bin/oe` が worktree を指す事故は #675 で止める。

### DJ-4 job が実際に動いている記録と、それを読む主体（GATE 3 の問い3）

- **記録**: job は `--write-latest` を付けて動き、走査のたびに `${OE_EVENT_DIR}/oe-vitals/latest.json` を一時ファイルと `mv` で置き換える。`latest.json` を書くのは launchd から動いた走査（`XPC_SERVICE_NAME` が job の label と同じ）だけにする。手で `--write-latest` を付けた走査は `latest.json` を書かず、書かなかったことを出す。手で打った走査が記録を新しくすると、止まった job を `vitals-freshness` が ok と見てしまうためである（設計SO の3回目の指摘）。試験は `XPC_SERVICE_NAME` を渡して launchd からの走査を組む。中身は、走査を始めた時刻と終えた時刻・動かした engine の版（`oe-vitals` のあるチェックアウトの commit）・launchd から動いたか（`XPC_SERVICE_NAME` が job の label と同じか）・直近に受け持った置き直しの印の識別子・開いている統括の数・統括ごとの判定（DJ-1 の5つ。lease_id・generation・binding を完全な形で持つ。拍動が見つからないときは理由と、直近2時間の走査のうち見つからなかった回数）・最後に知らせを出した時刻と題と終了コードである。`oe-confirm` の `latest.json` と同じ形の考え方である。ログ（`cron.log`）にも走査ごとに時刻の行を1行出す（いまはログに時刻が無い）。
- **書かない場合**: `OE_VITALS_NOTIFY=0` のときは、seen・`blind` の記録・`latest.json`・印・ロックのどれも書かない（いまは seen だけを書かない・`bin/oe-vitals` の472〜473行）。マージの前の実物の確かめ（I1-6）が本物の置き場に何も残さないようにするためである（設計SO の指摘）。`--write-latest` の無い `--all` は、知らせと seen は今の1人を見る走査と同じに扱い、`latest.json`・印・`blind` の記録は書かない。
- **読む主体**（job 自身には置かない・knowledge item `01KZVHE0KJ12W3NG6A4R0WSWS4` の教訓）:
  - `oe-selfcheck` に `vitals-freshness` の検査を足す。`watchdog-freshness`（`oe-confirm` の鮮度）と同じ3値で、記録が無ければ indeterminate、走査が古ければ broken、新しければ ok にする。古いとみなす上限は 2700 秒（15分の3回分）にする。拍動が見つからない統括と、直近2時間で半分以上の回に見つからなかった統括がいれば、ok でもその数を詳細に出す。
  - `oe handoff take` は、いま「oe-vitals の最終走査は確かめられていない」と出している箇所（`bin/oe-handoff` の750〜752行）を、`vitals-freshness` の結果に置き換える。この段は席を取る前に走るので、置き直しはここでなく take の最後で行い、その結果も出す（DJ-3）。置き直すのは中身が違うか読み込まれていないときだけである。
  - 記録が古いときは、take も register root も、`launchctl print` を読んで（書き換えない）、読み込まれているか・最後の終了コード・`cron.log` を最後に書いた時刻を並べて出す。読み込まれていなければ、take の最後の置き直しが直す。読み込まれていて古いなら、置き直さずに「見張りが黙っている疑い」として出す（原因を判別できないまま入れ替えない）。
  - `oe register root` は、置き直さずに、job が読み込まれているかと `vitals-freshness` の結果を出し、自分の lease といまの generation の binding が自分のプロセスかを確かめる（DJ-1）。
- **拍動が見つからない統括を黙らせない**: 全員を見る走査は、lease の経路だけで判定するので、いまの job で見えている「拍動が見つからず判定しない回」が全員に広がる（代替探索の指摘）。DJ-1 の「いま」の時刻の直しで減ることを見込むが、確かめてはいない。そこで、同じ統括（lease と generation の組）で拍動が見つからない状態が窓（30分）より長く続いたら、owner へ「見張れていない統括がいる」と1回知らせる（新しい種類 `blind`）。sidecar を書かない統括（statusLine を差し替えた統括や、Codex で動く統括）も、ここで1回知らせる。最初に見つからなかった時刻は seen と同じ置き場の小さなファイルに持つ。見つかったり見つからなかったりする統括は知らせず、`latest.json` の回数と `vitals-freshness` の詳細で見えるようにする（設計SO の指摘。途切れ途切れの見落としまで知らせると数が読めないので、知らせは続いた場合に限る）。原因の調べと直しは follow-up にする。
- 届かない穴（開示）: job が止まったことに気付くのは、次の交代・統括の着席・`oe selfcheck` を打ったときである。交代のあいだに job が止まると、次の交代まで気付かない。常に自動で拾うには、別の常駐（`oe-confirm` の job）か statusLine が鮮度を読む形が要るが、どちらもこの issue の範囲の外の仕組みを変えるので follow-up にする。
- ほかの案:
  - `launchctl print` の実行回数と最後の終了コードで job の沈黙を見る（代替探索で出た案）。読み込まれているかは分かるが、最後に動いた時刻は出ないので、鮮度は `latest.json` で見る。`launchctl print` は、読み込みの確かめ（DJ-3）と、古いときに並べて出す材料に使う。
  - 記録が古く、job が読み込まれていて最後の終了コードが0なら、`launchctl kickstart` で job を動かし直す（設計SO で出た案）。止まった job を自動で戻せるが、古さの原因が分からないまま launchd を書き換えることになる。この issue では出すだけにし、follow-up の候補にする。

### DJ-5 「知らせが届く」を何で確かめるか（GATE 3 の問い4）

- 確かめる段を3つに分ける。
  - 試験: `wez` を偽物にして、統括ごとに題と本文が正しく渡ることを見る（いまの試験と同じ形）。
  - job の記録: 知らせを出すたびに、時刻・題・`wez notify` の終了コードを `latest.json` に残す。終了コード0は、`wez notify` が送り出せたことまでを表す。user-var をペインに書けなかったときの `send-text` の経路でも0を返すので（`projects/wezterm-ai-mode/lib/notify.sh` の78〜84行）、受け手まで届いたことは表さない（設計SO の指摘で直した）。
  - 実物: WezTerm の受け手は届いた知らせをログ（`~/.local/share/wezterm/wezterm-gui-log-<pid>.txt`）に `ai_notify: <題> - <本文>` の1行で書く。launchd の job から出した知らせがこのログに出れば、WezTerm の受け手まで届いている。toast が画面に出たことは、owner が1回見て確かめる。
- 移行のときに、launchd の中から1回の知らせを出す（推奨）。job を置き直すとき（DJ-3 の手順4・前の job を外したあと、`bootstrap` の前）に、識別子（置き直した時刻と短い乱数）・書いた時刻・積み残しの binding の一覧を書いた印を残す。走査は、走査を始めた時刻より前に書かれた印だけを受け持つ（走っている途中の走査が、あとから書かれた印を受け持たないようにする）。印を受け持つのは、`--write-latest` の走査で、かつ launchd から動いたもの（`XPC_SERVICE_NAME` が job の label と同じ）だけである。手で打った `oe vitals` や、手で `--write-latest` を付けた走査は印を読まない（設計SO の2回目の指摘）。job は読み込まれた直後の1回目の走査（`RunAtLoad`）で印を見つけ、「見張りを置き直した（統括 N 人を見ている・開いたまま落ちている統括 M 人・識別子）」と知らせ、`latest.json` に識別子と launchd から動いたか（DJ-2）を書き、終了コード0なら印を消す。WezTerm のログにその識別子の行があり、`latest.json` に同じ識別子と「launchd から動いた」があることで、launchd の中から WezTerm の受け手まで届いたことを確かめられる（Codex のレーンの指摘で識別子を足した。`wez notify` は呼び手を区別しないので、ログの行だけでは launchd からとは言えない・設計SO の指摘で `latest.json` の記録と組にした）。あとでひな形が変わって置き直したときも1回出る。印を `bootstrap` のあとに書くと、読み込んだ直後の走査が印より先に動き、積み残しの lease を個別の death として知らせ、「置き直した」の知らせは次の走査（最大15分後）まで出ない（設計SO の指摘で順を直した）。
- 開示（この issue では直さない）: `wez notify` は、ペインの TTY に書けないときに、最初のペインへ `send-text` でコマンドを打ち込む経路を持つ（`projects/wezterm-ai-mode/lib/notify.sh`）。そのペインで Claude などシェル以外が動いていると、受け手まで届かず入力欄に文字が入りうる。また seen は送出が成功した時点で記録するので、届かなかった知らせは送り直されない。いまの `oe-confirm` の知らせも同じ経路で、WezTerm のログでは届いていた。
- ほかの案:
  - 終了コードだけを記録する。WezTerm まで届いたかは分からない。
  - macOS の通知（`osascript`）を2つ目の経路として足す。確かめていない経路が増えるだけになる。
  - WezTerm の受け手に受領の記録を書かせる。`~/.wezterm.lua` は hub の外（dotfiles）なので、この issue では変えない。

### DJ-6 どの統括が閾値を超えたかを見分ける（GATE 3 の問い5）

- 知らせの題に種類と統括を入れる（例: `oe watchdog: context high · <ワークスペース名>/<統括の名前>`）。名前の無い統括は `名前なし` と書く。ワークスペース名はワークスペースのパスの最後の部分である。同じ名前のワークスペースが2つ開いていれば、親のフォルダの名前を前に足す。
- 本文に、ペイン・文脈の使用量・generation・拍動の鮮度と、lease_id の末尾6文字を入れる。名前の無い統括どうしや、同じ名前のチェックアウトでも、どの lease かを指せるようにするためである（Codex のレーンの指摘）。完全な lease_id・generation・binding は `latest.json` に残す。標準出力の行にも同じものを出す。
- 1回の走査で新しく知らせることが2件以上あれば、1つの知らせにまとめ、本文に1件ずつ並べる（tmux サーバが落ちて全員が一度に死んだときに、知らせが人数分並ばないようにする・代替探索の指摘）。本文は5件までにし、残りは「ほか N 件」と書く（`--write-latest` の走査なら、全件は `latest.json` にあると添える）。題は200文字までに切る。`wez notify` は題が500文字、本文が2000文字を超えると失敗するためである（`notify.sh` の194行と199〜200行・設計SO の指摘）。seen は1件ずつ記録する。
- `wez notify` は題と本文に `|` と制御文字を許さないので、`oe_sanitize_conversation` を通したうえで `|` を別の文字に置き換える。
- 知らせの文面には、ほかのリポジトリの名前（ワークスペース名）が載る。owner の手元の画面とログだけで、リポジトリには残らない。試験は架空の名前を使う。

### DJ-7 いまの job から新しい job への移行（GATE 3 の問い6）

- 移行は、PR のマージのあと、統括が行う。owner がコマンドを打つ工程は置かない。
  1. 統括が本体のチェックアウトを最新の master にする（いつもの手順）。`~/bin/oe` はそのチェックアウトを指したままでよく、新しい配布物は無いので sync は要らない（`./scripts/sync.sh --check bin` で確かめる）。
  2. 統括が `oe vitals --install` を1回打つ（次の `oe handoff take` でも同じことが起きる）。先の確かめ（DJ-3 の手順2）で `~/bin/oe vitals --probe` が通ることが、新しい作りが配られた印になる。いまの plist は `.bak` に写され、同じ label の新しい plist に置き換わり、launchd が読み直す。
  3. 確かめる: `launchctl print` の引数が `~/bin/oe vitals --all --write-latest` になっている。読み込んだ直後の走査（`RunAtLoad`）の `latest.json` が書かれ、置き直しの識別子・「launchd から動いた」・開いている統括の数（いまなら7）と各統括の判定がそこに出る。`oe selfcheck` の `vitals-freshness` が ok になる。WezTerm のログに「見張りを置き直した」の行が、同じ識別子つきで出て、owner が toast を1回見る。最初の走査まで終えたところを移行の成功とする（Codex のレーンの指摘）。
  4. binding のプロセスが無い lease は、個別の death でなく「置き直した」の知らせの中に人数で出る（DJ-1）。
  5. 結果を統括が #726 のコメントに残す。
- 戻し方（緊急の回避・人の手で打ってよい例外）: `.bak` を plist に戻して `launchctl bootout` と `launchctl bootstrap` を打つ。手順を decision と `bin/README.md` に書く。
- owner の承認: owner の手元の plist と launchd を engine が自動で書き換えることを、このゲート3 で承認してもらう。実装の段階（マージの前）は本物の launchd に触れない。マージの前に置き直しが走っても、`~/bin/oe` が古い master を指すので DJ-3 の先の確かめ（`--probe`）で止まり、いまの job は変わらない。マージの前の実物の確かめは、何も書かない走査（`OE_VITALS_NOTIFY=0` で `oe-vitals --all` と `--all --write-latest`。worktree の `oe-vitals` を直に呼ぶ）を本物の lease の記録に当てるところまでにし、本物の見張りの記録に何も足されていないことを確かめる（I1-6）。
- 試験は `HOME` を一時ディレクトリにし、`launchctl` を偽物にする（knowledge item `01KZKBS28N0D8JF7DKYF9MW56C` の教訓）。DJ-3 の守り（本物の形では uid・`HOME`・engine の場所・`OE_EVENT_DIR`、試験の形では `HOME` が本当の家と違うこと）と、試験の側の守り（偽物の `OE_LAUNCHCTL`）の両方で、試験から本物の `launchctl` と本物の `~/Library/LaunchAgents` に届かない形にする。
- 時刻の扱い: death の判定は、binding のプロセスの開始時刻を `ps` の `lstart` で比べる。`lstart` は時間帯（`TZ`）で文字が変わるので、job と対話の側で時間帯が違うと生きているプロセスを死んだと読む。いまの job のログには「プロセス=alive」が661行あり、食い違いは見えていない（設計SO の指摘・plist に `TZ` は書かない）。

### DJ-8 #506 との着手の順（GATE 3 の問い7）

この issue を先にし、#506 はそのあとで範囲を見直す（推奨）。

- #506 は、席の宣言の経路でペインの番号だけで照合し、tmux サーバが立ち直ったあとに別のペインを統括と取り違える件である。全員を見る走査は lease の経路（binding のプロセスと、拍動の session_id）で判定し、席の宣言の経路を使わないので、job の判定はこの不具合に当たらない。この issue のあと、#506 が残るのは1人を見る走査（`OE_BOARD_FILE`）だけになる。
- #506 を先にすると、この issue が組み替える `oe-vitals` の同じ箇所を先に直すことになり、ぶつかる。
- 全員を見る走査が #506 の穴を持ち込まないことを、試験で確かめる（Codex のレーンの指摘）。統括と同じペインの番号を、別の tmux サーバの別の会話の sidecar に持たせ、その会話の文脈の使用量が統括の判定にも知らせにも結び付かないことを見る。
- 代替探索は「拍動が見つからない穴（lease の経路）を先に直すべき」と指摘した。設計SO が原因の候補（探す時刻を走査の始めに固定している）を挙げたので、この issue でその時刻の取り方を直し（DJ-1）、DJ-4 の `blind` の知らせで黙らせない形にする。直したあとも見つからない分の原因の調べは follow-up にする。#506 とは別の穴である。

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
| 1人を見る走査（`OE_BOARD_FILE`・`OE_VITALS_LEASE_ID`）の判定と出力、引数なしの動き | 判定の処理を統括1人分の関数に移すが、1人を見る走査はその関数を1回呼ぶだけにし、出力の形を変えない。全員を見る走査は `--all` で明示し、引数なしの動きは変えない | 既存の `test_oe_vitals.sh`（引数なしの [7] を含む）・`test_multi_supervisor.sh`（M5）・`test_lease_handoff.sh` の vitals の場合が、変更の前後で bash 5 と bash 3.2 の両方で同じ件数で通る |
| 拍動を探す lib の関数（`oe_hb_pane_for` など。`oe-threads` と `lib/lease.sh` も使う） | 今の関数は変えず、全員を見る走査のための関数を足す（lease と generation の食い違いを除く・分かれたかをサーバとペインの組で見る）。探す時刻は新しい関数が sidecar を読み終えたあとに取る（試験は固定できる） | `test_lease.sh`・`test_oe_delegate.sh` と、`oe-threads` を通る試験の既存の場合が通る |
| seen のキー（二重の知らせを抑える） | context と death のキーの形は変えない。`blind` と「置き直した」の知らせ、最初の走査の積み残しの記録だけ新しいキーを足す。いまの seen に残っているキーはそのまま効く | 既存の seen の場合が通る。いまの seen のキーを入れた置き場で全員を見る走査を回し、同じ統括に二度知らせないことを見る |
| `oe register root` の成否と出力 | 置き直さない。job の状態と鮮度を読んで出すだけで、終了コードを変えない | `test_oe_register.sh` の既存の場合が通る。本当の `HOME` のままの既存の場合で、偽物の `launchctl` も本物も書き換えの呼び出しを受けない |
| `oe handoff take` の成否と出力 | 見張りの段は行を置き換えるだけ。置き直しは最後に best-effort で呼び、失敗しても終了コードを変えない | `test_handoff_take.sh` の既存の場合が通る。置き直しの結果（何もしない・置いた・止めた・失敗）が出力に出る場合と、既に root の場合を足す |
| `oe-selfcheck` のほかの検査と `--json` の形 | 検査を1つ足すだけ。配列の要素が1つ増える | `oe-selfcheck` を読む take の試験が通る |
| 本物の launchd と家のディレクトリ | DJ-3 の守り（本物の形と試験の形）と、試験の冒頭で渡す偽物の `launchctl` | GATE I1-0 で試験を回す前の本物の状態を取り、GATE I1-3 と GATE I1 で前後を比べる（比べるものは GATE I1-0 の決まり） |
| 本物の見張りの記録（`~/.claude/state/oe-vitals/` と、既定の `OE_EVENT_DIR` の下の `oe-vitals/`） | `OE_VITALS_NOTIFY=0` のときは何も書かない | I1-6 の前後で比べる（比べるものは I1-6 の決まり） |

## 確かめ方（issue の完了の条件ごと）

| 完了の条件 | 確かめ方 |
|---|---|
| 統括が2人いるワークスペースで、1本の job が2人の文脈の使用量をどちらも見て、閾値を超えた統括について owner へ知らせる | 試験: 一時ディレクトリの lease の記録に、同じワークスペースの統括2人（名前なしと名前あり）と別のワークスペースの1人を置き、名前のある統括だけ閾値を超える拍動にする。`--all` の走査で、3人とも判定の行が出て、知らせは名前のある統括の1件だけ、題にその名前が入る。陽性対照: 変更の前のコードに同じ足場を当てると、2人目が判定されないことで落ちることを出力で確かめる（knowledge item `01M00KCCHNMFPHP5HAGX2DZ1MK` の教訓）。実物: マージの前に、本物の lease の記録に何も書かない走査（`OE_VITALS_NOTIFY=0`）を当て、開いている統括が全員判定されることを見る |
| 統括を足すとき・やめるときに、人が launchd のコマンドを打たなくてよい | 試験: lease を開くと次の走査で判定され、`oe lease close` で閉じると外れる。交代（generation が進む）では後継の binding で判定が続く。閉じずに binding のプロセスが無くなった lease は death を1回だけ知らせる。そのあいだ偽物の `launchctl` が1回も呼ばれない |
| 見張りの job の登録が、人の手のコマンドなしに済む | 試験: `HOME` を一時ディレクトリにし、偽物の `launchctl` を渡して、`oe handoff take` の最後と `oe vitals --install` が plist を置き、`bootout` で前の job を外したあと、`bootstrap` の前に印を書く。2回目は何もしない。ひな形が変われば置き直す。手元の plist が同じでも読み込まれている中身が違えば置き直す。`--probe` が通らない（古い作りの偽物）なら何も変えない。`bootstrap` が失敗すれば印を消して前の plist に戻す。本物の形の守りは判定の関数で、uid・`HOME`・engine の場所・`OE_EVENT_DIR` のどれかに当たれば止まることを確かめる（偽物を渡さずに置き直しを呼ぶ試験は書かない）。試験の形の守りは、偽物を渡しても `HOME` が本当の家なら、plist も書かず `launchctl` も呼ばないことを確かめる。`oe register root` は置き直さず、job が無ければその旨を出す。実物: 移行（DJ-7）で統括が確かめ、#726 のコメントに残す |
| 方針の decision が入り、#671 の decision の8番を置き換えたことが、両方の文書から分かる | 文書: 新しい decision の `related` の `supersedes` と本文、#671 の decision の8番と「帰結」の注記 |
| engine の「人が手で打つ」手順の一覧が、PR か issue のコメントに残っている | 文書: #726 のコメントの表と、PR の本文からのリンク |

## 受入

- A1: `--all` の走査が、開いている統括の lease を全部判定し、閾値を超えた統括だけを、ワークスペース名と統括の名前の入った題で知らせる（I1-3 の試験・陽性対照つき）。加えて、I1-3 の試験で次を確かめる: 別の tmux サーバで動く統括の拍動を見つける。別のサーバの同じ番号のペインの会話を統括と取り違えない。lease や generation と食い違う sidecar を拍動として採らない。走査を始めたあとに書き直された sidecar も見つける（陽性対照: 変更の前のコードでは見つからずに落ちる）。拍動が見つからない理由（候補なし・同じ時刻で分かれた・サーバが生きていない）を分けて記録する。death の直前に lease を読み直し、交代が進んでいれば知らせない。1回の走査の新しい知らせが2件以上なら1つにまとめ、本文は5件までにする。置き直しの直後の最初の走査は、落ちたまま開いている lease を個別に知らせず「置き直した」の知らせに人数で載せる。知らせが失敗した回は seen を書かず、次の走査で送り直す。
- A2: 1人を見る走査と引数なしの判定と出力が変わらない（既存の試験が変更の前後で bash 5 と bash 3.2 の両方で同じ件数で通る）。拍動を探す今の関数を使うほかの試験（`test_lease.sh`・`test_oe_delegate.sh`）も同じ件数で通る。
- A3: `oe vitals --install` が冪等に job を置き直し、`oe handoff take` が最後に自動で呼び、失敗しても席を取ることを止めない。`oe register root` は置き直さない。先の確かめ（`--probe` を含む）で駄目なら今の job に触れず、`bootstrap` が失敗すれば印を消して前の plist に戻す。読み込まれている中身が違えば置き直す。記録が古いだけでは置き直さない。持ち主の pid が生きていないロックは取り直す。uid・`HOME`・engine の場所の守りのどれかに当たれば、plist も書かず `launchctl` も呼ばない。`HOME` が設定されていないときに `/Library` の下へ書かない。偽物の `launchctl` を渡しても `HOME` が本当の家なら書かない。`print` の終了コード113で置き直し、読めない出力では置き直さない。take を打ち直したとき（早く終わる出口）にも置き直す。前回が途中で止まったときに `.bak` を上書きしない。ロックを取ったあとに確かめ直す。印は前の job を外したあとに書く。本物の形の守り（`OE_EVENT_DIR` の上書きを含む）を判定の関数で試し、試験の形の守り（本物の `launchctl` を渡したとき・置き場が `HOME` の外のとき）で止まる（I1-2・I1-3・I1-4 の試験）。
- A4: `latest.json` と `oe-selfcheck` の `vitals-freshness` が3値で鮮度を出し、take と register root がそれを出す。古いときは `launchctl print` の材料を並べる。`latest.json` に置き直しの識別子と launchd から動いたかが入り、印は launchd から動いた `--write-latest` の走査だけが受け持つ（I1-3・I1-4 の試験）。
- A5: 拍動が見つからない状態が窓より長く続いた統括について、`blind` の知らせが1回出る。sidecar を1度も書かない統括でも出る。床の sidecar しか無い統括と、床が本物の拍動より新しい統括でも、床を拍動に数えない。生きていて拍動が古い統括は「拍動が古い」と判定し、知らせない。印を書いたあとに死んだ統括は、印が残っていても個別に知らせる。手で `--write-latest` を付けた走査は `latest.json` を書かない（I1-3 の試験）。
- A6: 試験をすべて回す前後で、GATE I1-0 で決めた本物の状態（`com.stlwolf.*` の plist の中身・2つの job の `program` と `arguments`・新しい名前のファイルが無いこと）が変わらない（GATE I1-3・GATE I1）。`OE_VITALS_NOTIFY=0` の走査が本物の見張りの記録に何も書かない（I1-3 の試験と I1-6）。
- A7: 新しい decision と #671 の decision の注記が入っている（I2-1）。
- A8: 「人が手で打つ」手順の一覧が #726 のコメントにあり、PR の本文から指している（I2-2）。
- A9: `shellcheck` が新しい警告を出さない。

## ステップ

### P1: worktree・episode の枠・参照を読む・いまの見張りを確かめる（完了・結果は episode の P1）

### P2: plan を書き、ゼロベースの代替探索と設計SO（強・3レーン・4回）を当て、採否を plan と episode に書く（完了・結果は episode の P2）

### P3: plan を commit して draft PR に載せ（本文は `Refs #726`）、GATE 3 の問いを `.oe/question-726-<n>.json` に書き、パスを統括へ送って止まる

### GATE 3: owner の plan 承認

### GATE I1-0: 試験を1つも回す前に、本物の状態を worktree の外（本体のチェックアウトの `tmp/726-vitals-single-job/`）に写して残す。比べるのは、いまの job が動いても変わらないものに限る: `~/Library/LaunchAgents/com.stlwolf.*.plist` の一覧と中身の要約値、`launchctl print` の `com.stlwolf.oe-vitals` と `com.stlwolf.oe-confirm` の `program` と `arguments`、見張りの記録の置き場に新しい名前のファイル（`latest.json`・印・ロック・`blind` の記録・要約値の記録）が無いこと。`cron.log` の更新時刻、`launchctl list` の pid と終了コードの列、ほかのアプリの plist は、いまの job や OS が動くだけで変わるので比べない（設計SO の2回目の指摘）。engine の試験をすべて回し、変更の前の件数を bash 5 と bash 3.2 の両方で残す

### I1-1: 試験の側の守り。偽物の `launchctl`（`tests/fixtures/fake-launchctl.sh`。呼ばれた引数を記録し、既定では終了コード1を返し、筋書きのファイルで振る舞いを決められる）を足し、DJ-3 の「試験の側の守り」の一覧のファイルの冒頭で `OE_LAUNCHCTL` に渡す。この時点では置き直しの呼び出しはまだ無い（1コミット）

### I1-2: `lib/launchd-job.sh`（ひな形から plist を作る・本物の形と試験の形の守り・先の確かめ・手元と要約値の記録と読み込まれている中身を比べる・`print` の終了コード113・ロック・`.bak`・印・置き換え・`bootout` と `bootstrap`・`launchctl print` で確かめる・戻す）と `launchd/com.stlwolf.oe-vitals.plist.template`、`oe-vitals` の `--probe`（先の確かめが使うので、ここで足す）。試験を新しい `tests/test_launchd_job.sh` に足す（`HOME` は一時ディレクトリ・偽物の `launchctl` の筋書きで成功・戻す・中身が違う・113・読めない・守りに当たる、の場合を組む）（1コミット）

### I1-3: `oe-vitals` の `--all`・`--write-latest`・`--install`（統括1人分の判定を関数に移す・lease の列挙・拍動を探す新しい関数と、sidecar を読み終えたあとの時刻・統括ごとの行・題と本文に統括を入れる・まとめた知らせ・`blind`・`latest.json`・ログの時刻の行・印を launchd から動いた走査だけが受け持って「置き直した」を知らせる・`OE_VITALS_NOTIFY=0` で何も書かない・「拍動が古い」の判定・床の sidecar を判定にも拍動の有無にも数えない・`latest.json` は launchd からの走査だけが書く）。試験を `tests/test_oe_vitals.sh` に足す（陽性対照を含む。`--install` の場合は一時ディレクトリの `HOME` のサブシェルで回す。知らせが失敗する場合は偽物の `wez` の終了コードで組む）（1〜2コミット）

### GATE I1-3: engine の試験をすべて回し、GATE I1-0 で残した本物の状態（GATE I1-0 で決めたもの）と比べて変わっていない。偽物の `launchctl` の記録に、意図した試験の呼び出しだけがある

### I1-4: `oe-selfcheck` の `vitals-freshness`、`oe register root` の表示（job の状態・鮮度・自分の lease と binding）、`oe handoff take` の見張りの段（`vitals-freshness` と、古いときの `launchctl print` の材料を出す）と、成功で終わるすべての出口での置き直し（席の宣言が既に自分を指して早く終わる出口と、既に root の場合を含む・結果を出す）。試験を `tests/test_oe_register.sh`・`tests/test_handoff_take.sh` と、`oe-selfcheck` の試験の置き場（無ければ新しいファイル）に足す（1〜2コミット）

### I1-5: `bin/README.md`（`oe vitals` の使い方・job の置き方・戻し方）と、`oe-vitals` の冒頭の注記（#671 の DJ-12 の段落を、この決定に合わせて直す）（1コミット）

### GATE I1: engine の試験がすべて、変更の前後で bash 5 と bash 3.2 の両方で同じ件数で通り（新しい場合を除く）、`shellcheck` が新しい警告を出さない。GATE I1-0 で残した本物の状態（GATE I1-0 で決めたもの）と比べて変わっていない。`HOME` を一時ディレクトリにしていない試験が、新しい記録の置き場（`oe-vitals/latest.json`・`LaunchAgents`）に書かないことを grep で確かめる

### I1-6: マージの前の実物の確かめ（何も書かない）: 本物の lease の記録に、worktree の `oe-vitals` を `OE_VITALS_NOTIFY=0` で、`--all` と `--all --write-latest` の2回、直に当てる。開いている統括が全員判定されることと、拍動が見つからない統括・拍動が古い統括の数を見る。`--install` は付けない。回す直前と直後に見張りの記録の置き場の一覧と中身の要約値を取り、`cron.log` を除いて同じで、新しい名前のファイルが無いことを確かめる（あいだにいまの job が動いて `seen` が変わったら、`cron.log` の時刻で分かるので回し直す）。結果を episode に写す

### I2-1: 新しい decision と、#671 の decision の注記（DJ-9）（1コミット）

### I2-2: 「人が手で打つ」手順の一覧（DJ-10）を #726 のコメントに置く

### GATE I2: A1〜A9 がすべて満たされている

### I3: 実装SO（強・2レーン）・PR を ready にする・Copilot 1ラウンド

### GATE I3: 実装SO の採否が episode にあり、Copilot の未返信が0件である

### I4: episode を閉じ、報告して止まる（マージ・移行・worktree の掃除・issue の close・sync はしない。移行は DJ-7 のとおりマージのあとに統括が行う）

## GATE 3 の問い

1. 見張る範囲を、開いている統括の lease の全員（ワークスペースを問わず1本の job）にしてよいか（DJ-1）。
2. job の正本をひな形にし、plist が `~/bin/oe vitals --all --write-latest` を指し、engine の冪等なコマンドが置き直して、`oe handoff take` が最後に自動で呼ぶ形にしてよいか（DJ-2・DJ-3）。owner の手元の plist と launchd を engine が自動で書き換えることの承認を含む。`oe register root` は置き直さず、状態を出すだけにする。
3. job の記録を `latest.json` にし、`oe-selfcheck`・take・register root が鮮度を読み、拍動が見つからない状態が続いた統括を `blind` として知らせる形にしてよいか。拍動を探す時刻の取り方を直すことを含む（DJ-1・DJ-4）。
4. 移行のときに launchd の中から「置き直した」の知らせを1回出し、WezTerm のログと `latest.json` と owner の目で届いたことを確かめる形にしてよいか（DJ-5）。
5. 知らせの題にワークスペース名と統括の名前を入れてよいか（DJ-6）。
6. 移行をマージのあとに統括が行い、binding のプロセスが無いまま開いている lease を、個別の death でなく「置き直した」の知らせに人数で載せる形でよいか（DJ-7・DJ-1）。
7. この issue を #506 より先にしてよいか（DJ-8）。
8. この plan で実装に進むか。

## ゲート3 のあとの変更

### H1（補正・I1・2026-12-08）: 「印」と「題」を、コードと文書では実装の名前と「タイトル」で書く

- 何を変えたか: この plan は、置き直したことをまだ owner へ知らせていないという記録を「印」、知らせの見出しを「題」と呼んでいる。どちらも登録された用語ではない（統括が実装の委譲の書面で伝えた owner の補足・2026-12-08。用語の置き場は #564）。承認した節の文は書き換えず、この plan の「印」は `reinstall-pending.json`（見張りの記録の置き場 `${OE_EVENT_DIR}/oe-vitals/` に置く、置き直したことをまだ owner へ知らせていないという記録のファイル）と、「題」は知らせの「タイトル」と読み替える。コードの注記・試験の名前・知らせの文・decision・README・#726 のコメントでは読み替えた語を使い、「印」「題」を部品の名前に使わない。DJ-3 の手順2の「新しい作りが配られた印」（`--probe` が返す文字列）は「作りを示す文字列」と書く。
- 級: 補正。語の置き換えだけで、step・要件・ゲート・終端・受入・設計判断の結論・範囲を変えず、新しい作業義務も足していない。
- 8項目を確かめた結果: ステップ節の見出しは1つも消えず、増えてもいない。各 step の要件の文・閾値・必須は変えていない。ゲートの項目は変えていない。終端（I4）は委譲の書面と同じ。受入の項目・閾値は変えておらず、固定文字列は語の読み替えだけで短くなっていない。owner が選んだ設計判断の結論は変えていない。範囲内の項目は範囲外へ移っていない。新しい結果・対応範囲・作業義務・設計判断の追加は無い。
- 変更前の版は承認した `62e3a6d`。この節を足した commit が変更後の版である。
