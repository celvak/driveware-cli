#!/usr/bin/env bash
# driveware-usage — read quota + usage, emit warnings, write state for GUIs.
#
# Usage:
#   driveware-usage.sh check           # print status, emit warnings, write quota.json
#   driveware-usage.sh json            # print quota.json to stdout
#   driveware-usage.sh plan <free|cloud|pro|team|custom>
#   driveware-usage.sh plan custom <gb>
#
# Caps (from PRICING):  free=10 cloud=100 pro=1024 team=5120  (GB)
# Thresholds: 50%, 80%, 95%, 100%. Each crossed-threshold fires exactly once until usage falls below.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/driveware-common.sh
source "${SCRIPT_DIR}/lib/driveware-common.sh"

dw_init_dirs

QUOTA_FILE="$(dw_data_dir)/quota.json"
PLAN_FILE="$(dw_config_dir)/plan"
REMOTE_NAME="${DW_REMOTE_NAME:-driveware}"
REPO_DIR="$(dw_repo_dir)"
BUCKET="${DW_BUCKET:-$(cat "${REPO_DIR}/.driveware-bucket" 2>/dev/null || echo "")}"

plan_to_gb() {
  case "$1" in
    free)   echo 10 ;;
    cloud)  echo 100 ;;
    pro)    echo 1024 ;;
    team)   echo 5120 ;;
    *)      cat "$PLAN_FILE" 2>/dev/null | awk -F= '/^quota_gb=/{print $2}' | head -1 ;;
  esac
}

current_plan() {
  if [[ -f "$PLAN_FILE" ]]; then
    awk -F= '/^plan=/{print $2}' "$PLAN_FILE" | head -1
  else
    echo "free"
  fi
}

set_plan() {
  local plan="$1"
  local gb="${2:-}"
  dw_init_dirs
  case "$plan" in
    free|cloud|pro|team)
      gb="$(plan_to_gb "$plan")"
      ;;
    custom)
      [[ -z "$gb" ]] && { echo "!! custom plan requires a GB value"; exit 1; }
      ;;
    *) echo "!! unknown plan: $plan"; exit 1 ;;
  esac
  printf 'plan=%s\nquota_gb=%s\nset_at=%s\n' "$plan" "$gb" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$PLAN_FILE"
  echo "   Plan set: $plan (${gb} GB)"
  dw_audit_log "usage.plan.set" "$plan" "quota_gb=$gb"
}

# ---- 1. measure ----
measure_usage_bytes() {
  [[ -z "$BUCKET" ]] && { echo 0; return; }
  if ! rclone listremotes 2>/dev/null | grep -q "^${REMOTE_NAME}:$"; then
    echo 0; return
  fi
  rclone size "${REMOTE_NAME}:${BUCKET}" --json 2>/dev/null \
    | awk -F: '/"bytes"/ {gsub(/[^0-9]/,"",$2); print $2; exit}' \
    || echo 0
}

# ---- 2. compare + emit ----
json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

# Exit code reflects highest threshold crossed: 0 ok | 1 at-50 | 2 at-80 | 3 at-95 | 4 over
main_check() {
  local plan gb bytes used_gb pct threshold msg exit_code
  plan="$(current_plan)"
  gb="$(plan_to_gb "$plan")"
  [[ -z "$gb" ]] && gb=10

  bytes="$(measure_usage_bytes)"
  used_gb="$(awk -v b="$bytes" 'BEGIN{printf "%.2f", b/1073741824}')"
  pct="$(awk -v u="$used_gb" -v q="$gb" 'BEGIN{if(q==0){print 0}else{printf "%.1f", (u/q)*100}}')"

  exit_code=0; threshold="ok"; msg=""
  if awk -v p="$pct" 'BEGIN{exit !(p>=100)}'; then
    exit_code=4; threshold="over"
    msg="OVER QUOTA — ${used_gb} GB used on ${plan} plan (${gb} GB). Archive will refuse new uploads; upgrade at https://driveware.dev/#pricing"
  elif awk -v p="$pct" 'BEGIN{exit !(p>=95)}'; then
    exit_code=3; threshold="95"
    msg="⚠  ${pct}% of quota — ${used_gb} GB / ${gb} GB on ${plan}. Upgrade at https://driveware.dev/#pricing"
  elif awk -v p="$pct" 'BEGIN{exit !(p>=80)}'; then
    exit_code=2; threshold="80"
    msg="ℹ  ${pct}% of quota — ${used_gb} GB / ${gb} GB on ${plan}. Consider upgrading for headroom."
  elif awk -v p="$pct" 'BEGIN{exit !(p>=50)}'; then
    exit_code=1; threshold="50"
    msg="   ${pct}% of quota (${used_gb} GB / ${gb} GB on ${plan})."
  else
    msg="   ${used_gb} GB / ${gb} GB used (${pct}%) — plenty of room."
  fi

  # ---- 3. emit once per crossing ----
  local last_threshold="ok"
  if [[ -f "$QUOTA_FILE" ]]; then
    last_threshold="$(awk -F'"' '/"threshold"/{print $4}' "$QUOTA_FILE" | head -1)"
    last_threshold="${last_threshold:-ok}"
  fi

  if [[ "$threshold" != "$last_threshold" ]]; then
    # fire exactly once per crossing
    case "$threshold" in
      80|95|over)
        echo "$msg" >&2
        dw_audit_log "usage.threshold.crossed" "$threshold" "plan=$plan used_gb=$used_gb quota_gb=$gb pct=$pct"
        if command -v osascript >/dev/null 2>&1; then
          osascript -e "display notification \"$(json_escape "$msg")\" with title \"DriveWare quota\"" 2>/dev/null || true
        fi
        ;;
    esac
  fi

  # ---- 4. write state file for GUI ----
  cat > "$QUOTA_FILE" <<EOF
{
  "plan": "$plan",
  "quota_gb": $gb,
  "used_bytes": $bytes,
  "used_gb": $used_gb,
  "pct": $pct,
  "threshold": "$threshold",
  "message": "$(json_escape "$msg")",
  "last_check": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF

  echo "$msg"
  return "$exit_code"
}

cmd="${1:-check}"
shift || true

case "$cmd" in
  check)  main_check ;;
  json)   [[ -f "$QUOTA_FILE" ]] && cat "$QUOTA_FILE" || echo '{"error":"not checked yet — run: driveware-usage.sh check"}' ;;
  plan)   set_plan "${1:-free}" "${2:-}" ;;
  status)
    plan="$(current_plan)"; gb="$(plan_to_gb "$plan")"
    echo "   plan:     $plan (${gb} GB)"
    if [[ -f "$QUOTA_FILE" ]]; then
      awk -F'"' '/"used_gb"|"pct"|"threshold"|"message"|"last_check"/{printf "   %-10s %s\n",$2,$4}' "$QUOTA_FILE"
    fi
    ;;
  help|-h|--help|"")
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *) echo "!! unknown: driveware-usage $cmd"; exit 1 ;;
esac
