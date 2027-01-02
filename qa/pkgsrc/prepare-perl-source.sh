#!/bin/sh
# Validate the distfile named by the locked Perl recipe before the offline
# build-tool prerequisite proof. Preserve the upstream archive unchanged.
set -eu
[ "$#" -eq 3 ] || { echo 'usage: prepare-perl-source.sh PKGSRC PERL_DISTFILE OUTPUT_DIR' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=$1 distfile=$2 out=$3
commit=$(jq -er .commit "$here/pkgsrc-lock.json")
tree=$(jq -er .tree "$here/pkgsrc-lock.json")
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ]
[ "$(git -C "$source" rev-parse HEAD^{tree})" = "$tree" ]
[ "$(git -C "$source" rev-parse HEAD:lang/perl5)" = 6400dd17b0a0e818eb3e0e6c11792b7dac19ef3d ]
[ -f "$distfile" ] && [ ! -L "$distfile" ] || exit 1
[ -d "$out" ] && [ ! -L "$out" ] && [ -f "$out/SOURCE.txt" ] || exit 1
for name in perl.tar PERL.txt PERL-SHA256 verify-perl-prefix.sh perl-miniperl-smoke.pl perl-core-smoke.pl patch-perl-config-header.sh perl-config-header-smoke.c perl-native-libc-probe.c patch-perl-negation.sh perl-negation-smoke.c perl-native-dir-probe.c perl-native-time-probe.c patch-perl-errno.sh perl-time-errno-smoke.pl; do
    [ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] || exit 1
done
# All three values are from the locked lang/perl5/distinfo.
[ "$(wc -c < "$distfile" | tr -d '[:space:]')" = 21265451 ]
[ "$(sha512sum "$distfile" | cut -d ' ' -f1)" = 99116b2c08186d7d20352473152da9c0a0dc5ba24f1cade9950e9e01694e52809d79c73caa5ae2f2f9087488822c939cff555b5b613e5a2c43fb1dadc1aa860d ]
[ "$(openssl dgst -blake2s256 "$distfile" | awk '{print $NF}')" = 86f9f491bed4ca44cfbb562dc74aeac9cae42568c7c47f3d67e7fd827b13d16b ]
gzip -dc "$distfile" > "$out/perl.tar"
printf '%s\n' '7da0fe0c2e9d1baa8740956d2feb28c6b81eb8b0e92c5434a533049af1db465b  perl.tar' > "$out/PERL-SHA256"
for name in verify-perl-prefix.sh perl-miniperl-smoke.pl perl-core-smoke.pl patch-perl-config-header.sh perl-config-header-smoke.c perl-native-libc-probe.c patch-perl-negation.sh perl-negation-smoke.c perl-native-dir-probe.c perl-native-time-probe.c patch-perl-errno.sh perl-time-errno-smoke.pl; do
    cp "$here/$name" "$out/$name"
    (cd "$out" && sha256sum "$name" >> PERL-SHA256)
done
(cd "$out" && sha256sum --strict -c PERL-SHA256)
printf 'pkgsrc_commit=%s\nperl_recipe=6400dd17b0a0e818eb3e0e6c11792b7dac19ef3d\nperl_version=5.44.0\n' "$commit" > "$out/PERL.txt"
printf '%s\n' 'perl_config_h_source_sha256=364b1a671bad50bb5a18ac4462260b877b06c9eb6c2cbd4261c774d74ed50689' 'perl_config_h_patched_sha256=aa38de30cd9e95b45d77054c8ab88dec33d63dd0911387e2e428c3561e8c7d88' >> "$out/PERL.txt"
printf '%s\n' 'perl_handy_source_sha256=d15ace5bc70da8b8beb53cf5aef8796312338a7df8eaea0b5131ec5cb975a666' 'perl_handy_patched_sha256=db3a44ec06e333fa82b128229d59a50d11c4dddb820f19a0466db83212c9f0c6' >> "$out/PERL.txt"
printf '%s\n' 'perl_errno_source_sha256=97450182335f470cbcaefe6b45d78f6aefe5ece6afd86ce9ee55e79fc071134a' 'perl_errno_patched_sha256=03641281f7fffe332c2fdf24ae22b1758728a9b08e9c882149a1eddad5ef4b02' >> "$out/PERL.txt"
