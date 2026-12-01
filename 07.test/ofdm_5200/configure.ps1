[CmdletBinding()]
param(
    [string]$Project = $PSScriptRoot,
    [string]$OutputDirectory = (Join-Path $Project ('captures/' + (Get-Date -Format 'yyyyMMdd_HHmmssfff'))),
    [string]$Port = 'COM3',
    [string]$Xsct = 'D:/XIAO/Software/Xilinx/Vitis/2023.1/bin/xsct.bat'
)
$ErrorActionPreference = 'Stop'
$Project = (Resolve-Path -LiteralPath $Project).Path
$output = [IO.Directory]::CreateDirectory($OutputDirectory).FullName
$serialDone = Join-Path $output 'uart_done'
if ((Test-Path $serialDone) -or (Test-Path (Join-Path $output 'configure.log'))) {
    throw "Use a fresh output directory for this capture: $output"
}
$serial = Start-Job -ArgumentList $Port,$output -ScriptBlock {
    param($portName,$directory)
    $uart = [IO.Ports.SerialPort]::new($portName,115200,'None',8,'One')
    $log = Join-Path $directory 'uart.log'
    try {
        $uart.Open()
        $uart.DiscardInBuffer()
        [IO.File]::WriteAllText((Join-Path $directory 'uart_ready'),'')
        while (![IO.File]::Exists((Join-Path $directory 'uart_done'))) {
            $s = $uart.ReadExisting()
            if ($s) { [IO.File]::AppendAllText($log,$s) }
            Start-Sleep -Milliseconds 30
        }
        [IO.File]::AppendAllText($log,$uart.ReadExisting())
    } catch {
        [IO.File]::WriteAllText((Join-Path $directory 'uart_unavailable.txt'),$_.Exception.Message)
    } finally { $uart.Dispose() }
}
Push-Location -LiteralPath $output
try {
    for ($i=0; $i -lt 80 -and !(Test-Path './uart_ready') -and !(Test-Path './uart_unavailable.txt'); $i++) {
        Start-Sleep -Milliseconds 50
    }
    & $Xsct (Join-Path $PSScriptRoot 'control.tcl') configure $Project 2>&1 | Tee-Object -FilePath 'configure.log'
    if ($LASTEXITCODE -ne 0 -or !(Select-String -SimpleMatch 'P047 5200 CONFIGURE PASSED' -Quiet -LiteralPath 'configure.log')) {
        throw "Board configuration failed. See $output/configure.log"
    }
} finally {
    Pop-Location
    [IO.File]::WriteAllText($serialDone,'')
    Wait-Job $serial -Timeout 5 | Out-Null
    Remove-Job $serial -Force
}
