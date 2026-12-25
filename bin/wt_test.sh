#!/usr/bin/env bash
# Regression test for bin/wt — new, path and rm, driven against a throwaway repo (setup: wt_testlib.sh).
# ls and reap are in wt_reap_test.sh.
#
# Run: bash bin/wt_test.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/wt_testlib.sh"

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

# --- rm
commit "$P3" three # unmerged commit: its branch must survive rm
PD=$(cd "$R" && wt new dirty 2>/dev/null); echo wip >"$PD/wip"
check "rm refuses uncommitted work" "$(cd "$R" && ! wt rm dirty >/dev/null 2>&1 && [ -f "$PD/wip" ]; echo $?)"
(cd "$R" && wt rm feat-three >/dev/null 2>&1)
check "rm removes the worktree but keeps an unmerged branch" "$([ ! -d "$P3" ] && git -C "$R" show-ref -q --verify refs/heads/feat/three; echo $?)"

finish
