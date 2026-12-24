---
id: "01MAM8ZJRC09TW2MAC5KA8XD6Q"
title: "#820 tmux ごと落ちたあと、統括が子を同じ会話で開き直せるようにする — 作業の記録"
date: 2026-12-24
type: episode
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/820"
    reason: "作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/820#issuecomment-8036875711"
    reason: "着手時の認識合わせの確定版（深掘りなし）"
  - type: derived_from
    ref: "projects/orchestration-engine/docs/plans/2026-12-24-plan-820-reopen-lost-children.md"
    reason: "この記録に対応する plan"
tags: [orchestration, supervisor, delegation, lease, recovery, episode]
---

# #820 tmux ごと落ちたあと、統括が子を同じ会話で開き直せるようにする — 作業の記録

2026-12-20 に統括1体と子3体が tmux ごと落ちたとき、子の会話を開き直す1行が `oe recover hint --all` から出ず、会話の ID を人手で探して復帰させた。子の lease（統括と子が誰かを持つ記録）に、会話の ID が入っていなかったためである。

次の2つの節は、plan を書き終えたあと、同じ日のうちにまとめて書いた。

## 認識合わせと、いまの状態の確認（2026-12-24）

baseline は master `9b0810c0`。数は、この端末の記録を読むだけで数えた。

- 不具合はいまも再現する。開いている Claude Code の子の lease 38件のうち、33件に会話の ID が無い。この作業のために起こされた子の lease も同じだった。
- issue の3つ目の不具合（復帰した直後の子が親へ送れない）は、起票のあとに #639（PR #829・2026-12-22 にマージ）で直っていた。同じ止まり方の記録は、マージの前が21件、あとが0件である。あとの期間はまだ2日しかない。
- issue に無い材料が1つ見つかった。拍動の記録（heartbeat の sidecar）は、ファイル名が会話の ID で、中に lease の ID と世代を持つ。
  - 委譲の lease 113件のうち、世代まで一致する記録がちょうど1つなのは104件、0が8件、3つが1件だった。
  - 会話の ID の無い開いた子33件では、1つが29件、0が4件だった。29件とも、会話の記録が子の作業ディレクトリのフォルダに残っていた。
- owner は、子を開き直すコマンドを同じ PR に入れると決めた。

昇格の印: 会話の ID を拍動の記録から「候補」として引いてよいが、登録の根拠にはしない、という線の引き方

## 設計と、セカンドオピニオン（2026-12-24）

はじめの案では、親が新しいプロセスを binding に書き、画面が空くのを待って「復帰して」を送ることにしていた。設計のセカンドオピニオンで、この形の弱さが3つ見つかった。

- 親が binding を書くと、「生きていて ID も登録済み」が、子が復帰を終えたことを意味しなくなる（Codex）。
- 画面を見分けられないときも `oe send` は送るので、確認の画面に文字と Enter が入りうる（Codex と Claude）。
- ペインを開いてから binding を書くまでに失敗すると、もう一度実行しても毎回止まる（Claude）。

Claude が、`claude --resume <ID> "<最初の指示>"` で起こせば、binding の書き込みも、画面の待ちも、送信も要らないと指摘した。3つとも消えるので、この形に替えた。確認の画面が出たときに指示が残るかは確かめていないので、plan の I1（最初の指示つきの resume を先に試す）に置いた。

採らなかった指摘は2つある。

- 拍動の記録から引いた ID を owner が毎回確かめる案は、人の操作を増やすので採らない。残る危険（`/clear` の直後の数秒に落ちた場合）は plan に書いた。
- 30日で消える拍動の記録を残す案は、会話の記録も既定で30日で消えるので採らない。

ツールの障害が1つあった。Cursor のレーンは `Authentication required` で返らなかったので、Claude（claude-sonnet-5-6）に替えた。Codex は gpt-6.2-sol（設定から解決）である。

起動時の引数は、Claude Code の公式文書で確かめた。`--resume` でモデルと権限のモードは戻り、`--add-dir` は戻らない（https://code.claude.com/docs/en/sessions.md ）。effort が戻るかは書かれていない。

## ゲート3（plan の承認）と、作業の準備（2026-12-25）

owner は、plan のとおり進めると答えた。ここから下の節は、作業しながら書いている。
