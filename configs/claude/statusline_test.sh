#!/bin/bash
# statusline_test.sh — regression tests for the Claude Code statusline script
# Run: bash configs/claude/statusline_test.sh
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
# The statusline is the statusline-mod plugin; its CLI runs collect + render on a payload, as statusLine did.
STATUSLINE="${STATUSLINE:-$SCRIPT_DIR/plugins/statusline-mod/cli/statusline.sh}"

# Pin a wide pane by default so content assertions are independent of the
# terminal the suite happens to run in. Line-1 shedding / fit_line only kick in
# when the line exceeds the pane, so a wide default keeps full output visible;
# width-specific tests below override STATUSLINE_COLS per-invocation.
export STATUSLINE_COLS="${STATUSLINE_COLS:-300}"

# The width assertions count characters, and bash counts bytes outside a UTF-8 locale (a bare CI
# shell, cron, `env -i`): every ▰ and • would then measure 3 wide. Pick a UTF-8 locale if there is none.
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
*UTF-8* | *utf8*) ;;
*)
    # Captured first: `locale -a | grep -q` dies of SIGPIPE under pipefail when grep exits early.
    locales=$(locale -a 2>/dev/null || true)
    for loc in C.UTF-8 en_US.UTF-8; do
        if grep -qix -e "$loc" -e "${loc/UTF-8/utf8}" <<<"$locales"; then
            export LC_ALL="$loc"
            break
        fi
    done
    ;;
esac

# Hermetic git: ignore global/system config so scratch-repo commits don't
# inherit commit.gpgsign (a YubiKey-signing setup would hang the suite on a
# key tap and fail headless). Statusline git calls are read-only, unaffected.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

# The statusline saves any payload carrying rate limits to $XDG_CACHE_HOME/ai-stats, which ai-stats and
# the sketchybar widget read as the real plan limits; the fixtures' 85%/88% must not land there.
XDG_CACHE_HOME=$(mktemp -d "${TMPDIR:-/tmp}/statusline-cache.XXXXXX")
export XDG_CACHE_HOME

# Running the suite from inside a zmx session would prepend "zmx <name>" to
# line 2 and break every line-2 assertion. Unset here (not per-`env -u` call)
# so all ~8 bespoke `env` invocations below inherit the clean state; the zmx
# tests re-inject ZMX_SESSION explicitly.
unset ZMX_SESSION

passed=0
failed=0
errors=""

# The width assertions below pin exact rendered content, so the suite must not
# inherit segments from the shell that runs it. An SSH session prepends
# "⇢ <host>" to line 1 and eats columns the narrow-pane cases budgeted for
# (and inside tmux the statusline recovers the var from the tmux environment,
# so unsetting it alone isn't enough — TMUX has to go too).
unset SSH_CONNECTION TMUX

# ─── Helpers ────────────────────────────────────────────────────────
# Strips SGR color codes AND OSC 8 hyperlink wrappers (\e]8;;url\a … \e]8;;\a). Meter cells █/░ become ▰/▱,
# the glyphs these assertions were written against.
strip_ansi() { perl -CS -Mutf8 -pe 's/█/▰/g; s/░/▱/g; s/\e\[[0-9;]*m//g; s/\e\]8;;[^\a]*\a//g'; }

run_statusline() {
  # -u CLAUDE_EFFORT: the suite itself may run inside a Claude Code session
  # where that var is set; fixtures must control effort explicitly.
  # -u TMUX + TERM_PROGRAM=ghostty: pin an OSC 8-capable terminal identity so
  # link assertions don't depend on where the suite runs (inside tmux the
  # script asks `tmux display` for the client termname, which is empty in
  # detached/agent contexts and would silently disable links).
  # -u SSH_CONNECTION: the suite may itself run over SSH; the host indicator
  # has its own section below and must not leak into every other assertion.
  echo "$1" | env -u CLAUDE_EFFORT -u TMUX -u SSH_CONNECTION TERM_PROGRAM=ghostty bash "$STATUSLINE" 2>/dev/null
}

run_statusline_plain() {
  run_statusline "$1" | strip_ansi
}

assert_contains() {
  local test_name="$1" output="$2" expected="$3"
  if echo "$output" | grep -qF -- "$expected"; then
    passed=$((passed + 1))
    printf "  \033[0;32m✓\033[0m %s\n" "$test_name"
  else
    failed=$((failed + 1))
    errors+="  FAIL: $test_name — expected to contain: '$expected'\n"
    printf "  \033[0;31m✗\033[0m %s\n" "$test_name"
    printf "    expected to contain: %s\n" "$expected"
    printf "    got: %s\n" "$output"
  fi
}

assert_not_contains() {
  local test_name="$1" output="$2" unexpected="$3"
  if ! echo "$output" | grep -qF -- "$unexpected"; then
    passed=$((passed + 1))
    printf "  \033[0;32m✓\033[0m %s\n" "$test_name"
  else
    failed=$((failed + 1))
    errors+="  FAIL: $test_name — expected NOT to contain: '$unexpected'\n"
    printf "  \033[0;31m✗\033[0m %s\n" "$test_name"
    printf "    expected NOT to contain: %s\n" "$unexpected"
  fi
}

seed_pr_cache() {
  local cwd="$1" branch="$2" url="$3" state="$4" draft="$5" ci="${6:-}" review="${7:-}"
  local dir="/tmp/claude-statusline-pr-cache"
  mkdir -p "$dir"
  local key
  key=$(printf '%s:%s' "$cwd" "$branch" | md5 -q 2>/dev/null || printf '%s:%s' "$cwd" "$branch" | md5sum | cut -d' ' -f1)
  printf '%s\t%s\t%s\t%s' "$url" "$state" "$draft" "$review" >"$dir/$key"
  if [ -n "$ci" ]; then printf '%s' "$ci" >"$dir/${key}_ci"; fi
}

