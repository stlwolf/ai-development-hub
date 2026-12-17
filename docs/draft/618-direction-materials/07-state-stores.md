# A7: engine がいま持っている状態の置き場と、1つの委譲を記録から復元できるか（#618 フェーズ3 の材料）

調べた対象は作業ツリーの `3625bcd` である。engine のコードは master の `486ce0f` と同じである（A1 の確かめ）。パスは、断りが無ければ `projects/orchestration-engine/` からの相対で書く。

## 結論

1. 状態の置き場を 28 か所数えた。委譲と統括に関わるものが 23 か所（`~/.claude/state/` に 11、統括のワークスペースの `.oe/` に 8、`oe run` の束に 3、git に 1）、周辺が 5 か所ある。git に入るのは knowledge の item だけである。
2. 正本と呼べる形（書き手が1つ・ロック・schema）を持つのは、lease（`oe-lease/<lease_id>.json`）と判断ボードの台帳（`board-ledger.jsonl`）の2つである。lease が持つのは「誰が座っているか」で、何を任せたか・どこまで進んだかは持たない。状態は `open` と `closed` だけである（`schemas/oe-lease.schema.json:17`）。
3. 活動ログの型は、#291 が書いた時点の3つから8つに増えた。完了・失敗・受け入れを表す型は、いまも1つも無い。#291 の指摘は、型の数を除いていまも当たっている。
4. (a)〜(f) のうち、機械だけで答えられるのは (a) の「誰に」と (b) の「始まったか・プロセスが生きているか」までである。(c) は子の申告（自由文と report の file）しか無く、機械の証拠は無い。(d) は「届いた・読んだ」の印まで、(e) は台帳を再生すれば出るが委譲の lease とつながらない、(f) は統括の死と文脈の残りだけを機械が判定する。
5. 研究ノートの最小の部品については、状態の正本は近いもの（lease と台帳）がある。期限つきの取得は lease が近いが、binding に期限と更新が無い。file による完了の判定は委譲の経路に無く、`oe run` の束に画面の印から作る近いものがあるだけである。
6. lease・session-title・台帳・`.oe/` の文書は tmux に依らない鍵で持つ。registry・pane-issue・活動ログの突き合わせ・席の宣言は、ペイン番号と tmux server の pid に依る。

## 置き場の表

「git」の列は、local が `~/.claude/state/` などの machine-local、対象外が `.gitignore` で外したもの（hub では `.gitignore:41,44-45`）、入るが追跡されるものを指す。

### machine-local（`~/.claude/state/` の下）

