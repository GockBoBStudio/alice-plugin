# Changelog

All notable changes to this plugin are documented in this file. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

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
