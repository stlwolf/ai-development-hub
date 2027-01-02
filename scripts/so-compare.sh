#!/usr/bin/env bash
# so-compare.sh - セカンドオピニオン比較実行スクリプト（使い捨て可）
# 同一プロンプトを Codex CLI / Claude Code / Cursor CLI (agent) に投げて結果をファイルに保存する

set -euo pipefail

usage() {
    cat <<'USAGE'
Usage:
  so-compare.sh "プロンプトテキスト"
  so-compare.sh -f prompt.txt
  echo "プロンプト" | so-compare.sh -

Options:
  -f FILE        プロンプトをファイルから読み込み
  -c FILE...     コンテキストファイルを添付（プロンプトに内容を追記）
                 注意: -c はプロンプト肥大化の原因になるため非推奨。-w の使用を推奨
  -w PATH        ワークスペースパス（Codex/Claude にパス参照で渡す）
  -o DIR         出力ディレクトリを指定（デフォルト: tmp/so-YYYYMMDD-HHMMSS）
  -s MODE        Codex sandbox モード（デフォルト: read-only）
  --with LIST    実行プロバイダを明示指定（カンマ区切り: codex,claude,cursor）
                 例: --with codex,cursor / --with claude,cursor
                 --codex-only 等のレガシーフラグとは併用不可
  --codex-only   Codex のみ実行
  --claude-only  Claude のみ実行
  --cursor       Cursor CLI (agent) も実行（デフォルト: 無効）
  --cursor-only  Cursor のみ実行
  --cursor-model MODEL  Cursor で使用するモデル（デフォルト: composer-2.5）
  --claude-model MODEL  Claude で使用するモデル（エイリアス opus/sonnet/haiku 可。デフォルト: CLI 既定）
  --codex-model MODEL   Codex で使用するモデル（デフォルト: CLI 既定）
  --claude-effort LEVEL Claude のエフォート level（low/medium/high/xhigh/max。デフォルト: CLI 既定）
  --claude-web   Claude Code に WebFetch を許可（-p モードで外部URL参照を要するタスク用）
  --prev DIR     前回の so-compare 出力ディレクトリ
                 回答をプロンプトに追記（上限: PREV_MAX_BYTES, デフォルト4000）
  -h, --help     このヘルプを表示

Environment:
  PREV_MAX_BYTES   --prev で追記する回答の上限バイト数（デフォルト: 4000）
  SO_TIMEOUT       codex / cursor のタイムアウト秒数（整数、デフォルト: 240）
  SO_CLAUDE_TIMEOUT claude のタイムアウト秒数（整数、デフォルト: 1200）
                   レビュー級の課題では claude が他レーンより大幅に長くかかる実測が
                   あるため既定を分けている（詳細は so-compare skill）
  SO_CURSOR_MODEL  Cursor のデフォルトモデル（デフォルト: composer-2.5。--cursor-model で上書き可）
  SO_CLAUDE_MODEL  Claude のデフォルトモデル（--claude-model で上書き可）
  SO_CODEX_MODEL   Codex のデフォルトモデル（--codex-model で上書き可）
  SO_CLAUDE_EFFORT Claude のデフォルトエフォート（--claude-effort で上書き可）

Exit codes:
  0  全プロバイダ成功
  1  部分成功（一部のプロバイダのみ応答）
  2  全プロバイダ失敗（起動はした）
  4  入力を拒否した（レーンを1本も起動していない）

  4 の理由は stderr に型で出る。invalid:<種別> は利用者の入力の誤りで、
  次の14種である。ambiguous-args / bad-value / contains-nul /
  control-character / empty / missing-argument / not-a-directory /
  not-a-file / not-a-number / not-found / not-readable / not-utf8 /
  not-writable / unknown-option。
  unavailable:<コマンド> は環境に足りないもの（perl / timeout / mktemp /
  codex / claude / agent）。
  3 を使わないのは oe-refute / oe-review が反証（refuted）に割り当てて
  いるためで、入力の不備が「設計が反証された」として上位に届かない
  ようにしている。
USAGE
}

# --- 入力の拒否（#344） ---
#
# **レーンへ渡す前に、入力の妥当性を型付きの理由で拒否する。** これまでは不正な入力もそのまま
# 渡し、CLI 側で落ちるのを待っていた。落ち方は CLI ごとに違い、**1レーンだけが静かに死ぬ**形に
# なりうる。実際 #340 では `--prev` の切り詰めが作った不正な UTF-8 で codex が exit 2 で即死し、
# 3レーンで計画した検証が2レーンで進んだ。**「返らなかったレーンがあること」も「その原因」も
# 消費者に届いていなかった。**
#
# 型は2つの接頭辞に分ける。**利用者の入力の誤り**は `invalid:`、**環境に足りないもの**は
# `unavailable:` である。どちらも「レーンを1本も起動していない」点では同じなので終了コードは
# 同じにし、どちらなのかは stderr の型で分ける。
#
# 終了コードを **4** にしたのは、**3 が使えない**からである。`oe-refute` / `oe-review` は
# 反証（`refuted`）に exit 3 を割り当てている（`lib/so-verdict.sh` の `so_verdict_exit`）。
# 入力の拒否に 3 を使うと、**入力の不備が「設計が反証された」として上位に届く**。
#
# あわせて、これまで入力の誤りに使っていた `exit 1` もここへ寄せる。1 は「部分成功（一部の
# プロバイダのみ応答）」の番号で、**「呼び方を間違えた」と「一部だけ返った」が同じ値だった。**
EXIT_INPUT_REJECTED=4

# reject <型> <文脈> [<詳細>]
#   型は invalid:<種別> または unavailable:<コマンド>。文脈は経路（-c / -f / -w / --prev / 環境変数名）。
reject() {
    local kind="$1" where="$2" detail="${3:-}"
    if [[ -n "$detail" ]]; then
        echo "Error: ${kind} ${where}: ${detail}" >&2
    else
        echo "Error: ${kind} ${where}" >&2
    fi
    exit "$EXIT_INPUT_REJECTED"
}

# 値が meta の行を壊すバイトを含むかを見る。含めば 0 を返す（＝壊す）。
#
# meta は 1 行 1 組の `key=value` である。**モデル名やエフォートは環境変数とフラグから来る
# 素の値のまま `model_requested=` に書かれる**ので、改行が入ると行が割れ、**偽のキーが
# meta に混入する**（`SO_CURSOR_MODEL=$'a\nb=c'` で `model_requested=a` と `b=c` の2行になる。
# 実機で再現した）。読む側は `key=value` の形しか見ないので、混入に気づけない。
#
# 拒否するのは**行を壊すバイトだけ**にする。`cli_version_for()` が同じ理由で採っている
# denylist の考え方で、許可リストを列挙すると実在する値を落とす。`=` は許す
# （読む側は `cut -d= -f2-` で取るため）。
has_line_breaking_bytes() {
    local v="$1" bad
    bad="$(printf '%s' "$v" | LC_ALL=C tr -d '\040-\176\200-\377' | wc -c | tr -d ' ')"
    [[ "$bad" != "0" ]]
}

# ファイルが NUL を含むかを見る。**含めば真（終了ステータス 0）を返す。**
# 呼び出し側は `has_nul_byte "$f" && reject ...` の形で使う。
#
# **NUL は iconv では弾けない。** UTF-8 として妥当なバイトだからである。しかし bash の
# コマンド置換（`$(cat ...)`）は NUL を**黙って捨てる**ので、`-f` / `-c` / `--prev` から
# 読んだ内容が変質し、**レーンには元と違う本文が渡る**。最後の網は変質後の prompt.txt を
# 見るので素通りする（実装SO の2周目の指摘）。読んだ時点で弾くしかない。
has_nul_byte() {
    local f="$1" a b
    a="$(wc -c < "$f" | tr -d ' ')"
    b="$(LC_ALL=C tr -d '\000' < "$f" | wc -c | tr -d ' ')"
    [[ "$a" != "$b" ]]
}

# ファイルが UTF-8 として妥当かを見る。妥当でなければ 1 を返す。
#
# **iconv を検証器に使わない。macOS の iconv は妥当なファイルを不正と判定する。**
# 実測（同じ本文の先頭に 0〜5 バイトの詰め物を足しただけ）:
#   pad=0 4972B NG / pad=1 4973B NG / pad=2 4974B OK / pad=3 4975B NG / pad=4 4976B NG / pad=5 4977B OK
# 内容ではなく**バイトの位置**で結果が変わる（内部バッファの境界に多バイト文字が跨ると
# `iconv(): Inappropriate ioctl for device` で落ちる）。**レビュー級のプロンプトはこの大きさに
# 入るので、これを検証器にすると SO のゲートが正当な入力で止まる。** 陽性対照の組を足した
# ときに実際に落ちて分かった（統括指示で追加した組・実装SO ではなく陽性対照が捕まえた）。
#
# perl は macOS にも主要な Linux にも標準で入っており、`utf8::decode` が仕様どおりに判定する。
is_valid_utf8_file() {
    local f="$1"
    perl -e '''open my $fh, "<:raw", $ARGV[0] or exit 2; local $/; my $d = <$fh> // ""; exit(utf8::decode($d) ? 0 : 1)''' "$f"
}


# --- 設定 ---
CODEX_CMD="codex"
# claude だけ以前 claude-safe というラッパー経由だった。Cursor / VS Code の統合
# ターミナルから claude を呼ぶと TTY を奪い合ってハングする問題を避けるための
# 道具で、Cursor が主ツールだった頃の対策である。#303 で外した。理由は、この
# ラッパーが claude の出力を一時ファイルへ溜めて wait の後に cat する作りで、
# timeout で切られると cat に到達せず、さらに trap で一時ファイルを消すため、
# 上限の文言もろとも証拠が消えることを実測したからである（codex と cursor は
# 以前からラッパー無しで直接呼んでいる）。
CLAUDE_CMD="claude"
CURSOR_CMD="agent"
SANDBOX_MODE="read-only"
OUT_DIR=""
PROMPT=""
CONTEXT_FILES=()
PREV_DIR=""
WORKSPACE=""
RUN_CODEX=true
RUN_CLAUDE=true
RUN_CURSOR=false
PROVIDERS_RAW=""
PROMPT_FILE=""
PROMPT_FROM_STDIN=false
WITH_SPECIFIED=false
LEGACY_PROVIDER_FLAG=false
CLAUDE_WEB=false
# cursor の既定を auto にすると解決先が実行ごとに変わり、高コストのモデル
# （cursor-grok-4.6-high 等）へ解決されて使用量の警告を招いた（owner 報告・2026-09-07）。
# SO は設計と実装の両方のゲートで常時回すので、既定のコストがそのまま回数分効く。
# composer-2.5 はアカウントで選べるモデルのうち最もコストが低い。auto や他のモデルは
# --cursor-model / SO_CURSOR_MODEL で明示したときだけ使う（#375）。
CURSOR_MODEL="${SO_CURSOR_MODEL:-composer-2.5}"
CLAUDE_MODEL="${SO_CLAUDE_MODEL:-}"
CODEX_MODEL="${SO_CODEX_MODEL:-}"
CLAUDE_EFFORT="${SO_CLAUDE_EFFORT:-}"
SO_TIMEOUT="${SO_TIMEOUT:-240}"
# claude は同じプロンプトでも他レーンの2〜3倍の時間を要する（実測値は
# canonical/skills/so-compare/SKILL.md に記載）。共通の既定（240秒）では初回も
# リトライ（×1.5 = 360秒）も届かないため、claude だけが構造的に返らず、
# 「この環境では claude レーンは返らない」という誤った通説ができていた。
# 環境が非対応なのではなく、単にタイムアウトが短かった（#295）。
#
# 既定 1200秒 の根拠: レビュー級のプロンプト2件で 652秒 と 777秒 を実測した。
# 所要はプロンプトの大きさではなく要求される分析の深さで決まり（小さいほうの
# プロンプトが長くかかった）、事前に読みにくい。最大実測 777秒 に対して約54%の
# 余裕を取っている。
SO_CLAUDE_TIMEOUT="${SO_CLAUDE_TIMEOUT:-1200}"
SO_RETRY_TIMEOUT_FACTOR=1.5

