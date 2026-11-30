// spi_test.sv
// Standalone check of the Pico -> FPGA SPI link, with spi_rx on the 125 MHz
// sysclk and no MMCM.
//
// LD0  received TEST_WORD (lit for about 250 ms per word)
// LD1  received any other word: bits arrive but are wrong (order, mode, slip)
// LD2  CS low
// LD3  heartbeat, about 1 Hz

module spi_test #(
    parameter int              WORD_W    = ir_pkg::WORD_W,
    parameter bit [WORD_W-1:0] TEST_WORD = 'h00AF,
    parameter int              HOLD      = 31250000  // LD0 / LD1 on-time, sysclk cycles
)(
    input  logic       sysclk,                  // 125 MHz
    input  logic       spi_sck,
    input  logic       spi_mosi,
    input  logic       spi_cs_n,
    output logic [3:0] led
);

    logic [WORD_W-1:0] word;
    logic              word_valid, cs_fall, cs_rise;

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
    logic [24:0] hit  = '0, miss = '0;
    logic        cs   = 1'b0;
    logic [26:0] beat = '0;

    always_ff @(posedge sysclk) begin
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
