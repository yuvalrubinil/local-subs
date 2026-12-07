<#
Sets up local-subs on Windows, without Docker: installs Python and llama.cpp's Windows
build for your GPU (CUDA for NVIDIA, Vulkan for AMD and Intel), downloads the model,
and makes local-subs start when you sign in. Safe to run again: it updates what is there.

Run setup.cmd (double-click it, or run it in a terminal). Options:
  -Setup a|b|c       a: one computer, b: home server, c: home server used through a VPN
  -Yes               accept the default answers
  -Backend cuda|vulkan   force a llama.cpp build
  -DryRun            only show what it would do
#>
param(
    [ValidateSet('', 'a', 'b', 'c')][string]$Setup = '',
    [switch]$Yes,
    [ValidateSet('', 'cuda', 'vulkan')][string]$Backend = '',
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # Windows PowerShell downloads crawl with a progress bar
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
. (Join-Path $PSScriptRoot 'common.ps1')
Set-Location $Root

# Runs a program. Windows PowerShell would turn its stderr output into errors that stop
# this script; here they are only output.
function Invoke-Native([scriptblock]$action) {
    $ErrorActionPreference = 'Continue'
    & $action
}

function Invoke-Step([string]$description, [scriptblock]$action) {
    if ($DryRun) { Write-Host "    would: $description" } else { & $action }
}

function Read-YesNo([string]$question, [bool]$default) {
    if ($Yes) { return $default }
    $hint = if ($default) { '[Y/n]' } else { '[y/N]' }
    $answer = Read-Host "$question $hint"
    if (-not $answer) { return $default }
    return $answer -match '^[Yy]'
}

if ([Environment]::Is64BitOperatingSystem -eq $false -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
    Stop-WithError "local-subs needs 64-bit Windows on an Intel or AMD processor (x64)."
}
if ($DryRun) { Write-Info "Dry run: nothing will be changed." }
$winget = [bool](Get-Command winget -ErrorAction SilentlyContinue)

# ------------------------------------------------------------------ 1. setup
$envValues = Read-DotEnv
if (-not $Setup) { $Setup = Get-EnvSetting $envValues 'SETUP' '' }
if (-not $Setup) {
    Write-Host ""
    Write-Host "Which setup do you want?"
    Write-Host "  a) One computer: this computer translates, and you watch Stremio on it too"
    Write-Host "  b) Home server:  this computer translates, you watch on other devices at home"
    Write-Host "  c) Home server, used from anywhere: like b, plus devices away from home through"
    Write-Host "     the VPN you use (Tailscale, ZeroTier, WireGuard, NetBird, ...)"
    if ($Yes) { $Setup = 'b' }
    while (-not $Setup) {
        $answer = (Read-Host "Choose a, b or c [b]").Trim().ToLower()
        if (-not $answer) { $answer = 'b' }
        if ($answer -in @('a', 'b', 'c')) { $Setup = $answer }
    }
}
switch ($Setup) {
    'a' { Write-Info "Setup a: one computer" }
    'b' { Write-Info "Setup b: home server" }
    'c' { Write-Info "Setup c: home server, used from anywhere through a VPN" }
}

# ------------------------------------------------------------------ 2. GPU
$adapters = @(Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name })
$hasNvidia = [bool]($adapters -match 'NVIDIA')
$hasAmd = [bool]($adapters -match 'AMD|Radeon')
$hasIntel = [bool]($adapters -match 'Intel')
if (-not ($hasNvidia -or $hasAmd -or $hasIntel)) {
    if ($adapters -match 'Microsoft Basic') {
        Stop-WithError "Windows is using its basic display driver. Install your GPU's driver (Windows Update, or the NVIDIA/AMD/Intel website), then run setup.cmd again."
    }
    Stop-WithError "No NVIDIA, AMD or Intel GPU found ($($adapters -join ', ')). local-subs needs a GPU (there is no CPU mode)."
}
Write-Info "GPU: $($adapters -join ', ')"

