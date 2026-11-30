// i2s_tx.sv
// I2S transmit master (codec in slave mode), 24-bit samples in 32-bit slots.
// Runs in the MCLK domain at 256 fs:
//
//   BCLK  = MCLK / 4   = 64 fs
//   LRCLK = MCLK / 256 =    fs   (0 = left, 1 = right)


module i2s_tx (
    input  logic        clk,       // MCLK, 256 fs
    input  logic        rst,
    input  logic [23:0] tx_left,
    input  logic [23:0] tx_right,
    output logic        frame,
    output logic        bclk,
    output logic        lrclk,
    output logic        pbdat
);

    logic [7:0]  cnt;
    wire  [7:0]  nxt = cnt + 8'd1;
    logic [23:0] l_lat, r_lat;

    // Slot n = c[6:2] (0..31), channel = c[7]
    //   n = 0     : 1-bit I2S delay
    //   n = 1..24 : word bit (24 - n), MSB first
    //   n > 24    : zero padding
    function automatic logic tx_bit(input logic [7:0] c, input logic [23:0] wl, wr);
        logic [4:0]  n;
        logic [23:0] w;
        n = c[6:2];
        w = c[7] ? wr : wl;
        if (n >= 5'd1 && n <= 5'd24) return w[5'd24 - n];
        else                         return 1'b0;
    endfunction

    always_ff @(posedge clk) begin
        frame <= 1'b0;
        if (rst) begin
            cnt   <= 8'd0;
            bclk  <= 1'b0;
            lrclk <= 1'b0;
            pbdat <= 1'b0;
            l_lat <= 24'd0;
            r_lat <= 24'd0;
        end else begin
            cnt   <= nxt;
            bclk  <= nxt[1];
            lrclk <= nxt[7];
            if (nxt == 8'd0) begin
                l_lat <= tx_left;
                r_lat <= tx_right;
                pbdat <= 1'b0;
                frame <= 1'b1;
            end else begin
                pbdat <= tx_bit(nxt, l_lat, r_lat);
            end
        end
    end

endmodule
