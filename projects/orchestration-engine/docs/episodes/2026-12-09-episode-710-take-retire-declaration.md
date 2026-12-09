---
id: "01M9BEBY839BAN44DQ5R82H4SV"
title: "#710 oe handoff take が、前任がいまの generation で退任を申告したことを確かめてから lease を進める"
date: 2026-12-09
type: episode
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/710"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/710#issuecomment-7526661587"
    reason: "着手時の認識合わせの確定版（深掘りなし）。この単位はこれを前提にする"
  - type: reference
    ref: "projects/orchestration-engine/docs/plans/2026-12-09-plan-710-take-retire-declaration.md"
    reason: "この単位の plan"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-12-04-decision-671-multi-supervisor.md"
    reason: "PR #700 が「残ること」に書いた形（別の統括の席の宣言だけを渡した take）の出どころ"
tags: [orchestration, supervisor, succession, handoff, lease]
promotion:
  - subject: "take は前任の有効な退任の申告と --handoff の文書を照らしてから lease を進める"
    verdict: required
    ref: "本文: GATE 3: owner の答え（2026-12-09）"
  - subject: "退任の申告を lease の記録に置き、binding 本人だけが prepare で書き、期限を2時間にする"
    verdict: required
    ref:
      - "本文: P2: plan の初版を書いた（2026-12-09）"
      - "本文: GATE 3: owner の答え（2026-12-09）"
  - subject: "1つの文書を指す有効な退任の申告を1つにし、prepare は置く前・置き場の親を作った直後・置いたあとに照らす"
    verdict: required
    ref: "本文: I3: 実装SO の4回目（2026-12-09・上限）"
  - subject: "take が前任の lease を作る経路を外し、修正の前に prepare した交代に例外を作らない"
    verdict: required
    ref: "本文: GATE 3: owner の答え（2026-12-09）"
  - subject: "2つの統括の prepare の重なりの競合をこの PR で手当てしない"
    verdict: required
    ref:
      - "本文: P2: 設計SO の3回目と、合意しなかった1件（2026-12-09）"
      - "本文: GATE 3: owner の答え（2026-12-09）"
  - subject: "引き継ぎ文書のひな形を、在れば失敗する作り方で置く"
    verdict: required
    ref: "本文: P2: 設計SO の3回目と、合意しなかった1件（2026-12-09）"
  - subject: "前任の退任の申告は「どの後継のための操作か」を表さない"
    verdict: not-required
    ref: "本文: P2: plan の初版を書いた（2026-12-09）"
  - subject: "照合に使う2つの値が同じ記録から来ると、照合は何も確かめない"
    verdict: not-required
    ref: "本文: P2: ゼロベースの代替探索（2026-12-09）"
  - subject: "engine の試験は環境を空にしてから回す"
    verdict: not-required
    ref: "本文: P2: 設計SO の1回目（2026-12-09）"
  - subject: "「手当てしない経路」に入れる前に、起きるまでに要る出来事を1つずつ数える"
    verdict: not-required
    ref: "本文: P2: 設計SO の2回目（2026-12-09）"
  - subject: "裏で回す試験は、worktree でなく commit の写しを対象にする"
    verdict: required
    ref: "本文: GATE I1-0: 変更の前の回を回し直した（2026-12-09）"
  - subject: "同じファイルかは、ファイルが在る時点で -ef で照らす"
    verdict: required
    ref: "本文: I3: 実装SO の3回目（2026-12-09）"
  - subject: "実装SO を4回で止めて先へ進む"
    verdict: not-required
    ref: "本文: I3: 実装SO の4回目（2026-12-09・上限）"
---

# #710 oe handoff take が、前任がいまの generation で退任を申告したことを確かめてから lease を進める

**この episode は着手時（2026-12-09）に枠を作り、作業しながら追記している。** 後追いで再構成した節があれば、その節の冒頭に `reconstructed` と書く。

## なぜこの作業が始まったか

2026-11-20 の夜間の監査が、前の交代の引き継ぎ文書が残っているだけで、`oe handoff take` を打った claude が、生きている統括の lease を退任の扱いにできることを示した。PR #583 で retire が引き継ぎ文書の機械の節を読まなくなってから、lease を進める take が交代の唯一の関門になっている。この委譲は plan-first で、終端は P3（plan を draft PR に載せ、問いを統括へ送って止まる）である。

## P1: 着手（2026-12-09）

- worktree を最新の `origin/master`（`b98c13a`）から作った。ブランチは `fix/#710_take_retire_declaration` である。

### P1: いまの master で確かめたこと（2026-12-09）

issue 本文の行番号は 12-04 の `ccdc36f` のもので、PR #700 と PR #729 のあとに動いている。`b98c13a` で引き直した。

- take が引き継ぎ文書について確かめるのは、ファイルが在るかどうかだけである（`bin/oe-handoff:652`）。
- take は、前任のペインのフォアグラウンドのプロセスから lease を引き（`bin/oe-handoff:872`）、kind・席の宣言の置き場・引き継ぎ文書の置き場・binding・workspace を同じ記録の写しで確かめてから、`oe_lease_advance … planned` を呼ぶ（`bin/oe-handoff:951`）。退任の申告は確かめていない。
- `oe_lease_advance` の planned の説明は「前の generation が退任を申告した（計画的な交代・呼ぶ側が確かめる）」で（`lib/lease.sh:328`）、lib の中では何も確かめていない。planned を呼ぶのは take の1か所と、試験の5か所（`test_lease_handoff.sh`・`test_target_resolve.sh`・`test_handoff_retire.sh`・`test_lease.sh`・`test_oe_recover.sh`）である。
- 前任の lease が無いとき、take は前任のプロセスを binding にして lease を作ってから進める（`bin/oe-handoff:884`〜`:915`）。この経路は申告を確かめる相手の記録そのものを take が作る形である。
- 本物の lease の記録を読むだけで確かめた（書き換えていない）。開いている統括の lease は7件で、`oe tree --lease` に生きて出ている統括はどれも lease を持っていた。lease の無い統括を take が引き継ぐ経路は、いまは使われていない。
- prepare は、機械の節に「前任の lease」と「前任の binding」の行を書いている（`bin/oe-handoff:305`〜`:321`）。値は前任のペインのフォアグラウンドのプロセスから引いたもので、prepare を打ったプロセスが binding 本人かは確かめていない。
- lease の記録の型（`schemas/oe-lease.schema.json`）と検査（`scripts/validate-lease.sh`）は、generation の項目に知らない欄を許さない。lease に申告を書くなら、型と検査の両方に欄を足す。
- prepare を呼ぶ試験は `test_handoff_prepare.sh`・`test_handoff_retire.sh`・`test_lease_handoff.sh`・`test_multi_supervisor.sh` で、どれも `OE_LEASE_DIR` を一時ディレクトリに向けている。`test_oe_entry_identity.sh` はほかの試験を入口越しに回すだけである。
- `test_multi_supervisor.sh` は、(2) と (4) で統括 A に prepare を打たせたあと、(5) で「B の後継が A の席の宣言を渡す」負の場合を組んでいる。prepare が申告を書く形にすると、(5) の時点で A は申告済みになる。完了の条件の3つ目（別の統括の席の宣言だけを渡した take）は、A が申告していない状態で組む必要がある。

## P2: plan の初版を書いた（2026-12-09）

plan の初版は、確かめ方に案2（prepare が最後の段で lease に退任の申告を書き、`oe_lease_advance` の planned がロックの中で確かめる）を推した。その場で決めた理由を残す。

- 案1（機械の節を鍵として読む）を推さなかった理由は2つある。retire が機械の節を読まないと決めた経緯（owner の答え Q84）と食い違うことと、機械の節の値は前任のペインのフォアグラウンドのプロセスから引いたもので、文書を前任本人が書いたことを表さないことである。
- 案3（start が起こした後継のペインを申告に書く）は、P1 で `test_multi_supervisor.sh` を読んでいて思い付いた。この試験は A に prepare を打たせてから「B の後継が A の席の宣言を渡す」負の場合を組んでいる。案2 では、A が申告したあとなら A の申告は有効なので、B の後継の take は進む。前任の申告は「前任が退くこと」を表すが、「どの後継に渡すか」は表さない。案3 はそれを表せる。
- それでも案2 を推したのは、案3 では start を打ち直すと後継がもう1つ起きる問題と、修正の前に start まで済ませた前任から交代する道が別に要る問題があり、案2 で残る形（2人の統括が同じ時間帯に交代し、そのうえで席の宣言を取り違える）に比べて費用が大きいと見たからである。この比べ方は設計SO に当てて確かめる。
- 交代をやめたときの扱いは、取り下げの subcommand より期限を推した。取り下げは打ち忘れると申告が残り続け、残っても表に出ないので、外れたときに危ない側に倒れる。期限は外れたときに take が止まるだけで、安全な側に倒れる。
- 期限の既定の2時間は測った値ではない。このリポジトリの直近の交代で、最後の prepare から take まで約2分だったことだけを確かめた（1件）。

昇格の印: 前任の退任の申告は「前任のための操作」を表す材料だが、「どの後継のための操作か」は表さない。取り違えの検査の組を設計するときは、材料がどちらを表すかを分けて見る（knowledge item 01M8YM0KCXYYD1WYF45GKRNSQS の観測の候補）

## P2: ゼロベースの代替探索（2026-12-09）

確かめ方（plan の DJ-1）を確定する前に、so-compare の選択肢拡張で Codex と Claude の2レーンに代替案を出させた。依頼文と出力は本体のチェックアウトの `tmp/710-take-retire-declaration/so-explore-1/` にある。2レーンとも返った（Codex は `tool_status=not_observed`・Claude は opus 5.5 の high）。

```text
DJ-1 確かめ方
├── 案1 機械の節を鍵として読む → 採否: 不採用（Q84 と食い違う・binding でない claude の prepare でも正しい値の文書ができる＝Claude のレーンの軸3）
├── 案2 prepare が lease に申告を書く（初版の推奨）
│   └── 直し2つを足して採用: take の --handoff を必須にする・文書の照合をロックの中で行う
├── 案3 start が後継のペインを申告に書く → 不採用（Codex のレーンは推した。直しのあとで差は「席の宣言と文書の両方の取り違え」だけ）
├── 案4 lease を進めるのを前任の start に移す（両レーンがそれぞれ出した・新しい種類）→ 不採用（start のあとで前任が退任の扱いになり ④ の手順6 が打てない・take を commit point とした決まりを作り替える）
├── 案5 前任の情報を後継のプロセスの環境変数で運ぶ（Claude のレーン・新しい種類）→ 不採用（申告が lease の記録の外に出る・環境変数の受け継ぎは未確認）
└── 案にしなかった軸: 秘密の値を送信文に入れる・席の宣言に申告を書く・owner の承認・epoch を文書に書く（理由は plan の DJ-1）
```

採ったもの。

- take の引き継ぎ文書の既定は、席の宣言が指す前任のペインから引いた lease の名前で決まる（`bin/oe-handoff:125`〜`:131`・`:645`〜`:651`）。初版の「申告の文書と take の文書を照らす」は、照らす両方が進める相手の lease から来るので、何も確かめていなかった。Claude のレーンが指摘し、コードで確かめた。take は `--handoff` を必須にする。start が送るのは引き継ぎ文書のパスの1行だけなので（`bin/oe-handoff:584`）、後継はそのパスを持っている。
- 照合を写しで行うと、写しとロックのあいだに前任が別の置き場で prepare を打ち直したとき、古い文書のまま進む。2レーンとも指摘した。`oe_lease_advance` の planned に文書のパスを渡し、ロックの中で照らす。初版はこれを「手当てしない経路」に入れていたが、足す引数が1つなので手当てする。
- 打ち直しの prepare が文書の置き換えまで済み、申告を書く段だけが失敗したとき、初版は前の申告を残すので、prepare が「書けなかった」と返したあとも take が通る（Codex のレーン）。prepare は文書を書く前にいまの generation の申告を消し、最後に書く形にした。

採らなかったもの。

- Codex のレーンの推す案3 は採らなかった。案3 を推した理由（A も交代中のときに B の後継が A の席の宣言だけを渡す形）は、`--handoff` を必須にした案2 でも止まる。残る差は、後継が席の宣言と文書のパスの両方を取り違える形だけで、start を作り替える費用に見合わない。この比べ方は設計SO に当てる。
- 新しい種類の案が2つ出た（案4・案5）。`predecision-exploration` の暫定停止条件（新しい種類が出なければ確定に進む）には当たらないので、設計SO の依頼にも選択肢拡張を入れて、もう1回出させる。

Claude のレーンが自分で書いた範囲: schema・`validate-lease.sh`・ほかの試験は読んでいない。試験は回していない。

昇格の印: 照合に使う2つの値が同じ記録から来ていると、照合は何も確かめない。照合を足すときは、両方の値がどこから来るかを書き出してから足す（初版の DJ-9 は既定のパスが進める相手の lease から決まることを見落としていた）

## P2: 設計SO の1回目（2026-12-09）

強い SO（peer-ai-review）を Codex・Claude・Cursor の3レーンで回した。出力は本体のチェックアウトの `tmp/710-take-retire-declaration/so-design-1/`、比べた表と事実検証は同じフォルダの `review-log.md` にある。3レーンとも「直してからなら はい」で、確かめ方の方針（案2 に `--handoff` の必須とロックの中の照合を足した形）には3レーンとも反対しなかった。

採ったもの（plan に入れた）。

- 完了の条件の3つ目の試験は、初版の組み方（A が prepare を打つ前に、B の後継が A の席の宣言だけを渡す）では、A の文書がまだ無いので変更の前でも「文書がありません」で止まり、陽性対照が成り立たない（Claude のレーン）。変更のあとも `--handoff` の引数の検査で止まるだけで、新しい関門を通らない（Codex のレーン）。前の交代の A の文書を足場に置き、`--handoff` 無し・A の文書を渡す・A が申告済みでフォルダの外の B の文書を渡す、の3つに分けた。
- take の打ち直しの経路（lease を進めたあと席の宣言を書く前に止まった take）では、いまの generation は後継自身のものなので、申告を確かめると打ち直しが永久に止まる（Claude と Codex のレーン）。申告を確かめるのは前任を進める経路だけに置く。
- 試験を回す前の隔離が plan に無かった（Codex のレーン）。このセッションの環境には `OE_LEASE_ID`・`OE_GENERATION`・`CLAUDE_PID` があり、試験はそれを受け継ぐ。`env -i` で空にしてから回す包みを GATE I1-0 に入れた。初版の GATE I1-0 は「回す前に写す・回したあとで比べる」で、見つける手段であって防ぐ手段ではなかった。
- 期限は書くときに決めて記録に入れる・take は `OE_HANDOFF_FILE` を読まない・start が送るパスを正規化する・prepare が lease を引けないときに退任済みと resume のあとを見分ける・配る文書では「退任の申告」と書く（自己申告の表と取り違えない）。

採らなかったもの（「手当てしない経路」に理由を書いた）。

- 2人の統括が既定でない同じ置き場に文書を書く形（Codex のレーンの must）。実際の配置では起きず、起きれば文書の上書きで交代そのものが先に壊れる。knowledge item `01M7SDBPDY8JYHDF9QEBCWM8HV` の「いくつもの出来事が重ならないと起きない形は直さず、理由を付けて残す」に従った。止める部品（渡された文書を指す有効な申告が、進める lease のほかに無いことを確かめる）は安いので、2回目で Codex のレーンに反論を聞く。
- 同じ前任が prepare を2つ同時に走らせる形（Codex のレーンの must）。手順に無い操作で、ロックの失敗も重なる必要がある。

初版の誤りのうち、自分で気付けなかったもの: `test_handoff_take.sh` の take は既に `--handoff` を渡していたのに、直す対象に入れていた。grep せずに書いた行だった。

昇格の印: 試験の隔離は「回したあとで本物と比べる」では防げず、見つけるだけである。委譲された子のセッションの環境には、その子自身の lease の変数（`OE_LEASE_ID` など）があり、試験は何もしなければそれを受け継ぐ。engine の試験を回すときは、環境を空にする包みを先に作る（knowledge item 01M6XKTEME9VEC44CMD0NP9N7D の観測の候補）

## P2: 設計SO の2回目（2026-12-09）

Claude と Cursor のレーンは「はい」、Codex のレーンは「直してからなら はい」で must が3件残った。出力は `tmp/710-take-retire-declaration/so-design-2/`。

- 1回目で「手当てしない」とした「2人の統括が同じ置き場に引き継ぎ文書を書く形」は、3レーンがそれぞれ別の角度から崩した。Codex は「名前のある B が `--out` で A の既定のパスを1回渡すだけで起き、prepare が人の節を残すので、混ざった文書が A の席の宣言のパスを B の後継へ運ぶ」、Claude は「作者の理由のうち『文書の上書きで交代が先に壊れる』は誤りで、壊れ方は止まる形でなく気づかれない形」、Cursor は「名前の無い統括が2人いる配置は警告だけで許されていて、どちらも `.oe/handoff.md` を使う」。1つの出来事で起きるので、knowledge item `01M7SDBPDY8JYHDF9QEBCWM8HV` の振り分けでも手当てする側に入る。1回目の自分の振り分けは、起きるまでの出来事の数を数え違えていた。「1つの文書を指す有効な退任の申告は1つだけ」を prepare と take の両方で確かめる形にした。
- 同じ前任の prepare の同時実行は、手当てしないまま残した。理由を Claude のレーンの出したものに差し替えた。どの順でも残る申告は同じ binding が書いたもので、指す文書も同じ前任が `mv` で丸ごと置いたものなので、別の統括の lease が進むことも、前任の書いていない文書で進むことも無い。
- パスの正規化に `_realdir` を使う書き方は誤りだった。`cd` のあとに `pwd -P` を呼ぶので、symlink の直後に `..` があると `mv` の書く場所と違う場所を返す。一時ディレクトリで再現した。PR #700 が同じ理由で足した `_oe_supervisor_abs` を使う。

昇格の印: 「手当てしない経路」に入れるときは、起きるまでに要る出来事を1つずつ書き出して数える。1回目は「2人が同じ置き場を選ぶ」を2つの出来事と数えていたが、片方が1回 `--out` を使うだけで起きた（knowledge item 01M7SDBPDY8JYHDF9QEBCWM8HV の観測の候補）

## P2: 設計SO の3回目と、合意しなかった1件（2026-12-09）

Claude と Cursor のレーンは must 無しの「はい」、Codex のレーンは must 4件の「直してからなら はい」だった。出力は `tmp/710-take-retire-declaration/so-design-3/`。

- 採った3件。どれも Codex のレーンの案で直した。
  - 同じ前任の prepare が重なると、ひな形が人の書いた節を上書きする。prepare は文書が無いと判定してから `cp` でひな形を直に置く（`bin/oe-handoff:413`〜`:415`）ので、判定と書き込みのあいだに別の prepare が文書を仕上げると、`cp` が上書きする。コードで確かめた。2回目まで「同じ前任の重なりは同じ binding の申告しか残さないので安全」としていたが、申告ではなく文書の側に誤りがあった。在れば失敗する作り方（`noclobber`）でひな形を置く。
  - macOS の既定のファイルシステムでは、大文字と小文字だけ違うパスが同じファイルを指す。走査は文字列か `-ef` で同じ文書と判定する。
  - `test_lease.sh` の planned の場合は `delegation` の lease で組まれていて、退任の申告は統括の lease にしか書けない。
- 合意しなかった1件: 2つの統括の prepare の実行が重なったときの競合。走査は prepare の初めに行い申告を書くのは最後なので、そのあいだ（数十秒）は互いの申告が見えない。Codex は must、Claude は should（直すか文言を直す）とした。同じ置き場を2人が使う形に加えて、時間の重なりが2つ要るので、手当てしない経路に置き、直し方（全体のロックの中で「準備中」の申告として置き場を押さえてから文書を置く）を書いた。peer-ai-review の目安の3回に達したので、残った差異として GATE 3 の問いで owner に示す。

ここで設計SO を止めた理由: 3回目の must のうち3件は Codex の案をそのまま入れる直しで、新しい設計判断を足していない。残る1件は、直すかどうかを owner が決める形にした。4回目を回すと、同じ1件の評価が繰り返されると見た（推測）。

## GATE 3: owner の答え（2026-12-09）

owner は判断ボードの7件にすべて推奨どおりに答えた。確かめ方は、前任が lease に書く退任の申告と、渡された文書で確かめる形（DJ-1 の案2）。前任の lease が無いときに take が lease を作る経路は外す（DJ-5）。退任の申告は書いてから2時間で無効にする（DJ-7）。修正の前に prepare した交代は例外なしで止める（DJ-8）。2つの統括の prepare が重なったときの競合は、この PR では手当てしない。残りの設計判断と手当てしない経路は plan の中身のまま、この plan で実装に進む。

## 実装の引き継ぎ（2026-12-09）

plan を書いた子は文脈の使用量が上限に近かったので閉じ、実装は別の子が同じ worktree とブランチで引き継いだ。plan は承認時の commit `001f444` のまま読み、GATE I1-0 から順に進める。

## GATE I1-0: 試験を回す前の隔離（2026-12-09）

- 隔離して回すスクリプト: 本体のチェックアウトの `tmp/710-take-retire-declaration/run-isolated.sh`。試験ごとに `env -i` で環境を空にし、HOME・TMPDIR・PATH・LANG の4つだけを渡す。HOME と TMPDIR は試験ごとに新しい一時ディレクトリで、TMPDIR は `cd -P` で解いた実のパスである。PATH の先頭のディレクトリに、lane の bash（5 か `/bin/bash`）・`launchctl` の偽物（`tests/fixtures/fake-launchctl.sh`）・`tmux` の偽物（呼ばれた引数を記録して終了コード1）を置く。各試験の最初に `bash --version` の1行目を記録する。
- `launchctl` を呼ぶ2つの経路: job を置く側（`OE_LAUNCHCTL`）は、`test_handoff_take.sh`・`test_lease_handoff.sh`・`test_multi_supervisor.sh` が偽物を渡している。`test_handoff_prepare.sh`・`test_handoff_retire.sh`・`test_handoff_start.sh` は渡していないが、このスクリプトの HOME は一時ディレクトリなので、本物の形のガード（`oe_lj_guard_real` の「HOME が実際のホームディレクトリと違う」）で job を置かずに止まる。PATH から直に呼ぶ `launchctl list`（`lib/handoff-state.sh:292`・読むだけ）は、どの試験も偽物を置いていなかったので、このスクリプトの PATH で偽物に向けた。試験のファイルそのものは直していない。
- tmux と ps: prepare・take・retire を呼ぶ試験は、`fake-proc.sh`（`OE_TPI_*`）か PATH の stub で tmux を偽物に向けている。`env -i` で `TMUX` が消えると、stub の無い `tmux` の呼び出しは本物の既定の server に届くので、このスクリプトの PATH に偽物を置いた。ps は読むだけなので本物のままにした。
- 本物の状態の写し: `tmp/710-take-retire-declaration/real-before.sha256`（`~/.claude/state/oe-lease/` の86ファイル・`.oe/supervisors/` の中のファイル・席の宣言・引き継ぎ文書のハッシュ）。作ったのは `snapshot-real.sh` で、読むだけである。

### GATE I1-0: 変更の前の回を回し直した（2026-12-09）

- 最初の「変更の前」の回は、worktree の engine をそのまま対象にして裏で回した。回しているあいだに I1-1 で `lib/lease.sh` を書き換えたので、途中から先の試験は変更のあとのコードで回っていた。46本目で止め、結果は `tmp/710-take-retire-declaration/runs/before-contaminated/` に分けて残した（比べる相手にしない）。
- 回し直しは、`git archive b98c13a` をリポジトリの外の一時ディレクトリに展開した写しで行う。変更のあとの回も、同じく commit の写しを展開して回す（#671 の GATE I1 と同じやり方。git の外に置くので、`git rev-parse` に頼る試験は前後で同じ落ち方になる）。写しで回せば、回しているあいだに worktree を書き換えても結果は混ざらない。

昇格の印: 試験を裏で回すときは、対象を worktree でなく commit の写しにする。worktree を対象にすると、回しているあいだの自分の編集が途中から混ざり、前後の比較の「前」が壊れる

## I1-1: lib に退任の申告を足した（2026-12-09）

- `oe_lease_declaration_state` は、有効かを1語（`not-open`・`not-active`・`none`・`malformed`・`rebound`・`future`・`expired`・`handoff-mismatch`・`valid`）で出す。take が止まる理由の文を、この語から決められるようにするためである。期限の境目は「今が `expires_at` 以降なら無効」にした（`expires_at` ちょうどは無効）。
- 期限の設定 `OE_LEASE_DECLARATION_TTL_SEC` は、空なら既定（7200秒）として読む。engine のほかの設定（`OE_LEASE_LOCK_RETRY` など）が空を既定として読むのに合わせた。正の整数でない値（`abc`・`0`・`-5`）は rc 2 で断る。
- `test_lease.sh` の (6) は、委譲の lease `L1` を planned で進めていた。退任の申告は統括の lease にしか書けないので、`L1` は planned では 12 で止まる。あとの節が `L1` の generation 2 と 3 を前提にしているので、`L1` は前の binding を死なせて recover で進める形に変え、planned の場合は新しい節 (6b) の統括の lease で組んだ。(6b) で作った lease は節の終わりに閉じる。閉じないと、あとの `oe-lease` の verb の節が「自分のプロセスを binding に持つ lease が複数ある」で止まった。
- この commit の時点では take が `oe_lease_advance` に引き継ぎ文書を渡していないので、`test_lease_handoff.sh` は (A) の take で止まる。take は I1-3 で直す（plan の GATE I2 の注記のとおり、途中の commit は単独では通らない）。`test_lease.sh`（250件）・`test_oe_recover.sh`（137件）・`test_target_resolve.sh`（68件）・`test_handoff_retire.sh`（205件）は、隔離して回すスクリプトで bash 5 で通った。`test_lease.sh` は bash 3.2 でも通った。

## I1-2: prepare が本人を確かめて退任の申告を書く（2026-12-09）

- 前任のペインが自分かは、`_lease_of_pane` でなく `oe_tpi_pane_foreground` で見た。`_lease_of_pane` は lease が無いと rc 1 を返すので、「ペインのプロセスが自分か」と「lease があるか」が1つの rc に混ざる。prepare では、先に自分の lease を引き（`oe_lease_find_by_binding`）、そのあとペインのフォアグラウンドのプロセスと自分の pid・開始時刻を比べる順にした。
- この形にすると、機械の節の「前任の lease」の行のうち「記録が無い」と「プロセスを確かめられなかった」は、prepare が先に止まるので、ふつうの順では出なくなる。行そのものは、ペインのプロセスが確かめのあとに入れ替わる形のために残し、「記録が無い」の文だけを DJ-10 のとおり直した。`test_lease_handoff.sh` の (E) の「プロセスを確かめられなければそう書く」は、止まって文書を作らないことを見る形に変えた。
- ひな形を上書きしない作り（DJ-6）の試験は、確かめてから書き込むまでのあいだに、別の書き込みを決まった順で入れられない。`cp` の偽物を PATH に置き、偽物が呼ばれたら人の節の入った文書を先に書いてから本物の `cp` を呼ぶ形にして、「ひな形を置くときに `cp` を呼ばない」ことを見た。変更の前のコードはここで `cp` を呼ぶので、陽性対照で落ちるはずである（I1-3 のあとに確かめる）。
- `test_handoff_prepare.sh` は、自分（pid 910）を binding に持つ統括の lease と、`fake-proc.sh` の偽物の ps と tmux を使う前提の状態に組み直した。session_id の書き分けを試す場合が前任のペインとして渡す `%11`・`%16`・`%98`・`%99` は、どれも自分の端末を指すペインにした（plan の「打ち消す側」の「プロセスとペインは確かめられるが session_id だけ引けない場合として残す」）。止まる場合（期限の設定・`CLAUDE_PID` 無し・lease 無し・resume のあと・退任済み・委譲の lease・前任のペインが自分でない・確かめられない）は、まだ無い文書のパスを渡し、文書ができないことと lease の記録が1バイトも変わらないことを見る。
- 結果: `test_handoff_prepare.sh` は 142件が bash 5 と bash 3.2 の両方で通った。`test_handoff_retire.sh`（205件）と `test_handoff_start.sh` は変わらず通った。`test_lease_handoff.sh` の (E) と (I) の prepare は直したが、このファイルは take の (A) で止まるので、確かめるのは I1-3 のあとである。

## GATE I1-0: 変更の前の回の結果（2026-12-09）

- `b98c13a` の写しで、engine の試験 60本を bash 5 と `/bin/bash` 3.2 の両方で回した（結果は `tmp/710-take-retire-declaration/runs/before/`・14分）。各試験の最初の行の `bash --version` は、lane ごとに 5.2.37 と 3.2.57 の1種類だけだった。
- 終了コードが 0 でなかったのは、bash 5 で4本、bash 3.2 で5本である。どれも #710 の変更の前からあり、変更のあとと比べるときは、同じ試験が同じ件数で落ちることを見る。
  - `test_handoff_take.sh` の「launchctl を呼ばない」: 隔離して回すスクリプトが PATH の先頭に `launchctl` の偽物を置くので、`launchctl list` の呼び出しが偽物の記録に残る。隔離のやり方から来る落ち方である。
  - `test_launchd_job.sh` の3件: 「HOME が実際のホームディレクトリなら断る」場合で、隔離の中では HOME が一時ディレクトリなので断らない。これも隔離のやり方から来る。
  - `test_oe_refute.sh` の4件: 写しは git の外にあるので、`git rev-parse` でリポジトリの最上位を決める場合が落ちる。
  - `test_oe_entry_identity.sh`: 内側で回す `test_handoff_take.sh`（bash 3.2 では `test_oe_recover.sh` も）が落ちるので、外側も落ちる。
  - `test_oe_recover.sh` の1件（bash 3.2 だけ）: codex の子の resume の1行が期待と違う。#710 と関係しない、bash 3.2 での既存の落ち方で、この PR では直さない（報告の範囲の外の発見に書く）。

## I1-3: take が前任の退任の申告を確かめ、start が正規化したパスを送る（2026-12-09）

- take が確かめる順は plan の DJ-9 のとおり、進める lease の退任の申告を `oe_lease_declaration_state` で照らしてから、ほかの lease を `oe_lease_declarations_for` で走査する。止まる文は、状態の語（`none`・`expired`・`future`・`rebound`・`handoff-mismatch` など）ごとに分けた。`--handoff` が無いときは、board が無いときと同じく終了コード 2 にした（使い方の誤りとして）。
- take の引き継ぎ文書の既定を決めていた `_supervisor_name_take` は、take だけが使っていたので消した。`_handoff_default` は役の引数を取らない形にし、prepare・start・retire は自分の lease の名前から決める（いままでと同じ）。
- 陽性対照に回す場合（完了の条件の1つ目・機械の節がほぼ空の文書・(a)・(b)）は、新しい試験のファイル `tests/test_handoff_take_declaration.sh` に分けた。plan の「確かめ方」節は (a)・(b) を `test_multi_supervisor.sh` に足すと書く一方で、陽性対照の段落は「新しい lib の関数を使わない試験のファイルに分けて置く」と書いている。`test_multi_supervisor.sh` は (2) の prepare で新しい振る舞いを前提にするので、後者に合わせた。(c)・(d) と「退任した generation と期限の切れた申告は正しい交代を止めない」場合は `test_multi_supervisor.sh` に足した（(c)・(d) は (2) の申告を受け継ぐので (2) のあと、最後の場合は A の lease を進めるので最後）。
- 陽性対照: `git archive b98c13a` をリポジトリの外に展開した写しに新しい試験のファイルだけを写して回した。bash 5 と bash 3.2 の両方で PASS=1 FAIL=17 になり、4つの場合のどれも、take の出力に「lease … の generation を N に進めた」と「board の宣言を自分へ張り替えた」が出ていた。落ちた理由は「take が lease を進めた」で、試験が新しい関門を見ていることを確かめた。変更のあとのコードでは 18件が通る。
- `test_multi_supervisor.sh` の (d) の「大文字と小文字だけ違うパス」は、`-ef` で同じファイルになるときだけ回し、区別するファイルシステムでは SKIP と出す。隔離の中（APFS の既定）では回った。
- take の終了コード 12（lib がロックの中で退任の申告の消去か書き直しを見つけた）を「済んでいないこと」の文にする分岐は、試験で通していない。写しを取ってからロックを取るまでのあいだに別の書き込みを決まった順で入れる方法が無いためで、lib の側の競合の4つの場合（`test_lease.sh` の (6b)）で 12 を返すことを見ている。

## GATE I1: 変更の前後の試験・shellcheck・本物の状態（2026-12-09）

- I1-3 の commit `9a18193` を `git archive` でリポジトリの外に展開し、engine の試験 61本（変更の前の 60本と、新しい `test_handoff_take_declaration.sh`）を bash 5 と bash 3.2 の両方で回した（16分）。各試験の最初の行の `bash --version` は、lane ごとに 5.2.37 と 3.2.57 の1種類だけだった。
- 変更の前（`b98c13a`）と比べて終了コードか最後の PASS の行が違ったのは、件数が増えた次の5本だけで、両方の lane で同じだった: `test_handoff_prepare.sh`（81→144）・`test_lease_handoff.sh`（97→157）・`test_lease.sh`（192→250）・`test_multi_supervisor.sh`（55→88）・`test_handoff_take_declaration.sh`（新しく 18）。落ちた行（`FAIL:` の行）の一覧は、lease の ID と一時ディレクトリのパスを伏せると、両方の lane で前後が同じだった（GATE I1-0 の結果の節に書いた、隔離のやり方から来る落ち方と、bash 3.2 の既存の1件）。PATH の `tmux` の偽物が記録した呼び出しも、前後で同じ 32行だった。
- shellcheck: 変えたシェルのファイル 13本は、変更の前も後も、engine のディレクトリから `shellcheck -x` で指摘が無かった。途中で `test_handoff_prepare.sh` に出た新しい指摘（使っていない変数2つ・subshell の中の変数の注意）は、I1-3 の commit の前に直した。
- 足したコードに `HOME` の下を読み書きする箇所が無いことを、`bin`・`lib`・`scripts`・`schemas` の足した行を `HOME`・`~/`・`.claude` で grep して確かめた（0件）。
- 本物の状態: GATE I1-0 で写したハッシュと比べると、本物の lease の記録のうち2つのファイルが変わっていた（統括の lease 1つと、その統括の子の委譲の lease 1つ）。変わった時刻は 19:47Z（UTC）で、本物の交代のイベントの記録には、同じ分に、別のワークスペースの名前のある統括の計画的な交代（server の番号は本物の tmux server の番号）があった。試験は偽物の server の番号（4242・900）を使い、`OE_LEASE_DIR` を一時ディレクトリに向けて回したので、試験が書いたものではないと判断した。席の宣言と引き継ぎ文書のハッシュは変わっていなかった。

## I1-4: 配る文書と注記（2026-12-09）

- `bin/README.md` の oe-handoff の節に「退任の申告（#710）」の段落を足し、書く・有効・文書の流れ・take が止まったときの次の手・take の打ち直し・交代をやめたとき・範囲の外を書いた。走るセッションの表の prepare と take の行、止めるものの一覧、#671 の段落の take の既定の文、oe-lease の節の記録の説明も直した。
- `canonical/skills/doc-flow-guardrail/SKILL.md` の ④ の手順1・4・5・6 と後継の段落、③ の手順5 を、plan の DJ-10 のとおり直した。手順6 の「申告を直す」は retire が照らす自己申告の表のことなので、「自己申告を直す」と書き、退任の申告と分けた。
- `bin/oe-handoff` の冒頭の注記と usage（take の `--handoff` を必須の形にした・`OE_HANDOFF_FILE` を take が読まないこと・`OE_LEASE_DECLARATION_TTL_SEC`）、`lib/lease.sh` の冒頭（記録の形・期限の env・戻り値 12）を直した。
- 配る文書の足した行で「申告」が「退任の申告」か「自己申告」の形でしか出ないことを grep で確かめた。シェルのファイル（注記と usage）を触ったので、plan のとおり GATE I1 をもう一度通す。

## GATE I1 をもう一度（I1-4 のあと・2026-12-09）

- I1-4 で `bin/oe-handoff` と `lib/lease.sh` の注記と usage を触ったので、I1-4 の commit `5952874` の写しで engine の試験 61本を両方の lane でもう一度回した（16分）。各試験の終了コードと最後の PASS の行、落ちた行の一覧は、I1-3 の commit の回とまったく同じだった。shellcheck は2つのファイルとも指摘が無かった。
- 本物の状態: 1回目の GATE I1 のあとに写したハッシュと比べると、同じ2つの lease の記録のファイルがまた変わっていた。別のワークスペースの名前のある統括の lease が、20:28Z（UTC）に generation 2 から 3 に進んでいて、子の委譲の lease の epoch も同じ分に増えていた。本物の統括の計画的な交代で、試験は一時ディレクトリの lease だけを使うので、試験が書いたものではない。席の宣言と引き継ぎ文書のハッシュは変わっていなかった。この統括の交代は、修正の前の engine（本体のチェックアウトの `~/bin/oe`）で行われたので、lease に退任の申告は無い。

## I2-1: engine の decision（2026-12-09）

- `docs/decisions/2026-12-09-decision-710-take-retire-declaration.md` を置いた。決定は、take が前任の有効な退任の申告と `--handoff` の文書を照らすこと・退任の申告を lease の記録に置き binding 本人だけが prepare で書くこと・期限・`--handoff` を必須にすること・1つの文書を指す有効な退任の申告を1つにすること・take が前任の lease を作らないこと・修正の前に prepare した交代に例外を作らないこと・ひな形の置き方の8つである。決めていないことに、2つの統括の prepare が重なったときの競合・席の宣言と文書の両方の取り違え・codex で動く統括の交代・#495 との関係を書いた。
- decision の中の lib と oe-handoff についての記述（prepare が期限の設定を検査してから `CLAUDE_PID` を確かめること・退任の申告を書いても消しても epoch を増やさない・同じ文書かを文字列か `-ef` で決める・ひな形を noclobber で置く）は、`lib/lease.sh` と `bin/oe-handoff` を読んで合わせた。status は draft にし、PR を ready にするときに plan・episode とそろえる。

## GATE I2: 受入と言葉（2026-12-09）

- 受入 A1〜A12 を、I1-4 の commit の写しで回した試験の出力の行と照らした。A1（`test_handoff_take_declaration.sh` の [1]・[1b]）、A2（`test_lease_handoff.sh` の通しの場合と既存の試験）、A3（同じファイルの [2]・[3] と `test_multi_supervisor.sh` の (c)・(d)）、A4・A6・A11 の prepare の側（`test_handoff_prepare.sh`）、A5・A11 の take の側・A12（`test_lease_handoff.sh`）、A7（`test_lease.sh` の 12 と 3 の場合）、A9（GATE I1 の2回）は、試験の行があって通っていた。
- 漏れが2つあった。1つは A8 の「形の違う値を断る」で、検査のスクリプトに退任の申告の型の検査はあったが、落ちる側を通す試験が無かった。`test_lease.sh` の (9) に、正しい形が通る2件と、知らない項目・相対パス・UTC でない時刻・期限の欠け・整数でない pid・オブジェクトでない値が落ちる6件を足し、両方の lane で通した（258件）。もう1つは A10 で、README の oe-handoff の節の retire の箇条と `doc-flow-guardrail` の ④ に、retire が照らす自己申告の表を「申告」とだけ書いた箇所が5つ残っていた。DJ-10 が名前を挙げた2か所だけを直していたためで、「自己申告」に直し、plan の「ゲート3 のあとの変更」節に補正として書いた。
- 言葉: `git diff origin/master...HEAD` の足した行から、動詞の連用形を名詞にした語（「直し」「確かめ」の形）を取り出し、master の文書とコードに無いものを数えた。承認した plan の commit `001f444` に無い文で当たったのは、「`CLAUDE_PID` の確かめ」と「`test_handoff_retire.sh` の直し」の2つで、目的語と動詞の形に直した。足した行の「段」「足場」「包み」「塞」は、どれも `001f444` の時点の plan と episode の文で、そのまま残した。助詞をまたいだ語句を拾う最初の数え方は、普通の言い回しばかりを拾ったので使わなかった。
- `test_lease.sh` を触ったので、実装SO のあとに GATE I1 をもう一度通すときに、この修正も含めて全体を回す。

## I3: 実装SO の1回目（2026-12-09）

- 強・2レーン（Codex と Claude）で、`git diff origin/master...HEAD`（`d6165e7`）を見せた。依頼文と出力は本体のチェックアウトの `tmp/710-take-retire-declaration/prompt-impl-1.md` と `so-impl-1/` にある（gitignore の対象）。試験とエンジンのコマンドは走らせないように頼んだ。Codex（gpt-6.2-sol・道具の使用は観測されず）は「直してからなら はい」で must 3件、Claude（opus 5.5）は「はい」で should 1件と nit 7件だった。
- 「変更を外しても試験が通る」という Codex の3つの主張は、写しのコードを1か所ずつ壊して試験を回して確かめた。ひな形の作り方（`set -C`）を外すと人の節が残ることを見る既存の試験が11件落ち、start の正規化を外すと3件落ちたので、この2つは当たらなかった。照らす順（前任の退任の申告との照合と、ほかの統括の退任の申告の走査）を逆にしたときは、どの試験も落ちなかったので当たっていた。
- 採ったもの（直した）:
  - prepare の既定の置き場を、自分のプロセスを binding に持つ lease の名前から決める（Codex の must・Claude の nit・plan の補正）。
  - 試験用の時刻 `OE_LEASE_NOW_EPOCH` は、lease の置き場が既定のときは効かない（両レーン・plan の補正）。この変数は master の `lib/lease.sh` に前からあり、ほかのコマンドにも同じ形の試験用の変数（`OE_VITALS_NOW_EPOCH` など）がある。直したのは lease の変数だけである。
  - 同じ文書かの判定に、英字の大文字と小文字だけの違いを足した（Codex の should・plan の補正）。改行のあるパスを使わない（Codex の must の後半・plan の補正）。
  - prepare の失敗の文の終了コード（両レーン）・take の 12 の文に期限切れ（両レーン）・resume のあとで退任した generation の案内（Claude）。
  - 試験: 照らす順を見る (c) の重なりの場合（壊した写しで落ちることを確かめた）・相対パスを渡した start・修正の前の take が lease だけを進めた形からの打ち直し・交代が済んだあとに前の交代の文書で打つ take（完了の条件の1つ目を実際に起きる形で）・[1b] の打ち直しの案内・ロックが取れないときの終了コード・名前のあるワークスペースの既定の置き場と lease の無いプロセス・改行のあるパス・lib の大文字と小文字の判定と試験用の時刻。
  - 配る文書: 期限の「既定」・空の値・`--handoff` が無いときの exit 2・同じ文書の決め方・prepare が名前を取る lease。
- 採らなかったもの:
  - 同じパスの文書を前任が差し替えた形と、take が文書を確かめてからロックを取るまでに文書が消えた形（Codex の must の前半）。退任の申告は、前任本人が期限のうちにそのパスについて書いたもので、文書の中身は prepare のあとに人が書き足すので、中身で結べない（plan の DJ-1 の設計どおりの限界で、Claude も同じ見立てだった）。守るのは取り違えで、前任本人が文書を差し替える操作は手順に無い。
  - 親のディレクトリが無いときに、走査のパスが symlink を解かない形（Claude の nit 1）。`/tmp` の下の置き場を、退任の申告のあとにディレクトリごと消し、期限のうちに同じ `--out` で別の統括が prepare する形に限られ、take の走査が両方の後継を止めるので、lease を誤って進めない。
  - prepare が文書を置いたあと、退任の申告の書き込みだけが失敗する境目の試験（Codex の should）。最後の書き込みだけを失敗させる手段が無く、そのときの lease の状態（退任の申告が無い）は「消したあとに止まる」場合の試験と同じで、take はそれで止まる。
- 変えた試験を作業中のツリーの写しで両方の lane で回し、変更の前からある1件のほかは通った。全体の GATE I1 は、実装SO が合意してから回す。

## I3: 実装SO の2回目（2026-12-09）

- 1回目の修正（`a5f438a`）を見せ、採らなかった3件の理由を反証してもらった。両レーンとも「直してからなら はい」で、1回目の指摘はどれも解けたと答えた。Codex は must 3件、Claude は must 1件だった。
- 採ったもの（直した）:
  - 1回目に採らなかった「親のディレクトリが無いときに、走査のパスが symlink を解かない形」を、Codex が実際に起きる手順で示した。別の統括の退任の申告だけが期限切れで消えると、もう一方の退任の申告が、ほかの統括が書いた文書を指したまま有効に残り、その文書で take が進む。正規化を `oe_handoff_path_abs` に替え、在るいちばん近い祖先を実のパスに直して無い部分を足すようにした。たどった先の実のパスに改行がある場合も止まる（Codex の must 3）。
  - 試験用の時刻の判定に、末尾の / と symlink の別表記と、読み込んだあとで HOME だけを変えた形を足した（Codex の must 1・Claude の nit）。
  - 試験の環境から `OE_HANDOFF_FILE` を外した（Claude の must）。シェルの設定で export されていると、1回目に足した `--out` の無い prepare の試験が、本物の引き継ぎ文書の機械の節を書き換える。この作業の試験は `env -i` の隔離で回していたので、本物の文書には届いていない。
  - prepare の workspace の照合（Claude の should）。master でも、Bash の cwd が worktree に移ったまま `-w` 無しで prepare と start を打つと、後継の take が workspace の照合で止まっていた。その止まり方を、何も書く前に寄せた。
  - prepare の案内を、start に `--handoff` を付ける形にした（両レーン）。英字の大文字と小文字だけの違いは、どちらかのファイルが無いときだけ同じ文書と読む（Codex の should）。
  - 1回目に採らなかった「最後の退任の申告の書き込みだけが失敗する境目の試験」を足した（両レーン）。「手段が無い」は誤りで、mv の偽物で文書の置き場への mv のあとだけロックを取れば作れた。
  - (c) の重なりの試験の前提を確かめる・古い註・plan の行の順・decision の「既定」の言葉（両レーンの nit）。
- 採らなかったもの:
  - take が文書を確かめてからロックを取るまでに文書が消える形（Codex の should）。ロックの中で文書があるかを見ても、見た直後に消える窓は残り、閉じられない。後継は start が送った時点で文書を読んでいる。Claude も、1回目の理由が成り立つと答えた。
  - APFS の Unicode の正規化（NFC と NFD）の違い（Claude の nit）。食い違うのは、無い部分のパスを2人の統括が別の正規化で打った場合に限られる。両方の退任の申告が残っても、take の走査はファイルがあれば `-ef` で同じ文書と読み、両方の後継を止めるので、lease を誤って進めない。
- 足した試験は、修正を1つずつ外した写しで落ちることを確かめた（正規化を戻すと8件、時刻の判定を戻すと3件、workspace の照合を外すと4件）。

## I3: 実装SO の3回目（2026-12-09）

- 2回目の修正（`00e2ff6`）を見せた。Claude は「はい」（must 無し・should 1件・nit 3件）、Codex は「直してからなら はい」（must 3件）だった。2回目の指摘はどれも解けたと、両レーンが答えた。
- 置き場を作る前の照合が見落とす形が、また2つ出た。無い部分の `..` の先に symlink がある形（Codex の must・Claude の nit）と、APFS が同じ名前と読む Unicode の正規化の違い（Codex の must。2回目に採らなかった件で、Claude も「lease を誤って進めない」という理由の後半は成り立たないと書いた）である。どちらも、ほかの統括の退任の申告だけが有効に残ると、こちらの文書でその統括の lease が進む。綴りを1つずつ扱うのをやめ、文書を置いたあとに `-ef` でもう一度照らす形にした。文書を置いたあとなら、同じファイルかをファイルシステムに聞ける。見つかれば退任の申告を書かずに止まり、自分が作った文書なら消す。
- 手元で確かめたこと: bash の `pwd -P` は、symlink でない要素を打った綴りのまま返す（`(cd -P /USERS && pwd -P)` が `/USERS`）。APFS では NFC と NFD の名前が同じファイルになり、`-ef` が真になる。
- ほかに採ったもの: workspace の照合を `-ef` に替えた（Codex の must。take の照合は master にあり、同じ誤りを持っていた）。試験用の時刻の判定は既定として選んだ置き場を覚える形にした（Codex の should・Claude の nit）。prepare の案内に `-w` と引用符を足し、doc-flow-guardrail の手順1と5を合わせた（Claude の should・Codex の should と nit）。take は文書の実のパスを入口で一度だけ決める（Codex の nit）。
- 採らなかったもの:
  - take が文書を確かめてからロックを取るまでに文書が消える形（Codex の should・3回続けて出た）。Codex も、ロックの中で確かめても直後に消える窓は閉じないと認めている。Claude は理由が成り立つと答えた。消えたあとに retire を打てば、文書が無いので止まる。
  - `oe register root` が `-w .` のような相対の workspace をそのまま lease に残すこと（Codex が触れた）。登記の側の作りで、この issue の外である。報告に書く。
- 足した試験は、修正を外した写しで落ちることを確かめた（置いたあとの照合を外すと9件、workspace の照合を戻すと prepare で4件・take で1件）。

## I3: 実装SO の4回目（2026-12-09・上限）

- 3回目の修正（`645e784`）を見せ、最後の回なので must を「lease を誤って進める、または本物の文書を壊す」ものに限って挙げてもらった。Claude は「はい」（must も should も無し・nit 5件）、Codex は「直してからなら はい」（must 2件）だった。3回目の指摘はどれも解けたと、両レーンが答えた。
- 採ったもの（直した。この修正は実装SO に見せていない）:
  - 無い部分の `..` と symlink を重ねたパス（`missing/../link/../docs/handoff.md`）で、ほかの統括の在る文書を指すと、初めの照合は文字の上で畳んだ別のパスを照らし、文書の機械の節を書き換えてから、置いたあとの照合で気づく（Codex の must 1）。置き場の親を作った直後、文書に何か書く前にもう一度照らすようにした。親が在るので正規化は実のパスになり、文書が在れば `-ef` も効く。試験 [52] で、ほかの統括の文書が1バイトも変わらないことを見る。
  - 置いたあとの照合で文書を消すとき、2つの prepare が重なると、置いたあとで別の prepare が置き換えた文書を消しうる（Codex の must 2 の前半）。置いたときのデバイスと inode を覚え、同じファイルのときだけ消すようにした（試験 [53]。stat の偽物で、記録した直後に置き換える）。`rm` の成否も見る（Claude の nit）。
  - 案内の `start` の行を `-w`（実のパス）と `--handoff` 付きの1行で出し、start の案内の take の行のパスも引用符で囲んだ（Codex の should・Claude の nit）。`CREATED=0` の分岐の案内に、相手の統括へ知らせることを足した（Claude の nit）。decision の決定3と決定4の言い方を、いまのコードに合わせた（Claude と Codex の nit）。
- 採らなかったもの（実装SO の残り）:
  - 2つの prepare が重なったときの競合（Codex の must 2 の後半）。B が文書を置いてから消すまでのあいだに、A の後継が take を打つと、A の lease が進みうる。Codex は、競合が確定するまで文書を最終のパスに置かないか、prepare と take を共通のロックで直列にすることを勧めた。重なりの競合は GATE 3 で owner がこの PR では手当てしないと決めた経路で、3回目の修正はこの窓を新しく作ったのではなく、前は A の申告がこちらの文書を指したまま残っていた形を、窓の長さまで縮めたものである。
  - take が文書を確かめてからロックを取るまでに文書が消える形（Codex の should・4回続けて出た）。Claude は理由が成り立つと答えた。
  - retire の workspace の照合と、lib の `_oe_lease_realdir` が、まだ `cd` で比べていること（Claude の nit）。`oe register root` が相対の workspace をそのまま lease に残すこと（両レーン）。どちらも #710 の外で、報告に書く。
- 全体の試験（GATE I1）を `645e784` の写しで回したとき、`test_envelope.sh` が両方の bash で落ちた。この試験は `/tmp` の決まったパスに書くので、2つの bash を同時に回すと衝突する。1つずつ回すと両方とも通った。最後の全体の試験は1つずつ回す。

## GATE I1 を最後に（実装SO の修正のあと・2026-12-09）

- 4回目の修正の commit `b0c3685` を `git archive` でリポジトリの外に展開し、engine の試験 61本を bash 5 で回し終えてから bash 3.2 で回した（15分）。2つの bash を同時に回すと `test_envelope.sh` が衝突するので、1つずつにした。`b0c3685` のあとの2つの commit は文書だけを変えている。
- I1-4 の commit `5952874` の回と比べて、終了コードか最後の PASS の行が違ったのは、件数が増えた6本だけで、両方の lane で同じだった: `test_handoff_prepare.sh`（144→202）・`test_handoff_take_declaration.sh`（18→19）・`test_lease_handoff.sh`（157→173）・`test_lease.sh`（250→268）・`test_multi_supervisor.sh`（88→95）・`test_supervisor_dir.sh`（50→58）。0 でない終了コードは、GATE I1-0 の結果の節に書いた、隔離のやり方から来る落ち方と、bash 3.2 の既存の1件だけだった。PATH の `tmux` の偽物が記録した呼び出しは、`5952874` の回と1バイトも違わなかった。
- 本物の状態: 2回目の GATE I1 のあとに写したハッシュと比べると、lease の記録・リポジトリの席の宣言・既定の引き継ぎ文書は変わっていなかった。変わっていたのは、名前のある2人目の統括の置き場の中のファイルで、その統括の引き継ぎ文書と席の宣言が新しく置かれ、作業のメモ4つが書き換えられていた。変わった時刻は 21:45Z〜21:49Z（UTC）で、この回を始める前である。引き継ぎ文書には人が書く節が埋まっていて、試験が使う一時ディレクトリのパスや偽物の server の番号は入っていなかった。その統括が修正の前の engine で prepare を打ったと判断した。
- この統括の交代は、修正の前の engine で prepare したので、lease に退任の申告が無い。この PR をマージして配ったあとに後継が take を打つと止まり、前任が prepare を打ち直せば進む（DJ-8 で owner が決めたとおり）。統括への報告に書く。

## I3: PR を ready にした（2026-12-09）

- PR の本文を、変わること（期限の既定・prepare の3回の照合・workspace の `-ef` の照合・案内の1行）・確かめたこと・手当てしていない経路・実装SO の4回の表に合わせて書き直し、`gh pr ready 743` で ready にした。同じときに plan と decision を stable にし、episode を in-development にした（episode は closure で stable にする）。
- Copilot のレビューを1回依頼した（`gh pr edit 743 --add-reviewer @copilot`・PR の timeline に `review_requested` が 22:12:04Z に入った）。

## I3: Copilot のレビュー（2026-12-09・1回）

- Copilot のレビューは、インラインの指摘が0件で、概要に1件だけあった。prepare と start の案内が `oe-handoff` を呼んでいるが、通常の sync はこの名前を PATH に置かないので、貼ると `command not found` になる、という指摘である。
- 確かめると正しかった。sync が `~/bin` に置く engine のコマンドは `oe`・`oe-tree`・`oe-hookfire` などで、`oe-handoff` は無い。`doc-flow-guardrail` も「verb は入口 `oe` から `oe <verb>` で呼び、`oe-<verb>` の素の名前は使わない」と決めている。master も案内の中で `oe-handoff` の名前を使っているが、実装SO の4回目の修正で、prepare の案内の start の行と start の案内の take の行を「そのまま走らせる」1行にしたので、この PR で貼って走らせる行になった。
- この2行を `oe handoff start …` と `oe handoff take …` の形にし、`test_handoff_prepare.sh` の期待を直し、`test_handoff_start.sh` に take の行の場合 [4] を足した。元の名前に戻した写しで、足した確認が落ちることを見た。README の案内の説明にも入口から呼ぶ形を書いた。
- master から残っている、`oe-handoff` の名前を走らせる行として出す箇所（retire の下見のあとの `oe-handoff retire --execute` など）は、この PR では直さない。統括への報告に書く。

## GATE I1 を Copilot の修正のあとに（2026-12-09）

- Copilot の指摘で `bin/oe-handoff` と試験を触ったので、`1aaef50` の写しで engine の試験 61本を、bash 5 のあと bash 3.2 の順にもう一度回した（17分）。`b0c3685` の回と比べて違ったのは、件数を足した `test_handoff_prepare.sh`（202→203）と `test_handoff_start.sh`（9→12）だけで、両方の lane で同じだった。0 でない終了コードの試験の一覧と、PATH の `tmux` の偽物の記録も、`b0c3685` の回と同じだった。
- 本物の状態は、回す直前と直後に写して比べた。lease の記録が1つ増えていた。別のワークスペースの委譲の lease で、作られた時刻は 22:31Z（UTC）である。名前のある2人目の統括の置き場にも、依頼の書面が1つ増えていた（22:38Z）。どちらも本物の作業で、試験は一時ディレクトリの lease だけを使うので、試験が書いたものではない。リポジトリの席の宣言と既定の引き継ぎ文書は変わっていなかった。

## Closure（2026-12-09）

tier: heavy（意図して起動した代替探索・設計SO・実装SO があり、途中の撤回と方針の転回、棄却した選択肢がある）。

### closure gate

- Context / なぜ: 冒頭の「なぜこの作業が始まったか」の段落が自己完結している（`本文: なぜこの作業が始まったか`）。
- 次の消費者:
  - マージして配ったあとに交代する統括。修正の前の engine で prepare した交代は take で止まり、前任が prepare を打ち直せば進む。この確かめのあいだにも、名前のある2人目の統括が修正の前の engine で prepare していた（`本文: GATE I1 を最後に（実装SO の修正のあと・2026-12-09）`）。
  - 2つの統括の prepare の重なりの競合を手当てするなら、その担当。筋書きと直し方の案は plan の「手当てしない経路」節にあり、実装SO の4回目が挙げた窓は `本文: I3: 実装SO の4回目（2026-12-09・上限）` にある。
