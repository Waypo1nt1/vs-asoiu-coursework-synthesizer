`timescale 1ns / 1ps
// ============================================================================
// memory_top.v - Подсистема памяти (Гарвардская архитектура)
// ----------------------------------------------------------------------------
// Объединяет физически раздельные Instruction ROM и Data RAM.
// Порт данных RAM подключается к процессору через MMIO-дешифратор.
// ============================================================================
module memory_top #(
    parameter W         = 16,
    parameter PC_W      = 12,
    parameter RAM_AW    = 10,
    parameter ROM_FILE  = "program.bin",
    parameter ROM_BIN   = 1,
    parameter RAM_FILE  = ""
)(
    input  wire            clk,
    // Порт команд
    input  wire [PC_W-1:0] imem_addr,
    output wire [15:0]     imem_data,
    // Порт данных RAM
    input  wire            ram_we,
    input  wire [W-1:0]    ram_addr,
    input  wire [W-1:0]    ram_wdata,
    output wire [W-1:0]    ram_rdata
);
    instruction_rom #(
        .AW(PC_W), .INIT_FILE(ROM_FILE), .INIT_BIN(ROM_BIN)
    ) u_rom (
        .addr(imem_addr), .data(imem_data)
    );

    data_ram #(
        .W(W), .AW(RAM_AW), .INIT_FILE(RAM_FILE)
    ) u_ram (
        .clk(clk), .we(ram_we), .addr(ram_addr[RAM_AW-1:0]),
        .wdata(ram_wdata), .rdata(ram_rdata)
    );
endmodule
