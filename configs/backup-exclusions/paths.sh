#!/bin/bash
# Paths relative to $HOME. Sourced by script/backup-exclusions/mac/setup.sh.
# NO_BACKUP is churny state only: anything you would want restored (settings,
# skills, CLAUDE.md/AGENTS.md links, plugin lists, auth) must stay out of it,
# because a Time Machine exclusion on a parent drops everything beneath it.
# See README.md for the per-tool choices.

NO_BACKUP=(
  Library/Caches
  Library/pnpm

  .claude/{projects,file-history,todos,shell-snapshots,paste-cache,sessions,session-env,debug,cache,statsig,telemetry,backups,downloads,daemon,daemon.log,state}
  .claude/plugins/{cache,marketplaces}
  .local/share/claude
  .local/state/claude
  .cache/claude
  claude-otel-logs
  "Library/Application Support/Claude/"{vm_bundles,claude-code,claude-code-vm,claude-code-sessions,local-agent-mode-sessions,Cache,Cache.noindex,"Code Cache",GPUCache,DawnGraphiteCache,DawnWebGPUCache,GraphiteDawnCache,"Shared Dictionary",Crashpad,sentry}

  .codex/{sessions,archived_sessions,log,shell_snapshots,cache,.tmp,tmp,packages,vendor_imports,computer-use,generated_images,sqlite,models_cache.json}
  .codex/{logs_2,state_5}.sqlite{,-shm,-wal}
  .codex/plugins/cache
  "Library/Application Support/Codex"

  .local/share/opencode/{log,snapshot,shell,storage,tool-output,bin,repos,opencode.db,opencode.db-shm,opencode.db-wal}
  .local/state/opencode
  .cache/opencode
  .config/opencode/node_modules
  .opencode/{bin,node_modules}

  .cursor/{chats,projects,ai-tracking,acp-sessions,worktrees,extensions,statsig-cache.json}
  .cursor/plugins/{cache,marketplaces}
  .local/share/cursor-agent
  "Library/Application Support/Cursor/"{Cache,CachedData,CachedExtensionVSIXs,CachedProfilesData,"Code Cache",GPUCache,DawnGraphiteCache,DawnWebGPUCache,logs,Crashpad,sentry,process-monitor,AgentStores,Backups,User/globalStorage,User/workspaceStorage,User/History}
  "Library/Application Support/Antigravity/"{Cache,CachedData,"Code Cache",GPUCache,logs,Crashpad,User/globalStorage,User/workspaceStorage,User/History}

  .grokbot/{computer-use,attachment-staging,local-exec-daemon.log}
  "Library/Application Support/Grok Bot/"{Cache,"Code Cache",v8-code-cache,GPUCache,DawnGraphiteCache,DawnWebGPUCache,"Shared Dictionary",Crashpad,sentry,attachment-image-cache,link-favicon-cache,link-preview-cache,plugin-logo-cache,roster-avatars}
  "Library/Application Support/grok-bot-computer-use"

  "Library/Application Support/Zed/"{db,threads,external_agents,hang_traces,node,languages,prettier,debug_adapters,extensions}
  .pi/agent/sessions
  .local/state/herdr
  .config/herdr/{herdr-client.log,herdr-server.log}
)

NO_INDEX=(
  Library/Caches
  Library/pnpm
  "Library/Application Support/"{Claude,Claude-3p,Codex,Cursor,Antigravity,"Grok Bot",grok-bot-computer-use,Zed}
  .claude .claude.json .codex .cursor .gemini .grok .grokbot .pi .opencode
  .aider-desk .augment .cline .codeium .continue .copilot .factory .junie .kilocode .kiro .openhands .qwen .roo .trae .trae-cn
  .local/share/{claude,opencode,cursor-agent}
  .local/state/{claude,opencode,herdr}
  .cache/{claude,opencode}
  .config/{opencode,crush,goose,herdr}
  claude-otel-logs
)
