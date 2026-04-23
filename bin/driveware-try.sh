#!/usr/bin/env bash
# driveware try — zero-signup 14-day trial on our managed R2 bucket.
#
# Usage:
#   driveware try              # claim a trial (interactive email prompt; optional)
#   driveware try status       # show days remaining + bytes used
#   driveware try extend       # request a 7-day extension
#   driveware try upgrade      # open Stripe checkout + migrate to paid
#   driveware try end          # stop the trial and clean up rclone config

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/driveware-common.sh
source "${SCRIPT_DIR}/lib/driveware-common.sh"

dw_init_dirs

API_BASE="${DW_API_BASE:-https://api.driveware.dev}"
REMOTE_NAME="${DW_TRY_REMOTE:-driveware-try}"
TRY_CONFIG="$(dw_config_dir)/try.json"
TRY_MOUNT="${DW_TRY_MOUNT:-$HOME/driveware-try}"

have_jq() { command -v jq >/dev/null 2>&1; }

json_get() {
  # json_get KEY < file   — tiny pure-awk extractor for flat {"key":"value"} payloads
  awk -F\" -v k="$1" '$0 ~ "\""k"\"" {for(i=1;i<=NF;i++) if ($i==k){print $(i+2);exit}}'
}

do_claim() {
  local email="${1:-}"
  if [[ -z "$email" ]]; then
    echo "   A trial is anonymous. If you'd like a reminder when the trial ends,"
    echo "   enter an email (optional — press Enter to skip):"
    read -r -p "   Email [optional]: " email
  fi
  local anon
  anon="$(dw_anon_uuid)"

  echo "   Requesting trial from ${API_BASE}..."
  local resp
  resp="$(curl -fsSL -X POST "${API_BASE}/try" \
    -H 'Content-Type: application/json' \
    -d "$(printf '{"anon_id":"%s","email":"%s"}' "$anon" "${email}")" 2>&1)" \
    || { echo "!! trial request failed:"; echo "$resp"; exit 1; }

  mkdir -p "$(dirname "$TRY_CONFIG")"
  printf '%s' "$resp" > "$TRY_CONFIG"

  local ak sk ep bucket prefix expires tok
  if have_jq; then
    ak="$(printf '%s' "$resp" | jq -r .access_key_id)"
    sk="$(printf '%s' "$resp" | jq -r .secret_access_key)"
    ep="$(printf '%s' "$resp" | jq -r .endpoint)"
    bucket="$(printf '%s' "$resp" | jq -r .bucket)"
    prefix="$(printf '%s' "$resp" | jq -r .path_prefix)"
    expires="$(printf '%s' "$resp" | jq -r .expires_at)"
    tok="$(printf '%s' "$resp" | jq -r .token)"
  else
    ak="$(printf '%s' "$resp" | json_get access_key_id)"
    sk="$(printf '%s' "$resp" | json_get secret_access_key)"
    ep="$(printf '%s' "$resp" | json_get endpoint)"
    bucket="$(printf '%s' "$resp" | json_get bucket)"
    prefix="$(printf '%s' "$resp" | json_get path_prefix)"
    expires="$(printf '%s' "$resp" | json_get expires_at)"
    tok="$(printf '%s' "$resp" | json_get token)"
  fi

  [[ -z "$ak" || -z "$sk" || -z "$ep" ]] && { echo "!! malformed trial response"; exit 1; }

  rclone config delete "$REMOTE_NAME" >/dev/null 2>&1 || true
  rclone config create "$REMOTE_NAME" s3 \
    provider Cloudflare \
    access_key_id "$ak" \
    secret_access_key "$sk" \
    endpoint "$ep" \
    acl private >/dev/null

  mkdir -p "$TRY_MOUNT"
  dw_audit_log "try.claim" "$anon" "expires=$expires bucket=$bucket prefix=$prefix"

  cat <<EOF

   ✓ Trial claimed. 14 days, 5 GB, zero signup.
     Bucket:    ${bucket}/${prefix}
     Expires:   ${expires}

   Mount now:          driveware try mount
   Check status:       driveware try status
   Upgrade (keep data): driveware try upgrade

EOF
}

