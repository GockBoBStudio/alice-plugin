---
name: autopilot
description: Run all remaining plan rows autonomously while the user is away. Trigger only on "/alice:autopilot" or an explicit request to continue unattended through the end of the plan. The main agent coordinates and delegates implementation and review to executors and reviewers or a PR review job.
---

# Autopilot

Write review reports, PR verdict comments, final reports and questions in the user's language. If unknown, match the language of the plan rows.

Recover after compaction or restart from the plan (remaining work), `scripts/rowstate.sh` (machine state) and merge commits (completion record commits on row branches in PR mode). In PR mode run `pr-row.sh sync` first.
See [setup](SETUP.md), [executor decisions](executors.md), `executors.tsv` command templates and script headers for usage and exit codes.
Parenthetical cases are examples. For other cases consider reversibility, intent checks and conflicts with other work.

## 0. Start while the user is present

1. Split large rows. Specify `area:` on every row, including shared changes such as versions, generated files and goldens. Use `depends: none` only when clearly independent of earlier results.
   - When the project has `qa setup`, every row that changes what users see must include `— verify: <scenario>` with concrete steps and an observable expected result. A scenario that starts from a deep state names the prepared state (seed data, saved state or URL), and rules and long progressions belong in end-to-end tests.
   - Run `scripts/plan-lint.sh`. Acceptance is mandatory. Outside docs and plans, commands like `true` or `:` that verify no behavior are rejected. Matching the configured `check` only warns. In that case verify the check gained a test covering changed behavior or that refactoring preserved behavior.
   - When a row describes a look, motion or effect in words that could mean different results, settle the terms with [Clarify](../clarify/SKILL.md) and write them into the row's goal and any `verify` scenario.
2. Ask once if the `## autopilot` section is missing.
3. Ask about remaining T1 candidates (§1) via `AskUserQuestion` in groups of four. Record answers under each row as `decision:`. If the user skips assessment, mark candidates `hold-decision(<question>)`. Identify unattended commands missing from the allowlist.
   In PR mode commit plan edits and submit a plan PR via `pr-row.sh plan` or have the user put them on the remote target. The main agent never pushes to target. Start new rows only after the plan PR merges and sync runs.
4. Run `scripts/ap-start.sh` and show the table. Resolve inconsistencies first on exit 10. On exit 3 provide the Claude session via `--session-pid`.
   Then run `scripts/dispatch.sh --new-run` to start this run's `max rows` count. Skip it when resuming the same run after compaction or restart.

## 1. Decision tiers

Classify each executor proposal, review finding and main agent choice. Raise uncertain cases one tier.

| Tier | Criteria | Action |
|---|---|---|
| **T1** Major design | T1 from `changeset.sh` or `merge-row.sh`, data, external effects, deployments, scope, row order or completion criteria. Interface changes alone are exempt when intent checks pass | Hold and ask the user |
| **T2** Ambiguous | Easy to reverse with no clear default | [Consult](../consult/SKILL.md) |
| **T3** Minor | Clear default | Use it and record only departures from convention |

- Never downgrade a script's T1. Local approval requires the user to commit an indented `approved:` line below the row in the target branch plan. Mentioning the change in the row is insufficient.
- Leave T1 work unimplemented. Never guess or partially merge. Mark `hold-decision(<question>)` with options, recommendation and affected rows. Park via `abort-row.sh <row> --park` and continue with independent work (PR ESCALATE follows §3b). Ask immediately if the user is present.
- For T2 send consult a self-contained question covering the decision, options, trade-offs, principles and reasons reversal is easy. Take a majority and record minority risks. On a split prefer the easiest reversal, overriding consult's human handoff. Design changes are T1.
- Record one line under the row as `decision: <decision> / <choice> / <reason> / <how to reverse>`.
- When asking, lead with the best end state and include rationale and cost. Go beyond a binary accept/revert choice.

## 2. State

- Add small work as rows in the related plan. Create a plan only for a new roadmap item (`- [ ] <title> — plan: <plan file>`).
- Keep live state outside the plan. Only holds get `hold-decision(…)` or `hold-blocked(…)` prefixes. In PR mode keep holds in row state.
- Record completion with `[x]` and a `Row: <row>` trailer. When no open rows remain, delete the plan and check its item in `docs/autopilot/roadmap.md` if present. Keep the roadmap.
- Cancel a row by deleting it only with user approval.
- The plugin's plan pane (`/planpane`) shows `ap-status.sh --json` as a roadmap → plan → row tree with progress. It opens by itself in an autopilot repository.

