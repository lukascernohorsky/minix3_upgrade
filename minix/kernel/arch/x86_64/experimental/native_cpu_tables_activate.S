/* Actual long-mode table activation/readback primitives for a future
 * isolated kernel bootstrap. Call only at CPL0 with interrupts disabled,
 * known mapped writable GDT/TSS and real mapped IDT handlers/stacks.
 * This boundary does not select vectors, map pages, or manage GS bases.
 * No host test executes these instructions. */
#include "../include/native_cpu_tables.h"
.text
.globl minix_amd64_activate_cpu_tables
.type minix_amd64_activate_cpu_tables,@function
minix_amd64_activate_cpu_tables:
    testq %rdi,%rdi
    jz .Lreject
    testq %rsi,%rsi
    jz .Lreject
    movw %cs,%ax
    testb $3,%al
    jnz .Lreject
    pushfq
    popq %rax
    testq $0x200,%rax
    jnz .Lreject
    lgdt (%rdi)
    pushq $AMD64_NATIVE_KCODE
    leaq .Lreload(%rip),%rax
    pushq %rax
    lretq
.Lreload:
    movw $AMD64_NATIVE_KDATA,%ax
    movw %ax,%ds
    movw %ax,%es
    movw %ax,%ss
    movw $AMD64_NATIVE_TSS,%ax
    ltr %ax
    lidt (%rsi)
    xorl %eax,%eax
    ret
.Lreject:
    movl $-1,%eax
    ret
.size minix_amd64_activate_cpu_tables,.-minix_amd64_activate_cpu_tables

.globl minix_amd64_read_cpu_tables
.type minix_amd64_read_cpu_tables,@function
minix_amd64_read_cpu_tables:
    testq %rdi,%rdi
    jz .Lread_reject
    testq %rsi,%rsi
    jz .Lread_reject
    movw %cs,%ax
    testb $3,%al
    jnz .Lread_reject
    sgdt (%rdi)
    sidt (%rsi)
    xorl %eax,%eax
    str %ax
    ret
.Lread_reject:
    movl $-1,%eax
    ret
.size minix_amd64_read_cpu_tables,.-minix_amd64_read_cpu_tables
.section .note.GNU-stack,"",@progbits
