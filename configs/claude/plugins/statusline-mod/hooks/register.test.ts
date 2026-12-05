import { test, expect, mock } from 'claude-code/testing'
import type { TestBody } from 'claude-code/testing'

test('writes the collected state at session start', async ($, on) => {
  mock.clock(on)
  const files = new Map<string, string>()
  const state = () => JSON.parse(files.get('/tmp/statusline-mod/sid.state') ?? 'null')

  on('session.start', () => ({ cwd: '/work/notes' }) as never)
  on('session.id', () => ({ value: 'sid' }) as never)
  on('session.cwd', () => ({ value: '/work/notes' }) as never)
  on('env.get', () => ({ value: undefined }) as never)
  on('fs.write', (_$, e) => {
    const { path, text } = e as { path: string; text: string }
    files.set(path, text)
    return { value: undefined } as never
  })
  on('fs.read', () => { throw new Error('ENOENT') })
  // Not a git repo and no package.json: nothing to collect beyond the directory.
  on('fs.exists', () => ({ value: false }) as never)
  on('process.run', () => ({ value: { exitCode: 1, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }) as never)

  await $.session.start({ cwd: '/work/notes' } as never)
  expect(state()).toEqual({ cwd: '/work/notes', baseRef: '', ci: '', nodeApps: [], speed: {}, osc8: false })
})

test('draws a set-up checkout\'s apps above the prompt on one line: running ones by name, down ones and a nested worktree\'s not at all', async ($, on) => {
  mock.clock(on)
  const cwd = '/work/nest'
  on('session.start', () => ({ cwd }) as never)
  on('session.id', () => ({ value: 'sid' }) as never)
  on('session.cwd', () => ({ value: cwd }) as never)
  on('env.get', () => ({ value: undefined }) as never)
  on('fs.write', () => ({ value: undefined }) as never)
  on('fs.read', () => { throw new Error('ENOENT') })
  const present = ['package.json', 'node_modules', 'apps/frontend/yoda', 'apps/backend/client-api']
  on('fs.exists', (_$, e) => ({ value: present.some(p => (e as { path: string }).path === `${cwd}/${p}`) }) as never)
  on('process.run', (_$, e) => {
    const [cmd, ...args] = (e as { argv: string[] }).argv
    const stdout =
      cmd === 'lsof' && args.includes('-iTCP')
        ? 'COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME\nnode 4242 nest 20u IPv6 0x1 0t0 TCP *:3113 (LISTEN)\nnode 5151 nest 20u IPv6 0x2 0t0 TCP *:47123 (LISTEN)\nnode 6161 nest 20u IPv6 0x3 0t0 TCP *:6006 (LISTEN)\n'
      : cmd === 'ps' && args[1] === '4242,5151,6161'
        ? ` 4242 node ${cwd}/apps/frontend/yoda/dev.server.js\n 5151 node /tmp/static-server.ts\n 6161 node ${cwd}/node_modules/.bin/storybook dev\n`
      // A server started from a worktree nested in this checkout belongs to that worktree.
      : cmd === 'lsof' && args.includes('4242,5151,6161')
        ? `p4242\nfcwd\nn${cwd}/apps/frontend/yoda\np5151\nfcwd\nn${cwd}/.worktrees/other-branch\np6161\nfcwd\nn${cwd}\n`
      : ''
    return { value: { exitCode: stdout ? 0 : 1, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  on('ui.render', { component: 'AbovePrompt' }, () => ({ type: 'Text', children: [] }) as never)

  await $.session.start({ cwd } as never)
  const tree = await $.ui.render({
    surface: 'terminal', component: 'AbovePrompt', requestId: 'r',
    props: { hasSurvey: false, isWorking: false, maxRows: 10, bodyColumns: 120 },
  } as never)

  const json = JSON.stringify(tree)
  expect(json).toContain('"yoda"')
  expect(json).toContain('"nest"')
  expect(json).not.toContain('https://')
  expect(json).not.toContain('47123')
  expect(json).not.toContain('client-api')
  expect(json).not.toContain('down')
})

test('draws nothing above the prompt while every app in a set-up checkout is down', async ($, on) => {
  mock.clock(on)
  const cwd = '/work/nest'
  on('session.start', () => ({ cwd }) as never)
  on('session.id', () => ({ value: 'sid' }) as never)
  on('session.cwd', () => ({ value: cwd }) as never)
  on('env.get', () => ({ value: undefined }) as never)
  on('fs.write', () => ({ value: undefined }) as never)
  on('fs.read', () => { throw new Error('ENOENT') })
  const present = ['package.json', 'node_modules', 'apps/frontend/yoda', 'apps/backend/client-api']
  on('fs.exists', (_$, e) => ({ value: present.some(p => (e as { path: string }).path === `${cwd}/${p}`) }) as never)
  on('process.run', () => ({ value: { exitCode: 1, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }) as never)
  on('ui.render', { component: 'AbovePrompt' }, () => ({ type: 'Text', children: [] }) as never)

  await $.session.start({ cwd } as never)
  const tree = await $.ui.render({
    surface: 'terminal', component: 'AbovePrompt', requestId: 'r',
    props: { hasSurvey: false, isWorking: false, maxRows: 10, bodyColumns: 120 },
  } as never)

  expect(tree).toMatchObject({ type: 'Text', children: [] })
})

test('takes the node servers from another session\'s fresh scan instead of running lsof itself', async ($, on) => {
  const at = mock.clock(on).now()
  const cwd = '/work/nest'
  const scan = [{ port: '3113', args: `node ${cwd}/apps/frontend/yoda/dev.server.js`, cwd: `${cwd}/apps/frontend/yoda` }]
  const ran: string[] = []
  on('session.start', () => ({ cwd }) as never)
  on('session.id', () => ({ value: 'sid' }) as never)
  on('session.cwd', () => ({ value: cwd }) as never)
  on('env.get', () => ({ value: undefined }) as never)
  on('fs.write', () => ({ value: undefined }) as never)
  on('fs.read', (_$, e) => {
    if (!(e as { path: string }).path.endsWith('/listeners.json')) throw new Error('ENOENT')
    return { value: JSON.stringify({ at, value: scan }) } as never
  })
  const present = ['package.json', 'node_modules', 'apps/frontend/yoda']
  on('fs.exists', (_$, e) => ({ value: present.some(p => (e as { path: string }).path === `${cwd}/${p}`) }) as never)
  on('process.run', (_$, e) => {
    ran.push((e as { argv: string[] }).argv[0]!)
    return { value: { exitCode: 1, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  on('ui.render', { component: 'AbovePrompt' }, () => ({ type: 'Text', children: [] }) as never)

  await $.session.start({ cwd } as never)
  const tree = await $.ui.render({
    surface: 'terminal', component: 'AbovePrompt', requestId: 'r',
    props: { hasSurvey: false, isWorking: false, maxRows: 10, bodyColumns: 120 },
  } as never)

  expect(JSON.stringify(tree)).toContain('"yoda"')
  expect(ran).not.toContain('lsof')
  expect(ran).not.toContain('ps')
})

const PR_URL = 'https://github.com/acme/app/pull/5186'

/** A git checkout on `branch` whose PR `gh` reports as `pr`, with `checks` and GraphQL's `graphql`; every `open` it is asked to run lands in `opened`. */
function prCheckout(on: Parameters<TestBody>[1], pr: object, checks: object[] = [], branch = 'feat/x', graphql: object = {}) {
  const cwd = '/work/app'
  const opened: string[] = []
  on('session.start', () => ({ cwd }) as never)
  on('session.id', () => ({ value: 'sid' }) as never)
  on('session.cwd', () => ({ value: cwd }) as never)
  on('env.get', () => ({ value: undefined }) as never)
  on('fs.write', () => ({ value: undefined }) as never)
  on('fs.read', () => { throw new Error('ENOENT') })
  on('fs.exists', (_$, e) => ({ value: (e as { path: string }).path === `${cwd}/.git` }) as never)
  on('process.run', (_$, e) => {
    const argv = (e as { argv: string[] }).argv
    const stdout =
      argv.includes('--show-current') ? `${branch}\n`
      : argv[0] === 'gh' && argv[2] === 'view' ? JSON.stringify({ url: PR_URL, title: 'Choose the default clinic', latestReviews: [], ...pr })
      : argv[0] === 'gh' && argv[2] === 'checks' ? JSON.stringify(checks)
      : argv[0] === 'gh' && argv[1] === 'api' ? JSON.stringify({ data: { repository: { pullRequest: { reviewThreads: { nodes: [] }, comments: { nodes: [] }, ...graphql } } } })
      : ''
    if (argv[0] === 'open') opened.push(argv[1]!)
    return { value: { exitCode: stdout ? 0 : 1, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  on('ui.render', { component: 'AbovePrompt' }, () => ({ type: 'Text', children: [] }) as never)
  return { cwd, opened }
}

const band = ($: Parameters<TestBody>[0]) =>
  $.ui.render({
    surface: 'terminal', component: 'AbovePrompt', requestId: 'r',
    props: { hasSurvey: false, isWorking: false, maxRows: 10, bodyColumns: 120 },
  } as never)

for (const [name, pr, icon, color, label] of [
  ['a draft', { state: 'OPEN', isDraft: true }, '\u{F4DD}', '"dimColor":true', ''],
  ['an open', { state: 'OPEN', isDraft: false }, '\u{F407}', '"color":"success"', ''],
  ['an approved', { state: 'OPEN', isDraft: false, reviewDecision: 'APPROVED' }, '\u{F407}', '"color":"success"', 'approved'],
  ['a merged', { state: 'MERGED', isDraft: false }, '\u{F419}', '"color":"merged"', ''],
  ['a closed', { state: 'CLOSED', isDraft: false }, '\u{F4DC}', '"color":"error"', ''],
] as const) {
  test(`draws ${name} PR above the prompt by its icon and colour${label ? `, "${label}" beside it` : ', no state label'}; its number and title link to the PR`, async ($, on) => {
    mock.clock(on)
    const { cwd } = prCheckout(on, pr)
    await $.session.start({ cwd } as never)
    const tree = await band($)
    const json = JSON.stringify(tree)
    expect(json).toContain('#5186')
    expect(json).toContain('"Choose the default clinic"')
    expect(json).toContain(`{"type":"Text","props":{${color}},"children":["${icon} "]}`)
    for (const word of ['open', 'draft', 'merged', 'closed']) expect(json).not.toContain(`"children":["${word}"]`)
    if (label) expect(json).toContain(`"${label}"`)
    expect(json.split(`"href":"${PR_URL}"`).length - 1).toBe(2)
  })
}

test('draws an open PR\'s CI beside it, and a press opens its checks', async ($, on) => {
  mock.clock(on)
  const { cwd, opened } = prCheckout(on, { state: 'OPEN', isDraft: false }, [{ name: 'ci', bucket: 'fail' }])
  await $.session.start({ cwd } as never)
  expect(JSON.stringify(await band($))).toContain('✗ CI')
  await $.ui.press({ plugin: 'statusline-mod', key: 'ci' } as never)
  expect(opened).toEqual([`${PR_URL}/checks`])
})

test('draws a running app as one press that opens its URL, never a Link or the URL itself', async ($, on) => {
  mock.clock(on)
  const cwd = '/work/nest'
  const opened: string[] = []
  on('session.start', () => ({ cwd }) as never)
  on('session.id', () => ({ value: 'sid' }) as never)
  on('session.cwd', () => ({ value: cwd }) as never)
  on('env.get', () => ({ value: undefined }) as never)
  on('fs.write', () => ({ value: undefined }) as never)
  on('fs.read', (_$, e) => {
    if (!(e as { path: string }).path.endsWith('/listeners.json')) throw new Error('ENOENT')
    return { value: JSON.stringify({ at: 0, value: [{ port: '3113', args: `node ${cwd}/apps/frontend/yoda/dev.server.js`, cwd: `${cwd}/apps/frontend/yoda` }] }) } as never
  })
  const present = ['package.json', 'node_modules', 'apps/frontend/yoda']
  on('fs.exists', (_$, e) => ({ value: present.some(p => (e as { path: string }).path === `${cwd}/${p}`) }) as never)
  on('process.run', (_$, e) => {
    const argv = (e as { argv: string[] }).argv
    if (argv[0] === 'open') opened.push(argv[1]!)
    return { value: { exitCode: 1, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  on('ui.render', { component: 'AbovePrompt' }, () => ({ type: 'Text', children: [] }) as never)

  await $.session.start({ cwd } as never)
  const json = JSON.stringify(await band($))
  expect(json).not.toContain('"Link"')
  expect(json).not.toContain('https://dev.yoda.nestgenomics.com:3113')
  await $.ui.press({ plugin: 'statusline-mod', key: 'app:yoda' } as never)
  expect(opened).toEqual(['https://dev.yoda.nestgenomics.com:3113'])
})

test('draws a folded phone\'s apps as names alone, no port or URL, and a press still opens the URL', async ($, on) => {
  mock.clock(on)
  const cwd = '/work/nest'
  const opened: string[] = []
  on('session.start', () => ({ cwd }) as never)
  on('session.id', () => ({ value: 'sid' }) as never)
  on('session.cwd', () => ({ value: cwd }) as never)
  on('env.get', () => ({ value: undefined }) as never)
  on('fs.write', () => ({ value: undefined }) as never)
  on('fs.read', (_$, e) => {
    if (!(e as { path: string }).path.endsWith('/listeners.json')) throw new Error('ENOENT')
    return { value: JSON.stringify({ at: 0, value: [{ port: '3113', args: `node ${cwd}/apps/frontend/yoda/dev.server.js`, cwd: `${cwd}/apps/frontend/yoda` }] }) } as never
  })
  const present = ['package.json', 'node_modules', 'apps/frontend/yoda']
  on('fs.exists', (_$, e) => ({ value: present.some(p => (e as { path: string }).path === `${cwd}/${p}`) }) as never)
  on('process.run', (_$, e) => {
    const argv = (e as { argv: string[] }).argv
    if (argv[0] === 'open') opened.push(argv[1]!)
    return { value: { exitCode: 1, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  on('ui.render', { component: 'AbovePrompt' }, () => ({ type: 'Text', children: [] }) as never)

  await $.session.start({ cwd } as never)
  const json = JSON.stringify(await $.ui.render({
    surface: 'terminal', component: 'AbovePrompt', requestId: 'r',
    props: { hasSurvey: false, isWorking: false, maxRows: 10, bodyColumns: 46 },
  } as never))
  expect(json).toContain('"yoda"')
  expect(json).not.toContain('3113"')
  expect(json).not.toContain('"https://dev.yoda.nestgenomics.com:3113"')
  await $.ui.press({ plugin: 'statusline-mod', key: 'app:yoda' } as never)
  expect(opened).toEqual(['https://dev.yoda.nestgenomics.com:3113'])
})

for (const [columns, max] of [[120, 50], [40, 32]] as const) {
  test(`cuts a long PR title to ${max} characters at ${columns} columns`, async ($, on) => {
    mock.clock(on)
    const { cwd } = prCheckout(on, { state: 'OPEN', isDraft: false, title: 'x'.repeat(200) })
    await $.session.start({ cwd } as never)
    const tree = await $.ui.render({
      surface: 'terminal', component: 'AbovePrompt', requestId: 'r',
      props: { hasSurvey: false, isWorking: false, maxRows: 10, bodyColumns: columns },
    } as never)
    const title = JSON.stringify(tree).match(/"(x+…)"/)?.[1] ?? ''
    expect(title.length).toBe(max)
  })
}

test('leads with the Linear ticket from a conventional PR title, linked to the issue, and drops the prefix', async ($, on) => {
  mock.clock(on)
  const { cwd } = prCheckout(on, { state: 'OPEN', isDraft: false, title: 'feat(NES-1234): Choose the default clinic' })
  await $.session.start({ cwd } as never)
  const json = JSON.stringify(await band($))
  expect(json).toContain('"NES-1234"')
  expect(json).toContain('"href":"https://linear.app/nest-genomics/issue/NES-1234"')
  expect(json).toContain(`"href":"${PR_URL}"`)
  expect(json).toContain('"Choose the default clinic"')
  expect(json).not.toContain('feat(')
  expect(json).not.toContain('#5186')
})

test('moves an open PR\'s status, CI and comments to a second line on a folded phone, and keeps them whole', async ($, on) => {
  mock.clock(on)
  const { cwd } = prCheckout(
    on,
    { state: 'OPEN', isDraft: false, reviewDecision: 'APPROVED', title: 'feat(NES-1234): Choose the default clinic for every new patient' },
    [{ name: 'ci', bucket: 'pass' }],
    'feat/x',
    { reviewThreads: { nodes: [{ isResolved: false }] } },
  )
  await $.session.start({ cwd } as never)
  const render = (bodyColumns: number) =>
    $.ui.render({ surface: 'terminal', component: 'AbovePrompt', requestId: 'r', props: { hasSurvey: false, isWorking: false, maxRows: 10, bodyColumns } } as never)
  const rows = (tree: unknown) => ((tree as { children: { children: unknown[] }[] }).children[0]!.children).filter(Boolean)
  const phone = await render(46)
  expect(rows(phone).length).toBe(2)
  const [line1, line2] = rows(phone).map(r => JSON.stringify(r))
  expect(line1).toContain('NES-1234')
  expect(line1).not.toContain('approved')
  for (const s of ['approved', '✓ CI', '💬 1 unresolved']) expect(line2).toContain(s)
  expect(rows(await render(160)).length).toBe(1)
})

test('marks a draft PR with the draft icon', async ($, on) => {
  mock.clock(on)
  const { cwd } = prCheckout(on, { state: 'OPEN', isDraft: true })
  await $.session.start({ cwd } as never)
  expect(JSON.stringify(await band($))).toContain('"\u{F4DD} "')
})

test('draws no PR above the prompt on a release branch, whose PR is the release candidate', async ($, on) => {
  mock.clock(on)
  const { cwd } = prCheckout(on, { state: 'OPEN', isDraft: false, title: 'Release candidate 2.52.0' }, [], 'release/2.52.0')
  await $.session.start({ cwd } as never)
  expect(await band($)).toMatchObject({ type: 'Text', children: [] })
})

test('draws a merge conflict on an open PR\'s line, and a press opens the PR', async ($, on) => {
  mock.clock(on)
  const { cwd, opened } = prCheckout(on, { state: 'OPEN', isDraft: false, mergeable: 'CONFLICTING', baseRefName: 'release/2.53.0' })
  await $.session.start({ cwd } as never)
  expect(JSON.stringify(await band($))).toContain('⚠ merge conflict with release/2.53.0')
  await $.ui.press({ plugin: 'statusline-mod', key: 'conflict' } as never)
  expect(opened).toEqual([PR_URL])
})

test('draws no conflict line while GitHub has yet to work out whether the PR merges', async ($, on) => {
  mock.clock(on)
  const { cwd } = prCheckout(on, { state: 'OPEN', isDraft: false, mergeable: 'UNKNOWN', baseRefName: 'release/2.53.0' })
  await $.session.start({ cwd } as never)
  expect(JSON.stringify(await band($))).not.toContain('merge conflict')
})

test('draws an open PR\'s unresolved threads on its line; a press on them opens the PR', async ($, on) => {
  mock.clock(on)
  const { cwd, opened } = prCheckout(
    on,
    { state: 'OPEN', isDraft: false },
    [],
    'feat/x',
    { reviewThreads: { nodes: [{ isResolved: false }, { isResolved: true }, { isResolved: false }] } },
  )
  await $.session.start({ cwd } as never)
  const json = JSON.stringify(await band($))
  expect(json).not.toContain('opened')
  expect(json).toContain('💬 2 unresolved')
  await $.ui.press({ plugin: 'statusline-mod', key: 'comments' } as never)
  expect(opened).toEqual([PR_URL])
})

test('counts the conversation\'s comments by people, leaving bots out, once every thread is resolved', async ($, on) => {
  mock.clock(on)
  const person = { author: { __typename: 'User' } }
  const { cwd } = prCheckout(on, { state: 'OPEN', isDraft: false }, [], 'feat/x', {
    reviewThreads: { nodes: [{ isResolved: true }] },
    comments: { nodes: [person, { author: { __typename: 'Bot' } }, person] },
  })
  await $.session.start({ cwd } as never)
  const json = JSON.stringify(await band($))
  expect(json).toContain('"💬 2"')
  expect(json).not.toContain('unresolved')
})

test('on Windows: state under %TEMP%, a backslash cwd matched as C:/..., servers found through PowerShell, a press opens through url.dll', async ($, on) => {
  mock.clock(on)
  const files = new Map<string, string>()
  const opened: string[] = []
  const env: Record<string, string> = { OS: 'Windows_NT', TEMP: 'C:\Users\me\AppData\Local\Temp' }
  on('session.start', () => ({ cwd: 'C:\work\shop' }) as never)
  on('session.id', () => ({ value: 'sid' }) as never)
  on('session.cwd', () => ({ value: 'C:\work\shop' }) as never)
  on('env.get', (_$, e) => {
    const { name, key } = e as { name?: string; key?: string }
    return { value: env[name ?? key ?? ''] } as never
  })
  on('fs.write', (_$, e) => {
    const { path, text } = e as { path: string; text: string }
    files.set(path, text)
    return { value: undefined } as never
  })
  on('fs.read', () => { throw new Error('ENOENT') })
  on('fs.exists', (_$, e) => ({ value: ['C:/work/shop/package.json'].includes((e as { path: string }).path) }) as never)
  on('process.run', (_$, e) => {
    const argv = (e as { argv: string[] }).argv
    if (argv[0] === 'rundll32.exe') opened.push(argv[2]!)
    // npm's shim runs the server by an absolute path into the project; another project's server is left out.
    const stdout = argv[0] === 'powershell.exe'
      ? '5173\t"C:\Program Files\nodejs\node.exe" "c:\work\shop\node_modules\.bin\\..\vite\bin\vite.js"\r\n4000\tnode C:\other\server.js\r\n'
      : ''
    return { value: { exitCode: stdout ? 0 : 1, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  on('ui.render', { component: 'AbovePrompt' }, () => ({ type: 'Text', children: [] }) as never)

  await $.session.start({ cwd: 'C:\work\shop' } as never)
  const state = JSON.parse(files.get('C:/Users/me/AppData/Local/Temp/statusline-mod/sid.state') ?? 'null')
  expect(state?.cwd).toBe('C:/work/shop')
  expect(state?.nodeApps).toEqual(['shop:5173'])
  expect([...files.keys()].some(p => p.startsWith('/tmp/'))).toBe(false)
  await $.ui.press({ plugin: 'statusline-mod', key: 'app:shop' } as never)
  expect(opened).toEqual(['http://localhost:5173'])
})
