<#
  Installs UE4SS (if missing) and the Completionist mod into Queen's Domain.

    .\install.ps1 -GameDir "D:\Gry\Queen's Domain"              install / update
    .\install.ps1 -GameDir "..." -SelfTest                      + run the live self-test in the next game session
    .\install.ps1 -GameDir "..." -Uninstall [-RemoveUE4SS]      remove the mod (and UE4SS)

  Only adds files under QueensDomain\Binaries\Win64 (dwmapi.dll + ue4ss\). Make a
  backup of the game folder and %LOCALAPPDATA%\QueensDomain\Saved first.
#>
param(
    [Parameter(Mandatory = $true)][string]$GameDir,
    [string]$ModSource = "",   # default: mod\Completionist next to this script
    [switch]$SelfTest,
    [switch]$Uninstall,
    [switch]$RemoveUE4SS
)
$ErrorActionPreference = "Stop"

$UE4SSVersion = "v4.0.0"
$UE4SSUrl = "https://github.com/UE4SS-RE/RE-UE4SS/releases/download/$UE4SSVersion/UE4SS_$UE4SSVersion.zip"
$UE4SSSha256 = "251AD0D1381A241750E036F5918CBF2B5D7EC58EBC608CB2DD09D459D0C81E45"

$win64 = Join-Path $GameDir "QueensDomain\Binaries\Win64"
if (-not (Test-Path (Join-Path $win64 "QueensDomain-Win64-Shipping.exe"))) {
    throw "QueensDomain-Win64-Shipping.exe not found in $win64 - is -GameDir the folder that contains QueensDomain.exe?"
}
if (Get-Process "QueensDomain-Win64-Shipping" -ErrorAction SilentlyContinue) { throw "Close the game first." }

$ue4ss = Join-Path $win64 "ue4ss"
$mods = Join-Path $ue4ss "Mods"
$modSrc = if ($ModSource) { $ModSource } else { Join-Path $PSScriptRoot "mod\Completionist" }
$modDst = Join-Path $mods "Completionist"

function Write-NoBom([string]$path, [string[]]$lines) {
    [IO.File]::WriteAllLines($path, $lines, (New-Object Text.UTF8Encoding $false))
}

if ($Uninstall) {
    if (Test-Path $modDst) { Remove-Item $modDst -Recurse -Force; Write-Host "Removed $modDst" }
    if ($RemoveUE4SS) {
        foreach ($p in @((Join-Path $win64 "dwmapi.dll"), $ue4ss)) {
            if (Test-Path $p) { Remove-Item $p -Recurse -Force; Write-Host "Removed $p" }
        }
    }
    return
}

# 1. UE4SS
if (-not (Test-Path (Join-Path $win64 "dwmapi.dll")) -or -not (Test-Path (Join-Path $ue4ss "UE4SS.dll"))) {
    $zip = Join-Path $env:TEMP "UE4SS_$UE4SSVersion.zip"
    if (-not (Test-Path $zip)) {
        Write-Host "Downloading UE4SS $UE4SSVersion ..."
        Invoke-WebRequest $UE4SSUrl -OutFile $zip -UseBasicParsing
    }
    $hash = (Get-FileHash $zip -Algorithm SHA256).Hash
    if ($hash -ne $UE4SSSha256) {
        Remove-Item $zip -Force
        throw "UE4SS download has the wrong checksum ($hash) - not installing it."
    }
    Expand-Archive $zip -DestinationPath $win64 -Force
    Write-Host "UE4SS $UE4SSVersion installed into $win64"
} else {
    Write-Host "UE4SS already installed"
}

# 2. Default UE4SS mods off (with them on, the game may not find its save - see All-in-One Compass)
$modsTxt = Join-Path $mods "mods.txt"
if (Test-Path $modsTxt) {
    $lines = Get-Content $modsTxt | ForEach-Object {
        if ($_ -match '^\s*([A-Za-z0-9_]+)\s*:\s*1\s*$' -and $Matches[1] -ne "Completionist") { "$($Matches[1]) : 0" } else { $_ }
    }
    Write-NoBom $modsTxt $lines
}

# 3. The mod (keeps local_config.lua, your hidden categories and test results already there)
robocopy $modSrc $modDst /MIR /XF local_config.lua hidden_categories.txt selftest_results.txt /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Copying the mod failed (robocopy $LASTEXITCODE)" }

# 4. local_config.lua: newest World0.sav (fallback progress source) and the self-test switch
$save = Get-ChildItem (Join-Path $env:LOCALAPPDATA "QueensDomain\Saved\SaveGames") -Recurse -Filter "World0.sav" -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
$lc = @("-- Written by install.ps1 for this PC.", "return {")
if ($save) { $lc += "    SaveFile = [[$($save.FullName)]]," }
$lc += "    SelfTest = $(if ($SelfTest) { 'true' } else { 'false' }),"
$lc += "}"
Write-NoBom (Join-Path $modDst "Scripts\local_config.lua") $lc
if (Test-Path (Join-Path $modDst "selftest_results.txt")) { Remove-Item (Join-Path $modDst "selftest_results.txt") }

Write-Host "Completionist installed into $modDst"
if ($save) { Write-Host "Save file: $($save.FullName)" }
if ($SelfTest) { Write-Host "Self-test enabled: start the game, load your save and wait ~1 minute without touching the controls." }
