# Changelog

All notable changes to this plugin are documented in this file. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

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
