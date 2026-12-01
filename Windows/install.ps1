# Installs Tokenmeter's service for this user on Windows and starts it at login. No administrator rights are
# needed, and nothing is installed system-wide.
#
#   powershell -ExecutionPolicy Bypass -File Windows\install.ps1               install or update
#   powershell -ExecutionPolicy Bypass -File Windows\install.ps1 -LocalOnly    other machines can't read it
#   powershell -ExecutionPolicy Bypass -File Windows\install.ps1 -NoIcon       without the notification area icon
#   powershell -ExecutionPolicy Bypass -File Windows\install.ps1 -Uninstall    remove it, keeping the usage history
#
# The service is taken from a tokenmeter.exe next to this script, else from what Windows\build.ps1 built (.build\release,
# or with Swift 6.4 under .build\out\Products). It goes to %LOCALAPPDATA%\Tokenmeter and answers on port 7733.
#
# The MSI (Windows\package.ps1) installs this script beside the service and runs it with -Msi: the files are
# already in place, so it only sets up the start at login and starts the service (with -Uninstall, it only stops
# the service and removes the start at login, leaving the files to the installer).
param([switch]$LocalOnly, [switch]$Uninstall, [switch]$Msi, [switch]$NoIcon)
$ErrorActionPreference = "Stop"

$project = Split-Path -Parent $PSScriptRoot
$folder = Join-Path $env:LOCALAPPDATA "Tokenmeter"
# Run by the MSI, this script is in the folder the MSI installed to.
if ($Msi) { $folder = $PSScriptRoot }
$program = Join-Path $folder "tokenmeter.exe"
$task = "Tokenmeter"
$shortcut = Join-Path ([Environment]::GetFolderPath("Startup")) "Tokenmeter.lnk"
$tray = Join-Path $folder "tray.ps1"
$trayShortcut = Join-Path ([Environment]::GetFolderPath("Startup")) "Tokenmeter Icon.lnk"
$powershell = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"

# Where the build left tokenmeter.exe: .build\release, or, with Swift 6.4's build system where Windows doesn't let
# it make that link (no Developer Mode), the release products folder under .build\out. The newest one wins.
function Find-Built([string]$project) {
    $build = Join-Path $project ".build"
    @((Join-Path $build "release\tokenmeter.exe")) + @(Get-ChildItem (Join-Path $build "out\Products") -Directory -Filter "Release*" -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ChildItem $_.FullName -Recurse -Filter tokenmeter.exe -ErrorAction SilentlyContinue } | ForEach-Object { $_.FullName }) |
        Where-Object { Test-Path $_ } | Sort-Object { (Get-Item $_).LastWriteTime } -Descending | Select-Object -First 1
}

# schtasks through cmd, which swallows what it prints: Windows PowerShell takes a line on the error stream (such
# as "the task doesn't exist") for a failure and would stop this script.
function Remove-Task { & cmd.exe /d /c "schtasks.exe /Delete /TN $task /F >nul 2>&1" }

# The notification area icon (tray.ps1): the PowerShell that runs it, found by its command line.
function Stop-Tray {
    Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -like "*tray.ps1*" -and $_.CommandLine -like "*Tokenmeter*" } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Stop-Service-Process {
    Get-Process -Name tokenmeter -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $program } | Stop-Process -Force
    Start-Sleep -Milliseconds 500
}

if ($Uninstall) {
    Stop-Tray
    Remove-Item $trayShortcut -ErrorAction SilentlyContinue
    Stop-Service-Process
    Remove-Task
    Remove-Item $shortcut -ErrorAction SilentlyContinue
    if ($Msi) { exit 0 }
    Remove-Item $program -ErrorAction SilentlyContinue
    Remove-Item $tray -ErrorAction SilentlyContinue
    Write-Host "Tokenmeter's service is removed. Its usage history is kept."
    exit 0
}

