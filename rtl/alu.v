`timescale 1ns / 1ps
// ============================================================================
// alu.v - Арифметико-логическое устройство (комбинационная схема)
// ----------------------------------------------------------------------------
// Операнды A и B разрядностью W. Код операции op совпадает с полем funct
// команд ALU-группы (см. docs ISA). Флаги:
//   Z - результат равен нулю
//   C - перенос (ADD) / заём (SUB, CMP: 1, если A < B без знака)
//   S - знак результата (старший бит)
//   O - переполнение в дополнительном коде (ADD/SUB/CMP)
// Для логических операций и сдвигов C = 0, O = 0.
// ============================================================================
module alu #(
    parameter W = 16
)(
    input  wire [W-1:0] a,
    input  wire [W-1:0] b,
    input  wire [3:0]   op,
    output reg  [W-1:0] y,
    output wire         flag_z,
    output reg          flag_c,
    output wire         flag_s,
    output reg          flag_o
);
    // Коды операций (funct)
    localparam OP_ADD = 4'h0;
    localparam OP_SUB = 4'h1;
    localparam OP_AND = 4'h2;
    localparam OP_OR  = 4'h3;
    localparam OP_XOR = 4'h4;
    localparam OP_NOT = 4'h5;   // y = ~B
    localparam OP_SLL = 4'h6;   // y = A << B
    localparam OP_SRL = 4'h7;   // y = A >> B (логический)
    localparam OP_SRA = 4'h8;   // y = A >>> B (арифметический)
    localparam OP_MOV = 4'h9;   // y = B
    localparam OP_CMP = 4'hA;   // как SUB, но результат не записывается

    localparam SH = $clog2(W);  // разрядность величины сдвига

    always @(*) begin
        // Значения по умолчанию - защита от защёлок (latch)
        y      = {W{1'b0}};
        flag_c = 1'b0;
        flag_o = 1'b0;
        case (op)
            OP_ADD: begin
                {flag_c, y} = {1'b0, a} + {1'b0, b};
                flag_o = (a[W-1] == b[W-1]) && (y[W-1] != a[W-1]);
            end
            OP_SUB, OP_CMP: begin
                {flag_c, y} = {1'b0, a} - {1'b0, b};   // flag_c = заём
                flag_o = (a[W-1] != b[W-1]) && (y[W-1] != a[W-1]);
            end
            OP_AND: y = a & b;
            OP_OR:  y = a | b;
            OP_XOR: y = a ^ b;
            OP_NOT: y = ~b;
            OP_SLL: y = a << b[SH-1:0];
            OP_SRL: y = a >> b[SH-1:0];
            OP_SRA: y = $signed(a) >>> b[SH-1:0];
            OP_MOV: y = b;
            default: y = {W{1'b0}};
        endcase
    end

    assign flag_z = (y == {W{1'b0}});
    assign flag_s = y[W-1];

endmodule
