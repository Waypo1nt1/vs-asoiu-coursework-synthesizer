`timescale 1us / 1ns

// Each line requests one 20 ms block at a 50 kHz SoC clock.
// Pack two-bit samples in chronological order: 0=silence, 1=low, 2=high.
module synthesizer_bridge;
    localparam STDIN = 32'h80000000;
    localparam SAMPLES = 500;
    reg clk = 0, rst = 1;
    reg [15:0] keys = 0;
    wire [15:0] mode, divider;
    wire pwm, halted;
    soc_top #(.ROM_FILE("sim/synthesizer.hex"), .ROM_BIN(0), .TIMER_PRESCALE(500)) dut (
        .clk(clk), .rst(rst), .gpio_in(16'b0), .keys(keys),
        .gpio_out(mode), .pwm_out(pwm), .pwm_div(divider), .halted(halted)
    );
    always #10 clk = ~clk;

    reg [2*SAMPLES-1:0] samples;
    reg [8*100-1:0] line, token, arg, surplus;
    reg [31:0] mask;
    integer n, parsed, i;
    initial begin
        if ($test$plusargs("wave")) begin
            $dumpfile("sim/synthesizer.vcd");
            $dumpvars(0, keys, mode, divider, pwm, dut.timer_count, dut.freq_we,
                      dut.dmem_addr, dut.dmem_rdata, dut.dmem_wdata, dut.dmem_we);
        end
        repeat (3) @(negedge clk);
        rst = 0;
        $display("SYNTH 1 %0d", SAMPLES);
        $fflush();
        forever begin
            n = $fgets(line, STDIN);
            if (n == 0) $finish;
            parsed = $sscanf(line, "%s %s %s", token, arg, surplus);
            if (parsed == 1 && token == "QUIT") $finish;
            if (parsed != 2 || token != "STEP" || $sscanf(arg, "%h", mask) != 1 ||
                (^mask === 1'bx) || mask > 32'hFFFF) begin
                $display("ERROR invalid bridge command");
                $finish_and_return(1);
            end
            keys = mask[15:0];
            for (i = 0; i < SAMPLES; i = i + 1) begin
                repeat (2) @(negedge clk);
                samples[2*(SAMPLES-1-i) +: 2] = divider == 0 ? 2'd0 : (pwm ? 2'd2 : 2'd1);
            end
            if (halted !== 1'b0) begin
                $display("ERROR processor halted");
                $finish_and_return(1);
            end
            $display("FRAME %04h %04h %h", mode, divider, samples);
            $fflush();
        end
    end
endmodule
