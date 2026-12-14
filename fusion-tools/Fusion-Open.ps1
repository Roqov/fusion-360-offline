param(
    [int]$SyncSeconds = 60
)

# Fusion Open: opens internet, starts Fusion, lets the queued designs upload,
# then blocks internet for the whole work session.
# Runs hidden. All messages go to fusion-tools\logs.

$ErrorActionPreference = 'Stop'
$rulePrefix = 'Fusion Offline Block'

$logDir = Join-Path $PSScriptRoot 'logs'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logPath = Join-Path $logDir ('Fusion-Open_{0}.log' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))

function Log([string]$text) {
    Add-Content -Path $logPath -Value ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $text) -Encoding UTF8
}

# Keep the log folder small: 30 newest files.
Get-ChildItem $logDir -File | Sort-Object LastWriteTime -Descending | Select-Object -Skip 30 | Remove-Item -Force -ErrorAction SilentlyContinue

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Log 'Not administrator: restarting with the UAC prompt.'
    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" -SyncSeconds $SyncSeconds"
    exit
}

Log 'Start.'

try {
    $roots = @(
        "$env:LOCALAPPDATA\Autodesk\webdeploy\production",
        "$env:ProgramFiles\Autodesk"
    )

    $exes = @()
    foreach ($root in $roots) {
        if (Test-Path $root) {
            $exes += Get-ChildItem -Path $root -Recurse -Depth 3 -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq 'Fusion360.exe' -or $_.Name -eq 'FusionLauncher.exe' }
        }
    }
    $exes = $exes | Sort-Object FullName -Unique

    if (-not $exes) {
        Log 'Fusion360.exe not found. Nothing done.'
        exit 1
    }
    Log ('Found {0} Fusion program(s).' -f $exes.Count)

    # 1. Open the internet.
    $old = Get-NetFirewallRule -DisplayName "$rulePrefix*" -ErrorAction SilentlyContinue
    if ($old) {
        $old | Remove-NetFirewallRule
        Log ('Internet opened: {0} rule(s) removed.' -f $old.Count)
    } else {
        Log 'Internet was already open.'
    }

    # 2. Start Fusion if it is not running.
    # Explorer starts it as the normal user, without administrator rights,
    # and its debug text does not reach any window of ours.
    if (-not (Get-Process Fusion360 -ErrorAction SilentlyContinue)) {
        $main = $exes |
            Where-Object { $_.Name -eq 'Fusion360.exe' } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1

        Start-Process explorer.exe -ArgumentList "`"$($main.FullName)`""
        Log ('Fusion started: {0}' -f $main.FullName)
        Start-Sleep -Seconds 15

        if (-not (Get-Process Fusion360 -ErrorAction SilentlyContinue)) {
            Log 'Fusion did not start through explorer. Second try.'
            $out = Join-Path $logDir 'fusion-start.log'
            Start-Process -FilePath $main.FullName -RedirectStandardOutput $out -RedirectStandardError "$out.err"
        }
    } else {
        Log 'Fusion is already running.'
    }

    # 3. Let the queued uploads and the license check finish.
    Log ('Waiting {0} seconds for the sync.' -f $SyncSeconds)
    Start-Sleep -Seconds $SyncSeconds

    # 4. Block the internet for the work session.
    $i = 0
    foreach ($exe in $exes) {
        $i++
        New-NetFirewallRule -DisplayName "$rulePrefix $i" -Direction Outbound -Program $exe.FullName -Action Block -Profile Any | Out-Null
        Log ('Blocked: {0}' -f $exe.FullName)
    }
    Log ('Done. Blocked {0} program(s). Work goes without internet.' -f $i)
}
catch {
    Log ('ERROR: {0}' -f $_.Exception.Message)
    exit 1
}