## 3. Row loop for the coordinating main agent

**Interactive CLI turn rules**. Keep long tasks off the main turn.
- Always launch in the background and end the turn for `dispatch.sh`, `row-check.sh`, `pr-row.sh submit`, `pr-row.sh wait` and `merge-row.sh` (Bash `run_in_background` or short REPL `.timeout()`).
- When completion opens the next turn, check exit code and output, then choose only the next step and launch it in the background. Short commands (`ap-status.sh`, `rowstate.sh`, `pr-row.sh` update or sync) may run in that turn.
- Never await a single script loop spanning multiple rows or steps. Interrupting it kills dispatch and wait inside it (§4).
- Never run autopilot in `claude -p` because completion notifications are unavailable.

1. Pick a row from `ap-status.sh --next` and delegate via `dispatch.sh --start <worktree-directory> <row>` (§5).
2. On completion run `row-check.sh <row>` (add `--full` for integration tests). Use target configuration in the row worktree for `env setup` → `env doctor` → check, or `docs check` for docs only. In PR mode it only confirms changes (and lints changed plans); the PR runs the checks.
   - On 1 request fixes and retry. On 12 use §4's circuit breaker. On 3 (environment ERROR) or 10 (missing prerequisite ESCALATE) skip committing and follow §4. On 2 inspect configuration and state first. For `--full` add a missing `full check` required by `needs full`.
   - An empty branch also returns 1. Inspect dispatch output and delegate again (use `--skip` for permission denial). Use `--allow-empty` only for intentionally empty changes such as work outside the repository.
   - Copy check duration warnings on success into the submission report. Request reductions if the row added slow tests.
   - After success inspect new out-of-area paths with `row-commit.sh <row> --preview`, then commit via `row-commit.sh <row> -m "<title>"`. Never commit directly with `git add -A`. Exclude artifacts via `--exclude <path>` or suggest .gitignore entries. Clean the worktree and recheck if inputs changed. Require full repository-relative paths for out-of-area changes in the target plan row body or on an indented `outside area:` line below the row, delimited by commas, spaces or backticks. Report paths and reasons and justify PASS via `--note`. Remove unlisted changes or update the plan first.
3. Follow [review](../review/SKILL.md) in order. Run `review-check.sh`, a fresh reviewer, adversarial and comment audits only on first full review, then `verdict.sh finalize <draft> <value> --review <reviewer-json>`. Local PASS requires reviewer JSON with reversibility and evidence. For T1 or irreversible changes supply `--t1-approved` only after verifying §1 approval. For draft `error` or `prerequisite` skip the reviewer and finalize ERROR or ESCALATE respectively (§4). Exclude the work conversation. Compare cautions with the diff and record violations as findings and on the row. Tell subagents needing scratch space to use only fresh `mktemp -d` directories and remove them afterward. Repeat this for `ask.sh` branches since deletion protection covers only Claude subagent Bash.
4. Act on `verdict.sh` exit codes.
   - 0 PASS → step 5.
   - 1 FAIL → send findings to the same session via `dispatch.sh <row> --fix <file>`. Rework first compares latest row and target. Repeat from step 2. Re-review only prior findings and gates.
   - 12 → §4 circuit breaker.
   - 10 ESCALATE → `hold-decision` with the question in the verdict note. Continue with an independent row.
   - 3 ERROR → retry review alone. After two consecutive errors use `hold-blocked(review environment)`.
5. Run `rowstate.sh set <row> status="merge-pending" head=<tip>`, then launch `merge-row.sh <row>`. For intent diffs add `--t1-approved` after §1 approval. On 10 hold for approval. If the row tip changes after verdict, repeat from step 3. On 5 (environment ERROR) or 11 (missing prerequisite) undo the merge and follow §4. On 4 with `④ User approval required:` set `hold-decision` and ask. Agents never write `approved:` lines. Retry merge after the user adds one on target. See script header for other cases.

