/* SPDX-License-Identifier: BSD-2-Clause
 * Synthetic 32-bit entry point for the EFI handoff regression.
 * No firmware services are used after ExitBootServices.
 */
	.text
	.code32
	.globl test_payload_start
	.globl test_payload_end
test_payload_start:
	cmpl	$0x2badb002, %eax
	jne	.Lfail
	cmpl	$0x4d, (%ebx)
	jne	.Lfail
	cmpl	$2, 20(%ebx)
	jne	.Lfail
	movl	16(%ebx), %ecx
	cmpl	$0x746f6f72, (%ecx)
	jne	.Lfail
	movl	24(%ebx), %ecx
	movl	(%ecx), %edx
	cmpl	$0x1234abcd, (%edx)
	jne	.Lfail
	movl	16(%ecx), %edx
	cmpl	$0x5678efab, (%edx)
	jne	.Lfail
	/* Check the real firmware map: 24-byte records, available RAM,
	 * and a reserved record covering the handoff itself. */
	movl	48(%ebx), %ecx
	movl	44(%ebx), %edx
	testl	%edx, %edx
	jz	.Lfail
	xorl	%edi, %edi
.Lmap:
	cmpl	$24, %edx
	jb	.Lfail
	cmpl	$20, (%ecx)
	jne	.Lfail
	cmpl	$0, 8(%ecx)
	jne	.Lfail
	cmpl	$0, 16(%ecx)
	jne	.Lfail
	cmpl	$1, 20(%ecx)
	jne	.Lreserved
	orl	$1, %edi
	jmp	.Lnext
.Lreserved:
	cmpl	$2, 20(%ecx)
	jne	.Lnext
	cmpl	4(%ecx), %ebx
	jb	.Lnext
	movl	4(%ecx), %eax
	addl	12(%ecx), %eax
	cmpl	%eax, %ebx
	jae	.Lnext
	orl	$2, %edi
.Lnext:
	addl	$24, %ecx
	subl	$24, %edx
	jnz	.Lmap
	cmpl	$3, %edi
	jne	.Lfail
	testl	$15, %esp
	jnz	.Lfail
	leal	24576(%ebx), %eax
	cmpl	%eax, %esp
	jne	.Lfail
	movl	%cr0, %eax
	andl	$0x80000001, %eax
	cmpl	$1, %eax
	jne	.Lfail
	movl	%cr4, %eax
	testl	$((1<<5)|(1<<12)|(1<<17)), %eax
	jnz	.Lfail
	movl	$0xc0000080, %ecx
	rdmsr
	testl	$((1<<8)|(1<<10)), %eax
	jnz	.Lfail
	movw	%cs, %ax
	cmpw	$8, %ax
	jne	.Lfail
	movw	%ds, %ax
	cmpw	$16, %ax
	jne	.Lfail
	movw	%ss, %ax
	cmpw	$16, %ax
	jne	.Lfail
	pushfl
	popl	%eax
	testl	$((1<<9)|(1<<10)), %eax
	jnz	.Lfail
	/* Check the same xAPIC virtual-wire state expected by MINIX. */
	movl	$1, %eax
	cpuid
	testl	$(1<<9), %edx
	jz	.Lpic_checked
	movl	$0x1b, %ecx
	rdmsr
	testl	%edx, %edx
	jnz	.Lpic_checked
	movl	%eax, %ecx
	andl	$((1<<11)|(1<<10)), %ecx
	cmpl	$(1<<11), %ecx
	jne	.Lpic_checked
	andl	$0xfffff000, %eax
	jz	.Lpic_checked
	movl	0x350(%eax), %ecx
	andl	$0x10700, %ecx
	cmpl	$0x700, %ecx
	jne	.Lfail
	testl	$0x100, 0xf0(%eax)
	jz	.Lfail
	cmpl	$0, 0x80(%eax)
	jne	.Lfail
	testl	$0x10000, 0x320(%eax)
	jz	.Lfail
.Lpic_checked:
	/* Functional regression: not just configuration registers.
	 * Install a private 32-bit IDT and receive five real PIT IRQ0s.
	 * No firmware services, and no use of hard-coded load addresses.
	 */
	inb	$0x21, %al
	cmpb	$0xff, %al
	jne	.Lfail
	inb	$0xa1, %al
	cmpb	$0xff, %al
	jne	.Lfail
	subl	$2048, %esp
	movl	%esp, %edi
	xorl	%eax, %eax
	movl	$512, %ecx
	rep stosl
	call	.Lpc
.Lpc:
	popl	%eax
	addl	$(.Lirq0-.Lpc), %eax
	movw	%ax, 0x280(%esp)
	movw	$8, 0x282(%esp)
	movw	$0x8e00, 0x284(%esp)
	shrl	$16, %eax
	movw	%ax, 0x286(%esp)
	subl	$8, %esp
	movw	$2047, (%esp)
	leal	8(%esp), %eax
	movl	%eax, 2(%esp)
	lidt	(%esp)
	addl	$8, %esp
	/*
	 * Repeat the kernel's intr_init(0) sequence after the handoff,
	 * rather than relying on the PIC programming done by the loader.
	 */
	movb	$0x11, %al
	outb	%al, $0x20
	movb	$0x50, %al
	outb	%al, $0x21
	movb	$4, %al
	outb	%al, $0x21
	movb	$5, %al
	outb	%al, $0x21
	movb	$0xfb, %al
	outb	%al, $0x21
	movb	$0x11, %al
	outb	%al, $0xa0
	movb	$0x70, %al
	outb	%al, $0xa1
	movb	$2, %al
	outb	%al, $0xa1
	movb	$1, %al
	outb	%al, $0xa1
	movb	$0xff, %al
	outb	%al, $0xa1
	/* PIT channel 0, mode 3, 100 Hz (11932 divisor). */
	movb	$0x36, %al
	outb	%al, $0x43
	movb	$0x9c, %al
	outb	%al, $0x40
	movb	$0x2e, %al
	outb	%al, $0x40
	xorl	%ebp, %ebp
	movb	$0xfa, %al
	outb	%al, $0x21

.Lwait_irq:
	/* Match halt_cpu() and the kernel-mode IRQ return semantics. */
	sti
	hlt
	pushfl
	popl	%eax
	testl	$(1<<9), %eax
	jnz	.Lfail
	cmpl	$5, %ebp
	jb	.Lwait_irq
	cli
	movb	$0xff, %al
	outb	%al, $0x21
	movb	$0x49, %al	/* I = actual interrupt delivery */
	outb	%al, $0xe9
	movb	$0x48, %al
	outb	%al, $0xe9
	movl	$0x10, %eax
	jmp	.Lexit
.Lirq0:
	pushl	%eax
	incl	%ebp
	movb	$0x20, %al
	outb	%al, $0x20
	/* mpx.S CLEAR_IF: saved EFLAGS after our one register push. */
	andl	$~(1<<9), 12(%esp)
	popl	%eax
	iret
.Lfail:
	movl	$0x11, %eax
.Lexit:
	movw	$0xf4, %dx
	outl	%eax, %dx
	cli
.Lhalt:
	hlt
	jmp	.Lhalt
test_payload_end:
#ifdef __ELF__
	.section .note.GNU-stack,"",@progbits
#endif
