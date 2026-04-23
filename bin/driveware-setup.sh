#!/usr/bin/env bash
# DriveWare — multi-cloud setup wizard.
# Configures rclone for Backblaze B2 / Cloudflare R2 / Oracle OCI / iDrive E2 / AWS S3 / Wasabi
# and prepares the mount point.
set -euo pipefail

REMOTE_NAME="${DW_REMOTE_NAME:-driveware}"
MOUNT_POINT="${DW_MOUNT_POINT:-$HOME/driveware}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/driveware-common.sh
source "${SCRIPT_DIR}/lib/driveware-common.sh"
DW_REPO_DIR="$REPO_DIR"
dw_init_dirs
dw_stats_init

# Referral/affiliate links (override with env vars to inject your own)
B2_SIGNUP_URL="${DW_B2_SIGNUP_URL:-https://www.backblaze.com/sign-up/cloud-storage}"
R2_SIGNUP_URL="${DW_R2_SIGNUP_URL:-https://dash.cloudflare.com/sign-up}"
OCI_SIGNUP_URL="${DW_OCI_SIGNUP_URL:-https://signup.oraclecloud.com/}"
IDRIVE_SIGNUP_URL="${DW_IDRIVE_SIGNUP_URL:-https://www.idrive.com/e2/signup}"

echo ""
echo "==> DriveWare setup"
echo "    rclone remote:  $REMOTE_NAME"
echo "    mount point:    $MOUNT_POINT"
echo ""

if ! command -v rclone >/dev/null 2>&1; then
  echo "!! rclone not found — install with: brew install rclone  (macOS)"
  echo "                                    apt install rclone  (Debian/Ubuntu)"
  echo "                                    see https://rclone.org/install/"
  exit 1
fi

if rclone listremotes 2>/dev/null | grep -q "^${REMOTE_NAME}:$"; then
  echo "   Remote '${REMOTE_NAME}' already configured — skipping rclone config."
  BUCKET="$(cat "${REPO_DIR}/.driveware-bucket" 2>/dev/null || echo "")"
  if [[ -z "$BUCKET" ]]; then
    read -r -p "   Existing remote found but no bucket recorded. Bucket name: " BUCKET
    echo "$BUCKET" > "${REPO_DIR}/.driveware-bucket"
  fi