assert_exit_code() {
  local test_name="$1" input="$2" expected_code="$3"
  local actual_code
  echo "$input" | bash "$STATUSLINE" >/dev/null 2>&1
  actual_code=$?
  if [ "$actual_code" -eq "$expected_code" ]; then
    passed=$((passed + 1))
    printf "  \033[0;32m✓\033[0m %s\n" "$test_name"
  else
    failed=$((failed + 1))
    errors+="  FAIL: $test_name — expected exit $expected_code, got $actual_code\n"
    printf "  \033[0;31m✗\033[0m %s (expected %d, got %d)\n" "$test_name" "$expected_code" "$actual_code"
  fi
}

# ─── Test fixtures ──────────────────────────────────────────────────
# Minimal valid input (Opus 4.8 1M context is the default hidden model)
INPUT_MINIMAL='{"model":{"display_name":"Claude Opus 4.8 (1M context)"},"cost":{"total_cost_usd":0,"total_duration_ms":0},"context_window":{"context_window_size":200000,"used_percentage":0}}'

# Full input (non-git cwd so we skip git/PR paths)
INPUT_FULL='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":1.23,"total_duration_ms":120000,"total_lines_added":42,"total_lines_removed":7},"session_id":"test-sess","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":70,"current_usage":{"input_tokens":80000,"cache_creation_input_tokens":10000,"cache_read_input_tokens":50000}}}'

# Sonnet model (should show model name since it's not Opus)
INPUT_SONNET='{"model":{"display_name":"Claude 3.7 Sonnet"},"cost":{"total_cost_usd":0.50,"total_duration_ms":60000},"context_window":{"context_window_size":200000,"used_percentage":3,"current_usage":{"input_tokens":5000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}'

# High context usage (>80%) — session_id required to prevent bash read field collapse
INPUT_HIGH_CTX='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":5.00,"total_duration_ms":600000},"session_id":"test-hi","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":92,"current_usage":{"input_tokens":170000,"cache_creation_input_tokens":10000,"cache_read_input_tokens":5000}}}'

# Medium context usage (50-80%)
INPUT_MED_CTX='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":2.00,"total_duration_ms":300000},"session_id":"test-med","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":62,"current_usage":{"input_tokens":110000,"cache_creation_input_tokens":10000,"cache_read_input_tokens":5000}}}'

# No lines changed
INPUT_NO_LINES='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.10,"total_duration_ms":30000},"session_id":"test-nol","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":3,"current_usage":{"input_tokens":5000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}'

# Sonnet with session_id (for field alignment)
INPUT_SONNET_FULL='{"model":{"display_name":"Claude 3.7 Sonnet"},"cost":{"total_cost_usd":0.50,"total_duration_ms":60000},"session_id":"test-son","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":3,"current_usage":{"input_tokens":5000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}'

# Rate limits — critical (5h and 7d ≥ 80% both surface)
INPUT_RATE_HIGH='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":8.00,"total_duration_ms":3600000},"session_id":"test-rate-hi","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":45},"rate_limits":{"five_hour":{"used_percentage":85.3},"seven_day":{"used_percentage":88.0}}}'

# Rate limits — low usage (both below thresholds; statusline should stay quiet)
INPUT_RATE_LOW='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.50,"total_duration_ms":600000},"session_id":"test-rate-lo","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":10},"rate_limits":{"five_hour":{"used_percentage":12.0},"seven_day":{"used_percentage":5.4}}}'

# No rate limits (API key user)
INPUT_NO_RATE='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":1.00,"total_duration_ms":120000},"session_id":"test-no-rate","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":15}}'

# Session name
INPUT_SESSION_NAME='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.75,"total_duration_ms":180000},"session_id":"test-named","session_name":"refactor-auth","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":20}}'

# Empty/null JSON
INPUT_EMPTY='{}'

# ─── Tests ──────────────────────────────────────────────────────────
printf "\n\033[0;35m━━━ Exit Code ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

assert_exit_code "exits 0 with minimal input" "$INPUT_MINIMAL" 0
assert_exit_code "exits 0 with full input" "$INPUT_FULL" 0
assert_exit_code "exits 0 with empty JSON" "$INPUT_EMPTY" 0
assert_exit_code "exits 0 with non-git cwd" "$INPUT_NO_LINES" 0

printf "\n\033[0;35m━━━ Cost Display ━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

out=$(run_statusline_plain "$INPUT_MINIMAL")
assert_contains "shows zero cost" "$out" '$0.00'

out=$(run_statusline_plain "$INPUT_FULL")
assert_contains "shows formatted cost" "$out" '$1.23'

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

printf "\n\033[0;35m━━━ Uncommitted Lines (git diff vs HEAD) ━━━\033[0m\n"

# +/- now mirrors `git diff --shortstat HEAD` (uncommitted tracked changes),
# NOT the session edit counter — so it resets on commit. The high session
# counts in the JSON below must NOT appear; only the real git diff should.

# Dirty repo: appended lines → "+N" insertions, no deletions
LINES_ADD_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-lines.XXXXXX")
(cd "$LINES_ADD_REPO" && git init -q -b main && printf 'a\nb\n' >f.txt \
  && git add f.txt && git -c user.email=t@t -c user.name=t commit -q -m init \
  && printf 'a\nb\nc\nd\ne\n' >f.txt) >/dev/null
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
LINES_ADD_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000,"total_lines_added":999,"total_lines_removed":888},"session_id":"lines-add","cwd":"'"$LINES_ADD_REPO"'","context_window":{"used_percentage":10}}'
out=$(run_statusline_plain "$LINES_ADD_INPUT")
assert_contains "shows uncommitted insertions from git diff" "$out" "+3"
assert_not_contains "ignores session lines_added" "$out" "+999"
assert_not_contains "no deletions when only insertions" "$out" "-888"

