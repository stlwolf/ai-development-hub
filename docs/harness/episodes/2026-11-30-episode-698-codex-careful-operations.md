---
id: "01M8PB4CZ73CXQR629C9YYRSAT"
title: "#698 破壊的な操作の決まりの要点を、Codex 向けの要約に足す"
date: 2026-11-30
type: episode
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/698"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/697"
    reason: "検査が置き場のルールを全部見るようにした PR。この欠けはそこで分かった"
  - type: reference
    ref: "canonical/rules/careful-operations-rule.md"
    reason: "要約する元のルール"
  - type: reference
    ref: "https://developers.openai.com/codex/hooks"
    reason: "Codex の hook が信頼の登録まで走らないこと、PreToolUse が shell のコマンドを Bash として見ることの一次情報"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/699"
    reason: "この単位の PR"
  - type: reference
    ref: "docs/harness/knowledge/items/01M8PBTBBWC26BWACFDDJRVH2H.md"
    reason: "この単位から収穫した knowledge item"
tags: [codex, agents-md, careful-operations, guardrails-check]
promotion:
  - subject: "Blocked の族を列挙し、hook を当てにせず自分で断ると AGENTS.md に書く"
    verdict: not-required
    ref: "本文: 判断: hook が止める操作の族も「hook が走っていないときは自分で断る」として要約に書く（2026-11-30 22:44）"
  - subject: "Blocked の削除は絶対パスをすべて含め、例外を書かない（hook に合わせる）"
    verdict: not-required
    ref: "本文: 外部チェックの指摘: 絶対パスの削除には例外が無かった（2026-11-30 22:59）"
  - subject: "検査は見出しの語だけを見て、中身を語の行で固定しない"
    verdict: not-required
    ref: "本文: Step 2: 受け入れの確かめ（2026-11-30 22:47）"
  - subject: "常時読まれる要約に書く条件は、読む側のエージェントが自分で確かめられるものにする"
    verdict: required
    ref: "本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-11-30 22:51）"
---

# #698 破壊的な操作の決まりの要点を、Codex 向けの要約に足す

## なぜこの作業が始まったか

Codex に配っている決まりは `canonical/codex/AGENTS.md`（ルールの要点を1行ずつにまとめた要約）だけで、ルールの全文は配っていない。破壊的な操作の決まり（`canonical/rules/careful-operations-rule.md`）は要約に載っておらず、PR #697 で検査（`scripts/check-codex-guardrails.sh`）が置き場のルールを全部見るようになったときに、除外の表に理由つきで残った。owner は 2026-11-27 に「安全の決まりだけを先に足し、渡し方の形は #600 で決める」と決め、2026-11-30 にこの issue を統括が子に任せる小さな直しに入れた。

## この単位の入力

- brief: 統括の委譲の書面（gitignored の作業層）。plan は書かない。認識合わせと設計SO は省き、実装SO（弱・Codex 1レーン）と Copilot 1ラウンドとテストは通す。
- 境界: `evidence-verification-rule`・`workflow-awareness-rule` は除外の表に残す。Codex への渡し方の形（#600）は決めない。`~/.codex/` の実物を直接編集しない。sync を実物の家のディレクトリに対して実行しない。
- 注入された knowledge item（統括が採用した3件）:
  - `01M1VTJJFF1TK067ZX3X912G0P`（常時ロードされる配布物から、別の層が持つことを根拠に規定を書かないとき）: hook が Codex の環境で本当に止めるかを確かめ、確かめていない操作は要約に残す。
  - `01M50MBKVB6T9QCKEGB8ZG1SET`（文面の変更を文字列の検査で受け入れるとき）: 足した行を部分に分けて1つずつ戻し、検査かテストのどれかが落ちるかを確かめ、落ちない部分は報告に書く。
  - `01M54X75SV448T2R5Z7MR32E0G`（bash 3.2 でテストの合否を終了コードで読むとき）: 件数の行を両方の bash で比べる。

## 作業の記録

### Step 0: 着手（2026-11-30 22:43）

