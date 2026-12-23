/* Called only with interrupts disabled, private mapped tables and stack. */
#include "cpu_tables.h"
    .text
    .global smoke_install_cpu_tables
    .type smoke_install_cpu_tables,@function
smoke_install_cpu_tables:
    lgdt (%rdi)
    pushq $AMD64_BOOTSTRAP_CODE_SELECTOR
    leaq 1f(%rip), %rax
    pushq %rax
    lretq
1:
    mov $AMD64_BOOTSTRAP_DATA_SELECTOR, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    lidt (%rsi)
    ret
    .size smoke_install_cpu_tables, .-smoke_install_cpu_tables

    .global smoke_local_interrupt
    .hidden smoke_local_interrupt
    .type smoke_local_interrupt,@function
smoke_local_interrupt:
    /* No interrupts are enabled and this isolated ring-0 test has exactly
     * one local software vector. Return a fixed test value in RAX. */
    movabs $SMOKE_INTERRUPT_COOKIE, %rax
    iretq
    .size smoke_local_interrupt, .-smoke_local_interrupt
    .section .note.GNU-stack,"",@progbits
