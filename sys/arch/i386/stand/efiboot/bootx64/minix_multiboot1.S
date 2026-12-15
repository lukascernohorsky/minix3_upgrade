/* SPDX-License-Identifier: BSD-2-Clause
 * MINIX Multiboot v1 handoff from x86-64 EFI.
 *
 * The caller must copy this position-independent code to executable,
 * identity-mapped memory below 4 GiB, supply a separate writable low
 * stack and 32-bit physical entry/header addresses, finish relocation
 * and successfully exit EFI boot services before calling it.
 * SysV AMD64 ABI: RDI=entry, RSI=MBI physical address, RDX=stack top.
 * This entry does not return. It is intentionally separate from the
 * upstream 64-bit Multiboot path.
 */
	.text
	.code64
	.p2align 4
	.globl minix_multiboot1_start
	.globl minix_multiboot1_end
minix_multiboot1_start:
	cli
	cld
	movq	%rdx, %rsp
	andq	$-16, %rsp
	/* Install a private flat GDT without writing executable memory. */
	subq	$16, %rsp
	leaq	.Lgdt(%rip), %rax
	movw	$(.Lgdt_end-.Lgdt-1), (%rsp)
	movq	%rax, 2(%rsp)
	lgdt	(%rsp)
	addq	$16, %rsp

	/* PCIDE must be disabled before clearing CR0.PG. */
	movq	%cr4, %rax
	andq	$~(1<<17), %rax
	movq	%rax, %cr4

	/* Far return to 32-bit compatibility mode, still identity mapped. */
	pushq	$0x08
	leaq	.Lcompat(%rip), %rax
	pushq	%rax
	lretq

	.code32
.Lcompat:
	movw	$0x10, %ax
	movw	%ax, %ds
	movw	%ax, %es
	movw	%ax, %ss
	movw	%ax, %fs
	movw	%ax, %gs

	/* Leave IA-32e mode, keeping CR0.PE set. */
	movl	%cr0, %eax
	andl	$~(1<<31), %eax
	movl	%eax, %cr0
	movl	$0xc0000080, %ecx
	rdmsr
	andl	$~(1<<8), %eax
	wrmsr
	movl	%cr4, %eax
	andl	$~((1<<5)|(1<<12)), %eax
	movl	%eax, %cr4

	/* Multiboot v1 machine state. */
	movl	%esi, %ebx
	movl	$0x2badb002, %eax
	jmp	*%edi

	.p2align 3
.Lgdt:
	.quad	0
	.quad	0x00cf9a000000ffff
	.quad	0x00cf92000000ffff
.Lgdt_end:
minix_multiboot1_end:
#ifdef __ELF__
	.section .note.GNU-stack,"",@progbits
#endif
