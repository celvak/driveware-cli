#!/usr/bin/env bash
# DriveWare sync — archive/restore with dev-aware rules.
#
# Usage:
#   archive <local_path> [remote_subpath]    — upload (git-aware, db-aware, build-aware)
#   restore <remote_subpath> [local_path]    — download
#   ls      [remote_subpath]                 — list cloud contents
#   size    [remote_subpath]                 — storage used
#   manifest <remote_subpath>                — show git/db metadata captured at archive time
#
# Flags:
#   --force          skip build-pause check
#   --no-git         skip git-aware snapshot
#   --no-db          skip db-aware dump
#   --no-pause       skip build-pause check (same as --force)
set -euo pipefail

REMOTE_NAME="${DW_REMOTE_NAME:-driveware}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUCKET_FILE="${REPO_DIR}/.driveware-bucket"
FILTER_FILE="${REPO_DIR}/rclone-filter.txt"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/driveware-common.sh
source "${SCRIPT_DIR}/lib/driveware-common.sh"
DW_REPO_DIR="$REPO_DIR"

if [[ ! -f "$BUCKET_FILE" ]]; then
  echo "!! Run ./bin/driveware-setup.sh first."
  exit 1
fi
BUCKET="$(cat "$BUCKET_FILE")"
REMOTE="${REMOTE_NAME}:${BUCKET}"

# ---- flag parsing ----
FORCE=false
SKIP_GIT=false
SKIP_DB=false
POSITIONAL=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --force|--no-pause) FORCE=true; shift ;;
    --no-git) SKIP_GIT=true; shift ;;
    --no-db)  SKIP_DB=true;  shift ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done
set -- "${POSITIONAL[@]}"

cmd="${1:-}"

