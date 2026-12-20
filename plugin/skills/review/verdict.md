# Verdict file format

`review-check.sh` writes one JSON draft (`final: false`, `value: null`) at `<state-directory-parent>/verdicts/<row>/<timestamp>-<pid>.json` (locally under `.autopilot/verdicts/`).
`verdict.sh finalize` adds the verdict, findings and notes, writes `<draft-name>.final.json` and records its path in row state `verdict`.
Write review reports, PR verdict comments, final reports and questions in the user's language. If unknown, match the language of the plan rows. Preserve protocol values and literal evidence.

| Field | Meaning |
|---|---|
| `row` | Row ID |
| `final` | True once finalized. The merge gate counts only final verdicts |
| `value` | `PASS`, `FAIL`, `ESCALATE` or `ERROR` |
| `head`, `tree` | Reviewed branch tip and tree. Verdicts bind to the tree. Review again if the tip changes |
| `base`, `target` | Target tip at review time and target branch name |
| `merge_base` | Common ancestor used by changeset |
| `preview_tree` | Preview merging head and target. Skip repeated checks and acceptance when the actual merge tree matches (target unchanged) |
| `gates` | `merge` (clean, ff, conflict), `prep`, `doctor`, `check`, `accept` (each has `{cmd, exit, out}`, acceptance adds `kind`), `changeset` (changeset.sh output) |
| `gates.retention` | Artifact retention violation or `null`. A violation forces FAIL before prerequisite, T1 or intent escalation |
| `gates_ok` | Whether all gates passed |
| `error` | Why gates could not run, including output tail for setup or diagnostics failures. Forces ERROR |
| `prerequisite` | First `alice: missing prerequisite: <reason>` line in check or acceptance output. Forces ESCALATE with that line as note |
| `needs_judgment`, `t1` | Changeset judgment items (T1 candidates, intent diff, outside area, overlap) and whether any qualify as T1 |
| `findings` | List of `{id, axis, block, claim, where?, evidence?}`. Axes are `spec`, `standards`, `gate`, `adversarial` |
| `evidence` | Required nonblank string for local PASS. Include verified acceptance and check results and verification per finding or state there were none |
| `note` | Rationale, questions or reasons |
| `t1_approved` | Whether user approval allowed final PASS for T1 or irreversible work |
| `reversible`, `reversible_why` | Whether reverting after merge restores the original state and why, as assessed by reviewer. Missing answers are `null` |
| `irreversible` | `t1` or `reversible: false`. Recheck user approval in the target plan before local merge. Humans merge these PRs |

Local `finalize --review <file>` reads the [reviewer response](reviewer.md) with top-level `evidence`. Only its boolean `reversible` and `reversible_why` supply reversibility. Validate response findings together with additional `--findings`.
Local PASS requires response `value` PASS. T1 or irreversible work requires both `--t1-approved` and the user's `approved:` line under the row at the target commit. PR jobs pass reversibility via `--sink none`.

## Verdicts

| Value | Meaning | Next |
|---|---|---|
| `PASS` | Gates passed, no blockers. T1 or irreversible work approved and other judgments justified in `note` | Merge |
| `FAIL` | Gate failure or reproducible blocking finding | Rework findings. Use hold-blocked at the circuit breaker (same issue twice or consecutive limit) |
| `ESCALATE` | Human decision required (T1, irreversibility or plan mismatch), including otherwise successful irreversible reviews | hold-decision (PR label `alice:decision-needed`). Ask in `note` |
| `ERROR` | Tool, authentication or environment prevented review | Retry review only, without rework |

## Environment errors and missing prerequisites

- Failed `env setup` or `env doctor` means ERROR. Include the output tail in `error`. Restore the environment and retry review only.
- If an external machine prerequisite prevents checks or acceptance, the command prints `alice: missing prerequisite: <reason>` on its own line. ESCALATE via `prerequisite` and exclude from rework and FAIL counts.
- Without that marker, any failed check or acceptance means FAIL regardless of exit code (including 77).

## Blocking criteria

Require reproducible `evidence` for `block: true` such as a failed command and output, a line broken by this change or a guardrail violation location.
Record pre-existing issues, preferences and smells as `block: false` for possible follow-up.
Prioritize acceptance, delegated scope (area and goal), then guardrails. Keep other observations as notes.
