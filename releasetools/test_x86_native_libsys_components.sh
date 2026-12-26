#!/bin/sh
# Compile the complete real libsys NBMake source graph with both optional
# PCI and coverage components. Explicitly identify unresolved native ABI.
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
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
x86_archive_check_input "$headers"
dir=minix/lib/libsys
for bits in 32 64; do
    x86_archive_model
    case "$bits" in
      32) machine=i386; arch=i386; expected=135; expected_positive=135; machdesc='Intel 80386';;
      64) machine=amd64; arch=x86_64; expected=117; expected_positive=115; machdesc='Advanced Micro Devices X86-64';;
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
    count=0; blocked=0
    while IFS= read -r name; do
        src=
        for path in "$dir/$name" "$dir/arch/$arch/$name" "$dir/arch/x86/$name"; do
            if [ -f "$path" ]; then src=$path; break; fi
        done
        test -n "$src" || { echo "Missing real source: $name" >&2; exit 1; }
        obj="$work/${name%.c}-$bits.o"
        if x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM \
            -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -DUSE_COVERAGE -DUSE_LIVEUPDATE -DUSE_SYSDEBUG \
            -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
            -std=gnu99 -Wformat -Werror -Iminix -Ilib/libc/include -I"$dir" \
            -c "$src" -o "$obj" > "$work/compile" 2>&1; then
            if [ "$bits" = 64 ] && { [ "$name" = sef_st.c ] || [ "$name" = sys_vmctl.c ]; }; then
                echo "Native prerequisite changed: $name; review source graph" >&2; exit 1
            fi
            "${READELF:-readelf}" -h "$obj" > "$work/elf"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
            grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
            grep -F "$machdesc" "$work/elf" >/dev/null
            count=$((count+1))
        else
            [ "$bits" = 64 ] || { cat "$work/compile" >&2; exit 1; }
            case "$name" in
              sef_st.c) grep -F 'machine/archtypes.h' "$work/compile" >/dev/null || { cat "$work/compile" >&2; exit 1; };;
              sys_vmctl.c) grep -Ei 'pointer.*integer|integer.*pointer|pointer-to-int-cast' "$work/compile" >/dev/null || { cat "$work/compile" >&2; exit 1; };;
              *) cat "$work/compile" >&2; exit 1;;
            esac
            cat "$work/compile"
            echo "BLOCKED: ELF64 actual libsys $name awaits native kernel ABI"
            blocked=$((blocked+1))
        fi
    done < "$work/source"
    test "$count" -eq "$expected_positive"
    test "$blocked" -eq "$((expected-expected_positive))"
    echo "PASS: $label ELF$bits actual libsys $count/$expected production objects; $blocked named native dependencies"
done