- baseline: `origin/master` `7ff686f`。
- worktree: `wt switch --create 'fix/#698_codex_careful_operations' --base master --no-cd`。接頭辞は `fix/` にした。足すのは要約の1行と検査の表の直しで、文書の追加ではなく、Codex に安全の決まりが届いていない欠けを塞ぐ直しだからである。同じ要約にルールを足した #166 は `docs(codex)` だったが、あれは新しく作ったルールを載せたもので、欠けの修正ではなかった。
- 変更前の件数（bash 5.2.37 と `/bin/bash` 3.2.57 で同じ）: 検査は `Guardrails check passed (12 rule(s): 9 checked, 3 excluded)`、テストは `=== RESULT: pass=24 fail=0 ===`。brief の `=== Results:` ではなく、この行で比べる。

### 判断: hook が止める操作の族も「hook が走っていないときは自分で断る」として要約に書く（2026-11-30 22:44）

issue 本文は「止める hook は Codex にも配っているので、hook が止める操作は機械が止める。届いていないのは文でしか伝えていない部分である」と書き、足す中身を「実行の前に確認する操作の種類」と「hook が見えない形の削除を自分で断ること」の2つにしている。knowledge item `01M1VTJJFF1TK067ZX3X912G0P` に従い、前半の「機械が止める」を Codex の環境で確かめた。

- 配線はある。`canonical/hooks/codex.hooks.json` は `PreToolUse` の matcher `Bash` に `block-destructive.sh` と `block-force-push.sh` を置き、どちらも止めるときは exit 2 で終わる。Codex の公式の hooks の文書（https://developers.openai.com/codex/hooks ・2026-11-30 取得）には、shell のコマンドは `PreToolUse` で `Bash` として見えること、exit 2 で止められることが書いてある。
- しかし、走ることは配布の時点では決まらない。同じ文書に「Non-managed hooks must be reviewed and trusted before they run」「changed hooks are marked for review and skipped until trusted」とある。hub の `canonical/hooks/README.md` の「Codex の hook の信頼と、engine の子のための hook」節にも、未登録の hook は黙って飛ばされると実機の記録がある。hooks の機能自体も `config.toml` の `[features].hooks = true` が要る実験的な機能である。手元の `~/.codex/config.toml` では `pre_tool_use` の3本が登録済みだったが、これは1つの環境で確かめたことにすぎない。AGENTS.md は sync の先のすべての Codex に届くので、登録されていない環境（新しい機械・hook の定義を変えた直後・登録を飛ばした起動）では、hook が止めるはずの操作を止めるものが無くなる。
- 元のルールも、hook の無い環境では Blocked の族を自分で断るよう書いている（`careful-operations-rule.md` の「Precedence」節）。

そこで、issue の2つに加えて「hook が走っていないときは Blocked の族を自分で断る」を1つの節で足し、族の名前を1文で並べる。hook が見えない形の削除を断るにも、どの対象が Blocked かを知らないと断れないので、族の列挙は issue の2つ目のためにも要る。表は写さず、確認する操作は種類の名前で並べ、コマンドは対象が実行時に決まる削除の3つだけ例に出す。

昇格の印: Codex に配る hook は信頼の登録まで走らないので、「hook が止めるから要約に書かない」は Codex では成り立たない

### Step 1: 要約・検査の表・テストを直した（2026-11-30 22:45）

- `canonical/codex/AGENTS.md` の「Core Principles」に `15. Careful Operations` を1項目で足した。既定の決め方（名前から作った見出しの語 `Careful Operations` を大文字と小文字を区別せずに探す）で載っていると読まれるので、検査の表に語の行は足していない。中身は3つの文で、確認する操作の種類、hook が見えない形と hook が走っていないときに自分で断ること、Blocked の族の列挙である。
- `scripts/check-codex-guardrails.sh` の表 `RULE_TABLE` から `careful-operations-rule|excluded|…` の行を外した。
- `tests/scripts/test_check_codex_guardrails.sh` を直した。
  - 足した場面: 陽性対照に「`Careful Operations` の行を抜くと rc=1 で `careful-operations-rule (pattern:` が出る」、除外の節に「`Excluded: careful-operations-rule` が WARN に出ない」。
  - 合わせた場面: 「除外は WARN に出る」の対象を `evidence-verification-rule` に、「除外の表にあるルールが置き場に無くても rc=1」で消すルールを `evidence-verification-rule` に替えた。どちらも除外の表に残るルールでないと、場面の名前と中身が合わなくなる。
