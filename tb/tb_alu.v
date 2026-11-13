// ============================================================================
// tb_alu.v - Модульный тест АЛУ
// ----------------------------------------------------------------------------
// Для всех 16 кодов операции (11 рабочих + 5 недопустимых) проверяет результат
// и все 4 флага против эталонной модели:
//   * все пары граничных значений (0, 1, 0x7FFF, 0x8000, 0xFFFF, ...);
//   * 4000 случайных пар на каждую операцию;
//   * все величины сдвига 0..15.
// ============================================================================
`timescale 1ns / 1ps

module tb_alu;
    `include "alu_ref.vh"

    reg  [15:0] a, b;
    reg  [3:0]  op;
    wire [15:0] y;
    wire        z, c, s, o;

    alu #(.W(16)) dut (.a(a), .b(b), .op(op), .y(y),
                       .flag_z(z), .flag_c(c), .flag_s(s), .flag_o(o));

    integer errors = 0, checks = 0;
    integer i, j, k, n;
    reg [15:0] corners [0:11];
    reg [17:0] ref;

    task check;
        begin
            #1;
            ref = alu_ref(op, a, b);
            checks = checks + 1;
            if (y !== ref[15:0] || c !== ref[16] || o !== ref[17] ||
                z !== (ref[15:0] == 16'h0000) || s !== ref[15]) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("  FAIL op=%h a=%h b=%h : y=%h zcso=%b%b%b%b, expected y=%h zcso=%b%b%b%b",
                             op, a, b, y, z, c, s, o, ref[15:0],
                             ref[15:0] == 16'h0000, ref[16], ref[15], ref[17]);
            end
        end
    endtask

    initial begin
        corners[0] = 16'h0000; corners[1]  = 16'h0001; corners[2]  = 16'h0002;
        corners[3] = 16'h000F; corners[4]  = 16'h0010; corners[5]  = 16'h7FFE;
        corners[6] = 16'h7FFF; corners[7]  = 16'h8000; corners[8]  = 16'h8001;
        corners[9] = 16'hFFFE; corners[10] = 16'hFFFF; corners[11] = 16'h5A5A;

        $display("=== ALU unit test ===");
        for (k = 0; k < 16; k = k + 1) begin
            op = k;
            for (i = 0; i < 12; i = i + 1)
                for (j = 0; j < 12; j = j + 1) begin
                    a = corners[i]; b = corners[j]; check;
                end
            for (i = 0; i < 16; i = i + 1) begin      // все величины сдвига
                a = 16'hB6C3; b = i; check;
                a = 16'h4B3C; b = i; check;
            end
            for (n = 0; n < 4000; n = n + 1) begin
                a = $random; b = $random; check;
            end
        end

        $display("Checks: %0d, errors: %0d", checks, errors);
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL");
        $finish;
    end
endmodule
