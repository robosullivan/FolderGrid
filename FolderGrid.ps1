# Auto-relaunch in STA mode and pass foreground focus to the new window (for PowerShell 7)
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    Add-Type -Name FocusFix -Namespace Native -MemberDefinition '[DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int dwProcessId);'
    $Exe = (Get-Process -Id $PID).Path
    $ArgsList = @("-NoProfile", "-Sta", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
    $Proc = Start-Process -FilePath $Exe -ArgumentList $ArgsList -WindowStyle Hidden -PassThru
    if ($Proc) { [void][Native.FocusFix]::AllowSetForegroundWindow($Proc.Id) }
    exit
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
try { [System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException) } catch {}

if (-not ([System.Management.Automation.PSTypeName]'Native.Win32').Type) {
    Add-Type -Name Win32 -Namespace Native -MemberDefinition '
        [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
        [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr hWnd, uint gaFlags);
        [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
        [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr hIcon);
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    '
}

# Double-buffered shimmer panel (Universal PS 5.1 & PS 7+ assembly resolver)
if (-not ([System.Management.Automation.PSTypeName]'ShimmerPanelV3').Type) {
    $RefAssemblies = @(
        [System.Windows.Forms.Panel].Assembly.Location,
        [System.Drawing.Color].Assembly.Location,
        [System.Drawing.Drawing2D.LinearGradientBrush].Assembly.Location,
        [System.ComponentModel.Component].Assembly.Location
    ) | Where-Object { $_ } | Select-Object -Unique

    Add-Type -ReferencedAssemblies $RefAssemblies -TypeDefinition @"
using System; using System.Drawing; using System.Drawing.Drawing2D; using System.Windows.Forms;
public class ShimmerPanelV3 : Panel {
    public float ShimmerPos = -1f;
    public ShimmerPanelV3() {
        DoubleBuffered = true;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);
    }
    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);
        if (ShimmerPos < 0f || ShimmerPos > 1f) return;
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        float bw = Width * 0.55f, sx = -bw + (Width + bw * 2f) * ShimmerPos;
        using (var br = new LinearGradientBrush(new PointF(sx, 0), new PointF(sx + bw, Height * 0.35f), Color.Transparent, Color.Transparent)) {
            br.InterpolationColors = new ColorBlend {
                Colors = new[] { Color.FromArgb(0,255,255,255), Color.FromArgb(45,255,255,255), Color.FromArgb(0,255,255,255) },
                Positions = new[] { 0f, 0.5f, 1f }
            };
            e.Graphics.FillRectangle(br, new RectangleF(sx, 0, bw, Height));
        }
    }
}
"@
}

$ScriptDir  = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$ConfigPath = Join-Path $ScriptDir "foldergrid_config_01.json"
$Rows = 4; $Cols = 5

$Palettes = @{
    Slate   = @{ Base = @(52, 60, 74);   Dark = @(34, 40, 50) }
    Blue    = @{ Base = @(34, 88, 156);  Dark = @(22, 58, 106) }
    Teal    = @{ Base = @(28, 118, 114); Dark = @(18, 78, 76) }
    Emerald = @{ Base = @(34, 118, 68);  Dark = @(20, 76, 42) }
    Gold    = @{ Base = @(164, 124, 28); Dark = @(108, 78, 16) }
    Orange  = @{ Base = @(178, 86, 32);  Dark = @(118, 54, 18) }
    Pink    = @{ Base = @(168, 52, 110); Dark = @(114, 32, 74) }
    Purple  = @{ Base = @(106, 58, 160); Dark = @(68, 36, 108) }
}
$ColorNames = @("Slate", "Blue", "Teal", "Emerald", "Gold", "Orange", "Pink", "Purple")
# UI & Graphics Helpers
$script:FontCache = @{}
function Get-CachedFont([float]$Size, [System.Drawing.FontStyle]$Style = [System.Drawing.FontStyle]::Regular) {
    $Key = "$Size|$([int]$Style)"
    if (-not $script:FontCache.ContainsKey($Key)) { $script:FontCache[$Key] = New-Object System.Drawing.Font("Segoe UI", $Size, $Style) }
    return $script:FontCache[$Key]
}
function New-Rgb([int]$R, [int]$G, [int]$B) { [System.Drawing.Color]::FromArgb($R, $G, $B) }
function Get-Color($Arr) { New-Rgb $Arr[0] $Arr[1] $Arr[2] }
function Get-BrighterColor($C, $Boost = 26) { New-Rgb ([Math]::Min(255, $C.R + $Boost)) ([Math]::Min(255, $C.G + $Boost)) ([Math]::Min(255, $C.B + $Boost)) }
function New-UiLabel($Parent, $X = 0, $Y = 0, $W = 0, $H = 0, $Text = "", $Align = "MiddleCenter", [switch]$Transparent) {
    $L = New-Object System.Windows.Forms.Label
    $L.Text = $Text; $L.TextAlign = $Align; $L.UseCompatibleTextRendering = $false
    $L.Location = New-Object System.Drawing.Point($X, $Y)
    if ($W -gt 0) { $L.Size = New-Object System.Drawing.Size($W, $H) } else { $L.AutoSize = $true }
    if ($Transparent) { $L.BackColor = [System.Drawing.Color]::Transparent }
    $Parent.Controls.Add($L); return $L
}

function New-UiButton($Parent, $X, $Y, $W, $H, $Text = "", $Bg = $null) {
    $B = New-Object System.Windows.Forms.Button
    $B.Location = New-Object System.Drawing.Point($X, $Y); $B.Size = New-Object System.Drawing.Size($W, $H)
    $B.Text = $Text; $B.FlatStyle = "Flat"; $B.FlatAppearance.BorderSize = 0; $B.TabStop = $false
    $B.Cursor = [System.Windows.Forms.Cursors]::Hand; $B.UseCompatibleTextRendering = $false
    if ($Bg) { $B.BackColor = $Bg; $B.ForeColor = [System.Drawing.Color]::White }
    $Parent.Controls.Add($B); return $B
}

function Set-RoundedRegion($Ctrl, $Radius = 14) {
    $Path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $W = $Ctrl.Width; $H = $Ctrl.Height; $D = $Radius * 2
    $Path.AddArc(0, 0, $D, $D, 180, 90); $Path.AddArc($W - $D, 0, $D, $D, 270, 90)
    $Path.AddArc($W - $D, $H - $D, $D, $D, 0, 90); $Path.AddArc(0, $H - $D, $D, $D, 90, 90)
    $Path.CloseFigure()
    if ($Ctrl.Region) { $Ctrl.Region.Dispose() }
    $Ctrl.Region = New-Object System.Drawing.Region($Path); $Path.Dispose()
}

