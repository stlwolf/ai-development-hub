---
id: "01M8PAZHVC78WS68K8VZGPQB7S"
title: "#671 同じリポジトリに統括が複数いても、統括の文書と席が混ざらない作りにする"
date: 2026-11-30
type: plan
status: stable   # 実装完了（2026-12-04・PR #700）。ゲート3 は 1262647 の版で通過（owner が Q150〜Q156 をすべて推奨どおり）。承認のあとの直しは「ゲート3 のあとの変更」の H1 と H2（どちらも変更。owner が 2026-12-05 に判断ボードで2件とも受け入れた・H1 で残る形は #710）
so:
  design: weak
  impl: weak
  reason: "engine と配るスキル2本にまたがるが、統括が1人のときの形を変えない追加が中心で、ゲート3 で owner が plan を見る（brief の SO モード）"
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/671"
    reason: "本 plan の issue"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/671#issuecomment-7280092831"
    reason: "着手時の認識合わせの確定版（深掘りなし）。「issue に書いていないが要ること」の9項目はここから来た"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/671#issuecomment-6987193934"
    reason: "owner との整理（2026-11-19）。この plan はこの方向に沿う"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/671#issuecomment-7142361857"
    reason: "着手前の下調べ（2026-11-25）。主張は「上流の主張の確かめ」で行を開いて確かめ直した"
  - type: reference
    ref: "projects/orchestration-engine/docs/episodes/2026-11-30-episode-671-multi-supervisor.md"
    reason: "この plan の作業の記録（P1 の確かめ・build.py での試し・設計SO の採否）"
  - type: reference
    ref: "projects/orchestration-engine/docs/plans/2026-11-08-plan-576-supervisor-session-name.md"
    reason: "統括のセッション名の要求（名前の形と要求の記録）を入れた plan"
  - type: reference
    ref: "projects/orchestration-engine/docs/decisions/2026-10-25-decision-538-judgment-board-flow.md"
    reason: "判断ボードの流れ（統括ごとに1枚・台帳・追加の印）の決定。この plan はその上に統括が複数のときの形を足す"
tags: [orchestration, supervisor, multi-supervisor, handoff, judgment-board, lease, plan]
---

# #671 同じリポジトリに統括が複数いても、統括の文書と席が混ざらない作りにする

## 背景

owner が別のサービスのリポジトリで Epic に当たる issue を2〜3本同時に進めることを考えたとき、engine とスキルが「1つのリポジトリに統括は1人」の前提で、統括の文書を作業層 `.oe/` の固定の名前に1つずつ置いていると分かった（2026-11-19・issue 本文）。同じワークスペースで統括を2人動かすと、引き継ぎ文書・席の宣言（succession board）・判断ボード（judgment board）のデータと台帳・セッション名・見取り図のデータと公開ファイルの5つを、両方が同じ場所に書く。

## この plan の範囲

- 5つの置き場を、統括ごとに分かれる置き場と名前にする。統括が1人のときの置き場と名前は、いまと変えない。
- 統括の名前を、付けたいときだけ渡せるようにする。最初に席を取るとき（`oe register root`）に渡して lease に記録し、交代（`oe handoff take`）では lease から引き継ぐ。セッション名・統括ごとのフォルダ・判断ボードのタブに同じ名前を使う。
- 判断ボードを owner が見る1枚にまとめ、中を統括ごとのタブで分ける。データと台帳は統括ごとに分ける。
- 席を書き換える verb（take・retire・recover）が、別の統括の席の宣言を取り違えないようにする。
- 見張り（`oe-vitals`）と `oe tree`・`oe recover` が、統括が複数いるときに統括を取り違えないようにする。
- 移行の手順と、統括が1人のときの使い方が変わらないことを確かめる検査、統括を2人立てる通しの試験を置く。

範囲の外（brief と確定版のとおり）:

- `oe handoff take` が前任の退任の申告を確かめない件（夜間の調査で再現済み・統括が別に起票する）と、#677（交代の処分の表を `prepare` が先に作る）。同じ `oe-handoff` を触るので、ぶつかりうる箇所だけを「ぶつかりうる箇所」節に書き、直さない。
- issue の取り合いを止める仕組み（11-19 の整理で外した）。
- #564 の名前の付け替えそのもの（`seat` を `current_supervisor` にするなど）。この plan で足す名前は #564 の決まりの案に合わせる。
- 名前の無い統括に、あとから名前を付ける付け替え（lease の名前の書き換えとフォルダの移動）。必要になったら別の issue にする。

## 上流の主張の確かめ（結果）

主張ごとに、確かめた度合いを書く。`verified` は自分で行を開いて確かめたもの、`unverified-summary` は出典があるが動きを試していないもの、`speculation` は出典が無い読みである。行の番号は `7ff686f` のものである。

| 主張 | 度合い | 出典 |
|---|---|---|
| `oe-handoff` の既定の引き継ぎ文書は `<workspace>/.oe/handoff.md` で、prepare・start・take・retire の4か所で別々に組み立てている | verified | `projects/orchestration-engine/bin/oe-handoff:197`・`:446`・`:516`・`:942` |
| take は引き継ぎ文書の有無を、前任の lease を引く前に確かめる | verified | `bin/oe-handoff:516`・`:543`（文書）・`:703-736`（lease） |
| 席の宣言は既定の置き場を持たず、`--board` か `OE_BOARD_FILE` で渡す。take と retire は渡されないと止まる | verified | `bin/oe-handoff:515`・`:539`・`:941`・`:952` |
| take は席の宣言の `現統括:` の行の「統括N代目」に1を足して代を決める | verified | `bin/oe-handoff:671-674` |
| take は前任のペインのプロセスを binding に持つ lease を引き、同じ lease の generation を進める | verified | `bin/oe-handoff:703-811` |
| `oe recover` は、渡された席の宣言の現統括を、自分の lease との対応を確かめずに自分へ張り替える | verified（設計SO の指摘を行で確かめた） | `bin/oe-recover:436-446` |
| `oe-register root` は登記を書いてから、lease を best-effort で作る。lease の `label` は `--label` の値（無ければ `cockpit`）で、セッション名の要求は `LABEL == cockpit` のときだけ書く | verified | `bin/oe-register:245-258`・`:56`・`:77` |
| `oe-handoff` には `cockpit` の固定の値が4か所ある（前任の lease が無いときに作る lease の `label`・そのときの `lease_bound` のイベント・take の自己登記の `--label cockpit`・交代のイベントの `label`） | verified | `bin/oe-handoff:762`・`:770`・`:864`・`:909` |
| lease の型は `additionalProperties: false` で、検査の `validate-lease.sh` は知らない項目を拒み、`oe_lease_whoami` は項目を列挙して返す。項目を足すにはこの3つを直す | verified（`whoami` と検査は設計SO の指摘を行で確かめた） | `schemas/oe-lease.schema.json`・`scripts/validate-lease.sh:64`・`lib/lease.sh:499-500` |
| lease の置き場には、session_id の登録で使う全 lease に共通のロック（`.sessions.lock`）がある | verified | `lib/lease.sh:218`・`:268` |
| `oe-lease create --root` は、同じワークスペースにほかの統括の lease があっても止めずに新しい lease を作る（統括が2人いれば root の lease は2本になる、とコードからは読める） | verified（コードの読み）・動きは未確認 | `bin/oe-lease:68-106`・`bin/oe-register:51-60` |
| `oe-vitals` は、席の宣言のファイルの親の親を workspace と決める。席の宣言を `.oe/` より深いフォルダに置くと workspace を取り違える | verified | `bin/oe-vitals:257` |
| `oe-vitals` は、同じワークスペースの統括の lease が複数あるとき、生きているのが1つならそれを選ぶ。見張る統括が死ぬと、生きている別の統括を選びうる | verified | `bin/oe-vitals:271-272` |
| 見張りの `oe-vitals` は cron でなく launchd の1本で動いており、`OE_BOARD_FILE` に席の宣言を1つ渡している | verified（手元の plist） | owner の手元の launchd の設定（hub の管理外） |
| `oe-handoff retire` は、実行時の open PR（作者で絞らない）と main 以外の worktree のすべてに、前任の申告の表で処分を求める | verified | `bin/oe-handoff:1188-1256`・`canonical/skills/doc-flow-guardrail/SKILL.md:177` |
| `oe-recover` は、前の binding より後に書かれた `.oe/report-*.md` と `.oe/question-*.json` を、ワークスペースの根から一覧にする | verified | `bin/oe-recover:581` |
| `build.py` はデータの JSON を1つだけ受け取り、データを埋め込んだ1枚の HTML を作る。ページの JS は実行時にほかのファイルを読まない | verified | `canonical/skills/html-one-pager/build.py` の `make_parser`・`page.js` と `tabs.js` に `fetch` が無い |
| 判断ボードの「表は判定カードの節のあとに置く」検査（E-K3）はページ全体で見る | verified | `build.py:786-790`・`:1226-1234` |
| タブの key は英小文字で始まり英小文字と数字だけの20文字までで、`-` と `_` を使えない | verified | `canonical/skills/html-one-pager/SKILL.md:121` |
| 2人分の判断ボードのデータを「いま決めること」と「記録」の2段のタブに合わせると、今の `build.py check` を誤り無しで通る。統括ごとに1つのタブにすると E-K3 で止まる。key と番号を重ねると E-C1・E-I2 で止まる | verified（試した） | episode の「P1: 判断ボードを1枚にする形を build.py で試した」 |
| Artifact の道具は、別の会話から同じ URL へ出すときは先に読む要があり、読んだあとに新しい版が出ていれば断って新しい版を渡す | unverified-summary（道具の説明にある・動きは試していない） | Artifact の道具の説明（`url` と `force` の項目）・`judgment-board-flow/SKILL.md` の12節 |
| Artifact の道具は、更新のときに渡さなかった補助のファイルを前の版のまま残す（11-19 の整理） | unverified-summary（道具の説明にある・動きは試していない） | Artifact の道具の説明の「Supporting files」。`html-one-pager/SKILL.md:601` は「ほかのファイルを解決しない」と書いており、道具の説明と食い違う |
| 出し直す側が全員のデータを集める形だと、あとの側が前の側の追加を消す（11-25 の下調べの推測） | speculation（形を分けて読む） | データのファイルは統括ごとに分かれるので、ファイルの上では消えない。ページの上では、2人がほぼ同時に出し直すと巻き戻りうる（設計SO の指摘9）。DJ-9 で道具の断りに頼り、I1-1 で確かめる |
| 11-25 の下調べが「`tests/test_lease_handoff.sh` は `START-HERE-cockpit-succession` を参照している」とした点 | 実物と違う（確定版で訂正済み） | `tests/test_lease_handoff.sh:85` は `START-HERE-board.md` という名前で席の宣言を作る |

