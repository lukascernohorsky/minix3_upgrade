/* Standalone Multiboot1 probe: enter long mode, then run a relocated EFI trampoline. */
.section .probe,"ax",@progbits
.code32
.balign 4
header:
.long 0x1badb002, 0x10000, -(0x1badb002 + 0x10000)
.long header, header, 0, 0, probe_start
probe_start:
	cli
	cld
	movl $stack_top, %esp
	lgdt gdtr
	movl $pml4, %eax
	movl %eax, %cr3
	movl $pdpt, %eax
	orl $3, %eax
	movl %eax, pml4
	movl $pd, %eax
	orl $3, %eax
	movl %eax, pdpt
	movl $0x83, pd
	movl %cr4, %eax
	orl $0x20, %eax
	movl %eax, %cr4
	movl $0xc0000080, %ecx
	rdmsr
	orl $0x100, %eax
	wrmsr
	movl %cr0, %eax
	orl $0x80000000, %eax
	movl %eax, %cr0
	ljmp $8, $long_start
.code64
long_start:
	movw $16, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	leaq stack_top(%rip), %rsp
	leaq multiboot64_start(%rip), %rsi
	leaq relocated(%rip), %rdi
	movl multiboot64_size(%rip), %ecx
	cmpl $4096, %ecx
	ja fail64
	rep movsb
#ifdef TEST_MB2
	leaq target64(%rip), %rdi
	movl $0x36d76289, %edx
#else
	leaq target32(%rip), %rdi
	movl $0x2badb002, %edx
#endif
	movl $0x12345678, %esi
	leaq relocated(%rip), %rax
	std
	call *%rax
fail64:
	movl $0x11, %eax
	jmp exit64
#ifdef TEST_MB2
target64:
	cmpl $0x36d76289, %eax
	jne fail64
	cmpl $0x12345678, %ebx
	jne fail64
	movq %cr0, %rax
	btq $31, %rax
	jnc fail64
	movl $0x10, %eax
#endif
exit64:
	outl %eax, $0xf4
	hlt
	jmp exit64
.code32
target32:
	cmpl $0x2badb002, %eax
	jne fail32
	cmpl $0x12345678, %ebx
	jne fail32
	movl $stack_top, %esp
	pushfl
	popl %eax
	testl $0x600, %eax
	jnz fail32
	movl %cr0, %eax
	andl $0x80000001, %eax
	cmpl $1, %eax
	jne fail32
	movl %cr4, %eax
	testl $0x20, %eax
	jnz fail32
	movl $0xc0000080, %ecx
	rdmsr
	testl $0x500, %eax
	jnz fail32
	movw %cs, %ax
	cmpw $8, %ax
	jne fail32
	movw %ds, %ax
	cmpw $16, %ax
	jne fail32
	movw %ss, %ax
	cmpw $16, %ax
	jne fail32
	movl $0x10, %eax
	jmp exit32
fail32:
	movl $0x11, %eax
exit32:
	outl %eax, $0xf4
	hlt
	jmp exit32
.balign 8
gdt:
.quad 0, 0x00af9a000000ffff, 0x00cf92000000ffff
gdt_end:
gdtr:
.word gdt_end-gdt-1
.long gdt
.balign 4096
pml4: .space 4096
pdpt: .space 4096
pd: .space 4096
relocated: .space 4096
stack: .space 4096
stack_top:
