# Прогон всех тестов проекта (Icarus Verilog).
#   .\scripts\run_tests.ps1
# Каждый тестбенч компилируется с -Wall, выполняется и обязан вывести "RESULT: PASS".
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$env:Path = "C:\iverilog\bin;C:\iverilog\gtkwave\bin;" + $env:Path
New-Item -ItemType Directory -Force sim | Out-Null

$rtl = (Get-ChildItem rtl\*.v).FullName
$tests = @(
    @{ Name = "ALU";              Top = "tb_alu";            Files = @("rtl\alu.v") },
    @{ Name = "Register file";    Top = "tb_register_file";  Files = @("rtl\register_file.v") },
    @{ Name = "Peripherals+MMIO"; Top = "tb_peripherals";    Files = @("rtl\pwm_tone.v", "rtl\timer.v", "rtl\gpio.v", "rtl\mmio_decoder.v") },
    @{ Name = "ISA (system)";     Top = "tb_isa";            Files = $rtl },
    @{ Name = "Selection sort";   Top = "tb_selection_sort"; Files = $rtl }
)

$failed = 0
foreach ($t in $tests) {
    $vvp = "sim\$($t.Top).vvp"
    $out = & iverilog -g2005 -Wall -I tb -o $vvp @($t.Files) "tb\$($t.Top).v" 2>&1
    $warn = $out | Where-Object { $_ -match "warning|error" }
    if ($LASTEXITCODE -ne 0 -or $warn) {
        Write-Host ("[FAIL] {0,-18} compile: {1}" -f $t.Name, ($out -join " ")) -ForegroundColor Red
        $failed++; continue
    }
    $log = & vvp -n $vvp 2>&1 | Where-Object { $_ -notmatch "Not enough words" }
    $log | Set-Content "sim\$($t.Top).log"
    $res = $log | Where-Object { $_ -match "RESULT:" } | Select-Object -Last 1
    if ($res -match "RESULT: PASS") {
        $info = $log | Where-Object { $_ -match "^Checks:|^Cycles" } | Select-Object -First 1
        Write-Host ("[PASS] {0,-18} {1}" -f $t.Name, $info) -ForegroundColor Green
    } else {
        Write-Host ("[FAIL] {0,-18} see sim\{1}.log" -f $t.Name, $t.Top) -ForegroundColor Red
        $log | Where-Object { $_ -match "FAIL" } | Select-Object -First 10 | ForEach-Object { Write-Host "       $_" }
        $failed++
    }
}

if ($failed -eq 0) { Write-Host "ALL TESTS PASSED" -ForegroundColor Green; exit 0 }
else { Write-Host "$failed TEST(S) FAILED" -ForegroundColor Red; exit 1 }
