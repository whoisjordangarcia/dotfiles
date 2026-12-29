if [[ -n "$SSH_CONNECTION" ]]; then export TERM=xterm-256color; fi

# Any ssh-* entry in shell-integration-features makes ghostty's shell
# integration define an `ssh` wrapper that runs "$GHOSTTY_BIN_DIR/ghostty +ssh".
# cmux embeds libghostty and reads the same ghostty config, but ships its
# ghostty CLI in Contents/Resources/bin while pointing GHOSTTY_BIN_DIR at
# Contents/MacOS (upstream Ghostty.app's layout) — so the wrapper calls a binary
# that isn't there and every `ssh` dies with "no such file or directory".
# Drop the ssh-* features when that binary is missing, so the wrapper is never
# defined and `ssh` stays the real one. Nothing is lost under cmux: it already
# pins TERM to xterm-256color, which is all ssh-env would have set. Real
# Ghostty.app is untouched, and this self-heals if cmux fixes the path.
# Must run before the first prompt — that's when ghostty's deferred init
# defines the wrapper.
if [[ -n "$GHOSTTY_BIN_DIR" && ! -x "$GHOSTTY_BIN_DIR/ghostty" ]]; then
  _ghostty_feats=(${(s:,:)GHOSTTY_SHELL_FEATURES})
  _ghostty_feats=(${_ghostty_feats:#ssh-*})
  GHOSTTY_SHELL_FEATURES="${(j:,:)_ghostty_feats}"
  unset _ghostty_feats
fi

# Claude Code marks the shells it spawns with CLAUDE_CODE_CHILD_SESSION so a
# nested `claude` knows not to persist a transcript over its parent's. Any
# long-lived daemon started from inside the Bash tool — GhostMux or a tmux
# server — captures that marker in its own env and hands it to every pane it
# opens from then on, so unrelated shells inherit it and every `claude` launched
# from one silently runs with saving off ("Transcript saving is off — inherited
# CLAUDE_CODE_CHILD_SESSION marker"). zsh reads this file only for interactive
# shells, and the Bash tool runs a *non*-interactive `zsh -c` against a snapshot,
# so in practice the marker is stale by the time we get here. Strip it once at
# the choke point rather than per-multiplexer: the poison can
# come from any of them (it was GhostMux once).
#
# SESSION_ID goes too — a stale id would mis-attribute a new session's events to
# the dead parent. Accepted cost: a deliberately nested interactive session (say
# `zsh -i` straight from the Bash tool) loses the marker that would have stopped
# it clobbering its parent's transcript. Rare enough to trade for this, and the
# alternative (CLAUDE_CODE_FORCE_SESSION_PERSISTENCE=1) forces persistence for
# genuinely nested runs too, which is the bug pointed the other way.
unset CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_SESSION_ID

# Keep $PATH entries unique so re-sourcing this file (e.g. `reload`) is
# idempotent — without this, every prepend in .zshrc.{envvars,paths} stacks
# another duplicate copy onto PATH.
typeset -U path PATH

# defaults
export OPENCODE_DISABLE_FREE_MODELS=1
source ~/.zshrc-modules/.zshrc.history
source ~/.zshrc-modules/.zshrc.init
source ~/.zshrc-modules/.zshrc.plugins
source ~/.zshrc-modules/.zshrc.envvars
source ~/.zshrc-modules/.zshrc.aliases
source ~/.zshrc-modules/.zshrc.functions
source ~/.zshrc-modules/.zshrc.paths
source ~/.zshrc-modules/.zshrc.appearance
source ~/.zshrc-modules/.zshrc.vim-mode

#export PATH="$HOME/.pyenv/shims:$PATH"

# Custom man pages for dotfiles
export MANPATH="$HOME/dev/dotfiles/configs/man:$MANPATH"

# secrets
[[ -f ~/.zshrc-modules/.zshrc.sec ]] && source ~/.zshrc-modules/.zshrc.sec
[[ -f ~/.zshrc-sec ]] && source ~/.zshrc-sec

# Work mode: touch ~/.zshrc-work-mode to enable
if [[ -f ~/.zshrc-work-mode ]]; then
    [[ -f ~/.zshrc-modules/.zshrc.work ]] && source ~/.zshrc-modules/.zshrc.work
else
    [[ -f ~/.zshrc-modules/.zshrc.personal ]] && source ~/.zshrc-modules/.zshrc.personal
fi

export GPG_TTY=$TTY
export PATH="$HOME/.local/bin:$PATH"
export PATH="$HOME/.cargo/bin:$PATH" # cargo-installed tools (sonic-tui)

# bun completions (BUN_INSTALL is exported in .zshrc.envvars; defaults to ~/.bun)
[ -s "${BUN_INSTALL:-$HOME/.bun}/_bun" ] && source "${BUN_INSTALL:-$HOME/.bun}/_bun"

# glr — "go latest release": fetch, switch to the highest release/X.Y.Z on
# origin, carrying any uncommitted changes (tracked + untracked) along via stash.
# When already on the latest release, rebase local commits onto origin (pull --rebase).
alias glr='() {
  git fetch origin --prune --quiet || { echo "glr: fetch failed" >&2; return 1 }
  local latest=$(git branch -r --list "origin/release/*" | sed "s@^[ *+]*origin/@@" | grep -E "^release/[0-9]+\.[0-9]+\.[0-9]+$" | sort -V | tail -1)
  [[ -z "$latest" ]] && { echo "glr: no release/X.Y.Z on origin" >&2; return 1 }
  if [[ "$(git symbolic-ref --quiet --short HEAD)" == "$latest" ]]; then
    local stashed=0
    if [[ -n "$(git status --porcelain)" ]]; then
      git stash push --include-untracked --message "glr auto-stash" && stashed=1
    fi
    if ! git rebase "origin/$latest"; then
      echo "glr: rebase onto origin/$latest hit conflicts — resolve & '"'"'git rebase --continue'"'"' (or '"'"'git rebase --abort'"'"')" >&2
      [[ $stashed == 1 ]] && echo "glr: your changes are safe in the stash — '"'"'git stash pop'"'"' once the rebase settles" >&2
      return 1
    fi
    if [[ $stashed == 1 ]]; then
      git stash pop || { echo "glr: stash pop conflicts — resolve, then git stash drop" >&2; return 1 }
      echo "glr: rebased $latest onto origin with your changes re-applied"
    else
      echo "glr: rebased $latest onto origin/$latest"
    fi
    return 0
  fi
  if git worktree list --porcelain | grep -q "^branch refs/heads/$latest$"; then
    echo "glr: $latest is checked out in another worktree:" >&2
    git worktree list | grep "\[$latest\]" | sed "s/^/       /" >&2
    echo "     cd there instead of switching here." >&2; return 1
  fi
  local stashed=0
  if [[ -n "$(git status --porcelain)" ]]; then
    git stash push --include-untracked --message "glr auto-stash" && stashed=1
  fi
  if ! git switch "$latest"; then
    echo "glr: switch failed" >&2
    [[ $stashed == 1 ]] && echo "glr: restore with: git stash pop" >&2
    return 1
  fi
  git merge --ff-only "origin/$latest" --quiet 2>/dev/null
  if [[ $stashed == 1 ]]; then
    git stash pop || { echo "glr: stash pop conflicts — resolve, then git stash drop" >&2; return 1 }
    echo "glr: on $latest with your changes re-applied"
  else
    echo "glr: on $latest (was clean)"
  fi
}'

# mise — runtime version manager (node, python, ...). Owns its own PATH shims,
# so no hardcoded install paths here. No-op on machines without it.
command -v mise &>/dev/null && eval "$(mise activate zsh)"

# >>> grok installer >>>
export PATH="$HOME/.grok/bin:$PATH"
fpath=(~/.grok/completions/zsh $fpath)
autoload -Uz compinit && compinit -C
# <<< grok installer <<<

# One browser for everything: agent-browser gives EVERY session name its own Chrome
# instance, so an unset session silently spawns a second browser ("default") alongside
# whatever a script pinned. Added 2026-08-30.
export AGENT_BROWSER_SESSION=main

# opencode
export PATH="$HOME/.opencode/bin:$PATH"
