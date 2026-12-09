#!/usr/bin/env bash
# generate-session-summary.sh
#
# 配布先プロジェクト内で自己完結して動く互換実装。
# DevTime 側 canonical CLI は、開発者が明示した場合だけ override として委譲する。
#
# 使用方法:
#   sessionStart フック経由: stdin に JSON が来る → additional_context JSON を stdout に出力
#   手動: ./scripts/generate-session-summary.sh [--manual]
#   表示更新: ./scripts/generate-session-summary.sh [--refresh]
#   読取専用の開始表示: ./scripts/generate-session-summary.sh --preview
#
# ウォーターマーク: .project-state/last-summary-at.txt
#   前回サマリー生成日時を記録。sessionStart のエージェント注入差分にのみ使う。
#
# 人間向け表示（--refresh / --manual / last-session-summary.md）は常に直近5件。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT_DIR="$REPO_ROOT/scripts"

# shellcheck source=loop-mode-lib.sh
. "$SCRIPT_DIR/loop-mode-lib.sh"

# ハーネス内部の機械JSON workerには、人間向けsession summaryや応答形式を
# 注入しない。DevTime側overrideより先に判定し、JSON契約を壊す文字列と
# 不要なMCP呼び出しを入口で遮断する。--manual/--refreshは人間向けなので除外。
if [ "$#" -eq 0 ] && [ ! -t 0 ] && is_loop_machine_protocol_mode; then
    cat > /dev/null
    python3 - <<'PYEOF'
import json

context = (
    "【ハーネス内部 machine-json-only invocation】"
    "これは人間向け応答ではない。予測処理時間・挨拶・開始終了タイムスタンプを表示せず、"
    "DevTime MCP の task_start/task_finish/get_datetime を呼ばない。"
    "ツール作業と検証を完了し、ハーネス指定schemaに適合する最終JSON objectだけを返す。"
    "開始・終了・所要時間・成果物hashはハーネスが記録する。"
)
print(json.dumps({"additional_context": context}, ensure_ascii=False))
PYEOF
    exit 0
fi

abs_file_path() {
    local file="$1"
    local dir
    dir="$(cd "$(dirname "$file")" && pwd -P 2>/dev/null || true)"
    [ -n "$dir" ] || return 1
    printf '%s/%s\n' "$dir" "$(basename "$file")"
}

find_devtime_summary_script() {
    local candidates=()
    [ -n "${DEVTIME_SESSION_SUMMARY_SCRIPT:-}" ] && candidates+=("$DEVTIME_SESSION_SUMMARY_SCRIPT")
    [ -n "${DEVTIME_REPO:-}" ] && candidates+=("$DEVTIME_REPO/scripts/generate-session-summary.sh")
    [ "${#candidates[@]}" -gt 0 ] || return 1

    local self candidate self_abs candidate_abs
    self_abs="$(abs_file_path "$0" || true)"
    for candidate in "${candidates[@]}"; do
        [ -x "$candidate" ] || continue
        candidate_abs="$(abs_file_path "$candidate" || true)"
        [ -n "$candidate_abs" ] || continue
        [ "$candidate_abs" != "$self_abs" ] || continue
        printf '%s\n' "$candidate_abs"
        return 0
    done
    return 1
}

extract_timeline_entries() {
    local mode="$1"
    local mark="${2:-}"
    python3 "$SCRIPT_DIR/session-summary-timeline.py" "$TIMELINE" "$mode" "$mark"
}

build_summary_text() {
    local body="$1"
    local range_desc="$2"
    local now="$3"

    local summary_body
    if [ -z "${body:-}" ]; then
        summary_body="記録された作業はありません。"
    else
        local count
        count=$(printf '%s' "$body" | grep -c "^\- \[" || true)
        summary_body="${count}件の作業記録 （${range_desc}）

${body}"
    fi

    printf '# セッションサマリー
生成: %s

%s\n' "$now" "$summary_body"
}

if [ "${1:-}" != "--preview" ] && DEVTIME_SUMMARY_SCRIPT="$(find_devtime_summary_script)"; then
    exec "$DEVTIME_SUMMARY_SCRIPT" "$@"
fi

TIMELINE="docs/project/timeline.md"
STATE_DIR=".project-state"
WATERMARK_FILE="$STATE_DIR/last-summary-at.txt"
SUMMARY_FILE="$STATE_DIR/last-session-summary.md"