# Dirty repo: removed lines → "-N" deletions
LINES_DEL_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-lines.XXXXXX")
(cd "$LINES_DEL_REPO" && git init -q -b main && printf 'a\nb\nc\nd\n' >f.txt \
  && git add f.txt && git -c user.email=t@t -c user.name=t commit -q -m init \
  && printf 'a\nb\n' >f.txt) >/dev/null
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
LINES_DEL_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000},"session_id":"lines-del","cwd":"'"$LINES_DEL_REPO"'","context_window":{"used_percentage":10}}'
out=$(run_statusline_plain "$LINES_DEL_INPUT")
assert_contains "shows uncommitted deletions from git diff" "$out" "-2"

# Clean repo: everything committed → no +/- even with session edits in JSON
LINES_CLEAN_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-lines.XXXXXX")
(cd "$LINES_CLEAN_REPO" && git init -q -b main && printf 'a\nb\n' >f.txt \
  && git add f.txt && git -c user.email=t@t -c user.name=t commit -q -m init) >/dev/null
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
LINES_CLEAN_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000,"total_lines_added":50,"total_lines_removed":20},"session_id":"lines-clean","cwd":"'"$LINES_CLEAN_REPO"'","context_window":{"used_percentage":10}}'
out=$(run_statusline_plain "$LINES_CLEAN_INPUT")
assert_not_contains "hides lines on clean tree (added)" "$out" "+50"
assert_not_contains "hides lines on clean tree (deleted)" "$out" "-20"

rm -rf "$LINES_ADD_REPO" "$LINES_DEL_REPO" "$LINES_CLEAN_REPO"

printf "\n\033[0;35m━━━ Cache Hit Rate ━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

out=$(run_statusline_plain "$INPUT_FULL")
# 50000 cache_read / 140000 total = 35% — below 80%, so it shows
assert_contains "shows cache rate when below 80%" "$out" "⚡"

out=$(run_statusline_plain "$INPUT_NO_LINES")
assert_not_contains "hides cache when zero reads" "$out" "⚡"

printf "\n\033[0;35m━━━ Fallback CWD (no git) ━━━━━━━━━━━━━━━━━━\033[0m\n"

out=$(run_statusline_plain "$INPUT_FULL")
assert_not_contains "no cwd path when no git" "$out" "/tmp"
assert_not_contains "no bare cwd basename when no git" "$out" "tmp"

printf "\n\033[0;35m━━━ Session Name (not rendered) ━━━━━━━━━━━━━\033[0m\n"

# Neither `/rename`'s .session_name nor ZMX_SESSION render anywhere — the
# segment was dropped to keep line 2 short.
run_zmx() { echo "$2" | env -u CLAUDE_EFFORT -u TMUX TERM_PROGRAM=ghostty \
  ZMX_SESSION="$1" bash "$STATUSLINE" 2>/dev/null | strip_ansi; }

out=$(run_zmx "kyoto" "$INPUT_FULL")
assert_not_contains "zmx session name is not rendered" "$out" "kyoto"

out=$(run_statusline_plain "$INPUT_SESSION_NAME")
assert_not_contains "/rename session name is not rendered" "$out" "refactor-auth"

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

printf "\n\033[0;35m━━━ Repo Name (leads line 2) ━━━━━━━━━━━━━━━━\033[0m\n"

# The repo name moved from line 1 to the head of line 2, before the branch.
# Render against a fixture repo on a named branch, not this checkout: line 2 only appears on a branch, and CI checks
# a PR out as a detached merge commit (and a worktree checkout names the main repo, not its folder).
REPO_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/statusline-repo.XXXXXX")
(cd "$REPO_ROOT" && git init -q -b feat/repo-name && echo a >f && git add f \
  && git -c user.email=t@t -c user.name=t commit -q -m init) >/dev/null
REPO_BASE=$(basename "$REPO_ROOT")
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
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
out=$(echo "$INPUT_FULL" | env CLAUDE_EFFORT=low bash "$STATUSLINE" 2>/dev/null | strip_ansi)
assert_contains "falls back to CLAUDE_EFFORT env var" "$out" "(l)"

# INPUT_FULL carries no effort field/env → no effort level word appears
out=$(run_statusline_plain "$INPUT_FULL")
assert_not_contains "hides effort when key absent" "$out" "(l)"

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
# is no palette branch left to diverge.
out_light=$(echo "$INPUT_BG" | COLORFGBG="0;15" bash "$STATUSLINE" 2>/dev/null)
assert_contains "light and dark backgrounds render identically" \
  "$([ "$out" = "$out_light" ] && echo same || echo differ)" "same"

printf "\n\033[0;35m━━━ Worktree/Branch Dedup ━━━━━━━━━━━━━━━━━━\033[0m\n"

# Fresh worktree repo where wt dir name matches branch (slash → dash)
WT_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-wt.XXXXXX")
(cd "$WT_REPO" && git init -q -b main && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init \
  && git checkout -q -b jordan/preview-pr \
  && git checkout -q -b main-tmp \
  && mkdir -p .claude/worktrees \
  && git worktree add -q .claude/worktrees/jordan-preview-pr jordan/preview-pr) >/dev/null

rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
WT_MATCH_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000},"session_id":"wt-match","cwd":"'"$WT_REPO"'/.claude/worktrees/jordan-preview-pr","context_window":{"used_percentage":10}}'
out=$(run_statusline_plain "$WT_MATCH_INPUT")
assert_contains "shows branch for matching worktree" "$out" "jordan/preview-pr"
assert_not_contains "suppresses ⎇ label when wt ≈ branch" "$out" "⎇ jordan-preview-pr"

# Differing worktree dir vs branch → ⎇ label stays
WT_REPO2=$(mktemp -d "${TMPDIR:-/tmp}/statusline-wt.XXXXXX")
(cd "$WT_REPO2" && git init -q -b main && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init \
  && git checkout -q -b placeholder \
  && mkdir -p .claude/worktrees \
  && git worktree add -q -b feature/big-refactor .claude/worktrees/quick-test HEAD) >/dev/null

rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
WT_DIFF_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000},"session_id":"wt-diff","cwd":"'"$WT_REPO2"'/.claude/worktrees/quick-test","context_window":{"used_percentage":10}}'
out=$(run_statusline_plain "$WT_DIFF_INPUT")
assert_contains "shows ⎇ label when wt name differs" "$out" "⎇ quick-test"
assert_contains "worktree line 2 leads with the MAIN repo name" "$out" "$(basename "$WT_REPO2") • ⎇ quick-test"
assert_not_contains "shows only the worktree name, not the branch too" "$out" "feature/big-refactor"
out=$(STATUSLINE_COLS=46 run_statusline "$WT_DIFF_INPUT" | strip_ansi)
assert_contains "folded phone: worktree stays on line 2 beside the repo" "$out" "$(basename "$WT_REPO2") • ⎇ quick-test"
WT_REPO3=$(mktemp -d "${TMPDIR:-/tmp}/statusline-wt3.XXXXXX")
(cd "$WT_REPO3" && git init -q -b main && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init \
  && mkdir -p .claude/worktrees \
  && git worktree add -q -b feature/x .claude/worktrees/jordan-nes-7777-a-very-long-worktree-name HEAD) >/dev/null
WT_LONG_INPUT='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.1,"total_duration_ms":1000},"session_id":"wt-long","cwd":"'"$WT_REPO3"'/.claude/worktrees/jordan-nes-7777-a-very-long-worktree-name","context_window":{"used_percentage":10}}'
out=$(STATUSLINE_COLS=46 run_statusline "$WT_LONG_INPUT" | strip_ansi)
assert_contains "folded phone: long worktree cut to 14 on line 2" "$out" "⎇ jordan-nes-777…"

rm -rf "$WT_REPO" "$WT_REPO2"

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

printf "\n\033[0;35m━━━ Worktree False-Positive ━━━━━━━━━━━━━━━━\033[0m\n"

# A plain (non-worktree) repo root must NOT be misflagged as a worktree.
# Regression: --git-dir returns relative ".git", which never equals the
# absolute --git-common-dir, so the repo was shown as "⎇ .git".
PLAIN_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-plain.XXXXXX")
(cd "$PLAIN_REPO" && git init -q -b main \
  && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init) >/dev/null
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
out=$(run_statusline_plain '{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"cwd":"'"$PLAIN_REPO"'","context_window":{"used_percentage":5}}')
assert_not_contains "plain repo is not misflagged as a worktree" "$out" "⎇"
assert_not_contains "plain repo on main hides the branch" "$out" "main"
(cd "$PLAIN_REPO" && git checkout -q -b feature-x) >/dev/null
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
out=$(run_statusline_plain '{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"cwd":"'"$PLAIN_REPO"'","context_window":{"used_percentage":5}}')
assert_contains "plain repo shows a non-main branch" "$out" "feature-x"
(cd "$PLAIN_REPO" && git checkout -q -b jordan/NES-1234-a-very-long-branch-description) >/dev/null
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
out=$(run_statusline_plain '{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"cwd":"'"$PLAIN_REPO"'","context_window":{"used_percentage":5}}')
assert_contains "long branch ends in an ellipsis at 30 chars" "$out" "jordan/NES-1234-a-very-long-br…"
rm -rf "$PLAIN_REPO"

printf "\n\033[0;35m━━━ Base Branch Detection ━━━━━━━━━━━━━━━━━━\033[0m\n"

# Nearest-base heuristic: the base whose merge-base is fewest commits behind
# HEAD wins. Remote-tracking refs are simulated with git update-ref.

# Branch cut from main AFTER the release branch was cut → main is nearer.
BASE_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-base.XXXXXX")
(cd "$BASE_REPO" && git init -q -b main \
  && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m A \
  && git update-ref refs/remotes/origin/release/2.15.0 HEAD \
  && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m B \
  && git update-ref refs/remotes/origin/main HEAD \
  && git checkout -q -b jordan/from-main \
  && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m C) >/dev/null
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
INPUT_BASE_MAIN='{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"session_id":"test-base-main","cwd":"'"$BASE_REPO"'","context_window":{"used_percentage":5}}'
out=$(run_statusline_plain "$INPUT_BASE_MAIN")
assert_not_contains "base branch label is not shown" "$out" "← main"
assert_not_contains "older release branch not picked as base" "$out" "release/2.15.0"
rm -rf "$BASE_REPO"

# Branch cut from the release tip (which is ahead of main) → release is nearer.
BASE_REPO2=$(mktemp -d "${TMPDIR:-/tmp}/statusline-base.XXXXXX")
(cd "$BASE_REPO2" && git init -q -b main \
  && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m A \
  && git update-ref refs/remotes/origin/main HEAD \
  && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m B \
  && git update-ref refs/remotes/origin/release/2.16.0 HEAD \
  && git checkout -q -b jordan/from-release \
  && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m C) >/dev/null
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
INPUT_BASE_REL='{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"session_id":"test-base-rel","cwd":"'"$BASE_REPO2"'","context_window":{"used_percentage":5}}'
out=$(run_statusline_plain "$INPUT_BASE_REL")
assert_not_contains "release base label is not shown" "$out" "release/2.16.0"
rm -rf "$BASE_REPO2"

