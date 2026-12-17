---
name: consult
description: Collect independent advice from each advisory model on a difficult decision or brainstorm ideas. Once all respond, synthesize agreement, disagreements and new risks or merge idea lists. Trigger on "/alice:consult", "ask several models", "get advice", "I cannot decide" or "gather ideas". Exclude trivial decisions, code-verifiable facts and code review.
---

# Consult

Ask different models the same question independently. Synthesize once all responses are in.
Write questions to the user and final reports in the user's language. If unknown, match the plan rows.

## Panel

- Use the rows from `../autopilot/scripts/ask.sh --panel` (tool, model, invocation method). Without a model table only claude participates.
  For shell (`셸`) run `ask.sh <tool> <question-file>`. For `Agent` use a fresh subagent with that model and effort.
- Give no votes to tools or agents outside the panel.
- Proceed with a single vote when necessary. Report that one vote provides no cross-check. Explain how to add votes via the advisory column.
- Never silently change models. Report invalid model names as failed votes and notify the user without substitution.

## Procedure

### 1. Prepare a neutral, self-contained question

Write one question file such as `<dir>/q.md` under a fresh `mktemp -d` directory. Recipients lack conversation context.

- Begin with “This is a consultation. Read only necessary files and output the answer directly. Do not create a plan file, request approval, edit files or run commands that change state.”
- Provide the goal, constraints (including exclusions and reasons) and neutral options. Omit the main agent's preference.
- Refer to relevant files by path without copying their contents.
- Request a concise recommendation with rationale, the biggest risk per option and missed alternatives.
- For brainstorming request N distinct ideas, each with a one-line description, benefit and largest risk. Include less obvious directions.

Withhold your own opinion until all responses arrive.

### 2. Request all votes together

Launch the entire panel concurrently in one response. Background shell votes with `ask.sh <tool> <dir>/q.md --out <dir>/<tool>` (default timeout 600 seconds). Send the complete question file as the Agent prompt.

**Wait for all responses before synthesizing.** Never draw interim conclusions or revise other questions based on early replies.

### 3. Handle failures

- On one failed vote (`ask.sh` exit 1 or 2), continue with the rest. Identify the failed vote and reason.
- For authentication errors give the user the login command. Avoid repeating the identical call.
- If a model creates a plan or requests approval instead of answering, retry once with the preamble.
- If permission denial leaves an empty answer, identify the blocked tool. For read operations suggest a narrow allowlist addition without broad file access.

### 4. Synthesize in your own words

```
Decision table
| Vote (tool and model) | Recommendation | Key reason | Biggest risk |
Agreement count (3/3, 2/3 or split)
Where and why votes differ
New options and risks (include valid points even from a single vote)
One recommendation and rationale, explaining exclusions based on conversation-only constraints
```

- Recommend the majority direction and mitigate minority concerns. Explain any choice of a better-supported minority view.
- On a split, describe when each option fits and defer to the user. For autopilot T2 choose the easiest reversal without waiting.
- Project documents and user instructions take precedence over conflicting advice.

For brainstorming use this format.

```
Deduplicated ideas with attribution
| Idea | Source | Benefit | Biggest risk |
Directions shared by multiple votes
Novel ideas from single votes, listed separately
Two or three promising candidates with reasons (user makes the final choice)
```

## Exclusions

Skip trivial choices, facts verifiable in code or docs, [code review](../review/SKILL.md) and decisions too small to justify the cost.
Use only for decisions the user finds difficult, costly-to-reverse choices or requested brainstorming.
