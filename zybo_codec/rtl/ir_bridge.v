// ir_bridge.v
// Runs ir_conv on FCLK and moves one sample each way per frame. MCLK and FCLK
// are asynchronous: each direction is a toggle synchronizer, and the data
// registers hold for a whole frame so they need no synchronizer.

`include "ir_params.vh"

module ir_bridge #(
    parameter integer NLANES    = 18,
    parameter integer TAPS_AW   = 11,
    parameter         COEF      = "stage1.mem",
    parameter integer WORD_W    = `IR_WORD_W,
    parameter integer COEF_W    = `IR_COEF_W,
    parameter integer COEF_FRAC = `IR_COEF_FRAC
)(
    input  wire               mclk,
    input  wire               fclk,
    input  wire               rst,              // MCLK domain
    input  wire               frame,            // MCLK pulse, x valid
    input  wire signed [23:0] x,
    output reg  signed [23:0] y,                // MCLK, valid with done
    output wire signed [23:0] xd,               // the x that y was computed from
    output reg                done
);

    // ---------------- MCLK -> FCLK ----------------
    reg signed [23:0] x_hold = 0;
    reg               req    = 0;

    always @(posedge mclk)
        if (frame) begin
            x_hold <= x;
            req    <= ~req;
        end

    assign xd = x_hold;

    (* ASYNC_REG = "TRUE" *) reg [2:0] rst_s = 3'b111;
    (* ASYNC_REG = "TRUE" *) reg [1:0] req_s = 0;
    reg                                req_d = 0;

    always @(posedge fclk) begin
        rst_s <= {rst_s[1:0], rst};
        req_s <= {req_s[0], req};
        req_d <= req_s[1];
    end

    wire signed [23:0] y_f;
    wire               done_f;

    ir_conv #(
        .NLANES(NLANES), .TAPS_AW(TAPS_AW), .COEF(COEF),
        .WORD_W(WORD_W), .COEF_W(COEF_W), .COEF_FRAC(COEF_FRAC)
    ) u_conv (
        .clk   (fclk),
        .rst   (rst_s[2]),
        .start ((req_s[1] ^ req_d) & ~rst_s[2]),
        .x     (x_hold),
        .y     (y_f),
        .done  (done_f)
    );

    // ---------------- FCLK -> MCLK ----------------
    reg signed [23:0] y_hold = 0;
    reg               ack    = 0;

    always @(posedge fclk)
        if (done_f) begin
            y_hold <= y_f;
            ack    <= ~ack;
        end

    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 0;
    reg                                ack_d = 0;

    always @(posedge mclk) begin
        ack_s <= {ack_s[0], ack};
        ack_d <= ack_s[1];
        done  <= (ack_s[1] ^ ack_d) & ~rst;
        if (ack_s[1] ^ ack_d) y <= y_hold;
    end

endmodule
