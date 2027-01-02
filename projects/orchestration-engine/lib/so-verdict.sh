# shellcheck shell=bash
# shellcheck disable=SC2034  # SO_VERDICT_* は source 元 verb が読む global-return 値（envelope.sh と同方式）
# so-verdict.sh — SO レーン verdict の抽出/集約/dissent 構築/exit code（source 専用）
#
# oe-refute（設計SO）と oe-review（実装SO）が共有する VERDICT ロジックを一元化する。
# 両 verb は so-compare のレーン別 stdout（<provider>-stdout.txt）から VERDICT/REASON を
# 抽出し、conservative に集約（1 レーンでも refuted → 全体 refuted。verdict を取れない
# レーンは survived 扱いにせず error とし survived 確定を阻む保守側）して dissent JSON を
# 組み、verdict で exit する。この4処理を共有し、verb 固有なのは集約 REASON の文言のみ
# （so_verdict_aggregate の phrase 引数で渡す）。
#
# 由来: #196。PR #195（#194）で oe-review が oe-refute から複製したロジック（#184 Fix 1 の
# VERDICT token 切り出し堅牢化を含む）を共有化し drift risk を解消する純リファクタ。
#
# bash 3.2/5.2 両対応: 連想配列・nameref（local -n）を使わず、文書化したグローバル変数で
# 戻り値を返す（lib/envelope.sh と同じ global-return 規約）。呼び出し側は set -euo pipefail
# 前提（各抽出は grep 不一致を `|| true` で吸収する）。

# _so_verdict_text <file>: 判定を読むための本文を stdout に出す（#446）。
# 出力に UTF-8 として不正なバイトが混じると、UTF-8 のロケールでは grep がファイル全体をバイナリとみなすか、
# cut と awk が止まり、書いてある判定を数えられない。不正なバイトだけを U+FFFD に置き換え、あとは妥当な
# ファイルと同じ規則で読む（LC_ALL=C で読むと、全角の空白や日本語の文字の区切り方が変わり、refuted の行を
# 見落としたり `survivedではない` を survived と読んだりする）。妥当なファイルは1バイトも変えない。
# 置き換えたファイルでは、不正なバイトか単語の文字がすぐ後ろに続く survived を数えない（`_` を足して単語を
# 続ける）。前者は続きが壊れて読めず、後者は C のロケールでは日本語の文字が区切りに見えるからである。
# 持ちこたえた側へ誤るのを避けるためなので、refuted にはしない。
# iconv は使わない。macOS の iconv は妥当なファイルを不正と判定することがある（scripts/so-compare.sh の
# is_valid_utf8_file の説明）。perl が無い環境では、いままでどおりファイルをそのまま読む。
_so_verdict_text() {
  if ! command -v perl >/dev/null 2>&1; then cat -- "$1"; return; fi
  # shellcheck disable=SC2016  # perl の変数で、シェルに展開させない
  perl -MEncode -e '
    open my $fh, "<:raw", $ARGV[0] or exit 1;
    local $/;
    my $raw = <$fh> // "";
    my $text = Encode::decode("UTF-8", $raw, Encode::LEAVE_SRC);
    my $out = Encode::encode("UTF-8", $text);
    if ($out ne $raw) {
      $text =~ s/(survived)(?=[\w\x{FFFD}])/$1_/gi;
      $out = Encode::encode("UTF-8", $text);
    }
    binmode STDOUT;
    print $out;
  ' "$1"
}

