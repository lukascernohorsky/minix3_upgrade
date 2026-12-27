/* Native SysV loader call: RDI trusted handoff, RSI permanent state.
 * Save the incoming stack pointer and flags before entering ordinary C.
 * Never return to firmware or enable interrupts on a failed handoff. */
.text
.globl amd64_native_kernel_entry
.type amd64_native_kernel_entry,@function
amd64_native_kernel_entry:
    movq %rsp,%rdx
    pushfq
    popq %rcx
    testq $0x600,%rcx
    jnz 1f
    movq %rdx,%rax
    andq $15,%rax
    cmpq $8,%rax
    jne 1f
    cld
    subq $8,%rsp
    call amd64_kernel_pre_entry
    testq %rax,%rax
    jz 1f
    movq %rax,%rdi
    call __k_unpaged_kmain
1:  cli
    hlt
    jmp 1b
.size amd64_native_kernel_entry,.-amd64_native_kernel_entry
.section .note.GNU-stack,"",@progbits
