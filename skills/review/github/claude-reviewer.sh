#!/bin/bash
# claude-reviewer.sh: gh-review.sh의 기본 검수자. 표준 입력의 지시를 claude -p에 주고 {value, note, reversible, reversible_why, findings} JSON을 표준 출력에 낸다.
#   어떤 설정도 싣지 않고(--setting-sources "", --strict-mcp-config) 읽기 도구만 허용한다. 검수자는 PR 체크아웃에서 돈다:
#   project 설정을 실으면 PR이 커밋한(또는 게이트가 써 둔) .claude/settings.json의 hook이 토큰을 가진 채 돌고 CLAUDE.md가 지시로 실린다(실측).
#   프로젝트 규칙은 gh-review.sh가 대상 쪽에서 읽어 프롬프트에 싣는다.
#   claude-reviewer.sh --ping   로그인 확인: 같은 플래그로 "ok"를 받는지(workflow의 준비 확인 단계)
#   ALICE_REVIEW_MODEL로 모델을 고른다(없으면 claude 기본). ALICE_REVIEW_ADD_DIRS(콜론으로 나열)는 Read가 닿을 디렉터리(AI 실사용 QA 스크린샷이 든 게이트 결과).
main() {
set -u
command -v claude >/dev/null || { echo "claude CLI가 없다" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq가 필요하다" >&2; exit 2; }
schema='{"type":"object","properties":{"value":{"type":"string","enum":["PASS","FAIL","ESCALATE","ERROR"]},"note":{"type":"string"},"reversible":{"type":"boolean"},"reversible_why":{"type":"string"},"findings":{"type":"array","items":{"type":"object","properties":{"id":{"type":"string"},"axis":{"type":"string"},"block":{"type":"boolean"},"claim":{"type":"string"},"where":{"type":"string"},"evidence":{"type":"string"}},"required":["id","axis","block","claim"]}}},"required":["value","note","reversible","reversible_why","findings"]}'
if [ "${1:-}" = --ping ]; then
  out=$(claude -p --setting-sources "" --strict-mcp-config "ok라고만 답한다" </dev/null 2>&1) || true
  [ "$(printf '%s' "$out" | tail -1 | tr -cd '[:alpha:]' | tr '[:upper:]' '[:lower:]')" = ok ] && exit 0
  echo "claude -p가 답하지 않는다(로그인 확인: secrets.CLAUDE_CODE_OAUTH_TOKEN). 출력:"; printf '%s\n' "$out" | head -20; exit 1
fi
adds=(); IFS=: read -r -a dirs <<< "${ALICE_REVIEW_ADD_DIRS:-}"; for a in ${dirs[@]+"${dirs[@]}"}; do [ -d "$a" ] && adds+=(--add-dir "$a"); done
out=$(claude -p --setting-sources "" --strict-mcp-config ${adds[@]+"${adds[@]}"} \
  --allowedTools "Read" "Grep" "Glob" "Bash(git diff:*)" "Bash(git log:*)" "Bash(git show:*)" "Bash(ls:*)" \
  ${ALICE_REVIEW_MODEL:+--model "$ALICE_REVIEW_MODEL"} --output-format json --json-schema "$schema") || { printf '%s' "$out" | tail -c 2000 >&2; exit 1; }
printf '%s' "$out" | jq -e 'if (.structured_output | type) == "object" then .structured_output
  else (.result | if type == "string" then (capture("(?s)(?<j>\\{.*\\})").j | fromjson) else . end) end' ||
  { echo "검수자 답을 JSON으로 읽지 못했다: $(printf '%s' "$out" | tail -c 1000)" >&2; exit 1; }
}

main "$@"; exit
