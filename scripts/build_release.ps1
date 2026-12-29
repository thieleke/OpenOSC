<#
.SYNOPSIS
    Build OpenOSC release firmware on Windows and stage it under build\releases.

.DESCRIPTION
    With no arguments this builds the English ZT-706S release only
    (zt706s_recovery and zt706s_firmware) and stages the packaged
    OpenOSC-Recovery-ZT706S-v<version>.ZTK and
    OpenOSC-Firmware-ZT706S-v<version>.OSC files, plus a SHA256SUMS
    manifest, in build\releases\v<version>\assets.

    Use -Board and -Language to build a single board/language pair, or
    -All to run the full release build (both STM32 boards in every
    language, plus the Wireless Module images) through
    scripts\build_firmware.py. -Esp32Only builds just the Wireless
    Module images through the same Python script.

    Selective builds use an isolated PLATFORMIO_BUILD_DIR under build\
    (like scripts\build_firmware.py) so release objects never mix with
    a normal .pio\build, and set OPENOSC_RELEASE_LANGUAGE so the
    firmware image contains English plus the requested language.
    Non-English firmware is staged with an -en-<language> suffix,
    matching the full release layout.

.PARAMETER Board
    Board to build: zt703s or zt706s. Default: zt706s.

.PARAMETER Language
    Language code from locales\languages.json (for example en, de,
    zh-CN). Default: en. English builds stage the plain -v<version>
    firmware name; other languages stage -v<version>-en-<language>.

.PARAMETER FirmwareOnly
    Build only the firmware environment, not recovery.

.PARAMETER RecoveryOnly
    Build only the recovery environment, not firmware.

.PARAMETER All
    Run the full release build via scripts\build_firmware.py: both
    STM32 boards in every language plus both Wireless Module targets.
    Ignores -Board, -Language, -FirmwareOnly and -RecoveryOnly.

.PARAMETER Esp32Only
    Build only the Wireless Module (ESP32-C3 / ESP32-S3) images via
    scripts\build_firmware.py --esp32-only, staged into the release
    directory. Ignores -Board, -Language, -FirmwareOnly and
    -RecoveryOnly.

.PARAMETER Panel
    With -Esp32Only, include the OpenOSC Panel bundle in the Wireless
    Module images.

.PARAMETER PanelTag
    With -Panel, fetch a specific OpenOSC Panel release tag (for
    example v0.31.0) instead of the latest.

.PARAMETER ReleaseDir
    Directory to stage release assets in. Default:
    build\releases\v<version> (read from the VERSION file).

.PARAMETER Python
    Python executable to use for scripts\build_firmware.py.
    Default: python (falls back to py -3 when python is not found).

.PARAMETER KeepBuildDir
    Keep the isolated PLATFORMIO_BUILD_DIR under build\ after a
    selective build, for debugging. It is removed by default.

.PARAMETER DryRun
    Print the commands that would run without building or staging
    anything.

.EXAMPLE
    .\scripts\build_release.ps1
    English ZT-706S release into build\releases\v<version>\assets.

.EXAMPLE
    .\scripts\build_release.ps1 -Board zt703s -Language de
    German (English + de) ZT-703S recovery and firmware.

.EXAMPLE
    .\scripts\build_release.ps1 -All
    Full release: both boards, every language, Wireless Module images.

.EXAMPLE
    .\scripts\build_release.ps1 -Esp32Only -Panel
    Wireless Module images with the OpenOSC Panel bundle.

.NOTES
    Requires Python on PATH and PlatformIO, either as the pio
    executable or as the platformio Python module. Run from anywhere;
    the repository root is derived from this script's location.
#>
[CmdletBinding()]
param(
    [ValidateSet('zt703s', 'zt706s')]
    [string]$Board = 'zt706s',

    [string]$Language = 'en',

    [switch]$FirmwareOnly,
    [switch]$RecoveryOnly,
    [switch]$All,
    [switch]$Esp32Only,
    [switch]$Panel,
    [string]$PanelTag,
    [string]$ReleaseDir,
    [string]$Python,
    [switch]$KeepBuildDir,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$VersionFile = Join-Path $Root 'VERSION'
$BuildFirmware = Join-Path $Root 'scripts\build_firmware.py'
$LanguagesFile = Join-Path $Root 'locales\languages.json'

function Fail([string]$Message) {
    throw $Message
}

function Invoke-Checked {
    param(
        [string[]]$Command,
        [string[]]$Arguments,
        [string]$Description
    )
    $FullCommand = @($Command) + @($Arguments)
    Write-Host "==> $Description"
    Write-Host "    $($FullCommand -join ' ')"
    if ($DryRun) { return }
    & $FullCommand[0] @($FullCommand[1..($FullCommand.Count - 1)])
    if ($LASTEXITCODE -ne 0) {
        Fail "$Description failed with exit code $LASTEXITCODE."
    }
}

function Resolve-Python {
    if ($Python) {
        if (-not (Get-Command $Python -ErrorAction SilentlyContinue)) {
            Fail "Python executable '$Python' was not found on PATH."
        }
        return @($Python)
    }
    if (Get-Command python -ErrorAction SilentlyContinue) { return @('python') }
    if (Get-Command py -ErrorAction SilentlyContinue) { return @('py', '-3') }
    Fail 'Python was not found on PATH. Install Python 3 and retry.'
}

function Require-Command([string]$Name, [string]$Hint) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        Fail "$Name was not found on PATH. $Hint"
    }
}

