import type { Git, Limit, Opts, Speed, State } from './types'

// The terminal's own 16-colour slots, so the line follows its theme in light and dark.
const ACCENT = '\x1b[0;35m'
const WHITE = '\x1b[0;39m'
const WARN = '\x1b[0;33m'
const DIM = '\x1b[0;90m'
const COOL = '\x1b[0;34m'
const ADD = '\x1b[0;32m'
const DEL = '\x1b[0;31m'
const RESET = '\x1b[0m'

const SEP = `${DIM} • ${RESET}`
// Narrower than this is a folded phone: the context meter goes even when it would fit, the % stays.
const FOLD_COLS = 60

/** printf "%.0f": ties go to the even neighbour. */
export function round(x: number) {
  const f = Math.floor(x)
  const d = x - f
  return d > 0.5 ? f + 1 : d < 0.5 ? f : f % 2 === 0 ? f : f + 1
}

export function formatTokens(t: number) {
  if (t >= 1e6) return `${(t / 1e6).toFixed(1)}M`
  if (t >= 1000) return `${Math.floor(t / 1000)}k`
  return `${t}`
}

export function truncate(s: string, max: number) {
  const chars = Array.from(s)
  return chars.length > max ? `${chars.slice(0, max).join('')}…` : s
}

export function formatReset(resets: string, now: number) {
  if (!/^[0-9]+$/.test(resets)) return ''
  const remaining = Number(resets) - now
  if (remaining <= 0) return 'now'
  if (remaining < 60) return '<1m'
  if (remaining < 3600) return `${Math.floor(remaining / 60)}m`
  const h = Math.floor(remaining / 3600)
  const m = Math.floor((remaining % 3600) / 60)
  return m > 0 ? `${h}h${m}m` : `${h}h`
}

function oscLink(url: string, text: string, opts: Opts) {
  return opts.osc8 ? `\x1b]8;;${url}\x07${text}\x1b]8;;\x07` : text
}

// █░ are block elements, which the terminal draws itself: crisp at any font size, unlike ▰▱; the ░ track reads without colour.
function meter(pct: number, fill: string) {
  const filled = Math.min(10, Math.floor((pct * 10 + 50) / 100))
  return `${fill}${'█'.repeat(filled)}${DIM}${'░'.repeat(10 - filled)}${RESET}`
}

export function ciGlyph(kind: '' | 'fail' | 'pending' | 'pass') {
  return kind === 'fail' ? `${DEL}✗${RESET}` : kind === 'pending' ? `${WARN}⏳${RESET}` : kind === 'pass' ? `${ADD}✓${RESET}` : ''
}

function formatCommitAge(secs: number) {
  let label: string
  if (secs < 60) label = 'just now'
  else if (secs < 3600) label = `${Math.floor(secs / 60)}m ago`
  else if (secs < 86400) {
    const h = Math.floor(secs / 3600)
    const m = Math.floor((secs % 3600) / 60)
    label = m > 0 ? `${h}h ${m}m ago` : `${h}h ago`
  } else label = `${Math.floor(secs / 86400)}d ago`
  return `${DIM}${label}${RESET}`
}

export function shortModel(full: string) {
  let short = full
  const m = full.match(/Claude ([0-9.]+ )?(.+)/)
  if (m) {
    const version = m[1] ?? ''
    short = `${m[2]}${version ? ` ${version.replace(/ $/, '')}` : ''}`
  }
  short = short.replace(/ \(1M context\)$/, '')
  const c = short.match(/^([A-Za-z])[A-Za-z]* ([0-9.]+)$/)
  return c ? `${c[1]!.toLowerCase()}${c[2]}` : short
}

function effortDisplay(level: string) {
  if (!level) return ''
  const e = level === 'xhigh' ? '(xh)' : level === 'max' ? '(max)' : `(${level[0]})`
  return `${ACCENT}${e}${RESET}`
}

const REX_GLYPHS: Record<string, string> = { ios: '📱', ipados: '📱', android: '📱', macos: '💻', windows: '🪟', linux: '🐧' }

/** One glyph per Rex app attached to the session, so you can see where it is open; unknown platforms by name. */
export function rexDisplay(platforms: string[] | undefined) {
  return (platforms ?? []).map(p => REX_GLYPHS[p] ?? `${DIM}${p}${RESET}`).join('')
}

