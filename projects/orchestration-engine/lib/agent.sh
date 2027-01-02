# shellcheck shell=bash
# shellcheck disable=SC2034  # OE_AGENT_* は source した側が読む
# agent.sh — 委譲の子として起こすエージェント（claude / codex）ごとの差を1か所に置く（#562・source 専用）
#
# engine の中でエージェントごとに変わるものは、ここだけが持つ:
#   - 名前の集合と既定（oe_agent_valid / OE_AGENT_DEFAULT）
#   - lease の binding で許すコマンド名（oe_agent_comm_allowed・basename の完全一致）
#   - 起こすときの既定の引数（oe_agent_default_args）と、利用者の引数が承認のモードを指定しているか
#     （oe_agent_has_mode_override・指定があれば既定の承認の引数を外す）
#   - 権限のモードの読み方と elevated の判定（oe_agent_permission_mode / oe_agent_mode_is_elevated）と、
#     承認なしで渡してよい利用者の引数の一覧（oe_agent_unlisted_args）
#   - Codex に持ち込む developer の指示の本文（OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS）
#   - Codex の子の sandbox に渡す書ける場所と tmux のソケット（oe_agent_codex_sandbox_args）
#   - 起動の直後に出る確認の画面の文言（OE_AGENT_CODEX_TRUST_PROMPT）
#   - 入力欄の行頭の記号と空の入力欄の補完の文（oe_agent_prompt_chars / oe_agent_placeholder_re）
#   - 送る側の finalize の既定（oe_agent_finalize_default）
#   - 自分のプロセスと会話の ID の読み方（oe_agent_self）
#   - 復帰の案内の1行（oe_agent_resume_hint）
#   - oe run の子が終了コード 1 で終わったときの分類（oe_agent_exit1_state）
# hook のスクリプト・配布物・表示は寄っていない（plan の DJ-1）。
#
# bash 3.2 と 5 の両方で動く形で書く（連想配列・${var,,} を使わない）。

OE_AGENT_DEFAULT="claude"
# 許す名前（空白区切り）。値は CLI の実行ファイルの名前そのもの。
OE_AGENTS="claude codex"
# lease の binding で許すコマンド名（basename の完全一致・plan の DJ-5）。
OE_AGENT_COMMS="claude codex"

# Codex の子に持ち込む developer の指示（plan の DJ-4）。1行・二重引用符と改行を含めない（TOML の文字列として
# -c developer_instructions="…" に収めるため）。報告の返し方と問いの書き方も engine の約束ごととしてここに集める。
OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS='文末の [oe:<26文字>] は配送の受領印で、依頼の一部ではない。写さず、コマンドに含めない。委譲の書面で頼まれた作業についてだけ、親へ oe send --to-parent で報告する。書面を受け取っていない会話は報告しない。判断を求める問いはファイルに書いて送り、対話の選択肢は使わない。委譲の書面（brief）の固定節に従う。oe は、ほかのコマンドとつながず、それだけで1つのコマンドとして実行する。'

# Codex が新しい workspace を初めて開くときに出す確認の画面の、最初の行の文言（0.167.1 と 0.167.2 の実機）。
# バージョンが変われば効かなくなるので、ここに置いて README に書く。
OE_AGENT_CODEX_TRUST_PROMPT='Trust this folder?'

# oe_agent_codex_main_worktree <workspace> — workspace のもとのリポジトリ（main の作業ツリー）の絶対パスを出す。
#   worktree なら git の共通ディレクトリ（.git）の親、ふつうのリポジトリなら自分のルート。git でなければ 1。
oe_agent_codex_main_worktree() {
  local ws="${1:-}" common
  [ -n "$ws" ] || return 1
  common="$(git -C "$ws" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  [ -n "$common" ] || return 1
  case "$common" in */.git) printf '%s' "${common%/.git}" ;; *) printf '%s' "$(cd "$common/.." 2>/dev/null && pwd -P)" ;; esac
}