function Resolve-Pio {
    # Prefer the pio executable; fall back to the PlatformIO Python module,
    # which is how many Windows installs expose it.
    if (Get-Command pio -ErrorAction SilentlyContinue) { return @('pio') }
    $PythonCommand = Resolve-Python
    return @($PythonCommand) + @('-m', 'platformio')
}

# --- Validate inputs -------------------------------------------------------

if ($FirmwareOnly -and $RecoveryOnly) {
    Fail '-FirmwareOnly and -RecoveryOnly cannot be used together.'
}
if ($All -and $Esp32Only) {
    Fail '-All and -Esp32Only cannot be used together.'
}
if ($PanelTag -and -not $Panel) {
    Fail '-PanelTag requires -Panel.'
}
if ($PanelTag -and $PanelTag -notmatch '^v\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') {
    Fail "-PanelTag must be a release tag such as v0.31.0 (got '$PanelTag')."
}
if (-not (Test-Path -LiteralPath $VersionFile -PathType Leaf)) {
    Fail "VERSION file not found at $VersionFile."
}
$Version = (Get-Content -LiteralPath $VersionFile -Raw).Trim()
if ($Version -notmatch '^\d+\.\d+\.\d+$') {
    Fail "VERSION must have the form MAJOR.MINOR.PATCH (got '$Version')."
}

$DefaultReleaseDir = Join-Path $Root "build\releases\v$Version"
if (-not $ReleaseDir) { $ReleaseDir = $DefaultReleaseDir }
$ReleaseDir = [System.IO.Path]::GetFullPath($ReleaseDir)
$AssetsDir = Join-Path $ReleaseDir 'assets'

# --- Full / ESP32-only builds delegate to the Python packager --------------

