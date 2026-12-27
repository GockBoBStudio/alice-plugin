#!/bin/bash
# Run a command with a time limit, a sleep guard and files for output and exit status (B4 and B3).
#   ap-run.sh [--root <dir>] [--out <dir>] [--split] <seconds|config key> -- <command...>
#     Use a positive integer in seconds or an ap-config.sh key such as "time limit".
#     --out       Output directory, defaulting to a new temporary directory.
#                   output  Command stdout, combined with stderr unless --split is set.
#                   stderr  Command stderr when --split is set.
#                   exit    Exit code on the first line and a description on the second.
#     --split     Separate stdout and stderr for executors that emit JSON.
# Run the command in its own process group with stdin from /dev/null. A timeout exits 142.
# TERM, INT and HUP exit with 128 plus the signal number. Ignore further signals during cleanup.
# Send TERM to the group and observed descendants, including descendants that leave the group via setsid.
# Match their original start times and send KILL to remaining processes after five seconds, even if the group leader exited.
# procs.start and procs.end record snapshots. A process orphaned before the first observation can escape tracking.
# caffeinate -ims -w <ap-run PID> prevents sleep during the run and exits with ap-run.
# Print a description and output path, plus up to 30 trailing output lines on failure. Propagate command exit or 128 plus signal.
# Exit 2 for usage or configuration errors before launching the command.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "ap-run: $*" >&2; exit 2; }

root=""; out=""; split=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || die "--out requires a directory"; out="$2"; shift 2 ;;
    --split) split=1; shift ;;
    --) die "Missing time limit. Usage: ap-run.sh <seconds|config key> -- <command...>" ;;
    -*) die "Unknown option $1" ;;
    *) break ;;
  esac
done
[ $# -ge 3 ] && [ "$2" = "--" ] || die "Usage: ap-run.sh [--root <dir>] [--out <dir>] [--split] <seconds|config key> -- <command...>"
limit="$1"; shift 2
case "$limit" in
  *[!0-9]*|"")
    secs=$("$here/ap-config.sh" ${root:+--root "$root"} "$limit") || exit 2 ;;
  *) secs="$limit" ;;
esac
case "$secs" in *[!0-9]*|"") die "Time limit '$secs' must be an integer in seconds" ;; esac
[ "$secs" -gt 0 ] || die "Time limit must be greater than zero"
if [ -z "$out" ]; then
  out=$(mktemp -d "${TMPDIR:-/tmp}/ap-run.XXXXXX") || die "Could not create a temporary directory"
else
  mkdir -p "$out" || die "Could not create $out"
fi
out=$(cd "$out" && pwd -P)
rm -f "$out/output" "$out/stderr" "$out/exit"

# The sleep guard ends with this process. Perl inherits the same PID after exec.
# Use the guard on platforms with caffeinate.
! command -v caffeinate >/dev/null 2>&1 || caffeinate -ims -w $$ </dev/null >/dev/null 2>&1 &

