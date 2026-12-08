---
id: "01M98A3XG5T2S31G7PF50XSAWH"
title: "#713 so-compare と arena-compare が - で始まる依頼文を CLI のオプションとして渡す件を直す"
date: 2026-12-07
type: episode
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/713"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "docs/harness/episodes/2026-12-04-episode-686-one-pager-font.md"
    reason: "codex のレーンが依頼文の先頭の -w で起動の時点で止まった記録（この issue のきっかけ）"
tags: [so-compare, arena-compare, cli, argv]
promotion:
  - subject: "AI エージェントの CLI に任意の依頼文を渡すときは -- に頼らず標準入力で渡す"
    verdict: required
    ref:
      - "本文: 失敗: 3つのレーンに `--` を挟んだが、claude と cursor は実物の CLI で `-w` を拾って止まった（2026-12-07 22:15）"
      - "本文: 発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった（2026-12-07 22:22）"
  - subject: "so-compare は codex を --、claude と cursor を標準入力で渡すように分ける"
    verdict: not-required
    ref: "本文: 判断: claude と cursor のレーンは依頼文を標準入力で渡し、codex のレーンは `--` のまま残す（2026-12-07 22:16）"
  - subject: "claude と cursor へ渡す標準入力を、保存した prompt.txt から $PROMPT の here-string に替える"
    verdict: not-required
    ref: "本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）"
  - subject: "arena-compare のテストを projects/arena-compare/tests/ に置く"
    verdict: not-required
    ref: "本文: Step 2: 直したあとのテストと、実物の CLI での確かめ（2026-12-07 22:19）"
---

# #713 so-compare と arena-compare が - で始まる依頼文を CLI のオプションとして渡す件を直す

## なぜこの作業が始まったか

2026-12-04 の #686 の作業で、closure の外部チェックの依頼文を「-w で渡したワークスペースの …」で書き始めたところ、so-compare の codex のレーンが依頼文をオプションとして読み、`error: unexpected argument '-w' found` で0秒のうちに止まった。so-compare は exit 2（全レーンの失敗）を返し、失敗の案内はタイムアウトやネットワークを指していたので、原因に行き着くまでに時間を使った（`docs/harness/episodes/2026-12-04-episode-686-one-pager-font.md` の「失敗: closure の外部チェックの1回目が、依頼文の先頭の -w で起動の時点で止まった」節）。so-compare は3つのレーンとも、arena-compare も、依頼文を `--` を挟まずに CLI の引数の最後に渡している。

## この単位の入力

- brief: 統括の委譲の書面（gitignored の作業層）。owner が判断ボードで「認識合わせと plan を省いて子に任せる」と決めた小さな直しなので、認識合わせと plan と設計SO は省く。実装SO（弱・Codex 1レーン）と Copilot 1ラウンドとテストは通す。
- scope: `scripts/so-compare.sh` の codex・claude・cursor の3つのレーンと `projects/arena-compare/arena-compare.sh` で、依頼文の前に `--` を挟む。`-` で始まる依頼文が引数の並びで `--` のあとに来ることを、偽の CLI を使うテストで確かめる。`--` を受け付けない CLI があれば、そのレーンだけ別の渡し方にする。
- 境界: so-compare 自身の引数の解析（位置引数の `-` を断る）は変えない。全レーンが失敗したときの案内の文の全体の見直しはしない。配布先の実物を直接編集しない。sync を実行しない。
- 注入された knowledge item: 2件。
  - `01M00KCCHNMFPHP5HAGX2DZ1MK`（陽性対照を自分で組んだ足場で回し、期待した色が出たとき）: 変更前でテストが落ちたら、落ちた理由が依頼文の位置であることを、偽の CLI が記録した引数の並びで確かめてから「テストが効いている」と書く。
  - `01M1272GA8CRXQKQWMF005NHCF`（別の箇所の引数の渡し方を自分のコードへ持ち込むとき）: 1つのレーンで通った渡し方をほかのレーンへ写す前に、そのレーンの CLI が `--` のあとを位置引数として読むかを、実物の CLI で1回ずつ確かめる。

## 作業の記録

### Step 0: worktree を作り、この枠を置いた（2026-12-07 22:12）

- `wt switch --create` で worktree を作ったところ、手元の master（`159dd8a`）から切られ、origin/master（`660bac7`）より1つ古かった。まだ commit が無かったので、`git merge --ff-only origin/master` で最新に進めた。
- 対象の CLI の版: codex-cli 0.172.0・Claude Code 2.1.337・Cursor agent 2026.12.02-8b70b6c。bash は 5.2.37 と `/bin/bash`（3.2）。

### Step 1: so-compare のテストを先に書き、変更前で落ちる理由を引数の並びで確かめた（2026-12-07 22:14）

