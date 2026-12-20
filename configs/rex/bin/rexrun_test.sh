#!/usr/bin/env bash
# Tests for rexrun and show-report: run bookkeeping, inbox writes, sidecars, wait, send and prune. A stub `rex`
# records what would be sent; no Rex server and never the real ~/.rex-main.
set -uo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
RR="$HERE/rexrun"
SR="$HERE/show-report"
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
mkdir -p "$T/bin" "$T/home" "$T/home/runs/demo/workers"
cat >"$T/bin/rex" <<'SH'
#!/bin/sh
echo "$*" >>"$REX_LOG"
case "$*" in
"ls --json") echo '{"sessions":[{"session_id":"session:a"},{"session_id":"session:b"}]}' ;;
"whoami --json") echo '{"session_id":"session:a"}' ;;
"window ls -s session:a --json") echo '{"windows":[{"layers":[{"blocks":[{"block_id":"block:main"},{"block_id":"block:inbox"}]}]}]}' ;;
"window ls -s session:b --json") echo '{"windows":[{"layers":[{"blocks":[{"block_id":"block:moved"}]}]}]}' ;;
"block ls -s session:a --json") echo '{"blocks":[{"block_id":"block:main","label":"shell"},{"block_id":"block:inbox","label":"rexinbox"}]}' ;;
"send -b block:moved "*) exit 1 ;;
"split "*|"block close "*)
	# a block outside the caller's session (session:a is the stub's own) is only found with -s
	case "$*" in *"-b block:inbox"*|*"close block:tb"*) case "$*" in *"-s session:a"*) ;; *) echo "Error: block target not found" >&2; exit 3 ;; esac ;; esac
	[ -n "${REX_FAIL_SPLIT:-}" ] && { echo "boom" >&2; exit 1; } ;;
esac
exit 0
SH
cat >"$T/bin/terminal-browser" <<'SH'
#!/bin/sh
echo "tb $*" >>"$REX_LOG"
case "$*" in
"ls --all --json") echo "${TB_LS:-{\"browsers\":[]\}}" ;;
*reload) exit "${TB_RELOAD_EXIT:-0}" ;;
esac
SH
chmod +x "$T/bin/rex" "$T/bin/terminal-browser"
export PATH="$T/bin:$PATH" REXRUN_HOME="$T/home" REX_LOG="$T/rex.log"
export REX_MAIN_RUN="$T/home/runs/demo" REX_MAIN_BLOCK=block:main REX_ORCH_BLOCK=block:orch
: >"$REX_LOG"
INBOX="$T/home/inbox.md"

# A fork server runs rexrun/show-report: python3 starts once with their imports loaded, and each call forks it and
# runs the script's code as __main__ with this shell's cwd, argv and exported env (a fresh launch costs ~25 ms of
# interpreter start-up, ~40 times over). The first call below still execs "$RR" itself, so the shebang path is covered.
cat >"$T/forkserver.py" <<'PY'
import fcntl, json, os, re, subprocess, sys, time, contextlib, pathlib  # what rexrun/show-report import
T = sys.argv[1]
code_of = {}
with open(f"{T}/req") as req, open(f"{T}/resp", "w") as resp:
    for _ in req:
        with open(f"{T}/rq", "rb") as f:
            parts = [p.decode("utf-8", "surrogateescape") for p in f.read().split(b"\0")[:-1]]
        cwd, argc = parts[0], int(parts[1])
        argv, env = parts[2:2 + argc], dict(p.split("=", 1) for p in parts[2 + argc:])
        if argv[0] not in code_of:  # compiled here, in the parent, so later forks reuse it
            with open(argv[0]) as f:
                code_of[argv[0]] = compile(f.read(), argv[0], "exec")
        pid = os.fork()
        if pid == 0:
            rc = 0
            try:
                os.chdir(cwd)
                os.environ.clear()
                os.environ.update(env)
                time.tzset()
                sys.argv = argv
                sys.stdout = open(f"{T}/o", "w")
                sys.stderr = open(f"{T}/e", "w")
                exec(code_of[argv[0]], {"__name__": "__main__", "__file__": argv[0]})
            except SystemExit as e:
                if isinstance(e.code, str):
                    print(e.code, file=sys.stderr)
                rc = 1 if isinstance(e.code, str) else (e.code or 0)
            except BaseException:
                import traceback
                traceback.print_exc()
                rc = 1
            sys.stdout.flush()
            sys.stderr.flush()
            os._exit(rc)
        _, status = os.waitpid(pid, 0)
        resp.write(f"{os.waitstatus_to_exitcode(status)}\n")
        resp.flush()
