<#
.SYNOPSIS
    Run what CI runs, in its order: environment, source checks, host tests, then the build.

.DESCRIPTION
    1. Test-OpenOSCEnvironment.ps1 -ForTests (unless -SkipTests)
    2. Invoke-OpenOSCChecks.ps1                (unless -SkipChecks)
    3. Invoke-OpenOSCTests.ps1 [-UiScreens]    (unless -SkipTests)
    4. Build-OpenOSC.ps1 (all four images), or -Release: every release asset
    A failed stage stops the run unless -KeepGoing. Exits 1 if any stage failed.

.EXAMPLE
    .\scripts\powershell\Invoke-OpenOSCPipeline.ps1

.EXAMPLE
    .\scripts\powershell\Invoke-OpenOSCPipeline.ps1 -SkipChecks -Device ZT703S

.EXAMPLE
    .\scripts\powershell\Invoke-OpenOSCPipeline.ps1 -UiScreens -Release
#>
[CmdletBinding()]
param(
    [switch]$SkipChecks,
    [switch]$SkipTests,
    [switch]$UiScreens,
    [ValidateSet('ZT703S', 'ZT706S', 'All')][string]$Device = 'All',
    [switch]$Release,
    [switch]$KeepGoing
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'OpenOSC.psm1') -Force

$stages = [System.Collections.Generic.List[object]]::new()
$stages.Add(@{ Name = 'Environment'; Script = 'Test-OpenOSCEnvironment.ps1'; Arguments = @{ ForTests = -not $SkipTests } })
if (-not $SkipChecks) { $stages.Add(@{ Name = 'Source checks'; Script = 'Invoke-OpenOSCChecks.ps1'; Arguments = @{} }) }
if (-not $SkipTests) { $stages.Add(@{ Name = 'Host tests'; Script = 'Invoke-OpenOSCTests.ps1'; Arguments = @{ UiScreens = $UiScreens } }) }
if ($Release) {
    if ($Device -ne 'All') { Write-Warning '-Release always builds both devices.' }
    $stages.Add(@{ Name = 'Release assets'; Script = 'Build-OpenOSC.ps1'; Arguments = @{ Release = $true } })
} else {
    $stages.Add(@{ Name = 'Build'; Script = 'Build-OpenOSC.ps1'; Arguments = @{ Device = $Device } })
}

$results = [System.Collections.Generic.List[object]]::new()
$stopped = $false
foreach ($stage in $stages) {
    if ($stopped) { $results.Add((New-OpenOSCSkippedStep -Name $stage.Name -Reason 'an earlier stage failed')); continue }
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $arguments = $stage.Arguments
    $global:LASTEXITCODE = 0
    $detail = ''
    try {
        & (Join-Path $PSScriptRoot $stage.Script) @arguments
        $passed = $LASTEXITCODE -eq 0
        if (-not $passed) { $detail = "exit code $LASTEXITCODE" }
    } catch {
        $passed = $false; $detail = $_.Exception.Message
        Write-Host "FAILED: $detail" -ForegroundColor Red
    }
    $watch.Stop()
    $results.Add([pscustomobject]@{ Step = $stage.Name; Result = $(if ($passed) { 'Passed' } else { 'Failed' })
                                    Seconds = [math]::Round($watch.Elapsed.TotalSeconds, 1); Detail = $detail })
    if (-not $passed -and -not $KeepGoing) { $stopped = $true }
}
if (-not (Write-OpenOSCSummary -Results $results -Title 'Pipeline')) { exit 1 }