- `tests/scripts/test_so_compare_dash_prompt.sh` を足した。偽の CLI（codex・claude・agent）が受け取った引数を NUL 区切りで1つずつ記録し、依頼文の位置を照合する。`$*` で記録すると、空白や改行を含む依頼文の区切りが消えるので使わない。入口は `-f` のファイルと標準入力（`-`）の2つを通す（so-compare 自身は位置引数の `-` を断るので、`-` で始まる依頼文がレーンに届く入口はこの2つである）。
- 変更前の so-compare では 20 件中 12 件が落ちた。偽の CLI の記録では、3つのレーンとも依頼文が引数の最後にあり、その直前は codex が `--output-last-message` の値（出力のパス）、claude が `--output-format` の値の `json`、cursor が `--model` の値の `composer-2.5` で、`--` は0個だった。落ちた理由は依頼文の位置であり、偽の CLI や一時ディレクトリの側ではない（knowledge item `01M00KCCHNMFPHP5HAGX2DZ1MK` の教訓を当てた）。
- 偽の CLI は常に成功を返すので、変更前でも so-compare は exit 0 で終わる。このテストが見ているのは引数の並びで、実物の CLI が止まるかどうかは見ていない。実物の CLI での確かめは Step 2 で別に行った。

### 失敗: 3つのレーンに `--` を挟んだが、claude と cursor は実物の CLI で `-w` を拾って止まった（2026-12-07 22:15）

- issue のやることどおり、3つのレーンで依頼文の前に `--` を挟み、偽の CLI のテストは 20 件すべて通った。そのあと、ブランチの so-compare で実物の CLI を1レーンずつ走らせた（依頼文は `-f` で渡した「-w で始まる依頼文の確認です。1+1 の答えを数字1つだけで返してください。」）。
- codex は `--` のあとの依頼文を依頼文として読み、6 秒で `2` と答えた（exit 0・stdout 1 バイト・model_resolved は gpt-6.2-sol）。
- claude は 0 秒で exit 1 になり、stderr は `Error creating worktree: Invalid worktree name: must be 64 characters or fewer (got 346)` だった。cursor は 1 秒で exit 1 になり、stderr は `Error: Invalid --worktree name "で始まる依頼文の確認です。…". Use only letters, numbers, ".", "_", or "-".` だった。どちらも、`--` のあとに置いた依頼文の先頭の `-w` を自分の `--worktree` の短い形として読み、残りを worktree の名前として受け取った。名前として不正だったので worktree は作られていない（`git worktree list` は作業前と同じ8件だった）。
- 依頼文が worktree の名前として正しい形（短い英数字）だったら、claude と cursor は worktree を作ってから動いていたことになる。偽の CLI のテストが通ったことは、実物の CLI がそう読むことを意味しない。knowledge item `01M1272GA8CRXQKQWMF005NHCF` の教訓（1つのレーンで通った渡し方を写す前に、実物の CLI で1回ずつ確かめる）が当たった場面である。
- `--` 自体が効いていないのかを分けるために、git の管理外の一時ディレクトリで `--` のあとに `--version` を置いて走らせた。claude も cursor も版を表示せず、`--version` を依頼文としてモデルに渡し、モデルが版を答えた。したがって `--` は効いていて、`-w`（`--worktree`）だけが `--` より前に別に拾われている見込みである。CLI のソースは読んでいないので、どの段で拾っているかは推測である。
- 同じ一時ディレクトリで、`-w` で始まる依頼文を標準入力から渡す（引数には依頼文を置かない）と、claude も cursor も依頼文を依頼文として読み、`2` と答えた（どちらも exit 0）。

昇格の印: Claude Code と Cursor の agent は、`--` のあとでも `-w` で始まる引数を `--worktree` として拾うことがある（拾うかどうかは版や時によって変わった。「発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった」節のあとで「拾う」から直した）。CLI に依頼文を引数で渡すほかのツールにも同じ穴がありうる

### 判断: claude と cursor のレーンは依頼文を標準入力で渡し、codex のレーンは `--` のまま残す（2026-12-07 22:16）

- 採った形: codex のレーンは `--` を挟んで引数で渡す（実物の CLI で通った）。claude と cursor のレーンは、引数に依頼文を置かず、so-compare が保存した `prompt.txt` を標準入力として渡す。`prompt.txt` は組み立て終わった依頼文に改行を1つ足しただけのもので、so-compare の注釈も「レーンへ渡るのはこのファイルの内容」としている。UTF-8 の検査もこのファイルに掛かっているので、検査したものと渡すものが一致する。
- codex を標準入力に変えなかった理由: codex のレーンは標準入力を `/dev/null` に固定している（#352）。codex exec は標準入力が端末でないと読みに行き、終わりの来ないパイプでは上限まで待つからである。codex は `--` で通ったので、標準入力の固定を崩す理由が無い。
- claude と cursor を標準入力にしたときに #352 の待ちが起きない理由: 標準入力をファイルから与えるので、読み終わりが必ず来る。これまで claude と cursor のレーンは so-compare の標準入力をそのまま受け継いでいたので、#352 の注釈が「実測を取ってから判断する」として残していた待ちの心配も、この形で無くなる。
- 退けた案:
  - 3つのレーンとも `--` だけで済ませる。claude と cursor が実物の CLI で止まったので退けた。
  - 依頼文の先頭が `-` のときだけ、改行などの1文字を前に足して引数で渡す。依頼文の中身を変えるうえ、CLI がどの形を拾うかに合わせた回避になり、拾う形が増えれば同じことが起きるので退けた。
  - so-compare が `-` で始まる依頼文を断る。issue の「やらないこと」（so-compare 自身の引数の解析は変えない）の趣旨から外れ、`-f` や標準入力で正しく渡した依頼文を使えなくするので退けた。