## 言葉と、足す名前

#564 の決まりの案（プログラムの識別子として書ける名前・造語を作らない・「席」「代」を名前にしない）に合わせる。

- 統括の名前は、識別子 `supervisor_name` で呼ぶ。文書では「統括の名前」と書き、初めて出すときに `supervisor_name` を添える。
- 席の宣言は、#564 の用語の表の案に合わせて「席の宣言（succession board）」と書く。判断ボード（judgment board）と区別する。

足す名前の候補と理由:

| 足すもの | 採る名前 | 採らない候補と理由 |
|---|---|---|
| lease の項目 | `supervisor_name` | `name`（委譲の lease にも名前があるように読める）・`display_name`（フォルダ名にも使うので表示だけの名前ではない） |
| 名前を渡す引数 | `oe register root --name <名前>`・`oe-lease create --root --name <名前>` | `--supervisor-name`（`root` が統括を指すので長いだけ） |
| 統括ごとのフォルダ | `.oe/supervisors/<supervisor_name>/` | `.oe/cockpit/<名前>/`（#564 で `cockpit` は統括の居場所の label とされ、意味が混ざる）・`.oe/<名前>/`（`.oe/` 直下のほかのファイルやフォルダと名前が重なりうる） |
| 置き場と名前の関数 | `lib/supervisor-dir.sh` の `oe_supervisor_dir <workspace> <supervisor_name>`・`oe_supervisor_name_valid <名前>`・`oe_supervisor_name_of_board <席の宣言のパス>` | `lib/seat.sh` に足す（`seat.sh` は席の宣言の読み書きの lib で、#564 で名前を付け替える対象なので混ぜない） |
| 判断ボードを合わせる道具 | `canonical/skills/judgment-board-flow/merge.py`（`merge`・`next-number`・`latest-url`） | `ledger.py` に足す（`ledger.py` は1人の統括の台帳の道具で、ページのデータと全員の台帳を読む仕事は持たない） |
| 合わせたデータの置き場 | `.oe/board-merged.json`（出し直すたびに作り直す・正本ではない） | — |
| 番号の共有のカウンタ | `.oe/board-numbers.json`（`Q` と `候補` の次の番号） | — |
| 統括自身の issue の無い問いの key の前置き（名前のある統括） | `sup_<名前>_` | `cockpit_<名前>_`（名前の無い統括の `cockpit_<自由な語>` と区切りが一通りに決まらない） |
| 交代の処分の語（DJ-14 で owner が入れると決めたとき） | `担当外` | 既存の語（`済んだ`・`引き継ぐ`・`取り消す`）が日本語の値なので、同じ形にする |

## 設計判断

### DJ-1 統括の名前を lease のどこに入れるか（GATE 3 の問い1）

lease に新しい項目 `supervisor_name` を足し、`label` は `cockpit` のままにする（推奨）。

- `label` の `cockpit` は、いまの読み手が「統括である」印として読んでいる。セッション名の要求を書く条件（`bin/oe-register:77`）・前任の lease が無いときに作る lease（`bin/oe-handoff:762`）・テストの fixture である。`label` に名前を入れると、この意味が変わり、どれも直す対象になる（knowledge item `01M26JN76NB52NMBJFZ7FKVH3V` の教訓。意味を変えずに目的を達する置き方を先に探す）。
- `supervisor_name` が無い lease、または空の lease は、名前の無い統括として、いまと同じに扱う。lease の `format` は 1 のままにし、型（`schemas/oe-lease.schema.json`）と検査（`scripts/validate-lease.sh`）に任意の項目として足し、`oe_lease_whoami` の返す項目にも足す。
- 交代で generation を進める書き込みは lease の記録のほかの項目を残して書くので、名前は消えない（`lib/lease.sh:345-349`）。
- ほかの案: `label` に名前を入れる。項目が増えないが、上の読み手を全部直すことになり、`label` が「統括である」印でなくなる。

### DJ-2 名前の決まり

- 使える形は `^[a-z][a-z0-9-]{0,23}$` とする（英小文字で始まり、英小文字・数字・`-` が続く24文字まで）。owner の「英数字とハイフン程度」に合わせ、大文字を外す。macOS の既定のファイルシステムは大文字と小文字を区別しないので、`Epic` と `epic` が同じフォルダになるためである。
- `_` は使えない。判断ボードのカードの key で名前の区切りに `_` を使うので、名前の中に `_` があると区切りが一通りに決まらない（knowledge item `01M5PTAXJ7H0WFZ5C83HXD4RZ4` の教訓）。
- 次の名前は断る。`cockpit`（名前の無い統括の登記の label と、判断ボードのタブの名前と重なる）と、`i` と数字だけの名前（`i900` など。子の問いのカードの key の前置き `i<issue>_` と重なる）。
- 検査は `oe_supervisor_name_valid` の1か所に置き、`oe register root` と `oe-lease create` がそれを呼ぶ。

### DJ-3 名前の渡し方と引き継ぎ

- 渡すのは、最初に席を取るとき（`oe register root --name <名前>`）だけである。
- 名前のある登記は、登記（delegate registry）を書く前に名前を確かめて確保する。確保できなければ登記も lease も書かずに exit 1 で止まる（いまの `oe-register` は登記を書いてから lease を best-effort で作るので、この順のままだと「断ったのに登記は済み・終了は成功」になる）。名前の無い登記は、いまの順と best-effort のままにする。
- 名前の確保は、lease の置き場の共通のロック（`.sessions.lock` と同じ仕組みの `.names.lock`）の中で、DJ-4 の検査をしてから `oe-lease create --root --name` で lease を作る。2つのペインが同時に同じ名前で席を取っても、通るのは1つだけである。
- 自分の lease がすでにあって名前が違うときは、書き換えずに止める（名前の付け替えは範囲の外）。同じ名前なら何もしない（いまの再登記と同じく冪等）。`--name` を省いた再登記は、名前を消すことと読まない。
- 交代では、take が同じ lease の generation を進めるので、名前は lease に残ったまま後継に渡る。後継は名前を打ち直さない。復帰（`oe recover`）も同じ lease の binding を張り替えるだけなので、名前は変わらない。