# oe_agent_codex_trusted <path> [<config.toml>] — その path を owner が Codex で信頼済みか（config.toml を読むだけ・書かない）。
#   [projects."<path>"] の表に trust_level = "trusted" があれば 0。無ければ 1。config.toml が読めなければ 2（owner の答え Q113・#562）。
oe_agent_codex_trusted() {
  local path="${1:-}" conf="${2:-${CODEX_HOME:-${HOME:-}/.codex}/config.toml}"
  [ -n "$path" ] || return 1
  [ -r "$conf" ] || return 2
  awk -v want="[projects.\"${path}\"]" '
    $0 == want { inside = 1; next }
    /^\[/ { inside = 0 }
    inside && $0 ~ /^[[:space:]]*trust_level[[:space:]]*=[[:space:]]*"trusted"[[:space:]]*$/ { found = 1; exit }
    END { exit (found ? 0 : 1) }' "$conf"
}

# oe_agent_codex_caller_source — 現在の thread の session_meta.source を返す。
# 通常形とロールバックした形を読む。同じ thread の記録が複数あるときは、ID と source が一致する場合だけ採る。
# rc: 1 ID が無い / 3 記録が無い・ID が不正 / 4 記録を読めない・メタデータが一致しない。
oe_agent_codex_caller_source() {
  local id="${CODEX_THREAD_ID:-}" home f candidate src="" skipped_zstd=0
  [ -n "$id" ] || return 1
  case "$id" in *[!A-Za-z0-9-]*) return 3 ;; esac
  home="${CODEX_HOME:-${HOME:-}/.codex}"
  [ -d "${home}/sessions" ] || return 3
  while IFS= read -r -d '' f; do
    case "$f" in
      *.zst)
        # 同じ記録の平文があればそちらを読む。圧縮されているときだけ zstd が要る。
        [ ! -f "${f%.zst}" ] || continue
        if ! command -v zstd >/dev/null 2>&1; then
          skipped_zstd=1
          continue
        fi
        ;;
    esac
    [ -r "$f" ] || return 4
    # 展開・読み込みは 1 MiB まで。head が上限で閉じたときの SIGPIPE は許す。
    candidate="$(
      (
        if [[ "$f" == *.zst ]]; then
          (zstd -dc -- "$f" 2>/dev/null || true) | head -c 1048576
        else
          head -c 1048576 "$f"
        fi
      ) | sed -n '1p' |
        jq -r --arg id "$id" 'select(.type == "session_meta" and .payload.id == $id)
          | .payload.source | if type == "object" then "subagent" elif type == "string" then . else empty end' 2>/dev/null
    )" || return 4
    [ -n "$candidate" ] || return 4
    [ -z "$src" ] || [ "$src" = "$candidate" ] || return 4
    src="$candidate"
  done < <(find -L "${home}/sessions" -type f \
    \( -name "rollout-*-${id}.jsonl" -o -name "rollout-*-${id}_*.jsonl" \
       -o -name "rollout-*-${id}.jsonl.zst" -o -name "rollout-*-${id}_*.jsonl.zst" \) -print0 2>/dev/null)
  if [ -z "$src" ]; then
    [ "$skipped_zstd" -eq 0 ] || return 4
    return 3
  fi
  printf '%s' "$src"
}

# --- 名前 ---
oe_agent_valid() {
  local a="${1:-}" x
  [ -n "$a" ] || return 1
  for x in $OE_AGENTS; do [ "$x" = "$a" ] && return 0; done
  return 1
}

# oe_agent_comm_allowed <comm> — ペインの前面のプロセスのコマンド名（basename）が許す名前の集合にあるか。
oe_agent_comm_allowed() {
  local c="${1:-}" x
  c="${c##*/}"
  [ -n "$c" ] || return 1
  for x in $OE_AGENT_COMMS; do [ "$x" = "$c" ] && return 0; done
  return 1
}

# --- 起こすときの引数 ---
# _oe_agent_codex_norm <args...> — Codex の CLI が受け付ける値つきの選択肢の書き方を、選択肢と値の2語に分けて
#   _OE_AGENT_CODEX_NARGS に入れる（レビューの指摘・#562）。-cKEY=V / -c=KEY=V / --config=KEY=V は -c|--config と KEY=V に、
#   -sV / -s=V / --sandbox=V と -aV / -a=V / --ask-for-approval=V も同じく分ける。ほかの引数はそのまま。
_OE_AGENT_CODEX_NARGS=()
_oe_agent_codex_norm() {
  local a
  _OE_AGENT_CODEX_NARGS=()
  for a in "$@"; do
    case "$a" in
      --config=*) _OE_AGENT_CODEX_NARGS+=("--config" "${a#--config=}") ;;
      --sandbox=*) _OE_AGENT_CODEX_NARGS+=("--sandbox" "${a#--sandbox=}") ;;
      --ask-for-approval=*) _OE_AGENT_CODEX_NARGS+=("--ask-for-approval" "${a#--ask-for-approval=}") ;;
      -c=*|-s=*|-a=*) _OE_AGENT_CODEX_NARGS+=("${a%%=*}" "${a#-?=}") ;;
      -c?*|-s?*|-a?*) _OE_AGENT_CODEX_NARGS+=("${a:0:2}" "${a:2}") ;;
      *) _OE_AGENT_CODEX_NARGS+=("$a") ;;
    esac
  done
}

