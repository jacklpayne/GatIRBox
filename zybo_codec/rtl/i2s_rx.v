// i2s_rx.v
// I2S receive from the codec ADC, 24-bit words in 32-bit slots, using the
// BCLK / LRCLK that i2s_tx generates in the same MCLK domain. RECDAT is
// sampled at the BCLK rising edge, about 160 ns after the codec changes it.

module i2s_rx (
    input  wire        clk,                     // MCLK
    input  wire        rst,
    input  wire        bclk,
    input  wire        lrclk,                   // 0 = left
    input  wire        recdat,
    output reg  [23:0] rx_left,
    output reg  [23:0] rx_right,
    output reg         valid                    // pulse when rx_right updates
);

    (* IOB = "TRUE" *) reg din;
    reg        bclk_d, lr_last;
    reg [5:0]  n;                               // slot of the next BCLK rise, 63 = idle
    reg [22:0] sh;

    wire [23:0] word = {sh, din};

    always @(posedge clk) begin
        din    <= recdat;
        bclk_d <= bclk;
        valid  <= 1'b0;
        if (rst) begin
            lr_last  <= 1'b0;
            n        <= 6'd63;
            rx_left  <= 0;
            rx_right <= 0;
        end else if (bclk & ~bclk_d) begin
            lr_last <= lrclk;
            if (lrclk != lr_last) begin
                n <= 6'd1;                      // slot 0 is the I2S delay bit
            end else begin
                if (n != 6'd63) n <= n + 6'd1;
                if (n >= 6'd1 && n <= 6'd24) sh <= word[22:0];
                if (n == 6'd24) begin
                    if (lrclk) rx_right <= word;
                    else       rx_left  <= word;
                    valid <= lrclk;
                end
            end
        end
    end

endmodule
