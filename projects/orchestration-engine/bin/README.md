# bin/ — スクリプト索引

orchestration-engine の実行可能エントリの簡易リファレンス（AI エージェント / 人間向け）。背景は親 [`../README.md`](../README.md)、詳細は各スクリプト冒頭のコメントと `docs/` を参照。

scripts は役割別に次の 29 本（`bin/` 直下の実行可能エントリの全数で、`oe` コマンドと verb の `oe-*` 28本。verb を足したらこの索引にも足す。本体エンジン と 親子委譲 CLI の 2 系統という切り口は [`../README.md`](../README.md) 「2 系統」節）:

- **verb を振り分けるコマンド**: `oe`（`oe <verb>` で同じディレクトリの `oe-<verb>` を exec する・`~/bin` に配る・#605）
- **本体エンジン**: `oe-run`（`oe run` で呼ぶ。#605 で `bin/oe` から移した）（+ 補助 `oe-capture`）
- **SO ゲート**: `oe-refute`（設計SO・確定前の同期反証・#183） / `oe-review`（実装SO・reviewed diff にバインドしたコード欠陥レビュー・#195） / `oe-lane-explain`（SO のレーンが返らなかった理由を読み取る・#303）
- **親子委譲 CLI（delegate-task 系）**: `oe-delegate` / `oe-kick` / `oe-send` / `oe-list` / `oe-register`（手動起動ペインの登記・#259） / `oe-handoff`（統括の計画的な交代・#390） / `oe-lease`（統括と委譲子の lease の記録・#577） / `oe-recover`（応答しない統括が resume のあとに実行する復帰・#355） / `oe-select` / `oe-report` / `oe-ack`（受領印・#206A） / `oe-jump`（通知→ペインへ focus）
- **観測（cockpit・read-only）**: `oe-status`（engine state/audit + delegate liveness の俯瞰） / `oe-ident`（ペイン識別子を border へ read 時投影） / `oe-activity`（親子活動ログ `oe-events.jsonl` を read 時投影・report inbox（PENDING=未受領数）/ timeline・#206） / `oe-tree`（spawn トポロジの罫線ツリー・`--watch` live / `--pick` 対話ナビ・#221/#223/#227） / `oe-undelivered`（報告未達検知 watchdog・未ack 報告 × 時間窓・cron 可・#239 段階0） / `oe-confirm`（送信 1 件ごとの到達照合＋子ペイン消滅＋report 新規・双方向・launchd 可・#336） / `oe-vitals`（統括 vital 監視 watchdog・拍動鮮度 + context% 閾値・#239 段階1・launchd の job 1本が開いている統括の全員を見る・#726） / `oe-selfcheck`（バージョンに固定された前提の点検・3値判定・#299 P3） / `oe-hookfire`（止める側のフックの発火記録を読む・3値判定・#309） / `oe-threads`（生存ペインごとのモデル名と context%・#327）
- **doc 表示**: `oe-view`（md → viewer ペインで `glow` / 非 md → `open`・#210）

---

## oe — verb をサブコマンドで振り分けるコマンド（#605）

`~/bin` に配る1本のコマンド。`oe <verb> [引数...]` で、同じディレクトリの `oe-<verb>` を `exec` する。各 verb の中身には触れない。

```bash
oe <verb> [引数...]      # 例: oe send --to-parent '…' / oe recover hint -w . / oe run --task-file task.md
oe -h | --help | help    # 使い方と verb の一覧（1行目は engine の bin/ の実体のパス）
oe                       # 同じ一覧を標準エラーへ（exit 2）
oe <verb> --help         # verb ごとの使い方（--help は verb へそのまま渡す）
```

- 自分の実体のディレクトリは、symlink を1段ずつたどって解く（`readlink -f` を使わない。bash 3.2 と古い macOS で動かすため）。解く処理はサブシェルで行い、呼び出し元の作業ディレクトリと環境を変えない。
- 振り分け先は解いたディレクトリの `oe-<verb>` だけで、PATH は探さず書き換えない。`oe` の判断はすべてサブシェルの中で行い、本体のシェルでは変数に代入せずに `exec` するので、呼び出し元が export した同名の変数も書き換えない。`exec` なのでプロセスは1段も増えず、引数・標準入出力・終了コード・シグナル・環境変数（`CLAUDE_PID` など）は verb のまま受け渡される。
- verb の名前は `^[a-z0-9][a-z0-9-]*$` だけを受け（`help` は`oe` の help に使うので候補にしない）、`oe-<verb>` が symlink でない実行できる通常のファイルのときだけ振り分ける。一覧も同じ条件で `oe-*` から作るので、`oe-<verb>` を足すだけで呼べる（固定の一覧は持たない）。説明は各ファイルの2行目の `# oe-<verb> — <説明>` から出す。
- exit: verb の終了コードのまま / 2 呼び方の誤り（引数なし・知らないオプション・`oe help <何か>`） / 127 その verb が無い（`oe oe-send` には `oe send` の案内を足す） / 1 `oe` が自分の場所を解けない
- 差し替え用の環境変数（テスト用）: `OE_ENTRY_LINK_LIMIT`（symlink をたどる段の上限・既定 40）
- 検査: `tests/test_oe_entry.sh`（bash 5 と `/bin/bash` 3.2 の両方で回す）・`tests/test_oe_entry_identity.sh`（`oe-recover` と `oe-handoff` の本人確認を `oe` 経由で回す）
- 設計: `docs/plans/2026-11-09-plan-605-single-entry-command.md`

## oe-run — 本体エンジン（自律オーケストレーション）

1 サイクルの自律ループ（envelope→spawn→capture→verify→monitor）。非対話・wez + `claude -p`。#605 で `bin/oe` から移した（`oe` は verb を振り分けるコマンドになった）。

```bash
oe run "タスク記述"
oe run --task-file <path>
oe run -h | --help
```

- `--task-file <path>` の異常系は暗黙にフォールバックせず、明示エラーを stderr に出して **exit 2**（usage エラー）で弾く（#99）。対象: パス未指定 / 不在パス / ディレクトリ / 非通常ファイル / 読めない（権限）/ **空ファイル**（空は既定タスクへ暗黙フォールバックしていた挙動を廃止）。

関連 lib: `envelope.sh` / `spawn.sh` / `capture.sh` / `verify.sh` / `monitor.sh` / `audit.sh` / `cleanup.sh` / `constants.sh`

## oe-capture — ペイン capture（本体エンジン補助）

既存（対話中）ペインに attach し、終端マーカーを読み取って分類・KVS/audit に記録。

```bash
oe-capture <pane_id> [--session-id <id>] [--lines <N>]
```

関連 lib: `attach.sh` / `capture.sh` / `audit.sh` / `session.sh`

## oe-refute — 確定前の同期反証 verb（#183 / Stage A）

確定（設計判断・根拠断定・外部仮説ジャンプ）の前に、独立した反証レーンを N 体立てて claim を反証させ、共有 verdict エンベロープ `{verdict, reason}` を同期で返す。バックエンドは `so-compare`（codex/cursor/claude マルチプロバイダ並列）を wrap する薄いラッパー。

```bash
oe-refute --claim <doc> [--lanes N] [--rubric consensus|exploration]
```

- `--claim <doc>` … 反証対象の claim doc（markdown）。**必須**。先頭の YAML frontmatter（`---`〜`---`）から `claim`（必須・1 行）/ `rubric`（`exploration`|`consensus`）/ `domain`（任意・無視可）のみパース。閉じ `---` 以降の **body は不透明**に反証レーンへ素通し（ドメイン非依存）
- `--lanes N` … 反証レーン数（既定 `2`）。`2`→`codex,cursor` / `3`→`codex,claude,cursor`。それ以外は exit 2
- `--rubric R` … 評価レンズ。`exploration`（breadth=軸5 / grounding=軸3 を第一級）/ `consensus`（問題認識/方針/リスク）。指定時 frontmatter を上書き。どちらも無ければ `exploration`
- 出力（stdout JSON）: `{verdict, reason, rubric, lanes, dissent:[{lane,verdict,note}], output_dir, audit_id, so_rc}`。`output_dir` は so-compare 生出力のパス（確定時証跡のアンカー用）、`audit_id` は ULID、`so_rc` は so-compare の終了コード（0 全成功 / 1 一部失敗 / 2 全失敗）
- 集約は **conservative**: 1 レーンでも material に refuted → 全体 refuted。全レーン survived のときのみ survived。verdict を取れないレーンは survived 扱いにせず `error` とし、dissent に記録した上で survived 確定を阻む（保守側）。so-compare の meta がレーンの正常終了を示さないとき（`tool_status` の劣化、`timeout_status` が `timeout_partial` / `error_partial` など、`exit_code` が 0 以外、`attempt_state` が `finished` でない）も、本文の VERDICT に関わらず `error` にし、note に理由を書く（#448・#516）
- exit: `survived`→0 / `refuted`→3（**Stage A は advisory**・JSON が正本）
- **so-compare が入力を拒否したら（exit 4）ここで止める**（stderr に理由・exit 2）。通すと 0 レーンの出力から VERDICT が取れず、保守側の集約が `refuted` を作るため、**入力の不備が「設計が反証された」に化ける**（#344）
- 最小 audit を `<OE_DATA_DIR|project>/audit/oe-refute.jsonl` に 1 行追記

関連 lib: `session.sh`（`oe_generate_session_id`）。バックエンド: `so-compare`（`OE_REFUTE_SO_COMPARE` で実体を上書き可）

## oe-review — 実装SO（コード欠陥レビュー）の diff バインド artifact verb (#194 / L2)

実装後・PR 前に、現ブランチの reviewed diff（`base...HEAD`）に対して独立レビューレーンを N 体立て、コード欠陥／品質／到達可能性を検出させる**実装SO** verb。設計SO（`oe-refute` の exploration/consensus）と**構造的に識別可能**・**reviewed diff にバインド**した独立アーティファクトを emit する（将来の PR-create hard gate=#24 の前提物）。

```bash
oe-review [--lanes N] [--base <ref>] [--context <doc>]
```

- `--lanes N` … レビューレーン数（既定 `2`）。`2`→`codex,cursor` / `3`→`codex,claude,cursor`。既定で実装者 Claude を抜き多様性担保（設計SO=`oe-refute` と同方針）
- `--base <ref>` … diff の base ref（`base...HEAD` をレビュー対象に）。省略時は自動解決: `OE_REVIEW_BASE` > `origin/HEAD` > `master` > `main`。解決不能/不在/差分ゼロは exit 2
- `--context <doc>` … 追加コンテキスト（issue 要件等）を反証プロンプトに inline するファイル
- 出力（stdout JSON）: `{verdict, reason, lens:"impl", lanes, dissent:[{lane,verdict,note}], reviewed_sha, diff_base, diff_hash, changed_files_count, output_dir, audit_id, so_rc, worktree_dirty}`。`so_rc` は so-compare の終了コード
- **作業ツリーの状態**: レーンは `-w` の作業ツリーのファイルを読むので、未コミットの変更（staged・未追跡を含む）があると `reviewed_sha` / `diff_hash` とレーンが読んだコードが食い違う。起動時に `git status --porcelain --untracked-files=all` で見て（`status.showUntrackedFiles=no` の設定でも未追跡のファイルを数える。SO の出力先 `tmp/so-*`・`tmp/oe-refute-*`・`tmp/oe-review-*` のディレクトリは数えない）、変更があれば `worktree_dirty: true` を JSON と audit に記録し、stderr に警告する（止めはしない・#520）
- **diff バインド**: `reviewed_sha`(HEAD) / `diff_base` / `diff_hash`(=`base...HEAD` 内容の `git hash-object`) を JSON と audit に記録。将来ゲートが「**現 HEAD diff に対する**実装SO が在るか」を機械判定でき、stale-SO false-pass（変更前のコードに実行済→その後コード変更）を防ぐ
- **設計SO との識別**: 別 verb・別 audit stream（`oe-review.jsonl`）・`event_type=oe_review`・`lens=impl`・diff バインドの有無で構造的に識別可能（`oe-refute` の `oe_refute` / rubric とは別物）
- **diff 注入**: reviewed diff を反証プロンプトに注入（`OE_REVIEW_DIFF_MAX_BYTES`=既定 30000 以内なら inline、超過時は changed-files＋base ref＋「`git diff <base>...HEAD` をレビューせよ」指示で workspace フォールバック）
- 集約は **conservative**（`oe-refute` と同様）: 1 レーンでも material な欠陥検出→全体 refuted。verdict を取れないレーンは `error` とし survived 確定を阻む
- exit: `survived`→0 / `refuted`→3（**advisory**・JSON が正本）
- **so-compare が入力を拒否したら（exit 4）ここで止める**（stderr に理由・exit 2）。通すと 0 レーンの出力から VERDICT が取れず、保守側の集約が `refuted` を作るため、**入力の不備が「設計が反証された」に化ける**（#344）
- 最小 audit を `<OE_DATA_DIR|project>/audit/oe-review.jsonl` に 1 行追記
- 限界: 「レーンが実 diff を読んだ」ことは機械検証できない（どの SO 経路でも同じ）。本 verb は stale 検知の binding を残すのが役割で、レビュー品質の保証は Copilot/人が担う

関連 lib: `session.sh`（`oe_generate_session_id`）。バックエンド: `so-compare`（`OE_REVIEW_SO_COMPARE` で実体を上書き可）。VERDICT 抽出・集約は `oe-refute` から意図的に複製（共有 lib 化は follow-up）

---

## oe-delegate — 子セッション起動 + キック（親子委譲）

子のエージェント（claude か codex・#562）を `tmux split-window` で起動し、タスク（または brief doc）をキック（spawn + send の合成）。

```bash
oe-delegate [-w WORKSPACE] [--brief <path>] [--label <#N|name>] [--agent <claude|codex>] [--agent-arg <arg>] [--] <task>
```

- `--brief <path>` … `"<path> を読んで進めて。"` を送り、doc のディレクトリを `--add-dir` で子に開示（claude は読める範囲、codex は書ける範囲を広げる引数で意味が違うが、子が brief を読み問いと報告を書けるという要る効果は同じ）
- `--kickoff <path>` … `--brief` の deprecated alias（後方互換・#255）。新規は `--brief` を使う
- `--label <#N|name>` … registry 登録ラベル（後で `oe-send <label>` で指す）
- `--agent <name>` … 子として起こすエージェント（既定 `claude`）。`claude` の1行は `--agent` が無いときと同じ（受入 A-1）。`codex` は `codex --no-daemon -c check_for_update_on_startup=false --approve-for-me -c developer_instructions="…"` に、sandbox の権限（下の段落）を足して起こす（既定の引数は `lib/agent.sh`）
- `--agent-arg <arg>` … 子の起動時に追加引数を渡す（repeatable）。`--claude-arg` は同じ意味の alias。codex で `-a`・`-s`・`--approve-for-me`・bypass・`--yolo` を渡すと既定の `--approve-for-me` は外れる（同時に指定できないため）
- elevated の判定（承認ダイジェストが必須になる）: `--elevated` の宣言があるか、`--agent-arg` で渡した引数に、下の表の「承認なしで渡せる引数」に無いものが1つでもあれば elevated にする（#493）。表の引数は、権限・hook・設定・実行するコマンドを変えないと確かめたものだけで、CLI があとから足した引数も、表に足すまでは承認を求める。どの引数が理由かは、`--print-approval` の「承認が要る引数」と exit 3 の案内に出る。engine が自分で足す引数（codex の既定の引数と sandbox の引数・`--brief` の `--add-dir`）は対象にしない。一覧の正本は `lib/agent.sh` の `oe_agent_unlisted_args`

  | エージェント | 承認なしで渡せる引数 |
  |---|---|
  | claude | `--model`・`--effort`・`--name`（`-n`）・`--append-system-prompt`、値が `default`・`manual`・`plan`・`acceptEdits`・`auto`・`dontAsk` の `--permission-mode` |
  | codex | `-m`・`--approve-for-me`、値が `on-request`・`never` の `-a`、値が `read-only`・`workspace-write` の `-s`、`-c` の `model`・`model_reasoning_effort`・`approval_policy`（値は `-a` と同じ）・`sandbox_mode`（値は `-s` と同じ）。ネットワークの鍵（`features.network_proxy.*`・`sandbox_workspace_write.*`）は、値が `false` でも承認が要る |

- 承認が要る引数の例（claude）: `--allowedTools`・`--mcp-config`・`--plugin-dir`・`--settings`・`--setting-sources`・`--safe-mode`・`--dangerously-skip-permissions`・`--add-dir`（足したディレクトリの `.claude/` から skill・subagent・有効な plugin を読むため）・裸の語（サブコマンドにもなるため）。値を取る引数に値が無いか、値が `-` で始まるときも承認を求める
- 承認ダイジェストは `agent` と `agent_args` を含む（claude の承認で codex を起こす差し替えは不一致で止まる）
- tmux 内必須（`TMUX_PANE` から親ペイン取得、`PARENT_TMUX_PANE` を子へ継承）
- 子ペインは**親ペイン基準で split** する（`tmux split-window -t "$TMUX_PANE"`）。親が別ウィンドウを active にしている間に委譲しても、子は親のウィンドウに生える（`-d` は focus 移動の抑止のみ・#203）
- 起こしたあと、lease の名前で拍動の sidecar を1件書く（拍動の床・`lib/heartbeat-resolve.sh` の `oe_hb_write_floor`）。hook や statusLine が無くても、lease からペインを引ける

### Codex の子（#562）で Claude Code に固定されていた7か所の扱い

| 箇所 | codex での代え | 無いときの形 |
|---|---|---|
| 拍動の statusLine | `PostModelRequest`・`UserPromptSubmit` の hook（`canonical/hooks/scripts/oe-heartbeat-hook.sh`・配布物）で同じ sidecar を書く。床として `oe-delegate`（起こしたとき）と `oe-send`（子が送るたび）が engine で書く | 床だけで動く。`oe-tree` は model と context% なし。900秒を超えて黙る子はラベルでの送信が保留になる（生のペイン番号と lease_id では送れる） |
| 受領の印の hook | `UserPromptSubmit` に `oe-prompt-receipt.sh` を配線（配布物）。印の決まりは起こしの1行の `-c developer_instructions` と書面の固定節で伝える | 受領の印なし。`oe-confirm` は「確認できていない」。統括は子の返事で確かめる |
| 会話の ID | `CODEX_THREAD_ID`（`lib/agent.sh` の `oe_agent_self`） | — |
| resume | 子が最初の指示で `oe lease bind` を実行して会話 ID を登録する。`oe recover hint --all` がその ID で `codex --no-daemon … resume <sid>` を出す。再開した会話で `oe recover` を実行する | — |
| 起動のコマンド | `--agent codex` の既定の引数 | — |
| lease のコマンド名の検査 | 許す名前の集合（`claude`・`codex`・basename の完全一致）。schema の `comm` も同じ | — |
| 入力欄の判定 | `oe-send` が宛先のエージェントを lease か registry から引き、codex なら行頭 `›`・`»` と補完の文 `Ask Codex to do anything` で見る | 宛先が分からなければ claude の値で、今までと同じ |

Codex の子の sandbox の権限（#562 の H10）: `oe-delegate` は、起こす前に本体の `.git`（git の共通ディレクトリ）と worktree の gitdir と engine の状態の置き場（`~/.claude/state`）を実体のパスで解決して `--add-dir` で渡し、tmux のソケットを `-c sandbox_workspace_write.network_access=true`・`-c features.network_proxy.enabled=true`・`-c 'features.network_proxy.unix_sockets={"<ソケット>"="allow"}'` で渡す（`oe_agent_codex_sandbox_args`）。そのセッションにだけ効き、owner の設定には書かない。`--agent-arg` の `-c`／`--config` がネットワークの設定（`sandbox_workspace_write`・`features.network_proxy`・`sandbox_permissions`）に触れていれば、tmux の分の3つは出さず利用者に任せる（engine の `network_access=true` だけが残って外への通信が開くのを防ぐ）。ソケットのパスは TOML の文字列として逃がす。プロキシに宛先を足さないので sandbox の中のプロセスの直接の通信は閉じたままで、子は commit までできるが `git push` と `gh` は通らない。`oe` は、つないだコマンド（`mkdir … && oe send …`）の中では sandbox の中で走り、親の本人確認に使う `ps` が動かないので、`oe` が `CODEX_SANDBOX` を見て exit 2 で止まり「単独で実行し直す」と返す。単独の `oe` は規則で sandbox の外で走る。`oe send --to-parent` は、Codex の中で実行されたとき（`CODEX_THREAD_ID` がある）、実行した会話の記録（`${CODEX_HOME}/sessions` の `rollout-*-<thread の ID>.jsonl`）の先頭の `session_meta.source` が `cli` でなければ、送らずに exit 6 で断る（Q120）。子の TUI と同じプロセスで走る記憶の整理の会話や、子が実行した `codex exec` は、子の lease と決まりの文を引き継ぐので、書面を受け取っていないのに親へ報告を送ってしまうためである。

