import type { Apps } from '../../types'
import { KNOWN_APPS } from './render.ts'
import type { Diff, Git, Io, Pr } from './types'

const out = async (io: Io, argv: string[], cwd: string) => (await io.run(argv, cwd)).stdout.trim()

/** git@host:owner/repo.git, ssh://git@host/owner/repo or https://host/owner/repo.git → https://host/owner/repo. */
export function webUrl(remote: string) {
  const m = remote.match(/^(?:git@([^:]+):|ssh:\/\/(?:[^@]+@)?([^/:]+)(?::[0-9]+)?\/|https?:\/\/(?:[^@]+@)?([^/]+)\/)(.+?)(?:\.git)?\/?$/)
  return m ? `https://${m[1] ?? m[2] ?? m[3]}/${m[4]}` : ''
}

export type TermVars = Partial<Record<'TMUX' | 'TERM_PROGRAM' | 'TERM' | 'VTE_VERSION' | 'WT_SESSION' | 'KONSOLE_VERSION', string>>

/** Whether the terminal draws OSC 8 links; elsewhere the escapes print as text. Inside tmux it is the
 * client's terminal that matters, named by `tmux display -p '#{client_termname}'`. */
export function osc8Supported(v: TermVars, tmuxClientTerm: string) {
  const terms = /ghostty|kitty|wezterm|iterm|alacritty|foot|rio|contour/i
  if (v.TMUX) return terms.test(tmuxClientTerm)
  return (
    ['ghostty', 'iTerm.app', 'WezTerm', 'rio', 'vscode', 'Hyper'].includes(v.TERM_PROGRAM ?? '') ||
    terms.test(v.TERM ?? '') ||
    Number(v.VTE_VERSION ?? 0) >= 5000 ||
    !!v.WT_SESSION ||
    !!v.KONSOLE_VERSION
  )
}

/** " N files changed, A insertions(+), D deletions(-)": any count may be absent. */
function shortstat(text: string): Diff {
  const n = (re: RegExp) => Number(text.match(re)?.[1] ?? 0)
  return { files: n(/([0-9]+) files? changed/), added: n(/([0-9]+) insertion/), removed: n(/([0-9]+) deletion/) }
}

/** The branch's whole diff against where it left `baseRef`, uncommitted work included: what its PR would show. */
export async function collectBranchDiff(io: Io, cwd: string, baseRef: string): Promise<Diff | undefined> {
  const mb = baseRef && (await out(io, ['git', 'merge-base', `origin/${baseRef}`, 'HEAD'], cwd))
  return mb ? shortstat(await out(io, ['git', 'diff', '--shortstat', mb], cwd)) : undefined
}

/** Git state of `cwd`, or undefined when `cwd` is not a repo root (as statusline.sh checks). */
export async function collectGit(io: Io, cwd: string): Promise<Git | undefined> {
  if (!cwd || !(await io.exists(`${cwd}/.git`))) return undefined

  const branch = await out(io, ['git', '-c', 'core.useBuiltinFSMonitor=false', 'branch', '--show-current'], cwd)
  // Both absolute: a bare --git-dir is ".git" at a repo root and would misflag every repo as a worktree.
  const gitDir = await out(io, ['git', 'rev-parse', '--path-format=absolute', '--git-dir'], cwd)
  const gitCommon = await out(io, ['git', 'rev-parse', '--path-format=absolute', '--git-common-dir'], cwd)

  let isWorktree = false
  let wtName = ''
  if (gitDir && gitCommon && gitDir !== gitCommon) {
    isWorktree = true
    const m = cwd.match(/(\/\.claude\/worktrees\/|\/\.worktrees\/|\/\.worktree\/)([^/]+)(\/|$)/)
    wtName = m ? m[2]! : gitDir.split('/').pop()!
  }

  let ahead = 0
  let behind = 0
  const upstream = await out(io, ['git', 'rev-list', '--left-right', '--count', 'HEAD...@{upstream}'], cwd)
  if (upstream) [ahead, behind] = upstream.split(/\s+/).map(n => Number(n) || 0) as [number, number]

  const { added, removed } = shortstat(await out(io, ['git', 'diff', '--shortstat', 'HEAD'], cwd))

  const [epoch = '', sha = ''] = (await out(io, ['git', 'log', '-1', '--format=%ct %H'], cwd)).split(' ')
  const commitEpoch = Number(epoch) || 0
  const web = webUrl(await out(io, ['git', 'remote', 'get-url', 'origin'], cwd))

  return { branch, gitCommon, isWorktree, wtName, ahead, behind, added, removed, commitEpoch, sha, web }
}

/**
 * The base `branch` was most plausibly cut from: the candidate whose merge-base is fewest commits
 * behind HEAD. Semver release branches are tried first so they win exact-distance ties.
 */
