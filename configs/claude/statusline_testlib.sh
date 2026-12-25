#!/bin/bash
# statusline_test.sh — regression tests for the Claude Code statusline script
# Run: bash configs/claude/statusline_test.sh
set -euo pipefail
# strip_ansi's patterns need extglob, and it must be on before they are parsed.
shopt -s extglob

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

# One scratch dir per run, removed on exit. Each section (below) gets its own STATUSLINE_TMPDIR (the statusline's
# git/PR/node caches and the mod's state files, /tmp in real use) and XDG_CACHE_HOME: the statusline saves any payload
# carrying rate limits to $XDG_CACHE_HOME/ai-stats, which ai-stats and the sketchybar widget read as the real plan
# limits; the fixtures' 85%/88% must not land there, and sections running side by side must not see each other's.
SL_TMP=$(mktemp -d "${TMPDIR:-/tmp}/statusline-test.XXXXXX")
trap 'sl_batch_stop; rm -rf "$SL_TMP"' EXIT
export STATUSLINE_TMPDIR="$SL_TMP/tmp" XDG_CACHE_HOME="$SL_TMP/cache"

# No network: a fixture repo with no cached PR makes the statusline run `gh pr view` in-line, which goes to
# GitHub (~100 ms a render). The stub fails as gh does for a repo with no GitHub remote: no output, exit 1.
mkdir -p "$SL_TMP/bin"
printf '#!/bin/sh\nexit 1\n' >"$SL_TMP/bin/gh"
chmod +x "$SL_TMP/bin/gh"
export PATH="$SL_TMP/bin:$PATH"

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
# Inside Rex the line leads with the attached apps' icons (📱🪟…), read from the rex server; the Rex
# test feeds them through the mod's state instead.
unset REX_BLOCK

