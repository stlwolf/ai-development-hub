---
id: "01M8YGEW1DTPRX1CK4E87C9RMM"
title: "#704 破壊的な操作の決まりの文を、絶対パスの削除をすべて止める hook の動きに合わせる"
date: 2026-12-04
type: episode
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/704"
    reason: "本 episode の作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/699"
    reason: "食い違いが見つかった作業の PR。Codex 向けの要約の言い方をここに合わせる"
  - type: reference
    ref: "canonical/rules/careful-operations-rule.md"
    reason: "直す決まりの文"
  - type: reference
    ref: "canonical/hooks/scripts/block-destructive.sh"
    reason: "決まりの文を合わせる先の hook の実物（`SAFE_DIRS_RE` と `bd_check_rm`）"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/705"
    reason: "この単位の PR"
  - type: reference
    ref: "projects/orchestration-engine/docs/knowledge/items/01KZKASNHQ2WSJ3RM9XG435S2F.md"
    reason: "注入された knowledge item。この単位の観測を1レコード書き戻した"
tags: [careful-operations, hooks, block-destructive, rules]
promotion:
  - subject: "Blocked の文にホームから書いたパスを入れ、同じく止めると書く"
    verdict: not-required
    ref: "本文: 判断: ホームから書いたパスを Blocked の文に名指しで入れる（2026-12-04 02:51）"
  - subject: "例外が効く例に SAFE_DIRS_RE に当たる名前だけを挙げる"
    verdict: not-required
    ref: "本文: 判断: 例外が効く例に proj/node_modules を挙げない（2026-12-04 02:51）"
  - subject: "正規化と字面の照合を決まりに書かず、細かい照合は hook の実物を正本にする作りを保つ"
    verdict: not-required
    ref: "本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）"
---

# #704 破壊的な操作の決まりの文を、絶対パスの削除をすべて止める hook の動きに合わせる

## なぜこの作業が始まったか

破壊的な操作の決まり（`canonical/rules/careful-operations-rule.md`）の「Blocked」節は、止める削除の対象を「any absolute path outside the safe directories listed under Exceptions」と書いている。この文は、安全なディレクトリ（`node_modules` など）を指す絶対パスなら止める対象の外だと読める。hook（`canonical/hooks/scripts/block-destructive.sh`）は、対象が `/` で始まれば最後の名前に関係なく止める。食い違いは #698 の作業（PR #699）で、Codex 向けの要約を hook に合わせて書いたときに見つかった。owner は 2026-12-04 に、統括が小さな issue を起こし、子に plan なしで直させると決めた。

## この単位の入力

- brief: 統括の委譲の書面（gitignored の作業層）。plan は書かない。認識合わせと設計SO は省き、実装SO（弱・Codex 1レーン）と Copilot 1ラウンドを通す。
- 境界: hook の動きは変えない。`canonical/codex/AGENTS.md` は直さない（PR #699 とぶつかるため）。決まりのほかの節は直さない。sync を実物の家のディレクトリに対して実行しない。
- 注入された knowledge item（統括が採用した1件）:
  - `01KZKASNHQ2WSJ3RM9XG435S2F`（個別の対象を1つの文にまとめ、共通の性質を添えて書くとき）: 添えた条件が対象の1つずつに本当に当たるかを、hook の実物で1つずつ確かめてから書く。

## 作業の記録

### Step 0: 着手（2026-12-04 02:50）

- baseline: `origin/master` `d6b2c24`。
- worktree: `wt switch --create 'fix/#704_careful_ops_absolute_path' --base master`。接頭辞は `fix/` にした。配っている決まりの文が hook の動きと食い違っている欠けを直す変更で、PR #699 が同じ種類の直しを `fix(codex)` で出している。
- 変更前の件数（bash 5.2.37 と `/bin/bash` 3.2.57 で同じ）: 検査（`./scripts/check-codex-guardrails.sh`）は `Guardrails check passed (12 rule(s): 9 checked, 3 excluded)`、検査のテスト（`tests/scripts/test_check_codex_guardrails.sh`）は `=== RESULT: pass=24 fail=0 ===`。

### Step 1: hook の実物に通した終了コード（2026-12-04 02:50）

