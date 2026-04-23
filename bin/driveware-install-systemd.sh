#!/usr/bin/env bash
# Install a systemd user unit so DriveWare auto-mounts on login (Linux).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
UNIT_NAME="driveware-mount.service"
UNIT_PATH="$HOME/.config/systemd/user/${UNIT_NAME}"

if [[ "$(uname)" != "Linux" ]]; then
  echo "!! systemd unit is Linux-only."
  echo "   macOS: use ./bin/driveware-install-agent.sh"
  exit 1
fi

if ! command -v systemctl >/dev/null 2>&1; then
  echo "!! systemctl not found. Systemd required."
  exit 1
fi

mkdir -p "$HOME/.config/systemd/user"

cat > "$UNIT_PATH" <<EOF
[Unit]
Description=DriveWare mount
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${REPO_DIR}/bin/driveware-mount.sh
ExecStop=${REPO_DIR}/bin/driveware-unmount.sh
Restart=no
StandardOutput=append:${REPO_DIR}/logs/systemd-stdout.log
StandardError=append:${REPO_DIR}/logs/systemd-stderr.log

[Install]
WantedBy=default.target
EOF

mkdir -p "${REPO_DIR}/logs"

systemctl --user daemon-reload
systemctl --user enable "$UNIT_NAME"
systemctl --user start "$UNIT_NAME"

echo "==> systemd unit installed: $UNIT_PATH"
echo "   Status: systemctl --user status $UNIT_NAME"
echo "   Uninstall: systemctl --user disable --now $UNIT_NAME && rm $UNIT_PATH"
