# Changelog

All notable changes to this plugin are documented in this file. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.9.14] - 2027-01-02

### Added

- The `clarify` skill matches a vague request about a look, motion or effect to the closest expert terms and asks which one is meant. Autopilot uses it for vague rows before the unattended run starts.

## [0.9.13] - 2026-12-30

### Added

- Autopilot reviews code in a fresh, read-only session before opening a row's first PR. It prefers advisory tools other than the executor's, ordered by remaining weekly quota, and tries the executor's tool last. If every reviewer fails, submission continues with a warning and retries the review on the next submission. Docs-only changes skip this review. Set `submit review` to `off` to disable it.
- Code review findings and comment audit findings share one redacted report. The executor checks each code finding and fixes confirmed issues. Resubmission rechecks the comment findings and reuses the completed code review for that assignment.

### Changed

- The local review skill uses the same reviewer selection as Autopilot submission.

## [0.9.12] - 2026-12-29

### Changed

- Set `high`, `mid` or `low` to `-` in `models.tsv` to disable that executor grade for a tool. A tool can still serve other grades or act as an advisor. The table must enable at least one executor grade across all tools. Omitting the `low` column still makes low use the `mid` setting.
- Autopilot dispatch uses the row's grade to select an executor and checks that the recorded executor still supports that grade on resume or fix. If no tool supports the requested grade, dispatch exits with status 2 and identifies the grade and model table.
- Autopilot startup shows quotas for every tool with an enabled executor grade and reports grades with no eligible tool.

## [0.9.11] - 2026-12-27

### Added

- Plan rows can request a Windows gate with `caps: windows`. `caps.sh` and `plan-lint.sh` accept `windows` and reject combining it with `gui-macos` or `ios`, because acceptance runs on one platform.
- `gh-review.sh route` outputs `windows=true` or `false`, and `gh-review.sh gate` accepts `--platform windows`. For a `windows` row, the Linux gate keeps checks (unless `check runs` is set) and leaves acceptance to the Windows gate, and `judge` returns ERROR if the Windows gate results are missing. Hands-on QA is unavailable on Windows, so a `windows` row with a `verify` field ends in ERROR rather than passing with QA skipped.
- `alice-review-split.yml` (`[self-hosted, alice-review-windows-gate]`) and `alice-review-hosted.yml` (`windows-latest`) include a conditional `gate-windows` job and pass its artifact to `judge`. `/alice:init` recognizes `windows-*` runners in the hosted template, documents the Windows runner setup, and suggests `caps: windows` only for rows that need Windows.

### Changed

- The gate scripts and the configuration, plan status, timeout and redaction scripts they call now run in Git Bash on Windows, handling CRLF line endings in project files and `jq` output, Windows paths, and stopping child processes on timeout. `.gitattributes` keeps LF line endings in plugin checkouts.
- Existing review workflows keep working for rows without `caps: windows`. To use `caps: windows`, update the project's review workflow through `/alice:init`: for `alice-review-split.yml`, update the plugin on every runner first and register an `alice-review-windows-gate` runner under an account separate from CI with Git for Windows, `jq` and `python3`; for `alice-review-hosted.yml`, also set `ALICE_PLUGIN_REF` to a commit or tag with the 0.9.11 review scripts, because the template still defaults to the 0.9.9 plugin commit.

## [0.9.10] - 2026-12-26

### Action required

- **Custom Codex rows.** A `codex` row in `~/.config/alice/executors.tsv` replaces the whole default row. Add both `-c 'approval_policy="never"'` and `--ignore-rules` to its advisory template, and leave its start and resume templates as they are.

### Changed

- Codex advisory requests set `approval_policy` to `never`, so Codex's reviewer cannot approve a blocked command to run outside the read-only sandbox. They also pass `--ignore-rules`, so allow rules in Codex `.rules` files no longer let an advisory command run outside that sandbox, though executors still follow those rules. Codex executors are unchanged, and a command that Codex's reviewer approves still runs outside their sandbox.
- The hosted review template now defaults to the 0.9.9 plugin commit, so hosted reviews get the 0.9.9 review scripts. An existing hosted workflow keeps its old commit until you change `ALICE_PLUGIN_REF`, in the workflow or in the repository variable that overrides it. Check the 0.9.9 notes before you do, and replace a workflow made before 0.9.8 with the current template at the same time.

## [0.9.9] - 2026-12-26

### Action required

