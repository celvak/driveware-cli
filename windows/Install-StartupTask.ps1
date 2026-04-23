# Register a Scheduled Task that runs driveware-mount.ps1 at user logon.
[CmdletBinding()]
param(
    [string] $TaskName = "DriveWareAutoMount"
)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoDir    = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$Script     = Join-Path $RepoDir "windows\driveware-mount.ps1"

if (-not (Test-Path $Script)) { Write-Host "!! mount script missing: $Script"; exit 1 }

$action  = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$Script`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopIfGoingOnBatteries -AllowStartIfOnBatteries
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -RunLevel Limited

if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
}
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Settings $settings -Principal $principal -Description "Mount DriveWare at logon" | Out-Null

Write-Host "==> Scheduled Task installed: $TaskName"
Write-Host "   Mount will run at next logon."
Write-Host "   Uninstall: Unregister-ScheduledTask -TaskName $TaskName -Confirm:`$false"
