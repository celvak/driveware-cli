# DriveWare

> **Mount cloud storage as a dev-aware local folder.** Skips `node_modules`, captures git/DB state, restores workspaces on any machine. Free forever (BYOC). MIT.

`~/driveware` is a real filesystem path. Apps see it as a local folder. Behind it: a Backblaze B2 / Cloudflare R2 / Oracle OCI / iDrive E2 / AWS S3 / Wasabi bucket of your choice.

```
~/driveware (real folder, NFS on macOS / FUSE on Linux / WinFsp on Windows)
     │
     ├── 5 GB local cache (recently-touched files = SSD speed)
     │
     └── your cloud bucket (everything else)
```

## Why

You ran out of disk and faced a dumb choice:

- **External SSD** — fragile, you will drop it
- **Dropbox / iCloud / Google Drive** — chokes on `node_modules`, breaks file watchers, expensive
- **Backblaze Personal** — backup, not workspace extension; no Linux client, ever
- **Raw rclone** — works, but no dev-aware ignore rules and no git/DB awareness

DriveWare is what's missing in the middle.

## Install

```bash
curl -fsSL https://driveware.dev/install.sh | bash
```

Want to try first without signing up for any cloud? After install:

```bash
driveware try                # 14-day trial, 5 GB, zero signup
driveware try mount          # ~/driveware-try is now live
# when you're hooked:
driveware setup              # bring your own cloud (free forever)
driveware try upgrade        # or upgrade to a managed tier ($9/mo)
```

Prefer not to pipe to bash? Clone manually:

```bash
git clone https://github.com/celvak/driveware-cli ~/.driveware/cli
cd ~/.driveware/cli
./bin/driveware-setup.sh
```

Requires: `git`, `curl`, `rclone`. Optional: `sqlite3` (stats), Python 3 (dashboard), Swift toolchain (menu bar app on macOS), `fuse3` (Linux mount), WinFsp (Windows mount).

## Quickstart

```bash
./bin/driveware-setup.sh           # pick a cloud, paste keys, name your bucket
./bin/driveware-mount.sh           # ~/driveware is now live
ls ~/driveware                     # it's a real folder

./bin/driveware-sync.sh archive ~/old-projects/foo
./bin/driveware-sync.sh restore foo ~/restored-foo

./bin/driveware-install-agent.sh   # auto-mount on login (macOS)
./bin/driveware-install-systemd.sh # auto-mount on login (Linux)
```

## What's in the box

### Core CLI (bash, macOS + Linux)

| Script | What it does |
|---|---|
| `bin/driveware-setup.sh` | Multi-cloud config wizard: B2, R2, OCI, iDrive E2, AWS S3, Wasabi |
| `bin/driveware-mount.sh` | Mount cloud at `~/driveware` (macOS NFS / Linux FUSE) |
| `bin/driveware-unmount.sh` | Unmount cleanly |
| `bin/driveware-sync.sh` | `archive` / `restore` / `ls` / `size` / `manifest` — git-aware, DB-aware, build-aware |
| `bin/driveware-rehydrate.sh` | Restore archives on a new machine + auto-run `npm ci` / `cargo fetch` / `uv sync` (detects 13 package managers) |
| `bin/driveware-docker.sh` | Snapshot + restore Docker named volumes (pauses containers for consistency) |
| `bin/driveware-network.sh` | Network gate — refuse uploads outside whitelisted CIDRs / VPN interfaces |
| `bin/driveware-telemetry.sh` | Toggle opt-in anonymous telemetry (PostHog-compatible; off by default) |
| `bin/driveware-dashboard.sh` | Start/stop the local web dashboard at `http://127.0.0.1:7777` |
| `bin/driveware-install-agent.sh` | Install macOS LaunchAgent for auto-mount on login |
| `bin/driveware-install-systemd.sh` | Install Linux systemd user unit for auto-mount on login |

### Local web dashboard (Python)

`./bin/driveware-dashboard.sh start` then open `http://127.0.0.1:7777`. Pure-Python (`http.server`), no dependencies. Tabs:

- **Overview** — mount status, storage used, archive count, network policy
- **Storage** — bucket info + archive list
- **Network gate** — current policy + live check
- **Audit log** — full tamper-evident log + one-click hash-chain verify
- **Telemetry** — current opt-in state

Localhost-bound by default. For shared workstations: set `DW_DASHBOARD_TOKEN=<random>` and append `?t=<token>` to URLs.

### macOS menu bar app

```bash
./menubar/build.sh
open ./menubar/build/DriveWare.app
```

Single-source SwiftUI/AppKit. Status icon in the menu bar. Mount toggle, "open in Finder", "open dashboard". Unsigned (Gatekeeper bypass: right-click → Open). See `menubar/MENUBAR.md`.

### Windows port

PowerShell scripts mirror the macOS/Linux subset. See `windows/WINDOWS.md`. Requires `winget install Rclone.Rclone` and `winget install WinFsp` (the latter for `mount` only).

## Cross-platform support

| Feature | macOS | Linux | Windows |
|---|:-:|:-:|:-:|
| `setup` (multi-cloud wizard) | ✅ | ✅ | ✅ |
| `archive` / `restore` (with dev-aware filters) | ✅ | ✅ | ✅ |
| `mount` (real local folder) | ✅ NFS (no macFUSE) | ✅ FUSE | ✅ WinFsp |
| Auto-mount at login | ✅ launchd | ✅ systemd user unit | ✅ Scheduled Task |
| Git-aware manifests | ✅ | ✅ | ⏳ planned |
| DB-aware SQLite snapshots | ✅ | ✅ | ⏳ planned |
| Build-pause detection | ✅ | ✅ | ⏳ planned |
| Multi-machine rehydrate | ✅ | ✅ | ⏳ planned |
| Docker volume snapshots | ✅ | ✅ | ⏳ planned |
| Network gate (CIDR / VPN) | ✅ | ✅ | ⏳ planned |
| Tamper-evident audit log | ✅ | ✅ | ⏳ planned |
| Local web dashboard | ✅ | ✅ | ✅ (Python 3 required) |
| Menu bar app | ✅ | n/a | n/a |

## Dev-aware ignore rules

Default `rclone-filter.txt` excludes:

- `node_modules/`, `bower_components/`, `.pnpm-store/`
- `target/` (Rust), `dist/`, `build/`, `out/`, `.next/`, `.nuxt/`
- `.venv/`, `venv/`, `__pycache__/`, `*.pyc`, `.pytest_cache/`
- `.cache/`, `.parcel-cache/`, `.turbo/`, `.vite/`
- `.git/objects/pack/` (re-fetchable from `git fetch`)
- IDE cruft: `.idea/`, `.vscode/.history/`, `.DS_Store`

Standard rclone filter syntax — fork the file, add your stack's cache dirs, send a PR if it's a common one.

## Network gate (enterprise-style upload guard)

For client work where data should only leave over corporate VPN:

```bash
./bin/driveware-network.sh set-policy interface
./bin/driveware-network.sh require-interface utun0
./bin/driveware-network.sh require-interface tailscale0

# OR by CIDR
./bin/driveware-network.sh set-policy cidr
./bin/driveware-network.sh allow-cidr 10.0.0.0/8
```

When policy is set and you're outside the allowed network, `archive` refuses with a logged `archive.blocked` event.

## Tamper-evident audit log

Every action goes through `dw_audit_log` in `bin/lib/driveware-common.sh`. Each line includes a SHA-256 hash of `prev_hash + line_payload`. Tampering with any historical line breaks the chain.

```bash
# From the dashboard: click "Verify hash chain"
# From CLI:
source bin/lib/driveware-common.sh && dw_audit_verify
# → "OK (N lines verified)" or "TAMPER DETECTED at line N"
```

Logs at `~/Library/Logs/DriveWare/audit.log` (macOS) or `~/.local/state/driveware/audit.log` (Linux).

## Telemetry

Off by default. `driveware-setup.sh` asks once. Toggle later: `./bin/driveware-telemetry.sh on|off`. Set `DW_POSTHOG_KEY` to actually send events; without a key it's a no-op even when "on". Auditable in `bin/lib/driveware-common.sh` (~30 lines, one `curl` call). Anonymous UUID at `~/Library/Preferences/DriveWare/anon_id`.

