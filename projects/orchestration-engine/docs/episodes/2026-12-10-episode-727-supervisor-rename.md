---
id: "01M9E05CKVTRHJ6Y34ZY7PEDFF"
title: "#727 役割の決まった統括に名前を必ず付け、いまいる統括に後から名前を付けられるようにする"
date: 2026-12-10
type: episode
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/727"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/727#issuecomment-7561054363"
    reason: "着手時の認識合わせの確定版（深掘りなし）。この単位はこれを前提にする"
  - type: reference
    ref: "projects/orchestration-engine/docs/plans/2026-12-10-plan-727-supervisor-rename.md"
    reason: "この単位の plan"
  - type: design_context
    ref: "projects/orchestration-engine/docs/decisions/2026-12-04-decision-671-multi-supervisor.md"
    reason: "この単位が改める decision（決定1 の「名前の付け替えはしない」と、決定4 の名前の要らない範囲）"
promotion:
  - subject: "統括の名前の付け替えを許し、lease の書き換えを境に、境の前は戻し、境のあとは進める（decision-671 の決定1 を改める）"
    verdict: required
    ref: "本文: GATE 3 の答え（2026-12-10）"
  - subject: "複数のファイルと lease をまたぐ操作の途中の記録は、名前に依らない鍵で、最初の書き込みより先に置く"
    verdict: required
    ref: "本文: P2: ゼロベースの代替探索（2026-12-10）"
  - subject: "既存の関数を新しい判定に使い回す前に、何の判定のために作られたかを読む"
    verdict: not-required
    ref: "本文: P2: 設計SO の1回目（2026-12-10）"
  - subject: "検査を重ねて見つけるより、書き手を重ならせない（ロック）"
    verdict: required
    ref: "本文: P2: 設計SO の2回目（2026-12-10）"
  - subject: "ロックを足すときは、持つ時間・落ちたときの扱い・逆向きに止まる形を、既存のロックと並べて見る"
    verdict: required
    ref:
      - "本文: P2: 設計SO の3回目（2026-12-10）"
      - "本文: P2: 設計SO の5回目と、ここで止める判断（2026-12-10）"
      - "本文: GATE 3 の条件: 設計SO の6回目（2026-12-10）"
      - "本文: I3: 実装SO の3回目（2026-12-11）"
  - subject: "新しい仕組みを足す前に、同じ目的の既存の作りを grep する"
    verdict: not-required
    ref: "本文: P2: 設計SO の4回目（2026-12-10）"
  - subject: "設計SO を回すあいだも、版を上げるたびに plan を commit する"
    verdict: not-required
    ref: "本文: GATE 3 の答え（2026-12-10）"
  - subject: "隔離の包みの基準の回で落ちたものを、包みが原因のものと元からあるものに分けてから比べる"
    verdict: not-required
    ref: "本文: GATE I1-0: 隔離の包みと、変更の前の試験（2026-12-10）"
  - subject: "bash 3.2 は bash -c の最後のコマンドを exec しないので、子を殺す試験は exec を明示する"
    verdict: not-required
    ref: "本文: I1-1: lib の部品（2026-12-10）"
  - subject: "macOS で fd が指すファイルを比べるには stat を使い、ほかのプロセスの形を試験で作るときは fd を受け継がせない"
    verdict: not-required
    ref: "本文: I1-3: 付け替えの途中と閉じた置き場に気付く処理（2026-12-10）"
  - subject: "exec に付けたリダイレクトはシェルに残り、$(...) の中の wait は親のジョブを待てない（試験を組むときの bash と macOS の振る舞い）"
    verdict: not-required
    ref: "本文: I1-4: 付け替えの verb（2026-12-10）"
  - subject: "oe-lease close は、記録が無いときに記録の横のロックを試さず、シェルが落ちた直後の競り合いは手当てしない"
    verdict: required
    ref:
      - "本文: I3: 実装SO の3回目（2026-12-11）"
      - "本文: I3: 実装SO の4回目（2026-12-11）"
  - subject: "作業層の .oe を symlink にした形は、名前のある統括では使えないままにする"
    verdict: required
    ref: "本文: I3: 実装SO の3回目（2026-12-11）"
  - subject: "指摘を採らないと決めるときは、例が止まったことでなく、止まった仕組みが種類全体を覆うことで決める"
    verdict: required
    ref: "本文: I3: 実装SO の4回目（2026-12-11）"
  - subject: "同じ決まりを2か所に書いたら、両方に同じ入力の全部の種類を与えて比べる"
    verdict: required
    ref: "本文: I3: Copilot のレビュー（2026-12-11）"
tags: [orchestration, supervisor, multi-supervisor, lease, judgment-board]
---

# #727 役割の決まった統括に名前を必ず付け、いまいる統括に後から名前を付けられるようにする

**この episode は着手時（2026-12-10）に枠を作り、作業しながら追記している。** 後追いで再構成した節があれば、その節の冒頭に `reconstructed` と書く。

## なぜこの作業が始まったか

同じリポジトリに統括を複数立てられるようになり（#671）、hub には名前の無い統括と、名前のある統括（`artifact-viewer`）の2人がいる。owner は 2026-12-07 に「役割の決まった統括には名前を必ず付けたい。『名前なし』と呼ぶのは分かりにくい」と言った。いまの engine は、名前を最初に席を取るときにしか受け付けず、付け替えを断る。この委譲は plan-first で、終端は P3（plan を draft PR に載せ、問いを統括へ送って止まる）である。

## P1: 着手（2026-12-10）

- worktree を最新の `origin/master`（`37c8f5a`）から作った。ブランチは `feature/#727_supervisor_rename` である。
- 確定版のファイルと行の参照は 12-09 のものなので、`37c8f5a` で引き直した。

### P1: いまの master で確かめたこと（2026-12-10）

名前を付け替えない作りの箇所:

- `oe register root` は、自分の lease があって渡された名前と違えば、書き換えずに exit 1 で止まる（`bin/oe-register:121`）。`oe-lease create --root` も、自分のプロセスを binding に持つ lease の名前が違えば exit 11 で止まる（`bin/oe-lease:106`）。
- lease の `supervisor_name` を書き換える関数は無い。名前を書くのは `oe_lease_create` だけである（`lib/lease.sh:162`）。
- 名前の予約は、`.oe/supervisors/<名前>/` があるかで決まる（`oe_lease_name_check`・`lib/lease.sh:643`）。lease を作るより先にフォルダを作ると、自分で自分の名前を断る。

名前が変わると値が変わるもの:

- セッション名の要求の ID は `<lease_id>:<generation>` である（take は `bin/oe-handoff:1190`、root は `bin/oe-register` の `session_title_root_best_effort`）。hook は ID が前に付けたものと違うときだけ名前を付け直す（`canonical/hooks/scripts/session-name.sh:100`〜`:102`）。同じ generation のまま名前を変えると ID が変わらないので、hook は名前を付け直さない。hook は ID を文字列として比べるだけで、中身を読まない（ID を読むのは `lib/session-title.sh` と hook とテストだけ）。
- 判断ボードのタブの key は名前から作り、名前の無い統括は `s0`、`engine` なら `sengine` になる（`canonical/skills/judgment-board-flow/merge.py:166`〜`:174`）。カードの key は名前から作らない。名前の無い統括の issue の無い問いは `cockpit_`、名前のある統括は `sup_<名前>_` で始める決まりなので、付け替えたあとに足すカードだけ前置きが変わる（`judgment-board-flow` の4節）。
- 見張りの全員を見る走査は、知らせの重なりを lease_id と generation で見分け（`bin/oe-vitals:467`・`:492`）、名前は表示にだけ使う（`bin/oe-vitals:398`）。

置き場:

- 統括の席の宣言のファイル名は engine が決めない。hub の名前の無い統括は `.oe/START-HERE-cockpit-succession.md`、`artifact-viewer` は `.oe/supervisors/artifact-viewer/START-HERE-artifact-viewer-succession.md` を使っている。付け替えの verb は、席の宣言のパスを引数で受け取る必要がある。
- `.oe/` 直下には926のファイルがあり、名前の無い統括の決まった置き場のファイル（`handoff.md`・`board.json`・`board-ledger.jsonl`・`board-merged.json`・`question-cockpit-*.json`・`map-*`・`page-map-*`・`page-board*`）のほかに、それぞれの写し（`*.bak-*`）が多い。読むだけで確かめた。
- `artifact-viewer` のフォルダには、13節の表に無いファイル（子への書面 `brief-<issue>*.md`・承認の記録 `decision-<issue>-gate3.md`・下書き・引き継ぎ文書の写し）がある。13節は子への書面と承認の記録を `.oe/` 直下の共有に置くと決めている。

lease の記録（読むだけ・書き換えていない）:

- 開いている統括の lease は、hub に2件（名前の無いもの1件と `artifact-viewer`）、ほかのリポジトリに5件ある。ほかのリポジトリの5件のうち、名前の無いものが3件、label が `cockpit` でない名前の無いものが1件、名前のあるものが1件である。名前のある1件は、同じリポジトリの名前の無い統括と並んでいる。確定版の「名前の無い統括が4人」は、label が `cockpit` でない1件を入れた数である。
- 統括の lease に名前を必須にすると、ほかのリポジトリの名前の無い4件に効く。ただし、交代（take）と復帰（recover）は同じ lease を進めるか張り替えるだけで、lease を新しく作らない。止まるのは、新しく lease を作る入口だけである。

試験の隔離（knowledge item `01M6XKTEME9VEC44CMD0NP9N7D` の教訓）:

- `oe-register` を呼ぶ試験14本のうち、HOME を一時ディレクトリにしていないのは8本（`test_event_bus.sh`・`test_handoff_start.sh`・`test_handoff_retire.sh`・`test_home_unset.sh`・`test_handoff_prepare.sh`・`test_oe_delegate.sh`・`test_oe_ident.sh`・`test_oe_kick.sh`）である。どれも `OE_LEASE_DIR` は一時ディレクトリに向けているが、セッション名の要求の置き場（`OE_SESSION_TITLE_DIR`）は HOME から決まる。付け替えの verb はセッション名の要求を書くので、新しい試験は HOME と `OE_SESSION_TITLE_DIR` の両方を一時ディレクトリにする。

## P2: plan の初版（2026-12-10）

- plan の初版を `projects/orchestration-engine/docs/plans/2026-12-10-plan-727-supervisor-rename.md` に書いた。構成は plan-710 に合わせた。owner に聞く設計判断は、名前を必須にする範囲（DJ-1）・verb の形（DJ-2）・動かす順序と戻し方（DJ-3）・交代の途中の扱い（DJ-4）・古い名前の予約（DJ-5）の5つと、確定版の［別モデル］で採らなかった2件を扱うか、の6つである。
- 書きながら、古い席の宣言のパスを渡したときの止まり方を、コードで引き直した。初版は「recover・take・retire は何も書かずに止まる」と書いていたが、recover は binding を張り替えてから席の宣言の検査に入る（`bin/oe-recover:367` の張り替えのあとに `:438` の検査）。recover は席の宣言を書き換えずに「済んでいない工程」として出すだけで、止まるのではない。take と retire は lease を動かす前に止まる（`bin/oe-handoff:1032`・`:1099`・`:1364`）。`OE_BOARD_FILE` に古いパスを入れた見張りの1人の走査は、統括を決められずに exit 0 で終わる（`bin/oe-vitals:736`）。plan の DJ-10 と受入の A8 をこの形に直した。

## P2: ゼロベースの代替探索（2026-12-10）

plan の初版を Codex（gpt-6.2-sol）と Claude（opus 5.5）に渡し、推奨が評価の軸で成り立つかと、初期の案と違う案を出させた（出力は main checkout の gitignore された作業の置き場 `tmp/727-supervisor-rename/so-explore-1/`・2レーンとも返った）。採否の一覧は plan の「ゼロベースの代替探索の採否」節にある。ここには、plan を変えた理由のうち、表に入らないものを書く。

- 初版は、名前を求める判定を入口（`oe register root`・`oe-lease create --root`・`oe-lease adopt`）に並べていた。2レーンとも、`oe-lease create --kind supervisor` が `--root` 無しで統括の lease を作ることを挙げた（`bin/oe-lease:74`）。P1 で入口を数えたとき、`--root` のフラグの経路だけを見て、`--kind` の値の経路を見ていなかった。判定を `oe_lease_create` の1か所に移した。
- 初版は、付け替えの記録を新しい名前のフォルダに置いていた。2レーンが別々の筋書きで同じ欠けを挙げた。Codex は `mkdir` の直後に落ちた形、Claude は別の名前で打ち直した形である。記録を、新しい名前に依らない `.oe/supervisors/.rename-<lease_id>.json` に移し、フォルダより先に書くことにした。置き場を lease の記録の隣でなくワークスペースにしたのは、`merge.py` が lease を読まないので、ワークスペースに無いと合わせ直しが途中の付け替えに気付けないためである。
- 初版は、落ちたあとの道を「次に `oe register rename` を打つ」だけにしていた。Claude は、落ちたあとに実際に打つのは `oe recover` で、recover は席の宣言を読めないと「権限を確かめる」とだけ出し、そのあとの prepare は引き継ぎ文書のひな形を作り直すことを挙げた（`bin/oe-recover:433`〜`:437`・`bin/oe-handoff:535`）。付け替えの記録を recover・prepare・start・take・retire・`oe register root`・`merge.py` が見るようにした。これで I1-3 の変更する verb が増えた。
- 採らなかった案のうち、置き場を lease に結び付ける案（Codex）と、表示の名前だけを足す案（Claude）は、付け替えで途中の状態ができないという点で初版より強い。採らなかったのは、確定版が「統括ごとのファイルを動かす」と決めていて、decision-671 の決定4 の置き場の決まりを同じ変更で書き換えることになるためである。GATE 3 の問い3 に「ほかの案」として載せる。
- 付け替えを計画的な交代に載せる案（Claude）は、セッション名の要求の ID の形を変えずに済む（generation が進むので）。採らなかったのは、付け替えの失敗が交代そのものを止めるためである。GATE 3 の問い2 に「ほかの案」として載せる。

