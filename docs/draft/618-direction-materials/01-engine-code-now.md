# A1: コードと文書から見た engine のいまの姿（#618 フェーズ1）

調べた対象は master の `486ce0f`（2026-12-17）である。作業ツリーの HEAD（`3625bcd`）との差は、`docs/orchestration-engine/feedback/` の文書1本だけだった（`git diff --stat origin/master HEAD`）。

## 結論

1. engine は入口1本と verb 28本でできている。bin が 11,529 行、lib が 28 ファイルで 8,412 行、テストが 62 本で 22,999 行ある。bin と lib を足した 19,941 行のうち 34%（6,796 行）が「統括の交代と復帰・lease」の束で、verb 1本では `oe-handoff` の 1,925 行がいちばん大きい。
2. 直近2か月（2026-10-18 以降）に bin と lib は差し引き 8,051 行増えた。いまの量の 40% がこの期間に書かれている。増えた分の 62%（5,000 行）は交代と復帰・lease で、次が見張り（1,347 行）と委譲・送信（1,229 行）である。表示は 255 行、レビュー・SO は 47 行しか動いていない。
3. 同じ期間の commit 83 本を「いちばん行を動かした束」で数えると、判断ボードとページのスキル（html-one-pager・judgment-board-flow）が 25 本で最多になり、交代と復帰・lease が 12 本で続く。判断ボードは engine の verb ではなく、Python のスキル（本体 5,212 行とテスト 6,865 行）として育っている。
4. README が「本体のエンジン」と呼ぶ `oe run` の束は 2,111 行（11%）残っている。2026-07-07 以降、この束の bin と lib に入った変更は3件だけである（09-13 の `--help`、11-10 のファイルの移動、11-12 の 11 行）。cursor-agent に依存するのはこの束だけで、WezTerm のペイン操作に依存するのはこの束と `oe-view` だけである。
5. 動かす土台は tmux と jq で、bin と lib の 56 ファイルのうち 43 が jq を使う。統括は Claude Code に固定で、`CLAUDE_PID` が無いと `prepare`・`take`・`retire` のどれも止まる。子だけが `lib/agent.sh` を通して Claude と Codex を選べる。見張りは macOS の launchd と `wez notify` を前提にしている。
6. README は 2026-11-14 から更新が無い。lib の 6 本、`launchd/`、`templates/`、`oe-run` が構成の一覧に無く、`bin/oe` は「本体エンジン」と書かれたままである。その後に入った複数の統括（#671）・見張りの job の自動登録（#726）・名前の付け替え（#727）も載っていない。
7. decision は 34 件ある。engine の木にある 32 件のうち 16 件は 10-18 以降に書かれた。いまも方向を縛る決定は、送る手段を tmux の send-keys のままにすること（#577 の D10）、人が手で打つ工程を仕組みに入れないこと（#726）、見張りを session の外に置くこと（2026-09-11）である。
8. #618 の本文が候補に挙げた「1つのリポジトリに複数の統括を置くか」は、コードでは 12-07 と 12-14 に置ける形が入った。議論で問うのは「置くか」ではなく「入れた形を続けるか」になる。

## 数え方

- 行数は `wc -l projects/orchestration-engine/{bin,lib,tests}/*` で数えた。bin の合計 12,517 行から `bin/README.md` の 988 行を引いて 11,529 行とした。
- 束への割り振りは私の分類である。README の5つの面（`README.md:7-13`）を土台にし、面に出てこない verb は2行目の説明で割り振った。`oe-register` は登記と名前の付け替えを両方持つが、README に合わせて委譲の束に入れた。
- 作業ツリーは 51 commit の shallow clone で、2026-11-17 より前の履歴が無い（`git rev-parse --is-shallow-repository` が true）。頼まれた `git log --since=2026-10-18 …` は作業ツリーでは 30 行しか返らない。そこで master の全履歴（556 commit）を 作業用の一時の場所に別に clone して数えた（作業用の場所は消える）。作業ツリーの `.git` は触っていない。
- commit の束分けと月ごとの行数は、同じ場所の `scripts/classify2.py` と `scripts/monthly.py` で出した（`git log --numstat` をファイル名の規則で束に振る）。

## 束ごとの表

