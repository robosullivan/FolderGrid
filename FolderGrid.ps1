Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# --- AUTO-MINIMIZE POWERSHELL CONSOLE WINDOW ---
Add-Type -Name Win32 -Namespace Native -MemberDefinition '
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
'
$ConsolePtr = [Native.Win32]::GetConsoleWindow()
if ($ConsolePtr -ne [IntPtr]::Zero) { [Native.Win32]::ShowWindow($ConsolePtr, 6) | Out-Null }

# Double-buffered panel for flicker-free diagonal shimmer
if (-not ([System.Management.Automation.PSTypeName]'ShimmerPanelV3').Type) {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

public class ShimmerPanelV3 : Panel {
    public float ShimmerPos = -1f;

    public ShimmerPanelV3() {
        this.DoubleBuffered = true;
        this.SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);
    }

    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);
        if (ShimmerPos >= 0f && ShimmerPos <= 1f) {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            float bandWidth = this.Width * 0.55f;
            float startX = -bandWidth + (this.Width + bandWidth * 2f) * ShimmerPos;
            RectangleF rect = new RectangleF(startX, 0, bandWidth, this.Height);

            using (LinearGradientBrush brush = new LinearGradientBrush(
                new PointF(startX, 0),
                new PointF(startX + bandWidth, this.Height * 0.35f),
                Color.FromArgb(0, 255, 255, 255),
                Color.FromArgb(0, 255, 255, 255))) {

                ColorBlend blend = new ColorBlend();
                blend.Colors = new Color[] {
                    Color.FromArgb(0, 255, 255, 255),
                    Color.FromArgb(45, 255, 255, 255),
                    Color.FromArgb(0, 255, 255, 255)
                };
                blend.Positions = new float[] { 0.0f, 0.5f, 1.0f };
                brush.InterpolationColors = blend;

                e.Graphics.FillRectangle(brush, rect);
            }
        }
    }
}
"@
}

$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$ConfigPath = Join-Path $ScriptDir "foldergrid_config.json"
$Rows = 4
$Cols = 5

# WORKFLOW PALETTES
$Palettes = @{
    "Slate"  = @{ Base = @(52, 60, 74);   Dark = @(34, 40, 50) }
    "Blue"   = @{ Base = @(34, 88, 156);  Dark = @(22, 58, 106) }
    "Pink"   = @{ Base = @(168, 52, 110); Dark = @(114, 32, 74) }
    "Orange" = @{ Base = @(178, 86, 32);  Dark = @(118, 54, 18) }
    "Purple" = @{ Base = @(106, 58, 160); Dark = @(68, 36, 108) }
    "Teal"   = @{ Base = @(28, 118, 114); Dark = @(18, 78, 76) }
}
$ColorNames = @("Slate", "Blue", "Pink", "Orange", "Purple", "Teal")

function Set-RoundedRegion($Control, $Radius = 14) {
    $Path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $W = $Control.Width; $H = $Control.Height; $D = $Radius * 2
    $Path.AddArc(0, 0, $D, $D, 180, 90)
    $Path.AddArc($W - $D, 0, $D, $D, 270, 90)
    $Path.AddArc($W - $D, $H - $D, $D, $D, 0, 90)
    $Path.AddArc(0, $H - $D, $D, $D, 90, 90)
    $Path.CloseFigure()
    $Control.Region = New-Object System.Drawing.Region($Path)
}

function Get-Color($RgbArray) {
    return [System.Drawing.Color]::FromArgb($RgbArray[0], $RgbArray[1], $RgbArray[2])
}

function Get-BrighterColor($Color, $Boost = 24) {
    $R = [Math]::Min(255, $Color.R + $Boost)
    $G = [Math]::Min(255, $Color.G + $Boost)
    $B = [Math]::Min(255, $Color.B + $Boost)
    return [System.Drawing.Color]::FromArgb($R, $G, $B)
}

# LOAD OR INITIALIZE CONFIG
function New-DefaultConfig {
    $Grid = @()
    for ($r = 0; $r -lt $Rows; $r++) {
        for ($c = 0; $c -lt $Cols; $c++) {
            $Grid += [PSCustomObject]@{
                Row     = $r
                Col     = $c
                Title   = ""
                Path    = ""
                Filter  = "*.pdf"
                Recurse = $false
                Offset  = 0
                WarnAt  = 5
                Color   = "Slate"
            }
        }
    }
    return [PSCustomObject]@{
        PollSeconds = 300
        SetupMode   = $true
        LightMode   = $false
        FullScreen  = $false
        GridLines   = "Off"
        Header0     = ""
        Header1     = ""
        Header2     = ""
        Header3     = ""
        Header4     = ""
        Cards       = $Grid
    }
}

