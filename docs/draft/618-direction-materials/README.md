# #618 の議論の材料（2026-12-18）

#618（orchestration-engine の現在地と方向性）の議論の資料 `projects/orchestration-engine/docs/discussions/2026-12-18-discussion-618-direction-blueprint.md` が引く材料である。

- 2026-12-18 の夜に、別々の文脈の子（subagent）が読んでまとめた。人の確かめは通っていない。
- 資料の本文は「材料N」と書いて、ここのファイルを引く。
- 各ファイルの先頭の「結論」だけで、何が分かったかは読める。本体は、数字と出どころを引き直すためのものである。
- 行番号（L や「:」の後ろの数字）は、master の `486ce0f` か `3625bcd` の行である。
- 各ファイルの見出しと本文の「A1」〜「A8」は、子に付けた名前で、材料1〜8 と同じものを指す。

| 材料 | ファイル | 中身 |
|---|---|---|
| 1 | `01-engine-code-now.md` | コードと文書から見た engine のいまの姿（束ごとの行数・依存・README との食い違い・方向を縛る decision・直近2か月の投資先） |
| 2 | `02-open-engine-issues.md`・`02-open-engine-issues-assign.tsv` | open の `area:engine` の issue 94件を束ね、土台の3案がどの issue を動かすかを判定した（判定は推測） |
| 3 | `03-external-comparison.md` | 外の事例と研究ノートとの比べ。部品ごとの表、3案の利点と欠点、数字を使う前に原典で確かめる主張 |
| 4 | `04-flow-and-manual-work.md` | ゲート0〜6 と、統括と owner が手で回している仕事。11-18 の決定が入ったか |
| 5 | `05-owner-words-decisions-questions.md` | 方向性に関わる issue に散らばった owner の言葉・決まったこと・未決の問い18個と、その依存 |
| 6 | `06-pending-recommendations.md` | 12-02 の夜の調査が5つの issue に残した「owner が決めること」19項目。1件ずつ「答え:」の行に書き込める |
| 7 | `07-state-stores.md` | engine がいま持つ状態の置き場 28 か所と、1つの委譲を記録だけから復元できるか（研究ノートの最小の部品との対応） |
| 8 | `08-fixed-task-candidates.md` | 統括の回し方を自分の記録で比べるための、固定の課題の候補 23件（merge 済みの fix の PR から。合否はその PR が足したテスト）。答えが漏れる心配と避け方 |
