// ============================================================================
// tb_selection_sort.v - Автоматический тестбенч для оценки «3»
// ----------------------------------------------------------------------------
// Подаёт только clk и rst. Процессор сам выполняет программу из ROM.
// После HALT тестбенч проверяет, что массив в RAM отсортирован и совпадает
// с эталоном, печатает PASS/FAIL и пишет временные диаграммы (VCD).
// Параметры ROM_FILE / RAM_FILE можно переопределить: iverilog -P...
// ============================================================================
`timescale 1ns / 1ps

module tb_selection_sort;
`ifdef ASSEMBLED_SORT
    parameter ROM_FILE = "sim/selection_sort.hex";
    parameter ROM_BIN  = 0;
    parameter VCD_FILE = "sim/selection_sort_asm.vcd";
`else
    parameter ROM_FILE = "programs/grade3_selection_sort/selection_sort.bin";
    parameter ROM_BIN  = 1;
    parameter VCD_FILE = "sim/selection_sort.vcd";
`endif
    parameter RAM_FILE = "programs/grade3_selection_sort/data.bin";
    parameter N        = 10;
    parameter MAX_CYCLES = 20000;

    reg clk = 1'b0;
    reg rst = 1'b1;
    wire [15:0] gpio_out, pwm_div;
    wire        pwm_out, halted;

    soc_top #(
        .ROM_FILE(ROM_FILE), .ROM_BIN(ROM_BIN), .RAM_FILE(RAM_FILE)
    ) dut (
        .clk(clk), .rst(rst),
        .gpio_in(16'h0000), .keys(16'h0000),
        .gpio_out(gpio_out), .pwm_out(pwm_out), .pwm_div(pwm_div),
        .halted(halted)
    );

    always #5 clk = ~clk;   // 100 МГц (период 10 нс)

    // Эталон: отсортированный массив
    reg signed [15:0] expected [1:N];
    initial begin
        expected[1] = -8;  expected[2] = -3; expected[3] = -1; expected[4] = 0;
        expected[5] = 3;   expected[6] = 5;  expected[7] = 7;  expected[8] = 12;
        expected[9] = 25;  expected[10] = 100;
    end

    integer i, cycles, errors;

    initial begin
        $dumpfile(VCD_FILE);
        $dumpvars(0, tb_selection_sort);

        $display("=== Selection Sort: SoC test ===");
        $write("RAM before:");
        for (i = 1; i <= N; i = i + 1)
            $write(" %0d", $signed(dut.u_mem.u_ram.mem[i]));
        $write("\n");

        repeat (2) @(posedge clk);
        @(negedge clk) rst = 1'b0;     // снятие сброса между фронтами (без гонки)

        cycles = 0;
        while (!halted && cycles < MAX_CYCLES) begin
            @(posedge clk); #1;                // #1: дать регистрам обновиться
            cycles = cycles + 1;
        end
        #1;

        if (!halted) begin
            $display("FAIL: timeout, CPU did not reach HALT in %0d cycles", MAX_CYCLES);
            $finish;
        end

        $write("RAM after: ");
        for (i = 1; i <= N; i = i + 1)
            $write(" %0d", $signed(dut.u_mem.u_ram.mem[i]));
        $write("\n");

        errors = 0;
        for (i = 1; i <= N; i = i + 1) begin
            if ($signed(dut.u_mem.u_ram.mem[i]) !== expected[i]) begin
                $display("  mismatch at [%0d]: got %0d, expected %0d",
                         i, $signed(dut.u_mem.u_ram.mem[i]), expected[i]);
                errors = errors + 1;
            end
        end

        $display("Cycles until HALT: %0d (instructions: %0d, CPI = 3)", cycles, cycles / 3);
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
