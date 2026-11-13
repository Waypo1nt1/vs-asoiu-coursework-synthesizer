`timescale 1ns / 1ps
// ============================================================================
// instruction_rom.v - Память команд (ROM), асинхронное чтение
// ----------------------------------------------------------------------------
// Прошивка загружается при старте симуляции из файла:
//   INIT_BIN = 1 -> $readmemb (двоичный .bin, ручной машинный код)
//   INIT_BIN = 0 -> $readmemh (шестнадцатеричный .hex, вывод ассемблера)
// Незаполненные ячейки = 0x0000 (NOP).
// ============================================================================
module instruction_rom #(
    parameter AW        = 12,
    parameter INIT_FILE = "program.bin",
    parameter INIT_BIN  = 1
)(
    input  wire [AW-1:0] addr,
    output wire [15:0]   data
);
    reg [15:0] mem [0:(1<<AW)-1];
    integer i;

    initial begin
        for (i = 0; i < (1<<AW); i = i + 1)
            mem[i] = 16'h0000;
        if (INIT_FILE != "") begin   // пустое имя - ROM заполняет тестбенч
            if (INIT_BIN) $readmemb(INIT_FILE, mem);
            else          $readmemh(INIT_FILE, mem);
        end
    end

    assign data = mem[addr];
endmodule
