---
id: "01M9BMZY755C7G85Q95GYYK757"
title: "take は前任の有効な退任の申告が --handoff の文書を指すときだけ統括の lease を進め、退任の申告は lease の記録に置いて binding 本人だけが prepare で書く"
date: 2026-12-09
type: decision
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/710"
    reason: "本 decision が記録する plan の承認（2026-12-09）の issue"
  - type: derived_from
    ref: "projects/orchestration-engine/docs/plans/2026-12-09-plan-710-take-retire-declaration.md"
    reason: "判定の材料。設計判断（確かめ方から配る文書まで）・打ち消す側・手当てしない経路・設計SO の採否・ゲート3 のあとの変更"
  - type: reference
    ref: "projects/orchestration-engine/docs/episodes/2026-12-09-episode-710-take-retire-declaration.md"
    reason: "作業の記録。代替の探索・設計SO の採否・試験の隔離・陽性対照・変更の前後の試験の比較"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/710#issuecomment-7526661587"
    reason: "着手時の認識合わせの確定版。「issue に書いていないが要ること」の7項目はここから来た"
  - type: future_hook
    ref: "https://github.com/stlwolf/ai-development-hub/issues/495"
    reason: "retire が照らす自己申告の表の検査。退任の申告の記録を使えば、「この文書はいまの前任が申告したものか」を確かめられる"
tags: [orchestration, supervisor, succession, lease, handoff, decision]
---

# take は前任の有効な退任の申告が --handoff の文書を指すときだけ統括の lease を進め、退任の申告は lease の記録に置いて binding 本人だけが prepare で書く

## コンテキスト

統括の計画的な交代は、前任が `oe handoff prepare` と `oe handoff start` を実行し、後継が `oe handoff take` と `oe handoff retire` を実行する。#577 から、交代の正本は統括の lease の記録で、take が前任の generation を進める1回の書き込みを交代の確定にしている。

修正の前の take は、前任がいまの generation で交代を始めたこと（prepare を実行したこと）を確かめずに lease を進めていた。後継の手元に前の交代の引き継ぎ文書が残っているだけでも、take は前任の lease を進め、席の宣言を書き換えた。#671 で同じリポジトリに統括を複数立てられるようになり、別の統括の席の宣言を取り違えて渡した take が、その統括の lease を進める形も起きうるようになった（issue 本文）。

子は plan に7つの問いを書き、owner は 2026-12-09 に判断ボードで7件とも推奨どおりに答えた（承認した plan は commit `001f444`）。

## 決定

各決定の末尾の括弧は、もとになった plan の設計判断である。

