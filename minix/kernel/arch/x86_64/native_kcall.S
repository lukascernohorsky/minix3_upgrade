#include "include/native_frame_asm.h"
.text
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
    movq %rax,%rsp
    MINIX_AMD64_POP_GPRS
    iretq
.size amd64_native_kcall,.-amd64_native_kcall
.section .note.GNU-stack,"",@progbits
