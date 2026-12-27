/* Called ONLY after a successful ExitBootServices and native_loader_prepare.
 * SysV arguments: prepared physical CR3, linked kernel entry VA, stack top,
 * handoff VA, permanent state VA. This complete routine must be mapped RX
 * at its existing identity address in both roots. No stack access after CR3
 * until the new stack is installed. No firmware or user dispatch. */
.text
.globl amd64_native_loader_transfer
.type amd64_native_loader_transfer,@function
amd64_native_loader_transfer:
    cli
    cld
    movq %rdi,%r9
    movq %rsi,%r10
    movq %rdx,%r11
    movq %rcx,%r12
    movq %r8,%r13
    testq $4095,%r9
    jnz 1f
    testq %r9,%r9
    jz 1f
    testq $15,%r11
    jnz 1f
    /* NX is mandatory. Reject five-level or PCID contexts rather than
     * changing their address-space interpretation during a live switch. */
    movl $0x80000000,%eax
    cpuid
    cmpl $0x80000001,%eax
    jb 1f
    movl $0x80000001,%eax
    cpuid
    testl $0x00100000,%edx
    jz 1f
    movq %cr4,%rax
    testq $0x21000,%rax
    jnz 1f
    testq $0x20,%rax
    jz 1f
    andq $-129,%rax
    movq %rax,%cr4
    movl $0xc0000080,%ecx
    rdmsr
    movl %eax,%ebx
    andl $0x500,%ebx
    cmpl $0x500,%ebx
    jne 1f
    orl $0x800,%eax
    wrmsr
    movq %cr0,%rax
    movq %rax,%rbx
    andl $0x80000001,%ebx
    cmpl $0x80000001,%ebx
    jne 1f
    orq $0x10000,%rax
    movq %rax,%cr0
    movq %r9,%cr3
    movq %r11,%rsp
    movq %r12,%rdi
    movq %r13,%rsi
    call *%r10
1:  hlt
    jmp 1b
.globl amd64_native_loader_transfer_end
amd64_native_loader_transfer_end:
.size amd64_native_loader_transfer,.-amd64_native_loader_transfer
.section .note.GNU-stack,"",@progbits
