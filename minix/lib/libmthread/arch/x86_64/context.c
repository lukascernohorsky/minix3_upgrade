#include "context.h"
#include <string.h>
#define MTC_ASSERT(field, offset) _Static_assert(offsetof(struct mthread_native_context,field)==offset, "context offset")
MTC_ASSERT(rbx,MTC_RBX); MTC_ASSERT(rbp,MTC_RBP); MTC_ASSERT(r12,MTC_R12);
MTC_ASSERT(r13,MTC_R13); MTC_ASSERT(r14,MTC_R14); MTC_ASSERT(r15,MTC_R15);
MTC_ASSERT(rsp,MTC_RSP); MTC_ASSERT(rip,MTC_RIP);
MTC_ASSERT(mxcsr,MTC_MXCSR); MTC_ASSERT(fcw,MTC_FCW);
_Static_assert(sizeof(uintptr_t)==8, "native LP64 context");
extern void mthread_native_returned(void);

int
mthread_native_init(struct mthread_native_context *ctx, void *base,
    size_t size, void (*entry)(void))
{
    uintptr_t low=(uintptr_t)base, high;
    if (!ctx || !low || !entry || size>UINTPTR_MAX-low) return -1;
    high=(low+size)&~(uintptr_t)15;
    /* Leave the ABI red zone and an aligned entry return slot. */
    if (high<low || high-low<128+sizeof(uintptr_t)) return -1;
    memset(ctx,0,sizeof(*ctx));
    ctx->rsp=high-sizeof(uintptr_t);
    ctx->rip=(uintptr_t)entry;
    *(uintptr_t *)ctx->rsp=(uintptr_t)mthread_native_returned;
    /* Inherit the current FP control environment; vector and FP data
     * registers remain caller-saved, as in an ordinary SysV call. */
    __asm__ volatile("stmxcsr %0" : "=m"(ctx->mxcsr));
    __asm__ volatile("fnstcw %0" : "=m"(ctx->fcw));
    return 0;
}
