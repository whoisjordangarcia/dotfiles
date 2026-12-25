#!/usr/bin/env bash
# statusline_test.sh — regression tests for the Claude Code statusline script
# Shared setup, helpers and the summary live in statusline_testlib.sh.
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)/statusline_testlib.sh"

# ─── Tests ──────────────────────────────────────────────────────────
t_exit_code() {
  printf "\n\033[0;35m━━━ Exit Code ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  assert_exit_code "exits 0 with minimal input" "$INPUT_MINIMAL" 0
  assert_exit_code "exits 0 with full input" "$INPUT_FULL" 0
  assert_exit_code "exits 0 with empty JSON" "$INPUT_EMPTY" 0
  assert_exit_code "exits 0 with non-git cwd" "$INPUT_NO_LINES" 0
}
section t_exit_code

t_cost_display() {
  printf "\n\033[0;35m━━━ Cost Display ━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  out=$(run_statusline_plain "$INPUT_MINIMAL")
  assert_contains "shows zero cost" "$out" '$0.00'

  out=$(run_statusline_plain "$INPUT_FULL")
  assert_contains "shows formatted cost" "$out" '$1.23'
}
section t_cost_display

t_model_name() {
  printf "\n\033[0;35m━━━ Model Name ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  out=$(run_statusline_plain "$INPUT_MINIMAL")
  assert_not_contains "hides default Opus 4.8 1M model name" "$out" "Opus"

  out=$(run_statusline_plain "$INPUT_SONNET")
  assert_contains "shows non-default model name, compacted" "$out" "s3.7"
  assert_not_contains "model name is abbreviated to its initial" "$out" "Sonnet"

  # Non-default Opus variants now show (only Opus 4.8 1M is hidden)
  INPUT_OPUS_47='{"model":{"display_name":"Claude Opus 4.7"},"cost":{"total_cost_usd":0,"total_duration_ms":0},"context_window":{"context_window_size":200000,"used_percentage":0}}'
  out=$(run_statusline_plain "$INPUT_OPUS_47")
  assert_contains "shows Opus 4.7 as o4.7 (not the hidden 1M default)" "$out" "o4.7"

  # Fable 5 is NOT a hidden default — only Opus 4.8 1M is hidden
  INPUT_FABLE='{"model":{"display_name":"Claude Fable 5"},"cost":{"total_cost_usd":0,"total_duration_ms":0},"context_window":{"context_window_size":200000,"used_percentage":0}}'
  out=$(run_statusline_plain "$INPUT_FABLE")
  assert_contains "shows Fable 5 as f5 (not a hidden default)" "$out" "f5"

  # "(1M context)" suffix is dropped — the context bar already conveys window size
  INPUT_OPUS5_1M='{"model":{"display_name":"Claude Opus 5 (1M context)"},"cost":{"total_cost_usd":0,"total_duration_ms":0},"context_window":{"context_window_size":1000000,"used_percentage":0}}'
  out=$(run_statusline_plain "$INPUT_OPUS5_1M")
  assert_contains "Opus 5 1M shows as o5" "$out" "o5"
  assert_not_contains "1M context suffix is dropped" "$out" "1M context"

  # Effort rides to the right of a shown model name
  INPUT_MODEL_EFFORT='{"model":{"display_name":"Claude Opus 4.7"},"cost":{"total_cost_usd":0,"total_duration_ms":0},"context_window":{"used_percentage":0},"effortLevel":"high"}'
  out_line1=$(run_statusline_plain "$INPUT_MODEL_EFFORT" | head -1)
  assert_contains "effort level sits to the right of the model name" "$out_line1" "o4.7 (h)"
}
section t_model_name