export async function collectBaseRef(io: Io, cwd: string, branch: string) {
  if (!branch) return ''
  const releases = (await out(io, ['git', 'branch', '-r', '--list', 'origin/release/*', '--sort=-version:refname'], cwd))
    .split('\n')
    .map(r => r.trim())
    .filter(r => /\/release\/[0-9]+\.[0-9]+\.[0-9]+$/.test(r))
    .slice(0, 5)
  let baseRef = ''
  let best = -1
  for (const ref of [...releases, 'origin/stg', 'origin/main', 'origin/master']) {
    const mb = await out(io, ['git', 'merge-base', ref, 'HEAD'], cwd)
    if (!mb) continue
    const dist = await out(io, ['git', 'rev-list', '--count', `${mb}..HEAD`], cwd)
    if (!dist) continue
    if (best < 0 || Number(dist) < best) {
      best = Number(dist)
      baseRef = ref.replace(/^origin\//, '')
    }
  }
  return baseRef
}

export async function collectPr(io: Io, cwd: string, branch: string): Promise<Pr> {
  const json = await out(io, ['gh', 'pr', 'view', branch, '--json', 'url,title,state,isDraft,reviewDecision,latestReviews,mergeable,baseRefName,createdAt'], cwd)
  try {
    const p = JSON.parse(json)
    // reviewDecision is empty unless branch protection requires reviews, so fall back to each reviewer's latest.
    const states: string[] = (p.latestReviews ?? []).map((r: { state?: string }) => r.state ?? '')
    const review =
      p.reviewDecision || (states.includes('CHANGES_REQUESTED') ? 'CHANGES_REQUESTED' : states.includes('APPROVED') ? 'APPROVED' : '')
    // mergeable is UNKNOWN while GitHub recomputes it after a push; only CONFLICTING counts.
    return {
      url: p.url ?? '', title: p.title ?? '', state: p.state ?? '', draft: p.isDraft === true, review,
      conflict: p.mergeable === 'CONFLICTING', base: p.baseRefName ?? '', createdAt: p.createdAt ?? '',
      ...(p.state === 'OPEN' ? await collectPrComments(io, cwd, p.url ?? '') : {}),
    }
  } catch {
    return { url: '', state: '', draft: false, review: '' }
  }
}

// Review threads' resolution isn't in `gh pr view`'s fields, so GraphQL; the last 100 of each is plenty.
const PR_COMMENTS = `query($o: String!, $r: String!, $n: Int!) { repository(owner: $o, name: $r) { pullRequest(number: $n) {
  reviewThreads(last: 100) { nodes { isResolved } } comments(last: 100) { nodes { author { __typename } } } } } }`

async function collectPrComments(io: Io, cwd: string, url: string): Promise<{ unresolved?: number; comments?: number }> {
  const m = url.match(/^https:\/\/github\.com\/([^/]+)\/([^/]+)\/pull\/([0-9]+)$/)
  if (!m) return {}
  const json = await out(io, ['gh', 'api', 'graphql', '-f', `query=${PR_COMMENTS}`, '-f', `o=${m[1]}`, '-f', `r=${m[2]}`, '-F', `n=${m[3]}`], cwd)
  try {
    const pr = JSON.parse(json).data.repository.pullRequest
    return {
      unresolved: pr.reviewThreads.nodes.filter((t: { isResolved: boolean }) => !t.isResolved).length,
      comments: pr.comments.nodes.filter((c: { author?: { __typename?: string } }) => c.author?.__typename !== 'Bot').length,
    }
  } catch {
    return {}
  }
}

export async function collectCi(io: Io, cwd: string, branch: string): Promise<'' | 'fail' | 'pending' | 'pass'> {
  // gh exits non-zero while checks are pending; its JSON is still on stdout.
  // `bucket` is gh's own rollup of each check's state; `pr checks` has no `conclusion` field.
  const json = await out(io, ['gh', 'pr', 'checks', branch, '--json', 'name,bucket'], cwd)
  let checks: { bucket?: string }[]
  try {
    checks = JSON.parse(json)
  } catch {
    return ''
  }
  if (!Array.isArray(checks) || !checks.length) return ''
  const any = (...buckets: string[]) => checks.some(c => buckets.includes(c.bucket ?? ''))
  if (any('fail', 'cancel')) return 'fail'
  if (any('pending')) return 'pending'
  if (any('pass', 'skipping')) return 'pass'
  return ''
}

const NESTED_WORKTREE = /^\/(?:\.claude\/worktrees|\.worktrees|\.worktree)\//

function inProject(text: string, cwd: string) {
  const i = text.indexOf(cwd)
  return i >= 0 && !NESTED_WORKTREE.test(text.slice(i + cwd.length))
}

/** A node process listening on TCP, with what tells which checkout it belongs to. */
export type Listener = { port: string; args: string; cwd: string }

/** Every node server listening on the machine, in three processes however many there are: each lsof
 * walks every process's open files, so one per server cost seconds under load. */
export async function scanListeners(io: Io): Promise<Listener[]> {
  if (io.windows) return scanListenersWindows(io)
  const lsof = (await io.run(['lsof', '-a', '-c', 'node', '-iTCP', '-sTCP:LISTEN', '-P', '-n'])).stdout
  const listening = [
    ...new Set(
      lsof
        .split('\n')
        .map(l => l.trim().split(/\s+/))
        .filter(c => c[0] === 'node' && /^[0-9]+$/.test(c[1] ?? ''))
        .map(c => `${c[1]} ${c[8] ?? ''}`),
    ),
  ]
    .map(row => {
      const [pid = '', addr = ''] = row.split(' ')
      return { pid, port: addr.match(/[0-9]+$/)?.[0] ?? '' }
    })
    .filter(l => l.port)
  if (!listening.length) return []

  const pids = [...new Set(listening.map(l => l.pid))].join(',')
  const args = new Map<string, string>()
  for (const line of (await io.run(['ps', '-p', pids, '-o', 'pid=,args='])).stdout.split('\n')) {
    const m = line.match(/^\s*([0-9]+)\s+(.*)$/)
    if (m) args.set(m[1]!, m[2]!.trim())
  }
  const cwds = new Map<string, string>()
  let pid = ''
  for (const line of (await io.run(['lsof', '-a', '-d', 'cwd', '-p', pids, '-Fpn'])).stdout.split('\n')) {
    if (line.startsWith('p')) pid = line.slice(1)
    else if (line.startsWith('n/')) cwds.set(pid, line.slice(1))
  }
  return listening.map(l => ({ port: l.port, args: args.get(l.pid) ?? '', cwd: cwds.get(l.pid) ?? '' }))
}

// One PowerShell run: node.exe's command lines, then the listening sockets they own. Windows has no
// portable way to read another process's cwd, so a server is matched on its command line alone, which
// npm's and npx's shims fill with absolute paths into the project.
const WINDOWS_LISTENERS = [
  '$ErrorActionPreference = "SilentlyContinue"',
  '$cmd = @{}',
  "Get-CimInstance Win32_Process -Filter \"Name = 'node.exe'\" | ForEach-Object { $cmd[[int]$_.ProcessId] = $_.CommandLine }",
  'Get-NetTCPConnection -State Listen | Where-Object { $cmd.ContainsKey([int]$_.OwningProcess) } |',
  '  ForEach-Object { "$($_.LocalPort)`t$($cmd[[int]$_.OwningProcess])" } | Sort-Object -Unique',
].join('\n')

async function scanListenersWindows(io: Io): Promise<Listener[]> {
  const r = await io.run(['powershell.exe', '-NoProfile', '-NonInteractive', '-Command', WINDOWS_LISTENERS])
  return r.stdout
    .split(/\r?\n/)
    .map(line => line.split('\t'))
    .filter(([port = '']) => /^[0-9]+$/.test(port))
    .map(([port = '', args = '']) => ({
      port,
      // `"C:\proj\node_modules\.bin\\..\vite\bin\vite.js"` → C:/proj/...: inProject compares against a slashPath cwd.
      args: args.replace(/\\+/g, '/').replace(/\b[a-z]:\//g, d => d.toUpperCase()),
      cwd: '',
    }))
}

/** Node servers listening from inside `cwd`, as sorted "name:port" entries, one per name. */
export async function collectNodeApps(io: Io, cwd: string) {
  return nodeAppsIn(await scanListeners(io), cwd)
}

export function nodeAppsIn(listeners: Listener[], cwd: string) {
  const entries: string[] = []
  for (const { port, args, cwd: procCwd } of listeners) {
    // Only apps belonging to the current project directory, and not to a worktree nested inside it.
    if (!inProject(args, cwd) && !inProject(procCwd, cwd)) continue
    const combined = `${args} ${procCwd}`
    let name =
      combined.match(/.*apps\/backend\/([^/ ]*)/)?.[1] ??
      combined.match(/.*apps\/frontend\/([^/]*)/)?.[1] ??
      args.match(/.*nx\.js run ([^:]*):/)?.[1] ??
      ''
    // Plain Next.js/Vite projects are named after the directory, so their server still shows.
    if (!name) name = cwd.split('/').pop() ?? ''
    if (name) entries.push(`${name}:${port}`)
  }
  const seen = new Set<string>()
  return entries
    .sort((a, b) => a.split(':')[0]!.localeCompare(b.split(':')[0]!) || a.localeCompare(b))
    .filter(e => {
      const name = e.split(':')[0]!
      if (seen.has(name)) return false
      seen.add(name)
      return true
    })
}

// Only running apps: a set-up checkout's known apps first, in KNOWN_APPS order, then running ones the list doesn't know.
export async function appRows(io: Io, cwd: string, running: string[]): Promise<Apps> {
  const ports = new Map(running.map(e => [e.slice(0, e.lastIndexOf(':')), e.slice(e.lastIndexOf(':') + 1)]))
  const rows: Apps = []
  if (await io.exists(`${cwd}/node_modules`)) {
    for (const [name, dir] of Object.entries(KNOWN_APPS)) {
      if (await io.exists(`${cwd}/${dir}`)) rows.push({ name, port: ports.get(name) })
    }
  }
  for (const [name, port] of ports) if (!rows.some(r => r.name === name)) rows.push({ name, port })
  return rows.filter(r => r.port)
}
