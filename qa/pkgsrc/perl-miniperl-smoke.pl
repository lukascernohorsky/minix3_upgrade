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
print "PERL_MINIPERL_BOOTSTRAP_OK 5.44.0 (not installed Perl)\n";
