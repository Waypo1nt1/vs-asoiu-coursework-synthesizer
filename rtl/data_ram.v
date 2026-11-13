`timescale 1ns / 1ps
// ============================================================================
// data_ram.v - Память данных (RAM)
// ----------------------------------------------------------------------------
// Синхронная запись по фронту clk, асинхронное чтение.
// Начальное содержимое (входные данные программы) - из INIT_FILE ($readmemb).
// ============================================================================
module data_ram #(
    parameter W         = 16,
    parameter AW        = 10,          // 1024 слова
    parameter INIT_FILE = ""
)(
    input  wire          clk,
    input  wire          we,
    input  wire [AW-1:0] addr,
    input  wire [W-1:0]  wdata,
    output wire [W-1:0]  rdata
);
    reg [W-1:0] mem [0:(1<<AW)-1];
    integer i;

    initial begin
        for (i = 0; i < (1<<AW); i = i + 1)
            mem[i] = {W{1'b0}};
        if (INIT_FILE != "")
            $readmemb(INIT_FILE, mem);
    end

    always @(posedge clk) begin
        if (we) mem[addr] <= wdata;
    end

    assign rdata = mem[addr];
endmodule
