#!/bin/sh
# Validate exact private installation paths and genuine default OS seeding.
set -eu
[ "$#" -eq 2 ] || exit 2
"$1" -I. -Mconfigdata -e '
    die "invalid private prefix\n" unless $configdata::config{prefix} eq $ARGV[0] && $configdata::config{openssldir} eq "$ARGV[0]/ssl" && $configdata::config{libdir} eq "lib";
    my @seed = grep { /^OPENSSL_RAND_SEED_/ } @{$configdata::config{openssl_feature_defines}};
    die "unexpected OS seed configuration\n" unless @seed == 1 && $seed[0] eq "OPENSSL_RAND_SEED_OS";
' "$2"