**Codex の sandbox は安全の境界ではない（#562・owner の答え Q119）。** engine は子を親と同じだけ信頼し、保護は hook と人の承認のゲートと、Claude の子では auto mode の判定器で持つ。Codex の sandbox は事故（作業フォルダの外への書き込み・外への通信）を防ぐものである。Codex の子は tmux のソケット・本体の `.git`・`~/.claude/state` に届き、tmux のソケットを通せば親の tmux サーバーの権限でほかのペインを読み・入力し・コマンドを走らせられる。共通の `.git` に書いた hook は、親が後で sandbox の外で commit すると走る。Claude の子も同じ3つに届いていて、違いは、Claude の子の操作には判定器が入り、Codex の子の sandbox の中で通る操作（tmux を通るものを含む）は誰も裁かない点である。**Codex の子に、外から来た文（Web のページ・知らない人が書いた issue や PR）を読ませる作業を任せない。** 子に tmux と共有の記録を渡さず親の側が報告を配る形は範囲の外で、follow-up（#549 とつなぐ）。

配布物（PR-2）が無い状態では: 規則（`$CODEX_HOME/rules/oe-child.rules`）が無いと子の `oe send` は承認の要求に回る（`oe-delegate` が1行知らせる）。hook が無いと受領の印は出ず、拍動は床だけ。Codex の子が自分の pid を読む（`oe lease bind`・`oe recover`）には、`oe` が規則で sandbox の外に出ている必要がある（sandbox の中では `ps` が失敗する）。新しい workspace（worktree ごと）を初めて開くときの「Trust this folder?」の確認には、workspace のもとのリポジトリ（main の作業ツリー）を owner が Codex で信頼済み（`$CODEX_HOME/config.toml` の `[projects."<path>"]` に `trust_level = "trusted"`・読むだけ）のときだけ Enter を1回送って進む。信頼されていない・config.toml を読めない・画面を読めない・確認が消えない、のどれかなら最初の1行を送らずに exit 4 で止まり、案内を出す（ペインは残す。人が答えてから `oe send` で1行を送る）。確認の文言は `lib/agent.sh` の `OE_AGENT_CODEX_TRUST_PROMPT`（0.167.1 と 0.167.2 の実機）で、バージョンが変われば効かなくなる。

この issue で扱っていないもの（Claude に固定されたまま）: `oe-selfcheck` の入力欄の `❯`・hook の配線と transcript の検査、`oe-kick`（`--claude-arg` だけ）、`session-name.sh`（Claude の出力の形）、`oe-register root`・`oe-handoff`（統括の verb・Codex を統括にするのは範囲の外）。

関連 lib: `delegate-registry.sh`（キック注入は `oe-send` 経由）・`agent.sh`（エージェントごとの差）

## oe-kick — kickoff/issue 参照からのワンショット委譲ラッパー（#178）

`oe-delegate` の薄いワンショットラッパー。`#N`（or 素の番号）か kickoff パスを 1 引数で受け、妥当なフラグ列へ展開する（毎回フラグを組む手間を省く）。

```bash
oe-kick [-w WORKSPACE] [--claude-arg <arg>] [--] <#N|kickoff-path> [ad-hoc...]
```

- 既存ファイル → `--kickoff <path>` で渡し、ファイル名の `kickoff-<N>` から `--label '#N'` を自動導出（不検出はラベル無し）
- `#N` / `N`（数字のみ） → Issue 参照。`--label '#N'` 自動付与 + `"gh issue view N で確認して進めて"` の task を組む
- それ以外（非ファイル・非数値） → 曖昧回避のため明示エラー（exit 2）
- 末尾 ad-hoc（任意・1行） … issue 時は既定 task に連結、kickoff 時は task として渡す
- `-w WORKSPACE` 既定はカレント。tmux 内必須（`TMUX_PANE` 未設定は明示エラー）
- 注意: 番号名ファイル（例 `./178`）は file 優先で kickoff 扱い。Issue を指すなら `#178`

関連: `oe-delegate`（実体。`OE_DELEGATE_BIN` で差し替え可＝テスト seam）

## oe-send — 既存ペインへ 1 行を汎用送信

親→子の追送、子→親の返信、関連の薄い側道会話を一手に担う送信のコマンド。

```bash
oe-send [--brief <path>] [--no-enter] [--] <target> [ad-hoc...]
oe-send --to-parent [--brief <path>] [--no-enter] [--] [ad-hoc...]
```

- `<target>` … 生ペインID（`%N`）・lease_id・ラベル（`#N` / 任意名）
  - `%N` はいままでどおり素通しで、宛先の本人は確かめない
  - lease_id とラベルは lease の記録（`~/.claude/state/oe-lease/`）から引き、送る前に宛先の本人を確かめる（#577 PR-3）。確かめる順は、heartbeat の候補のペイン → tmux に在る → ペインの端末のフォアグラウンドのプロセスが lease の binding（pid と開始時刻）。確かめられなければ送らずに exit 5
  - ラベルは、自分の lease を親に持つ子の lease だけから引く。lease で引けない（自分の lease が分からない・候補が無い・binding の無い lease しか無い）ときは、移行のあいだだけ registry で解決する
- `--to-parent` … 子が親へ送る。自分の lease（`OE_LEASE_ID`）の親の lease のいまの持ち主へ送るので、統括が交代しても後継へ届く。`OE_LEASE_ID` が無い子と、自分の lease に親が書かれていない子は `PARENT_TMUX_PANE` へ送る。自分の lease の記録を読めないときは落とさずに exit 2
- `--brief <path>` … `"<path> を読んで進めて。"` を payload 先頭に付ける（旧 `--kickoff` は deprecated alias・#255）
- `--no-enter` … 投入のみ（ステージ＝人間が読んで Enter）
- 子→親の返信: `oe-send --to-parent "申し送り..."`（明示された宛先があればそちらが先・`doc-flow-guardrail` の委譲固定節「報告の宛先」）
- exit: 0 送った / 1 宛先が無い / 2 呼び方・環境の誤り / 4 未着の可能性（`OE_SEND_SIGNAL_MISS=1` のときだけ）/ 5 lease から引いた宛先の本人を確かめられない（送っていない・`%N` なら送れる）か、相手の画面が空くのを待つあいだに本人が替わった（送っていない・下の段落）/ 6 `--to-parent` を Codex の子の主の会話でない会話から実行した（送っていない）/ 7 宛先の画面が空かなかった（送っていない・下の段落）
- payload は 1 行保証（改行は fail-fast で拒否）。自動 Enter 後に観測ベース finalize（`OE_SEND_FINALIZE=0` で無効）

### 相手の画面が空くのを待つ（#486・#490）

宛先が Claude Code のとき、自動 Enter の送信は、送る前に相手の画面を読み、1行を受け取れる形になるまで待つ。上限（`OE_SEND_READY_TIMEOUT`・既定 10 秒）まで空かなければ、文字も Enter も送らずに exit 7 で返す。

| 画面 | 動き |
|---|---|
| 入力欄が空（薄い字で出る次の発話の候補だけのときも空と数える） | すぐ送る |
| 選択の問い（AskUserQuestion）か許可の確認が開いている | 待つ。送ると、文字と Enter が選択肢に入り、人が選んでいない答えが確定する |
| 入力欄に書きかけがある | 待つ。送ると、書きかけにつながった1つの発話として送信される |
| 見分けられない・画面を読めない | いままでどおり送る |

- 待ったあと、送る直前に、lease から引いた宛先の本人を確かめ直す。待つあいだに相手の Claude Code が終わってペインがシェルに戻っていた・統括が交代していた・同じペインで binding が別のプロセスのものに更新されていたときは、送らずに exit 5 で返す（lease が閉じていれば 1）。引き直した先へそのまま送ることはしない（待って確かめた画面は、前のペインのものなので）。生のペイン番号・registry・`PARENT_TMUX_PANE` で引いた宛先は、比べる元が無いので確かめ直さない
- 送らなかったら、相手の画面が空いてから同じコマンドをもう一度実行する（宛先が替わっていたときは、もう一度実行すると引き直す）。`--to-parent` で自分の lease に親の lease があれば、送れなかったことを `delivery_held`（`held_reason` は `screen_dialog` か `screen_draft`。待つあいだに宛先が替わったときは `target_changed` か `not_self` など）として残す
- 待たない場面: `--no-enter`（人が画面を見て送るための投入で、Enter を撃たない）・宛先が Codex（画面を確かめていない）・`OE_SEND_READY=0`
- 相手が処理の途中でも、入力欄が空なら待たない（Claude Code が、いまの処理のあとの発話として受け取る）
- `oe-delegate`・`oe-kick` の最初の1行と `oe-report` も同じ送信口を通るので、同じに待つ。子の最初の画面にフォルダの信頼の確認（はじめから「No, exit」が選ばれている）が出ていれば、`oe-delegate` は1行を送らずに 7 で止まり、子のペインは残す
- 最後に画面と本人を確かめてから送るまでの短いあいだに、問いが開いたり、人が書き始めたり、相手が終わったりすることは防げない。画面の形は Claude Code 2.1.356 で確かめた

### 到達の確認（#299）

送信のたびに相関 ID（nonce）を payload 末尾へ `[oe:<ULID>]` として載せる（`OE_SEND_NONCE=0` で無効）。受け手のセッションでは `UserPromptSubmit` hook（`canonical/hooks/scripts/oe-prompt-receipt.sh`）が、それを 1 ターンとして取り込んだ瞬間に `prompt_received` を追記する。**送信と受領を nonce で突き合わせる。** 鍵は送信ごとに一意なので原理的には 1 対 1 だが、**そう言えるのは read 側が nonce と宛先ペインの両方を見る場合に限る**（`oe-undelivered` はそうしている）。nonce だけを見ると、別のペインが同じタグを submit しただけで受領扱いになる。

- 受領印は**受け手の `$TMUX_PANE` に束縛される**。ただし取り違えが防げるのは、read 側がその束縛を照合する場合だけである。送信側の画面 scrape は使わない（実測で逆を指していた・#299 P0）。
- 言えるのは「そのセッションが 1 ターンとして取り込んだ」までである。読んだ・実行した、ではない（それは `report_received` / `oe-ack` の層）。
- **これは Claude Code の hook 契約への依存である。免疫があるとは言わない — 壊れ方がましだと言っている。** 失効した画面の目印は静かに嘘の値を出し続けたが、hook 契約が壊れた場合は印が出なくなる。
- **「ましだ」が成り立つ条件を書く。** (a) `oe-selfcheck` が**実行されること**（定期実行は未配線・下記）、(b) read 側が宛先ペインまで照合すること、(c) `.prompt` が取れない契約変更が診断へ残ること。いずれも実装してあるが、(a) は人が実行するまで動かない。**そこが埋まるまで「marker よりまし」は条件付きの主張である。**
- **`oe-selfcheck` 自身に定期実行の配線が無い。** 壊れたことに気づく仕掛けを、気づかれないまま放置できてしまう。cron / launchd への登録は owner 環境依存なので本 issue では行わない（surface のみ）。
- `--no-enter`（ステージのみ）には nonce を載せない（`message_sent` を emit しないため、突き合わせ先の無い受領印を作らないため）。
- **副作用として payload が約 32 文字伸びる。** 長文はもともと入力欄で折り返すと finalize の照合が外れる（#299 で判明した機構）ので、境界付近の送信がわずかに折返し側へ寄る。P2-b（折返し対応）は owner 判断で採っていない。

**これで transport 凍結の再判定に必要な材料が揃う。** 2026-06-09 の「transport 据え置き」は「clean 環境で症状を再現できない → 比較計測が不能 → 賭けない」という三段の理由で決まった（`docs/plans/2026-06-09-plan-oe-send-ingestion-rootfix.md` §2〜§3）。受領印は実トラフィックでの取り込み率を出すので、**当時の三段目（比較計測が不能）の前提が崩れる。**

**前後比較に使う測定器はリポジトリに置いてある。** `scripts/measure-delivery-arrival.py` である。**前後比較は同一の測定器でなければ成立しない**（別々に書き直すと方法が変わって比較できなくなる）ので、方法をコードとして残してある。受領印は #299 以降の送信にしか付かないので、**transport 変更の「前」のベースラインを取れるのはこの測定器だけ**である（transcript が残っている限り過去へ遡れる）。使い方・環境依存・秘匿の境界はスクリプト冒頭の docstring に書いた。

**ただし「前後比較ができる」とまでは言わない。** 成立条件が3つある。(a) 旧 transport 側の受領印ベースラインが存在しない（「前」が無い。これから貯める必要がある）。(b) 受領印の欠落は transport 未達だけでなく、hook 未発火・契約変更・書き込み失敗・rotation・nonce 生成失敗とも混同する。(c) タグで payload が約 32 文字伸びるので、計測の導入自体が対象の挙動をわずかに変える。**替えるかどうかの判断は #299 の範囲外**（owner 判断で P1 の後）。

関連 lib: `delegate-send.sh`（`oe_send_line` / `_oe_send_nonce`）/ `delegate-registry.sh`

## oe-list — 宛先候補の一覧

現サーバの生存ペインを source 列（pane-issue / spawn-registry / pane-title）付きで表示。`oe-send <target>` に渡すラベル / ペインID の確認用。

```bash
oe-list
```

関連 lib: `delegate-registry.sh`

## oe-register — 自己 root 登記 / 既存 pane の委譲 link（#259）

手動起動した pane（spawn を経ないため registry に出ない）を登記し `oe-tree` / cockpit に現す。`root` で自分を root として、`link %N` で相手 %N を自分の下の子として登記する。

```bash
oe-register root [--label <#N|name>] [--name <supervisor_name>] [-w WORKSPACE] [--force]
oe-register link <%N> [--label <#N|name>] [-w WORKSPACE] [--force]
oe-register rename --name <新しい名前> --board <席の宣言> [-w WORKSPACE] [--dry-run]
```

- `root` … 自ペイン（`$TMUX_PANE`）を `parent_pane=""` の root entry として登記（手動起動の統括を可視化）
  - 自分の lease が統括の lease なら、セッション名の要求（`cockpit <リポジトリ名>`・#576）も書く。`--label` を省いても、`#N` や作業名を渡しても書く（#815。label は登記の表示にだけ使い、名前には入れない）。同じ席の要求がもうあれば書き直さないので、名前が一度付いたあとに手で付けた名前は、もう一度実行しても残る。要求の無いまま席にいた統括は、もう一度実行すると要求が書かれ、次のプロンプトで `cockpit <リポジトリ名>` になる。委譲の lease のまま root になった子と、退任した統括は、label が `cockpit` のときだけ書く。書かないときは理由を標準エラーに1行出す
- `--name`（#671）… 統括の名前（`supervisor_name`）。同じリポジトリに統括が複数いるとき、2人目以降に付ける。登記を書く前に名前つきの lease を確保し、同じワークスペースの開いた統括と名前が重なるか、`.oe/supervisors/<名前>/` がもうあれば、登記も lease も書かずに exit 1 で止まる。登記の label は `cockpit <名前>`、セッション名は `cockpit <リポジトリ名> <名前>` になり、lease の label は `cockpit` のまま。`--name` を省いた再登記は自分の lease の名前を引き継ぎ、名前の付け替えはしない。名前の無い統括が同じワークスペースに2人目として席を取ると、止めずに警告だけ出す（文書の置き場が重なる）。**#727 から**、名前の無い `root` も、lease を作れる環境（`CLAUDE_PID` と `CLAUDE_CODE_SESSION_ID` がある）では登記の前に lease を作る。名前が要るワークスペース（名前のある開いた統括がいる・名前の無い置き場を付け替えで閉じた・名前の無い統括の付け替えの途中）では、名前の無い lease を作らず、登記も書かずに exit 1 で止まり、目的ごとに実行するものを出す（交代の後継なら `oe-handoff take`、新しく立てるなら `--name`、いまいる統括に名前を付けるなら `oe-register rename`）。`.oe/supervisors/` があるかは判定に使わない（統括をやめたあともフォルダは残るので、使うと、一度2人目がいたリポジトリが名前の無い1人に戻れなくなる）。lease のある名前の無い統括がもう一度実行したときは止めずに、名前を付ける案内を出す
- `rename`（#727）… 統括の名前を付ける・付け替える。**統括本人が自分の Bash から実行し、終わるまで待つ**（実行しているあいだ、判断ボードのファイルや引き継ぎ文書をほかのツールで並べて書かない。手の書き込みはロックを取らないので、閉じた側に残りうる）。`--board` にはいまの席の宣言を渡す。本人であること（binding・ペインのフォアグラウンド・ワークスペース）と、断る条件（交代の途中・席の宣言が自分のペインを指していない・名前が重なるか予約されている・同じワークスペースにほかの名前の無い開いた統括がいる・移すファイルをほかの統括の退任の申告が指している）を確かめてから、付け替えの記録（`.oe/.supervisor-rename-<lease_id>.json`）を置き、統括の作業層のファイルを作業用のフォルダへ写し、名前のロックの中で新しい置き場（`.oe/supervisors/<新しい名前>/`）へ一度に移して、lease の名前を書き換える（**ここが境**）。境のあとで、元のファイルを閉じた名前（`<ファイル名>.renamed-to-<新しい名前>`）に変え、元の置き場に閉じた印（`.renamed-to`）を書き、セッション名の要求と登記の label を新しい名前にする
  - 移すのは、決まった名前の通常のファイル（席の宣言・引き継ぎ文書・判断ボードのデータと台帳・見取り図など。集合は `lib/supervisor-dir.sh` の `oe_supervisor_owned_files`）だけである。子への書面・報告・問い・承認の記録と、写し（`*.bak-*`）は元の置き場に残る。カードの key と番号は変えない
  - 境の前で失敗するか落ちたら、同じコマンドをもう一度実行すれば、この回の作ったものを消して、もとの名前に戻す。境のあとで止まったら、もう一度実行すれば残りを終える。止まっているあいだは、同じワークスペースの判断ボードの合わせ直しと、その統括の `oe-handoff`・`oe-recover`・`oe-lease close` が止まり、誰が何を実行すれば解けるかを出す。`--dry-run` は確かめた結果と移す一覧と、途中の記録があればその状態を出し、何も書かない
  - 終わったら、新しい置き場のパスと、生きた子と、子に伝える1行の案を出す。判断ボードを公開しているなら、付け替えのあとの最初の公開は URL を渡す（ページのファイルのパスが変わるため・`judgment-board-flow` の12節）
  - 名前のある統括を付け替えても、古い名前のフォルダは閉じた印とともに残るので、古い名前は予約されたままで使えない
  - exit: 0 付け替えた（表示の反映まで済んだ）/ 1 止まった（断った・戻した・境のあとで止まった・ほかの付け替えが走っている。どれかを出力に書く）/ 2 呼び方の誤り。手順の番号と試験用の差し替えは `lib/supervisor-rename.sh` の冒頭にある
- `link <%N>` … 相手 %N を自分の下の子として登記（spawn を経ない委譲関係の登記）
- guard（verb 側・横取り/事故防止）: `link` は target 非生存 / `%self`（self-cycle）/ 生存する別親の子 → 拒否（`--force` で reparent）・orphan は引き取り可・既に自分の子は冪等。`root` は生きた親を持つ委譲子の自己 root 化を拒否（`--force` で明示 re-root）
- `link` は、target が自分の祖先（登記の `parent_pane` を自分から上へたどって当たるペイン。root を含む）のときも拒否する（#510）。自分の子にすると親子の輪になり、root が消えるためで、`--force` でも上書きしない。終わったペインの行も、GC で消えるまでは辺として数える。相手の lease が自分の lease の祖先のときも、登記を書く前に拒否し、登記も lease も書き換えない（登記の行が消えて lease の親だけが残っているときのため。登記だけを書くと、登記と lease の親子が逆向きに食い違う）。親子の向きを入れ替えたいときは、先に自分を `root --force` で root にしてから `link` する。生きた親から `root --force` で付け替えると、自分の lease の親も外す。lease の祖先で断るとき、登記に生きた親が無ければ `root --force` では lease の親が外れないので、その指定は勧めない。`root` が子の lease の空の親を補うときも、子の lease が自分の lease の祖先なら補わない
- `--label` は LF/CR を fail-fast 拒否。tmux 内必須（`TMUX_PANE`）・jq 必須
- 既存 verb・lib の write path（`oe_reg_record`）は無変更。本 verb はそれを呼ぶだけ（additive）

関連 lib: `delegate-registry.sh`（record/GC）。読取側 `oe-ident` / `event-bus.sh` の role 導出は「自 entry かつ parent_pane 非空」＝自己 root を `child` と誤導出しない（#259）

## oe-handoff — 統括の計画的な交代（#390）

統括セッションの**計画的な交代**（前任が応答できる状態での引き継ぎ）を4つの subcommand に分ける。**応答しない前任からの復帰は本 verb の担当ではない**（#355 の別 verb）。分かれ目は前任が自分の状態を申告できるかどうかの1点である。

```bash
oe-handoff prepare [-w WORKSPACE] [--out <path>] [--predecessor <%pane>]
oe-handoff start   [-w WORKSPACE] [--handoff <path>] [--dry-run]
oe-handoff take    [-w WORKSPACE] [--board <path>] --handoff <path>
                   [--generation <N>] [--predecessor <%pane>] [--reason <r>]
oe-handoff retire  [-w WORKSPACE] [--board <path>] [--handoff <path>] [--execute]
```

**走るセッションが subcommand ごとに違う。** ここを間違えると検査の対象がずれる。