if (Test-Path $ConfigPath) {
    $Config = Get-Content $ConfigPath -Raw | ConvertFrom-Json
    $Config.SetupMode = $false
    if ($null -eq $Config.FullScreen) { $Config | Add-Member -NotePropertyName FullScreen -NotePropertyValue $false }
    if (-not $Config.GridLines) { $Config | Add-Member -NotePropertyName GridLines -NotePropertyValue "Off" }
    if ($null -eq $Config.Header4) { $Config | Add-Member -NotePropertyName Header4 -NotePropertyValue "" }
    foreach ($Card in $Config.Cards) {
        if ($null -eq $Card.Recurse) { $Card | Add-Member -NotePropertyName Recurse -NotePropertyValue $false }
    }
} else {
    $Config = New-DefaultConfig
}

function Save-Config {
    $Config | ConvertTo-Json -Depth 4 | Set-Content -Path $ConfigPath -Encoding UTF8
}

# MAIN WINDOW WITH DOTTED GRID LINE RENDERER
$script:GridMetrics = @{
    PadX = 16; GapX = 12; GapY = 12; GridTop = 62; CardW = 156; CardH = 90; HdrTop = 54
}

$Form = New-Object System.Windows.Forms.Form
$Form.Text = "FolderGrid"
$Form.ClientSize = New-Object System.Drawing.Size(860, 520)
$Form.StartPosition = "CenterScreen"
$Form.FormBorderStyle = "FixedSingle"
$Form.MaximizeBox = $false

$Form.Add_Paint({
    param($s, $e)
    if ($Config.GridLines -eq "Off") { return }

    $LineColor = if ($Config.LightMode) {
        [System.Drawing.Color]::FromArgb(172, 182, 198)
    } else {
        [System.Drawing.Color]::FromArgb(58, 66, 82)
    }

    $Pen = New-Object System.Drawing.Pen($LineColor, 1)
    $Pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dot

    $M = $script:GridMetrics
    $StartX = $M.PadX
    $EndX   = $M.PadX + ($Cols * $M.CardW) + (($Cols - 1) * $M.GapX)
    $StartY = if ($HeaderLabels[0].Visible) { $M.HdrTop + 8 } else { $M.GridTop }
    $EndY   = $M.GridTop + ($Rows * $M.CardH) + (($Rows - 1) * $M.GapY)

    if ($Config.GridLines -eq "Vertical") {
        for ($c = 1; $c -lt $Cols; $c++) {
            $LineX = $M.PadX + ($c * $M.CardW) + (($c - 1) * $M.GapX) + [int]($M.GapX / 2)
            $e.Graphics.DrawLine($Pen, $LineX, $StartY, $LineX, $EndY)
        }
    } elseif ($Config.GridLines -eq "Horizontal") {
        for ($r = 1; $r -lt $Rows; $r++) {
            $LineY = $M.GridTop + ($r * $M.CardH) + (($r - 1) * $M.GapY) + [int]($M.GapY / 2)
            $e.Graphics.DrawLine($Pen, $StartX, $LineY, $EndX, $LineY)
        }
    }
    $Pen.Dispose()
})

# HEADER BAR TONE
$Header = New-Object System.Windows.Forms.Panel
$Header.Dock = "Top"
$Header.Height = 50
$Header.BackColor = [System.Drawing.Color]::FromArgb(35, 39, 49)
$Header.Add_Paint({
    param($s, $e)
    $Pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(55, 62, 76), 1)
    $e.Graphics.DrawLine($Pen, 0, ($s.Height - 1), $s.Width, ($s.Height - 1))
    $Pen.Dispose()
})
$Form.Controls.Add($Header)

$PollToggleBtn = New-Object System.Windows.Forms.Button
$PollToggleBtn.Text = "Refresh"
$PollToggleBtn.Location = New-Object System.Drawing.Point(16, 12)
$PollToggleBtn.Size = New-Object System.Drawing.Size(66, 26)
$PollToggleBtn.FlatStyle = "Flat"
$PollToggleBtn.BackColor = [System.Drawing.Color]::FromArgb(54, 60, 74)
$PollToggleBtn.ForeColor = [System.Drawing.Color]::White
$Header.Controls.Add($PollToggleBtn)

$PollModeLbl = New-Object System.Windows.Forms.Label
$PollModeLbl.Location = New-Object System.Drawing.Point(88, 16)
$PollModeLbl.Size = New-Object System.Drawing.Size(96, 20)
$PollModeLbl.ForeColor = [System.Drawing.Color]::FromArgb(130, 220, 170)
$PollModeLbl.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$Header.Controls.Add($PollModeLbl)

$ModeBtn = New-Object System.Windows.Forms.Button
$ModeBtn.Location = New-Object System.Drawing.Point(188, 12)
$ModeBtn.Size = New-Object System.Drawing.Size(110, 26)
$ModeBtn.FlatStyle = "Flat"
$ModeBtn.ForeColor = [System.Drawing.Color]::White
$Header.Controls.Add($ModeBtn)

$ThemeBtn = New-Object System.Windows.Forms.Button
$ThemeBtn.Location = New-Object System.Drawing.Point(304, 12)
$ThemeBtn.Size = New-Object System.Drawing.Size(80, 26)
$ThemeBtn.FlatStyle = "Flat"
$ThemeBtn.BackColor = [System.Drawing.Color]::FromArgb(54, 60, 74)
$ThemeBtn.ForeColor = [System.Drawing.Color]::White
$Header.Controls.Add($ThemeBtn)