if ($All -or $Esp32Only) {
    $PythonCommand = Resolve-Python
    $Arguments = @($BuildFirmware)
    if ($Esp32Only) {
        $Arguments += '--esp32-only'
        # Without --release-dir the Python script builds but stages nothing.
        $Arguments += @('--release-dir', $ReleaseDir)
    }
    if ($PSBoundParameters.ContainsKey('ReleaseDir') -and -not $Esp32Only) {
        $Arguments += @('--release-dir', $ReleaseDir)
    }
    if ($Panel) { $Arguments += '--panel' }
    if ($PanelTag) { $Arguments += @('--panel-tag', $PanelTag) }

    if ($DryRun) {
        Write-Host "==> Full release build (scripts\build_firmware.py)"
        Write-Host "    $($PythonCommand -join ' ') $($Arguments -join ' ')"
        Write-Host "    Staging: $AssetsDir"
        return
    }
    Push-Location $Root
    try {
        Invoke-Checked -Command $PythonCommand -Arguments $Arguments `
            -Description $(if ($Esp32Only) { 'Wireless Module release build' } else { 'Full release build' })
    } finally {
        Pop-Location
    }
    Write-Host ''
    Write-Host "Release staged in $AssetsDir"
    Write-Host "Checksums: $(Join-Path $ReleaseDir 'SHA256SUMS')"
    return
}

# --- Selective STM32 build -------------------------------------------------

if (-not (Test-Path -LiteralPath $LanguagesFile -PathType Leaf)) {
    Fail "Language registry not found at $LanguagesFile."
}
$Registry = Get-Content -LiteralPath $LanguagesFile -Raw | ConvertFrom-Json
$Codes = @($Registry.languages | ForEach-Object { $_.code })
$Canonical = $Codes | Where-Object { $_ -ieq $Language } | Select-Object -First 1
if (-not $Canonical) {
    Fail "Unknown language '$Language'. Expected one of: $($Codes -join ', ')"
}
$Language = $Canonical

$BoardName = $Board.ToUpperInvariant()  # zt706s -> ZT706S
$RecoveryEnv = if ($Board -eq 'zt703s') { 'recovery' } else { 'zt706s_recovery' }
$FirmwareEnv = if ($Board -eq 'zt703s') { 'firmware' } else { 'zt706s_firmware' }

$Environments = @()
if (-not $FirmwareOnly) { $Environments += $RecoveryEnv }
if (-not $RecoveryOnly) { $Environments += $FirmwareEnv }

# Packaged names produced by the PlatformIO post-actions (scripts\build.py):
# recovery -> OpenOSC-Recovery-ZT<model>.ZTK, firmware -> OpenOSC-Firmware-<board>.OSC.
$RecoverySource = "OpenOSC-Recovery-$BoardName.ZTK"
$FirmwareSource = "OpenOSC-Firmware-$BoardName.OSC"
$RecoveryTarget = "$([System.IO.Path]::GetFileNameWithoutExtension($RecoverySource))-v$Version.ZTK"
if ($Language -eq 'en') {
    $FirmwareTarget = "$([System.IO.Path]::GetFileNameWithoutExtension($FirmwareSource))-v$Version.OSC"
} else {
    $FirmwareTarget = "$([System.IO.Path]::GetFileNameWithoutExtension($FirmwareSource))-v$Version-en-$Language.OSC"
}

$BuildDir = Join-Path $Root "build\stm32-release-$([System.Guid]::NewGuid().ToString('N'))"

if ($DryRun) {
    Write-Host "==> Selective release build: $BoardName, language $Language"
    Write-Host "    PLATFORMIO_BUILD_DIR=$BuildDir"
    Write-Host "    OPENOSC_RELEASE_LANGUAGE=$Language"
    Write-Host "    pio run $(@($Environments | ForEach-Object { "-e $_" }) -join ' ')"
    Write-Host "    Staging: $AssetsDir"
    if (-not $FirmwareOnly) { Write-Host "      $RecoverySource -> $RecoveryTarget" }
    if (-not $RecoveryOnly) { Write-Host "      $FirmwareSource -> $FirmwareTarget" }
    return
}

$PioCommand = Resolve-Pio

$SavedBuildDir = $env:PLATFORMIO_BUILD_DIR
$SavedLanguage = $env:OPENOSC_RELEASE_LANGUAGE
try {
    $env:PLATFORMIO_BUILD_DIR = $BuildDir
    $env:OPENOSC_RELEASE_LANGUAGE = $Language
    Push-Location $Root
    try {
        $PioArguments = @('run')
        foreach ($Env in $Environments) { $PioArguments += @('-e', $Env) }
        Invoke-Checked -Command $PioCommand -Arguments $PioArguments `
            -Description "Building $BoardName ($Language): $($Environments -join ', ')"
    } finally {
        Pop-Location
    }

    # Collect the packaged artifacts, failing loudly if a post-action did not run.
    $Staged = @()
    if (-not $FirmwareOnly) {
        $Source = Join-Path $BuildDir "$RecoveryEnv\$RecoverySource"
        if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) {
            Fail "Recovery package not found at $Source. Did the pio post-action run?"
        }
        $Staged += @{ Source = $Source; Target = $RecoveryTarget }
    }
    if (-not $RecoveryOnly) {
        $Source = Join-Path $BuildDir "$FirmwareEnv\$FirmwareSource"
        if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) {
            Fail "Firmware package not found at $Source. Did the pio post-action run?"
        }
        $Staged += @{ Source = $Source; Target = $FirmwareTarget }
    }

    New-Item -ItemType Directory -Path $AssetsDir -Force | Out-Null
    foreach ($Item in $Staged) {
        $Destination = Join-Path $AssetsDir $Item.Target
        Copy-Item -LiteralPath $Item.Source -Destination $Destination -Force
        Write-Host "Staged $Destination ($((Get-Item -LiteralPath $Destination).Length) bytes)"
    }

    # Regenerate the manifest from everything currently in assets, so a
    # selective build never drops entries staged by an earlier build.
    $Manifest = foreach ($File in (Get-ChildItem -LiteralPath $AssetsDir -File | Sort-Object Name)) {
        $Hash = (Get-FileHash -LiteralPath $File.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        "$Hash  $($File.Name)"
    }
    $ManifestPath = Join-Path $ReleaseDir 'SHA256SUMS'
    [System.IO.File]::WriteAllText($ManifestPath, ($Manifest -join "`n") + "`n", [System.Text.Encoding]::ASCII)
    Write-Host "Checksums: $ManifestPath"
} finally {
    $env:PLATFORMIO_BUILD_DIR = $SavedBuildDir
    $env:OPENOSC_RELEASE_LANGUAGE = $SavedLanguage
    if (-not $KeepBuildDir -and (Test-Path -LiteralPath $BuildDir)) {
        Remove-Item -LiteralPath $BuildDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-Host "Release staged in $AssetsDir"