# タイムアウト値は timeout コマンドと awk の両方へ渡るので、入口で正の整数だけを通す。
# 実際に到達しうる壊れ方は次の2つである（いずれも実機で確認した）。
#   - `0` は timeout(1) では「制限なし」の意味なので、初回から無制限に待つ。
#   - `5m` / `300s` / `0.1` は timeout(1) が受理する一方、awk では別の値になる。
#     `5m * 1.5` は数値5と未初期化変数 m の連接で "50"、`0.1 * 1.5` は %.0f で 0。
#     クラッシュせず黙ってリトライ秒数が化けるので、こちらのほうが質が悪い。
# なお非数値（`abc` 等）は timeout(1) が exit 125 で即座に落ち、classify_result が
# timeout_empty とみなすのは exit 124 だけなので、リトライにも awk にも届かない。

# レーンごとの基準タイムアウト。リトライ時間の算出にも使う。
base_timeout_for() {
    case "$1" in
        claude) printf '%s\n' "$SO_CLAUDE_TIMEOUT" ;;
        *)      printf '%s\n' "$SO_TIMEOUT" ;;
    esac
}

# リトライ時のタイムアウト。
# codex / cursor は初回の基準がきつめなので ×1.5 の逃し弁を残す（実際、初回が
# timeout_empty でリトライに救われる例が観測されている）。
# claude は初回の基準を実測から十分に取ってある。そこで出力ゼロだったなら
# 「深く考えている」より「止まっている」公算が高く、さらに1.5倍を張る根拠が無い。
# 同じ基準でもう一度だけ試し、最悪待ち時間が膨らむのを抑える。
retry_timeout_for() {
    local tool="$1" base
    base="$(base_timeout_for "$tool")"
    if [[ "$tool" == "claude" ]]; then
        printf '%s\n' "$base"
    else
        awk "BEGIN {printf \"%.0f\", $base * $SO_RETRY_TIMEOUT_FACTOR}"
    fi
}

# --- カラー出力（tty 時のみ） ---
if [[ -t 1 ]]; then
    C_RED='\033[1;31m'
    C_YELLOW='\033[1;33m'
    C_GREEN='\033[0;32m'
    C_RESET='\033[0m'
else
    C_RED='' C_YELLOW='' C_GREEN='' C_RESET=''
fi

# --- 引数解析 ---
require_arg() {
    if [[ $# -lt 2 || "$2" =~ ^- ]]; then
        reject "invalid:missing-argument" "$1" "アーギュメントが必要です"
    fi
}

trim_ws() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

apply_providers() {
    RUN_CODEX=false
    RUN_CLAUDE=false
    RUN_CURSOR=false
    local seen=()
    local parts=()
    local raw p s

    IFS=',' read -r -a parts <<< "$PROVIDERS_RAW"
    for raw in "${parts[@]}"; do
        p=$(trim_ws "$raw")
        if [[ -z "$p" ]]; then
            reject "invalid:bad-value" "--with" "プロバイダリストに空要素があります"
        fi
        if [[ ${#seen[@]} -gt 0 ]]; then
            for s in "${seen[@]}"; do
                if [[ "$s" == "$p" ]]; then
                    reject "invalid:bad-value" "--with" "プロバイダが重複しています: $p"
                fi
            done
        fi
        seen+=("$p")
        case "$p" in
            codex)  RUN_CODEX=true ;;
            claude) RUN_CLAUDE=true ;;
            cursor) RUN_CURSOR=true ;;
            *)
                reject "invalid:bad-value" "--with" "未知のプロバイダ: ${p}（codex / claude / cursor を指定）"
                ;;
        esac
    done
    if [[ ${#seen[@]} -eq 0 ]]; then
        reject "invalid:bad-value" "--with" "有効なプロバイダが指定されていません"
    fi
}

providers_label() {
    local labels=()
    $RUN_CODEX && labels+=(codex)
    $RUN_CLAUDE && labels+=(claude)
    $RUN_CURSOR && labels+=(cursor)
    local IFS=','
    echo "${labels[*]}"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -f)
            require_arg "$1" "${2:-}"
            # **ここでは読まない。** 入力の検査は1箇所（下記「入力の検査」節）へ集めてある。
            PROMPT_FILE="$2"
            shift 2
            ;;
        -c)
            shift
            _c_taken=0
            while [[ $# -gt 0 && ! "$1" =~ ^- ]]; do
                CONTEXT_FILES+=("$1")
                _c_taken=$(( _c_taken + 1 ))
                shift
            done
            # **1件も取らなかった形を拒否する。** `so-compare '問い' -c --codex-only` のように
            # 次がオプションだと -c は何も取らず、**検査を素通りしてレーンが起動していた**（#344）。
            (( _c_taken > 0 )) || reject "invalid:missing-argument" "-c" "コンテキストファイルが1件も指定されていません"
            unset _c_taken
            ;;
        -w)
            require_arg "$1" "${2:-}"
            WORKSPACE="$2"
            shift 2
            ;;
        -o)
            require_arg "$1" "${2:-}"
            OUT_DIR="$2"
            shift 2
            ;;
        -s)
            require_arg "$1" "${2:-}"
            # **read-only 以外は受け取らない。** レーンは読んで答えるだけ、というのがこの
            # スクリプトの契約である（プロンプト末尾の制約・cursor の sandbox・claude の
            # plan モードと同じ層）。`-s` だけが呼び出し側から緩められると、契約が既定値の
            # 宣言にしかならない（Copilot 指摘・2026-09-14）。
            if [[ "$2" != "read-only" ]]; then
                reject "invalid:sandbox-not-read-only" "-s" "レーンは読むだけである。-s は read-only のみ受け取る（指定: $2）"
            fi
            SANDBOX_MODE="$2"
            shift 2
            ;;
        --with)
            require_arg "$1" "${2:-}"
            PROVIDERS_RAW="$2"
            WITH_SPECIFIED=true
            shift 2
            ;;
        --codex-only)
            LEGACY_PROVIDER_FLAG=true
            RUN_CLAUDE=false
            RUN_CURSOR=false
            shift
            ;;
        --claude-only)
            LEGACY_PROVIDER_FLAG=true
            RUN_CODEX=false
            RUN_CURSOR=false
            shift
            ;;
        --cursor)
            LEGACY_PROVIDER_FLAG=true
            RUN_CURSOR=true
            shift
            ;;
        --cursor-only)
            LEGACY_PROVIDER_FLAG=true
            RUN_CODEX=false
            RUN_CLAUDE=false
            RUN_CURSOR=true
            shift
            ;;
        --cursor-model)
            require_arg "$1" "${2:-}"
            CURSOR_MODEL="$2"
            shift 2
            ;;
        --claude-model)
            require_arg "$1" "${2:-}"
            CLAUDE_MODEL="$2"
            shift 2
            ;;
        --codex-model)
            require_arg "$1" "${2:-}"
            CODEX_MODEL="$2"
            shift 2
            ;;
        --claude-effort)
            require_arg "$1" "${2:-}"
            CLAUDE_EFFORT="$2"
            shift 2
            ;;
        --claude-web)
            CLAUDE_WEB=true
            shift
            ;;
        --prev)
            require_arg "$1" "${2:-}"
            PREV_DIR="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -)
            # **ここでは読まない。** 入力の検査は1箇所（下記「入力の検査」節）へ集めてある。
            PROMPT_FROM_STDIN=true
            shift
            ;;
        -*)
            usage >&2
            reject "invalid:unknown-option" "$1" "知らないオプションです"
            ;;
        *)
            PROMPT="$1"
            shift
            ;;
    esac
done

if $LEGACY_PROVIDER_FLAG && $WITH_SPECIFIED; then
    reject "invalid:bad-value" "--with" "--codex-only / --claude-only / --cursor-only / --cursor と併用できません"
fi

if $WITH_SPECIFIED; then
    if [[ -z "$PROVIDERS_RAW" ]]; then
        reject "invalid:missing-argument" "--with" "プロバイダリストが必要です（例: codex,cursor）"
    fi
    apply_providers
fi

if ! $RUN_CODEX && ! $RUN_CLAUDE && ! $RUN_CURSOR; then
    reject "invalid:bad-value" "プロバイダ指定" "実行対象のプロバイダがありません（--codex-only と --claude-only の同時指定等）"
fi

# =============================================================================
# 入力の検査（#344）— **1箇所に集め、回すレーンの入力だけを見る**
# =============================================================================
#
# **なぜ1箇所なのか。** 検査を散らばらせていたとき、「回さないレーンの入力まで見て落とす」
# 欠陥を**7回**作った（`--prev` の全損 / 非アクティブなレーンの `--prev` / iconv の順序 /
# モデル名 / その検査の位置 / エフォート / タイムアウト）。原因は毎回同じで、**検査を書いた
# 位置が、その検査が使う値（どのレーンを回すか）の確定より前だった**ことである。個別に直すと
# 同じ形が別の場所で出る。**位置で構造的に塞ぐ。**
#
# **この節より前で入力を読まない。** `-f` と stdin は引数解析では読まず、ここまで持ち越す。
# 引数解析に残してあるのは**argv の形の検査だけ**である（引数の欠落・`-c` が1件も取らない・
# 未知のオプション・`--with` の値）。あれらは「どのレーンを回すか」に依存しない。
#
# 基準は「**その入力の権威がどこにあるか**」である。**利用者が明示的に指定したもの**
# （`-c` / `-f` / `-w`）は拒否する。黙って削ると、削られた前提でレーンが答えるからである。
# **ツールが自分で作った参考情報**（`--prev` の切り詰め）は修復してよい（#340 の owner 裁定）。
# ただし全損したときは拒否に倒す。

# --- (1) 検証器の前提（検査より前に置く） ---
# 不在のまま検査へ進むと command-not-found が `invalid:not-utf8` に化け、**妥当なファイルを
# 不正と判定する**（実装SO の2周目の指摘）。
# **iconv は検証器に使わない。** macOS の iconv はバイトの位置で妥当な UTF-8 を不正と判定する
# （詰め物1バイトで NG/NG/OK/NG/NG/OK。episode の「macOS の iconv」節）。
command -v perl &>/dev/null \
    || reject "unavailable:perl" "環境" "入力が UTF-8 として妥当かを見るのに perl を使います（macOS の iconv は妥当な入力を不正と判定するため使えません）"