| # | パス | 何を表すか | 鍵 | 書く | 読む | schema・検査 | git | 同時に書く者への守り |
|---|---|---|---|---|---|---|---|---|
| 1 | `oe-lease/<lease_id>.json` | 統括と委譲1件の持ち場。generation・binding（pid・開始時刻・comm）・session_id・親の lease・退任の申告（`lib/lease.sh:15-21`） | lease_id（ULID） | `lib/lease.sh` だけ。呼ぶのは oe-delegate（`:419,492`）・oe-lease・oe-register・oe-handoff・oe-recover | oe-send と oe-jump（`lib/target-resolve.sh`）、oe-vitals `--all`、oe-tree `--lease`、oe-select | `schemas/oe-lease.schema.json`。書くときは JSON かだけを見る（`lease.sh:163`）。schema の検査はテストから（`tests/test_oe_delegate.sh:359` など） | local | lease ごとの mkdir のロックと epoch の比較（`lease.sh:30-35,136-157`）。session_id の登録は全 lease 共通のロック（`:305`） |
| 2 | `oe-delegate/<server_pid>_<pane>.json`（registry） | 子のペイン・label・workspace・親のペイン・agent（`lib/delegate-registry.sh:62-76`） | tmux server の pid とペイン | oe-delegate（`:482`）・oe-register（`:432`）・oe-recover（`:609,630`） | oe-list・oe-ident・oe-status・oe-select・oe-threads・引き継ぎの子の一覧（`lib/handoff-state.sh:122`）・活動ログの label | なし | local | 一時ファイルと mv。ロック無し。生きたペインに無い行を GC が消す（`delegate-registry.sh:268-`） |
| 3 | `oe-events.jsonl`（活動ログ） | 8 型の出来事（`schemas/oe-events.schema.json:18`） | 1行1件。from・to のペイン。lease_id は任意 | `lib/event-bus.sh` の emit（oe-delegate・oe-send・oe-report・oe-ack・oe-lease・oe-handoff・oe-recover）と hook `oe-prompt-receipt.sh` | oe-activity・oe-ack・oe-undelivered・oe-confirm・oe-selfcheck・oe-recover | schema はある。実行時の検査は無い（`scripts/` に検査の道具が無い） | local | 1行を O_APPEND で足す（`event-bus.sh:155`）。ロック無し |
| 4 | `oe-heartbeat/<session_id>.json`（床は `<lease_id>.json`） | 拍動。ts・context%・ペイン・server の pid・model（`canonical/claude/statusline/statusline-oe-heartbeat.sh:8-13`） | session_id（床は lease_id） | Claude は statusLine、Codex は hook `oe-heartbeat-hook.sh`（`canonical/hooks/codex.hooks.json:43`）、床は oe-delegate（`:507-508`） | oe-vitals・oe-tree・oe-threads・oe-selfcheck・`lib/heartbeat-resolve.sh`（lease からペインを引く） | コメントの契約だけ | local | 一時ファイルと rename（statusline `:37,118`）。古いものは `oe-lease gc` が消す（`lease.sh:1087-`） |
| 5 | `oe-receipt-diag.jsonl` | 受け手が取り込み印を書けなかった診断 | nonce | `canonical/hooks/scripts/oe-prompt-receipt.sh:59` | oe-confirm（`:165`。cannot-confirm の判定） | なし | local | 追記 |
| 6 | `session-title/<session_id>.json` | 統括のセッション名の要求 | session_id | `lib/session-title.sh`（oe-handoff take `:1330-1334`、oe-register `:117`） | hook `session-name.sh:64-74` | 形は1つ（format・request_id・name・requested_at） | local | 一時ファイルと mv（`session-title.sh:107-111`） |
| 7 | `session-branch/<session_id>` | 名付けに使った最後のブランチ | session_id | `session-name.sh:192-236` | 同じ hook | なし | local | 一時ファイルと mv |
| 8 | `pane-issue/<server_pid>_<pane>` | wt で切り替えたペインの issue | server の pid とペイン | `scripts/wt/wt-pane-issue.sh:43`（engine の外） | registry の label の引き方（`delegate-registry.sh:7-8`）、`session-name.sh:46` | なし | local | 24 時間触られないと消える（`wt-pane-issue.sh:60`） |
| 9 | `oe-confirm/`（seen・start-after・reports-state・latest.json） | 送信ごとの到達の走査の結果と、既知の report の file | nonce、report のパス | oe-confirm（`:164-173`） | oe-selfcheck（`:347`） | なし | local | mkdir のロック（`oe-confirm:243-262`） |
| 10 | `oe-undelivered/`（seen・start-after） | 知らせ済みのキー | 送信 | oe-undelivered（`:192-202`） | 同じ verb | なし | local | 追記。ロック無し |
| 11 | `oe-vitals/`（seen・blind-since・latest.json・reinstall-pending.json・installed-plist.sha256・install.lock） | 統括ごとの判定、拍動が見えなくなった時刻、job の再登録 | lease と generation | oe-vitals（`:323-327`）、`lib/launchd-job.sh:26-31` | oe-selfcheck（`:386`）、oe-handoff take | なし | local | 一時ファイルと mv（`oe-vitals:475,619`）。再登録だけ lockf（`launchd-job.sh:31`） |

### 統括のワークスペースの `.oe/`（作業層・`canonical/orchestration-spec/document-format.md:588-596`）

