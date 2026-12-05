# Invoke-Tweaks.ps1 - apply, undo or report the WinUtil tweaks and app removals picked in groups.json.
# Design: docs/windows-native.md. Tweak data is vendored from WinUtil (see THIRD_PARTY.md).
#
#   .\Invoke-Tweaks.ps1 -Group explorer-ux                  # status (default action)
#   .\Invoke-Tweaks.ps1 -Group explorer-ux,privacy -Action Apply -DryRun
#   .\Invoke-Tweaks.ps1 -Tweak WPFToggleShowExt=on -Action Apply
#   .\Invoke-Tweaks.ps1 -Group privacy -Action Undo
#
# Unlike WinUtil, undo restores the value this machine had when the tweak was first applied (kept in
# the undo log), not the Windows default. Re-applying never overwrites that recorded original.
#
# Keep this file ASCII: Windows PowerShell 5.1 reads a BOM-less script as the ANSI codepage.
[CmdletBinding()]
param(
	[string[]]$Group,
	[string[]]$Tweak,
	[ValidateSet('Status', 'Apply', 'Undo')]
	[string]$Action = 'Status',
	[switch]$DryRun,
	# Skip the confirmation before removing apps.
	[switch]$Yes,
	# Restart Explorer at the end when a tweak needs it, instead of asking you to sign out.
	[switch]$RestartExplorer,
	[switch]$NoRestorePoint,
	# Narrow the groups' selection to these tweak/app keys (Show-WinTool.ps1 passes the ticked rows).
	[string[]]$Only,
	# With -Action Status, also write the status as JSON to this file (Show-WinTool.ps1 reads it).
	[string]$StatusJson,
	# Defaults to this script's folder. Not `= $PSScriptRoot`: 5.1 leaves it empty in param defaults.
	[string]$ConfigDir,
	[string]$StatePath = (Join-Path $HOME '.local\state\dot\windows-undo.json')
)

