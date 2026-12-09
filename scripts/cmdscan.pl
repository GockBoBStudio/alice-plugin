#!/usr/bin/perl
# cmdscan.pl: 셸 명령 글을 한 번 토큰화해 단순 명령마다 "사실" 한 줄을 낸다(claude-hook.sh가 판정에 쓴다).
#   perl cmdscan.pl <cwd>   (stdin: 명령 글)
#   출력 줄: 종류 \x1e 디렉터리 \x1e 전체 낱말 \x1e 핵심 낱말 \x1e 덧붙임   (낱말 목록은 \x1f로 잇는다)
#     종류   git(덧붙임 = 하위 명령\x1fhooksPath 바꿈\x1f--no-verify\x1fbranch -D, 0|1) · make(디렉터리 = 저장소를 볼 곳, 덧붙임 = 타깃들)
#            · script(덧붙임 = 스크립트의 실제 절대 경로) · cmd(그 밖)
#     디렉터리  그 명령이 도는 곳(앞 토막의 cd를 따라간 실제 경로)
#     전체 낱말 앞 예약어와 재지정을 뺀 낱말(환경 대입·감싸는 명령 포함). 인수 허용 대조에 쓴다
#     핵심 낱말 환경 대입·감싸는 명령을 벗긴 뒤의 낱말
# 구조: 글자 위치가 늘기만 하는 토큰화 한 번(따옴표·이스케이프·주석·재지정·here-doc), 낱말 목록 위의 표 판정(예약어·감싸는 명령과
#   그 값 옵션). 모든 고리는 위치를 하나 이상 민다. 다시 보는 것은 bash|sh -c·eval·env -S의 글뿐이고 그 글은 입력의 일부라 짧아지며,
#   깊이도 4로 묶는다. here-doc 본문·<<< 글은 그 명령의 표준 입력으로 붙고, 표준 입력을 명령으로 읽는 셸(스크립트 인자 없음·-s)일
#   때만 다시 본다(cat <<EOF의 본문은 명령이 아니다). 따옴표 안의 명령 치환("$(...)")은 보지 않는다.
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname basename);

my $MAXDEPTH = 4;
my %RESERVED = map { $_ => 1 } ('if', 'then', 'elif', 'else', 'fi', 'do', 'done', 'while', 'until', '!', '{', '}', 'esac');
# 감싸는 명령: v = 값을 받는 짧은 옵션 글자, long = 값을 받는 긴 옵션, pos = 옵션 뒤 건너뛸 위치 인자 수,
#   chdir = 디렉터리를 바꾸는 옵션 글자, split = 명령 글을 값으로 받는 옵션 글자
my %WRAP = (
  command => {}, builtin => {}, nohup => {}, noglob => {}, unbuffer => {}, chronic => {},
  exec => { v => 'a' },
  time => {},
  nice => { v => 'n', long => ['--adjustment'] },
  env => { v => 'uCSP', long => ['--unset', '--chdir', '--split-string'], chdir => 'C', split => 'S' },
  sudo => { v => 'ugCDhpUrtTc', long => ['--user', '--group', '--chdir', '--host', '--prompt', '--role', '--type', '--close-from', '--other-user', '--command-timeout'], chdir => 'D' },
  doas => { v => 'uC' },
  timeout => { v => 'sk', long => ['--signal', '--kill-after'], pos => 1 },
  gtimeout => { v => 'sk', long => ['--signal', '--kill-after'], pos => 1 },
  caffeinate => { v => 'tw' },
  xargs => { v => 'nIPLsEdJRSa', long => ['--max-args', '--replace', '--max-procs', '--max-lines', '--max-chars', '--eof', '--delimiter', '--arg-file'] },
  stdbuf => { v => 'ioe', long => ['--input', '--output', '--error'] },
  script => { v => 'FtT', pos => 1 },
  xcrun => { long => ['--sdk', '--toolchain'] },
);
my %SHELL = map { $_ => 1 } qw(bash sh zsh dash ksh);

my $cwd0 = shift(@ARGV) // '.';
$cwd0 = abs_path($cwd0) // $cwd0;
my $src = do { local $/; <STDIN> } // '';
scan($src, $cwd0, 0);
exit 0;

