# Update.ps1 - portable DS Bot self-update tool
#
# Double-click Update.cmd. It checks npm registry for @deepseek-ai/dsh and
# ds-bot, updates only what changed, backs up before touching anything,
# re-applies the four exFAT/portable patches, starts DSH to assert HTTP 401,
# then stops it. Any failure after the backup triggers an automatic rollback.
#
# Exit codes: 0 up-to-date or updated; 1 failed and rolled back (or nothing
# changed); 2 rollback/stop failed (manual action needed); 3 preflight/offline.
# Nothing is written outside D: and no token/key is written to the log.
param(
    [string]$TestTargetVersion,
    [switch]$TestInjectFailure
)

$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$node = Join-Path $root 'runtime\win-x64\node\node.exe'
$npmCli = Join-Path $root 'linux-x64\node\lib\node_modules\npm\bin\npm-cli.js'
$dshRoot = Join-Path $root 'runtime\win-x64\dsh'
$linuxDshRoot = Join-Path $root 'linux-x64\dsh'
$profile = Join-Path $root 'state\dsh\profiles\web'
$nodePatches = Join-Path $root 'bin\patches.mjs'
$logs = Join-Path $root 'state\logs'
$backups = Join-Path $root 'state\backup'
$port = 3080
$base = "http://127.0.0.1:$port"

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$logPath = Join-Path $logs "update-$stamp.log"
New-Item -ItemType Directory -Force -Path $logs | Out-Null
New-Item -ItemType Directory -Force -Path $backups | Out-Null

$script:BackupDone = $false
$script:Validated = $false
$script:UpdateDsh = $false
$script:UpdateBot = $false
$script:BackupDir = $null

$cfg = Join-Path $root 'profiles\dsh.ini'
if (Test-Path $cfg) {
    $m = Select-String -Path $cfg -Pattern '^\s*port\s*=\s*(\d+)' | Select-Object -Last 1
    if ($m) { $port = [int]$m.Matches[0].Groups[1].Value; $base = "http://127.0.0.1:$port" }
}

function Hide-Token([string]$text) {
    if ($null -eq $text) { return '' }
    return ($text -replace '(?i)(token=)[^&\s]+', '$1***')
}

function Write-Log([string]$message, [string]$level = 'INFO') {
    $line = '[' + (Get-Date -Format 'HH:mm:ss') + '] [' + $level + '] ' + (Hide-Token $message)
    Add-Content -Path $logPath -Value $line -Encoding UTF8
    Write-Host $line
}

function Throw-Update([string]$message) {
    throw $message
}

function Test-DshPort {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $ar = $client.BeginConnect('127.0.0.1', $port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne(500)) { return $false }
        $client.EndConnect($ar) | Out-Null
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-HttpCode {
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path $curl)) { return '' }
    $code = & $curl -s -o NUL -w "%{http_code}" --max-time 4 $base 2>$null
    if ($null -eq $code) { return '' }
    return ($code | Out-String).Trim()
}

function Stop-Dsh {
    if (-not (Test-DshPort)) {
        Write-Log 'DSH 未在运行。'
        return
    }
    Write-Log '停止 DSH ...'
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Stop-DSH.ps1') -NoPrompt 2>&1 | Out-String
    Write-Log (Hide-Token $out) 'STOP'
    $deadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline) {
        if (-not (Test-DshPort)) { Write-Log 'DSH 已停止。'; return }
        Start-Sleep -Milliseconds 500
    }
    Throw-Update "无法停止 DSH（端口 $port 仍被占用），请先关闭 DSH 再试。"
}