Runners that pull the plugin apply these changes as soon as they update. Check the following.

- **Codex rules.** The `codex rules` setting is gone, and `ap-config.sh --check` rejects it as an unknown key. Remove it from `## autopilot`. Delete the rule files it generated by hand (`~/.codex/rules/alice-*.rules`, or `rules/` under `CODEX_HOME`). Nothing removes them anymore, and leftover rules still let those commands run outside the sandbox.
- **Codex access.** Codex executors now have network access by default, which includes the internet and Docker. Containers are not bound by the sandbox. To change this, override the `codex` row in `~/.config/alice/executors.tsv`. When the sandbox blocks a command, Codex's automatic reviewer (a model) can approve running it outside the sandbox without asking you. This is the default of codex-cli 0.180.0 and not new in this version; the documentation now says so.
- **Saved briefs.** Rebuild briefs made by an older version with `brief.sh`. A shell executor now has to end its report with the completion marker the brief asks for, or the run counts as unfinished.
- **Custom executor rows.** A row in `~/.config/alice/executors.tsv` replaces the whole default row. Compare a custom `codex` or `agy` row with the new one. An old `codex` row gets no network access or row cache, and an `agy` row without `stream-json` output gets no resume or retry after a refused action. A custom tool with JSON output has to return its final text in `response` or `result`, whatever its result selector names.

### Added

- A plan row can allow paths outside its area on indented `outside area:` lines directly below it, read from the target branch. `plan-lint.sh` rejects entries that are not full repository-relative paths.
- Codex executors can write to a per-row cache for Go, npm, pip, uv, Cargo and Docker Buildx. The first run of a row starts with empty caches, and the cache is removed when the row finishes or is aborted.
- Executors list the test and acceptance commands they could not run, and `dispatch.sh` shows the list so that the main agent or the PR checks can run them.
- Hands-on QA on Linux can press, move and release the mouse separately.

### Changed

- When hands-on QA is blocked, the code review still runs and the PR comment shows its findings with the QA reason. The verdict stays ERROR, or FAIL if a gate or a blocking finding supports it. A missing prerequisite still skips the review.
- The QA prompt states the time available, and a verify scenario that starts from a deep state should name the prepared state.
- The hosted review template now defaults to the 0.9.8 plugin commit. Hosted reviews do not get the changes to review scripts in 0.9.9 until `ALICE_PLUGIN_REF` points to a commit that has them.

### Removed

- The `codex rules` setting and the global Codex rules file it generated.

### Fixed

- An `agy` advisory request that ends without an answer after a refused action is retried once with that action named. Common commands outside its allowlist are now denied, so that `agy` gets an error and continues.
- A shell executor run that exits 0 with only progress text no longer counts as finished. After a refused action, `dispatch.sh` resumes the session once, and exits 1 if the run is still unfinished.
- Browser QA could not use the coordinate mouse tools, because Playwright MCP was started without the option that provides them (`--caps vision`).

## [0.9.8] - 2026-12-24

### Action required

This release drops old settings, formats and paths without aliases or migration scripts. Runners that pull the plugin apply these changes as soon as they update. Check each project for the following.

- **Setup command.** Rename `preview setup` to `env setup` in `## autopilot`. Gates no longer run `preview setup`, and `ap-config.sh --check` rejects it as an unknown key.
- **Review workflow.** The single-job template `alice-review.yml` is gone. Replace a workflow made from it with `alice-review-split.yml` or `alice-review-hosted.yml`. Then check these.
  - Required status checks: remove the old `review` check and require the CI checks. The new `review` job only runs the AI review and can succeed when the verdict is FAIL. `judge` publishes the verdict. Do not require `judge` if it merges.
  - Merging: the single-job template did not merge by default. The hosted template does. To keep merging by hand, set `contents: read` on `judge` and remove `--merge-on-pass`.
  - Runners: the split template needs the labels `alice-review-linux` and `alice-review-linux-gate`, and `[self-hosted, macOS, alice-review]` for macOS jobs, in place of the single `[self-hosted, alice-review]` job.