$SizeBtn = New-Object System.Windows.Forms.Button
$SizeBtn.Location = New-Object System.Drawing.Point(390, 12)
$SizeBtn.Size = New-Object System.Drawing.Size(84, 26)
$SizeBtn.FlatStyle = "Flat"
$SizeBtn.BackColor = [System.Drawing.Color]::FromArgb(54, 60, 74)
$SizeBtn.ForeColor = [System.Drawing.Color]::White
$Header.Controls.Add($SizeBtn)

$LinesBtn = New-Object System.Windows.Forms.Button
$LinesBtn.Location = New-Object System.Drawing.Point(480, 12)
$LinesBtn.Size = New-Object System.Drawing.Size(84, 26)
$LinesBtn.FlatStyle = "Flat"
$LinesBtn.BackColor = [System.Drawing.Color]::FromArgb(54, 60, 74)
$LinesBtn.ForeColor = [System.Drawing.Color]::White
$Header.Controls.Add($LinesBtn)

$ResetBtn = New-Object System.Windows.Forms.Button
$ResetBtn.Text = "Reset"
$ResetBtn.Location = New-Object System.Drawing.Point(570, 12)
$ResetBtn.Size = New-Object System.Drawing.Size(56, 26)
$ResetBtn.FlatStyle = "Flat"
$ResetBtn.BackColor = [System.Drawing.Color]::FromArgb(90, 42, 46)
$ResetBtn.ForeColor = [System.Drawing.Color]::White
$Header.Controls.Add($ResetBtn)

$StatusLbl = New-Object System.Windows.Forms.Label
$StatusLbl.Location = New-Object System.Drawing.Point(634, 16)
$StatusLbl.Size = New-Object System.Drawing.Size(172, 20)
$StatusLbl.ForeColor = [System.Drawing.Color]::Silver
$Header.Controls.Add($StatusLbl)

$HelpBtn = New-Object System.Windows.Forms.Button
$HelpBtn.Text = "?"
$HelpBtn.Location = New-Object System.Drawing.Point(812, 12)
$HelpBtn.Size = New-Object System.Drawing.Size(32, 26)
$HelpBtn.FlatStyle = "Flat"
$HelpBtn.BackColor = [System.Drawing.Color]::FromArgb(54, 60, 74)
$HelpBtn.ForeColor = [System.Drawing.Color]::White
$Header.Controls.Add($HelpBtn)

# UNDERLINED WORKFLOW TITLES (5 COLUMNS)
$HeaderLabels = @()
for ($c = 0; $c -lt $Cols; $c++) {
    $HLbl = New-Object System.Windows.Forms.Label
    $HLbl.TextAlign = "BottomCenter"
    $HLbl.BackColor = [System.Drawing.Color]::Transparent
    $Form.Controls.Add($HLbl)

    $ColIdx = $c
    $HeaderClick = {
        if (-not $Config.SetupMode) { return }
        $PropName = "Header$ColIdx"
        $PromptForm = New-Object System.Windows.Forms.Form
        $PromptForm.Text = "Workflow Column $($ColIdx + 1) Name"
        $PromptForm.ClientSize = New-Object System.Drawing.Size(340, 125)
        $PromptForm.StartPosition = "CenterParent"
        $PromptForm.BackColor = [System.Drawing.Color]::FromArgb(32, 35, 42)
        $PromptForm.ForeColor = [System.Drawing.Color]::White
        $PromptForm.FormBorderStyle = "FixedDialog"
        $PromptForm.MaximizeBox = $false

        $Txt = New-Object System.Windows.Forms.TextBox
        $Txt.Text = $Config.$PropName
        $Txt.Location = New-Object System.Drawing.Point(18, 22); $Txt.Size = New-Object System.Drawing.Size(302, 24)

        $OkBtn = New-Object System.Windows.Forms.Button
        $OkBtn.Text = "Save Name"; $OkBtn.Location = New-Object System.Drawing.Point(18, 65); $OkBtn.Size = New-Object System.Drawing.Size(105, 28)
        $OkBtn.BackColor = [System.Drawing.Color]::FromArgb(46, 110, 74); $OkBtn.FlatStyle = "Flat"
        $OkBtn.Add_Click({
            $Config.$PropName = $Txt.Text.Trim()
            Save-Config; $PromptForm.Close()
        })

        $ClrBtn = New-Object System.Windows.Forms.Button
        $ClrBtn.Text = "Clear"; $ClrBtn.Location = New-Object System.Drawing.Point(132, 65); $ClrBtn.Size = New-Object System.Drawing.Size(80, 28)
        $ClrBtn.BackColor = [System.Drawing.Color]::FromArgb(70, 70, 78); $ClrBtn.FlatStyle = "Flat"
        $ClrBtn.Add_Click({
            $Config.$PropName = ""
            Save-Config; $PromptForm.Close()
        })

        $PromptForm.Controls.AddRange(@($Txt, $OkBtn, $ClrBtn))
        [void]$PromptForm.ShowDialog()
        Apply-WindowScale
        & $RefreshUI
    }.GetNewClosure()

    $HLbl.Add_Click($HeaderClick)
    $HeaderLabels += $HLbl
}

