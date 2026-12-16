"""Two-pass assembler for the 16-bit SoC."""

import argparse
import ast
from dataclasses import dataclass
import operator
from pathlib import Path
import re
import sys


ROM_WORDS = 4096
NAME = r"[A-Za-z_][A-Za-z0-9_]*"
ALU = {name: code for code, name in enumerate(
    "ADD SUB AND OR XOR NOT SLL SRL SRA MOV CMP".split()
)}
BRANCH = {name: code for code, name in enumerate(
    "BRA BEQ BNE BLO BHS BMI BPL BVS BVC BLT BGE BGT BLE".split()
)}
IMMEDIATE = {"LDI": 2, "LUI": 3, "ADDI": 4}
MEMORY = {"LOAD": 5, "STORE": 6}
ABSOLUTE = {"JMP": 8, "CALL": 9}
EXPRESSION_OPS = {
    ast.Add: operator.add,
    ast.Sub: operator.sub,
    ast.Mult: operator.mul,
    ast.Div: operator.floordiv,
    ast.Mod: operator.mod,
}


class AssemblyError(ValueError):
    """Invalid source code or a value outside an instruction field."""


@dataclass(frozen=True)
class Instruction:
    line: int
    address: int
    mnemonic: str
    operands: tuple[str, ...]


def parse(source):
    labels = {}
    constants = {}
    instructions = []
    for line, raw in enumerate(source.splitlines(), 1):
        body = re.split(r";|//", raw, maxsplit=1)[0].strip()
        try:
            while label := re.match(rf"({NAME})\s*:\s*", body):
                name = label[1].upper()
                if name in labels or name in constants:
                    raise AssemblyError(f"duplicate symbol {name}")
                labels[name] = len(instructions)
                body = body[label.end():]
            if not body:
                continue
            mnemonic, *rest = body.split(maxsplit=1)
            mnemonic = mnemonic.upper()
            operands = tuple(part.strip() for part in rest[0].split(",")) if rest else ()
            if any(not operand for operand in operands):
                raise AssemblyError("missing operand")
            if mnemonic == ".EQU":
                if len(operands) != 2 or not re.fullmatch(NAME, operands[0]):
                    raise AssemblyError("expected .equ NAME, expression")
                name = operands[0].upper()
                if name in labels or name in constants:
                    raise AssemblyError(f"duplicate symbol {name}")
                constants[name] = (line, operands[1])
            else:
                if len(instructions) >= ROM_WORDS:
                    raise AssemblyError(f"program exceeds {ROM_WORDS} ROM words")
                instructions.append(Instruction(line, len(instructions), mnemonic, operands))
        except AssemblyError as exc:
            raise AssemblyError(f"line {line}: {exc}") from exc
    return labels, constants, instructions


def evaluate(expression, resolve):
    def visit(node):
        if isinstance(node, ast.Constant) and type(node.value) is int:
            return node.value
        if isinstance(node, ast.Name):
            return resolve(node.id.upper())
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.UAdd, ast.USub)):
            value = visit(node.operand)
            return -value if isinstance(node.op, ast.USub) else value
        if isinstance(node, ast.BinOp) and type(node.op) in EXPRESSION_OPS:
            return EXPRESSION_OPS[type(node.op)](visit(node.left), visit(node.right))
        raise AssemblyError(f"unsupported expression {expression!r}")

    try:
        if not expression.isascii():
            raise AssemblyError(f"non-ASCII characters in expression {expression!r}")
        return visit(ast.parse(expression.upper(), mode="eval").body)
    except SyntaxError as exc:
        raise AssemblyError(f"invalid expression {expression!r}") from exc
    except ZeroDivisionError as exc:
        raise AssemblyError("division by zero") from exc


def field(value, minimum, maximum, name):
    if not minimum <= value <= maximum:
        raise AssemblyError(f"{name} {value} is outside {minimum}..{maximum}")
    return value


def register(operand):
    if not re.fullmatch(r"R(?:[0-9]|1[0-5])", operand.upper()):
        raise AssemblyError(f"invalid register {operand!r}, expected R0..R15")
    return int(operand[1:])


