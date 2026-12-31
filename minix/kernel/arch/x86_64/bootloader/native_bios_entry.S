/* Multiboot v1 starts in 32-bit protected mode. This low-memory envelope
 * enters long mode only to run the native loader; no i386 kernel or userland
 * is involved. The temporary root is supervisor-only and all identity
 * pages are NX except the shim's own read-only text pages. */
.section .multiboot,"a",@progbits
.balign 4
.long 0x1badb002, 3, -(0x1badb002+3)
.section .text.boot,"ax",@progbits
.code32
.globl amd64_bios_start
.type amd64_bios_start,@function
amd64_bios_start:
    cli
    cld
    cmpl $0x2badb002,%eax
    jne .Lstop32
    movl %eax,%esi
    movl %ebx,%ebp
    lgdt .Lgdtr
    ljmp $0x08,$.Lflat
.Lflat:
    movw $0x10,%ax
    movw %ax,%ds
    movw %ax,%es
    movw %ax,%ss
    movw %ax,%fs
    movw %ax,%gs
    movl $1,%eax
    cpuid
    testl $0x40,%edx
    jz .Lstop32
    movl $0x80000000,%eax
    cpuid
    cmpl $0x80000008,%eax
    jb .Lstop32
    movl $0x80000001,%eax
    cpuid
    andl $0x20100000,%edx
    cmpl $0x20100000,%edx
    jne .Lstop32
    movl %cr0,%eax
    testl $0x80000000,%eax
    jnz .Lstop32
    /* Explicitly clear the BSS, including the temporary page tables. */
    movl $__bios_bss_start,%edi
    movl $__bios_bss_end,%ecx
    subl %edi,%ecx
    xorl %eax,%eax
    rep stosb
    movl $.Lstack_end,%esp
    /* Four GiB of supervisor NX identity space: read/write data pages,
     * 2 MiB leaves except the first 2 MiB, which uses 4 KiB permissions. */
    movl $.Lpdpt,%eax
    orl $3,%eax
    movl %eax,.Lpml4
    movl $.Lpd,%eax
    orl $3,%eax
    movl $.Lpdpt,%edi
    movl $4,%ecx
1:  movl %eax,(%edi)
    addl $4096,%eax
    addl $8,%edi
    loop 1b
    movl $.Lpd,%edi
    movl $0x83,%eax
    movl $2048,%ecx
2:  movl %eax,(%edi)
    movl $0x80000000,4(%edi)
    addl $0x200000,%eax
    addl $8,%edi
    loop 2b
    movl $.Lpt0,%eax
    orl $3,%eax
    movl %eax,.Lpd
    movl $0,.Lpd+4
    movl $.Lpt0,%edi
    xorl %eax,%eax
    movl $512,%ecx
3:  movl %eax,%edx
    orl $3,%edx
    movl $0x80000000,4(%edi)
    cmpl $__bios_code_base,%eax
    jb 4f
    cmpl $__bios_code_end,%eax
    jae 4f
    andl $-3,%edx
    movl $0,4(%edi)
4:  movl %edx,(%edi)
    addl $4096,%eax
    addl $8,%edi
    loop 3b
    movl $0x20,%eax
    movl %eax,%cr4
    movl $.Lpml4,%eax
    movl %eax,%cr3
    movl $0xc0000080,%ecx
    rdmsr
    orl $0x900,%eax             /* EFER.LME and NXE */
    wrmsr
    movl %cr0,%eax
    orl $0x80010000,%eax        /* paging and write protect */
    movl %eax,%cr0
    ljmp $0x18,$.Llong
.Lstop32:
    hlt
    jmp .Lstop32
.balign 8
.Lgdt:
    /* Accessed bits are preset: after paging, the GDT is read-only. */
    .quad 0,0x00cf9b000000ffff,0x00cf93000000ffff,0x00af9b000000ffff
.Lgdtr:
    .word .Lgdtr-.Lgdt-1
    .long .Lgdt
.code64
.Llong:
    movw $0x10,%ax
    movw %ax,%ds
    movw %ax,%es
    movw %ax,%ss
    leaq .Lstack_end(%rip),%rsp
    movl %esi,%edi              /* Multiboot magic */
    movl %ebp,%esi              /* 32-bit Multiboot info address */
    xorl %ebp,%ebp
    call amd64_native_bios_main
5:  cli
    hlt
    jmp 5b
.size amd64_bios_start,.-amd64_bios_start
.section .bss,"aw",@nobits
.balign 4096
.Lpml4: .skip 4096
.Lpdpt: .skip 4096
.Lpd: .skip 4*4096
.Lpt0: .skip 4096
.balign 16
.Lstack: .skip 256*1024
.Lstack_end:
.section .note.GNU-stack,"",@progbits
