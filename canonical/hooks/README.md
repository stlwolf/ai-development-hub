# Hooks — ルールの機械的強制

`canonical/hooks/` は Cursor / Claude Code / Codex のフック機構を使い、散文ルールで「お願い」していたガードレールを機械的に強制する基盤。

## 前提条件

- `jq` と `grep` が必要（Homebrew で管理: `etc/init/assets/brew/Brewfile`）。**満たさないとどうなるかが #309 / #310 で変わった** — 以前は止める側の3本が非 0 で落ち、Claude Code と Codex では non-blocking なので**素通り**していた。現在は内部エラーとして `deny`（exit 2）へ収束するので、3ツールすべてで**ブロック**になる。詳細は「発火記録」節
- Codex は hooks 機能が必要（実験的機能）。`config.toml` の `[features].hooks = true`。旧名 `codex_hooks` は現行のバージョン（v0.135 で確認）では `hooks` の legacy alias で、`codex_hooks = true` のままでも有効だが非推奨警告が出る。`sync-codex.sh` → `apply-codex-notify-config.sh` が `[features].hooks = true` を冪等適用し、旧 `codex_hooks` を自動で `hooks` へ移行する（手動編集は不要）
- 通知フック（`notify.sh`）の配信は **WezTerm の OSC 777 通知**を主とする（tmux 内は DCS passthrough で `#{pane_tty}` へ直書き、非 tmux は `/dev/tty`）。**前提: tmux は `set -g allow-passthrough on`（3.3+, dotfiles の `tmux.conf`）、WezTerm.app に macOS 通知許可**。非 WezTerm / headless 環境では `terminal-notifier`（dotfiles の Brewfile で管理）→ `osascript` にフォールバックする
  - 背景: macOS では CLI/フック文脈から `osascript`/`terminal-notifier` を叩いても通知が表示されないことがある（GUI 権限を持つアプリが出す必要がある）。WezTerm は GUI アプリなので OSC を受けて通知を出せる。詳細は `docs/research/investigations/2026-03-30-ai-tool-hooks-specification-survey.md` の追記参照

## フック一覧

| フック | スクリプト | 目的 |
|--------|-----------|------|
| 破壊コマンドブロック | `scripts/block-destructive.sh` | `rm -rf /`, `chmod -R 777 /`, `DROP TABLE` 等の破壊的コマンドをブロック |
| force push ブロック | `scripts/block-force-push.sh` | `git push --force` をブロック（`--force-with-lease` は許可） |
| コミットゲート | `scripts/commit-gate.sh` | タスク完了時に未コミット変更があれば、そのタスクの1回目の完了だけを止めて知らせる（2回目の完了は通す・#802） |
| 仮説ゲート | `scripts/hypothesis-gate.sh` | バグ調査で `tmp/hypothesis-*.md` が N=3 に初めて達したら、外部要因の結論前にコードパス未読確認を 1 回 advisory 通知（Claude のみ・ブロックしない・#78 code-path-exhaustion） |
| CC 形式チェック | `scripts/cc-lint.sh` | `git commit -m` のメッセージが Conventional Commits 形式に準拠しているかチェック |
| 日本語の言い回しの検査 | `scripts/ja-wording-check.sh` ＋ 本体の `scripts/ja-wording-check.py` | AI がファイルに足した行の日本語を、決まった形（直したことのある語・「の」で受ける形・記号のつなぎ）で検査し、指摘をその AI に返す（Claude Code と Codex・advisory、ブロックしない・#741） |
| 発火記録 | 止める側3本に内蔵（`hfr`）＋ `projects/orchestration-engine/bin/oe-hookfire` | 発火したことを1イベント1バイトで記録し、直近 N 日で発火したかに答える（#309）。読み出しは read-only の3値検査 |
| 通知 | `scripts/notify.sh` | エージェントの完了・入力待ちを macOS 通知（advisory）。並走時のポーリング解消が目的 |
| セッション命名 | `scripts/session-name.sh` ＋ リポジトリルートの `scripts/wt/wt-pane-issue.sh` | セッション名を自動設定し並列セッションを識別（Claude のみ・advisory）。`wt switch` の worktree は `#<issue> <slug>`、非 wt は現在 git ブランチ名（issue規約→`#<issue> <slug>` / デフォルト→リポ名）でブランチ変化に追従 |

## ツール別カバレッジ

| フック | Cursor | Claude Code | Codex |
|--------|--------|-------------|-------|
| 破壊コマンドブロック | `beforeShellExecution` | `PreToolUse(Bash)` | `PreToolUse(Bash)` |
| force push ブロック | `beforeShellExecution` | `PreToolUse(Bash)` | `PreToolUse(Bash)` |
| コミットゲート | — | `TaskCompleted` | — |
| 仮説ゲート | — | `PostToolUse(Write\|Edit\|MultiEdit)` → hypothesis-gate.sh | — |
| CC 形式チェック | `beforeShellExecution` | `PreToolUse(Bash)` | `PreToolUse(Bash)` |
| 日本語の言い回しの検査 | —（登録しない） | `PostToolUse(Write\|Edit)` → ja-wording-check.sh | `PostToolUse(apply_patch)` → ja-wording-check.sh（#741・信頼の登録が要る） |
| 通知: 完了 | — | `Stop` hook → notify.sh | `notify`(config.toml) → notify.sh |
| セッション命名 | — | `UserPromptSubmit` → session-name.sh | — |
| 取り込み印（#299） | — | `UserPromptSubmit` → oe-prompt-receipt.sh | `UserPromptSubmit` → oe-prompt-receipt.sh（#562・信頼の登録が要る） |
| 拍動（#327 / #562） | — | statusLine → statusline-oe-heartbeat.sh（`canonical/claude/statusline/`） | `PostModelRequest`・`UserPromptSubmit` → oe-heartbeat-hook.sh（#562・信頼の登録が要る） |
| 通知: 入力待ち | — | `Notification`（matcher `permission_prompt\|idle_prompt`） → notify.sh | `[tui] notifications=["approval-requested"]` + `notification_method="osc9"`（ネイティブ）※ |