# --- (2) 回すレーンの設定値だけを見る ---
# **回さないレーンの設定は、どんな値でも exit に影響しない。** これは性質としてテストに固定
# してある（`test_so_compare_input_rejection.sh` の「非アクティブ側に不正値を全部入れて通る」）。
_lane_vars=()
$RUN_CODEX  && _lane_vars+=(CODEX_MODEL SANDBOX_MODE SO_TIMEOUT)
$RUN_CURSOR && _lane_vars+=(CURSOR_MODEL SO_TIMEOUT)
$RUN_CLAUDE && _lane_vars+=(CLAUDE_MODEL CLAUDE_EFFORT SO_CLAUDE_TIMEOUT)
for _lv in ${_lane_vars[@]+"${_lane_vars[@]}"}; do
    _lval="${!_lv}"
    [[ -n "$_lval" ]] || continue
    case "$_lv" in
        SO_TIMEOUT|SO_CLAUDE_TIMEOUT)
            # 桁も縛る。`9223372036854775808` は正の整数の形をしているが bash の算術で
            # 負数へ桁あふれし、**受理したのに意味が変わる**。
            [[ "$_lval" =~ ^[1-9][0-9]{0,8}$ ]] \
                || reject "invalid:not-a-number" "$_lv" "1〜999999999 の整数（秒）で指定してください: $_lval"
            ;;
        CLAUDE_EFFORT)
            # **こちらが usage に列挙している値**なので渡す前に見る。
            [[ "$_lval" =~ ^(low|medium|high|xhigh|max)$ ]] \
                || reject "invalid:bad-value" "--claude-effort" "low / medium / high / xhigh / max のいずれかを指定してください: $_lval"
            ;;
        *)
            # モデル名と sandbox モードは**相手の CLI が持つ語彙**なので値域は列挙しない
            # （列挙すると CLI 側が増やした値を落とす）。見るのは meta とレーンの引数を
            # 壊すかどうかだけである。
            has_line_breaking_bytes "$_lval" \
                && reject "invalid:control-character" "$_lv" "行を壊すバイト（改行・タブ・制御文字）を含みます"
            _lv_tmp="$(mktemp "${TMPDIR:-/tmp}/so-val.XXXXXX")" \
                || reject "unavailable:mktemp" "$_lv" "一時ファイルを作れません"
            printf '%s' "$_lval" > "$_lv_tmp"
            if ! is_valid_utf8_file "$_lv_tmp"; then
                rm -f "$_lv_tmp"
                reject "invalid:not-utf8" "$_lv" "UTF-8 として妥当ではありません"
            fi
            rm -f "$_lv_tmp"
            ;;
    esac
done
unset _lv _lval _lv_tmp _lane_vars

# --- (3) プロンプトの取り込み（ここで初めて読む） ---
if [[ -n "$PROMPT_FILE" ]]; then
    [[ -e "$PROMPT_FILE" ]] || reject "invalid:not-found" "-f" "$PROMPT_FILE"
    [[ -f "$PROMPT_FILE" ]] || reject "invalid:not-a-file" "-f" "通常ファイルではありません: $PROMPT_FILE"
    [[ -r "$PROMPT_FILE" ]] || reject "invalid:not-readable" "-f" "読めません: $PROMPT_FILE"
    # NUL はコマンド置換で黙って落ちるので、読む前に弾く。
    has_nul_byte "$PROMPT_FILE" && reject "invalid:contains-nul" "-f" "NUL バイトを含みます（読み込みで黙って落ちます）: $PROMPT_FILE"
    PROMPT=$(cat "$PROMPT_FILE")
fi
if $PROMPT_FROM_STDIN; then
    # ストリームなので一度ファイルへ落としてから見る。
    _stdin_tmp="$(mktemp "${TMPDIR:-/tmp}/so-stdin.XXXXXX")" \
        || reject "unavailable:mktemp" "stdin" "一時ファイルを作れません"
    cat > "$_stdin_tmp"
    if has_nul_byte "$_stdin_tmp"; then
        rm -f "$_stdin_tmp"
        reject "invalid:contains-nul" "stdin" "NUL バイトを含みます（読み込みで黙って落ちます）"
    fi
    PROMPT=$(cat "$_stdin_tmp")
    rm -f "$_stdin_tmp"
    unset _stdin_tmp
fi

