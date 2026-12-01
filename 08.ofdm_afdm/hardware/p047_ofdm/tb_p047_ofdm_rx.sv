`timescale 1ns/1ps
module tb_p047_ofdm_rx;
    reg clk = 0;
    always #5 clk = ~clk;
    reg tx_enable = 0, enable = 0, sample_valid = 1;
    wire [127:0] tx_word;
    wire tx_valid, first_beat;
    p047_ofdm_replay tx (.clk(clk), .enable(tx_enable), .ready(1'b1),
                         .tx_word(tx_word), .valid(tx_valid), .first_beat(first_beat));
    wire byte_valid, frame_done, crc_ok;
    wire [1:0] sample_lane;
    wire [7:0] byte_data;
    reg signed [15:0] sample_i, sample_q;
    p047_ofdm_rx rx (.*);

    reg [7:0] expected [0:49];  // payload length, payload, zero padding
    reg [127:0] rom [0:503];
    integer tx_index = 0;
    wire signed [15:0] i0 = tx_word[15:0], q0 = tx_word[31:16];
    reg signed [15:0] prev_i = 0, prev_q = 0;
    integer mode = 0, delta_i = 0, delta_q = 0;
    // Model a half-baseband-sample shift of the ADC sampling grid in mode 4.
    // Carry across the beat boundary so the four samples remain contiguous.
    reg [127:0] previous_beat = 0;
    wire [255:0] delayed_stream = {tx_word, previous_beat};
    wire [3:0] shifted_lane = 4'd2 + sample_lane;
    always @(posedge clk) begin
        previous_beat <= tx_word;
        prev_i <= i0;
        prev_q <= q0;
        if (!tx_valid || tx_index == 503) tx_index <= 0;
        else tx_index <= tx_index + 1;
    end
    always @* begin
        sample_i = i0;
        sample_q = q0;
        case (mode)
            1: begin // 90-degree carrier phase, attenuation, one delayed echo
                sample_i = -(q0 >>> 1) + (prev_i >>> 3);
                sample_q =  (i0 >>> 1) + (prev_q >>> 3);
            end
            2: begin // invert bin 16, block 1: change byte 12, preserve header
                if (tx_index >= 224 && tx_index < 256) begin
                    sample_i = i0 + ((tx_index % 2 == 0) ? -delta_i : delta_i);
                    sample_q = q0 + ((tx_index % 2 == 0) ? -delta_q : delta_q);
                end
            end
            3: begin sample_i = 0; sample_q = 0; end
            4: begin
                sample_i = delayed_stream[32*shifted_lane +: 16];
                sample_q = delayed_stream[32*shifted_lane+16 +: 16];
            end
        endcase
    end

    task automatic check_window(input integer test_mode, input integer offset,
                                input bit expect_good);
        integer n, attempts;
        reg [1:0] lane_before;
        begin
            @(negedge clk);
            enable = 0;
            mode = test_mode;
            repeat (offset) @(negedge clk);
            enable = 1;
            if (test_mode == 1) begin
                repeat (57) @(negedge clk);
                sample_valid = 0;
                @(negedge clk);
                sample_valid = 1;
            end
            attempts = 0;
            do begin
                lane_before = sample_lane;
                do @(negedge clk); while (!frame_done);
                attempts = attempts + 1;
                if (sample_lane !== (crc_ok ? lane_before : 2'(lane_before + 1)))
                    $fatal(1, "Unexpected ADC sampling lane after frame");
                if (!crc_ok && byte_valid) $fatal(1, "Unexpected bytes from invalid frame");
            end while (test_mode == 4 && !crc_ok && attempts < 4);
            if (crc_ok !== expect_good || byte_valid !== 0)
                $fatal(1, "mode %0d: unexpected frame status crc=%b", mode, crc_ok);
            if (expect_good)
                for (n=0; n<expected[0]; n=n+1) begin
                    @(negedge clk);
                    if (byte_valid !== 1 || byte_data !== expected[1+n])
                        $fatal(1, "mode %0d byte %0d: got %02x expected %02x",
                               mode, n, byte_data, expected[1+n]);
                end
            @(negedge clk);
            if (byte_valid !== 0) $fatal(1, "Unexpected additional byte");
            $display("RX mode=%0d CRC=%b expected_bytes=%0d attempts=%0d lane=%0d",
                     mode,crc_ok,expect_good ? expected[0] : 0,attempts,sample_lane);
        end
    endtask

    initial begin
        $readmemh("ofdm_expected.mem", expected);
        $readmemh("ofdm_tx.mem", rom);
        if ((^expected[0]) === 1'bx || expected[0] > 49)
            $fatal(1, "Missing or invalid expected payload");
        for (integer n=0; n<32; n=n+1) begin
            delta_i += (n%2 == 0 ? 1 : -1) * $signed(rom[224+n][15:0]);
            delta_q += (n%2 == 0 ? 1 : -1) * $signed(rom[224+n][31:16]);
        end
        delta_i = delta_i / 16;
        delta_q = delta_q / 16;
        @(negedge clk);
        tx_enable = 1;
        check_window(0, 173, 1);
        check_window(1, 409, 1);
        check_window(2, 291, 0);
        check_window(3, 12, 0);
        check_window(4, 97, 1);
        $display("P047 OFDM PL RX PASS");
        $finish;
    end
    initial begin
        repeat (600000) @(posedge clk);
        $fatal(1, "Receiver simulation timeout");
    end
endmodule