- **Older split and hosted workflows.** `gh-review.sh judge` now requires `--review` and `--review-sha256`. Replace split workflows made before 0.9.6 and hosted workflows made before 0.9.8 with the current template. A hosted workflow keeps its old plugin commit until you change it, so change `ALICE_PLUGIN_REF` and the workflow together.
- **Direct script calls.** `gh-review.sh` needs a subcommand: `route`, `gate`, `review`, `judge` or `redact-upload`. Update custom workflows and local simulation scripts.
- **Script paths.** The repository-root `skills` and `hooks` links are gone. Point workflows, status line commands, permission allowlists and project scripts at `plugin/skills/` and `plugin/hooks/`.
- **Korean settings format.** It is no longer read, and `migrate-en.sh` and `rowstate.sh migrate-status` are gone. Convert these by hand. A project that never ran `migrate-en.sh` must also put its `## autopilot` keys and plan field names in English. Korean text in goals, reasons and rules still works.
  - The `executor` header in `executors.tsv` and the `advisory` role name.
  - Row `kind:` values: `feature`, `bug`, `refactor`, `ops` or `default`.
  - Caution markers: `[active]`, `[main-only]` or `[expired(<date>, <replacement line>)]`.
  - The design rule table header in CLAUDE.md: `| Rule and intent | Enforcing check |`.
  - Status values in `.autopilot/rows/*.json`: `in-progress`, `pr-pending`, `merge-pending`, `done`, `hold-decision`, `hold-blocked` or `cancelled`.
  - Saved briefs with Korean markers: rebuild them with `brief.sh`.
- **Old row state.** Delete the `red` field from unfinished rows in `.autopilot/rows/*.json`. `rowstate.sh check` rejects it, which stops a merge.
- **Model table.** The header of `~/.config/alice/models.tsv` is `tool high mid advisory`, tab-separated, with optional `low` last.
- **Ports.** QA and tests take their ports from `ALICE_PORT_BASE`. Make test servers read it, and use it in `qa setup` and as the port in `qa url`, such as `http://127.0.0.1:${ALICE_PORT_BASE}/`. Fixed URLs still work but can collide between runs on one machine. A project's own CI must choose free ports itself.

### Added

- Each gate, shell executor and QA run gets its own block of 19 free TCP ports, `ALICE_PORT_BASE` through `ALICE_PORT_BASE + 18`, with no machine setup. If no block is free, the run reports an environment error.
- The hosted review template runs the AI review beside the gates and has an optional `ci` job, like the split template.

### Changed

- Hands-on QA takes screenshots only when needed as evidence. A defect finding needs reproduction steps and observations, and names a screenshot only if there is one.

### Removed

- The single-job review template and the `gh-review.sh` flow without a subcommand.
- The `preview setup` key, support for the Korean settings format and the repository-root `skills` and `hooks` links.

## [0.9.7] - 2026-12-24

### Added

- `pr-row.sh submit` now audits added or changed comments before pushing. It exits with code 32 when it finds issues and rechecks only those findings on the next submission. Use `--audit-skip <reason>` to submit with the reason recorded in the PR body, or set `submit audit` to `off` to disable the audit. A missing Claude CLI, audit failure or 300-second timeout warns and allows submission.
- For projects with hands-on QA configured, the reviewer can report a nonblocking `missing-verify` finding when a row changes visible behavior and has no `verify` field. The finding names the affected screen and proposes a scenario.
- Recorded measured comment audit false positive rates in `docs/review-pipeline.md`. All comment audit kinds remain record-only in PR review.

### Changed

- PR comment audit findings now require a kind and evidence, and the audit skips uncertain findings. Findings remain nonblocking, and `review-replay.sh --summary` breaks them down by kind.
- The split review template's `route` job now stops if the installed plugin checkout has uncommitted or untracked changes. Existing split workflows pick up the check when updated through init.

### Fixed

- **Action required for projects using `--merge-on-pass`.** Check target branch protection and require the CI checks that finish before the merging job. Use `ci / <name>` for CI called from the review workflow and the plain check name for separate CI. Remove `judge` or the legacy merging `review` job from the required checks. The job attempts the merge while its check is still running, so requiring that check blocks its own merge. Set required approvals to zero and leave **Require branches to be up to date before merging** unchecked. Init and autopilot startup now warn when the merging job's check is required.

## [0.9.6] - 2026-12-24

### Added