Never implement directly or review rows in batches. `brief.sh` includes the [work procedure](../work/SKILL.md).

## 3a. Parallel work

- Run independent rows with disjoint areas concurrently when results will match serial execution. Serialize if unsure.
- Give each row its own worktree. Reserve the main directory for state records and merging. Reset only via `abort-row.sh`.
- Never edit plans on row branches except for the `pr-row.sh` completion commit. The main agent creates receiving rows on target first.
- Fill available slots and advance each row's §3 loop independently one step at a time.

## 3b. PR mode (`review env` set to `github-pr`)

Keep §3 steps 1–2 (delegate, confirm changes, commit). Run no `check` or `full check` locally. Executors run only the tests that exercise their diff. The [PR review job](../review/github/README.md) handles review and merging in place of steps 3–5. Skip duplicate local review.

1. Save the submission report (changes, acceptance results, remaining work and T2 decision lines) in a fresh `mktemp -d` directory. Launch `pr-row.sh submit <row> --report <file>` in the background and end the turn. Allow several minutes for review. On 31 (`serial prs`, another row pr-pending) leave this row committed. Submit one at a time after the earlier wait finishes. If it merged, run `pr-row.sh update <row>`, then `row-check.sh <row>` before submit. Different rows can review concurrently. Submit checks the serial queue before review and again before pushing. Resubmit to the same PR after rework.
   - Submit runs the comment audit and, for code changes, [adversarial review](scripts/code-review.sh) in parallel. Both default on. On exit 32 pass the single redacted file to `dispatch.sh <row> --fix <file>`, then repeat from §3 step 2 and resubmit. If the executor made no changes, skip `row-commit.sh` and resubmit directly. Submit repeats pending code findings with exit 32 until fix dispatch or `submit review` is turned off. Fix comment findings. Verify each code finding, fix real issues and leave the rest. Keep dismissal reasons out of reports and PRs.
   - Only unresolved comments are rechecked. `--audit-skip <reason>` overrides comments alone and publishes that reason in the PR body. Successful code review lasts through rework and handovers until abort or fresh assignment. Failures warn and retry on the next submission. Allow 300 seconds for comments and 600 per code reviewer.
2. Immediately after submit in the same turn that receives its successful completion, launch `pr-row.sh wait <row>` in the background and end the turn. This is mandatory. Follow the exit code.
   - 0 merged → relay any comment audit findings printed by `wait`, then continue to the next row.
   - 1 FAIL → send findings via `dispatch.sh <row> --fix <file>`, repeat from §3 step 2 and resubmit. On 12 use §4's circuit breaker.
   - 10 ESCALATE → record hold-decision and leave the PR open for human merge. Ask §4's question for missing prerequisites. Relay the question from the reason file, background `pr-row.sh wait <row> --until-merged` and proceed with independent work. Exit 0 completes the row and releases dependents. On 2 (closed unmerged) notify the user. Include PR number and reason in final report item 1.
   - 4 update required → run `pr-row.sh update <row>` then `row-check.sh <row>`. Submit only on success. With commit hooks, update leaves the merge staged for submit (or `row-commit.sh` after rework) to commit. Never rebuild the row branch manually. On update exit 3 (conflict) decide between one resolution attempt (`--fix`) and hold-blocked.
   - 3 ERROR → relay the environment reason verbatim (§4), restore the environment without rework, run `pr-row.sh rerun <row>` then wait. If setup commands changed on the row branch, check, commit and submit. On rerun exit 4 follow the update procedure above to avoid rerunning stale workflows or setup. On 13 (two consecutive errors) use hold-blocked(review environment). Exclude 30 (reviewer quota) from counts and rerun when quota returns.
3. Before selecting another row and after compaction or restart run `pr-row.sh sync`. Startup sync picks up merges made while the session was closed. Restart wait for `pr-pending` rows and `wait --until-merged` for open hold-decision PRs.

- For human or paid acceptance the job merges only with a user-written `approved:` line on target. Agents never write it.
- The PR job audits changed comments after a fresh reviewer verdict other than ERROR on the first full review. It skips the audit after a trusted PASS, FAIL or ESCALATE comment or when reusing a verdict. Audit findings are nonblocking, and audit failure is disclosed in the verdict comment. Relay findings from `wait --until-merged` after a human merge as well.
- Never push to target. Keep holds in state and T2 decisions in submission reports. Submit plan changes via `pr-row.sh plan`. Write other user cautions to file, ask the user to commit and push, and pass them via `--brief` until then.

