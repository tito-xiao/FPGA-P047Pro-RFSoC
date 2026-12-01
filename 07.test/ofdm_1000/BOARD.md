# P047Pro 同轴回环

本工程循环发送序号 21 的 `你好，P047Pro OFDM！`。以下步骤用于取得板上接收字节与原始 I/Q 两份证据。发送字节、序号和波形 ROM 的 SHA-256 见 [tx.json](tx.json)。

2026-11-26 使用本目录的最终 bitstream（SHA-256 前 12 位 `9b0e07272529`）在同板同轴上完成以下流程。PL 端还原完整 24 字节并通过 CRC，ADC 的独立采集还原 1 个完整帧，0 / 192 位错误。软件清除发射启动位后，重新采集 4096 个复样点，得到 0 个发射起点和 0 个可解码帧。[PL 载荷](../../08.ofdm_afdm/artifacts/p047_ofdm_07test_20261126/board_20261126_141819/pl_decode.json.placeholder.md) · [ADC 独立解调](../../08.ofdm_afdm/artifacts/p047_ofdm_07test_20261126/board_20261126_141819/adc_decode.json.placeholder.md) · [停发对照](../../08.ofdm_afdm/artifacts/p047_ofdm_07test_20261126/board_20261126_141819/off_decode.json.placeholder.md)

## 同轴接在哪两个端口

本次用户报告的接线是 **DAC-229-00 → ADC-225-01**，同板同轴直连，无外部放大器或衰减器。可按以下路径核对插座和 RTL。

| 方向 | 板上丝印与图纸 | RFDC | RTL 接口 |
|---|---|---|---|
| 发射 | DAC-229-00，J22，BALUN 连 `DAC_VOUT0_P/N_229` | DAC tile 1 block 0，`vout10` | `s10_axis`，每拍 4 组 I/Q |
| 接收 | ADC-225-01，J14，BALUN 连 `ADC_VIN01_P/N_225` | ADC tile 1 block 0，`vin1_01` | `m10_axis` 为 I，`m11_axis` 为 Q |

对应厂家原理图 PDF 第 15 页（图纸 19，DAC）和第 14 页（图纸 18，ADC）。PYNQ 指南第 19 页的 notebook_I 正文称为 TX4 → RX2，同页插图箭头指向 DAC-229-00 和 ADC-225-01。第 17 页的 TX2 → RX2 属于 notebook_G。实物接线按本表丝印核对。[原理图](../../04.hardware/01.%E5%8E%9F%E7%90%86%E5%9B%BE/PZSDR%20P047%20schematic.pdf.placeholder.md) · [PYNQ 指南](../../05.code/5_PYNQ/%E7%92%9E%E8%87%B4PZSDR%E7%B3%BB%E5%88%97%E6%9D%BF%E5%8D%A1%E4%B9%8BP047_P047Pro--PYNQ%E5%BC%80%E5%8F%91%E6%8C%87%E5%8D%97.pdf.placeholder.md) · [当前 Block Design](ofdm_1000.srcs/sources_1/bd/system/system.bd.placeholder.md)

板卡手册第 18 页 §2.19 给出 DAC 最大输出约 0 dBm，ADC 最大输入约 +5 dBm。测试报告第 20 页 §3.2.6 给出 600 MHz 满幅单音的最大输出测试。按手册标称值，这块板直接同轴回环有约 5 dB 余量。当前 ELF 设置 DAC 输出电流 40500 µA、ADC DSA 0 dB，ROM 数字分量峰值为满量程的 12%。本次 1 GHz OFDM 的实际连接器功率待仪器测量。厂家射频开发指南第 35 页也给出以射频缆回环观察 ILA 的接法。[板卡用户手册](../../06.%E9%99%84%E4%BB%B6/%E7%92%9E%E8%87%B4%20Zynq%20UltraScale%20Plus%20RFSoC%20P047%20P047Pro%E7%94%A8%E6%88%B7%E6%89%8B%E5%86%8C.pdf.placeholder.md) · [射频测试报告](../../06.%E9%99%84%E4%BB%B6/P047-P047PRO-%E5%B0%84%E9%A2%91%E5%BC%80%E5%8F%91%E5%B9%B3%E5%8F%B0%E6%B5%8B%E8%AF%95%E6%8A%A5%E5%91%8A.pdf.placeholder.md) · [射频开发指南](../../05.code/4_RF/%E7%92%9E%E8%87%B4PZSDR%E7%B3%BB%E5%88%97%E6%9D%BF%E5%8D%A1%E4%B9%8BP047_P047Pro--%E5%B0%84%E9%A2%91%E5%BC%80%E5%8F%91%E6%8C%87%E5%8D%97.pdf.placeholder.md)

## 在 Vivado 手动控制 1 GHz 发射

打开本目录的 [ofdm_1000.xpr](ofdm_1000.xpr)。在 Vivado 2023.1 选择 **Tools → Run Tcl Script…**，进入工程内的 `vivado_tx` 文件夹，按需要选择一个脚本。使用 JTAG 启动的 P047Pro 和同版本 Vitis 中的 XSCT。

| 想做的事 | 运行的脚本 | Tcl Console 成功读回 |
|---|---|---|
| 上电后初始化，或从其他频点切回 1 GHz | [configure.tcl](vivado_tx/configure.tcl) | `action=configure TX_gate=0` |
| 从 J22 连续发出 1 GHz OFDM | [start.tcl](vivado_tx/start.tcl) | `action=start TX_gate=1` |
| 暂停发射 | [stop.tcl](vivado_tx/stop.tcl) | `action=stop TX_gate=0` |
| 查询当前状态 | [status.tcl](vivado_tx/status.tcl) | `action=status TX_gate=0` 或 `1` |