# tokenize: 명령 목록. 명령 하나는 {w => [낱말], in => [표준 입력 글]}: here-doc 본문과 <<< 글은 그것을 단 명령의 입력이다
sub tokenize {
  my ($s) = @_;
  my (@cmds, @cur, @curin, @heredocs);
  my ($tok, $have, $skip, $i, $n) = ('', 0, 0, 0, length $s);
  my $word = sub {
    if ($have) {
      if ($skip == 2) { push @curin, \(my $t = $tok); $skip = 0 }
      elsif ($skip) { $skip = 0 }
      else { push @cur, $tok }
    }
    $tok = ''; $have = 0;
  };
  my $cut = sub { $word->(); push @cmds, { w => [@cur], in => [@curin] } if @cur; @cur = (); @curin = (); $skip = 0 };
  while ($i < $n) {
    my $c = substr($s, $i, 1);
    if ($c eq "'") {
      my $j = index($s, "'", $i + 1); $j = $n if $j < 0;
      $tok .= substr($s, $i + 1, $j - $i - 1); $have = 1; $i = $j + 1; next;
    }
    if ($c eq '"') {
      $i++;
      while ($i < $n) {
        my $d = substr($s, $i, 1);
        if ($d eq '\\' && $i + 1 < $n && index("\"\\\$\x60\n", substr($s, $i + 1, 1)) >= 0) { $tok .= substr($s, $i + 1, 1); $i += 2; next }
        last if $d eq '"';
        $tok .= $d; $i++;
      }
      $have = 1; $i++; next;
    }
    if ($c eq '\\') {
      if ($i + 1 < $n && substr($s, $i + 1, 1) ne "\n") { $tok .= substr($s, $i + 1, 1); $have = 1 }
      $i += 2; next;
    }
    if ($c eq '#' && !$have) { my $j = index($s, "\n", $i); $i = $j < 0 ? $n : $j; next }
    if ($c eq ' ' || $c eq "\t") { $word->(); $i++; next }
    if ($c eq "\n") {
      $cut->(); $i++;
      while (my $h = shift @heredocs) {
        my ($delim, $strip, $body) = @$h;
        while ($i < $n) {
          my $j = index($s, "\n", $i); $j = $n if $j < 0;
          my $line = substr($s, $i, $j - $i); $i = $j + 1;
          $line =~ s/^\t+// if $strip;
          last if $line eq $delim;
          $$body .= "$line\n";
        }
      }
      next;
    }
    if ($c eq '<' || $c eq '>' || ($c eq '&' && substr($s, $i + 1, 1) eq '>')) {
      if ($have && $tok =~ /^\d+$/) { $tok = ''; $have = 0 } else { $word->() }
      my $op = substr($s, $i, 3) =~ /^(<<<|<<-|&>>)/ ? $1 : substr($s, $i, 2) =~ /^(<<|>>|>&|<&|<>|>\||&>)/ ? $1 : $c;
      $i += length $op;
      if ($op eq '<<' || $op eq '<<-') {
        $i++ while $i < $n && substr($s, $i, 1) =~ /[ \t]/;
        my $d = '';
        while ($i < $n) {
          my $e = substr($s, $i, 1);
          last if $e =~ /[ \t\n;|&<>()]/;
          $d .= $e unless $e eq '"' || $e eq "'" || $e eq '\\';
          $i++;
        }
        my $body = '';
        push @heredocs, [$d, $op eq '<<-', \$body];
        push @curin, \$body;
        next;
      }
      if (($op eq '>&' || $op eq '<&') && substr($s, $i) =~ /^(\d+-?|-)/) { $i += length $1; next }
      $skip = $op eq '<<<' ? 2 : 1; next;
    }
    if (index(";|&()\x60", $c) >= 0) { $cut->(); $i++; next }
    $tok .= $c; $have = 1; $i++;
  }
  $cut->();
  return @cmds;
}