| subcommand | 走るセッション | 何をするか |
|---|---|---|
| `prepare` | 前任 | 機械で取れる状態を引き継ぎ文書へ書き、最後に自分の lease へ退任の申告を書く。**書くのは引き継ぎ文書と、自分の lease の退任の申告だけである** |
| `start` | 前任 | 後継のペインを起こし、引き継ぎ文書のパスを送る |
| `take` | 後継 | 前提を全部確かめてから席を取りに行く。前任の有効な退任の申告が `--handoff` の文書を指していなければ、lease を進めない |
| `retire` | 後継 | 前任を閉じてよいかを判定する。**引数なしは下見。`--execute` だけが閉じる** |

- `prepare` … open PR / worktree / 生きた委譲子 / 常駐の見張りの登録 / ブランチと HEAD / 未 push / 前任の session_id と context% と拍動の古さ / **前任のペインの pid**（`retire` が閉じる直前に同一性を確かめる鍵）を集めて、引き継ぎ文書の**機械が書く節を毎回まるごと上書き**する。**人が書く節は触らない**（人が値を写す経路を残すと食い違いが生まれる）。目印は行全体が一致する形で検査し、1組だけ・順序が正しいことを**書き換える前に**確かめる。**#710 から、prepare は自分の lease に退任の申告を書く**（下の「退任の申告」の段落）
- `start` … `oe-delegate` を**使わない**。**登記の上では前任の子にしない**（素の pane として `claude` を起こし、`PARENT_TMUX_PANE` も渡さない）。**ただしペインの位置は別の話で、前任のペインを `-t` で指して割る**（`-t` を渡さない `split-window` はフォーカスしているペインを割るので、前任が自分のペインを割るつもりで撃っても別の window に出る。実地で踏んだ・2026-09-14。`oe-delegate` は同じ理由で `-t` を渡している）。**`TMUX_PANE` が空なら割る先が決まらないので撃たずに止める**（exit 2）。理由は、後継の自発的な報告の宛先がこれから停止する前任のペインに焼き込まれるからである（以前はもう1つ「後継自身が生きた委譲子に数えられて `take` が永久に通らない」という理由があったが、**子が交代を止めなくなったので効かない**・owner 裁定 2026-09-13）。起動と kickoff を分け、**ペインが現れなければ送らない**。送るパスは正規化した絶対パスで（#710）、最後の出力で `take --handoff <そのパス>` を案内する
- `take` … 順序は「確かめるものが先、書き換えるものが後」。前提（引き継ぎ文書の有無 / 前任の pane が board の宣言と一致 / 前任の session_id が引ける / 見張りの状態）を済ませてから、自己登記 → board の書き換え → 検算 → 交代イベントの順に触る。**何度実行しても同じ結果になる**（既に席に居れば何もしない）。**生きた委譲子は数えて出すが、席を止めない**（後継が誰を引き受けたかを知るための表示である・owner 裁定 2026-09-13）。**#710 から、`--handoff` は必須で、前任の lease を作らない**。前任の generation を進める前に、前任の有効な退任の申告が `--handoff` の文書を指していることを確かめる（下の「退任の申告」の段落）
- `retire` … 機械の検査をやり直して前任の自己申告と突き合わせ、食い違いを列挙する。閉じる直前に**そのペインがいまも前任のものか**を、**tmux server の世代**・pid・その pid のコマンド名で確かめる（session_id は引ければ突き合わせ、**引けないことでは止めない**）。server が再起動すると pane 番号も pid も作り直されて再利用されるので、**世代が違えば閉じない**。**閉じる相手の pane / session_id / pid は、目印の完全性を確かめた機械の節の中の値だけ**を使う（文書の散文から読み取らない）。**自己申告の照合は「処分が付いた表の行」に対してだけ行う**（散文に番号を書いても処分にならない。PR は `#<番号>` の形で書く）。**停止の必須条件は1つで、自己申告の各項目に処分（`済んだ` / `引き継ぐ` / `取り消す`）が付いていること**。**処分が付いていても、自己申告の節が、前任が初めて `prepare` を実行したときから1文字も変わっていなければ閉じない**（引き継ぎ文書は世代をまたいで使い回すので、前の世代の申告が残っているだけだと読む・#495）。`--execute` は**検査をやり直してから**閉じるので、下見と実行のあいだに入った新着も検出する。**生きた委譲子と session_id は閉じない理由にしない**（下記）
- **`--execute` が触れるのは前任のペインだけである。** board・登記・イベントログ・worktree・PR には触れない。後始末（登記の掃除・worktree の掃除・issue の close）は人のゲートのまま残す
- **`--execute` を実行するのは後継である**（owner 裁定 2026-09-12）。owner は実行しない
- 席の読み取り規則は `lib/seat.sh` にあり、`oe-vitals` と**同じ関数**を使う（2箇所に同じ規則を実装すると片方が取り残される）。書き換えは席の pane と鮮度の日付だけを触り、**系譜の散文は書き換えない**。書き換えの前に compare-and-swap で現在値を確かめ、書き込みは `mkdir` のロックで排他する
- 交代は `oe-events.jsonl` に `supervisor_succession` を1本残す。**from / to の role はどちらも空**である（交代は spawn の親子ではなく並列の継承なので、role に parent/child を焼くと死んだ前任の下に後継がぶら下がる歪みを記録の側から追認することになる）。emit の戻り値は信用せず、追記したはずの行を読み直して確かめる

**前提条件は緩く、確認は結果で取る（owner 裁定 2026-09-13・2件目）**: **交代を止めるのは「閉じる相手を取り違える経路」と「仕事が失われる経路」だけである。**

- **止めるもの**: 前任と自分が同じペインでないこと / board の席が自分を指し、引き継ぎ記録の前任と board の註が一致すること / **自己申告の各項目に処分が付いていること** / 閉じる直前の再検査（pid とコマンド名の突合・食い違いが見えたら止める）/ **前任の lease のいまの generation に有効な退任の申告が無いこと、それが `--handoff` の文書を指していないこと**（#710・`take` が lease を進める前）。
- **止めないもの**: 生きた委譲子の有無 / **前任の session_id が引けるかどうか** / transcript が使えるかどうか。いずれも**引けなかったことは記録して進む**（「引けた」と「引けなかった」は1つにまとめない）。
- **なぜ緩めたか**: 「session_id が引けない＝停止が取り消せない」という前提が実態と合わない。**復帰の手段は別に在る**（`claude --resume` の一覧から選ぶ / 直後なら ID が分かっている / 分からなくても新しいペインから復帰できる）。実運用でこの故障は頻出していない。
- **確認は結果で取る**: 交代が成功したかは、前提を先に確かめるのではなく、**やったあとに観測できるもの**で見る。後継が cockpit に出ること（登記の root・`oe-tree`）・board の席が後継を指すこと（`take` の検算）・**通信が通ること**（後継と子のあいだで送って受領印が返る）。
- `prepare` に**人がセッション ID を渡す口は作らない**（owner が不要と判断）。

**生きた委譲子を抱えたまま交代する（owner 裁定 2026-09-13）**: **子が生きたままの交代が正常系である。** 4つの verb はどれも子の数で交代を止めない。責任の形は「**前任は子を引き渡す・後継は統括の仕事をまるごと引き受ける**」で、前任が子を抱えて看取るのではない。

- **なぜ止めなくてよいか。** supervision はリクエストとレスポンスで回るので、後継が子へ指示を送れば**子は送ってきた相手に返す**。子は agent なので、環境変数ではなく「誰から来たか」を見る。統括の交代をまたいで同じ子が後継へ報告した実例がログにある（`%157` が 2026-07-10 に `%144` へ、同日 `%158` へ送っている）。
- **残る抜けは1つだけである。** `PARENT_TMUX_PANE` は書き換えられないので、**誰にも聞かれずに子が自分から出す報告**は、前任のペインを指したまま残る。
- **これを防ぐには、後継が各子へ「報告の宛先は後継の pane である」ことを明示して伝える必要がある。挨拶では防げない。** `bin/oe-report` は親を環境変数だけから解決する（以前の `/tmp/oe-parent-<自 pane>` ファイルへのフォールバックは、書く側が無かったので #577 PR-6 で外した）。だから差し替える方法は実質的に無く、**宛先が変わるのは子が新しい pane を明示して送るときだけ**である。以前 README が推していた返信の書き方 `oe-send "$PARENT_TMUX_PANE"` は、伝えないかぎり前任を指す。#577 からは、返信は `oe-send --to-parent` に一本化した。`OE_LEASE_ID` を持つ子は親の lease のいまの持ち主へ送り、送る前に本人を確かめるので、交代のあとも後継へ届く。この抜けが残るのは、`OE_LEASE_ID` を持たない古い子（`--to-parent` が `PARENT_TMUX_PANE` に落ちる）と、`oe-report` を使う子だけである（#603 で外すまで）。
- **伝えるまでは防げない。** 「後継が指示を送れば子は送ってきた相手に返す」は**子がそう振る舞うことに依存する**（子は agent なので送信元を見て返せるが、機構がそれを保証しているわけではない）。この区別は実装SO の指摘で書き直した（2026-09-13）。
- **この抜けは交代を止める理由にしない。** 止めるほうが害が大きいという裁定である（子を抱えた統括が context を使い切っても退けなくなる）。`take` と `retire` は引き受けた子を一覧で出す（**最新は `retire` の閉じる直前の数え直し**。**ただし数え直しに失敗した経路では一覧が出ない** — そのときは「誰を引き受けたかは確かめられていない」と断る）。**`retire` が抜けの在り処を出すのは、`--execute` が停止まで通った経路だけである**（下見と、停止を拒んだ経路では出ない）。**登記のつけかえの案内は、そのうち閉じる直前の数え直しで0件と確かめられた経路だけ出さない**（数え直しができなかった `unknown` では出す）。`take` の側は「まだ実行できない段階」なので未了として挙げるだけである。**「毎回明示する」とは書かない** — 実際に出る条件を確かめずにそう書いていたのを訂正した（2026-09-14・設計SO の指摘で条件を2つに分けた）。
- **以前はここで止めていた**（旧 DJ-11 = 「生きた委譲子が0体であることを `take` の前提にする」）。前提は「前任の pane を閉じると生きている子の戻し先が死ぬ」だったが、**実測が前提を否定した**。狭い前提（自発報告の経路）を主経路に一般化していた。

**root が2本並ぶ件（2026-09-14 に書き直した）**: `oe-register root` は**前任の root の登記を失効させない**ので、交代の直後は `oe-tree` に `cockpit` の root が2本並ぶ。**ただし残り続ける歪みではない。** 登記への書き込みは末尾で GC（`lib/delegate-registry.sh` の `oe_reg_gc`）を呼び、GC は生存ペイン一覧に無い登記を消す。**後継が子を `oe-register link` でつけかえると、その書き込みが契機になって前任の root 登記も掃かれる**（1手で2つの症状が消える・実測 2026-09-13）。**子が0体の交代では、前任を停止したあとに登記へ触れる契機が無いので残る**（`take` も `oe-register root` を呼ぶが、それは前任がまだ生きている段階なので GC は前任の root を消せない。設計SO の指摘・2026-09-14）。 そのときは `oe-register root` をもう一度実行して契機を作れる（冪等）。**消えたかは木で見る**（GC は掃けないことがある）。以前は「この単位では直さない残っている歪み」と書いていたが、**手順1つで閉じることが分かったので訂正した**。lean の決定（`docs/decisions/2026-07-09-decision-238-239-succession-watchdog-lean-arch.md`）が「topology の歪みは段階1 の外」としている範囲にあたる。**後継が機械で状態を取るときにこの歪みを踏む**ので、見えた側で読み替える。

**確かめられないこと（正直に）**:

- **`start` の待ちは「入力を受け付けられる」ことの確認ではない。** ペインの存在は作った直後から成立し、その中の TUI が初期化を終えたかは起動側から分からない。画面を読んで判定する形は採らない（バージョンで消える目印に頼る形になる）。到達は受領印（`oe-confirm` の照合）で見る
- **`oe-vitals` の最終走査は、job の記録が古いことまでしか言えない。** #726 から `take` は `oe-selfcheck` の `vitals-freshness`（job が書く `latest.json` の古さ）を出し、古ければ `launchctl print` の材料（ロードされているか・最後の終了コード・`cron.log` を最後に書いた時刻）を並べる。記録が古い理由（job が無い・動いて失敗している・動いていない）は材料から人が読む。`take` は最後の終了の経路で job を登録し直すが、記録が古いだけでは中身が同じ job を登録し直さない
- **pane がすぐ再利用され、新しいセッションがまだ拍動を書いていないあいだは、旧世代の session_id を採りうる。** セッションが自分の id を名乗る経路が無いかぎり、この逆引きの抜けは無くならない。`take` と `prepare` は拍動の古さを出して、人が判断できる材料を残す
  - **`retire` が閉じる側では窓を狭めた**（2026-09-13）。`prepare` が前任のペインの pid**とその pid のコマンド名**を機械の節に記録し、`retire` は `kill-pane` の直前に両方を突き合わせる。記録に無い（古い形式の）引き継ぎ文書では閉じない（`prepare` を走らせ直す）。
  - **「防いだ」とは書かない。** `#{pane_pid}` は tmux の定義では**そのペインの最初のプロセス**である。ペインのコマンドとして `claude` を起こした形（`oe-handoff start` と engine の spawn はこれ）なら claude 自身だが、**既存のシェルの中で手で起動した形ではシェルの pid**になり、**前任の claude が終わってシェルだけ残っていても pid は変わらない**（`canonical/skills/delegate-task/SKILL.md` に同じ性質が書いてある）。だから **pid のコマンド名が `claude` でなければ「確かめられない」として閉じない**。この形のペインでは、停止は人の判断に残る。
  - **残る窓**: ペインのコマンドが `claude` である形でも、claude が終われば通常そのペインは閉じるので窓は狭い。**逆引き（拍動からの session_id）自体の抜けは残る**が、閉じる判断は pid とコマンド名の突合を通るので、その抜けだけで閉じることはない

**退任の申告（#710）**: `take` は、前任の lease のいまの generation に有効な退任の申告（`retire_declaration`）があり、それが `--handoff` で渡した引き継ぎ文書を指すときだけ、前任の generation を進める。後継の手元にある「前の交代の引き継ぎ文書」だけで lease を進めないためである。

- **書く**: 前任の `prepare` が、文書を置き終えてから最後のステップで書く。書けるのはその generation の binding 本人だけである（自分のプロセス `CLAUDE_PID` を binding に持つ統括の lease があり、その lease の workspace がこの `prepare` の workspace と同じディレクトリで（`take` と同じく実のディレクトリで比べる）、前任のペインのフォアグラウンドのプロセスが自分であること）。中身は、書いた時刻・期限・binding の pid と開始時刻・文書の正規化した絶対パスである。`prepare` は文書を書く前にいまの generation の退任の申告を消すので、もう一度実行すると書き直される。**`prepare` が exit 0 で終わらなかったときは、退任の申告がどの文書を指しているかを当てにせず、`prepare` をもう一度実行する。**
- **有効**: 期限のうち（既定は書いてから2時間。`OE_LEASE_DECLARATION_TTL_SEC` で変えられ、空なら既定、正の整数でなければ `prepare` は何も書かずに exit 2。試験用の時刻 `OE_LEASE_NOW_EPOCH` は、lease の置き場が既定（HOME の下。末尾の / や symlink の別表記で明示しても同じ）のときは効かない）・書いた時刻が今より先でない・いまの binding が書いたもの、の3つを満たすもの。退任した generation の退任の申告は数えない。
- **文書の流れ**: 後継は `start` から受け取ったパスを `take --handoff` に渡す（`take` は既定も `OE_HANDOFF_FILE` も使わず、`--handoff` が無いか、パスかたどった先の実のパスに改行があれば、何も書かずに exit 2）。`prepare` の案内も、`start` に `-w`（実のパス）と `--handoff` を付け、引用符で囲んだ1行で出す。`start` の案内の `take` の行も、パスを引用符で囲む。どちらの行も、そのまま走らせられるように`oe` コマンドから呼ぶ形（`oe handoff start …`・`oe handoff take …`）で出す（`oe-handoff` の素の名前は PATH に無い）。文書を既定から動かすなら、`prepare --out <path>` → `start --handoff <path>` → `take --handoff <path>` → `retire --handoff <path>` の順に同じパスを渡す。1つの文書を指す有効な退任の申告は1つだけで、同じリポジトリの2人の統括は同じ置き場を使えない（`prepare` も `take` も止まる。ただし2人の `prepare` の実行が重なると、短いあいだだけ止まらない形が残る。decision の「決めていないこと」）。パスの正規化は、親のディレクトリを実のパスに直し、親が無ければ在るいちばん近い祖先を実のパスに直して無い部分を足す。それでも置き場を作る前の照合は、無い部分の `..` の先の symlink や、ファイルシステムが同じ名前と読む別の綴り（Unicode の正規化の違いなど）を見落としうるので、`prepare` はあと2回照らす。置き場の親を作った直後（文書に何か書く前・実のパスで照らし、文書が在れば同じファイルかも見る）と、文書を置いたあと退任の申告を書く前（置いた文書と同じファイルを指すか）である。見つかれば退任の申告を書かずに exit 1 で止まる。2回目で見つけたときは、自分が作った文書を、置いたときと同じファイルのときだけ消す。同じ文書かは、正規化したパスの文字列が同じか、同じファイルか、どちらかのファイルが無く英字の大文字と小文字だけが違うかで決める。
- **`take` が止まったときの次の手**（どれも lease の記録と席の宣言を書き換えずに exit 1）:
  - 退任の申告が無い・期限を過ぎた・書いた時刻が先・binding が更新されたあと → 前任のセッションで `prepare` をもう一度実行してもらい、もう一度 `take` を実行する。修正の前に `prepare` した交代も、ここで止まる。
  - 渡した文書が退任の申告の文書と違う → `start` から受け取ったパスを渡す。前任が別の置き場で `prepare` をもう一度実行したなら、新しいパスを前任から受け取る。
  - 別の統括の有効な退任の申告も同じ文書を指している → それぞれの統括が別の置き場（`--out`）で `prepare` をもう一度実行するまで待つ。相手の統括が止まっているなら、その統括の `oe recover` か、期限が切れるのを待つ。
  - 前任の lease が無い → 前任のセッションで `oe register root` を実行し、`oe lease whoami` で lease ができたことを確かめてから `prepare` をもう一度実行する。
- **`take` の再実行**: lease を進める前に止まった `take` は、上の次の手のあとにもう一度実行する（退任の申告をもう一度確かめる）。lease を進めたあと、席の宣言やイベントを書く前に止まった `take` は、もう一度実行すると lease を飛ばして席の宣言とイベントを書く。いまの generation は後継のものなので、退任の申告は確かめない。席の宣言が既に自分を指してイベントだけが無いときは、`--predecessor`・`--generation`・`--handoff` を明示してもう一度実行する。
- **交代をやめたとき**: 退任の申告は期限が来るまで有効なので、起こした後継のペインを閉じる。閉じ忘れた後継が期限のうちに `start` から受け取ったパスで `take` を実行すると、ふつうの交代と見分けられない。
- **範囲の外**: codex で動く統括は計画的な交代を実行できない（`prepare` も `take` も `CLAUDE_PID` を求める）。

**統括が複数いるとき（#671）**: 名前のある統括（`oe-register root --name`）の引き継ぎ文書の既定は `<workspace>/.oe/supervisors/<名前>/handoff.md` で、名前の無い統括はいまの `<workspace>/.oe/handoff.md` のまま。名前は verb が扱う lease から取る（start・retire は自分の lease、prepare は自分のプロセスを binding に持つ lease・#710）。take は既定を使わず、`--handoff` を必須にする（#710）。名前のある統括がいるワークスペースで lease を確かめられないときは、旧い既定に落とさずに止まる（`--handoff` で渡す）。take・retire は、席の宣言（board）の置き場と lease の統括の名前が合わなければ何も書かずに止まる（名前のある統括の席の宣言は `.oe/supervisors/<名前>/` に置く）。名前のある統括の自己登記と交代のイベントの label は `cockpit <名前>`。自己申告の処分の語に `担当外`（同じリポジトリのほかの統括の PR と worktree）がある。lib: `supervisor-dir.sh`。

**統括の名前の付け替え（#727）**: 4つの工程はどれも、lease を決めた直後で最初の書き込みより前に、その lease の付け替えの記録を見る。付け替えが走っているか途中で止まっていれば何も書かずに止まり、誰が何を実行すれば解けるかを出す（`take` は、後継が前任の付け替えを実行できないので、前任に実行してもらうか、前任が終わっていれば owner に確かめてから `oe-lease bind --owner-confirmed` で lease を自分に結んで実行する案内を出す）。段が `closed`（付け替えは済み、表示の反映が残っている）なら診断を出して続ける（`retire` は「後継が引き受けるもの」の節に出す）。`prepare` と `start` は、引き継ぎ文書の名前が `.` で始まるときと、付け替えで閉じた置き場の閉じた名前のときに止まり、新しいパスを出す。名前のある統括の後継が `take` で書くセッション名の要求の ID は `<lease_id>:<generation>:<名前>` である。名前が要るワークスペースで名前の無い統括の後継が `take` を実行すると、名前を付ける案内を診断として出す（止めない）。

関連 lib: `seat.sh`（席の解決・書き換え・検算）/ `handoff-state.sh`（機械で取れる状態の収集・read-only）/ `delegate-registry.sh`（登記）/ `event-bus.sh`（交代イベント）。テンプレート: `../templates/handoff.md.template`。

---

## oe-lease — 統括と委譲子の lease の記録（#577）

