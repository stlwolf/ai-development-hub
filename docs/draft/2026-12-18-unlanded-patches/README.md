# 夜の試しで作業ブランチに載せなかった修正（4本）

**結論: どれも owner の判断が要るので、作業ブランチには当てていない。cloud のコンテナが消えると worktree の commit も消えるので、patch として置いた。判断が済んだら、このディレクトリごと消す。**

4本とも、作業ブランチ `claude/lucid-volta-biptph` の先頭（`3fdc4f6`）に `git apply --check` で当たることを確かめた。当てるときは `git am <file>.patch` を使う（commit の本文と attribution が残る）。

| issue | ファイル | 載せなかった理由（別の文脈のレビュー） | 決めること |
|---|---|---|---|
| #431 | `431.patch` | WEZTERM_PANE が古いときに自動検出へ切り替えると、別の GUI で古い番号のペインを分割する経路が mock で再現した | ADR-002 を改めるか（ADR-008 は Proposed のまま） |
| #815 | `815.patch` | 手順どおりに使っても毎回案内が出て、案内に従うと label が上書きされる | 案内の出し方と、label を上書きしてよいか |
| #437 | `437.patch` | 詰め物で 64 KB を超えると、前は止めて後は通す形が12ある。どれも 64 KB 以下なら master がすでに通す前からの抜けだが、上限の値と、128 KB 超の `jq --arg` の上限・1 MiB までの所要・locale の数え方が残る | 上限の値と、heredoc の読み方の抜けを先に塞ぐか |
| #337 | `337.patch` | コードとテストは主張どおり。issue の下調べが owner の判断とした「#603 で registry ごと外すのを待つか」を先取りしている | #603 より先に塞ぐか。塞ぐなら、そのままマージしてよい |

経過と仮置きした判断は `docs/orchestration-engine/feedback/2026-12-18-overnight-autonomous-run.md` にある。