### DJ-4 同じ名前・閉じた名前・名前の無い統括が複数いるとき（確定版の［別モデル］の項目）

- 同じ名前: `oe register root --name X` は、同じワークスペース（実のパスで比べる）の開いた統括の lease に `supervisor_name` が `X` のものがあれば、止まる。
- 閉じた名前と残ったフォルダ: `.oe/supervisors/X/` がすでにあり、それを持つ開いた lease が無いときも止まる。フォルダは、前に `X` を使った統括の問いの key（`sup_X_…`）と台帳を持つので、同じ名前を使い直すと、保存先に残った古い答えが新しい問いに付きうる。フォルダがあることを名前の予約として扱い、使い直したいときは owner がフォルダを片づけてから使う。
- 統括をやめるとき（交代ではなく、その統括の仕事が終わったとき）は、開いた問いを取り下げ、判断ボードのデータを `board.json` から `board.closed.json` に名前を変えてから lease を閉じる。`merge.py` は `board.json` だけを読むので、やめた統括のタブは次の出し直しで消える。この手順を `judgment-board-flow` に書く。
- 名前の無い統括が2人目として独立に席を取ること（別の lease で2本）は、分離の保証の外とする。`oe register root` は止めずに、標準エラーに「同じワークスペースに名前の無い統括がもういる。文書の置き場が重なるので、2人目は --name を付けて席を取る」と出す。止めないのは、いまの手動の並列の交代（`doc-flow-guardrail` の③の入口の1つ）で、前任と後継の名前の無い lease が一時的に2本になる経路があるためである。同じ lease の交代（take）は1本のままなので、この警告は出ない。
- 配るスキル（`doc-flow-guardrail` の③）に、「同じリポジトリで2人目以降の統括は名前を付けて席を取る」を書く。

### DJ-5 統括ごとの置き場（5つの置き場）

名前の無い統括は、いまの置き場のままにする。名前のある統括は `.oe/supervisors/<supervisor_name>/` に置く。統括が1人のときは名前を付けなくてよいので、いまの置き場は変わらない。

| 置き場 | 名前の無い統括（統括が1人のときの形） | 名前のある統括 | 決め方 |
|---|---|---|---|
| 引き継ぎ文書 | `.oe/handoff.md`（いまの既定） | `.oe/supervisors/<名前>/handoff.md` | `oe-handoff` の既定を1つの関数にし、lease の名前から決める（DJ-6） |
| 席の宣言（succession board） | いまの置き場（hub では `.oe/START-HERE-cockpit-succession.md`）。engine は名前を決めない | `.oe/supervisors/<名前>/` の中。ファイル名は統括が決め、引き継ぎ文書に書く | engine は既定を持たないまま（`--board`・`OE_BOARD_FILE`）。置き場と lease の名前の対応は DJ-16 で確かめる |
| 判断ボードのデータと台帳 | `.oe/board.json`・`.oe/board-ledger.jsonl` | `.oe/supervisors/<名前>/board.json`・`.oe/supervisors/<名前>/board-ledger.jsonl` | `judgment-board-flow` に書く。ページは全員で1枚（DJ-9） |
| セッション名 | `cockpit <リポジトリ名> gen<N>`（代が分からなければ `cockpit <リポジトリ名>`） | `cockpit <リポジトリ名> <名前> gen<N>`（代が分からなければ `cockpit <リポジトリ名> <名前>`） | `lib/session-title.sh`（DJ-7） |
| 見取り図のデータと公開ファイル | `.oe/map-*.json`・`.oe/page-map-*.html` | `.oe/supervisors/<名前>/map-*.json`・`.oe/supervisors/<名前>/page-map-*.html` | `judgment-board-flow` の見取り図の扱いと、DJ-11 |

ほかに統括ごとに分けるもの:

- 統括自身の問いのファイル（`judgment-board-flow` の4節の `.oe/question-cockpit-<n>.json`）は、名前のある統括では `.oe/supervisors/<名前>/question-cockpit-<n>.json` に置く。issue の無い問いのカードの key の前置きは、名前の無い統括はいまの `cockpit_` のまま、名前のある統括は `sup_<名前>_` にする。`sup_` で始まる key は、名前の無い統括の key（`cockpit_`）とも、子の key（`i<issue>_`・`<repo>_i<issue>_`）とも、DJ-2 の決まりのもとでは前置きが重ならない。重なったときは、合わせたページの検査（E-C1）で止まる。

統括に依らず共有のままにするもの（issue 本文の「issue 番号で名前を付ける作業層の文書は、統括に依らずリポジトリで共有のままでよいか」への答え）:

- 子への依頼の書面（`.oe/brief-<issue>-*.md`）・報告（`.oe/report-<issue>-*.md`）・子の問いのファイル（`.oe/question-<issue>-<n>.json`）・承認の記録（`.oe/decision-<issue>-gate3.md`）は、`.oe/` 直下で共有のままにする。どの issue をどの統括が持つかは owner が決め（11-19 の整理）、1つの issue を持つ統括は1人なので、名前が重ならない。子は書面の「報告の宛先」でどの統括に送るかを知るので、置き場で統括を分ける必要が無い。
- 合わせた判断ボードの公開ファイル（`.oe/page-board-<アカウントの印>[-<回>].html`）・合わせたデータ（`.oe/board-merged.json`）・番号のカウンタ（`.oe/board-numbers.json`）は、全員で1つなので `.oe/` 直下に置く。

ほかの案（ゼロベースの案）: 統括ごとに別の worktree か clone をワークスペースにし、`.oe/` を自然に分ける。engine の置き場の変更は要らないが、統括は既定のブランチで動くのに git は同じブランチを2つの worktree で checkout させない。hub では worktree から sync を走らせると配布のリンクが worktree を指して壊れる前例がある。issue は「同じワークスペース」を前提にしているので採らない。

### DJ-6 `oe-handoff` の既定の引き継ぎ文書を1つの関数にする

- 4か所の既定を、`oe_supervisor_dir "$WORKSPACE" "$name"` で組む1つの関数にまとめる。`--out`・`--handoff`・`OE_HANDOFF_FILE` は、いまと同じく既定より優先する。
- 名前を取る lease は verb ごとに違う（設計SO の指摘2）。
  - prepare と start: 前任が自分のセッションで打つので、自分の lease（`oe_lease_whoami`）。
  - take: 後継にはまだ自分の lease が無いので、席の宣言が指す前任のペインのプロセスを binding に持つ lease（take があとで進めるのと同じもの）。take を打ち直したとき（lease を進めたあとに止まった）は、自分がもう座っている lease。どちらも読むだけの照会で、引き継ぎ文書の有無を確かめる前に行う。
  - retire: take のあとに後継が打つので、自分の lease（`oe_lease_whoami`）。
- 名前が取れなかったとき（lease の置き場が無い・lease が引けない・プロセスを確かめられない）の扱いを、名前が無いときと分ける。
  - ワークスペースに名前のある統括がいない（開いた統括の lease に `supervisor_name` を持つものが無く、`.oe/supervisors/` も無い）ときは、いまの既定（`.oe/handoff.md`）に落とす。統括が1人のときは、いまと同じ動きである。
  - ワークスペースに名前のある統括がいるときは、旧い既定に落とさずに止まり、「`--handoff` で引き継ぎ文書を渡す」と出す。名前のある統括の交代で、名前の無い統括の引き継ぎ文書を読んで申告を照合する形を作らないためである。
- start が後継に送る1行は、いまと同じく引き継ぎ文書のパスなので、後継は名前つきのフォルダのパスを受け取る。

### DJ-7 セッション名

- `oe_session_title_supervisor_name <cwd> [<generation>] [<supervisor_name>]` に名前の引数を足す。名前があれば `cockpit <リポジトリ名> <名前> gen<N>`（代が分からなければ `cockpit <リポジトリ名> <名前>`）、無ければいまと同じ形を返す。
- 名前を代の番号の前に置くのは、`claude --resume` の一覧で同じ統括の代が並ぶためである（11-19 の整理）。
- 要求の記録の形（`format`・`request_id`・`name`）と hook は変えない。hook は名前の中身を見ないので、配る hook の直しは要らない。root の登記は、いまと同じく代を付けない。

### DJ-8 登記の label と、交代のイベントの label

