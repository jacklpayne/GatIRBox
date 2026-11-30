// ir_bridge.sv
// Runs ir_conv on FCLK and moves one sample each way per frame. MCLK and FCLK
// are asynchronous: each direction is a toggle synchronizer, and the data
// registers hold for a whole frame so they need no synchronizer. The
// coefficient write port is passed straight through on FCLK.

module ir_bridge #(
    parameter int NLANES    = 18,
    parameter int TAPS_AW   = 11,
    parameter int WORD_W    = ir_pkg::WORD_W,
    parameter int COEF_W    = ir_pkg::COEF_W,
    parameter int COEF_FRAC = ir_pkg::COEF_FRAC,
    parameter int ECHO_TAP  = -1,
    parameter int ECHO_GAIN = 0
)(
    input  logic               mclk,
    input  logic               fclk,
    input  logic               rst,             // MCLK domain
    input  logic               frame,           // MCLK pulse, x valid
    input  logic signed [23:0] x,
    output logic signed [23:0] y,               // MCLK, valid with done
    output logic signed [23:0] xd,              // the x that y was computed from
    output logic               done,

    input  logic                              cwe,     // FCLK coefficient write
    input  logic [ir_pkg::lane_w(NLANES)-1:0] clane,
    input  logic [TAPS_AW-1:0]                caddr,
    input  logic [COEF_W-1:0]                 cdata
);

    // ---------------- MCLK -> FCLK ----------------
    logic signed [23:0] x_hold = '0;
    logic               req    = 1'b0;

    always_ff @(posedge mclk)
        if (frame) begin
            x_hold <= x;
            req    <= ~req;
        end

    assign xd = x_hold;

    (* ASYNC_REG = "TRUE" *) logic [2:0] rst_s = 3'b111;
    (* ASYNC_REG = "TRUE" *) logic [1:0] req_s = '0;
    logic                                req_d = 1'b0;

    always_ff @(posedge fclk) begin
        rst_s <= {rst_s[1:0], rst};
        req_s <= {req_s[0], req};
        req_d <= req_s[1];
    end

    logic signed [23:0] y_f;
    logic               done_f;

    ir_conv #(
        .NLANES(NLANES), .TAPS_AW(TAPS_AW),
        .WORD_W(WORD_W), .COEF_W(COEF_W), .COEF_FRAC(COEF_FRAC),
        .ECHO_TAP(ECHO_TAP), .ECHO_GAIN(ECHO_GAIN)
    ) u_conv (
        .clk   (fclk),
        .rst   (rst_s[2]),
        .start ((req_s[1] ^ req_d) & ~rst_s[2]),
        .x     (x_hold),
        .y     (y_f),
        .done  (done_f),
        .cwe   (cwe),
        .clane (clane),
        .caddr (caddr),
        .cdata (cdata)
    );

    // ---------------- FCLK -> MCLK ----------------
    logic signed [23:0] y_hold = '0;
    logic               ack    = 1'b0;

    always_ff @(posedge fclk)
        if (done_f) begin
            y_hold <= y_f;
            ack    <= ~ack;
        end

    (* ASYNC_REG = "TRUE" *) logic [1:0] ack_s = '0;
    logic                                ack_d = 1'b0;

    always_ff @(posedge mclk) begin
        ack_s <= {ack_s[0], ack};
        ack_d <= ack_s[1];
        done  <= (ack_s[1] ^ ack_d) & ~rst;
        if (ack_s[1] ^ ack_d) y <= y_hold;
    end

endmodule
