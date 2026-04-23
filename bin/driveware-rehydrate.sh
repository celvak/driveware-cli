#!/usr/bin/env bash
# DriveWare rehydrate — restore archives to original paths and rebuild derived artifacts.
# Designed for "plug DriveWare into a fresh machine, get my workspace back".
#
# Usage:
#   list                              show all archives + their original paths
#   plan [<remote_subpath>...]        show what would be restored + rebuilt
#   restore [<remote_subpath>...]     restore archives (interactive selection if no args)
#   rebuild <local_path>              run package-manager installs in a restored dir
#   all                               restore everything in bucket + rebuild all
#
# Flags:
#   --to <base_dir>      restore base (default: original path from manifest, fallback ~/driveware-restore)
#   --no-rebuild         skip package-manager rebuild step
#   --yes                no prompts (assume yes to all)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/driveware-common.sh
source "${SCRIPT_DIR}/lib/driveware-common.sh"

REMOTE="$(dw_remote)" || { echo "!! Run ./bin/driveware-setup.sh first."; exit 1; }

# ---- flags ----
ASSUME_YES=false
NO_REBUILD=false
RESTORE_BASE=""
POSITIONAL=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes|-y) ASSUME_YES=true; shift ;;
    --no-rebuild) NO_REBUILD=true; shift ;;
    --to) RESTORE_BASE="$2"; shift 2 ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done
set -- "${POSITIONAL[@]:-}"
cmd="${1:-list}"
shift || true

confirm() {
  $ASSUME_YES && return 0
  local prompt="$1"
  read -r -p "   $prompt [y/N] " ans
  [[ "${ans,,}" == "y" || "${ans,,}" == "yes" ]]
}

# Pull manifest for a remote subpath. Echoes manifest JSON to stdout, empty if missing.
get_manifest() {
  local sub="$1"
  rclone cat "${REMOTE}/${sub}/.driveware-manifest.json" 2>/dev/null || true
}

# List top-level archive subpaths in the bucket.
list_archives() {
  rclone lsd "$REMOTE" 2>/dev/null | awk '{print $NF}'
}

# Detect package managers in a directory (returns space-separated tokens).
detect_pkg_managers() {
  local d="$1"
  local found=()
  [[ -f "$d/package.json" ]] && {
    if   [[ -f "$d/pnpm-lock.yaml" ]]; then found+=(pnpm)
    elif [[ -f "$d/yarn.lock" ]];      then found+=(yarn)
    elif [[ -f "$d/bun.lockb" ]];      then found+=(bun)
    else found+=(npm)
    fi
  }
  [[ -f "$d/Cargo.toml" ]] && found+=(cargo)
  [[ -f "$d/go.mod" ]] && found+=(go)
  [[ -f "$d/pyproject.toml" || -f "$d/requirements.txt" || -f "$d/Pipfile" ]] && {
    if   [[ -f "$d/uv.lock" ]];        then found+=(uv)
    elif [[ -f "$d/poetry.lock" ]];    then found+=(poetry)
    elif [[ -f "$d/Pipfile" ]];        then found+=(pipenv)
    else found+=(pip)
    fi
  }
  [[ -f "$d/Gemfile" ]] && found+=(bundler)
  [[ -f "$d/composer.json" ]] && found+=(composer)
  [[ -f "$d/mix.exs" ]] && found+=(mix)
  [[ -f "$d/Package.swift" ]] && found+=(swift)
  echo "${found[@]}"
}

# Run install commands for detected package managers.
rebuild_dir() {
  local d="$1"
  $NO_REBUILD && { echo "   (--no-rebuild) skipping rebuild for $d"; return 0; }
  local mgrs
  mgrs="$(detect_pkg_managers "$d")"
  if [[ -z "$mgrs" ]]; then
    echo "   no package managers detected in $d — nothing to rebuild"
    return 0
  fi
  echo "==> Rebuild $d  ($mgrs)"
  pushd "$d" >/dev/null
  for m in $mgrs; do
    if ! confirm "run $m install?"; then
      echo "   skipped: $m"
      continue
    fi
    case "$m" in
      npm)     command -v npm >/dev/null && npm ci    --no-audit --no-fund || npm install ;;
      pnpm)    command -v pnpm >/dev/null && pnpm install --frozen-lockfile ;;
      yarn)    command -v yarn >/dev/null && yarn install --frozen-lockfile ;;
      bun)     command -v bun >/dev/null && bun install ;;
      cargo)   command -v cargo >/dev/null && cargo fetch ;;
      go)      command -v go >/dev/null && go mod download ;;
      uv)      command -v uv >/dev/null && uv sync ;;
      poetry)  command -v poetry >/dev/null && poetry install ;;
      pipenv)  command -v pipenv >/dev/null && pipenv install ;;
      pip)     command -v pip >/dev/null && pip install -r requirements.txt 2>/dev/null || true ;;
      bundler) command -v bundle >/dev/null && bundle install ;;
      composer) command -v composer >/dev/null && composer install ;;
      mix)     command -v mix >/dev/null && mix deps.get ;;
      swift)   command -v swift >/dev/null && swift package resolve ;;
    esac
    dw_audit_log "rehydrate.rebuild" "$d" "ran $m install"
    dw_stats_inc "rehydrate.rebuild.$m"
  done
  popd >/dev/null
}

