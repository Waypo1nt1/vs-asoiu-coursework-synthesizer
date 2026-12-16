; Monophonic synthesizer. Bits 0..7 of KEYS represent C4..C5.
; Bit 8 toggles recording. Bit 9 starts or stops playback.
; GPIO_OUT: 0=live, 1=recording, 2=playing, 3=recording full.
; RAM[0x100..0x2FF]: pairs (PWM divisor, duration in timer ticks).
; A divisor of zero represents a rest. Each timer tick is 10 ms in the demo.
.equ BUFFER, 0x100
.equ LIMIT, 0x300
.equ CONTROL_PAGE, 0b11
.equ REC_PAGE, 0b01
.equ PLAY_PAGE, 0b10
.equ LIVE, 0
.equ RECORDING, 1
.equ PLAYING, 2
.equ FULL, 3
.equ SEGMENT_LIMIT, 0x2000

; R1 MMIO base, R2 control mask, R3 previous control keys, R4 keys
; R5 sounding divisor, R6 write cursor, R7 buffer limit, R8 timer reference
; R9 mode, R10..R13 scratch, R14 playback cursor, R15 return address
    LUI R1, 0xFF
    LUI R2, CONTROL_PAGE
    LUI R6, BUFFER / 256
    LUI R7, LIMIT / 256

poll:
    LOAD R4, [R1 + 4]
    MOV R10, R4
    AND R10, R2
    MOV R11, R10
    XOR R11, R3
    AND R11, R10               ; control bits newly pressed
    MOV R3, R10
    LDI R10, PLAYING
    CMP R9, R10
    BEQ service_playback

    LDI R10, 0
    LUI R10, REC_PAGE
    AND R10, R11
    BNE toggle_record
    CMP R11, R0                ; only a PLAY edge can remain
    BNE start_play
    BRA live_notes

toggle_record:
    LDI R10, RECORDING
    CMP R9, R10
    BEQ stop_record
    LDI R6, 0
    LUI R6, BUFFER / 256
    LOAD R8, [R1 + 2]
    LDI R9, RECORDING
    STORE R9, [R1]
    BRA live_notes

stop_record:
    CALL append_event
    LDI R9, LIVE
    STORE R9, [R1]
    BRA live_notes

start_play:
    LDI R10, RECORDING
    CMP R9, R10
    BNE open_playback
    CALL append_event
open_playback:
    LDI R14, 0
    LUI R14, BUFFER / 256
    CMP R14, R6
    BEQ exit_playback
    LDI R9, PLAYING
    STORE R9, [R1]
    LOAD R8, [R1 + 2]
    BRA load_event

service_playback:
    LDI R10, 0
    LUI R10, PLAY_PAGE
    AND R11, R10
    BNE exit_playback
    LOAD R10, [R1 + 2]
    SUB R10, R8                ; unsigned elapsed time, modulo 65536
    LOAD R11, [R14 + 1]
    CMP R10, R11
    BLO poll
    ADD R8, R11                ; retain the timeline across poll latency
    ADDI R14, 2
    CMP R14, R6
    BEQ exit_playback
load_event:
    LOAD R10, [R14]
    CMP R5, R10
    BEQ poll
    MOV R5, R10
    FREQ_GEN R5
    BRA poll

exit_playback:
    LDI R9, LIVE
    STORE R9, [R1]
live_notes:
    CALL lookup_note           ; R12 = divisor of lowest pressed note, or zero
    LDI R10, RECORDING
    CMP R9, R10
    BNE update_tone
    CMP R5, R12
    BNE save_segment
    LOAD R10, [R1 + 2]
    SUB R10, R8
    LDI R11, 0
    LUI R11, SEGMENT_LIMIT / 256
    CMP R10, R11
    BLO update_tone
save_segment:
    CALL append_event
    CMP R6, R7
    BNE update_tone
    LDI R9, FULL
    STORE R9, [R1]
update_tone:
    CMP R5, R12
    BEQ poll
    MOV R5, R12
    FREQ_GEN R5
    BRA poll

append_event:
    LOAD R13, [R1 + 2]
    MOV R10, R13
    SUB R10, R8
    MOV R8, R13
    BEQ return_event           ; skip zero-length notes and rests
    STORE R5, [R6]
    STORE R10, [R6 + 1]
    ADDI R6, 2
return_event:
    JR R15

lookup_note:
    LDI R10, 0xFF
    AND R10, R4
    LDI R12, 0
    BEQ return_event
    LDI R11, 1
    LDI R13, 0
find_bit:
    MOV R12, R10
    AND R12, R11
    BNE found_bit
    SRL R10, R11
    ADDI R13, 2
    BRA find_bit
found_bit:
    LDI R10, note_table % 256
    LUI R10, note_table / 256
    ADD R10, R13
    JR R10

; round(50000 Hz / (2 * note frequency))
note_table:
    LDI R12, 96                 ; C4
    JR R15
    LDI R12, 85                 ; D4
    JR R15
    LDI R12, 76                 ; E4
    JR R15
    LDI R12, 72                 ; F4
    JR R15
    LDI R12, 64                 ; G4
    JR R15
    LDI R12, 57                 ; A4
    JR R15
    LDI R12, 51                 ; B4
    JR R15
    LDI R12, 48                 ; C5
    JR R15
