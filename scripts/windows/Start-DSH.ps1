# Start-DSH.ps1 - portable DSH launcher (v2)
#
# v2 fixes the false "DSH failed to start" report:
#   * v1 read the URL from a pipe redirected by PowerShell's -RedirectStandardOutput.
#     That pipe buffers, so the URL only reached the file when the process exited,
#     the 20s poll timed out, and the launcher printed a failure while DSH was fine.
#   * v2 redirects inside cmd (> file) so node writes straight to disk, and it
#     treats "port answers" as the real readiness signal, not the log text.
#
# Exit codes: 0 started/reused, 1 failed to start.
# -NoBrowser: automation mode for Update.ps1 (no browser, no Read-Host wait).
param([switch]$NoBrowser)

$ErrorActionPreference = 'SilentlyContinue'
$root  = Split-Path -Parent $MyInvocation.MyCommand.Path
$logs  = Join-Path $root 'state\logs'
$log   = Join-Path $logs 'dsh-start.out'
$err   = Join-Path $logs 'dsh-start.err'
$urlFile = Join-Path $logs 'dsh-url.txt'
$pidFile = Join-Path $logs 'dsh.pid'
New-Item -ItemType Directory -Force -Path $logs | Out-Null

# --- port: read profiles\dsh.ini, fall back to 3080 ---
$port = 3080
$cfg = Join-Path $root 'profiles\dsh.ini'
if (Test-Path $cfg) {
    $m = Select-String -Path $cfg -Pattern '^\s*port\s*=\s*(\d+)' | Select-Object -Last 1
    if ($m) { $port = [int]$m.Matches[0].Groups[1].Value }
}
$base = "http://127.0.0.1:$port"

function Test-Up {
    # Raw TCP connect, not Invoke-WebRequest: DSH answers 401 and can keep the
    # connection open, which made Invoke-WebRequest sit on its timeout even
    # though the server was ready. A successful connect means it is listening.
    $c = New-Object Net.Sockets.TcpClient
    try {
        $ar = $c.BeginConnect('127.0.0.1', $port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne(400)) { return $false }
        $c.EndConnect($ar) | Out-Null
        return $true
    } catch {
        return $false
    } finally {
        $c.Close()
    }
}

function Get-UrlFromLog {
    if (-not (Test-Path $log)) { return $null }
    $m = Select-String -Path $log -Pattern 'dsh web:\s*(http\S+)' | Select-Object -Last 1
    if ($m) { return $m.Matches[0].Groups[1].Value }
    return $null
}

# --- already running: reuse it ---
if (Test-Up) {
    $u = $null
    if (Test-Path $urlFile) { $u = (Get-Content $urlFile -Raw).Trim() }
    if (-not $u) { $u = Get-UrlFromLog }
    Write-Host "DSH is already running at $base"
    if (-not $NoBrowser) { if ($u) { Write-Host "URL: $u"; Start-Process $u } else { Start-Process $base } }
    exit 0
}

# --- fresh start ---
Remove-Item $log, $err, $urlFile -ErrorAction SilentlyContinue

# Sessions written by a run without AX_WORKSPACE_KEY land in a path-named folder
# (e.g. --run-media-...--). On a keyed run the persistence layer then calls that
# file "corrupt" and the whole plugin chain behind workspace fails, so the Bot
# team never starts. Move such folders aside before booting.
$sessRoot = Join-Path $root 'state\dsh\sessions'
$keepDir = '--AX_WORKSPACE_KEY-ax--'
if (Test-Path $sessRoot) {
    $stray = Get-ChildItem $sessRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne $keepDir }
    if ($stray) {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $q = Join-Path $root "state\quarantine\$stamp"
        New-Item -ItemType Directory -Force -Path $q | Out-Null
        foreach ($d in $stray) {
            Move-Item $d.FullName (Join-Path $q $d.Name) -Force -ErrorAction SilentlyContinue
            Write-Host ("quarantined session folder: " + $d.Name)
        }
        Write-Host ("moved to " + $q)
    }
}

$work = Join-Path $root 'workspace'
New-Item -ItemType Directory -Force -Path $work | Out-Null

# --- make stored workspace paths valid on this OS ---
# The workspace registry keeps absolute paths, so a path written on Linux breaks
# session create/open on Windows (and the reverse). Rewrite before DSH reads it.
$norm = Join-Path $root 'bin\normalize-workspace.mjs'
$nodeNorm = Join-Path $root 'runtime\win-x64\node\node.exe'
if ((Test-Path $norm) -and (Test-Path $nodeNorm)) {
    & $nodeNorm $norm --home (Join-Path $root 'state\dsh') 2>&1 | ForEach-Object { Write-Host $_ }
}

