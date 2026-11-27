@echo off
setlocal
title Internet Fixer AI
rem ===================================================================
rem  Internet Fixer AI - finds out why your internet drops out.
rem  Double-click to install and start. It adds a desktop and Start
rem  menu shortcut, and installs to %LOCALAPPDATA%\Internet Fixer AI.
rem  Read-only network checks. Nothing is sent anywhere.
rem ===================================================================
set "IFA_SELF=%~f0"
set "IFA_DIR=%LOCALAPPDATA%\Internet Fixer AI"

echo.
echo   Starting Internet Fixer AI...

rem Check this PC lets PowerShell scripts run (work PCs are sometimes locked down)
powershell.exe -NoProfile -Command "if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { exit 4 }; $p = @((Get-ExecutionPolicy -Scope MachinePolicy), (Get-ExecutionPolicy -Scope UserPolicy)); if ($p -contains 'AllSigned' -or $p -contains 'Restricted') { exit 3 }; exit 0"
if errorlevel 4 goto clm
if errorlevel 3 goto policy

rem Install: save the app part of this file to AppData
powershell.exe -NoProfile -Command "$src = [IO.File]::ReadAllText($env:IFA_SELF); $i = $src.LastIndexOf('#:IFA_' + 'APP_START'); if ($i -lt 0) { exit 2 }; New-Item -ItemType Directory -Force -Path $env:IFA_DIR | Out-Null; Set-Content -LiteralPath (Join-Path $env:IFA_DIR 'InternetFixerAI.ps1') -Value $src.Substring($i) -Encoding UTF8"
if errorlevel 1 goto broken

start "" /min powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%IFA_DIR%\InternetFixerAI.ps1" -Install
exit /b 0

:policy
echo.
echo   Internet Fixer AI can't run on this PC.
echo.
echo   Your organisation's IT settings only allow signed PowerShell scripts.
echo   Ask your IT team to approve Internet Fixer AI, or run it on a personal PC.
echo.
pause
exit /b 1

:clm
echo.
echo   Internet Fixer AI can't run on this PC.
echo.
echo   Your organisation's IT security restricts PowerShell on this PC,
echo   which stops the app from opening its window.
echo   Ask your IT team to approve Internet Fixer AI, or run it on a personal PC.
echo.
pause
exit /b 1

:broken
echo.
echo   This copy of Internet Fixer AI looks incomplete or damaged.
echo   Ask the person who sent it to send it again.
echo.
pause
exit /b 1

#:IFA_APP_START
# Internet Fixer AI
# Watches your modem/router and the internet once a second, logs every check,
# spots dropouts, and suggests what is likely causing them.
# Windows 10 or 11 (Windows PowerShell 5.1). Share it as "Internet Fixer AI.bat", which installs it and adds shortcuts.
# Nothing is sent anywhere: it only pings your router, two public DNS servers, and logs to your PC.
param([switch]$Install)
$AppPath = $MyInvocation.MyCommand.Path

# Start-up log, so problems on other PCs can be diagnosed
$StartLog = Join-Path $env:LOCALAPPDATA 'Internet Fixer AI\startup.log'
$StartClock = [Diagnostics.Stopwatch]::StartNew()
function Write-StartLog([string]$msg) {
    try {
        $dir = Split-Path $StartLog -Parent
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $line = '{0}  +{1,6}ms  [{2}]  {3}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $StartClock.ElapsedMilliseconds, $PID, $msg
        Add-Content -Path $StartLog -Value $line -Encoding UTF8
    } catch {}
}
try { if ((Test-Path $StartLog) -and (Get-Item $StartLog).Length -gt 200KB) { Remove-Item $StartLog -Force } } catch {}
Write-StartLog ('---- start. PowerShell {0}, {1}, path {2}' -f $PSVersionTable.PSVersion, $ExecutionContext.SessionState.LanguageMode, $AppPath)