| 束 | verb | bin の行 | lib の行（本数） | テスト（本・行） | 入っている verb |
|---|---|---|---|---|---|
| 入口 | 1 | 169 | 0 | 2・322 | `oe`（`oe <verb>` を `oe-<verb>` へ exec する・`bin/oe:169`） |
| 委譲・送信・登記 | 7 | 1,670 | 1,698（6） | 12・3,057 | delegate 529、register 541、send 202、ack 194、kick 119、report 64、list 21 |
| 統括の交代と復帰・lease | 3 | 3,058 | 3,738（8） | 15・7,960 | handoff 1,925、recover 741、lease 392 |
| 見張り | 5 | 2,729 | 734（2） | 7・2,748 | vitals 859、confirm 621、undelivered 419、selfcheck 415、hookfire 415 |
| 表示（cockpit） | 8 | 2,528 | 221（1） | 8・3,020 | tree 814、threads 315、status 314、activity 288、view 276、jump 220、select 210、ident 91 |
| レビュー・SO | 3 | 1,112 | 173（1） | 4・1,233 | lane-explain 529、refute 303、review 280 |
| 本体（`oe run`） | 2 | 263 | 1,848（10） | 11・2,829 | run 149、capture 114。ほかに `tests/e2e_real_agent/` |
| 合計 | 29 | 11,529 | 8,412（28） | 59・21,169 | |

束の外にあるものは次のとおりである。

| 部品 | 置き場 | 量 | テスト |
|---|---|---|---|
| 判断ボードとページ | `canonical/skills/judgment-board-flow/`・`canonical/skills/html-one-pager/` | Python 5,212 行（`build.py` 3,164、`ledger.py` 1,028、`merge.py` 680、`boardlock.py` 340） | pytest 4 本・6,865 行 |
| knowledge の道具 | `scripts/knowledge-list.sh`（539）・`scripts/validate-knowledge.sh`（485） | 1,024 行。item は `docs/knowledge/items/` に 81 件 | 2 本・1,657 行 |
| 横断の検査 | `tests/test_home_unset.sh` | — | 1 本・173 行 |

- 28 verb のどれにも、名前を引くテストが1本以上ある（`grep -lE "oe-<verb>" tests/*.sh`）。`test_oe_<verb>.sh` という名前のテストを持つ verb は 21 本で、残る 7 本（capture・handoff・hookfire・lease・list・run・send）は別の名前のテストが受け持つ（`test_handoff_*.sh` 5 本、`test_lease*.sh` 4 本、`test_delegate_send.sh` など）。`oe-hookfire` の発火の検査は、engine の外の `tests/canonical/hooks/test_hook_firing.sh` にある。
- `canonical/` のスキル・ルール・hook の文に名前が出る verb は 27 本ある。そのうち 9 本（ack・activity・capture・ident・jump・kick・run・status・view）は、一覧を載せた `canonical/skills/orchestration-toolkit/SKILL.md` にしか出てこない。`lane-explain` はどこにも出ない。人が直接打つ表示の verb が多いので、これだけで「使われていない」とは言えない。

`bin/` のほかのフォルダは次のとおりである。

- `lib/`: source 専用の 28 本（sh が 27、Python が 1）。大きい順に `lease.sh` 1,118、`supervisor-rename.sh` 803、`verify.sh` 756、`supervisor-dir.sh` 737 と並ぶ。
- `schemas/`: JSON Schema が 7 件で 839 行ある。5 件（envelope・audit-log・session-state・exit-code-mapping・failure-taxonomy）は `oe run` のもので、残りは委譲の出来事（oe-events）と lease である。
- `launchd/`: plist のひな形が 2 件ある。`oe-vitals` の job は `lib/launchd-job.sh` が登録し直す（ひな形の冒頭にあるコメント）。`oe-confirm` の job は、人が sed で3か所を置き換えて置く手順のままである（`launchd/com.stlwolf.oe-confirm.plist.template:9-30`）。
- `templates/`: `handoff.md.template` の1件（50 行）。引き継ぎ文書のひな形で、機械が書く節と人が書く節に分かれている。
- `scripts/`: 検証の道具が 6 本（envelope・session-state・board・knowledge・lease の validate と knowledge-list）と、測定の道具（`measure-delivery-arrival.py`・`register-metrics/`）がある。

## 外の道具への依存

