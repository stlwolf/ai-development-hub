# wezterm-ai-mode

WezTerm の **Human Mode（tmux 維持）** と **AI Mode（`wezterm cli` 上乗せ）** を両立する `wez` CLI ツールキット。技術検証は [`projects/poc/wezterm-ai-mode/`](../poc/wezterm-ai-mode/) に凍結されたまま残す。

## ステータス

**Phase 1 完了** — `wez discover` + `wez pane` (list/split/send/capture/kill) + `wez notify` が動作し、Cursor / Claude Code / Codex CLI の3ツールで7ステップ統合フロー（discover → pane list → split → send → capture → notify → kill）の E2E 検証を完了。

その後に足したもの:

- **toast 通知の開通**（#86）: dotfiles の `.wezterm.lua` に Lua ハンドラを統合し、`wez notify` の user-var からデスクトップ通知が出ることを確認した（[VERIFICATION_MATRIX.md](docs/VERIFICATION_MATRIX.md) の A-1-4・[episode](docs/episodes/2026-06-16-phase2-dotfiles-lua-integration.md)）
- **`wez pane activate`**: split のあとに元のペインへフォーカスを戻す
- **`wez layout`**: preset（`lib/layouts/*.json`）から盤面を構築する（下の CLI リファレンス）

[Epic #20](https://github.com/stlwolf/ai-development-hub/issues/20) は close 済み。`wez agent`（Epic の Phase 3 の構想・中間層のリッチ化）は実装していない。

**既知制約**:
- capture の出力に tmux statusbar / prompt 装飾が混入する。`wez pane capture --raw` は ANSI escape を保持するオプション（CLI リファレンス参照）であり、装飾除去ではない。マーカー方式で回避可能。装飾を落とすフィルタやオーケストレータ向けの専用オプションは未実装。
- Cursor / Codex CLI のサンドボックス環境では `required_permissions: ["all"]` が必要（WezTerm の Unix ソケットへのアクセス制限）

## クイックスタート

```bash
# ソケット自動検出 + 接続確認
./projects/wezterm-ai-mode/bin/wez discover

# JSON 出力（スクリプト連携用）
./projects/wezterm-ai-mode/bin/wez discover --json

# 他スクリプトからソケットパスを取得
WEZTERM_UNIX_SOCKET=$(./projects/wezterm-ai-mode/bin/wez discover --quiet)

# ペイン操作
./projects/wezterm-ai-mode/bin/wez pane list
./projects/wezterm-ai-mode/bin/wez pane split --right --percent 30
./projects/wezterm-ai-mode/bin/wez pane activate <source-pane-id>   # split 後に元ペインへフォーカスを戻す
./projects/wezterm-ai-mode/bin/wez pane send <pane-id> "echo hello"
./projects/wezterm-ai-mode/bin/wez pane capture <pane-id> --lines 5
./projects/wezterm-ai-mode/bin/wez pane kill <pane-id>

# 通知（user-var 送信）
./projects/wezterm-ai-mode/bin/wez notify "Build Complete" "All tests passed"
./projects/wezterm-ai-mode/bin/wez notify --json --timeout 8000 "Deploy" "Production"
```

## CLI リファレンス

### `wez discover`

WezTerm の UNIX ソケットを自動検出し、`wezterm cli list` で接続を確認する。

```
Usage: wez discover [options]

Options:
  --json           JSON 出力（stderr 抑制）
  --quiet          stderr のステータスメッセージを抑制
  --verbose        --json 使用時にも stderr を有効化
  --socket <path>  ソケットパスを明示指定（自動検出をスキップ）
```

**ソケット解決の優先順位**:

1. `--socket <path>` フラグ
2. `WEZTERM_UNIX_SOCKET` 環境変数
3. `~/.local/share/wezterm/gui-sock-*` からの自動検出

`--socket`（1）が失敗した場合はフォールバックせず即エラー。`WEZTERM_UNIX_SOCKET`（2）のソケットが無いか応答しない場合は、警告を stderr に出して自動検出（3）に戻る（WezTerm を起動し直すと、長く生きるシェルや tmux に古い値が残るため。#431・ADR-008）。

**ペインの番号を使う操作は、古い変数から自動検出に戻らない。** `wez pane` の `split`・`send`・`capture`・`kill`・`activate`、`wez notify --pane-id`、`wez layout apply` は、exit 1 で止まり、原因の変数と直し方を stderr に出す。番号は WezTerm を起動し直すと 0 から振り直されるので、戻ると関係の無いペインに当たるためである。止まったら、`unset WEZTERM_UNIX_SOCKET WEZTERM_PANE` を打つか、`--socket <path>` で接続先を名指しし、`wez pane list` で番号を引き直す。`wez layout apply` は、起点のペインを `WEZTERM_PANE` からしか取らないので、`export WEZTERM_UNIX_SOCKET=<新しいソケット> WEZTERM_PANE=<引き直した番号>` のように両方を入れ直す。また、変数と違うソケットにつなぐとき（自動検出に戻ったとき・`--socket` で別の WezTerm を名指ししたとき）は、`WEZTERM_PANE` を使わない。

自動検出（3）では複数ソケットがある場合に mtime 降順 + 接続確認のハイブリッド方式で最適なものを選択する。

**JSON 出力スキーマ** (`--json`):

```json
{
  "socket": "/Users/you/.local/share/wezterm/gui-sock-12345",
  "pane_count": 3
}
```

### `wez pane`

WezTerm ペインの操作。ソケットは `wez discover` と同じ優先順位で自動解決される。`--socket` で明示指定も可能。

```
Usage: wez pane [--socket <path>] <subcommand> [options]

Subcommands:
  list      List all panes as JSON
  split     Split a pane to create a new one
  send      Send text to a pane
  capture   Capture text output from a pane
  kill      Kill (close) a pane
  activate  Activate (focus) a pane
```

#### `wez pane list`

```
Usage: wez pane list [options]

Options:
  --quiet          Suppress status messages on stderr
  --verbose        Show pane count on stderr
```

#### `wez pane split`

```
Usage: wez pane split [options] [-- PROG [ARGS...]]

Options:
  --right          Split horizontally, new pane on the right (default)
  --bottom         Split vertically, new pane on the bottom
  --left / --top   Other directions
  --percent <N>    Size of the new pane as percentage 1-100 (default: 50)
  --pane-id <ID>   Specify the source pane to split (explicit target)
  --target <T>     Targeting mode: self | parent-window | explicit
  --cwd <PATH>     Set working directory for the new pane
  --json           Output result as JSON
  --wait-ready     Wait until the new pane is ready for input
  --timeout <SEC>  Timeout for --wait-ready in seconds (default: 10)
```

`--wait-ready` はポーリングで新ペインの出力が安定するまで待機する（tmux auto-attach のタイミング問題を吸収）。

##### PROG パススルー（trailing `-- PROG ...`）

リテラル `--` 以降の引数は、新ペインが**デフォルトシェルの代わりに実行するプログラム（PROG）**として `wezterm cli split-pane -- PROG ...` にそのまま（argv で）渡される。`--` を付けなければ従来どおりデフォルトシェルを起動する（**完全後方互換**）。

```bash
# 新ペインのプログラムとして glow を直接起動（シェル/tmux 非経由・確実に描画される）
wez pane split --right --percent 40 --cwd "$dir" -- glow -p -- "$file"
```

PROG は argv 要素として渡るため、シェルを介さず（再トークナイズが起きず）メタ文字を含むパスも安全に渡せる。`oe-view`（`orchestration-engine`）の viewer ペインがこの経路で `glow` を起動する（新規 wez ペインのシェル rc が tmux 自動アタッチしてタイプ送信が実行されない問題を回避・DJ-4 #210）。`pane_id` / `--json` 出力は PROG の有無で不変。

##### ターゲティング規約（`--target`）

分割元ペインの解決方法を選ぶ。優先順位は **明示（`--pane-id` または `--target explicit`） > `self` > `parent-window`**。

- `self` — このコマンドが動作しているペイン（`WEZTERM_PANE` 環境変数から解決）を分割する。MVP では `WEZTERM_PANE` のみ対応（TTY 逆引きは将来）。明示 `--target self` で `WEZTERM_PANE` が数値でも実在しない（stale）場合は exit 3（`WEZ_EXIT_PANE_NOT_FOUND`）。
- `parent-window` — `self` のペインの `window_id` を `wezterm cli list` から引き、同ウィンドウ内の active pane（`is_active==true`）を分割元にする。`self` が解決できなければ `parent-window` も解決不能。`pane_id` / `window_id` は JSON が数値型でも文字列型でも一致するよう比較する。**`jq` 必須**（JSON から `window_id` / `is_active` を解決するため）。`jq` 未導入で明示 `--target parent-window` を指定した場合は `jq` 不在を示す明示エラーで exit 5（`WEZ_EXIT_PANE_OP_FAILED`）となる（`self`（`WEZTERM_PANE` のみ）と省略時デフォルトは `jq` 不要）。
- `explicit` — `--pane-id <ID>` を分割元にする。`--target explicit` 指定時は `--pane-id` が必須（無ければ usage error）。

`self` / `parent-window` を**明示**して解決できない場合（例: `WEZTERM_PANE` 未設定）は、フォールバックせず即エラー終了する（`wez discover` の「明示指定の失敗＝即エラー」思想に倣う）。

既知の限界: 同一 window に active pane が複数報告される場合は JSON 順の先頭を採る（通常 window あたり active 1 の前提）。`--target` を複数指定すると最後が勝つ。

###### 省略時デフォルトと後方互換

`--target` と `--pane-id` を**両方省略**した場合は `self` を試行し、解決できなければ `--pane-id` を省略して `wezterm cli split-pane` のネイティブ既定（`WEZTERM_PANE` が設定済みならそれ、未設定なら active pane）に委ね、`WARNING` を出す。

> **後方互換に関する注記**: `wezterm cli split-pane` のネイティブ既定は「`--pane-id` 省略時に `WEZTERM_PANE` を使い、未設定なら active pane にフォールバック」である。本変更でデフォルトが **「常に native 既定」→「`self` を `--pane-id` で明示渡し（解決不能時のみ native 既定にフォールバック）」** に変わった。B3 は native が使うのと同じ `WEZTERM_PANE` を明示渡しするので、`WEZTERM_PANE` が設定された端末では従来 native が選んでいたペインと同一ペインを分割する。解決不能時は `--pane-id` を省略し native の既定（`WEZTERM_PANE`→active pane）に委ねる。`wez pane split --bottom --percent 30 --wait-ready --timeout N` のような `--pane-id`/`--target` なしの呼び出し（`orchestration-engine` の `spawn.sh` 等）は壊れない。明示 `--pane-id N` の挙動は不変。

#### `wez pane send`

```
Usage: wez pane send (<pane-id> | --pane-id <ID>) <text>
```

テキストを `--no-paste` モードで送信し、末尾に改行を追加。改行・復帰文字を含むテキストは拒否。

#### `wez pane capture`

```
Usage: wez pane capture (<pane-id> | --pane-id <ID>) [options]

Options:
  --lines <N>      Capture only the last N lines
  --raw            Include ANSI escape sequences (uses get-text --escapes)
```

デフォルトはプレーンテキスト（末尾空行ストリップ済み）。

#### `wez pane kill`

```
Usage: wez pane kill (<pane-id> | --pane-id <ID>) [options]

Options:
  --json           Output result as JSON
```

確認プロンプトなしで即座にペインを閉じる。

#### `wez pane activate`

```
Usage: wez pane activate (<pane-id> | --pane-id <ID>) [options]

Options:
  --json           Output result as JSON
```

指定ペインにフォーカスを移す（`wezterm cli activate-pane` 相当）。`split` はデフォルトで新ペインにフォーカスを奪うため、オーケストレータが作業ウィンドウのフォーカスを維持したい場合は `split` 直後に元ペイン id を `activate` してフォーカスを戻す。成功時は標準出力なし（`--json` 指定時のみ `{"pane_id":N,"status":"activated"}`）。

### `wez layout`

名付き JSON preset に沿ってペインの盤面（親1 + 子N）を機械的に構築する薄い上位層。既存の `wez pane split` プリミティブを preset 順に反復するだけの **wez 基盤専用・盤面構築のみ** のコマンド。**`jq` 必須**（preset 解析と map 出力に使用）。

`wez pane` と同様にソケットを1回だけ解決し、以降の `wezterm cli` 呼び出しは `WEZTERM_UNIX_SOCKET` 経由。エージェント起動コマンドは持たない（盤面のみ。`apply --json` で pane_id map を返すので消費側がそれを使う）。tmux delegate は対象外。

```
Usage: wez layout [--socket <path>] <subcommand> [options]

Subcommands:
  apply <name>   Apply a layout preset (splits from the root/self pane)
  list           List available preset names (lib/layouts/*.json)
```

> **非冪等（NON-IDEMPOTENT）に関する注記**: `layout apply` は create-only である。所有 marker や置換（`--replace`）は持たないため、**2 回 apply するとペインが倍増する**。「冪等」ではなく **「非冪等・clean baseline に対して再現的」** と理解すること。真の冪等（desired-state 差分）は本 PoC の範囲外。

#### `wez layout apply`

```
Usage: wez layout apply <name> [options]

Options:
  --focus <target>   Pane to focus when done (default: root). Either "root", a
                     step id from the preset, or a numeric pane id (literal).
                     An invalid target is rejected (exit 64) before any split.
  --json             Output result as JSON
```

処理順:

1. ソケットを解決し `WEZTERM_UNIX_SOCKET` を export（`wez_cmd_layout` が1回だけ）。未知サブコマンドは discovery より前に exit 64（`WEZ_EXIT_USAGE`）。
2. preset を **`ROOT` 解決より前**に読み・検証する。preset 名は `[A-Za-z0-9._-]+` のみ許可（`/`・`..` は exit 64）。不在は exit 1（`WEZ_EXIT_NOT_FOUND`）、schema・引数不正は exit 64（`WEZ_EXIT_USAGE`）。`jq` 未導入は依存失敗として exit 5（`WEZ_EXIT_PANE_OP_FAILED`、`parent-window` と一貫）。
3. `ROOT`（self ペイン = `WEZTERM_PANE`）を1回解決し実在確認。解決不能・stale なら exit 3（`WEZ_EXIT_PANE_NOT_FOUND`）。
4. focus 対象（既定 `$ROOT`、`--focus <target>`、preset の `focus`）を**分割前に検証**する。`"root"`・preset の step id・数値 pane id のいずれでもなければ split せず exit 64。
5. 各 step を順に **explicit `--pane-id $ROOT`** で分割する（`wez pane split` の省略時 active-pane フォールバックを踏ませない）。これにより親が**別ウィンドウを active にした状態でも** self 起点で同一盤面を再現する。
6. いずれかの split が失敗したら abort し、作成済みペインを**逆順に kill（rollback）** して exit 5（`WEZ_EXIT_PANE_OP_FAILED`）。`--json` 時は `{"status":"partial","root_pane_id":N,"created":[...],"failed_step":K,"rollback_failed":[...]}` を出力（`rollback_failed` は kill に失敗した orphan ペイン）。
7. 全 step 成功後、focus を復帰する（既定 `$ROOT`、`--focus <target>` で上書き、数値 `--focus` はリテラル pane id）。

**成功時 JSON 出力スキーマ**（`--json`）:

```json
{
  "status": "ok",
  "root_pane_id": 1,
  "window_id": 0,
  "panes": [
    {"id": "worker1", "pane_id": 101, "index": 0},
    {"id": "worker2", "pane_id": 102, "index": 1}
  ]
}
```

`window_id` は root ペインの所属ウィンドウ（`wezterm cli list` から解決）。

#### `wez layout list`

`lib/layouts/*.json` の preset 名を1行ずつ出力する。

#### preset スキーマ（`lib/layouts/<name>.json`）

```json
{
  "version": 1,
  "root": "self",
  "steps": [
    {"id": "worker1", "from": "root", "dir": "bottom", "percent": 30},
    {"id": "worker2", "from": "root", "dir": "right", "percent": 50}
  ],
  "focus": "root"
}
```

**PoC 制約**（逸脱は exit 64）:

- `root` は `"self"` のみ。各 step の `from` は `"root"` のみ。
- step の `id` は非空文字列。**全桁数値（`^[0-9]+$`）は不可**（数値 `--focus` のリテラル pane id 解釈と衝突するため）。
- `dir` は次のいずれか。CLI の `--<dir>` フラグへ直接マップされる。

  | `dir` | `wez pane split` フラグ |
  |-------|------------------------|
  | `bottom` | `--bottom` |
  | `right`  | `--right` |
  | `left`   | `--left` |
  | `top`    | `--top` |

- `percent` は **1〜99 の整数**（小数は schema 段階で exit 64）。
- `focus` は `"root"`・step の `id`・数値 pane id のいずれか（既定 `"root"`）。`--focus` が指定されればそちらが優先。不正値は **分割前に** exit 64。
- グリッド／ネストは将来の再帰ツリー schema v2（本 PoC の範囲外）。

> **スコープ外**: layout は **wez 基盤専用**であり、tmux への delegate は持たない（別 issue）。価値は engine／非対話用の outer WezTerm board の構築に限る。

### `wez notify`

WezTerm ペインに user-var（OSC 1337 SetUserVar）を送信する。送信方式は TTY 直接書き込み（primary）と command string（fallback）の2段階。

```
Usage: wez notify [options] <title> [body]

Options:
  --pane-id <ID>    Target pane (default: auto-detect first pane)
  --timeout <MS>    Toast duration in milliseconds (default: 4000)
  --socket <path>   WezTerm socket path (default: auto-detect)
  --json            Output result as JSON
```

ペイロード形式: `title|body|timeout` を base64 エンコードし、user-var `ai_notify` として送信。

**制約**:
- title: 必須、最大 500 文字
- body: 任意、最大 2000 文字
- title と body に `|`（パイプ文字）および制御文字（改行・タブなど）を含めることはできない
- timeout の範囲: 100〜60000 ミリ秒

**送信方式（ADR-007）**:
- **Primary**: `wezterm cli list` から `tty_name` を取得し、TTY デバイスに OSC を直接書き込み。history 汚染なし、プロンプト状態非依存
- **Fallback**: `tty_name` が利用不可の場合、`printf` コマンド文字列を `send-text --no-paste` で送信。history にコマンドが残る

**toast 通知の表示**: `wez notify` が送るのは user-var だけである。デスクトップ通知を表示するには `.wezterm.lua` に Lua イベントハンドラが必要（ADR-006）。ハンドラは dotfiles 側に統合済みで（#86）、toast の表示まで確認している。

**JSON 出力スキーマ** (`--json`):

```json
{
  "pane_id": 0,
  "status": "sent",
  "method": "tty",
  "title": "Build Complete",
  "timeout": 4000
}
```

### `wez help`

サブコマンド一覧を表示。

### `wez version` / `wez --version`

バージョン情報を表示。

## Exit codes

全サブコマンド共通。

| コード | 定数 | 意味 |
|--------|------|------|
| 0 | `WEZ_EXIT_SUCCESS` | 成功 |
| 1 | `WEZ_EXIT_NOT_FOUND` | ソケット未検出 |
| 2 | `WEZ_EXIT_CONN_FAIL` | 接続失敗 |
| 3 | `WEZ_EXIT_PANE_NOT_FOUND` | ペイン未検出 |
| 4 | `WEZ_EXIT_TIMEOUT` | タイムアウト（`--wait-ready`） |
| 5 | `WEZ_EXIT_PANE_OP_FAILED` | ペイン操作失敗 |
| 64 | `WEZ_EXIT_USAGE` | 使用法エラー（不正なオプション、引数不足） |
| 127 | `WEZ_EXIT_NO_WEZTERM` | wezterm 未インストール |

## ファイル構成

```
projects/wezterm-ai-mode/
├── bin/wez              # エントリポイント（subcommand dispatcher）
├── lib/
│   ├── common.sh        # 共通: カラー、ログ関数、exit code 定数
│   ├── discover.sh      # wez discover の実装
│   ├── pane.sh          # wez pane の実装（list/split/send/capture/kill/activate）
│   ├── layout.sh        # wez layout の実装（apply/list・宣言的盤面構築）
│   ├── layouts/         # layout preset（<name>.json）
│   └── notify.sh        # wez notify の実装（TTY direct write + fallback）
├── docs/
│   ├── VERIFICATION_MATRIX.md
│   ├── decisions/       # ADR（設計判断記録）
│   ├── episodes/        # 作業記録
│   └── plans/           # キックオフ・実装プラン
├── CONVENTIONS.md        # ドキュメント規約
└── README.md             # ← このファイル
```

## 前提条件

- **Bash** 3.2+
- **wezterm** CLI（`brew install --cask wezterm`）
- **jq**（`discover` / `pane` は推奨。不在時は `grep -c` フォールバックで動作。`layout` は**必須**で、未導入時は依存失敗として exit 5 で明示エラー）

## 開発方式（検証ケース）

[_archived/cursor-thread-tools](../_archived/cursor-thread-tools/) と同型の **Stage 1（Agent: プラン + peer-ai-review）→ Stage 2（Plan mode: 実装）→ Stage 3（記録）** を本リポジトリで2例目として検証する。手順の正本は [CONVENTIONS.md](CONVENTIONS.md)。

## ドキュメント

- [CONVENTIONS.md](CONVENTIONS.md) — 命名・frontmatter・plan/episode 分離・gate
- [docs/plans/](docs/plans/) — キックオフ・実装プラン
- [docs/VERIFICATION_MATRIX.md](docs/VERIFICATION_MATRIX.md) — A: ツール / B: プロセス
- [docs/decisions/](docs/decisions/) — ADR（設計判断記録）
- [docs/episodes/](docs/episodes/) — 実装エピソード
- [docs/raw-logs/README.md](docs/raw-logs/README.md) — 層3の一時ログ置き場

## sync-bin.sh 統合

`~/bin/wez` として PATH 配置済み（[`scripts/sync/sync-bin.sh`](../../scripts/sync/sync-bin.sh) 経由のシンボリックリンク）。`so-compare` / `arena-compare` と同じパターン。

```bash
./scripts/sync.sh bin   # ~/bin/wez を作成・更新
wez discover            # パスなしで実行可能
```
