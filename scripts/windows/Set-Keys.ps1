# Set-Keys.ps1 - add several provider keys in one go (one passphrase prompt)
#
# Why a name is required: DSH picks a key up by its environment variable name
# (DEEPSEEK_API_KEY, OPENAI_API_KEY, ...), never by guessing from the value.
# So every stored entry is "NAME = value".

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

# Common names offered as a menu; any other name can be typed at the prompt.
$known = @(
    'DEEPSEEK_API_KEY',
    'OPENAI_API_KEY',
    'ANTHROPIC_API_KEY',
    'GEMINI_API_KEY',
    'OPENROUTER_API_KEY',
    'MOONSHOT_API_KEY',
    'KIMI_API_KEY',
    'ZAI_API_KEY',
    'ZAI_CODING_CN_API_KEY',
    'MINIMAX_API_KEY',
    'MINIMAX_CN_API_KEY',
    'QWEN_TOKEN_PLAN_API_KEY',
    'QWEN_TOKEN_PLAN_CN_API_KEY',
    'XIAOMI_API_KEY',
    'GROQ_API_KEY',
    'MISTRAL_API_KEY',
    'XAI_API_KEY',
    'CEREBRAS_API_KEY',
    'FIREWORKS_API_KEY',
    'TOGETHER_API_KEY',
    'NVIDIA_API_KEY',
    'BASETEN_API_KEY',
    'HF_TOKEN',
    'AZURE_OPENAI_API_KEY',
    'GOOGLE_CLOUD_API_KEY',
    'CLOUDFLARE_API_KEY',
    'AI_GATEWAY_API_KEY',
    'META_API_KEY',
    'ANT_LING_API_KEY',
    'OPENCODE_API_KEY',
    'TYPESAFE_API_KEY',
    'RADIUS_API_KEY'
)

Write-Host '=== Add one or more API keys to the on-stick vault ==='
Write-Host 'You type the passphrase once; then add as many keys as you like.'
Write-Host ''

if (Test-Path $vaultFile) {
    Write-Host 'An encrypted vault already exists on this drive.'
} else {
    Write-Host 'No vault yet: choose a passphrase (4+ words), you will retype it at each start.'
}
$pass1 = Read-Secret 'Vault passphrase'
if ([string]::IsNullOrWhiteSpace($pass1)) { Write-Host 'empty passphrase, aborted'; Read-Host 'Enter to close'; exit 1 }
if (-not (Test-Path $vaultFile)) {
    $pass2 = Read-Secret 'Passphrase again'
    if ($pass1 -ne $pass2) { Write-Host 'passphrases differ, aborted'; Read-Host 'Enter to close'; exit 1 }
}
$env:AX_VAULT_PASSPHRASE = $pass1

# verify the passphrase early, so a typo does not fail on the last key
$probe = & $node $vault list 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host 'cannot open the vault (wrong passphrase?)'; Read-Host 'Enter to close'; exit 1
}

$added = @()
while ($true) {
    Write-Host ''
    Write-Host 'Which provider key do you want to add?'
    for ($i = 0; $i -lt $known.Count; $i++) { Write-Host ("  {0,2}) {1}" -f ($i + 1), $known[$i]) }
    Write-Host '   c) type another name'
    Write-Host '   q) finish'
    $pick = (Read-Host 'Choose').Trim().ToLowerInvariant()
    if ($pick -eq '' -or $pick -eq 'q') { break }

    $name = ''
    if ($pick -eq 'c') {
        $name = (Read-Host 'Variable name (e.g. MYPROVIDER_API_KEY)').Trim().ToUpperInvariant()
    } elseif ($pick -match '^\d+$') {
        $n = [int]$pick
        if ($n -ge 1 -and $n -le $known.Count) { $name = $known[$n - 1] }
    } elseif ($pick -match '^[a-z_][a-z0-9_]*$') {
        $name = $pick.ToUpperInvariant()
    }

    if ($name -eq '') { Write-Host 'not a valid choice, try again'; continue }
    if ($name -notmatch '^[A-Z_][A-Z0-9_]*$') { Write-Host ("invalid name: " + $name); continue }

    $value = Read-Secret ('Value for ' + $name + ' (masked, Enter to skip)')
    if ([string]::IsNullOrWhiteSpace($value)) { Write-Host 'skipped'; continue }

    $env:AX_VAULT_VALUE = $value
    & $node $vault set $name
    if ($LASTEXITCODE -ne 0) {
        Write-Host ('storing ' + $name + ' failed')
    } else {
        $added += $name
    }
    Remove-Item Env:AX_VAULT_VALUE -ErrorAction SilentlyContinue
    $value = $null

    $more = (Read-Host 'Add another? (Y/n, Enter = yes)').Trim().ToLowerInvariant()
    if ($more -eq 'n') { break }
}

Write-Host ''
if ($added.Count -gt 0) { Write-Host ('stored: ' + ($added -join ', ')) } else { Write-Host 'nothing stored' }
Write-Host 'names now in the vault (values are never shown):'
& $node $vault list

Remove-Item Env:AX_VAULT_PASSPHRASE -ErrorAction SilentlyContinue
$pass1 = $null
Write-Host ''
Write-Host 'Start-DSH.cmd / Linux-Start.sh inject every stored name at start; only the'
Write-Host 'passphrase is asked each time.'
Write-Host ''
Read-Host 'Press Enter to close'
