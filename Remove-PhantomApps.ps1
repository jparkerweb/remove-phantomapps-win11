<#
.SYNOPSIS
    Finds and removes "phantom" apps from Settings > Apps > Installed apps on Windows 11.

.DESCRIPTION
    A phantom app is an entry that still shows in Installed apps although the app is gone:
      1. Win32 entries (Uninstall registry keys) whose uninstaller, install folder and icon
         no longer exist on disk, so clicking Uninstall does nothing or errors.
      2. Broken AppX/MSIX packages whose install folder is missing or whose status is not Ok.

    Default is a DRY RUN: it only lists what it found. Pass -Remove to delete.
    Each removed registry key is exported to a .reg backup first (restore by double-clicking).

.PARAMETER Remove
    Actually delete the phantom entries. Without it, nothing is changed.
.PARAMETER SkipAppx
    Do not scan AppX/MSIX packages.
.PARAMETER SkipWin32
    Do not scan Uninstall registry keys.
.PARAMETER Force
    Do not prompt for confirmation before removing.
.PARAMETER BackupDir
    Where .reg backups and the log are written. Default: Desktop\PhantomAppsBackup-<timestamp>

.EXAMPLE
    .\Remove-PhantomApps.ps1            # preview only
    .\Remove-PhantomApps.ps1 -Remove    # remove after confirmation
#>
[CmdletBinding()]
param(
    [switch]$Remove,
    [switch]$SkipAppx,
    [switch]$SkipWin32,
    [switch]$Force,
    [string]$BackupDir = (Join-Path ([Environment]::GetFolderPath('Desktop')) ("PhantomAppsBackup-" + (Get-Date -Format 'yyyyMMdd-HHmmss')))
)

$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Warning "Not running as Administrator. HKLM entries and all-user AppX packages cannot be removed. Re-run from an elevated PowerShell for a full cleanup."
}

function Get-ExePath([string]$cmd) {
    if ([string]::IsNullOrWhiteSpace($cmd)) { return $null }
    $cmd = [Environment]::ExpandEnvironmentVariables($cmd.Trim())
    if ($cmd -match '^"([^"]+)"') { return $Matches[1] }
    if ($cmd -match '^(.+?\.(exe|bat|cmd|com|msc|lnk))(\s|$)') { return $Matches[1] }
    return ($cmd -split '\s+')[0]
}

function Test-PathSafe([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return $false }
    $p = [Environment]::ExpandEnvironmentVariables($p.Trim().Trim('"'))
    $p = ($p -replace ',\s*-?\d+$', '')   # DisplayIcon "file.exe,0"
    try { return (Test-Path -LiteralPath $p -ErrorAction Stop) } catch { return $false }
}

function Get-Win32Phantoms {
    $roots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    foreach ($root in $roots) {
        if (-not (Test-Path $root)) { continue }
        foreach ($key in Get-ChildItem $root -ErrorAction SilentlyContinue) {
            $p = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
            if (-not $p.DisplayName) { continue }                 # not listed in Settings
            if ($p.SystemComponent -eq 1) { continue }            # hidden from Settings
            if ($p.ParentKeyName -or $p.ParentDisplayName) { continue } # updates/patches

            $uninst = if ($p.QuietUninstallString) { $p.QuietUninstallString } else { $p.UninstallString }
            $isMsi  = ($uninst -match 'msiexec') -or ($key.PSChildName -match '^\{[0-9A-Fa-f-]{36}\}$' -and $p.WindowsInstaller -eq 1)

            $reasons = @()
            if ($isMsi) {
                # MSI: Windows Installer owns removal, so only flag when every on-disk trace is gone.
                $loc = $p.InstallLocation
                if (-not $loc -or (Test-PathSafe $loc)) { continue }          # unknown or present: keep
                if (Test-PathSafe $p.DisplayIcon) { continue }
                $reasons += "MSI install folder missing: $loc"
            } else {
                if (-not $uninst) {
                    # No uninstaller at all: Settings shows a disabled/no-op entry. Flag only if files also gone.
                    if ($p.InstallLocation -and (Test-PathSafe $p.InstallLocation)) { continue }
                    if (Test-PathSafe $p.DisplayIcon) { continue }
                    if (-not $p.InstallLocation -and -not $p.DisplayIcon) { continue } # nothing to verify
                    $reasons += 'no uninstaller and files missing'
                } else {
                    $exe = Get-ExePath $uninst
                    if (Test-PathSafe $exe) { continue }
                    if ($exe -match '^(?i)(msiexec|rundll32|cmd|powershell|pwsh|wscript|cscript)(\.exe)?$') { continue } # system launchers
                    if ($p.InstallLocation -and (Test-PathSafe $p.InstallLocation)) { continue }
                    $reasons += "uninstaller missing: $exe"
                    if ($p.InstallLocation) { $reasons += "install folder missing: $($p.InstallLocation)" }
                }
            }
            [pscustomobject]@{
                Type    = 'Win32'
                Name    = $p.DisplayName
                Version = $p.DisplayVersion
                Reason  = ($reasons -join '; ')
                Key     = $key.PSPath
                RegPath = ($key.Name)     # HKEY_LOCAL_MACHINE\...
                Package = $null
            }
        }
    }
}

