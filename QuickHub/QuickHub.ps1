param(
    [string]$RunGroup,
    [string]$RunGroupId,
    [int]$DelayMinutes = 0,
    [switch]$Silent
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ("QuickHub.HotKeyWindow" -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using System.Runtime.InteropServices;

namespace QuickHub {
    public class QuickGroupButton : Button {
        public bool DelayReminder { get; set; }
        public bool SelectedGroup { get; set; }

        protected override void OnPaint(PaintEventArgs pevent) {
            base.OnPaint(pevent);

            Color borderColor = SelectedGroup ? Color.FromArgb(45, 105, 210) : Color.FromArgb(180, 180, 180);
            int borderSize = SelectedGroup ? 3 : 1;
            DashStyle dashStyle = (!SelectedGroup && DelayReminder) ? DashStyle.Dash : DashStyle.Solid;

            Rectangle rect = new Rectangle(0, 0, this.Width - 1, this.Height - 1);
            using (Pen pen = new Pen(borderColor, borderSize)) {
                pen.DashStyle = dashStyle;
                pevent.Graphics.DrawRectangle(pen, rect);
            }
        }
    }

    public class HotKeyWindow : NativeWindow, IDisposable {
        public event EventHandler HotKeyPressed;
        private const int WM_HOTKEY = 0x0312;
        [DllImport("user32.dll")]
        private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
        [DllImport("user32.dll")]
        private static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        public HotKeyWindow(Form form) {
            AssignHandle(form.Handle);
        }

        public bool Register(int id, uint modifiers, uint key) {
            return RegisterHotKey(this.Handle, id, modifiers, key);
        }

        public void Unregister(int id) {
            UnregisterHotKey(this.Handle, id);
        }

        protected override void WndProc(ref Message m) {
            if (m.Msg == WM_HOTKEY && HotKeyPressed != null) {
                HotKeyPressed(this, EventArgs.Empty);
            }
            base.WndProc(ref m);
        }

        public void Dispose() {
            ReleaseHandle();
        }
    }

}
"@
}

$ErrorActionPreference = "Stop"
$Script:RootDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Script:ConfigPath = Join-Path $Script:RootDir "groups.json"
$Script:TipsPath = Join-Path $Script:RootDir "command-tips.txt"
$Script:LogoPath = Join-Path $Script:RootDir "logo.png"
$Script:IconResources = @()

if ([string]::IsNullOrWhiteSpace($RunGroup) -and [string]::IsNullOrWhiteSpace($RunGroupId)) {
    $createdNew = $false
    $Script:SingleInstanceMutex = New-Object System.Threading.Mutex($true, "ZhuanZ_QuickHub_SingleInstance", [ref]$createdNew)
    if (-not $createdNew) {
        exit
    }
}

function New-DefaultConfig {
    return [ordered]@{
        groups = @(
            [ordered]@{
                id = [guid]::NewGuid().ToString()
                name = "示例程序组"
                items = @(
                    [ordered]@{ name = "记事本"; target = "notepad.exe"; arguments = ""; delaySeconds = 0 }
                )
            }
        )
    }
}

function Load-Config {
    if (-not (Test-Path -LiteralPath $Script:ConfigPath)) {
        $config = New-DefaultConfig
        Save-Config $config
        return $config
    }

    try {
        $raw = Get-Content -LiteralPath $Script:ConfigPath -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { throw "Empty config" }
        $config = ConvertFrom-Json $raw
        if (-not $config.groups) { $config.groups = @() }
        Ensure-GroupIds $config
        return $config
    }
    catch {
        $backup = "$Script:ConfigPath.bak_$(Get-Date -Format yyyyMMdd_HHmmss)"
        Copy-Item -LiteralPath $Script:ConfigPath -Destination $backup -ErrorAction SilentlyContinue
        $config = New-DefaultConfig
        Save-Config $config
        return $config
    }
}

function Ensure-GroupIds {
    param([object]$Config)
    foreach ($group in $Config.groups) {
        if ($group -is [System.Collections.IDictionary]) {
            if (-not $group.Contains("id") -or [string]::IsNullOrWhiteSpace([string]$group["id"])) {
                $group["id"] = [guid]::NewGuid().ToString()
            }
            continue
        }
        if (-not ($group.PSObject.Properties.Name -contains "id") -or [string]::IsNullOrWhiteSpace([string]$group.id)) {
            $group | Add-Member -MemberType NoteProperty -Name "id" -Value ([guid]::NewGuid().ToString())
        }
    }
}

function Save-Config {
    param([object]$Config)
    $Config | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $Script:ConfigPath -Encoding UTF8
}

function Get-StartupShortcutPath {
    $startup = [Environment]::GetFolderPath("Startup")
    return Join-Path $startup "快捷中枢.lnk"
}

function Test-StartupEnabled {
    return Test-Path -LiteralPath (Get-StartupShortcutPath)
}

function Set-StartupEnabled {
    param([bool]$Enabled)

    $shortcutPath = Get-StartupShortcutPath
    if (-not $Enabled) {
        if (Test-Path -LiteralPath $shortcutPath) {
            Remove-Item -LiteralPath $shortcutPath -Force
        }
        return
    }

    $launcherPath = Join-Path (Split-Path -Parent $Script:RootDir) "打开快捷中枢.vbs"
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = $launcherPath
    $shortcut.WorkingDirectory = Split-Path -Parent $Script:RootDir
    $shortcut.Description = "快捷中枢"
    $shortcut.Save()
}

function Get-Group {
    param([string]$Name)
    foreach ($group in $Script:Config.groups) {
        if ($group.name -eq $Name) { return $group }
    }
    return $null
}

function Get-GroupById {
    param([string]$Id)
    foreach ($group in $Script:Config.groups) {
        if ($group.id -eq $Id) { return $group }
    }
    return $null
}

function Get-ItemType {
    param([string]$Target)
    if ($Target -match "^https?://") { return "url" }
    if (Test-Path -LiteralPath $Target -PathType Container) { return "folder" }
    return "app"
}

function Start-GroupItem {
    param([object]$Item)

    $delay = 0
    [int]::TryParse([string]$Item.delaySeconds, [ref]$delay) | Out-Null
    if ($delay -gt 0) { Start-Sleep -Seconds $delay }

    $target = [string]$Item.target
    $arguments = [string]$Item.arguments
    $type = Get-ItemType $target

    if ($type -eq "url") {
        Start-Process $target
        return
    }

    if ($type -eq "folder") {
        Start-Process explorer.exe -ArgumentList "`"$target`""
        return
    }

    $options = @{ FilePath = $target }
    if (-not [string]::IsNullOrWhiteSpace($arguments)) {
        $options.ArgumentList = $arguments
    }
    Start-Process @options
}

function Test-IgnorableLaunchError {
    param(
        [object]$Item,
        [object]$Exception
    )

    $target = [string]$Item.target
    $message = [string]$Exception.Message
    $extension = [IO.Path]::GetExtension($target).ToLowerInvariant()

    if ($extension -in @(".lnk", ".url")) { return $true }
    if ($message -like "*找不到所需的全部信息*") { return $true }
    if ($message -like "*No process is associated*") { return $true }
    return $false
}

function Start-ProgramGroup {
    param([object]$Group)
    if (-not $Group) { throw "找不到这个程序组。" }

    if ($DelayMinutes -gt 0) {
        Start-Sleep -Seconds ($DelayMinutes * 60)
    }

    foreach ($item in $Group.items) {
        try {
            Start-GroupItem $item | Out-Null
        }
        catch {
            if (-not $Silent -and -not (Test-IgnorableLaunchError $item $_.Exception)) {
                [System.Windows.Forms.MessageBox]::Show("启动失败：$($item.name)`r`n$($_.Exception.Message)", "快捷中枢") | Out-Null
            }
        }
    }
}

function Start-ProgramGroupFromMain {
    param(
        [object]$Group,
        [int]$Minutes
    )

    if (-not $Group) { return }
    if ($Minutes -le 0) {
        Start-ProgramGroup $Group
        return
    }

    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -RunGroupId `"$($Group.id)`" -DelayMinutes $Minutes -Silent"
    return Start-Process powershell.exe -ArgumentList $arguments -WindowStyle Hidden -PassThru
}

function New-DelayOption {
    param([string]$Text, [int]$Minutes)
    return [pscustomobject]@{ Text = $Text; Minutes = $Minutes }
}

function New-ColorOption {
    param([string]$Name, [string]$Hex)
    return [pscustomobject]@{ Name = $Name; Hex = $Hex }
}

function Get-ButtonColorOptions {
    return @(
        (New-ColorOption "默认白" "#F5F5F5"),
        (New-ColorOption "浅蓝" "#DDEEFF"),
        (New-ColorOption "浅绿" "#DFF5E3"),
        (New-ColorOption "浅黄" "#FFF3C4"),
        (New-ColorOption "浅橙" "#FFE4CC"),
        (New-ColorOption "浅粉" "#FFE1EA"),
        (New-ColorOption "浅紫" "#E9E2FF"),
        (New-ColorOption "浅青" "#DDF7F4"),
        (New-ColorOption "浅灰" "#ECEFF3")
    )
}

function Convert-HexToColor {
    param([string]$Hex)
    if ([string]::IsNullOrWhiteSpace($Hex)) { $Hex = "#F5F5F5" }
    try {
        return [System.Drawing.ColorTranslator]::FromHtml($Hex)
    }
    catch {
        return [System.Drawing.ColorTranslator]::FromHtml("#F5F5F5")
    }
}

function Get-AppIcon {
    if (-not (Test-Path -LiteralPath $Script:LogoPath)) {
        return [System.Drawing.SystemIcons]::Application
    }

    try {
        $source = [System.Drawing.Image]::FromFile($Script:LogoPath)
        $bitmap = New-Object System.Drawing.Bitmap 64, 64
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.Clear([System.Drawing.Color]::Transparent)
        $graphics.DrawImage($source, 0, 0, 64, 64)
        $graphics.Dispose()
        $source.Dispose()
        $icon = [System.Drawing.Icon]::FromHandle($bitmap.GetHicon())
        $Script:IconResources += $bitmap
        $Script:IconResources += $icon
        return $icon
    }
    catch {
        return [System.Drawing.SystemIcons]::Application
    }
}

function New-RowFromTarget {
    param([string]$Target)
    $name = $Target
    if ($Target -match "^https?://") {
        try { $name = ([Uri]$Target).Host } catch { $name = $Target }
    }
    elseif (Test-Path -LiteralPath $Target) {
        $item = Get-Item -LiteralPath $Target
        $name = if ($item.PSIsContainer) { $item.Name } else { [IO.Path]::GetFileNameWithoutExtension($item.Name) }
    }
    return @($name, $Target, "")
}

function Get-StartMenuShortcuts {
    $roots = @(
        [Environment]::GetFolderPath("StartMenu"),
        [Environment]::GetFolderPath("CommonStartMenu")
    )

    $items = @()
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        Get-ChildItem -LiteralPath $root -Recurse -File -Filter "*.lnk" -ErrorAction SilentlyContinue | ForEach-Object {
            $relative = $_.FullName.Substring($root.Length).TrimStart("\")
            $display = [IO.Path]::ChangeExtension($relative, $null)
            $items += [pscustomobject]@{
                Name = $display
                Path = $_.FullName
            }
        }
    }

    return $items | Sort-Object Name -Unique
}

function Show-StartMenuPicker {
    param([bool]$TopMost = $false)

    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = "从开始菜单选择程序"
    $dialog.Size = New-Object System.Drawing.Size(620, 560)
    $dialog.MinimumSize = New-Object System.Drawing.Size(540, 460)
    $dialog.StartPosition = "CenterParent"
    $dialog.TopMost = $TopMost

    $searchBox = New-Object System.Windows.Forms.TextBox
    $searchBox.Location = New-Object System.Drawing.Point(16, 16)
    $searchBox.Size = New-Object System.Drawing.Size(570, 26)
    $searchBox.Anchor = "Top,Left,Right"
    $dialog.Controls.Add($searchBox)

    $list = New-Object System.Windows.Forms.ListView
    $list.Location = New-Object System.Drawing.Point(16, 56)
    $list.Size = New-Object System.Drawing.Size(570, 390)
    $list.Anchor = "Top,Bottom,Left,Right"
    $list.View = "Details"
    $list.FullRowSelect = $true
    $list.MultiSelect = $true
    [void]$list.Columns.Add("程序", 260)
    [void]$list.Columns.Add("快捷方式路径", 285)
    $dialog.Controls.Add($list)

    $okButton = New-Object System.Windows.Forms.Button
    $okButton.Text = "添加选中"
    $okButton.Location = New-Object System.Drawing.Point(392, 468)
    $okButton.Size = New-Object System.Drawing.Size(95, 34)
    $okButton.Anchor = "Bottom,Right"
    $okButton.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dialog.Controls.Add($okButton)

    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = "取消"
    $cancelButton.Location = New-Object System.Drawing.Point(505, 468)
    $cancelButton.Size = New-Object System.Drawing.Size(80, 34)
    $cancelButton.Anchor = "Bottom,Right"
    $cancelButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dialog.Controls.Add($cancelButton)

    $allItems = @(Get-StartMenuShortcuts)

    function Refresh-StartMenuList {
        $keyword = $searchBox.Text.Trim()
        $list.Items.Clear()
        foreach ($entry in $allItems) {
            if ($keyword -and $entry.Name -notlike "*$keyword*" -and $entry.Path -notlike "*$keyword*") { continue }
            $row = New-Object System.Windows.Forms.ListViewItem($entry.Name)
            [void]$row.SubItems.Add($entry.Path)
            $row.Tag = $entry
            [void]$list.Items.Add($row)
        }
    }

    $searchBox.Add_TextChanged({ Refresh-StartMenuList })
    Refresh-StartMenuList

    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return @() }

    $selected = @()
    foreach ($row in $list.SelectedItems) {
        $selected += $row.Tag
    }
    return $selected
}

function Show-GroupEditor {
    param(
        [object]$Group,
        [bool]$TopMost = $false
    )

    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = if ($Group) { "设置程序组" } else { "新建程序组" }
    $dialog.Size = New-Object System.Drawing.Size(820, 560)
    $dialog.MinimumSize = New-Object System.Drawing.Size(760, 500)
    $dialog.StartPosition = "CenterParent"
    $dialog.TopMost = $TopMost

    $nameLabel = New-Object System.Windows.Forms.Label
    $nameLabel.Text = "程序组名称"
    $nameLabel.Location = New-Object System.Drawing.Point(18, 20)
    $nameLabel.Size = New-Object System.Drawing.Size(90, 24)
    $dialog.Controls.Add($nameLabel)

    $nameBox = New-Object System.Windows.Forms.TextBox
    $nameBox.Location = New-Object System.Drawing.Point(112, 18)
    $nameBox.Size = New-Object System.Drawing.Size(210, 26)
    $nameBox.Text = if ($Group) { [string]$Group.name } else { "新程序组" }
    $dialog.Controls.Add($nameBox)

    $colorLabel = New-Object System.Windows.Forms.Label
    $colorLabel.Text = "按钮颜色"
    $colorLabel.Location = New-Object System.Drawing.Point(335, 20)
    $colorLabel.Size = New-Object System.Drawing.Size(70, 24)
    $dialog.Controls.Add($colorLabel)

    $colorBox = New-Object System.Windows.Forms.ComboBox
    $colorBox.DropDownStyle = "DropDownList"
    $colorBox.DisplayMember = "Name"
    $colorBox.Location = New-Object System.Drawing.Point(405, 18)
    $colorBox.Size = New-Object System.Drawing.Size(110, 26)
    $colorOptions = @(Get-ButtonColorOptions)
    foreach ($option in $colorOptions) {
        [void]$colorBox.Items.Add($option)
    }
    $selectedColor = if ($Group -and $Group.buttonColor) { [string]$Group.buttonColor } else { "#F5F5F5" }
    $colorBox.SelectedIndex = 0
    for ($i = 0; $i -lt $colorBox.Items.Count; $i++) {
        if ($colorBox.Items[$i].Hex -eq $selectedColor) {
            $colorBox.SelectedIndex = $i
            break
        }
    }
    $dialog.Controls.Add($colorBox)

    $colorPreview = New-Object System.Windows.Forms.Label
    $colorPreview.Text = "预览"
    $colorPreview.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $colorPreview.BorderStyle = "FixedSingle"
    $colorPreview.Location = New-Object System.Drawing.Point(525, 18)
    $colorPreview.Size = New-Object System.Drawing.Size(58, 26)
    $colorPreview.BackColor = Convert-HexToColor $colorBox.SelectedItem.Hex
    $colorPreview.ForeColor = [System.Drawing.Color]::Black
    $dialog.Controls.Add($colorPreview)

    $delayReminderCheck = New-Object System.Windows.Forms.CheckBox
    $delayReminderCheck.Text = "延迟启动提醒"
    $delayReminderCheck.Location = New-Object System.Drawing.Point(600, 20)
    $delayReminderCheck.Size = New-Object System.Drawing.Size(120, 24)
    $delayReminderCheck.Checked = if ($Group -and $Group.delayReminder) { [bool]$Group.delayReminder } else { $false }
    $dialog.Controls.Add($delayReminderCheck)

    $areaLabel = New-Object System.Windows.Forms.Label
    $areaLabel.Text = "显示区域"
    $areaLabel.Location = New-Object System.Drawing.Point(600, 48)
    $areaLabel.Size = New-Object System.Drawing.Size(70, 24)
    $dialog.Controls.Add($areaLabel)

    $areaBox = New-Object System.Windows.Forms.ComboBox
    $areaBox.DropDownStyle = "DropDownList"
    $areaBox.Location = New-Object System.Drawing.Point(670, 46)
    $areaBox.Size = New-Object System.Drawing.Size(100, 26)
    [void]$areaBox.Items.Add("上方")
    [void]$areaBox.Items.Add("下方")
    $areaBox.SelectedItem = if ($Group -and $Group.displayArea -eq "bottom") { "下方" } else { "上方" }
    $dialog.Controls.Add($areaBox)

    $tip = New-Object System.Windows.Forms.Label
    $tip.Text = "可以把桌面快捷方式、exe、文件夹拖进下面表格，也可以直接输入网址。"
    $tip.Location = New-Object System.Drawing.Point(18, 48)
    $tip.Size = New-Object System.Drawing.Size(560, 24)
    $dialog.Controls.Add($tip)

    $table = New-Object System.Data.DataTable
    [void]$table.Columns.Add("显示名称")
    [void]$table.Columns.Add("程序路径或网址")
    [void]$table.Columns.Add("启动参数")

    if ($Group) {
        foreach ($item in $Group.items) {
            [void]$table.Rows.Add($item.name, $item.target, $item.arguments)
        }
    }

    $grid = New-Object System.Windows.Forms.DataGridView
    $grid.Location = New-Object System.Drawing.Point(18, 82)
    $grid.Size = New-Object System.Drawing.Size(770, 330)
    $grid.Anchor = "Top,Bottom,Left,Right"
    $grid.AllowUserToAddRows = $true
    $grid.AllowUserToDeleteRows = $true
    $grid.AutoSizeColumnsMode = "Fill"
    $grid.DataSource = $table
    $grid.AllowDrop = $true
    $dialog.Controls.Add($grid)

    $grid.Add_DragEnter({
        if ($_.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop) -or $_.Data.GetDataPresent([Windows.Forms.DataFormats]::Text)) {
            $_.Effect = [Windows.Forms.DragDropEffects]::Copy
        }
    })

    $grid.Add_DragDrop({
        if ($_.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) {
            foreach ($path in $_.Data.GetData([Windows.Forms.DataFormats]::FileDrop)) {
                [void]$table.Rows.Add((New-RowFromTarget $path))
            }
        }
        elseif ($_.Data.GetDataPresent([Windows.Forms.DataFormats]::Text)) {
            $text = [string]$_.Data.GetData([Windows.Forms.DataFormats]::Text)
            foreach ($line in ($text -split "`r?`n")) {
                if (-not [string]::IsNullOrWhiteSpace($line)) {
                    [void]$table.Rows.Add((New-RowFromTarget $line.Trim()))
                }
            }
        }
    })

    $browseButton = New-Object System.Windows.Forms.Button
    $browseButton.Text = "选择程序"
    $browseButton.Location = New-Object System.Drawing.Point(18, 430)
    $browseButton.Size = New-Object System.Drawing.Size(100, 34)
    $browseButton.Anchor = "Bottom,Left"
    $dialog.Controls.Add($browseButton)

    $folderButton = New-Object System.Windows.Forms.Button
    $folderButton.Text = "选择文件夹"
    $folderButton.Location = New-Object System.Drawing.Point(132, 430)
    $folderButton.Size = New-Object System.Drawing.Size(100, 34)
    $folderButton.Anchor = "Bottom,Left"
    $dialog.Controls.Add($folderButton)

    $startMenuButton = New-Object System.Windows.Forms.Button
    $startMenuButton.Text = "开始菜单选择"
    $startMenuButton.Location = New-Object System.Drawing.Point(246, 430)
    $startMenuButton.Size = New-Object System.Drawing.Size(115, 34)
    $startMenuButton.Anchor = "Bottom,Left"
    $dialog.Controls.Add($startMenuButton)

    $deleteButton = New-Object System.Windows.Forms.Button
    $deleteButton.Text = "删除选中项"
    $deleteButton.Location = New-Object System.Drawing.Point(375, 430)
    $deleteButton.Size = New-Object System.Drawing.Size(105, 34)
    $deleteButton.Anchor = "Bottom,Left"
    $dialog.Controls.Add($deleteButton)

    $tipsButton = New-Object System.Windows.Forms.Button
    $tipsButton.Text = "常用命令说明"
    $tipsButton.Location = New-Object System.Drawing.Point(494, 430)
    $tipsButton.Size = New-Object System.Drawing.Size(120, 34)
    $tipsButton.Anchor = "Bottom,Left"
    $dialog.Controls.Add($tipsButton)

    $okButton = New-Object System.Windows.Forms.Button
    $okButton.Text = "保存"
    $okButton.Location = New-Object System.Drawing.Point(610, 470)
    $okButton.Size = New-Object System.Drawing.Size(80, 34)
    $okButton.Anchor = "Bottom,Right"
    $okButton.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dialog.Controls.Add($okButton)

    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = "取消"
    $cancelButton.Location = New-Object System.Drawing.Point(708, 470)
    $cancelButton.Size = New-Object System.Drawing.Size(80, 34)
    $cancelButton.Anchor = "Bottom,Right"
    $cancelButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dialog.Controls.Add($cancelButton)

    $deleteGroupButton = New-Object System.Windows.Forms.Button
    $deleteGroupButton.Text = "删除这个程序组"
    $deleteGroupButton.Location = New-Object System.Drawing.Point(470, 470)
    $deleteGroupButton.Size = New-Object System.Drawing.Size(120, 34)
    $deleteGroupButton.Anchor = "Bottom,Right"
    $deleteGroupButton.Visible = $null -ne $Group
    $dialog.Controls.Add($deleteGroupButton)

    $browseButton.Add_Click({
        $fileDialog = New-Object System.Windows.Forms.OpenFileDialog
        $fileDialog.Filter = "程序和快捷方式|*.exe;*.lnk;*.bat;*.cmd;*.ps1|所有文件|*.*"
        $fileDialog.Multiselect = $true
        if ($fileDialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            foreach ($path in $fileDialog.FileNames) {
                [void]$table.Rows.Add((New-RowFromTarget $path))
            }
        }
    })

    $folderButton.Add_Click({
        $folderDialog = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($folderDialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            [void]$table.Rows.Add((New-RowFromTarget $folderDialog.SelectedPath))
        }
    })

    $startMenuButton.Add_Click({
        $selected = Show-StartMenuPicker -TopMost $dialog.TopMost
        foreach ($entry in $selected) {
            [void]$table.Rows.Add($entry.Name, $entry.Path, "")
        }
    })

    $deleteButton.Add_Click({
        foreach ($row in @($grid.SelectedRows)) {
            if (-not $row.IsNewRow) { $grid.Rows.Remove($row) }
        }
    })

    $colorBox.Add_SelectedIndexChanged({
        if ($colorBox.SelectedItem) {
            $colorPreview.BackColor = Convert-HexToColor $colorBox.SelectedItem.Hex
        }
    })

    $tipsButton.Add_Click({
        Show-CommandTipsDialog -TopMost $dialog.TopMost
    })

    $deleteGroupButton.Add_Click({
        $answer = [System.Windows.Forms.MessageBox]::Show("确定删除这个程序组吗？", "快捷中枢", "YesNo", "Warning")
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        $dialog.Tag = "DELETE_GROUP"
        $dialog.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $dialog.Close()
    })

    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return $null }

    if ([string]$dialog.Tag -eq "DELETE_GROUP") {
        return [ordered]@{
            deleteGroup = $true
            id = if ($Group -and $Group.id) { [string]$Group.id } else { "" }
        }
    }

    $groupName = $nameBox.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($groupName)) {
        [System.Windows.Forms.MessageBox]::Show("程序组名称不能为空。", "快捷中枢") | Out-Null
        return $null
    }

    $items = @()
    foreach ($row in $table.Rows) {
        $target = [string]$row["程序路径或网址"]
        if ([string]::IsNullOrWhiteSpace($target)) { continue }

        $name = [string]$row["显示名称"]
        if ([string]::IsNullOrWhiteSpace($name)) { $name = $target }

        $items += [ordered]@{
            name = $name
            target = $target.Trim()
            arguments = ([string]$row["启动参数"]).Trim()
            delaySeconds = 0
        }
    }

    return [ordered]@{
        id = if ($Group -and $Group.id) { [string]$Group.id } else { [guid]::NewGuid().ToString() }
        name = $groupName
        buttonColor = [string]$colorBox.SelectedItem.Hex
        delayReminder = [bool]$delayReminderCheck.Checked
        displayArea = if ($areaBox.SelectedItem -eq "下方") { "bottom" } else { "top" }
        items = $items
    }
}

