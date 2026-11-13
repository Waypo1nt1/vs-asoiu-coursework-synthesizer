// ============================================================================
// tb_register_file.v - Модульный тест регистрового файла
// ----------------------------------------------------------------------------
// Проверяет: синхронный сброс (только по фронту), запись во все регистры,
// независимое чтение двумя портами, R0 = 0 (запись игнорируется),
// we = 0 блокирует запись, чтение во время записи (старое значение до фронта).
// ============================================================================
`timescale 1ns / 1ps

module tb_register_file;
    reg         clk = 0, rst = 0, we = 0;
    reg  [3:0]  ra1 = 0, ra2 = 0, wa = 0;
    reg  [15:0] wd = 0;
    wire [15:0] rd1, rd2;

    register_file #(.W(16), .AW(4)) dut (
        .clk(clk), .rst(rst), .we(we), .raddr1(ra1), .raddr2(ra2),
        .waddr(wa), .wdata(wd), .rdata1(rd1), .rdata2(rd2));

    always #5 clk = ~clk;

    integer errors = 0, i, j;

    task expect(input [15:0] got, input [15:0] exp, input [8*40:1] what);
        if (got !== exp) begin
            errors = errors + 1;
            $display("  FAIL %0s: got %h, expected %h", what, got, exp);
        end
    endtask

    task write(input [3:0] addr, input [15:0] data);
        begin
            @(negedge clk); we = 1; wa = addr; wd = data;
            @(negedge clk); we = 0;
        end
    endtask

    initial begin
        $display("=== Register file unit test ===");
        // Начальный сброс
        rst = 1; @(posedge clk); #1; rst = 0;
        for (i = 0; i < 16; i = i + 1) begin
            ra1 = i; #1; expect(rd1, 16'h0000, "initial reset");
        end
        // Запись во все регистры R1..R15 уникальных значений, попытка записи в R0
        for (i = 0; i < 16; i = i + 1) write(i, 16'h1000 + i * 16'h0111);

        // Чтение всех пар регистров двумя портами
        for (i = 0; i < 16; i = i + 1)
            for (j = 0; j < 16; j = j + 1) begin
                ra1 = i; ra2 = j; #1;
                expect(rd1, (i == 0) ? 16'h0000 : 16'h1000 + i * 16'h0111, "port1 read");
                expect(rd2, (j == 0) ? 16'h0000 : 16'h1000 + j * 16'h0111, "port2 read");
            end
        // R0 внутри массива тоже не изменился
        expect(dut.regs[0], 16'h0000, "R0 hardwired zero");

        // we = 0: запись не происходит
        @(negedge clk); we = 0; wa = 4'd5; wd = 16'hDEAD;
        @(negedge clk); ra1 = 5; #1;
        expect(rd1, 16'h1000 + 5 * 16'h0111, "no write when we=0");

        // Чтение во время записи: до фронта - старое значение, после - новое
        @(negedge clk); we = 1; wa = 4'd7; wd = 16'hBEEF; ra1 = 7; #1;
        expect(rd1, 16'h1000 + 7 * 16'h0111, "read-during-write (before edge)");
        @(posedge clk); #1;
        expect(rd1, 16'hBEEF, "read-during-write (after edge)");
        @(negedge clk); we = 0;

        // Синхронный сброс: между фронтами значения не меняются
        ra1 = 3; rst = 1; #2;
        expect(rd1, 16'h1000 + 3 * 16'h0111, "sync reset: no change before edge");
        @(posedge clk); #1;
        for (i = 0; i < 16; i = i + 1) begin
            ra1 = i; #1; expect(rd1, 16'h0000, "sync reset: cleared");
        end
        @(negedge clk); rst = 0;

        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