# CARD SETUP POPUP
function Edit-CardDialog($CardData) {
    $Dlg = New-Object System.Windows.Forms.Form
    $Dlg.Text = "Configure Folder Card"
    $Dlg.ClientSize = New-Object System.Drawing.Size(410, 305)
    $Dlg.StartPosition = "CenterParent"
    $Dlg.BackColor = [System.Drawing.Color]::FromArgb(32, 35, 42)
    $Dlg.ForeColor = [System.Drawing.Color]::White
    $Dlg.FormBorderStyle = "FixedDialog"
    $Dlg.MaximizeBox = $false

    $PathTxt = New-Object System.Windows.Forms.TextBox
    $PathTxt.Text = $CardData.Path
    $PathTxt.Location = New-Object System.Drawing.Point(20, 35); $PathTxt.Size = New-Object System.Drawing.Size(280, 23)

    $BrowseBtn = New-Object System.Windows.Forms.Button
    $BrowseBtn.Text = "Browse..."; $BrowseBtn.Location = New-Object System.Drawing.Point(308, 34); $BrowseBtn.Size = New-Object System.Drawing.Size(80, 25)

    $TitleTxt = New-Object System.Windows.Forms.TextBox
    $TitleTxt.Text = $CardData.Title
    $TitleTxt.Location = New-Object System.Drawing.Point(20, 88); $TitleTxt.Size = New-Object System.Drawing.Size(220, 23)

    $ColorBox = New-Object System.Windows.Forms.ComboBox
    $ColorBox.Location = New-Object System.Drawing.Point(252, 88); $ColorBox.Size = New-Object System.Drawing.Size(136, 23)
    $ColorBox.DropDownStyle = "DropDownList"
    [void]$ColorBox.Items.AddRange($ColorNames)
    $ColorBox.SelectedItem = if ($CardData.Color -and $Palettes.ContainsKey($CardData.Color)) { $CardData.Color } else { "Slate" }

    $FilterBox = New-Object System.Windows.Forms.ComboBox
    $FilterBox.Location = New-Object System.Drawing.Point(20, 142); $FilterBox.Size = New-Object System.Drawing.Size(115, 23)
    $FilterBox.DropDownStyle = "DropDown"
    [void]$FilterBox.Items.AddRange(@("*.pdf", "*.xlsx", "*.xls", "*.csv", "*.msg", "*.docx", "*.*"))
    $FilterBox.Text = if ($CardData.Filter) { $CardData.Filter } else { "*.pdf" }

    $OffsetNum = New-Object System.Windows.Forms.NumericUpDown
    $OffsetNum.Minimum = -50; $OffsetNum.Maximum = 50; $OffsetNum.Value = $CardData.Offset
    $OffsetNum.Location = New-Object System.Drawing.Point(152, 142); $OffsetNum.Size = New-Object System.Drawing.Size(100, 23)

    $WarnNum = New-Object System.Windows.Forms.NumericUpDown
    $WarnNum.Minimum = 1; $WarnNum.Maximum = 9999; $WarnNum.Value = if ($CardData.WarnAt -gt 0) { $CardData.WarnAt } else { 5 }
    $WarnNum.Location = New-Object System.Drawing.Point(270, 142); $WarnNum.Size = New-Object System.Drawing.Size(118, 23)

    $RecurseChk = New-Object System.Windows.Forms.CheckBox
    $RecurseChk.Text = "Include files in subfolders"
    $RecurseChk.Checked = [bool]$CardData.Recurse
    $RecurseChk.Location = New-Object System.Drawing.Point(20, 180)
    $RecurseChk.Size = New-Object System.Drawing.Size(250, 24)
    $RecurseChk.ForeColor = [System.Drawing.Color]::Gainsboro

    $BrowseBtn.Add_Click({
        $FB = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($PathTxt.Text -and (Test-Path $PathTxt.Text)) { $FB.SelectedPath = $PathTxt.Text }
        if ($FB.ShowDialog() -eq "OK") {
            $PathTxt.Text = $FB.SelectedPath
            if (-not $TitleTxt.Text) { $TitleTxt.Text = Split-Path $FB.SelectedPath -Leaf }
        }
    })

    $SaveBtn = New-Object System.Windows.Forms.Button
    $SaveBtn.Text = "Save Card"; $SaveBtn.Location = New-Object System.Drawing.Point(20, 224); $SaveBtn.Size = New-Object System.Drawing.Size(110, 30)
    $SaveBtn.BackColor = [System.Drawing.Color]::FromArgb(46, 110, 74); $SaveBtn.FlatStyle = "Flat"
    $SaveBtn.Add_Click({
        $CardData.Path    = $PathTxt.Text.Trim()
        $CardData.Title   = if ($TitleTxt.Text.Trim()) { $TitleTxt.Text.Trim() } elseif ($CardData.Path) { Split-Path $CardData.Path -Leaf } else { "" }
        $CardData.Color   = $ColorBox.SelectedItem
        $CardData.Filter  = if ($FilterBox.Text.Trim()) { $FilterBox.Text.Trim() } else { "*.pdf" }
        $CardData.Offset  = [int]$OffsetNum.Value
        $CardData.WarnAt  = [int]$WarnNum.Value
        $CardData.Recurse = [bool]$RecurseChk.Checked
        Save-Config; $Dlg.Close()
    })

    $ClearBtn = New-Object System.Windows.Forms.Button
    $ClearBtn.Text = "Clear Slot"; $ClearBtn.Location = New-Object System.Drawing.Point(140, 224); $ClearBtn.Size = New-Object System.Drawing.Size(100, 30)
    $ClearBtn.BackColor = [System.Drawing.Color]::FromArgb(70, 70, 78); $ClearBtn.FlatStyle = "Flat"
    $ClearBtn.Add_Click({
        $CardData.Path = ""; $CardData.Title = ""; $CardData.Offset = 0; $CardData.Color = "Slate"; $CardData.Recurse = $false
        Save-Config; $Dlg.Close()
    })

    foreach ($Item in @(
        @{ T = "Folder Path:"; X = 20; Y = 15 },
        @{ T = "Card Title:"; X = 20; Y = 68 },
        @{ T = "Card Color:"; X = 252; Y = 68 },
        @{ T = "File Filter (pick/type):"; X = 20; Y = 122 },
        @{ T = "Count Offset:"; X = 152; Y = 122 },
        @{ T = "Red Alert At:"; X = 270; Y = 122 }
    )) {
        $L = New-Object System.Windows.Forms.Label
        $L.Text = $Item.T; $L.Location = New-Object System.Drawing.Point($Item.X, $Item.Y); $L.AutoSize = $true
        $Dlg.Controls.Add($L)
    }

    $Dlg.Controls.AddRange(@($PathTxt, $BrowseBtn, $TitleTxt, $ColorBox, $FilterBox, $OffsetNum, $WarnNum, $RecurseChk, $SaveBtn, $ClearBtn))
    [void]$Dlg.ShowDialog()
}