knowledge item `01KZKASNHQ2WSJ3RM9XG435S2F` に従い、決まりの文が添える条件を対象の1つずつについて hook の実物で確かめた。issue の表の5行に、相対パスの安全でない名前・親を指す相対パス・ルートとホームの形を足した。hook には JSON を標準入力で渡して判定だけをさせ、発火の記録は一時ディレクトリに向けた（`HOOK_FIRING_DIR`）。bash 5.2.37 と `/bin/bash` 3.2.57 の結果は全行で同じだった。

| コマンド | 終了コード | 決まりの文（直したあと）から読み取れる扱い |
|---|---|---|
| `rm -rf /Users/someone/proj/node_modules` | 2 | 止める（絶対パス・安全な名前でも止める） |
| `rm -rf /tmp/build` | 2 | 止める（絶対パス） |
| `rm -rf node_modules` | 0 | 通す（相対パスの安全なディレクトリ） |
| `rm -rf ./dist` | 0 | 通す（相対パスの安全なディレクトリ） |
| `rm -rf proj/node_modules` | 0 | 通す（Blocked の族のどれにも当たらない） |
| `rm -rf src` | 0 | 通す（Blocked の族のどれにも当たらない） |
| `rm -rf ../node_modules` | 0 | 通す（`..` そのものではない相対パス） |
| `rm -rf /` | 2 | 止める（ルート） |
| `rm -rf /node_modules` | 2 | 止める（絶対パス・安全な名前でも止める） |
| `rm -rf ~` | 2 | 止める（ホーム） |
| `rm -rf ~/node_modules` | 2 | 止める（ホームから書いたパスも同じく止める） |
| `rm -rf ~/proj/node_modules` | 2 | 止める（同上。決まりの文に例として書いた） |
| `rm -rf $HOME/proj/node_modules` | 2 | 止める（同上） |
| `rm -rf ${HOME}/proj/dist` | 2 | 止める（同上） |
| `rm -rf .` | 2 | 止める（`.`） |
| `rm -rf ..` | 2 | 止める（`..`） |

`bd_check_rm` の判定は、末尾の `/` と先頭の `./` を落としたあと、対象が `SAFE_DIRS_RE`（名前全体に一致する正規表現）に当たれば飛ばし、`/*`・`.`・`..`・`~` で始まる形・`$HOME` と `${HOME}` の形なら止める、というものである（`canonical/hooks/scripts/block-destructive.sh` の `bd_check_rm`）。絶対パスは `SAFE_DIRS_RE` に当たらないので、最後の名前が安全なディレクトリでも止まる。

### 判断: ホームから書いたパスを Blocked の文に名指しで入れる（2026-12-04 02:51）

issue は「絶対パスの再帰削除は、最後の名前が安全なディレクトリの名前でも止める」と読める文にすることを求めている。直す前の文は、削除の対象を「root, home, `.`, `..`, or any absolute path outside the safe directories」とまとめていた。この「home」が home そのものだけを指すと読むと、`~/proj/node_modules` は「絶対パス」とも「home」とも読めず、安全なディレクトリの例外が効くように見える。hook はこれを止める（上の表）。knowledge item の教訓どおり、まとめた条件を対象ごとに当てると、絶対パスと同じ食い違いがホームから書いたパスにもあった。

- 採った形: Blocked の文に「(a path written from home, such as `~/…` or `$HOME/…`, counts as absolute)」を添え、「Safe directories for rm -rf」節にも `/…`・`~/…`・`$HOME/…` で始まるパスは止まることを、`rm -rf /Users/someone/proj/node_modules` と `rm -rf ~/proj/node_modules` の2例つきで書いた。この括弧の言い方は、あとで実装SO の指摘を受けて替えた（Step 3）。
- 棄てた形: Blocked の文を PR #699 の Codex 向けの要約（「or any absolute path (even one ending in a build/cache dir such as `node_modules`)」）と1語ずつ同じにする形。要約は1行に収める制約があり、ホームの形を書いていない。決まりの全文は例外の節を持つので、例外がホームから書いたパスに効かないことまで書くほうが hook に合う。中身（絶対パスは安全な名前でも止める）は要約とそろっている。
- `~user/…` と `${HOME}/…` も hook は止めるが、文には `~/…` と `$HOME/…` だけを例として挙げた。書かなかった形を「通す」と言う文は無いので、強すぎる主張にはならない。

### 判断: 例外が効く例に proj/node_modules を挙げない（2026-12-04 02:51）