- arena-compare は cursor の agent を呼ぶので、cursor のレーンと同じく標準入力で渡す。

### Step 2: 直したあとのテストと、実物の CLI での確かめ（2026-12-07 22:19）

- so-compare のテストの契約を、codex は「依頼文の直前が `--` で、依頼文が引数の最後」、claude と cursor は「依頼文が引数のどこにも無く、標準入力の内容が `prompt.txt` と同じ」に改めた。変更前の so-compare（origin/master の版を一時ディレクトリに置いて走らせた）では 20 件中 16 件が落ちた。落ちた項目は、codex が `--` 無し、claude と cursor が「依頼文が引数に1つある」「標準入力が空」で、どれも依頼文の位置による。変更後は 20 件すべて通った。
- arena-compare には既存のテストが無かった。issue の完了の条件が arena-compare にも偽の CLI のテストを求めているので足した。置き場は `tests/README.md` の決まり（`projects/` の下のツールキットのテストは `projects/<name>/tests/` に置く）に従い、`projects/arena-compare/tests/test_arena_compare_dash_prompt.sh` にした。変更前の arena-compare では 3 件中 2 件が落ち（プロンプトが引数に1つある・標準入力が空）、変更後は 3 件すべて通った。
- so-compare の振る舞いが変わったので、`SO_COMPARE_VERSION` を `2026-11-08b` から `2026-12-07` に上げ、`tests/scripts/test_so_compare_version.sh` の固定のハッシュを更新した（そのテストの注釈の手順どおり）。
- ブランチの so-compare で、実物の CLI を1レーンずつ走らせた（`-f` で「-w で始まる依頼文の確認です。1+1 の答えを数字1つだけで返してください。」を渡した。3つのレーンを並べて裏で走らせた）。結果は次のとおりで、どれも起動の時点で止まらなかった。

| レーン | so-compare の終了 | レーンの終了と状態 | 所要 | 回答の大きさ | CLI の版 |
|---|---|---|---|---|---|
| codex | 0 | exit 0・success | 8 秒 | 1 バイト（`2`） | codex-cli 0.172.0 |
| claude | 0 | exit 0・success | 6 秒 | 2 バイト（`2`） | Claude Code 2.1.337 |
| cursor | 0 | exit 0・success | 23 秒 | 2662 バイト（結論は `2`） | agent 2026.12.04-3564be9 |

- worktree の数は走らせる前と後で同じだった。

### 発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった（2026-12-07 22:22）

- cursor の agent の版が、22:15 の 2026.12.02 から 2026.12.04 に変わっていた。`~/.local/bin/agent` のリンクは 22:15:18 に切り替わっており、失敗した実行の最中に agent が自分で更新したと見られる。新しい版で、git の管理外の一時ディレクトリから `--` のあとに `-w` で始まる依頼文を置いて走らせると、依頼文として読んで `2` と答えた。
- claude は 2026-12-05 から同じ実行ファイル（2.1.337）のままである。同じ形で走らせ直すと、`-w` を拾わずに `2` と答えた。22:15 と同じ条件に寄せるため、3つのレーンに `--` を挟んだ中間の so-compare を一時ファイルに作り、同じ依頼文のファイル・同じ作業ディレクトリ（この worktree）で、1本だけ前で走らせた回と、3本を並べて裏で走らせた回の2回を試したが、どちらも exit 0 で返った。git の一時リポジトリの中でも、1行の依頼文でも複数行の依頼文でも拾わなかった。
- 同じ版の claude が、22:15 には `--` のあとの `-w` を拾い、そのあとの5回は拾わなかった。違いの原因は分からない。CLI のソースは読んでおらず、サーバーから届く設定で振る舞いが変わる可能性などは推測の域を出ない。原因はこの単位では追わないことにした。走らせ直しを5回重ねても新しい手がかりが出ず、どちらの答えでも下の判断は変わらないからである。
- 判断（「判断: claude と cursor のレーンは依頼文を標準入力で渡し、codex のレーンは `--` のまま残す」節）は保った。理由を次のように改める。claude と cursor は `--` のあとの `-w` を「拾う」のではなく「拾うことがあった」。拾うかどうかが版や時によって変わるので、`--` に頼ると、今日通っても明日止まりうる。標準入力なら CLI が引数をどう読むかに左右されない。注釈とテストの文も「拾うことがあった」に直した。
- 標準入力に変えたことで新しく生まれる心配は、大きな依頼文が途中で切れることである。約 73KB の依頼文の最後の行に合言葉を置き、標準入力から渡して合言葉を返させると、claude（haiku）も agent（composer-2.5）も正しく返した。

