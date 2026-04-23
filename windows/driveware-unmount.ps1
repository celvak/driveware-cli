# DriveWare Windows unmount — stop the rclone mount process.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RemoteName = if ($env:DW_REMOTE_NAME) { $env:DW_REMOTE_NAME } else { "driveware" }
$RepoDir    = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$BucketFile = Join-Path $RepoDir ".driveware-bucket"

if (-not (Test-Path $BucketFile)) { Write-Host "!! No bucket recorded."; exit 1 }
$Bucket = (Get-Content $BucketFile).Trim()

$procs = Get-Process rclone -ErrorAction SilentlyContinue | Where-Object {
    $_.CommandLine -and $_.CommandLine -like "*${RemoteName}:${Bucket}*"
}
if (-not $procs) {
    Write-Host "   no DriveWare mount process running"
    exit 0
}
$procs | Stop-Process -Force
Write-Host "==> Unmounted (stopped $($procs.Count) rclone process(es))"