# ---- build-pause: detect active build processes ----
check_builds() {
  [[ "$FORCE" == true ]] && return 0
  local procs=(webpack vite rollup esbuild tsc next-server nuxt "cargo build" "go build" metro turbopack "npm run" "pnpm run" "yarn run" parcel snowpack)
  local found=()
  for p in "${procs[@]}"; do
    if pgrep -fl "$p" 2>/dev/null | grep -v grep | head -1 >/dev/null; then
      found+=("$p")
    fi
  done
  if [[ ${#found[@]} -gt 0 ]]; then
    echo "   Active build processes detected: ${found[*]}"
    read -r -p "   Sync may contend for I/O with builds. Continue anyway? [y/N] " ans
    [[ "${ans,,}" == "y" || "${ans,,}" == "yes" ]] || { echo "   Aborted. Re-run with --force to skip this check."; exit 0; }
  fi
}

# ---- git-aware: capture repo metadata ----
capture_git_metadata() {
  local src="$1"
  local out="$2"
  [[ "$SKIP_GIT" == true ]] && return 0
  command -v git >/dev/null 2>&1 || return 0

  local repos=()
  while IFS= read -r -d '' gitdir; do
    repos+=("$(dirname "$gitdir")")
  done < <(find "$src" -maxdepth 8 -name ".git" -type d -print0 2>/dev/null)

  [[ ${#repos[@]} -eq 0 ]] && return 0

  echo "   Capturing git metadata for ${#repos[@]} repo(s)..."
  {
    echo "{"
    echo "  \"captured_at\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\","
    echo "  \"source\": \"$src\","
    echo "  \"repos\": ["
    local first=true
    for repo in "${repos[@]}"; do
      local rel="${repo#$src/}"
      [[ "$rel" == "$repo" ]] && rel="."
      local branch commit dirty remotes tags
      branch=$(git -C "$repo" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
      commit=$(git -C "$repo" rev-parse HEAD 2>/dev/null || echo "unknown")
      dirty=$(git -C "$repo" status --porcelain 2>/dev/null | head -1 >/dev/null && echo "true" || echo "false")
      remotes=$(git -C "$repo" remote -v 2>/dev/null | awk '/\(fetch\)/ {print "\"" $1 "=" $2 "\""}' | paste -sd ',' -)
      tags=$(git -C "$repo" tag --points-at HEAD 2>/dev/null | awk '{print "\"" $1 "\""}' | paste -sd ',' -)
      $first || echo "    ,"
      first=false
      echo "    {"
      echo "      \"path\": \"$rel\","
      echo "      \"branch\": \"$branch\","
      echo "      \"commit\": \"$commit\","
      echo "      \"dirty\": $dirty,"
      echo "      \"remotes\": [${remotes:-}],"
      echo "      \"tags\": [${tags:-}]"
      echo "    }"
    done
    echo "  ]"
    echo "}"
  } > "$out"
}

# ---- db-aware: detect DBs and create consistent snapshots ----
capture_db_snapshots() {
  local src="$1"
  local manifest_dir="$2"
  [[ "$SKIP_DB" == true ]] && return 0

  # SQLite — use online backup API for consistent snapshot
  local sqlite_files=()
  while IFS= read -r -d '' f; do
    sqlite_files+=("$f")
  done < <(find "$src" -maxdepth 6 \( -name "*.sqlite" -o -name "*.sqlite3" -o -name "*.db" \) -type f -print0 2>/dev/null)

  if [[ ${#sqlite_files[@]} -gt 0 ]] && command -v sqlite3 >/dev/null 2>&1; then
    echo "   Found ${#sqlite_files[@]} SQLite file(s) — creating consistent snapshots..."
    local snap_dir="${manifest_dir}/_driveware_db_snapshots"
    mkdir -p "$snap_dir"
    for db in "${sqlite_files[@]}"; do
      local rel="${db#$src/}"
      local safe_rel="${rel//\//__}"
      local out="${snap_dir}/${safe_rel}"
      if sqlite3 "$db" ".backup '$out'" 2>/dev/null; then
        echo "     ✓ $rel"
      else
        echo "     ✗ $rel (may be locked or not sqlite — archiving raw file)"
      fi
    done
  fi

  # Postgres — warn only (pg_dump needs DB running + connection info)
  if find "$src" -maxdepth 6 \( -name "PG_VERSION" -o -name "postgresql.conf" \) -type f -print -quit 2>/dev/null | grep -q .; then
    echo "   ⚠ Postgres data dir detected. Raw files aren't safe to archive while DB is running."
    echo "     Run 'pg_dump' manually and archive the .sql file instead."
  fi

  # MongoDB — warn
  if find "$src" -maxdepth 6 -name "mongod.lock" -type f -print -quit 2>/dev/null | grep -q .; then
    echo "   ⚠ MongoDB data dir detected. Run 'mongodump' manually for a consistent snapshot."
  fi
}

case "$cmd" in
  archive)
    SRC="${2:?usage: archive <local_path> [remote_subpath]}"
    SRC="${SRC%/}"
    SUB="${3:-$(basename "$SRC")}"
    [[ -d "$SRC" ]] || { echo "!! not a directory: $SRC"; exit 1; }

    check_builds

    # Network gate — refuse upload if user has set policy=cidr/interface and we're outside it.
    if ! dw_network_gate_check; then
      echo "!! network gate BLOCK: $DW_NETWORK_REASON"
      echo "   Configure with: ./bin/driveware-network.sh"
      dw_audit_log "archive.blocked" "$SRC" "$DW_NETWORK_REASON"
      exit 2
    fi

    TMP_MANIFEST_DIR=$(mktemp -d)
    trap 'rm -rf "$TMP_MANIFEST_DIR"' EXIT

    MANIFEST_FILE="${TMP_MANIFEST_DIR}/.driveware-manifest.json"
    capture_git_metadata "$SRC" "$MANIFEST_FILE"
    capture_db_snapshots "$SRC" "$TMP_MANIFEST_DIR"

    # Inject origin section (for rehydrate)
    if command -v python3 >/dev/null 2>&1 && [[ -f "$MANIFEST_FILE" ]]; then
      python3 - "$MANIFEST_FILE" "$SRC" "$(dw_anon_uuid)" "$(hostname -s 2>/dev/null || hostname)" <<'PY'
import json, sys, os
path, src, machine_id, machine = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
home = os.path.expanduser("~")
disp = src
if src.startswith(home + "/"):
    disp = "~" + src[len(home):]
with open(path) as f: d = json.load(f)
d["origin"] = {"original_path": disp, "machine_id": machine_id, "machine": machine}
with open(path, "w") as f: json.dump(d, f, indent=2)
PY
    fi

    echo "==> Archiving $SRC -> $REMOTE/$SUB"
    dw_audit_log "archive.start" "$SRC" "remote=$REMOTE/$SUB"
    rclone sync "$SRC" "$REMOTE/$SUB" \
      --filter-from "$FILTER_FILE" \
      --progress \
      --transfers 8 \
      --checkers 16

    # Upload manifest + DB snapshots separately (outside the main sync filter)
    if [[ -f "$MANIFEST_FILE" ]] || [[ -d "${TMP_MANIFEST_DIR}/_driveware_db_snapshots" ]]; then
      echo "==> Uploading DriveWare metadata..."
      rclone copy "$TMP_MANIFEST_DIR" "$REMOTE/$SUB" --quiet
    fi

    SIZE_BYTES=$(rclone size "$REMOTE/$SUB" --json 2>/dev/null | python3 -c 'import sys,json; print(json.load(sys.stdin).get("bytes",0))' 2>/dev/null || echo 0)
    dw_audit_log "archive.complete" "$SRC" "remote=$REMOTE/$SUB bytes=$SIZE_BYTES"
    dw_stats_inc "archive"
    dw_stats_record "archive.bytes" "$SIZE_BYTES" "$SUB"
    dw_telemetry_event "archive.complete" "$(printf '{"bytes":%s}' "$SIZE_BYTES")"

    echo ""
    echo "   Done. Local path still intact: $SRC"
    echo "   To free space, verify contents then: rm -rf \"$SRC\""
    ;;

  restore)
    SUB="${2:?usage: restore <remote_subpath> [local_path]}"
    DST="${3:-$HOME/driveware-restore/$SUB}"
    mkdir -p "$(dirname "$DST")"
    echo "==> Restoring $REMOTE/$SUB -> $DST"
    dw_audit_log "restore.start" "$SUB" "dst=$DST"
    rclone copy "$REMOTE/$SUB" "$DST" --progress
    dw_audit_log "restore.complete" "$SUB" "dst=$DST"
    dw_stats_inc "restore"
    dw_telemetry_event "restore.complete" "{}"
    if [[ -f "$DST/.driveware-manifest.json" ]]; then
      echo ""
      echo "==> Manifest captured at archive time:"
      cat "$DST/.driveware-manifest.json"
    fi
    ;;

  manifest)
    SUB="${2:?usage: manifest <remote_subpath>}"
    rclone cat "$REMOTE/$SUB/.driveware-manifest.json" 2>/dev/null || echo "   No manifest for $SUB"
    ;;

  ls)
    SUB="${2:-}"
    rclone lsd "$REMOTE/$SUB" 2>/dev/null || rclone ls "$REMOTE/$SUB" | head -50
    ;;

  size)
    SUB="${2:-}"
    rclone size "$REMOTE/$SUB"
    ;;

  *)
    echo "Usage:"
    echo "  $0 archive  <local_path> [remote_subpath]  [--force] [--no-git] [--no-db]"
    echo "  $0 restore  <remote_subpath> [local_path]"
    echo "  $0 manifest <remote_subpath>"
    echo "  $0 ls       [remote_subpath]"
    echo "  $0 size     [remote_subpath]"
    exit 1
    ;;
esac