昇格の印: 同じ版の CLI でも、引数の読み方が時によって変わることがあった。実物の CLI で1回通ったことは、次も通ることを意味しない

### Step 3: arena-compare の実物での確かめと、既存のテスト・shellcheck（2026-12-07 22:27）

- ブランチの arena-compare を、実物の agent（2026.12.04-3564be9・composer-2.5）で、`-f` で「-w で始まる依頼文の確認です。…」を渡して走らせた。新しいチャットの回は exit 0・11 秒・326 バイトで、答えは `2` だった。続けて `--resume-from` で同じチャットに「-w で始まる続きの依頼文です。さっきの答えに 1 を足した数を…」を渡した回は exit 0・8 秒・208 バイトで、答えは `3` だった。続きのチャットでは `--mode` を付けない分岐を通るので、こちらも1回確かめた。
- so-compare と arena-compare を呼ぶテストを、bash 5.2.37 と `/bin/bash`（3.2.57）で走らせた。3.2 の回は、`/bin/bash` を指す `bash` だけを置いた一時のディレクトリを PATH の先頭に足し、テストの中から起動する `bash` も 3.2 になるようにした。件数の行は両方で同じだった。

| テスト | bash 5 | bash 3.2 |
|---|---|---|
| `tests/scripts/test_so_compare_dash_prompt.sh`（足した） | pass=20 fail=0 | pass=20 fail=0 |
| `tests/scripts/test_so_compare_input_rejection.sh` | pass=120 fail=0 | pass=120 fail=0 |
| `tests/scripts/test_so_compare_read_only.sh` | pass=14 fail=0 | pass=14 fail=0 |
| `tests/scripts/test_so_compare_tool_status.sh` | PASS=66 FAIL=0 | PASS=66 FAIL=0 |
| `tests/scripts/test_so_compare_version.sh` | pass=4 fail=0 | pass=4 fail=0 |
| `projects/arena-compare/tests/test_arena_compare_dash_prompt.sh`（足した） | pass=3 fail=0 | pass=3 fail=0 |

- engine のテストのうち so-compare の名前が出てくるもの（`test_oe_refute.sh`・`test_oe_review.sh`・`test_oe_lane_explain.sh`）は、so-compare 自体を偽物に差し替えているか、so-compare を走らせないので、この変更の影響を受けない。走らせていない。
- `shellcheck -x -P SCRIPTDIR` は、触った5つのシェルスクリプト（so-compare・arena-compare・足した2本のテスト・バージョンのテスト）で警告0だった。`bash -n` と `/bin/bash -n` も so-compare と arena-compare で通った。
- 途中で注釈を直したので、バージョンのテストの固定のハッシュを2回更新した（1回目のあとに注釈を直し、バージョンのテストが1件落ちたため）。

### Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）

- commit fa4d913 の差分を、配布済みの so-compare（変更前の版 2026-11-08b）の codex のレーンに見てもらった。依頼文は「ワークスペース（so-compare の -w で渡したもの）の …」で始め、`-` で始めていない。codex は gpt-6.2-sol で、153 秒・exit 0・回答 9325 バイトで返った。検証してほしい点は6つ（依頼文が引数に残る経路・`prompt.txt` の前提が崩れる経路・arena-compare の here-string の bash 3.2 での動き・テストの穴・渡し方の分け方・ドキュメントのずれ）で、指摘は「直さないとまずい」2件、「直したほうがよい」4件だった。
- 採否は次のとおりである。

