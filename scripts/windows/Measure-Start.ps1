# Measure-Start.ps1 - time a cold start of the portable DSH
# Writes a short report to state\logs\startup-timing.txt and prints it.

$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$logs = Join-Path $root 'state\logs'
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$report = Join-Path $logs 'startup-timing.txt'

$port = 3080
$cfg = Join-Path $root 'profiles\dsh.ini'
if (Test-Path $cfg) {
    $m = Select-String -Path $cfg -Pattern '^\s*port\s*=\s*(\d+)' | Select-Object -Last 1
    if ($m) { $port = [int]$m.Matches[0].Groups[1].Value }
}

function Test-Port([int]$p, [int]$ms = 120) {
    $c = New-Object Net.Sockets.TcpClient
    try {
        $ar = $c.BeginConnect('127.0.0.1', $p, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($ms)) { return $false }
        $c.EndConnect($ar) | Out-Null
        return $true
    } catch { return $false } finally { $c.Close() }
}

$lines = New-Object System.Collections.Generic.List[string]
function Add-Line($s) { $lines.Add($s); Write-Host $s }

Add-Line ('ax startup timing  ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Add-Line ('drive: ' + $root)

$sw = [Diagnostics.Stopwatch]::StartNew()
$rt = Get-ChildItem (Join-Path $root 'runtime\win-x64') -Recurse -File
$sw.Stop()
$mb = ($rt | Measure-Object Length -Sum).Sum / 1MB
Add-Line ('runtime: {0:N1} MB / {1} files; enumerate only: {2:N2}s' -f $mb, $rt.Count, $sw.Elapsed.TotalSeconds)
$rt = $null

$wasUp = Test-Port $port 200
if ($wasUp) {
    Add-Line 'DSH is running; stopping it first for a true cold start...'
    & (Join-Path $root 'Stop-DSH.ps1') | Out-Null
    Start-Sleep -Seconds 2
    if (Test-Port $port 200) {
        Add-Line ('port {0} is still taken (maybe an elevated old instance). End it or reboot, then re-run.' -f $port)
        $lines | Set-Content $report -Encoding UTF8
        Read-Host 'Press Enter to close'
        exit 1
    }
}

$inner = Join-Path $logs 'measure-inner.cmd'
Remove-Item (Join-Path $logs 'dsh-start.out'), (Join-Path $logs 'dsh-start.err') -Force -ErrorAction SilentlyContinue
$body = '@echo off' + "`r`n" + ('"' + (Join-Path $root 'bin\ax.cmd') + '" dsh > "' + (Join-Path $logs 'dsh-start.out') + '" 2> "' + (Join-Path $logs 'dsh-start.err') + '"') + "`r`n"
Set-Content -Path $inner -Value $body -Encoding ASCII

$t0 = [Diagnostics.Stopwatch]::StartNew()
$p = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', ('"' + $inner + '"') -PassThru -WindowStyle Hidden -WorkingDirectory (Join-Path $root 'workspace')

$portAt = -1
$httpAt = -1
$axAt = -1
$urlAt = -1
$bannerAt = -1
$warnAt = -1
$outFile = Join-Path $logs 'dsh-start.out'
while ($t0.Elapsed.TotalSeconds -lt 180) {
    if (Test-Path $outFile) {
        $txt = $null
        try { $txt = Get-Content $outFile -Raw -ErrorAction Stop } catch { $txt = $null }
        if ($txt) {
            if ($warnAt -lt 0 -and $txt.Contains('[WARN] root is on exFAT')) { $warnAt = $t0.Elapsed.TotalSeconds }
            if ($bannerAt -lt 0 -and $txt.Contains('ax 0.1.0')) { $bannerAt = $t0.Elapsed.TotalSeconds }
            if ($axAt -lt 0 -and $txt.Contains('start: DeepSeek Harness')) { $axAt = $t0.Elapsed.TotalSeconds }
            if ($urlAt -lt 0 -and $txt.Contains('dsh web:')) { $urlAt = $t0.Elapsed.TotalSeconds }
        }
    }
    if ($portAt -lt 0 -and (Test-Port $port 120)) { $portAt = $t0.Elapsed.TotalSeconds }
    if ($portAt -ge 0) {
        $code = & curl.exe -s -m 2 -o NUL -w '%{http_code}' ('http://127.0.0.1:' + $port + '/') 2>$null
        if ($code -eq '401' -or $code -eq '403' -or $code -eq '200') { $httpAt = $t0.Elapsed.TotalSeconds; break }
    }
    if ($p -and $p.HasExited -and $portAt -lt 0) { break }
    Start-Sleep -Milliseconds 100
}

if ($warnAt -ge 0) { Add-Line ('ax first output     : {0:N2}s' -f $warnAt) } else { Add-Line 'ax first output     : n/a' }
if ($bannerAt -ge 0) { Add-Line ('ax banner (checks)  : {0:N2}s' -f $bannerAt) } else { Add-Line 'ax banner (checks)  : n/a' }
if ($axAt -ge 0) { Add-Line ('ax about to launch  : {0:N2}s' -f $axAt) } else { Add-Line 'ax about to launch  : n/a' }
if ($urlAt -ge 0) { Add-Line ('node printed url    : {0:N2}s' -f $urlAt) } else { Add-Line 'node printed url    : n/a' }

if ($portAt -ge 0) { Add-Line ('port ready   : {0:N2}s' -f $portAt) } else { Add-Line 'port ready   : NOT within 180s' }
if ($httpAt -ge 0) { Add-Line ('http answers : {0:N2}s' -f $httpAt) } else { Add-Line 'http answers : none' }

if ($httpAt -ge 0) {
    $u = $null
    $outFile = Join-Path $logs 'dsh-start.out'
    if (Test-Path $outFile) {
        $m = Select-String -Path $outFile -Pattern 'dsh web:\s*(http\S+)' | Select-Object -Last 1
        if ($m) { $u = $m.Matches[0].Groups[1].Value }
    }
    if ($u) {
        $cj = Join-Path $env:TEMP 'measure-cj.txt'
        $html = & curl.exe -s -L -c $cj -b $cj -m 10 -o NUL -w '%{time_total}' $u 2>$null
        Add-Line ('index page   : {0}s' -f $html)
        $asset = & curl.exe -s -b $cj -m 10 -o NUL -w '%{time_total}' ('http://127.0.0.1:' + $port + '/assets/index-Ciz7DZxv.js') 2>$null
        Add-Line ('main js      : {0}s' -f $asset)
        Add-Line ('open url     : ' + $u)
    }
}

Add-Line ('total        : {0:N2}s' -f $t0.Elapsed.TotalSeconds)
Add-Line ''
Add-Line 'DSH is still running; run Stop-DSH.cmd when done.'

$lines | Set-Content $report -Encoding UTF8
Write-Host ''
Write-Host ('report saved: ' + $report)
Read-Host 'Press Enter to close'