昇格の印: 複数のファイルと lease をまたいで動かす操作の途中の記録は、変える先の名前に依らない鍵（lease_id）で引ける場所に、最初の書き込みより先に置き、その記録を読む側（復帰・交代・合わせ直し）を数えてから順序を決める

## P2: 設計SO の1回目（2026-12-10）

3レーン（Codex・Claude・Cursor）に plan の2版目を渡した（出力は `tmp/727-supervisor-rename/so-design-1/`）。3レーンとも「直してからなら はい」だった。採否の一覧は plan の「設計SO の記録」節にある。ここには、表に入らない判断の理由を書く。

- 3レーンが同じ must を挙げた。付け替えの中から `oe-register root` を呼ぶ形は、同じ plan で足した「付け替えの記録があれば `oe register root` は止まる」に自分で当たる。代替探索で「`--force` で呼べば登記が読めないときも書ける」と直したときに、同じ版で足した止まる決まりと突き合わせていなかった。1つの版の中で足した決まりどうしを照らさないまま、レビューに出した。
- 順序を組み直した。3レーンが別々の言い方で「作業用のフォルダでそろえてから一度に移す」を出した（Codex は書き手を止めてから、Claude は空の予約に被せる、Cursor は1回で反映する）。初版の順序は「元のファイルの名前を先に変える」だったので、戻すときに元を復元する書き込みが要り、戻す先に別のファイルができる形まで手当てが要った。元のファイルを境のあとまで触らない順にすると、境の前の戻し方は「この回が作ったものを消す」だけになり、手当ての多くが要らなくなった。
- Codex の「書き手を止める保守の状態を先に取る」は採らなかった。確実だが、統括が手で書くファイルを含むすべての書き手に状態を読ませることになる。代わりに、写したあとと閉じる前に元と写しを `cmp` し直し、書き換わっていれば境の前は戻し、境のあとは両方を残して止まる側に倒した。見つけるだけで防がないので、境のあとの書き込みは人が両方を見て決めることになる。
- 名前が要るかの判定を、`.oe/supervisors/` があるかから、「名前のある統括が生きているか、名前の無い置き場を付け替えで閉じたか」に替えた（Claude の代替案 1-β）。名前のある統括の古い key はフォルダの予約で守られているので、判定に要るのは名前の無い置き場の古い key を守ることだけだった。初版はいまの関数（`oe_lease_named_in_workspace`）を使い回したので、その関数が別の目的（引き継ぎ文書の既定を決める）で作られたことを見落としていた。
- Claude の must の2件目（境のあとを進めると、完了の条件2の文面と合わない）は、plan では決めずに owner に聞く。境のあとに戻すには逆の付け替えが要り、その書き込みも失敗しうるので、推奨は「進める」である。

昇格の印: 既存の関数を新しい判定に使い回すときは、その関数が何の判定のために作られたかを読んでから使う。名前が同じ意味に見えても、守るものが違えば判定の中身が違う

## P2: 設計SO の2回目（2026-12-10）

3版目を3レーンに渡した（`tmp/727-supervisor-rename/so-design-2/`）。3レーンとも「直してからなら はい」で、1回目の must の多くは解消と判定された。採否の一覧は plan の「設計SO の記録」節の「2回目」にある。表に入らない判断の理由を書く。

- 3レーンが同じ形を別々に挙げた。境のあとに元と写しが食い違うと、3版目は「両方を残して止まる」だけで、どう収束させるかが無かった。しかも止まったあとは閉じた印が置かれるので、同じワークスペースの全員の合わせ直しが閉じた置き場の検査で止まり続ける。3版目は「見つけたら止まる」で安全側に倒したつもりだったが、止まったあとに何を打てば先へ進めるかを書いていなかった。写しのハッシュを記録に書き、変わったほうへそろえる形にした。両方が変わった形だけが人の手に残る。
- `ledger.py` がロックを取らずに `open(path, "a")` で追記することを、3版目を書く前に読んでいなかった（`ledger.py:351` の「台帳を黙って作る」だけを読んでいた）。開いたファイルへの追記は名前を変えたあとも同じ inode に入るので、`cmp` を何回当てても、閉じたあとの追記は閉じた側に残る。見つける仕組みを重ねるより、書き手を重ならせない（ロック）ほうが短かった。
- `merge.py` の「読む前と読んだあとの2回確かめる」も同じ理由で捨てた。2回の検査のあいだに付け替えが全部終わると、どちらにもかからない。1回目のレビューの指摘に「検査を足す」で答えたが、指摘の筋書きの外側（付け替えが終わりきる形）を当てていなかった。
- 退任の申告の置き場の検査について、3版目に「take ではすでに断られている」と書いたが、`_handoff_matches_lease` はフォルダの外の文書を見ない（`bin/oe-handoff:157`〜`:165`）。行を開かずに、関数の名前から振る舞いを推して書いていた。
- `sandbox-exec` を P2 で試し、一時ディレクトリへの書き込みが `Operation not permitted` で断られることを確かめた。3版目は「使えなければ包みの事前の検査で代える」としていたが、事前の検査は環境変数で決まる置き場しか縛れないので、代えにならない。必須にし、使えなければ止まって問いを送る形にした。

昇格の印: 指摘に「検査を足す」で答えるときは、その検査を2回目に通るまでのあいだに相手の操作が全部終わる形を当てる。見つける仕組みを重ねるより、書き手を重ならせない（ロック）ほうが短いことがある

## P2: 設計SO の3回目（2026-12-10）

4版目を3レーンに渡した（`tmp/727-supervisor-rename/so-design-3/`）。Codex が「直してからなら はい」（must 7件）、Claude が「直してからなら はい」（2回目の must はすべて解消・should 10件）、Cursor が「はい」だった。採否は plan の「設計SO の記録」節の「3回目」にある。

- 2回目で足したロックを、`merge.py` の番号のロックと同じ mkdir と pid の作り方にしたことが、Codex と Claude の指摘の中心になった。pid を書く前に落ちると10分外れず、落ちた付け替えのロックを打ち直しが外す処理が、引き取ったばかりの他人のロックを消しうる。2レーンが別々に `flock` を代替案に挙げた。既存の作り方に合わせたことが、そのまま欠けを持ち込んでいた（既存の作り方は、短く持つ番号のロック向けである）。
- `flock` に替える前に、この環境で試した。bash が fd を開いたまま `python3` に `flock` を取らせると、`python3` が終わってもロックは残り、bash を kill すると外れた。ただし、bash の子（`sleep`）が fd を受け継いでいると、bash を kill してもロックは残った。子に fd を渡さない決まりを plan に書き、試験に入れた。試さずに書いていれば、この形は実装まで見えなかった。
- 記録の横のロックを `flock` にしたので、付け替えが走っているかを pid と開始時刻で見る必要が無くなった。2回目の指摘で足した「`unknown` は止まる」の決まりも要らなくなった。ロックが取れるかを見れば足りる。
- `.oe/.renamed-to` が `.oe/` 直下全体を閉じる形を、Claude が既存の試験（`.oe/ws48.md`）から指摘した。閉じた印に閉じたファイルの名前を書き、閉じるのはその名前だけにした。
- Claude は問い2（verb の形）と問い5（古い名前）を問い7 にまとめてよいとしたが、brief が owner の判断として挙げた項目なので、別々に聞くことにした。

昇格の印: 新しく足すロックを既存のロックの作り方に合わせるときは、既存のロックを持つ時間と、新しいロックを持つ時間と落ちたときの扱いが同じかを比べる。短く持つ前提の作り方を、長く持つロックや落ちたあとに引き継ぐロックに写さない

## P2: 設計SO の4回目（2026-12-10）

5版目を3レーンに渡した（`tmp/727-supervisor-rename/so-design-4/`）。3レーンとも「直してからなら はい」だった。Claude と Cursor は3回目の must をすべて解消と判定した。採否は plan の「設計SO の記録」節の「4回目」にある。

- Claude と Cursor が、engine の `lib/launchd-job.sh` がすでに `lockf(1)` の fd の形で同じ目的のロックを取っていることを挙げた（#726 の実装SO で mkdir のロックから置き換えた経緯つき）。3回目で `flock` を採ったとき、engine の中に同じ目的の既存の作りがあるかを grep していなかった。新しい依存（bash の verb の `python3`）を持ち込む前に、既存の作りを探すべきだった。lockf の fd の形と `python3` の `fcntl.flock` が互いに排他になることと、持ち主を kill すると外れることを、この環境で確かめてから採った。
- Codex が、bash だけが殺されたとき、状態を書き換えている子が書き終える前にロックが外れる形を挙げた。3回目で足した「子に fd を渡さない」は、親が死んだあとロックが残り続ける形だけを見ていて、逆向き（外れるのが早すぎる）を見ていなかった。決まりを「書き換える短い子には渡す」「長く生きる子は作らない」に分けた。
- 判断ボードの書き込みのロックを、写す前（2）から持つことにした。3回目までは「写すあいだはロックを持たず、あとで比べて見つける」形だったが、ロックを取る書き手まで比べて見つける側に回していた。ロックを早く取れば、見つける仕組みに残るのは手で書く形だけになる。

昇格の印: 新しい仕組み（ロック・記録の形など）を足す前に、同じリポジトリに同じ目的の既存の作りが無いかを grep する。設計SO が「既存の型があるのに」と指摘する形は、探せば先に見つかる

## P2: 設計SO の5回目と、ここで止める判断（2026-12-10）

6版目を3レーンに渡した（`tmp/727-supervisor-rename/so-design-5/`）。Claude は「はい」、Codex と Cursor は「直してからなら はい」だった。採否は plan の「設計SO の記録」節の「5回目」にある。

- 4回目で「書き換える短い子には fd を渡す」と決めたとき、新しく足す2つのロックだけを見ていて、6 の `mv` が同時に既存の lease のロック（mkdir と pid）の中にいることを見ていなかった。親の bash が落ちると、既存のロックは pid で引き取られ、`mv` だけが残る（Codex）。既存のロックを作り直さず、lease を書く lib の関数が付け替えの記録の横のロックを試す形で、付け替えが作る形だけを止めた。lease の書き込みどうしの同じ形はこの issue の前からあるので、手当てしない経路に書いた。
- 判断ボードの書き込みのロックを、ロックのファイルでなく `.oe/` のフォルダそのものに掛けた（Claude の代替案）。ファイルに掛けるロックは、置き換えで書く道具にパスを渡されると別のファイルにすり替わる。4回目はそれを `merge.py` の `--out` だけで塞いだが、同じ形の書き手はほかにもあった。フォルダは置き換えで差し替えられないので、書き手を1つずつ塞ぐ必要が無くなった。bash 3.2 の lockf と `python3` のあいだで、フォルダに掛けても排他になることをこの環境で確かめてから採った。
- 大文字と小文字を区別しない作業層では、別の綴りのパスが同じファイルを指す（Codex がこの worktree で確かめた）。4回目に「実体のパスに直す」と書いたが、`realpath` は渡した綴りを残すので、文字列で比べると外れる。置き場の判定を samefile にした。knowledge item `01M9BVM67E2MP4QTGB86B7T75C`（在るうちに `-ef` で比べる）が、ここでも当たった。

止める判断: 設計SO を5回で止め、5回目の指摘で直した7版目は SO で確かめ直さずに GATE 3 へ出す。止める条件は、3レーンとも骨組みを変える必要が無いと言い、指摘が落ちる時点とロックの持ち方の細部に移ったことである。Codex は毎回 must を出しているので、「must が0件になるまで回す」を条件にすると止まらない見込みが高い。残る確かめは、7版目の決まりをコードと試験に当てる実装SO（強・2レーン・4回で止める）に回す。この判断は plan の「設計SO を5回で止める理由」と GATE 3 の問い8に書き、owner がもう1回を求められるようにした。

昇格の印: 新しいロックの持ち方を決めるときは、そのとき同時に持っている既存のロックの持ち方（落ちたときに外れるか・引き取られるか）も並べて見る。新しいロックだけを見ると、既存のロックの側から同じ形が戻ってくる

