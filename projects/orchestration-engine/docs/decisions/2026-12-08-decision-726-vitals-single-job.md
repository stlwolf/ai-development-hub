---
id: "01M9AN0BTJ6AA65NSA6S9VR6PW"
title: "engine は人が手で実行する工程を仕組みに入れず、統括の見張りは1本の launchd の job が開いている統括の全員を見て、その job は engine のコマンドが登録し直す"
date: 2026-12-08
type: decision
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/726"
    reason: "本 decision が記録する owner の方針（2026-12-07）と plan の承認（2026-12-08）の issue"
  - type: supersedes
    ref: "projects/orchestration-engine/docs/decisions/2026-12-04-decision-671-multi-supervisor.md"
    reason: "置き換えるのは「決定」の8番（見張りは統括ごとに job を1本ずつ）と、「帰結」の「2人目を立てるときは、owner が見張りの job を1本足す」の1行だけである。ほかの決定は変えない"
  - type: derived_from
    ref: "projects/orchestration-engine/docs/plans/2026-12-07-plan-726-vitals-single-job.md"
    reason: "判定の材料。設計判断（見張る範囲から移行まで）・設計SO の採否・ゲート3 のあとの変更"
  - type: reference
    ref: "projects/orchestration-engine/docs/episodes/2026-12-07-episode-726-vitals-single-job.md"
    reason: "作業の記録。いまの job の確認・代替の探索・設計SO と実装SO の採否・試験と陽性対照・実物での確認"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/726#issuecomment-7515406873"
    reason: "engine の、人が手で実行する手順の一覧（決定1 の方針に照らした表と、直す候補の起票の案）"
  - type: future_hook
    ref: "https://github.com/stlwolf/ai-development-hub/issues/735"
    reason: "拍動が見つからない回のうち、拍動を探す時刻を直したあとも残る分の原因を調べる"
  - type: future_hook
    ref: "https://github.com/stlwolf/ai-development-hub/issues/506"
    reason: "1人を見る走査が、席の宣言のペインの番号で統括を取り違える件。全員を見る走査はこの経路を使わない。#726 を先に進めると owner が決めた"
  - type: future_hook
    ref: "https://github.com/stlwolf/ai-development-hub/issues/675"
    reason: "~/bin/oe が worktree を指す事故。job は ~/bin/oe を指すので、この事故はそこで止める"
tags: [orchestration, supervisor, watchdog, launchd, vitals, manual-steps, decision]
---

# engine は人が手で実行する工程を仕組みに入れず、統括の見張りは1本の launchd の job が開いている統括の全員を見て、その job は engine のコマンドが登録し直す

## コンテキスト

統括の見張り `oe-vitals` は、統括の文脈の使用量が閾値を超えたときと、統括のプロセスが死んだときに owner へ知らせる仕組みで、session の外の launchd の job が15分ごとに動かしている。#671 で同じリポジトリに統括を複数立てられるようにしたとき、見張りは統括ごとに job を1本ずつ動かし、統括を足すたびに owner が手元の launchd に job を足す形に決めた（#671 の decision の「決定」の8番）。2人目の統括を立てたが job は足されておらず、2人目は見張られていなかった（issue 本文・2026-12-07）。

owner は 2026-12-07 にこの形を取り下げ、「明示の指定が無い限り、人が手でコマンドを打つ仕組みは入れない。フローの中で自動で行う。どうしようもないときの手動の復帰と貼り直しは、緊急の回避として残す」とした。

子は plan に8つの問いを書き、owner は 2026-12-08 に判断ボードで8件とも推奨どおりに答えた（承認した plan は commit `62e3a6d`）。補足は2件あった。1つは、拍動が見つからない原因の残りを調べる follow-up の issue を作ること（#735 として起票された）。もう1つは、plan が job の再登録の記録を「印」、知らせの見出しを「題」と呼んでいたが、どちらも登録された用語ではないことである。コードと文書では、job の再登録の記録をファイル名 `reinstall-pending.json` で呼び、知らせの見出しを「タイトル」と書く（plan の「ゲート3 のあとの変更」節の H1）。

## 決定

各決定の末尾の括弧は、もとになった plan の節である。

