#!/usr/bin/env bash
# Tests for the backup-exclusions component against a fake HOME and a fake tmutil.
# Run: bash script/backup-exclusions/mac/setup_test.sh
set -u

if [[ "$(uname)" != Darwin ]]; then
	echo "skip: backup-exclusions is macOS-only"
	exit 77
fi

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
SUT="$SCRIPT_DIR/setup.sh"
source "$SCRIPT_DIR/../../../configs/backup-exclusions/paths.sh"

PASS=0
FAIL=0
check() {
	local desc="$1"
	shift
	if "$@"; then
		echo "✓ $desc"
		PASS=$((PASS + 1))
	else
		echo "✗ $desc"
		FAIL=$((FAIL + 1))
	fi
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
BIN="$TMP/bin"
LOG="$TMP/tmutil.log"
STATE="$TMP/excluded"
mkdir -p "$HOME" "$BIN"
touch "$LOG" "$STATE"

cat >"$BIN/tmutil" <<EOF
#!/bin/bash
cmd=\$1
shift
echo "\$cmd" >>"$LOG"
for p in "\$@"; do
	echo "\$cmd \$p" >>"$LOG"
	case "\$cmd" in
	isexcluded) grep -qxF "\$p" "$STATE" && echo "[Excluded]    \$p" || echo "[Included]    \$p" ;;
	addexclusion) echo "\$p" >>"$STATE" ;;
	esac
done
EOF
chmod +x "$BIN/tmutil"
export PATH="$BIN:$PATH"

mkdir -p "$HOME/.claude/projects" "$HOME/.claude/skills" "$HOME/Library/Application Support/Claude/Code Cache" \
	"$HOME/Library/Caches" "$HOME/.codex/sessions"
touch "$HOME/.claude/settings.json" "$HOME/.codex/logs_2.sqlite-wal"
echo "$HOME/Library/Caches" >"$STATE"

run() { bash "$SUT" 2>&1; }
out=$(run)
adds=$(grep -c '^addexclusion ' "$LOG")

check "excludes existing churny paths, incl. names with spaces and globbed suffixes" \
	grep -qxF "addexclusion $HOME/Library/Application Support/Claude/Code Cache" "$LOG"
check "skips paths already excluded" bash -c "! grep -qxF 'addexclusion $HOME/Library/Caches' '$LOG'"
check "adds exactly the 4 missing existing paths" test "$adds" = 4
check "batches them into one tmutil call" test "$(grep -cx addexclusion "$LOG")" = 1
check "never excludes config" bash -c "! grep -E 'addexclusion .*/(settings.json|skills)$' '$LOG'"
check "reports counts" grep -q "4 newly excluded, 1 already excluded" <<<"$out"

: >"$LOG"
out=$(run)
check "second run is a no-op" bash -c "! grep -q '^addexclusion' '$LOG'"
check "second run reports all as already excluded" grep -q "0 newly excluded, 5 already excluded" <<<"$out"

check "Spotlight lists visible existing paths" grep -qF "~/Library/Application Support/Claude" <<<"$out"
check "Spotlight omits dot-dirs (already unindexed)" bash -c "! grep -qF '~/.claude' <<<\"\$1\"" _ "$out"
check "Spotlight omits missing paths" bash -c "! grep -qF 'Application Support/Cursor' <<<\"\$1\"" _ "$out"

no_config() {
	local rel
	for rel in "${NO_BACKUP[@]}"; do
		case "$rel" in
		.claude | .codex | .cursor | .config/opencode | .claude.json | */settings.json | */skills | */skills/* | \
			*/CLAUDE.md | */AGENTS.md | */config.toml | */auth.json | */installed_plugins.json | */keybindings.json)
			echo "    config in NO_BACKUP: $rel"
			return 1
			;;
		esac
	done
}
check "NO_BACKUP holds no config paths" no_config
check "paths are relative to HOME" bash -c '! printf "%s\n" "$@" | grep -q "^/"' _ "${NO_BACKUP[@]}" "${NO_INDEX[@]}"
check "no duplicate entries" bash -c '[[ -z $(printf "%s\n" "$@" | sort | uniq -d) ]]' _ "${NO_BACKUP[@]}"

if ((FAIL)); then
	echo "$FAIL of $((PASS + FAIL)) tests failed"
	exit 1
fi
echo "All $PASS tests passed"