※ Codex は通知に lifecycle hook を**使わない**（`Stop` は対話で発火しない報告 [openai/codex#17532]、`PermissionRequest` は対話で承認プロンプトが出ても**発火しないことを実機確認**）。完了は `config.toml` の `notify`→notify.sh（Claude と統一フォーマット）で出る。入力待ちは Codex ネイティブ `[tui] notifications=["approval-requested"]`(osc9) を設定するが、**Codex は OSC を tmux passthrough で包まないため tmux 環境では通知が出ない（実機確認＝既知ギャップ）**。`notify` / `[tui]` は `scripts/sync/apply-codex-notify-config.sh` が `~/.codex/config.toml` へ冪等適用する（symlink 不可な状態ファイルのためキー単位で適用）。

**Codex まとめ**: 完了通知は動作。入力待ち通知は tmux 環境では出ない（best-effort・既知ギャップ。tmux 外なら `[tui] osc9` が機能）。Cursor は既存の通知機構があるため対象外。

## session-name.sh + wt-pane-issue.sh（セッション命名）

並列セッションを識別するため、セッション名を自動設定する（Claude Code のみ）。(1) `wt switch` で入った worktree のセッションは Issue 番号＝`#<issue> <slug>`。(2) それ以外のセッションは **`cwd` の現在 git ブランチ**で命名（issue規約→`#<issue> <slug>` / デフォルト・非git→リポ名 / その他→ブランチ名）し、**ブランチ変化で再命名**する（wt 同等）。同一ブランチ内の手動 `/rename` は次のブランチ変化まで尊重、plan-accept も尊重。

(0) 統括（子に作業を任せる親のセッション）は、席を取ったとき（`oe-handoff take`・`oe-register root`。label は問わない・#815）に `cockpit <リポジトリ名> gen<代>` の名前が付く（代が分からなければ `cockpit <リポジトリ名>`・#576）。統括は既定のブランチで動くので、(2) のままではリポジトリ名になり、`claude --resume` の一覧で見分けられないためである。同じリポジトリに統括が複数いて名前（`oe-register root --name <名前>`・#671）を付けた統括は、`cockpit <リポジトリ名> <名前> gen<代>` になる（名前を代の前に置くので、一覧で同じ統括の代が並ぶ）。`oe-register rename` で名前を付けるか付け替えた統括も、同じ形の新しい名前になる（#727）。hook は名前の中身を見ないので、hook の動きは変わらない。

### 背景

`wt switch` は Claude セッションの cwd を worktree に移さない（シェルの `cd` は親プロセス＝Claude に伝わらず、`!pwd` はリポジトリルートのまま）。よって cwd からは active worktree を知れない。代わりに `$TMUX_PANE` を共有キーに、worktrunk の post-switch hook と Claude の `UserPromptSubmit` hook を繋ぐ。

### 仕組み（3 パート）

- `scripts/wt/wt-pane-issue.sh`（worktrunk post-switch hook、`scripts/sync/sync-bin.sh` で `~/bin/wt-pane-issue` へ配備）: `{{ branch }}` から `#<issue> <slug>` を導出し `~/.claude/state/pane-issue/<tmux server PID>_<pane>` に記録（非 issue ブランチは clear）。`wt switch` のたびに発火（エージェント/人間どちらも）。worktrunk が `{{ branch }}` をシェルクォートするため自前のクォートは付けない。キーに tmux server PID を含めるのは、`tmux kill-server`/再起動で pane id（`%N`）が再採番されても旧 server の stale state と衝突させないため（誤命名防止）。24h 触れられない marker は GC。
- `~/.config/worktrunk/config.toml`（worktrunk user config、テンプレートは `scripts/wt/worktrunk-config.toml`）: 上記を post-switch hook として登録。**hub の sync 対象外領域**（手動セットアップ。全リポ横断のため user config）。
- `scripts/session-name.sh`（Claude `UserPromptSubmit` hook）:
  - **Path0（統括の名前の要求・#576）**: payload の `session_id` に対応する要求 `~/.claude/state/session-title/<sid>.json` があれば、その名前を付ける。要求は席を取る verb と統括の名前を付け替える verb（`projects/orchestration-engine/lib/session-title.sh` を使う `oe-handoff take`・`oe-register root`・`oe-register rename`）が書き、形は `{"format":1,"request_id":"<lease_id>:<generation>","name":"<名前>","requested_at":"<ISO 時刻>"}` である。名前のある統括の要求の `request_id` は `<lease_id>:<generation>:<統括の名前>` になる（#727）。名前を付けるか付け替えると `request_id` が変わるので、hook は同じ generation のあいだでももう一度改名する。hook が知るのはこの形だけで、lease の記録は読まない。**要求の `request_id` が前に適用したもの（`session-branch/<sid>.json` の `seat_request_id`）と違うときだけ一度改名**し、同じ ID のあいだは手動 `/rename` を尊重する（Path2 がブランチの変化で一度だけ改名するのと同じ）。名前は verb を打ったターンの中では変わらず、次のプロンプトで付く。plan mode と `/` 始まりのプロンプトでは改名せず、要求も適用済みにしない。**要求のあるセッションは Path1・Path2 に落ちない**（Path1 はペインを鍵にするので、前の住人の pane-issue state が残っていると `#issue` に戻してしまうため）。要求が無い・JSON として読めない・`request_id` か `name` が空（文字列でない）なら Path1・Path2 のまま。名前は制御文字を除き 80 バイトで切る。30日触れられない要求は GC。`claude -r cockpit` は今のリポジトリの統括の一覧を開き、`↓` で一覧に移ってから `Ctrl+A` を押すと、語で絞ったままほかのリポジトリの統括も並ぶ（検索欄にいるあいだの `Ctrl+A` は行頭への移動になり、一覧は広がらない。Claude Code v2.1.319 で実測）。`claude -r "cockpit <リポジトリ名> gen<代>"` は一覧を通さずにその統括に入る（名前の resume は今のリポジトリとその worktree の中だけを探す・公式 docs の sessions）。
  - **Path1（issue・sticky）**: 同じ `$TMUX_PANE` の pane-issue state があれば、その `#<issue> <slug>` を `sessionTitle` に出力（tmux pane title にも伝播）。**毎プロンプトで現 session_title と突合し、ズレていれば再表明（sticky）** — リポ名/組み込み命名/手動 `/rename` に上書きされても次プロンプトで #issue を取り戻す（`wt switch` は cwd を動かさず Path2 が worktree を見られないため、pane-issue が唯一の意味ある名前）。一致時は no-op（冪等）。marker は sticky の source of truth なので Path1 で `touch` し 24h GC から延命（idle で 24h 放置なら GC され Path2 落ち）。**issue pane は早期 return**し Path2 に落ちない。
  - **Path2（ブランチ認識）**: state 無しの非 plan セッションは、`git -C "$cwd" symbolic-ref --short HEAD` の現在ブランチで命名する — issue規約 `^[a-z]+/#([0-9]+)_(.+)$`→`#<issue> <slug>`、`master`/`main`/空(非git・detached)→**リポ名**、その他→**ブランチ名**。prompt 文字列は**使わない**（pane title / 通知に伝播するため秘密混入を避ける）。**session_id キーの state**（専用 dir `~/.claude/state/session-branch/<sid>.json`、`last_branch` を保持、pane-issue の GC 対象外）を使い、**ブランチ変化時に再命名**する（wt の per-switch rename と同等。命名済みセッションへの sessionTitle 再emitが効くことは実機検証済み）。冪等（既に出す名前なら no-op）＆同一ブランチ内の手動 `/rename` は尊重。plan-accept / スラッシュコマンド始まりは命名しない。30日触れられない state は GC。

### 注意

- `UserPromptSubmit` の stdout は**モデル文脈に注入される**ため、`jq` で構築した sessionTitle JSON 以外を stdout に出さない（診断は出さない）。
- グローバル設定ゆえ全セッション・全リポで発火する。issue worktree は `#issue`、それ以外は**現在ブランチ名**（デフォルト/非gitはリポ名）で命名し**ブランチ変化で再命名**する（prompt 文字列は出さない＝秘密漏洩を避ける）。**ブランチ名そのものが Claude UI / tmux pane title / OS 通知に表示される**点に留意（顧客名・内部識別子をブランチ名に含める運用では露出面が増える）。
- `jq` / `tmux` が前提。無い場合は no-op（advisory・非ゼロ終了しない）。

## block-destructive.sh

### ブロック対象

判定の単位は、コマンド文字列の先頭ではなく**行に含まれる各単純コマンド**である（#429）。`&&`・`||`・`;`・`|`・改行・サブシェル・`$( )`・バッククォート・`<( )` で区切った各部分、`bash -c` / `sh -c` の文字列と `eval` の中身、前置き（`sudo`・`env`・`timeout`・`nohup`・`FOO=1`・`>/dev/null` など）の後ろ、引用符を外した対象（`rm -rf "/"`・`rm -rf ${HOME}`・`rm -rf ./`）のどれでも、同じ検査が当たる。引用符で囲んで1つの token にした文字列（`echo "rm -rf /"`・`git commit -m "..."`）と、引用ありの heredoc の本文はデータとして扱い止めない。名前だけを引用した形（`'rm' -rf /`・`r$'m' -rf /`）は止める。引用なしの heredoc の本文と `$(( ))`・`(( ))`・`$[ ]` の中と `${ }` の中は、`$( )` とバッククォートだけ見る。`$( )` やバッククォートで作った引数は、中の語も外側の引数として一緒に調べる（`rm -rf $(echo /)`・`git reset $(echo --hard)` は止める。`rm -rf "$(mktemp -d)/build"` は通る）。走査器の文法と扱わない形の根拠は #429 の plan（`docs/harness/plans/2026-10-15-plan-429-destructive-hook-compound.md`）にある。

- `rm -rf /`, `rm -rf ~`, `rm -rf ~user`, `rm -rf $HOME`, `rm -rf ${HOME}`, `rm -rf /*`, `rm -rf .`, `rm -rf ..`（絶対パス全般を含む）
- `rm` のオプション順序変形（`-rf`, `-fr`, `-r -f`）に対応。対象は引用符を外し、末尾の `/` と先頭の `./` を落としてから見る
- `chmod -R 777 /`, `chown -R ... /`
- `DROP TABLE`, `DROP DATABASE`, `TRUNCATE TABLE`（大文字小文字不問。これだけは行全文の部分一致で、heredoc のデータも止める）
- `mkfs*`（`/dev/` で始まる引数か、変数や置換の引数（`$` で始まる）があるとき、または行の先頭に在って引数があるとき。`command -v mkfs.ext4` や `git grep mkfs.ext4 <file>` のような所在の確認や検索は止めない）
- `dd` + `of=/dev/`
- `git reset --hard`, `git clean -fdx`（`git -C x reset --hard` のように git 自身のオプションが挟まっても止める。`git clean` は option の文字で見るので、パスに `x` があるだけでは止めず、`-n` / `--dry-run` なら止めない）

### 安全例外

以下は安全判定の早期 allow に使う相対ディレクトリ名の完全一致リスト:

`node_modules`, `dist`, `.next`, `build`, `coverage`, `__pycache__`, `.cache`, `tmp`, `.turbo`, `.parcel-cache`

これら以外の通常の相対パス（例: `rm -rf mydir`）も、上記「ブロック対象」に該当しなければそのまま許可される。絶対パス（`/tmp`, `/build` 等）はこの早期 allow リストの対象には含めない。安全ディレクトリだけの `rm -rf` でも行の後ろは見続ける（`rm -rf node_modules && git reset --hard` は止まる）。

### 対象外（フックが見ない形）

フックが見るのは、行の字面に書かれた各単純コマンドである。次の形は止めない。エージェント側は `careful-operations-rule` の Blocked の区分（§1）を自分で守る。

- 実行環境の情報が要る（字面に無い）: 変数や glob で決まる対象（`rm -rf $DIR`）、標準入力から対象を受ける `xargs rm -rf`、標準入力・heredoc・ファイルから command を受ける shell（`echo … | bash`・`bash <<EOF`・`bash script.sh`・`source x`）、alias や関数
- 字面にはあるが静的解析を実装していない: brace expansion（`rm -rf {.,..}`）、二重引用符の中の `$( )` に `case` の `)` がある形、`${ … }` を展開した値を名前や引数として使う形（`${v:-rm} -rf /`。中の `$( )` と引用符は追う）、符号化や大文字や計算される名前（`$'\x72m'`・macOS の `RM`・`$(echo rm) -rf /`・`sh -c "$(printf …)"`）
- bash 5.2 以降では本文のままで、古い bash（3.2・4.4）だけが実行する形（#858）: `$(cat <<'EOF')` のように本文より先に `)` が閉じ、次の行に本文を書く形（zsh も実行する）、3.2 で、引用符で囲まない `$( )` の中の heredoc の本文に `1)` のような閉じ括弧がある形
- 別の操作族: `find -delete` / `find -exec rm`（`careful-operations-rule` の Requires Confirmation の区分で、確認の対象）、別のインタプリタ（`python3 -c "os.system(…)"`）、fork bomb

引用符で囲まれていないデータに既知のコマンド名と危険な引数が並ぶ形（`echo rm -rf /`・`ssh host rm -rf /`）は止める側に倒している。全体を引用符で囲めば通る。

### 入れ子・長さの上限と所要時間

`bash -c` / `eval` の入れ子は深さ 8 まで、`$( )` などの文脈の入れ子は 32 までで、超えると `nesting-limit` で deny する（解析できないものは止める）。幅（1行に並ぶ `bash -c` の数）には上限を置かない。

早い経路の正規表現に当たる行の長さが **65,536 を超えると、読み取らずに `too-long` で deny する**。長さは Bash の `${#変数}` が数えるもので、UTF-8 のロケールでは文字数、`C` のロケールではバイト数になる。英数字だけの行なら 64 KB、日本語だけの行を UTF-8 で数えると約 190 KB に当たる。メッセージは、ファイルを書くならシェルの heredoc でなくファイル編集のツールを使い、そうでなければ分けて実行するよう案内する（3つのツールで同じ文を使うので、ツールの名前は書かない）。この正規表現は既知のコマンド名（`rm`・`chmod`・`chown`・`mkfs`・`dd`・`git`・`eval`・`sh`）を部分文字列として探し、語の境界を見ない（`r\m` のような書き方をすり抜けさせないため）。そのため英文の "should"（sh）・"form"（rm）・"add"（dd）にも当たり、**普通の文書を、この長さを超える heredoc で書く操作も止まる**（既知の過検知。#437）。当たらない行（例: `x` だけを並べた行）は走査しないので、長くてもこの上限にかからない。語の区切りに使う制御文字（0x1F など 23 個の候補）を全部含む行は `unanalyzable` で deny する。

heredoc の区切り語に置換（`$( )`・バッククォート・`${ }`・`$[ ]`・`<( )`・`>( )`）か、`$'…'` の中の `\'` と `\\` 以外の `\` があるときも、`unanalyzable` で deny する（#858）。bash はこれも区切り語の一部として読み、しかも値が版で変わる（`<<E$( x  y )` は 4.4 までは字面のまま、5.2 からは `E$(x y)` になる）。値を取り違えると、bash が実行する行を本文と見て通してしまうので、求めずに止める。`EOF` のような普通の語にすれば通る。引用符の中の字面（`<<'E$(x)'`）は値が決まるので、これまでどおり読む。

`$( )` と `<( )` の直下の heredoc は、区切り語で始まり後ろに `)` がある行（`EOF)` や `EOF)"`）でも閉じたと読み、区切り語の直後からコマンドとして判定する（#858）。bash もここで本文を終え、後ろの行を実行するためである。そのため、本文の中に区切り語で始まり `)` を含む行があると、それより後ろの本文もコマンドとして判定する。heredoc を2つ以上並べて、最後でないものをこの形で閉じた行は、残りの読み方が版で違うので `unanalyzable` で deny する。

