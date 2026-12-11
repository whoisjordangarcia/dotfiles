# enable-developer-mode.ps1 - turn on Windows Developer Mode, which lets a normal user create symlinks.
#
# The dotfiles link configs home, so every module needs it. Writes the same registry value as the
# Settings > System > For developers toggle. Not elevated: re-runs itself through one UAC prompt.
# Exit 0 when Developer Mode is on afterwards, 1 otherwise (prompt declined, or the write failed).
#
# Called by require_native_symlinks (script/common/symlink.sh). bootstrap.ps1 carries its own copy because it runs
# before the clone exists. Keep this file ASCII: Windows PowerShell 5.1 reads a BOM-less script as the ANSI codepage.

$ErrorActionPreference = 'Stop'
$key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'

function Test-DeveloperMode {
	$value = Get-ItemProperty -Path $key -Name AllowDevelopmentWithoutDevLicense -ErrorAction SilentlyContinue
	return ($null -ne $value -and $value.AllowDevelopmentWithoutDevLicense -eq 1)
}

if (Test-DeveloperMode) { exit 0 }

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$elevated = (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if ($elevated) {
	# No New-Item -Force: on an existing registry key it would replace the key and drop its other values.
	if (-not (Test-Path $key)) { New-Item -Path $key | Out-Null }
	New-ItemProperty -Path $key -Name AllowDevelopmentWithoutDevLicense -PropertyType DWord -Value 1 -Force | Out-Null
}
else {
	try {
		Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
	}
	catch {
		Write-Host 'Admin approval was declined; Developer Mode is still off.'
		exit 1
	}
}

if (Test-DeveloperMode) { exit 0 }
exit 1