| 道具 | 委譲・送信 | 交代と復帰 | 見張り | 表示 | レビュー・SO | 本体（`oe run`） |
|---|---|---|---|---|---|---|
| tmux | 必須（split-window・send-keys・capture-pane） | 必須（list-panes・本人確認） | ペインの生死を読む | 必須 | 使わない | 使わない |
| WezTerm（`wez`） | 使わない | 使わない | 通知（`wez notify`） | `oe-view` だけ | 使わない | 必須（split・send・capture・kill） |
| Claude Code | 子の既定 | 必須 | 拍動を読む | 拍動を読む | so-compare 越し | 検証役の既定 |
| Codex | 子に選べる | 子の復帰だけ | hook の拍動 | — | so-compare 越し | スタブ |
| cursor-agent | — | — | — | — | — | 実装役の既定 |
| launchd | — | `take` が job を登録し直す | 常駐に必須 | — | — | — |
| そのほか | `gh`（`oe-kick`） | `git`・`gh`・`ps`・python3 | — | fzf・glow | so-compare・`git` | `git` |

出どころは次のとおりである（コメント行を除いた grep と、開いて読んだ行）。

- tmux: `bin/oe-delegate` の split-window と send-keys、`lib/delegate-send.sh` の send-keys 6 か所と capture-pane 3 か所、`lib/tmux-pane-identity.sh:85,98`（ペインの端末と前面のプロセスを `ps` で照らす）。レビュー・SO の3 verb と `oe run` の束には tmux の呼び出しが無い。
- WezTerm: `lib/spawn.sh:42,159,279`、`lib/capture.sh:48`、`lib/cleanup.sh:44`、`lib/verify.sh:372`、`lib/oe-viewer.sh:104-210`。通知は `bin/oe-vitals:519,564,850`・`bin/oe-confirm:464`・`bin/oe-undelivered:406` にある。見張りの job は PATH に jq と wez が無いと登録を止める（`lib/launchd-job.sh:233-234`）。
- cursor-agent: `lib/constants.sh:73`（実装役の既定）、`lib/spawn.sh:202-203`。検証役の既定は claude である（`lib/constants.sh:75`）。
- jq: bin と lib の sh 56 本のうち 43 本が使う。
- python3: `lib/supervisor-rename.sh:102` が必須にしている。`lib/supervisor-dir.sh:199` は、あれば使う。

### Claude 固有の口

| 口 | どこで使うか | 出どころ |
|---|---|---|
| 環境変数 `CLAUDE_PID`・`CLAUDE_CODE_SESSION_ID` | 自分が誰かを知る。統括の verb は無いと止まる | `lib/agent.sh:349-350`、`bin/oe-handoff:379-382,1142-1144,1484-1485`、`bin/oe-register:180-182` |
| `claude --resume` | 復帰を案内する1行 | `lib/agent.sh:391`。decision #355 は、これで同じ会話を開き直せることを前提にしている |
| statusLine の拍動 | `~/.claude/state/oe-heartbeat/<session_id>.json` を書く。見張り・表示・送る前の確かめが読む | `canonical/claude/statusline/statusline-oe-heartbeat.sh:2-13`、`lib/heartbeat-resolve.sh` |
| UserPromptSubmit の hook | 受け取りの印と、統括のセッション名 | `canonical/hooks/claude.hooks.json`（`session-name.sh`・`oe-prompt-receipt.sh`） |
| 対話の画面が持つ形 | 入力欄の記号 `❯` と補完の文で、送った1行が残っていないかを見る | `lib/agent.sh:326-334` |
| 権限のモード | `--permission-mode` を読み、`bypassPermissions` を elevated と見る | `lib/agent.sh:152,170,263-322` |
| 置き場 `~/.claude/state/` | lease・registry・出来事・拍動の置き場 | bin と lib の 20 本が参照する（`grep -lE '\.claude/state'`） |

- #618 の 11-10 のコメントは Claude 固有の口を4つと数えている。コードでは、表の下3行（画面が持つ形・権限のモード・置き場）も Claude の作りに寄っている。
- 子については、エージェントごとの差を `lib/agent.sh`（393 行）に集めてある（同 3-17 行）。Codex の拍動は hook が同じ形の sidecar を書く（`canonical/hooks/scripts/oe-heartbeat-hook.sh:3-7`）。
- 統括については、差し替える層が無い。`prepare`・`take`・`retire` は `CLAUDE_PID` が無いと止まる。`take` と `retire` は「後継の Claude Code の Bash から打ってください」と出す（`bin/oe-handoff:379-383,1142-1144,1484-1485`）。

