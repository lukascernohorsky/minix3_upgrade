#!/bin/sh
# Exercise production installer mount ownership on a fixture, never a disk.
set -eu
source_file=minix/commands/setup/setup.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed -n '/^setup_mountpoint()/,/^}/p; /^setup_mount_state()/,/^)/p; /^setup_unmount_target()/,/^)/p; /^setup_mount_owned()/,/^}/p; /^setup_unmount_owned()/,/^}/p; /^setup_exit_cleanup()/,/^}/p; /^probe_existing_home()/,/^)/p' "$source_file" |
    sed 's/^setup_mount_state()/fixture_mount_state()/' > "$work/helpers"
. "$work/helpers"

mkdir "$work/mnt"
mount_table=$work/mounts
calls=$work/calls
reset_fixture() {
    printf '%s\n' 'bootramdisk on / type mfs (rw)' '/dev/c0d7p0 on /foreign type mfs (rw)' > "$mount_table"
    : > "$calls"
    setup_owned_root= setup_owned_usr= setup_owned_home=
    unset fixture_mount_failure fixture_busy fixture_probe_status
}
setup_mount_state() { fixture_mount_state "$@" "$mount_table"; }
mount()
{
    case "${1:-}" in
        "")
            if [ -n "${fixture_mounts:-}" ]; then printf '%s\n' "$fixture_mounts"
            else cat "$mount_table"; fi
            return ;;
        -r) shift ;;
    esac
    test "$#" = 2 || return 88
    if [ "$2" != /mnt ] && [ "$2" != /mnt/usr ] && [ "$2" != /mnt/home ]; then
        test "$1" = /dev/c0d0p0s1 && test -d "$2" || return 88
        test "$2" != "$work/mnt" || return 88
        printf '%s\n' "$2" > "$work/probe-path"
        [ "${fixture_probe_status:-0}" = 0 ] || return "$fixture_probe_status"
    fi
    [ "${fixture_mount_failure:-}" != "$2" ] || return 1
    printf '%s on %s type mfs (rw)\n' "$1" "$2" >> "$mount_table"
}
umount()
{
    test "$#" = 1 || return 88
    printf '%s\n' "$1" >> "$calls"
    if [ "${fixture_busy:-}" = "$1" ]; then echo 'umount: Device busy' >&2; return 1; fi
    awk -v device="$1" '$1 != device' "$mount_table" > "$work/new-table" &&
        mv "$work/new-table" "$mount_table"
}
sync() { :; }
sleep() { :; }
reset_fixture

setup_mountpoint "$work/mnt"
setup_mountpoint "$work/new"
test -d "$work/new"
ln -s "$work/mnt" "$work/symlink"
if setup_mountpoint "$work/symlink"; then exit 1; fi
fixture_mounts="none on $work/mnt/usr type mfs"
if setup_mountpoint "$work/mnt"; then exit 1; fi
unset fixture_mounts

if probe_existing_home /dev/c0d0 c0d0p0s1; then exit 1; else test "$?" -eq 1; fi
test ! -e "$work/probe-path"
test -d "$work/mnt"
probe_existing_home '' c0d0p0s1
test ! -e "$(cat "$work/probe-path")"
test -d "$work/mnt"
test "$(cat "$calls")" = /dev/c0d0p0s1
fixture_probe_status=1
if probe_existing_home '' c0d0p0s1; then exit 1; else test "$?" -eq 1; fi
test ! -e "$(cat "$work/probe-path")"
test -d "$work/mnt"
reset_fixture

root=/dev/c0d0p0s0
usr=/dev/c0d0p0s2
home=/dev/c0d0p0s1
foreign=/dev/c0d7p0
assert_clean() {
    test "$(wc -l < "$mount_table")" -eq 2
    grep -q "^$foreign on /foreign " "$mount_table"
}

# Simulate a failure after all three mounts: reverse order, original status,
# and a pre-existing unrelated mount remain untouched.
rc=0
(
    trap 'setup_exit_cleanup "$?"' EXIT
    setup_mount_owned root "$root" || exit 91
    setup_mount_owned usr "$usr" || exit 92
    setup_mount_owned home "$home" || exit 93
    exit 17
) || rc=$?
test "$rc" -eq 17
test "$(cat "$calls")" = "$(printf '%s\n' "$home" "$usr" "$root")"
assert_clean

# Failure during the second mount must only clean up the first one.
reset_fixture
rc=0
(
    trap 'setup_exit_cleanup "$?"' EXIT
    setup_mount_owned root "$root" || exit 91
    fixture_mount_failure=/mnt/usr
    setup_mount_owned usr "$usr" || exit 18
    exit 92
) || rc=$?
test "$rc" -eq 18
test "$(cat "$calls")" = "$root"
assert_clean

# A replaced or remapped mount is not owned. Do not mount/unmount it.
reset_fixture
setup_mount_owned root "$root"
printf '%s\n' "$foreign on /mnt/usr type mfs (rw)" >> "$mount_table"
if setup_mount_owned usr "$usr"; then exit 1; fi
if setup_unmount_owned root; then exit 1; fi
test ! -s "$calls"
reset_fixture
printf '%s\n' "$root on /elsewhere type mfs (rw)" >> "$mount_table"
if setup_mount_owned root "$root"; then exit 1; fi
test ! -s "$calls"

# A permanently busy child is retried finitely, root stays mounted, and
# unrelated filesystems are never removed. The other owned child is cleaned.
reset_fixture
rc=0
(
    trap 'setup_exit_cleanup "$?"' EXIT
    setup_mount_owned root "$root" || exit 91
    setup_mount_owned usr "$usr" || exit 92
    setup_mount_owned home "$home" || exit 93
    fixture_busy=$home
    exit 19
) || rc=$?
test "$rc" -eq 1
test "$(grep -cx "$home" "$calls")" -eq 5
test "$(grep -cx "$usr" "$calls")" -eq 1
if grep -qx "$root" "$calls"; then exit 1; fi
grep -q "^$root on /mnt " "$mount_table"
grep -q "^$home on /mnt/home " "$mount_table"
grep -q "^$foreign on /foreign " "$mount_table"

# Explicit normal teardown clears ownership; the EXIT handler is a no-op.
reset_fixture
(
    trap 'setup_exit_cleanup "$?"' EXIT
    setup_mount_owned root "$root" ro
    setup_mount_owned usr "$usr"
    setup_unmount_owned usr
    setup_unmount_owned root
    exit 0
)
test "$(cat "$calls")" = "$(printf '%s\n' "$usr" "$root")"
assert_clean

# Empty/missing/rootless mount table cannot be treated as an absent mount.
: > "$mount_table"
if setup_mount_owned root "$root"; then exit 1; fi
rm "$mount_table"
if setup_mount_owned root "$root"; then exit 1; fi

echo 'Installer mountpoint and owned cleanup fixtures passed'
