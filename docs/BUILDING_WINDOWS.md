# Building OpenOSC on Windows from the command line

This runbook takes a Windows computer from nothing to tested, installable OpenOSC images, using
PowerShell. It runs the same checks, tests and builds as CI (`.github/workflows/build.yml`), in the
same order. The plain `pio` commands work on Linux and macOS too; the helper scripts in
[`scripts/powershell/`](../scripts/powershell/) are for Windows.

| Task | Helper script | Plain command |
| --- | --- | --- |
| Check the tools | `Test-OpenOSCEnvironment.ps1` | — |
| Put `pio` on PATH | `Enable-OpenOSCShell.ps1` | — |
| Source checks | `Invoke-OpenOSCChecks.ps1` | `python scripts/i18n.py check`, ... (step 3) |
| Host tests | `Invoke-OpenOSCTests.ps1` | `pio test -e native` / `native_zt706s` / `native_ui` |
| Build the images | `Build-OpenOSC.ps1` | `pio run` |
| Release assets | `Build-OpenOSC.ps1 -Release` | `python scripts/build_firmware.py` |
| Everything, in CI's order | `Invoke-OpenOSCPipeline.ps1` | — |

Run every command from the repository root. Each script has full help:
`Get-Help .\scripts\powershell\Build-OpenOSC.ps1 -Detailed`.

## 1. Install the tools (once)

| Tool | Needed for | Install |
| --- | --- | --- |
| Git | the sources | `winget install Git.Git` |
| Python 3.10 or later (CI: 3.12) | the repository scripts | `winget install Python.Python.3.12`, or python.org with **Add to PATH** ticked |
| PlatformIO Core (CI: 6.1.19) | building and testing | `python -m pip install platformio==6.1.19`, or the **PlatformIO IDE** extension in VS Code |
| A host C++ compiler (g++) | the host tests only | `winget install BrechtSanders.WinLibs.POSIX.UCRT` |
| WSL with `python3` and `g++` | the UI screens test only (optional) | `wsl --install -d Ubuntu`, then in WSL: `sudo apt install -y python3 g++` |

You do not install the ARM toolchain or the ST platform yourself: `platformio.ini` pins them and the
first `pio run` downloads them into `%USERPROFILE%\.platformio`.

Open a **new** terminal after installing, so it sees the updated PATH. If Windows refuses to run the
scripts ("running scripts is disabled on this system"), allow local scripts for your account once:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

## 2. Check the computer

```powershell
.\scripts\powershell\Test-OpenOSCEnvironment.ps1 -ForTests
```

The script lists each tool, its version and where it was found, prints an install hint for anything
missing, and exits 1 if a required tool is missing. Without `-ForTests`, a missing g++ is not an error,
because building the firmware does not need it.

**`pio` is not recognized.** The VS Code extension installs PlatformIO in
`%USERPROFILE%\.platformio\penv\Scripts` but does not add it to PATH. The helper scripts find it on their
own. To use plain `pio` in a terminal:

```powershell
.\scripts\powershell\Enable-OpenOSCShell.ps1            # this terminal only
.\scripts\powershell\Enable-OpenOSCShell.ps1 -Persist   # also every new terminal (user PATH)
```

## 3. Run the source checks

```powershell
.\scripts\powershell\Invoke-OpenOSCChecks.ps1
```

These checks take a few seconds and find a stale generated file before a long build does:

| Check | Command | If it fails |
| --- | --- | --- |
| Translations | `python scripts/i18n.py check` | Every language is marked complete: add the missing string to each `locales/*.json`. Then run `python scripts/i18n.py generate` and commit `text_id.hpp` and `catalog.cpp`. [Translating](TRANSLATING.md) |
| Font coverage | `python scripts/build_fonts.py --check` | A text uses a character the fonts lack. Run `python scripts/build_fonts.py` (needs network), or choose characters the fonts already have. |
| Board config | `python scripts/generate_board_config.py --check` | `config/boards/*.json` changed: run `python scripts/generate_board_config.py`. |
| Status icons | `python scripts/build_status_icons.py --check` | Run `python scripts/build_status_icons.py` to rewrite `src/ui/components/status_icons.inc`. |
| Script tests | `python -m unittest discover -s scripts/tests` | A Python build script changed behaviour: see the failing test. |

