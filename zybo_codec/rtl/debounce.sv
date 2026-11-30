// debounce.sv
// Synchronize a switch and accept a new level after it holds for 2^N clocks
// (10.7 ms at N = 17 and 12.288 MHz).

module debounce #(
    parameter int N = 17
)(
    input  logic clk,
    input  logic in,
    output logic out = 1'b0
);

    logic [1:0]   s   = '0;
    logic [N-1:0] cnt = '0;

    always_ff @(posedge clk) begin
        s   <= {s[0], in};
        cnt <= (s[1] == out) ? '0 : cnt + 1'b1;
        if (s[1] != out && &cnt) out <= s[1];
    end

endmodule
