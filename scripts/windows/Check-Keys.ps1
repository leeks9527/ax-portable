# Check-Keys.ps1 - show what the vault holds and whether the key names look right
# Prints NAMES only (never values), so it is safe to paste the output anywhere.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$node = Join-Path $root 'runtime\win-x64\node\node.exe'
$vault = Join-Path $root 'bin\vault.mjs'
$vaultFile = Join-Path $root 'state\keys\vault.json'

function Read-Secret([string]$prompt) {
    $sec = Read-Host -AsSecureString $prompt
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

Write-Host '=== Key check (names only, values never shown) ==='
if (-not (Test-Path $vaultFile)) {
    Write-Host 'NO vault on this drive: state\keys\vault.json is missing.'
    Write-Host 'Run Set-Keys.cmd first.'
    Read-Host 'Press Enter to close'; exit 1
}
$p = Get-Item $vaultFile
Write-Host ('vault file: ' + $p.FullName)
Write-Host ('size: ' + $p.Length + ' bytes, changed ' + $p.LastWriteTime)
Write-Host ''

$pass = Read-Secret 'Vault passphrase'
$env:AX_VAULT_PASSPHRASE = $pass
try {
    Write-Host '--- names in the vault ---'
    $names = & $node $vault list 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'cannot open the vault (wrong passphrase?)' }
    $names | ForEach-Object { Write-Host ('  ' + $_) }

    Write-Host ''
    Write-Host '--- what the launcher would inject ---'
    $envLines = & $node $vault env 2>&1
    $injected = @()
    foreach ($line in $envLines) {
        if ($line -match '^([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { $injected += $Matches[1] }
    }
    $injected | ForEach-Object { Write-Host ('  ' + $_) }

    Write-Host ''
    Write-Host '--- verdict ---'
    foreach ($want in @('DEEPSEEK_API_KEY','MOONSHOT_API_KEY','OPENAI_API_KEY','OPENROUTER_API_KEY','LONGCAT_API_KEY')) {
        if ($injected -contains $want) { Write-Host ('  OK      ' + $want) }
        else { Write-Host ('  missing ' + $want) }
    }
    if ($injected.Count -eq 0) { Write-Host '  the vault is EMPTY: nothing will be injected' }
} catch {
    Write-Host ('ERROR: ' + $_.Exception.Message)
} finally {
    Remove-Item Env:AX_VAULT_PASSPHRASE -ErrorAction SilentlyContinue
    $pass = $null
}

Write-Host ''
Write-Host 'If a name shows OK but DSH still asks for the key, the provider entry in'
Write-Host 'Settings -> Models was saved with a key typed into the box. Delete that'
Write-Host 'provider and add it again, leaving the key box empty.'
Write-Host ''
Read-Host 'Press Enter to close'