| # | パス | 何を表すか | 鍵 | 書く | 読む | schema・検査 | git | 守り |
|---|---|---|---|---|---|---|---|---|
| 12 | `brief-<topic>.md` | 委譲の書面。終端は step の ID と成果物のパスで書く決まり（`canonical/skills/delegate-task/SKILL.md:329`） | ファイル名（issue 番号） | 統括 | 子。oe-delegate はパスを kick の1行に入れる（`bin/oe-send:41`） | なし | 対象外 | なし |
| 13 | `report-<issue>.md`・`question-<issue>-<n>.json` | 子の報告と問い | ファイル名（issue 番号） | 子 | oe-confirm（`--reports` を渡したときだけ・`:446`）、oe-recover（時刻で絞る・`:701-708`）、統括 | なし | 対象外 | なし |
| 14 | `handoff.md`（引き継ぎ文書） | 交代の機械の節と人の節 | パス（退任の申告の handoff と比べる） | oe-handoff prepare（印のあいだ・`:498,601-646`） | oe-handoff start・take | ひな形（`templates/handoff.md.template`）と印の数の確かめ | 対象外 | 一時ファイルから置き換える |
| 15 | 席の宣言（markdown。パスは `--board` か `OE_BOARD_FILE`） | `現統括: %N` の行（`lib/seat.sh:3`） | ペイン番号 | oe-handoff take（`:1374`）、oe-recover（`:554`） | oe-vitals（1人を見る走査）、oe-handoff、oe-recover | `scripts/validate-board.sh`（知らせるだけで止めない・`:23-25`） | 対象外 | 前の値と比べてから書く（`seat.sh` の `<expect>`） |
| 16 | `board.json`・`board-merged.json`・`page-*.html`・`map-*.json` | 判断ボードのデータ（最後に出したページと次の直し） | カードの key・問いの番号 | 統括（`canonical/skills/judgment-board-flow/SKILL.md:91`）、`merge.py` | html-one-pager の `build.py`、`merge.py` | `build.py` の検査（`SKILL.md:72` の記述による） | 対象外 | `.oe/` への flock（`merge.py:22`、`boardlock.py:191-205`） |
| 17 | `board-ledger.jsonl`（台帳） | owner への問いの出来事。12 型（asked・published・collected・withdrawn など・`ledger.py:75-127`） | カードの key。issue は任意 | `ledger.py add`・`collect` | `ledger.py check`・`trace`、`merge.py latest-url` | 足す前に検証する（`ledger.py` の SCHEMA） | 対象外 | `.oe/` への flock（`ledger.py:20`） |
| 18 | `board-numbers.json` | 問いの番号のカウンタ（全統括で1つ） | — | `merge.py next-number`（`:568`） | 同じ | なし | 対象外 | flock（同上） |
| 19 | `supervisors/<名前>/`・`.supervisor-rename-<lease_id>.json`・`.renamed-to` | 名前のある統括の置き場（14・16・17 を同じ名前で持つ）と、名前の付け替えの記録・閉じた印 | 統括の名前、lease_id | `lib/supervisor-dir.sh`・`lib/supervisor-rename.sh` | lease を書く関数（`lease.sh:178-`）、交代と復帰の verb、判断ボードのスキル | なし | 対象外 | flock の fd 7 と fd 8（`supervisor-dir.sh:35,41`） |

### `oe run` の束と git

| # | パス | 何を表すか | 鍵 | 書く | 読む | schema・検査 | git | 守り |
|---|---|---|---|---|---|---|---|---|
| 20 | `audit/<session_id>.jsonl` | `oe run`・oe-review・oe-refute の監査。12 型（session_end・verification_completed など・`schemas/audit-log.schema.json`） | session_id と WezTerm のペイン | `lib/audit.sh:14` | oe-status | schema がある。実行時は state の値だけを見る（`audit.sh:17`） | 対象外 | 追記 |
| 21 | `state/<session_id>.state.json` | `oe run` の子の終わりの状態（success・partial・retryable_failure・blocked・protocol_error・timeout） | session_id | `lib/capture.sh:195-`（画面の `@@OE_` の印を読んでから書く） | oe-status・`lib/verify.sh:52` | `scripts/validate-session-state.sh`（oe-capture から） | 対象外 | 一時ファイルと mv |
| 22 | `/tmp/oe-<session_id>-envelope.json` | `oe run` の子へ渡す起動時の文脈 | session_id | `lib/envelope.sh:22` | 子 | `scripts/validate-envelope.sh` | local | なし |
| 23 | `<木>/knowledge/items/<ULID>.md`（木は3つ） | 知見の item | ULID | 人と LLM | `scripts/knowledge-list.sh` | `scripts/validate-knowledge.sh` | 入る | git |

周辺の5か所は次のとおりである。委譲の状態は持たない。

- `~/.claude/state/hook-firing/`（止める hook 3本の発火の tally。oe-hookfire が読む・`bin/oe-hookfire:54-57`）
- `~/.claude/state/oe-view/viewer-pane-id` と `~/.claude/state/oe-jump/last-target`（表示の覚え書き。中身はペイン番号）
- `~/Library/LaunchAgents/` の plist（oe-vitals は engine が登録し直す。oe-confirm は人が置く・A1）
- `~/.claude/projects/` の会話の記録（oe-selfcheck と `handoff-state.sh` が読むだけ）

## 1つの委譲を記録から復元できるか

