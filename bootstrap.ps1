# bootstrap.ps1 - set up the Windows profile of these dotfiles. Design: docs/windows-native.md
#
#   Run from an elevated PowerShell (Run as administrator), or with Developer Mode on: the configs are symlinks.
#   Review first, then run from the commit you reviewed:
#     irm https://raw.githubusercontent.com/whoisjordangarcia/dotfiles/<commit>/bootstrap.ps1 | iex
#   Unattended (irm | iex cannot pass parameters):
#     & ([ScriptBlock]::Create((irm <same url>))) -Preset Standard
#   From a clone:
#     powershell -ExecutionPolicy Bypass -File .\bootstrap.ps1 -DryRun
#
# Keep this file ASCII: Windows PowerShell 5.1 reads a BOM-less script as the ANSI codepage.
[CmdletBinding()]
param(
	# No [ValidateSet]: under `irm | iex` the empty default fails it before the first line runs. Checked below instead.
	[string]$Preset,
	[string[]]$Groups,
	[string]$Dir = (Join-Path $HOME 'dev\dotfiles'),
	[string]$RepoUrl = 'https://github.com/whoisjordangarcia/dotfiles.git',
	[switch]$DryRun
)

$ErrorActionPreference = 'Stop'

function Write-Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Warn([string]$Message) { Write-Host "!!  $Message" -ForegroundColor Yellow }

