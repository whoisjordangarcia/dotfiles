# Show-WinTool.ps1 - a WinUtil-style window over winget and Invoke-Tweaks.ps1.
# Design: docs/windows-native.md ("WinTool window").
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File configs\windows\Show-WinTool.ps1
#
# Install tab: WinUtil's app catalogue (applications.json) plus apps.extra.json; ticks are saved to
#   apps.picked.json so a fresh box can install the same set.
# Tweaks / Debloat tabs: the groups in groups.json, applied and undone by Invoke-Tweaks.ps1.
# The window itself never needs admin: a job that touches admin-tier items asks UAC for that job only.
#
# Keep this file ASCII: Windows PowerShell 5.1 reads a BOM-less script as the ANSI codepage.
param(
	# Defaults to this script's folder. Not `= $PSScriptRoot`: 5.1 leaves it empty in param defaults.
	[string]$ConfigDir
)

$ErrorActionPreference = 'Stop'
if (-not $ConfigDir) { $ConfigDir = Split-Path -Parent $MyInvocation.MyCommand.Path }

if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
	Start-Process powershell.exe -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$($MyInvocation.MyCommand.Path)`"")
	return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

if (-not ('WinToolRow' -as [type])) {
	Add-Type -TypeDefinition @'
using System.ComponentModel;
public class WinToolRow : INotifyPropertyChanged {
	public event PropertyChangedEventHandler PropertyChanged;
	void Notify(string name) { var h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(name)); }
	bool selected; string status = ""; string tag = "";
	public string Kind { get; set; }
	public string Key { get; set; }
	public string Name { get; set; }
	public string Category { get; set; }
	public string Description { get; set; }
	public string Id { get; set; }
	public string Group { get; set; }
	public bool Admin { get; set; }
	public string Tag { get { return tag; } set { tag = value ?? ""; Notify("Tag"); } }
	public bool Selected { get { return selected; } set { selected = value; Notify("Selected"); } }
	public string Status { get { return status; } set { status = value ?? ""; Notify("Status"); Notify("StatusColor"); } }
	public string StatusColor { get {
		string s = status;
		if (s.StartsWith("partial") || s == "queued" || s == "running") return "#f9e2af";
		if (s.StartsWith("failed")) return "#f38ba8";
		if (Kind == "appx") return s == "installed" ? "#f9e2af" : "#a6e3a1";
		if (s == "applied" || s == "installed" || s == "script only") return "#a6e3a1";
		return "#7f849c";
	} }
}
'@
}

# --- data ---------------------------------------------------------------------------

function Read-JsonFile([string]$Path) { return Get-Content -Raw -Encoding UTF8 -Path $Path | ConvertFrom-Json }

$runner = Join-Path $ConfigDir 'Invoke-Tweaks.ps1'
$pickedPath = Join-Path $ConfigDir 'apps.picked.json'
$stateDir = Join-Path $HOME '.local\state\dot\wintool'
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null

$groups = @((Read-JsonFile (Join-Path $ConfigDir 'groups.json')).groups | Where-Object { $_.tweaks -or $_.appx })
$tweakGroupIds = @($groups | ForEach-Object { $_.id })
$groupNames = @{}
foreach ($g in $groups) { $groupNames[$g.id] = $g.name }
$catalogueSha = (Read-JsonFile (Join-Path $ConfigDir 'applications.json'))._source.commit

$picked = @()
if (Test-Path $pickedPath) { $picked = @((Read-JsonFile $pickedPath).apps) }

$allApps = New-Object System.Collections.ArrayList
foreach ($file in 'applications.json', 'apps.extra.json') {
	$path = Join-Path $ConfigDir $file
	if (-not (Test-Path $path)) { continue }
	$data = Read-JsonFile $path
	foreach ($p in $data.PSObject.Properties) {
		if ($p.Name -like '_*') { continue }
		$v = $p.Value
		if (-not $v.winget -or $v.winget -eq 'na') { continue }
		$row = New-Object WinToolRow
		$row.Kind = 'app'; $row.Key = $p.Name; $row.Name = $v.content; $row.Category = $v.category
		$row.Description = $v.description; $row.Id = $v.winget; $row.Tag = $v.winget
		$row.Selected = $picked -contains $p.Name
		[void]$allApps.Add($row)
	}
}
$appRows = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$allApps | Sort-Object Category, Name | ForEach-Object { $appRows.Add($_) }

$tweakRows = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$appxRows = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'

# --- window -------------------------------------------------------------------------

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinTool - dotfiles" Width="1180" Height="820" MinWidth="820" MinHeight="560"
        Background="#1e1e2e" FontFamily="Segoe UI" FontSize="13" WindowStartupLocation="CenterScreen">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#1e1e2e"/>
      <Setter Property="Background" Value="#89b4fa"/>
      <Setter Property="Padding" Value="14,6"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.35"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Quiet" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#45475a"/>
      <Setter Property="Foreground" Value="#cdd6f4"/>
    </Style>
    <Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#f38ba8"/>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#cdd6f4"/>
      <Setter Property="VerticalContentAlignment" Value="Top"/>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="b" Background="#181825" Padding="18,8" Margin="0,0,4,0" CornerRadius="6,6,0,0">
              <ContentPresenter ContentSource="Header" TextElement.Foreground="#cdd6f4" TextElement.FontWeight="SemiBold"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="#313244"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <DataTemplate x:Key="GroupHeader">
      <TextBlock Text="{Binding Name}" FontSize="15" FontWeight="Bold" Foreground="#89b4fa" Margin="2,14,0,6"/>
    </DataTemplate>
    <DataTemplate x:Key="AppTemplate">
      <CheckBox IsChecked="{Binding Selected, Mode=TwoWay}" Margin="2,3,12,3" ToolTip="{Binding Description}">
        <StackPanel Margin="4,0,0,0">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="{Binding Name}" FontWeight="SemiBold" Foreground="#cdd6f4"/>
            <TextBlock Text="{Binding Status}" Foreground="{Binding StatusColor}" Margin="8,0,0,0" FontSize="11" VerticalAlignment="Center"/>
          </StackPanel>
          <TextBlock Text="{Binding Tag}" Foreground="#6c7086" FontSize="11"/>
        </StackPanel>
      </CheckBox>
    </DataTemplate>
    <DataTemplate x:Key="TweakTemplate">
      <CheckBox IsChecked="{Binding Selected, Mode=TwoWay}" Margin="2,4,12,4">
        <StackPanel Margin="4,0,0,0">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="{Binding Name}" FontWeight="SemiBold" Foreground="#cdd6f4"/>
            <TextBlock Text="{Binding Status}" Foreground="{Binding StatusColor}" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center"/>
            <TextBlock Text="{Binding Tag}" Foreground="#cba6f7" Margin="10,0,0,0" FontSize="11" VerticalAlignment="Center"/>
          </StackPanel>
          <TextBlock Text="{Binding Description}" Foreground="#a6adc8" FontSize="12" TextWrapping="Wrap" MaxWidth="900" HorizontalAlignment="Left"/>
        </StackPanel>
      </CheckBox>
    </DataTemplate>
  </Window.Resources>

  <Grid Margin="16">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="170"/>
    </Grid.RowDefinitions>

    <DockPanel Grid.Row="0" Margin="0,0,0,12">
      <TextBlock x:Name="ElevationText" DockPanel.Dock="Right" Foreground="#a6adc8" VerticalAlignment="Center"/>
      <StackPanel Orientation="Horizontal">
        <TextBlock Text="WinTool" FontSize="22" FontWeight="Bold" Foreground="#cba6f7"/>
        <TextBlock x:Name="SubTitle" Foreground="#7f849c" VerticalAlignment="Bottom" Margin="12,0,0,4"/>
      </StackPanel>
    </DockPanel>

    <TabControl Grid.Row="1" Background="#313244" BorderThickness="0" Padding="12">
      <TabItem Header="Install">
        <Grid>
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>
          <DockPanel Grid.Row="0" Margin="0,0,0,8">
            <TextBlock x:Name="AppCount" DockPanel.Dock="Right" Foreground="#a6adc8" VerticalAlignment="Center"/>
            <TextBlock Text="Search" Foreground="#a6adc8" VerticalAlignment="Center" Margin="0,0,8,0"/>
            <TextBox x:Name="AppSearch" Width="280" Background="#1e1e2e" Foreground="#cdd6f4" BorderBrush="#45475a" Padding="6,4" CaretBrush="#cdd6f4"/>
            <CheckBox x:Name="OnlyPicked" Content="Ticked only" Margin="16,0,0,0" VerticalAlignment="Center"/>
            <CheckBox x:Name="OnlyInstalled" Content="Installed only" Margin="12,0,0,0" VerticalAlignment="Center"/>
            <TextBlock/>
          </DockPanel>
          <Border Grid.Row="1" Background="#1e1e2e" CornerRadius="6">
            <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="10,0">
              <ItemsControl x:Name="AppList" ItemTemplate="{StaticResource AppTemplate}">
                <ItemsControl.ItemsPanel>
                  <ItemsPanelTemplate><WrapPanel ItemWidth="270"/></ItemsPanelTemplate>
                </ItemsControl.ItemsPanel>
                <ItemsControl.GroupStyle>
                  <GroupStyle HeaderTemplate="{StaticResource GroupHeader}"/>
                </ItemsControl.GroupStyle>
              </ItemsControl>
            </ScrollViewer>
          </Border>
          <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,10,0,0">
            <Button x:Name="InstallBtn" Content="Install ticked"/>
            <Button x:Name="UpgradeBtn" Content="Upgrade ticked" Style="{StaticResource Quiet}"/>
            <Button x:Name="UninstallBtn" Content="Uninstall ticked" Style="{StaticResource Danger}"/>
            <Button x:Name="SavePicksBtn" Content="Save ticks to dotfiles" Style="{StaticResource Quiet}"/>
            <Button x:Name="ClearPicksBtn" Content="Clear ticks" Style="{StaticResource Quiet}"/>
            <Button x:Name="RescanBtn" Content="Rescan installed" Style="{StaticResource Quiet}"/>
          </StackPanel>
        </Grid>
      </TabItem>

      <TabItem Header="Tweaks">
        <Grid>
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>
          <TextBlock Grid.Row="0" TextWrapping="Wrap" Foreground="#a6adc8" Margin="0,0,0,8"
                     Text="Undo puts back the value this PC had before the tweak was first applied. Items tagged 'admin' ask for UAC when you run them."/>
          <Border Grid.Row="1" Background="#1e1e2e" CornerRadius="6">
            <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="10,0">
              <ItemsControl x:Name="TweakList" ItemTemplate="{StaticResource TweakTemplate}">
                <ItemsControl.GroupStyle>
                  <GroupStyle HeaderTemplate="{StaticResource GroupHeader}"/>
                </ItemsControl.GroupStyle>
              </ItemsControl>
            </ScrollViewer>
          </Border>
          <DockPanel Grid.Row="2" Margin="0,10,0,0">
            <CheckBox x:Name="RestartExplorer" DockPanel.Dock="Right" Content="Restart Explorer if needed" VerticalAlignment="Center"/>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="ApplyBtn" Content="Apply ticked"/>
              <Button x:Name="UndoBtn" Content="Undo ticked" Style="{StaticResource Quiet}"/>
              <Button x:Name="TickPendingBtn" Content="Tick not-applied" Style="{StaticResource Quiet}"/>
              <Button x:Name="RefreshBtn" Content="Refresh status" Style="{StaticResource Quiet}"/>
            </StackPanel>
          </DockPanel>
        </Grid>
      </TabItem>

      <TabItem Header="Debloat">
        <Grid>
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>
          <TextBlock Grid.Row="0" TextWrapping="Wrap" Foreground="#a6adc8" Margin="0,0,0,8"
                     Text="Removes preinstalled Store apps for every user, including the copies Windows gives new users. Status here shows your account only. Reinstall brings an app back from the Store."/>
          <Border Grid.Row="1" Background="#1e1e2e" CornerRadius="6">
            <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="10,0">
              <ItemsControl x:Name="AppxList" ItemTemplate="{StaticResource TweakTemplate}"/>
            </ScrollViewer>
          </Border>
          <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,10,0,0">
            <Button x:Name="RemoveAppxBtn" Content="Remove ticked" Style="{StaticResource Danger}"/>
            <Button x:Name="ReinstallAppxBtn" Content="Reinstall ticked" Style="{StaticResource Quiet}"/>
            <Button x:Name="RefreshAppxBtn" Content="Refresh status" Style="{StaticResource Quiet}"/>
          </StackPanel>
        </Grid>
      </TabItem>
    </TabControl>

    <DockPanel Grid.Row="2" Margin="0,12,0,6">
      <ProgressBar x:Name="Busy" DockPanel.Dock="Right" Width="160" Height="6" Visibility="Hidden"
                   Background="#313244" Foreground="#89b4fa" BorderThickness="0"/>
      <TextBlock x:Name="StatusText" Foreground="#a6adc8" Text="Ready."/>
    </DockPanel>
    <TextBox x:Name="Log" Grid.Row="3" IsReadOnly="True" Background="#11111b" Foreground="#bac2de" BorderThickness="0"
             FontFamily="Cascadia Mono, Consolas" FontSize="12" Padding="8" TextWrapping="NoWrap"
             VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
  </Grid>
</Window>
'@

$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($node in $xaml.SelectNodes('//*[@*[local-name()="Name"]]')) {
	$name = $node.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
	if ($name -and $name -ne 'b') { $ui[$name] = $window.FindName($name) }
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin = (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$ui.ElevationText.Text = if ($isAdmin) { 'Running as admin' } else { 'Not elevated: admin jobs ask for UAC' }
$ui.SubTitle.Text = "WinUtil catalogue @ $($catalogueSha.Substring(0, 7))  -  $($appRows.Count) apps"

# Grouping and filtering.
$appView = [Windows.Data.CollectionViewSource]::GetDefaultView($appRows)
$appView.GroupDescriptions.Add((New-Object Windows.Data.PropertyGroupDescription 'Category'))
$appView.Filter = [Predicate[object]] {
	param($r)
	$q = $ui.AppSearch.Text.Trim()
	if ($q -and ("$($r.Name) $($r.Id) $($r.Category) $($r.Description)" -notlike "*$q*")) { return $false }
	if ($ui.OnlyPicked.IsChecked -and -not $r.Selected) { return $false }
	if ($ui.OnlyInstalled.IsChecked -and $r.Status -ne 'installed') { return $false }
	return $true
}
$ui.AppList.ItemsSource = $appView

$tweakView = [Windows.Data.CollectionViewSource]::GetDefaultView($tweakRows)
$tweakView.GroupDescriptions.Add((New-Object Windows.Data.PropertyGroupDescription 'Category'))
$ui.TweakList.ItemsSource = $tweakView
$ui.AppxList.ItemsSource = $appxRows

function Update-AppCount {
	$ticked = @($appRows | Where-Object Selected).Count
	$installed = @($appRows | Where-Object { $_.Status -eq 'installed' }).Count
	$ui.AppCount.Text = "$ticked ticked  -  $installed of $($appRows.Count) installed"
}

# --- jobs ---------------------------------------------------------------------------
# Each job is a generated .ps1 run in a hidden powershell.exe (elevated through UAC when needed).
# Its output goes line by line to a log file that a timer tails into the log pane.

$script:Jobs = New-Object System.Collections.ArrayList
$script:JobNo = 0

function Q([string]$s) { return "'" + ($s -replace "'", "''") + "'" }

function Write-Log([string]$Text) {
	$ui.Log.AppendText($Text + "`r`n")
	$ui.Log.ScrollToEnd()
}

function Set-Busy {
	$visible = @($script:Jobs | Where-Object { -not $_.Quiet })
	$busy = $visible.Count -gt 0
	foreach ($b in 'InstallBtn', 'UpgradeBtn', 'UninstallBtn', 'ApplyBtn', 'UndoBtn', 'RemoveAppxBtn', 'ReinstallAppxBtn') { $ui[$b].IsEnabled = -not $busy }
	$ui.Busy.Visibility = if ($script:Jobs.Count) { 'Visible' } else { 'Hidden' }
	$ui.Busy.IsIndeterminate = $script:Jobs.Count -gt 0
	if ($busy) { $ui.StatusText.Text = "Running: $($visible[0].Title)" }
	elseif ($script:Jobs.Count) { $ui.StatusText.Text = "Checking: $(($script:Jobs | ForEach-Object { $_.Title }) -join ', ')" }
	else { $ui.StatusText.Text = 'Ready.' }
}

# OnDone gets ($ok, $job); pass what it needs through -Data. Not GetNewClosure(): a closure cannot
# see this script's functions or variables.
function Start-WinToolJob {
	param([string]$Title, [string]$Body, [bool]$Elevate = $false, [bool]$Quiet = $false, [scriptblock]$OnDone, $Data)
	$script:JobNo++
	$base = Join-Path $stateDir ("job-{0}-{1}" -f $PID, $script:JobNo)
	$logPath = "$base.log"; $scriptPath = "$base.ps1"
	Remove-Item -LiteralPath $logPath -ErrorAction SilentlyContinue
	# Drop winget's spinner, progress-bar (runs of non-ASCII block characters) and byte-count lines.
	$wrapper = @"
`$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
`$log = $(Q $logPath)
`$junk = '^\s*$|^\s*[-\\|/]\s*$|[^\x00-\x7F]{3,}|^\s*[\d.]+\s*[KMG]?B\s*/\s*[\d.]+\s*[KMG]?B\s*$|^\s*\d+%\s*$'
& {
	try {
$Body
	}
	catch { Write-Host "xx  `$(`$_.Exception.Message)" }
} *>&1 | ForEach-Object { `$line = "`$_"; if (`$line -notmatch `$junk) { [IO.File]::AppendAllText(`$log, `$line + "``r``n") } }
"@
	[IO.File]::WriteAllText($scriptPath, $wrapper, (New-Object Text.UTF8Encoding $true))

	$psi = New-Object Diagnostics.ProcessStartInfo 'powershell.exe'
	$psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`""
	if ($Elevate -and -not $isAdmin) {
		$psi.UseShellExecute = $true; $psi.Verb = 'runas'; $psi.WindowStyle = 'Hidden'
	}
	else {
		$psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
	}
	$job = @{ Title = $Title; Proc = $null; Log = $logPath; Pos = 0L; Quiet = $Quiet; OnDone = $OnDone; Script = $scriptPath; Data = $Data }
	if (-not $Quiet) { Write-Log "==> $Title$(if ($Elevate -and -not $isAdmin) { ' (asking for admin)' })" }
	try { $job.Proc = [Diagnostics.Process]::Start($psi) }
	catch {
		Write-Log "xx  $Title did not start: $($_.Exception.Message)"
		if ($OnDone) { & $OnDone $false $job }
		return
	}
	[void]$script:Jobs.Add($job)
	Set-Busy
}

function Read-JobLog($Job) {
	if (-not (Test-Path -LiteralPath $Job.Log)) { return }
	$fs = $null
	try {
		$fs = New-Object IO.FileStream($Job.Log, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
		if ($fs.Length -le $Job.Pos) { return }
		[void]$fs.Seek($Job.Pos, [IO.SeekOrigin]::Begin)
		$buf = New-Object byte[] ([int]($fs.Length - $Job.Pos))
		$n = $fs.Read($buf, 0, $buf.Length)
		$Job.Pos += $n
		if (-not $Job.Quiet) {
			$ui.Log.AppendText([Text.Encoding]::UTF8.GetString($buf, 0, $n))
			$ui.Log.ScrollToEnd()
		}
	}
	catch { }
	finally { if ($fs) { $fs.Dispose() } }
}

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(300)
$timer.Add_Tick({
		foreach ($job in @($script:Jobs)) {
			Read-JobLog $job
			if (-not $job.Proc.HasExited) { continue }
			Read-JobLog $job
			$script:Jobs.Remove($job)
			$ok = $true
			try { $ok = $job.Proc.ExitCode -eq 0 } catch { }
			Remove-Item -LiteralPath $job.Script -ErrorAction SilentlyContinue
			Remove-Item -LiteralPath $job.Log -ErrorAction SilentlyContinue
			if (-not $job.Quiet) { Write-Log "    done: $($job.Title)`r`n" }
			if ($job.OnDone) {
				try { & $job.OnDone $ok $job } catch { Write-Log "xx  $($_.Exception.Message)" }
			}
			Set-Busy
		}
	})
$timer.Start()

# --- status -------------------------------------------------------------------------

function Update-TweakStatus {
	$out = Join-Path $stateDir "status-$PID.json"
	$body = "& $(Q $runner) -Group $(Q ($tweakGroupIds -join ',')) -Action Status -StatusJson $(Q $out)"
	Start-WinToolJob -Title 'tweak status' -Body $body -Quiet $true -Data $out -OnDone {
		param($ok, $job)
		$out = $job.Data
		if (-not (Test-Path $out)) { Write-Log 'xx  Could not read tweak status.'; return }
		$data = Read-JsonFile $out
		Remove-Item -LiteralPath $out -ErrorAction SilentlyContinue
		foreach ($r in @($data.rows)) {
			# Assign inside the branches: `$x = if ...` would unroll an empty collection to $null.
			if ($r.Kind -eq 'appx') { $list = $appxRows } else { $list = $tweakRows }
			$row = $list | Where-Object { $_.Key -eq $r.Key } | Select-Object -First 1
			if (-not $row) {
				$row = New-Object WinToolRow
				$row.Kind = $r.Kind; $row.Key = $r.Key; $row.Group = $r.Group
				$row.Category = $groupNames[$r.Group]; $row.Name = $r.Name; $row.Description = $r.Description
				$row.Admin = [bool]$r.Admin; $row.Id = $r.PackageId
				$list.Add($row)
			}
			$tags = @()
			if ($r.Admin -and $r.Kind -eq 'tweak') { $tags += 'admin' }
			if ($r.UndoSaved) { $tags += 'undo saved' }
			if ($r.Kind -eq 'appx') { $tags += $r.PackageId }
			$row.Tag = $tags -join '  -  '
			$row.Status = $r.Status
		}
	}
}

function Update-InstalledApps {
	$out = Join-Path $stateDir "winget-export-$PID.json"
	$body = "Remove-Item -LiteralPath $(Q $out) -ErrorAction SilentlyContinue`r`nwinget export -o $(Q $out) --accept-source-agreements --disable-interactivity | Out-Null"
	$ui.AppCount.Text = 'Scanning installed apps...'
	Start-WinToolJob -Title 'installed apps' -Body $body -Quiet $true -Data $out -OnDone {
		param($ok, $job)
		$out = $job.Data
		$ids = @{}
		if (Test-Path $out) {
			$data = Read-JsonFile $out
			foreach ($s in @($data.Sources)) { foreach ($p in @($s.Packages)) { $ids[$p.PackageIdentifier.ToLowerInvariant()] = $true } }
			Remove-Item -LiteralPath $out -ErrorAction SilentlyContinue
		}
		else { Write-Log 'xx  winget export produced nothing; installed status is unknown.' }
		foreach ($r in $appRows) { $r.Status = if ($ids[$r.Id.ToLowerInvariant()]) { 'installed' } else { '' } }
		$appView.Refresh()
		Update-AppCount
	}
}

# --- actions ------------------------------------------------------------------------

function Get-Ticked($Rows) { return @($Rows | Where-Object { $_.Selected }) }

function Invoke-Winget([string]$Verb) {
	$rows = Get-Ticked $appRows
	if (-not $rows.Count) { Write-Log 'Tick some apps first.'; return }
	if ($Verb -eq 'uninstall') {
		$names = ($rows | ForEach-Object { $_.Name }) -join "`n"
		$answer = [Windows.MessageBox]::Show("Uninstall these?`n`n$names", 'WinTool', 'YesNo', 'Warning')
		if ("$answer" -ne 'Yes') { return }
	}
	$flags = '-e --silent --accept-source-agreements --disable-interactivity'
	if ($Verb -ne 'uninstall') { $flags += ' --accept-package-agreements' }
	$lines = foreach ($r in $rows) {
		$label = ("--- {0}: {1} ({2})" -f $Verb, $r.Name, $r.Id)
		"Write-Host $(Q $label)"
		"winget $Verb --id $(Q $r.Id) $flags"
		"if (`$LASTEXITCODE -eq 0) { Write-Host 'ok' } else { Write-Host ('xx  winget exit 0x{0:X8}' -f `$LASTEXITCODE) }"
	}
	foreach ($r in $rows) { $r.Status = 'queued' }
	Start-WinToolJob -Title "$Verb $($rows.Count) app(s)" -Body ($lines -join "`r`n") -OnDone { param($ok, $job) Update-InstalledApps }
}

