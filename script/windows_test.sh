#!/bin/bash
# Tests for the `windows` system profile (Git Bash / MSYS2 / Cygwin).
# Runs on any OS: it fakes OSTYPE rather than needing a Windows machine.
set -euo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." &>/dev/null && pwd)
PASSED=0

pass() {
	echo "✓ $1"
	PASSED=$((PASSED + 1))
}

die() {
	echo "✗ $1"
	if [ $# -gt 1 ]; then
		shift
		echo "$@"
	fi
	exit 1
}

# bin/dot runs its main flow when sourced, so lift only the functions under test.
dotfilesDirectory="$REPO_ROOT"
eval "$(sed -n '/^detect_system()/,/^}/p' "$REPO_ROOT/bin/dot")"
eval "$(sed -n '/^get_available_installations()/,/^}/p' "$REPO_ROOT/bin/dot")"
eval "$(sed -n '/^auto_select_installation()/,/^}/p' "$REPO_ROOT/bin/dot")"

# --- detect_system -----------------------------------------------------------

OSTYPE=msys
got=$(detect_system)
[[ "$got" == "windows_" ]] || die "Git Bash (OSTYPE=msys) should detect as windows_" "got: $got"
pass "OSTYPE=msys detects as windows"

OSTYPE=cygwin
got=$(detect_system)
[[ "$got" == "windows_" ]] || die "Cygwin (OSTYPE=cygwin) should detect as windows_" "got: $got"
pass "OSTYPE=cygwin detects as windows"

OSTYPE=darwin23
got=$(detect_system)
[[ "$got" == "mac_" ]] || die "macOS detection regressed" "got: $got"
pass "OSTYPE=darwin23 still detects as mac"

# --- components + installer --------------------------------------------------

[ -f "$REPO_ROOT/script/windows_components.sh" ] || die "script/windows_components.sh is missing"
missing=$(
	source "$REPO_ROOT/script/windows_components.sh"
	[ "${#component_installation[@]}" -gt 0 ] || { echo "component_installation is empty"; exit 0; }
	for c in "${component_installation[@]}"; do
		[ -f "$REPO_ROOT/script/$c/setup.sh" ] || echo "no script/$c/setup.sh"
	done
)
[ -z "$missing" ] || die "windows_components.sh lists components that cannot run" "$missing"
pass "every windows component has a setup.sh"

[ -f "$REPO_ROOT/script/windows_installation.sh" ] || die "script/windows_installation.sh is missing"
bash -n "$REPO_ROOT/script/windows_installation.sh" || die "windows_installation.sh has a syntax error"
pass "installer is valid bash"

# Native symlinks are exported by symlink.sh so every entry point gets them
# (dot -i, dot run, dot -m, or a setup.sh run directly).
got=$(cd "$REPO_ROOT" && env -u MSYS -u CYGWIN OSTYPE=msys bash -c 'source script/common/symlink.sh >/dev/null 2>&1; printf "%s|%s" "${MSYS:-}" "${CYGWIN:-}"')
[[ "$got" == "winsymlinks:nativestrict|winsymlinks:nativestrict" ]] ||
	die "symlink.sh must export MSYS and CYGWIN=winsymlinks:nativestrict on Git Bash/Cygwin" "got: '$got'"
pass "symlink.sh exports native-symlink vars on msys"

got=$(cd "$REPO_ROOT" && env -u MSYS -u CYGWIN OSTYPE=darwin23 bash -c 'source script/common/symlink.sh >/dev/null 2>&1; printf "%s|%s" "${MSYS:-}" "${CYGWIN:-}"')
[[ "$got" == "|" ]] || die "symlink.sh must not export MSYS/CYGWIN on other platforms" "got: '$got'"
pass "symlink.sh exports nothing on darwin"

OSTYPE=msys
got=$(auto_select_installation)
[[ "$got" == "windows" ]] || die "bin/dot should pick the windows installer on Git Bash" "got: '$got'"
pass "auto-selection picks the windows installer on Git Bash"

# `dot run` must list this profile's modules without prompting. A fixture keeps it
# from touching the real .dotconfig.
FIXTURE=$(mktemp -d)
trap 'rm -rf "$FIXTURE"' EXIT
mkdir -p "$FIXTURE/bin" "$FIXTURE/script/common"
cp "$REPO_ROOT/bin/dot" "$FIXTURE/bin/dot"
cp "$REPO_ROOT/script/common/log.sh" "$FIXTURE/script/common/log.sh"
cp "$REPO_ROOT/script/windows_components.sh" "$FIXTURE/script/windows_components.sh"
output=$(cd "$FIXTURE" && ./bin/dot --system windows run 2>&1)
[[ "$output" == *"system=windows"* && "$output" == *git* ]] ||
	die "dot --system windows run did not list the windows modules" "$output"
pass "dot --system windows run lists the windows modules"

# --- line endings ------------------------------------------------------------
# Git for Windows checks out CRLF by default; bash cannot run CRLF scripts.

for f in bin/dot script/windows_installation.sh script/windows_components.sh script/windows_test.sh configs/git/.gitconfig.template; do
	eol=$(git -C "$REPO_ROOT" check-attr eol -- "$f" | awk '{print $NF}')
	[[ "$eol" == "lf" ]] || die "$f must be forced to LF in .gitattributes" "git reports eol: $eol"
done
pass "shell scripts and bin/dot are forced to LF on checkout"

# --- bootstrap groups ----------------------------------------------------------

groups="$REPO_ROOT/configs/windows/groups.json"
components=$(
	source "$REPO_ROOT/script/windows_components.sh"
	printf '%s\n' "${component_installation[@]}"
)
group_modules=$(jq -r '.groups[].modules[]?' "$groups" | tr -d '\r' | sort -u)
for m in $group_modules; do
	grep -qxF "$m" <<<"$components" || die "groups.json offers '$m', which windows_components.sh does not list"
done
for c in $components; do
	grep -qxF "$c" <<<"$group_modules" || die "'$c' is in windows_components.sh but no bootstrap group offers it"
done
pass "every bootstrap group module is a component, and every component is offered"

for preset in Minimal Standard Full; do
	[[ $(jq --arg p "$preset" '[.groups[] | select(.presets | index($p))] | length' "$groups" | tr -d '\r') -gt 0 ]] ||
		die "preset $preset selects no groups"
done
pass "every preset selects at least one group"

# PowerShell 5.1 reads a BOM-less script as the ANSI codepage.
for f in bootstrap.ps1 script/windows/enable-developer-mode.ps1 configs/powershell/profile.ps1 configs/windows/Invoke-Tweaks.ps1 configs/windows/Show-WinTool.ps1 script/windows/tweaks_test.ps1 configs/windows/tweaks.json configs/windows/appx.json configs/windows/applications.json configs/windows/apps.extra.json; do
	non_ascii=$(LC_ALL=C tr -d '\000-\177' <"$REPO_ROOT/$f" | wc -c | tr -d ' ')
	[[ "$non_ascii" == "0" ]] || die "$f must stay ASCII" "$non_ascii non-ASCII bytes"
done
pass "bootstrap.ps1, the tweak runner, the WinTool window and the vendored JSON are ASCII"

# --- PowerShell profile ----------------------------------------------------------
# Loads the real profile in a clean Windows PowerShell 5.1 and checks the shortcuts the zsh aliases promise.
if command -v powershell.exe >/dev/null 2>&1; then
	ps_profile=$(cygpath -w "$REPO_ROOT/configs/powershell/profile.ps1")
	ps_out=$(powershell.exe -NoProfile -Command "\$ErrorActionPreference='Stop'; . '$ps_profile'; foreach (\$n in 'c','cr','ca','cy','cb','gs','gc','gcm','reload') { if (-not (Get-Command \$n -CommandType Function -ErrorAction SilentlyContinue)) { 'missing ' + \$n } }; if (Test-Path Alias:gc) { 'gc is still an alias' }; 'ok'" 2>&1 | tr -d '\r')
	[[ "$ps_out" == "ok" ]] || die "configs/powershell/profile.ps1 failed to load cleanly" "$ps_out"
	pass "the PowerShell profile loads and defines c/ca/cy/git shortcuts over the built-in aliases"
else
	echo "- skipped PowerShell profile test: no powershell.exe"
fi

# --- windows tweaks (vendored from WinUtil) --------------------------------------

tweaks="$REPO_ROOT/configs/windows/tweaks.json"
appx="$REPO_ROOT/configs/windows/appx.json"

bad=$(jq -r '.groups[] | select(((.modules // []) | length) == 0 and ((.tweaks // []) | length) == 0 and ((.appx // []) | length) == 0) | .id' "$groups" | tr -d '\r')
[ -z "$bad" ] || die "groups with nothing to run: $bad"
pass "every group has modules, tweaks or apps"

problems=$(jq -r --slurpfile t "$tweaks" '
	.groups[] | .tweaks[]? as $spec | ($spec | split("=")) as $p | $t[0][$p[0]] as $def |
	if $def == null then "\($p[0]) is not in tweaks.json"
	elif ($def.Type == "Toggle") and (($p[1] // "") | IN("on", "off") | not) then "\($spec): toggles need =on or =off"
	elif ($def.Type != "Toggle") and ($p | length) > 1 then "\($spec): only toggles take =on|off"
	else empty end' "$groups" | tr -d '\r')
[ -z "$problems" ] || die "groups.json tweak selections are invalid" "$problems"
pass "every selected tweak is vendored, and only toggles carry =on|off"

missing=$(jq -r --slurpfile a "$appx" '.groups[].appx[]? | select($a[0][.] == null)' "$groups" | tr -d '\r')
[ -z "$missing" ] || die "groups.json lists apps that are not in appx.json" "$missing"
pass "every selected app is vendored"

no_undo=$(jq -r 'to_entries[] | select(.key | startswith("_") | not) | .key as $k | .value.registry[]? | select(has("OriginalValue") | not) | "\($k) \(.Name)"' "$tweaks" | tr -d '\r')
[ -z "$no_undo" ] || die "registry entries without an OriginalValue" "$no_undo"
pass "every vendored registry entry has an OriginalValue"

commit=$(jq -r '._source.commit' "$tweaks" | tr -d '\r')
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || die "tweaks.json must record the WinUtil commit it was copied from" "got: $commit"
[[ $(jq -r '._source.commit' "$appx" | tr -d '\r') == "$commit" ]] || die "tweaks.json and appx.json come from different WinUtil commits"
grep -qF "$commit" "$REPO_ROOT/configs/windows/THIRD_PARTY.md" || die "THIRD_PARTY.md does not name commit $commit"
grep -q 'MIT License' "$REPO_ROOT/configs/windows/THIRD_PARTY.md" || die "THIRD_PARTY.md must carry WinUtil's licence"
pass "the vendored data is pinned to one WinUtil commit, with its licence"

if command -v powershell.exe >/dev/null 2>&1; then
	out=$(powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$REPO_ROOT/script/windows/tweaks_test.ps1" 2>/dev/null || echo "$REPO_ROOT/script/windows/tweaks_test.ps1")" 2>&1) ||
		die "the tweak runner tests failed" "$out"
	pass "the tweak runner applies, reports and undoes a fixture for real"
else
	echo "- skipped the tweak runner tests: no powershell.exe"
fi

# Under `irm | iex` a parameter validation attribute fails on the empty default before the first line runs.
if grep -qE '^[[:space:]]*\[Validate' "$REPO_ROOT/bootstrap.ps1"; then
	die "bootstrap.ps1 parameters must not use [Validate*]: it breaks the irm | iex form"
fi
pass "bootstrap.ps1 has no validation attributes that break irm | iex"

# --- ssh -----------------------------------------------------------------------

if grep -qE '^[[:space:]]*(ControlMaster|ControlPath|IdentityAgent|UseKeychain)' "$REPO_ROOT/configs/ssh/config.windows"; then
	die "configs/ssh/config.windows must not set macOS or mux options: they break every connection on Windows"
fi
pass "the Windows ssh config has no mux or macOS options"

# --- claude settings -----------------------------------------------------------

settings_name() {
	(
		source "$REPO_ROOT/script/common/dot_env.sh"
		OSTYPE=$2
		dot_claude_settings_name "$1"
	)
}
[[ $(settings_name personal msys) == "settings.windows" ]] || die "personal on msys should use settings.windows"
[[ $(settings_name personal cygwin) == "settings.windows" ]] || die "personal on cygwin should use settings.windows"
[[ $(settings_name work cygwin) == "settings.work" ]] || die "work on Windows must keep settings.work and its guards"
[[ $(settings_name personal darwin23) == "settings.personal" ]] || die "personal on macOS must stay settings.personal"
[[ $(settings_name work darwin23) == "settings.work" ]] || die "work on macOS must stay settings.work"
pass "the Claude settings file is chosen by environment and OS"

[[ $(jq -r .defaultShell "$REPO_ROOT/configs/claude/settings.windows.json" | tr -d '\r') == "powershell" ]] ||
	die "settings.windows.json must set defaultShell to powershell"
pass "settings.windows.json is valid and uses PowerShell"

# --- statusline ----------------------------------------------------------------
# defaultShell is PowerShell, so the statusLine command can't lean on POSIX: no `VAR=1 cmd` prefix and no
# ~/.claude/statusline.sh link (which needs Developer Mode). `"$HOME/..."` expands in PowerShell and in bash.

sl_cmd=$(jq -r .statusLine.command "$REPO_ROOT/configs/claude/settings.windows.json" | tr -d '\r')
[[ "$sl_cmd" == *'"$HOME/dev/dotfiles/configs/claude/plugins/statusline-mod/cli/statusline.ts"'* ]] ||
	die "the Windows statusLine should run statusline.ts by \"\$HOME/...\"" "$sl_cmd"
[[ "$sl_cmd" == *--one-line* ]] || die "the Windows statusLine should ask for one line with --one-line" "$sl_cmd"
if [[ "$sl_cmd" =~ ^[A-Z_]+= ]]; then die "a VAR=value prefix does not run in PowerShell" "$sl_cmd"; fi
pass "the Windows statusLine command runs in PowerShell as well as bash"

# The rest runs the renderer, so it needs Windows itself and a node that runs .ts (>= 22.18).
node_ts=0
if command -v node >/dev/null 2>&1 && node -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>22||(a===22&&b>=18)?0:1)'; then
	node_ts=1
fi
case "${OSTYPE:-}" in
msys* | cygwin*)
	if [[ $node_ts == 1 ]] && command -v cygpath >/dev/null 2>&1; then
		sl_ts="$REPO_ROOT/configs/claude/plugins/statusline-mod/cli/statusline.ts"
		win_cwd=$(cygpath -w "$REPO_ROOT")
		payload=$(jq -cn --arg cwd "$win_cwd" \
			'{session_id: "windows-test", model: {display_name: "Opus"}, cwd: $cwd, cost: {total_cost_usd: 0}, context_window: {used_percentage: 5}}')
		# Colours and OSC 8 links stripped, so the text can be compared.
		out=$(COLUMNS=200 node "$sl_ts" --one-line <<<"$payload" |
			node -e 'process.stdout.write(require("fs").readFileSync(0, "utf8").replace(/\x1b\]8;[^\x07\x1b]*(?:\x07|\x1b\\)/g, "").replace(/\x1b\[[0-9;]*m/g, ""))')
		[[ "$out" == *"$(basename "$REPO_ROOT")"* ]] || die "a Windows cwd should show the repo's name" "$out"
		[[ "$out" != *':\'* && "$out" != *'C:/'* ]] || die "a Windows cwd leaked into the statusline as a path" "$out"
		[[ $(printf '%s\n' "$out" | grep -c .) == 1 ]] || die "--one-line drew more than one line" "$out"
		pass "a backslash cwd renders as the repo's name, on one line"

		# Caches under %TEMP% (what Git Bash calls /tmp), never C:\tmp.
		[[ -d "$(cygpath -u "$TEMP")/claude-statusline-git-cache" ]] || die "the git cache is not under %TEMP%"
		pass "statusline caches live under %TEMP%"
	else
		echo "- statusline render checks skipped: needs node >= 22.18 and cygpath"
	fi
	;;
esac

# --- git setup -----------------------------------------------------------------
# Runs the real script in a scratch HOME. A fake `net` stands in for an elevated shell (`net session`), a fake `reg`
# for the Developer Mode registry value, a fake `powershell.exe` for enable-developer-mode.ps1 (always "declined", so
# no UAC prompt) and a fake `ln` for link creation, so this works on any machine, elevated or not.

git_fixture() {
	local home="$1" ln_exit="$2" net_exit="${3:-0}" dev_mode="${4:-off}"
	mkdir -p "$home/fakebin"
	printf '#!/bin/sh\nexit %s\n' "$ln_exit" >"$home/fakebin/ln"
	printf '#!/bin/sh\nexit %s\n' "$net_exit" >"$home/fakebin/net"
	if [[ "$dev_mode" == "on" ]]; then
		printf '#!/bin/sh\necho "    AllowDevelopmentWithoutDevLicense    REG_DWORD    0x1"\n' >"$home/fakebin/reg"
	else
		printf '#!/bin/sh\nexit 1\n' >"$home/fakebin/reg"
	fi
	printf '#!/bin/sh\nexit 1\n' >"$home/fakebin/powershell.exe"
	chmod +x "$home/fakebin/ln" "$home/fakebin/net" "$home/fakebin/reg" "$home/fakebin/powershell.exe"
	printf '[user]\n\tname = Old Name\n\temail = old@example.com\n[alias]\n\ts = status\n' >"$home/.gitconfig"
}

run_git_setup() {
	local home="$1"
	env -u DOT_NAME -u DOT_EMAIL -u DOT_SIGNING_KEY -u DOT_YUBIKEY HOME="$home" OSTYPE=msys PATH="$home/fakebin:$PATH" \
		bash "$REPO_ROOT/script/git/setup.sh" >"$home/out.log" 2>&1
}

# .dotconfig would supply a real identity; this test is about the existing ~/.gitconfig.
if [ -f "$REPO_ROOT/.dotconfig" ]; then
	echo "- skipped git setup tests: this clone has a .dotconfig"
else
	# Not elevated, Developer Mode off and the prompt to turn it on declined: no way to link, so nothing may be touched.
	home="$FIXTURE/git-not-elevated"
	git_fixture "$home" 0 2 off
	before=$(cat "$home/.gitconfig")
	if run_git_setup "$home"; then
		die "git setup must fail when neither elevated nor in Developer Mode" "$(cat "$home/out.log")"
	fi
	[[ "$(cat "$home/.gitconfig")" == "$before" ]] || die "git setup changed ~/.gitconfig with no way to link"
	grep -q 'Developer Mode' "$home/out.log" || die "the failure should offer Developer Mode" "$(cat "$home/out.log")"
	grep -q 'elevated' "$home/out.log" || die "the failure should offer an elevated shell" "$(cat "$home/out.log")"
	pass "neither elevated nor in Developer Mode, git setup stops and leaves ~/.gitconfig untouched"

	# Not elevated but Developer Mode on: a normal user may link, so setup goes ahead.
	home="$FIXTURE/git-developer-mode"
	git_fixture "$home" 0 2 on
	run_git_setup "$home" || die "git setup must work under Developer Mode without elevation" "$(cat "$home/out.log")"
	grep -q 'Generated by script/git/setup.sh' "$home/.gitconfig" || die "~/.gitconfig was not generated under Developer Mode"
	pass "under Developer Mode, git setup links without an elevated shell"

	home="$FIXTURE/git-refused"
	git_fixture "$home" 1
	before=$(cat "$home/.gitconfig")
	if run_git_setup "$home"; then
		die "git setup must fail when symlinks cannot be created" "$(cat "$home/out.log")"
	fi
	[[ "$(cat "$home/.gitconfig")" == "$before" ]] || die "git setup changed ~/.gitconfig before failing"
	[[ ! -e "$home/.gitconfig.local" ]] || die "git setup moved settings before failing"
	grep -q 'Cannot create symlinks' "$home/out.log" || die "the failure should say links cannot be made" "$(cat "$home/out.log")"
	pass "without symlinks, git setup stops and leaves ~/.gitconfig untouched"

	home="$FIXTURE/git-migrate"
	git_fixture "$home" 0
	run_git_setup "$home" || die "git setup failed" "$(cat "$home/out.log")"
	cfg="$home/.gitconfig"
	grep -q 'Generated by script/git/setup.sh' "$cfg" || die "~/.gitconfig was not generated from the template"
	[[ "$(HOME="$home" git config --includes --global alias.s)" == "status" ]] || die "the old alias stopped applying"
	[[ "$(HOME="$home" git config --includes --global user.email)" == "old@example.com" ]] || die "the old identity was lost"
	if grep -q '__DOT_' "$cfg"; then die "placeholders left in ~/.gitconfig" "$(cat "$cfg")"; fi
	if grep -qE 'editor = nvim|pager = bat|sshCommand' "$cfg"; then die "macOS-only git settings left on Windows" "$(cat "$cfg")"; fi
	pass "git setup keeps the old settings working through ~/.gitconfig.local"

	printf '[alias]\n\tmine = status\n' >"$home/.gitconfig.local"
	run_git_setup "$home" || die "second git setup failed" "$(cat "$home/out.log")"
	[[ "$(HOME="$home" git config --includes --global alias.mine)" == "status" ]] || die "a re-run overwrote ~/.gitconfig.local"
	pass "re-running git setup leaves ~/.gitconfig.local alone"
fi

echo "All $PASSED tests passed"
