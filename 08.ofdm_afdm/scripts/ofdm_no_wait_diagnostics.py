# Run in a recovered board Notebook kernel, not the Windows host.
from pynq import Overlay as PynqOverlay, PL
import xrfdc
import os

print("BOARD:", os.environ.get("BOARD"))
bitfile = PL.bitfile_name
print("当前 bitstream:", bitfile)
if not bitfile:
    raise RuntimeError("没有已登记的 bitstream，请保留此输出，不要自动重新加载")
if os.environ.get("BOARD") != "rfsoc47dr":
    raise RuntimeError("板型标识不同，请先核对，暂不读取固定的 RFDC 通道")

diag = PynqOverlay(bitfile, download=False)
if not diag.is_loaded():
    raise RuntimeError("当前 PL 与元数据不一致，请保留此输出")
print("DAC MixerSettings:", diag.rfdc.dac_tiles[1].blocks[0].MixerSettings)
print("ADC MixerSettings:", diag.rfdc.adc_tiles[1].blocks[0].MixerSettings)
print("DAC NyquistZone:", diag.rfdc.dac_tiles[1].blocks[0].NyquistZone)
print("ADC NyquistZone:", diag.rfdc.adc_tiles[1].blocks[0].NyquistZone)
