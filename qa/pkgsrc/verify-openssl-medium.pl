use strict;
use warnings;
use Digest::SHA;
my ($version, $dir) = @ARGV;
die "invalid arguments\n" unless @ARGV == 2 && ($version eq '4.1.1' || $version eq '3.5.10');
my %source = (
    '4.1.1' => 'ecff86a66f917b30d242b16e0f4354b1b7a67a3f9df74fcec162edd0105efbcb',
    '3.5.10' => '3fe433d9b12fdbf3737813d94258d309a4246c0cf4eef41654f8927a096d6237',
);
my %required = map { $_ => 1 } qw(openssl.tar openssl-core-smoke.c openssl-native-posix.c openssl-native-options.sh verify-openssl-medium.pl verify-openssl-config.sh);
open my $manifest, '<', "$dir/OPENSSL-SHA256" or die "manifest: $!\n";
while (my $line = <$manifest>) {
    chomp $line;
    die "invalid manifest record\n" unless $line =~ /\A([0-9a-f]{64})  ([a-z0-9.-]+)\z/;
    my ($expected, $name) = ($1,$2);
    die "unexpected or duplicate manifest entry\n" unless delete $required{$name};
    die "wrong locked archive\n" if $name eq 'openssl.tar' && $expected ne $source{$version};
    die "nonregular source\n" unless -f "$dir/$name" && !-l "$dir/$name";
    open my $f, '<', "$dir/$name" or die "source: $!\n";
    binmode $f or die "binmode: $!\n";
    my $actual = Digest::SHA->new(256)->addfile($f)->hexdigest;
    close $f or die "close: $!\n";
    die "digest mismatch: $name\n" unless $actual eq $expected;
}
close $manifest or die "manifest close: $!\n";
die "missing source entries\n" if keys %required;
print "OPENSSL_NATIVE_SOURCE_LOCK_OK $version\n";
