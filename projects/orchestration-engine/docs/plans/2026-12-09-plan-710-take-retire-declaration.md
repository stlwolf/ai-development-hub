---
id: "01M9BEBY9AS39786E0898NYX3X"
title: "#710 oe handoff take が、前任がいまの generation で退任を申告したことを確かめてから lease を進める"
date: 2026-12-09
type: plan
status: stable   # 実装を終えた（2026-12-09）。ゲート3 承認は 001f444 の版（2026-12-09・owner）。承認のあとの修正は「ゲート3 のあとの変更」節（補正と記録。GATE I1-0 の進め方の1件は、級の判断を統括に求めている）
so:
  design: strong
  impl: strong
  reason: "統括の交代の関門を変える。外すと生きている統括が退任の扱いになる（brief の SO モード・設計3レーン・実装2レーン・実装SO は4回で止める）"
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/710"
    reason: "本 plan の issue"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/710#issuecomment-7526661587"
    reason: "着手時の認識合わせの確定版（深掘りなし）。「issue に書いていないが要ること」の7項目はここから来た"
  - type: reference
    ref: "projects/orchestration-engine/docs/episodes/2026-12-09-episode-710-take-retire-declaration.md"
    reason: "この plan の作業の記録（P1 で確かめたこと・代替の探索・設計SO の採否）"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-12-04-decision-671-multi-supervisor.md"
    reason: "「決めていないこと」の1項目（B の後継が A の席の宣言だけを渡す形）をこの issue で扱う"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/583"
    reason: "retire が引き継ぎ文書の機械の節を読まなくなった作業（owner の答え Q84）。take が交代の唯一の関門になったきっかけ"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/495"
    reason: "retire の自己申告の表の検査。この issue では直さない。申告の記録を retire も読む直し方は #495 から参照する"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/677"
    reason: "処分の表を prepare が先に作る件。prepare と take を触る近い作業で、この issue では直さない"
tags: [orchestration, supervisor, succession, handoff, lease, plan]
---

# #710 oe handoff take が、前任がいまの generation で退任を申告したことを確かめてから lease を進める

## 背景

統括の計画的な交代は、前任が `oe handoff prepare` と `start` を打ち、後継が `take` と `retire` を打つ4工程である。後継の `take` は、統括の lease の generation を `planned` で1つ進める。進めた時点で前任の generation は退任の扱いになり、子の `oe send --to-parent` は後継へ届き、前任の `oe lease whoami` は exit 7 で止まる。

PR #583 より前は、retire がペインを閉じる直前に、機械の節に書かれた前任のペインの pid と突き合わせていた。これが「前任がこの世代で prepare した」ことの暗黙の結び付きになっていた。PR #583 で retire は機械の節を読まず lease の記録で判定するようになり（owner の答え Q84「正しく引ける道が1本になっている方がいい」）、take が唯一の関門になった。その take は、前任が退任を申告したかを確かめていない。2026-11-20 の夜間の監査は、前の交代の引き継ぎ文書が残っているだけで、`take` を打った claude が生きている統括の lease を退任の扱いにできることを示した。

PR #700（#671）は、席の宣言と引き継ぎ文書の置き場が lease の名前と合わなければ take を止める検査を足した。それでも「B の統括の後継が、A の統括の席の宣言だけを渡して take する」と、A の席の宣言と A の lease は互いに合っているので止まらない（#671 の decision の「決めていないこと」）。

## この plan の範囲

- やること（issue 本文の「やること」と確定版）
  - take が lease を進める前に、前任がいまの generation で退任を申告したことを確かめる。確かめ方を1つ選ぶ（DJ-1）。
  - 確かめに外れたときは、lease も席の宣言も書き換えずに止まり、「済んでいないこと」に理由と次にやることを出す。
  - 試験を足す（前の交代の引き継ぎ文書だけが残っている・機械の節がほぼ空・別の統括の席の宣言だけを渡す）。`tests/test_lease_handoff.sh` の (A) の前提を直す。
  - 確定版の「issue に書いていないが要ること」の7項目を、設計判断として1つずつ決める（DJ-2〜DJ-8）。
  - take が `--handoff` を必須にするのに合わせて、start が後継へ送るパスを正規化した絶対パスにし、prepare と start の出力の「次にやること」を直す（DJ-9・DJ-10）。
  - 配る文書のうち take が止まる条件に関わる文を直す: `projects/orchestration-engine/bin/README.md` と `canonical/skills/doc-flow-guardrail/SKILL.md`（④ の手順と ③ の手順5）。
  - 設計の決まりを engine の decision として同じ PR に入れる。
- やらないこと（issue 本文の「やらないこと」と brief の境界）
  - retire の自己申告の表の検査（#495）は直さない。申告の記録を retire も読む直し方は、#495 から参照する。
  - 処分の表を prepare が先に作る件（#677）は直さない。
  - 復帰（`oe recover`）の動きは変えない。
  - `canonical/rules` は触らない。
  - 試験でも確かめでも、本物の `~/.claude/state` の lease・席の宣言（`.oe/START-HERE-cockpit-succession.md`）・引き継ぎ文書（`.oe/handoff.md`）を書き換えない。動かすときは置き場を一時ディレクトリに差し替える。
  - README のうち take と関係しない古い文（retire が機械の節の pid を読むと書いた段落など）は直さない。episode の follow-up に残す。

## いまの状態（P1 で確かめたこと）

行番号は `b98c13a`（2026-12-09 の master）のものである。詳しくは episode の「P1: いまの master で確かめたこと」にある。

- take が引き継ぎ文書について確かめるのは、ファイルが在るかどうかだけである（`bin/oe-handoff:652`）。
- take は、前任のペインのフォアグラウンドのプロセスから lease を引き、同じ記録の写しで kind・席の宣言の置き場・引き継ぎ文書の置き場・binding・workspace を確かめてから、その写しの epoch で `oe_lease_advance … planned` を呼ぶ（`bin/oe-handoff:916`〜`:951`）。
- `oe_lease_advance` の planned は、lib の中では何も確かめていない（`lib/lease.sh:328`・「呼ぶ側が確かめる」）。planned を呼ぶのは take の1か所と、試験の5か所である。
- 前任の lease が無いとき、take は前任のプロセスを binding にして lease を作ってから進める（`bin/oe-handoff:884`〜`:915`）。本物の記録を読むだけで確かめると、生きている統括はどれも lease を持っていた。
- prepare が機械の節に書く「前任の lease」「前任の binding」は、前任のペインのフォアグラウンドのプロセスから引いた値で、prepare を打ったプロセスが binding 本人かは確かめていない（`bin/oe-handoff:305`〜`:321`）。
- lease の記録の型と検査は、generation の項目に知らない欄を許さない（`schemas/oe-lease.schema.json`・`scripts/validate-lease.sh:86`）。
- `test_multi_supervisor.sh` は、統括 A に prepare を打たせたあとで「B の後継が A の席の宣言を渡す」負の場合を組んでいる。

## 言葉

- **退任の申告**: 前任が「いまの generation で交代のために席を空ける」と lease に書いた記録。lease の記録の generation の項目に `retire_declaration` として置く（DJ-2）。master は lib の説明で「退任を申告した」、席の宣言の註で「退任申告済み」と呼んでいる。
- この plan の中で「申告」とだけ書いたものは、退任の申告を指す。配る文書では、retire が照らす自己申告の表と取り違えないよう、毎回「退任の申告」と書く（DJ-10）。
- **申告を書く**: prepare が、最後の段で lease に退任の申告を書くこと。lib の関数は `oe_lease_declare_retire`。
- **有効な申告**: いまの generation にあり、その binding がいまの binding と同じで、期限の内にあり、take が `--handoff` で受け取った引き継ぎ文書と同じ文書を指す申告（DJ-2・DJ-7・DJ-9）。

## 設計判断

各判断の「ほかの案」には、P2 のゼロベースの代替探索（`predecision-exploration`）で出たものを含める。探索の採否は episode の「P2: ゼロベースの代替探索」にある。

### DJ-1 確かめ方（GATE 3 の問い1）

**推奨: 案2。prepare（前任本人のセッション）が、最後の段で前任の lease のいまの generation に退任の申告を書く。take は、有効な申告があり、その申告が指す引き継ぎ文書と、後継が start から受け取って `--handoff` で渡した文書が同じときだけ lease を進める（DJ-9）。文書の照合は lease のロックの中で行う（DJ-3）。**

- 案1: prepare が機械の節に書いている「前任の lease」（lease の ID と generation）と「前任の binding」（pid と開始時刻）を take が読み、lease のいまの generation と binding に一致するときだけ進める。
  - 前の交代の文書は古い generation を指すので止まる。機械の節がほぼ空の文書も止まる。lease の記録の型を変えずに済み、修正の前に prepare した前任の文書でも進める。
  - 選ばない理由: 機械の節は「lease の記録から作る表示で、retire はこの節を読まない」と決めた経緯がある（`bin/oe-handoff:301`〜`:304`・owner の答え Q84）。take がこの節を鍵として読むと、正しく引ける道が2本になる。また、機械の節は前任のペインのフォアグラウンドのプロセスから引いた値で、文書を前任本人が書いたことまでは確かめられない（確定版の［別モデル］の指摘）。文書はただのファイルなので、prepare を打たずに写した文書でも通る。
- 案2（推奨）: lease の記録に申告を置く。
  - 選ぶ理由: 交代の正本は lease の記録である（#577 の DJ-12）。申告を同じ記録に置けば、take と retire と lib が読む道は1本のままである。申告を書けるのを binding 本人に限ることができ（DJ-4）、確かめと進める書き込みを lease のロックの中の1回にまとめられる（DJ-3）。
  - A も交代中のとき: A が申告してから期限までのあいだに、B の後継が A の席の宣言を渡して take しても、B の後継が `--handoff` で渡すのは B の start から受け取った B の引き継ぎ文書なので、A の申告が指す文書と違って止まる（DJ-9）。初版は take の引き継ぎ文書を既定のまま照らす形で、既定は進める相手の lease から決まる（`bin/oe-handoff:125`〜`:131`・`:645`〜`:651`）ため、この形を止められなかった。代替探索の Claude のレーンの指摘で直した。
  - 止められない形が残る: 後継が、席の宣言と引き継ぎ文書のパスの両方を、交代中の別の統括のものに取り違えて渡す形である（「手当てしない経路」節）。
- 案3: `start` が、起こした後継のペインを申告に書き、take は自分のペインが申告の後継と同じときだけ進める。prepare は「prepare が済んだ」ことだけを lease に書き、start はそれを確かめてから申告を書く。
  - 案2 の初版で残っていた形（A が申告中に B の後継が A の席の宣言を渡す）も止まり、「誰のための操作か」を表す材料（前任が起こした後継のペイン）が検査の組に入る。交代をやめたときも、start の前なら申告が無く、start のあとなら申告は閉じた後継のペインを指すので、期限も取り下げも要らない。
  - 選ばない理由: start を変える量が大きい（起こしたあとに申告を書けなかったときに start を打ち直すと後継がもう1つ起きるので、start の打ち直しを冪等にする決まりが要る）。修正の前に start まで済ませた前任から交代するときに、既に起きている後継を申告に書く道が別に要る。案2 の直しのあとで案3 が案2 より多く止めるのは、席の宣言と引き継ぎ文書の両方を取り違えた形だけである。tmux のペインの番号は、tmux の server を起動し直すと振り直されるので、申告に書いたペインがあとで別のペインに当たりうる（推測・代替探索の Claude のレーン）。
  - 代替探索の Codex のレーンは案3 を推した。理由は、A も交代中のときに B の後継が A の席の宣言だけを渡す形を止めることで、この形は案2 の直し（`--handoff` を必須にして申告と照らす）でも止まる。案3 にも「指定された後継が、前任が交代をやめたことを知らずに take する」形が残る（Codex のレーンの指摘）。
- 案4（ゼロベースの代替探索で出た）: lease を進めるのを後継の take から前任の start に移す。start は起こした後継のプロセスを読み、自分が binding 本人であることをロックの中で確かめて、generation を後継へ進める。take は lease を進めず、「いまの generation は自分である」経路（`bin/oe-handoff:830`〜`:870`）だけを通る。申告の記録も期限も要らない。Claude のレーン（代替案 B）と Codex のレーン（代替案4・前任が後継の準備完了を受けてから進める形）が、それぞれ出した。
  - 選ばない理由: start のあとで前任の generation が退任の扱いになるので、④ の手順6（start のあとに状態が動いたら前任が prepare を打ち直す）が打てなくなり（前任の `oe lease whoami` は exit 7 になる）、前任は retire までのあいだ、退任した generation として動くことになる。take を交代の commit point とした決まり（`bin/oe-handoff:803`〜`:809`）を作り替えることになり、1つの PR の範囲を超える。後継が立ち上がりに失敗したときに `oe recover` で戻す道（Claude のレーンが挙げた成立条件）も確かめる必要がある。
  - 初期案に無かった理由（隠れていた前提）: 「lease を進めるのは後継の take である」を、問いの立て方に入れていた。
- 案5（ゼロベースの代替探索で出た）: start が後継を起こすコマンドに、前任の lease と generation と binding を環境変数で持たせる（たとえば `OE_HANDOFF_FROM`）。take は、自分の環境変数の値がいまの generation と binding に一致するときだけ進める。申告は後継のプロセスの環境に置き、lease の記録にも引き継ぎ文書にも置かない。Claude のレーン（代替案 E）が出した。
  - 席の宣言と引き継ぎ文書の両方を取り違えた形も止まり、交代をやめたときは後継のペインを閉じれば無効になる。
  - 選ばない理由: 申告が lease の記録の外（後継のプロセスの環境）に置かれるので、retire や #495、`oe tree` から読めず、正しく引ける道が lease の記録の1本でなくなる。Claude Code の Bash の道具が claude のプロセスの環境変数を受け継ぐことは確かめていない（推測）。owner が手で起こした後継と、修正の前に起こした後継には値が無いので、別の道が要る。
  - 初期案に無かった理由（隠れていた前提）: 「申告を置く場所は lease の記録か引き継ぎ文書」を前提にしていた。
- 代替探索で案にしなかった軸（Claude のレーン）: start の送信文に秘密の値を入れて take に渡させる形（案5 と同じ種類で、AI が値を書き写す工程が増える）・席の宣言に申告を書く形（A の席の宣言に A の申告が載るだけで、案2 の初版と同じ形が残る）・owner に判断ボードで take を承認させる形（仕組みに人の手で打つ工程を入れない方針に反する）・lease の epoch を引き継ぎ文書に書いて照らす形（案1 の小さな変形）。
- 代替探索の記録: 依頼文と2レーンの出力は、本体のチェックアウトの `tmp/710-take-retire-declaration/so-explore-1/` にある（gitignore の対象で、commit しない）。採否は episode の「P2: ゼロベースの代替探索」にある。
- 設計SO の1回目で、さらに次の案が出た（出力は `tmp/710-take-retire-declaration/so-design-1/`）。どれも上の案の変形か、上の案を退けた理由が同じく当たるので、採らない。
  - start が後継の pid と開始時刻を申告に書き、take は自分の pid と照らす（Claude のレーンの案6）。案3 のペインの番号を pid に置き換えたもので、ペインの番号が振り直される件は消えるが、start の打ち直しと修正の前に start まで済ませた交代の扱いは案3 と同じく残る。
  - take は lease に引き取りの依頼を書くだけにし、前任が確かめて進める（Claude のレーンの案7）。案4 の変形で、書き手が2人になり、take を commit point とした決まりを作り替える。
  - prepare が交代ごとに固有の置き場へ文書を置いて lease に登録し、take は渡された文書から lease を引いて席の宣言と照らす（Codex のレーン）。データの流れを逆にした案で、同じ置き場を2人の統括が使う形まで止まる。案そのものは採らないが、「1つの文書を指す有効な申告は1つだけ」にする部分を、設計SO の2回目のあとに DJ-9 で採った。
  - 申告の正本を交代のイベントのログに置く・start が短命の意図のファイルを書き take が消す・申告と機械の節に同じ交代の ID を書いて照らす（Cursor のレーン）。どれも正しく引ける道が lease の記録の1本でなくなるか、退けた案1 に近い。
- `predecision-exploration` の暫定停止条件（新しい種類の案が出なければ確定に進む）について: 代替探索で新しい種類の案が2つ（案4・案5）出たので、設計SO でもう1回出させた。2回目で出た案は、上のとおりどれも既に出た種類の変形だった。ここで探索を止める。探索していない軸は、交代の途中で前任が `claude --resume` で入れ替わる形のように、プロセスが変わる交代の扱いである（DJ-4 は案内を出すだけにした）。

### DJ-2 退任の申告の形と、書く・読む決まり

- 置き場は lease の記録の generation の項目で、欄の名前は `retire_declaration` である。中身は `{ declared_at, expires_at, pid, started, handoff }` で、`pid` と `started` は申告を書いたときの binding（binding と同じ形に正規化した値）、`handoff` は prepare が引き継ぎ文書を置いた場所を正規化したパス（DJ-9）、`declared_at` は書いた時刻、`expires_at` は期限（DJ-7）で、どちらも ISO 8601・UTC である。時刻は書く側も比べる側も `_oe_lease_now_epoch`（`lib/lease.sh:66`）の1つの関数から計算し、ISO 8601 との行き来は `jq` の `todate` と `fromdateiso8601` で行う（BSD の `date` に頼らない・試験で境目を組めるようにする・設計SO の Claude のレーンの指摘）。申告の無い generation は欄ごと無い（`rebinds` と同じ扱い）。
- 書くのは lib の新しい関数 `oe_lease_declare_retire <lease_id> <pid> <started> <handoff>` で、lease ごとのロックの中で記録を読み直し、lease が開いている・kind が supervisor・いまの generation が active・いまの binding が渡された pid と開始時刻と同じ、を確かめてから書く。同じ generation にもう申告があれば上書きする。消すのは `oe_lease_clear_retire <lease_id> <pid> <started>` で、同じ確かめのあとにいまの generation の申告を消す（DJ-6）。
- 申告を書いても消しても epoch は増やさない。epoch は「binding・generation・親が変わるたびに増える番号」で（`lib/lease.sh:13`）、申告はそのどれでもない。増やすと、子の親の書き込みなど、同じ lease の epoch を比べるほかの書き込みが申告のたびに負ける。lease を書く関数はどれもロックの中で記録を読み直してから全体を書くので（`lib/lease.sh:184`・`:283`・`:344`・`:381`・`:401`）、epoch を増やさなくても申告がほかの書き込みに消されることはない（設計SO の Claude のレーンが確かめた）。申告と進める書き込みの競合は、確かめを進める書き込みと同じロックの中で行うことで扱う（DJ-3）。
- 申告が有効かを決める規則は lib の1か所（`oe_lease_declaration_state`）に置き、take が進める前に確かめる処理と `oe_lease_advance` の planned の両方がそれを使う（2か所に同じ規則を書くと片方が取り残される・README の席の読み取り規則と同じ考え方）。
- lease の記録の型（`schemas/oe-lease.schema.json`）と検査（`scripts/validate-lease.sh`）に欄を足す。いまの generation と退任した generation のどちらにも置けるようにし、欄の無い記録も通す。
- 前の generation の申告は、進めたあとも記録として残す。take が見るのはいまの generation の申告だけである。#495 が、retire で「この文書はいまの前任が申告したものか」を確かめるときに読める。

### DJ-3 確かめる場所と、確かめてから進めるまでの競合（確定版の「申告を確かめてから lease を進めるまでのあいだ」）

- `oe_lease_advance` の planned は、take が使う引き継ぎ文書の正規化したパスを引数で受け取り（`oe_lease_advance <id> <epoch> planned <pid> <started> <comm> <handoff>`）、lease のロックの中で、いまの generation に有効な申告があり、その申告の `handoff` が受け取ったパスと同じであることを確かめてから進める。外れたら新しい終了コード 12 で何も書かずに返す。lib の説明「呼ぶ側が確かめる」を「lib が確かめる」に直す。recover の呼び方は変えない。
- take は、進める前に同じ規則で記録の写しを確かめ、外れたら lease も席の宣言も書き換えずに止まる（理由を出すため）。写しのあとに状況が変わった場合は、次の2つで扱う。
  - 別の take が先に進めた・`oe recover` や `oe lease bind` が binding を張り替えた: epoch が変わるので、`oe_lease_advance` は epoch の不一致（3）で何も書かずに返る。
  - 前任が prepare を打ち直して申告を書き直した・消した: epoch は変わらないが、ロックの中で確かめる処理がその時点の申告で判定する。同じ文書を指す有効な申告なら進めてよい（前任本人が同じ generation で書いたもの）。消されていれば、または別の置き場の文書で打ち直されていれば 12 で止まる。初版はこの照合を写しで行っていて、写しとロックのあいだに別の置き場で打ち直されると古い文書のまま進む形が残っていた（代替探索の2レーンの指摘で直した）。
- take の `case "$lrc"`（`bin/oe-handoff:952`〜`:963`）に 12 を足し、席の宣言を触らずに止まる。
- binding が張り替えられた generation の申告は、申告の binding がいまの binding と違うので無効になる。復帰した前任がそのまま交代を続けるなら、prepare を打ち直す。
- 新しい終了コード 12 は、`lib/lease.sh` の戻り値の決まりに足す。`oe-lease` の verb は `oe_lease_advance` を呼ばないので、`oe-lease` の終了コードの一覧は変えない。
- 競合の試験は lib の段で組む。写しの epoch を取ったあとに、別の進める書き込み・recover の張り替え・申告の消去・別の置き場での書き直しを入れてから、写しの epoch で `oe_lease_advance` を呼び、前の2つが 3、あとの2つが 12 で、どれも記録を書き換えないことを見る（設計SO の Codex のレーンの指摘）。take の中に試験のための止め所は作らない。

### DJ-4 退任の申告を作れるのは、いまの generation の binding 本人だけ（確定版）

- prepare は、自分のプロセス（`CLAUDE_PID` と、そのプロセスの開始時刻）を binding に持つ統括の lease を引き、その lease に申告を書く。lib の関数がロックの中で binding との一致をもう一度確かめる（DJ-2）。
- 前任のペイン（既定は `TMUX_PANE`、`--predecessor` で渡したもの）のフォアグラウンドのプロセスが自分でない、またはそれを確かめられないときは、引き継ぎ文書も lease も書かずに exit 1 で止まる。いまは別のペインを `--predecessor` で渡して prepare を打つと、そのペインの値で文書ができる。申告を書く形では、文書の中身と申告の主が食い違わないようにする。
- `CLAUDE_PID` が無い・開始時刻を読めない・その lease が統括のものでない、のどれでも、何も書かずに exit 1 で止まる。自分を binding に持つ lease が引けないときは、状況を見分けて次の手を出す（設計SO の Claude のレーンの指摘）。
  - 自分のプロセスが、退任した generation の binding である（後継の take が lease を進めたあと）: 「既に退任している。prepare は打ち直せない。retire の下見が食い違いを出したなら、引き継ぎ文書の「前任の自己申告」の節を手で直し、後継が下見を打ち直す」と出す。見分け方は take の `_lease_retired_by_proc`（`bin/oe-handoff:67`）と同じである。いまは take のあとでも prepare を打ち直せるので、④ の手順6 の文も、lease を進める前と後で書き分ける（設計SO の2回目の Codex と Claude のレーンの指摘）。
  - session_id（`CLAUDE_CODE_SESSION_ID`）で引ける統括の lease があるが、binding が自分でない（`claude --resume` で戻ったあと）: 「binding が前のプロセスのまま。`oe recover` で張り替えてから prepare を打ち直す」と出す。
  - どれでもない: 「`oe register root` で席を取り、`oe lease whoami` で lease ができたことを確かめてから prepare を打ち直す」と出す（DJ-5）。
- 「本人」は `CLAUDE_PID` で名乗ったプロセスである。`CLAUDE_PID` を書き換えて名乗ることは防がない。session_id を登録できるのを本人に限る決まり（#577 の DJ-18）と同じ信頼の置き方で、守るのは取り違えであって、わざと作った入力ではない。

### DJ-5 前任の lease の記録が無いとき（確定版・GATE 3 の問い）

**推奨: take が前任の lease を作る経路を外す。lease が無ければ take は止まる。prepare は、自分の lease が無ければ止まり、`oe register root` を打ってから prepare を打ち直すよう案内する。**

- いまの take は、前任の lease が無いと、前任のプロセスを binding にして lease を作ってから進める（`bin/oe-handoff:884`〜`:915`）。この経路では、申告を確かめる相手の記録を take 自身が作るので、申告を確かめようがない。
- #577 からは、統括は席に着くとき（`oe register root`）に lease を作る。本物の記録を読むだけで確かめると、生きている統括はどれも lease を持っていた。この経路を外しても、いまの交代は止まらない。
- `oe register root` は、自分の lease が無ければ作り、あれば何もしない。ただし lease を作るのは失敗しても登記を続ける作りで（`bin/oe-register:55`〜`:78`）、作った lease の generation は 1 から数える（いまの take の作る経路は、席の宣言の代目から数えていた・`bin/oe-handoff:891`〜`:907`）。そのため案内には `oe lease whoami` で lease ができたことを確かめる手を入れる。generation の数え方の違いは `oe register root` のいまの作りで、この issue では変えない（設計SO の Codex のレーンの指摘）。
- ほかの案:
  - prepare が、自分の lease が無ければ作ってから申告を書く（`oe-lease create --root` と同じ処理を prepare から呼ぶ）。工程は1つ減るが、prepare が lease を作る役目まで持つ。使われていない経路のために prepare の責務を広げる理由が弱いので選ばない。
  - take の作る経路を残し、作った lease では申告を確かめずに進める。申告を確かめずに進む経路が残るので選ばない。

### DJ-6 prepare を打ち直した場合と、prepare が途中で失敗した場合（確定版の2項目）

- prepare は、本人であることを確かめたあと（DJ-4）、引き継ぎ文書を書く前に、いまの generation の申告を消す。引き継ぎ文書を書き終えて（置き換えの `mv` まで済んで）から、最後の段で新しい申告を書く。
- 本人であることを確かめる処理・期限の設定の検査・同じ文書の走査は、どれも置き場を作る `mkdir -p`（`bin/oe-handoff:412`）より前に置く。いまの prepare は、確かめる前に置き場を作る（設計SO の3回目の Claude のレーンの指摘）。
- 文書が無いときにひな形を置く段は、在るかを確かめてから `cp` で直に書いている（`bin/oe-handoff:413`〜`:415`）。確かめたあと書くまでのあいだに、同じ前任の別の prepare が文書を作って人が書く節が埋まると、`cp` がひな形で上書きし、人が書いた節が消える（設計SO の3回目の Codex のレーンが筋書きを出し、コードで確かめた）。ひな形を置くのを、bash の `noclobber` を立てたリダイレクト（在れば失敗する作り方）に変え、失敗したら「在る」として扱う。
- 止まった段ごとの状態を、次のとおり決める（設計SO の Codex のレーンの指摘で分けた）。
  - 申告を消す前に止まった（本人であることを確かめられなかった・期限の設定が正の整数でない・同じ文書を別の統括の有効な申告が指している（DJ-9）・消す段でロックを取れなかった）: 前の申告と前の文書がそのまま残る。前の申告は前の文書を指しているので、食い違いは無い。
  - 申告を消したあと、新しい申告を書く前に止まった（文書を書く段・申告を書く段の失敗）: 申告は無い。take は止まり、前任は prepare を打ち直す。前任は生きていて応答できるので、交代が遅れるだけで済む。
  - 新しい申告を書いたあとに止まった（出力の途中で落ちた）: 新しい申告が新しい文書を指している。
- そのため、④ の手順1 の文は「prepare が exit 0 で終わらなかったときは、退任の申告がどの文書を指しているかを当てにせず、prepare を打ち直す」と書く。初版の「exit 0 でなければ申告は書かれていない」は消す前に止まった場合に合わず、2回目の「exit 0 で終わったときだけ申告がこの文書を指す」は申告を書いたあとに落ちた場合に合わなかった（設計SO の2回目の Codex のレーンの指摘）。
- prepare を打ち直すと、同じ generation の申告は一度消えてから書き直される（`declared_at`・`expires_at`・`handoff` が新しくなる）。④ の手順6（start のあとに状態が動いたら prepare を打ち直す）は、そのまま申告の書き直しになる。打ち直しのあいだに後継が take を打つと、申告が無いので止まり、打ち直しが終わってから打ち直せば進む。
- ほかの案: 打ち直しの prepare が途中で失敗したときに、前の申告を残す（初版の推奨）。前の申告も同じ generation の binding 本人が書いたものなので害は小さいが、文書の置き換えが済んで申告を書く段だけが失敗したとき、prepare が「申告を書けなかった」と返したあとも前の申告で take が通る（代替探索の Codex のレーンの指摘）。確定版の「prepare が途中で失敗したときに申告が有効にならないこと」を文字どおりに満たすのは、先に消す形である。

### DJ-7 prepare のあとに交代をやめた場合（確定版・GATE 3 の問い）

**推奨: 退任の申告に期限を付ける。既定は書いてから2時間で、期限は書くときに `expires_at` として申告に入れる。take は期限を過ぎた申告では進めない。**

- やめた交代の申告が残ると、その generation のあいだ、取り違えの take が通る状態が続く。この issue が塞ぐ形そのものである。
- 期限なら、前任が何もしなくても、やめた交代の申告は2時間で無効になる。owner の方針「明示の指定が無い限り、人が手で打つ工程を仕組みに入れない」にも合う。期限を過ぎた正しい交代は、take が止まって「前任のセッションで prepare を打ち直す」と出すので、安全な側に倒れる（prepare は人が書いた節を消さない）。
- 期限は書くときに決めて記録に入れる。読む側で長さを足すと、後継の環境の設定によって同じ申告の有効さが変わる（設計SO の Codex のレーンの指摘）。長さは環境変数 `OE_LEASE_DECLARATION_TTL_SEC` で変えられ、正の整数でなければ prepare は何も書かずに exit 2 で止まる。`declared_at` が今より先の申告（時計の食い違い）は無効として扱う。
- 2時間の根拠: 前任が prepare を打ってから後継が take を打つまでは、人が書く節を埋める時間と後継の立ち上がりの時間である。このリポジトリの直近の交代では、最後の prepare から take まで約2分だった（本物の引き継ぎ文書の生成時刻と交代のイベントの時刻を読んで比べた・1件だけ）。最初の prepare の時刻は残っていない。2時間は、人が書く節を埋めるあいだに owner が席を外す程度の間を含める幅で、測ったものではない。2時間を越えた正しい交代は止まり、前任が prepare を打ち直せば進む。
- 残る形: 交代をやめたのに後継のペインを閉じ忘れ、その後継が期限のうちに start から受け取ったパスで take を打つと、ふつうの交代と見分けられない（「手当てしない経路」節）。owner はこの2時間の窓を受け入れるかを GATE 3 で決める。
- ほかの案:
  - 前任が打つ取り下げの subcommand（`oe handoff withdraw`）を足す。交代をやめた直後から無効にできるが、打ち忘れると申告が残り続け、残っても何も表に出ない。
  - 期限と取り下げの両方。取り下げは期限の上に足す速い経路になるが、使われる場面が少なく、subcommand と手順の文を増やすほどの理由が無い。
  - 申告を「準備済み」と「発効」の2段に分け、prepare は準備済みを書き、start が発効の時刻を足して、期限を start から数える（設計SO の Claude のレーンの案 A）。start の前に交代をやめれば申告は一度も有効にならず、期限の窓は start から take までの数分に縮められる。選ばない理由: start が本人を確かめて lease を書くように変える必要があり、修正の前に start まで済ませた前任は start を打ち直すと後継がもう1つ起きる。期限の短さは窓の長さを縮めるだけで、窓のうちの取り違えは同じく止まらない。
  - start のあとに前任のセッションへ owner の新しい入力が来たら、UserPromptSubmit の hook が申告を消す（設計SO の Claude のレーンの案 B）。hook が `CLAUDE_PID` を受け取れるかは確かめていない（推測）。正しい交代のあいだに owner が前任へ話しかけると、正しい交代を止める。
  - 前任の側に、交代ごとの待受のプロセスを置き、take はその待受が受け付けるときだけ進める（設計SO の Codex のレーン）。常駐のプロセスと、中止と進める書き込みの順序を決める調停が増える。

### DJ-8 修正が入る前に prepare した前任から交代する途中の扱い（確定版・GATE 3 の問い）

**推奨: 移行のための例外を作らない。前任の lease をまだ進めていない交代で申告が無ければ、take は止まり、「前任のセッションで prepare を打ち直す」と出す。**

- 計画的な交代では前任は生きていて応答できるので、後継が前任へ打ち直しを頼めば済む。prepare は人が書いた節を消さない。
- 当たるのは、マージより前に prepare を打ち、マージのあとに take を打つ交代だけである。
- 修正の前の take で lease を進めたあと、席の宣言やイベントを書く前に止まった交代は、後継の打ち直しの経路（DJ-9 の最後の項目）で終わらせられる。この場合は申告を確かめないので、前任に打ち直しを頼む必要は無い（設計SO の Codex のレーンの指摘）。
- ほかの案: 申告が無いときに限り、機械の節の「前任の lease」と「前任の binding」がいまの generation と binding に一致すれば進める（案1 を移行のあいだだけ使う）。前の交代の文書は古い generation を指すので止まるが、文書を前任本人が書いたことは確かめられず、正しく引ける道が2本になる期間ができ、外す時期を別に決める必要がある。

### DJ-9 take が使う引き継ぎ文書と、退任の申告の対応

- take は、引き継ぎ文書を `--handoff` で必ず受け取る。take の引き継ぎ文書の既定（`_handoff_default take`）は使わず、take では `OE_HANDOFF_FILE` も読まない。渡されなければ、何も書かずに止まり、「start から受け取った引き継ぎ文書のパスを `--handoff` で渡す」と出す。`OE_HANDOFF_FILE` を利用者がシェルの設定で常に export していると、その値は既定と同じ働きをし、進める相手の lease と無関係なまま照合を通るためである（設計SO の Claude のレーンの指摘）。prepare・start・retire の `OE_HANDOFF_FILE` の扱いは変えない。
- take は、申告の `handoff` と、渡された引き継ぎ文書を正規化したパスが同じときだけ進める。違えば止まり、両方のパスを出す。照合はロックの中で行う（DJ-3）。
- パスの正規化は1つの関数で行う。PR #700 が統括の名前の判定のために足した `_oe_supervisor_abs`（`lib/supervisor-dir.sh:79`）を使う。親のディレクトリを `cd -P` で実のパスにし、ファイル名を付ける関数である。`bin/oe-handoff` の `_realdir`（`:83`）は `cd` のあとに `pwd -P` を呼ぶので、symlink の直後に `..` があるパスでは、`mv` が実際に書く場所と違う場所を返す（設計SO の2回目の Codex のレーンの指摘。一時ディレクトリで `cd <link>/..` と `cd -P <link>/..` の結果が違うことを確かめた）。prepare は、`mv` で文書を置いた場所をこの関数で正規化して申告に書く。`--out` の最後の要素が symlink のとき、`mv` はリンク先ではなくリンクそのものを置き換えるので（設計SO の Codex のレーンの指摘）、記録するのはリンクのあった場所であり、take も同じ場所を渡せば一致する。start は、後継へ送るパスをこの関数で正規化した絶対パスにする。後継のペインの cwd はワークスペースなので、前任が相対のパスで渡したときに、後継が解いたパスと申告が食い違わないようにするためである（設計SO の Claude のレーンの指摘）。
- 理由: 後継は、前任の start から受け取ったパスを読んで take を打つ（start が送るのは引き継ぎ文書のパスの1行だけである・`bin/oe-handoff:584`）。このパスは、進める相手の lease とは別の経路から来るので、申告と照らすと「この take は、前任がこの generation で用意した文書に基づく」ことが記録で言える。take の既定は、席の宣言が指す前任のペインから引いた lease の統括の名前で決まる（`bin/oe-handoff:125`〜`:131`・`:645`〜`:651`）。既定を使うと、照らす両方が進める相手の lease から来るので、照合が何も確かめない。初版はこの形で、代替探索の Claude のレーンが指摘した。
- 別の文書（前の交代の写し・別の置き場に動かした古い文書・別の統括の文書）を渡した取り違えも止まる。retire の引き継ぎ文書の既定は変えない（retire は範囲の外）。
- 1つの引き継ぎ文書を指す有効な退任の申告は、1つだけにする（設計SO の2回目で3レーンが指摘した形への手当て）。lib に `oe_lease_declarations_for <handoff>`（開いている統括の lease のうち、いまの generation に、渡されたパスを指す有効な申告を持つものの一覧）を足す。
  - prepare は、申告を消す前に、自分のほかの lease が同じ文書を指す有効な申告を持っていれば、何も書かずに exit 1 で止まり、「別の統括（lease の ID）の有効な退任の申告がこの文書を指している。別の置き場を `--out` で渡す」と出す。これで、交代中の統括の文書（prepare から take までのあいだ）を、別の統括の prepare が上書きすることも止まる。take から retire までのあいだと期限が切れたあとは、前の申告が有効でないので止まらない。そのあいだの上書きで崩れるのは文書の中身（retire が照らす「前任の自己申告」の節）で、lease は誤って進まない。これは配る文書の決まり（2人の統括が同じ置き場を使わない）に任せる（設計SO の3回目の Claude のレーンの指摘）。prepare は人が書いた節を残すので、上書きされると、A の人が書いた節（A の席の宣言のパスを含む）と B の機械の節が混ざった文書が、気づかれないままできる。
  - take は、進める lease のほかに同じ文書を指す有効な申告があれば、何も書かずに止まる。take が確かめる順は、進める lease の申告との照合を先に、ほかの lease の走査をあとに置く。どちらにも当たる形（A3 の (c)）で、止まる理由の文言を1つに決めるためである（設計SO の3回目の Claude のレーンの指摘）。
  - 走査で「同じ文書」かを決めるときは、正規化したパスの文字列が同じか、`[ "$a" -ef "$b" ]`（同じファイルか）のどちらかで判定する。macOS の既定のファイルシステムは大文字と小文字を区別しないので、`.oe/Handoff.md` と `.oe/handoff.md` は文字列では違っても同じファイルである（設計SO の3回目の Codex と Claude のレーンの指摘。`_oe_supervisor_abs` は打った文字のまま返すことを Claude のレーンが確かめた）。take が進める lease の申告と照らすのは文字列だけで行う。違えば止まる側に倒れるだけで、後継は start から受け取ったパスをそのまま渡す。
  - 走査で止まったときの文には、相手の統括が止まっている（申告のあとにプロセスが死に、まだ復帰していない）なら、その統括の `oe recover` か期限が切れるのを待つ、と次の手を書く。
  - 起きる形: 名前の無い A が既定の `.oe/handoff.md` で交代中に、名前のある B が `prepare --out` で同じパスを渡す形（Codex のレーン）と、名前の無い統括が同じワークスペースに2人いて、どちらの既定も `.oe/handoff.md` になる形（Cursor のレーン・2人目は席を取るときに警告を受けるだけで止まらない・`bin/oe-register:139`〜`:156`）である。初版と1回目の直しは、これを「実際の配置では起きない・起きれば文書の上書きで交代が先に壊れる」として手当てしなかった。後半は誤りで（上の混ざった文書）、前半も、片方が `--out` を1回使う・2人目の名前の無い統括が席を取る、の1つの出来事で起きる。
  - 走査はほかの lease のロックの外で行う。そのため、2つの統括の prepare の実行が重なったときの競合は残る（「手当てしない経路」節）。
- 申告を確かめるのは、take が前任の generation を進める経路だけに置く。いまの generation が既に自分である経路（lease を進めたあと、席の宣言やイベントを書く前に止まった take の打ち直し・`bin/oe-handoff:830`〜`:870`）と、席が既に自分を指している経路（`:681`〜`:695`）では、いまの generation は後継自身のものなので申告を確かめない。確かめると打ち直しが止まり、交代が半分で残る（設計SO の Claude と Codex のレーンの指摘）。`--handoff` は take の最初の検査で求めるので、`:692` の案内（`--predecessor` と `--generation` を明示して打ち直す）に `--handoff` を足す。lease を進めたあとで文書を動かすと打ち直しが最初のファイルの検査で止まるのは、いまと同じである。

### DJ-10 配る文書と表示

- 配る文書では「申告」とだけ書かず、毎回「退任の申告」と書く。④ の手順6 の「申告を直す」と retire の usage の「前任の申告と突き合わせ」は、retire が照らす自己申告の表のことで、別のものである（`canonical/skills/doc-flow-guardrail/SKILL.md:183`・`bin/oe-handoff:189`・設計SO の Claude のレーンの指摘）。
- `bin/README.md` の oe-handoff の節: 走るセッションの表の prepare の行（「引き継ぎ文書以外を1バイトも書き換えない」を「引き継ぎ文書と、自分の lease の退任の申告だけを書く」に直す）・prepare と take の箇条・止めるものの一覧に、退任の申告の条件と期限と止まったときの次の手を足す。既定から動かした文書の流れ（`prepare --out` → `start --handoff` → `take --handoff`、retire にも `--handoff`）と、take の打ち直し（lease を進める前に止まった場合と、進めたあとに止まった場合）を書く。oe-lease の節の記録の説明に `retire_declaration` を足す。
- `canonical/skills/doc-flow-guardrail/SKILL.md`: ④ の手順1 に「prepare は最後に自分の lease へ退任の申告を書く。exit 0 で終わらなかったときは、退任の申告がどの文書を指しているかを当てにせず、prepare を打ち直す」を足す。手順6 は、後継の take が lease を進める前なら「prepare を打ち直す（退任の申告も書き直される）」、進めたあとなら（take が席の宣言を書く前に止まって失敗を返した場合を含む）「prepare は打ち直せないので、引き継ぎ文書の「前任の自己申告」の節を手で直し、後継が retire の下見を打ち直す」と書き分ける。見分けは take を打ったかではなく、lease が進んだか（前任の `oe lease whoami` が exit 7 か）で行う（設計SO の3回目の Codex のレーンの指摘）。置き場が別の統括と重なって `--out` を変えたときは、起こした後継へ新しいパスを伝え直す手を書く。手順4 と ④ の後継の段落の「文書を既定から動かしてあるなら `--handoff` も要る」を「`take` には start から受け取った引き継ぎ文書のパスを `--handoff` で渡す」に直し、2人の統括が同じ置き場を使えないことを足す。④ の後継の段落と ③ の手順5 の前に「take は前任の有効な退任の申告が無ければ止まる。止まったら前任に prepare の打ち直しを頼む」を足す。新しい語は足さない（「退任の申告」は master の語）。
- `bin/oe-handoff` の冒頭の注記・usage・prepare の「次にやること」の出力・start の最後の出力（take に `--handoff` を渡すこと）・take の「済んでいないこと」の文。prepare が機械の節に毎回書く「前任の lease」の行のうち、lease が無いときの文（「take が…binding にして作る」・`bin/oe-handoff:318`〜`:320`）は DJ-5 のあとは誤りになるので直す（設計SO の Claude と Cursor のレーンの指摘）。
- `lib/lease.sh` の冒頭の注記（記録の形と戻り値 12）。

## 確定版の「issue に書いていないが要ること」7項目の扱い

| 確定版の項目 | 扱い |
|---|---|
| PR #700 がマージ済みなので、別の統括の席の宣言だけを渡した take の試験は必須 | 受入 A3 と I1-3 の試験 |
| 前任の lease の記録が無いとき、take が lease を作る経路 | DJ-5・受入 A11 |
| prepare を打ち直した場合と、prepare のあとに交代をやめた場合 | DJ-6・DJ-7・受入 A5・A6 |
| 修正が入る前に prepare した前任から交代する途中 | DJ-8・受入 A12 |
| 退任の申告を作れるのが、いまの generation の binding 本人だけであること | DJ-4・受入 A4 |
| 退任の申告を確かめてから lease を進めるまでのあいだの別の take や recover | DJ-3・受入 A7 |
| prepare が途中で失敗したときに退任の申告が有効にならないこと | DJ-6・受入 A6 |

## 打ち消す側（いまの使い方で壊しうるもの）

設計SO の3レーンが grep で挙げたものを足した。

- take が前任の lease を作る経路を外すので、その経路で前任の lease を用意している試験は、前任の lease と申告を先に用意する形に直す。`test_lease_handoff.sh` の (A)（`:107`〜`:125`・作る経路の `lease_bound`（adopt）のイベントを期待する `:125` を含む）・(B) の (2)・`test_handoff_take.sh` の最初の take の足場（`:121`〜`:123`）である。期待する文言のうち、作る経路の文（「前任の lease が無かったので…作った」「claude ではありません」）は、止まる文に変わる。
- `oe_lease_advance` の planned が申告と引き継ぎ文書のパスを求めるので、planned を呼ぶ試験の5か所（`test_lease.sh:215`・`test_lease_handoff.sh:173`・`test_handoff_retire.sh:168`・`test_oe_recover.sh:220`・`test_target_resolve.sh:170`）は、進める前に申告を書き、同じパスを渡す。
- take が `--handoff` を必須にするので、take を `--handoff` 無しで打っている試験を直す。`test_lease_handoff.sh` の (I)（`:323` と `:347`）と `test_multi_supervisor.sh:199` である。`test_handoff_take.sh` の take は、どれも既に `--handoff` を渡している（初版はここも直すと書いていたが誤りだった）。
- 既にある lease を進める試験も、前任の申告を用意する形に直す。`test_lease_handoff.sh` の (C) と、(I) の最初の成功する take である。申告を用意する段は、prepare を使うなら終了コードを、lib の関数を使うなら書き込みの成功を確かめる。`test_multi_supervisor.sh` の (2)（`:129`・`:130`）・(4)（`:152`）・(6)（`:187`）の prepare は `|| true` を外し、終了コード 0 と、lease に `retire_declaration` があることを見る行を足す。A3 の (c)・(d) は (2) の申告を受け継ぐので、(2) が黙って失敗すると、理由の違う止まり方で通ってしまう（設計SO の2回目と3回目の Codex・Claude・Cursor のレーンの指摘）。
- `test_lease.sh` の planned の場合（`:214`〜`:223`）は、lease の種類が `delegation` で、退任の申告は統括の lease にしか書けない（DJ-2）。planned の場合は統括の lease の足場に分けて組み直す（設計SO の3回目の Codex のレーンの指摘）。
- start が送るパスを正規化するので、送ったパスを生の文字列で照らしている試験（`test_multi_supervisor.sh:197`・`test_lease_handoff.sh:341`・`test_handoff_take.sh:328`）は、正規化したパスと照らす形に直す。macOS の `mktemp -d` が返す `/var/folders/...` は、`cd -P` で `/private/var/...` になる（設計SO の2回目の Claude のレーンの指摘）。
- prepare が自分の lease と、前任のペインが自分であることを求めるので、次の試験を直す。
  - `test_handoff_prepare.sh` の各場合（自分のプロセスの lease を用意する）。とくに [9]（`:150`〜`:163`・「引き継ぎ文書以外を書き換えない」）は、lease の記録に申告が増えることを期待する形に直す。`--predecessor` に自分以外のペインを渡して session_id の書き分けを試す場合（`:170`・`:268`・`:355`・`:366`）は、終了コードを捨てているので、落ち方が「文言が無い」になる。そのペインのフォアグラウンドのプロセスを自分にする足場に組み直し、「プロセスとペインは確かめられるが session_id だけ引けない」場合として残す。
  - `test_lease_handoff.sh` の (E)（`:213`〜`:228`・`CLAUDE_PID` 無しの prepare で文書ができることを期待する）は、止まることを期待する形に直し、`CLAUDE_PID` を渡した場合の lease と binding の表示も残す。(I)（`:337`）の prepare は `CLAUDE_PID=911` を足して、成功を明示して確かめ、文書の中身が書き換わったことも見る形に直す。いまは `CLAUDE_PID` 無しで打って、そのあと既にあるファイルを読むので、失敗を見逃しうる（設計SO の Codex のレーンの指摘）。
- `test_oe_entry_identity.sh` の (T-9)（`:39`〜`:46`）は、`test_lease_handoff.sh` の PASS の文字列を直接見ている。内側の文言を変えたら外側も合わせる。`:9` の注記（「lease を作って進む」）も直す。
- `test_multi_supervisor.sh` の (2) と (4) の prepare は、A と B の申告を書く。(5) の「B の後継が B の引き継ぎ文書と A の席の宣言で take する」は、引き継ぎ文書の置き場の検査でいまと同じく止まる。完了の条件の3つ目は、A3 の場合として足す。
- lease の記録の読み手: retire・recover・`oe-lease`・`oe-vitals`・`oe-tree`・宛先の解決は、generation の項目の欄を名指しで読むので、知らない欄があっても動く（`bin/oe-tree:171`・`bin/oe-recover:318`・`:387`・`bin/oe-vitals:657`・`:702`・`bin/oe-handoff:1166`・`lib/target-resolve.sh:94`。3レーンが確かめた）。`oe-lease show` は記録の全体を出すので、出力に欄が増える。知らない欄を断るのは検査（`validate-lease.sh`）だけなので、欄を足す。修正の前の検査を使い続けると、申告の残った記録を断る。

## 手当てしない経路

knowledge item `01M7SDBPDY8JYHDF9QEBCWM8HV` に従い、設計SO の指摘を「実際の配置で安全が変わるか」で振り分けた。いくつもの出来事が重ならないと起きない形は、理由を付けてここに残し、owner への問いにはしない。

- A が申告してから期限までのあいだに、B の後継が、A の席の宣言と A の引き継ぎ文書のパスの両方を取り違えて渡す形（DJ-1）。2人の統括が同じ2時間のうちに交代し、そのうえで後継が start から受け取ったパスではないパスを渡す重なりが要る。A の本当の後継の take は、B の後継が席の宣言をまだ張り替えていなければ「前任は既に退任している」で、張り替えたあとなら「退任を申告していない」で止まるので、取り違えは表に出る。ただし、進めた generation を戻す道具は無い（いまもない）。止めるには案3 か案5 が要る。
- 2つの統括の prepare の実行が重なったときの競合（設計SO の3回目の Codex のレーンが must として挙げ、Claude のレーンは should とした）。DJ-9 の走査は prepare の初めに、ほかの lease のロックの外で行い、申告を書くのは最後なので、そのあいだ（収集を含む prepare の全体・数十秒）は互いの申告が見えない。筋書き: B の走査のあとに A が同じ置き場で prepare を終えて申告し、A の後継が take を打つ前に B の `mv` が文書を上書きし、B が申告を書く前に A の後継が take を打つと、A の lease が B の置いた文書で進む（進むのは正しい相手の lease で、崩れるのは文書の中身である）。手当てしない理由: 同じ置き場を2人が使う形（片方の `--out` か、2人目の名前の無い統括）に加えて、2人の prepare が同じ数十秒に重なり、そのうえ A の後継の take が B の `mv` と申告のあいだに入る、という時間の重なりが2つ要る。重なりが無い形は DJ-9 の走査で止まる。直すなら、prepare が申告を消す段を「全体のロック（`oe_lease_register_session` が使う `.sessions.lock` と同じ作り・`lib/lease.sh:229`〜`:232`）の中で走査し直し、自分の lease に『準備中』の申告として置き場を押さえる」段に変え、文書を置くのはそのあとにする。準備中の申告は take では有効と数えず、ほかの prepare の走査では数える。設計SO は3回目までにこの点で合意しなかったので、GATE 3 の問いで owner に示す。
- take から retire までのあいだ、または期限が切れたあとに、別の統括の prepare が同じ置き場の文書を上書きする形（DJ-9）。lease は誤って進まず、崩れるのは retire が照らす文書の中身である。配る文書の決まりに任せる。
- 同じ前任が prepare を2つ同時に走らせる形（設計SO の Codex のレーンが2回とも must として挙げた）。消す・文書を置く・書くが別々に進むので、片方が文書を置いたあと申告を書く前に止まると、もう片方の申告がその文書を指して残る。手当てしない理由: どの順に進んでも、残る申告は同じ generation の同じ binding が書いたもので、その申告が指すのは同じ前任が `mv` で丸ごと置いた文書である（`bin/oe-handoff:481`）。害は「prepare が失敗を返したのに有効な申告が残る」ことに限られ、別の統括の lease が進むことも、前任の書いていない文書で進むことも無い。手順は「exit 0 で終わらなかったら prepare を打ち直す」と決めている（DJ-6）。この理由は設計SO の2回目の Claude のレーンが出した。直すなら、同じ lease の prepare どうしを別のロックで直列にする。3回目で Codex のレーンが出した「人が書いた節がひな形で消える」筋書きは、ひな形を置く段の作り方の誤りで、DJ-6 で直す。Claude と Cursor のレーンは3回目でこの理由を受け入れた。
- 交代をやめたのに後継のペインを閉じ忘れ、その後継が期限のうちに start から受け取ったパスで take を打つ形。期限（DJ-7）のうちは、ふつうの交代と見分けられない。owner がこの窓を受け入れるかは GATE 3 の問いに含める。
- `CLAUDE_PID` を書き換えて別のプロセスとして名乗る形（DJ-4）。守るのは取り違えで、わざと作った入力ではない。
- codex で動く統括は、計画的な交代を打てない。take はいまも `CLAUDE_PID` を求めていて（`bin/oe-handoff:811`）、prepare も求めるようになる（DJ-4）。いま codex の統括はいないので、範囲の外として decision に書く。

## 確かめ方（issue の完了の条件ごと）

| 完了の条件 | 何で確かめるか |
|---|---|
| 前の交代の引き継ぎ文書が残っているだけの状態で take を打つと、lease も席の宣言も書き換えずに止まる | 新しい試験: 前の generation で申告して進めたあとの lease（いまの generation に申告が無い）と、そのときの引き継ぎ文書を置いて take を打つ。終了コード 1・lease の記録のファイルと席の宣言のファイルが前と1バイトも違わない（`cmp`）・「退任を申告していない」の文言を見る。機械の節がほぼ空の文書でも同じ |
| 前任が prepare を走らせた引き継ぎ文書では、いままでどおり take が進む | 既存の試験（前任の lease と申告を用意する形に直したもの）が通る。本物の prepare を打ってから take を打つ通しの試験を足し、generation・席の宣言・交代のイベントまで見る |
| 別の統括の席の宣言だけを渡した take が、その統括の lease を進めない | `test_multi_supervisor.sh` に次の場合を足す（設計SO の Claude と Codex のレーンの指摘で組み直した）。どれも A の lease の記録のファイルと A の席の宣言のファイルが前と1バイトも違わないことを見る |
| engine の試験が、bash 5 と `/bin/bash`（3.2）の両方で通る | GATE I1 で両方を回し、変更の前の件数と比べる。内側の `bash` と `#!/usr/bin/env bash` も同じ版で動くように、`bash` を `/bin/bash` に向けたディレクトリを PATH の先頭に置き、各試験の最初に `bash --version` を記録する（設計SO の Codex のレーンの指摘） |

完了の条件の3つ目の場合（A は名前の無い統括、B は beta）。(a)・(b) は `test_multi_supervisor.sh` の (2)（A の prepare）より前に、場合ごとに独立した状態から組む。(2) のあとでは A が有効な申告を持つので (b) が「両方を取り違えた形」になり、(6) のあとでは B の後継が既に B の lease の binding なので、変更の前のコードでも別の経路で止まる。変更の前のコードでは (a) が A の lease を進めるので、(b) は (a) の結果の上に組まない（設計SO の2回目の Claude と Codex のレーンの指摘）。

- (a) 前の交代で残った A の引き継ぎ文書を既定の置き場に置き、A はいまの generation で申告していない。B の後継が A の席の宣言だけを渡す（`--handoff` 無し）。修正の前は既定で A の文書を引いて A の lease を進める。修正のあとは「`--handoff` が要る」で止まる。
- (b) (a) と同じ足場で、B の後継が A の席の宣言と A の文書を `--handoff` で渡す。修正の前は A の lease を進める。修正のあとは「退任を申告していない」で止まる。新しい関門そのものを通る場合である。
- (c) A が有効な申告をした状態で、B の後継が A の席の宣言と、統括ごとのフォルダの外に置いた B の文書を `--handoff` で渡す。既存の名前の検査（`_handoff_matches_lease`）を通り越して、申告の文書との照合（DJ-9）で止まることを、文言で確かめる。
- (d) A が既定の `.oe/handoff.md` で有効な申告をした状態で、B が `prepare --out` で同じパスを渡すと、B の prepare は何も書かずに止まる。共有の文書と B の lease のファイルも前と1バイトも違わないことを見る（止まる前に上書きしていないことを確かめるため・設計SO の3回目の Codex のレーンの指摘）。大文字と小文字だけ違うパス（`.oe/Handoff.md`）でも同じく止まる。lib の関数で2つの lease に同じ文書を指す有効な申告を置いた状態では、B の後継が A の席の宣言とそのパスを渡す take も止まる。退任した generation の申告と期限の切れた申告は、同じパスでも正しい交代を止めない。

陽性対照: (a)・(b) と、完了の条件の1つ目の負の場合は、変更の前のコード（`b98c13a`）でも回す。変更の前のコードでは take が exit 0 で lease を進めるので、試験の期待（止まる・ファイルが変わらない）が外れて落ちる。落ちる理由が「take が lease を進めた」（「generation を N に進めた」の文言と epoch の増加）であることを出力で確かめる（knowledge item `01M00KCCHNMFPHP5HAGX2DZ1MK`・言い回しは設計SO の2回目の Cursor のレーンの指摘で直した）。変更の前のコードは `git archive b98c13a` でリポジトリ全体を一時ディレクトリに展開し、その `projects/orchestration-engine/tests/` に新しい試験のファイルを写して回す。試験は自分の置き場からエンジンとリポジトリの最上位のディレクトリを決めるためである（`test_multi_supervisor.sh:24`〜`:31`）。この worktree のチェックアウトは切り替えない。陽性対照の足場は新しい lib の関数（`oe_lease_declare_retire` など）を使わずに組む。使うと、変更の前のコードでは足場の段で落ちる。 陽性対照に回す場合（(a)・(b)・完了の条件の1つ目）は、新しい lib の関数を使わない試験のファイルに分けて置き、そのファイルだけを `b98c13a` の展開先で回す。同じファイルに新しい lib の関数で足場を組む場合が入っていると、変更の前のコードではその足場で落ちる（設計SO の3回目の Claude のレーンの指摘）。

## 受入

- A1: 前の交代の引き継ぎ文書だけが残っている状態と、機械の節がほぼ空の文書の状態で、take は終了コード 1 で止まり、lease の記録のファイルと席の宣言のファイルを1バイトも書き換えない。「済んでいないこと」に、前任がいまの generation で退任を申告していないことと、前任のセッションで prepare を打ち直すことが出る。
- A2: 前任が本物の prepare を打った交代では、take はいままでどおり lease を進め、席の宣言を張り替え、交代のイベントを書く。既存の試験が、直した前提で通る。
- A3: 完了の条件の3つ目の (a)・(b)・(c)・(d) で、A の lease と A の席の宣言は1バイトも変わらず、(b) は「退任を申告していない」、(c) は文書の食い違いの文言、(d) は「別の統括の有効な退任の申告がこの文書を指している」で止まる。
- A4: 退任の申告は binding 本人だけが書ける。binding でないプロセスの prepare、前任のペインが自分でない・確かめられない prepare は、引き継ぎ文書も lease も書かずに exit 1 で止まる。
- A5: 期限を過ぎた申告（境目の前後を含む）・`declared_at` が今より先の申告・binding が張り替えられたあとの申告・別の引き継ぎ文書を指す申告では、take は進めない。`OE_LEASE_DECLARATION_TTL_SEC` が正の整数でなければ prepare は何も書かずに exit 2 で止まる。take は `--handoff` が無ければ、`OE_HANDOFF_FILE` があっても、何も書かずに止まる。 進める lease のほかに同じ文書を指す有効な申告があれば、take は終了コード 1 で、その統括の lease の ID を出して止まる。
- A6: prepare は、文書を書く前にいまの generation の申告を消し、最後の段で書く。消す前に止まれば前の申告と前の文書が残り、消したあとに止まれば申告は無く、打ち直しは申告を書き直す。
- A7: `oe_lease_advance` の planned は、有効な申告が無いとき、または申告の引き継ぎ文書が渡されたパスと違うときに、終了コード 12 で何も書かない。写しの epoch を取ったあとに別の進める書き込みか recover の張り替えが入れば 3、申告の消去か別の置き場での書き直しが入れば 12 で、どれも記録を書き換えない。
- A8: lease の記録の型と検査が、いまの generation と退任した generation の `retire_declaration` を受け付け、欄の無い記録も通し、形の違う値を断る。
- A9: engine の試験が bash 5 と `/bin/bash` 3.2 の両方（内側の `bash` も同じ版）で通り、`shellcheck` が新しい警告を出さない。GATE I1-0 で残した本物の状態のファイルの一覧と中身のハッシュが、試験の前後で変わっていない（変わっていたら、本物の統括が動いた時刻と照らす）。
- A10: README と `doc-flow-guardrail` の文が、take が止まる条件・止まったときの次の手・既定から動かした文書の流れ・take の打ち直しを書いていて、「申告」を単独で使っていない。
- A11: 前任の lease が無いとき、take は `--handoff` を渡しても lease を作らずに止まる。prepare は自分の lease が引けないとき、退任済み（「前任の自己申告」の節を手で直す案内）・resume のあと・lease が無い、の3つを見分けて次の手を出す。
- A12: 修正の前に prepare した文書（申告の無い lease）で take が止まり、前任が prepare を打ち直したあと、同じ後継の take が進む。lease を進めたあとで止まった take の打ち直しは、申告を確かめずに席の宣言とイベントを書いて終わる。

## ステップ

### P1: worktree・episode の枠・参照を読む（完了・結果は episode の P1）

### P2: plan を書き、ゼロベースの代替探索と設計SO（強・3レーン）を当て、採否を plan と episode に書く

### P3: plan を commit して draft PR に載せ（本文は `Refs #710`）、GATE 3 の問いを `.oe/question-710-<n>.json` に書き、パスを統括へ送って止まる

### GATE 3: owner の plan 承認

### GATE I1-0: 試験を1つも回す前に、隔離を確かめ、本物の状態を写して残す

- 試験は、どれも `env -i` で環境を空にしてから回す。渡すのは、一時ディレクトリの `HOME` と `TMPDIR`（`TMPDIR` は symlink を含まない実のパスにする）、明示した `PATH`（bash 3.2 のレーンでは `bash` を `/bin/bash` に向けたディレクトリを先頭に置く）、`LANG` だけにする。このセッションの環境には `OE_LEASE_ID`・`OE_GENERATION`・`CLAUDE_PID` があり、そのまま回すと試験がそれを受け継ぐ。`OE_HANDOFF_FILE` などが呼ぶ側にあると、prepare がそのパスに文書を置きうる（設計SO の Codex のレーンの指摘）。この包みは本体のチェックアウトの `tmp/710-take-retire-declaration/` に置くスクリプトにし、変更の前の試験・陽性対照・変更のあとの試験・実装SO のあとの試験で同じものを使う。
- prepare と take と start を呼ぶ試験を grep し、どれも `OE_LEASE_DIR` を一時ディレクトリに向け、tmux・launchctl・ps を偽物に向けていることを確かめる（knowledge item `01M6XKTEME9VEC44CMD0NP9N7D`）。launchctl は、job を置く側が読む `OE_LAUNCHCTL` と、prepare と take が見張りを数えるときに PATH から直に呼ぶ `launchctl`（`lib/handoff-state.sh:285`）の両方を偽物に向ける（設計SO の2回目の Codex のレーンの指摘）。向けていない試験があれば、回す前に plan のステップとして直す。
- 本物の状態を写す: `~/.claude/state/oe-lease/` のファイルの一覧と中身のハッシュ、席の宣言（`.oe/START-HERE-cockpit-succession.md` と統括ごとのフォルダの中のもの）と引き継ぎ文書（`.oe/handoff.md` と統括ごとのフォルダの中のもの）のハッシュを、`tmp/710-take-retire-declaration/` に置く。
- engine の試験をすべて、変更の前のコードで bash 5 と bash 3.2 の両方で回し、件数を残す。

### I1-1: lib（`lib/lease.sh`）に `oe_lease_declare_retire`・`oe_lease_clear_retire`・`oe_lease_declaration_state`・`oe_lease_declarations_for` を足し、`oe_lease_advance` の planned に引き継ぎ文書の引数と、ロックの中で退任の申告を確かめる処理と終了コード 12 を足す。lease の記録の型と検査に `retire_declaration` を足す。`tests/test_lease.sh` に場合を足し（書ける・消せる・binding でないと断る・閉じた lease と退任した generation で断る・期限の境目・先の時刻・張り替えのあと・planned が無い申告と別の文書で 12 を返して何も書かない・写しのあとの競合の4つ・型の検査）、planned を呼ぶ試験の5か所に申告の書き込みとパスを足す。`test_lease.sh` の planned の場合は統括の lease の足場に分ける（1コミット）

### I1-2: prepare（本人であることを確かめる処理を置き場を作るより前に置く・ひな形を在れば失敗する作り方で置く・自分の lease を引く・前任のペインが自分かを確かめる・引けないときの3つの見分け・期限の設定の検査・同じ文書を指すほかの統括の有効な申告があれば止まる・文書を書く前に申告を消す・最後の段で申告を書く・止まるときの文・機械の節の lease の行の文）。`tests/test_handoff_prepare.sh` と `tests/test_lease_handoff.sh` の (E)・(I) を直し、場合を足す（binding でない・lease が無い・退任済み・resume のあと・前任のペインが自分でない・同じ文書をほかの統括が申告している・消す前と消したあとの失敗・打ち直しの書き直し・symlink の直後に `..` があるパス・大文字と小文字だけ違うパス・別の prepare が文書を作ったあとにひな形で上書きしない）（1コミット）

### I1-3: take（前任の lease を作る経路を外す・`--handoff` を必須にして `OE_HANDOFF_FILE` を読まない・前任を進める経路だけで退任の申告を確かめる・`oe_lease_advance` に正規化したパスを渡し、lib の 12 を take の終了コード 1 と「済んでいないこと」の文にする・同じ文書を指すほかの申告があれば止まる・止まるときの文）と start（送るパスを正規化した絶対パスにする・最後の出力）。`tests/test_lease_handoff.sh`・`tests/test_handoff_take.sh`・`tests/test_handoff_retire.sh`・`tests/test_multi_supervisor.sh`・`tests/test_oe_entry_identity.sh` の足場と期待を直し、完了の条件の場合（1つ目・(a)・(b)・(c)）と、期限・張り替え・別の文書・本物の prepare から take までの通し・修正の前の文書から打ち直しまで（A12）・lease が無いとき（A11）の場合を足す。陽性対照を `b98c13a` で回す（1〜2コミット）

### GATE I1: engine の試験がすべて、変更の前後で bash 5 と bash 3.2 の両方で通り（件数の差は足した場合だけ）、`shellcheck` が新しい警告を出さない。GATE I1-0 の包みで回したこと、本物の状態のファイルの一覧と中身のハッシュが変わっていないことを確かめる（変わっていたら、本物の統括が動いた時刻と照らす）。新しいコードが `HOME` の下を読み書きしないことを grep で確かめる

### I1-4: 配る文書と注記（DJ-10）: `bin/README.md`・`canonical/skills/doc-flow-guardrail/SKILL.md`・`bin/oe-handoff` の冒頭と usage・`lib/lease.sh` の冒頭（1コミット）。I1-4 でシェルのファイルを触ったら、GATE I1 をもう一度通す

### I2-1: engine の decision（take は前任の有効な退任の申告が無ければ lease を進めない・退任の申告は lease の記録に置き binding 本人だけが書く・期限・`--handoff` を必須にする・手当てしない経路と codex の統括の扱い）（1コミット）

### GATE I2: A1〜A12 がすべて満たされている。`git diff origin/master...HEAD` の足した行に、master に無い独自の和語が無いことを数える。I1-1〜I1-3 の途中のコミットは、それだけでは take が新しい lib の決まりを満たさないので、PR はまとめてマージし、配る（sync）のはマージのあとに owner が行う

### I3: 実装SO（強・2レーン・4回で止める）・PR を ready にする・Copilot 1ラウンド。直しでシェルのファイルを触ったら、GATE I1 をもう一度通す

### GATE I3: 実装SO の採否が episode にあり、Copilot の未返信が0件である

### I4: episode を閉じ（knowledge item 4件の観測を書き戻す）、報告して止まる（マージ・sync・worktree の掃除・issue の close はしない）

## GATE 3 の問い

P3 で `.oe/question-710-<n>.json` に書く。確かめ方（DJ-1）・前任の lease が無いとき（DJ-5）・交代をやめたとき（DJ-7。期限の2時間の窓を受け入れるかを含む）・修正の前に prepare した前任（DJ-8）を1枚ずつ問う。設計SO が3回で合意しなかった「2つの統括の prepare の実行が重なったときの競合」を手当てするかを1枚で問う。残りの設計判断（DJ-2・DJ-3・DJ-4・DJ-6・DJ-9・DJ-10）の推奨の中身と「手当てしない経路」をまとめて1枚で問う。最後に、この plan で実装に進むかを問う。

## 設計SO の記録

- 代替探索: `tmp/710-take-retire-declaration/so-explore-1/`（Codex・Claude）
- 設計SO（強・3レーン）: `tmp/710-take-retire-declaration/so-design-1/`〜`so-design-3/`、比べた表と事実検証は `tmp/710-take-retire-declaration/review-log.md`（どれも本体のチェックアウトの gitignore の対象で、commit しない）
- 3回目の判定: Claude「はい」・Cursor「はい」・Codex「直してからなら はい」。Codex の must 4件のうち、ひな形の上書き（DJ-6）・大文字と小文字（DJ-9）・`test_lease.sh` の足場（打ち消す側）は Codex の案で直した。2つの統括の prepare の実行が重なったときの競合は合意せず、「手当てしない経路」節と GATE 3 の問いに置いた。peer-ai-review の目安の3回に達したので、4回目は回していない。

## ゲート3 のあとの変更

GATE 3 で owner が承認したあとの変更を、記録（plan の意図どおりで、書いていなかった細部を決めたもの）・補正（plan の中の食い違いを、plan の意図に合わせて直したもの）・変更（plan の意図を変えるもの・統括に問う）に分けて書く。

