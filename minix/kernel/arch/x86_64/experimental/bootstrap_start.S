/* Native SysV entry of the known freestanding experimental payload.
 * RDI already carries the experimental handoff. Preserve the observed
 * incoming stack pointer and flags for C before making a normal call. */
    .text
    .global amd64_bootstrap_start
    .hidden amd64_bootstrap_start
    .type amd64_bootstrap_start,@function
amd64_bootstrap_start:
    mov %rsp, %rsi
    pushfq
    pop %rdx
    cld
    sub $8, %rsp
    call payload_entry
1:
    hlt
    jmp 1b
    .size amd64_bootstrap_start, .-amd64_bootstrap_start
    .section .note.GNU-stack,"",@progbits
