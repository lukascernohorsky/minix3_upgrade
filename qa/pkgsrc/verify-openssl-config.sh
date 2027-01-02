#!/bin/sh
# Validate exact private paths, native feature namespace and default OS seeding.
set -eu
[ "$#" -eq 2 ] || exit 2
"$1" -I. -Mconfigdata -e '
    die "invalid private prefix\n" unless $configdata::config{prefix} eq $ARGV[0] && $configdata::config{openssldir} eq "$ARGV[0]/ssl" && $configdata::config{libdir} eq "lib";
    my @posix = grep { /^_POSIX_C_SOURCE(?:=|$)/ } @{$configdata::config{CPPDEFINES}};
    my @netbsd = grep { /^_NETBSD_SOURCE(?:=|$)/ } @{$configdata::config{CPPDEFINES}};
    my @standard = grep { /^-std=/ } @{$configdata::config{CFLAGS}};
    die "unexpected native feature namespace\n" unless @posix == 1 && $posix[0] eq "_POSIX_C_SOURCE=200809L" && @netbsd == 1 && $netbsd[0] eq "_NETBSD_SOURCE=1" && @standard == 1 && $standard[0] eq "-std=c99";
    my @seed = grep { /^OPENSSL_RAND_SEED_/ } @{$configdata::config{openssl_feature_defines}};
    die "unexpected OS seed configuration\n" unless @seed == 1 && $seed[0] eq "OPENSSL_RAND_SEED_OS";
' "$2"
