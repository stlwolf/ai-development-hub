---
id: "01M8PAZHVCXB8WG5FVJNPHBZHC"
title: "#671 同じリポジトリに統括が複数いても、統括の文書と席が混ざらない作りにする（設計）"
date: 2026-11-30
type: episode
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/671"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/671#issuecomment-7280092831"
    reason: "着手時の認識合わせの確定版（2026-11-30・深掘りなし）。この単位はこれを前提にする"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/671#issuecomment-6987193934"
    reason: "owner との整理（2026-11-19）。issue の割り振りは人が決める・担当を見えるようにする・判断ボードは1枚で統括ごとのデータとタブ・セッション名に統括の名前を足せる"
  - type: reference
    ref: "projects/orchestration-engine/docs/plans/2026-11-30-plan-671-multi-supervisor.md"
    reason: "この単位の plan"
tags: [orchestration, supervisor, multi-supervisor, handoff, judgment-board, design]
---

# #671 同じリポジトリに統括が複数いても、統括の文書と席が混ざらない作りにする（設計）

**この episode は着手時（2026-11-30）に枠を作り、作業しながら追記している。** 後追いで再構成した節があれば、その節の冒頭に `reconstructed` と書く。

## なぜこの作業が始まったか

owner が別のサービスのリポジトリで Epic に当たる issue を2〜3本同時に進めることを考えたとき、engine とスキルが「1つのリポジトリに統括は1人」の前提で、統括の文書を作業層 `.oe/` の固定の名前に1つずつ置いていると分かった（2026-11-19・issue 本文）。この委譲は設計まで（brief の終端は P3）。

## P1: 着手（2026-11-30）

- worktree: `feature/#671_multi_supervisor` を `origin/master`（`7ff686f`）から作った。
- 確定版の照合: `issue-intake` の「既存の認識合わせのコメントを調べる」手順で、最後の行が `confirmed`・見出し4・URL が brief の「認識合わせ」欄と一致した。自分では認識合わせを通し直さない。
- 読んだもの: issue の本文とコメント3件（11-19 の整理・11-25 の下調べ・確定版）、`bin/oe-handoff`（prepare・take・retire の既定と lease の扱い）・`bin/oe-register`・`bin/oe-vitals`（統括の lease の探し方）・`bin/oe-recover`（hint と報告のファイルの拾い方）・`bin/oe-tree`（root の表示）・`lib/session-title.sh`・`lib/lease.sh`（記録の形と探し方）・`lib/seat.sh`・`lib/handoff-state.sh`（open PR と worktree の集め方）・`schemas/oe-lease.schema.json`、配るスキルの `judgment-board-flow`・`doc-flow-guardrail`・`html-one-pager`（状況の部品・札と番号・タブ・公開と回収）と `build.py` の判断ボードの検査、#576 の plan、#355 の episode、#538 の decision、#677 と #564 の本文。

## P1: 下調べのコメントの主張を行で確かめ直した結果（2026-11-30）

設計の前提に使う主張だけを、自分で行を開いて確かめた（`7ff686f`）。

- 確かめて同じだったもの: `oe-handoff` の既定の引き継ぎ文書の4か所（`bin/oe-handoff:197`・`:446`・`:516`・`:942`）、`oe-register` が lease の `label` を `--label` の値で作ること（`bin/oe-register:56`）とセッション名を `LABEL == cockpit` のときだけ書くこと（`:77`）、交代のイベントの `label` が固定の `cockpit` であること（`bin/oe-handoff:909`）、`build.py` がデータの JSON を1つだけ受け取ること（`build.py` の `make_parser`）、状況の部品の `who` が `waiting` と `running` にしか無いこと（`html-one-pager/SKILL.md:294-297`）。
- 下調べに無かった `cockpit` の固定の値が、`oe-handoff` にあと3か所ある。前任の lease が無いときに作る lease の `label`（`:762`）、そのときの `lease_bound` のイベント（`:770`）、take の自己登記の `--label cockpit`（`:864`）である。
- 下調べの推測「`oe-vitals` は統括が2人とも生きていると board のペインで判定し、cron の1行は1つの board しか渡さないので2人目は見張られない」は、コードの読みでは当たっている（`bin/oe-vitals:257-276`）。実物の見張りは cron ではなく launchd の1本で、`OE_BOARD_FILE` に hub の席の宣言を1つ渡している（手元の plist）。
- 下調べに無かった壊れ方: `oe-vitals` は、席の宣言（succession board）のファイルの親の親を workspace と決める（`bin/oe-vitals:257` の `dirname "$OE_BOARD_FILE"/..`）。統括ごとのフォルダ（`.oe/supervisors/<名前>/`）に席の宣言を置くと、workspace を `.oe/supervisors` と取り違え、統括の lease を1つも見つけられなくなる。
- 下調べの推測「出し直す側が全員のデータを集める形だと、あとの側が前の側の追加を消す」は、統括ごとのデータのファイルが同じ手元の `.oe/` にあるかぎり当たらない、と読んだ（speculation のまま。I の段の試験で確かめる）。集める側は、出し直すたびにほかの統括のファイルの最新を読むからである。消えるのは、1つのデータのファイルを2人で書くいまの形である。
- 11-19 の整理の「Artifact の道具は、渡さなかったファイルを前の版のまま残す」は、Artifact の道具の説明に「渡したファイルは足すか置き換え、渡さなかったファイルは残す」とある（道具の説明で確かめた。動きは試していない）。一方、`html-one-pager/SKILL.md:601` は「artifact に公開したページは1枚だけで、ほかのファイルを解決しない」と書いており、道具の説明と食い違う。集める形を採るなら、この点は設計に効かない。