1. **engine は、明示の指定が無い限り、人が手でコマンドを実行する工程を仕組みに入れない。** フローの中で自動で行う。例外は、どうしようもないときの手動の復帰（応答しない統括の復帰など）と貼り直し（送れなかった1行を手で貼るなど）で、緊急の回避として残す。この方針は engine 固有の決まりで、ハーネスの決まり（`canonical/rules`）には入れない。engine のいまの、人が手で実行する手順は #726 のコメントに一覧にし、直すものは別の issue にする。（owner の方針・plan の「この plan の範囲」節と「「人が手で打つ」手順の一覧」節）
2. **見張りは1本の job で、開いている統括の lease の全員を、ワークスペースを問わず見る。** job は `oe vitals --all --write-latest` を15分ごとに実行する。列挙の正本は lease の記録（`kind` が `supervisor` で開いているもの）にする。統括を足せば lease が開いて次の走査から見張られ、lease を閉じれば外れるので、統括の出入りで launchd を書き換えない。全員を見る走査は lease の経路（binding のプロセスと、いまの generation の拍動）だけで判定し、席の宣言のペインで判定する経路は使わない。1人を見る走査（`OE_BOARD_FILE`・`OE_VITALS_LEASE_ID`）はいまの動きのまま残すが、job は使わない。（「見張る範囲」節）
3. **拍動を探すときの「いま」の時刻を、走査の始めでなく sidecar を読み終えたあとに取る。** 走査のあいだに statusLine が sidecar を書き直すと、その統括の拍動が「未来の拍動」として捨てられ、見つからなくなるためである。いまの job で拍動が見つからない回の原因の候補で、原因かどうかは確かめていない。拍動の候補は lease と generation（か、いまの generation の session_id）に合うものに限り、会話の ID が分かる前に書く仮の拍動（文脈の使用量を持たない）は数えない。（「見張る範囲」節）
4. **job の正本は engine のひな形 `launchd/com.stlwolf.oe-vitals.plist.template` にし、plist は `~/bin/oe`（sync が本体のチェックアウトへ張る symlink）を指す。** リポジトリのパスを plist に焼かないので、job の再登録がどのチェックアウトから動いても job は worktree を指さない。label はいまの job と同じ `com.stlwolf.oe-vitals` にし、移行は置き換えで済ませる。（「plist の正本の置き場と、plist が指す先」節）
5. **job は engine の冪等なコマンドが登録し直し、`oe handoff take` が成功で終わるすべての終了の経路で自動で呼ぶ。** job を登録し直すのは `oe vitals --install` と `take` の2つで、`oe register root` は登録し直さず、job の状態と鮮度と、自分が見張りの対象かを出すだけにする。中身が同じでロードされていれば何もしない。job を登録し直すときは前の plist を `.bak` に写し、ロードできなければ前の job に戻す（`.bak` があるとき。初めて置くときなど `.bak` が無いときと、前の job が外れたかを確かめられないときの扱いは、plan の補正 H2 と `bin/README.md` の「見張りの job の置き方」に書いた）。job の再登録は `/usr/bin/lockf` のロックの中で1つずつ行い、取れなければ待たずに飛ばす（持ち主のプロセスが終われば OS がロックを外すので、落ちた job の再登録のロックは残らない。plan の補正 H2）。job の再登録に失敗しても、`take` は席を取ることを止めない。本物の launchd を守るため、root で動いているとき・`HOME` が実際のホームディレクトリでないとき・動いている engine が `~/bin/oe` の指す engine でないとき・状態の置き場を上書きしているときは、plist も書かず `launchctl` も呼ばない。試験は偽物の `launchctl` と一時ディレクトリの HOMEでだけ job を登録し直す。owner の手元の plist と launchd を engine が自動で書き換えることを、owner が承認した。（「job を置く仕組み」節）
6. **job が動いている記録を `latest.json` にし、job 以外の主体が古さを読む。** `latest.json` は launchd から動いた `--write-latest` の走査だけが書く。`oe-selfcheck` の `vitals-freshness`（上限 2700 秒）・`oe handoff take` の見張りの段・`oe register root` がこれを読み、古ければ `launchctl print` の材料を並べる。job が止まったことを job 自身に言わせない。拍動が見つからない状態が判定の窓（30分）より長く続いた統括は、種類 `blind` で1回知らせる。（「job が実際に動いている記録と、それを読む主体」節）
7. **知らせが届くことは、job の再登録のあとの最初の走査が1回出す「見張りの job を登録し直した」の知らせで確かめる。** job の再登録は、前の job を外したあとロードする前に `reinstall-pending.json`（識別子・書いた時刻・未通知の分の binding の一覧）を書く。launchd から動いた `--write-latest` の走査が、走査を始めた時刻より前に書かれたものだけを処理して知らせ、届いて未通知の分のキーを seen に書けたら消す。前回の分は、いまの job に触れる前に消し、消せなければ登録し直さない。新しいものを書けなかったときは止まらずにロードし、「job を登録し直した」の知らせが出ないことを結果に出す（plan の補正 H2）。WezTerm のログと `latest.json` に同じ識別子が出て、owner が toast を1回見たところで、届いたとする。（「「知らせが届く」を何で確かめるか」節）
8. **知らせのタイトルに種類と統括を入れる。** 統括は `<ワークスペース名>/<統括の名前>`（名前の無い統括は `名前なし`）で書き、本文にペイン・文脈の使用量・generation・拍動の鮮度・lease_id の末尾6文字を入れる。1回の走査で新しく知らせることが2件以上あれば、1つの知らせにまとめる。（「どの統括が閾値を超えたかを見分ける」節）
9. **移行はマージのあとに統括が行う。** 統括が本体のチェックアウトを最新の master にしてから `oe vitals --install` を1回実行する（次の `take` でも同じことが起きる）。owner がコマンドを実行する工程は置かない。binding のプロセスが無いまま開いている lease は、移行の最初の走査で個別の death にせず、「見張りの job を登録し直した」の知らせに人数で載せる。戻し方（`.bak` を plist に戻して `launchctl bootout` と `launchctl bootstrap` を実行する）は緊急の回避で、人が手で実行してよい。手順は `bin/README.md` の oe-vitals の節にある。（「いまの job から新しい job への移行」節）

