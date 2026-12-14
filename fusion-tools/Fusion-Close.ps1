param(
    [int]$SyncSeconds = 60,
    [switch]$SkipClose
)

# Fusion Close: opens internet, lets the running Fusion upload the changes,
# then closes Fusion.
# Runs hidden. All messages go to fusion-tools\logs.

$ErrorActionPreference = 'Stop'
$rulePrefix = 'Fusion Offline Block'

$logDir = Join-Path $PSScriptRoot 'logs'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logPath = Join-Path $logDir ('Fusion-Close_{0}.log' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))

function Log([string]$text) {
    Add-Content -Path $logPath -Value ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $text) -Encoding UTF8
}

Get-ChildItem $logDir -File | Sort-Object LastWriteTime -Descending | Select-Object -Skip 30 | Remove-Item -Force -ErrorAction SilentlyContinue

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Log 'Not administrator: restarting with the UAC prompt.'
    $more = "-SyncSeconds $SyncSeconds"
    if ($SkipClose) { $more = "$more -SkipClose" }
    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" $more"
    exit
}

Log 'Start. Save your work in Fusion now.'

try {
    # 1. Open the internet.
    $old = Get-NetFirewallRule -DisplayName "$rulePrefix*" -ErrorAction SilentlyContinue
    if ($old) {
        $old | Remove-NetFirewallRule
        Log ('Internet opened: {0} rule(s) removed.' -f $old.Count)
    } else {
        Log 'Internet was already open.'
    }

    $proc = Get-Process Fusion360 -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $proc) {
        Log 'Fusion is not running. Nothing to sync or close.'
        exit 0
    }

    # 2. Wait for the upload. Fusion reconnects by itself.
    Log ('Waiting {0} seconds for the upload.' -f $SyncSeconds)
    Start-Sleep -Seconds $SyncSeconds

    if ($SkipClose) {
        Log 'Wait is over. Fusion is left open (SkipClose).'
        exit 0
    }

    # 3. Ask Fusion to close itself.
    Log 'Closing Fusion.'
    $proc.Refresh()
    if ($proc.MainWindowHandle -ne 0) {
        $proc.CloseMainWindow() | Out-Null
    } else {
        Log 'Fusion has no main window. Close it from its own menu.'
    }

    for ($s = 0; $s -lt 90; $s++) {
        Start-Sleep -Seconds 1
        if (-not (Get-Process Fusion360 -ErrorAction SilentlyContinue)) {
            Log 'Fusion closed. Done.'
            exit 0
        }
    }

    Log 'Fusion is still open after 90 seconds. It may show its own window (save question or upload). Finish it there.'
}
catch {
    Log ('ERROR: {0}' -f $_.Exception.Message)
    exit 1
}
