#!/usr/bin/env bash
# ループエンジニアリング旗（.cursor/loop-mode.json）の共通判定。
# 他スクリプトから source して is_loop_relaxed_mode /
# is_loop_machine_protocol_mode / loop_mode_status_log_path を使う。
# 戻り値 is_loop_relaxed_mode: 0=緩和適用 / 1=通常（既定）
# 戻り値 is_loop_machine_protocol_mode: 0=機械JSON専用 / 1=通常（既定）
#
# 判定に使うロール配列の優先順:
#   1) internal_roles（推奨・正本）
#   2) relaxed_roles（後方互換）
#   3) 既定 ["implementer","reviewer","evaluator"]（命名差の事故防止）
#
# status_log_path:
#   JSON の値を正とする。未設定時のみ docs/project/project_status.md。
#   フックの緩和判定自体は path に依存しないが、結果出力・エージェント案内で必ず JSON 値を返す。

# shellcheck disable=SC2034
LOOP_MODE_JSON_DEFAULT=".cursor/loop-mode.json"
LOOP_MODE_STATUS_LOG_DEFAULT="docs/project/project_status.md"

loop_mode_json_path() {
  printf '%s' "${LOOP_MODE_JSON:-${LOOP_ENGINEERING_PROFILE:-$LOOP_MODE_JSON_DEFAULT}}"
}

# JSON から status_log_path を読む（stdout）。ファイル無し・キー無しは既定パス。
loop_mode_status_log_path() {
  local profile_path="${1:-$(loop_mode_json_path)}"
  if [ ! -f "$profile_path" ] || ! command -v python3 >/dev/null 2>&1; then
    printf '%s\n' "$LOOP_MODE_STATUS_LOG_DEFAULT"
    return 0
  fi
  python3 - "$profile_path" "$LOOP_MODE_STATUS_LOG_DEFAULT" <<'PY' 2>/dev/null || printf '%s\n' "$LOOP_MODE_STATUS_LOG_DEFAULT"
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
default = sys.argv[2]
try:
    data = json.loads(path.read_text(encoding="utf-8"))
except Exception:
    print(default)
    raise SystemExit(0)
if not isinstance(data, dict):
    print(default)
    raise SystemExit(0)
raw = data.get("status_log_path")
if isinstance(raw, str) and raw.strip():
    print(raw.strip())
else:
    print(default)
PY
}

# 引数1: JSON パス（省略時は loop_mode_json_path）
is_loop_relaxed_mode() {
  local profile_path="${1:-$(loop_mode_json_path)}"
  if [ ! -f "$profile_path" ] || ! command -v python3 >/dev/null 2>&1; then
    return 1
  fi
  python3 - "$profile_path" <<'PY' 2>/dev/null
import json
import sys
from pathlib import Path

DEFAULT_INTERNAL = ["implementer", "reviewer", "evaluator"]

def as_role_set(raw):
    if isinstance(raw, str):
        return {p.strip().lower() for p in raw.replace(";", ",").split(",") if p.strip()}
    if isinstance(raw, list):
        return {str(p).strip().lower() for p in raw if str(p).strip()}
    return set()

path = Path(sys.argv[1])
try:
    data = json.loads(path.read_text(encoding="utf-8"))
except Exception:
    raise SystemExit(1)
if not isinstance(data, dict):
    raise SystemExit(1)

active = data.get("loop_engineering_active", False)
if isinstance(active, str):
    active = active.strip().lower() in ("true", "1", "yes", "on")
elif not isinstance(active, bool):
    active = bool(active)
if not active:
    raise SystemExit(1)

role = str(data.get("current_role", "none")).strip().lower()

# 正本: internal_roles → 互換: relaxed_roles → 既定（両命名を含む）
if "internal_roles" in data and data.get("internal_roles") is not None:
    roles = as_role_set(data.get("internal_roles"))
elif "relaxed_roles" in data and data.get("relaxed_roles") is not None:
    roles = as_role_set(data.get("relaxed_roles"))
else:
    roles = set(DEFAULT_INTERNAL)

if not roles:
    roles = set(DEFAULT_INTERNAL)

raise SystemExit(0 if role in roles else 1)
PY
}

# ハーネスが起動した内部 invocation で、かつ JSON 側も machine-json-only を
# 明示している場合だけ成立する。通常の人間向けセッションを active だけで
# 機械モードへ誤分類しないため、環境変数と JSON の二重鍵を必須とする。
#
# 引数1: JSON パス（省略時は loop_mode_json_path）
is_loop_machine_protocol_mode() {
  local profile_path="${1:-$(loop_mode_json_path)}"
  case "${LOOP_INTERNAL_INVOCATION:-}" in
    1|true|TRUE|yes|YES|on|ON) ;;
    *) return 1 ;;
  esac
  if [ ! -f "$profile_path" ] || ! command -v python3 >/dev/null 2>&1; then
    return 1
  fi
  python3 - "$profile_path" <<'PY' 2>/dev/null
import json
import sys
from pathlib import Path

DEFAULT_INTERNAL = ["implementer", "reviewer", "evaluator"]

def as_role_set(raw):
    if isinstance(raw, str):
        return {p.strip().lower() for p in raw.replace(";", ",").split(",") if p.strip()}
    if isinstance(raw, list):
        return {str(p).strip().lower() for p in raw if str(p).strip()}
    return set()

path = Path(sys.argv[1])
try:
    data = json.loads(path.read_text(encoding="utf-8"))
except Exception:
    raise SystemExit(1)
if not isinstance(data, dict):
    raise SystemExit(1)

active = data.get("loop_engineering_active", False)
if isinstance(active, str):
    active = active.strip().lower() in ("true", "1", "yes", "on")
elif not isinstance(active, bool):
    active = bool(active)
if not active:
    raise SystemExit(1)

role = str(data.get("current_role", "none")).strip().lower()
if "internal_roles" in data and data.get("internal_roles") is not None:
    roles = as_role_set(data.get("internal_roles"))
elif "relaxed_roles" in data and data.get("relaxed_roles") is not None:
    roles = as_role_set(data.get("relaxed_roles"))
else:
    roles = set(DEFAULT_INTERNAL)
if not roles:
    roles = set(DEFAULT_INTERNAL)
if role not in roles:
    raise SystemExit(1)

protocol = data.get("internal_protocol")
if not isinstance(protocol, dict):
    raise SystemExit(1)
expected = {
    "output": "machine-json-only",
    "timestamp_policy": "harness-owned",
    "devtime_policy": "disabled",
}
for key, value in expected.items():
    if str(protocol.get(key, "")).strip().lower() != value:
        raise SystemExit(1)
raise SystemExit(0)
PY
}
