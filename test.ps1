<#
  Runs the test suite. First run creates .venv and installs lupa (Lua 5.4 for Python).

    .\test.ps1                                   unit tests
    .\test.ps1 -Game "D:\Gry\Queen's Domain"     + integration tests on the game files
    .\test.ps1 -Save "...\World0.sav"            + reading a real save
    .\test.ps1 -k menu                           only matching tests
#>
param(
    [string]$Game = "",
    [string]$Save = "",
    [string]$k = ""
)
$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$py = Join-Path $root ".venv\Scripts\python.exe"
if (-not (Test-Path $py)) {
    Write-Host "Creating .venv ..."
    py -3 -m venv (Join-Path $root ".venv")
    & $py -m pip install -q --disable-pip-version-check -r (Join-Path $root "requirements-dev.txt")
}
$argv = @((Join-Path $root "tests\run_tests.py"))
if ($Game) { $argv += @("--game", $Game) }
if ($Save) { $argv += @("--save", $Save) }
if ($k) { $argv += @("-k", $k) }
& $py -I @argv
exit $LASTEXITCODE