配置只需在上电或更换工程后做一次。看到 `P047 1GHZ CONFIGURE PASSED` 后，即可用 `start.tcl` 和 `stop.tcl` 反复开关。配置脚本会下载本目录的位流并运行静默初始化固件。发射脚本先核对时钟、初始化完成位，以及 J22 和 J14 的 1 GHz 混频器设置。

在 PowerShell 中调用 [control.tcl](control.tcl) 也使用相同的四个动作。进入本工程目录后，例如运行 `& 'D:\XIAO\Software\Xilinx\Vitis\2023.1\bin\xsct.bat' .\control.tcl status`。将末尾的 `status` 换成 `configure`、`start` 或 `stop` 即可执行对应动作。

## 厂家 Vitis 裸机初始化流程（完成后自动开播）

1. 在 Vivado 2023.1 完成 `build.tcl` 的完整构建并核查 `ofdm_timing.rpt`。上板使用同一轮生成的 `ofdm_1000.bit`、`ofdm_1000.ltx` 和 `ofdm_1000.xsa`。
2. 依厂家裸机 JTAG 流程连接下载器和 USB 串口，确认 **DAC-229-00 已通过同轴线接至 ADC-225-01**。
3. 在 Vitis 2023.1 中从新 XSA 建立或更新 Cortex-A53 #0 standalone 平台。打开 **Run → Debug Configurations**，使用 **Single Application Debug**，指定本次 `ofdm_1000.bit`，启用 PS 初始化，应用选择[厂家 1 GHz ELF](../../05.code/4_RF/4_RF/2_PZ_RF47DR/Vitis/PZ_RF/Debug/README_%E6%9C%AA%E4%B8%8A%E4%BC%A0.md)。[配套 main.c](../../05.code/4_RF/4_RF/2_PZ_RF47DR/Vitis/PZ_RF/src/main.c.placeholder.md) 配置 LMK、RFDC、数据时钟与 MTS，最后写 `rf_mode=1` 和 `mtime_start=1` 启动回放。本工程保留了这个 ELF 使用的 PS、RFDC 和控制寄存器地址。
4. 打开板卡 UART0（115200，8N1）。Debug 在 `main` 停下时按 F8。核对 UART 中 PLL2 锁定、DAC 和 ADC tile 1 block 0 的读回值分别约为 +1000 和 −1000 MHz，随后出现 `RFdcDcp initial Successful` 和 `initial successful!`。此配置目标复数采样率为 245.76 MS/s，每拍 4 点，数据时钟为 61.44 MHz。
5. 在 Vivado Hardware Manager 连接同一目标，指定本轮 `ofdm_1000.ltx` 并 **Refresh Device**。Vitis 已完成编程，刷新探针即可开始采集。

## 读取 PL 解调字节

ILA 的 `ofdm_probe_flags[14]` 是单拍 `frame_done`，bit 15 是 `crc_ok`。将两个位都设为触发条件 `1`，其余位设为 `X`，触发位置设为 512（1024 拍窗口），然后 Run Trigger。若一直等待触发，可仅保留 bit 14 的触发条件，观察失败状态。CRC 成功后，查看随后 bit 5 为 `1` 的各拍，按时间从 bit `[13:6]` 读取字节。本次载荷应依次得到以下 24 字节。

```text
e4 bd a0 e5 a5 bd ef bc 8c 50 30 34 37 50 72 6f 20 4f 46 44 4d ef bc 81
```

接收器每拍选择 4 个复数样点中的一个，按窗口做同步和串行解调。CRC 失败后尝试下一个采样相位，通过后保持。`ofdm_probe_flags[17:16]` 表示当前采样相位，失败触发拍显示下一次尝试的相位。两次 `frame_done` 之间有处理间隔。将触发窗口以 Hex 导出至本目录 `pl_bytes.csv`。在 `08.ofdm_afdm` 运行以下命令，将 PL 给出的 CRC 结果和随后连续有效的载荷字节与本轮 `tx.json` 核对。保留最后一个有效字节之后至少一拍，以识别载荷结束。

```powershell
python -m afdm_lab.p047_ofdm_pl_capture ../07.test/ofdm_1000/pl_bytes.csv
```

## 交叉验证 ADC 采样

再次抓取 1024 拍原始数据，可用 **Immediate Trigger**。将 `ofdm_probe_samples[255:0]` 和 `ofdm_probe_flags[25:0]` 显示进制设为 Hex，导出全部数据至本目录 `rx.csv`。在 `08.ofdm_afdm` 运行以下命令。

```powershell
python -m afdm_lab.p047_ofdm decode --capture ../07.test/ofdm_1000/rx.csv --tx ../07.test/ofdm_1000/tx.json
```

检查 `passed`、`crc_ok` 和 `match` 为真，每个完整帧 `sequence` 为 21 且 `bit_errors` 为 0。板上验收应同时保存 UART、PL 字节触发窗口、原始 ADC CSV 和解调结果。停止波形可在已初始化的 XSCT 调试会话里选 Cortex-A53 #0，运行 `mwr 0x80010004 0`。该寄存器是厂家程序最后置位的 `mtime_start`。
