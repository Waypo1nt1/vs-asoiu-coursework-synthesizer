`timescale 1ns / 1ps
// ============================================================================
// register_file.v - Регистровый файл: 16 регистров общего назначения
// ----------------------------------------------------------------------------
// * 2 порта асинхронного чтения + 1 порт синхронной записи.
// * Синхронный сброс: все регистры обнуляются по фронту clk при rst = 1.
// * R0 - Hardwired Zero: всегда читается как 0, запись игнорируется.
// * R15 по соглашению - регистр связи (адрес возврата для CALL).
// ============================================================================
module register_file #(
    parameter W  = 16,  // разрядность регистров
    parameter AW = 4    // разрядность адреса (2^4 = 16 регистров)
)(
    input  wire          clk,
    input  wire          rst,
    input  wire          we,
    input  wire [AW-1:0] raddr1,
    input  wire [AW-1:0] raddr2,
    input  wire [AW-1:0] waddr,
    input  wire [W-1:0]  wdata,
    output wire [W-1:0]  rdata1,
    output wire [W-1:0]  rdata2
);
    reg [W-1:0] regs [0:(1<<AW)-1];
    integer i;

    always @(posedge clk) begin
        if (rst) begin
            for (i = 0; i < (1<<AW); i = i + 1)
                regs[i] <= {W{1'b0}};
        end else if (we && (waddr != {AW{1'b0}})) begin
            regs[waddr] <= wdata;
        end
    end

    assign rdata1 = (raddr1 == {AW{1'b0}}) ? {W{1'b0}} : regs[raddr1];
    assign rdata2 = (raddr2 == {AW{1'b0}}) ? {W{1'b0}} : regs[raddr2];

endmodule
