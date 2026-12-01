# Packs the service that Windows\build.ps1 built into a Windows installer, for a release:
#
#   powershell -ExecutionPolicy Bypass -File Windows\package.ps1     (or Windows\build.ps1 -Msi, which builds first)
#
# It writes dist\Tokenmeter-<version>-windows-x64.msi (-arm64 on an Arm PC). Copy that file into the dist folder
# that scripts/release.sh uploads from. The MSI installs for the user who runs it, without administrator rights,
# and does what Windows\install.ps1 does (Windows\Tokenmeter.wxs says how).
#
# It holds tokenmeter.exe, the libraries the build left beside it, Swift's runtime libraries and Microsoft's C++
# runtime, so the PC it is installed on needs neither Swift nor Visual Studio.
#
# It needs WiX Toolset 5, a .NET tool, installed once:
#   winget install Microsoft.DotNet.SDK.8
#   dotnet tool install --global wix --version 5.0.2
# (the Util extension it also needs is added the first time this runs).
#
#   -Version 0.9.17   the version written into the MSI and its name (default: App\StatusJSON.swift's, which is the
#                     version the service itself reports)
#   -Out <folder>     where the MSI goes (default: dist)
param([string]$Version, [string]$Out)
$ErrorActionPreference = "Stop"
$project = Split-Path -Parent $PSScriptRoot
Set-Location $project
$wixVersion = "5.0.2"

# Where the build left tokenmeter.exe: .build\release, or, with Swift 6.4's build system where Windows doesn't let
# it make that link (no Developer Mode), the release products folder under .build\out. The newest one wins.
function Find-Built([string]$project) {
    $build = Join-Path $project ".build"
    @((Join-Path $build "release\tokenmeter.exe")) + @(Get-ChildItem (Join-Path $build "out\Products") -Directory -Filter "Release*" -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ChildItem $_.FullName -Recurse -Filter tokenmeter.exe -ErrorAction SilentlyContinue } | ForEach-Object { $_.FullName }) |
        Where-Object { Test-Path $_ } | Sort-Object { (Get-Item $_).LastWriteTime } -Descending | Select-Object -First 1
}
$program = Find-Built $project
if (-not $program) {
    Write-Host "There is no service to pack. Build it first: powershell -ExecutionPolicy Bypass -File Windows\build.ps1"
    exit 1
}

if (-not $Version) {
    $line = Select-String -Path (Join-Path $project "App\StatusJSON.swift") -Pattern 'static let releaseVersion = "([0-9.]+)"' | Select-Object -First 1
    if (-not $line) { Write-Host "App\StatusJSON.swift says no releaseVersion: give one with -Version."; exit 1 }
    $Version = $line.Matches[0].Groups[1].Value
}
$Version = $Version.TrimStart("v")
if ($Version -notmatch '^\d+\.\d+\.\d+$') { Write-Host "$Version isn't a version such as 0.9.17."; exit 1 }

if (-not (Get-Command wix -ErrorAction SilentlyContinue)) {
    Write-Host "WiX Toolset isn't installed, or isn't in PATH. Install it once with:"
    Write-Host "  winget install Microsoft.DotNet.SDK.8"
    Write-Host "  dotnet tool install --global wix --version $wixVersion"
    Write-Host "Then open a new terminal and run this again."
    exit 1
}
$ErrorActionPreference = "Continue"
$extensions = (& wix extension list -g 2>&1 | ForEach-Object { "$_" }) -join "`n"
if ($extensions -notmatch "WixToolset.Util.wixext") {
    & wix extension add -g "WixToolset.Util.wixext/$wixVersion"
    if ($LASTEXITCODE -ne 0) { Write-Host "WiX's Util extension couldn't be added."; exit 1 }
}
$ErrorActionPreference = "Stop"

# x64, or arm64 on an Arm PC (the build is for the PC it ran on).
$arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }

# Everything to install, in one folder.
$work = Join-Path $project ".build\msi"
$stage = Join-Path $work "stage"
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $stage | Out-Null
Copy-Item $program $stage
Copy-Item (Join-Path $PSScriptRoot "install.ps1") $stage
Copy-Item (Join-Path $PSScriptRoot "tray.ps1") $stage
Get-ChildItem (Split-Path -Parent $program) -Filter *.dll -ErrorAction SilentlyContinue | Copy-Item -Destination $stage