# Build card grid
$CardControls = @()

for ($i = 0; $i -lt $Config.Cards.Count; $i++) {
    $Data = $Config.Cards[$i]
    $Panel = New-Object ShimmerPanelV3

    $TitleLbl = New-Object System.Windows.Forms.Label
    $TitleLbl.TextAlign = "MiddleCenter"
    $TitleLbl.BackColor = [System.Drawing.Color]::Transparent

    $CountLbl = New-Object System.Windows.Forms.Label
    $CountLbl.TextAlign = "MiddleCenter"
    $CountLbl.BackColor = [System.Drawing.Color]::Transparent

    $SubLbl = New-Object System.Windows.Forms.Label
    $SubLbl.TextAlign = "MiddleCenter"
    $SubLbl.BackColor = [System.Drawing.Color]::Transparent

    $Idx = $i
    $ClickHandler = {
        $C = $Config.Cards[$Idx]
        if ($Config.SetupMode) {
            Edit-CardDialog $C
            & $RefreshUI
        } elseif ($C.Path -and (Test-Path $C.Path)) {
            Start-Process "explorer.exe" $C.Path
        }
    }.GetNewClosure()

    foreach ($Ctrl in @($Panel, $TitleLbl, $CountLbl, $SubLbl)) {
        $Ctrl.Add_Click($ClickHandler)
    }

    $Panel.Controls.AddRange(@($TitleLbl, $CountLbl, $SubLbl))
    $Form.Controls.Add($Panel)

    $CardControls += @{
        Data      = $Data
        Panel     = $Panel
        Title     = $TitleLbl
        Count     = $CountLbl
        Sub       = $SubLbl
        LastCount = $null
        BaseColor = [System.Drawing.Color]::FromArgb(52, 60, 74)
        IsActive  = $false
        IsHovered = $false
    }
}

# Hover highlighting
$HoverTimer = New-Object System.Windows.Forms.Timer
$HoverTimer.Interval = 50
$HoverTimer.Add_Tick({
    if (-not $Form.Visible -or $Form.WindowState -eq "Minimized") { return }
    $MousePos = $Form.PointToClient([System.Windows.Forms.Cursor]::Position)
    foreach ($Item in $CardControls) {
        $ShouldHover = $Item.IsActive -and $Item.Panel.Bounds.Contains($MousePos)
        if ($ShouldHover -ne $Item.IsHovered) {
            $Item.IsHovered = $ShouldHover
            $Item.Panel.BackColor = if ($ShouldHover) { Get-BrighterColor $Item.BaseColor 26 } else { $Item.BaseColor }
        }
    }
})

