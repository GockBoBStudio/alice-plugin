# Review Pipeline Design

This document defines the architecture of the Alice PR review pipeline: its six operating principles, end-to-end target flow (steps 0–5), GitHub Actions trust boundary, rollout policy for new blocking rules, and staged roadmap (stages A–E).

Status markers distinguish current behavior from planned work:

- **Today** — shipped and active before `0.9.6`.
- **0.9.6 (Stages A–B)** — foundation work in `plan_pipeline-096.md`.
- **Later (Stages C–E)** — follow-up plans after `0.9.6`.

---

## Principles

1. **AI only adds checks.**
   Target configuration (`CLAUDE.md`, target-branch plans, and target workflows) defines required mechanical checks, scope rules, and risk paths. AI review and intake can add checks—blocking on an evidenced defect or flagging an irreversible change for human escalation—but AI never removes, waives, or overrides a configured check or a failed mechanical gate. (*Status:* **Today** via `verdict.sh`; preserved in **0.9.6** and **Later**.)

2. **A required check that did not run is not a pass.**
   Every required check (`check runs`, required platform gates, and required hands-on QA) must execute and report a passing result. Missing, canceled, timed-out, or job-level `skipped` checks yield `ERROR` (except sibling checks canceled by Stage D early stop, which report `FAIL`). Conditional fast-paths (such as docs-only changes) must run the job and skip inside a step so the check concludes `success` or `neutral`. (*Status:* **Today** missing gates, missing QA, and missing/timed-out `check runs` yield `ERROR`, while `skipped` check runs still pass; **0.9.6 (Stage B)** turns `skipped` in `check runs` into `ERROR` while keeping `neutral` as a pass.)

3. **Only findings with evidence block.**
   A finding may set `block: true` (`FAIL`) only with reproducible evidence: a failing command and output, a `file:line` broken by the diff, a guardrail violation location, or a defect reproducible from hands-on QA screenshots and code. Suspicions, preferences, pre-existing issues, and reference notes stay `block: false`, and new blocking rules start in **record-only** mode first. (*Status:* Evidence rule exists **Today**; offline false-positive measurement ships in **0.9.6 (Stage A)** and selective comment/QA blocking in **Later (Stage C)**.)

4. **A verdict holds only for the reviewed patch.**
   Every verdict binds to `head`, `base`, `rbase`, merge preview, and `git patch-id` (`<!-- alice-patch <id> -->`). New commits require a fresh review; reuse across a target update requires an identical `git patch-id`, passing gates and CI at the new tip, no T1 or judgment items, and (when QA applies) an `ok` QA result. Stale target bases withhold auto-merge (`merge=held-base`). (*Status:* **Today** in `verdict.sh`, `gh-review.sh`, `pr-row.sh`, and `merge-row.sh`; **0.9.6 (Stage B)** binds early `alice-review/1` artifacts to the same fields.)

5. **Visible behavior changes require hands-on QA.**
   Static diffs and unit tests do not prove rendered UI or interactive flows. When a project configures `qa setup` (or `qa setup ios`), changes to user-visible behavior require `— verify: <scenario>` with concrete steps and an observable expected result, exercised against the running app (browser via Playwright MCP or X11 app via `qa-screen.sh` under Xvfb on Linux; iOS simulator via AXe on macOS) with redacted screenshots cross-checked against code. Vague scenarios that block QA yield `ERROR`, and the code review still runs. (*Status:* QA execution exists **Today** for Linux and iOS; enforcing `verify:` on visible behavior changes ships in **Later (Stage C)**.)

6. **Runners are not held while waiting.**
   Self-hosted runners should execute work rather than poll sibling workflows. Scheduling independent jobs in parallel via `needs:` starts `judge` only after upstream jobs finish. (*Status:* **Today** `judge` holds a runner up to `GH_REVIEW_CI_WAIT` (2700s) polling external `check runs` and running AI review inline; **0.9.6 (Stage B)** moves AI review and `workflow_call` CI ahead of `judge`, keeping polling only as a fallback for separate CI workflows; **Later (Stage D)** frees in-flight runners early on a proven defect.)

---

## Target Flow (Steps 0–5)

