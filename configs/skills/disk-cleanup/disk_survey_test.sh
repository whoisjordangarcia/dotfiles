#!/usr/bin/env bash
# Regression test for disk-survey — drives it against a fixture tree, never the real disk.
#
# What must never break:
#   - it is READ-ONLY (nothing in the fixture may be removed or changed),
#   - a candidate with a symlink pointing into it, or a process running inside it, is never labelled safe,
#   - a build dir that is not git-ignored is not labelled safe.
#
# Running processes are mocked: stub `lsof` and `ps` on PATH report a process whose cwd is inside busy/ and one
# whose command line runs from ~/.cache/livecache, so no real background process (and no settle wait) is needed.
#
# Run: bash configs/skills/disk-cleanup/disk_survey_test.sh
set -uo pipefail

DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
SUT="$DIR/disk-survey"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
pass=0 fail=0

check() { # check <description> <exit-code>
	if [ "$2" -eq 0 ]; then
		printf '  \033[32m✓\033[0m %s\n' "$1"
		pass=$((pass + 1))
	else
		printf '  \033[31m✗\033[0m %s\n' "$1"
		fail=$((fail + 1))
	fi
}

if ! command -v python3 >/dev/null 2>&1; then
	echo "python3 missing: skipped"
	exit 77
fi

mkfile() { # mkfile <path> <kilobytes>: real blocks (du must see them), written in the background; callers wait
	{ mkdir -p "${1%/*}" && dd if=/dev/zero of="$1" bs=1024 count="$2" 2>/dev/null; } &
}

git_init() { git -C "$1" init -q 2>/dev/null & } # parallel; joined by the wait below

# --- fixture ---------------------------------------------------------------
ROOT="$TMP/dev"
HOME_FIX="$TMP/home"
mkdir -p "$ROOT" "$HOME_FIX"

# 1. a clean cargo project: ignored target, nothing pointing into it  -> safe
mkdir -p "$ROOT/clean"
printf '[package]\nname="clean"\n' >"$ROOT/clean/Cargo.toml"
printf 'target\n' >"$ROOT/clean/.gitignore"
git_init "$ROOT/clean"
mkfile "$ROOT/clean/target/debug/big.bin" 4096

# 2. a cargo project whose target has a symlink pointing into it          -> caution
mkdir -p "$ROOT/linked"
printf '[package]\nname="linked"\n' >"$ROOT/linked/Cargo.toml"
printf 'target\n' >"$ROOT/linked/.gitignore"
git_init "$ROOT/linked"
mkfile "$ROOT/linked/target/keep/data.bin" 3072
mkdir -p "$ROOT/consumer"
ln -s "$ROOT/linked/target/keep" "$ROOT/consumer/dep"

# 3. a cargo project whose target is NOT git-ignored                       -> caution
mkdir -p "$ROOT/unignored"
printf '[package]\nname="unignored"\n' >"$ROOT/unignored/Cargo.toml"
git_init "$ROOT/unignored"
mkfile "$ROOT/unignored/target/x.bin" 2048

# 4. a node project, ignored node_modules                                   -> safe
mkdir -p "$ROOT/web"
printf '{"name":"web"}\n' >"$ROOT/web/package.json"
printf 'node_modules\n' >"$ROOT/web/.gitignore"
git_init "$ROOT/web"
mkfile "$ROOT/web/node_modules/pkg/index.js" 1024

# 5. a SwiftPM project, ignored .build                                      -> safe
mkdir -p "$ROOT/app"
printf '// swift-tools-version:5.9\n' >"$ROOT/app/Package.swift"
printf '.build\n' >"$ROOT/app/.gitignore"
git_init "$ROOT/app"
mkfile "$ROOT/app/.build/debug/obj.o" 1536

# 6. a project with a process running inside it                             -> caution
mkdir -p "$ROOT/busy"
printf '[package]\nname="busy"\n' >"$ROOT/busy/Cargo.toml"
printf 'target\n' >"$ROOT/busy/.gitignore"
git_init "$ROOT/busy"
mkfile "$ROOT/busy/target/debug/b.bin" 1024

# 6b. an Xcode project: build dirs have no marker file of their own, the .xcodeproj next to them is the marker
mkdir -p "$ROOT/xcapp/App.xcodeproj"
printf 'build-sim\nbuild\n' >"$ROOT/xcapp/.gitignore"
git_init "$ROOT/xcapp"
mkfile "$ROOT/xcapp/build-sim/Products/app.bin" 2048
mkfile "$ROOT/xcapp/Sources/keep.swift" 64 # real source next to it: never listed

