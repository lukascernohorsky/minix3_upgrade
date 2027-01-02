#!/bin/sh
# Real prototype producer, MFS formatter and independent image checker
# on ordinary synthetic file contents. No claim about native executable
# bytes or guest execution; the runcom builder validates those separately.
set -eu
[ "$#" -eq 1 ] || exit 2
mkfs=$1
case "$mkfs" in /*) ;; *) exit 2;; esac
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
# Extract only the real prototype construction, not account/tool builds.
awk '
  /^    printf .boot/ {p=1;n++}
  p && /^    "\$work\/mkfs.mfs" -T/ {p=0;end++}
  p {print}
  END {if(n!=1 || end!=1)exit 1}
' "$root/releasetools/build_amd64_qualification_ramdisk.sh" > "$work/prototype.sh"
"${CC:-cc}" -std=c17 -O2 -Wall -Wextra -Werror "$root/releasetools/test_amd64_qualification_mfs.c" -o "$work/check"
for profile in yes installer storage; do
    mkdir "$work/$profile"
    (
        cd "$work/$profile"
        fixture_mode=$profile
        storage_names=
        if [ "$profile" = storage ]; then
            fixture_mode=storage
            storage_names="acpi ahci devman pci"
        fi
        userland=ordinary; hashfile=ordinary; archive_tools=ordinary
        if [ "$profile" = storage ]; then archive_tools=; fi
        startup_bin="date cat mkdir rm mv chmod hostname sync ps printroot ramdisk mount umount readclock"
        startup_usr="id uname fmt cut wc"
        startup_sbin="sysctl fsck fsck_mfs minix-service devmand"
        startup_rc=yes
        services="rs vm pm sched vfs ds tty memory mib pfs readclock.drv"
        set -- imgrd.mfs mfs.elf marker sh.elf init.elf getty.elf ttys gettytab rc rc.subr rc.conf rc.minix defaults_rc.conf rc.d_minixrc
        extras="rcorder.elf login.elf sleep.elf sysenv.elf expr.elf stty.elf passwd master.passwd pwd.db spwd.db group nsswitch.conf shells"
        for app in $startup_bin $startup_usr $startup_sbin; do extras="$extras $app.elf"; done
        extras="$extras rc.d_DISKS fstab mtab system.conf usb_hub.cfg usb_storage.cfg block singlechar"
        for app in $services; do extras="$extras $app.elf"; done
        case "$fixture_mode" in
            yes) extras="$extras gzip.elf pax.elf archiveqa.sh";;
            installer) extras="$extras mkfs_mfs.elf cmp.elf installerqa.sh install-reference.mfs file_mmap_probe.elf";;
        esac
        for app in $storage_names; do extras="$extras $app.elf"; done
        set -- "$@" $extras
        # Same fixed metadata/directory/reserve accounting as the builder;
        # each ordinary fixture input below occupies exactly one block.
        metadata=51
        if [ "$profile" = storage ]; then metadata=42; fi
        blocks=$((metadata+$#-1)); inodes=128
        for file in mfs.elf marker sh.elf init.elf getty.elf ttys gettytab rc rc.subr rc.conf rc.minix defaults_rc.conf rc.d_minixrc $extras; do
            printf 'private layout fixture: %s\n' "$file" > "$file"
        done
        : > empty
        . "$work/prototype.sh"
        "$mkfs" -T 1700000000 -B 4096 imgrd.mfs proto >/dev/null 2>mkfs.log || { cat mkfs.log >&2; exit 1; }
        "$work/check" "$@"
        if [ "$profile" = storage ]; then
            for app in $storage_names; do
                grep -Fq "  $app ---755 0 0 $app.elf" proto
                cp "$app.elf" saved
                printf 'other ordinary input\n' > "$app.elf"
                if "$work/check" "$@" >/dev/null 2>&1; then exit 1; fi
                mv saved "$app.elf"
            done
        else
            if grep -Eq '^  (acpi|ahci|devman|pci) ---755 ' proto; then exit 1; fi
        fi
        case "$fixture_mode" in
            yes)
                grep -Fq '  gzip ---755 0 0 gzip.elf' proto
                grep -Fq '  pax ---755 0 0 pax.elf' proto
                if grep -Eq 'mkfs_mfs|reference.mfs|installerqa.sh|file_mmap' proto; then exit 1; fi;;
            installer)
                grep -Fq '  mkfs_mfs ---755 0 0 mkfs_mfs.elf' proto
                grep -Fq '  reference.mfs ---644 0 0 install-reference.mfs' proto
                grep -Fq '  file_mmap ---755 0 0 file_mmap_probe.elf' proto
                if grep -Eq 'gzip.elf|pax.elf|archiveqa.sh' proto; then exit 1; fi;;
        esac
    )
done
echo 'PASS: actual split MFS prototype producer and checker, archive/installer retain 24 free blocks, separate storage retains ordinary 16 and exact inventory'