# _oe_agent_kv_key <KEY=V> — -c の値から鍵を出す。Codex は最初の = で分けて鍵の前後の空白を落とすので、同じに読む。
_oe_agent_kv_key() {
  local k="${1%%=*}"
  while :; do case "$k" in [[:space:]]*) k="${k#?}" ;; *) break ;; esac; done
  while :; do case "$k" in *[[:space:]]) k="${k%?}" ;; *) break ;; esac; done
  printf '%s' "$k"
}

# _oe_agent_kv_val <KEY=V> — -c の値から値を出す。前後の空白と、TOML の文字列の引用符（"…" / '…'）を外す。
_oe_agent_kv_val() {
  local v="${1#*=}"
  while :; do case "$v" in [[:space:]]*) v="${v#?}" ;; *) break ;; esac; done
  while :; do case "$v" in *[[:space:]]) v="${v%?}" ;; *) break ;; esac; done
  v="${v#\"}"; v="${v%\"}"; v="${v#\'}"; v="${v%\'}"
  printf '%s' "$v"
}

# oe_agent_has_mode_override <agent> <args...> — 利用者の引数が承認のモードを指定しているか（0 なら指定あり）。
#   codex: -a / --ask-for-approval / -s / --sandbox / --approve-for-me / --dangerously-bypass-approvals-and-sandbox / --yolo
#   claude: --permission-mode / --dangerously-skip-permissions
oe_agent_has_mode_override() {
  local agent="${1:-}"; shift
  local a prev="" key
  if [ "$agent" = "codex" ]; then _oe_agent_codex_norm "$@"; set -- ${_OE_AGENT_CODEX_NARGS[@]+"${_OE_AGENT_CODEX_NARGS[@]}"}; fi
  for a in "$@"; do
    case "$agent" in
      codex)
        case "$a" in
          -a|--ask-for-approval|-s|--sandbox|--approve-for-me|--dangerously-bypass-approvals-and-sandbox|--yolo) return 0 ;;
        esac
        # -c <key>=<value> / --config <key>=<value> で承認のモードを設定の鍵で指定する形（実装SO の指摘）
        if [ "$prev" = "-c" ] || [ "$prev" = "--config" ]; then
          key="$(_oe_agent_kv_key "$a")"
          case "$key" in sandbox_mode|approval_policy|approvals_reviewer) return 0 ;; esac
        fi ;;
      *)
        case "$a" in
          --permission-mode|--permission-mode=*|--dangerously-skip-permissions) return 0 ;;
        esac ;;
    esac
    prev="$a"
  done
  return 1
}

# oe_agent_default_args <agent> <args...> — 起こすときに利用者の引数の前に置く既定の引数を1行1つで出す。
#   claude: 無し（Claude の子の1行は今までと同じ・受入 A-1）。
#   codex: --no-daemon と -c check_for_update_on_startup=false は常に。承認の既定（--approve-for-me）は、
#          利用者の引数がモードを指定していないときだけ（--approve-for-me は -s・-a・bypass と同時に指定できない）。
#          developer の指示（-c developer_instructions=…）は常に。
oe_agent_default_args() {
  local agent="${1:-}"; shift
  case "$agent" in
    codex)
      printf '%s\n' '--no-daemon' '-c' 'check_for_update_on_startup=false'
      if ! oe_agent_has_mode_override codex "$@"; then
        printf '%s\n' '--approve-for-me'
      fi
      printf '%s\n' '-c' "developer_instructions=\"${OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS}\""
      ;;
    *) : ;;
  esac
}

# _oe_agent_realdir <dir> — ディレクトリの実体のパス（symlink を解いた形・/tmp は /private/tmp）を出す。無ければ 1。
_oe_agent_realdir() { [ -d "${1:-}" ] || return 1; (CDPATH='' cd "$1" 2>/dev/null && pwd -P); }

