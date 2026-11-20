// debounce.v
// Synchronize a switch and accept a new level after it holds for 2^N clocks
// (10.7 ms at N = 17 and 12.288 MHz).

module debounce #(
    parameter integer N = 17
)(
    input  wire clk,
    input  wire in,
    output reg  out = 1'b0
);

    reg [1:0]   s   = 0;
    reg [N-1:0] cnt = 0;

    always @(posedge clk) begin
        s   <= {s[0], in};
        cnt <= (s[1] == out) ? 0 : cnt + 1'b1;
        if (s[1] != out && &cnt) out <= s[1];
    end

endmodule