## P1: 下調べに無かった、統括が2人いると混ざるもの（2026-11-30）

### 交代の申告の照合が、もう1人の統括の PR と worktree にも処分を求める

- `oe-handoff retire` は、実行時に在る open PR と main 以外の worktree が、前任の自己申告の表で処分の付いた行に出てこなければ止まる（`bin/oe-handoff:1194-1256`）。open PR は作者で絞らない（`doc-flow-guardrail` の④の2）。
- 同じリポジトリに統括が2人いると、1人目の交代で、2人目の担当の PR と worktree にも処分（`済んだ`・`引き継ぐ`・`取り消す`）を書かないと閉じられない。どの語も「別の統括の担当である」を表さない。`引き継ぐ` と書くと、後継が別の統括の作業を引き取ることになる。
- 書き込みの混ざりではなく読み取りの混ざりなので、確定版の5つと9項目のどれにも入っていない。plan では owner に「この issue に入れるか」を問う。#677（処分の表を `prepare` が先に作る）と同じ表を触るので、ぶつかりうる箇所として書く。

昇格の印: 「交代の照合はリポジトリ全体の PR と worktree を見るので、統括が複数いると担当外の項目にも処分を求める」は、交代の決まりの前提を変えるので、決まったら decision に残す候補である。

## P1: 判断ボードを1枚にする形を build.py で試した（2026-11-30）

- 試したこと: `html-one-pager/examples/board.json` を2人分に写し（2人目はカードの key に前置きを付け、`Q` と `候補` の番号を100ずらした）、1枚に合わせて `build.py check` に通した。データは scratchpad に置き、リポジトリには何も書いていない。
- 統括ごとに1つのタブにして、各タブに判定カードの節と表を並べる形は、E-K3（表は最後の判定カードの節のあとに置く）で2件止まった。この検査はページ全体で見るので、1人目の表が2人目の判定カードより前に来る。
- 「いま決めること」と「記録」の2段にし、各段に統括ごとのタブを置く形（判定カードと選ぶ表を1段目、ほかの表を2段目）は、誤り無しで通った。`html-one-pager` を変えずに、統括ごとのタブで1枚にできる。
- 2人目もカードの key と番号を1人目と同じままにして合わせると、E-C1（key の重なり）と E-I2（識別子の重なり）で止まった。統括どうしの key と番号の重なりは、合わせたページの検査で機械的に止まる。

## P1: 設計判断の洗い出し（2026-11-30）

owner に聞くもの（brief が名指した5つと、P1 で出た1つ）:

1. 統括の名前を lease の `label` に入れるか、別の項目にするか。推奨は別の項目（`supervisor_name`）。`label` の `cockpit` は、セッション名を書く条件・交代のイベント・テストの fixture が「統括である」印として読んでおり、名前を入れるとその意味が変わる（knowledge item `01M26JN76NB52NMBJFZ7FKVH3V` の教訓）。
2. 判断ボードを1枚にする形。推奨は「出し直す側が全員分を集める」。上の試しで、2段のタブなら `html-one-pager` を変えずに通る。実行時に読む形は、`page.js` に描画を足し `build.py` の検査を二重に持つことになる。
3. `oe-vitals` を統括ごとに1本にするか、1本で複数を見るか。推奨は統括ごとに1本（引数の意味を変えない）。どちらでも workspace の取り違えは直す。
4. 担当の統括をどの面に出すか（knowledge item `01M19CPRGAY3GJMM1DQPFKPFW0` の教訓で、面の選び方は owner に聞く）。候補は、判断ボードの統括ごとのタブ・見取り図の状況の `who`・`oe tree` の root の名前・セッション名。
5. PR の数。
6. 交代の照合が、もう1人の統括の PR と worktree にも処分を求める件を、この issue に入れるか（P1 で出た）。

自分で決めて plan に書くもの: 統括ごとのフォルダの置き場と、統括が1人のときに今の置き場のままにすること・名前に使える文字と重ならない検査・`oe-handoff` の既定の引き継ぎ文書を1つの関数にすること・セッション名の形（11-19 の整理の `cockpit <リポジトリ名> <名前> gen<N>`）・登記の label・合わせたページの番号の振り方と表の key・統括が書く問いのファイルの置き場・issue 番号で名前を付ける作業層の文書を共有のままにすること・移行の手順・試験の計画。

