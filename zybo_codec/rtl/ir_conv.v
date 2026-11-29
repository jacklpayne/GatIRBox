// ir_conv.v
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

`include "ir_params.vh"

module ir_conv #(
    parameter integer NLANES     = 18,
    parameter integer TAPS_AW    = 11,
    parameter         COEF       = "stage1.mem",
    parameter integer WORD_W     = `IR_WORD_W,
    parameter integer COEF_W     = `IR_COEF_W,
    parameter integer COEF_FRAC  = `IR_COEF_FRAC,
    parameter integer FRAME_CLKS = `IR_FRAME_CLKS
)(
    input  wire               clk,
    input  wire               rst,
    input  wire               start,
    input  wire signed [23:0] x,
    output reg  signed [23:0] y,
    output reg                done
);

    localparam integer TAPS  = 1 << TAPS_AW;
    localparam integer SHIFT = (WORD_W - 1) + COEF_FRAC - 23;  // Q0.(WORD_W-1) * Qx.COEF_FRAC -> Q0.23

    // ---------------- parameter checks ----------------
    generate
        if (COEF_W > 18 || WORD_W > 24)
            begin : bad_width $error("ir_conv: COEF_W = %0d, WORD_W = %0d must fit a DSP48 (18 / 24)", COEF_W, WORD_W); end
        if (COEF_W > WORD_W)
            begin : bad_coef $error("ir_conv: COEF_W = %0d is wider than WORD_W = %0d", COEF_W, WORD_W); end
        if (SHIFT < 1)
            begin : bad_shift $error("ir_conv: WORD_W - 1 + COEF_FRAC = %0d must be over 23", WORD_W - 1 + COEF_FRAC); end
        if (TAPS + NLANES + 9 >= FRAME_CLKS)
            begin : bad_size $error("ir_conv: %0d lanes x %0d taps does not finish in %0d clocks", NLANES, TAPS, FRAME_CLKS); end
    endgenerate

    (* rom_style = "block" *) reg [NLANES*COEF_W-1:0] rom [0:TAPS-1];
    initial $readmemh(COEF, rom);

    // ---------------- sequencer ----------------
    localparam [1:0] IDLE = 2'd0, EVICT = 2'd1, WRITE = 2'd2, MAC = 2'd3;

    reg [1:0]               st;
    reg [TAPS_AW-1:0]       wptr, i;
    reg signed [WORD_W-1:0] x_q;

    always @(posedge clk)
        if (rst) begin
            st   <= IDLE;
            wptr <= 0;
            i    <= 0;
        end else if (start) begin
            st   <= EVICT;
            wptr <= wptr + 1'b1;
            x_q  <= x[23 -: WORD_W];
        end else case (st)
            EVICT: st <= WRITE;
            WRITE: begin st <= MAC; i <= 0; end
            MAC:   begin i <= i + 1'b1; if (&i) st <= IDLE; end
            default: ;
        endcase

    wire               rd    = (st == MAC);
    wire [TAPS_AW-1:0] haddr = rd ? wptr - i : wptr;

    reg [NLANES*COEF_W-1:0] c_q;
    always @(posedge clk) if (rd) c_q <= rom[i];

    // valid / first / last tap through read, DSP input, product
    reg [2:0] v, first, last;
    reg       fin;
    always @(posedge clk) begin
        v     <= {v[1:0], rd & ~rst};
        first <= {first[1:0], i == 0};
        last  <= {last[1:0], &i};
        fin   <= v[2] & last[2] & ~rst;
    end

    // ---------------- lanes ----------------
    wire [(NLANES+1)*WORD_W-1:0] chain;          // lane j writes chain[j], evicts chain[j+1]
    wire [NLANES*48-1:0]         acc_all;
    assign chain[WORD_W-1:0] = x_q;

    genvar j;
    generate
        for (j = 0; j < NLANES; j = j + 1) begin : lane
            reg signed [WORD_W-1:0]        hist [0:TAPS-1];
            reg signed [WORD_W-1:0]        h_q = 0, a_r;
            reg signed [COEF_W-1:0]        b_r;
            reg signed [WORD_W+COEF_W-1:0] m;
            reg signed [47:0]              acc = 0;

            integer z;
            initial for (z = 0; z < TAPS; z = z + 1) hist[z] = 0;

            always @(posedge clk) begin
                if (st == WRITE)       hist[wptr] <= chain[j*WORD_W +: WORD_W];
                if (st == EVICT || rd) h_q <= hist[haddr];
            end

            always @(posedge clk) begin
                a_r <= h_q;
                b_r <= c_q[j*COEF_W +: COEF_W];
                m   <= a_r * b_r;
                if (v[2]) acc <= first[2] ? m : acc + m;
            end

            assign chain[(j+1)*WORD_W +: WORD_W] = h_q;
            assign acc_all[j*48 +: 48] = acc;
        end
    endgenerate

    // ---------------- lane sum ----------------
    function signed [23:0] sat(input signed [55:0] s);
        sat = (s > 56'sd8388607) ? 24'sh7FFFFF : (s < -56'sd8388608) ? 24'sh800000 : s[23:0];
    endfunction

    reg [NLANES*48-1:0] sh;
    reg signed [55:0]   sum;
    reg [6:0]           left;
    reg                 summed;

    always @(posedge clk) begin
        done   <= 1'b0;
        summed <= 1'b0;
        if (rst) begin
            left <= 0;
            y    <= 0;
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
