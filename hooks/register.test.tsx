import type { On } from 'claude-code'
import { expect, mock, test } from 'claude-code/testing'

const PANE = {
  plugin: 'alice',
  component: 'Pane',
  requestId: 'alice-plans',
  props: {
    title: 'Plans',
    isFocused: false,
    bodyColumns: 60,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 40 },
    view: {},
  },
} as const

const row = (id: string, state: 'open' | 'done', status: string = state) => ({ id, title: `goal ${id}`, state, status })
const TREE = {
  roadmap: [
    {
      checked: false,
      file: 'docs/autopilot/plan_now.md',
      title: 'Current work',
      plan: { file: 'docs/autopilot/plan_now.md', rows: [row('n1', 'done'), row('n2', 'open', 'in-progress')], done: 1, total: 2 },
      done: 1,
      total: 2,
    },
    {
      checked: false,
      file: 'docs/autopilot/plan_later.md',
      title: 'Later work',
      plan: { file: 'docs/autopilot/plan_later.md', rows: [row('l1', 'open')], done: 0, total: 1 },
      done: 0,
      total: 1,
    },
    { checked: true, file: 'docs/autopilot/plan_gone.md', title: 'Finished work', plan: null, done: 0, total: 0 },
  ],
  plans: [{ file: 'docs/autopilot/plan_loose.md', rows: [row('x1', 'open')], done: 0, total: 1 }],
}

type Seen = { opened: string[]; status: string[] }

// Stands for the engine: ap-status answers from `answers` (one per call, the last repeats); listings from `listing`.
const engine = (on: On, answers: object[], listing: { name: string }, hasAutopilot = true) => {
  const seen: Seen = { opened: [], status: [] }
  const clock = mock.clock(on)
  let calls = 0
  on('command.register', () => ({ value: { command: 'planpane' } }))
  on('ui.open', (_, e) => {
    seen.opened.push(e.id)
    return { value: { isPlaced: true } }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('process.run', (_, e) => {
    if (e.argv[0] === 'git') return { value: { exitCode: 0, stdout: '/repo\n', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
    if (e.argv[0] === 'grep') {
      expect(e.argv[3]).toBe('/repo/CLAUDE.md')
      return { value: { exitCode: hasAutopilot ? 0 : 1, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
    }
    const name = String(e.argv[1]).split('/').pop()
    if (name === 'ap-status.sh') {
      const answer = answers[Math.min(calls++, answers.length - 1)]
      seen.status.push(name)
      return { value: { exitCode: 0, stdout: JSON.stringify(answer), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
    }
    const out = name === 'ap-config.sh' ? 'docs/autopilot/plan_*.md' : '/repo/.autopilot/rows'
    return { value: { exitCode: 0, stdout: out, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  // The session may start below the top level: only paths from the repository root are answered.
  on('fs.list', (_, e) => {
    if (!String(e.path).startsWith('/repo/')) throw new Error(`ENOENT ${e.path}`)
    return { value: [{ name: listing.name, kind: 'file', size: 1, mtimeMs: 1, isLink: false }] }
  })
  return { ...seen, clock }
}

const texts = async (ui: { findAll: (q: { type: string }) => Promise<{ text: string }[]> }) =>
  (await ui.findAll({ type: 'Text' })).map(one => one.text)

test('outside an autopilot repository the status script is skipped and nothing opens', async ($, on) => {
  const seen = engine(on, [TREE], { name: 'a' }, false)
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true })
  expect(seen.status).toEqual([])
  expect(seen.opened).toEqual([])
  const ran = await $.command.run({
    command: 'planpane',
    args: '',
    origin: { kind: 'composer' },
    presentation: { isFullscreen: true, columns: 160 },
  })
  expect(seen.status).toEqual([])
  expect(seen.opened).toEqual([])
  expect(JSON.stringify(ran)).toContain('Not an autopilot repository')
})

test('the plan with the live row is expanded and the rest folded, on every surface', async ($, on) => {
  const seen = engine(on, [TREE], { name: 'a' })
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true })
  expect(seen.status).toEqual(['ap-status.sh'])
  expect(seen.opened).toEqual(['alice-plans'])
  for (const surface of ['terminal', 'desktop', 'vscode', 'mobile'] as const) {
    const ui = await $.ui.mount({ ...PANE, surface })
    const shown = (await texts(ui)).join('\n')
    expect(shown).toContain('goal n2')
    expect(shown).toContain('in-progress')
    expect(shown).not.toContain('goal l1')
    expect(shown).not.toContain('goal x1')
    expect((await ui.find({ key: 'fold:docs/autopilot/plan_now.md' }))?.text).toBe('[-]')
    expect((await ui.find({ key: 'fold:docs/autopilot/plan_later.md' }))?.text).toBe('[+]')
    expect(await ui.find({ key: 'fold:docs/autopilot/plan_loose.md' })).toBeDefined()
    expect(await ui.find({ key: 'fold:docs/autopilot/plan_gone.md' })).toBeUndefined()
    expect(shown).toContain('Finished work')
    expect(shown).toContain('done')
    expect(shown).not.toContain('0/0')
    await ui.unmount()
  }
})

test('[+] unfolds a plan and [-] folds it', async ($, on) => {
  engine(on, [TREE], { name: 'a' })
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true })
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'fold:docs/autopilot/plan_later.md' })
  expect((await texts(ui)).join('\n')).toContain('goal l1')
  await ui.press({ key: 'fold:docs/autopilot/plan_now.md' })
  expect((await texts(ui)).join('\n')).not.toContain('goal n2')
  await ui.unmount()
})

test('progress shows per plan and roadmap item', async ($, on) => {
  engine(on, [TREE], { name: 'a' })
  await $.session.start({ cwd: '/repo', surface: 'desktop', isInteractive: true })
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  const bars = (await texts(ui)).join('\n')
  expect(bars).toContain('1/2')
  expect(bars).toContain('0/1')
  await ui.unmount()
  const phone = await $.ui.mount({ ...PANE, surface: 'mobile' })
  expect((await phone.findAll({ type: 'Progress' })).map(one => one.text)).toEqual([
    expect.stringContaining('1/2'),
    expect.stringContaining('0/1'),
    expect.stringContaining('0/1'),
  ])
  await phone.unmount()
})

test('a changed plan or row file redraws the tree', async ($, on) => {
  const later = { ...TREE, plans: [{ file: 'docs/autopilot/plan_loose.md', rows: [row('x1', 'open', 'in-progress')], done: 0, total: 1 }] }
  const listing = { name: 'a' }
  const { clock } = engine(on, [TREE, later], listing)
  await $.session.start({ cwd: '/repo/skills', surface: 'terminal', isInteractive: true })
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await clock.advance(5000)
  expect((await texts(ui)).join('\n')).not.toContain('goal x1')
  listing.name = 'b'
  await clock.advance(2500)
  expect((await texts(ui)).join('\n')).toContain('goal x1')
  await ui.unmount()
})