function Invoke-AllPatches {
    Write-Log '重打 4 个补丁（Node 自包含）...'
    $out = & $node $nodePatches --all 2>&1 | Out-String
    $rc = $LASTEXITCODE
    Write-Log $out 'PATCH'
    if ($rc -ne 0) {
        Throw-Update "补丁失败或校验失败（exit $rc），将回滚"
    }
    $checks = @(
        @{ Path = (Join-Path $dshRoot 'node_modules\@deepseek-ai\dsh-attachment-local\lib\index.js'); Need = 'axLinkOrCopy' },
        @{ Path = (Join-Path $dshRoot 'node_modules\@deepseek-ai\dsh-session-persistence-jsonl\lib\index.js'); Need = 'axLinkOrCopy' },
        @{ Path = (Join-Path $dshRoot 'node_modules\@deepseek-ai\dsh-session-persistence-jsonl\lib\worker.cjs'); Need = 'axLinkOrCopy' },
        @{ Path = (Join-Path $dshRoot 'node_modules\@deepseek-ai\dsh-credentials-local\lib\index.js'); Need = 'axWriteDisabled' },
        @{ Path = (Join-Path $dshRoot 'node_modules\@deepseek-ai\dsh-workspace\lib\index.js'); Need = 'AX_WORKSPACE_KEY_PATCH_V1' },
        @{ Path = (Join-Path $dshRoot 'node_modules\@deepseek-ai\dsh-session-persistence-jsonl\lib\index.js'); Need = 'AX_WORKSPACE_KEY_PATCH_V1' },
        @{ Path = (Join-Path $profile 'node_modules\ds-bot\src\host\ledger.js'); Need = 'EISDIR' },
        @{ Path = (Join-Path $profile 'node_modules\ds-bot\src\host\home-lock.js'); Need = 'EISDIR' }
    )
    foreach ($c in $checks) {
        if (-not (Test-Path $c.Path)) { Throw-Update ("补丁校验缺少文件：" + $c.Path) }
        $text = [IO.File]::ReadAllText($c.Path)
        if (-not $text.Contains($c.Need)) { Throw-Update ("补丁未生效：" + $c.Path + " 缺少 " + $c.Need) }
    }
    Write-Log '4 个补丁全部校验通过。'
}

function Backup-Dir([string]$source, [string]$dest) {
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $out = & robocopy $source $dest /MIR /R:1 /W:1 /NFL /NDL /NJH /NJS /NP 2>&1 | Out-String
    $rc = $LASTEXITCODE
    Write-Log (Hide-Token $out) 'BACKUP'
    if ($rc -ge 8) { Throw-Update "备份失败（robocopy $rc）：$source" }
    Write-Log "已备份：$source -> $dest"
}

function Restore-Dir([string]$backup, [string]$target) {
    if (-not (Test-Path $backup)) { Throw-Update "备份不存在：$backup" }
    $out = & robocopy $backup $target /MIR /R:1 /W:1 /NFL /NDL /NJH /NJS /NP 2>&1 | Out-String
    $rc = $LASTEXITCODE
    Write-Log (Hide-Token $out) 'RESTORE'
    if ($rc -ge 8) { Throw-Update "恢复失败（robocopy $rc）：$backup -> $target" }
    Write-Log "已恢复：$backup -> $target"
}

function Install-Package([string]$package, [string]$version, [string]$target, [string]$manifest) {
    Write-Log "安装 $package@$version 到 $target ..."
    $env:Path = (Join-Path $root 'runtime\win-x64\node') + ';' + $env:Path
    $env:npm_config_cache = (Join-Path $root 'cache\npm')
    $env:npm_config_fund = 'false'
    $env:npm_config_audit = 'false'
    $env:NO_UPDATE_NOTIFIER = '1'
    Remove-Item Env:npm_config_tmp -ErrorAction SilentlyContinue

    $argv = @(
        $npmCli, 'install', ($package + '@' + $version),
        '--install-strategy=hoisted', '--no-audit', '--no-fund',
        '--save-exact', '--legacy-peer-deps',
        '--registry=https://registry.npmjs.org/'
    )
    Push-Location $target
    try { $out = & $node @argv 2>&1 | Out-String; $rc = $LASTEXITCODE }
    finally { Pop-Location }
    Write-Log (Hide-Token $out) 'NPM'
    if ($rc -ne 0) { Throw-Update "npm 安装失败（exit $rc）：$package@$version" }

    if (-not (Test-Path $manifest)) { Throw-Update "安装后缺少 package.json：$manifest" }
    $installed = (Get-Content $manifest -Raw | ConvertFrom-Json).version
    if ($installed -ne $version) {
        Throw-Update "安装后版本不符：$package 期望 $version，实际 $installed"
    }
    Write-Log "已安装 $package@$installed"
}