## README との食い違い

README は `projects/orchestration-engine/README.md` を指す。最後の更新は 2026-11-14 の `f11432b` である（`git log -- projects/orchestration-engine/README.md`）。

1. 49 行は `bin/oe` を「本体エンジン」と書く。いまの `bin/oe` は入口で（`bin/oe:2`）、本体は `bin/oe-run` に移っている。構成の一覧（46〜120 行）に `oe-run` の行が無い。
2. 130 行は本体を「wez + `claude -p`」と書く。既定の実装役は cursor-agent である（`lib/constants.sh:73`）。202 行は cursor-agent と書いていて、README の中でも割れている（#618 の 12-07 のコメントで既出）。
3. 5〜13 行の「5つの面」に、10 verb が出てこない（ack・capture・hookfire・ident・jump・lane-explain・report・select・selfcheck・view）。判断ボードと knowledge も面に無い。decision #538 の決定1 は、判断ボードのスキルを engine の部品として扱うと決めている。
4. 77〜99 行の lib の一覧に 6 本が無い。`agent.sh`（11-14 に追加）、`session-title.sh`（11-08）、`supervisor-dir.sh`（12-07）、`launchd-job.sh`（12-09）、`supervisor-rename.sh` と `supervisor_rename_files.py`（12-14）である。`launchd/` と `templates/` も構成に無い。
5. 72 行と 76 行は見張りを「cron 可」と書く。`oe-vitals` は launchd の job が `--all` で動かし、job は engine が登録し直す（`bin/oe-vitals:2,6-7`）。README に launchd の語は1度も出ない（`grep -n -i launchd` が 0 件）。
6. 3 行は「Claude Code・Cursor・Codex」を並べる。委譲の子に選べるのは claude と codex だけで（`lib/agent.sh:24`）、Cursor は `oe run` の中にしか無い。統括は Claude だけである。
7. 3 行は「Bash + jq の CLI 群」と書く。lib には Python が1本あり（`lib/supervisor_rename_files.py`・326 行）、判断ボードのスキルは Python である。
8. 17〜21 行の「目的」は「構造化ドキュメントのルーティングエンジン」「中間層（通信プロトコル、設計中）」のままで、3 行の説明と合っていない。
9. 12 行の「#577 で移行中」は、いまも正しい。委譲と登記は registry と lease の両方に書いている（`bin/oe-delegate:32,412`、`bin/oe-register:50`）。移行は終わっていない。

## decision の一覧と、方向を縛っている決定

engine の木（`projects/orchestration-engine/docs/decisions/`）に 32 件、`docs/orchestration-engine/decisions/` に 2 件ある。status は stable が 21、accepted が 12、draft が 1 である（`grep -h -m1 '^status:'`）。下の一覧は題と status だけを読んで束に振った。

| 月 | 件 | ファイル名（`decision-` より後ろ）と束 |
|---|---|---|
| 2026-03〜04 | 2 | `quality-gate-skip-prevention`・`no-promote-master-push-ban`（どちらもフロー。`docs/orchestration-engine/` の側） |
| 2026-05 | 5 | `cleanup-strategy`・`issue-20-phase-convergence`・`permission-separation-mvp`・`verification-gate-design`・`reviewer-output-file-redirect`（すべて `oe run`） |
| 2026-06 | 3 | `188-identity-unification`（`oe run` と委譲の境目）・`206-activity-log-self-contained-events`（委譲）・`114-clean-output-channel`（`oe run`） |
| 2026-07 | 6 | `92-commit-range-verify-inputs`（`oe run`）・`206A-report-received-ack`（委譲）・`238-239-succession-watchdog-lean-arch`（交代・見張り）・`238-board-schema`（交代・draft）・`spawn-permission-handshake`（委譲）・`episode-layer-read-write-contract`（文書） |
| 2026-09 | 1 | `watchdog-outside-session`（見張り） |
| 2026-10 | 5 | `411-branch-promotion-in-same-pr`・`391-post-approval-plan-change-classes`（フロー）・`466-page-lifecycle-in-flow`・`538-judgment-board-flow`・`545-conversation-exception-condition`（判断ボード） |
| 2026-11 | 6 | `577-record-identity-key`・`355-supervisor-recovery`・`576-supervisor-session-name`（交代と復帰）・`605-single-entry-command`（入口）・`562-codex-child-launch`（委譲）・`509-oe-view-viewer-identity`（表示） |
| 2026-12 | 6 | `671-multi-supervisor`・`710-take-retire-declaration`・`727-supervisor-rename`（交代と復帰）・`726-vitals-single-job`（見張り）・`755-cannot-judge-choice`（判断ボード）・`767-brief-terminal-from-start`（委譲） |

