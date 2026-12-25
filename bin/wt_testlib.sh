# shellcheck shell=bash
# Shared setup for the bin/wt suites (wt_test.sh: new, path, rm; wt_reap_test.sh: ls, reap): a throwaway repo $R
# with a local "origin", a fake gh and check(). Two files because the whole thing outgrew the 1 s suite budget.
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

finish() {
	echo
	if [ "$fail" -eq 0 ]; then echo "All $pass tests passed"; else echo "$fail of $((pass + fail)) tests failed"; exit 1; fi
}