$ErrorActionPreference = 'Stop'
if (-not $ConfigDir) { $ConfigDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:Failures = 0
$script:NeedExplorer = $false
$script:StatusRows = New-Object System.Collections.ArrayList

function Write-Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Warn([string]$Message) { Write-Host "!!  $Message" -ForegroundColor Yellow }
function Write-Fail([string]$Message) { Write-Host "xx  $Message" -ForegroundColor Red; $script:Failures++ }

# Helpers that WinUtil's InvokeScript/UndoScript strings call.
function Invoke-WinUtilExplorerUpdate { param([string]$action) $script:NeedExplorer = $true }
function Write-WinUtilLog { param($Level, $Component, $Message) Write-Verbose "$Level $Component $Message" }

function Test-Elevated {
	$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
	return (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Read-JsonFile([string]$Path) {
	return Get-Content -Raw -Encoding UTF8 -Path $Path | ConvertFrom-Json
}

# ConvertFrom-Json gives PSCustomObjects; the undo log is easier to edit as nested hashtables.
function ConvertTo-Hashtable($Value) {
	if ($null -eq $Value) { return $null }
	if ($Value -is [System.Management.Automation.PSCustomObject]) {
		$table = @{}
		foreach ($p in $Value.PSObject.Properties) { $table[$p.Name] = ConvertTo-Hashtable $p.Value }
		return $table
	}
	if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) {
		# The comma stops PowerShell unrolling a one-element array on return.
		return , @($Value | ForEach-Object { ConvertTo-Hashtable $_ })
	}
	return $Value
}

function Read-UndoLog {
	if (Test-Path $StatePath) {
		$log = ConvertTo-Hashtable (Read-JsonFile $StatePath)
		if (-not $log.tweaks) { $log.tweaks = @{} }
		if (-not $log.appx) { $log.appx = @{} }
		return $log
	}
	return @{ tweaks = @{}; appx = @{} }
}

function Save-UndoLog($Log) {
	if ($DryRun) { return }
	New-Item -ItemType Directory -Force -Path (Split-Path $StatePath) | Out-Null
	$json = $Log | ConvertTo-Json -Depth 8
	[IO.File]::WriteAllText($StatePath, $json + "`n")
}

# --- registry ------------------------------------------------------------------

function Get-RegValue([string]$Path, [string]$Name) {
	$key = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
	if ($null -eq $key -or $key.GetValueNames() -notcontains $Name) { return @{ Existed = $false } }
	$kind = $key.GetValueKind($Name).ToString()
	$value = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
	if ($kind -eq 'Binary') { $value = [Convert]::ToBase64String([byte[]]$value) }
	return @{ Existed = $true; Kind = $kind; Value = $value }
}

# WinUtil stores every value as a string; DWORDs above 2^31 have to wrap to a signed int. Values read
# back from the registry (the undo log) are already signed, so negatives pass through.
function ConvertTo-RegData([string]$Kind, $Value) {
	switch ($Kind) {
		'DWord' {
			$n = [int64]"$Value"
			if ($n -lt 0) { return [int32]$n }
			return [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$n), 0)
		}
		'QWord' {
			$n = [decimal]"$Value"
			if ($n -lt 0) { return [int64]$n }
			return [BitConverter]::ToInt64([BitConverter]::GetBytes([uint64]$n), 0)
		}
		'Binary' { return [Convert]::FromBase64String("$Value") }
		'MultiString' { return [string[]]@($Value) }
		default { return "$Value" }
	}
}

function Set-RegValue([string]$Path, [string]$Name, [string]$Kind, $Value) {
	# New-Item -Force on an existing key would wipe its values, so only create a missing key.
	if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
	New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType $Kind -Value (ConvertTo-RegData $Kind $Value) -Force | Out-Null
}

function Remove-RegValue([string]$Path, [string]$Name) {
	if ((Get-RegValue $Path $Name).Existed) { Remove-ItemProperty -LiteralPath $Path -Name $Name }
}

function Test-RegTarget([string]$Path, [string]$Name, [string]$Kind, [string]$Target) {
	$now = Get-RegValue $Path $Name
	if ($Target -eq '<RemoveEntry>') { return -not $now.Existed }
	if (-not $now.Existed) { return $false }
	if ($Kind -in 'DWord', 'QWord') { return [int64]$now.Value -eq [int64](ConvertTo-RegData $Kind $Target) }
	return "$($now.Value)" -eq $Target
}

# --- services --------------------------------------------------------------------

function Get-ServiceStart([string]$Name) {
	$svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
	if ($null -eq $svc) { return $null }
	$start = $svc.StartType.ToString()
	if ($start -eq 'Automatic') {
		$delayed = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$($svc.Name)" -Name DelayedAutostart -ErrorAction SilentlyContinue
		if ($delayed -and $delayed.DelayedAutostart -eq 1) { $start = 'AutomaticDelayedStart' }
	}
	return $start
}

function Set-ServiceStart([string]$Name, [string]$StartType) {
	$map = @{ Automatic = 'auto'; AutomaticDelayedStart = 'delayed-auto'; Manual = 'demand'; Disabled = 'disabled' }
	if (-not $map.ContainsKey($StartType)) { throw "Unsupported start type '$StartType' for $Name" }
	& sc.exe config $Name start= $map[$StartType] | Out-Null
	if ($LASTEXITCODE -ne 0) { throw "sc.exe config $Name start= $($map[$StartType]) failed (exit $LASTEXITCODE)" }
}

# --- selection -------------------------------------------------------------------

$tweaks = Read-JsonFile (Join-Path $ConfigDir 'tweaks.json')
$appxCatalogue = Read-JsonFile (Join-Path $ConfigDir 'appx.json')
$groups = @((Read-JsonFile (Join-Path $ConfigDir 'groups.json')).groups)

$selected = New-Object System.Collections.ArrayList
$selectedAppx = New-Object System.Collections.ArrayList

function Add-Selection([string]$Spec, [string[]]$Skip, [bool]$Admin, [string]$GroupId = '') {
	$key, $state = $Spec -split '=', 2
	$def = $tweaks.$key
	if ($null -eq $def -or $key -like '_*') { throw "Unknown tweak '$key'. It must be vendored into tweaks.json first." }
	$toggle = $def.Type -eq 'Toggle'
	if ($toggle -and @('on', 'off') -notcontains $state) { throw "$key is a toggle: write it as $key=on or $key=off" }
	if (-not $toggle -and $state) { throw "$key is not a toggle: write it without '=$state'" }
	if (-not $state) { $state = 'apply' }
	[void]$selected.Add(@{ Key = $key; State = $state; Def = $def; Skip = @($Skip); Admin = $Admin; Group = $GroupId })
}

foreach ($id in @($Group | ForEach-Object { $_ -split ',' } | Where-Object { $_ })) {
	$g = $groups | Where-Object { $_.id -eq $id.Trim() }
	if (-not $g) { throw "Unknown group '$id'. Available: $(($groups | Where-Object { $_.tweaks -or $_.appx }).id -join ', ')" }
	if (-not $g.tweaks -and -not $g.appx) { throw "Group '$id' has no tweaks or apps; run it through bootstrap.ps1 instead." }
	foreach ($t in @($g.tweaks | Where-Object { $_ })) { Add-Selection $t @($g.skip) ($g.tier -eq 'admin') $g.id }
	foreach ($a in @($g.appx | Where-Object { $_ })) {
		$def = $appxCatalogue.$a
		if ($null -eq $def) { throw "Unknown app '$a'. It must be vendored into appx.json first." }
		[void]$selectedAppx.Add(@{ Key = $a; Def = $def; Group = $g.id })
	}
}
foreach ($t in @($Tweak | ForEach-Object { $_ -split ',' } | Where-Object { $_ })) { Add-Selection $t.Trim() @() $false }

# -Only keeps the group's tier and skip list, which -Tweak would lose.
$onlyKeys = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { ($_.Trim() -split '=')[0] } | Where-Object { $_ })
if ($onlyKeys.Count) {
	$selected = @($selected | Where-Object { $onlyKeys -contains $_.Key })
	$selectedAppx = @($selectedAppx | Where-Object { $onlyKeys -contains $_.Key })
}

