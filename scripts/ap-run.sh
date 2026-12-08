#!/bin/bash
# ap-run.sh: 시간 한도·절전 방지·출력 파일·종료 코드 파일을 한 경로로 묶어 명령을 돌린다(B4·B3).
#   ap-run.sh [--root <dir>] [--out <dir>] [--split] <초|설정 키> -- <명령...>
#     <초>        양의 정수(초). 숫자가 아니면 ap-config.sh의 키로 읽는다(예 "시간 한도").
#     --out       출력 디렉터리(기본: 새 임시 디렉터리). 안에 쓰는 파일:
#                   output  명령의 stdout(--split이 없으면 stderr도 함께)
#                   stderr  --split일 때 명령의 stderr
#                   exit    첫 줄 종료 코드, 둘째 줄 설명(예 "시간 한도 2초를 넘겨 멈췄다")
#     --split     stdout과 stderr를 나눠 쓴다(JSON을 stdout에 내는 실행자용).
# 명령은 자기 프로세스 그룹에서 돌고 stdin은 /dev/null이다. 한도를 넘기면 그룹 전체에 TERM, 5초 뒤 KILL을 보내고 exit 142.
# ap-run.sh가 TERM·INT·HUP을 받으면 그룹에 넘기고 128+신호로 끝난다. 명령이 끝난 뒤 그룹에 남은 프로세스(백그라운드로 띄운 부하 등)도 TERM으로 정리한다.
# 도는 동안 caffeinate -ims -w <자기 pid>로 잠들지 않게 한다(만료 없음, 끝나면 풀림).
# 끝나면 설명 한 줄과 출력 경로를 stdout에 내고, 실패면 출력 끝 30줄을 덧붙인다. exit는 명령의 종료 코드(신호로 끝났으면 128+신호).
#   exit 2  쓰는 법·설정 오류(명령을 돌리지 않음)
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "ap-run: $*" >&2; exit 2; }

root=""; out=""; split=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root에 디렉터리가 필요하다"; root="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || die "--out에 디렉터리가 필요하다"; out="$2"; shift 2 ;;
    --split) split=1; shift ;;
    --) die "시간 한도가 없다: ap-run.sh <초|설정 키> -- <명령...>" ;;
    -*) die "알 수 없는 옵션 $1" ;;
    *) break ;;
  esac
done
[ $# -ge 3 ] && [ "$2" = "--" ] || die "사용: ap-run.sh [--root <dir>] [--out <dir>] [--split] <초|설정 키> -- <명령...>"
limit="$1"; shift 2
case "$limit" in
  *[!0-9]*|"")
    secs=$("$here/ap-config.sh" ${root:+--root "$root"} "$limit") || exit 2 ;;
  *) secs="$limit" ;;
esac
case "$secs" in *[!0-9]*|"") die "시간 한도 '$secs' 가 초 단위 정수가 아니다" ;; esac
[ "$secs" -gt 0 ] || die "시간 한도는 0보다 커야 한다"
if [ -z "$out" ]; then
  out=$(mktemp -d "${TMPDIR:-/tmp}/ap-run.XXXXXX") || die "임시 디렉터리를 만들 수 없다"
else
  mkdir -p "$out" || die "$out 을 만들 수 없다"
fi
out=$(cd "$out" && pwd -P)
rm -f "$out/output" "$out/stderr" "$out/exit"

# 절전 방지: 이 프로세스(exec 뒤 perl도 같은 pid)가 끝나면 함께 풀린다
caffeinate -ims -w $$ </dev/null >/dev/null 2>&1 &

# 감독자. 첫 인자 "ap-run.sh"는 ps에서 이 실행을 알아보게 하는 표지다.
exec perl -e '
use strict; use warnings; use POSIX ();
my (undef, $out, $secs, $split, @cmd) = @ARGV;
my $pid = fork; die "ap-run: fork 실패: $!\n" unless defined $pid;
if ($pid == 0) {
  POSIX::setpgid(0, 0);
  open STDIN, "<", "/dev/null";
  open STDOUT, ">", "$out/output" or POSIX::_exit(126);
  if ($split) { open STDERR, ">", "$out/stderr" or POSIX::_exit(126) } else { open STDERR, ">&", \*STDOUT or POSIX::_exit(126) }
  { no warnings "exec"; exec { $cmd[0] } @cmd; }
  print STDERR "ap-run: 실행하지 못했다: $cmd[0]: $!\n";
  POSIX::_exit(127);
}
POSIX::setpgid($pid, $pid);
my $status;
sub reap { my $w = waitpid($pid, POSIX::WNOHANG()); $status = $? if $w == $pid; return $w != 0 }
sub stop_group {
  kill "TERM", -$pid;
  for (1 .. 50) { last if reap(); select(undef, undef, undef, 0.1) }
  return if defined $status;
  kill "KILL", -$pid;
  my $w = waitpid($pid, 0); $status = $? if $w == $pid;
}
my $why = ""; my $sig = "";
$SIG{ALRM} = sub { $why = "timeout"; die "stop\n" };
for my $s (qw(TERM INT HUP)) { $SIG{$s} = sub { $why = "signal"; $sig = $s; die "stop\n" } }
eval { alarm $secs; my $w = waitpid($pid, 0); $status = $? if $w == $pid; alarm 0; 1 } or do { alarm 0; stop_group() };
kill "TERM", -$pid;
my ($code, $desc);
my %signo = (TERM => 15, INT => 2, HUP => 1);
if ($why eq "timeout") { $code = 142; $desc = "시간 한도 ${secs}초를 넘겨 멈췄다" }
elsif ($why eq "signal") { $code = 128 + $signo{$sig}; $desc = "ap-run이 SIG$sig 를 받아 멈췄다" }
elsif (!defined $status) { $code = 1; $desc = "종료 상태를 알 수 없다" }
elsif (($status & 127) != 0) { $code = 128 + ($status & 127); $desc = "신호 " . ($status & 127) . "로 끝났다" }
else { $code = $status >> 8; $desc = $code == 0 ? "통과" : "실패" }
open my $fh, ">", "$out/exit" or die "ap-run: $out/exit 에 쓰지 못했다: $!\n";
print $fh "$code\n$desc\n"; close $fh;
print "ap-run: exit $code ($desc). 출력 $out\n";
if ($code != 0) {
  for my $f ("output", "stderr") {
    next unless -s "$out/$f";
    open my $in, "<", "$out/$f" or next; my @l = <$in>; close $in;
    my $n = @l > 30 ? 30 : scalar @l;
    print "--- $f 끝 $n줄\n", @l[-$n .. -1];
  }
}
exit $code;
' ap-run.sh "$out" "$secs" "$split" "$@"