# Supervisor. The first argument, "ap-run.sh", identifies this process in ps.
# Observe group members and descendants by parent PID every two seconds, recording PID and start time.
# Signal the group and observed descendants with matching start times. Write snapshots to procs.start and procs.end.
exec perl -e '
use strict; use warnings; use POSIX ();
my (undef, $out, $secs, $split, @cmd) = @ARGV;
my $pid = fork; die "ap-run: fork failed: $!\n" unless defined $pid;
if ($pid == 0) {
  POSIX::setpgid(0, 0);
  open STDIN, "<", "/dev/null";
  open STDOUT, ">", "$out/output" or POSIX::_exit(126);
  if ($split) { open STDERR, ">", "$out/stderr" or POSIX::_exit(126) } else { open STDERR, ">&", \*STDOUT or POSIX::_exit(126) }
  { no warnings "exec"; exec { $cmd[0] } @cmd; }
  print STDERR "ap-run: Could not execute $cmd[0]: $!\n";
  POSIX::_exit(127);
}
POSIX::setpgid($pid, $pid);
my $status;
my $why = ""; my $sig = "";
for my $s (qw(TERM INT HUP)) { $SIG{$s} = sub { if ($why eq "") { $why = "signal"; $sig = $s } } }
sub reap { return 1 if defined $status; my $w = waitpid($pid, POSIX::WNOHANG()); $status = $? if $w == $pid; return $w != 0 }
sub nap { select(undef, undef, undef, $_[0]) }
# Process table: pid => [ppid, pgid, lstart, command].
sub ps_table {
  my %t;
  if ($^O =~ /^(?:msys|cygwin)$/) {   # Git Bash has no ps -axo. Use the start ticks from its /proc instead of lstart.
    for my $d (glob "/proc/[0-9]*") {
      open my $st, "<", "$d/stat" or next; my $s = <$st> // ""; close $st;
      my ($p, @v) = $s =~ /^(\d+) \(.*\) \S+ (\d+) (\d+) (?:\S+ ){16}(\d+)/ or next;
      my $c = ""; if (open my $cl, "<", "$d/cmdline") { local $/; $c = <$cl> // ""; close $cl }
      $c =~ tr/\0\n/  /; $t{$p} = [@v, $c];
    }
    return %t;
  }
  local $ENV{LC_ALL} = "C";   # Use a stable lstart format.
  open my $ps, "-|", "ps", "-axo", "pid=,ppid=,pgid=,lstart=,command=" or return %t;
  while (my $l = <$ps>) {
    next unless $l =~ /^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\w{3}\s+\w{3}\s+\d+\s+[\d:]+\s+\d{4})\s?(.*)$/;
    $t{$1} = [$2, $3, $4, $5];
  }
  close $ps;
  return %t;
}
my %seen;   # Observed descendants, keyed by PID with lstart values.
my %row;    # Last observed record for each PID.
sub watch {
  my %t = ps_table();
  my %kids; push @{ $kids{ $t{$_}[0] } }, $_ for keys %t;
  my %hit; my @q = ($pid);
  while (@q) { my $p = shift @q; next if $hit{$p}++; push @q, @{ $kids{$p} || [] } }
  $hit{$_} = 1 for grep { $t{$_}[1] == $pid } keys %t;
  my @lines;
  for my $p (sort { $a <=> $b } grep { exists $t{$_} && $_ != $$ } keys %hit) {
    $seen{$p} = $t{$p}[2] unless exists $seen{$p};
    push @lines, join(" ", $p, @{ $t{$p} }) . "\n";
  }
  return @lines;
}
sub dump_procs { my ($f, @l) = @_; open my $fh, ">", "$out/$f" or return; print $fh @l; close $fh }
# Find observed descendants that are still alive and have the same start time.
sub survivors { my %t = ps_table(); return grep { exists $t{$_} && $t{$_}[2] eq $seen{$_} } keys %seen }
my $deadline = time + $secs; my $tick = 0; my $started = 0;
until (reap()) {
  if ($why ne "") { last }
  if (time >= $deadline) { $why = "timeout"; last }
  nap(0.25); $tick++;
  if ($tick % 8 == 0) { my @l = watch(); unless ($started) { dump_procs("procs.start", @l); $started = 1 } }
}
# Ignore further signals during cleanup so the exit file is written.
$SIG{$_} = "IGNORE" for qw(TERM INT HUP);
my @end = watch();
dump_procs("procs.start", @end) unless $started;
dump_procs("procs.end", @end);
sub group_alive { return kill(0, -$pid) > 0 }
my @left = survivors();
if (group_alive() || @left || !defined $status) {
  kill "TERM", -$pid; kill "TERM", @left if @left;
  for (1 .. 50) { reap(); @left = survivors(); last if defined $status && !group_alive() && !@left; nap(0.1) }
  kill "KILL", -$pid if group_alive();
  @left = survivors(); kill "KILL", @left if @left;
  unless (defined $status) { my $w = waitpid($pid, 0); $status = $? if $w == $pid }
}
my ($code, $desc);
my %signo = (TERM => 15, INT => 2, HUP => 1);
if ($why eq "timeout") { $code = 142; $desc = "Stopped after exceeding the ${secs}s time limit" }
elsif ($why eq "signal") { $code = 128 + $signo{$sig}; $desc = "ap-run stopped on SIG$sig" }
elsif (!defined $status) { $code = 1; $desc = "Exit status unavailable" }
elsif (($status & 127) != 0) { $code = 128 + ($status & 127); $desc = "Terminated by signal " . ($status & 127) }
else { $code = $status >> 8; $desc = $code == 0 ? "passed" : "failed" }
open my $fh, ">", "$out/exit" or die "ap-run: Could not write $out/exit: $!\n";
print $fh "$code\n$desc\n"; close $fh;
print "ap-run: exit $code ($desc). Output: $out\n";
if ($code != 0) {
  for my $f ("output", "stderr") {
    next unless -s "$out/$f";
    open my $in, "<", "$out/$f" or next; my @l = <$in>; close $in;
    my $n = @l > 30 ? 30 : scalar @l;
    print "--- Last $n lines of $f\n", @l[-$n .. -1];
  }
}
exit $code;
' ap-run.sh "$out" "$secs" "$split" "$@"
}

main "$@"; exit
