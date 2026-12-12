#!/bin/bash
# claude-reviewer.sh: gh-review.sh의 기본 검수자. 표준 입력의 지시를 claude -p에 주고 {value, note, reversible, reversible_why, findings} JSON을 표준 출력에 낸다.
#   사용자 설정·플러그인·MCP를 싣지 않고(--setting-sources project, --strict-mcp-config) 읽기 도구만 허용한다.
#   ALICE_REVIEW_MODEL로 모델을 고른다(없으면 claude 기본).
main() {
set -u
command -v claude >/dev/null || { echo "claude CLI가 없다" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq가 필요하다" >&2; exit 2; }
schema='{"type":"object","properties":{"value":{"type":"string","enum":["PASS","FAIL","ESCALATE","ERROR"]},"note":{"type":"string"},"reversible":{"type":"boolean"},"reversible_why":{"type":"string"},"findings":{"type":"array","items":{"type":"object","properties":{"id":{"type":"string"},"axis":{"type":"string"},"block":{"type":"boolean"},"claim":{"type":"string"},"where":{"type":"string"},"evidence":{"type":"string"}},"required":["id","axis","block","claim"]}}},"required":["value","note","reversible","reversible_why","findings"]}'
out=$(claude -p --setting-sources project --strict-mcp-config \
  --allowedTools "Read" "Grep" "Glob" "Bash(git diff:*)" "Bash(git log:*)" "Bash(git show:*)" "Bash(ls:*)" \
  ${ALICE_REVIEW_MODEL:+--model "$ALICE_REVIEW_MODEL"} --output-format json --json-schema "$schema") || { printf '%s' "$out" | tail -c 2000 >&2; exit 1; }
printf '%s' "$out" | jq -e 'if (.structured_output | type) == "object" then .structured_output
  else (.result | if type == "string" then (capture("(?s)(?<j>\\{.*\\})").j | fromjson) else . end) end' ||
  { echo "검수자 답을 JSON으로 읽지 못했다: $(printf '%s' "$out" | tail -c 1000)" >&2; exit 1; }
}

main "$@"; exit
