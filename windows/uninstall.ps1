<#
Removes local-subs from this computer: stops it, and removes its Startup shortcut, its
Windows Firewall rule, llama.cpp, the translation model, the saved subtitles, the logs,
and this folder with the code and the settings. Then it can remove the programs the
installer may have added (the Stremio app, Python). It asks about each one; the default
is to keep it.

Run uninstall.cmd in a terminal. Options:
  -Purge     also remove those programs, without asking about each
  -Yes       don't ask; keep those programs
  -DryRun    only show what it would do
#>
param(
    [switch]$Purge,
    [switch]$Yes,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

# This folder is deleted at the end: make sure it is the local-subs folder.
$project = Join-Path $Root 'pyproject.toml'
if (-not ((Test-Path $project) -and ((Get-Content $project -Raw) -match '(?m)^name = "local-subs"'))) {
    Stop-WithError "$Root is not the local-subs folder; nothing was removed."
}
if ($DryRun) { Write-Info "Dry run: nothing will be changed." }

# ------------------------------------------------------------------ 1. what to remove
Write-Host "This removes local-subs from this computer:"
Write-Host "  - llama.cpp, the translation model, the saved subtitles and the logs"
Write-Host "  - its Startup shortcut and its Windows Firewall rule"
Write-Host "  - this folder, with the code and the settings: $Root"
if (-not $DryRun -and -not (Read-YesNo "Remove local-subs?" $true)) {
    Write-Host "Nothing was removed."
    exit 0
}

# A program the installer may have added: yes with -Purge, otherwise ask (default: keep).
$winget = [bool](Get-Command winget -ErrorAction SilentlyContinue)
function Test-Installed([string]$id) {
    if (-not $winget) { return $false }
    $listed = (Invoke-Native { winget list --exact --id $id --accept-source-agreements 2>$null }) -join "`n"
    return $listed -match [regex]::Escape($id)
}
$extras = @(
    @{ Id = 'Stremio.Stremio'; Name = 'the Stremio app' },
    @{ Id = 'Python.Python.3.12'; Name = 'Python 3.12' }
) | Where-Object { Test-Installed $_.Id }
$remove = @(); $kept = @()
if ($extras -and -not $Purge -and -not $Yes) {
    Write-Host ""
    Write-Host "The installer may also have added the programs below. Keep the ones you use for other things."
}
foreach ($extra in $extras) {
    if ($Purge -or (Read-YesNo "Remove $($extra.Name)?" $false)) { $remove += $extra } else { $kept += $extra.Name }
}

# ------------------------------------------------------------------ 2. stop
Write-Info "Stopping local-subs"
Invoke-Step "stop local-subs" {
    & (Join-Path $PSScriptRoot 'local-subs.ps1') stop | Out-Null
    # Anything of local-subs still running would keep its files locked.
    $pattern = "*$Root*"
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -in @('python.exe', 'llama-server.exe') -and
                       ($_.ExecutablePath -like $pattern -or $_.CommandLine -like $pattern) } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 2
}

# ------------------------------------------------------------------ 3. shortcut and firewall
$shortcut = Join-Path ([Environment]::GetFolderPath('Startup')) 'local-subs.lnk'
if (Test-Path $shortcut) {
    Write-Info "Removing the Startup shortcut"
    Invoke-Step "delete $shortcut" { Remove-Item -Force $shortcut }
}
$ruleName = 'local-subs'
if (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue) {
    Write-Info "Removing the Windows Firewall rule"
    Write-Host "    Windows asks for permission for this one step."
    Invoke-Step "remove the firewall rule (as administrator)" {
        try {
            Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -WindowStyle Hidden `
                -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"Remove-NetFirewallRule -DisplayName '$ruleName'`""
        } catch { }
        if (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue) {
            Write-Warn2 "The firewall rule was not removed. Remove `"$ruleName`" in Windows Defender Firewall > Advanced settings > Inbound Rules."
        }
    }
}

# ------------------------------------------------------------------ 4. pip's download cache
if (Test-Path $VenvPython) {
    Write-Info "Clearing the Python packages pip downloaded"
    Invoke-Step "pip cache purge" { Invoke-Native { & $VenvPython -m pip cache purge 2>&1 | Out-Null } }
}

# ------------------------------------------------------------------ 5. programs
foreach ($extra in $remove) {
    Write-Info "Removing $($extra.Name)"
    Invoke-Step "winget uninstall $($extra.Id)" {
        Invoke-Native { winget uninstall --exact --id $extra.Id --silent --accept-source-agreements }
    }
}

# ------------------------------------------------------------------ 6. this folder
Write-Info "Deleting $Root"
$leftover = $false
Invoke-Step "delete $Root" {
    # Step out of the folder first: Windows doesn't delete a folder a program is in.
    $parent = Split-Path $Root -Parent
    Set-Location $parent
    [Environment]::CurrentDirectory = $parent
    Remove-Item -Recurse -Force $Root -ErrorAction SilentlyContinue
    $script:leftover = Test-Path $Root
}

Write-Host ""
if ($DryRun) { Write-Host "Dry run: nothing was removed. Without -DryRun:" } else { Write-Host "local-subs is removed." }
if ($leftover) {
    Write-Host "  The folder itself is still there, because this terminal is open in it (or a file in it"
    Write-Host "  is in use). Close this window, then delete: $Root"
}
Write-Host "  One step is left, in Stremio: open Addons, find `"Local Subs`" and press Uninstall."
Write-Host "  Do it once, on any device signed in to your account."
if ($kept) { Write-Host "  Kept: $($kept -join ', '). To remove them too, run uninstall with -Purge, or see `"Uninstall`" in the README." }
Write-Host "  Git and the GPU driver are never removed: other programs use them."