Every check runs, even after one fails, and the summary lists them all.

## 4. Run the host tests

```powershell
.\scripts\powershell\Invoke-OpenOSCTests.ps1
```

| Suite | Environment | Covers | Time (warm) |
| --- | --- | --- | --- |
| `Native` | `pio test -e native` | decoders, DMM, settings logic, wireless glyph and more, for ZT703S | ~45 s |
| `Zt706s` | `pio test -e native_zt706s` | the board-dependent suites, built for ZT706S | ~10 s |
| `Ui` | `pio test -e native_ui` | Settings pages and text through LVGL, in every language | ~50 s |

To run only part of the tests:

```powershell
.\scripts\powershell\Invoke-OpenOSCTests.ps1 -Suite Native
.\scripts\powershell\Invoke-OpenOSCTests.ps1 -Filter test_wireless_glyph, "test_dmm_*"
.\scripts\powershell\Invoke-OpenOSCTests.ps1 -Filter test_ui_settings_pages
```

`pio test -f` overrides an environment's own list of suites, so a filtered suite would otherwise run in
every environment. Without `-Suite`, the script runs `test_ui_*` patterns in `native_ui` and all other
patterns in `native`. A pattern that matches no folder in `test/` is an error: with a typo, plain
`pio test` would report "0 test cases" and pass.

**UI screens test (optional).** CI also runs `python scripts/test_ui_screens.py`. It draws the main
screens in every language under AddressSanitizer. MinGW does not include the sanitizer libraries (the
link fails with `cannot find -lubsan`), so on Windows this test runs in WSL:

```powershell
.\scripts\powershell\Invoke-OpenOSCTests.ps1 -UiScreens
```

## 5. Build the images

```powershell
.\scripts\powershell\Build-OpenOSC.ps1
```

This runs `pio run` for all four environments and then lists each output file with its size and
SHA-256. The version comes from [`VERSION`](../VERSION). A cold build downloads the ST platform and
the toolchain first. A warm build of all four takes about 2.5 minutes, most of it the two firmware
link steps.

| Device | Recovery (install first) | Firmware (install second) |
| --- | --- | --- |
| ZT703S | `.pio\build\recovery\OpenOSC-Recovery-ZT703S.ZTK` | `.pio\build\firmware\OpenOSC-Firmware-ZT703S.OSC` |
| ZT706S | `.pio\build\zt706s_recovery\OpenOSC-Recovery-ZT706S.ZTK` | `.pio\build\zt706s_firmware\OpenOSC-Firmware-ZT706S.OSC` |