- `oe register root --name X` は、lease の `label` を `cockpit` のままにし、登記の label を `cockpit X` にする。`oe tree` の既定の表示は登記の label を出すので、root が `cockpit X` と出て、2人の統括を見分けられる。名前の無い統括はいまと同じ `cockpit` である。
- take の自己登記（`bin/oe-handoff:864`）は、引き継いだ lease の名前があれば `--label cockpit --name <名前>` で登記する。
- 交代のイベント（`bin/oe-handoff:909`）の `label` は、登記の label と同じ値にする（名前の無い統括は `cockpit` のまま）。前任の lease が無いときに作る lease（`:762`）と、そのときのイベント（`:770`）は、名前の無い統括の経路なので変えない。
- `oe tree --lease` の行と `oe recover hint` の見出しに、名前があれば名前を足す。
- `oe-lease resolve cockpit` は、いまもリポジトリをまたいで `cockpit` の lease が複数あれば断るので、この plan では変えない（設計SO の指摘5 のうち、この部分は採らなかった）。
- 子への依頼の書面の「報告の宛先」の確かめは、「`oe tree` に root `cockpit <名前>` として出ることを確かめてから送る」になる（統括が書面を書くときに書く。固定節は変えない）。

### DJ-9 判断ボードを1枚にする形（GATE 3 の問い2）

出し直す統括が、すべての統括のデータを集めて1枚にする（推奨）。

- 統括は自分のデータのファイル（DJ-5 の表）だけを書く。書くときは、一時ファイルに書いてから名前を変える（集める側が書きかけのファイルを読まないため）。
- 出し直すときは、新しい道具 `merge.py merge` が `.oe/board.json` と `.oe/supervisors/*/board.json` をすべて読んで1つのデータ（`.oe/board-merged.json`）に合わせ、`build.py check` を通してから、`build.py build` で1枚のページにし、全員で共有の URL に出す。
- 統括が1人（データのファイルが1つ）なら、合わせた結果は元のデータと同じにする（タブを足さない）。統括が1人のときのページは、いまと変わらない。出し直しの手順に `merge.py merge` の1手が増えるが、出るページは同じである。統括が1人のときも通すのは、2人目が来たときに、1人目が自分のデータだけから出し直して2人目のタブを消す形を作らないためである。
- 2人以上なら、「いま決めること」と「記録」の2段にし、各段に統括ごとのタブを置く。1段目に判定カードの節と選ぶ表、2段目にそれ以外の表を置く。この形は、`html-one-pager` を変えずに今の検査を通る（episode の試し）。タブの名前は「統括 <名前>」（名前の無い統括は「統括（名前なし）」）で、タブの key は段と並びの位置から作る（1段目は `d1`・`d2`…、2段目は `r1`・`r2`…）。タブの key には `-` が使えないので、名前から作らない（knowledge item `01M5PTAXJ7H0WFZ5C83HXD4RZ4` の教訓）。統括を足したり除いたりするとタブの位置が変わり、URL の `#` で開くタブがずれることは受け入れる。1段に置けるタブは6つまでなので、統括は6人まで並べられる。
- 表の key は保存先に入らないので、合わせるときに位置の前置きを付けて付け直し、選び方のカードの `tables` も同じに直す。カードの key は保存先の doc id なので付け直さない。
- 番号（`Q<数字>`・`候補<数字>`）は、共有のカウンタ（`.oe/board-numbers.json`）から振る。`merge.py next-number` は、ロックの中で、カウンタと、すべての統括のデータと台帳で使った最大の番号を比べ、大きいほうに1を足して返し、カウンタを進める。番号は振った時点で確保されるので、2人が同じ番号を振ることは無い（設計SO の指摘7）。カウンタが無いときは、データと台帳の最大から始める。統括が1人のときも同じ道具で振ってよく、いままでどおり手で続きの番号を振ってもよい（番号の重なりは合わせたページの検査で止まる）。
- 回収: 統括は保存先を読み、自分のデータにある key だけを回収する（`ledger.py collect --board` に自分のデータを渡す。ほかの統括の key はデータに無いので `collect` が断る）。一括の答えの範囲（`announced` の `bulk`）は、統括ごとの台帳で持つ。
- 最新の URL と版: 統括は自分の台帳にだけ書く。最新の URL と版の正本は、すべての統括の台帳の `published` のうち時刻が最も新しいものとし、`merge.py latest-url` で引く（読むだけ）。統括が1人なら、いまの「台帳の最後の `published`」と同じ結果になる。共有の記録のファイルは足さない（設計SO の指摘8 を、統括ごとの台帳を他人が書かない形で採った）。
- 出し直す前には、必ず `merge.py latest-url` で URL を引く。引いた URL が自分の台帳の最後の `published` の URL と違えば、ほかの統括が作り直したので、新しい URL へ出し直し、自分の開いた問いについて `judgment-board-flow` の10節の「作り直したとき」の頼み（前のページで答えていたら一言）を、自分の次の案内に添える（設計SO の指摘10）。
- 2人がほぼ同時に出し直したとき: 別の会話から同じ URL に出すときは先に読む決まり（`judgment-board-flow` の12節）のままにし、Artifact の道具が「読んだあとに新しい版が出た」として断ったら、データを集め直して出し直す。これで、あとから出した側が、前の側の新しい問いをページから消す巻き戻り（設計SO の指摘9）を防ぐ。道具がこの断り方をするかは I1-1 で確かめ、断らなければ、合わせてから出し直して台帳に書くまでを1つのロック（`merge.py lock`・`merge.py unlock`）で囲む形に替える（plan の補正として申告する）。
- ほかの案: ページが実行時に統括ごとのデータのファイルを読む形（Artifact の補助のファイルとして載せ、統括は自分のファイルだけを差し替える）。いまのページは埋め込んだデータを描くだけで実行時にファイルを読まない（`page.js`・`tabs.js`）ので、描画を JS に足し、`build.py` の検査と同じものを JS 側にも持つことになる。`html-one-pager` の `build.py`・`page.js`・`tabs.js`・`SKILL.md`・`tests/`・`examples/` を変える。この案を選ぶなら、#686（同じスキルのフォントの変更）と順番を決める必要がある。

### DJ-10 子の問いの流れは変えない

子の問いのファイルの書き方・置き場・key の前置き（`i<issue>_`）は変えない。子は、書面の「報告の宛先」の統括へ送るだけである。統括は、自分が持つ issue の問いだけを自分のデータに写す。

### DJ-11 見取り図と、担当の統括の見せ方（GATE 3 の問い4）

推奨は、新しい部品を足さずに、次の3つの面で見せることである（knowledge item `01M19CPRGAY3GJMM1DQPFKPFW0` の教訓で、面の選び方は owner に聞く）。

- 判断ボードの統括ごとのタブ。タブの名前が統括の名前で、そのタブの「動いている作業」の表がその統括の issue である。
- 見取り図は統括ごとに分けたまま（11-19 の整理の「見取り図そのものは統括ごとに分けてもよい」）にし、状況の部品の `who` に「統括 <名前>」「子（#N）」の形で書く決まりを `judgment-board-flow` に足す。`build.py` は変えない。
- `oe tree` の root の label（DJ-8）とセッション名（DJ-7）。

ほかの案: 見取り図を全員で1枚に合わせ、状況の全部の状態（`waiting`・`running`・`trigger`・`done`）に担当の統括の列を足す。`build.py` と状況の部品の検査と `SKILL.md` を変える（`html-one-pager` の変更になり、#686 と順番を決める必要がある）。

### DJ-12 見張り `oe-vitals`（GATE 3 の問い3）

統括ごとに見張りの job を1本ずつにする（推奨）。

- 各 job の `OE_BOARD_FILE` に、その統括の席の宣言を渡す。`oe-vitals` の引数と環境変数の意味は変えない。
- workspace の決め方を直す。席の宣言のパスを上にたどり、最初に出会う `.oe` という名前のフォルダの親を workspace にする。見つからなければ、いまの「親の親」に落とす。名前の無い統括の席の宣言（`.oe/` 直下）では、いまと同じ結果になる。
- 統括の lease の選び方: `OE_VITALS_LEASE_ID` はいまと同じく最優先である。無ければ、席の宣言が `.oe/supervisors/<名前>/` の中にあればその名前の lease だけ、`.oe/` 直下にあれば名前の無い lease だけを候補にする。候補が1つなら選ぶ。名前で候補を絞ったときは、いまの「生きているのが1つならそれ」には落とさない（見張る統括が死んだとき、生きている別の統括を選んで死を見逃さないため・設計SO の指摘）。決まらなければ、いまと同じく席の宣言のペインで判定する。
- 見張りの job の登録は owner の手元の launchd で、hub の管理外である。2人目の統括を立てるときに job を1本足す手順を、移行の手順に書く。
- ほかの案: 1本の job で複数の席の宣言を見る（`OE_BOARD_FILE` に複数を渡すか、新しい環境変数を足す）。登録は1本で済むが、`oe-vitals` の引数の意味を変える。ほかの案: job ごとに `OE_VITALS_LEASE_ID` を固定する。いまの引数のままでできるが、lease を作り直す経路（手動の並列の交代）で古い id を見続ける。

