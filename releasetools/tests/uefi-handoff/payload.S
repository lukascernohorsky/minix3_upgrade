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
	movb	$0x48, %al
	outb	%al, $0xe9
	movl	$0x10, %eax
	jmp	.Lexit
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