- follow-up routing（「起票の案」は統括への報告 `.oe/report-710-impl.md` に書き、起票するかは統括が決める）:
  - 2つの統括の prepare の実行が重なったときの競合（設計SO の3回目と実装SO の4回目の Codex のレーンの must）→ owner が GATE 3 でこの PR では手当てしないと決め、decision の「決めていないこと」に書いた。手当てするかを決める起票の案を統括への報告に書く（`本文: P2: 設計SO の3回目と、合意しなかった1件（2026-12-09）`・`本文: I3: 実装SO の4回目（2026-12-09・上限）`）。
  - 後継が席の宣言と文書のパスの両方を別の統括のものに取り違えて渡す形・`CLAUDE_PID` を書き換えて名乗る形・同じ前任が prepare を2つ同時に走らせる形 → 追わない。理由は plan の「手当てしない経路」節と decision の「決めていないこと」にある（前の2つは複数の出来事の重なりかわざと作った入力が要り、3つ目は害が「prepare が失敗を返したのに有効な退任の申告が残る」ことに限られ、手順は prepare を打ち直すと決めた）。`本文なし: plan の節に書き、episode の本文には書いていなかった`
  - 交代をやめたのに後継のペインを閉じ忘れ、その後継が期限のうちに take を打つ形 → 追わない。owner が GATE 3 で2時間の窓を受け入れた。前任が後継のペインを閉じることを、`bin/README.md` と `doc-flow-guardrail` の ④ の手順6 に書いた（`本文: GATE 3: owner の答え（2026-12-09）`）。
  - take から retire までのあいだ、または期限が切れたあとに、別の統括の prepare が同じ置き場の文書を上書きする形 → 追わない。lease は誤って進まず、同じリポジトリの2人の統括が同じ置き場を使わない決まりを配る文書に書いた（plan の「手当てしない経路」節）。`本文なし: plan の節に書き、episode の本文には書いていなかった`
  - 前任本人が同じパスの文書の中身を差し替える形 → 追わない。退任の申告はパスを指し、prepare のあとに人が節を書き足すので、中身では結べない（`本文: I3: 実装SO の1回目（2026-12-09）`）。
  - 退任の申告の記録を、retire の自己申告の検査（#495）で使うか → #495 で扱う。decision の related と「決めていないこと」に書いた。`本文なし: decision に書き、episode の本文には書いていなかった`
  - 試験用の時刻の変数のうち、直したのは `OE_LEASE_NOW_EPOCH` だけで、`OE_VITALS_NOW_EPOCH`・`OE_UNDELIVERED_NOW_EPOCH` は本物の環境でも効く → 起票の案を統括への報告に書く（`本文: I3: 実装SO の1回目（2026-12-09）`）。
  - 既存の試験の一部が、PATH から直に呼ぶ `launchctl list` と `tmux list-panes -a` を偽物に向けていない（どちらも読むだけで、master からある）。plan の GATE I1-0 は「回す前に plan のステップとして直す」と決めていたが、試験のファイルは直さず、隔離して回すスクリプトの PATH で偽物に向けた。plan の「ゲート3 のあとの変更」節に記録し、級の判断を統括に求める。試験のファイルを直す起票の案も報告に書く（`本文: GATE I1-0: 試験を回す前の隔離（2026-12-09）`）。
  - take が文書を確かめてからロックを取るまでに文書が外から消える形 → 追わない。ロックの中で確かめても直後に消える窓は閉じず、Claude のレーンも理由を認めた（`本文: I3: 実装SO の4回目（2026-12-09・上限）`）。
  - retire の workspace の照合（`bin/oe-handoff` の `_realdir`）と lib の `_oe_lease_realdir` が、まだ `cd` の結果の文字列で比べている → 起票の案を統括への報告に書く（`本文: I3: 実装SO の4回目（2026-12-09・上限）`）。
  - `oe register root` が相対の workspace をそのまま lease に残す → 起票の案を統括への報告に書く（`本文: I3: 実装SO の4回目（2026-12-09・上限）`）。
  - `test_envelope.sh` が `/tmp` の決まったパスに書くので、2つの bash で同時に回すと落ちる → 起票の案を統括への報告に書く（`本文: GATE I1 を最後に（実装SO の修正のあと・2026-12-09）`）。
  - `test_oe_recover.sh` の bash 3.2 だけで落ちる1件 → #710 の変更の前からある。起票の案を統括への報告に書く（`本文: GATE I1-0: 変更の前の回の結果（2026-12-09）`）。
  - `bin/README.md` のうち take と関係しない古い文（retire が機械の節の pid を読むと書いた段落など）→ plan の「この plan の範囲」節が直さないとした。起票の案を統括への報告に書く。`本文なし: plan の範囲の節に書き、episode の本文には書いていなかった`
  - codex で動く統括は計画的な交代を打てない → 追わない。いま codex の統括はおらず、decision の「決めていないこと」に書いた（`本文: I2-1: engine の decision（2026-12-09）`）。
  - master から残っている、`oe-handoff` の名前で走らせる行を出す箇所（retire の下見のあとの `oe-handoff retire --execute` など）→ 起票の案を統括への報告に書く（`本文: I3: Copilot のレビュー（2026-12-09・1回）`）。
  - peer-ai-review で、採らなかった指摘の理由を次の回の依頼に入れて反証させると、実装SO では1回目に採らなかった3件のうち2件と、2回目に採らなかった1件が崩れた。理由を反証させることをスキルの手順に書くか → peer-ai-review のスキルの話で、このブランチの変更と関係ない仕組みなので、起票の案を統括への報告に書く（`本文: I3: 実装SO の2回目（2026-12-09）`・`本文: I3: 実装SO の3回目（2026-12-09）`）。
  - 名前のある2人目の統括が、修正の前の engine で prepare した交代の途中にいる → マージと配る時期の注意として、統括への報告に書く（`本文: GATE I1 を最後に（実装SO の修正のあと・2026-12-09）`）。
  - 置いたあとの照合で文書が前から在った（`CREATED=0`）ときの分岐と、take の終了コード 12 を文にする分岐は、試験で通していない → 追わない。重なりや割り込みを決まった順で起こす手段が試験に無く、lib の側の 12 は `test_lease.sh` で見ている（`本文: I1-3: take が前任の退任の申告を確かめ、start が正規化したパスを送る（2026-12-09）`・plan の「ゲート3 のあとの変更」節の I3 の記録）。
- 昇格の判定（frontmatter の `promotion` に1件ずつ置いた。理由は次のとおり）:
  - take は前任の有効な退任の申告と `--handoff` の文書を照らしてから lease を進める → required。decision の決定1・4に入れた（`本文: GATE 3: owner の答え（2026-12-09）`）。
  - 退任の申告を lease の記録に置き、binding 本人だけが prepare で書き、期限を2時間にする → required。decision の決定2・3に入れた。lease に置く理由は初版の plan の節に、期限を owner が決めたことは GATE 3 の節にある（`本文: P2: plan の初版を書いた（2026-12-09）`・`本文: GATE 3: owner の答え（2026-12-09）`）。
  - 1つの文書を指す有効な退任の申告を1つにし、prepare は置く前・置き場の親を作った直後・置いたあとに照らす → required。decision の決定5に入れた（`本文: I3: 実装SO の4回目（2026-12-09・上限）`）。
  - take が前任の lease を作る経路を外し、修正の前に prepare した交代に例外を作らない → required。decision の決定6・7に入れた（`本文: GATE 3: owner の答え（2026-12-09）`）。
  - 2つの統括の prepare の重なりの競合をこの PR で手当てしない → required。decision の「決めていないこと」に、理由と一緒に入れた。手当てしない理由は設計SO の3回目の節に、owner が決めたことは GATE 3 の節にある（`本文: P2: 設計SO の3回目と、合意しなかった1件（2026-12-09）`・`本文: GATE 3: owner の答え（2026-12-09）`）。
  - 引き継ぎ文書のひな形を、在れば失敗する作り方で置く → required。decision の決定8に入れた（`本文: P2: 設計SO の3回目と、合意しなかった1件（2026-12-09）`）。
  - 前任の退任の申告は「どの後継のための操作か」を表さない → not-required。既存の knowledge item `01M8YM0KCXYYD1WYF45GKRNSQS`（材料が全部相手のものになる組）と同じ種類なので、新しい item にせず観測に書いた（`本文: P2: plan の初版を書いた（2026-12-09）`）。
  - 照合に使う2つの値が同じ記録から来ると、照合は何も確かめない → not-required。同じく `01M8YM0KCXYYD1WYF45GKRNSQS` の種類で、観測に書いた（`本文: P2: ゼロベースの代替探索（2026-12-09）`）。
  - engine の試験は環境を空にしてから回す（委譲された子のセッションの変数を受け継がせない）→ not-required。既存の knowledge item `01M6XKTEME9VEC44CMD0NP9N7D`（試験が知らない環境変数）を広げる内容なので、観測に書いた（`本文: P2: 設計SO の1回目（2026-12-09）`）。
  - 「手当てしない経路」に入れる前に、起きるまでに要る出来事を1つずつ数える → not-required。既存の knowledge item `01M7SDBPDY8JYHDF9QEBCWM8HV` を当てるときの注意なので、観測に書いた（`本文: P2: 設計SO の2回目（2026-12-09）`）。
  - 裏で回す試験は、worktree でなく commit の写しを対象にする → required。knowledge item `01M9BVM67ERZGGJ2D6J1172ZPA` に収穫した（`本文: GATE I1-0: 変更の前の回を回し直した（2026-12-09）`）。
  - 同じファイルかは、ファイルが在る時点で `-ef` で照らす → required。knowledge item `01M9BVM67E2MP4QTGB86B7T75C` に収穫した（`本文: I3: 実装SO の3回目（2026-12-09）`）。印は付けていなかったが、4回の実装SO を通して繰り返し出た形なので closure で判定した。
  - 実装SO を4回で止めて先へ進む → not-required。止める回数は brief と plan の I3 が決めていて、残った差異は PR の本文とこの episode に書いた（`本文: I3: 実装SO の4回目（2026-12-09・上限）`）。
- status: stable（達成）。plan と decision は PR を ready にしたときに stable にした（`本文: I3: PR を ready にした（2026-12-09）`）。
- evidence anchor: 試験の結果・SO の出力・レビューのログ・隔離して回すスクリプト・本物の状態のハッシュは、本体のチェックアウトの `tmp/710-take-retire-declaration/` にあり、揮発する。件数・落ちた行・採否・本物の状態で変わったファイルとその理由は、本文の各 GATE と I3 の節に転記してある。本物の状態のハッシュの一覧は、本物の lease の ID を含むので転記しない。`本文なし: 転記しない理由は本文に書いていなかった`
- SO 証跡: closure の外部チェックを `so-compare` の Codex と Claude のレーンで1回当てた（Codex は `gpt-6.2-sol`・`tool_status=not_observed`・Claude は opus 5.5。出力は本体のチェックアウトの `tmp/710-take-retire-declaration/so-closure/` で揮発する）。両レーンとも「直す必要あり」で、全部を本文・plan・decision の行と照らした。採ったものは、事実・失敗の項目の不足（実装SO の1回目の実装の欠陥2つ・代替探索と設計SO の撤回・途中の試験の停止など）、follow-up の行き先の不足（同じ前任の prepare の重なり・期限のあとの上書き・#495・ほかの試験用の時刻の変数・閉じ忘れの形を owner の受け入れで分ける）、昇格の判定の decision の番号の誤りと決定8 のエントリの不足と ref の弱さ、plan の GATE I1-0 の手順を飛ばした記録の不足、受入 A9 の実際の判定の記録の不足、残った競合の説明が README と decision で最終の実装に合っていないこと、交代をやめたときの手順が `doc-flow-guardrail` に無いこと、である。揮発するパスへの依存は、両レーンとも無いと答えた。
- 観測の書き戻し: brief に注入された4件（`01M8YM0KCXYYD1WYF45GKRNSQS`・`01M7SDBPDY8JYHDF9QEBCWM8HV`・`01M6XKTEME9VEC44CMD0NP9N7D`・`01M00KCCHNMFPHP5HAGX2DZ1MK`）に、ref `#710` で1件ずつ足した。`01M8YM0KCXYYD1WYF45GKRNSQS` は `externally_verified`（陽性対照で、修正の前のコードが別の統括の席の宣言で lease を進めることを出力で確かめ、修正のあとは止まった）、残りの3件は `followed` で、根拠はそれぞれの観測の note にある。
- 認識合わせの抜け: 無い。実装SO と Copilot が挙げたものは、承認した設計を満たす実装の細部（パスの正規化・照らす時点・workspace の比べ方）だった。