# #515: 有効なVERDICTが1件の場合だけ、その判定と続く最初のREASONを採る。
# 認識するtokenは従来のgrepと同じ。awk -vには行番号だけを渡すことで、
# 理由のバックスラッシュ等をawkに再解釈させない。placeholderは件数に含めず、
# 次のVERDICTラベル（未記入の例も含む）が出たら理由を読む範囲を閉じる。
_so_verdict_extract() {
  local f="$1" field="$2" numbers result
  numbers=""
  if [[ -s "$f" ]]; then
    numbers="$(_so_verdict_text "$f" | grep -a -niE '^[[:space:]]*VERDICT:[[:space:]]*(refuted|survived)\b' | LC_ALL=C cut -d: -f1 | tr '\n' ' ' || true)"
  fi
  if [[ -s "$f" ]] && result="$(_so_verdict_text "$f" | awk -v lines="$numbers" -v field="$field" '
      BEGIN {
        count = lines ~ /^ *$/ ? 0 : split(lines, positions, " ")
        target = positions[1] + 0
      }
      { lower = tolower($0) }
      NR == target {
        match(lower, /^[[:space:]]*verdict:[[:space:]]*/)
        verdict = substr(lower, RLENGTH + 1)
        sub(/[^a-z].*$/, "", verdict)
        in_result = 1
        next
      }
      in_result && lower ~ /^[[:space:]]*verdict:/ { in_result = 0 }
      in_result && !found && match(lower, /^[[:space:]]*reason:[[:space:]]*/) {
        reason = substr($0, RLENGTH + 1)
        found = 1
      }
      END {
        if (field == "verdict") print (count == 1 ? verdict : "unknown")
        else if (field == "reason" && count == 1) printf "%s", reason
        else if (field == "error") {
          if (count > 1) printf "VERDICT 行が複数あります（%d件）。判定不能のため通常SOには数えません", count
          else printf "VERDICT 行を取得できませんでした（レーン出力なし/形式不正）"
        }
      }
    ')"; then
    printf '%s' "$result"
  else
    case "$field" in
      verdict) printf 'unknown' ;;
      error) printf 'VERDICT 行を取得できませんでした（レーン出力なし/形式不正）' ;;
    esac
  fi
}

# stdout: refuted | survived | unknown。複数の有効な判定は同値でもunknown。
so_verdict_extract_verdict() { _so_verdict_extract "$1" verdict; }

# 一意な判定の後、次のVERDICTラベルまでにある最初のREASON（無ければ空）。
so_verdict_extract_reason() { _so_verdict_extract "$1" reason; }

# _so_verdict_meta_abnormal <timeout_status> <exit_code> <attempt_state>
#   #516: so-compare の meta がレーンの正常終了を示さないとき、理由の文言を出す（正常なら何も出さない）。
#   timeout_partial / error_partial のように本文が残っていても、途中で切れた・非ゼロで終わった
#   レーンの VERDICT は数えない。キーの無い旧 meta は従来どおり本文だけで判定する。
#   success_empty は本文が空なので、抽出の側で「出力なし/形式不正」の error になる。
#   attempt_state（#298）が finished でない meta は試行の途中で止まった記録なので、これも数えない
#   （so-compare 自身も失敗に数える）。attempt_state の無い旧 meta はこの検査に掛からない。
_so_verdict_meta_abnormal() {
  local ts="$1" ec="$2" state="${3:-}" what
  if [[ -n "$state" && "$state" != "finished" ]]; then
    printf 'レーンの試行が完了していません（attempt_state=%s）。通常SOには数えません' "$state"
    return 0
  fi
  case "$ts" in
    ""|success|success_empty)
      if [[ -z "$ec" || "$ec" == "0" ]]; then return 0; fi
      what="レーンが非ゼロで終了しました" ;;
    timeout_*) what="レーンがタイムアウトで打ち切られました" ;;
    error*)    what="レーンが非ゼロで終了しました" ;;
    *)         what="レーンの終わり方が正常終了ではありません" ;;
  esac
  printf '%s（timeout_status=%s exit_code=%s）。通常SOには数えません' "$what" "${ts:-なし}" "${ec:-なし}"
}

