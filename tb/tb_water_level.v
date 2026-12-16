`timescale 1ns / 1ps

module tb_water_level;
    localparam POLL_BUDGET = 80;
    localparam STDIN = 32'h80000000;

    reg clk = 1'b0;
    reg rst = 1'b1;
    reg [15:0] gpio_in = 16'b0;
    wire [15:0] gpio_out, pwm_div;
    wire pwm_out, halted;
    wire pump = gpio_out[0];
    wire inlet = gpio_out[1];
    wire drain = gpio_out[2];
    wire fault = gpio_out[3];

    soc_top #(.ROM_FILE("sim/water_level.hex"), .ROM_BIN(0)) dut (
        .clk(clk), .rst(rst), .gpio_in(gpio_in), .keys(16'b0),
        .gpio_out(gpio_out), .pwm_out(pwm_out), .pwm_div(pwm_div), .halted(halted)
    );

    always #5 clk = ~clk;

    function [15:0] expected_output;
        input [2:0] sensors;
        begin
            case (sensors)
                3'b000, 3'b001: expected_output = 16'h0003;
                3'b011:         expected_output = 16'h0000;
                3'b111:         expected_output = 16'h0004;
                default:        expected_output = 16'h0008;
            endcase
        end
    endfunction

    integer errors = 0;
    integer scenarios = 0;
    integer writes_checked = 0;

    // Check side effects, including GPIO writes while switching between sensor states.
    always @(posedge clk) begin
        if (!rst) begin
            if (halted !== 1'b0 || pwm_div !== 16'b0 ||
                dut.freq_we !== 1'b0 || dut.we_ram !== 1'b0 || dut.we_pwm !== 1'b0 ||
                (dut.dmem_re && dut.dmem_addr !== 16'hFF01) ||
                (dut.dmem_we && dut.dmem_addr !== 16'hFF00)) begin
                $display("FAIL: unexpected CPU, RAM or peripheral activity");
                errors = errors + 1;
            end
            if (dut.we_gpio) begin
                case (dut.dmem_wdata)
                    16'h0000, 16'h0003, 16'h0004, 16'h0008: ;
                    default: begin
                        $display("FAIL: unsafe output mask %h", dut.dmem_wdata);
                        errors = errors + 1;
                    end
                endcase
            end
        end
    end

    task reset_controller;
        begin
            @(negedge clk) rst = 1'b1;
            repeat (2) @(posedge clk);
            #1;
            if (gpio_out !== 16'b0) begin
                $display("FAIL: outputs must clear on reset, got %h", gpio_out);
                errors = errors + 1;
            end
            @(negedge clk) rst = 1'b0;
        end
    endtask

    task show_outputs;
        begin
            $display("Sensors HNL=%03b | pump=%b inlet=%b drain=%b fault=%b",
                     gpio_in[2:0], pump, inlet, drain, fault);
        end
    endtask

    task check_input;
        input [15:0] sensors;
        integer cycle;
        integer writes;
        reg sampled;
        reg [15:0] expected;
        reg [2:0] previous;
        begin
            expected = expected_output(sensors[2:0]);
            @(negedge clk);
            previous = gpio_in[2:0];
            gpio_in = sensors;
            sampled = 1'b0;
            writes = 0;
            scenarios = scenarios + 1;
            for (cycle = 0; cycle < POLL_BUDGET; cycle = cycle + 1) begin
                @(posedge clk);
                // The input synchronizer needs two clock edges.
                if (cycle >= 2 && dut.dmem_re && dut.dmem_addr == 16'hFF01) begin
                    sampled = 1'b1;
                    if (dut.dmem_rdata !== sensors) begin
                        $display("FAIL: GPIO read %h, expected %h", dut.dmem_rdata, sensors);
                        errors = errors + 1;
                    end
                end
                if (sampled && dut.we_gpio) begin
                    #1;
                    writes = writes + 1;
                    writes_checked = writes_checked + 1;
                    if (gpio_out !== expected) begin
                        $display("FAIL: transition %03b -> %03b, GPIO_OUT %h, expected %h",
                                 previous, sensors[2:0], gpio_out, expected);
                        errors = errors + 1;
                    end
                end
            end
            if (writes == 0) begin
                $display("FAIL: no response to %h within %0d clocks", sensors, POLL_BUDGET);
                errors = errors + 1;
            end
        end
    endtask

    integer source, target, bit_index;
    integer received, parsed;
    reg [8*80-1:0] line, command, suffix;
    reg [2:0] selection;
    reg valid_command;
    reg finished;

    initial begin
        if (!$test$plusargs("no_vcd")) begin
            $dumpfile("sim/water_level.vcd");
            $dumpvars(1, tb_water_level);
            $dumpvars(0, dut.dmem_re, dut.dmem_we, dut.dmem_addr, dut.dmem_rdata, dut.dmem_wdata);
        end
        reset_controller;
        if ($test$plusargs("interactive")) begin
            $display("Water level controller | HNL = High, Normal, Low");
            $display("0=below low, 1=low, 3=normal, 7=high. 2/4/5/6=invalid sensors.");
            $display("Enter 0..7, r to reset, or q to quit.");
            check_input(16'b0);
            show_outputs;
            finished = 1'b0;
            while (!finished && errors == 0) begin
                $write("Sensors> ");
                $fflush();
                received = $fgets(line, STDIN);
                if (received == 0) finished = 1'b1;
                else begin
                    parsed = $sscanf(line, "%s %s", command, suffix);
                    valid_command = (parsed == 1);
                    if (valid_command) begin
                        case (command)
                            "0": selection = 3'd0;
                            "1": selection = 3'd1;
                            "2": selection = 3'd2;
                            "3": selection = 3'd3;
                            "4": selection = 3'd4;
                            "5": selection = 3'd5;
                            "6": selection = 3'd6;
                            "7": selection = 3'd7;
                            "r": begin
                                reset_controller;
                                $display("Reset completed: all outputs off.");
                            end
                            "q": finished = 1'b1;
                            default: valid_command = 1'b0;
                        endcase
                    end
                    if (!valid_command) $display("Use one command: 0..7, r, or q.");
                    else if (!finished && command != "r") begin
                        check_input({13'b0, selection});
                        show_outputs;
                    end
                end
            end
        end else begin
            for (target = 0; target < 8; target = target + 1) begin
                check_input(target[15:0]);
                show_outputs;
            end
            for (source = 0; source < 8; source = source + 1) begin
                for (target = 0; target < 8; target = target + 1) begin
                    check_input(source[15:0]);
                    check_input(16'hFFF8 | target[15:0]);
                end
            end
            for (bit_index = 3; bit_index < 16; bit_index = bit_index + 1)
                check_input((16'h0001 << bit_index) | 16'h0001);
            check_input(16'h0007);
            reset_controller;
            check_input(16'h0007);
            check_input(16'h0003);
        end
        $display("Checks: %0d input scenarios, %0d GPIO writes, errors: %0d",
                 scenarios, writes_checked, errors);
        if (errors == 0) $display("RESULT: PASS");
        else begin
            $display("RESULT: FAIL (%0d errors)", errors);
            $finish_and_return(1);
        end
        $finish;
    end
endmodule