### DJ-13 `oe recover` と `oe tree`

- `oe recover hint` は、ワークスペースの開いた統括の lease ごとに1行のコマンドを出すいまの形のままで、見出しに名前を足す（DJ-8）。
- `oe recover` が「前の binding より後に書かれた報告と問いのファイル」として `.oe/` 直下を一覧にする所は変えない。報告と子の問いは共有の置き場なので、ほかの統括の issue のファイルも出るが、いまも「時刻で絞った参考の一覧」なので害は無い。
- `oe recover` が席の宣言を張り替える前に、DJ-16 の検査を通す。
- `oe tree` は複数の root をいまも描ける。登記の label（DJ-8）で見分ける。

### DJ-14 交代の照合が、もう1人の統括の PR と worktree にも処分を求める件（GATE 3 の問い6）

P1 で見つけた、確定版に無い混ざり方である（episode の「交代の申告の照合が、もう1人の統括の PR と worktree にも処分を求める」）。

推奨は、この issue に入れ、処分の語に `担当外` を足すことである。

- `retire` は、`担当外` を処分の付いた行として受け付け（いまの語の検査は `bin/oe-handoff:1168`）、それ以上は何も求めない。後継はその項目を引き取らない。
- 補足の列に担当の統括の名前を書く決まりにする（機械は見ない）。
- `doc-flow-guardrail` の④の2（自己申告の表）に、「同じリポジトリのほかの統括の PR と worktree は `担当外` と書き、補足に担当の統括の名前を書く」を足す。
- ほかの案: この issue に入れず、別の issue にする。そのあいだ、統括が2人いるリポジトリで交代すると、前任はほかの統括の項目に `引き継ぐ` などの意味の違う処分を書くか、`retire` が止まる。

### DJ-15 PR の数（GATE 3 の問い5）

推奨は1つである。engine とスキルの変更は、統括を2人立てる通しの試験（I3-3）で両方がそろって初めて確かめられるので、1つの PR に入れ、コミットを step ごとに分ける。plan と episode もこの PR に入る。

ほかの案: 2つに分ける（engine の PR と、判断ボードとスキルの PR）。レビューの面が分かれるが、通しの試験は2つ目の PR にしか置けず、1つ目の PR だけでは統括が2人のときの形を確かめられない。

### DJ-16 席の宣言と lease の名前の対応を、席を書き換える verb で確かめる

設計SO の指摘1 で足した判断である。`oe recover` は、渡された席の宣言を、自分の lease との対応を確かめずに自分へ張り替える（`bin/oe-recover:436-446`）。take も、渡された席の宣言が指す前任のペインから lease を引くので、別の統括の席の宣言を渡すと、その統括の lease を進めて席を取りうる。

- 対応の決まり: 席の宣言が `<workspace>/.oe/supervisors/<名前>/` の中にあれば、扱う lease の `supervisor_name` が `<名前>` であること。それ以外の置き場にあれば、扱う lease が名前を持たないこと。
- take（前任の lease）・retire（自分の lease）・recover（自分の lease）が、席の宣言を書き換える前に `oe_supervisor_name_of_board` でこの対応を確かめ、合わなければ何も書かずに exit 1 で止まる。
- 名前の無い統括が1人のときは、席の宣言がどこにあっても lease は名前を持たないので、いまと同じに通る。

## 確定版の「issue に書いていないが要ること」9項目の扱い

| 項目 | 扱い | どこで |
|---|---|---|
| 統括の名前を lease の `label` に入れるか、別の項目にするか | 決める（owner に問う） | DJ-1・GATE 3 の問い1 |
| 判断ボードを1枚にして統括ごとのデータを載せる形 | 決める（owner に問う） | DJ-9・GATE 3 の問い2 |
| 判断ボードの答えの key が統括どうしでぶつからない決まり | 決める | DJ-2・DJ-4（名前の予約）・DJ-5（`sup_<名前>_`）・DJ-9（番号のカウンタと合わせたページの検査）・DJ-10 |
| `oe-vitals` の cron を統括ごとにするか、1行で複数を見るか | 決める（owner に問う）。あわせて workspace の取り違えと、生きている別の統括への乗り換えを直す | DJ-12・GATE 3 の問い3 |
| いま動いている統括の `.oe/` の文書を、新しい置き場へ移す手順 | 決める（名前の無い統括は移さない） | 「移行の手順」節 |
| 「試していない」2点を plan の最初に確かめる | 確かめる（Artifact の道具の断り方も足した） | I1-1 |
| 同じ `oe-handoff` を触る別の2件は範囲に入れない | 範囲の外とする。ぶつかりうる箇所だけ書く | 「ぶつかりうる箇所」節 |
| 達成を見る数 | 決める | 「確かめ方」節の M1〜M8 |
| ［別モデル］同じ名前の統括や、名前を付けない統括が複数いるときの扱い | 決める | DJ-2・DJ-3・DJ-4 |

## 打ち消す側（統括が1人のときに壊しうるもの）

| 壊しうるもの | 守り方 | 確かめ方 |
|---|---|---|
| 引き継ぎ文書の既定 `.oe/handoff.md` | 名前の無い lease・ワークスペースに名前のある統括がいないときは、いまの既定に落とす | 既存の `test_handoff_prepare.sh`・`test_handoff_start.sh`・`test_handoff_take.sh`・`test_handoff_retire.sh`・`test_lease_handoff.sh` が変更の前後で同じ件数で通る。新しい場合を足す |
| セッション名 `cockpit <リポジトリ名> gen<N>` | 名前が無ければいまの形 | `test_lease_writers.sh`・`test_handoff_take.sh` の既存の場合が通る |
| lease の記録の形 | 項目は任意で、無い記録はいまと同じに読む | `validate-lease.sh` が既存の記録の形（名前なし）を通す。`test_lease.sh` |
| 登記の順と best-effort | 名前の無い登記は、いまの順（登記が先・lease は best-effort）のまま | `test_oe_register.sh`・`test_lease_writers.sh` |
| 席の宣言の張り替え（take・retire・recover） | 名前の無い lease は、席の宣言がどこにあっても通る | `test_handoff_take.sh`・`test_handoff_retire.sh`・`test_oe_recover.sh` |
| `oe-vitals` の判定 | 席の宣言が `.oe/` 直下なら、workspace はいまと同じ。名前の無い lease が1つなら選び方もいまと同じ | 既存の `test_oe_vitals.sh`・`test_lease_handoff.sh` の vitals の場合が通る |
| 判断ボードのデータと公開 | データのファイルが1つなら、合わせた結果は元と同じ | `merge.py` のテストで、見本と、いまの hub の判断ボードのデータの写し（commit しない）が、合わせる前と同じになる |
| 登記の label `cockpit` | 名前が無ければ `cockpit` のまま | `test_oe_register.sh`・`test_oe_tree.sh` |
| 交代の照合 | `担当外` を足すだけで、ほかの処分と照合の規則は変えない（DJ-14 を入れるとき） | `test_handoff_retire.sh` の既存の場合が通る |

## 確かめ方

### 統括が1人のときの使い方が変わらないこと

- engine の既存のテスト（`projects/orchestration-engine/tests/` の全部）を、変更の前（`7ff686f`）と後で、bash 5（`bash`）と bash 3.2（`/bin/bash`）の両方で回し、各テストの `=== Results:` の行を比べる。終了コードだけで合否を読まない（knowledge item `01M54X75SV448T2R5Z7MR32E0G` の教訓。bash 3.2 では `set -u` で止まったテストが 0 を返しうる）。master でも落ちるテストがあれば、前後で同じ落ち方であることを見る。
- `judgment-board-flow` の `tests/test_ledger.py` と、`html-one-pager` の `tests/` が変更の前後で通る。
- いま hub で動いている統括の文書の写し（`.oe/handoff.md`・`.oe/START-HERE-cockpit-succession.md`・`.oe/board.json`・`.oe/board-ledger.jsonl` を scratchpad に写したもの。commit しない）で、次を確かめる。
  - `oe_supervisor_dir <写しのワークスペース> ""` が `<写しのワークスペース>/.oe` を返す。
  - `merge.py merge` が、写しの `board.json` だけから、元と同じデータを出す。
  - `merge.py latest-url` が、写しの台帳の最後の `published` の URL を返す。
  - `ledger.py check` が写しの台帳を通す。
  - 名前の無い lease を持つ偽の統括で `oe handoff prepare` を走らせ、写しのワークスペースの `.oe/handoff.md` に書く。
