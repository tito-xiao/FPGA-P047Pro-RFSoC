[CmdletBinding()]
param(
    [string]$Project = $PSScriptRoot,
    [string]$OutputDirectory = (Join-Path $Project ('captures/' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))),
    [string]$Vivado = 'D:/XIAO/Software/Xilinx/Vivado/2023.1/bin/vivado.bat',
    [string]$Xsct = 'D:/XIAO/Software/Xilinx/Vitis/2023.1/bin/xsct.bat',
    [string]$Python = $env:P047_PYTHON
)
$ErrorActionPreference = 'Stop'
$Project = (Resolve-Path -LiteralPath $Project).Path
$savedPython = Join-Path $Project 'python.path'
if (!$Python -and (Test-Path -LiteralPath $savedPython)) {
    $candidate = (Get-Content -LiteralPath $savedPython -TotalCount 1).Trim()
    if ([IO.File]::Exists($candidate)) { $Python = $candidate }
}
if (!$Python) { $Python = 'python' }
& $Python -c "import numpy"
if ($LASTEXITCODE -ne 0) { throw 'Pass -Python with the path to a Python installation containing NumPy.' }
$out = [IO.Directory]::CreateDirectory($OutputDirectory).FullName
$control = Join-Path $Project 'control.tcl'

function Set-BoardState([string]$Action) {
    $log = Join-Path $out ($Action + '.log')
    & $Xsct $control $Action $Project 2>&1 | Tee-Object -FilePath $log
    $mark = 'P047 5200 ' + $Action.ToUpperInvariant() + ' PASSED'
    if ($LASTEXITCODE -ne 0 -or !(Select-String -LiteralPath $log -SimpleMatch $mark -Quiet)) {
        throw "XSCT $Action failed. See $log"
    }
}
function Get-IlaCapture([string]$Mode, [string]$Mark) {
    $log = Join-Path $out ('capture_' + $Mode + '.log')
    & $Vivado -mode batch -nojournal -log $log -source (Join-Path $Project 'capture.tcl') -tclargs $out $Mode
    if ($LASTEXITCODE -ne 0 -or !(Select-String -LiteralPath $log -SimpleMatch $Mark -Quiet)) {
        throw "ILA $Mode failed. See $log"
    }
}

Push-Location -LiteralPath $out
try {
    & (Join-Path $Project 'configure.ps1') -Project $Project -OutputDirectory $out -Xsct $Xsct
    Copy-Item -LiteralPath (Join-Path $Project 'tx.json') -Destination $out
    foreach ($file in 'show_rx_spectrum.m','view_rx.tcl','rx_iq.wcfg') {
        Copy-Item -LiteralPath (Join-Path $Project $file) -Destination $out
    }
    Get-IlaCapture 'off' 'P047 TX OFF CAPTURE SAVED'
    try {
        Set-BoardState 'start'
        Get-IlaCapture 'on' 'P047 OFDM CAPTURES SAVED'
    } finally {
        Set-BoardState 'stop'
        Set-BoardState 'readback'
    }
    & $Python (Join-Path $Project 'check_capture.py') $out --project $Project
    if ($LASTEXITCODE -ne 0) { throw "Capture verification failed. See $out" }
    $exe = & $Python -c "import sys; print(sys.executable)"
    [IO.File]::WriteAllText($savedPython, $exe.Trim())
} finally {
    Pop-Location
}