# oe_agent_codex_user_sets_network <args...> — 利用者の引数が Codex のネットワークの設定（sandbox_workspace_write.network_access・
#   features.network_proxy・sandbox_workspace_write 全体・sandbox_permissions）を -c / --config で指定しているか（0 なら指定あり）。
oe_agent_codex_user_sets_network() {
  local a prev="" key
  _oe_agent_codex_norm "$@"; set -- ${_OE_AGENT_CODEX_NARGS[@]+"${_OE_AGENT_CODEX_NARGS[@]}"}
  for a in "$@"; do
    if [ "$prev" = "-c" ] || [ "$prev" = "--config" ]; then
      key="$(_oe_agent_kv_key "$a")"
      case "$key" in
        sandbox_workspace_write|sandbox_workspace_write.network_access|features|features.network_proxy|features.network_proxy.*|sandbox_permissions) return 0 ;;
      esac
    fi
    prev="$a"
  done
  return 1
}

# oe_agent_codex_sandbox_args <workspace> [<利用者の引数...>] — Codex の子の sandbox（workspace-write）に、そのセッションにだけ渡す権限を
#   1行1つで出す（plan の H10・owner の答え Q118）。owner の設定には書かない。
#   - 書ける場所（--add-dir）: 本体の .git（git の共通ディレクトリ）と worktree の gitdir（本体と同じなら1つ）と
#     engine の状態の置き場（~/.claude/state）。どれも実体のパスで渡す（sandbox は .git を既定で読み取り専用にし、
#     worktree は index を gitdir に、objects を共通の .git に書くので両方が要る）。
#   - tmux のソケット: network_access と network_proxy と unix_sockets の3つ。プロキシに宛先を足さないので、
#     外への通信は閉じたまま、挙げたソケットにだけつなげる（実機・0.167.2）。
#   git でない workspace では git の分を、tmux の外（ソケットを引けない）では tmux の分を出さない。
#   2つ目からの引数は利用者の引数（--agent-arg）で、ネットワークの設定に触れていれば tmux の分を出さない。
#   差し替え用の環境変数（テスト用）: OE_AGENT_CODEX_STATE_DIR（状態の置き場）・OE_AGENT_CODEX_TMUX_SOCKET（ソケットのパス）
oe_agent_codex_sandbox_args() {
  local ws="${1:-}" common gitdir state sock sdir esc
  shift || true
  if [ -n "$ws" ]; then
    common="$(git -C "$ws" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || common=""
    gitdir="$(git -C "$ws" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || gitdir=""
    common="$(_oe_agent_realdir "$common")" || common=""
    gitdir="$(_oe_agent_realdir "$gitdir")" || gitdir=""
    if [ -n "$common" ]; then printf '%s\n' '--add-dir' "$common"; fi
    if [ -n "$gitdir" ] && [ "$gitdir" != "$common" ]; then printf '%s\n' '--add-dir' "$gitdir"; fi
  fi
  state="$(_oe_agent_realdir "${OE_AGENT_CODEX_STATE_DIR:-${HOME:-}/.claude/state}")" || state=""
  if [ -n "$state" ]; then printf '%s\n' '--add-dir' "$state"; fi
  # 利用者の引数（残りの引数）がネットワークの設定に触れていたら、ネットワークの3つは出さない。engine の
  # network_access=true だけが残って、利用者がプロキシを外すと外への通信が全部開くのを防ぐ（実装SO の指摘）。
  if oe_agent_codex_user_sets_network "$@"; then return 0; fi
  sock="${OE_AGENT_CODEX_TMUX_SOCKET:-}"
  if [ -z "$sock" ] && [ -n "${TMUX:-}" ]; then
    sock="$(tmux display-message -p '#{socket_path}' 2>/dev/null)" || sock=""
  fi
  if [ -n "$sock" ]; then
    sdir="$(_oe_agent_realdir "$(dirname "$sock")")" || sdir=""
    if [ -n "$sdir" ]; then
      sock="${sdir}/$(basename "$sock")"
      # TOML の基本文字列に埋めるので、\ と " を逃がす。制御文字を含むパスは渡さない（実装SO の指摘）。
      case "$sock" in *[[:cntrl:]]*) return 0 ;; esac
      esc="$(printf '%s' "$sock" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
      printf '%s\n' '-c' 'sandbox_workspace_write.network_access=true' '-c' 'features.network_proxy.enabled=true' \
        '-c' "features.network_proxy.unix_sockets={\"${esc}\"=\"allow\"}"
    fi
  fi
}

