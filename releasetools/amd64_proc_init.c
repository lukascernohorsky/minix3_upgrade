/* Host execution of the freestanding kernel's table initializer. */
#include "kernel/system.h"
#include <string.h>
#include "native_cpu_tables.h"

/* Only emulate the caller name copy. The test target remains stopped. */
int __wrap_data_copy(endpoint_t from, vir_bytes src, endpoint_t to, vir_bytes dst, size_t n)
{
    if (to != KERNEL || n != PROC_NAME_LEN-1) __builtin_trap();
    memcpy((void *)dst, (void *)src, n);
    return OK;
}
void panic(const char *fmt, ...) { __builtin_trap(); }
void __wrap_enqueue(struct proc *rp) { __builtin_trap(); }
void __wrap_dequeue(struct proc *rp) { (void)rp; __builtin_trap(); }
/* This fixture exercises proc initialization and rejected VMCTL requests,
 * never actual fault signal delivery. Fail if that path is reached. */
void __wrap_cause_sig(proc_nr_t nr,int signo) { (void)nr; (void)signo; __builtin_trap(); }
void save_fpu(struct proc *rp) { if (proc_used_fpu(rp)) __builtin_trap(); }
void __assert13(const char *file, int line, const char *func, const char *expr);
void __assert13(const char *file, int line, const char *func, const char *expr)
{ (void)file; (void)line; (void)func; (void)expr; __builtin_trap(); }