if ($selected.Count -eq 0 -and $selectedAppx.Count -eq 0) {
	Write-Host "Nothing selected. Use -Group <$((($groups | Where-Object { $_.tweaks -or $_.appx }).id) -join '|')> or -Tweak <key[=on|off]>."
	return
}

$elevated = Test-Elevated
$log = Read-UndoLog

function Test-NeedsAdmin($Item) {
	if ($Item.Admin) { return $true }
	if (@($Item.Def.registry | Where-Object { $_.Path -like 'HKLM:*' }).Count) { return $true }
	return [bool]@($Item.Def.service | Where-Object { $_ }).Count
}

function Get-Plan($Item) {
	$forward = $Item.State -ne 'off'
	$reg = @($Item.Def.registry | Where-Object { $_ -and $Item.Skip -notcontains $_.Name } | ForEach-Object {
			@{ Path = $_.Path; Name = $_.Name; Kind = $_.Type; Target = $(if ($forward) { "$($_.Value)" } else { "$($_.OriginalValue)" }) }
		})
	$svc = @($Item.Def.service | Where-Object { $_ -and $Item.Skip -notcontains $_.Name } | ForEach-Object {
			@{ Name = $_.Name; Target = $(if ($forward) { $_.StartupType } else { $_.OriginalType }) }
		})
	$scriptName = if ($forward) { 'InvokeScript' } else { 'UndoScript' }
	return @{ Registry = $reg; Service = $svc; Script = @($Item.Def.$scriptName | Where-Object { $_ }); ScriptName = $scriptName }
}

function Get-TweakStatus($Item) {
	$plan = Get-Plan $Item
	$total = $plan.Registry.Count + $plan.Service.Count
	if ($total -eq 0) { return 'script only' }
	$ok = @($plan.Registry | Where-Object { Test-RegTarget $_.Path $_.Name $_.Kind $_.Target }).Count
	$ok += @($plan.Service | Where-Object { $now = Get-ServiceStart $_.Name; $null -eq $now -or $now -eq $_.Target }).Count
	if ($ok -eq $total) { return 'applied' }
	if ($ok -eq 0) { return 'not applied' }
	return "partial ($ok/$total)"
}

function Invoke-Scripts([string[]]$Scripts, [string]$Label) {
	foreach ($s in $Scripts) {
		if ($DryRun) { Write-Host "    would run $Label"; continue }
		& ([ScriptBlock]::Create($s))
	}
}

# --- actions -------------------------------------------------------------------------