統括と委譲子の「誰か」を、tmux のペインと切り離した lease の記録（`~/.claude/state/oe-lease/<lease_id>.json`）で持つ。記録を作る・名乗る・引く・閉じる・掃除する verb である。記録の読み書きは `lib/lease.sh` が持ち、この verb は呼び方を決めるだけである。設計の正本は [`../docs/discussions/2026-11-06-discussion-577-record-identity-key.md`](../docs/discussions/2026-11-06-discussion-577-record-identity-key.md)。

```bash
oe-lease create --label <label> [--kind supervisor|delegation] [-w <workspace>] [--parent <lease_id>] [--generation <N>]
oe-lease create --root --label <label> [-w <workspace>] [--generation <N>] [--name <supervisor_name>]
oe-lease bind <lease_id> [-w <workspace>] [--owner-confirmed]
oe-lease whoami
oe-lease resolve <lease_id|label>
oe-lease show <lease_id>
oe-lease close <lease_id>
oe-lease finish [--check] <lease_id>
oe-lease gc [--days <N>] [--dry-run]
oe-lease adopt [--dry-run]
```

- 言葉: **lease** は人が入れ替わっても続く持ち場（統括の lease・委譲1件の lease）。**generation** はその lease に座った1つの会話で、交代でだけ進む（resume では進まない）。**binding** は generation と、いまその会話を動かしているプロセス（pid・開始時刻・コマンド名）の結び付き
- `create --root` … 手で立てた統括が自分のコマンド実行ツールから実行する。lease を作り、自分のプロセスと会話 ID を登録する。Claude は `CLAUDE_PID` と `CLAUDE_CODE_SESSION_ID`、Codex はペインの前面プロセスと `CODEX_THREAD_ID` を使う
- `--name`（#671・`create --root` だけ）… 統括の名前（`supervisor_name`）を lease に付ける。名前を確かめてから作るまでを全 lease に共通のロック（`.names.lock`）で囲み、同じワークスペースの開いた統括と名前が重なるか、`.oe/supervisors/<名前>/` がもうあれば作らずに exit 11 で止まる。自分の lease がもうあって名前が違えば付け替えずに exit 11。名前の形は `lib/supervisor-dir.sh`（英小文字で始まり英小文字・数字・`-` の24文字まで・`cockpit` と `i<数字>` は断る）。**#727 から**、`--name` の無い統括の lease も同じロックの中で作り、名前が要るワークスペース（`oe-register` の節）では作らずに exit 11 で止まる。名前が違って止まるときは、`oe-register rename` の実行のしかたを出す
- `bind` … 本人が自分の Bash から実行する。いまの generation の binding を自分のものに更新し（前の binding が生きていないと確かめられたときか、もう自分のときだけ）、session_id を登録する。統括の lease を会話の記録の lease_id で名乗るときは `--owner-confirmed` を求める
- Codex は同じ generation に最初に登録した会話を復帰と親への報告に使う。別の会話で作業を始める場合は、新しい委譲を使う。圧縮された rollout しかない場合は、会話の照合に `zstd` が必要になる。
- `whoami` … `OE_LEASE_ID`・`OE_GENERATION` か、自分の会話 ID で自分の lease を出す
- `resolve` … いまの generation の binding と照らしたペインを出す（照らせなければ出さない）
- `close` … lease を閉じる。統括の lease に付け替えの記録があれば（#727）、付け替えが走っているか途中で止まっているあいだは閉じずに exit 13 で止まる。段が `closed` なら、閉じたあとで記録を消す
- `finish`（#821）… 作業を終えた子を、親が閉じる。次の条件をすべて機械で検証し、通ったときだけ子のペインと lease を閉じる。1つでも外れるか検証できなければ、何も変えずに exit 10 で止まる。検証を飛ばす指定は無い。`--check` は検証の結果だけを出す
  - `caller`: 実行した人の lease が開いていて退任しておらず、その generation のプロセスから実際に実行されていて、対象がその子孫の委譲の lease である
  - `grandchildren`: 開いた孫が無い
  - `issue`: ラベルの先頭の `#N` の issue が閉じている（lease の workspace のリポジトリで引く）
  - `open_pr`: ブランチ名に番号 N を持つか、issue N（URL で比べる）を閉じる、開いた PR が無い
  - `worktree`: ブランチ名かディレクトリ名に番号 N を持つ worktree（lease の workspace が worktree ならそれも）に、commit していない変更（submodule の中も見る）も、途中の rebase も、いまのリモートのブランチにもマージ済みの PR にも入っていない commit も無い。リモートのブランチは `git ls-remote` で聞き、手元の追跡 ref は使わない。ペインを閉じる直前と、プロセスが終わったあとに、検証したときから変わっていないかを照らし直す
  - `process`: 子のプロセスが終わっているか、いまの tmux server のペインの前面にいると確かめられる
  - 条件は `lib/lease-finish.sh` の関数で、足すときは関数を1つ書いて `_OE_LF_CHECKS` に並べる。終わったかを見るのは issue・PR・worktree に現れた作業だけで、会話の中だけの約束は分からない。ラベルの先頭が `#N` でない子は検証できない
  - 閉じる途中で失敗すると、lease を開いたまま exit 1 で止まる。もう一度実行すると検証からやり直す。`close` は条件を検証しないので、子の片付けには `finish` を使う
- `gc` … 閉じた lease と古い heartbeat の sidecar を消す（`.hb.*` は触らない・既定 30 日）
- `adopt` … 一度だけの取り込み。いまの tmux server の registry の記録ごとに lease を作り、registry の親子から親を書く。2回走らせても増えない
- exit: 0 成功 / 1 対象が無い / 2 呼び方の誤り・前提の不足 / 3 epoch が合わない / 4 ロックが取れない / 5 更新を断った・本人を確かめられない / 6 エージェントか会話を確かめられない / 7 閉じている・退任している / 8 session_id がほかの lease にある / 9 binding が無い / 10 確かめが要る（workspace・起動時の lease または generation の不一致、owner の確認、`finish` の条件が通らない） / 11 統括の名前が使えない（重なる・予約されている・自分の lease の名前と違う・名前が要るワークスペースで名前が無い） / 13 統括の名前の付け替えが走っているか、途中で止まっている（`close`）
- **退任の申告**（`retire_declaration`・#710）は、統括が交代のために席を空けるとき、いまの generation に書く記録である（書いた時刻・期限・binding の pid と開始時刻・引き継ぎ文書の絶対パス）。書くのは `oe handoff prepare` で、書けるのは binding 本人だけである。`oe handoff take` はこれを確かめてから generation を進め、lib の `oe_lease_advance` の planned は、有効な退任の申告が無いか文書が違えば 12 を返して何も書かない。退任した generation の退任の申告は記録に残る
- **引き継いだ申告の節の指紋**（`inherited_claim_sha256`・任意・#495）は、その generation が初めて `oe handoff prepare` を実行したときの、引き継ぎ文書の自己申告の節の sha256 で、binding 本人が1つの generation に1度だけ書く。`oe handoff retire` は前の generation の指紋といまの節を比べ、同じなら閉じない（指紋が無いか空なら比べない）。指紋を計算できない（`shasum` も `sha256sum` も無い）か控えられないときは、`prepare` は退任の申告を書かずに exit 1 で止まる。直してもう一度実行すれば、もう一度初めの `prepare` として控える。だから、指紋の無い退任の申告は、この仕組みの無いバージョンで書いたものだけである。空の指紋は、その退任の申告を消したときに残る印で、次の `prepare` が前任の書いた申告を引き継いだものとして控えるのを防ぐ
- 記録の検証は `scripts/validate-lease.sh`（`schemas/oe-lease.schema.json`）

関連 lib: `lease.sh`（記録の読み書き）・`target-resolve.sh`（送る・飛ぶ・選ぶの宛先を lease から引いて本人を確かめる）・`tmux-pane-identity.sh`・`heartbeat-resolve.sh`

## oe-recover — 応答しない統括の復帰（#355）

統括のセッションが落ちたりペインが消えたりしたあと、同じ会話を `claude --resume` で開き直した統括が1回実行する verb である。前任が応答できる計画的な交代は `oe-handoff` の担当で、この verb は前任が応答しない場合だけを扱う。設計の正本は [`../docs/plans/2026-11-08-plan-355-supervisor-recovery.md`](../docs/plans/2026-11-08-plan-355-supervisor-recovery.md)。

```bash
oe-recover hint [-w <workspace>] [--all]                                   # resume の前に、普通のシェルから（読むだけ）
oe-recover [-w <workspace>] [--board <path>] [--lease <lease_id> [--owner-confirmed]]   # resume した統括が自分の Bash から
oe-recover reopen <lease_id>                                               # 戻った統括が、落ちた子を1つずつ開き直す（#820）
```

復帰の手順（人が実行するのは 1〜3）:

1. owner が「統括が応答しない」に気づく（`oe-vitals` の death の知らせ・`oe-tree --lease` の `gone` など）。
2. owner が普通のシェルで `oe-recover hint -w <workspace>` を実行する。`oe-*` は PATH に無いことがあるので、そのときは配られている `oe-tree` の実体のディレクトリの隣から呼ぶ（`"$(dirname "$(readlink ~/bin/oe-tree)")/oe-recover" hint -w <workspace>`・`doc-flow-guardrail` の「verb 解決規約」節）。binding のプロセスが生きていない統括の lease について、`cd <workspace> && OE_LEASE_ID=<lease_id> OE_GENERATION=<N> claude --resume <session_id>` の1行が出る。tmux ごと再起動したときは `--all` を付け、子の resume のコマンドも出す。統括の会話にセッション名（`cockpit <リポジトリ名> gen<代>`・#576）が付いていれば、`claude -r '<名前>'` で入る1行も出る。hint を実行せずに一覧から探すなら、`claude -r cockpit` を実行し、一覧に移って（↓）Ctrl+A ですべてのセッションを出す。
3. owner が新しいペイン（落ち方によっては元のペイン）でその1行を実行し、resume した会話に「復帰して」と頼む。
4. 統括が `oe-recover --board <board のパス>` を実行する。済んだら、出た一覧（送れなかった送信の履歴・報告のファイル・古い子）を読み、判断ボードと引き継ぎの文書を読み直して作業に戻る。
5. 子も落ちていれば、統括が子ごとに `oe-recover reopen <子の lease_id>` を実行する。4 の出力の「次にやること」に、子ごとの1行が出る。人の操作は、会話を1つに決められずに止まったときだけ要る。Codex の子は、owner が 2〜4 を繰り返す（子では `--board` は要らない・#655）。

`reopen` がすること（#820）:

- 統括のペインを分割し、子の会話を `claude --resume` で開き直す。最初の指示として「`oe recover` を実行してください」を渡すので、子は自分で復帰する。lease の記録は書かない。binding と会話の ID を書くのは、戻った子の `oe-recover` である。
- 子が自分の binding と会話の ID を書くまで待つ（既定 90 秒）。新しいプロセスが binding に入り、同じ会話の ID が登録されたら exit 0 で終わる。子に残った工程（落ちた孫の開き直しなど）は、子の画面に出る。
- 間に合わなければ exit 1 で終わる。もう一度実行すると続きから確かめるだけで、開いているペインは増えない。開いたペインが閉じたとき・違う会話が登録されたとき・待つあいだに lease が閉じたときも exit 1 で、それぞれの次の手順を出す。
- 会話の ID が lease に無い子（`oe-delegate` で起こした Claude Code の子は、復帰するまで登録されない）は、拍動の記録（`~/.claude/state/oe-heartbeat/<会話の ID>.json`）から引く。lease の ID と generation が合う記録がちょうど1つで、会話の記録（transcript）も残っているときだけ使う。引いた ID は候補であって、登録の根拠にはしない（decision #577）。`hint --all` も同じ引き方で1行を出す。
- 次のときは何も変えずに exit 10 で止まり、理由と次にやることを出す。実行したのがその子を直接起こした統括ではない・lease が閉じている・Claude Code の子ではない・前のプロセスが生きているか確かめられない・会話を1つに決められない・会話の記録が消えている（既定で30日）・子の作業ディレクトリが無い・その会話がこの tmux サーバの外で動いている・ペインを作れない。
- 前のプロセスが生きていれば、開き直さずに exit 0 で終わる。ただし、同じ子の拍動の記録に、登録された会話と違う会話もあれば、同じ会話で戻ったとは言えないので exit 1 にする。
- その会話がもう開いていれば（起動の引数か、拍動の記録のペインで見つける）、新しいペインを作らずに、その会話の復帰を待つ。`hint --all` も、開いている子には1行を出さない。人が一覧から開いて、最初の拍動が書かれるまでの数秒だけは見つけられない。
- `--resume` はモデルと権限のモードを戻すが、`--add-dir` は戻さない。子の作業ディレクトリが統括と違うときは、統括の `.oe/` を `--add-dir` で渡す。`bypassPermissions` で起こした子は、許可の確認が出るモードで戻る。

verb がすること:

- 同じ会話の復帰では generation を進めず、いまの generation の binding を自分のものに更新する。更新する前の binding は lease の記録の `rebinds` に残る。更新するのは、前の binding のプロセスが生きていないと確かめられたときだけである。
- 更新のあと、board の現統括の表示（註は「前のペイン `%N` は応答なし・復帰で書き換え」）と registry（自分と、lease の記録で自分を親に持つ子）を、lease の記録といまの観測から作り直す。子の lease の記録は書き換えない（`OE_LEASE_ID` を持つ子は親の lease へ送るので、統括が同じ lease に戻れば届く）。
- 自分の lease あての `delivery_held`（子が `oe-send --to-parent` で送れなかった送信）を「要照合の履歴」として出す。未回収の報告の一覧ではない。行の理由（`held_reason`）は、`no_lease_record`（親の lease の記録が無い）・`no_heartbeat`（いまの generation の拍動の候補が無い）・`ambiguous_heartbeat`（いちばん新しい候補が同じ時刻で別のペインに分かれた）・`not_self`・`no_binding`・`closed`・`target_changed`（親の画面が空くのを待つあいだに、親の lease の持ち主が替わった）・`screen_dialog`（親の画面で選択の問いか許可の確認が開いたままだった）・`screen_draft`（親の入力欄に書きかけが残ったままだった）・`unknown` のどれかで、#639 の前の行には、はじめの3つをまとめた `unresolved` が残る。
- 最後に `supervisor_recovery` の event を1行書く。`complete: false` の行は「復帰の変換が終わっていない」である。
- 止まったとき（前の claude が生きている・lease が決まらない・退任している など）は、「いまの状況」「書いたもの・書かなかったもの」「次にやること」の3つを出す。前の claude が生きているときは閉じない。どのペインのフォアグラウンドにいるかを確かめられたときだけ `tmux kill-pane -t %N` を案内し、閉じるのは owner である。
- 統括の名前の付け替え（#727）: 付け替えが走っていれば、何も書かずに止まる。途中で止まっていれば、binding だけを更新し（同じ会話で付け替えをもう一度実行できるように）、board と registry は書かずに止まる。`--board` の席の宣言の置き場が付け替えで閉じていれば、席の宣言を書き換えずに新しい席の宣言のパスを出す（そのパスを `--board` に渡してもう一度実行する）。名前が要るワークスペースの名前の無い統括には、名前を付ける案内を診断として出す（済んでいない工程には入れない）。
- exit: 0 復帰が済んだ / 1 止まった・済んでいない工程が残った / 2 呼び方の誤り・前提の不足 / 10 `reopen` の条件に合わず、何も変えていない。何度実行しても同じ結果になるので、止まったら直してからもう一度実行する。

関連 lib: `lease.sh`（`oe_lease_claim` と `rebinds`）・`heartbeat-resolve.sh`（`oe_hb_session_for_lease`）・`lease-finish.sh`（`reopen` を実行した人の確認）・`seat.sh`（`oe_seat_rewrite` の註の種類 `recover`）・`delegate-registry.sh`（`oe_reg_record`）・`event-bus.sh`（`supervisor_recovery`・`delivery_held`）

## oe-select — 宛先をインタラクティブに選んで送信

`oe-list` と同一ソースの候補から fzf（無ければ番号 read）で 1 件選び、pane id を抽出して `oe-send` へ渡す。既定で自ペインを候補から除外する。選んだ時点で、そのペインのフォアグラウンドのプロセスが lease の binding なら lease_id で `oe-send` に渡し、`oe-send` が送る直前に本人を確かめ直す（#577 PR-3）。lease の無いペインは pane id で渡す。

```bash
oe-select [--print|-p] [--no-enter] [--include-self] [--kickoff <path>] [--] [ad-hoc...]
```

- `--print`, `-p` … 選んだ pane id を stdout に出して終了（送信しない）。`message` / `--no-enter` / `--kickoff` とは併用不可。例: `target="$(oe-select -p)" && oe-send "$target" "..."`
- `--include-self` … 自ペイン（`$TMUX_PANE`）も候補に含める（既定は除外）
- `--no-enter` / `--kickoff <path>` … `oe-send` へ素通し
- `ad-hoc...` … 送信メッセージ（無ければ端末から 1 行 read）。`--kickoff` 指定時は省略可
- 選択キャンセル（ESC / Ctrl-C / 空入力）は exit 130（送信も出力もしない）

関連 lib: `delegate-registry.sh`（送信は `oe-send` 経由）

## oe-jump — 通知/ラベルから対象 tmux ペインへ focus（#179）

`wez notify` の通知から、入力待ちの子ペインへ**ワンアクションで focus（activate）**する導線。**tmux substrate 専用**（#188: engine=wez 整数 / delegate=tmux `%N` の identity 分裂に対応）。`oe_reg_resolve` は常に tmux `%N` を返すので focus も tmux 経路（`select-pane` 系）に固定し、tmux 子へ `wez pane activate` を投げる誤ターゲットを構造的に排除する。wez（engine）ペインの focus は既存の `wez pane activate <id>` を使う（oe-jump の責務外）。

```bash
oe-jump [--print|-p] [--] [<target>]   # focus（target 省略時は直近 --record を replay）
oe-jump --record [--] <target>         # target を記録するだけ（通知連携・focus しない）
```

- `<target>` … tmux ペイン/ラベルを指す単一トークン:
  - `%N` … tmux ペイン（素通し）→ `tmux switch-client`/`select-window`/`select-pane`（ID 系 target）
  - `#N` / 任意名 … ラベル（lease の記録から引いて本人を確かめる。引けなければ `oe_reg_resolve` で tmux `%N` に解決。候補は `oe-list`・#577 PR-3）
  - lease_id … lease の記録から引いて本人を確かめる
  - 裸の整数（例 `5`）や `wez:N` は wez（engine）ペイン指しとみなして**拒否**し、`%N`(tmux) か `wez pane activate N`(wez) を案内する（silent な誤 focus を出さない）
- `--record <target>` … target を state（`~/.claude/state/oe-jump/last-target`・最後の1件・上書き）に記録。**通知連携規約（scope item 1）**の実装: 通知を撃つ側が記録し、人間は `oe-jump`（無引数）で直近の target へ飛ぶ＝真の 1 アクション。記録は token の**形だけ検証**し解決はしない（記録時に tmux/生存ペインを要求しない・解決は jump 時）。記録した token をそのまま解決するので「トースト表示文字列」と「解決契約」がズレない。
- `--print`, `-p` … 解決した tmux pane id（`%N`）を stdout に出して終了（focus しない・dry-run/検査用）
- exit: 0 成功 / 1 未解決・曖昧・ペイン無し・focus 失敗・replay 対象なし / 2 usage・環境エラー（tmux 不在）/ 5 lease から引いた宛先の本人を確かめられない（飛ばない）
- 通知発火そのもの（誰が・いつ撃つか）は #179 スコープ外（状態検出による自動発火 = #P2/agent-deck）。`wez notify` は前提・不改変。WezTerm のトーストはクリックで url を開くのみ＝コマンド直接起動は不可のため、focus は本コマンド経由（issue の「コマンド経由フォールバック」）。
- 既知制約: spawn-registry の任意名ラベルは spawn した親ペインからのみ解決可（`oe_reg_resolve` の parent スコープ）。pane-issue ラベル（`#N`）と `%N` 直接トークンはスコープ非依存。

設計の正本: [`../docs/discussions/2026-06-21-discussion-179-notify-pane-jump.md`](../docs/discussions/2026-06-21-discussion-179-notify-pane-jump.md)。関連 lib: `delegate-registry.sh`（`oe_reg_resolve`）/ 関連: [`../docs/decisions/2026-06-19-decision-188-identity-unification.md`](../docs/decisions/2026-06-19-decision-188-identity-unification.md)。

## oe-view — 生成 doc のクリッカブル md ビューア（#210）

パス（plan/kickoff/episode 等）から Finder/手動ペイン操作なしで即ビューするコマンド。**md（`*.md`・拡張子/大小無視）→ viewer ペインを解決して `glow` で描画 / 非 md → `open -- <path>`**。クリック層（WezTerm の `hyperlink_rules` + `open-uri`・dotfiles 別 PR）に**非依存で単体動作**する（`--here`/手動で即有用）。

配置（DJ-1）の根拠は **cockpit UX glue**（`wez pane` + `open` + 種別ディスパッチ）であり、`wez` は下層プリミティブのまま使う（ADR-001/004 の wez=下層方針を守る・上方依存を作らない）。viewer 解決ロジックは [`../lib/oe-viewer.sh`](../lib/oe-viewer.sh) に切り出す。