function Invoke-Runner([string]$Action, $Rows, [string]$Label) {
	if (-not $Rows.Count) { Write-Log 'Tick something first.'; return }
	$keys = ($Rows | ForEach-Object { $_.Key }) -join ','
	$admin = [bool]@($Rows | Where-Object { $_.Admin }).Count
	$extra = ''
	if ($Action -eq 'Apply') { $extra += ' -Yes' }
	if ($ui.RestartExplorer.IsChecked) { $extra += ' -RestartExplorer' }
	$body = "& $(Q $runner) -Group $(Q ($tweakGroupIds -join ',')) -Only $(Q $keys) -Action $Action$extra"
	foreach ($r in $Rows) { $r.Status = 'running' }
	Start-WinToolJob -Title "$Label ($($Rows.Count))" -Body $body -Elevate $admin -OnDone { param($ok, $job) Update-TweakStatus }
}

$ui.InstallBtn.Add_Click({ Invoke-Winget 'install' })
$ui.UpgradeBtn.Add_Click({ Invoke-Winget 'upgrade' })
$ui.UninstallBtn.Add_Click({ Invoke-Winget 'uninstall' })
$ui.RescanBtn.Add_Click({ Update-InstalledApps })
$ui.ClearPicksBtn.Add_Click({ foreach ($r in $appRows) { $r.Selected = $false }; $appView.Refresh(); Update-AppCount })
$ui.SavePicksBtn.Add_Click({
		$keys = @(Get-Ticked $appRows | ForEach-Object { $_.Key } | Sort-Object)
		$json = [ordered]@{ _comment = 'Apps ticked in Show-WinTool.ps1 (keys from applications.json / apps.extra.json).'; apps = $keys } | ConvertTo-Json
		[IO.File]::WriteAllText($pickedPath, $json + "`n")
		Write-Log "Saved $($keys.Count) ticked app(s) to $pickedPath"
	})
