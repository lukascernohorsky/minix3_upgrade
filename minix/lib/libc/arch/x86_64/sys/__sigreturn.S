/* The native kernel arranges that RET from a signal handler leaves
 * RSP pointing to the aligned struct sigcontext. SysV call alignment
 * is satisfied without touching the interrupted process's red zone. */
.text
.globl __sigreturn
.type __sigreturn,@function
__sigreturn:
    movq %rsp,%rdi
    call sigreturn@PLT
    /* If PM rejects the context, ordinary execution cannot resume. */
    movl $127,%edi
    call _exit@PLT
    ud2
.size __sigreturn,.-__sigreturn
.section .note.GNU-stack,"",@progbits