// Last on line 1, so nothing after it shifts as it changes.
function speedDisplay(s: Speed | undefined) {
  if (!s) return ''
  if (s.blocked) return `${DEL}⏸ needs you${RESET}`
  // Just the number, muted: no spinner, no ⚡, no ~ on the estimate while a reply streams.
  const n = s.spin && s.est !== undefined ? s.est : s.rate
  return `${DIM}${n !== undefined ? n : '–'} tok/s${RESET}`
}

// Worktree and branch names past this end in an ellipsis.
const NAME_MAX = 30
const PHONE_NAME_MAX = 14

export function line2(s: State, opts: Opts) {
  const g = s.git
  const branch = g?.branch ?? ''
  let isWorktree = g?.isWorktree ?? false
  let wtName = g?.wtName ?? ''
  // Path-based detection runs even when git detection fails.
  if (!isWorktree && s.cwd) {
    const m = s.cwd.match(/^(.*)(\/\.claude\/worktrees\/|\/\.worktrees\/|\/\.worktree\/)([^/]+)/)
    if (m) {
      isWorktree = true
      wtName = m[3]!
    }
  }

  // One name per worktree: the branch when the directory is named after it, else the directory.
  const norm = (x: string) => x.replace(/[/-]/g, '').toLowerCase()
  const showWtName = isWorktree && wtName !== '' && norm(branch) !== norm(wtName)

  const sync = g
    ? [g.ahead > 0 ? `${WHITE}↑${g.ahead}${RESET}` : '', g.behind > 0 ? `${WHITE}↓${g.behind}${RESET}` : ''].filter(Boolean).join(' ')
    : ''
  const lines = g
    ? [g.added > 0 ? `${ADD}+${g.added}${RESET}` : '', g.removed > 0 ? `${DEL}-${g.removed}${RESET}` : ''].filter(Boolean).join(' ')
    : ''
  const web = g?.web ?? ''
  const link = (path: string, text: string) => (web ? oscLink(`${web}${path}`, text, opts) : text)
  const d = s.branchDiff
  const diff =
    d && d.files > 0
      ? ` ${[`${DIM}${d.files}f${RESET}`, d.added > 0 ? `${ADD}+${d.added}${RESET}` : '', d.removed > 0 ? `${DEL}-${d.removed}${RESET}` : ''].filter(Boolean).join(' ')}`
      : ''
  const base =
    branch && s.baseRef && s.baseRef !== branch && diff ? link(`/compare/${s.baseRef}...${branch}`, diff.trimStart()) : ''
  const age =
    g && g.commitEpoch > 0 && opts.now - g.commitEpoch < 18000 ? link(`/commit/${g.sha}`, formatCommitAge(opts.now - g.commitEpoch)) : ''
  // A folded phone cuts the worktree or branch name harder, so line 2 keeps the rest beside it.
  const nameMax = opts.cols > 0 && opts.cols < FOLD_COLS ? PHONE_NAME_MAX : NAME_MAX
  // On main the branch name says nothing; any other branch is shown.
  const branchText = branch === 'main' ? '' : link(`/tree/${branch}`, `${ACCENT}${truncate(branch, nameMax)}${RESET}`)

  let out = ''
  if (branch) {
    out = [showWtName ? link(`/tree/${branch}`, `${ACCENT}⎇ ${truncate(wtName, nameMax)}${RESET}`) : branchText, base].filter(Boolean).join(' ')
    if (sync) out += (out ? SEP : '') + sync
    const repo = isWorktree && g?.gitCommon ? g.gitCommon.replace(/\/\.git$/, '').split('/').pop()! : s.cwd.split('/').pop()!
    if (repo) out = `${link('', `${WHITE}${truncate(repo, 30)}${RESET}`)}${out ? SEP + out : ''}`
  }
  if (!out && isWorktree && wtName) out = `${DIM}⎇ ${truncate(wtName, nameMax)}${RESET}`
  if (lines) out += (out ? SEP : '') + lines
  if (age) out += (out ? SEP : '') + age
  return out
}

/** The apps a checkout is expected to run, by the directory that holds each. */
export const KNOWN_APPS: Record<string, string> = {
  'client-api': 'apps/backend/client-api',
  'patient-navigator': 'apps/frontend/patient-navigator',
  'provider-portal': 'apps/frontend/provider-portal',
  yoda: 'apps/frontend/yoda',
}

/** The app's name in the mod's rows; an app not listed keeps its own. */
export function appLabel(name: string) {
  switch (name) {
    case 'client-api': return 'api'
    case 'patient-navigator': return 'patient'
    case 'provider-portal': return 'provider'
    default: return name
  }
}

