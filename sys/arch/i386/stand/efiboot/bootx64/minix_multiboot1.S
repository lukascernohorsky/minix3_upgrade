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

	/*
	 * The MINIX i386 kernel starts with the legacy 8259 PIC and
	 * calibrates its clock using IRQ0, even when it later enables APIC.
	 * EFI may leave an enabled xAPIC with LINT0 masked and its timer
	 * running. Restore virtual-wire delivery before MINIX initializes
	 * the PIC. Do not access APIC MMIO on a CPU without xAPIC, with
	 * APIC disabled, in x2APIC mode, or with a base above 4 GiB.
	 * EDI and ESI retain the kernel entry and MBI address.
	 */
	/*
	 * Lower the legacy PIC output before changing LAPIC routing.
	 * The kernel reprograms both PICs and unmasks IRQ0 itself.
	 * Do not leave an asserted firmware interrupt on ExtINT.
	 */
	movb	$0xff, %al
	outb	%al, $0xa1
	outb	%al, $0x21
	movl	$1, %eax
	cpuid
	testl	$(1<<9), %edx
	jz	.Lpic_ready
	movl	$0x1b, %ecx		/* IA32_APIC_BASE */
	rdmsr
	testl	%edx, %edx
	jnz	.Lpic_ready
	movl	%eax, %ecx
	andl	$((1<<11)|(1<<10)), %ecx
	cmpl	$(1<<11), %ecx		/* enabled xAPIC only */
	jne	.Lpic_ready
	andl	$0xfffff000, %eax
	jz	.Lpic_ready
	/* Quiesce the firmware local timer and error interrupt. */
	movl	0x320(%eax), %ecx
	orl	$(1<<16), %ecx
	movl	%ecx, 0x320(%eax)
	movl	0x370(%eax), %ecx
	orl	$(1<<16), %ecx
	movl	%ecx, 0x370(%eax)
	movl	$0, 0x380(%eax)	/* timer initial count */
	movl	$0, 0x80(%eax)		/* task priority */
	movl	0xf0(%eax), %ecx
	andl	$~0x1ff, %ecx
	orl	$0x1ff, %ecx		/* software enabled, vector ff */
	movl	%ecx, 0xf0(%eax)
	/* Enable LINT0 only after SVR and TPR are initialized. */
	movl	$0x700, 0x350(%eax)
.Lpic_ready:
	/*
	 * Reset the 8259 in cascade mode, clear firmware ISR/IRR and
	 * leave all lines masked. MINIX will install its own vectors
	 * (0x50/0x70) and unmask the appropriate lines.
	 */
	movb	$0x11, %al
	outb	%al, $0x20
	outb	%al, $0xa0
	movb	$0x50, %al
	outb	%al, $0x21
	movb	$0x70, %al
	outb	%al, $0xa1
	movb	$4, %al
	outb	%al, $0x21
	movb	$2, %al
	outb	%al, $0xa1
	movb	$1, %al
	outb	%al, $0x21
	outb	%al, $0xa1
	movb	$0xff, %al
	outb	%al, $0xa1
	outb	%al, $0x21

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
