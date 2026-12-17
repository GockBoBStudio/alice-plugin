# Set up autopilot

- [ ] Follow the [installation instructions](../../README.md). After installation or updates run `/alice:init` in a fresh session to see the actual plugin root and suggested allowlist. The root contains `.claude-plugin/plugin.json`.
- [ ] For an optional status line, copy the suggested `statusLine` with its actual path to `~/.claude/settings.json`. To keep an existing command, prefix `command` with `ALICE_STATUSLINE_BASE='<existing command>' `. Claude runs without quota checks if the status line cache is missing or `rate_limits` is empty, for example with API key usage.
- [ ] Use the row format in the `plan files` entry of `scripts/ap-config.sh --table`. Append `— area: <glob> — grade: high|mid|low`. Without a grade `dispatch.sh` refuses the row. Use `--grade` only for projects without plan format checks. `scripts/plan-lint.sh` checks common syntax. Project `check` and `docs check` enforce local rules.
- [ ] List tools and models in `~/.config/alice/models.tsv` as suggested by `/alice:init`. Use tab-separated columns `도구 high mid 자문` (tool, high, mid, advisory) and optionally append `low`. Use `-` for disabled roles. Executors prefer the tool with the most weekly quota remaining.

  ```
  도구	high	mid	자문
  claude	opus@medium	sonnet@medium	opus@high
  codex	<model>@medium	<model>@medium	<model>@low
  ```

  Without this file only claude runs. If an enabled CLI is missing from PATH, `ap-start.sh` and `dispatch.sh` exit 2. Verify with `scripts/models.sh table` and `scripts/models.sh check`.