# 6c. a cache that a process RUNS FROM (its command line names a path inside it) while its cwd is elsewhere
mkdir -p "$TMP/home/.cache/livecache"
printf '#!/bin/sh\nsleep 120\n' >"$TMP/home/.cache/livecache/run.sh"
mkfile "$TMP/home/.cache/livecache/blob" 2048

# 7. a vendored dir that must never be listed
mkfile "$ROOT/clean/vendor/ghostty/src.txt" 2048

# 8. user-level caches in the fake home
mkfile "$HOME_FIX/.cargo/registry/cache/crate.crate" 2048
mkfile "$HOME_FIX/.cache/zig/blob" 1024
mkfile "$HOME_FIX/.cache/uv/wheels/w.whl" 2048        # not in the explicit list: found by the generic ~/.cache scan
mkfile "$HOME_FIX/Library/Caches/SomeApp/blob" 1024  # generic ~/Library/Caches scan

# Mocked process table: lsof (cwd of each process) and ps (command lines). The SUT runs these exact commands.
STUB="$TMP/stub"
mkdir -p "$STUB"
cat >"$STUB/lsof" <<EOF
#!/bin/sh
[ "\$*" = "-a -d cwd -Fpcn" ] || { echo "unexpected lsof args: \$*" >&2; exit 2; }
printf 'p1\ncinit\nn/\n'
printf 'p4241\ncsleep\nn%s\n' "$ROOT/busy"
printf 'p4242\ncsh\nn/\n'
EOF
cat >"$STUB/ps" <<EOF
#!/bin/sh
[ "\$*" = "-axo pid=,command=" ] || { echo "unexpected ps args: \$*" >&2; exit 2; }
printf '    1 /sbin/init\n'
printf ' 4241 sleep 120\n'
printf ' 4242 sh %s\n' "$HOME_FIX/.cache/livecache/run.sh"
EOF
chmod +x "$STUB/lsof" "$STUB/ps"
wait # the git inits and mkfiles

before=$(($(find "$TMP" -type f -o -type l | wc -l)))

# --- the tests -------------------------------------------------------------
echo "disk-survey"

OUT=$(mktemp -d) # SUT output lives outside $TMP so the READ-ONLY file count only sees the fixture
trap 'rm -rf "$TMP" "$OUT"' EXIT
sut() { PATH="$STUB:$PATH" DISK_SURVEY_HOME="$HOME_FIX" DISK_SURVEY_TMP="$TMP/none" python3 "$SUT" --min-kb 0 --root "$ROOT" "$@" 2>/dev/null; }
# the three read-only runs are independent: run them side by side
sut --json >"$OUT/json" &
json_pid=$!
sut >"$OUT/text" &
text_pid=$!
sut --live --count 2 --interval 0 >"$OUT/live" &
live_pid=$!
wait "$json_pid"
rc=$?
wait "$text_pid" "$live_pid"
JSON=$(cat "$OUT/json")
check "runs and exits 0" "$rc"

# live mode must notice a deletion made between frames: remove a target in the first interval.
# Started now (the runs above are done with the fixture) so it overlaps the parsing and checks below.
rm -rf "$ROOT/web/node_modules" # done before the run: it must show as absent, not crash
sut --live --count 1 --interval 0 >/dev/null &
gone_pid=$!

# parse the JSON once: one tab-separated row per candidate (path kind risk kb blockers), then "@check rc" lines
TABLE=$(printf '%s' "$JSON" | python3 -c '
import json, sys
cands = json.load(sys.stdin)["candidates"]
for c in cands:
    print("\t".join([c["path"], c["kind"], c["risk"], str(c["kb"]), ",".join(c["blockers"])]))
c = {x["path"].split("/home/")[-1]: x for x in cands}
ok = c.get(".cache/uv", {}).get("kind") == "user-cache" and c.get(".cache/uv", {}).get("risk") == "safe"
ok = ok and c.get("Library/Caches/SomeApp", {}).get("kind") == "user-cache"
print("@generic", 0 if ok else 1)
paths = [x["path"] for x in cands]
print("@nodup", 0 if len(paths) == len(set(paths)) and not any(p.endswith(".cache/zig") and sum(q.endswith(".cache/zig") for q in paths) > 1 for p in paths) else 1)
print("@usercache", 0 if any(p.endswith(".cargo/registry") for p in paths) and any(p.endswith(".cache/zig") for p in paths) else 1)
sizes = [x["kb"] for x in cands]
print("@ranked", 0 if sizes == sorted(sizes, reverse=True) else 1)
')

field() { # field <path-suffix> <key> -> value of that key for the first candidate whose path ends in the suffix
	local p k r kb bl
	while IFS=$'\t' read -r p k r kb bl; do
		case $p in
		*"$1")
			case $2 in kind) echo "$k" ;; risk) echo "$r" ;; kb) echo "$kb" ;; blockers) echo "$bl" ;; esac
			return
			;;
		esac
	done <<<"$TABLE"
}
pycheck() { # pycheck <name> -> exit code the parser computed for that check (1 if missing)
	local line
	while read -r line; do
		[ "${line% *}" = "@$1" ] && return "${line##* }"
	done <<<"$TABLE"
	return 1
}

