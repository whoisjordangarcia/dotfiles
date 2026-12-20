#!/bin/bash
#===============================================================================
# theme_test.sh — assertions for theme_preview.py --check.
#
# theme_preview.py re-implements an UNDOCUMENTED contract reverse-engineered from
# the Claude Code binary (ghg()/JOe()/Wdi/Kpg/mhg). The loader drops bad keys and
# bad colors SILENTLY, so --check is the only thing standing between a typo and a
# subtly-wrong theme. If --check ever passes something the loader would discard,
# it is worse than useless — it certifies the bug. These fixtures pin that.
#
# The contract WILL drift on Claude Code upgrades. When it does, this should be
# the thing that fails. Re-extract with:
#   strings -n 4 ~/.local/share/claude/versions/<v> | grep -o 'function JOe(e).\{0,700\}'
#   strings -n 3 ~/.local/share/claude/versions/<v> | grep -o 'Kpg=[^;]\{0,300\}'
#
#   bash configs/claude/themes/theme_test.sh   # must end with "All N tests passed"
#===============================================================================

set -uo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
PREVIEW="$SCRIPT_DIR/theme_preview.py"
# Every --check runs in one python3 (theme_check_batch.py calls the same main()):
# a python3 start per fixture made this suite take 4.5-7.7 s on macOS CI runners.
BATCH="$SCRIPT_DIR/theme_check_batch.py"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

# Phase 1 queues every check (headings included, to keep the output order);
# phase 2 runs them all in one interpreter; phase 3 judges them in order.
plan=() # entries: "H<heading>" or "A<mode>|<label>|<index>"
specs=()
n=0
heading() { plan+=("H$1"); }
# queue <spec> -> sets $idx
queue() { specs+=("$1"); idx=$n; n=$((n + 1)); }

# assert <expect-pass|expect-fail> <label> <json-body>
assert() {
	local idx
	printf '%s' "$3" >"$TMP/f$n.json"
	queue "$TMP/f$n.json"
	plan+=("A$1|$2|$idx")
}

# judge <mode> <label> <index>
judge() {
	local mode="$1" label="$2" i="$3" out rc
	rc=
	read -r rc <"$TMP/r/$i.rc" 2>/dev/null
	[[ "$rc" =~ ^[0-9]+$ ]] || rc=1 # no result file = the batch crashed: treat as a failure
	if { [[ "$mode" == "expect-pass" && $rc -eq 0 ]]; } ||
		{ [[ "$mode" == "expect-fail" && $rc -ne 0 ]]; }; then
		echo "  ✓ $label"
		pass=$((pass + 1))
	else
		echo "  ✗ $label (exit=$rc, expected $mode)"
		sed 's/^/      /' "$TMP/r/$i.out" 2>/dev/null
		fail=$((fail + 1))
	fi
}

heading "the shipped theme"
queue @shipped
plan+=("S$idx")

heading ""
heading "silent-drop guards (the whole point of --check)"
assert expect-fail "unknown key (typo) is caught" \
	'{"name":"T","base":"dark","overrides":{"autoAccpet":"#cba6f7"}}'
assert expect-fail "hex without # is caught" \
	'{"name":"T","base":"dark","overrides":{"text":"cdd6f4"}}'
assert expect-fail "CSS color name is caught" \
	'{"name":"T","base":"dark","overrides":{"error":"rebeccapurple"}}'
assert expect-fail "invalid base is caught" \
	'{"name":"T","base":"mocha","overrides":{"text":"#cdd6f4"}}'
assert expect-fail "malformed JSON is caught" \
	'{"name":"T","base":"dark",}'
assert expect-fail "non-object overrides is caught" \
	'{"name":"T","base":"dark","overrides":[1,2]}'
assert expect-fail "non-string color is caught" \
	'{"name":"T","base":"dark","overrides":{"text":123}}'