```bash
oe-view [--here] [--from-link] [--json] [--] <path>   # 既定: md→glow viewer / 非md→open
oe-view --help
```

- `<path>` … 表示対象のファイル（必須）。実体存在 + 通常ファイルを常に確認する。
- `--here` … 分割せず現ペインのページャで表示（md は `glow -p`、無ければ `bat`）。**degrade 本線**（tmux 非 wez / Cursor 統合ターミナル / dotfiles 未反映時）。
- `--from-link` … クリック経由フラグ。**allowlist 強制・非 md 拒否（md のみ）**を有効化（直叩きより厳格）。クリック経由で任意アプリ/スクリプト起動（非 md `open`）を許さない。
- `--json` … 結果を JSON で出力: `{status, kind:"md"|"other", action:"glow"|"open", pane_id?}`。
- viewer ペイン（DJ-4・argv-spawn replace モデル・§11） … **ペインのプログラムとして `glow` を直接起動**する（`wez pane split … -- glow -p -- <path>`・シェル/tmux 非経由）。実機検証で旧「split したシェルへ glow をタイプ送信」モデルが破綻（新規 wez ペインのシェル rc が tmux 自動アタッチしタイプ送信が実行されず描画されない）したため確定した方式。再利用は **replace**: 記録（`~/.claude/state/oe-view/viewer-pane-id`・`OE_VIEW_STATE_DIR` で隔離可）の viewer が同じ GUI のプロセスにあると確かめられたときだけ **kill → 新 glow ペインを spawn → 記録の更新** / 確かめられない・無いときは**閉じずに spawn + 記録の更新**（確かめ方は下の「前の viewer を閉じる条件（#509）」・glow `-p` はページャ＝シェルでないため send 再利用不可）。spawn 後は `wez pane activate <source>` で**作業ペインへ focus を戻す**（#111）。
- 前の viewer を閉じる条件（#509） … WezTerm のペイン番号は GUI のプロセスの中で 0 から増やすだけで使い回されず、起動し直すと 0 から振り直される。そこで記録は `pane_id`・`socket`（viewer を開いた GUI のソケットの実体のパス）・`mux_started`（その GUI のプロセスの開始時刻）の `key=value` の3行にし、**同じ GUI のプロセスに同じソケットで問い合わせられると確かめられたときだけ閉じる**。照らすのは、今回の接続先（`wez discover` を1回だけ呼んで決める）と記録のソケットが同じこと、ソケットの名前 `gui-sock-<番号>` のプロセスの開始時刻（`LC_ALL=C ps -o lstart=`）が記録と同じこと、その番号のペインがあること、それが呼び出し元のペインではないことである。1回の実行の中の `wez pane` の呼び出しは、すべてそのソケットに `--socket` で固定する。確かめられないとき（WezTerm を起動し直した・別の GUI から呼んだ・記録が古い形・開始時刻が取れない）は**閉じずに新しい viewer を開く**ので、前の viewer が残ることがある。#509 より前の形（番号だけ）の記録は照らせないので、形を変えたあとの最初の1回は前の viewer が残る。設計の正本: [`../docs/plans/2026-11-18-plan-509-oe-view-viewer-identity.md`](../docs/plans/2026-11-18-plan-509-oe-view-viewer-identity.md)。
- セキュリティ（§5・P0） … (1) **シェル注入面の構造的解消**: viewer 起動は `wez pane send`（受信シェルへタイプ→再トークナイズ）を廃し、path を `wez pane split … -- glow -p -- <path>` の **argv 要素**として渡す（シェルを一切経由しない）。再トークナイズが起きないため `printf %q` 不要・注入面が消滅（実在ファイル名 `a$(whoami).md` でも安全）。`glow -p` と `<path>` の間に `--` を置きパスがオプション解釈されないようにする。(2) **allowlist**: `--from-link` 時に `realpath` 正規化後 `OE_VIEW_ROOTS` 配下 prefix を判定（`..`/symlink トラバーサル対策）。(3) **入力サニタイズ**: 改行・CR・制御文字を含むパスを拒否。
- exit: `0` 成功 / `1` 対象不在・allowlist 外・サニタイズ違反・`--from-link` で非 md・glow/open 失敗 / `2` usage・**環境エラー（wez 不在・glow 不在を含む。依存不足は独立コードにせず `2` に統一し導入案内を出す）**。

3 段の degrade（環境に応じた表示経路）:

| 環境 | 表示経路 | 備考 |
|------|----------|------|
| WezTerm + `wez` + `glow`（dotfiles 反映済） | クリック or `oe-view <md>` → viewer ペインのプログラムとして `glow` を argv-spawn（replace モデル・focus は作業ペイン維持） | 本線。クリック層は dotfiles 別 PR |
| tmux 非 wez / Cursor 統合ターミナル / dotfiles 未反映 | `oe-view --here <md>` → 現ペイン `glow -p` | 手動・分割しない degrade 本線 |
| `glow` 未導入 | `oe-view --here <md>` → 現ペイン `bat` | bat フォールバック。両方不在は exit 2 + 導入案内 |

設計の正本: [`../docs/plans/2026-06-21-plan-210-oe-view-clickable-md.md`](../docs/plans/2026-06-21-plan-210-oe-view-clickable-md.md)。関連 lib: [`../lib/oe-viewer.sh`](../lib/oe-viewer.sh)（viewer 解決・argv-spawn replace）/ 下層: [`../../wezterm-ai-mode/lib/pane.sh`](../../wezterm-ai-mode/lib/pane.sh)（`wez pane split`（trailing `-- PROG` パススルー）`/kill/activate`・`_wez_pane_exists`）。クリック層（`wezterm.lua` の `hyperlink_rules` + `open-uri`）は dotfiles 側の別 PR（hub は手順 doc のみ・lua 本体は置かない）。

## oe-report — 親へ申し送り（legacy）

親ペインへ申し送り / レビュー依頼を送る。**legacy**: 戻しは `oe-send --to-parent` に一本化が方針（#577 の D19。verb を消すのは #603）。親ペインは環境変数 `PARENT_TMUX_PANE` だけから引き、無ければ exit 1 で止まる（`/tmp/oe-parent-<自 pane>` のファイルへのフォールバックは #577 PR-6 で外した）。

```bash
oe-report [--review] <message>
```

送信は `oe_send_line`（`delegate-send.sh`）経由（#206A で生 `send-keys` から載せ替え・#142 の部分前倒し）。1 行保証・死ペイン検知・相手の画面が空くのを待つこと（空かなければ 7）・copy-mode 解除・finalize・`message_sent` emit が `oe-send` と同じに揃う — 載せ替え前はこの経路の報告が活動ログに載らず、inbox / 受領印（`report_received`）ループの盲点だった。

関連 lib: `delegate-send.sh`

---

## oe-ack — 自分宛て報告への受領印（#206A）

自分（`$TMUX_PANE`）宛てに届いた報告（`message_sent`）へ**受領印**（`report_received`）を付ける actor verb。viewer（`oe-activity`）は read-only 規律で emit できないため、「読んだ」の印は**受領した側のアクター**（AI が report 処理時 / 人間が inbox 確認時に `!` 経由）が明示的に付ける。

```bash
oe-ack <target>     # 相手（%N / ラベル。oe-send と同じ union 解決）からの自分宛て報告に受領印
oe-ack --all        # 自分宛て未受領のある相手すべてに per-relation で受領印
```

- **意味論（frontier snapshot）**: emit する `report_received` に `covers_count`（相手→自分宛て message の累計数）と `covers_last_ts`（カバーする最終 message の ts）、`covers_since_ts`（数え始めた時刻 ＝ いまの tmux サーバの起動時刻・引けなければ書かない・#485）を焼き込む自己完結レコード。viewer は `K = min(covers_count, |ts ≤ covers_last_ts|)` の先頭 K 件を received と投影（複数 ack は max・減らない・同秒割込みは count cap で除外）
- **層分離**: ログ read・covers 計算・echo は本 verb（`oe-activity` と同じ read クラス）。`lib/event-bus.sh` の `oe_event_report_received` は引数のみの純 emit（emit primitive はログを読まない規約を維持）
- **数えるのは、いまの tmux サーバの時代だけ（#485）**: ペイン番号はサーバを起動し直すと `%0` から振り直されるので、番号だけで照らすと、前のサーバの同じ番号のペイン（別の相手）が送った報告まで受領済みにする。いまのサーバの起動時刻（`tmux display-message -p '#{start_time}'`）より前の記録は数えない（`--all` も同じ）。数えなかった件数は、受領印を付けるものが無いときに stderr へ1行で知らせる。起動時刻が引けないときは、すべてをいまの時代として数える（いままでどおり）。分け方は `lib/tmux-era.sh` にあり、`oe-activity`・`oe-undelivered` と共有する
- 未受領分が無ければ **no-op**（emit しない・exit 0）。emit 後は stderr に `acked N 件（累計 M）/ 最終: <ts> <preview>` を echo — **ack 直前に割り込んだ新着**が frontier に入るレース残余は防止せず、この echo で acker が即検証できる形で開示する
- 誤 ack の訂正手段は増分Aには無い（訂正 event は vocab additive で将来可能・影響は表示限定）。`oe-*` を通らない生 `send-keys` の報告は emit が無いため観測不能（既知の限界）
- ガード: `$TMUX_PANE` 必須（受領印は受領者ペインから）・自分自身への ack は拒否・jq 必須

関連: `lib/event-bus.sh`（純 emit）/ `schemas/oe-events.schema.json`（`covers_*` は `report_received` のみ必須）/ 表示は `oe-activity --inbox`（PENDING 列）・`--timeline`（ack 行）。

---

## oe-status — cockpit 観測UI（read-only 俯瞰 + 監査ログ閲覧）(#177)

2 つの identity 空間（#188: engine=wez 整数 / delegate=tmux `%N`）を **join せず read 時に投影**する単一コマンド・typed sections の観測ツール。`oe-status` 1 回で 2 区画を出す:

- `=== ENGINE (wez · state/audit) ===`: engine session を **audit-terminal reducer** 由来の STATE 付きで一覧。STATE は `audit/{sid}.jsonl` の終端シグナルを **severity-max** で reduce する（末尾行ではない。`cleanup`/`verification_*` は除外）。**CB timeout は audit のみ・KVS 未書込のため audit から導く**（KVS だけだと取りこぼす）。state file があれば outputs/blockers を補足。
- `=== DELEGATE (tmux · liveness) ===`: `oe_reg_list` の生存ペインを **liveness のみ**で一覧（state/audit を持たない＝timeline:none）。tmux 不在時は degrade（engine 区画は出す）。

```bash
oe-status                       # 俯瞰（typed sections・既定・プレーン）
oe-status <session_id>          # 1 セッションの監査ログを時系列表示（start→end）
oe-status -i | --interactive    # fzf で行を選び preview（ENGINE=timeline / DELEGATE=meta）
oe-status -h | --help
```

- STATE 導出（precedence・severity-max worst 勝ち）: `circuit_breaker_triggered` reason=`timeout`/`verification_timeout`→`timeout`（verification_timeout は session 終端に寄与せず注記のみ） / reason=`max_turns`/`max_panes`→`blocked`（DI-4。`limit_type` フォールバックあり） / `session_end.state` / `interrupt`→`interrupted` / 終端無し+`session_start`→`running?` / それ以外→`?`。multi-pane でも blocked/timeout が success に隠れない。
- **read-only / 非検出**: 触れるのは (1) state/audit ファイル (2) tmux/wez ペイン存在（mux query）のみ。**ペイン出力は読まない**（polling 常駐・capture マーカー走査＝検出をしない）。preview は ENGINE=audit timeline 表示 / DELEGATE=registry メタのみ。
- DJ-4: `oe-refute.jsonl` / `oe-review.jsonl`（別スキーマ）は ULID 不一致で session 行に出ない（v1 対象外）。
- データ源は `OE_DATA_DIR`（または `OE_AUDIT_DIR` / `OE_STATE_DIR`）で上書き可。

設計の正本: [`../docs/discussions/2026-06-19-discussion-cockpit-observation-ui.md`](../docs/discussions/2026-06-19-discussion-cockpit-observation-ui.md) §8 / [`../docs/decisions/2026-06-19-decision-188-identity-unification.md`](../docs/decisions/2026-06-19-decision-188-identity-unification.md)。関連 lib: `delegate-registry.sh`（`oe_reg_list`）。

## oe-ident — ペインの識別子を read 時に投影（#202）

`pane-border-format` の `#()` から呼ばれ、指定ペインの**オーケストレーション識別子**を 1 行で返す read-only 表示用ヘルパ。`@oe_id` のような stored 状態を作らず、既存ソース（pane-issue / spawn-registry）を**読み取り時に投影**する（#188 の read 時相関・永続マップ不採用に整合・新規 write path 無し）。`oe_reg_list` / `oe_reg_resolve` の宛先解決契約には一切触れない。

```bash
oe-ident <pane_id> [server_pid]
```

- `<pane_id>` … 対象ペイン `%N`。不正/欠落でも **空出力・exit 0**（border を壊さない）
- `[server_pid]` … state キーの名前空間（tmux server pid）。省略時は `$TMUX` から導出。`#()` で TMUX env 不在に備え `#{pid}` を明示渡しできる
- 出力 `<role> <label>`: `role`=`parent`（子を spawn した）/`child`（自身が被 spawn）は spawn 関係がある時のみ前置。`label`=pane-issue の `#N slug` 優先 → spawn registry の label。識別情報の無いペインは **空行**（honest）
- 例: `parent #202 pane-identity` / `child #179` / `#204 toolkit`（spawn 関係なし） / （空）

**表示の有効化は dotfiles 側で opt-in**（hub は強制しない・責務境界）。推奨スニペット（`~/.tmux.conf` 等）:

```tmux
set -g pane-border-status top
set -g pane-border-format '#[align=left] #(/path/to/repo/projects/orchestration-engine/bin/oe-ident #{pane_id} #{pid}) '
```

- `#()` は tmux が**非同期実行しキャッシュ**（初回空・以降 `status-interval` 毎に更新）＝表示用途で問題なし。コマンドは小ファイル読みのみで高速。
- pane_title（Claude セッション名が書く所）は**無傷**＝二重 writer の奪い合いが起きない。

関連 lib: `delegate-registry.sh`（`_oe_reg_key` / pane-issue・spawn-registry の読取を共有）。設計経緯: [`../docs/discussions/2026-06-21-discussion-202-pane-identity.md`](../docs/discussions/2026-06-21-discussion-202-pane-identity.md)。

---

## oe-activity — 親子活動ログの read 時投影ビュー（#206 増分1+2+A）

`lib/event-bus.sh` が best-effort 追記する永続 append-only 活動ログ（`oe-events.jsonl`）を **read 時に投影**する read-only ビュー。各イベントは `from`/`to` の `{pane,role,label}` を emit 時に焼き込む自己完結レコードで、`session_id` を主キーにせず registry の生存にも依存しない（GC 後・子が消えた後も残る＝departed children も可視）。新規 write path は持たない（#188 read 時相関の思想に整合。受領印の emit は `oe-ack`）。

```bash
oe-activity            # 俯瞰: 親子関係ごとに 往復 / 配送 / 直近 preview / 子(送信元)生存
oe-activity --inbox    # report inbox: 自分(=$TMUX_PANE)宛の報告を送信元(子)ごとに（PENDING=未受領数）
oe-activity --timeline # 時系列: 関係内の各送信を turn 順に 1 行ずつ（kick も出る・受領印 ack 行を interleave）
oe-activity --inbox --all-eras  # 前の tmux サーバの時代の記録も出す（俯瞰・--timeline にも足せる）
```

- 出す情報は 5 つだけ（**lifecycle-end / stall は推論しない** ＝ DJ-188-2 尊重）:
  - `TRIPS` … 関係内の `message_sent` 数（往復回数）
  - `DELIVERY` … 直近 message に**取り込み印**（`prompt_received`・#299）が在るか（#302）。値は3つである。`取り込み印あり` は、送信の nonce と一致する印を宛先ペイン自身が出している。`取り込み印なし` は、nonce は在るがその印がまだ無い（**未着とは限らない**）。`判定不可` は、nonce の無い送信で判定できない（**未着ではない**）。表の後ろに、この読み方を1行添える。取り込み印は「会話に着いた」の層で、`PENDING` と ack 行が数える受領印（`report_received`・「読んだ」の層）とは別である。窓や遅延まで含めて送信1件ごとに見るなら `oe-confirm`（#336）を使う
  - **【#302】`delivery_signal` は判定にも表示にも使わない。** 実測でこの値は配送失敗と**逆**を指していた（最も厳しい突合で `suspected_miss` 側 244/250=97.6% が到達確認・`none` 側 162/217=74.7%・#299）。#336 以降の記録では常に `none` で、情報を持たない。#302 より前は、この列に `delivery_signal` をそのまま出し、`suspected_miss` の件数を `(×N)` で添えていた。過去の値は、当時の判定の根拠が残っていないので訂正できない。nonce の無い送信は、値が何であっても `判定不可` と出す
  - `PREVIEW` … 直近 message 先頭 ~100 字
  - `LIVE` … 子(worker)ペインの mux 存在 query（`alive`|`gone`|`?`）。report の送信元＝子なので「報告者がまだ居るか」を honest に示す。ended/stalled の分類はしない（在る=alive / 無い=gone / tmux 不在=?）
  - `PENDING`（inbox・#206A） … 自分宛て message のうち**未受領**の数（0=すべて受領済み）。`report_received` の frontier snapshot（`covers_count`/`covers_last_ts`）から read 時導出: `K = min(covers_count, |ts ≤ covers_last_ts|)` の先頭 K 件が received・複数 ack は max K（単調・減らない）。受領は推論しない — actor が `oe-ack` で付けた印だけを数える
- モード: 既定の俯瞰と `--inbox` は **1 関係 = 1 行のサマリ**（直近 message + 往復数）。`--timeline`（#206 増分2）は **1 送信 = 1 行の時系列**で、関係内の各 `message_sent` を `TURN`（関係内の read 時導出位置）/ `TS` / `DIR`（`report`=子→親 / `kick`=親→子）/ `DELIVERY` / `RELATION` / `PREVIEW` で並べる（kick も含む・全体は古→新）。増分A で受領印（`report_received`）も `TURN="-"` / `DIR=ack` の 1 行として interleave する（preview に `covers=N ≤ frontier`）。turn はスキーマに焼かず read 時に `ts` 順で導出する。lifecycle-end / stall は推論しない点は俯瞰と同じ
- read-only / 非検出: 触れるのは `oe-events.jsonl` と tmux ペイン存在（mux query）のみ。ペイン出力は読まない（capture / polling しない）・書込なし
- degrade: `jq` 不在は件数のみ表示・`tmux` 不在は `LIVE=?`・ログ空は明示メッセージ（いずれも exit 0）
- **時代で分ける（#508）**: イベントは server pid を持たず、ペイン番号を関係のキーにする。番号は tmux サーバを起動し直すと振り直されるので（同じサーバの中では使い回されない）、いまのサーバの起動時刻より前の記録は別の時代として分け、**既定では出さない**。出していない件数があれば、最後に1行で知らせる。`--all-eras` を足すと、前の時代の記録も別の関係として出す。相手のペインはもう無いので `LIVE` は `gone`、受領印はもう付けられない（`oe-ack` はいまの時代だけを数える）ので `PENDING` は `-` にする。前の時代は、それより前のサーバを1つにまとめている。起動時刻が引けないときは、分けずに出す（いままでどおり）
- 既知の制約（増分1）: liveness は現サーバの `tmux list-panes -a` 突合で別サーバのペイン ID は `gone` と出る。tmux サーバを2つ同時に動かしているときの、同じ番号の混線は分けられない。壊れた JSONL 行は read 時に黙ってスキップ（degrade）
- 既知の残余（増分A・受領印）: ack 直前に割り込んだ新着が frontier に入り得る（`oe-ack` の echo で開示）・誤 ack の訂正 event は未実装（additive で将来）・log rotation 導入時は ack/frontier 整合の保存が制約（rotation 増分へ申し送り）

関連: `lib/event-bus.sh`（emit プリミティブ・`oe-delegate` が `child_spawned` / `oe_send_line` が `message_sent` / `oe-ack` が `report_received` を発火）、`schemas/oe-events.schema.json`（レコードスキーマ・audit-log とは別系統）。設計判断は #188 DJ-188-4 を delegate 現実（session_id 不在）へ精緻化したもの。

## oe-tree — spawn トポロジの read-only ツリー表示 + live 表示 + 対話ナビ（#221 / #223 / #227）

spawn registry（`~/.claude/state/oe-delegate/`）の現 tmux server 分を走査し、`parent_pane` 連鎖から森林を再構成して罫線ツリーで表示する。`oe-list` が flat な宛先候補（自分の直下の子に scoping）なのに対し、oe-tree は「何が何を立てたか」「どのペインが孫か」を**現 server 全域**で描く観測ビュー（`oe-status` / `oe-activity` と同クラス）。`--watch` で poll 再描画の live 表示（tmux popup からの常用を想定・#223）。`--pick` でトポロジからノードを選び、そのペインへジャンプ + 最大化する対話ナビ（#227）。