## GATE 3 の答え（2026-12-10）

owner は7版目（commit `e093b45`）を条件つきで承認した。8件とも推奨のとおりで、条件は「GATE I1-0 に入る前に、6版目から7版目への差分だけを設計SO（3レーン）でもう1回確かめる」である。答えと条件は plan の「ゲート3 のあとの変更」節に書いた。

- P3 で「設計SO を5回で止め、7版目は確かめ直していない」と問い8に書いた。owner はそれを読んで、残る確かめを実装SO に回すのではなく、実装の前に差分だけ当てる形を選んだ。止めた判断を問いに書いて出したことで、owner が確かめる場所を選べた。
- 6版目は commit していなかったので、差分を作るために、7版目に入れた直しを逆にたどって6版目を作り直した。5回目のレビューが挙げた行番号（182・222・331・337・348・494 行）と、作り直した6版目の行の中身が合うことを確かめてから使った。版ごとに commit していれば、この作り直しは要らなかった。

昇格の印: 設計SO を回すあいだも、版を上げるたびに plan を commit しておく。あとから「この版からの差分だけ」を確かめる求めが来たとき、差分を作り直さずに済む

## GATE 3 の条件: 設計SO の6回目（2026-12-10）

6版目から7版目への差分だけを3レーンに渡した（`tmp/727-supervisor-rename/so-design-6/`）。Cursor は「はい」、Claude と Codex は「直してからなら はい」で、must が出た。どれも補正として直し、8版目にした。採否と級は plan の「設計SO の記録」節の「6回目」と「ゲート3 のあとの変更」節にある。

- 5回目に「付け替えが被害を受ける側」を見ていなかった。5回目は「付け替えの `mv` が残る形」を直したが、逆向きの「ほかの書き手の `mv` が残り、付け替えのあとに届く形」を Codex が挙げた。同じ部品（mkdir のロック・子の `mv`）の上で、加害側と被害側の両方を並べて見るべきだった。
- Codex はこれを変更の級とし、統括の lease のすべての書き手を排他に入れる直し方を出した。Claude の代替案（次にロックを取った書き手が一時ファイルを消す）を付け替えの 6 だけに当てれば、ほかの書き手を変えずに同じ形を止められる。直し方を選ぶと級が変わるので、級の判断を統括に申告した。
- 7版目で足した「lib の関数が記録の横のロックを試す」は、ロックを持っている verb（close）が自分に阻まれる形を生んでいた（Claude と Codex）。足した仕組みが、すでに足していた別の仕組み（verb がロックを持ち続ける）と同じプロセスの中で重なる形を、足すときに見ていなかった。
- Claude の案のうち、`/dev/fd/<N>` に `-ef` を当てる形はこの環境で偽になった。同じ fd で `lockf` を打ち直すと成功する形を確かめてから採った。

昇格の印: 新しい排他を足すときは、同じプロセスがすでに持っているロックと、同じ部品の上で逆向きに起きる形（自分が加害側でなく被害側になる形）を並べて見る

## GATE I1-0: 隔離の包みと、変更の前の試験（2026-12-10）

試験を回す包みを作り、変更の前のコード（8版目の commit `c8a2e71` を、作業中の worktree とは別の場所に取り出したもの）で、bash 5 と bash 3.2 の両方の基準の回を取った。包みのスクリプトは作業用のファイルで commit しないので、決まりをここに書く。

- 包みは、試験ごとに `env -i` で環境を空にし、HOME・TMPDIR・PATH・LANG と `OE_LAUNCHCTL`（engine の試験用の偽物）だけを渡す。HOME と TMPDIR は試験ごとの一時ディレクトリである。`OE_LEASE_ID` などの席の変数は親から受け継がない。
- 状態の置き場（lease・登記・セッション名の要求・イベント・拍動・pane の記録・cockpit の表示の状態）は、HOME から決まる既定に任せる。走らせる前に、lib を読み込んだときに決まる置き場がすべて一時ディレクトリの中にあることを確かめ、外れていれば走らせない。
- 1回目の基準の回では置き場を明示して渡し、4本（HOME の無い形を確かめる試験・lease の書き手の試験・統括が2人の試験・席の受け渡しの試験）が落ちた。これらは既定の決まり方そのものを確かめるか、自分で置き場を決める試験で、明示して渡すと前提が変わる。既定に任せて事前に確かめる形に直し、4本が通ることを確かめた。
- 試験は `sandbox-exec` の中で回し、本物の `~/.claude/state`・`~/Library/LaunchAgents`・本体のリポジトリの `.oe/` への書き込みを拒む。拒めることは、同じ形の規則を一時ディレクトリに当て、書き込みが `Operation not permitted` で断られることで毎回確かめる。本物の置き場で確かめないのは、無いフォルダへの書き込みが sandbox より先に「無い」で失敗し、確かめにならないためである。
- PATH の先頭に、その回の bash・engine の偽の launchctl・偽の tmux（呼ばれた引数を記録して 1 を返す）を置く。回す試験は `projects/orchestration-engine/tests/` 直下の `test_*.sh` の61本と、判断ボードのスキルの試験の2本である。`tests/e2e_real_agent/` は回さない。
- 本物の状態の写しは、`~/.claude/state` の lease・登記・セッション名の要求と、見張りの launchd の job の定義と、本体のリポジトリの `.oe/` 直下と `.oe/supervisors/` の下のファイルの中身のハッシュである。常駐が書くもの（拍動・hook が書く `session-branch` と pane の記録・イベントのファイル・cockpit の表示の状態・見張りの記録）と `.oe/tmp` は外した。

基準の回の結果は、bash 5 が63本のうち60本、bash 3.2 が63本のうち59本が通った。落ちたものは次のとおりで、試験の件数の比べ方はこの失敗を変更の後でも同じに残すことにする。

- `test_launchd_job.sh` の10件（両方）: sandbox の中では setuid のプログラムを起こせず、試験が直に呼ぶ `/bin/ps` が `Operation not permitted` で断られる。包みが原因である。
- `test_handoff_take.sh` の1件「launchctl を呼ばない」（両方）: 引き継ぎの状態を出す処理（`lib/handoff-state.sh` の見張りの一覧）が PATH の `launchctl list` を呼ぶ。普段は本物の `/bin/launchctl` の読むだけの呼び出しになるが、包みは PATH に記録する偽物を置くので、試験が空のはずと見る記録に `list` が残る。包みが原因である。`test_oe_entry_identity.sh` の1件は、この試験を入口越しに回したものなので、原因が同じである。
- `test_oe_recover.sh` の1件（bash 3.2 だけ・3回回して3回とも同じ）: codex の子の resume の1行を `printf %q` で作っている。bash 3.2 の `printf %q` は ASCII でない文字を含む文字列をいつも `$'…'` の形で囲むので、行が `-c $'developer_instructions=` になり、試験が探す `-c developer_instructions=` が無い。包みとは関係なく、いまの master の bash 3.2 で起きる。#727 の範囲の外なので直さず、報告で別の作業の候補として出す。確かめた形は次のとおりである。

```bash
/bin/bash -c 'printf "%q\n" "developer_instructions=\"日本 語\""'            # bash 3.2: $'developer_instructions="…"'
/opt/homebrew/bin/bash -c 'printf "%q\n" "developer_instructions=\"日本 語\""' # bash 5:   developer_instructions=\"日本\ 語\"
```

本物の状態の写しは、基準の回の前（11:41Z）と後（12:19Z）で変わっていた。変わったファイルの更新時刻と中身を、本物の統括が動いた時刻と照らした。11:41Z から 11:55Z の変化は、engine の統括が判断ボードと GATE 3 の判定の記録を書いたもので、基準の回（11:59Z から 12:16Z）より前である。回のあいだの変化は、もう1人の統括（`artifact-viewer`）が次の代に交代したもので、lease の generation が 7 に進んだ時刻（12:06:42Z）の直後に、登記の行・席の宣言・引き継ぎ文書の控えが書かれている。試験は sandbox の中でこれらの置き場に書けないので、写しの変化は試験によるものではない。

既存の試験の一覧（knowledge item `01M6XKTEME9VEC44CMD0NP9N7D` の教訓。grep は変更の前のコードで行った）:

- 名前のある統括と名前の無い統括を同じワークスペースに作る箇所: `test_lease.sh:501`〜`:505`（名前のある lease のあとに名前の無い lease を作る。plan の見込みのとおり I1-2 で期待を直す）、`test_lease_handoff.sh:347`（名前のある lease を作る。あとで `:406`〜`:408` の関数が同じワークスペースに名前の無い lease を作るが、lease の置き場を消してから作るので、名前のある lease は残っていない）、`test_multi_supervisor.sh:117`〜`:119`（名前の無い統括を先に作る）と `:318`〜`:328`（名前のある lease だけ）、`test_handoff_prepare.sh:576`（別のワークスペースで名前のある lease を作り、`:586` で閉じる）、`test_handoff_take_declaration.sh:146`・`test_oe_vitals.sh:311`・`test_oe_tree.sh:748`（名前の無い lease を先に作る）、`test_lease.sh:533`〜`:553`（`create --root --name` で名前のある lease だけ）。期待を直すかは、I1-2 で判定を入れたあとに試験を回して1つずつ決める。
- セッション名の要求の ID を確かめる箇所: `test_handoff_take.sh:157`・`test_lease_writers.sh:149`・`:157`・`:160`・`test_oe_recover.sh:366`・`test_session_name.sh:206`〜`:216`。名前の無い統括の ID は変えないので、どれも期待は変わらない見込みである。
- 名前のある統括を作る試験のファイル: `test_handoff_prepare`・`test_handoff_retire`・`test_handoff_take_declaration`・`test_handoff_take`・`test_launchd_job`・`test_lease_handoff`・`test_lease_writers`・`test_lease`・`test_multi_supervisor`・`test_oe_recover`・`test_oe_register`・`test_oe_tree`・`test_oe_vitals`・`test_session_name`・`test_supervisor_dir`。

順序の開示: 基準の回を回しているあいだに I1-1 のコードを書き始めた。基準の回は別の場所に取り出した変更の前のコードで回したので、書いている途中のコードは基準の回に入っていない。この節を、I1-1 の commit より先に commit する。I1-1 で足した試験のうち、名前の無い lease を名前のある lease より後に作っていた2か所は、I1-2 の判定のあとも同じ形を作れるように、名前の無い lease を先に作る順に直した。

昇格の印: 隔離の包みは、試験が本物に任せている部分（setuid の `ps`・PATH の読むだけの `launchctl`）まで変える。包みの中の基準の回で落ちたものは、包みが原因のものと元からあるものに分けて記録してから、変更の後と比べる。

## I1-1: lib の部品（2026-12-10）

- 入れたもの: `lib/supervisor-dir.sh` に、付け替えの記録（`.oe/.supervisor-rename-<lease_id>.json`）を読み書きする関数、記録の横のロック（fd 7 を `lockf` で取る）、判断ボードの書き込みのロック（`.oe` そのものを fd 8 で取る）、閉じた置き場の印（`.oe/.renamed-to`）、置き場の判定（在る祖先を `cd -P` で実のパスにし、残りを字句のまま足す）を足した。`lib/lease.sh` には、名前が要るかの判定（`oe_lease_name_required`）、在る lease を書き換える関数が付け替えの途中なら書かずに 13 を返す処理（`_oe_lease_rename_guard`）、統括の名前を書き換える関数を足した。`lib/session-title.sh` には名前を含むセッション名の要求の ID を、`lib/delegate-registry.sh` には登記の label だけを書き換える関数を足した。判断ボードのスキルには、同じロックと置き場の判定の Python 版（`boardlock.py`）を足した。
- 記録（plan の読み方）: plan の I1-1 の文には、`merge.py` と `ledger.py` が `fcntl.flock` を取るとある。I1-1 では部品（`boardlock.py` とその試験）だけを入れ、`merge.py` と `ledger.py` から呼ぶのは、I1-3 の文のとおり I1-3 で行う。部品を先に入れても、呼ぶ側の振る舞いは変わらない。
- grep: lease の記録を書く `_oe_lease_write` の呼び手は `lib/lease.sh` の中に10か所ある。作成（`oe_lease_create`）を除く9か所は、すべて同じ関数の中で、書く前に `_oe_lease_rename_guard` を呼ぶ。`lib/lease.sh` の外で lease の記録を書く箇所は、`bin`・`lib`・`canonical` を grep して無かった。
- bash と Python の置き場の判定が同じ答えを出すことは、`test_boardlock.py` の中で engine の lib を呼んで答えを突き合わせる試験で確かめた。
- 通しの回（包みの中・bash 5 と bash 3.2）: 変更の前の回と比べて、落ちる試験のファイルと、落ちる項目の名前は同じだった。bash 3.2 の recover の1件は、出力の中の lease ID だけが違う。件数が変わったのは項目を足したファイルだけである（`test_lease.sh` は 268 件から 339 件、`test_supervisor_dir.sh` は 58 件から 150 件、ほかに `test_delegate_registry.sh` と `test_session_name.sh`、新しい `test_boardlock.py` の13件）。
- 1回目の通しの回では、bash 3.2 の側だけ3本が落ちた（`test_lease.sh`・`test_supervisor_dir.sh`・`test_boardlock.py`）。どれも、ロックを持たせる子を `bash -c '…; sleep 30'` の形で起こし、その pid を殺したあとにロックが外れることを見る項目だった。bash 5 は `-c` の最後のコマンドを exec するので、殺した pid が `sleep` そのものになる。bash 3.2 は exec しないので、殺したのは bash だけで、fd を受け継いだ `sleep` がロックを持ち続けた。lib ではなく試験の子の起こし方の問題なので、最後を `exec sleep` にして I1-1 の commit に入れ直し、3本が両方の bash で通ることを確かめた。commit の前に両方の bash で回したときに気付かなかったのは、包みの外で回したためである。包みの外では、試験を `/bin/bash` で回しても、中の `bash -c` は PATH の bash 5 になる（`/bin/bash -c 'command -v bash'` が `/opt/homebrew/bin/bash` を返す）。