| 問い | 読む置き場と項目 | 機械だけで | 足りないもの |
|---|---|---|---|
| (a) いま誰に何を任せているか | 誰に: 開いた lease のうち `kind=delegation` で `parent_lease_id` が自分のもの（#1）。registry の `parent_pane`（#2、いまの tmux server の分だけ）。何を: lease と registry の `label`（`#N` が多い）と `workspace` | 誰には答えられる。何をは label まで | brief のパスは lease・registry・`child_spawned` のどれにも入らない。kick の `message_sent` の preview（100 文字で切る・`event-bus.sh:276-278`）に残るだけである。委譲の lease を閉じるのは手で打つ `oe-lease close` だけで（呼び手は `bin/oe-lease:152,280` のみ）、開いた lease が「いま任せている」とは限らない |
| (b) 始まったか・動いているか・止まっているか | 始まった: `child_spawned`、`lease_bound`（spawn）、kick の nonce と同じ nonce の `prompt_received`（oe-confirm が received と判定）。生きている: binding の pid と開始時刻、拍動の ts | 始まったことと、プロセスが生きていることは答えられる | 作業中か待っているかの記録が無い。Claude の拍動は statusLine が 10 秒ごとにも書く（`claude.statusline.json:5`、statusline `:4`）ので、新しくても作業中とは言えない。`delegate-task/SKILL.md:325-329` は止まり方を機械で切り分けないと決めている |
| (c) 完了したか | 子の申告: 子から親への `message_sent`（型はほかの送信と同じ）と `.oe/report-<issue>.md`。oe-confirm は report の file の新規を知らせる（`--reports` を渡したときだけ） | 申告の有無は分かる。申告が完了かは文を読まないと分からない | 機械の証拠は無い。委譲の経路は `lib/verify.sh` を呼ばない（source するのは `bin/oe-run:23` だけ）。終端の成果物のパスは brief の本文にしか無い |
| (d) 完了を親が受け取ったか | `report_received`（oe-ack が打つ「読んだ」の印。ペインの組ごとの件数と最後の時刻・`bin/oe-ack:130-131`）、親のペインの `prompt_received`（取り込んだ） | 届いた・読んだまで | 「完了として受け入れた」を表す型が無い。受け取っても lease は閉じない。oe-recover は report の file を時刻で絞った「参考の一覧」しか出せない（`bin/oe-recover:694,708`） |
| (e) owner の判断待ちか | 台帳の `asked`（`stops`・`route`・任意の `issue`）から、`collected`・`cannot_judge`・`withdrawn` で閉じたものを引く。`published.open` に開いた key の一覧がある。子の問いは `.oe/question-<issue>-<n>.json` | 台帳に書いた問いなら、再生すれば出る | 台帳を読んで判定する verb は無い（`ledger.py:5` は判定も知らせもしないと書く）。問いと委譲の lease は、任意の issue 番号でしかつながらない。統括が台帳へ移す前の問いは file だけにある |
| (f) 失敗して人が要るか | 統括: oe-vitals `--all` の death・context・stale などの判定（#11）。子: oe-confirm のペインの消滅と unconfirmed、`delivery_held`、oe-undelivered（子から親への未達） | 統括の死は答えられる。子は「消えた・届かない」まで | oe-vitals `--all` は統括の lease しか見ない（`lease.sh:965-975` の `kind=="supervisor"`）。子のプロセスが消えたとき、完了か異常終了かは成果物で人が切り分ける（`delegate-task/SKILL.md:279`）。oe-confirm の job は人が置く |

### #291 の指摘をいまのコードで確かめ直した結果

- #291（2026-07-29）は、`oe-events` の型を `child_spawned`・`message_sent`・`report_received` の3つと書いた。いまは8つある（`schemas/oe-events.schema.json:18`）。足されたのは `prompt_received`（#299）・`supervisor_succession`（#390）・`lease_bound`（#577）・`supervisor_recovery` と `delivery_held`（#355）で、届いたか・誰か・交代と復帰を表す。
- 完了・失敗・受け入れの遷移を表す型は、8つの中に無い。`report_received` が持つのは `covers_count` と `covers_last_ts` だけで、step の ID や完了の種別は持たない（`event-bus.sh:330-358`）。`lease_bound` も閉じる出来事ではなく、`oe-lease close` は出来事を書かない（emit の呼び手を数えた結果、oe-lease が打つのは `lease_bound` だけ）。
- #291 が挙げたもう1つの穴（検証の層が委譲の経路に配線されていない）も残っている。`lib/verify.sh` を source するのは `bin/oe-run`（`:23`）だけで、`oe-delegate` には `verify` の語が1度も出ない。

## 研究ノートの最小の部品との対応

