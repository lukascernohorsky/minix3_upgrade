#include "../include/native_frame_asm.h"
.text
.global amd64_core_irq0
.hidden amd64_core_irq0
amd64_core_irq0:
    /* IRQ0 can interrupt the user tasks or the kernel's STI/HLT wait.
     * Both GS bases are zero and this handler never changes contexts. */
    MINIX_AMD64_PUSH_GPRS
    cld
    mov %rsp,%rbp
    and $-16,%rsp
    xor %edi,%edi
    call irq_handle
    mov %rbp,%rsp
    MINIX_AMD64_POP_GPRS
    iretq
.global amd64_core_fault
.hidden amd64_core_fault
amd64_core_fault:
    cli
    cld
    and $-16,%rsp
    call amd64_core_fatal
1:  hlt
    jmp 1b
.section .note.GNU-stack,"",@progbits
