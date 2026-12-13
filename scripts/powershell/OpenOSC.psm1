# Shared helpers for the OpenOSC PowerShell build scripts (docs/BUILDING_WINDOWS.md).
# Works in Windows PowerShell 5.1 and PowerShell 7+.

Set-StrictMode -Version 3.0

# The CI pins this PlatformIO version (.github/workflows/build.yml); others usually work.
$script:CiPlatformIOVersion = '6.1.19'

# Each device's PlatformIO environments: Recovery (the .ZTK, step 1) and the firmware (the .OSC, step 2).
$script:Environments = [ordered]@{
    ZT703S = [ordered]@{ Recovery = 'recovery'; Firmware = 'firmware' }
    ZT706S = [ordered]@{ Recovery = 'zt706s_recovery'; Firmware = 'zt706s_firmware' }
}

function Get-OpenOSCRoot {
    <# The repository root: two folders above this module (scripts/powershell). #>
    (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}

function Get-OpenOSCVersion {
    (Get-Content -Raw (Join-Path (Get-OpenOSCRoot) 'VERSION')).Trim()
}

function Get-OpenOSCEnvironment {
    <# The PlatformIO environment names for the devices and images asked for. #>
    param(
        [ValidateSet('ZT703S', 'ZT706S', 'All')][string]$Device = 'All',
        [ValidateSet('Recovery', 'Firmware', 'All')][string]$Image = 'All'
    )
    foreach ($name in $script:Environments.Keys) {
        if ($Device -ne 'All' -and $Device -ne $name) { continue }
        foreach ($kind in $script:Environments[$name].Keys) {
            if ($Image -ne 'All' -and $Image -ne $kind) { continue }
            [pscustomobject]@{ Device = $name; Image = $kind; Name = $script:Environments[$name][$kind] }
        }
    }
}

function Get-OpenOSCLanguage {
    <# The language codes of locales/languages.json, English first. #>
    $file = Join-Path (Get-OpenOSCRoot) 'locales\languages.json'
    (Get-Content -Raw -Encoding UTF8 $file | ConvertFrom-Json).languages | ForEach-Object { $_.code }
}

function Resolve-OpenOSCPio {
    <#
    The pio executable: on PATH, or the one the PlatformIO IDE extension installs in
    %USERPROFILE%\.platformio\penv. Its folder is added to this session's PATH, because
    scripts/build_firmware.py runs "pio" by name. Returns $null when PlatformIO is not installed.
    #>
    $command = Get-Command pio -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
    $candidates = @(
        (Join-Path $env:USERPROFILE '.platformio\penv\Scripts\pio.exe'),
        (Join-Path $env:USERPROFILE '.platformio\penv\Scripts\platformio.exe')
    )
    if ($env:PLATFORMIO_CORE_DIR) { $candidates = @(Join-Path $env:PLATFORMIO_CORE_DIR 'penv\Scripts\pio.exe') + $candidates }
    foreach ($path in $candidates) {
        if (Test-Path $path) {
            $folder = Split-Path $path
            if (($env:PATH -split ';') -notcontains $folder) { $env:PATH = "$folder;$env:PATH" }
            return $path
        }
    }
    return $null
}

function Resolve-OpenOSCPython {
    <#
    A Python 3.10+ for the repository's scripts, as an array: the executable, then any fixed
    arguments ("py -3"). Returns $null when there is none. PlatformIO's own Python is the last resort.
    #>
    $ErrorActionPreference = 'Continue' # Probes: a failing candidate's stderr is not an error (5.1).
    $candidates = @(
        @('python'), @('python3'), @('py', '-3'),
        @(Join-Path $env:USERPROFILE '.platformio\penv\Scripts\python.exe')
    )
    foreach ($candidate in $candidates) {
        $exe = $candidate[0]
        if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { continue }
        $arguments = @($candidate | Select-Object -Skip 1)
        # The Microsoft Store stub "python" prints a message and fails: the version check skips it.
        # No double quotes in the code: Windows PowerShell 5.1 splits native arguments at them.
        $version = & $exe @arguments -c 'import sys; print(sys.version_info[0] * 100 + sys.version_info[1])' 2>$null
        if ($LASTEXITCODE -ne 0 -or -not ($version -as [int])) { continue }
        if ([int]$version -ge 310) { return , @($candidate) }
    }
    return $null
}

function Invoke-OpenOSCPython {
    <# Run a repository Python script (or -m module) from the root; throws on a non-zero exit. #>
    param([Parameter(Mandatory)][string[]]$Arguments)
    $python = Resolve-OpenOSCPython
    if (-not $python) { throw 'Python 3.10 or later was not found. Run scripts\powershell\Test-OpenOSCEnvironment.ps1.' }
    $exe = $python[0]
    $fixed = @($python | Select-Object -Skip 1)
    Invoke-OpenOSCNative -FilePath $exe -ArgumentList ($fixed + $Arguments)
}

function Invoke-OpenOSCNative {
    <# Run a program from the repository root and throw if it exits non-zero. #>
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @()
    )
    Push-Location (Get-OpenOSCRoot)
    try {
        Write-Host "> $(Split-Path -Leaf $FilePath) $($ArgumentList -join ' ')" -ForegroundColor DarkGray
        & $FilePath @ArgumentList
        if ($LASTEXITCODE -ne 0) { throw "$(Split-Path -Leaf $FilePath) $($ArgumentList -join ' ') exited with code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }
}

function Invoke-OpenOSCStep {
    <#
    Run one named step, time it, and return a result row (Step, Result, Seconds, Detail).
    A failing step is reported, not thrown, unless -Stop is given; the caller decides what to do next.
    #>
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Action,
        [switch]$Stop
    )
    Write-Host ''
    Write-Host "=== $Name" -ForegroundColor Cyan
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $result = 'Passed'; $detail = ''
    try {
        & $Action | Out-Host # Program output to the console, never into the result rows.
    } catch {
        $result = 'Failed'; $detail = $_.Exception.Message
        Write-Host "FAILED: $detail" -ForegroundColor Red
        if ($Stop) { throw }
    }
    $watch.Stop()
    [pscustomobject]@{ Step = $Name; Result = $result; Seconds = [math]::Round($watch.Elapsed.TotalSeconds, 1); Detail = $detail }
}

function Write-OpenOSCSummary {
    <# Print the step results and return $true when every step passed or was skipped. #>
    param([Parameter(Mandatory)][object[]]$Results, [string]$Title = 'Summary')
    Write-Host ''
    Write-Host "=== $Title" -ForegroundColor Cyan
    foreach ($row in $Results) {
        $color = switch ($row.Result) { 'Passed' { 'Green' } 'Skipped' { 'Yellow' } default { 'Red' } }
        $line = '{0,-8} {1,7:N1} s  {2}' -f $row.Result, $row.Seconds, $row.Step
        if ($row.Detail) { $line += "  ($($row.Detail))" }
        Write-Host $line -ForegroundColor $color
    }
    -not ($Results | Where-Object { $_.Result -eq 'Failed' })
}

function New-OpenOSCSkippedStep {
    param([Parameter(Mandatory)][string]$Name, [string]$Reason = '')
    Write-Host ''
    Write-Host "=== $Name (skipped: $Reason)" -ForegroundColor Yellow
    [pscustomobject]@{ Step = $Name; Result = 'Skipped'; Seconds = 0; Detail = $Reason }
}

Export-ModuleMember -Function Get-OpenOSCRoot, Get-OpenOSCVersion, Get-OpenOSCEnvironment, Get-OpenOSCLanguage,
    Resolve-OpenOSCPio, Resolve-OpenOSCPython, Invoke-OpenOSCPython, Invoke-OpenOSCNative, Invoke-OpenOSCStep,
    Write-OpenOSCSummary, New-OpenOSCSkippedStep -Variable CiPlatformIOVersion