# 実行モード判定
# --manual: コンソール表示 + ウォーターマーク更新 + 人間向け直近5件
# --refresh: ファイル更新のみ（ウォーターマーク更新なし・直近5件）
# --preview: 直近5件をstdoutへ表示、既存状態は更新しない
# 引数なし + stdin が端末: --manual 扱い
# 引数なし + stdin がパイプ: sessionStart フック（JSON 出力）
MANUAL=0
REFRESH=0
PREVIEW=0
for arg in "${@:-}"; do
    [ "${arg:-}" = "--manual" ] && MANUAL=1
    [ "${arg:-}" = "--refresh" ] && REFRESH=1
    [ "${arg:-}" = "--preview" ] && PREVIEW=1
done
[ "$REFRESH" = "0" ] && [ "$PREVIEW" = "0" ] && [ -t 0 ] && MANUAL=1

# sessionStart フック時のみ stdin を読み捨て（明示モードでは読まない）
if [ "$MANUAL" = "0" ] && [ "$REFRESH" = "0" ] && [ "$PREVIEW" = "0" ]; then
    cat > /dev/null
fi

LAST_AT=""
[ -f "$WATERMARK_FILE" ] && LAST_AT=$(cat "$WATERMARK_FILE")

NOW=$(date "+%Y-%m-%d %H:%M:%S")

if [ "$REFRESH" = "1" ] || [ "$MANUAL" = "1" ] || [ "$PREVIEW" = "1" ]; then
    DISPLAY_BODY="$(extract_timeline_entries last5)"
    FULL_TEXT="$(build_summary_text "$DISPLAY_BODY" "直近5件" "$NOW")"
elif [ ! -f "$TIMELINE" ]; then
    FULL_TEXT="$(build_summary_text "" "（timeline.md が見つかりません）" "$NOW")"
    AGENT_BODY=""
    AGENT_RANGE_DESC="（timeline.md が見つかりません）"
else
    DISPLAY_BODY="$(extract_timeline_entries last5)"
    FULL_TEXT="$(build_summary_text "$DISPLAY_BODY" "直近5件" "$NOW")"

    if [ -n "$LAST_AT" ]; then
        AGENT_BODY="$(extract_timeline_entries filter "$LAST_AT")"
        AGENT_RANGE_DESC="前回サマリー（${LAST_AT}）以降"
    else
        AGENT_BODY="$(extract_timeline_entries last10)"
        AGENT_RANGE_DESC="初回起動 - 直近10件"
    fi
fi

if [ "$PREVIEW" = "1" ]; then
    printf '%s\n' "$FULL_TEXT"
    exit 0
fi

mkdir -p "$STATE_DIR"
printf '%s\n' "$FULL_TEXT" > "$SUMMARY_FILE"

if [ "$REFRESH" = "1" ]; then
    :
elif [ "$MANUAL" = "1" ]; then
    printf '%s\n' "$FULL_TEXT"
    echo "$NOW" > "$WATERMARK_FILE"
else
    if [ -z "${AGENT_BODY:-}" ]; then
        AGENT_SUMMARY_BODY="前回のサマリー以降に記録された新しい作業はありません。"
    else
        AGENT_COUNT=$(printf '%s' "$AGENT_BODY" | grep -c "^\- \[" || true)
        AGENT_SUMMARY_BODY="${AGENT_COUNT}件の作業記録 （${AGENT_RANGE_DESC}）

${AGENT_BODY}"
    fi

    AGENT_FULL_TEXT="# セッションサマリー
生成: ${NOW}

${AGENT_SUMMARY_BODY}"

    RESPONSE_FMT="【運用原則】タスク開始時に予測処理時間を短く示し、直近の作業を必要な件数だけ表示する。終了前にユーザーの目的、既存承認の範囲、応答タイムスタンプ、timeline追記を自己確認する。欠落は補って続ける。人間向け応答には原則としてタイムスタンプを付ける。取得できなければ TIME_UNAVAILABLE で続行する。予測時間、表示位置、MCPログ、timeline、文書メタデータの欠落や形式不一致は、応答拒否・作業停止・Human Gate の理由にしない。最上位は .cursor/rules/00-governance-principle.mdc、実務手順は .cursor/skills/response-format-workflow/SKILL.md を参照する。"
    SUMMARY_CTX="【直近5件の作業サマリー】
${FULL_TEXT}

【前回セッション以降の作業サマリー】
${AGENT_FULL_TEXT}"
    COMBINED="${RESPONSE_FMT}

---

${SUMMARY_CTX}"

    SESSION_CONTEXT="$COMBINED" python3 - <<'PYEOF'
import json, os, sys
context = os.environ['SESSION_CONTEXT']
print(json.dumps({'additional_context': context}, ensure_ascii=False))
PYEOF
    echo "$NOW" > "$WATERMARK_FILE"
fi
