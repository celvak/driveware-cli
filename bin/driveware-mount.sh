#!/usr/bin/env bash
# Mount DriveWare at $HOME/driveware.
# macOS: native NFS (no macFUSE, no reboot).
# Linux: rclone mount via FUSE (requires fuse3 / fuse).
set -euo pipefail

REMOTE_NAME="${DW_REMOTE_NAME:-driveware}"
MOUNT_POINT="${DW_MOUNT_POINT:-$HOME/driveware}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUCKET_FILE="${REPO_DIR}/.driveware-bucket"
LOG_DIR="${REPO_DIR}/logs"
LOG_FILE="${LOG_DIR}/driveware.log"

if [[ ! -f "$BUCKET_FILE" ]]; then
  echo "!! No bucket recorded. Run ./bin/driveware-setup.sh first."
  exit 1
fi
BUCKET="$(cat "$BUCKET_FILE")"

mkdir -p "$MOUNT_POINT" "$LOG_DIR"

if mount | grep -q " $MOUNT_POINT "; then
  echo "   Already mounted at $MOUNT_POINT"
  exit 0
fi

OS="$(uname)"

if [[ "$OS" == "Darwin" ]]; then
  # macOS path: rclone serve nfs on loopback, then native NFS mount.
  PORT=2049
  pkill -f "rclone serve nfs ${REMOTE_NAME}:${BUCKET}" 2>/dev/null || true
  sleep 1

  echo "==> Starting rclone NFS server on 127.0.0.1:${PORT}"
  nohup rclone serve nfs "${REMOTE_NAME}:${BUCKET}" \
    --addr "127.0.0.1:${PORT}" \
    --vfs-cache-mode writes \
    --vfs-cache-max-age 24h \
    --vfs-cache-max-size 5G \
    --dir-cache-time 10m \
    --log-level INFO \
    --log-file "$LOG_FILE" \
    >/dev/null 2>&1 &

  # Wait for NFS server readiness
  for i in {1..20}; do
    if nc -z 127.0.0.1 "$PORT" 2>/dev/null; then break; fi
    sleep 0.5
  done

  echo "==> Mounting $MOUNT_POINT (NFS)"
  mount -t nfs -o "port=${PORT},mountport=${PORT},tcp,vers=3,soft,nobrowse" \
    localhost:/ "$MOUNT_POINT"

elif [[ "$OS" == "Linux" ]]; then
  # Linux path: rclone mount directly (FUSE).
  if ! command -v fusermount >/dev/null 2>&1 && ! command -v fusermount3 >/dev/null 2>&1; then
    echo "!! FUSE not installed. Install with:"
    echo "   apt install fuse3        # Debian/Ubuntu"
    echo "   dnf install fuse3        # Fedora"
    echo "   pacman -S fuse3          # Arch"
    exit 1
  fi

  echo "==> Mounting $MOUNT_POINT (FUSE)"
  nohup rclone mount "${REMOTE_NAME}:${BUCKET}" "$MOUNT_POINT" \
    --vfs-cache-mode writes \
    --vfs-cache-max-age 24h \
    --vfs-cache-max-size 5G \
    --dir-cache-time 10m \
    --allow-non-empty \
    --daemon \
    --log-level INFO \
    --log-file "$LOG_FILE"

else
  echo "!! Unsupported OS: $OS"
  echo "   macOS and Linux are supported. Windows coming in a future release."
  exit 1
fi

echo ""
echo "==> Mounted. $MOUNT_POINT now points to ${REMOTE_NAME}:${BUCKET}"
echo "   Test with: ls $MOUNT_POINT"
echo "   Unmount:   ./bin/driveware-unmount.sh"