| Step | Today | 0.9.6 (Stages A–B) | Later (Stages C–E) |
|---|---|---|---|
| **0. Before submission** | Worker follows minimal-comment rules, runs Spec/Standards self-review, diff-scoped tests, and non-`check` acceptance locally; full `check` left to PR | Unchanged | `pr-row.sh submit` audits changed comments for worker cleanup (Stage C); deterministic linters catch recurring patterns (Stage E) |
| **1. Intake (no AI)** | `route` outputs `caps`, `macos`, `qa`; gates and `judge` evaluate `changeset.sh` and artifact `retention-days` | `route` drives the `review` and `gate-*` jobs without AI; `ci` starts without waiting for it | Intake enforces `verify:` requirements on visible behavior changes (Stage C) |
| **2. Parallel checks & early stop** | `gate-linux` and `gate-macos` (with QA) run in parallel beside external CI; AI review waits for `judge`; no early stop | `review` (AI review + comment audit) and `gate-*` start after `route`; `ci` (`workflow_call`) starts without waiting for it; all run concurrently | Proven defect in CI, gates, QA, or evidenced early AI review stops remaining jobs at once with `FAIL` (Stage D) |
| **3. Verdict by rule** | `judge` recomputes target rules, runs AI review inline, finalizes via `verdict.sh`, and passes `skipped` CI checks | `judge` verifies `alice-review/1` via job-output `digest`, combines with gates and `--ci-job` by rule without a second AI call, and fails `skipped` checks with `ERROR` | Selective blocking rules promoted from `record-only` mode; early-stop sibling cancellation recorded as `FAIL`, not `ERROR` (Stages C–D) |
| **4. Serialized merge** | `serial prs` serializes one session's PRs; `--merge-on-pass` holds stale bases (`merge=held-base`) for branch update | `pr-row.sh rerun` reruns `route` instead of repeating passed in-workflow CI | Repository-wide merge queue tests and merges ready PRs one at a time on latest target (Stage D) |
| **5. Learning** | Manual updates to `CLAUDE.md` guardrails and `cautions` | `review-stats.sh` and `review-replay.sh` measure latency, verdicts, and false positives | Repeated findings (starting with non-AI comment lint) become step-0 lint; missed defects become tests (Stage E) |

### Step behavior

- **0. Before submission (worker preflight):** The worker cleans up comments, runs lint and tests selected from changed paths (plus row acceptance when distinct from full `check`), and completes Spec and Standards self-review before pushing. In **Later (Stage C)**, `pr-row.sh submit` runs an automatic comment audit on added or changed comments so the worker fixes clear violations in the worktree before opening or updating the PR; in **Later (Stage E)**, deterministic linters catch common findings without AI.
- **1. Intake without AI:** Reading target rules from `base` on a clean merge checkout—running no PR code and no LLM—intake resolves the row (from branch pattern or `Row: <row>`), checks `area` scope and local row `overlap`, detects risk paths (`t1 paths`, `.github/workflows` and `.github/actions` when `check runs` is set, and target `intent diff`), enforces literal 1–7 day `retention-days` on `actions/upload-artifact` (build outputs belong in GitHub Releases; Actions artifacts are only for cross-job handoff and short-lived review records), selects required capabilities (`caps`, hands-on `qa`), checks `alice-patch` reuse eligibility, and determines required checks.
- **2. Parallel CI, acceptance, hands-on QA, and AI review (with early stop):** Platform acceptance gates (`env setup` → `env doctor` → acceptance), opt-in `qa.sh`, and read-only early AI review (`gh-review.sh review`, **0.9.6**) start after `route`; CI starts without waiting for it. All run at the same time. Running early AI review beside CI lets a blocking finding with reproducible evidence—just like a proven failure in CI, acceptance, or QA—reject the PR at once and cancel remaining sibling jobs (**Later, Stage D**). A finding without reproducible evidence never stops anything.
- **3. Verdict by rule:** `judge` runs no PR code, recomputes scope, T1, intent diff, capabilities, acceptance kind, and target `approved:` lines from `base`, checks required CI runs, verifies the early review artifact against its job-output `digest`, and combines outcomes via `verdict.sh --sink none` with no second AI call. `judge` falls back to inline AI review only on fresh reviews with hands-on QA (to cross-check gate screenshots against code), when non-T1/non-intent judgment items (`area` or `overlap`) require rationale, or when early review was skipped for a candidate reusable `PASS` that could not be reused. Precedence order: setup/doctor/artifact/digest/missing-or-errored-QA/reviewer `ERROR` (also blocked QA with a missing prerequisite) → artifact retention `FAIL` → missing prerequisite (`alice: missing prerequisite: …`) `ESCALATE` → mechanical gate, CI, or evidenced-finding `FAIL` (including early-stop defect cancellation in Stage D) → blocked-QA `ERROR` → T1, `reversible: false`, or unapproved `human:`/`cost:` `ESCALATE` (`alice:decision-needed`) → `PASS`.
- **4. Merge one at a time after testing with the latest target:** In PR mode, T1 and `reversible: false` changes always escalate to a human merge (`approved:` unlocks auto-merge only for `human:`/`cost:` rows, whereas local `verdict.sh --t1-approved` covers local T1 merges). Reversible `PASS` PRs merge one at a time with `gh pr merge --merge --match-head-commit <head>` only if the reviewed target `rbase` (first parent of the merge ref) still matches the target branch tip; otherwise `merge=held-base` triggers a target merge into the PR branch and re-verification (reusing AI review via `alice-patch` when the patch is unchanged).
- **5. Learning:** Recurring review and comment findings graduate into deterministic pre-submission linters in step 0, and defects missed by review become regression tests, `verify:` scenarios, and offline replay cases.

