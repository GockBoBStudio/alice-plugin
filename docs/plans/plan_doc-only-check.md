# 계획: 문서만 바뀐 변경은 무거운 검사를 돌리지 않는다 (doc-only-check)

목표: 문서(리서치·설계서·README·계획)만 바뀐 행·PR에 설정 "검사"(예 make verify) 대신 가벼운 검사를 돌린다. 설정이 없으면 지금과 같다(opt-in).

설계(자문 3표 합의: codex·grok·claude, agy는 권한 거부로 실패)
- 분류 정본 `scripts/change-kind.sh`: 경로마다 코드·시험·문서·계획. merge-row.sh의 kind_of를 옮기고 `계획 파일` glob은 계획, 새 선택 키 `코드 경로`(glob)는 코드(.md가 코드인 저장소: SKILL.md·프롬프트). 애매하면 코드.
- `리뷰 강도`는 그대로(계획은 문서 강도). 문서=0을 검사 생략 근거로 쓰지 않는다.
- 사다리: 바뀐 종류에 코드·시험이 있거나 바뀐 파일이 없거나 분류 실패 → `검사`(통합 필요·--full은 지금처럼). 문서·계획뿐이고 선택 키 `문서 검사`가 있으면: 계획이 바뀌었으면 플러그인 내장 `plan-lint.sh`, 그 뒤 `문서 검사` 명령(값 `생략`이면 명령 없음).
- 계획 형식 lint는 플러그인이 낸다(계획 형식의 정의자가 플러그인). DB 계획 모드는 나중(서버가 쓰기 때 검증, 경계만).
- CI: paths-ignore 대신 job 안에서 단축하라고 SETUP.md에 안내.
- 결정(advisor 검토)
  - 판정 초안의 검사는 늘 객체: `{kind: 검사|전체 검사|문서|생략, cmd, exit, out}`. 생략은 exit 0, cmd null. gates_ok·요약 줄이 이것을 읽는다. row-check 생략 경로는 ap-run을 거치지 않고 check_fails=0.
  - 분류할 파일 목록은 호출 쪽이 정한다(row-check: 행 base 대비 + untracked, review-gates: 병합 기준..끝, merge-row: 대상...끝). 설정은 늘 대상 쪽에서 읽는다.
  - `도장 확인`이 있으면 사다리를 끄고 늘 `검사`(가벼운 경로는 도장을 남기지 않는다).
  - 문서 경로는 `환경 준비`·`환경 진단`도 건너뛴다.
  - plan-lint는 기존 파서가 실제로 요구하는 것만 거부한다(ID 읽힘·중복, 의존 칸·ID 형식, 인수 칸). 등급·영역은 필수가 아니다.
  - T1·CLAUDE.md·.claude/ 판정은 지금 셸 case 의미 그대로, 계획 파일·코드 경로만 gfilter(** 지원).

- [x] 1 `change-kind.sh`(경로 → 종류, 설정 `계획 파일`·`코드 경로`·`T1 경로`) + ap-config 키 `코드 경로`·`문서 검사`, merge-row.sh 리뷰 강도가 이것을 쓴다
- [x] 2 `plan-lint.sh`: 계획 파일 행 줄 형식(ID·보류 접두·인수·의존 칸, ID 중복·의존 ID 형식, 등급 값)
- [x] 3 검사 고르기 공용 함수(gate-lib) → row-check.sh·review-gates.sh·merge-row.sh ② 반영 검사가 사다리를 쓴다. 판정 초안에 고른 검사 종류를 남긴다
- [x] 4 selftest: 분류·lint·사다리(키 없음=지금 동작, 문서만, 계획만, 섞임, 코드 경로 재정의, 빈 변경)
- [x] 5 문서: SETUP.md·autopilot SKILL(설정 키, CI는 job 안에서 단축). 키 목록 정본은 ap-config.sh --table이라 README는 그대로
- [x] 6 이 저장소 selftest.yml: docs/만 바뀐 PR은 job 안에서 일찍 끝낸다
- [x] 7 selftest 전체 통과(autopilot·init)
- [x] 8 plan-row.sh dropdep·record: 점이 든 행 ID(1.8-3) 인식. plan-lint: 등급 칸 값은 상·중
- [x] 9 등급 하: dispatch·models.sh(모델 표 선택 5번째 칸 하, 없으면 중 모델)·plan-lint·init 행 형식
- [x] 10 selftest 속도: 묶음마다 따로 띄워 병렬(-j N·SELFTEST_JOBS, 기본 6), dispatch 묶음을 둘로(dispatch-start), 가짜 실행자 시간 한도 4→10초(부하에서 넘김). 약 22분 → 4~6분
- [ ] 11 커밋·push·PR