## P2: 設計SO（2026-11-30）

- 形: 弱 SO・1レーン。`so-compare --codex-only -w <worktree>`（`SO_TIMEOUT=600`）。依頼文は plan の下書きの設計案8つと検証の問い5つに、選択肢拡張の節を付けたもの。`.oe/` の中身とほかのリポジトリの情報は入れていない。
- 結果: Codex（gpt-6.1-sol・設定から解決）が1回目で返った（193 秒・`tool_status=not_observed`）。判定は `VERDICT: refuted`。理由は「名前別の置き場だけでは復帰のときの席の所属を確かめておらず、全員分を集める公開の形には、同時の出し直し・共有の URL・案内と回収の共通の決まりが欠けている」。出力は worktree の `tmp/so-671-design/codex-stdout.txt`（git の対象外）。
- 根拠の行を自分で開いて確かめたもの: 指摘1（`bin/oe-recover:436-446` は渡された席の宣言を、自分の lease との対応を確かめずに自分へ張り替える）・指摘3（`lib/lease.sh:499-500` の `oe_lease_whoami` は項目を列挙して返し、`scripts/validate-lease.sh:64` は知らない項目を拒む）・指摘4（`bin/oe-register` は登記を書いてから lease を best-effort で作る）・`oe-vitals` の「複数のうち生きているのが1つならそれ」（`bin/oe-vitals:271`）。

### 採否

| 指摘 | 重さ | 採否 | plan でどうしたか |
|---|---|---|---|
| 1. `oe recover` が、渡された席の宣言を、別の統括のものでも自分へ張り替える | 高 | 採る | 席の宣言の置き場と lease の名前の対応を確かめる検査を足し、take・retire・recover で使う（DJ-16） |
| 2. 引き継ぎ文書の既定は verb ごとに名前を取る lease が違い、取れないことと名前が無いことを分けないと、名前のある統括の交代で名前の無い統括の文書を読む | 高 | 採る | DJ-6 を書き直した。ワークスペースに名前のある統括がいるときは、取れなければ旧い既定に落とさず止める |
| 3. lease に項目を足すだけでは `whoami` と検査が名前を通さない | 中 | 採る | 変えるものに `oe_lease_whoami` と `validate-lease.sh` を入れた（DJ-1・I1-2） |
| 4. `register root --name` の名前の重なりを、登記のあとの best-effort の lease 作成で断ると「断ったのに成功」になる | 中 | 採る | 名前のある登記は、登記を書く前に名前を確かめて確保する（DJ-3） |
| 5. 表示は `label` を出すので、名前を足す所を別に直す要がある。`oe-lease resolve cockpit` は複数で断る | 中 | 一部採る | 表示は DJ-8 にもとからあった。`resolve cockpit` は、いまもリポジトリをまたいで `cockpit` の lease が複数あると断るので、この issue で生まれる不都合ではないとして採らない |
| 6. タブの key は名前から作れない | 中 | 採る（もとの案のまま） | DJ-9 の「位置から作る」を保ち、段ごとに別の key にすることを書いた |
| 7. 番号の重なりを合わせたページの検査で止めるだけでは、正しく出し直せない。永続的な割り当てが要る | 高 | 採る | 番号を共有のカウンタからロックの中で振る（DJ-9） |
| 8. 共有のページを出したことを誰の台帳に書くかが無い | 高 | 形を変えて採る | 共有の記録のファイルは足さず、最新の URL と版は全員の台帳の `published` を読むだけで引く（DJ-9）。各統括は自分の台帳にだけ書く |
| 9. 毎回全員分を読んでも、同時に出し直すと巻き戻る | 高 | 採る | Artifact の道具が「新しい版がある」として断ることに頼り、I1-1 で確かめる。断らなければ出し直しのロックを足す（DJ-9 と I1-1 の分かれ方） |
| 10. アカウントの切り替えで共有の URL が2つに分かれる | 高 | 採る | 出し直す前に必ず最新の URL を全員の台帳から引き、自分の最後の URL と違えば作り直しの手順を自分の問いについて踏む（DJ-9） |
| 11. 名前の無い2人を警告だけで許すと、分離の保証が成り立たない。名前の確保に共通のロックが要る | 高 | 採る | 名前の無い独立の2人は保証の外と明記し、名前の確保は lease の置き場の共通のロックの中で行う（DJ-4） |
| 12. 閉じた名前と残ったフォルダの扱いが無い | 中 | 採る | フォルダがある名前は使えない（名前の予約）。統括をやめるときの手順を足した（DJ-4・DJ-9） |
| `oe-vitals` の「生きているのが1つならそれ」は、見張る統括が死んだとき別の統括に乗り換える | 高 | 採る | 名前が分かるときは名前だけで選び、生きている方へ落ちない（DJ-12） |
| `担当外` には担当の統括も書く | 低 | 採る | 補足の列に担当の統括の名前を書く決まりにした（機械は見ない・DJ-14） |
| 試験の追加（同時公開の逆転・別の統括の席の宣言での復帰の負例・名前の同時登録・閉じた名前・残ったフォルダ・URL の作り直し・1人→2人→1人） | — | 採る | 通しの試験と I1-1 に足した。M7（誤回収0）を足した |
| 代替案: 共有ページを専任で出す publisher を置く | — | 採らない | 出し直しは Claude のセッションの Artifact の道具でしかできないので、publisher はどれかの統括になり、その統括が生きていることに全員が頼る形になる。巻き戻りは道具の断りで防げる見込み。I1-1 で断らないと分かったら、ロックと並べて考え直す |
| 代替案: 問いと答えを不変のイベントで受け、ページを投影する | — | 採らない | 変更が大きい。台帳はすでに出来事の並びなので、出し忘れを知らせる道具（#540）と一緒に考える |