1. **take は、前任の lease のいまの generation に有効な退任の申告があり、それが `--handoff` で渡した引き継ぎ文書を指すときだけ、前任の generation を進める。** 外れたら lease の記録も席の宣言も書き換えずに exit 1 で止まり、「済んでいないこと」に次の手を出す。同じ確かめを lib の `oe_lease_advance` の planned が lease のロックの中でもう一度行い、外れたら終了コード 12 を返して何も書かない。確かめるのは前任の generation を進める経路だけで、lease を進めたあとに止まった take の再実行と、席の宣言が既に自分を指す経路では確かめない（いまの generation は後継自身のものである）。（DJ-1・DJ-3・DJ-9）
2. **退任の申告は lease の記録のいまの generation に置き（`retire_declaration`）、書けるのはその generation の binding 本人だけで、書くのは prepare である。** prepare は、置き場を作る前に、自分のプロセス（`CLAUDE_PID`）を binding に持つ統括の lease があること、その lease の workspace がこの prepare の workspace と同じディレクトリであること（`-ef` で実のディレクトリを比べる。take の照合も同じ）、前任のペインのフォアグラウンドのプロセスが自分であることを確かめる。`--out` も `OE_HANDOFF_FILE` も無いときの既定の置き場は、確かめたその lease の名前から決める。文書を書く前にいまの generation の退任の申告を消し、文書を置き終えてから最後のステップで書く。中身は、書いた時刻・期限・binding の pid と開始時刻・引き継ぎ文書の正規化した絶対パスである。書いても epoch は増やさない。（DJ-2・DJ-4・DJ-6）
3. **退任の申告は、既定では書いてから2時間で無効になる。** 期限は書くときに `expires_at` として記録に入れ、長さは `OE_LEASE_DECLARATION_TTL_SEC` で変えられる（空なら既定、正の整数でなければ prepare は何も書かずに exit 2）。書いた時刻が今より先の退任の申告と、いまの binding が書いたものでない退任の申告も無効にする。試験用の時刻 `OE_LEASE_NOW_EPOCH` は、lease の置き場が既定（HOME の下）のときは効かない（本物の環境に残っても期限が効くように）。既定かは、いまの置き場が、lib を読み込んだときに既定として選んだ置き場か、いまの HOME の下の既定と同じディレクトリか（末尾の / や symlink の別表記も同じと読む）で決める。（DJ-7）
4. **take は引き継ぎ文書を `--handoff` で必ず受け取り、既定も `OE_HANDOFF_FILE` も使わない。** 既定は進める相手の lease から決まるので、既定で照らすと照合が何も確かめないためである。start は後継へ送るパスを正規化した絶対パスにし、後継はそのパスを `take --handoff` に渡す。パスの正規化は `oe_handoff_path_abs`（`lib/supervisor-dir.sh`）の1つで行う。親のディレクトリを `cd -P` で実のパスにし、親が無ければ在るいちばん近い祖先を実のパスにして無い部分を足す（置き場を作る前の prepare の走査と、作ったあとの退任の申告で、同じパスになるように）。正規化はコマンド置換で末尾の改行を落とすので、渡されたパスか、たどった先の実のパスに改行があれば、prepare・start・take は使わずに exit 2 で止まる。prepare の案内も、start に `-w` と `--handoff` を付け、引用符で囲んだ形で出す（start は既定を `oe lease whoami` の lease から決めるため）。take は、文書の実のパスをどの分岐より先に `oe_handoff_path_abs` で一度だけ決め、文書の名前の照合と退任の申告との照合の両方にその値を渡す。（DJ-9）
5. **1つの引き継ぎ文書を指す有効な退任の申告は1つだけにする。** prepare は、同じ文書を指すほかの統括の有効な退任の申告があれば何も書かずに止まり、take は、進める lease のほかに同じ文書を指す有効な退任の申告があれば止まる。同じ文書かは、正規化したパスの文字列が同じか、同じファイルか（`-ef`）か、どちらかのファイルが無く、英字の大文字と小文字だけが違うかで決める（文書が消えていると `-ef` では確かめられず、大文字と小文字を区別しないファイルシステムでは同じ置き場になるため。両方のファイルがあれば `-ef` の答えを使う）。置き場を作る前の照合は、無い部分の `..` の先の symlink や、ファイルシステムが同じ名前と読む別の綴り（Unicode の正規化の違いなど）を見落としうるので、prepare はあと2回照らす。置き場の親を作った直後（文書に何か書く前）と、文書を置いたあと退任の申告を書く前である。見つかれば退任の申告を書かずに止まり、2回目で見つけたときは、自分が作った文書を、置いたときと同じファイル（デバイスと inode）のときだけ消す。（DJ-9）
6. **take は前任の lease を作らない。** 前任の lease が無ければ止まり、前任のセッションで `oe register root` を実行してから prepare をもう一度実行するよう案内する。prepare は、自分の lease を引けないときに、退任済み・resume のあと・lease が無い、を見分けて次の手を出す。（DJ-5）
7. **修正の前に prepare した交代に例外を作らない。** 退任の申告が無ければ take は止まり、前任が prepare をもう一度実行すれば進む。（DJ-8）
8. **ひな形は在れば失敗する作り方で置く。** 別の prepare が作った文書を、ひな形で上書きしない。（DJ-6）

## 根拠

- 退任の申告を lease の記録に置いたのは、交代の正本が lease の記録だからである。take・retire・lib が読む道が1本のままで、書けるのを binding 本人に限り、確かめと進める書き込みを lease のロックの中の1回にまとめられる。
- `--handoff` を必須にしたのは、後継が start から受け取ったパスが、進める相手の lease とは別の経路から来るためである。このパスと退任の申告を照らせば、「この take は、前任がこの generation で用意した文書に基づく」ことが記録で言える。
- 期限を付けたのは、交代をやめたときに前任が何もしなくても退任の申告が無効になるためである。人が手で実行する取り下げの工程を仕組みに入れない方針（#726 の decision の決定1）に合う。期限を過ぎた正しい交代は止まるが、前任が prepare をもう一度実行すれば進む（prepare は人が書いた節を消さない）。
- 陽性対照で、変更の前のコードでは、前の交代の文書だけが残っている形・別の統括の席の宣言だけを渡す形・その文書も渡す形で、take が lease を進めて席の宣言を書き換えることを確かめた（episode の「I1-3」節）。