function Invoke-Apply($Item) {
	$plan = Get-Plan $Item
	$record = $log.tweaks[$Item.Key]
	$fresh = $null -eq $record
	if ($fresh) { $record = @{ state = $Item.State; applied = (Get-Date).ToString('s'); registry = @(); service = @(); script = $null } }

	foreach ($r in $plan.Registry) {
		$before = Get-RegValue $r.Path $r.Name
		if ($fresh) { $record.registry += @{ Path = $r.Path; Name = $r.Name; Existed = $before.Existed; Kind = $before.Kind; Value = $before.Value } }
		if (Test-RegTarget $r.Path $r.Name $r.Kind $r.Target) { continue }
		$now = if ($before.Existed) { $before.Value } else { '(absent)' }
		Write-Host "    $($r.Path)\$($r.Name): $now -> $($r.Target)"
		if ($DryRun) { continue }
		if ($r.Target -eq '<RemoveEntry>') { Remove-RegValue $r.Path $r.Name } else { Set-RegValue $r.Path $r.Name $r.Kind $r.Target }
	}
	foreach ($s in $plan.Service) {
		$before = Get-ServiceStart $s.Name
		if ($null -eq $before) { Write-Host "    service $($s.Name) is not installed; skipped"; continue }
		if ($fresh) { $record.service += @{ Name = $s.Name; StartType = $before } }
		if ($before -eq $s.Target) { continue }
		Write-Host "    service $($s.Name): $before -> $($s.Target)"
		if (-not $DryRun) { Set-ServiceStart $s.Name $s.Target }
	}
	if ($plan.Script.Count) {
		Invoke-Scripts $plan.Script $plan.ScriptName
		if ($fresh) { $record.script = $plan.ScriptName }
	}
	if ($fresh) { $log.tweaks[$Item.Key] = $record }
}

function Invoke-Undo($Item) {
	$record = $log.tweaks[$Item.Key]
	if ($null -eq $record) { Write-Host '    not applied by this tool; nothing to undo'; return }
	foreach ($r in @($record.registry)) {
		$label = if ($r.Existed) { $r.Value } else { '(absent)' }
		Write-Host "    $($r.Path)\$($r.Name) -> $label"
		if ($DryRun) { continue }
		if ($r.Existed) { Set-RegValue $r.Path $r.Name $r.Kind $r.Value } else { Remove-RegValue $r.Path $r.Name }
	}
	foreach ($s in @($record.service)) {
		Write-Host "    service $($s.Name) -> $($s.StartType)"
		if (-not $DryRun) { Set-ServiceStart $s.Name $s.StartType }
	}
	if ($record.script) {
		$opposite = if ($record.script -eq 'InvokeScript') { 'UndoScript' } else { 'InvokeScript' }
		Invoke-Scripts @($Item.Def.$opposite | Where-Object { $_ }) $opposite
	}
	if (-not $DryRun) { $log.tweaks.Remove($Item.Key) }
}

function Get-AppxPackages([string]$PackageId) {
	# Unelevated, only the current user's copy is visible: enough for Status, never used to remove.
	if (-not $elevated) { return @{ Installed = @(Get-AppxPackage -Name $PackageId -ErrorAction SilentlyContinue); Provisioned = @() } }
	return @{
		Installed   = @(Get-AppxPackage -AllUsers -Name $PackageId -ErrorAction SilentlyContinue)
		Provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object DisplayName -eq $PackageId)
	}
}