- `scripts/README.md` は直していない。除外の一覧も本数も書いておらず、`excluded` の行の説明は一般の形のままで正しい。

### 失敗: 表から読む名前の本数の下限が、外した行の分だけ足りなくなった（2026-11-30 22:46）

最初の実行で、テストの「検査の表から名前を読めた」が落ちた（`pass=26 fail=1`）。この場面は、検査の表から読んだ名前の本数が `-ge 8` であることを見ている。8 は #697 の時点の表の名前の本数で、`careful-operations-rule` の行を外すと 7 になる。issue 本文は「除外の本数を見ている場面があれば直す」と書いていたが、この場面は除外の本数ではなく表の名前の本数を見ており、issue の列挙には入っていなかった。下限を 7 にし、下限が表の名前の本数であること、名前を外したら合わせて下げることをコメントに書いた。

### Step 2: 受け入れの確かめ（2026-11-30 22:47）

- 件数の行（bash 5.2.37 と `/bin/bash` 3.2.57）: 検査は両方で `Guardrails check passed (12 rule(s): 10 checked, 2 excluded)`。テストは両方で `=== RESULT: pass=27 fail=0 ===`、終了コード 0。2つの bash のテストの出力を別のファイルに取って `diff` し、全文が同じだった。
- 変更前の master（`7ff686f`）の `AGENTS.md` と検査の表に、新しいテストを当てた（`git archive` で一時の場所に写した）。両方の bash で `pass=24 fail=3` になり、落ちたのは足した3つの場面（抜くと rc=1・欠けた名前が出る・WARN に出ない）だった。
- `shellcheck scripts/check-codex-guardrails.sh tests/scripts/test_check_codex_guardrails.sh` は何も出さずに通った。触った4つのファイルに制御文字が無いことを `grep -nP` で確かめた。
- knowledge item `01M50MBKVB6T9QCKEGB8ZG1SET` に従い、足した項目を部分に分けて1つずつ戻した写しに、検査とテストを当てた。

| 戻し方 | 検査 | テスト |
|---|---|---|
| 項目を丸ごと消す | 落ちる | 落ちる（`fail=7`） |
| 見出しを別の語に書き換える | 落ちる | 落ちる（`fail=7`） |
| 確認する操作の種類の文を消す | 通る | 通る |
| hook が見えない形と hook が走っていないときに断る文を消す | 通る | 通る |
| Blocked の族の列挙を消す | 通る | 通る |
| 見出しだけ残して中身を全部消す | 通る | 通る |

検査が見ているのは見出しの語だけで、中身の3つの文はどれも、消しても検査とテストは通る。ほかの14項目も見出しの語だけを見ており、この検査は「載っているか」を見る検査で、中身を固定する検査ではない。中身を語の行で固定すると、検査の役目を変える判断になり、この issue の範囲を越えるので入れていない。中身は実装SO と Copilot のレビューで見る。報告にもこの表を書く。

- `projects/orchestration-engine/tests/test_codex_dist.sh`（この検査を呼ぶ既存のテスト。PR #697 の本文で知った）も、両方の bash で `=== RESULT: pass=22 fail=0 ===` だった。

### Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-11-30 22:51）

