#!/usr/bin/env bash
set -euo pipefail

# knowledge-list.sh — negative knowledge store item の列挙（read-only・match（突合）・#273）
#
# 使い方:
#   knowledge-list                         # 既定: git HEAD tree から committed item を蒸留木横断で列挙
#   knowledge-list --json                  # JSON オブジェクト（メタ + items + malformed）
#   knowledge-list --strict                # skipped>0 なら exit 1（match の手順は常に --strict）
#   knowledge-list --include-uncommitted   # disk（未 commit 含む）を filesystem find で列挙
#   knowledge-list <items-dir | item.md>   # 明示指定（テスト・単一木・disk 読み）
#   OE_KNOWLEDGE_REPO_ROOT=/path ...       # repo root（発見の基点）を上書き（テスト決定化）
#
# Exit codes:
#   0 = 列挙成功（skipped があっても既定は 0）
#   1 = --strict かつ skipped > 0（malformed / 非 ULID を検出。match の完全性信号）
#   2 = 環境エラー（git 非在 / HEAD 不成立 / jq・yq 未導入 / jq の評価失敗 / awk の失敗 / usage / repo root 不明）
#
# 位置づけ:
#   negative knowledge ループの match（突合）の read-only 列挙 verb。統括が brief を組む時に候補を
#   一望するためのもので、検証は別コマンド validate-knowledge が担う（本 verb は validator ではない）。
#   既定は「committed 状態 store」の意味に合わせ HEAD tree snapshot を列挙する（index/working-tree
#   でなく commit tree ＝ staged-but-uncommitted は含めない）。設計正本は
#   projects/orchestration-engine/docs/discussions/2026-07-21-discussion-negative-knowledge-loop-foundation.md。
#
# 発見と可搬性:
#   item の置き場は関係で解く（収穫元 episode と同じ蒸留木の knowledge/items/ ＝ source.ref と同木）。
#   repo 固有パスは焼かず、repo root 下の knowledge/items/ 直下 ULID item を横断列挙する。列挙対象は
#   厳密 regex `(^|/)knowledge/items/[^/]+\.md$` かつ basename が ULID の .md のみ（items/ 直下・非再帰）。
#   これは validate-knowledge の directory mode（非再帰・items/ 直下）と対象集合を一致させるため。
#
# malformed の扱い（黙って落とさない）:
#   frontmatter が壊れた / 非 ULID 名の item は stdout に flagged row（status=MALFORMED・path・
#   ULID ファイル名から復元した id）で surface し skipped に数える。stderr のみに出さないのは、
#   stdout を消費するモデル統括に見落としを可視化するため（match の false-negative-zero 方針）。
#
# observations の集計と制御候補（control（制御）の v0・#274）:
#   各 item の observations を集計し（state ごとの件数）、制御候補（status: active かつ harmful /
#   contradicted の観測を持つ）を提示する。read-only で item は書き換えない。status 遷移は人間が
#   別 PR で行う（規則は canonical spec の knowledge 節）。以下は gate 2 設計SO（#274）の確定事項:
#     - 集計と候補判定に使うのは要素スキーマを満たすレコードのみ。満たさないものは invalid に数える
#       （壊れたレコードから制御候補を立てない）。
#     - 満たさないもののうち、state が harmful / contradicted のものは件数を別に出す（--json の
#       observations_malformed_adverse と、human の integrity 注記・#534）。悪い観測が書式の崩れで
#       埋もれないようにするためで、制御候補の条件は変えない。state の文字列が一致するものだけを
#       数える（つづりの誤りや、state が文字列でない要素は数えない。配列でなければ null）。
#     - observations が壊れている item は、件数に関係なく human に必ず 1 行出す（黙殺しない）。
#     - --strict の exit 契約は変えない（skipped>0 のみ。skipped は「item を列挙できなかった」信号）。
#       台帳の壊れは meta の integrity_issues と human 行で可視化し、スキーマ完全性は二段目の
#       validate-knowledge が見る（列挙のあとに検証を回す二段チェック）。
#     - --json は additive（既存キーは不変・schema_version は breaking change のときだけ上げる）。

JSON=0
STRICT=0
INCLUDE_UNCOMMITTED=0
VERBOSE=0
POSITIONAL=()

