# Builds Tokenmeter's service on Windows and, when the build fails, gathers what the compiler said into one
# file to send back:
#
#   powershell -ExecutionPolicy Bypass -File Windows\build.ps1
#
# It needs the Swift toolchain for Windows (https://www.swift.org/install/windows, or
# `winget install --id Swift.Toolchain -e`), which brings the Visual Studio build tools and the Windows SDK.
# The service is left at .build\release\tokenmeter.exe (with Swift 6.4, under .build\out\Products); Windows\install.ps1
# installs it.
#
#   powershell -ExecutionPolicy Bypass -File Windows\build.ps1 -Msi
#
# also packs it as dist\Tokenmeter-<version>-windows-x64.msi for a release (Windows\package.ps1, which needs WiX).
param([switch]$Msi)
$ErrorActionPreference = "Stop"
$project = Split-Path -Parent $PSScriptRoot
Set-Location $project

if (-not (Get-Command swift -ErrorAction SilentlyContinue)) {
    Write-Host "Swift isn't installed, or isn't in PATH. Install it with: winget install --id Swift.Toolchain -e"
    Write-Host "Then open a new terminal and run this again."
    exit 1
}

# Where the build left tokenmeter.exe: .build\release, or, with Swift 6.4's build system where Windows doesn't let
# it make that link (no Developer Mode), the release products folder under .build\out. The newest one wins.
function Find-Built([string]$project) {
    $build = Join-Path $project ".build"
    @((Join-Path $build "release\tokenmeter.exe")) + @(Get-ChildItem (Join-Path $build "out\Products") -Directory -Filter "Release*" -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ChildItem $_.FullName -Recurse -Filter tokenmeter.exe -ErrorAction SilentlyContinue } | ForEach-Object { $_.FullName }) |
        Where-Object { Test-Path $_ } | Sort-Object { (Get-Item $_).LastWriteTime } -Descending | Select-Object -First 1
}

$log = Join-Path $project "windows-build.log"
$errors = Join-Path $project "windows-build-errors.txt"
Remove-Item $errors -ErrorAction SilentlyContinue

# Swift writes its progress to the error stream, which PowerShell would take for a failure.
$ErrorActionPreference = "Continue"
& swift build -c release 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log
$code = $LASTEXITCODE
$ErrorActionPreference = "Stop"

if ($code -eq 0) {
    Write-Host ""
    $built = Find-Built $project
    Write-Host "Built: $built"
    if ($Msi) {
        & (Join-Path $PSScriptRoot "package.ps1")
        exit $LASTEXITCODE
    }
    Write-Host "Install it with: powershell -ExecutionPolicy Bypass -File Windows\install.ps1"
    Write-Host "Or pack it as an MSI for a release: powershell -ExecutionPolicy Bypass -File Windows\package.ps1"
    exit 0
}

# Each error once, with the line of code under it, and the toolchain's version on top.
$found = New-Object System.Collections.Generic.List[string]
$found.Add((& swift --version 2>&1 | ForEach-Object { "$_" }) -join " ")
$found.Add("")
$lines = Get-Content $log
$seen = @{}
for ($i = 0; $i -lt $lines.Count; $i++) {
    $line = $lines[$i]
    if ($line -match "error:" -and -not $seen.ContainsKey($line)) {
        $seen[$line] = $true
        $found.Add($line)
        for ($j = $i + 1; $j -lt [Math]::Min($i + 4, $lines.Count); $j++) {
            if ($lines[$j] -match "error:|warning:|note:") { break }
            $found.Add($lines[$j])
        }
    }
}
# No error that names a line of a Swift file: the compiler itself may have stopped (a crash prints a stack dump and
# no "error:" line), or the build system only said that a step failed. Then the end of the log is what tells.
$located = @($lines | Where-Object { $_ -match "\.swift:\d+(:\d+)?: error:" }).Count
if ($located -eq 0) {
    $found.Add("")
    $found.Add("No error names a line of a Swift file. The last 150 lines of the build:")
    $lines | Select-Object -Last 150 | ForEach-Object { $found.Add($_) }
}
$found | Set-Content -Path $errors -Encoding UTF8

Write-Host ""
Write-Host "The build failed with $($seen.Count) different errors."
Write-Host "Send back this file: $errors"
exit 1