# ─── Helpers ────────────────────────────────────────────────────────
# Strips SGR color codes AND OSC 8 hyperlink wrappers (\e]8;;url\a … \e]8;;\a). Meter cells █/░ become ▰/▱,
# the glyphs these assertions were written against.
# Pure bash (no process per call); byte-wise, so it works in any locale.
strip_ansi() {
  local s esc=$'\e' bel=$'\a'
  IFS= read -r -d '' s || true
  s=${s//█/▰}
  s=${s//░/▱}
  s=${s//"$esc["*([0-9;])m/}
  s=${s//"$esc]8;;"*([!$bel])"$bel"/}
  printf '%s' "$s"
}

# ─── Batch rendering ────────────────────────────────────────────────
# Starting bun (or node) is about half a render, so the suite starts it once: run_sections starts
# `statusline.ts --batch` reading requests from the fifo on fd 9, and each section reads its replies from its
# own fifo on fd 8. A render still happens when the helper is called, in the environment the helper sees
# (every exported variable is sent with the payload) and against the files as they are at that moment.
# A render that fails or times out in batch mode, or any render when batching is off, runs statusline.sh
# itself. STATUSLINE_TEST_BATCH=0 turns batching off; a swapped-in $STATUSLINE always runs as it is.
SL_BATCH="" sl_batch_pid="" sl_req="" sl_names="" sl_timeout=20

# One render through the batch process: prints what `bash "$STATUSLINE" <<<"$1"` would; 1 when it can't.
sl_batch_render() {
  local out n tries=0
  [ -n "$SL_BATCH" ] || return 1
  # Builtins only: compgen -e names the exported variables (the ones a child would get).
  compgen -e >"$sl_names" || return 1
  {
    printf '%s\n\0' "$1"
    while IFS= read -r n; do
      [ -n "${!n+x}" ] && printf '%s=%s\0' "$n" "${!n}"
    done <"$sl_names"
  } >"$sl_req"
  printf '%s\t%s\n' "$sl_req" "$sl_reply" >&9 || return 1
  # Read in 1 s slices so a batch process that died is noticed at once (kill -0 is a builtin).
  until IFS= read -r -d '' -t 1 out <&8; do
    tries=$((tries + 1))
    if [ "$tries" -ge "$sl_timeout" ] || ! kill -0 "$sl_batch_pid" 2>/dev/null; then return 1; fi
  done
  [ "${out:0:1}" = 0 ] || return 1
  printf '%s\n' "${out:1}"
}

# What `bash "$STATUSLINE" <<<"$1" 2>/dev/null` prints, in the current environment; batched when it can be.
sl_exec() {
  sl_batch_render "$1" || bash "$STATUSLINE" <<<"$1" 2>/dev/null
}

sl_batch_start() {
  local ts="$SCRIPT_DIR/plugins/statusline-mod/cli/statusline.ts" run="" r i fifos=()
  [ "${STATUSLINE_TEST_BATCH:-1}" = 1 ] || return 0
  [ "$STATUSLINE" = "$SCRIPT_DIR/plugins/statusline-mod/cli/statusline.sh" ] || return 0
  # The runtime statusline.sh would pick first.
  for r in "$HOME/.bun/bin/bun" "$(command -v bun || true)" /opt/homebrew/bin/node "$(command -v node || true)"; do
    if [ -x "$r" ]; then run=$r; break; fi
  done
  [ -n "$run" ] || return 0
  for i in "${!SECTIONS[@]}"; do fifos+=("$SL_TMP/r$i"); done
  mkfifo "$SL_TMP/ctl" "$SL_TMP/rmain" "${fifos[@]}" || return 0
  "$run" "$ts" --batch <"$SL_TMP/ctl" >/dev/null 2>&1 &
  sl_batch_pid=$!
  exec 9>"$SL_TMP/ctl" 8<>"$SL_TMP/rmain"
  SL_BATCH=1 sl_req="$SL_TMP/req" sl_names="$SL_TMP/names" sl_reply="$SL_TMP/rmain"
  # A runtime that can't run statusline.ts (node < 22.18) fails this, and every render runs statusline.sh.
  # In a subshell: a write to a fifo whose reader died raises SIGPIPE.
  if ! (sl_timeout=5 sl_batch_render '{}' >/dev/null); then
    sl_batch_stop
  fi
}

sl_batch_stop() {
  [ -n "$SL_BATCH" ] || return 0
  SL_BATCH=""
  kill "$sl_batch_pid" 2>/dev/null || true
  exec 9>&- 8>&-
}

run_statusline() {
  # -u CLAUDE_EFFORT: the suite itself may run inside a Claude Code session
  # where that var is set; fixtures must control effort explicitly.
  # -u TMUX + TERM_PROGRAM=ghostty: pin an OSC 8-capable terminal identity so
  # link assertions don't depend on where the suite runs (inside tmux the
  # script asks `tmux display` for the client termname, which is empty in
  # detached/agent contexts and would silently disable links).
  # -u SSH_CONNECTION: the suite may itself run over SSH; the host indicator
  # has its own section below and must not leak into every other assertion.
  (unset CLAUDE_EFFORT TMUX SSH_CONNECTION; export TERM_PROGRAM=ghostty; sl_exec "$1")
}

# Captured, then stripped in this shell: a pipe would cost two more processes per render.
run_statusline_plain() {
  local raw
  raw=$(unset CLAUDE_EFFORT TMUX SSH_CONNECTION; export TERM_PROGRAM=ghostty; sl_exec "$1")
  strip_ansi <<<"$raw"
}

assert_contains() {
  local test_name="$1" output="$2" expected="$3"
  if [[ $output == *"$expected"* ]]; then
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
  if [[ $output != *"$unexpected"* ]]; then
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
  local dir="$STATUSLINE_TMPDIR/claude-statusline-pr-cache"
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


# ─── Sections ───────────────────────────────────────────────────────
# Each suite is a list of sections (functions) that run side by side, each in its own subshell with its own
# STATUSLINE_TMPDIR and XDG_CACHE_HOME; their output is then printed in order and their counts summed.
# A section that dies (set -e) without reaching its end counts as a failure.
SECTIONS=()
section() { SECTIONS+=("$1"); }
run_sections() {
  local i fn dir p f text pids=()
  sl_batch_start
  for i in "${!SECTIONS[@]}"; do
    fn=${SECTIONS[i]} dir="$SL_TMP/s$i"
    (
      mkdir "$dir"
      export STATUSLINE_TMPDIR="$dir/tmp" XDG_CACHE_HOME="$dir/cache"
      if [ -n "$SL_BATCH" ]; then
        exec 8<>"$SL_TMP/r$i"
        sl_req="$dir/req" sl_names="$dir/names" sl_reply="$SL_TMP/r$i"
      fi
      passed=0 failed=0 errors=""
      "$fn" >"$dir/out" 2>&1
      printf '%s %s\n' "$passed" "$failed" >"$dir/counts"
      printf '%s' "$errors" >"$dir/errors"
    ) &
    pids+=($!)
  done
  # Not a bare wait: that would wait for the batch process too, which runs until sl_batch_stop.
  wait "${pids[@]}" || true
  sl_batch_stop
  for i in "${!SECTIONS[@]}"; do
    dir="$SL_TMP/s$i"
    # read, not cat or $(<…): builtins, no process per section.
    IFS= read -r -d '' text <"$dir/out" || true
    printf '%s' "$text"
    if [ -f "$dir/counts" ]; then
      read -r p f <"$dir/counts"
      passed=$((passed + p)) failed=$((failed + f))
      IFS= read -r -d '' text <"$dir/errors" || true
      errors+=$text
    else
      failed=$((failed + 1))
      errors+="  FAIL: section ${SECTIONS[i]} aborted before its end\n"
      printf "  \033[0;31m✗\033[0m section %s aborted before its end\n" "${SECTIONS[i]}"
    fi
  done
}

# Shared by the suites that source this file (split so they run in parallel under
# script/test.sh's per-suite time budget). Call finish at the end of each suite.
finish() {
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

}