PY
mkfifo "$T/req" "$T/resp"
python3 "$T/forkserver.py" "$T" &
exec 3>"$T/req" 4<"$T/resp"
# py SCRIPT ARGS...: run SCRIPT in the fork server; same stdout, stderr and exit code as running it directly.
py() {
	local n out err code
	{
		printf '%s\0' "$PWD" "$#" "$@"
		for n in $(compgen -e); do printf '%s=%s\0' "$n" "${!n}"; done
	} >"$T/rq"
	echo >&3
	read -r code <&4
	IFS= read -r -d '' out <"$T/o"
	IFS= read -r -d '' err <"$T/e"
	printf '%s' "$out"
	printf '%s' "$err" >&2
	return "$code"
}
rr() { py "$RR" "$@"; }
sr() { py "$SR" "$@"; }

# --- status -----------------------------------------------------------------------
"$RR" status "running · 1/3 done"
check "status: phase, then a local minute stamp" "1" "$(grep -cE '^running · 1/3 done · [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$' "$REX_MAIN_RUN/status.md")"
rr status "planning"
check "status overwrites, one line" "1" "$(wc -l <"$REX_MAIN_RUN/status.md" | tr -d ' ')"

# --- ask ----------------------------------------------------------------------------
rr ask 1 "approve the merge" >/dev/null
check "ask appends a dated inbox line" "1" "$(grep -cE '^- \[ \] demo-1 · demo · approve the merge · @[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$' "$INBOX")"
check "ask pings main once" "1" "$(grep -c '^send -b block:main \[inbox\] demo: new action demo-1$' "$REX_LOG")"
check "ask presses Enter after the ping" "1" "$(grep -c '^send-key -b block:main enter$' "$REX_LOG")"
out=$(rr ask 1 "approve the merge")
check "ask dedups: no second line" "1" "$(grep -c ' demo-1 · ' "$INBOX")"
check "ask dedups: no second ping" "1" "$(grep -c 'new action demo-1' "$REX_LOG")"
check "ask says it was already asked" "demo-1 already asked" "$out"
check "no options, no sidecar" "no" "$([ -e "$T/home/questions/demo-1.json" ] && echo yes || echo no)"
rr ask 2 "which train?" --ticket NES-1 --title "Wallet pass" --pr 55 --option "release/2.58.0" --option "release/2.57.0" --recommended 0 --multi >/dev/null
check "sidecar: options, ticket, pr, recommended, multi" "NES-1|55|release/2.57.0|0|True" \
	"$(printf '%s\n' "import json;d=json.load(open('$T/home/questions/demo-2.json'));print('|'.join(map(str,[d['ticket'],d['pr'],d['options'][1],d['recommended'],d['multiSelect']])))" >"$T/sidecar.py"; py "$T/sidecar.py")"
# a line a raw `>>` appender wrote between two rexrun calls survives a resolve
echo "- [ ] other-1 · other · raw appender" >>"$INBOX"
rr ask 3 "after raw" >/dev/null
check "ask keeps lines it did not write" "1" "$(grep -c '^- \[ \] other-1 · other · raw appender$' "$INBOX")"

# --- resolve ------------------------------------------------------------------------
rr resolve demo-2 "(a) release/2.58.0" >/dev/null
check "resolve ticks the line and records the answer" "1" "$(grep -c '^- \[x\] demo-2 · .* → (a) release/2.58.0$' "$INBOX")"
check "resolve deletes the sidecar" "no" "$([ -e "$T/home/questions/demo-2.json" ] && echo yes || echo no)"
check "resolve leaves other lines open" "3" "$(grep -c '^- \[ \] ' "$INBOX")"
check "resolve of an unknown id fails" "1" "$(rr resolve nope-9 x >/dev/null 2>&1; echo $?)"
check "resolve of a ticked id fails" "1" "$(rr resolve demo-2 x >/dev/null 2>&1; echo $?)"