昇格の印: bash 3.2 は `bash -c` の最後のコマンドを exec しない。子のプロセスを殺して fd やロックが外れることを見る試験は、最後のコマンドを明示して exec する。bash 3.2 で回すときは、試験の中で起こす bash も PATH で 3.2 にそろえる。

## I1-2: 名前を求める判定と、呼ぶ側のロック（2026-12-10）

- 入れたもの: `oe_lease_create` は、統括の lease を名前なしで作るとき、名前が要るワークスペースなら作らずに rc 11 で止まり、目的ごとに打つものを出す（交代の後継なら take、新しく立てるなら `--name`、いまいる統括に名前を付けるなら `oe register rename`）。`oe-lease create` は、統括の lease なら名前の有無によらず名前のロックを取る。`oe-lease adopt` は、名前が要るワークスペースの root の行を `--dry-run` でも `skipped` にして続け、統括の行の作成と binding を名前のロックの中で行う。`oe register root` は、名前の無い統括でも、lease を作れる環境では登記の前に lease を作り、断られたら登記をせずに exit 1 で止まる。lease を作れない環境では登記だけで続けて警告する。take と recover と、lease のある名前の無い統括の `oe register root` の打ち直しは止まらず、名前を付ける案内を診断として出す（recover の終了コードは変わらない）。名前が違うときの文に `oe register rename` を足した（DJ-11）。
- 試験の期待を直したのは、GATE I1-0 で一覧にした箇所のうち `test_lease.sh:501`〜`:505` の1か所だけである（名前の無い lease を先に作る順にした）。ほかの箇所は、判定を入れたあとも期待どおりに通った。
- 足した項目: `test_lease.sh` の (9e) に29件（`oe_lease_create` の判定・`oe-lease create` の3つの形・名前のロック・binding を書けなかった lease を閉じること）、`test_multi_supervisor.sh` の (13) に23件（`oe register root` の止まる形・lease を作れない環境・ロックが取れない形・lease を登記より先に作る順・take の診断）、`test_lease_writers.sh` の (5b) に11件（adopt）、`test_oe_recover.sh` の T-15 に9件（recover の診断と終了コード）。
- grep: 統括の lease を作るのは `oe-lease create` と `oe-lease adopt` の2か所で、どちらも名前のロックを取る。`oe register root` は `oe-lease create` を通して作る。`oe-delegate` は委譲の lease だけを作る。
- 記録と補正は plan の「ゲート3 のあとの変更」節に書いた（名前の無い lease も binding を書けなければ閉じること・take と recover の診断の出し方・`oe register root` が exit 4 で止まること）。
- 通しの回（包みの中・bash 5 と bash 3.2）: I1-1 の回と比べて、落ちる試験のファイルと落ちる項目は同じだった（bash 3.2 の recover の1件は、出力の中の lease ID だけが違う）。I1-1 の1回目の回で bash 3.2 だけ落ちた3本は、直しを入れた I1-1 の commit の上で通った。

## I1-3: 付け替えの途中と閉じた置き場に気付く処理（2026-12-10）

- 入れたもの: `oe recover`・`oe handoff prepare`・`start`・`take`・`retire`・`oe register root`・`oe-lease close` は、lease を決めた直後で最初の書き込みより前に、その lease の付け替えの記録を見る。走っているか途中で止まっていれば何も書かずに止まり、止まる文に誰が何を打てば解けるかを出す（take は後継が打てないので、前任に打ってもらうか `oe-lease bind --owner-confirmed` で結んでから打つ案内）。段が `closed` なら診断を出して続ける（retire は「後継が引き受けるもの」の節に出す）。prepare と start は、引き継ぎ文書の名前が `.` で始まるときと、閉じた置き場の閉じた名前のときに止まり、新しいパスを出す。recover は、席の宣言の置き場が閉じていれば、席の宣言を書き換えずに新しい席の宣言のパスを出す。`merge.py` の `merge`・`next-number`・`latest-url` と `ledger.py` の `add`・`collect` は、`.oe/` のフォルダにロックを取ってから読み書きし、付け替えの途中と閉じた置き場で止まる。`merge.py` は `--header` の照合を早く返る道より前に移し、出力のパスの検査を入れた。
- 試験の期待を直したのは、I1-1 で足した1か所だけである。「ほかのプロセスが記録の横のロックを試すと取れない」を確かめる項目が、子として起こしたプロセスに fd 7 を受け継がせていたので、受け継いだロックを自分のものと見る I1-3 の変更のあとは取れてしまった。試すプロセスを `7>&-` で起こすように直した（ほかのプロセスの形を正しく作る直しで、判定は変えていない）。
- 足した項目: `test_supervisor_dir.sh` に44件（受け継いだ fd の見分け・状態の1行・止まる文・閉じた置き場の新しいパス・引き継ぎ文書の置き場の検査）、`test_oe_recover.sh` の T-16 に35件、`test_lease.sh` の (9f) に15件（`oe-lease close`）、`test_multi_supervisor.sh` の (14) に50件（prepare・start・take・retire・`oe register root`）、`test_merge.py` に17件、`test_ledger.py` に12件。
- 直す前のコードに当てた回（I1-3 の前の verb と Python に新しい試験を当てた）: engine の試験は61件が落ち、どの verb の検査も試験が見つけた。`test_merge.py` は13件、`test_ledger.py` は9件が落ちた。通ったのは、付け替えの記録が無い形と、ほかの統括の付け替えの記録では止まらない形の項目だけである。
- 記録と補正は plan の「ゲート3 のあとの変更」節に書いた（受け継いだ fd 7 の見分け・状態の1行の形・`oe-lease close` の終了コード・`merge.py` と `ledger.py` の終了コード・`merge.py` が書く先を実体のパスにしたこと・`latest-url` が作業層の無いときに出す終了コード・`OE_BOARD_MERGE_PAUSE_AFTER_READ` を I1-4 で足すこと）。
- 通しの回（包みの中・bash 5 と bash 3.2）: I1-2 の回と比べて、落ちる項目は同じだった。件数が変わったのは項目を足した4本だけである。1回目の回は、写しを git の worktree でないフォルダに取ったので、リポジトリのルートを探す `test_oe_refute.sh` の4件が両方のレーンで落ちた。写しを前の回と同じく worktree で取り直し、`test_oe_refute.sh` と判断ボードの試験を両方のレーンで回すと通った。
- 昇格の候補（closure で判定する）: macOS では `[ /dev/fd/7 -ef <ファイル> ]` が成り立たず、`stat -f '%d:%i' <&7` で比べれば見分けられる。fd を受け継いだ子は、同じ「開いたファイル」で flock を共有する（子の試しは成功する）。ほかのプロセスの形を試験で作るときは、受け継がせない（`7>&-`）。

## I1-4: 付け替えの verb（2026-12-10）

- 入れたもの: `oe register rename --name <新しい名前> --board <席の宣言>` を足した（`lib/supervisor-rename.sh` と、ファイルの操作をまとめた `lib/supervisor_rename_files.py`）。本人であることと断る条件を確かめてから、付け替えの記録を置き、移すファイルを作業用のフォルダへ写し、名前のロックの中で新しい置き場へ一度に移して lease の名前を書き換える（ここが境）。境のあとで、元のファイルを閉じた名前に変え、閉じた印を書き、セッション名の要求と登記の label を新しい名前にする。境の前で落ちたら打ち直しが元に戻し、境のあとなら打ち直しが残りを終える。セッション名の要求の ID は、名前があれば `<lease_id>:<generation>:<名前>` にした（`oe register root` と `oe handoff take`）。`merge.py` には、データを読んだところで止める試験用の差し替えを足した。
- 補正: I1-1 で入れた、判断ボードの書き込みのロックを外す関数が、そのあとのシェルの標準エラーをすべて捨てていた（`exec 8<&- 2>/dev/null` の形）。付け替えが戻して止まったときの文が出ないことで見つけて直した。この関数を呼ぶのは付け替えだけなので、I1-3 までの verb の振る舞いは変わっていなかった。足した項目は I1-3 の lib では落ち、直したあとは通る。
- 足した項目: `tests/test_supervisor_rename.sh` に398件（bash 5 と bash 3.2 の両方で通る）、`tests/test_supervisor_dir.sh` に1件。手順の各点で止める形と落とす形、ほかの verb と重なる形（判断ボードの合わせ直し・番号・最新の URL・台帳・`oe register root`・retire）、移す段のファイルの残り方9通り、生きた子と子に伝える1行、大文字と小文字の綴り、`.` で始まる名前、別のペインからの打ち直し、戻したあとの合わせ直しを見る。50件ほどのファイルの置き場で、手順2〜9 は0.6秒だった（目安は5秒）。大文字と小文字を区別するボリューム（`hdiutil` で作ったディスクイメージ）の上でも1回回し、399件が通った。
- 記録は plan の「ゲート3 のあとの変更」節に書いた（ファイルの操作を Python にまとめたこと・試験用の止める点を5つ足したこと・終了コード・`oe_lease_name_check` の3つ目の引数・recover を確かめた方法・大文字と小文字を区別するボリュームでの回し方）。
- 試験を組むときに踏んだもの（どれも試験の側の誤りで、lib の判定は変えていない）:
  - `$(...)` の中で `wait` を打つと、親のシェルが起こした背景のジョブを待てず、すぐ返る。これで後半のほとんどの項目が連なって落ちた。結果を変数に入れる形に直した。
  - 関数を背景で起こすと `$!` はサブシェルの pid になり、付け替えの bash そのものを落とせない。`env` を通して起こし（`env` は exec する）、`$!` が bash そのものになるようにした。
  - bash 3.2 は `$(...)` の中のコマンドをサブシェルの子として起こすので、Python の側から見た親（`getppid()`）が付け替えの bash でないことがある。落とす pid は bash から `$$` で渡すようにした（plan に記録した）。
  - macOS の `mktemp -d` は、テンプレートを渡さないと TMPDIR を見ない。包みが TMPDIR を一時ディレクトリに向けても、試験の一時ディレクトリがその外に作られる。テンプレートに `${TMPDIR:-/tmp}` を入れた。
  - 台帳の試験用のデータに短い id を書くと、`ledger.py` が形の違いで断る。26文字の id にした。
  - 手順10（表示）のあとで落とす形の期待を、表示の前の形と取り違えていた。表示が済んでいれば新しい形の要求がすでにあるので、`oe register root` は要求を書き換えない。期待を直し、表示の前の手順9 で落とす形を足して、両方を見るようにした。
  - 2つのレーンを同時に回すと、決まったパスを使う `test_envelope.sh` がぶつかって落ちる。レーンは順に回す。
- 通しの回（包みの中・bash 5 と bash 3.2）: I1-3 の回と比べて、落ちる項目は同じだった。件数が変わったのは、`test_supervisor_dir.sh`（194件から195件）と、新しい `test_supervisor_rename.sh` だけである。
- 昇格の候補（closure で判定する）: `exec` に付けたリダイレクトはそのシェルに残る（fd だけを閉じるときは `{ exec 8<&-; } 2>/dev/null` と書く）。`$(...)` の中の `wait` は親のジョブを待てない。背景で起こしたプロセスを落とす試験は、落としたい pid が `$!` で取れる形（exec する形）で起こす。bash 3.2 では、`$(...)` の中のプロセスの親が呼んだシェルでないことがある。macOS の `mktemp -d` は、テンプレートを渡さないと TMPDIR を見ない。

## I1-5: 名前を付けたあとのふだんの操作（2026-12-10）

