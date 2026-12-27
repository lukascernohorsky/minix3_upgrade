.text
.globl test_gate
test_gate:
    cld
    movq %rax,%rdi
    movq %rsp,%rsi
    andq $-16,%rsp
    call test_trap
.section .note.GNU-stack,"",@progbits
