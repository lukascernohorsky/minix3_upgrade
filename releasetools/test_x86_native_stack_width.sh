#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
x86_archive_check_input "$headers"
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    compile()
    {
        x86_archive_compile -D__NetBSD__ -D_MINIX -nostdinc -I"$inc" \
            -isystem "$builtin" -Ilib/libc/include -ffreestanding -fno-builtin \
            -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -Wformat -Werror "$@"
    }
    compile -c minix/lib/libc/sys/stack_utils.c -o "$work/stack.$bits.o"
    compile -c minix/lib/libc/sys/execve.c -o "$work/execve.$bits.o"
    compile -c releasetools/test_x86_native_stack_width.c -o "$work/client.$bits.o"
    for obj in stack execve client; do
        "${READELF:-readelf}" -h "$work/$obj.$bits.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    done
    echo "PASS: $label ELF$bits actual stack construction and execve callers use installed full-width interface"
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/stack.64.o" "$work/client.64.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 actual high stack, argc/argv/envp, ps_strings, aux area and 16-byte alignment'
    for mutant in narrow argc; do
        case "$mutant" in
            narrow) sed 's/*vsp = minix_get_user_sp() - stack_size;/*vsp = (uint32_t)(minix_get_user_sp() - stack_size);/' minix/lib/libc/sys/stack_utils.c > "$work/$mutant.c";;
            argc) sed 's/*vsp + STACK_ARGC_BYTES/*vsp + sizeof(int)/' minix/lib/libc/sys/stack_utils.c > "$work/$mutant.c";;
        esac
        cmp -s "$work/$mutant.c" minix/lib/libc/sys/stack_utils.c && exit 1
        compile -c "$work/$mutant.c" -o "$work/$mutant.o"
        "${CC:-cc}" -m64 -no-pie "$work/$mutant.o" "$work/client.64.o" -o "$work/$mutant"
        rc=0; "$work/$mutant" || rc=$?
        test "$rc" -gt 0 && test "$rc" -lt 126
        echo "PASS: actual stack fixture rejects disposable $mutant regression"
    done
fi
if [ "$native_archive" = no ]; then
    # The host-model i386 test needs no 32-bit host libc/toolchain runtime.
    # Only ordinary memory/string functions and process exit are provided.
    bits=32
    x86_archive_model
    inc="$headers/ELF32"
    cat > "$work/host32.c" <<'C'
#include <stddef.h>
#include <string.h>
size_t strlen(const char *s) { size_t n=0; while (s[n]) ++n; return n; }
int strcmp(const char *a,const char *b) {
    while (*a && *a==*b) { ++a; ++b; }
    return (unsigned char)*a-(unsigned char)*b;
}
void *memcpy(void *v,const void *s,size_t n) {
    unsigned char *d=v; const unsigned char *p=s;
    for (size_t i=0;i<n;++i) d[i]=p[i]; return v;
}
void *memset(void *v,int c,size_t n) {
    unsigned char *d=v;
    for (size_t i=0;i<n;++i) d[i]=(unsigned char)c; return v;
}
C
    cat > "$work/start.S" <<'S'
.text
.globl _start
_start:
    call main
    movl %eax,%ebx
    movl $1,%eax
    int $0x80
.section .note.GNU-stack,"",@progbits
S
    compile -c "$work/host32.c" -o "$work/host32.o"
    "${CC:-cc}" -m32 -c "$work/start.S" -o "$work/start.o"
    "$target_ld" -m elf_i386 -e _start "$work/start.o" "$work/host32.o" \
        "$work/stack.32.o" "$work/client.32.o" -o "$work/client32"
    "${NM:-nm}" -u "$work/client32" > "$work/client32.imports"
    test ! -s "$work/client32.imports"
    "${READELF:-readelf}" -h "$work/client32" > "$work/elf32"
    grep -Eq 'Class:[[:space:]]+ELF32' "$work/elf32"
    if [ "${X86_EXECUTE_HOST_ELF32:-no}" = yes ]; then
        "$work/client32"
        echo 'PASS: host-ABI ELF32 actual high-bit stack and historical pointer-width frame layout'
    else
        echo 'PASS: host-model ELF32 closed stack fixture link; no target execution'
    fi
fi