function Format-SingleFilter([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return "*.pdf" }
    $Clean = ($Raw -split '[;,\s]+')[0].Trim()
    if (-not $Clean) { return "*.pdf" }
    if ($Clean -notmatch '[\*\?]' -and $Clean.StartsWith('.')) { $Clean = "*$Clean" }
    return $Clean
}

# Config Initialization & Migration
function New-DefaultConfig {
    $Grid = for ($r = 0; $r -lt $Rows; $r++) {
        for ($c = 0; $c -lt $Cols; $c++) {
            [PSCustomObject]@{ Row = $r; Col = $c; Title = ""; Path = ""; Filter = "*.pdf"; Recurse = $false; Offset = 0; WarnAt = 5; Color = "Slate" }
        }
    }
    [PSCustomObject]@{
        PollSeconds = 300; SetupMode = $true; LightMode = $false; FullScreen = $false; GridLines = "Off"
        Headers = @("") * $Cols; Cards = @($Grid)
    }
}

if (Test-Path -LiteralPath $ConfigPath) {
    $Config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
    if ($null -eq $Config.PollSeconds -or $Config.PollSeconds -lt 10) { $Config | Add-Member PollSeconds 300 -Force }
    if ($null -eq $Config.FullScreen) { $Config | Add-Member FullScreen $false }
    if (-not $Config.GridLines) { $Config | Add-Member GridLines "Off" }

    $Headers = for ($c = 0; $c -lt $Cols; $c++) {
        if ($null -ne $Config.Headers -and $c -lt $Config.Headers.Count) { [string]$Config.Headers[$c] }
        elseif ($null -ne $Config.PSObject.Properties["Header$c"]) { [string]$Config."Header$c" }
        else { "" }
    }
    $Config | Add-Member Headers @($Headers) -Force

    $Map = @{}
    foreach ($Card in $Config.Cards) {
        if ($null -eq $Card.Recurse) { $Card | Add-Member Recurse $false }
        $Card.Filter = Format-SingleFilter $Card.Filter
        $Map["$($Card.Row),$($Card.Col)"] = $Card
    }
    $Synced = for ($r = 0; $r -lt $Rows; $r++) {
        for ($c = 0; $c -lt $Cols; $c++) {
            if ($Map.ContainsKey("$r,$c")) { $Map["$r,$c"] }
            else { [PSCustomObject]@{ Row = $r; Col = $c; Title = ""; Path = ""; Filter = "*.pdf"; Recurse = $false; Offset = 0; WarnAt = 5; Color = "Slate" } }
        }
    }
    $Config.Cards = @($Synced)
    $HasActiveCards = ($Config.Cards | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Path) }).Count -gt 0
    $Config.SetupMode = -not $HasActiveCards
} else {
    $Config = New-DefaultConfig
}

function Save-Config { $Config | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ConfigPath -Encoding UTF8 }
# Dynamic Tray Icon Generator
function New-StatusIcon([int]$Alerts) {
    $Bmp = New-Object System.Drawing.Bitmap(16, 16)
    $G = [System.Drawing.Graphics]::FromImage($Bmp)
    $G.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $G.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $G.Clear([System.Drawing.Color]::Transparent)
    $Bg = if ($Alerts -gt 0) { New-Rgb 215 52 62 } else { New-Rgb 46 165 105 }
    $Brush = New-Object System.Drawing.SolidBrush($Bg); $G.FillRectangle($Brush, 1, 1, 14, 14)
    $Pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(230, 255, 255, 255), 1); $G.DrawRectangle($Pen, 1, 1, 13, 13)

    if ($Alerts -gt 0) {
        $Txt = if ($Alerts -gt 99) { "99" } else { "$Alerts" }
        $Font = Get-CachedFont $(if ($Txt.Length -gt 1) { 6.5 } else { 8.5 }) ([System.Drawing.FontStyle]::Bold)
        $Sf = New-Object System.Drawing.StringFormat
        $Sf.Alignment = [System.Drawing.StringAlignment]::Center
        $Sf.LineAlignment = [System.Drawing.StringAlignment]::Center
        $G.DrawString($Txt, $Font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF(0, 0, 16, 16)), $Sf)
        $Sf.Dispose()
    }
    if ($Alerts -le 0) {
        $G.DrawLine($Pen, 8, 2, 8, 13); $G.DrawLine($Pen, 2, 8, 13, 8)
    }
    $Brush.Dispose(); $Pen.Dispose(); $G.Dispose()
    $HIcon = $Bmp.GetHicon(); $Icon = [System.Drawing.Icon]::FromHandle($HIcon).Clone()
    [void][Native.Win32]::DestroyIcon($HIcon); $Bmp.Dispose(); return $Icon
}

# Main Window & Header Bar
$script:GridMetrics = @{ PadX = 16; GapX = 12; GapY = 12; GridTop = 50; CardW = 156; CardH = 92; HdrTop = 42 }
$Form = New-Object System.Windows.Forms.Form
$Form.Text = "FolderGrid"; $Form.ClientSize = New-Object System.Drawing.Size(860, 508)
$Form.StartPosition = "CenterScreen"; $Form.FormBorderStyle = "FixedSingle"; $Form.MaximizeBox = $false; $Form.KeyPreview = $true
$Form.Add_Deactivate({ $Form.ActiveControl = $null })
$Form.Add_Paint({
    param($s, $e)
    if ($Config.GridLines -eq "Off") { return }
    $Pen = New-Object System.Drawing.Pen($(if ($Config.LightMode) { New-Rgb 172 182 198 } else { New-Rgb 58 66 82 }), 1)
    $Pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dot; $M = $script:GridMetrics
    $StartY = if ($HeaderLabels.Count -gt 0 -and $HeaderLabels[0].Visible) { $M.HdrTop + 8 } else { $M.GridTop }
    $EndY   = $M.GridTop + ($Rows * $M.CardH) + (($Rows - 1) * $M.GapY)
    $EndX   = $M.PadX + ($Cols * $M.CardW) + (($Cols - 1) * $M.GapX)
    if ($Config.GridLines -eq "Vertical") {
        for ($c = 1; $c -lt $Cols; $c++) {
            $X = $M.PadX + ($c * $M.CardW) + (($c - 1) * $M.GapX) + [int]($M.GapX / 2)
            $e.Graphics.DrawLine($Pen, $X, $StartY, $X, $EndY)
        }
    } else {
        for ($r = 1; $r -lt $Rows; $r++) {
            $Y = $M.GridTop + ($r * $M.CardH) + (($r - 1) * $M.GapY) + [int]($M.GapY / 2)
            $e.Graphics.DrawLine($Pen, $M.PadX, $Y, $EndX, $Y)
        }
    }
    $Pen.Dispose()
})