function Show-CommandTipsDialog {
    param([bool]$TopMost = $false)

    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = "常用命令说明"
    $dialog.Size = New-Object System.Drawing.Size(720, 620)
    $dialog.MinimumSize = New-Object System.Drawing.Size(620, 480)
    $dialog.StartPosition = "CenterParent"
    $dialog.TopMost = $TopMost

    $textBox = New-Object System.Windows.Forms.TextBox
    $textBox.Multiline = $true
    $textBox.ScrollBars = "Vertical"
    $textBox.AcceptsReturn = $true
    $textBox.AcceptsTab = $true
    $textBox.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10)
    $textBox.Location = New-Object System.Drawing.Point(16, 16)
    $textBox.Size = New-Object System.Drawing.Size(670, 500)
    $textBox.Anchor = "Top,Bottom,Left,Right"
    if (Test-Path -LiteralPath $Script:TipsPath) {
        $textBox.Text = Get-Content -LiteralPath $Script:TipsPath -Raw -Encoding UTF8
    }
    $dialog.Controls.Add($textBox)

    $saveButton = New-Object System.Windows.Forms.Button
    $saveButton.Text = "保存说明"
    $saveButton.Location = New-Object System.Drawing.Point(500, 530)
    $saveButton.Size = New-Object System.Drawing.Size(90, 34)
    $saveButton.Anchor = "Bottom,Right"
    $dialog.Controls.Add($saveButton)

    $closeButton = New-Object System.Windows.Forms.Button
    $closeButton.Text = "关闭"
    $closeButton.Location = New-Object System.Drawing.Point(606, 530)
    $closeButton.Size = New-Object System.Drawing.Size(80, 34)
    $closeButton.Anchor = "Bottom,Right"
    $closeButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dialog.Controls.Add($closeButton)

    $saveButton.Add_Click({
        $textBox.Text | Set-Content -LiteralPath $Script:TipsPath -Encoding UTF8
        [System.Windows.Forms.MessageBox]::Show("已保存说明。", "快捷中枢") | Out-Null
    })

    [void]$dialog.ShowDialog()
}

