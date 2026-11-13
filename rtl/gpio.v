`timescale 1ns / 1ps
// ============================================================================
// gpio.v - Порт ввода-вывода общего назначения
// ----------------------------------------------------------------------------
// GPIO_OUT - регистр выходов (запись STORE), можно прочитать обратно.
// GPIO_IN  - состояние внешних входов, синхронизируется двумя триггерами
//            (защита от метастабильности при асинхронных внешних сигналах).
// ============================================================================
module gpio #(
    parameter W = 16
)(
    input  wire         clk,
    input  wire         rst,
    input  wire         we,
    input  wire [W-1:0] wdata,
    input  wire [W-1:0] pins_in,
    output reg  [W-1:0] pins_out,
    output wire [W-1:0] in_rdata,
    output wire [W-1:0] out_rdata
);
    reg [W-1:0] sync1, sync2;

    always @(posedge clk) begin
        if (rst) begin
            pins_out <= {W{1'b0}};
            sync1    <= {W{1'b0}};
            sync2    <= {W{1'b0}};
        end else begin
            if (we) pins_out <= wdata;
            sync1 <= pins_in;
            sync2 <= sync1;
        end
    end

    assign in_rdata  = sync2;
    assign out_rdata = pins_out;
endmodule
