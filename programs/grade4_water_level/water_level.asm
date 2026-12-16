; GPIO_IN[2:0] = HIGH, NORMAL, LOW (1 = sensor is wet).
; GPIO_OUT[3:0] = FAULT, DRAIN, INLET, PUMP (1 = active).
; Valid patterns are cumulative: 000, 001, 011, 111.
.equ GPIO_BASE, 0xFF00
.equ GPIO_IN_OFFSET, 1
.equ SENSOR_MASK, 0b111
.equ LOW_ONLY, 0b001
.equ NORMAL_LEVEL, 0b011
.equ HIGH_LEVEL, 0b111
.equ PUMP, 0b0001
.equ INLET, 0b0010
.equ DRAIN_VALVE, 0b0100
.equ FAULT, 0b1000

    LDI R1, 0
    LUI R1, GPIO_BASE / 256
    LDI R2, SENSOR_MASK
    LDI R3, LOW_ONLY
    LDI R4, NORMAL_LEVEL
    LDI R5, HIGH_LEVEL
    LDI R6, PUMP + INLET
    LDI R7, DRAIN_VALVE
    LDI R8, FAULT

poll:
    LOAD R9, [R1 + GPIO_IN_OFFSET]
    AND R9, R2
    CMP R9, R0
    BEQ fill
    CMP R9, R3
    BEQ fill
    CMP R9, R4
    BEQ normal
    CMP R9, R5
    BEQ drain
    STORE R8, [R1]
    BRA poll

fill:
    STORE R6, [R1]
    BRA poll
normal:
    STORE R0, [R1]
    BRA poll
drain:
    STORE R7, [R1]
    BRA poll
