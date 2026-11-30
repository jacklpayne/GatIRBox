// ir_conv.sv
// Time-multiplexed FIR: NLANES lanes of 2^TAPS_AW taps, one DSP48 per lane.
//
// Each lane keeps its slice of the input history in a circular buffer and
// passes its oldest sample to the next lane once per sample, so the lanes form
// one long delay line. After `start`: read oldest (1 clk), write new (1 clk),
// multiply-accumulate (TAPS clks), sum lanes (NLANES clks). `done` follows
// `start` by TAPS + NLANES + 9 clocks.
//
// x is 24-bit, of which the top WORD_W bits are kept. COEF word i holds tap i
// of every lane, lane 0 in the low bits, COEF_W-bit two's complement with
// COEF_FRAC fraction bits (Q1.15 by default, from ir_prep.py). y is 24-bit,
// rounded and saturated.

module ir_conv #(
    parameter int NLANES     = 18,
    parameter int TAPS_AW    = 11,
    parameter     COEF       = "stage1.mem",
    parameter int WORD_W     = ir_pkg::WORD_W,
    parameter int COEF_W     = ir_pkg::COEF_W,
    parameter int COEF_FRAC  = ir_pkg::COEF_FRAC,
    parameter int FRAME_CLKS = ir_pkg::FRAME_CLKS
)(
    input  logic               clk,
    input  logic               rst,
    input  logic               start,
    input  logic signed [23:0] x,
    output logic signed [23:0] y,
    output logic               done
);

    localparam int TAPS  = 1 << TAPS_AW;
    localparam int SHIFT = (WORD_W - 1) + COEF_FRAC - 23;  // Q0.(WORD_W-1) * Qx.COEF_FRAC -> Q0.23

    // ---------------- parameter checks ----------------
    if (COEF_W > 18 || WORD_W > 24)
        $error("ir_conv: COEF_W = %0d, WORD_W = %0d must fit a DSP48 (18 / 24)", COEF_W, WORD_W);
    if (COEF_W > WORD_W)
        $error("ir_conv: COEF_W = %0d is wider than WORD_W = %0d", COEF_W, WORD_W);
    if (SHIFT < 1)
        $error("ir_conv: WORD_W - 1 + COEF_FRAC = %0d must be over 23", WORD_W - 1 + COEF_FRAC);
    if (TAPS + NLANES + 9 >= FRAME_CLKS)
        $error("ir_conv: %0d lanes x %0d taps does not finish in %0d clocks", NLANES, TAPS, FRAME_CLKS);

    (* rom_style = "block" *) logic [NLANES*COEF_W-1:0] rom [TAPS];
    initial $readmemh(COEF, rom);

    // ---------------- sequencer ----------------
    typedef enum logic [1:0] {IDLE, EVICT, WRITE, MAC} state_t;

    state_t                   st;
    logic [TAPS_AW-1:0]       wptr, i;
    logic signed [WORD_W-1:0] x_q;

    always_ff @(posedge clk)
        if (rst) begin
            st   <= IDLE;
            wptr <= '0;
            i    <= '0;
        end else if (start) begin
            st   <= EVICT;
            wptr <= wptr + 1'b1;
            x_q  <= x[23 -: WORD_W];
        end else case (st)
            EVICT: st <= WRITE;
            WRITE: begin st <= MAC; i <= '0; end
            MAC:   begin i <= i + 1'b1; if (&i) st <= IDLE; end
            default: ;
        endcase

    wire               rd    = (st == MAC);
    wire [TAPS_AW-1:0] haddr = rd ? wptr - i : wptr;

    logic [NLANES*COEF_W-1:0] c_q;
    always_ff @(posedge clk) if (rd) c_q <= rom[i];

    // valid / first / last tap through read, DSP input, product
    logic [2:0] v, first, last;
    logic       fin;
    always_ff @(posedge clk) begin
        v     <= {v[1:0], rd & ~rst};
        first <= {first[1:0], i == 0};
        last  <= {last[1:0], &i};
        fin   <= v[2] & last[2] & ~rst;
    end

    // ---------------- lanes ----------------
    wire [(NLANES+1)*WORD_W-1:0] chain;          // lane j writes chain[j], evicts chain[j+1]
    wire [NLANES*48-1:0]         acc_all;
    assign chain[WORD_W-1:0] = x_q;

    for (genvar j = 0; j < NLANES; j++) begin : lane
        logic signed [WORD_W-1:0]        hist [TAPS] = '{default: '0};
        logic signed [WORD_W-1:0]        h_q = '0, a_r;
        logic signed [COEF_W-1:0]        b_r;
        logic signed [WORD_W+COEF_W-1:0] m;
        logic signed [47:0]              acc = '0;

        always_ff @(posedge clk) begin
            if (st == WRITE)       hist[wptr] <= chain[j*WORD_W +: WORD_W];
            if (st == EVICT || rd) h_q <= hist[haddr];
        end

        always_ff @(posedge clk) begin
            a_r <= h_q;
            b_r <= c_q[j*COEF_W +: COEF_W];
            m   <= a_r * b_r;
            if (v[2]) acc <= first[2] ? m : acc + m;
        end

        assign chain[(j+1)*WORD_W +: WORD_W] = h_q;
        assign acc_all[j*48 +: 48]           = acc;
    end

    // ---------------- lane sum ----------------
    function automatic logic signed [23:0] sat(input logic signed [55:0] s);
        return (s > 56'sd8388607) ? 24'sh7FFFFF : (s < -56'sd8388608) ? 24'sh800000 : s[23:0];
    endfunction

    logic [NLANES*48-1:0] sh;
    logic signed [55:0]   sum;
    logic [6:0]           left;
    logic                 summed;

    always_ff @(posedge clk) begin
        done   <= 1'b0;
        summed <= 1'b0;
        if (rst) begin
            left <= '0;
            y    <= '0;
        end else begin
            if (fin) begin
                sh   <= acc_all;
                sum  <= 1 << (SHIFT - 1);        // round
                left <= NLANES;
            end else if (left != 0) begin
                sum    <= sum + $signed(sh[47:0]);
                sh     <= sh >> 48;
                left   <= left - 1'b1;
                summed <= (left == 1);
            end
            if (summed) begin
                y    <= sat(sum >>> SHIFT);
                done <= 1'b1;
            end
        end
    end

endmodule
