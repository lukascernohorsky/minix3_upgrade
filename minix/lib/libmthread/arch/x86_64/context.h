#ifndef MTHREAD_AMD64_CONTEXT_H
#define MTHREAD_AMD64_CONTEXT_H
/* Private cooperative context, independent of signal delivery and the
 * public ucontext ABI. Shared offsets are checked in context.c. */
#define MTC_RBX 0
#define MTC_RBP 8
#define MTC_R12 16
#define MTC_R13 24
#define MTC_R14 32
#define MTC_R15 40
#define MTC_RSP 48
#define MTC_RIP 56
#define MTC_MXCSR 64
#define MTC_FCW 68
#ifndef __ASSEMBLER__
#include <stddef.h>
#include <stdint.h>
struct mthread_native_context {
    uintptr_t rbx, rbp, r12, r13, r14, r15, rsp, rip;
    uint32_t mxcsr;
    uint16_t fcw, reserved;
};
int mthread_native_init(struct mthread_native_context *, void *, size_t, void (*)(void));
void mthread_native_swap(struct mthread_native_context *,
    const struct mthread_native_context *);
#endif
#endif
