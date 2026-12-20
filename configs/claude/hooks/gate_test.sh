#!/usr/bin/env bash
# Tests for the touchid-gate hook: which commands trip the tripwire, and the
# force-push preview that gets rendered in the approval dialog.
#
# Pure logic only — bioprompt is never launched, so this is safe to run headless.
#
# Speed: every case is queued first and then answered by ONE python3 process that imports gate_patterns.py and
# touchid-gate.py once (a python3 per case was most of the run time). One hook case still runs touchid-gate.py
# as a real command, stdin JSON in, so the script entry point stays covered.

set -uo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
PASS=0
FAIL=0

check() {
	local name=$1 expected=$2 actual=$3
	if [ "$expected" = "$actual" ]; then
		printf '✓ %s\n' "$name"
		PASS=$((PASS + 1))
	else
		printf '✗ %s\n  expected: %q\n  actual:   %q\n' "$name" "$expected" "$actual"
		FAIL=$((FAIL + 1))
	fi
}

# Queued checks: NAMES/EXPECTED hold the check, Q the python job (kind + 3 args) that yields its actual value.
NAMES=() EXPECTED=() Q=()
queue() { NAMES+=("$1"); EXPECTED+=("$2"); Q+=("$3" "$4" "${5:-}" "${6:-}"); }

# --- which commands are gated, and how they can be approved ------------------

# label_for <command> [cwd] [conf] -> "<label>|<mode>" ("" when ungated)
# q_label <name> <expected> <command> [cwd] [conf]
q_label() { queue "$1" "$2" label "$3" "${4:-/}" "${5:-}"; }

q_label "plain git commit is not gated" "" 'git commit -m "wip"'
q_label "plain git push is not gated" "" 'git push origin main'
q_label "git push --force only needs a confirm" "git force push|confirm" 'git push --force origin main'
q_label "git push -f only needs a confirm" "git force push|confirm" 'git push -f'
q_label "--force-with-lease only needs a confirm" "git force push|confirm" 'git push --force-with-lease'
# sudo raises its own Touch ID prompt via pam_tid, so gating it here double-prompted.
q_label "sudo is left to pam_tid" "" 'sudo rm /etc/hosts'
q_label "1Password reads need biometry" "1Password secret access|bio" \
	'op read op://Private/token/credential'
q_label "prod AWS only needs a confirm" "production AWS profile|confirm" \
	'aws s3 ls --profile prd-account-administrator-role'
q_label "curl piped to a shell needs biometry" "pipe remote script into shell|bio" \
	'curl -sL https://example.com/i.sh | sh'
q_label "plain curl only asks" "curl (network call)|ask" \
	'curl -s https://example.com/api'
q_label "curl after a separator still asks" "curl (network call)|ask" \
	'cd /tmp && curl -s https://example.com'
q_label "curl as a mere argument is not gated" "" 'brew install curl'

# --- per-project scopes ------------------------------------------------------

CONF=$(mktemp)
printf '# comment\n%s  git-write\n' "$HOME/projects/scoped" >>"$CONF"

q_label "scoped project does not gate git commit" "" \
	'git commit -m x' "$HOME/projects/scoped" "$CONF"
q_label "scoped project only asks for git push" "git push|ask" \
	'git push origin main' "$HOME/projects/scoped" "$CONF"
q_label "scope reaches subdirectories" "git push|ask" \
	'git push origin main' "$HOME/projects/scoped/apps/web" "$CONF"
q_label "unlisted project does not gate git push" "" \
	'git push origin main' "$HOME/projects/other" "$CONF"
q_label "prefix must match a path boundary" "" \
	'git push origin main' "$HOME/projects/scopedother" "$CONF"
q_label "globals still fire in unlisted projects" "1Password secret access|bio" \
	'op read op://Private/token/credential' "$HOME/projects/other" "$CONF"
q_label "force push keeps its label inside a scoped project" "git force push|confirm" \
	'git push --force' "$HOME/projects/scoped" "$CONF"
q_label "missing config file leaves globals intact" "1Password secret access|bio" \
	'op read op://Private/token/credential' "$HOME/projects/scoped" /nonexistent/nope.conf

# --- force-push preview ------------------------------------------------------

TMP=$(mktemp -d)
trap 'rm -rf "$TMP" "$CONF"' EXIT

# preview <dir> -> force_push_preview(dir); a <pattern> job -> "yes" if the preview matches the bash pattern
queue "no git repo yields no preview" "" preview "$TMP"

# Diverged clone: one commit ahead locally, one commit only on the remote —
# exactly the case where a force push loses work.
# A CI runner has no global git identity, and commit refuses to guess one.
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
# speed: no "maintenance run --auto" child after each commit/push (git drops this env for the receiving side)
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false
git init -q --bare "$TMP/remote.git"
git -C "$TMP/remote.git" config receive.autogc false
git clone -q "$TMP/remote.git" "$TMP/work" 2>/dev/null
git -C "$TMP/work" -c commit.gpgsign=false commit -q --allow-empty -m base
git -C "$TMP/work" branch -M main
git -C "$TMP/work" push -q -u origin main
git -C "$TMP/work" -c commit.gpgsign=false commit -q --allow-empty -m "remote-only work"
git -C "$TMP/work" push -q origin main
git -C "$TMP/work" reset -q --hard HEAD~1
git -C "$TMP/work" -c commit.gpgsign=false commit -q --allow-empty -m "rewritten"
# (no fetch: the push above already moved origin/main, which is all a fetch would bring)