昇格の印: 「判断ボードを統括どうしで1枚に合わせるときの番号の振り方・最新の URL の引き方・巻き戻りの防ぎ方」は判断ボードの流れの決まりを変えるので、決まったら decision に残す候補である。
昇格の印: 「席の宣言の置き場と lease の名前の対応を、席を書き換える verb で確かめる」は交代と復帰の前提を足すので、決まったら decision に残す候補である。

## P3: plan を書いた（2026-11-30）

- plan は SO の採否を入れた形で書いた。設計判断は DJ-1〜DJ-16 で、DJ-16（席の宣言と lease の名前の対応を確かめる）は SO の指摘1 から足した。
- owner に聞く問いは7つにした（brief が名指した5つ・P1 で出た交代の照合の件・plan の承認）。
- plan を書く途中で、SO から写した行の番号を開き直し、`oe-vitals` の「生きているのが1つならそれ」の行を `:271-272` に直し、処分の語の検査の行（`bin/oe-handoff:1168`）を足した。

### follow-up の行き先（この単位では直さない）

- `html-one-pager/SKILL.md:601` の「artifact に公開したページは1枚だけで、ほかのファイルを解決しない」は、Artifact の道具の説明（補助のファイルを `files` で載せられ、渡さなかったファイルは残る）と食い違う。この plan の推奨の形では効かないので直さない。行き先は、html-one-pager を次に触る作業（#686 の担当に統括から申し送るか、別の issue）。

## P3: 報告して止まった（2026-11-30）

- plan と episode を commit（`9742cf6`）し、draft PR #700 に載せた。ゲート3 の問い7つを、判断ボードのページのデータの形で統括のワークスペースの作業層に書き、`build.py check` を通した。報告のファイルを書き、統括が `oe tree` に生きた root として出ることを確かめてから、`oe send` で1行を送った（exit 0）。
- 次はゲート3 の承認を待つ。実装の最初（I1-1）で、試していない点（統括が2人で別々の lease になるか・Artifact の道具の出し直しの扱い）を確かめる。

## ゲート3（2026-12-04）

- owner が判断ボードで Q150〜Q155 を推奨どおりに選び、Q156（この plan で実装に進むか）に会話で「156推奨」と答えた。plan は commit `1262647` で固定された（承認の記録は統括の作業層）。
- owner の補足は3件。判断ボードの形（Q151）と担当の統括の見せ方（Q153）は、最終の形を #702 で考える。統括の読みは、#671 が作る土台（統括の名前・統括ごとのフォルダ・データと台帳・見張り）は #702 がどの形でも要り、作り直しになりうるのは `merge.py` とタブの並べ方だけ、である。処分の語（Q155）は、#564 の用語の決まりに照らして確かめる（I1-4 で書く）。
- I1-1 の (b) は、統括が子に任せた。

## I1-1: 試していない点を確かめた（2026-12-04）

### (a) 統括が2人いると、別々の root の lease になる

- 形: 一時ディレクトリに空の git リポジトリを作り、state の置き場（`OE_LEASE_DIR`・`OE_DELEGATE_STATE_DIR`・`OE_EVENT_DIR`・`OE_SESSION_TITLE_DIR`）を一時ディレクトリにして、tmux の検証用のウィンドウ2つで `exec env … claude` で claude を起こした（knowledge item `01M6XN85N408CMMERA12QR1C3F` の形）。それぞれの会話の bash モード（`!`）で、いまのコードの `oe register root` を打った。
- 結果: 2つとも `rc=0` で、lease の置き場に開いた統括の lease が2本できた。どちらも `label` は `cockpit`・workspace は同じで、binding は別のプロセス（どちらも `claude`）、session_id は1つずつだった。本物の state の置き場（lease・登記・セッション名の要求）に、試験の開始より新しいファイルは0件だった。
- 設計のとおりだった。plan の分かれ方（lease が1本しかできなければ止まる）には当たらない。
- 付記: 新しいフォルダで claude を起こすと、フォルダを信頼するかの確認が出る（既定の選択は「No, exit」）。通しの実物の確かめ（I3-4）でも同じ手が要る。

