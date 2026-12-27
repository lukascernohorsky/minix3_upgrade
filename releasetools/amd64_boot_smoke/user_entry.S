/* Isolated immutable, position-independent CPL3 test. Two software
 * interrupts use the dedicated TSS RSP0 stack: the first returns with
 * IRETQ, the second returns to the original CPL0 C call frame. */
#include "native_cpu_tables.h"
#include "user_entry.h"
.text
.globl smoke_enter_user
.type smoke_enter_user,@function
smoke_enter_user:
    /* SysV rdi=code, rsi=user stack top, rdx=kernel stack top,
     * rcx=first return RIP, r8=second return RIP. */
    leaq -4096(%rdx), %r9
    movq %rsp, 0(%r9)
    movq %rsi, 8(%r9)
    movq %rcx, 16(%r9)
    movq %r8, 24(%r9)
    movq %rdx, 32(%r9)
    pushq $AMD64_NATIVE_UDATA
    pushq %rsi
    pushq $2
    pushq $AMD64_NATIVE_UCODE
    pushq %rdi
    iretq
.size smoke_enter_user,.-smoke_enter_user

.globl smoke_user_start, smoke_user_end, smoke_user_after_first, smoke_user_after_second
.hidden smoke_user_start, smoke_user_end, smoke_user_after_first, smoke_user_after_second
smoke_user_start:
    pushq $SMOKE_USER_STACK_COOKIE
    popq %rax
    int $SMOKE_USER_VECTOR_FIRST
smoke_user_after_first:
    cmpq $SMOKE_USER_RETURN_COOKIE, %rax
    jne .Luser_fail
    int $SMOKE_USER_VECTOR_SECOND
smoke_user_after_second:
.Luser_fail:
    ud2
smoke_user_end:

/* A CPL3 interrupt has five words: RIP, CS, RFLAGS, RSP, SS.
 * The only mutable continuation state is in the supervisor stack page. */
.macro smoke_check_frame offset
    movq %rsp, %r9
    andq $-4096, %r9
    leaq 40(%rsp), %r10
    cmpq 32(%r9), %r10
    jne .Lkernel_fail
    cmpq $AMD64_NATIVE_UCODE, 8(%rsp)
    jne .Lkernel_fail
    cmpq $AMD64_NATIVE_UDATA, 32(%rsp)
    jne .Lkernel_fail
    testq $0x27200, 16(%rsp)
    jnz .Lkernel_fail
    testq $2, 16(%rsp)
    jz .Lkernel_fail
    movq 8(%r9), %r10
    cmpq %r10, 24(%rsp)
    jne .Lkernel_fail
    movq \offset(%r9), %r10
    cmpq %r10, 0(%rsp)
    jne .Lkernel_fail
    movw %cs, %r10w
    testb $3, %r10b
    jnz .Lkernel_fail
.endm

.globl smoke_user_first
.hidden smoke_user_first
.type smoke_user_first,@function
smoke_user_first:
    smoke_check_frame 16
    cmpq $SMOKE_USER_STACK_COOKIE, %rax
    jne .Lkernel_fail
    movl $SMOKE_USER_RETURN_COOKIE, %eax
    iretq
.size smoke_user_first,.-smoke_user_first

.globl smoke_user_second
.hidden smoke_user_second
.type smoke_user_second,@function
smoke_user_second:
    smoke_check_frame 24
    cmpq $SMOKE_USER_RETURN_COOKIE, %rax
    jne .Lkernel_fail
    /* Reinstall CPL0 data selectors, restore caller's saved stack, return. */
    movw $AMD64_NATIVE_KDATA, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movq 0(%r9), %rsp
    xorl %eax, %eax
    ret
.size smoke_user_second,.-smoke_user_second
.Lkernel_fail:
    cli
1:  hlt
    jmp 1b
.section .note.GNU-stack,"",@progbits
