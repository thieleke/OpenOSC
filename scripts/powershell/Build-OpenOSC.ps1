<#
.SYNOPSIS
    Build the OpenOSC Recovery and firmware images (pio run) and list the files to install.

.DESCRIPTION
    Builds the PlatformIO environments for the devices and images asked for (ZT706S firmware by default):
      ZT703S  recovery         -> .pio\build\recovery\OpenOSC-Recovery-ZT703S.ZTK
              firmware         -> .pio\build\firmware\OpenOSC-Firmware-ZT703S.OSC
      ZT706S  zt706s_recovery  -> .pio\build\zt706s_recovery\OpenOSC-Recovery-ZT706S.ZTK
              zt706s_firmware  -> .pio\build\zt706s_firmware\OpenOSC-Firmware-ZT706S.OSC
    then prints each output file with its size and SHA-256. The version comes from VERSION.

    -Language builds English plus one other language (as the release's localized packages), into
    .pio\build-<code> so the all-language build in .pio\build is left as it is.

    -Release runs python scripts/build_firmware.py instead: the release assets (-Board's boards only, by
    default zt706s) with all localized packages and the ESP32-C3 companion in build\releases\v<VERSION>\
    with SHA256SUMS. It also builds the ESP32-C3 companion, whose first build downloads the Espressif
    platform.

.PARAMETER Device
    ZT706S (default), ZT703S or All.

.PARAMETER Image
    Firmware (default), Recovery or All.

.PARAMETER Language
    A language code from locales\languages.json other than en (de, zh-CN, ru, es, uk, fr): English plus it.

.PARAMETER Clean
    Remove the environments' build output first (pio run -t clean).

.PARAMETER Jobs
    Parallel compile jobs (pio run -j); default: PlatformIO's (the number of CPUs).

.PARAMETER Release
    Stage all release assets with scripts/build_firmware.py. -Board selects the STM32 board(s) of the
    release images (default: zt706s only); repeat it for more.

.PARAMETER ReleaseDir
    With -Release: stage here instead of build\releases\v<VERSION>.

.EXAMPLE
    .\scripts\powershell\Build-OpenOSC.ps1

.EXAMPLE
    .\scripts\powershell\Build-OpenOSC.ps1

.EXAMPLE
    .\scripts\powershell\Build-OpenOSC.ps1 -Release -Language de -Clean
#>
[CmdletBinding(DefaultParameterSetName = 'Build')]
param(
    [Parameter(ParameterSetName = 'Build')][ValidateSet('ZT703S', 'ZT706S', 'All')][string]$Device = 'ZT706S',
    [Parameter(ParameterSetName = 'Build')][ValidateSet('Recovery', 'Firmware', 'All')][string]$Image = 'Firmware',
    [Parameter(ParameterSetName = 'Build')][string]$Language,
    [Parameter(ParameterSetName = 'Build')][switch]$Clean,
    [Parameter(ParameterSetName = 'Build')][ValidateRange(1, 256)][int]$Jobs,
    [Parameter(ParameterSetName = 'Release', Mandatory)][switch]$Release,
    [Parameter(ParameterSetName = 'Release')][string]$ReleaseDir,
    [Parameter(ParameterSetName = 'Release')][ValidateSet('zt703s', 'zt706s')][string[]]$Board = @('zt706s')
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'OpenOSC.psm1') -Force

$root = Get-OpenOSCRoot
$version = Get-OpenOSCVersion
$pio = Resolve-OpenOSCPio # Also puts pio on PATH for build_firmware.py.
if (-not $pio) { throw 'PlatformIO was not found. Run scripts\powershell\Test-OpenOSCEnvironment.ps1.' }

if ($Release) {
    $arguments = @('scripts/build_firmware.py')
    foreach ($board in $Board) { $arguments += @('--board', $board) }
    if ($ReleaseDir) { $arguments += @('--release-dir', $ReleaseDir) }
    $step = Invoke-OpenOSCStep -Name "Release assets for v$version (build_firmware.py)" -Action { Invoke-OpenOSCPython -Arguments $arguments }
    $ok = Write-OpenOSCSummary -Results @($step) -Title 'Release'
    if (-not $ok) { exit 1 }
    $staged = if ($ReleaseDir) { $ReleaseDir } else { Join-Path $root "build\releases\v$version" }
    Write-Host "Staged in $staged (checksums in SHA256SUMS)." -ForegroundColor Green
    exit 0
}

$environments = @(Get-OpenOSCEnvironment -Device $Device -Image $Image)
$buildRoot = Join-Path $root '.pio\build'
$previousBuildDir = $env:PLATFORMIO_BUILD_DIR
$previousLanguage = $env:OPENOSC_RELEASE_LANGUAGE
if ($Language) {
    $codes = @(Get-OpenOSCLanguage | Where-Object { $_ -ne 'en' })
    if ($codes -notcontains $Language) { throw "Unknown language '$Language'. Use one of: $($codes -join ', ')." }
    if (-not ($environments | Where-Object Image -eq 'Firmware')) { Write-Warning '-Language changes only the firmware images.' }
    $buildRoot = Join-Path $root ".pio\build-$Language"
    $env:PLATFORMIO_BUILD_DIR = $buildRoot
    $env:OPENOSC_RELEASE_LANGUAGE = $Language
} elseif ($env:PLATFORMIO_BUILD_DIR) {
    $buildRoot = $env:PLATFORMIO_BUILD_DIR # The caller's own build folder.
}

$results = [System.Collections.Generic.List[object]]::new()
try {
    $environmentArguments = @($environments | ForEach-Object { '-e', $_.Name })
    if ($Clean) {
        $results.Add((Invoke-OpenOSCStep -Name 'Clean' -Action {
            Invoke-OpenOSCNative -FilePath $pio -ArgumentList (@('run', '-t', 'clean') + $environmentArguments)
        }))
    }
    $runArguments = @('run') + $environmentArguments
    if ($Jobs) { $runArguments += @('-j', "$Jobs") }
    $label = ($environments.Name -join ', ') + $(if ($Language) { " (English + $Language)" })
    $results.Add((Invoke-OpenOSCStep -Name "Build v$version`: $label" -Action { Invoke-OpenOSCNative -FilePath $pio -ArgumentList $runArguments }))
} finally {
    $env:PLATFORMIO_BUILD_DIR = $previousBuildDir
    $env:OPENOSC_RELEASE_LANGUAGE = $previousLanguage
}

$ok = Write-OpenOSCSummary -Results $results -Title 'Build'
if (-not $ok) { exit 1 }

# What to install: the .ZTK (Recovery, step 1), the .OSC (firmware, step 2) and each firmware.bin.
$files = foreach ($environment in $environments) {
    $folder = Join-Path $buildRoot $environment.Name
    Get-ChildItem -Path $folder -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.ZTK', '.OSC', '.FNT' -or $_.Name -eq 'firmware.bin' } |
        ForEach-Object {
            [pscustomobject]@{
                Device = $environment.Device
                Image  = $environment.Image
                File   = $_.FullName.Substring($root.Length + 1)
                KiB    = [math]::Round($_.Length / 1KB, 1)
                SHA256 = (Get-FileHash -Algorithm SHA256 $_.FullName).Hash.Substring(0, 16).ToLowerInvariant() + '...'
            }
        }
}
Write-Host ''
Write-Host "=== Output (v$version)" -ForegroundColor Cyan
$files | Sort-Object Device, Image, File | Format-Table -AutoSize | Out-Host