# COMPACT OR FULLSCREEN LAYOUT
function Apply-WindowScale {
    $Screen = [System.Windows.Forms.Screen]::FromControl($Form).WorkingArea
    if ($Config.FullScreen) {
        $Form.WindowState = "Normal"
        $Form.Location = New-Object System.Drawing.Point($Screen.X, $Screen.Y)
        $Form.Size = New-Object System.Drawing.Size($Screen.Width, $Screen.Height)
        $SizeBtn.Text = "Compact View"
    } else {
        $Form.WindowState = "Normal"
        $Form.ClientSize = New-Object System.Drawing.Size(860, 520)
        $CenterX = $Screen.X + [int](($Screen.Width - $Form.Width) / 2)
        $CenterY = $Screen.Y + [int](($Screen.Height - $Form.Height) / 2)
        $Form.Location = New-Object System.Drawing.Point($CenterX, $CenterY)
        $SizeBtn.Text = "Fullscreen"
    }

    $W = $Form.ClientSize.Width
    $H = $Form.ClientSize.Height
    $HelpBtn.Location = New-Object System.Drawing.Point(($W - 48), 12)

    $HasAnyTitle = $Config.SetupMode -or ($Config.Header0 -or $Config.Header1 -or $Config.Header2 -or $Config.Header3 -or $Config.Header4)

    $MinPadX = if ($Config.FullScreen) { 32 } else { 16 }
    $GapX    = if ($Config.FullScreen) { 20 } else { 12 }
    $GapY    = if ($Config.FullScreen) { 20 } else { 12 }

    $CardW = [Math]::Floor(($W - ($MinPadX * 2) - ($GapX * ($Cols - 1))) / $Cols)
    $TotalGridW = ($Cols * $CardW) + (($Cols - 1) * $GapX)
    $PadX = [Math]::Floor(($W - $TotalGridW) / 2)

    if ($HasAnyTitle) {
        $HdrTop   = if ($Config.FullScreen) { 56 } else { 54 }
        $HdrH     = if ($Config.FullScreen) { 28 } else { 22 }
        $TitleGap = if ($Config.FullScreen) { 6 } else { 4 }
        $GridTop  = $HdrTop + $HdrH + $TitleGap
    } else {
        $HdrTop   = 50
        $HdrH     = 0
        $GridTop  = if ($Config.FullScreen) { 68 } else { 62 }
    }

    $CardH = [Math]::Floor(($H - $GridTop - $MinPadX - ($GapY * ($Rows - 1))) / $Rows)
    $Radius = if ($Config.FullScreen) { 18 } else { 14 }

    $script:GridMetrics = @{
        PadX = $PadX; GapX = $GapX; GapY = $GapY; GridTop = $GridTop; CardW = $CardW; CardH = $CardH; HdrTop = $HdrTop
    }

    $WfFontSize    = if ($Config.FullScreen) { 12.5 } else { 9.5 }
    $TitleFontSize = if ($Config.FullScreen) { 11.5 } else { 9 }
    $CountFontSize = if ($Config.FullScreen) { 36 } else { 22 }
    $SubFontSize   = if ($Config.FullScreen) { 9.5 } else { 8 }

    for ($c = 0; $c -lt $Cols; $c++) {
        $X = $PadX + ($c * ($CardW + $GapX))
        $HeaderLabels[$c].Visible = $HasAnyTitle
        $HeaderLabels[$c].Location = New-Object System.Drawing.Point($X, $HdrTop)
        $HeaderLabels[$c].Size = New-Object System.Drawing.Size($CardW, $HdrH)
        $HeaderLabels[$c].Font = New-Object System.Drawing.Font("Segoe UI", $WfFontSize, ([System.Drawing.FontStyle]::Bold -bor [System.Drawing.FontStyle]::Underline))
    }

    foreach ($Item in $CardControls) {
        $D = $Item.Data
        $X = $PadX + ($D.Col * ($CardW + $GapX))
        $Y = $GridTop + ($D.Row * ($CardH + $GapY))

        $Item.Panel.Location = New-Object System.Drawing.Point($X, $Y)
        $Item.Panel.Size = New-Object System.Drawing.Size($CardW, $CardH)
        Set-RoundedRegion $Item.Panel $Radius

        $Item.Title.Location = New-Object System.Drawing.Point(6, [int]($CardH * 0.08))
        $Item.Title.Size = New-Object System.Drawing.Size(($CardW - 12), [int]($CardH * 0.23))
        $Item.Title.Font = New-Object System.Drawing.Font("Segoe UI", $TitleFontSize, [System.Drawing.FontStyle]::Bold)

        $Item.Count.Location = New-Object System.Drawing.Point(6, [int]($CardH * 0.28))
        $Item.Count.Size = New-Object System.Drawing.Size(($CardW - 12), [int]($CardH * 0.45))
        $Item.Count.Font = New-Object System.Drawing.Font("Segoe UI", $CountFontSize, [System.Drawing.FontStyle]::Bold)

        $Item.Sub.Location = New-Object System.Drawing.Point(6, [int]($CardH * 0.74))
        $Item.Sub.Size = New-Object System.Drawing.Size(($CardW - 12), [int]($CardH * 0.20))
        $Item.Sub.Font = New-Object System.Drawing.Font("Segoe UI", $SubFontSize)
    }

    $Form.Invalidate()
}