- 補正（I1-3）: 陽性対照に回す場合（完了の条件の1つ目・(a)・(b)）を、新しい試験のファイル `tests/test_handoff_take_declaration.sh` に置いた。「確かめ方」節は (a)・(b) を `test_multi_supervisor.sh` に足すと書き、同じ節の陽性対照の段落は「新しい lib の関数を使わない試験のファイルに分けて置く」と書いていて、食い違っていた。`test_multi_supervisor.sh` は (2) の prepare で新しい振る舞いを前提にするので、陽性対照の段落に合わせた。(c)・(d) は `test_multi_supervisor.sh` に足した。
- 記録（I1-3）: take は `--handoff` が無ければ終了コード 2 で止まる（board が無いときと同じく使い方の誤りとして扱う）。plan は終了コードを決めていなかった。
- 記録（I1-1）: I1-3 に挙げた `tests/test_handoff_retire.sh` は、I1-1 の commit で直した。この試験は take を呼ばず、`oe_lease_advance` の planned を直に呼ぶ箇所だけが直す対象で、planned が退任の申告と引き継ぎ文書の引数を求めるのは I1-1 からだったためである。
- 補正（GATE I2）: DJ-10 が名前を挙げた2か所（④ の手順6 と retire の usage）のほかにも、README の oe-handoff の節の retire の箇条（3か所）と、`doc-flow-guardrail` の ④ の retire の止まり方の行（2か所）に、retire が照らす自己申告の表を「申告」とだけ書いた箇所があり、受入 A10 を満たしていなかった。DJ-10 の「配る文書では「申告」とだけ書かない」に合わせて「自己申告」に直した。「前任が自分の状態を申告できるか」のような動詞の使い方と、委譲の話の「申告」は直していない。
- 記録（I1-3）: take が lib の終了コード 12 を「済んでいないこと」の文にする分岐は、試験で通していない。写しを取ってからロックを取るまでのあいだに別の書き込みを決まった順で入れる方法が無いためで、12 を返すこと自体は lib の試験（`test_lease.sh` の (6b) の競合の4つの場合）で見ている。
- 補正（I3・実装SO の1回目）: prepare の既定の置き場を、自分のプロセスを binding に持つ lease を確かめたあとで、その lease の名前から決めるようにした。前は `oe lease whoami` で引いた lease の名前から先に決めていたので、名前のある統括がいるワークスペースで whoami が引けないと、本人を確かめる前に exit 2 で止まり、受入 A11 の案内に届かなかった。whoami と `CLAUDE_PID` が別の lease を指すと、別の統括のフォルダの文書を指す退任の申告もできた（DJ-4・受入 A11）。
- 補正（I3）: 試験用の時刻 `OE_LEASE_NOW_EPOCH` は、lease の置き場が既定（HOME の下）のときは効かないようにした。本物の環境に残ると、期限を過ぎた退任の申告が有効と読まれるため（DJ-7・受入 A5）。この変数は master にあり、gc も同じ規則になる。
- 補正（I3）: 同じ文書かの判定に、英字の大文字と小文字だけが違う場合を足した。文書が消えていると `-ef` で確かめられず、大文字と小文字を区別しないファイルシステムで2人の統括が同じ置き場を使えたため（DJ-9・受入 A3 の (d)）。
- 補正（I3）: prepare・start・take は、改行のあるパスを使わずに exit 2 で止まる。正規化がコマンド置換で末尾の改行を落とし、別のファイルが同じパスになるため（DJ-9）。
- 記録（I3）: prepare が退任の申告を消せない・書けないときに、lib の終了コードと次の手を出す（前は終了コードがいつも 0 と出ていた）。take の終了コード 12 の文に「期限を過ぎた」を足した。resume のあとで session_id が退任した generation のものなら、退任済みの案内を出す。
- 記録（I3）: 受入 A5 の「正の整数でなければ exit 2」は、空の値を既定（7200 秒）として扱う（`lib/lease.sh` の `oe_lease_declaration_ttl`）。
- 補正（I3・実装SO の2回目）: 引き継ぎ文書のパスの正規化を、`_oe_supervisor_abs` から新しい `oe_handoff_path_abs`（`lib/supervisor-dir.sh`）に替えた。親のディレクトリが無いとき、前は文字の上で畳むだけだったので、prepare の走査のパス（置き場を作る前）と退任の申告のパス（作ったあと）が symlink の別表記で食い違い、ほかの統括の退任の申告を見落とせた（1回目で採らなかった指摘を、2回目で Codex が実際に起きる手順で示した）。たどった先の実のパスに改行がある場合も止まる（DJ-9）。席の宣言のパスの正規化（#671）は変えていない。
- 補正（I3）: 試験用の時刻の「置き場が既定か」の判定を、文字列の一致から、読み込んだときに既定を選んだか・既定と同じディレクトリか、に広げた（末尾の / や symlink の別表記で明示すると効いてしまったため・DJ-7）。
- 補正（I3）: prepare は、自分の lease の workspace とこの prepare の workspace が違えば止まる。Bash の cwd が worktree に移ったまま `-w` 無しで打つと、文書と退任の申告が worktree の置き場を指し、別のワークスペースの同じ名前の統括の文書を書き換えうるため（DJ-4。take の workspace の照合と同じ規則を前に寄せた）。
- 記録（I3）: 同じ文書かの判定で、英字の大文字と小文字だけの違いを同じ文書と読むのは、どちらかのファイルが無いときに限った（両方あれば `-ef` の答えを使う）。prepare の案内は、start に `--handoff` を付ける形にした（start は既定を `oe lease whoami` の lease から決め、prepare の既定の決め方と違うため）。試験の環境から `OE_HANDOFF_FILE` を外した（シェルの設定で export されていると、`--out` の無い prepare の試験が本物の文書に書くため）。
- 補正（I3・実装SO の3回目）: prepare は、文書を置いたあと、退任の申告を書く前に、置いた文書と同じファイルを指すほかの統括の有効な退任の申告をもう一度探す。見つかれば退任の申告を書かずに exit 1 で止まり、この prepare が作った文書なら消す。置き場を作る前の照合は、無い部分の `..` の先の symlink や、APFS が同じ名前と読む Unicode の正規化の違いを見落とし、ほかの統括の退任の申告だけが有効に残ると、その文書でほかの統括の lease が進みえたため（DJ-9）。2回目で採らなかった Unicode の件も、これで扱う。
- 補正（I3）: prepare と take の workspace の照合を、`_realdir` の文字列の比較から `-ef`（実のディレクトリ）に替えた。`cd` は symlink の直後の `..` を文字の上で解くので、別のディレクトリを同じと読めたため。take の照合は master にあったもので、同じ形の誤りを持っていた（DJ-4）。
- 記録（I3）: 試験用の時刻の判定は、読み込んだときに既定として選んだ置き場を覚え、いまの置き場と比べる形にした（旗のままだと、既定を選んだあとに置き場を試験用のディレクトリへ変えても試験用の時刻が効かなかった）。prepare の案内は `start -w … --handoff …` を引用符で囲んで出し、doc-flow-guardrail の手順1と5を合わせた。take は文書の実のパスを入口で一度だけ決め、文書の名前の照合にも使う。
- 補正（I3・実装SO の4回目）: prepare は、置き場の親を作った直後、文書に何か書く前にも照らす。無い部分の `..` と symlink を重ねたパスで、ほかの統括の在る文書の機械の節を書き換えてから、置いたあとの照合で気づく形があったため（DJ-9）。置いたあとの照合で文書を消すのは、置いたときと同じファイル（デバイスと inode）のときだけにした。2つの prepare が重なると、置いたあとで別の prepare が置き換えた文書を消しえたため。
- 記録（I3）: 置いたあとの照合で、文書が前から在った（`CREATED=0`）ときの分岐は、試験で通していない。初めの照合と親を作った直後の照合をすり抜けて、この分岐に入るのは、2つの prepare が重なったときだけで、重なりを決まった順で起こす手段が試験に無い。prepare の案内は、`start` の行を `-w`（実のパス）と `--handoff` 付きの1行で出し、start の案内の take の行のパスも引用符で囲んだ。
- 補正（I3・Copilot）: prepare の案内の start の行と、start の案内の take の行を、入口 `oe` から呼ぶ形（`oe handoff start …`・`oe handoff take …`）で出すようにした。実装SO の4回目の修正で「そのまま走らせる」行にしたが、`oe-handoff` の素の名前は PATH に無く、貼ると `command not found` になる（`doc-flow-guardrail` の「verb は入口 `oe` から呼ぶ」の決まり）。
- 記録（GATE I1-0・closure の外部チェックで見つけた）: GATE I1-0 の2つ目の箇条は「偽物に向けていない試験があれば、回す前に plan のステップとして直す」と決めていた。PATH から直に呼ぶ `launchctl list`（読むだけ）はどの試験も偽物に向けておらず、`env -i` で `TMUX` が消えると、偽物の無い `tmux list-panes -a`（読むだけ）が本物の既定の server に届く試験もあった。試験のファイルは直さず、隔離して回すスクリプトの PATH の先頭に偽物を置いて回した。この PR の試験はどれもこのスクリプトで回したので、本物の launchd と tmux には届いていない（偽物の記録で、変更の前後に同じ呼び出しを見た）。plan の文とは違う進め方で、統括に前もって照会していない。級（補正か変更か）は統括の判断を求める。隔離して回すスクリプトを使わずに試験を回すと、いまも本物の launchd と tmux を読む（master と同じ）。
- 記録（GATE I1・受入 A9）: 「engine の試験がすべて両方の bash で通る」は、変更の前の写しでも落ちる試験があったので、変更の前（`b98c13a`）の回と比べて判定した。0 でない終了コードは、隔離のやり方から来る落ち方（`test_handoff_take.sh` の launchctl の1件・`test_launchd_job.sh` の3件・`test_oe_refute.sh` の4件・それを内側で回す `test_oe_entry_identity.sh`）と、bash 3.2 だけで落ちる既存の `test_oe_recover.sh` の1件だけで、前後で同じだった。件数が違ったのは場合を足した試験だけである。
- 記録（I3）: 2つの統括の prepare の実行が重なったときに残る形は、I3 の修正のあとでは次のとおりである。B が置き場の親を作った直後の照合から文書を置くまでの短いあいだに、A が同じ文書を指す退任の申告を書くと、B は A の文書の機械の節を書き換える。B の置いたあとの照合はそれを見つけ、退任の申告を書かずに止まり、A の統括へ知らせるよう出す（B が文書を新しく作ったなら、置いたときと同じファイルのときだけ消す）。その前に A の後継が take を打つと、A の lease は B が書いた機械の節の文書で進みうる。「手当てしない経路」節の筋書きの窓（数十秒）は、この短いあいだに縮んだ。
- 補正（closure）: `doc-flow-guardrail` の ④ の手順6 に、交代をやめたときは起こした後継のペインを閉じることを足した。退任の申告は期限まで有効で、閉じ忘れた後継が期限のうちに take を打つと、ふつうの交代と見分けられない（DJ-7）。README には I1-4 で書いていたが、前任がたどる手順に無かった。