- 実行: `so-compare --codex-only`・`SO_TIMEOUT=480`。meta は `exit_code=0`・`timeout_status=success`・`tool_status=not_observed`・89 秒・`model_resolved=gpt-6.1-sol`（出所は設定の値で、観測値ではない）・`codex-cli 0.172.0`。出力は worktree の `tmp/so-698-impl/`（gitignored）。依頼文は、変更の目的・確認済みの事実・反証してほしい4つの仮定（要約の忠実さ・hook が走らないときの一文を足す判断・長さ・テストの変更）で組んだ。
- 採った指摘:
  - 安全な例外が広がっていた。`outside build/cache dirs` は、用途がビルドやキャッシュなら任意のディレクトリを例外にできる書き方で、ルールの「Exceptions」節は `node_modules` など10個の名前で限っている。たとえば hook が走らない環境で、一覧に無い `/srv/compiler-output` をビルドの出力だとして消すと、要約では許され、ルールでは断る対象になる。hook の `SAFE_DIRS_RE` も同じ10個の名前の完全一致で見ていることを確かめ、名前を並べる形に直した。
  - `docker system prune` が確認の対象として読めなかった。`deleting or force-stopping containers` は、動いていないイメージやボリュームをまとめて消す操作を含むと読めない。`pruning Docker images/containers/volumes` と `force-removing or stopping containers` に分けた。
- 一部だけ採った指摘: 長さを削る案として、`Concretizes Safe Operations.` と「Codex は trust の後でないと hook を走らせない」の2つを消せると言われた。前者は消した。後者は残した。SO の指摘とは別に、元の文の「hook が走っていないとき（`when hooks are not running`）は断る」は、Codex から見て hook が走っているかを確かめる手段が無く、条件として使えないことに気づいたためである。文を「Blocked の操作は自分で断り、hook が止めることを当てにしない」と条件の無い形に替え、trust の一文はその理由として残した。元のルールでも Blocked は「hook があれば機械が止め、無ければ自分で断る」ので、どちらの場合も実行しないことに変わりはなく、意味は変えていない。
- 問題なしとされた点: hook が走らないときの手当てを足す判断（ルールの「Precedence」節と公式の文書に合う）・テストの変更（`evidence-verification-rule` は除外の表に残る・表の名前は7本・bash 3.2 で使えない書き方は無い）。
- 直したあと、検査とテストを両方の bash で回し直した。件数の行は Step 2 と同じで、2つの bash の出力の全文も同じだった。部分を戻す表も同じ結果だった。

昇格の印: 常時読まれる要約に書く条件は、読む側のエージェントが自分で確かめられるものにする（「hook が走っていないとき」は Codex から見えない）

### 範囲外の発見: bash 3.2 で一時ファイルを作れないと、検査が語の欠けを見逃して通る（2026-11-30 22:50）

実装SO が、範囲外の欠陥として報告した。`scripts/check-codex-guardrails.sh` の `check_rule` は、語の一覧を here-string（`done <<< "$patterns"`）で読む。bash 3.2 は here-string に一時ファイルを使うので、一時ファイルを作れない環境では読めず、ループが一度も回らないまま `return 0` で終わる。SO の Codex のレーンは読み取り専用の sandbox で動いていたので、そこで出た。

手元で再現した。`AGENTS.md` から `Output Contract` の行を抜いた写しに、一時ファイルの置き場への書き込みを禁じた `sandbox-exec` の中で検査を当てた。

- `/opt/homebrew/bin/bash`（5.2）: rc=1。`Guardrails check failed (1 problem(s) / 12 rule(s))`。
- `/bin/bash`（3.2）: rc=0。`cannot create temp file for here document` が5回出たうえで `Guardrails check passed (12 rule(s): 10 checked, 2 excluded)`。

here-string は master（`7ff686f`）の116行目に既にあり、この PR が入れたものではない。通常の環境（一時ファイルを作れる）では起きない。この issue の範囲は要約と除外の表なので、直さずに統括へ報告する。直し方は、here-string をやめて一時ファイルの要らない読み方にし、読めなかったことを成功として扱わないことである。

### Step 4: draft PR と Copilot の1ラウンド（2026-11-30 22:56）

- PR #699 を draft で作り（22:52）、`gh pr edit 699 --add-reviewer @copilot` で頼んだ。REST の `requested_reviewers` は空だったが、GraphQL の `reviewRequests` に `copilot-pull-request-reviewer`（Bot）が出ていた。
- レビューは依頼から約2分で付いた（22:54）。結果は「Approval recommended・No open issues」で、インラインのコメントもスレッドも0件だった。返信の対象が無いので、未返信は0である。再レビューは頼んでいない。