### (b) Artifact の道具は、別の会話からの出し直しを受け、読み直さない出し直しを断る

- 形: 試し用の private のページ https://claude.ai/artifact/TwhMiFBgLqEhffxHaScq9v を、この会話（X）から版1 で出した。中身は試験の説明の文と版の行だけで、私的な内容も業務の内容も入れていない。2つ目の会話（Y）は (a) の検証用のウィンドウの片方を使った。
- 結果:
  1. Y が URL を読んでから、版の行を書き換えて同じ URL に出し直すと、版2 になった（別の会話から同じ URL へ出し直せる）。
  2. X が読み直さずに、版1 のファイルのまま出し直すと、「新しい版がほかで出ており、この出し直しはその上に作られていない」として断られ、何も出なかった。断りには版2 の中身が付いてきた（巻き戻りを道具が防ぐ）。
  3. X が版2 の中身をファイルに合わせてから出し直すと、版3 になった（断られたあとは、合わせれば出し直せる）。
- 設計のとおりだった。DJ-9 の推奨（道具の断りに頼る）のままでよく、出し直しをロックで囲む形（plan の補正）は要らない。
- 付記: Y の会話では、Artifact の道具の形がこの会話と違っていた（Y は本文を読む道具と、前の版を指して直しを当てる道具で出し直した）。どちらの形でも、前の版を指して出すので、読み直さない出し直しは通らない、と読む [speculation]。Y の形で「読み直さない出し直し」を試してはいない。
- 試し用のページは消していない（削除は owner の確認を経る）。
- 実行時に読む形（補助のファイルが残るか）は、owner が DJ-9 で集める形を選んだので試していない（plan の I1-1 の (b) の決まりのとおり）。

## I1-2・I1-3: 名前と置き場、`oe register root --name`（2026-12-04）

- 変更の前のテストを、`git archive` で `7ff686f` を一時ディレクトリに出して、bash 5 と bash 3.2 で回した。3本（`test_oe_entry.sh`・`test_oe_refute.sh`・`test_prompt_receipt.sh`）は変更の前から落ちる。2つの bash で結果は同じだった。比べるのは GATE I1 で行う。
- I1-2（`23ecb88`）: `lib/supervisor-dir.sh` を足し、lease に `supervisor_name` を足した。テストは `test_lease.sh` が 154 件から 186 件、`test_supervisor_dir.sh` が 38 件で、2つの bash で全部通った。
  - テストを書く途中の失敗: 「同じプロセスが同じ名前で打ち直すと同じ lease」を、同じ session_id で打つ形で書いたら、いまの `oe-lease create --root` が名前を見る前に「session_id がもう登録されている（exit 8）」で止まった。いまの動きを変えずに、テストを「同じプロセスが別の session_id で打つ（自分のプロセスを binding に持つ lease を使う経路）」に直した。exit 8 の動きは、そのままテストに残した。
- I1-3（`4a4ea0c`）: `oe register root --name` を足した。テストは `test_lease_writers.sh` が 52 件から 70 件で、2つの bash で全部通った。
  - 失敗と直し: 名前つきの lease を作るとき、`--label` を省いた呼び方だと lease の label が空になり、`oe-lease` が「--label is required」で止まった。名前のある統括の lease の label は常に `cockpit` なので、そう渡すように直した。テストに標準エラーを残す形を足して見つけた。
  - `oe register root` の label を2つに分けた。lease の label（いまと同じ判定に使う）と、登記の label（`oe tree` に出す）である。名前の無い root では2つは同じ値で、いまの動きのままである。

## I1-4: `oe-handoff` の名前の扱いと `担当外`（2026-12-04）

- 引き継ぎ文書の既定の4か所を、1つの関数（`_handoff_default`）にまとめた。名前は verb ごとに決めた lease から取る。prepare・start・retire は自分の lease、take は前任のペインのプロセスを binding に持つ lease（打ち直しで前任がもう lease を指さないときは自分の lease）である。take は、席の宣言を確かめたあと、引き継ぎ文書の有無を確かめる前に、読むだけの照会を1回する。
- 席の宣言と lease の名前の対応（DJ-16）は、take の2つの経路（前任の lease を進める経路と、打ち直しの経路）で lease を書く前に、retire で閉じる判定の前に確かめる。
- 自己登記の label と交代のイベントの label は、名前の無い統括では `cockpit` のまま、名前のある統括では `cockpit <名前>` にした。
- テスト: `test_lease_handoff.sh` が 78 件から 97 件、`test_handoff_retire.sh` が 200 件から 205 件で、2つの bash で全部通った。既存の `test_handoff_prepare.sh`・`test_handoff_start.sh`・`test_handoff_take.sh` は変更の前と同じ件数で通った。
- 確かめたこと: 名前の無い統括の引き継ぎ文書を置かずに、名前のある統括の交代を `--handoff` なしで通した。既定が名前の無い統括のほうを指していれば take は止まるので、既定が名前のフォルダを指したことの確かめになる。

