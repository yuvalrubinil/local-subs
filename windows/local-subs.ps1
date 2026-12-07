<#
Runs local-subs on Windows without Docker: llama-server (the model), the translation API
and the Stremio addon, each restarted if it stops. setup.ps1 installs everything and makes
this start when you sign in to Windows.

  local-subs start               start in the background
  local-subs stop                stop everything
  local-subs restart             stop, then start (after changing .env or updating)
  local-subs status              what is running
  local-subs logs                the latest log lines; "logs llm", "logs api" or
                                 "logs addon" follows one log as it is written
Run these in the local-subs folder (local-subs.cmd calls this script).
#>
param(
    [ValidateSet('start', 'stop', 'restart', 'status', 'logs', 'run')]
    [string]$Command = 'status',
    [ValidateSet('', 'llm', 'api', 'addon')]
    [string]$Name = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$Names = @('llm', 'api', 'addon')
$SupervisorLog = Join-Path $LogDir 'local-subs.log'

function Write-Log($text) {
    New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
    Add-Content -Path $SupervisorLog -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $text"
}

function Get-Ports {
    $values = Read-DotEnv
    return @{
        Api = Get-EnvSetting $values 'API_PORT' '8080'
        Addon = Get-EnvSetting $values 'ADDON_PORT' '7000'
    }
}

# How to start one service, or $null (with a reason in the log) if it can't start now.
function Get-Launch([string]$name) {
    $values = Read-DotEnv
    $ports = Get-Ports
    switch ($name) {
        'llm' {
            if (-not (Test-Path $LlamaExe)) { Write-Log "llama-server is not installed: run setup.cmd"; return $null }
            $gpu = Select-LlamaGpu @(Get-LlamaGpus)
            if (-not $gpu) {
                Write-Log "no supported GPU found: llama.cpp sees no GPU. Update the GPU driver, then run setup.cmd."
                return $null
            }
            Write-Log "llm: using GPU $($gpu.Id): $($gpu.Description)"
            return @{
                File = $LlamaExe
                Args = @(
                    '--hf-repo', (Get-EnvSetting $values 'MODEL_HF_REPO' 'tencent/Hy-MT2-7B-GGUF'),
                    '--hf-file', (Get-EnvSetting $values 'MODEL_HF_FILE' 'Hy-MT2-7B-Q4_K_M.gguf'),
                    '--device', $gpu.Id, '--n-gpu-layers', '999',
                    '--parallel', (Get-EnvSetting $values 'LLM_PARALLEL' '4'),
                    '--ctx-size', (Get-EnvSetting $values 'CTX_SIZE' '8192'),
                    '--jinja', '--host', '127.0.0.1', '--port', "$LlmPort"
                )
            }
        }
        'api' {
            return @{ File = $VenvPython; Args = @('-m', 'uvicorn', 'api.main:app', '--host', '0.0.0.0', '--port', $ports.Api) }
        }
        'addon' {
            return @{ File = $VenvPython; Args = @('-m', 'addon') }
        }
    }
}

function Start-Service2([string]$name) {
    $launch = Get-Launch $name
    if (-not $launch) { return $null }
    New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
    $log = Join-Path $LogDir "$name.log"
    $out = Join-Path $LogDir "$name.out.log"
    if (Test-Path $log) { Move-Item -Force $log (Join-Path $LogDir "$name.previous.log") }
    $proc = Start-Process -FilePath $launch.File -ArgumentList $launch.Args -WorkingDirectory $Root `
        -NoNewWindow -PassThru -RedirectStandardError $log -RedirectStandardOutput $out
    Save-TrackedProcess $name $proc
    Write-Log "${name}: started (process $($proc.Id))"
    return $proc
}

# The supervisor: starts the three services and restarts any that stop, waiting longer
# each time one fails quickly (5 s up to 5 min).
function Invoke-Supervisor {
    $self = Get-TrackedProcess 'supervisor'
    if ($self -and $self.Id -ne $PID) { Write-Host "local-subs is already running."; return }
    Save-TrackedProcess 'supervisor' (Get-Process -Id $PID)

    $values = Read-DotEnv
    $apiKey = Get-EnvSetting $values 'API_KEY' ''
    $ports = Get-Ports
    $env:PYTHONUNBUFFERED = '1'
    $env:LLAMA_CACHE = Join-Path $Runtime 'models'
    $env:LLM_URL = "http://127.0.0.1:$LlmPort"
    $env:ADDON_API_URL = "http://127.0.0.1:$($ports.Api)"
    $env:ADDON_API_KEY = $apiKey
    $env:ADDON_DATA_DIR = Join-Path $Runtime 'addon-data'
    Write-Log "starting"

    $state = @{}
    foreach ($n in $Names) { $state[$n] = @{ Process = $null; StartedAt = $null; Delay = 5; NextStart = Get-Date } }
    while ($true) {
        foreach ($n in $Names) {
            $s = $state[$n]
            if ($s.Process -and -not $s.Process.HasExited) { continue }
            if ($s.Process) {
                $ranFor = (Get-Date) - $s.StartedAt
                if ($ranFor.TotalMinutes -gt 10) { $s.Delay = 5 } else { $s.Delay = [Math]::Min($s.Delay * 2, 300) }
                Write-Log "${n}: stopped (exit code $($s.Process.ExitCode)); starting again in $($s.Delay) s. See $n.log."
                $s.Process = $null
                $s.NextStart = (Get-Date).AddSeconds($s.Delay)
            }
            if ((Get-Date) -lt $s.NextStart) { continue }
            try {
                $s.Process = Start-Service2 $n
            } catch {
                Write-Log "${n}: could not start: $_"
                $s.Process = $null
            }
            $s.StartedAt = Get-Date
            if (-not $s.Process) { $s.NextStart = (Get-Date).AddSeconds(300) }
        }
        Start-Sleep -Seconds 5
    }
}

function Start-Background {
    if (Get-TrackedProcess 'supervisor') { Write-Host "local-subs is already running."; return }
    $arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" run"
    Start-Process -FilePath 'powershell.exe' -ArgumentList $arguments -WindowStyle Hidden | Out-Null
    Write-Host "local-subs is starting. Check with: .\local-subs status"
}

function Stop-All {
    $stopped = $false
    # The supervisor first, so it doesn't start the others again.
    foreach ($n in @('supervisor') + $Names) {
        $proc = Get-TrackedProcess $n
        if ($proc) {
            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
            $stopped = $true
        }
        Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $RunDir "$n.pid")
    }
    if ($stopped) { Write-Host "local-subs stopped." } else { Write-Host "local-subs was not running." }
}

function Show-Status {
    $ports = Get-Ports
    $running = [bool](Get-TrackedProcess 'supervisor')
    Write-Host ("local-subs: " + $(if ($running) { 'running' } else { 'stopped' }))
    foreach ($n in $Names) {
        $proc = Get-TrackedProcess $n
        Write-Host ("  {0,-6} {1}" -f $n, $(if ($proc) { "running (process $($proc.Id))" } else { 'not running' }))
    }
    if ($running) {
        if (Test-Url "http://127.0.0.1:$($ports.Api)/health") {
            Write-Host "  The model is loaded and the API is ready."
        } else {
            Write-Host "  The API is not ready yet: the model may still be downloading or loading (see: logs llm)."
        }
    }
}

function Show-Logs {
    if ($Name) {
        $file = Join-Path $LogDir "$Name.log"
        if (-not (Test-Path $file)) { Write-Host "No log yet: $file"; return }
        Get-Content -Path $file -Tail 40 -Wait
        return
    }
    foreach ($file in @('local-subs.log', 'llm.log', 'api.log', 'addon.log')) {
        $path = Join-Path $LogDir $file
        if (-not (Test-Path $path)) { continue }
        Write-Host "---- $file" -ForegroundColor Cyan
        Get-Content -Path $path -Tail 15
    }
}

switch ($Command) {
    'run'     { Invoke-Supervisor }
    'start'   { Start-Background }
    'stop'    { Stop-All }
    'restart' { Stop-All; Start-Background }
    'status'  { Show-Status }
    'logs'    { Show-Logs }
}
