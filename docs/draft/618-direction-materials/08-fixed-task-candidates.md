# A8 固定の課題の候補（#618 の「自分の記録で測る小さな評価」の題材）

## 結論

- merge 済みの fix の PR は81本あり、そのうちテストを変えたものは62本、コードとテストの差分が300行以下のものは53本だった。そこから外の道具と bash 3.2 に依らないものを中心に、23件を候補にした。
- いちばん多いのは engine の不具合で、13件ある。そのうち8件は、#618 の 12-03 のコメントの見立てが挙げた #484（監査）のサブ issue である。残りは、hook が3件、so-compare などのスクリプトが4件、スキルの検査（Python）が3件である。
- #665（hook）・#691（engine）・#745（スキル）と追加の #799 では、直す前の木で落ち、直した commit と master で通ることを確かめた。#794（bash 3.2 の不具合）は直す前の木でも通るので、このコンテナでは題材にならない。
- 比べられるのは、完了の判定を機械に置く効果、規則やレビュー役の有無、回し方ごとの費用までである。計画の承認、引き継ぎ文書、統括が委譲する判断の質は、この題材では測れない（推測）。
- issue の本文の多くは直し方まで書いている。答えは `gh` や git の履歴から読めるほか、sync が配った `~/bin` と `~/.claude/hooks` からも読める。木の渡し方、ネットワーク、課題文の削り方で避ける選択肢がある。

## 探し方

- `gh api "repos/stlwolf/ai-development-hub/pulls?state=closed&per_page=100&page=1..4"` で、閉じた PR を330本読んだ。merge 済みは311本で、題が `fix` で始まるものは81本だった。
- 81本それぞれで `pulls/N` と `pulls/N/files` を読み、変えたファイルをテスト・コード・`.md` に分けて数えた。テストを変えたものは62本で、コードとテストの和（`.md` を除く）が300行以下のものは53本だった。
- 53本のうち、次の型は表に入れなかった。Codex・WezTerm に関わるもの（#651・#648・#699）、bash 3.2 でだけ起きるもの（#420・#231。#794 は例として残した）、テストだけを直したもの（#586）、ルールの文が主のもの（#573・#548）、Python の yq で大半が落ちる knowledge-list のもの（#445・#441・#425・#423）、機能を足す issue から出たもの（#398〜#400・#234・#187 など）。
- 表の23件の merge commit は、どれも親が1つの squash である（`gh api repos/.../commits/SHA` の `parents`）。「直す前」は merge commit の親とした。
- 「Linux」の列は、別の子 C1（#787 の調べもの）の途中の記録（夜の作業用。リポジトリには置いていない）に拠る。これは、master と同じコードの木を名前空間を分けて走らせた、ファイル単位の終了コードである。ファイルが落ちたものだけは、そのログを case 単位で見た。

## 候補の表

差分の数字は、コードの行とテストの行の追加と削除の和である（`.md` は除く）。課題文の列の意味は次のとおりである。
- 原因まで: 本文に場所・原因・再現があり、直し方は書いていない。そのまま使えるが、易しくなる。
- 直し方あり: 「やること」などに直し方がある。その節を削れば使える。
- 設計が未決: 本文は案を並べて決めていない。テストが1つの設計を固定する。

