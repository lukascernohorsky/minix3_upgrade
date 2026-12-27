#include "context.h"
.text
.globl mthread_native_swap
.type mthread_native_swap,@function
mthread_native_swap:
    /* SysV AMD64 cooperative call boundary: no signal/TLS mutation. */
    cmpq %rdi,%rsi
    je 1f
    movq %rbx,MTC_RBX(%rdi)
    movq %rbp,MTC_RBP(%rdi)
    movq %r12,MTC_R12(%rdi)
    movq %r13,MTC_R13(%rdi)
    movq %r14,MTC_R14(%rdi)
    movq %r15,MTC_R15(%rdi)
    leaq 8(%rsp),%rax
    movq %rax,MTC_RSP(%rdi)
    movq (%rsp),%rax
    movq %rax,MTC_RIP(%rdi)
    stmxcsr MTC_MXCSR(%rdi)
    fnstcw MTC_FCW(%rdi)
    ldmxcsr MTC_MXCSR(%rsi)
    fldcw MTC_FCW(%rsi)
    movq MTC_RBX(%rsi),%rbx
    movq MTC_RBP(%rsi),%rbp
    movq MTC_R12(%rsi),%r12
    movq MTC_R13(%rsi),%r13
    movq MTC_R14(%rsi),%r14
    movq MTC_R15(%rsi),%r15
    movq MTC_RIP(%rsi),%rax
    movq MTC_RSP(%rsi),%rsp
    jmp *%rax
1:  ret
.size mthread_native_swap,.-mthread_native_swap
.globl mthread_native_returned
.type mthread_native_returned,@function
mthread_native_returned:
    /* The library trampoline must terminate the thread, never return. */
    ud2
.size mthread_native_returned,.-mthread_native_returned
.section .note.GNU-stack,"",@progbits
