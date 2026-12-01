`timescale 1ns/1ps
module tb_p047_ofdm;
    localparam WORDS = 504;
    reg clk = 0;
    always #5 clk = ~clk;
    reg enable = 0, ready = 0;
    wire [127:0] tx_word;
    wire valid, first_beat;
    reg [127:0] expected [0:WORDS-1];
    reg [63:0] adc_i, adc_q;
    integer index, cycle, capture;
    p047_ofdm_replay #(.WORDS(WORDS)) dut (.*);

    initial begin
        $readmemh("ofdm_tx.mem", expected);
        @(negedge clk);
        if (tx_word !== 0 || valid !== 0) $fatal(1, "DAC must be muted");
        enable = 1;
        @(negedge clk);
        repeat (4) begin
            if (tx_word !== expected[0] || !valid || !first_beat)
                $fatal(1, "First word must remain stable while DAC is not ready");
            @(negedge clk);
        end
        ready = 1;
        capture = $fopen("digital_loopback.csv", "w");
        if (!capture) $fatal(1, "Could not open capture file");
        $fdisplay(capture, "ofdm_probe_samples[255:0],ofdm_probe_flags[25:0]");
        $fdisplay(capture, "HEX,HEX");
        for (cycle = 0; cycle < 1024; cycle = cycle + 1) begin
            index = cycle % WORDS;
            if (tx_word !== expected[index] || !valid || first_beat !== (index == 0))
                $fatal(1, "Unexpected replay word or marker at cycle %0d", cycle);
            for (integer lane = 0; lane < 4; lane = lane + 1) begin
                adc_i[16*lane +: 16] = tx_word[32*lane +: 16];
                adc_q[16*lane +: 16] = tx_word[32*lane+16 +: 16];
            end
            $fdisplay(capture, "%064h,%07h", {tx_word, adc_q, adc_i},
                      {21'b0, first_beat, valid, ready, 2'b11});
            @(negedge clk);
        end
        $fclose(capture);
        enable = 0;
        @(negedge clk);
        if (tx_word !== 0 || valid !== 0) $fatal(1, "Disable must mute DAC");
        enable = 1;
        @(negedge clk);
        if (tx_word !== expected[0] || !valid || !first_beat)
            $fatal(1, "Replay must restart at word zero");
        $display("P047 OFDM REPLAY PASS");
        $finish;
    end
endmodule
