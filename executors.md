# 실행자·모델 배분 (늘 이대로)

실행자 우선순위는 **agy → grok → Codex → Claude**이고 잔량 게이트(아래)로 고른다. 켜고 끄는 설정은 없다. Codex·agy·grok은 CLAUDE.md·메모리·대화를 모르므로 SKILL.md §5의 **주의사항 묶음**(보호 원칙·검사 명령·사용자 주의사항)을 브리프에 원문으로 직접 넣는다. 파일 경로만 알려 주는 것으로 대신하지 않는다.
등급은 행마다 계획 파일에 적는다. **상**: 엔진·인터페이스·되돌리기 어려운 변경·까다로운 디버깅. **중**: 그 외(콘텐츠·데이터·클라이언트·문서·기계적 수정). 등급은 실행자 안에서 고르는 모델만 정한다.

| 실행자 | 상 | 중 |
|---|---|---|
| Claude (Agent) | `opus` | `sonnet` |
| Codex (`codex exec`) | `gpt-6.2-sol`, effort `high` | `gpt-6.2-sol`, effort `medium` |
| agy (`agy -p`) | `Gemini 4 Neon (Medium)` | `Gemini 4 Carbon (Medium)` |
| grok (`cursor-agent -p`) | `grok-4.7-xhigh` | `grok-4.7-high` |

(tri-advisor는 자기 SKILL.md의 모델을 따로 쓴다. 모델 오류가 나면 `agy models`, `~/.codex/models_cache.json`으로 이름을 확인해 **사용자에게 알리고** 이 표는 사용자 승인 뒤에 고친다. 자율 실행 중 스스로 고치지 않는다.)

## 우선순위·잔량 게이트
- 행을 맡기기 직전 `python3 -I ~/.claude/scripts/agent-quota.py`를 돌린다(판정 기준은 스크립트 규칙. Claude는 Max 요금제라 5시간·주간 모두 "리셋까지 지난 시간 비율만큼만 사용"). 우선순위 순서대로 `eligible`인 첫 실행자에게 맡긴다: agy → grok → Codex → Claude. grok(Cursor)은 5시간 창이 없고 결제 주기 한 달 기준이라 "주기 경과 비율(일 단위 올림)만큼만 사용"으로 판정한다(Cursor 내부 `usage-summary` API, 키체인 토큰 사용). 조회 실패는 `false`다.
- **넷 다 `false`면 멈추고 기다린다.** 진행 중인 행은 없게 정리하고(필요하면 WIP 커밋) 계획 파일에 대기 사유와 `claude.recheck_at`(다음 5시간 창 리셋 시각)을 적은 뒤, 그 시각에 깨어나 잔량을 다시 보고 이어 간다. 다시 미달이면 새 `recheck_at`로 또 기다린다.
  - 깨우는 수단은 세션이 제공하는 예약 깨우기를 쓰고, 없으면 그 시각까지 기다리는 백그라운드 대기 명령(예 `perl -e 'sleep shift' <초>`)의 종료 알림으로 깨어난다. 한 번에 걸 수 있는 길이에 상한이 있으면 나눠 건다.
  - 절전 방지가 깨울 시각 너머까지 유지되는지 확인하고, 모자라면 다시 건다.
- Claude 잔량은 상태줄 래퍼(`~/.claude/scripts/statusline-tee.sh`)가 남긴 캐시(`~/.claude/cache/statusline-input.json`)에서 읽는다. 캐시가 없으면 `claude.eligible`은 `false`이므로, §0에서 잔량을 보여 줄 때 `claude` 항목이 정상인지 확인한다.
- 실행자가 쓸 수 있는 결과를 내지 못하면(예: 오류·한도·거부된 동작·빈 응답·시간 초과) 이전 프로세스 종료를 확인하고 그 행의 작업 트리를 기준 커밋으로 초기화한 뒤 우선순위의 다음 실행자에게 각 한 번씩 다시 맡기고, 모두 실패하면 `보류-막힘`. 다음 실행자가 다른 행에 점유돼 있으면 가로채지 않고 비기를 기다린다.

## 병렬 배분 (SKILL.md §3a)
- **원칙: 각 실행자(agy·grok·Codex·Claude)는 한 번에 한 작업만 맡는다.** 동시에 도는 행은 서로 다른 실행자에게 나눠 한 실행자에 사용량이 몰리지 않게 한다(한쪽이 agy면 다른 쪽은 grok 또는 Codex).
- 점유에는 구현뿐 아니라 그 실행자를 부르는 리뷰·재개·수정도 들어간다.
- **병렬 폭 = 지금 eligible하면서 비어 있는 실행자 수.** 행을 맡길 때마다 잔량을 다시 보고, 비어 있는 실행자 중 우선순위가 높은 쪽에 준다. eligible한 실행자가 하나뿐이면 순차로 돌아간다.

## 실행 방법
- **Claude**: Agent 도구. 병렬 중이면 `isolation: "worktree"`.
- **Codex / agy / grok**: 메인이 셸 명령을 백그라운드로 직접 띄운다. 출력은 파일로 받고 완료 알림을 기다린다(폴링 금지). **시간 한도**는 `perl -e 'alarm shift; exec @ARGV' <초> <명령…>`으로 감싼다(macOS에는 `timeout`이 없다). `$WT`는 순차 실행이면 저장소 작업 디렉터리 그대로, 병렬이면 행마다 `git worktree add`로 만든 디렉터리(행이 끝나 병합된 뒤 `git worktree remove`).
  ```bash
  # Codex — 상: gpt-6.2-sol/high, 중: gpt-6.2-sol/medium. -o는 정규화된 절대경로
  perl -e 'alarm shift; exec @ARGV' 3600 codex exec -C "$WT" -m gpt-6.2-sol -c model_reasoning_effort=high -s workspace-write \
    -o "$OUT/codex.txt" '<브리프>' < /dev/null > "$OUT/codex.log" 2>&1
  # agy — --mode 지정 안 함. 허용 규칙은 이번 호출에만 적용. git commit/push/rm은 넣지 않는다
  cd "$WT" && perl -e 'alarm shift; exec @ARGV' 3600 agy --model "Gemini 4 Neon (Medium)" \
    --settings '{"permissions":{"allow":["command(<검사 명령> *)","command(git status*)","command(git diff*)"]}}' \
    --print-timeout 30m --output-format json -p '<브리프>' < /dev/null > "$OUT/agy.json" 2> "$OUT/agy.err"
  # grok(Cursor) — 쓰기 권한은 -f(--yolo)라 격리된 $WT에서만 쓴다. 커밋·푸시 금지는 브리프로 건다. 상: grok-4.7-xhigh, 중: grok-4.7-high
  perl -e 'alarm shift; exec @ARGV' 3600 cursor-agent -p --trust -f --workspace "$WT" --model grok-4.7-xhigh \
    --output-format json '<브리프>' < /dev/null > "$OUT/grok.json" 2> "$OUT/grok.err"
  ```
  결과 읽기: agy는 `jq '{status,response,denied_actions,conversation_id}'`, grok은 `jq '{is_error,result,session_id}'`로만 읽는다.
- **재개**: Claude는 SendMessage, Codex는 `codex exec resume <세션ID>`, agy는 `--conversation <id>`(JSON의 `conversation_id`), grok은 `cursor-agent --resume <session_id>`(JSON의 `session_id`). 세션 ID는 행의 `진행:` 줄에 적는다.
