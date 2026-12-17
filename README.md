# alice

In Claude Code 2.1.275 or later, add the marketplace and install alice from your session.

```text
/plugin install alice --marketplace GockBoBStudio/alice-plugin
```

To use a local clone, clone it anywhere and start a session from your project with the plugin path.

```sh
git clone https://github.com/GockBoBStudio/alice-plugin.git "$HOME/alice-plugin"
# Run from the project directory
claude --plugin-dir "$HOME/alice-plugin"
```

After installation, start a fresh Claude Code session in the project. Review commits on the current branch with one command.

```text
/alice:review
```

Review starts in fresh context at the merge base with the target (origin/HEAD → main → master). No setup or plan rows are required. It runs the target's `check` if configured and reports a skip otherwise. It returns a verdict without merging. You can also [specify a branch, commit range or PR number](skills/review/SKILL.md#lightweight-review).

For planned work, use `/alice:init` to configure design intent, checks and plan rows. Run `/alice:autopilot` to process remaining rows. Each row goes through [work](skills/work/SKILL.md) (executor implementation and submission report) and [review](skills/review/SKILL.md) (independent context and a [structured verdict](skills/review/verdict.md)). PR jobs use the same review skill.

| Review environment | Audience | Trigger | Verdict record | Merge |
|---|---|---|---|---|
| 1 Local | Solo work without PRs | autopilot | Row state in `.autopilot/` | `merge-row.sh` |
| 2 GitHub PR | GitHub users without a local alice session | PR event → [Actions setup](skills/review/github/README.md) | PR comment and check | Human or automatic on PASS |

Both environments share work and review skills, core gates (`review-gates.sh`) and verdict format. They differ in triggers and recording. Use local review for non-GitHub remotes. `/alice:init` asks which environment to use. See [setup](skills/autopilot/SETUP.md) for status line and executor settings.

## Model table

Tool and model choices vary by person and machine. Configure claude, codex, agy, cursor-agent and others in `~/.config/alice/models.tsv` (columns `도구 high mid 자문`). Without a table only claude runs. Executors prefer the tool with the highest remaining weekly quota percentage, breaking ties by row order. `/alice:init` detects local CLIs and proposes a table. Only enabled tools participate. High and mid select executor models by row grade. The advisory column supplies models for [consult](skills/consult/SKILL.md), which combines independent opinions, and adversarial review.

## Plugin development

Keep local installations on main and run `git pull` after merges. Use branches and PRs in a separate development clone so active autopilot sessions never read scripts being edited. Run individual suites with `skills/autopilot/scripts/selftest.sh <name>`. PR selftest CI runs the full suite.

## Report collection

Opt in per project via `/alice:init`. The main agent collects gate failures, executor anomalies, PR verdicts and PASS merges in one private Git repository shared across projects. It records operational mistakes and bugs discovered after merge with their causes. Collection defaults to off. Review [machine setup and data scope](skills/autopilot/SETUP.md#report-collection) first.

Request a [retrospective](skills/retro/SKILL.md) with a command such as `/alice:retro last month across all projects`. It compares recurring failures and missed bugs with the previous period and saves proposals for plugin and project improvements.
