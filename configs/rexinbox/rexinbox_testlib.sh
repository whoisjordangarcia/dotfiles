#!/usr/bin/env bash
# Tests for rexinbox: the SessionStart registry hook's merge rules, the data helper's registry writer,
# ticket matching and the nest-factory stage adapter. No Rex server, Linear or Claude needed.
set -uo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
HOOK="$HERE/../claude/hooks/rex-session-registry.sh"
PASS=0
FAIL=0
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

check() {
	if [ "$2" = "$3" ]; then
		printf '✓ %s\n' "$1"
		PASS=$((PASS + 1))
	else
		printf '✗ %s\n  expected: %q\n  actual:   %q\n' "$1" "$2" "$3"
		FAIL=$((FAIL + 1))
	fi
}

command -v python3 >/dev/null || { echo "python3 missing: skipped"; exit 77; }

# py: python3 for these suites, served by one warm interpreter (rexinbox_testpy.py) that forks a child per
# call, so ~30 runs don't each pay ~65 ms of interpreter start-up, imports and compiling rexinbox-data.
# Same forms the suites use: py - ARGS <<'EOF' (script on stdin) · py -c CODE ARGS (stdin is data) ·
# py FILE ARGS (stdin: /dev/null). Prefix assignments (FOO=x py ...) reach it: bash exports them to a
# function's environment. REXINBOX_TEST_FRESH_PY=1 runs a real python3 per call instead (to compare).
if [ -n "${REXINBOX_TEST_FRESH_PY:-}" ]; then
	py() { if [ "$1" = - ] || [ "$1" = -c ]; then python3 "$@"; else python3 "$@" </dev/null; fi; }
else
	mkfifo "$T/py.ctl"
	python3 "$HERE/rexinbox_testpy.py" "$T/py.ctl" </dev/null >/dev/null &
	PY_PID=$!
	trap 'kill "$PY_PID" 2>/dev/null; rm -rf "$T"' EXIT
	exec 8<>"$T/py.ctl"
	PY_N=0
	py() {
		local d v rc x
		# A request's files share a prefix named by this shell's pid and a counter: unique even for the two
		# ends of a pipe (subshells), with no mktemp. Bash 3.2 has no BASHPID; there it takes a mktemp.
		PY_N=$((PY_N + 1))
		if [ -n "${BASHPID:-}" ]; then d="$T/py.$BASHPID.$PY_N"; else d=$(mktemp -u "$T/py.XXXXXX") || return 1; fi
		mkfifo "$d.done" || return 1
		printf '%s\0' "$@" >"$d.argv"
		printf '%s' "$PWD" >"$d.cwd"
		for v in $(compgen -e); do printf '%s=%s\0' "$v" "${!v}"; done >"$d.env"
		# stdin (a heredoc script or piped data, never NUL) and the output are copied with builtins, not cat
		if [ "$1" = - ] || [ "$1" = -c ]; then IFS= read -r -d '' x; printf '%s' "$x" >"$d.stdin"; fi
		exec 9<>"$d.done"
		echo "$d" >&8
		if IFS= read -r -t 120 rc <&9; then
			exec 9<&-
			IFS= read -r -d '' x <"$d.out"
			printf '%s' "$x"
			return "$rc"
		fi
		exec 9<&-
		echo "py: no answer from rexinbox_testpy.py for: $*" >&2
		return 124
	}
fi

# bg FUNC: run a section that never calls py in a background subshell (beside the rest of the suite);
# finish prints its lines and adds its counts once it is done.
BG=""
bg() {
	(
		PASS=0 FAIL=0
		"$1"
		echo "$PASS $FAIL" >"$T/bg.$1.n"
	) >"$T/bg.$1.out" 2>&1 &
	BG="$BG $!:$1"
}

# Shared by the suites that source this file (split so they run in parallel under
# script/test.sh's per-suite time budget). Call finish at the end of each suite.
finish() {
	local j p f
	for j in $BG; do
		wait "${j%%:*}"
		cat "$T/bg.${j#*:}.out"
		if read -r p f <"$T/bg.${j#*:}.n"; then
			PASS=$((PASS + p)) FAIL=$((FAIL + f))
		else
			printf '✗ %s did not finish\n' "${j#*:}"
			FAIL=$((FAIL + 1))
		fi
	done
	if [ "$FAIL" -eq 0 ]; then
		echo "All $PASS tests passed"
	else
		echo "$FAIL of $((PASS + FAIL)) tests failed"
		exit 1
	fi

}