## 4. Stops and circuit breakers

- **Environment ERROR**. For failed setup or diagnostics relay the output tail reason verbatim. Ask humans to supply machine prerequisites such as SDKs or hardware. For repository tools advise fixing the install command called by `env setup` on the row branch (configuration keys come from target). Restore the environment and retry from the failed step without code rework (`--fix`). Leave FAIL counts unchanged. Use hold-blocked after two consecutive ERRORs.
- **Missing prerequisite ESCALATE**. Relay `alice: missing prerequisite: <reason>` verbatim and ask whether to supply the machine prerequisite or change acceptance. Set hold-decision and exclude from rework and FAIL counts. See [verdict rules](../review/verdict.md#environment-errors-and-missing-prerequisites).
- Avoid external effects (push, deploy, publish, pay, external transfers, destructive deletion). In PR mode only `pr-row.sh` actions are exceptions. Jobs or humans merge.
- Trip the breaker after two failures for the same issue (`fail-sig.sh`) or five consecutive failures across issues. On exit 12 from `row-check.sh`, `verdict.sh` or `pr-row.sh wait`, set `hold-blocked(<cause>)`, run `abort-row.sh <row> --park` and proceed with an independent row.
- If no rows can run, go to §6. On insufficient quota (dispatch exit 30) wait per [executor guidance](executors.md) and resume.
- **Run budget**. Optional keys `max rows`, `max parallel` and `quota unknown` cap a run. On dispatch exit 32 (`max rows` reached) stop dispatching new rows, finish rows already in flight and report under §6, keeping row state and the plan. On exit 30 with only `quota unknown (quota unknown: hold)` reasons and no recheck time, stop and report instead of waiting. `max parallel` reached exits 31 like a busy executor. `pr-row.sh wait <row> --until-merged --timeout <seconds>` exits 5 when the PR is still open. Report it and keep its hold.
- A busy executor (dispatch exit 31) also means wait. Preserve row and fix instructions. Retry the same dispatch on another completion notification. Rows under check or review, awaiting FAIL fixes or pr-pending release their executor. A fix dispatch (`--fix`) claims it again.
- If dispatch dies during execution, `ap-status.sh` and `ap-start.sh` show the interrupted status `interrupted`. Background `dispatch.sh <row> --fix <file>` with instructions to inspect git status and diff and finish the interrupted work.
- Never stop to reduce scope or cancel rows unilaterally.

## 5. Executor briefs

- Use only `dispatch.sh` for new work, resumes, fixes and handoffs. See its header and `executors.md` for exit handling.
- Supply row-specific instructions via `--fix <file>` for repairs or `--brief <file>` to append to the initial `brief.sh` output. Create a fresh `mktemp -d` directory each time.
- Non-Claude executors lack CLAUDE.md, memory and conversation context. Include applicable instructions verbatim in cautions for recurring rules or `--brief` for one row.
- Immediately add user cautions to the `cautions` file as `- [active] <date> <original text>`. Describe the desired outcome and procedure.

## 6. Completion and reporting

- Report one line per row with merge hash (also PR number in PR mode), verdict, rework count, fixes from review, checks and next row.
- When all rows finish or none can run, background `env setup` → `env doctor` → `full check` on target (skip in PR mode). Handle environment issues per §4. Allow up to two repairs for code failures. If still failing, lead with the failure and withhold completion.
- Order the final report by (1) hold-decision questions, options, recommendations and affected rows, (2) blocked rows including dependencies, causes and branches, (3) consult decisions with choice, rationale and reversal, (4) completed rows and merge hashes, (5) unconventional T3 choices, (6) check duration warnings and (7) gone, retiring and newer models from `models.sh outdated`, with executors skipped for them. If over `check target`, propose a row to shorten checks for user decision. The main agent must not add it directly to the plan. Leave the model table unchanged ([model replacement](executors.md#model-replacement)).
- For every task reproduce executor and model exactly from the model table and explain any switches.