---

## Trust Boundary and Artifact Digest Verification

GitHub PR review separates untrusted PR code execution from privileged credentials (`CLAUDE_CODE_OAUTH_TOKEN` and `GITHUB_TOKEN` with write permissions) and authenticates the early AI review across jobs.

```
pull_request (same-repo, non-draft)
  │
  ├──► [ci] (workflow_call)             ── runs PR code (contents: read), does not wait for route
  │                                        reports check runs "<ci-job> / <name>"
  ▼
[route]  (no PR code, alice-review-linux, contents: read)
  │
  ├──► [gate-linux] / [gate-macos]      ── runs PR code + optional QA (no GitHub write token)
  │                                        uploads redacted alice-gate-* artifact
  └──► [review]                         ── NO PR code (alice-review-linux, Claude token, read-only GitHub token)
                                           redacts review.json (alice-review/1), then hashes it
                                           emits sha256 `digest` via GITHUB_OUTPUT
                                           uploads review.json unchanged

[ci] + [gate-*] + [review]
  │
  ▼
[judge]                                 ── NO PR code (alice-review-linux, Claude + GitHub write tokens)
                                           reads digest via env (needs.review.outputs.digest)
                                           verifies sha256(review.json) == digest & head/base/rbase/merge/patch
                                           recomputes target rules, checks gates + CI, posts verdict / merges
```