t_context_bar() {
  printf "\n\033[0;35m━━━ Context Bar ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  out=$(run_statusline_plain "$INPUT_MINIMAL")
  assert_contains "shows context percentage" "$out" "0%"
  assert_contains "shows context meter" "$out" "▱▱▱▱▱▱▱▱▱▱   0%"

  out=$(run_statusline_plain "$INPUT_HIGH_CTX")
  assert_contains "shows high context %" "$out" "92%"
  assert_contains "shows warning emoji at >80%" "$out" "⚠️"

  out=$(run_statusline_plain "$INPUT_MED_CTX")
  assert_contains "shows medium context %" "$out" "62%"
  assert_not_contains "no warning emoji at 50-80%" "$out" "⚠️"

  # 10-slot meter rounds to the nearest slot (25% → 3 filled)
  INPUT_QTR_CTX='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.50,"total_duration_ms":60000},"session_id":"test-qtr","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":25}}'
  out=$(run_statusline_plain "$INPUT_QTR_CTX")
  assert_contains "meter rounds 25% to 3 slots" "$out" " • ▰▰▰▱▱▱▱▱▱▱  25%"

  # Absolute token count next to the % (from current_usage totals)
  out=$(run_statusline_plain "$INPUT_FULL")
  assert_contains "shows token count next to context pct" "$out" "70% (140k)"

  out=$(run_statusline_plain "$INPUT_MINIMAL")
  assert_not_contains "hides token count when usage is zero" "$out" "(0"
}
section t_context_bar

t_uncommitted_lines_git_diff_vs_head() {
  printf "\n\033[0;35m━━━ Uncommitted Lines (git diff vs HEAD) ━━━\033[0m\n"

  # +/- now mirrors `git diff --shortstat HEAD` (uncommitted tracked changes),
  # NOT the session edit counter — so it resets on commit. The high session
  # counts in the JSON below must NOT appear; only the real git diff should.

  # Dirty repo: appended lines → "+N" insertions, no deletions
  LINES_ADD_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-lines.XXXXXX")
  (cd "$LINES_ADD_REPO" && git init -q -b main && printf 'a\nb\n' >f.txt \
    && git add f.txt && git -c user.email=t@t -c user.name=t commit -q -m init \
    && printf 'a\nb\nc\nd\ne\n' >f.txt) >/dev/null
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  LINES_ADD_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000,"total_lines_added":999,"total_lines_removed":888},"session_id":"lines-add","cwd":"'"$LINES_ADD_REPO"'","context_window":{"used_percentage":10}}'
  out=$(run_statusline_plain "$LINES_ADD_INPUT")
  assert_contains "shows uncommitted insertions from git diff" "$out" "+3"
  assert_not_contains "ignores session lines_added" "$out" "+999"
  assert_not_contains "no deletions when only insertions" "$out" "-888"
  rm -rf "$LINES_ADD_REPO"
}
section t_uncommitted_lines_git_diff_vs_head

t_uncommitted_lines_git_diff_vs_head_2() {
  # Dirty repo: removed lines → "-N" deletions
  LINES_DEL_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-lines.XXXXXX")
  (cd "$LINES_DEL_REPO" && git init -q -b main && printf 'a\nb\nc\nd\n' >f.txt \
    && git add f.txt && git -c user.email=t@t -c user.name=t commit -q -m init \
    && printf 'a\nb\n' >f.txt) >/dev/null
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  LINES_DEL_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000},"session_id":"lines-del","cwd":"'"$LINES_DEL_REPO"'","context_window":{"used_percentage":10}}'
  out=$(run_statusline_plain "$LINES_DEL_INPUT")
  assert_contains "shows uncommitted deletions from git diff" "$out" "-2"
  rm -rf "$LINES_DEL_REPO"
}
section t_uncommitted_lines_git_diff_vs_head_2

