# review-replay suite (sourced by selftest.sh).
t_review-replay() {
  local d="$sandbox/review-replay" script="$here/../../review/github/review-replay.sh"
  local origin="$d/origin" repo="$d/repo" fk="$d/fake-rev.sh" base head clash qa merged n
  rm -rf "$d"; mkdir -p "$d/bin" "$d/meta"
  git init -q -b main "$origin" && mkdir -p "$origin/docs/plans" || { echo "FAIL Could not set up review-replay"; fails=$((fails+1)); return; }
  printf '%s\n' '# P' '' '## autopilot' '- `plan files`: `docs/plans/plan_*.md`' '- `branch`: `ap-{row}`' '- `qa setup`: `true`' > "$origin/CLAUDE.md"
  printf '%s\n' '## Rows' '- [ ] Q1 QA row — accept: true — depends: none — area: q.txt — verify: open the page' > "$origin/docs/plans/plan_q.md"
  echo one > "$origin/a.txt"
  git -C "$origin" add -A && git -C "$origin" commit -qm base || { echo "FAIL Could not commit the base"; fails=$((fails+1)); return; }
  base=$(git -C "$origin" rev-parse HEAD)
  git clone -q "$origin" "$repo" || { echo "FAIL Could not clone"; fails=$((fails+1)); return; }
  # mkpr <number> <file> <content>: a PR head that only the origin's pull ref holds.
  mkpr() {
    git -C "$origin" checkout -q --detach "$base" && echo "$3" > "$origin/$2" && git -C "$origin" add -A &&
      git -C "$origin" commit -qm "PR $1" && git -C "$origin" update-ref "refs/pull/$1/head" HEAD && git -C "$origin" rev-parse HEAD
  }
  # meta <number> <head> <base> <branch> [merge commit]
  meta() {
    jq -n --arg h "$2" --arg b "$3" --arg br "$4" --arg m "${5:-}" \
      '{headRefOid: $h, baseRefOid: $b, baseRefName: "main", headRefName: $br, title: "Change", body: "Report",
        mergeCommit: (if $m == "" then null else {oid: $m} end)}' > "$d/meta/$1.json"
  }
  head=$(mkpr 7 a.txt merged-change) && git -C "$origin" checkout -q main && git -C "$origin" merge -q --no-ff --no-edit "$head" &&
    merged=$(git -C "$origin" rev-parse HEAD) || { echo "FAIL Could not merge PR 7"; fails=$((fails+1)); return; }
  # The recorded base already contains the head, so only the merge commit's first parent gives a diff.
  meta 7 "$head" "$merged" feature "$merged"
  head=$(mkpr 8 b.txt open-change) || { echo "FAIL Could not create PR 8"; fails=$((fails+1)); return; }; meta 8 "$head" "$base" feature
  clash=$(mkpr 9 a.txt clashing-change) || { echo "FAIL Could not create PR 9"; fails=$((fails+1)); return; }; meta 9 "$clash" "$merged" feature
  qa=$(mkpr 10 q.txt qa-change) || { echo "FAIL Could not create PR 10"; fails=$((fails+1)); return; }; meta 10 "$qa" "$base" ap-Q1
  meta 11 "$head" "$merged" feature; jq --arg h "$base" '.headRefOid = $h' "$d/meta/11.json" > "$d/meta/t" && mv "$d/meta/t" "$d/meta/11.json"
  git -C "$origin" checkout -q --detach "$base" && printf '%s\n' '## autopilot' '- `계획 파일`: `docs/plans/plan_*.md`' > "$origin/CLAUDE.md" &&
    git -C "$origin" commit -qam "old settings" && git -C "$origin" update-ref refs/heads/old HEAD && git -C "$repo" fetch -q origin old ||
    { echo "FAIL Could not create the old base"; fails=$((fails+1)); return; }
  meta 12 "$(jq -r .headRefOid "$d/meta/8.json")" "$(git -C "$origin" rev-parse old)" feature
  git -C "$origin" checkout -q main
  # A failing checkout hook must not run for the temporary worktrees.
  printf '#!/bin/sh\nexit 1\n' > "$repo/.git/hooks/post-checkout" && chmod +x "$repo/.git/hooks/post-checkout"

  # This gh holds a trusted verdict history. Only the metadata read may reach it.
  cat > "$d/bin/gh" <<'GH'
#!/bin/bash
echo "$*" >> "$RR/gh-calls"
[ "$1 $2 $4" = "pr view --json" ] || exit 9
case "$5" in
  comments) echo '{"comments":[{"author":{"login":"github-actions"},"body":"<!-- alice-verdict value=PASS head=abc base=abc merge=none -->"}]}' ;;
  *) cat "$RR/meta/$3.json" ;;
esac
GH
  chmod +x "$d/bin/gh"
  # The reviewer runs the diff command from its prompt, so a wrong base shows up in the findings.
  cat > "$fk" <<'REVIEWER'
#!/bin/bash
cat > "$RR/prompt"
range=$(sed -n 's/^- diff: git diff \([0-9a-f.]*\) .*/\1/p' "$RR/prompt")
added=$(git diff "$range" | sed -n 's/^+\([^+].*\)/\1/p' | head -1)
if [ "${ALICE_REVIEW_MODE:-}" = comment-audit ]; then
  [ "${RR_MODE:-}" != audit-fail ] || { echo not-json; exit 0; }
  jq -nc --arg a "$added" '[{claim: ("Remove comment near " + $a), where: "a:1", kind: "restatement"}]'
