#!/usr/bin/env bash
# DriveWare telemetry control — opt-in only.
# Usage:
#   status               show current state
#   on                   enable
#   off                  disable
#   test                 send a test event (if PostHog key configured)
#   purge                delete anon ID + telemetry config
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/driveware-common.sh
source "${SCRIPT_DIR}/lib/driveware-common.sh"

cmd="${1:-status}"

case "$cmd" in
  status)
    if dw_telemetry_enabled; then
      echo "telemetry: ENABLED"
    else
      echo "telemetry: DISABLED (default)"
    fi
    echo "anon_id:   $(dw_anon_uuid)"
    echo "config:    $(dw_telemetry_config)"
    if [[ -n "${DW_POSTHOG_KEY:-}" ]]; then
      echo "posthog:   key set, host=${DW_POSTHOG_HOST:-https://app.posthog.com}"
    else
      echo "posthog:   no key (set DW_POSTHOG_KEY to enable upload)"
    fi
    ;;
  on)
    dw_telemetry_set 1
    echo "telemetry enabled. Anon ID: $(dw_anon_uuid)"
    echo "Set DW_POSTHOG_KEY env var (and optionally DW_POSTHOG_HOST) to send events."
    ;;
  off)
    dw_telemetry_set 0
    echo "telemetry disabled."
    ;;
  test)
    if ! dw_telemetry_enabled; then
      echo "telemetry is OFF — run: $0 on"
      exit 1
    fi
    if [[ -z "${DW_POSTHOG_KEY:-}" ]]; then
      echo "DW_POSTHOG_KEY not set — set it to send a real event."
      exit 1
    fi
    dw_telemetry_event "driveware.telemetry.test" '{"source":"cli"}'
    echo "test event queued (sent in background)."
    ;;
  purge)
    rm -f "$(dw_telemetry_config)" "$(dw_config_dir)/anon_id"
    echo "telemetry config + anon ID deleted."
    ;;
  *)
    echo "Usage: $0 status|on|off|test|purge"
    exit 1
    ;;
esac
