---
id: "01M9D7E9D2WYZT8ATNGNA68MTG"
title: "#744 判断ボードのスキルに、MCP の Artifact のツールで公開と読み取りをする手順を足す"
date: 2026-12-09
type: episode
status: in-development
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/744"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/744#issuecomment-7548600432"
    reason: "着手時の認識合わせの確定版（2026-12-09・深掘りなし）。この単位はこれを前提にする"
  - type: reference
    ref: "projects/orchestration-engine/docs/plans/2026-12-09-plan-744-board-mcp-tools.md"
    reason: "この単位の plan"
tags: [orchestration, judgment-board, html-one-pager, artifact, mcp]
---

# #744 判断ボードのスキルに、MCP の Artifact のツールで公開と読み取りをする手順を足す

## なぜこの作業が始まったか

2026-12-09 に CLI のセッションで2人目の統括（artifact-viewer）を立てて判断ボードを出し直したとき、`judgment-board-flow` と `html-one-pager` が名指すツール（Artifact のツールの `read`・`ArtifactData` の `list`）がセッションに無く、統括が claude-artifacts の MCP のツールへ手で読み替えた（#722 の確かめ）。その読み替えをスキルの文に入れる。

## P1: 着手（2026-12-09）

- 統括 artifact-viewer の3代目から委譲を受けた。認識合わせの確定版は `issue-intake` の「既存の認識合わせのコメントを調べる」節の手順で確かめた（最後の行が `confirmed`・見出し4・URL が書面と一致）。
- worktree `fix/#744_board_mcp_tools` を master `194ea57` から作った。
- 採用した knowledge item は4件（書面の negative knowledge の欄）。環境で手順を分けるときは見分け方を同じ文に書く・ツールが無いと書く前に別の経路を試す・載せる呼び方の例は載せる形のまま1回で通す・文字列の検査の受入は一部を戻した写しでも落ちることを見る。

## P1: 組み込みのツールがある環境はどれか（2026-12-09）

確定版の「issue に書いていないが要ること」の4つ目（「組み込みのツールがある環境」がどれかを確かめる）を、手元の会話の記録で確かめた。`~/.claude/projects/` の下の会話の記録（30日で消えるので、見えるのは11月の始めから）から、組み込みのツール（`Artifact`・`ArtifactData`）と claude-artifacts の MCP のツール（`mcp__claude-artifacts__*`）の呼び出しを、日ごとに Claude Code の版で数えた。数え方は、会話の記録の各行を JSON として読み、`message.content` の中の `type` が `tool_use` の要素の `name` を見て、行の `timestamp` の日付と `version` ごとに数えるものである。

- 組み込みのツールは、CLI の 2.1.311〜2.1.333 の会話で使われていた（呼び出し 1262 回・43 の会話の記録）。最後は 2026-12-07 で、2.1.332 で始めた会話が続いていたものである。
- 2.1.334（2026-12-03）より新しい版の会話には、組み込みのツールの呼び出しが1回も無い。MCP のツールだけである。
- 11月には、同じ時期に MCP のツールの呼び出しもある（2.1.314・2.1.318 など）。両方があった時期がある。
- この会話は 2.1.340 で、ツールの一覧に `Artifact` と `ArtifactData` は無い。MCP のツールは、`get_artifact`・`read_artifact`・`list_files`・`publish_files`・`publish_version`・`edit_version` が最初から呼べ、`db_list`・`db_query`・`declare_capabilities`・`read_declaration` などは名前だけが見えていて、ToolSearch で読み込んでから呼べた。

ここから言えるのは、「CLI の新しい版では組み込みのツールが無く、MCP のツールだけがある」までである。版で消えたのか、アカウントや段階的な配布で決まるのかは分からない（推測）。Desktop の Claude Code にあるかも確かめていない。スキルの文は、版やアプリの名前ではなく、ツールの一覧に何があるかで見分ける形にする（knowledge item `01M8PBTBBWC26BWACFDDJRVH2H`）。

昇格の印: 組み込みの Artifact のツールは CLI の 2.1.334 より新しい版の会話に出てこない、という観測は、スキルの「限界」か decision に残す候補である

## P1: MCP のツールで実際に通したこと（2026-12-09）

共有の判断ボードは読むだけにし（`get_artifact`・`read_artifact`・`list_files`・`read_declaration`・`db_list`・`db_query`）、出し直しと保存先への書き込みは、新しく作った試しのページ（https://claude.ai/artifact/HzJy2vHDPvZ7RnPcwrHcTM ・owner だけが見られる）で行った。ページは `html-one-pager` の見本 `examples/approve.json` の題と `why` だけを替えたデータから `build.py build` で作った（答える部品のある種別 `approve`・カード4枚）。