for arg in "$@"; do
  case "$arg" in
    --json) JSON=1 ;;
    --strict) STRICT=1 ;;
    --include-uncommitted) INCLUDE_UNCOMMITTED=1 ;;
    --verbose) VERBOSE=1 ;;
    -h|--help)
      sed -n '3,18p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*)
      echo "Usage: $0 [--json] [--strict] [--include-uncommitted] [--verbose] [<items-dir | item.md> ...]" >&2
      exit 2
      ;;
    *) POSITIONAL+=("$arg") ;;
  esac
done

log() { if [[ "$VERBOSE" -eq 1 ]]; then echo "[knowledge-list] $*" >&2; fi; }

for dep in jq yq; do
  if ! command -v "$dep" >/dev/null 2>&1; then
    echo "ERROR: $dep is not installed" >&2
    exit 2
  fi
done

ULID_RE='^[0-9A-HJKMNP-TV-Z]{26}$'                  # 26字・Crockford Base32（§5 準拠）
ITEM_PATH_RE='(^|/)knowledge/items/[^/]+\.md$'      # items/ 直下の .md（非再帰・厳密）

# observations 要素スキーマの述語（#274）。validate-knowledge.sh の同名定義と同じ判定であることは
# tests/test_knowledge_list.sh の contract テストが固定する（2 コマンドは standalone 配布のため共有
# ライブラリを持たない。述語の二重化は同一 fixture を両方に流すテストで縛る）。
#   cal_ok    : 暦妥当性（jq の strptime は 2026-02-29 等を通すため純 jq で見る）
#   states    : state の enum（宣言順。集計の表示順もこれに合わせる）
#   ref_ok    : ref の hygiene。closed allow-list（trim 後に #<数字> / <owner>/<repo>#<数字> /
#               <scheme>://URL の3形だけ許可し、他は不合致＝invalid 扱い。owner 決定 2026-07-25）
#   obs_valid : 要素が完全にスキーマを満たすか（集計・候補判定に使うのはこれが true のものだけ）
# shellcheck disable=SC2016  # jq プログラムなので単一引用が正しい（shell 展開させない）
JQ_KNOWLEDGE_DEFS='
def cal_ok:
  if (type != "string") then false
  elif (test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") | not) then false
  else
    (.[0:4] | tonumber) as $y
    | (.[5:7] | tonumber) as $m
    | (.[8:10] | tonumber) as $d
    | if ($m < 1) or ($m > 12) or ($d < 1) then false
      else
        (if $m == 2 then (if ((($y % 4) == 0) and (($y % 100) != 0)) or (($y % 400) == 0) then 29 else 28 end)
         elif ($m == 4) or ($m == 6) or ($m == 9) or ($m == 11) then 30
         else 31 end) as $max
        | $d <= $max
      end
  end;
def states: ["no_opportunity","injected_not_used","followed","contradicted","harmful","outcome_unknown","externally_verified"];
def known: ["date","ref","state","note"];
def ref_trim: gsub("^[[:space:]]+"; "") | gsub("[[:space:]]+$"; "");
def ref_ok:
  ref_trim
  | test("\\A#[0-9]+\\z")
    or test("\\A[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*#[0-9]+\\z")
    or test("\\A[A-Za-z][A-Za-z0-9+.-]*://[^[:space:]]+\\z");
def obs_valid:
  . as $o
  | (($o | type) == "object")
    and ($o | has("date")) and (($o.date | type) == "string") and ($o.date | cal_ok)
    and ($o | has("ref")) and (($o.ref | type) == "string") and (($o.ref | gsub("\\s"; "")) != "") and ($o.ref | ref_ok)
    and ($o | has("state")) and (($o.state | type) == "string") and ((states | index($o.state)) != null)
    and (if ($o | has("note")) then (($o.note | type) == "string") and (($o.note | gsub("[[:space:]]"; "")) != "") and (($o.note | test("[\n\r]")) | not) else true end)
    and (((($o | keys) - known) | length) == 0);
'

# --- repo root（発見の基点）---
REPO_ROOT="${OE_KNOWLEDGE_REPO_ROOT:-}"
if [[ -z "$REPO_ROOT" ]]; then
  REPO_ROOT="$(git -C "$(pwd)" rev-parse --show-toplevel 2>/dev/null || true)"
fi
# 末尾スラッシュを剥がす。残すと "${abs#"$REPO_ROOT"/}" の prefix 除去が失敗し item_ref が絶対パスに
# なって漏れる（repo 相対パス契約・可搬性を破る・実装SO 指摘）。
REPO_ROOT="${REPO_ROOT%/}"

# 発見モードの決定と source ラベル
MODE=""
if [[ "${#POSITIONAL[@]}" -gt 0 ]]; then
  MODE="explicit"
  SOURCE_LABEL="explicit-paths"
elif [[ "$INCLUDE_UNCOMMITTED" -eq 1 ]]; then
  MODE="disk"
  SOURCE_LABEL="worktree"
else
  MODE="git-head"
  SOURCE_LABEL="git-head"
fi

# 既定（git-head）は git repo と HEAD を必須にする（案A へ暗黙 fallback しない・§9 DJ-C）。
# HEAD は実行開始時に具体 SHA へ固定する（列挙と blob 読み出しで同一 snapshot を保証・
# 実行中に HEAD が動いても旧 tree のパスと新 tree の内容が混ざらない・実装SO 指摘）。
HEAD_SHA=""
if [[ "$MODE" == "git-head" ]]; then
  if [[ -z "$REPO_ROOT" ]]; then
    echo "ERROR: not inside a git repository (use --include-uncommitted or pass explicit paths)" >&2
    exit 2
  fi
  if ! HEAD_SHA="$(git -C "$REPO_ROOT" rev-parse --verify -q HEAD 2>/dev/null)"; then
    echo "ERROR: HEAD is not resolvable in $REPO_ROOT (no commits yet?)" >&2
    exit 2
  fi
fi
if [[ "$MODE" == "disk" && -z "$REPO_ROOT" ]]; then
  echo "ERROR: repo root unknown for --include-uncommitted (set OE_KNOWLEDGE_REPO_ROOT or run inside a git repo)" >&2
  exit 2
fi

# --- 出力アキュムレータ ---
ITEMS_JSON=()      # 正常 item の JSON オブジェクト
MALFORMED_JSON=()  # 崩れ item の JSON オブジェクト
LISTED=0
SKIPPED=0
CONTROL_CANDIDATES=0  # 制御候補（status: active + adverse な観測）の item 数（#274）
INTEGRITY_ISSUES=0    # observations 台帳が壊れている item 数（非配列 or invalid なレコードあり）

# excerpt: 本文の先頭「内容行」を返す（見出しは skip・引用/箇条書き marker は剥がす・意味要約ではない）。
# 文字数上限で必ず切り詰める（空白の有無に依らず）。無制限だと巨大 1 行が jq の argv 上限を超え
# `Argument list too long` で exit code 契約を破る DoS になるため（実装SO 指摘）。UTF-8 ロケール前提で
# `${line:0:max}` は文字境界で切る（多バイト文字を割らない → jq の UTF-8 破損を避ける）。
# v0 の既知の限界（意図的 defer・実装SO 指摘）: `LC_ALL=C` 等の非 UTF-8 ロケールでは `${line:0:max}` が
# バイト境界で切り、切詰め時のみ末尾の 1 文字が jq で U+FFFD に置換されうる（crash や exit 契約違反は
# 起きない・excerpt は preview で正本は item 本体）。配備ロケールは UTF-8。
excerpt_of() {
  local body="$1" line max=200 prog
  # 入力を最後まで読み切り（早期 exit しない）先頭の「内容行」を END で返す。早期 exit すると
  # 巨大 body で producer が SIGPIPE を受け pipefail を誤発火させるため（実装SO 指摘）。
  # shellcheck disable=SC2016  # awk プログラムなので単一引用が正しい（shell 展開させない）
  prog='
    found { next }
    { l=$0
      sub(/^[[:space:]]+/,"",l)
      if (l=="") next
      if (l ~ /^#{1,6}[[:space:]]/) next
      sub(/^>[[:space:]]?/,"",l)
      sub(/^[-*+][[:space:]]+/,"",l)
      sub(/^[0-9]+\.[[:space:]]+/,"",l)
      sub(/^[[:space:]]+/,"",l)
      if (l=="") next
      result=l; found=1 }
    END { print result }
  '
  # awk の失敗は、データでも環境でも終了コードが同じ（macOS の awk ではどちらも 2）なので、終了コード
  # では分けられない。UTF-8 ロケールでは、先頭の内容行に文字として読めないバイトがあると正規表現の sub
  # が失敗する（データ）。そこで失敗したときだけ同じ入力を LC_ALL=C でもう1回走らせ、C でも失敗したら
  # 環境エラーとして 1 を返す（呼び出し側が ERROR と exit 2 にする・#442）。C で成功したらデータの不備
  # と見て、従来どおり失敗した awk の出力（空）のまま進める。1回目だけ一時的な環境の理由で失敗し、2回目が
  # 成功した場合も同じ扱いになる（変更前と同じ結果で、悪くはならない・実装SO 指摘）。この関数は `$(...)`
  # の中で呼ぶ。bash 3.2 と、inherit_errexit を付けていない bash 5 では、その中で set -e が効かない。
  # 呼び出し側は `if !` の条件でもあるので、どのバージョンでも効かない。ここで 1 を返さないと、awk の失敗が空の
  # excerpt として後段へ流れる。
  if ! line="$(awk "$prog" <<<"$body")"; then
    if ! LC_ALL=C awk "$prog" <<<"$body" >/dev/null 2>&1; then
      return 1
    fi
  fi
  if [[ "${#line}" -gt "$max" ]]; then
    line="${line:0:max} …"
  fi
  printf '%s' "$line"
}

# process_item <item_ref> <content> — 1 件を解析し ITEMS/MALFORMED に積む。
process_item() {
  local item_ref="$1" content="$2"
  local bn id_from_name row
  bn="${item_ref##*/}"
  id_from_name="${bn%.md}"

  # jq の評価失敗は item の不備ではなく環境エラーなので、このスクリプトの jq の呼び出しはすべて
  # ERROR を出して exit 2 で止める（#424・#427）。`$(...)` の終了コードを捨てると、何も出さずに
  # exit 5 で終わるか、失敗が空の値として後段へ流れて出力の一部が黙って消える。jq は正当な空や
  # false を終了コード 0 で返すので、終了コードが 0 でないときだけを失敗として扱う。
  # awk の失敗も環境エラーとして ERROR と exit 2 で止める（#442）。ただし awk は、終了コードがプログラム
  # 自身の信号である箇所（frontmatter）と、データで失敗しうる箇所（excerpt）があるので、分け方はそれぞれの
  # 箇所のコメントに書く。

  # 非 ULID 名は items/ の型付き store 規約に反する → flagged（黙って落とさない）
  if [[ ! "$id_from_name" =~ $ULID_RE ]]; then
    if ! row="$(jq -n --arg ref "$item_ref" --arg reason "non-ULID filename in knowledge/items/" \
        '{item_ref:$ref, status:"MALFORMED", reason:$reason, id:null}' 2>/dev/null)"; then
      echo "ERROR: failed to build the MALFORMED row with jq at $item_ref (environment error)" >&2
      exit 2
    fi
    MALFORMED_JSON+=("$row")
    SKIPPED=$((SKIPPED + 1))
    return
  fi

  # frontmatter block を 1 パスで抽出 + delimiter 検査（1行目 '---' + 閉じ '---'）。入力を最後まで
  # 読み切る（早期 exit しない）ため、巨大 body でも producer が SIGPIPE で pipefail を誤発火させない
  # （実装SO 指摘）。閉じ '---' 欠落を「EOF まで全部 frontmatter」と誤解釈して valid 扱いする偽成功も
  # ここで防ぐ（validator と整合）。
  # 区切りが無いことはプログラム自身が exit 1 で知らせるので、1 だけを item の不備（MALFORMED）とし、
  # それ以外の 0 でない値は awk 自身の失敗（環境エラー）として exit 2 で止める（#442）。macOS の awk は
  # 自分の失敗で 2 を返す。awk の実装が自分の失敗で 1 を返す場合は、従来どおり MALFORMED に落ちる。
  local fm json fm_rc=0
  fm="$(awk '
      NR==1 { if ($0!="---") bad=1; next }
      !closed && $0=="---" { closed=1; next }
      !closed { fm = fm $0 "\n" }
      END { if (bad || !closed) exit 1; printf "%s", fm }
    ' <<<"$content")" || fm_rc=$?
  if [[ "$fm_rc" -ne 0 && "$fm_rc" -ne 1 ]]; then
    echo "ERROR: failed to extract the frontmatter with awk at $item_ref (environment error, not a malformed item)" >&2
    exit 2
  fi
  if [[ "$fm_rc" -eq 1 ]]; then
    if ! row="$(jq -n --arg ref "$item_ref" --arg id "$id_from_name" --arg reason "frontmatter delimiter block not found (opening/closing '---')" \
        '{item_ref:$ref, status:"MALFORMED", reason:$reason, id:$id}' 2>/dev/null)"; then
      echo "ERROR: failed to build the MALFORMED row with jq at $item_ref (environment error)" >&2
      exit 2
    fi
    MALFORMED_JSON+=("$row")
    SKIPPED=$((SKIPPED + 1))
    return
  fi
  # 「空白だけか」は glob で見る（validate-knowledge.sh と同じ形・理由も同スクリプトの frontmatter
  # 判定のコメント）。置換 ${x//[[:space:]]/} は bash 3.2 で長い frontmatter に実用的な時間で終わらない（#419）。
  if [[ "$fm" != *[![:space:]]* ]]; then
    if ! row="$(jq -n --arg ref "$item_ref" --arg id "$id_from_name" --arg reason "missing or empty frontmatter" \
        '{item_ref:$ref, status:"MALFORMED", reason:$reason, id:$id}' 2>/dev/null)"; then
      echo "ERROR: failed to build the MALFORMED row with jq at $item_ref (environment error)" >&2
      exit 2
    fi
    MALFORMED_JSON+=("$row")
    SKIPPED=$((SKIPPED + 1))
    return
  fi
  # yq の失敗と root の型の不一致は item の不備なので MALFORMED（root_type は空か object 以外のまま）。
  # root の型を読む jq の評価失敗は環境エラーなので exit 2 で止める（validate-knowledge.sh と同じ扱い・
  # #424）。`|| true` で空へ丸めると、正常な item が MALFORMED として skip される。
  local root_type=""
  if json="$(printf '%s\n' "$fm" | yq -p=yaml -o=json '.' 2>/dev/null)"; then
    if ! root_type="$(jq -r 'type' <<<"$json" 2>/dev/null)"; then
      echo "ERROR: failed to evaluate the frontmatter root type with jq at $item_ref (environment error, not a malformed item)" >&2
      exit 2
    fi
  fi
  if [[ "$root_type" != "object" ]]; then
    if ! row="$(jq -n --arg ref "$item_ref" --arg id "$id_from_name" --arg reason "malformed YAML frontmatter" \
        '{item_ref:$ref, status:"MALFORMED", reason:$reason, id:$id}' 2>/dev/null)"; then
      echo "ERROR: failed to build the MALFORMED row with jq at $item_ref (environment error)" >&2
      exit 2
    fi
    MALFORMED_JSON+=("$row")
    SKIPPED=$((SKIPPED + 1))
    return
  fi

  # 本文の切り出しは文字列の比較と出力だけで、データでは失敗しないので、0 でなければ環境エラーとする。
  # 終了コードを見ないと、何も出さずに awk の終了コードで止まる（#442）。
  local body excerpt
  if ! body="$(printf '%s\n' "$content" | awk 'NR==1&&$0=="---"{f=1;next} f==1&&$0=="---"{f=2;next} f==2{print}')"; then
    echo "ERROR: failed to extract the body with awk at $item_ref (environment error)" >&2
    exit 2
  fi
  if ! excerpt="$(excerpt_of "$body")"; then
    echo "ERROR: failed to extract the excerpt with awk at $item_ref (environment error)" >&2
    exit 2
  fi

  # フィールド抽出（欠落は null・list はそのまま）。id は frontmatter 優先・無ければ filename。
  # frontmatter JSON は stdin（here-string）で渡す。argv（--argjson）で渡すと巨大 frontmatter
  # （例 2MB の prediction）で ARG_MAX を超え exit 126 になり exit 契約を破るため（実装SO 指摘）。
  # observations の集計（#274）: 集計・候補判定に使うのは obs_valid を満たすレコードだけで、満たさない
  # ものは invalid に数える（壊れたレコードから制御候補を立てない）。既存キーは不変で追加は additive。
  local item_json
  if ! item_json="$(jq \
    --arg ref "$item_ref" \
    --arg id_name "$id_from_name" \
    --arg excerpt "$excerpt" \
    "$JQ_KNOWLEDGE_DEFS"'
    (if ((.observations | type) == "array") then .observations else null end) as $obs
    | (if $obs == null then {}
       else ($obs | map(if obs_valid then .state else "invalid" end) | group_by(.) | map({key: .[0], value: length}) | from_entries)
       end) as $counts
    | (($obs == null) or ((($counts["invalid"]) // 0) > 0)) as $malformed
    | (if $obs == null then null
       else ($obs | map(select((obs_valid | not) and (type == "object") and ((.state == "harmful") or (.state == "contradicted")))) | length)
       end) as $malformed_adverse
    | (["contradicted","harmful"] | map(select((($counts[.]) // 0) > 0))) as $adverse
    | (((.status // "") == "active") and (($adverse | length) > 0)) as $cand
    | {
      id: ((.id // $id_name) | tostring),
      item_ref: $ref,
      status: (.status // null),
      landing: (.landing // null),
      date: (.date // null),
      trigger: (.trigger // null),
      prediction: (.prediction // null),
      exclusions: (if (.exclusions|type)=="array" then (.exclusions|map(tostring)) else [] end),
      excerpt: $excerpt,
      source_ref: (if ((.source)|type)=="object" then (.source.ref // null) else null end),
      observations_count: (if $obs == null then null else ($obs | length) end),
      observations_by_state: $counts,
      observations_malformed: $malformed,
      observations_malformed_adverse: $malformed_adverse,
      control_candidate: $cand,
      control_candidate_reasons: (if $cand then $adverse else [] end)
    }' <<<"$json" 2>/dev/null)"; then
    echo "ERROR: failed to build the item JSON with jq at $item_ref (environment error)" >&2
    exit 2
  fi
  ITEMS_JSON+=("$item_json")
  # footer 用の件数は item JSON から読む（同じ判定を bash 側で書き直さない）。jq の出力をいったん変数に
  # 受けてから分ける。`read <<<"$(jq ...)"` は jq の終了コードを捨てるので、失敗するとフラグが空のまま
  # 進み、footer から control-candidates / integrity-issues が黙って消える（#427）。
  local flags cand_flag mal_flag
  if ! flags="$(jq -r '"\(.control_candidate) \(.observations_malformed)"' <<<"$item_json" 2>/dev/null)"; then
    echo "ERROR: failed to read the control-candidate and integrity flags with jq at $item_ref (environment error)" >&2
    exit 2
  fi
  IFS=' ' read -r cand_flag mal_flag <<<"$flags"
  if [[ "$cand_flag" == "true" ]]; then CONTROL_CANDIDATES=$((CONTROL_CANDIDATES + 1)); fi
  if [[ "$mal_flag" == "true" ]]; then INTEGRITY_ISSUES=$((INTEGRITY_ISSUES + 1)); fi
  LISTED=$((LISTED + 1))
}

# --- 候補 item path の収集とコンテンツ取得（モード別）---
# 発見結果は NUL 区切りで temp file に落とす。command substitution は NUL を保持できず、
# producer（ls-tree / find）の exit code も検査できないため、temp file 経由で producer 失敗を
# exit 2（環境エラー）として顕在化する（実装SO 指摘・列挙を黙って空にしない）。
TREE_FILE=""
trap 'if [[ -n "$TREE_FILE" ]]; then rm -f "$TREE_FILE"; fi' EXIT

case "$MODE" in
  git-head)
    log "mode=git-head root=$REPO_ROOT head=$HEAD_SHA"
    TREE_FILE="$(mktemp)" || { echo "ERROR: mktemp failed" >&2; exit 2; }
    if ! git -C "$REPO_ROOT" ls-tree -rz --name-only "$HEAD_SHA" >"$TREE_FILE"; then
      echo "ERROR: git ls-tree failed at $HEAD_SHA in $REPO_ROOT" >&2
      exit 2
    fi
    while IFS= read -r -d '' path; do
      [[ "$path" =~ $ITEM_PATH_RE ]] || continue
      # blob 読み出しの失敗（object 欠損/破損・partial clone・権限）は環境エラー = exit 2。
      # frontmatter が空でも valid な item（git show は exit0 + 空出力）とは区別する（|| true で握り潰さない）。
      if ! content="$(git -C "$REPO_ROOT" show "$HEAD_SHA:$path" 2>/dev/null)"; then
        echo "ERROR: failed to read blob at $HEAD_SHA:$path (missing/corrupt object? try 'git fetch')" >&2
        exit 2
      fi
      process_item "$path" "$content"
    done <"$TREE_FILE"
    ;;
  disk)
    log "mode=disk root=$REPO_ROOT"
    TREE_FILE="$(mktemp)" || { echo "ERROR: mktemp failed" >&2; exit 2; }
    if ! find "$REPO_ROOT" \
      \( -name .git -o -name node_modules -o -name .oe -o -name tmp \) -prune -o \
      -type f -path '*knowledge/items/*.md' -print0 >"$TREE_FILE"; then
      echo "ERROR: find failed under $REPO_ROOT" >&2
      exit 2
    fi
    while IFS= read -r -d '' abs; do
      rel="${abs#"$REPO_ROOT"/}"
      [[ "$rel" =~ $ITEM_PATH_RE ]] || continue
      if ! content="$(cat "$abs")"; then
        echo "ERROR: cannot read $abs" >&2
        exit 2
      fi
      process_item "$rel" "$content"
    done <"$TREE_FILE"
    ;;
  explicit)
    log "mode=explicit args=${#POSITIONAL[@]}"
    for target in "${POSITIONAL[@]}"; do
      if [[ -d "$target" ]]; then
        shopt -s nullglob
        for f in "$target"/*.md; do
          ref="$f"; [[ -n "$REPO_ROOT" ]] && ref="${f#"$REPO_ROOT"/}"
          if ! content="$(cat "$f")"; then echo "ERROR: cannot read $f" >&2; exit 2; fi
          process_item "$ref" "$content"
        done
        shopt -u nullglob
      elif [[ -f "$target" ]]; then
        ref="$target"; [[ -n "$REPO_ROOT" ]] && ref="${target#"$REPO_ROOT"/}"
        if ! content="$(cat "$target")"; then echo "ERROR: cannot read $target" >&2; exit 2; fi
        process_item "$ref" "$content"
      else
        echo "ERROR: file or directory not found: $target" >&2
        exit 2
      fi
    done
    ;;
esac

# --- 出力 ---
# jq の失敗は、ここでも ERROR を出して exit 2 で止める（process_item の冒頭のコメント・#427）。
# --json は最後の jq が値を組み終えてから書き出すので、値を組めずに失敗したときの stdout は空である。
# 人向けの出力は item ごとに書き出すので、途中の item で jq が失敗すると、それまでの行が stdout に
# 出たあとで止まる。そのときは末尾の listed 行が出ない。どちらのモードでも、書き出しの途中で jq が
# 失敗したとき（読み手が途中でパイプを閉じたときなど）は、途中まで出たあとで止まる。
if [[ "$JSON" -eq 1 ]]; then
  items_arr="[]"
  if [[ "${#ITEMS_JSON[@]}" -gt 0 ]]; then
    if ! items_arr="$(printf '%s\n' "${ITEMS_JSON[@]}" | jq -s '.' 2>/dev/null)"; then
      echo "ERROR: failed to collect the items into a JSON array with jq (environment error)" >&2
      exit 2
    fi
  fi
  mal_arr="[]"
  if [[ "${#MALFORMED_JSON[@]}" -gt 0 ]]; then
    if ! mal_arr="$(printf '%s\n' "${MALFORMED_JSON[@]}" | jq -s '.' 2>/dev/null)"; then
      echo "ERROR: failed to collect the MALFORMED rows into a JSON array with jq (environment error)" >&2
      exit 2
    fi
  fi
  # items / malformed 配列は stdin（printf は builtin ＝ ARG_MAX 非対象）で jq へ渡す。argv（--argjson）
  # で渡すと巨大 item を含む配列で `Argument list too long`（exit 126）になり exit 契約を破るため（実装SO 指摘）。
  # jq -s が 2 値を配列 . に slurp する（.[0]=items, .[1]=malformed）。小さいメタは --arg で渡す。
  if ! printf '%s\n%s\n' "$items_arr" "$mal_arr" | jq -s \
    --arg source "$SOURCE_LABEL" \
    --arg head "$HEAD_SHA" \
    --argjson listed "$LISTED" \
    --argjson skipped "$SKIPPED" \
    '{schema_version:1, source:$source, head:(if $head=="" then null else $head end), listed:$listed, skipped:$skipped,
      control_candidates: ([.[0][] | select(.control_candidate == true)] | length),
      integrity_issues: ([.[0][] | select(.observations_malformed == true)] | length),
      items:.[0], malformed:.[1]}' 2>/dev/null; then
    echo "ERROR: failed to build the --json output with jq (environment error)" >&2
    exit 2
  fi
else
  if [[ "${#ITEMS_JSON[@]}" -gt 0 ]]; then
    for obj in "${ITEMS_JSON[@]}"; do
      if ! printf '%s\n' "$obj" | jq -r '
        "- " + (.id|tostring),
        "    item:       " + (.item_ref|tostring),
        "    status:     " + ((.status // "-")|tostring) + "   landing: " + ((.landing // "-")|tostring) + "   date: " + ((.date // "-")|tostring),
        # observations 行（#274）: 観測が 1 件以上あるか、台帳が壊れているときだけ出す。観測ゼロで
        # 健全な item の出力は #273 時点と完全に同じにする（回帰ゼロ）。
        ((.observations_by_state // {}) as $c
         | ["no_opportunity","injected_not_used","followed","contradicted","harmful","outcome_unknown","externally_verified","invalid"] as $ord
         | if ((.observations_count // 0) > 0) or (.observations_malformed == true) then
             "    observations: " + (
               if .observations_count == null then "MALFORMED (not a list; run validate-knowledge)"
               else (.observations_count|tostring)
                    + " (" + ($ord | map(select((($c[.]) // 0) > 0) | . + ":" + (($c[.])|tostring)) | join(" ")) + ")"
                    + (if .control_candidate then "   control-candidate: " + (.control_candidate_reasons | join(",")) else "" end)
                    + (if .observations_malformed then
                         "   integrity: " + ((($c["invalid"]) // 0)|tostring) + " invalid record(s)"
                         + (if ((.observations_malformed_adverse // 0) > 0) then ", " + (.observations_malformed_adverse|tostring) + " with state harmful/contradicted" else "" end)
                         + "; run validate-knowledge"
                       else "" end)
               end)
           else empty end),
        "    trigger:    " + ((.trigger // "-")|tostring),
        "    prediction: " + ((.prediction // "-")|tostring),
        (if ((.exclusions // [])|length) > 0 then "    exclusions: " + ((.exclusions|map(tostring))|join("; ")) else empty end),
        "    excerpt:    " + ((.excerpt // "-")|tostring),
        "    source:     " + ((.source_ref // "-")|tostring),
        ""' 2>/dev/null; then
        echo "ERROR: failed to render the item list with jq (environment error)" >&2
        exit 2
      fi
    done
  fi
  if [[ "${#MALFORMED_JSON[@]}" -gt 0 ]]; then
    for obj in "${MALFORMED_JSON[@]}"; do
      if ! printf '%s\n' "$obj" | jq -r '"! MALFORMED " + (.id // "?") + "  (" + .reason + ")  item: " + .item_ref' 2>/dev/null; then
        echo "ERROR: failed to render the MALFORMED rows with jq (environment error)" >&2
        exit 2
      fi
    done
    echo ""
  fi
  # footer の追加項は 0 件のときは出さない（観測ゼロ・健全 store の出力を #273 と同一に保つ）。
  FOOTER_EXTRA=""
  if [[ "$CONTROL_CANDIDATES" -gt 0 ]]; then
    FOOTER_EXTRA="$FOOTER_EXTRA / control-candidates: $CONTROL_CANDIDATES"
  fi
  if [[ "$INTEGRITY_ISSUES" -gt 0 ]]; then
    FOOTER_EXTRA="$FOOTER_EXTRA / integrity-issues: $INTEGRITY_ISSUES"
  fi
  if [[ -n "$HEAD_SHA" ]]; then
    echo "listed: $LISTED / skipped: $SKIPPED / source: $SOURCE_LABEL @ $HEAD_SHA$FOOTER_EXTRA"
  else
    echo "listed: $LISTED / skipped: $SKIPPED / source: $SOURCE_LABEL$FOOTER_EXTRA"
  fi
fi

# --- exit ---
if [[ "$STRICT" -eq 1 && "$SKIPPED" -gt 0 ]]; then
  exit 1
fi
exit 0
