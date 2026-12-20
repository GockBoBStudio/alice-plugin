#!/bin/bash
# Shared flock helper used by dispatch.sh for selection (<state parent>/dispatch.lock),
# and by row-check.sh and merge-row.sh for checks and merges (<state parent>/check.lock).
# A small Perl process holds flock(2) on the lock file. The kernel releases the lock when that process exits.
# The holder exits within one second if the owner exits or dies. It has its own process group and ignores INT and HUP,
# so a signal to the owning script's group cannot release the lock before cleanup. Release happens on a targeted TERM
# from lock_release or on owner death. If the owner dies while waiting, the holder exits without acquiring the lock.
# No stale lock breaking is needed. The lock descriptor stays with the holder and is never inherited by the script's children.
#   lock_take <file> <wait seconds (0 waits indefinitely)> <owner description>
#       Return 0 after acquiring. On contention, print the recorded owner to stderr once and wait. Return 1 on timeout.
#       Return 2 with a reason if the lock file cannot be opened, including when an old directory lock remains.
#   lock_release releases this process's lock, if held. Callers set trap lock_release EXIT.
#   lock_owner <file> prints the last owner's description or nothing.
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
    if (-d $f) { print STDERR "Lock $f is a legacy directory lock. Once the autopilot script that used it has stopped, remove it with rmdir $f and retry.\n"; exit 2 }
    open(my $h, "+>>", $f) or do { print STDERR "Could not open lock $f: $!\n"; exit 2 };
    unless (flock($h, LOCK_EX | LOCK_NB)) {
      my $who = "";
      if (open(my $r, "<", $f)) { $who = <$r> // ""; chomp $who; close $r }
      print STDERR "Lock $f is held by " . ($who eq "" ? "another process" : $who) . ". Waiting for it to finish.\n";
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