- `get_artifact` は URL を受け付け、slug（UUID）・版（`version`）・`read` を返した。判断ボードの版は `1796813428-ba37` だった。
- `read_artifact` に `limit` を付けると、版は `1796813428-ba37#part` のように `#part` が付いて返る。この `#part` 付きの版を `publish_files` の `base_version` に渡すと、HTTP 400 で断られた（「この base_version はページの一部だけを読んだもので、ページ全体を置き換えると読んでいない所が失われる」）。`#part` を外すと通った。**統括の引き継ぎ文書の手順（`read_artifact` の `limit` 1 で版を控える）は、`#part` を外さないと通らない。** 版は `get_artifact` から取るのが筋である。

昇格の印: 部分読みの版に `#part` が付き、そのまま `base_version` に渡すと断られることは、手で読み替える統括が踏みうる罠で、スキルの文か knowledge item に残す候補である
- ヘッダーの版の時刻（`2026-12-09 19:50 JST`）は、ページの中身の `hp-meta` の行にある。MCP の版（`1796813428-ba37`）とは別のものである。公開されたページは、`build.py` が書いた断片の前にサーバが1行を足した形で、手元のファイルと行の番号が1つずれていた（手元の531行目が、公開されたページの532行目）。
- `db_list` は、説明では UUID の slug を求めるが、URL を渡しても読めた。説明に無い振る舞いなので、スキルには書かない。
- `db_list` は既定で1回に100件、`limit` で1000件まで読める。続きがあれば `nextCursor` が返り、最後のページでは `nextCursor` が空の文字列になる（試しのページで `limit` 1 にして、2件を2回に分けて読んだ）。
- `db_query` は `where` に `{"key": "<key>"}` も `[{"field": "key", "op": "in", "value": [...]}]` も受け付けた。当たる文書が無いときは `{"docs":[],"nextCursor":""}` だけが返る。
- `publish_files` で slug を渡さずに公開すると、新しい artifact ができる。保存先は宣言されず、「ページが `db` を使っているのに宣言していない」という警告が返った。`read_declaration` で版を読み、`declare_capabilities` に `{"db": {}}` を渡すと宣言でき、版が1つ進んだ。
- 同じ slug に `publish_files`（`as: index.html`・`base_version` は直前の版）で出し直すと、宣言（`db`）も保存先の文書も残った。
- 古い版を `base_version` に渡すと、HTTP 409 で断られた。返るのは `live`（いまの版）と `changed`（違うファイル）だけで、ページの中身は返らない。確定版の「issue に書いていないが要ること」の1つ目のとおりである。
- 保存先を宣言していないページに `db_list` を当てると、`not_declared`（HTTP 404・「やり直しても変わらない」）で断られた（試しのページで宣言を外して確かめ、宣言を戻した）。
- 無い slug に `get_artifact` を当てると `not found` が返った。アカウントを切り替えたあとの振る舞いは、ここでは確かめられない（アカウントを切り替えられない）。

## P1: 直す2つのファイルの周りで確かめたこと（2026-12-09）

- ツールの名前（`Artifact`・`ArtifactData`・`read_artifact`・`publish_files`）を書いている配布物は、この2つの SKILL.md だけだった（`canonical` の `*.md` を grep した）。
- `judgment-board-flow` の中で、12節の外にツールに依る文があるのは4か所だった。10節の「作り直すときの公開のファイル名」の理由の文（「同じファイルのパスで出すと、道具が前の URL へ出しに行き」）、11節の後継の項目（「先に読まないと拒まれる」）、13節の手順2（「Artifact の道具で共有のページを読む」）、13節の手順6（「道具が『新しい版がある』として断り、新しい版を渡す」と「`url` を渡す」）である。確定版の「issue に書いていないが要ること」の1つ目は 11節と13節の手順2・6 を挙げていて、10節の理由の文は挙げていない。
- `html-one-pager` の検査 `tests/test_build.py` の `SkillMdExamples` は、SKILL.md の中の ```` ```json ```` のコードブロックをすべてページの部品の例として検証し、知らない形なら落ちる。MCP のツールの引数の例を ```` ```json ```` のブロックで書くと、この検査が落ちる。引数は文の中のインラインコードで書くか、`text` のブロックにする。
- `build.py` が出す断片には `<meta name="claude:search">` が無い。claude-artifacts のサーバの `guide`（`pages` の話題）は新しいページにこの meta を付けるよう求めるが、付けずに公開しても断られず、警告も出なかった。`build.py` を直すのはこの issue の範囲の外（ドキュメントだけ）なので、follow-up の候補にする。
- 同じ2つのファイルを触る開いたブランチは無かった（#741・#710・#404 のブランチを origin の master と比べた）。

## P2: plan の初版を書いた（2026-12-09）

