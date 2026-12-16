// ============================================================================
// tb_isa.v - Системный тест набора команд процессора на собранной SoC
// ----------------------------------------------------------------------------
// Тестбенч сам кодирует короткие программы (функции-кодировщики ниже),
// записывает их в Instruction ROM, сбрасывает процессор, ждёт HALT и проверяет
// регистры, флаги, RAM и выходы периферии. Разделы:
//   1. LDI / LUI / ADDI, R0 = 0
//   2. Все операции АЛУ (11 funct) - результат и флаги против эталонной модели
//   3. Недопустимые funct АЛУ, MOV не меняет флаги, CMP не пишет результат
//   4. Все 13 условий ветвления (+3 недопустимых) на наборе пар операндов
//   5. JMP, CALL/JR, LOOP (счёт, выход, флаги не меняются)
//   6. LOAD/STORE с базой и смещением, границы RAM и защита от зеркалирования
//   7. MMIO: GPIO, KEYS, TIMER, PWM_DIV, защита RAM, неотображённые адреса
//   8. FREQ_GEN: делитель и реальная частота на выходе pwm_out
//   9. Зарезервированные opcode = NOP, HALT замораживает PC, CPI = 3
// ============================================================================
`timescale 1ns / 1ps

module tb_isa;
    `include "alu_ref.vh"

    reg         clk = 0, rst = 1;
    reg  [15:0] gpio_in = 0, keys = 0;
    wire [15:0] gpio_out, pwm_div;
    wire        pwm_out, halted;

    soc_top #(.ROM_FILE(""), .RAM_FILE("")) dut (
        .clk(clk), .rst(rst), .gpio_in(gpio_in), .keys(keys),
        .gpio_out(gpio_out), .pwm_out(pwm_out), .pwm_div(pwm_div), .halted(halted));

    always #5 clk = ~clk;

    // ------------------------------------------------------------------
    // Кодировщики команд
    // ------------------------------------------------------------------
    localparam F_ADD = 4'h0, F_SUB = 4'h1, F_AND = 4'h2, F_OR  = 4'h3, F_XOR = 4'h4,
               F_NOT = 4'h5, F_SLL = 4'h6, F_SRL = 4'h7, F_SRA = 4'h8, F_MOV = 4'h9,
               F_CMP = 4'hA;
    localparam C_AL = 4'h0, C_EQ = 4'h1, C_NE = 4'h2, C_LO = 4'h3, C_HS = 4'h4, C_MI = 4'h5,
               C_PL = 4'h6, C_VS = 4'h7, C_VC = 4'h8, C_LT = 4'h9, C_GE = 4'hA, C_GT = 4'hB,
               C_LE = 4'hC;

    function [15:0] ALU;   input [3:0] f, rd, rs; ALU   = {4'h1, rd, rs, f};      endfunction
    function [15:0] LDI;   input [3:0] rd; input [7:0] i; LDI  = {4'h2, rd, i};   endfunction
    function [15:0] LUI;   input [3:0] rd; input [7:0] i; LUI  = {4'h3, rd, i};   endfunction
    function [15:0] ADDI;  input [3:0] rd; input [7:0] i; ADDI = {4'h4, rd, i};   endfunction
    function [15:0] LOAD;  input [3:0] rd, rs, off; LOAD  = {4'h5, rd, rs, off};  endfunction
    function [15:0] STORE; input [3:0] rd, rs, off; STORE = {4'h6, rd, rs, off};  endfunction
    function [15:0] BR;    input [3:0] c; input [7:0] off; BR = {4'h7, c, off};   endfunction
    function [15:0] JMP;   input [11:0] a; JMP  = {4'h8, a};                      endfunction
    function [15:0] CALL;  input [11:0] a; CALL = {4'h9, a};                      endfunction
    function [15:0] LOOP;  input [3:0] rd; input [7:0] off; LOOP = {4'hA, rd, off}; endfunction
    function [15:0] FREQ;  input [3:0] rs, mode; FREQ = {4'hB, 4'h0, rs, mode};   endfunction
    function [15:0] JR;    input [3:0] rs; JR = {4'h0, 4'h2, rs, 4'h0};           endfunction
    localparam [15:0] NOP = 16'h0000, HALT = 16'h0100;

    // ------------------------------------------------------------------
    // Инфраструктура
    // ------------------------------------------------------------------
    integer p;            // указатель записи программы
    integer errors = 0, checks = 0, cycles, i, j, k;
    reg [8*48:1] test_name;

    task clear_prog;
        integer n;
        begin
            for (n = 0; n < 4096; n = n + 1) dut.u_mem.u_rom.mem[n] = 16'h0000;
            p = 0;
        end
    endtask

    task emit(input [15:0] w);
        begin dut.u_mem.u_rom.mem[p] = w; p = p + 1; end
    endtask

    task li(input [3:0] rd, input [15:0] v);   // 16-битная константа: LDI + LUI
        begin emit(LDI(rd, v[7:0])); emit(LUI(rd, v[15:8])); end
    endtask

    task clear_ram;
        integer n;
        begin for (n = 0; n < 1024; n = n + 1) dut.u_mem.u_ram.mem[n] = 16'h0000; end
    endtask

    task run_prog(input integer max_cycles);
        begin
            rst = 1;
            @(posedge clk); @(posedge clk); #1;
            rst = 0;
            cycles = 0;
            while (!halted && cycles < max_cycles) begin
                @(posedge clk); #1;            // #1: дать регистрам обновиться
                cycles = cycles + 1;
            end
            #1;
            if (!halted) begin
                errors = errors + 1;
                $display("  FAIL [%0s]: timeout, no HALT in %0d cycles", test_name, max_cycles);
            end
        end
    endtask

    function [15:0] R; input [3:0] n; R = dut.u_cpu.u_rf.regs[n]; endfunction
    function [3:0]  FLAGS; input dummy; FLAGS = {dut.u_cpu.fz, dut.u_cpu.fc, dut.u_cpu.fs, dut.u_cpu.fo}; endfunction

    task expect(input [31:0] got, input [31:0] exp, input [8*40:1] what);
        begin
            checks = checks + 1;
            if (got !== exp) begin
                errors = errors + 1;
                if (errors <= 40)
                    $display("  FAIL [%0s] %0s: got 0x%h, expected 0x%h", test_name, what, got, exp);
            end
        end
    endtask

    // ------------------------------------------------------------------
    // Тест одной ALU-операции через ISA
    // ------------------------------------------------------------------
    reg [17:0] ref;
    task test_alu_op(input [3:0] f, input [15:0] a, input [15:0] b);
        begin
            test_name = "ALU op";
            clear_prog;
            li(1, a); li(2, b);
            emit(ALU(f, 1, 2));
            emit(HALT);
            run_prog(100);
            ref = alu_ref(f, a, b);
            if (f == F_CMP) expect(R(1), a, "CMP must not write rd");
            else            expect(R(1), ref[15:0], "result");
            expect(R(2), b, "rs unchanged");
            if (f == F_MOV) expect(FLAGS(0), 4'b0000, "MOV keeps flags (reset = 0)");
            else            expect(FLAGS(0), {ref[15:0] == 16'h0000, ref[16], ref[15], ref[17]}, "flags ZCSO");
        end
    endtask

    // ------------------------------------------------------------------
    // Тест условного перехода: CMP a, b ; Bcc
    // ------------------------------------------------------------------
    reg        exp_taken, ovf;
    reg [15:0] diff;
    integer    sd;
    task test_branch(input [3:0] cond, input [15:0] a, input [15:0] b);
        begin
            test_name = "branch";
            diff = a - b;
            sd   = $signed(a) - $signed(b);
            ovf  = (sd > 32767) || (sd < -32768);
            case (cond)       // семантика условий (независимо от флагов)
                C_AL: exp_taken = 1'b1;
                C_EQ: exp_taken = (a == b);
                C_NE: exp_taken = (a != b);
                C_LO: exp_taken = (a < b);
                C_HS: exp_taken = (a >= b);
                C_MI: exp_taken = diff[15];
                C_PL: exp_taken = !diff[15];
                C_VS: exp_taken = ovf;
                C_VC: exp_taken = !ovf;
                C_LT: exp_taken = ($signed(a) <  $signed(b));
                C_GE: exp_taken = ($signed(a) >= $signed(b));
                C_GT: exp_taken = ($signed(a) >  $signed(b));
                C_LE: exp_taken = ($signed(a) <= $signed(b));
                default: exp_taken = 1'b0;   // недопустимые cond - никогда
            endcase
            clear_prog;
            li(1, a); li(2, b);
            emit(ALU(F_CMP, 1, 2));
            emit(BR(cond, 8'd2));         // -> LDI R5, 0x0A
            emit(LDI(5, 8'h0E));          // путь "не перешли"
            emit(BR(C_AL, 8'd1));         // -> HALT
            emit(LDI(5, 8'h0A));          // путь "перешли"
            emit(HALT);
            run_prog(100);
            expect(R(5), exp_taken ? 16'h000A : 16'h000E, "branch taken?");
            expect(FLAGS(0), {a == b, a < b, diff[15], ovf}, "CMP flags");
        end
    endtask

    reg [7:0]  imm;
    reg [15:0] pa [0:9];
    reg [15:0] pb [0:9];
    integer    t_before, t_after, half;
    reg        prev;

    initial begin
        $display("=== ISA system test ===");
        rst = 1;

        // ============ 1. Непосредственные операнды =============
        test_name = "LDI/LUI/ADDI";
        clear_prog;
        emit(LDI(1, 8'hAB));          // R1 = 0x00AB
        emit(LDI(2, 8'hFF));
        emit(LUI(2, 8'h12));          // R2 = 0x12FF
        emit(LDI(3, 8'd5));
        emit(ADDI(3, 8'hF9));         // R3 = 5 - 7 = 0xFFFE
        emit(ADDI(4, 8'd127));        // R4 = 127
        emit(LDI(0, 8'h55));          // R0 остаётся 0
        emit(ADDI(0, 8'd1));
        emit(LDI(6, 8'h80));          // zero-extend: 0x0080
        emit(LUI(7, 8'hC3));          // R7 = 0xC300
        emit(HALT);
        run_prog(100);
        expect(R(1), 16'h00AB, "LDI");
        expect(R(2), 16'h12FF, "LDI+LUI");
        expect(R(3), 16'hFFFE, "ADDI negative");
        expect(R(4), 16'h007F, "ADDI +127");
        expect(R(0), 16'h0000, "R0 hardwired zero");
        expect(R(6), 16'h0080, "LDI zero-extends");
        expect(R(7), 16'hC300, "LUI keeps low byte");

        // ADDI: результат и флаги против эталона (как ADD с sext(imm8))
        test_name = "ADDI flags";
        for (k = 0; k < 60; k = k + 1) begin
            case (k)
                0:       begin pa[0] = 16'h7FFF; imm = 8'h01; end   // переполнение
                1:       begin pa[0] = 16'hFFFF; imm = 8'h01; end   // перенос, ноль
                2:       begin pa[0] = 16'h8000; imm = 8'h80; end   // -32768 + (-128)
                3:       begin pa[0] = 16'h0000; imm = 8'h00; end
                default: begin pa[0] = $random;  imm = $random; end
            endcase
            pb[0] = {{8{imm[7]}}, imm};                // знаковое расширение imm8
            clear_prog;
            li(1, pa[0]);
            emit(ADDI(1, pb[0][7:0]));
            emit(HALT);
            run_prog(100);
            ref = alu_ref(F_ADD, pa[0], pb[0]);
            expect(R(1), ref[15:0], "ADDI result");
            expect(FLAGS(0), {ref[15:0] == 16'h0000, ref[16], ref[15], ref[17]}, "ADDI flags");
        end

        // ============ 2. Все операции АЛУ через ISA =============
        pa[0] = 16'h0000; pa[1] = 16'h0001; pa[2] = 16'h7FFF; pa[3] = 16'h8000; pa[4] = 16'hFFFF;
        pa[5] = 16'h00F0; pa[6] = 16'h1234; pa[7] = 16'h8001; pa[8] = 16'h0003; pa[9] = 16'hB6C3;
        for (k = 0; k <= 10; k = k + 1) begin
            for (i = 0; i < 10; i = i + 1)
                for (j = 0; j < 10; j = j + 1)
                    test_alu_op(k, pa[i], pa[j]);
            for (i = 0; i < 30; i = i + 1)
                test_alu_op(k, $random, $random);
        end

        // ============ 3. Недопустимые funct, флаги MOV/CMP =========
        test_name = "invalid ALU funct";
        for (k = 11; k <= 15; k = k + 1) begin
            clear_prog;
            emit(LDI(1, 8'd9)); emit(LDI(2, 8'd9));
            emit(ALU(F_CMP, 1, 2));                 // Z = 1
            emit(ALU(k, 1, 2));                     // не должна ничего сделать
            emit(HALT);
            run_prog(100);
            expect(R(1), 16'd9, "rd unchanged");
            expect(FLAGS(0), 4'b1000, "flags unchanged");
        end
        test_name = "MOV keeps flags";
        clear_prog;
        emit(LDI(1, 8'd1)); emit(LDI(2, 8'd2));
        emit(ALU(F_CMP, 1, 2));                     // 1-2: Z0 C1 S1 O0
        emit(ALU(F_MOV, 3, 1));
        emit(HALT);
        run_prog(100);
        expect(R(3), 16'd1, "MOV result");
        expect(FLAGS(0), 4'b0110, "flags after MOV");

        // ============ 4. Ветвления: все условия =============
        pa[0] = 16'd5;    pb[0] = 16'd5;
        pa[1] = 16'd3;    pb[1] = 16'd5;
        pa[2] = 16'd5;    pb[2] = 16'd3;
        pa[3] = 16'hFFFF; pb[3] = 16'd1;       // -1 vs 1
        pa[4] = 16'h8000; pb[4] = 16'd1;       // переполнение при вычитании
        pa[5] = 16'd1;    pb[5] = 16'h8000;    // переполнение, 1 > -32768
        pa[6] = 16'h7FFF; pb[6] = 16'hFFFF;    // 32767 - (-1) -> переполнение
        pa[7] = 16'h0000; pb[7] = 16'h0000;
        pa[8] = 16'h8000; pb[8] = 16'h8000;
        pa[9] = 16'hFFFE; pb[9] = 16'hFFFF;    // -2 vs -1
        for (k = 0; k < 16; k = k + 1)
            for (i = 0; i < 10; i = i + 1)
                test_branch(k, pa[i], pb[i]);
        for (k = 0; k < 13; k = k + 1)
            for (i = 0; i < 15; i = i + 1)
                test_branch(k, $random, $random);

        // Отрицательное смещение (переход назад) - проверено в LOOP и сортировке;
        // дополнительно: максимальные смещения +127 / -128
        test_name = "branch far offsets";
        clear_prog;
        emit(BR(C_AL, 8'd127));                     // 0 -> 128
        for (i = 1; i < 128; i = i + 1) emit(HALT); // сюда попадать нельзя
        emit(LDI(1, 8'd1));                         // 128
        emit(JMP(12'd300));                         // 129
        p = 300;
        emit(LDI(2, 8'd2));                         // 300
        emit(BR(C_AL, 8'h80));                      // 301 -> 302-128 = 174
        p = 174;
        emit(LDI(3, 8'd3));                         // 174
        emit(HALT);
        run_prog(200);
        expect(R(1), 16'd1, "offset +127");
        expect(R(2), 16'd2, "JMP absolute");
        expect(R(3), 16'd3, "offset -128");

        // ============ 5. JMP, CALL/JR, LOOP =============
        test_name = "JMP";
        clear_prog;
        emit(LDI(1, 8'd1));       // 0
        emit(JMP(12'd4));         // 1
        emit(LDI(1, 8'hEE));      // 2 - пропускается
        emit(HALT);               // 3
        emit(LDI(2, 8'd2));       // 4
        emit(HALT);               // 5
        run_prog(100);
        expect(R(1), 16'd1, "skipped instr not executed");
        expect(R(2), 16'd2, "jump target executed");

        test_name = "JMP high address";
        clear_prog;
        emit(JMP(12'hFFE));
        p = 12'hFFE;
        emit(LDI(1, 8'h77));
        emit(HALT);
        run_prog(100);
        expect(R(1), 16'h0077, "JMP to 0xFFE");

        test_name = "CALL/JR";
        clear_prog;
        emit(LDI(1, 8'd1));       // 0
        emit(CALL(12'd6));        // 1  R15 = 2
        emit(LDI(3, 8'd3));       // 2  после возврата
        emit(CALL(12'd8));        // 3  R15 = 4
        emit(HALT);               // 4
        emit(HALT);               // 5
        emit(LDI(2, 8'd2));       // 6  подпрограмма 1
        emit(JR(15));             // 7
        emit(ADDI(2, 8'd10));     // 8  подпрограмма 2
        emit(JR(15));             // 9
        run_prog(200);
        expect(R(2), 16'd12, "both subroutines executed");
        expect(R(3), 16'd3, "returned to caller");
        expect(R(15), 16'd4, "link register = return address");

        test_name = "LOOP";
        clear_prog;
        emit(LDI(1, 8'd5));       // 0  счётчик
        emit(LDI(2, 8'd0));       // 1
        emit(ADDI(2, 8'd3));      // 2  тело цикла
        emit(LOOP(1, 8'hFE));     // 3  -> 2 (4 - 2)
        emit(HALT);               // 4
        run_prog(200);
        expect(R(2), 16'd15, "body executed 5 times");
        expect(R(1), 16'd0, "counter = 0 at exit");

        test_name = "LOOP keeps flags, count=1";
        clear_prog;
        emit(LDI(1, 8'd1));
        emit(LDI(3, 8'd7));
        emit(ALU(F_CMP, 3, 3));   // Z=1
        emit(LOOP(1, 8'hFF));     // R1 = 0, перехода нет
        emit(HALT);
        run_prog(100);
        expect(R(1), 16'd0, "counter decremented");
        expect(FLAGS(0), 4'b1000, "flags unchanged by LOOP");

        // ============ 6. LOAD / STORE =============
        test_name = "LOAD/STORE";
        clear_ram;
        clear_prog;
        emit(LDI(1, 8'h10));          // база
        emit(LDI(2, 8'h55));
        emit(LDI(3, 8'h66));
        emit(STORE(2, 1, 4'd0));      // [0x10] = 0x55
        emit(STORE(2, 1, 4'd15));     // [0x1F] = 0x55
        emit(STORE(3, 1, 4'd3));      // [0x13] = 0x66
        emit(LOAD(4, 1, 4'd3));       // R4 = 0x66 (сразу после записи)
        emit(LOAD(5, 1, 4'd15));      // R5 = 0x55
        emit(STORE(2, 0, 4'd1));      // [0x01] = 0x55 (база R0)
        li(6, 16'h03FF);
        emit(STORE(3, 6, 4'd0));      // [0x3FF] = 0x66 (последняя ячейка)
        emit(LOAD(7, 6, 4'd0));
        emit(LOAD(8, 1, 4'd1));       // пустая ячейка = 0
        emit(HALT);
        run_prog(200);
        expect(dut.u_mem.u_ram.mem[16'h10],  16'h55, "RAM[0x10]");
        expect(dut.u_mem.u_ram.mem[16'h1F],  16'h55, "RAM[0x1F]");
        expect(dut.u_mem.u_ram.mem[16'h13],  16'h66, "RAM[0x13]");
        expect(dut.u_mem.u_ram.mem[16'h01],  16'h55, "RAM[0x01]");
        expect(dut.u_mem.u_ram.mem[16'h3FF], 16'h66, "RAM[0x3FF]");
        expect(R(4), 16'h66, "LOAD after STORE");
        expect(R(5), 16'h55, "LOAD off 15");
        expect(R(7), 16'h66, "LOAD last cell");
        expect(R(8), 16'h00, "LOAD empty cell");

        test_name = "Unmapped data addresses";
        clear_ram;
        clear_prog;
        li(1, 16'h03FF);
        li(2, 16'h07FF);
        li(3, 16'hFEFF);
        li(4, 16'h02FF);
        li(5, 16'hA001);
        li(6, 16'hB002);
        li(7, 16'hC003);
        li(8, 16'hDEAD);
        emit(STORE(5, 0, 0));       // контрольное слово по 0x0000
        emit(STORE(6, 1, 0));       // контрольное слово по 0x03FF
        emit(STORE(7, 4, 0));       // контрольное слово по 0x02FF
        emit(STORE(8, 1, 1));       // 0x03FF + 1 = 0x0400
        emit(STORE(8, 2, 0));       // 0x07FF, те же младшие биты, что у 0x03FF
        emit(STORE(8, 3, 0));       // 0xFEFF, непосредственно перед MMIO
        emit(LOAD(9, 1, 1));
        emit(LOAD(10, 2, 0));
        emit(LOAD(11, 3, 0));
        emit(LOAD(12, 0, 0));
        emit(LOAD(13, 1, 0));
        emit(LOAD(14, 4, 0));
        emit(HALT);
        run_prog(200);
        expect(R(9),  16'h0000, "read 0x0400 returns zero");
        expect(R(10), 16'h0000, "read 0x07FF returns zero");
        expect(R(11), 16'h0000, "read 0xFEFF returns zero");
        expect(R(12), 16'hA001, "0x0400 does not overwrite 0x0000");
        expect(R(13), 16'hB002, "0x07FF does not overwrite 0x03FF");
        expect(R(14), 16'hC003, "0xFEFF does not overwrite 0x02FF");
        expect(gpio_out, 16'h0000, "unmapped writes do not affect GPIO");
        expect(pwm_div, 16'h0000, "unmapped writes do not affect PWM");

        // ============ 7. MMIO =============
        test_name = "MMIO";
        clear_ram;
        gpio_in = 16'h1234;
        keys    = 16'h8001;
        clear_prog;
        li(1, 16'hFF00);              // база периферии
        emit(LDI(2, 8'hA5));
        emit(STORE(2, 1, 4'd0));      // GPIO_OUT = 0xA5
        emit(LOAD(3, 1, 4'd0));       // readback
        emit(LOAD(4, 1, 4'd1));       // GPIO_IN
        emit(LOAD(5, 1, 4'd4));       // KEYS
        emit(LOAD(6, 1, 4'd2));       // TIMER t0
        emit(NOP);
        emit(NOP);
        emit(LOAD(7, 1, 4'd2));       // TIMER t0 + 9
        emit(ALU(F_SUB, 7, 6));
        emit(LDI(8, 8'd100));
        emit(STORE(8, 1, 4'd3));      // PWM_DIV = 100
        emit(LOAD(9, 1, 4'd3));
        li(10, 16'hFF10);             // неотображённый адрес
        emit(LDI(11, 8'h77));
        emit(STORE(2, 10, 4'd0));     // запись в пустоту
        emit(LOAD(11, 10, 4'd0));     // чтение -> 0
        emit(STORE(2, 1, 4'd2));      // попытка записи в TIMER (только чтение)
        emit(HALT);
        run_prog(300);
        expect(gpio_out, 16'h00A5, "GPIO_OUT pins");
        expect(R(3), 16'h00A5, "GPIO_OUT readback");
        expect(R(4), 16'h1234, "GPIO_IN");
        expect(R(5), 16'h8001, "KEYS");
        expect(R(7), 16'd9, "TIMER delta = 3 instr * 3 cycles");
        expect(pwm_div, 16'd100, "PWM_DIV via STORE");
        expect(R(9), 16'd100, "PWM_DIV readback");
        expect(R(11), 16'h0000, "unmapped MMIO reads 0");
        expect(dut.u_mem.u_ram.mem[16'h300], 16'h0000, "RAM alias of 0xFF00 untouched");
        expect(dut.u_mem.u_ram.mem[16'h302], 16'h0000, "RAM alias of 0xFF02 untouched");
        expect(dut.u_mem.u_ram.mem[16'h310], 16'h0000, "RAM alias of 0xFF10 untouched");
        gpio_in = 0; keys = 0;

        // ============ 8. FREQ_GEN =============
        test_name = "FREQ_GEN";
        clear_ram;
        clear_prog;
        emit(LDI(1, 8'd50));
        emit(FREQ(1, 4'd0));          // делитель = 50 одной командой
        emit(HALT);
        run_prog(100);
        expect(pwm_div, 16'd50, "divider loaded");
        expect(R(1), 16'd50, "rs unchanged");
        for (i = 0; i < 16; i = i + 1)
            expect(dut.u_mem.u_ram.mem[i], 16'h0000, "RAM untouched");
        // Измерение частоты: полупериод = 50 тактов
        prev = pwm_out; half = 0;
        while (pwm_out == prev && half < 1000) begin @(posedge clk); #1; half = half + 1; end
        prev = pwm_out; half = 0;
        while (pwm_out == prev && half < 1000) begin @(posedge clk); #1; half = half + 1; end
        expect(half, 50, "pwm half-period after FREQ_GEN");

        test_name = "FREQ_GEN silence";
        clear_prog;
        emit(LDI(1, 8'd20));
        emit(FREQ(1, 4'd0));
        emit(FREQ(0, 4'd0));          // R0 = 0 -> тишина
        emit(HALT);
        run_prog(100);
        expect(pwm_div, 16'd0, "divider = 0");
        for (i = 0; i < 100; i = i + 1) begin
            @(posedge clk); #1;
            if (pwm_out !== 1'b0) begin expect(pwm_out, 0, "silent output"); i = 100; end
        end

        // ============ 9. Резерв, HALT, CPI =============
        test_name = "reserved opcodes";
        clear_ram;
        clear_prog;
        emit(16'hC123); emit(16'hD456); emit(16'hE789); emit(16'hFABC);
        emit(16'h0300);               // SYS f=3 (не определена) = NOP
        emit(LDI(1, 8'd7));
        emit(HALT);
        run_prog(100);
        expect(R(1), 16'd7, "execution continued");
        for (i = 2; i < 16; i = i + 1) expect(R(i), 16'h0000, "other regs untouched");
        for (i = 0; i < 16; i = i + 1) expect(dut.u_mem.u_ram.mem[i], 16'h0000, "RAM untouched");

        test_name = "CPI = 3";
        clear_prog;
        for (i = 0; i < 10; i = i + 1) emit(NOP);
        emit(HALT);
        run_prog(100);
        expect(cycles, 33, "11 instructions * 3 cycles");

        test_name = "HALT freezes CPU";
        t_before = dut.u_cpu.pc;
        repeat (50) @(posedge clk);
        #1;
        expect(dut.u_cpu.pc, t_before, "PC frozen");
        expect(halted, 1, "still halted");

        $display("Checks: %0d, errors: %0d", checks, errors);
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL");
        $finish;
    end
endmodule
