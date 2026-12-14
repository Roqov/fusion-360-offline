# Fusion 360 Offline Tools

Two small Windows scripts to run Autodesk Fusion 360 without a permanent
internet connection.

- **Fusion-Open** opens the internet, starts Fusion, waits for the queued uploads
  and the license check, then blocks the internet for the whole work session.
- **Fusion-Close** opens the internet, waits for the upload of your changes, then
  closes Fusion.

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
| `Fusion-Close.ps1` | Removes the block rules, waits, closes Fusion |
| `Fusion-Open.vbs` | Hidden launcher with the UAC prompt |
| `Fusion-Close.vbs` | Hidden launcher with the UAC prompt |

## Options

```powershell
# Wait 120 seconds for the sync instead of 60
Fusion-Open.ps1 -SyncSeconds 120

# Open the internet and leave Fusion running (good for a cloud backup)
Fusion-Close.ps1 -SkipClose
```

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
- If Fusion stays open after 90 seconds, it shows its own window (a save question
  or an upload). Finish it there. The log says so.
- Fusion finds its own program files. Both the per-user install
  (`%LOCALAPPDATA%\Autodesk\webdeploy`) and the machine install
  (`%ProgramFiles%\Autodesk`) are supported.
- The log folder keeps the 30 newest files.

## License

MIT. See [LICENSE](LICENSE).
