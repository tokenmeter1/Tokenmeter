# Tokenmeter's icon in the notification area (beside the clock): it shows whether the service on this PC is
# running, and how many servers it watches and how fast they write. Windows\install.ps1 and the MSI start it at
# login; nothing needs to be built for it.
#
#   powershell -ExecutionPolicy Bypass -WindowStyle Hidden -File tray.ps1
#
# The icon is green while the service answers, with a brighter needle while a server writes, and grey when it
# doesn't answer. Click it to open the dashboard in the browser; right-click for the menu (Open Dashboard,
# Start, Stop or Restart the Service, Hide This Icon). It asks the service on this PC only, every five seconds.
#
#   -Port 7733                    the service's port
#   -Arguments "serve --network"  what the service is started with from the menu, when there is no scheduled task
param([int]$Port = 7733, [string]$Arguments = "serve --network")
# Not "Stop": Windows PowerShell would take a line that schtasks writes about a missing task for a failure.
$ErrorActionPreference = "Continue"
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# One icon for each user, however often this is started.
$created = $false
$mutex = New-Object System.Threading.Mutex($true, "Local\TokenmeterTrayIcon", [ref]$created)
if (-not $created) { exit 0 }

$folder = $PSScriptRoot
$program = Join-Path $folder "tokenmeter.exe"
$task = "Tokenmeter"
$address = "http://127.0.0.1:$Port"

Add-Type -Namespace Tokenmeter -Name Native -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Auto)]
public static extern bool DestroyIcon(System.IntPtr handle);
"@

# A gauge: a dial with a needle. `state` is "off" (grey, needle at rest), "idle" (green) or "busy" (green, with
# the needle far over).
function New-GaugeIcon([string]$state) {
    $size = 32
    $bitmap = New-Object System.Drawing.Bitmap($size, $size)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.Clear([System.Drawing.Color]::Transparent)
    $ink = if ($state -eq "off") { [System.Drawing.Color]::FromArgb(255, 150, 150, 150) } else { [System.Drawing.Color]::FromArgb(255, 46, 204, 113) }
    $back = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 24, 28, 36))
    $graphics.FillEllipse($back, 1, 1, $size - 2, $size - 2)
    $pen = New-Object System.Drawing.Pen($ink, 3.5)
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    # The dial: three quarters of a circle, open at the bottom.
    $graphics.DrawArc($pen, 6, 6, $size - 12, $size - 12, 135, 270)
    $angle = switch ($state) { "off" { 150 } "idle" { 215 } default { 330 } }
    $radians = $angle * [Math]::PI / 180
    $needle = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 2.5)
    $needle.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $center = $size / 2
    $graphics.DrawLine($needle, [single]$center, [single]$center, [single]($center + 8 * [Math]::Cos($radians)), [single]($center + 8 * [Math]::Sin($radians)))
    $graphics.Dispose(); $pen.Dispose(); $needle.Dispose(); $back.Dispose()
    $handle = $bitmap.GetHicon()
    # A copy that owns its picture, so the handle and the bitmap can be let go of.
    $icon = [System.Drawing.Icon]::FromHandle($handle).Clone()
    [Tokenmeter.Native]::DestroyIcon($handle) | Out-Null
    $bitmap.Dispose()
    return $icon
}
$icons = @{ off = (New-GaugeIcon "off"); idle = (New-GaugeIcon "idle"); busy = (New-GaugeIcon "busy") }

# What the service says, or $null when it doesn't answer. Asked on this PC, so an answer or a refusal is quick.
function Get-ServiceStatus {
    try {
        $request = [System.Net.HttpWebRequest]::Create("$address/status")
        $request.Timeout = 1500
        $request.ReadWriteTimeout = 1500
        $request.Proxy = $null
        $response = $request.GetResponse()
        try {
            $reader = New-Object System.IO.StreamReader($response.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $text = $reader.ReadToEnd()
            $reader.Dispose()
        } finally { $response.Close() }
        return $text | ConvertFrom-Json
    } catch { return $null }
}

# schtasks through cmd, which swallows what it prints.
function Invoke-Task([string]$verb) {
    & cmd.exe /d /c "schtasks.exe /$verb /TN $task >nul 2>&1"
    return $LASTEXITCODE -eq 0
}
function Test-Task { return (Invoke-Task "Query") }

function Stop-TokenmeterService {
    if (Test-Task) { [void](Invoke-Task "End") }
    Get-Process -Name tokenmeter -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $program } | Stop-Process -Force -ErrorAction SilentlyContinue
}