`$((` と `((` は、`))` が隣り合って閉じるときだけ算術式と読み、それ以外（`$((cmd) )`・`((cmd); cmd)`）は中をコマンドとして判定する（#858）。コマンドの位置にある配列の添字（`a[1<<2]=…`・`a=([1<<2]=…)`）の中の `<<` と `#` は、heredoc や注釈と読まない。どちらも対応する閉じを先に探すので、`((` を大量に入れ子にした行は、探す歩数が 65,536 を超えると `nesting-limit` で deny する。

所要時間は、普通の語を並べた行では語の数に比例する。早い経路に当たらない行は変更前と同じ（約 17 ms）、当たる行は 16 KB でも 40 ms 以内、短い語を大量に並べた1行でも 8 KB で 0.1 秒・64 KB（上限）で bash 3.2 で約 1 秒である（計測は `docs/harness/episodes/2026-10-15-episode-429-destructive-hook-compound.md`）。置換（`$( )` やバッククォート）を密に並べた1行も置換の数に比例するが、置換1つにかかる手間が普通の語より大きく、64 KB で bash 5.2 で約 4〜11 秒かかる（`$(true)` を並べた形・`$()` を隙間なく並べた形は約 4〜7 秒、バッククォートで囲んだ語を隙間なく並べた形は約 11 秒。バッククォートは中身を切り出してから読むので、#858 で約 6 秒から延びた。#436 で直す前は長さの2乗以上に伸び、64 KB で 8〜31 秒かかっていた）。bash 3.2 では、Linux のコンテナで約 11〜22 秒である。

