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
