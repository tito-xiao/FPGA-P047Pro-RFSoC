`timescale 1ns/1ps
// Burst receiver for the P047 known-data OFDM format. One complex sample per
// fabric clock from the selected ADC lane. Intended for coherent RF loopback.
// Capture a window, then reuse a serial 32-point DFT for training and data.
module p047_ofdm_rx (
    input wire clk, enable, sample_valid,
    input wire signed [15:0] sample_i, sample_q,
    output reg [1:0] sample_lane = 0,
    output reg byte_valid = 0,
    output reg [7:0] byte_data = 0,
    output reg frame_done = 0,
    output reg crc_ok = 0
);
    localparam CAPTURE=0, READ_DELAY=1, CORRELATE=2, SCORE=3, PICK=4,
               DFT_MUL=5, DFT_SUM=6, BIN=7, SLICE=8, HEADER=9,
               CRC_BYTE=10, CHECK=11, EMIT=12;
    reg [3:0] state = CAPTURE;
    reg transform;
    // Bit k is the negative sign of sample/bin k in link.preamble (final
    // 32 samples) and link.training (second frequency-domain symbol), seed 47047.
    localparam [31:0] DELIM_I=32'h00615033, DELIM_Q=32'h0eece748;
    localparam [31:0] PILOT_I=32'hb16c7aa0, PILOT_Q=32'hf634f76e;
    reg [9:0] write_addr = 0, read_addr;
    (* ram_style = "block" *) reg [31:0] samples [0:1023];
    reg [31:0] sample_word;
    always @(posedge clk) begin
        if (enable && state == CAPTURE && sample_valid)
            samples[write_addr] <= {sample_q, sample_i};
        sample_word <= samples[read_addr];
    end
    wire signed [15:0] xi = sample_word[15:0], xq = sample_word[31:16];
    reg [8:0] candidate, best_offset;
    reg [4:0] tap;
    reg signed [22:0] corr_i, corr_q;
    wire signed [22:0] di_i = DELIM_I[tap] ? -$signed(xi) : $signed(xi);
    wire signed [22:0] dq_q = DELIM_Q[tap] ? -$signed(xq) : $signed(xq);
    wire signed [22:0] di_q = DELIM_I[tap] ? -$signed(xq) : $signed(xq);
    wire signed [22:0] dq_i = DELIM_Q[tap] ? -$signed(xi) : $signed(xi);
    reg [46:0] score, best_score;
    wire new_best = score > best_score;
    wire [8:0] winner = new_best ? candidate : best_offset;

    // Signed Q10 sine for one complete turn at 32 equally spaced angles.
    function signed [11:0] sin32(input [4:0] phase);
        reg [3:0] index;
        reg signed [11:0] magnitude;
        begin
            index = phase[3] ? 4'd8 - {1'b0, phase[2:0]} : {1'b0, phase[2:0]};
            case (index)
                0: magnitude=0;   1: magnitude=200; 2: magnitude=392;
                3: magnitude=569; 4: magnitude=724; 5: magnitude=851;
                6: magnitude=946; 7: magnitude=1004; default: magnitude=1024;
            endcase
            sin32 = phase[4] ? -magnitude : magnitude;
        end
    endfunction
    reg [9:0] symbol_addr;
    reg [3:0] symbol_index;
    reg [4:0] bin_index, phase;
    wire signed [11:0] cosine = sin32(phase + 5'd8), sine = sin32(phase);
    reg signed [27:0] i_cos, q_sin, q_cos, i_sin;
    reg signed [32:0] sum_i, sum_q;
    wire signed [22:0] bin_i = sum_i[32:10], bin_q = sum_q[32:10];
    wire signed [23:0] pilot_ii = PILOT_I[bin_index] ? -bin_i : bin_i;
    wire signed [23:0] pilot_qq = PILOT_Q[bin_index] ? -bin_q : bin_q;
    wire signed [23:0] pilot_iq = PILOT_I[bin_index] ? -bin_q : bin_q;
    wire signed [23:0] pilot_qi = PILOT_Q[bin_index] ? -bin_i : bin_i;
    reg signed [23:0] channel_i [0:31], channel_q [0:31];
    reg signed [46:0] eq_ii, eq_qq, eq_qi, eq_iq;
    wire signed [47:0] decision_i = eq_ii + eq_qq, decision_q = eq_qi - eq_iq;
    wire [1:0] bits_rx = {decision_i[47], decision_q[47]};
    reg [5:0] partial_byte, byte_index;
    reg [7:0] packet [0:63];
    reg [5:0] cursor, crc_offset;
    reg [31:0] crc;
    function [31:0] crc32_byte(input [31:0] previous, input [7:0] octet);
        integer b;
        reg [31:0] next_crc;
        begin
            next_crc = previous ^ {24'b0, octet};
            for (b=0; b<8; b=b+1)
                next_crc = (next_crc >> 1) ^ (next_crc[0] ? 32'hedb88320 : 32'b0);
            crc32_byte = next_crc;
        end
    endfunction
    wire [31:0] received_crc = {packet[crc_offset], packet[crc_offset+1],
                                packet[crc_offset+2], packet[crc_offset+3]};

    always @(posedge clk) begin
        byte_valid <= 0;
        frame_done <= 0;
        if (!enable) begin
            state <= CAPTURE;
            write_addr <= 0;
            crc_ok <= 0;
            sample_lane <= 0;
        end else case (state)
            CAPTURE: begin
                // Restart the window on a gap so sample times stay contiguous.
                if (!sample_valid) write_addr <= 0;
                else begin
                    write_addr <= write_addr + 1'b1;
                    if (write_addr == 1023) begin
                        candidate <= 0;
                        best_score <= 0;
                        best_offset <= 0;
                        corr_i <= 0;
                        corr_q <= 0;
                        read_addr <= 0;
                        tap <= 0;
                        transform <= 0;
                        state <= READ_DELAY;
                    end
                end
            end
            READ_DELAY: state <= transform ? DFT_MUL : CORRELATE;
            CORRELATE: begin
                corr_i <= corr_i + di_i + dq_q;
                corr_q <= corr_q + di_q - dq_i;
                tap <= tap + 1'b1;
                read_addr <= read_addr + 1'b1;
                state <= (tap == 31) ? SCORE : READ_DELAY;
            end
            SCORE: begin
                score <= corr_i*corr_i + corr_q*corr_q;
                state <= PICK;
            end
            PICK: begin
                if (new_best) begin
                    best_offset <= candidate;
                    best_score <= score;
                end
                tap <= 0;
                if (candidate == 503) begin
                    // From delimiter start: 32 delimiter, 40 first pilot,
                    // 8 CP. Data symbols follow this pilot every 40 samples.
                    symbol_addr <= winner + 10'd80;
                    read_addr <= winner + 10'd80;
                    symbol_index <= 0;
                    bin_index <= 0;
                    byte_index <= 0;
                    phase <= 0;
                    sum_i <= 0;
                    sum_q <= 0;
                    transform <= 1;
                end else begin
                    candidate <= candidate + 1'b1;
                    read_addr <= candidate + 10'd1;
                    corr_i <= 0;
                    corr_q <= 0;
                end
                state <= READ_DELAY;
            end
            DFT_MUL: begin
                i_cos <= xi*cosine;
                q_sin <= xq*sine;
                q_cos <= xq*cosine;
                i_sin <= xi*sine;
                state <= DFT_SUM;
            end
            DFT_SUM: begin
                sum_i <= sum_i + i_cos + q_sin;
                sum_q <= sum_q + q_cos - i_sin;
                tap <= tap + 1'b1;
                phase <= phase + bin_index;
                read_addr <= read_addr + 1'b1;
                state <= (tap == 31) ? BIN : READ_DELAY;
            end
            BIN: begin
                if (symbol_index == 0) begin
                    // H proportional to Ypilot * conj(Xpilot).
                    channel_i[bin_index] <= pilot_ii + pilot_qq;
                    channel_q[bin_index] <= pilot_iq - pilot_qi;
                end else begin
                    // Only the quadrant of Ydata * conj(H) is needed.
                    eq_ii <= bin_i * channel_i[bin_index];
                    eq_qq <= bin_q * channel_q[bin_index];
                    eq_qi <= bin_q * channel_i[bin_index];
                    eq_iq <= bin_i * channel_q[bin_index];
                end
                state <= SLICE;
            end
            SLICE: begin
                if (symbol_index != 0) begin
                    partial_byte <= {partial_byte[3:0], bits_rx};
                    if (bin_index[1:0] == 3) begin
                        packet[byte_index] <= {partial_byte, bits_rx};
                        byte_index <= byte_index + 1'b1;
                    end
                end
                tap <= 0;
                phase <= 0;
                sum_i <= 0;
                sum_q <= 0;
                bin_index <= bin_index + 1'b1;
                if (bin_index == 31) begin
                    symbol_addr <= symbol_addr + 10'd40;
                    read_addr <= symbol_addr + 10'd40;
                    symbol_index <= symbol_index + 1'b1;
                end else read_addr <= symbol_addr;
                state <= (symbol_index == 8 && bin_index == 31) ? HEADER : READ_DELAY;
            end
            HEADER: begin
                if ({packet[0],packet[1],packet[2],packet[3],packet[4]} != 40'h4146443101 ||
                    packet[9] != 0 || packet[10] > 49) begin
                    crc_ok <= 0;
                    frame_done <= 1;
                    sample_lane <= sample_lane + 1'b1;
                    state <= CAPTURE;
                end else begin
                    cursor <= 0;
                    crc_offset <= 6'd11 + packet[10][5:0];
                    crc <= 32'hffffffff;
                    state <= CRC_BYTE;
                end
            end
            CRC_BYTE: begin
                crc <= crc32_byte(crc, packet[cursor]);
                cursor <= cursor + 1'b1;
                if (cursor + 6'd1 == crc_offset) state <= CHECK;
            end
            CHECK: begin
                crc_ok <= (~crc == received_crc);
                if (~crc != received_crc) sample_lane <= sample_lane + 1'b1;
                frame_done <= 1;
                cursor <= 11;
                state <= (~crc == received_crc && crc_offset != 11) ? EMIT : CAPTURE;
            end
            EMIT: begin
                byte_valid <= 1;
                byte_data <= packet[cursor];
                cursor <= cursor + 1'b1;
                if (cursor + 6'd1 == crc_offset) state <= CAPTURE;
            end
            default: begin
                write_addr <= 0;
                state <= CAPTURE;
            end
        endcase
    end
endmodule