$cudaVersion = $null
if ($hasNvidia) {
    $smi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
    if ($smi) {
        $smiText = (Invoke-Native { & $smi.Source 2>$null }) -join "`n"
        if ($smiText -match 'CUDA Version:\s*(\d+\.\d+)') { $cudaVersion = [version]$Matches[1] }
    }
    if ($cudaVersion) {
        Write-Ok "NVIDIA driver works (supports CUDA $cudaVersion)"
    } else {
        Write-Warn2 "This computer has an NVIDIA GPU, but its driver is not working or is too old."
        Write-Host "    Install the latest driver from https://www.nvidia.com/drivers for the best speed."
    }
}

# ------------------------------------------------------------------ 3. Python
function Find-Python {
    $ErrorActionPreference = 'Continue'
    $candidates = @()
    if (Get-Command py -ErrorAction SilentlyContinue) {
        foreach ($v in @('3.13', '3.12')) {
            try {
                $exe = (& py "-$v" -c "import sys; print(sys.executable)" 2>$null)
                if ($LASTEXITCODE -eq 0 -and $exe) { $candidates += "$exe".Trim() }
            } catch { }
        }
    }
    foreach ($cmd in @(Get-Command python -All -ErrorAction SilentlyContinue)) {
        # Skip the Microsoft Store placeholder, which only opens the Store.
        if ($cmd.Source -notlike '*WindowsApps*') { $candidates += $cmd.Source }
    }
    $candidates += Get-ChildItem "$env:LOCALAPPDATA\Programs\Python\Python3*\python.exe" -ErrorAction SilentlyContinue |
        ForEach-Object { $_.FullName }
    foreach ($exe in $candidates) {
        try {
            & $exe -c "import sys; sys.exit(0 if sys.version_info >= (3, 12) else 1)" 2>$null
            if ($LASTEXITCODE -eq 0) { return $exe }
        } catch { }
    }
    return $null
}

$python = Find-Python
if ($python) {
    Write-Ok "Python: $python"
} else {
    if (-not $winget) { Stop-WithError "Python 3.12 or newer is needed. Install it from https://www.python.org/downloads/ , then run setup.cmd again." }
    Write-Info "Installing Python 3.12"
    Invoke-Step "winget install Python.Python.3.12" {
        winget install --exact --id Python.Python.3.12 --scope user --silent --accept-package-agreements --accept-source-agreements
    }
    if (-not $DryRun) {
        $python = Find-Python
        if (-not $python) { Stop-WithError "Python was installed but can't be found. Open a new terminal and run setup.cmd again." }
    }
}

# ------------------------------------------------------------------ 4. local-subs (Python part)
Write-Info "Installing the translation API and the Stremio addon"
Invoke-Step "create .venv and install local-subs into it" {
    if (-not (Test-Path $VenvPython)) { & $python -m venv $Venv; if ($LASTEXITCODE) { Stop-WithError "Could not create $Venv" } }
    & $VenvPython -m pip install --quiet --disable-pip-version-check --upgrade pip
    & $VenvPython -m pip install --quiet --disable-pip-version-check -e $Root
    if ($LASTEXITCODE) { Stop-WithError "Installing the Python packages failed (see above)." }
}

