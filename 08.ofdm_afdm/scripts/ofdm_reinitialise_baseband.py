# Existing board Notebook only. Preconditions: 600 MHz coax loopback,
# all plot refreshes stopped, constellation DMA idle and error-free.
# Factory initialise_transmitter briefly sets digital gain=1 while TX is off;
# this user's measured gain is already 1.0. Saved gain is reapplied before TX.
tx = ofdm_hw.ofdm_transmitter
saved_gain = tx.gain
tx.transmit_enable = 0
try:
    ofdm_hw.initialise_transmitter(enable=0)
    ofdm_hw.initialise_receiver(enable=1, modulation="QPSK")
    tx.gain = saved_gain
except Exception:
    tx.transmit_enable = 0
    raise
tx.transmit_enable = 1
print("TX enable/gain/mod:", tx.transmit_enable, tx.gain, tx.modulation)
print("DAC/ADC MHz:", ofdm_hw.dac_block.MixerSettings["Freq"],
      ofdm_hw.adc_block.MixerSettings["Freq"])