# Branch diff: a committed new file (+3) plus an uncommitted edit (+1) → 2f +4 against the base.
DIFF_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-base.XXXXXX")
(cd "$DIFF_REPO" && git init -q -b main && printf '1\n' >a.txt && git add a.txt \
  && git -c user.email=t@t -c user.name=t commit -q -m A \
  && git update-ref refs/remotes/origin/main HEAD \
  && git checkout -q -b jordan/diff && printf '1\n2\n3\n' >b.txt && git add b.txt \
  && git -c user.email=t@t -c user.name=t commit -q -m B \
  && printf '1\n2\n' >a.txt) >/dev/null
rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
INPUT_DIFF='{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"session_id":"test-diff","cwd":"'"$DIFF_REPO"'","context_window":{"used_percentage":5}}'
out=$(run_statusline_plain "$INPUT_DIFF")
assert_contains "branch diff counts committed and uncommitted work" "$out" "2f +4"
assert_not_contains "branch diff omits a zero deletion count" "$out" "2f +4 -"
assert_contains "uncommitted +/- still shown on its own" "$out" "• +1"
out=$(run_statusline "$INPUT_DIFF")
assert_contains "branch diff colours added lines green" "$out" "$(printf '\033[0;90m2f\033[0m \033[0;32m+4')"
(cd "$DIFF_REPO" && git checkout -q -- a.txt && git checkout -q main) >/dev/null
rm -rf /tmp/claude-statusline-git-cache
out=$(run_statusline_plain "$INPUT_DIFF")
assert_not_contains "no branch diff on the base branch itself" "$out" "f +"
rm -rf "$DIFF_REPO"

printf "\n\033[0;35m━━━ PR Badge (removed) ━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

# The PR mod shows the PR; the statusline must not repeat it.
PR_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-pr.XXXXXX")
(cd "$PR_REPO" && git init -q -b jordan/pr-test \
  && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init) >/dev/null

rm -rf /tmp/claude-statusline-git-cache /tmp/claude-statusline-pr-cache
seed_pr_cache "$PR_REPO" "jordan/pr-test" "https://github.com/org/repo/pull/4567" "OPEN" "true" "⏳"
INPUT_PR='{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"session_id":"test-pr","cwd":"'"$PR_REPO"'","context_window":{"used_percentage":5}}'
out=$(run_statusline_plain "$INPUT_PR")
assert_not_contains "open PR renders no #number badge" "$out" "#4567"
assert_contains "branch still shows with an open PR" "$out" "jordan/pr-test"
rm -rf "$PR_REPO"

printf "\n\033[0;35m━━━ SSH Host Indicator (removed) ━━━━━━━━━━━━\033[0m\n"

# The ⇢ host segment was dropped; SSH_CONNECTION must not resurrect it.
out=$(echo "$INPUT_FULL" | env -u CLAUDE_EFFORT -u TMUX SSH_CONNECTION="10.0.0.9 51234 192.168.1.50 22" \
  HOSTNAME=testbox bash "$STATUSLINE" 2>/dev/null | strip_ansi)
assert_not_contains "SSH session shows no host indicator" "$out" "⇢"
assert_not_contains "SSH session shows no hostname" "$out" "testbox"

printf "\n\033[0;35m━━━ One-Line Mode ━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

# Wide terminal: everything joins onto a single line. /tmp has no git, so
# INPUT_FULL is single-line already — use the rate-limit input, whose 5h/7d
# indicators render on a later line.
out=$(echo "$INPUT_RATE_HIGH" | env -u CLAUDE_EFFORT STATUSLINE_ONE_LINE=1 STATUSLINE_COLS=300 bash "$STATUSLINE" 2>/dev/null | strip_ansi)
line_count=$(echo "$out" | wc -l | tr -d ' ')
if [ "$line_count" -eq 1 ]; then
  passed=$((passed + 1))
  printf "  \033[0;32m✓\033[0m one-line mode joins output when terminal is wide\n"
else
  failed=$((failed + 1))
  errors+="  FAIL: one-line mode joins output when terminal is wide — got $line_count lines\n"
  printf "  \033[0;31m✗\033[0m one-line mode joins output when terminal is wide (got %s lines)\n" "$line_count"
fi
# The rate-limit indicator is later-line content; its presence proves it was joined in.
assert_contains "one-line output keeps later-line content" "$out" 'S ▰▰▰▰▰▰▰▰▰▱ 85%'

# Narrow terminal: falls back to multi-line instead of overflowing
out=$(echo "$INPUT_RATE_HIGH" | env -u CLAUDE_EFFORT STATUSLINE_ONE_LINE=1 STATUSLINE_COLS=40 bash "$STATUSLINE" 2>/dev/null | strip_ansi)
line_count=$(echo "$out" | wc -l | tr -d ' ')
if [ "$line_count" -gt 1 ]; then
  passed=$((passed + 1))
  printf "  \033[0;32m✓\033[0m one-line mode falls back to multi-line when too wide\n"
else
  failed=$((failed + 1))
  errors+="  FAIL: one-line mode falls back to multi-line when too wide — got $line_count line\n"
  printf "  \033[0;31m✗\033[0m one-line mode falls back to multi-line when too wide (got %s line)\n" "$line_count"
fi