`git` と shell（`sh`・`bash`・`zsh`・`dash`・`ksh`）の名前は、**1つの単純コマンドに 256 個まで**で、超えると `too-many-names` で deny する（#436）。この2つは名前ごとに後ろの引数を読み直すので、上限が無いと `git x git x …` のような1行が長さの2乗で遅くなる（上限を置く前は 64 KB で 89 秒）。数えるのは引数として並んだものも含むが、`;` や `&&` で区切ると数え直すので、ふつうの行は当たらない。`rm` などほかの名前は1回の読み取りで済むので、数に上限は無い（`rm -- rm -- …` は、直す前は 64 KB で 492 秒、直したあとは 0.4 秒）。上限の中でいちばん遅い形は 64 KB で約 15 秒である（bash 5.2）。

フックが時間切れになったときの扱いは「fail-open リスク」節にある。

## block-force-push.sh

### ブロック対象

- `git push --force`, `git push -f`（リモート・ブランチ問わず）
- `+` で始まる refspec（`git push origin +main`・`git push origin +HEAD:main`）。その ref だけを `--force` と同じに強制で更新するため。`--force-with-lease` と並べた形と、`--` のあとの形も止める（#435）
- 判定の単位は `block-destructive.sh` と同じく行に含まれる各単純コマンド（`cd x && git push --force`・`sudo git push --force`・`bash -c "git push --force"` も止める）。走査器は2本で同じ区間（`shared-cmd`）を byte 一致で持つ

### 許可

- `--force-with-lease`（safer alternative）
- `--force-if-includes`
- `+` が先頭に無い refspec（`main:+main`・`feature/+x`）と、`push` 以外の git のコマンドの `+`（`git fetch origin +main:main` など）

### 保守側に倒して止まる形（既知の過検知）

- `git push` の引数のうち `+` で始まるものは、refspec でなくても止める。オプションの値（`git push -o +x origin main`）・`+` で始まるリモートの名前・`+` だけの引数がこれに当たる。オプションの値を読み分けると、今止めている `git push -o --force` のような形を通すことになるので、読み分けていない

### 対象外（フックが見ない形）

- 設定に書いた `+`（`remote.<name>.push = +refs/heads/*:refs/heads/*`）で、引数なしの `git push` が強制になる形。コマンドの行に `+` が現れないため
- `--mirror`・`--delete` など、強制の指定でない破壊的な push

## commit-gate.sh

タスク完了時（`TaskCompleted` イベント）に未コミット変更を検知し、エージェントに知らせるフック。同じタスクの1回目の完了だけを止め、2回目の完了は通す（#802）。止めずに知らせる手段が `TaskCompleted` に無いためで、理由は「設計判断」の「知らせる側の2本の届け方」節にある。

### 発火条件

- `TaskCompleted` イベントが発火（タスクが completed に遷移）
- `cwd` が git リポジトリ内
- 現在のブランチが `main` / `master` 以外（detached HEAD も対象外）
- `git status --porcelain` で未コミット変更がある
- そのセッションのそのタスクで、まだ止めていない（印が無い）

### 出力

変更がある場合、`{"decision":"block","reason":…}` を出してタスクを開けたままにする。Claude は `reason` を受け取って作業を続ける。`reason` には次を書く。

- 変更ファイル一覧（上限10件）
- commit するか、スキップ理由を記録して完了にし直すと通ること
- スキップ理由フォーマット: `Skip-Reason: {WIP / batch with next step / investigation only}`

止めたタスクは、`${TMPDIR:-/tmp}/commit-gate-<uid>/<session_id>__<task_id>` に空のファイルを置いて覚える。作業ツリーの外に置くのは、印そのものが未コミット変更にならないようにするためである。置き場は利用者ごとに分け、自分が持ち主の本物のディレクトリ（symlink でない）だけを使い、権限を 700 にそろえる。共有の `/tmp` で、他人が先に作った置き場や symlink を通して別の場所へ書かないためである。置き場を使えないときと印を置けないときは止めない（止め続けて抜けられなくなるのを避ける）。印は知らせる文を作り終えてから、止める直前に置く（途中で落ちて印だけが残ると、知らせないまま次の完了を通してしまう）。同じタスクの完了が並行して届いても止めるのを1回にするため、印は noclobber（`set -C`）で排他的に作り、作れた1本だけが止める。

### 対象ツール

Claude Code のみ。Cursor / Codex は `TaskCompleted` 相当のイベントを持たないため対象外。

## cc-lint.sh

`git commit -m "..."` のコミットメッセージが Conventional Commits 形式に準拠しているかチェックする。

### チェック対象

`git commit` コマンドで `-m` フラグを含むもの。`&&` チェーン内の `git commit` も抽出して検証する。

### 許可される型

`conventional-commits` スキル定義に準拠する13型:

`feat`, `fix`, `ui`, `refactor`, `style`, `test`, `docs`, `revert`, `ci`, `infra`, `chore`, `local`, `wip`

### CC 形式

```
<type>(<optional scope>): <description>
```

### allow されるケース

- `-m` なし（エディタ起動）: `git commit`, `git commit --amend`
- `--fixup=<sha>` / `--squash=<sha>`: 一時コミットのため無条件 allow
- HEREDOC / コマンド置換を含むメッセージ: パース困難なため allow（保守的設計）

### deny 時の出力

フォーマット例と型リストを含むメッセージを出力する。

## ja-wording-check.sh（日本語の言い回しの検査・#741）

AI がファイルを書いた直後に、その書き込みで足した行の日本語を検査し、指摘を `hookSpecificOutput.additionalContext` でその AI に返す。**作業は止めない**（どの場合も exit 0 で終わり、`decision` も `continue` も出さない）。指摘は候補であり、決まりの正本は今までどおり `canonical/rules/output-format-rule.md` の日本語の言葉選びの項目と operator 向けの文の項目である。

### 見るもの

- 対象のファイル: git の作業ツリーの中のファイル（gitignored も含む）。1MB を超えるファイルと、`.git/`・`node_modules/`・`vendor/` の下は見ない。
- 見る部分: Markdown（`.md`・`.markdown`・`.mdc`・`.txt`）は地の文で、コードブロック・インラインコード・引用の行・URL・HTML のコメントを外す。コード（`#` か `//` のコメントの言語）は行のコメントだけ、JSON は文字列の値だけを見る。「」『』の中の語は、言及として外す。
- 足した行: Claude Code は `tool_response.structuredPatch`（`Edit` と上書きの `Write`）か、新しく作った `Write` の全行。Codex は `apply_patch` の patch の `+` の行。前からある未コミットの変更は見ない。位置が書いたあとのファイルで一通りに決まらない hunk は返さない。

| 規則 | 見る形 |
|---|---|
| R1 直したことのある語 | 人が直したことのある独自の和語と比喩の語（本体の `R1_WORDS`。行を足すのは、owner が指摘した語か人が直した語に限る） |
| R2 「の」で受ける形 | 他動詞の連用形を1語だけ名詞にして「の」で受ける形（「〜の確かめ」など。本体の `R2_NOUNS`。複合語と定着した名詞は入れない） |
| R3 記号のつなぎ | Markdown の地の文で、日本語の間に置いた「→」「＝」「★」と、文の途中に差し込んだ「〔〕」（前と閉じたあとが日本語のとき） |

hook が返すのは上の3つだけである（本体の `HOOK_RULES`）。本体には、AI に多い言い回し（R4）と、比べる default ブランチに一度も出ない語（R5）の規則もあるが、当たり方を測ると直さなくてよい箇所への当たりが多く、返す基準に届かなかったので hook では返さない（#741 の plan の「測った結果」節）。測り直すときは、環境変数 `JA_WORDING_ALL_RULES=1` を付けて本体を呼ぶ。

### 許可の名簿

リポジトリのルートの `.ja-wording-allow.tsv`。1行に「規則<TAB>語<TAB>理由」を書く。`path:<glob><TAB><TAB>理由` の行で、そのパスのファイルを検査から外す。理由の欄が空の行は読まない。**語を足す前に、本体の規則の当て方を狭めて直せるかを先に見る**（誤って当たった語を名簿に足すだけで済ませない）。

### 時間の上限

本体は起動から2秒を全体の期限にし、`git` の呼び出しには残りの時間を上限として渡す。標準入力の読み込みと差分の計算と検査は、期限の少し後に鳴るタイマー（`SIGALRM`）で打ち切る。期限に達したらそこまでの指摘だけを返し、飛ばした規則を指摘の文の最後に書く。hook が返す R1〜R3 は `git` を呼ばないので、ふだんは期限に届かない（`git` を呼ぶのは R5 だけである）。hooks.json の `timeout` は 10 秒（本体が止まったときの外側の上限）。

### 発火の記録と読み方

止める側の3本と同じ置き場（下の「発火記録」節）に、起動したときに `.run` を、終わるときに結果を1つだけ書く。

| 記録 | 意味 |
|---|---|
| `tally/<tool>/ja-wording-check.run` | 包みのスクリプトが起動した |
| `….skip` | 対象外だった（git の外・種類・日本語なし・差分が無い・位置が一通りに決まらない） |
| `….clean` | 検査を終えて指摘が0件だった |
| `….hit` | 検査を終えて指摘を返した |
| `….error` | 検査を終えられなかった（入力が壊れている・例外・期限切れ・`python3` か本体が無い） |

```bash
for s in run skip clean hit error; do
  printf '%s ' "$s"; wc -c < "$HOME/.claude/state/hook-firing/tally/claude/ja-wording-check.$s"
done
```

`.run` が増えていなければ、hook が動いていないか、記録を書けなかった（どちらかは `diag.jsonl` で分かる）。`.run` は増えるのに `.skip` ばかりなら、対象の決め方が外れている。`oe-hookfire` は止める側の3本だけを読むので、この記録は載らない。

### Codex の信頼の登録

`codex.hooks.json` に `PostToolUse` の組を足したので、sync のあとに一度だけ信頼の登録が要る（上の「Codex の hook の信頼と、engine の子のための hook」節の手順）。登録しないと Codex では黙って動かず、`tally/codex/ja-wording-check.run` が増えない。

### Cursor

Cursor には登録しない。`sync-cursor.sh` は `.sh` を張るので `~/.cursor/hooks/` に symlink は置かれるが、`cursor.hooks.json` に無いので動かない。Cursor の hooks の文書に、ファイルを書いたあとに AI へ返す欄と、そのときの入力の形がそろって書かれていないためである（#741 の plan）。

## notify.sh

エージェントの「完了」「入力待ち」を macOS 通知し、複数セッション並走時のポーリング（まだ動いてる？の見に行き）をやめるための advisory フック。

### 依存

- **`jq` は 1.4 以上が要る。** `wait` メッセージの切り詰めに文字列スライスを使う。
- **`-R -r` を `-Rr` へ縮めないこと。** 縮めると短オプションの連結になり、下限が 1.5 へ上がる。根拠は #343 のゲート4で jq のソース（`jq-1.4` の `jv_aux.c` と `main.c`）まで当てて確定した（#347）。理由の詳細は `notify.sh` の該当箇所のコメントにある

### 配信経路（WezTerm OSC 777）

CLI/フック文脈からは macOS 通知 API（osascript/terminal-notifier）が表示されないことがあるため、**WezTerm（GUI アプリ）に OSC 777 通知を出させる**:

- tmux 内: DCS passthrough（`\ePtmux;\e\e]777;notify;…\a\e\\`）で包み、`tmux display-message -t "$TMUX_PANE" -p '#{pane_tty}'` で得たペイン TTY へ直接書く（フックは controlling TTY を持たないため `/dev/tty` 不可）
- 非 tmux: `/dev/tty` へ OSC 777
- どちらも不可: `terminal-notifier` → `osascript` にフォールバック（非 WezTerm / headless 用）

