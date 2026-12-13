<#
.SYNOPSIS
    Run the OpenOSC host unit tests (pio test) and, optionally, the sanitizer screen test in WSL.

.DESCRIPTION
    Suites (platformio.ini):
      Native     pio test -e native          decoders, DMM, settings logic, ... (board ZT703S)
      Zt706s     pio test -e native_zt706s   the board-dependent suites built for ZT706S
      Ui         pio test -e native_ui       Settings pages and text through LVGL, every language
    Each suite runs even if an earlier one fails. Needs a host g++ (Test-OpenOSCEnvironment.ps1).

    -UiScreens adds python3 scripts/test_ui_screens.py (CI's "main screens in every language" gate). It
    builds with AddressSanitizer, which MinGW does not ship, so it runs in WSL (python3 and g++ there).

.PARAMETER Suite
    One or more of Native, Zt706s, Ui, All (default All).

.PARAMETER Filter
    Only the test folders matching these patterns (pio test -f), e.g. test_wireless_glyph or "test_dmm_*".
    Without -Suite, test_ui_* patterns run in native_ui and the others in native.

.PARAMETER UiScreens
    Also run scripts/test_ui_screens.py in WSL.

.EXAMPLE
    .\scripts\powershell\Invoke-OpenOSCTests.ps1

.EXAMPLE
    .\scripts\powershell\Invoke-OpenOSCTests.ps1 -Suite Native -Filter test_wireless_glyph, test_dmm_continuity
#>
[CmdletBinding()]
param(
    [ValidateSet('Native', 'Zt706s', 'Ui', 'All')][string[]]$Suite = 'All',
    [string[]]$Filter = @(),
    [switch]$UiScreens
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'OpenOSC.psm1') -Force

$pio = Resolve-OpenOSCPio
if (-not $pio) { throw 'PlatformIO was not found. Run scripts\powershell\Test-OpenOSCEnvironment.ps1.' }
if (-not (Get-Command g++ -ErrorAction SilentlyContinue)) {
    throw 'No host g++ on PATH: the native tests compile with it. Run scripts\powershell\Test-OpenOSCEnvironment.ps1 -ForTests.'
}

# pio test passes a filter that matches no suite with "0 test cases": refuse a typo instead.
$suites = @(Get-ChildItem -Directory (Join-Path (Get-OpenOSCRoot) 'test') -Filter 'test_*' | ForEach-Object Name)
foreach ($pattern in $Filter) {
    if (-not ($suites | Where-Object { $_ -like $pattern })) {
        throw "No test suite matches '$pattern'. Suites: $($suites -join ', ')"
    }
}

$environments = [ordered]@{ Native = 'native'; Zt706s = 'native_zt706s'; Ui = 'native_ui' }
# pio test -f overrides an environment's own suite list, so a filtered run would run its suites in every
# environment. Without an explicit -Suite, a filter goes where its suites belong: test_ui_* to Ui, the
# rest to Native.
$plan = [ordered]@{}
if ($Filter.Count -and -not $PSBoundParameters.ContainsKey('Suite')) {
    $ui = @($Filter | Where-Object { $_ -like 'test_ui*' })
    $other = @($Filter | Where-Object { $_ -notlike 'test_ui*' })
    if ($other.Count) { $plan['Native'] = $other }
    if ($ui.Count) { $plan['Ui'] = $ui }
} else {
    foreach ($name in $environments.Keys) {
        if ($Suite -contains 'All' -or $Suite -contains $name) { $plan[$name] = $Filter }
    }
}
$results = [System.Collections.Generic.List[object]]::new()
foreach ($name in $plan.Keys) {
    $environment = $environments[$name]
    $arguments = @('test', '-e', $environment) + @($plan[$name] | ForEach-Object { '-f', $_ })
    $results.Add((Invoke-OpenOSCStep -Name "pio $($arguments -join ' ')" -Action { Invoke-OpenOSCNative -FilePath $pio -ArgumentList $arguments }))
}

if ($UiScreens) {
    $results.Add((Invoke-OpenOSCStep -Name 'UI screens in every language (WSL)' -Action {
        if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) { throw 'WSL is not installed (wsl --install -d Ubuntu).' }
        $root = Get-OpenOSCRoot
        $tools = ((& wsl.exe -e sh -c 'command -v python3 >/dev/null && command -v g++ >/dev/null && echo ok') -join '') -replace "`0", ''
        if ($tools.Trim() -ne 'ok') { throw 'WSL needs python3 and g++: run "sudo apt install -y python3 g++" in WSL.' }
        Invoke-OpenOSCNative -FilePath 'wsl.exe' -ArgumentList @('--cd', $root, 'python3', 'scripts/test_ui_screens.py')
    }))
}

if (-not (Write-OpenOSCSummary -Results $results -Title 'Tests')) { exit 1 }