[ "$(field clean/target risk)" = "safe" ]
check "a clean ignored cargo target is safe" $?

[ "$(field clean/target kind)" = "cargo-target" ]
check "cargo target is recognised by its Cargo.toml" $?

sz=$(field clean/target kb)
[ "${sz:-0}" -ge 4000 ]
check "size is measured (>= 4000 KB for a 4 MB file)" $?

[ "$(field linked/target risk)" = "caution" ]
check "a symlink pointing into the dir makes it caution" $?
field linked/target blockers | grep -q "symlink"
check "the blocker names the symlink" $?
field linked/target blockers | grep -q "consumer/dep"
check "the blocker names where the symlink lives" $?

[ "$(field unignored/target risk)" = "caution" ]
check "a build dir that is not git-ignored is caution" $?

[ "$(field web/node_modules risk)" = "safe" ]
check "an ignored node_modules next to package.json is safe" $?

[ "$(field app/.build kind)" = "swiftpm-build" ]
check "SwiftPM .build is recognised by Package.swift" $?

[ "$(field busy/target risk)" = "caution" ]
check "a running process inside the project makes it caution" $?
field busy/target blockers | grep -qi "process"
check "the blocker says a process is running there" $?

[ "$(field xcapp/build-sim kind)" = "xcode-build" ]
check "an Xcode project's build-sim dir is found via its .xcodeproj" $?
[ "$(field xcapp/build-sim risk)" = "safe" ]
check "an ignored Xcode build dir is safe" $?
printf '%s' "$JSON" | grep -q 'xcapp/Sources'
[ $? -ne 0 ]
check "source directories next to build dirs are never listed" $?

pycheck generic
check "unlisted caches under ~/.cache and ~/Library/Caches are found generically as user-cache" $?

pycheck nodup
check "a cache already in the explicit list is not listed twice" $?

[ "$(field .cache/livecache risk)" = "caution" ]
check "a cache that a running process executes from is caution, even with its cwd elsewhere" $?
field .cache/livecache blockers | grep -q "command line"
check "the blocker says a running command line references it" $?

printf '%s' "$JSON" | grep -q '/vendor'
[ $? -ne 0 ]
check "vendor/ directories are never listed" $?

pycheck usercache
check "user-level caches (cargo registry, zig cache) are found under DISK_SURVEY_HOME" $?

pycheck ranked
check "candidates are ranked largest first" $?

TEXT=$(cat "$OUT/text")
printf '%s' "$TEXT" | grep -q "reclaim:"
check "text output prints a reclaim command per candidate" $?
printf '%s' "$TEXT" | grep -q "(not run)"
check "reclaim commands are labelled as not run" $?

LIVE=$(cat "$OUT/live")
printf '%s' "$LIVE" | grep -q "free"
check "live mode shows the free-space header" $?
[ "$(printf '%s' "$LIVE" | grep -c "free")" -ge 2 ]
check "live mode redraws (two frames with --count 2)" $?

wait "$gone_pid"
check "live mode survives a candidate that disappeared" $?
mkfile "$ROOT/web/node_modules/pkg/index.js" 1024 # restore for the read-only count below
wait

after=$(($(find "$TMP" -type f -o -type l | wc -l)))
[ "$before" = "$after" ]
check "READ-ONLY: no fixture file or link was removed or added" $?

[ -e "$ROOT/clean/target/debug/big.bin" ] && [ -e "$ROOT/consumer/dep" ]
check "READ-ONLY: the safe candidate and the symlink still exist" $?

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