t_uncommitted_lines_git_diff_vs_head_3() {
  # Clean repo: everything committed → no +/- even with session edits in JSON
  LINES_CLEAN_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-lines.XXXXXX")
  (cd "$LINES_CLEAN_REPO" && git init -q -b main && printf 'a\nb\n' >f.txt \
    && git add f.txt && git -c user.email=t@t -c user.name=t commit -q -m init) >/dev/null
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  LINES_CLEAN_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000,"total_lines_added":50,"total_lines_removed":20},"session_id":"lines-clean","cwd":"'"$LINES_CLEAN_REPO"'","context_window":{"used_percentage":10}}'
  out=$(run_statusline_plain "$LINES_CLEAN_INPUT")
  assert_not_contains "hides lines on clean tree (added)" "$out" "+50"
  assert_not_contains "hides lines on clean tree (deleted)" "$out" "-20"

  rm -rf "$LINES_CLEAN_REPO"
}
section t_uncommitted_lines_git_diff_vs_head_3

t_cache_hit_rate() {
  printf "\n\033[0;35m━━━ Cache Hit Rate ━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  out=$(run_statusline_plain "$INPUT_FULL")
  # 50000 cache_read / 140000 total = 35% — below 80%, so it shows
  assert_contains "shows cache rate when below 80%" "$out" "⚡"

  out=$(run_statusline_plain "$INPUT_NO_LINES")
  assert_not_contains "hides cache when zero reads" "$out" "⚡"
}
section t_cache_hit_rate

t_fallback_cwd_no_git() {
  printf "\n\033[0;35m━━━ Fallback CWD (no git) ━━━━━━━━━━━━━━━━━━\033[0m\n"

  out=$(run_statusline_plain "$INPUT_FULL")
  assert_not_contains "no cwd path when no git" "$out" "/tmp"
  assert_not_contains "no bare cwd basename when no git" "$out" "tmp"
}
section t_fallback_cwd_no_git

t_session_name_not_rendered() {
  printf "\n\033[0;35m━━━ Session Name (not rendered) ━━━━━━━━━━━━━\033[0m\n"

  # Neither `/rename`'s .session_name nor ZMX_SESSION render anywhere — the
  # segment was dropped to keep line 2 short.
  run_zmx() { (unset CLAUDE_EFFORT TMUX; export TERM_PROGRAM=ghostty ZMX_SESSION="$1"; sl_exec "$2") | strip_ansi; }

  out=$(run_zmx "kyoto" "$INPUT_FULL")
  assert_not_contains "zmx session name is not rendered" "$out" "kyoto"

  out=$(run_statusline_plain "$INPUT_SESSION_NAME")
  assert_not_contains "/rename session name is not rendered" "$out" "refactor-auth"
}
section t_session_name_not_rendered

t_rate_limits() {
  printf "\n\033[0;35m━━━ Rate Limits ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  out=$(run_statusline_plain "$INPUT_RATE_HIGH")
  assert_contains "shows session meter at ≥80%" "$out" "S ▰▰▰▰▰▰▰▰▰▱ 85%"
  assert_contains "shows weekly meter at ≥80%" "$out" "W ▰▰▰▰▰▰▰▰▰▱ 88%"

  out=$(run_statusline_plain "$INPUT_RATE_LOW")
  assert_not_contains "hides session meter below 80%" "$out" "S ▰"
  assert_not_contains "hides weekly meter below 80%" "$out" "W ▰"

  out=$(run_statusline_plain "$INPUT_NO_RATE")
  assert_not_contains "hides session meter when absent" "$out" "S ▰"
  assert_not_contains "hides weekly meter when absent" "$out" "W ▰"
}
section t_rate_limits

