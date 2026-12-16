param(
    [int]$SyncSeconds = 180,
    [string]$BackupRoot = 'D:\FusionBackup\auto',
    [int]$KeepBackups = 2,
    [switch]$SkipClose
)

# Fusion Close: opens internet, waits until Fusion looks fully synced,
# saves a backup copy of the local design cache, then closes Fusion.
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
    $more = "-SyncSeconds $SyncSeconds -BackupRoot `"$BackupRoot`" -KeepBackups $KeepBackups"
    if ($SkipClose) { $more = "$more -SkipClose" }
    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" $more"
    exit
}

# New text in the newest Fusion log. Keeps the read position per file.
$script:logPos = @{}
function Read-NewFusionLog([string]$logDirPath) {
    $logFile = Get-ChildItem $logDirPath -Filter 'AppLogFile*.log' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $logFile) { return '' }
    $key = $logFile.FullName
    $start = 0
    if ($script:logPos.ContainsKey($key)) { $start = $script:logPos[$key] }
    try {
        $fs = [System.IO.File]::Open($key, 'Open', 'Read', 'ReadWrite')
    } catch { return '' }
    try {
        if ($fs.Length -lt $start) { $start = 0 }
        $len = $fs.Length - $start
        if ($len -le 0) { return '' }
        [void]$fs.Seek($start, 'Begin')
        $buf = New-Object byte[] ([int][Math]::Min($len, 1048576))
        $n = $fs.Read($buf, 0, $buf.Length)
        $script:logPos[$key] = $start + $n
        return [System.Text.Encoding]::UTF8.GetString($buf, 0, $n)
    }
    finally { $fs.Dispose() }
}

# Online state from the newest log: 2 means online.
function Get-OnlineState([string]$logDirPath) {
    $logFile = Get-ChildItem $logDirPath -Filter 'AppLogFile*.log' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $logFile) { return 0 }
    try {
        $fs = [System.IO.File]::Open($logFile.FullName, 'Open', 'Read', 'ReadWrite')
        try {
            $take = [int][Math]::Min($fs.Length, 262144)
            [void]$fs.Seek($fs.Length - $take, 'Begin')
            $buf = New-Object byte[] $take
            [void]$fs.Read($buf, 0, $take)
            $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $take)
        }
        finally { $fs.Dispose() }
    } catch { return 0 }
    $all = [regex]::Matches($text, 'onlineState: (\d)')
    if ($all.Count -eq 0) { return 0 }
    return [int]$all[$all.Count - 1].Groups[1].Value
}

function Test-QueueEmpty([string]$path) {
    if (-not (Test-Path $path)) { return $true }
    try {
        $xml = Get-Content -LiteralPath $path -Encoding Unicode -Raw
        if (-not $xml) { return $true }
        $inner = $xml -replace '(?s)^.*?<AutoSavedFileList>', '' -replace '(?s)</AutoSavedFileList>.*$', ''
        return [string]::IsNullOrWhiteSpace($inner)
    } catch { return $true }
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

    # 2. Find the Fusion profile folder: the one with the newest log.
    $profRoot = Join-Path $env:LOCALAPPDATA 'Autodesk\Autodesk Fusion 360'
    $profiles = @()
    foreach ($dir in (Get-ChildItem $profRoot -Directory -ErrorAction SilentlyContinue)) {
        $logs = Join-Path $dir.FullName 'logs'
        if (Test-Path (Join-Path $dir.FullName 'W.login\F')) {
            $newest = Get-ChildItem $logs -Filter 'AppLogFile*.log' -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($newest) {
                $profiles += [pscustomobject]@{ Dir = $dir.FullName; LogTime = $newest.LastWriteTime }
            }
        }
    }
    $prof = $profiles | Sort-Object LogTime -Descending | Select-Object -First 1
    if (-not $prof) {
        Log 'Fusion profile folder with logs not found. Sync is not checked.'
    }
    $fDir = if ($prof) { Join-Path $prof.Dir 'W.login\F' } else { $null }
    $logDirPath = if ($prof) { Join-Path $prof.Dir 'logs' } else { $null }
    $queueFile = if ($prof) { Join-Path $prof.Dir 'W.login\UploadQueuedFileList.xml' } else { $null }

    # 3. Wait for the upload. There is no direct "sync finished" signal, so we look at
    #    indirect signs: Fusion is online, no upload activity in its log for a while,
    #    the upload queue file is empty, and the newest cached design file is quiet.
    $onlineState = if ($prof) { Get-OnlineState $logDirPath } else { 0 }
    $online = ($onlineState -eq 2)
    $quietFrom = Get-Date
    $deadline = (Get-Date).AddSeconds($SyncSeconds)
    Log ('Waiting up to {0} s for Fusion to finish the upload. Online now: {1}.' -f $SyncSeconds, $online)

    while ((Get-Date) -lt $deadline) {
        if ($prof) {
            $new = Read-NewFusionLog $logDirPath
            if ($new) {
                $states = [regex]::Matches($new, 'onlineState: (\d)')
                if ($states.Count -gt 0) {
                    $wasOnline = $online
                    $online = ([int]$states[$states.Count - 1].Groups[1].Value -eq 2)
                    if ($online -and -not $wasOnline) { Log 'Fusion is online.' }
                    if (-not $online -and $wasOnline) { Log 'Fusion is offline again.' }
                }
                if ($new -match 'Health Status changed .* to operational' -and -not $online) {
                    $online = $true
                    Log 'Fusion is online.'
                }
                if ($new -match 'Add item into PIM upload queue|WipContentAvailable|Removing (PIM )?upload queue') {
                    $quietFrom = Get-Date
                }
            }
            $newest = Get-ChildItem $fDir -Filter '*.f3d' -Recurse -File -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($newest -and $newest.LastWriteTime -gt $quietFrom) { $quietFrom = $newest.LastWriteTime }
            $quiet = ((Get-Date) - $quietFrom).TotalSeconds
            if ($online -and $quiet -ge 12 -and (Test-QueueEmpty $queueFile)) {
                Log ('Sync looks finished: online, no upload activity for {0:N0} s, upload queue is empty.' -f $quiet)
                break
            }
        }
        Start-Sleep -Seconds 2
    }
    if ((Get-Date) -ge $deadline) {
        Log ('Sync is not confirmed within {0} s (online: {1}, upload queue empty: {2}). The backup and the close go on.' -f $SyncSeconds, $online, $(if ($queueFile) { Test-QueueEmpty $queueFile } else { 'n/a' }))
    }

    # 4. Backup of the local design cache. Unchanged files are hard links to the
    #    previous backup, so only new data takes disk space.
    if ($fDir -and (Test-Path $fDir)) {
        $backupsRoot = $BackupRoot
        $qualifier = Split-Path -Qualifier $BackupRoot -ErrorAction SilentlyContinue
        if (-not $qualifier -or -not (Test-Path ($qualifier + '\'))) {
            $backupsRoot = Join-Path $env:USERPROFILE 'FusionBackup\auto'
            Log ('Backup drive is not ready. Using {0}' -f $backupsRoot)
        }
        try {
            if (-not (Test-Path $backupsRoot)) { New-Item -ItemType Directory -Path $backupsRoot -Force | Out-Null }
            $prev = Get-ChildItem $backupsRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1
            $dst = Join-Path $backupsRoot (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss')
            New-Item -ItemType Directory -Path $dst -Force | Out-Null

            $files = @()
            $files += Get-ChildItem $fDir -Filter '*.f3d' -File -ErrorAction SilentlyContinue
            $xref = Join-Path $fDir '_XRef_'
            if (Test-Path $xref) {
                $files += Get-ChildItem $xref -Filter '*.f3d' -File -Recurse -ErrorAction SilentlyContinue
            }

            $copied = 0; $linked = 0; $failed = 0; $newBytes = 0
            foreach ($f in $files) {
                $rel = $f.FullName.Substring($fDir.Length).TrimStart('\')
                $to = Join-Path $dst $rel
                $toDir = Split-Path -Parent $to
                if (-not (Test-Path $toDir)) { New-Item -ItemType Directory -Path $toDir -Force | Out-Null }
                $p = if ($prev) { Join-Path $prev.FullName $rel } else { $null }
                $same = $false
                if ($p -and (Test-Path -LiteralPath $p)) {
                    $pi = Get-Item -LiteralPath $p
                    if ($pi.Length -eq $f.Length -and $pi.LastWriteTimeUtc -eq $f.LastWriteTimeUtc) { $same = $true }
                }
                try {
                    if ($same) {
                        New-Item -ItemType HardLink -Path $to -Target $p -ErrorAction Stop | Out-Null
                        $linked++
                    } else {
                        Copy-Item -LiteralPath $f.FullName -Destination $to -Force -ErrorAction Stop
                        $copied++; $newBytes += $f.Length
                    }
                } catch {
                    Copy-Item -LiteralPath $f.FullName -Destination $to -Force -ErrorAction SilentlyContinue
                    if (Test-Path -LiteralPath $to) { $copied++; $newBytes += $f.Length }
                    else { $failed++; Log ('Backup failed for: {0}' -f $rel) }
                }
            }
            Log ('Backup done: {0} files ({1} copied, {2} linked, {3} failed), {4:N1} MB new. Folder: {5}' -f ($copied + $linked + $failed), $copied, $linked, $failed, ($newBytes / 1MB), $dst)

            # Keep only the newest backups. Hard links keep the shared files in the
            # newer folders, so old folders can be removed safely.
            $all = @(Get-ChildItem $backupsRoot -Directory | Sort-Object Name -Descending)
            if ($KeepBackups -ge 1 -and $all.Count -gt $KeepBackups) {
                foreach ($oldDir in ($all | Select-Object -Skip $KeepBackups)) {
                    if ($oldDir.FullName -eq $dst) { continue }
                    try {
                        Remove-Item -LiteralPath $oldDir.FullName -Recurse -Force -ErrorAction Stop
                        Log ('Old backup removed: {0}' -f $oldDir.FullName)
                    } catch {
                        Log ('Old backup not removed: {0} ({1})' -f $oldDir.FullName, $_.Exception.Message)
                    }
                }
            }
        } catch {
            Log ('Backup ERROR: {0}' -f $_.Exception.Message)
        }
    } else {
        Log 'Backup skipped: local design cache not found.'
    }

    if ($SkipClose) {
        Log 'Fusion is left open (SkipClose).'
        exit 0
    }

    # 5. Ask Fusion to close itself.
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
