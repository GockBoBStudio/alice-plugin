#!/bin/bash
# aplock.sh: 스크립트가 source하는 잠금 도우미(flock 하나). dispatch.sh의 고르기 잠금(<상태 디렉터리 옆>/dispatch.lock)과
#   row-check.sh·merge-row.sh의 검사·병합 잠금(<상태 디렉터리 옆>/check.lock)이 이것을 쓴다.
#   잠금은 잠금 파일에 건 flock(2)이고 그것을 쥐는 것은 작은 perl 쥐개 프로세스 하나다: 쥐개가 죽으면(잡은 스크립트가 끝나거나
#   죽으면 1초 안에 쥐개도 끝난다) 커널이 잠금을 푼다. 쥐개는 자기 프로세스 그룹으로 나가고 INT·HUP을 무시한다: 잡은 스크립트의
#   그룹에 간 신호(Ctrl-C, 도구의 그룹 종료)가 스크립트의 정리(trap)보다 먼저 잠금을 풀지 않는다. 풀기는 lock_release의 pid 지정
#   TERM과 주인 죽음뿐이다. 기다리는 동안에도 주인이 죽으면 잡지 않고 끝난다. 죽은 주인을 판정해 깨는 단계가 없어 깨는 경합과 pid 재사용 문제가 없고,
#   잡은 스크립트의 자식은 잠금 fd를 물려받지 않는다(쥐개만 쥔다).
#   lock_take <잠금 파일> <기다릴 초(0이면 끝없이)> <주인 설명>
#       잡으면 0. 다른 쪽이 쥐고 있으면 그 주인 설명(잠금 파일 내용)을 stderr에 한 번 알리고 기다린다. 기다릴 초를 넘기면 1.
#       잠금 파일을 열 수 없으면(옛 판의 디렉터리 잠금이 남은 경우 포함) 사유를 stderr에 내고 2.
#   lock_release      이 프로세스가 잡은 잠금을 푼다(잡지 않았으면 아무것도 안 한다). 부르는 쪽은 trap lock_release EXIT를 건다.
#   lock_owner <잠금 파일>   마지막 주인 설명을 낸다(없으면 빈 출력)
lock_held=""; lock_pid=""

lock_owner() { [ -s "$1" ] && head -n 1 "$1"; }

lock_take() {
  local file="$1" wait="$2" note="$3" ready rc
  mkdir -p "$(dirname "$file")" || return 1
  ready=$(mktemp "${TMPDIR:-/tmp}/aplock.XXXXXX") || return 1
  rm -f "$ready"
  perl -MFcntl=:flock -e '
    my ($f, $wait, $parent, $note, $ready) = @ARGV;
    setpgrp(0, 0);
    $SIG{INT} = $SIG{HUP} = "IGNORE";
    $SIG{TERM} = sub { exit 0 };
    if (-d $f) { print STDERR "잠금 $f 이 디렉터리다(옛 판의 디렉터리 잠금): 그 잠금을 쓰던 autopilot 스크립트가 돌지 않으면 rmdir $f 뒤 다시 부른다\n"; exit 2 }
    open(my $h, "+>>", $f) or do { print STDERR "잠금 $f 을 열 수 없다: $!\n"; exit 2 };
    unless (flock($h, LOCK_EX | LOCK_NB)) {
      my $who = "";
      if (open(my $r, "<", $f)) { $who = <$r> // ""; chomp $who; close $r }
      print STDERR "잠금 $f: 다른 " . ($who eq "" ? "프로세스" : $who) . "이 도는 중이다. 끝나면 이어 간다\n";
      my $until = $wait > 0 ? time + $wait : 0;
      until (flock($h, LOCK_EX | LOCK_NB)) {
        exit 1 unless kill(0, $parent);
        exit 1 if $until && time >= $until;
        select(undef, undef, undef, 0.2);
      }
    }
    truncate($h, 0); my $old = select($h); $| = 1; select($old);
    print $h "$note(pid $parent)\n";
    open(my $r, ">", $ready) or exit 2; close $r;
    while (kill(0, $parent)) { sleep 1 }
    exit 0;
  ' "$file" "$wait" "$$" "$note" "$ready" &
  lock_pid=$!
  while [ ! -e "$ready" ] && kill -0 "$lock_pid" 2>/dev/null; do sleep 0.05; done
  if [ -e "$ready" ]; then
    rm -f "$ready"
    lock_held="$file"
    return 0
  fi
  wait "$lock_pid" 2>/dev/null; rc=$?
  lock_pid=""
  [ "$rc" -eq 2 ] && return 2
  return 1
}

lock_release() {
  [ -n "$lock_pid" ] || return 0
  kill -TERM "$lock_pid" 2>/dev/null
  wait "$lock_pid" 2>/dev/null
  lock_pid=""; lock_held=""
}