function Start-TokenmeterService {
    if (Test-Task) {
        [void](Invoke-Task "Run")
    } elseif (Test-Path $program) {
        Start-Process -FilePath $program -ArgumentList $Arguments -WorkingDirectory $folder -WindowStyle Hidden
    }
}

$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon = $icons.off
$notify.Text = "Tokenmeter"
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$statusLine = $menu.Items.Add("Tokenmeter")
$statusLine.Enabled = $false
$serversLine = $menu.Items.Add("")
$serversLine.Enabled = $false
$serversLine.Visible = $false
[void]$menu.Items.Add("-")
$openItem = $menu.Items.Add("Open Dashboard")
$startItem = $menu.Items.Add("Start the Service")
$restartItem = $menu.Items.Add("Restart the Service")
$stopItem = $menu.Items.Add("Stop the Service")
[void]$menu.Items.Add("-")
$hideItem = $menu.Items.Add("Hide This Icon")
$notify.ContextMenuStrip = $menu

$script:running = $false

function Update-Icon {
    $status = Get-ServiceStatus
    $script:running = $null -ne $status
    if ($status) {
        $servers = 0; $speed = 0.0; $active = 0
        if ($status.totals) {
            if ($null -ne $status.totals.online) { $servers = [int]$status.totals.online }
            if ($null -ne $status.totals.throughput) { $speed = [double]$status.totals.throughput }
            if ($null -ne $status.totals.activeRequests) { $active = [int]$status.totals.activeRequests }
        }
        $busy = $speed -gt 0.05 -or $active -gt 0
        $notify.Icon = if ($busy) { $icons.busy } else { $icons.idle }
        $what = if ($servers -eq 0) { "no server running" } elseif ($servers -eq 1) { "1 server" } else { "$servers servers" }
        if ($busy) { $what += ", {0:N0} tokens/s" -f $speed }
        $statusLine.Text = "Tokenmeter $($status.version) is running"
        $serversLine.Text = $what.Substring(0, 1).ToUpper() + $what.Substring(1)
        $serversLine.Visible = $true
        $text = "Tokenmeter's service is running: $what"
    } else {
        $notify.Icon = $icons.off
        $statusLine.Text = "Tokenmeter's service is stopped"
        $serversLine.Visible = $false
        $text = "Tokenmeter's service is stopped"
    }
    # Windows shows at most 63 characters there.
    if ($text.Length -gt 63) { $text = $text.Substring(0, 62) + [char]0x2026 }
    $notify.Text = $text
    $openItem.Enabled = $script:running
    $startItem.Visible = -not $script:running
    $restartItem.Visible = $script:running
    $stopItem.Visible = $script:running
}

function Open-Dashboard {
    if ($script:running) { Start-Process "$address/view/" } else { $menu.Show([System.Windows.Forms.Cursor]::Position) }
}

$openItem.add_Click({ Open-Dashboard })
$startItem.add_Click({ Start-TokenmeterService; Start-Sleep -Milliseconds 1500; Update-Icon })
$stopItem.add_Click({ Stop-TokenmeterService; Start-Sleep -Milliseconds 700; Update-Icon })
$restartItem.add_Click({ Stop-TokenmeterService; Start-Sleep -Milliseconds 700; Start-TokenmeterService; Start-Sleep -Milliseconds 1500; Update-Icon })
$hideItem.add_Click({ $notify.Visible = $false; [System.Windows.Forms.Application]::Exit() })
$notify.add_MouseClick({ param($source, $click) if ($click.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Open-Dashboard } })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$timer.add_Tick({ try { Update-Icon } catch { } })

try { Update-Icon } catch { }
$notify.Visible = $true
$timer.Start()
try {
    [System.Windows.Forms.Application]::Run()
} finally {
    $timer.Stop()
    $notify.Visible = $false
    $notify.Dispose()
    $mutex.ReleaseMutex()
}
