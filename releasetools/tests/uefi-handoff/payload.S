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
	cmpl	$0x1234abcd, (%ebx)
	jne	.Lfail
	testl	$15, %esp
	jnz	.Lfail
	leal	8192(%ebx), %eax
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
