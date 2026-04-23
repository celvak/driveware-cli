#!/usr/bin/env bash
# DriveWare local dashboard control.
# Usage: start | stop | status | open
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=lib/driveware-common.sh
source "${SCRIPT_DIR}/lib/driveware-common.sh"

PORT="${DW_DASHBOARD_PORT:-7777}"
HOST="${DW_DASHBOARD_HOST:-127.0.0.1}"
PIDFILE="$(dw_data_dir)/dashboard.pid"
LOGFILE="$(dw_log_dir)/dashboard.log"
SERVER="${REPO_DIR}/dashboard/server.py"

dw_init_dirs

cmd="${1:-status}"

case "$cmd" in
  start)
    if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
      echo "   already running (pid=$(cat "$PIDFILE")) — http://${HOST}:${PORT}/"
      exit 0
    fi
    command -v python3 >/dev/null || { echo "!! python3 required"; exit 1; }
    nohup python3 "$SERVER" >"$LOGFILE" 2>&1 &
    echo $! > "$PIDFILE"
    sleep 0.5
    if kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
      echo "   started (pid=$(cat "$PIDFILE")) — http://${HOST}:${PORT}/"
      echo "   logs: $LOGFILE"
      dw_audit_log "dashboard.start" "" "pid=$(cat "$PIDFILE") port=$PORT"
    else
      echo "!! failed to start — see $LOGFILE"
      tail -20 "$LOGFILE"
      exit 1
    fi
    ;;
  stop)
    if [[ -f "$PIDFILE" ]]; then
      pid="$(cat "$PIDFILE")"
      if kill "$pid" 2>/dev/null; then
        echo "   stopped pid=$pid"
        dw_audit_log "dashboard.stop" "" "pid=$pid"
      fi
      rm -f "$PIDFILE"
    else
      echo "   not running"
    fi
    ;;
  status)
    if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
      echo "   running pid=$(cat "$PIDFILE") on http://${HOST}:${PORT}/"
    else
      echo "   not running"
      [[ -f "$PIDFILE" ]] && rm -f "$PIDFILE"
    fi
    ;;
  open)
    open "http://${HOST}:${PORT}/" 2>/dev/null || xdg-open "http://${HOST}:${PORT}/" 2>/dev/null || echo "   open: http://${HOST}:${PORT}/"
    ;;
  setup|gui)
    # Ensure server is running, then open the setup wizard page.
    if ! [[ -f "$PIDFILE" ]] || ! kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
      "$0" start
    fi
    sleep 0.4
    open "http://${HOST}:${PORT}/setup" 2>/dev/null || xdg-open "http://${HOST}:${PORT}/setup" 2>/dev/null || echo "   open: http://${HOST}:${PORT}/setup"
    ;;
  logs)
    [[ -f "$LOGFILE" ]] && tail -f "$LOGFILE" || echo "no log yet"
    ;;
  *)
    echo "Usage: $0 start|stop|status|open|setup|gui|logs"
    exit 1
    ;;
esac
