---
title: "ADR-008: 古い WEZTERM_UNIX_SOCKET は、ペインの番号を使わない操作だけ自動検出に戻す"
date: 2026-12-23
type: decision
related:
  - type: parent_issue
    ref: "https://github.com/stlwolf/ai-development-hub/issues/431"
    reason: "WEZTERM_UNIX_SOCKET が古いと wez が自動検出に戻らず失敗する"
  - type: supersedes
    ref: ADR-002-socket-selection-strategy.md
    reason: "オーバーライド優先順位の WEZTERM_UNIX_SOCKET（失敗したら即エラー）だけを置き換える。--socket と自動検出の決まりは変えない"
  - type: depends_on
    ref: "https://github.com/stlwolf/ai-development-hub/issues/673"
    reason: "変数のソケットへの接続を試すとき、wezterm cli が mux サーバを自動で起動しないようにする（--no-auto-start）"
tags: [socket, selection, wezterm, error-handling, stale-env]
---

# ADR-008: 古い WEZTERM_UNIX_SOCKET は、ペインの番号を使わない操作だけ自動検出に戻す

## ステータス

Accepted（2026-12-23 に owner が、#431 のコメントに並べた3案から選んだ）

## 判断

`WEZTERM_UNIX_SOCKET` のソケットが無いとき、またはファイルはあっても応答しないときの扱いを、操作で分ける。

| 操作 | 扱い |
|---|---|
| `wez discover`・`wez pane list`・`wez notify`（`--pane-id` なし） | 警告を stderr に出して、自動検出に戻る |
| `wez pane split`・`send`・`capture`・`kill`・`activate`、`wez notify --pane-id`、`wez layout apply` | 自動検出に戻らず、exit 1 で止まる。原因の変数・見つかったソケット・直し方を stderr に出す |

- `--socket` の明示は変えない。失敗したら、自動検出に戻らずに即エラーにする。名指しした接続先では、番号を使う操作も通る。ただし `layout apply` は、起点のペインを `WEZTERM_PANE` からしか取らないので、2つの変数を両方入れ直す必要がある（止まるときに、その形を出す）。
- つなぐソケットが変数と違うときは、`WEZTERM_PANE` を捨てる（自動検出に戻ったときと、`--socket` で別の WezTerm を名指ししたとき）。

## コンテキスト

ADR-002 は、`--socket` と `WEZTERM_UNIX_SOCKET` を同じ「明示の指定」として扱い、失敗したら即エラーにすると決めていた。人の指定ミスを黙って握りつぶさないためである。

ところが `WEZTERM_UNIX_SOCKET` は、人がコマンドに書く指定ではなく、WezTerm が自分の起こしたペインに渡す、引き継がれた状態である。WezTerm を起動し直すと、長く生きるシェル・Claude Code のセッション・tmux サーバの環境に、前のソケットのパスが残る。#431 は、この形の失敗を 2026-04-20 から 2026-11-19 までに5回記録している。

一方で、ペインの番号は同じ WezTerm の中でだけ意味を持つ。起動し直すと 0 から振り直されるので、古い番号のまま新しい WezTerm につなぐと、関係の無いペインに当たる。すべての操作を戻す直しを mock の `wezterm` で試すと、`wez pane kill 5` が新しい側のペイン 5 を閉じ、`wez pane send 5 …` が新しい側のペイン 5 に文字を送った。

## 選択肢

- **すべての操作を自動検出に戻す**: `unset` は要らなくなるが、起動し直す前の番号を覚えている処理が、関係の無いペインを閉じたり、そこへコマンドを送ったりする。
- **番号を使わない操作だけ戻す（採用）**: 通知が届かない件が自動で直り、別のペインを壊さない。ペインの操作は、`unset` するか `--socket` を渡すまで使えない。
- **戻さず、エラーの文だけ直す**: ADR-002 を変えずに済むが、通知は、気づいて `unset` するまで届かない。
- **`--auto-fallback` や `--socket auto` のような指定を足す**: 古い値を持つシェルやエージェントは、自分の値が古いことを知らないので、付ける理由に気づけない。
- **tmux の `update-environment` に変数を足す（dotfiles の側）**: アタッチし直したあとに開くペインにしか効かない。併用はできるが、`wez` の側を修正する代わりにはならない。

## 結果

- 変数のソケットが応答するときは、`wezterm cli list` を1回多く呼ぶ（応答を見てから使うため）。
- `wez_discover_socket` は黙ったままにする（discover の「ライブラリの関数は stderr に出さない」決まり）。警告と、番号を使う操作を止める判定は、CLI の側の `_wez_use_socket` と `_wez_warn_stale_env_socket` が持つ。`wez discover --quiet` と `--json` では警告を出さない。
- `wez discover` が古い変数でも成功するようになるので、その結果を `--socket` で渡す `oe-view` も動くようになる。`oe-view` は、接続先が変数と違うときは `WEZTERM_PANE` を呼び出し元のペインとみなさない（番号が古いため）。最後に元のペインへ focus を戻すところは飛ばし、前の viewer を閉じるかの判定でも使わない。
- WezTerm が2つ以上動いているときは、自動検出が新しいほうを選ぶ。`notify` の通知は、そちらに出る。選んだソケットは警告に出る。
- 検証は `tests/test_wez_stale_socket_env.sh`（mock の `wezterm` と、本物の Unix ソケットのファイルを使う）。実物の WezTerm では、この文書を書いた時点では確かめていない。