function Invoke-AppxAction {
	if ($selectedAppx.Count -eq 0) { return }
	if (-not $elevated -and $Action -ne 'Status') { Write-Warn 'Skipping apps: removing or reinstalling them for all users needs an elevated PowerShell.'; return }
	if ($PSVersionTable.PSEdition -eq 'Core') { Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue }

	Write-Step "Apps ($Action$(if (-not $elevated) { ', current user only' }))"
	$present = New-Object System.Collections.ArrayList
	foreach ($a in $selectedAppx) {
		$id = $a.Def.PackageId
		$pkgs = Get-AppxPackages $id
		$isThere = ($pkgs.Installed.Count + $pkgs.Provisioned.Count) -gt 0
		switch ($Action) {
			'Status' {
				$state = if ($isThere) { 'installed' } elseif ($log.appx[$a.Key]) { 'removed (by this tool)' } else { 'not installed' }
				Write-Host ("    {0,-32} {1}" -f $a.Def.Content, $state)
				[void]$script:StatusRows.Add([ordered]@{
						Kind = 'appx'; Key = $a.Key; Group = $a.Group; Name = $a.Def.Content; Description = $a.Def.Description
						Status = $state; Admin = $true; UndoSaved = [bool]$log.appx[$a.Key]; PackageId = $a.Def.PackageId
					})
			}
			'Apply' { if ($isThere) { [void]$present.Add(@{ Item = $a; Pkgs = $pkgs }) } }
			'Undo' {
				if (-not $log.appx[$a.Key]) { continue }
				if ($isThere) { $log.appx.Remove($a.Key); continue }
				if (-not $a.Def.StoreId) { Write-Warn "$($a.Def.Content) has no Store ID; reinstall it by hand."; continue }
				Write-Host "    reinstalling $($a.Def.Content) from the Store ($($a.Def.StoreId))"
				if ($DryRun) { continue }
				& winget install --id $a.Def.StoreId --source msstore --silent --accept-package-agreements --accept-source-agreements
				if ($LASTEXITCODE -eq 0) { $log.appx.Remove($a.Key) } else { Write-Fail "winget could not reinstall $($a.Def.Content) (exit $LASTEXITCODE)" }
			}
		}
	}
	if ($Action -ne 'Apply') { return }
	if ($present.Count -eq 0) { Write-Host '    none of the listed apps are installed'; return }

	Write-Host '    These apps will be removed for every user, including the copies Windows installs for new users:'
	$present | ForEach-Object { Write-Host "      - $($_.Item.Def.Content) ($($_.Item.Def.PackageId))" }
	if ($DryRun) { return }
	if (-not $Yes) {
		$answer = Read-Host '    Remove them? [y/N]'
		if ($answer -notmatch '^[Yy]') { Write-Host '    Apps left alone.'; return }
	}
	foreach ($p in $present) {
		try {
			$p.Pkgs.Installed | ForEach-Object { Remove-AppxPackage -Package $_.PackageFullName -AllUsers }
			$p.Pkgs.Provisioned | ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName | Out-Null }
			$log.appx[$p.Item.Key] = @{ PackageId = $p.Item.Def.PackageId; StoreId = $p.Item.Def.StoreId; removed = (Get-Date).ToString('s') }
			Write-Host "    removed $($p.Item.Def.Content)"
		}
		catch {
			Write-Fail "could not remove $($p.Item.Def.Content): $($_.Exception.Message)"
		}
	}
}

# --- run ---------------------------------------------------------------------------------

$adminItems = @($selected | Where-Object { Test-NeedsAdmin $_ })
if ($Action -eq 'Apply' -and -not $DryRun -and -not $NoRestorePoint -and $elevated -and ($adminItems.Count -or $selectedAppx.Count)) {
	Write-Step 'Creating a restore point'
	try { Checkpoint-Computer -Description 'dotfiles: before Windows tweaks' -RestorePointType MODIFY_SETTINGS -WarningAction Stop }
	catch { Write-Warn "No restore point was created: $($_.Exception.Message)" }
}

if ($selected.Count) {
	Write-Step "Tweaks ($Action$(if ($DryRun) { ', dry run' }))"
	foreach ($item in $selected) {
		$label = "$($item.Def.Content)$(if ($item.State -ne 'apply') { " [$($item.State)]" })"
		if ($Action -eq 'Status') {
			$logged = if ($log.tweaks[$item.Key]) { 'undo saved' } else { '' }
			$status = Get-TweakStatus $item
			Write-Host ("    {0,-58} {1,-14} {2}" -f $label, $status, $logged)
			[void]$script:StatusRows.Add([ordered]@{
					Kind = 'tweak'; Key = $item.Key; Group = $item.Group; Name = $label; Description = $item.Def.Description
					Status = $status; Admin = (Test-NeedsAdmin $item); UndoSaved = [bool]$log.tweaks[$item.Key]; State = $item.State
				})
			continue
		}
		if ((Test-NeedsAdmin $item) -and -not $elevated) { Write-Warn "Skipping '$label': it needs an elevated PowerShell."; continue }
		Write-Host "  $label"
		try {
			if ($Action -eq 'Apply') { Invoke-Apply $item } else { Invoke-Undo $item }
			Save-UndoLog $log
		}
		catch {
			Write-Fail "$label failed: $($_.Exception.Message)"
		}
	}
}

Invoke-AppxAction
if ($Action -ne 'Status') { Save-UndoLog $log }
if ($StatusJson -and $Action -eq 'Status') {
	$body = @{ elevated = $elevated; rows = @($script:StatusRows) } | ConvertTo-Json -Depth 4
	[IO.File]::WriteAllText($StatusJson, $body + "`n")
}

if ($script:NeedExplorer -and -not $DryRun) {
	if ($RestartExplorer) {
		Write-Step 'Restarting Explorer'
		Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
	}
	else {
		Write-Warn 'Some changes show up after Explorer restarts: sign out, or re-run with -RestartExplorer.'
	}
}

if ($script:Failures) { Write-Warn "$($script:Failures) step(s) failed."; exit 1 }
