/** Dev servers drawn above the prompt; `port` absent for an app of this checkout that isn't running. */
export type Apps = { name: string; port?: string }[]

/** The branch's PR as drawn above the prompt; `ci` empty unless it is open. */
export type PrRow = {
  url: string; state: string; draft: boolean; review: string
  title?: string; conflict?: boolean; base?: string; createdAt?: string; unresolved?: number; comments?: number
  ci: '' | 'fail' | 'pending' | 'pass'
}

declare module 'claude-code' {
  interface PluginState {
    'statusline-mod': { apps: Apps; pr: PrRow | null }
  }
}
