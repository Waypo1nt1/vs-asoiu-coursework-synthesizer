`timescale 1ns / 1ps
// ============================================================================
// control_unit.v - Управляющий автомат (жёсткая логика, конечный автомат)
// ----------------------------------------------------------------------------
// Машинный цикл из трёх состояний (CPI = 3):
//   FETCH   : IR <= ROM[PC], PC <= PC + 1
//   DECODE  : A <= RF[rd], B <= RF[rs] (защёлкивание операндов)
//   EXECUTE : АЛУ / память / переход / запись результата
//   HALT    : останов (после команды HALT), процессор стоит на месте
// Выходы в состоянии EXECUTE зависят и от состояния, и от кода операции
// (а для переходов - ещё и от флагов), т.е. это автомат Мили.
// ============================================================================
module control_unit (
    input  wire       clk,
    input  wire       rst,
    // Поля текущей команды (из IR)
    input  wire [3:0] opcode,   // ir[15:12]
    input  wire [3:0] sub,      // ir[11:8]  : rd / cond / funct SYS
    input  wire [3:0] funct,    // ir[3:0]   : funct ALU
    // Флаги (регистр флагов) и условие продолжения LOOP.
    // loop_nz считается напрямую из операнда A, а не с выхода АЛУ, чтобы не
    // создавать комбинационную петлю CU -> alu_op -> АЛУ -> CU.
    input  wire       flag_z,
    input  wire       flag_c,
    input  wire       flag_s,
    input  wire       flag_o,
    input  wire       loop_nz,   // для LOOP: (rd - 1) != 0, т.е. rd != 1
    // Управляющие сигналы для тракта данных
    output reg        ir_we,      // загрузка регистра команд
    output reg        pc_inc,     // PC <= PC + 1
    output reg        ab_we,      // загрузка регистров операндов A, B
    output reg        rf_we,      // запись в регистровый файл
    output reg        wa_link,    // адрес записи = R15 (для CALL)
    output reg  [1:0] wb_sel,     // источник записи: 0-АЛУ, 1-память, 2-PC
    output reg  [3:0] alu_op,
    output reg  [2:0] alu_b_sel,  // 0-B, 1-zext(imm8), 2-sext(imm8), 3-LUI, 4-константа 1
    output reg        flags_we,
    output reg        mem_we,
    output reg        mem_re,
    output reg        pc_load,
    output reg  [1:0] pc_src,     // 0-PC+sext(imm8), 1-addr12, 2-регистр B
    output reg        freq_we,    // кастомная FREQ_GEN: запись в ШИМ-таймер
    output wire       halted,
    output wire [1:0] state_out
);
    // ---- Состояния -------------------------------------------------------
    localparam S_FETCH   = 2'd0;
    localparam S_DECODE  = 2'd1;
    localparam S_EXECUTE = 2'd2;
    localparam S_HALT    = 2'd3;

    // ---- Коды операций (ISA) ---------------------------------------------
    localparam OP_SYS   = 4'h0;  // NOP / HALT / JR
    localparam OP_ALU   = 4'h1;
    localparam OP_LDI   = 4'h2;
    localparam OP_LUI   = 4'h3;
    localparam OP_ADDI  = 4'h4;
    localparam OP_LOAD  = 4'h5;
    localparam OP_STORE = 4'h6;
    localparam OP_BR    = 4'h7;
    localparam OP_JMP   = 4'h8;
    localparam OP_CALL  = 4'h9;
    localparam OP_LOOP  = 4'hA;
    localparam OP_FREQ  = 4'hB;  // FREQ_GEN (Hardware Acceleration)

    localparam SYS_NOP  = 4'h0;
    localparam SYS_HALT = 4'h1;
    localparam SYS_JR   = 4'h2;

    localparam F_SUB = 4'h1;
    localparam F_MOV = 4'h9;
    localparam F_CMP = 4'hA;
    localparam F_MAX = 4'hA;     // последний допустимый funct ALU

    localparam ALU_ADD = 4'h0;
    localparam ALU_MOV = 4'h9;

    localparam B_REG = 3'd0, B_ZEXT = 3'd1, B_SEXT = 3'd2, B_LUI = 3'd3, B_ONE = 3'd4;
    localparam WB_ALU = 2'd0, WB_MEM = 2'd1, WB_PC = 2'd2;
    localparam PC_REL = 2'd0, PC_ABS = 2'd1, PC_REG = 2'd2;

    reg [1:0] state, next_state;

    assign halted    = (state == S_HALT);
    assign state_out = state;

    // ---- Проверка условия перехода (поле cond = ir[11:8]) ------------------
    reg take;
    always @(*) begin
        case (sub)
            4'h0: take = 1'b1;                          // AL  (BRA)
            4'h1: take = flag_z;                        // EQ
            4'h2: take = ~flag_z;                       // NE
            4'h3: take = flag_c;                        // LO  (без знака <)
            4'h4: take = ~flag_c;                       // HS  (без знака >=)
            4'h5: take = flag_s;                        // MI
            4'h6: take = ~flag_s;                       // PL
            4'h7: take = flag_o;                        // VS
            4'h8: take = ~flag_o;                       // VC
            4'h9: take = flag_s ^ flag_o;               // LT  (со знаком <)
            4'hA: take = ~(flag_s ^ flag_o);            // GE  (со знаком >=)
            4'hB: take = ~flag_z & ~(flag_s ^ flag_o);  // GT
            4'hC: take = flag_z | (flag_s ^ flag_o);    // LE
            default: take = 1'b0;
        endcase
    end

    // ---- 1. Регистр состояния --------------------------------------------
    always @(posedge clk) begin
        if (rst) state <= S_FETCH;
        else     state <= next_state;
    end

    // ---- 2. Логика переходов ---------------------------------------------
    always @(*) begin
        case (state)
            S_FETCH:   next_state = S_DECODE;
            S_DECODE:  next_state = S_EXECUTE;
            S_EXECUTE: next_state = (opcode == OP_SYS && sub == SYS_HALT) ? S_HALT : S_FETCH;
            S_HALT:    next_state = S_HALT;
            default:   next_state = S_FETCH;
        endcase
    end

    // ---- 3. Выходная логика ----------------------------------------------
    always @(*) begin
        // Значения по умолчанию (защита от latch)
        ir_we = 1'b0; pc_inc = 1'b0; ab_we = 1'b0;
        rf_we = 1'b0; wa_link = 1'b0; wb_sel = WB_ALU;
        alu_op = ALU_ADD; alu_b_sel = B_REG; flags_we = 1'b0;
        mem_we = 1'b0; mem_re = 1'b0;
        pc_load = 1'b0; pc_src = PC_REL; freq_we = 1'b0;

        case (state)
            S_FETCH: begin
                ir_we  = 1'b1;
                pc_inc = 1'b1;
            end
            S_DECODE: begin
                ab_we = 1'b1;
            end
            S_EXECUTE: begin
                case (opcode)
                    OP_SYS: begin
                        if (sub == SYS_JR) begin
                            pc_load = 1'b1; pc_src = PC_REG;
                        end
                        // NOP и HALT ничего не делают в тракте данных
                    end
                    OP_ALU: begin
                        if (funct <= F_MAX) begin
                            alu_op   = funct;
                            rf_we    = (funct != F_CMP);
                            flags_we = (funct != F_MOV);
                        end
                    end
                    OP_LDI: begin
                        alu_op = ALU_MOV; alu_b_sel = B_ZEXT; rf_we = 1'b1;
                    end
                    OP_LUI: begin
                        alu_op = ALU_MOV; alu_b_sel = B_LUI; rf_we = 1'b1;
                    end
                    OP_ADDI: begin
                        alu_op = ALU_ADD; alu_b_sel = B_SEXT; rf_we = 1'b1; flags_we = 1'b1;
                    end
                    OP_LOAD: begin
                        mem_re = 1'b1; wb_sel = WB_MEM; rf_we = 1'b1;
                    end
                    OP_STORE: begin
                        mem_we = 1'b1;
                    end
                    OP_BR: begin
                        if (take) begin
                            pc_load = 1'b1; pc_src = PC_REL;
                        end
                    end
                    OP_JMP: begin
                        pc_load = 1'b1; pc_src = PC_ABS;
                    end
                    OP_CALL: begin
                        pc_load = 1'b1; pc_src = PC_ABS;
                        rf_we = 1'b1; wa_link = 1'b1; wb_sel = WB_PC;
                    end
                    OP_LOOP: begin
                        // rd = rd - 1; если результат != 0 - переход назад
                        alu_op = F_SUB; alu_b_sel = B_ONE; rf_we = 1'b1;
                        if (loop_nz) begin
                            pc_load = 1'b1; pc_src = PC_REL;
                        end
                    end
                    OP_FREQ: begin
                        freq_we = 1'b1;
                    end
                    default: ; // зарезервированные коды = NOP
                endcase
            end
            default: ; // S_HALT: все сигналы неактивны
        endcase
    end

endmodule
