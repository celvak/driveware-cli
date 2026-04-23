#!/usr/bin/env bash
# DriveWare shared library — sourced by other bin/ scripts.
# Provides: paths, audit log (tamper-evident), stats (SQLite), telemetry (opt-in), network gate.

# ---- guard against double-source ----
[[ -n "${_DW_COMMON_LOADED:-}" ]] && return 0
_DW_COMMON_LOADED=1

# ---- paths (OS-aware) ----
dw_os() { uname; }

dw_data_dir() {
  if [[ "$(dw_os)" == "Darwin" ]]; then
    echo "$HOME/Library/Application Support/DriveWare"
  else
    echo "${XDG_DATA_HOME:-$HOME/.local/share}/driveware"
  fi
}

dw_log_dir() {
  if [[ "$(dw_os)" == "Darwin" ]]; then
    echo "$HOME/Library/Logs/DriveWare"
  else
    echo "${XDG_STATE_HOME:-$HOME/.local/state}/driveware"
  fi
}

dw_config_dir() {
  if [[ "$(dw_os)" == "Darwin" ]]; then
    echo "$HOME/Library/Preferences/DriveWare"
  else
    echo "${XDG_CONFIG_HOME:-$HOME/.config}/driveware"
  fi
}

dw_repo_dir() {
  # Best-effort: look for .driveware-bucket walking up
  local d="${DW_REPO_DIR:-$PWD}"
  while [[ "$d" != "/" ]]; do
    [[ -f "$d/.driveware-bucket" ]] && { echo "$d"; return; }
    [[ -d "$d/bin" && -f "$d/bin/driveware-setup.sh" ]] && { echo "$d"; return; }
    d="$(dirname "$d")"
  done
  # fallback: directory containing this script's parent
  echo "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
}

dw_init_dirs() {
  mkdir -p "$(dw_data_dir)" "$(dw_log_dir)" "$(dw_config_dir)"
}

# ---- anon UUID (for telemetry; never tied to identity) ----
dw_anon_uuid() {
  local f="$(dw_config_dir)/anon_id"
  if [[ ! -f "$f" ]]; then
    dw_init_dirs
    if command -v uuidgen >/dev/null 2>&1; then
      uuidgen | tr 'A-Z' 'a-z' > "$f"
    else
      head -c 16 /dev/urandom | xxd -p > "$f"
    fi
  fi
  cat "$f"
}

# ---- audit log (tamper-evident hash chain) ----
# Each line: ISO8601 | actor | action | subject | details_b64 | sha256(prev_hash + line_payload)
# Tampering with any line invalidates all subsequent hashes.
dw_audit_log() {
  local action="$1"
  local subject="${2:-}"
  local details="${3:-}"
  dw_init_dirs
  local f="$(dw_log_dir)/audit.log"
  local actor="${USER:-unknown}@$(hostname -s 2>/dev/null || hostname)"
  local ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local b64
  b64="$(printf '%s' "$details" | base64 | tr -d '\n')"
  local prev_hash
  if [[ -s "$f" ]]; then
    prev_hash="$(tail -n 1 "$f" | awk -F'|' '{print $NF}' | tr -d ' ')"
  else
    prev_hash="GENESIS"
  fi
  local payload="${ts}|${actor}|${action}|${subject}|${b64}"
  local hash
  if command -v shasum >/dev/null 2>&1; then
    hash="$(printf '%s%s' "$prev_hash" "$payload" | shasum -a 256 | awk '{print $1}')"
  else
    hash="$(printf '%s%s' "$prev_hash" "$payload" | sha256sum | awk '{print $1}')"
  fi
  printf '%s|%s\n' "$payload" "$hash" >> "$f"
}

dw_audit_verify() {
  local f="$(dw_log_dir)/audit.log"
  [[ -f "$f" ]] || { echo "no audit log"; return 0; }
  local prev_hash="GENESIS"
  local lineno=0
  local sha_cmd
  if command -v shasum >/dev/null 2>&1; then sha_cmd="shasum -a 256"; else sha_cmd="sha256sum"; fi
  while IFS= read -r line; do
    lineno=$((lineno + 1))
    local stored_hash="${line##*|}"
    local payload="${line%|*}"
    local computed
    computed="$(printf '%s%s' "$prev_hash" "$payload" | eval "$sha_cmd" | awk '{print $1}')"
    if [[ "$computed" != "$stored_hash" ]]; then
      echo "TAMPER DETECTED at line $lineno"
      return 1
    fi
    prev_hash="$stored_hash"
  done < "$f"
  echo "OK ($lineno lines verified)"
}