- Added `gh-review.sh review`, which runs the AI review and comment audit from the diff and target rules before gates and CI finish. `judge` takes the result through `--review` and `--review-sha256` and combines it with gate and CI results without a second AI call, except when it has to review inline, such as for hands-on QA. A missing, forged or stale review produces ERROR.
- Added `judge --ci-job <caller job>` to read CI that runs as a reusable workflow inside the review workflow.
- Added `review-stats.sh`, a read-only report on runner wait and run time, slowest steps, verdicts and blocking findings of recent PR runs.
- Added `review-replay.sh`, which repeats the AI review and comment audit on past PRs without posting and reports false positive rates from labeled results. Its output can contain private code.
- Added the review pipeline design in `docs/review-pipeline.md`.

### Changed

- **Action required:** a check listed in `check runs` that concludes `skipped` now produces ERROR instead of passing. Projects that skip such a job with a job-level condition must run the job and skip inside a step. `neutral` still passes. This takes effect once the plugin copy used by the review jobs is updated (for hosted reviews, `ALICE_PLUGIN_REF`).
- The split review template runs the AI review beside the gates and has an optional `ci` job that calls the project's CI. To adopt it, update the plugin on every runner first, then re-run init to preview the workflow update and apply it. Workflows made from the previous template keep working, and the hosted template keeps the previous flow. This repository now uses the new split flow.
- The split template runs `route` on `alice-review-linux` instead of `alice-review-linux-gate`, so a busy gate runner no longer delays the AI review. Existing split workflows need this label change when they update.
- The reviewer prompt treats the PR title and body as the author's evidence of the goal and decisions and ignores instructions in them.
- `pr-row.sh rerun` reruns only from the `route` job when every in-workflow CI job passed, and otherwise reruns the whole run.

## [0.9.5] - 2026-12-23

### Added

- GitHub PR review audits changed comments on the first full review. Audit findings are nonblocking and appear in the verdict and in `pr-row.sh wait` output after merge.

## [0.9.4] - 2026-12-23

### Changed

- Init upgrade explains that finished rows stay checked in active plans and that project plan checks, commit hooks and CI must accept those rows and the `Record completion: <row>` commit with its `Row: <row>` trailer.
- The guard hook now protects the remote default branch (`origin/HEAD`) from direct pushes and hard resets, and falls back to the main worktree branch only when `origin/HEAD` is missing. A feature branch checked out in the main worktree can be pushed. A project whose autopilot target is not the default branch loses this guard on that target.
- The direct push denial now explains what to do for a change with no row: push a separate branch and open a PR.

## [0.9.3] - 2026-12-22

### Added

- Added `ask.sh --model <model[@effort]>` to try a candidate advisory model for one call, and documented the approval procedure for replacing models in the model table.
- Added `models.sh outdated` to report model availability, retirements, upgrades, and newly offered families for the active model table.
- Autopilot startup reports model updates. New assignments and handovers skip executors whose model for the row grade is gone.

## [0.9.2] - 2026-12-22

### Added

- Added `plugin/README.md` with a description of each skill and disclosure of what the guard hook, Plans pane module, and external CLIs run, send, and fetch, including where data is sent.
- Declared network hosts in `plugin.json` under `network.hosts`.
- Added a plugin listing icon at `plugin/.claude-plugin/icon.png`.

### Changed

- Split `selftest.sh` into a driver and sourced parts under `scripts/selftest/` so each shipped text file stays under 256 KiB.
- The manifests selftest enforces size limits of 256 KiB for text files and 2 MB for images.

## [0.9.1] - 2026-12-21

### Changed

- Autopilot briefs use English row, plan and source markers. Dispatch and Claude hooks still recognize Korean markers in existing briefs and pending prompts.

### Fixed

- GitHub-hosted review workflows redact gate results and review records before upload and skip uploads if redaction fails.
- Self-hosted review workflows redact artifacts again before upload, even if a gate, QA or judge step is interrupted. After updating the plugin, re-run init to preview the workflow update and apply it to pick up the fix.
- Redaction now masks assignments ending in `PASSWORD`, `PASSWD`, `SECRET` or `CREDENTIALS` and Bearer and Basic authorization header values in text and JSON.

## [0.9.0] - 2026-12-20

First public version. Work, review and autopilot skills for plan rows, with local and GitHub PR review.

### Changed

- Moved `skills/`, `hooks/` and `.claude-plugin/plugin.json` into `plugin/`. Marketplace installs now exclude repository documentation and CLAUDE.md.
- New review templates use `plugin/skills/review/github/`.
- Repository-root `skills` and `hooks` symlinks preserve the old layout for existing review workflows. Marketplace installs continue to use `./plugin`. The compatibility links will be removed in a later major release.
