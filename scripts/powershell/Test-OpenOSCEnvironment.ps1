<#
.SYNOPSIS
    Check that this computer can build and test OpenOSC from the command line.

.DESCRIPTION
    Reports each tool, its version and where it was found:
      required  Git, Python 3.10+, PlatformIO Core
      tests     a host C++ compiler (g++) for pio test -e native / native_zt706s / native_ui
      optional  the ARM toolchain (PlatformIO installs it on the first build), WSL with python3 and
                g++ for scripts\powershell\Invoke-OpenOSCTests.ps1 -UiScreens
    Exits 1 when a required tool is missing.

.PARAMETER ForTests
    Also treat the host C++ compiler as required.

.EXAMPLE
    .\scripts\powershell\Test-OpenOSCEnvironment.ps1

.EXAMPLE
    .\scripts\powershell\Test-OpenOSCEnvironment.ps1 -ForTests
#>
[CmdletBinding()]
param([switch]$ForTests)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'OpenOSC.psm1') -Force

$rows = [System.Collections.Generic.List[object]]::new()
function Add-Row([string]$Tool, [string]$Need, [bool]$Found, [string]$Version, [string]$Where, [string]$Hint) {
    $rows.Add([pscustomobject]@{ Tool = $Tool; Need = $Need; Found = $Found; Version = $Version; Where = $Where; Hint = $Hint })
}
function Get-FirstLine([scriptblock]$Command) {
    # A probe: stderr is noise. Windows PowerShell 5.1 turns a redirected native stderr line into a
    # terminating error under 'Stop', so the preference is relaxed here only.
    $ErrorActionPreference = 'Continue'
    try { (& $Command 2>$null | Select-Object -First 1) -as [string] } catch { '' }
}

# Git
$git = Get-Command git -ErrorAction SilentlyContinue
Add-Row 'Git' 'required' ([bool]$git) $(if ($git) { Get-FirstLine { git --version } }) $(if ($git) { $git.Source }) `
    'winget install Git.Git'

# Python
$python = Resolve-OpenOSCPython
if ($python) {
    $exe = $python[0]; $fixed = @($python | Select-Object -Skip 1)
    $version = Get-FirstLine { & $exe @fixed --version }
    $where = (Get-Command $exe).Source
    Add-Row 'Python 3.10+' 'required' $true $version $where ''
} else {
    Add-Row 'Python 3.10+' 'required' $false '' '' 'winget install Python.Python.3.12 (or the python.org installer; tick "Add to PATH")'
}

# PlatformIO (Resolve-OpenOSCPio adds its folder to this session's PATH: look before it does)
$pioOnPath = [bool](Get-Command pio -CommandType Application -ErrorAction SilentlyContinue)
$pio = Resolve-OpenOSCPio
if ($pio) {
    $version = Get-FirstLine { & $pio --version }
    $hint = ''
    if ($version -notmatch [regex]::Escape($CiPlatformIOVersion)) { $hint = "CI uses $CiPlatformIOVersion; other versions usually work" }
    Add-Row 'PlatformIO Core' 'required' $true $version $pio $hint
} else {
    Add-Row 'PlatformIO Core' 'required' $false '' '' "python -m pip install platformio==$CiPlatformIOVersion  (or install the PlatformIO IDE extension in VS Code)"
}

# Host C++ compiler for the native tests
$gxx = Get-Command g++ -ErrorAction SilentlyContinue
$need = if ($ForTests) { 'required' } else { 'tests' }
Add-Row 'Host g++' $need ([bool]$gxx) $(if ($gxx) { Get-FirstLine { g++ --version } }) $(if ($gxx) { $gxx.Source }) `
    'winget install BrechtSanders.WinLibs.POSIX.UCRT (then open a new terminal)'

# ARM toolchain (installed by PlatformIO)
$arm = Join-Path $env:USERPROFILE '.platformio\packages\toolchain-gccarmnoneeabi\bin\arm-none-eabi-g++.exe'
if ($env:PLATFORMIO_CORE_DIR) { $arm = Join-Path $env:PLATFORMIO_CORE_DIR 'packages\toolchain-gccarmnoneeabi\bin\arm-none-eabi-g++.exe' }
$armFound = Test-Path $arm
Add-Row 'ARM toolchain' 'optional' $armFound $(if ($armFound) { Get-FirstLine { & $arm --version } }) $(if ($armFound) { $arm }) `
    'Installed automatically by the first pio run'

# WSL for the sanitizer screen test (MinGW has no AddressSanitizer)
$wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
$wslTools = ''
if ($wsl) {
    # No double quotes inside the sh command: Windows PowerShell 5.1 splits native arguments at them.
    $wslTools = ((Get-FirstLine { (& wsl.exe -e sh -c 'command -v python3 >/dev/null && echo python3; command -v g++ >/dev/null && echo g++') -join ' ' }) -replace "`0", '').Trim()
}
$wslReady = [bool]$wsl -and $wslTools -match 'python3' -and $wslTools -match 'g\+\+'
$hint = if (-not $wsl) { 'wsl --install -d Ubuntu' } elseif (-not $wslReady) { 'In WSL: sudo apt install -y python3 g++' } else { '' }
Add-Row 'WSL (UI screens test)' 'optional' $wslReady $(if ($wslTools) { "has: $wslTools" }) $(if ($wsl) { $wsl.Source }) $hint

$rows | Format-Table Tool, Need, Found, Version, Where -AutoSize | Out-Host
# Install hints for what is missing; for a found tool its Hint is a note (a version that differs from CI's).
foreach ($row in $rows | Where-Object { $_.Hint -and (-not $_.Found -or $_.Tool -eq 'PlatformIO Core') }) {
    $color = if (-not $row.Found -and $row.Need -eq 'required') { 'Red' } elseif (-not $row.Found) { 'Yellow' } else { 'DarkGray' }
    $prefix = if ($row.Found) { 'Note' } else { 'Install' }
    Write-Host ("{0} - {1}: {2}" -f $prefix, $row.Tool, $row.Hint) -ForegroundColor $color
}
if ($pio -and -not $pioOnPath) {
    Write-Host ''
    Write-Host "pio was not on PATH; it now is for this terminal. For new terminals run" -ForegroundColor DarkGray
    Write-Host ".\scripts\powershell\Enable-OpenOSCShell.ps1 there, or once with -Persist." -ForegroundColor DarkGray
}

$missing = @($rows | Where-Object { $_.Need -eq 'required' -and -not $_.Found })
if ($missing.Count) {
    Write-Host ''
    Write-Host "Missing: $($missing.Tool -join ', ')" -ForegroundColor Red
    exit 1
}
Write-Host ''
Write-Host 'Ready to build.' -ForegroundColor Green
exit 0