# Swift's runtime: the folder of swiftCore.dll that this PC's Swift uses (it is in PATH), else the newest one
# installed. Every library there goes in; the build's own copies, taken above, are kept.
# (Windows PowerShell takes a program's error output for a failure, so this part doesn't stop on it.)
$ErrorActionPreference = "Continue"
$runtime = $null
$found = & where.exe swiftCore.dll 2>$null | Select-Object -First 1
if ($found) { $runtime = Split-Path -Parent $found }
if (-not $runtime) {
    $runtime = @("$env:LOCALAPPDATA\Programs\Swift\Runtimes", "$env:ProgramFiles\Swift\Runtimes") |
        ForEach-Object { Get-ChildItem $_ -Directory -ErrorAction SilentlyContinue } |
        Sort-Object { try { [version]$_.Name } catch { [version]"0.0" } } -Descending |
        ForEach-Object { Join-Path $_.FullName "usr\bin" } |
        Where-Object { Test-Path (Join-Path $_ "swiftCore.dll") } | Select-Object -First 1
}
if (-not $runtime) {
    Write-Host "Swift's runtime (swiftCore.dll) wasn't found: is the Swift toolchain installed?"
    exit 1
}
Get-ChildItem $runtime -Filter *.dll | Where-Object { -not (Test-Path (Join-Path $stage $_.Name)) } | Copy-Item -Destination $stage
Write-Host "Swift's runtime from $runtime"

# Microsoft's C++ runtime (vcruntime140.dll and the others), which Swift's libraries need. Most PCs have it, but
# not every one: it comes from the Visual Studio build tools that Swift installed, which may give it away with a
# program (app-local).
$crt = $null
$vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path $vswhere) {
    $studio = & $vswhere -latest -products * -property installationPath | Select-Object -First 1
    if ($studio) {
        $crt = Get-ChildItem (Join-Path $studio "VC\Redist\MSVC") -Directory -ErrorAction SilentlyContinue |
            Sort-Object { try { [version]$_.Name } catch { [version]"0.0" } } -Descending |
            ForEach-Object { Get-ChildItem (Join-Path $_.FullName $arch) -Directory -Filter "Microsoft.VC*.CRT" -ErrorAction SilentlyContinue } |
            Select-Object -First 1
    }
}
$ErrorActionPreference = "Stop"
if ($crt) {
    Get-ChildItem $crt.FullName -Filter *.dll | Where-Object { -not (Test-Path (Join-Path $stage $_.Name)) } | Copy-Item -Destination $stage
    Write-Host "C++ runtime from $($crt.FullName)"
} else {
    Write-Host "Microsoft's C++ runtime wasn't found beside Visual Studio: the MSI is made without it, and a PC that"
    Write-Host "lacks it needs the Visual C++ Redistributable (https://aka.ms/vs/17/release/vc_redist.$arch.exe)."
}

# The list of files for Tokenmeter.wxs. One component holds them all, kept by a value under HKCU as a per-user
# install must be; a new version replaces the whole of the old one (MajorUpgrade), so the list may change freely.
function Escape([string]$text) { [Security.SecurityElement]::Escape($text) }
$entries = New-Object System.Collections.Generic.List[string]
$index = 0
foreach ($file in Get-ChildItem $stage -File | Sort-Object Name) {
    $index++
    $id = if ($file.Name -eq "tokenmeter.exe") { "TokenmeterExe" } else { "File$index" }
    $entries.Add("        <File Id=`"$id`" Source=`"$(Escape $file.FullName)`" />")
}
$files = @"
<?xml version="1.0" encoding="utf-8"?>
<!-- Written by Windows\package.ps1. -->
<Wix xmlns="http://wixtoolset.org/schemas/v4/wxs">
  <Fragment>
    <ComponentGroup Id="ServiceFiles" Directory="INSTALLFOLDER">
      <Component Id="ServiceFiles" Guid="6B0348DF-07AD-4FD0-8CCD-8E409CB7D578">
        <RegistryValue Root="HKCU" Key="Software\Tokenmeter" Name="Installed" Type="integer" Value="1" KeyPath="yes" />
        <RemoveFolder Id="RemoveInstallFolder" On="uninstall" />
$($entries -join "`n")
      </Component>
    </ComponentGroup>
  </Fragment>
</Wix>
"@
$filesWxs = Join-Path $work "files.wxs"
Set-Content -Path $filesWxs -Value $files -Encoding UTF8

if (-not $Out) { $Out = Join-Path $project "dist" }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$msi = Join-Path (Resolve-Path $Out) "Tokenmeter-$Version-windows-$arch.msi"
Remove-Item $msi -ErrorAction SilentlyContinue

$ErrorActionPreference = "Continue"
& wix build -arch $arch -ext WixToolset.Util.wixext -d "Version=$Version" -o $msi (Join-Path $PSScriptRoot "Tokenmeter.wxs") $filesWxs 2>&1 | ForEach-Object { "$_" }
$code = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($code -ne 0 -or -not (Test-Path $msi)) {
    Write-Host ""
    Write-Host "WiX couldn't make the MSI (above is what it said)."
    exit 1
}
# wix leaves its debug symbols beside the MSI; the release doesn't carry them.
Remove-Item ([IO.Path]::ChangeExtension($msi, ".wixpdb")) -ErrorAction SilentlyContinue

$size = "{0:N1} MB" -f ((Get-Item $msi).Length / 1MB)
Write-Host ""
Write-Host "Made: $msi ($size, $($entries.Count) files)"
Write-Host "Try it here with: msiexec /i `"$msi`" /l*v `"$work\install.log`""
Write-Host "For a release, copy it into the dist folder you give scripts/release.sh."
