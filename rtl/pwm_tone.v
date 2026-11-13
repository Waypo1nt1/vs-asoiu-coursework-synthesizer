`timescale 1ns / 1ps
// ============================================================================
// pwm_tone.v - ШИМ-генератор тона для пьезодинамика
// ----------------------------------------------------------------------------
// Регистр делителя DIV задаёт частоту меандра на выходе:
//   f_out = f_clk / (2 * DIV),   DIV = 0 -> тишина (выход = 0)
// Делитель записывается двумя путями:
//   1) обычным STORE по адресу PWM_DIV (MMIO);
//   2) кастомной инструкцией FREQ_GEN - напрямую из ядра, минуя шину данных.
// ============================================================================
module pwm_tone #(
    parameter W = 16
)(
    input  wire         clk,
    input  wire         rst,
    input  wire         we,
    input  wire [W-1:0] wdata,
    output reg  [W-1:0] div,
    output reg          pwm_out
);
    reg [W-1:0] cnt;

    always @(posedge clk) begin
        if (rst) begin
            div     <= {W{1'b0}};
            cnt     <= {W{1'b0}};
            pwm_out <= 1'b0;
        end else if (we) begin
            div     <= wdata;          // новая нота: перезапуск периода
            cnt     <= {W{1'b0}};
            pwm_out <= 1'b0;
        end else if (div == {W{1'b0}}) begin
            cnt     <= {W{1'b0}};
            pwm_out <= 1'b0;
        end else if (cnt >= div - 1'b1) begin
            cnt     <= {W{1'b0}};
            pwm_out <= ~pwm_out;
        end else begin
            cnt <= cnt + 1'b1;
        end
    end
endmodule