sub absdir {
  my ($base, $p) = @_;
  return undef unless defined $p && length $p;
  $p =~ s{^~(?=/|$)}{$ENV{HOME} // '~'}e;
  my $t = $p =~ m{^/} ? $p : "$base/$p";
  return -d $t ? abs_path($t) : undef;
}
sub abspath {
  my ($base, $p) = @_;
  my $d = absdir($base, dirname($p));
  return defined $d ? "$d/" . basename($p) : undef;
}
sub clean { my $w = shift; $w =~ s/[\x1e\x1f\t\n]/ /g; return $w }
sub emit {
  my ($kind, $dir, $full, $core, @extra) = @_;
  print join("\x1e", $kind, $dir, join("\x1f", map { clean($_) } @$full), join("\x1f", map { clean($_) } @$core), join("\x1f", map { clean($_) } @extra)), "\n";
}

sub scan {
  my ($s, $cwd, $depth) = @_;
  return if $depth > $MAXDEPTH;
  for my $c (tokenize($s)) {
    my @w = @{ $c->{w} };
    my $k = 0;
    $k++ while $k < @w && $RESERVED{$w[$k]};
    next if $k >= @w;
    my @full = @w[$k .. $#w];
    if (($full[0] eq 'cd' || $full[0] eq 'pushd')) {
      my @a = grep { !/^-[LPe@]+$/ } @full[1 .. $#full];
      if (!@a) { $cwd = $ENV{HOME} // $cwd } else { my $d = absdir($cwd, $a[0]); $cwd = $d if defined $d }
      next;
    }
    command($cwd, \@full, $depth, [map { $$_ } @{ $c->{in} }]);
  }
}

# command: 단순 명령 하나(앞 예약어 뺀 낱말)를 감싸는 명령 표로 벗겨 사실을 낸다
sub command {
  my ($cwd, $full, $depth, $stdin) = @_;
  my @w = @$full;
  my $i = 0;
  my $dir = $cwd;
  while ($i < @w) {
    my $x = $w[$i];
    if ($x =~ /^[A-Za-z_][A-Za-z0-9_]*=/) { $i++; next }
    my $spec = $WRAP{basename($x)} // last;
    $i++;
    my $pos = $spec->{pos} // 0;
    my $v = $spec->{v} // '';
    my %long = map { $_ => 1 } @{ $spec->{long} // [] };
    while ($i < @w) {
      my $o = $w[$i];
      if ($o eq '--') { $i++; last }
      if ($o =~ /^--([^=]+)=(.*)$/s) {
        my ($name, $val) = ("--$1", $2);
        if ($spec->{split} && $name eq '--split-string') { scan(join(' ', $val, @w[$i + 1 .. $#w]), $dir, $depth + 1); return }
        if ($spec->{chdir} && $name eq '--chdir') { my $d = absdir($dir, $val); $dir = $d if defined $d }
        $i++; next;
      }
      if ($o =~ /^--/) {
        if ($long{$o}) {
          my $val = $w[$i + 1];
          if ($spec->{split} && $o eq '--split-string' && defined $val) { scan(join(' ', @w[$i + 1 .. $#w]), $dir, $depth + 1); return }
          if ($spec->{chdir} && $o eq '--chdir' && defined $val) { my $d = absdir($dir, $val); $dir = $d if defined $d }
          $i += 2;
        } else { $i++ }
        next;
      }
      if ($o =~ /^-(.+)$/s && $o !~ /^-\d/) {
        my $letters = $1;
        my $consumed = 1;
        for my $p (0 .. length($letters) - 1) {
          my $l = substr($letters, $p, 1);
          next if index($v, $l) < 0;
          my $rest = substr($letters, $p + 1);
          my $val = length $rest ? $rest : $w[$i + 1];
          $consumed = 2 unless length $rest;
          if (defined $val && $spec->{split} && $l eq $spec->{split}) {
            scan(join(' ', $val, @w[$i + $consumed .. $#w]), $dir, $depth + 1); return;
          }
          if (defined $val && $spec->{chdir} && $l eq $spec->{chdir}) { my $d = absdir($dir, $val); $dir = $d if defined $d }
          last;
        }
        $i += $consumed; next;
      }
      if ($o =~ /^-\d/) { $i++; next }
      last;
    }
    $i++ while $i < @w && $w[$i] =~ /^[A-Za-z_][A-Za-z0-9_]*=/;
    if ($pos > 0) { $i += $pos }
  }
  my @core = $i < @w ? @w[$i .. $#w] : ();
  return unless @core;
  my $b = basename($core[0]);
  if ($SHELL{$b}) { shell($dir, $full, \@core, $depth, $stdin); return }
  if ($b eq 'eval') { scan(join(' ', @core[1 .. $#core]), $dir, $depth + 1); return }
  if (($core[0] eq 'source' || $core[0] eq '.') && @core > 1) { script($dir, $full, \@core, $core[1]); return }
  if ($b eq 'make' || $b eq 'gmake') { make($dir, $full, \@core); return }
  if ($b eq 'git') { git($dir, $full, \@core); return }
  if ($core[0] =~ m{/}) { script($dir, $full, \@core, $core[0]); return }
  emit('cmd', $dir, $full, \@core);
}

sub script {
  my ($dir, $full, $core, $path) = @_;
  my $p = abspath($dir, $path);
  if (defined $p) { emit('script', $dir, $full, $core, $p) } else { emit('cmd', $dir, $full, $core) }
}

# shell: bash|sh|zsh|dash|ksh. -c면 그 글을 다시 보고, -n(문법 검사만)이면 스크립트를 돌리지 않는다.
#   스크립트 인자가 없거나 -s면 표준 입력(here-doc·<<< 글)을 명령으로 읽으므로 그 글을 다시 본다
sub shell {
  my ($dir, $full, $core, $depth, $stdin) = @_;
  my @c = @$core;
  my ($i, $cflag, $noexec, $sflag) = (1, 0, 0, 0);
  while ($i < @c) {
    my $o = $c[$i];
    if ($o eq '--' || $o eq '-') { $i++; last }
    if ($o eq '-o' || $o eq '+o' || $o eq '-O' || $o eq '+O' || $o eq '--rcfile' || $o eq '--init-file') { $i += 2; next }
    if ($o =~ /^--/) { $i++; next }
    if ($o =~ /^[-+]([A-Za-z]+)$/) {
      my $l = $1;
      if ($o =~ /^-/) { $cflag = 1 if $l =~ /c/; $noexec = 1 if $l =~ /n/; $sflag = 1 if $l =~ /s/ }
      $i++; next;
    }
    last;
  }
  if ($cflag) { scan($c[$i], $dir, $depth + 1) if $i < @c; return }
  if ($noexec) { emit('cmd', $dir, $full, $core); return }
  if ($i < @c && !$sflag) { script($dir, $full, $core, $c[$i]); return }
  emit('cmd', $dir, $full, $core);
  scan($_, $dir, $depth + 1) for @{ $stdin // [] };
}

# make: -C·--directory는 도는 디렉터리, -f·--file·--makefile은 저장소를 볼 곳(그 Makefile의 디렉터리)
sub make {
  my ($dir, $full, $core) = @_;
  my @c = @$core;
  my ($i, $mfdir, @targets) = (1, undef);
  my %val = map { $_ => 1 } qw(-o -W -I --old-file --what-if --new-file --include-dir --assume-old --assume-new);
  while ($i < @c) {
    my $o = $c[$i];
    my ($cd, $mf);
    if ($o eq '-C' || $o eq '--directory') { $cd = $c[$i + 1]; $i += 2 }
    elsif ($o =~ /^-C(.+)$/s || $o =~ /^--directory=(.*)$/s) { $cd = $1; $i++ }
    elsif ($o eq '-f' || $o eq '--file' || $o eq '--makefile') { $mf = $c[$i + 1]; $i += 2 }
    elsif ($o =~ /^-f(.+)$/s || $o =~ /^--(?:file|makefile)=(.*)$/s) { $mf = $1; $i++ }
    elsif ($val{$o}) { $i += 2 }
    elsif ($o eq '-j' || $o eq '-l' || $o eq '--jobs' || $o eq '--load-average') { $i++; $i++ if $i < @c && $c[$i] =~ /^\d/ }
    elsif ($o =~ /^-/) { $i++ }
    elsif ($o =~ /^[A-Za-z_][A-Za-z0-9_]*=/) { $i++ }
    else { push @targets, $o; $i++ }
    if (defined $cd) { my $d = absdir($dir, $cd); $dir = $d if defined $d }
    if (defined $mf) { my $p = abspath($dir, $mf); $mfdir = dirname($p) if defined $p }
  }
  emit('make', $mfdir // $dir, $full, $core, @targets);
}

sub git {
  my ($dir, $full, $core) = @_;
  my @c = @$core;
  my ($i, $sc, $hooks, $nv, $bD) = (1, '', 0, 0, 0);
  my %val = map { $_ => 1 } qw(-C --git-dir --work-tree --namespace --exec-path --super-prefix --config-env --list-cmds);
  while ($i < @c) {
    my $o = $c[$i];
    if ($o eq '-c') { $hooks = 1 if lc($c[$i + 1] // '') =~ /^core\.hookspath/; $i += 2; next }
    if ($o =~ /^-c(.+)$/s) { $hooks = 1 if lc($1) =~ /^core\.hookspath/; $i++; next }
    if ($o =~ /^--config-env=(.*)$/s) { $hooks = 1 if lc($1) =~ /^core\.hookspath/; $i++; next }
    if ($val{$o}) { $hooks = 1 if $o eq '--config-env' && lc($c[$i + 1] // '') =~ /^core\.hookspath/; $i += 2; next }
    if ($o =~ /^-/) { $i++; next }
    $sc = $o; $i++; last;
  }
  for my $o (@c[$i .. $#c]) {
    $nv = 1 if $o eq '--no-verify';
    if ($sc eq 'commit' && $o =~ /^-([a-zA-Z]+)$/) {
      # 짧은 옵션 묶음: 값을 받는 글자(m F C c t) 뒤는 그 값이다
      for my $l (split //, $1) { if ($l eq 'n') { $nv = 1; last } last if index('mFCct', $l) >= 0 }
    }
    $bD = 1 if $sc eq 'branch' && $o =~ /^-[a-zA-Z]*D/;
  }
  emit('git', $dir, $full, $core, $sc, $hooks, $nv, $bD);
}