- 入れたもの: `tests/test_multi_supervisor.sh` に M9（30件）を足した。名前の無い統括に `oe register rename` で名前 alpha を付けたあと、判断ボードの合わせ直し、付け替えの前に案内したカードの答えの回収、子から親への送信（lease のある子と登記だけの子）、見張りの表示と知らせの重なりの key、交代（prepare・start・take・retire）、後継の別のペインからの復帰が通ることを見る。`test_merge.py` には、付け替えのあとの形（元の置き場のファイルが閉じた名前になり、新しい置き場に同じ中身がある形）で、合わせ直し・番号・最新の URL を引く3件を足した。
- M9 を組んだとき、後継の retire の下見が1件落ちた。自己申告の表に項目が1つも無いと retire は通さないという、付け替えと関係の無い既存の決まりによるもので、(6) と同じく表に1行書く形にした。
- 記録は plan に書いた（(b) の登記だけの子は `PARENT_TMUX_PANE` で親が決まること・(a)〜(f) を確かめる順）。
- shellcheck: I1-1 から I1-5 で触ったシェルのファイルを、変更の前の写しと比べた。新しく出たのは `test_lease_writers.sh` の注意（SC2031・I1-2 で足した前置きから）だけで、ほかの試験と同じくファイルの先頭の disable の行で外した。
- 試験: M9 は bash 5 と bash 3.2 の両方で198件が通った。`test_merge.py` は53件が通った。

## I1-6: 配る文書と注記（2026-12-10）

- 書いたもの: `bin/README.md`（oe-register の `rename` と名前が要るワークスペースの `root`・oe-handoff の古いパスと付け替えの途中で止まる形・oe-lease の exit 11 と 13・oe-recover の付け替えの状態）、`judgment-board-flow` の12節（付け替えのあとの最初の公開は URL を渡すこと）と13節（名前の付け替えの段落・移るファイル・key と番号とタブ・止まる形）、`doc-flow-guardrail` の③の手順4（2人目は名前を付けて席を取ること・いまいる統括は `oe register rename` で名前を付けること）と復帰の手順1、`delegate-task` の手で起こした統括の登記（名前が要るリポジトリでは `--name` を付ける）、`canonical/hooks/README.md` のセッション名の要求（付け替えの verb も要求を書くこと）、`bin/oe-handoff`・`bin/oe-recover`・`lib/delegate-registry.sh` の冒頭の注記。
- README の take の案内の文は、verb が出す文（`lib/supervisor-dir.sh` の付け替えの途中の文）と同じ言い方にそろえた。注記だけを触ったシェルのファイルは、GATE I1 の通しの回をやり直して確かめる。

## I2-1: decision と decision-671 の追補（2026-12-10）

- `docs/decisions/2026-12-10-decision-727-supervisor-rename.md` を足した。ゲート3 の答え（8件とも推奨のとおり）と Q234 の再承認、名前を求める範囲への owner の補足を、決定・根拠・棄却した案・帰結・決めていないことに分けて書いた。hub の名前の無い統括に名前を付ける実物の1回は、マージと sync のあとに統括が打つことを帰結に書いた。
- decision-671 の3つの決定（名前を付け替えないこと・名前の無い統括どうしは警告だけにすること・統括が1人なら名前を付けなくてよいこと）の下に、追補の行を1行ずつ足した。decision-671 の本文は書き換えていない。

## GATE I2: 受入の照合（2026-12-11）

受入の A1〜A14 を、試験の項目と照らし合わせた。項目の無かった5つ（A1 の `--dry-run` のロック・A4 の同時の付け替えと打ち直し・A7 の verb を通した古い名前・A8 の verb を通した古いパス・A10 の `gen2` の形）は `tests/test_supervisor_rename.sh` に足した。A8 の試験を足したときに、名前を続けて付け替えたあとの古いパスが閉じた途中の置き場を指す不具合が見つかり、直した（plan の「ゲート3 のあとの変更」節の補正）。

| 受入 | 見ている試験 | 結果 |
|---|---|---|
| A1 付け替えが動かすもの・残すもの・`--dry-run` | `test_supervisor_rename.sh` の (2)・(4)・(5)・(10)（`--dry-run` がロックを待たない） | 通った |
| A2 断る条件 | `test_supervisor_rename.sh` の (3)・(9) | 通った |
| A3 境の前の戻し方・落ちた形・境のあと | `test_supervisor_rename.sh` の (6)・(7)・(8)・(11)・(13)・(17)・(18)・(21)・(22) | 通った |
| A4 同時に走る付け替え | `test_lease.sh`（同じ名前の同時の作成・名前の無い統括の付け替えの途中）・`test_supervisor_rename.sh` の (10)・(24) | 通った |
| A5 名前が要るワークスペースで断る経路 | `test_lease.sh`（3つの経路）・`test_lease_writers.sh`（adopt）・`test_multi_supervisor.sh` の (13)（`oe register root`・lease を作れない環境・交代の案内）・`test_oe_recover.sh` の T-15（復帰の案内） | 通った |
| A6 名前を付けたあとの M9 | `test_multi_supervisor.sh` の (15) の (a)〜(f) | 通った |
| A7 古い名前と付け替えの途中の名前 | `test_lease.sh`（lib）・`test_supervisor_rename.sh` の (24)（`oe register root --name`） | 通った |
| A8 古いパス | `test_supervisor_dir.sh`（lib・続けて付け替えた形）・`test_oe_recover.sh` の T-16・`test_supervisor_rename.sh` の (25)（prepare・start・take・retire、古いパスが無い形と作り直した形） | 通った |
| A9 付け替えの途中のほかの verb | `test_supervisor_rename.sh` の (7)・(8)・(10)・`test_oe_recover.sh` の T-16・`test_lease.sh`（close） | 通った |
| A10 セッション名の要求の ID | `test_session_name.sh`・`test_supervisor_rename.sh` の (5)・(10)・(23) | 通った |
| A11 判断ボード | `test_merge.py`・`test_ledger.py`・`test_boardlock.py`・`test_supervisor_rename.sh` の (12)・(19)・(20)・(22) | 通った |
| A12 engine の試験すべてと shellcheck と判断ボードの試験 | 通しの回（下） | 下 |
| A13 配る文書と decision | `bin/README.md`・`judgment-board-flow` の12節と13節・`doc-flow-guardrail` の③の手順4 と復帰の手順1・`delegate-task`・`canonical/hooks/README.md`・新しい decision・decision-671 の3つの追補の行（grep で確かめた） | ある |
| A14 独自の和語 | 下 | 下 |

- A14: `git diff origin/master...HEAD` の足した行（6600行）で、避けると決めていた語（置き直し・受け持つ・守り・〜の確かめ・穴・口・根）と、似た形（〜の直し・〜の戻し・枝・版・打つ）を数えた。「〜の確かめ」12か所と「〜の直し」6か所を書き直した。残った「入口」「根拠」は、ふつうの語である。「N版目」は文書の改訂、判断ボードの「版」は master のスキルにある語である。「打ち直す」は、コマンドを打ち直すという master にもある言い方で、残した。「戻し方」「直し方」は複合語で、動詞を1語だけ名詞にして「の」で受ける形に当たらない。
- A12（通しの回・包みの中・bash 5 と bash 3.2・commit `fa3e165` の写し）: I1-4 の回と比べて、落ちる試験のファイルと落ちる項目は両方のレーンで同じだった（lease ID を伏せて比べた）。件数が変わったのは、`test_multi_supervisor.sh`（168件から198件・I1-5 の M9）、`test_supervisor_dir.sh`（195件から199件）、`test_supervisor_rename.sh`（398件から450件）だけである。判断ボードの試験は、`test_merge.py` の53件を含めてすべて通った。この回は、I1-6 で注記だけを触ったシェルのファイルを確かめる回も兼ねる（GATE I1 のやり直し）。そのあとの commit `f06466b` は、A14 の書き直しで注記と試験の見出しの文だけを変えた。
- 本物の状態: 回す前と後に写しを取って比べた（GATE I1 の回の写しと比べた）。変わったのは本体のリポジトリの `.oe/` 直下の判断ボードのファイル・問い・報告・引き継ぎ文書で、どれも本体の統括とほかの子の作業による。lease・登記・セッション名の要求・見張りの job の定義は変わっていない。
- shellcheck: 触ったシェルのファイルを master と比べ、新しい警告は無かった（`bin/oe-lease` の SC2153 の注意は master にもある）。

## I3: 実装SO の1回目（2026-12-11）

commit `2a9ff00` までのコードの差分（文書を除く）を、強 SO の2レーン（Codex・Claude）に渡した（`tmp/727-supervisor-rename/so-impl-1/`）。どちらも「直してからなら はい」で、Codex が must 8件と should 3件、Claude が must 1件と should 2件と nit 7件（うち推測2件）を出した。Codex の1件目と Claude の1件目は同じ指摘である。どれも plan の意図の中で直せたので、補正か記録として直した（plan の「ゲート3 のあとの変更」節）。Claude の推測の1件だけは、起きないので採らない。

| 指摘 | 級・レーン | 判定 | 直し方 | 試験 |
|---|---|---|---|---|
| 打ち直しが、ロックを取る前に読んだ lease で戻し方を選ぶ | must・Codex と Claude | 採る（補正） | 記録の横のロックを取ったあとで lease を読み直し、開いていて generation が同じことを確かめてから、その名前で選ぶ | `test_supervisor_rename.sh` の (26)（境の `mv` の前に打ち直しを始め、`mv` が済んでからロックを取らせる。止める点 `resume` を足した） |
| 名前なしからの付け替えが終わる瞬間に、名前が要るかの判定をすり抜ける | must・Codex | 採る（補正） | 読む順を、付け替えの記録・名前のある lease・閉じた印の順にする（付け替えが状態を進める順と同じ） | `test_lease.sh`（記録と印が両方あれば記録を、lease と印が両方あれば lease を先に見る） |
| `--kind supervisor` の作成で名前のロックが残る | must・Codex | 採る（補正） | `--root` でないときも作り終えたら外す | `test_supervisor_rename.sh` の (27) |
| close と、記録を置く前の付け替えが競る | must・Codex | 採る（補正・直し方は変えた） | 付け替えが手順2で記録を lease のロックの中で置く。close は変えない | `test_supervisor_rename.sh` の (27)（手順1のあとで lease を閉じると、記録を置かずに止まる） |
| 段 closed のまま交代すると、後継が付け替えを終えられない | must・Codex | 採る（補正） | 段 closed で、lease の名前が記録の新しい名前なら、いまの generation で表示を直して記録を消す | `test_supervisor_rename.sh` の (26) |
| 移すファイルの名前（空白・綴りの違う席の宣言・長い名前） | must・Codex（空白は Claude の nit 6 と同じ） | 採る（補正） | 一覧を1行ずつ読む・席の宣言の綴りをフォルダの中の綴りにそろえる・閉じた名前か一時の名前が `NAME_MAX` を超えるなら境の前で断る | `test_supervisor_rename.sh` の (26) |
| 席が既に自分を指す take が、付け替えの検査より先に成功する | must・Codex | 採る（補正） | その分岐の前に、自分の lease の付け替えの検査を通す | `test_supervisor_rename.sh` の (26) |
| `.oe` 自体が symlink だと台帳と `--out` の検査を素通りする | must・Codex（Claude の推測の nit 10 と同じ） | 採る（補正） | 実体のパスで作業層の外と出たら、渡されたパスを文字の上でたどって `.oe` を探し、書き込む先の実体がその中にあるときだけその作業層とする。engine の `oe_supervisor_place_of` も同じにした | `test_boardlock.py`（engine の lib と同じ答え）・`test_ledger.py` |
| `merge --out` がまだ無い統括のフォルダを深いパスで作れる | should・Codex | 採る（補正） | 統括のフォルダの下の深いパスも同じに断る | `test_merge.py`・`test_boardlock.py` |
| 記録を消せなかったのに成功で終える・閉じたあとに落ちた close の打ち直し | should・Codex | 採る（補正） | 付け替えは exit 1 にする。close の打ち直しは、もう閉じた lease の段 closed の記録を消す | `test_supervisor_rename.sh` の (26) と (27) |
| `--dry-run` が lease の置き場を作る | should・Codex | 採る（補正） | 置き場が無ければ作らずに止まる | `test_supervisor_rename.sh` の (27) |
| 退任の申告を読むために、すべての lease のロックを判断ボードのロックの中で取る | should・Claude | 採る（記録） | 開いた統括の lease だけを読む | `test_supervisor_rename.sh` の (26)（委譲の lease のロックが持たれていても進む） |
| 判断ボードの側の案内が閉じた印を1段しかたどらない | should・Claude | 採る（補正） | engine と同じく続けてたどる（64回まで） | `test_boardlock.py` |
| ロックを持つのが別の verb でも「付け替えが走っています」と出る | nit・Claude | 採る（記録） | 記録が無いときは、ほかの処理がロックを持っていると出す | `test_supervisor_dir.sh` |
| label が空の子を一覧から落とす | nit・Claude | 採る（補正） | US で区切って読む | `test_supervisor_rename.sh` の (26) |
| 新しい置き場の許可が 0700 になる | nit・Claude | 採る（記録） | 写し終えたら元の置き場の許可にそろえる | `test_supervisor_rename.sh` の (26) |
| 「記録があるときだけ試す」という plan の文が実装と合わない | nit・Claude | 採る（記録） | plan の文を実装に合わせた | なし（文書） |
| 同じ名前へ同時に付け替えると、どちらも通らずに終わりうる | nit（推測）・Claude | 採らない | 同じワークスペースの付け替えは判断ボードの書き込みのロック（手順2〜9）で順に並ぶので、2つが記録を置いて手順4に並ぶ形は起きない | (24) が「通るのは1つだけ」を見ている |

