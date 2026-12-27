#include <minix/ipcconst.h>
/* Verify the initial crt0 contract on the actual service stack. */
.section .text.start,"ax"
.globl _start
_start:
    movw %cs,%ax
    cmpw $0x23,%ax
    jne fail
    testq %rdx,%rdx
    jne fail
    cmpq $1,(%rsp)
    jne fail
    leaq 8(%rsp),%rdi
    cmpq %rdi,(%rbx)
    jne fail
    cmpl $1,8(%rbx)
    jne fail
    movq (%rdi),%rsi
    cmpw $0x7372,(%rsi)
    jne fail
    cmpb $0,2(%rsi)
    jne fail
    cmpq $0,16(%rsp)
    jne fail
    cmpq $0,24(%rsp)
    jne fail
    cmpq $0,zero(%rip)
    jne fail
    /* RS uses the native SENDREC convention. VM endpoint is 8. */
    movl $SENDREC,%eax
    movl $8,%edi
    leaq request(%rip),%rsi
    int $IPCVEC_INTR
    testl %eax,%eax
    jne fail
    cmpl $8,request(%rip)
    jne fail
    cmpl $0x564d,request+4(%rip)
    jne fail
    movq value(%rip),%rax
    movq %rax,zero(%rip)
    movq zero(%rip),%rax
    int $0xf4
fail:
    ud2
.data
value: .quad 0x5253
.balign 64
request: .long -1,0x5253
.skip 120
.bss
.balign 4096
zero: .skip 8
#ifdef LARGE_BOOT_IMAGE
.skip 1048576
#endif
.section .note.GNU-stack,"",@progbits
