#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)

TEST_HOME=$(mktemp -d)
# Git Bash: native links, as script/common/symlink.sh sets for setup.sh (the default copies, and fails on a dangling link).
case "$OSTYPE" in
msys* | cygwin*) export MSYS=winsymlinks:nativestrict CYGWIN=winsymlinks:nativestrict ;;
esac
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
}

run_setup() {
	# DOT_SKILLS_OSTYPE: the non-Windows skill set, whatever OS runs the test (the Windows set is tested below).
	env -u WORK_ENV HOME="$TEST_HOME" DOT_ENVIRONMENT="$1" DOT_SKILLS_OSTYPE="${2:-linux-gnu}" "$REPO_ROOT/script/skills/setup.sh" >/dev/null 2>&1 ||
		fail "setup.sh exited non-zero in $1 mode"
}

seed_home
mkdir -p "$TEST_HOME/.agents/skills/ghostmux" && echo "# x" >"$TEST_HOME/.agents/skills/ghostmux/SKILL.md"
run_setup work
[ -e "$TEST_HOME/.agents/skills/ghostmux" ] && fail "retired ghostmux copy survived"
[ -L "$TEST_HOME/.claude/skills/ghostmux" ] && fail "retired ghostmux link survived"
echo "✓ setup.sh runs to completion (portable find)"

[ -f "$TEST_HOME/.agents/skills/nest-mui/SKILL.md" ] || fail "nest-mui not copied in work mode"
for farm in "${FARMS[@]}"; do
	[ -f "$TEST_HOME/$farm/nest-mui/SKILL.md" ] || fail "$farm/nest-mui not linked in work mode"
done
[ -e "$TEST_HOME/.agents/skills/win11-vm" ] && fail "personal-only win11-vm synced in work mode"
[ -L "$TEST_HOME/.claude/skills/win11-vm" ] && fail "personal-only win11-vm linked in work mode"
[ -f "$TEST_HOME/.claude/skills/rex-main-thread/SKILL.md" ] || fail "work-only rex-main-thread missing in work mode"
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
[ -e "$TEST_HOME/.agents/skills/rex-main-thread" ] && fail "work-only rex-main-thread kept in personal mode"
echo "✓ switching to personal removes nest-* skills; personal-only skills synced"

run_setup personal msys
for skill in show-image show-html win11-vm ida-vm; do
	[ -e "$TEST_HOME/.agents/skills/$skill" ] && fail "$skill synced on Windows"
	for farm in "${FARMS[@]}"; do
		[ -L "$TEST_HOME/$farm/$skill" ] && fail "$farm/$skill link kept on Windows"
	done
done
[ -f "$TEST_HOME/.claude/skills/rex/SKILL.md" ] || fail "rex skill missing on Windows"
echo "✓ Windows skips skills that need macOS, a POSIX tty or the Omarchy VM; the rest still sync"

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