- [ ] Add the per-script `Bash(<absolute path> *)` rules from `/alice:init` to `permissions.allow` in this machine's Claude Code settings. Invoke scripts with paths written exactly as in the rules. Quote paths containing spaces like `'/path/plugin copy/skills/autopilot/scripts/ap-start.sh'`. Other unattended commands include configured checks, read-only Git commands and enabled CLIs. Plugin scripts handle external effects such as pushes and PRs. Update status line and allowlist paths if the plugin moves.
- [ ] Configure `## autopilot` in CLAUDE.md. List keys with `scripts/ap-config.sh --table` and validate with `--check`.
- [ ] Configure `env setup` for dependency installation and `env doctor` as needed. Setup must be safe to repeat for new worktrees and after each target update.
- [ ] Optionally set an absolute `check target` in seconds. `row-check.sh` also warns when checks slow significantly against their own baseline.
- [ ] In PR mode, missing or `on` `serial prs` defers submission while another row is pr-pending (exit 31). Use `off` for concurrent reviews with multiple runners.
- [ ] Optionally set `docs check` to replace setup, diagnostics and `check` for changes limited to documentation and plans. Identify Markdown treated as code with `code paths` globs. A value of `skip` passes without running a command. This shortcut is unused with `stamp check`. If commit hooks require check stamps, omit the shortcut or ensure its command writes the stamp.
  Projects control their own CI. Every job listed in `check runs` must start for every PR. Skip within steps and avoid `paths-ignore`. See [creating PR CI](../review/github/README.md#creating-pr-ci).
- [ ] Follow [verdict rules](../review/verdict.md#environment-errors-and-missing-prerequisites) for failed setup, diagnostics and missing machine prerequisites.
- [ ] Create a `## <title>` section in CLAUDE.md matching `guardrails`. Include rules required in every executor brief. Missing or empty sections block `ap-start.sh` (exit 2).
- [ ] Install `git`, `jq`, `perl` and `python3` on PATH. `scripts/ap-start.sh` identifies missing tools and exits 2. After installation run it via Claude Code's Bash tool and verify exit 0. It checks configuration, hook registration, a decision completion marker from the last 60 seconds and ignore rules. The user cache shares the marker across sessions, so it cannot guarantee per-session operation.
- [ ] Claude Code's `PreToolUse` hook provides supplemental protection when the main worktree's CLAUDE.md contains `## autopilot`. It rejects recognized Git hook bypasses and `git branch -D` in Bash. For Claude subagents it also rejects commits, pushes, merges, configured full checks (allowing the executor's own row acceptance) and commands deleting or moving protected paths. Protection covers the main worktree in repositories with row state, registered row worktrees and their Git entries, and `.autopilot/`. For Agent and SendMessage it only warns about delegation prompts mismatching pending dispatch records.
  REPL and external shell calls bypass this hook. Bash operations hidden in other scripts or involving commands or paths unresolved at analysis time proceed. Parsing errors and timeouts preventing a decision allow the call without refreshing the marker. Incomplete Bash row lookups allow assessment of known details only and leave the marker unchanged. Installed Git hooks enforce check stamps.
- [ ] Global Codex rules default to off. Codex requests per-command permission or runs inside the sandbox. To enable rules add ``- `codex rules`: `on` `` under `## autopilot` in the main worktree's CLAUDE.md. Before Codex dispatch, `dispatch.sh` writes only `check`, `full check` and `docs check` commands to `${CODEX_HOME:-~/.codex}/rules/alice-<repo>-<hash>.rules`. **Other projects sharing that Codex home** can also run these commands with additional arguments outside the sandbox.
  Removing the key or setting `off` deletes only this repository's file on the next Codex dispatch. Apply immediately from the project via `<plugin-root>/skills/autopilot/scripts/exec-tests.sh codex-rules`. After moving or deleting a repository, manually remove the old path's rules file.
- [ ] Override individual tool invocations or add tools by placing just those rows in `~/.config/alice/executors.tsv`. Each replaces the entire matching row. See the `executors.tsv` header for format. Enable new tools in the model table too. Set agy's five-hour remaining quota threshold in `~/.config/alice/quota.json` (`{"min_5h": 90}`).
- [ ] For PR mode add ``- `review env`: `github-pr` `` under `## autopilot` in CLAUDE.md. Install a [review workflow](../review/github/README.md) with `--merge-on-pass` and `contents: write`. Authenticate `gh` and configure remote `origin` (SKILL §3b, verified by `ap-start.sh`). Preserve the template's handling of ESCALATE (exit 10) as a successful job.

Script headers document usage and exit codes. Run individual tests via `scripts/selftest.sh <name>`.

## Report collection

1. On each machine prepare Python 3.9+, Git commit name and email, and authenticated HTTPS read/write access to a private repository with an initial commit. Confirm ownership and access scope with the user. Run `scripts/ap-report.sh --setup <owner>/<repo>`. Existing settings are preserved. Use the same repository across machines.
2. Add ``- `reports`: `on` `` under `## autopilot` in the main worktree's CLAUDE.md for approved projects. Omitted, `off` or missing machine settings disable collection. Leave runners unconfigured.
3. Store one setting per line in `~/.config/alice/reports.conf`. Never include credentials.

```ini
repo=<owner>/<repo>
dir=~/.local/share/alice/reports
```

`dir` is a dedicated clone. Each event is pushed as one file under `events/YYYY/MM/`. A failure warns and queues the event in `~/.local/share/alice/reports-queue/` for the next write. For retrospectives, `--pull` refreshes the clone and prints its path.

Records include origin name, hostname, plugin commit, row, grade, executor, model, stage, result, evidence paths and short log excerpts. `exit` records the row-check exit or executor failure code. `rework_count` counts `--fix` dispatches including handoffs. Leave unknowns blank. The main agent records only verdicts from PR wait and confirmed PASS merges. Local merges and merges discovered solely via sync are excluded from the denominator.

Automatic filters redact common tokens and passwords but cannot detect all personal or confidential data. Clean sensitive project output before enabling collection. Supply only credential-free paths and URLs as manual evidence.

### Categories

| Value | Meaning |
|---|---|
| env | Installation, authentication, tool version or other environment issue |
| boundary | Module boundary or dependency direction violation |
| contract | API, data shape or calling contract violation |
| test-gap | Missing case or regression test |
| spec-misread | Misread requirements or acceptance criteria |
| tool-misuse | Wrong command, working directory or tool |
| review-miss | Evidence overlooked in review |
| plugin-bug | Defect in the plugin itself |
| flaky | Inconsistent results under identical conditions |
| other | Known cause difficult to classify |

New values are allowed. When uncertain leave the category blank and consult the original record during [retrospective](../retro/SKILL.md).
