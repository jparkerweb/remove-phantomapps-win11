# Remove-PhantomApps (Win 11)

<img src="https://github.com/jparkerweb/remove-phantomapps-win11/blob/main/banner.jpg?raw=true" alt="banner" style="max-width:800px;">

A PowerShell script that finds and removes "phantom" apps from **Settings > Apps > Installed apps** on Windows 11.

A phantom app is an entry that still shows in the Installed apps list even though the app itself is gone. Typical causes are a game folder deleted by hand, a failed or interrupted uninstall, or a cleaner tool that removed files but not the registry entry. Clicking Uninstall on these entries does nothing or shows an error.

## Features

- **Dry run by default.** Nothing is changed unless you pass `-Remove`.
- **Registry backups.** Each Uninstall key is exported to a `.reg` file before it is deleted, so any removal can be undone by double-clicking the file.
- **Conservative detection.** An entry is only flagged when the evidence on disk is gone (see below).
- **Covers both app types:** classic Win32/MSI installs and AppX/MSIX (Store) packages.
- **Log file** of everything removed or failed.

## Requirements

- Windows 11 (should also work on Windows 10)
- PowerShell 5.1 or PowerShell 7+
- Administrator rights for a full cleanup. Without them, the script still scans, but cannot remove HKLM entries or all-user AppX packages.

## Usage

Open an **elevated** PowerShell window in the folder containing the script.

```powershell
# 1. Preview what would be removed (no changes made)
.\Remove-PhantomApps.ps1

# 2. Remove the phantom entries (asks for confirmation first)
.\Remove-PhantomApps.ps1 -Remove
```

If script execution is blocked, allow it for the current session only:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
```

### Parameters

| Parameter | Description |
|-----------|-------------|
| `-Remove` | Actually delete the phantom entries. Without it, the script only reports. |
| `-Force` | Skip the confirmation prompt when removing. |
| `-SkipWin32` | Do not scan the Uninstall registry keys. |
| `-SkipAppx` | Do not scan AppX/MSIX packages. |
| `-BackupDir <path>` | Where `.reg` backups and the log are written. Default: `Desktop\PhantomAppsBackup-<timestamp>`. |

### Example output

```
Found 2 phantom app(s):

Type  Name                   Version Reason
----  ----                   ------- ------
Win32 Gears of War: Reloaded         uninstaller missing: C:\Games\Gears of War - Reloaded\unins000.exe; install folder missing: C:\Games\Gears of War - Reloaded\
Win32 Queen's Domain                 uninstaller missing: C:\Games\Queen's Domain\unins000.exe; install folder missing: C:\Games\Queen's Domain\

Dry run only. Re-run with -Remove to delete these entries.
```

## How it works

### Win32 entries

The script reads these registry locations:

- `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall`
- `HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall`
- `HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall`
- `HKCU\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall`

An entry is considered phantom when:

- **Standard installers:** the uninstaller executable does not exist, and the install folder (if one is recorded) does not exist.
- **MSI installs:** the recorded install folder and the icon file are both missing. MSI removal is owned by Windows Installer, so these are treated more cautiously.

Entries are skipped when they are not shown in Settings or are not standalone apps: those with no `DisplayName`, `SystemComponent=1`, or a parent product (updates and patches).

### AppX / MSIX packages

A package is considered phantom when its status is not `Ok` or its install folder is missing. Framework packages, resource packages, non-removable packages and system-signed packages are always skipped.

## Restoring a removed entry

Open the backup folder printed at the end of the run and double-click the `.reg` file for the app you want back. Windows will ask for confirmation to merge it into the registry. AppX packages are not backed up and must be reinstalled from the Store if needed.

## Safety notes

- Run the dry run first and read the list before using `-Remove`.
- The script only removes the *entry*. It never deletes files on disk.
- Heuristics can be wrong for unusual installers, for example an app whose uninstaller lives on a drive that is currently disconnected. Check the list for network or removable drives before removing.
- Use at your own risk. Consider creating a restore point first.

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
