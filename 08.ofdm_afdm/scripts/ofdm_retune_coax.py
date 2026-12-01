# Board Notebook only: use coax loopback, not antennas, for this 1200 MHz test.
import xrfdc

fc_mhz = 1200.0  # Use 600.0 to restore the original coax frequency.
tx = ofdm_hw.ofdm_transmitter
tx.transmit_enable = 0

for block, freq in [(ofdm_hw.adc_block, -fc_mhz),
                    (ofdm_hw.dac_block, fc_mhz)]:
    if block.NyquistZone != 1:
        raise RuntimeError("Expected NyquistZone=1; TX remains disabled")
    cfg = dict(block.MixerSettings)
    cfg["Freq"] = freq
    cfg["EventSource"] = xrfdc.EVNT_SRC_TILE
    block.MixerSettings = cfg
    block.UpdateEvent(xrfdc.EVENT_MIXER)

dac_freq = float(ofdm_hw.dac_block.MixerSettings["Freq"])
adc_freq = float(ofdm_hw.adc_block.MixerSettings["Freq"])
print("DAC MHz:", dac_freq, "ADC MHz:", adc_freq)
if abs(dac_freq - fc_mhz) > 1e-3 or abs(adc_freq + fc_mhz) > 1e-3:
    raise RuntimeError("Frequency readback mismatch; TX remains disabled")
tx.transmit_enable = 1