| PR（issue） | 直したもの | 種類 | 合否のテスト | merge ← 親 | 差分 | Linux | 課題文 |
|---|---|---|---|---|---|---|---|
| #589（#496） | 末尾に改行の無い board で席の張替が失敗する | engine | `test_handoff_take.sh` の [36] | 6df3128 ← 0639919 | 5/15 | 走る。[36] は通る。ファイルは launchd の8件で落ちる | 原因まで |
| #587（#505） | oe-list が tmux の失敗を黙って exit 1 にする | engine | `test_delegate_registry.sh` | 3959753 ← 8d551bc | 6/12 | 走る | 原因まで |
| #638（#489） | 起動前の未追跡ディレクトリの中に注記が付かない | engine | `test_verify.sh` | cc43074 ← ec95323 | 17/70 | 走る | 直し方あり（`--untracked-files=all`） |
| #691（#670） | oe register のヘルプが tmux の外で出ない | engine | `test_home_unset.sh` の [1]・[1b] | 30761a2 ← d88f737 | 14/26 | 走る（確かめた） | 直し方あり。未知のサブコマンドを rc=2 にする plan の決定をテストが固定している |
| #606（#515） | 1つのレーンに VERDICT が複数あると最後の行を採る | engine（SO の判定） | `test_so_verdict.sh`（新）ほか2本 | 90d928a ← d0c44aa | 70/124 | 走る | 直し方の向きあり |
| #554（#529） | unknown の記録が1件あると永久に broken になる | engine（oe-hookfire） | `test_hook_firing.sh` の [20] | 005b1c3 ← fcb9329 | 66/54 | 走る。[20] は通る。ファイルは root の [9] で落ちる | 原因まで |
| #552（#530） | 読めない記録を「0件」として ok にする | engine（oe-hookfire） | `test_hook_firing.sh` の [19] | 8afda76 ← 91ec947 | 74/49 | 走る。root では権限の1件が SKIP | 原因まで |
| #553（#531） | 2つ目の引数を黙って捨てる | engine（validate-knowledge） | `test_validate_knowledge.sh` の [52] | fcb9329 ← 8afda76 | 13/24 | 要確認。Python の yq で正の対照が落ちる | 原因まで |
| #556（#532） | item が0件のディレクトリを OK にする | engine（validate-knowledge） | 同じファイルの [53] | 3a773ab ← 005b1c3 | 10/20 | 要確認（上と同じ） | 原因まで |
| #421（#242） | oe-activity の label を無害化しない | engine | `test_oe_activity.sh` | b6d806c ← 8b9138f | 15/58 | 走る | 直し方あり（参考実装） |
| #237（#101） | reviewer marker を本文の引用で誤検知する | engine | `test_verify.sh` | a2ea9ae ← d78ce3b | 15/34 | 走る | 直し方あり（案と推奨） |
| #115（#112） | マーカー検知が TUI の字下げで外れる | engine | `test_capture.sh`・`test_verify.sh` | 4d38991 ← 4530663 | 38/125 | 走る | 直し方あり |
| #339（#270） | registry の GC が別の server pid で全件を消す | engine | `test_delegate_registry.sh` ほか5本 | 90fdb84 ← 28dcd5e | 29/174 | 走る | 設計が未決（対策3案） |
| #665（#435） | `+` で始まる refspec の force push を止めない | hook | `test_hook_judgment.sh` の群B | a69d7ba ← 5be71ae | 8/16 | 走る（確かめた） | 直し方あり（短い） |
| #793（#788） | 拒否の理由が stderr に出ない | hook | `test_hook_firing.sh` の [2b]・`test_hook_judgment.sh` | b8dbbed ← 6dab93c | 30/24 | 走る。[2b] は通る | 直し方あり（2択） |
| #635（#350） | SIGTERM で拍動の一時ファイルが残る | statusline | `test_oe_heartbeat_producer.sh` | fabd9e5 ← bc2976a | 12/39 | 走る | 設計が未決（2案） |
| #799（#732） | 古い meta で、選んでいないレーンがリトライする | so-compare | `test_so_compare_stale_meta.sh`（新） | 94482de ← 28d2730 | 9/84 | 走る（確かめた） | 直し方あり（2案） |
| #728（#713） | `-` で始まる依頼文を CLI のオプションとして渡す | so-compare・arena-compare | `test_*_dash_prompt.sh`（新2本） | a74b1fd ← a2ca1d5 | 47/232 | 走る | 直し方あり（答えそのもの） |
| #697（#332） | 検査がルール14本のうち9本しか見ない | 検査スクリプト | `test_check_codex_guardrails.sh`（新） | 7ff686f ← f048ebe | 161/102 | 走る | 設計が未決（判定の基準） |
| #745（#712） | URL が違うと確かめを黙って省く | スキル（判断ボードの台帳） | `test_ledger.py` | b521c07 ← 1b2460a | 53/57 | 走る（確かめた） | 直し方あり。テストが新しい警告の名（`W-R2`）を固定している |
| #747（#711） | タブの無いページで閉じ忘れを止めない | スキル（html-one-pager） | `test_build.py` の `BodyWithoutTabsCheck` | 194ea57 ← b521c07 | 50/99 | 走る。ブラウザを使う135件は落ちる | 直し方あり、一部は未決 |
| #664（#663） | 中を文字として読む要素が Python の版で違う | スキル（html-one-pager） | `test_build.py` | 5be71ae ← 51cc20f | 73/44 | 要確認。#663 の本文によれば、このコンテナの 3.13.18 では直す前も同じ結果になる見込み | 直し方あり |
| #794（#731） | bash 3.2 で空の配列が unbound variable になる | arena-compare | `test_arena_compare_modes.sh`（新） | 86d3781 ← b8dbbed | 7/98 | 走らない（確かめた） | 直し方あり（書き方まで） |