- `shellcheck` が、変えたスクリプトに新しい警告を出さない。

### 統括を2人立てる通しの試験（I3-3）

`projects/orchestration-engine/tests/test_multi_supervisor.sh` を新しく置く。`test_lease_handoff.sh` と同じく、ps・tmux・kill を偽物（`tests/fixtures/fake-proc.sh`）にし、HOME と state の置き場をすべて一時ディレクトリにする。一時ディレクトリの git リポジトリをワークスペースにし、名前の無い統括 A と、名前 `beta` の統括 B を立て、次を順に通す。

1. A が `oe register root`、B が `oe register root --name beta` で席を取る。
2. A と B が、それぞれ `oe handoff prepare` で引き継ぎ文書を書く。
3. A と B が、それぞれ自分の判断ボードのデータと台帳に問いを1件ずつ足し（番号は `merge.py next-number` で振る）、`merge.py merge` で合わせて `build.py check` を通す。
4. B が交代する（prepare → start の dry-run → take → retire の下見と `--execute`。前任のペインは偽物）。A の PR と worktree は B の申告に `担当外` で書く（DJ-14 を入れるとき）。
5. `oe-vitals` を、A の席の宣言と B の席の宣言でそれぞれ回す。A の binding のプロセスを止めた場合も回す。
6. 負の場合: B の後継が B の引き継ぎ文書と A の席の宣言を渡して take する・B が A の席の宣言を渡して recover する・別のペインが `oe register root --name beta` を打つ・2つのペインが同時に `--name gamma` を打つ・`.oe/supervisors/delta/` だけが残った状態で `--name delta` を打つ。
7. 1人→2人→1人: B をやめる手順（問いの取り下げ・`board.closed.json`・lease を閉じる）を通し、合わせたページが A のデータだけと同じに戻り、A のカードの key と番号と台帳が1〜6 の前後で変わらない。

達成を見る数:

- M1: B の操作（1〜7）の前後で、A の文書（引き継ぎ文書・席の宣言・判断ボードのデータと台帳・見取り図のデータ）の sha256 が変わった数が 0。A の操作の前後の B の文書も同じく 0。
- M2: B の交代と負の場合の前後で、A の lease の `epoch` と `current_generation` と、A の席の宣言の現統括のペインが変わらない。
- M3: A と B のセッション名の要求が、`cockpit <リポジトリ名>` と `cockpit <リポジトリ名> beta` で、別の値である。B の交代のあとの要求が `cockpit <リポジトリ名> beta gen<N>` である。
- M4: 合わせたページの `build.py check` の誤りが 0 で、A のタブと B のタブにそれぞれ自分のカードだけがある。A のカードの key を B のデータに写すと E-C1 で止まる。
- M5: `oe-vitals` の2回が、それぞれ自分の統括の lease を選ぶ（出力の lease の行が A と B で違う）。A のプロセスを止めると、A の job は A の death を出し、B を選ばない。
- M6: 6 の負の場合がすべて exit 1 で止まり、lease・登記・席の宣言が増えも変わりもしない。同時の `--name gamma` は1つだけが通る。
- M7: 誤回収 0。A の台帳に B の key を `ledger.py collect --board <A のデータ>` で書こうとすると断られる。
- M8: 番号の重なり 0。3 と 7 を通して、`merge.py next-number` が返した番号に重なりが無い。

この試験も bash 5 と bash 3.2 の両方で回し、`=== Results:` の行を比べる。

ページを Artifact に出す部分（同じ URL への2つの会話からの出し直し・巻き戻りが起きないこと・URL の作り直しのあとの別の統括の出し直し）はこの試験に入らないので、I1-1 の (b) と I3-4 で確かめる。

### 実物の確かめ（I1-1・I3-4）

- I1-1（試していない点）: 下の「ステップ」の I1-1 に書く。
- I3-4: 検証用の tmux のウィンドウで、ワークスペースを一時ディレクトリの git リポジトリにして claude を2つ起こし（`exec claude …` の形にする。bash の子として起こすと前面のプロセスが bash になり、lease の本人確認が通らない・knowledge item `01M6XN85N408CMMERA12QR1C3F` の教訓）、`oe register root` と `oe register root --name beta` を打って、次のプロンプトでセッション名がそれぞれ付くことと、`oe tree` に root が `cockpit` と `cockpit beta` で出ることを見る。state の置き場は環境変数で一時ディレクトリにし、いまの統括の lease と登記には触らない。終わったら検証用のペインを閉じる。結果は episode に写す（業務のリポジトリの名前は書かない）。

## 移行の手順

- いまの統括（名前の無い統括）は、何も移さない。引き継ぎ文書・席の宣言・判断ボードのデータと台帳・見取り図は `.oe/` 直下のままで、交代の手順（`doc-flow-guardrail` の④と③の手順5）も判断ボードの出し直しも、いまのコマンドのまま続けられる。判断ボードの出し直しの前に `merge.py latest-url` と `merge.py merge` を通す1手が増えるが、データが1つなら合わせた結果は元と同じである。
- 同じリポジトリに2人目の統括を立てるとき:
  1. 2人目は `oe register root --name <名前>` で席を取る。
  2. 2人目は `.oe/supervisors/<名前>/` に席の宣言を作り、`現統括:` の行で自分のペインを指す。
  3. 2人目の判断ボードのデータと台帳を `.oe/supervisors/<名前>/` に作る。最初の出し直しの前に `merge.py latest-url` で共有の URL を引き、Artifact の道具で先に読んでから出し直す。
  4. owner の手元の launchd に、2人目の見張りの job を1本足す（`OE_BOARD_FILE` に2人目の席の宣言）。
  5. 2人目が子へ書く書面の「報告の宛先」に、「`oe tree` に root `cockpit <名前>` として出ることを確かめてから送る」と書く。
- 2人目をやめるときは、DJ-4 の手順（問いの取り下げ・`board.closed.json`・lease を閉じる・launchd の job を外す）を踏む。
- hub の sync で配られるのは engine と配るスキルだけで、`.oe/` の中身には触れない。

## ぶつかりうる箇所（範囲の外の2件）

- #677（交代の処分の表を `prepare` が先に作る）: この plan は、`oe-handoff` の既定の引き継ぎ文書（prepare・start・take・retire の冒頭）と、DJ-14 を入れるなら `retire` の処分の語の検査を触る。#677 は `prepare` の機械の節と処分の表の行、`retire` の食い違いの文を触る。処分の語の検査（`retire` の「未 push と worktree も見る」の段とその前の処分の読み取り）は両方が触りうる。#677 の `prepare` が表の行を先に作るなら、ほかの統括の PR と worktree の行の既定の処分（`担当外`）をどうするかも #677 の担当に申し送る。
- `take` が前任の退任の申告を確かめない件: この plan は take の冒頭（引き継ぎ文書の既定と、席の宣言と lease の対応の検査）・自己登記（`:864`）・交代のイベント（`:909`）を触る。退任の申告を確かめる直しは、lease を進める前（`:700` 前後）に入るはずで、この plan の差分とは行が離れる見込みである（推測）。同じ関数の中なので、後からマージする側が rebase で合わせる。

## `html-one-pager` のファイルを変えるか

推奨の形（DJ-9 で集める形・DJ-11 で新しい部品を足さない）では、`canonical/skills/html-one-pager/` のファイルは変えない。

owner が DJ-9 で「実行時に読む形」を選ぶか、DJ-11 で「見取り図を1枚に合わせ、全部の状態に列を足す」を選んだときは、次のファイルを変える見込みである（#686 との順番を統括が決める）。

- 実行時に読む形: `build.py`・`page.js`・`tabs.js`・`SKILL.md`・`tests/`・`examples/`
- 見取り図の列を足す形: `build.py`・`status.css`・`SKILL.md`・`tests/`・`examples/map-status.json`

`html-one-pager/SKILL.md:601`（「artifact に公開したページは1枚だけで、ほかのファイルを解決しない」）が Artifact の道具の説明と食い違う件は、この plan では直さず、episode の follow-up に残す。

