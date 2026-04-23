#!/usr/bin/env bash
# Unmount DriveWare.
set -euo pipefail

MOUNT_POINT="${DW_MOUNT_POINT:-$HOME/driveware}"
OS="$(uname)"

if mount | grep -q " $MOUNT_POINT "; then
  echo "==> Unmounting $MOUNT_POINT"
  if [[ "$OS" == "Darwin" ]]; then
    umount "$MOUNT_POINT" 2>/dev/null || diskutil unmount force "$MOUNT_POINT"
  elif [[ "$OS" == "Linux" ]]; then
    if command -v fusermount3 >/dev/null 2>&1; then
      fusermount3 -u "$MOUNT_POINT"
    elif command -v fusermount >/dev/null 2>&1; then
      fusermount -u "$MOUNT_POINT"
    else
      umount "$MOUNT_POINT"
    fi
  else
    umount "$MOUNT_POINT"
  fi
else
  echo "   Not mounted: $MOUNT_POINT"
fi

if [[ "$OS" == "Darwin" ]]; then
  echo "==> Stopping rclone NFS server"
  pkill -f "rclone serve nfs" 2>/dev/null || true
fi

echo "==> Done."
