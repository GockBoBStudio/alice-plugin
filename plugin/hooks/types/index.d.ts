export type Row = { id: string; title: string; state: 'open' | 'done'; status: string }
export type Plan = { file: string; rows: Row[]; done: number; total: number }
export type Item = {
  checked: boolean
  file: string
  title: string
  plan: Plan | null
  done: number
  total: number
}
// What `ap-status.sh --json` prints.
export type Tree = { roadmap: Item[]; plans: Plan[] }

declare module 'claude-code' {
  interface PluginState {
    alice: {
      tree: Shaped<Tree | null>
      folds: Shaped<Record<string, boolean>>
    }
  }
}
