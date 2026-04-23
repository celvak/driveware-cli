# DriveWare Windows sync — archive/restore/ls/size/manifest.
# Mirrors bin/driveware-sync.sh (subset: no git/db awareness yet, no audit log).
param(
    [Parameter(Position=0)] [string] $Cmd = "help",
    [Parameter(Position=1, ValueFromRemainingArguments=$true)] [string[]] $Rest = @()
)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RemoteName = if ($env:DW_REMOTE_NAME) { $env:DW_REMOTE_NAME } else { "driveware" }
$RepoDir    = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$BucketFile = Join-Path $RepoDir ".driveware-bucket"
$FilterFile = Join-Path $RepoDir "rclone-filter.txt"

if (-not (Test-Path $BucketFile)) { Write-Host "!! Run setup first: .\windows\driveware-setup.ps1"; exit 1 }
$Bucket = (Get-Content $BucketFile).Trim()
$Remote = "${RemoteName}:${Bucket}"

switch ($Cmd) {
    "archive" {
        if ($Rest.Count -lt 1) { Write-Host "usage: archive <local_path> [remote_subpath]"; exit 1 }
        $src = $Rest[0].TrimEnd('\')
        $sub = if ($Rest.Count -ge 2) { $Rest[1] } else { Split-Path -Leaf $src }
        if (-not (Test-Path $src -PathType Container)) { Write-Host "!! not a directory: $src"; exit 1 }
        Write-Host "==> Archiving $src -> $Remote/$sub"
        & rclone sync $src "${Remote}/${sub}" --filter-from $FilterFile --progress --transfers 8 --checkers 16
    }
    "restore" {
        if ($Rest.Count -lt 1) { Write-Host "usage: restore <remote_subpath> [local_path]"; exit 1 }
        $sub = $Rest[0]
        $dst = if ($Rest.Count -ge 2) { $Rest[1] } else { Join-Path $env:USERPROFILE "driveware-restore\$sub" }
        $parent = Split-Path -Parent $dst
        if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
        Write-Host "==> Restoring $Remote/$sub -> $dst"
        & rclone copy "${Remote}/${sub}" $dst --progress
    }
    "ls" {
        $sub = if ($Rest.Count -ge 1) { $Rest[0] } else { "" }
        & rclone lsd "${Remote}/${sub}" 2>$null
        if ($LASTEXITCODE -ne 0) { & rclone ls "${Remote}/${sub}" | Select-Object -First 50 }
    }
    "size" {
        $sub = if ($Rest.Count -ge 1) { $Rest[0] } else { "" }
        & rclone size "${Remote}/${sub}"
    }
    "manifest" {
        if ($Rest.Count -lt 1) { Write-Host "usage: manifest <remote_subpath>"; exit 1 }
        $sub = $Rest[0]
        & rclone cat "${Remote}/${sub}/.driveware-manifest.json" 2>$null
        if ($LASTEXITCODE -ne 0) { Write-Host "   No manifest for $sub" }
    }
    default {
        Write-Host "Usage:"
        Write-Host "  driveware-sync.ps1 archive  <local_path> [remote_subpath]"
        Write-Host "  driveware-sync.ps1 restore  <remote_subpath> [local_path]"
        Write-Host "  driveware-sync.ps1 manifest <remote_subpath>"
        Write-Host "  driveware-sync.ps1 ls       [remote_subpath]"
        Write-Host "  driveware-sync.ps1 size     [remote_subpath]"
        exit 1
    }
}