int main(void)
{
    proc_init();
    for (int n = -NR_TASKS; n < NR_PROCS; n++) {
        struct proc *rp = proc_addr(n);
        union fpu_state_u *f = rp->p_seg.fpu_state;
        if (rp->p_nr != n || rp->p_endpoint != _ENDPOINT(0,n) ||
            !isemptyp(rp) || rp->p_magic != PMAGIC) return 1;
        if (n < 0) {
            if (f || rp->p_reg.cs != AMD64_NATIVE_KCODE) return 2;
            continue;
        }
        if (!f || (uintptr_t)f % FPU_XFP_ALIGN ||
            f->xfp_regs.fp_control != 0x37f || f->xfp_regs.fp_mxcsr != 0x1f80 ||
            rp->p_reg.cs != AMD64_NATIVE_UCODE || rp->p_reg.ss != AMD64_NATIVE_UDATA ||
            rp->p_reg.psw != 0x202) return 3;
        for (int j = 0; j < n; j++)
            if (proc_addr(j)->p_seg.fpu_state == f) return 4;
        arch_set_secondary_ipc_return(rp, 0x123456789ULL);
        if (rp->p_reg.bx != 0x123456789ULL) return 5;
        rp->p_seg.p_cr3 = 0x100001000ULL;
        rp->p_seg.p_cr3_v = (uint64_t *)0x100003000ULL;
        rp->p_seg.p_cr3_pages = 16;
        rp->p_seg.p_cr3_phys_bits = 48;
        rp->p_seg.fs_base = 0x4000;
        rp->p_reg.dx = 1;
        char name[PROC_NAME_LEN] = "init";
        message m = { .m_type = 0 };
        rp->p_rts_flags = RTS_RECEIVING | RTS_PROC_STOP;
        m.m_lsys_krn_sys_exec.endpt = rp->p_endpoint;
        m.m_lsys_krn_sys_exec.name = (vir_bytes)name;
        m.m_lsys_krn_sys_exec.ip = 1ULL << 47;
        m.m_lsys_krn_sys_exec.stack = 0x200000010ULL;
        m.m_lsys_krn_sys_exec.ps_str = 0x300000020ULL;
        if (do_exec(rp, &m) != EINVAL || !RTS_ISSET(rp, RTS_RECEIVING)) return 8;
        m.m_lsys_krn_sys_exec.ip = 0x100000001ULL;
        if (do_exec(rp, &m) != OK || RTS_ISSET(rp, RTS_RECEIVING) ||
            strcmp(rp->p_name, name)) return 9;
        if (rp->p_reg.pc != 0x100000001ULL || rp->p_reg.sp != 0x200000010ULL ||
            rp->p_reg.bx != 0x300000020ULL || rp->p_reg.dx || rp->p_seg.fs_base ||
            rp->p_seg.p_cr3 != 0x100001000ULL || rp->p_seg.fpu_state != f ||
            rp->p_seg.p_cr3_v != (uint64_t *)0x100003000ULL ||
            rp->p_seg.p_cr3_pages != 16 || rp->p_seg.p_cr3_phys_bits != 48) return 7;
    }
    /* Real SYS_FORK must not copy native root ownership into a child. */
    struct proc *parent=proc_addr(0), *child=proc_addr(1);
    parent->p_rts_flags=RTS_RECEIVING|RTS_PROC_STOP;
    parent->p_priv=priv_addr(USER_PRIV_ID);
    child->p_rts_flags=RTS_SLOT_FREE;
    message fork={ .m_type=0 };
    fork.m_lsys_krn_sys_fork.endpt=parent->p_endpoint;
    fork.m_lsys_krn_sys_fork.slot=child->p_nr;
    fork.m_lsys_krn_sys_fork.flags=PFF_VMINHIBIT;
    parent->p_delivermsg_vir=UINT64_C(0x100000000);
    if (do_fork(parent,&fork)!=OK || child->p_seg.p_cr3 ||
        child->p_seg.p_cr3_v || child->p_seg.p_cr3_pages ||
        child->p_seg.p_cr3_phys_bits ||
        parent->p_seg.p_cr3_pages!=16 || parent->p_seg.p_cr3_phys_bits!=48 ||
        fork.m_krn_lsys_sys_fork.msgaddr!=parent->p_delivermsg_vir) return 10;
    int lost_inhibit=!RTS_ISSET(child,RTS_VMINHIBIT);
    child->p_rts_flags=RTS_SLOT_FREE;
    parent->p_delivermsg_vir=UINT64_C(0x100000001);
    fork.m_lsys_krn_sys_fork.endpt=parent->p_endpoint;
    fork.m_lsys_krn_sys_fork.slot=child->p_nr;
    fork.m_lsys_krn_sys_fork.flags=0;
    if (do_fork(parent,&fork)!=OK ||
        child->p_seg.p_cr3 || child->p_seg.p_cr3_pages ||
        fork.m_krn_lsys_sys_fork.msgaddr!=parent->p_delivermsg_vir) return 11;
    int spurious_inhibit=RTS_ISSET(child,RTS_VMINHIBIT);
    if (lost_inhibit || spurious_inhibit) return lost_inhibit && spurious_inhibit ? 21 : 12;
    fork.m_lsys_krn_sys_fork.endpt=parent->p_endpoint;
    fork.m_lsys_krn_sys_fork.slot=NR_PROCS;
    if (do_fork(parent,&fork)!=EINVAL) return 13;
    fork.m_lsys_krn_sys_fork.slot=-1;
    if (do_fork(parent,&fork)!=EINVAL) return 14;
    /* The real common VMCTL entry enforces caller and cannot bypass
     * the unqualified native address-space release lifecycle. */
    struct proc *vm=proc_addr(VM_PROC_NR);
    parent->p_rts_flags|=RTS_VMINHIBIT|RTS_BOOTINHIBIT;
    message ctl={ .m_type=0 };
    ctl.SVMCTL_WHO=parent->p_endpoint;
    ctl.SVMCTL_PARAM=VMCTL_GET_PDBR;
    if (do_vmctl(parent,&ctl)!=EPERM || do_vmctl(vm,&ctl)!=OK ||
        ctl.SVMCTL_PDBR!=parent->p_seg.p_cr3) return 15;
    ctl.SVMCTL_PARAM=VMCTL_VMINHIBIT_CLEAR;
    if (do_vmctl(vm,&ctl)!=ENOTSUP || !RTS_ISSET(parent,RTS_VMINHIBIT)) return 16;
    ctl.SVMCTL_PARAM=VMCTL_BOOTINHIBIT_CLEAR;
    if (do_vmctl(vm,&ctl)!=ENOTSUP || !RTS_ISSET(parent,RTS_BOOTINHIBIT)) return 17;
    ctl.SVMCTL_PARAM=VMCTL_CLEARMAPCACHE;
    if (do_vmctl(vm,&ctl)!=EINVAL) return 18;
    ctl.SVMCTL_WHO=SELF;
    if (do_vmctl(parent,&ctl)!=EPERM || do_vmctl(vm,&ctl)!=EBUSY) return 19;
    for (int i = 0; i < NR_SYS_PROCS; i++)
        if (priv_addr(i)->s_id != i || priv_addr(i)->s_proc_nr != NONE) return 6;
    return 0;
}
