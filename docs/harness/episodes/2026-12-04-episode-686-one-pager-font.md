---
id: "01M8YGFYTPTGFT7H2B7TMAJ6VN"
title: "#686 html-one-pager の本文のフォントを BIZ UDPGothic に替える"
date: 2026-12-04
type: episode
status: draft
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/686"
    reason: "本 episode の作業対象（owner が方針を承認した計画と、2026-12-02 の補足）"
tags: [skill, html-one-pager, font]
---

# #686 html-one-pager の本文のフォントを BIZ UDPGothic に替える

## なぜこの作業が始まったか

2026-11-27 に、調査の報告を読み物のページにする試しの中で本文のフォントを4つ見比べ、owner は BIZ UDPGothic が読む気の起きる中間の書体だと判断した。そのあと見本の判断ボードを BIZ UDPGothic で見て「読みづらいところは無い。全部そろえてよい」と決めたので、`html-one-pager` が作るページの本文のフォントを IBM Plex Sans JP から BIZ UDPGothic に替える。BIZ UDPGothic には太さが 400 と 700 しか無いので、中間の太さ（500）の指定も標準か太字に寄せる。

## この単位の入力

- brief: 統括の委譲の書面（gitignored の作業層）。owner が方針を承認した見た目の小さな直しなので、認識合わせと plan は省く。設計SO も省き、実装SO（弱・Codex 1レーン）と Copilot 1ラウンドとテストは通す。
- scope: `template.html` のフォントの読み込み、`page.css` の `--font-body`、本文のフォントに当たる `font-weight: 500`、見本の作り直し（作業層に置き、artifact には公開しない）。申し送りとして、`SKILL.md` の「artifact に公開したページは1枚だけで、ほかのファイルを解決しない」という文を、Artifact の道具の説明に照らして直す（確かめきれなければ直さずに報告する）。
- 境界: 凍結した過去の文書の IBM Plex の名前は直さない。調査の報告の読み物の形（#687）は扱わない。配布先の実物を直接編集しない。sync を実行しない。
- 注入された knowledge item: 0件（統括が候補 104 件を見て採用なしとした）。

## 作業の記録

### Step 0: 着手（2026-12-04 02:51）

- baseline: `origin/master` `d6b2c24`。
- worktree: `wt switch --create 'ui/#686_one_pager_font' --base master`。接頭辞は `branch-naming` の表の「UI・表示に関わる変更」に当たる `ui/` にした。過去の `html-one-pager` の変更は部品を足すものだったので `feat` だったが、この単位は見た目だけを変える。
- 変更前のテスト: `canonical/skills/html-one-pager/tests/` を `python3 -m unittest discover -s tests` で回し、Python 3.13.5 と `/usr/bin/python3`（3.9.6）の両方で 526 件が通った。
- 変更前の描画: `examples/` の JSON 12 件を、`--tmux off --now 2026-12-04T12:00:00+09:00` を付けて、断片（artifact に公開する形）と `--standalone` の両方で作った（24 件。本文の HTML がある見本は `--body` を付けた）。置き場は hub の根の作業層 `tmp/686-one-pager-font/before/`。
- Google Fonts の CSS を `family=BIZ+UDPGothic:wght@400;700&family=IBM+Plex+Mono:wght@400;500` で取り、BIZ UDPGothic の `font-weight: 400` と `700` の宣言が 124 件ずつ返ることを確かめた（2026-12-04 02:51 ごろ・HTTP 200）。
