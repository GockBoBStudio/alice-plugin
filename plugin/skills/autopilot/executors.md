# Executor allocation

`scripts/dispatch.sh` handles executor selection, briefs, timeouts, commit prevention and records. The main agent makes the following decisions.

- Grade by uncertainty and cost of failure or reversal. Use `high` for design judgment, difficult reversal or unclear causes, `mid` for clear goals and methods, and `low` for mechanical changes requiring little judgment (docs, names or formatting).
- On low quota (30), wrap up active rows and record the reason and `recheck_at` in the report. Schedule a wake-up then retry. If unavailable, background `perl -e 'sleep shift' <seconds>`. Commands beginning with `sleep` may block instead of running in the background. Leave the plan unchanged.
- Dispatch exits 1 when the executor's final text does not end with the completion marker from the brief. Inspect the row worktree first and continue usable work with `--fix`.
- If an executor produces no usable work (1), run `abort-row.sh <row>` and delegate via `dispatch.sh <row> --skip <executor>`. Try each remaining executor once, then set `hold-blocked` if all fail. For usable work from an unavailable executor, hand off via `--fix` and optionally `--skip` without resetting.
- Wait on contention (31) per SKILL §4.
- When dispatch exits 32, the run has reached `max rows`. Stop dispatching new rows, let active rows finish and report. Preserve row state and the plan. `scripts/dispatch.sh --new-run` starts a fresh count for the next run.
- When a permission denial ends a run early, dispatch resumes the session once with the refused command or path named. If the run is still unfinished, dispatch exits 1 and prints it. For allowlist-based executors ask whether to add the tool to `~/.config/alice/executors.tsv`. Never add secret reads. Use `--skip` for that executor until resolved.
- When launching another row, use `--skip` for tools currently used outside dispatch by review or consult.
- For Claude (20), pass dispatch's model and effort unchanged to Agent's `model` and `effort`. Avoid `isolation: "worktree"`.
- Use only executor and advisory tools and models from `scripts/models.sh table`. Each executor grade (`high`, `mid`, `low`) and `advisory` can be disabled separately with `-` in `models.tsv`; remove the row to disable a tool completely. Change the model table only through [model replacement](#model-replacement).
- Run each new executor CLI to verify it propagates dispatch's commit protection environment to its shell.
- Limit writes to the row worktree and tests to the brief's test section and row acceptance. Deny irreversible commands, external effects and secret reads. `executors.tsv` defines per-tool permission lists.
- Dispatch lists the commands an executor could not run (`ALICE_NOT_RUN` lines in its final text). Review each one and run it in the row worktree, unless the PR checks cover it. For Claude, read these lines in the agent's report. The header of `executors.tsv` records what the Codex sandbox itself blocks. For Codex executors, reviewer approval can let a blocked command run outside the sandbox. The Codex advisory template uses the read-only sandbox with `approval_policy` set to `never` and `--ignore-rules`. Only the main agent runs full checks.

## Model replacement

Use this when `scripts/models.sh outdated` reports a gone, retiring or newer model, or the user asks for another model. Never edit the table while unattended. Report the finding and its suggested replacement instead.

1. Show the user the exact table lines that would change, as current and proposed lines. The user table is `${XDG_CONFIG_HOME:-~/.config}/alice/models.tsv`. Never edit the bundled `models.default.tsv`. A new user table replaces it entirely, so include every row to keep.
2. Get approval.
3. Try the candidate once: `scripts/ask.sh --model <model[@effort]> <tool> <question-file>`. This uses the tool's read-only advisory command, also when its advisory role is `-`. It leaves the table unchanged. Agent tools and custom tools without an advisory command take no `--model`. Claude aliases (opus, sonnet, haiku, fable) follow new releases by themselves. To try a different Claude model or effort, use one fresh Agent call.
4. If the trial fails, leave the table unchanged and report the failure.
5. If it succeeds, edit only the approved lines, then run `scripts/models.sh check`.

Ask questions and report results in the user's language. If unknown, match the language of the plan rows.
