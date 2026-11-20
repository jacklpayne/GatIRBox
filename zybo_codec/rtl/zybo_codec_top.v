// zybo_codec_top.v
// Zybo Z7-10 cascaded-IR guitar demo (PL only).
//
//   LINE IN -> SSM2603 ADC -> i2s_rx -> ir_cascade -> i2s_tx -> DAC -> HPH OUT
//
// The FPGA is the I2S master at 48 kHz. Audio runs on MCLK (12.288 MHz), the
// IR engines on FCLK (127 MHz). Mono: the left input (guitar tip) goes to both
// outputs.
//
//   SW0  audio on               LD0  codec configured
//   SW1  stage 1 (plate)        LD1  codec I2C NACK
//   SW2  stage 2 (comb)         LD2  input above -40 dBFS
//   SW3  125 Hz test tone       LD3  input above -1 dBFS

module zybo_codec_top (
    input  wire       sysclk,                   // 125 MHz
    input  wire [3:0] sw,
    output wire [3:0] led,

    output wire       ac_mclk,
    output wire       ac_bclk,
    output wire       ac_pblrc,
    output wire       ac_reclrc,
    output wire       ac_pbdat,
    input  wire       ac_recdat,
    output wire       ac_muten,
    inout  wire       ac_scl,
    inout  wire       ac_sda
);

    localparam [5:0] LINE_GAIN = 6'h1F;          // line-in PGA, 1.5 dB steps, 0x17 = 0 dB

    // ---------------- clocks ----------------
    // VCO = 125 / 7 * 42.75 = 763.39 MHz, MCLK = VCO / 62.125, FCLK = VCO / 6
    wire clkfb, mclk_u, fclk_u, mclk, fclk, locked;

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
    reg [3:0] rst_sr = 4'hF;
    always @(posedge mclk or negedge locked)
        if (!locked) rst_sr <= 4'hF;
        else         rst_sr <= {rst_sr[2:0], 1'b0};
    wire rst = rst_sr[3];

    wire [3:0] sw_d;
    genvar k;
    generate
        for (k = 0; k < 4; k = k + 1) begin : db
            debounce u_db (.clk(mclk), .in(sw[k]), .out(sw_d[k]));
        end
    endgenerate

    // ---------------- codec control ----------------
    wire init_done, init_err, scl_low, sda_low, sda_in;

    ssm2603_init #(.LINVOL(LINE_GAIN)) u_init (
        .clk(mclk), .rst(rst), .done(init_done), .err(init_err),
        .scl_low(scl_low), .sda_low(sda_low), .sda_in(sda_in)
    );

    assign ac_muten = init_done;                 // muted until configured

    OBUFT u_scl (.O(ac_scl), .I(1'b0), .T(~scl_low));
    IOBUF u_sda (.IO(ac_sda), .I(1'b0), .T(~sda_low), .O(sda_in));

    // ---------------- audio ----------------
    wire               frame, bclk, lrclk, rx_valid;
    wire signed [23:0] guitar, processed;

    i2s_rx u_rx (
        .clk(mclk), .rst(rst), .bclk(bclk), .lrclk(lrclk), .recdat(ac_recdat),
        .rx_left(guitar), .rx_right(), .valid(rx_valid)
    );

    ir_cascade u_ir (
        .mclk(mclk), .fclk(fclk), .rst(rst), .frame(frame), .x(guitar),
        .on1(sw_d[1]), .on2(sw_d[2]), .s1(), .out(processed), .done1(), .done2()
    );

    // 125 Hz square at -12 dBFS: sign flips every 192 frames
    reg [7:0] div;
    reg       ph;
    always @(posedge mclk)
        if (rst) begin
            div <= 0;
            ph  <= 0;
        end else if (frame) begin
            div <= (div == 8'd191) ? 8'd0 : div + 8'd1;
            if (div == 8'd191) ph <= ~ph;
        end

    wire [23:0] tone = ph ? 24'h200000 : 24'hE00000;
    wire [23:0] out  = !sw_d[0] ? 24'd0 : sw_d[3] ? tone : processed;

    i2s_tx u_tx (
        .clk(mclk), .rst(rst), .tx_left(out), .tx_right(out),
        .frame(frame), .bclk(bclk), .lrclk(lrclk), .pbdat(ac_pbdat)
    );

    assign ac_bclk   = bclk;
    assign ac_pblrc  = lrclk;
    assign ac_reclrc = lrclk;

    // ---------------- input level LEDs, 170 ms hold ----------------
    wire [23:0] mag = guitar[23] ? -guitar : guitar;
    reg  [12:0] sig_hold, clip_hold;

    always @(posedge mclk)
        if (rst) begin
            sig_hold  <= 0;
            clip_hold <= 0;
        end else if (rx_valid) begin
            sig_hold  <= (mag > 24'h014000) ? 13'h1FFF : sig_hold  - (sig_hold  != 0);
            clip_hold <= (mag > 24'h720000) ? 13'h1FFF : clip_hold - (clip_hold != 0);
        end

    assign led = {|clip_hold, |sig_hold, init_err, init_done};

endmodule