else
  [ "${RR_MODE:-}" != error ] || { echo boom >&2; exit 1; }
  [ "${RR_MODE:-}" != missing-verify ] || { echo '{"value":"PASS","note":"","findings":[{"axis":"spec","block":true,"claim":"screen","kind":"missing-verify"}]}'; exit 0; }
  jq -nc --arg a "$added" '{value: "FAIL", note: "", findings: [{id: "S1", axis: "spec", block: true, claim: $a, where: "a:1", evidence: "diff"}, {axis: "odd", claim: "note"}]}'
fi
REVIEWER
  chmod +x "$fk"

  rr() { env PATH="$d/bin:$PATH" RR="$d" RR_MODE="${RR_MODE:-}" "$script" --dir "$repo" --reviewer-cmd "$fk" "$@"; }
  lines() { jq -c "$1" "$2"; }
  n=$(git -C "$repo" worktree list | wc -l)

  expect "A merged PR with a past verdict is replayed with a privacy warning" 0 "can contain private code" rr --out "$d/seven.jsonl" 7
  expect "Review and audit findings are written with an empty label" 0 \
    '[7,"spec",true,null,"merged-change","a:1","diff",""]
[7,"spec",false,null,"note",null,null,""]
[7,"comment-audit",false,"restatement","Remove comment near merged-change","a:1",null,""]' \
    lines '[.pr, .axis, .block, .kind, .claim, .where, .evidence, .label]' "$d/seven.jsonl"
  expect "The output is private to the user" 0 "-rw-------" ls -l "$d/seven.jsonl"
  expect "Only PR metadata is read from GitHub" 0 "pr view 7 --json headRefOid" cat "$d/gh-calls"
  expect "No other gh call reaches GitHub" 1 "" grep -v '^pr view [0-9]* --json headRefOid,' "$d/gh-calls"
  cp "$d/seven.jsonl" "$d/kept"
  expect "An existing output file is refused" 2 "never overwritten" rr --out "$d/seven.jsonl" 8
  expect "The refused file is unchanged" 0 "" cmp "$d/seven.jsonl" "$d/kept"

  expect "A conflicting PR is reported and the next one still runs" 1 "PR 9: Head does not merge cleanly" rr --out "$d/two.jsonl" 9 8
  expect "The open PR after the conflict has findings" 0 '"open-change"' lines 'select(.pr == 8 and .block) | .claim' "$d/two.jsonl"
  expect "A row that needs QA is reported as not replayed" 1 "PR 10: Not replayed" rr --out "$d/qa.jsonl" 10
  expect "A base that contains the head is reported" 1 "no diff to review" rr --out "$d/empty.jsonl" 11
  expect "A base with unreadable settings is reported" 1 "PR 12: Not replayed" rr --out "$d/old.jsonl" 12
  RR_MODE=error expect "A failed reviewer is not reported as no findings" 1 "The reviewer returned ERROR" rr --out "$d/error.jsonl" 8
  RR_MODE=audit-fail expect "A failed audit is reported" 1 "Comment audit did not run" rr --out "$d/audit.jsonl" 8
  expect "Review findings survive a failed audit" 0 '2' jq -s length "$d/audit.jsonl"
  RR_MODE=missing-verify expect "A missing-verify finding is replayed" 0 "findings" rr --out "$d/verify.jsonl" 8
  expect "It keeps its kind and never blocks" 0 '["spec",false,"missing-verify"]' lines 'select(.axis == "spec") | [.axis, .block, .kind]' "$d/verify.jsonl"
  expect "No preview worktree is left behind" 0 "" test "$(git -C "$repo" worktree list | wc -l)" -eq "$n"

  jq -nc '(["spec",true,"wrong"], ["spec",true,"right"], ["spec",true,"right"], ["spec",true,"right"], ["spec",true,""],
    ["comment-audit",false,""]) | {axis: .[0], block: .[1], label: .[2]}' > "$d/labeled.jsonl"
  printf '%s\n' '{"axis":"comment-audit","kind":"excuse","block":false,"label":"wrong"}' \
    '{"axis":"comment-audit","kind":"other","block":false,"label":"right"}' >> "$d/labeled.jsonl"
  expect "The summary rates each finding kind over labeled lines" 0 \
    "comment-audit excuse nonblocking: false positive rate 100% (1 wrong of 1 labeled, 0 unlabeled)
comment-audit other nonblocking: false positive rate 0% (0 wrong of 1 labeled, 1 unlabeled)
spec blocking: false positive rate 25% (1 wrong of 4 labeled, 1 unlabeled)" "$script" --summary "$d/labeled.jsonl"
  echo '{"axis":"spec","kind":"missing-verify","block":false,"label":"wrong"}' > "$d/verify-labeled.jsonl"
  expect "The summary rates missing-verify apart" 0 "spec missing-verify nonblocking: false positive rate 100%" "$script" --summary "$d/verify-labeled.jsonl"
  echo '{"axis":"spec","block":true,"label":"wrnog"}' >> "$d/labeled.jsonl"
  expect "An unknown label is rejected" 2 "Could not read the labeled file" "$script" --summary "$d/labeled.jsonl"
  expect "An output path is required" 2 "--out" rr 7
  expect "A non-numeric PR is rejected" 2 "positive integers" rr --out "$d/bad.jsonl" seven

  local why
  if why=$(wrapped_form "$script"); then echo "ok   review-replay.sh follows the main entry point convention"; else echo "FAIL review-replay.sh: $why"; fails=$((fails+1)); fi
}