いまも方向を縛っていると読んだ決定は次の 10 項目（11 ファイル）である。「決定」の節を開いて読んだ。選んだのは私の判断である。

1. `2026-11-06-decision-577-record-identity-key.md`: 統括と子が誰かは `lease_id` と `generation` の記録で持ち、ペインは観測する属性にする（D1・D3）。送る手段は tmux の send-keys のままにし、Claude Code に頼るのは文書化された環境変数だけにする（D10）。
2. `2026-12-08-decision-726-vitals-single-job.md`: engine は、明示の指定が無い限り、人が手でコマンドを打つ工程を仕組みに入れない（決定1）。見張りは1本の launchd の job が全員を見る。
3. `2026-09-11-decision-watchdog-outside-session.md`: 常駐の見張りは session の外（launchd）に置き、見張りの沈黙は別の主体が検知する。誰がいつ検査を走らせて誰が読むかは閉じていない（決定4）。
4. `2026-07-09-decision-238-239-succession-watchdog-lean-arch.md`: 拍動の書き手を statusLine の副作用にし、1ファイルの sidecar に刻む。新しい状態を作らない方針は #577 で一部覆された（`superseded_by`）。
5. `2026-12-04-decision-671-multi-supervisor.md`: 同じワークスペースの統括は名前で分け、文書は `.oe/supervisors/<名前>/` に置く。判断ボードは、出し直す統括が全員分を1枚に合わせる（決定4・7）。
6. `2026-11-08-decision-355-supervisor-recovery.md`: 応答しない統括は同じ会話を resume し、binding を張り替える。generation は進めない。
7. `2026-11-13-decision-562-codex-child-launch.md`: Codex の子には、権限と約束ごとを起こす1行で持ち込む。安全の考え方は「子は親と同じだけ信頼する」で、sandbox を境界にしない（63 行）。
8. `2026-11-10-decision-605-single-entry-command.md`: 入口は `oe` の1本にし、verb は `oe-<verb>` のファイルを平らに並べる。入口の側で束ねる層は作らない。
9. `2026-10-24-decision-466-page-lifecycle-in-flow.md` と `2026-10-25-decision-538-judgment-board-flow.md`: owner への問いは統括ごとに1枚の判断ボードで受け、ページを出すのは統括だけにする。判断ボードのスキルは engine の部品として扱う。
10. `2026-06-19-decision-188-identity-unification.md`: `oe run`（WezTerm のペイン）と委譲（tmux のペイン）は別の層にあり、identity を統一しない。engine の session-state を委譲へ広げない（DJ-188-1・2）。

- `2026-11-08-decision-576-supervisor-session-name.md` の決定2 は、hook と engine の約束を `~/.claude/state/session-title/<session_id>.json` の形1つに絞っている。#618 の 11-09 のコメントは、境目をまたぐ hook を2本挙げて置き場を問うている。そのうち `session-name.sh` には、hook は記録の形だけを知るという決定がすでにある。
- 推測: 1・5・6・9 は「長く生きる統括が子へ送る」いまの形を前提にした決定である。#618 の 11-26 のコメントの案2 や案3 を選ぶなら、この4件を見直すことになる。

## 直近2か月の投資先

`git log --since=2026-10-18 -- projects/orchestration-engine canonical/skills` は、全履歴の clone で 83 本を返す（engine に触れた commit が 63 本、skills に触れた commit が 47 本）。同じ期間の master 全体は 113 本である。