# --- unlock the on-stick vault so the API key reaches DSH in this process env ---
# The key is never written in clear text; vault.json holds it encrypted and the
# passphrase is only kept in memory for the lifetime of this launcher.
$vaultFile = Join-Path $root 'state\keys\vault.json'
if (Test-Path $vaultFile) {
    $nodeExe = Join-Path $root 'runtime\win-x64\node\node.exe'
    $vaultJs = Join-Path $root 'bin\vault.mjs'
    if (-not $env:AX_VAULT_PASSPHRASE) {
        $sec = Read-Host -AsSecureString 'Vault passphrase'
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try { $env:AX_VAULT_PASSPHRASE = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    }
    $lines = & $nodeExe $vaultJs env 2>$null
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'vault unlock failed (wrong passphrase?) - starting without the API key.'
    } else {
        $names = @()
        foreach ($line in $lines) {
            if ($line -match '^([A-Za-z_][A-Za-z0-9_]*)=(.*)$') {
                [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process')
                $names += $Matches[1]
            }
        }
        Write-Host ('vault unlocked: ' + ($names -join ', '))
        # keep evidence: which names were injected, and when
        try {
            $injLog = Join-Path $root 'state\logs\key-inject.log'
            $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' injected=' + ($names -join ',')
            Add-Content -Path $injLog -Value $line -Encoding UTF8
        } catch { }
    }
}

# Redirect inside cmd: node then writes to a real file handle instead of a buffered pipe.
# A tiny wrapper .cmd avoids Start-Process argument-quoting problems with nested quotes.
$innerCmd = Join-Path $logs 'start-inner.cmd'
$innerBody = @(
    '@echo off',
    ('"' + (Join-Path $root 'bin\ax.cmd') + '" dsh > "' + $log + '" 2> "' + $err + '"')
) -join "`r`n"
Set-Content -Path $innerCmd -Value $innerBody -Encoding ASCII

$p = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', ('"' + $innerCmd + '"') -PassThru -WindowStyle Hidden -WorkingDirectory $work
if ($p) { $p.Id | Set-Content $pidFile }

Write-Host 'Starting DSH (first start 5-10s, later starts about 0.5s)...'

$url = $null
$up  = $false
$deadline = (Get-Date).AddSeconds(120)

while ((Get-Date) -lt $deadline) {
    $url = Get-UrlFromLog
    if ($url) { $up = $true; break }
    if (Test-Up) { $up = $true; break }
    if ($p -and $p.HasExited) {
        Start-Sleep -Milliseconds 800          # let the last writes land
        $url = Get-UrlFromLog
        if ($url) { $up = $true }
        break
    }
    Start-Sleep -Milliseconds 250
}

# server up but URL not captured yet: give the log a few more seconds
if ($up -and -not $url) {
    for ($i = 0; $i -lt 40 -and -not $url; $i++) {
        Start-Sleep -Milliseconds 250
        $url = Get-UrlFromLog
    }
}

# URL captured but the port may not be listening yet (the log line shows first):
# wait for the port before opening the browser so the page never flashes an error.
if ($url -and -not (Test-Up)) {
    for ($i = 0; $i -lt 240; $i++) {
        Start-Sleep -Milliseconds 250
        if (Test-Up) { break }
        if ($p -and $p.HasExited) { break }
    }
}

# a second instance (or a leftover one) holding the port is a different failure
# from "did not start"; name it so the user knows to run Stop-DSH.cmd.
$bootFail = $false
if (-not $up) {
    foreach ($f in @($err, $log)) {
        if (Test-Path $f) {
            if (Select-String -Path $f -Pattern 'EADDRINUSE|already in use|startup failed|self-check failed|\[FAIL\]' -Quiet) { $bootFail = $true }
        }
    }
    if ($bootFail -and (Test-Up)) { $up = $true; $url = Get-UrlFromLog }
}

if ($up) {
    if ($url) {
        $url | Set-Content $urlFile
        Write-Host "URL: $url"
        if (-not $NoBrowser) { Start-Process $url }
    } else {
        Write-Host "DSH is up at $base but the token URL was not captured."
        Write-Host "Open $base and paste the token from $log if it asks for one."
        if (-not $NoBrowser) { Start-Process $base }
    }
    exit 0
}

if ($bootFail) {
    Write-Host 'Port is already in use: another DSH (or a leftover one) is holding it.'
    Write-Host 'Run Stop-DSH.cmd first, then start again.'
    Write-Host "  details: $err"
    if (-not $NoBrowser) { Read-Host 'Press Enter to close' }
    exit 1
}

# --- real failure ---
Write-Host 'DSH did not start.'
Write-Host "  log: $log"
Write-Host "  err: $err"
if (Test-Path $log) {
    $tail = Get-Content $log -Tail 15
    if ($tail) { Write-Host '--- dsh-start.out (last 15 lines) ---'; $tail | ForEach-Object { Write-Host "  $_" } }
}
if (Test-Path $err) {
    $tail = Get-Content $err -Tail 15
    if ($tail) { Write-Host '--- dsh-start.err (last 15 lines) ---'; $tail | ForEach-Object { Write-Host "  $_" } }
}
if ($p -and -not $p.HasExited) {
    Write-Host "The process is still running (pid $($p.Id)); run Stop-DSH.cmd to stop it."
}
if (-not $NoBrowser) { Read-Host 'Press Enter to close' }
exit 1
