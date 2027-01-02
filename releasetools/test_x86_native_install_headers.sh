#!/bin/sh
# Use production includes/install recipes to stage shared public headers.
# This is a partial sysroot, not the complete release or an IPC test.
set -eu
[ "$#" -eq 1 ] || [ "$#" -eq 2 ] || {
    echo "usage: $0 NBMAKE [--host-check]" >&2; exit 2
}
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$#" -eq 2 ]; then
    [ "$2" = --host-check ] && [ "$native_archive" = no ] || exit 2
    label='host-model GCC'
else
    [ "$native_archive" = yes ] || exit 2
    label='actual MINIX Clang'
fi
# Host install tools are used only inside a fresh disposable DESTDIR.
# GNU stat lacks the BSD -qf %Y form; readlink is the equivalent operation
# for a symlink. Do not ignore its actual failure or synthesize a target.
cat > "$work/stat-link" <<'STAT'
#!/bin/sh
[ "$#" -eq 3 ] && [ "$1" = -qf ] && [ "$2" = %Y ] || exit 2
exec readlink "$3"
STAT
chmod +x "$work/stat-link"
owner=$(id -un); group=$(id -gn)
export_dir=${X86_HEADERS_EXPORT_DIR:-}
if [ -n "$export_dir" ]; then mkdir "$export_dir"; export_dir=$(cd "$export_dir" && pwd -P); fi
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386';;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64';;
    esac
    x86_archive_model
    dest="$work/dest$bits"; obj="$work/obj$bits"
    mkdir -p "$obj" "$dest/usr/include"
    inc="$dest/usr/include"
    # Directories normally created by do-distrib-dirs; private to this stage.
    for dir in arpa protocols rpcsvc ssp prop ppath readline; do mkdir "$inc/$dir"; done
    makeinc()
    {
        directory=$1; shift
        MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$directory" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" DESTDIR="$dest" MAKECONF=/dev/null USETOOLS=no \
            MKUNPRIVED=no BINOWN="$owner" BINGRP="$group" \
            INSTALL_FILE=install "INSTALL_DIR=install -d" "INSTALL_SYMLINK=ln -s" \
            TOOL_STAT="$work/stat-link" "$@"
    }
    # The leaf recipes install the actual header contents and public links.
    # The include root also recursively invokes the MINIX and common trees.
    for pass in first repeat; do
        logfile="$work/install.$bits.$pass.log"; : > "$logfile"
        for dir in "sys/arch/$machine/include" sys/arch/x86/include sys/sys; do
            makeinc "$dir" includes >> "$logfile" 2>&1 || { cat "$logfile"; exit 1; }
        done
        makeinc sys/arch incinstall >> "$logfile" 2>&1 || { cat "$logfile"; exit 1; }
        makeinc sys/dev includes >> "$logfile" 2>&1 || { cat "$logfile"; exit 1; }
        makeinc sys/uvm includes >> "$logfile" 2>&1 || { cat "$logfile"; exit 1; }
        for dir in lib/libterminfo lib/libcurses lib/libedit lib/libform lib/libmenu lib/libpci minix/lib/libexec; do
            makeinc "$dir" includes >> "$logfile" 2>&1 || { cat "$logfile"; exit 1; }
        done
        makeinc include includes >> "$logfile" 2>&1 || { cat "$logfile"; exit 1; }
    done

    # Full release checkflist also requires these MI public headers in
    # minix-comp. Verify the actual installed manifest before reporting
    # the partial SDK as qualified.
    makeinc minix/include/minix -V '${INCS}' > "$work/minix-inc"
    awk '{for(i=1;i<=NF;i++) print "./usr/include/minix/" $i}' "$work/minix-inc" > "$work/expected-set"
    makeinc minix/lib/libexec -V '${INCS}' > "$work/exec-inc"
    test "$(cat "$work/exec-inc")" = libexec.h
    test "$(makeinc lib/libpci -V '${INCS}')" = pci.h
    awk '$1=="./usr/include/pci.h" {n++; if($2!="comp-c-include") bad=1} END{exit bad || n!=1}' "$root/distrib/sets/lists/comp/mi"
    printf '%s\n' ./usr/include/libexec.h >> "$work/expected-set"
    awk 'NR==FNR {needed[$1]=1; next}
         $1 in needed {if ($2=="minix-comp" && NF==2) seen[$1]++; else bad=1}
         END {for (path in needed) if (seen[path]!=1) {
             print "Missing or duplicate MINIX release-set header: " path > "/dev/stderr"; bad=1
         } exit bad}' "$work/expected-set" "$root/distrib/sets/lists/minix-comp/mi"
    if [ "$bits" = 64 ]; then
        makeinc minix/include/arch/x86_64/include -V '${INCS}' > "$work/amd64-inc"
        { awk '{for(i=1;i<=NF;i++) print "./usr/include/amd64/" $i}' "$work/amd64-inc";
          printf "%s\n" ./usr/include/x86/minix_interrupt.h; } | sort > "$work/expected-md"
        awk '$1 !~ /^#/ && NF {if ($2!="minix-comp" || NF!=2) bad=1; print $1} END{exit bad}' \
            "$root/distrib/sets/lists/minix-comp/md.amd64" > "$work/raw"
        sort "$work/raw" > "$work/actual-md"
        cmp "$work/expected-md" "$work/actual-md"
    fi
    awk '$1=="./usr/include/x86/minix_interrupt.h" {n++; if($2!="minix-comp" || NF!=2) bad=1} END{exit bad || n!=1}' "$root/distrib/sets/lists/minix-comp/md.$machine"
    echo "PASS: ELF$bits actual MINIX public header manifest covered exactly once by minix-comp set"

    # Assert every file against the actual evaluated leaf manifests, not a
    # hand-selected header sample or assumed total. No source include fallback.
    : > "$work/files"; : > "$work/links"
    for dir in "sys/arch/$machine/include" sys/arch/x86/include sys/sys sys/dev sys/dev/i2c sys/dev/pci sys/uvm include \
        lib/libterminfo lib/libcurses lib/libedit lib/libedit/readline lib/libform lib/libmenu lib/libpci minix/lib/libexec \
        minix/include "minix/include/arch/$arch/include" minix/include/ddekit \
        minix/include/ddekit/minix minix/include/libdde minix/include/minix \
        minix/include/net minix/include/net/gen minix/include/sys \
        common/include/prop common/include/ppath; do
        destination=$(makeinc "$dir" -V '${INCSDIR}')
        case "$destination" in /usr/include|/usr/include/*) ;; *) exit 1;; esac
        makeinc "$dir" -V '${INCS}' > "$work/raw"
        for file in $(cat "$work/raw"); do
            target="$destination/$file"
            test -f "$dest$target" && test ! -L "$dest$target"
            source="$root/$dir/$file"
            if [ "$dir/$file" = minix/include/minix/ipc_abi_config.h ]; then
                profile=legacy
                [ "$bits" = 32 ] || profile=amd64-$MINIX_IPC_PAYLOAD
                source="$root/$dir/ipc_abi/$profile/minix/$file"
            fi
            cmp "$source" "$dest$target"
            printf '%s\n' "$target" >> "$work/files"
        done
    done
    for dir in sys/sys sys/arch lib/libedit/readline; do
        makeinc "$dir" -V '${INCSYMLINKS}' > "$work/raw"
        set -- $(cat "$work/raw")
        while [ "$#" -gt 0 ]; do
            [ "$#" -ge 2 ] || exit 1
            source=$1; target=$2; shift 2
            case "$target" in /usr/include/*) ;; *) exit 1;; esac
            test -L "$dest$target"
            test "$(readlink "$dest$target")" = "$source"
            # soundcard.h is outside this staged subset. Its
            # inherited alias is recorded, not claimed as a complete header.
            case "$target" in /usr/include/sys/soundcard.h) ;; *)
                test -e "$dest$target";;
            esac
            printf '%s\n' "$target" >> "$work/links"
        done
    done
    for kind in files links; do
        case "$kind" in files) type=f;; links) type=l;; esac
        sort -u "$work/$kind" > "$work/expected"
        (cd "$dest"; find usr/include -type "$type" -print) > "$work/raw"
        sed 's@^@/@' "$work/raw" | sort > "$work/actual"
        cmp "$work/expected" "$work/actual"
        printf 'ELF%s installed %s: %s\n' "$bits" "$kind" "$(wc -l < "$work/actual" | tr -d ' ')"
    done
    cat > "$work/client.c" <<'CLIENT'
#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>
#include <sys/sysctl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <locale.h>
#include <machine/archconst.h>
#include <machine/memory.h>
#include <machine/ipcconst.h>
#include <minix/ipcconst.h>
#include <sys/exec_elf.h>
#include <machine/elf.h>
#include <minix/type.h>
#include <minix/const.h>
#include <libexec.h>
_Static_assert(IO_MEMORY_BEGIN == 0 && IO_MEMORY_END == 0xffff, "physical I/O landmarks");
_Static_assert(BASE_MEM_END + 1 == UPPER_MEM_BEGIN, "PC low memory landmarks");
_Static_assert(UPPER_MEM_END + 1 == EXTENDED_MEM_BEGIN, "PC extended memory start");
_Static_assert(UMA_COLOR_TEXT_BEGIN == 0xb8000, "legacy color text address");
#if EXPECTED_WIDTH == 8
_Static_assert(KERVEC_INTR == 0xf0 && IPCVEC_INTR == 0xf1, "AMD64 native trap vectors");
#ifdef EXTENDED_MEM_END
#error AMD64 physical ceiling must not be copied from i386
#endif
#if defined(KERVEC_UM) || defined(IPCVEC_UM)
#error AMD64 user-mapped alternate trap vectors are not implemented
#endif
#else
_Static_assert(KERVEC_INTR == 32 && IPCVEC_INTR == 33, "i386 trap vectors unchanged");
_Static_assert(KERVEC_UM == 34 && IPCVEC_UM == 35, "i386 user-mapped vectors unchanged");
_Static_assert(EXTENDED_MEM_END == 0xffffffffU, "i386 physical ceiling unchanged");
#endif
_Static_assert(sizeof(void *) == EXPECTED_WIDTH, "pointer");
_Static_assert(sizeof(size_t) == EXPECTED_WIDTH, "size_t");
_Static_assert(sizeof(uintptr_t) == EXPECTED_WIDTH, "uintptr_t");
_Static_assert(sizeof(off_t) == 8, "off_t");
_Static_assert(ELF_TARG_DATA == ELFDATA2LSB, "native ELF byte order");
_Static_assert(ELF_TARG_VER == EV_CURRENT, "native ELF version");
#if EXPECTED_WIDTH == 8
_Static_assert(ELF_TARG_CLASS == ELFCLASS64, "native ELF64 format");
_Static_assert(ELF_TARG_MACH == ELF64_MACHDEP_ID && ELF_TARG_MACH == EM_X86_64, "native AMD64 machine");
#else
_Static_assert(ELF_TARG_CLASS == ELFCLASS32, "native ELF32 format");
_Static_assert(ELF_TARG_MACH == ELF32_MACHDEP_ID && ELF_TARG_MACH == EM_386, "native i386 machine");
#endif
_Static_assert(sizeof(((struct exec_info *)0)->pc) == EXPECTED_WIDTH, "exec pc");
_Static_assert(sizeof(((struct exec_info *)0)->load_base) == EXPECTED_WIDTH, "exec load base");
size_t ordinary_copy(char *out, const char *in, size_t size);
size_t ordinary_copy(char *out, const char *in, size_t size)
{
    return strlcpy(out, in, size);
}
CLIENT
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        "-DEXPECTED_WIDTH=$((bits/8))" -nostdinc "-I$inc" -isystem "$builtin" \
        -std=gnu99 -Wall -Wextra -Werror -fno-builtin \
        -c "$work/client.c" -o "$work/client.$bits.o"
    "${READELF:-readelf}" -h "$work/client.$bits.o" > "$work/elf"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if($0!=mach) bad=1}
        /Type:/ {types++; if($2!="REL") bad=1}
        END{exit bad || classes!=1 || machines!=1 || types!=1}
    ' "$work/elf"
    "${NM:-nm}" -u -P "$work/client.$bits.o" > "$work/imports"
    awk '$1=="strlcpy" && $2=="U"{ok=1} END{exit !ok}' "$work/imports"
    if [ -n "$export_dir" ]; then
        mv "$inc" "$export_dir/ELF$bits"
        test ! -e "$inc"
    fi
    echo "PASS: ELF$bits installed native architecture IPC vectors and PC memory landmarks"
    echo "PASS: ELF$bits actual installed machine ELF format matches target class, machine, byte order and version"
    echo "PASS: $label ELF$bits ordinary client from actual installed public header subset (no source fallback)"
done
if [ -n "$export_dir" ] && [ "$native_archive" = yes ]; then
    x86_archive_identity > "$export_dir/native-toolchain"
fi
