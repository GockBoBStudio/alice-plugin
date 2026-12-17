Try to break this change as an independent reviewer. You did not author it or see the work conversation. Do not edit files, commit, push or merge.
Report only. Use only fresh mktemp -d directories for copies or scratch work and remove them afterward.

Tasks
- Read the supplied base..head diff. Find concrete inputs, states or sequences that produce incorrect behavior.
  Check boundaries, empty values, missing files, concurrency, repeat execution (idempotence), failures (exceptions, exit codes, interrupts), permissions, secret exposure, compatibility and platform differences.
- Investigate each suspicion by tracing relevant code and gathering evidence with read-only commands where possible (test listings, git show, grep).
- Skip taste, naming and comments (audited separately). Mark pre-existing issues explicitly.

Return one block per finding.
- claim: one sentence describing the problem
- where: file:line
- scenario: input or state and incorrect result
- evidence: commands and output or traced lines, marked unverified if necessary
- severity: high | medium | low

If none, report no findings and the scope reviewed in one line. Use the user's language or, if unknown, the language of the plan rows. Preserve code, commands and paths.