function Get-AppxPhantoms {
    try { $pkgs = Get-AppxPackage -AllUsers -ErrorAction Stop } catch { $pkgs = Get-AppxPackage -ErrorAction SilentlyContinue }
    foreach ($pkg in $pkgs) {
        if ($pkg.IsFramework -or $pkg.IsResourcePackage -or $pkg.NonRemovable) { continue }
        if ($pkg.SignatureKind -eq 'System') { continue }
        $reasons = @()
        if ($pkg.Status -and $pkg.Status -ne 'Ok') { $reasons += "status: $($pkg.Status)" }
        if ($pkg.InstallLocation -and -not (Test-Path -LiteralPath $pkg.InstallLocation)) { $reasons += "install folder missing: $($pkg.InstallLocation)" }
        if ($reasons) {
            [pscustomobject]@{
                Type = 'AppX'; Name = $pkg.Name; Version = "$($pkg.Version)"
                Reason = ($reasons -join '; '); Key = $null; RegPath = $null; Package = $pkg
            }
        }
    }
}

# ---- scan ----
$found = @()
if (-not $SkipWin32) { Write-Host 'Scanning Uninstall registry keys...'; $found += @(Get-Win32Phantoms) }
if (-not $SkipAppx)  { Write-Host 'Scanning AppX/MSIX packages...';      $found += @(Get-AppxPhantoms) }

if (-not $found) { Write-Host 'No phantom apps found.' -ForegroundColor Green; return }

Write-Host ("`nFound {0} phantom app(s):" -f $found.Count) -ForegroundColor Yellow
$found | Sort-Object Type, Name | Format-Table Type, Name, Version, Reason -AutoSize -Wrap | Out-String -Width 220 | Write-Host

if (-not $Remove) {
    Write-Host 'Dry run only. Re-run with -Remove to delete these entries.' -ForegroundColor Cyan
    return
}

if (-not $Force) {
    $ans = Read-Host "Remove all $($found.Count) entries listed above? (y/N)"
    if ($ans -notmatch '^(y|yes)$') { Write-Host 'Cancelled.'; return }
}

New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
$log = Join-Path $BackupDir 'removal-log.txt'
$ok = 0; $fail = 0

foreach ($item in $found) {
    try {
        if ($item.Type -eq 'Win32') {
            $safe = ($item.Name -replace '[^\w\.-]', '_')
            $file = Join-Path $BackupDir ("{0}-{1}.reg" -f $safe, ([guid]::NewGuid().ToString('N').Substring(0, 6)))
            & reg.exe export $item.RegPath $file /y | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Backup export failed, not deleting." }
            Remove-Item -LiteralPath $item.Key -Recurse -Force
        } else {
            $pkg = $item.Package
            try { Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop }
            catch { Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop }
        }
        $ok++
        Add-Content $log "REMOVED [$($item.Type)] $($item.Name) ($($item.Reason))"
        Write-Host "Removed: $($item.Name)" -ForegroundColor Green
    } catch {
        $fail++
        Add-Content $log "FAILED  [$($item.Type)] $($item.Name): $($_.Exception.Message)"
        Write-Warning "Failed: $($item.Name): $($_.Exception.Message)"
    }
}

Write-Host "`nDone. Removed $ok, failed $fail. Backups and log: $BackupDir" -ForegroundColor Cyan
Write-Host 'Reopen Settings > Apps > Installed apps to see the refreshed list.'