# --- handoff ------------------------------------------------------------------------
rr handoff "orch:ship" "runs/ship/brief.md"
check "handoff is a run state" "1" "$(grep -cE '^handed off → orch:ship \(runs/ship/brief.md\) · ' "$REX_MAIN_RUN/status.md")"

# --- done ---------------------------------------------------------------------------
check "done needs a summary" "1" "$(rr done >/dev/null 2>&1; echo $?)"
check "a failed done does not ping" "0" "$(grep -c '\[done\]' "$REX_LOG")"
echo "shipped" >"$REX_MAIN_RUN/summary.md"
echo '{}' >"$T/home/questions/demo-9.json"
echo "- [x] demo-9 · demo · old" >>"$INBOX"
echo '{}' >"$T/home/questions/other-7.json"
echo "- [x] other-7 · other · old" >>"$INBOX"
out=$(rr done)
check "done sets status done" "1" "$(grep -cE '^done · ' "$REX_MAIN_RUN/status.md")"
check "done pings main" "1" "$(grep -c '^send -b block:main \[done\] demo$' "$REX_LOG")"
check "done removes this slug's ticked sidecars" "no" "$([ -e "$T/home/questions/demo-9.json" ] && echo yes || echo no)"
check "done leaves other slugs' sidecars" "yes" "$([ -e "$T/home/questions/other-7.json" ] && echo yes || echo no)"
check "done lists this run's open lines and leaves them open" "2" "$(printf '%s\n' "$out" | grep -c '^  - \[ \] demo-')"
check "done leaves open items open" "2" "$(grep -c '^- \[ \] demo-' "$INBOX")"

# --- prune --------------------------------------------------------------------------
echo '{}' >"$T/home/questions/demo-1.json"   # open line: kept
echo '{}' >"$T/home/questions/ghost-1.json"  # no line: stale
echo '{}' >"$T/home/questions/demo-2.json"   # ticked line: stale
out=$(rr prune --dry-run)
check "prune --dry-run deletes nothing" "yes yes" "$([ -e "$T/home/questions/ghost-1.json" ] && echo yes) $([ -e "$T/home/questions/demo-2.json" ] && echo yes)"
check "prune --dry-run lists the stale files" "3" "$(printf '%s\n' "$out" | grep -c '^would delete ')"
rr prune >/dev/null
check "prune removes ticked and missing" "no no" "$([ -e "$T/home/questions/ghost-1.json" ] && echo yes || echo no) $([ -e "$T/home/questions/demo-2.json" ] && echo yes || echo no)"
check "prune keeps an open item's sidecar" "yes" "$([ -e "$T/home/questions/demo-1.json" ] && echo yes || echo no)"

# --- wait ---------------------------------------------------------------------------
export REXRUN_POLL_SECS=0.005 # poll fast: wait's timeouts below are a few ms
check "wait times out with 124" "124" "$(rr wait --timeout 0.02 >/dev/null; echo $?)"
echo "STATUS: done" >"$REX_MAIN_RUN/workers/a.md"
out=$(rr wait --timeout 5)
check "wait prints the new file and its first line" "$REX_MAIN_RUN/workers/a.md: STATUS: done" "$out"
check "wait does not repeat what it reported" "124" "$(rr wait --timeout 0.02 >/dev/null; echo $?)"
# the write usually lands while wait polls; if it lands first, wait still reports it (it compares to what it saw)
( sleep 0.02; echo "STATUS: blocked" >"$REX_MAIN_RUN/workers/a.md" ) &
writer=$!
out=$(rr wait --timeout 8)
wait "$writer"
check "wait wakes on a changed file" "$REX_MAIN_RUN/workers/a.md: STATUS: blocked" "$out"
echo "STATUS: failed" >"$REX_MAIN_RUN/workers/b.md"   # written between two waits
check "wait reports a write that landed between calls" "$REX_MAIN_RUN/workers/b.md: STATUS: failed" "$(rr wait --timeout 5)"