t_rate_limit_reset_countdown() {
  printf "\n\033[0;35m━━━ Rate Limit Reset Countdown ━━━━━━━━━━━━━\033[0m\n"

  # resets_at is documented as Unix epoch seconds; values are computed relative
  # to now with a ~30s margin so a few seconds of test runtime can't flip them.
  now_epoch=$(date +%s)
  INPUT_RATE_RESET_HM='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":6.00,"total_duration_ms":3600000},"session_id":"test-reset-hm","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":45},"rate_limits":{"five_hour":{"used_percentage":85.3,"resets_at":'$((now_epoch + 4530))'},"seven_day":{"used_percentage":50}}}'
  out=$(run_statusline_plain "$INPUT_RATE_RESET_HM")
  assert_contains "shows reset countdown in h+m" "$out" "85% ↻1h15m"

  INPUT_RATE_RESET_M='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":6.00,"total_duration_ms":3600000},"session_id":"test-reset-m","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":45},"rate_limits":{"five_hour":{"used_percentage":85.3,"resets_at":'$((now_epoch + 1830))'},"seven_day":{"used_percentage":50}}}'
  out=$(run_statusline_plain "$INPUT_RATE_RESET_M")
  assert_contains "shows reset countdown in minutes" "$out" "85% ↻30m"

  INPUT_RATE_RESET_NOW='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":6.00,"total_duration_ms":3600000},"session_id":"test-reset-now","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":45},"rate_limits":{"five_hour":{"used_percentage":85.3,"resets_at":'$((now_epoch - 10))'},"seven_day":{"used_percentage":50}}}'
  out=$(run_statusline_plain "$INPUT_RATE_RESET_NOW")
  assert_contains "shows 'now' for past reset time" "$out" "85% ↻now"

  INPUT_RATE_RESET_BAD='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":6.00,"total_duration_ms":3600000},"session_id":"test-reset-bad","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":45},"rate_limits":{"five_hour":{"used_percentage":85.3,"resets_at":"soon"},"seven_day":{"used_percentage":50}}}'
  assert_exit_code "exits 0 with non-numeric resets_at" "$INPUT_RATE_RESET_BAD" 0
  out=$(run_statusline_plain "$INPUT_RATE_RESET_BAD")
  assert_contains "still shows rate pct when resets_at is malformed" "$out" "S ▰▰▰▰▰▰▰▰▰▱ 85%"
}
section t_rate_limit_reset_countdown

t_repo_name_leads_line_2() {
  printf "\n\033[0;35m━━━ Repo Name (leads line 2) ━━━━━━━━━━━━━━━━\033[0m\n"

  # The repo name moved from line 1 to the head of line 2, before the branch.
  # Render against a fixture repo on a named branch, not this checkout: line 2 only appears on a branch, and CI checks
  # a PR out as a detached merge commit (and a worktree checkout names the main repo, not its folder).
  REPO_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/statusline-repo.XXXXXX")
  (cd "$REPO_ROOT" && git init -q -b feat/repo-name && echo a >f && git add f \
    && git -c user.email=t@t -c user.name=t commit -q -m init) >/dev/null
  REPO_BASE=$(basename "$REPO_ROOT")
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  INPUT_REPO='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.75,"total_duration_ms":180000},"session_id":"test-repo","cwd":"'"$REPO_ROOT"'","context_window":{"context_window_size":200000,"used_percentage":20}}'
  out=$(run_statusline_plain "$INPUT_REPO")
  out_line1=$(echo "$out" | head -1)
  out_line2=$(echo "$out" | sed -n 2p)
  assert_not_contains "repo name is not shown on line 1" "$out_line1" "$REPO_BASE"
  assert_contains "line 1 still leads with cost" "$out_line1" '$0.75'
  assert_contains "repo name leads line 2, before the branch" "$out_line2" "${REPO_BASE} • "
  [[ "$out_line2" == "$REPO_BASE"* ]] && passed=$((passed + 1)) && printf "  \033[0;32m✓\033[0m repo name is the first segment of line 2\n" \
    || { failed=$((failed + 1)); errors+="  FAIL: repo name is the first segment of line 2\n"; printf "  \033[0;31m✗\033[0m repo name is the first segment of line 2\n"; }
  rm -rf "$REPO_ROOT"
}
section t_repo_name_leads_line_2

