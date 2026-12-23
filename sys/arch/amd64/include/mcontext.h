/*	$NetBSD: mcontext.h,v 1.24.2.1 2026/07/19 15:57:26 martin Exp $	*/

/*-
 * Copyright (c) 1999 The NetBSD Foundation, Inc.
 * All rights reserved.
 *
 * This code is derived from software contributed to The NetBSD Foundation
 * by Klaus Klein.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE NETBSD FOUNDATION, INC. AND CONTRIBUTORS
 * ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
 * TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL THE FOUNDATION OR CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#ifndef _AMD64_MCONTEXT_H_
#define _AMD64_MCONTEXT_H_

#if !defined(__x86_64__) || !defined(__LP64__)
#error "Native amd64 mcontext requires the x86-64 LP64 data model"
#endif
#if defined(_KERNEL) || defined(_STANDALONE)
#error "Native amd64 kernel/standalone context ABI not qualified"
#endif

#include <sys/cdefs.h>

/*
 * Public native userland context storage, following the general-register
 * order in pinned NetBSD 11 amd64 frame_regs.h. This is not a MINIX kernel
 * trapframe or a signal-delivery ABI. No mixed-bitness context.
 */
enum {
	_REG_RDI = 0, _REG_RSI, _REG_RDX, _REG_RCX, _REG_R8, _REG_R9,
	_REG_R10, _REG_R11, _REG_R12, _REG_R13, _REG_R14, _REG_R15,
	_REG_RBP, _REG_RBX, _REG_RAX, _REG_GS, _REG_FS, _REG_ES,
	_REG_DS, _REG_TRAPNO, _REG_ERR, _REG_RIP, _REG_CS, _REG_RFLAGS,
	_REG_RSP, _REG_SS, _NGREG
};

typedef unsigned long __greg_t;
typedef __greg_t __gregset_t[_NGREG];

#define _REG_URSP _REG_RSP
#define _REG_RFL _REG_RFLAGS

/* Opaque fixed-size storage. Do not advertise XSAVE or a live FPU backend. */
typedef union {
	char __fxsave[512] __aligned(8);
} __fpregset_t;

typedef struct {
	__gregset_t __gregs;
	__greg_t _mc_tlsbase;
	__fpregset_t __fpregs;
} mcontext_t;

#define _UC_UCONTEXT_ALIGN (~0xf)
#define __UCONTEXT_SIZE 784

/*
 * MINIX owns the common _UC_* flags. The NetBSD-specific signal and XSAVE
 * flag definitions, context accessors and restoration routines are not
 * imported before the native kernel/PM context protocol is qualified.
 */
#endif /* _AMD64_MCONTEXT_H_ */