```bash
oe-tree                      # 現 server の spawn 森林を罫線ツリーで表示（一発スナップショット）
oe-tree --watch              # live 表示（2s poll 再描画・q / Esc / C-c で終了）
oe-tree --watch --interval 5 # 更新間隔を変更（秒・正整数）
oe-tree --pick               # 対話ナビ: ノードを fzf で選び jump + 最大化（fzf 非在時は番号選択）
oe-tree --lease              # lease の記録から統括 → 子の木を描く（#577 PR-5・下の「--lease」節）
oe-tree -h                   # ヘルプ
```

出力例（各ノード: `<座標 win.pane|-> <pane> <liveness> <label> [~workspace] [(you)]`）:

```text
1.1   %124   alive  demo-infra
└─ 1.2   %125   alive  #901-topo ~demo-infra.docs-#901_demo-a
3.1   %119   alive  #206 increment2-timeline
└─ 3.2   %120   alive  #223 live-topology-viewer ~ai-development-hub (you)
-     %83    gone   ?
├─ 1.3   %94    alive  #36 ~demo-infra.infra-#901_demo-b
└─ 1.4   %85    alive  #902 ~demo-org.902-demo
```

- **スナップショット意味論**: 本ビューは「現在の登記」であり歴史ではない。gone entry は次の `oe_reg_record` 時の GC まで表示される（read-only ではデータ源の性質を変えられない）。spawn の**歴史**フローは `oe-activity`（event log・`child_spawned`）の領分（レイヤ分離）
- **座標の併記（DJ-223-11 + hg-2）**: 人間の導線 = tmux 座標（`window.pane`）を先頭列に置き、`%N` は `oe-send` / `oe-jump` / `oe-list` との**突合キー**として併記維持する。`session:` は **live ペインが複数セッションにまたがる時だけ自動で前置**（単一セッション運用では省く — 適応表示）。座標は liveness と同じ 1 回の `tmux list-panes -a` コールの format 拡張で取る（追加コストなし）。gone / 取得不能は `-`（tmux 上に存在しない pane に座標は無い — honest）
- **並び順（hg-2）**: root・兄弟とも**画面配置順**（session→window→pane の昇順）。座標を持たないノード（gone / query 不能）は末尾に pane 番号昇順 — gone root は子が alive でも座標が無いため末尾に回る（スナップショット意味論の帰結・正直な制約）
- **root 合成**: root 親は registry に entry を持たない（`parent_pane` 参照としてのみ現れる）ため合成する。ラベルは pane-issue > `pane_title`（alive のみ）> `?`（honest — 無い物を捏造しない。`oe-ident` と同方針）。子のラベルは pane-issue(.name) > registry(.label)（`oe_reg_list` と同優先順位）
- **role 列は持たない**: ツリーは関係そのものを描くため parent/child は木の形が搬送する（`oe-ident` が role を前置するのは単一ペインの孤立表示だから）
- **read-only / 非検出**: 触れるのは registry / pane-issue の state ファイルと tmux のペイン存在・座標・pane_title（mux query）のみ。`oe_reg_gc` 等の write path は呼ばない（#177 / #188 の read-only 観測規律）
- **出力 sanitize**: label / workspace / 座標の制御文字（C0 全域 + DEL + C1 = U+0000-001F / 007F / 0080-009F）を codepoint レベルで空白へ置き換える。人間向け cockpit 表示のため ESC/CSI/OSC による偽行・画面消去・視覚偽装を遮断する（`oe_reg_list` の LF/CR 防御より広い — 表示ツールの脅威モデル）
- degrade / exit: liveness query 失敗は `?` で継続。`$TMUX` 不在は scoping も liveness も成立しない（部分価値を残す degrade が構造的に無い）ため stderr note + exit 2（`oe_reg_list` / `oe_reg_resolve` の rc=2 規約と一致。`--watch` 中は popup(-E) 即閉じ対策で TTY のときだけ 3s hold してから exit）。異 server の stale entry は非表示 + footer で件数開示。現 server の読めない/不正/重複 entry も無言で捨てず footer で skip 件数を開示（全滅時は `(no readable spawn entries ...)` — 「登記なし」と偽らない）。純粋 cycle（pane-id 再利用の理論ケース）は擬似 root で描画し `[cycle]` で打ち切り

### --watch（live 表示・#223）

tick ごとに自分自身（snapshot モード）を re-exec し、alt screen 上に `\e[H` + 本文 + `\e[J` で再描画する（全画面 clear のフリッカーなし・各フレームは一発実行と厳密に同一のコードパス）。終了は `q` / `Esc` / `C-c`。

- **read セットは snapshot と同一**: poll が反復するのは registry / pane-issue / ペイン存在・座標・pane_title の read だけで、「何を読むか」の線は動かさない（capture 走査・自動反応=検出には踏み込まない — `oe-status` DJ-1(c) が守った非検出境界との整合。将来の watch 系追加もこの線を参照点にする）
- **kill の反映**: alive→gone の遷移として数秒で映る。**ノードがツリーから消えるのは次 spawn の GC 時**（スナップショット意味論のまま — watch はデータ源の性質を変えない）
- **配置は非依存**: `--watch` はただの CLI なので popup / 常設ペイン / 専用 window のどこでも動く。推奨は floating popup（レイアウト面積を恒久消費しない）
- ループは逐次実行なので、登記が増えて 1 tick が interval を超えても遅延は累積しない（実効更新周期が伸びるだけ・バックログや暴走は構造的に起きない）。大規模時は `--interval` を伸ばす
- `(you)` マーカー: popup 内では `TMUX_PANE` が unset のため、watch 開始時に active pane（= popup を開いたペイン）を 1 回だけ解決して固定する。下記スニペットの `-e 'TMUX_PANE=#{pane_id}'` を使えば opener が正確に注入される（`run-shell` 経由のときだけ format が展開される点に注意 — `display-popup` 直書きでは展開されない）

**popup キーバインドは dotfiles 側で opt-in**（hub は強制しない・責務境界 = `oe-ident` #202 と同型）。推奨スニペット（`~/.tmux.conf` 等）:

```tmux
# oe topology live popup（例: prefix + T。キーは環境の空きに合わせる — tmux list-keys で衝突確認。
# 例の T は tmux 既定で未割当だが、picker 等の自前 bind と衝突しないキーを選ぶこと）
bind-key T run-shell "tmux display-popup -e 'TMUX_PANE=#{pane_id}' -E -x C -y C -w 70% -h 60% -T ' oe topology ' '/path/to/repo/projects/orchestration-engine/bin/oe-tree --watch'"
```

- `-x C -y C` は popup 枠を画面中央に置く明示指定（省略時も概ね中央 — 明示しておくと環境差の切り分けが楽）
- **中身はパネル中央に描画**（TTY 時のみ）: 描画ブロックの縦横を毎 tick 測り、パネル内の中央に置く（左上張り付きの是正 — hg-2）。パネルサイズは `stty size < /dev/tty` を一次にする（tmux popup 内では `tput cols` が実 pty を引けず 80×24 の fallback を返すため — 実測。stty は実サイズを返す）・失敗時のみ tput に fallback。幅は近似 wcwidth（ASCII / 罫線 = 1・その他 = 2）のため非 ASCII 記号混在ではやや左寄りになり得る。非 TTY（テスト・パイプ）は無加工・サイズ取得不能は pad 0 に degrade

- oe-tree は PATH 登録前提にしない（絶対パスで書く。PATH に通している環境は `oe-tree --watch` で可）。dotfiles にパスを書く運用コスト（リポジトリ移動で陳腐化）は #202 と同型の受容
- **toggle の意味論**: popup 表示中のキーは popup 内プログラムへ渡るため、tmux bind による「同キーで開閉」は構造的に不成立。開く=bind 1 キー / 閉じる=`q` or `Esc` 1 キーの 2 キー完結（hg-1 受入済み）。`display-popup -C` は別ペイン/スクリプトからの強制 close（rescue）。`-EE`（成功時のみ自動 close）は代替として存在するが、エラー保持は tool 側の 3s hold が配置非依存に同じ役割を果たすため既定にしない

### --pick（対話ナビ・#227）

トポロジ表示から**ノードを選んで、そのペインへジャンプ + 最大化**する（`prefix+g` の session picker をトポロジ表示にしたもの + 最大化）。`--watch` が「見る」なら `--pick` は「見て飛ぶ」導線。**別コンポーネントを作らず oe-tree 自体に足す**（森構築/描画は既存ロジックの単一ソースのまま・jump は `oe-jump` 再利用・新規は fzf 選択 + `resize-pane -Z` だけ）。

```bash
oe-tree --pick   # 森ツリーを fzf に流す → 選択 → oe-jump で focus → 対象 window を最大化
                 # enter: jump+zoom / ctrl-r: refresh（森を取り直す）/ esc: cancel
```

- **候補生成**: 内部モード `--pick-list` が既存 render 経路そのままに `%N<TAB>表示行` を emit（森ロジックを複製しない・`--watch` の re-exec と同じ「一発実行と同一コードパス」）。`--pick` は自身を `--pick-list` で再帰起動して候補を取る。fzf は `--with-nth 2` で 2 列目（ツリー行）だけを見せ、`%N` は隠しキー。`ctrl-r` は `--pick-list` を再実行して森を取り直す
- **jump は `oe-jump` 再利用**: 選んだ `%N` を `oe-jump -- %N` に渡す（`switch-client`/`select-window`/`select-pane` 権威・別 window/session 跨ぎ対応）。jump ロジックは複製しない
- **zoom（新規）**: jump 成功後、対象 window が未 zoom のときだけ `resize-pane -Z -t <pane>` で最大化する（**対象ペイン指定** — 無指定だと popup / 現 window を掴む）。既に zoom 済み（`#{window_zoomed_flag}`=1）なら**再 `-Z` しない**（トグルで解除される事故を防ぐ・冪等）。単一 pane window は `-Z` が無害な no-op
- **read-only は維持**: jump/zoom は registry / トポロジ**データを編集しない**（#221/#223 のデータ read-only 不変条件は保たれる）。jump+zoom は**ユーザーが明示的に命じるナビ**＝受動検出でも自動作用でもなく、`prefix+g` picker が `select-pane` するのと同カテゴリ（非検出境界の本旨に反しない）。純ビュー（引数なし / `--watch`）はデフォルトで温存
- **gone / jump 失敗**: 候補には残す（ビューと一貫・gone 表示自体が情報）。選んで `oe-jump` が失敗（gone/未解決）すると、理由を一瞬出して（TTY のとき 3s hold）**picker に戻る**（exit せずループ・#227 hg 追修正）。失敗のたびに popup が閉じないので別ノードを選び直せる。候補は戻るたび取り直す（最新化）
- **fzf 非在**: 番号フォールバック（`oe-select` 同型 — 候補を番号付きで出し `/dev/tty` から番号 read。木の形は番号前置で保つ）。空入力 / EOF = cancel(130)・非数値 / 範囲外 = 2
- degrade / exit: 0=jump+zoom 成功 / 1=候補なし（空森）・zoom 失敗（jump 済みで部分成功を偽らない）/ 2=usage・fzf 自体のエラー・番号 fallback の不正入力 / 130=cancel（Esc・空・EOF）。**jump 失敗（gone/未解決）は exit せず picker に戻る（ループ）**。`--pick` と `--watch` は併用不可

**popup キーバインドは dotfiles 側で opt-in**（hub は強制しない・責務境界 = `oe-ident` #202 / `--watch` の bind と同型）。`--watch`（観測）を別キー、`--pick`（ナビ）を別キーに割り当てる想定。推奨スニペット（`~/.tmux.conf` 等）:

```tmux
# oe topology pick popup（例: prefix + v。キーは環境の空きに合わせる — tmux list-keys で衝突確認）
# fzf を popup 内で動かすため -E。選択後は jump+zoom して自然クローズ。
# 直 display-popup（run-shell を使わない）: run-shell はコマンド出力を別ビューで表示するため、失敗系
# （Esc/gone で非 0 exit や stderr）で余計なペインが一瞬出る（#227 hg で実測・削除）。TMUX_PANE は
# oe-tree が popup 内で display-message から自己解決するので -e 注入も不要。
bind-key v display-popup -E -x C -y C -w 70% -h 60% -T ' oe pick ' '/path/to/repo/projects/orchestration-engine/bin/oe-tree --pick'
```

- `(you)` マーカーは oe-tree が popup 内で `display-message` から active pane を自己解決する（`--watch` と同じ・#223）。run-shell + `-e` 注入は失敗系で別ビュー表示を招くため使わない（#227 hg）
- bind の実適用は本 PR 外（dotfiles / 環境側）。hub は推奨スニペットを doc で示すに留める（#202/#223 と同じ hub/dotfiles 分界）

- follow-up（未実装・surface のみ）: `--json` 出力 / gone root ラベルの event-log 補完 / ラベル解決の共通 read ヘルパ化 / 汎用 `oe-watch` verb（他の観測 view の live 化）/ status-line 向け要約（`--summary`）/ **`--watch` から 1 キーで `--pick` を起動する glance→pick 統合（設計SO 由来・popup 相互作用が絡むため `--pick` を土台に additive に足す別 concern）**

関連 lib: `delegate-registry.sh`（`_oe_reg_server_pid` / `_oe_reg_key`・read ヘルパのみ使用）。隣接 verb: `oe-jump`（jump 再利用先）/ `oe-select`（fzf・番号 fallback の同型元）。

### 行末の拍動（モデル名とコンテキスト%・#327）

生存ノードの行末に、そのペインで動いている Claude のモデル名とコンテキスト% を出す。`--pick`
（cockpit の popup が使う面）にも同じ render を通るので自動で出る。

```text
4.1   %6     alive  #327 oe-tree-beat  Opus 5 (1M context) 90% (you)
└─ 4.2   %18    alive  #327 display-probe  Opus 5 (1M context) 6% ~repo-a.feature-#327_example
```

- **並びは「切れてよい順に右へ」**: ラベル（issue ID）→ **拍動** → `(you)` → `~workspace`。popup は幅が
  足りないと行の右端から切れるので、いちばん見たい拍動を workspace より前に置く。**当初は行末に置いて
  いたが、worktree で子を回している実機で 123 桁になり popup の実効幅（約 116 桁）を超え、拍動が真っ先に
  切れた**（worktree の末尾成分は `<repo>.<branch-slug>` で実測 53 桁）。ブランチ名の情報価値が低いという
  owner 裁定（2026-09-01）により workspace を最後に回した。
- **記録に reasoning effort があれば、モデル名と context% のあいだに出す**（#570・例: `Opus 5.5 xhigh 37%`）。
  effort は producer が `low` / `medium` / `high` / `xhigh` / `max` のときだけ記録する項目で、読む側でもこの
  5語に限り、それ以外は無いものとして扱う（表示に混ぜない）。effort を持たない記録はいままでどおり
  `モデル名 ctx%` で出す。モデル名・effort・context% は在る部分だけを空白でつなぐので、モデル名が無く
  effort だけある記録は `xhigh 37%` になる。
- **`gone` と拍動なしでは何も足さない。** `gone` は tmux にそのペインが無いので、そのペインを名乗る
  sidecar が新しくても現役の帰属とは言えない（pane 再利用の誤帰属になる）。
- **帰属は鮮度窓（既定 900 秒・`OE_TREE_BEAT_WINDOW_SEC`）内の候補で解く。** 1件なら確定、2件以上は
  最新で潰さず `ambiguous(n)` と出す。突合は `server_pid` と `pane` の組で、`server_pid` が空の旧
  sidecar は pane 単独で突合する劣化動作。
- **拍動は装飾なので tree を止めない。** 置き場が読めない・壊れた sidecar が在る場合も tree は出し、
  件数を note で開示する（黙って捨てない）。
- **拍動のために起こす jq を sidecar 件数に比例させない**（dir 全体を 1 回の jq で舐める）。`--watch` は
  tick ごとに自分を再 exec するため。**フレーム全体の jq は 20 回前後**で、そのうち拍動が増やすのは
  2 回である（拍動を足す前の実装は 18 回。残りは登記とラベルの解決など既存の経路）。実測は sidecar 176 件・
  フレーム 313ms（拍動を足す前の実装は 283ms）。
- **read-set の再裁定**: 本 verb の読む集合は (1) registry / pane-issue (2) tmux query に閉じており
  「DJ-223-9・hg-1 裁定済み」と明記されていた。2026-08-30 に owner が再裁定し、(3) statusLine 拍動
  sidecar を加えた。書き込みと非検出の境界は動かしていない。

---

### --lease（lease の記録から描く・#577 PR-5）

spawn registry でなく lease の記録（`~/.claude/state/oe-lease/`）から、統括の lease → 子の lease → 孫の木を描く。
lease はペインでなくこちらで作る ID なので、**tmux を起こし直したあとも、前の統括と子を「プロセスが無い（gone）」として出せる**（既定の表示は registry を server の pid で絞るので、前の server の分は出ない）。

```text
cockpit  supervisor gen 23  alive  %10  lease <統括の lease_id>
└─ #900  delegation gen 1  alive  %12  lease <子の lease_id>
   └─ #901  delegation gen 1  gone  -  lease <孫の lease_id>
```

- 各ノード: `<label> <kind> gen <N> <プロセス alive|gone|?> <ペイン|-> lease <lease_id>`
- プロセスの生死は lease の binding（pid と開始時刻）で決める。ペインは、プロセスが生きていて本人を確かめられたときだけ出す（確かめられなければ `?`）
- 親の lease が閉じている子は、根として出し、その前の行に `(親の lease <id> は開いていない)` を書く
- `$TMUX` が無くても描く（ペインの列が `-` になるだけ）。`--watch` / `--pick` とは併用不可
- 既定の表示を lease の記録に切り替えるのは、復帰のテストのときに一度に行う（#577 の owner の答え Q66）

## oe-threads — 生存ペインごとのモデル名とコンテキスト%（#327・read-only）

**cockpit の主役ではない。** owner が見る面は `oe-tree`（`Ctrl+Space` → `v` の popup）で、そちらには
#327 の続きで拍動を直接載せた（上の「行末の拍動」節）。本 verb は**母集団が違う**別用途として残る —
`oe-tree` が登記（親子関係）に閉じているのに対し、本 verb は tmux の生存ペイン全件を左辺に取るので、
登記に無い手動ペインも出る。統合するかは未判断。

statusLine 拍動 sidecar を **生存ペイン側から** 引いて、いま動いている Claude スレッドのモデル名と
コンテキスト% を1つの表に出す read-only 観測 verb。ペインを1つずつ見に行かずに、モデルの切り替え
忘れと context 肥大の接近に気づくための面。

```bash
oe-threads                  # 自 server の生存ペイン + pane を持たない fresh スレッド
oe-threads --all            # 全 sidecar を AGE つきで出す（鮮度で絞らない・墓地も見える）
oe-threads --fresh 300      # 帰属を解決する鮮度窓（既定 900・OE_THREADS_FRESH_SEC でも指定可）
```

出力は `PANE / CTX / AGE / MODEL / LABEL`。`MODEL` は幅で切らない（`display_name` の末尾に 1M 対応の
区別が載るため）。可変幅が2列あるので、切らない `MODEL` に最小幅を与え、溢れは最後の `LABEL` 側へ
逃がす（`oe-tree` の「長い値は溢れてよい」degrade と同じ）。記録に reasoning effort があれば `MODEL` の
値の後ろに空白で足す（#570・例: `Opus 5.5 xhigh`。列は増やさない）。effort は `oe-tree` と同じく5語に
限って読み、それ以外は出さない。effort を持たない記録はモデル名だけを出す。

**なぜ生存ペインを左辺にするか（DJ-A）**: sidecar は同じ pane に何日分も溜まる（実測で `%0` に7件・
うち6件が約4日前）。sidecar 側から列挙すると、生きているペインほど墓地が増えて一覧が使えなくなる。
左辺を生存ペインにすると行数はペイン数で固定される。`oe-tree` の母集団（登記の森林）とは別で、
**登記されていない手動ペインも出る**（実測で生存7ペインのうち2ペインが登記に無かった）。

**鮮度の使い分け（DJ-B）**: 行を落とすのには使わず、帰属の解決にだけ使う。生存ペインの行は鮮度に
関係なく常に出る（静かなスレッドが消えない）。どの sidecar をそのペインの現役とみなすかだけを鮮度窓で
決める。

**帰属の規則（DJ-C・DJ-D・#577 PR-5 で変えた）**: ペインの session は `lib/heartbeat-resolve.sh` の
`oe_hb_session_for_pane`（heartbeat からペインを引く規則を1つにまとめた関数・#577 の N6）で引く。
`server_pid` が一致し、鮮度窓の中にあるもののうち、いちばん新しいものを採る。いちばん新しいものが同じ
時刻で別の session に分かれたときだけ `PANE` に `?` を付けて値を出さない。未来の拍動は候補にしない。
以前は「fresh な候補が2件以上なら曖昧」「`server_pid` が空の sidecar も pane だけで突合」だったが、
1つのペインで動く claude は1つなので新しい方が今の session である。`server_pid` が空の sidecar
（producer の更新より前の記録と、`$TMUX` が無いか壊れた環境で書かれた記録）は、どの server のペインか
決められないので候補にしない。読む側の規則を1つにそろえた。