# ------------------------------------------------------------------ 5. llama.cpp
# The latest llama.cpp release: CUDA for NVIDIA (the newest CUDA the driver supports),
# Vulkan for everything else.
# llama.cpp publishes a build ("b1234") many times a day, marked as pre-releases; take the
# newest one with Windows builds. GitHub's "latest release" is not one of them.
try {
    $releases = Invoke-RestMethod -Uri 'https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=20' -UseBasicParsing
    $release = $releases | Where-Object {
        $_.tag_name -match '^b\d+$' -and ($_.assets | Where-Object { $_.name -match '-bin-win-vulkan-x64\.zip$' })
    } | Select-Object -First 1
    if (-not $release) { throw "no recent llama.cpp build has Windows downloads" }
} catch {
    if (-not (Test-Path $LlamaExe)) { Stop-WithError "Can't reach GitHub to download llama.cpp: $_" }
    Write-Warn2 "Can't reach GitHub to check for a newer llama.cpp; keeping the installed one."
    $release = $null
}
$assets = @(); if ($release) { $assets = @($release.assets) }
$want = $Backend
if (-not $want) { if ($cudaVersion) { $want = 'cuda' } else { $want = 'vulkan' } }
$downloads = @()
if ($release -and $want -eq 'cuda') {
    if (-not $cudaVersion) { Stop-WithError "-Backend cuda needs a working NVIDIA driver." }
    $best = $null
    foreach ($a in $assets) {
        if ($a.name -match '^llama-.*-bin-win-cuda-(\d+\.\d+)-x64\.zip$') {
            $v = [version]$Matches[1]
            if ($v -le $cudaVersion -and (-not $best -or $v -gt $best.Version)) {
                $best = [pscustomobject]@{ Version = $v; Asset = $a; Tag = $Matches[1] }
            }
        }
    }
    if ($best) {
        $runtimeZip = $assets | Where-Object { $_.name -eq "cudart-llama-bin-win-cuda-$($best.Tag)-x64.zip" } | Select-Object -First 1
        $downloads = @($best.Asset)
        if ($runtimeZip) { $downloads += $runtimeZip }
    } else {
        Write-Warn2 "No CUDA build of llama.cpp fits this NVIDIA driver (CUDA $cudaVersion). Using Vulkan; update the driver for CUDA."
        $want = 'vulkan'
    }
}
if ($release -and $want -eq 'vulkan') {
    $downloads = @($assets | Where-Object { $_.name -match '^llama-.*-bin-win-vulkan-x64\.zip$' } | Select-Object -First 1)
    if (-not $downloads) { Stop-WithError "llama.cpp release $($release.tag_name) has no Windows Vulkan build. Try again later." }
}
$build = "$($release.tag_name) $want"
$buildFile = Join-Path $LlamaDir 'BUILD'
$installed = ''
if ((Test-Path $LlamaExe) -and (Test-Path $buildFile)) { $installed = (Get-Content $buildFile -Raw).Trim() }
if ($installed -and (-not $release -or $installed -eq $build)) {
    Write-Ok "llama.cpp $installed is installed"
    $want = ($installed -split ' ')[-1]
} else {
    Write-Info "Installing llama.cpp $build"
    Invoke-Step "download $($downloads.name -join ' and ') into $LlamaDir" {
        & (Join-Path $PSScriptRoot 'local-subs.ps1') stop | Out-Null  # its files are in use while it runs
        $tmp = Join-Path $Runtime 'download'
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $tmp, $LlamaDir
        New-Item -ItemType Directory -Force -Path $tmp, $LlamaDir | Out-Null
        foreach ($asset in $downloads) {
            $zip = Join-Path $tmp $asset.name
            Write-Host "    $($asset.name) ($([math]::Round($asset.size / 1MB)) MB)"
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -UseBasicParsing
            Expand-Archive -Path $zip -DestinationPath (Join-Path $tmp 'files') -Force
        }
        # Some releases put the files in a folder inside the zip.
        $server = Get-ChildItem -Path (Join-Path $tmp 'files') -Recurse -Filter 'llama-server.exe' | Select-Object -First 1
        if (-not $server) { Stop-WithError "The llama.cpp download has no llama-server.exe." }
        Get-ChildItem -Path (Join-Path $tmp 'files') -Recurse -File | ForEach-Object {
            Copy-Item -Force $_.FullName $LlamaDir
        }
        Write-TextFile $buildFile $build
        Remove-Item -Recurse -Force $tmp
    }
}

