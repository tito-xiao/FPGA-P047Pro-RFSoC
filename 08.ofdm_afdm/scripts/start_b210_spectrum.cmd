@echo off
setlocal EnableExtensions DisableDelayedExpansion
title B210 Spectrum
set "grBin=D:\XIAO\Software\GNURadio-3.7\bin"
if not exist "%grBin%\run_gr.bat" (
    echo GNU Radio launcher was not found at "%grBin%\run_gr.bat".
    pause
    exit /b 1
)

echo B210 RX2 spectrum viewer
echo Examples: 1000 MHz, 1 GHz, 1G, or 1e9 Hz. A plain 1000 means MHz.
echo Enter 5200 for the 5.2 GHz OFDM swept spectrum.
:askFrequency
set "B210_TUNE_INPUT="
set /p "B210_TUNE_INPUT=Center frequency (Enter alone to exit): "
if not defined B210_TUNE_INPUT exit /b 0

set "frequencyHz="
rem Parse the input as data. Only the validated integer is passed to GNU Radio.
for /f "delims=" %%F in ('powershell.exe -NoLogo -NoProfile -NonInteractive -Command ^
    "$pattern = '^\s*([0-9]+(?:\.[0-9]+)?(?:e[+-]?[0-9]+)?)\s*(GHz|MHz|Hz|G|M)?\s*$';" ^
    "if ($env:B210_TUNE_INPUT -notmatch $pattern) { exit 1 };" ^
    "$unit = $Matches[2]; $hz = 0.0; $culture = [Globalization.CultureInfo]::InvariantCulture;" ^
    "if (-not [double]::TryParse($Matches[1], [Globalization.NumberStyles]::Float, $culture, [ref]$hz)) { exit 1 };" ^
    "if ($unit -like 'G*') { $hz *= 1e9 } elseif ($unit -like 'M*' -or (-not $unit -and $hz -le 6000)) { $hz *= 1e6 };" ^
    "if ($hz -ge 50e6 -and $hz -le 6e9) { [long][math]::Round($hz) }"') do set "frequencyHz=%%F"
if not defined frequencyHz (
    echo Please enter a frequency between 50 MHz and 6 GHz.
    goto askFrequency
)

set "sweepScript=%~dp0b210_ofdm_sweep.py"
if not exist "%sweepScript%" set "sweepScript=%~dp0FPGA-P047Pro-RFSoC\08.ofdm_afdm\scripts\b210_ofdm_sweep.py"
pushd "%grBin%" || exit /b 1
if "%frequencyHz%"=="5200000000" if exist "%sweepScript%" goto ofdmSweep
echo Starting RX2 at %frequencyHz% Hz, 10 MS/s, 0 dB gain.
call run_gr.bat uhd_fft.py "--args=type=b200,serial=193958" "--freq=%frequencyHz%" "--samp-rate=10e6" "--antenna=RX2" "--gain=0"
goto viewerDone
:ofdmSweep
echo Starting 5150-5250 MHz RX2 sweep, 10 MS/s per tuning, 25 dB gain.
call run_gr.bat "%sweepScript%"
:viewerDone
set "launcherStatus=%errorlevel%"
popd
if not "%launcherStatus%"=="0" (
    echo Spectrum viewer exited with code %launcherStatus%.
    pause
)
exit /b %launcherStatus%