$ui.AppSearch.Add_TextChanged({ $appView.Refresh() })
$ui.OnlyPicked.Add_Click({ $appView.Refresh() })
$ui.OnlyInstalled.Add_Click({ $appView.Refresh() })
$ui.AppList.AddHandler([Windows.Controls.Primitives.ToggleButton]::CheckedEvent, [Windows.RoutedEventHandler] { Update-AppCount })
$ui.AppList.AddHandler([Windows.Controls.Primitives.ToggleButton]::UncheckedEvent, [Windows.RoutedEventHandler] { Update-AppCount })

$ui.ApplyBtn.Add_Click({ Invoke-Runner 'Apply' (Get-Ticked $tweakRows) 'apply tweaks' })
$ui.UndoBtn.Add_Click({ Invoke-Runner 'Undo' (Get-Ticked $tweakRows) 'undo tweaks' })
$ui.RefreshBtn.Add_Click({ Update-TweakStatus })
$ui.TickPendingBtn.Add_Click({ foreach ($r in $tweakRows) { $r.Selected = $r.Status -ne 'applied' } })

$ui.RemoveAppxBtn.Add_Click({
		$rows = Get-Ticked $appxRows
		if (-not $rows.Count) { Write-Log 'Tick some apps first.'; return }
		$names = ($rows | ForEach-Object { $_.Name }) -join "`n"
		$answer = [Windows.MessageBox]::Show("Remove these for every user?`n`n$names", 'WinTool', 'YesNo', 'Warning')
		if ("$answer" -eq 'Yes') { Invoke-Runner 'Apply' $rows 'remove apps' }
	})
$ui.ReinstallAppxBtn.Add_Click({ Invoke-Runner 'Undo' (Get-Ticked $appxRows) 'reinstall apps' })
$ui.RefreshAppxBtn.Add_Click({ Update-TweakStatus })

$window.Add_Closed({ $timer.Stop() })

Update-AppCount
Write-Log "WinTool ready. Config: $ConfigDir"
Update-TweakStatus
Update-InstalledApps
[void]$window.ShowDialog()
