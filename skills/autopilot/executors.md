# Executor allocation

`scripts/dispatch.sh` handles executor selection, briefs, timeouts, commit prevention and records. The main agent makes the following decisions.

- Grade by uncertainty and cost of failure or reversal. Use `high` for design judgment, difficult reversal or unclear causes, `mid` for clear goals and methods, and `low` for mechanical changes requiring little judgment (docs, names or formatting).
- On low quota (30), wrap up active rows and record the reason and `recheck_at` in the report. Schedule a wake-up then retry. If unavailable, background `perl -e 'sleep shift' <seconds>`. Commands beginning with `sleep` may block instead of running in the background. Leave the plan unchanged.
- If an executor produces no usable work (1), run `abort-row.sh <row>` and delegate via `dispatch.sh <row> --skip <executor>`. Try each remaining executor once, then set `hold-blocked` if all fail. For usable work from an unavailable executor, hand off via `--fix` and optionally `--skip` without resetting.
- Wait on contention (31) per SKILL §4.
- When dispatch exits 32, the run has reached `max rows`. Stop dispatching new rows, let active rows finish and report. Preserve row state and the plan. `scripts/dispatch.sh --new-run` starts a fresh count for the next run.
- When permission denial prevents work, dispatch exits 1 and lists denied tools. For allowlist-based executors ask whether to add the tool to `~/.config/alice/executors.tsv`. Never add secret reads. Use `--skip` for that executor until resolved.
- When launching another row, use `--skip` for tools currently used outside dispatch by review or consult.
- For Claude (20), pass dispatch's model and effort unchanged to Agent's `model` and `effort`. Avoid `isolation: "worktree"`.
- Use only executor and advisory tools and models from `scripts/models.sh table`. Ask the user to edit the table for model changes.
- Run each new executor CLI to verify it propagates dispatch's commit protection environment to its shell.
- Limit writes to the row worktree and tests to the brief's test section and row acceptance. Deny irreversible commands, external effects and secret reads. `executors.tsv` defines per-tool permission lists. If port or browser tests are blocked, ask whether to add those test commands to configuration.
- Missing or `off` `codex rules` removes this repository's global rules file before Codex dispatch. Per-command approval or sandbox limits may block port and browser tests. With `on`, prefix rules for `check`, `full check` and `docs check` apply across projects. Exclude `executor tests`, `baseline tests` and row acceptance from these rules. Only the main agent runs full checks.

Ask questions and report results in the user's language. If unknown, match the language of the plan rows.
