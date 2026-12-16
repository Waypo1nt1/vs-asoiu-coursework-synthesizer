`timescale 1ns / 1ps
module tb_synthesizer;
    localparam LIVE = 0, RECORDING = 1, PLAYING = 2, FULL = 3;
    localparam REC_KEY = 16'h0100, PLAY_KEY = 16'h0200;
    localparam BASE = 256, LIMIT = 768;
    reg clk = 0, rst = 1;
    reg [15:0] keys = 0;
    wire [15:0] status, pwm_div;
    wire pwm, halted;
    integer errors = 0, writes = 0, checks = 0, clocks = 0;

    always #5 clk = ~clk;
    soc_top #(.ROM_FILE("sim/synthesizer.hex"), .ROM_BIN(0), .TIMER_PRESCALE(1000)) dut (
        .clk(clk), .rst(rst), .gpio_in(16'b0), .keys(keys),
        .gpio_out(status), .pwm_out(pwm), .pwm_div(pwm_div), .halted(halted)
    );
    always @(posedge clk) begin
        clocks = clocks + 1;
        if (!rst) begin
            if (dut.freq_we) writes = writes + 1;
            if (dut.we_pwm || halted ||
                (dut.we_ram && (dut.dmem_addr < BASE || dut.dmem_addr >= LIMIT))) begin
                $display("FAIL: unexpected peripheral, RAM or HALT activity");
                errors = errors + 1;
            end
        end
    end

    task check;
        input [31:0] observed, expected;
        input [8*70-1:0] label;
        begin
            checks = checks + 1;
            if (observed !== expected) begin
                $display("FAIL %0s: expected %0d, got %0d", label, expected, observed);
                errors = errors + 1;
            end
        end
    endtask

    task hold;
        input [15:0] mask;
        input integer n;
        begin
            @(negedge clk) keys = mask;
            repeat (n) @(posedge clk);
            #1;
        end
    endtask

    task reset_cpu;
        begin
            @(negedge clk);
            keys = 0;
            rst = 1;
            repeat (3) @(posedge clk);
            #1;
            check(pwm_div, 0, "reset silences output");
            check(status, LIVE, "reset enters live mode");
            @(negedge clk) rst = 0;
        end
    endtask

    // Speed up the scenarios that need distant timestamps. The main recording
    // and playback test runs the timer and PWM on unmodified clocks.
    task set_timer;
        input [15:0] value;
        begin
            @(negedge clk);
            dut.u_timer.count = value;
            dut.u_timer.pre = 0;
        end
    endtask

    task wait_divisor;
        input [15:0] value;
        input integer budget;
        integer deadline;
        begin
            deadline = clocks + budget;
            while (pwm_div !== value && clocks < deadline) begin
                @(posedge clk);
                #1;
            end
            check(pwm_div, value, "divisor reached before timeout");
        end
    endtask

    reg [15:0] divisors [0:7];
    integer i, previous_writes, tick, transition;
    integer first, rest, last;

    initial begin
        divisors[0] = 96; divisors[1] = 85; divisors[2] = 76; divisors[3] = 72;
        divisors[4] = 64; divisors[5] = 57; divisors[6] = 51; divisors[7] = 48;
        reset_cpu;
        hold(PLAY_KEY, 300);
        check(status, LIVE, "empty playback leaves instrument live");
        check(pwm_div, 0, "empty playback is silent");
        for (i = 0; i < 8; i = i + 1) begin
            previous_writes = writes;
            hold(16'h0001 << i, 700);
            check(pwm_div, divisors[i], "note mapping");
            check(writes - previous_writes, 1, "holding a note triggers FREQ_GEN once");
            @(posedge pwm);
            #1;
            tick = clocks;
            @(negedge pwm);
            #1;
            check(clocks - tick, divisors[i], "PWM half-period");
        end
        hold(16'h0081, 500);
        check(pwm_div, divisors[0], "lower key wins when multiple keys are held");
        hold(16'h0080, 500);
        check(pwm_div, divisors[7], "releasing lower key plays remaining key");
        hold(0, 500);
        check(pwm_div, 0, "releasing all keys silences divider");
        check(pwm, 0, "PWM output held low during silence");
        hold(16'h8000, 200);
        check(pwm_div, 0, "unused keyboard bits ignored");

        reset_cpu;
        hold(REC_KEY | 1, 4000);
        check(status, RECORDING, "held record key does not toggle again");
        hold(0, 3000);
        hold(16'h0020, 5000);
        hold(REC_KEY | 16'h0020, 500);
        check(status, LIVE, "record stops on next rising edge");
        first = dut.u_mem.u_ram.mem[BASE + 1];
        rest  = dut.u_mem.u_ram.mem[BASE + 3];
        last  = dut.u_mem.u_ram.mem[BASE + 5];
        check(dut.u_mem.u_ram.mem[BASE], divisors[0], "recorded first note");
        check(dut.u_mem.u_ram.mem[BASE + 2], 0, "recorded rest");
        check(dut.u_mem.u_ram.mem[BASE + 4], divisors[5], "recorded final note");
        check(first, 4, "first note duration");
        check(rest, 3, "rest duration");
        check(last, 5, "final note duration");
        hold(0, 500);
        hold(PLAY_KEY, 250);
        check(status, PLAYING, "playback begins after input edge");
        check(pwm_div, divisors[0], "playback starts on recorded note");
        hold(PLAY_KEY | 16'h0080, 1000);
        check(pwm_div, divisors[0], "live notes ignored during playback");
        wait_divisor(0, 4500);
        transition = dut.timer_count;
        wait_divisor(divisors[5], 4000);
        check((dut.timer_count - transition) & 16'hFFFF, rest, "playback rest length");
        transition = dut.timer_count;
        wait_divisor(divisors[7], 6000);
        check((dut.timer_count - transition) & 16'hFFFF, last, "last playback note length");
        check(status, LIVE, "playback ends and held live note resumes");
        hold(0, 300);
        hold(PLAY_KEY, 300);
        hold(0, 300);
        hold(PLAY_KEY, 300);
        check(status, LIVE, "second play edge cancels playback");
        check(pwm_div, 0, "cancel silences output");

        reset_cpu;
        set_timer(16'hFFFE);
        hold(REC_KEY | 1, 3000);
        hold(0, 3000);
        hold(REC_KEY, 300);
        check(dut.u_mem.u_ram.mem[BASE + 1], 3, "record duration across timer rollover");
        check(dut.u_mem.u_ram.mem[BASE + 3], 3, "rest after rollover");
        hold(0, 250);
        set_timer(16'hFFFE);
        hold(PLAY_KEY, 200);
        check(pwm_div, divisors[0], "playback starts before rollover");
        wait_divisor(0, 3500);
        check(dut.timer_count, 1, "playback advances across rollover");
        hold(0, 3500);
        check(status, LIVE, "playback finishes after rollover");

        reset_cpu;
        hold(REC_KEY | 1, 250);
        set_timer(16'h2000);
        hold(1, 250);
        check(dut.u_mem.u_ram.mem[BASE + 1], 16'h2000, "long note splits at segment limit");
        set_timer(16'h2002);
        hold(REC_KEY, 250);
        check(dut.u_mem.u_ram.mem[BASE + 2], divisors[0], "split preserves divisor");
        check(dut.u_mem.u_ram.mem[BASE + 3], 2, "split preserves remainder");

        reset_cpu;
        hold(REC_KEY | 1, 250);
        for (i = 1; i <= 256; i = i + 1) begin
            set_timer(i[15:0]);
            hold(i[0] ? 16'h0002 : 16'h0001, 600);
            check(dut.u_mem.u_ram.mem[BASE + 2*(i-1)], i[0] ? divisors[0] : divisors[1],
                  "buffer note stored in order");
            check(dut.u_mem.u_ram.mem[BASE + 2*(i-1) + 1], 1, "buffer event length");
        end
        check(status, FULL, "buffer full stops recording");
        hold(0, 1000);
        check(status, FULL, "full buffer retains status while playing live");
        check(pwm_div, 0, "full buffer still permits live key release");
        hold(PLAY_KEY, 1);
        wait_divisor(divisors[0], 500);
        check(status, PLAYING, "full melody is playable");
        for (i = 1; i < 256; i = i + 1)
            wait_divisor(i[0] ? divisors[1] : divisors[0], 1300);
        wait_divisor(0, 1300);
        check(status, LIVE, "full playback finishes after 256 events");
        hold(0, 300);
        hold(REC_KEY | 16'h0080, 4000);
        hold(0, 3000);
        hold(PLAY_KEY, 250);
        check(status, PLAYING, "play while recording closes and plays new melody");
        check(pwm_div, divisors[7], "new recording replaces old melody");
        hold(0, 8000);
        check(status, LIVE, "replacement finishes without stale events");
        check(pwm_div, 0, "playback ends in silence without held keys");

        $display("Checks: %0d, FREQ_GEN strobes: %0d, errors: %0d", checks, writes, errors);
        if (errors == 0) $display("RESULT: PASS");
        else begin
            $display("RESULT: FAIL");
            $finish_and_return(1);
        end
        $finish;
    end

    initial begin
        #6000000;
        $display("RESULT: FAIL (synthesizer test timed out)");
        $finish_and_return(1);
    end
endmodule