## 受入

- A1: 名前のある統括が席を取ると、引き継ぎ文書・判断ボードのデータと台帳・見取り図・統括自身の問いのファイルの既定の置き場が `.oe/supervisors/<名前>/` になり、セッション名が `cockpit <リポジトリ名> <名前> gen<N>` になり、交代しても名前が引き継がれる（I1-2〜I1-5 のテスト・M3）。
- A2: 統括を2人立てる通しの試験で、M1〜M8 がすべて成り立つ（I3-3）。
- A3: 名前の無い統括は、いまと同じ置き場とセッション名と判断ボードで動き、engine の既存のテストが変更の前後で bash 5 と bash 3.2 の両方で同じ件数で通る（「確かめ方」の最初の小節）。
- A4: 判断ボードが、統括が2人以上なら統括ごとのタブで1枚になり、1人なら今と同じページになる（I3-1・M4）。2つの会話がほぼ同時に出し直しても、前の側の問いがページから消えない（I1-1 の (b)・I3-4）。
- A5: `oe-vitals` が、統括ごとの job で自分の統括の lease を選び、見張る統括が死んだとき別の統括を選ばない（M5）。
- A6: 同じ名前・予約された名前・閉じた名前のフォルダが残る名前では席を取れず、名前の無い2人目には警告が出る。席を書き換える verb は、別の統括の席の宣言を渡されると何も書かずに止まる（M6・I1-3〜I1-5 のテスト）。（実施の結果: take に別の統括の席の宣言だけを渡す形は止まらない。「ゲート3 のあとの変更」の H1 として owner が 2026-12-05 に受け入れ、この形は #710 で塞ぐ）
- A7: 移行の手順と、2人目を立てるとき・やめるときの手順が `doc-flow-guardrail` と `judgment-board-flow` にある。
- A8: `shellcheck` が新しい警告を出さない。

## ステップ

### P1: worktree・episode の枠・参照を読む・下調べの主張の確かめ・設計判断の洗い出し（完了・結果は episode の P1）

### P2: 設計SO（弱・Codex 1レーン）を plan の案に当て、採否を episode に書く（完了・`VERDICT: refuted`・指摘16件のうち14件を採り、2件を一部または採らず・結果は episode の P2）

### P3: plan を書き、draft PR に載せ、GATE 3 の問いを送って止まる（完了・PR #700）

### GATE 3: owner の plan 承認（通過・2026-12-04・1262647 の版・Q150〜Q156 すべて推奨どおり）

### I1-1: 試していない点を確かめる（コードは変えない）（完了・結果は episode の I1-1）

- (a) 統括が2人いても別々の root の lease になるか: 検証用の tmux のウィンドウで、ワークスペースを一時ディレクトリの git リポジトリにし、state の置き場（`OE_LEASE_DIR`・`OE_DELEGATE_STATE_DIR`・`OE_EVENT_DIR`・`OE_SESSION_TITLE_DIR`）を一時ディレクトリにして `exec claude` で2つ起こし、それぞれで今のコードの `oe register root` を打つ。lease の置き場に開いた統括の lease が2本でき、それぞれの binding が別のプロセスであることを見る。子が行う。
- (b) Artifact の道具の動き（試し用の private の artifact で行う）: 会話 X が出したページを、会話 Y が先に読んでから出し直せること。そのあと X が読み直さずに出し直すと、新しい版があるとして断られること（巻き戻りの防ぎ）。実行時に読む形を選んだときだけ、渡さなかった補助のファイルが前の版のまま残ることも見る。子は owner が答えるページを出さない決まりなので、統括に頼む確かめとして報告に書き、統括が行う。子のセッションで Artifact の道具が使えて統括が子に任せたときは、子が2つ目の会話を検証用のペインに起こして行う（試し用の artifact の削除は owner の確認を経る）。
- 結果で分かれるところ:
  - (a) で lease が1本しかできなかったら、統括ごとに lease を分ける作りが要るので、ここで止まって統括に照会する（plan の変更になる）。
  - (b) で別の会話から同じ URL に出し直せなかったら、1枚にまとめる形が成り立たないので、統括ごとに1枚の判断ボード（いまの決まり）にし、owner が見る入口として各ページへのリンクを並べた短いページを置く案に替える。owner の再承認を経る（plan の変更になる）。
  - (b) で、読み直さずに出し直したのに断られなかったら、DJ-9 の最後のとおり、出し直しをロックで囲む形に替える（承認した結果を守る検査を強める直しなので、plan の補正として申告する）。

### GATE I1-1: (a) と (b) の結果が episode にあり、どちらも設計のとおりだった（違えば上の分かれ方のとおり止まるか、補正を申告する）（通過・どちらも設計のとおり）

### I1-2: `lib/supervisor-dir.sh`（`oe_supervisor_dir`・`oe_supervisor_name_valid`・`oe_supervisor_name_of_board`）と、lease の `supervisor_name`（型・`validate-lease.sh`・`oe_lease_create`・`oe_lease_whoami`・`oe-lease create --root --name`・`.names.lock` の中の名前の確保）。テストを `test_lease.sh` と新しい `test_supervisor_dir.sh` に足す（1コミット）（完了・`23ecb88`）

### I1-3: `oe-register root --name`（DJ-3・DJ-4・DJ-8 の登記の label）と、セッション名の名前（DJ-7）。テストを `test_oe_register.sh`・`test_lease_writers.sh` に足す（1コミット）（完了・`4a4ea0c`。登記の側のテストは最初 `test_lease_writers.sh` だけに置いており、完了前の照合で見つかって 2026-12-05 に `test_oe_register.sh` へ移した・`41e0fee`）

### I1-4: `oe-handoff` の既定の引き継ぎ文書を1つの関数にする（DJ-6）・席の宣言と lease の対応の検査（DJ-16 の take と retire）・自己登記と交代のイベントの label（DJ-8）・take のセッション名の名前（DJ-7）・GATE 3 で入れると決まったら `担当外`（DJ-14）。テストを `test_handoff_*.sh`・`test_lease_handoff.sh` に足す（1〜2コミット）（完了・`4b68403`）

### I1-5: `oe-vitals` の workspace と名前での lease の選び方（DJ-12）・`oe recover` の対応の検査（DJ-16）と hint の名前・`oe tree --lease` の名前の表示（DJ-8・DJ-13）。テストを `test_oe_vitals.sh`・`test_oe_tree.sh`・`test_oe_recover.sh` に足す（1コミット）（完了・`5f0cf1f`。見張りと `oe tree --lease` のテストは最初 `test_lease_handoff.sh` と `test_lease_observe.sh` に置いており、完了前の照合で見つかって 2026-12-05 に `test_oe_vitals.sh` と `test_oe_tree.sh` へ移した・`41e0fee`）

### I1-6: `bin/README.md` と `canonical/hooks/README.md`（セッション名の形）を直す（1コミット）（完了・`4b5af38`）

### GATE I1: engine のテストがすべて、変更の前後で bash 5 と bash 3.2 の両方で同じ件数で通り（新しい場合を除く）、`shellcheck` が新しい警告を出さない。テストを足すときは、HOME を一時ディレクトリにしていないテストが新しい記録の置き場（`.names.lock` を含む）に書かないかを grep で確かめる（knowledge item `01M6XKTEME9VEC44CMD0NP9N7D` の教訓）（通過・episode の「I1-5・I1-6・GATE I1」）

### I3-1: `canonical/skills/judgment-board-flow/merge.py`（`merge`・`next-number`・`latest-url`。I1-1 の (b) で道具が断らなかったときは `lock`・`unlock` も）と `tests/test_merge.py`（データが1つなら元と同じ・2段のタブ・位置から作るタブの key・表の key の付け直し・key と番号の重なりで止まる・カウンタの確保・最新の URL・`board.closed.json` を読まない）（1コミット）（完了・`f2b74be`）

### I3-2: `judgment-board-flow/SKILL.md`（統括が複数いるときの節・データと台帳と問いのファイルの置き場・番号の振り方・回収・最新の URL・作り直し・交代・やめるとき・見取り図の `who`）と `doc-flow-guardrail/SKILL.md`（③の2人目の統括・④の置き場・DJ-14 を入れるなら④の2の `担当外`）（1コミット）（完了・`b6f5f5e`）

### I3-3: 通しの試験 `tests/test_multi_supervisor.sh`（M1〜M8・bash 5 と bash 3.2）（1コミット）（完了・`4c6da29`・take の補正は「ゲート3 のあとの変更」の H1）