read-only / 非検出: 読むのは (1) sidecar (2) tmux query 3種（ペイン存在＝`list-panes` の `pane_id` /
server pid＝`display-message` の `#{pid}` / `pane_title`＝ラベル解決の最終段）(3) pane-issue のみ。
`spawn-registry` 段は使わない（`_oe_reg_label` の第3引数を 0 で呼ぶ）。write path は持たず、ペイン
出力も読まない。exit は 0 正常 / 2 前提が満たせない（jq 不在・置き場が決まらない・
tmux 不在や `list-panes` 失敗）。**空表を「0 件」として exit 0 で返さない**（#322 DJ-3）。

## oe-confirm — 送信 1 件ごとの到達照合 + 常駐の見張り（#336・read-only・launchd 可）

```bash
oe-confirm                              # 既定: 窓 600 秒・確認できていないものだけ・通知しない
oe-confirm --all                        # received も出す
oe-confirm --json                       # 機械可読
oe-confirm --reports /path/to/.oe       # report 新規も見る
oe-confirm --notify --write-latest      # 常駐用（launchd）: ping + 最終走査時刻を残す
```

`oe-send` の exit 0 は**送出の成功であって到達ではない**。本 verb は送信記録（`message_sent`）と受け手側の取り込み印（`prompt_received`）を **nonce と宛先ペインの両方**で突き合わせ、送信 1 件ごとに状態を返す。**双方向**（親→子・子→親）を見る。

状態は 6 つで、**received を最初に判定する**（`unconfirmed` を終状態にしないため）:

| 状態 | 意味 |
|---|---|
| `received` | 宛先ペイン自身の取り込み印が nonce 一致で在る |
| `received-delayed` | 同上だが窓を過ぎてから着いた（遅延受領・実測 156/295/948 秒の実例あり） |
| `cannot-confirm` | 印は無いが、受け手が「印を書けなかった」診断を同じ nonce で残している。**未着ではない** |
| `instrumentation-unknown` | 印も診断も無く、宛先の計装を鮮度窓内で確認できない。**未着と断定しない** |
| `unconfirmed` | 印も診断も無く、宛先は鮮度窓内で計装済みと確認でき、窓を過ぎた |
| `pending` | まだ窓の内 |

**`unconfirmed` は終状態ではない。** 毎回イベントログから再計算するので、後から印が来れば `received-delayed` へ変わる。人向けの文言は「届かなかった」と断定せず「**N 分経っても受領を確認できていない**」と書く。窓の既定 600 秒は実測の最大遅延（948 秒）より短く、遅れて着く送信が一度ここに出ることを**承知で**選んでいる（owner 裁定: 30 分では人が先に気づくので機械が言う意味が無い・欲しいのは 10 分前後）。裾に合わせない代わりに、遷移と文言で誤報を防ぐ。

**通知は `unconfirmed` / pane 消滅 / report 新規だけに撃つ。** `cannot-confirm` と `instrumentation-unknown` では撃たない — 実測でこの 2 つが見かけの不達の大半を占め、鳴らすと空振りが増えて読み手が検知器を無視するようになる（#144 の marker・#330 の型）。durable signal（stdout と `latest.json`）には全部出す。

`oe-undelivered` とは別物である。あちらは **child→parent の報告**が ack されたかを frontier で見る（kick は数えない）。本 verb は**双方向の送信が会話に着いたか**を nonce で見る。`report_received`（読んだ）の層は使わない。

**検知器自身の沈黙**: `--write-latest` が書く `latest.json` の陳腐化を、**別の主体**（`oe-selfcheck` の `watchdog-freshness` 検査）が検出する。停止を報告する主体を停止しうる当人に置かないため。ただし「陳腐化を誰がいつ読むか」の自動化は #301（park 中）の論点で、本 verb は検査と陽性対照までを担う。

常駐の置き方は `projects/orchestration-engine/launchd/com.stlwolf.oe-confirm.plist.template`（**worktree のパスを焼かないこと**）。

## oe-undelivered — 報告未達検知 watchdog（#239 段階0・read-only・cron 可）

子→親の報告（`message_sent`）のうち、親が受領印（`report_received`・#220/#206A）を付けておらず（未ack）、かつ最古の未ack報告が**時間窓 W を越えた**ものを検出し、owner に ping する read-only 観測 verb。統括死亡 / send 無言失敗で報告が虚空へ消える経路（#239 mode3・チャネル脆弱）を、**#220 の frontier（未ack）＋時間次元**で決定論的に検出する（ペイン出力は capture しない）。

```bash
oe-undelivered                        # 既定: shadow（通知しない）・gone も出す・窓 30 分
oe-undelivered --window 3600          # 窓を 1 時間へ
oe-undelivered --notify               # owner へ ping する（既定は撃たない）
oe-undelivered --alive-only           # 相手が生存している行だけに絞る
oe-undelivered --start-after now      # この実行だけ起点を今に置く
oe-undelivered --set-start-after now  # 起点を保存する（過去は消さない・0 で全期間に戻る）
oe-undelivered -h | --help
```

**#299 で判定と単位を変えた。** 変更点は4つある。

- **判定を受領印基準にした（P4-3）。** 「未ack」だけでなく「受け手側の取り込み印（`prompt_received`）が無い」を見る。nonce を載せていない送信は判定できないので `RECEIPT=判定不可` と出し、**未着とは呼ばない。**
- **単位を関係からメッセージへ移した（P4-4）。** 旧実装の抑止キーは `<child>|<parent>|<最古未ackのts>` で、ack が来ない限りこの ts が動かないため、**同じ関係で新しく未達が起きても通知が出なかった。** メッセージ単位にした。**ただし「再飽和しない」と言えるのは、ログが安定していて（rotate されず）単一実行の間だけ**である。抑止キーはログ内の index を含むので、rotate 後は同じメッセージの index が変わりうる。並行実行の排他も無い。
- **既定を shadow にした（P4-2）。** stdout には出すが owner へは通知しない。何が鳴るかを先に見てから `--notify` を足す。
- **相手が消えている行は既定で出す（P4-5 は実装時に判断を変えた）。** plan は「生存している相手だけに絞る」と書いていたが、**それはこの verb の主目的を隠す**。検出したいのは「統括が死んで報告が虚空へ消えた」経路（#239 mode3）で、そこでは親ペインがまさに gone になるからである（実装SO codex 指摘）。ノイズ制御は起点（`--start-after`）で行い、狭く見たいときだけ `--alive-only` を付ける。liveness が判定できない（tmux 不在）行は落とさない。
- **観測の起点を持てるようにした（P4-1）。** 過去のイベントは消さず、`start-after` の目印だけを置く。`--start-after 0` でいつでも全期間へ戻せる。
- **`MISS` 列を廃止した。** `suspected_miss` は実測で配送失敗と逆を指していたので、判定にも表示にも使わない。

**`判定不可` は owner ping に載せない。** 未着と呼ばないと決めた対象を鳴らすと、また判別力の無い警報になる（stdout には出す）。

**依然として捕まらないもの（開示）**: 親→子の kick は対象外である（判定が報告方向に限定されている）。ゲートの母集団も見ない。これは #299 のスコープ外で、plan がそう決めている。

- **検知（2条件）**: `pending>0`（未ack）かつ `age = now - 最古未ack報告の ts > W`。`$TMUX_PANE` に依存せず**全 (child→parent) ペアを横断**する（`oe-activity --inbox` の self 中心と違う）。親子の向きは `child_spawned` / `report_received` / role / known-parent の複合で解決し、departed で role 空になる子（mode3 主対象）も取りこぼさない。
- **frontier**: `oe-ack` / `oe-activity` と**同一の read 規則**（`K = min(covers_count, |ts ≤ covers_last_ts|)`・複数 ack は max・減らない）。ack ループ本体は再構築しない（`report_received` を consume）。
- **前の tmux サーバの時代の報告（#485）**: いまのサーバの起動時刻より前の報告も**消さずに出す**（統括の死で報告が消えた経路を検出するのがこの verb の目的なので）。ただし、いま同じ番号のペインがあっても別のものなので `PLIVE` は `gone` にし、件数を1行添える（`--alive-only` では伏せる）。受領印も時代ごとに数えるので、いまの受領印が前の時代の報告を受領済みにすることも、その逆も起きない。何度も起動し直していて前の時代に複数のサーバの記録があるときは、受領印の `covers_since_ts` から数えて、どの報告を受領したかを決める。抑止キーの `<idx>` はログ全体での位置のままなので、時代で分けても通知済みの報告を通知し直さない。起動時刻が引けないときは分けない（いままでどおり）。
- **出力**: stdout に全件（cron ログ / 手動確認の durable signal）。owner ping は `--notify` 指定時のみ `wez notify`（best-effort）。**二重通知抑止**: verb 固有の seen cache（`${OE_EVENT_DIR}/oe-undelivered/seen`・キー `<child>|<parent>|<ts>|<idx>`＝**メッセージ単位**）に無い新規キーのみ notify。cache は verb 自身の bookkeeping で engine state ではない。
- **read-only / 非検出**: 触れるのは `oe-events.jsonl` と tmux ペイン存在（mux query）のみ。engine state（events/registry/session-state）は mutate しない。exit は常に 0（observer）・usage エラーのみ 2。
- **cron 例**（登録は owner 環境依存・自動化しない）: `*/15 * * * * /path/to/oe-undelivered >> "$HOME/.claude/state/oe-undelivered/cron.log" 2>&1`。cron 間隔と W は独立に調律する。
- **注記**: `wez notify` の cron（no TTY / mux socket）到達性は未検証 → stdout が durable な signal。frontier read 規則は `oe-ack` / `oe-activity` に続く3つ目の copy（共有 lib 統合は follow-up）。

関連: `schemas/oe-events.schema.json`（`report_received` の `covers_*`）/ `bin/oe-ack`（受領印の writer・`_ack_scan`）/ `bin/oe-activity`（PENDING の reader・`received_of`）。

---

## oe-selfcheck — バージョンに固定された前提の点検（#299 P3・read-only）

外部のバージョンに固定された前提が今も成り立つかを見る read-only 検査。何も書き換えない。

**なぜ要るか。** #144 は「処理中の画面に `esc to interrupt` が出る」ことを 2026-06-09 の実機 capture で確かめ `verified` として計画書に記録した。ところが claude の更新でこの文字列は消え、**判定は静かに嘘の値を出し続けた。** #299 で実測するまで約2か月、誰も気づかなかった。同じ形の依存を一覧にして、崩れたら気づけるようにする。

```bash
oe-selfcheck          # 表形式（broken が1つでもあれば exit 1）
oe-selfcheck --json   # 機械可読
```

**判定は3値である。** ここが本 verb の肝で、`ok` / `broken` に加えて **`indeterminate`（検査自体が成立しなかった。`ok` ではない）** を持つ。「0 件だったから異常なし」と読ませないためである。各検査は**同じ経路で陽性を1つ示せるか**を先に見て、示せないときは `ok` を名乗らない。

**呼び方の誤りは `broken` の帯（1）から外してある**（#309 残件・`oe-hookfire` と同じ扱い）。`-h` / `--help` は 0、unknown option・余分な位置引数は 2、必須の `jq` 不在も 2 である。**以前は help も unknown option も 1 を返しており、「呼び方を間違えた」が「`broken` を検出した」と同じ番号だった。**

**ただし全部の判定帯から切り離したわけではない。** `2` はいまも `indeterminate` の帯であり、**呼び方の誤りと前提コマンドの不在はそこへ相乗りしている。** 分離するかは #301 の決定待ちである。したがって **`2` を見て自動で再試行しないこと。** 前者2つは人が直すまで永久に再発するので、再試行は空振りし続ける。区別は stderr と `--json` にしか出ない。

| 検査 | 見るもの | 陽性対照 |
|---|---|---|
| `screen-marker` | 処理中の目印が finalize の走査窓（画面下3行）に入りうるか。見るのは、前面のプロセスが claude で `❯` の行を持つペインだけ（#527。シェルと Codex のペイン、前面のプロセスを確かめられないペインは見ない） | 前面のプロセスが claude で入力欄を持つ生存ペインが1枚以上。目印は入力欄より上に描かれるので、入力欄が下3行に在れば idle/busy に依らず「届かない」と決定論的に言える |
| `hook-contract` | 受領印 hook が配線され、実際に印を出しているか。直近（既定 20 件・`OE_SELFCHECK_RECENT_SENDS`）の nonce 付き送信のうち、猶予（既定 60 秒・`OE_SELFCHECK_RECEIPT_GRACE_SEC`）を過ぎたものがすべて無印か、新しい側から続けて 5 件（`OE_SELFCHECK_RECEIPT_MISS_STREAK`）が無印なら `broken`（#526）。宛先の lease の記録で codex だと確かめられた送信は数えない | nonce 付きの送信が1件以上。送信が無ければ受領印 0 件を異常と読めない |
| `transcript-format` | 受け手の記録から `promptSource=typed` を取り出せるか | 最新 transcript から1件以上 |
| `pane-session-bridge` | 直近（既定 86400 秒・`OE_SELFCHECK_BEAT_WINDOW_SEC`）に statusLine か hook が書いた heartbeat sidecar が pane を持つか（#525）。古い sidecar・時刻を読めない sidecar・拍動の床（`floor:true`）は数えない。数えた sidecar の pane がすべて空か、新しい側から続けて 5 件（`OE_SELFCHECK_BEAT_EMPTY_STREAK`）の pane が空なら `broken`（#526） | 直近に書かれた sidecar が1件以上。無ければ `indeterminate` |
| `retention-horizon` | 受け手側の記録をどこまで遡れるか | 値の報告のみ（良し悪しを判定しない） |
| `vitals-freshness` | 見張り `oe-vitals` の job の最終走査（`${OE_EVENT_DIR}/oe-vitals/latest.json`）が上限（既定 2700 秒・15分の走査の3回分・`OE_SELFCHECK_VITALS_MAX_AGE_SEC`）より新しいか（#726）。ok でも、拍動が見つからない統括と、直近2時間で半分以上の回に見つからなかった統括の数を添える | 記録が無い・時刻を読めないときは `indeterminate`。job が止まったことを job 自身は言えないので、別の主体のこの検査が古さを読む |

**この検査は「気づく」だけで「直す」ことはしない。** また検査自体も同じバージョン依存を持つので、免疫があるとは言わない。

関連: `canonical/hooks/scripts/oe-prompt-receipt.sh`（受領印 hook）/ `bin/oe-undelivered`（受領印を消費する側）/ `lib/delegate-send.sh`（nonce の払い出し）。

---

## oe-hookfire — 止める側のフックの発火記録を読む（#309・read-only）

止める側のフック3本（`block-destructive` / `block-force-push` / `cc-lint`）が直近の窓で発火したかを見る read-only 検査。何も書き換えない。

**なぜ要るか。** この3本は発火したことを1行も記録していなかった。そのため強制点が本当に効いたかを当事者以外が確かめる手段が無かった。3本が tally を書くようになったので、本 verb はそれを読んで判定する。

```bash
oe-hookfire              # 表形式
oe-hookfire --days 30    # 窓を 30 日へ（既定 7）
oe-hookfire --json       # 機械可読
```

**判定は3値である**（`oe-selfcheck` と同じ契約）。`ok` / `broken` に加えて **`indeterminate`（検査自体が成立しなかった。`ok` ではない）** を持ち、判定ではなく値を報告する行は `info` で出る。

- **累計で `ok` を出さない。** tally は「1バイト以上あり、かつ mtime が窓の中」のときだけ `ok` にする。サイズ 0 を発火と読むと touch / truncate で緑になるためである。`deny.jsonl` と `diag.jsonl` は**行の ts** で窓を切る（ファイルの mtime で切ると、大昔の1件が今日の別イベントで蘇る）。
- **「記録が 0 件」を「発火しなかった」と読まない。** 未配備・エージェントが Bash を使っていない・trust されず silent skip、のどれでも 0 になる。区別できるのは意図的に撃つプローブだけなので、陽性対照の手順と併せて読む。
- 記録先は `HOOK_FIRING_DIR`（既定 `~/.claude/state/hook-firing`）。期待するツール軸は `OE_HOOKFIRE_TOOLS`（既定 `claude cursor codex`）で、軸が丸ごと欠けた場合を `indeterminate` として出す。窓の既定日数は `OE_HOOKFIRE_DAYS`。
- exit は `broken` が1つでもあれば 1 / `broken` は無いが `indeterminate` が在れば 2 / 全部 `ok` なら 0。**`indeterminate` を exit 0 にしない。**
- **呼び方の誤りは `broken` の帯（1）から外してある**（#309 残件）。`-h` / `--help` は 0、unknown option・余分な位置引数・`--days` の非整数は 2 である。**以前は help も unknown option も 1 を返しており、「呼び方を間違えた」が「`broken` を検出した」と同じ番号だった。**
- **ただし全部の判定帯から切り離したわけではない。** 上の行のとおり `2` はいまも `indeterminate` の帯であり、**呼び方の誤りはそこへ相乗りしている。** 承知のうえの妥協で、分離するかは #301（定期実行の配線）が exit を読むか JSON を読むかを決めてから判断する。
- **したがって `2` を見て自動で再試行しないこと。** 「呼び方が違う」は人が直すまで永久に再発するので、再試行は空振りし続ける。**どちらなのかは stderr と `--json` にしか出ない。**
- **前回との比較（サイズ後退の検出）は行わない。** それには読み出しが状態を持つ必要があり、本 verb は read-only を保つ側に倒した。単発で分かるのはサイズ 0 までである。
- **この台帳の値打ちは、読み手が実際に走ることに条件付けられている。** 定期実行の配線は #301 で未着手で、人が実行するまで動かない。bin sync の配布対象には入れたので、sync 実行後は `oe-hookfire` の名前で実行できる。

関連: `canonical/hooks/README.md`（3本の記録契約と陽性対照の手順）/ `bin/oe-selfcheck`（同じ3値契約の姉妹 verb）。

---

## oe-lane-explain — SO のレーンが返らなかった理由を読み取る（#303・read-only）

`so-compare` / `oe-refute` / `oe-review` の出力ディレクトリを読み、レーンごとに**なぜ返らなかったか**を分類する read-only 観測 verb。何も書き換えない。

```bash
oe-lane-explain tmp/oe-refute-XXXX            # 表形式
oe-lane-explain --scan .                      # <root>/tmp 配下を全部集めて当てる
oe-lane-explain --json tmp/so-XXXX            # 1 レーン 1 行の JSON
oe-lane-explain --summary --scan .            # バージョンの目印で層別した件数
```

**なぜ `so-compare` の中に入れないか。** `so-compare` は `~/bin` から repo への symlink で配布されており、触ると全セッションへ即座に反映される。分類のシグネチャは CLI のバージョンで腐るので、腐るものを配布物に入れたくない。外に置くと**過去の出力へ遡って当てられる**利点もある（配布物側に入れると当てられるのは今後の実行だけ）。#303 の設計SO で3レーン中2レーンが独立に出した案である。

**分類の契約**（`failure_reason`）は `none` / `usage_limit` / `auth_required` / `invalid_input` / `environment` / `unknown` の6値で、`failure_evidence` にどのシグネチャが当たったかを書く。**当たらなければ `unknown` と `none` に倒す。断定しない。**

