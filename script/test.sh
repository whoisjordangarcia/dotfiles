#!/bin/bash
# test.sh — run every *_test.sh in the repo (or those whose path matches $1).
#
#   script/test.sh            all suites
#   script/test.sh brave      only paths containing "brave"
#   script/test.sh --staged   only the suites that cover the staged files (the pre-commit hook)
#
# Suites run in parallel (one per CPU; DOT_TEST_JOBS overrides), each as its own
# process from the repo root, and are reported in a stable order. Output is shown
# only when a suite fails. A suite that exits 77 is reported as skipped (wrong
# OS/hardware). A suite slower than DOT_TEST_BUDGET_MS (default 1000 ms) fails:
# unit tests must stay fast enough to run on every commit, so a slow suite is a
# bug to fix (poll faster, use a smaller fixture, split it), not a budget to raise.
# Parallel runs share the CPU, so a passing suite over budget is re-timed alone
# before it fails: the budget measures the suite, not the machine's load. A suite
# still running after DOT_TEST_TIMEOUT seconds (default 60) is killed and fails, so a
# hung helper (the warm-python test servers) can never stall a commit.
# Exits non-zero if any suite failed.
set -uo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." &>/dev/null && pwd)
cd "$ROOT"
source script/common/log.sh

filter="${1:-}"
staged=""
if [[ "$filter" == --staged ]]; then
	staged=1
	filter=""
fi
budget_ms=${DOT_TEST_BUDGET_MS:-1000}
jobs=${DOT_TEST_JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}
results=$(mktemp -d)
trap 'rm -rf "$results"' EXIT

now_ms() {
	local t
	t=$(date +%s%N)
	# BSD date has no %N; fall back to whole seconds there.
	[[ "$t" == *N ]] && t=$(($(date +%s) * 1000000000))
	echo $((t / 1000000))
}

# GNU timeout (Linux) or gtimeout (Homebrew coreutils on macOS); without either, suites run unbounded.
limit=()
for c in timeout gtimeout; do
	if command -v "$c" >/dev/null 2>&1; then
		limit=("$c" -k 5 "${DOT_TEST_TIMEOUT:-60}")
		break
	fi
done

run_one() {
	local t=$1 out=$2 start rc
	start=$(now_ms)
	${limit[@]+"${limit[@]}"} bash "$t" </dev/null >"$out.log" 2>&1
	rc=$?
	# 124: timeout's "timed out"; 137: killed after the grace period
	if [[ ${#limit[@]} -gt 0 && ( $rc -eq 124 || $rc -eq 137 ) ]]; then
		echo "timed out after ${DOT_TEST_TIMEOUT:-60}s (killed)" >>"$out.log"
	fi
	echo "$rc $(($(now_ms) - start))" >"$out.rc"
}

suites=()
while IFS= read -r t; do
	[[ -z "$filter" || "$t" == *"$filter"* ]] && suites+=("$t")
done < <(git ls-files '*_test.sh')

# --staged: keep a suite when it changed, a changed file sits in its directory (or below), or the suite's
# source names a changed file. Shared plumbing changes run everything. Over-selecting is the safe side:
# CI runs every suite on the PR anyway.
if [[ -n "$staged" ]]; then
	changed=()
	# The pre-commit hook passes the list it read from git's (possibly temporary) index.
	if [[ -n "${DOT_TEST_CHANGED+set}" ]]; then
		while IFS= read -r f; do [[ -n "$f" ]] && changed+=("$f"); done <<<"$DOT_TEST_CHANGED"
	else
		while IFS= read -r f; do changed+=("$f"); done < <(git diff --cached --name-only)
	fi
	all=""
	for f in ${changed[@]+"${changed[@]}"}; do
		case "$f" in
		script/test.sh | script/common/* | bin/dot | .githooks/* | .github/*) all=1 ;;
		esac
	done
	if [[ -z "$all" ]]; then
		picked=()
		for t in ${suites[@]+"${suites[@]}"}; do
			dir=${t%/*}
			for f in ${changed[@]+"${changed[@]}"}; do
				base=${f##*/}
				if [[ "$f" == "$t" || "$f" == "$dir"/* ]] || grep -qF -- "$base" "$t" 2>/dev/null; then
					picked+=("$t")
					break
				fi
			done
		done
		suites=(${picked[@]+"${picked[@]}"})
		if [[ ${#suites[@]} -eq 0 ]]; then
			success "no suite covers the staged changes (${#changed[@]} files); CI runs them all"
			exit 0
		fi
		echo "  ${#suites[@]} of $(git ls-files '*_test.sh' | wc -l | tr -d ' ') suites cover the staged changes"
	fi
fi

if [[ ${#suites[@]} -eq 0 ]]; then
	fail "no suite matches '$filter'"
	exit 1
fi

# At most $jobs at once: when full, wait for the oldest (wait -n needs bash 4.3; macOS ships 3.2).
pids=()
for i in "${!suites[@]}"; do
	if [[ ${#pids[@]} -ge $jobs ]]; then
		wait "${pids[0]}"
		pids=("${pids[@]:1}")
	fi
	run_one "${suites[$i]}" "$results/$i" &
	pids+=($!)
done
wait

passed=0
skipped=0
failed=()
for i in "${!suites[@]}"; do
	t=${suites[$i]}
	read -r rc ms <"$results/$i.rc"
	out=$(cat "$results/$i.log")
	if [[ $rc -eq 77 ]]; then
		printf '  \033[0;33m-\033[0m %s (skipped: %s)\n' "$t" "$(tail -1 <<<"$out")"
		skipped=$((skipped + 1))
	elif [[ $rc -ne 0 ]]; then
		printf '  \033[0;31m✗\033[0m %s (%sms)\n' "$t" "$ms"
		printf '%s\n' "$out" | sed 's/^/      /'
		failed+=("$t")
	elif ((ms > budget_ms)) && { run_one "$t" "$results/solo"; read -r rc ms <"$results/solo.rc"; ((rc != 0 || ms > budget_ms)); }; then
		printf '  \033[0;31m✗\033[0m %s (%sms alone, over the %sms budget: make it faster)\n' "$t" "$ms" "$budget_ms"
		failed+=("$t")
	else
		printf '  \033[0;32m✓\033[0m %s (%sms)\n' "$t" "$ms"
		passed=$((passed + 1))
	fi
done

echo ""
if [[ ${#failed[@]} -eq 0 ]]; then
	success "$passed suites passed, $skipped skipped"
else
	fail "${#failed[@]} failed, $passed passed, $skipped skipped: ${failed[*]}"
fi
