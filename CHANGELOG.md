# Changelog

All notable changes to this plugin are documented in this file. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed

- Moved `skills/`, `hooks/` and `.claude-plugin/plugin.json` into `plugin/`. Marketplace installs now exclude repository documentation and CLAUDE.md.
- Review templates use `plugin/skills/review/github/` on new refs. Users pinned to an older `ALICE_PLUGIN_REF` keep the old `skills/review/github/` paths. Update the template when advancing the pin.

## [0.9.0] - 2026-12-20

First public version. Work, review and autopilot skills for plan rows, with local and GitHub PR review.
