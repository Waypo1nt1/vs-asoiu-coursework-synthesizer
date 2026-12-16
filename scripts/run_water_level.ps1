# Run the controller automatically or change the simulated sensors from the terminal.
param([switch]$Interactive, [switch]$Wave)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $env:Path = "C:\iverilog\bin;C:\iverilog\gtkwave\bin;" + $env:Path
    New-Item -ItemType Directory -Force sim | Out-Null
    python tools/assembler.py programs/grade4_water_level/water_level.asm -o sim/water_level.hex
    if ($LASTEXITCODE -ne 0) { throw "Controller assembly failed" }
    iverilog -g2005 -Wall -s tb_water_level -o sim/water_level.vvp (Get-ChildItem rtl\*.v).FullName tb/tb_water_level.v
    if ($LASTEXITCODE -ne 0) { throw "Controller simulation compilation failed" }
    if ($Interactive) {
        vvp -n sim/water_level.vvp +interactive
        if ($LASTEXITCODE -ne 0) { throw "Interactive simulation failed" }
    } else {
        $log = & vvp -n sim/water_level.vvp
        $exitCode = $LASTEXITCODE
        $log | Write-Host
        if ($exitCode -ne 0 -or $log -notcontains "RESULT: PASS" -or ($log -match '^(ERROR|WARNING):')) {
            throw "Controller simulation failed"
        }
    }
    if ($Wave) { gtkwave sim/water_level.vcd scripts/water_level.gtkw }
} finally {
    Pop-Location
}