t_reasoning_effort() {
  printf "\n\033[0;35m━━━ Reasoning Effort ━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  # Primary source: .effort.level (real Claude Code payload field, ≥2.1.133)
  INPUT_EFFORT_REAL='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":1.00,"total_duration_ms":60000},"session_id":"test-eff-real","cwd":"/tmp","context_window":{"used_percentage":10},"effort":{"level":"high"}}'
  out=$(run_statusline_plain "$INPUT_EFFORT_REAL")
  assert_contains "shows effort.level (real payload field) as (h)" "$out" "(h)"

  # Legacy fallback key still honored
  INPUT_EFFORT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":1.00,"total_duration_ms":60000},"session_id":"test-eff","cwd":"/tmp","context_window":{"used_percentage":10},"effortLevel":"xhigh"}'
  out=$(run_statusline_plain "$INPUT_EFFORT")
  assert_contains "shows effortLevel when set — xhigh is (xh)" "$out" "(xh)"
  # Effort now renders with no leading glyph — the level word in accent color is
  # the whole indicator. Guard against reintroducing the old ◯ dot.
  assert_not_contains "effort shows no ◯ glyph" "$out" "◯"
  out_raw=$(run_statusline "$INPUT_EFFORT")
  assert_contains "effort level is accent-colored" "$out_raw" $'\033[0;35m(xh)'

  # The other levels: one letter each, max spelled out so it can't collide with medium
  for lvl in low:l medium:m max:max; do
    out=$(run_statusline_plain "$(echo "$INPUT_EFFORT" | jq -c --arg l "${lvl%%:*}" '.effortLevel = $l')")
    assert_contains "effort ${lvl%%:*} renders as (${lvl#*:})" "$out" "(${lvl#*:})"
  done

  # $CLAUDE_EFFORT env var fallback when the JSON carries no effort field
  out=$(export CLAUDE_EFFORT=low; sl_exec "$INPUT_FULL" | strip_ansi)
  assert_contains "falls back to CLAUDE_EFFORT env var" "$out" "(l)"

  # INPUT_FULL carries no effort field/env → no effort level word appears
  out=$(run_statusline_plain "$INPUT_FULL")
  assert_not_contains "hides effort when key absent" "$out" "(l)"
}
section t_reasoning_effort

t_theme_adaptivity_terminal_palette_only() {
  printf "\n\033[0;35m━━━ Theme Adaptivity (terminal palette only) ━\033[0m\n"

  # The statusline must emit ONLY semantic ANSI slots the terminal theme owns, so
  # it recolors itself under any theme and stays legible on light and dark
  # backgrounds with no detection. Any absolute color (256-index or truecolor)
  # would pin a value the theme can't override — that's the regression to catch.
  # Asserts on the raw (un-stripped) output.
  INPUT_BG='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":1.00,"total_duration_ms":60000},"session_id":"test-bg","cwd":"/tmp","context_window":{"used_percentage":10},"effortLevel":"high"}'
  out=$(echo "$INPUT_BG" | env -u COLORFGBG bash "$STATUSLINE" 2>/dev/null)

  assert_not_contains "emits no 256-color indices (38;5;N)" "$out" "38;5;"
  assert_not_contains "emits no truecolor (38;2;R;G;B)" "$out" "38;2;"
  assert_not_contains "sets no background color" "$out" $'\033[4'
  # Key data rides the terminal's DEFAULT foreground (39) — the only color
  # guaranteed to contrast, whichever way the theme leans.
  assert_contains "key data uses default fg (39)" "$out" $'\033[0;39m'
  # Secondary text is the theme's own muted slot (bright black), not a hardcoded grey.
  assert_contains "secondary text uses theme muted (90)" "$out" $'\033[0;90m'
  # Accents come from the theme's non-bright slots (bright ones wash out on light).
  assert_contains "accent uses theme magenta (35)" "$out" $'\033[0;35m'
  for slot in 91 92 93 94 95 96 97; do
    assert_not_contains "no bright-slot accent ($slot)" "$out" $'\033[0;'"${slot}m"
  done

  # Same input under a light-reporting terminal must render identically — there
  # is no palette branch left to diverge. Both run statusline.sh itself, this one under node when there is one
  # (node is the fallback on a box without bun, and resolves only .ts-suffixed imports): the suite's one render
  # through node, which must match bun's byte for byte. A node too old for .ts fails over to bun.
  out_light=$(echo "$INPUT_BG" | STATUSLINE_RUNTIME=$(command -v node || true) COLORFGBG="0;15" bash "$STATUSLINE" 2>/dev/null)
  assert_contains "light and dark backgrounds render identically" \
    "$([ "$out" = "$out_light" ] && echo same || echo differ)" "same"
}
section t_theme_adaptivity_terminal_palette_only