function Show-MainWindow {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "快捷中枢"
    $form.Size = New-Object System.Drawing.Size(900, 620)
    $form.MinimumSize = New-Object System.Drawing.Size(760, 520)
    $form.StartPosition = "CenterScreen"
    $form.ShowInTaskbar = $false
    $appIcon = Get-AppIcon
    $form.Icon = $appIcon

    $header = New-Object System.Windows.Forms.Label
    $header.Text = "快捷中枢"
    $header.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 18, [System.Drawing.FontStyle]::Bold)
    $header.Location = New-Object System.Drawing.Point(18, 14)
    $header.Size = New-Object System.Drawing.Size(180, 40)
    $form.Controls.Add($header)

    $newButton = New-Object System.Windows.Forms.Button
    $newButton.Text = "新建程序组"
    $newButton.Location = New-Object System.Drawing.Point(510, 16)
    $newButton.Size = New-Object System.Drawing.Size(110, 34)
    $newButton.Anchor = "Top,Right"
    $form.Controls.Add($newButton)

    $editButton = New-Object System.Windows.Forms.Button
    $editButton.Text = "编辑选中"
    $editButton.Location = New-Object System.Drawing.Point(632, 16)
    $editButton.Size = New-Object System.Drawing.Size(100, 34)
    $editButton.Anchor = "Top,Right"

    $deleteButton = New-Object System.Windows.Forms.Button
    $deleteButton.Text = "删除选中"
    $deleteButton.Location = New-Object System.Drawing.Point(744, 16)
    $deleteButton.Size = New-Object System.Drawing.Size(100, 34)
    $deleteButton.Anchor = "Top,Right"

    $delayLabel = New-Object System.Windows.Forms.Label
    $delayLabel.Text = "延迟启动"
    $delayLabel.Location = New-Object System.Drawing.Point(145, 66)
    $delayLabel.Size = New-Object System.Drawing.Size(70, 24)
    $form.Controls.Add($delayLabel)

    $runNowCheck = New-Object System.Windows.Forms.CheckBox
    $runNowCheck.Text = "立即执行"
    $runNowCheck.Location = New-Object System.Drawing.Point(18, 65)
    $runNowCheck.Size = New-Object System.Drawing.Size(90, 24)
    $runNowCheck.Checked = $true
    $form.Controls.Add($runNowCheck)

    $delayBox = New-Object System.Windows.Forms.ComboBox
    $delayBox.DropDownStyle = "DropDownList"
    $delayBox.Location = New-Object System.Drawing.Point(218, 63)
    $delayBox.Size = New-Object System.Drawing.Size(130, 26)
    $delayBox.DisplayMember = "Text"
    foreach ($minute in @(1, 5, 10, 20, 30, 60, 120, 180, 240, 300)) {
        [void]$delayBox.Items.Add((New-DelayOption "$minute 分钟后" $minute))
    }
    $delayBox.SelectedIndex = 0
    $delayBox.Enabled = $false
    $form.Controls.Add($delayBox)

    $editModeCheck = New-Object System.Windows.Forms.CheckBox
    $editModeCheck.Text = "编辑模式"
    $editModeCheck.Location = New-Object System.Drawing.Point(370, 65)
    $editModeCheck.Size = New-Object System.Drawing.Size(100, 24)
    $form.Controls.Add($editModeCheck)

    $modeTip = New-Object System.Windows.Forms.Label
    $modeTip.Text = "编辑模式下点击按钮只选中，不执行。"
    $modeTip.Location = New-Object System.Drawing.Point(18, 92)
    $modeTip.Size = New-Object System.Drawing.Size(260, 24)
    $form.Controls.Add($modeTip)

    $startupCheck = New-Object System.Windows.Forms.CheckBox
    $startupCheck.Text = "随 Windows 启动"
    $startupCheck.Location = New-Object System.Drawing.Point(350, 92)
    $startupCheck.Size = New-Object System.Drawing.Size(140, 24)
    $startupCheck.Checked = Test-StartupEnabled
    $form.Controls.Add($startupCheck)

    $topMostCheck = New-Object System.Windows.Forms.CheckBox
    $topMostCheck.Text = "窗口置顶"
    $topMostCheck.Location = New-Object System.Drawing.Point(480, 65)
    $topMostCheck.Size = New-Object System.Drawing.Size(90, 24)
    $form.Controls.Add($topMostCheck)

    $hotkeyLabel = New-Object System.Windows.Forms.Label
    $hotkeyLabel.Text = "激活热键：Ctrl + Alt + Q"
    $hotkeyLabel.Location = New-Object System.Drawing.Point(665, 66)
    $hotkeyLabel.Size = New-Object System.Drawing.Size(220, 24)
    $form.Controls.Add($hotkeyLabel)

    $minimizeToTrayCheck = New-Object System.Windows.Forms.CheckBox
    $minimizeToTrayCheck.Text = "关闭到托盘"
    $minimizeToTrayCheck.Location = New-Object System.Drawing.Point(575, 65)
    $minimizeToTrayCheck.Size = New-Object System.Drawing.Size(120, 24)
    $minimizeToTrayCheck.Checked = $true
    $form.Controls.Add($minimizeToTrayCheck)

    $Script:AllowRealExit = $false
    $trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
    $showMenuItem = New-Object System.Windows.Forms.ToolStripMenuItem("显示主窗口")
    $exitMenuItem = New-Object System.Windows.Forms.ToolStripMenuItem("退出")
    [void]$trayMenu.Items.Add($showMenuItem)
    [void]$trayMenu.Items.Add($exitMenuItem)

    $trayIcon = New-Object System.Windows.Forms.NotifyIcon
    $trayIcon.Text = "快捷中枢"
    $trayIcon.Icon = $appIcon
    $trayIcon.ContextMenuStrip = $trayMenu
    $trayIcon.Visible = $true
    $appContext = New-Object System.Windows.Forms.ApplicationContext

    function Show-MainFormFromTray {
        $form.Show()
        if ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
            $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
        }
        $form.Activate()
    }

    function Hide-MainFormToTray {
        $form.Hide()
        $trayIcon.Visible = $true
    }

    $trayIcon.Add_DoubleClick({
        Show-MainFormFromTray
    })
    $showMenuItem.Add_Click({
        Show-MainFormFromTray
    })
    $exitMenuItem.Add_Click({
        $Script:AllowRealExit = $true
        $trayIcon.Visible = $false
        $form.Close()
        $appContext.ExitThread()
    })

    $topPanel = New-Object System.Windows.Forms.FlowLayoutPanel
    $topPanel.Location = New-Object System.Drawing.Point(18, 125)
    $topPanel.Size = New-Object System.Drawing.Size(836, 160)
    $topPanel.Anchor = "Top,Left,Right"
    $topPanel.AutoScroll = $true
    $topPanel.WrapContents = $true
    $form.Controls.Add($topPanel)

    $separator = New-Object System.Windows.Forms.Label
    $separator.BorderStyle = "Fixed3D"
    $separator.Location = New-Object System.Drawing.Point(18, 292)
    $separator.Size = New-Object System.Drawing.Size(836, 2)
    $separator.Anchor = "Top,Left,Right"
    $form.Controls.Add($separator)

    $bottomPanel = New-Object System.Windows.Forms.FlowLayoutPanel
    $bottomPanel.Location = New-Object System.Drawing.Point(18, 302)
    $bottomPanel.Size = New-Object System.Drawing.Size(836, 173)
    $bottomPanel.Anchor = "Top,Bottom,Left,Right"
    $bottomPanel.AutoScroll = $true
    $bottomPanel.WrapContents = $true
    $form.Controls.Add($bottomPanel)

    $recordLabel = New-Object System.Windows.Forms.Label
    $recordLabel.Text = "最近任务记录"
    $recordLabel.Location = New-Object System.Drawing.Point(18, 488)
    $recordLabel.Size = New-Object System.Drawing.Size(120, 24)
    $recordLabel.Anchor = "Bottom,Left"
    $form.Controls.Add($recordLabel)

    $recordBox = New-Object System.Windows.Forms.ListBox
    $recordBox.Location = New-Object System.Drawing.Point(18, 512)
    $recordBox.Size = New-Object System.Drawing.Size(836, 58)
    $recordBox.Anchor = "Bottom,Left,Right"
    $recordBox.DisplayMember = "Text"
    $form.Controls.Add($recordBox)

    $recordMenu = New-Object System.Windows.Forms.ContextMenuStrip
    $cancelRecordMenuItem = New-Object System.Windows.Forms.ToolStripMenuItem("取消未执行任务")
    [void]$recordMenu.Items.Add($cancelRecordMenuItem)
    $recordBox.ContextMenuStrip = $recordMenu

    $selectedGroupName = $null

    function Add-TaskRecord {
        param(
            [string]$Text,
            [int]$ProcessId = 0,
            [bool]$Pending = $false
        )
        $record = [pscustomobject]@{
            Text = "$(Get-Date -Format 'HH:mm:ss')  $Text"
            ProcessId = $ProcessId
            Pending = $Pending
        }
        [void]$recordBox.Items.Insert(0, $record)
        while ($recordBox.Items.Count -gt 3) {
            $recordBox.Items.RemoveAt($recordBox.Items.Count - 1)
        }
    }

    function Refresh-TaskRecordItem {
        param([object]$Record)
        $index = $recordBox.Items.IndexOf($Record)
        if ($index -ge 0) {
            $recordBox.Items[$index] = $Record
        }
    }

    $cancelRecordMenuItem.Add_Click({
        $record = $recordBox.SelectedItem
        if (-not $record -or -not $record.Pending -or $record.ProcessId -le 0) { return }
        try {
            $process = Get-Process -Id $record.ProcessId -ErrorAction SilentlyContinue
            if ($process) {
                Stop-Process -Id $record.ProcessId -Force
            }
            $record.Pending = $false
            $record.Text = "$(Get-Date -Format 'HH:mm:ss')  已取消 " + ($record.Text -replace '^\d{2}:\d{2}:\d{2}\s+', '')
            Refresh-TaskRecordItem $record
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show("取消任务失败：$($_.Exception.Message)", "快捷中枢") | Out-Null
        }
    })

    $recordMenu.Add_Opening({
        $record = $recordBox.SelectedItem
        $canCancel = $false
        if ($record -and $record.Pending -and $record.ProcessId -gt 0) {
            $canCancel = $null -ne (Get-Process -Id $record.ProcessId -ErrorAction SilentlyContinue)
        }
        $cancelRecordMenuItem.Enabled = $canCancel
    })

    $pendingTimer = New-Object System.Windows.Forms.Timer
    $pendingTimer.Interval = 3000
    $pendingTimer.Add_Tick({
        foreach ($record in @($recordBox.Items)) {
            if ($record.Pending -and $record.ProcessId -gt 0) {
                $process = Get-Process -Id $record.ProcessId -ErrorAction SilentlyContinue
                if (-not $process) {
                    $record.Pending = $false
                    Refresh-TaskRecordItem $record
                }
            }
        }
    })
    $pendingTimer.Start()

    function Set-SelectedButton {
        param($Button)
        foreach ($panel in @($topPanel, $bottomPanel)) {
            foreach ($control in $panel.Controls) {
                if ($control -is [System.Windows.Forms.Button]) {
                    $group = Get-GroupById ([string]$control.Tag)
                    $control.BackColor = Convert-HexToColor $(if ($group -and $group.buttonColor) { [string]$group.buttonColor } else { "#F5F5F5" })
                    $control.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(180, 180, 180)
                    $control.FlatAppearance.BorderSize = 1
                    if ($control -is [QuickHub.QuickGroupButton]) {
                        $control.SelectedGroup = $false
                        $control.Invalidate()
                    }
                }
            }
        }
        if ($Button) {
            $Button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(45, 105, 210)
            $Button.FlatAppearance.BorderSize = 3
            if ($Button -is [QuickHub.QuickGroupButton]) {
                $Button.SelectedGroup = $true
                $Button.Invalidate()
            }
            $Script:SelectedGroupName = [string]$Button.Tag
        }
    }

    function Refresh-GroupButtons {
        $topPanel.Controls.Clear()
        $bottomPanel.Controls.Clear()
        foreach ($group in $Script:Config.groups) {
            $button = New-Object QuickHub.QuickGroupButton
            $button.Text = if ($group.delayReminder) { "[延] " + [string]$group.name } else { [string]$group.name }
            $button.Tag = [string]$group.id
            $button.DelayReminder = [bool]$group.delayReminder
            $button.Size = New-Object System.Drawing.Size(130, 56)
            $button.Margin = New-Object System.Windows.Forms.Padding(5)
            $button.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
            $button.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
            $button.ForeColor = [System.Drawing.Color]::Black
            $button.BackColor = Convert-HexToColor $(if ($group.buttonColor) { [string]$group.buttonColor } else { "#F5F5F5" })
            $button.UseVisualStyleBackColor = $false
            $button.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
            $button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(180, 180, 180)
            $button.FlatAppearance.BorderSize = 1
            $button.Add_Click({
                Set-SelectedButton $this
                $groupToRun = Get-GroupById ([string]$this.Tag)
                if ($editModeCheck.Checked) {
                    $updated = Show-GroupEditor -Group $groupToRun -TopMost $form.TopMost
                    Apply-GroupEditorResult $groupToRun $updated
                    return
                }
                $minutes = 0
                if (-not $runNowCheck.Checked -and $delayBox.SelectedItem) { $minutes = [int]$delayBox.SelectedItem.Minutes }
                if ($runNowCheck.Checked -and $groupToRun.delayReminder) {
                    $answer = [System.Windows.Forms.MessageBox]::Show("[" + $groupToRun.name + "] 设置了延迟启动提醒。确定要立即执行吗？", "快捷中枢", "YesNo", "Warning")
                    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
                }
                $delayProcess = Start-ProgramGroupFromMain $groupToRun $minutes
                if ($minutes -gt 0) {
                    $processId = if ($delayProcess) { [int]$delayProcess.Id } else { 0 }
                    Add-TaskRecord -Text ("延迟执行程序组 ""{0}""，{1} 分钟后执行" -f $groupToRun.name, $minutes) -ProcessId $processId -Pending $true
                }
                else {
                    Add-TaskRecord -Text ("已执行程序组 ""{0}""" -f $groupToRun.name)
                }
            })
            $button.Add_MouseUp({
                if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
                    Set-SelectedButton $this
                }
            })
            if ($group.displayArea -eq "bottom") {
                $bottomPanel.Controls.Add($button)
            }
            else {
                $topPanel.Controls.Add($button)
            }
        }
    }

    function Get-SelectedGroup {
        if (-not $Script:SelectedGroupName) { return $null }
        return Get-GroupById $Script:SelectedGroupName
    }

    function Apply-GroupEditorResult {
        param(
            [object]$Group,
            [object]$Updated
        )

        if (-not $Group -or -not $Updated) { return }

        if ($Updated.deleteGroup) {
            $Script:Config.groups = @($Script:Config.groups | Where-Object { $_.id -ne $Group.id })
            $Script:SelectedGroupName = $null
            Save-Config $Script:Config
            Refresh-GroupButtons
            return
        }

        if ($group.PSObject.Properties.Name -contains "id") {
            $group.id = $updated.id
        }
        else {
            $group | Add-Member -MemberType NoteProperty -Name "id" -Value $updated.id
        }
        $group.name = $updated.name
        if ($group.PSObject.Properties.Name -contains "buttonColor") {
            $group.buttonColor = $updated.buttonColor
        }
        else {
            $group | Add-Member -MemberType NoteProperty -Name "buttonColor" -Value $updated.buttonColor
        }
        if ($group.PSObject.Properties.Name -contains "delayReminder") {
            $group.delayReminder = $updated.delayReminder
        }
        else {
            $group | Add-Member -MemberType NoteProperty -Name "delayReminder" -Value $updated.delayReminder
        }
        if ($group.PSObject.Properties.Name -contains "displayArea") {
            $group.displayArea = $updated.displayArea
        }
        else {
            $group | Add-Member -MemberType NoteProperty -Name "displayArea" -Value $updated.displayArea
        }
        $group.items = $updated.items
        $Script:SelectedGroupName = $updated.id
        Save-Config $Script:Config
        Refresh-GroupButtons
    }

    $newButton.Add_Click({
        $newGroup = Show-GroupEditor -TopMost $form.TopMost
        if (-not $newGroup) { return }
        $Script:Config.groups += $newGroup
        Save-Config $Script:Config
        Refresh-GroupButtons
    })

    $editButton.Add_Click({
        $group = Get-SelectedGroup
        if (-not $group) {
            [System.Windows.Forms.MessageBox]::Show("先点一下要编辑的程序组按钮。", "快捷中枢") | Out-Null
            return
        }
        $updated = Show-GroupEditor -Group $group -TopMost $form.TopMost
        Apply-GroupEditorResult $group $updated
    })

    $deleteButton.Add_Click({
        $group = Get-SelectedGroup
        if (-not $group) {
            [System.Windows.Forms.MessageBox]::Show("先点一下要删除的程序组按钮。", "快捷中枢") | Out-Null
            return
        }
        $message = "确定删除 [" + $group.name + "] 吗？"
        $answer = [System.Windows.Forms.MessageBox]::Show($message, "快捷中枢", "YesNo")
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        $Script:Config.groups = @($Script:Config.groups | Where-Object { $_.id -ne $group.id })
        $Script:SelectedGroupName = $null
        Save-Config $Script:Config
        Refresh-GroupButtons
    })

    $topMostCheck.Add_CheckedChanged({
        $form.TopMost = $topMostCheck.Checked
    })

    $runNowCheck.Add_CheckedChanged({
        $delayBox.Enabled = -not $runNowCheck.Checked
    })

    $startupCheck.Add_CheckedChanged({
        try {
            Set-StartupEnabled $startupCheck.Checked
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show("设置开机启动失败：$($_.Exception.Message)", "快捷中枢") | Out-Null
            $startupCheck.Checked = Test-StartupEnabled
        }
    })

    $hotKeyWindow = New-Object QuickHub.HotKeyWindow($form)
    $hotKeyWindow.add_HotKeyPressed({
        if ($form.Visible) {
            Hide-MainFormToTray
            return
        }
        Show-MainFormFromTray
    })
    $hotKeyRegistered = $hotKeyWindow.Register(1, 0x0002 -bor 0x0001, [uint32][char]'Q')
    if (-not $hotKeyRegistered) {
        $hotkeyLabel.Text = "热键被占用"
    }
    $form.Add_FormClosed({
        try { $hotKeyWindow.Unregister(1) } catch {}
        try { $hotKeyWindow.Dispose() } catch {}
        try { $trayIcon.Visible = $false; $trayIcon.Dispose() } catch {}
        try { $pendingTimer.Stop(); $pendingTimer.Dispose() } catch {}
        try {
            if ($Script:SingleInstanceMutex) {
                $Script:SingleInstanceMutex.ReleaseMutex()
                $Script:SingleInstanceMutex.Dispose()
            }
        } catch {}
        try { $appContext.ExitThread() } catch {}
    })

    $form.Add_FormClosing({
        if ($minimizeToTrayCheck.Checked -and -not $Script:AllowRealExit) {
            $_.Cancel = $true
            Hide-MainFormToTray
        }
    })

    $form.Add_Resize({
        if ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
            $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
            Hide-MainFormToTray
        }
    })

    Refresh-GroupButtons
    [void]$form.Handle
    Hide-MainFormToTray
    [System.Windows.Forms.Application]::Run($appContext)
}

$Script:Config = Load-Config
Ensure-GroupIds $Script:Config
Save-Config $Script:Config

if (-not [string]::IsNullOrWhiteSpace($RunGroupId)) {
    Start-ProgramGroup (Get-GroupById $RunGroupId)
    exit
}

if (-not [string]::IsNullOrWhiteSpace($RunGroup)) {
    Start-ProgramGroup (Get-Group $RunGroup)
    exit
}

Show-MainWindow
