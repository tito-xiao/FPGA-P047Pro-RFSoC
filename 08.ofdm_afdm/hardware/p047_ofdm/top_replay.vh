// The vendor Vitis ELF writes mode 1, then starts streaming after RFDC setup.
reg ofdm_enable_ps = 1'b0;
(* ASYNC_REG = "TRUE" *) reg [1:0] ofdm_enable_sync = 2'b00;
always @(posedge fclk_100m)
    ofdm_enable_ps <= fclk_reset0 && mtime_start && rf_mode == 4'd1;
always @(posedge data_clk)
    ofdm_enable_sync <= {ofdm_enable_sync[0], ofdm_enable_ps};

wire [127:0] ofdm_tx_word;
wire ofdm_replay_valid, ofdm_first_beat;
p047_ofdm_replay #(.WORDS(@WORDS@)) replay (
    .clk(data_clk), .enable(ofdm_enable_sync[1]),
    .ready(s10_axis_tready), .tx_word(ofdm_tx_word),
    .valid(ofdm_replay_valid), .first_beat(ofdm_first_beat)
);

// TX4 uses s10. Keep every other DAC stream at zero.
always @* begin
    dac_tdata = {640'b0, ofdm_tx_word, 256'b0};
end

// RX2 uses m10 (I) and m11 (Q). Capture all four samples per lane.
// Try each of the four sampling phases until the packet CRC passes.
wire rx_byte_valid, rx_done, rx_crc_ok;
wire [7:0] rx_byte;
wire [1:0] rx_sample_lane;
p047_ofdm_rx rx (
    .clk(data_clk), .enable(ofdm_enable_sync[1]),
    .sample_valid(m10_axis_tvalid && m11_axis_tvalid),
    .sample_i(m10_axis_tdata[16*rx_sample_lane +: 16]),
    .sample_q(m11_axis_tdata[16*rx_sample_lane +: 16]),
    .sample_lane(rx_sample_lane),
    .byte_valid(rx_byte_valid), .byte_data(rx_byte),
    .frame_done(rx_done), .crc_ok(rx_crc_ok)
);
(* KEEP = "TRUE" *) wire [255:0] ofdm_probe_samples;
(* KEEP = "TRUE" *) wire [25:0] ofdm_probe_flags;
assign ofdm_probe_samples = {ofdm_tx_word, m11_axis_tdata, m10_axis_tdata};
assign ofdm_probe_flags = {8'b0, rx_sample_lane, rx_crc_ok, rx_done, rx_byte, rx_byte_valid,
                           ofdm_first_beat, ofdm_replay_valid,
                           s10_axis_tready, m11_axis_tvalid, m10_axis_tvalid};
ila_0 ila_0 (
    .clk(data_clk),
    .probe0(ofdm_probe_samples),
    .probe1(ofdm_probe_flags)
);
endmodule
