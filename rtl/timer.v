`timescale 1ns / 1ps
// ============================================================================
// timer.v - Аппаратный таймер (16-битный свободный счётчик, только чтение)
// ----------------------------------------------------------------------------
// Счётчик увеличивается на 1 каждые PRESCALE тактов. Используется прошивкой
// для отсчёта времени (задержки, длительность нот при записи мелодии).
// ============================================================================
module timer #(
    parameter W        = 16,
    parameter PRESCALE = 1
)(
    input  wire         clk,
    input  wire         rst,
    output reg  [W-1:0] count
);
    reg [31:0] pre;

    always @(posedge clk) begin
        if (rst) begin
            count <= {W{1'b0}};
            pre   <= 32'd0;
        end else if (pre >= PRESCALE - 1) begin
            pre   <= 32'd0;
            count <= count + 1'b1;
        end else begin
            pre <= pre + 1'b1;
        end
    end
endmodule
