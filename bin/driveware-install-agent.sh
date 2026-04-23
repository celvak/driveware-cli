#!/usr/bin/env bash
# Install a macOS LaunchAgent so DriveWare auto-mounts on login.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
AGENT_LABEL="dev.driveware.mount"
PLIST_PATH="$HOME/Library/LaunchAgents/${AGENT_LABEL}.plist"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "!! LaunchAgent is macOS-only. On Linux, use systemd:"
  echo "   See docs at https://github.com/celvak/driveware#auto-mount-on-login"
  exit 1
fi

mkdir -p "$HOME/Library/LaunchAgents"

cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${AGENT_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>${REPO_DIR}/bin/driveware-mount.sh</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
  <key>StandardOutPath</key>
  <string>${REPO_DIR}/logs/launchd-stdout.log</string>
  <key>StandardErrorPath</key>
  <string>${REPO_DIR}/logs/launchd-stderr.log</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
  </dict>
</dict>
</plist>
EOF

mkdir -p "${REPO_DIR}/logs"

# Load (or reload if already installed)
launchctl unload "$PLIST_PATH" 2>/dev/null || true
launchctl load "$PLIST_PATH"

echo "==> LaunchAgent installed: $PLIST_PATH"
echo "   DriveWare will auto-mount at login."
echo "   Uninstall: ./bin/driveware-uninstall-agent.sh"
echo "   Logs:      ${REPO_DIR}/logs/launchd-stdout.log"
