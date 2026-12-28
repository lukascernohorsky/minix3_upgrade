/*	$NetBSD: signal.h,v 1.13 2021/10/27 04:45:42 thorpej Exp $	*/

/*
 * Copyright (c) 1982, 1986, 1989, 1991 Regents of the University of California.
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 * 3. Neither the name of the University nor the names of its contributors
 *    may be used to endorse or promote products derived from this software
 *    without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE REGENTS AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE REGENTS OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 *	@(#)signal.h	7.16 (Berkeley) 3/17/91
 */

#ifndef _AMD64_SIGNAL_H_
#define _AMD64_SIGNAL_H_

#if !defined(__x86_64__) || !defined(__LP64__)
#error "Native amd64 signal requires the x86-64 LP64 data model"
#endif
#if defined(_KERNEL) || defined(_STANDALONE)
#error "Native amd64 kernel/standalone signal ABI not qualified"
#endif

#include <sys/featuretest.h>

typedef int sig_atomic_t;

#if defined(_NETBSD_SOURCE)
#include <x86/trap.h>
#include <machine/mcontext.h>
#endif

#if defined(__minix) && defined(_NETBSD_SOURCE)
#include <sys/sigtypes.h>
#include <machine/stackframe.h>
#include <machine/fpu.h>

/* MINIX native signal ABI. The kernel saves the complete integer frame,
 * TLS bases and baseline FXSAVE64 state, including the 128-byte SysV red
 * zone below the interrupted stack pointer. This is not NetBSD siginfo. */
#define SC_MAGIC 0xc0ffee64u
#define SC_AMD64_FPU 1u
struct sigcontext {
    sigset_t sc_mask;
    uint64_t sc_magic, sc_flags;
    struct stackframe_s sc_reg;
    uint64_t sc_fs_base, sc_gs_base;
    union fpu_state_u sc_fpu_state;
};
__BEGIN_DECLS
int sigreturn(struct sigcontext *);
__END_DECLS
#endif

#endif /* _AMD64_SIGNAL_H_ */
