// spi_test.v
// Standalone check of the Pico -> FPGA SPI link, with spi_rx on the 125 MHz
// sysclk and no MMCM.
//
// LD0  received TEST_WORD (lit for about 250 ms per word)
// LD1  received any other word: bits arrive but are wrong (order, mode, slip)
// LD2  CS low
// LD3  heartbeat, about 1 Hz

module spi_test #(
    parameter integer      WORD_W    = 16,
    parameter [WORD_W-1:0] TEST_WORD = 16'h00AF,
    parameter integer      HOLD      = 31250000  // LD0 / LD1 on-time, sysclk cycles
)(
    input  wire       sysclk,                   // 125 MHz
    input  wire       spi_sck,
    input  wire       spi_mosi,
    input  wire       spi_cs_n,
    output wire [3:0] led
);

    wire [WORD_W-1:0] word;
    wire              word_valid, cs_fall, cs_rise;

    spi_rx #(.WORD_W(WORD_W)) u_rx (
        .clk        (sysclk),
        .rst        (1'b0),
        .sck        (spi_sck),
        .mosi       (spi_mosi),
        .cs_n       (spi_cs_n),
        .word       (word),
        .word_valid (word_valid),
        .cs_fall    (cs_fall),
        .cs_rise    (cs_rise)
    );

    // ---------------- LEDs ----------------
    reg [24:0] hit  = 0, miss = 0;
    reg        cs   = 1'b0;
    reg [26:0] beat = 0;

    always @(posedge sysclk) begin
        beat <= beat + 1'b1;

        if (word_valid && word == TEST_WORD) hit  <= HOLD;
        else if (hit != 0)                   hit  <= hit - 1'b1;

        if (word_valid && word != TEST_WORD) miss <= HOLD;
        else if (miss != 0)                  miss <= miss - 1'b1;

        if (cs_fall) cs <= 1'b1;
        if (cs_rise) cs <= 1'b0;
    end

    assign led = {beat[26], cs, miss != 0, hit != 0};

endmodule
