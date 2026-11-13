# SoC «Цифровой синтезатор» на собственном 16-битном процессоре

Курсовая работа по дисциплине «Вычислительные средства АСОИУ», МГТУ им. Н.Э. Баумана, ИУ5-51Б, вариант 12.

| Оценка | Задание | Статус |
|---|---|---|
| «3» | Сортировка выбором (машинный код) | ✅ работает в симуляции |
| «4» | Ассемблер + Water Level Controller | ⏳ в работе |
| «5» | Digital Synthesizer + кастомная инструкция `FREQ_GEN` | ⏳ в работе (аппаратная часть ШИМ и `FREQ_GEN` заложена) |

## Архитектура (кратко)
- 16-битный процессор, Гарвардская архитектура, многотактное ядро (FETCH → DECODE → EXECUTE, CPI = 3).
- 16 регистров R0–R15 (R0 = 0 аппаратно, R15 — адрес возврата для CALL), флаги Z, C, S, O.
- ROM команд: 4096 × 16 бит; RAM данных: 1024 × 16 бит; периферия по адресам `0xFF00–0xFF04` (MMIO).
- Периферия: GPIO (вход/выход), 16-битный таймер, ШИМ-генератор тона, клавиатура.

## Система команд
Форматы (16 бит): `[15:12] opcode | [11:8] rd/cond | [7:4] rs | [3:0] funct/off4`, `imm8 = [7:0]`, `addr12 = [11:0]`.

| Opcode | Мнемоника | Формат | Действие |
|---|---|---|---|
| 0 | `NOP` / `HALT` / `JR rs` | `0 f rs 0` | f=0 нет операции, f=1 останов, f=2 PC = rs |
| 1 | `ADD SUB AND OR XOR NOT SLL SRL SRA MOV CMP rd, rs` | `1 rd rs funct` | rd = rd op rs (funct 0–A), флаги (кроме MOV) |
| 2 | `LDI rd, imm8` | `2 rd imm8` | rd = imm8 (zero-extend) |
| 3 | `LUI rd, imm8` | `3 rd imm8` | rd[15:8] = imm8 |
| 4 | `ADDI rd, imm8` | `4 rd imm8` | rd = rd + sext(imm8), флаги |
| 5 | `LOAD rd, [rs+off4]` | `5 rd rs off4` | rd = MEM[rs + off4] |
| 6 | `STORE rd, [rs+off4]` | `6 rd rs off4` | MEM[rs + off4] = rd |
| 7 | `Bcc label` | `7 cond off8` | если cond: PC = PC + 1 + sext(off8) |
| 8 | `JMP addr12` | `8 addr12` | PC = addr12 |
| 9 | `CALL addr12` | `9 addr12` | R15 = PC + 1, PC = addr12 |
| A | `LOOP rd, label` | `A rd off8` | rd = rd − 1; если rd ≠ 0 — переход |
| B | `FREQ_GEN rs` | `B 0 rs mode` | делитель ШИМ = rs (аппаратное ускорение) |

funct АЛУ: 0 ADD, 1 SUB, 2 AND, 3 OR, 4 XOR, 5 NOT, 6 SLL, 7 SRL, 8 SRA, 9 MOV, A CMP.
cond: 0 AL, 1 EQ, 2 NE, 3 LO, 4 HS, 5 MI, 6 PL, 7 VS, 8 VC, 9 LT, A GE, B GT, C LE.

## Структура
```
rtl/        Verilog-модули (alu, register_file, control_unit, program_counter, cpu_core,
            instruction_rom, data_ram, memory_top, mmio_decoder, gpio, timer, pwm_tone, soc_top)
tb/         тестбенчи
programs/   программы (машинный код, данные)
scripts/    скрипты запуска симуляции
```

## Запуск (Windows, Icarus Verilog + GTKWave)
```powershell
.\scripts\run_tests.ps1         # все тесты проекта
.\scripts\run_sort.ps1          # симуляция сортировки, вывод PASS/FAIL
.\scripts\run_sort.ps1 -Wave    # + временные диаграммы в GTKWave
```

## Тестирование
Все тестбенчи самопроверяющиеся (выводят `RESULT: PASS/FAIL`), компиляция с `-Wall` без предупреждений.

| Тестбенч | Что проверяется | Проверок |
|---|---|---|
| `tb_alu` | 16 кодов операции × (все пары граничных значений + 4000 случайных + все сдвиги) против эталонной модели `alu_ref.vh` | 66 816 |
| `tb_register_file` | сброс (синхронный), запись/чтение всех регистров двумя портами, R0 = 0, we = 0, чтение во время записи | ~560 |
| `tb_peripherals` | период ШИМ для DIV = 1…1000, тишина при DIV = 0, таймер с предделителем, синхронизатор GPIO, дешифратор адреса | ~50 |
| `tb_isa` | каждая команда ISA на собранной SoC: LDI/LUI/ADDI, все 11 операций АЛУ и флаги, 16 условий ветвления, JMP/CALL/JR/LOOP, LOAD/STORE, MMIO, FREQ_GEN (с измерением частоты), резервные коды, HALT, CPI = 3 | 5 226 |
| `tb_selection_sort` | сортировка выбором в машинных кодах (оценка «3») | PASS, 1383 такта |

Чувствительность тестов проверена внесением ошибок (мутационное тестирование): неверное условие GE, сломанный флаг O,
ошибка адреса возврата CALL, отсутствие защиты RAM от записи по адресам MMIO, запись в R0 — все обнаруживаются.
