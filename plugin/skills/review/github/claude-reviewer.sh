#!/bin/bash
# Default gh-review.sh reviewer. Send stdin instructions to claude -p and print {value, note, reversible, reversible_why, findings} JSON.
# Load no settings (--setting-sources "", --strict-mcp-config) and allow only read tools. The reviewer runs from the PR checkout.
# Loading project settings would run PR or gate hooks from .claude/settings.json with the token and load CLAUDE.md as instructions.
# gh-review.sh reads project rules from the target and includes them in the prompt.
# claude-reviewer.sh --ping checks login by asking for "ok" with the same flags in the workflow readiness step.
# ALICE_REVIEW_MODEL overrides the Claude default model. ALICE_REVIEW_ADD_DIRS lists colon-separated Read roots for gate QA artifacts.
main() {
set -u
command -v claude >/dev/null || { echo "claude CLI is missing" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 2; }
schema='{"type":"object","properties":{"value":{"type":"string","enum":["PASS","FAIL","ESCALATE","ERROR"]},"note":{"type":"string"},"reversible":{"type":"boolean"},"reversible_why":{"type":"string"},"findings":{"type":"array","items":{"type":"object","properties":{"id":{"type":"string"},"axis":{"type":"string"},"block":{"type":"boolean"},"claim":{"type":"string"},"where":{"type":"string"},"evidence":{"type":"string"},"kind":{"type":"string"}},"required":["id","axis","block","claim"]}}},"required":["value","note","reversible","reversible_why","findings"]}'
if [ "${1:-}" = --ping ]; then
  out=$(claude -p --setting-sources "" --strict-mcp-config "Reply with only ok" </dev/null 2>&1) || true
  [ "$(printf '%s' "$out" | tail -1 | tr -cd '[:alpha:]' | tr '[:upper:]' '[:lower:]')" = ok ] && exit 0
  echo "claude -p did not answer. Check login via secrets.CLAUDE_CODE_OAUTH_TOKEN. Output:"; printf '%s\n' "$out" | head -20; exit 1
fi
adds=(); IFS=: read -r -a dirs <<< "${ALICE_REVIEW_ADD_DIRS:-}"; for a in ${dirs[@]+"${dirs[@]}"}; do [ -d "$a" ] && adds+=(--add-dir "$a"); done
audit="${ALICE_REVIEW_MODE:-}"
if [ "$audit" = comment-audit ]; then
  schema=$(jq -c '{type, properties: {findings: .properties.findings}, required: ["findings"]}
    | .properties.findings.items |= (.properties.kind = {type: "string", enum: ["commented-out-code", "hidden-lint", "restatement", "excuse", "other"]}
      | .required += ["kind", "evidence"])' <<< "$schema") || exit 2
fi
prompt() {
  cat
  if [ "$audit" = comment-audit ]; then
    printf '\nPut the requested JSON array in the structured output findings field.\n'
  fi
}
out=$(prompt | claude -p --setting-sources "" --strict-mcp-config ${adds[@]+"${adds[@]}"} \
  --allowedTools "Read" "Grep" "Glob" "Bash(git diff:*)" "Bash(git log:*)" "Bash(git show:*)" "Bash(ls:*)" \
  ${ALICE_REVIEW_MODEL:+--model "$ALICE_REVIEW_MODEL"} --output-format json --json-schema "$schema") || { printf '%s' "$out" | tail -c 2000 >&2; exit 1; }
printf '%s' "$out" | jq -e --arg mode "$audit" '
  if (.structured_output | type) == "object" then .structured_output
  else (.result | if type == "string" then (capture("(?s)(?<j>\\{.*\\})").j | fromjson) else . end) end
  | if $mode == "comment-audit" then .findings else . end' ||
  { echo "Could not parse the reviewer response as JSON: $(printf '%s' "$out" | tail -c 1000)" >&2; exit 1; }
}

main "$@"; exit