`rm -rf proj/node_modules` も hook は通す。しかし通る理由は安全なディレクトリの例外ではない。`SAFE_DIRS_RE` は名前全体に一致させるので `proj/node_modules` には当たらず、Blocked の族のどれにも当たらないから通るだけである。決まりの文は「`SAFE_DIRS_RE` が正本」と書いているので、例外の例に `proj/node_modules` を挙げると正本と食い違う。例外の例は `SAFE_DIRS_RE` に実際に当たる `node_modules` と `./dist` だけにした。

昇格の印: hook の `SAFE_DIRS_RE` は判定を変えていない。当たる名前（相対パスの `node_modules` など）は、飛ばさなくても止める形のどれにも当たらないので、表から消しても全行の終了コードは変わらない。

確かめた結果（2026-12-04 02:53）: hook の写しを作業層の外の一時ディレクトリに置き、`SAFE_DIRS_RE` を何にも当たらない正規表現に替えて、上の16行の表と hook の判定のテスト（`tests/canonical/hooks/test_hook_judgment.sh` を `HOOKS_DIR` で写しに向けた）を通した。表は16行とも同じ終了コードで、テストは元の hook と同じ `=== RESULT: pass=311 fail=0 ===` だった。いまの hook では、安全なディレクトリの一覧は判定を1つも変えていない。決まりの文が「`SAFE_DIRS_RE` が正本」と書くのは、hook が走らない環境でエージェントが一覧を読むためで、文の主張そのものは誤りではない。hook の動きは境界の外なので直さず、follow-up として報告に書く。

### Step 2: 写しの探索と検査（2026-12-04 02:52）

決まりの文と同じ中身を写している配布物を grep で探した（`outside the safe`・`absolute path`・`safe directories`・`careful-operations` を `canonical/`・`scripts/`・`CLAUDE.md`・ルートの `AGENTS.md` に当てた）。

- Claude Code には `scripts/sync/sync-claude.sh` が `canonical/rules/` をそのまま配るので、写しは無い。
- Cursor に配る決まりは `canonical/cursor/rules/*.mdc`（`cursor-first-turn.mdc` の1本）だけで、破壊的な操作の決まりの写しは無い。
- Codex に配る要約（`canonical/codex/AGENTS.md`）は、master にはまだこの項目が無く、PR #699 で入る。中身は「絶対パスは安全な名前でも止める」でそろっている。ホームから書いたパスは要約に書いていない（報告に書く）。
- `CLAUDE.md` とルートの `AGENTS.md` は、この決まりの中身を写していない。
- `canonical/hooks/README.md` は「絶対パス全般を含む」「絶対パスは早期 allow リストの対象には含めない」と書いており、すでに hook と合っている。
- `canonical/CATALOG.md` の careful-operations-rule の行は「the blocked patterns and the safe-directory list live with the hooks, not in the rule」と書いている。決まりの本文はいま族の一覧と安全なディレクトリの一覧を持つので、この説明は古い。同じ文の写しではないので直さず、報告に書く。

検査（直したあと・bash 5.2.37 と `/bin/bash` 3.2.57 で同じ）: `./scripts/check-codex-guardrails.sh` は終了コード 0 で `Guardrails check passed (12 rule(s): 9 checked, 3 excluded)`、`tests/scripts/test_check_codex_guardrails.sh` は終了コード 0 で `=== RESULT: pass=24 fail=0 ===`。直す前と件数は変わらない。決まりの本文を読むテストは無い（`tests/` を `careful-operations` で grep すると、当たるのは検査のテストだけで、そのテストはファイルの有無と除外の表しか見ない）。PR #699 が検査に入れる変更も、除外の行を消すだけで、決まりの本文は読まない。シェルスクリプトは触っていないので `shellcheck` は回していない。

### Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）

- 呼び方: `so-compare --codex-only`（`SO_TIMEOUT=480`）。依頼文は、変更の位置・hook の判定の要点・PR #699 の要約の文・境界を書き、確かめる点を3つ（直した文と hook の判定が全形で一致するか・ほかの節と矛盾して読めないか・英語として1回で誤解しないか）に絞った。
- 結果: `exit_code=0`・`timeout_status=success`・`tool_status=not_observed`・99秒・`model_resolved=gpt-6.1-sol`（出所は `config` で、観測値ではない）・`codex-cli 0.172.0`。出力は worktree の作業層（gitignored の `tmp/704-so/r1/`）にあり、要点は下に写した。

指摘と採否は次のとおり。

