#include "include/native_frame_asm.h"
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
/* Early IRQ0 is not a scheduling point. Interrupt gates clear IF and
 * the complete kernel mapping is common to both user roots. */
.globl amd64_native_irq0
.type amd64_native_irq0,@function
amd64_native_irq0:
    MINIX_AMD64_PUSH_GPRS
    cld
    movq %rsp,%rbp
    andq $-16,%rsp
    xorl %edi,%edi
    call irq_handle
    movq %rbp,%rsp
    MINIX_AMD64_POP_GPRS
    iretq
.size amd64_native_irq0,.-amd64_native_irq0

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
.section .note.GNU-stack,"",@progbits