function Test-Elevated {
	$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
	return (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-DeveloperMode {
	$key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
	$value = Get-ItemProperty -Path $key -Name AllowDevelopmentWithoutDevLicense -ErrorAction SilentlyContinue
	return ($null -ne $value -and $value.AllowDevelopmentWithoutDevLicense -eq 1)
}

function Update-SessionPath {
	$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Get-GitBash {
	foreach ($root in @($env:ProgramFiles, $env:LOCALAPPDATA)) {
		foreach ($relative in @('Git\bin\bash.exe', 'Programs\Git\bin\bash.exe')) {
			$candidate = Join-Path $root $relative
			if (Test-Path $candidate) { return $candidate }
		}
	}
	return $null
}

# A clone made with Git for Windows' default core.symlinks=false holds tracked symlinks as text files.
function Repair-TrackedSymlinks([string]$Repo) {
	if ((& git -C $Repo config --get core.symlinks) -eq 'true') { return }
	$links = & git -C $Repo ls-files -s | Where-Object { $_ -match '^120000 ' } | ForEach-Object { ($_ -split "`t", 2)[1] }
	& git -C $Repo config core.symlinks true
	foreach ($link in $links) {
		& git -C $Repo diff --quiet -- $link
		if ($LASTEXITCODE -eq 0) {
			Remove-Item -LiteralPath (Join-Path $Repo $link) -Force -ErrorAction SilentlyContinue
			& git -C $Repo checkout -- $link
		}
		else {
			Write-Warn "Left $link alone: it has local changes"
		}
	}
}

# Written with single quotes because bin/dot sources this file, and with LF because bash reads it.
function Save-DotConfig([string]$Repo, [string]$Name, [string]$Email) {
	$path = Join-Path $Repo '.dotconfig'
	if (Test-Path $path) { return }
	$quote = { param($s) "'" + ($s -replace "'", "'\''") + "'" }
	$lines = @(
		'# Dotfiles configuration',
		"DOT_NAME=$(& $quote $Name)",
		"DOT_EMAIL=$(& $quote $Email)",
		"DOT_ENVIRONMENT='personal'",
		"DOT_SYSTEM='windows'",
		"DOT_SIGNING_KEY=''"
	)
	[IO.File]::WriteAllText($path, (($lines -join "`n") + "`n"))
	Write-Step "Saved $path"
}

function Select-GroupsInteractively($AllGroups) {
	$selected = @{}
	foreach ($group in $AllGroups) { $selected[$group.id] = [bool]$group.default }
	while ($true) {
		Write-Host ''
		for ($i = 0; $i -lt $AllGroups.Count; $i++) {
			$group = $AllGroups[$i]
			$mark = if ($selected[$group.id]) { 'x' } else { ' ' }
			Write-Host ("  [{0}] {1}. {2} ({3})" -f $mark, ($i + 1), $group.name, $group.tier)
		}
		$answer = Read-Host "`nNumbers to toggle (for example: 1 3), Enter to continue, q to quit"
		if ($answer -eq 'q') { return $null }
		if ([string]::IsNullOrWhiteSpace($answer)) { break }
		foreach ($token in ($answer -split '[\s,]+' | Where-Object { $_ })) {
			$index = 0
			if ([int]::TryParse($token, [ref]$index) -and $index -ge 1 -and $index -le $AllGroups.Count) {
				$id = $AllGroups[$index - 1].id
				$selected[$id] = -not $selected[$id]
			}
			else {
				Write-Warn "Ignored '$token'"
			}
		}
	}
	return @($AllGroups | Where-Object { $selected[$_.id] })
}

# --- preflight ---------------------------------------------------------------

if ($env:OS -ne 'Windows_NT') { throw 'bootstrap.ps1 only runs on Windows.' }
if ($Preset -and @('Minimal', 'Standard', 'Full') -notcontains $Preset) { throw "Unknown preset '$Preset'. Use Minimal, Standard or Full." }

# The modules symlink configs home: that needs an elevated shell or Developer Mode (lets a normal user link).
# Elevated is preferred - its links are always trusted; see the caveat in script/common/symlink.sh, which enforces
# the same rule for a later `dot run`.
if (-not (Test-Elevated) -and -not (Test-DeveloperMode)) {
	$message = 'The dotfiles are symlinks: run this from an elevated PowerShell (Run as administrator), or turn on Developer Mode (Settings > System > For developers) and run it again.'
	if ($DryRun) { Write-Warn $message } else { throw $message }
}
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
	throw 'winget not found. Install App Installer from the Microsoft Store, then run this again.'
}

# --- Git and the clone -------------------------------------------------------

if (-not (Get-GitBash)) {
	if ($DryRun) { throw 'Git for Windows is not installed; -DryRun will not install it.' }
	Write-Step 'Installing Git for Windows'
	& winget install --id Git.Git --exact --silent --disable-interactivity --accept-package-agreements --accept-source-agreements
	if ($LASTEXITCODE -ne 0) { throw "winget could not install Git.Git (exit $LASTEXITCODE)." }
	Update-SessionPath
}
$bash = Get-GitBash
if (-not $bash) { throw 'Git for Windows installed, but bash.exe was not found.' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { $env:Path = (Join-Path (Split-Path (Split-Path $bash)) 'cmd') + ';' + $env:Path }

if (Test-Path (Join-Path $Dir '.git')) {
	Write-Step "Using the existing clone at $Dir (not pulling)"
}
else {
	if ($DryRun) { throw "No clone at $Dir; -DryRun will not create one." }
	Write-Step "Cloning into $Dir"
	New-Item -ItemType Directory -Force -Path (Split-Path $Dir) | Out-Null
	& git -c core.symlinks=true -c core.autocrlf=input clone --config core.symlinks=true --config core.autocrlf=input $RepoUrl $Dir
	if ($LASTEXITCODE -ne 0) { throw "git clone failed (exit $LASTEXITCODE)." }
}

# --- choose ------------------------------------------------------------------

$allGroups = @((Get-Content -Raw -Path (Join-Path $Dir 'configs\windows\groups.json') | ConvertFrom-Json).groups)
$picked = $null
if ($Groups) {
	$requested = @($Groups | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
	$unknown = @($requested | Where-Object { $allGroups.id -notcontains $_ })
	if ($unknown.Count) { throw "Unknown group(s): $($unknown -join ', '). Available: $($allGroups.id -join ', ')" }
	$picked = @($allGroups | Where-Object { $requested -contains $_.id })
}
elseif ($Preset) {
	$picked = @($allGroups | Where-Object { $_.presets -contains $Preset })
}
elseif ($DryRun) {
	$picked = @($allGroups | Where-Object { $_.default })
}
else {
	$picked = Select-GroupsInteractively $allGroups
	if ($null -eq $picked) { Write-Host 'Nothing changed.'; return }
}

$elevated = Test-Elevated
$runnable = @($picked | Where-Object {
		if ($_.tier -eq 'admin' -and -not $elevated) {
			Write-Warn "Skipping '$($_.name)': it needs an elevated PowerShell."
			return $false
		}
		return $true
	})
$modules = @($runnable | ForEach-Object { $_.modules } | Where-Object { $_ } | Select-Object -Unique)
# Tweak and debloat groups run in PowerShell through Invoke-Tweaks.ps1, not through Git Bash.
$tweakGroups = @($runnable | Where-Object { $_.tweaks -or $_.appx } | ForEach-Object { $_.id })
$tweakRunner = Join-Path $Dir 'configs\windows\Invoke-Tweaks.ps1'
# A child process, so the runner's `exit` cannot end an `irm | iex` session.
$engine = (Get-Process -Id $PID).Path

Write-Host ''
if ($modules.Count) {
	Write-Step 'Modules to run, in order:'
	$modules | ForEach-Object { Write-Host "    $_" }
}
if ($tweakGroups.Count) {
	Write-Step "Windows tweak groups: $($tweakGroups -join ', ')"
}
if ($modules.Count -eq 0 -and $tweakGroups.Count -eq 0) { Write-Host 'Nothing to run.'; return }
if ($DryRun) {
	if ($tweakGroups.Count) {
		& $engine -NoProfile -ExecutionPolicy Bypass -File $tweakRunner -Group ($tweakGroups -join ',') -Action Apply -DryRun
	}
	Write-Host "`n-DryRun: nothing was changed."
	return
}

if (-not $Preset -and -not $Groups) {
	$confirm = Read-Host "`nRun these now? [y/N]"
	if ($confirm -notmatch '^[Yy]') { Write-Host 'Nothing changed.'; return }
}

# --- run ---------------------------------------------------------------------

$failed = @()
if ($modules.Count) {
	Repair-TrackedSymlinks $Dir

	$name = (& git config --global user.name) -as [string]
	$email = (& git config --global user.email) -as [string]
	if (-not $Preset -and -not $Groups) {
		if (-not $name) { $name = Read-Host 'Git name' }
		if (-not $email) { $email = Read-Host 'Git email' }
	}
	Save-DotConfig $Dir $name $email

	# An existing config is kept as <name>_<date>.bak rather than asked about per file.
	$env:DOT_SYMLINK_MODE = 'backup'

	Push-Location $Dir
	try {
		foreach ($module in $modules) {
			Write-Step "Running $module"
			& $bash -c "./bin/dot run '$module'"
			if ($LASTEXITCODE -ne 0) {
				Write-Warn "$module failed (exit $LASTEXITCODE); continuing with the rest."
				$failed += $module
			}
			Update-SessionPath
		}
	}
	finally {
		Pop-Location
	}
}

if ($tweakGroups.Count) {
	Write-Step "Applying Windows tweaks: $($tweakGroups -join ', ')"
	$tweakArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tweakRunner, '-Group', ($tweakGroups -join ','), '-Action', 'Apply')
	# -Preset/-Groups runs are unattended: the group choice is the confirmation for removing apps.
	if ($Preset -or $Groups) { $tweakArgs += '-Yes' }
	& $engine @tweakArgs
	if ($LASTEXITCODE -ne 0) { $failed += 'windows tweaks' }
	Write-Host "Undo any of them with: & `"$tweakRunner`" -Group <id> -Action Undo"
}

Write-Host ''
if ($failed.Count) {
	Write-Warn "Finished with failures: $($failed -join ', ')"
	Write-Host "Re-run one with: cd `"$Dir`"; & `"$bash`" -c `"./bin/dot run <module>`""
	exit 1
}
Write-Step "Done: $($modules.Count) modules and $($tweakGroups.Count) tweak groups ran."
