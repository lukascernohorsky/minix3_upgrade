/* Native bounded diagnostic traces. No new access to user address spaces:
 * use the ordinary checked data_copy path and stop if it refuses. */
#include "kernel/kernel.h"
#include "native_stacktrace.h"
#include "bootstrap_paging.h"
#include <string.h>

enum amd64_trace_result
amd64_trace_frames(uintptr_t fp, uintptr_t low, uintptr_t high,
    uintptr_t pc_low, uintptr_t pc_high, amd64_trace_read read_frame,
    amd64_trace_emit emit, void *arg)
{
    if (!read_frame || !emit || low >= high || pc_low >= pc_high)
        return AMD64_TRACE_BOUNDS;
    for (unsigned i=0; fp && i<AMD64_TRACE_LIMIT; ++i) {
        uintptr_t pair[2];
        if ((fp & (sizeof(uintptr_t)-1)) || fp < low || fp >= high ||
            sizeof(pair) > high-fp)
            return AMD64_TRACE_BOUNDS;
        if (read_frame(arg,fp,pair)!=OK)
            return AMD64_TRACE_UNAVAILABLE;
        if (pair[1]<pc_low || pair[1]>=pc_high)
            return AMD64_TRACE_BOUNDS;
        emit(arg,pair[1]);
        if (pair[0] && (pair[0]<=fp || pair[0]-fp<sizeof(pair)))
            return AMD64_TRACE_BOUNDS;
        fp=pair[0];
    }
    return fp ? AMD64_TRACE_LIMIT_REACHED : AMD64_TRACE_END;
}

static int
read_kernel_frame(void *unused, uintptr_t fp, uintptr_t pair[2])
{
    /* The walker checks the complete two-word frame against a pinned kernel
     * stack before invoking this reader. No cross-stack links are followed. */
    (void)unused;
    memcpy(pair,(const void *)fp,2*sizeof(*pair));
    return OK;
}

static int
read_user_frame(void *arg, uintptr_t fp, uintptr_t pair[2])
{
    const struct proc *p=arg;
    return data_copy(p->p_endpoint,fp,KERNEL,(vir_bytes)pair,2*sizeof(*pair));
}

static void
print_frame(void *unused, uintptr_t pc)
{
    (void)unused;
    printf("0x%llx ",(unsigned long long)pc);
}

static void
print_result(enum amd64_trace_result result)
{
    switch (result) {
    case AMD64_TRACE_END: break;
    case AMD64_TRACE_BOUNDS: printf("(frame out of bounds) "); break;
    case AMD64_TRACE_UNAVAILABLE: printf("(stack unavailable) "); break;
    case AMD64_TRACE_LIMIT_REACHED: printf("(trace limit) "); break;
    }
    printf("\n");
}

void
util_stacktrace(void)
{
    uintptr_t low,high,sp,fp=(uintptr_t)__builtin_frame_address(0);
    uintptr_t pc=(uintptr_t)__builtin_return_address(0);
    __asm__ volatile("mov %%rsp,%0":"=r"(sp));
    /* Before a validated handoff or on a foreign stack, the actual caller
     * address remains useful; do not read an unrecognized frame chain. */
    if (!amd64_native_stack_bounds(sp,&low,&high)) {
        print_frame(NULL,pc);
        print_result(AMD64_TRACE_UNAVAILABLE);
        return;
    }
    print_result(amd64_trace_frames(fp,sp>low ? sp:low,high,
        UINT64_C(0xffff800000000000),UINTPTR_MAX,
        read_kernel_frame,print_frame,NULL));
}

void
proc_stacktrace(struct proc *p)
{
    const uintptr_t addr=(uintptr_t)p, begin=(uintptr_t)BEG_PROC_ADDR,
        end=(uintptr_t)END_PROC_ADDR;
    if (addr<begin || addr>=end || (addr-begin)%sizeof(*p) ||
        !proc_ptr_ok(p) || isemptyp(p)) {
        printf("(process context unavailable)\n");
        return;
    }

    printf("%s %d ",p->p_name,p->p_endpoint);
    print_frame(NULL,p->p_reg.pc);
    if (iskernelp(p)) {
        /* Only the current kernel stack may be inspected. */
        if (p==proc_addr(KERNEL)) util_stacktrace();
        else print_result(AMD64_TRACE_UNAVAILABLE);
        return;
    }

    /* Saved user contexts contain the complete native integer frame. Limit
     * any read to the user range above saved SP; data_copy remains the sole
     * authority for accessible mapped bytes. The bootstrap may deny reads. */
    if (!p->p_reg.sp || p->p_reg.sp>=kinfo.user_end ||
        !kinfo.user_end || kinfo.user_end>AMD64_BOOTSTRAP_LOW_END) {
        print_result(AMD64_TRACE_BOUNDS);
        return;
    }
    print_result(amd64_trace_frames(p->p_reg.fp,p->p_reg.sp,kinfo.user_end,
        1,kinfo.user_end,read_user_frame,print_frame,p));
}
