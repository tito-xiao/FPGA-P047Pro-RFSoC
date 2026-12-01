"""Run with %run -i in the original 02 kernel after a good 600 MHz coax test."""

from argparse import ArgumentParser
from time import monotonic, sleep

import matplotlib.pyplot as plt
import numpy as np


def check_tx_restart(overlay, *, reset_rx=False, reset_rx_first=False):
    if not overlay.is_loaded():
        raise RuntimeError("当前原版 02 的 Overlay 未加载")
    tx = overlay.ofdm_transmitter
    if tx.transmit_enable != 0:
        raise RuntimeError("先在原版 02 停发，读回 TX enable = 0")
    if tx.modulation != "QPSK":
        raise RuntimeError("在原版 02 选择 QPSK")
    if (abs(overlay.dac_block.MixerSettings["Freq"] - 600.0) > 1e-3
            or abs(overlay.adc_block.MixerSettings["Freq"] + 600.0) > 1e-3):
        raise RuntimeError("请先确认原版的 DAC/ADC 混频读回为 +600/−600 MHz")
    if any(not item._plot_controller.stopping for item in overlay.inspectors.values()):
        raise RuntimeError("请点 ■ 停止原版 02 正在刷新的图")

    inspector = overlay.inspectors["constellation"]
    dma = inspector.axi_dma
    channel = dma.recvchannel
    packet = inspector.data_inspector_module
    buffer = inspector.buffer
    running = channel.running
    restart_dma = reset_rx_first and not running
    if channel.error or packet.enable or (not restart_dma and (not running or not channel.idle)):
        raise RuntimeError(f"星座 DMA 未就绪，DMASR=0x{dma.read(0x34):08x}，"
                           f"采集使能={packet.enable}")
    if buffer.shape != (packet.packetsize * 2,) or buffer.dtype != np.dtype(np.int16):
        raise RuntimeError("当前星座缓冲区的长度或 I/Q 格式与原版不符")
    dma_info = overlay.ip_dict["InspectorConstellation/axi_dma"]
    if (dma_info["type"] != "xilinx.com:ip:axi_dma:7.1"
            or int(dma_info["parameters"]["C_INCLUDE_SG"]) != 0
            or int(dma_info["parameters"]["C_INCLUDE_MM2S"]) != 0
            or int(dma_info["parameters"]["C_INCLUDE_S2MM"]) != 1):
        raise RuntimeError("星座 DMA 不是先前核对的 S2MM Simple DMA")

    if reset_rx or reset_rx_first:
        if overlay.ip_dict.get("ofdm_receiver", {}).get("type") != "xilinx.com:ip:ofdm_rx:0.4":
            raise RuntimeError("请先核对厂家的 OFDM 接收核版本")
        capture_after_reset = (0.20, True, "复位 RX 后", "After RX reset")
        captures = (capture_after_reset,)
        if reset_rx:
            captures = ((1.0, False, "复位 RX 前，TX 开启后", "Before RX reset"),
                        capture_after_reset)
    else:
        captures = tuple((offset, False, "重新开启 TX 后", "QPSK after TX start")
                         for offset in (0.05, 1.0))

    frames = []
    transfer_pending = False
    try:
        if restart_dma:
            control = dma.read(0x30)
            status = dma.read(0x34)
            if control & 0x05 or not status & 0x01 or status & 0x70:
                raise RuntimeError(f"星座 DMA 停机状态不适合重启，"
                                   f"DMACR=0x{control:08x}, DMASR=0x{status:08x}")
            try:
                dma.write(0x30, control | 0x01)
                deadline = monotonic() + 1.0
                while not channel.running:
                    if channel.error or monotonic() >= deadline:
                        raise RuntimeError(f"星座 DMA 启动失败，DMASR=0x{dma.read(0x34):08x}")
                    sleep(0.001)
                if channel.error:
                    raise RuntimeError(f"星座 DMA 启动后报错，DMASR=0x{dma.read(0x34):08x}")
                # PYNQ start() marks the first transfer, which can begin with Idle low.
                channel.start()
            except BaseException:
                dma.write(0x30, control)
                raise
            print("星座 DMA 已重新启动", flush=True)

        tx.transmit_enable = 1
        started = monotonic()
        if tx.transmit_enable != 1:
            raise RuntimeError("TX 开启读回失败")

        for offset, pulse_rx, label, _ in captures:
            if pulse_rx:
                # Let TX start before sending a receive-core reset pulse.
                sleep(max(0.0, started + 0.05 - monotonic()))
                overlay.ofdm_receiver.reset = 1
                started = monotonic()
                print("RX 复位脉冲已发出", flush=True)
                if tx.transmit_enable != 1:
                    raise RuntimeError("复位 RX 后 TX 开关状态有变化")
            sleep(max(0.0, started + offset - monotonic()))
            elapsed = monotonic() - started
            print(f"{label} {elapsed:.3f} s 开始采集", flush=True)
            try:
                packet.reset = 0
                transfer_pending = True
                channel.transfer(buffer)
                packet.enable = 1
                deadline = monotonic() + 1.0
                while True:
                    if channel.error or not channel.running:
                        raise RuntimeError(f"{label}星座 DMA 异常，DMASR=0x{dma.read(0x34):08x}")
                    if channel.idle:
                        break
                    if monotonic() >= deadline:
                        raise TimeoutError(f"{label}星座收帧超时，DMASR=0x{dma.read(0x34):08x}")
                    sleep(0.001)
                # After idle, use the vendor's cache synchronization and length readback.
                channel.wait()
                transfer_pending = False
                if channel.transferred != buffer.nbytes:
                    raise RuntimeError(f"星座包长度为 {channel.transferred} 字节，预期 {buffer.nbytes}")
            finally:
                packet.enable = 0
                packet.reset = 1

            iq = np.array(buffer, dtype=np.float64) / (2 ** 14)
            frames.append((elapsed, iq[::2] + 1j * iq[1::2]))
            print(f"{label}取得 {iq.size // 2} 点", flush=True)
    finally:
        tx.transmit_enable = 0
        print(f"TX enable = {tx.transmit_enable}")
        if transfer_pending:
            # Reset only the constellation S2MM channel verified above.
            dma.write(0x30, 0x04)
            deadline = monotonic() + 1.0
            while dma.read(0x30) & 0x04:
                if monotonic() >= deadline:
                    raise RuntimeError("星座 DMA 复位超时，请正常关机再上电")
                sleep(0.001)
            print("本次星座 DMA 已复位，TX 已停发")

    _, axes = plt.subplots(1, len(frames), figsize=(4.5 * len(frames), 4),
                           sharex=True, sharey=True, squeeze=False)
    for ax, (elapsed, iq), (_, _, _, title) in zip(axes[0], frames, captures):
        ax.scatter(iq.real, iq.imag, s=5)
        ax.set(title=f"{title}, {elapsed:.3f} s", xlabel="I", ylabel="Q")
        ax.set_aspect("equal", adjustable="box")
        ax.grid(alpha=0.3)
    plt.show()
    return frames


parser = ArgumentParser(description="Check QPSK capture in the original 02 kernel.")
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--reset-rx", action="store_true", help="Compare before and after an OFDM RX reset.")
mode.add_argument("--reset-rx-first", action="store_true", help="Reset OFDM RX before the first capture.")
args = parser.parse_args()
restart_check_frames = check_tx_restart(ofdm_hw, reset_rx=args.reset_rx, reset_rx_first=args.reset_rx_first)
