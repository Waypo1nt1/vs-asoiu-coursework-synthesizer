from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from tools.assembler import AssemblyError, assemble


ROOT = Path(__file__).resolve().parents[1]
SORT = ROOT / "programs" / "grade3_selection_sort"


class AssemblerTests(unittest.TestCase):
    def test_instruction_words(self):
        examples = {
            "NOP": 0x0000, "HALT": 0x0100, "JR R15": 0x02F0,
            "ADD R2, R3": 0x1230, "SUB R2, R3": 0x1231,
            "AND R2, R3": 0x1232, "OR R2, R3": 0x1233,
            "XOR R2, R3": 0x1234, "NOT R2, R3": 0x1235,
            "SLL R2, R3": 0x1236, "SRL R2, R3": 0x1237,
            "SRA R2, R3": 0x1238, "MOV R2, R3": 0x1239, "CMP R2, R3": 0x123A,
            "LDI R15, 255": 0x2FFF, "LUI R0, 0xAB": 0x30AB,
            "ADDI R4, -128": 0x4480, "ADDI R4, 127": 0x447F,
            "LOAD R4, [R9]": 0x5490, "STORE R4, [R9 + 15]": 0x649F,
            "BRA 3": 0x7002, "BEQ 3": 0x7102, "BNE 3": 0x7202,
            "BLO 3": 0x7302, "BHS 3": 0x7402, "BMI 3": 0x7502, "BPL 3": 0x7602,
            "BVS 3": 0x7702, "BVC 3": 0x7802, "BLT 3": 0x7902, "BGE 3": 0x7A02,
            "BGT 3": 0x7B02, "BLE 3": 0x7C02,
            "JMP 0xFFF": 0x8FFF, "CALL 0x123": 0x9123,
            "LOOP R11, 0": 0xABFF, "FREQ_GEN R12": 0xB0C0,
        }
        for source, expected in examples.items():
            with self.subTest(source=source):
                self.assertEqual(assemble(source), [expected])

    def test_symbols_and_arithmetic(self):
        source = """
            .equ result, (Value + 0B0011)*2 - 4/2 + 5%3
            start: ldi r1, RESULT // trailing comment
            ldi r2, finish - start
            bra finish
            .equ Value, 0x10
            NOP
        finish: alias: LOOP r1, START ; backward branch
            JMP alias
        """
        self.assertEqual(assemble(source), [0x2126, 0x2204, 0x7001, 0, 0xA1FB, 0x8004])

    def test_program_and_branch_bounds(self):
        self.assertEqual(assemble("BRA 128"), [0x707F])
        self.assertEqual(assemble("NOP\n" * 127 + "BRA 0")[-1], 0x7080)
        self.assertEqual(assemble("BRA 4095"), [0x70FE])
        self.assertEqual(assemble("NOP\n" * 4095 + "BRA 0")[-1], 0x7000)
        self.assertEqual(len(assemble("NOP\n" * 4096)), 4096)

    def test_rejected_sources(self):
        examples = (
            ("WUT", "unknown instruction"), ("LDI R16, 1", "invalid register"),
            ("LDI R1, -1", "outside"), ("LUI R1, 256", "outside"),
            ("ADDI R1, 128", "outside"), ("ADDI R1, -129", "outside"),
            ("LOAD R3, R2", "expected"), ("LOAD R3, [R2 + -1]", "outside"),
            ("STORE R1, [R2 + 16]", "outside"), ("LOAD R1, [R16]", "invalid register"),
            ("BRA 129", "outside"), ("NOP\n" * 128 + "BRA 0", "outside"),
            ("JMP 4096", "outside"), ("CALL -1", "outside"),
            ("HALT R0", "expects 0"), ("MOV R0", "expects 2"), ("MOV R1,", "missing operand"),
            ("NOP\n" * 4097, "exceeds"), ("JMP nowhere", "undefined symbol"),
            ("a: NOP\nA: HALT", "duplicate symbol"),
            (".equ X, 1\nx: HALT", "duplicate symbol"),
            (".equ X, Y\n.equ Y, X\nHALT", "cyclic constant"),
            (".equ X, 1/0\nHALT", "division by zero"),
            ("LDI R1, 2 ** 3", "unsupported expression"),
            ("LDI R1, int(1)", "unsupported expression"), ("LDI R1, А", "non-ASCII"),
            ("LDI R1, (4", "invalid expression"), ("; only a comment", "no instructions"),
        )
        for source, message in examples:
            with self.subTest(source=source[-60:]):
                with self.assertRaisesRegex(AssemblyError, message):
                    assemble(source)

    def test_hand_encoded_sort_matches_word_for_word(self):
        lines = (SORT / "selection_sort.bin").read_text(encoding="utf-8").splitlines()
        binary_words = [line.split("//", 1)[0].strip() for line in lines]
        expected = [int(word, 2) for word in binary_words if word]
        self.assertEqual(len(expected), 27)
        self.assertEqual(assemble((SORT / "selection_sort.asm").read_text(encoding="utf-8")), expected)

    def test_cli_writes_both_rom_formats_and_reports_errors(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder) / "rom"
            source = Path(folder) / "demo.asm"
            source.write_text("LDI R1, 0b1010\nHALT\n", encoding="utf-8-sig")
            for fmt, expected in (
                ("hex", ["210A", "0100", "0000"]),
                ("bin", ["0010000100001010", "0000000100000000", "0000000000000000"]),
            ):
                cmd = [sys.executable, str(ROOT / "tools/assembler.py"),
                       str(source), "-o", str(output), "--format", fmt]
                result = subprocess.run(cmd, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                words = output.read_text(encoding="ascii").splitlines()
                self.assertEqual(len(words), 4096)
                self.assertEqual(words[:2], expected[:2])
                self.assertTrue(all(word == expected[2] for word in words[2:]))
            source.write_text("NOP\nADDI R0, 128\n", encoding="utf-8")
            before = output.read_bytes()
            result = subprocess.run(cmd, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("line 2", result.stderr)
            self.assertEqual(output.read_bytes(), before)


if __name__ == "__main__":
    unittest.main()