if ($Msi) {
    if (-not (Test-Path $program)) {
        Write-Host "The installer didn't leave $program."
        exit 1
    }
    Stop-Service-Process
} else {
    $source = Join-Path $PSScriptRoot "tokenmeter.exe"
    if (-not (Test-Path $source)) { $source = Find-Built $project }
    if (-not $source) {
        Write-Host "There is no tokenmeter.exe to install. Build it first: powershell -ExecutionPolicy Bypass -File Windows\build.ps1"
        exit 1
    }

    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    Stop-Service-Process
    Copy-Item $source $program -Force
    # The libraries a build leaves beside the program (Swift's own are found through PATH on a machine with Swift).
    Get-ChildItem (Split-Path -Parent $source) -Filter *.dll -ErrorAction SilentlyContinue | Copy-Item -Destination $folder -Force
    $traySource = Join-Path $PSScriptRoot "tray.ps1"
    if ((Test-Path $traySource) -and ($traySource -ne $tray)) { Copy-Item $traySource $tray -Force }
}

$arguments = if ($LocalOnly) { "serve" } else { "serve --network" }

# Started at login by a scheduled task of this user; where the system won't let this user make one, by a
# shortcut in the Startup folder instead.
Remove-Task
Remove-Item $shortcut -ErrorAction SilentlyContinue
$made = $false
try {
    $action = New-ScheduledTaskAction -Execute $program -Argument $arguments -WorkingDirectory $folder
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Settings $settings -Force -ErrorAction Stop | Out-Null
    $made = $true
} catch {
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($shortcut)
    $link.TargetPath = $program
    $link.Arguments = $arguments
    $link.WorkingDirectory = $folder
    # Minimized, so its console stays out of the way.
    $link.WindowStyle = 7
    $link.Save()
}

if ($made) {
    Start-ScheduledTask -TaskName $task
} elseif ($Msi) {
    # Started through WMI, so it holds none of the installer's handles (the installer waits for those to close).
    Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = "`"$program`" $arguments"; CurrentDirectory = $folder } | Out-Null
} else {
    Start-Process -FilePath $program -ArgumentList $arguments -WorkingDirectory $folder -WindowStyle Minimized
}

# The icon in the notification area, which shows whether the service runs: started at login by a shortcut in the
# Startup folder, and now. -NoIcon leaves it out (and takes away one that was there).
Stop-Tray
Remove-Item $trayShortcut -ErrorAction SilentlyContinue
$icon = $false
if (-not $NoIcon -and (Test-Path $tray)) {
    $trayArguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$tray`" -Arguments `"$arguments`""
    try {
        $shell = New-Object -ComObject WScript.Shell
        $link = $shell.CreateShortcut($trayShortcut)
        $link.TargetPath = $powershell
        $link.Arguments = $trayArguments
        $link.WorkingDirectory = $folder
        $link.Description = "Tokenmeter's icon in the notification area"
        # Minimized, so PowerShell's window doesn't flash up before it hides itself.
        $link.WindowStyle = 7
        $link.Save()
        if ($Msi) {
            # Opened by Explorer, as at login: it then belongs to the desktop (a process started through WMI, as
            # the service is, can't show an icon) and holds none of the installer's handles.
            Start-Process -FilePath (Join-Path $env:SystemRoot "explorer.exe") -ArgumentList "`"$trayShortcut`""
        } else {
            Start-Process -FilePath $powershell -ArgumentList $trayArguments -WorkingDirectory $folder -WindowStyle Hidden
        }
        $icon = $true
    } catch {
        Write-Host "The notification area icon couldn't be set up: $($_.Exception.Message)"
    }
}

# The installer has its own window to finish; it doesn't wait for the service to answer.
if ($Msi) {
    Write-Host "Tokenmeter's service is started$(if ($made) { ' by the scheduled task' } else { ' and has a Startup shortcut' })."
    exit 0
}

# Wait for it to answer.
$answer = $null
for ($try = 0; $try -lt 20 -and -not $answer; $try++) {
    Start-Sleep -Milliseconds 500
    try { $answer = Invoke-RestMethod -Uri "http://127.0.0.1:7733/status" -TimeoutSec 2 } catch { }
}
if ($answer) {
    Write-Host "Tokenmeter's service $($answer.version) is running and starts when you log in."
    if (-not $LocalOnly) {
        Write-Host "Other machines can read it on port 7733. Windows may ask once whether to let it through the firewall: allow it on private networks."
    }
    if ($icon) { Write-Host "Its icon is in the notification area, beside the clock (under the ^ arrow at first): green while it runs." }
    Write-Host "See it with: `"$program`" status"
} else {
    Write-Host "The service is installed but didn't answer on port 7733. Start it by hand to see why:"
    Write-Host "  `"$program`" $arguments"
    exit 1
}
