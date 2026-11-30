// spi_rx.sv
// Write-only SPI slave, mode 0, MSB first, WORD_W-bit words. SCK, MOSI and CS
// are oversampled by clk through 2-FF synchronizers, so SCK must stay below
// about clk / 8 (15 MHz at 125 MHz). All three see the same delay, so their
// order is kept: MOSI is taken as it was at each rising SCK edge.
//
// The bit counter is held at 0 while CS is high, so a partial word when CS
// rises is dropped and every frame starts on a word boundary. SCK may pause
// while CS is low. The last word_valid of a frame comes before its cs_rise.

module spi_rx #(
    parameter int WORD_W = ir_pkg::WORD_W
)(
    input  logic              clk,
    input  logic              rst,
    input  logic              sck,
    input  logic              mosi,
    input  logic              cs_n,
    output logic [WORD_W-1:0] word       = '0,
    output logic              word_valid = 1'b0,  // pulse, word updated
    output logic              cs_fall    = 1'b0,  // pulse, frame start
    output logic              cs_rise    = 1'b0   // pulse, frame end
);

    (* ASYNC_REG = "TRUE" *) logic [1:0] sck_s  = 2'b00;
    (* ASYNC_REG = "TRUE" *) logic [1:0] mosi_s = 2'b00;
    (* ASYNC_REG = "TRUE" *) logic [1:0] cs_s   = 2'b11;
    logic                                sck_d  = 1'b0;
    logic                                cs_d   = 1'b1;

    logic [WORD_W-2:0]         sh = '0;
    logic [$clog2(WORD_W)-1:0] n  = '0;         // bit of the next SCK rise

    wire [WORD_W-1:0] w = {sh, mosi_s[1]};

    always_ff @(posedge clk) begin
        sck_s  <= {sck_s[0], sck};
        mosi_s <= {mosi_s[0], mosi};
        cs_s   <= {cs_s[0], cs_n};
        sck_d  <= sck_s[1];
        cs_d   <= cs_s[1];

        word_valid <= 1'b0;
        cs_fall    <= cs_d & ~cs_s[1] & ~rst;
        cs_rise    <= ~cs_d & cs_s[1] & ~rst;

        if (rst || cs_s[1]) begin
            n <= '0;
        end else if (sck_s[1] & ~sck_d) begin
            sh <= w[WORD_W-2:0];
            if (n == WORD_W - 1) begin
                n          <= '0;
                word       <= w;
                word_valid <= 1'b1;
            end else begin
                n <= n + 1'b1;
            end
        end
    end

endmodule
