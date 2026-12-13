---
id: "01M9RB8NWJJEDB95D57NAN5DHD"
title: "#653 Codex の子を同じ lease に復帰させる"
date: 2026-12-14
type: plan
status: in-development
so:
  design: weak
  impl: weak
  reason: "変更範囲を既存の Codex の起動・登録・復帰に絞り、実機と回帰テストで確認する"
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/653"
    reason: "作業対象"
  - type: reference
    ref: "https://github.com/stlwolf/ai-development-hub/issues/653#issuecomment-7581316886"
    reason: "着手時の認識合わせ"
---

# #653 Codex の子を同じ lease に復帰させる

2026-12-10 に作業用の計画で承認を受けた範囲を、PR #768 のレビュー対応時に記録した。

## 方針

- 初回の委譲を受けた Codex の会話が作業前に `oe lease bind` を実行する。会話 ID は `CODEX_THREAD_ID` から取り、会話ログの ID・起動元とペインの前面プロセスを照合する。
- 同じ generation の復帰と親への報告には、最初に登録した会話を使う。親がログを作業ディレクトリや起動時刻だけで選ぶと、同じ場所で子を並行起動したときに区別できない。hook 登録や起動 API を前提にすると既存の起動経路も変わるため、子の最初の指示で登録する。
- `oe recover hint --all` は登録済みの会話を再開するコマンドを出す。ID が無い場合は、同じ workspace・lease・generation で一覧を開く。起動時の権限の再現と画面の待ち方は #655 で扱う。
- 通常の rollout と巻き戻し後の rollout で、ファイルに記録された会話 ID と起動元を確認する。

## 合格条件

- 初回登録、ペイン終了、案内からの復帰、親への報告を一往復で確かめる。同じ lease・generation・会話 ID を保ち、新しい binding の PID と開始時刻がペインの前面プロセスと一致する。
- 別会話、旧プロセスの再登録、照合に失敗したログで登録や報告を拒む。Claude の既存経路、古い lease の手動復帰、Bash 3.2 を回帰テストで確かめる。