# Shimmer animation
$ShimmerTimer = New-Object System.Windows.Forms.Timer
$ShimmerTimer.Interval = 28
$ShimmerTimer.Add_Tick({
    $AnyActive = $false
    foreach ($Item in $CardControls) {
        if ($Item.Panel.ShimmerPos -ge 0) {
            $AnyActive = $true
            $Item.Panel.ShimmerPos += 0.055
            if ($Item.Panel.ShimmerPos -gt 1.0) { $Item.Panel.ShimmerPos = -1.0 }
            $Item.Panel.Invalidate()
        }
    }
    if (-not $AnyActive) { $ShimmerTimer.Stop() }
})

function Update-PollLabel {
    $Text = switch ($Config.PollSeconds) {
        15  { "15 secs" }
        300 { "5 mins" }
        900 { "15 mins" }
        default { "$($Config.PollSeconds)s" }
    }
    $PollModeLbl.Text = "Every $Text"
}

function Update-LinesButton {
    $LinesBtn.Text = switch ($Config.GridLines) {
        "Vertical"   { "Lines: Vert" }
        "Horizontal" { "Lines: Horiz" }
        default      { "Lines: Off" }
    }
}

$RefreshUI = {
    Update-PollLabel
    Update-LinesButton
    $BgMain = if ($Config.LightMode) { [System.Drawing.Color]::FromArgb(224, 229, 236) } else { [System.Drawing.Color]::FromArgb(18, 20, 25) }
    $Form.BackColor = $BgMain
    $ThemeBtn.Text = if ($Config.LightMode) { "Dark Mode" } else { "Light Mode" }

    if ($Config.SetupMode) {
        $ModeBtn.Text = "Done Setup"
        $ModeBtn.BackColor = [System.Drawing.Color]::FromArgb(46, 110, 74)
        $StatusLbl.Text = "SETUP: Click titles or cards"
    } else {
        $ModeBtn.Text = "Setup Cards"
        $ModeBtn.BackColor = [System.Drawing.Color]::FromArgb(54, 60, 74)
        $StatusLbl.Text = "Last checked: $(Get-Date -Format 'HH:mm:ss')"
    }

    # Update Plain-Text Underlined Workflow Titles (5 Columns)
    for ($c = 0; $c -lt $Cols; $c++) {
        $HLbl = $HeaderLabels[$c]
        $PropName = "Header$c"
        $WfName = $Config.$PropName
        if ($Config.SetupMode) {
            $HLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
            $HLbl.Text = if ($WfName) { $WfName } else { "+ Workflow Title" }
            $HLbl.ForeColor = if ($Config.LightMode) { [System.Drawing.Color]::FromArgb(82, 96, 118) } else { [System.Drawing.Color]::FromArgb(145, 160, 185) }
        } else {
            $HLbl.Cursor = [System.Windows.Forms.Cursors]::Default
            $HLbl.Text = if ($WfName) { $WfName } else { "" }
            $HLbl.ForeColor = if ($Config.LightMode) { [System.Drawing.Color]::FromArgb(30, 41, 59) } else { [System.Drawing.Color]::FromArgb(215, 224, 238) }
        }
    }

    # Update 5x4 Cards
    foreach ($Item in $CardControls) {
        $D = $Item.Data
        if (-not $D.Path) {
            $Item.LastCount = $null
            $Item.IsActive = $Config.SetupMode
            if ($Config.SetupMode) {
                $Item.BaseColor = if ($Config.LightMode) { [System.Drawing.Color]::FromArgb(196, 205, 218) } else { [System.Drawing.Color]::FromArgb(52, 62, 82) }
                $Item.Panel.Cursor = [System.Windows.Forms.Cursors]::Hand
                $Item.Title.Text = "+ Link Folder"
                $Item.Title.ForeColor = if ($Config.LightMode) { [System.Drawing.Color]::FromArgb(45, 55, 72) } else { [System.Drawing.Color]::FromArgb(190, 205, 230) }
                $Item.Count.Text = ""
                $Item.Sub.Text = "R$($D.Row + 1) : C$($D.Col + 1)"
                $Item.Sub.ForeColor = if ($Config.LightMode) { [System.Drawing.Color]::FromArgb(82, 96, 118) } else { [System.Drawing.Color]::FromArgb(140, 155, 180) }
            } else {
                $Item.BaseColor = $BgMain
                $Item.Panel.Cursor = [System.Windows.Forms.Cursors]::Default
                $Item.Title.Text = ""; $Item.Count.Text = ""; $Item.Sub.Text = ""
            }
            $Item.Panel.BackColor = if ($Item.IsHovered -and $Item.IsActive) { Get-BrighterColor $Item.BaseColor 26 } else { $Item.BaseColor }
            continue
        }

        $Item.IsActive = $true
        $Item.Panel.Cursor = [System.Windows.Forms.Cursors]::Hand
        $Pal = $Palettes[$D.Color]
        if (-not $Pal) { $Pal = $Palettes["Slate"] }

        $Item.Title.Text = $D.Title
        $Item.Title.ForeColor = [System.Drawing.Color]::White

        if (-not (Test-Path $D.Path)) {
            $Item.BaseColor = [System.Drawing.Color]::FromArgb(95, 38, 44)
            $Item.Panel.BackColor = if ($Item.IsHovered) { Get-BrighterColor $Item.BaseColor 26 } else { $Item.BaseColor }
            $Item.Count.Text = "!"
            $Item.Count.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 120)
            $Item.Sub.Text = "Folder unreachable"
            $Item.Sub.ForeColor = [System.Drawing.Color]::LightCoral
            continue
        }

        if ($D.Recurse) {
            $RawCount = @(Get-ChildItem -Path $D.Path -Filter $D.Filter -File -Recurse -ErrorAction SilentlyContinue).Count
        } else {
            $RawCount = @(Get-ChildItem -Path $D.Path -Filter $D.Filter -File -ErrorAction SilentlyContinue).Count
        }

        $Adjusted = [Math]::Max(0, $RawCount + $D.Offset)
        $Item.Count.Text = $Adjusted.ToString()
        $SubSuffix = if ($D.Recurse) { " + sub" } else { "" }
        $Item.Sub.Text = if ($Config.SetupMode) { "$($D.Color)$SubSuffix  |  Edit" } else { "$($D.Filter)$SubSuffix" }
        $Item.Sub.ForeColor = [System.Drawing.Color]::FromArgb(225, 232, 242)

        if ($Adjusted -eq 0) {
            $Item.Count.ForeColor = [System.Drawing.Color]::FromArgb(215, 222, 232)
            $Item.BaseColor = Get-Color $Pal.Base
        } elseif ($Adjusted -lt $D.WarnAt) {
            $Item.Count.ForeColor = [System.Drawing.Color]::FromArgb(115, 245, 165)
            $Item.BaseColor = Get-Color $Pal.Base
        } else {
            $Item.Count.ForeColor = [System.Drawing.Color]::FromArgb(255, 115, 115)
            $Item.BaseColor = Get-Color $Pal.Dark
        }

        $Item.Panel.BackColor = if ($Item.IsHovered) { Get-BrighterColor $Item.BaseColor 26 } else { $Item.BaseColor }

        if (-not $Config.SetupMode -and $null -ne $Item.LastCount -and $Item.LastCount -ne $Adjusted) {
            $Item.Panel.ShimmerPos = 0.0
            $ShimmerTimer.Start()
        }
        $Item.LastCount = $Adjusted
    }
    $Form.Invalidate()
}

