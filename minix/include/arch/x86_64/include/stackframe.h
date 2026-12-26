#ifndef _MINIX_AMD64_STACK_FRAME_H
#define _MINIX_AMD64_STACK_FRAME_H

/*
 * AMD64 general-purpose saved register frame. Intel SDM, Vol. 3A:
 * long-mode interrupt stack frame uses 8-byte RIP, CS, RFLAGS, RSP, SS.
 * The MINIX software save/restore macros put 15 GPRs immediately before
 * that hardware frame; no selector-base or FPU image is implied.
 * This is the same record copied by GET_REGS once native entry is wired.
 */
#define AMD64_FRAME_R15        0
#define AMD64_FRAME_R14        8
#define AMD64_FRAME_R13       16
#define AMD64_FRAME_R12       24
#define AMD64_FRAME_R11       32
#define AMD64_FRAME_R10       40
#define AMD64_FRAME_R9        48
#define AMD64_FRAME_R8        56
#define AMD64_FRAME_DI        64
#define AMD64_FRAME_SI        72
#define AMD64_FRAME_FP        80
#define AMD64_FRAME_BX        88
#define AMD64_FRAME_DX        96
#define AMD64_FRAME_CX       104
#define AMD64_FRAME_RETREG   112
#define AMD64_FRAME_PC       120
#define AMD64_FRAME_CS       128
#define AMD64_FRAME_PSW      136
#define AMD64_FRAME_SP       144
#define AMD64_FRAME_SS       152
#define AMD64_FRAME_BYTES    160
#define AMD64_HW_FRAME_BYTES  40

#ifndef __ASSEMBLY__
#include <sys/types.h>
#include <sys/stdint.h>
#include <stddef.h>

typedef uint64_t reg_t;

struct stackframe_s {
	reg_t r15, r14, r13, r12, r11, r10, r9, r8;
	reg_t di, si, fp, bx, dx, cx, retreg;
	reg_t pc, cs, psw, sp, ss;
};

#define AMD64_FRAME_ASSERT(f, offset) \
    typedef int amd64_frame_offset_##f[(offsetof(struct stackframe_s, f) == (offset)) ? 1 : -1]
AMD64_FRAME_ASSERT(r15, AMD64_FRAME_R15);
AMD64_FRAME_ASSERT(r14, AMD64_FRAME_R14);
AMD64_FRAME_ASSERT(r13, AMD64_FRAME_R13);
AMD64_FRAME_ASSERT(r12, AMD64_FRAME_R12);
AMD64_FRAME_ASSERT(r11, AMD64_FRAME_R11);
AMD64_FRAME_ASSERT(r10, AMD64_FRAME_R10);
AMD64_FRAME_ASSERT(r9, AMD64_FRAME_R9);
AMD64_FRAME_ASSERT(r8, AMD64_FRAME_R8);
AMD64_FRAME_ASSERT(di, AMD64_FRAME_DI);
AMD64_FRAME_ASSERT(si, AMD64_FRAME_SI);
AMD64_FRAME_ASSERT(fp, AMD64_FRAME_FP);
AMD64_FRAME_ASSERT(bx, AMD64_FRAME_BX);
AMD64_FRAME_ASSERT(dx, AMD64_FRAME_DX);
AMD64_FRAME_ASSERT(cx, AMD64_FRAME_CX);
AMD64_FRAME_ASSERT(retreg, AMD64_FRAME_RETREG);
AMD64_FRAME_ASSERT(pc, AMD64_FRAME_PC);
AMD64_FRAME_ASSERT(cs, AMD64_FRAME_CS);
AMD64_FRAME_ASSERT(psw, AMD64_FRAME_PSW);
AMD64_FRAME_ASSERT(sp, AMD64_FRAME_SP);
AMD64_FRAME_ASSERT(ss, AMD64_FRAME_SS);
typedef int amd64_frame_size[(sizeof(struct stackframe_s) == AMD64_FRAME_BYTES) ? 1 : -1];
#undef AMD64_FRAME_ASSERT
#endif /* !__ASSEMBLY__ */

#endif /* _MINIX_AMD64_STACK_FRAME_H */
