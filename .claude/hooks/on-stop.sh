#!/bin/bash
# Stop hook: before Claude finishes in this repo, run the *_test.sh suites that
# cover the files it changed (the "Checks that must be run" table in AGENTS.md).
# Exit 2 sends the failure back to Claude; any other non-zero exit is treated as
# a broken hook and lets it stop anyway, so a failing suite is converted to 2.
cd "$CLAUDE_PROJECT_DIR" 2>/dev/null || exit 0
input=$(cat)
sid=$(jq -r '.session_id // "x"' <<<"$input" 2>/dev/null)
tries="${TMPDIR:-/tmp}/dotfiles-stop-${sid}.tries"

# Uncommitted changes only: committed work already passed this hook or CI.
changed=$(git status --porcelain --untracked-files=all | cut -c4- | sed 's/.* -> //')
[ -n "$changed" ] || { rm -f "$tries"; exit 0; }

suites=()
add() { [ -f "$1" ] && suites+=("$1"); }
while IFS= read -r f; do
  case "$f" in
    configs/claude/plugins/statusline-mod/*|configs/opencode/plugins/statusline-mod/*) add configs/claude/statusline_test.sh ;;
    configs/claude/settings*) add configs/claude/settings_test.sh ;;
    configs/claude/hooks/*) add configs/claude/hooks/gate_test.sh ;;
    configs/starship/*) add configs/starship/prompt_info_test.sh ;;
    configs/tmux/scripts/smart_window_name*) add configs/tmux/scripts/smart_window_name_test.sh ;;
    configs/tmux/scripts/claude_status*) add configs/tmux/scripts/claude_status_test.sh ;;
    script/brave/*) for t in script/brave/*_test.sh; do add "$t"; done ;;
    script/common/dot_env*) add script/common/dot_env_test.sh ;;
    bin/dot|script/*_components.sh|script/*/setup.sh|script/*/*/setup.sh) add script/dot_test.sh ;;&
    script/git/*|configs/git/*) add script/git/setup_test.sh ;;
    script/skills/*|script/agents/*|configs/skills/*) add script/skills/setup_test.sh ;;
    configs/backup-exclusions/*|script/backup-exclusions/*) add script/backup-exclusions/mac/setup_test.sh ;;
    script/windows_*|.gitattributes) add script/windows_test.sh ;;
  esac
  # A changed test, or a test beside a changed file, covers it too.
  case "$f" in *_test.sh) add "$f" ;; esac
  for t in "$(dirname "$f")"/*_test.sh; do add "$t"; done
done <<<"$changed"
[ ${#suites[@]} -gt 0 ] || { rm -f "$tries"; exit 0; }

failed=()
log=$(mktemp)
for t in $(printf '%s\n' "${suites[@]}" | sort -u); do
  bash "$t" >"$log.one" 2>&1 </dev/null
  rc=$?
  # 77 = skipped on this OS/hardware (bin/dot test's convention)
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 77 ]; then
    failed+=("$t"); { echo "== $t"; tail -n 30 "$log.one"; } >>"$log"
  fi
done
rm -f "$log.one"
if [ ${#failed[@]} -eq 0 ]; then rm -f "$tries" "$log"; exit 0; fi

# Three failed stops in a row: let Claude stop and say so, instead of looping.
echo try >>"$tries"
if [ "$(wc -l <"$tries")" -gt 3 ]; then
  rm -f "$tries" "$log"
  echo '{"systemMessage": "dotfiles tests still failing after three tries"}'
  exit 0
fi
{
  echo "Tests covering your changes failed: ${failed[*]}"
  tail -c 6000 "$log"
  echo "Fix the cause. If a test is wrong or you can't reach something, say what's blocking you instead of working around it."
} >&2
rm -f "$log"
echo "Checks failed"
exit 2