### I3-4: 実物の確かめ（「確かめ方」の「実物の確かめ」）と、いまの統括の文書の写しでの確かめ（「統括が1人のときの使い方が変わらないこと」）。Artifact に出す部分は、統括に頼むか、I1-1 の (b) と同じ形で行う。結果を episode に写す（1コミット）（完了・episode の I3-4。URL の作り直しのあとの別の統括の出し直しは、完了前の照合で見つかって 2026-12-05 に確かめた・episode の「完了前の照合の未達を直した」）

### GATE I3: A1〜A8 がすべて満たされている（通過。ただし A6 の1つの形は満たしておらず、H1 として owner が 2026-12-05 に受け入れて #710 へ送った・episode の「GATE I3」）

### I4: 実装SO（弱・1レーン）・PR を ready にする・Copilot 1ラウンド（完了・実装SO の直しは `4da7bf5`・Copilot の直しは `76d5578`）

### GATE I4: 実装SO の採否が episode にあり、Copilot の未返信が0件である（通過・実装SO は7件をすべて直した・Copilot は6件をすべて直して返信した）

### I5: episode を閉じ（採用した knowledge item 7件への観測の書き戻しを含む）、報告して止まる（マージ・worktree の掃除・issue の close・sync はしない）（完了・episode の closure）

## GATE 3 の問い

1. 統括の名前を、lease の新しい項目 `supervisor_name` に入れ、`label` は `cockpit` のままにしてよいか（DJ-1）。
2. 判断ボードを1枚にする形を、出し直す統括が全員のデータを集める形（2段のタブ・`html-one-pager` は変えない・統括が1人でも出し直しの前に合わせる道具を通す）にしてよいか（DJ-9）。
3. `oe-vitals` を統括ごとに1本の job にしてよいか（DJ-12）。
4. 担当の統括を、判断ボードの統括ごとのタブ・見取り図の状況の `who`・`oe tree` の root の label・セッション名で見せ、新しい部品は足さないでよいか（DJ-11）。
5. PR を1つにしてよいか（DJ-15）。
6. 交代の照合がほかの統括の PR と worktree にも処分を求める件を、この issue に入れ、処分の語に `担当外` を足してよいか（DJ-14）。
7. この plan で実装に進むか。

## ゲート3 のあとの変更

### H1（変更・I3-3 の途中・2026-12-04・owner が 2026-12-05 に受け入れ）: take が、引き継ぎ文書の置き場と lease の名前も確かめる

- 何を変えたか: DJ-16 の検査（席の宣言の置き場と lease の名前の対応）に、take だけ、引き継ぎ文書の置き場の検査を足した。引き継ぎ文書が `.oe/supervisors/<名前>/` の中にあれば、引き継ぐ lease の名前がその名前であることを確かめ、違えば何も書かずに止まる。フォルダの外の引き継ぎ文書は、いまと同じく見ない。あわせて、M6 の負の場合「B の後継が A の席の宣言を渡して take する」を、「B の後継が、B の引き継ぎ文書と A の席の宣言を渡して take する」と書き直した。
- なぜ: 通しの試験を組むと、A の席の宣言と A の lease は互いに合っているので、席の宣言の検査だけでは、B の後継が A の席の宣言を渡す取り違えを止められなかった。B の引き継ぎ文書を一緒に渡している形なら、引き継ぎ文書の置き場で取り違えが分かる。
- 残ること: B の後継が A の席の宣言だけを渡し（`--handoff` なし）、A の引き継ぎ文書を既定として読む形は、この検査でも止まらない。take が前任の退任の申告を確かめないこと（範囲の外の別の件）と同じ根で、その件で塞ぐ。報告に書く。
- 提案する級: **変更**（統括の判定と owner の再承認を求める）。最初は補正として申告したが、級の決め方に照らし直すと変更に当たる。M6 の負の場合の文言を狭め、受入 A6（席を書き換える verb は、別の統括の席の宣言を渡されると止まる）のうち「take に A の席の宣言だけを渡す形」を満たせないまま、その形を範囲の外の件（take が前任の退任の申告を確かめない）へ送っている。これは要件と受入を弱め、範囲内の項目を範囲の外へ移す直しである。take に足した検査も、承認した文面（DJ-16 は席の宣言だけ）の外で振る舞いを変える。実行する前に照会する決まりを守らずに実装と commit を済ませた（`4c6da29`）。
- 8項目の確かめ: step 集合は変わっていない。各 step の要件は I3-3 の負の場合の1つが狭まった。ゲートは変わっていない。終端は変わっていない。受入は A6 の1つの形が満たされていない。設計判断の結論（owner が選んだ案）は変わっていない。範囲は、A6 の1つの形が範囲の外の件へ移った。追加は、take の引き継ぎ文書の置き場の検査が1つ。
- 戻し方（owner が認めない場合）: take の `_handoff_matches_lease` の呼び出し2か所と関数を外し、M6 の文言を元に戻す。その場合、M6 の元の負の場合は、範囲の外の件が入るまで満たせないことを受入の外に書く。
- 結果（2026-12-05）: 統括が変更と判定し、owner が判断ボードの問い「H1 を受け入れるか」に「受け入れて、残る形を別の件で塞ぐ」と答えた（推奨どおり）。残る形（take に別の統括の席の宣言だけを渡す）は #710（take が前任の退任の申告を確かめない件）で塞ぐ。照会する前に実装した順の逸脱は、統括が承認の記録に書いた。

### H2（変更・GATE I4 の Copilot の1ラウンド・2026-12-04・owner が 2026-12-05 に受け入れ）: 判断ボードの出し直しの順序と置き場、名前のある統括のワークスペースの照合

- 何を変えたか:
  - DJ-9 の出し直しの手順で、共有のページを Artifact の道具で読むのを、合わせる前に置いた（合わせたあとに読み直したら、合わせ直す）。
  - DJ-5 と DJ-9 で「全員で1つ」としていた合わせたデータ（`board-merged.json`）と、そこから作るページのファイルを、出し直す統括の置き場に書く形に替えた。全員で1つのものは、番号のカウンタと共有のページの URL（正本は全員の台帳）だけになった。
  - DJ-16 の対応の検査に、名前のある統括が絡むとき（席の宣言が統括ごとのフォルダにあるか、lease に名前がある）だけ、席の宣言のワークスペースと lease のワークスペースの照合を足した。名前の無い統括どうしは、いまと同じく照らさない。
  - 席の宣言のパスは、symlink をたどって実のパスに直してから名前を決める（実装SO の直しでは、文字の上で `..` を先に畳んでいた）。
  - `merge.py` は、`status` が `live` でないデータか `answers` を持つデータを合わせずに止める。番号のカウンタを初めて作るときは、出したページとデータの写しに残る番号も数え、`--at-least` で下限を渡せる。
- なぜ: Copilot の指摘6件による（episode の「GATE I4: Copilot の1ラウンド」）。読む順が合わせたあとでもよい形だと、道具の断りが効かずに巻き戻る。合わせたデータを全員で1つの置き場に書くと、2人がほぼ同時に合わせたときに取り違える。名前だけでは別のワークスペースの同じ名前の統括の席の宣言を通す。
- 提案する級: **変更の候補**（統括の判定を求める）。承認した結果（2つの会話がほぼ同時に出し直しても前の側の問いが消えない・席を書き換える verb が別の統括の席の宣言を取り違えない）を守る直しで、要件・受入・ゲート・終端は弱めていない。ただし、承認した文面（DJ-5 と DJ-9 の「合わせたデータは全員で1つ」）を替え、承認した文面に無い振る舞い（名前のある統括のワークスペースの照合・回答済みのデータを止める検査・カウンタの初期化と `--at-least`）を足している。級の決め方の「迷ったら重い側」に従い、変更の候補として申告する。名前の無い統括の動きは変えていない（既存のテストが同じ件数で通る）。
- 8項目の確かめ: step 集合・各 step の要件・ゲート・終端・受入は変わっていない。設計判断の結論（owner が選んだ案）は変わっていない。範囲は変わっていない。追加は、上の4つの振る舞い。
- 戻し方（owner が認めない場合）: `76d5578` の各直しは独立しているので、項目ごとに戻せる。戻すと Copilot の指摘のそれぞれの欠陥が残る。
- 結果（2026-12-05）: 統括が変更と判定し、owner が判断ボードの問い「H2 を受け入れるか」に「受け入れる」と答えた（推奨どおり）。