# ---- stats (SQLite) ----
dw_stats_db() {
  echo "$(dw_data_dir)/stats.db"
}

dw_stats_init() {
  command -v sqlite3 >/dev/null 2>&1 || return 0
  dw_init_dirs
  local db="$(dw_stats_db)"
  if [[ ! -f "$db" ]]; then
    sqlite3 "$db" <<SQL
CREATE TABLE IF NOT EXISTS counters (
  event TEXT PRIMARY KEY,
  count INTEGER NOT NULL DEFAULT 0,
  last_at TEXT
);
CREATE TABLE IF NOT EXISTS events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  event TEXT NOT NULL,
  value REAL,
  meta TEXT,
  at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_events_event_at ON events(event, at);
SQL
  fi
}

dw_stats_inc() {
  command -v sqlite3 >/dev/null 2>&1 || return 0
  dw_stats_init
  local event="$1"
  local ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  sqlite3 "$(dw_stats_db)" \
    "INSERT INTO counters(event,count,last_at) VALUES('$event',1,'$ts')
     ON CONFLICT(event) DO UPDATE SET count=count+1,last_at='$ts';"
}

dw_stats_record() {
  command -v sqlite3 >/dev/null 2>&1 || return 0
  dw_stats_init
  local event="$1"
  local value="${2:-0}"
  local meta="${3:-}"
  local ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local meta_esc="${meta//\'/\'\'}"
  sqlite3 "$(dw_stats_db)" \
    "INSERT INTO events(event,value,meta,at) VALUES('$event',$value,'$meta_esc','$ts');"
}

# ---- telemetry (opt-in only, PostHog-compatible) ----
dw_telemetry_config() {
  echo "$(dw_config_dir)/telemetry"
}

dw_telemetry_enabled() {
  local f="$(dw_telemetry_config)"
  [[ -f "$f" ]] || return 1
  grep -q '^enabled=1$' "$f" 2>/dev/null
}

dw_telemetry_set() {
  # 1 = enable, 0 = disable
  dw_init_dirs
  local choice="${1:-0}"
  local f="$(dw_telemetry_config)"
  printf 'enabled=%s\n' "$choice" > "$f"
  if [[ "$choice" == "1" ]]; then
    dw_audit_log "telemetry.opt_in" "" "user enabled anon telemetry"
  else
    dw_audit_log "telemetry.opt_out" "" "user disabled anon telemetry"
  fi
}

dw_telemetry_event() {
  # Sends fire-and-forget to PostHog if DW_POSTHOG_KEY is set.
  # Costs nothing if disabled.
  dw_telemetry_enabled || return 0
  local key="${DW_POSTHOG_KEY:-}"
  [[ -z "$key" ]] && return 0
  local host="${DW_POSTHOG_HOST:-https://app.posthog.com}"
  local event="$1"
  local props="${2:-{\}}"
  local uuid="$(dw_anon_uuid)"
  local payload
  payload="$(printf '{"api_key":"%s","event":"%s","distinct_id":"%s","properties":%s,"timestamp":"%s"}' \
    "$key" "$event" "$uuid" "$props" "$(date -u +%Y-%m-%dT%H:%M:%SZ)")"
  ( curl -sS -m 3 -X POST -H 'Content-Type: application/json' \
      -d "$payload" "${host}/capture/" >/dev/null 2>&1 & ) || true
}

# ---- network gate (VPN/CIDR upload guard) ----
# Config: $REPO_DIR/.driveware-network
#   policy=none|cidr|interface
#   allow_cidrs=10.0.0.0/8,192.168.0.0/16
#   required_interfaces=utun0,tailscale0
#   block_message=Custom message shown on block
dw_network_config_file() {
  local repo="${DW_REPO_DIR:-$(dw_repo_dir)}"
  echo "$repo/.driveware-network"
}

dw_network_get() {
  local key="$1"
  local default="${2:-}"
  local f="$(dw_network_config_file)"
  [[ -f "$f" ]] || { echo "$default"; return; }
  local val
  val="$(grep -E "^${key}=" "$f" | head -1 | cut -d= -f2-)"
  [[ -z "$val" ]] && val="$default"
  echo "$val"
}

