---
id: "01M9RB8NWJ8VS3CY5CMTW9B5C6"
title: "#653 Codex の子の登録と復帰を検証する"
date: 2026-12-14
type: episode
status: in-development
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
---

# #653 Codex の子の登録と復帰を検証する

reconstructed — 2026-12-10 の実装と実機確認を、PR と作業記録から再構成した。

## 初回実装と確認

- 設計 SO は Claude Opus 5.5 から、会話 ID をモデルの返答に頼らず、別会話や遅れた登録を試すという指摘を得た。
- 初回実装の head `946480b` を GPT-6.1 Sol が読み取り専用でレビューし、ブロッカーはなかった。
- Codex CLI 0.174.0 と専用 tmux サーバーで、子の委譲、初回登録、ペイン終了、`oe recover hint --all` による再開、`oe recover`、親への報告を確認した。lease・generation・会話 ID は同じで、新しい binding の PID と開始時刻が復帰先の前面プロセスと一致した。

## PR レビュー対応

- ID のない Codex lease を手動で復帰する案内に workspace・lease・generation を渡すコマンドを追加した。既存の root lease に Codex が名乗る場合は、binding と会話 ID の登録と同じ書き込みで、欠けている agent を補う。
- 未登録の Codex 会話からの親への報告を拒む。照合が失敗した場合にも復帰の案内を出す。平文ログを読めるときは zstd を必要としない。
- ログの ID と起動元の不一致、zstd の有無、手動復帰の案内、既存 root lease の再利用、未登録と登録済みの報告を回帰テストに加えた。

## 残ること

- #655 で、復帰時の権限の再現と起動待ちを扱う。