# oe_agent_permission_mode <agent> <args...> — 子の実効の権限のモードの名前を出す（承認パッケージと監査の表示用）。
#   claude: default / <--permission-mode の値> / bypassPermissions（--dangerously-skip-permissions・
#           --allow-dangerously-skip-permissions・--settings・--permission-mode bypassPermissions）
#   codex:  approve-for-me（既定）/ <-a の値> / sandbox:<-s の値> / bypassPermissions（bypass・--yolo・-s danger-full-access）
oe_agent_permission_mode() {
  local agent="${1:-}"; shift
  local a prev="" mode
  case "$agent" in
    codex)
      mode="approve-for-me"
      local kv key val
      _oe_agent_codex_norm "$@"; set -- ${_OE_AGENT_CODEX_NARGS[@]+"${_OE_AGENT_CODEX_NARGS[@]}"}
      for a in "$@"; do
        # -c <key>=<value> / --config <key>=<value> / --config=<key>=<value> の値を、flag の形と同じに読む（Copilot の指摘）。
        # TOML の文字列の引用符（"…" / '…'）は外す。
        kv=""
        case "$a" in
          --config=*) kv="${a#--config=}" ;;
          *) if [ "$prev" = "-c" ] || [ "$prev" = "--config" ]; then kv="$a"; fi ;;
        esac
        if [ -n "$kv" ]; then
          key="$(_oe_agent_kv_key "$kv")"; val="$(_oe_agent_kv_val "$kv")"
          case "$key" in
            sandbox_mode)
              if [ "$val" = "danger-full-access" ]; then mode="bypassPermissions"; elif [ "$mode" != "bypassPermissions" ]; then mode="sandbox:${val}"; fi ;;
            approval_policy) [ "$mode" = "bypassPermissions" ] || mode="$val" ;;
          esac
          prev="$a"; continue
        fi
        case "$a" in
          --dangerously-bypass-approvals-and-sandbox|--yolo) mode="bypassPermissions" ;;
          --sandbox=danger-full-access) mode="bypassPermissions" ;;
          --sandbox=*) [ "$mode" = "bypassPermissions" ] || mode="sandbox:${a#--sandbox=}" ;;
          --ask-for-approval=*) [ "$mode" = "bypassPermissions" ] || mode="${a#--ask-for-approval=}" ;;
          --approve-for-me) [ "$mode" = "bypassPermissions" ] || mode="approve-for-me" ;;
        esac
        if [ "$prev" = "-s" ] || [ "$prev" = "--sandbox" ]; then
          if [ "$a" = "danger-full-access" ]; then mode="bypassPermissions"; elif [ "$mode" != "bypassPermissions" ]; then mode="sandbox:${a}"; fi
        elif [ "$prev" = "-a" ] || [ "$prev" = "--ask-for-approval" ]; then
          [ "$mode" = "bypassPermissions" ] || mode="$a"
        fi
        prev="$a"
      done
      ;;
    *)
      # bypass に届く書き方は、並びの順によらず bypassPermissions に倒す（後ろの --permission-mode で下げない・#493）。
      #   --dangerously-skip-permissions・--allow-dangerously-skip-permissions（起動のあとで bypass に切り替えられる）・
      #   --permission-mode の値が bypassPermissions・--settings（JSON の文字列でもファイルのパスでも、値を読まずに在るだけで倒す。
      #   settings は defaultMode・allow・hooks で承認を外せ、ファイルは子の workspace から読まれ承認のあとにも書き換えられるため）。
      #   flag の名前と --permission-mode の値は大文字小文字を問わない。
      mode="default"
      local bypass="" lc
      for a in "$@"; do
        # LC_ALL=C は、macOS の tr が UTF-8 のロケールで不正なバイトに当たると失敗し、引数を見落とすため（flag の名前は ASCII）
        lc="$(printf '%s' "$a" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
        case "$lc" in
          --dangerously-skip-permissions|--dangerously-skip-permissions=*) bypass=1 ;;
          --allow-dangerously-skip-permissions|--allow-dangerously-skip-permissions=*) bypass=1 ;;
          --settings|--settings=*) bypass=1 ;;
          --permission-mode=*) mode="${a#*=}"; [ "${lc#*=}" != "bypasspermissions" ] || bypass=1 ;;
        esac
        if [ "$prev" = "--permission-mode" ]; then
          mode="$a"; [ "$lc" != "bypasspermissions" ] || bypass=1
        fi
        prev="$lc"
      done
      [ -z "$bypass" ] || mode="bypassPermissions"
      ;;
  esac
  printf '%s' "$mode"
}

