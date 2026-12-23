/* Called only after successful ExitBootServices.  Use the reserved stack
 * and a SysV call boundary; the experimental payload never returns. */
    .text
    .global smoke_enter
    .type smoke_enter,@function
smoke_enter:
    cli
    cld
    mov %rdi, %rsp
    and $-16, %rsp
    xor %ebp, %ebp
    mov %rdx, %rdi
    call *%rsi
1:
    hlt
    jmp 1b
    .size smoke_enter, .-smoke_enter
    .section .note.GNU-stack,"",@progbits
