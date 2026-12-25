// The statusLine command: payload on stdin, the statusline on stdout. Renders every run from the
// payload plus what the statusline-mod plugin collected (/tmp/statusline-mod/<session id>.state), so
// it needs no git, gh or lsof of its own; without that file (mod not loaded) it collects them itself
// behind statusline.sh's caches. statusline_test.sh drives it through cli/statusline.sh.
import { execFileSync, spawn } from 'node:child_process'
import { createHash } from 'node:crypto'
import { appendFileSync, existsSync, mkdirSync, openSync, readFileSync, renameSync, statSync, utimesSync, writeFileSync, writeSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

import { collectRexApps, collectBaseRef, collectBranchDiff, collectCi, collectGit, collectNodeApps, collectPr, osc8Supported } from '../hooks/statusline/collect.ts'
import { fromPayload } from '../hooks/statusline/payload.ts'
import { ciGlyph, render } from '../hooks/statusline/render.ts'
import type { Io, Shared, State } from '../hooks/statusline/types.ts'

const io: Io = {
  run: async (argv, cwd) => {
    try {
      return { exitCode: 0, stdout: execFileSync(argv[0]!, argv.slice(1), { cwd, env: process.env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }) }
    } catch (e) {
      const err = e as { status?: number; stdout?: string }
      return { exitCode: err.status ?? 1, stdout: err.stdout ?? '' }
    }
  },
  exists: async path => existsSync(path),
}

// A let: --batch renders many payloads in one process, each at its own time.
let now = Math.floor(Date.now() / 1000)
const md5 = (s: string) => createHash('md5').update(s).digest('hex')
const age = (file: string) => (existsSync(file) ? now - Math.floor(statSync(file).mtimeMs / 1000) : Infinity)
const write = (file: string, text: string) => {
  mkdirSync(file.replace(/\/[^/]*$/, ''), { recursive: true })
  writeFileSync(`${file}.${process.pid}`, text)
  renameSync(`${file}.${process.pid}`, file)
}


async function fetchPr(cwd: string, branch: string, file: string) {
  const p = await collectPr(io, cwd, branch)
  // No PR is four empty fields, as statusline.sh wrote it.
  write(file, p.url ? [p.url, p.state, String(p.draft), p.review].join('\t') : '\t\t\t')
}
async function fetchCi(cwd: string, branch: string, file: string) {
  write(file, ciGlyph(await collectCi(io, cwd, branch)))
}

// Stale-while-revalidate: a stale file is served and refreshed by a detached child (touching it claims
// the refresh so concurrent runs don't stack fetches); only a missing one is fetched in-line.
async function swr(file: string, ttl: number, kind: 'pr' | 'ci', cwd: string, branch: string) {
  const a = age(file)
  if (a < ttl) return
  if (a === Infinity) return kind === 'pr' ? fetchPr(cwd, branch, file) : fetchCi(cwd, branch, file)
  utimesSync(file, new Date(), new Date())
  spawn(process.execPath, [fileURLToPath(import.meta.url), '--refresh', kind, cwd, branch, file], { detached: true, stdio: 'ignore' }).unref()
}

if (process.argv[2] === '--refresh') {
  const [, , , kind, cwd, branch, file] = process.argv as string[]
  await (kind === 'pr' ? fetchPr(cwd!, branch!, file!) : fetchCi(cwd!, branch!, file!))
  process.exit(0)
}

/** One render: the payload as it came on stdin, against process.env and the clock as they are now. */
async function main(raw: string): Promise<string> {
  now = Math.floor(Date.now() / 1000)
  // The caches' root. Only the tests set STATUSLINE_TMPDIR: a scratch dir per run, so they neither read nor wipe a live
  // session's caches, and their sections can run side by side.
  const TMP = process.env.STATUSLINE_TMPDIR || '/tmp'
  const PR_DIR = `${TMP}/claude-statusline-pr-cache`
  const GIT_DIR = `${TMP}/claude-statusline-git-cache`
  let input: any = {}
  try {
    input = JSON.parse(raw) ?? {}
  } catch {
    // Malformed input still renders, as statusline.sh survives a failed jq.
  }
  const state: State = { ...fromPayload(input, process.env.CLAUDE_EFFORT ?? ''), baseRef: '', ci: '', nodeApps: [] }

  // ai-stats reads plan limits from the whole payload; one history line per 5 minutes at most.
  // Either window alone counts: Claude Code 2.1.325 sends seven_day without five_hour.
  if (state.rate5h.pct !== -1 || state.rate7d.pct !== -1) {
    const stats = `${process.env.XDG_CACHE_HOME || `${process.env.HOME}/.cache`}/ai-stats`
    write(`${stats}/statusline.json`, raw)
    if (age(`${stats}/limits.log`) >= 300) appendFileSync(`${stats}/limits.log`, `${now} ${state.rate5h.pct} ${state.rate7d.pct}\n`)
  }

  const cwd = state.cwd
  let shared: Shared | undefined
  const sid = typeof input.session_id === 'string' ? input.session_id : ''
  const stateFile = `${TMP}/statusline-mod/${sid}.state`
  if (sid && existsSync(stateFile)) {
    try {
      const s = JSON.parse(readFileSync(stateFile, 'utf8')) as Shared
      if (s.cwd === cwd) shared = s
    } catch {
      // Mid-write: collect this run instead.
    }
  }

  // A spinner only ticks while its file does; a session killed mid-reply mustn't leave one spinning.
  if (shared?.speed?.spin && age(stateFile) > 3) shared.speed = { rate: shared.speed.rate }
  // The mod draws running dev servers and the PR above the prompt, so the line leaves them out.
  if (shared) Object.assign(state, shared, { nodeApps: [], pr: undefined, ci: '' })
  else if (cwd && existsSync(cwd)) {
    const key = md5(cwd)
    const gitFile = `${GIT_DIR}/${key}_git.json`
    if (age(gitFile) < 10) state.git = JSON.parse(readFileSync(gitFile, 'utf8')) ?? undefined
    else {
      state.git = await collectGit(io, cwd)
      write(gitFile, JSON.stringify(state.git ?? null))
    }
    const branch = state.git?.branch ?? ''
    if (branch) {
      const baseFile = `${GIT_DIR}/${key}_base`
      if (age(baseFile) < 600) state.baseRef = readFileSync(baseFile, 'utf8')
      else write(baseFile, (state.baseRef = await collectBaseRef(io, cwd, branch)))
      const diffFile = `${GIT_DIR}/${key}_diff.json`
      if (state.baseRef !== branch) {
        if (age(diffFile) < 10) state.branchDiff = JSON.parse(readFileSync(diffFile, 'utf8')) ?? undefined
        else {
          state.branchDiff = await collectBranchDiff(io, cwd, state.baseRef)
          write(diffFile, JSON.stringify(state.branchDiff ?? null))
        }
      }

      const prFile = `${PR_DIR}/${md5(`${cwd}:${branch}`)}`
      await swr(prFile, 120, 'pr', cwd, branch)
      const [url = '', prState = '', draft = '', review = ''] = readFileSync(prFile, 'utf8').split('\t')
      if (url) state.pr = { url, state: prState, draft: draft === 'true', review }
      if (url && prState === 'OPEN') {
        await swr(`${prFile}_ci`, 60, 'ci', cwd, branch)
        state.ci = readFileSync(`${prFile}_ci`, 'utf8')
      }
    }
    const nodeFile = `${TMP}/claude-statusline-node-cache/${key}_node`
    if (existsSync(`${cwd}/package.json`) || existsSync(nodeFile)) {
      if (age(nodeFile) >= 30) write(nodeFile, (await collectNodeApps(io, cwd)).join(' '))
      state.nodeApps = readFileSync(nodeFile, 'utf8').split(' ').filter(Boolean)
    }
  }

  // The mod's Rex apps, or without it a 5s cache per pane: the rex call isn't paid on every refresh.
  const block = process.env.REX_BLOCK ?? ''
  if (!shared && block) {
    const rexFile = `${TMP}/claude-statusline-rex-cache/${md5(block)}`
    if (age(rexFile) >= 5) write(rexFile, (await collectRexApps(io, block)).join(' '))
    state.rex = readFileSync(rexFile, 'utf8').split(' ').filter(Boolean)
  }

  // Detected and cached by the mod; worked out here only without it.
  let osc8 = shared?.osc8
  if (osc8 === undefined) {
    const client = process.env.TMUX ? (await io.run(['tmux', 'display', '-p', '#{client_termname}'])).stdout : ''
    osc8 = osc8Supported(process.env, client)
  }

  // Claude Code sets COLUMNS to the terminal width for each run, so a folding phone reflows on the next tick.
  // It draws the line indented 2 columns, which the fit leaves room for. STATUSLINE_COLS is the line's own budget.
  const termCols = Number(process.env.COLUMNS || 0) || 0
  const cols = Number(process.env.STATUSLINE_COLS || 0) || (termCols > 2 ? termCols - 2 : termCols)

  return render(state, {
    cols,
    oneLine: !!process.env.STATUSLINE_ONE_LINE,
    osc8,
    hideModelRegex: process.env.STATUSLINE_HIDE_MODEL_REGEX ?? 'Opus 4\\.8.*1M',
    now,
  })
}

if (process.argv[2] === '--batch') await batch()
else process.stdout.write(await main(readFileSync(0, 'utf8')))

/** Test-only (statusline_testlib.sh): one process renders many payloads, so a suite doesn't start bun ~100 times.
 * stdin carries one line per render, "<request file>\t<reply fifo>"; the request file is NUL-separated: the payload,
 * then every KEY=VALUE of the environment that render runs in. The reply is "0" + the output with its trailing
 * newlines dropped (as statusline.sh's `$(…)` drops them) + NUL, or "1" + NUL when the render threw. */
async function batch() {
  const fds = new Map<string, number>()
  let buf = ''
  for await (const chunk of process.stdin) {
    buf += chunk
    let nl: number
    while ((nl = buf.indexOf('\n')) >= 0) {
      const [req = '', reply = ''] = buf.slice(0, nl).split('\t')
      buf = buf.slice(nl + 1)
      let out: string
      try {
        const [raw = '', ...env] = readFileSync(req, 'utf8').split('\0')
        for (const k of Object.keys(process.env)) delete process.env[k]
        for (const kv of env) {
          const eq = kv.indexOf('=')
          if (eq > 0) process.env[kv.slice(0, eq)] = kv.slice(eq + 1)
        }
        out = `0${(await main(raw)).replace(/\n+$/, '')}`
      } catch {
        out = '1'
      }
      let fd = fds.get(reply)
      if (fd === undefined) fds.set(reply, (fd = openSync(reply, 'w')))
      writeSync(fd, `${out}\0`)
    }
  }
}