### 処分の語 `担当外` を #564 の用語の決まりに照らした（Q155 の owner の補足）

- #564 の決まりの案は、engine の部品の名前（registry・heartbeat・seat など）を、プログラムの識別子として書ける名前にそろえ、日本語は説明にだけ使う、というものである（#564 の本文の「決まり（案）」）。#564 はまだ開いていて、用語集はまだ無い。
- 処分の語は、部品の名前ではなく、前任が自己申告の表に書く値である。いまの値（`済んだ`・`引き継ぐ`・`取り消す`）も日本語の語で、`retire` はこれを語の一覧と照らしている（`bin/oe-handoff` の自己申告の表を読む awk）。
- `担当外` は、同じ並びの日本語の値で、「ほかの統括が持つ」という意味をそのまま表す。独自の言い換えにも当たらない（ふだん使う語である）。
- 結論: `担当外` のままにする。#564 で処分の語も識別子にそろえると決まったら、4つの語をまとめて付け替える（そのときの作業の担当が決める）。

昇格の印: 「処分の語は人が書く値で、#564 の部品の名前の決まりの対象ではない」という読みは、#564 の用語集を作るときに要る区別なので、#564 の担当への申し送りの候補である。

## I1-5・I1-6・GATE I1（2026-12-04）

- I1-5（`5f0cf1f`）: `oe-vitals` の workspace の決め方と名前での lease の選び方、`oe recover` の席の宣言の検査と hint の名前、`oe tree --lease` の名前。テストは `test_lease_handoff.sh`（G2）・`test_oe_recover.sh`（T-14）・`test_lease_observe.sh`（B2）に足した。
  - 失敗と直し: 見張りのテストで「健全のときの出力に lease の行が出る」と思い込んで書き、2件落ちた。健全のときは「現統括 %N は健全」の行しか出ない。選び方そのものは ctx の値で正しいと分かったので、テストを健全の行で確かめる形に直した。
- I1-6（`4b5af38`）: `bin/README.md` と `canonical/hooks/README.md`。
- GATE I1: 変更の前（`7ff686f`）と I1-6 の commit の engine のテスト全部を、`git archive` で一時ディレクトリに出して、bash 5 と bash 3.2 で回した。変わった行は、足したテストの件数が増えた7本（`test_lease.sh` 154→186・`test_lease_writers.sh` 52→70・`test_lease_handoff.sh` 78→104・`test_handoff_retire.sh` 200→205・`test_oe_recover.sh` 129→135・`test_lease_observe.sh` 27→29・新しい `test_supervisor_dir.sh` 38）だけだった。変更の前から落ちる3本（`test_oe_entry.sh`・`test_oe_refute.sh`・`test_prompt_receipt.sh`）は前後で同じ落ち方で、bash 5 と bash 3.2 の結果は同じだった。`test_envelope.sh` は、変更の前の2回目（2つの bash を同時に回した回）でだけ落ちた。1回目と変更のあとでは 21 件通っているので、同時に回したことによる揺れと読む [speculation]。
- knowledge item `01M6XKTEME9VEC44CMD0NP9N7D` の教訓を当てた: HOME を一時ディレクトリにしていない既存のテスト（`test_oe_register.sh`・`test_handoff_prepare.sh`・`test_handoff_retire.sh`・`test_handoff_start.sh`・`test_oe_vitals.sh`）を grep で拾った。新しい記録（`.names.lock`）を書くのは `--name` を付けたときだけで、これらのテストは `--name` を使わない。テストのあとに本物の state の置き場に新しいファイルが0件であることを確かめた。

## I3-1〜I3-3: merge.py・スキルの文書・通しの試験（2026-12-04）

- I3-1（`f2b74be`）: `merge.py`（`merge`・`next-number`・`latest-url`）と `tests/test_merge.py`（20件）。
  - 失敗と直し: 見本の `候補` の最大の番号を数え違えてテストを書いた（4 でなく 3）。期待する番号をデータから数える形に直した。
- I3-2（`b6f5f5e`）: `judgment-board-flow` に「統括が複数いるとき」節（13節）を足し、「しないこと」と「限界」を14節と15節に送った（ほかの文書が番号で指していないことを grep で確かめた）。`doc-flow-guardrail` の③④⑤を直した。最初、「限界」に hub の issue 番号（#702）を書いてしまい、配るスキルの本文がフォーマットだけで完結する決まりに合わないので、hub の具体例の節へ移した。
- I3-3: 通しの試験 `tests/test_multi_supervisor.sh`（53件）を、bash 5 と bash 3.2 の両方で通した。M1〜M8 はすべて成り立った。
  - 失敗と直し（試験のデータ）: 見本の「決まったこと」の表を、開いている問いと同じ番号で写していたので、合わせたページの検査が E-I2 で止まった。問い1枚と番号の列の無い「動いている作業」の表のデータに直した。
  - 失敗と直し（試験の比べる相手）: (9) でこの試験自身が A として台帳に書いたあとに、M1 の比べる相手を取り直していなかった。(11) の直前で取り直した。

