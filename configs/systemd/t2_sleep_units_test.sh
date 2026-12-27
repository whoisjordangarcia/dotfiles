#!/usr/bin/env bash
# Regression test for the T2 suspend/resume unit pair.
#
# Guards the two failure modes that were silent for months:
#   1. `${...}` in ExecStart eaten by systemd's own expansion (needs `$$`).
#   2. Module names that no longer exist in the installed kernel (apple_bce ->
#      t2bce_* in linux-t2 7.1).
#
# Run: bash configs/systemd/t2_sleep_units_test.sh
set -uo pipefail

# Only meaningful on the T2 MacBook running Linux; 77 = skipped (script/test.sh).
# Anchored: Apple's product names start with Mac (MacBookPro16,1); a bare `mac` also
# matched a CI runner's "Virtual Machine".
if [[ "$(uname)" != Linux ]] || ! grep -q '^Mac' /sys/class/dmi/id/product_name 2>/dev/null; then
	echo "skip: not a T2 Mac running Linux"
	exit 77
fi

DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
SUSPEND="$DIR/suspend-fix-t2.service"
RESUME="$DIR/resume-fix-t2.service"
pass=0 fail=0

check() { # check <description> <condition-exit-code>
	if [ "$2" -eq 0 ]; then
		printf '  \033[32m✓\033[0m %s\n' "$1"
		pass=$((pass + 1))
	else
		printf '  \033[31m✗\033[0m %s\n' "$1"
		fail=$((fail + 1))
	fi
}

echo "T2 sleep units"

# --- 1. systemd expansion --------------------------------------------------
# Any bare `${` or `$(` in an ExecStart is expanded by systemd, not the shell.
bare=$(grep -h '^ExecStart=' "$SUSPEND" "$RESUME" | grep -cE '(^|[^$])\$[({]')
check "no unescaped \$( or \${ in ExecStart (systemd eats them)" "$([ "$bare" -eq 0 ] && echo 0 || echo 1)"

# The Touch Bar lookup must resolve a real sysfs path once un-escaped the way
# systemd hands it to bash. Extract it, undo `$$` -> `$`, run the lookup half
# only (no bConfigurationValue writes — that would cycle the Touch Bar).
lookup=$(grep -F 'idProduct' "$RESUME" | sed -e 's/^ExecStart=-*\/usr\/bin\/bash -c //' -e "s/^'//" -e "s/'$//" -e 's/\$\$/$/g')
lookup=${lookup%%; \[ -n*}
resolved=$(bash -c "$lookup; echo \"\$p\"" 2>/dev/null)
check "Touch Bar lookup resolves a sysfs path (got: ${resolved:-<empty>})" \
	"$([ -n "$resolved" ] && [ -d "$resolved" ] && echo 0 || echo 1)"

# --- 2. module names exist for the running kernel ---------------------------
# Each pair is "old-name new-name"; at least one must resolve. Everything else
# must resolve outright.
for m in brcmfmac brcmfmac_wcc hid_appletb_kbd hid_appletb_bl appletbdrm; do
	modinfo -n "$m" >/dev/null 2>&1
	check "module present: $m" $?
done
if modinfo -n apple_bce >/dev/null 2>&1 || modinfo -n t2bce_vhci >/dev/null 2>&1; then
	check "bridge driver present (apple_bce or t2bce_vhci)" 0
else
	check "bridge driver present (apple_bce or t2bce_vhci)" 1
fi

# Every module the units name must be known to *some* installed kernel,
# otherwise it's a typo rather than a deliberate cross-kernel fallback.
# apple_bce is that fallback: linux-t2 >= 7.1 replaced it with t2bce_*, so once the
# last older kernel is removed nothing provides it (the bridge check above covers it).
for m in $(grep -hoE '(rmmod -f|modprobe(  *-r)?) [a-z0-9_]+' "$SUSPEND" "$RESUME" | awk '{print $NF}' | sort -u); do
	[ "$m" = apple_bce ] && continue
	found=1
	for k in /lib/modules/*/; do
		[ -f "$k/modules.dep" ] || continue
		grep -qE "/${m//_/[_-]}\.ko" "$k/modules.dep" && found=0 && break
	done
	check "named module exists in some installed kernel: $m" "$found"
done

# --- 3. teardown and restore are triggered symmetrically --------------------
# suspend-fix-t2 runs off sleep.target (always reached — it's the entry to
# sleep), resume-fix-t2 off suspend.target (only reached after a *completed*
# cycle). Without the OnFailure drop-in an aborted suspend unloads the T2 stack
# and never reloads it: no WiFi, no input, machine awake and hot with the lid
# shut. Assert the failure path is covered, in the repo and on this machine.
DROPIN="$DIR/systemd-suspend.service.d/resume-fix-on-failure.conf"
grep -qE '^OnFailure=resume-fix-t2\.service$' "$DROPIN" 2>/dev/null
check "drop-in restores the T2 stack when suspend FAILS" $?

if command -v systemctl >/dev/null 2>&1; then
	systemctl show systemd-suspend.service -p OnFailure 2>/dev/null |
		grep -q 'resume-fix-t2\.service'
	check "installed systemd-suspend.service has OnFailure=resume-fix-t2" $?

	# The old nmcli-based unit raced resume-fix-t2 modprobing the same modules.
	systemctl list-unit-files resume-wifi-reload.service &>/dev/null
	check "stale resume-wifi-reload.service is gone" "$([ $? -ne 0 ] && echo 0 || echo 1)"
fi

# --- 4. systemd can parse them ---------------------------------------------
if command -v systemd-analyze >/dev/null 2>&1; then
	out=$(systemd-analyze verify "$SUSPEND" "$RESUME" 2>&1 | grep -vE 'Unit .* not found|command .* is not executable' )
	check "systemd-analyze verify clean${out:+ ($out)}" "$([ -z "$out" ] && echo 0 || echo 1)"
fi

echo
if [ "$fail" -eq 0 ]; then
	echo "All $pass tests passed"
else
	echo "$fail of $((pass + fail)) tests FAILED"
	exit 1
fi