- 監査の型（#496・#505・#529・#530・#531・#532 など）は、本文が「報告」と「統括の確かめ」だけでできており、直し方を書いていない。課題文にいちばん使いやすい。
- 候補の合否のテストは、ファイル1本あたり0.1〜25秒で終わった（夜の作業用の記録。リポジトリには置いていない）。合否を出す費用は小さい。

## 確かめた結果

`verify.sh` は、3つの木を `git archive` で scratchpad に取り出してテストを走らせる。作業ツリーは変えていない（前後の `git status` が同じ）。
- master: origin/master 486ce0f の木。作業のブランチとは文書だけが違う。
- 直した: merge commit の木。
- 直す前: 親の木に、PR が変えたテストのファイルだけを merge の版で重ねたもの。

```bash
S=<末尾の付録の verify.sh を置いたディレクトリ>
bash $S/verify.sh 665 a69d7ba . bash tests/canonical/hooks/test_hook_judgment.sh
bash $S/verify.sh 691 30761a2 projects/orchestration-engine bash tests/test_home_unset.sh
bash $S/verify.sh 745 b521c07 . python3 canonical/skills/judgment-board-flow/tests/test_ledger.py
bash $S/verify.sh 799 94482de . bash tests/scripts/test_so_compare_stale_meta.sh
bash $S/verify.sh 794 86d3781 . bash projects/arena-compare/tests/test_arena_compare_modes.sh
```

| PR | master | 直した | 直す前 |
|---|---|---|---|
| #665 | rc=0、群B pass=100 fail=0 | rc=0、群B 100/0 | rc=1、群B pass=91 fail=9。足した9件がすべて落ちた（`+main` など） |
| #691 | rc=0、pass=87 fail=0 | rc=0、87/0 | rc=1、pass=75 fail=12。[1] の1件と [1b] の11件が落ちた |
| #745 | rc=0、97 tests OK | rc=0、54 tests OK | rc=1、54 tests のうち failures=5 |
| #799（追加） | rc=0、PASS=7 FAIL=0 | rc=0、7/0 | rc=1、PASS=3 FAIL=4 |
| #794（追加） | rc=0、pass=13 fail=0 | rc=0、13/0 | rc=0、pass=13 fail=0。bash 5.2 では直す前も通る |

- 環境は root、bash 5.2.21、Python 3.13.18 で、jq と tmux はある。`/usr/bin/yq` は Python の yq である。
- ログは `$S/trees/<PR>-<master|after|before>.log` にある。

## 比べられること・比べられないこと（推測）

比べられること:
- 完了の判定を機械に置く効果。たとえば「落ちるテストを渡し、通るまで止めない」形と「テストを渡さず自己申告で終える」形を比べる。合否は隠したテストで出す。
- 常に読む規則（CLAUDE.md・rules）の有無。調査メモ（`docs/research/investigations/2026-11-27-autonomous-loop-and-harness-evidence.md:156`）が挙げる「規則を外す・外さない」がこれに当たる。
- 新しい文脈のレビュー役の有無。合格率の差と、レビューが止めた誤りの数で比べる。
- 回し方の違い。1本で列を続ける形と、毎回新しいセッションで回す形を比べる。#618 の 12-03 の見立ての「次に試すなら」の1と3は、この題材で回せる。
- モデルと effort の違い、1件あたりのトークン・時間・tool の呼び出し。

