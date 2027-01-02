# Bootstrap interpreter only: no installed modules, XS or network required.
use strict;
use warnings;
die "wrong miniperl version\n" unless $^V eq v5.44.0;
my @numbers = map { $_ * 2 } (1 .. 3);
die "miniperl list failed\n" unless join(',', @numbers) eq '2,4,6';
my %values = (left => 20, right => 22);
die "miniperl hash failed\n" unless $values{left} + $values{right} == 42;
my $data = pack('C*', 77, 73, 78, 73, 88, 0, 128, 255, 10);
die "miniperl binary failed\n" unless unpack('H*', $data) eq '4d494e49580080ff0a';
die "miniperl regex failed\n" unless $data =~ /\AMINIX/;
$ENV{MINIX_PERL_QA_LIBC_ONLY} = "first";
die "miniperl env assignment failed\n" unless $ENV{MINIX_PERL_QA_LIBC_ONLY} eq "first";
delete $ENV{MINIX_PERL_QA_LIBC_ONLY};
die "miniperl env deletion failed\n" if exists $ENV{MINIX_PERL_QA_LIBC_ONLY};
my $now = time;
die "miniperl time failed\n" unless $now > 0 && scalar(localtime($now));
my ($negative, $positive) = (-7, 6);
my $multiply = $negative * $positive;
my $power = $negative ** 3;
die "miniperl negative multiply: $multiply (expected -42)\n" unless $multiply == -42;
die "miniperl negative power: $power (expected -343)\n" unless $power == -343;
my $even = $negative ** 2;
die "miniperl even power: $even (expected 49)\n" unless $even == 49;
my $other = $positive * $negative;
die "miniperl negative reversed multiply: $other (expected -42)\n" unless $other == -42;
# No XS or installed modules: verify actual interpreter directory lifecycle.
my $dir = "miniperl-directory-$$";
mkdir $dir, 0700 or die "miniperl directory mkdir: $!\n";
for my $name (qw(alpha beta)) {
    open my $fh, '>', "$dir/$name" or die "miniperl directory create: $!\n";
    close $fh or die "miniperl directory close file: $!\n";
}
mkdir "$dir/sub", 0700 or die "miniperl directory mkdir sub: $!\n";
opendir my $dh, $dir or die "miniperl opendir: $!\n";
my $first = readdir $dh;
die "miniperl directory first entry missing\n" unless defined $first;
my $cookie = telldir $dh;
die "miniperl telldir failed\n" unless defined $cookie && $cookie != -1;
my $next = readdir $dh;
die "miniperl directory next entry missing\n" unless defined $next;
seekdir $dh, $cookie;
my $again = readdir $dh;
die "miniperl seekdir failed\n" unless defined $again && $again eq $next;
rewinddir $dh;
my @names;
while (1) {
    $! = 0;
    my $entry = readdir $dh;
    if (!defined $entry) { die "miniperl readdir error: $!\n" if $!; last; }
    push @names, $entry unless $entry eq '.' || $entry eq '..';
}
die "miniperl directory entries mismatch: @names\n" unless join(',', sort @names) eq 'alpha,beta,sub';
closedir $dh or die "miniperl closedir: $!\n";
opendir $dh, $dir or die "miniperl reopen directory: $!\n";
@names = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
die "miniperl reopen entries mismatch\n" unless join(',', sort @names) eq 'alpha,beta,sub';
closedir $dh or die "miniperl close reopened directory: $!\n";
(unlink "$dir/alpha", "$dir/beta") == 2 or die "miniperl directory unlink: $!\n";
rmdir "$dir/sub" or die "miniperl directory rmdir sub: $!\n";
rmdir $dir or die "miniperl directory rmdir: $!\n";
print "PERL_MINIPERL_DIRECTORY_OK opendir/readdir/seek/tell/rewind/close/reopen\n";
print "PERL_MINIPERL_BOOTSTRAP_OK 5.44.0 (not installed Perl)\n";
