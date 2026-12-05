# Runs configs/windows/Invoke-Tweaks.ps1 for real against a fixture catalogue that only writes to a
# scratch HKCU key, then checks apply -> status -> undo restores what the machine had before.
# Called by script/windows_test.sh. Keep this file ASCII.
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot)
$runner = Join-Path $repo 'configs\windows\Invoke-Tweaks.ps1'
$key = 'HKCU:\Software\DotfilesTweaksTest'
$dir = Join-Path ([IO.Path]::GetTempPath()) ("dot-tweaks-" + [guid]::NewGuid().ToString('N'))
$state = Join-Path $dir 'undo.json'
$passed = 0

function Pass([string]$m) { Write-Host "ok $m"; $script:passed++ }
function Die([string]$m) { throw "FAIL: $m" }
# RegistryKey.GetValue, like the runner: Get-ItemProperty shows a DWORD as unsigned.
function Get-V([string]$name) { (Get-Item -Path $key).GetValue($name) }
function Run([string[]]$extra) {
	$out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner -ConfigDir $dir -StatePath $state -NoRestorePoint @extra 2>&1 | Out-String
	if ($LASTEXITCODE -ne 0) { Die "runner exited $LASTEXITCODE`n$out" }
	return $out
}

New-Item -ItemType Directory -Path $dir | Out-Null
try {
	@'
{
  "_source": { "repo": "fixture", "commit": "0000000000000000000000000000000000000000", "license": "MIT" },
  "TestTweak": {
    "Content": "Test tweak",
    "registry": [
      { "Path": "HKCU:\\Software\\DotfilesTweaksTest", "Name": "Existing", "Type": "DWord", "Value": "1", "OriginalValue": "0" },
      { "Path": "HKCU:\\Software\\DotfilesTweaksTest", "Name": "Absent", "Type": "String", "Value": "on", "OriginalValue": "<RemoveEntry>" },
      { "Path": "HKCU:\\Software\\DotfilesTweaksTest", "Name": "Skipped", "Type": "DWord", "Value": "9", "OriginalValue": "0" },
      { "Path": "HKCU:\\Software\\DotfilesTweaksTest", "Name": "Big", "Type": "DWord", "Value": "4294967295", "OriginalValue": "0" }
    ]
  },
  "TestToggle": {
    "Content": "Test toggle",
    "Type": "Toggle",
    "registry": [ { "Path": "HKCU:\\Software\\DotfilesTweaksTest", "Name": "Toggle", "Type": "DWord", "Value": "1", "OriginalValue": "0" } ]
  }
}
'@ | Set-Content -Path (Join-Path $dir 'tweaks.json') -Encoding ASCII
	'{ "_source": {} }' | Set-Content -Path (Join-Path $dir 'appx.json') -Encoding ASCII
	@'
{ "groups": [ { "id": "t", "name": "Test", "tier": "user", "default": true, "presets": [],
  "tweaks": [ "TestTweak", "TestToggle=off" ], "skip": [ "Skipped" ] } ] }
'@ | Set-Content -Path (Join-Path $dir 'groups.json') -Encoding ASCII

	Remove-Item $key -Recurse -Force -ErrorAction SilentlyContinue
	New-Item -Path $key | Out-Null
	New-ItemProperty -Path $key -Name Existing -PropertyType DWord -Value 7 | Out-Null
	New-ItemProperty -Path $key -Name Toggle -PropertyType DWord -Value 1 | Out-Null
	New-ItemProperty -Path $key -Name Unrelated -PropertyType String -Value keep | Out-Null

	$out = Run @('-Group', 't')
	if ($out -notmatch 'Test tweak\s+not applied') { Die "status before apply`n$out" }
	Pass 'status reports not applied'

	Run @('-Group', 't', '-Action', 'Apply', '-DryRun') | Out-Null
	if ((Get-V Existing) -ne 7 -or (Test-Path $state)) { Die 'dry run changed something' }
	Pass 'dry run changes nothing'

	Run @('-Group', 't', '-Action', 'Apply') | Out-Null
	if ((Get-V Existing) -ne 1 -or (Get-V Absent) -ne 'on' -or (Get-V Toggle) -ne 0) { Die 'apply did not set the targets' }
	if ($null -ne (Get-V Skipped)) { Die 'a skipped value was written' }
	if ((Get-V Big) -ne -1) { Die "DWORD 0xFFFFFFFF was stored as $(Get-V Big)" }
	if ((Get-V Unrelated) -ne 'keep') { Die 'apply touched an unrelated value in the same key' }
	Pass 'apply sets values, honours skip and =off, and keeps other values in the key'

	$out = Run @('-Group', 't')
	if ($out -notmatch 'Test tweak\s+applied\s+undo saved') { Die "status after apply`n$out" }
	Pass 'status reports applied with undo saved'

	Set-ItemProperty -Path $key -Name Existing -Value 1
	Run @('-Group', 't', '-Action', 'Apply') | Out-Null
	Run @('-Group', 't', '-Action', 'Undo') | Out-Null
	if ((Get-V Existing) -ne 7) { Die "undo restored Existing=$(Get-V Existing), want the original 7" }
	if ($null -ne (Get-V Absent) -or $null -ne (Get-V Big)) { Die 'undo left values that did not exist before' }
	if ((Get-V Toggle) -ne 1) { Die 'undo did not restore the toggle' }
	Pass 're-apply keeps the first original, and undo restores it'

	$out = Run @('-Group', 't', '-Action', 'Undo')
	if ($out -notmatch 'nothing to undo') { Die "second undo`n$out" }
	Pass 'a second undo is a no-op'

	# Windows PowerShell turns a native command's stderr into a terminating error under 'Stop'.
	$ErrorActionPreference = 'Continue'
	$bad = & powershell.exe -NoProfile -File $runner -ConfigDir $dir -StatePath $state -Tweak 'TestToggle' 2>&1 | Out-String
	$ErrorActionPreference = 'Stop'
	if ($bad -notmatch 'is a toggle') { Die "a toggle without =on/off was accepted`n$bad" }
	Pass 'a toggle without =on|off is rejected'

	# The real catalogue, found without -ConfigDir. Status is read-only.
	$out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner -Group explorer-ux -StatePath $state 2>&1 | Out-String
	if ($LASTEXITCODE -ne 0 -or $out -notmatch 'File Explorer File Extensions') { Die "status with the default config dir`n$out" }
	Pass 'the runner finds its own groups.json without -ConfigDir'
}
finally {
	Remove-Item $key -Recurse -Force -ErrorAction SilentlyContinue
	Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "All $passed tweak runner tests passed"