| 束 | 触れた commit | 主な束として数えた commit | 増えた行／減った行（テストを含む） | bin と lib だけの差し引き |
|---|---|---|---|---|
| 判断ボードとページ（スキル2つ） | 28 | 25 | +16,895／−985 | — |
| 交代と復帰・lease | 19 | 12 | +11,593／−669 | +5,000 |
| 見張り | 16 | 7 | +2,881／−355 | +1,347 |
| 委譲・送信 | 19 | 6 | +2,593／−195 | +1,229 |
| 表示 | 12 | 4 | +970／−380 | +255 |
| knowledge の道具 | 6 | 4 | +143／−21 | — |
| レビュー・SO（verb） | 3 | 2 | +210／−39 | +47 |
| 入口 | 3 | 1 | +528／−145 | +19 |
| 本体（`oe run`） | 3 | 1 | +252／−20 | +154 |
| 委譲のスキル・レビューのスキル | 11・4 | 1・1 | +85／−60・+44／−32 | — |
| 束のコードに触れない commit | — | 19 | — | — |

- 「主な束」は、その commit で行をいちばん多く動かした束である。1 commit を1束に数えるので、列の合計は 83 になる。
- 本体（`oe run`）の +154 のうち 149 行は、#605 で `bin/oe` の中身を `bin/oe-run` へ移した分である（`git show 656ef11 --numstat`）。
- 同じ 83 本のうち 35 本が engine の文書（decisions・plans・episodes・discussions）に触れ、15,779 行を足した。bin と lib に足した行（9,041 行）より多い。knowledge の item には 36 本が触れている。

### コードの量がどう動いたか

bin（README を除く）と lib の、月ごとの増減である（`scripts/monthly.py`。累計の 19,941 行は `wc -l` の合計と一致した）。

| 月 | bin・lib・tests に触れた commit | bin と lib の差し引き | 累計 | テストに足した行 |
|---|---|---|---|---|
| 2026-05 | 5 | +1,669 | 1,669 | +3,205 |
| 2026-06 | 22 | +3,272 | 4,941 | +3,350 |
| 2026-07 | 24 | +2,196 | 7,137 | +4,168 |
| 2026-08 | 10 | +1,464 | 8,601 | +1,548 |
| 2026-09 | 15 | +3,278 | 11,879 | +5,832 |
| 2026-10 | 13 | +103 | 11,982 | +1,417 |
| 2026-11 | 29 | +3,460 | 15,442 | +4,491 |
| 2026-12（17日まで） | 7 | +4,499 | 19,941 | +5,261 |

- 10 月は bin と lib がほぼ止まった（+103）。10-20 から 10-29 の commit のうち 8 本は、html-one-pager と judgment-board-flow を題に持つ。11 月に lease の移行（#577）で戻り、12 月は 17 日までで月ごとの最多になった。12 月は commit 7 本で 4,499 行なので、1本あたりが大きい。
- 8 か月のあいだ、bin と lib が差し引きで減った月は無い。

## 確かめていないこと

- テストは走らせていない。有無と行数だけを見た。この環境には tmux・jq・shellcheck・claude があり、wez・codex・cursor-agent・launchctl・fzf・glow が無い（`command -v`）。
- 実際の使われ方は見ていない。作業ツリーの `audit/` と `state/` は空で、owner の機械にある記録はこの環境から読めない。verb が呼ばれているかは、スキルの文に名前が出るかでしか見ていない。
- この環境の `~/.claude/state/oe-heartbeat/` に sidecar が 3 件ある。ペインが `%9`、tmux server の pid が `9999`、`floor` が true で、2026-12-17 の 17:58〜18:08（UTC）に書かれている。書き手は `bin/oe-delegate:507-508` である。推測: 今夜ほかの子が走らせたテストが、置き場を差し替えずに本物の置き場へ書いた。どのテストかは突き止めていない。
- decision 34 件のうち、「決定」の節を開いたのは 15 件である（上に挙げた 11 ファイルと、#576・#710・#206・spawn-permission-handshake）。残りの 19 件は題と status だけを読んだ。
- 外の道具に関する表は、コメント行を除いた grep から作った。文字列に含まれる語を拾っている所がありうる。表の「必須」は、呼び出しの行があることを指し、無いと止まることまでは確かめていない。
- commit の束分けは、ファイル名の規則による。複数の束にまたがる commit（#700・#729・#759 など）は、行の多い束に寄せた。
- `bin/README.md`（988 行）と各 verb の引数の照合はしていない。
- #609（1本のコマンドでの復帰と、世代0 から始める扱い）がコードのどこまで入っているかは見ていない。
- 引き継ぎ文書や board など、統括が手元に持つ作業層（`.oe/`）は見ていない。
