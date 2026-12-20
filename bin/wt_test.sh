#!/usr/bin/env bash
# Regression test for bin/wt — drives it against throwaway repos with a local "origin" and a fake gh.
#
# What must never break: wt reap removes only worktrees that are merged AND clean. A fresh branch (no commits of
# its own), uncommitted work, commits after a merged PR, or an open PR must all survive.
#
# Run: bash bin/wt_test.sh
set -uo pipefail

DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
SUT="$DIR/wt"
# -P: macOS mktemp gives /var/..., git reports the resolved /private/var/...
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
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

# bare shell: no global identity, no user config
export HOME="$TMP/home" GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
# speed: no background "maintenance run --auto"/gc child after every commit, merge, fetch and push
export GIT_CONFIG_COUNT=3 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0 \
	GIT_CONFIG_KEY_2=receive.autogc GIT_CONFIG_VALUE_2=false
# no fetch from the local "origin" in wt new/reap (the test pushes and prunes itself); the final reap fetches
export WT_NO_FETCH=1
mkdir -p "$HOME" "$TMP/bin" "$TMP/gh"
# fake gh: answers "pr list --head <b>" from $TMP/gh/<b with / as -> (sh + builtins only: it runs once per worktree)
cat >"$TMP/bin/gh" <<'EOF'
#!/bin/sh
b=
while [ $# -gt 0 ]; do [ "$1" = --head ] && b=$2; shift; done
set -f; IFS=/; set -- $b; unset IFS; set +f
f=$1; [ $# -gt 0 ] && shift; for p; do f="$f-$p"; done
f="$FAKE_GH_DIR/$f"
[ -f "$f" ] && while IFS= read -r l || [ -n "$l" ]; do printf '%s\n' "$l"; done <"$f"
exit 0
EOF
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" FAKE_GH_DIR="$TMP/gh"
unset WT_NO_GH

wt() { bash "$SUT" "$@"; }
commit() { echo "$2" >>"$1/f" && git -C "$1" commit -qam "$2"; } # f is tracked from the first commit on

ORIGIN="$TMP/github.com/r.git"
git init -q --bare -b main "$ORIGIN"
# git drops GIT_CONFIG_* for the receiving side of a local push, so the bare repo gets its own no-gc setting
git -C "$ORIGIN" config receive.autogc false
git clone -q "$ORIGIN" "$TMP/sites/r" 2>/dev/null
R="$TMP/sites/r"
git -C "$R" checkout -q -b main 2>/dev/null || true
echo init >"$R/f" && git -C "$R" add f && git -C "$R" commit -qm init && git -C "$R" push -q -u origin main 2>/dev/null
git -C "$R" remote set-head origin main

echo "wt"

# --- new
P=$(cd "$R" && wt new feat/one 2>/dev/null)
check "new puts the worktree at <repo>/.worktrees/<slug>" "$([ "$P" = "$R/.worktrees/feat-one" ] && [ -d "$P" ]; echo $?)"
check "new creates the branch" "$(git -C "$P" rev-parse --abbrev-ref HEAD | grep -qx feat/one; echo $?)"
check "new hides .worktrees from the repo's git status" "$([ -z "$(git -C "$R" status --porcelain)" ]; echo $?)"
check "new adds the exclude entry only once" "$(cd "$R" && wt new feat/two >/dev/null 2>&1; [ "$(grep -c '^/.worktrees/$' "$R/.git/info/exclude")" = 1 ]; echo $?)"
P3=$(cd "$R/.worktrees/feat-one" && wt new feat/three 2>/dev/null)
check "new from inside a worktree still lands in the main repo" "$([ "$P3" = "$R/.worktrees/feat-three" ]; echo $?)"
check "new refuses an existing path" "$(cd "$R" && ! wt new feat/one >/dev/null 2>&1; echo $?)"
check "new fails outside a repo" "$(cd "$TMP/sites" && ! wt new x >/dev/null 2>&1; echo $?)"
check "path finds a worktree by name" "$([ "$(cd "$R" && wt path feat-three)" = "$P3" ]; echo $?)"

# --- states
# merged the plain way: pushed, merged into main, branch deleted on origin
commit "$P" one && git -C "$P" push -q -u origin feat/one 2>/dev/null
# one push updates main and deletes the branch; a push --delete also drops the local origin/feat/one, as a
# fetch --prune would
git -C "$R" merge -q feat/one && git -C "$R" push -q origin main :feat/one 2>/dev/null
# feat/two: fresh (no commits) — must survive
# feat/three: unmerged commit — must survive
commit "$P3" three
# dirty: merged-looking but has uncommitted work
PD=$(cd "$R" && wt new dirty 2>/dev/null); commit "$PD" d && git -C "$PD" push -q -u origin dirty 2>/dev/null
git -C "$R" merge -q --no-edit dirty && git -C "$R" push -q origin main :dirty 2>/dev/null
echo wip >"$PD/wip"
# squash-merged: gh says MERGED at this HEAD
PS=$(cd "$R" && wt new squashed 2>/dev/null); commit "$PS" s
echo "7 MERGED $(git -C "$PS" rev-parse HEAD)" >"$TMP/gh/squashed"
# squash-merged, then another commit: must survive
PA=$(cd "$R" && wt new after 2>/dev/null); commit "$PA" a
echo "8 MERGED $(git -C "$PA" rev-parse HEAD)" >"$TMP/gh/after"; commit "$PA" a2
# pushed, but no commits of its own yet (an agent just set it up): must survive
PF=$(cd "$R" && wt new pushed-fresh 2>/dev/null); git -C "$PF" push -q -u origin pushed-fresh 2>/dev/null
# open PR
PO=$(cd "$R" && wt new open 2>/dev/null); commit "$PO" o
echo "9 OPEN $(git -C "$PO" rev-parse HEAD)" >"$TMP/gh/open"
# missing directory
PM=$(cd "$R" && wt new gone 2>/dev/null); rm -rf "$PM"

LS=$(cd "$R" && wt ls 2>&1)
state() { printf '%s\n' "$LS" | awk -v n="$1" '$2==n{print $1}'; }
check "ls: merged + upstream deleted is merged" "$([ "$(state feat-one)" = merged ]; echo $?)"
check "ls: a branch with no commits is fresh" "$([ "$(state feat-two)" = fresh ]; echo $?)"
check "ls: a pushed branch with no commits is fresh, not merged" "$([ "$(state pushed-fresh)" = fresh ]; echo $?)"
check "ls: unmerged commits are open" "$([ "$(state feat-three)" = open ]; echo $?)"
check "ls: uncommitted work is dirty" "$([ "$(state dirty)" = dirty ]; echo $?)"
check "ls: squash-merged PR at HEAD is merged" "$([ "$(state squashed)" = merged ]; echo $?)"
check "ls: commits after a merged PR stay open" "$([ "$(state after)" = open ]; echo $?)"
check "ls: missing directory is reported" "$([ "$(state gone)" = missing ]; echo $?)"
PARENT_LS=$(cd "$TMP/sites" && wt ls 2>&1)
check "ls from a parent folder covers the repos below it" "$(grep -q feat-three <<<"$PARENT_LS"; echo $?)"

# --- reap
(cd "$R" && wt reap -n >/dev/null 2>&1)
check "reap -n removes nothing" "$([ -d "$P" ] && [ -d "$PS" ]; echo $?)"
(cd "$TMP/sites" && WT_NO_FETCH= wt reap >/dev/null 2>&1) # with its fetch --prune
check "reap removes the merged worktree and its branch" "$([ ! -d "$P" ] && ! git -C "$R" show-ref -q --verify refs/heads/feat/one; echo $?)"
check "reap removes the squash-merged worktree" "$([ ! -d "$PS" ]; echo $?)"
check "reap prunes the missing worktree" "$(! git -C "$R" worktree list | grep -q /gone; echo $?)"
check "reap keeps fresh, open, dirty and post-merge worktrees" "$([ -d "$R/.worktrees/feat-two" ] && [ -d "$P3" ] && [ -f "$PD/wip" ] && [ -d "$PA" ] && [ -d "$PO" ] && [ -d "$PF" ]; echo $?)"
check "reap keeps the branches it did not reap" "$(git -C "$R" show-ref -q --verify refs/heads/feat/three; echo $?)"

# --- rm
check "rm refuses uncommitted work" "$(cd "$R" && ! wt rm dirty >/dev/null 2>&1 && [ -f "$PD/wip" ]; echo $?)"
(cd "$R" && wt rm feat-three >/dev/null 2>&1)
check "rm removes the worktree but keeps an unmerged branch" "$([ ! -d "$P3" ] && git -C "$R" show-ref -q --verify refs/heads/feat/three; echo $?)"

echo
if [ "$fail" -eq 0 ]; then echo "All $pass tests passed"; else echo "$fail of $((pass + fail)) tests failed"; exit 1; fi
