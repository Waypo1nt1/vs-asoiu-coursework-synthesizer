// ============================================================================
// tb_peripherals.v - Модульные тесты периферии и дешифратора адреса
// ----------------------------------------------------------------------------
//  * pwm_tone   : полупериод меандра = DIV тактов для разных DIV, DIV = 0 -> тишина,
//                 перезапись делителя на лету
//  * timer      : инкремент каждые PRESCALE тактов (PRESCALE = 1 и 4)
//  * gpio       : запись выходов, задержка синхронизатора входов = 2 такта
//  * mmio_decoder: границы диапазонов, маршрутизация we и мультиплексор чтения
// ============================================================================
`timescale 1ns / 1ps

module tb_peripherals;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    integer errors = 0;
    task expect(input [31:0] got, input [31:0] exp, input [8*48:1] what);
        if (got !== exp) begin
            errors = errors + 1;
            $display("  FAIL %0s: got %0d (0x%h), expected %0d (0x%h)", what, got, got, exp, exp);
        end
    endtask

    // ---------------- pwm_tone ----------------
    reg         pwm_we = 0;
    reg  [15:0] pwm_wd = 0;
    wire [15:0] pwm_div;
    wire        pwm_out;
    pwm_tone #(.W(16)) u_pwm (.clk(clk), .rst(rst), .we(pwm_we), .wdata(pwm_wd),
                              .div(pwm_div), .pwm_out(pwm_out));

    // ---------------- timers ----------------
    wire [15:0] t1_count, t4_count;
    timer #(.W(16), .PRESCALE(1)) u_t1 (.clk(clk), .rst(rst), .count(t1_count));
    timer #(.W(16), .PRESCALE(4)) u_t4 (.clk(clk), .rst(rst), .count(t4_count));

    // ---------------- gpio ----------------
    reg         g_we = 0;
    reg  [15:0] g_wd = 0, g_in = 0;
    wire [15:0] g_out, g_in_rd, g_out_rd;
    gpio #(.W(16)) u_gpio (.clk(clk), .rst(rst), .we(g_we), .wdata(g_wd), .pins_in(g_in),
                           .pins_out(g_out), .in_rdata(g_in_rd), .out_rdata(g_out_rd));

    // ---------------- mmio_decoder ----------------
    reg  [15:0] d_addr = 0;
    reg         d_we = 0;
    wire        we_ram, we_gpio, we_pwm;
    wire [15:0] d_rdata;
    mmio_decoder #(.W(16)) u_dec (
        .addr(d_addr), .we(d_we), .we_ram(we_ram), .we_gpio(we_gpio), .we_pwm(we_pwm),
        .ram_rdata(16'h1111), .gpio_out_rdata(16'h2222), .gpio_in_rdata(16'h3333),
        .timer_rdata(16'h4444), .pwm_rdata(16'h5555), .keys_rdata(16'h6666),
        .cpu_rdata(d_rdata));

    // Измерение полупериода ШИМ: число тактов между переключениями pwm_out
    task measure_pwm(input [15:0] div);
        integer cnt, half1, half2;
        reg prev;
        begin
            @(negedge clk); pwm_we = 1; pwm_wd = div;
            @(negedge clk); pwm_we = 0;
            expect(pwm_div, div, "pwm div register");
            // ждём первое переключение, затем меряем два полупериода
            prev = pwm_out; cnt = 0;
            while (pwm_out == prev && cnt < 100000) begin @(posedge clk); #1; cnt = cnt + 1; end
            prev = pwm_out; half1 = 0;
            while (pwm_out == prev && half1 < 100000) begin @(posedge clk); #1; half1 = half1 + 1; end
            prev = pwm_out; half2 = 0;
            while (pwm_out == prev && half2 < 100000) begin @(posedge clk); #1; half2 = half2 + 1; end
            expect(half1, div, "pwm half-period #1");
            expect(half2, div, "pwm half-period #2");
        end
    endtask

    integer i, t0;

    initial begin
        $display("=== Peripherals unit test ===");
        repeat (2) @(posedge clk);
        #1 rst = 0;

        // ---- PWM ----
        measure_pwm(16'd1);
        measure_pwm(16'd2);
        measure_pwm(16'd7);
        measure_pwm(16'd100);
        measure_pwm(16'd1000);
        // DIV = 0 -> тишина
        @(negedge clk); pwm_we = 1; pwm_wd = 0;
        @(negedge clk); pwm_we = 0;
        for (i = 0; i < 200; i = i + 1) begin
            @(posedge clk); #1;
            if (pwm_out !== 1'b0) begin errors = errors + 1; $display("  FAIL pwm not silent"); i = 200; end
        end

        // ---- TIMER ----
        @(posedge clk); #1; t0 = t1_count;
        repeat (37) @(posedge clk); #1;
        expect(t1_count - t0, 37, "timer prescale 1");
        t0 = t4_count;
        repeat (40) @(posedge clk); #1;
        expect(t4_count - t0, 10, "timer prescale 4");

        // ---- GPIO ----
        @(negedge clk); g_we = 1; g_wd = 16'hA5C3;
        @(negedge clk); g_we = 0;
        expect(g_out, 16'hA5C3, "gpio out");
        expect(g_out_rd, 16'hA5C3, "gpio out readback");
        @(negedge clk); g_in = 16'h1234;
        @(posedge clk); #1; expect(g_in_rd == 16'h1234, 0, "gpio in: not visible after 1 edge");
        @(posedge clk); #1; expect(g_in_rd, 16'h1234, "gpio in: visible after 2 edges");

        // ---- MMIO decoder ----
        d_we = 1;
        d_addr = 16'h0000; #1; expect({we_ram, we_gpio, we_pwm}, 3'b100, "dec 0x0000 we");
                               expect(d_rdata, 16'h1111, "dec 0x0000 read RAM");
        d_addr = 16'h03FF; #1; expect({we_ram, we_gpio, we_pwm}, 3'b100, "dec 0x03FF we");
                               expect(d_rdata, 16'h1111, "dec 0x03FF read RAM");
        d_addr = 16'h0400; #1; expect({we_ram, we_gpio, we_pwm}, 3'b000, "dec 0x0400 unmapped");
                               expect(d_rdata, 16'h0000, "dec 0x0400 read zero");
        d_addr = 16'hFEFF; #1; expect({we_ram, we_gpio, we_pwm}, 3'b000, "dec 0xFEFF unmapped");
                               expect(d_rdata, 16'h0000, "dec 0xFEFF read zero");
        d_addr = 16'hFF00; #1; expect({we_ram, we_gpio, we_pwm}, 3'b010, "dec 0xFF00 -> GPIO");
                               expect(d_rdata, 16'h2222, "dec read GPIO_OUT");
        d_addr = 16'hFF01; #1; expect({we_ram, we_gpio, we_pwm}, 3'b000, "dec 0xFF01 read-only");
                               expect(d_rdata, 16'h3333, "dec read GPIO_IN");
        d_addr = 16'hFF02; #1; expect({we_ram, we_gpio, we_pwm}, 3'b000, "dec 0xFF02 read-only");
                               expect(d_rdata, 16'h4444, "dec read TIMER");
        d_addr = 16'hFF03; #1; expect({we_ram, we_gpio, we_pwm}, 3'b001, "dec 0xFF03 -> PWM");
                               expect(d_rdata, 16'h5555, "dec read PWM_DIV");
        d_addr = 16'hFF04; #1; expect({we_ram, we_gpio, we_pwm}, 3'b000, "dec 0xFF04 read-only");
                               expect(d_rdata, 16'h6666, "dec read KEYS");
        d_addr = 16'hFF05; #1; expect({we_ram, we_gpio, we_pwm}, 3'b000, "dec 0xFF05 unmapped");
                               expect(d_rdata, 16'h0000, "dec read unmapped = 0");
        d_addr = 16'hFFFF; #1; expect({we_ram, we_gpio, we_pwm}, 3'b000, "dec 0xFFFF unmapped");
        d_we = 0;
        d_addr = 16'h0010; #1; expect({we_ram, we_gpio, we_pwm}, 3'b000, "dec we=0 -> no writes");
        d_addr = 16'hFF00; #1; expect({we_ram, we_gpio, we_pwm}, 3'b000, "dec we=0 -> no writes (mmio)");

        // ---- Сброс периферии ----
        @(negedge clk); rst = 1; @(posedge clk); #1;
        expect(pwm_div, 0, "reset pwm div");
        expect(g_out, 0, "reset gpio out");
        expect(t1_count, 0, "reset timer");

        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
