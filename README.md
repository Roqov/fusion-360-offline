# Fusion 360 Offline Tools

Two small Windows scripts to run Autodesk Fusion 360 without a permanent
internet connection.

- **Fusion-Open** opens the internet, starts Fusion, waits for the queued uploads
  and the license check, then blocks the internet for the whole work session.
- **Fusion-Close** opens the internet, waits for the upload of your changes,
  saves a backup copy of the local design cache, then closes Fusion.

Both run hidden: no console window stays open, no extra processes are left.
All messages go to `fusion-tools/logs/`.

## Why

Fusion 360 wants the internet all the time. On a slow or metered link this makes
the program freeze and lose focus. With these scripts you work offline and sync
only at the start and at the end of a session.

## Requirements

- Windows 10 or 11
- Windows PowerShell 5.1 (comes with Windows)
- Administrator rights (the scripts ask for the UAC prompt themselves)
- Autodesk Fusion 360 installed

## Install

1. Copy the `fusion-tools` folder anywhere, for example `C:\Tools\fusion-tools`.
2. Make a shortcut to `Fusion-Open.vbs` and one to `Fusion-Close.vbs`.
3. Give the shortcuts the Fusion icon if you like.

Start Fusion with the Open shortcut. Close it with the Close shortcut.

## Files

| File | Purpose |
|---|---|
| `Fusion-Open.ps1` | Removes the block rules, starts Fusion, waits, adds the block rules |
| `Fusion-Close.ps1` | Removes the block rules, waits for the sync, backs up the local design cache, closes Fusion |
| `Fusion-Open.vbs` | Hidden launcher with the UAC prompt |
| `Fusion-Close.vbs` | Hidden launcher with the UAC prompt |

## Options

```powershell
# Wait 120 seconds for the sync instead of 60
Fusion-Open.ps1 -SyncSeconds 120

# Wait up to 300 seconds for the sync before the close (default 180)
Fusion-Close.ps1 -SyncSeconds 300

# Put the backups somewhere else (default D:\FusionBackup\auto)
Fusion-Close.ps1 -BackupRoot "E:\FusionBackup"

# Keep 3 backups instead of 2
Fusion-Close.ps1 -KeepBackups 3

# Open the internet and leave Fusion running (good for a cloud backup)
Fusion-Close.ps1 -SkipClose
```

## Backup on close

On every close `Fusion-Close.ps1` copies all `*.f3d` files from the local Fusion
cache (the folders `W.login\F` and `W.login\F\_XRef_`) to a new folder under
`D:\FusionBackup\auto\<date>_<time>\`. This is the copy of the designs that Fusion
kept on this computer, after the upload. If the backup drive is not ready, the
script uses `%USERPROFILE%\FusionBackup\auto` instead and writes that to the log.

Files that did not change since the previous backup are hard links to it, so
they take no extra disk space. Only new data is copied. The script keeps the
newest 2 backup folders in `D:\FusionBackup\auto` (`-KeepBackups`) and removes
the older ones. Shared files stay in the newer folders and do not take space
again.

## Sync check on close

Fusion has no direct "sync finished" flag. `Fusion-Close.ps1` uses indirect
signs from the newest Fusion log (`%LOCALAPPDATA%\Autodesk\Autodesk Fusion 360\<id>\logs\AppLogFile*.log`)
and from the cache:

- Fusion reports itself online (`onlineState: 2` or `Health Status changed ...
to operational`);
- no upload records in the log for 12 seconds (`Add item into PIM upload queue`,
`WipContentAvailable`, `Removing upload queue`);
- the upload queue file `W.login\UploadQueuedFileList.xml` is empty;
- the newest cached `.f3d` file is not changing.

When all signs hold, the script goes on to the backup and the close. If the wait
limit ends first, the log says `Sync is not confirmed`, and the script still
makes the backup and closes Fusion.

## What it changes in the system

The scripts add outbound firewall rules with the name prefix
`Fusion Offline Block` for `Fusion360.exe` and `FusionLauncher.exe`, and they
remove the same rules again. Nothing else is changed. To remove them by hand:

```powershell
Get-NetFirewallRule -DisplayName "Fusion Offline Block*" | Remove-NetFirewallRule
```

## Notes

- Save your work in Fusion before you run `Fusion-Close.vbs`. The wait is for the
  upload, not for your edits.
- Fusion needs the internet to open a cloud project. Do not block the internet
  right after the start: open the projects you need first. `Fusion-Open.vbs`
  blocks the internet 60 seconds after the launch, so use `-SyncSeconds` in
  `Fusion-Open.ps1` for a longer window.
- If Fusion stays open after 90 seconds, it shows its own window (a save question
  or an upload). Finish it there. The log says so.
- Fusion finds its own program files. Both the per-user install
  (`%LOCALAPPDATA%\Autodesk\webdeploy`) and the machine install
  (`%ProgramFiles%\Autodesk`) are supported.
- The log folder keeps the 30 newest files.

## License

MIT. See [LICENSE](LICENSE).