- plan の初版を `projects/orchestration-engine/docs/plans/2026-12-09-plan-744-board-mcp-tools.md` に書いた。設計判断は6つで、owner に問うのは2つ（「この節だけを置き換える」の直し方と、「道具」をどこまで「ツール」にするか）である。
- 確定版の1つ目が挙げていない10節の理由の文を、同じ性質の文として DJ-1 に含めた。範囲を広げる判断なので、GATE 3 の問い1 の文に「確定版に無い1か所を足す」と書いた。
- 保存先を読む手順に `limit` を書かないことにした。判断ボードの保存先は100件を超えているので、書いたとおりに読めば続きのページを読む手順を毎回通り、受け入れの確かめでも条件を手で変えずにその手順を通せる（knowledge item `01M2DRCP3SNPTHWDV2FJ9RZ4N0`）。`limit` を1000にして1回で読む形は、続きのページの手順を判断ボードの実物で通せないので採らなかった。
- 変更の前の検査の件数: `html-one-pager` の `tests/test_build.py` は 546 件、`judgment-board-flow` の `tests/test_ledger.py` は 54 件、`tests/test_merge.py` は 33 件で、すべて通った（worktree の master `194ea57` の時点）。

## P2: 設計SO（弱・Codex と Cursor の2レーン・1回）（2026-12-09）

- 問いは、plan の初版を対象に、ツールに依る文の見落とし・統括が複数いるときの出し直しの順序・保存先を全部読む形・受け入れの検査が捕まえられない壊れ方・欠けている step の5点と、ゼロベースの代替案（so-compare の選択肢拡張のひな形）である。確かめ済みの事実と、確かめていない仮定（アカウントを切り替えたあとの断り方・`shared_live`・両方のツールがある環境）を分けて渡した。
- 2レーンとも返った。Codex（gpt-6.2-sol・設定から解決・`tool_status=not_observed`・140秒）は `VERDICT: refuted`、Cursor（composer-2.5・指定・132秒）は `VERDICT: survived` である。依頼文と出力は本体のチェックアウトの `tmp/744-board-mcp-tools/so-design-1/` にある（gitignore の対象で揮発する。採否に要る中身はこの節に写した）。
- Codex の反証の中心は2つあった。1つ目は、同じ slug の版を比べる仕組みでは、ほかの統括が新しい URL で作り直したことを捕まえられず、古い URL に出したあとの `published` で `merge.py latest-url` が古い URL を選びうること。2つ目は、文字列の検査だけでは、語を残したまま順序や条件が崩れた退行と、回収の結果の誤りを捕まえられないことである。1つ目はツールに依らず、いまの13節にもある穴なので、この issue では直さず follow-up にした。2つ目は採り、検査に手順の照合（C7）を足し、I3 を結果で判定する形にした。

### 採った指摘

- 10節の理由の文（同じファイルのパスで出すと前の URL へ出しに行く）は組み込みのツールの振る舞いなので、10節に残さず12節の組み込みのツールの項目へ移す（Codex）。初版は10節に残す案だった。
- 11節の後継はヘッダーの版の時刻を見るので、ページの中身まで読むことを11節に残す（Codex）。
- 環境の見分けは、1つのツールの有無でなく、使う操作に要るツールの組がそろっているかで見る（Codex）。
- 「Claude Code では」を一律に禁じると、ToolSearch を例に挙げる文まで落ちる。禁じるのは、アプリの名前で公開の経路を決める言い方に絞る（Codex）。
- 版を控えるのはデータを作る前で、版を控え直したらデータを作るところからやり直す。合わせたあとに版を取り直して出すと、古いデータでほかの統括の問いを消せる（2レーンとも）。
- HTTP 409 のほかの断りをすべてアカウントの切り替えとみなすと、`#part` の付いた版を渡したときの HTTP 400 のような呼び方の誤りでも新しい URL を作ってしまう。作り直しのきっかけは、読めないことと、権限や持ち主の違いで断られたことに限る（Codex）。
- 保存先を読む途中で失敗したら、そこまでを全部とみなさず回収を止める。読めなかった答えを「答えが無い」と扱うと、一括の答えで推奨を当ててしまう（Codex）。
- 新しく公開したあと宣言だけが失敗したら、同じ slug で宣言から続ける。`list_files` で見るのは既存のページのファイルで、`index.html` のほかがあれば出し直す前に確かめる（Codex）。
- I3 は、試しの作業場に統括2人のデータを置いて 409 から合わせ直す流れと、101件以上の文書を書いた試しのページで続きのページの答えを回収する流れを、結果（ページに載った問い・件数・答えの中身）で判定する（Codex と Cursor）。
- サーバの `guide` が求める `<meta name="claude:search">` は、手でページに足さない。足すと次に `build.py` で作り直したときに消えるからである。扱いを決めずに follow-up へ送るだけだった初版を改めた（Codex）。
- 検査に、`list_files`・`shared_live`・ToolSearch の語と、`read_artifact` の `limit` で版を控える書き方が無いことを足す。12節の全体にもアプリの名前で決める言い方の検査を当てる（Cursor）。
- 10節の「アカウントを戻したとき」の手順2 は、12節の「別の会話から出し直す」を名前で指している。12節に閉じたページへの出し直しも書き、項目の名前を残す（Cursor）。
- MCP のツールの 409 では今のページの中身が返らないことを、組み込みのツールの「新しい版を渡す」と並べて書く（Cursor）。