# Restricted PowerShell (IT application control): explain instead of failing silently
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    $note = Join-Path $env:TEMP 'Internet Fixer AI - cannot start.txt'
    @(
        'Internet Fixer AI cannot start on this PC.',
        '',
        'Your organisation''s IT security restricts PowerShell on this PC (it runs in',
        '"Constrained Language Mode"), which stops the app from opening its window.',
        '',
        'What to do:',
        '- Ask your IT team to approve Internet Fixer AI, or',
        '- Run it on a personal PC instead.',
        '',
        'The app only reads network information and pings your router and two public',
        'DNS servers (8.8.8.8 and 1.1.1.1). It does not send any data anywhere.'
    ) | Set-Content -Path $note
    Start-Process notepad.exe ('"{0}"' -f $note)
    exit 4
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# All the Windows calls the app needs, compiled once
$NativeOk = $false
try {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Windows.Forms;
using System.Runtime.InteropServices;
namespace IFA {
    public static class Native {
        [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
        [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
        [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
        [DllImport("user32.dll")] public static extern IntPtr FindWindow(string c, string t);
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr wp, IntPtr lp);
        [DllImport("user32.dll")] public static extern bool ReleaseCapture();
        [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);
    }
    // List without visible scroll bars (the mouse wheel still scrolls)
    public class SlimListView : ListView {
        [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
        [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
        const int GWL_STYLE = -16, WS_VSCROLL = 0x00200000, WS_HSCROLL = 0x00100000;
        protected override void WndProc(ref Message m) {
            if (m.Msg == 0x83) {
                int st = GetWindowLong(Handle, GWL_STYLE);
                if ((st & (WS_VSCROLL | WS_HSCROLL)) != 0) SetWindowLong(Handle, GWL_STYLE, st & ~(WS_VSCROLL | WS_HSCROLL));
            }
            base.WndProc(ref m);
        }
    }
    // Window with the Windows title bar removed but native resizing, snapping and shadow kept
    public class ChromeForm : Form {
        [StructLayout(LayoutKind.Sequential)] struct RECT { public int left, top, right, bottom; }
        [StructLayout(LayoutKind.Sequential)] struct NCCALCSIZE_PARAMS { public RECT r0, r1, r2; public IntPtr pos; }
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
        public int ResizeGrip = 6;
        protected override void OnHandleCreated(EventArgs e) {
            base.OnHandleCreated(e);
            SetWindowPos(Handle, IntPtr.Zero, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0004 | 0x0010 | 0x0020);
        }
        protected override void WndProc(ref Message m) {
            const int WM_NCCALCSIZE = 0x83, WM_NCHITTEST = 0x84;
            if (m.Msg == WM_NCCALCSIZE && m.WParam != IntPtr.Zero) {
                NCCALCSIZE_PARAMS p = (NCCALCSIZE_PARAMS)Marshal.PtrToStructure(m.LParam, typeof(NCCALCSIZE_PARAMS));
                int top = p.r0.top, left = p.r0.left;
                base.WndProc(ref m);
                p = (NCCALCSIZE_PARAMS)Marshal.PtrToStructure(m.LParam, typeof(NCCALCSIZE_PARAMS));
                int border = p.r0.left - left;
                p.r0.top = top + (WindowState == FormWindowState.Maximized ? border : 0);
                Marshal.StructureToPtr(p, m.LParam, false);
                m.Result = IntPtr.Zero;
                return;
            }
            if (m.Msg == WM_NCHITTEST) {
                base.WndProc(ref m);
                if ((int)m.Result == 1 && WindowState != FormWindowState.Maximized) {
                    long lp = m.LParam.ToInt64();
                    Point pt = PointToClient(new Point((short)(lp & 0xFFFF), (short)((lp >> 16) & 0xFFFF)));
                    if (pt.Y < ResizeGrip) m.Result = (IntPtr)(pt.X < ResizeGrip * 2 ? 13 : (pt.X > ClientSize.Width - ResizeGrip * 2 ? 14 : 12));
                }
                return;
            }
            base.WndProc(ref m);
        }
    }
}
'@
    $NativeOk = $true
} catch {}
Write-StartLog "native code compiled: $NativeOk"
if ($NativeOk) {
    [void][IFA.Native]::SetProcessDPIAware()
    [void][IFA.Native]::ShowWindow([IFA.Native]::GetConsoleWindow(), 0)   # hide the PowerShell console
}
[System.Windows.Forms.Application]::EnableVisualStyles()

# Splash so you can see it's starting (PowerShell takes a few seconds to load everything)
$splash = $null
try {
    $sg = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $sk = $sg.DpiX / 96.0; $sg.Dispose(); if ($sk -lt 1) { $sk = 1 }
    $splash = New-Object Windows.Forms.Form
    $splash.FormBorderStyle = 'None'; $splash.StartPosition = 'CenterScreen'; $splash.ShowInTaskbar = $false; $splash.TopMost = $true
    $splash.Size = New-Object Drawing.Size([int](380 * $sk), [int](110 * $sk)); $splash.BackColor = [Drawing.Color]::FromArgb(19, 32, 46); $splash.Text = ''
    $st1 = New-Object Windows.Forms.Label; $st1.Text = 'Internet Fixer AI'; $st1.ForeColor = [Drawing.Color]::White
    $st1.Font = New-Object Drawing.Font('Segoe UI', 15); $st1.AutoSize = $true; $st1.Location = New-Object Drawing.Point([int](28 * $sk), [int](22 * $sk))
    $st2 = New-Object Windows.Forms.Label; $st2.Text = 'Starting up, this takes a few seconds...'; $st2.ForeColor = [Drawing.Color]::FromArgb(158, 173, 190)
    $st2.Font = New-Object Drawing.Font('Segoe UI', 9.5); $st2.AutoSize = $true; $st2.Location = New-Object Drawing.Point([int](30 * $sk), [int](62 * $sk))
    $sbar = New-Object Windows.Forms.Panel; $sbar.Dock = 'Bottom'; $sbar.Height = [int](4 * $sk); $sbar.BackColor = [Drawing.Color]::FromArgb(0, 122, 112)
    $splash.Controls.AddRange(@($st1, $st2, $sbar))
    $splash.Show(); $splash.Refresh(); [Windows.Forms.Application]::DoEvents()
} catch {}
Write-StartLog "splash shown: $([bool]$splash)"
function Close-Splash { if ($script:splash) { try { $script:splash.Close(); $script:splash.Dispose() } catch {}; $script:splash = $null } }

# One copy at a time: a second click brings the open window to the front instead
$createdNew = $false
$AppMutex = New-Object System.Threading.Mutex($true, 'Local\InternetFixerAI', [ref]$createdNew)
Write-StartLog "single-instance lock taken: $createdNew"
if (-not $createdNew) {
    # wait a few seconds in case the other copy is still starting up
    $hw = [IntPtr]::Zero
    for ($k = 0; $k -lt 16 -and $hw -eq [IntPtr]::Zero; $k++) {
        try { $hw = [IFA.Native]::FindWindow($null, 'Internet Fixer AI') } catch { break }
        if ($hw -eq [IntPtr]::Zero) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 500 }
    }
    Write-StartLog "other copy window found: $($hw -ne [IntPtr]::Zero)"
    if ($hw -ne [IntPtr]::Zero) {
        try { [void][IFA.Native]::ShowWindow($hw, 9); [void][IFA.Native]::SetForegroundWindow($hw) } catch {}
        Close-Splash
        exit
    }
    # no window after all that: the other copy is stuck in the background, so close it and carry on
    try {
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop |
            Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*InternetFixerAI.ps1*' } |
            ForEach-Object { Write-StartLog "closing stuck copy, process $($_.ProcessId)"; Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    } catch { Write-StartLog "couldn't list processes: $_" }
    $got = $false
    try { $got = $AppMutex.WaitOne(5000) } catch [System.Threading.AbandonedMutexException] { $got = $true } catch { Write-StartLog "lock wait failed: $_" }
    Write-StartLog "lock taken after closing stuck copy: $got"
}


trap {
    Write-StartLog ("ERROR line {0}: {1}" -f $_.InvocationInfo.ScriptLineNumber, $_)
    Close-Splash
    $msg = "Internet Fixer AI hit a problem and has to close:`r`n`r`n$_`r`n`r`nLine $($_.InvocationInfo.ScriptLineNumber): $($_.InvocationInfo.Line.Trim())"
    try { $msg | Out-File -FilePath (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Internet Fixer AI error.txt') -Encoding UTF8 } catch {}
    Write-Host $msg -ForegroundColor Red
    [void][System.Windows.Forms.MessageBox]::Show($msg, 'Internet Fixer AI', 'OK', 'Error')
    exit 1
}

# ---------------- Settings ----------------
$InternetHosts  = @('8.8.8.8', '1.1.1.1')   # internet counts as up if either answers
$TcpFallback    = '1.1.1.1'                 # if pings are blocked, try an HTTPS connection here
$IntervalMs     = 1000        # one check per second
$TimeoutMs      = 1000        # a ping slower than this counts as lost
$DropMinSeconds = 3           # shorter losses count as blips, not dropouts
$GraphPoints    = 300         # default graph window in seconds (5 minutes); change it with the dropdown
$StallSeconds   = 3           # no check for this long counts as stalled
$SleepSeconds   = 120         # longer gaps are treated as the PC sleeping, not a dropout
$InternetLabel  = $InternetHosts -join ' / '

# Log folder: Documents, or a fallback if Documents can't be written (Controlled Folder Access, redirected folders)
$LogDir = $null
foreach ($base in @([Environment]::GetFolderPath('MyDocuments'), $env:LOCALAPPDATA, $env:TEMP)) {
    if (-not $base) { continue }
    $try = Join-Path $base 'Internet Fixer AI'
    try {
        if (-not (Test-Path $try)) { New-Item -ItemType Directory -Path $try -ErrorAction Stop | Out-Null }
        $probe = Join-Path $try '.write-test'
        [IO.File]::WriteAllText($probe, 'ok')
        Remove-Item $probe -ErrorAction SilentlyContinue
        $LogDir = $try; break
    } catch {}
}
Write-StartLog "log folder: $LogDir"
if (-not $LogDir) { throw "Couldn't find a folder to save logs in (tried Documents, AppData and Temp)." }

# ---------------- Scaling (keeps the layout right at 125%, 150%, 200% display scaling) ----------------
$Dpi = 1.0
try { $gfx = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $Dpi = $gfx.DpiX / 96.0; $gfx.Dispose() } catch {}
if ($Dpi -lt 1) { $Dpi = 1.0 }
function D([double]$px) { [int][math]::Round($px * $Dpi) }

# ---------------- Look ----------------
$C = @{
    Bg         = [Drawing.Color]::FromArgb(242, 244, 247)
    Surface    = [Drawing.Color]::White
    Border     = [Drawing.Color]::FromArgb(222, 227, 233)
    Hover      = [Drawing.Color]::FromArgb(236, 240, 244)
    Header     = [Drawing.Color]::FromArgb(19, 32, 46)
    HeaderHi   = [Drawing.Color]::FromArgb(37, 54, 73)
    HeaderLine = [Drawing.Color]::FromArgb(78, 96, 117)
    HeaderTx   = [Drawing.Color]::FromArgb(158, 173, 190)
    Ink        = [Drawing.Color]::FromArgb(25, 33, 42)
    Muted      = [Drawing.Color]::FromArgb(100, 112, 125)
    Accent     = [Drawing.Color]::FromArgb(0, 122, 112)
    AccentHi   = [Drawing.Color]::FromArgb(0, 100, 92)
    AccentSoft = [Drawing.Color]::FromArgb(228, 243, 241)
    Ok         = [Drawing.Color]::FromArgb(30, 132, 73)
    Line       = [Drawing.Color]::FromArgb(202, 92, 0)
    Local      = [Drawing.Color]::FromArgb(192, 57, 43)
    Grey       = [Drawing.Color]::FromArgb(140, 149, 158)
    Modem      = [Drawing.Color]::FromArgb(41, 128, 185)
    Net        = [Drawing.Color]::FromArgb(142, 68, 173)
    Grid       = [Drawing.Color]::FromArgb(234, 237, 241)
}
$FontNames = @([Drawing.FontFamily]::Families | ForEach-Object { $_.Name })
$UiFace   = if ($FontNames -contains 'Segoe UI Variable Text') { 'Segoe UI Variable Text' } else { 'Segoe UI' }
$HeadFace = if ($FontNames -contains 'Segoe UI Variable Display') { 'Segoe UI Variable Display' } elseif ($FontNames -contains 'Segoe UI Semibold') { 'Segoe UI Semibold' } else { 'Segoe UI' }
$MonoFace = if ($FontNames -contains 'Cascadia Mono') { 'Cascadia Mono' } else { 'Consolas' }
function New-Font([double]$size, [string]$style = 'Regular', [string]$face = $UiFace) {
    New-Object Drawing.Font($face, [single]$size, [Drawing.FontStyle]$style)
}

# ---------------- Network details ----------------
$VpnRegex = 'AnyConnect|Cisco Secure|Fortinet|Forti|GlobalProtect|PANGP|WireGuard|OpenVPN|TAP-Windows|Wintun|NordVPN|NordLynx|ExpressVPN|Surfshark|Mullvad|Zscaler|Juniper|Pulse Secure|Ivanti|SonicWall|Check Point|Cloudflare WARP|Tailscale|ZeroTier|Hamachi|Proton'
$VirtualRegex = 'Hyper-V|vEthernet|VirtualBox|VMware|Loopback|WSL|Docker|Npcap'
$PowerRegex = 'EEE|Energy[- ]?Efficient|Green|Power Sav|Gigabit Lite|Selective Suspend|Ultra Low Power|Reduce Speed|Idle Power|System Idle'

function Get-AdapterKind([string]$desc, [bool]$wifi) {
    if ($wifi) { return 'Wi-Fi' }
    if ($desc -match 'Realtek.*2\.5G|RTL8125') { return 'Realtek 2.5GbE' }
    if ($desc -match 'Dell|USB|Dock|Thunderbolt|ASIX|AX88') { return 'Dock or USB adapter' }
    if ($desc -match 'I22[56]') { return 'Intel I225/I226' }
    if ($desc -match 'Realtek') { return 'Realtek' }
    if ($desc -match 'Intel') { return 'Intel' }
    return 'Ethernet'
}

function Get-NetInfo {
    $info = [ordered]@{ Gateway = $null; Adapter = 'Unknown adapter'; Description = ''; Speed = ''; IsWifi = $false; Kind = 'Ethernet' }
    $skip = "$VpnRegex|$VirtualRegex"
    try {
        $routes = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' })
        # Windows picks the route with the lowest route metric + interface metric, so do the same
        $ranked = foreach ($r in $routes) {
            $im = 0
            try { $im = (Get-NetIPInterface -InterfaceIndex $r.ifIndex -AddressFamily IPv4 -ErrorAction Stop).InterfaceMetric } catch {}
            [pscustomobject]@{ Route = $r; Metric = ([int]$r.RouteMetric + [int]$im) }
        }
        foreach ($x in @($ranked | Sort-Object Metric)) {
            $r = $x.Route
            $a = Get-NetAdapter -InterfaceIndex $r.ifIndex -ErrorAction SilentlyContinue
            if (-not $a -or [string]$a.Status -ne 'Up' -or $a.InterfaceDescription -match $skip -or $a.Name -match $skip) { continue }
            $info.Gateway = $r.NextHop
            $info.Adapter = $a.Name
            $info.Description = $a.InterfaceDescription
            $info.Speed = $a.LinkSpeed
            $info.IsWifi = ($a.PhysicalMediaType -match '802\.11|Wireless') -or ($a.InterfaceDescription -match 'Wi-?Fi|Wireless|802\.11|WLAN') -or ($a.Name -match 'Wi-?Fi|Wireless|WLAN')
            break
        }
    } catch {}
    if (-not $info.Gateway) {
        # Fallback that works on any Windows language and without the NetTCPIP module
        try {
            foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
                if ($nic.OperationalStatus -ne 'Up' -or $nic.Description -match $skip -or $nic.Name -match $skip) { continue }
                $gw = @($nic.GetIPProperties().GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' }) | Select-Object -First 1
                if ($gw) {
                    $info.Gateway = $gw.Address.ToString()
                    $info.Adapter = $nic.Name
                    $info.Description = $nic.Description
                    $info.IsWifi = ($nic.NetworkInterfaceType -eq 'Wireless80211')
                    if ($nic.Speed -gt 0) { $info.Speed = '{0} Mbps' -f [int]($nic.Speed / 1000000) }
                    break
                }
            }
        } catch {}
    }
    $info.Kind = Get-AdapterKind $info.Description $info.IsWifi
    [pscustomobject]$info
}

function Get-NetSignature {
    try {
        (@([Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { $_.OperationalStatus -eq 'Up' } | ForEach-Object {
            $_.Id + '=' + ((@($_.GetIPProperties().GatewayAddresses | ForEach-Object { $_.Address.ToString() })) -join ',')
        }) | Sort-Object) -join ';'
    } catch { '' }
}

$NetInfo = Get-NetInfo
Write-StartLog ('network: router {0}, adapter {1}, wifi {2}' -f $NetInfo.Gateway, $NetInfo.Description, $NetInfo.IsWifi)
$AdapterRep = $null

# ---------------- Session state ----------------
$S = @{
    Samples      = New-Object 'System.Collections.Generic.List[object]'
    Drops        = New-Object 'System.Collections.Generic.List[object]'
    Run          = New-Object 'System.Collections.Generic.List[object]'
    RunStart     = $null
    InDrop       = $false
    Blips        = 0
    ModemAnswers = $false
    LastOkBssid  = $null
    LastOkVpn    = $null
    StateSince   = Get-Date
    Writer       = $null
    LogPath      = $null
    PS           = $null
    Running      = $false
    StartedAt    = $null
    LastResults  = [datetime]::MinValue
    LastTime     = $null
    LastNetCheck = Get-Date
    NetSig       = (Get-NetSignature)
    TcpChecks    = 0
    OkChecks     = 0
    QuietChecks  = 0
    ModemApplied = $false
    FixProc      = $null
    FixFile      = $null
    QuietFrom    = $null
    QuietUntil   = $null
    GraphSpan    = $GraphPoints
    Gaps         = New-Object 'System.Collections.Generic.List[object]'
    Spikes       = New-Object 'System.Collections.Generic.List[object]'
    Marks        = New-Object 'System.Collections.Generic.List[object]'
    FixHistory   = New-Object 'System.Collections.Generic.List[object]'
}
$sync = [hashtable]::Synchronized(@{
    Run         = $false
    Queue       = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
    Gateway     = $NetInfo.Gateway
    Internet    = $InternetHosts
    TcpHost     = $TcpFallback
    Interval    = $IntervalMs
    Timeout     = $TimeoutMs
    IsWifi      = $NetInfo.IsWifi
    AdapterName = $NetInfo.Adapter
    VpnRegex    = $VpnRegex
})

# ---------------- Background pinger ----------------
$Worker = {
    param($sync)
    $sig = $null; $bss = $null; $ch = $null; $state = $null
    $lastWifi = [datetime]::MinValue
    while ($sync.Run) {
        $start = Get-Date
        $gwMs = $null; $netMs = $null; $via = 'ping'
        $tasks = @(); $tGw = $null; $tNet = @(); $pings = @()
        try {
            if ($sync.Gateway) {
                $p = New-Object System.Net.NetworkInformation.Ping; $pings += $p
                $tGw = $p.SendPingAsync([string]$sync.Gateway, $sync.Timeout); $tasks += $tGw
            }
            foreach ($h in $sync.Internet) {
                $p = New-Object System.Net.NetworkInformation.Ping; $pings += $p
                $t = $p.SendPingAsync([string]$h, $sync.Timeout); $tNet += $t; $tasks += $t
            }
            try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$tasks, [int]($sync.Timeout + 1500)) } catch {}
            if ($tGw -and $tGw.Status -eq 'RanToCompletion' -and $tGw.Result.Status -eq 'Success') { $gwMs = [int]$tGw.Result.RoundtripTime }
            foreach ($t in $tNet) {
                if ($t.Status -eq 'RanToCompletion' -and $t.Result.Status -eq 'Success') {
                    $ms = [int]$t.Result.RoundtripTime
                    if ($null -eq $netMs -or $ms -lt $netMs) { $netMs = $ms }
                }
            }
        } catch {}
        foreach ($p in $pings) { try { $p.Dispose() } catch {} }

        # Pings blocked (some work and school networks)? Try a plain HTTPS connection instead.
        if ($null -eq $netMs -and $sync.TcpHost) {
            $tcp = $null
            try {
                $tcp = New-Object System.Net.Sockets.TcpClient
                $sw = [Diagnostics.Stopwatch]::StartNew()
                $ar = $tcp.BeginConnect([string]$sync.TcpHost, 443, $null, $null)
                if ($ar.AsyncWaitHandle.WaitOne([int]$sync.Timeout) -and $tcp.Connected) {
                    $tcp.EndConnect($ar)
                    $netMs = [int][math]::Max(1, $sw.ElapsedMilliseconds); $via = 'tcp'
                }
            } catch {}
            if ($tcp) { try { $tcp.Close() } catch {} }
        }

        # "General failure" from every ping means Windows itself had no working network link
        $faulted = ($tasks.Count -gt 0)
        foreach ($t in $tasks) { if ($t.Status -ne 'Faulted') { $faulted = $false } }
        $linkUp = $true; $vpn = ''
        try {
            $nics = [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()
            $nic = $nics | Where-Object { $_.Name -eq $sync.AdapterName } | Select-Object -First 1
            if ($nic) { $linkUp = ($nic.OperationalStatus -eq 'Up') }
            $vpn = (@($nics | Where-Object { $_.OperationalStatus -eq 'Up' -and $_.Description -match $sync.VpnRegex } | ForEach-Object { $_.Description }) | Sort-Object) -join '; '
        } catch {}

        # Wi-Fi details every 5 seconds, and on every failed check
        if ($sync.IsWifi -and ((($start - $lastWifi).TotalSeconds -ge 5) -or $null -eq $netMs)) {
            $sig = $null; $bss = $null; $ch = $null; $state = $null
            $sigAny = $null; $macs = @()
            try {
                foreach ($l in (netsh wlan show interfaces 2>$null)) {
                    if     ($l -match '^\s*State\s*:\s*(.+?)\s*$')            { $state = $Matches[1] }
                    elseif ($l -match '^\s*(AP )?BSSID\s*:\s*(\S+)')          { $bss = $Matches[2] }
                    elseif ($l -match '^\s*Channel\s*:\s*(\d+)')              { $ch = [int]$Matches[1] }
                    elseif ($l -match '^\s*Signal\s*:\s*(\d+)\s*%')           { $sig = [int]$Matches[1] }
                    # Language-independent fallbacks for non-English Windows
                    if ($l -match ':\s*(([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2})\s*$') { $macs += $Matches[1] }
                    if ($null -eq $sigAny -and $l -match ':\s*(\d{1,3})\s*%\s*$') { $sigAny = [int]$Matches[1] }
                }
            } catch {}
            if ($null -eq $sig) { $sig = $sigAny }
            if (-not $bss -and $macs.Count -ge 2) { $bss = $macs[$macs.Count - 1] }
            if (-not $state) { $state = if ($linkUp) { 'connected' } else { 'disconnected' } }
            $lastWifi = $start
        }

        $status = if ($null -ne $netMs) { 'OK' } elseif ($null -ne $gwMs) { 'LINE' } elseif ((-not $linkUp) -or $faulted) { 'ADAPTER' } else { 'LOCAL' }
        $sync.Queue.Enqueue([pscustomobject]@{
            Time = $start; GwMs = $gwMs; NetMs = $netMs; Via = $via
            GwOk = ($null -ne $gwMs); NetOk = ($null -ne $netMs); Status = $status; LinkUp = $linkUp; Vpn = $vpn
            Signal = $sig; Bssid = $bss; Channel = $ch; WifiState = $state
        })
        $wait = $sync.Interval - ((Get-Date) - $start).TotalMilliseconds
        if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]$wait) }
    }
}

# ---------------- Helpers ----------------
function Format-Dur([double]$sec) {
    if ($sec -lt 0) { $sec = 0 }
    $t = [timespan]::FromSeconds($sec)
    if ($t.TotalHours -ge 1)   { return ('{0}h {1}m' -f [int][math]::Floor($t.TotalHours), $t.Minutes) }
    if ($t.TotalMinutes -ge 1) { return ('{0}m {1}s' -f $t.Minutes, $t.Seconds) }
    return ('{0}s' -f [int][math]::Round($sec))
}
function Format-Ms($ms) { if ($null -eq $ms) { 'no reply' } elseif ($ms -lt 1) { '<1 ms' } else { "$ms ms" } }
function Format-Time([datetime]$d) { $d.ToString('h:mm:ss tt') }

function Describe-Status($st) {
    if ($st -eq 'ADAPTER') { return "PC: this PC's network adapter lost its connection (General failure)" }
    if (-not $S.ModemAnswers) { return 'Internet unreachable' }
    switch ($st) {
        'LINE'  { 'Line: router OK, internet unreachable' }
        'LOCAL' { "Local: this PC can't reach the router" }
        default { 'Online' }
    }
}

function Get-EventColor([string]$text) {
    if ($text -match '^DROPPED') { return $C.Local }
    if ($text -match '^Back online') { return $C.Ok }
    if ($text -match '^Spike|^Blip') { return $C.Line }
    if ($text -match '^You marked') { return $C.Modem }
    if ($text -match '^Network changed|^Monitoring') { return $C.Accent }
    return $C.Muted
}

function Add-Event([datetime]$when, [string]$text) {
    $it = New-Object Windows.Forms.ListViewItem((Format-Time $when))
    [void]$it.SubItems.Add($text)
    $it.ToolTipText = $text
    $it.UseItemStyleForSubItems = $false
    $it.ForeColor = $C.Muted
    $it.SubItems[1].ForeColor = Get-EventColor $text
    if ($text -match '^DROPPED') { $it.SubItems[1].Font = $fBodyBold }
    [void]$lstEvents.Items.Insert(0, $it)
    while ($lstEvents.Items.Count -gt 500) { $lstEvents.Items.RemoveAt($lstEvents.Items.Count - 1) }
}

function Get-RunType($run) {
    $a = 0; $l = 0; $n = 0
    foreach ($x in $run) { switch ($x.Status) { 'ADAPTER' { $a++ } 'LOCAL' { $l++ } default { $n++ } } }
    if ($a -ge $l -and $a -ge $n -and $a -gt 0) { return 'PC link' }
    if (-not $S.ModemAnswers) { return 'Unknown' }
    if ($l -ge $n) { return 'Local' } else { return 'Line' }
}

function Get-LinkEvent([datetime]$from, [datetime]$to) {
    try {
        $ev = Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $from.AddSeconds(-20); EndTime = $to.AddSeconds(10) } -ErrorAction Stop |
              Where-Object { $_.Id -in @(27, 4202) -or $_.Message -match 'link (is |has been )?(down|disconnected|lost)|network link|cable (is )?(unplugged|disconnected)|disconnected from the network|Network adapter.*reset' } |
              Select-Object -First 1
        if ($ev) { return ('{0}: {1}' -f $ev.ProviderName, (($ev.Message -split "`n")[0]).Trim()) }
    } catch {}
    return $null
}

function Close-Drop($endSample) {
    $minSig = $null; $wifiOff = $false
    foreach ($x in $S.Run) {
        if ($null -ne $x.Signal -and ($null -eq $minSig -or $x.Signal -lt $minSig)) { $minSig = $x.Signal }
        if ($x.WifiState -and $x.WifiState -notmatch '^connected$') { $wifiOff = $true }
    }
    $type = Get-RunType $S.Run
    $roamed = [bool]($S.LastOkBssid -and $endSample.Bssid -and ($S.LastOkBssid -ne $endSample.Bssid))
    $vpnChanged = $false; $vpnSeen = $endSample.Vpn
    foreach ($x in $S.Run) { if ($x.Vpn -ne $S.LastOkVpn) { $vpnChanged = $true }; if ($x.Vpn) { $vpnSeen = $x.Vpn } }
    if ($endSample.Vpn -ne $S.LastOkVpn) { $vpnChanged = $true }
    $linkEv = Get-LinkEvent $S.RunStart $endSample.Time
    $notes = @()
    if ($vpnChanged) { $notes += 'VPN changed state' }
    if ($linkEv) { $notes += 'Windows logged a link drop' }
    if ($wifiOff) { $notes += 'Wi-Fi disconnected' }
    if ($roamed)  { $notes += 'switched access point' }
    if ($null -ne $minSig) { $notes += "signal $minSig%" }
    $d = [pscustomobject]@{
        Start = $S.RunStart; End = $endSample.Time
        Seconds = ($endSample.Time - $S.RunStart).TotalSeconds
        Type = $type; WifiOff = $wifiOff; Roamed = $roamed; MinSignal = $minSig
        VpnChanged = $vpnChanged; Vpn = $vpnSeen; LinkEvent = $linkEv; Stalled = $false
        Notes = ($notes -join ', ')
    }
    $S.Drops.Add($d)
    if ($linkEv) { Add-Event $endSample.Time ('Event log: ' + $linkEv) }
    $msg = 'Back online after {0} ({1}){2}' -f (Format-Dur $d.Seconds), $type, $(if ($d.Notes) { '. ' + $d.Notes } else { '' })
    Add-Event $endSample.Time $msg
    Send-Notice 'Back online' ('Down for {0}. Type: {1}.' -f (Format-Dur $d.Seconds), $type) 'Info'
    try {
        Add-Content -Path (Join-Path $LogDir 'dropouts.txt') -Value ('{0}  to  {1}   {2,-8} {3,-8} {4}' -f $d.Start.ToString('yyyy-MM-dd HH:mm:ss'), $d.End.ToString('HH:mm:ss'), (Format-Dur $d.Seconds), $type, $d.Notes)
    } catch {}
}

function Test-Spike($smp) {
    $modemLimit = if ($NetInfo.IsWifi) { 100 } else { 10 }
    $txt = @()
    if ($null -ne $smp.GwMs -and $smp.GwMs -ge $modemLimit) { $txt += ('router {0} ms (normally under {1} ms)' -f $smp.GwMs, $(if ($NetInfo.IsWifi) { 20 } else { 1 })) }
    if ($null -ne $smp.NetMs -and $smp.NetMs -ge 150) { $txt += ('internet {0} ms' -f $smp.NetMs) }
    if ($txt.Count) {
        $S.Spikes.Add([pscustomobject]@{ Time = $smp.Time; Text = ($txt -join ', ') })
        Add-Event $smp.Time ('Spike: ' + ($txt -join ', '))
    }
}

function Add-Gap([datetime]$from, [datetime]$to) {
    $secs = ($to - $from).TotalSeconds
    if ($secs -ge $SleepSeconds) {
        Add-Event $to ('No checks for {0}. The PC was probably asleep or very busy, so this is not counted.' -f (Format-Dur $secs))
        return
    }
    $S.Gaps.Add([pscustomobject]@{ Start = $from; End = $to })
    $linkEv = Get-LinkEvent $from $to
    $notes = @("checks stalled for $(Format-Dur $secs), Windows' network stack was likely resetting")
    if ($linkEv) { $notes += 'Windows logged a link drop' }
    $d = [pscustomobject]@{
        Start = $from; End = $to; Seconds = $secs; Type = 'PC link'
        WifiOff = $false; Roamed = $false; MinSignal = $null; VpnChanged = $false; Vpn = $null; LinkEvent = $linkEv; Stalled = $true
        Notes = ($notes -join ', ')
    }
    $S.Drops.Add($d)
    Add-Event $from ('DROPPED   No checks could run for {0} (PC network stack stalled)' -f (Format-Dur $secs))
    Add-Event $to ('Back online after {0} (PC link, checks stalled)' -f (Format-Dur $secs))
    if ($linkEv) { Add-Event $to ('Event log: ' + $linkEv) }
    try { Add-Content -Path (Join-Path $LogDir 'dropouts.txt') -Value ('{0}  to  {1}   {2,-8} {3,-8} {4}' -f $from.ToString('yyyy-MM-dd HH:mm:ss'), $to.ToString('HH:mm:ss'), (Format-Dur $secs), 'PC link', $d.Notes) } catch {}
}

# Checks made while "Try to fix my internet" runs are expected to fail, so they don't count
function Test-Quiet([datetime]$t) { [bool]($S.QuietFrom -and $t -ge $S.QuietFrom -and $t -lt $S.QuietUntil) }

function Process-Sample($smp) {
    $quiet = Test-Quiet $smp.Time
    $smp | Add-Member -NotePropertyName Quiet -NotePropertyValue $quiet -Force
    if ($S.LastTime) {
        $gap = ($smp.Time - $S.LastTime).TotalSeconds
        if ($gap -ge $StallSeconds + 1 -and -not $quiet -and -not (Test-Quiet $S.LastTime)) { Add-Gap $S.LastTime.AddSeconds(1) $smp.Time }
    }
    $S.LastTime = $smp.Time
    $S.Samples.Add($smp)
    if ($smp.GwOk) { $S.ModemAnswers = $true }
    if ($quiet) {
        $S.QuietChecks++
        if ($S.Writer) { $S.Writer.WriteLine(('{0},{1},{2},{3},{4},{5},{6},{7},"{8}",{9}' -f $smp.Time.ToString('yyyy-MM-dd HH:mm:ss'), $smp.GwMs, $smp.NetMs, 'FIXING', $smp.Signal, $smp.WifiState, $smp.Bssid, $smp.Channel, $smp.Vpn, $smp.Via)) }
        if ($S.Run.Count -gt 0) { $S.Run.Clear(); $S.InDrop = $false }
        $S.StateSince = $smp.Time
        return
    }
    if ($smp.Via -eq 'tcp') { $S.TcpChecks++ }
    if ($smp.NetOk) { $S.OkChecks++ }
    if ($smp.Status -eq 'OK') { Test-Spike $smp }
    if ($S.Writer) {
        $S.Writer.WriteLine(('{0},{1},{2},{3},{4},{5},{6},{7},"{8}",{9}' -f $smp.Time.ToString('yyyy-MM-dd HH:mm:ss'), $smp.GwMs, $smp.NetMs, $smp.Status, $smp.Signal, $smp.WifiState, $smp.Bssid, $smp.Channel, $smp.Vpn, $smp.Via))
    }
    if ($smp.Status -eq 'OK') {
        if ($S.Run.Count -gt 0) {
            if ($S.InDrop) { Close-Drop $smp }
            else { $S.Blips++; Add-Event $smp.Time ('Blip: {0} lost (under {1}s, not counted as a dropout)' -f (Format-Dur ($smp.Time - $S.RunStart).TotalSeconds), $DropMinSeconds) }
            $S.Run.Clear(); $S.InDrop = $false; $S.StateSince = $smp.Time
        }
        if ($smp.Bssid) { $S.LastOkBssid = $smp.Bssid }
        $S.LastOkVpn = $smp.Vpn
    } else {
        if ($S.Run.Count -eq 0) { $S.RunStart = $smp.Time }
        $S.Run.Add($smp)
        if (-not $S.InDrop -and $S.Run.Count -ge $DropMinSeconds) {
            $S.InDrop = $true; $S.StateSince = $S.RunStart
            Add-Event $S.RunStart ('DROPPED   ' + (Describe-Status $smp.Status))
            Send-Notice 'Internet dropped' (Describe-Status $smp.Status) 'Warning'
        }
    }
}

# Follow the PC to a different network (laptop moved, cable plugged in, new router)
function Test-NetworkChange {
    if (((Get-Date) - $S.LastNetCheck).TotalSeconds -lt 15) { return }
    $S.LastNetCheck = Get-Date
    if ($S.InDrop -or $S.Run.Count -gt 0) { return }
    $sig = Get-NetSignature
    if ($sig -eq $S.NetSig) { return }
    $S.NetSig = $sig
    $new = Get-NetInfo
    if (-not $new.Gateway) { return }
    if ($new.Gateway -ne $NetInfo.Gateway -or $new.Adapter -ne $NetInfo.Adapter) {
        $script:NetInfo = $new
        $sync.Gateway = $new.Gateway; $sync.IsWifi = $new.IsWifi; $sync.AdapterName = $new.Adapter
        Start-ModemDetect
        Add-Event (Get-Date) ('Network changed: now on {0} ({1}), router {2}' -f $new.Adapter, $(if ($new.IsWifi) { 'Wi-Fi' } else { 'wired' }), $new.Gateway)
        Update-InfoLine
        if ($tabs.Selected -eq 'Adapter') { Update-AdapterTab }
    }
}

# ---------------- Results and diagnosis ----------------
function Get-P95($list) {
    if ($list.Count -eq 0) { return $null }
    $a = $list.ToArray(); [Array]::Sort($a)
    $a[[int][math]::Floor(0.95 * ($a.Count - 1))]
}

function Get-Stats {
    $gw = New-Object 'System.Collections.Generic.List[int]'
    $net = New-Object 'System.Collections.Generic.List[int]'
    $sigs = New-Object 'System.Collections.Generic.List[int]'
    $netFail = 0; $gwFail = 0; $realN = 0
    foreach ($x in $S.Samples) {
        if ($x.Quiet) { continue }
        $realN++
        if ($x.NetOk) { $net.Add($x.NetMs) } else { $netFail++ }
        if ($x.GwOk)  { $gw.Add($x.GwMs) }   else { $gwFail++ }
        if ($null -ne $x.Signal) { $sigs.Add($x.Signal) }
    }
    $drops = [object[]]($S.Drops.ToArray() | Sort-Object Start)
    if ($null -eq $drops) { $drops = @() }
    if ($S.InDrop -and $S.Run.Count -gt 0) {
        $last = $S.Run[$S.Run.Count - 1]
        $drops += [pscustomobject]@{ Start = $S.RunStart; End = $null; Seconds = ($last.Time - $S.RunStart).TotalSeconds
            Type = (Get-RunType $S.Run)
            WifiOff = $false; Roamed = $false; MinSignal = $null; VpnChanged = $false; Vpn = $last.Vpn; LinkEvent = $null; Stalled = $false; Notes = 'still down' }
    }
    $n = $S.Samples.Count
    $gaps = @()
    for ($i = 1; $i -lt $drops.Count; $i++) { $gaps += ($drops[$i].Start - $drops[$i-1].Start).TotalMinutes }
    $cv = $null; $gapMean = $null
    if ($gaps.Count -ge 2) {
        $gapMean = ($gaps | Measure-Object -Average).Average
        $sd = [math]::Sqrt((($gaps | ForEach-Object { ($_ - $gapMean) * ($_ - $gapMean) }) | Measure-Object -Sum).Sum / $gaps.Count)
        if ($gapMean -gt 0) { $cv = $sd / $gapMean }
    }
    $secs = @($drops | ForEach-Object { $_.Seconds })
    [pscustomobject]@{
        N = $n
        Start = $(if ($n) { $S.Samples[0].Time } else { $null })
        End   = $(if ($n) { $S.Samples[$n - 1].Time } else { $null })
        NetLossPct = $(if ($realN) { 100.0 * $netFail / $realN } else { 0 })
        GwLossPct  = $(if ($realN) { 100.0 * $gwFail / $realN } else { 0 })
        GwAvg  = $(if ($gw.Count)  { [math]::Round(($gw  | Measure-Object -Average).Average, 1) } else { $null })
        NetAvg = $(if ($net.Count) { [math]::Round(($net | Measure-Object -Average).Average, 1) } else { $null })
        GwP95 = Get-P95 $gw; NetP95 = Get-P95 $net
        SigAvg = $(if ($sigs.Count) { [int]($sigs | Measure-Object -Average).Average } else { $null })
        SigMin = $(if ($sigs.Count) { ($sigs | Measure-Object -Minimum).Minimum } else { $null })
        Drops = $drops
        DropCount = $drops.Count
        Local = @($drops | Where-Object { $_.Type -eq 'Local' }).Count
        Line  = @($drops | Where-Object { $_.Type -eq 'Line' }).Count
        Unknown = @($drops | Where-Object { $_.Type -eq 'Unknown' }).Count
        Adapter = @($drops | Where-Object { $_.Type -eq 'PC link' }).Count
        TotalDown = $(if ($secs.Count) { ($secs | Measure-Object -Sum).Sum } else { 0 })
        Longest   = $(if ($secs.Count) { ($secs | Measure-Object -Maximum).Maximum } else { 0 })
        AvgDrop   = $(if ($secs.Count) { ($secs | Measure-Object -Average).Average } else { 0 })
        WifiOff = @($drops | Where-Object { $_.WifiOff }).Count
        Roamed  = @($drops | Where-Object { $_.Roamed }).Count
        VpnChanged = @($drops | Where-Object { $_.VpnChanged }).Count
        VpnDuring  = @($drops | Where-Object { $_.Vpn }).Count
        LinkEvents = @($drops | Where-Object { $_.LinkEvent }).Count
        Stalls  = @($drops | Where-Object { $_.Stalled }).Count
        ModemSpikes = @($S.Spikes.ToArray() | Where-Object { $_.Text -match 'router' }).Count
        NetSpikes   = @($S.Spikes.ToArray() | Where-Object { $_.Text -match 'internet' }).Count
        Marks = @($S.Marks.ToArray())
        WeakDrops = @($drops | Where-Object { $null -ne $_.MinSignal -and $_.MinSignal -lt 50 }).Count
        GapMean = $gapMean; GapCV = $cv
        Blips = $S.Blips
        TcpShare = $(if ($n) { $S.TcpChecks / $n } else { 0 })
    }
}

function Get-AdapterReport {
    $r = [ordered]@{ Adapters = @(); Vpns = @(); Power = @(); TurnOff = 'Unknown'; DriverVersion = ''; DriverProvider = ''; DriverDate = $null }
    try {
        foreach ($a in (Get-NetAdapter -ErrorAction Stop | Sort-Object Name)) {
            if ($a.InterfaceDescription -match 'WAN Miniport|Bluetooth|Kernel Debug|Loopback') { continue }
            $type = if ($a.InterfaceDescription -match $VpnRegex) { 'VPN' }
                    elseif ($a.InterfaceDescription -match $VirtualRegex -or $a.Name -match $VirtualRegex) { 'Virtual' }
                    elseif ($a.PhysicalMediaType -match '802\.11|Wireless' -or $a.InterfaceDescription -match 'Wi-?Fi|Wireless') { 'Wi-Fi' }
                    elseif ($a.PhysicalMediaType -match '802\.3' -or $a.InterfaceDescription -match 'Ethernet|GbE|Giga|LAN') { 'Ethernet' }
                    else { 'Other' }
            $row = [pscustomobject]@{ Name = $a.Name; Description = $a.InterfaceDescription; Status = [string]$a.Status; Speed = $a.LinkSpeed; Type = $type; InUse = ($a.Name -eq $NetInfo.Adapter) }
            $r.Adapters += $row
            if ($type -eq 'VPN') { $r.Vpns += $row }
        }
    } catch {}
    try {
        foreach ($p in (Get-NetAdapterAdvancedProperty -Name $NetInfo.Adapter -ErrorAction Stop | Where-Object { $_.DisplayName -match $PowerRegex })) {
            # "EEE Max Support Speed" (Realtek) only sets the top speed EEE may use. It has no Off value
            # and does nothing once Energy-Efficient Ethernet is disabled, so it is never flagged.
            if ($p.DisplayName -match 'Max.*Speed|Support Speed') {
                $r.Power += [pscustomobject]@{ Setting = $p.DisplayName; Value = $p.DisplayValue; On = $false; Note = 'Leave as is' }
                continue
            }
            $on = -not ($p.DisplayValue -match '^(Disabled|Off|Disable|None)$')
            $r.Power += [pscustomobject]@{ Setting = $p.DisplayName; Value = $p.DisplayValue; On = $on; Note = $null }
        }
    } catch {}
    try { $r.TurnOff = [string](Get-NetAdapterPowerManagement -Name $NetInfo.Adapter -ErrorAction Stop).AllowComputerToTurnOffDevice } catch {}
    try {
        $na = Get-NetAdapter -Name $NetInfo.Adapter -ErrorAction Stop
        $r.DriverVersion = [string]$na.DriverVersionString; $r.DriverProvider = [string]$na.DriverProvider
        $dd = [datetime]::MinValue
        if ([datetime]::TryParse([string]$na.DriverDate, [ref]$dd)) { $r.DriverDate = $dd }
    } catch {}
    [pscustomobject]$r
}

$PcMaker = ''
try { $PcMaker = [string](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).Manufacturer } catch {}

# Where to get the newest driver for the adapter in use
function Get-DriverLink {
    $d = [string]$NetInfo.Description
    if ($d -match 'Realtek' -and $d -match 'PCIe|PCI-E|Family Controller|GbE' -and $d -notmatch 'USB|Wireless|Wi-?Fi|802\.11') {
        return @{ Url = 'https://www.realtek.com/Download/List?cate_id=584'; Where = "Realtek's driver page (pick the Win10/Win11 Auto Installation Program)" }
    }
    if ($d -match 'Intel.*Ethernet|Intel.*I2[12]\d|Intel.*Connection') {
        return @{ Url = 'https://www.intel.com/content/www/us/en/download/15084/intel-ethernet-adapter-complete-driver-pack.html'; Where = "Intel's Ethernet driver pack page" }
    }
    if ($d -match 'Intel|Killer') {
        return @{ Url = 'https://www.intel.com/content/www/us/en/support/detect.html'; Where = 'Intel Driver & Support Assistant (it finds the right driver for you)' }
    }
    switch -Regex ($PcMaker) {
        'Dell'   { return @{ Url = 'https://www.dell.com/support/home'; Where = 'Dell Support (use "Detect PC")' } }
        'Lenovo' { return @{ Url = 'https://pcsupport.lenovo.com'; Where = 'Lenovo Support (use "Detect product")' } }
        'HP|Hewlett' { return @{ Url = 'https://support.hp.com/drivers'; Where = 'HP Support (use "Let HP detect your product")' } }
    }
    $q = [uri]::EscapeDataString("$d driver download")
    return @{ Url = "https://www.bing.com/search?q=$q"; Where = 'a web search for your adapter''s driver' }
}
function Open-DriverPage {
    $link = Get-DriverLink
    try { Start-Process $link.Url } catch { [void][Windows.Forms.MessageBox]::Show("Couldn't open your browser. The driver page is:`r`n$($link.Url)", 'Internet Fixer AI', 'OK', 'Information') }
}

function Get-AdapterTips($rep) {
    $t = @()
    if ($rep.DriverDate -and $rep.DriverDate -lt (Get-Date).AddYears(-2)) {
        $t += ('Your network driver is from {0}. Newer drivers often fix dropouts. Click "Get the latest driver", or "Try to fix my internet for me" to check Windows Update.' -f $rep.DriverDate.ToString('MMMM yyyy'))
    }
    $onList = @($rep.Power | Where-Object { $_.On })
    if ($onList.Count -or $rep.TurnOff -eq 'Enabled') {
        $names = @($onList | ForEach-Object { '{0} ({1})' -f $_.Setting, $_.Value })
        if ($rep.TurnOff -eq 'Enabled') { $names += '"Allow the computer to turn off this device"' }
        $t += ('Power saving is switched on for your adapter: {0}. Click "Try to fix my internet for me" above, or set them to Disabled in Device Manager.' -f ($names -join ', '))
    }
    switch ($NetInfo.Kind) {
        'Realtek 2.5GbE' {
            $t += 'Your adapter is a Realtek 2.5GbE. These are known for short dropouts caused by Energy-Efficient Ethernet, Advanced EEE, Green Ethernet, Power Saving Mode and Gigabit Lite. Turn all of them off.'
            $t += 'Install the latest "2.5G Ethernet PCIe" driver from Realtek''s website or your PC maker. Windows Update drivers are often older.'
        }
        'Dock or USB adapter' {
            $t += 'You are connected through a dock or USB adapter. Docks are a common cause of short network drops.'
            $t += 'Update the dock firmware and drivers with your PC maker''s update tool (for example Dell Command Update or Lenovo Vantage), and turn off USB "Selective Suspend" if it is listed.'
            $t += 'To test, plug the cable straight into the laptop if it has its own network port, and run this again.'
        }
        'Intel I225/I226' {
            $t += 'Your adapter is an Intel I225 or I226. Some versions have a known link dropout issue. Update the driver from Intel and turn off Energy-Efficient Ethernet.'
        }
        'Wi-Fi' {
            $t += 'Untick "Allow the computer to turn off this device to save power" for the Wi-Fi adapter, and update its driver from the PC or adapter maker.'
        }
        default {
            $t += 'Turn off Energy-Efficient Ethernet and any power-saving options for the adapter, and update its driver from the PC or adapter maker.'
        }
    }
    if (-not $NetInfo.IsWifi) { $t += 'Swap the ethernet cable for a different one and try another port on the router.' }
    if ($rep.Vpns.Count) {
        $t += ('VPN software is installed ({0}). VPN clients can briefly cut all traffic when they reconnect or check the network. Quit them fully from the system tray for an hour to rule them out. On a work laptop, IT manages these.' -f (($rep.Vpns | ForEach-Object { $_.Description }) -join '; '))
    }
    $t
}

function Get-DiagnosisParts($st) {
    $cause = ''; $why = @(); $try = @()
    $mins = if ($st.N) { ($st.End - $st.Start).TotalMinutes } else { 0 }

    if ($st.N -lt 60) {
        return @{ Cause = 'Not enough data yet. Leave the monitor running for a few minutes, ideally through a time the dropouts usually happen.'; Why = @(); Try = @(); Ready = $false }
    }
    if (-not $NetInfo.Gateway) {
        $why += "Couldn't find your router's address, so this tool can't tell a Wi-Fi problem from a line problem. Every dropout is counted against the internet."
    } elseif (-not $S.ModemAnswers) {
        $why += "Your router doesn't answer pings, so this tool can't tell a Wi-Fi problem from a line problem. Every dropout is counted against the internet."
    }
    if ($st.TcpShare -gt 0.5) {
        $why += 'This network blocks pings to the internet, so internet checks use an HTTPS connection instead. Results are still valid, but latency figures are a little higher.'
    }

    if ($st.DropCount -eq 0) {
        if ($st.Blips -gt 0 -or $st.NetLossPct -gt 1) {
            $cause = 'No full dropouts yet, but there are short blips.'
            $why += ('{0} blip(s) under {1} seconds, and {2:N1}% of internet checks lost.' -f $st.Blips, $DropMinSeconds, $st.NetLossPct)
            $try += 'Keep it running through a time the dropouts usually happen.'
        } else {
            $cause = 'No dropouts recorded so far. The connection looks steady.'
            $try += 'Keep it running through a time the dropouts usually happen (overnight or the evening peak is ideal).'
        }
    } else {
        $why += ('{0} dropout(s) in {1}. Average {2}, longest {3}.' -f $st.DropCount, (Format-Dur ($mins * 60)), (Format-Dur $st.AvgDrop), (Format-Dur $st.Longest))
        $known = $st.Local + $st.Line + $st.Adapter
        if ($known -gt 0) {
            $why += ('PC link (Windows lost its network connection): {0}. Local (PC could not reach the router): {1}. Line (router fine, internet down): {2}.' -f $st.Adapter, $st.Local, $st.Line)
        }

        if ($known -gt 0 -and $st.Adapter / $known -ge 0.5) {
            $cause = "This PC's own network connection. During the dropouts Windows lost its network link altogether (ping shows 'General failure'), so the checks never left the PC. Your internet provider isn't the cause."
            if ($st.VpnChanged -gt 0) {
                $why += ('A VPN adapter connected, disconnected or reconnected during {0} of {1} dropout(s). That is very likely the cause.' -f $st.VpnChanged, $st.DropCount)
                $try += 'Quit the VPN clients fully (right-click their tray icons, then Exit) and run this for an hour. If the dropouts stop, the VPN is the cause. On a work laptop, take this result to IT.'
            }
            if ($st.LinkEvents -gt 0) {
                $why += ("Windows logged a network link drop from the adapter driver during {0} dropout(s), so the physical connection really went down: cable, port, dock or adapter power saving." -f $st.LinkEvents)
            }
            if ($NetInfo.IsWifi) { $why += 'The Wi-Fi adapter is dropping its connection to the router.' }
            else { $why += ("You're on ethernet through {0}, so it's the cable, a port, a dock, or the adapter and its driver." -f $(if ($NetInfo.Description) { $NetInfo.Description } else { 'your network adapter' })) }
            $try += Get-AdapterTips $script:AdapterRep
            $try += 'To confirm, open Event Viewer > Windows Logs > System and look for "link is disconnected" warnings at the dropout times.'
        } elseif ($known -gt 0 -and $st.Local / $known -ge 0.7) {
            $cause = "Between this PC and the router. During the dropouts this PC couldn't reach the router either, so the internet line isn't the culprit."
            if ($NetInfo.IsWifi) {
                if ($st.WifiOff -gt 0) {
                    $why += ("Windows showed the Wi-Fi as disconnected during {0} dropout(s), so the PC is losing the Wi-Fi link itself." -f $st.WifiOff)
                }
                if ($st.Roamed -gt 0) {
                    $why += ("The PC switched to a different access point during {0} dropout(s). A mesh system or extender is handing you over between units." -f $st.Roamed)
                    $try += 'In the router or mesh app, turn off band steering or "smart connect", or give the 2.4 GHz and 5 GHz networks different names and stick to one.'
                }
                if ($st.WeakDrops -gt 0 -or ($null -ne $st.SigMin -and $st.SigMin -lt 50)) {
                    $why += ('Wi-Fi signal dropped as low as {0}% (average {1}%). Under about 50% is weak.' -f $st.SigMin, $st.SigAvg)
                    $try += 'Move the PC closer to the router, or move the router or a mesh unit out of cupboards and away from walls and appliances.'
                } elseif ($null -ne $st.SigAvg) {
                    $why += ('Signal looked healthy (average {0}%), which points to interference or a setting rather than distance.' -f $st.SigAvg)
                }
                $try += 'Set the router to a fixed Wi-Fi channel instead of Auto (1, 6 or 11 on 2.4 GHz, or 36 to 48 on 5 GHz).'
                $try += 'In Device Manager, open your Wi-Fi adapter, Power Management tab, and untick "Allow the computer to turn off this device to save power".'
                $try += 'Update the Wi-Fi adapter driver from the PC or adapter maker.'
                $try += 'To confirm, run this again on an ethernet cable. If the dropouts stop, it is definitely the Wi-Fi.'
            } else {
                $try += Get-AdapterTips $script:AdapterRep
                $try += 'Check the router is not overheating, and power cycle it. If it keeps happening, the router itself may be failing.'
            }
        } elseif ($known -gt 0 -and $st.Line / $known -ge 0.7) {
            $cause = "The internet connection itself. The router stayed reachable but the internet didn't, so the fault is on the line, the router's internet (WAN) link, or your provider."
            if ($st.AvgDrop -ge 10 -and $st.AvgDrop -le 90) {
                $why += 'Dropouts of 10 to 90 seconds are typical of the router losing its line connection and reconnecting (a resync or PPP reconnect).'
            }
            $try += 'Open the router settings, find the system or event log, and look for "WAN down", "PPP" or "DSL retrain" entries at the dropout times.'
            $try += 'Power off the router and any separate box it plugs into (NBN box, fibre ONT or cable modem) for two minutes, then turn that box on first.'
            $try += 'Check the cable between the wall socket or network box and the router. On a phone-line (DSL, FTTN or FTTC) connection, remove any old phone filters or splitters.'
            $try += 'Ring your provider and ask for a line test and a "service dropout" fault. Use Copy report for ISP on this tab and send them the times.'
        } else {
            $cause = 'A mix of local and line dropouts.'
            $why += 'Some dropouts lost the router or the PC link as well, others only lost the internet.'
            $try += 'Fix the Wi-Fi side first because it is in your control (fixed channel, Wi-Fi power saving off, closer to the router), then see whether line dropouts remain.'
            $try += 'If line dropouts continue, check the router log and ring your provider with the report from this tab.'
        }

        if ($st.DropCount -ge 3 -and $null -ne $st.GapCV -and $st.GapCV -lt 0.25) {
            $why += ('Dropouts are regular, about every {0} minutes.' -f [int][math]::Round($st.GapMean))
            $try += 'Regular timing usually means something scheduled: a VPN client checking in, a DHCP lease renewal, the router rescanning Wi-Fi channels on Auto, a mesh re-optimising, or a backup or update on this PC. Check for those settings.'
        }
    }

    if ($st.Stalls -gt 0) {
        $why += ('{0} dropout(s) were found as gaps: no check could run at all, which happens when Windows is resetting the network adapter. These count as PC link dropouts.' -f $st.Stalls)
    }
    if ($st.ModemSpikes -gt 0 -and -not $NetInfo.IsWifi) {
        $why += ('Ping to the router jumped above 10 ms {0} time(s). On a cable it should always be under 1 ms, so these jumps usually mean the link just reset and reconnected.' -f $st.ModemSpikes)
    }
    $marks = @($st.Marks)
    if ($marks.Count) {
        $unseen = @($marks | Where-Object { -not $_.Seen })
        $why += ('You marked {0} dropout(s). The monitor saw a problem around {1} of them.' -f $marks.Count, ($marks.Count - $unseen.Count))
        if ($unseen.Count) {
            $why += ("For {0} of your marks, checks to the router and internet were fine the whole time. The connection was up, so those dropouts happened above the network: a VPN reconnecting, DNS, or the app or website's own servers." -f $unseen.Count)
            $try += 'For dropouts the monitor did not see, note which app froze (Teams, a game, a website). If it is always one app, the problem is that app or its servers. If it only happens with the VPN connected, it is the VPN.'
        }
    }
    if ($NetInfo.IsWifi -and $null -ne $st.GwP95 -and $st.GwP95 -gt 50) {
        $why += ('Ping to your own router is often slow (95% under {0} ms, good Wi-Fi is under about 10 ms). That points to Wi-Fi congestion or interference.' -f $st.GwP95)
    }
    if ($null -ne $st.NetP95 -and $st.NetP95 -gt 150 -and ($null -eq $st.GwP95 -or $st.GwP95 -lt 30)) {
        $why += ('Internet latency spikes (95% under {0} ms) while the router stays quick. That suggests congestion on the line or at the provider, often in the evening.' -f $st.NetP95)
    }

    @{ Cause = $cause; Why = $why; Try = $try; Ready = $true }
}

function Get-Diagnosis($st) {
    $d = Get-DiagnosisParts $st
    if (-not $d.Ready) { return 'Gathering data. Give it a few minutes, then check back here.' }
    $cause = $d.Cause; $why = @($d.Why); $try = @($d.Try)
    $out = "LIKELY CAUSE`r`n$cause`r`n"
    if ($why.Count) { $out += "`r`nWHY`r`n" + (($why | ForEach-Object { "- $_" }) -join "`r`n") + "`r`n" }
    if ($try.Count) {
        $i = 0
        $out += "`r`nWHAT TO TRY`r`n" + (($try | ForEach-Object { $i++; "$i. $_" }) -join "`r`n") + "`r`n"
    }
    $out += "`r`nThis is a best guess from the pattern of dropouts, not a certainty."
    $out
}

# ---------------- Modem / router identification ----------------
# Asks the modem over UPnP (most home modems answer with their make and model); falls back to its web page title.
$ModemDetect = {
    param($sync, [string]$gw)
    $result = $null
    try {
        $udp = New-Object Net.Sockets.UdpClient(0)
        $udp.Client.ReceiveTimeout = 1200
        $ep = New-Object Net.IPEndPoint([Net.IPAddress]::Parse('239.255.255.250'), 1900)
        foreach ($stType in @('urn:schemas-upnp-org:device:InternetGatewayDevice:1', 'upnp:rootdevice')) {
            $msg = "M-SEARCH * HTTP/1.1`r`nHOST: 239.255.255.250:1900`r`nMAN: `"ssdp:discover`"`r`nMX: 1`r`nST: $stType`r`n`r`n"
            $bytes = [Text.Encoding]::ASCII.GetBytes($msg)
            [void]$udp.Send($bytes, $bytes.Length, $ep)
        }
        $gwLocs = @(); $igdLocs = @()
        $deadline = (Get-Date).AddSeconds(3)
        while ((Get-Date) -lt $deadline) {
            $remote = New-Object Net.IPEndPoint([Net.IPAddress]::Any, 0)
            try { $data = $udp.Receive([ref]$remote) } catch { break }
            $txt = [Text.Encoding]::ASCII.GetString($data)
            if ($txt -match '(?im)^LOCATION:\s*(\S+)') {
                $loc = $Matches[1]
                if ($remote.Address.ToString() -eq $gw -and $gwLocs -notcontains $loc) { $gwLocs += $loc }
                elseif ($txt -match 'InternetGatewayDevice' -and $igdLocs -notcontains $loc) { $igdLocs += $loc }
            }
        }
        $udp.Close()
        foreach ($loc in @($gwLocs + $igdLocs)) {
            try {
                $req = [Net.HttpWebRequest]::Create($loc); $req.Timeout = 3000
                $resp = $req.GetResponse(); $sr = New-Object IO.StreamReader($resp.GetResponseStream()); $xt = $sr.ReadToEnd(); $resp.Close()
                [xml]$x = $xt
                $dev = $x.root.device
                $man = ([string]$dev.manufacturer).Trim(); $model = ([string]$dev.modelName).Trim(); $num = ([string]$dev.modelNumber).Trim(); $fn = ([string]$dev.friendlyName).Trim()
                if ($man -or $model) {
                    $name = $model
                    if ($man -and $name -notmatch [regex]::Escape(($man -split '\s')[0])) { $name = "$man $name".Trim() }
                    if ($num -and $name -notmatch [regex]::Escape($num)) { $name = "$name $num".Trim() }
                    if (-not $name) { $name = $fn }
                    $result = @{ Name = $name; Source = 'UPnP' }
                    break
                }
            } catch {}
        }
    } catch {}
    if (-not $result -and $gw) {
        try {
            $req = [Net.HttpWebRequest]::Create("http://$gw/"); $req.Timeout = 3000; $req.AllowAutoRedirect = $true
            $resp = $req.GetResponse(); $sr = New-Object IO.StreamReader($resp.GetResponseStream()); $html = $sr.ReadToEnd(); $resp.Close()
            if ($html -match '(?is)<title>\s*(.*?)\s*</title>') {
                $t = ($Matches[1] -replace '\s+', ' ').Trim()
                if ($t -and $t.Length -lt 70 -and $t -notmatch '^(log ?in|sign ?in|index|home|welcome|web ?ui|router|gateway|modem|loading|redirect|status)\.?$') { $result = @{ Name = $t; Source = 'web page' } }
            }
        } catch {}
    }
    $sync.Modem = $(if ($result) { $result } else { @{ Name = ''; Source = 'none' } })
}
function Start-ModemDetect {
    $sync.Modem = $null; $S.ModemApplied = $false
    try {
        $ps = [PowerShell]::Create()
        [void]$ps.AddScript($ModemDetect).AddArgument($sync).AddArgument([string]$NetInfo.Gateway)
        [void]$ps.BeginInvoke()
    } catch {}
}

# Settings remembered between runs (just the modem name you set, for now)
$SettingsPath = Join-Path $LogDir 'settings.json'
$Settings = @{ ModemOverride = '' }
try { if (Test-Path $SettingsPath) { $j = Get-Content $SettingsPath -Raw | ConvertFrom-Json; if ($j.ModemOverride) { $Settings.ModemOverride = [string]$j.ModemOverride } } } catch {}
function Save-Settings { try { ($Settings | ConvertTo-Json) | Set-Content -Path $SettingsPath -Encoding UTF8 } catch {} }
function Get-ModemText {
    if ($Settings.ModemOverride) { return $Settings.ModemOverride }
    if ($sync.Modem -and $sync.Modem.Name) { return $sync.Modem.Name }
    if ($sync.Modem) { return 'Not identified' }
    return 'Checking...'
}

# ---------------- Reports: email for the ISP, and a Word document ----------------
$TypeInfo = @{
    'Line'    = 'Router reachable, internet down (line or provider side)'
    'Local'   = "This PC couldn't reach the router (Wi-Fi or home network)"
    'PC link' = "This PC's own network connection dropped"
    'Unknown' = "Internet unreachable (router doesn't answer pings)"
}
function Get-ReportFacts($st) {
    $realChecks = [math]::Max(0, $S.Samples.Count - $S.QuietChecks)
    [pscustomobject]@{
        Computer   = $env:COMPUTERNAME
        Connection = $(if ($NetInfo.IsWifi) { 'Wi-Fi' } else { 'Wired (ethernet)' })
        Adapter    = $(if ($NetInfo.Description) { $NetInfo.Description } else { 'Unknown' })
        Router     = $(if ($NetInfo.Gateway) { $NetInfo.Gateway } else { 'Not found' })
        Modem      = (Get-ModemText)
        Internet   = $InternetLabel
        Period     = $(if ($st.N) { '{0} to {1} ({2})' -f $st.Start.ToString('d MMM yyyy h:mm tt'), $st.End.ToString('d MMM yyyy h:mm tt'), (Format-Dur ($st.End - $st.Start).TotalSeconds) } else { 'No checks yet' })
        Checks     = $realChecks
        Uptime     = $(if ($st.N) { [math]::Floor(10 * (100 - $st.NetLossPct)) / 10 } else { $null })
    }
}
function Format-DropWhen($d) {
    '{0} to {1}' -f $d.Start.ToString('d MMM yyyy h:mm:ss tt'), $(if ($d.End) { $d.End.ToString('h:mm:ss tt') } else { 'still down' })
}

# Plain-text email, ready to paste into a chat, web form or email
function Get-IspReport($st) {
    $f = Get-ReportFacts $st
    $L = @()
    $L += 'Subject: Internet dropouts on my service - fault report'
    $L += ''
    $L += 'Hi,'
    $L += ''
    if ($st.N) { $L += ("I'm having repeated internet dropouts. I monitored my connection from {0}, checking it every second." -f $f.Period) }
    else { $L += "I'm having repeated internet dropouts." }
    $L += ''
    $L += 'Summary'
    $L += ('- Dropouts: {0}' -f $st.DropCount)
    $L += ('- Total time without internet: {0}' -f (Format-Dur $st.TotalDown))
    $L += ('- Longest dropout: {0}' -f (Format-Dur $st.Longest))
    $L += ('- Internet checks lost: {0:N1}%' -f $st.NetLossPct)
    if ($st.Line -gt 0) { $L += ('- During {0} of the dropouts my router stayed reachable while the internet did not, so the fault is past my router, on the line or the provider side.' -f $st.Line) }
    $L += ''
    $L += 'Dropout times'
    if ($st.Drops.Count) { foreach ($d in $st.Drops) { $L += ('- {0} ({1}): {2}' -f (Format-DropWhen $d), (Format-Dur $d.Seconds), $TypeInfo[[string]$d.Type]) } }
    else { $L += '- None recorded yet.' }
    $L += ''
    $L += 'Could you please run a line test and check my service for faults at these times?'
    $L += ''
    $L += ('Test details: modem {3}, {0} connection, router address {1}, internet tested against {2}.' -f $f.Connection.ToLower(), $f.Router, $f.Internet, $f.Modem)
    $L += ''
    $L += 'Thanks,'
    $L -join "`r`n"
}

# The same email as formatted HTML (Outlook, Gmail and Word paste this with a proper table)
function Get-IspReportHtml($st) {
    $f = Get-ReportFacts $st
    $e = { param($t) [System.Net.WebUtility]::HtmlEncode([string]$t) }
    $font = "font-family:Calibri,'Segoe UI',Arial,sans-serif;font-size:11pt;color:#19212A"
    $h = "<div style=""$font"">"
    $h += '<p>Hi,</p>'
    if ($st.N) { $h += ('<p>I''m having repeated internet dropouts. I monitored my connection from {0}, checking it every second.</p>' -f (& $e $f.Period)) }
    else { $h += '<p>I''m having repeated internet dropouts.</p>' }
    $h += '<p style="margin-bottom:4px"><b>Summary</b></p><ul style="margin-top:0">'
    $h += ('<li>Dropouts: <b>{0}</b></li>' -f $st.DropCount)
    $h += ('<li>Total time without internet: <b>{0}</b></li>' -f (Format-Dur $st.TotalDown))
    $h += ('<li>Longest dropout: <b>{0}</b></li>' -f (Format-Dur $st.Longest))
    $h += ('<li>Internet checks lost: <b>{0:N1}%</b></li>' -f $st.NetLossPct)
    if ($st.Line -gt 0) { $h += ('<li>During <b>{0}</b> of the dropouts my router stayed reachable while the internet did not, so the fault is past my router, on the line or the provider side.</li>' -f $st.Line) }
    $h += '</ul>'
    $h += '<p style="margin-bottom:4px"><b>Dropout times</b></p>'
    if ($st.Drops.Count) {
        $th = 'style="' + $font + ';text-align:left;padding:5px 10px;background:#E4F3F1;border-bottom:1px solid #9FCFC9;font-weight:bold;color:#007A70"'
        $td = 'style="' + $font + ';padding:5px 10px;border-bottom:1px solid #E2E6EB"'
        $h += '<table style="border-collapse:collapse;' + $font + '"><tr>'
        foreach ($colName in @('Started', 'Ended', 'Length', 'What happened')) { $h += "<th $th>$colName</th>" }
        $h += '</tr>'
        foreach ($d in $st.Drops) {
            $h += '<tr>'
            $h += "<td $td>" + (& $e $d.Start.ToString('d MMM yyyy h:mm:ss tt')) + '</td>'
            $h += "<td $td>" + (& $e $(if ($d.End) { $d.End.ToString('h:mm:ss tt') } else { 'still down' })) + '</td>'
            $h += "<td $td>" + (& $e (Format-Dur $d.Seconds)) + '</td>'
            $h += "<td $td>" + (& $e $TypeInfo[[string]$d.Type]) + '</td>'
            $h += '</tr>'
        }
        $h += '</table>'
    } else { $h += '<p>None recorded yet.</p>' }
    $h += '<p>Could you please run a line test and check my service for faults at these times?</p>'
    $h += ('<p style="color:#64707D;font-size:9.5pt">Test details: modem {3}, {0} connection, router address {1}, internet tested against {2}.</p>' -f (& $e $f.Connection.ToLower()), (& $e $f.Router), (& $e $f.Internet), (& $e $f.Modem))
    $h += '<p>Thanks,</p></div>'
    $h
}

# Put both versions on the clipboard; whatever you paste into picks the best one
function Set-ClipboardReport([string]$text, [string]$html) {
    $frag = "<html><body><!--StartFragment-->$html<!--EndFragment--></body></html>"
    $tmpl = "Version:0.9`r`nStartHTML:{0:D10}`r`nEndHTML:{1:D10}`r`nStartFragment:{2:D10}`r`nEndFragment:{3:D10}`r`n"
    $hl = ($tmpl -f 0, 0, 0, 0).Length
    $enc = [Text.Encoding]::UTF8
    $sf = $hl + $enc.GetByteCount($frag.Substring(0, $frag.IndexOf('<!--StartFragment-->') + 20))
    $ef = $hl + $enc.GetByteCount($frag.Substring(0, $frag.IndexOf('<!--EndFragment-->')))
    $eh = $hl + $enc.GetByteCount($frag)
    $do = New-Object Windows.Forms.DataObject
    $do.SetData([Windows.Forms.DataFormats]::Html, (($tmpl -f $hl, $eh, $sf, $ef) + $frag))
    $do.SetData([Windows.Forms.DataFormats]::UnicodeText, $text)
    [Windows.Forms.Clipboard]::SetDataObject($do, $true)
}

# ---- Word document (.docx), built directly so Word doesn't need to be installed to make it ----
function New-WordReport($st, $parts, [string]$path) {
    $f = Get-ReportFacts $st
    $x = { param($t) [System.Security.SecurityElement]::Escape([string]$t) }
    $teal = '007A70'; $ink = '19212A'; $muted = '64707D'; $line = 'D5DBE1'; $tint = 'E4F3F1'
    $usable = 9638   # A4 width minus 2 cm margins, in twentieths of a point

    function Run([string]$t, [switch]$b, [string]$color, [int]$sz) {
        $pr = ''
        if ($b) { $pr += '<w:b/>' }
        if ($color) { $pr += "<w:color w:val=""$color""/>" }
        if ($sz) { $pr += "<w:sz w:val=""$sz""/><w:szCs w:val=""$sz""/>" }
        '<w:r>' + $(if ($pr) { "<w:rPr>$pr</w:rPr>" } else { '' }) + '<w:t xml:space="preserve">' + (& $x $t) + '</w:t></w:r>'
    }
    function Para([string]$runs, [string]$style, [string]$extra = '') {
        '<w:p><w:pPr>' + $(if ($style) { "<w:pStyle w:val=""$style""/>" } else { '' }) + $extra + '</w:pPr>' + $runs + '</w:p>'
    }
    function ListItem([string]$marker, [string]$t) {
        $m = '<w:r><w:t xml:space="preserve">' + (& $x $marker) + '</w:t></w:r><w:r><w:tab/></w:r>'
        Para ($m + $(if ($t.StartsWith('[')) { Run $t -color 'A0A8B0' } else { Run $t })) '' '<w:tabs><w:tab w:val="left" w:pos="360"/></w:tabs><w:spacing w:after="80"/><w:ind w:left="360" w:hanging="360"/>'
    }
    function Cell([string]$t, [int]$w, [switch]$head, [switch]$b, [string]$color) {
        $shd = if ($head) { "<w:shd w:val=""clear"" w:color=""auto"" w:fill=""$tint""/>" } else { '' }
        $r = if ($head) { Run $t -b -color $teal -sz 18 } elseif ($b) { Run $t -b -color $color } else { Run $t -color $color }
        "<w:tc><w:tcPr><w:tcW w:w=""$w"" w:type=""dxa""/>$shd<w:tcMar><w:top w:w=""70"" w:type=""dxa""/><w:bottom w:w=""70"" w:type=""dxa""/></w:tcMar></w:tcPr><w:p><w:pPr><w:spacing w:after=""0""/></w:pPr>$r</w:p></w:tc>"
    }
    function Table([int[]]$widths, [object[]]$header, [object[]]$rows, [int]$boldCol = -1, [int]$placeholderCol = -1, [switch]$tall) {
        $t = '<w:tbl><w:tblPr><w:tblW w:w="' + ($widths | Measure-Object -Sum).Sum + '" w:type="dxa"/><w:tblLayout w:type="fixed"/>'
        $t += "<w:tblBorders><w:top w:val=""single"" w:sz=""8"" w:color=""$teal""/><w:bottom w:val=""single"" w:sz=""4"" w:color=""$line""/><w:insideH w:val=""single"" w:sz=""4"" w:color=""$line""/></w:tblBorders>"
        $t += '<w:tblCellMar><w:left w:w="100" w:type="dxa"/><w:right w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr><w:tblGrid>'
        foreach ($w in $widths) { $t += "<w:gridCol w:w=""$w""/>" }
        $t += '</w:tblGrid>'
        if ($header) {
            $t += '<w:tr><w:trPr><w:tblHeader/></w:trPr>'
            for ($i = 0; $i -lt $header.Count; $i++) { $t += Cell (([string]$header[$i]).ToUpper()) $widths[$i] -head }
            $t += '</w:tr>'
        }
        foreach ($row in $rows) {
            $t += '<w:tr><w:trPr><w:cantSplit/>' + $(if ($tall) { '<w:trHeight w:val="560"/>' } else { '' }) + '</w:trPr>'
            for ($i = 0; $i -lt $widths.Count; $i++) {
                $val = [string]$row.Cells[$i]
                if ($i -eq $placeholderCol -and $val.StartsWith('[')) { $t += Cell $val $widths[$i] -color 'A0A8B0' }
                elseif ($i -eq $placeholderCol) { $t += Cell $val $widths[$i] -b -color $ink }
                elseif ($i -eq $boldCol) { $t += Cell $val $widths[$i] -b -color $(if ($row.Color) { $row.Color } else { $ink }) }
                else { $t += Cell $val $widths[$i] -color $(if ($i -eq 0 -and $boldCol -lt 0 -and $row.Color) { $row.Color } elseif ($i -eq 0 -and -not $header) { $muted } else { '' }) }
            }
            $t += '</w:tr>'
        }
        $t + '</w:tbl>' + (Para '' '' '<w:spacing w:after="0"/>')
    }
    function Row([object[]]$cells, [string]$color) { [pscustomobject]@{ Cells = $cells; Color = $color } }

    $now = Get-Date
    $ref = 'IFA-' + $now.ToString('yyyyMMdd-HHmm')
    $b = New-Object System.Text.StringBuilder
    function Add([string]$xml) { [void]$b.Append($xml) }
    function Heading([string]$t) { Add (Para (Run $t) 'Heading1') }
    function Body([string]$t) { Add (Para (Run $t) '' '<w:jc w:val="both"/>') }
    function Bullet([string]$t) { Add (ListItem ([string][char]0x2022) $t) }

    $lineDrops = [int]$st.Line
    $homeDrops = [int]$st.Local + [int]$st.Adapter
    $unknown = [int]$st.Unknown
    $hasData = [bool]$st.N
    $duration = $(if ($hasData) { Format-Dur ($st.End - $st.Start).TotalSeconds } else { '-' })
    $w2 = @(3200, ($usable - 3200))
    $sec = 0
    function Next([string]$t) { $script:sec++; Heading ('{0}.  {1}' -f $script:sec, $t) }

    # ---- title block ----
    Add (Para (Run 'INTERNET SERVICE INTERRUPTION REPORT' -b -color $teal -sz 18) 'Kicker')
    Add (Para (Run 'Record of internet service interruptions') 'Title')
    Add (Para (Run ('Reference {0}   |   Generated {1}' -f $ref, $now.ToString('d MMMM yyyy, h:mm tt'))) 'Subtitle')

    $details = @(
        (Row @('Monitoring started', $(if ($hasData) { $st.Start.ToString('dddd d MMMM yyyy, h:mm:ss tt') } else { '-' })) ''),
        (Row @('Monitoring ended', $(if ($hasData) { $st.End.ToString('dddd d MMMM yyyy, h:mm:ss tt') } else { '-' })) ''),
        (Row @('Monitoring duration', $duration) ''),
        (Row @('Modem / router', $f.Modem) ''),
        (Row @('Router address', $f.Router) ''),
        (Row @('Connection to router', $f.Connection) ''),
        (Row @('Network adapter', $f.Adapter) ''),
        (Row @('Internet test hosts', '8.8.8.8 (Google Public DNS), 1.1.1.1 (Cloudflare)') ''),
        (Row @('Time zone', [TimeZoneInfo]::Local.DisplayName) '')
    )
    Add (Table $w2 $null $details)

    # ---- summary ----
    $script:sec = 0
    Next 'Summary'
    $sum = @(
        (Row @('Connectivity checks', ('{0:N0} (one per second)' -f $f.Checks)) ''),
        (Row @('Service availability', $(if ($null -ne $f.Uptime) { '{0:0.0}%' -f $f.Uptime } else { '-' })) ''),
        (Row @('Interruptions (3 seconds or longer)', "$($st.DropCount)") ''),
        (Row @('Total time without service', (Format-Dur $st.TotalDown)) ''),
        (Row @('Longest interruption', (Format-Dur $st.Longest)) ''),
        (Row @('Average interruption', $(if ($st.DropCount) { Format-Dur $st.AvgDrop } else { '-' })) ''),
        (Row @('Interruptions with router reachable', "$lineDrops") $(if ($lineDrops) { 'CA5C00' } else { '' })),
        (Row @('Interruptions with router not reachable', "$homeDrops") ''),
        (Row @('Short losses under 3 seconds', "$($st.Blips)") '')
    )
    if ($unknown) { $sum += (Row @('Interruptions not classified', "$unknown") '') }
    Add (Table @(5400, ($usable - 5400)) @('Measure', 'Result') $sum 1)

    # ---- observations (facts only) ----
    Next 'Observations'
    if (-not $hasData -or $st.N -lt 60) {
        Bullet 'Monitoring data covers less than one minute.'
    } elseif ($st.DropCount -eq 0) {
        Bullet ('No interruptions of 3 seconds or longer were recorded in {0} of monitoring.' -f $duration)
        if ($st.Blips) { Bullet ('{0} short loss(es) of under 3 seconds were recorded.' -f $st.Blips) }
    } else {
        Bullet ('{0} interruption(s) were recorded in {1} of monitoring, totalling {2}.' -f $st.DropCount, $duration, (Format-Dur $st.TotalDown))
        if ($lineDrops) { Bullet ('In {0} of these, the router at {1} continued to respond while neither internet test host responded.' -f $lineDrops, $f.Router) }
        if ($homeDrops) { Bullet ('In {0} of these, the router did not respond from the test computer.' -f $homeDrops) }
        if ($unknown) { Bullet ('{0} could not be classified because the router does not respond to tests.' -f $unknown) }
        if ($st.Blips) { Bullet ('{0} further short loss(es) of under 3 seconds were recorded and are not counted above.' -f $st.Blips) }
    }

    # ---- record ----
    Next 'Record of interruptions'
    if ($st.Drops.Count) {
        $rows = @(); $i = 0
        foreach ($d in $st.Drops) {
            $i++
            $cl = switch ([string]$d.Type) { 'Line' { 'Router reachable' } 'Local' { 'Router not reachable' } 'PC link' { 'Router not reachable' } default { 'Not classified' } }
            $col = if ([string]$d.Type -eq 'Line') { 'CA5C00' } else { $muted }
            $rows += (Row @("$i", $d.Start.ToString('ddd d MMM yyyy'), $d.Start.ToString('h:mm:ss tt'), $(if ($d.End) { $d.End.ToString('h:mm:ss tt') } else { 'ongoing' }), (Format-Dur $d.Seconds), $cl) $col)
        }
        Add (Table @(650, 2050, 1450, 1450, 1150, ($usable - 6750)) @('No.', 'Date', 'Start', 'End', 'Duration', 'Router') $rows 5)
    } else {
        Body 'No interruptions were recorded.'
    }

    # ---- changes during monitoring (only when something was actually done) ----
    $fixes = @($S.FixHistory | Where-Object { $_ })
    if ($fixes.Count) {
        Next 'Changes made during monitoring'
        $fr = @(); foreach ($fx in $fixes) { $fr += (Row @($fx.Time.ToString('d MMM yyyy h:mm tt'), ($fx.Text -replace '^Ran Internet Fixer AI''s automatic fix\. ', '')) '') }
        Add (Table @(2600, ($usable - 2600)) @('Time', 'Change on the test computer') $fr)
    }

    # ---- response times ----
    Next 'Response times'
    $app = @(
        (Row @('Internet: average', (Format-Ms $st.NetAvg)) ''),
        (Row @('Internet: 95% of checks under', (Format-Ms $st.NetP95)) ''),
        (Row @('Internet: checks lost', ('{0:N1}%' -f $st.NetLossPct)) ''),
        (Row @('Router: average', (Format-Ms $st.GwAvg)) ''),
        (Row @('Router: 95% of checks under', (Format-Ms $st.GwP95)) ''),
        (Row @('Router: checks lost', $(if (-not $NetInfo.Gateway) { 'Router not found' } elseif ($S.ModemAnswers) { '{0:N1}%' -f $st.GwLossPct } else { 'Router does not respond to tests' })) '')
    )
    if ($NetInfo.IsWifi) { $app += (Row @('Wi-Fi signal: average / lowest', ('{0} / {1}' -f $(if ($null -ne $st.SigAvg) { "$($st.SigAvg)%" } else { 'n/a' }), $(if ($null -ne $st.SigMin) { "$($st.SigMin)%" } else { 'n/a' }))) '') }
    Add (Table @(5400, ($usable - 5400)) @('Measure', 'Result') $app 1)

    # ---- method ----
    Next 'Test method'
    Body ('Connectivity was tested once per second from the test computer to the router ({0}) and to two internet hosts, 8.8.8.8 and 1.1.1.1. Where tests to these hosts are blocked, an HTTPS connection to 1.1.1.1 is used. An interruption is recorded when neither internet host responds for 3 or more consecutive seconds. Each interruption is classified by whether the router continued to respond during it. Every check is logged.' -f $f.Router)

    $sect = '<w:sectPr><w:footerReference w:type="default" r:id="rIdFooter"/><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="567" w:footer="567" w:gutter="0"/></w:sectPr>'
    $ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"'
    $document = "<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?><w:document $ns><w:body>" + $b.ToString() + $sect + '</w:body></w:document>'

    $styles = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="Calibri" w:cs="Calibri"/><w:color w:val="$ink"/><w:sz w:val="21"/><w:szCs w:val="21"/><w:lang w:val="en-AU"/></w:rPr></w:rPrDefault>
<w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>
<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>
<w:style w:type="paragraph" w:styleId="Kicker"><w:name w:val="Kicker"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="40"/></w:pPr><w:rPr><w:spacing w:val="20"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:spacing w:after="60"/></w:pPr><w:rPr><w:rFonts w:ascii="Calibri Light" w:hAnsi="Calibri Light"/><w:color w:val="13202E"/><w:sz w:val="44"/><w:szCs w:val="44"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Subtitle"><w:name w:val="Subtitle"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="12" w:space="10" w:color="$teal"/></w:pBdr><w:spacing w:after="240"/></w:pPr><w:rPr><w:color w:val="$muted"/><w:sz w:val="20"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before="320" w:after="100"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:color w:val="$teal"/><w:sz w:val="28"/><w:szCs w:val="28"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before="180" w:after="60"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:color w:val="13202E"/><w:sz w:val="23"/><w:szCs w:val="23"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Footer"><w:name w:val="footer"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="0"/></w:pPr><w:rPr><w:color w:val="$muted"/><w:sz w:val="16"/></w:rPr></w:style>
</w:styles>
"@
    $footer = "<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?><w:ftr $ns><w:p><w:pPr><w:pStyle w:val=""Footer""/><w:tabs><w:tab w:val=""right"" w:pos=""$usable""/></w:tabs></w:pPr>" +
        (Run ('Internet Service Interruption Report  |  Ref ' + $ref)) + '<w:r><w:tab/></w:r>' + (Run 'Page ') +
        '<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>' +
        (Run ' of ') +
        '<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> NUMPAGES </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>' +
        '</w:p></w:ftr>'
    $types = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>'
    $rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>'
    $docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rIdFooter" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/></Relationships>'
    $iso = $now.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $core = "<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?><cp:coreProperties xmlns:cp=""http://schemas.openxmlformats.org/package/2006/metadata/core-properties"" xmlns:dc=""http://purl.org/dc/elements/1.1/"" xmlns:dcterms=""http://purl.org/dc/terms/"" xmlns:xsi=""http://www.w3.org/2001/XMLSchema-instance""><dc:title>Internet Service Interruption Report</dc:title><dc:creator>Internet Fixer AI</dc:creator><dcterms:created xsi:type=""dcterms:W3CDTF"">$iso</dcterms:created><dcterms:modified xsi:type=""dcterms:W3CDTF"">$iso</dcterms:modified></cp:coreProperties>"

    Add-Type -AssemblyName System.IO.Compression
    $fs = [IO.File]::Open($path, [IO.FileMode]::Create)
    $zip = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
    $utf8 = New-Object Text.UTF8Encoding($false)
    foreach ($part in @(@('[Content_Types].xml', $types), @('_rels/.rels', $rels), @('word/document.xml', $document), @('word/styles.xml', $styles),
                        @('word/footer1.xml', $footer), @('word/_rels/document.xml.rels', $docRels), @('docProps/core.xml', $core))) {
        $entry = $zip.CreateEntry($part[0])
        $sw = New-Object IO.StreamWriter($entry.Open(), $utf8)
        $sw.Write($part[1]); $sw.Close()
    }
    $zip.Dispose(); $fs.Close()
}

# =====================================================================
# Window
# =====================================================================
$fBody      = New-Font 9.75
$fBodyBold  = New-Font 9.75 'Bold'
$fSmall     = New-Font 8.5
$fSmallBold = New-Font 8.5 'Bold'
$fLabel     = New-Font 7.75 'Bold'
$fSection   = New-Font 10.5 'Bold' $HeadFace
$fTitle     = New-Font 14 'Regular' $HeadFace
$fTileValue = New-Font 19 'Regular' $HeadFace
$fStat      = New-Font 15 'Regular' $HeadFace
$fLaneValue = New-Font 17 'Regular' $HeadFace
$fButton    = New-Font 9.25 'Bold'

$penBorder  = New-Object Drawing.Pen($C.Border, 1)
$penRow     = New-Object Drawing.Pen($C.Grid, 1)
$brSurface  = New-Object Drawing.SolidBrush($C.Surface)
$tfCell     = [Windows.Forms.TextFormatFlags]'VerticalCenter, Left, EndEllipsis, SingleLine, NoPrefix'
$tfCenter   = [Windows.Forms.TextFormatFlags]'VerticalCenter, HorizontalCenter, SingleLine, NoPrefix'

function Set-DoubleBuffer($ctl) {
    try { $ctl.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'NonPublic,Instance').SetValue($ctl, $true, $null) } catch {}
}

function New-RoundPath([single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $dd = [single]([math]::Min($r * 2, [math]::Min($w, $h)))
    if ($dd -le 1) { $p.AddRectangle((New-Object Drawing.RectangleF($x, $y, $w, $h))); return $p }
    $p.AddArc($x, $y, $dd, $dd, 180, 90)
    $p.AddArc(($x + $w - $dd), $y, $dd, $dd, 270, 90)
    $p.AddArc(($x + $w - $dd), ($y + $h - $dd), $dd, $dd, 0, 90)
    $p.AddArc($x, ($y + $h - $dd), $dd, $dd, 90, 90)
    $p.CloseFigure()
    $p
}

# App icon: a teal rounded square with a white pulse line
function New-AppBitmap([int]$size) {
    $bmp = New-Object Drawing.Bitmap($size, $size)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $path = New-RoundPath 0 0 ($size - 1) ($size - 1) ($size * 0.24)
    $bg = New-Object Drawing.SolidBrush($C.Accent); $g.FillPath($bg, $path)
    $pen = New-Object Drawing.Pen([Drawing.Color]::White, [single]([math]::Max(1.5, $size * 0.085)))
    $pen.LineJoin = 'Round'; $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
    $sz = [single]$size
    $pts = [Drawing.PointF[]]@(
        (New-Object Drawing.PointF(($sz * 0.16), ($sz * 0.55))), (New-Object Drawing.PointF(($sz * 0.36), ($sz * 0.55))),
        (New-Object Drawing.PointF(($sz * 0.46), ($sz * 0.28))), (New-Object Drawing.PointF(($sz * 0.58), ($sz * 0.74))),
        (New-Object Drawing.PointF(($sz * 0.67), ($sz * 0.48))), (New-Object Drawing.PointF(($sz * 0.84), ($sz * 0.48))))
    $g.DrawLines($pen, $pts)
    $pen.Dispose(); $bg.Dispose(); $g.Dispose()
    $bmp
}

# White card with a hairline border
function New-Card([int]$pad = 1) {
    $p = New-Object Windows.Forms.Panel
    $p.Dock = 'Fill'; $p.BackColor = $C.Surface
    $p.Padding = New-Object Windows.Forms.Padding([math]::Max(1, (D $pad)))
    $p.Margin = New-Object Windows.Forms.Padding(0, 0, (D 12), (D 12))
    $p.Add_Paint({ param($src, $e) $e.Graphics.DrawRectangle($penBorder, 0, 0, $src.ClientSize.Width - 1, $src.ClientSize.Height - 1) })
    $p.Add_Resize({ $this.Invalidate() })
    Set-DoubleBuffer $p
    $p
}
function New-CardWith($inner, [int]$pad = 16) {
    $card = New-Card $pad
    $inner.Dock = 'Fill'
    $card.Controls.Add($inner)
    $card
}

$Recheck = @{ Active = $false; Angle = 0; Start = $null; Ran = $false; Done = $false }

# Rounded button drawn by hand (Label based so it can be anti-aliased)
function New-Button([string]$text, [string]$kind = 'normal', $onColor = $null) {
    $b = New-Object Windows.Forms.Label
    $b.Text = $text; $b.Font = $fButton; $b.AutoSize = $false; $b.Cursor = [Windows.Forms.Cursors]::Hand
    $tw = [Windows.Forms.TextRenderer]::MeasureText($text, $fButton).Width
    $b.Size = New-Object Drawing.Size([math]::Max((D 84), $tw + (D 32)), (D 34))
    $b.Margin = New-Object Windows.Forms.Padding(0, (D 4), (D 8), (D 4))
    $b.BackColor = $(if ($onColor) { $onColor } else { $C.Bg })
    $b.Tag = @{ Kind = $kind; Hover = $false; Busy = $false; Done = $false }
    $b.Add_Paint({
        param($src, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.Clear($src.BackColor)
        $st = $src.Tag
        if (-not $src.Enabled) { $fill = $C.Hover; $fg = $C.Grey; $line = $C.Border }
        elseif ($st.Kind -eq 'header') { $fill = $(if ($st.Hover) { $C.HeaderHi } else { $C.Header }); $fg = [Drawing.Color]::White; $line = $C.HeaderLine }
        elseif ($st.Kind -eq 'primary') { $fill = $(if ($st.Hover) { $C.AccentHi } else { $C.Accent }); $fg = [Drawing.Color]::White; $line = $null }
        else { $fill = $(if ($st.Hover) { $C.Hover } else { $C.Surface }); $fg = $C.Ink; $line = $C.Border }
        $path = New-RoundPath 0.5 0.5 ($src.Width - 2) ($src.Height - 2) (D 8)
        $br = New-Object Drawing.SolidBrush($fill); $g.FillPath($br, $path); $br.Dispose()
        if ($line) { $pn = New-Object Drawing.Pen($line, 1); $g.DrawPath($pn, $path); $pn.Dispose() }
        $path.Dispose()
        $tr = $src.ClientRectangle
        if ($st.Busy -or $st.Done) {
            $ix = [single](D 14); $iy = [single]($src.Height / 2.0 - (D 7)); $isz = [single](D 14)
            if ($st.Busy) {
                $pn = New-Object Drawing.Pen($C.Accent, [single](D 2)); $pn.StartCap = 'Round'; $pn.EndCap = 'Round'
                $g.DrawArc($pn, $ix, $iy, $isz, $isz, [single]$Recheck.Angle, [single]270); $pn.Dispose()
            } else {
                $fg = $C.Ok
                $pn = New-Object Drawing.Pen($C.Ok, [single](D 2)); $pn.StartCap = 'Round'; $pn.EndCap = 'Round'; $pn.LineJoin = 'Round'
                $g.DrawLines($pn, [Drawing.PointF[]]@((New-Object Drawing.PointF(($ix + (D 1)), ($iy + (D 7)))), (New-Object Drawing.PointF(($ix + (D 5)), ($iy + (D 11)))), (New-Object Drawing.PointF(($ix + (D 13)), ($iy + (D 3))))))
                $pn.Dispose()
            }
            $tr = New-Object Drawing.Rectangle((D 18), 0, ($src.Width - (D 18)), $src.Height)
        }
        [Windows.Forms.TextRenderer]::DrawText($g, $src.Text, $src.Font, $tr, $fg, $tfCenter)
    })
    $b.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
    $b.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Invalidate() })
    $b.Add_EnabledChanged({ $this.Invalidate() })
    $b
}
function Set-ButtonKind($b, [string]$kind, [string]$text) {
    $b.Tag.Kind = $kind
    if ($text) {
        $b.Text = $text
        $tw = [Windows.Forms.TextRenderer]::MeasureText($text, $fButton).Width
        $extra = $(if ($b.Tag.Busy -or $b.Tag.Done) { (D 20) } else { 0 })
        $b.Width = [math]::Max((D 84), $tw + (D 32) + $extra)
    }
    $b.Invalidate()
}

$SlimList = $NativeOk

# Clean list: owner-drawn header and rows
$rowImages = New-Object Windows.Forms.ImageList
$rowImages.ImageSize = New-Object Drawing.Size(1, (D 30))
function New-List([object[]]$cols) {
    $l = if ($SlimList) { New-Object IFA.SlimListView } else { New-Object Windows.Forms.ListView }
    $l.View = 'Details'; $l.FullRowSelect = $true; $l.GridLines = $false; $l.Dock = 'Fill'
    $l.BorderStyle = 'None'; $l.HeaderStyle = 'Nonclickable'; $l.Font = $fBody; $l.ForeColor = $C.Ink; $l.BackColor = $C.Surface
    $l.SmallImageList = $rowImages; $l.HideSelection = $true; $l.ShowItemToolTips = $true; $l.OwnerDraw = $true
    foreach ($col in $cols) { [void]$l.Columns.Add($col[0], (D $col[1])) }
    $l.Add_DrawColumnHeader({
        param($src, $e)
        $e.Graphics.FillRectangle($brSurface, $e.Bounds)
        $r = New-Object Drawing.Rectangle(($e.Bounds.X + (D 8)), $e.Bounds.Y, [math]::Max(0, $e.Bounds.Width - (D 10)), $e.Bounds.Height)
        [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Header.Text.ToUpper(), $fLabel, $r, $C.Muted, $tfCell)
        $e.Graphics.DrawLine($penBorder, $e.Bounds.Left, ($e.Bounds.Bottom - 1), $e.Bounds.Right, ($e.Bounds.Bottom - 1))
    })
    $l.Add_DrawItem({ param($src, $e) $e.DrawDefault = $false })
    $l.Add_DrawSubItem({
        param($src, $e)
        $it = $e.Item
        $bg = if ($it.Selected) { $C.AccentSoft } else { $src.BackColor }
        $br = New-Object Drawing.SolidBrush($bg); $e.Graphics.FillRectangle($br, $e.Bounds); $br.Dispose()
        if ($it.UseItemStyleForSubItems) { $fc = $it.ForeColor; $fn = $it.Font } else { $fc = $e.SubItem.ForeColor; $fn = $e.SubItem.Font }
        $r = New-Object Drawing.Rectangle(($e.Bounds.X + (D 8)), $e.Bounds.Y, [math]::Max(0, $e.Bounds.Width - (D 12)), $e.Bounds.Height)
        [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.SubItem.Text, $fn, $r, $fc, $tfCell)
        $e.Graphics.DrawLine($penRow, $e.Bounds.Left, ($e.Bounds.Bottom - 1), $e.Bounds.Right, ($e.Bounds.Bottom - 1))
    })
    Set-DoubleBuffer $l
    $l
}
function Set-LastColumnFill($l, [int]$min = 0) {
    # every column keeps its share of the width, so nothing runs off the side
    $weights = @(); foreach ($col in $l.Columns) { $weights += [double]$col.Width }
    $l.Tag = $weights
    $l.Add_Resize({
        $lv = $this; $wts = $lv.Tag
        if (-not $wts -or $lv.ClientSize.Width -lt 50) { return }
        $total = 0.0; foreach ($x in $wts) { $total += $x }
        $avail = $lv.ClientSize.Width - 2; $used = 0
        for ($i = 0; $i -lt $lv.Columns.Count; $i++) {
            if ($i -eq $lv.Columns.Count - 1) { $wd = $avail - $used } else { $wd = [int][math]::Floor($avail * $wts[$i] / $total) }
            $lv.Columns[$i].Width = [math]::Max(20, $wd); $used += $wd
        }
    })
}

function New-SectionLabel([string]$text) {
    $l = New-Object Windows.Forms.Label; $l.Text = $text; $l.Dock = 'Fill'; $l.TextAlign = 'BottomLeft'
    $l.Font = $fSection; $l.ForeColor = $C.Ink; $l.BackColor = $C.Bg
    $l.Padding = New-Object Windows.Forms.Padding((D 2), 0, 0, (D 6)); $l
}

function New-ReadBox {
    $t = New-Object Windows.Forms.RichTextBox
    $t.ReadOnly = $true; $t.BorderStyle = 'None'; $t.BackColor = $C.Surface; $t.ForeColor = $C.Ink
    $t.Dock = 'Fill'; $t.Font = $fBody; $t.DetectUrls = $false; $t.ScrollBars = 'None'
    $t
}
function Set-RichText($box, [string]$text) {
    $box.SuspendLayout()
    $box.Text = $text
    foreach ($h in @('LIKELY CAUSE', 'WHY', 'WHAT TO TRY')) {
        $i = $box.Find($h, [Windows.Forms.RichTextBoxFinds]'MatchCase, WholeWord')
        if ($i -ge 0) { $box.Select($i, $h.Length); $box.SelectionFont = $fSmallBold; $box.SelectionColor = $C.Accent }
    }
    $box.Select(0, 0)
    $box.ResumeLayout()
}
function New-Toolbar {
    $f = New-Object Windows.Forms.FlowLayoutPanel
    $f.Dock = 'Fill'; $f.WrapContents = $false; $f.BackColor = $C.Bg; $f.Margin = New-Object Windows.Forms.Padding(0)
    $f
}

# First run from the shared .bat: save the icon and add desktop and Start menu shortcuts
function Install-App {
    try {
        $dir = Split-Path -Parent $AppPath
        $ico = Join-Path $dir 'InternetFixerAI.ico'
        $bmp = New-AppBitmap 256
        $ms = New-Object IO.MemoryStream; $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png); $png = $ms.ToArray(); $ms.Dispose(); $bmp.Dispose()
        $fs = [IO.File]::Create($ico); $bw = New-Object IO.BinaryWriter($fs)
        $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
        $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$png.Length); $bw.Write([uint32]22)
        $bw.Write($png); $bw.Close()
        $ws = New-Object -ComObject WScript.Shell
        $lnkArgs = '-NoProfile -STA -ExecutionPolicy RemoteSigned -File "{0}"' -f $AppPath
        foreach ($folder in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) {
            if (-not $folder) { continue }
            $lnk = $ws.CreateShortcut((Join-Path $folder 'Internet Fixer AI.lnk'))
            $lnk.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $lnk.Arguments = $lnkArgs; $lnk.WorkingDirectory = $dir; $lnk.IconLocation = "$ico,0"; $lnk.WindowStyle = 7
            $lnk.Description = 'Find out why your internet drops out, and fix it'
            $lnk.Save()
        }
        return $true
    } catch { return $false }
}

# ---------------- Form ----------------
Write-StartLog 'building window'
$CustomFrame = $NativeOk
$form = if ($CustomFrame) { New-Object IFA.ChromeForm } else { New-Object Windows.Forms.Form }
$form.Text = 'Internet Fixer AI'
$form.Size = New-Object Drawing.Size((D 1160), (D 840))
$form.MinimumSize = New-Object Drawing.Size((D 880), (D 640))
$form.StartPosition = 'CenterScreen'
$form.Font = $fBody
$form.BackColor = $C.Bg
$form.AutoScaleMode = 'None'
try { $iconBmp = New-AppBitmap 64; $form.Icon = [Drawing.Icon]::FromHandle($iconBmp.GetHicon()) } catch {}
Set-DoubleBuffer $form
if ($CustomFrame) {
    # thin dark strip along the top doubles as the resize edge
    $form.ResizeGrip = (D 5)
    $form.Padding = New-Object Windows.Forms.Padding(0, (D 5), 0, 0)
    $form.BackColor = $C.Header
}
function Set-TitleBarColour {
    # Windows 11: dark title bar to match the header. Ignored on Windows 10.
    try {
        $h = $form.Handle
        $dark = 1; [void][IFA.Native]::DwmSetWindowAttribute($h, 20, [ref]$dark, 4)
        $cap = ([int]$C.Header.B -shl 16) -bor ([int]$C.Header.G -shl 8) -bor [int]$C.Header.R
        $round = 2; [void][IFA.Native]::DwmSetWindowAttribute($h, 33, [ref]$round, 4)
        [void][IFA.Native]::DwmSetWindowAttribute($h, 34, [ref]$cap, 4)
        if ($CustomFrame) { return }
        [void][IFA.Native]::DwmSetWindowAttribute($h, 35, [ref]$cap, 4)
        $txt = $cap; [void][IFA.Native]::DwmSetWindowAttribute($h, 36, [ref]$txt, 4)
        $blank = New-Object Drawing.Bitmap((D 16), (D 16))
        [void][IFA.Native]::SendMessage($h, 0x80, [IntPtr]0, $blank.GetHicon())
        [void][IFA.Native]::DwmSetWindowAttribute($h, 34, [ref]$cap, 4)
    } catch {}
}

# ---- Header ----
$header = New-Object Windows.Forms.Panel
$header.Dock = 'Top'; $header.BackColor = $C.Header
if ($CustomFrame) {
    $header.Height = (D 66)
    $header.Padding = New-Object Windows.Forms.Padding((D 20), 0, 0, 0)
} else {
    $header.Height = (D 58)
    $header.Padding = New-Object Windows.Forms.Padding((D 20), 0, (D 16), (D 14))
}

$hdr = New-Object Windows.Forms.TableLayoutPanel
$hdr.Dock = 'Fill'; $hdr.ColumnCount = 5; $hdr.RowCount = 1; $hdr.BackColor = $C.Header
$hdr.Margin = New-Object Windows.Forms.Padding(0); $hdr.Padding = New-Object Windows.Forms.Padding(0)
[void]$hdr.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', (D 50))))
[void]$hdr.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
[void]$hdr.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
[void]$hdr.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
[void]$hdr.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
[void]$hdr.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))

$logo = New-Object Windows.Forms.PictureBox
$logo.Size = New-Object Drawing.Size((D 38), (D 38)); $logo.SizeMode = 'Zoom'; $logo.Anchor = 'Left'
$logo.Image = New-AppBitmap (D 38); $logo.Margin = New-Object Windows.Forms.Padding(0); $logo.BackColor = $C.Header

$titleBox = New-Object Windows.Forms.Panel; $titleBox.Dock = 'Fill'; $titleBox.BackColor = $C.Header
$titleBox.Margin = New-Object Windows.Forms.Padding(0); $titleBox.Size = New-Object Drawing.Size((D 200), (D 40))
$lblInfo = New-Object Windows.Forms.Label
$lblInfo.Dock = 'Fill'; $lblInfo.ForeColor = $C.HeaderTx; $lblInfo.Font = $fSmall; $lblInfo.AutoEllipsis = $true
$lblTitle = New-Object Windows.Forms.Label
$lblTitle.Text = 'Internet Fixer AI'; $lblTitle.Dock = 'Top'; $lblTitle.AutoSize = $true
$lblTitle.ForeColor = [Drawing.Color]::White; $lblTitle.Font = $fTitle
$titleBox.Controls.Add($lblInfo); $titleBox.Controls.Add($lblTitle)
# fixed-height block, centred vertically in the header
$titleBox.Dock = 'None'; $titleBox.Anchor = 'Left, Right'
$titleBox.Height = $lblTitle.PreferredHeight + [Windows.Forms.TextRenderer]::MeasureText('Ag', $fSmall).Height + (D 2)

$btnMark = New-Button 'I just had a dropout' 'header' $C.Header
$btnMark.Anchor = 'Right'
$btnStart = New-Button 'Stop' 'header' $C.Header
$btnStart.Anchor = 'Right'; $btnStart.Margin = New-Object Windows.Forms.Padding(0, (D 4), 0, (D 4))
function Set-RunButton([bool]$running) {
    if ($running) { Set-ButtonKind $btnStart 'header' 'Stop' } else { Set-ButtonKind $btnStart 'primary' 'Start' }
}
$hdr.Controls.Add($logo, 0, 0); $hdr.Controls.Add($titleBox, 1, 0); $hdr.Controls.Add($btnMark, 2, 0); $hdr.Controls.Add($btnStart, 3, 0)
$header.Controls.Add($hdr)

if ($CustomFrame) {
    # minimise / maximise / close, drawn in the header like Windows 11 apps
    $btnStart.Margin = New-Object Windows.Forms.Padding(0, (D 4), (D 14), (D 4))
    $FontNames2 = @([Drawing.FontFamily]::Families | ForEach-Object { $_.Name })
    $IconFace = if ($FontNames2 -contains 'Segoe Fluent Icons') { 'Segoe Fluent Icons' } else { 'Segoe MDL2 Assets' }
    $fCaption = New-Font 7.5 'Regular' $IconFace
    $capBar = New-Object Windows.Forms.FlowLayoutPanel
    $capBar.AutoSize = $true; $capBar.WrapContents = $false; $capBar.BackColor = $C.Header
    $capBar.Margin = New-Object Windows.Forms.Padding(0); $capBar.Padding = New-Object Windows.Forms.Padding(0); $capBar.Anchor = 'Top, Right'
    function New-CaptionButton([int]$glyph, [string]$kind) {
        $b = New-Object Windows.Forms.Label
        $b.Text = [string][char]$glyph; $b.Font = $fCaption; $b.ForeColor = [Drawing.Color]::White; $b.BackColor = $C.Header
        $b.Size = New-Object Drawing.Size((D 46), (D 32)); $b.TextAlign = 'MiddleCenter'; $b.Margin = New-Object Windows.Forms.Padding(0); $b.Tag = $kind
        $b.Add_MouseEnter({ $this.BackColor = $(if ($this.Tag -eq 'close') { [Drawing.Color]::FromArgb(196, 43, 28) } else { $C.HeaderHi }) })
        $b.Add_MouseLeave({ $this.BackColor = $C.Header })
        $capBar.Controls.Add($b)
        $b
    }
    $capMin = New-CaptionButton 0xE921 'min'
    $capMax = New-CaptionButton 0xE922 'max'
    $capClose = New-CaptionButton 0xE8BB 'close'
    $capMin.Add_Click({ $form.WindowState = 'Minimized' })
    $capMax.Add_Click({ Switch-Maximise })
    $capClose.Add_Click({ $form.Close() })
    $hdr.Controls.Add($capBar, 4, 0)

    function Switch-Maximise { if ($form.WindowState -eq 'Maximized') { $form.WindowState = 'Normal' } else { $form.WindowState = 'Maximized' } }
    # drag the window by the header; double-click to maximise
    $dragHandler = {
        param($src, $e)
        if ($e.Button -ne 'Left') { return }
        if ($e.Clicks -ge 2) { Switch-Maximise; return }
        [void][IFA.Native]::ReleaseCapture()
        [void][IFA.Native]::SendMessage($form.Handle, 0xA1, [IntPtr]2, [IntPtr]::Zero)
    }
    foreach ($ctl in @($header, $hdr, $logo, $titleBox, $lblTitle, $lblInfo)) { $ctl.Add_MouseDown($dragHandler) }
    $form.Add_Resize({ $capMax.Text = [string][char]$(if ($form.WindowState -eq 'Maximized') { 0xE923 } else { 0xE922 }) })
}

# ---- Navigation (flat tabs) ----
$nav = New-Object Windows.Forms.Panel
$nav.Dock = 'Top'; $nav.Height = (D 44); $nav.BackColor = $C.Surface
$nav.Padding = New-Object Windows.Forms.Padding((D 16), 0, 0, 0)
$nav.Add_Paint({ param($src, $e) $e.Graphics.DrawLine($penBorder, 0, $src.Height - 1, $src.Width, $src.Height - 1) })
$navFlow = New-Object Windows.Forms.FlowLayoutPanel
$navFlow.Dock = 'Fill'; $navFlow.WrapContents = $false; $navFlow.BackColor = $C.Surface
$nav.Controls.Add($navFlow)

$tabs = @{ Selected = 'Live'; Items = [ordered]@{} }
function Add-NavTab([string]$key, [string]$text) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $text; $l.AutoSize = $false; $l.TextAlign = 'MiddleCenter'
    $l.Size = New-Object Drawing.Size(([Windows.Forms.TextRenderer]::MeasureText($text, $fBodyBold).Width + (D 28)), (D 43))
    $l.Margin = New-Object Windows.Forms.Padding(0); $l.Font = $fBody; $l.ForeColor = $C.Muted; $l.BackColor = $C.Surface
    $l.Cursor = [Windows.Forms.Cursors]::Hand; $l.Tag = $key
    $l.Add_Paint({
        param($src, $e)
        if ($tabs.Selected -eq $src.Tag) {
            $e.Graphics.SmoothingMode = 'AntiAlias'
            $path = New-RoundPath (D 10) ($src.Height - (D 3)) ($src.Width - (D 20)) (D 3) (D 1.5)
            $br = New-Object Drawing.SolidBrush($C.Accent); $e.Graphics.FillPath($br, $path); $br.Dispose(); $path.Dispose()
        }
    })
    $l.Add_Click({ Select-Tab $this.Tag })
    $l.Add_MouseEnter({ if ($tabs.Selected -ne $this.Tag) { $this.ForeColor = $C.Ink } })
    $l.Add_MouseLeave({ if ($tabs.Selected -ne $this.Tag) { $this.ForeColor = $C.Muted } })
    $navFlow.Controls.Add($l)
    $tabs.Items[$key] = @{ Label = $l; Page = $null }
}
Add-NavTab 'Live' 'Live'
Add-NavTab 'Results' 'Results and diagnosis'
Add-NavTab 'Adapter' 'Adapter check'

# ---- Status bar ----
$status = New-Object Windows.Forms.Panel
$status.Dock = 'Bottom'; $status.Height = (D 30); $status.BackColor = $C.Surface
$status.Padding = New-Object Windows.Forms.Padding((D 16), 0, (D 16), 0)
$status.Add_Paint({ param($src, $e) $e.Graphics.DrawLine($penBorder, 0, 0, $src.Width, 0) })
$lblLog = New-Object Windows.Forms.Label
$lblLog.Dock = 'Left'; $lblLog.AutoSize = $true; $lblLog.TextAlign = 'MiddleLeft'; $lblLog.Font = $fSmall
$lblLog.ForeColor = $C.Accent; $lblLog.Cursor = [Windows.Forms.Cursors]::Hand; $lblLog.Text = 'Open log folder'
$lblRun = New-Object Windows.Forms.Label
$lblRun.Dock = 'Right'; $lblRun.AutoSize = $true; $lblRun.Font = $fSmall; $lblRun.ForeColor = $C.Muted; $lblRun.TextAlign = 'MiddleRight'
$status.Controls.Add($lblRun); $status.Controls.Add($lblLog)

# ---- Content host ----
$content = New-Object Windows.Forms.Panel
$content.Dock = 'Fill'; $content.BackColor = $C.Bg
$content.Padding = New-Object Windows.Forms.Padding((D 20), (D 18), (D 20), (D 6))

function New-Page {
    $p = New-Object Windows.Forms.Panel; $p.Dock = 'Fill'; $p.BackColor = $C.Bg; $p.Visible = $false
    $content.Controls.Add($p); $p
}
function New-Grid([int]$cols, [int]$rows) {
    $t = New-Object Windows.Forms.TableLayoutPanel
    $t.Dock = 'Fill'; $t.ColumnCount = $cols; $t.RowCount = $rows; $t.BackColor = $C.Bg
    $t.Margin = New-Object Windows.Forms.Padding(0); $t.Padding = New-Object Windows.Forms.Padding(0)
    $t
}

# =================== Live page ===================
$pageLive = New-Page
$live = New-Grid 1 4
[void]$live.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', (D 118))))
[void]$live.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 62)))
[void]$live.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', (D 34))))
[void]$live.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 38)))

# tiles across the top
$tiles = New-Grid 5 1
for ($i = 0; $i -lt 5; $i++) { [void]$tiles.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 20))) }
[void]$tiles.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
function New-Tile([string]$title, [int]$col) {
    $p = New-Card
    $bar = New-Object Windows.Forms.Panel; $bar.Dock = 'Left'; $bar.Width = (D 4); $bar.BackColor = $C.Grey
    $body = New-Object Windows.Forms.Panel; $body.Dock = 'Fill'; $body.BackColor = $C.Surface
    $body.Padding = New-Object Windows.Forms.Padding((D 14), (D 10), (D 10), (D 8))
    $sub = New-Object Windows.Forms.Label; $sub.Dock = 'Fill'; $sub.ForeColor = $C.Muted; $sub.Font = $fSmall; $sub.AutoEllipsis = $true
    $v = New-Object Windows.Forms.Label; $v.Dock = 'Top'; $v.AutoSize = $true; $v.Text = '...'; $v.Font = $fTileValue; $v.ForeColor = $C.Grey
    $v.Padding = New-Object Windows.Forms.Padding(0, (D 2), 0, (D 2))
    $t = New-Object Windows.Forms.Label; $t.Dock = 'Top'; $t.AutoSize = $true; $t.Text = $title.ToUpper(); $t.Font = $fLabel; $t.ForeColor = $C.Muted
    $body.Controls.Add($sub); $body.Controls.Add($v); $body.Controls.Add($t)
    $p.Controls.Add($body); $p.Controls.Add($bar)
    if ($col -eq 4) { $p.Margin = New-Object Windows.Forms.Padding(0, 0, 0, (D 12)) }
    $tiles.Controls.Add($p, $col, 0)
    @{ Panel = $p; Bar = $bar; Value = $v; Sub = $sub }
}
$tOverall = New-Tile 'Connection' 0
$tModem   = New-Tile 'Router' 1
$tNet     = New-Tile 'Internet' 2
$tUp      = New-Tile 'Uptime' 3
$tDrops   = New-Tile 'Dropouts' 4
function Set-Tile($tile, [string]$value, [string]$sub, $color) {
    if ($tile.Value.Text -ne $value) { $tile.Value.Text = $value }
    $tile.Value.ForeColor = $color; $tile.Bar.BackColor = $color
    if ($tile.Sub.Text -ne $sub) { $tile.Sub.Text = $sub }
}
function Set-State([string]$title, [string]$sub, $color) {
    Set-Tile $tOverall $title $sub $color
    try { $tt = 'Internet Fixer AI: ' + $title; if ($tt.Length -gt 63) { $tt = $tt.Substring(0, 63) }; if ($tray.Text -ne $tt) { $tray.Text = $tt } } catch {}
}

# graph card
$graph = New-Card
$graph.Margin = New-Object Windows.Forms.Padding(0, 0, 0, (D 12))

# time range: segmented control
$Ranges = @(@('1 min', 60), @('5 min', 300), @('15 min', 900), @('1 hr', 3600), @('3 hr', 10800))
$RangeRects = @()
$rx = (D 3)
foreach ($r in $Ranges) {
    $wR = [Windows.Forms.TextRenderer]::MeasureText($r[0], $fSmallBold).Width + (D 20)
    $RangeRects += New-Object Drawing.Rectangle($rx, (D 3), $wR, (D 26))
    $rx += $wR
}
$rangeBar = New-Object Windows.Forms.Panel
$rangeBar.Size = New-Object Drawing.Size(($rx + (D 3)), (D 32)); $rangeBar.BackColor = $C.Surface; $rangeBar.Cursor = [Windows.Forms.Cursors]::Hand
Set-DoubleBuffer $rangeBar
$rangeBar.Add_Paint({
    param($src, $e)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.Clear($C.Surface)
    $bgp = New-RoundPath 0 0 ($src.Width - 1) ($src.Height - 1) (D 8)
    $bgb = New-Object Drawing.SolidBrush($C.Hover); $g.FillPath($bgb, $bgp); $bgb.Dispose(); $bgp.Dispose()
    for ($i = 0; $i -lt $Ranges.Count; $i++) {
        $rr = $RangeRects[$i]
        $on = ($S.GraphSpan -eq $Ranges[$i][1])
        if ($on) {
            $pp = New-RoundPath $rr.X $rr.Y ($rr.Width - 1) ($rr.Height - 1) (D 6)
            $g.FillPath($brSurface, $pp); $g.DrawPath($penBorder, $pp); $pp.Dispose()
        }
        [Windows.Forms.TextRenderer]::DrawText($g, $Ranges[$i][0], $fSmallBold, $rr, $(if ($on) { $C.Ink } else { $C.Muted }), $tfCenter)
    }
})
$rangeBar.Add_MouseClick({
    param($src, $e)
    for ($i = 0; $i -lt $Ranges.Count; $i++) {
        if ($RangeRects[$i].Contains($e.Location)) { $S.GraphSpan = $Ranges[$i][1]; $rangeBar.Invalidate(); $graph.Invalidate(); break }
    }
})
$rangeBar.Anchor = 'Top, Right'
$rangeBar.Location = New-Object Drawing.Point(($graph.Width - $rangeBar.Width - (D 18)), (D 14))
$graph.Controls.Add($rangeBar)

$lblEvents = New-SectionLabel 'Events'
$lstEvents = New-List @(@('Time', 110), @('What happened', 600))
Set-LastColumnFill $lstEvents
$evCard = New-CardWith $lstEvents 1
$evCard.Margin = New-Object Windows.Forms.Padding(0, 0, 0, (D 12))

$live.Controls.Add($tiles, 0, 0); $live.Controls.Add($graph, 0, 1); $live.Controls.Add($lblEvents, 0, 2); $live.Controls.Add($evCard, 0, 3)
$pageLive.Controls.Add($live)

# graph drawing
$penModem = New-Object Drawing.Pen($C.Modem, [single](D 2)); $penModem.LineJoin = 'Round'
$penNet   = New-Object Drawing.Pen($C.Net, [single](D 2)); $penNet.LineJoin = 'Round'
$penGrid  = New-Object Drawing.Pen($C.Grid, 1)
$penBase  = New-Object Drawing.Pen($C.Border, 1)
$brLocal  = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(40, $C.Local))
$brLine   = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(40, $C.Line))
$brText   = New-Object Drawing.SolidBrush($C.Muted)
$brInk    = New-Object Drawing.SolidBrush($C.Ink)
$fmtRight = New-Object Drawing.StringFormat; $fmtRight.Alignment = 'Far'
$graph.Add_Paint({
    param($sender, $e)
    $g = $e.Graphics
    $g.SmoothingMode = 'AntiAlias'
    $g.TextRenderingHint = 'ClearTypeGridFit'
    $w = $sender.ClientSize.Width; $h = $sender.ClientSize.Height
    $padX = (D 22); $gutter = (D 150)
    $plotL = $padX + $gutter; $plotR = $w - (D 58)
    $areaT = (D 64); $areaB = $h - (D 34); $gap = (D 22)
    $pw = $plotR - $plotL
    if ($pw -lt 40 -or ($areaB - $areaT) -lt 80) { return }

    $g.DrawString('Response time', $fSection, $brInk, [single]$padX, [single](D 19))
    $lx = [single]($padX + $g.MeasureString('Response time', $fSection).Width + (D 14))
    foreach ($it in @(@('PC or local drop', $C.Local), @('Line drop', $C.Line))) {
        $b = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(110, $it[1]))
        $pp = New-RoundPath $lx (D 23) (D 10) (D 10) (D 3); $g.FillPath($b, $pp); $pp.Dispose(); $b.Dispose()
        $g.DrawString($it[0], $fSmall, $brText, [single]($lx + (D 14)), [single](D 20))
        $lx += $g.MeasureString($it[0], $fSmall).Width + (D 24)
    }

    $n = $S.Samples.Count
    $endT = if ($S.Running) { Get-Date } elseif ($n) { $S.Samples[$n - 1].Time } else { Get-Date }
    $span = $S.GraphSpan
    if ($n) { $span = [math]::Min($S.GraphSpan, [math]::Max(30, ($endT - $S.Samples[0].Time).TotalSeconds + 1)) }
    $startT = $endT.AddSeconds(-$span)
    $first = $n
    while ($first -gt 0 -and $S.Samples[$first - 1].Time -ge $startT) { $first-- }
    $pps = $pw / [double]$span
    $toX = { param($t) [single]($plotL + ($t - $startT).TotalSeconds * $pps) }

    $laneH = [int](($areaB - $areaT - $gap) / 2)
    $lanes = @(
        @{ Name = 'INTERNET'; Prop = 'NetMs'; Pen = $penNet; Color = $C.Net; Top = $areaT; H = $laneH },
        @{ Name = 'ROUTER'; Prop = 'GwMs'; Pen = $penModem; Color = $C.Modem; Top = ($areaT + $laneH + $gap); H = $laneH }
    )
    $nice = @(2, 4, 10, 20, 40, 100, 200, 400, 1000)
    $lastSmp = if ($n) { $S.Samples[$n - 1] } else { $null }

    foreach ($ln in $lanes) {
        $max = 0; $sum = 0; $cnt = 0
        for ($i = $first; $i -lt $n; $i++) {
            $v = $S.Samples[$i].($ln.Prop)
            if ($null -ne $v) { if ($v -gt $max) { $max = $v }; $sum += $v; $cnt++ }
        }
        $top = $nice[$nice.Count - 1]
        foreach ($nv in $nice) { if ($max -le $nv * 0.9) { $top = $nv; break } }
        $ln.Max = $top

        # gutter: name, latest reading, average and peak
        $lb = New-Object Drawing.SolidBrush($ln.Color)
        $g.DrawString($ln.Name, $fLabel, $lb, [single]$padX, [single]($ln.Top - (D 2))); $lb.Dispose()
        $cur = '...'
        if ($ln.Prop -eq 'GwMs' -and -not $NetInfo.Gateway) { $cur = 'Not found' }
        elseif ($cnt) { $cur = Format-Ms ([int][math]::Round($sum / $cnt)) }
        elseif ($n) { $cur = 'No reply' }
        $g.DrawString($cur, $fLaneValue, $brInk, [single]($padX - (D 2)), [single]($ln.Top + (D 12)))
        $note = ''
        if ($ln.Prop -eq 'GwMs' -and $NetInfo.Gateway -and -not $S.ModemAnswers -and $n -gt 5) { $note = "doesn't answer ping" }
        elseif ($cnt) { $note = ('average   |   peak {0}' -f (Format-Ms $max)) }
        if ($ln.Prop -eq 'NetMs' -and $lastSmp -and $lastSmp.Via -eq 'tcp') { $note += '   via HTTPS' }
        if ($ln.H -ge (D 64)) { $g.DrawString($note, $fSmall, $brText, [single]$padX, [single]($ln.Top + (D 44))) }

        # scale: faint midline, baseline, top and zero labels on the right
        $yTop = [single]$ln.Top; $yMid = [single]($ln.Top + $ln.H / 2.0); $yBot = [single]($ln.Top + $ln.H)
        $g.DrawLine($penGrid, [single]$plotL, $yTop, [single]$plotR, $yTop)
        $g.DrawLine($penGrid, [single]$plotL, $yMid, [single]$plotR, $yMid)
        $g.DrawLine($penBase, [single]$plotL, $yBot, [single]$plotR, $yBot)
        $g.DrawString(('{0} ms' -f $top), $fSmall, $brText, [single]($plotR + (D 8)), [single]($yTop - (D 8)))
        $g.DrawString('0', $fSmall, $brText, [single]($plotR + (D 8)), [single]($yBot - (D 8)))
    }

    # footer: time axis and legend
    $yF = [single]($areaB + (D 10))
    $g.DrawString($startT.ToString('h:mm tt'), $fSmall, $brText, [single]$plotL, $yF)
    $g.DrawString('now', $fSmall, $brText, (New-Object Drawing.RectangleF($plotL, $yF, $pw, (D 18))), $fmtRight)

    if ($first -ge $n) {
        $g.DrawString('Waiting for the first checks...', $fBody, $brText, [single]($plotL + (D 10)), [single]($areaT + (D 10))); return
    }

    # dropouts and stalls shade both lanes
    $shadeT = [single]$areaT; $shadeH = [single]($areaB - $areaT)
    for ($i = $first; $i -lt $n; $i++) {
        $x = $S.Samples[$i]
        if (-not $x.NetOk -and -not $x.Quiet) {
            $br = if ($x.Status -eq 'ADAPTER') { $brLocal } elseif ($x.Status -eq 'LINE' -or -not $S.ModemAnswers) { $brLine } else { $brLocal }
            $g.FillRectangle($br, (& $toX $x.Time), $shadeT, [single]([math]::Max($pps, 2)), $shadeH)
        }
    }
    $spans = @($S.Gaps.ToArray() | Where-Object { $_.End -ge $startT })
    if ($S.Running -and $n -and (($endT - $S.Samples[$n - 1].Time).TotalSeconds -ge $StallSeconds)) { $spans += [pscustomobject]@{ Start = $S.Samples[$n - 1].Time.AddSeconds(1); End = $endT } }
    foreach ($gp in $spans) {
        $x1 = & $toX $(if ($gp.Start -lt $startT) { $startT } else { $gp.Start }); $x2 = & $toX $gp.End
        $g.FillRectangle($brLocal, $x1, $shadeT, [single]([math]::Max($x2 - $x1, 2)), $shadeH)
        $g.DrawString('no checks', $fSmall, $brText, $x1 + 2, [single]($shadeT + 2))
    }

    # lines with a soft fill underneath; long windows keep the worst reading per pixel
    $stride = [math]::Max(1, [int][math]::Floor(1 / $pps))
    foreach ($ln in $lanes) {
        $runs = New-Object 'System.Collections.Generic.List[object]'
        $cur = New-Object 'System.Collections.Generic.List[Drawing.PointF]'
        $prevT = $null
        for ($i = $first; $i -lt $n; $i += $stride) {
            $vmax = $null; $tEnd = $null; $hasNull = $false
            $jEnd = [math]::Min($n, $i + $stride)
            for ($j = $i; $j -lt $jEnd; $j++) {
                $smp = $S.Samples[$j]; $v = $smp.($ln.Prop); $tEnd = $smp.Time
                if ($null -eq $v) { $hasNull = $true } elseif ($null -eq $vmax -or $v -gt $vmax) { $vmax = $v }
            }
            if ($null -ne $vmax) {
                if ($cur.Count -and $prevT -and ($tEnd - $prevT).TotalSeconds -ge ($StallSeconds + $stride)) { $runs.Add($cur.ToArray()); $cur.Clear() }
                $vv = [math]::Min($vmax, $ln.Max)
                $cur.Add((New-Object Drawing.PointF((& $toX $tEnd), [single]($ln.Top + $ln.H - ($vv / $ln.Max) * $ln.H))))
                $prevT = $tEnd
            }
            if ($hasNull -and $cur.Count) { $runs.Add($cur.ToArray()); $cur.Clear() }
        }
        if ($cur.Count) { $runs.Add($cur.ToArray()) }
        $fill = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(28, $ln.Color))
        $base = [single]($ln.Top + $ln.H)
        foreach ($run in $runs) {
            if ($run.Count -ge 2) {
                $poly = New-Object 'System.Collections.Generic.List[Drawing.PointF]'
                $poly.AddRange([Drawing.PointF[]]$run)
                $poly.Add((New-Object Drawing.PointF($run[$run.Count - 1].X, $base)))
                $poly.Add((New-Object Drawing.PointF($run[0].X, $base)))
                $g.FillPolygon($fill, $poly.ToArray())
                $g.DrawLines($ln.Pen, [Drawing.PointF[]]$run)
            } else {
                $pt = $run[0]
                $db = New-Object Drawing.SolidBrush($ln.Color)
                $g.FillEllipse($db, [single]($pt.X - (D 2)), [single]($pt.Y - (D 2)), [single](D 4), [single](D 4)); $db.Dispose()
            }
        }
        $fill.Dispose()
        # end marker on the latest point
        if ($runs.Count) {
            $lastRun = $runs[$runs.Count - 1]; $lp = $lastRun[$lastRun.Count - 1]
            $hb = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(50, $ln.Color))
            $g.FillEllipse($hb, [single]($lp.X - (D 5)), [single]($lp.Y - (D 5)), [single](D 10), [single](D 10)); $hb.Dispose()
            $db = New-Object Drawing.SolidBrush($ln.Color)
            $g.FillEllipse($db, [single]($lp.X - (D 3)), [single]($lp.Y - (D 3)), [single](D 6), [single](D 6)); $db.Dispose()
        }
    }
})

# =================== Results page ===================
$pageRes = New-Page
$res = New-Grid 2 4
[void]$res.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 50)))
[void]$res.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 50)))
[void]$res.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', (D 56))))
[void]$res.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', (D 206))))
[void]$res.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', (D 34))))
[void]$res.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))

$btnBar = New-Toolbar
$btnFixRes  = New-Button 'Try to fix my internet for me' 'primary'
$btnCopy    = New-Button 'Copy email for ISP'
$btnSave    = New-Button 'ISP report (Word)'
$btnRefresh = New-Button 'Refresh'
$btnClear   = New-Button 'Clear session'
$lblUpdated = New-Object Windows.Forms.Label; $lblUpdated.AutoSize = $true; $lblUpdated.ForeColor = $C.Muted; $lblUpdated.Font = $fSmall
$lblUpdated.Margin = New-Object Windows.Forms.Padding((D 6), (D 14), 0, 0)
$btnBar.Controls.AddRange(@($btnFixRes, $btnCopy, $btnSave, $btnRefresh, $btnClear, $lblUpdated))

$SumKeys = @('Monitoring', 'Checks', 'Dropouts', 'By type', 'Spikes', 'Latency', 'Connection')
$sumGrid = New-Grid 2 $SumKeys.Count
$sumGrid.BackColor = $C.Surface
[void]$sumGrid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', (D 130))))
[void]$sumGrid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$SumValues = @{}
for ($i = 0; $i -lt $SumKeys.Count; $i++) {
    [void]$sumGrid.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', (100.0 / $SumKeys.Count))))
    $k = New-Object Windows.Forms.Label; $k.Text = $SumKeys[$i]; $k.Dock = 'Fill'; $k.TextAlign = 'MiddleLeft'; $k.ForeColor = $C.Muted; $k.Font = $fBody; $k.BackColor = $C.Surface
    $v = New-Object Windows.Forms.Label; $v.Text = ''; $v.Dock = 'Fill'; $v.TextAlign = 'MiddleLeft'; $v.ForeColor = $C.Ink; $v.Font = $fBodyBold; $v.AutoEllipsis = $true; $v.BackColor = $C.Surface
    $sumGrid.Controls.Add($k, 0, $i); $sumGrid.Controls.Add($v, 1, $i)
    $SumValues[$SumKeys[$i]] = $v
}
$sumCard = New-CardWith $sumGrid 18
$sumCard.Margin = New-Object Windows.Forms.Padding(0, 0, 0, (D 12))

$lstDrops = New-List @(@('Started', 150), @('Back', 95), @('Length', 75), @('Type', 85), @('Notes', 240))
Set-LastColumnFill $lstDrops
$DropHint = 'Click a dropout to read its full notes here.'
$lblDropDetail = New-Object Windows.Forms.Label
$lblDropDetail.Dock = 'Bottom'; $lblDropDetail.Height = (D 80); $lblDropDetail.AutoSize = $false
$lblDropDetail.BackColor = $C.Hover; $lblDropDetail.ForeColor = $C.Muted; $lblDropDetail.Font = $fBody
$lblDropDetail.Padding = New-Object Windows.Forms.Padding((D 12), (D 10), (D 12), (D 8)); $lblDropDetail.Text = $DropHint
$dropsInner = New-Object Windows.Forms.Panel; $dropsInner.BackColor = $C.Surface
$dropsInner.Controls.Add($lstDrops); $dropsInner.Controls.Add($lblDropDetail)
$dropsCard = New-CardWith $dropsInner 1
$lstDrops.Add_SelectedIndexChanged({
    if ($lstDrops.SelectedItems.Count -and $lstDrops.SelectedItems[0].Tag) {
        $lblDropDetail.Text = [string]$lstDrops.SelectedItems[0].Tag; $lblDropDetail.ForeColor = $C.Ink
    } else { $lblDropDetail.Text = $DropHint; $lblDropDetail.ForeColor = $C.Muted }
})
$txtDiag = New-ReadBox
$diagCard = New-CardWith $txtDiag 18
$diagCard.Margin = New-Object Windows.Forms.Padding(0, 0, 0, (D 12))

$res.Controls.Add($btnBar, 0, 0); $res.SetColumnSpan($btnBar, 2)
$res.Controls.Add($sumCard, 0, 1); $res.SetColumnSpan($sumCard, 2)
$res.Controls.Add((New-SectionLabel 'Dropouts'), 0, 2)
$res.Controls.Add((New-SectionLabel 'Diagnosis'), 1, 2)
$res.Controls.Add($dropsCard, 0, 3)
$res.Controls.Add($diagCard, 1, 3)
$pageRes.Controls.Add($res)

# =================== Adapter page ===================
$pageAd = New-Page
$ad = New-Grid 2 6
[void]$ad.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 58)))
[void]$ad.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 42)))
[void]$ad.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', (D 56))))
[void]$ad.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', (D 70))))
[void]$ad.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', (D 34))))
[void]$ad.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 45)))
[void]$ad.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', (D 34))))
[void]$ad.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 55)))

$adBar = New-Toolbar
$btnFix     = New-Button 'Try to fix my internet for me' 'primary'
$btnDriver  = New-Button 'Get the latest driver'
$btnModem   = New-Button 'Set modem'
$btnRecheck = New-Button 'Re-check'
$btnDevMgr  = New-Button 'Device Manager'
$btnEvents  = New-Button 'Event Viewer'
$adBar.Controls.AddRange(@($btnFix, $btnDriver, $btnModem, $btnRecheck, $btnDevMgr, $btnEvents))

$lblActive = New-Object Windows.Forms.Label
$lblActive.TextAlign = 'MiddleLeft'; $lblActive.Font = $fBody; $lblActive.ForeColor = $C.Ink; $lblActive.BackColor = $C.Surface; $lblActive.AutoEllipsis = $true
$activeCard = New-CardWith $lblActive 16
$activeCard.Margin = New-Object Windows.Forms.Padding(0, 0, 0, (D 12))

$lstAdapters = New-List @(@('In use', 60), @('Type', 80), @('Status', 95), @('Speed', 85), @('Name', 120), @('Adapter', 280))
Set-LastColumnFill $lstAdapters
$lstPower = New-List @(@('Setting', 250), @('Now', 125), @('Advice', 90))
Set-LastColumnFill $lstPower 80
$txtTips = New-ReadBox

$adaptersCard = New-CardWith $lstAdapters 1
$powerCard = New-CardWith $lstPower 1
$powerCard.Margin = New-Object Windows.Forms.Padding(0, 0, 0, (D 12))
$tipsCard = New-CardWith $txtTips 18
$tipsCard.Margin = New-Object Windows.Forms.Padding(0, 0, 0, (D 12))

$ad.Controls.Add($adBar, 0, 0); $ad.SetColumnSpan($adBar, 2)
$ad.Controls.Add($activeCard, 0, 1); $ad.SetColumnSpan($activeCard, 2)
$ad.Controls.Add((New-SectionLabel 'Network adapters on this PC'), 0, 2)
$ad.Controls.Add((New-SectionLabel 'Power saving on the adapter in use'), 1, 2)
$ad.Controls.Add($adaptersCard, 0, 3)
$ad.Controls.Add($powerCard, 1, 3)
$ad.Controls.Add((New-SectionLabel 'Tips for your setup'), 0, 4)
$ad.Controls.Add($tipsCard, 0, 5); $ad.SetColumnSpan($tipsCard, 2)
$pageAd.Controls.Add($ad)

$tabs.Items['Live'].Page = $pageLive
$tabs.Items['Results'].Page = $pageRes
$tabs.Items['Adapter'].Page = $pageAd

function Select-Tab([string]$key) {
    $tabs.Selected = $key
    foreach ($k in @($tabs.Items.Keys)) {
        $item = $tabs.Items[$k]
        $on = ($k -eq $key)
        $item.Page.Visible = $on
        $item.Label.Font = $(if ($on) { $fBodyBold } else { $fBody })
        $item.Label.ForeColor = $(if ($on) { $C.Ink } else { $C.Muted })
        $item.Label.Invalidate()
    }
    if ($key -eq 'Results') { [void](Update-Results) } elseif ($key -eq 'Adapter') { Update-AdapterTab }
}

function Update-AdapterTab {
    $script:AdapterRep = Get-AdapterReport
    $rep = $script:AdapterRep
    $conn = if ($NetInfo.IsWifi) { 'Wi-Fi' } else { 'Ethernet' }
    $drv = if ($rep.DriverVersion) { '   |   Driver {0}{1}' -f $rep.DriverVersion, $(if ($rep.DriverDate) { ' (' + $rep.DriverDate.ToString('d MMM yyyy') + ')' } else { '' }) } else { '' }
    $lblActive.Text = ('Modem: {5}   |   {0}   |   {1}, {2}{3}{4}' -f $(if ($NetInfo.Description) { $NetInfo.Description } else { 'Unknown adapter' }), $NetInfo.Adapter, $conn, $(if ($NetInfo.Speed) { ', ' + $NetInfo.Speed } else { '' }), $drv, (Get-ModemText))

    $lstAdapters.BeginUpdate(); $lstAdapters.Items.Clear()
    foreach ($a in $rep.Adapters) {
        $it = New-Object Windows.Forms.ListViewItem($(if ($a.InUse) { 'Yes' } else { '' }))
        foreach ($v in @($a.Type, $a.Status, $a.Speed, $a.Name, $a.Description)) { [void]$it.SubItems.Add([string]$v) }
        if ($a.InUse) { $it.Font = $fBodyBold; $it.ForeColor = $C.Accent }
        elseif ($a.Type -eq 'VPN') { $it.ForeColor = $C.Line }
        elseif ($a.Status -ne 'Up') { $it.ForeColor = $C.Muted }
        [void]$lstAdapters.Items.Add($it)
    }
    $lstAdapters.EndUpdate()

    $lstPower.BeginUpdate(); $lstPower.Items.Clear()
    $it = New-Object Windows.Forms.ListViewItem('Allow the computer to turn off this device')
    [void]$it.SubItems.Add($rep.TurnOff)
    [void]$it.SubItems.Add($(if ($rep.TurnOff -eq 'Enabled') { 'Turn off' } else { 'OK' }))
    if ($rep.TurnOff -eq 'Enabled') { $it.ForeColor = $C.Local }
    [void]$lstPower.Items.Add($it)
    foreach ($p in $rep.Power) {
        $it = New-Object Windows.Forms.ListViewItem($p.Setting)
        [void]$it.SubItems.Add([string]$p.Value)
        [void]$it.SubItems.Add($(if ($p.Note) { $p.Note } elseif ($p.On) { 'Turn off' } else { 'OK' }))
        if ($p.On) { $it.ForeColor = $C.Local } elseif ($p.Note) { $it.ForeColor = $C.Muted }
        [void]$lstPower.Items.Add($it)
    }
    if (-not $rep.Power.Count) {
        $it = New-Object Windows.Forms.ListViewItem('No other power-saving settings found'); [void]$it.SubItems.Add(''); [void]$it.SubItems.Add('')
        $it.ForeColor = $C.Muted; [void]$lstPower.Items.Add($it)
    }
    $lstPower.EndUpdate()

    $i = 0
    $txtTips.Text = ((Get-AdapterTips $rep) | ForEach-Object { $i++; "$i.  $_" }) -join "`r`n`r`n"
}

function Invoke-QuickFix {
    $rep = $script:AdapterRep
    $steps = @()
    $powerOn = @($rep.Power | Where-Object { $_.On } | ForEach-Object { $_.Setting })
    if ($rep.TurnOff -eq 'Enabled') { $powerOn += 'Allow the computer to turn off this device' }
    if ($powerOn.Count) { $steps += ('- Turn off power saving on your network adapter ({0})' -f ($powerOn -join ', ')) }
    $steps += '- Clear the DNS cache (fixes websites that won''t load)'
    $steps += '- Check Windows Update for a newer network driver, and install it if there is one'
    $steps += '- Restart your network adapter'
    $msg = "This will:`r`n`r`n" + ($steps -join "`r`n") +
           "`r`n`r`nWindows will ask for admin permission. It can take a minute or two, and the internet drops for a few seconds while the adapter restarts (the monitor will log it).`r`n`r`nGo ahead?"
    if ([Windows.Forms.MessageBox]::Show($msg, 'Try to fix my internet', 'YesNo', 'Question') -ne 'Yes') { return }

    $n = $NetInfo.Adapter.Replace("'", "''")
    $resultFile = Join-Path $LogDir 'fix-result.txt'
    Remove-Item $resultFile -ErrorAction SilentlyContinue
    $rf = $resultFile.Replace("'", "''")
    $cmd = @"
`$n = '$n'; `$rf = '$rf'
`$Host.UI.RawUI.WindowTitle = 'Internet Fixer AI - fixing your internet'
function Note(`$t) { Add-Content -Path `$rf -Value `$t }
Write-Host ''; Write-Host '  Internet Fixer AI is fixing your internet. Leave this window open.' -ForegroundColor Cyan; Write-Host ''

Write-Host '  1. Turning off adapter power saving...'
`$changed = 0
try {
    Get-NetAdapterAdvancedProperty -Name `$n -ErrorAction Stop | Where-Object { `$_.DisplayName -match '$PowerRegex' -and `$_.DisplayName -notmatch 'Max.*Speed|Support Speed' } | ForEach-Object {
        `$off = `$_.ValidDisplayValues | Where-Object { `$_ -match '^(Disabled|Off|Disable)`$' } | Select-Object -First 1
        if (`$off -and `$_.DisplayValue -ne `$off) { Set-NetAdapterAdvancedProperty -Name `$n -DisplayName `$_.DisplayName -DisplayValue `$off -NoRestart; `$changed++ }
    }
} catch {}
try { `$pm = Get-NetAdapterPowerManagement -Name `$n -ErrorAction Stop; if (`$pm.AllowComputerToTurnOffDevice -eq 'Enabled') { `$pm.AllowComputerToTurnOffDevice = 'Disabled'; `$pm | Set-NetAdapterPowerManagement; `$changed++ } } catch {}
Note "POWER:`$changed"; Write-Host "     `$changed setting(s) changed."

Write-Host '  2. Clearing the DNS cache...'
try { Clear-DnsClientCache -ErrorAction Stop } catch { ipconfig /flushdns | Out-Null }
Note 'DNS:ok'; Write-Host '     Done.'

Write-Host '  3. Checking Windows Update for a newer network driver (this can take a minute)...'
try {
    `$sess = New-Object -ComObject Microsoft.Update.Session
    `$res = `$sess.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Driver'")
    `$net = @(`$res.Updates | Where-Object { `$_.DriverClass -match 'Net' })
    if (`$net.Count) {
        `$coll = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach (`$u in `$net) { Write-Host ('     Found: ' + `$u.Title); [void]`$coll.Add(`$u) }
        `$dl = `$sess.CreateUpdateDownloader(); `$dl.Updates = `$coll; [void]`$dl.Download()
        `$ins = `$sess.CreateUpdateInstaller(); `$ins.Updates = `$coll; `$r = `$ins.Install()
        Note ('DRIVER:installed:' + ((`$net | ForEach-Object { `$_.Title }) -join '; ') + ':' + `$r.RebootRequired)
        Write-Host '     Installed.'
    } else { Note 'DRIVER:none'; Write-Host '     No newer network driver on Windows Update.' }
} catch { Note ('DRIVER:error:' + `$_.Exception.Message); Write-Host "     Couldn't check Windows Update." }

Write-Host '  4. Restarting the network adapter...'
try { Restart-NetAdapter -Name `$n -Confirm:`$false -ErrorAction Stop; Note 'RESTART:ok'; Write-Host '     Done.' } catch { Note 'RESTART:error'; Write-Host "     Couldn't restart it." }
Write-Host ''; Write-Host '  All done. This window closes in a few seconds.' -ForegroundColor Green
Start-Sleep -Seconds 4
"@
    $fixPath = Join-Path $LogDir 'fix-my-internet.ps1'
    try {
        Set-Content -Path $fixPath -Value $cmd -Encoding UTF8
        Add-Event (Get-Date) "Trying to fix your internet. Dropouts during the fix are expected and won't be counted."
        $S.QuietFrom = Get-Date; $S.QuietUntil = [datetime]::MaxValue
        Set-State 'Fixing' 'Running the fix. Dropouts during the fix are not counted.' $C.Accent
        $S.FixFile = $resultFile
        $S.FixProc = Start-Process powershell.exe -Verb RunAs -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'RemoteSigned', '-File', ('"{0}"' -f $fixPath)
        $btnFix.Enabled = $false; $btnFixRes.Enabled = $false
        return
    } catch {
        $form.Cursor = [Windows.Forms.Cursors]::Default
        $S.QuietUntil = Get-Date; $S.FixProc = $null
        [void][Windows.Forms.MessageBox]::Show("Couldn't run the fix. Admin permission was declined or isn't available on this PC (common on work laptops). IT can make these changes for you.", 'Internet Fixer AI', 'OK', 'Warning')
        return
    }
}

# Called by the UI timer once the fix window closes
function Complete-QuickFix {
    $resultFile = $S.FixFile
    $form.Cursor = [Windows.Forms.Cursors]::Default
    $btnFix.Enabled = $true; $btnFixRes.Enabled = $true
    $S.QuietUntil = (Get-Date).AddSeconds(20)   # give the adapter time to reconnect
    Update-AdapterTab

    $lines = @(); try { $lines = @(Get-Content $resultFile -ErrorAction Stop) } catch {}
    $sum = @()
    $p = $lines | Where-Object { $_ -like 'POWER:*' } | Select-Object -First 1
    if ($p) { $powerCount = [int]($p.Split(':')[1]); $sum += $(if ($powerCount) { "Turned off $powerCount power-saving setting(s)." } else { 'Power saving was already off.' }) }
    if ($lines -contains 'DNS:ok') { $sum += 'Cleared the DNS cache.' }
    $drv = $lines | Where-Object { $_ -like 'DRIVER:*' } | Select-Object -First 1
    $offerDriverPage = $false
    if ($drv -like 'DRIVER:installed:*') {
        $sum += 'Installed a newer network driver from Windows Update.'
        if ($drv -match ':True$') { $sum += 'Restart your PC to finish installing it.' }
    } elseif ($drv -eq 'DRIVER:none') { $sum += 'Windows Update has no newer network driver.'; $offerDriverPage = $true }
    elseif ($drv) { $sum += "Couldn't check Windows Update for drivers."; $offerDriverPage = $true }
    if ($lines -contains 'RESTART:ok') { $sum += 'Restarted the network adapter.' }
    if (-not $sum.Count) { $sum += 'The fix window closed before it finished, so nothing may have changed.' }
    Add-Event (Get-Date) ('Fix finished. ' + ($sum -join ' '))
    $S.FixHistory.Add([pscustomobject]@{ Time = (Get-Date); Text = ('Ran Internet Fixer AI''s automatic fix. ' + ($sum -join ' ')) })

    $text = ($sum | ForEach-Object { "- $_" }) -join "`r`n"
    if ($offerDriverPage) {
        $link = Get-DriverLink
        $ask = "$text`r`n`r`nThe maker often has a newer driver than Windows Update. Open $($link.Where) now?"
        if ([Windows.Forms.MessageBox]::Show($ask, 'Fix finished', 'YesNo', 'Information') -eq 'Yes') { Open-DriverPage }
    } else {
        [void][Windows.Forms.MessageBox]::Show("$text`r`n`r`nKeep the monitor running to see if the dropouts stop.", 'Fix finished', 'OK', 'Information')
    }
}

$spinTimer = New-Object Windows.Forms.Timer
$spinTimer.Interval = 30
$spinTimer.Add_Tick({
    $Recheck.Angle = ($Recheck.Angle + 22) % 360
    $el = ((Get-Date) - $Recheck.Start).TotalMilliseconds
    if (-not $Recheck.Ran -and $el -gt 120) {
        $Recheck.Ran = $true
        Update-AdapterTab
        $txtTips.BackColor = $C.AccentSoft; $lblActive.BackColor = $C.AccentSoft
        $lstPower.BackColor = $C.AccentSoft; $lstPower.Invalidate()
    }
    if (-not $Recheck.Done -and $el -gt 900) {
        $Recheck.Done = $true; $btnRecheck.Tag.Busy = $false; $btnRecheck.Tag.Done = $true
        Set-ButtonKind $btnRecheck 'normal' 'Up to date'
        $txtTips.BackColor = $C.Surface; $lblActive.BackColor = $C.Surface; $lstPower.BackColor = $C.Surface; $lstPower.Invalidate()
    }
    $btnRecheck.Invalidate()
    if ($el -gt 2400) {
        $spinTimer.Stop()
        $btnRecheck.Tag.Done = $false; $btnRecheck.Tag.Busy = $false
        Set-ButtonKind $btnRecheck 'normal' 'Re-check'
        $Recheck.Active = $false
    }
})
function Start-Recheck {
    if ($Recheck.Active) { return }
    $Recheck.Active = $true; $Recheck.Ran = $false; $Recheck.Done = $false; $Recheck.Start = Get-Date
    $btnRecheck.Tag.Busy = $true; $btnRecheck.Tag.Done = $false
    Set-ButtonKind $btnRecheck 'normal' 'Checking...'
    $spinTimer.Start()
}
$btnRecheck.Add_Click({ Start-Recheck })

# Brief "done" tick on a button, then back to normal
function Show-ButtonDone($b, [string]$doneText) {
    if (-not $b.Tag.Orig) { $b.Tag.Orig = $b.Text }
    $b.Tag.Done = $true; Set-ButtonKind $b $b.Tag.Kind $doneText
    $t = New-Object Windows.Forms.Timer; $t.Interval = 2200; $t.Tag = $b
    $t.Add_Tick({ $this.Stop(); $bb = $this.Tag; $bb.Tag.Done = $false; Set-ButtonKind $bb $bb.Tag.Kind $bb.Tag.Orig; $this.Dispose() })
    $t.Start()
}

function Save-FullReport {
    $st = Update-Results
    $dir = Join-Path $LogDir 'Reports'
    try { if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null } } catch {}
    $file = Join-Path $dir ('Internet Service Interruption Report {0}.docx' -f (Get-Date).ToString('yyyy-MM-dd HHmm'))
    try {
        $form.Cursor = [Windows.Forms.Cursors]::WaitCursor
        New-WordReport $st (Get-DiagnosisParts $st) $file
        $form.Cursor = [Windows.Forms.Cursors]::Default
        Show-ButtonDone $btnSave 'Saved'
        $lblUpdated.Text = 'Saved to Documents\Internet Fixer AI\Reports'
        Add-Event (Get-Date) ('Report saved: ' + (Split-Path $file -Leaf))
        try { Start-Process -FilePath $file } catch {
            # no app to open .docx files: show it in File Explorer instead
            Start-Process explorer.exe ('/select,"{0}"' -f $file)
        }
    } catch {
        $form.Cursor = [Windows.Forms.Cursors]::Default
        $lblUpdated.Text = "Couldn't save the report."
        [void][Windows.Forms.MessageBox]::Show("Couldn't save the report:`r`n`r`n$_", 'Internet Fixer AI', 'OK', 'Warning')
    }
}
$btnSave.Add_Click({ Save-FullReport })

# Tray icon: notifications when the connection drops or comes back
$tray = New-Object Windows.Forms.NotifyIcon
try { $tray.Icon = $form.Icon } catch {}
$tray.Text = 'Internet Fixer AI'
$trayMenu = New-Object Windows.Forms.ContextMenuStrip
[void]$trayMenu.Items.Add('Open Internet Fixer AI', $null, { $form.Show(); if ($form.WindowState -eq 'Minimized') { $form.WindowState = 'Normal' }; $form.Activate() })
[void]$trayMenu.Items.Add('I just had a dropout', $null, { $btnMark.Tag.Hover = $false; Invoke-Mark })
[void]$trayMenu.Items.Add('-')
[void]$trayMenu.Items.Add('Exit', $null, { $form.Close() })
$tray.ContextMenuStrip = $trayMenu
$tray.Add_DoubleClick({ $form.Show(); if ($form.WindowState -eq 'Minimized') { $form.WindowState = 'Normal' }; $form.Activate() })
$tray.Add_BalloonTipClicked({ $form.Show(); if ($form.WindowState -eq 'Minimized') { $form.WindowState = 'Normal' }; $form.Activate() })
function Send-Notice([string]$title, [string]$text, [string]$kind = 'Warning') {
    if ($form.ContainsFocus -and $form.WindowState -ne 'Minimized') { return }
    try { $tray.ShowBalloonTip(6000, $title, $text, [Windows.Forms.ToolTipIcon]$kind) } catch {}
}
$btnFix.Add_Click({ Invoke-QuickFix })
$btnFixRes.Add_Click({ Invoke-QuickFix })
$btnDriver.Add_Click({ Open-DriverPage })
$btnModem.Add_Click({
    Add-Type -AssemblyName Microsoft.VisualBasic
    $detected = if ($sync.Modem -and $sync.Modem.Name) { $sync.Modem.Name } else { '' }
    $cur = if ($Settings.ModemOverride) { $Settings.ModemOverride } else { $detected }
    $ans = [Microsoft.VisualBasic.Interaction]::InputBox("Your modem or router's make and model, as it should appear in reports (for example: TP-Link Archer VR1600v).`r`n`r`nLeave it blank to use what Internet Fixer AI detects automatically" + $(if ($detected) { " ($detected)." } else { '.' }), 'Set modem', $cur)
    if ($null -eq $ans) { return }
    $ans = $ans.Trim()
    if ($ans -eq $detected) { $ans = '' }
    $Settings.ModemOverride = $ans; Save-Settings
    Update-AdapterTab
    Add-Event (Get-Date) ('Modem set to: ' + (Get-ModemText))
})
$btnDevMgr.Add_Click({ Start-Process devmgmt.msc })
$btnEvents.Add_Click({ Start-Process eventvwr.msc })

# Dock order: fill first, then edges (last added is outermost)
$form.Controls.Add($content)
$form.Controls.Add($nav)
$form.Controls.Add($header)
$form.Controls.Add($status)
$content.BringToFront()

function Update-Results {
    $st = Get-Stats
    if ($st.N) {
        $SumValues['Monitoring'].Text = ('{0}, since {1}' -f (Format-Dur ($st.End - $st.Start).TotalSeconds), $st.Start.ToString('d MMM h:mm tt'))
        $SumValues['Checks'].Text = ('{0:N0}   |   Internet lost {1:N1}%   |   Router lost {2}' -f $st.N, $st.NetLossPct, $(if (-not $NetInfo.Gateway) { 'not found' } elseif ($S.ModemAnswers) { '{0:N1}%' -f $st.GwLossPct } else { "doesn't answer ping" }))
        $SumValues['Dropouts'].Text = ('{0}   |   Total downtime {1}   |   Longest {2}   |   Average {3}' -f $st.DropCount, (Format-Dur $st.TotalDown), (Format-Dur $st.Longest), (Format-Dur $st.AvgDrop))
        $SumValues['By type'].Text = ('PC link {0}   |   Local {1}   |   Line {2}   |   Unknown {3}   |   Blips {4}' -f $st.Adapter, $st.Local, $st.Line, $st.Unknown, $st.Blips)
        $SumValues['Spikes'].Text = ('Router {0}   |   Internet {1}   |   Stalled checks {2}   |   Your marks {3}' -f $st.ModemSpikes, $st.NetSpikes, $st.Stalls, @($st.Marks).Count)
        $SumValues['Latency'].Text = ('Router avg {0} (95% under {1})   |   Internet avg {2} (95% under {3})' -f (Format-Ms $st.GwAvg), (Format-Ms $st.GwP95), (Format-Ms $st.NetAvg), (Format-Ms $st.NetP95))
        if ($NetInfo.IsWifi) { $SumValues['Connection'].Text = ('Wi-Fi   |   Signal avg {0}, lowest {1}' -f $(if ($null -ne $st.SigAvg) { "$($st.SigAvg)%" } else { 'n/a' }), $(if ($null -ne $st.SigMin) { "$($st.SigMin)%" } else { 'n/a' })) }
        else { $SumValues['Connection'].Text = 'Wired (ethernet)' }
    } else {
        foreach ($k in $SumKeys) { $SumValues[$k].Text = '' }
        $SumValues['Monitoring'].Text = 'No checks yet'
    }

    $selKey = if ($lstDrops.SelectedItems.Count) { $lstDrops.SelectedItems[0].Text } else { $null }
    $lstDrops.BeginUpdate(); $lstDrops.Items.Clear()
    for ($i = $st.Drops.Count - 1; $i -ge 0; $i--) {
        $d = $st.Drops[$i]
        $it = New-Object Windows.Forms.ListViewItem($d.Start.ToString('d MMM h:mm:ss tt'))
        [void]$it.SubItems.Add($(if ($d.End) { Format-Time $d.End } else { 'still down' }))
        [void]$it.SubItems.Add((Format-Dur $d.Seconds))
        [void]$it.SubItems.Add($d.Type)
        [void]$it.SubItems.Add($d.Notes)
        $it.Tag = ('{0} to {1}  |  {2}  |  {3}{4}' -f $d.Start.ToString('d MMM h:mm:ss tt'), $(if ($d.End) { Format-Time $d.End } else { 'still down' }), (Format-Dur $d.Seconds), $d.Type, $(if ($d.Notes) { "`r`n" + $d.Notes } else { '' }))
        $it.ToolTipText = $d.Notes
        $it.ForeColor = switch ($d.Type) { 'PC link' { $C.Local } 'Local' { $C.Local } 'Line' { $C.Line } default { $C.Ink } }
        [void]$lstDrops.Items.Add($it)
    }
    foreach ($m in @($S.Marks.ToArray())) {
        $it = New-Object Windows.Forms.ListViewItem($m.Time.ToString('d MMM h:mm:ss tt'))
        [void]$it.SubItems.Add(''); [void]$it.SubItems.Add(''); [void]$it.SubItems.Add('You noticed')
        [void]$it.SubItems.Add($m.Text); $it.ForeColor = $C.Modem
        $it.Tag = ('You marked a dropout at {0}' -f $m.Time.ToString('d MMM h:mm:ss tt')) + "`r`n" + $m.Text; $it.ToolTipText = $m.Text
        [void]$lstDrops.Items.Insert(0, $it)
    }
    if ($lstDrops.Items.Count -eq 0) {
        $it = New-Object Windows.Forms.ListViewItem('No dropouts yet'); $it.ForeColor = $C.Muted; [void]$lstDrops.Items.Add($it)
    }
    if ($selKey) {
        foreach ($it in $lstDrops.Items) { if ($it.Text -eq $selKey) { $it.Selected = $true; break } }
    }
    $lstDrops.EndUpdate()
    Set-RichText $txtDiag (Get-Diagnosis $st)
    $lblUpdated.Text = 'Updated ' + (Get-Date).ToString('h:mm:ss tt')
    $S.LastResults = Get-Date
    $st
}

# ---------------- Start / stop ----------------
function Update-InfoLine {
    $conn = if ($NetInfo.IsWifi) { 'Wi-Fi' } else { 'Wired' }
    $txt = 'Router {0}   |   Internet {1}   |   {2} via {3}' -f $(if ($NetInfo.Gateway) { $NetInfo.Gateway } else { 'not found' }), $InternetLabel, $conn, $(if ($NetInfo.Description) { $NetInfo.Description } else { $NetInfo.Adapter })
    if ($S.Samples.Count -and $NetInfo.IsWifi) {
        $last = $S.Samples[$S.Samples.Count - 1]
        if ($null -ne $last.Signal) { $txt += ('   |   Signal {0}%{1}' -f $last.Signal, $(if ($last.Channel) { ', channel ' + $last.Channel } else { '' })) }
    }
    $lblInfo.Text = $txt
}

function Update-StatusBar {
    if ($S.Running -and $S.StartedAt) {
        $lblRun.Text = ('Running {0}   |   {1:N0} checks' -f (Format-Dur ((Get-Date) - $S.StartedAt).TotalSeconds), $S.Samples.Count)
    } else {
        $lblRun.Text = ('Stopped   |   {0:N0} checks' -f $S.Samples.Count)
    }
}

function Start-Monitor {
    $S.LogPath = Join-Path $LogDir ('ping-log {0}.csv' -f (Get-Date).ToString('yyyy-MM-dd HHmm'))
    $S.Writer = New-Object IO.StreamWriter($S.LogPath, $true)
    $S.Writer.AutoFlush = $true
    $S.Writer.WriteLine('Time,RouterMs,InternetMs,Status,WifiSignal,WifiState,BSSID,Channel,VPN,InternetCheck')
    $sync.Run = $true
    $S.PS = [PowerShell]::Create()
    [void]$S.PS.AddScript($Worker).AddArgument($sync)
    [void]$S.PS.BeginInvoke()
    $S.Running = $true; $S.StateSince = Get-Date; $S.StartedAt = Get-Date
    Set-RunButton $true
    $lblLog.Text = 'Logging to ' + (Join-Path (Split-Path $LogDir -Leaf) (Split-Path $S.LogPath -Leaf)) + '   (open folder)'
    if (-not $NetInfo.Gateway) { Add-Event (Get-Date) "Couldn't find your router's address. Internet checks still run, but dropouts can't be split into Wi-Fi or line problems." }
    Add-Event (Get-Date) ('Monitoring started. Router {0}, internet {1}.' -f $(if ($NetInfo.Gateway) { $NetInfo.Gateway } else { 'not found' }), $InternetLabel)
}
function Stop-Monitor {
    $sync.Run = $false
    if ($S.PS) { try { $S.PS.Stop(); $S.PS.Dispose() } catch {}; $S.PS = $null }
    if ($S.Writer) { $S.Writer.Close(); $S.Writer = $null }
    $S.Running = $false
    Set-RunButton $false
    Set-State 'Stopped' 'Press Start to keep watching.' $C.Grey
    Add-Event (Get-Date) 'Monitoring stopped.'
    Update-StatusBar
}

$btnStart.Add_Click({ if ($S.Running) { Stop-Monitor } else { Start-Monitor } })
function Invoke-Mark {
    $now = Get-Date; $from = $now.AddSeconds(-90)
    $seen = @()
    $fails = @($S.Samples.ToArray() | Where-Object { $_.Time -ge $from -and -not $_.NetOk }).Count
    if ($fails) { $seen += "$fails failed check(s)" }
    $gaps = @($S.Gaps.ToArray() | Where-Object { $_.End -ge $from }).Count
    if ($gaps) { $seen += 'a stall in the checks' }
    $sp = @($S.Spikes.ToArray() | Where-Object { $_.Time -ge $from }).Count
    if ($sp) { $seen += "$sp latency spike(s)" }
    $vpns = @($S.Samples.ToArray() | Where-Object { $_.Time -ge $from } | ForEach-Object { $_.Vpn } | Sort-Object -Unique)
    if ($vpns.Count -gt 1) { $seen += 'a VPN change' }
    $text = if ($seen.Count) { 'In the last 90 seconds the monitor saw ' + ($seen -join ', ') + '.' } else { 'Checks were fine for the last 90 seconds, so the network connection stayed up.' }
    $S.Marks.Add([pscustomobject]@{ Time = $now; Seen = [bool]$seen.Count; Text = $text })
    Add-Event $now ('You marked a dropout. ' + $text)
    try { Add-Content -Path (Join-Path $LogDir 'dropouts.txt') -Value ('{0}  YOU MARKED A DROPOUT. {1}' -f $now.ToString('yyyy-MM-dd HH:mm:ss'), $text) } catch {}
}
$btnMark.Add_Click({ Invoke-Mark })
$lblLog.Add_Click({ Start-Process explorer.exe $LogDir })
$btnRefresh.Add_Click({ [void](Update-Results) })
$btnCopy.Add_Click({
    $st = Update-Results
    try {
        Set-ClipboardReport (Get-IspReport $st) (Get-IspReportHtml $st)
        Show-ButtonDone $btnCopy 'Copied'
        $lblUpdated.Text = 'Copied as an email. Paste it into Outlook, Gmail or your provider''s chat.'
    } catch {
        try { [Windows.Forms.Clipboard]::SetText((Get-IspReport $st)); Show-ButtonDone $btnCopy 'Copied' } catch { $lblUpdated.Text = "Couldn't copy to the clipboard. Try again." }
    }
})
$btnClear.Add_Click({
    $ok = [Windows.Forms.MessageBox]::Show('Clear this session''s results from the screen? Log files on disk are kept.', 'Clear session', 'YesNo', 'Question')
    if ($ok -eq 'Yes') {
        $S.Samples.Clear(); $S.Drops.Clear(); $S.Run.Clear(); $S.Gaps.Clear(); $S.Spikes.Clear(); $S.Marks.Clear(); $S.LastTime = $null; $S.InDrop = $false; $S.Blips = 0; $S.TcpChecks = 0; $S.OkChecks = 0; $S.QuietChecks = 0; $S.StateSince = Get-Date
        $lstEvents.Items.Clear(); $graph.Invalidate(); [void](Update-Results)
    }
})

# ---------------- UI timer ----------------
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 250
$timer.Add_Tick({
    if ($sync.Modem -and -not $S.ModemApplied) {
        $S.ModemApplied = $true
        if ($sync.Modem.Name) { Add-Event (Get-Date) ('Modem identified: {0} (from {1})' -f $sync.Modem.Name, $sync.Modem.Source) }
        if ($tabs.Selected -eq 'Adapter') { Update-AdapterTab }
    }
    if ($S.FixProc) {
        $fixDone = $false
        try { $fixDone = $S.FixProc.HasExited } catch { $fixDone = [bool](Select-String -Path $S.FixFile -Pattern '^RESTART:' -Quiet -ErrorAction SilentlyContinue) }
        if ($fixDone) { $S.FixProc = $null; Complete-QuickFix }
    }
    $got = $false; $item = $null
    while ($sync.Queue.TryDequeue([ref]$item)) { Process-Sample $item; $got = $true }
    if (-not $got) {
        if ($S.Running -and $S.LastTime -and ((Get-Date) - $S.LastTime).TotalSeconds -ge $StallSeconds -and -not (Test-Quiet (Get-Date))) {
            Set-State 'Checks stalled' ('No checks for {0}. The network may be resetting.' -f (Format-Dur ((Get-Date) - $S.LastTime).TotalSeconds)) $C.Local
            $graph.Invalidate()
        }
        return
    }
    $last = $S.Samples[$S.Samples.Count - 1]
    $since = Format-Dur ((Get-Date) - $S.StateSince).TotalSeconds

    if ($S.FixProc -or (Test-Quiet (Get-Date))) {
        Set-State 'Fixing' $(if ($S.FixProc) { 'Running the fix. Dropouts during the fix are not counted.' } else { 'Waiting for the adapter to reconnect...' }) $C.Accent
    } elseif ($S.InDrop) {
        if ($last.Status -eq 'ADAPTER') { Set-State 'PC link down' "Down for $since. This PC's own network connection dropped." $C.Local }
        elseif ($last.Status -eq 'LINE' -and $S.ModemAnswers) { Set-State 'Internet down' "Down for $since. Your router is fine, the internet past it isn't." $C.Line }
        elseif (-not $S.ModemAnswers) { Set-State 'Offline' "Down for $since. The internet can't be reached." $C.Local }
        else { Set-State 'Local dropout' "Down for $since. This PC can't reach the router." $C.Local }
    } elseif ($S.Run.Count -gt 0) {
        Set-State 'Wobbling' 'Lost a check or two...' $C.Line
    } elseif ($last.Via -eq 'tcp') {
        Set-State 'Online' "Steady for $since. Pings are blocked here, so the internet is checked over HTTPS." $C.Ok
    } else {
        Set-State 'Online' "Steady for $since" $C.Ok
    }

    if (-not $NetInfo.Gateway) { Set-Tile $tModem 'Not found' "Couldn't find the router's address" $C.Grey }
    elseif ($last.Status -eq 'ADAPTER') { Set-Tile $tModem 'Not tested' "This PC's network link is down" $C.Local }
    elseif ($last.GwOk) { Set-Tile $tModem (Format-Ms $last.GwMs) 'Answering' $C.Ok }
    elseif (-not $S.ModemAnswers -and $S.Samples.Count -gt 5) { Set-Tile $tModem 'No reply' "Your router doesn't answer ping" $C.Grey }
    else { Set-Tile $tModem 'Unreachable' 'This PC lost the router' $C.Local }

    if ($last.NetOk) { Set-Tile $tNet (Format-Ms $last.NetMs) $(if ($last.Via -eq 'tcp') { 'Pings blocked, checked over HTTPS' } else { 'Answering' }) $C.Ok }
    else { Set-Tile $tNet 'Down' 'No reply' $C.Local }

    $realChecks = $S.Samples.Count - $S.QuietChecks
    $upPct = [math]::Floor(1000.0 * $S.OkChecks / [math]::Max(1, $realChecks)) / 10
    Set-Tile $tUp ('{0:0.0}%' -f $upPct) ('{0:N0} of {1:N0} checks got through' -f $S.OkChecks, $realChecks) $(if ($upPct -ge 99.5) { $C.Ok } elseif ($upPct -ge 98) { $C.Line } else { $C.Local })

    $nd = $S.Drops.Count + $(if ($S.InDrop) { 1 } else { 0 })
    $longest = 0; foreach ($d in $S.Drops) { if ($d.Seconds -gt $longest) { $longest = $d.Seconds } }
    Set-Tile $tDrops "$nd" ($(if ($nd) { 'Longest {0}, blips {1}. See Results.' -f (Format-Dur $longest), $S.Blips } else { "None so far. Blips: $($S.Blips)" })) $(if ($nd) { $C.Line } else { $C.Ok })

    $graph.Invalidate()
    if ($S.Samples.Count % 5 -eq 0) { Update-InfoLine }
    Update-StatusBar
    Test-NetworkChange
    if ($tabs.Selected -eq 'Results' -and ((Get-Date) - $S.LastResults).TotalSeconds -ge 10) { [void](Update-Results) }
})

$form.Add_Shown({
    Write-StartLog 'window shown'
    Set-TitleBarColour
    $form.Activate()
    Select-Tab 'Live'
    Update-InfoLine
    Update-AdapterTab
    Set-State 'Starting' 'First checks coming in' $C.Grey
    Set-Tile $tModem '...' $(if ($NetInfo.Gateway) { 'Checking' } else { 'Looking for your router' }) $C.Grey
    Set-Tile $tNet '...' 'Checking' $C.Grey
    Set-Tile $tUp '...' 'Share of checks that got through' $C.Grey
    Set-Tile $tDrops '0' 'None yet' $C.Grey
    $tray.Visible = $true
    if ($Install) {
        if (Install-App) {
            Add-Event (Get-Date) 'Installed. Internet Fixer AI is now on your desktop and in the Start menu.'
            [void][Windows.Forms.MessageBox]::Show("Internet Fixer AI is installed.`r`n`r`nOpen it any time from the shortcut on your desktop or in the Start menu. Right-click the shortcut to pin it to your taskbar.", 'Internet Fixer AI', 'OK', 'Information')
        }
    }
    Start-Monitor
    Start-ModemDetect
    $timer.Start()
    Write-StartLog 'monitoring started'
})
$form.Add_FormClosing({ $timer.Stop(); $spinTimer.Stop(); if ($S.Running) { Stop-Monitor }; try { $tray.Visible = $false; $tray.Dispose() } catch {} })

Write-StartLog 'opening window'
# Close the splash first: if it is still open, Windows makes it the window's owner and closing it later closes the app too
Close-Splash
try { [void]$form.ShowDialog() } catch { Write-StartLog "window error: $_"; Close-Splash; [void][Windows.Forms.MessageBox]::Show("Internet Fixer AI hit a problem:`r`n`r`n$_", 'Internet Fixer AI', 'OK', 'Error') }
Write-StartLog 'window closed, exiting'

# Fully exit so nothing is left running in the background
try { $timer.Stop(); $spinTimer.Stop() } catch {}
try { if ($S.PS) { $S.PS.Stop(); $S.PS.Dispose() } } catch {}
try { $tray.Visible = $false; $tray.Dispose() } catch {}
try { $AppMutex.ReleaseMutex() } catch {}
[Environment]::Exit(0)
