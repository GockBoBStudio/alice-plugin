# alice

## Quickstart

### Requirements

| Item | Requirement |
|---|---|
| Claude Code | 2.1.275 or later |
| OS | macOS or Linux (Windows is not supported) |
| Tools on PATH | `git`, `jq`, `perl`, `python3` |
| Optional | `gh` (GitHub PR review environment) |

### Install

```text
/plugin marketplace add GockBoBStudio/alice-plugin
/plugin install alice@alice-plugin
```

The marketplace installs only the contents of `plugin/`. Start a fresh Claude Code session in your project afterwards.

### Set up the project

Run `/alice:init`. It writes the `## autopilot` settings into CLAUDE.md, proposes checks and a model table, and asks which review environment to use.

### Write a plan

Put plan rows in the plan files glob (`plan files`, for example `docs/autopilot/plan_*.md`). A complete three-row example, also kept as [docs/examples/plan_example.md](docs/examples/plan_example.md):

```markdown
## Rows
- [ ] ex1 Add a health endpoint: GET /health returns 200 and {"status":"ok"}. — accept: npm test -- health — depends: none — area: src/server.js, test/health.test.js — grade: low — kind: feature
- [ ] ex2 Log each request: write method, path and status to the log at info level. — accept: npm test -- request-log — depends: ex1 — area: src/logger.js, test/request-log.test.js — grade: mid
- [ ] ex3 Document the endpoints in the README. — accept: grep -q "GET /health" README.md — depends: ex1, ex2 — area: README.md — grade: low
```

`accept` is the command that proves the row, `depends` lists row IDs that must merge first (or `none`), and `area` limits the files the row may edit.
The optional `kind` field selects the executor principles for the row. Use `feature`, `bug`, `refactor`, or `ops`, or omit the field to use the default principles.

### Run

Type `/alice:autopilot`. Each remaining row is implemented by an executor, reviewed in a separate context and merged when the verdict is PASS. Success looks like this: the plan file has no unchecked rows left, every row has a merge commit `Record completion: <row>` on the target branch, and autopilot ends with a report of rows merged and rows held.

Set optional run budgets under `## autopilot` in CLAUDE.md. `max rows` caps new rows per run and `max parallel` caps active rows. Both keys are unset by default. `quota unknown` defaults to `allow`. Set it to `hold` to exclude executors that would otherwise be eligible without a quota reading. See the [setup guide](plugin/skills/autopilot/SETUP.md) for details.

## Overview

To use a local clone instead of the marketplace, clone it anywhere and start a session from your project with the plugin path.

```sh
git clone https://github.com/GockBoBStudio/alice-plugin.git "$HOME/alice-plugin"
# Run from the project directory
claude --plugin-dir "$HOME/alice-plugin"
```

After installation, start a fresh Claude Code session in the project. Review commits on the current branch with one command.

```text
/alice:review
```

Review starts in fresh context at the merge base with the target (origin/HEAD → main → master). No setup or plan rows are required. It runs the target's `check` if configured and reports a skip otherwise. It returns a verdict without merging. You can also [specify a branch, commit range or PR number](plugin/skills/review/SKILL.md#lightweight-review).

For planned work, use `/alice:init` to configure design intent, checks and plan rows. Run `/alice:autopilot` to process remaining rows. Each row goes through [work](plugin/skills/work/SKILL.md) (executor implementation and submission report) and [review](plugin/skills/review/SKILL.md) (independent context and a [structured verdict](plugin/skills/review/verdict.md)). PR jobs use the same review skill.

| Review environment | Audience | Trigger | Verdict record | Merge |
|---|---|---|---|---|
| 1 Local | Solo work without PRs | autopilot | Row state in `.autopilot/` | `merge-row.sh` |
| 2 GitHub PR | GitHub users without a local alice session | PR event → [Actions setup](plugin/skills/review/github/README.md) | PR comment and check | Human or automatic on PASS |

Both environments share work and review skills, core gates (`review-gates.sh`) and verdict format. They differ in triggers and recording. Use local review for non-GitHub remotes. `/alice:init` asks which environment to use. See [setup](plugin/skills/autopilot/SETUP.md) for status line and executor settings.

Both PR templates run early AI review alongside the gates. The optional `ci` job starts with `route`. The judge verifies the review digest and combines the review with gate and CI results.

For self-hosted review, set `ALICE_PLUGIN_DIR` to the absolute path of the trusted alice-plugin checkout on each runner. The split workflow runs scripts from `plugin/skills/review/github/` inside that checkout.

Before using `--merge-on-pass`, protect the target branch and require the CI checks that finish before the merging job. Use `ci / <name>` for CI called from the review workflow and the plain check name for separate CI. Keep `judge` out of the required checks because requiring its check blocks its own merge. Set required approvals to zero and leave **Require branches to be up to date before merging** unchecked. Read the PR verdict before merging by hand. The hosted template merges on PASS by default. PR content can prompt-inject the reviewer into issuing an incorrect PASS, and a merge based on that verdict can land unsafe changes. See the [branch protection setup](plugin/skills/review/github/README.md#auto-merge-prerequisite).

## Model table

Tool and model choices vary by person and machine. Configure `claude`, `codex`, `agy`, `grok` and others in `~/.config/alice/models.tsv` (columns `tool high mid advisory`). Executors prefer the tool with the highest remaining weekly quota percentage, breaking ties by row order. `/alice:init` detects local CLIs and proposes a table. Only enabled tools participate. High and mid select executor models by row grade. The advisory column supplies models for [consult](plugin/skills/consult/SKILL.md), which combines independent opinions, and adversarial review.

## Data & privacy

Alice uses Claude only by default. When enabled in the model table, Codex (`codex`), Antigravity (`agy`), Grok via Cursor (`grok`, run by `cursor-agent`), and custom tools can receive project data. The selected executor receives the row brief and can read files and Git diffs in its worktree. Codex executors run commands in a sandbox that limits file writes but allows internet and Docker access. Codex's automatic reviewer can approve running a blocked command outside the sandbox. Enabled advisory tools receive the consultation or adversarial review prompt and can read repository files and diffs within their CLI permissions. The adversarial review prompt identifies the worktree and diff range.

`/alice:init` asks for approval once before saving any non-Claude entries. The table applies to all projects using that local configuration. PR runners have their own settings.

## Versioning

alice uses semantic versioning.

## Known limitations

- The Claude hook fails open: it always exits 0, so a hook error or timeout lets the action through. While a row is in progress the session gets a warning that command checks may be incomplete.
- The hook matches only the Bash, Agent and SendMessage tools. Commands run through the REPL tool are outside it and can bypass the guard.
- The default sleep guard is `caffeinate -ims`, which exists only on macOS. On Linux `ap-start.sh` reports no guard and suggests starting Claude with `systemd-inhibit --what=sleep claude`.
- AI hands-on QA on iOS (simulator) works on macOS only.

## Support

Report bugs and questions in [GitHub Issues](https://github.com/GockBoBStudio/alice-plugin/issues).

## Plugin development

Keep local installations on main and run `git pull` after merges. Use branches and PRs in a separate development clone so active autopilot sessions never read scripts being edited. Run individual suites with `plugin/skills/autopilot/scripts/selftest.sh <name>`. PR selftest CI runs the full suite.
