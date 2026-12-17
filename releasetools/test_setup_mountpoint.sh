#!/bin/sh
# Exercise the real installer helpers on a writable fixture, never on a disk.
set -eu
source_file=minix/commands/setup/setup.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed -n '/^setup_mountpoint()/,/^}/p; /^probe_existing_home()/,/^)/p' "$source_file" > "$work/helpers"
. "$work/helpers"

mkdir "$work/mnt"
mount()
{
    case "${1:-}" in
        "") printf '%s\n' "${fixture_mounts:-none on / type mfs}" ;;
        -r)
            test "$2" = /dev/c0d0p0s1 && test -d "$3"
            test "$3" != "$work/mnt"
            printf '%s\n' "$3" > "$work/probe-path"
            return "${fixture_probe_status:-0}" ;;
        *) return 88 ;;
    esac
}
umount() { test "$1" = /dev/c0d0p0s1; }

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

fixture_probe_status=1
if probe_existing_home '' c0d0p0s1; then exit 1; else test "$?" -eq 1; fi
test ! -e "$(cat "$work/probe-path")"
test -d "$work/mnt"
echo 'Installer mountpoint fixtures passed'