$Header = New-Object System.Windows.Forms.Panel; $Header.Dock = "Top"; $Header.Height = 38
$Header.Add_Paint({
    param($s, $e)
    $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $Pen = New-Object System.Drawing.Pen($(if ($Config.LightMode) { New-Rgb 195 202 214 } else { New-Rgb 48 54 66 }), 1)
    $e.Graphics.DrawLine($Pen, 0, ($s.Height - 1), $s.Width, ($s.Height - 1)); $Pen.Dispose()
    $Brush = New-Object System.Drawing.SolidBrush($(if ($Config.SetupMode) { New-Rgb 235 105 112 } else { New-Rgb 95 215 150 }))
    $e.Graphics.FillEllipse($Brush, 16, 15, 8, 8); $Brush.Dispose()
})
$Form.Controls.Add($Header)

$LiveStateLbl = New-UiLabel $Header 28 11 44 18 "" "MiddleLeft"; $LiveStateLbl.Font = Get-CachedFont 9 ([System.Drawing.FontStyle]::Bold)
$ModeBtn      = New-UiButton $Header 76 7 30 24
$ThemeBtn     = New-UiButton $Header 112 7 30 24
$SizeBtn      = New-UiButton $Header 148 7 30 24
$LinesBtn     = New-UiButton $Header 208 7 82 24 "Lines: Off"
$FallbackBtn  = New-UiButton $Header 296 7 90 24 "Fallback: 5m"
$ResetBtn     = New-UiButton $Header 392 7 54 24 "Reset" (New-Rgb 95 42 46)
$StatusLbl    = New-UiLabel $Header 640 11 136 18 "" "MiddleRight"; $StatusLbl.Font = Get-CachedFont 8.5
$RefreshBtn   = New-UiButton $Header 782 7 30 24
$HelpBtn      = New-UiButton $Header 816 7 28 24 "?"; $HelpBtn.Font = Get-CachedFont 9 ([System.Drawing.FontStyle]::Bold)

# Vector Header Icons
$ModeBtn.Add_Paint({
    param($s, $e)
    if ($Config.SetupMode) { return }
    $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias; $P = New-Object System.Drawing.Pen($s.ForeColor, 1.5)
    $e.Graphics.DrawLine($P, 8, 9, 22, 9); $e.Graphics.DrawEllipse($P, 11, 7, 4, 4)
    $e.Graphics.DrawLine($P, 8, 15, 22, 15); $e.Graphics.DrawEllipse($P, 16, 13, 4, 4); $P.Dispose()
})
$ThemeBtn.Add_Paint({
    param($s, $e)
    $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    if (-not $Config.LightMode) {
        $P = New-Object System.Drawing.Pen($s.ForeColor, 1.5)
        $e.Graphics.DrawEllipse($P, 11, 8, 8, 8)
        $e.Graphics.DrawLine($P, 15, 4, 15, 6); $e.Graphics.DrawLine($P, 15, 18, 15, 20)
        $e.Graphics.DrawLine($P, 7, 12, 9, 12); $e.Graphics.DrawLine($P, 21, 12, 23, 12); $P.Dispose()
    } else {
        $B = New-Object System.Drawing.SolidBrush($s.ForeColor)
        $e.Graphics.FillEllipse($B, 10, 7, 10, 10); $B.Dispose()
    }
})
$SizeBtn.Add_Paint({
    param($s, $e)
    $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias; $P = New-Object System.Drawing.Pen($s.ForeColor, 1.5)
    $Pts = if (-not $Config.FullScreen) { @(@(9,11,9,7,13,7), @(21,13,21,17,17,17)) } else { @(@(13,7,13,11,9,11), @(17,17,17,13,21,13)) }
    foreach ($A in $Pts) { $e.Graphics.DrawLines($P, [System.Drawing.Point[]]@((New-Object System.Drawing.Point $A[0],$A[1]),(New-Object System.Drawing.Point $A[2],$A[3]),(New-Object System.Drawing.Point $A[4],$A[5]))) }
    $P.Dispose()
})
$RefreshBtn.Add_Paint({
    param($s, $e)
    $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias; $P = New-Object System.Drawing.Pen($s.ForeColor, 1.5)
    $e.Graphics.DrawArc($P, 9, 6, 12, 12, 35, 290)
    $e.Graphics.DrawLines($P, [System.Drawing.Point[]]@((New-Object System.Drawing.Point 18,5),(New-Object System.Drawing.Point 21,8),(New-Object System.Drawing.Point 17,9))); $P.Dispose()
})

# System Tray Icon
$NotifyIcon = New-Object System.Windows.Forms.NotifyIcon
$NotifyIcon.Icon = New-StatusIcon 0; $NotifyIcon.Visible = $true
function Hide-ToTray { $Form.Hide() }
function Restore-FromTray { $Form.Show(); $Form.WindowState = "Normal"; $Form.Activate() }
$NotifyIcon.Add_MouseClick({ param($s, $e) if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { if ($Form.Visible) { Hide-ToTray } else { Restore-FromTray } } })
# Dynamic Column Headers & Setup Dialogs
$HeaderLabels = for ($c = 0; $c -lt $Cols; $c++) {
    $HLbl = New-UiLabel $Form 0 0 100 22 "" "BottomCenter" -Transparent
    $ColIdx = $c
    $HLbl.Add_Click({
        if (-not $Config.SetupMode) { return }
        $Dlg = New-Object System.Windows.Forms.Form
        $Dlg.Text = "Workflow Column $($ColIdx + 1) Name"; $Dlg.ClientSize = New-Object System.Drawing.Size(340, 125)
        $Dlg.StartPosition = "CenterParent"; $Dlg.BackColor = New-Rgb 32 35 42; $Dlg.ForeColor = [System.Drawing.Color]::White
        $Dlg.FormBorderStyle = "FixedDialog"; $Dlg.MaximizeBox = $false; $Dlg.MinimizeBox = $false

        $Txt = New-Object System.Windows.Forms.TextBox; $Txt.Text = $Config.Headers[$ColIdx]
        $Txt.Location = New-Object System.Drawing.Point(18, 22); $Txt.Size = New-Object System.Drawing.Size(302, 24)
        $OkBtn  = New-UiButton $Dlg 18 65 105 28 "Save Name" (New-Rgb 46 110 74)
        $ClrBtn = New-UiButton $Dlg 132 65 80 28 "Clear" (New-Rgb 70 70 78)
        $CancelBtn = New-UiButton $Dlg 220 65 100 28 "Cancel" (New-Rgb 54 58 68)
        $OkBtn.Add_Click({ $Config.Headers[$ColIdx] = $Txt.Text.Trim(); Save-Config; $Dlg.Close() })
        $ClrBtn.Add_Click({ $Config.Headers[$ColIdx] = ""; Save-Config; $Dlg.Close() })
        $CancelBtn.Add_Click({ $Dlg.Close() })
        $Dlg.AcceptButton = $OkBtn; $Dlg.CancelButton = $CancelBtn
        $Dlg.Controls.Add($Txt); [void]$Dlg.ShowDialog($Form); $Dlg.Dispose(); Apply-WindowScale; & $RefreshUI
    }.GetNewClosure())
    $HLbl
}

