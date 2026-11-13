`timescale 1ns / 1ps
// ============================================================================
// cpu_core.v - Процессорное ядро (тракт данных + управляющий автомат)
// ----------------------------------------------------------------------------
// Гарвардская архитектура: отдельные шины команд (imem) и данных (dmem).
// Формат команды (16 бит), поля:
//   [15:12] opcode   [11:8] rd/cond/sys   [7:4] rs   [3:0] funct/off4
//   [7:0]  imm8      [11:0] addr12
// ============================================================================
module cpu_core #(
    parameter W    = 16,   // разрядность данных
    parameter PC_W = 12    // разрядность PC (до 4096 команд)
)(
    input  wire            clk,
    input  wire            rst,
    // Шина команд
    output wire [PC_W-1:0] imem_addr,
    input  wire [15:0]     imem_data,
    // Шина данных (RAM + MMIO)
    output wire [W-1:0]    dmem_addr,
    output wire [W-1:0]    dmem_wdata,
    output wire            dmem_we,
    output wire            dmem_re,
    input  wire [W-1:0]    dmem_rdata,
    // Порт кастомной инструкции FREQ_GEN (прямо в ШИМ-таймер)
    output wire            freq_we,
    output wire [W-1:0]    freq_data,
    output wire [3:0]      freq_mode,
    // Состояние
    output wire            halted
);
    // ---- Регистры тракта данных ------------------------------------------
    reg  [15:0]  ir;        // регистр команд
    reg  [W-1:0] a_reg;     // операнд A (= RF[rd])
    reg  [W-1:0] b_reg;     // операнд B (= RF[rs])
    reg          fz, fc, fs, fo;  // регистр флагов

    // ---- Поля команды ----------------------------------------------------
    wire [3:0] opcode = ir[15:12];
    wire [3:0] f_rd   = ir[11:8];
    wire [3:0] f_rs   = ir[7:4];
    wire [3:0] f_lo   = ir[3:0];
    wire [7:0] imm8   = ir[7:0];
    wire [11:0] addr12 = ir[11:0];

    // ---- Управляющие сигналы ---------------------------------------------
    wire       ir_we, pc_inc, ab_we, rf_we, wa_link, flags_we, mem_we, mem_re, pc_load;
    wire [1:0] wb_sel, pc_src, state;
    wire [3:0] alu_op;
    wire [2:0] alu_b_sel;

    // ---- PC --------------------------------------------------------------
    wire [PC_W-1:0] pc;
    reg  [PC_W-1:0] pc_next;

    program_counter #(.PC_W(PC_W)) u_pc (
        .clk(clk), .rst(rst), .inc(pc_inc), .load(pc_load),
        .next(pc_next), .pc(pc)
    );
    assign imem_addr = pc;

    // ---- Регистровый файл ------------------------------------------------
    wire [W-1:0] rf_rdata1, rf_rdata2;
    reg  [W-1:0] wb_data;

    register_file #(.W(W), .AW(4)) u_rf (
        .clk(clk), .rst(rst), .we(rf_we),
        .raddr1(f_rd), .raddr2(f_rs),
        .waddr(wa_link ? 4'd15 : f_rd),
        .wdata(wb_data),
        .rdata1(rf_rdata1), .rdata2(rf_rdata2)
    );

    // ---- АЛУ -------------------------------------------------------------
    reg  [W-1:0] alu_b;
    wire [W-1:0] alu_y;
    wire         az, ac, as, ao;

    always @(*) begin
        case (alu_b_sel)
            3'd0:    alu_b = b_reg;                               // регистр rs
            3'd1:    alu_b = {{(W-8){1'b0}}, imm8};               // LDI: zext
            3'd2:    alu_b = {{(W-8){imm8[7]}}, imm8};            // ADDI: sext
            3'd3:    alu_b = {imm8, a_reg[7:0]};                  // LUI
            3'd4:    alu_b = {{(W-1){1'b0}}, 1'b1};               // LOOP: 1
            default: alu_b = b_reg;
        endcase
    end

    alu #(.W(W)) u_alu (
        .a(a_reg), .b(alu_b), .op(alu_op),
        .y(alu_y), .flag_z(az), .flag_c(ac), .flag_s(as), .flag_o(ao)
    );

    // ---- Управляющий автомат ---------------------------------------------
    control_unit u_cu (
        .clk(clk), .rst(rst),
        .opcode(opcode), .sub(f_rd), .funct(f_lo),
        .flag_z(fz), .flag_c(fc), .flag_s(fs), .flag_o(fo), .loop_nz(a_reg != {{(W-1){1'b0}}, 1'b1}),
        .ir_we(ir_we), .pc_inc(pc_inc), .ab_we(ab_we),
        .rf_we(rf_we), .wa_link(wa_link), .wb_sel(wb_sel),
        .alu_op(alu_op), .alu_b_sel(alu_b_sel), .flags_we(flags_we),
        .mem_we(mem_we), .mem_re(mem_re),
        .pc_load(pc_load), .pc_src(pc_src), .freq_we(freq_we),
        .halted(halted), .state_out(state)
    );

    // ---- Адрес следующей команды -----------------------------------------
    // В EXECUTE PC уже указывает на следующую команду (PC+1 сделан в FETCH),
    // поэтому относительный переход считается от адреса следующей команды.
    always @(*) begin
        case (pc_src)
            2'd0:    pc_next = pc + {{(PC_W-8){imm8[7]}}, imm8};  // относительный
            2'd1:    pc_next = addr12[PC_W-1:0];                  // абсолютный
            2'd2:    pc_next = b_reg[PC_W-1:0];                   // по регистру (JR)
            default: pc_next = pc;
        endcase
    end

    // ---- Шина данных: базовая адресация со смещением [rs + off4] ----------
    assign dmem_addr  = b_reg + {{(W-4){1'b0}}, f_lo};
    assign dmem_wdata = a_reg;          // STORE: данные из rd
    assign dmem_we    = mem_we;
    assign dmem_re    = mem_re;

    // ---- Мультиплексор обратной записи -----------------------------------
    always @(*) begin
        case (wb_sel)
            2'd0:    wb_data = alu_y;
            2'd1:    wb_data = dmem_rdata;
            2'd2:    wb_data = {{(W-PC_W){1'b0}}, pc};  // адрес возврата для CALL
            default: wb_data = alu_y;
        endcase
    end

    // ---- FREQ_GEN: значение из rs идёт прямо в ШИМ-таймер ------------------
    assign freq_data = b_reg;
    assign freq_mode = f_lo;

    // ---- Синхронные регистры ядра ----------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            ir    <= 16'h0000;
            a_reg <= {W{1'b0}};
            b_reg <= {W{1'b0}};
            fz <= 1'b0; fc <= 1'b0; fs <= 1'b0; fo <= 1'b0;
        end else begin
            if (ir_we) ir <= imem_data;
            if (ab_we) begin
                a_reg <= rf_rdata1;
                b_reg <= rf_rdata2;
            end
            if (flags_we) begin
                fz <= az; fc <= ac; fs <= as; fo <= ao;
            end
        end
    end

endmodule
