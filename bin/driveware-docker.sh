#!/usr/bin/env bash
# DriveWare Docker — snapshot + restore Docker named volumes via cloud bucket.
# Usage:
#   list                              show local volumes + containers using them
#   snapshot <volume> [<name>]        consistent snapshot (pauses containers using it), upload tar.gz
#   snapshot-all                      snapshot every named volume
#   restore <volume> [<from_name>]    download tar.gz, restore into a (new or existing) volume
#   archives                          list cloud-side docker snapshots
#
# Flags:
#   --no-pause           don't pause containers (faster but inconsistent)
#   --keep-local         keep the local tar.gz after upload (default: delete)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/driveware-common.sh
source "${SCRIPT_DIR}/lib/driveware-common.sh"

REMOTE="$(dw_remote)" || { echo "!! Run ./bin/driveware-setup.sh first."; exit 1; }
DOCKER_PREFIX="${DW_DOCKER_PREFIX:-_docker_volumes}"

command -v docker >/dev/null 2>&1 || { echo "!! docker not installed."; exit 1; }
docker info >/dev/null 2>&1 || { echo "!! docker daemon not running."; exit 1; }

NO_PAUSE=false
KEEP_LOCAL=false
POSITIONAL=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-pause) NO_PAUSE=true; shift ;;
    --keep-local) KEEP_LOCAL=true; shift ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done
set -- "${POSITIONAL[@]:-}"
cmd="${1:-list}"
shift || true

containers_using_volume() {
  local vol="$1"
  docker ps -a --format '{{.ID}} {{.Names}}' | while read -r cid cname; do
    if docker inspect "$cid" --format '{{range .Mounts}}{{.Name}} {{end}}' 2>/dev/null | tr ' ' '\n' | grep -qx "$vol"; then
      echo "$cid $cname"
    fi
  done
}

