---
id: "01KZRTSJ2VP8BZR0MF7QZRNYH7"
type: knowledge
status: active
date: 2026-08-12
trigger: "exit code がどこで返るかを数えるとき。帯の整理、help への契約の記述、「この verb は N を返さない」「N はこの意味だけだ」という主張を書くとき"
prediction: "ファイル内の literal な exit N を grep して、見つからなければ「その経路は無い」と結論する。source した関数の return が `|| exit` で伝播する経路は grep に映らないので、実在する経路を無いと言ってしまう。grep 自体は成功するので、確かめた手応えだけは残る"
source:
  ref: "projects/orchestration-engine/docs/episodes/2026-08-12-episode-309-help-exit-remaining-verbs.md"
landing: nl
observations:
  - date: 2026-09-06
    ref: "#359"
    state: followed
    note: "終了コードの契約を文字列でなく実行経路として決めた。孤児検出で当初 0/1 の2値にしていたが、走査に失敗した場合を『孤児あり』と同じ 1 で返しており、実装SOに『別の状態なのに区別できない』と指摘された。経路ごとに走らせて 0（孤児なし）/ 1（孤児あり）/ 2（判定できない）の3値へ分け、3値が区別できることをテストで固定した。掃除の側でも同じ3値を保った"
  - date: 2026-09-07
    ref: "#303"
    state: injected_not_used
    note: "注意書きは書いたのに肝心の値で踏んだ。plan に「exit code は書いて決まるものではない・経路ごとに走らせて確かめる」と明記し受け入れ基準にも入れたうえで、拒否用の終了コードを 3 と書いた。設計SO の3レーンが揃って、その 3 は so_verdict_exit が refuted に割り当てている値（lib/so-verdict.sh:119-125）で、oe-refute は so-compare の rc を 2 のときしか見ない（bin/oe-refute:243-249）ため、入力拒否が設計の反証に化けると指摘した。ソースを開いて確認し、値の提案を撤回した。走らせる前に値を書いた時点でこの item を外している"
  - date: 2026-10-13
    ref: "#283"
    state: followed
    note: "範囲外の各経路を stub で実際に通し、exit 0（検査の飛ばし）・exit 5（代入）・exit 1（WARN への丸め）を確かめた。ただし == null の行だけは通さずに隣の行と同じ結果と書いて取り違え、実装SO の指摘で通して直した"
  - date: 2026-10-13
    ref: "#424"
    state: followed
    note: "issue の表を写さず、変更前のスクリプトを stub で1か所ずつ通して exit 1・exit 0・exit 5 を確かめてから表を書いた。#283 で == null を通さずに書いて取り違えた行も、今回は id: null の item で通した"
  - date: 2026-10-16
    ref: "#427"
    state: followed
    note: "issue の表を写さず、jq の12か所を grep で拾って11か所を stub で1つずつ通し、表で確かめていないとされた5か所も exit 5 だと確かめた。範囲外の awk だけは読みで止まると書き（読みだけと明記した）、実装SO に半分誤りと指摘された。x=$(関数) の代入では関数の中で set -e が効かず、関数の中の失敗が空の値として流れる。grep に映らない経路の4つ目の形である"
  - date: 2026-10-17
    ref: "#442"
    state: followed
    note: "issue の表（2か所）を写さず、awk を呼ぶ3か所を stub で1つずつ通して、issue に無い3つ目（frontmatter の awk の失敗が MALFORMED に丸められて exit 0）を見つけた。awk を PATH から抜いた経路も変更前後で通し、変更前は exit 0・変更後は exit 2 であることを確かめてから、依存の検査に awk を足さない判断の根拠にした"
exclusions:
  - "関数を source していない自己完結したスクリプト（伝播の経路が無い）"
  - "実際に叩いて exit code を観測した場合（grep を根拠にしていない）"
---

exit code を数える作業は grep で足りるように見える。**足りない。exit code はファイル内の文字列ではなく、実行経路の性質である。**

`oe-ack` について「本変更で exit 1 を返す経路が無くなる」と書いた。根拠は `grep -n 'exit 1' bin/oe-ack` が空だったことである。**誤りだった。** `oe-ack` は `PANE="$(oe_reg_resolve "$TARGET")" || exit` で宛先を解決しており、`oe_reg_resolve` は解決できないラベルと曖昧なラベルに `return 1` する。それが `|| exit` でそのまま伝播する。実測すると 1 が返る。

**grep に映らない形が少なくとも3つある。**

- source した関数の `return N` が `|| exit` や `|| exit "$rc"` で伝播する（今回踏んだ形）。
- `rc=$?` で受けてから変数経由で `exit "$rc"` する。
- `exec` で別のコマンドに置き換わり、その終了コードがそのまま自分の終了コードになる（同じリポジトリの `oe-kick` が `oe-delegate` をこう呼ぶ）。

**この失敗は「調べ足りない」とは別種である。** 調べてはいて、ツールで分かる範囲を誤解している。だから手応えが残り、確かめた気になる。**しかも成果物に書くと、読み手には測定結果として届く。** 今回はコミット本文にまで入れてから、外部レビューの2レーンが独立に訂正した（1レーンは1回目の note で既に触れていたのに、こちらが読み落とした）。

次にどう行動を変えるか。(1) 「この verb は N を返さない」と書くなら、**grep ではなく実際に叩いて観測する**。異常系は副作用の前で短絡するので、たいてい安全に叩ける。(2) 叩けない経路（副作用が出る・環境を作れない）は、`source` している lib の `return` と `exec` の先まで辿る。**grep の対象をファイルではなく経路にする。** (3) 書けないなら「確かめていない」と書く。数え上げの主張は、根拠が grep なら grep と明示する。
