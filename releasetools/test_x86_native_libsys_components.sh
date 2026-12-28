#!/bin/sh
# Compile the complete real libsys NBMake source graph with both optional
# PCI and coverage components. The optional modern host-Clang preflight
# explicitly excludes only the old LLVM-specific GCOV ABI bridge.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
strict_flags="-Wformat -Werror"
preflight=${X86_HOST_CLANG_PREFLIGHT:-no}
case "$preflight" in yes|no) ;; *) echo "Invalid host Clang preflight mode" >&2; exit 2;; esac
if [ "$native_archive" = yes ]; then
    label='actual MINIX Clang'
    test "$preflight" = no
else
    label='host-model GCC'
    if [ "$preflight" = yes ]; then
        "${CC:-cc}" --version > "$work/compiler-version"
        grep -i clang "$work/compiler-version" >/dev/null
        label='host-model Clang preflight'
        strict_flags="-Wformat -Werror=format -Werror=tautological-constant-out-of-range-compare -Werror=pointer-to-int-cast"
    fi
fi
x86_archive_check_input "$headers"
dir=minix/lib/libsys
for bits in 32 64; do
    x86_archive_model
    case "$bits" in
      32) machine=i386; arch=i386; expected=135; expected_positive=135; machdesc='Intel 80386';;
      64) machine=amd64; arch=x86_64; expected=122; expected_positive=122; machdesc='Advanced Micro Devices X86-64';;
    esac
    inc="$headers/ELF$bits"
    MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        MAKECONF=/dev/null USETOOLS=no MKPCI=yes MKCOVERAGE=yes \
        USE_LIVEUPDATE=yes USE_SYSDEBUG=yes MINIX_IPC_PAYLOAD="$MINIX_IPC_PAYLOAD" \
        -V '${SRCS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) {if($i !~ /^[A-Za-z0-9_]+[.]c$/) exit 2; print $i}}' \
        "$work/raw" > "$work/source"
    test "$(wc -l < "$work/source")" -eq "$expected"
    test "$(sort -u "$work/source" | wc -l)" -eq "$expected"
    grep -Fx gcov.c "$work/source" >/dev/null
    grep -Fx pci_init.c "$work/source" >/dev/null
    # The LLVM 3.x GCOV bridge deliberately rejects unknown compiler
    # versions. Preserve its guard and require it in the real target lane.
    test "$(grep -Fxc llvm_gcov.c "$work/source")" -eq 1
    if [ "$preflight" = yes ]; then
        expected_positive=$((expected-1))
    fi
    count=0; blocked=0
    while IFS= read -r name; do
        src=
        for path in "$dir/$name" "$dir/arch/$arch/$name" "$dir/arch/x86/$name" "$dir/arch/i386/$name"; do
            if [ -f "$path" ]; then src=$path; break; fi
        done
        test -n "$src" || { echo "Missing real source: $name" >&2; exit 1; }
        if [ "$preflight" = yes ] && [ "$name" = llvm_gcov.c ]; then
            echo "NOT TESTED: modern host Clang ELF$bits llvm_gcov.c (LLVM 3.x ABI; actual MINIX Clang required)"
            blocked=$((blocked+1))
            continue
        fi
        obj="$work/${name%.c}-$bits.o"
        if x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM \
            -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -DUSE_COVERAGE -DUSE_LIVEUPDATE -DUSE_SYSDEBUG \
            -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
            -std=gnu99 $strict_flags -Iminix -Ilib/libc/include -I"$dir" \
            -c "$src" -o "$obj" > "$work/compile" 2>&1; then
            "${READELF:-readelf}" -h "$obj" > "$work/elf"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
            grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
            grep -F "$machdesc" "$work/elf" >/dev/null
            count=$((count+1))
        else
            cat "$work/compile" >&2; exit 1
        fi
    done < "$work/source"
    test "$count" -eq "$expected_positive"
    test "$blocked" -eq "$((expected-expected_positive))"
    if [ "$preflight" = yes ]; then
        echo "PASS: $label ELF$bits actual libsys $count/$expected production objects; $blocked explicitly version-gated source reserved for actual MINIX Clang"
    else
        echo "PASS: $label ELF$bits actual libsys $count/$expected production objects; $blocked named native dependencies"
    fi
done
