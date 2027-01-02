#!/bin/sh
# Host-only inert Configure-plan fixtures. This script never runs install.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
verify="$here/verify-perl-prefix.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/perl-plan-test.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
prefix="$work/prefix"
mkdir "$prefix"
{
    for name in prefix siteprefix vendorprefix installprefix installprefixexp; do
        printf "%s='%s'\n" "$name" "$prefix"
    done
    for name in installbin installscript installsitebin installsitescript installvendorbin installvendorscript; do
        printf "%s='%s/bin'\n" "$name" "$prefix"
    done
    for name in installarchlib installprivlib installsitearch installsitelib installvendorarch installvendorlib; do
        printf "%s='%s/lib'\n" "$name" "$prefix"
    done
    for name in installhtml1dir installhtml3dir installman1dir installman3dir installsitehtml1dir installsitehtml3dir installsiteman1dir installsiteman3dir installvendorhtml1dir installvendorhtml3dir installvendorman1dir installvendorman3dir; do
        printf "%s=''\n" "$name"
    done
    printf '%s\n' "installusrbinperl='undef'" "useithreads='undef'" "useshrplib='false'" "make='gmake'"
} > "$work/config.sh"
sh "$verify" "$work/config.sh" "$prefix"
# The unsafe default actually observed in upstream Configure is refused.
cp "$work/config.sh" "$work/bad-script.sh"
printf '%s\n' "installscript='/usr/local/scripts'" >> "$work/bad-script.sh"
if sh "$verify" "$work/bad-script.sh" "$prefix"; then exit 1; fi
cp "$work/config.sh" "$work/bad-path.sh"
printf "installvendorarch='%s/../outside'\n" "$prefix" >> "$work/bad-path.sh"
if sh "$verify" "$work/bad-path.sh" "$prefix"; then exit 1; fi
cp "$work/config.sh" "$work/bad-link.sh"
printf '%s\n' "installusrbinperl='define'" >> "$work/bad-link.sh"
if sh "$verify" "$work/bad-link.sh" "$prefix"; then exit 1; fi
# A reused prefix cannot overwrite pre-existing files or symlink paths.
printf '%s\n' sentinel > "$prefix/sentinel"
if sh "$verify" "$work/config.sh" "$prefix"; then exit 1; fi
[ "$(cat "$prefix/sentinel")" = sentinel ]
printf '%s\n' 'PERL_INSTALL_PLAN_HOST_PASS (private paths, outside/traversal/system-link/reuse refusals)'
