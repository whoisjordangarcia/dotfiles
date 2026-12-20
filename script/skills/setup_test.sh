#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)

TEST_HOME=$(mktemp -d)
# A three-skill fixture stands in for configs/skills: setup.sh decides by name, so these cover every branch
# (synced everywhere, personal-only, Omarchy overlap) at a fraction of the copying.
FIXTURE=$(mktemp -d)
trap 'rm -rf "$TEST_HOME" "$FIXTURE"' EXIT
for s in dotfiles diagnose-crash omarchy-ida-vm; do
	mkdir -p "$FIXTURE/$s"
	cp "$REPO_ROOT/configs/skills/$s/SKILL.md" "$FIXTURE/$s/SKILL.md"
done
echo "# third-party notices" >"$FIXTURE/THIRD-PARTY.md"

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

run_setup() { # a subshell + exec instead of env(1): one fork fewer per run
	(unset WORK_ENV; HOME="$TEST_HOME" DOT_ENVIRONMENT="$1" DOT_OMARCHY_SKILLS="$TEST_HOME/omarchy" DOT_SKILLS_SRC="$FIXTURE" exec "$REPO_ROOT/script/skills/setup.sh" >/dev/null 2>&1) ||
		fail "setup.sh exited non-zero in $1 mode"
}

seed_home
run_setup work
echo "✓ setup.sh runs to completion (portable find)"

[ -f "$TEST_HOME/.agents/skills/dotfiles/SKILL.md" ] || fail "dotfiles not copied in work mode"
for farm in "${FARMS[@]}"; do
	[ -f "$TEST_HOME/$farm/dotfiles/SKILL.md" ] || fail "$farm/dotfiles not linked in work mode"
done
[ -e "$TEST_HOME/.agents/skills/omarchy-ida-vm" ] && fail "personal-only omarchy-ida-vm synced in work mode"
[ -L "$TEST_HOME/.claude/skills/omarchy-ida-vm" ] && fail "personal-only omarchy-ida-vm linked in work mode"
echo "✓ work mode syncs local skills into every farm; personal-only skills skipped"

mkdir -p "$TEST_HOME/.agents/skills/nest-example"
echo "# nest" >"$TEST_HOME/.agents/skills/nest-example/SKILL.md"
ln -s "$TEST_HOME/.agents/skills/nest-example" "$TEST_HOME/.claude/skills/nest-example"
run_setup work
for farm in "${FARMS[@]}"; do
	[ -e "$TEST_HOME/$farm/nest-example" ] && fail "$farm/nest-example linked; nest-* come from the marketplace"
done
[ -f "$TEST_HOME/.agents/skills/nest-example/SKILL.md" ] || fail "nest-example removed from the global root"
echo "✓ nest-* skills stay in the global root for OpenCode and are never linked into the farms"

mkdir -p "$TEST_HOME/.agents/skills/agent-browser"
echo "# ab" >"$TEST_HOME/.agents/skills/agent-browser/SKILL.md"
run_setup personal
[ -L "$TEST_HOME/.claude/skills/agent-browser" ] || fail "agent-browser not linked in personal mode"
run_setup work
[ -e "$TEST_HOME/.agents/skills/agent-browser" ] && fail "third-party agent-browser kept in work mode"
for farm in "${FARMS[@]}"; do
	[ -L "$TEST_HOME/$farm/agent-browser" ] && fail "$farm/agent-browser still linked in work mode"
done
echo "✓ third-party agent-browser is removed on work, kept on personal"

mkdir -p "$TEST_HOME/.agents/skills/agent-browser" "$TEST_HOME/.config/dotfiles"
echo "# ab" >"$TEST_HOME/.agents/skills/agent-browser/SKILL.md"
printf '# not on this box\nagent-browser  # comment\n../escape\n' >"$TEST_HOME/.config/dotfiles/skip-skills"
run_setup personal
[ -e "$TEST_HOME/.agents/skills/agent-browser" ] && fail "skip-skills entry kept in the global root"
for farm in "${FARMS[@]}"; do
	[ -L "$TEST_HOME/$farm/agent-browser" ] && fail "$farm/agent-browser still linked despite skip-skills"
done
rm "$TEST_HOME/.config/dotfiles/skip-skills"
echo "✓ ~/.config/dotfiles/skip-skills removes a skill on this machine only"

[ -f "$TEST_HOME/.claude/skills/hand-installed/SKILL.md" ] || fail "hand-installed real skill dir was deleted"
[ -L "$TEST_HOME/.cursor/skills/external-example" ] || fail "external link was deleted"
[ -L "$TEST_HOME/.cursor/skills/gone" ] && fail "dangling link survived"
echo "✓ prune removes dangling links only; real dirs and external links survive"

run_setup personal
[ -f "$TEST_HOME/.claude/skills/omarchy-ida-vm/SKILL.md" ] || fail "omarchy-ida-vm missing in personal mode"
echo "✓ switching to personal syncs personal-only skills"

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

echo "All 9 tests passed"
