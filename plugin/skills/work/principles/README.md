# Principles

Autopilot includes these work skill instructions in the principles section of each executor brief.

## Attribution

The original 13 principles come from [pstack in cursor/plugins](https://github.com/cursor/plugins/tree/c6a1d76/pstack), under `skills/principle-*/SKILL.md`. They were adapted in Korean for the alice workflow and translated into English. See [LICENSE-pstack](LICENSE-pstack) for Lauren Tan's copyright and the MIT license.

## How briefs include principles

- [principles.tsv](../principles.tsv) selects a bundle by row `kind:` (`feature`, `bug`, `refactor`, `ops`, `default`). The `common` bundle comes first. Each principle appears once.
- `brief.sh` strips frontmatter and converts each `# Title` to `### Title`.
- Briefs record source hashes. Editing a file changes its hash so dispatch rebuilds briefs that include it.

## Format

- Frontmatter contains `name` (filename without `.md`) and `description` (one line on when to apply it).
- Use one `# Title` and bullets. Address an executor implementing one row in a worktree and submitting a report.

## Editing

- Give actionable instructions only. Omit background and pledges.
- Keep it short. Every extra line adds to each affected delegation.
- Avoid overlap with other principles, [the procedure](../executor.md) and guardrails. Keep each instruction in one place.
- Never assign commits, pushes, merges or full checks to executors.
- When renaming a heading, update selftest assertions. Register new principles in `../principles.tsv` to include them.