- Codex の close の直し方（close がいつも記録の横のロックを試す）を一度そのまま入れたら、`test_lease.sh` の「記録が無ければロックのファイルを作らない」が落ちた。I1 で plan の決まりを写した項目である。いつも試すと、root・take・recover がロックを持つ短いあいだにも close が止まり、既存の verb に新しい拒否を足すことになる。GATE 3 のあとの判定では、それは変更の級だった。直し方を付け替えの側（記録を lease のロックの中で置く）に移し、close を変えずに同じ競合を止めた。レビューが出した直し方を採る前に、その直し方が過去の級の判定に当たらないかを見るべきだった。今回は、前の決まりを写した試験がそれを拾った。
- 台帳の検査に、実体に直す前のパスを渡すように変えたら、`test_ledger.py` の「台帳の symlink の別名でもロックを取る」が落ちた。`place_of` は親のフォルダだけを実体に直すので、ファイルそのものの symlink をたどらなくなっていた。実体のパスで先に決め、作業層の外と出たときだけ渡されたパスで決め直す形にした。前の振る舞いを残す側を先に置けば、足す分岐は前の答えを変えない。
- 試験の (26) と (27) は、通しの回の前に1回ずつ回して通った。
- 足した試験が直す前のコードで落ちることを、直す前の commit `2a9ff00` の写しに新しい試験だけを入れて確かめた（`tmp/727-supervisor-rename/runs/pre-i3/`）。判断ボードの試験の6件と `test_lease.sh` の読む順の2件は、どれも落ちた。(26) の最初の形は、直す前のコードに止める点 `resume` だけを足して回し、打ち直しが lease を gen6 のまま置き場だけを元の名前に戻した（exit 1・席の宣言が新しい置き場に無い）。2つのレビューが挙げた壊れ方を、試験で再現できた。(26) のそれより後の形は、前の形の結果を受け継ぐので、直す前のコードでは別の状態から始まる。段 closed の後継と席が既に自分の take の2件は、直す前のコードを読んで確かめた（世代の照合で断る行と、検査より前に成功で終える分岐）。

## I3: 実装SO の2回目（2026-12-11）

1回目の直し（commit `2a9ff00` から `a3f6627` までのコードの差分）を、同じ2レーンに渡した（`tmp/727-supervisor-rename/so-impl-2/`）。どちらも「直してからなら はい」だった。Codex は must 3件・should 5件・nit 1件を出し、1回目の直しが閉じたことも確かめた。Claude は must 0件で、1回目の17件がすべて閉じたと判定し、should 2件と nit 6件を出した。どれも plan の意図の中で直せたので、変更の級は無い。

| 指摘 | 級・レーン | 判定 | 直し方 | 試験 |
|---|---|---|---|---|
| 付け替えの bash が手順2で記録を置く `ln` を起こした直後に落ちると、close が lease のロックを引き取って閉じたあとで `ln` が記録を置き、閉じた lease に段 copying の記録が残る | must・Codex | 採る（補正）→ 3回目の指摘で戻し、記録に回した（次の節） | close は、記録がまだ無くても記録の横のロックのファイルがあってほかが持っていれば、2秒まで待ってから記録を見る（ファイルは作らない。新しい拒否は足さない） | `test_supervisor_rename.sh` の (28)（ほかのプロセスがロックを持って1秒後に記録を置く形で、close は exit 13 で止まり、lease は開いたまま） |
| prepare・start・退任の申告が、正規化したパスだけで置き場を決めるので、`.oe` 自体が symlink の形を見失う | must・Codex（Claude の should 1 の一部と同じ） | 採る（補正） | 正規化する前のパスも置き場の判定まで渡す（`oe_supervisor_place_of`・`oe_supervisor_handoff_gate`・`oe_supervisor_moved_path`・`oe_lease_declare_retire` に任意の引数を足した） | (28)（`.oe` が symlink の作業層で、prepare と start が `.` で始まる名前を断る） |
| `.oe` を探す前に `..` を文字の上で畳むと、通った `.oe` を見失う | must・Codex | 採る（補正） | `.oe` の候補を探すときは `..` を畳まずにパスをたどる（engine と判断ボードの両方） | `test_boardlock.py`（engine の関数も同じパスで呼ぶ） |
| 作業層の中から外を指すファイルの symlink を、作業層の中と読む | should・Codex | 採る（補正） | 判断ボードの道具は書く先の実体で決め、渡されたパスは `.oe` の候補を探す手掛かりにだけ使う | `test_boardlock.py` |
| 打ち直しが、同じ generation のまま binding が張り替わったことを見落とす | should・Codex（Claude の nit 3 と同じ） | 採る（補正） | ロックのあとで読み直した lease の binding の pid と開始時刻が、自分と同じことを確かめる | (28) |
| 席の宣言の綴りをそろえるときに、同じ inode のハードリンクの別の名前を選ぶ | should・Codex（Claude の nit 7 と同じ） | 採る（補正） | 渡された綴りがフォルダの一覧にそのままあれば、それを使う | (28) |
| 新しい置き場の許可を写し終えた時点で元にそろえると、元の持ち主の許可に書き込みが無いとき、戻すときと手順8で書けない | should・Codex | 採る（補正） | 元の許可に、持ち主の読み書きと実行を足す | なし（(26) の 0750 の項目はそのまま通る。持ち主の書き込みの無い置き場は、ふだんの作業層では作らない） |
| 「席は既に自分」の take が、binding の候補が複数のとき、whoami の lease だけを確かめる | should・Codex | 採る（補正） | binding で1件に決まらなければ、binding の候補と whoami の lease をすべて確かめる | (28)（同じプロセスを別の統括の lease にも結び、whoami を別の lease に向けても止まる） |
| 子の label に改行か US があると、一覧から落ちる | nit・Codex | 採る（補正） | jq で改行と US を空白にしてから区切る | (28) |
| `.oe` 自体が symlink の形で、`.oe` の実体のパスを渡した書き込みは作業層の外と扱われる | should・Claude | 採る（記録） | plan の「手当てしない経路」節に書いた。`<ws>/.oe/...` で渡す形は上の3行で直した | なし（文書） |
| 直したあとに GATE I1 をやり直した記録が無い | should・Claude | 採る | 2回目の直しのあとで GATE I1 をやり直し、この節のあとに結果を書く | — |
| `merge.py --out` を symlink の `.oe` を通して渡す試験が無い | nit・Claude | 採る | 試験を足した | `test_merge.py` |
| (26) の後継のセッション名の要求の項目が、打ち直しが書いたことを示していない（take も同じ値を書く） | nit・Claude | 採る | 打ち直しの前に要求を古い値にし、打ち直しのあとで戻ることを見る | (26) |
| 記録を消すときの rc 1（記録がもう無い）も失敗として exit 1 にする | nit・Claude | 採る（補正） | rc 1 は消せたのと同じに扱う（`_sr_rollback` と同じ） | なし（ロックを持つあいだに記録が消えるのは、手で消したときだけ） |
| 名前の長さを測るために、判断ボードのロックの中でファイルごとにプロセスを起こす | nit・Claude | 採る（記録） | 関数の中だけ `LC_ALL=C` にして `${#…}` で測る（bash 3.2 と 5 で、関数を出たあとロケールが戻ることを確かめた） | (26) の長い名前の項目 |

- Codex の close の指摘は、1回目に付け替えの側で閉じた競り合いの、残りの形である。1回目の直し（付け替えが記録を lease のロックの中で置く）は、生きているプロセスどうしを分ける。bash が落ちて子の `ln` だけが残る形は、plan の「手当てしない経路」にある「lease のロックは mkdir と pid の作りで、子の `mv` はロックが引き取られたあとも書きうる」と同じ種類である。ただし `ln` は記録の横のロック（`flock`）を受け継いで持っているので、close がそのロックを待てば分けられる。手順6で plan が頼っている性質（子が書き終えるまでロックが残る）を、close の側でも使った。
- 2回目の直しのあとで、触った verb の試験ファイルを広めに回したら、`test_multi_supervisor.sh` の2項目が落ちた（(14) の root と take で、記録がまだ無くロックをほかが持つときの文）。落としたのは2回目でなく1回目の直しである。1回目に「記録が無いときは、付け替えが走っていると言い切らず、ほかの処理がロックを持っていると出す」に文を変えたが、そのときは (26)・(27) と `test_lease.sh`・`test_supervisor_dir.sh` と判断ボードの試験しか回さなかった。振る舞い（exit 1・何も書かない）の項目は通っていたので、期待する文だけを新しい文に直した。plan の I3 の手順が、直したら GATE I1（全部の試験）をやり直すと決めているのは、この形を拾うためである。
- 2つのレーンが別々に挙げた指摘（binding の読み直し・ハードリンクの別の名前）は、どちらも1回目の直しが足した処理の続きだった。1回目の直しは、打ち直しが読む lease の名前と generation を確かめる形にしたが、本人を確かめるのはロックの前のままだった。

## I3: 実装SO の3回目（2026-12-11）

2回目の直し（commit `a3f6627` から `2cae272` までのコードの差分）を、同じ2レーンに渡した（`tmp/727-supervisor-rename/so-impl-3/`）。Codex は「直してからなら はい」で must 3件・should 4件、Claude は「はい（コードの面では）」で must 0件・should 2件・nit 3件だった。Claude は2回目の13件がすべて閉じたと判定した。

| 指摘 | 級・レーン | 判定 | 直し方 | 試験 |
|---|---|---|---|---|
| 2回目に close を待つ形にしたため、記録が無くても、ロックのファイルがあれば close がロックを持つ。そのあいだ同じ lease の root・take・recover・付け替えが止まる。待つ時間を超える `ln` も残る | must・Codex（Claude の should 1 と同じ） | 採る（2回目の直しを戻し、記録に回した） | close を1回目の形（記録があるときだけ試す）に戻した。bash だけが落ちて `ln` が残る形は、plan の「手当てしない経路」節に書いた。待つ形は既存の verb に拒否を足すので、GATE 3 のあとの判定では変更の級になる | `test_supervisor_rename.sh` の (28)（ほかのプロセスがロックを持ち記録が無いとき、close は試さずに閉じ、ロックは持ち主のまま） |
| `merge.py --out` に、まだ無いフォルダの `..` を通るパス（`<ws>/missing/../.oe/...`）を渡すと、閉じた置き場の検査をすり抜ける | must・Codex | 採る（補正） | `.oe` の候補を、`..` を畳まずにたどって見つからなければ、畳んだパスでもたどる（engine と判断ボードの両方）。どちらの候補も、書く先の実体が候補の実体の中にあるときだけ当たりにする | `test_boardlock.py`（engine の関数も同じパスで呼ぶ）・`test_merge.py` |
| 親を作ったあとの置き場で、prepare が `.` で始まる名前を確かめ直さない（`<ws>/.oe/missing/../alias/.custom.md`） | should・Codex | 採らない（4回目の指摘で取り消した・次の節） | 指摘の形を一時のフォルダで作って確かめると、いまのコードは最初の検査で統括のフォルダと読み、`.` で始まる名前を断った（`oe_handoff_path_abs` が alias を含むパスを返し、`oe_supervisor_place_of` が実体に直すため） | なし |
| 「席は既に自分」の take が、候補を1つずつ確かめるあいだに、先の候補の付け替えが始まりうる。ほかのワークスペースの lease でも止まり、そこにロックのファイルを作る | should・Codex（Claude の nit と同じ） | 採る（補正と記録） | 候補を、このワークスペースの統括の lease に絞ってから確かめる。絞っても複数残る形（同じプロセスが同じワークスペースの統括の lease 2つに結ばれている形）は、いまの使い方では起きないので plan に記録した | (28)（ほかのワークスペースの lease にロックのファイルを作らない） |
| 綴りの違う席の宣言を渡すと、ハードリンクの別の名前をまだ選べる | should・Codex | 採る（補正） | 同じファイルを指す名前のうち、綴りをそろえて渡された名前と同じものを先に選ぶ | (28)（大文字と小文字を区別しない作業層で、小文字の綴りと `A.md` のハードリンクの組） |
| 2回目の直しを含む版の GATE I1 の結果が無い | should・Codex（Claude の備考と同じ） | 採る | 3回目の直しのあとで GATE I1 をやり直し、結果を書く | — |
| `.oe` を symlink にした作業層の記録が足りない（名前のある統括では、席の宣言の照合が実体のパスで名前を読むので、take・recover・付け替えが止まる。start が送るパスは実体のパスになる） | should・Claude | 採る（記録） | plan の「手当てしない経路」節の項を、名前のある統括では使えないことまで書き直した | なし（文書） |
| 付け替えの手順2（記録の横のロックを取る）でロックが取れないとき、記録が無くても「付け替えがほかで走っています」と出す | should・Claude（2つ目の直し方の案） | 採る（補正） | 記録がまだ無いので、ほかの処理がロックを持っていると出す（root・take と同じ文） | `test_supervisor_rename.sh` の root が名前を読んだ直後の項（期待する文を直した） |
| close が待っても取れない形の試験が無い | nit・Claude | 採る（形を変えた） | close を戻したので、ロックをほかが持ち続けても close が試さずに閉じる項にした | (28) |
| `.oe` が symlink の作業層で、退任の申告の検査と閉じた置き場の検査の試験が無い | nit・Claude | 採る | 2つの項を足した | (28)（ほかの統括のフォルダの文書で退任を申告しない・閉じた名前の文書に新しいパスを出す） |

