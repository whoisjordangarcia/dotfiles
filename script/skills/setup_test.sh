#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)

TEST_HOME=$(mktemp -d)
trap 'rm -rf "$TEST_HOME"' EXIT

fail() {
	echo "FAIL $*" >&2
	exit 1
}

FARMS=(.claude/skills .cursor/skills .codex/skills)

seed_home() {
	rm -rf "$TEST_HOME"
	mkdir -p "$TEST_HOME/.claude/skills/hand-installed" "$TEST_HOME/.cursor/skills" "$TEST_HOME/external/example"
	echo "# x" >"$TEST_HOME/.claude/skills/hand-installed/SKILL.md"
	ln -s "$TEST_HOME/external/example" "$TEST_HOME/.cursor/skills/external-example"
	ln -s "$TEST_HOME/nowhere" "$TEST_HOME/.cursor/skills/gone"
	mkdir -p "$TEST_HOME/omarchy/omarchy" "$TEST_HOME/omarchy/diagnose-crash"
	echo "# omarchy" >"$TEST_HOME/omarchy/omarchy/SKILL.md"
	echo "# omarchy diagnose-crash" >"$TEST_HOME/omarchy/diagnose-crash/SKILL.md"
}

run_setup() {
	env -u WORK_ENV HOME="$TEST_HOME" DOT_ENVIRONMENT="$1" DOT_OMARCHY_SKILLS="$TEST_HOME/omarchy" "$REPO_ROOT/script/skills/setup.sh" >/dev/null 2>&1 ||
		fail "setup.sh exited non-zero in $1 mode"
}

seed_home
run_setup work
echo "✓ setup.sh runs to completion (portable find)"

[ -f "$TEST_HOME/.agents/skills/nest-mui/SKILL.md" ] || fail "nest-mui not copied in work mode"
for farm in "${FARMS[@]}"; do
	[ -f "$TEST_HOME/$farm/nest-mui/SKILL.md" ] || fail "$farm/nest-mui not linked in work mode"
done
[ -e "$TEST_HOME/.agents/skills/win11-vm" ] && fail "personal-only win11-vm synced in work mode"
[ -L "$TEST_HOME/.claude/skills/win11-vm" ] && fail "personal-only win11-vm linked in work mode"
echo "✓ work mode syncs nest-* skills into every farm; personal-only skills skipped"

[ -f "$TEST_HOME/.claude/skills/hand-installed/SKILL.md" ] || fail "hand-installed real skill dir was deleted"
[ -L "$TEST_HOME/.cursor/skills/external-example" ] || fail "external link was deleted"
[ -L "$TEST_HOME/.cursor/skills/gone" ] && fail "dangling link survived"
echo "✓ prune removes dangling links only; real dirs and external links survive"

run_setup personal
[ -e "$TEST_HOME/.agents/skills/nest-mui" ] && fail "nest-mui kept in personal mode"
for farm in "${FARMS[@]}"; do
	[ -L "$TEST_HOME/$farm/nest-mui" ] && fail "$farm/nest-mui link kept in personal mode"
done
[ -f "$TEST_HOME/.claude/skills/win11-vm/SKILL.md" ] || fail "win11-vm missing in personal mode"
echo "✓ switching to personal removes nest-* skills; personal-only skills synced"

# Omarchy ships a diagnose-crash too: the local copy wins, with no stray link inside it; other Omarchy skills link.
run_setup personal
dc="$TEST_HOME/.agents/skills/diagnose-crash"
[ -d "$dc" ] && [ ! -L "$dc" ] || fail "local diagnose-crash replaced by Omarchy's in personal mode"
[ -e "$dc/diagnose-crash" ] && fail "stray Omarchy link left inside the local diagnose-crash"
diff -q "$REPO_ROOT/configs/skills/diagnose-crash/SKILL.md" "$dc/SKILL.md" >/dev/null || fail "diagnose-crash is not the local copy"
[ -L "$TEST_HOME/.agents/skills/omarchy" ] || fail "Omarchy's omarchy skill not linked"
seed_home
run_setup work
[ -L "$TEST_HOME/.agents/skills/diagnose-crash" ] || fail "Omarchy's diagnose-crash not linked when the local one is skipped (work)"
echo "✓ one diagnose-crash per mode: local wins on personal, Omarchy's on work"

# ~/.agents linked into the repo (the old layout): refuse, and write nothing into the working tree.
rm -rf "$TEST_HOME"
mkdir -p "$TEST_HOME"
ln -s "$REPO_ROOT/configs/agents" "$TEST_HOME/.agents"
before=$(git -C "$REPO_ROOT" status --porcelain -- configs/agents)
if env -u WORK_ENV HOME="$TEST_HOME" DOT_ENVIRONMENT=personal "$REPO_ROOT/script/skills/setup.sh" >/dev/null 2>&1; then
	fail "setup.sh synced into a ~/.agents that is a symlink into the repo"
fi
[ "$before" = "$(git -C "$REPO_ROOT" status --porcelain -- configs/agents)" ] || fail "setup.sh wrote into configs/agents"
[ -d "$TEST_HOME/.claude/skills" ] && fail "setup.sh linked farms before refusing"
echo "✓ refuses to sync when ~/.agents resolves inside the repo"

echo "All 6 tests passed"
