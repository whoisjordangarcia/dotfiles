#!/usr/bin/env bash
# statusline_more_test.sh — second half of the statusline regression tests (widths, caching)
# Shared setup, helpers and the summary live in statusline_testlib.sh.
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)/statusline_testlib.sh"

# Width helpers, shared by the Width Fit and Token Rate sections.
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

t_worktree_false_positive_plain_repo() {
  # A plain (non-worktree) repo root must NOT be misflagged as a worktree.
  # Regression: --git-dir returns relative ".git", which never equals the
  # absolute --git-common-dir, so the repo was shown as "⎇ .git".
  PLAIN_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-plain.XXXXXX")
  (cd "$PLAIN_REPO" && git init -q -b main \
    && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init) >/dev/null
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  out=$(run_statusline_plain '{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"cwd":"'"$PLAIN_REPO"'","context_window":{"used_percentage":5}}')
  assert_not_contains "plain repo is not misflagged as a worktree" "$out" "⎇"
  assert_not_contains "plain repo on main hides the branch" "$out" "main"
  (cd "$PLAIN_REPO" && git checkout -q -b feature-x) >/dev/null
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  out=$(run_statusline_plain '{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"cwd":"'"$PLAIN_REPO"'","context_window":{"used_percentage":5}}')
  assert_contains "plain repo shows a non-main branch" "$out" "feature-x"
  (cd "$PLAIN_REPO" && git checkout -q -b jordan/NES-1234-a-very-long-branch-description) >/dev/null
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  out=$(run_statusline_plain '{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"cwd":"'"$PLAIN_REPO"'","context_window":{"used_percentage":5}}')
  assert_contains "long branch ends in an ellipsis at 30 chars" "$out" "jordan/NES-1234-a-very-long-br…"
  rm -rf "$PLAIN_REPO"
}
section t_worktree_false_positive_plain_repo

t_base_branch_detection() {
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
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  INPUT_BASE_MAIN='{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"session_id":"test-base-main","cwd":"'"$BASE_REPO"'","context_window":{"used_percentage":5}}'
  out=$(run_statusline_plain "$INPUT_BASE_MAIN")
  assert_not_contains "base branch label is not shown" "$out" "← main"
  assert_not_contains "older release branch not picked as base" "$out" "release/2.15.0"
  rm -rf "$BASE_REPO"
}
section t_base_branch_detection

t_base_branch_detection_2() {
  # Branch cut from the release tip (which is ahead of main) → release is nearer.
  BASE_REPO2=$(mktemp -d "${TMPDIR:-/tmp}/statusline-base.XXXXXX")
  (cd "$BASE_REPO2" && git init -q -b main \
    && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m A \
    && git update-ref refs/remotes/origin/main HEAD \
    && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m B \
    && git update-ref refs/remotes/origin/release/2.16.0 HEAD \
    && git checkout -q -b jordan/from-release \
    && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m C) >/dev/null
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  INPUT_BASE_REL='{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"session_id":"test-base-rel","cwd":"'"$BASE_REPO2"'","context_window":{"used_percentage":5}}'
  out=$(run_statusline_plain "$INPUT_BASE_REL")
  assert_not_contains "release base label is not shown" "$out" "release/2.16.0"
  rm -rf "$BASE_REPO2"
}
section t_base_branch_detection_2

t_base_branch_detection_3() {
  # Branch diff: a committed new file (+3) plus an uncommitted edit (+1) → 2f +4 against the base.
  DIFF_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-base.XXXXXX")
  (cd "$DIFF_REPO" && git init -q -b main && printf '1\n' >a.txt && git add a.txt \
    && git -c user.email=t@t -c user.name=t commit -q -m A \
    && git update-ref refs/remotes/origin/main HEAD \
    && git checkout -q -b jordan/diff && printf '1\n2\n3\n' >b.txt && git add b.txt \
    && git -c user.email=t@t -c user.name=t commit -q -m B \
    && printf '1\n2\n' >a.txt) >/dev/null
  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  INPUT_DIFF='{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"session_id":"test-diff","cwd":"'"$DIFF_REPO"'","context_window":{"used_percentage":5}}'
  out=$(run_statusline_plain "$INPUT_DIFF")
  assert_contains "branch diff counts committed and uncommitted work" "$out" "2f +4"
  assert_not_contains "branch diff omits a zero deletion count" "$out" "2f +4 -"
  assert_contains "uncommitted +/- still shown on its own" "$out" "• +1"
  out=$(run_statusline "$INPUT_DIFF")
  assert_contains "branch diff colours added lines green" "$out" "$(printf '\033[0;90m2f\033[0m \033[0;32m+4')"
  (cd "$DIFF_REPO" && git checkout -q -- a.txt && git checkout -q main) >/dev/null
  rm -rf "$STATUSLINE_TMPDIR/claude-statusline-git-cache"
  out=$(run_statusline_plain "$INPUT_DIFF")
  assert_not_contains "no branch diff on the base branch itself" "$out" "f +"
  rm -rf "$DIFF_REPO"
}
section t_base_branch_detection_3