- Codex の close の指摘は、2回目に自分が入れた直しが生んだものだった。2回目は「close に新しい拒否を足さない」ことだけを見て、close がロックを持つあいだにほかの verb が止まる側を見ていなかった。ロックを試すことは、試す側が拒否されないことに加えて、試している短いあいだに相手を拒否することでもある。1回目に同じ直し方を「close がほかの verb のあいだに止まる」として戻していたのに、2回目に待つ形で入れ直したのは、1回目の判断を拒否の向きの片側だけで覚えていたためである。
- 3回目のあとで触った verb の試験を広めに回すと、`test_supervisor_rename.sh` の1項目（root が名前を読んだ直後に付け替えを打つ形）が、変えた文の前の期待のままで落ちた。この項は、Claude が直し方の案で挙げた「事実と違う文」の形そのものだった。

## I3: 実装SO の4回目（2026-12-11）

3回目の直し（commit `2cae272` から `3bfd6a2` までのコードの差分）を、同じ2レーンに渡した（`tmp/727-supervisor-rename/so-impl-4/`）。Codex は「直してからなら はい」で must 2件・should 3件、Claude は「はい」で must 0件・should 4件・nit 3件だった。どちらも、3回目の直した7件は閉じたと判定した。実装SO の上限の4回目なので、ここで直したものは SO に通していない。

| 指摘 | 級・レーン | 判定 | 直し方 | 試験 |
|---|---|---|---|---|
| prepare が、置き場の親を作る前の正規化で照らしたパスと、親を作ったあとに書くパスが食い違う。無いフォルダの `..` と symlink の先の `..` を重ねると、`.` で始まる名前の文書を統括のフォルダに書く。3回目に採らなかった理由は、指摘の例にしか当てはまらない | must・Codex（Claude の should と同じ） | 採る（補正） | 親を作ったあとの実のパスで、`.` で始まる名前と閉じた置き場の検査をもう一度通す | `test_supervisor_rename.sh` の (28)（`<ws>/missing/../jump/../.custom.md`・jump は統括のフォルダの下を指す） |
| `merge.py --out` に、無いフォルダの `..` と symlink の先の `..` を重ねたパスを渡すと、閉じた置き場の検査をすり抜ける | must・Codex（Claude の nit と同じ直し方） | 採る（補正と記録） | `merge.py` は、書く先の実体がこのワークスペースの `.oe` の実体の中なら、`<ws>/.oe/...` の形に直して照らす。ワークスペースを知らない `ledger.py` と engine は、plan の「手当てしない経路」節に書いた | `test_merge.py` |
| 「席は既に自分」の take が、binding で1件に決まると絞らずに返す。(28) の試験は直す前のコードでも通る | should・Codex（Claude の should と nit と同じ） | 採る（補正） | binding の候補もこのワークスペースの統括の lease に絞ってから、1件に決まるかを見る。試験は、ほかのワークスペースの lease に段 copying の記録を置き、take が終えることを見る形に直した | (28)（binding の候補が2つの形と、binding の1件がほかのワークスペースの lease の形） |
| close を戻したあとに残る形は、記録の影響が実際より狭い（判断ボードの合わせ直しと台帳への書き込みがワークスペースの全員について止まり、案内された手順では消せない） | should・Claude（Codex の should と同じ） | 採る（記録） | plan の「手当てしない経路」節の項に、影響と戻し方を書き足した。道具が戻す形と、記録を置く子が lease のロックを取る形は、follow-up の候補にする | なし（文書） |
| (28) の close の試験が、2回目の待つ形を見分けない | should・Claude | 採る | ロックのファイルを残して誰も持たない形で、close を lease を書く途中で止め、そのあいだ記録の横のロックが空いていることを見る | (28) |
| 修正版の GATE I1 の結果が無い | should・Codex（Claude の備考と同じ） | 採る | 4回目の直しのあとで GATE I1 をやり直し、結果を書く | — |
| plan と episode の「手順1」は、DJ-3 では手順2（記録の横のロックを取る） | nit・Claude | 採る | 書き直した | なし（文書） |

- 3回目に Codex の指摘を採らなかったのは、指摘に書かれた例を作って確かめ、止まったからだった。確かめたのは例1つで、例が止まった理由（作られている alias を `cd -P` が実体に直す）が、同じ種類のほかの形にも当てはまるかは見ていなかった。4回目に2つのレーンが別々の形を示し、3回目のコードで実際に `.custom.md` が統括のフォルダに書かれた。指摘を採らないと決めるときは、例が止まることではなく、止まる仕組みが指摘の種類全体を覆うことを書く。
- 新しい試験は、直す前のコードで落ちることを確かめた。2回目のコード（`2cae272`）では10項目、3回目のコード（`3bfd6a2`）では4項目が落ち、どれも狙った振る舞いの項目だった。Claude が「直す前のコードでも通る」と指摘した2つの試験（close と take）は、3回目に足したとき、直す前のコードで落ちるかを確かめていなかった。

## I3: Copilot のレビュー（2026-12-11）

PR を ready にして Copilot に1回だけレビューを頼んだ（commit `399ced4` の時点）。行のコメントは2件で、どちらも採った。概要の文には「古い label を戻しうる」という問題も書かれていたが、それに当たる行のコメントは無く、開いている問題は2件と数えられていた。

| 指摘 | 判定 | 直し方 | 試験 |
|---|---|---|---|
| 判断ボードの道具が、段が無い記録や知らない段の記録を「途中でない」と読んで書き続ける。engine はこの形で止まる | 採る（補正） | 段が copying・committed・closed のどれでもない記録は、読めない記録と同じく扱って止まる | `test_merge.py`・`test_ledger.py`（段が無い記録と、段が bogus の記録） |
| 新しい置き場だけが変わった形で、元を閉じる途中（閉じた名前を張ったあと、元を消す前）に落ちると、打ち直しが食い違いとして止まり続ける | 採る（補正） | 閉じた名前と元が同じファイルのとき、新しい置き場が元と同じか、元が記録のハッシュのままなら閉じる（通常の分岐と同じ条件） | `test_supervisor_rename.sh` の (13)（手順8の link と unlink のあいだで落とし、打ち直す） |

- 2件とも、同じ決まりを2か所に書いた箇所の食い違いだった。1件目は engine（bash）と判断ボードの道具（Python）の記録の読み方、2件目は手順8の通常の分岐と、落ちたあとの打ち直しの分岐である。4回の実装SO は、それぞれの側の中の形を見ていて、2か所を並べて比べることはしていなかった。
- 新しい試験は、直す前のコードで落ちることを確かめた。判断ボードの2本はどちらも書き込みを続けて落ち、手順8の項は打ち直しが exit 1 で記録を残して落ちた（そのあとの項が、残った状態で続けて落ちた）。
- 直しが Python のファイルに及ぶので、GATE I1 は直したあとの commit でやり直す。`399ced4` で回していた通しの回は、bash 5 のレーンが終わったところで止めた。そのレーンは、GATE I2 の回と比べて落ちる項目が同じで、件数が変わったのは項目を足した3本（`test_lease.sh`・`test_supervisor_dir.sh`・`test_supervisor_rename.sh`）だけだった。

## I3: 最後の GATE I1（2026-12-11）

Copilot の指摘を直した最後の commit `bc299e4` の写しで、全部の試験を、隔離の包みの中で bash 5 と bash 3.2 の順に回した。実装SO の2回目・3回目・4回目で採った「直したあとの GATE I1 の結果が無い」は、この1回で満たす。

- 両方のレーンで、落ちる試験のファイルと終了コードは GATE I2 の回と同じだった。落ちたのは、包みが原因の3本（`test_launchd_job.sh` の10件・`test_handoff_take.sh` の1件・`test_oe_entry_identity.sh` の1件）と、bash 3.2 だけの `test_oe_recover.sh` の1件（master でも落ちる `printf %q` の形）である。落ちた試験のログの FAIL の行も、lease ID と一時ディレクトリのパスを伏せて比べて同じだった（bash 5 で12行・bash 3.2 で14行）。
- 件数が変わったのは、実装SO と Copilot の指摘で項目を足した3本だけである。`test_lease.sh` は383件から385件、`test_supervisor_dir.sh` は199件から202件、`test_supervisor_rename.sh` は450件から540件になり、どれも全部通った。
- 本物の `~/.claude/state` と作業層の写しは、回す前と後で、写しを取った時刻の行のほかに変わった行が無かった。
- 2回目・3回目・4回目の直しのあとは、全部の試験の回を bash 5 のレーンだけ回し終え、bash 3.2 のレーンは次の直しが入った時点で途中で止めていた。bash 5 のレーンは3回とも、GATE I2 の回と落ちる試験のファイルと終了コードが同じだった。

## closure（2026-12-11）

tier は heavy である。実行中に直しを2回取り消し（close の待つ形と、採らなかった prepare の指摘）、強 SO を意図的に回し、選択肢を比べて棄却した設計判断があり、昇格の候補がある。

### closure gate

- なぜ: `本文: なぜこの作業が始まったか`
- 次の消費者:
  - hub の統括。マージと sync のあとに、自分で `oe register rename --name engine` を打つ（plan の「マージと sync のあとに統括が打つ手順」節）。
  - 統括を役割付きで起こす入口（#722）を作る人。名前を求める判定（decision-727 の決定1）と並べて使う。
  - engine のロック・付け替え・判断ボードの道具を次に直す人。下の「原則」の knowledge item 3件と、plan の「手当てしない経路」節を読む。
- follow-up の行き先:
  - 閉じた lease に段 copying の記録だけが残る形を、道具が戻す形（close が閉じた lease の記録を消す形と、記録を置く子のプロセスが lease のロックを取る形）。行き先は統括への起票の依頼で、起票案を PR #759 の本文の「残っていること」節に書いた。`本文: I3: 実装SO の4回目（2026-12-11）`
  - bash 3.2 の `printf %q` で `test_oe_recover.sh` の1項目が master でも落ちる。行き先は同じく PR の本文の起票案である。`本文: GATE I1-0: 隔離の包みと、変更の前の試験（2026-12-10）`
  - 包みが原因で落ちる3本（`test_launchd_job.sh`・`test_handoff_take.sh` の1項目・`test_oe_entry_identity.sh` の1項目）は追わない。包みの外では起きず、包みは配る物でないためである。`本文: GATE I1-0: 隔離の包みと、変更の前の試験（2026-12-10）`
  - 作業層の `.oe` を symlink にした形は追わない。いま使っている作業層が無いためで、decision-727 の「決めていないこと」に書いた。`本文: I3: 実装SO の3回目（2026-12-11）`
  - 実装SO の4回目の直しと Copilot の指摘の直しは、SO に通していない。追わない。直す前のコードで新しい試験が落ちることを確かめ、4回目の直しは Copilot のレビューにも通した。統括への報告に書く。`本文: I3: 実装SO の4回目（2026-12-11）`
  - Copilot の概要の文にあった「古い label を戻しうる」は追わない。行のコメントが無く、指す箇所が分からないためで（開いている問題は2件と数えられていた）、統括への報告に書く。`本文: I3: Copilot のレビュー（2026-12-11）`
  - 作業用の写しの worktree（`tmp/727-supervisor-rename/` の下の `*-src`）を消すのと、hub の名前の無い統括に `engine` を付ける1回は、統括が行う。子は消さず、打たない。統括への報告に一覧を書く。`本文なし: 子の終わり方の決まり（書面）による`
