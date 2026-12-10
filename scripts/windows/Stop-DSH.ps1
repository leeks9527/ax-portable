# Stop-DSH.ps1 - stop the portable DSH started by Start-DSH.ps1 (v2)
#
# v2 adds two fallbacks so a stale or missing pid file cannot leave DSH running:
#   * if the pid file is gone or stale, find the listener on the profile port
#   * if that also fails, kill node processes running from this drive's runtime only
# It never touches node processes outside this drive's runtime directory.
# -NoPrompt: automation mode for Update.ps1 (do not wait for Enter).
param([switch]$NoPrompt)

$ErrorActionPreference = 'SilentlyContinue'
$root  = Split-Path -Parent $MyInvocation.MyCommand.Path
$logs  = Join-Path $root 'state\logs'
$pidFile = Join-Path $logs 'dsh.pid'
$urlFile = Join-Path $logs 'dsh-url.txt'

# --- port from profiles\dsh.ini ---
$port = 3080
$cfg = Join-Path $root 'profiles\dsh.ini'
if (Test-Path $cfg) {
    $m = Select-String -Path $cfg -Pattern '^\s*port\s*=\s*(\d+)' | Select-Object -Last 1
    if ($m) { $port = [int]$m.Matches[0].Groups[1].Value }
}

function Test-Up {
    # TCP connect only: a listening DSH answers on the port; HTTP probing can
    # hang on its 401 response and make a stopped server look alive.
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

$stopped = $false

# 1) pid from the launcher
if (Test-Path $pidFile) {
    $dshPid = (Get-Content $pidFile -Raw).Trim()
    if ($dshPid -match '^\d+$') {
        taskkill /PID $dshPid /T /F 2>&1 | Out-Null
        $stopped = $true
    }
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
}

Start-Sleep -Milliseconds 800

# 2) something still answers on the port: kill whoever owns it
if (Test-Up) {
    $owner = $null
    $conn = Get-NetTCPConnection -LocalPort $port -State Listen | Select-Object -First 1
    if ($conn) { $owner = $conn.OwningProcess }
    if ($owner) {
        taskkill /PID $owner /T /F 2>&1 | Out-Null
        Write-Host "Stopped process listening on port $port (pid $owner)."
        $stopped = $true
    }
}

Start-Sleep -Milliseconds 500

# 3) last resort: node processes whose image lives under this drive's runtime
$runtime = (Join-Path $root 'runtime').ToLower()
Get-Process node -ErrorAction SilentlyContinue | ForEach-Object {
    $path = $_.Path
    if ($path -and $path.ToLower().StartsWith($runtime)) {
        taskkill /PID $_.Id /T /F 2>&1 | Out-Null
        Write-Host "Stopped $path (pid $($_.Id))."
        $stopped = $true
    }
}

Remove-Item $urlFile -Force -ErrorAction SilentlyContinue

if (Test-Up) {
    Write-Host "DSH is still answering on port $port. Close it from Task Manager or reboot."
    if (-not $NoPrompt) { Read-Host 'Press Enter to close' }
    exit 1
}

if ($stopped) { Write-Host 'DSH stopped.' } else { Write-Host 'DSH was not running.' }
exit 0