t_pr_badge_removed() {
  printf "\n\033[0;35m━━━ PR Badge (removed) ━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  # The PR mod shows the PR; the statusline must not repeat it.
  PR_REPO=$(mktemp -d "${TMPDIR:-/tmp}/statusline-pr.XXXXXX")
  (cd "$PR_REPO" && git init -q -b jordan/pr-test \
    && git -c user.email=t@t -c user.name=t commit --allow-empty -q -m init) >/dev/null

  rm -rf "$STATUSLINE_TMPDIR"/claude-statusline-{git,pr}-cache
  seed_pr_cache "$PR_REPO" "jordan/pr-test" "https://github.com/org/repo/pull/4567" "OPEN" "true" "⏳"
  INPUT_PR='{"model":{"display_name":"x"},"cost":{"total_cost_usd":0},"session_id":"test-pr","cwd":"'"$PR_REPO"'","context_window":{"used_percentage":5}}'
  out=$(run_statusline_plain "$INPUT_PR")
  assert_not_contains "open PR renders no #number badge" "$out" "#4567"
  assert_contains "branch still shows with an open PR" "$out" "jordan/pr-test"
  rm -rf "$PR_REPO"
}
section t_pr_badge_removed

t_ssh_host_indicator_removed() {
  printf "\n\033[0;35m━━━ SSH Host Indicator (removed) ━━━━━━━━━━━━\033[0m\n"

  # The ⇢ host segment was dropped; SSH_CONNECTION must not resurrect it.
  out=$(echo "$INPUT_FULL" | env -u CLAUDE_EFFORT -u TMUX SSH_CONNECTION="10.0.0.9 51234 192.168.1.50 22" \
    HOSTNAME=testbox bash "$STATUSLINE" 2>/dev/null | strip_ansi)
  assert_not_contains "SSH session shows no host indicator" "$out" "⇢"
  assert_not_contains "SSH session shows no hostname" "$out" "testbox"
}
section t_ssh_host_indicator_removed

t_one_line_mode() {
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
}
section t_one_line_mode

t_node_apps_line_3() {
  printf "\n\033[0;35m━━━ Node Apps (line 3) ━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  # Cache stores plain "name:port" entries; the statusline wraps each in an
  # OSC 8 link at display time — Nest frontend apps map to their https dev
  # hostnames, client-api to its graphql endpoint, anything else to http://localhost:<port>.
  NODE_TEST_CWD=$(mktemp -d "/tmp/statusline-test-node-XXXXXX")
  mkdir -p "$STATUSLINE_TMPDIR/claude-statusline-node-cache"
  node_test_key=$(printf '%s' "$NODE_TEST_CWD" | md5 -q 2>/dev/null || printf '%s' "$NODE_TEST_CWD" | md5sum | cut -d' ' -f1)
  printf 'client-api:3000 patient-navigator:3602 provider-portal:3601 yoda:3603 storybook:6006' >"$STATUSLINE_TMPDIR/claude-statusline-node-cache/${node_test_key}_node"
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

  rm -rf "$NODE_TEST_CWD" "$STATUSLINE_TMPDIR/claude-statusline-node-cache/${node_test_key}_node"
}
section t_node_apps_line_3

t_width_fit_no_wrap_anti_double_render() {
  printf "\n\033[0;35m━━━ Width Fit (no-wrap / anti double-render) ━\033[0m\n"

  # A line wider than the pane wraps onto an extra terminal row Claude Code didn't
  # reserve — the tmux-over-SSH double render. Every emitted line must fit COLUMNS.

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
}
section t_width_fit_no_wrap_anti_double_render