export function nodeAppUrl(name: string, port: string) {
  switch (name) {
    case 'client-api': return `https://dev.api.nestgenomics.com:${port}/graphql`
    case 'yoda': return `https://dev.yoda.nestgenomics.com:${port}`
    case 'patient-navigator': return `https://dev.app.nestgenomics.com:${port}`
    case 'provider-portal': return `https://dev.portal.nestgenomics.com:${port}`
    default: return `http://localhost:${port}`
  }
}

function line3(s: State, opts: Opts) {
  const limits = ([['S', s.rate5h], ['W', s.rate7d]] as [string, Limit][]).flatMap(([label, l]) => {
    if (l.pct === -1) return []
    const p = round(l.pct)
    if (p < 80) return []
    const reset = l.resets && l.resets !== 'null' ? ` ${DIM}↻${formatReset(l.resets, opts.now)}${RESET}` : ''
    return [oscLink('https://claude.ai/settings/usage', `${DIM}${label}${RESET} ${meter(p, DEL)} ${DEL}${p}%${RESET}${reset}`, opts)]
  })
  const apps = s.nodeApps.length
    ? `${ADD}${s.nodeApps
        .map(entry => {
          const i = entry.lastIndexOf(':')
          const port = entry.slice(i + 1)
          return /^[0-9]+$/.test(port) ? oscLink(nodeAppUrl(entry.slice(0, i), port), entry, opts) : entry
        })
        .join(' ')}${RESET}`
    : ''
  return [limits.join(SEP), apps].filter(Boolean).join(SEP)
}

// Display columns of one code point; a zero-width one (U+FE0F) is 0 here.
function wcwidth(cp: number) {
  if (cp === 0x200d || (cp >= 0xfe00 && cp <= 0xfe0f) || (cp >= 0x300 && cp <= 0x36f)) return 0
  const wide: [number, number][] = [
    [0x1100, 0x115f], [0x231a, 0x231b], [0x23e9, 0x23ec], [0x23f0, 0x23f0], [0x23f3, 0x23f3], [0x25fd, 0x25fe],
    [0x2614, 0x2615], [0x2648, 0x2653], [0x267f, 0x267f], [0x2693, 0x2693], [0x26a1, 0x26a1], [0x26aa, 0x26ab],
    [0x26bd, 0x26be], [0x26c4, 0x26c5], [0x26ce, 0x26ce], [0x26d4, 0x26d4], [0x26ea, 0x26ea], [0x26f2, 0x26f5],
    [0x26fa, 0x26fa], [0x26fd, 0x26fd], [0x2705, 0x2705], [0x270a, 0x270b], [0x2728, 0x2728], [0x274c, 0x274c],
    [0x274e, 0x274e], [0x2753, 0x2755], [0x2757, 0x2757], [0x2795, 0x2797], [0x27b0, 0x27b0], [0x27bf, 0x27bf],
    [0x2b1b, 0x2b1c], [0x2b50, 0x2b50], [0x2b55, 0x2b55], [0x2e80, 0xa4cf], [0xac00, 0xd7a3], [0xf900, 0xfaff],
    [0xfe30, 0xfe4f], [0xff00, 0xff60], [0xffe0, 0xffe6], [0x1f300, 0x1faff], [0x20000, 0x3fffd],
  ]
  return wide.some(([a, b]) => cp >= a && cp <= b) ? 2 : 1
}

const ESCAPES = /\x1b\[[0-9;]*m|\x1b\]8;;[^\x07]*\x07/g

/** Display columns of a line, ANSI and OSC 8 excluded; U+FE0F widens its base to emoji width. */
export function visibleWidth(s: string) {
  let w = 0
  for (const ch of s.replace(ESCAPES, '')) {
    const cp = ch.codePointAt(0)!
    w += cp === 0xfe0f ? 1 : wcwidth(cp)
  }
  return w
}