# Unknown width (no override, no COLUMNS, no tty in test env): stays one-line
out=$(echo "$INPUT_FULL" | env -u CLAUDE_EFFORT -u COLUMNS -u STATUSLINE_COLS STATUSLINE_ONE_LINE=1 bash "$STATUSLINE" 2>/dev/null | strip_ansi)
line_count=$(echo "$out" | wc -l | tr -d ' ')
if [ "$line_count" -eq 1 ]; then
  passed=$((passed + 1))
  printf "  \033[0;32m✓\033[0m one-line mode kept when terminal width is unknown\n"
else
  failed=$((failed + 1))
  errors+="  FAIL: one-line mode kept when terminal width is unknown — got $line_count lines\n"
  printf "  \033[0;31m✗\033[0m one-line mode kept when terminal width is unknown (got %s lines)\n" "$line_count"
fi

# Mode off: multi-line output unchanged
out=$(echo "$INPUT_RATE_HIGH" | env -u CLAUDE_EFFORT -u STATUSLINE_ONE_LINE bash "$STATUSLINE" 2>/dev/null | strip_ansi)
line_count=$(echo "$out" | wc -l | tr -d ' ')
if [ "$line_count" -gt 1 ]; then
  passed=$((passed + 1))
  printf "  \033[0;32m✓\033[0m default multi-line output unaffected by one-line code\n"
else
  failed=$((failed + 1))
  errors+="  FAIL: default multi-line output unaffected — got $line_count line\n"
  printf "  \033[0;31m✗\033[0m default multi-line output unaffected (got %s line)\n" "$line_count"
fi

printf "\n\033[0;35m━━━ Node Apps (line 3) ━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

# Cache stores plain "name:port" entries; the statusline wraps each in an
# OSC 8 link at display time — Nest frontend apps map to their https dev
# hostnames, client-api to its graphql endpoint, anything else to http://localhost:<port>.
NODE_TEST_CWD=$(mktemp -d "/tmp/statusline-test-node-XXXXXX")
mkdir -p /tmp/claude-statusline-node-cache
node_test_key=$(printf '%s' "$NODE_TEST_CWD" | md5 -q 2>/dev/null || printf '%s' "$NODE_TEST_CWD" | md5sum | cut -d' ' -f1)
printf 'client-api:3000 patient-navigator:3602 provider-portal:3601 yoda:3603 storybook:6006' >"/tmp/claude-statusline-node-cache/${node_test_key}_node"
INPUT_NODE='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.10,"total_duration_ms":30000},"session_id":"test-node","cwd":"'"$NODE_TEST_CWD"'","context_window":{"context_window_size":200000,"used_percentage":3,"current_usage":{"input_tokens":5000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}'

out_raw=$(run_statusline "$INPUT_NODE")
out=$(printf '%s' "$out_raw" | strip_ansi)
assert_contains "shows app:port entries" "$out" 'client-api:3000 patient-navigator:3602 provider-portal:3601 yoda:3603'
assert_contains "yoda links to its https dev host" "$out_raw" ']8;;https://dev.yoda.nestgenomics.com:3603'
assert_contains "patient-navigator links to dev.app host" "$out_raw" ']8;;https://dev.app.nestgenomics.com:3602'
assert_contains "provider-portal links to dev.portal host" "$out_raw" ']8;;https://dev.portal.nestgenomics.com:3601'
assert_contains "client-api links to its graphql endpoint" "$out_raw" ']8;;https://dev.api.nestgenomics.com:3000/graphql'
assert_contains "unmapped app falls back to localhost link" "$out_raw" ']8;;http://localhost:6006'
assert_not_contains "link URL adds no visible text" "$out" 'nestgenomics.com'

# Unsupported terminal (no TMUX, nothing identifying a link-capable one): OSC 8 is
# suppressed entirely — mobile terminals like Terminus render the raw
# escape bytes as visible text, so plain entries must be emitted instead.
# TERM is pinned too: the suite's own terminal (xterm-ghostty) would count.
out_raw=$(echo "$INPUT_NODE" | env -u CLAUDE_EFFORT -u TMUX -u TERM_PROGRAM -u VTE_VERSION -u WT_SESSION -u KONSOLE_VERSION TERM=xterm-256color bash "$STATUSLINE" 2>/dev/null)
assert_not_contains "unsupported terminal gets no OSC 8 sequences" "$out_raw" ']8;;'
assert_contains "unsupported terminal still shows app:port text" "$(printf '%s' "$out_raw" | strip_ansi)" 'yoda:3603'

rm -rf "$NODE_TEST_CWD" "/tmp/claude-statusline-node-cache/${node_test_key}_node"

printf "\n\033[0;35m━━━ Width Fit (no-wrap / anti double-render) ━\033[0m\n"

