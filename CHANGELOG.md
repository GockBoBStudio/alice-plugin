# Changelog

All notable changes to this plugin are documented in this file. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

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
