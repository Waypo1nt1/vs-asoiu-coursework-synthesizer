; RAM[0] = element count, RAM[1..N] = signed elements.
    LOAD R7, [R0]
    LDI R1, 1
    LDI R2, 1
    ADD R2, R7
    MOV R8, R2
    ADDI R8, -1

outer:
    CMP R1, R8
    BGE done
    MOV R4, R1
    LOAD R5, [R1]
    MOV R3, R1
    ADDI R3, 1

inner:
    CMP R3, R2
    BGE inner_end
    LOAD R6, [R3]
    CMP R6, R5
    BGE skip
    MOV R5, R6
    MOV R4, R3
skip:
    ADDI R3, 1
    BRA inner

inner_end:
    LOAD R6, [R1]
    STORE R5, [R1]
    STORE R6, [R4]
    ADDI R1, 1
    BRA outer
done:
    HALT