| 指摘 | 重さ | 採否 | 理由と直したこと |
|---|---|---|---|
| 同じ出力先を使う実行が重なると、claude と cursor が別の実行の `prompt.txt` を受け取りうる。`prompt.txt` が消えるとリダイレクトで止まり、古い出力が残りうる | まずい | 採る | 変更前は `$PROMPT` を直接渡していたので、この依存はこの変更が持ち込んだものである。claude と cursor のレーンは `<<< "$PROMPT"`（here-string）で渡すように替えた。here-string は末尾に改行を1つ付けるので、`prompt.txt` と同じバイト列になる |
| arena-compare を bash 3.2 で続きのチャットにすると、`set -u` の下で空の配列 `effective_mode_args` の展開が `unbound variable` で止まる（`--mode agent` の新しいチャットも同じ） | まずい | 採らない（範囲外として報告する） | 変更前からある不具合で、`-` で始まるプロンプトとは関係しない。直すには配列の展開の書き方を変える必要があり、この issue の範囲を超える。報告と PR の「範囲外」に書く |
| 出力先を使い回すと、今回選んでいないレーンの古い meta の `timeout_empty` でリトライが走る | よい | 採らない | 変更前からある挙動で、この変更とは関係しない。follow-up の候補として下に残す |
| テストが依頼文の1行目しか比べておらず、送った内容と保存した内容の両方の後ろが欠けても通る。arena の偽の CLI は常に成功する。続きのチャットの `--resume` と `--mode` を見ていない。codex の標準入力が空であることも見られる | よい | 一部を採る | 採った: codex の引数の依頼文を `prompt.txt` と全文で比べる。`prompt.txt` の1行目が依頼文で、最後の行が読み取り専用の制約の最後の行であることを独立に見る（後ろの欠けを捕まえる）。arena は標準入力と保存した `prompt.txt` を `-f` のファイルと全文で比べる。採らなかった: レーンの meta の終了コード（so-compare の exit 0 は全レーンの成功を意味するので、すでに見ている）。続きのチャットのテスト（上の bash 3.2 の不具合で落ちるので、範囲外の直しが要る）。codex の標準入力が空であること（初回のレーンは裏で起動されるので、`< /dev/null` を外しても標準入力は空になり、戻しても落ちない検査になる） |
| 「これまで claude と cursor は so-compare の標準入力を受け継いでいた」は、同期で呼ぶリトライだけに当てはまる。初回は `run_* &` なので標準入力は空になる。`prompt.txt` が FIFO だと開く時点で待ち、`timeout` の外になる。最初の昇格の印は「拾うことがあった」が正確 | よい | 採る | 確かめると、初回のレーンは `run_codex &` などで裏で起動し、リトライは `"run_${tool}" "$retry_timeout" 2` で同期で呼んでいた。「判断: claude と cursor のレーンは依頼文を標準入力で渡し、codex のレーンは `--` のまま残す」節の3つ目の項目はこの点で不正確だったので、ここで「受け継いでいたのはリトライのときだけ」と改める。FIFO の件は here-string に替えたので当たらなくなった。so-compare の注釈も直し、最初の昇格の印の文も「拾うことがある」に直した |
| arena-compare は `prompt.txt` を `echo` で保存するので、プロンプトがちょうど `-n` だと保存した内容と送った内容が食い違う。`--dry-run` の表示の `< (…)` は bash のコマンドとして正しくない | よい | 採る | 保存を `printf '%s\n'` に替えた（so-compare は同じ理由で前に替えている）。`--dry-run` はコマンドの行と、標準入力に何を渡すかの行を分けて表示するようにした |

- 「判断: claude と cursor のレーンは依頼文を標準入力で渡し、codex のレーンは `--` のまま残す」節の「`prompt.txt` を標準入力として渡す」は、上の1件目で here-string に替えた。標準入力で渡すという判断は変えていない。実装SO も「3つとも `--` に統一する根拠は、claude と cursor の失敗記録がある以上、足りない」として、分け方は妥当と答えた。
- 直したあとのテストの件数は次のとおりで、bash 5 と bash 3.2 で同じだった。ほかの so-compare のテスト（input_rejection 120・read_only 14・tool_status 66・version 4）は Step 3 と同じ件数で通った。

| テスト | 変更前のスクリプト | 変更後の bash 5 | 変更後の bash 3.2 |
|---|---|---|---|
| `tests/scripts/test_so_compare_dash_prompt.sh` | pass=10 fail=16 | pass=26 fail=0 | pass=26 fail=0 |
| `projects/arena-compare/tests/test_arena_compare_dash_prompt.sh` | pass=2 fail=3 | pass=5 fail=0 | pass=5 fail=0 |

- 変更前で落ちた項目は、どれも依頼文の位置によるもの（codex に `--` が無い・claude と cursor と arena で依頼文が引数にあり標準入力が空）だった。足した「`prompt.txt` が揃っている」の項目と、arena の「保存した `prompt.txt` が同じ」の項目は、変更前でも通る（この依頼文では保存は正しく行われていた）。
- 最後の形のコードで、実物の CLI での確かめをもう1回走らせた。どれも起動の時点で止まらなかった。worktree の数は走らせる前と後で同じだった（ほかのセッションが worktree を増やしていたので、作業の初めの8件からは変わっている）。

| 対象 | 終了 | 所要 | 回答の大きさ | CLI の版 |
|---|---|---|---|---|
| so-compare の codex のレーン | so-compare 0・レーン exit 0・success | 8 秒 | 1 バイト（`2`） | codex-cli 0.172.0 |
| so-compare の claude のレーン | so-compare 0・レーン exit 0・success | 7 秒 | 2 バイト（`2`） | Claude Code 2.1.337 |
| so-compare の cursor のレーン | so-compare 0・レーン exit 0・success | 30 秒 | 2504 バイト（結論は `2`） | agent 2026.12.04-3564be9 |
| arena-compare の新しいチャット | exit 0 | 9 秒 | 496 バイト | agent 2026.12.04-3564be9 |
| arena-compare の続きのチャット（`--resume-from`） | exit 0 | 7 秒 | 2 バイト（`3`） | agent 2026.12.04-3564be9 |

### Step 5: draft PR を作り、Copilot にレビューを頼んだ（2026-12-07 22:33）

- commit の前に差分を、push の前に2つの commit の本文を確かめ、ほかのリポジトリの名前や社名が入っていないことを見た。origin/master は作業の初めから進んでいなかったので、取り込みは要らなかった。
- draft PR #728 を作った（本文は `Refs #713`）。
- `gh pr edit 728 --add-reviewer @copilot` で Copilot に頼んだ。REST の `requested_reviewers` は空のままだったが、timeline に `review_requested Copilot` が出たので、依頼は届いている。
- `SO_COMPARE_VERSION` は、同じ日に so-compare を2つの commit で変えたが `2026-12-07` のまま1回だけ上げた。バージョンは配布された版の印で、2つの commit は同じ PR で1つの版として入るからである。

