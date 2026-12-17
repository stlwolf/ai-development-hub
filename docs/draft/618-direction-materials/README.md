# #618 の議論の材料（2026-12-18）

#618（orchestration-engine の現在地と方向性）の議論の資料 `projects/orchestration-engine/docs/discussions/2026-12-18-discussion-618-direction-blueprint.md` が引く材料である。

- 2026-12-18 の夜に、別々の文脈の子（subagent）が読んでまとめた。人の確かめは通っていない。
- 資料の本文は「材料N」と書いて、ここのファイルを引く。
- 各ファイルの先頭の「結論」だけで、何が分かったかは読める。本体は、数字と出どころを引き直すためのものである。
- 行番号（L や「:」の後ろの数字）は、master の `486ce0f` か `3625bcd` の行である。

| 材料 | ファイル | 中身 |
|---|---|---|
| 1 | `01-engine-code-now.md` | コードと文書から見た engine のいまの姿（束ごとの行数・依存・README との食い違い・方向を縛る decision・直近2か月の投資先） |
| 2 | `02-open-engine-issues.md`・`02-open-engine-issues-assign.tsv` | open の `area:engine` の issue 94件を束ね、土台の3案がどの issue を動かすかを判定した（判定は推測） |
| 3 | `03-external-comparison.md` | 外の事例と研究ノートとの比べ。部品ごとの表、3案の利点と欠点、数字を使う前に原典で確かめる主張 |
| 4 | `04-flow-and-manual-work.md` | ゲート0〜6 と、統括と owner が手で回している仕事。11-18 の決定が入ったか |
| 5 | `05-owner-words-decisions-questions.md` | 方向性に関わる issue に散らばった owner の言葉・決まったこと・未決の問い18個と、その依存 |