# oe_agent_mode_is_elevated <mode> — Claude の bypassPermissions に当たるモードか。
oe_agent_mode_is_elevated() { [ "${1:-}" = "bypassPermissions" ]; }

# --- 承認なしで渡してよい引数の一覧（#493）---
# 危ない引数を数え上げる形だと、数え漏れた引数と、CLI があとから足した引数が承認なしで通る。向きを逆にして、
# 権限・hook・設定・実行するコマンドを変えないと確かめた引数だけを挙げ、それ以外は全部 elevated にする。
# 一覧に足すときは、その引数がこの条件を満たすことを CLI の文書か実機で確かめる。
#
# _oe_agent_claude_safe_len <残りの個数> <引数> <次の引数> — 一覧の引数なら、値を含めた語の数（1 か 2）を、
#   一覧に無ければ 0 を _OE_AGENT_SAFE_LEN に入れる（Claude Code 2.1.356 の --help で確かめた）。
#   値を取る引数で、値が無い・値が - で始まるときは、値か別の引数か決められないので 0 にする。値の無い引数が最後にあると、
#   engine が後ろに足す --add-dir を値に取る。
#   一覧に入れない主なもの:
#     --add-dir — 足したディレクトリの .claude/ から skill・command・subagent と、settings の enabledPlugins を読む
#                 （https://code.claude.com/docs/en/permissions の「Additional directories grant file access, not configuration」）。
#                 plugin は hook を持てる。engine が brief のために足す分は、ここには渡ってこない。
#     裸の語 — 最初の指示になるほか、mcp や plugin などのサブコマンドにもなる。
_OE_AGENT_SAFE_LEN=0
_oe_agent_claude_safe_len() {
  local mode=""
  _OE_AGENT_SAFE_LEN=0
  case "$2" in
    --model=*|--effort=*|--append-system-prompt=*|--name=*) _OE_AGENT_SAFE_LEN=1 ;;
    --model|--effort|--append-system-prompt|--name|-n)
      [ "$1" -ge 2 ] || return 0
      case "$3" in -*) ;; *) _OE_AGENT_SAFE_LEN=2 ;; esac ;;
    --permission-mode=*) mode="${2#*=}"; _OE_AGENT_SAFE_LEN=1 ;;
    --permission-mode) mode="$3"; _OE_AGENT_SAFE_LEN=2 ;;
  esac
  case "$2" in
    --permission-mode|--permission-mode=*)
      # default は manual の前の名前で、CLI は今も受け付ける。知らない値は 0 にする。
      case "$mode" in default|manual|plan|acceptEdits|auto|dontAsk) ;; *) _OE_AGENT_SAFE_LEN=0 ;; esac ;;
  esac
}

# _oe_agent_codex_safe_len <残りの個数> <引数> <次の引数> — 上と同じことを codex の引数で見る。引数は _oe_agent_codex_norm を通したもの。
#   -c / --config は鍵と値の組で見る。鍵の中には notify・mcp_servers・hooks のように、コマンドを走らせるものがある。
#   ネットワークの鍵（features.network_proxy.*・sandbox_workspace_write.*）は、値が false でも入れない。利用者の引数にあると
#   engine がネットワークの指定を出さなくなり、利用者の config.toml が通信を開いていれば、プロキシの制限なしで外へ通信できる。
_oe_agent_codex_safe_len() {
  local val
  _OE_AGENT_SAFE_LEN=0
  case "$2" in
    --approve-for-me|--model=*|-m?*) _OE_AGENT_SAFE_LEN=1; return 0 ;;
  esac
  [ "$1" -ge 2 ] || return 0
  case "$3" in -*) return 0 ;; esac
  case "$2" in
    -m|--model) _OE_AGENT_SAFE_LEN=2 ;;
    -a|--ask-for-approval) case "$3" in on-request|never) _OE_AGENT_SAFE_LEN=2 ;; esac ;;
    -s|--sandbox) case "$3" in read-only|workspace-write) _OE_AGENT_SAFE_LEN=2 ;; esac ;;
    -c|--config)
      case "$3" in *=*) ;; *) return 0 ;; esac
      val="$(_oe_agent_kv_val "$3")"
      case "$(_oe_agent_kv_key "$3")" in
        model|model_reasoning_effort) _OE_AGENT_SAFE_LEN=2 ;;
        approval_policy) case "$val" in on-request|never) _OE_AGENT_SAFE_LEN=2 ;; esac ;;
        sandbox_mode) case "$val" in read-only|workspace-write) _OE_AGENT_SAFE_LEN=2 ;; esac ;;
      esac ;;
  esac
}

