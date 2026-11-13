`timescale 1ns / 1ps
// ============================================================================
// program_counter.v - Счётчик команд (PC)
// ----------------------------------------------------------------------------
// Синхронный регистр: по фронту clk либо загружает адрес перехода (load),
// либо увеличивается на 1 (inc), либо сохраняет значение.
// load имеет приоритет над inc.
// ============================================================================
module program_counter #(
    parameter PC_W = 12
)(
    input  wire            clk,
    input  wire            rst,
    input  wire            inc,
    input  wire            load,
    input  wire [PC_W-1:0] next,
    output reg  [PC_W-1:0] pc
);
    always @(posedge clk) begin
        if (rst)       pc <= {PC_W{1'b0}};
        else if (load) pc <= next;
        else if (inc)  pc <= pc + 1'b1;
    end
endmodule
