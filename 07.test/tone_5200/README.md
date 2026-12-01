# P047Pro 5.200 GHz 连续单音

用 Vivado 2023.1 打开 `tone_5200.xpr`。射频输出为 J22（DAC-229-00），使用频谱仪时以 5.200 GHz 为中心观察开、关对照。

## 启动与停止

板卡设为 JTAG 启动并连接 USB JTAG。在 Vivado 的 **Tools → Run Tcl Script…** 下依次运行本工程 `vivado_tx` 文件夹中的脚本。

1. `configure.tcl` 复位板卡并装入本工程的位流、FSBL 和 A53 射频初始化程序。等待 Tcl Console 显示 `CW configure TX_gate=0`。这一步会替换板卡当前运行的设计。
2. `start.tcl` 打开 J22 连续单音，成功时显示 `CW start TX_gate=1`。JTAG 会话结束后，PL 和 DAC 继续工作。
3. `status.tcl` 读取设计标识、RF 配置和门控状态。`stop.tcl` 将发送样点切为零，成功时显示 `CW stop TX_gate=0`。再次发射可直接运行 `start.tcl`。板卡断电后从第 1 步开始。

## 信号与构建

PL 以 61.44 MHz 每拍提供四个复样点。开播时每个样点为 I = 16384、Q = 0，数字幅度约为满量程的一半。其余 DAC 输入保持零。J22 的 RFDC 以 5898.24 MS/s 采样、24 倍插值并开启复数到实数混频，NCO 设为 −698.24 MHz。第二奈奎斯特区的目标谱线为 5898.24 − 698.24 = 5200.00 MHz。频谱仪读数还受 DAC、输出通路和线缆影响。

工程包含本地 RTL、约束、Block Design 和 JTAG 所需文件。射频初始化固件及 FSBL 复用同一套已配置 5.2 GHz 的 P047Pro 平台；本工程在 PL 中产生恒定复包络。需要重编 RF 初始化时，活动仓库中的 `hardware/p047_ofdm/build_5200.py --coax` 与配套 BSP 可重建此 ELF 和 `status.addr`。

在本工程目录用 Vivado 2023.1 命令行运行 `vivado -mode batch -source project.tcl` 可生成 `tone_5200.bit`、`tone_5200.xsa` 和 `timing.rpt`。修改源文件后，可在 Vivado 中重置并重新运行综合、实现，再执行构建脚本导出产物。行为仿真顶层为 `tb_tone_source`，覆盖停发、持续发送、反压和再次启动。
