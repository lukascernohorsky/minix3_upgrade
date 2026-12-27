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
    cmpw $0x6d76,(%rsi)
    jne fail
    cmpb $0,2(%rsi)
    jne fail
    cmpq $0,16(%rsp)
    jne fail
    cmpq $0,24(%rsp)
    jne fail
    cmpq $0,zero(%rip)
    jne fail
    movq %rsp,%r12
    andq $-16,%rsp
    call vm_check
    movq %r12,%rsp
    testl %eax,%eax
    jz 1f
    int $0xf4
1:
    movq value(%rip),%rax
    movq %rax,zero(%rip)
    movq zero(%rip),%rax
    int $0xf4
fail:
    ud2
.data
value: .quad 0x564d
.bss
.balign 4096
zero: .skip 8
.section .note.GNU-stack,"",@progbits