## 棄却した案

- **機械の節の「前任の lease」と「前任の binding」を take が読んで照らす**（案1）: lease の記録の型を変えずに済むが、機械の節は lease の記録から作る表示で、retire も読まないと決めた経緯がある。正しく引ける道が2本になり、文書を前任本人が書いたことまでは確かめられない。
- **start が起こした後継のペインを退任の申告に書き、take は自分のペインと照らす**（案3）: 席の宣言と引き継ぎ文書の両方を取り違えた形まで止まるが、start の再実行を冪等にする決まりと、修正の前に start まで済ませた交代の道が別に要る。tmux の server を起動し直すとペインの番号が振り直される。
- **lease を進めるのを前任の start に移す**（案4）: 退任の申告も期限も要らないが、start のあとに前任が prepare をもう一度実行できなくなり、take を交代の確定とした決まりを作り替えることになる。
- **前任の lease と generation を後継の環境変数で運ぶ**（案5）: 退任の申告が lease の記録の外に置かれ、retire や `oe tree` から読めない。
- **取り下げの subcommand（`oe handoff withdraw`）**: 実行し忘れると退任の申告が残り続け、残っても表に出ない。
- **prepare が自分の lease が無ければ作る**: 使われていない経路のために prepare の責務を広げる理由が弱い。

## 帰結

- 前任は交代のたびに prepare を実行する必要がある。修正の前に prepare した交代は、マージのあとの take で止まり、前任が prepare をもう一度実行すれば進む。
- 後継は start から受け取ったパスを `take --handoff` に渡す。文書を既定から動かすときは、`prepare --out` → `start --handoff` → `take --handoff` → `retire --handoff` に同じパスを渡す。同じリポジトリの2人の統括は、同じ置き場の引き継ぎ文書を使えない。
- prepare のあとに交代をやめたら、起こした後継のペインを閉じる。閉じ忘れた後継が期限のうちに start から受け取ったパスで take を実行すると、ふつうの交代と見分けられない（期限の窓は owner が GATE 3 で受け入れた）。
- 配る文書（engine の `bin/README.md` の oe-handoff の節・`doc-flow-guardrail` の ④ と ③ の手順5）は、退任の申告の条件・止まったときの次の手・文書の流れ・take の再実行を書く。「申告」とだけ書かず、「退任の申告」と、retire が照らす「自己申告」を書き分ける。
- I1-1〜I1-3 の途中の commit は、それだけでは take が新しい lib の決まりを満たさないので、PR はまとめてマージし、配る（sync）のはマージのあとに owner が行う。

## 決めていないこと

- 2つの統括の prepare の実行が重なったときの競合。走査はほかの lease のロックの外で行うので、互いの退任の申告が見えないあいだがある。prepare は置く前・置き場の親を作った直後・置いたあとの3回照らすので、残るのは、片方が親を作った直後の照合から文書を置くまでの短いあいだに、もう片方が同じ文書を指す退任の申告を書く形である。このときは相手の文書の機械の節が書き換わり、置いたあとの照合が止めて知らせるが、その前に相手の後継が take を実行すると、相手の lease が進みうる（plan の「ゲート3 のあとの変更」節の I3 の記録）。直すなら、prepare が退任の申告を消すステップを全体のロックの中の「準備中」の申告に変えるか、prepare と take を共通のロックで直列にする（plan の「手当てしない経路」節・実装SO の4回目の Codex のレーンの案）。owner はこの PR では手当てしないと決めた。
- 後継が、席の宣言と引き継ぎ文書のパスの両方を、交代中の別の統括のものに取り違えて渡す形。止めるには案3 か案5 が要る。
- 同じ前任が prepare を2つ同時に走らせる形。害は「prepare が失敗を返したのに有効な退任の申告が残る」ことに限られ、手順は「exit 0 で終わらなかったら prepare をもう一度実行する」と決めた。
- `CLAUDE_PID` を書き換えて別のプロセスとして名乗る形。守るのは取り違えで、わざと作った入力ではない。
- codex で動く統括の計画的な交代。prepare も take も `CLAUDE_PID` を求めるので、codex で動く統括は実行できない。いま codex の統括はいないので、範囲の外とした。
- 退任の申告の記録を retire の自己申告の検査（#495）で使うか。
