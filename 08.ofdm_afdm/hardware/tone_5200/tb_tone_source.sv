`timescale 1ns/1ps
module tb_tone_source;
    bit ps_clk, data_clk, enable, ready;
    wire [127:0] data;
    always #5 ps_clk = ~ps_clk;
    always #8 data_clk = ~data_clk;
    tone_source dut(.*);
    task check_beats(input bit on_state, input int count);
        repeat (count) begin
            @(negedge data_clk);
            for (int lane = 0; lane < 4; lane++) begin
                if (data[lane*32+:16] !== (on_state ? 16'h4000 : 16'h0000)
                    || data[lane*32+16+:16] !== 16'd0)
                    $fatal(1, "Unexpected I/Q at time %t lane %d", $time, lane);
            end
        end
    endtask
    initial begin
        check_beats(0, 8);
        enable = 1;
        check_beats(0, 8);
        ready = 1;
        check_beats(1, 8192);
        ready = 0;
        enable = 0;
        check_beats(1, 8);
        ready = 1;
        check_beats(0, 8);
        enable = 1;
        repeat (6) @(negedge data_clk);
        check_beats(1, 256);
        $display("TONE SOURCE PASS");
        $finish;
    end
endmodule
