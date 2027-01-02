#!/bin/sh
# Validate the actual generated Configure installation plan before executing
# any Perl installation. The source config is produced by the verified
# upstream Configure in a private build directory, not supplied externally.
set -eu
[ "$#" -eq 2 ] || exit 2
qa_expected_prefix=$2
case "$1" in /*|*/*) qa_config_path=$1;; *) qa_config_path=./$1;; esac
case "$qa_expected_prefix" in /*) :;; *) exit 2;; esac
[ -f "$qa_config_path" ] && [ ! -L "$qa_config_path" ] && [ -d "$qa_expected_prefix" ] && [ ! -L "$qa_expected_prefix" ] || exit 1
qa_contents=$(ls -A "$qa_expected_prefix") || exit 1
[ -z "$qa_contents" ] || { echo 'Perl install prefix is not empty' >&2; exit 1; }
. "$qa_config_path"
[ "$prefix" = "$qa_expected_prefix" ] && [ "$siteprefix" = "$qa_expected_prefix" ] && [ "$vendorprefix" = "$qa_expected_prefix" ] || exit 1
[ "$installusrbinperl" = undef ] && [ "$useithreads" = undef ] && [ "$useshrplib" = false ] || exit 1
[ "$make" = gmake ] || exit 1
check_path() {
    case "$1" in */../*|*/..|*/./*|*/.) return 1;; esac
    case "$1" in
        "$qa_expected_prefix"|"$qa_expected_prefix"/*) :;;
        *) printf 'Perl install destination outside private prefix: %s\n' "$1" >&2; return 1;;
    esac
}
# All required installed core/site/vendor directories must remain inside
# the chosen prefix. In particular installscript can default elsewhere
# even when -Dprefix is supplied; do not rely on that default.
for dest in "$installprefix" "$installprefixexp" "$installarchlib" "$installbin" \
    "$installprivlib" "$installscript" "$installsitearch" "$installsitebin" \
    "$installsitelib" "$installsitescript" "$installvendorarch" "$installvendorbin" \
    "$installvendorlib" "$installvendorscript"; do
    check_path "$dest"
done
# Optional documentation directories can be empty in this profile, but
# if any are configured they must likewise be private.
for dest in "$installhtml1dir" "$installhtml3dir" "$installman1dir" "$installman3dir" \
    "$installsitehtml1dir" "$installsitehtml3dir" "$installsiteman1dir" "$installsiteman3dir" \
    "$installvendorhtml1dir" "$installvendorhtml3dir" "$installvendorman1dir" "$installvendorman3dir"; do
    if [ -n "$dest" ]; then check_path "$dest"; fi
done
printf '%s\n' 'PERL_PRIVATE_INSTALL_PLAN_OK (static libperl, unthreaded, no /usr/bin/perl)'