# so_verdict_collect_lanes <output_dir> <providers_csv>
#   <output_dir>/<provider>-stdout.txt をレーンとして回し、以下のグローバルを populate する
#   （本関数が呼び出しごとに初期化する）。Bash 3.2 互換: 連想配列を使わず並行配列で扱う。
#     SO_VERDICT_LANE_NAMES[]    レーン名（= provider 名）
#     SO_VERDICT_LANE_VERDICTS[] refuted | survived | error
#     SO_VERDICT_LANE_NOTES[]    各レーンの REASON（error はその理由の文言）
#     SO_VERDICT_REFUTED_COUNT / SO_VERDICT_SURVIVED_COUNT / SO_VERDICT_ERROR_COUNT
#     SO_VERDICT_TOTAL_LANES
#   verdict を取れないレーンは error 扱いとし、survived にしない（保守側に倒す）。
#   <provider>-meta.txt の tool_status（#448）・timeout_status と exit_code と attempt_state（#516）が
#   正常終了を示さないレーンも、本文の VERDICT に関わらず error にする。
so_verdict_collect_lanes() {
  local output_dir="$1" providers_csv="$2"
  local _providers prov stdout_file meta_file v note tool_status timeout_status exit_code attempt_state abnormal
  SO_VERDICT_LANE_NAMES=()
  SO_VERDICT_LANE_VERDICTS=()
  SO_VERDICT_LANE_NOTES=()
  SO_VERDICT_REFUTED_COUNT=0
  SO_VERDICT_SURVIVED_COUNT=0
  SO_VERDICT_ERROR_COUNT=0
  IFS=',' read -r -a _providers <<< "$providers_csv"
  for prov in ${_providers[@]+"${_providers[@]}"}; do
    stdout_file="${output_dir}/${prov}-stdout.txt"
    meta_file="${output_dir}/${prov}-meta.txt"
    # #448: metaの劣化を本文のVERDICTで上書きしない。新しい観測キーだけを
    # 消費し、キーの無い旧metaの一般的な判定は変えない。
    # #516: 同じ理由で、終了コードとタイムアウト状態も本文より先に見る。
    # LC_ALL=C で読む（#446）。macOS の sed は不正なバイトの行で止まり、その先のキーを「無い」と読ませる。
    tool_status=""
    timeout_status=""
    exit_code=""
    attempt_state=""
    if [[ -f "$meta_file" ]]; then
      tool_status="$(LC_ALL=C sed -n 's/^tool_status=//p' "$meta_file")"
      timeout_status="$(LC_ALL=C sed -n 's/^timeout_status=//p' "$meta_file")"
      exit_code="$(LC_ALL=C sed -n 's/^exit_code=//p' "$meta_file")"
      attempt_state="$(LC_ALL=C sed -n 's/^attempt_state=//p' "$meta_file")"
    fi
    if [[ -n "$tool_status" && "$tool_status" != "not_observed" ]]; then
      abnormal="ツールの障害または観測不能のため通常SOには数えません"
    else
      abnormal="$(_so_verdict_meta_abnormal "$timeout_status" "$exit_code" "$attempt_state")"
    fi
    if [[ -n "$abnormal" ]]; then
      v="error"
    else
      v="$(so_verdict_extract_verdict "$stdout_file")"
    fi
    case "$v" in
      refuted)  note="$(so_verdict_extract_reason "$stdout_file")"; SO_VERDICT_REFUTED_COUNT=$((SO_VERDICT_REFUTED_COUNT + 1)) ;;
      survived) note="$(so_verdict_extract_reason "$stdout_file")"; SO_VERDICT_SURVIVED_COUNT=$((SO_VERDICT_SURVIVED_COUNT + 1)) ;;
      *)
        v="error"
        if [[ -n "$abnormal" ]]; then
          note="$abnormal"
        else
          note="$(_so_verdict_extract "$stdout_file" error)"
        fi
        SO_VERDICT_ERROR_COUNT=$((SO_VERDICT_ERROR_COUNT + 1)) ;;
    esac
    SO_VERDICT_LANE_NAMES+=("$prov")
    SO_VERDICT_LANE_VERDICTS+=("$v")
    SO_VERDICT_LANE_NOTES+=("$note")
  done
  SO_VERDICT_TOTAL_LANES=${#SO_VERDICT_LANE_NAMES[@]}
}

