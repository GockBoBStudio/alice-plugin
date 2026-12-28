---
name: init
description: Set up autopilot and checks protecting design intent or upgrade an existing review workflow. Use for "/alice:init", "set up alice" or "apply autopilot to this project".
---

# Project setup

Write review reports, PR verdict comments, final reports and questions in the user's language. If unknown, match the language of the plan rows.

1. Run `scripts/detect.sh` in the project and work from `git_root`. Confirm the target repository if outside Git. Read `languages`, `build_tools`, `check_cmd`, `executor_tests`, `candidates` and `claude_sections`. For non-root modules combine manifest and CI commands into commands runnable from the root. Read existing `## autopilot` values with the sibling autopilot skill's `scripts/ap-config.sh`. Never source detection output in a shell.
   - If `## autopilot` exists, skip first-time setup. Run `scripts/init.sh --upgrade` and relay the completion notice, retention advice and warnings.
   - Before the first `pr-row.sh submit` after upgrading, inspect the project's plan checks, commit hooks and CI for assumptions about deleted rows or the old completion commit message. Propose any needed fixes as a diff so those checks accept finished rows marked `[x]` and commits titled `Record completion: <row>` with a `Row: <row>` trailer.
   - If no review workflow exists, go to step 6 only. For multiple matches, resolve which workflow to keep first.
   - For unknown, ask which template to use and rerun with `--template split` or `--template hosted`. Show the diff with secrets redacted. Propose replacing the installed file in place, preserving required customizations. Verify split runner prerequisites per step 6 before switching. The user merges workflow changes.
   - For split, confirm that the plugin on every runner is updated before the workflow changes. For either template, if the project has a separate PR CI, also propose [in-workflow CI](../review/github/README.md#in-workflow-ci) as one diff covering the CI workflow and the `ci` parts of the review workflow. Say that the `ci` job skips draft and fork PRs. If declined, leave the `ci` job commented out and keep polling. If the installed workflow already uses the `ci` job, keep it enabled in the diff.
   - Follow **QA** for the target template even when current, then stop.
2. Look for design rules in code, existing checks and documentation. Include detected module or data examples for each candidate.
   - Which layers must remain unaware of another layer's types or packages?
   - What should be extensible through data alone?
   - Which external dependencies must be replaceable and where?
   - What must never happen on invalid input?

   **Skip questions with clear answers.** List intended actions with file or check evidence when rules are established by checks, lint or docs, followed without exception in code, or uniquely determined by language or framework conventions. Proceed to step 3 and honor user corrections. Ask via `AskUserQuestion` in groups of four only about violations in current code, multiple interpretations, product judgments or costly ambiguities. Put the recommendation first with reasons.
3. Add one row per rule to the `| Rule and intent | Enforcing check |` table. Use actual targets or tests. Link missing checks to plan rows such as `Planned INIT-1 · import boundary test`. Planned checks must fail on a violating fixture and pass on a valid case. Ask for a concrete counterexample first if the distinction is unclear.
   Verify that the final `check` runs each listed test with `scripts/check-listed.sh <test> <check-dry-run-command>`. If individual tests are unavailable, trace runner, paths and exclusions and verify execution logs. Wire in unverified tests and recheck or record them as planned.
4. Propose checks.
   - Use existing non-mutating repository and CI checks (format verification, compilation, type checks, static analysis, lint and tests). Start with `detect.sh` candidates. Avoid new tools and package installation during setup. Exclude mutating commands such as `format --write`, installs, deployments and paid calls.
   - Reuse integrated targets. Chain `check` with `&&` to propagate failures, placing static checks first for fast failure. Suggest available lint rules against slow patterns such as fixed waits and propose `check target` in seconds if a time goal exists.
   - For `executor tests`, give test runner prefixes accepting only changed packages or files. Check hook permissions first. Exclude prefixes capable of carrying other commands (shells or task runners) and executables shared with `check`. Put those tests in `check` or row acceptance. Port and browser tests may appear in `executor tests` and `baseline tests` as individual commands without `cd`, `&&` or pipes.
   - When needed, propose comment checks using a language parser to distinguish strings and preserve mandatory directives. Plan missing tooling installation, configuration and integration as rows. If no checks exist, explain the limits of a minimal check such as `git diff --check && git diff --cached --check` and put language checks in the first row.
   - Ask separately for `env setup` (sync dependencies in new worktrees and after merges) and `env doctor` (tools, SDKs and session). Omit unnecessary commands. Require repeatable setup respecting lockfiles and shared local and CI use of existing repository version pins.
   - Follow [verdict rules](../review/verdict.md#environment-errors-and-missing-prerequisites) for setup or diagnostic failures and missing prerequisites. Propose printing the specified marker when only particular acceptance commands require machine prerequisites.
5. Run `scripts/init.sh` with arguments, inspect the diff, then repeat with `--apply`. Set `--name` for `plan_<name>.md`. Supply `--plan-file` for a different existing glob and quote spaces. Override defaults via `--check-cmd`, `--env-prep`, `--env-doctor`, `--executor-tests`, `--branch`, `--merge=--no-ff`, `--timeout`, `--guard-title` and `--cautions`. Repeat `--rule` per rule and `--row` per plan row (full row and reason for `why:`). Choose unique IDs.
   - List paths in every `area:`. For non-document files supply acceptance verifying changed behavior. Avoid `true` or `:`. Matching configured `check` only warns. Validate new rows with `plan-lint.sh` before applying.

   ```sh
   "${CLAUDE_PLUGIN_ROOT}/skills/init/scripts/init.sh" --name setup --check-cmd '<check command>' \
     --rule '| Keep the core independent of DB adapters so the DB can be replaced. | Planned INIT-1 · import boundary test |' \
     --row '- [ ] INIT-1 Test that the core cannot import DB adapters — accept: go test ./internal/arch — depends: none — area: internal/arch/, Makefile — grade: mid' 'Catch regressions where changing the DB requires core changes.'
   ```

   Relay init's GitHub Actions artifact and log retention advice and any workflow warnings from stderr. Show the actual plugin root and suggested `permissions.allow` and `statusLine`. Follow [setup](../autopilot/SETUP.md) for settings.

5b. For machine model settings, use `../autopilot/scripts/models.sh file` to check whether a user table exists at `${XDG_CONFIG_HOME:-$HOME/.config}/alice/models.tsv`. If it does, show `models.sh table` and continue. Otherwise run `models.sh detect` and use `AskUserQuestion` to select from the detected tools. Recommend the built-in Claude-only default. Skip priority questions.
   - If any non-Claude tool is selected, name all selected non-Claude tools and ask once via `AskUserQuestion` for explicit approval to enable them before writing the table. Explain that selected executors receive row briefs and can read repository files and Git diffs, and that enabled advisors receive consultation or adversarial review prompts and can read repository files and diffs within their CLI permissions. Explain that projects using this machine's configuration share the table and PR runners have separate settings.
   - If the user selects Claude only or approval is missing or declined, leave the user table absent and continue with the built-in Claude-only default.
   - After approval, fill other tools' `<…>` placeholders with high, mid and advisory candidates from each CLI's model list. Use only user-confirmed model names and `-` to disable an unknown or unwanted grade or advisory role (each executor grade—`high`, `mid` and `low`—can be turned off separately; at least one tool must keep a grade enabled). Write the user table (tab-separated header `tool high mid advisory`, optionally appending `low`—omitting it falls back to `mid`) and verify via `models.sh check`.

6. Ask one question about [review environments](../review/SKILL.md#environments), 1 local or 2 GitHub PR. Default silently to 1 for non-GitHub remotes or unauthenticated `gh`. For 2 follow these steps.
   - Use `AskUserQuestion` to choose a template. GitHub-hosted (`review/github/alice-review-hosted.yml`, default) checks out the pinned plugin on fresh VMs and installs Claude Code for review and judge. Self-hosted (`review/github/alice-review-split.yml`, hardened option) separates the runner accounts of gates from those of review and judge and requires prepared installations. Only for self-hosted inspect accessible labels via `gh api repos/<repo>/actions/runners` or `orgs/<org>/actions/runners`.
   - Both templates run route, then early AI review alongside the gates. Judge verifies the review artifact against the review job digest before publishing the verdict.
   - Show a diff copying only the selected template to `.github/workflows/`. The hosted judge merges on PASS and the self-hosted split template uses manual merges. Suggest gate job installs for tools used in checks and acceptance. Leave setup and diagnostics to `gh-review.sh`.
   - Suggest `t1 paths` for costly-to-reverse changes.
   - Make [PR CI](../review/github/README.md#creating-pr-ci) authoritative. Propose an existing job running `check` on every PR for `check runs`. Otherwise propose a PR CI workflow diff and job name using the selected Linux runner type with workflow-installed tools and no workflow-level path filters. Omit `check runs` if declined. For either template, propose running that CI as the review workflow's `ci` job per [in-workflow CI](../review/github/README.md#in-workflow-ci). A separate CI also works.
   - Reserve macOS runners for macOS-only jobs. Suggest `— caps: ios` or `gui-macos` only for those rows. Exclude deployment-only runners.
   - Suggest `— caps: windows` only for rows that need Windows. The split template runs them on the `alice-review-windows-gate` label. Register that runner under an account separate from CI, with [these tools](../review/github/README.md#preparation). Hands-on QA is unavailable there, so add no `verify` field.
   - Follow **QA** below.
   - Set `review env` to `github-pr` (autopilot §3b). For new projects repeat step 5 with `--review-env github-pr`.
   - Explain that human or paid acceptance requires a user `approved:` line even on PASS. A human must read the PR verdict comment before merging by hand.
   - For [`--merge-on-pass`](../review/github/README.md#auto-merge-prerequisite), require CI checks that finish before the merging job. Use `ci / <name>` for CI called from the review workflow and the plain check name for separate CI. Keep `judge` out of the required checks because requiring it blocks its own merge. Set required approvals to zero and leave **Require branches to be up to date before merging** unchecked. Relay branch protection warnings from init and startup.
   - Explain `gh secret set CLAUDE_CODE_OAUTH_TOKEN -R <repo>`. Hosted uses the default plugin commit. Set repository variable `ALICE_PLUGIN_REF` for a user-selected ref. For self-hosted verify runner registration, labels, installed plugin and, for `windows` rows, the runner tools. Leave secret entry, remote registration and push to the user.
7. From project root run `autopilot/scripts/ap-config.sh --check` and `autopilot/scripts/ap-start.sh`. Show the table and exit codes. Resolve configuration errors (2), missing session PID (3) or hook and state issues (10) per output. For new rows verify guardrails, cautions and acceptance via `brief.sh <row-id>`. Startup requires an initial commit. Record the setup diff on target using the project's commit procedure and recheck. New worktrees start there. Identify the first runnable row and suggest `/alice:autopilot`.

## QA

- Hosted: only explain that hands-on AI QA requires your own runners and the self-hosted split template.
- Split UI apps: ask whether to enable [hands-on AI QA](../review/github/README.md#hands-on-ai-qa). If accepted, propose project-specific `## autopilot` settings: `qa setup` to launch the app, `qa url` for web, and `qa setup ios` to build, install and launch on the supplied simulator for iOS. For web apps, propose a command such as `npm run preview -- --port "$ALICE_PORT_BASE"` and the matching `qa url` of `http://127.0.0.1:${ALICE_PORT_BASE}/`. Add `— verify: <scenario>` only to rows requiring visual verification.