# ------------------------------------------------------------------ 6. GPU memory and settings
$parallel = 4; $ctx = 8192
if (-not $DryRun) {
    $gpu = Select-LlamaGpu @(Get-LlamaGpus)
    if (-not $gpu) {
        Stop-WithError "llama.cpp can't use the GPU. Install the latest driver for it (it includes Vulkan), restart, and run setup.cmd again."
    }
    Write-Ok "llama.cpp uses $($gpu.Id): $($gpu.Description)"
    $vram = $gpu.TotalMiB
    # The 7B Q4 model takes ~4.6 GB; the rest goes to context for parallel slots.
    if ($vram -le 0) { Write-Warn2 "Could not read the GPU's memory size; using default settings." }
    elseif ($vram -lt 6144) { $parallel = 2; $ctx = 4096; Write-Warn2 "The GPU has only $vram MiB of memory; the 7B model needs about 6 GB and may not fit." }
    elseif ($vram -lt 10240) { $parallel = 4; $ctx = 8192 }
    else { $parallel = 8; $ctx = 16384 }
}
Write-Info "Tuning: $parallel parallel translations, context $ctx"

# .env: the user's settings stay; the block below is this script's.
$begin = '# >>> set by setup.ps1 (re-run it to update) >>>'
$end = '# <<< set by setup.ps1 <<<'
$envPath = Join-Path $Root '.env'
$source = if (Test-Path $envPath) { $envPath } else { Join-Path $Root '.env.example' }
$userLines = @(); $skip = $false
foreach ($line in Get-Content $source) {
    if ($line -eq $begin) { $skip = $true; continue }
    if ($line -eq $end) { $skip = $false; continue }
    if ($skip) { continue }
    if ($line -match '^SETUP=') { continue }
    $userLines += $line
}
$userHas = { param($key) [bool]($userLines -match "^\s*$key=") }
$block = @($begin, "GPU_BACKEND=$want")
if (-not (& $userHas 'LLM_PARALLEL')) { $block += "LLM_PARALLEL=$parallel" }
if (-not (& $userHas 'CTX_SIZE')) { $block += "CTX_SIZE=$ctx" }
$block += "SETUP=$Setup"
$block += $end
Invoke-Step "write the settings to .env" {
    Write-TextFile $envPath ((($userLines + $block) -join "`r`n") + "`r`n")
}
$envValues = Read-DotEnv
$apiPort = Get-EnvSetting $envValues 'API_PORT' '8080'
$addonPort = Get-EnvSetting $envValues 'ADDON_PORT' '7000'

# ------------------------------------------------------------------ 7. firewall
if ($Setup -ne 'a') {
    $ruleName = 'local-subs'
    if (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue) {
        Write-Ok "Windows Firewall lets other devices in (ports $addonPort and $apiPort)"
    } else {
        Write-Info "Letting other devices reach local-subs through Windows Firewall (ports $addonPort and $apiPort)"
        Write-Host "    Windows asks for permission for this one step."
        $command = "New-NetFirewallRule -DisplayName '$ruleName' -Direction Inbound -Action Allow -Protocol TCP -LocalPort $addonPort,$apiPort -Profile Any | Out-Null"
        Invoke-Step "add a firewall rule (as administrator)" {
            try {
                Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -WindowStyle Hidden `
                    -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$command`""
            } catch {
                Write-Warn2 "The firewall rule was not added. Devices on the network may not reach local-subs."
            }
        }
    }
}

# ------------------------------------------------------------------ 8. VPN
$networks = @(Get-NetworkAddresses)
$vpns = @($networks | Where-Object { $_.Kind -ne 'home' })
if ($Setup -eq 'c') {
    foreach ($v in $vpns) { Write-Ok "Connected to $($v.Kind): $($v.Address)" }
    if (-not $vpns) {
        Write-Warn2 "This computer doesn't seem to be connected to a VPN."
        Write-Host "    To use the addon away from home, connect this computer to your VPN: install the VPN's"
        Write-Host "    app here and sign in, the same way as on your phone or laptop. Then run setup.cmd"
        Write-Host "    again, and it prints the VPN link. Until then, the home links work."
        if (-not (Read-YesNo "Continue without a VPN for now?" $true)) { exit 0 }
    }
}