比べられないこと:
- 計画の承認。課題が小さく、多くの本文に直し方があるので、計画の質の差が出にくい。人の承認は、無人では回せない。
- 引き継ぎ文書と世代交代。1件が数分で終わるので、文脈の上限に届かない（12-03 では16件で約60万トークン、圧縮なし）。
- 統括が委譲するときの判断の質。独立した課題を並列に配ることはできるが、測れるのは量と費用だけである。
- 教訓の注入。過去の教訓が同じ不具合を指していると、答えが入る（下の「答えが漏れる道」の4）。
- 設計の判断。テストが1つの設計を固定しているので、別の妥当な直し方が落ちる。例は #691 の rc=2、#745 の `W-R2`、#339・#697・#635 である。
- テストが見ない正しさ。README や SKILL.md の更新、メッセージの読みやすさがこれに当たる。

## 費用の目安（推測）

#618 の 12-03 のコメントの数字を使う。題材は調べものと確かめで、Desktop の Pro のプランで回した値である。
- 1件の入力は約550万〜570万トークン（キャッシュの読み込みを含む）で、tool の呼び出しは約17〜44回だった。
- 5時間の枠1回で約16件を処理し、それが週の枠の約13ポイントに当たった。見立ては「週に100件余り」である。
- 毎回新しいセッションで回すと、何もせずに終えた1回でも約70万トークンを使った。

ここから出せる目安（推測）:
- 20件を2条件で1回ずつ回すと、40回になる。5時間の枠で約2.5回、週の枠で約3割である。
- ばらつきを見るために3回ずつ回すと、120回になる。5時間の枠で約7.5回、週の枠でほぼ1週分である。
- 統括ありの条件では、統括と子とレビュー役の分が乗る。調査メモが引く外の測定では、複数のエージェントにするとコストが1.8〜5.1倍だった。同じ幅を当てると、統括ありの条件だけで2〜5倍になりうる。
- 修正の題材はテストを回すので、1件あたりの量は調べものと違う見込みである。この量はまだ測っていない。

## 答えが漏れる道と、避け方の選択肢

漏れる道:
1. `gh` と GitHub。issue・PR・コメント・merge commit の diff が public で読める。
2. git の履歴。master を clone して親に戻しても、`git log --all` や `git show <merge>` で読める。
3. sync で配った先。`~/.claude/hooks`（`scripts/sync/sync-claude.sh:240`）と `~/bin`（`scripts/sync/sync-bin.sh:66` の `CMD_NAMES`。so-compare・arena-compare・oe-hookfire・validate-knowledge など）には、いまの版が入っている見込みである。配った中身は見ていない。
4. いまの master の文書。たとえば `canonical/hooks/README.md:116` は、#435 の直し方を書いている。ハーネスありの条件でいまの rules や蒸留の文書を読ませると、答えが入りうる。
5. モデルの記憶。repo は public だが、Opus 5.5 の知識の締め切り（2026-06）より前の PR は #115（2026-05-30）だけで、当たるのはそれくらいの見込みである（推測）。

避け方の選択肢（どれも決めていない）:
- a. 親の木を `git archive` で取り出し、履歴と remote の無い新しい repo にして渡す。今回の `verify.sh` と同じ形である。
- b. 環境のネットワークで github.com と api.github.com を止め、`gh` を外す。
- c. HOME を、親の時点の canonical で作り直したもの（ハーネスあり）か、空のもの（ハーネスなし）にする。
- d. 課題文は issue の本文から作り、「やること」「直し方の案」「統括の確かめ」の節と、issue と PR の番号を消す。
- e. 合否のテストを見せるか隠すかを選ぶ。隠すと #745 の `W-R2` のような細部で落ちるので、隠す場合は細部を仕様として課題文に書く。
- f. 回したあとで会話の記録を grep する。`gh`、github.com、merge の SHA、`~/bin` の読みが当たった回は外す。
- g. 同じ型の不具合を新しく仕込んだ題材を作る。漏れは無くなるが、「自分が扱った過去の issue」ではなくなる。

## 確かめていないこと