def encode(inst, value):
    mnemonic = inst.mnemonic

    def operands(count):
        if len(inst.operands) != count:
            raise AssemblyError(f"{mnemonic} expects {count} operand(s)")
        return inst.operands

    def target(operand):
        return field(value(operand), 0, ROM_WORDS - 1, "target address")

    def relative(operand):
        # FETCH has incremented the 12-bit PC. Handle wrap at the end of ROM.
        delta = (target(operand) - (inst.address + 1)) % ROM_WORDS
        if delta >= ROM_WORDS // 2:
            delta -= ROM_WORDS
        return field(delta, -128, 127, "branch displacement") & 0xFF

    if mnemonic in ("NOP", "HALT"):
        operands(0)
        return 0x0100 if mnemonic == "HALT" else 0
    if mnemonic in ("JR", "FREQ_GEN"):
        (rs,) = operands(1)
        base = 0x0200 if mnemonic == "JR" else 0xB000
        return base | (register(rs) << 4)
    if mnemonic in ALU:
        rd, rs = operands(2)
        return 0x1000 | (register(rd) << 8) | (register(rs) << 4) | ALU[mnemonic]
    if mnemonic in IMMEDIATE:
        rd, immediate = operands(2)
        low, high = (-128, 127) if mnemonic == "ADDI" else (0, 255)
        imm = field(value(immediate), low, high, "immediate")
        return (IMMEDIATE[mnemonic] << 12) | (register(rd) << 8) | (imm & 0xFF)
    if mnemonic in MEMORY:
        rd, address = operands(2)
        match = re.fullmatch(r"\[\s*([A-Za-z0-9]+)\s*(?:\+\s*(.+?))?\s*\]", address)
        if not match:
            raise AssemblyError("expected [register] or [register + offset]")
        rs = register(match[1])
        offset = field(value(match[2]) if match[2] is not None else 0, 0, 15, "memory offset")
        return (MEMORY[mnemonic] << 12) | (register(rd) << 8) | (rs << 4) | offset
    if mnemonic in BRANCH:
        (destination,) = operands(1)
        return 0x7000 | (BRANCH[mnemonic] << 8) | relative(destination)
    if mnemonic in ABSOLUTE:
        (destination,) = operands(1)
        return (ABSOLUTE[mnemonic] << 12) | target(destination)
    if mnemonic == "LOOP":
        rd, destination = operands(2)
        return 0xA000 | (register(rd) << 8) | relative(destination)
    raise AssemblyError(f"unknown instruction {mnemonic!r}")


def assemble(source):
    labels, constants, instructions = parse(source)
    resolved = dict(labels)
    active = set()

    def resolve(name):
        if name in resolved:
            return resolved[name]
        if name in active:
            raise AssemblyError(f"cyclic constant definition involving {name}")
        if name not in constants:
            raise AssemblyError(f"undefined symbol {name}")
        line, expression = constants[name]
        active.add(name)
        try:
            resolved[name] = evaluate(expression, resolve)
            return resolved[name]
        except AssemblyError as exc:
            raise AssemblyError(f"line {line} (.equ {name}): {exc}") from exc
        finally:
            active.remove(name)

    for name in constants:
        resolve(name)
    if not instructions:
        raise AssemblyError("source contains no instructions")
    words = []
    for inst in instructions:
        try:
            words.append(encode(inst, lambda expression: evaluate(expression, resolve)))
        except AssemblyError as exc:
            raise AssemblyError(f"line {inst.line}: {exc}") from exc
    return words


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("-o", "--output", required=True, type=Path)
    parser.add_argument("--format", choices=("hex", "bin"), default="hex")
    args = parser.parse_args(argv)
    try:
        if args.source.resolve() == args.output.resolve():
            raise AssemblyError("input and output paths must differ")
        words = assemble(args.source.read_text(encoding="utf-8-sig"))
        spec = "04X" if args.format == "hex" else "016b"
        image = words + [0] * (ROM_WORDS - len(words))
        args.output.write_text("".join(f"{word:{spec}}\n" for word in image), encoding="ascii")
    except (AssemblyError, OSError, UnicodeError, RecursionError) as exc:
        print(f"{args.source}: {exc}", file=sys.stderr)
        return 1
    print(f"Assembled {len(words)} word(s) -> {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