/** Clamps a line to `max` columns: escapes copied, an open link closed, … in the last column. */
export function fitLine(s: string, max: number) {
  if (max <= 0 || visibleWidth(s) <= max) return s
  const lim = max - 1
  const chars = Array.from(s)
  let out = ''
  let dw = 0
  let oscOpen = false
  for (let i = 0; i < chars.length; ) {
    if (chars[i] === '\x1b') {
      let j = i + 1
      if (chars[j] === ']') {
        while (j < chars.length && chars[j] !== '\x07') j++
        const seq = chars.slice(i, j + 1).join('')
        out += seq
        oscOpen = seq !== '\x1b]8;;\x07'
      } else {
        while (j < chars.length && !/[A-Za-z]/.test(chars[j]!)) j++
        out += chars.slice(i, j + 1).join('')
      }
      i = j + 1
      continue
    }
    const cw = Math.max(1, wcwidth(chars[i]!.codePointAt(0)!))
    if (dw + cw > lim) break
    out += chars[i]
    dw += cw
    i++
  }
  if (oscOpen) out += '\x1b]8;;\x07'
  return `${out}${RESET}…`
}

/** The statusline's text, every line newline-terminated, as statusline.sh prints it. */
export function render(s: State, opts: Opts) {
  let hidden = false
  try {
    hidden = new RegExp(opts.hideModelRegex).test(s.model)
  } catch {
    // An invalid pattern hides nothing, as a failed [[ =~ ]] does.
  }
  const effort = effortDisplay(s.effort)
  const modelSegment = [hidden ? '' : `${DIM}${shortModel(s.model)}${RESET}`, effort].filter(Boolean).join(' ')

  const pct = round(s.ctxPct)
  const [barColor, pctColor, warn] = pct >= 80 ? [DEL, DEL, ' ⚠️'] : pct >= 50 ? [WARN, WARN, ''] : [COOL, WHITE, '']
  // Padded to fixed widths so the line holds still while they change; everything after them would shift.
  const tokens = s.ctxCurrent > 0 ? ` ${DIM}(${formatTokens(s.ctxCurrent).padStart(4)})${RESET}` : ''
  const pctText = `${pctColor}${String(pct).padStart(3)}%${RESET}`
  const contextBar = `${meter(pct, barColor)} ${pctText}`
  let cache = ''
  if (s.ctxCurrent > 0 && s.ctxCacheRead > 0) {
    const cachePct = Math.floor((s.ctxCacheRead * 100) / s.ctxCurrent)
    if (cachePct < 80) cache = ` ${DIM}⚡${cachePct}%${RESET}`
  }
  const speed = speedDisplay(s.speed)
  const rex = rexDisplay(s.rex)

  // Optional segments shed on a narrow pane (a folded phone): the meter (the % stays), cache %, then token count.
  const line1 = (incTok: boolean, incCache: boolean, incSpeed = true, incBar = true) => {
    let l = `${WHITE}$${s.cost.toFixed(2)}${RESET}`
    if (modelSegment) l = `${modelSegment}${SEP}${l}`
    if (rex) l = `${rex} ${l}`
    l += `${SEP}${incBar ? contextBar : pctText.replace(/^(\x1b\[[0-9;]*m) +/, '$1')}`
    if (incTok) l += tokens
    l += warn
    if (incCache) l += cache
    if (incSpeed && speed) l += SEP + speed
    return l
  }

  const l2 = line2(s, opts)
  const l3 = line3(s, opts)

  if (opts.oneLine) {
    let one = line1(true, true, false)
    if (l2) one += SEP + l2
    if (l3) one += SEP + l3
    if (speed) one += SEP + speed
    // Too wide falls back to multi-line: a clipped one-liner is worse than two short lines.
    if (!(opts.cols > 0 && visibleWidth(one) > opts.cols)) return `${one}\n`
  }

  let l1 = line1(true, true)
  let f2 = l2
  let f3 = l3
  // A live readout clipped to "⚡ ⠼ …" is useless: on a pane too narrow for it (a folded phone) it gets a
  // row of its own, after the cheaper segments are shed.
  let speedRow = ''
  if (opts.cols > 0) {
    const shed = (incSpeed: boolean) => {
      for (const [tok, cache_, bar] of [[true, true, true], [true, true, false], [true, false, false], [false, false, false]] as const) {
        if (bar && opts.cols < FOLD_COLS) continue
        l1 = line1(tok, cache_, incSpeed, bar)
        if (visibleWidth(l1) <= opts.cols) return true
      }
      return false
    }
    if (!shed(true) && speed) {
      shed(false)
      speedRow = fitLine(speed, opts.cols)
    }
    l1 = fitLine(l1, opts.cols)
    if (f2) f2 = fitLine(f2, opts.cols)
    if (f3) f3 = fitLine(f3, opts.cols)
  }
  return [l1, speedRow, f2, f3].filter(Boolean).map(l => `${l}\n`).join('')
}