# so_verdict_aggregate <refuted_phrase> <survived_phrase>
#   so_verdict_collect_lanes 後の count グローバルから conservative 集約し、以下を設定する:
#     SO_VERDICT_VERDICT  refuted | survived
#     SO_VERDICT_REASON   集約理由（1 行）
#   exploration 既定: 1 レーンでも refuted → 全体 refuted。survived は全レーン survived のとき
#   のみ。error/unknown が 1 つでもあれば survived 確定不可 → conservative に refuted へ倒す。
#   verb 固有の文言だけ phrase 引数で渡す（refuted/survived 句。error 句は両 verb 共通で固定）。
so_verdict_aggregate() {
  local refuted_phrase="$1" survived_phrase="$2"
  if [[ "$SO_VERDICT_REFUTED_COUNT" -gt 0 ]]; then
    SO_VERDICT_VERDICT="refuted"
    SO_VERDICT_REASON="${SO_VERDICT_REFUTED_COUNT}/${SO_VERDICT_TOTAL_LANES} レーンが ${refuted_phrase}（conservative 集約: 1 レーン refuted で全体 refuted）"
  elif [[ "$SO_VERDICT_SURVIVED_COUNT" -eq "$SO_VERDICT_TOTAL_LANES" && "$SO_VERDICT_TOTAL_LANES" -gt 0 ]]; then
    SO_VERDICT_VERDICT="survived"
    SO_VERDICT_REASON="全 ${SO_VERDICT_TOTAL_LANES} レーンが${survived_phrase}"
  else
    SO_VERDICT_VERDICT="refuted"
    SO_VERDICT_REASON="verdict 未確定のレーンあり（refuted=${SO_VERDICT_REFUTED_COUNT} survived=${SO_VERDICT_SURVIVED_COUNT} error=${SO_VERDICT_ERROR_COUNT}）。survived を確定できないため conservative に refuted"
  fi
}

# so_verdict_dissent_json
#   so_verdict_collect_lanes 後の並行配列から dissent JSON 配列を stdout に出力する。
#   [{lane,verdict,note}, ...]。Bash 3.2 互換に並行配列を jq の --arg へ渡す。
so_verdict_dissent_json() {
  local args=() i=0 jq_prog
  while [[ "$i" -lt "$SO_VERDICT_TOTAL_LANES" ]]; do
    args+=(--arg "lane${i}" "${SO_VERDICT_LANE_NAMES[$i]}")
    args+=(--arg "verdict${i}" "${SO_VERDICT_LANE_VERDICTS[$i]}")
    args+=(--arg "note${i}" "${SO_VERDICT_LANE_NOTES[$i]}")
    i=$((i + 1))
  done
  jq_prog="["
  i=0
  while [[ "$i" -lt "$SO_VERDICT_TOTAL_LANES" ]]; do
    [[ "$i" -eq 0 ]] || jq_prog="${jq_prog},"
    jq_prog="${jq_prog}{lane:\$lane${i},verdict:\$verdict${i},note:\$note${i}}"
    i=$((i + 1))
  done
  jq_prog="${jq_prog}]"
  jq -cn ${args[@]+"${args[@]}"} "$jq_prog"
}

# so_verdict_exit
#   SO_VERDICT_VERDICT を見て exit する（advisory: refuted→3 / else→0。stdout JSON が正本）。
#   source 元スクリプトの最終行で呼ぶ（同一プロセスなので exit が伝播する）。
so_verdict_exit() {
  if [[ "$SO_VERDICT_VERDICT" == "refuted" ]]; then
    exit 3
  fi
  exit 0
}
