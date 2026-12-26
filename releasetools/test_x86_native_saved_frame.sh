#!/bin/sh
# Real AMD64 software-save ordering and hardware-frame representation.
# Privileged entry/IRET code is assembled and inspected, never executed.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
x86_archive_check_input "$headers"
bits=64
x86_archive_model
inc="$headers/ELF64"
x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -nostdinc -I"$inc" -isystem "$builtin" -Werror \
    -c minix/kernel/arch/x86_64/experimental/native_user_frame.S -o "$work/entry.o"
"${READELF:-readelf}" -h "$work/entry.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
"${NM:-nm}" -u "$work/entry.o" > "$work/undefined"
awk '{print $NF}' "$work/undefined" | sort > "$work/imports"
printf '%s\n' minix_amd64_dispatch_user_frame minix_amd64_return_checked_frame > "$work/expected"
cmp "$work/imports" "$work/expected"
# The experimental entry remains deliberately unlinked: no dummy dispatch
# or validated-return implementation is supplied to make this proof pass.
cat > "$work/fixture.S" <<'ASM'
#define __ASSEMBLY__ 1
#include <machine/stackframe.h>
#include "native_frame_asm.h"
.text
.globl frame_roundtrip
.type frame_roundtrip,@function
frame_roundtrip:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    pushq %rdi
    /* Ordinary host stack fixture, not an actual interrupt. */
    pushq $0x23
    movabsq $0x200000456, %rax
    pushq %rax
    pushq $0x202
    pushq $0x1b
    movabsq $0x100000123, %rax
    pushq %rax
    movabsq $0x100000001, %rax
    movabsq $0x100000002, %rcx
    movabsq $0x100000003, %rdx
    movabsq $0x100000004, %rbx
    movabsq $0x100000005, %rbp
    movabsq $0x100000006, %rsi
    movabsq $0x100000007, %rdi
    movabsq $0x100000008, %r8
    movabsq $0x100000009, %r9
    movabsq $0x10000000a, %r10
    movabsq $0x10000000b, %r11
    movabsq $0x10000000c, %r12
    movabsq $0x10000000d, %r13
    movabsq $0x10000000e, %r14
    movabsq $0x10000000f, %r15
    MINIX_AMD64_PUSH_GPRS
    movq AMD64_FRAME_BYTES(%rsp), %rdi
    movq %rsp, %rsi
    movq $(AMD64_FRAME_BYTES/8), %rcx
    cld
    rep movsq
    MINIX_AMD64_POP_GPRS
    cmpq .Lvalues+0(%rip), %rax
    jne .Lbad
    cmpq .Lvalues+8(%rip), %rcx
    jne .Lbad
    cmpq .Lvalues+16(%rip), %rdx
    jne .Lbad
    cmpq .Lvalues+24(%rip), %rbx
    jne .Lbad
    cmpq .Lvalues+32(%rip), %rbp
    jne .Lbad
    cmpq .Lvalues+40(%rip), %rsi
    jne .Lbad
    cmpq .Lvalues+48(%rip), %rdi
    jne .Lbad
    cmpq .Lvalues+56(%rip), %r8
    jne .Lbad
    cmpq .Lvalues+64(%rip), %r9
    jne .Lbad
    cmpq .Lvalues+72(%rip), %r10
    jne .Lbad
    cmpq .Lvalues+80(%rip), %r11
    jne .Lbad
    cmpq .Lvalues+88(%rip), %r12
    jne .Lbad
    cmpq .Lvalues+96(%rip), %r13
    jne .Lbad
    cmpq .Lvalues+104(%rip), %r14
    jne .Lbad
    cmpq .Lvalues+112(%rip), %r15
    jne .Lbad
    xorl %eax,%eax
    jmp .Ldone
.Lbad:
    movl $1,%eax
.Ldone:
    addq $(AMD64_HW_FRAME_BYTES+8), %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.size frame_roundtrip,.-frame_roundtrip
.section .rodata
.align 8
.Lvalues:
    .quad 0x100000001,0x100000002,0x100000003,0x100000004,0x100000005
    .quad 0x100000006,0x100000007,0x100000008,0x100000009,0x10000000a
    .quad 0x10000000b,0x10000000c,0x10000000d,0x10000000e,0x10000000f
.section .note.GNU-stack,"",@progbits
ASM
cat > "$work/client.c" <<'C'
#include <sys/elf_core.h>
#include <machine/stackframe.h>
#include <stdint.h>
#include <stddef.h>

_Static_assert(sizeof(gregset_t)==AMD64_FRAME_BYTES, "core record is real frame");
extern int frame_roundtrip(struct stackframe_s *);

int main(void)
{
    struct stackframe_s r;
    if (frame_roundtrip(&r)!=0) return 1;
    if (r.r15!=UINT64_C(0x10000000f) || r.r14!=UINT64_C(0x10000000e) ||
        r.r13!=UINT64_C(0x10000000d) || r.r12!=UINT64_C(0x10000000c) ||
        r.r11!=UINT64_C(0x10000000b) || r.r10!=UINT64_C(0x10000000a) ||
        r.r9!=UINT64_C(0x100000009) || r.r8!=UINT64_C(0x100000008) ||
        r.di!=UINT64_C(0x100000007) || r.si!=UINT64_C(0x100000006) ||
        r.fp!=UINT64_C(0x100000005) || r.bx!=UINT64_C(0x100000004) ||
        r.dx!=UINT64_C(0x100000003) || r.cx!=UINT64_C(0x100000002) ||
        r.retreg!=UINT64_C(0x100000001) || r.pc!=UINT64_C(0x100000123) ||
        r.cs!=0x1b || r.psw!=0x202 || r.sp!=UINT64_C(0x200000456) ||
        r.ss!=0x23) return 2;
    return 0;
}
C
x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -nostdinc -I"$inc" -isystem "$builtin" -Iminix/kernel/arch/x86_64/include \
    -Werror -c "$work/fixture.S" -o "$work/fixture.o"
x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
    -std=gnu99 -Wall -Wextra -Werror -c "$work/client.c" -o "$work/client.o"
echo "PASS: $label ELF64 actual native user-frame boundary and saved-register layout; checked dispatch/return imports remain"
if [ "$native_archive" = no ]; then
    # Link only the harmless user-mode fixture. The privileged entry
    # object above is deliberately excluded from this executable.
    "${CC:-cc}" -m64 "$work/client.o" "$work/fixture.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 actual GPR save/restore macros and 160-byte core frame round trip'
fi