## BYOC vs Managed

This repo is the **free forever BYOC tier**. You own the cloud account, the bucket, and the keys. We never see your data. Cloud cost = whatever Backblaze/Cloudflare/Oracle/AWS charges you directly (~$0.60/100GB/mo on B2 Standard).

If you'd rather not deal with cloud signup + key management + bucket lifecycle:

| Tier | Price | Storage | Extras |
|---|---|---|---|
| Cloud | $9/mo | 100 GB managed | Concierge install, no cloud signup |
| Pro | $19/mo | 1 TB managed | + multi-machine rehydrate sync, snapshot retention |
| Team | $49/mo | 5 TB / 5 users | + SSO, shared workspace, admin audit dashboard |
| Enterprise | Custom | Custom | SLA, dedicated bucket, on-prem option |

Sign up: https://driveware.dev/#pricing

## Architecture

```
~/driveware                    user-facing mount point
   │
   ├── rclone serve nfs         macOS only — local NFS server on 127.0.0.1:2049
   │   └── native NFS mount     macOS's built-in NFS client mounts the loopback
   │
   ├── rclone mount             Linux/Windows — direct FUSE/WinFsp mount
   │
   └── VFS cache                ~/Library/Caches/rclone (5 GB cap)
       │
       └── S3-compatible bucket   B2 / R2 / OCI / iDrive / S3 / Wasabi
```

No macFUSE (no SIP changes, no reboot on Apple Silicon). No daemon written by us — rclone is the engine. We're the dev-aware layer on top.

## Compared to alternatives

| | DriveWare | Backblaze Personal | Dropbox | Raw rclone |
|---|---|---|---|---|
| Open source | ✅ MIT | ❌ | ❌ | ✅ |
| BYOC | ✅ | ❌ | ❌ | ✅ |
| Linux client | ✅ | **❌** | ✅ | ✅ |
| Windows client | ✅ | ✅ | ✅ | ✅ |
| Skips `node_modules` by default | ✅ | ❌ | ❌ | ❌ (manual filter) |
| Git-aware manifest | ✅ | ❌ | ❌ | ❌ |
| Multi-machine rehydrate (auto-rebuild) | ✅ | ❌ | ❌ | ❌ |
| Audit log w/ tamper-evident chain | ✅ | ❌ | ❌ | ❌ |
| Network-gate / VPN restriction | ✅ | ❌ | ❌ | ❌ |
| Active workspace mount | ✅ | ❌ | partial | ✅ |
| Cost | $0 BYOC / from $9 managed | $9/mo flat | $11.99/mo (2TB) | $0 + cloud cost |

## What it is NOT

- **Not a continuous live sync** — it's archive/restore + an active mount for occasional reads. Don't put your active `~/code` in `~/driveware` and expect file watchers to fire reliably (they won't, over rclone NFS).
- **Not a full-system backup** — use Time Machine or Backblaze Personal for the OS + apps. DriveWare is for project files.
- **Not Dropbox** — different problem, different shape.

## Contributing

PRs welcome — especially for `rclone-filter.txt` additions (every language ecosystem has weird cache dirs). Bug reports + feature ideas in GitHub Issues.

## Want more than disk?

This OSS repo is the disk/workspace core. The full **DriveWare** product also expands three other local-dev resources — all configured from one GUI, one command each:

| | OSS (this repo) | DriveWare Cloud (managed) |
|---|---|---|
| Infinite disk (`~/driveware`) | ✅ | ✅ |
| Services on localhost (Postgres, Redis, Mongo…) — `run` | — | ✅ |
| Build offload (`npm run build`, `cargo build` → cloud) — `build` | — | ✅ |
| App hibernation to free RAM — `swap` | — | ✅ |
| One-click cloud host provisioning | — | ✅ |
| Non-tech browser panel | — | ✅ |

Learn more / try free: <https://driveware.dev>.

## License

MIT — see [LICENSE](./LICENSE). Applies to this repo only; the managed DriveWare Cloud product is commercial.
