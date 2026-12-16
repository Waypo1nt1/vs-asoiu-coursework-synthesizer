`timescale 1ns / 1ps
// ============================================================================
// soc_top.v - Система на кристалле (SoC), модуль верхнего уровня
// ----------------------------------------------------------------------------
//   cpu_core  <-> memory_top (Instruction ROM + Data RAM)
//   cpu_core  <-> mmio_decoder <-> GPIO, TIMER, PWM_TONE, KEYS
//   cpu_core  --FREQ_GEN-------> PWM_TONE (прямой порт аппаратного ускорения)
// ============================================================================
module soc_top #(
    parameter W         = 16,
    parameter PC_W      = 12,
    parameter RAM_AW    = 10,
    parameter ROM_FILE  = "program.bin",
    parameter ROM_BIN   = 1,
    parameter RAM_FILE  = "",
    parameter TIMER_PRESCALE = 1
)(
    input  wire         clk,
    input  wire         rst,
    input  wire [W-1:0] gpio_in,    // датчики / переключатели
    input  wire [W-1:0] keys,       // клавиатура (маска нажатых клавиш)
    output wire [W-1:0] gpio_out,   // светодиоды / насос / клапаны
    output wire         pwm_out,    // выход на пьезодинамик
    output wire [W-1:0] pwm_div,    // текущий делитель (для моста/отладки)
    output wire         halted
);
    // ---- Шины ядра -------------------------------------------------------
    wire [PC_W-1:0] imem_addr;
    wire [15:0]     imem_data;
    wire [W-1:0]    dmem_addr, dmem_wdata, dmem_rdata;
    wire            dmem_we, dmem_re;
    wire            freq_we;
    wire [W-1:0]    freq_data;
    wire [3:0]      freq_mode;

    cpu_core #(.W(W), .PC_W(PC_W)) u_cpu (
        .clk(clk), .rst(rst),
        .imem_addr(imem_addr), .imem_data(imem_data),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_we(dmem_we), .dmem_re(dmem_re), .dmem_rdata(dmem_rdata),
        .freq_we(freq_we), .freq_data(freq_data), .freq_mode(freq_mode),
        .halted(halted)
    );

    // ---- Память ----------------------------------------------------------
    wire         we_ram, we_gpio, we_pwm;
    wire [W-1:0] ram_rdata;

    memory_top #(
        .W(W), .PC_W(PC_W), .RAM_AW(RAM_AW),
        .ROM_FILE(ROM_FILE), .ROM_BIN(ROM_BIN), .RAM_FILE(RAM_FILE)
    ) u_mem (
        .clk(clk),
        .imem_addr(imem_addr), .imem_data(imem_data),
        .ram_we(we_ram), .ram_addr(dmem_addr),
        .ram_wdata(dmem_wdata), .ram_rdata(ram_rdata)
    );

    // ---- Периферия -------------------------------------------------------
    wire [W-1:0] gpio_in_rdata, gpio_out_rdata, timer_count;

    gpio #(.W(W)) u_gpio (
        .clk(clk), .rst(rst), .we(we_gpio), .wdata(dmem_wdata),
        .pins_in(gpio_in), .pins_out(gpio_out),
        .in_rdata(gpio_in_rdata), .out_rdata(gpio_out_rdata)
    );

    timer #(.W(W), .PRESCALE(TIMER_PRESCALE)) u_timer (
        .clk(clk), .rst(rst), .count(timer_count)
    );

    // Запись в ШИМ: либо STORE в PWM_DIV, либо инструкция FREQ_GEN
    pwm_tone #(.W(W)) u_pwm (
        .clk(clk), .rst(rst),
        .we(we_pwm | freq_we),
        .wdata(freq_we ? freq_data : dmem_wdata),
        .div(pwm_div), .pwm_out(pwm_out)
    );

    // Клавиатура: синхронизация входа двумя триггерами
    reg [W-1:0] keys_s1, keys_s2;
    always @(posedge clk) begin
        if (rst) begin keys_s1 <= {W{1'b0}}; keys_s2 <= {W{1'b0}}; end
        else     begin keys_s1 <= keys;      keys_s2 <= keys_s1;   end
    end

    // ---- Дешифратор адреса -----------------------------------------------
    mmio_decoder #(.W(W), .RAM_AW(RAM_AW)) u_dec (
        .addr(dmem_addr), .we(dmem_we),
        .we_ram(we_ram), .we_gpio(we_gpio), .we_pwm(we_pwm),
        .ram_rdata(ram_rdata),
        .gpio_out_rdata(gpio_out_rdata), .gpio_in_rdata(gpio_in_rdata),
        .timer_rdata(timer_count), .pwm_rdata(pwm_div), .keys_rdata(keys_s2),
        .cpu_rdata(dmem_rdata)
    );
endmodule