t_worktree_branch_dedup() {
  printf "\n\033[0;35m━━━ Worktree/Branch Dedup ━━━━━━━━━━━━━━━━━━\033[0m\n"

  # Fresh worktree repo where wt dir name matches branch (slash → dash)
  WT_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-wt.XXXXXX")
  (cd "$WT_REPO" && git init -q -b main && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init \
    && git checkout -q -b jordan/preview-pr \
    && git checkout -q -b main-tmp \
    && mkdir -p .claude/worktrees \
    && git worktree add -q .claude/worktrees/jordan-preview-pr jordan/preview-pr) >/dev/null

  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  WT_MATCH_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000},"session_id":"wt-match","cwd":"'"$WT_REPO"'/.claude/worktrees/jordan-preview-pr","context_window":{"used_percentage":10}}'
  out=$(run_statusline_plain "$WT_MATCH_INPUT")
  assert_contains "shows branch for matching worktree" "$out" "jordan/preview-pr"
  assert_not_contains "suppresses ⎇ label when wt ≈ branch" "$out" "⎇ jordan-preview-pr"
  rm -rf "$WT_REPO"
}
section t_worktree_branch_dedup

t_worktree_branch_dedup_2() {
  # Differing worktree dir vs branch → ⎇ label stays
  WT_REPO2=$(mktemp -d "${TMPDIR:-/tmp}/statusline-wt.XXXXXX")
  (cd "$WT_REPO2" && git init -q -b main && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init \
    && git checkout -q -b placeholder \
    && mkdir -p .claude/worktrees \
    && git worktree add -q -b feature/big-refactor .claude/worktrees/quick-test HEAD) >/dev/null

  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  WT_DIFF_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000},"session_id":"wt-diff","cwd":"'"$WT_REPO2"'/.claude/worktrees/quick-test","context_window":{"used_percentage":10}}'
  out=$(run_statusline_plain "$WT_DIFF_INPUT")
  assert_contains "shows ⎇ label when wt name differs" "$out" "⎇ quick-test"
  assert_contains "worktree line 2 leads with the MAIN repo name" "$out" "$(basename "$WT_REPO2") • ⎇ quick-test"
  assert_not_contains "shows only the worktree name, not the branch too" "$out" "feature/big-refactor"
  out=$(STATUSLINE_COLS=46 run_statusline "$WT_DIFF_INPUT" | strip_ansi)
  assert_contains "folded phone: worktree stays on line 2 beside the repo" "$out" "$(basename "$WT_REPO2") • ⎇ quick-test"
  rm -rf "$WT_REPO2"
}
section t_worktree_branch_dedup_2

t_worktree_branch_dedup_3() {
  WT_REPO3=$(mktemp -d "${TMPDIR:-/tmp}/statusline-wt3.XXXXXX")
  (cd "$WT_REPO3" && git init -q -b main && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init \
    && mkdir -p .claude/worktrees \
    && git worktree add -q -b feature/x .claude/worktrees/jordan-nes-7777-a-very-long-worktree-name HEAD) >/dev/null
  WT_LONG_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000},"session_id":"wt-long","cwd":"'"$WT_REPO3"'/.claude/worktrees/jordan-nes-7777-a-very-long-worktree-name","context_window":{"used_percentage":10}}'
  out=$(STATUSLINE_COLS=46 run_statusline "$WT_LONG_INPUT" | strip_ansi)
  assert_contains "folded phone: long worktree cut to 14 on line 2" "$out" "⎇ jordan-nes-777…"
  rm -rf "$WT_REPO3"
}
section t_worktree_branch_dedup_3

