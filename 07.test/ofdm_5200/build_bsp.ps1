[CmdletBinding()]
param(
    [string]$Project = $PSScriptRoot,
    [string]$Xsa = (Join-Path $Project 'ofdm_5200.xsa'),
    [string]$Xsct = 'D:/XIAO/Software/Xilinx/Vitis/2023.1/bin/xsct.bat'
)
$ErrorActionPreference = 'Stop'
$projectPath = (Resolve-Path -LiteralPath $Project).Path
$hardware = (Resolve-Path -LiteralPath $Xsa).Path
# The 2023.1 libmetal build uses CMake 3.3 with a 250-character object path limit.
$drive = 'R','S','T','U','V','W','X','Y','Z' | Where-Object { ![IO.Directory]::Exists($_ + ':\') } | Select-Object -First 1
if (!$drive) { throw 'A free drive letter R through Z is required by the Vitis BSP build.' }
$alias = $drive + ':'
& subst.exe $alias $projectPath
if ($LASTEXITCODE -ne 0) { throw "Cannot map $alias to $projectPath" }
try {
    & $Xsct ($alias + '/export_bsp.tcl') ($alias + '/') $hardware
    if ($LASTEXITCODE -ne 0) { throw 'Failed to export the A53 BSP.' }
} finally {
    & subst.exe $alias /D
}
