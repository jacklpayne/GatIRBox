// ir_engine.sv
// The MCU-controlled IR cascade: spi_rx (8-bit transfers) and ir_ctrl on FCLK
// turn SPI frames into coefficient loads and mix targets for ir_cascade's
// three stages.
// bypass[n] (MCLK) also forces stage n dry, on top of ir_ctrl's force_dry
// during an IRn load.

module ir_engine #(
    parameter int NLANES0   = ir_pkg::NLANES0,
    parameter int TAPS_AW0  = ir_pkg::TAPS_AW0,
    parameter int NLANES1   = ir_pkg::NLANES1,
    parameter int TAPS_AW1  = ir_pkg::TAPS_AW1,
    parameter int NLANES2   = ir_pkg::NLANES2,
    parameter int TAPS_AW2  = ir_pkg::TAPS_AW2,
    parameter int RAMP      = 64,
    parameter int WORD_W    = ir_pkg::WORD_W,
    parameter int COEF_W    = ir_pkg::COEF_W,
    parameter int COEF_FRAC = ir_pkg::COEF_FRAC,
    parameter int ECHO_TAP0 = ir_pkg::ECHO_TAP0,
    parameter int ECHO_TAP1 = ir_pkg::ECHO_TAP1,
    parameter int ECHO_TAP2 = ir_pkg::ECHO_TAP2,
    parameter int ECHO_GAIN = ir_pkg::ECHO_GAIN,
    parameter int MIN_WORDS = 1000,

    localparam int LANE_W = ir_pkg::lane_w(ir_pkg::max3(NLANES0, NLANES1, NLANES2)),
    localparam int ADDR_W = ir_pkg::max3(TAPS_AW0, TAPS_AW1, TAPS_AW2)
)(
    input  logic               mclk,
    input  logic               fclk,
    input  logic               rst,             // MCLK domain

    input  logic               spi_sck,         // from the MCU, asynchronous
    input  logic               spi_mosi,
    input  logic               spi_cs_n,

    input  logic               frame,           // MCLK, as ir_cascade
    input  logic signed [23:0] x,
    input  logic [2:0]         bypass,          // MCLK, force stage n dry
    output logic signed [23:0] s [3],
    output logic signed [23:0] out,
    output logic [2:0]         done,

    output logic               spi_active = 1'b0,  // FCLK: CS low (debug)
    output wire  [2:0]         ir_hdr,          // FCLK pulse: IRn header (debug)
    output wire  [2:0]         ir_end,          // FCLK pulse: IRn frame ended (debug)
    output wire  [2:0]         ir_full          // with ir_end: >= MIN_WORDS words (debug)
);

    // ---------------- SPI -> coefficient writes, mix targets ----------------
    logic [7:0] rx_byte;
    logic       rx_valid, cs_fall, cs_rise;

    spi_rx #(.WORD_W(8)) u_rx (
        .clk(fclk), .rst(1'b0), .sck(spi_sck), .mosi(spi_mosi), .cs_n(spi_cs_n),
        .word(rx_byte), .word_valid(rx_valid), .cs_fall(cs_fall), .cs_rise(cs_rise)
    );

    wire  [2:0]              cwe;
    wire  [2:0][LANE_W-1:0]  clane;
    wire  [2:0][ADDR_W-1:0]  caddr;
    wire  [2:0][COEF_W-1:0]  cdata;
    logic [2:0][WORD_W-1:0]  mix_target;
    logic [2:0]              loading;

    ir_ctrl #(
        .NLANES0(NLANES0), .TAPS_AW0(TAPS_AW0), .NLANES1(NLANES1), .TAPS_AW1(TAPS_AW1),
        .NLANES2(NLANES2), .TAPS_AW2(TAPS_AW2), .WORD_W(WORD_W), .COEF_W(COEF_W),
        .MIN_WORDS(MIN_WORDS)
    ) u_ctrl (
        .fclk(fclk), .mclk(mclk), .rst(rst),
        .rx_byte(rx_byte), .rx_valid(rx_valid), .cs_fall(cs_fall), .cs_rise(cs_rise),
        .cwe(cwe), .clane(clane), .caddr(caddr), .cdata(cdata),
        .mix_target(mix_target), .force_dry(loading), .ir_hdr(ir_hdr),
        .ir_end(ir_end), .ir_full(ir_full)
    );

    always_ff @(posedge fclk)
        if (cs_fall)      spi_active <= 1'b1;
        else if (cs_rise) spi_active <= 1'b0;

    // ---------------- cascade ----------------
    ir_cascade #(
        .NLANES0(NLANES0), .TAPS_AW0(TAPS_AW0), .NLANES1(NLANES1), .TAPS_AW1(TAPS_AW1),
        .NLANES2(NLANES2), .TAPS_AW2(TAPS_AW2), .RAMP(RAMP),
        .WORD_W(WORD_W), .COEF_W(COEF_W), .COEF_FRAC(COEF_FRAC),
        .ECHO_TAP0(ECHO_TAP0), .ECHO_TAP1(ECHO_TAP1), .ECHO_TAP2(ECHO_TAP2), .ECHO_GAIN(ECHO_GAIN)
    ) u_cascade (
        .mclk(mclk), .fclk(fclk), .rst(rst), .frame(frame), .x(x),
        .mix_target(mix_target), .force_dry(loading | bypass),
        .s(s), .out(out), .done(done),
        .cwe(cwe), .clane(clane), .caddr(caddr), .cdata(cdata)
    );

endmodule
