# Run in the existing board Notebook kernel after stopping all plot refreshes.
# Reads existing objects only; no RF reconfiguration or frame acquisition.
print("DAC mixer:", ofdm_hw.dac_block.MixerSettings)
print("ADC mixer:", ofdm_hw.adc_block.MixerSettings)
print("TX enable:", ofdm_hw.ofdm_transmitter.transmit_enable)
print("TX gain:", ofdm_hw.ofdm_transmitter.gain)
print("TX modulation:", ofdm_hw.ofdm_transmitter.modulation)
print("TX/RX ctrl:", ofdm_hw.ofdm_transmitter.reset,
      ofdm_hw.ofdm_receiver.reset)
const_diag = ofdm_hw.inspectors["constellation"]
print("plot_stopped:", const_diag._plot_controller.stopping)
print("DMA running/idle/error:", const_diag.axi_dma.recvchannel.running,
      const_diag.axi_dma.recvchannel.idle,
      const_diag.axi_dma.recvchannel.error)
