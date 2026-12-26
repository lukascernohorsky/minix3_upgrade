#ifndef _MINIX_AMD64_NATIVE_FRAME_ASM_H
#define _MINIX_AMD64_NATIVE_FRAME_ASM_H

/* At entry RSP addresses the normalized five-word hardware frame.
 * No general register is clobbered during capture. The actual native
 * trap handler must remove any hardware exception code before using it. */
.macro MINIX_AMD64_PUSH_GPRS
	pushq %rax
	pushq %rcx
	pushq %rdx
	pushq %rbx
	pushq %rbp
	pushq %rsi
	pushq %rdi
	pushq %r8
	pushq %r9
	pushq %r10
	pushq %r11
	pushq %r12
	pushq %r13
	pushq %r14
	pushq %r15
.endm

/* RSP addresses struct stackframe_s. Afterwards RSP addresses RIP. */
.macro MINIX_AMD64_POP_GPRS
	popq %r15
	popq %r14
	popq %r13
	popq %r12
	popq %r11
	popq %r10
	popq %r9
	popq %r8
	popq %rdi
	popq %rsi
	popq %rbp
	popq %rbx
	popq %rdx
	popq %rcx
	popq %rax
.endm

#endif /* _MINIX_AMD64_NATIVE_FRAME_ASM_H */
