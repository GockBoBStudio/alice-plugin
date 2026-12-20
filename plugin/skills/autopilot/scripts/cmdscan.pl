#!/usr/bin/perl
# cmdscan.pl tokenizes shell text once and emits one fact record per simple command for claude-hook.sh.
#   perl cmdscan.pl <cwd>   (stdin: shell command text)
#   Each record contains kind \x1e directory \x1e full words \x1e core words \x1e details. Word lists use \x1f.
#     git records give subcommand \x1f hooksPath override \x1f --no-verify \x1f branch -D (flags are 0 or 1), then push or reset facts.
#     make records give the repository lookup directory and targets. script records give the resolved absolute script path.
#     remove records give resolved absolute paths tagged to indicate which files are removed or moved.
#       "=path" includes the path and its entire subtree. This covers rm, rmdir, unlink and trash operands, mv sources,
#         git worktree remove or move, the target of git clean without -n (defaulting to its working directory),
#         unfiltered find -delete or -exec rm, and parent directories of wildcard-only final components such as path/* or path/.*.
#       "*path\x1dname\x1d…" lists affected children by parent directory, excluding . and .. from removal globs.
#       "<path" covers part of the subtree, such as find -delete or -exec rm with filters like -name, -path or -newer.
#       "+path" is an mv destination that may receive a file or be overwritten.
#       Resolve ~, ., .., trailing / and globs. A symlink in the final component identifies the link itself.
#       Use literal assignments and for lists from the same command text to expand variables, then fall back to
#       the environment. Skip unresolved variables, substitutions, xargs or find placeholders, and fixed -exec rm operands.
#       Scan trap handlers as commands. Use cmd records for commands without a more specific kind.
#     The directory is the resolved working directory after any preceding cd.
#     Full words omit leading reserved words and redirections but retain assignments and wrappers for argument matching.
#     Core words also omit environment assignments and wrapper commands.
# Tokenization handles quotes, escapes, comments, redirections and here-docs in one forward pass.
# The word-list pass uses tables for reserved words, wrappers and options with values. Each loop advances.
# Rescan shorter inputs from bash or sh -c, eval and env -S, up to depth 4. Attach here-doc and <<< text to stdin.
# Scan that stdin only for shells reading commands from it (no script operand or -s). Skip quoted substitutions like "$(…)".
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname basename);
use File::Glob qw(bsd_glob GLOB_BRACE GLOB_TILDE GLOB_NOCHECK GLOB_QUOTE);

my $MAXDEPTH = 4;
my %RESERVED = map { $_ => 1 } ('if', 'then', 'elif', 'else', 'fi', 'do', 'done', 'while', 'until', '!', '{', '}', 'esac');
# Wrapper tables use v and long for options taking values and pos for the number of leading operands to skip.
#   chdir identifies options that change directories. split identifies options that take shell text.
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
# Variables seen in the same command text map names to word lists populated by literal assignments and for lists.
my %VARS;
my %DECL = map { $_ => 1 } qw(export local declare typeset readonly);

my $cwd0 = shift(@ARGV) // '.';
$cwd0 = abs_path($cwd0) // $cwd0;
my $src = do { local $/; <STDIN> } // '';
scan($src, $cwd0, 0);
exit 0;

# tokenize returns {w => [words], in => [stdin text]} per command, with here-doc and <<< text on the receiving command.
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

