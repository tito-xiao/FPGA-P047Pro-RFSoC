# Configure the known OFDM bitstream with TX disabled and save XSCT/UART evidence.
[CmdletBinding()]
param([string]$Port = 'COM3')
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$profile = Join-Path $repo 'artifacts/p047_ofdm_07test_20261126/profile_5200'
$bitstream = Join-Path $repo '../07.test/ofdm_1000/ofdm_1000.bit'
$firmware = Join-Path $profile 'p047_ofdm_5200_muted.elf'
$xsct = 'D:/XIAO/Software/Xilinx/Vitis/2023.1/bin/xsct.bat'
if ((Get-FileHash -LiteralPath $bitstream).Hash -ne '9B0E072725299CF398F3B14DDFE2EFE6C1B213D3941E7469CBEBB6EDEF4EBE73') {
    throw 'Unexpected bitstream for the 5.2 GHz profile'
}
$run = Join-Path $profile ('muted_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
New-Item -ItemType Directory -Path $run -ErrorAction Stop | Out-Null
Get-FileHash -LiteralPath $bitstream,$firmware | Select-Object Path,Hash |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'hashes.json') -Encoding utf8
$serial = Start-Job -ArgumentList $run,$Port -ScriptBlock {
    param($directory,$portName)
    $p = [IO.Ports.SerialPort]::new($portName,115200,'None',8,'One')
    $log = Join-Path $directory 'uart.log'
    try {
        $p.Open()
        do {
            $chunk = $p.ReadExisting()
            if ($chunk) { [IO.File]::AppendAllText($log,$chunk) }
            Start-Sleep -Milliseconds 50
        } until ([IO.File]::Exists((Join-Path $directory 'done')))
        [IO.File]::AppendAllText($log,$p.ReadExisting())
    } catch {
        [IO.File]::WriteAllText((Join-Path $directory 'uart_unavailable.txt'),$_.Exception.Message)
    } finally {
        if ($p.IsOpen) { $p.Close() }
        $p.Dispose()
    }
}
Write-Output $run
Push-Location -LiteralPath $run
try {
    & $xsct (Join-Path $PSScriptRoot 'configure_5200_muted.tcl') configure 2>&1 | Tee-Object -FilePath 'xsct.log'
    if ($LASTEXITCODE -ne 0 -or !(Select-String -Quiet -SimpleMatch 'P047 5200 MUTED READBACK PASSED' -LiteralPath 'xsct.log')) {
        throw "Muted configuration did not pass. See $run."
    }
} finally {
    Pop-Location
    [IO.File]::WriteAllText((Join-Path $run 'done'),'')
    Wait-Job $serial -Timeout 5 | Out-Null
    Remove-Job $serial -Force
}
