# DriveWare menu bar app

Minimal AppKit/Swift menu bar app. Polls the bash scripts every 5 seconds and
exposes mount/unmount, "open in Finder", and "open dashboard" actions.

## Build

```bash
./build.sh
open ./build/DriveWare.app
```

First launch is blocked by macOS Gatekeeper because the binary is unsigned.
Right-click `DriveWare.app` → **Open** → **Open** to bypass once. Or:
**System Settings → Privacy & Security → Open Anyway**.

## Install to /Applications

```bash
./build.sh --install
open /Applications/DriveWare.app
```

## Auto-launch at login

Drag `DriveWare.app` onto **System Settings → General → Login Items → Open at Login → +**.
(There is no separate launchd plist for the menu bar app — login items are the
right idiom for GUI apps.)

## How it locates the repo

Resolution order:
1. `DRIVEWARE_REPO` env var
2. UserDefaults (set via menu → "Set Repo Path…")
3. Auto-discovery: walks up from the .app bundle looking for `.driveware-bucket`
   or `bin/driveware-setup.sh`
4. Fallback: `$HOME` (you'll need to set the path manually via the menu)

If the menu shows "Bucket: not configured" and you've run setup, click
**Set Repo Path…** and select the repo root (the directory containing `bin/`,
`dashboard/`, etc.).

## What the app does

- **Status icon** in the menu bar (`externaldrive.connected.to.line.below`)
- Menu shows: bucket name, mount state, network policy + check, last sync
- **Mount / Unmount** — runs `bin/driveware-mount.sh` or `bin/driveware-unmount.sh`
- **Open in Finder** — opens `~/driveware`
- **Open Dashboard…** — starts `bin/driveware-dashboard.sh start` and opens `http://127.0.0.1:7777`

## What it does not do

- Does NOT bundle business logic — it shells out to the scripts. If you change
  `bin/`, the menu bar app picks up the changes immediately (no rebuild needed).
- Does NOT auto-start at login by default. Use the Login Items step above.
- Does NOT poll the cloud — only local state (mount, network policy, audit log).
  Storage size + recent activity live in the dashboard web UI.

## Code signing (eventually)

For distribution outside your Mac you'll need an Apple Developer account
($99/yr) to sign + notarize. Sketch:

```bash
codesign --deep --force --sign "Developer ID Application: Your Name (TEAMID)" \
  build/DriveWare.app

xcrun notarytool submit DriveWare.zip \
  --apple-id you@example.com --team-id TEAMID --keychain-profile "AC_PASSWORD" --wait

xcrun stapler staple build/DriveWare.app
```

Skip until you actually distribute to others.