- 採った: Blocked の文の括弧「(a path written from home … counts as absolute)」は分類として不正確である。hook はパスが本当に絶対かを判定しておらず、先頭の `./` を落とした字面が `~` か `$HOME` で始まるかを見ている。「絶対パスに数える」と書くと、hook がパスを分類しているように読める。括弧を「(a path written from home, such as `~/…`, `~user/…`, or `$HOME/…`, is blocked the same way)」に替えた。ホームの形も止めるという中身は変えず、分類の主張だけを外した。`~user/…` は Codex の提案で足した（hook は `~` で始まる字面をすべて止める。`rm -rf ~other/proj/node_modules` は両方の bash で 2）。
- 採らなかった: hook が止める相対パスの珍しい形（`rm -rf ./~/node_modules`・`rm -rf ./'$HOME'/node_modules`・`rm -rf "~cache"`。どれも両方の bash で 2）を説明するために、正規化と字面の照合の仕組みを決まりに書く案。決まりの Blocked 節は族だけを並べ、「the scripts are authoritative for the exact matching」と書いて細かい照合を hook に任せる作りになっている。照合の仕組みを書くと、その作りを変えることになる。また、この形では hook のほうが決まりの文より厳しく、エージェントは hook に従う（Precedence の1番目）ので、hook が走る環境で危ない向きの食い違いにはならない。hook が走らない環境でも、カレントディレクトリにある `~` や `~cache` という名前のディレクトリを消すだけで、ホームは消えない。
- 採らなかった（境界の外）: `rm -rf ../.` は hook を通る（両方の bash で 0）。参照先は `..` と同じだが、hook は字面が `..` かどうかしか見ない。hook の動きは今回の境界の外で、master にもとからある形である。macOS の `rm` の man ページは「It is an error to attempt to remove the files /, . or ..」と書いており、`../.` も `rm` 自身が断ると見ているが、実機で消してみて確かめてはいない。follow-up として報告に書く。
- 採らなかった（境界の外）: 「3. Exceptions」節の見出し「blocked patterns that are safe」は、安全なディレクトリの名前がもともと止める形に当たらないので、hook との関係が分かりにくい。Codex 自身が「今回の修正を妨げる矛盾ではない」と書いており、ほかの節は直さない境界なので、報告に書くだけにする。
- 確かめられた点: Precedence の3番目（例外が当たれば Blocked でも allow）は、例外を相対パスに限ったので、絶対パスを許す根拠として読めなくなった。Codex も同じ読みだった。

直したあとの検査（bash 5.2.37 と `/bin/bash` 3.2.57 で同じ）: 検査は `Guardrails check passed (12 rule(s): 9 checked, 3 excluded)`、検査のテストは `=== RESULT: pass=24 fail=0 ===`。

### 失敗: Step 3 の節の時刻を、時計を見ずに書いていた（2026-12-04 03:01）

Step 3 の見出しに「03:00」と書いていたが、実際に書いたのは SO の出力（`codex-meta.txt` の更新 02:54:59）と commit（02:56:25）のあいだだった。時計を見ずに見込みで書いた。PR #699 の episode に同じ失敗の記録がある（「節の時刻を、実際の時刻でなく見込みで書いていた」）。closure を書く前に `date` を見て気づき、見出しを 02:55 に直した。以後の節は、書く直前に `date` を見る。

### Step 4: Copilot のレビュー（2026-12-04 03:01）

- 依頼: `gh pr edit 705 --add-reviewer @copilot`（draft PR #705 を 02:57 に作った直後）。1分おきに見るループで、4回目に付いた（03:00:01）。
- 結果: 「Approval recommended」「No open issues」。インラインのコメントは0件で、未返信のスレッドは0件である。Copilot が見たのは `c60a937` の時点である。そのあとに足したのは、この節・上の失敗の節・Step 3 の見出しの時刻の直し・注入された knowledge item への観測の1レコードで、決まりの文は変えていない。

## closure

tier は heavy である。トリガは、意図して起動した実装SO、選択肢を比べて決めた判断（Blocked の文にホームの形を入れる・照合の仕組みを決まりに書かない）、実行中の失敗（節の時刻の見込み書き）の3つに当たる。

注入された knowledge item: `01KZKASNHQ2WSJ3RM9XG435S2F`（観測を1レコード足した。state は `externally_verified`）。

### 次の消費者