### 事実・失敗

- 着手の前の master の take は、引き継ぎ文書が在るかしか確かめず、退任の申告を見ずに lease を進めていた。これがこの作業の対象の欠陥である（`本文: P1: いまの master で確かめたこと（2026-12-09）`）。
- 初版の照合（plan の DJ-9）は、照らす2つの値がどちらも進める相手の lease から来ていて、何も確かめていなかった。代替探索で Claude のレーンが指摘した。同じ探索で、初版が「手当てしない経路」に入れていた写しで照らす窓と、打ち直しの prepare が前の退任の申告を残すので、prepare が失敗を返したあとも take が通る形も、撤回して手当てした（`本文: P2: ゼロベースの代替探索（2026-12-09）`）。
- 初版の GATE I1-0 は「回したあとで本物と比べる」で、防ぐ手段ではなかった。初版の完了の条件の3つ目の試験は、変更の前でも別の理由で止まるので陽性対照にならず、take の打ち直しの経路でも退任の申告を確かめるので、打ち直しが止まり続ける設計だった。初版は、既に `--handoff` を渡していた `test_handoff_take.sh` を grep せずに直す対象に入れていた（`本文: P2: 設計SO の1回目（2026-12-09）`）。
- 1回目に「手当てしない」とした、2人の統括が同じ置き場を使う形は、1つの出来事で起きた。パスの正規化に `_realdir` を使う書き方も誤りだった（`本文: P2: 設計SO の2回目（2026-12-09）`）。
- 2回目まで「同じ前任の prepare の重なりは安全」としていたが、ひな形が人の書いた節を上書きする形があった。plan の「打ち消す側」節は、大文字と小文字だけ違うパスと、`test_lease.sh` の planned の場合が委譲の lease で組まれていることを見落としていた（`本文: P2: 設計SO の3回目と、合意しなかった1件（2026-12-09）`）。
- plan の GATE I1-0 は、偽物に向けていない試験があれば回す前に plan のステップとして直すと決めていたが、試験のファイルは直さず、隔離して回すスクリプトの PATH で偽物に向けた。plan に記録していなかったことを、closure の外部チェックが見つけた（`本文: GATE I1-0: 試験を回す前の隔離（2026-12-09）`）。
- 変更の前の回を worktree を対象にして裏で回し、途中から変更のあとのコードが混ざった（`本文: GATE I1-0: 変更の前の回を回し直した（2026-12-09）`）。変更の前のコードでも、隔離のやり方から来る落ち方と、bash 3.2 だけで落ちる既存の1件（`test_oe_recover.sh`）があり、前後の比較はこれを除いて行った（`本文: GATE I1-0: 変更の前の回の結果（2026-12-09）`）。
- `test_lease.sh` の (6b) で作った lease を閉じずにいたので、あとの節が止まった。途中の commit では、take がまだ lib に文書を渡さないので `test_lease_handoff.sh` が止まる（`本文: I1-1: lib に退任の申告を足した（2026-12-09）`）。
- plan の「確かめ方」節が、陽性対照の場合を `test_multi_supervisor.sh` に足す指示と、別のファイルに分ける指示の両方を書いていた。別のファイルに分け、補正として記録した（`本文: I1-3: take が前任の退任の申告を確かめ、start が正規化したパスを送る（2026-12-09）`）。
- 途中の `test_handoff_prepare.sh` に、shellcheck の新しい指摘（使っていない変数2つ・subshell の中の変数）が出て、commit の前に直した（`本文: GATE I1: 変更の前後の試験・shellcheck・本物の状態（2026-12-09）`）。
- GATE I2 で、受入 A8 の落ちる側の試験が無いことと、A10 の「申告」とだけ書いた箇所が5つ残っていることが分かった。足した行には、他動詞を名詞にした形が2つ（「`CLAUDE_PID` の確かめ」など）あった（`本文: GATE I2: 受入と言葉（2026-12-09）`）。
- 実装SO の1回目で、実装の欠陥が2つ見つかった。prepare が本人を確かめる前に、`oe lease whoami` で引いた lease の名前から既定の置き場を決めていたので、whoami と `CLAUDE_PID` が別の lease を指すと、別の統括のフォルダの文書を指す退任の申告を書けた。試験用の時刻 `OE_LEASE_NOW_EPOCH` が本物の置き場でも効き、期限の切れた退任の申告を有効と読みえた。照らす順を逆にしてもどの試験も落ちなかった。一方、Codex の「変更を外しても試験が通る」の主張のうち2つは、写しを壊して回すと外れていた（`本文: I3: 実装SO の1回目（2026-12-09）`）。
- 1回目に採らなかった3件のうち2件（親のディレクトリが無いときの symlink・最後の書き込みだけが失敗する境目の試験の「手段が無い」）は、2回目で誤りと分かった。試験の環境に `OE_HANDOFF_FILE` が残っていて、操作する人の設定しだいで本物の引き継ぎ文書に届く形もあった（`本文: I3: 実装SO の2回目（2026-12-09）`）。
- 2回目に採らなかった Unicode の正規化の違いは、3回目で、ほかの統括の lease を誤って進めうる形と分かった。2回目の修正の正規化（`oe_handoff_path_abs`）は、無い部分の `..` の先の symlink を見落としていた。試験用の時刻の判定も、2回目の形では読み込んだあとに HOME を変えると効いた。take の workspace の照合は master から `cd` の結果で比べていた（`本文: I3: 実装SO の3回目（2026-12-09）`）。
- 4回目で、無い部分の `..` と symlink を重ねたパスで、ほかの統括の在る文書の機械の節を書き換えてから気づく形と、消す文書が置いたときと同じファイルかを見ていない形が見つかった。全体の試験を2つの bash で同時に回すと、`test_envelope.sh` が落ちた（`本文: I3: 実装SO の4回目（2026-12-09・上限）`）。
- 消す文書の同一性を見る試験 [53] は、最初は偽物の mv が同一性を記録する前に文書を置き換えていて、試験の組み方の側の理由で落ちた。偽物の stat で、記録した直後に置き換える形に組み直した。`本文なし: 4回目の修正の途中で起き、本文に書いていなかった`
- 足した文に比喩の「口」「塞ぐ」と、他動詞を名詞にした「N回目の直し」の形が入っていた。足した行を数え直して見つけ、直した。`本文なし: 言葉を数え直したときに直し、本文に書いていなかった`
- 「そのまま走らせる」行が、PATH に無い `oe-handoff` の名前を使っていた。実装SO は4回とも挙げず、Copilot が挙げた（`本文: I3: Copilot のレビュー（2026-12-09・1回）`）。
- 実装SO の4回目の修正と Copilot の指摘への修正は、SO で確かめ直していない（`本文: I3: 実装SO の4回目（2026-12-09・上限）`・`本文: I3: Copilot のレビュー（2026-12-09・1回）`）。

### 決定と根拠

- 確かめ方は、案2（前任が lease に退任の申告を書く）に `--handoff` の必須とロックの中の照合を足した形にした。案3（start が後継のペインを書く）・案4（lease を進めるのを start に移す）・案5（環境変数で運ぶ）は理由を付けて採らなかった（`本文: P2: ゼロベースの代替探索（2026-12-09）`）。
- 設計SO を3回で止め、合意しなかった1件（2つの統括の prepare の重なりの競合）を GATE 3 で owner に示した（`本文: P2: 設計SO の3回目と、合意しなかった1件（2026-12-09）`）。
- パスの綴りを1つずつ扱うのをやめ、文書を置いたあとに `-ef` で照らす形にした（`本文: I3: 実装SO の3回目（2026-12-09）`）。
- 実装SO を4回で止め、2つの prepare の重なりの窓を残した。owner が GATE 3 で手当てしないと決めた経路で、窓は前より短くなっている（`本文: I3: 実装SO の4回目（2026-12-09・上限）`）。

### 原則

- 同じファイルかは、ファイルが在る時点で `-ef` で照らす。綴りの正規化は早めに止めるためだけに使う（knowledge item `01M9BVM67E2MP4QTGB86B7T75C`・`本文: I3: 実装SO の3回目（2026-12-09）`）。
- 裏で回す試験は、worktree でなく commit の写しを対象にする（knowledge item `01M9BVM67ERZGGJ2D6J1172ZPA`・`本文: GATE I1-0: 変更の前の回を回し直した（2026-12-09）`）。
- 自分で「採らない」と決めた指摘は、理由を次の SO の回で反証させる。実装SO では採らなかった4件のうち3件が崩れた（`本文: I3: 実装SO の2回目（2026-12-09）`・`本文: I3: 実装SO の3回目（2026-12-09）`）。

### 蒸留シグナル

- decision: 確かめ方・退任の申告の置き場と期限・1つの文書を指す申告を1つにすること・前任の lease を作らないこと・ひな形の置き方・決めていないことを、engine の decision に入れた。
- knowledge store: 上の2件を収穫し、注入された4件に観測を足した。
- skill: peer-ai-review の「採らなかった理由を反証させる」は起票の案にした（このブランチでは変えない）。
- rule: なし。

### 形式メモ

- 出力型と消費チャネルの骨格で、実装SO の回ごとの失敗（採らなかった理由が崩れたこと）を「事実・失敗」に拾えた。
- 印の無い判断（`-ef` で照らす形）は、closure で独立に問うて拾った。
- KPT などの皮は使っていない。摩擦は、follow-up の行き先を本文の見出しに結び付ける作業だった。
