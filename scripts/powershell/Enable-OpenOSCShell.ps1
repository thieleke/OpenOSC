<#
.SYNOPSIS
    Put PlatformIO's pio on this terminal's PATH, so plain "pio run" and "pio test" work.

.DESCRIPTION
    The PlatformIO IDE extension installs pio in %USERPROFILE%\.platformio\penv\Scripts without adding
    it to PATH. This adds that folder to the PATH of the current PowerShell session only (a new terminal
    starts without it); nothing is changed permanently. Use -Persist to add it to your user PATH for
    new terminals. The other scripts in this folder find pio on their own.

.PARAMETER Persist
    Also add the folder to the user PATH (HKCU), for terminals opened from now on.

.EXAMPLE
    .\scripts\powershell\Enable-OpenOSCShell.ps1
    pio run -e firmware
#>
[CmdletBinding()]
param([switch]$Persist)

Import-Module (Join-Path $PSScriptRoot 'OpenOSC.psm1') -Force
$pio = Resolve-OpenOSCPio
if (-not $pio) {
    Write-Host 'PlatformIO was not found. Run .\scripts\powershell\Test-OpenOSCEnvironment.ps1 for install hints.' -ForegroundColor Red
    exit 1
}
Write-Host "pio is available in this terminal: $pio" -ForegroundColor Green
if ($Persist) {
    $folder = Split-Path $pio
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ((($user -split ';') | Where-Object { $_ }) -notcontains $folder) {
        [Environment]::SetEnvironmentVariable('Path', ($(if ($user) { "$user;" }) + $folder), 'User')
        Write-Host "Added $folder to your user PATH (new terminals)." -ForegroundColor Green
    } else {
        Write-Host "$folder is already on your user PATH." -ForegroundColor DarkGray
    }
}
