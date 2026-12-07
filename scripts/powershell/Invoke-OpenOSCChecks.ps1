<#
.SYNOPSIS
    Run the quick source checks CI runs before the tests: generated files and translations.

.DESCRIPTION
    Each check runs even if an earlier one fails; the summary lists them all. Exits 1 on a failure.
      Translations        python scripts/i18n.py check        (locales vs. text_id.hpp / catalog.cpp)
      Font coverage       python scripts/build_fonts.py --check
      Board config        python scripts/generate_board_config.py --check
      Status icons        python scripts/build_status_icons.py --check
      Python script tests python -m unittest discover -s scripts/tests
    Fix a stale generated file by running the same script without "check" / "--check", then commit it.

.EXAMPLE
    .\scripts\powershell\Invoke-OpenOSCChecks.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'OpenOSC.psm1') -Force

$checks = [ordered]@{
    'Translations (i18n.py check)'               = @('scripts/i18n.py', 'check')
    'Font coverage (build_fonts.py --check)'     = @('scripts/build_fonts.py', '--check')
    'Board config (generate_board_config.py)'    = @('scripts/generate_board_config.py', '--check')
    'Status icons (build_status_icons.py)'       = @('scripts/build_status_icons.py', '--check')
    'Python script tests (scripts/tests)'        = @('-m', 'unittest', 'discover', '-s', 'scripts/tests')
}
$results = foreach ($name in $checks.Keys) {
    $arguments = $checks[$name]
    Invoke-OpenOSCStep -Name $name -Action { Invoke-OpenOSCPython -Arguments $arguments }.GetNewClosure()
}
if (-not (Write-OpenOSCSummary -Results $results -Title 'Checks')) { exit 1 }
