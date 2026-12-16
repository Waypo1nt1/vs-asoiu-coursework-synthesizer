"""Verify the console input path of a compiled water controller simulation."""

import subprocess
import sys


def simulate(binary, commands):
    result = subprocess.run(
        ["vvp", "-n", binary, "+interactive", "+no_vcd"],
        input=commands, capture_output=True, text=True, timeout=15,
    )
    if result.returncode or result.stderr or "RESULT: PASS" not in result.stdout.splitlines():
        raise RuntimeError(result.stdout + result.stderr)
    return result.stdout


def main(binary):
    output = simulate(binary, "3\n7\n2\ninvalid\n3 7\nr\n1\nq\n")
    expected_states = [
        "Sensors HNL=000 | pump=1 inlet=1 drain=0 fault=0",
        "Sensors HNL=011 | pump=0 inlet=0 drain=0 fault=0",
        "Sensors HNL=111 | pump=0 inlet=0 drain=1 fault=0",
        "Sensors HNL=010 | pump=0 inlet=0 drain=0 fault=1",
        "Sensors HNL=001 | pump=1 inlet=1 drain=0 fault=0",
    ]
    observed_states = ["Sensors HNL=" + line.split("Sensors HNL=", 1)[1]
                       for line in output.splitlines() if "Sensors HNL=" in line]
    if (observed_states != expected_states
            or output.count("Use one command:") != 2
            or "Reset completed: all outputs off." not in output):
        raise RuntimeError(f"Unexpected controller console transcript:\n{output}")

    eof_output = simulate(binary, "")
    if expected_states[0] not in eof_output:
        raise RuntimeError(f"Unexpected transcript at end-of-input:\n{eof_output}")
    print("[PASS] Controller console (sensor commands, invalid input, reset, quit and EOF)")


if __name__ == "__main__":
    main(sys.argv[1])