### Step 6: Copilot のレビュー（2026-12-07 22:37）

- 依頼から約3分で、Copilot（`copilot-pull-request-reviewer`）が a94509f にレビューを付けた。総評は「Approval recommended」「No open issues」で、行コメントは0件だった。
- 未返信のスレッドは0件で、直すものも返信するものも無い。再レビューは頼まない（brief の決まり）。

## Closure（2026-12-07 22:37）

### tier の判定

heavy である。作業の途中で方針が変わった（`` 本文: 失敗: 3つのレーンに `--` を挟んだが、claude と cursor は実物の CLI で `-w` を拾って止まった（2026-12-07 22:15） ``）。品質ゲートとして実装SO を明示的に起動した（`本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）`）。選択肢を比べて棄却した判断がある（`` 本文: 判断: claude と cursor のレーンは依頼文を標準入力で渡し、codex のレーンは `--` のまま残す（2026-12-07 22:16） ``）。negative knowledge の収穫がある。

### closure gate checklist

- Context: `本文: なぜこの作業が始まったか` に、#686 の作業で codex のレーンが依頼文の先頭の `-w` で0秒で止まったことと、3つのレーンと arena-compare が `--` 無しで渡していたことを書いた。
- 次の消費者: (1) PR #728 を見てマージを決める owner と統括。(2) so-compare か arena-compare の、依頼文の渡し方を次に触る人。so-compare の `run_claude` の注釈が理由を持ち、この episode が経緯を持つ。(3) 収穫した knowledge item を注入される将来の作業。
- follow-up routing:
  - arena-compare を bash 3.2 で続きのチャット（`--resume-from`）か `--mode agent` の新しいチャットにすると `unbound variable` で止まる件（変更前から）→ 統括への報告の「範囲外で見つけたこと」に載せ、起票するかは統括が決める。PR 本文の「範囲外」にも書いた（`本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）`）。
  - arena-compare の続きのチャットで、プロンプトが標準入力で渡ることを見るテストを足さなかった件 → 上の bash 3.2 の不具合と一緒に直す。続きのチャットは bash 3.2 で落ちるので、テストを足すと3.2の回が赤くなる。上の件を起票するなら、その issue でテストも足す（統括への報告に一緒に書く）。実物の CLI では続きのチャットを1回走らせて止まらないことを確かめた（`本文: Step 3: arena-compare の実物での確かめと、既存のテスト・shellcheck（2026-12-07 22:27）`）。
  - so-compare の出力先を使い回すと、今回選んでいないレーンの古い meta でリトライが走る件（変更前から）→ 同じく統括への報告に載せ、起票するかは統括が決める。PR 本文の「範囲外」にも書いた（`本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）`）。
  - 同じ版の claude が `--` のあとの `-w` を拾ったり拾わなかったりした原因 → 追わない。標準入力に替えたので、この変更はどちらでも成り立つ。原因を確かめるには CLI のソースか、拾った回の再現が要る（`本文: 発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった（2026-12-07 22:22）`）。
  - arena-compare の、プロンプトの長さを表示する2か所に `echo "$PROMPT"` が残る件 → 追わない。表示だけで、プロンプトがちょうど `-n` などのときに長さを誤るだけである。渡す内容と保存した内容は直した（`本文なし: 実装SO の指摘のうち保存の行だけを直したときに、表示の行を残すと決めたことを本文に書いていなかった`）。
  - 全レーンが失敗したときの案内に、依頼文の先頭の `-` を挙げない件 → 追わない。issue の「やらないこと」であり、この変更で `-` で始まる依頼文そのものが止まらなくなった（`本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）` の最後の表）。
  - 既存の knowledge item `01M5F0CNDDWCSXA3N09C98Z1AD`（`claude -p` をループから起動するときの注意）が「標準入力は `</dev/null` にし、依頼文は引数だけで渡す」と勧めていて、任意の依頼文を渡すときには今回収穫した item と勧めが食い違う → この PR では直さず、統括への報告に載せる。2つの item の芯（呼び出し元の標準入力を受け継がせない）は同じで、here-string はその両方を満たす。新しい item からは古い item を指したが、古い item の本文を直すのは knowledge の `control`（改訂と退役を別の PR で決める工程）に当たる（`本文なし: closure の外部チェックで見つかった`）。
  - ほかの文書への影響（back-propagation）→ 無し。`canonical/skills/so-compare/SKILL.md` と `projects/arena-compare/README.md` に、依頼文を引数で渡すことに頼った記述は無かった。実装SO も同じ2つを見て、無効になった呼び出し例は無いと答えた（`本文なし: ドキュメントを grep した結果と実装SO のこの点の回答を本文に書いていなかった`）。
