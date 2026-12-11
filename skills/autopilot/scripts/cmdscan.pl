#!/usr/bin/perl
# cmdscan.pl: 셸 명령 글을 한 번 토큰화해 단순 명령마다 "사실" 한 줄을 낸다(claude-hook.sh가 판정에 쓴다).
#   perl cmdscan.pl <cwd>   (stdin: 명령 글)
#   출력 줄: 종류 \x1e 디렉터리 \x1e 전체 낱말 \x1e 핵심 낱말 \x1e 덧붙임   (낱말 목록은 \x1f로 잇는다)
#     종류   git(덧붙임 = 하위 명령\x1fhooksPath 바꿈\x1f--no-verify\x1fbranch -D, 0|1) · make(디렉터리 = 저장소를 볼 곳, 덧붙임 = 타깃들)
#            · script(덧붙임 = 스크립트의 실제 절대 경로)
#            · remove(지우거나 옮기는 명령, 덧붙임 = 표지 붙은 실제 절대 경로들):
#              "=경로" 그 경로와 그 아래 전부가 사라지거나 옮겨지거나 비워진다: rm·rmdir·unlink·trash의 인자, mv의 원본, git worktree
#                remove|move의 worktree, git clean(-n 아님)의 대상(없으면 도는 곳), 이름 거르개 없는 find … -delete|-exec rm의 시작 경로,
#                모두 맞는 글롭(*, .*, ./* 등 마지막 이름이 와일드카드뿐)의 디렉터리
#              "*경로\x1d이름\x1d…" 그 디렉터리의 그 자식들이 사라진다: rm 등의 글롭(. .. 는 뺀다)을 상위 디렉터리마다 한 줄로 묶는다
#              "<경로" 그 아래 일부가 지워진다: 이름 거르개(-name·-path·-newer 등)가 있는 find … -delete|-exec rm의 시작 경로
#              "+경로" mv의 목적지(덮이거나 들어간다)
#              ~·.·..·끝 /·glob(*?[{)은 풀고, 마지막 이름이 심볼릭 링크면 링크 자체다. 같은 명령 글 안의 NAME=리터럴 대입(export·local 등
#              포함)과 for 이름 in 목록을 기억해 $NAME·${NAME}을 풀고(없으면 환경 변수), 그 밖의 변수·명령 치환·xargs|find 자리표 {}가
#              든 인자는 알 수 없어 뺀다. -exec rm의 {}가 아닌 고정 인자도 보지 않는다. trap의 글은 명령으로 다시 본다
#            · cmd(그 밖)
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
use File::Glob qw(bsd_glob GLOB_BRACE GLOB_TILDE GLOB_NOCHECK GLOB_QUOTE);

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
my %REMOVE = map { $_ => 1 } qw(rm rmdir unlink trash);
# 같은 명령 글 안에서 본 셸 변수: 이름 => [값 낱말]. 대입(NAME=리터럴)과 for 목록이 채운다
my %VARS;
my %DECL = map { $_ => 1 } qw(export local declare typeset readonly);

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
      if (!@a) { $cwd = $ENV{HOME} // $cwd } else { my ($e) = expand($a[0]); my $d = defined $e ? absdir($cwd, $e) : undef; $cwd = $d if defined $d }
      next;
    }
    remember($cwd, @full);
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
  if ($REMOVE{$b}) { emit('remove', $dir, $full, \@core, targets($dir, '=', operands([@core[1 .. $#core]], {}))); return }
  if ($b eq 'trap') { scan($core[1], $dir, $depth + 1) if @core > 1 && $core[1] !~ /^-/; return }
  if ($b eq 'mv') { mv($dir, $full, \@core); return }
  if ($b eq 'find') { return if find($dir, $full, \@core) }
  if ($core[0] =~ m{/}) { script($dir, $full, \@core, $core[0]); return }
  emit('cmd', $dir, $full, \@core);
}

# remember <디렉터리> <낱말...>: 대입만 있는 명령(앞 export 등 허용)과 for 머리의 변수를 %VARS에 적는다(풀 수 없는 값이면 지운다)
sub remember {
  my ($dir, @w) = @_;
  if (@w >= 3 && $w[0] eq 'for' && $w[2] eq 'in') {
    my @v;
    for my $x (@w[3 .. $#w]) {
      my @e = expand($x);
      if (!@e || !defined $e[0]) { delete $VARS{$w[1]}; return }
      push @v, map { /[*?[]/ ? bsd_glob(m{^/} ? $_ : "$dir/$_", GLOB_BRACE | GLOB_TILDE | GLOB_NOCHECK) : $_ } @e;
    }
    $VARS{$w[1]} = \@v;
    return;
  }
  my $i = 0;
  if ($DECL{$w[0]}) { $i++; $i++ while $i < @w && $w[$i] =~ /^[-+]/ }
  my @as = @w[$i .. $#w];
  return unless @as && !grep { !/^[A-Za-z_][A-Za-z0-9_]*=/s } @as;
  for my $a (@as) {
    my ($n, $v) = $a =~ /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/s;
    my @e = expand($v);
    if (@e == 1 && defined $e[0]) { $VARS{$n} = [$e[0]] } else { delete $VARS{$n} }
  }
}

# expand <낱말>: $NAME·${NAME}을 %VARS(없으면 PWD·OLDPWD 밖의 환경 변수: hook의 환경이라 도는 곳은 다르다)로 푼 낱말들(for 목록이면 여럿). 풀 수 없으면 (undef)
sub expand {
  my ($w) = @_;
  return ($w) unless $w =~ /[\$\x60]/;
  return (undef) if $w =~ /\x60|\$\(/;
  my @out = ('');
  while (length $w) {
    if ($w =~ s/^\$\{([A-Za-z_][A-Za-z0-9_]*)\}// || $w =~ s/^\$([A-Za-z_][A-Za-z0-9_]*)//) {
      my $vals = $VARS{$1} // ($1 ne 'PWD' && $1 ne 'OLDPWD' && defined $ENV{$1} ? [$ENV{$1}] : undef);
      return (undef) unless defined $vals;
      @out = map { my $p = $_; map { "$p$_" } @$vals } @out;
      return (undef) if @out > 64;
    } elsif ($w =~ s/^([^\$]+)//) {
      my $lit = $1; $_ .= $lit for @out;
    } else {
      return (undef);
    }
  }
  return @out;
}

# operands <낱말 목록> <값 옵션 표>: 옵션을 뺀 피연산자(-- 뒤는 모두 피연산자). 표 = { 옵션 => 1 }(값을 받는 옵션)
sub operands {
  my ($w, $val) = @_;
  my @out;
  for (my $i = 0; $i < @$w; $i++) {
    my $o = $w->[$i];
    if ($o eq '--') { push @out, @$w[$i + 1 .. $#$w]; last }
    if ($val->{$o}) { $i++; next }
    next if $o =~ /^-./;
    push @out, $o;
  }
  return @out;
}

# targets <디렉터리> <표지> <인자...>: 인자를 표지 붙은 실제 절대 경로로(변수·glob은 푼다). 알 수 없는 인자는 뺀다.
#   마지막 이름이 와일드카드뿐인 글롭(*, .*, {*,.*})은 그 디렉터리를 비우므로 디렉터리도 "=" 대상으로 더한다
sub targets {
  my ($dir, $mark, @args) = @_;
  my @out;
  for my $a0 (@args) {
    for my $a (expand($a0)) {
      next if !defined $a || $a eq '' || index($a, '{}') >= 0;
      my $p = $a =~ m{^(/|~)} ? $a : "$dir/$a";
      if ($a =~ /[*?[{]/) {
        (my $q = $p) =~ s{/+$}{};
        if (basename($q) =~ /^[*.?{},\[\]!]+$/ && basename($q) =~ /\*/) { my $r = resolve(dirname($q)); push @out, "=$r" if defined $r }
        my @m = grep { my $b = basename($_); $b ne '.' && $b ne '..' } bsd_glob($p, GLOB_BRACE | GLOB_TILDE | GLOB_NOCHECK | GLOB_QUOTE);
        if ($mark eq '=') {
          # 상위 디렉터리마다 한 줄: "*디렉터리\x1d이름\x1d이름…"(그 디렉터리의 이 자식들이 사라진다)
          my (%by, @order);
          for my $x (@m) { (my $y = $x) =~ s{(?<=.)/+$}{}; my $pd = dirname($y); push @order, $pd unless $by{$pd}; push @{ $by{$pd} }, basename($y) }
          for my $pd (@order) { my $r = resolve($pd); push @out, join("\x1d", "*$r", @{ $by{$pd} }) if defined $r }
        } else {
          push @out, map { my $r = resolve($_); defined $r ? "$mark$r" : () } @m;
        }
      } else {
        my $r = resolve($p); push @out, "$mark$r" if defined $r;
      }
    }
  }
  return @out;
}

# resolve <절대 경로>: 실제 경로. 마지막 이름이 심볼릭 링크면(끝 / 없이) 링크 자체를 가리킨다
sub resolve {
  my ($p) = @_;
  $p =~ s{^~(?=/|$)}{$ENV{HOME} // '~'}e;
  my $slash = $p =~ m{./+$};
  $p =~ s{(?<=.)/+$}{};
  if (-l $p && !$slash) {
    my $d = abs_path(dirname($p));
    return defined $d ? ($d eq '/' ? '' : $d) . '/' . basename($p) : undef;
  }
  return abs_path($p) if -e $p;
  my $d = abs_path(dirname($p));
  return defined $d ? ($d eq '/' ? '' : $d) . '/' . basename($p) : undef;
}

# mv: 원본(-t 대상이면 피연산자 전부, 아니면 마지막을 뺀 것)이 옮겨지고(=), 목적지(-t 값 또는 마지막 피연산자)가 덮인다(+)
sub mv {
  my ($dir, $full, $core) = @_;
  my @c = @$core[1 .. $#$core];
  my (@ops, $tdest);
  for (my $i = 0; $i < @c; $i++) {
    my $o = $c[$i];
    if ($o eq '--') { push @ops, @c[$i + 1 .. $#c]; last }
    if ($o =~ /^--target-directory=(.*)$/s) { $tdest = $1; next }
    if ($o eq '--target-directory') { $tdest = $c[++$i]; next }
    if ($o eq '-S' || $o eq '--suffix') { $i++; next }
    if ($o =~ /^-([a-zA-Z]+)$/ && index($1, 't') >= 0) { my $r = substr($1, index($1, 't') + 1); $tdest = length $r ? $r : $c[++$i]; next }
    next if $o =~ /^-./;
    push @ops, $o;
  }
  my $dest = defined $tdest ? $tdest : @ops >= 2 ? pop @ops : undef;
  emit('remove', $dir, $full, $core, targets($dir, '=', @ops), defined $dest ? targets($dir, '+', $dest) : ());
}

# find: -delete이거나 -exec|-execdir|-ok|-okdir로 지우는 명령(rm 등)을 부르면 시작 경로 아래를 지운다. 이름 거르개가 없으면 시작 경로를
#   통째로 비우는 것(=), 있으면 그 아래 일부(<)다(-type·-mindepth만으로는 거르지 않는다). 지우지 않으면 0(그냥 cmd)
sub find {
  my ($dir, $full, $core) = @_;
  my @c = @$core[1 .. $#$core];
  my $del = 0;
  for my $i (0 .. $#c) {
    $del = 1 if $c[$i] eq '-delete';
    $del = 1 if $c[$i] =~ /^-(exec|execdir|ok|okdir)$/ && $i < $#c && ($REMOVE{basename($c[$i + 1])} || basename($c[$i + 1]) eq 'mv');
  }
  return 0 unless $del;
  my $i = 0;
  while ($i < @c && $c[$i] =~ /^-[HLPEXdsx]+$/) { $i++ }
  my @starts;
  while ($i < @c) {
    if ($c[$i] eq '-f' && $i < $#c) { push @starts, $c[$i + 1]; $i += 2; next }
    last if $c[$i] =~ /^[-(!]/;
    push @starts, $c[$i]; $i++;
  }
  @starts = ('.') unless @starts;
  my $filtered = grep { /^-(i?name|i?path|i?wholename|i?regex|newer\w*|[acmB](time|min)|size|empty|perm|user|group|nouser|nogroup|links|inum|samefile|i?lname|prune|uid|gid)$/ } @c[$i .. $#c];
  emit('remove', $dir, $full, $core, targets($dir, $filtered ? '<' : '=', @starts));
  return 1;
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
    if ($o eq '-C') { my $d = absdir($dir, $c[$i + 1]); $dir = $d if defined $d; $i += 2; next }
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
  my @rest = @c[$i .. $#c];
  if ($sc eq 'worktree' && @rest && ($rest[0] eq 'remove' || $rest[0] eq 'move')) {
    my @ops = operands([@rest[1 .. $#rest]], {});
    emit('remove', $dir, $full, $core, targets($dir, '=', @ops ? $ops[0] : ()));
    return;
  }
  if ($sc eq 'clean' && !grep { $_ eq '--dry-run' || /^-[a-zA-Z]*n/ } @rest) {
    my @ops = operands(\@rest, { '-e' => 1, '--exclude' => 1 });
    emit('remove', $dir, $full, $core, targets($dir, '=', @ops ? @ops : ('.')));
    return;
  }
  emit('git', $dir, $full, $core, $sc, $hooks, $nv, $bD);
}