# ------------------------------------------------------------------ 9. Stremio app
if ($Setup -eq 'a' -and $winget) {
    $listed = (Invoke-Native { winget list --exact --id Stremio.Stremio --accept-source-agreements 2>$null }) -join "`n"
    if ($listed -match 'Stremio') {
        Write-Ok "The Stremio app is installed"
    } elseif (Read-YesNo "Install the Stremio app on this computer? (Otherwise use Stremio Web in the browser.)" $true) {
        Invoke-Step "winget install Stremio.Stremio" {
            winget install --exact --id Stremio.Stremio --silent --accept-package-agreements --accept-source-agreements
        }
    }
}

# ------------------------------------------------------------------ 10. start
$runner = Join-Path $PSScriptRoot 'local-subs.ps1'
$startup = [Environment]::GetFolderPath('Startup')
Invoke-Step "start local-subs when you sign in to Windows (a shortcut in $startup)" {
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut((Join-Path $startup 'local-subs.lnk'))
    $link.TargetPath = 'powershell.exe'
    $link.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$runner`" run"
    $link.WorkingDirectory = $Root
    $link.WindowStyle = 7  # minimized
    $link.Description = 'local-subs: subtitle translation'
    $link.Save()
}
Write-Info "Starting local-subs (the first start downloads the model, about 4.6 GB)"
Invoke-Step "restart local-subs and wait for the model to load" {
    & $runner stop | Out-Null
    & $runner start | Out-Null
    $deadline = (Get-Date).AddMinutes(60)
    $llmLog = Join-Path $LogDir 'llm.log'
    $lastLine = ''
    while (-not (Test-Url "http://127.0.0.1:$apiPort/health")) {
        if ((Get-Date) -gt $deadline) { Stop-WithError "The model did not load within an hour. See: .\local-subs logs" }
        Start-Sleep -Seconds 10
        if (Test-Path $llmLog) {
            $line = Get-Content $llmLog -Tail 1 -ErrorAction SilentlyContinue
            if ($line -and $line -ne $lastLine) {
                $lastLine = $line
                $short = "$line".Trim()
                if ($short.Length -gt 110) { $short = $short.Substring(0, 110) + '...' }
                Write-Host "    $short"
            }
        }
    }
    Write-Ok "The model is loaded"
}

# ------------------------------------------------------------------ 11. next steps
$home1 = $networks | Where-Object { $_.Kind -eq 'home' } | Select-Object -First 1
$homeAddress = if ($home1) { $home1.Address } else { '<this-computer-ip>' }
switch ($Setup) {
    'a' { $link = Get-AddonLink '127.0.0.1' $addonPort; $where = 'on this computer' }
    'b' { $link = Get-AddonLink $homeAddress $addonPort; $where = 'on any device at home' }
    'c' {
        if ($vpns) {
            $link = Get-AddonLink $vpns[0].Address $addonPort
            $where = "on any device connected to $($vpns[0].Kind), at home or away"
        } else {
            $link = Get-AddonLink $homeAddress $addonPort; $where = 'for now, on any device at home'
        }
    }
}
Write-Host ""
Write-Host "Done. Now add the addon to Stremio:"
Write-Host "  1. Open $where`:  $link"
Write-Host "  2. Pick your language, leave `"Translation API address`" empty, and press Install"
Write-Host "     (in Stremio Web: copy the address under the button and paste it into Stremio's Addons search)."
if ($Setup -eq 'c' -and $vpns) {
    Write-Host "  Your phone, laptop or TV must be connected to the same VPN to reach this link."
}
Write-Host ""
Write-Host "The translation API is at http://${homeAddress}:$apiPort (an addon on another computer can use it)."
Write-Host "local-subs starts when you sign in to Windows. To manage it, in this folder: .\local-subs status|stop|start|logs"
if ($Setup -eq 'a' -and -not $DryRun) { Start-Process $link }
