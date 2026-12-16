# Build the ROM and audio bridge. The default opens the live instrument.
param([switch]$Wave, [switch]$BuildOnly)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $env:Path = "C:\iverilog\bin;C:\iverilog\gtkwave\bin;" + $env:Path
    New-Item -ItemType Directory -Force sim | Out-Null
    python tools/assembler.py programs/grade5_synthesizer/synthesizer.asm -o sim/synthesizer.hex
    if ($LASTEXITCODE -ne 0) { throw "Synthesizer assembly failed" }
    iverilog -g2005 -Wall -s synthesizer_bridge -o sim/synthesizer_bridge.vvp (Get-ChildItem rtl\*.v).FullName tb/synthesizer_bridge.v
    if ($LASTEXITCODE -ne 0) { throw "Synthesizer bridge compilation failed" }
    if (-not $BuildOnly) {
        $player = "python"
        if (Test-Path .venv\Scripts\python.exe) { $player = ".\.venv\Scripts\python.exe" }
        $options = if ($Wave) { @("--wave") } else { @() }
        & $player tools/synthesizer.py @options
        if ($LASTEXITCODE -ne 0) { throw "Synthesizer session failed" }
        if ($Wave) { gtkwave sim/synthesizer.vcd scripts/synthesizer.gtkw }
    }
} finally {
    Pop-Location
}