t_long_name_truncation() {
  printf "\n\033[0;35m━━━ Long Name Truncation ━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  # Non-worktree long cwd with no git: neither line carries the path any more.
  LONG_NAME="jordan-nes-3984-workflows-add-genetic-testing-decision-to-patient-list-and"
  LONG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/statusline-longXXXXXX")
  mkdir -p "$LONG_DIR/$LONG_NAME"
  LONG_CWD="$LONG_DIR/$LONG_NAME"
  INPUT_LONG_NAME='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0,"total_duration_ms":0},"session_id":"test-long","cwd":"'"$LONG_CWD"'","context_window":{"used_percentage":0}}'
  out=$(run_statusline_plain "$INPUT_LONG_NAME")
  line1=$(echo "$out" | head -1)
  line2=$(echo "$out" | sed -n '2p')
  assert_not_contains "full long name not present on line 1" "$line1" "$LONG_NAME"
  assert_not_contains "full long path not present on line 2" "$line2" "$LONG_NAME"
  assert_not_contains "no cwd path fallback on line 2" "$line2" "$LONG_DIR"
  rm -rf "$LONG_DIR"

  # Worktree cwd WITHOUT git detection: path contains .worktrees/<name>, so line 2
  # should collapse to ⎇ NAME (icon + name, no path prefix or .worktrees/ segment).
  LONG_WT_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/statusline-wtpath.XXXXXX")
  mkdir -p "$LONG_WT_ROOT/nest/.worktrees/$LONG_NAME"
  LONG_WT_CWD="$LONG_WT_ROOT/nest/.worktrees/$LONG_NAME"
  INPUT_LONG_WT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0,"total_duration_ms":0},"session_id":"test-longwt","cwd":"'"$LONG_WT_CWD"'","context_window":{"used_percentage":0}}'
  out=$(run_statusline_plain "$INPUT_LONG_WT")
  line1=$(echo "$out" | head -1)
  line2=$(echo "$out" | sed -n '2p')
  assert_not_contains "line 1 does not show the inferred repo name" "$line1" "nest"
  assert_contains "line 2 shows worktree icon" "$line2" "⎇"
  assert_not_contains "line 2 drops .worktrees/ path segment" "$line2" ".worktrees"
  assert_not_contains "line 2 drops path prefix on the left" "$line2" "$LONG_WT_ROOT"
  assert_contains "line 2 truncates long worktree name" "$line2" "…"
  rm -rf "$LONG_WT_ROOT"
}
section t_long_name_truncation

t_worktree_false_positive() {
  printf "\n\033[0;35m━━━ Worktree False-Positive ━━━━━━━━━━━━━━━━\033[0m\n"
}
section t_worktree_false_positive

t_rex_apps() {
  printf "\n\033[0;35m━━━ Rex Apps ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"
  mkdir -p "$STATUSLINE_TMPDIR/statusline-mod"
  # Rex: the mod's state names the platforms of the apps attached to the session; line 1 leads with one icon each.
  printf '{"cwd":"/tmp","rex":["ios","windows","macos","linux"]}' >"$STATUSLINE_TMPDIR/statusline-mod/test-rex.state"
  INPUT_REX='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.10,"total_duration_ms":30000},"session_id":"test-rex","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":3}}'
  out=$(run_statusline_plain "$INPUT_REX")
  assert_contains "Rex: line 1 leads with an icon per attached app" "$(echo "$out" | head -1)" "📱🪟💻🐧 "
  printf '{"cwd":"/tmp","rex":[]}' >"$STATUSLINE_TMPDIR/statusline-mod/test-rex.state"
  assert_not_contains "Rex: no apps, no icons" "$(run_statusline_plain "$INPUT_REX")" "📱"
  rm -f "$STATUSLINE_TMPDIR/statusline-mod/test-rex.state"
}
section t_rex_apps

run_sections
finish