### 失敗: 節の時刻を、実際の時刻でなく見込みで書いていた（2026-11-30 22:56）

この episode の節の見出しの時刻を、Step 0 のあとは時計を見ずに見込みで書いていた。closure の前に `date` を見て、22:56 なのに 23:02・23:15・23:20 と未来の時刻を書いた節があることに気づいた。commit の時刻（`5ee54c0` 22:47:19・`a3cac53` 22:51:47）と、SO の出力やテストの記録のファイルの時刻から引き直し、見出しを直した。見出しの時刻は、追記した時点の証拠として読まれるので、見込みで書くと記録の価値を落とす。以後の節は `date` を見てから書く。

### 観測の書き戻し（2026-11-30 22:56）

注入された3件（`01M1VTJJFF1TK067ZX3X912G0P`・`01M50MBKVB6T9QCKEGB8ZG1SET`・`01M54X75SV448T2R5Z7MR32E0G`）に、`ref: "#698"` で1レコードずつ足した。3件とも `followed` にした。根拠は、hook が Codex で走るかを公式の文書で確かめて Blocked の族を要約に残したこと（`本文: 判断: hook が止める操作の族も「hook が走っていないときは自分で断る」として要約に書く（2026-11-30 22:44）`）、足した項目を6通りに戻して検査とテストを当てたこと（`本文: Step 2: 受け入れの確かめ（2026-11-30 22:47）`）、件数の行と出力の全文を2つの bash で比べたこと（同じ節）である。`validate-knowledge` は2つの store とも `OK` だった。

### 外部チェックの指摘: 絶対パスの削除には例外が無かった（2026-11-30 22:59）

closure の外部チェック（`so-compare --codex-only`・66 秒・`tool_status=not_observed`・出力は worktree の `tmp/so-698-closure/`）が、4点のうち「他の文書との食い違い」で1件を挙げた。実装SO のあとの要約は「`node_modules` など10個の名前のディレクトリの外にある絶対パス」を Blocked と書いていた。ルールの Blocked の文（`careful-operations-rule.md` の21行目）も同じ書き方である。一方 `canonical/hooks/README.md` の「安全例外」節は、例外を相対の名前に限り、絶対パスは早期の許可の対象に含めないと書いている。

hook の実物に5つのコマンドを渡して確かめた（`HOOK_FIRING_DIR` を作業用の場所に向け、記録を実物に残さない形で）。

| コマンド | 終了コード |
|---|---|
| `rm -rf node_modules` | 0（通る） |
| `rm -rf ./build` | 0（通る） |
| `rm -rf proj/node_modules` | 0（通る） |
| `rm -rf /Users/someone/proj/node_modules` | 2（止める） |
| `rm -rf /tmp` | 2（止める） |

hook は絶対パスを、末尾が `node_modules` でもすべて止める。例外の名前が効くのは相対のパスだけで、相対のパスはそもそも Blocked の族（ルート・ホーム・`.`・`..`・絶対パス）に入らない。ルールは「照合の細部は hook のスクリプトが正本」と書いているので、要約は hook に合わせ、Blocked を「絶対パスはすべて（`node_modules` のような build/cache のディレクトリで終わるものも）」と直した。10個の名前の列挙は要らなくなったので外した。実装SO が心配した「例外が広がる」ことは、この形でも起きない。直したあと、検査とテストを両方の bash で回し直し、件数の行は前と同じ（`10 checked, 2 excluded`・`pass=27 fail=0`・`test_codex_dist.sh` は `pass=22 fail=0`）で、2つの bash の出力の全文も同じだった。

ルールの Blocked の文（絶対パスにも例外があると読める）と hook の振る舞いの食い違いは、ルールの文を直すことになる。ルールは3つのツールに配る正本で、この issue の範囲（Codex の要約と検査）の外なので、この PR では直さず統括へ報告する。

