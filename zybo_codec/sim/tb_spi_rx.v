// tb_spi_rx.v
// Checks spi_rx at 125 MHz against an SPI master model: back-to-back words at
// 1 and 15 MHz SCK, SCK pauses between and inside words while CS stays low,
// and partial words at CS rise, which must be dropped without slipping the
// next frame. Every received word and every CS edge is checked.

`timescale 1ns / 1ps

module tb_spi_rx;

    localparam integer W = 16;

    reg clk = 0, rst = 1;
    always #4 clk = ~clk;                       // 125 MHz

    reg              sck = 0, mosi = 0, cs_n = 1;
    wire [W-1:0]     word;
    wire             word_valid, cs_fall, cs_rise;

    spi_rx #(.WORD_W(W)) dut (
        .clk(clk), .rst(rst), .sck(sck), .mosi(mosi), .cs_n(cs_n),
        .word(word), .word_valid(word_valid), .cs_fall(cs_fall), .cs_rise(cs_rise)
    );

    // ---------------- master model ----------------
    real half = 500.0;                          // SCK half period, ns

    reg [W-1:0] exp [0:255];
    integer     nexp = 0, nfall = 0, nrise = 0;

    // Mode 0: MOSI changes while SCK is low, the slave samples on the rise.
    task bits(input [W-1:0] v, input integer nb, input integer pause_at);
        integer b;
        begin
            for (b = 0; b < nb; b = b + 1) begin
                if (b == pause_at) #3000;
                mosi = v[W-1-b];
                #(half) sck = 1;
                #(half) sck = 0;
            end
        end
    endtask

    task send(input [W-1:0] v);
        begin
            exp[nexp] = v;
            nexp = nexp + 1;
            bits(v, W, -1);
        end
    endtask

    task send_paused(input [W-1:0] v, input integer pause_at);
        begin
            exp[nexp] = v;
            nexp = nexp + 1;
            bits(v, W, pause_at);
        end
    endtask

    task select;   begin #(half) cs_n = 0; #(half); nfall = nfall + 1; end endtask
    task deselect; begin #(half) cs_n = 1; #(4 * half); nrise = nrise + 1; end endtask

    // ---------------- checks ----------------
    integer got = 0, falls = 0, rises = 0, errors = 0, seed = 3;

    always @(posedge clk) begin
        if (word_valid) begin
            if (got >= nexp || word !== exp[got]) begin
                if (errors < 10) $display("FAIL word %0d: %h, want %h", got, word, exp[got]);
                errors = errors + 1;
            end
            got = got + 1;
        end
        if (cs_fall) falls = falls + 1;
        if (cs_rise) rises = rises + 1;
    end

    integer i;

    initial begin
        repeat (10) @(posedge clk);
        rst = 0;
        #1000;

        // 1 MHz, back to back
        half = 500.0;
        select;
        send(16'h00AF); send(16'hA003); send(16'h8001); send(16'h7FFE);
        deselect;

        // 15 MHz, back to back, random
        half = 33.333;
        select;
        for (i = 0; i < 40; i = i + 1) send($random(seed));
        deselect;

        // SCK pauses between and inside words, CS held low
        select;
        send(16'h1234);
        #5000;
        send(16'hFFFF);
        send_paused(16'h5A5A, 7);
        #20000;
        send_paused(16'h0000, 1);
        send(16'hC3C3);
        deselect;

        // partial words at CS rise are dropped
        half = 500.0;
        select; bits(16'hFFFF, 7, -1); deselect;
        select; send(16'h00AF); deselect;
        half = 33.333;
        select; send(16'h4321); bits(16'hFFFF, 15, -1); deselect;
        select; send(16'h0001); send(16'h8000); deselect;
        select; bits(16'hAAAA, 1, -1); deselect;
        select; send(16'h00AF); deselect;

        // CS low with no clocks
        select; #2000; deselect;

        #2000;
        if (got != nexp) begin
            $display("FAIL: %0d words received, want %0d", got, nexp);
            errors = errors + 1;
        end
        if (falls != nfall || rises != nrise) begin
            $display("FAIL: %0d / %0d CS edges, want %0d / %0d", falls, rises, nfall, nrise);
            errors = errors + 1;
        end
        if (errors == 0) $display("PASS: %0d words in %0d frames", got, nfall);
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end

endmodule
