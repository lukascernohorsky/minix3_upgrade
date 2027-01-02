#define __ASSEMBLY__ 1
#include "include/native_frame_asm.h"
#include "include/native_pagefault.h"
.text
/* Enter only from the kernel root. Pick the runnable frame internally. */
.globl amd64_boot_enter
.type amd64_boot_enter,@function
amd64_boot_enter:
    cld
    andq $-16,%rsp
    call amd64_boot_resume
    jmp .Lreturn
.size amd64_boot_enter,.-amd64_boot_enter

.globl amd64_native_ipc
.type amd64_native_ipc,@function
amd64_native_ipc:
    MINIX_AMD64_PUSH_GPRS
    movl $1,%esi
    jmp .Ldispatch
.size amd64_native_ipc,.-amd64_native_ipc

.globl amd64_native_kcall
.type amd64_native_kcall,@function
amd64_native_kcall:
    /* DPL3 interrupt gate, no error code. This early UP path uses no
     * GS-relative data. Preserve all registers other than the result. */
    MINIX_AMD64_PUSH_GPRS
    xorl %esi,%esi
.Ldispatch:
    cld
    movq %rsp,%rdi
    andq $-16,%rsp
    call amd64_boot_dispatch_kcall
.Lreturn:
    movq %rax,%rsp
    MINIX_AMD64_POP_GPRS
    iretq
.size amd64_native_kcall,.-amd64_native_kcall
/* IRQ0 is a scheduler boundary. The C handler distinguishes an
 * interrupted CPL3 process from the kernel-root idle window. */
.globl amd64_native_irq0
.type amd64_native_irq0,@function
amd64_native_irq0:
    MINIX_AMD64_PUSH_GPRS
    cld
    movq %rsp,%rdi
    andq $-16,%rsp
    call amd64_boot_dispatch_irq0
    jmp .Lreturn
.size amd64_native_irq0,.-amd64_native_irq0

/* Additional master PIC UART lines use the same normalized frame and
 * scheduler return as IRQ0. No user-callable gate for these vectors. */
.macro NATIVE_UART_IRQ number
.globl amd64_native_irq\number
.type amd64_native_irq\number,@function
amd64_native_irq\number:
    MINIX_AMD64_PUSH_GPRS
    cld
    movq %rsp,%rdi
    movl $\number,%esi
    andq $-16,%rsp
    call amd64_boot_dispatch_irq
    jmp .Lreturn
.size amd64_native_irq\number,.-amd64_native_irq\number
.endm
NATIVE_UART_IRQ 3
NATIVE_UART_IRQ 4

/* Normalize architectural exception metadata. Only the ordinary user
 * page fault has a scheduler return; all other traps retain diagnostics. */
.macro NATIVE_EXCEPTION number has_error
.type amd64_native_exception\number,@function
amd64_native_exception\number:
.if !\has_error
    pushq $0
.endif
    pushq $\number
    jmp .Lexception
.size amd64_native_exception\number,.-amd64_native_exception\number
.endm
NATIVE_EXCEPTION 0 0
NATIVE_EXCEPTION 1 0
NATIVE_EXCEPTION 2 0
NATIVE_EXCEPTION 3 0
NATIVE_EXCEPTION 4 0
NATIVE_EXCEPTION 5 0
NATIVE_EXCEPTION 6 0
NATIVE_EXCEPTION 7 0
NATIVE_EXCEPTION 8 1
NATIVE_EXCEPTION 9 0
NATIVE_EXCEPTION 10 1
NATIVE_EXCEPTION 11 1
NATIVE_EXCEPTION 12 1
NATIVE_EXCEPTION 13 1
NATIVE_EXCEPTION 14 1
NATIVE_EXCEPTION 15 0
NATIVE_EXCEPTION 16 0
NATIVE_EXCEPTION 17 1
NATIVE_EXCEPTION 18 0
NATIVE_EXCEPTION 19 0
NATIVE_EXCEPTION 20 0
NATIVE_EXCEPTION 21 1
NATIVE_EXCEPTION 22 0
NATIVE_EXCEPTION 23 0
NATIVE_EXCEPTION 24 0
NATIVE_EXCEPTION 25 0
NATIVE_EXCEPTION 26 0
NATIVE_EXCEPTION 27 0
NATIVE_EXCEPTION 28 0
NATIVE_EXCEPTION 29 1
NATIVE_EXCEPTION 30 1
NATIVE_EXCEPTION 31 0
.Lexception:
    cmpq $AMD64_NATIVE_PF_VECTOR,AMD64_NATIVE_EX_VECTOR(%rsp)
    jne .Lfatal_exception
    testb $3,AMD64_NATIVE_EX_CS(%rsp)
    jz .Lfatal_exception
    /* No GPR is changed before capture. The kernel copies the
     * hardware frame without its vector/error words, then schedules. */
    MINIX_AMD64_PUSH_GPRS
    cld
    movq %rsp,%rdi
    andq $-16,%rsp
    call amd64_boot_dispatch_pagefault
    jmp .Lreturn
.Lfatal_exception:
    cld
    movq %rsp,%rdi
    andq $-16,%rsp
    call amd64_native_exception_panic
    ud2
.globl amd64_boot_fault
amd64_boot_fault:
    cld
    andq $-16,%rsp
    leaq fault_text(%rip),%rdi
    xorl %eax,%eax
    call panic
    ud2
.section .rodata
fault_text: .asciz "CPU exception"
.p2align 3
.globl amd64_native_exception_table
.type amd64_native_exception_table,@object
amd64_native_exception_table:
    .quad amd64_native_exception0
    .quad amd64_native_exception1
    .quad amd64_native_exception2
    .quad amd64_native_exception3
    .quad amd64_native_exception4
    .quad amd64_native_exception5
    .quad amd64_native_exception6
    .quad amd64_native_exception7
    .quad amd64_native_exception8
    .quad amd64_native_exception9
    .quad amd64_native_exception10
    .quad amd64_native_exception11
    .quad amd64_native_exception12
    .quad amd64_native_exception13
    .quad amd64_native_exception14
    .quad amd64_native_exception15
    .quad amd64_native_exception16
    .quad amd64_native_exception17
    .quad amd64_native_exception18
    .quad amd64_native_exception19
    .quad amd64_native_exception20
    .quad amd64_native_exception21
    .quad amd64_native_exception22
    .quad amd64_native_exception23
    .quad amd64_native_exception24
    .quad amd64_native_exception25
    .quad amd64_native_exception26
    .quad amd64_native_exception27
    .quad amd64_native_exception28
    .quad amd64_native_exception29
    .quad amd64_native_exception30
    .quad amd64_native_exception31
.size amd64_native_exception_table,.-amd64_native_exception_table
.section .note.GNU-stack,"",@progbits