t_width_fit_no_wrap_anti_double_render_2() {
  # A folded phone drops the meter even when the line would fit with it.
  out=$(run_cols "$INPUT_SONNET" 59 | strip_ansi)
  line1=$(echo "$out" | head -1)
  assert_not_contains "folded phone (<60 cols) drops the meter even when it fits" "$line1" "▰"
  assert_not_contains "folded phone drops the empty meter track too" "$line1" "▱"
  assert_contains "folded phone keeps context pct" "$line1" "3%"
  out=$(run_cols "$INPUT_SONNET" 60 | strip_ansi)
  assert_contains "meter shows from 60 cols" "$(echo "$out" | head -1)" "▱"
}
section t_width_fit_no_wrap_anti_double_render_2

t_width_fit_no_wrap_anti_double_render_3() {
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
}
section t_width_fit_no_wrap_anti_double_render_3

t_width_fit_no_wrap_anti_double_render_4() {
  # Emoji-width regression: ⚠️ (>80% ctx) and ⚡ render as 2 display columns but
  # 1–2 codepoints. The fit math must measure display columns (wc -L), or these
  # lines overflow the pane by one and wrap. INPUT_HIGH_CTX carries the ⚠️ glyph.
  for wcol in 52 50 48 40; do
    out=$(run_cols "$INPUT_HIGH_CTX" "$wcol" | strip_ansi)
    assert_within_cols "high-ctx (⚠️) line 1 fits ${wcol}-col pane" "$(echo "$out" | head -1)" "$wcol"
  done
}
section t_width_fit_no_wrap_anti_double_render_4

t_width_fit_no_wrap_anti_double_render_5() {
  # Line 3 (rate limits) is clamped too — uses no OSC 8 / node cache, so this is a
  # deterministic no-wrap check for the third line in any terminal.
  out=$(run_cols "$INPUT_RATE_HIGH" 10 | strip_ansi)
  line3=$(echo "$out" | tail -1)
  assert_within_cols "line 3 fits a 10-col pane" "$line3" 10
  assert_contains "line 3 hard-clamp appends ellipsis" "$line3" "…"
}
section t_width_fit_no_wrap_anti_double_render_5

t_width_fit_no_wrap_anti_double_render_6() {
  # fit_line's OSC 8 handling: when it cuts through a hyperlink it must close it so
  # link state can't bleed into later output. Force a link-capable terminal
  # (TERM_PROGRAM=ghostty, no TMUX) so node links are actually emitted.
  NODE_W_CWD=$(mktemp -d "/tmp/statusline-test-nodew-XXXXXX")
  mkdir -p "$STATUSLINE_TMPDIR/claude-statusline-node-cache"
  node_w_key=$(printf '%s' "$NODE_W_CWD" | md5 -q 2>/dev/null || printf '%s' "$NODE_W_CWD" | md5sum | cut -d' ' -f1)
  printf 'client-api:3000 patient-navigator:3602 provider-portal:3601 yoda:3603' >"$STATUSLINE_TMPDIR/claude-statusline-node-cache/${node_w_key}_node"
  INPUT_NODE_W='{"model":{"display_name":"Claude Opus 4.6"},"cost":{"total_cost_usd":0.10,"total_duration_ms":30000},"session_id":"test-nodew","cwd":"'"$NODE_W_CWD"'","context_window":{"context_window_size":200000,"used_percentage":3}}'
  out_raw=$(echo "$INPUT_NODE_W" | env -u CLAUDE_EFFORT -u TMUX TERM_PROGRAM=ghostty STATUSLINE_COLS=40 bash "$STATUSLINE" 2>/dev/null)
  line3_raw=$(echo "$out_raw" | tail -1)
  assert_within_cols "line 3 node apps fit a 40-col pane" "$line3_raw" 40
  assert_contains "clamped line 3 closes the OSC 8 link" "$line3_raw" $']8;;\007'
  rm -rf "$NODE_W_CWD" "$STATUSLINE_TMPDIR/claude-statusline-node-cache/${node_w_key}_node"
}
section t_width_fit_no_wrap_anti_double_render_6

t_token_rate() {
  printf "\n\033[0;35m━━━ Token Rate ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m\n"

  # The mod's shared state carries tok/s; it rides on line 1 instead of a row of its own.
  mkdir -p "$STATUSLINE_TMPDIR/statusline-mod"
  printf '{"cwd":"/tmp","speed":{"rate":42}}' >"$STATUSLINE_TMPDIR/statusline-mod/test-speed.state"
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
  rm -f "$STATUSLINE_TMPDIR/statusline-mod/test-speed.state"
}
section t_token_rate

t_output_structure() {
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
}
section t_output_structure

t_ai_stats_cache() {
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
}
section t_ai_stats_cache

run_sections
finish
