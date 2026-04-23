#!/usr/bin/env bash
# Remove the DriveWare LaunchAgent.
set -euo pipefail

AGENT_LABEL="dev.driveware.mount"
PLIST_PATH="$HOME/Library/LaunchAgents/${AGENT_LABEL}.plist"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "!! macOS-only."
  exit 1
fi

if [[ -f "$PLIST_PATH" ]]; then
  launchctl unload "$PLIST_PATH" 2>/dev/null || true
  rm -f "$PLIST_PATH"
  echo "==> Uninstalled: $PLIST_PATH"
else
  echo "   Not installed: $PLIST_PATH"
fi