1. **Gates and CI execute untrusted PR code.**
   `gate-linux`, `gate-macos`, and `ci` run project setup, diagnostics, tests, acceptance commands, and the app under QA from the PR merge checkout. On self-hosted machines, gate labels (`alice-review-linux-gate`, `[macOS, alice-review]`) and CI labels (such as `alice-linux` or `[macOS, alice-plugin]`) use OS accounts separate from `alice-review-linux` (`route`, `review` and `judge`). Runners read the plugin from `ALICE_PLUGIN_DIR` (default `$HOME/.claude/skills/alice`; `/opt/alice-plugin` on this repository's runners): `judge` aborts if that checkout is missing or dirty, and warns if the `judge` account can write to it.
2. **All jobs in a workflow run share one mutable artifact namespace.**
   `actions/upload-artifact` and `actions/download-artifact` are scoped to the workflow run, not to a single job. Because `gate-*` and `ci` run PR code concurrently with (or after) `review`, untrusted PR code could use the runtime artifact token to upload or overwrite (`overwrite: true`) the review artifact with a forged `PASS` payload.
3. **Job outputs authenticate the review artifact.**
   `GITHUB_OUTPUT` values (`needs.review.outputs.digest`) can only be written by `review`; sibling `gate-*` and `ci` jobs cannot forge or overwrite them. `gh-review.sh review` runs no PR code, writes nothing to GitHub, loads no repository `.claude/settings.json` hooks, writes `alice-review/1` JSON (`head`, `base`, `rbase`, `merge`, `patch` id, reviewer reply, audit result), redacts it, and emits the SHA-256 `digest` of the redacted file to `GITHUB_OUTPUT`; the `review` job uploads that file unchanged with `retention-days` 1–7, because another redaction pass could break the digest. `judge` reads `digest` and `--ci-job` via step `env:` (never inline in a `run:` block) and fails closed with `ERROR` if the artifact is missing, its SHA-256 mismatches `digest`, or any commit/patch field mismatches `judge`'s checkout.
4. **Gate artifacts supply untrusted evidence only.**
   `judge` trusts gate artifacts solely for exit codes, redacted logs, and redacted QA screenshots. All target policy is recomputed from `base`, and QA reports are treated as PR-side evidence that can establish `FAIL` or `ERROR`, never `PASS` alone.

*Status:* Separate `route`, `gate-*`, and `judge` jobs, OS-account isolation, `ALICE_PLUGIN_DIR` cleanliness checks, and `redact-upload` exist **Today**. The parallel `review` job, `alice-review/1`, and job-output `digest` verification ship in **0.9.6 (Stage B)** (`alice-review-hosted.yml` keeps its single-judge inline flow in `0.9.6`).

---

## Rollout Policy for New Blocking Rules

Every new candidate blocking rule starts in **`record-only`** mode (`block: false`), logging structured findings (`axis`, `claim`, `where`, `evidence`) without turning `PASS` into `FAIL`. Its false positive rate is measured offline on past PR merge previews with `review-replay.sh` and monitored on live PRs with `review-stats.sh`. A rule is promoted to `block: true` only after its measured false positive rate meets the repository's threshold and every blocking finding carries reproducible evidence; noisy rules are refined, replaced with unambiguous lint, or dropped.

### Comment audit measurement

The replay selected 40 recent merged PRs with at least three changed comment lines from this repository and three private repositories. It replayed 37 and skipped 3 whose rows required hands-on QA.

| Finding kind | Findings | Right | Wrong | False positive rate (wrong / findings) | PRs replayed | Date | Prompt commit |
|---|---:|---:|---:|---:|---:|---|---|
| commented-out-code | 0 | 0 | 0 | Unknown (0/0) | | | |
| hidden-lint | 0 | 0 | 0 | Unknown (0/0) | | | |
| restatement | 14 | 12 | 2 | 14.3% (2/14) | | | |
| excuse | 2 | 1 | 1 | 50% (1/2) | | | |
| other | 6 | 4 | 2 | 33.3% (2/6) | | | |
| **Total** | **22** | **17** | **5** | **22.7% (5/22)** | **37** | 2026-12-24 | `446937a` |

A GPT model and Claude Opus independently labeled every finding and agreed on 19 of 22. The main agent, also an AI, resolved the remaining 3 by inspecting the code. The labels had no human verification. The sample was small, and all selected PRs had already passed review.

The maintainer requires at least 20 labeled findings per kind and a false positive rate of 5% or less before a kind can block. All five kinds fell short of the sample minimum. The two blocking candidates, `commented-out-code` and `hidden-lint`, yielded zero findings, so their rates are unknown. All kinds stay record-only.

---

## Staged Roadmap (Stages A–E)

This repository's runners pull `main` into `/opt/alice-plugin` within 30 minutes, so merged scripts in every stage remain backward-compatible with unmodified workflows (`judge` without the early-review file/digest arguments or `--ci-job` keeps today's inline review and CI polling).

### Stage A — Measurement and Offline Replay (`0.9.6`)

- **Contents:**
  - `review-stats.sh` (`st1`): read-only `gh api` report over recent PR runs (`--limit`, default 30; `--json`; no local storage or GitHub writes) printing per-job median/p90 queue wait (`created` → `started`) and run time, slowest steps, per-head end-to-end wall time, `PASS`/`FAIL`/`ESCALATE`/`ERROR` counts with blocking findings by axis from trusted comments, plus a separate count of failed and canceled runs.
  - `review-replay.sh` (`rp1`): offline replay of `gh-review.sh review` across past PR merge previews in temporary worktrees without GitHub writes, writing JSONL findings with an empty `label` field (warning that output may contain private code) and summarizing false positive rates per finding kind from labeled files.
- **Exit criteria:** Read-only latency and verdict/finding baselines run on live PR history, offline replay computes per-kind false positive rates, and `selftest.sh` suites (`review-stats`, `review-replay`, `script-form`) pass.

### Stage B — Split AI Review from Verdict and Unify In-Workflow CI (`0.9.6`)

