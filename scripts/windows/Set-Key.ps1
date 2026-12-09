# Set-Key.ps1 - store one API key in the on-stick vault (encrypted, shared by Windows and Linux)
#
# The vault is a plain NAME -> VALUE store, so any provider key can live there:
#   DEEPSEEK_API_KEY, OPENAI_API_KEY, OPENROUTER_API_KEY, MOONSHOT_API_KEY,
#   ZAI_API_KEY, NVIDIA_API_KEY, TOGETHER_API_KEY, ... (whatever DSH reads)
# Start-DSH.ps1 injects every stored name into the DSH process environment,
# Linux-Start.sh does the same through `vault shell`.
#
# Usage:
#   Set-Key.cmd                 ask for the name, default DEEPSEEK_API_KEY
#   Set-Key.cmd OPENAI_API_KEY  store that name directly

param([string]$KeyName = '')

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$node = Join-Path $root 'runtime\win-x64\node\node.exe'
$vault = Join-Path $root 'bin\vault.mjs'
$keyDir = Join-Path $root 'state\keys'
$vaultFile = Join-Path $keyDir 'vault.json'

if (-not (Test-Path $node)) { Write-Host "missing runtime: $node"; Read-Host 'Enter to close'; exit 1 }
if (-not (Test-Path $vault)) { Write-Host "missing: $vault"; Read-Host 'Enter to close'; exit 1 }
New-Item -ItemType Directory -Force -Path $keyDir | Out-Null

function Read-Secret([string]$prompt) {
    $sec = Read-Host -AsSecureString $prompt
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

Write-Host '=== Store an API key in the on-stick vault ==='
Write-Host 'The vault holds any number of keys; each is stored under a NAME.'
Write-Host 'DSH reads names such as DEEPSEEK_API_KEY, OPENAI_API_KEY, OPENROUTER_API_KEY,'
Write-Host 'MOONSHOT_API_KEY, ZAI_API_KEY, NVIDIA_API_KEY, TOGETHER_API_KEY.'
Write-Host ''

if ([string]::IsNullOrWhiteSpace($KeyName)) {
    $KeyName = Read-Host 'Key name (Enter = DEEPSEEK_API_KEY)'
    if ([string]::IsNullOrWhiteSpace($KeyName)) { $KeyName = 'DEEPSEEK_API_KEY' }
}
$KeyName = $KeyName.Trim().ToUpperInvariant()
if ($KeyName -notmatch '^[A-Z_][A-Z0-9_]*$') {
    Write-Host ("invalid name: " + $KeyName + " (letters, digits, underscore; must not start with a digit)")
    Read-Host 'Press Enter to close'; exit 1
}

if (Test-Path $vaultFile) {
    Write-Host ''
    Write-Host ('A vault already exists; enter its passphrase to add/replace ' + $KeyName + '.')
} else {
    Write-Host ''
    Write-Host 'No vault yet: choose a passphrase (4+ words recommended). You type it once'
    Write-Host 'at each start on Windows and on Linux, so pick something you remember.'
}
Write-Host ''

$pass1 = Read-Secret 'Vault passphrase'
if ([string]::IsNullOrWhiteSpace($pass1)) { Write-Host 'empty passphrase, aborted'; Read-Host 'Enter to close'; exit 1 }

if (-not (Test-Path $vaultFile)) {
    $pass2 = Read-Secret 'Passphrase again'
    if ($pass1 -ne $pass2) { Write-Host 'passphrases differ, aborted'; Read-Host 'Enter to close'; exit 1 }
}

$apiKey = Read-Secret ('Value for ' + $KeyName + ' (masked)')
if ([string]::IsNullOrWhiteSpace($apiKey)) { Write-Host 'empty value, aborted'; Read-Host 'Enter to close'; exit 1 }

$env:AX_VAULT_PASSPHRASE = $pass1
$env:AX_VAULT_VALUE = $apiKey
try {
    Write-Host ''
    Write-Host 'encrypting (scrypt N=2^17, a few seconds)...'
    & $node $vault set $KeyName
    if ($LASTEXITCODE -ne 0) { throw "vault set failed (exit $LASTEXITCODE) - wrong passphrase?" }

    Write-Host ''
    Write-Host 'stored. names currently in the vault (values are never printed):'
    & $node $vault list
    Write-Host ''
    Write-Host 'Done. Start-DSH.cmd / Linux-Start.sh will ask for the passphrase once and'
    Write-Host 'inject every stored name into the DSH environment.'
} catch {
    Write-Host ''
    Write-Host ("ERROR: " + $_.Exception.Message)
} finally {
    Remove-Item Env:AX_VAULT_PASSPHRASE -ErrorAction SilentlyContinue
    Remove-Item Env:AX_VAULT_VALUE -ErrorAction SilentlyContinue
    $pass1 = $null; $apiKey = $null
}

Write-Host ''
Read-Host 'Press Enter to close'
