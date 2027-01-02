# Actual installed core build-tool interpreter and OpenSSL-related modules.
# Only an ordinary child process and a private local file fixture are used.
use strict;
use warnings;
use Config;
use Cwd qw(getcwd abs_path);
use FindBin;
use File::Basename qw(basename);
use File::Spec::Functions qw(catfile rel2abs);
use File::Path qw(make_path remove_tree);
use File::Temp qw(tempdir);
use File::Glob qw(bsd_glob);
use Getopt::Std;
use IPC::Cmd qw(run);
use POSIX ();
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use IO::Handle;
use List::Util qw(sum);
my ($prefix) = @ARGV;
die "usage: perl-core-smoke.pl PREFIX\n" unless @ARGV == 1 && $prefix =~ m{\A/};
die "wrong Perl version\n" unless $^V eq v5.44.0;
die "wrong installed prefix\n" unless $Config{prefix} eq $prefix;
die "wrong Perl build profile\n" unless !defined($Config{useithreads}) && $Config{useshrplib} eq 'false';
for my $module (qw(Config.pm Cwd.pm FindBin.pm File/Basename.pm File/Spec/Functions.pm File/Path.pm File/Temp.pm File/Glob.pm Getopt/Std.pm IPC/Cmd.pm POSIX.pm Fcntl.pm IO/Handle.pm List/Util.pm)) {
    die "module not loaded from private prefix: $module\n" unless defined $INC{$module} && index($INC{$module}, "$prefix/") == 0;
}
die "unexpected interpreter path\n" unless abs_path($^X) eq abs_path(catfile($prefix, 'bin', 'perl'));
die "List::Util/POSIX failed\n" unless sum(20,22) == 42 && POSIX::floor(4.7) == 4;
{
    local @ARGV = ('-n','42');
    my %opt;
    die "Getopt::Std failed\n" unless getopts('n:', \%opt) && $opt{n} eq '42';
}
my $dir = tempdir('perl-core-qa.XXXXXX', DIR => getcwd(), CLEANUP => 1);
my $childdir = catfile($dir, 'files');
make_path($childdir);
my $path = catfile($childdir, 'fixture.bin');
my $data = pack('C*', 77, 73, 78, 73, 88, 0, 128, 255, 10);
sysopen(my $out, $path, O_WRONLY | O_CREAT | O_EXCL) or die "open: $!\n";
binmode $out or die "binmode: $!\n";
print {$out} $data or die "write: $!\n";
close $out or die "close: $!\n";
open(my $in, '<:raw', $path) or die "read open: $!\n";
my $got = do { local $/; <$in> };
close $in or die "close: $!\n";
die "file roundtrip failed\n" unless defined $got && $got eq $data;
my @files = bsd_glob(catfile($childdir, '*.bin'));
die "File::Glob/path failed\n" unless @files == 1 && $files[0] eq rel2abs($path) && basename($files[0]) eq 'fixture.bin';
unlink $path or die "unlink: $!\n";
remove_tree($childdir);
die "file cleanup failed\n" if -e $childdir;
my ($ok, $err, $full, $stdout, $stderr) = run(command => [catfile($prefix, 'bin', 'perl'), '-e', 'print "perl-child\n"'], verbose => 0);
die "IPC::Cmd child failed: $err\n" unless $ok && defined $stdout && join('', @$stdout) eq "perl-child\n";
print "PERL_CORE_BUILD_TOOL_OK 5.44.0 installed modules/local child/files (not installed pkgsrc)\n";
