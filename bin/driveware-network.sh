#!/usr/bin/env bash
# DriveWare network gate — restrict uploads to specific networks (CIDR or VPN interface).
# Usage:
#   status                            show current policy + check
#   set-policy none|cidr|interface
#   allow-cidr <CIDR>                 add allowed CIDR (multiple allowed)
#   require-interface <iface>         add required interface (e.g. utun0, tailscale0)
#   clear                             reset to no policy
#   verify                            run gate check + exit 0/1
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/driveware-common.sh
source "${SCRIPT_DIR}/lib/driveware-common.sh"

REPO_DIR="$(dw_repo_dir)"
CFG="$(DW_REPO_DIR=$REPO_DIR; dw_network_config_file)"
CFG="$REPO_DIR/.driveware-network"

cmd="${1:-status}"

ensure_cfg() { [[ -f "$CFG" ]] || printf 'policy=none\n' > "$CFG"; }

set_kv() {
  local k="$1" v="$2"
  ensure_cfg
  if grep -qE "^${k}=" "$CFG"; then
    # use awk to rewrite (portable across BSD/GNU sed)
    awk -F= -v k="$k" -v v="$v" 'BEGIN{OFS="="} $1==k{$0=k"="v} {print}' "$CFG" > "${CFG}.tmp" && mv "${CFG}.tmp" "$CFG"
  else
    printf '%s=%s\n' "$k" "$v" >> "$CFG"
  fi
}

append_csv() {
  local k="$1" v="$2"
  ensure_cfg
  local cur
  cur="$(grep -E "^${k}=" "$CFG" | head -1 | cut -d= -f2- || true)"
  if [[ -z "$cur" ]]; then
    set_kv "$k" "$v"
  elif [[ ",$cur," == *",${v},"* ]]; then
    echo "   already present: $v"
  else
    set_kv "$k" "${cur},${v}"
  fi
}

case "$cmd" in
  status)
    ensure_cfg
    echo "==> DriveWare network policy"
    echo "    config: $CFG"
    sed 's/^/    /' "$CFG"
    echo ""
    if DW_REPO_DIR="$REPO_DIR" dw_network_gate_check; then
      echo "    check: PASS — uploads allowed"
    else
      echo "    check: BLOCK — $DW_NETWORK_REASON"
    fi
    ;;
  set-policy)
    p="${2:?usage: set-policy none|cidr|interface}"
    case "$p" in none|cidr|interface) ;; *) echo "!! invalid policy: $p"; exit 1;; esac
    set_kv policy "$p"
    dw_audit_log "network.policy_set" "$p" "policy changed via CLI"
    echo "   policy=$p"
    ;;
  allow-cidr)
    c="${2:?usage: allow-cidr <CIDR>}"
    [[ "$c" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}$ ]] || { echo "!! invalid CIDR: $c"; exit 1; }
    append_csv allow_cidrs "$c"
    dw_audit_log "network.allow_cidr" "$c" "added to allow_cidrs"
    echo "   allow_cidrs += $c"
    ;;
  require-interface)
    i="${2:?usage: require-interface <iface>}"
    append_csv required_interfaces "$i"
    dw_audit_log "network.require_iface" "$i" "added to required_interfaces"
    echo "   required_interfaces += $i"
    ;;
  block-message)
    m="${2:?usage: block-message <text>}"
    set_kv block_message "$m"
    echo "   custom block message saved"
    ;;
  clear)
    ensure_cfg
    : > "$CFG"
    printf 'policy=none\n' > "$CFG"
    dw_audit_log "network.cleared" "" "policy reset to none"
    echo "   policy reset"
    ;;
  verify)
    if DW_REPO_DIR="$REPO_DIR" dw_network_gate_check; then
      echo "PASS"; exit 0
    else
      echo "BLOCK: $DW_NETWORK_REASON"; exit 1
    fi
    ;;
  *)
    echo "Usage:"
    echo "  $0 status"
    echo "  $0 set-policy none|cidr|interface"
    echo "  $0 allow-cidr <CIDR>             # e.g. 10.0.0.0/8"
    echo "  $0 require-interface <iface>     # e.g. utun0, tailscale0"
    echo "  $0 block-message <text>"
    echo "  $0 clear"
    echo "  $0 verify"
    exit 1
    ;;
esac