heading ""
heading "ansi: is a MEMBERSHIP test (Kpg.has), not a prefix check"
# Regression: a bare ^ansi: prefix regex green-lit these, but the loader drops
# them — --check would have certified a theme that renders wrong.
assert expect-fail "ansi:orange is not one of the 16 names" \
	'{"name":"T","base":"dark","overrides":{"claude":"ansi:orange"}}'
assert expect-fail "ansi:notacolor is caught" \
	'{"name":"T","base":"dark","overrides":{"text":"ansi:notacolor"}}'
assert expect-fail "bare ansi: is caught" \
	'{"name":"T","base":"dark","overrides":{"text":"ansi:"}}'
assert expect-pass "ansi:magenta is valid" \
	'{"name":"T","base":"dark","overrides":{"bashBorder":"ansi:magenta"}}'
assert expect-pass "ansi:magentaBright is valid" \
	'{"name":"T","base":"dark","overrides":{"bashBorder":"ansi:magentaBright"}}'

heading ""
heading "accepted color formats (JOe)"
assert expect-pass "#rrggbb" '{"name":"T","base":"dark","overrides":{"text":"#cdd6f4"}}'
assert expect-pass "#rgb"    '{"name":"T","base":"dark","overrides":{"text":"#abc"}}'
assert expect-pass "rgb(r,g,b)" '{"name":"T","base":"dark","overrides":{"text":"rgb(205,214,244)"}}'
assert expect-pass "rgb with spaces" '{"name":"T","base":"dark","overrides":{"text":"rgb(205, 214, 244)"}}'
assert expect-pass "ansi256(n)" '{"name":"T","base":"dark","overrides":{"text":"ansi256(140)"}}'
assert expect-fail "#rrggbbaa (4-byte hex) is rejected" \
	'{"name":"T","base":"dark","overrides":{"text":"#cdd6f4ff"}}'
# Python's `$` matches before a trailing newline; JS's does not. re.fullmatch fixes it.
assert expect-fail "trailing newline in a color is rejected" \
	'{"name":"T","base":"dark","overrides":{"text":"#cdd6f4\n"}}'

heading ""
heading "valid themes must PASS (advisory notes are not errors)"
assert expect-pass "a valid light theme" \
	'{"name":"L","base":"light","overrides":{"text":"#4c4f69"}}'
assert expect-pass "every valid base" \
	'{"name":"D","base":"dark-daltonized","overrides":{"text":"#cdd6f4"}}'
assert expect-pass "partial theme (overrides merge over base)" \
	'{"name":"P","base":"dark","overrides":{"claude":"#fab387"}}'
assert expect-pass "no overrides is valid (identical to base)" \
	'{"name":"E","base":"dark"}'
assert expect-pass "no base defaults to dark" \
	'{"name":"N","overrides":{"text":"#cdd6f4"}}'

mkdir -p "$TMP/r"
batch_out=$(python3 "$BATCH" "$TMP/r" "${specs[@]}" 2>&1) || {
	echo "theme_check_batch.py crashed:"
	echo "$batch_out" | sed 's/^/      /'
}

for p in "${plan[@]}"; do
	case "$p" in
	H*) echo "${p#H}" ;;
	S*)
		i=${p#S}
		rc=
		read -r rc <"$TMP/r/$i.rc" 2>/dev/null
		if [[ "$rc" == 0 ]]; then
			echo "  ✓ every theme in configs/claude/themes passes --check"
			pass=$((pass + 1))
		else
			echo "  ✗ a shipped theme FAILS --check"
			sed 's/^/      /' "$TMP/r/$i.out" 2>/dev/null
			fail=$((fail + 1))
		fi
		;;
	A*)
		p=${p#A}
		mode=${p%%|*}
		p=${p#*|}
		judge "$mode" "${p%|*}" "${p##*|}"
		;;
	esac
done

echo
if [[ $fail -eq 0 ]]; then
	echo "All $pass tests passed"
	exit 0
fi
echo "$fail of $((pass + fail)) tests FAILED"
exit 1
