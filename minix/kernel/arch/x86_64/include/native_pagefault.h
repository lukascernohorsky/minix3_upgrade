/* Native user page-fault frame and kernel-owned completion identity.
 * No page-table edit or user-supplied root is authorized here. */
#ifndef _MINIX_AMD64_NATIVE_PAGEFAULT_H
#define _MINIX_AMD64_NATIVE_PAGEFAULT_H
#define AMD64_NATIVE_PF_VECTOR 14
#define AMD64_NATIVE_EX_VECTOR 0
#define AMD64_NATIVE_EX_CS 24
#ifndef __ASSEMBLY__
#include <machine/stackframe.h>
#include <string.h>

#define AMD64_NATIVE_PF_PRESENT UINT64_C(1)
#define AMD64_NATIVE_PF_WRITE UINT64_C(2)
#define AMD64_NATIVE_PF_USER UINT64_C(4)
#define AMD64_NATIVE_PF_DATA_MASK UINT64_C(7)

struct amd64_native_fault_frame {
    reg_t gprs[AMD64_FRAME_PC/sizeof(reg_t)];
    reg_t vector, error, pc, cs, psw, sp, ss;
};
_Static_assert(offsetof(struct amd64_native_fault_frame,vector)==AMD64_FRAME_PC,
    "fault metadata follows saved GPRs");
_Static_assert(offsetof(struct amd64_native_fault_frame,cs)-AMD64_FRAME_PC==AMD64_NATIVE_EX_CS,
    "exception selector offset");
_Static_assert(sizeof(struct amd64_native_fault_frame)==AMD64_FRAME_BYTES+2*sizeof(reg_t),
    "fault vector and error are not part of the resumed frame");

/* Check the privilege transition before reading its additional SP/SS
 * words. Only ordinary data faults are handled in the first native path;
 * instruction-fetch and machine integrity exceptions retain their guard. */
static inline int
amd64_native_fault_normalize(const struct amd64_native_fault_frame *f,
    reg_t user_cs, reg_t user_ss, struct stackframe_s *out)
{
    if (!f || !out || f->vector!=AMD64_NATIVE_PF_VECTOR || f->cs!=user_cs ||
        !(f->error&AMD64_NATIVE_PF_USER) || (f->error&~AMD64_NATIVE_PF_DATA_MASK) ||
        f->ss!=user_ss) return 0;
    memcpy(out,f->gprs,AMD64_FRAME_PC);
    out->pc=f->pc; out->cs=f->cs; out->psw=f->psw;
    out->sp=f->sp; out->ss=f->ss;
    return 1;
}

enum amd64_native_fault_phase { AMD64_NATIVE_FAULT_NONE,
    AMD64_NATIVE_FAULT_WAIT, AMD64_NATIVE_FAULT_SIGNAL };
struct amd64_native_fault_record {
    int32_t endpoint;
    uint64_t root, address, error;
    enum amd64_native_fault_phase phase;
};
static inline int
amd64_native_fault_matches(const struct amd64_native_fault_record *r,
    int32_t endpoint, uint64_t root, enum amd64_native_fault_phase phase)
{
    return r && root && r->phase==phase && r->endpoint==endpoint && r->root==root;
}
static inline void
amd64_native_fault_forget(struct amd64_native_fault_record *r, int32_t endpoint)
{
    if (r->endpoint==endpoint) memset(r,0,sizeof(*r));
}
#endif
#endif