## closure

tier は heavy である。トリガは、実行中の失敗（表の名前の本数の下限・節の時刻）、意図して起動した実装SO、選択肢を比べて決めた判断（Blocked の族を要約に入れる・条件の無い形にする）の3つに当たる。

### 次の消費者

- #600（Codex に決まりをどの形で渡すか）の担当。形を変えるときは、`15. Careful Operations` も一緒に移す（#698 の本文の「やらないこと」の節）。移すときに、Blocked の族の列挙と「hook を当てにしない」の一文を、hook が止めるからという理由で落とさないこと（`本文: 判断: hook が止める操作の族も「hook が走っていないときは自分で断る」として要約に書く（2026-11-30 22:44）`）。
- `scripts/check-codex-guardrails.sh` の here-string の欠陥を直す担当（`本文: 範囲外の発見: bash 3.2 で一時ファイルを作れないと、検査が語の欠けを見逃して通る（2026-11-30 22:50）`）。

### follow-up の行き先

- here-string の欠陥: 統括へ報告する（`.oe/report-698.md` と PR #699 の本文の「この PR では直していないこと」の節）。起票するかは統括と owner が決める。`本文: 範囲外の発見: bash 3.2 で一時ファイルを作れないと、検査が語の欠けを見逃して通る（2026-11-30 22:50）`
- 検査が項目の中身を見ていないこと: この PR では追わない。検査の役目（載っているかを見る）は #332 の設計で、PR #697 の本文と `scripts/README.md` に書いてある。中身を固定するかは、#600 で形を決めるときの材料として報告に書く。`本文: Step 2: 受け入れの確かめ（2026-11-30 22:47）`
- ルールの Blocked の文が、絶対パスにも例外があると読める（hook は絶対パスをすべて止める）: 統括へ報告する（`.oe/report-698.md` と PR #699 の本文の「この PR では直していないこと」の節）。ルールを直すかは統括と owner が決める。`本文: 外部チェックの指摘: 絶対パスの削除には例外が無かった（2026-11-30 22:59）`
- テストの写しに足す見本の行が `15. New Sample` で、要約の本物の15番と番号が重なる: 追わない。一時の写しの中だけの文字列で、検査の結果に影響しない。`本文なし: closure で気づいた`

### 事実・失敗

- 表から読む名前の本数の下限が 8 のままで、テストが落ちた。issue の本文が挙げた「除外の本数を見る場面」とは別の場面だった。`本文: 失敗: 表から読む名前の本数の下限が、外した行の分だけ足りなくなった（2026-11-30 22:46）`
- 最初の要約は、安全な例外を用途で書いて広げ、`docker system prune` を読めない形にしていた。実装SO が見つけた。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-11-30 22:51）`
- 最初の要約の「hook が走っていないときは断る」は、読む側が確かめられない条件だった。SO はこの判断を問題なしとしており、自分で文を直す途中で気づいた。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-11-30 22:51）`
- 節の時刻を見込みで書いていた。`本文: 失敗: 節の時刻を、実際の時刻でなく見込みで書いていた（2026-11-30 22:56）`
- 実装SO のあとの要約は、ルールの文に合わせて「名前のディレクトリの外の絶対パス」を Blocked と書き、hook が止める `/…/node_modules` を例外と読める形にしていた。closure の外部チェックが見つけ、hook の実物で確かめて直した。`本文: 外部チェックの指摘: 絶対パスの削除には例外が無かった（2026-11-30 22:59）`

### 決定と根拠

- Blocked の族を要約に列挙し、hook を当てにせず自分で断ると書いた。issue の本文の前提（hook が止める操作は機械が止める）は、Codex では trust の登録が済んだ環境でしか成り立たない。`本文: 判断: hook が止める操作の族も「hook が走っていないときは自分で断る」として要約に書く（2026-11-30 22:44）`
- 検査の表には語の行を足さず、既定の決め方（見出しの語）で載せた。`本文: Step 1: 要約・検査の表・テストを直した（2026-11-30 22:45）`
- here-string の欠陥はこの PR で直さなかった。`本文: 範囲外の発見: bash 3.2 で一時ファイルを作れないと、検査が語の欠けを見逃して通る（2026-11-30 22:50）`
- Blocked の削除は、絶対パスをすべて含め例外を書かない形にした。ルールの文でなく、照合の正本である hook の振る舞いに合わせた。`本文: 外部チェックの指摘: 絶対パスの削除には例外が無かった（2026-11-30 22:59）`