snapshot_one() {
  local vol="$1"
  local name="${2:-${vol}-$(date -u +%Y%m%dT%H%M%SZ)}"
  local tmp_tar="/tmp/dw-vol-${name}.tar.gz"

  echo "==> snapshot volume=$vol name=$name"
  local containers=()
  while read -r cid cname; do
    [[ -n "$cid" ]] && containers+=("$cid:$cname")
  done < <(containers_using_volume "$vol")

  local resumed_paused=()
  if ! $NO_PAUSE && [[ ${#containers[@]} -gt 0 ]]; then
    echo "   pausing ${#containers[@]} container(s) for consistency..."
    for c in "${containers[@]}"; do
      cid="${c%%:*}"; cname="${c#*:}"
      state="$(docker inspect "$cid" --format '{{.State.Status}}' 2>/dev/null || true)"
      if [[ "$state" == "running" ]]; then
        if docker pause "$cid" >/dev/null 2>&1; then
          resumed_paused+=("$cid")
          echo "     paused: $cname"
        fi
      fi
    done
  fi

  trap 'for c in "${resumed_paused[@]:-}"; do docker unpause "$c" >/dev/null 2>&1 || true; done' EXIT

  echo "   tarring volume..."
  docker run --rm \
    -v "${vol}:/data:ro" \
    -v "$(dirname "$tmp_tar"):/backup" \
    alpine \
    tar czf "/backup/$(basename "$tmp_tar")" -C /data . \
    2>&1 | tail -3

  for c in "${resumed_paused[@]:-}"; do docker unpause "$c" >/dev/null 2>&1 || true; done
  resumed_paused=()
  trap - EXIT

  local size_bytes
  size_bytes="$(stat -f%z "$tmp_tar" 2>/dev/null || stat -c%s "$tmp_tar" 2>/dev/null || echo 0)"
  echo "   archive: $tmp_tar (${size_bytes} bytes)"

  echo "   uploading to ${REMOTE}/${DOCKER_PREFIX}/${name}.tar.gz"
  rclone copyto "$tmp_tar" "${REMOTE}/${DOCKER_PREFIX}/${name}.tar.gz" --progress

  # Manifest sidecar
  local manifest="/tmp/dw-vol-${name}.json"
  cat > "$manifest" <<EOF
{
  "name": "$name",
  "volume": "$vol",
  "size_bytes": $size_bytes,
  "captured_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "machine": "$(hostname -s 2>/dev/null || hostname)",
  "containers": [$(printf '"%s",' "${containers[@]}" | sed 's/,$//')]
}
EOF
  rclone copyto "$manifest" "${REMOTE}/${DOCKER_PREFIX}/${name}.json" --quiet
  rm -f "$manifest"

  $KEEP_LOCAL || rm -f "$tmp_tar"

  dw_audit_log "docker.snapshot" "$vol" "name=$name size=$size_bytes containers=${#containers[@]}"
  dw_stats_inc "docker.snapshot"
  dw_stats_record "docker.snapshot.bytes" "$size_bytes" "$vol"
  echo "   done."
}

case "$cmd" in
  list)
    echo "==> Docker named volumes"
    docker volume ls --format '{{.Name}}' | while read -r v; do
      [[ -z "$v" ]] && continue
      using="$(containers_using_volume "$v" | wc -l | tr -d ' ')"
      printf '   %-40s  used by %s container(s)\n' "$v" "$using"
    done
    ;;

  snapshot)
    vol="${1:?usage: snapshot <volume> [<name>]}"
    name="${2:-}"
    docker volume inspect "$vol" >/dev/null 2>&1 || { echo "!! no such volume: $vol"; exit 1; }
    snapshot_one "$vol" "$name"
    ;;

  snapshot-all)
    while read -r v; do
      [[ -z "$v" ]] && continue
      snapshot_one "$v" || echo "   ! failed: $v"
    done < <(docker volume ls --format '{{.Name}}')
    ;;

  restore)
    vol="${1:?usage: restore <volume> [<from_name>]}"
    name="${2:-}"
    if [[ -z "$name" ]]; then
      # auto-pick latest matching the volume name
      name="$(rclone lsf "${REMOTE}/${DOCKER_PREFIX}/" 2>/dev/null | grep "^${vol}-" | grep '\.tar\.gz$' | sort | tail -1 | sed 's/\.tar\.gz$//')"
      [[ -z "$name" ]] && { echo "!! no snapshot found for volume $vol"; exit 1; }
      echo "   auto-selected latest: $name"
    fi
    tmp_tar="/tmp/dw-restore-${name}.tar.gz"
    echo "==> downloading ${REMOTE}/${DOCKER_PREFIX}/${name}.tar.gz"
    rclone copyto "${REMOTE}/${DOCKER_PREFIX}/${name}.tar.gz" "$tmp_tar" --progress

    if ! docker volume inspect "$vol" >/dev/null 2>&1; then
      echo "   creating volume $vol"
      docker volume create "$vol" >/dev/null
    fi

    echo "   restoring into volume $vol"
    docker run --rm \
      -v "${vol}:/data" \
      -v "$(dirname "$tmp_tar"):/backup" \
      alpine \
      sh -c "tar xzf /backup/$(basename "$tmp_tar") -C /data"
    rm -f "$tmp_tar"
    dw_audit_log "docker.restore" "$vol" "from $name"
    dw_stats_inc "docker.restore"
    echo "   done."
    ;;

  archives)
    echo "==> Docker snapshots in ${REMOTE}/${DOCKER_PREFIX}/"
    rclone lsl "${REMOTE}/${DOCKER_PREFIX}/" 2>/dev/null | grep '\.tar\.gz$' | awk '{printf "   %12s  %s %s  %s\n",$1,$2,$3,$4}'
    ;;

  *)
    echo "Usage:"
    echo "  $0 list"
    echo "  $0 snapshot <volume> [<name>]      [--no-pause] [--keep-local]"
    echo "  $0 snapshot-all"
    echo "  $0 restore <volume> [<from_name>]"
    echo "  $0 archives"
    exit 1
    ;;
esac
