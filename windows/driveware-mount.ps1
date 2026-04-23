# DriveWare Windows mount — uses WinFsp + rclone mount.
# Default mount target: D:\driveware  (override via $env:DW_MOUNT_POINT)
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RemoteName = if ($env:DW_REMOTE_NAME) { $env:DW_REMOTE_NAME } else { "driveware" }
$MountPoint = if ($env:DW_MOUNT_POINT) { $env:DW_MOUNT_POINT } else { "D:\driveware" }
$RepoDir    = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$BucketFile = Join-Path $RepoDir ".driveware-bucket"
$LogDir     = Join-Path $RepoDir "logs"
$LogFile    = Join-Path $LogDir "driveware.log"

if (-not (Test-Path $BucketFile)) { Write-Host "!! Run .\windows\driveware-setup.ps1 first"; exit 1 }
$Bucket = (Get-Content $BucketFile).Trim()

if (-not (Test-Path "${env:ProgramFiles}\WinFsp")) {
    Write-Host "!! WinFsp not installed. rclone mount on Windows requires WinFsp."
    Write-Host "   Install: winget install WinFsp"
    Write-Host "   Then re-run this script."
    exit 1
}

if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }

# Kill any existing mount on this point
Get-Process rclone -ErrorAction SilentlyContinue | Where-Object {
    $_.CommandLine -and $_.CommandLine -like "*${RemoteName}:${Bucket}*"
} | Stop-Process -Force -ErrorAction SilentlyContinue

Write-Host "==> Mounting ${RemoteName}:${Bucket} at $MountPoint"
$args = @(
    "mount", "${RemoteName}:${Bucket}", $MountPoint,
    "--vfs-cache-mode", "writes",
    "--vfs-cache-max-age", "24h",
    "--vfs-cache-max-size", "5G",
    "--dir-cache-time", "10m",
    "--log-level", "INFO",
    "--log-file", $LogFile
)
Start-Process -FilePath "rclone" -ArgumentList $args -WindowStyle Hidden
Start-Sleep -Seconds 2

if (Test-Path $MountPoint) {
    Write-Host "==> Mounted. $MountPoint now points to ${RemoteName}:${Bucket}"
    Write-Host "   Log:     $LogFile"
    Write-Host "   Unmount: .\windows\driveware-unmount.ps1"
} else {
    Write-Host "!! Mount may have failed. Check $LogFile"
    exit 1
}
