# Alice for Claude Code

Alice implements and reviews work tracked in Markdown plan rows.

```text
/plugin install alice --marketplace GockBoBStudio/alice-plugin
```

See the [repository README](https://github.com/GockBoBStudio/alice-plugin#quickstart) for requirements and project setup.

## Skills

- **work** implements one plan row, runs its scoped checks, and submits the changes for review.
- **review** inspects a branch, commit range, PR, or autopilot row in a fresh context. Row review checks acceptance and records a verdict.
- **autopilot** coordinates implementation and review in row worktrees, tracks progress, and advances eligible rows through the configured local or GitHub PR workflow.
- **consult** sends a self-contained question to enabled advisory models and summarizes their independent answers.
- **init** configures a repository for autopilot and review, including project checks, Git verification hooks, and optional model and PR workflow settings.

## Hooks and local state

The `PreToolUse` hook runs `skills/autopilot/scripts/claude-hook.sh` for `Bash`, `Agent`, and `SendMessage`. It evaluates projects with an `## autopilot` section in the main worktree's `CLAUDE.md`. It reads tool input, Git worktree metadata, project configuration, and local row records. After a complete decision it writes a timestamp to `${XDG_CACHE_HOME:-~/.cache}/alice/hook-seen`. The script makes no network requests.

- For **Bash**, the hook blocks recognized Git hook bypasses, forced branch deletion, force, deletion and all-branch pushes, direct pushes or hard resets on the target branch, and admin PR merges. It also blocks Claude subagents from committing, pushing, merging, removing or moving protected worktree and state paths, and running configured full checks. An executor's own acceptance command can pass the full-check rule when the active row's session, command, and working directory match.
- For **Agent** and **SendMessage**, the hook compares the submitted prompt or message with the pending dispatch record. It warns about changed or missing briefs and briefs sent without a pending dispatch. Matching pending briefs pass without warnings, as do ordinary messages when no dispatch is pending.
- Unblocked calls continue through normal Claude Code permissions. The hook never auto-approves a call, including outside its documented rules. On error or timeout it lets normal permission handling continue and attempts to warn if a row is in progress. The REPL is outside the hook's matcher.

The `planpane` module registers the Plans pane at session start and opens it for an autopilot repository or on request. It calls `$.process.run` for `git rev-parse --show-toplevel`, `grep -Eq` to locate the autopilot heading in `CLAUDE.md`, and Bash running `ap-status.sh --json`, `ap-config.sh "plan files"`, and `rowstate.sh dir`. It polls local directory metadata every two seconds and refreshes when it changes. It stores the parsed plan, roadmap and row progress in `alice.tree` and the user's per-plan expand/collapse choices in `alice.folds`. The repository root, watched paths, directory signature, last status JSON and refresh timer state live in memory. The module makes no network requests.

## External processes and data transfers

- **Git and GitHub CLI.** Local Git operations read history and manage worktrees. Remote Git operations fetch commits and, in PR mode, push row or plan branches and their commits to the configured remote for review. With GitHub.com, `git` and `gh` reach `github.com` and `api.github.com`. The PR workflow fetches refs, PR metadata, comments, check status and Actions results. It can create or update PRs, post review verdicts, change labels, rerun jobs, and merge passing PRs when configured. GitHub Actions runners upload and download gate and review artifacts, including QA evidence when enabled. Optional QA can also publish screenshots to a GitHub repository branch.
- **Claude Code.** Claude is the default model. The workflow hands prompts to Claude agents and can run `claude -p` for PR review or optional hands-on QA. Claude Code sends the prompt and context it reads to Anthropic at `api.anthropic.com`, including relevant row briefs, files, diffs, PR materials, check results or QA evidence. Claude account authentication uses `claude.ai` or `platform.claude.com`. The optional hosted PR template fetches the Claude installer from `claude.ai` and `downloads.claude.ai`.
- **Optional model CLIs.** `/alice:init` asks for approval before adding non-Claude entries to the machine-wide model table. PR runners use their own settings. When enabled, `codex` uses OpenAI (`chatgpt.com` or `api.openai.com`), `agy` uses Google Antigravity (`aicode.googleapis.com`, `daily-cloudcode-pa.googleapis.com`, or `cloudcode-pa.googleapis.com` depending on client and account, with `businessaicode.googleapis.com` for Gemini Enterprise), and the Grok entry runs `cursor-agent` against Cursor (`api2.cursor.sh` and `api5.cursor.sh`). Dispatch gives the selected executor the row brief and access to its worktree. For consultation or adversarial review, `ask.sh` passes the full question file to the enabled advisory CLI, or returns the model to call via Claude's Agent tool. The CLI uses its configured authentication. The selected provider can receive the prompt, context from files and diffs the model reads within its CLI permissions, and tool results. CLI advisory output is saved locally.
- **Optional quota checks.** Claude quota is read from a local status-line cache. For enabled alternatives, Alice can query Codex through its app server and Antigravity through `agy -p /usage`. For Grok, Alice sends a Cursor session cookie derived from the local Keychain login to `cursor.com/api/usage-summary` to fetch billing-cycle usage.
- **Optional browser QA.** The QA script runs the configured app setup command and probes the configured URL with `curl`. It can run `npm` and `npx` to fetch Playwright and its MCP server from `registry.npmjs.org` and install Chromium from `cdn.playwright.dev` and its version-dependent download hosts (`playwright.download.prss.microsoft.com` or `storage.googleapis.com`). The browser opens the configured app and sends its requests to that app and any services it loads. See the [Playwright installation reference](https://playwright.dev/docs/browsers#install-behind-a-firewall-or-a-proxy).

Git remotes, GitHub Enterprise instances, model gateways, custom executors and project-defined checks or QA commands can reach additional hosts selected by the user or project. The manifest records the standard service destinations used by these workflows. CLI providers can also use their own authentication, update and service endpoints. See the [Claude Code network reference](https://code.claude.com/docs/en/network-config), [Codex configuration reference](https://developers.openai.com/codex/config-reference), [Google Antigravity endpoints](https://docs.cloud.google.com/gemini/enterprise/docs/ai-developer-tools/restrict-account-and-project-access), and [Cursor network reference](https://cursor.com/docs/enterprise/network-configuration).
