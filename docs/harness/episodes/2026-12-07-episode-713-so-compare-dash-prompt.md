---
id: "01M98A3XG5T2S31G7PF50XSAWH"
title: "#713 so-compare と arena-compare が - で始まる依頼文を CLI のオプションとして渡す件を直す"
date: 2026-12-07
type: episode
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/713"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "docs/harness/episodes/2026-12-04-episode-686-one-pager-font.md"
    reason: "codex のレーンが依頼文の先頭の -w で起動の時点で止まった記録（この issue のきっかけ）"
tags: [so-compare, arena-compare, cli, argv]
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

昇格の印: Claude Code と Cursor の agent は、`--` のあとでも `-w` で始まる引数を `--worktree` として拾う。CLI に依頼文を引数で渡すほかのツールにも同じ穴がありうる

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