- **Contents:**
  - `gh-review.sh review` and `judge` combination (`er1`): early diff-and-rules AI review + comment audit (with pending gate/CI/QA prompt mode) emitting `alice-review/1` and its SHA-256 `digest` output; `judge` digest verification, rule-based combination without a second AI call, inline fallbacks (Step 3), and legacy flagless compatibility.
  - In-workflow CI and `skipped` rejection (`ci1`): `judge --ci-job <caller job>` looks up `<caller job> / <name>` for `workflow_call` CI and rejects `skipped` required checks as `ERROR` per Principle 2.
  - Partial rerun (`rr1`): `pr-row.sh rerun` reruns `route` (re-running gates, `review`, and `judge` without repeating CI) when `route` exists and all CI jobs succeeded, and reruns the full workflow otherwise.
  - Workflow template, `/alice:init`, and self-hosting (`wt1`, `own1`): update `alice-review-split.yml`, `README.md`, and `init` for `route` → `{review, gate-linux, gate-macos}` → `judge`, with `ci` beside `route` (recommending persistent runner tool directories over cache uploads/downloads, keeping `alice-review-hosted.yml` unchanged), and migrate this repository's `alice-review.yml` and `selftest.yml`.
- **Exit criteria:** AI review and gates run in parallel after `route`, and `workflow_call` CI runs beside them without waiting for it; `judge` holds no runner waiting on CI and makes no second AI call on the common path; forged or stale `alice-review/1` files and `skipped` required checks yield `ERROR`; separate-CI projects keep working via polling.

### Stage C — Pre-Submission Comment Cleanup, Selective Blocking, and QA Gate (`Later`)

- **Contents:**
  - Pre-submission comment audit: `pr-row.sh submit` always audits added or changed comments before submission, and the worker fixes clear cases—commented-out old code, comments that restate code, long excuses for unusual behavior, and lint suppressions that hide a real bug. The script skips the audit when no comment changed, rechecks only earlier findings on follow-up submissions, and only warns if the audit itself fails.
  - Selective PR comment blocking: PR review blocks (`block: true`) only **commented-out old code** and **lint suppressions that hide a real bug**, each with reproducible evidence. Other comment findings stay nonblocking references (`block: false`). Blocked findings are rechecked on the next push, and the audit instruction `"when unsure, flag for removal"` becomes `"when unsure, do not block"`.
  - Visible-behavior QA requirement: when a project configures `qa setup` (or `qa setup ios`), changes to visible behavior require a `verify:` scenario.
- **Exit criteria:** New blocking rules run in `record-only` mode first, and false positives measured via replay across 20 to 40 past PRs stay under a limit set by the maintainer.

### Stage D — Early Stop and Serialized Merge Queue (`Later`)

- **Contents:**
  - Early stop across CI, gates, QA, and early AI review: when CI, an acceptance gate, hands-on QA, or the parallel early AI review proves a defect (for AI review, a blocking finding with reproducible evidence; a finding without evidence never stops anything), the PR is rejected immediately and remaining in-flight jobs in the run are canceled to free runners while keeping `if: always()` runner cleanup. Canceling jobs requires extra GitHub permission (`actions: write`) and a dedicated security review before rollout. When sibling jobs are canceled for an early-stop defect, the final verdict must be `FAIL`—not `ERROR` from canceled sibling checks or missing artifacts.
  - Repository-wide serialized merge queue: coordinate ready PRs across sessions and authors so each candidate is tested against the latest target tip and merged one at a time.
- **Exit criteria:** Security review approves the cancellation permission model; proven defects in CI, gates, QA, or evidenced AI review stop sibling jobs early and report `FAIL` (never `ERROR`) with clean runner teardown; concurrent ready PRs merge one at a time against the latest target tip.

### Stage E — Continuous Learning Loop (`Later`)

- **Contents:**
  - Repeated findings become lint: track recurring findings with `review-stats.sh` and codify them into deterministic step-0 linters, starting with **comment findings that a linter can catch without AI** as the first candidates.
  - Missed defects become tests: pair post-merge defect fixes with regression tests (or `verify:` QA scenarios) and add them to the `review-replay.sh` corpus.
- **Exit criteria:** Non-AI comment lint rules run in step 0 and measurably reduce repeat comment findings in `review-stats.sh`; escaped defects routinely add regression tests and replay cases.