- PR #699（Codex 向けの要約）と #600（Codex に決まりをどの形で渡すか）の担当。要約の Blocked の文は「root, home, …, or any absolute path」で、ホームから書いたパスを書いていない。決まりの本文はこの PR でそれを書いたので、要約を本文にそろえるかを決めるときに読む。`本文: 判断: ホームから書いたパスを Blocked の文に名指しで入れる（2026-12-04 02:51）`
- hook（`canonical/hooks/scripts/block-destructive.sh`）を次に直す担当。安全なディレクトリの一覧が判定を変えていないことと、`rm -rf ../.` が通ることを、ここで確かめてある。`本文: 判断: 例外が効く例に proj/node_modules を挙げない（2026-12-04 02:51）`・`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`

### follow-up の行き先

- hook の `SAFE_DIRS_RE` が判定を1つも変えていない（本文の `昇格の印:` の1行）: hook の仕組みについての発見で、この PR は hook を変えないので、`promotion` のエントリにせずここに回す。統括へ報告する（`.oe/report-704.md` と PR #705 の本文の「この PR では直していないこと」の節）。一覧を消すか残すかは、hook を扱う作業の担当が決める。`本文: 判断: 例外が効く例に proj/node_modules を挙げない（2026-12-04 02:51）`
- `rm -rf ../.` が hook を通る: 統括へ報告する（同じ2か所）。起票するかは統括と owner が決める。`rm` 自身が断るかを実機で確かめていないことも報告に書く。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`
- 決まりの「3. Exceptions」節の見出し「blocked patterns that are safe」が hook との関係を分かりにくくしている: 統括へ報告する（同じ2か所）。決まりのほかの節は直さない境界だった。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`
- `canonical/CATALOG.md` の careful-operations-rule の行が古い: 統括へ報告する（同じ2か所）。同じ文の写しではないので、この PR では直していない。`本文: Step 2: 写しの探索と検査（2026-12-04 02:52）`
- PR #699 の要約がホームから書いたパスを書いていない: 統括へ報告する（同じ2か所）。要約は PR #699 とぶつかるので直さない境界だった。`本文: Step 2: 写しの探索と検査（2026-12-04 02:52）`

### 事実・失敗

- 最初に添えた括弧「(a path written from home … counts as absolute)」は、hook がしていない分類（パスが絶対かどうか）を主張していた。knowledge item の教訓に従って対象を1つずつ hook に通していたが、自分で書いた括弧の言い方までは点検しておらず、実装SO が見つけた。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`
- Step 3 の節の時刻を時計を見ずに書いていた。PR #699 の episode にある失敗と同じ型である。`本文: 失敗: Step 3 の節の時刻を、時計を見ずに書いていた（2026-12-04 03:01）`
- 実装SO の指摘（採らなかったもの）: hook が止める相対パスの珍しい形（`rm -rf ./~/node_modules`・`rm -rf "~cache"` など）を説明するために、正規化と字面の照合を決まりに書く提案があった。決まりの作りを変えることになるので採らなかった。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`
- 実装SO の指摘（境界の外）: `rm -rf ../.` が hook を通る。follow-up に回した。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`
- 実装SO の指摘（境界の外）: 「3. Exceptions」節の見出し「blocked patterns that are safe」が分かりにくい。follow-up に回した。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`
- 自分で見つけた範囲外の発見: `canonical/CATALOG.md` の careful-operations-rule の行が古い。follow-up に回した。`本文: Step 2: 写しの探索と検査（2026-12-04 02:52）`
- 自分で見つけた範囲外の発見: hook の `SAFE_DIRS_RE` が判定を1つも変えていない。follow-up に回した。`本文: 判断: 例外が効く例に proj/node_modules を挙げない（2026-12-04 02:51）`

### 決定と根拠

- Blocked の文にホームから書いたパスを入れた。「home」を home そのものだけと読むと、`~/proj/node_modules` が例外に入るように見えたからである。Codex の要約と1語ずつ同じにする形は棄てた。`本文: 判断: ホームから書いたパスを Blocked の文に名指しで入れる（2026-12-04 02:51）`
- 例外が効く例には、`SAFE_DIRS_RE` に実際に当たる `node_modules` と `./dist` だけを挙げた。`本文: 判断: 例外が効く例に proj/node_modules を挙げない（2026-12-04 02:51）`
- hook が止める相対パスの珍しい形のために、正規化と字面の照合を決まりに書く案は採らなかった。決まりは族だけを並べ、細かい照合は hook の実物を正本にする作りである。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`

### わかったこと

- hook は、パスが絶対かどうかを判定していない。先頭の `./` を落とした字面が `/`・`~`・`$HOME`・`${HOME}` で始まるか、`.`・`..` そのものかを見ている。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`
- hook の安全なディレクトリの一覧は、いまの判定を1つも変えていない。何にも当たらない正規表現に替えた写しでも、hook の判定のテストは `pass=311 fail=0` のままだった。`本文: 判断: 例外が効く例に proj/node_modules を挙げない（2026-12-04 02:51）`