## 根拠

- 1本の job にしたのは、統括を足すたびに launchd を書き換える工程そのものを無くすためである。
- lease を列挙の正本にしたのは、席の宣言には engine が決めたファイル名が無く、ワークスペースの中を探す決まりを新しく作ることになるためである。lease は統括が席に着くとき（`oe register root`）に作られ、ワークスペースと名前を持つ。
- `take` から job を登録し直すのは、統括が席に着くたびに通る verb で、job が消えたり古い作りのままだったりしても次の交代で直るためである。`oe register root` から呼ばないのは、既存の試験が実際のホームディレクトリのまま `register root` を成功させていて試験が本物の launchd に届く経路になることと、`take` の中で `register root` も呼ぶので job の再登録が2回起きることのためである（設計SO の指摘）。
- 記録の古さを job 以外が読むのは、止まった job は自分が止まったことを言えないためである。`oe-confirm` の job の記録を `oe-selfcheck` の `watchdog-freshness` が読む形と同じである。

## 棄却した案

- **ワークスペースごとに job を1本**: issue の文言に近いが、ほかのリポジトリの統括には job が無いままで、ワークスペースを足すたびに job を足す工程が残る。
- **lease ごとに job を1本、席に着く verb と退く verb が launchd に足し引きする**: 人の手は要らないが、統括の出入りのたびに launchd を書き換え、片付け漏れの job が残りうる。1本の job なら launchd を書き換えるのは job の再登録のときだけである。
- **plist が engine のチェックアウトの `bin/oe-vitals` を直に指す**（`oe-confirm` の job の形）: job の再登録が本体のチェックアウトの場所を知る必要があり、worktree から動くと worktree のパスを焼く。
- **`launchctl print` の実行回数と最後の終了コードだけで沈黙を見る**: ロードされているかは分かるが、最後に動いた時刻が出ないので、鮮度は `latest.json` で見る。`launchctl print` は、記録が古いときに並べる材料に使う。
- **統括の起動の仕組みが子のプロセスの終了を待ち、statusLine が閾値を超えた時点で知らせる**: 走査の周期より早く知らせられるが、統括の起動の仕方と statusLine を変えることになり、この issue の範囲を超える。

## 帰結

- 統括を足すときもやめるときも、owner は launchd に触らない。lease が開いていれば見張られる。lease の無い統括は見張られず、`oe register root` がそう出す。
- 見張りの job は、マージのあとに統括が `oe vitals --install` を実行するか、次の `take` で、ひな形の job に置き換わる。job を登録し直す前に、job と同じ環境で `~/bin/oe vitals --probe` が新しい作りを返すことを確かめるので、`~/bin/oe` が古い作りを指していれば、いまの job に触れずに止まる。
- 見張りが黙っていることは、`oe selfcheck` の `vitals-freshness` と、`take` と `register root` の出力で分かる。ただし `oe-selfcheck` を定期的に実行する配線は無いので、誰も実行せず交代も無ければ気付けない（#301 の論点）。
- #671 の decision の「決定」の8番と「帰結」の1行は、この decision で置き換えた。#671 が決めた1人を見る走査の選び方（席の宣言の置き場に合う名前の lease だけを選ぶ）は、`OE_BOARD_FILE` を渡したときの動きとして残る。

## 決めていないこと

- 拍動を探す時刻を直したあとも残る「拍動が見つからない回」の原因。#735 で調べる。
- engine のほかの、人が手で実行する手順のうち、方針の例外に当たらないもの（`oe-confirm` の job の置き方など）をどう直すか。一覧は #726 のコメントにあり、直すものは統括が別の issue にする。
- `oe-selfcheck` を定期的に実行する配線（#301）。
