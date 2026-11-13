# Запуск симуляции сортировки выбором (оценка «3»)
#   .\scripts\run_sort.ps1          - компиляция + симуляция, вывод PASS/FAIL
#   .\scripts\run_sort.ps1 -Wave    - то же + открыть временные диаграммы в GTKWave
param([switch]$Wave)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$env:Path = "C:\iverilog\bin;C:\iverilog\gtkwave\bin;" + $env:Path
New-Item -ItemType Directory -Force sim | Out-Null

iverilog -g2005 -Wall -o sim/selection_sort.vvp (Get-ChildItem rtl\*.v).FullName tb\tb_selection_sort.v
if ($LASTEXITCODE -ne 0) { throw "Compilation failed" }
vvp -n sim/selection_sort.vvp

if ($Wave) { gtkwave sim/selection_sort.vcd scripts/selection_sort.gtkw }