else
  echo "   Pick a cloud backend. Unsure? Cloudflare R2 is the default — \$0 egress forever."
  echo ""
  echo "     1) Cloudflare R2     — 10GB free, \$0.015/GB/mo,   \$0 egress forever.      (DEFAULT)"
  echo "     2) Backblaze B2      — 10GB free, \$0.006/GB/mo,    \$0.01/GB egress (3x free)."
  echo "     3) Oracle OCI        — 20GB free forever (archive), 10TB/mo free egress.    (needs CC+SSN)"
  echo "     4) iDrive E2         — \$0.004/GB/mo,              \$0 egress."
  echo "     5) AWS S3            — \$0.023/GB/mo,              \$0.09/GB egress."
  echo "     6) Wasabi            — \$0.007/GB/mo,              policy egress limits."
  echo ""
  echo "   Tip: R2 = zero surprise bills. B2 = cheaper storage + affiliate-friendly."
  echo ""
  read -r -p "   Choice [1-6, default 1]: " CHOICE
  CHOICE="${CHOICE:-1}"

  case "$CHOICE" in
    1) PROVIDER="r2"
       echo "   Get keys at:  $R2_SIGNUP_URL"
       echo "   Then: dash.cloudflare.com → R2 → Manage R2 API Tokens → Create Token (Admin Read & Write)"
       ;;
    2) PROVIDER="b2"
       echo "   Get keys at:  $B2_SIGNUP_URL"
       echo "   Or directly:  https://secure.backblaze.com/app_keys.htm"
       ;;
    3) PROVIDER="oci"
       echo "   Get keys at:  $OCI_SIGNUP_URL"
       echo "   Then: OCI Console → Identity → Users → your user → Customer Secret Keys"
       ;;
    4) PROVIDER="idrive"
       echo "   Get keys at:  $IDRIVE_SIGNUP_URL"
       ;;
    5) PROVIDER="s3"
       echo "   Get keys at:  https://aws.amazon.com/iam → Users → Create Access Key"
       ;;
    6) PROVIDER="wasabi"
       echo "   Get keys at:  https://wasabi.com → Console → Access Keys"
       ;;
    *) echo "!! invalid choice: $CHOICE"; exit 1 ;;
  esac
  echo ""

  case "$PROVIDER" in
    r2)
      read -r -p "   R2 Account ID: " R2_ACCT
      read -r -p "   R2 Access Key ID: " R2_KEY_ID
      read -r -s -p "   R2 Secret Access Key: " R2_SECRET; echo ""
      read -r -p "   R2 bucket name: " BUCKET
      rclone config create "$REMOTE_NAME" s3 \
        provider Cloudflare \
        access_key_id "$R2_KEY_ID" \
        secret_access_key "$R2_SECRET" \
        endpoint "https://${R2_ACCT}.r2.cloudflarestorage.com" \
        acl private >/dev/null
      ;;
    b2)
      read -r -p "   B2 keyID: " B2_KEY_ID
      read -r -s -p "   B2 applicationKey: " B2_APP_KEY; echo ""
      read -r -p "   B2 bucket name: " BUCKET
      rclone config create "$REMOTE_NAME" b2 \
        account "$B2_KEY_ID" \
        key "$B2_APP_KEY" \
        hard_delete true >/dev/null
      ;;
    oci)
      read -r -p "   OCI Access Key: " OCI_KEY_ID
      read -r -s -p "   OCI Secret Key: " OCI_SECRET; echo ""
      read -r -p "   OCI namespace: " OCI_NS
      read -r -p "   OCI region (e.g. us-ashburn-1): " OCI_REGION
      read -r -p "   OCI bucket name: " BUCKET
      rclone config create "$REMOTE_NAME" s3 \
        provider Other \
        access_key_id "$OCI_KEY_ID" \
        secret_access_key "$OCI_SECRET" \
        endpoint "https://${OCI_NS}.compat.objectstorage.${OCI_REGION}.oraclecloud.com" \
        acl private >/dev/null
      ;;
    idrive)
      read -r -p "   iDrive E2 Access Key ID: " ID_KEY
      read -r -s -p "   iDrive E2 Secret Access Key: " ID_SECRET; echo ""
      read -r -p "   iDrive E2 endpoint (e.g. https://v0.n2.idrivee2-43.com): " ID_ENDPOINT
      read -r -p "   iDrive bucket name: " BUCKET
      rclone config create "$REMOTE_NAME" s3 \
        provider IDrive \
        access_key_id "$ID_KEY" \
        secret_access_key "$ID_SECRET" \
        endpoint "$ID_ENDPOINT" \
        acl private >/dev/null
      ;;
    s3)
      read -r -p "   AWS Access Key ID: " AWS_KEY
      read -r -s -p "   AWS Secret Access Key: " AWS_SECRET; echo ""
      read -r -p "   AWS region (e.g. us-east-1): " AWS_REGION
      read -r -p "   S3 bucket name: " BUCKET
      rclone config create "$REMOTE_NAME" s3 \
        provider AWS \
        access_key_id "$AWS_KEY" \
        secret_access_key "$AWS_SECRET" \
        region "$AWS_REGION" \
        acl private \
        storage_class STANDARD_IA >/dev/null
      ;;
    wasabi)
      read -r -p "   Wasabi Access Key: " WB_KEY
      read -r -s -p "   Wasabi Secret Key: " WB_SECRET; echo ""
      read -r -p "   Wasabi region (e.g. us-east-1): " WB_REGION
      read -r -p "   Wasabi bucket name: " BUCKET
      rclone config create "$REMOTE_NAME" s3 \
        provider Wasabi \
        access_key_id "$WB_KEY" \
        secret_access_key "$WB_SECRET" \
        endpoint "https://s3.${WB_REGION}.wasabisys.com" \
        acl private >/dev/null
      ;;
  esac

  echo "   Saved remote '${REMOTE_NAME}'. Testing connection..."
  if ! rclone lsd "${REMOTE_NAME}:" >/dev/null 2>&1; then
    echo "!! Could not list buckets. Verify keys are correct and have list permission."
    exit 1
  fi

  echo "$BUCKET" > "${REPO_DIR}/.driveware-bucket"
  echo "   Bucket '${BUCKET}' recorded."
fi

mkdir -p "$MOUNT_POINT"
echo "   Mount point ready: $MOUNT_POINT"

# ---- telemetry opt-in (off by default) ----
if [[ ! -f "$(dw_telemetry_config)" ]]; then
  echo ""
  echo "   DriveWare can send anonymous usage events (no file names, no paths, no keys)"
  echo "   to help improve the product. Default: OFF."
  read -r -p "   Enable anonymous telemetry? [y/N] " TLM_ANS
  if [[ "${TLM_ANS,,}" == "y" || "${TLM_ANS,,}" == "yes" ]]; then
    dw_telemetry_set 1
    echo "   ✓ telemetry enabled (toggle later: ./bin/driveware-telemetry.sh off)"
  else
    dw_telemetry_set 0
    echo "   ✓ telemetry off"
  fi
fi

dw_audit_log "setup.complete" "$REMOTE_NAME" "bucket=${BUCKET:-} provider=${PROVIDER:-existing}"
dw_stats_inc "setup.complete"
dw_telemetry_event "setup.complete" "$(printf '{"provider":"%s"}' "${PROVIDER:-existing}")"

echo ""
echo "==> Setup complete."
echo "   Mount:        ./bin/driveware-mount.sh"
echo "   Archive:      ./bin/driveware-sync.sh archive <path>"
echo "   Auto-mount:   ./bin/driveware-install-agent.sh  (macOS launchd)"
echo "   Dashboard:    ./bin/driveware-dashboard.sh start    (http://localhost:7777)"
echo "   Network gate: ./bin/driveware-network.sh status     (restrict uploads to specific networks)"
echo "   Telemetry:    ./bin/driveware-telemetry.sh status"
