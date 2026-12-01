`timescale 1ns/1ps
module tone_source (
    input wire ps_clk, data_clk, enable, ready,
    output wire [127:0] data
);
    reg command = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] sync_gate = 2'b0;
    reg active = 1'b0;
    always @(posedge ps_clk)
        command <= enable;
    always @(posedge data_clk) begin
        sync_gate <= {sync_gate[0], command};
        // TVALID stays high. Hold this beat if the RFDC applies backpressure.
        if (ready)
            active <= sync_gate[1];
    end
    assign data = {4{16'h0000, active ? 16'h4000 : 16'h0000}};
endmodule
