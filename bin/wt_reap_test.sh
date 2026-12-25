#!/usr/bin/env bash
# Regression test for bin/wt — ls and reap, driven against a throwaway repo and a fake gh (setup: wt_testlib.sh).
#
# What must never break: wt reap removes only worktrees that are merged AND clean. A fresh branch (no commits of
# its own), uncommitted work, commits after a merged PR, or an open PR must all survive.
#
# Run: bash bin/wt_reap_test.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/wt_testlib.sh"

echo "wt ls, reap"

P=$(cd "$R" && wt new feat/one 2>/dev/null)
(cd "$R" && wt new feat/two >/dev/null 2>&1)
P3=$(cd "$R" && wt new feat/three 2>/dev/null)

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
PS=$(cd "$R" && wt new squashed 2>/dev/null)
PA=$(cd "$R" && wt new after 2>/dev/null)
PO=$(cd "$R" && wt new open 2>/dev/null)
commit "$PS" s & commit "$PA" a & commit "$PO" o & # speed: separate worktrees, so side by side
wait
echo "7 MERGED $(git -C "$PS" rev-parse HEAD)" >"$TMP/gh/squashed"
# squash-merged, then another commit: must survive
echo "8 MERGED $(git -C "$PA" rev-parse HEAD)" >"$TMP/gh/after"; commit "$PA" a2
# pushed, but no commits of its own yet (an agent just set it up): must survive
PF=$(cd "$R" && wt new pushed-fresh 2>/dev/null); git -C "$PF" push -q -u origin pushed-fresh 2>/dev/null
# open PR
echo "9 OPEN $(git -C "$PO" rev-parse HEAD)" >"$TMP/gh/open"
# missing directory
PM=$(cd "$R" && wt new gone 2>/dev/null); rm -rf "$PM"

# speed: ls, ls from the parent and reap -n only read, so they run side by side; the checks below read the results
(cd "$R" && wt ls >"$TMP/ls.out" 2>&1) &
(cd "$TMP/sites" && wt ls >"$TMP/parent-ls.out" 2>&1) &
(cd "$R" && wt reap -n >/dev/null 2>&1) &
wait
LS=$(<"$TMP/ls.out")
state() { printf '%s\n' "$LS" | awk -v n="$1" '$2==n{print $1}'; }
check "ls: merged + upstream deleted is merged" "$([ "$(state feat-one)" = merged ]; echo $?)"
check "ls: a branch with no commits is fresh" "$([ "$(state feat-two)" = fresh ]; echo $?)"
check "ls: a pushed branch with no commits is fresh, not merged" "$([ "$(state pushed-fresh)" = fresh ]; echo $?)"
check "ls: unmerged commits are open" "$([ "$(state feat-three)" = open ]; echo $?)"
check "ls: uncommitted work is dirty" "$([ "$(state dirty)" = dirty ]; echo $?)"
check "ls: squash-merged PR at HEAD is merged" "$([ "$(state squashed)" = merged ]; echo $?)"
check "ls: commits after a merged PR stay open" "$([ "$(state after)" = open ]; echo $?)"
check "ls: missing directory is reported" "$([ "$(state gone)" = missing ]; echo $?)"
PARENT_LS=$(<"$TMP/parent-ls.out")
check "ls from a parent folder covers the repos below it" "$(grep -q feat-three <<<"$PARENT_LS"; echo $?)"

# --- reap
check "reap -n removes nothing" "$([ -d "$P" ] && [ -d "$PS" ]; echo $?)"
(cd "$TMP/sites" && WT_NO_FETCH= wt reap >/dev/null 2>&1) # with its fetch --prune
check "reap removes the merged worktree and its branch" "$([ ! -d "$P" ] && ! git -C "$R" show-ref -q --verify refs/heads/feat/one; echo $?)"
check "reap removes the squash-merged worktree" "$([ ! -d "$PS" ]; echo $?)"
check "reap prunes the missing worktree" "$(! git -C "$R" worktree list | grep -q /gone; echo $?)"
check "reap keeps fresh, open, dirty and post-merge worktrees" "$([ -d "$R/.worktrees/feat-two" ] && [ -d "$P3" ] && [ -f "$PD/wip" ] && [ -d "$PA" ] && [ -d "$PO" ] && [ -d "$PF" ]; echo $?)"
check "reap keeps the branches it did not reap" "$(git -C "$R" show-ref -q --verify refs/heads/feat/three; echo $?)"

finish
