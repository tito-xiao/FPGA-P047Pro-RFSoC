# P047Pro OFDM 收发工程

用 Vivado 2023.1 打开 [ofdm_1000.xpr](ofdm_1000.xpr)。工程面向 P047Pro 的 `xczu47dr-ffve1156-2-i`，综合顶层为 `rfsoc_top`，仿真顶层为 `tb_p047_ofdm_rx`。本次固定发送序号 21 的 UTF-8 消息 **你好，P047Pro OFDM！**，共 24 字节。

2026-11-26 已用本目录最终版 [BIT](ofdm_1000.bit.placeholder.md)、[LTX](ofdm_1000.ltx.placeholder.md) 和 [XSA](ofdm_1000.xsa.placeholder.md) 上板。1 GHz 同轴回环中 PL 正确输出 24 个字节，独立 ADC 解调得到同一消息，完整帧载荷 0 / 192 位错误；停发对照捕获 0 帧。[板上实验记录](../../10.notebook/笔记/2026-11/2026-11-26.md#2026-11-26%20P047Pro%20独立%20Vivado%20OFDM%20收发工程) · [实测波形与星座图](../../10.notebook/笔记/2026-11/图片/2026-11-26_rx_waveform_constellation.svg)

在 Vivado 里控制 **1 GHz 实物板**时，从 **Tools → Run Tcl Script…** 运行工程内 `vivado_tx` 的脚本。上电后先运行 `configure.tcl`，再按需选择开播、停发或查询。[四个脚本与读回示例](BOARD.md#在-vivado-手动控制-1-ghz-发射)

## 运行收发仿真

在 Flow Navigator 中选择 **Simulation → Run Simulation → Run Behavioral Simulation**，运行到结束。Tcl Console 中应出现 `P047 OFDM PL RX PASS`。波形中可观察 `tx_word`、`sample_i`、`sample_q`、`sample_lane`、`frame_done`、`crc_ok`、`byte_valid` 和 `byte_data`。在 `crc_ok` 与 `frame_done` 同时有效后的时钟沿，逐拍读取 `byte_valid` 标出的字节。

在本目录打开 PowerShell，也可以用以下命令单独重跑仿真，或从源码重建位流。

```powershell
$vivado = 'D:/XIAO/Software/Xilinx/Vivado/2023.1/bin/vivado.bat'
& $vivado -mode batch -source build.tcl -tclargs sim
# 完整构建会重新运行综合与实现
& $vivado -mode batch -source build.tcl
```

## 发射和接收

| 环节 | 本工程的实现 |
|---|---|
| 帧与调制 | 前导、两个训练符号、八个数据符号。QPSK，32 个子载波，8 点循环前缀，帧内包含序号、长度、载荷和 CRC32。 |
| DAC-229-00（J22）| 电脑预先完成 IFFT 和四倍插值，PL 读取 [ofdm_tx.mem](ofdm_tx.mem)，每拍向 RFDC 提交四个复数采样。一个周期为 504 拍。 |
| ADC-225-01（J14）| PL 从 ADC 捕获 1024 个连续基带样本，相关搜索定界符，去前缀，用 32 点串行 DFT 恢复各子载波，按训练符号均衡、判决并校验 CRC。失败时轮换四个 ADC 抽样相位，成功后逐字节输出载荷。 |
| 观测 | ILA 可同时观察原始 ADC I/Q、DAC 数据和 PL 解调结果。目标场景是收发共用参考时钟的同轴回环。PL 在处理一个窗口时暂停采样，适合验收循环发送的帧。 |

更换消息时，在相邻的活动仓库 `08.ofdm_afdm` 中运行以下命令，为新载荷创建独立工程目录。每帧载荷上限为 49 字节。

```powershell
python -m afdm_lab.p047_ofdm prepare --vendor ../05.code/4_RF/4_RF/2_PZ_RF47DR --output ../07.test/ofdm_1000_message2 --sequence 22 --text 'OFDM 第二帧'
Push-Location ../07.test/ofdm_1000_message2
& 'D:/XIAO/Software/Xilinx/Vivado/2023.1/bin/vivado.bat' -mode batch -source build.tcl -tclargs sim-build
Pop-Location
```

本次同轴回环按板上丝印 **DAC-229-00 → ADC-225-01** 接线，裸机初始化目标中心频率为 1 GHz。端口原理图、电平依据、Vitis 程序选择、ILA 触发、CSV 解码及停发步骤见[板卡操作说明](BOARD.md)。
