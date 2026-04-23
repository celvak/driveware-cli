# DriveWare Windows setup — multi-cloud config wizard.
# Mirrors bin/driveware-setup.sh. Requires rclone in PATH.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RemoteName = if ($env:DW_REMOTE_NAME) { $env:DW_REMOTE_NAME } else { "driveware" }
$RepoDir    = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$BucketFile = Join-Path $RepoDir ".driveware-bucket"

Write-Host ""
Write-Host "==> DriveWare setup (Windows)"
Write-Host "    rclone remote: $RemoteName"
Write-Host "    repo:          $RepoDir"
Write-Host ""

if (-not (Get-Command rclone -ErrorAction SilentlyContinue)) {
    Write-Host "!! rclone not found in PATH. Install from https://rclone.org/downloads/ or:"
    Write-Host "   winget install Rclone.Rclone"
    exit 1
}
if (-not (Get-Command winfsp.launcher -ErrorAction SilentlyContinue) -and -not (Test-Path "${env:ProgramFiles}\WinFsp")) {
    Write-Host "   ! WinFsp not detected. Required for mount only (sync still works)."
    Write-Host "     Install: winget install WinFsp"
}

$existing = & rclone listremotes 2>$null
if ($existing -and ($existing -match "^${RemoteName}:$")) {
    Write-Host "   Remote '$RemoteName' already configured — skipping rclone config."
    if (-not (Test-Path $BucketFile)) {
        $bucket = Read-Host "   Existing remote found but no bucket recorded. Bucket name"
        Set-Content -Path $BucketFile -Value $bucket -NoNewline
    }
} else {
    Write-Host "   Pick a cloud backend."
    Write-Host "     1) Backblaze B2     (10GB free, default)"
    Write-Host "     2) Cloudflare R2    (10GB free, `$0 egress)"
    Write-Host "     3) Oracle OCI       (20GB free + 10TB free egress)"
    Write-Host "     4) iDrive E2        (cheapest active tier)"
    Write-Host "     5) AWS S3"
    Write-Host "     6) Wasabi"
    $choice = Read-Host "   Choice [1-6, default 1]"
    if (-not $choice) { $choice = "1" }

    switch ($choice) {
        "1" {
            $key    = Read-Host "   B2 keyID"
            $secret = Read-Host "   B2 applicationKey" -AsSecureString
            $bucket = Read-Host "   B2 bucket name"
            $plain  = [System.Net.NetworkCredential]::new("", $secret).Password
            & rclone config create $RemoteName b2 account $key key $plain hard_delete true | Out-Null
        }
        "2" {
            $acct   = Read-Host "   R2 Account ID"
            $key    = Read-Host "   R2 Access Key ID"
            $secret = Read-Host "   R2 Secret Access Key" -AsSecureString
            $bucket = Read-Host "   R2 bucket name"
            $plain  = [System.Net.NetworkCredential]::new("", $secret).Password
            & rclone config create $RemoteName s3 provider Cloudflare access_key_id $key secret_access_key $plain endpoint "https://${acct}.r2.cloudflarestorage.com" acl private | Out-Null
        }
        "3" {
            $key    = Read-Host "   OCI Access Key"
            $secret = Read-Host "   OCI Secret Key" -AsSecureString
            $ns     = Read-Host "   OCI namespace"
            $region = Read-Host "   OCI region (e.g. us-ashburn-1)"
            $bucket = Read-Host "   OCI bucket name"
            $plain  = [System.Net.NetworkCredential]::new("", $secret).Password
            & rclone config create $RemoteName s3 provider Other access_key_id $key secret_access_key $plain endpoint "https://${ns}.compat.objectstorage.${region}.oraclecloud.com" acl private | Out-Null
        }
        "4" {
            $key    = Read-Host "   iDrive E2 Access Key ID"
            $secret = Read-Host "   iDrive E2 Secret Access Key" -AsSecureString
            $endpoint = Read-Host "   iDrive E2 endpoint (e.g. https://v0.n2.idrivee2-43.com)"
            $bucket = Read-Host "   iDrive bucket name"
            $plain  = [System.Net.NetworkCredential]::new("", $secret).Password
            & rclone config create $RemoteName s3 provider IDrive access_key_id $key secret_access_key $plain endpoint $endpoint acl private | Out-Null
        }
        "5" {
            $key    = Read-Host "   AWS Access Key ID"
            $secret = Read-Host "   AWS Secret Access Key" -AsSecureString
            $region = Read-Host "   AWS region (e.g. us-east-1)"
            $bucket = Read-Host "   S3 bucket name"
            $plain  = [System.Net.NetworkCredential]::new("", $secret).Password
            & rclone config create $RemoteName s3 provider AWS access_key_id $key secret_access_key $plain region $region acl private storage_class STANDARD_IA | Out-Null
        }
        "6" {
            $key    = Read-Host "   Wasabi Access Key"
            $secret = Read-Host "   Wasabi Secret Key" -AsSecureString
            $region = Read-Host "   Wasabi region (e.g. us-east-1)"
            $bucket = Read-Host "   Wasabi bucket name"
            $plain  = [System.Net.NetworkCredential]::new("", $secret).Password
            & rclone config create $RemoteName s3 provider Wasabi access_key_id $key secret_access_key $plain endpoint "https://s3.${region}.wasabisys.com" acl private | Out-Null
        }
        default { Write-Host "!! invalid choice: $choice"; exit 1 }
    }

    Write-Host "   Saved remote '$RemoteName'. Testing connection..."
    & rclone lsd "${RemoteName}:" *> $null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "!! Could not list buckets. Verify keys are correct and have list permission."
        exit 1
    }
    Set-Content -Path $BucketFile -Value $bucket -NoNewline
    Write-Host "   Bucket '$bucket' recorded."
}

Write-Host ""
Write-Host "==> Setup complete."
Write-Host "   Mount:   .\windows\driveware-mount.ps1"
Write-Host "   Archive: .\windows\driveware-sync.ps1 archive <path>"
Write-Host "   Auto-mount on login: .\windows\Install-StartupTask.ps1"