前提: tmux `set -g allow-passthrough on`、WezTerm.app の macOS 通知許可。

### 呼ばれ方（意図は引数で明示渡し）

- Claude Code hooks: 第1引数 `done`/`wait`（任意 第2引数 tool 名）+ stdin JSON（underscore キー）
- Codex notify: 第1引数が JSON 文字列（hyphen キー, agent-turn-complete=完了）→ tool=Codex

| ツール | 完了 | 入力待ち |
|--------|------|----------|
| Claude Code | `Stop` hook → `notify.sh done` | `Notification`(matcher `permission_prompt\|idle_prompt`) → `notify.sh wait` |
| Codex | `notify`(config.toml) → `notify.sh`（JSON 判定で done） | `[tui] notifications`(osc9 ネイティブ・notify.sh 経由せず) |

### 通知フォーマット

- title: `{tool} {✅ / ⌨️} {repo}`（✅=完了 / ⌨️=入力待ち）
- body: `{branch} · {window}:{window名} [{pane}]`（tmux ステータスバーの `#I:#W` + status-left `[#P]` と一致させ、番号で移動しやすく。入力待ちは ` — {message を80字 truncate}` を追加）
  - 居場所は `$TMUX_PANE` が取れる発火元のみ表示。取れない場合（一部フック環境）はアクティブペインを誤って指さないよう省略する
- 完了通知に assistant メッセージ本文は載せない（画面共有・録画時の漏えい防止）
- 制限: OSC 777 はサウンド指定不可のため完了/入力待ちで通知音の出し分けはできない（区別は絵文字）

### advisory 安全性

- `set -e` を使わず非ゼロ exit を出さない（エージェントを止めない）
- `jq` 不在は no-op、外部呼び出しは全て `|| true`、**stdout 無出力**（制御 JSON 誤返却の副作用回避）、末尾は無条件 `exit 0`

### デバッグ

`NOTIFY_DEBUG=1` または `~/.notify-hook-debug` で `/tmp/notify-hook.log` に記録（tool / mode / repo / branch / loc / tmux）。

- **マーカーファイルが効くのは `HOME` が絶対パス（`/` と `//` を除く）のときだけ**。それ以外は `NOTIFY_DEBUG` を使う（#347）
- **書けなかったときは無言で諦める。** 追記先が通常ファイルでない（FIFO / ディレクトリ / シンボリックリンク）か開けない場合、記録せずに進み、診断も出さない。**「デバッグを立てたのにログが空」と「フックがそもそも呼ばれていない」は区別できない**ので、切り分けるときは `notify.sh` を手で叩いて確かめる（#347）

## 設定ファイル

| ファイル | 形式 | 配布先 |
|---------|------|--------|
| `cursor.hooks.json` | Cursor native (version: 1) | `~/.cursor/hooks.json` |
| `claude.hooks.json` | Claude Code (hooks セクション) | `~/.claude/settings.json` の `hooks` キーにマージ |
| `codex.hooks.json` | Codex | `~/.codex/hooks.json`（block 系と、取り込み印・拍動の `UserPromptSubmit`/`PostModelRequest`。通知は config.toml 経由） |
| Codex 通知設定 | `config.toml` キー（`notify` / `[tui]`） | `scripts/sync/apply-codex-notify-config.sh` が `~/.codex/config.toml` へ冪等適用 |
| `canonical/codex/rules/*.rules` | Codex の実行ポリシー | `~/.codex/rules/` に**通常のファイルとして写す**（`sync-codex.sh` の `sync_rules`・Codex は `rules/` の symlink を読まない・#562） |

## Codex の hook の信頼と、engine の子のための hook（#562）

Codex は `hooks.json` の hook を、**hook の定義ごとの hash を信頼として登録するまで走らせない**。登録は `~/.codex/config.toml` の `[hooks.state."<hooks.json のパス>:<イベント名の snake_case>:<組の番号>:<hook の番号>"]` に `trusted_hash = "sha256:…"` として書かれる（例: `…/hooks.json:user_prompt_submit:0:0`）。未登録の hook があると、起動時に「Review hooks」の確認が出て、その hook は黙って飛ばされる（記録に何も増えない）。

- **登録のしかた**: `./scripts/sync.sh codex` のあと、Codex の対話の画面を開く。未登録の hook があると、起動の直後に「Hooks need review」の画面が出て `1. Review hooks`・`2. Trust all and continue`・`3. Continue without trusting` が並ぶ（0.167.2 の実機）ので、`2` を選べば全部が登録される。あとから登録するときは、`/hooks` で一覧を出して `t`（trust all。未登録が残っているときだけ出る）か、1本ずつ `enter` で確かめて信頼する。実機（0.167.2・2026-11-13）では `t` で3本がまとめて登録された。
- **いつ登録し直すか**: hash は hook の**定義**（イベント・matcher・組・`command` の文字列と、正規化した `timeout`・`async`・`statusMessage`・`additionalContextLimit`）から作られ、呼び先のスクリプトの本文は含まない。`hooks.json` の定義を変えたとき（command の文字列・並び・組）は登録し直しが要り、スクリプトの中身だけを変えたときは要らない。鍵はイベントごとに分かれているので、別のイベントに hook を足しても既存の `PreToolUse` の登録はずれない。
- **採らない形**: `--dangerously-bypass-hook-trust` は、未登録の hook を全部走らせる flag で、hub の止める側の hook まで「登録して走らせる」前提を外すので、engine が子を起こす1行には付けない。
- **engine の子のための2本**: `oe-prompt-receipt.sh`（取り込み印・Claude と同じスクリプト）と `oe-heartbeat-hook.sh`（hook で書く拍動）。後者は `PostModelRequest` の標準入力の `token_usage`（その要求の使用量）と記録の `model_context_window` から context% を出し、Claude の statusLine と同じ形の sidecar を `~/.claude/state/oe-heartbeat/<session_id>.json` に書く（読む側は変えない）。`PostModelRequest` の配線は `async: true`・`timeout: 10` で、モデルの要求の後続（道具の実行）を待たせない（hash の元に入るので、変えたら登録し直す）。記録は末尾から上限付き（`OE_HB_TAIL_LINES`・既定 200 行）に1行ずつ読む。標準出力には何も出さない（`UserPromptSubmit` の標準出力はモデルの文脈に足される）。2本とも、ペインの主の会話だけを扱い、サブエージェント（`agent_id` がある）・記録を持たない内部の会話（Codex の記憶の整理など・`transcript_path` が無い。受領の印の hook では Codex の形の入力のときだけ見る）・ペインから打った `codex exec`（記録の先頭の `session_meta.source` が `exec`。so-compare の Codex のレーンも同じ）では書かない。対話の画面の `source`（`cli`・`vscode` など）と、記録が読めないとき（作られる前など）は書く。これらは打ったペインの `TMUX_PANE` と lease の環境を引き継ぐので、書くとそのペインの拍動が2件になり、受領の印が届いていない送信に付く。
- **安全の境界ではない（Q119）**: hub が配る規則（`canonical/codex/rules/oe-child.rules`・`oe` の1行）と、engine が子を起こす1行で渡す権限（tmux のソケット・本体の `.git`・`~/.claude/state`）を合わせると、Codex の子は sandbox の外の権限で操作できる（tmux のソケットの先は親の tmux サーバー・`oe` は sandbox の外で走る）。engine は子を親と同じだけ信頼し、守りは hub の hook と人の承認のゲート（Claude の子では auto mode の判定器も）で持つ。Codex の子の sandbox の中で通る操作は判定器が裁かないので、外から来た文（Web のページ・知らない人が書いた issue や PR）を読ませる作業を Codex の子に任せない（`projects/orchestration-engine/bin/README.md` の oe-delegate の節）。
- **無いときの形**: 登録していなくても `oe delegate --agent codex` は動く。受領の印は出ず（`oe-confirm` は「確認できていない」）、拍動は engine が起こしたときと子が `oe send` を打つたびに書く床だけになる（`projects/orchestration-engine/bin/README.md` の oe-delegate の節）。
- **確かめ方**: 実機でしか確かめられない（1段階目の直叩きでは信頼を通らない）。受領の印は送り先の `UserPromptSubmit` の hook が書くので、統括（親）から Codex の子へ `oe send` で1行を送り、`oe confirm` でその送信（宛先が Codex の子のペイン）に受領の印が付くことを見る。Codex の子から親へ送る向きでは、親（Claude）の hook が印を書くので、Codex の hook の登録の不備を見逃す。あわせて、`oe tree` の Codex の子の行に model と context% が出ることを見る。