### 昇格の判定

- Blocked の文にホームから書いたパスを入れ、同じく止めると書く: `not-required`。判断の中身は決まりの文そのものに書いてあり、文を読めば正しく使える。覆すには hook が `~` で始まる字面を止めるかを見ればよく、議論でなく確認で決まる。参照した材料は `bd_check_rm` と Step 1 の表。`本文: 判断: ホームから書いたパスを Blocked の文に名指しで入れる（2026-12-04 02:51）`
- 例外が効く例に `SAFE_DIRS_RE` に当たる名前だけを挙げる: `not-required`。正規表現を読めば決まることで、確認で覆る。参照した材料は `SAFE_DIRS_RE` の定義。`本文: 判断: 例外が効く例に proj/node_modules を挙げない（2026-12-04 02:51）`
- 正規化と字面の照合を決まりに書かず、細かい照合は hook の実物を正本にする作りを保つ: `not-required`。この単位の新しい判断ではなく、決まりの「Blocked」節がすでに「the scripts are authoritative for the exact matching」と書いている作りをそのまま使った。参照した材料は決まりの本文。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`
- 本文の `昇格の印:` の1行（`SAFE_DIRS_RE` が判定を変えていない）は、hook の仕組みについての発見で、この PR は hook を変えない。上の「follow-up の行き先」に回し、`promotion` のエントリにはしていない。

### 原則

- NG: hook の判定を説明する文に、hook がしていない分類（「絶対パスに数える」）を書く。OK: hook が止める字面の形を並べ、「同じく止める」と結果だけを書く。注入された knowledge item `01KZKASNHQ2WSJ3RM9XG435S2F` の教訓の1例で、新しい item は収穫しない（同旨が着地済みで、観測を書き戻した）。`本文: Step 3: 実装SO（弱・Codex 1レーン）の採否（2026-12-04 02:55）`

### 蒸留シグナル

- なし。decision・skill・rule・knowledge store への昇格は無い。`SAFE_DIRS_RE` の発見から「例外を書く前に、外す対象が止める側の集合に入っているかを、例外を外した写しで確かめる」という教訓は引けるが、見つかったのはこの1件で、再発しうるかを確かめられていないので収穫しない。`本文: 判断: 例外が効く例に proj/node_modules を挙げない（2026-12-04 02:51）`

### status

stable にする（PR を ready にするときにそろえる）。達成度は「達成」。issue の完了の条件の3つ（2つの節を読めば絶対パスの `node_modules` の削除が止まると読める・表のコマンドで決まりの読みと hook の終了コードが一致する・検査と検査のテストが2つの bash で通る）を満たした。`本文: Step 1: hook の実物に通した終了コード（2026-12-04 02:50）`・`本文: Step 2: 写しの探索と検査（2026-12-04 02:52）`

### 外部チェック（Step 4）

closure を書いたあとに `so-compare --codex-only` で、失敗の選択的な省略・follow-up の行き先・消える場所だけを根拠にした主張・ほかの文書への反映漏れの4点と、`本文:` の指す先が実在するかに絞って見せた（2026-12-04 03:02 ごろ・`model_resolved=gpt-6.1-sol`（設定の値）・`codex-cli 0.172.0`・57 秒・`tool_status=not_observed`）。

- 省略で1件の指摘があった。「事実・失敗」節が、実装SO の採らなかった指摘・境界の外の指摘と、自分で見つけた範囲外の発見を項目として挙げていなかった（別の節には書いてあった）。5項目を足した。
- 行き先・消える場所・ほかの文書への反映・`本文:` の指す先（22か所・6種類の見出しがすべて1つずつ実在）は、問題なしだった。行き先のうち統括への報告（`.oe/report-704.md`）は、この時点ではまだ書いていないとされた。報告は PR を ready にしたあと、統括へ送る前に書く。