function Start-DshAndValidate {
    Stop-Dsh
    if (-not $env:AX_VAULT_PASSPHRASE) {
        # Validation only needs the web server; a dummy passphrase avoids an
        # interactive vault prompt and is used for this child process only.
        $env:AX_VAULT_PASSPHRASE = 'ax-update-validation-no-key'
    }
    Write-Log '启动 DSH 并等待 HTTP 401 ...'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Start-DSH.ps1') -NoBrowser 2>&1 | Out-String
    $rc = $LASTEXITCODE
    $sw.Stop()
    Write-Log (Hide-Token $out) 'START'
    if ($rc -ne 0) { Throw-Update "DSH 启动失败（Start-DSH exit $rc）" }

    $code = ''
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline) {
        $code = Get-HttpCode
        if ($code -eq '401') { break }
        Start-Sleep -Milliseconds 500
    }
    if ($code -ne '401') { Throw-Update "DSH 未返回 401（实际 '$code'）" }

    $errFile = Join-Path $logs 'dsh-start.err'
    $outFile = Join-Path $logs 'dsh-start.out'
    foreach ($f in @($errFile, $outFile)) {
        if (-not (Test-Path $f)) { continue }
        $text = Get-Content $f -Raw -ErrorAction SilentlyContinue
        if ($null -eq $text) { continue }
        if ($text -match 'did not activate|corrupt session log') {
            Write-Log (Hide-Token $text) 'START-ERR'
            Throw-Update "DSH 日志出现致命警告（did not activate / corrupt session log）"
        }
    }
    $script:Validated = $true
    Write-Log ("验证通过：HTTP 401，启动耗时 {0:N1}s" -f $sw.Elapsed.TotalSeconds)
}

function Rollback([string]$reason) {
    Write-Log "开始回滚：$reason" 'ERROR'
    $script:Validated = $false
    try {
        Stop-Dsh
        if ($script:UpdateBot) {
            Restore-Dir (Join-Path $script:BackupDir 'profiles-web') $profile
        }
        if ($script:UpdateDsh) {
            Restore-Dir (Join-Path $script:BackupDir 'dsh-runtime') $dshRoot
        }
        Invoke-AllPatches
        Start-DshAndValidate
        Stop-Dsh
        if (Test-DshPort) { Throw-Update '回滚后 DSH 仍在运行' }
        Write-Log "已回滚，原因：$reason" 'ERROR'
        Write-Host ''
        Write-Host "已回滚，原因：$reason"
        Write-Host "备份保留在：$script:BackupDir"
        exit 1
    } catch {
        Write-Log ("回滚失败：" + $_.Exception.Message) 'ERROR'
        Write-Host ''
        Write-Host ("回滚失败：" + $_.Exception.Message)
        Write-Host "请手动处理；备份在：$script:BackupDir"
        exit 2
    }
}

function Get-Version([string]$manifest) {
    try { return (Get-Content $manifest -Raw | ConvertFrom-Json).version } catch { return $null }
}

