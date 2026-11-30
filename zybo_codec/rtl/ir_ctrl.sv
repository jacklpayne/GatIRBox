// ir_ctrl.sv
// Decodes the MCU's SPI frames from spi_rx (bytes, FCLK) into coefficient
// writes for the three stages and mix values for their ir_mix (MCLK).
//
// Every CS-low frame starts with a header byte: [7:3] = HDR_SYNC (5'b10101),
// [2:0] = target, 0-2 = IR0-IR2, 3-5 = MIX0-MIX2, so 0xA8-0xAD. A bad sync or
// target 6-7 ignores the whole frame. The payload bytes that follow are taken
// WORD_W / 8 at a time, MSB first, as WORD_W-bit words; a partial word when CS
// rises is dropped.
//
// IRn: payload word k is tap k of stage n (top COEF_W bits). Words past
// N = NLANESn << TAPS_AWn are ignored. When CS rises, taps k..N-1 are written
// with zeros, one per clock, so a short IR always ends in zeros. An IRn frame
// while stage n is still filling is ignored; other stages are unaffected, as
// each has its own write port. force_dry[n] is high from the IRn header until
// stage n is complete.
//
// MIXn: the first payload word is stage n's mix target, unsigned Q0.WORD_W.
// Further words are ignored. Targets are all ones (fully wet) after reset, so
// a loaded IR is heard without a MIX frame; an unloaded stage holds an
// impulse and passes its input.
//
// MCLK crossing: each mix target goes through a hold register and toggle
// handshake (frames are microseconds apart, so the hold is stable long before
// the next one); force_dry through a 2-FF synchronizer.

