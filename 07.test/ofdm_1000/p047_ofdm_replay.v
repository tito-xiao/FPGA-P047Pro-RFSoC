`timescale 1ns/1ps
module p047_ofdm_replay #(
    parameter integer WORDS = 504
) (
    input wire clk,
    input wire enable,
    input wire ready,
    output wire [127:0] tx_word,
    output reg valid = 1'b0,
    output reg first_beat = 1'b0
);
    localparam integer ADDRESS_BITS = $clog2(WORDS);
    reg [ADDRESS_BITS-1:0] next_address = 0;
    reg [127:0] data;
    (* rom_style = "block" *) reg [127:0] rom [0:WORDS-1];
    initial $readmemh("ofdm_tx.mem", rom);

    // RFDC does not use TVALID to gate the DAC. Supply zeros until armed.
    assign tx_word = enable && valid ? data : 128'b0;

    always @(posedge clk) begin
        if (enable && (!valid || ready))
            data <= rom[next_address];
    end

    always @(posedge clk) begin
        if (!enable) begin
            valid <= 1'b0;
            first_beat <= 1'b0;
            next_address <= 0;
        end else if (!valid || ready) begin
            valid <= 1'b1;
            first_beat <= next_address == 0;
            next_address <= next_address == WORDS-1 ? 0 : next_address + 1'b1;
        end
    end
endmodule
