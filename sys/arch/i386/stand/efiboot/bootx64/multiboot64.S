/*	$NetBSD: multiboot64.S,v 1.1.40.1 2026/06/30 09:52:57 martin Exp $ */
#include <machine/asm.h>
#include <machine/specialreg.h>

#define CODE_SEGMENT    0x08
#define DATA_SEGMENT    0x10
#define MULTIBOOT1_MAGIC 0x2badb002

	.align	16
	.globl _C_LABEL(multiboot64_size)
_C_LABEL(multiboot64_size):
	.long multiboot64_end - _C_LABEL(multiboot64_start)

	.text
	.p2align 4,,15

/*
 * multiboot64(entry %rdi, multiboot_info %rsi, magic %rdx);
 */
ENTRY(multiboot64_start)
start:
	/* NetBSD's existing 64-bit handoff is unchanged for other magic values. */
	cmpl	$MULTIBOOT1_MAGIC, %edx
	je	.Lmb1
	movq	%rdx, %rax
	movq	%rsi, %rbx
	jmp	*%rdi

.Lmb1:
	/* The Multiboot1 i386 ABI requires protected mode with paging off.
	 * EFI copies this entire trampoline below 4 GiB; use only relative
	 * references within it. Firmware mappings must be identity mappings
	 * for the transition code. The MINIX entry establishes its own stack.
	 */
	cli
	cld
	movq	%rdi, %rax
	orq	%rsi, %rax
	shrq	$32, %rax
	jnz	.Linvalid
	leaq	.Lgdt(%rip), %rax
	movq	%rax, .Lgdtr+2(%rip)
	lgdt	.Lgdtr(%rip)

	/* PCIDE must be clear before clearing CR0.PG. */
	movq	%cr4, %rax
	btrq	$17, %rax
	movq	%rax, %cr4
	pushq	$CODE_SEGMENT
	leaq	.Lentry32(%rip), %rax
	pushq	%rax
	lretq

.Linvalid:
	hlt
	jmp	.Linvalid

	.code32
.Lentry32:
	movw	$DATA_SEGMENT, %ax
	movw	%ax, %ds
	movw	%ax, %es
	movw	%ax, %fs
	movw	%ax, %gs
	movw	%ax, %ss
	movl	%cr0, %eax
	btrl	$31, %eax
	movl	%eax, %cr0

	/* Leave IA-32e mode before disabling PAE. RDMSR clobbers EDX. */
	movl	$0xc0000080, %ecx
	rdmsr
	btrl	$8, %eax
	wrmsr
	movl	%cr4, %eax
	btrl	$5, %eax
	movl	%eax, %cr4
	movl	%esi, %ebx
	movl	$MULTIBOOT1_MAGIC, %eax
	jmp	*%edi

	.code64
	.balign 8
.Lgdt:
	.quad	0
	.quad	0x00cf9a000000ffff
	.quad	0x00cf92000000ffff
.Lgdt_end:
.Lgdtr:
	.word	.Lgdt_end - .Lgdt - 1
	.quad	0
multiboot64_end:
