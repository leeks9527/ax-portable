# Local-Models.ps1 - find LLM servers already running on this computer
#
# The portable stick cannot carry a GPU, but DSH can call a model server that
# this computer is running (Ollama, LM Studio, llama.cpp, vLLM, ...). Those
# servers speak the OpenAI Chat Completions API on localhost, which DSH accepts
# through Settings -> Models -> Add model provider -> Custom model API.

$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path

function Try-Models([string]$base) {
    try {
        $r = Invoke-RestMethod -Uri ($base + '/models') -TimeoutSec 2
        if ($r -and $r.data) { return @($r.data | ForEach-Object { $_.id }) }
    } catch { }
    return $null
}

$targets = @(
    @{ name = 'Ollama';        base = 'http://127.0.0.1:11434/v1'; port = 11434; hint = 'ollama serve' },
    @{ name = 'LM Studio';     base = 'http://127.0.0.1:1234/v1';  port = 1234;  hint = 'LM Studio -> Local Server -> Start' },
    @{ name = 'llama.cpp';     base = 'http://127.0.0.1:8080/v1';  port = 8080;  hint = 'llama-server -m model.gguf' },
    @{ name = 'vLLM';          base = 'http://127.0.0.1:8000/v1';  port = 8000;  hint = 'vllm serve model' },
    @{ name = 'text-gen-webui';base = 'http://127.0.0.1:5000/v1';  port = 5000;  hint = '--api' }
)

Write-Host '=== Local model servers on this computer ==='
Write-Host ('checked at ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Write-Host ''

$found = @()
foreach ($t in $targets) {
    $open = $false
    $c = New-Object Net.Sockets.TcpClient
    try {
        $ar = $c.BeginConnect('127.0.0.1', $t.port, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne(200)) { $c.EndConnect($ar) | Out-Null; $open = $true }
    } catch { }
    finally { $c.Close() }

    if (-not $open) { continue }
    $models = Try-Models $t.base
    Write-Host ('[found] ' + $t.name + '  ' + $t.base)
    if ($models -and $models.Count -gt 0) {
        Write-Host ('        models: ' + ($models -join ', '))
    } else {
        Write-Host '        port is open but /v1/models did not answer (start it, or list models manually)'
    }
    $found += @{ name = $t.name; base = $t.base; models = $models }
}

Write-Host ''
if ($found.Count -eq 0) {
    Write-Host 'No local model server answered. Start one first, for example:'
    foreach ($t in $targets) { Write-Host ('  - ' + $t.name + ': ' + $t.hint) }
    Write-Host ''
    Write-Host 'Then run this scan again.'
    Read-Host 'Press Enter to close'
    exit 0
}

Write-Host 'How to use one in DSH:'
Write-Host '  1) open the DSH web UI -> Settings -> Models -> Add model provider'
Write-Host '  2) choose "Custom model API"'
Write-Host '  3) Provider ID: a short lowercase name, e.g. ollama'
Write-Host '     API protocol: OpenAI Chat Completions'
Write-Host '     API base URL: the address printed above'
Write-Host '     API key: leave blank (local servers do not need one)'
Write-Host '  4) press "Fetch available models", tick what you want, Create'
Write-Host ''
Write-Host 'Notes:'
Write-Host '  - a local server only exists on the computer that runs it; plugging the'
Write-Host '    stick into another machine will not find these models.'
Write-Host '  - the stick itself carries no model weights: no GPU, and 59GB is too small.'
Write-Host '  - Windows and Ubuntu each need their own local server installed.'
Write-Host ''
Read-Host 'Press Enter to close'
