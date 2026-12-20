import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register, Timer } from 'claude-code'

import type { Plan, Tree } from './types'

const PANE = 'alice-plans'
const TITLE = 'Plans'
const LIVE = ['in-progress', 'pr-pending', 'merge-pending']
const tree = atom({ plugin: 'alice', key: 'tree' } as const, null, { shape: 'tree-1' })
// Fold choices the person made, by plan file; absent means the default.
const folds = atom({ plugin: 'alice', key: 'folds' } as const, {}, { shape: 'folds-1' })

type Node = { key: string; title: string; checked: boolean; plan: Plan | null; done: number; total: number }

let root = ''
let watched: string[] = []
let seen = ''
let last = ''
let isBusy = false
let timer: Timer | undefined

const script = ($: EngineInterface, name: string) =>
  `${$.plugin.root}/skills/autopilot/scripts/${name}`

const run = async ($: EngineInterface, name: string, ...args: string[]) => {
  const ran = await $.process.run(['bash', script($, name), ...args], { cwd: root, timeoutMs: 20000 })
  return ran.exitCode === 0 ? ran.stdout.trim() : undefined
}

// Reads the tree again; false outside an autopilot repository.
const refresh = async ($: EngineInterface) => {
  const config = await $.process.run(['grep', '-Eq', '^## autopilot\r?$', `${root}/CLAUDE.md`], { cwd: root })
  if (config.exitCode !== 0) return false
  const json = await run($, 'ap-status.sh', '--json')
  if (json === undefined) return false
  if (json !== last) {
    last = json
    await update($, tree, () => JSON.parse(json) as Tree)
  }
  return true
}

// Plan files, the roadmap and row records: a listing of their folders changes when any of them does.
const signature = async ($: EngineInterface) => {
  const lists = await Promise.all(
    watched.map(dir =>
      $.fs.list(dir).then(
        entries => entries.map(one => `${one.name}:${one.mtimeMs}:${one.size}`).join(','),
        () => '',
      ),
    ),
  )
  return lists.join('|')
}

const watch = async ($: EngineInterface) => {
  const [glob, rows] = await Promise.all([run($, 'ap-config.sh', 'plan files'), run($, 'rowstate.sh', 'dir')])
  const base = (path: string) => path.split('/').filter(part => !/[*?[]/.test(part)).slice(0, -1)
  const plans = glob === undefined ? [] : [[root, ...base(glob)].join('/')]
  watched = [...new Set([...plans, `${root}/docs/autopilot`, rows ?? ''])].filter(Boolean)
  seen = await signature($)
  timer?.cancel()
  timer = $.clock.every(2000, async () => {
    if (isBusy) return
    isBusy = true
    try {
      const now = await signature($)
      if (now !== seen && (await refresh($))) seen = now
    } finally {
      isBusy = false
    }
  })
}

const isLive = (plan: Plan | null) => plan?.rows.some(row => LIVE.includes(row.status)) ?? false

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({ name: 'planpane', description: 'Show autopilot plan progress in a pane' })
    const top = await $.process.run(['git', 'rev-parse', '--show-toplevel'], { cwd: e.cwd })
    root = top.exitCode === 0 ? top.stdout.trim() : e.cwd
    if (await refresh($)) {
      await watch($)
      void $.ui.open({ id: PANE, title: TITLE })
    }

    return next(e)
  })

  on('command.run', { command: 'planpane' }, async $ => {
    if (!(await refresh($))) return { text: 'Not an autopilot repository: no plan pane.' }
    if (watched.length === 0) await watch($)
    await $.ui.open({ id: PANE, title: TITLE })

    return { text: 'Plan pane opened.' }
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text, Button, Progress } = $.ui.resolve(e)
    const shown = await read($, tree)
    const chosen = await read($, folds)
    if (!shown) return <Box />
    const nodes: Node[] = [
      ...shown.roadmap.map(item => ({ key: item.file, title: item.title, checked: item.checked, plan: item.plan, done: item.done, total: item.total })),
      ...shown.plans.map(plan => ({ key: plan.file, title: plan.file.split('/').pop() ?? plan.file, checked: false, ...plan, plan })),
    ]

    return (
      <Box flexDirection="column">
        {nodes.map(node => {
          const isOpen = node.plan !== null && (chosen[node.key] ?? isLive(node.plan))
          const figure = `${node.done}/${node.total}`

          return (
            <Box flexDirection="column">
              <Box flexDirection="row" gap={1}>
                {node.plan ? (
                  <Button
                    key={`fold:${node.key}`}
                    plain
                    label={isOpen ? '[-]' : '[+]'}
                    onPress={() => update($, folds, all => ({ ...all, [node.key]: !isOpen }))}
                  />
                ) : (
                  <Text>{'   '}</Text>
                )}
                <Text wrap="truncate-end">{node.title}</Text>
              </Box>
              {node.total > 0 ? (
                <Progress label={node.title} value={node.done} max={node.total} valueText={figure} />
              ) : (
                <Text dimColor>{node.checked ? 'done' : figure}</Text>
              )}
              {isOpen &&
                node.plan?.rows.map(row => (
                  <Text wrap="truncate-end" dimColor={row.state === 'done'}>
                    {'    '}
                    {row.state === 'done' ? '[x]' : '[ ]'} {row.id}
                    {row.status === row.state ? '' : ` (${row.status})`} {row.title}
                  </Text>
                ))}
            </Box>
          )
        })}
      </Box>
    )
  })
}