# A line wider than the pane wraps onto an extra terminal row Claude Code didn't
# reserve — the tmux-over-SSH double render. Every emitted line must fit COLUMNS.
# Display columns as the terminal draws them: wcwidth via zsh ${(m)#} (NOT
# `wc -L` — BSD/macOS wc counts bytes, only GNU wc uses wcwidth) plus one per
# U+FE0F variation selector (wcwidth counts VS16 as 0 but ⚠️ renders 2 wide).
# Both zsh ${(m)#} and bash ${#} count in the current locale: when LANG names a
# locale that isn't installed (en_US.UTF-8 on a minimal Linux box), they fall
# back to C and count BYTES, so a correctly clamped line measures several
# columns too wide. Measure under a UTF-8 locale that exists; with none, keep
# the caller's locale (a bare shell then measures as before).
MEASURE_LOCALE=$(locale -a 2>/dev/null | grep -im1 -E '^(C\.utf-?8|en_US\.utf-?8|UTF-8)$' || true)
disp_width() {
  local stripped novs
  [ -n "$MEASURE_LOCALE" ] && local LC_ALL="$MEASURE_LOCALE"
  stripped=$(printf '%s' "$1" | strip_ansi)
  novs=${stripped//$'️'/}
  printf '%s' $(( $(LC_ALL="${MEASURE_LOCALE:-${LC_ALL:-}}" zsh -c 'print -rn -- ${(m)#1}' _ "$stripped") + ${#stripped} - ${#novs} ))
}

assert_within_cols() {
  local test_name="$1" line="$2" cols="$3" w
  w=$(disp_width "$line")
  if [ "$w" -le "$cols" ]; then
    passed=$((passed + 1))
    printf "  \033[0;32m✓\033[0m %s (%s ≤ %s)\n" "$test_name" "$w" "$cols"
  else
    failed=$((failed + 1))
    errors+="  FAIL: $test_name — line width $w > $cols cols (would wrap)\n"
    printf "  \033[0;31m✗\033[0m %s (%s > %s cols)\n" "$test_name" "$w" "$cols"
  fi
}

run_cols() { echo "$1" | env -u CLAUDE_EFFORT STATUSLINE_COLS="$2" bash "$STATUSLINE" 2>/dev/null; }

# Moderate narrowing (a folded phone): line 1 sheds the context meter first, keeping its %,
# the cache badge and the token count; the meter shows only on a wide pane.
out=$(run_cols "$INPUT_FULL" 38 | strip_ansi)
line1=$(echo "$out" | head -1)
assert_within_cols "line 1 fits a 38-col pane" "$line1" 38
assert_not_contains "sheds the context meter first when narrow" "$line1" "▱"
assert_contains "keeps token count at 38 cols" "$line1" "(140k)"
assert_contains "keeps cache badge at 38 cols" "$line1" "⚡"
out=$(run_cols "$INPUT_FULL" 28 | strip_ansi)
assert_not_contains "then sheds the cache badge" "$(echo "$out" | head -1)" "⚡"
assert_contains "keeps cost when narrow" "$line1" '$1.23'
assert_contains "keeps context pct when narrow" "$line1" "70%"

# A folded phone drops the meter even when the line would fit with it.
out=$(run_cols "$INPUT_SONNET" 59 | strip_ansi)
line1=$(echo "$out" | head -1)
assert_not_contains "folded phone (<60 cols) drops the meter even when it fits" "$line1" "▰"
assert_not_contains "folded phone drops the empty meter track too" "$line1" "▱"
assert_contains "folded phone keeps context pct" "$line1" "3%"
out=$(run_cols "$INPUT_SONNET" 60 | strip_ansi)
assert_contains "meter shows from 60 cols" "$(echo "$out" | head -1)" "▱"

# Narrower: also sheds the token count, still within the pane.
out=$(run_cols "$INPUT_FULL" 24 | strip_ansi)
line1=$(echo "$out" | head -1)
assert_within_cols "line 1 fits a 24-col pane" "$line1" 24
assert_not_contains "sheds token count when narrower" "$line1" "(140k)"
assert_contains "keeps context pct at 24 cols" "$line1" "70%"

# Phone-width: even the essentials don't fit, so line 1 is hard-clamped with an
# ellipsis rather than wrapping.
out=$(run_cols "$INPUT_FULL" 16 | strip_ansi)
line1=$(echo "$out" | head -1)
assert_within_cols "line 1 fits a 16-col pane" "$line1" 16
assert_contains "hard-clamp appends ellipsis" "$line1" "…"

# Emoji-width regression: ⚠️ (>80% ctx) and ⚡ render as 2 display columns but
# 1–2 codepoints. The fit math must measure display columns (wc -L), or these
# lines overflow the pane by one and wrap. INPUT_HIGH_CTX carries the ⚠️ glyph.
for wcol in 52 50 48 40; do
  out=$(run_cols "$INPUT_HIGH_CTX" "$wcol" | strip_ansi)
  assert_within_cols "high-ctx (⚠️) line 1 fits ${wcol}-col pane" "$(echo "$out" | head -1)" "$wcol"
done

# Line 3 (rate limits) is clamped too — uses no OSC 8 / node cache, so this is a
# deterministic no-wrap check for the third line in any terminal.
out=$(run_cols "$INPUT_RATE_HIGH" 10 | strip_ansi)
line3=$(echo "$out" | tail -1)
assert_within_cols "line 3 fits a 10-col pane" "$line3" 10
assert_contains "line 3 hard-clamp appends ellipsis" "$line3" "…"

# fit_line's OSC 8 handling: when it cuts through a hyperlink it must close it so
# link state can't bleed into later output. Force a link-capable terminal
# (TERM_PROGRAM=ghostty, no TMUX) so node links are actually emitted.
NODE_W_CWD=$(mktemp -d "/tmp/statusline-test-nodew-XXXXXX")
mkdir -p /tmp/claude-statusline-node-cache
node_w_key=$(printf '%s' "$NODE_W_CWD" | md5 -q 2>/dev/null || printf '%s' "$NODE_W_CWD" | md5sum | cut -d' ' -f1)
printf 'client-api:3000 patient-navigator:3602 provider-portal:3601 yoda:3603' >"/tmp/claude-statusline-node-cache/${node_w_key}_node"
INPUT_NODE_W='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.10,"total_duration_ms":30000},"session_id":"test-nodew","cwd":"'"$NODE_W_CWD"'","context_window":{"context_window_size":200000,"used_percentage":3}}'
out_raw=$(echo "$INPUT_NODE_W" | env -u CLAUDE_EFFORT -u TMUX TERM_PROGRAM=ghostty STATUSLINE_COLS=40 bash "$STATUSLINE" 2>/dev/null)
line3_raw=$(echo "$out_raw" | tail -1)
assert_within_cols "line 3 node apps fit a 40-col pane" "$line3_raw" 40
assert_contains "clamped line 3 closes the OSC 8 link" "$line3_raw" $']8;;\007'
rm -rf "$NODE_W_CWD" "/tmp/claude-statusline-node-cache/${node_w_key}_node"

printf "\n\033[0;35m━━━ Token Rate ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

# The mod's shared state carries tok/s; it rides on line 1 instead of a row of its own.
mkdir -p /tmp/statusline-mod
printf '{"cwd":"/tmp","speed":{"rate":42}}' >/tmp/statusline-mod/test-speed.state
INPUT_SPEED='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.10,"total_duration_ms":30000},"session_id":"test-speed","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":3}}'
out=$(run_statusline_plain "$INPUT_SPEED")
assert_contains "tok/s sits on line 1" "$(echo "$out" | head -1)" "42 tok/s"
assert_contains "tok/s is the last segment of line 1" "$(echo "$out" | head -1 | sed 's/ *$//')" "• 42 tok/s"
assert_not_contains "tok/s has no row of its own" "$(echo "$out" | sed -n '2,$p')" "tok/s"
out=$(echo "$INPUT_SPEED" | env -u CLAUDE_EFFORT -u TMUX TERM_PROGRAM=ghostty STATUSLINE_ONE_LINE=1 bash "$STATUSLINE" 2>/dev/null | strip_ansi)
assert_contains "one-line mode prints one line" "$(echo "$out" | wc -l | tr -d ' ')" "1"
assert_contains "one-line mode ends with tok/s" "$(echo "$out" | sed 's/ *$//; s/.*• //')" "42 tok/s"

# A folded phone (Rex iOS, 48 cols): Claude Code indents the line 2 columns, and tok/s moves to its own
# meter (only a wide pane shows it) rather than being clipped.
INPUT_PHONE='{"model":{"display_name":"Claude Opus 5.5"},"cost":{"total_cost_usd":0.83,"total_duration_ms":30000},"session_id":"test-speed","cwd":"/tmp","context_window":{"context_window_size":200000,"used_percentage":8}}'
out=$(echo "$INPUT_PHONE" | env -u CLAUDE_EFFORT -u TMUX -u STATUSLINE_COLS TERM_PROGRAM=rex COLUMNS=48 CLAUDE_EFFORT=medium bash "$STATUSLINE" 2>/dev/null | strip_ansi)
while IFS= read -r l; do assert_within_cols "phone line fits 48 cols after the 2-col indent" "  $l" 48; done <<<"$out"
assert_contains "phone: tok/s shown whole" "$out" "42 tok/s"
assert_not_contains "no ⚡ on the rate" "$out" "⚡ 42"
assert_not_contains "phone: nothing clipped on line 1" "$(echo "$out" | head -1)" "…"
assert_not_contains "folded phone: no context meter" "$out" "▱"
out=$(echo "$INPUT_PHONE" | env -u CLAUDE_EFFORT -u TMUX -u STATUSLINE_COLS TERM_PROGRAM=rex COLUMNS=100 STATUSLINE_ONE_LINE=1 bash "$STATUSLINE" 2>/dev/null | strip_ansi)
assert_contains "unfolded phone: back to one line" "$(echo "$out" | wc -l | tr -d ' ')" "1"
assert_contains "unfolded phone: context meter is back" "$(echo "$out" | grep -cE '[▰▱]{10}')" "1"
rm -f /tmp/statusline-mod/test-speed.state

printf "\n\033[0;35m━━━ Output Structure ━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

line_count=$(run_statusline_plain "$INPUT_FULL" | wc -l | tr -d ' ')
if [ "$line_count" -ge 1 ] && [ "$line_count" -le 3 ]; then
  passed=$((passed + 1))
  printf "  \033[0;32m✓\033[0m outputs 1-3 lines (got %s)\n" "$line_count"
else
  failed=$((failed + 1))
  printf "  \033[0;31m✗\033[0m outputs 1-3 lines (got %s)\n" "$line_count"
fi

out_empty=$(run_statusline_plain "$INPUT_EMPTY")
if [ -n "$out_empty" ]; then
  passed=$((passed + 1))
  printf "  \033[0;32m✓\033[0m produces output even with empty JSON\n"
else
  failed=$((failed + 1))
  printf "  \033[0;31m✗\033[0m produces output even with empty JSON\n"
fi

printf "\n\033[0;35m━━━ ai-stats cache ━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

rm -f "$XDG_CACHE_HOME/ai-stats/statusline.json"
run_statusline '{"session_id":"test-week-only","cwd":"/tmp","rate_limits":{"seven_day":{"used_percentage":7}}}' >/dev/null
if grep -q '"used_percentage":7' "$XDG_CACHE_HOME/ai-stats/statusline.json" 2>/dev/null; then
  passed=$((passed + 1))
  printf "  \033[0;32m✓\033[0m caches a payload carrying only seven_day\n"
else
  failed=$((failed + 1))
  printf "  \033[0;31m✗\033[0m caches a payload carrying only seven_day\n"
fi

# ─── Summary ────────────────────────────────────────────────────────
total=$((passed + failed))
printf "\n\033[0;35m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"
if [ "$failed" -eq 0 ]; then
  printf "\033[0;32m✓ All %d tests passed\033[0m\n\n" "$total"
else
  printf "\033[0;31m✗ %d/%d tests failed\033[0m\n" "$failed" "$total"
  printf "\n%b\n" "$errors"
  exit 1
fi
