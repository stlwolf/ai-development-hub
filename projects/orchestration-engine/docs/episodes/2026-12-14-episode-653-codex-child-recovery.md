---
id: "01M9RB8NWJ8VS3CY5CMTW9B5C6"
title: "#653 Codex の子の登録と復帰を検証する"
date: 2026-12-14
type: episode
status: stable
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/653"
    reason: "作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/pull/768"
    reason: "実装とレビュー"
  - type: reference
    ref: "projects/orchestration-engine/docs/plans/2026-12-14-plan-653-codex-child-recovery.md"
    reason: "承認済みの方針と合格条件"
promotion:
  - subject: "最初の委譲指示で子自身が会話 ID を登録する"
    verdict: not-required
    ref: "本文: 初回実装と確認"
  - subject: "Codex の同じ generation では最初に登録した会話で復帰と報告を行う"
    verdict: not-required
    ref: "本文: PR レビュー対応"
---

# #653 Codex の子の登録と復帰を検証する

reconstructed — 2026-12-10 の実装と実機確認を、PR と作業記録から再構成した。

Codex の委譲子が落ちると、復帰に必要な会話 ID を手で探す必要があった。案内から同じ会話を開き、同じ lease に戻せるようにした。

## 初回実装と確認

- 設計 SO は Claude Opus 5.5 から、会話 ID をモデルの返答に頼らず、別会話や遅れた登録を試すという指摘を得た。
- 初回実装の head `946480b` を GPT-6.1 Sol が読み取り専用でレビューし、ブロッカーはなかった。
- Codex CLI 0.174.0 と専用 tmux サーバーで、子の委譲、初回登録、ペイン終了、`oe recover hint --all` による再開、`oe recover`、親への報告を確認した。lease・generation・会話 ID は同じで、新しい binding の PID と開始時刻が復帰先の前面プロセスと一致した。

## PR レビュー対応

- Codex の同じ generation では、最初に登録した主の会話を復帰と報告に使う。
- ID のない Codex lease を手動で復帰する案内に workspace・lease・generation を渡すコマンドを追加した。既存の root lease に Codex が名乗る場合は、binding と会話 ID の登録と同じ書き込みで、欠けている agent を補う。
- 未登録の Codex 会話からの親への報告を拒む。照合が失敗した場合にも復帰の案内を出す。平文ログを読めるときは zstd を必要としない。
- ログの ID と起動元の不一致、zstd の有無、手動復帰の案内、既存 root lease の再利用、未登録と登録済みの報告を回帰テストに加えた。

## 残ること

- [#655](https://github.com/stlwolf/ai-development-hub/issues/655) で、復帰時の権限の再現と起動待ちを扱う。
- [#761](https://github.com/stlwolf/ai-development-hub/issues/761) で、Codex から SO を起動する際の承認経路を扱う。

## closure（2026-12-14）

- 達成度は達成。初回実装の実機結果は `本文: 初回実装と確認`。レビュー修正と `master` の競合解消後、Bash 3.2 の関連テスト7本（1,345件）と ShellCheck の警告レベル検査が通過した。競合解消後の実機での再検証は行っていない。
- 次の消費者は Codex の復帰経路を保守する人と #655 の担当者。SO の起動時に認証や権限で止まった件は #761 に引き継ぐ。行き先は `本文: 残ること`。
- 最初の委譲指示で子自身が会話 ID を登録する（not-required）。代替案を選ばなかった理由は計画の「方針」に記録した。
- Codex の同じ generation では最初に登録した会話で復帰と報告を行う（not-required）。運用上の扱いを `bin/README.md` に記録し、コードと回帰テストで確認した。
- Step4 辞退: status 更新時に PR 本文・レビュー・テスト結果の照合と、未完了事項の行き先の確認を行った / 既存チェックで覆った観点: 省略チェック、routing、evidence anchor、back-propagation / 未実施観点と判断: 独立した外部チェックは未実施。既存の確定事項を記録する更新であり、新しい設計判断を含まない。