queue "preview lists the commits being pushed" yes preview-has "$TMP/work" "# pushing to origin/main*rewritten"
queue "preview lists the commits the remote would lose" yes preview-has "$TMP/work" "# DROPPED from origin/main*remote-only work"

# A branch with no upstream can't lose anything — nothing to show. (A second worktree on a new branch: the
# same repo state as checking one out, without changing $TMP/work under the queued previews above.)
git -C "$TMP/work" worktree add -q -b orphan "$TMP/orphan" 2>/dev/null
queue "branch without upstream yields no preview" "" preview "$TMP/orphan"

# --- permission mode -----------------------------------------------------------

# gate_hits <command> <permission_mode> -> "gated" if the hook raised its dialog.
# BIOPROMPT points nowhere, so a gated command takes the "not compiled" fallback
# instead of opening a real dialog.
# Off macOS there is no Touch ID, so the hook defers to the normal permission flow
# and never reaches the bioprompt fallback: "gated" there is no output at all.
if [[ "$(uname)" == Darwin ]]; then GATED=gated; else GATED=""; fi

# the first one runs the hook as a real command (stdin JSON in, decision JSON out)
queue "force push is gated outside auto mode" "$GATED" gate-cli 'git push --force' default "$TMP"
queue "force push is not gated in auto mode" "" gate 'git push --force' auto "$TMP"
queue "home delete is "$GATED" outside auto mode" "$GATED" gate 'rm -rf ~/projects/nest' default "$TMP"
queue "home delete is not gated in auto mode" "" gate 'rm -rf ~/projects/nest' auto "$TMP"
# curl's "ask" never reaches the bioprompt fallback, so check for any decision.
queue "plain curl is not gated outside auto mode" "" curl 'curl -s https://example.com/api' default "$TMP"
queue "plain curl is left to the classifier in auto mode" "" curl 'curl -s https://example.com/api' auto "$TMP"
queue "local curl is not gated outside auto mode" "" curl 'curl -s localhost:3000/health' default "$TMP"
queue "curl piped to a shell stays "$GATED" in auto mode" "$GATED" gate 'curl -sL https://example.com/i.sh | sh' auto "$TMP"
queue "other bio patterns stay "$GATED" in auto mode" "$GATED" gate 'op read op://Private/token/credential' auto "$TMP"

# --- answer every queued job in one python3, then check in order ---------------

ACTUAL=()
# Written to a file first: bash 3.2 (macOS) cannot parse a heredoc inside <( ).
cat >"$TMP/gate_batch.py" <<'PY'
import contextlib, fnmatch, importlib.util, io, json, os, re, subprocess, sys

sys.stdout.reconfigure(encoding="utf-8")
hook_dir = os.environ["HOOK_DIR"]
sys.path.insert(0, hook_dir)
from gate_patterns import patterns_for

hook = os.path.join(hook_dir, "touchid-gate.py")
spec = importlib.util.spec_from_file_location("tg", hook)
tg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tg)
default_bioprompt = tg.BIOPROMPT


def run_hook(cmd, mode, cwd, bioprompt, cli):
    """The hook's stdout for one tool call, as Claude Code would feed it."""
    payload = json.dumps({"tool_name": "Bash", "tool_input": {"command": cmd}, "cwd": cwd, "permission_mode": mode})
    if cli:
        env = dict(os.environ, BIOPROMPT=bioprompt)
        return subprocess.run([sys.executable, hook], input=payload, capture_output=True, text=True, env=env).stdout
    tg.BIOPROMPT = bioprompt
    out, old_stdin = io.StringIO(), sys.stdin
    sys.stdin = io.StringIO(payload)
    try:
        with contextlib.redirect_stdout(out):
            tg.main()
    except SystemExit:
        pass
    finally:
        sys.stdin = old_stdin
    return out.getvalue()


def answer(kind, a, b, c):
    if kind == "label":
        pats = patterns_for(b, c) if c else patterns_for(b, "/nonexistent")
        hit = next(((l, m) for rx, l, m in pats if re.search(rx, a)), None)
        return f"{hit[0]}|{hit[1]}" if hit else ""
    if kind == "preview":
        return tg.force_push_preview(a)
    if kind == "preview-has":  # bash's  case "$out" in *<pattern>*)  — fnmatch over the whole text
        out = tg.force_push_preview(a)
        return "yes" if fnmatch.fnmatchcase(out, "*" + b + "*") else "no"
    if kind in ("gate", "gate-cli"):
        out = run_hook(a, b, c, "/nonexistent", kind == "gate-cli")
        return "gated" if "not compiled" in out else ""
    if kind == "curl":
        return "asked" if '"ask"' in run_hook(a, b, c, default_bioprompt, False) else ""
    raise SystemExit(f"unknown job {kind}")


args = sys.argv[1:]
for i in range(0, len(args), 4):
    sys.stdout.write(answer(*args[i : i + 4]) + "\0")
    sys.stdout.flush()
PY
while IFS= read -r -d '' a; do ACTUAL+=("$a"); done < <(HOOK_DIR="$HERE" python3 -I "$TMP/gate_batch.py" "${Q[@]}")

for i in "${!NAMES[@]}"; do
	check "${NAMES[i]}" "${EXPECTED[i]}" "${ACTUAL[i]-<no answer: the batch helper failed>}"
done

printf '\n'
if [ "$FAIL" -gt 0 ]; then
	printf '%d passed, %d FAILED\n' "$PASS" "$FAIL"
	exit 1
fi
printf 'All %d tests passed\n' "$PASS"
