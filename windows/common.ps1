# Shared by setup.ps1 and local-subs.ps1. Windows PowerShell 5.1 compatible.

$Root = Split-Path $PSScriptRoot -Parent
# Everything local-subs downloads or writes on Windows lives here (ignored by git).
$Runtime = Join-Path $Root '.runtime'
$LlamaDir = Join-Path $Runtime 'llama'
$LlamaExe = Join-Path $LlamaDir 'llama-server.exe'
$Venv = Join-Path $Root '.venv'
$VenvPython = Join-Path $Venv 'Scripts\python.exe'
$LogDir = Join-Path $Runtime 'logs'
$RunDir = Join-Path $Runtime 'run'
# llama-server listens here, for the API only.
$LlmPort = 8081

function Write-Info($text) { Write-Host '==> ' -ForegroundColor Blue -NoNewline; Write-Host $text }
function Write-Ok($text)   { Write-Host '  OK ' -ForegroundColor Green -NoNewline; Write-Host $text }
function Write-Warn2($text) { Write-Host 'WARNING: ' -ForegroundColor Yellow -NoNewline; Write-Host $text }
function Stop-WithError($text) {
    Write-Host 'ERROR: ' -ForegroundColor Red -NoNewline; Write-Host $text
    exit 1
}

# Runs a program. Windows PowerShell would turn its stderr output into errors that stop
# this script; here they are only output.
function Invoke-Native([scriptblock]$action) {
    $ErrorActionPreference = 'Continue'
    & $action
}

# In a dry run ($DryRun in the calling script), only says what it would do.
function Invoke-Step([string]$description, [scriptblock]$action) {
    if ($DryRun) { Write-Host "    would: $description" } else { & $action }
}

# With -Yes ($Yes in the calling script), the default answer.
function Read-YesNo([string]$question, [bool]$default) {
    if ($Yes) { return $default }
    $hint = if ($default) { '[Y/n]' } else { '[y/N]' }
    $answer = Read-Host "$question $hint"
    if (-not $answer) { return $default }
    return $answer -match '^[Yy]'
}

# The .env file as a hashtable (later lines win, like docker compose).
function Read-DotEnv {
    $values = @{}
    $path = Join-Path $Root '.env'
    if (Test-Path $path) {
        foreach ($line in Get-Content $path) {
            if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(.*)$') {
                $values[$Matches[1]] = $Matches[2].Trim().Trim('"').Trim("'")
            }
        }
    }
    return $values
}

function Get-EnvSetting($values, [string]$name, [string]$default) {
    if ($values.ContainsKey($name) -and $values[$name] -ne '') { return $values[$name] }
    return $default
}

# Writes text as UTF-8 without a byte order mark, which Python's .env reader would choke on.
function Write-TextFile([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $false))
}

# GPUs llama.cpp can use. Lines look like:
#   "  Vulkan0: AMD Radeon RX 6700 XT (12272 MiB, 11800 MiB free)"
#   "  CUDA0: NVIDIA GeForce RTX 3060 (12288 MiB, 11900 MiB free)"
function Get-LlamaGpus {
    if (-not (Test-Path $LlamaExe)) { return @() }
    # Windows PowerShell turns a program's stderr into errors; they are only output here.
    $ErrorActionPreference = 'Continue'
    $lines = & $LlamaExe --list-devices 2>&1 | ForEach-Object { "$_" }
    $gpus = @()
    foreach ($line in $lines) {
        if ($line -notmatch '^\s+([A-Za-z]+[0-9]+):\s*(.*)$') { continue }
        $id = $Matches[1]; $desc = $Matches[2]
        if ($desc -match 'llvmpipe|lavapipe|softpipe|swiftshader|Microsoft Basic') { continue }
        $total = 0
        if ($desc -match '\((\d+) MiB, \d+ MiB free\)') { $total = [int]$Matches[1] }
        $gpus += [pscustomobject]@{ Id = $id; Description = $desc; TotalMiB = $total }
    }
    return $gpus
}

# One GPU: dedicated cards before Intel integrated graphics, then the most memory.
function Select-LlamaGpu($gpus) {
    $best = $null; $bestScore = -1
    foreach ($gpu in $gpus) {
        $dedicated = 1
        if ($gpu.Description -match 'Intel') { $dedicated = 0 }
        $score = $dedicated * 10000000 + $gpu.TotalMiB
        if ($score -gt $bestScore) { $best = $gpu; $bestScore = $score }
    }
    return $best
}

function Test-Url([string]$url) {
    try {
        $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 5
        return $resp.StatusCode -eq 200
    } catch {
        return $false
    }
}

# A process started from a pid file, if it is still the same program.
function Get-TrackedProcess([string]$name) {
    $file = Join-Path $RunDir "$name.pid"
    if (-not (Test-Path $file)) { return $null }
    $parts = (Get-Content $file -Raw).Trim() -split '\s+', 2
    $proc = Get-Process -Id ([int]$parts[0]) -ErrorAction SilentlyContinue
    if ($proc -and $parts.Count -gt 1 -and $proc.StartTime.ToFileTimeUtc() -ne [long]$parts[1]) { return $null }
    return $proc
}

function Save-TrackedProcess([string]$name, $proc) {
    New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
    Write-TextFile (Join-Path $RunDir "$name.pid") "$($proc.Id) $($proc.StartTime.ToFileTimeUtc())"
}

# Where devices on the network reach this computer: home network first, then VPNs.
function Get-NetworkAddresses {
    $result = @()
    $vpnPattern = '\b(WireGuard|wg\d*|Nebula|OpenVPN|TAP-Windows|tun\d*)\b'
    $addresses = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' }
    $gateways = @(Get-NetIPConfiguration -ErrorAction SilentlyContinue |
        Where-Object { $_.IPv4DefaultGateway } | ForEach-Object { $_.InterfaceIndex })
    foreach ($a in $addresses) {
        $alias = $a.InterfaceAlias
        $kind = $null
        if ($alias -match 'Tailscale') { $kind = 'Tailscale' }
        elseif ($alias -match 'ZeroTier') { $kind = 'ZeroTier' }
        elseif ($alias -match 'NetBird|^wt\d') { $kind = 'NetBird' }
        elseif ($alias -match $vpnPattern) { $kind = "VPN ($alias)" }
        elseif ($gateways -contains $a.InterfaceIndex) { $kind = 'home' }
        if ($kind) { $result += [pscustomobject]@{ Kind = $kind; Address = $a.IPAddress } }
    }
    # The home network first.
    return @($result | Sort-Object { if ($_.Kind -eq 'home') { 0 } else { 1 } })
}

function Get-AddonLink([string]$address, [string]$port) {
    return "https://$($address -replace '\.', '-').local-ip.sh:$port/configure"
}