- **`timeout` という値は置いていない。** 「上限に達して kill された」は `timeout_status` がすでに表しており、その原因が時間なのか使用量上限なのかは meta からは決まらない。原因の軸に `timeout` を置くと、分けられないものを分けたことにしてしまう。
- **`exit_code=0` のレーンにはシグネチャを当てない。** モデルの回答がプロンプト中の文言を引用しただけのものを故障と読まないためである。
- **シグネチャは行頭に錨を付け、末尾 200 行だけを見る。** 素の部分一致では誤検出する（実物で踏んだ）。codex のレーンは stderr に TUI の描画を流すので、ワークスペースの本文がそのままエコーされる。831KB・6964 行の stderr の 2095 行目に入っていたリポジトリの散文を、素の grep は故障のシグネチャとして検出した。窓は `OE_LANE_EXPLAIN_TAIL_LINES` で変えられる。
- **錨が使えない文言（シェルが出す `<path>: line N: ... Operation not permitted` など）だけは、小さいファイルに限り部分一致を許す。** 上限は `OE_LANE_EXPLAIN_SMALL_BYTES`（既定 16384）。誤検出の元が数百KB の TUI 描画なので、小ささを条件にすれば誤検出を防げる。
- **「ファイルが不在」と「ファイルが空」を1つにまとめない。** `stdout_state` / `stderr_state` / `raw_state` は `absent` / `empty` / `present` の3値である。不在は「そのファイルを作らないバージョンがこの記録を生成した」という証拠を運んでいる。
- **so-compare 自身のバージョンは meta に無いので `unavailable:not-recorded` と書く。** 代わりに観測できる目印を `era_markers` に出す（`claude-raw-absent` なら #296 より前、`limit-recorded` なら #328 以降）。**推定した「バージョン」を1つの値にまとめない。**
- **閾値の環境変数は読み取った所で正の整数だけを通す。** 未検証のまま bash の算術式へ入れると、`(( ))` が配列添字を再展開するため任意のコマンドが走る（`OE_LANE_EXPLAIN_SMALL_BYTES='DIRS[$(command)0]'`）。read-only を名乗る verb でこれが通ると名乗り自体が嘘になる。実装SO が実際に payload を走らせて実証した。
- **読めなかった meta を普通のレーンとして数えない。** 素通りさせると、全項目が `-` で理由が `unknown` の、見た目は正常な行が1件出る。「原因が分からないレーン」と「観測できなかったレーン」は母集団の数え上げでは別物である。1件ずつ stderr に出し、**1件でもあれば exit 2** にする（出力が census に使われるので、欠けたまま成功を返さない）。
- **`--json` は制御文字までエスケープする。** ディレクトリ名には改行やタブを入れられるので、`\` と `"` だけを潰す実装では不正な JSON になり、改行が入れば「1 レーン 1 行」の約束も破れる。
- **`jq` を前提にする。** 無いと claude の `raw.json` から本文を取り出せず、**同じ保存済みの記録がホストによって別の分類になる**（判定がホスト依存になる）。JSON の組み立ても jq に任せる。どちらも degrade ではなく前提不成立なので exit 2 で止める。
- **閾値は桁数も縛る**（1〜999999999）。`9223372036854775808` は正の整数の形をしているが bash の算術で負数へ overflow し、既知の故障が静かに `unknown` へ落ちる。
- **meta の妥当性は `tool=<そのレーン>` の完全一致と、分類の根拠（`exit_code`）の有無で見る。** `attempt_state` の有無では見ない（あのキーは #328 以降にしか無く、それ以前の記録を丸ごと落とすため）。
**前提: 出力ディレクトリは信頼できる書き手だけが書く。** 本 verb が読むのは、同じ作業ツリーで `so-compare` が自分で作った出力である。壊れた入力や想定外の入力で黙って嘘の集計を返さないようにはしてあるが、**そのディレクトリへ任意のファイルを書ける相手を想定した防御はしていない。** hard link は通常ファイルそのものでパスからは正当なファイルと区別がつかず、検査と読み出しの間の差し替え（TOCTOU）も shell からは防げないため、このツールでは原理的に閉じられない。そもそもそこへ書ける相手は、同じ木のスクリプトや git hook も書き換えられるので、本 verb だけを固めても実質的な防御にならない。**弾けるもの（symlink・参照先の無い symlink・FIFO やデバイス・symlink のディレクトリ・`--scan` の `tmp` が symlink）は弾き、弾けないものは help と本節に書いて隠さない。**
- **レーンのファイルは「通常ファイルであり symlink でない」ことを要求する。** `-f` / `-r` は symlink の参照先を追うので、出力ディレクトリを置ける相手がいる前提だと、`claude-raw.json` を外の読めるファイルへ向けるだけで中身が読まれる。FIFO を置かれると `wc -c` が待ち続ける。どちらも read-only の名乗りの外側にある。
- **`--scan` は NUL 区切りで読み、`tmp` が symlink なら止める。** 改行区切りだと、改行を含む合法なディレクトリ名が複数のパスへ割れ、断片が既存の相対パスに当たると scan root の外を読みに行く。
- exit は 0 正常 / 2 前提が満たせない（引数なし・**`jq` 不在**・**閾値が範囲外**・読めない・**レーンの記録が1件も無い**・**観測できなかった記録が1件でもある**）。空表を「0 件」として exit 0 で返さない。

関連: `tests/test_oe_lane_explain.sh`（73 件）/ `tests/fixtures/so-lane-failures/SOURCE.md`（fixture の出所と2つの陰性対照）/ `docs/plans/2026-09-07-plan-303-so-lane-failure-classification.md`（I-1）。

---

## oe-vitals — 統括 vital 監視 watchdog（#239 段階1・launchd の job が `--all` で全員を見る・#726）

statusLine 拍動 producer（PR-A・`canonical/claude/statusline/statusline-oe-heartbeat.sh`）が session 毎に書く sidecar（拍動 = `{ts, context_pct, pane, server_pid, model}` + 値が正しいときだけの `effort`。`server_pid` と `model` は #327、`effort` は #570 で additive に追加。本 verb が読むのは従来の3キーだけ）を **session の外の launchd の job から読み**、統括 session の **context% 肥大接近**（mode1 context 肥大死＝#238 中核）と **プロセス死**（pane 消滅）を検知して owner に ping する read-only 観測 verb。段階0 `oe-undelivered` の family（seen cache dedup / `wez notify` best-effort + stdout durable / exit 0 / `--window` + env + `NOW_EPOCH`）を踏襲する。**入力面は別**（`oe-undelivered` は oe-events.jsonl の frontier、本 verb は sidecar dir）。

```bash
oe vitals --all --write-latest     # 見張りの job が15分ごとに実行する形。開いている統括の lease を全員判定する（#726）
oe vitals --all                    # 同じ判定を手で実行する。latest.json・blind-since・reinstall-pending.json は書かない
oe vitals --install                # 見張りの launchd job を正本のひな形から登録し直す（冪等・#726）
oe vitals --probe                  # 作りを示す文字列（oe-vitals all-v1）を出すだけ。何も読まず何も書かない
oe-vitals                          # 1人を見る走査（OE_BOARD_FILE か OE_VITALS_LEASE_ID）。既定 W=1800s / T=85%
oe-vitals --window 3600            # 拍動 staleness 窓 W を 1 時間へ
oe-vitals --threshold 90           # context% 閾値 T を 90 へ
oe-vitals -h | --help
```

- **全員を見る走査（`--all`・#726）**: 開いている統括の lease（`kind` が `supervisor` で `state` が `open`）をワークスペースを問わずすべて列挙し、統括ごとに判定の行を出す。判定は lease の経路（binding のプロセスと、いまの generation の拍動）だけで行い、席の宣言（board）のペインでは判定しない。統括を足せば lease が開いて次の走査から見張られ、lease を閉じれば外れるので、job は書き換えない。拍動が見つからない状態が窓（30分）より長く続いた統括は、種類 `blind` で1回知らせる（statusLine を差し替えた統括や、Codex で動く統括もここで分かる）。知らせのタイトルには種類と統括（`<ワークスペース名>/<統括の名前>`。名前の無い統括は `名前なし`）を入れ、本文にはペイン・context%・generation・拍動の鮮度・lease_id の末尾6文字を入れる。1回の走査で新しく知らせることが2件以上あれば、1つの知らせにまとめる。
- **`--all` が書くもの**（`OE_VITALS_NOTIFY=0` ならどれも書かない）: 置き場は `${OE_EVENT_DIR}/oe-vitals/`（既定 `~/.claude/state/oe-vitals/`）である。
  - `seen` … 知らせが届いたときだけ1件ずつ追記する（下の「出力」）。
  - `blind-since` … `latest.json` と同じく、launchd から動いた `--write-latest` の走査だけが書く（手で実行した走査が時計を始めたり消したりしない）。拍動が見つからなかった最初の時刻を、lease と generation の組ごとに持つ。
  - `latest.json` … `--write-latest` を付け、かつ launchd から動いた走査（`XPC_SERVICE_NAME` が job の label）だけが書く。走査の時刻・動かした engine・統括ごとの判定・知らせの記録が入る。手で `--write-latest` を付けた走査は書かず、書かなかったことを出す（止まった job を、手で実行した走査が新しく見せないため）。`oe-selfcheck` の `vitals-freshness` がこの古さを読む。
  - `reinstall-pending.json` … job の再登録（`--install`）が書き、launchd から動いた `--write-latest` の走査のうち、走査を始めた時刻より前に書かれたものだけを処理して「見張りの job を登録し直した」を知らせる。知らせが届き、未通知の分のキーを `seen` に書けたら消す（`seen` を書けなければ残す。`seen` に `reinstall|<識別子>` があれば、二度は知らせず、未通知の分の振り分けにも使わずに消し直す）。未通知の分のうち、この走査も death と判定したものだけを人数に数えて `seen` に入れ、この走査で生きていると判定した binding は入れない（のちに落ちたら個別に知らせる）。
- **見張りの job の置き方（#726）**: 人が手で置かない。`oe vitals --install` と、`oe handoff take` が成功で終わるすべての終了の経路（席の宣言が既に自分を指して早く終了する経路を含む）が、`lib/launchd-job.sh` で `~/Library/LaunchAgents/com.stlwolf.oe-vitals.plist` をひな形 `../launchd/com.stlwolf.oe-vitals.plist.template` から登録し直し、launchd にロードし直させる。job は `~/bin/oe vitals --all --write-latest` を15分ごととロードしたときに実行し、ログは `~/.claude/state/oe-vitals/cron.log` に出す。
  - 手元の plist・ロードした plist の要約値（`installed-plist.sha256`）・`launchctl print` の中身がひな形と同じなら何もしない（`unchanged`）。違えば、手元の plist を `.bak` に写してから置き換え、前の job を `launchctl bootout` で外して `launchctl bootstrap` でロードする。`bootstrap` が失敗すれば `.bak` に戻す。`.bak` が無いときは、`launchctl print` で job がロードされていないと分かったときだけ手元の plist を消し、ロードされているか分からなければ消さずに `failed` と出す（下の2つの項目も見る）。
  - job の再登録は1つずつ行う。job の再登録の本体は子の bash で動き、その bash が `install.lock` を開いて `/usr/bin/lockf` でロックを取る。取れなければ待たずに `busy` で飛ばす。本体を呼んだプロセスが途中で落ちても、ロックは本体が終わるまで外れない。本体が終われば OS が外すので、落ちた job の再登録のロックは残らない。本体は自分の環境でガードを通し直す。
  - 前回の job の再登録の `reinstall-pending.json` は、いまの job に触れる前に消す。消せなければ job を登録し直さない（`failed`）。前の job を外したあとに新しい `reinstall-pending.json` を書けなかったときは、止まらずにロードし、「job を登録し直した」の知らせが出ず、開いたまま落ちている統括を最初の走査が個別の death として知らせることを結果に出す。
  - 前の job を外したあとに `launchctl print` で外れたかを確かめられなければ、`.bak` を戻せたときだけそれをロードし直して `failed` と出す。`.bak` が無ければ新しい job をロードする。このときは前の job が動いているかもしれないので `reinstall-pending.json` を書かず、「job を登録し直した」の知らせは出ない（結果の行に出る）。前の job が外れていなければ読み込めないので、手元の plist を消さずに `failed` と出す。`.bak` を戻すときは、一時ファイルに写して中身が同じと確かめてから置き換える。
  - job を登録し直す前に、job と同じ環境で `~/bin/oe vitals --probe` が新しい作りを返すことを確かめる。`~/bin/oe` が古い作りを指す環境（本体のチェックアウトがまだ古い・sync していない）では、いまの job に触れずに `precheck-failed` で止まる。
  - 本物の launchd を守るため、root で動いているとき・`HOME` が実際のホームディレクトリでないとき・動いている engine が `~/bin/oe` の指す engine でないとき・`OE_EVENT_DIR` が既定の置き場でないときは、plist も書かず `launchctl` も呼ばずに `refused` で止まる。worktree から実行しても置かない。
  - `take` は job の再登録の結果を「済んだこと」か「済んでいないこと」に入れる。job の再登録に失敗しても席を取ったことと終了コードは変えないので、直したら `oe vitals --install` をもう一度実行する。`oe register root` は job を登録し直さず、job の状態・鮮度・自分の lease が見張りの対象かを標準エラーに出すだけである。
  - ロードしたことは、job が動いたことを意味しない。job が動いたことは、最初の走査が `latest.json` に job の再登録の識別子を書いたことと、`oe selfcheck` の `vitals-freshness` が `ok` になったことで確かめる。
- **戻し方（緊急の回避・人が手で実行してよい例外）**: 登録し直した job が動かないときに、前の job へ戻す。`.bak` は job の再登録が手元の plist を置き換えたときにだけある（初めて置いたときは無い）。戻したあとの次の `oe handoff take` と `oe vitals --install` は、ひな形の job をもう一度登録し直す。

  ```bash
  cp -p ~/Library/LaunchAgents/com.stlwolf.oe-vitals.plist.bak ~/Library/LaunchAgents/com.stlwolf.oe-vitals.plist
  launchctl bootout gui/$(id -u)/com.stlwolf.oe-vitals
  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.stlwolf.oe-vitals.plist
  launchctl print gui/$(id -u)/com.stlwolf.oe-vitals | grep -A4 'arguments = {'   # 戻した plist の引数が出ることを確かめる
  ```

- **2 検知器**: (1) **context**（`beat fresh + pane ¬gone + context_pct > T` → handoff 促し・#238 中核）(2) **death**（`pane が tmux 確定 gone` のときのみ・beat 鮮度非依存 → crash 疑い）。`alive/? × stale` は no-op（生存/不明を死に化かさない・hang 誤検知を実装しない）。**tmux 不在時は death 検知不可・context のみ degrade 動作**（偽陽性を出すより安全側）。
- **統括スコープ化（board 突合）**: sidecar dir には statusLine を持つ全 session の beat が入るため、board（declared 層・PR-C）の `現統括` pane（`現統括:` 宣言行の最初の `%NNN`・見出し併記は除外）と sidecar の `pane` を突合し、現統括の sidecar だけを判定する。board path は `OE_BOARD_FILE` で与える（machine-local・既定なし）。**未設定 / 未解決 / 現統括 pane の sidecar 不在 → no-op**（未設定を「死」に化かさない）。orderly handoff 後は board の `現統括` が後任へ進み前任は scope 外＝想定内 handoff は ping しない（`gone × declared` のみ crash 疑い）。
- **出力**: stdout に FLAG（cron ログ / 手動確認の durable signal）。owner ping は `wez notify`（best-effort）。**二重通知抑止**: verb 固有 seen cache（`${OE_EVENT_DIR}/oe-vitals/seen`・キー `<kind>|<session_id>`。統括の lease で判定した death は `death|<lease_id>|<generation>|<binding の pid>|<開始時刻>` で、復帰のあとに同じ会話がもう一度落ちても知らせる・#355。通知成功時のみ追記。`OE_VITALS_NOTIFY=0` なら通知しない。producer の sidecar dir `oe-heartbeat/` とは別 namespace）。
- **read-only / 非検出**: 触れるのは sidecar dir / board / tmux ペイン存在（mux query）のみ。producer の sidecar は **GC しない**（削除しない＝read-only 観測姿勢）。exit は常に 0（observer）・usage エラーのみ 2。
- **統括が複数いるとき（#671・1人を見る走査の選び方）**: 見張りの job は #726 から1本で `--all` が全員を見るので、ここは `OE_BOARD_FILE` を渡して1人を見る走査の選び方である（#671 が決めた「統括ごとに job を1本ずつ」は #726 で置き換えた）。workspace は席の宣言のパスを上にたどって最初に出会う `.oe` の親にする。席の宣言が `.oe/supervisors/<名前>/` の中にあればその名前の lease だけを、`.oe/` 直下にあれば名前の無い lease だけを候補にし、名前のある統括がいるワークスペースでは「生きているのが1つならそれ」に落とさない（見張る統括が死んだとき、生きている別の統括を選ばない）。
- **いまの tmux サーバが起動する前に書かれた board（#506）**: board はペイン番号だけを宣言し、どのサーバの番号かを持たない。board の更新時刻がいまのサーバの起動時刻より前で、同じ番号のペインがいまも在るときは、別のペインを指している可能性があるので、`context` も `健全` も出さずに「判定できません」と出す（exit 0）。復帰した統括のセッションで `oe register root` を実行すると、lease の経路で判定する。同じ番号のペインが無いときは、いままでどおり `death` を判定する。起動のあとに別の理由で board が書き直されると、この確認では見分けられない。
- **既知の制約 / 運用前提**（開示）: board 突合は sidecar の `pane` が埋まっている前提（producer の `$TMUX_PANE` 伝播依存・PR-A は session_id 主キーで pane は best-effort）。未伝播なら scope できず no-op（sidecar が全て pane 空なら明示 warn）。実 board は PR-C schema へ未 migrate でも現行 freeform 行に対応。`wez notify` の cron 到達性は未検証 → stdout が durable signal。follow-up: board が `session_id` を declare（pane 非依存化）/ context の再 ping interval / inert 時の config-health ping。

関連: producer `../../../canonical/claude/statusline/statusline-oe-heartbeat.sh`（sidecar 契約の正本）/ board schema `../scripts/validate-board.sh`・`../docs/decisions/2026-07-10-decision-238-board-schema.md`（`現統括` declared 層）/ template `bin/oe-undelivered`（read-only 観測 family）。

---

## 主要な環境変数

| 変数 | 用途 | 既定 |
|------|------|------|
| `OE_SEND_ENTER_DELAY` | 送信: リテラル送信 → Enter の小休止（秒） | `0.3` |
| `OE_SEND_READY` | 送る前に相手の画面が空くのを待つ（`0` で待たずに送る・#486・#490） | 有効 |
| `OE_SEND_READY_TIMEOUT` / `_INTERVAL` | 待つ上限 / 見直す間隔（秒）。上限が `0` なら1回だけ見て決める | `10` / `0.5` |
| `OE_SEND_FINALIZE` | 送信後 finalize の有効/無効（`0` で無効） | 有効 |
| `OE_SEND_FINALIZE_TIMEOUT` / `_INTERVAL` / `_STABLE` | finalize の settle 窓 / poll 間隔 / 終端安定回数 | `3` / `0.3` / `3` |
| `OE_SEND_SIGNAL_MISS` | oe-send: 未着候補（stage miss）検出時に rc4 へ昇格し手動フォールバックを表示（opt-in） | 無効（`0`） |
| `OE_DELEGATE_WAIT_SEC` | oe-delegate: 子 claude 起動待ち（秒） | `4` |
| `PARENT_TMUX_PANE` | oe-delegate が子へ渡す親ペイン（戻し用） | （自動） |
| `OE_JUMP_STATE_DIR` | oe-jump: `--record`/replay の state 置き場 | `~/.claude/state/oe-jump` |
| `OE_VIEW_ROOTS` | oe-view: allowlist 許可ルート（コロン区切り。`--from-link` 時に強制） | 各プロジェクトの `projects/*/docs` のみ（クリック境界を doc に限定。該当無しなら空＝fail-closed） |
| `OE_VIEW_STATE_DIR` | oe-view: viewer pane id の state 置き場 | `~/.claude/state/oe-view` |
| `OE_EVENT_DIR` | 活動ログ（#206）の置き場（`oe-events.jsonl`）。emit / oe-activity / oe-ack 共通 | `~/.claude/state` |
| `OE_EVENT_LOG` | 活動ログ emit の有効/無効（`0` で kill-switch） | 有効 |
| `OE_EVENT_PREVIEW_MAX` | message_sent の preview 切り詰め codepoint 数 | `100` |
| `OE_UNDELIVERED_WINDOW_SEC` | oe-undelivered: 報告未達とみなす時間窓 W（秒）。`--window` が優先 | `1800`（30分） |
| `OE_UNDELIVERED_NOW_EPOCH` | oe-undelivered: now（epoch 秒）の上書き。主にテストの age 決定論化用 | （`date +%s`） |
| `OE_VITALS_WINDOW_SEC` | oe-vitals: 拍動 staleness 窓 W（秒）。`--window` が優先 | `1800`（30分） |
| `OE_VITALS_CONTEXT_THRESHOLD` | oe-vitals: context% 閾値 T（0-100 整数）。`--threshold` が優先 | `85` |
| `OE_VITALS_NOW_EPOCH` | oe-vitals: now（epoch 秒）の上書き。主にテストの鮮度決定論化用 | （`date +%s`） |
| `OE_BOARD_FILE` | oe-vitals: 1人を見る走査で統括スコープ化に使う board（`現統括` pane を含む）の path。未設定なら scope 不能で no-op（`--all` は使わない） | （なし） |
| `OE_SELFCHECK_VITALS_MAX_AGE_SEC` | oe-selfcheck: `vitals-freshness` が ok とする最終走査の古さの上限（秒） | `2700` |
| `OE_SELFCHECK_BEAT_WINDOW_SEC` | oe-selfcheck: `pane-session-bridge` が数える sidecar の古さの上限（秒） | `86400` |
| `OE_SELFCHECK_BEAT_EMPTY_STREAK` | oe-selfcheck: `pane-session-bridge` が `broken` とする、新しい側から続けて pane が空の sidecar の件数。`0` や数でない値は既定に戻す | `5` |
| `OE_SELFCHECK_RECENT_SENDS` | oe-selfcheck: `hook-contract` が見る直近の nonce 付き送信の件数（宛先が codex の送信を除いて数える） | `20` |
| `OE_SELFCHECK_RECEIPT_GRACE_SEC` | oe-selfcheck: `hook-contract` が、受領印がまだ来ていないだけと見て数えない、送った直後の秒数 | `60` |
| `OE_SELFCHECK_RECEIPT_MISS_STREAK` | oe-selfcheck: `hook-contract` が `broken` とする、新しい側から続けて無印の送信の件数。`0` や数でない値は既定に戻す | `5` |
| `OE_LAUNCHCTL` | 見張りの job の再登録（`lib/launchd-job.sh`）が呼ぶ `launchctl`。試験だけが偽物を渡す。偽物のときは `HOME` が一時ディレクトリでなければ job を登録し直さない。絶対パスで渡す。symlink をたどった実体が無いときと、実体が `/bin/launchctl` のときも job を登録し直さない | `/bin/launchctl` |
| `OE_HEARTBEAT_DIR` | oe-vitals が読む sidecar dir（**producer PR-A と共有**の env ノブ） | `~/.claude/state/oe-heartbeat` |

本体エンジン側（`OE_POLL_INTERVAL` / `OE_CB_*` / `OE_TARGET_AI_*` / `OE_VERIFY_AI_*` 等）は [`../lib/constants.sh`](../lib/constants.sh) を参照。
