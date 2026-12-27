#include "native_frame_asm.h"
.text
.globl test_launch
test_launch:
    movq %rdi,%rsp
    MINIX_AMD64_POP_GPRS
    iretq
.globl test_gate
test_gate:
    cld
    movq %rax,%rdi
    movq %rsp,%rsi
    andq $-16,%rsp
    call test_trap
.globl test_fault
test_fault:
    cld
    andq $-16,%rsp
    leaq fault_text(%rip),%rdi
    xorl %eax,%eax
    call panic
.section .rodata
fault_text: .asciz "CPU exception"
.section .note.GNU-stack,"",@progbits
