.section .start,"ax",@progbits
.globl _start
_start:
    popq %rdi
    movq %rsp,%rsi
    andq $-16,%rsp
    call main
    ud2
.section .note.GNU-stack,"",@progbits
