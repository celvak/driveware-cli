# DriveWare on Windows

PowerShell scripts mirror the macOS/Linux bash subset: setup, sync (archive /
restore / ls / size / manifest), mount, unmount, auto-mount at logon.

## Prerequisites

```powershell
winget install Rclone.Rclone   # CLI
winget install WinFsp          # required for `mount` only — sync works without it
```

(Or: download rclone from https://rclone.org/downloads/ and WinFsp from
https://winfsp.dev. WinFsp is open-source FUSE-equivalent for Windows.)

## First-time setup

```powershell
cd <repo>
.\windows\driveware-setup.ps1
```

Pick a backend (B2 / R2 / OCI / iDrive / S3 / Wasabi), paste keys, name your
bucket. State is written to `.driveware-bucket` (gitignored).

## Mount

```powershell
.\windows\driveware-mount.ps1
# default mount point: D:\driveware
# override: $env:DW_MOUNT_POINT = "E:\cloud" ; .\windows\driveware-mount.ps1
```

`D:\driveware` (or your chosen path) becomes a real Windows drive. Apps see it
as a regular folder.

## Unmount

```powershell
.\windows\driveware-unmount.ps1
```

## Auto-mount at logon

```powershell
.\windows\Install-StartupTask.ps1
```

Registers a Scheduled Task `DriveWareAutoMount` that runs the mount script
when you log in. Uninstall:

```powershell
Unregister-ScheduledTask -TaskName DriveWareAutoMount -Confirm:$false
```

## Archive / restore

```powershell
.\windows\driveware-sync.ps1 archive  C:\old-projects\foo
.\windows\driveware-sync.ps1 restore  foo  C:\restored\foo
.\windows\driveware-sync.ps1 ls
.\windows\driveware-sync.ps1 size
.\windows\driveware-sync.ps1 manifest foo
```

The archive command uses the same `rclone-filter.txt` as macOS/Linux —
node_modules, build dirs, caches all skipped automatically.

## What's NOT in the Windows port (yet)

- **Build-pause** (active webpack/vite detection) — bash only
- **Git-aware metadata capture** — bash only
- **DB-aware SQLite snapshots** — bash only
- **Audit log + tamper-evident hash chain** — bash only (planned)
- **Network gate (CIDR/VPN)** — bash only (planned)
- **Local dashboard (Python)** — works on Windows if Python 3 is installed:
  ```powershell
  python .\dashboard\server.py
  # then open http://127.0.0.1:7777
  ```

The bash-only features will be ported as v0.4 — the priority was getting
mount + sync + auto-mount working on Windows so the core "extension into
the cloud" workflow is usable.

## Execution policy

If PowerShell blocks the scripts:

```powershell
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
```

Or run individual scripts with:

```powershell
powershell -ExecutionPolicy Bypass -File .\windows\driveware-setup.ps1
```