module ir_ctrl #(
    parameter int NLANES0  = ir_pkg::NLANES0,
    parameter int TAPS_AW0 = ir_pkg::TAPS_AW0,
    parameter int NLANES1  = ir_pkg::NLANES1,
    parameter int TAPS_AW1 = ir_pkg::TAPS_AW1,
    parameter int NLANES2  = ir_pkg::NLANES2,
    parameter int TAPS_AW2 = ir_pkg::TAPS_AW2,
    parameter int WORD_W   = ir_pkg::WORD_W,
    parameter int COEF_W   = ir_pkg::COEF_W,
    parameter int MIN_WORDS = 1000,             // ir_full threshold (debug)

    localparam int LANE_W = ir_pkg::lane_w(ir_pkg::max3(NLANES0, NLANES1, NLANES2)),
    localparam int ADDR_W = ir_pkg::max3(TAPS_AW0, TAPS_AW1, TAPS_AW2)
)(
    input  logic                    fclk,
    input  logic                    mclk,
    input  logic                    rst,            // MCLK domain

    input  logic [7:0]              rx_byte,        // from spi_rx, FCLK
    input  logic                    rx_valid,
    input  logic                    cs_fall,
    input  logic                    cs_rise,

    output wire  [2:0]              cwe,            // to ir_cascade, FCLK
    output wire  [2:0][LANE_W-1:0]  clane,
    output wire  [2:0][ADDR_W-1:0]  caddr,
    output wire  [2:0][COEF_W-1:0]  cdata,

    output logic [2:0][WORD_W-1:0]  mix_target,     // MCLK
    output logic [2:0]              force_dry,

    output wire  [2:0]              ir_hdr,         // FCLK pulse: valid IRn header byte
    output wire  [2:0]              ir_end,         // FCLK pulse: IRn frame ended (CS rose)
    output wire  [2:0]              ir_full         // with ir_end: >= MIN_WORDS words written
);

    if (WORD_W < 8 || WORD_W % 8 != 0)
        $error("ir_ctrl: WORD_W = %0d must be a whole number of bytes", WORD_W);

    localparam int NL [3] = '{NLANES0, NLANES1, NLANES2};
    localparam int AW [3] = '{TAPS_AW0, TAPS_AW1, TAPS_AW2};
    localparam int N  [3] = '{NLANES0 << TAPS_AW0, NLANES1 << TAPS_AW1, NLANES2 << TAPS_AW2};
    localparam int KW     = $clog2(ir_pkg::max3(N[0], N[1], N[2]) + 1);

    // ---------------- FCLK reset ----------------
    (* ASYNC_REG = "TRUE" *) logic [2:0] rst_s = 3'b111;
    always_ff @(posedge fclk) rst_s <= {rst_s[1:0], rst};
    wire frst = rst_s[2];

    // ---------------- header ----------------
    logic hdr = 1'b0;                           // next byte is a header

    wire [2:0] tsel   = rx_byte[2:0];
    wire       hdr_ok = rx_valid && hdr && rx_byte[7:3] == ir_pkg::HDR_SYNC;

    always_ff @(posedge fclk)
        if (frst || cs_rise) hdr <= 1'b0;
        else if (cs_fall)    hdr <= 1'b1;
        else if (rx_valid)   hdr <= 1'b0;

    // ---------------- payload bytes -> words ----------------
    localparam int NB = WORD_W / 8;

    logic [WORD_W-1:0]         word;
    logic                      word_valid = 1'b0;
    logic [$clog2(NB+1)-1:0]   nb = '0;         // bytes of the current word so far

    wire [WORD_W+7:0] word_in = {word, rx_byte};

    always_ff @(posedge fclk) begin
        word_valid <= 1'b0;
        if (frst || cs_fall || cs_rise) begin
            nb <= '0;
        end else if (rx_valid && !hdr) begin
            word <= word_in[WORD_W-1:0];
            if (nb == NB - 1) begin
                nb         <= '0;
                word_valid <= 1'b1;
            end else begin
                nb <= nb + 1'b1;
            end
        end
    end

    // ---------------- per stage ----------------
    wire [2:0]              dry_f;
    wire [2:0][WORD_W-1:0]  mix_f;              // hold registers
    wire [2:0]              mix_t;              // toggles

    for (genvar n = 0; n < 3; n++) begin : stage
        logic [KW-1:0]       k;                 // next tap
        logic                loading  = 1'b0;   // IRn frame open
        logic                filling  = 1'b0;   // zero-filling k..N-1
        logic                dry      = 1'b0;
        logic                mix_wait = 1'b0;   // MIXn frame open, no value yet
        logic [WORD_W-1:0]   mix      = '1;
        logic                tog      = 1'b0;
        logic                we       = 1'b0;
        logic [LANE_W-1:0]   lane;
        logic [ADDR_W-1:0]   addr;
        logic [COEF_W-1:0]   data;
        logic                fend     = 1'b0;   // frame ended, with fbig
        logic                fbig     = 1'b0;

        wire in_range = (k < N[n]);

        always_ff @(posedge fclk) begin
            we   <= 1'b0;
            fend <= 1'b0;
            if (frst) begin
                loading  <= 1'b0;
                filling  <= 1'b0;
                dry      <= 1'b0;
                mix_wait <= 1'b0;
            end else begin
                // IR load: SPI words, then zeros to the end
                if (hdr_ok && tsel == n && !filling) begin
                    loading <= 1'b1;
                    k       <= '0;
                    dry     <= 1'b1;
                end else if ((loading && word_valid) || filling) begin
                    if (in_range) begin
                        we   <= 1'b1;
                        lane <= LANE_W'(k >> AW[n]);
                        addr <= ADDR_W'(k & ((1 << AW[n]) - 1));
                        data <= filling ? '0 : word[WORD_W-1 -: COEF_W];
                        k    <= k + 1'b1;
                    end
                    if (filling && k >= N[n] - 1) begin
                        filling <= 1'b0;
                        dry     <= 1'b0;
                    end
                end
                if (loading && cs_rise) begin
                    loading <= 1'b0;
                    filling <= 1'b1;            // ends at once if k = N
                    fend    <= 1'b1;
                    fbig    <= (k >= MIN_WORDS);
                end

                // MIX value
                if (hdr_ok && tsel == n + 3) begin
                    mix_wait <= 1'b1;
                end else if (mix_wait && word_valid) begin
                    mix      <= word;
                    tog      <= ~tog;
                    mix_wait <= 1'b0;
                end
                if (cs_rise) mix_wait <= 1'b0;
            end
        end

        assign cwe[n]   = we;
        assign clane[n] = lane;
        assign caddr[n] = addr;
        assign cdata[n] = data;
        assign dry_f[n] = dry;
        assign mix_f[n] = mix;
        assign mix_t[n] = tog;
        assign ir_end[n]  = fend;
        assign ir_full[n] = fbig;
    end

    // ---------------- FCLK -> MCLK ----------------
    (* ASYNC_REG = "TRUE" *) logic [2:0] mix_s0 = '0, mix_s1 = '0;
    (* ASYNC_REG = "TRUE" *) logic [2:0] dry_s0 = '0, dry_s1 = '0;
    logic [2:0]                          mix_d  = '0;

    always_ff @(posedge mclk) begin
        mix_s0 <= mix_t;
        mix_s1 <= mix_s0;
        mix_d  <= mix_s1;
        dry_s0 <= dry_f;
        dry_s1 <= dry_s0;
        for (int n = 0; n < 3; n++)
            if (mix_s1[n] ^ mix_d[n]) mix_target[n] <= mix_f[n];
        if (rst) mix_target <= '1;
    end

    assign force_dry = dry_s1;

    for (genvar n = 0; n < 3; n++) begin : hdr_out
        assign ir_hdr[n] = hdr_ok && tsel == n;
    end

endmodule
