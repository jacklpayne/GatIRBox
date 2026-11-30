// tb_ir_ctrl.sv
// Checks spi_rx + ir_ctrl against an SPI master model. The write ports are
// watched to keep a copy of each stage's coefficient RAM, which is compared
// with the expected contents after every frame, along with the number of
// writes, mix targets and force_dry.
//
// Full, short, over-long and empty IR loads; MIX writes with extra words and
// with none; bad sync and targets 6-7; an old 16-bit-style header; a word cut off
// by CS; an IR frame to a stage that is still zero-filling (ignored) while
// another stage loads at the same time.

`timescale 1ns / 1ps

module tb_ir_ctrl;

    localparam int W = ir_pkg::WORD_W, COEF_W = ir_pkg::COEF_W;
    localparam int NL [3] = '{3, 2, 2};
    localparam int AW [3] = '{4, 10, 3};
    localparam int N  [3] = '{NL[0] << AW[0], NL[1] << AW[1], NL[2] << AW[2]};
    localparam int NMAX   = ir_pkg::max3(N[0], N[1], N[2]);
    localparam int LANE_W = ir_pkg::lane_w(ir_pkg::max3(NL[0], NL[1], NL[2]));
    localparam int ADDR_W = ir_pkg::max3(AW[0], AW[1], AW[2]);

    logic fclk = 0, mclk = 0, rst = 1;
    always #3.930  fclk = ~fclk;                // 127.23 MHz
    always #40.690 mclk = ~mclk;                // 12.288 MHz

    logic sck = 0, mosi = 0, cs_n = 1;

    logic [7:0]              rx_byte;
    logic                    rx_valid, cs_fall, cs_rise;
    wire  [2:0]              cwe;
    wire  [2:0][LANE_W-1:0]  clane;
    wire  [2:0][ADDR_W-1:0]  caddr;
    wire  [2:0][COEF_W-1:0]  cdata;
    logic [2:0][W-1:0]       mix_target;
    logic [2:0]              force_dry;

    spi_rx #(.WORD_W(8)) u_rx (
        .clk(fclk), .rst(1'b0), .sck(sck), .mosi(mosi), .cs_n(cs_n),
        .word(rx_byte), .word_valid(rx_valid), .cs_fall(cs_fall), .cs_rise(cs_rise)
    );

    ir_ctrl #(
        .NLANES0(NL[0]), .TAPS_AW0(AW[0]), .NLANES1(NL[1]), .TAPS_AW1(AW[1]),
        .NLANES2(NL[2]), .TAPS_AW2(AW[2])
    ) dut (
        .fclk(fclk), .mclk(mclk), .rst(rst),
        .rx_byte(rx_byte), .rx_valid(rx_valid), .cs_fall(cs_fall), .cs_rise(cs_rise),
        .cwe(cwe), .clane(clane), .caddr(caddr), .cdata(cdata),
        .mix_target(mix_target), .force_dry(force_dry), .ir_hdr(),
        .ir_end(), .ir_full()
    );

    // ---------------- RAM copy from the write ports ----------------
    logic [COEF_W-1:0] mem [3][NMAX];           // what the stages would hold
    logic [COEF_W-1:0] exp [3][NMAX];           // what they should hold
    int                writes [3] = '{0, 0, 0};
    int                errors = 0;

    task automatic fail(input string what, input int got, input int want);
        if (errors < 10) $display("FAIL at %0t: %0s: %0d, want %0d", $realtime, what, got, want);
        errors++;
    endtask

    always @(posedge fclk)
        for (int n = 0; n < 3; n++)
            if (cwe[n]) begin
                if (clane[n] >= NL[n]) fail($sformatf("stage %0d lane", n), clane[n], NL[n] - 1);
                else mem[n][(int'(clane[n]) << AW[n]) + caddr[n]] = cdata[n];
                writes[n]++;
            end

    initial
        for (int n = 0; n < 3; n++)
            for (int k = 0; k < NMAX; k++) begin
                mem[n][k] = 'x;
                exp[n][k] = 'x;
            end

    // ---------------- SPI master ----------------
    real half = 50.0;                           // 10 MHz SCK

    task automatic bits(input logic [W-1:0] v, input int nb = W);
        for (int b = 0; b < nb; b++) begin
            mosi = v[W-1-b];
            #(half) sck = 1;
            #(half) sck = 0;
        end
    endtask

    task automatic hdr(input logic [7:0] b);   // one header byte
        bits({b, 8'h00}, 8);
    endtask

    task automatic select;   #(half) cs_n = 0; #(half);     endtask
    task automatic deselect; #(half) cs_n = 1; #(2 * half); endtask

    // ---------------- checks ----------------
    int seen [3];

    task automatic mark;                        // start counting writes
        foreach (seen[n]) seen[n] = writes[n];
    endtask

    task automatic check(input string what, input int want0, input int want1, input int want2);
        int want [3] = '{want0, want1, want2};
        repeat (NMAX + 40) @(posedge fclk);     // any zero-fill finishes
        repeat (8) @(posedge mclk);             // and force_dry follows
        for (int n = 0; n < 3; n++) begin
            if (writes[n] - seen[n] != want[n])
                fail($sformatf("%0s: stage %0d writes", what, n), writes[n] - seen[n], want[n]);
            for (int k = 0; k < N[n]; k++)
                if (mem[n][k] !== exp[n][k]) begin
                    fail($sformatf("%0s: stage %0d tap %0d", what, n, k), mem[n][k], exp[n][k]);
                    break;
                end
        end
        if (force_dry !== 3'b000) fail({what, ": force_dry"}, force_dry, 0);
    endtask

    // IR frame: header, then cnt random words (expected contents updated)
    task automatic ir(input int n, input int cnt, input bit accept = 1);
        select;
        hdr(8'hA8 | n);
        for (int k = 0; k < cnt; k++) begin
            automatic logic [W-1:0] v = $urandom;
            bits(v);
            if (accept && k < N[n]) exp[n][k] = v[W-1 -: COEF_W];
            if (k == 1 && accept && force_dry[n] !== 1'b1) fail("force_dry during load", force_dry[n], 1);
        end
        deselect;
        if (accept) for (int k = cnt; k < N[n]; k++) exp[n][k] = '0;
    endtask

    task automatic mix(input int n, input logic [W-1:0] v, input int extra = 0);
        select;
        hdr(8'hAB + n);
        bits(v);
        repeat (extra) bits($urandom);
        deselect;
    endtask

    task automatic check_mix(input string what, input logic [W-1:0] m0, m1, m2);
        repeat (8) @(posedge mclk);
        if (mix_target[0] !== m0) fail({what, ": mix 0"}, mix_target[0], m0);
        if (mix_target[1] !== m1) fail({what, ": mix 1"}, mix_target[1], m1);
        if (mix_target[2] !== m2) fail({what, ": mix 2"}, mix_target[2], m2);
    endtask

    initial begin
        $timeformat(-6, 1, " us", 0);
        repeat (20) @(posedge mclk);
        rst = 0;
        repeat (20) @(posedge mclk);
        if (mix_target !== '1 || force_dry !== '0) fail("after reset", mix_target, '1);

        // full, short, over-long and empty loads
        mark; ir(0, N[0]);         check("full IR0", N[0], 0, 0);
        mark; ir(0, 5);            check("short IR0", N[0], 0, 0);
        mark; ir(2, N[2] + 7);     check("over-long IR2", 0, 0, N[2]);
        mark; ir(2, 0);            check("empty IR2", 0, 0, N[2]);
        mark; ir(1, N[1]);         check("full IR1", 0, N[1], 0);

        // a word cut off by CS, one and a half bytes in, is dropped
        mark;
        select; hdr(8'hA8);
        for (int k = 0; k < 3; k++) begin
            automatic logic [W-1:0] v = $urandom;
            bits(v);
            exp[0][k] = v;
        end
        bits(16'hFFFF, 12);
        deselect;
        for (int k = 3; k < N[0]; k++) exp[0][k] = '0;
        check("cut-off word", N[0], 0, 0);

        // MIX: extra words ignored, header-only frame changes nothing
        mark;
        mix(0, 16'h1234, 3);
        mix(1, 16'hFFFF);
        mix(2, 16'h8000, 1);
        check_mix("mix", 16'h1234, 16'hFFFF, 16'h8000);
        select; hdr(8'hAC); deselect;
        check_mix("header-only mix", 16'h1234, 16'hFFFF, 16'h8000);
        check("mix frames", 0, 0, 0);

        // an old 16-bit header (0xA003: bytes 0xA0 0x03) has a bad sync byte
        select; bits(16'hA003); bits(16'h0042); deselect;
        check_mix("old header", 16'h1234, 16'hFFFF, 16'h8000);
        mix(0, 16'h0042);
        check_mix("mix after old header", 16'h0042, 16'hFFFF, 16'h8000);

        // bad sync and targets 6-7: whole frame ignored
        mark;
        select; hdr(8'h50); repeat (6) bits($urandom); deselect;
        select; hdr(8'hB3); bits(16'h7777); deselect;
        select; hdr(8'hAE); repeat (6) bits($urandom); deselect;
        select; hdr(8'hAF); bits(16'h7777); deselect;
        check("bad headers", 0, 0, 0);
        check_mix("bad headers", 16'h0042, 16'hFFFF, 16'h8000);

        // An IR1 frame while stage 1 is still zero-filling (2048 clocks, 16 us)
        // is ignored; IR0 and MIX2 frames in the same window still work.
        half = 33.333;                          // 15 MHz SCK
        mark;
        ir(1, 2);
        ir(1, 3, 0);
        ir(0, 4);
        mix(2, 16'h0101);
        check("during fill", N[0], N[1], 0);
        check_mix("during fill", 16'h0042, 16'hFFFF, 16'h0101);

        if (errors == 0) $display("PASS: %0d / %0d / %0d coefficient writes checked", writes[0], writes[1], writes[2]);
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end

endmodule