## 設計判断

### 拒否理由の出し方（止める側の3本・#788）

`block-destructive.sh`・`block-force-push.sh`・`cc-lint.sh` は、止めるときに exit 2 で終わり、理由を次の形で出す。

| ツール | 理由をどこから読むか | 出すもの |
|---|---|---|
| Cursor | stdout の JSON（`permission` / `user_message`） | JSON と stderr |
| Claude Code | exit 2 のときは stderr（[公式の exit 2 の仕様](https://code.claude.com/docs/en/hooks#exit-code-2)）。`permission` / `user_message` は Claude Code の JSON の項目ではないので、理由として読まれない | JSON と stderr |
| Codex | stderr | stderr |

以前は JSON を出すときに stderr を出していなかったので、Claude Code ではブロックはできても理由が届いていなかった。いまは JSON の有無にかかわらず、理由を必ず stderr にも出す。テストは `tests/canonical/hooks/test_hook_judgment.sh`（deny のたびに stderr の文が `user_message` と同じか）と `tests/canonical/hooks/test_hook_firing.sh` の「[2b]」「[8]」で見る。

### 知らせる側の2本の届け方（#802）

`commit-gate.sh` と `hypothesis-gate.sh` は Claude Code にだけ配る。以前はどちらも exit 0 で `{"user_message":…}` を出していたが、`user_message` は Claude Code の JSON の項目ではないので無視され、Claude にも人にも届いていなかった。exit 0 の stderr も Claude には届かない（[公式の Exit code 0 の節](https://code.claude.com/docs/en/hooks#exit-code-0)）。いまは、それぞれのイベントで Claude が読む項目で出す。

| フック | イベント | 出すもの | 止めるか |
|---|---|---|---|
| `hypothesis-gate.sh` | `PostToolUse` | `hookSpecificOutput.additionalContext`（ツールの結果の隣に system reminder として入る・[公式の Add context for Claude の節](https://code.claude.com/docs/en/hooks#add-context-for-claude)） | 止めない |
| `commit-gate.sh` | `TaskCompleted` | `decision: "block"` と `reason`（[公式の TaskCompleted decision control の節](https://code.claude.com/docs/en/hooks#taskcompleted-decision-control)） | 同じタスクの1回目だけ止める |

`TaskCompleted` で Claude に文を渡せるのは、exit 2 の stderr か `decision: "block"` だけで、どちらもタスクを閉じさせない。`systemMessage` は人に見せる警告で、Claude には渡らない。そのため `commit-gate.sh` は、知らせるために1回だけ止める形にした。テストは `tests/canonical/hooks/test_gate_hooks.sh` で見る。

### Cursor で `beforeShellExecution` を採用する理由

shell 専用イベントで誤爆が少なく、コマンド抽出が単純（`.command` で直接取得）。`preToolUse(Shell)` でも同等機能は実現可能だが、matcher 設定が不要な分シンプル。Third Party Hooks（Claude Code hooks 読み込み）による一本化は将来の最適化候補。

### fail-open リスク

- **Cursor**: `failClosed: true` を設定済み。フック失敗時もブロックする
- **Claude Code**: 既定では、フックの時間切れ・起動の失敗・0 と 2 以外の終了コードのどれでも、ツールの呼び出しは判定なしで通る。`block-destructive.sh` と `block-force-push.sh` には `onFailure: "block"` と `timeout: 60` を設定してあり、このどれでも Bash の呼び出しを止める（#436・[公式の Block the action when a hook fails の節](https://code.claude.com/docs/en/hooks#block-the-action-when-a-hook-fails)・v2.1.295 以降）。60 秒は、上限の中でいちばん遅い形にかかる時間に余裕を見た値である
  - その代わり、`~/.claude/hooks/` のリンクが切れると、直すまですべてのリポジトリで Bash が止まる。Write と Edit は動く。直すには、別の端末で hub の `./scripts/sync.sh claude` を流す
  - `cc-lint.sh` には付けていない。見るのは commit の題の形だけで、判定が抜けても害が小さいためである
- **Codex**: 設定していない。0 と 2 以外の終了コードは non-blocking（fail-open）なので、スクリプト内の `set -euo pipefail` と明示的な exit 制御で対処する。Codex はフックの定義が変わると、信頼し直すまでそのフックを飛ばすので、足すときは信頼し直せる場で入れる
- **止める側の3本は `trap` で内部エラーを `deny` へ収束させる（#309）。** 実際にブロックするのは exit 2 だけなので、内部エラーで 1 や 127 を返すと Claude Code と Codex では素通りしていた。現在は3ツールとも止まる
- **記録の失敗でブロックが解除されてはならない（要求Aの鏡）。** 記録は判定経路に影響しない best-effort だが、`deny()` が `exit 2` に到達できなくなる形の失敗だけは別で、これは「止めるべきものが通る」方向の静かな故障になる。
  - だから**3つの追記先すべて**（`tally/...` / `deny.jsonl` / `diag.jsonl`）に「存在するのに通常ファイルでないなら触らない」ガードを通している。FIFO への `>>` は reader が現れるまで `open(2)` でブロックし、サブシェル隔離でも `set +e` でも解けない。
  - tally だけを守っても足りない。`deny.jsonl` は **deny のたびに必ず**書かれるので、そこが FIFO なら deny 経路が丸ごと止まる。`diag.jsonl` は tally が書けないときに通るので、そこが FIFO なら allow 側が止まる（要求A違反）。
- **ハングは封じ込められない。** `( ... ) || :` が捨てるのは終了した子の exit code であって、子が終わらなければ親も進まない。hot path をローカル FS の builtin 追記だけに限って面を最小化しているが、固まったネットワーク FS 上では残る。**deny 優先**で受け入れている

## 発火記録（#309）

止める側の3本が、発火したことを記録する。**「強制点が本当に発火したか」を当事者以外が確かめられるようにするため**の Sensor である。

### 何をどこに書くか

```text
${HOOK_FIRING_DIR:-$HOME/.claude/state/hook-firing}/
├── tally/<tool>/<hook>.allow    # 通した（1イベント1バイト）
├── tally/<tool>/<hook>.deny     # 止めた（trap 収束ぶんを含む）
├── deny.jsonl                   # deny の詳細（rule / argv0 / cmd_len）
└── diag.jsonl                   # 記録そのものが失敗したときの環境エラー
```

- ファイルサイズが件数、`mtime` が最終発火時刻。1 Bash コマンドあたり3バイトなので100万コマンドで約 3MB に収まり、**ローテーションは要らない**。
- `<tool>` は `$0`（ホストが使った呼び出しパス）から `codex` / `cursor` / `claude` / `unknown` を判別する。環境変数（`CURSOR_PROJECT_DIR` / `CLAUDE_PROJECT_DIR`）だと Codex を識別できず、いちばん恐れている故障型を名指しできないため。
- **コマンドの生文字列は残さない。** `deny.jsonl` は発火した規則・先頭トークン・長さだけを持つ。全文は `user_message` としてエージェントの transcript に既にある。
- **この記録は当事者が書ける場所にある。** 改ざん耐性は保証しない（そう書かない）。

### 読み方

```bash
projects/orchestration-engine/bin/oe-hookfire --days 7
```

`ok` / `broken` / `indeterminate` / `info` の3値 + 報告で返す（`oe-selfcheck` と同じ契約）。exit は broken≥1 → 1 / indeterminate≥1 → 2 / 全部 ok → 0。**`indeterminate` を成功にしない。**

**呼び方の誤りは `broken` の帯（1）から外してある。** `-h` / `--help` は 0、unknown option・余分な位置引数・`--days` の非整数は 2 である。

**ただし全部の判定帯から切り離したわけではない。** 上のとおり `2` はいまも `indeterminate` の帯であり、**呼び方の誤りはそこへ相乗りしている。** 承知のうえの妥協で、分離するかは #301（定期実行の配線）が exit を読むか JSON を読むかを決めてから判断する。

したがって **`2` を見て自動で再試行しないこと。** 「呼び方が違う」は人が直すまで永久に再発するので、再試行は空振りし続ける。**どちらなのかは stderr と `--json` にしか出ない。**

### 欠測と非発火を区別する（陽性対照）

**「記録が0件」を「発火しなかった」と読んではいけない。** 0件は次のどれでも起きる。

- フックが動いていない（未登録・dangling symlink・Codex が trust されず黙って skip）
- エージェントがそもそも Bash を使っていない（idle）
- 記録機構だけが壊れている

区別できるのは**意図的に撃つプローブ**だけである。allow の流量は受動的な傍証にとどめる。

プローブは**2段階**で撃つ。1段階目だけで済ませない。

**1段階目（配備物を直接叩く・弱い）** — 3配備パスすべてを対象にする。

| フック | 対照コマンド | フックが死んでいた場合 |
|--------|------------|--------------------|
| `block-destructive.sh` | SQL の `DROP TABLE` 文を含む `echo` | `echo` が文字列を表示するだけ |
| `block-force-push.sh` | `git push --force` に存在しない remote 名 | git が未知の remote でエラー終了する |
| `cc-lint.sh` | 使い捨て repo で非 CC 形式のメッセージで `git commit` | 使い捨て repo なので実害なし |

```bash
for root in ~/.cursor ~/.claude ~/.codex; do
  jq -cn '{tool_input:{command:"echo hello"}}' | bash "$root/hooks/block-destructive.sh" >/dev/null; echo "$root rc=$?"
done
```

**対照コマンドを検査スクリプトの外側のコマンド行に置かないこと。** 生きているフックが検査コマンド自体をブロックする（実際に踏んだ）。payload はファイルの中で組み立てる。

**1段階目で確かめられないもの**（ここを曖昧にすると「緑なのに死んでいる」を作る）: `~/.claude/settings.json` への登録、Cursor の `hooks.json`、Codex の `hooks.json`、matcher、フックの順序と short-circuit、dispatcher が実際にフックを起動すること、Codex の workspace trust。

**2段階目（ツール自身にシェルを撃たせる・強い）** — 各ツールのセッションから実際に対照コマンドを実行し、前後の tally 差と操作結果の両方を見る。dispatcher を通る唯一の形なので、これが本来の陽性対照である。Codex の trust は **workspace 単位**なので、ある trusted workspace で成功しても別 workspace の silent skip を否定できない。

### 成立条件（正直に書く）

- **この台帳の値打ちは「読み手が実際に走ること」に条件付けられている。** 定期実行の配線は #301 で未着手で、人が `oe-hookfire` を打つまで動かない。溜まっているだけの台帳は Sensor が埋まったことを意味しない。
- `O_APPEND` の原子性はローカルの通常ファイルでの実測である。NFS / FUSE / 同期ドライブ上では件数性が崩れる。`fsync` していないのでクラッシュ時の耐久性も保証しない。
- `trap` は「走ったが途中で死んだ」を捕まえるが「**そもそも走らなかった**」は捕まえられない。走らないフックに trap は張れないので、そこは tally とプローブが担う。

### 保持方針

- **tally は truncate しない。** 伸ばし続ける（1ツール・100万コマンドで約 3MB）。読み出しは**サイズ 0 の tally を発火の証拠にしない**（`indeterminate` を返す）。
  - **前回との比較（サイズ後退の検出）は行っていない。** それには読み出しが状態を持つ必要があり、`oe-hookfire` は read-only を保つ側に倒した。単発で分かるのはサイズ 0 までである。
- `deny.jsonl` / `diag.jsonl` は低頻度。上限が要るなら日付分割にし、`copytruncate` は使わない（追記中のファイルを切ると件数が壊れる）。rename して次回追記で新規作成させる。
- **保守処理はフックの中に入れない。** 読み出し／保守の側に置く（hot path に失敗要因を足さない）。

### Claude Code の手動 hooks について

`sync-claude.sh` は `~/.claude/settings.json` の `hooks` キーを canonical の内容で上書きする。手動で追加した hooks は sync 時に失われる。手動 hooks は `.claude/settings.local.json` に書くこと。

## 新規フック追加手順

1. `scripts/` に新規スクリプトを追加（`chmod +x` 忘れずに）
2. `cursor.hooks.json` に適切なイベントで追加
3. `claude.hooks.json` に適切なイベント + matcher で追加
4. `codex.hooks.json` に適切なイベント + matcher で追加（対応していれば）
5. この README のフック一覧とカバレッジ表を更新
6. `./scripts/sync.sh` を実行して配布

## 配布

```bash
./scripts/sync.sh          # 全ターゲット
./scripts/sync.sh cursor   # Cursor のみ
./scripts/sync.sh claude   # Claude Code のみ
./scripts/sync.sh codex    # Codex のみ
```
