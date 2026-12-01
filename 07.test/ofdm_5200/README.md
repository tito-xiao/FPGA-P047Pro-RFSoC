# P047Pro 5.200 GHz OFDM 同轴回环

打开本目录的 `ofdm_5200.xpr`。J22（DAC-229-00）用同轴线接本板 J14（ADC-225-01）。载荷是序号 21 的 24 字节 UTF-8 文本“你好，P047Pro OFDM！”。射频中心为 5.200 GHz，OFDM 基带带宽约 61.44 MHz。ILA 接收的是下变频后的复基带。

## 在 Vivado 中手动控制 J22 发射

打开 `ofdm_5200.xpr`，在 **Tools → Run Tcl Script…** 中进入工程的 `vivado_tx` 文件夹。选择 `status.tcl` 查询，`start.tcl` 连续发射，`stop.tcl` 停发。底部 **Tcl Console** 显示 JTAG 读回的 `TX_gate=1` 或 `TX_gate=0`。板卡刚上电时，先运行 `configure.tcl` 装入本工程的位流与固件，等 `P047 5200 CONFIGURE PASSED` 后再运行 `start.tcl`。

## 看已有的实测数据

在采集结果目录中打开 `pl_bytes.ila`，或在 Vivado 的 Tcl Console 中用 `source {采集目录/view_rx.tcl}`。两条曲线分别为第 0 路 I 和 Q，第 512 拍为 FPGA 帧完成、CRC 正确的触发位置。每拍含四个连续复样点。

在 MATLAB 中把当前目录切到采集结果目录，执行 `show_rx_spectrum`。上图是以触发点为中心的局部 I/Q，下图用同一份开播记录的全部 4096 点与停发背景计算频谱。执行 `show_rx_spectrum("rx.csv")` 可改看自由触发记录。频谱采用 512 点 Hann 窗与 50% 重叠，频率轴由基带按 5200 MHz 折算。

## 重新上板采集

板卡置 JTAG 启动，USB JTAG 和 COM3 可用。在本工程目录的 PowerShell 运行以下命令，Python 环境需含 NumPy。脚本会装入本工程的 bitstream 和固件，采集停发背景，再开播采样，最后关闭发射并另行读回。每次采样存入单独的 `captures` 子目录。

```powershell
.\test_loopback.ps1
```

脚本会使用上次通过验收的 Python。首次运行时也可以加 `-Python '安装了 NumPy 的 python.exe 完整路径'`。`result.json` 保存频谱开关差和三个窗口的验收结果。`pl_bytes_decoded.json` 保存 FPGA 报文、独立 ADC 解调、触发位置，以及 DAC 实际发送样点与 ROM 的比较。`rx_off.csv`、`rx.csv`、`pl_bytes.csv` 和各自的 `.ila` 为原始 ILA 数据。

## 从源码重建

在活动仓库根目录运行 `python hardware/p047_ofdm/coax_5200/create_project.py --out 新工程目录`。在生成的工程目录执行下面两条命令生成路由后的 bitstream、硬件平台和配套 A53 BSP。再从仓库根目录编译固件。使用 Vivado、Vitis 2023.1。

```powershell
vivado -mode batch -source build.tcl -tclargs sim-build
.\build_bsp.ps1
```

```powershell
python hardware/p047_ofdm/build_5200.py --coax --out 新工程目录
```

RFDC 硬件默认值、A53 配置和 JTAG 读回均有对应脚本。DAC 以 5898.24 MS/s 采样并按 24 倍插值，ADC 以 4915.2 MS/s 采样并按 20 倍抽取，复采样率同为 245.76 MS/s。DAC 数字混频为 −698.24 MHz，使用第二奈奎斯特区的 5200 MHz 输出。J14 上的 5200 MHz 输入采样后折叠到 +284.8 MHz，再以 −284.8 MHz 数字混频到基带。