# --- send ---------------------------------------------------------------------------
: >"$REX_LOG"
rr send --orch "short note" >/dev/null
check "short text is sent as is" "send -b block:orch short note" "$(sed -n 1p "$REX_LOG")"
check "short text is followed by Enter" "send-key -b block:orch enter" "$(sed -n 2p "$REX_LOG")"
: >"$REX_LOG"
long=$(printf 'word %.0s' {1..80}); long=${long% }
rr send --orch "$long" >/dev/null
check "long text becomes a file pointer" "send -b block:orch read $REX_MAIN_RUN/msgs/1.md" "$(sed -n 1p "$REX_LOG")"
check "the file holds the whole text" "$long" "$(cat "$REX_MAIN_RUN/msgs/1.md")"
: >"$REX_LOG"
rr send --orch $'two\nlines' >/dev/null
check "multi-line text is a pointer too, next number" "send -b block:orch read $REX_MAIN_RUN/msgs/2.md" "$(sed -n 1p "$REX_LOG")"
: >"$REX_LOG"
rr send -b block:moved "hi" >/dev/null 2>&1
check "a block not found where it is is looked up in other sessions" "send -b block:moved hi|ls --json|window ls -s session:a --json|window ls -s session:b --json|send -s session:b -b block:moved hi|send-key -s session:b -b block:moved enter" "$(paste -sd'|' "$REX_LOG")"

: >"$REX_LOG"
(unset REX_MAIN_RUN; rr send -w "◆ demo" "resolved demo-1: yes" >/dev/null)
check "send by window label (main's route to an orchestrator)" "send -w ◆ demo resolved demo-1: yes|send-key -w ◆ demo enter" "$(paste -sd'|' "$REX_LOG")"

# --- show-report --------------------------------------------------------------------
echo '<h1>r</h1>' >"$T/r.html"
: >"$REX_LOG"
out=$(sr "$T/r.html" --dry-run)
check "show-report finds the rexinbox block and splits below it" "session session:a; rexinbox block block:inbox; anchor block:inbox (below)
would run: rex split -s session:a --split below --focus=false -b block:inbox -- terminal-browser open $T/r.html" "$out"
out=$(TB_LS="{\"browsers\":[{\"key\":\"k1\",\"pane\":{\"tab\":\"window:w\",\"pane\":\"block:tb\"},\"tabs\":[{\"url\":\"file://$T/r.html\"}]}]}" sr "$T/r.html" --dry-run | tail -1)
check "an open browser on the file is reloaded, not duplicated" "would run: terminal-browser action --browser k1 -- reload" "$out"
: >"$REX_LOG"
TB_RELOAD_EXIT=1 TB_LS="{\"browsers\":[{\"key\":\"k1\",\"pane\":{\"tab\":\"window:w\",\"pane\":\"block:tb\"},\"tabs\":[{\"url\":\"file://$T/r.html\"}]}]}" sr "$T/r.html" >/dev/null 2>&1
check "a failed reload closes that pane and reopens below rexinbox" "block close -s session:a block:tb|split -s session:a --split below --focus=false -b block:inbox -- terminal-browser open $T/r.html" "$(grep -E '^(block close|split)' "$REX_LOG" | paste -sd'|' -)"
check "a rex split that fails is reported and exits non-zero" "1|boom" "$(REX_FAIL_SPLIT=1 sr "$T/r.html" 2>&1 >/dev/null | grep -o 'boom' | head -1 | sed 's/^/1|/')"
REX_FAIL_SPLIT=1 sr "$T/r.html" >/dev/null 2>&1; check "show-report exits non-zero when the split fails" "1" "$?"
check "the rexinbox block is never closed or moved" "0" "$(grep -cE '^block (close|move) block:inbox|^move' "$REX_LOG")"

echo
if [ "$FAIL" -eq 0 ]; then
	echo "All $PASS tests passed"
else
	echo "$FAIL of $((PASS + FAIL)) tests failed"
	exit 1
fi
