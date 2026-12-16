# 스킬 문서 간결화

목표: 스킬 문서를 핵심 규칙만 남기고 줄인다. 이유 서술·중복·사례 나열·환경 고유 이름을 빼고, 어느 프로젝트에도 맞는 말(설정 키 이름)로 쓴다. 규칙 자체는 지우지 않는다.

지키는 것
- selftest가 grep하는 문구(t_skill-text, init selftest M6)는 글자 그대로 둔다
- 절 번호(§)·앵커(verdict.md#환경-error와-전제-없음)는 그대로 둔다
- 다른 에이전트가 그대로 받는 프롬프트(work/executor.md, work/principles/, review/reviewer.md, review/verdict.md)는 건드리지 않는다

- [x] 1 여섯 스킬의 frontmatter description을 첫 문장에 "무엇·언제"가 오게 줄인다
- [x] 2 autopilot: SKILL.md·SETUP.md·executors.md
- [x] 3 review: SKILL.md·github/README.md(PR 모드 설명은 README가 정본, autopilot은 링크)
- [x] 4 init SKILL.md
- [x] 5 consult·retro·work SKILL.md
- [x] 6 selftest 두 개 통과, 파일별 전후 크기 표
- [ ] 7 커밋·PR(사용자 확인 뒤)