- 昇格の判定: frontmatter の `promotion` に4件を置いた。理由は次の節に書く。
- status: draft から stable にする。達成度は「達成」である。issue の完了の条件の2つ（`-f` で `-w` で始まる依頼文を渡したとき3つのレーンと arena-compare が起動の時点で止まらない・既存のテストが通る）を、偽の CLI のテストと実物の CLI の両方で満たした（`本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）` の最後の表と、テストの件数の表）。
- evidence anchor: 実物の CLI の実行と SO の出力は一時ディレクトリに置いたので、終了の状態・所要・回答の大きさ・CLI の版・SO の指摘と採否を本文の表へ写した。本文に一時ディレクトリのパスは書いていない。
- SO の証跡: 実装SO の要約と採否は `本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）`。closure の外部チェックの結果は下の「外部チェック」節に書く。出力のパスは一時ディレクトリなので書かない。
- 観測の書き戻し: brief に注入された item は `01M00KCCHNMFPHP5HAGX2DZ1MK` と `01M1272GA8CRXQKQWMF005NHCF` の2件で、どちらにも `#713`・`followed` のレコードを1件ずつ足した。`01M00KCCHNMFPHP5HAGX2DZ1MK` は、変更前に当てて落ちた理由を偽の CLI の記録で確かめたこと（`本文: Step 1: so-compare のテストを先に書き、変更前で落ちる理由を引数の並びで確かめた（2026-12-07 22:14）`）、`01M1272GA8CRXQKQWMF005NHCF` は、codex で通った `--` を写したあと実物の CLI で1レーンずつ走らせ、渡し方を変えたこと（`` 本文: 失敗: 3つのレーンに `--` を挟んだが、claude と cursor は実物の CLI で `-w` を拾って止まった（2026-12-07 22:15） ``）が根拠である。
- 認識合わせの抜け: 認識合わせは owner の指示で省いたので、確定版のコメントは無い。issue 本文の前提（`--` で足りる）は外れたが、issue 本文が「受け付けない CLI があれば、そのレーンだけ別の渡し方にする」と見込んでいたので、固定の問いなどへ足すものは無い。

### 昇格の判定

- AI エージェントの CLI に任意の依頼文を渡すときは `--` に頼らず標準入力で渡す → `required`。置き場は型付き knowledge store で、`docs/harness/knowledge/items/01M98BE25C5ZZ6TFMECBEXWJ2T.md` として収穫した（下の「蒸留シグナル」）。本文の2つの印（`` 本文: 失敗: 3つのレーンに `--` を挟んだが、claude と cursor は実物の CLI で `-w` を拾って止まった（2026-12-07 22:15） `` と `本文: 発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった（2026-12-07 22:22）`）は同じ教訓を指すので1件にまとめた。非自明（`--` は守られる約束と考えやすい）・再発しうる（ハブには依頼文を CLI に渡す道具が複数ある）・行動を変える（渡し方を選ぶ）の3つを満たし、既存の item（引数の長さを理由に標準入力を勧めるもの・`claude -p` が標準入力を読むことの注意）とは中身が違う。
- so-compare は codex を `--`、claude と cursor を標準入力で渡すように分ける → `not-required`。理由は so-compare の `run_codex` と `run_claude` の注釈に、仕組みのすぐ隣に書いた。覆すのに要るのは議論ではなく確認（各 CLI が `--` と標準入力をどう読むかを実物で見る）で、Q2 に当たらない。参照した材料は `` 本文: 判断: claude と cursor のレーンは依頼文を標準入力で渡し、codex のレーンは `--` のまま残す（2026-12-07 22:16） `` と、実装SO の「分け方は妥当」という回答。
- claude と cursor へ渡す標準入力を、保存した prompt.txt から `$PROMPT` の here-string に替える → `not-required`。共有のファイルに頼ると重なった実行で別の依頼文が届くという機械的な理由で、注釈に書いた。knowledge item の「次にどうするか」にも同じ趣旨を入れた。参照した材料は `本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）`。
- arena-compare のテストを `projects/arena-compare/tests/` に置く → `not-required`。`tests/README.md` の決まり（`projects/` の下のツールキットのテストは `projects/<name>/tests/` に置く）をそのまま当てただけで、複数の解釈は無かった（Q1 に当たらない）。参照した材料は `本文: Step 2: 直したあとのテストと、実物の CLI での確かめ（2026-12-07 22:19）`。

### 事実・失敗

- issue のやることどおり `--` を挟んだが、claude と cursor は実物の CLI で止まった。偽の CLI のテストは緑だった（`` 本文: 失敗: 3つのレーンに `--` を挟んだが、claude と cursor は実物の CLI で `-w` を拾って止まった（2026-12-07 22:15） ``）。
- その失敗は、走らせ直すと再現しなかった。agent は失敗した実行の最中に自分で更新していた（`本文: 発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった（2026-12-07 22:22）`）。
- 最初の直し（保存した prompt.txt を標準入力に渡す）は、変更前に無かった「共有のファイルへの依存」を持ち込んでいた。実装SO が見つけ、here-string に替えた。episode に書いた「これまで claude と cursor は呼び出し元の標準入力を受け継いでいた」も、同期のリトライだけに当てはまる不正確な記述だった（`本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）`）。
- バージョンのテストの固定のハッシュを、注釈を直す前に更新してしまい、2回更新した（`本文: Step 3: arena-compare の実物での確かめと、既存のテスト・shellcheck（2026-12-07 22:27）`）。
- `wt switch --create` が手元の古い master から worktree を切った（`本文: Step 0: worktree を作り、この枠を置いた（2026-12-07 22:12）`）。

