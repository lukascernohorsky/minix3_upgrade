/* Validate the actual kernel-owned user frame shape before a future IRET
 * backend. This is not a dispatcher and never invokes the return primitive. */
#include "../include/native_user_return.h"
#include "../include/paging_math.h"
#include <minix/endpoint.h>
#include <limits.h>

#define USER_RFLAGS_REQUIRED UINT64_C(0x202) /* fixed bit 1 and IF */
/* CF, fixed bit, PF, AF, ZF, SF, TF, IF, DF, OF, RF, AC, ID.
 * No IOPL, NT, VM, virtual interrupts or reserved bits. */
#define USER_RFLAGS_ALLOWED UINT64_C(0x250fd7)

static int
lower_user(uint64_t address)
{
    return address != 0 && address < AMD64_BOOTSTRAP_LOW_END;
}

int
minix_amd64_user_return_shape(const struct proc *rp,
    const struct stackframe_s *frame, endpoint_t expected)
{
    if (!rp || !proc_ptr_ok(rp) || rp->p_nr<0 || rp->p_nr>=NR_PROCS)
        return AMD64_USER_RETURN_PROCESS;
    if (frame != &rp->p_reg)
        return AMD64_USER_RETURN_FRAME;
    /* Check signed bounds before the legacy endpoint macros add task count. */
    if (expected<0 || expected>INT_MAX-MAX_NR_TASKS ||
        expected==ANY || expected==NONE || expected==SELF ||
        expected!=rp->p_endpoint || _ENDPOINT_P(expected)!=rp->p_nr ||
        _ENDPOINT_G(expected)>_ENDPOINT_MAX_GENERATION)
        return AMD64_USER_RETURN_ENDPOINT;
    if (!proc_is_runnable(rp))
        return AMD64_USER_RETURN_BLOCKED;
    if (frame->cs!=AMD64_NATIVE_UCODE || frame->ss!=AMD64_NATIVE_UDATA)
        return AMD64_USER_RETURN_SELECTOR;
    if ((frame->psw & USER_RFLAGS_REQUIRED)!=USER_RFLAGS_REQUIRED ||
        (frame->psw & ~USER_RFLAGS_ALLOWED))
        return AMD64_USER_RETURN_FLAGS;
    if (!lower_user(frame->pc) || !lower_user(frame->sp) ||
        (rp->p_seg.fs_base && !lower_user(rp->p_seg.fs_base)) ||
        (rp->p_seg.gs_base && !lower_user(rp->p_seg.gs_base)))
        return AMD64_USER_RETURN_ADDRESS;
    /* Baseline four-level, no PCID: CR3 is the physical aligned root,
     * within the architectural address field. Actual CPUID physical width,
     * ownership and mappings are VM responsibilities. */
    if (!rp->p_seg.p_cr3 || (rp->p_seg.p_cr3 & ~AMD64_BOOTSTRAP_PTE_ADDR))
        return AMD64_USER_RETURN_CR3;
    return AMD64_USER_RETURN_OK;
}