# Returns 0 if network policy permits uploads, non-zero otherwise.
# Sets DW_NETWORK_REASON on failure.
dw_network_gate_check() {
  DW_NETWORK_REASON=""
  local policy="$(dw_network_get policy none)"
  case "$policy" in
    none|"")
      return 0 ;;
    cidr)
      local cidrs="$(dw_network_get allow_cidrs '')"
      [[ -z "$cidrs" ]] && { DW_NETWORK_REASON="policy=cidr but no allow_cidrs configured"; return 1; }
      local my_ips
      if [[ "$(dw_os)" == "Darwin" ]]; then
        my_ips="$(ifconfig 2>/dev/null | awk '/inet / && $2 != "127.0.0.1" {print $2}')"
      else
        my_ips="$(ip -4 addr 2>/dev/null | awk '/inet / && $2 !~ /^127/ {print $2}' | cut -d/ -f1)"
      fi
      local IFS=','
      for cidr in $cidrs; do
        cidr="$(echo "$cidr" | xargs)"
        for ip in $my_ips; do
          if dw_ip_in_cidr "$ip" "$cidr"; then
            return 0
          fi
        done
      done
      DW_NETWORK_REASON="$(dw_network_get block_message "current IP not in allow_cidrs ($cidrs)")"
      return 1 ;;
    interface)
      local ifaces="$(dw_network_get required_interfaces '')"
      [[ -z "$ifaces" ]] && { DW_NETWORK_REASON="policy=interface but no required_interfaces configured"; return 1; }
      local IFS=','
      for iface in $ifaces; do
        iface="$(echo "$iface" | xargs)"
        if ifconfig "$iface" 2>/dev/null | grep -q "status: active\|UP" \
           || ip link show "$iface" 2>/dev/null | grep -q "state UP"; then
          return 0
        fi
      done
      DW_NETWORK_REASON="$(dw_network_get block_message "no required VPN interface up ($ifaces)")"
      return 1 ;;
    *)
      DW_NETWORK_REASON="unknown policy: $policy"
      return 1 ;;
  esac
}

# Bash-only IPv4 CIDR check (no python required).
dw_ip_in_cidr() {
  local ip="$1"
  local cidr="$2"
  local net="${cidr%/*}"
  local bits="${cidr#*/}"
  [[ "$bits" == "$cidr" ]] && bits=32
  local ip_int net_int mask
  ip_int=$(dw_ip_to_int "$ip") || return 1
  net_int=$(dw_ip_to_int "$net") || return 1
  if (( bits == 0 )); then
    mask=0
  else
    mask=$(( 0xFFFFFFFF << (32 - bits) & 0xFFFFFFFF ))
  fi
  (( (ip_int & mask) == (net_int & mask) ))
}

dw_ip_to_int() {
  local ip="$1"
  local IFS=.
  local -a o=($ip)
  [[ ${#o[@]} -eq 4 ]] || return 1
  echo $(( (o[0] << 24) + (o[1] << 16) + (o[2] << 8) + o[3] ))
}

# ---- mount status ----
dw_mount_point() {
  echo "${DW_MOUNT_POINT:-$HOME/driveware}"
}

dw_is_mounted() {
  local mp="$(dw_mount_point)"
  mount 2>/dev/null | grep -q " $mp "
}

dw_mount_state_json() {
  local mp="$(dw_mount_point)"
  local mounted="false"
  dw_is_mounted && mounted="true"
  local nfs_running="false"
  pgrep -f "rclone serve nfs" >/dev/null 2>&1 && nfs_running="true"
  local fuse_running="false"
  pgrep -f "rclone mount" >/dev/null 2>&1 && fuse_running="true"
  printf '{"mount_point":"%s","mounted":%s,"nfs_server":%s,"fuse_mount":%s,"os":"%s"}' \
    "$mp" "$mounted" "$nfs_running" "$fuse_running" "$(dw_os)"
}

# ---- bucket helpers ----
dw_bucket() {
  local repo="${DW_REPO_DIR:-$(dw_repo_dir)}"
  cat "$repo/.driveware-bucket" 2>/dev/null
}

dw_remote() {
  local name="${DW_REMOTE_NAME:-driveware}"
  local b="$(dw_bucket)"
  [[ -z "$b" ]] && return 1
  echo "${name}:${b}"
}