Each folder also holds a `firmware.bin`. Install the images as the README describes in
[Installation](../README.md#installation).

To build part of the images, or a different variant:

```powershell
.\scripts\powershell\Build-OpenOSC.ps1 -Device ZT703S                    # pio run -e recovery -e firmware
.\scripts\powershell\Build-OpenOSC.ps1 -Device ZT706S -Image Firmware    # pio run -e zt706s_firmware
.\scripts\powershell\Build-OpenOSC.ps1 -Clean                            # pio run -t clean first
.\scripts\powershell\Build-OpenOSC.ps1 -Device ZT703S -Language de       # English + German only
```

`-Language` builds firmware with English plus one other language (`de`, `zh-CN`, `ru`, `es`, `uk`, `fr`),
like the release's localized packages. It writes to `.pio\build-<code>\` and leaves the all-language
build in `.pio\build\` unchanged. It changes only the firmware images; Recovery has no translations.

The PlatformIO equivalents are `pio run`, `pio run -e recovery -e firmware` and
`pio run -t clean -e firmware`. For a language build, set `$env:OPENOSC_RELEASE_LANGUAGE = 'de'` and a
separate `$env:PLATFORMIO_BUILD_DIR` before running `pio run`.

## 6. Stage the release assets (maintainers)

```powershell
.\scripts\powershell\Build-OpenOSC.ps1 -Release
```

This runs `python scripts/build_firmware.py`, as CI does. It builds every image, all six localized
firmware pairs and the ESP32-C3 companion, then stages them in `build\releases\v<VERSION>\assets\` with
a `SHA256SUMS` manifest. The first run also downloads the Espressif platform for the companion. Use
`-ReleaseDir <folder>` to stage the assets somewhere else.

To check the staged files against the manifest:

```powershell
$release = "build\releases\v$((Get-Content VERSION).Trim())"
Get-Content "$release\SHA256SUMS" | ForEach-Object {
    $hash, $name = $_ -split '\s+\*?', 2
    if ((Get-FileHash "$release\assets\$name").Hash -ne $hash.ToUpper()) { "MISMATCH $name" }
}
```

## 7. All of it at once

```powershell
.\scripts\powershell\Invoke-OpenOSCPipeline.ps1                  # environment, checks, tests, build
.\scripts\powershell\Invoke-OpenOSCPipeline.ps1 -UiScreens       # plus the WSL screens test
.\scripts\powershell\Invoke-OpenOSCPipeline.ps1 -SkipTests -Device ZT703S
.\scripts\powershell\Invoke-OpenOSCPipeline.ps1 -Release         # release assets instead of the build
```

A failed stage stops the run, unless `-KeepGoing` is given. The final summary shows each stage's result
and time, and the script exits 1 if any stage failed. Before a pull request, run it with no options:
it is the local equivalent of CI (see [Contributing](../CONTRIBUTING.md#pull-requests)).

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `pio : The term 'pio' is not recognized` | PlatformIO is not on PATH: `.\scripts\powershell\Enable-OpenOSCShell.ps1` (step 2). |
| `No host g++ on PATH` from the test script | Install WinLibs (step 1) and open a new terminal. Firmware builds do not need it. |
| `cannot find -lubsan` or `-lasan` | Sanitizer builds (`scripts/test_ui_screens.py`) do not work with MinGW: use `-UiScreens`, which runs in WSL. |
| `WSL needs python3 and g++` | In WSL: `sudo apt install -y python3 g++`. |
| `static assertion failed: Preferences grew: it sits on the stack` | A new setting made `Preferences` larger than 632 bytes on ARM. Put it in existing padding or narrow another field; the comments in `include/openosc/settings/preferences.hpp` say where the room is. Host builds do not have this check, so `pio run` finds it and the tests do not. |
| `i18n: ... generated files are stale` | `python scripts/i18n.py generate`, then commit the two generated files. |
| `differs from scripts/build_status_icons.py` | `python scripts/build_status_icons.py`, or change the icon in the script, not in the `.inc`. |
| `NameError: name 'Import' is not defined` from `scripts\build.py` | `build.py` is a PlatformIO extra script, not a standalone program: build with `pio run` or `Build-OpenOSC.ps1`. |
| `ValueError: '...\vendor\cmsis_dsp\Source\...' is not in the subpath of '...'` | Building through a junction or symlink (such as `C:\dev` pointing to `H:\dev`) with a `build.py` from before the fix. Update `scripts/build.py`, or build from the real path. |
| `lto-wrapper.exe: warning: using serial compilation of N LTRANS jobs` | Normal for the firmware link; not a project warning. |
| A build behaves oddly after switching branches | `.\scripts\powershell\Build-OpenOSC.ps1 -Clean`. |
| `running scripts is disabled on this system` | `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` (step 1), or `pwsh -ExecutionPolicy Bypass -File <script>`. |

## Script reference

| File | Purpose |
| --- | --- |
| `scripts/powershell/OpenOSC.psm1` | Shared helpers: find `pio` and Python, the environment table, step timing and summaries. |
| `Test-OpenOSCEnvironment.ps1` | Tool inventory with install hints; `-ForTests` also requires g++. |
| `Enable-OpenOSCShell.ps1` | Put `pio` on PATH for this terminal; `-Persist` for new terminals. |
| `Invoke-OpenOSCChecks.ps1` | The source checks (step 3). |
| `Invoke-OpenOSCTests.ps1` | `-Suite`, `-Filter`, `-UiScreens` (step 4). |
| `Build-OpenOSC.ps1` | `-Device`, `-Image`, `-Language`, `-Clean`, `-Jobs`, `-Release`, `-ReleaseDir` (steps 5–6). |
| `Invoke-OpenOSCPipeline.ps1` | Steps 2–5 or 6 in order: `-SkipChecks`, `-SkipTests`, `-UiScreens`, `-Device`, `-Release`, `-KeepGoing`. |

The scripts work in Windows PowerShell 5.1 and PowerShell 7. A script exits 0 on success and 1 on failure,
so you can chain it in other tooling.