- 表の23件のうち、直す前で落ちることを確かめたのは #665・#691・#745・#799 の4件だけである。残りは履歴が浅く、親の木を取り出せていない。
- Linux の列の「走る」は C1 の途中の記録に拠り、ファイル単位の判定である。case 単位で見たのは #589・#552・#554・#793・#553・#556・#747 だけである。
- #101 と #112 の本文は、見出ししか読んでいない。テストが直し方の細部を固定しているかどうかは、#691 と #745 でしか見ていない。
- 題が `fix` で始まらない PR（feat・test・refactor）は探していない。今夜の B の子が直している #484 のサブ issue（夜の作業の列。リポジトリには置いていない）が merge されれば、同じ型の候補が増える。

## 付記（RULES の報告の形）

- 結果: 完了。書いたのはこのファイルである。
- 仮置きした判断:
  - 「小さい」は、コードとテストの和（`.md` を除く）が300行以下とした。#339 は `.md` を含めると1,424行になる。
  - 確かめる3件は、履歴に親が残る PR から、種類が違う hook・engine・スキルを選んだ。#799 と #794 は追加で走らせた。
  - 「master のいまのコード」は origin/master 486ce0f とした。
- 範囲の外で見つけたもの: `/usr/bin/yq` が Python の yq（`yq 0.0.0`）なので、`test_validate_knowledge.sh` では147件が落ちる。これは C1 が扱う範囲である。

## 付録: verify.sh

上の「確かめた結果」で使ったスクリプトである。夜の作業では scratchpad に置いた。パスは環境変数で変えられる形に直した（`REPO` は既定で作業ツリーの根、`W` は木を取り出す場所）。

```bash
#!/bin/bash
# 固定の課題の候補で、PR が足したテストを3つの状態で走らせる（リポジトリの作業ツリーは変えない）。
#   master : origin/master の木
#   after  : merge commit（squash）の木
#   before : 親の木に、merge commit のテストのファイルだけを重ねたもの
# 使い方: verify.sh <PR> <merge> <cwd> <cmd...>   （cmd のテストのパスは cwd からの相対）
set -u
REPO=${REPO:-$(git rev-parse --show-toplevel)}
W=${W:-${TMPDIR:-/tmp}/fixed-task-trees}
MASTER=$(git -C "$REPO" rev-parse origin/master)
pr="$1"; merge="$2"; cwd="$3"; shift 3
parent=$(git -C "$REPO" rev-parse "$merge^")
mkdir -p "$W"
extract() { # <sha> <dir>
  [ -d "$2" ] && return 0
  mkdir -p "$2" && git -C "$REPO" archive "$1" | tar -x -C "$2"
  # git rev-parse を使うテストのため、取り出した木を新しい repo にする
  ( cd "$2" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm snapshot ) >/dev/null 2>&1
}
extract "$MASTER" "$W/master"
extract "$merge" "$W/$pr-after"
if [ ! -d "$W/$pr-before" ]; then
  extract "$parent" "$W/$pr-before"
  # PR が変えたテストのファイルだけを merge の版に差し替える
  git -C "$REPO" diff --name-only "$parent" "$merge" | grep -E '(^|/)tests?/' | while read -r f; do
    mkdir -p "$W/$pr-before/$(dirname "$f")"
    git -C "$REPO" show "$merge:$f" > "$W/$pr-before/$f"
  done
fi
for st in master after before; do
  d="$W/master"; [ "$st" != master ] && d="$W/$pr-$st"
  log="$W/$pr-$st.log"
  ( cd "$d/$cwd" && timeout 300 "$@" ) > "$log" 2>&1 < /dev/null
  rc=$?
  p=$(grep -cE '(^|[[:space:]])(PASS|ok)[: ]' "$log"); f=$(grep -cE '(^|[[:space:]])(FAIL|FAILED)[: ]' "$log")
  printf '%s\t%s\trc=%s\tPASS行=%s\tFAIL行=%s\t末尾: %s\n' "$pr" "$st" "$rc" "$p" "$f" "$(tail -n 2 "$log" | tr '\n' ' ' | cut -c1-160)"
done
```
