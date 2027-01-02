# Actual full interpreter/installed core modules, normal wall-time and errno.
use strict;
use warnings;
use Config;
use Time::HiRes ();
use Errno ();
use Pod::Simple ();
use Pod::Man ();
my ($path, $prefix) = @ARGV;
die "usage: perl-time-errno-smoke.pl C_ERRNO_VALUES [PRIVATE_PREFIX]\n" unless @ARGV == 1 || @ARGV == 2;
if (defined $prefix) {
    die "wrong Time::HiRes install prefix\n" unless $Config{prefix} eq $prefix;
    for my $module (qw(Time/HiRes.pm Errno.pm Pod/Simple.pm Pod/Man.pm)) {
        die "module not loaded from private prefix: $module\n" unless defined $INC{$module} && index($INC{$module}, "$prefix/") == 0;
    }
}
open my $f, '<', $path or die "errno values: $!\n";
my $expected = <$f>;
close $f or die "close errno values: $!\n";
chomp $expected;
my $actual = join(' ', Errno::ENOENT(), Errno::EINVAL(), Errno::EAGAIN(), Errno::EBADF(), Errno::EEXIST(), Errno::EINTR());
die "errno mismatch: expected $expected got $actual\n" unless $expected eq $actual;
my ($sec, $usec) = Time::HiRes::gettimeofday();
die "invalid gettimeofday\n" unless $sec > 0 && $usec >= 0 && $usec < 1_000_000;
my $before = Time::HiRes::time();
Time::HiRes::usleep(50_000);
my $after = Time::HiRes::time();
die "Time::HiRes wall clock did not advance\n" unless $after > $before;
my $clock = Time::HiRes::CLOCK_REALTIME();
die "Time::HiRes clock_gettime/getres failed\n" unless Time::HiRes::clock_gettime($clock) > 0 && Time::HiRes::clock_getres($clock) > 0;
die "Time::HiRes nanosleep failed\n" unless Time::HiRes::nanosleep(10_000_000) > 0;
my $which = Time::HiRes::ITIMER_REAL();
my $initial = Time::HiRes::getitimer($which);
die "Time::HiRes initial timer not off\n" unless defined $initial && $initial == 0;
my $prior = Time::HiRes::setitimer($which, 60, 0);
my $remaining = Time::HiRes::getitimer($which);
my $stopped = Time::HiRes::setitimer($which, 0, 0);
my $off = Time::HiRes::getitimer($which);
die "Time::HiRes interval timer failed\n" unless defined $prior && $prior == 0 && defined $remaining && $remaining > 0 && $remaining <= 60 && defined $stopped && defined $off && $off == 0;
print "PERL_FULL_TIME_ERRNO_OK gettimeofday/usleep/clock_gettime/getres/nanosleep/getitimer/setitimer/Errno/Pod::Simple/Pod::Man\n";
