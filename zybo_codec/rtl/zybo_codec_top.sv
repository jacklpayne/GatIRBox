// zybo_codec_top.sv
// Zybo Z7-10 cascaded-IR guitar demo (PL only).
//
//   LINE IN -> SSM2603 ADC -> i2s_rx -> ir_engine -> i2s_tx -> DAC -> HPH OUT
//
// The FPGA is the I2S master at 48 kHz. Audio runs on MCLK (12.288 MHz), the
// IR engines on FCLK (127 MHz). Mono: the left input (guitar tip) goes to both
// outputs. The MCU loads the three IRs and sets their mixes over SPI on Pmod
// JE. From reset every stage is fully wet with a unit-impulse IR, so audio
// passes through until an IR is loaded, and a loaded IR is heard at once.
// Stage 2 also starts with a test echo: -6 dB at 0.5 s (ir_pkg::ECHO_TAP2).
//
//   SW0  audio on               LD0  codec configured
//   SW1  stage 0 on             LD1  SPI CS low (held 0.25 s)
//   SW2  stage 1 on             LD2  input above -40 dBFS
//   SW3  stage 2 on             LD3  IR2 frame ended (1 s): solid if it carried
//                                    1000+ words, blinking if fewer
//
// A stage switched down is bypassed (forced dry); switched up, it follows the
// MCU's mix.

module zybo_codec_top (
    input  logic       sysclk,                  // 125 MHz
    input  logic [3:0] sw,
    output logic [3:0] led,

    output logic       ac_mclk,
    output logic       ac_bclk,
    output logic       ac_pblrc,
    output logic       ac_reclrc,
    output logic       ac_pbdat,
    input  logic       ac_recdat,
    output logic       ac_muten,
    inout  wire        ac_scl,
    inout  wire        ac_sda,

    input  logic       spi_sck,                 // from the MCU
    input  logic       spi_mosi,
    input  logic       spi_cs_n
);

    localparam bit [5:0] LINE_GAIN = 6'h1F;      // line-in PGA, 1.5 dB steps, 0x17 = 0 dB

    // ---------------- clocks ----------------
    // VCO = 125 / 7 * 42.75 = 763.39 MHz, MCLK = VCO / 62.125, FCLK = VCO / 6
    logic clkfb, mclk_u, fclk_u, mclk, fclk, locked;

    MMCME2_BASE #(
        .CLKIN1_PERIOD    (8.0),
        .DIVCLK_DIVIDE    (7),
        .CLKFBOUT_MULT_F  (42.75),
        .CLKOUT0_DIVIDE_F (62.125),
        .CLKOUT1_DIVIDE   (6)
    ) u_mmcm (
        .CLKIN1 (sysclk), .CLKFBIN (clkfb), .CLKFBOUT (clkfb),
        .CLKOUT0 (mclk_u), .CLKOUT1 (fclk_u), .LOCKED (locked),
        .PWRDWN (1'b0), .RST (1'b0),
        .CLKOUT0B (), .CLKOUT1B (), .CLKOUT2 (), .CLKOUT2B (), .CLKOUT3 (), .CLKOUT3B (),
        .CLKOUT4 (), .CLKOUT5 (), .CLKOUT6 (), .CLKFBOUTB ()
    );

    BUFG u_bufm (.I(mclk_u), .O(mclk));
    BUFG u_buff (.I(fclk_u), .O(fclk));

    ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) u_mclk_out (
        .Q(ac_mclk), .C(mclk), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0)
    );

    // ---------------- reset, switches ----------------
    logic [3:0] rst_sr = 4'hF;
    always_ff @(posedge mclk or negedge locked)
        if (!locked) rst_sr <= 4'hF;
        else         rst_sr <= {rst_sr[2:0], 1'b0};
    wire rst = rst_sr[3];

    logic [3:0] sw_d;
    for (genvar k = 0; k < 4; k++) begin : db
        debounce u_db (.clk(mclk), .in(sw[k]), .out(sw_d[k]));
    end

    // ---------------- codec control ----------------
    logic init_done, init_err, scl_low, sda_low, sda_in;

    ssm2603_init #(.LINVOL(LINE_GAIN)) u_init (
        .clk(mclk), .rst(rst), .done(init_done), .err(init_err),
        .scl_low(scl_low), .sda_low(sda_low), .sda_in(sda_in)
    );

    assign ac_muten = init_done;                 // muted until configured

    OBUFT u_scl (.O(ac_scl), .I(1'b0), .T(~scl_low));
    IOBUF u_sda (.IO(ac_sda), .I(1'b0), .T(~sda_low), .O(sda_in));

    // ---------------- audio ----------------
    logic               frame, bclk, lrclk, rx_valid;
    logic signed [23:0] guitar, processed;

    i2s_rx u_rx (
        .clk(mclk), .rst(rst), .bclk(bclk), .lrclk(lrclk), .recdat(ac_recdat),
        .rx_left(guitar), .rx_right(), .valid(rx_valid)
    );

    logic       spi_active;
    wire  [2:0] ir_hdr, ir_end, ir_full;

    ir_engine u_ir (
        .mclk(mclk), .fclk(fclk), .rst(rst),
        .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_cs_n(spi_cs_n),
        .frame(frame), .x(guitar), .bypass(~sw_d[3:1]),
        .s(), .out(processed), .done(),
        .spi_active(spi_active), .ir_hdr(ir_hdr),
        .ir_end(ir_end), .ir_full(ir_full)
    );

    // ---------------- SPI debug LEDs (FCLK) ----------------
    logic [24:0] cs_hold  = '0;                 // 0.25 s = 31.8M FCLK cycles
    logic [26:0] ir2_hold = '0;                 // 1 s = 127.2M FCLK cycles
    logic        ir2_full = 1'b0;

    always_ff @(posedge fclk) begin
        if (spi_active)         cs_hold  <= 25'd31_808_000;
        else if (cs_hold != 0)  cs_hold  <= cs_hold - 1'b1;
        if (ir_end[2]) begin
            ir2_hold <= 27'd127_232_000;
            ir2_full <= ir_full[2];
        end else if (ir2_hold != 0) begin
            ir2_hold <= ir2_hold - 1'b1;
        end
    end

    // solid, or about 8 Hz (bit 23 of the countdown) for a short frame
    wire ir2_led = (ir2_hold != 0) && (ir2_full || ir2_hold[23]);

    wire [23:0] out = sw_d[0] ? processed : 24'd0;

    i2s_tx u_tx (
        .clk(mclk), .rst(rst), .tx_left(out), .tx_right(out),
        .frame(frame), .bclk(bclk), .lrclk(lrclk), .pbdat(ac_pbdat)
    );

    assign ac_bclk   = bclk;
    assign ac_pblrc  = lrclk;
    assign ac_reclrc = lrclk;

    // ---------------- input level LED, 170 ms hold ----------------
    wire  [23:0] mag = guitar[23] ? -guitar : guitar;
    logic [12:0] sig_hold;

    always_ff @(posedge mclk)
        if (rst)           sig_hold <= '0;
        else if (rx_valid) sig_hold <= (mag > 24'h014000) ? 13'h1FFF : sig_hold - (sig_hold != 0);

    assign led = {ir2_led, |sig_hold, cs_hold != 0, init_done};

endmodule