# Compute a target restore path for a remote subpath.
# Priority: --to override, manifest origin path, $HOME/driveware-restore/<sub>
target_for() {
  local sub="$1"
  local manifest="$2"
  if [[ -n "$RESTORE_BASE" ]]; then
    echo "$RESTORE_BASE/$sub"
    return
  fi
  if [[ -n "$manifest" ]] && command -v python3 >/dev/null 2>&1; then
    local origin
    origin="$(printf '%s' "$manifest" | python3 -c 'import sys,json
try: d=json.load(sys.stdin)
except: sys.exit(0)
print(d.get("origin",{}).get("original_path","") or "")' 2>/dev/null)"
    if [[ -n "$origin" ]]; then
      # Expand ~
      [[ "$origin" == "~"* ]] && origin="${HOME}${origin:1}"
      echo "$origin"
      return
    fi
  fi
  echo "$HOME/driveware-restore/$sub"
}

case "$cmd" in
  list)
    echo "==> Archives in $REMOTE"
    while read -r sub; do
      [[ -z "$sub" ]] && continue
      local_origin=""
      m="$(get_manifest "$sub")"
      if [[ -n "$m" ]] && command -v python3 >/dev/null 2>&1; then
        local_origin="$(printf '%s' "$m" | python3 -c 'import sys,json
try: d=json.load(sys.stdin)
except: sys.exit(0)
o=d.get("origin",{})
print(f"{o.get(\"original_path\",\"\")}  ({o.get(\"machine\",\"\")})")' 2>/dev/null)"
      fi
      printf '   %-40s  %s\n' "$sub" "${local_origin:-<no origin info>}"
    done < <(list_archives)
    ;;

  plan)
    archives=("$@")
    [[ ${#archives[@]} -eq 0 ]] && readarray -t archives < <(list_archives)
    for sub in "${archives[@]}"; do
      [[ -z "$sub" ]] && continue
      m="$(get_manifest "$sub")"
      tgt="$(target_for "$sub" "$m")"
      echo "   $sub -> $tgt"
      if [[ -d "$tgt" ]]; then
        echo "      ⚠ target exists (will be merged)"
      fi
      pkgs="$(detect_pkg_managers "$tgt" 2>/dev/null || true)"
      [[ -n "$pkgs" ]] && echo "      will rebuild: $pkgs"
    done
    ;;

  restore)
    archives=("$@")
    if [[ ${#archives[@]} -eq 0 ]]; then
      readarray -t all < <(list_archives)
      [[ ${#all[@]} -eq 0 ]] && { echo "   no archives in bucket"; exit 0; }
      echo "==> Available archives:"
      i=1
      for a in "${all[@]}"; do
        printf '   %2d) %s\n' "$i" "$a"
        i=$((i + 1))
      done
      read -r -p "   Restore which? (numbers space-separated, or 'all'): " sel
      if [[ "$sel" == "all" ]]; then
        archives=("${all[@]}")
      else
        for n in $sel; do
          archives+=("${all[$((n - 1))]}")
        done
      fi
    fi
    for sub in "${archives[@]}"; do
      [[ -z "$sub" ]] && continue
      m="$(get_manifest "$sub")"
      tgt="$(target_for "$sub" "$m")"
      mkdir -p "$tgt"
      echo "==> Restore $sub -> $tgt"
      rclone copy "${REMOTE}/${sub}" "$tgt" --progress --transfers 8
      dw_audit_log "rehydrate.restore" "$sub" "restored to $tgt"
      dw_stats_inc "rehydrate.restore"
      rebuild_dir "$tgt"
    done
    echo ""
    echo "==> Done."
    ;;

  rebuild)
    d="${1:?usage: rebuild <local_path>}"
    [[ -d "$d" ]] || { echo "!! not a directory: $d"; exit 1; }
    rebuild_dir "$d"
    ;;

  all)
    ASSUME_YES=true
    readarray -t all < <(list_archives)
    [[ ${#all[@]} -eq 0 ]] && { echo "   no archives"; exit 0; }
    for sub in "${all[@]}"; do
      [[ -z "$sub" ]] && continue
      m="$(get_manifest "$sub")"
      tgt="$(target_for "$sub" "$m")"
      mkdir -p "$tgt"
      echo "==> Restore $sub -> $tgt"
      rclone copy "${REMOTE}/${sub}" "$tgt" --transfers 8
      dw_audit_log "rehydrate.restore" "$sub" "auto-restored to $tgt"
      dw_stats_inc "rehydrate.restore"
      rebuild_dir "$tgt"
    done
    ;;

  *)
    echo "Usage:"
    echo "  $0 list"
    echo "  $0 plan    [<remote_subpath>...]"
    echo "  $0 restore [<remote_subpath>...]   [--to <base>] [--no-rebuild] [--yes]"
    echo "  $0 rebuild <local_path>"
    echo "  $0 all"
    exit 1
    ;;
esac