# oe_agent_unlisted_args <agent> <利用者の引数...> — 一覧に無い引数を1行1つで出す（何も出さなければ全部が一覧の引数）。
#   利用者の引数だけを渡す（engine が自分で足す引数は対象にしない）。一覧に無い引数のあとに続く - で始まらない語は、値のことが
#   多いので同じ行に並べる。空の引数は、出力が空にならないように '' と書く。
oe_agent_unlisted_args() {
  local agent="${1:-}" line="" cur
  if [ "$#" -gt 0 ]; then shift; fi
  if [ "$agent" = "codex" ]; then _oe_agent_codex_norm "$@"; set -- ${_OE_AGENT_CODEX_NARGS[@]+"${_OE_AGENT_CODEX_NARGS[@]}"}; fi
  while [ "$#" -gt 0 ]; do
    case "$agent" in
      codex) _oe_agent_codex_safe_len "$#" "$1" "${2:-}" ;;
      *) _oe_agent_claude_safe_len "$#" "$1" "${2:-}" ;;
    esac
    if [ "$_OE_AGENT_SAFE_LEN" -gt 0 ]; then
      [ -z "$line" ] || printf '%s\n' "$line"
      line=""; shift "$_OE_AGENT_SAFE_LEN"; continue
    fi
    cur="$1"; shift
    [ -n "$cur" ] || cur="''"
    case "$cur" in
      -*) [ -z "$line" ] || printf '%s\n' "$line"
          line="$cur" ;;
      *) line="${line:+$line }$cur" ;;
    esac
  done
  [ -z "$line" ] || printf '%s\n' "$line"
}

# --- 画面 ---
# oe_agent_prompt_chars <agent> — 入力欄の行頭の記号（連結した文字列・正規表現の [] の中に置く）。
#   claude: ❯ / codex: ❯›»（codex は effort が ultra のとき »）。宛先が分からないときは claude の値を使う。
oe_agent_prompt_chars() {
  case "${1:-}" in codex) printf '%s' '❯›»' ;; *) printf '%s' '❯' ;; esac
}
# oe_agent_placeholder_re <agent> — 空の入力欄の補完の文の先頭（grep の固定文字列）を1行1つで出す。
oe_agent_placeholder_re() {
  printf '%s\n' 'Try "'
  case "${1:-}" in codex) printf '%s\n' 'Ask Codex to do anything' ;; esac
}
# oe_agent_finalize_default <agent> — 送る側の finalize の既定（1 で有効）。
oe_agent_finalize_default() { printf '1'; }

# --- 自分 ---
# oe_agent_self — 自分のエージェント・pid・会話の ID を環境から引き、OE_AGENT_SELF / OE_AGENT_SELF_PID / OE_AGENT_SELF_SID に入れる。
#   claude: CLAUDE_PID と CLAUDE_CODE_SESSION_ID。
#   codex:  CODEX_THREAD_ID。pid は自分の親を ps -o ppid= でたどり、コマンド名が codex の最初のプロセス。
#           たどれなければ 1。sandbox の中では ps が失敗するので、規則で sandbox の外に出る oe の verb の中でだけ動く。
#   rc: 0 引けた / 1 引けない（どちらの環境変数も無い・たどれない）
#   CODEX_THREAD_ID を先に見る。Codex は自分の実行するコマンドにだけこの変数を入れるので、入っていれば自分は Codex である。
#   CLAUDE_* は tmux のセッションの環境から子に引き継がれうるので、後に見る。
OE_AGENT_SELF=""; OE_AGENT_SELF_PID=""; OE_AGENT_SELF_SID=""
oe_agent_self() {
  OE_AGENT_SELF=""; OE_AGENT_SELF_PID=""; OE_AGENT_SELF_SID=""
  if [ -z "${CODEX_THREAD_ID:-}" ] && { [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] || [ -n "${CLAUDE_PID:-}" ]; }; then
    OE_AGENT_SELF="claude"; OE_AGENT_SELF_PID="${CLAUDE_PID:-}"; OE_AGENT_SELF_SID="${CLAUDE_CODE_SESSION_ID:-}"
    return 0
  fi
  if [ -n "${CODEX_THREAD_ID:-}" ]; then
    OE_AGENT_SELF="codex"; OE_AGENT_SELF_SID="$CODEX_THREAD_ID"
    local p="$$" comm i=0 ps_cmd="${OE_TPI_PS:-ps}"
    while [ "$i" -lt 12 ]; do
      p="$(LC_ALL=C "$ps_cmd" -o ppid= -p "$p" 2>/dev/null | tr -d ' ')" || p=""
      case "$p" in ''|0|1|*[!0-9]*) break ;; esac
      comm="$(LC_ALL=C "$ps_cmd" -o comm= -p "$p" 2>/dev/null)" || comm=""
      comm="${comm##*/}"
      if [ "$comm" = "codex" ]; then
        # 自分のペインの前面のプロセスと突き合わせる（plan の DJ-8・別のペインの codex を読み取る誤りを弾く）。
        # lib/tmux-pane-identity.sh が読み込まれていて TMUX_PANE があるときだけ。前面が読めなければ突き合わせない。
        if [ -n "${TMUX_PANE:-}" ] && declare -F oe_tpi_pane_foreground >/dev/null 2>&1; then
          local fg fpid
          if fg="$(oe_tpi_pane_foreground "$TMUX_PANE" 2>/dev/null)"; then
            fpid="${fg%%"${_OE_TPI_TAB:-	}"*}"
            if [ "$fpid" != "$p" ]; then OE_AGENT_SELF_PID=""; return 1; fi
          fi
        fi
        OE_AGENT_SELF_PID="$p"; return 0
      fi
      i=$((i + 1))
    done
    return 1
  fi
  return 1
}