# EVENTS & TIMERS
$Timer = New-Object System.Windows.Forms.Timer
$Timer.Interval = $Config.PollSeconds * 1000
$Timer.Add_Tick({ if (-not $Config.SetupMode) { & $RefreshUI } })

$PollToggleBtn.Add_Click({
    $Config.PollSeconds = switch ($Config.PollSeconds) {
        15  { 300 }
        300 { 900 }
        default { 15 }
    }
    $Timer.Interval = $Config.PollSeconds * 1000
    Save-Config
    Update-PollLabel
})

$ModeBtn.Add_Click({
    $Config.SetupMode = -not $Config.SetupMode
    Save-Config
    Apply-WindowScale
    & $RefreshUI
})

$ThemeBtn.Add_Click({
    $Config.LightMode = -not $Config.LightMode
    Save-Config
    & $RefreshUI
})

$SizeBtn.Add_Click({
    $Config.FullScreen = -not $Config.FullScreen
    Save-Config
    Apply-WindowScale
})

$LinesBtn.Add_Click({
    $Config.GridLines = switch ($Config.GridLines) {
        "Off"        { "Vertical" }
        "Vertical"   { "Horizontal" }
        default      { "Off" }
    }
    Save-Config
    Update-LinesButton
    $Form.Invalidate()
})

$ResetBtn.Add_Click({
    $Ans = [System.Windows.Forms.MessageBox]::Show("Delete saved configuration and reset all 20 cards and titles?", "Reset Config", "YesNo", "Warning")
    if ($Ans -eq "Yes") {
        if (Test-Path $ConfigPath) { Remove-Item $ConfigPath -Force }
        $script:Config = New-DefaultConfig
        $CardControls | ForEach-Object -Begin { $idx = 0 } -Process { $_.Data = $Config.Cards[$idx]; $_.LastCount = $null; $idx++ }
        Apply-WindowScale
        & $RefreshUI
    }
})

$HelpBtn.Add_Click({
    [System.Windows.Forms.MessageBox]::Show(
        "1. Click 'Setup Cards' to add optional workflow titles and link up to 20 folders (5x4).`n" +
        "2. Pick a card color, file filter (e.g. *.pdf or *.*), and count offset (e.g. -1 to ignore a template file).`n" +
        "3. Tick 'Include files in subfolders' to count nested folders recursively.`n" +
        "4. Count colors: Green (<5), Red (5+ with darker card hue), Neutral (0).`n" +
        "5. Use 'Lines: Off / Vert / Horiz' for dotted dividers, and click any card to open its folder.",
        "Quick Help", "OK", "Information"
    )
})

Apply-WindowScale
$Timer.Start()
$HoverTimer.Start()
$Form.Add_Shown($RefreshUI)
[void]$Form.ShowDialog()
$Timer.Stop()
$HoverTimer.Stop()
$ShimmerTimer.Stop()