- 昇格の判定: frontmatter の `promotion` に1件ずつ置いた。理由は下の「昇格の判定の理由」にある。
- status: stable。達成度は「達成」である。2つの目標（役割の決まった統括に名前を必ず付ける・いまいる統括に後から名前を付けられる）は、コードと試験で満たした。hub での実物の1回は、統括がマージと sync のあとに打つ。
- 揮発するパス: 本文が指す `tmp/727-supervisor-rename/`（SO の出力・通しの回の結果）は手元の作業層で、ほかの人は開けない。各回の判定・件数・採否は本文の表と文に写した。
- 観測の書き戻し: brief が名指しした item は `01M8YM0KCXYYD1WYF45GKRNSQS`・`01M6XKTEME9VEC44CMD0NP9N7D`・`01M9B4VDJJR45QXEBPFCSC5G6R`・`01M9BVM67E2MP4QTGB86B7T75C`・`01M5PKRS6WECYZTYFC4WXANW50` の5件で、5件とも1レコードずつ足した（externally_verified が2件、followed が3件）。
- 外部チェック（Step 4）: closure を Codex の1レーン（so-compare・出力は main の作業ツリーの `tmp/727-supervisor-rename/so-closure/`）に、事実・失敗の省略・follow-up の行き先・揮発するパス・ほかの文書への反映の4点で当てた。答えは「直してからなら はい」だった。指摘は5つで、全部直した。事実・失敗節が本文の失敗の多くを項目にしていなかったので、節を書き直した。I1-3 と I1-4 の昇格の候補2件に判定が無かったので、`promotion` に足した。decision-727 の決定3（記録の鍵と置く順序）と決定8（recover は止まらない）と plan の手順2（記録が無いのにロックが取れないときの文）が本文と食い違っていたので、decision と plan を直した。knowledge item `01M9GX90E5ANWHZ8PSEFX9MTJE` が、昇格の判定の言う範囲（持つ時間・落ちたときの扱い）を書いていなかったので、書き足した。直したあとの GATE I1 の結果が無かったので、最後の回の節を足した（`本文: I3: 最後の GATE I1（2026-12-11）`）。直したあとの closure は外部チェックに通していない。揮発するパスの観点の指摘は無かった。
- 認識合わせの抜け: 着手時の確定版に無かった要件は、後から見つからなかった。GATE 3 のあとの直し（`.` で始まる名前を断るなど）は設計の段の直しで、plan の「ゲート3 のあとの変更」節に記録した。

### 昇格の判定の理由

- 付け替えを許す判断（required）: decision-671 の決定1 を改める判断で、owner の答えを含む。この PR の decision-727 と、decision-671 の追補の行に入れた。
- 途中の記録を名前に依らない鍵で先に置く（required）: 置き場を名前で決める案と比べて決めた。decision-727 の決定3 に入れた。
- 既存の関数の使い回し（not-required）: 同じ教訓が、既存の作法を引き写すときの knowledge item（`01KZVHE0KQ5VCX0SXH0F4SM14D`・`01M1272GA8CRXQKQWMF005NHCF`）にある。
- 書き手を重ならせるロック（required）: 検査を重ねる案と比べて決めた。decision-727 の決定3 と根拠（`flock(2)` を選んだ理由）に入れた。
- ロックの持ち方を並べて見る（required）: 設計SO の3回で印を3つ付け、実装でも同じ形を繰り返したので、knowledge item `01M9GX90E5ANWHZ8PSEFX9MTJE` に収穫した。
- 既存の作りを grep する（not-required）: 行動規範の「既存の形に従う」と同じで、新しい判断を含まない。
- 版ごとに plan を commit する（not-required）: 手順の便宜で、覆すのに議論が要らない。
- 包みの基準の回の分け方（not-required）: 決まりは本文の GATE I1-0 節に書いた。包みは配る物でなく、次に包みを作る作業はその節を読めば足りる。
- bash 3.2 の exec（not-required）: 技術の事実で、試験が落ちれば気付く。判断の記録ではない。
- macOS の fd の比べ方と、fd を受け継がせない試験の作り方（not-required）: bash と macOS の振る舞いの事実で、判断の記録ではない。間違えると、その場で試験が落ちて気付く（この単位でも落ちて気付いた）。直した形はコード（`lib/supervisor-dir.sh` のロックの関数）と試験に残っている。
- exec のリダイレクトと、試験を組むときの bash の振る舞い（not-required）: 同じく bash と macOS の事実で、標準エラーを捨てた不具合は試験で見つけ、直した形（`{ exec 8<&-; } 2>/dev/null`）はコードに残っている。knowledge item にしなかったのは、どれも次に同じ形を書いたときに試験が落ちて気付くためで、行動を変える教訓が残らないからである。
- close が記録の無いときにロックを試さない（required）: 待つ形と比べ、既存の verb に拒否を足さない側を選んだ。decision-727 の「棄却した案」と「決めていないこと」に入れた。
- `.oe` を symlink にした形（required）: 実体の側に印を置いて見つける案と比べ、作らないと決めた。decision-727 の「決めていないこと」に入れた。
- 指摘を採らない判断の決め方（required）: knowledge item `01M9GX90D106EXDJXKAEKWQG9V` に収穫した。
- 同じ決まりを2か所に書いたときの試験（required）: knowledge item `01M9GX90FBW0YP7XD7NS5THZ51` に収穫した。

### 事実・失敗

- plan の初版は、古い席の宣言を渡したときに recover も「何も書かずに止まる」と書いていた。コードを読み直し、recover は binding を張り替えてから照らし、止まらずに済んでいない工程として出すと直した。`本文: P2: plan の初版（2026-12-10）`
- P1 で名前を求める入口を数えたとき、`--root` のフラグの経路だけを見て、`oe-lease create --kind supervisor` の経路を見落とした。付け替えの記録を新しい名前のフォルダに置いた初版は、フォルダを作った直後に落ちた形と別の名前で打ち直した形で記録を引けなかった。落ちたあとに実際に打つのが recover であることも見ていなかった。`本文: P2: ゼロベースの代替探索（2026-12-10）`
- 設計SO の1回目: 同じ版で足した決まりどうし（付け替えの中から root を呼ぶ形と、記録があれば root は止まる決まり）を照らさないまま出した。順序を組み直し、既存の関数の使い回しをやめた。`本文: P2: 設計SO の1回目（2026-12-10）`
- 設計SO の2回目: 3版目は止まったあとにどう収束させるかを書いていなかった。`ledger.py` がロックを取らずに追記することを読まずに検査を重ね、`merge.py` の2回の検査も同じ理由で捨てた。`_handoff_matches_lease` の振る舞いを関数の名前から推して書いた。`sandbox-exec` の代わりにしていた事前の検査は代わりにならなかった。`本文: P2: 設計SO の2回目（2026-12-10）`
- 設計SO の3回目: 記録の横のロックを、短く持つ前提の番号のロックの作り方（mkdir と pid）で作っていた。閉じた印が `.oe/` 直下全体を閉じる形になっていた。`本文: P2: 設計SO の3回目（2026-12-10）`
- 設計SO の4回目: engine の中に同じ目的の既存のロック（`lib/launchd-job.sh` の lockf）があるのに grep していなかった。子に fd を渡さない決まりは、ロックが外れるのが早すぎる逆向きを見ていなかった。`本文: P2: 設計SO の4回目（2026-12-10）`
- 設計SO の5回目: 同じ手順の `mv` が既存の lease のロックの中にいることを見ていなかった。判断ボードのロックをファイルに掛けると差し替えられる形と、大文字と小文字を区別しない作業層で別の綴りが同じファイルを指す形が出た。`本文: P2: 設計SO の5回目と、ここで止める判断（2026-12-10）`
- 6版目を commit していなかったので、GATE 3 の条件の差分を作るために6版目を作り直した。`本文: GATE 3 の答え（2026-12-10）`
- 設計SO の6回目: 付け替えが被害を受ける側の形を見ていなかった。lib の関数がロックを試す形が、ロックを持つ verb 自身を阻んでいた。`/dev/fd/<N>` に `-ef` を当てる案はこの環境で偽になった。`本文: GATE 3 の条件: 設計SO の6回目（2026-12-10）`
- 隔離の包みの1回目の基準の回で、置き場を明示して渡したので4本が落ちた。基準の回では、包みが原因の3本と、master でも落ちる `test_oe_recover.sh` の1項目（bash 3.2 だけ）が落ちた。`本文: GATE I1-0: 隔離の包みと、変更の前の試験（2026-12-10）`
- bash 3.2 は `bash -c` の最後のコマンドを exec しないので、子を殺してロックが外れることを見る3本が bash 3.2 だけで落ちた。`本文: I1-1: lib の部品（2026-12-10）`
- 試験の1項目が、子に fd を受け継がせたまま「ほかのプロセス」の形を作っていた。通しの回の1回目は、写しを worktree でないフォルダに取ったので `test_oe_refute.sh` の4件が落ちた。`本文: I1-3: 付け替えの途中と閉じた置き場に気付く処理（2026-12-10）`
- 判断ボードのロックを外す関数が、そのあとのシェルの標準エラーをすべて捨てていた。試験を組むときに、`$(...)` の中の `wait`・背景の関数の `$!`・bash 3.2 の親の pid・macOS の `mktemp -d`・台帳の id の形・手順10 の期待・レーンを同時に回すことで7回つまずいた。`本文: I1-4: 付け替えの verb（2026-12-10）`
- retire の下見の試験で、自己申告の表に項目が無く1件落ちた。`本文: I1-5: 名前を付けたあとのふだんの操作（2026-12-10）`
- 受入の5項目に試験が無かった。足した試験で、名前を続けて付け替えたあとの古いパスが閉じた途中の置き場を指す不具合が見つかった。`本文: GATE I2: 受入の照合（2026-12-11）`
- 実装SO の1回目: close がいつも記録の横のロックを試す直し方を入れて `test_lease.sh` が落ち、戻した。台帳の検査の直しで symlink の別名の項目が落ちた。止まるときの文を変えたのに `test_multi_supervisor.sh` を回さず、2項目が2回目まで落ちたままだった。`本文: I3: 実装SO の1回目（2026-12-11）`・`本文: I3: 実装SO の2回目（2026-12-11）`
- 実装SO の2回目: 止まった付け替えの打ち直しが、binding が張り替わっていても進む形が見つかった。close に記録の横のロックを待って持つ形を入れ、同じ lease の root・take・recover を止める形を作った。`本文: I3: 実装SO の2回目（2026-12-11）`
- 実装SO の3回目: 待って持つ close を戻した。文を変えた項目の期待を直し忘れて1項目が落ちた。Codex の prepare の指摘を、例が止まったことだけを理由に採らなかった。`本文: I3: 実装SO の3回目（2026-12-11）`
- 実装SO の4回目: 3回目に採らなかった prepare の指摘を取り消して直した。3回目に足した close と take の試験が、直す前のコードでも通る形だった。`merge.py --out` に、無いフォルダの `..` と symlink の先の `..` を重ねたパスを渡すと、閉じた置き場の検査をすり抜けた。`本文: I3: 実装SO の4回目（2026-12-11）`
- 実装SO の2回目から4回目は、毎回「直したあとの GATE I1 の結果が無い」と指摘した。2回目・3回目・4回目の直しのあとは、全部の試験の回を bash 5 のレーンだけ回し終え、bash 3.2 のレーンは次の直しが入った時点で途中で止めた。2つの bash の通しの回は、最後の commit で1回にまとめた。`本文: I3: 最後の GATE I1（2026-12-11）`
- 実装SO を4回通しても、bash と Python の記録の読み方の食い違いと、手順8 の通常の分岐と打ち直しの分岐の食い違いが残り、Copilot の1回目のレビューが2件とも見つけた。Copilot の概要の「古い label を戻しうる」には、行のコメントが無かった。`本文: I3: Copilot のレビュー（2026-12-11）`

### 決定と根拠

- 決定・根拠・棄却した案は decision-727 にある。closure で decision-727 に足したのは、close が記録の横のロックを待つ案の棄却と、シェルが落ちた直後の競り合いの形と `.oe` を symlink にした形を「決めていないこと」に入れたこと、帰結の「打ち直すまで止まる」に打ち直しで解けない例外を書いたこと、外部チェックの指摘で決定3 と決定8 を本文に合わせたことである。`本文: I3: 実装SO の3回目（2026-12-11）`

### わかったこと

- `flock(2)` のロックは fd を受け継いだ子も持つので、親のシェルを殺してもロックは子が終わるまで残る。試験でこれを見るには、bash 3.2 でも最後のコマンドを exec する形で子を起こす。`本文: I1-1: lib の部品（2026-12-10）`

### 原則

- 指摘を採らないと決めるときは、例が止まったことでなく、止まった仕組みが種類全体を覆うことで決める（knowledge item `01M9GX90D106EXDJXKAEKWQG9V`）。`本文: I3: 実装SO の4回目（2026-12-11）`
- ロックを足すときは、取る側が断られる向きと、持つあいだ相手を断る向きを、verb ごとに並べて見る（knowledge item `01M9GX90E5ANWHZ8PSEFX9MTJE`）。`本文: I3: 実装SO の3回目（2026-12-11）`
- 同じ決まりを2か所に書いたら、両方に同じ入力の全部の種類を与えて比べる（knowledge item `01M9GX90FBW0YP7XD7NS5THZ51`）。`本文: I3: Copilot のレビュー（2026-12-11）`

### 蒸留シグナル

- decision: decision-727（この PR）と、decision-671 の追補の行。knowledge: 上の3件。skill と rule: なし。`本文なし: closure で判定した`

### 残課題

- 上の follow-up の行き先にすべて書いた。証明できなかったことは、実装SO の4回目の直しと Copilot の指摘の直しを、SO の目で見ていないことである。`本文: I3: Copilot のレビュー（2026-12-11）`