try {
    Write-Log "DS Bot 更新工具 $stamp"
    Write-Host ''
    Write-Host '===== DS Bot 便携盘更新 ====='

    foreach ($p in @($node, $npmCli, $dshRoot, $profile, $nodePatches)) {
        if (-not (Test-Path $p)) { Throw-Update "缺少必需路径：$p" }
    }
    if (-not (Test-Path $nodePatches)) { Throw-Update "缺少补丁脚本：$nodePatches" }


    Write-Log '检查 npm registry 版本 ...'
    $vcOut = & $node (Join-Path $root 'bin\version-check.mjs') --home (Join-Path $root 'state\dsh') 2>&1 | Out-String
    Write-Log (Hide-Token $vcOut) 'CHECK'
    if ($LASTEXITCODE -ne 0) { Throw-Update '版本检查失败（version-check exit non-zero）' }
    $report = $vcOut | ConvertFrom-Json
    if ($report.offline) { Throw-Update '无法访问 npm registry（离线），未做任何更改' }

    $dshInfo = $report.packages | Where-Object { $_.name -eq '@deepseek-ai/dsh' } | Select-Object -First 1
    $botInfo = $report.packages | Where-Object { $_.name -eq 'ds-bot' } | Select-Object -First 1
    if ($null -eq $dshInfo -or $null -eq $botInfo) { Throw-Update 'version-check 返回缺少包信息' }

    $dshLocal = $dshInfo.local
    $dshLatest = $dshInfo.latest
    $botLocal = $botInfo.local
    $botLatest = $botInfo.latest
    $script:UpdateDsh = ($dshInfo.status -eq 'update')
    $script:UpdateBot = ($botInfo.status -eq 'update')

    if ($TestTargetVersion) {
        if ($TestTargetVersion -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') {
            Throw-Update "TestTargetVersion 非法：$TestTargetVersion"
        }
        $botLatest = $TestTargetVersion
        $script:UpdateBot = ($botLocal -ne $TestTargetVersion)
        Write-Log "测试模式：强制 ds-bot 目标版本 $TestTargetVersion" 'WARN'
    }
    if ($TestInjectFailure) { Write-Log '测试模式：安装后会注入失败以验证回滚' 'WARN' }

    Write-Log ("本地 DSH $dshLocal / 最新 $dshLatest；本地 ds-bot $botLocal / 最新 $botLatest")

    if (-not $script:UpdateDsh -and -not $script:UpdateBot) {
        Write-Log '已是最新，无需更新。未启动服务。' 'DONE'
        Write-Host ''
        Write-Host '已是最新：DSH 与 ds-bot 都是最新版本。'
        Write-Host '未启动服务。'
        exit 0
    }

    $plan = @()
    if ($script:UpdateDsh) { $plan += "DSH $dshLocal -> $dshLatest" }
    if ($script:UpdateBot) { $plan += "ds-bot $botLocal -> $botLatest" }
    Write-Log ("计划更新：" + ($plan -join '；'))
    Write-Host ("将更新：" + ($plan -join '；'))

    Stop-Dsh

    $script:BackupDir = Join-Path $backups "update-$stamp"
    New-Item -ItemType Directory -Force -Path $script:BackupDir | Out-Null
    if ($script:UpdateDsh) {
        Backup-Dir $dshRoot (Join-Path $script:BackupDir 'dsh-runtime')
    }
    if ($script:UpdateBot) {
        Backup-Dir $profile (Join-Path $script:BackupDir 'profiles-web')
    }
    $script:BackupDone = $true
    @{
        timestamp = $stamp
        updateDsh = $script:UpdateDsh
        updateBot = $script:UpdateBot
        dshLocal = $dshLocal
        dshLatest = $dshLatest
        botLocal = $botLocal
        botLatest = $botLatest
        testTargetVersion = $TestTargetVersion
    } | ConvertTo-Json | Set-Content -Path (Join-Path $script:BackupDir 'manifest.json') -Encoding UTF8

    if ($script:UpdateDsh) {
        Install-Package '@deepseek-ai/dsh' $dshLatest $dshRoot (Join-Path $dshRoot 'node_modules\@deepseek-ai\dsh\package.json')
    }
    if ($script:UpdateBot) {
        Install-Package 'ds-bot' $botLatest $profile (Join-Path $profile 'node_modules\ds-bot\package.json')
    }

    Invoke-AllPatches

    if ($TestInjectFailure) {
        Throw-Update '测试注入的失败（TestInjectFailure），用于验证自动回滚'
    }

    Start-DshAndValidate
    Stop-Dsh
    if (Test-DshPort) { Throw-Update '更新后 DSH 仍在运行' }

    $finalDsh = Get-Version (Join-Path $dshRoot 'node_modules\@deepseek-ai\dsh\package.json')
    $finalBot = Get-Version (Join-Path $profile 'node_modules\ds-bot\package.json')
    Write-Log ("更新完成：DSH $dshLocal -> $finalDsh；ds-bot $botLocal -> $finalBot；验证 HTTP 401；服务已停止。") 'DONE'
    Write-Host ''
    Write-Host '===== 更新完成 ====='
    Write-Host "DSH:    $dshLocal -> $finalDsh"
    Write-Host "ds-bot: $botLocal -> $finalBot"
    Write-Host '验证：HTTP 401，服务已停止。'
    Write-Host "日志：$logPath"
    Write-Host "备份：$script:BackupDir"
    exit 0
} catch {
    $msg = $_.Exception.Message
    Write-Log "更新失败：$msg" 'ERROR'
    if ($script:Validated) {
        Write-Host ("更新已完成，但收尾失败：" + $msg)
        Write-Host "请手动运行 Stop-DSH.cmd。日志：$logPath"
        exit 2
    }
    if ($script:BackupDone) {
        Rollback $msg
    } else {
        Write-Host ''
        Write-Host ("未做任何更改：" + $msg)
        Write-Host "日志：$logPath"
        exit 3
    }
}