do_status() {
  [[ -f "$TRY_CONFIG" ]] || { echo "   No active trial. Start one: driveware try"; exit 0; }
  local tok expires bucket prefix
  if have_jq; then
    tok="$(jq -r .token "$TRY_CONFIG")"
    expires="$(jq -r .expires_at "$TRY_CONFIG")"
    bucket="$(jq -r .bucket "$TRY_CONFIG")"
    prefix="$(jq -r .path_prefix "$TRY_CONFIG")"
  else
    tok="$(json_get token < "$TRY_CONFIG")"
    expires="$(json_get expires_at < "$TRY_CONFIG")"
    bucket="$(json_get bucket < "$TRY_CONFIG")"
    prefix="$(json_get path_prefix < "$TRY_CONFIG")"
  fi

  echo "   Local config:"
  echo "     bucket:    ${bucket}/${prefix}"
  echo "     expires:   ${expires}"

  echo "   Fetching server-side status..."
  local resp
  resp="$(curl -fsSL "${API_BASE}/try/status?token=${tok}" 2>&1)" \
    || { echo "   (could not reach server)"; exit 0; }
  echo "$resp" | sed 's/^/     /'
}

do_mount() {
  [[ -f "$TRY_CONFIG" ]] || { echo "!! no active trial. Start: driveware try"; exit 1; }
  mkdir -p "$TRY_MOUNT"
  echo "==> Mounting $REMOTE_NAME: -> $TRY_MOUNT"
  rclone mount "$REMOTE_NAME:" "$TRY_MOUNT" --vfs-cache-mode writes --daemon
  dw_audit_log "try.mount" "$TRY_MOUNT" "remote=$REMOTE_NAME"
  echo "   ✓ mounted. Your trial workspace: $TRY_MOUNT"
}

do_extend() {
  [[ -f "$TRY_CONFIG" ]] || { echo "!! no active trial"; exit 1; }
  local tok
  if have_jq; then tok="$(jq -r .token "$TRY_CONFIG")"; else tok="$(json_get token < "$TRY_CONFIG")"; fi
  curl -fsSL -X POST "${API_BASE}/try/extend" \
    -H 'Content-Type: application/json' \
    -d "$(printf '{"token":"%s"}' "$tok")"
  echo ""
}

do_upgrade() {
  local tier="${1:-cloud}"
  local url="https://driveware.dev/#pricing"
  # If try is active, pass token so webhook can migrate data post-payment
  local qs=""
  if [[ -f "$TRY_CONFIG" ]]; then
    local tok
    if have_jq; then tok="$(jq -r .token "$TRY_CONFIG")"; else tok="$(json_get token < "$TRY_CONFIG")"; fi
    qs="?try_token=${tok}&tier=${tier}"
    url="https://driveware.dev/upgrade${qs}"
  fi
  echo "   Opening $url"
  if command -v open >/dev/null 2>&1; then open "$url"
  elif command -v xdg-open >/dev/null 2>&1; then xdg-open "$url"
  else echo "   Visit: $url"
  fi
  dw_audit_log "try.upgrade.initiate" "$tier" "token=${tok:-none}"
}

do_end() {
  [[ -f "$TRY_CONFIG" ]] || { echo "   No active trial."; exit 0; }
  rclone config delete "$REMOTE_NAME" >/dev/null 2>&1 || true
  rm -f "$TRY_CONFIG"
  if mount | grep -q " $TRY_MOUNT "; then
    umount "$TRY_MOUNT" 2>/dev/null || fusermount -u "$TRY_MOUNT" 2>/dev/null || true
  fi
  dw_audit_log "try.end" "$TRY_MOUNT" ""
  echo "   ✓ Trial ended. rclone remote '$REMOTE_NAME' removed."
}

cmd="${1:-claim}"
shift || true

case "$cmd" in
  claim|"")         do_claim "${1:-}" ;;
  status)           do_status ;;
  mount)            do_mount ;;
  extend)           do_extend ;;
  upgrade)          do_upgrade "${1:-cloud}" ;;
  end|stop)         do_end ;;
  help|-h|--help)
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *) echo "!! unknown: driveware try $cmd"; exit 1 ;;
esac