function Edit-CardDialog($CardData) {
    $Dlg = New-Object System.Windows.Forms.Form
    $Dlg.Text = "Configure Folder Card"; $Dlg.ClientSize = New-Object System.Drawing.Size(410, 305)
    $Dlg.StartPosition = "CenterParent"; $Dlg.BackColor = New-Rgb 32 35 42; $Dlg.ForeColor = [System.Drawing.Color]::White
    $Dlg.FormBorderStyle = "FixedDialog"; $Dlg.MaximizeBox = $false; $Dlg.MinimizeBox = $false

    foreach ($L in @(@("Folder Path:",20,15),@("Card Title:",20,68),@("Card Color:",252,68),@("Single File Filter:",20,122),@("Count Offset:",152,122),@("Red Alert At:",270,122))) {
        [void](New-UiLabel $Dlg $L[1] $L[2] 0 0 $L[0] "MiddleLeft")
    }

    $PathTxt = New-Object System.Windows.Forms.TextBox; $PathTxt.Text = $CardData.Path; $PathTxt.Location = New-Object System.Drawing.Point(20, 35); $PathTxt.Size = New-Object System.Drawing.Size(280, 23)
    $BrowseBtn = New-UiButton $Dlg 308 34 80 25 "Browse..." (New-Rgb 70 70 78)
    $TitleTxt = New-Object System.Windows.Forms.TextBox; $TitleTxt.Text = $CardData.Title; $TitleTxt.Location = New-Object System.Drawing.Point(20, 88); $TitleTxt.Size = New-Object System.Drawing.Size(220, 23)

    $ColorBox = New-Object System.Windows.Forms.ComboBox; $ColorBox.Location = New-Object System.Drawing.Point(252, 88); $ColorBox.Size = New-Object System.Drawing.Size(136, 23); $ColorBox.DropDownStyle = "DropDownList"
    [void]$ColorBox.Items.AddRange($ColorNames)
    $ColorBox.SelectedItem = if ($CardData.Color -and $Palettes.ContainsKey($CardData.Color)) { $CardData.Color } else { "Slate" }

    $FilterBox = New-Object System.Windows.Forms.ComboBox; $FilterBox.Location = New-Object System.Drawing.Point(20, 142); $FilterBox.Size = New-Object System.Drawing.Size(115, 23)
    [void]$FilterBox.Items.AddRange(@("*.pdf", "*.xlsx", "*.xls", "*.csv", "*.msg", "*.docx", "*.*")); $FilterBox.Text = Format-SingleFilter $CardData.Filter
    $FilterBox.Add_KeyPress({ param($s, $e) if ($e.KeyChar -eq ';' -or $e.KeyChar -eq ',') { $e.Handled = $true } })
    $FilterBox.Add_TextChanged({ if ($FilterBox.Text -match '[;,]') { $FilterBox.Text = Format-SingleFilter $FilterBox.Text; $FilterBox.SelectionStart = $FilterBox.Text.Length } })

    $OffsetNum = New-Object System.Windows.Forms.NumericUpDown; $OffsetNum.Minimum = -50; $OffsetNum.Maximum = 50; $OffsetNum.Value = $CardData.Offset; $OffsetNum.Location = New-Object System.Drawing.Point(152, 142); $OffsetNum.Size = New-Object System.Drawing.Size(100, 23)
    $WarnNum = New-Object System.Windows.Forms.NumericUpDown; $WarnNum.Minimum = 1; $WarnNum.Maximum = 9999; $WarnNum.Value = if ($CardData.WarnAt -gt 0) { $CardData.WarnAt } else { 5 }; $WarnNum.Location = New-Object System.Drawing.Point(270, 142); $WarnNum.Size = New-Object System.Drawing.Size(118, 23)

    $RecurseChk = New-Object System.Windows.Forms.CheckBox; $RecurseChk.Text = "Include files in subfolders"; $RecurseChk.Checked = [bool]$CardData.Recurse
    $RecurseChk.Location = New-Object System.Drawing.Point(20, 180); $RecurseChk.Size = New-Object System.Drawing.Size(250, 24); $RecurseChk.ForeColor = [System.Drawing.Color]::Gainsboro

    $BrowseBtn.Add_Click({
        $FB = New-Object System.Windows.Forms.OpenFileDialog
        $FB.Title = "Select Folder"
        $FB.Filter = "Folders|`n"
        $FB.AddExtension = $false
        $FB.CheckFileExists = $false
        $FB.CheckPathExists = $true
        $FB.DereferenceLinks = $true
        $FB.Multiselect = $false
        $FB.ValidateNames = $false
        $FB.FileName = "Select Folder"
        if ($PathTxt.Text -and (Test-Path -LiteralPath $PathTxt.Text)) {
            $FB.InitialDirectory = $PathTxt.Text
        }
        if ($FB.ShowDialog($Dlg) -eq "OK") {
            $Picked = Split-Path -Path $FB.FileName -Parent
            if ($Picked) {
                $PathTxt.Text = $Picked
                if (-not $TitleTxt.Text) { $TitleTxt.Text = Split-Path $Picked -Leaf }
            }
        }
        $FB.Dispose()
    })

    $SaveBtn = New-UiButton $Dlg 20 224 110 30 "Save Card" (New-Rgb 46 110 74)
    $ClearBtn = New-UiButton $Dlg 140 224 100 30 "Clear Slot" (New-Rgb 70 70 78)
    $CancelBtn = New-UiButton $Dlg 250 224 138 30 "Cancel" (New-Rgb 54 58 68)
    $SaveBtn.Add_Click({
        $CardData.Path = $PathTxt.Text.Trim()
        $CardData.Title = if ($TitleTxt.Text.Trim()) { $TitleTxt.Text.Trim() } elseif ($CardData.Path) { Split-Path $CardData.Path -Leaf } else { "" }
        $CardData.Color = $ColorBox.SelectedItem; $CardData.Filter = Format-SingleFilter $FilterBox.Text
        $CardData.Offset = [int]$OffsetNum.Value; $CardData.WarnAt = [int]$WarnNum.Value; $CardData.Recurse = [bool]$RecurseChk.Checked
        Save-Config; $Dlg.Close()
    })
    $ClearBtn.Add_Click({ $CardData.Path = ""; $CardData.Title = ""; $CardData.Offset = 0; $CardData.Color = "Slate"; $CardData.Recurse = $false; Save-Config; $Dlg.Close() })
    $CancelBtn.Add_Click({ $Dlg.Close() })
    $Dlg.AcceptButton = $SaveBtn; $Dlg.CancelButton = $CancelBtn

    $Dlg.Controls.AddRange(@($PathTxt, $TitleTxt, $ColorBox, $FilterBox, $OffsetNum, $WarnNum, $RecurseChk))
    [void]$Dlg.ShowDialog($Form); $Dlg.Dispose()
}
# Card Grid & Drag-Drop Handlers
$CardControls = for ($i = 0; $i -lt $Config.Cards.Count; $i++) {
    $Panel = New-Object ShimmerPanelV3; $Panel.AllowDrop = $true
    $TitleLbl = New-UiLabel $Panel 0 0 100 20 "" "MiddleCenter" -Transparent
    $CountLbl = New-UiLabel $Panel 0 0 100 40 "" "MiddleCenter" -Transparent
    $SubLbl   = New-UiLabel $Panel 0 0 100 20 "" "MiddleCenter" -Transparent
    $Idx = $i

    $ClickHandler = {
        $C = $Config.Cards[$Idx]
        if ($Config.SetupMode) { Edit-CardDialog $C; & $RefreshUI }
        elseif ($C.Path) { Start-Process "explorer.exe" "`"$($C.Path)`"" }
    }.GetNewClosure()

    $Panel.Add_DragEnter({ param($s, $e) $e.Effect = if ($Config.SetupMode -and $e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) { [System.Windows.Forms.DragDropEffects]::Link } else { [System.Windows.Forms.DragDropEffects]::None } })
    $Panel.Add_DragDrop({
        param($s, $e)
        if (-not $Config.SetupMode) { return }
        $Items = $e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
        if (-not $Items -or $Items.Count -eq 0) { return }
        $C = $Config.Cards[$Idx]; $First = $Items[0]
        if (Test-Path -LiteralPath $First -PathType Container) { $C.Path = $First; $C.Title = Split-Path $First -Leaf }
        elseif (Test-Path -LiteralPath $First -PathType Leaf) {
            $Dir = Split-Path $First -Parent; $Ext = [System.IO.Path]::GetExtension($First)
            $C.Path = $Dir; $C.Title = Split-Path $Dir -Leaf; $C.Filter = Format-SingleFilter $(if ($Ext) { "*$Ext" } else { "*.*" })
        }
        Save-Config; & $RefreshUI; $Panel.ShimmerPos = 0.0; $ShimmerTimer.Start()
    }.GetNewClosure())

    foreach ($Ctrl in @($Panel, $TitleLbl, $CountLbl, $SubLbl)) { $Ctrl.Add_Click($ClickHandler) }
    $Form.Controls.Add($Panel)
    @{ Data = $Config.Cards[$i]; Panel = $Panel; Title = $TitleLbl; Count = $CountLbl; Sub = $SubLbl; LastCount = $null; BaseColor = (New-Rgb 52 60 74); IsActive = $false; IsHovered = $false }
}

# Real-Time FileSystemWatcher & Reusable Background Runspace
$script:Watchers = @(); $script:PendingWatcherRefresh = $false; $script:NeedsWatcherRebuild = $false; $script:BgWorker = $null; $script:QueuedRefresh = $false
$script:ScanRunspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
$script:ScanRunspace.Open()

$WatcherDebounceTimer = New-Object System.Windows.Forms.Timer; $WatcherDebounceTimer.Interval = 350
$WatcherDebounceTimer.Add_Tick({ $WatcherDebounceTimer.Stop(); if ($script:PendingWatcherRefresh -and -not $Config.SetupMode) { $script:PendingWatcherRefresh = $false; & $RefreshUI } })
$WatcherEventAction = { $script:PendingWatcherRefresh = $true; $WatcherDebounceTimer.Stop(); $WatcherDebounceTimer.Start() }
$WatcherErrorAction = { $script:NeedsWatcherRebuild = $true; $script:PendingWatcherRefresh = $true; $WatcherDebounceTimer.Stop(); $WatcherDebounceTimer.Start() }

function Clear-Watchers {
    foreach ($W in $script:Watchers) { try { $W.EnableRaisingEvents = $false; $W.Dispose() } catch {} }
    $script:Watchers = @()
}

function Sync-Watchers {
    Clear-Watchers; $script:NeedsWatcherRebuild = $false
    if ($Config.SetupMode) { return }
    $Unique = @{}
    foreach ($C in $Config.Cards) {
        if (-not [string]::IsNullOrWhiteSpace($C.Path) -and (Test-Path -LiteralPath $C.Path -PathType Container)) {
            $Key = $C.Path.ToLower().TrimEnd('\'); $Flt = Format-SingleFilter $C.Filter
            if (-not $Unique.ContainsKey($Key)) { $Unique[$Key] = @{ Path = $C.Path; Recurse = [bool]$C.Recurse; Filter = $Flt } }
            else { if ($C.Recurse) { $Unique[$Key].Recurse = $true }; if ($Unique[$Key].Filter -ne $Flt) { $Unique[$Key].Filter = "*.*" } }
        }
    }
    foreach ($Entry in $Unique.Values) {
        try {
            $Fsw = New-Object System.IO.FileSystemWatcher
            $Fsw.Path = $Entry.Path; $Fsw.Filter = $Entry.Filter; $Fsw.IncludeSubdirectories = $Entry.Recurse
            $Fsw.InternalBufferSize = 32768
            $Fsw.NotifyFilter = [System.IO.NotifyFilters]::FileName -bor [System.IO.NotifyFilters]::DirectoryName
            $Fsw.SynchronizingObject = $Form
            $Fsw.Add_Created($WatcherEventAction); $Fsw.Add_Deleted($WatcherEventAction); $Fsw.Add_Renamed($WatcherEventAction); $Fsw.Add_Error($WatcherErrorAction)
            $Fsw.EnableRaisingEvents = $true; $script:Watchers += $Fsw
        } catch {}
    }
}

$BgScanScript = {
    param($Jobs)
    $Results = @{}
    foreach ($Job in $Jobs) {
        if ([string]::IsNullOrWhiteSpace($Job.Path) -or -not [System.IO.Directory]::Exists($Job.Path)) {
            $Results[$Job.Index] = @{ Exists = $false; Count = 0 }; continue
        }
        $Count = 0
        if (-not $Job.Recurse) {
            try { foreach ($F in [System.IO.Directory]::EnumerateFiles($Job.Path, $Job.Pattern, [System.IO.SearchOption]::TopDirectoryOnly)) { $Count++ } } catch {}
        } else {
            $Dirs = New-Object System.Collections.Generic.Stack[string]; $Dirs.Push($Job.Path)
            while ($Dirs.Count -gt 0) {
                $Cur = $Dirs.Pop()
                try {
                    foreach ($F in [System.IO.Directory]::EnumerateFiles($Cur, $Job.Pattern, [System.IO.SearchOption]::TopDirectoryOnly)) { $Count++ }
                    foreach ($Sub in [System.IO.Directory]::EnumerateDirectories($Cur)) { $Dirs.Push($Sub) }
                } catch {}
            }
        }
        $Results[$Job.Index] = @{ Exists = $true; Count = $Count }
    }
    return $Results
}
# Hover & Shimmer Timers
$HoverTimer = New-Object System.Windows.Forms.Timer; $HoverTimer.Interval = 50
$HoverTimer.Add_Tick({
    if (-not $Form.Visible -or $Form.WindowState -eq "Minimized") { return }
    $Pos = $Form.PointToClient([System.Windows.Forms.Cursor]::Position)
    foreach ($Item in $CardControls) {
        $Hov = $Item.IsActive -and $Item.Panel.Bounds.Contains($Pos)
        if ($Hov -ne $Item.IsHovered) { $Item.IsHovered = $Hov; $Item.Panel.BackColor = if ($Hov) { Get-BrighterColor $Item.BaseColor } else { $Item.BaseColor } }
    }
})

$ShimmerTimer = New-Object System.Windows.Forms.Timer; $ShimmerTimer.Interval = 28
$ShimmerTimer.Add_Tick({
    $Active = $false
    foreach ($Item in $CardControls) {
        if ($Item.Panel.ShimmerPos -ge 0) {
            $Active = $true; $Item.Panel.ShimmerPos += 0.055
            if ($Item.Panel.ShimmerPos -gt 1.0) { $Item.Panel.ShimmerPos = -1.0 }
            $Item.Panel.Invalidate()
        }
    }
    if (-not $Active) { $ShimmerTimer.Stop() }
})

# Window Scaling & UI Refresh
function Apply-WindowScale {
    $Scr = [System.Windows.Forms.Screen]::FromControl($Form).WorkingArea; $Form.WindowState = "Normal"
    if ($Config.FullScreen) { $Form.Location = New-Object System.Drawing.Point($Scr.X, $Scr.Y); $Form.Size = New-Object System.Drawing.Size($Scr.Width, $Scr.Height) }
    else {
        $Form.ClientSize = New-Object System.Drawing.Size(860, 508)
        $Form.Location = New-Object System.Drawing.Point(($Scr.X + [int](($Scr.Width - $Form.Width) / 2)), ($Scr.Y + [int](($Scr.Height - $Form.Height) / 2)))
    }
    $W = $Form.ClientSize.Width; $H = $Form.ClientSize.Height
    $HelpBtn.Location = New-Object System.Drawing.Point(($W - 44), 7)
    if ($Config.SetupMode) { $StatusLbl.Location = New-Object System.Drawing.Point(($W - 256), 11); $StatusLbl.Size = New-Object System.Drawing.Size(204, 18) }
    else { $RefreshBtn.Location = New-Object System.Drawing.Point(($W - 78), 7); $StatusLbl.Location = New-Object System.Drawing.Point(($W - 222), 11); $StatusLbl.Size = New-Object System.Drawing.Size(136, 18) }

    $HasTitle = $Config.SetupMode -or (($Config.Headers | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count -gt 0)
    $MinPad = if ($Config.FullScreen) { 32 } else { 16 }; $GapX = if ($Config.FullScreen) { 20 } else { 12 }; $GapY = $GapX
    $CardW = [Math]::Floor(($W - ($MinPad * 2) - ($GapX * ($Cols - 1))) / $Cols)
    $PadX = [Math]::Floor(($W - (($Cols * $CardW) + (($Cols - 1) * $GapX))) / 2)
    $HdrTop = if ($HasTitle) { if ($Config.FullScreen) { 46 } else { 42 } } else { 38 }
    $HdrH   = if ($HasTitle) { if ($Config.FullScreen) { 28 } else { 22 } } else { 0 }
    $GridTop = if ($HasTitle) { $HdrTop + $HdrH + $(if ($Config.FullScreen) { 6 } else { 4 }) } else { if ($Config.FullScreen) { 58 } else { 50 } }
    $CardH = [Math]::Floor(($H - $GridTop - $MinPad - ($GapY * ($Rows - 1))) / $Rows)
    $script:GridMetrics = @{ PadX = $PadX; GapX = $GapX; GapY = $GapY; GridTop = $GridTop; CardW = $CardW; CardH = $CardH; HdrTop = $HdrTop }

    $Fonts = if ($Config.FullScreen) { @(12.5, 11.5, 36, 9.5) } else { @(9.5, 9, 22, 8) }
    $HdrStyle = [System.Drawing.FontStyle]::Bold -bor [System.Drawing.FontStyle]::Underline
    for ($c = 0; $c -lt $Cols; $c++) {
        $HeaderLabels[$c].Visible = $HasTitle; $HeaderLabels[$c].Location = New-Object System.Drawing.Point(($PadX + $c * ($CardW + $GapX)), $HdrTop)
        $HeaderLabels[$c].Size = New-Object System.Drawing.Size($CardW, $HdrH); $HeaderLabels[$c].Font = Get-CachedFont $Fonts[0] $HdrStyle
    }
    foreach ($Item in $CardControls) {
        $D = $Item.Data; $Item.Panel.Location = New-Object System.Drawing.Point(($PadX + $D.Col * ($CardW + $GapX)), ($GridTop + $D.Row * ($CardH + $GapY)))
        $Item.Panel.Size = New-Object System.Drawing.Size($CardW, $CardH); Set-RoundedRegion $Item.Panel $(if ($Config.FullScreen) { 18 } else { 14 })
        $Item.Title.SetBounds(6, [int]($CardH * 0.08), ($CardW - 12), [int]($CardH * 0.23)); $Item.Title.Font = Get-CachedFont $Fonts[1] ([System.Drawing.FontStyle]::Bold)
        $Item.Count.SetBounds(6, [int]($CardH * 0.28), ($CardW - 12), [int]($CardH * 0.45)); $Item.Count.Font = Get-CachedFont $Fonts[2] ([System.Drawing.FontStyle]::Bold)
        $Item.Sub.SetBounds(6, [int]($CardH * 0.74), ($CardW - 12), [int]($CardH * 0.20));   $Item.Sub.Font   = Get-CachedFont $Fonts[3] ([System.Drawing.FontStyle]::Regular)
    }
    $Form.Invalidate()
}

$script:LastAlertCount = -1
$ApplyScanResults = {
    param($ScanResults)
    $Lm = $Config.LightMode; $BgMain = if ($Lm) { New-Rgb 224 229 236 } else { New-Rgb 18 20 25 }; $Alerts = 0; $Recovered = $false
    for ($i = 0; $i -lt $CardControls.Count; $i++) {
        $Item = $CardControls[$i]; $D = $Item.Data
        if (-not $D.Path) {
            $Item.LastCount = $null; $Item.IsActive = $Config.SetupMode
            if ($Config.SetupMode) {
                $Item.BaseColor = if ($Lm) { New-Rgb 196 205 218 } else { New-Rgb 52 62 82 }; $Item.Panel.Cursor = [System.Windows.Forms.Cursors]::Hand
                $Item.Title.Text = "+ Link / Drop Folder"; $Item.Title.ForeColor = if ($Lm) { New-Rgb 45 55 72 } else { New-Rgb 190 205 230 }
                $Item.Count.Text = ""; $Item.Sub.Text = "R$($D.Row + 1) : C$($D.Col + 1)"; $Item.Sub.ForeColor = if ($Lm) { New-Rgb 82 96 118 } else { New-Rgb 140 155 180 }
            } else { $Item.BaseColor = $BgMain; $Item.Panel.Cursor = [System.Windows.Forms.Cursors]::Default; $Item.Title.Text = ""; $Item.Count.Text = ""; $Item.Sub.Text = "" }
            $Item.Panel.BackColor = if ($Item.IsHovered -and $Item.IsActive) { Get-BrighterColor $Item.BaseColor } else { $Item.BaseColor }; continue
        }
        $Item.IsActive = $true; $Item.Panel.Cursor = [System.Windows.Forms.Cursors]::Hand; $Pal = if ($Palettes[$D.Color]) { $Palettes[$D.Color] } else { $Palettes["Slate"] }
        $Item.Title.Text = $D.Title; $Item.Title.ForeColor = [System.Drawing.Color]::White
        $Res = if ($ScanResults -and $ScanResults.ContainsKey($i)) { $ScanResults[$i] } else { $null }
        if (-not $Res -or -not $Res.Exists) {
            $Item.BaseColor = New-Rgb 95 38 44; $Item.Panel.BackColor = if ($Item.IsHovered) { Get-BrighterColor $Item.BaseColor } else { $Item.BaseColor }
            $Item.Count.Text = "!"; $Item.Count.ForeColor = New-Rgb 255 120 120; $Item.Sub.Text = "Folder unreachable"; $Item.Sub.ForeColor = [System.Drawing.Color]::LightCoral; continue
        }
        if ($Item.Count.Text -eq "!") { $Recovered = $true }
        $Adj = [Math]::Max(0, $Res.Count + $D.Offset); $SubSfx = if ($D.Recurse) { " + sub" } else { "" }
        $Item.Count.Text = "$Adj"; $Item.Sub.Text = if ($Config.SetupMode) { "$($D.Color)$SubSfx  |  Edit" } else { "$($D.Filter)$SubSfx" }; $Item.Sub.ForeColor = New-Rgb 225 232 242
        if ($Adj -eq 0) { $Item.Count.ForeColor = New-Rgb 215 222 232; $Item.BaseColor = Get-Color $Pal.Base }
        elseif ($Adj -lt $D.WarnAt) { $Item.Count.ForeColor = New-Rgb 115 245 165; $Item.BaseColor = Get-Color $Pal.Base }
        else { $Alerts++; $Item.Count.ForeColor = New-Rgb 255 115 115; $Item.BaseColor = Get-Color $Pal.Dark }
        $Item.Panel.BackColor = if ($Item.IsHovered) { Get-BrighterColor $Item.BaseColor } else { $Item.BaseColor }
        if (-not $Config.SetupMode -and $null -ne $Item.LastCount -and $Item.LastCount -ne $Adj) { $Item.Panel.ShimmerPos = 0.0; $ShimmerTimer.Start() }
        $Item.LastCount = $Adj
    }
    if (-not $Config.SetupMode) { $StatusLbl.Text = "Synced $(Get-Date -Format 'HH:mm:ss')" }
    if ($Alerts -ne $script:LastAlertCount) { $script:LastAlertCount = $Alerts; $Old = $NotifyIcon.Icon; $NotifyIcon.Icon = New-StatusIcon $Alerts; if ($Old) { $Old.Dispose() } }
    if (($Recovered -or $script:NeedsWatcherRebuild) -and -not $Config.SetupMode) { Sync-Watchers }
    $Form.Invalidate()
}
$BgPollTimer = New-Object System.Windows.Forms.Timer; $BgPollTimer.Interval = 60
$BgPollTimer.Add_Tick({
    if ($null -eq $script:BgWorker) { $BgPollTimer.Stop(); return }
    if ($script:BgWorker.Handle.IsCompleted) {
        $BgPollTimer.Stop(); $Results = $null
        try { $Raw = $script:BgWorker.PowerShell.EndInvoke($script:BgWorker.Handle); if ($Raw -and $Raw.Count -gt 0) { $Results = $Raw[0] } } catch {}
        $script:BgWorker.PowerShell.Dispose(); $script:BgWorker = $null; & $ApplyScanResults $Results
        if ($script:QueuedRefresh) { $script:QueuedRefresh = $false; & $RefreshUI }
    }
})

$RefreshUI = {
    $Lm = $Config.LightMode; $Sm = $Config.SetupMode
    $LinesBtn.Text = switch ($Config.GridLines) { "Vertical" { "Lines: Vert" } "Horizontal" { "Lines: Horiz" } default { "Lines: Off" } }
    $FallbackBtn.Text = "Fallback: $(if ($Config.PollSeconds % 60 -eq 0) { "$([int]($Config.PollSeconds / 60))m" } else { "$($Config.PollSeconds)s" })"
    $Form.BackColor = if ($Lm) { New-Rgb 224 229 236 } else { New-Rgb 18 20 25 }
    $Header.BackColor = if ($Lm) { New-Rgb 236 240 246 } else { New-Rgb 28 32 40 }
    $Fg = if ($Lm) { New-Rgb 40 48 62 } else { New-Rgb 215 222 234 }; $BtnBg = if ($Lm) { New-Rgb 216 222 232 } else { New-Rgb 44 50 62 }
    foreach ($B in @($ThemeBtn, $SizeBtn, $LinesBtn, $FallbackBtn, $RefreshBtn, $HelpBtn)) { $B.BackColor = $BtnBg; $B.ForeColor = $Fg }
    $RefreshBtn.Visible = -not $Sm; $LinesBtn.Visible = $Sm; $FallbackBtn.Visible = $Sm; $ResetBtn.Visible = $Sm
    $LiveStateLbl.Text = if ($Sm) { "Setup" } else { "Live" }
    $LiveStateLbl.ForeColor = if ($Sm) { New-Rgb 235 105 112 } elseif ($Lm) { New-Rgb 24 130 76 } else { New-Rgb 115 225 165 }
    $ModeBtn.Width = if ($Sm) { 54 } else { 30 }; $ModeBtn.Text = if ($Sm) { "Done" } else { "" }
    $ModeBtn.BackColor = if ($Sm) { New-Rgb 46 110 74 } else { $BtnBg }; $ModeBtn.ForeColor = if ($Sm) { [System.Drawing.Color]::White } else { $Fg }
    $ThemeBtn.Left = if ($Sm) { 136 } else { 112 }; $SizeBtn.Left = if ($Sm) { 172 } else { 148 }
    $StatusLbl.ForeColor = if ($Lm) { New-Rgb 95 108 128 } else { New-Rgb 135 148 170 }
    if ($Sm) { $StatusLbl.Text = "Click titles / cards, or drop folders" }
    $Header.Invalidate()

    for ($c = 0; $c -lt $Cols; $c++) {
        $HLbl = $HeaderLabels[$c]; $Wf = $Config.Headers[$c]
        $HLbl.Cursor = if ($Sm) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default }
        $HLbl.Text = if ($Sm) { if ($Wf) { $Wf } else { "+ Workflow Title" } } else { $Wf }
        $HLbl.ForeColor = if ($Sm) { if ($Lm) { New-Rgb 82 96 118 } else { New-Rgb 145 160 185 } } else { if ($Lm) { New-Rgb 30 41 59 } else { New-Rgb 215 224 238 } }
    }
    if ($null -ne $script:BgWorker) { $script:QueuedRefresh = $true; return }
    $Jobs = for ($i = 0; $i -lt $CardControls.Count; $i++) { if ($CardControls[$i].Data.Path) { [PSCustomObject]@{ Index = $i; Path = $CardControls[$i].Data.Path; Pattern = Format-SingleFilter $CardControls[$i].Data.Filter; Recurse = [bool]$CardControls[$i].Data.Recurse } } }
    if (-not $Jobs) { & $ApplyScanResults @{}; return }
    if (-not $Sm) { $StatusLbl.Text = "Syncing..." }
    $PS = [PowerShell]::Create(); $PS.Runspace = $script:ScanRunspace; [void]$PS.AddScript($BgScanScript).AddArgument(@($Jobs))
    $script:BgWorker = @{ PowerShell = $PS; Handle = $PS.BeginInvoke() }; $BgPollTimer.Start()
}

# Shortcuts, Events & Clean Exit
$BackupTimer = New-Object System.Windows.Forms.Timer; $BackupTimer.Interval = $Config.PollSeconds * 1000
$BackupTimer.Add_Tick({ if (-not $Config.SetupMode) { & $RefreshUI } })
$RefreshBtn.Add_Click({ & $RefreshUI })
$ModeBtn.Add_Click({ $Config.SetupMode = -not $Config.SetupMode; Save-Config; if ($Config.SetupMode) { Clear-Watchers } else { Sync-Watchers }; Apply-WindowScale; & $RefreshUI })
$ThemeBtn.Add_Click({ $Config.LightMode = -not $Config.LightMode; Save-Config; & $RefreshUI })
$SizeBtn.Add_Click({ $Config.FullScreen = -not $Config.FullScreen; Save-Config; Apply-WindowScale })
$LinesBtn.Add_Click({ $Config.GridLines = switch ($Config.GridLines) { "Off" { "Vertical" } "Vertical" { "Horizontal" } default { "Off" } }; Save-Config; & $RefreshUI })
$FallbackBtn.Add_Click({ $Config.PollSeconds = switch ($Config.PollSeconds) { 300 { 900 } 900 { 1800 } default { 300 } }; $BackupTimer.Interval = $Config.PollSeconds * 1000; Save-Config; & $RefreshUI })
$ResetBtn.Add_Click({
    if ([System.Windows.Forms.MessageBox]::Show("Delete saved configuration and reset all cards and titles?", "Reset Config", "YesNo", "Warning") -eq "Yes") {
        if (Test-Path -LiteralPath $ConfigPath) { Remove-Item -LiteralPath $ConfigPath -Force }
        $script:Config = New-DefaultConfig; $BackupTimer.Interval = $Config.PollSeconds * 1000
        for ($i = 0; $i -lt $CardControls.Count; $i++) { $CardControls[$i].Data = $Config.Cards[$i]; $CardControls[$i].LastCount = $null }
        Clear-Watchers; Apply-WindowScale; & $RefreshUI
    }
})
$HelpBtn.Add_Click({
    [System.Windows.Forms.MessageBox]::Show("FolderGrid - Quick Reference`n`nSETUP MODE`n- Click any card or column title to edit`n- Drag a folder or sample file onto a card to link it`n`nLIVE MODE`n- Click any card to open its folder in Explorer`n- Green count = below alert threshold`n- Red count = at or above alert threshold`n`nSHORTCUTS`n- F5   - Refresh counts now`n- F11  - Toggle Fullscreen / Compact view`n- Esc  - Exit Setup, or hide window to System Tray", "Quick Help", "OK", "Information")
})
$Form.Add_KeyDown({
    param($s, $e)
    switch ($e.KeyCode) {
        "F5"     { $e.Handled = $true; if (-not $Config.SetupMode) { & $RefreshUI } }
        "F11"    { $e.Handled = $true; $Config.FullScreen = -not $Config.FullScreen; Save-Config; Apply-WindowScale }
        "Escape" { $e.Handled = $true; if ($Config.SetupMode) { $Config.SetupMode = $false; Save-Config; Sync-Watchers; Apply-WindowScale; & $RefreshUI } else { Hide-ToTray } }
    }
})
$Form.Add_FormClosed({
    @($BackupTimer, $HoverTimer, $ShimmerTimer, $WatcherDebounceTimer, $BgPollTimer) | ForEach-Object { $_.Stop(); $_.Dispose() }
    if ($null -ne $script:BgWorker) { try { $script:BgWorker.PowerShell.Dispose() } catch {} }
    if ($null -ne $script:ScanRunspace) { try { $script:ScanRunspace.Close(); $script:ScanRunspace.Dispose() } catch {} }
    Clear-Watchers; $NotifyIcon.Visible = $false; if ($NotifyIcon.Icon) { $NotifyIcon.Icon.Dispose() }; $NotifyIcon.Dispose()
    foreach ($F in $script:FontCache.Values) { try { $F.Dispose() } catch {} }
    [System.Windows.Forms.Application]::ExitThread()
})

[System.Windows.Forms.Application]::add_ThreadException({
    param($s, $e)
    [System.Windows.Forms.MessageBox]::Show($e.Exception.ToString(), "FolderGrid Error", "OK", "Error")
})

Apply-WindowScale; $BackupTimer.Start(); $HoverTimer.Start()
$Form.Add_Shown({
    $ConsolePtr = [Native.Win32]::GetConsoleWindow()
    if ($ConsolePtr -ne [IntPtr]::Zero) {
        $RootWnd = [Native.Win32]::GetAncestor($ConsolePtr, 3)
        $TargetWnd = if ($RootWnd -ne [IntPtr]::Zero) { $RootWnd } else { $ConsolePtr }
        [void][Native.Win32]::ShowWindow($TargetWnd, 6)
    }
    $Form.TopMost = $true
    $Form.Activate()
    [void][Native.Win32]::SetForegroundWindow($Form.Handle)
    $Form.TopMost = $false
    if (-not $Config.SetupMode) { Sync-Watchers }
    & $RefreshUI
})
[System.Windows.Forms.Application]::Run($Form)