# command strips wrappers using the option tables and emits a fact for one simple command without leading reserved words.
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
  if ($b eq 'gh') {
    my @args = @core[1 .. $#core];
    while (@args && $args[0] =~ /^-/) {
      my $flag = shift @args;
      shift @args if $flag eq '-R' || $flag eq '--repo';
    }
    if (@args >= 2 && $args[0] eq 'pr' && $args[1] eq 'merge') {
      while (@args) {
        my $arg = shift @args;
        if ($arg =~ /^(?:-[RbtF]|--(?:repo|subject|body|body-file|author-email|match-head-commit))$/) { shift @args; next }
        last if $arg eq '--';
        if ($arg =~ /^--admin(?:=(?:true|t|1))?$/i) { emit('admin', $dir, $full, \@core); return }
      }
    }
  }
  if ($b eq 'git') { git($dir, $full, \@core); return }
  if ($REMOVE{$b}) { emit('remove', $dir, $full, \@core, targets($dir, '=', operands([@core[1 .. $#core]], {}))); return }
  if ($b eq 'trap') { scan($core[1], $dir, $depth + 1) if @core > 1 && $core[1] !~ /^-/; return }
  if ($b eq 'mv') { mv($dir, $full, \@core); return }
  if ($b eq 'find') { return if find($dir, $full, \@core) }
  if ($core[0] =~ m{/}) { script($dir, $full, \@core, $core[0]); return }
  emit('cmd', $dir, $full, \@core);
}

# remember <directory> <words...> stores assignments (including export) and for-list variables in %VARS, dropping unresolved values.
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

# expand <word> resolves plain and braced variables through %VARS or the environment. Exclude the hook's PWD and OLDPWD. Return (undef) for unresolved words.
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

# operands <words> <value options> strips options, honoring --. The table maps options that take a value to 1.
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

# targets <directory> <tag> <args...> expands variables and globs, returning tagged absolute paths for resolvable arguments.
#   A wildcard-only final component (*, .* or {*,.*}) can empty the parent directory, so also add it as an "=" target.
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
          # Emit one "*directory\x1dname\x1dname…" record for the affected children of each parent.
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

# resolve <absolute path> resolves the path, preserving a final symlink component when the path has no trailing slash.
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

# mv marks sources with = and the destination with +. With -t all operands are sources. Otherwise the last is the destination.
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

# find removes beneath its roots when it uses -delete or calls a removal command via -exec, -execdir, -ok or -okdir.
#   Use = for an unfiltered root and < for a filtered one. -type and -mindepth alone do not count. Return 0 for non-removal commands.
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

# Scan the command string passed to bash, sh, zsh, dash or ksh with -c. With -n the shell only checks syntax.
#   Scan stdin from a here-doc or <<< if the shell has no script operand or has -s.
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

# make uses -C or --directory for its working directory and -f, --file or --makefile to locate the repository from the Makefile.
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

sub push_facts {
  my ($repo, $options, @refs) = (0, 1);
  while (@_) {
    my $arg = shift;
    if ($options && $arg =~ /^-/) {
      if ($arg eq '--') { $options = 0; next }
      if ($arg =~ /^--repo(?:=|$)/) { shift if $arg eq '--repo'; $repo = 1; next }
      return 'force' if $arg =~ /^--force(?:-with-lease(?:=.*)?)?$/;
      return 'delete' if $arg eq '--delete';
      return 'all' if $arg =~ /^--(?:all|branches|mirror)$/;
      push @refs, 'refs/tags/' if $arg eq '--tags';
      shift if $arg =~ /^--(?:push-option|receive-pack|exec)$/;
      return 'force' if $arg =~ /^-[^-o]*f/;
      return 'delete' if $arg =~ /^-[^-o]*d/;
      shift if $arg =~ /^-[^-o]*o$/;
      next;
    }
    if (!$repo) { $repo = 1; next }
    if ($arg eq 'tag') { shift; push @refs, 'refs/tags/'; next }
    for my $ref (expand($arg)) {
      $ref //= $arg;
      return 'force' if $ref =~ /^\+/;
      return 'delete' if $ref =~ /^:./;
      return 'all' if $ref eq ':';
      push @refs, $ref =~ /:(.+)$/ ? $1 : $ref;
    }
  }
  return ('dest', @refs ? @refs : ('HEAD'));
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
      # In a group of short options, the rest of the group is the value after m, F, C, c or t.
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
  my @facts;
  @facts = push_facts(@rest) if $sc eq 'push';
  if ($sc eq 'reset') {
    for (@rest) { last if $_ eq '--'; push @facts, 'hard' if $_ eq '--hard' }
  }
  emit('git', $dir, $full, $core, $sc, $hooks, $nv, $bD, @facts);
}