# --- (4) 明示指定されたファイル・パス ---
# `-c` は「ハイフンで始まらない引数」を全部食う。`so-compare -c a.md "問い"` と書くと問いが
# コンテキストファイル扱いになり、プロンプト無しで終わる。**この形を先に名指しする。**
if [[ -z "$PROMPT" && ${#CONTEXT_FILES[@]} -gt 0 ]]; then
    reject "invalid:ambiguous-args" "-c" "-c がプロンプトを取り込んだ可能性があります（-c はハイフンで始まらない引数を全部取ります）。プロンプトを -c より前に置くか、-f でファイルから渡してください: ${CONTEXT_FILES[*]}"
fi
if [[ ${#CONTEXT_FILES[@]} -gt 0 ]]; then
    for _cf in "${CONTEXT_FILES[@]}"; do
        [[ -e "$_cf" ]] || reject "invalid:not-found" "-c" "$_cf"
        [[ -f "$_cf" ]] || reject "invalid:not-a-file" "-c" "通常ファイルではありません: $_cf"
        [[ -r "$_cf" ]] || reject "invalid:not-readable" "-c" "読めません: $_cf"
        [[ -s "$_cf" ]] || reject "invalid:empty" "-c" "中身が空です: $_cf"
        has_nul_byte "$_cf" && reject "invalid:contains-nul" "-c" "NUL バイトを含みます（読み込みで黙って落ちます）: $_cf"
        is_valid_utf8_file "$_cf" \
            || reject "invalid:not-utf8" "-c" "UTF-8 として妥当ではありません: $_cf"
    done
    unset _cf
fi

# `-w` はプロンプト本文にパスとして載り、各 CLI へも別経路で渡る。不在なら参照先が無い。
if [[ -n "$WORKSPACE" ]]; then
    [[ -e "$WORKSPACE" ]] || reject "invalid:not-found" "-w" "$WORKSPACE"
    [[ -d "$WORKSPACE" ]] || reject "invalid:not-a-directory" "-w" "ディレクトリではありません: $WORKSPACE"
fi

# `-o` の出力先。**先に見ないと、レーン未起動のまま mkdir が失敗して exit 1 になる。**
if [[ -n "$OUT_DIR" ]]; then
    if [[ -e "$OUT_DIR" && ! -d "$OUT_DIR" ]]; then
        reject "invalid:not-a-directory" "-o" "ディレクトリではありません: $OUT_DIR"
    fi
    if [[ -d "$OUT_DIR" && ! -w "$OUT_DIR" ]]; then
        reject "invalid:not-writable" "-o" "書き込めません: $OUT_DIR"
    fi
    if [[ ! -e "$OUT_DIR" ]]; then
        mkdir -p "$OUT_DIR" 2>/dev/null \
            || reject "invalid:not-writable" "-o" "作れません: $OUT_DIR"
    fi
fi

# --- (5) レーンに依らない数値 ---
if [[ -n "${PREV_MAX_BYTES:-}" && ! "${PREV_MAX_BYTES}" =~ ^[1-9][0-9]{0,8}$ ]]; then
    reject "invalid:not-a-number" "PREV_MAX_BYTES" "1〜999999999 の整数（バイト）で指定してください: ${PREV_MAX_BYTES}"
fi

# --- (6) 本文が在るか ---
if [[ -z "$PROMPT" ]]; then
    echo "" >&2
    usage >&2
    reject "invalid:empty" "プロンプト" "指定されていません"
fi

# --- コマンド存在チェック ---
if ! command -v timeout &>/dev/null; then
    reject "unavailable:timeout" "環境" "macOS の場合: brew install coreutils"
fi
if $RUN_CODEX && ! command -v "$CODEX_CMD" &>/dev/null; then
    reject "unavailable:${CODEX_CMD}" "環境" "--claude-only で Claude のみ実行できます"
fi
if $RUN_CODEX && ! command -v jq &>/dev/null; then
    reject "unavailable:jq" "環境" "Codex のツールの障害を JSONL から確認するため jq が必要です"
fi
if $RUN_CLAUDE && ! command -v "$CLAUDE_CMD" &>/dev/null; then
    reject "unavailable:${CLAUDE_CMD}" "環境" "--codex-only で Codex のみ実行できます"
fi
if $RUN_CURSOR && ! command -v "$CURSOR_CMD" &>/dev/null; then
    reject "unavailable:${CURSOR_CMD}" "環境" "--cursor を外すか、agent CLI をインストールしてください"
fi

# claude の解決後モデル記録（#295）は --output-format json と jq に依存する。
# jq が無ければ従来どおり text 形式で実行する。モデル記録は付随情報であり、
# そのために回答本文の取得を落とすことはしない。
CLAUDE_JSON_MODE=true
if ! command -v jq &>/dev/null; then
    CLAUDE_JSON_MODE=false
fi

# --- ワークスペースパスをプロンプトに追記 ---
if [[ -n "$WORKSPACE" ]]; then
    PROMPT="${PROMPT}"$'\n\nワークスペース: '"$WORKSPACE"$'\n上記パス配下のファイルを参照して回答してください。'
fi

# --- コンテキストファイルの内容をプロンプトに追記 ---
if [[ ${#CONTEXT_FILES[@]} -gt 0 ]]; then
    echo "Warning: -c はプロンプト肥大化の原因になります。-w でワークスペースパスを渡す方式を推奨します。" >&2
    PROMPT="${PROMPT}"$'\n\n--- 添付コンテキスト ---'
    for f in "${CONTEXT_FILES[@]}"; do
        if [[ -f "$f" ]]; then
            PROMPT="${PROMPT}"$'\n\n'"### ${f}"$'\n```\n'"$(cat "$f")"$'\n```'
        else
            echo "Warning: ファイルが見つかりません: $f" >&2
        fi
    done
fi

# --- 前回の回答をプロンプトに追記 ---
PREV_MAX_BYTES="${PREV_MAX_BYTES:-4000}"

if [[ -n "$PREV_DIR" ]]; then
    if [[ ! -d "$PREV_DIR" ]]; then
        echo "Warning: 前回の出力ディレクトリが見つかりません: $PREV_DIR" >&2
    else
        PROMPT="${PROMPT}"$'\n\n--- 前回のレビュー回答（参考） ---'
        # **アクティブなレーンの前回出力だけを見る。** 全レーンを回すと `--claude-only` のような
        # 正当なサブセット再実行が、**今回使わないレーンの壊れた前回出力に足を取られる**（#344）。
        _prev_tools=()
        $RUN_CODEX  && _prev_tools+=(codex)
        $RUN_CLAUDE && _prev_tools+=(claude)
        $RUN_CURSOR && _prev_tools+=(cursor)
        for tool in ${_prev_tools[@]+"${_prev_tools[@]}"}; do
            prev_file="$PREV_DIR/${tool}-stdout.txt"
            if [[ -f "$prev_file" && -s "$prev_file" ]]; then
                # #340: head -c はバイト境界で切るので、日本語（3バイト文字）の途中で切れると
                # 不正な UTF-8 ができる。codex は argv でも stdin でも不正 UTF-8 を拒否して
                # exit 2 で即死し、elapsed 0 秒 / stdout 0 バイトなので timeout_empty の
                # リトライ経路にも乗らない（レーンが 1 本まるごと失われる）。
                # iconv は上限未満の前回出力にも走るので、切断由来でない不正（前回の
                # レーンが壊れた出力を残した等）も健全化される。これは意図した副次効果として
                # 受け入れているため、存在確認も「非空の --prev」全体に掛かる。
                # 通常ファイルで読めることを先に見る。見ないと `head` が落ちて
                # **レーン未起動のまま exit 1** になる（実装SO の4周目の指摘）。
                [[ -L "$prev_file" ]] && reject "invalid:not-a-file" "--prev" "symlink です: $prev_file"
                [[ -f "$prev_file" ]] || reject "invalid:not-a-file" "--prev" "通常ファイルではありません: $prev_file"
                [[ -r "$prev_file" ]] || reject "invalid:not-readable" "--prev" "読めません: $prev_file"
                has_nul_byte "$prev_file" && reject "invalid:contains-nul" "--prev" "NUL バイトを含みます（読み込みで黙って落ちます）: $prev_file"
                prev_raw=$(head -c "$PREV_MAX_BYTES" "$prev_file")
                # iconv は末尾が不完全な文字のとき rc=1 を返すが、出力は正しく不正バイトを
                # 落としている。set -euo pipefail 下で落ちないよう rc を握り潰す（握り潰しが
                # 掛かるのは printf | iconv のパイプラインだけで、head は別行なので errexit に残る）。
                prev_content=$(printf '%s' "$prev_raw" | iconv -f UTF-8 -t UTF-8 -c 2>/dev/null) || true
                raw_bytes=$(printf '%s' "$prev_raw" | wc -c | tr -d ' ')
                prev_bytes=$(printf '%s' "$prev_content" | wc -c | tr -d ' ')
                orig_size=$(wc -c < "$prev_file" | tr -d ' ')
                # 出力の空 / 非空を「健全化が成功したか」の判定に使わない。上限が 1 文字の幅より
                # 小さければ空になるのが正しく、部分出力して失敗する iconv は非空のまま通る。
                # どちらも量でしか見えないので、量を必ず伝える形にしてある（下の注記と警告）。
                # **自分で切り詰めていないときだけ拒否に倒す。** 上限が 1 文字の幅より小さいと
                # こちらの切断が原因で全損になる（PREV_MAX_BYTES=1 に日本語で始まる妥当なファイル
                # を渡すと起きる）。**自分の都合で正当な入力を拒否しない**（実装SO の指摘）。
                if (( raw_bytes > 0 && prev_bytes == 0 && orig_size > PREV_MAX_BYTES )); then
                    echo "Warning: 前回出力から妥当な UTF-8 が得られませんでした。PREV_MAX_BYTES (${PREV_MAX_BYTES}) が 1 文字の幅より小さい可能性があります: $prev_file" >&2
                elif (( raw_bytes > 0 && prev_bytes == 0 )); then
                    # 妥当な UTF-8 が 1 バイトも残らなかった。原因は「前回出力自体が UTF-8 でない」
                    # 「上限が 1 文字の幅より小さい」「iconv の失敗」のいずれもありえ、出力からは
                    # 区別できないので原因を断定しない。切り詰め注記は付くが stderr には出ないため
                    # ここで伝える。
                    # **全損は拒否に倒す。** 参考情報だから修復してよい、という基準は
                    # 「削っても本題が残る」ことが前提である。1 バイトも残らないなら本題ごと
                    # 消えているので、警告して続けると**空の参考情報を渡したことに気づけない**。
                    reject "invalid:not-utf8" "--prev" "前回出力から妥当な UTF-8 が 1 バイトも得られませんでした（前回出力が UTF-8 でない / iconv の失敗のいずれか）: $prev_file"
                elif (( orig_size <= PREV_MAX_BYTES && prev_bytes < raw_bytes )); then
                    # 切り詰めが起きていないのに短くなったのなら、前回出力そのものが
                    # 不正な UTF-8 だったということ。注記が付かない経路なので警告で伝える。
                    echo "Warning: 前回出力に不正な UTF-8 が含まれていたため $((raw_bytes - prev_bytes)) バイトを落としました: $prev_file" >&2
                fi
                if (( orig_size > PREV_MAX_BYTES )); then
                    # 第 2 項は上限ではなく実際に載ったバイト数を書く。上限を書くと、健全化で
                    # 大きく落ちたときに「上限まで入っている」と嘘になる（落ちる量は境界後退の
                    # 1〜3 バイトに限らない。内部の不正バイトの数だけ落ちるうえ、コマンド置換が
                    # 末尾の改行を落とす分も乗る）。
                    prev_content="${prev_content}"$'\n\n[... truncated: '"${orig_size}"' bytes -> '"${prev_bytes}"' bytes ...]'
                fi
                PROMPT="${PROMPT}"$'\n\n'"### 前回の ${tool} の回答"$'\n```\n'"${prev_content}"$'\n```'
            fi
        done
    fi
fi

# --- レーンは読むだけである、と明示する（プロンプトの最後に置く） ---
#
# **依頼の側に「書くな」が無かった。** レーンへ渡す文面は「上記パス配下のファイルを参照して
# 回答してください」と読みに行かせる一方で、書かないことをどこにも言っていなかった。実際に
# cursor レーンが engine の verb を直してリポジトリへ直接コミットした（2026-09-14・共著者が
# Cursor のコミットが master に入った）。
#
# **引数の側だけでは塞がらない。** codex は `-s read-only` で守られているが、cursor は `-f`
# （`--yolo` の別名）で許可が広がる。ツールごとに守りがばらつくので、全レーンへ同じ文面で渡す。
# **プロンプトの最後に置く**のは、直前に足した材料（ワークスペース・添付・前回の回答）より後ろの
# ほうが効くからである。
PROMPT="${PROMPT}"$'\n\n--- この依頼の制約（読むだけ） ---\n・あなたは読んで答えるだけである。**ファイルを作成・変更・削除しない。**\n・**コミットしない。** git の状態を変えるコマンド（commit / add / push / checkout / stash / rebase / reset 等）を実行しない。\n・状態を変えるコマンド（パッケージの導入、設定の書き換え、サービスの起動・停止）を実行しない。\n・不具合や改善点を見つけたら、**直さずに回答の中で指摘する**。それがこの依頼の目的である。\n・読む操作（ファイルの閲覧、検索、`--help` の確認、テストの実行のうち副作用の無いもの）は構わない。'

# --- 出力ディレクトリ ---
if [[ -z "$OUT_DIR" ]]; then
    OUT_DIR="tmp/so-$(date +%Y%m%d-%H%M%S)"
fi
# 既定の出力先も失敗を拾う。拾わないと書けない cwd で **レーン未起動のまま exit 1** になり、
# 「1＝部分成功」と衝突する（実装SO の4周目の指摘）。
mkdir -p "$OUT_DIR" 2>/dev/null \
    || reject "invalid:not-writable" "-o" "出力ディレクトリを作れません: $OUT_DIR"

# --- プロンプト保存 ---
# **`echo` を使わない。** プロンプトがちょうど `-n` だと echo がそれをオプションと解釈して
# **空のファイル**を作り、最後の UTF-8 の網も空を正常として通す（実装SO の4周目の指摘）。
printf '%s\n' "$PROMPT" > "$OUT_DIR/prompt.txt" \
    || reject "invalid:not-writable" "-o" "プロンプトを書けません: $OUT_DIR/prompt.txt"

# --- 最後の網（#344・組み立て完了時点） ---
#
# 経路ごとの検査を通り抜けたものを、ここでもう一度だけ見る。**1箇所にまとめないのは、
# 組み立て後には「どの経路の不正か」が復元できない**からである（-c の不在は本文に載らないので
# 消えるし、-w はパスとして本文に溶ける）。経路名を型に載せるには経路の側で見るしかない。
# ここが見るのは「最終的に渡る本文が UTF-8 として妥当か」だけである。
#
# **保存したファイルを見る（パイプで渡さない）。** macOS の iconv はパイプから読ませると
# `iconv(): Inappropriate ioctl for device` で落ちることがあり、**妥当な本文を不正と判定した**
# （実装中に踏んだ）。ここで見るのは実際にレーンへ渡る本文そのものなので、保存後に見るほうが
# 対象としても正確である。
is_valid_utf8_file "$OUT_DIR/prompt.txt" \
    || reject "invalid:not-utf8" "プロンプト" "組み立て後の本文が UTF-8 として妥当ではありません: $OUT_DIR/prompt.txt"

# 上限バイト数での拒否は入れていない。現状は 50KB 超で警告するだけで、**拒否の閾値を決める
# 根拠がまだ無い**（#303 の plan v2 §8 でも「過去のプロンプト長の分布を見てから決める」と
# している）。根拠のない閾値を配布物に焼くと、正当な大きい入力を落とす。

# --- プロンプトサイズ警告 ---
# **保存したファイルを測る。** `echo "$PROMPT"` だとプロンプトがちょうど `-n` のとき
# echo がそれをオプションと解釈して 0 バイトと誤計測する（保存側は printf に直したが、
# ここが echo のまま残っていた）。レーンへ渡るのはこのファイルの内容なので、対象としても正確。
PROMPT_BYTES=$(wc -c < "$OUT_DIR/prompt.txt" | tr -d ' ')
if (( PROMPT_BYTES > 50000 )); then
    echo "Warning: プロンプトサイズが ${PROMPT_BYTES} bytes（>50KB）です。タイムアウトやアンカリングの原因になります。-w の使用を検討してください。" >&2
fi

echo "=== Second Opinion Comparison ==="
echo "出力先: $OUT_DIR"
echo "sandbox: $SANDBOX_MODE"
if [[ -n "$WORKSPACE" ]]; then
    echo "ワークスペース: $WORKSPACE"
fi
echo "プロバイダ: $(providers_label)"
if $RUN_CURSOR; then
    echo "Cursor: enabled${CURSOR_MODEL:+ (model: $CURSOR_MODEL)}"
fi
if $RUN_CODEX && [[ -n "$CODEX_MODEL" ]]; then
    echo "Codex: model=$CODEX_MODEL"
fi
if $RUN_CLAUDE && [[ -n "$CLAUDE_MODEL$CLAUDE_EFFORT" ]]; then
    echo "Claude:${CLAUDE_MODEL:+ model=$CLAUDE_MODEL}${CLAUDE_EFFORT:+ effort=$CLAUDE_EFFORT}"
fi
echo "タイムアウト: codex/cursor=${SO_TIMEOUT}秒 claude=${SO_CLAUDE_TIMEOUT}秒"
echo "プロンプト長: $(echo "$PROMPT" | wc -c | tr -d ' ') bytes"
echo ""

# --- 結果分類 ---
# exit_code と stdout の有無から状態を判定する
classify_result() {
    local tool="$1" exit_code="$2"
    local stdout_file="$OUT_DIR/${tool}-stdout.txt"
    if [[ "$exit_code" -eq 0 ]]; then
        if [[ -s "$stdout_file" ]]; then
            echo "success"
        else
            echo "success_empty"
        fi
    elif [[ "$exit_code" -eq 124 ]]; then
        if [[ -s "$stdout_file" ]]; then
            echo "timeout_partial"
        else
            echo "timeout_empty"
        fi
    else
        if [[ -s "$stdout_file" ]]; then
            echo "error_partial"
        else
            echo "error"
        fi
    fi
}

# --- meta の書き出し（#298） ---
#
# meta は従来、外部コマンドが終わってから一度だけ書いていた。この形は「その試行に
# 何秒の上限が効いていたか」を残す用途に耐えない。リトライは 1 回目の meta を
# .attempt1 へ退避してから同期で走るので、その途中で親が止められると
# 「meta は 1 回目・stdout / stderr は 2 回目」という食い違いが残る。実際、退避
# ファイルはあるのに retry= の追記が無い出力ディレクトリが 5 件観測されている
# （tmp/so-272-design 等。詳細は #298 の plan）。
#
# そこで書き込みを 2 段に分ける。
#   1. 試行を始める前に、その試行の番号と上限を置く（attempt_state=running）
#   2. 完了したら一時ファイルへ書いてから mv で差し替える（attempt_state=finished）
# どの時点で中断されても「何回目の試行が、何秒の上限で走っていたか」は残り、
# 読み手は attempt_state で確定値か途中かを見分けられる。
# 開始側も完了側と同じく原子的に置く。直接 > で truncate すると、echo と echo の
# 間で落ちたときに attempt や上限を欠いた部分 meta が残り、まさに守りたい
# 「中断されても試行番号と上限は残る」が成り立たなくなる。mv を境にして、
# 前なら旧 meta・後なら完全な running meta、のどちらかしか観測されないようにする。
write_meta_start() {
    local tool="$1" attempt="$2" tool_timeout="$3"
    {
        echo "tool=$tool"
        echo "attempt=$attempt"
        echo "attempt_state=running"
        echo "timeout_limit_seconds=$tool_timeout"
        # バージョンは**開始側にも書く**。ここに無いと、中断された実行（attempt_state=running のまま
        # 残る記録）がバージョンで層別できない。**中断された実行は失敗の記録そのもの**なので、
        # 「失敗をバージョンで分ける」という目的から見て、いちばん要る場所で欠けることになる（#303 の
        # 実装SO が指摘）。完了側と同じ値を書くので、mv で差し替わっても値は変わらない。
        echo "so_compare_version=$SO_COMPARE_VERSION"
    } | commit_meta "$tool"
}

# meta を原子的に置き換える（本体は stdin で受ける）。
# 直接 > で上書きすると、書いている途中の meta を読まれうる。
# 一時ファイルは同じディレクトリに作るので mv は同一 filesystem 内で原子的になる。
# 中断で .tmp が残ることはあるが、正本は読み手に見えないままで、次の書き込みが
# truncate するので害はない。
commit_meta() {
    local tool="$1"
    cat > "$OUT_DIR/${tool}-meta.txt.tmp"
    mv "$OUT_DIR/${tool}-meta.txt.tmp" "$OUT_DIR/${tool}-meta.txt"
}

# --- so-compare 自身のバージョンの記録（#303） ---
#
# **なぜ要るか。** レーンの meta には CLI のバージョン（`cli_version`）が入るが、**so-compare 自身のバージョンは
# 入っていなかった。** そのため過去の出力を集めて分類すると、母集団に「すでに直った故障の残骸」と
# 「いまも起きる故障」が混ざる。#303 の調査では収集期間中に so-compare が4回変わっており、うち
# #296 は claude の stdout の意味そのものを変えていた。**その記録から決めた観測点が、いまの
# 経路では当たらなかった。**
#
# **実行時にハッシュを計算しない。** 当初は「宣言したバージョンは上げ忘れると嘘をつくので、スクリプト
# 自身のバイト列のハッシュも書く」設計にしていた。しかし実装SO が4周かけて、その1行のために
# **レーンを1本も起動しないうちに SO 全体が止まる経路**を次々と実証した（`pipefail` で落ちる /
# 応答しない hasher で無期限に待つ / `timeout` は TERM を送るだけなので TERM を無視する hasher
# には効かない / パイプ後段の `awk` は上限の外）。**塞ぐたびに同じ壁の次の割れ目が出た。**
#
# 根にあるのは「**由来を記録するためだけに、どのレーンも始まる前の critical path で外部コマンドを
# 走らせている**」ことである。そこで**外部コマンドをやめた**。meta に書くのは宣言したバージョンだけにする。
#
# **上げ忘れは別の層で捕まえる。** `tests/scripts/test_so_compare_version.sh` がこのファイルのハッシュを
# 固定値と突き合わせ、中身が変わったのに宣言が据え置きなら落ちる。**検査を実行時からテスト時へ
# 移した**ので、止まっても見えるところで止まり、SO のゲートは巻き込まれない。
# **同じ日に2回変えたら英字を足す。** バージョンは日付だけだと同日の2回目が前と同じ値になり、
# 観測をバージョンで層別できなくなる（#303 がまさにこれを必要としている）。a は付けず、2回目を
# b、3回目を c とする。
SO_COMPARE_VERSION="2026-12-23"

# --- CLI のバージョンの取得（#298） ---
#
# SO の判定は committed 層から証跡リンクで引かれる。「どのモデルが答えたか」を
# 残す #295 と同じ理由で、「どのバージョンの CLI が答えたか」も後から言えるようにする。
#
# 値の健全性チェックに model_resolved 用の文字集合（^[A-Za-z0-9._:+-]+$）を
# 流用してはいけない。あれは空白も括弧も通さないので、実際のバージョン文字列が落ちる。
#   codex-cli 0.147.0     → 空白があり不合格
#   2.1.229 (Claude Code) → 空白と括弧があり不合格
#   2026.08.11-e8db854    → 合格
# 3 レーン中 2 レーンが常に unavailable になってしまう。
#
# かといって「空白と括弧も許す」allowlist に広げるだけでは足りない。それでも
# codex@0.147.0 や v1.2.3, build 4 や v1.2.3 [arm64] のような、行を壊さない
# バージョン文字列を落とす。**同じ「実在のバージョンを落とす」欠陥を形を変えて残すことになる。**
#
# meta が守りたいのは「1 行 1 組の key=value が壊れないこと」だけである。そこで
# allowlist をやめ、行を壊すバイトだけを拒否する denylist にする。
#   拒否: 制御文字（NUL 含む）・DEL・`=`
#   許可: それ以外の印字可能 ASCII と高位バイト（多バイト文字）
#
# 検査はバイト列のまま行う。bash の変数へ入れた時点で NUL は黙って捨てられるので
# （`ver<NUL>bad` は `verbad` になる）、変数化した後では NUL の有無を判定できない。
CLI_VERSION_MAX_CHARS=200
cli_version_for() {
    local cmd="$1" tmpf raw bad rc=0
    tmpf="$(mktemp "${TMPDIR:-/tmp}/so-cliver.XXXXXX")" || {
        printf '%s\n' "unavailable:query-failed"
        return 0
    }
    # --version 自体にも上限を掛ける。掛けないと、レーン本体のタイムアウトの
    # 外側に無限に待ちうる経路を新しく作ることになる（実測は 16〜388ms）。
    timeout 5 "$cmd" --version > "$tmpf" 2>/dev/null || rc=$?
    if [[ $rc -ne 0 || ! -s "$tmpf" ]]; then
        rm -f "$tmpf"
        printf '%s\n' "unavailable:query-failed"
        return 0
    fi
    # 複数行を返す CLI があっても 1 行目だけを見る（改行は meta の行を壊す）。
    # 許可バイトを tr で削り、何か残れば拒否対象が含まれていたことになる。
    bad="$(LC_ALL=C head -n 1 "$tmpf" \
        | LC_ALL=C tr -d '\012\040-\074\076-\176\200-\377' | wc -c | tr -d ' ')"
    if [[ "$bad" != "0" ]]; then
        rm -f "$tmpf"
        printf '%s\n' "unavailable:schema-unexpected"
        return 0
    fi
    raw="$(LC_ALL=C head -n 1 "$tmpf")"
    rm -f "$tmpf"
    raw="$(trim_ws "$raw")"
    # 空白だけの出力を「取れた」とは言わない（空欄にしない契約に反する）
    if [[ -z "$raw" ]]; then
        printf '%s\n' "unavailable:query-failed"
        return 0
    fi
    if (( ${#raw} > CLI_VERSION_MAX_CHARS )); then
        printf '%s\n' "unavailable:schema-unexpected"
        return 0
    fi
    printf '%s\n' "$raw"
}

resolve_codex_model() {
    local requested="$1"
    if [[ -n "$requested" ]]; then
        printf '%s\n' "$requested"
        return 0
    fi

    local config_path="${CODEX_HOME:-$HOME/.codex}/config.toml"
    local resolved=""
    if [[ -f "$config_path" ]]; then
        resolved="$(
            awk '
                /^[[:space:]]*\[/ { exit }
                /^[[:space:]]*model[[:space:]]*=/ {
                    sub(/^[[:space:]]*model[[:space:]]*=[[:space:]]*/, "")
                    sub(/[[:space:]]*(#.*)?$/, "")
                    if ($0 ~ /^".*"$/) {
                        sub(/^"/, "")
                        sub(/"$/, "")
                    } else if ($0 ~ /^\047.*\047$/) {
                        sub(/^\047/, "")
                        sub(/\047$/, "")
                    }
                    print
                    exit
                }
            ' "$config_path"
        )"
    fi

    if [[ -n "$resolved" ]]; then
        printf '%s\n' "$resolved"
    else
        printf 'unknown\n'
    fi
}

# --- claude の解決後モデル抽出（#295） ---
#
# claude の --output-format json は .modelUsage を返す。これは「実際に使われた
# モデル ID」をキーに持つオブジェクトで、エイリアス（opus / sonnet 等）と CLI 既定が
# 解決された後の値である。要求値からは確定できない情報がここで確定する。
#
# 注意が2点ある。
#  1. .modelUsage は補助用途のモデル（haiku 等）を含む複数キーを持つ。回答を書いた
#     主モデルを選ぶ必要があるので、トークン投入量（input + cache 読み + cache 作成）が
#     最大のものを主モデルとする。選定が経験則である以上 models_all も併記し、
#     後から検証できるようにする。
#  2. 取得できなかった場合、環境エラー（jq が動かない）とデータ不在（.modelUsage が
#     無い）を別種別として記録する。ここを潰すと「記録漏れ」と「取得不能」が
#     区別できなくなり、#295 が塞ごうとしている穴を実装側で再生産する。
#
# 結果は以下のグローバルへ格納する。
#   CLAUDE_MODEL_RESOLVED : 解決後モデル ID または unavailable:<種別>
#   CLAUDE_MODELS_ALL     : 使われた全モデル ID（カンマ区切り）または unavailable:<種別>
extract_claude_models() {
    local raw="$1" errf="$2"
    local rc=0

    CLAUDE_MODEL_RESOLVED="unavailable:parse-failed"
    CLAUDE_MODELS_ALL="unavailable:parse-failed"

    if ! command -v jq &>/dev/null; then
        CLAUDE_MODEL_RESOLVED="unavailable:query-failed"
        CLAUDE_MODELS_ALL="unavailable:query-failed"
        return 0
    fi
    if [[ ! -s "$raw" ]]; then
        CLAUDE_MODEL_RESOLVED="unavailable:parse-failed"
        CLAUDE_MODELS_ALL="unavailable:parse-failed"
        return 0
    fi

    # 入力が JSON として読めるか確認する。読めない場合、それが「出力が壊れている」のか
    # 「jq 自体が動かない」のかを canary で切り分ける。推測で種別を決めない。
    jq -e 'type == "object"' "$raw" >/dev/null 2>>"$errf" || rc=$?
    if [[ $rc -ne 0 ]]; then
        local canary_rc=0
        printf '{}' | jq -e 'type == "object"' >/dev/null 2>>"$errf" || canary_rc=$?
        if [[ $canary_rc -ne 0 ]]; then
            # jq は存在するが正常に動作していない = 環境エラー
            CLAUDE_MODEL_RESOLVED="unavailable:query-failed"
            CLAUDE_MODELS_ALL="unavailable:query-failed"
        else
            # jq は動く。つまり入力側が JSON として壊れている
            CLAUDE_MODEL_RESOLVED="unavailable:parse-failed"
            CLAUDE_MODELS_ALL="unavailable:parse-failed"
        fi
        return 0
    fi

    # JSON としては読めた。次は .modelUsage の有無を見る。
    # jq -e は「判定が false」なら 1、「実行に失敗」なら 2 以上を返す。この差が
    # そのままデータ不在と環境エラーの差なので、まとめて非ゼロ扱いにしない。
    rc=0
    jq -e 'has("modelUsage") and (.modelUsage | type == "object") and (.modelUsage | length > 0)' \
        "$raw" >/dev/null 2>>"$errf" || rc=$?
    if [[ $rc -eq 1 ]]; then
        # 判定が正常に false を返した = データ不在
        CLAUDE_MODEL_RESOLVED="unavailable:no-modelusage"
        CLAUDE_MODELS_ALL="unavailable:no-modelusage"
        return 0
    elif [[ $rc -ne 0 ]]; then
        # jq の実行自体が失敗した = 環境エラー
        CLAUDE_MODEL_RESOLVED="unavailable:query-failed"
        CLAUDE_MODELS_ALL="unavailable:query-failed"
        return 0
    fi

    # ここから先は .modelUsage が存在することが確定している。したがって以降の
    # 失敗はデータ不在ではなく、想定した形になっていないことを意味する。
    # 例: inputTokens が数値でないと max_by が加算に失敗する。
    local primary="" all=""
    rc=0
    primary="$(jq -r '
        .modelUsage
        | to_entries
        | max_by(
            ((.value.inputTokens // 0)
             + (.value.cacheReadInputTokens // 0)
             + (.value.cacheCreationInputTokens // 0))
          )
        | .key
    ' "$raw" 2>>"$errf")" || rc=$?
    if [[ $rc -ne 0 || -z "$primary" || "$primary" == "null" ]]; then
        CLAUDE_MODEL_RESOLVED="unavailable:schema-unexpected"
        CLAUDE_MODELS_ALL="unavailable:schema-unexpected"
        return 0
    fi

    rc=0
    all="$(jq -r '.modelUsage | keys | join(",")' "$raw" 2>>"$errf")" || rc=$?
    if [[ $rc -ne 0 || -z "$all" ]]; then
        # 主モデルで代用すると失敗が消えるので、失敗は失敗として残す
        all="unavailable:schema-unexpected"
    fi

    # meta は 1 行 key=value で読まれる（grep '^key=' | cut -d= -f2）。値に = や
    # 改行や空白が混ざると行が壊れるので、書く前に形を確かめる。モデル ID は
    # 外部から来る文字列であり、こちらで保証できるものではない。
    # 使ってよい文字を数え上げると、実在の ID の形が変わるたびに黙って落とす。`claude-opus-5[1m]` の
    # 角括弧で実際に落ちた（#298）。cli_version_for() と同じく、行を壊すバイトだけを拒否する。
    # 空白と = も断る。ID に入る理由が無く、入っていれば想定した形ではない。
    if has_line_breaking_bytes "$primary" || [[ "$primary" == *[[:space:]=]* ]]; then
        primary="unavailable:schema-unexpected"
    fi
    # 値が unavailable: で始まっていても確かめる。外から来たキーがこの接頭辞を持つこともあり、上で入れた代替値は
    # この検査を通る。
    if has_line_breaking_bytes "$all" || [[ "$all" == *[[:space:]=]* ]]; then
        all="unavailable:schema-unexpected"
    fi

    CLAUDE_MODEL_RESOLVED="$primary"
    CLAUDE_MODELS_ALL="$all"
    return 0
}

# claude の json 出力から回答本文だけを取り出して stdout.txt へ書く。
#
# <tool>-stdout.txt は so-verdict.sh（oe-refute / oe-review）が VERDICT / REASON を
# 抽出する入力であり、skill / command からも回答本文として読まれる。したがって
# 出力形式を json にしても、このファイルは平文の本文でなければならない。
#
# 取り出せなかった場合、stdout は空のままにする。生の json をここへ複写しては
# いけない。理由が2つある。
#  1. 生 json をここへ書くと、この平文契約が破れたまま so-verdict.sh の入力になる。
#  2. 途中で切れた json は非空なので classify_result が timeout_partial と判定し、
#     timeout_empty 限定のリトライが起きなくなる。text 形式のころの部分出力は
#     そのまま読める回答だったが、壊れた json は回答として使えない。使えない
#     ものを「部分的に成功」と扱うと、再取得の機会まで失う。
# 生の出力は claude-raw.json に残るので、内容が失われるわけではない。
# 戻り値: 0 = 取り出せた / 1 = 取り出せなかった（stdout は空）
extract_claude_body() {
    local raw="$1" dest="$2" errf="$3"
    local rc=0

    : > "$dest"
    if ! command -v jq &>/dev/null || [[ ! -s "$raw" ]]; then
        return 1
    fi

    # .result が文字列のときだけ受け取る。object や array を jq -r に渡すと
    # JSON を整形して出力してしまい、平文のはずの stdout.txt が JSON になる。
    jq -r 'if has("result") and (.result | type == "string") then .result else empty end' \
        "$raw" > "${dest}.tmp" 2>>"$errf" || rc=$?

    if [[ $rc -eq 0 && -s "${dest}.tmp" ]]; then
        mv "${dest}.tmp" "$dest"
        return 0
    fi

    rm -f "${dest}.tmp"
    return 1
}

# code-mode の RespondToModel エラーは公開JSONLに出ない経路がある。
# その実行のthread IDでrolloutを特定する。他のセッションの記録は使わない。
# 保存が無効・探索失敗・複数候補は観測不能。探索にも既存timeoutで上限を置く。
capture_codex_rollout() {
    local thread_id root paths path count
    thread_id="$(jq -Rnr '[inputs | fromjson? | select(.type == "thread.started") |
        .thread_id] | unique | if length == 1 then .[0] else empty end' \
        "$OUT_DIR/codex-events.jsonl")" || return 1
    [[ "$thread_id" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]] || return 1
    root="${CODEX_HOME:-${HOME}/.codex}/sessions"
    [[ -d "$root" ]] || return 1
    paths="$OUT_DIR/codex-rollout-paths.tmp"
    if ! timeout 5 find "$root" -type f -name "*-${thread_id}.jsonl" > "$paths"; then
        rm -f "$paths"
        return 1
    fi
    count="$(wc -l < "$paths" | tr -d ' ')"
    if [[ "$count" != 1 ]]; then rm -f "$paths"; return 1; fi
    IFS= read -r path < "$paths"
    rm -f "$paths"
    [[ -s "$path" ]] || return 1
    CODEX_ROLLOUT_THREAD="$thread_id"
    # 記録にはプロンプトなども含まれる。コピーはprivateな権限で作る。
    ( umask 077; cp "$path" "$OUT_DIR/codex-rollout.jsonl" )
}

# 診断と、exec/waitへの直接のエラー返答だけを見る。依頼文・推論・回答・
# コマンドの出力は検索しない。成功したセルの引用は「Script completed」等の
# 本体を伴うので、タイムアウトだけの直接返答とは区別できる。
# パースできない行があっても、その前後の有効な診断を捨てない。
codex_tool_status() {
    local events="$1" rollout_captured="$2"
    jq -Rnr --arg captured "$rollout_captured" --arg thread_id "${CODEX_ROLLOUT_THREAD:-}" '
        reduce inputs as $line (
            {seen: false, session: false, invalid: false, degraded: false, unmatched: false, calls: {}};
            ($line | try fromjson catch null) as $e |
            if ($e | type) != "object" or ($e.type | type) != "string" then
                .invalid = true
            else
                .seen = true |
                if $e.type == "session_meta" and $e.payload.id == $thread_id then .session = true else . end |
                if .session and $e.type == "response_item" and
                    ($e.payload.type == "custom_tool_call" or $e.payload.type == "function_call") and
                    ($e.payload.name == "exec" or $e.payload.name == "functions.exec" or
                     $e.payload.name == "wait" or $e.payload.name == "functions.wait") and
                    ($e.payload.call_id | type) == "string" then
                    .calls[$e.payload.call_id] = true
                else . end |
                ($e | if .type == "error" then .message
                    elif .type == "turn.failed" then .error.message
                    elif .type == "item.completed" and .item.type == "error" then .item.message
                    elif .type == "item.completed" and .item.type == "mcp_tool_call"
                        and .item.status == "failed" then .item.error.message
                    else null end) as $diagnostic |
                if ($diagnostic | type) == "string" then
                    .degraded = (.degraded or ($diagnostic |
                        contains("timed out negotiating with the code-mode host")))
                else . end |
                if .session and $e.type == "response_item" and
                    ($e.payload.type == "custom_tool_call_output" or $e.payload.type == "function_call_output") then
                    ($e.payload.output | if type == "string" then [.] elif type == "array" then
                        [.[] | select(.type == "input_text") | .text] else [] end | join("\n")) as $reply |
                    if ($reply |
                        test("^(tool exec error: |Error: )?timed out negotiating with the code-mode host[.]?$")) then
                        if ($e.payload.call_id | type) != "string" then .unmatched = true
                        elif .calls[$e.payload.call_id] == true then .degraded = true
                        else .unmatched = true end
                    else . end
                else . end
            end
        ) |
        if .degraded then "degraded"
        elif .invalid or .unmatched or (.seen | not) or (.session | not) or $captured != "true" then "unknown"
        else "not_observed" end
    ' "$events" "$OUT_DIR/codex-rollout.jsonl"
}

# --- 実行関数 ---
# shellcheck disable=SC2120  # 引数はリトライ時に渡される（初回はデフォルト値を使用）
run_codex() {
    local tool_timeout="${1:-$(base_timeout_for codex)}"
    local attempt="${2:-1}"
    echo "[Codex] 実行中... (timeout=${tool_timeout}秒)"
    local start end elapsed exit_code
    write_meta_start codex "$attempt" "$tool_timeout"
    start=$(date +%s)

    # JSONLは診断、stdout.txtは最終回答として別々に保存する。前の実行の回答を
    # 誤用しないよう先に空にする（起動に失敗するとCLIは最終回答を書かない）。
    : > "$OUT_DIR/codex-stdout.txt"
    rm -f "$OUT_DIR/codex-rollout.jsonl"
    ( umask 077; : > "$OUT_DIR/codex-rollout.jsonl" )
    local codex_args=("exec" "-s" "$SANDBOX_MODE" "--json"
        "--output-last-message" "$OUT_DIR/codex-stdout.txt")
    if [[ -n "$CODEX_MODEL" ]]; then
        codex_args+=("--model" "$CODEX_MODEL")
    fi
    if [[ -n "$WORKSPACE" ]]; then
        codex_args+=("-C" "$WORKSPACE")
    fi

    # stdin は /dev/null に固定する（#352）。codex exec は stdin が TTY でないとき
    # 「Reading additional input from stdin...」を出して読みに行き、EOF に達しないパイプ
    # （バックグラウンド実行・別プロセスからの呼び出し）では上限までそこで待つ。プロンプトは
    # argv で渡しているので stdin から読む必要はない。実測: 1+1 のプロンプトでも stdin 未固定
    # では exit 124 で 90 秒フル消費し、/dev/null を与えると即 exit 0 で返った。
    # 当たるとリトライ（上限 ×1.5）も同じ read で待つので、伸ばした分だけ無駄になる。
    # claude / cursor レーンは依頼文を here-string で stdin に渡すので、読み終わりが必ず来る（#713）。
    #
    # **依頼文の前に `--` を置く（#713）。** 置かないと、`-` で始まる依頼文（`-f` のファイルか
    # 標準入力から届く）を CLI がオプションとして読み、起動の時点で止まる。実際に依頼文の先頭の
    # `-w` で `error: unexpected argument '-w' found` になり、0 秒で全レーンの失敗になった
    # （#686 の作業）。codex は `--` のあとを依頼文として読む（codex-cli 0.172.0 で実測）。
    # claude と cursor は `--` では足りないことがあったので、stdin で渡している（run_claude の注釈）。
    if timeout "$tool_timeout" "$CODEX_CMD" "${codex_args[@]}" -- "$PROMPT" \
        < /dev/null \
        > "$OUT_DIR/codex-events.jsonl" 2> "$OUT_DIR/codex-stderr.txt"; then
        exit_code=0
    else
        exit_code=$?
    fi

    end=$(date +%s)
    elapsed=$((end - start))

    local timeout_status
    timeout_status=$(classify_result "codex" "$exit_code")
    local tool_status rollout_captured=false
    CODEX_ROLLOUT_THREAD=""
    if capture_codex_rollout 2>> "$OUT_DIR/codex-stderr.txt"; then rollout_captured=true; fi
    tool_status="$(codex_tool_status "$OUT_DIR/codex-events.jsonl" "$rollout_captured" 2>> "$OUT_DIR/codex-stderr.txt")" || tool_status=unknown
    local model_resolved
    model_resolved="$(resolve_codex_model "$CODEX_MODEL")"

    echo "[Codex] 完了 (${elapsed}秒, exit=${exit_code}, status=${timeout_status})"

    {
        echo "tool=codex"
        echo "attempt=$attempt"
        echo "attempt_state=finished"
        echo "timeout_limit_seconds=$tool_timeout"
        echo "model_requested=${CODEX_MODEL:-default}"
        echo "model_resolved=$model_resolved"
        # codex の model_resolved は resolve_codex_model() が要求値または
        # ~/.codex/config.toml を読んで組み立てた値であり、実行後の観測ではない。
        # レーンによって model_resolved の確からしさが違うので出所を明示する（#295）。
        echo "model_resolved_source=config"
        echo "cli_version=$CODEX_CLI_VERSION"
        echo "cli_version_source=$CLI_VERSION_SOURCE"
        echo "so_compare_version=$SO_COMPARE_VERSION"
        echo "exit_code=$exit_code"
        echo "timeout_status=$timeout_status"
        echo "tool_status=$tool_status"
        echo "tool_status_source=codex-jsonl-and-rollout"
        echo "elapsed_seconds=$elapsed"
        echo "stdout_lines=$(wc -l < "$OUT_DIR/codex-stdout.txt" | tr -d ' ')"
        echo "stdout_bytes=$(wc -c < "$OUT_DIR/codex-stdout.txt" | tr -d ' ')"
        echo "stderr_bytes=$(wc -c < "$OUT_DIR/codex-stderr.txt" | tr -d ' ')"
    } | commit_meta codex
}

# shellcheck disable=SC2120
run_claude() {
    local tool_timeout="${1:-$(base_timeout_for claude)}"
    local attempt="${2:-1}"
    echo "[Claude] 実行中... (timeout=${tool_timeout}秒)"
    local start end elapsed exit_code
    write_meta_start claude "$attempt" "$tool_timeout"
    start=$(date +%s)

    # **`--permission-mode plan` を渡す。** このレーンは読んで答えるだけなので、編集できる
    # モードで起こす理由が無い。codex は `-s read-only`、cursor は `--sandbox enabled` で
    # 閉じているのに、claude だけ何も宣言していなかった（2026-09-14 の見直し）。
    local claude_args=("-p" "--permission-mode" "plan")
    if [[ -n "$CLAUDE_MODEL" ]]; then
        claude_args+=("--model" "$CLAUDE_MODEL")
    fi
    if [[ -n "$CLAUDE_EFFORT" ]]; then
        claude_args+=("--effort" "$CLAUDE_EFFORT")
    fi
    if [[ -n "$WORKSPACE" ]]; then
        claude_args+=("--add-dir" "$WORKSPACE")
    fi
    # 解決後モデルを記録するため json で受ける（#295）。jq が無い環境では
    # 従来どおり text で受け、モデル記録だけを諦める。
    if $CLAUDE_JSON_MODE; then
        claude_args+=("--output-format" "json")
    else
        claude_args+=("--output-format" "text")
    fi
    if $CLAUDE_WEB; then
        # -p (print) モードは対話的承認ができないため、WebFetch を明示許可する必要がある
        claude_args+=("--allowed-tools=WebFetch")
    fi

    local claude_capture="$OUT_DIR/claude-stdout.txt"
    local claude_errmeta="$OUT_DIR/claude-modelmeta-stderr.txt"
    if $CLAUDE_JSON_MODE; then
        claude_capture="$OUT_DIR/claude-raw.json"
        : > "$claude_errmeta"
    fi

    # **依頼文は引数でなく stdin で渡す（#713）。** 引数で渡すと、`-` で始まる依頼文を CLI が
    # オプションとして読みうる。codex のように `--` を挟んでも足りないことがあった。#713 の作業で、
    # claude（2.1.337）と cursor の agent（2026.12.02）が `--` のあとの `-w` で始まる依頼文を
    # `--worktree` として拾い、依頼文の残りを worktree の名前にして止まった（名前が不正だったので
    # 作られなかったが、正しい形の名前なら worktree を作ってから動く）。同じ claude をその後
    # 走らせ直すと拾わず、agent は 2026.12.04 で拾わなくなった。**拾うかどうかが版や時によって
    # 変わる**ので、引数に置かないのが確実である。
    # 渡すのはこの実行の `$PROMPT` で、here-string なので末尾に改行が1つ付く（保存した prompt.txt と
    # 同じバイト列になる）。prompt.txt を開き直して渡さないのは、同じ出力先を使う別の実行が重なると
    # その実行の依頼文に書き換わりうるからである（実装SO の指摘）。読み終わりが必ず来るので、
    # codex のレーンの #352 の注釈にある stdin の待ちは起きない（リトライは同期で呼ぶので、これまでは
    # 呼び出し元の stdin を受け継いでいた）。約 73KB の依頼文も最後まで読むことを確かめた
    # （claude 2.1.337・agent 2026.12.04）。
    if timeout "$tool_timeout" "$CLAUDE_CMD" "${claude_args[@]}" \
        <<< "$PROMPT" \
        > "$claude_capture" 2> "$OUT_DIR/claude-stderr.txt"; then
        exit_code=0
    else
        exit_code=$?
    fi

    end=$(date +%s)
    elapsed=$((end - start))

    # 本文の取り出しとモデル抽出は classify_result より前に行う。
    # classify_result は claude-stdout.txt の非空判定に依存しているため。
    local body_source="direct"
    local model_source="none"
    CLAUDE_MODEL_RESOLVED="unavailable:query-failed"
    CLAUDE_MODELS_ALL="unavailable:query-failed"
    if $CLAUDE_JSON_MODE; then
        model_source="cli-json"
        if extract_claude_body "$claude_capture" "$OUT_DIR/claude-stdout.txt" "$claude_errmeta"; then
            body_source="json-result"
        else
            # 本文は取り出せなかった。stdout は空なので classify_result は
            # success_empty / timeout_empty 側へ落ち、リトライ判定も正しく働く。
            # 生の出力は claude-raw.json に残っている。
            body_source="extract-failed"
        fi
        extract_claude_models "$claude_capture" "$claude_errmeta"
        # 診断が出ていなければ空ファイルを残さない
        [[ -s "$claude_errmeta" ]] || rm -f "$claude_errmeta"
    fi

    local timeout_status
    timeout_status=$(classify_result "claude" "$exit_code")

    echo "[Claude] 完了 (${elapsed}秒, exit=${exit_code}, status=${timeout_status})"

    {
        echo "tool=claude"
        echo "attempt=$attempt"
        echo "attempt_state=finished"
        echo "timeout_limit_seconds=$tool_timeout"
        echo "model_requested=${CLAUDE_MODEL:-default}"
        echo "effort_requested=${CLAUDE_EFFORT:-default}"
        echo "model_resolved=$CLAUDE_MODEL_RESOLVED"
        echo "models_all=$CLAUDE_MODELS_ALL"
        echo "model_resolved_source=$model_source"
        echo "cli_version=$CLAUDE_CLI_VERSION"
        echo "cli_version_source=$CLI_VERSION_SOURCE"
        echo "so_compare_version=$SO_COMPARE_VERSION"
        echo "body_source=$body_source"
        echo "exit_code=$exit_code"
        echo "timeout_status=$timeout_status"
        echo "elapsed_seconds=$elapsed"
        echo "stdout_lines=$(wc -l < "$OUT_DIR/claude-stdout.txt" | tr -d ' ')"
        echo "stdout_bytes=$(wc -c < "$OUT_DIR/claude-stdout.txt" | tr -d ' ')"
        # 処理の進行を表すのはプロセス本体の stderr なので claude-stderr.txt を採る。
        # モデル抽出の診断を書く claude-modelmeta-stderr.txt は対象にしない。
        echo "stderr_bytes=$(wc -c < "$OUT_DIR/claude-stderr.txt" | tr -d ' ')"
    } | commit_meta claude
}

# shellcheck disable=SC2120
run_cursor() {
    local tool_timeout="${1:-$(base_timeout_for cursor)}"
    local attempt="${2:-1}"
    echo "[Cursor] 実行中... (timeout=${tool_timeout}秒)"
    local start end elapsed exit_code
    write_meta_start cursor "$attempt" "$tool_timeout"
    start=$(date +%s)

    # **`-f` は残し、`--sandbox enabled` で閉じる。**
    #
    # `-f` は `--yolo` の別名で「明示的に拒否されない限りコマンドを許可する」である
    # （`agent --help`）。このレーンがリポジトリを直してコミットした一件（2026-09-14）を受けて
    # 一度は外したが、**`-f` には権限を広げる以外の役目がある** — Cursor 統合ターミナルからの
    # 実行で TTY 分離と Workspace Trust のスキップに要る（`projects/arena-compare/README.md`
    # の「既知の制約」・実装は `arena-compare.sh`）。外すと未信頼の workspace で承認待ちになり
    # timeout する。
    #
    # **実測した（2026-09-14）。`-f` を渡したままでも `--sandbox enabled` が書き込みを止める。**
    # 書き込みを明示的に頼んでもファイルは作られず、レーンはコマンドを提案しただけだった。
    # したがって trust の経路を残したまま、守りは sandbox の側で掛ける。
    local cursor_args=(-p -f --mode ask --sandbox enabled --output-format text)
    if [[ -n "$CURSOR_MODEL" ]]; then
        cursor_args+=(--model "$CURSOR_MODEL")
    fi
    if [[ -n "$WORKSPACE" ]]; then
        cursor_args+=(--workspace "$WORKSPACE")
    fi

    # 依頼文は引数でなく stdin で渡す（#713・理由は run_claude の注釈）。
    if timeout "$tool_timeout" nohup "$CURSOR_CMD" "${cursor_args[@]}" \
        <<< "$PROMPT" \
        > "$OUT_DIR/cursor-stdout.txt" 2> "$OUT_DIR/cursor-stderr.txt"; then
        exit_code=0
    else
        exit_code=$?
    fi

    end=$(date +%s)
    elapsed=$((end - start))

    local timeout_status
    timeout_status=$(classify_result "cursor" "$exit_code")

    echo "[Cursor] 完了 (${elapsed}秒, exit=${exit_code}, status=${timeout_status})"

    {
        echo "tool=cursor"
        echo "attempt=$attempt"
        echo "attempt_state=finished"
        echo "timeout_limit_seconds=$tool_timeout"
        echo "model_requested=${CURSOR_MODEL:-default}"
        # cursor CLI は解決後のモデルを出力しない。json / stream-json に出る model は
        # 表示名（auto を指定したときは "Auto Balance"）であって具体的なモデル ID ではない。
        # 具体名は Cursor 内部の SQLite（~/.cursor/chats/**/store.db）にあるが、
        # 非公開の内部形式なので自動では依存しない（owner 判断・#295）。
        # 手動で辿る手順は canonical/skills/so-compare/SKILL.md に記載している。
        # 空欄にはしない。空欄だと記録漏れと取得不能が区別できなくなる。
        echo "model_resolved=unavailable:cli-not-exposed"
        echo "model_resolved_source=none"
        echo "cli_version=$CURSOR_CLI_VERSION"
        echo "cli_version_source=$CLI_VERSION_SOURCE"
        echo "so_compare_version=$SO_COMPARE_VERSION"
        echo "exit_code=$exit_code"
        echo "timeout_status=$timeout_status"
        echo "elapsed_seconds=$elapsed"
        echo "stdout_lines=$(wc -l < "$OUT_DIR/cursor-stdout.txt" | tr -d ' ')"
        echo "stdout_bytes=$(wc -c < "$OUT_DIR/cursor-stdout.txt" | tr -d ' ')"
        echo "stderr_bytes=$(wc -c < "$OUT_DIR/cursor-stderr.txt" | tr -d ' ')"
    } | commit_meta cursor
}

# --- CLI のバージョンを1度だけ取る（#298） ---
# レーン本体を起動する前に採る。リトライのたびに取り直しても値は変わらないので、
# 1 回で足りる。ここで採った値を各レーンの meta へ書く。
#
# cli_version_source は取得の成否に関わらず preflight-cli-flag で固定する。
# 「どこから取ろうとしたか」を表す欄であり、取得できたかどうかは cli_version 側の
# unavailable:* が表す（claude の model_resolved_source=cli-json が成否に関わらず
# 書かれるのと同じ扱い・#295）。preflight と付けるのは、これがレーン本体の実行後の
# 観測ではなく、事前に別プロセスを起こして採った値だからである。
CLI_VERSION_SOURCE="preflight-cli-flag"
CODEX_CLI_VERSION=""
CLAUDE_CLI_VERSION=""
CURSOR_CLI_VERSION=""
if $RUN_CODEX; then
    CODEX_CLI_VERSION="$(cli_version_for "$CODEX_CMD")"
fi
if $RUN_CLAUDE; then
    CLAUDE_CLI_VERSION="$(cli_version_for "$CLAUDE_CMD")"
fi
if $RUN_CURSOR; then
    CURSOR_CLI_VERSION="$(cli_version_for "$CURSOR_CMD")"
fi

# --- 実行 ---
if $RUN_CODEX; then
    run_codex &
    CODEX_PID=$!
fi

if $RUN_CLAUDE; then
    run_claude &
    CLAUDE_PID=$!
fi

if $RUN_CURSOR; then
    run_cursor &
    CURSOR_PID=$!
fi

# 完了待ち
if $RUN_CODEX; then wait "$CODEX_PID" 2>/dev/null || true; fi
if $RUN_CLAUDE; then wait "$CLAUDE_PID" 2>/dev/null || true; fi
if $RUN_CURSOR; then wait "$CURSOR_PID" 2>/dev/null || true; fi

# --- タイムアウト(出力なし)のリトライ（最大1回） ---
# 今回選んだレーンだけを見る。出力先（-o）を使い回すと、選んでいないレーンの前の回の meta が
# 残っていて、その timeout_empty で選んでいないレーンのリトライが走っていた（#732）。
for tool in codex claude cursor; do
    case "$tool" in
        codex)  $RUN_CODEX  || continue ;;
        claude) $RUN_CLAUDE || continue ;;
        cursor) $RUN_CURSOR || continue ;;
    esac
    meta="$OUT_DIR/${tool}-meta.txt"
    [[ -f "$meta" ]] || continue
    status=$(grep '^timeout_status=' "$meta" | cut -d= -f2 || true)
    tool_status=$(grep '^tool_status=' "$meta" | cut -d= -f2 || true)
    if [[ "$status" == "timeout_empty" && "$tool_status" != "degraded" ]]; then
        retry_timeout=$(retry_timeout_for "$tool")
        echo ""
        echo -e "${C_YELLOW}[${tool}] タイムアウト（出力なし）→ リトライ (${retry_timeout}秒)${C_RESET}"
        # 元の結果をバックアップ
        # raw.json も退避する。claude は生出力をここに置いており、これが
        # 上書きされると1回目の証跡が消える（#295 は証跡を残すための変更である）。
        # 他のレーンには存在しないが、その場合 cp が失敗するだけで害はない。
        for suffix in meta.txt stdout.txt stderr.txt raw.json events.jsonl rollout.jsonl; do
            cp "$OUT_DIR/${tool}-${suffix}" "$OUT_DIR/${tool}-${suffix}.attempt1" 2>/dev/null || true
        done
        # 同期リトライ（延長タイムアウト）。第2引数で試行番号を渡すので、
        # リトライ側の meta は自分が 2 回目であることと、そのとき効いた上限を
        # 自分で持つ（下の追記が届かなくても復元できる・#298）。
        "run_${tool}" "$retry_timeout" 2
        # リトライ情報を metadata に追記（後方互換のため残す）。
        # timeout_limit_seconds が「その試行に効いた上限」、retry_timeout が
        # 「リトライ用に算出した上限」で、リトライ後の meta では同じ値になる。
        {
            echo "retry=1"
            echo "retry_timeout=$retry_timeout"
        } >> "$OUT_DIR/${tool}-meta.txt"
    fi
done

# --- 集計 ---
EXPECTED=0
SUCCEEDED=0
PARTIAL=0
FAILED_COUNT=0
TOOLS_RUN=()

if $RUN_CODEX; then EXPECTED=$((EXPECTED + 1)); TOOLS_RUN+=(codex); fi
if $RUN_CLAUDE; then EXPECTED=$((EXPECTED + 1)); TOOLS_RUN+=(claude); fi
if $RUN_CURSOR; then EXPECTED=$((EXPECTED + 1)); TOOLS_RUN+=(cursor); fi

for tool in "${TOOLS_RUN[@]}"; do
    meta="$OUT_DIR/${tool}-meta.txt"
    if [[ -f "$meta" ]]; then
        ts=$(grep '^timeout_status=' "$meta" | cut -d= -f2 || true)
        tool_status=$(grep '^tool_status=' "$meta" | cut -d= -f2 || true)
        if [[ -n "$tool_status" && "$tool_status" != "not_observed" ]]; then
            if [[ -s "$OUT_DIR/${tool}-stdout.txt" ]]; then
                PARTIAL=$((PARTIAL + 1))
            else
                FAILED_COUNT=$((FAILED_COUNT + 1))
            fi
            continue
        fi
        case "$ts" in
            success)                                      SUCCEEDED=$((SUCCEEDED + 1)) ;;
            success_empty|timeout_partial|error_partial) PARTIAL=$((PARTIAL + 1)) ;;
            *)                             FAILED_COUNT=$((FAILED_COUNT + 1)) ;;
        esac
    else
        FAILED_COUNT=$((FAILED_COUNT + 1))
    fi
done

echo ""
echo "=== 結果サマリ ==="
echo "期待: ${EXPECTED}者 / 成功: ${SUCCEEDED} / 部分: ${PARTIAL} / 失敗: ${FAILED_COUNT}"
echo ""

# --- 個別ツール結果 ---
for tool in "${TOOLS_RUN[@]}"; do
    meta="$OUT_DIR/${tool}-meta.txt"
    if [[ -f "$meta" ]]; then
        meta_elapsed=$(grep '^elapsed_seconds=' "$meta" | cut -d= -f2 || true)
        meta_lines=$(grep '^stdout_lines=' "$meta" | cut -d= -f2 || true)
        meta_bytes=$(grep '^stdout_bytes=' "$meta" | cut -d= -f2 || true)
        meta_status=$(grep '^timeout_status=' "$meta" | cut -d= -f2 || true)
        meta_retry=$(grep '^retry=' "$meta" | cut -d= -f2 || true)

        status_label=""
        case "$meta_status" in
            success)         status_label="${C_GREEN}成功${C_RESET}" ;;
            success_empty)   status_label="${C_YELLOW}成功(出力なし)${C_RESET}" ;;
            timeout_partial) status_label="${C_YELLOW}タイムアウト(部分出力あり)${C_RESET}" ;;
            timeout_empty)   status_label="${C_RED}タイムアウト(出力なし)${C_RESET}" ;;
            error_partial)   status_label="${C_YELLOW}エラー(部分出力あり)${C_RESET}" ;;
            error)           status_label="${C_RED}エラー${C_RESET}" ;;
            # timeout_status が無い = そのレーンの meta が attempt_state=running の
            # まま終わった（試行の途中でレーンが落ちた）。集計では失敗側に数えて
            # いるが、無表示だと原因を追えないので状態として出す。
            *)               status_label="${C_RED}未確定(試行が完了していない)${C_RESET}" ;;
        esac
        tool_status=$(grep '^tool_status=' "$meta" | cut -d= -f2 || true)
        case "$tool_status" in
            degraded) status_label="${C_YELLOW}ツールの障害を検知（通常SOには数えない）${C_RESET}" ;;
            unknown) status_label="${C_YELLOW}ツールの障害を確認できない（通常SOには数えない）${C_RESET}" ;;
        esac
        retry_label=""
        if [[ "${meta_retry:-}" == "1" ]]; then
            retry_label=" (リトライ済)"
        fi

        echo -e "[$tool] ${meta_elapsed}秒 / ${meta_lines}行 / ${meta_bytes}bytes / ${status_label}${retry_label}"
    fi
done

# --- 警告・エラー ---
if (( PARTIAL > 0 )); then
    echo ""
    echo -e "${C_YELLOW}[WARNING] 部分成功です。${SUCCEEDED}/${EXPECTED} 者のみ完全応答。2者レビューには再実行が必要な場合があります${C_RESET}"
fi
if (( FAILED_COUNT > 0 && SUCCEEDED + PARTIAL == 0 )); then
    echo ""
    echo -e "${C_RED}[ERROR] 全プロバイダ失敗。以下を確認してください:${C_RESET}"
    echo "  - SO_TIMEOUT / SO_CLAUDE_TIMEOUT を増やす（現在: codex/cursor=${SO_TIMEOUT}秒 claude=${SO_CLAUDE_TIMEOUT}秒）"
    echo "  - ネットワーク接続・API キーの状態"
    echo "  - -w でワークスペースパスを渡す方式に切り替え"
fi

echo ""
echo "=== ファイル一覧 ==="
ls -la "$OUT_DIR"/

echo ""
echo "結果確認:"
for tool in "${TOOLS_RUN[@]}"; do
    echo "  cat $OUT_DIR/${tool}-stdout.txt"
done

# --- 構造化 exit code ---
if (( SUCCEEDED == EXPECTED )); then
    exit 0
elif (( SUCCEEDED + PARTIAL > 0 )); then
    exit 1
else
    exit 2
fi