### 決定と根拠

- codex は `--`、claude と cursor は標準入力。棄却した案は「3つとも `--`」「先頭に1文字足す」「`-` で始まる依頼文を断る」の3つ（`` 本文: 判断: claude と cursor のレーンは依頼文を標準入力で渡し、codex のレーンは `--` のまま残す（2026-12-07 22:16） ``）。理由は、失敗が再現しなかったあとで「拾うことがある」に改めた（`本文: 発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった（2026-12-07 22:22）`）。
- 標準入力の出どころを here-string にした（`本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）`）。
- 実装SO の指摘6件のうち、変更前からある不具合2件は直さず範囲外として報告に回した（`本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）`）。

### わかったこと

- claude と agent は、`--` のあとの `--version` を依頼文として渡す。`--` そのものは効いていて、`-w` だけを別の段で拾うことがある（推測。`` 本文: 失敗: 3つのレーンに `--` を挟んだが、claude と cursor は実物の CLI で `-w` を拾って止まった（2026-12-07 22:15） ``）。
- claude（2.1.337）と agent（2026.12.04）は、約 73KB の依頼文を標準入力から最後まで読む（`本文: 発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった（2026-12-07 22:22）`）。
- so-compare の初回のレーンは裏で起動されるので標準入力は空になり、呼び出し元の標準入力を受け継ぐのは同期で呼ぶリトライだけである（`本文: Step 4: 実装SO（弱・Codex 1レーン）と採否（2026-12-07 22:31）`）。

### 原則

- 「依頼文は `--` でなく標準入力で渡す」を knowledge item `01M98BE25C5ZZ6TFMECBEXWJ2T` に収穫した（`本文: 発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった（2026-12-07 22:22）`）。

### 蒸留シグナル

- knowledge store: `docs/harness/knowledge/items/01M98BE25C5ZZ6TFMECBEXWJ2T.md`（`validate-knowledge` を通した・この PR に入れる）。根拠は `` 本文: 失敗: 3つのレーンに `--` を挟んだが、claude と cursor は実物の CLI で `-w` を拾って止まった（2026-12-07 22:15） ``。
- Decision・skill・rule: なし。理由は上の「昇格の判定」（`` 本文: 判断: claude と cursor のレーンは依頼文を標準入力で渡し、codex のレーンは `--` のまま残す（2026-12-07 22:16） ``）。

### 残課題

- 上の follow-up routing の8件がすべてである。証明できなかったこととして、同じ版の claude が `-w` を拾った回と拾わなかった回の違いは分かっていない（`本文: 発見: 22:15 の claude と cursor の失敗は、走らせ直すと再現しなかった（2026-12-07 22:22）`）。

### 外部チェック（2026-12-07 22:44）

- `so-compare --codex-only`（gpt-6.2-sol・codex-cli 0.172.0・exit 0・約4分）で、この Closure 節を4つの観点（失敗の選択的な省略・follow-up の行き先・消える場所への参照・ほかの文書への反映漏れ）で確かめた。出力は一時ディレクトリに置いたので、要点と採否をここに写す。

| 観点 | 指摘 | 採否 | 理由と直したこと |
|---|---|---|---|
| 失敗の選択的な省略 | 変更前のコードに当てて落ちたテストの件数（so-compare 26件中16件、arena-compare 5件中3件など）が「事実・失敗」に無い | 採らない | テストが効いていることを確かめるために、わざと変更前に当てて赤くした結果で、作業の失敗ではない。結果は `本文: Step 1: so-compare のテストを先に書き、変更前で落ちる理由を引数の並びで確かめた（2026-12-07 22:14）` と `本文: Step 2: 直したあとのテストと、実物の CLI での確かめ（2026-12-07 22:19）` にある |
| follow-up の行き先 | arena-compare の bash 3.2 の不具合は `--mode agent` の新しいチャットにも及ぶのに、routing は続きのチャットだけを書いている。続きのチャットのテストを足さなかったことが routing に無い | 採る | routing の文に `--mode agent` を足し、続きのチャットのテストを足さなかった件を1行足した |
| 消える場所への参照 | Closure が「外部チェック」節を指しているのに、その節が無い | 採る | この節を書いた |
| ほかの文書への反映漏れ | 既存の knowledge item `01M5F0CNDDWCSXA3N09C98Z1AD` が「依頼文は引数だけで渡す」と勧めていて、今回収穫した item と食い違う。so-compare の SKILL.md と arena-compare の README に食い違いは無い | 採る（行き先を付ける） | 古い item の本文は直さず、routing に1行足して統括への報告に載せる |
