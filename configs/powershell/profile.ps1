# profile.ps1 - PowerShell profile (Windows PowerShell 5.1 and PowerShell 7), the Windows twin of
# configs/zshrc/.zshrc-modules/.zshrc.aliases. $PROFILE is a one-line stub that dot-sources this file
# (script/powershell/setup.sh), so edits here are live in the next shell, or now with `reload`.
#
# Keep this file ASCII: Windows PowerShell 5.1 reads a BOM-less script as the ANSI codepage.
#
# PowerShell rules that shape this file:
#   - An alias is a bare rename and cannot carry flags or env vars, so anything more is a function.
#   - A built-in alias beats a function of the same name (gc = Get-Content, gcm = Get-Command), so those
#     aliases are removed at the bottom of this file. Not inside Set-Shortcut: gc is AllScope in 5.1, and
#     Remove-Item there only drops the function scope's copy. Top level here is global (the stub dot-sources it).

$shortcutNames = New-Object System.Collections.Generic.List[string]

function Set-Shortcut([string]$Name, [scriptblock]$Body) {
	Set-Item "Function:global:$Name" $Body
	$shortcutNames.Add($Name)
}

function Test-Tool([string]$Name) { [bool](Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue) }

function reload { . $PROFILE }

# --- Claude Code / agents ------------------------------------------------------
# zsh prefixes these with CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1 for that one command; this sets it only for the
# call and puts the old value back (a $null value removes the variable again).
function Invoke-CodeModeClaude {
	$old = $env:CLAUDE_CODE_EXPERIMENTAL_CODE_MODE
	$env:CLAUDE_CODE_EXPERIMENTAL_CODE_MODE = '1'
	try { claude @args } finally { $env:CLAUDE_CODE_EXPERIMENTAL_CODE_MODE = $old }
}

Set-Shortcut c { Invoke-CodeModeClaude @args }
Set-Shortcut cr { Invoke-CodeModeClaude --resume @args }
Set-Shortcut ca { Invoke-CodeModeClaude --enable-auto-mode @args }
Set-Shortcut cy { ca @args }
Set-Shortcut cb { Invoke-CodeModeClaude --bare @args }
Set-Shortcut claude-yolo { Invoke-CodeModeClaude --dangerously-skip-permissions @args }
if (Test-Tool codex) { Set-Shortcut colo { codex --dangerously-bypass-approvals-and-sandbox @args } }
if (Test-Tool opencode) {
	Set-Shortcut oc { opencode @args }
	Set-Shortcut om { opencode mini @args }
}

# --- git -------------------------------------------------------------------------
Set-Shortcut gs { git status @args }
Set-Shortcut gd { git diff @args }
Set-Shortcut gc { git checkout @args }
Set-Shortcut gcm { git checkout main @args }
Set-Shortcut gpo { git pull origin @args }
Set-Shortcut grm { git pull --rebase origin main @args }
Set-Shortcut gpf { git push --force-with-lease @args }
if (Test-Tool lazygit) { Set-Shortcut lg { lazygit @args } }

# --- editors and tools (only when installed) -------------------------------------
if (Test-Tool nvim) {
	Set-Shortcut vim { nvim @args }
	Set-Shortcut vi { nvim @args }
}
if (Test-Tool eza) { Set-Shortcut ls { eza --icons @args } }
if (Test-Tool btop) { Set-Shortcut top { btop @args } }

# --- vim habits and navigation ---------------------------------------------------
Set-Shortcut ':q' { exit }
Set-Shortcut ':wq' { exit }
Set-Shortcut dotfiles { Set-Location (Join-Path $HOME 'dev\dotfiles') }
Set-Shortcut notes { Set-Location (Join-Path $HOME 'dev\notes') }
Set-Shortcut profile-edit { & $(if (Test-Tool nvim) { 'nvim' } else { 'notepad' }) $PSCommandPath }

# --- line editing: zsh-like completion and history suggestions ------------------
if (Get-Module -ListAvailable PSReadLine) {
	Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
	Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
	Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
	# PredictionSource needs PSReadLine 2.1+; 5.1 ships 2.0.
	try { Set-PSReadLineOption -PredictionSource History -ErrorAction Stop } catch {}
}

# --- let the shortcuts win over built-in aliases (see the header) ----------------
foreach ($name in $shortcutNames) {
	while (Test-Path "Alias:$name") { Remove-Item "Alias:$name" -Force }
}
Remove-Variable shortcutNames, name -ErrorAction SilentlyContinue
