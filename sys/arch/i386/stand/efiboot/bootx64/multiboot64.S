/*	$NetBSD: multiboot64.S,v 1.1.40.1 2026/06/30 09:52:57 martin Exp $ */
/*
 * Native MINIX Multiboot 1 handoff. This blob is copied below 4 GiB by
 * efibootx64.c, and must not contain external relocations.
 */
#include <machine/asm.h>

#define MB1_MAGIC       0x2badb002
#define CODE_SEGMENT    0x08
#define DATA_SEGMENT    0x10

	.align	16
	.globl _C_LABEL(multiboot64_size)
_C_LABEL(multiboot64_size):
	.long multiboot64_end - _C_LABEL(multiboot64_start)

	.text
	.p2align 4,,15
/* entry %rdi, information %rsi, magic %edx */
ENTRY(multiboot64_start)
	cmpl	$MB1_MAGIC, %edx
	je	.Lmb1
	/* Preserve upstream long-mode path for the other protocol. */
	movq	%rdx, %rax
	movq	%rsi, %rbx
	jmp	*%rdi

.Lmb1:
	cli
	cld
	/* Refuse to truncate a physical address. */
	movq	%rdi, %rax
	orq	%rsi, %rax
	shrq	$32, %rax
	jnz	.Lstop
	leaq	.Lcompat32(%rip), %rax
	shrq	$32, %rax
	jnz	.Lstop
	movl	%esi, %ebx
	movl	%edi, %esi

	/* PCIDE must be clear before clearing CR0.PG. */
	movq	%cr4, %rax
	andq	$~0x20000, %rax
	movq	%rax, %cr4

	/* Load a flat 32-bit GDT, using a temporary 64-bit GDTR on stack. */
	subq	$16, %rsp
	movw	$(.Lgdt_end-.Lgdt-1), (%rsp)
	leaq	.Lgdt(%rip), %rax
	movq	%rax, 2(%rsp)
	lgdt	(%rsp)
	addq	$16, %rsp
	pushq	$CODE_SEGMENT
	leaq	.Lcompat32(%rip), %rax
	pushq	%rax
	lretq

.Lstop:
	hlt
	jmp	.Lstop

	.code32
.Lcompat32:
	movw	$DATA_SEGMENT, %ax
	movw	%ax, %ds
	movw	%ax, %es
	movw	%ax, %fs
	movw	%ax, %gs
	movw	%ax, %ss
	/* Leave IA-32e in compatibility mode before disabling paging. */
	movl	%cr0, %eax
	andl	$0x7fffffff, %eax
	movl	%eax, %cr0
	/* Clear EFER.LME now that paging is disabled. */
	movl	$0xc0000080, %ecx
	rdmsr
	andl	$~0x100, %eax
	wrmsr
	/* Disable PAE and five-level paging. */
	movl	%cr4, %eax
	andl	$~0x1020, %eax
	movl	%eax, %cr4
	/* MINIX head.S initializes its own stack before using it. */
	movl	$MB1_MAGIC, %eax
	jmp	*%esi

	.code64
	.p2align 3
.Lgdt:
	.quad	0
	.quad	0x00cf9b000000ffff
	.quad	0x00cf93000000ffff
.Lgdt_end:
multiboot64_end:
