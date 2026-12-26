/*
 * Native long-mode user interrupt boundary, no hardware error code.
 * NOT wired into the IDT or production kernel: requires kernel stack/TSS,
 * GS-base setup, a real dispatch and checked return backend. All user GPRs
 * are captured before invoking C; the kernel owns the returned frame.
 */
#define __ASSEMBLY__ 1
#include <machine/stackframe.h>
#include "../include/native_frame_asm.h"

.text
.globl minix_amd64_user_entry_noerr
.type minix_amd64_user_entry_noerr,@function
minix_amd64_user_entry_noerr:
	/* Entry via jump from a user-origin no-error interrupt gate only.
	 * Saved CS is the second hardware word. Reject other origins. */
	testb $1, 8(%rsp)
	jz .Lunsupported
	testb $2, 8(%rsp)
	jz .Lunsupported
	MINIX_AMD64_PUSH_GPRS
	swapgs
	cld
	movq %rsp, %rdi
	andq $-16, %rsp
	/* The future real dispatcher owns and validates the return frame. */
	call minix_amd64_dispatch_user_frame
	testq %rax, %rax
	jz .Lunsupported
	movq %rax, %rdi
	jmp minix_amd64_return_checked_frame
.Lunsupported:
	ud2
.size minix_amd64_user_entry_noerr, .-minix_amd64_user_entry_noerr

/* The external checked-return backend must validate canonical user
 * addresses, selectors, RFLAGS, process ownership and GS state, and
 * handle IRET faults. This low-level primitive is not a public syscall. */
.globl minix_amd64_iret_frame
.type minix_amd64_iret_frame,@function
minix_amd64_iret_frame:
	movq %rdi, %rsp
	MINIX_AMD64_POP_GPRS
	swapgs
	iretq
.size minix_amd64_iret_frame, .-minix_amd64_iret_frame
.section .note.GNU-stack,"",@progbits
