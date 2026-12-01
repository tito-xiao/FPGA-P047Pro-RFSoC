param(
    [Parameter(Mandatory = $true)][string]$WorkDirectory,
    [string]$VivadoBin = 'D:\XIAO\Software\Xilinx\Vivado\2023.1\bin'
)
$ErrorActionPreference = 'Stop'
$replay = Join-Path $PSScriptRoot 'p047_ofdm_replay.v'
$testbench = Join-Path $PSScriptRoot 'tb_p047_ofdm.sv'
Push-Location -LiteralPath $WorkDirectory
try {
    if (!(Test-Path -LiteralPath 'ofdm_tx.mem')) { throw 'Generate the ROM first' }
    & (Join-Path $VivadoBin 'xvlog.bat') -sv $replay $testbench
    if ($LASTEXITCODE -ne 0) { throw 'RTL compilation failed' }
    & (Join-Path $VivadoBin 'xelab.bat') tb_p047_ofdm -s p047_ofdm_tb
    if ($LASTEXITCODE -ne 0) { throw 'RTL elaboration failed' }
    & (Join-Path $VivadoBin 'xsim.bat') p047_ofdm_tb -runall -log replay_sim.log
    if ($LASTEXITCODE -ne 0 -or !(Select-String -LiteralPath 'replay_sim.log' -Pattern 'P047 OFDM REPLAY PASS' -Quiet)) {
        throw 'OFDM RTL simulation failed'
    }
} finally { Pop-Location }
