#!/bin/sh
# Compile-only regression for the inherited public ioctl macro values.
# No target execution, device access, actual ioctl or kernel behavior.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
x86_archive_mode
x86_archive_check_input "$headers"
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    cmp "$inc/sys/ioctl.h" "$root/sys/sys/ioctl.h"
    for scenario in umbrella bsd-first minix-first mixed-a mixed-b umbrella-after direct-bsd direct-minix; do
        case "$scenario" in
          umbrella) includes='sys/ioctl.h'; disk=minix; file=minix;;
          bsd-first) includes='sys/dkio.h sys/filio.h sys/ioctl.h'; disk=minix; file=minix;;
          minix-first) includes='sys/ioc_disk.h sys/ioc_file.h sys/ioctl.h'; disk=bsd; file=bsd;;
          mixed-a) includes='sys/dkio.h sys/ioc_file.h sys/ioctl.h'; disk=minix; file=bsd;;
          mixed-b) includes='sys/ioc_disk.h sys/filio.h sys/ioctl.h'; disk=bsd; file=minix;;
          umbrella-after) includes='sys/ioctl.h sys/ioc_disk.h sys/dkio.h sys/ioc_file.h sys/filio.h'; disk=minix; file=minix;;
          direct-bsd) includes='sys/dkio.h sys/filio.h'; disk=bsd; file=bsd;;
          direct-minix) includes='sys/ioc_disk.h sys/ioc_file.h'; disk=minix; file=minix;;
        esac
        case "$disk" in minix) d="_IO('d', 5)";; bsd) d="_IOW('d', 112, int)";; esac
        case "$file" in minix) f="_IOR('f', 1, int)";; bsd) f="_IOR('f', 127, int)";; esac
        {
            printf '#include <sys/types.h>\n'
            for header in $includes; do printf '#include <%s>\n' "$header"; done
            printf '_Static_assert(DIOCEJECT == %s, "inherited disk request");\n' "$d"
            printf '_Static_assert(FIONREAD == %s, "inherited file request");\n' "$f"
        } > "$work/client.c"
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
            "-I$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
            -std=gnu99 -Wall -Wextra -Werror -fsyntax-only "$work/client.c"
    done
    echo "PASS: ELF$bits eight inherited ioctl header orders preserve request values (strict compile-only)"
done
