#!/bin/sh
# Compile the normal production Makefile object recipes for both x86
# data models. No target execution, device or installation access.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
. releasetools/x86-native-archive-tools.sh
sh releasetools/test_pax_native_compat.sh
x86_archive_mode
test "$native_archive" = no
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; desc='Intel 80386';;
      64) machine=amd64; arch=x86_64; desc='Advanced Micro Devices X86-64';;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"
    grep -Fxq "#define MINIX_IPC_CONFIG_PAYLOAD_BYTES $MINIX_IPC_PAYLOAD" "$inc/minix/ipc_abi_config.h"
    # Both ordinary header inclusion orders retain the established MINIX tape ABI.
    for order in ioctl-first mtio-first; do
        case "$order" in
            ioctl-first) printf "\043include <sys/types.h>\n# include <sys/ioctl.h>\n# include <sys/mtio.h>\n";;
            mtio-first) printf "\043include <sys/types.h>\n# include <sys/mtio.h>\n# include <sys/ioctl.h>\n";;
        esac > "$work/tape.c"
        cat >> "$work/tape.c" <<'C'
_Static_assert(MTIOCTOP == _IOW('M',1,struct mtop), "MINIX tape ABI");
_Static_assert(MTIOCGET == _IOR('M',2,struct mtget), "MINIX tape ABI");
C
        "$model_cc" $model_flags -D__NetBSD__ -D__minix -D_MINIX -D_NETBSD_SOURCE \
            -nostdinc -I"$inc" -isystem "$builtin" -std=gnu99 -Wall -Werror \
            -c "$work/tape.c" -o "$work/tape-$bits-$order.o"
    done
    for app in devsize partition repartition gptsetup cdprobe mkfs_mfs dd cmp stat cp ln pax gzip; do
        component=minix/commands/$app
        prog=$app
        bindir=/usr/bin
        source=$app.c
        component_flags=
        case "$app" in
            pax) component=bin/pax; bindir=/bin; source="ar_io.c ar_subs.c buf_subs.c file_subs.c ftree.c gen_subs.c getoldopt.c options.c pat_rep.c pax.c sel_subs.c tables.c tar.c tty_subs.c getid.c spec.c misc.c pack_dev.c cpio.c";;
            cp) component=bin/cp; bindir=/bin; source="cp.c utils.c";;
            ln) component=bin/ln; bindir=/bin;;
            dd) component=bin/dd; bindir=/bin; source="args.c conv.c dd.c misc.c position.c conv_tab.c dd_hostops.c";;
            cmp) component=usr.bin/cmp; source="cmp.c misc.c regular.c special.c";;
            cdprobe) source="cdprobe.c gpt.c";;
            stat) component=usr.bin/stat;;
            gzip) component=usr.bin/gzip
                component_flags="-I$root/common/dist/zlib -I$root/external/bsd/bzip2/dist -I$root/external/public-domain/xz/dist/src/liblzma/api";;
        esac
        if [ "$app" = mkfs_mfs ]; then
            component=minix/usr.sbin/mkfs.mfs/v3
            prog=mkfs.mfsv3
            bindir=/usr/sbin
            source=mkfs.c
        fi
        obj="$work/$bits-$app"
        mkdir "$obj"
        build()
        {
            MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
                CPPFLAGS="-nostdinc -I$inc -isystem $builtin -I$root/minix -I$root/$component -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_FORTIFY_SOURCE=2 $component_flags" \
                CFLAGS="-fno-builtin -fno-common -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -Wformat=2 -Werror -O2" \
                "$nbmake" -m "$root/share/mk" -C "$root/$component" \
                MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
                _SRC_TOP_OBJ_="$obj" MAKECONF=/dev/null USETOOLS=no MKUNPRIVED=yes \
                MINIX_IPC_PAYLOAD="$MINIX_IPC_PAYLOAD" \
                CC="$model_cc $model_flags" ACTIVE_CC=gcc "$@"
        }
        test "$(build -V '${PROG}')" = "$prog"
        test "$(build -V '${BINDIR}')" = "$bindir"
        test "$(build -V '${SRCS}')" = "$source"
        if [ "$app" = gzip ]; then
            test "$(build -V '${LDADD}')" = '-lz -lbz2 -llzma'
        fi
        if [ "$app" = stat ]; then
            test "$(build -V '${LINKS}')" = "/usr/bin/stat /usr/bin/readlink"
        fi
        if [ "$app" = mkfs_mfs ]; then
            test "$(build -V '${SYMLINKS}')" = '/usr/sbin/mkfs.mfsv3 /usr/sbin/newfs_mfs /usr/sbin/mkfs.mfsv3 /sbin/mkfs.mfs'
        fi
        for unit in $source; do
            object=${unit%.c}.o
            if ! build "$object" > "$work/compile.log" 2>&1; then cat "$work/compile.log"; exit 1; fi
            "${READELF:-readelf}" -hW "$obj/$object" > "$work/elf"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
            grep -Eq "Machine:[[:space:]]+$desc" "$work/elf"
            grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
        done
    done
    # Compile the ordinary file mmap acceptance program against each
    # actual target header model; execution remains a separate guest gate.
    "$model_cc" $model_flags -D__NetBSD__ -D__minix -D_MINIX -D_NETBSD_SOURCE \
        -fno-builtin -nostdinc -I"$inc" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
        -c "$root/releasetools/test_amd64_file_mmap.c" -o "$work/file-mmap-$bits.o"
    "${READELF:-readelf}" -hW "$work/file-mmap-$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    grep -Eq "Machine:[[:space:]]+$desc" "$work/elf"
    printf '%s\n' "PASS: native file mmap contract compiled ELF$bits IPC$MINIX_IPC_PAYLOAD (not executed)"
    printf '%s\n' "PASS: production NBMake ELF$bits IPC$MINIX_IPC_PAYLOAD thirteen installer programs, actual objects and install paths"
done
