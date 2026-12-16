`timescale 1ns / 1ps
// ============================================================================
// mmio_decoder.v - Дешифратор адреса (Memory-Mapped I/O)
// ----------------------------------------------------------------------------
// Карта адресного пространства данных (16 бит):
//   0x0000 - 0x03FF : Data RAM (1024 слова)
//   0x0400 - 0xFEFF : свободно (чтение возвращает 0, запись игнорируется)
//   0xFF00          : GPIO_OUT  (W/R) - светодиоды / исполнительные устройства
//   0xFF01          : GPIO_IN   (R)   - переключатели / датчики
//   0xFF02          : TIMER     (R)   - 16-битный свободный счётчик
//   0xFF03          : PWM_DIV   (W/R) - делитель ШИМ-генератора тона (0 = тишина)
//   0xFF04          : KEYS      (R)   - битовая маска нажатых клавиш (16 клавиш)
// Любой адрес 0xFFxx считается периферией: запись в RAM по нему невозможна.
// ============================================================================
module mmio_decoder #(
    parameter W = 16,
    parameter RAM_AW = 10
)(
    input  wire [W-1:0] addr,
    input  wire         we,
    // Сигналы записи в устройства
    output wire         we_ram,
    output wire         we_gpio,
    output wire         we_pwm,
    // Данные от устройств
    input  wire [W-1:0] ram_rdata,
    input  wire [W-1:0] gpio_out_rdata,
    input  wire [W-1:0] gpio_in_rdata,
    input  wire [W-1:0] timer_rdata,
    input  wire [W-1:0] pwm_rdata,
    input  wire [W-1:0] keys_rdata,
    // Данные в процессор
    output reg  [W-1:0] cpu_rdata
);
    localparam A_GPIO_OUT = 8'h00;
    localparam A_GPIO_IN  = 8'h01;
    localparam A_TIMER    = 8'h02;
    localparam A_PWM_DIV  = 8'h03;
    localparam A_KEYS     = 8'h04;

    wire       is_mmio = (addr[W-1:8] == {(W-8){1'b1}});   // 0xFFxx
    // Проверяем полный адрес до передачи младших RAM_AW бит в память.
    wire       is_ram = !is_mmio && ((addr >> RAM_AW) == {W{1'b0}});
    wire [7:0] reg_sel = addr[7:0];

    assign we_ram  = we &  is_ram;
    assign we_gpio = we &  is_mmio & (reg_sel == A_GPIO_OUT);
    assign we_pwm  = we &  is_mmio & (reg_sel == A_PWM_DIV);

    always @(*) begin
        if (is_ram) begin
            cpu_rdata = ram_rdata;
        end else if (is_mmio) begin
            case (reg_sel)
                A_GPIO_OUT: cpu_rdata = gpio_out_rdata;
                A_GPIO_IN:  cpu_rdata = gpio_in_rdata;
                A_TIMER:    cpu_rdata = timer_rdata;
                A_PWM_DIV:  cpu_rdata = pwm_rdata;
                A_KEYS:     cpu_rdata = keys_rdata;
                default:    cpu_rdata = {W{1'b0}};
            endcase
        end else begin
            cpu_rdata = {W{1'b0}};
        end
    end
endmodule