### 通しの試験で見つけた穴と、take の補正（plan の H1）

- M6 の負の場合「B の後継が A の席の宣言を渡して take する」を組むと、A の席の宣言と A の lease は互いに合っているので、DJ-16 の検査（席の宣言と lease の対応）だけでは止まらないと分かった。
- 判断: take に、引き継ぎ文書の置き場と lease の名前の検査を足した（引き継ぎ文書が `.oe/supervisors/<名前>/` の中にあれば、引き継ぐ lease の名前がその名前であること）。B の引き継ぎ文書と A の席の宣言を一緒に渡す形はこれで止まる。承認した結果を確かめる検査を強める直しなので、補正として plan の「ゲート3 のあとの変更」の H1 に書いた。
- 残ること: B の後継が A の席の宣言だけを渡し、A の引き継ぎ文書を既定として読む形は止まらない。take が前任の退任の申告を確かめないこと（範囲の外の別の件）と同じ根で、その件で塞ぐ。follow-up として報告に書く。

昇格の印: 「席を取る verb は、席の宣言だけでなく引き継ぎ文書の置き場でも引き継ぐ相手を確かめる。それでも、前任が退任を申告したかを確かめない限り、生きた統括の席を取りうる」は、範囲の外の件（take が前任の退任の申告を確かめない）の前提になるので、その件への申し送りの候補である。

## I3-4: 実物の確かめと、いまの統括の文書の写しでの確かめ（2026-12-04）

### 実物の確かめ（検証用のペインで claude を2つ）

- 形: I1-1 の (a) と同じく、一時ディレクトリの空の git リポジトリをワークスペースにし、`exec env … claude` で2つ起こした。lease と登記と event の置き場は一時ディレクトリにし、セッション名の要求の置き場だけは hook が読む本来の置き場のままにした（会話ごとのファイルなので、ほかの会話に触れない）。worktree の新しいコードの入口（`projects/orchestration-engine/bin/oe`）を直接指して打った。
- 結果: 1つ目は `oe register root --label cockpit`、2つ目は `oe register root --name beta` で、どちらも rc 0。次のプロンプトで、会話の記録にセッション名 `cockpit ws` と `cockpit ws beta` が入った（`custom-title` の行）。`oe tree` の root は `cockpit` と `cockpit beta`、`oe tree --lease` は `cockpit  supervisor gen 1` と `cockpit beta  supervisor gen 1` と出た。本物の lease と登記の置き場に、試験の開始より新しいファイルは0件だった。
- 付記: 最初に1つ目を `--label` なしで打ったら、セッション名の要求は書かれなかった。いまの決まり（label が `cockpit` のときだけ書く）どおりで、変えていない。
- 検証用のペイン2つは閉じた。

### いまの統括の文書の写しでの確かめ（統括が1人のときの形）

- 形: いま hub で動いている統括の `.oe/handoff.md`・`.oe/START-HERE-cockpit-succession.md`・`.oe/board.json`・`.oe/board-ledger.jsonl` を scratchpad の一時のワークスペースに写した（commit しない・中身は記録に書かない）。
- 結果:
  1. `oe_supervisor_dir <写し> ""` は `<写し>/.oe` を返した。
  2. `merge.py merge` は、写しの `board.json` と1バイトも違わないデータを出し、`build.py check` を通った。
  3. `merge.py latest-url` は、写しの台帳の最後の `published` と同じ URL を返した。
  4. `ledger.py check` は写しの台帳を通した。
  5. lease の無い一時の置き場で `oe handoff prepare -w <写し>` を打つと、`<写し>/.oe/handoff.md` の機械の節だけが書き換わり、人が書く節は1バイトも変わらなかった。`.oe/supervisors/` は作られなかった。
- 付記: 合わせたデータ（`board-merged.json`）は一時ファイルから作るので、権限が 600 になる（元の `board.json` は 644）。手元で読むだけのファイルなので、そのままにした。

## GATE 4: 実装SO（2026-12-04）

- 形: 弱 SO・1レーン。`so-compare --codex-only -w <worktree>`（`SO_TIMEOUT=600`）。依頼文は変更の要点と検証の問い5つ（統括が1人の経路の不変・bash 3.2 と `set -u`・ロック・`merge.py` の合わせ方・名前の検査）。`.oe/` の中身とほかのリポジトリの情報は入れていない。
- 結果: Codex（gpt-6.1-sol・設定から解決）が1回目で返った（192 秒・`tool_status=not_observed`）。確定した指摘6件と、推測の指摘1件。出力は worktree の `tmp/so-671-impl/codex-stdout.txt`（git の対象外）。
- 根拠を自分で確かめたもの: 指摘5 の「jq の `$` と Python の `match` は末尾の改行を通す」は、jq と Python で `"beta\n"` を照らして確かめた。指摘3 は `bin/oe-recover` が lease の `label` をそのまま登記に書く行を読んで確かめた。