# --- oe run の子の終了コード ---
# oe_agent_exit1_state <ai_cli> — oe run の子が終了コード 1 で終わったときの分類を出す（#795）。
# <ai_cli> は OE_TARGET_AI_CLI の値で、委譲の子の名前（OE_AGENTS）とは別の集合である。
# Claude Code の 1 は一部成功を表さない。2.1.353 で測ると、予算の上限・API のエラー・プロンプトの組み立ての失敗が
# どれも 1 だった。そのままやり直しても直らないものを含むので、retryable_failure でなく protocol_error にする。
oe_agent_exit1_state() {
  case "${1:-}" in
    claude|claude-safe) printf 'protocol_error' ;;
    *) printf 'partial' ;;
  esac
}

# --- 復帰の案内 ---
# 値を1つの引数としてシェルに渡す形に包む（bin/oe-delegate の shell_quote と同じ形）。
_oe_agent_quote() { printf "'"; printf '%s' "$1" | LC_ALL=C sed "s/'/'\\\\''/g"; printf "'"; }

# oe_agent_claude_resume <lease_id> <generation> <session_id> [<add_dir>] [<最初の指示>]
#   Claude Code の会話を開き直す「環境変数の代入 + claude --resume …」を1行で出す（改行は付けない）。
#   --resume はモデルと権限のモードを戻すが --add-dir は戻さないので、要るなら <add_dir> で渡す（#820）。
#   --add-dir は値をいくつも取るので、最初の指示はその前に置く。
oe_agent_claude_resume() {
  printf 'OE_LEASE_ID=%s OE_GENERATION=%s claude --resume %s' "$1" "$2" "$3"
  [ -z "${5:-}" ] || printf ' %s' "$(_oe_agent_quote "$5")"
  [ -z "${4:-}" ] || printf ' --add-dir %s' "$(_oe_agent_quote "$4")"
}

# oe_agent_resume_hint <agent> <workspace> <lease_id> <generation> <session_id> [<add_dir>] — 新しいペインで実行する1行を出す。
#   <add_dir> を使うのは claude だけである（Codex の会話を開き直すときの権限は #655）。
oe_agent_resume_hint() {
  local agent="${1:-}" ws="${2:-}" lid="${3:-}" gen="${4:-}" sid="${5:-}" add_dir="${6:-}"
  case "$agent" in
    codex)
      printf 'cd %q && OE_LEASE_ID=%q OE_GENERATION=%q codex --no-daemon -c check_for_update_on_startup=false -c %q resume' \
        "$ws" "$lid" "$gen" "developer_instructions=\"${OE_AGENT_CODEX_DEVELOPER_INSTRUCTIONS}\""
      if [ -n "$sid" ]; then printf ' %q' "$sid"; fi
      printf '\n' ;;
    *)
      printf 'cd %q && %s\n' "$ws" "$(oe_agent_claude_resume "$lid" "$gen" "$sid" "$add_dir")" ;;
  esac
}