| 部品 | 判定 | いまあるもの | 違い |
|---|---|---|---|
| 状態の正本 | 近いものがある | lease は書き手が `lib/lease.sh` だけで、ロックと epoch の比較の中で書く（schema の description・`lease.sh:30-35`）。台帳は 12 型を検証してから flock の中で足す | lease の状態は `open`・`closed` と generation の `active`・`retired` だけで、作業の段（準備・実行中・確かめ中・人待ち・完了・失敗）が無い。task も終端の成果物のパスも持たない。委譲は registry と lease の両方に書いていて、移行が終わっていない（`bin/oe-delegate:412-419,482`）。台帳は owner への問いの正本で、作業の正本ではない |
| 期限つきの取得 | 近いものがある（期限と更新は無い） | lease の binding（`lease.sh:30-35`）。張り替えてよいのは、前の binding のプロセスが生きていないと確かめたときだけである | 生死はプロセスの有無で決め、時刻で切れない。binding に期限も更新も無い。期限があるのは退任の申告だけで、既定は2時間（`lease.sh:477`、schema `:60`）。拍動の鮮度の窓は読む側の判定で、取得を失効させない。取り方は oe-delegate が lease を作って子に渡す押し付けで、準備のできた作業を子が取りに行く口は無い。`oe_lease_claim`（`lease.sh:354`）は本人が binding と session_id を名乗る関数で、作業を取る関数ではない |
| file による完了の判定 | 委譲の経路には無い | `oe run` の束は、画面の `@@OE_EXIT` などの印を読んで `state/<sid>.state.json` に終わりの状態を書き、`verify.sh` が独立の確かめを走らせる（`lib/constants.sh:6-20`、`capture.sh:195-`）。委譲の経路は、子の report の file の新規を oe-confirm が知らせるだけである | `oe run` の判定は file でなく画面の印から始まり、WezTerm に依る。委譲の経路では、終端の成果物のパスを記録に持たず、それを確かめる verb も無い。`delegate-task/SKILL.md:208` は、完了前の照合の層（unmet-gate-check）が起動を保証しないと書く |

## 鍵がペイン番号や tmux に依るか

依っているもの:

- registry と pane-issue は `<server_pid>_<pane>` がファイル名で、GC も生きたペインの一覧で行う（`delegate-registry.sh:40-44,268-`）。
- 活動ログは from・to のペインを主に持つ。oe-ack・oe-undelivered・oe-activity はペインだけで突き合わせ、lease_id を1度も見ない（`grep -c lease_id` が3本とも 0）。oe-confirm も送信と印をペインで照らす（`:323-324`）。
- 席の宣言は `現統括: %N` のペイン番号である（`seat.sh:3`）。
- 拍動の sidecar はファイル名が session_id だが、中のペインと server の pid でペインを引く。lease からペインを引くのも、拍動と tmux とプロセスの照合を通す（`target-resolve.sh:17-18`）。
- oe-view と oe-jump の覚え書き、引き継ぎ文書の子の一覧（registry から引く・`handoff-state.sh:122-`）。
- 送る手段そのもの（tmux の send-keys・#577 の D10、A1）。
- `oe run` の state と audit は session_id が鍵だが、WezTerm のペイン番号を項目に持つ。

依っていないもの:

- lease は lease_id が鍵で、ペインと tmux server の pid を持たない（`oe-lease.schema.json:5`）。生死は pid と開始時刻で見る。
- session-title と session-branch は session_id、vitals の blind-since は lease と generation が鍵である。
- 判断ボードのデータ・台帳・番号は、カードの key と問いの番号と統括の名前で持つ。
- `.oe/` の brief・report・question・引き継ぎ文書は、ファイル名（issue 番号や統括の名前）で持つ。
- knowledge は ULID で持つ。

## 確かめていないこと

- テストは走らせていない。この環境の `~/.claude/state/` と owner の機械にある実際の記録も読んでいない。開いた委譲の lease が実際に溜まっているかは推測でしか言えない。
- `html-one-pager` の `build.py` は開いていない。#16 の検査は `judgment-board-flow/SKILL.md:72` の記述に頼っている。
- hub 以外のワークスペースで `.oe/` が git の対象外かは、それぞれの `.gitignore` 次第で、確かめていない（スキルは対象外の場所と書く・`SKILL.md:71`）。
- hook と statusLine が実際に発火して書くかは見ていない。拍動の更新の間隔は設定の値（10 秒）から読んだ。
- oe-vitals と oe-confirm の seen のキーの中身、oe-tree `--lease` の表示は、コードを流し読みしただけである。
- 置き場の数え方は私の分け方で、ロックのディレクトリ（`.lock`）や `cron.log` は親の置き場に含めた。