### 採らなかった指摘

- `html-one-pager` の「書くときの注意」節の補助のファイルの文を直すこと（Codex）。`publish_files` の説明も「出し直しは名前を挙げたファイルだけを変え、ほかは外すまで残る」と書いており、MCP のツールでも文は外れていないので、範囲の外に残した。
- 共有したページで `shared_live` を試すこと（Codex）。claude-artifacts のサーバは共有の範囲を変えられず（サーバの指示にそう書いてある）、試しのページを共有にできないので、確かめていないことを文に書く形にした。
- 組み込みのツールのある環境で、別の会話からの出し直しを試すこと（Codex・Cursor）。この環境には組み込みのツールが無いので、手順の照合（C7）で代え、実物で確かめていないことを完了の報告に書く。
- マージのあとの sync の時期を plan に書くこと（Cursor）。sync は統括の仕事で、この issue の子はしない（brief の決まり）。

### ゼロベースの代替案と採否

- 共有のページを出す担当を1人にする（Codex）: この issue では採らない。統括が複数いるときの最終の形を決める #702 の論点で、ドキュメントの接続の節の範囲を越える。#702 への入力として follow-up に残した。
- MCP の操作をまとめた実行の入口を作る（Codex・Cursor）: 採らない。MCP のツールはハーネスがモデルに出すもので、手元のスクリプトから同じ認証で呼べる入口は見当たらない（推測・確かめていない）。コードを足すので、ドキュメントだけの範囲も越える。
- 手順の正本をスキルの外に置く（Cursor）: issue の完了の条件「スキルの文のとおりに通せる」と合わないので採らない。
- ツールごとの手順を別のファイルに分ける・ハーネスがツールの対応表を書き出す（Cursor）: 読む所が増えるか、engine とハーネスの変更になるので採らない。
- 新しいカテゴリの案は出たが、どれも範囲（ドキュメントだけ）を変える案である。範囲を変えるかは owner が決めることなので、GATE 3 の承認の問いの「ほかの案」に書いた。探索木は plan の「ゼロベースの代替探索」節にある。
- 2回目の SO は回さない。弱 SO は1周で終えてよく、Codex の反証の中心のうち範囲の中のもの（検査と I3）は plan を直して受けた。範囲の外のもの（URL の切り替えとの競合）は follow-up にした。

## GATE 3: plan の承認（2026-12-09）

- 統括 artifact-viewer から、owner の答えが届いた。判断ボードの3つの問いは、3件とも推奨どおりで補足は無い。12節の外にあるツールに依る文を12節に集める（10節の1か所を範囲に足すことを含む）。書き直す節の中の「道具」はすべて「ツール」にし、その外は #742 に残す。この plan で実装に進む。
- 承認した plan は commit `c64826f` の版である。plan と episode の status を `in-development` にした。
- 委譲時の書面は変わらない。統括の記録では、同じ子が plan の I1〜I5 へ進む。

## I1 の前: 変更の前の写しと、固定した検査の語（2026-12-09）

- 2つの SKILL.md の変更の前の写しを、本体のチェックアウトの `tmp/744-board-mcp-tools/before/` に置いた（gitignore の対象）。GATE I1 の手順の照合（C7）と、一部だけを戻した写しを作る検査に使う。
- C3（組み込みのツールの項目で残す決め手の語）を、書き直す前に次のとおり固定した。
  - `judgment-board-flow` の12節: `ArtifactData` の `list`・collection `decisions`・`<カードの key>--<番号の数字>`・`capabilities: {db: {}}`・同じファイルのパスか同じ URL へ公開する・`read` で同じページを読む・拒否と一緒に今のページが渡される・`url` を渡す（13節の手順6 から移す）・新しい版を渡す（同じ）・前の URL へ出しに行き（10節から移す）。
  - `html-one-pager` の「公開と回収」節: Artifact のツールで公開する・`capabilities: {db: {}}`・同じファイルのパスか同じ URL へ公開する・`ArtifactData` の `list`（公開したあとに読む所と、回答済みにする前に読む所の2か所）。
  - `html-one-pager` の「隣の指示との順序」節: Artifact のツールの説明・`artifact-design`。
