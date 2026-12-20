# Plan: example service

An example plan file in the alice row format. Copy it to `docs/autopilot/plan_<name>.md` and edit the rows.
Each row is one unchecked checklist line: ID, goal, then `— accept:`, `— depends:` and `— area:` fields (`— grade:` and `— kind:` are optional). A finished row is removed by its merge commit.

## Rows
- [ ] ex1 Add a health endpoint: GET /health returns 200 and {"status":"ok"}. — accept: npm test -- health — depends: none — area: src/server.js, test/health.test.js — grade: low — kind: feature
- [ ] ex2 Log each request: write method, path and status to the log at info level. — accept: npm test -- request-log — depends: ex1 — area: src/logger.js, test/request-log.test.js — grade: mid
- [ ] ex3 Document the endpoints in the README. — accept: grep -q "GET /health" README.md — depends: ex1, ex2 — area: README.md — grade: low
