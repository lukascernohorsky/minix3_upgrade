#!/bin/sh
# Test actual required-config helpers using private files, not a MINIX disk.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
src=minix/commands/setup/setup.sh
sed -n '/^setup_copy_attrs()/,/^)/p; /^setup_save_random()/,/^)/p' "$src" > "$work/helpers"
. "$work/helpers"
log=$work/calls
: > "$log"
stat() {
    test "$1" = -f || return 2
    [ "${fail_attr:-}" != "$2" ] || return 1
    case "$2" in
        %Lp) echo "${fixture_mode:-0750}" ;;
        %u) echo "${fixture_uid:-1001}" ;;
        %g) echo "${fixture_gid:-1002}" ;;
        %z) command stat -c %s "$3" ;;
        *) return 2 ;;
    esac
}
chown() { echo "chown $*" >> "$log"; [ "${fail_attr:-}" != chown ]; }
chgrp() { echo "chgrp $*" >> "$log"; [ "${fail_attr:-}" != chgrp ]; }
chmod() {
    case "$2" in
        */.random.dat.*)
            [ "${seed_mode:-}" != chmod-error ] && command chmod "$@" ;;
        *) echo "chmod $*" >> "$log"; [ "${fail_attr:-}" != chmod ] ;;
    esac
}
setup_copy_attrs /source /destination
test "$(cat "$log")" = "$(printf '%s\n' 'chown 1001 /destination' 'chgrp 1002 /destination' 'chmod 0750 /destination')"
for invalid in %Lp %u %g; do
    : > "$log"
    if fail_attr=$invalid setup_copy_attrs /source /destination; then exit 1; fi
    test ! -s "$log"
done
: > "$log"
if fixture_mode='a+r' setup_copy_attrs /source /destination; then exit 1; fi
if fixture_uid='bad' setup_copy_attrs /source /destination; then exit 1; fi
if fixture_gid='-1' setup_copy_attrs /source /destination; then exit 1; fi
test ! -s "$log"
for invalid in chown chgrp chmod; do
    if fail_attr=$invalid setup_copy_attrs /source /destination; then exit 1; fi
done

# Stand-in for /dev/random, allowing exact short-read and I/O-error injection.
# Production helper itself always reads the actual /dev/random.
dd() {
    test "$#" = 4 && test "$1" = if=/dev/random &&
        test "$3" = bs=1024 && test "$4" = count=1 || return 2
    case "${seed_mode:-ready}" in
        short) command dd if=/dev/zero "$2" bs=17 count=1 2>/dev/null ;;
        error) command dd if=/dev/zero "$2" bs=1024 count=1 2>/dev/null; return 1 ;;
        *) command dd if=/dev/zero "$2" bs=1024 count=1 2>/dev/null ;;
    esac
}
mv() {
    [ "${seed_mode:-}" != rename-error ] || return 1
    command mv "$@"
}
seed=$work/adm/random.dat
setup_save_random "$seed"
test "$(wc -c < "$seed")" -eq 1024
test "$(command stat -c %a "$seed")" = 600
printf 'prior complete seed fixture' > "$work/old"
cp "$work/old" "$seed"
for invalid in short error chmod-error rename-error; do
    if seed_mode=$invalid setup_save_random "$seed"; then exit 1; fi
    cmp "$seed" "$work/old"
    test -z "$(find "$work/adm" -name '.random.dat.*' -print)"
done
rm "$seed"
if seed_mode=short setup_save_random "$seed"; then exit 1; fi
test ! -e "$seed"
mkdir "$seed"
if setup_save_random "$seed"; then exit 1; fi
rmdir "$seed"
# Rename replaces a symlink rather than following it and corrupting its target.
ln -s "$work/old" "$seed"
setup_save_random "$seed"
test ! -L "$seed"
test "$(wc -c < "$seed")" -eq 1024
test "$(cat "$work/old")" = 'prior complete seed fixture'
test -z "$(find "$work/adm" -name '.random.dat.*' -print)"
echo 'Setup required configuration and random seed fixtures passed'