### 採否

| 指摘 | 重さ | 採否 | 直し |
|---|---|---|---|
| 1. 席の宣言のパスを正規化しないので、`..` や `.` で名前の判定をすり抜ける | 高 | 採る | `lib/supervisor-dir.sh` がパスの `.` と `..` を畳み、親のディレクトリがあれば実のパスに直してから判定する。テスト5件 |
| 2. 名前の無い統括の `board.closed.json` を番号の数え上げで読まない | 中 | 採る | `merge.py` の数え上げに足した。テスト1件 |
| 3. 復帰で登記の label から統括の名前が落ちる | 中 | 採る | `oe-recover` は登記に `<label> <名前>` を書く（lease の label は変えない）。テスト1件 |
| 4. 名前つきの lease を作ったあと自分を binding に書けないと、作りかけの lease が名前を塞ぐ | 中 | 採る | `oe-lease` は、名前つきの作成で binding に失敗したら作った lease を閉じてから止まる。テスト3件 |
| 5. 名前の検査が Bash・jq・Python で食い違う（末尾の改行・予約された名前） | 低 | 採る | 検査（`validate-lease.sh`）は文字列全体のアンカーにし、予約された名前を落とす。`merge.py` は `fullmatch` と予約された名前の除外。テスト5件 |
| 6. 1つの台帳に同じ秒の `published` が2つあると、最新の URL を決めない | 低 | 採る | 台帳ごとに行の順で最後を取り、台帳どうしだけを時刻で比べる。テスト1件 |
| 7. 番号のロックの引き取りで、取ったばかりの他人のロックを消しうる（推測） | 中 | 採る | 引き取りのロックの中で置き去りかを確かめ直してから消し、外すときは自分が持っているかを見る（`lib/lease.sh` と同じ形）。テスト2件 |

- 直したあと、`test_supervisor_dir.sh`（43件）・`test_lease.sh`（192件）・`test_oe_recover.sh`（136件）・`test_lease_handoff.sh`（104件）・`test_multi_supervisor.sh`（53件）・`test_lease_writers.sh`（70件）が bash 5 と bash 3.2 の両方で通り、`test_merge.py`（25件）と `test_ledger.py` が通った。`shellcheck` は変えたファイルに新しい警告を出さなかった。
- 失敗と直し（テストを書く途中）: テストの説明文の二重引用の中に、バッククォートで囲んだ `..` を書いてしまい、コマンド置換になった。言葉に置き換えた。

## GATE I3（2026-12-04）

- 実装SO の直しを入れた `4da7bf5` で、engine のテスト全部を bash 5 と bash 3.2 で順に回し、変更の前（`7ff686f`）と比べた。変わった行は、足したテストの件数が増えた行（`test_lease.sh` 154→192・`test_lease_writers.sh` 52→70・`test_lease_handoff.sh` 78→104・`test_handoff_retire.sh` 200→205・`test_oe_recover.sh` 129→136・`test_lease_observe.sh` 27→29・新しい `test_supervisor_dir.sh` 43・新しい `test_multi_supervisor.sh` 53）と、変更の前に落ちていて今回は通った2本（`test_envelope.sh`・`test_prompt_receipt.sh`）だけだった。後の2本はこの変更が触らない仕組みのテストで、変更の前の回でも1回目は通っていたので、回すたびに結果が揺れるテストと読む [speculation]。`test_oe_entry.sh` と `test_oe_refute.sh` は前後で同じ落ち方だった。bash 5 と bash 3.2 の結果は同じだった。
- スキルのテスト（`test_merge.py` 25件・`test_ledger.py`・`html-one-pager` の `test_build.py`）も通った。
- 受入 A1〜A8 との照合: A1（名前のある統括の置き場とセッション名と引き継ぎ・I1-2〜I1-5 のテストと M3）・A2（M1〜M8）・A3（上の比べ・写しでの確かめ）・A4（`test_merge.py`・M4・I1-1 の (b)）・A5（M5）・A6（名前の検査のテスト・M6・DJ-16 のテスト）・A7（`doc-flow-guardrail` と `judgment-board-flow` の文書）・A8（`shellcheck` の差の確かめ）がすべて満たされている。
- 付記: 最初に回したときは、`html-one-pager` のテストを `ls` で探したため、`ls` が飾りつきの出力を返して呼べていなかった。`find` で探し直した。この環境の `ls` は、コマンド置換の中でも飾りつきの出力を返す（I3-4 で会話の記録のパスを取り違えたのと同じ原因）。