### 昇格の判定

- Blocked の族を列挙し、hook を当てにせず自分で断ると AGENTS.md に書く: `not-required`。理由は、なぜそう書くか（Codex は trust の後でないと hook を走らせない）を AGENTS.md の文そのものに書いており、文を読めば分かるからである。根拠のルールは `careful-operations-rule.md` の「Precedence」節にあり、一般の教訓は knowledge item `01M1VTJJFF1TK067ZX3X912G0P` にある（今回の観測を足した）。覆すには Codex の hook が確実に走るかを確かめればよく、議論でなく確認で決まる。参照した材料は Codex の公式の hooks の文書と `canonical/hooks/README.md`。`本文: 判断: hook が止める操作の族も「hook が走っていないときは自分で断る」として要約に書く（2026-11-30 22:44）`
- Blocked の削除は絶対パスをすべて含め、例外を書かない（hook に合わせる）: `not-required`。照合の細部は hook のスクリプトが正本で、ルール自身がそう書いている。hook を読めば正しく使えるので、判定の対象外の側である。ルールの文との食い違いは follow-up に回した。`本文: 外部チェックの指摘: 絶対パスの削除には例外が無かった（2026-11-30 22:59）`
- 検査は見出しの語だけを見て、中身を語の行で固定しない: `not-required`。この単位の新しい判断ではなく、#332 で決めた検査の役目をそのまま使った。役目の説明は PR #697 の本文と `scripts/README.md` にある。`本文: Step 2: 受け入れの確かめ（2026-11-30 22:47）`
- 常時読まれる要約に書く条件は、読む側のエージェントが自分で確かめられるものにする: `required`。置き場は knowledge item（再発しうる失敗の型）で、この PR で `docs/harness/knowledge/items/01M8PBTBBWC26BWACFDDJRVH2H.md` として収穫した。SO も問題なしとした形で、非自明である。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-11-30 22:51）`

### 原則

- NG: 常時読まれる要約に「hook が走っていないときは断る」のような、読む側が確かめられない条件を書く。OK: 条件を外して「hook を当てにせず自分で断る」と書き、条件の事情は理由として添える。収穫した knowledge item `01M8PBTBBWC26BWACFDDJRVH2H`。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-11-30 22:51）`

### 蒸留シグナル

- knowledge store に1件（上の原則）。decision・skill・rule への昇格は無い。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-11-30 22:51）`

### status

stable にする（PR を ready にするときにそろえる）。達成度は「達成」。issue の完了の条件の3つ（確認する操作の種類が要約にある・検査の結果の行が `10 checked, 2 excluded`・検査とテストが2つの bash で通る）を満たした。

### 外部チェック（Step 4）

closure を書いたあとに `so-compare --codex-only` で、失敗の選択的な省略・follow-up の行き先・消える場所だけを根拠にした箇所・他の文書への反映漏れの4点に絞って見せた（`model_resolved=gpt-6.1-sol`（設定の値）・`codex-cli 0.172.0`・66 秒）。

- 省略・行き先・消える場所の3点は、問題なしだった。行き先のうち、報告と PR の本文に実際に書いたかは、SO からは確かめられないとされた。報告（`.oe/report-698.md`）と PR #699 の本文には、ready にする前に書く。
- 他の文書との食い違いで1件が出た。closure の前の要約の、絶対パスの例外の書き方である。hook の実物で確かめて要約を直し、ルールの文との食い違いを follow-up に足した。`本文: 外部チェックの指摘: 絶対パスの削除には例外が無かった（2026-11-30 22:59）`
