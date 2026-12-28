/* Serialized VM and RS bootstrap. Root and leaf ownership are pinned from
 * admission until the bootstrap dispatcher is retired. No demand paging. */
#include "kernel/kernel.h"
#include "native_boot_vm.h"
#include "native_cpu_tables.h"
#include "native_handoff.h"
#include "bootstrap_paging.h"
#include <string.h>
#include <minix/safecopies.h>
#include <minix/rs.h>

static int
switch_user(struct proc *p, int enter)
{
    if (p==proc_addr(VM_PROC_NR)) return amd64_kernel_boot_switch_vm(enter);
    if (p==proc_addr(RS_PROC_NR)) return amd64_boot_switch_service(p,enter);
    return EINVAL;
}

static int
check_range(struct proc *p, vir_bytes va, size_t n, int write)
{
    if (!p || (p!=proc_addr(VM_PROC_NR) && p!=proc_addr(RS_PROC_NR)) ||
        !amd64_boot_kernel_active() ||
        !va || va>=kinfo.user_end || n>kinfo.user_end-va)
        return EFAULT;
    while (n) {
        phys_bytes pa;
        uint64_t entry;
        if (vm_lookup(p,va,&pa,&entry)!=OK ||
            (write && !(entry&AMD64_BOOTSTRAP_PTE_WRITE)))
            return EFAULT;
        size_t chunk=AMD64_BOOTSTRAP_PAGE_SIZE-(va&(AMD64_BOOTSTRAP_PAGE_SIZE-1));
        if (chunk>=n) break;
        va+=chunk;
        n-=chunk;
    }
    return OK;
}

/* Validate all pages before the first write. The kernel side must be a
 * trusted supervisor object mapped in both roots (including RSP0). */
static int
copy_vm(struct proc *p, vir_bytes va, void *kernel, size_t n, int write)
{
    if (!kernel || check_range(p,va,n,write)!=OK) return EFAULT;
    uint64_t cr4;
    __asm__ volatile("mov %%cr4,%0":"=r"(cr4));
    if (cr4&(UINT64_C(1)<<21)) return ENOTSUP; /* no SMAP override */
    int peer=p!=get_cpulocal_var(proc_ptr);
    if ((peer ? amd64_boot_switch_peer(p,1) : switch_user(p,1))!=OK)
        return EFAULT;
    if (write) memcpy((void *)va,kernel,n);
    else memcpy(kernel,(void *)va,n);
    if ((peer ? amd64_boot_switch_peer(p,0) : switch_user(p,0))!=OK)
        panic("VM copy root restore");
    return OK;
}

int
copy_msg_from_user(message *src, message *dst)
{
    return copy_vm(get_cpulocal_var(proc_ptr),(vir_bytes)src,dst,sizeof(*dst),0);
}

int
copy_msg_to_user(message *src, message *dst)
{
    return copy_vm(get_cpulocal_var(proc_ptr),(vir_bytes)dst,src,sizeof(*src),1);
}

static vir_bytes boot_rs_priv_input;
static vir_bytes boot_rs_diag_input;
static size_t boot_rs_diag_length;
/* Serialized call scopes. The existing IPC and safecopy handlers remain
 * authoritative for flags, endpoint generation, masks, and grant rights. */
static int boot_ipc_op, boot_vm_grant;
static vir_bytes boot_senda_table;
static size_t boot_senda_count;

static int
entry_in_table(vir_bytes address, size_t bytes, vir_bytes base,
    size_t count, size_t entry)
{
    return base && count && count<=SIZE_MAX/entry && bytes==entry &&
        address>=base && !( (address-base)%entry ) &&
        (address-base)/entry<count;
}

static int
async_entry(struct proc *owner, vir_bytes address, size_t n)
{
    if (boot_ipc_op==SENDA && owner==get_cpulocal_var(proc_ptr))
        return entry_in_table(address,n,boot_senda_table,boot_senda_count,
            sizeof(asynmsg_t));
    if (boot_ipc_op!=RECEIVE && boot_ipc_op!=SENDREC) return 0;
    if (owner==get_cpulocal_var(proc_ptr) || !priv(owner) ||
        priv(owner)->s_asynendpoint!=owner->p_endpoint ||
        priv(owner)->s_asynsize>16*(NR_TASKS+NR_PROCS)) return 0;
    return entry_in_table(address,n,priv(owner)->s_asyntab,
        priv(owner)->s_asynsize,sizeof(asynmsg_t));
}

static int
preflight_senda(struct proc *p, struct proc *peer, vir_bytes table, size_t count)
{
    if (count>16*(NR_TASKS+NR_PROCS)) return EDOM;
    if (!count) return OK;
    if (check_range(p,table,count*sizeof(asynmsg_t),1)!=OK) return EFAULT;
    for (size_t i=0;i<count;++i) {
        asynmsg_t entry;
        if (copy_vm(p,table+i*sizeof(entry),&entry,sizeof(entry),0)!=OK)
            return EFAULT;
        if (entry.flags && !(entry.flags&AMF_DONE) &&
            entry.dst!=peer->p_endpoint) return ENOTSUP;
    }
    return OK;
}


int
data_copy_vmcheck(struct proc *caller, endpoint_t from, vir_bytes src,
    endpoint_t to, vir_bytes dst, size_t n)
{
    struct proc *p=get_cpulocal_var(proc_ptr);
    if (!p || p!=caller || (p!=proc_addr(VM_PROC_NR) && p!=proc_addr(RS_PROC_NR))) return EFAULT;
    struct proc *peer=p==proc_addr(VM_PROC_NR) ? proc_addr(RS_PROC_NR) :
        proc_addr(VM_PROC_NR);
    if (from==KERNEL && to==p->p_endpoint)
        return copy_vm(p,dst,(void *)src,n,1);
    /* Common pending asynchronous delivery can update the blocked peer's
     * registered entry, but cannot address any other peer memory. */
    if (from==KERNEL && to==peer->p_endpoint && async_entry(peer,dst,n))
        return copy_vm(peer,dst,(void *)src,n,1);
    if (to==KERNEL && from==peer->p_endpoint &&
        (async_entry(peer,src,n) ||
         (boot_vm_grant && p==proc_addr(VM_PROC_NR) && priv(peer) &&
          priv(peer)->s_grant_endpoint==peer->p_endpoint &&
          priv(peer)->s_grant_entries>0 &&
          entry_in_table(src,n,priv(peer)->s_grant_table,
             (size_t)priv(peer)->s_grant_entries,sizeof(cp_grant_t)))))
        return copy_vm(peer,src,(void *)dst,n,0);
    if (to==KERNEL && from==p->p_endpoint &&
        (p==proc_addr(VM_PROC_NR) || async_entry(p,src,n) ||
         (p==proc_addr(RS_PROC_NR) && boot_rs_priv_input &&
          src==boot_rs_priv_input && n==sizeof(struct priv)) ||
         (p==proc_addr(RS_PROC_NR) && boot_rs_diag_input &&
          src==boot_rs_diag_input && n==boot_rs_diag_length)))
        return copy_vm(p,src,(void *)dst,n,0);
    return EFAULT;
}

static int
deliver_boot_message(struct proc *p)
{
    if (!(p->p_misc_flags&MF_DELIVERMSG)) return OK;
    if (copy_msg_to_user(&p->p_delivermsg,(message *)p->p_delivermsg_vir)!=OK)
        return EFAULT;
    p->p_delivermsg.m_source=NONE;
    p->p_misc_flags&=~(MF_DELIVERMSG|MF_MSGFAILED);
    return OK;
}

/* Only the two privileged boot endpoints may run. Both share the same
 * supervisor mappings and TSS stack. A blocking call must save the full
 * frame before another trap can overwrite that stack. */
struct stackframe_s *
amd64_boot_resume(void)
{
    struct proc *p=amd64_boot_pick();
    if (!p || (p!=proc_addr(VM_PROC_NR) && p!=proc_addr(RS_PROC_NR)) ||
        !proc_is_runnable(p) || !priv(p) || !amd64_boot_kernel_active())
        panic("no eligible boot peer");
    get_cpulocal_var(proc_ptr)=p;
    if (deliver_boot_message(p)!=OK) panic("boot IPC delivery");
    if (p->p_reg.cs!=AMD64_NATIVE_UCODE || p->p_reg.ss!=AMD64_NATIVE_UDATA ||
        !p->p_reg.pc || !p->p_reg.sp || p->p_reg.pc>=kinfo.user_end ||
        p->p_reg.sp>=kinfo.user_end || (p->p_reg.psw&0x37000))
        panic("bad boot peer frame");
    phys_bytes pa;
    uint64_t leaf;
    if (vm_lookup(p,p->p_reg.pc,&pa,&leaf)!=OK ||
        (leaf&(AMD64_BOOTSTRAP_PTE_NX|AMD64_BOOTSTRAP_PTE_WRITE)) ||
        vm_lookup(p,p->p_reg.sp,&pa,&leaf)!=OK ||
        !(leaf&AMD64_BOOTSTRAP_PTE_NX) || !(leaf&AMD64_BOOTSTRAP_PTE_WRITE))
        panic("invalid boot resume mapping");
    p->p_reg.psw|=(reg_t)0x200;
    if (switch_user(p,1)!=OK) panic("boot peer switch");
    return &p->p_reg;
}

static struct proc *
boot_rs_target(struct proc *caller, endpoint_t endpoint)
{
    int nr;
    if (endpoint==SELF) endpoint=caller->p_endpoint;
    if (!isokendpt(endpoint,&nr) || nr<0 || nr>=NR_BOOT_MODULES)
        return NULL;
    struct proc *target=proc_addr(nr);
    if (!target->p_seg.p_cr3 || RTS_ISSET(target,RTS_BOOTINHIBIT|RTS_VMINHIBIT))
        return NULL;
    return target;
}

/* Only the ordinary fresh-start operations already needed by production
 * RS. The common dispatch checks the caller's kernel-call privilege mask.
 * No general process memory access or grant consumption is enabled here. */
static int
boot_rs_request_allowed(struct proc *p, const message *m)
{
    switch (m->m_type) {
    case SYS_GETINFO:
        switch (m->m_lsys_krn_sys_getinfo.request) {
        case GET_WHOAMI: return OK;
        case GET_HZ:
            return m->m_lsys_krn_sys_getinfo.val_len==sizeof(system_hz) ? OK : EINVAL;
        case GET_IMAGE:
            /* sys_getimage advertises length zero (legacy full-table API). */
            if (m->m_lsys_krn_sys_getinfo.val_len!=0 &&
                m->m_lsys_krn_sys_getinfo.val_len!=sizeof(image)) return EINVAL;
            return check_range(p,m->m_lsys_krn_sys_getinfo.val_ptr,sizeof(image),1);
        case GET_PRIV: {
            struct proc *target=boot_rs_target(p,m->m_lsys_krn_sys_getinfo.val_len2_e);
            if (!target || !priv(target) || priv(target)->s_proc_nr!=proc_nr(target))
                return EINVAL;
            if (m->m_lsys_krn_sys_getinfo.val_len!=0 &&
                m->m_lsys_krn_sys_getinfo.val_len!=sizeof(struct priv)) return EINVAL;
            return check_range(p,m->m_lsys_krn_sys_getinfo.val_ptr,sizeof(struct priv),1);
        }
        case GET_MONPARAMS:
            return m->m_lsys_krn_sys_getinfo.val_len>0 ? OK : EINVAL;
        default: return ENOTSUP;
        }
    case SYS_TIMES:
        return (m->m_lsys_krn_sys_times.endpt==SELF ||
                m->m_lsys_krn_sys_times.endpt==NONE) ? OK : ENOTSUP;
    case SYS_PRIVCTL: {
        struct proc *target=boot_rs_target(p,m->m_lsys_krn_sys_privctl.endpt);
        struct priv requested;
        vir_bytes address=m->m_lsys_krn_sys_privctl.arg_ptr;
        if (!(priv(p)->s_flags&ROOT_SYS_PROC) || !target ||
            target==p || target==proc_addr(VM_PROC_NR) ||
            !RTS_ISSET(target,RTS_NO_PRIV) || !RTS_ISSET(target,RTS_NO_QUANTUM) ||
            m->m_lsys_krn_sys_privctl.request!=SYS_PRIV_SET_SYS ||
            copy_vm(p,address,&requested,sizeof(requested),0)!=OK ||
            requested.s_id!=static_priv_id(proc_nr(target)) ||
            (requested.s_flags&(DYN_PRIV_ID|ROOT_SYS_PROC)))
            return EPERM;
        /* The normal handler reads this exact caller-owned object once.
         * Its existing processing and permission checks remain authoritative. */
        boot_rs_priv_input=address;
        return OK;
    }
    case SYS_DIAGCTL: {
        int length=m->m_lsys_krn_sys_diagctl.len;
        vir_bytes address=m->m_lsys_krn_sys_diagctl.buf;
        /* Only the common caller-owned diagnostic byte stream during
         * serialized startup, never stacktrace or signal registration. */
        if (m->m_lsys_krn_sys_diagctl.code!=DIAGCTL_CODE_DIAG ||
            !(priv(p)->s_flags&ROOT_SYS_PROC) || length<1 ||
            length>DIAG_BUFSIZE ||
            check_range(p,address,(size_t)length,0)!=OK)
            return EINVAL;
        boot_rs_diag_input=address;
        boot_rs_diag_length=(size_t)length;
        return OK;
    }
    case SYS_STATECTL:
        return m->m_lsys_krn_sys_statectl.request==SYS_STATE_CLEAR_IPC_FILTERS &&
            !m->m_lsys_krn_sys_statectl.address &&
            !m->m_lsys_krn_sys_statectl.length ? OK : ENOTSUP;
    case SYS_SETGRANT: {
        int count=m->m_lsys_krn_sys_setgrant.size;
        if (count<=0 || count>GRANT_MAX_IDX) return EINVAL;
        return check_range(p,m->m_lsys_krn_sys_setgrant.addr,
            (size_t)count*sizeof(cp_grant_t),0);
    }
    default: return ENOTSUP;
    }
}

struct stackframe_s *
amd64_boot_dispatch_kcall(struct stackframe_s *f, int ipc)
{
    struct proc *p=get_cpulocal_var(proc_ptr);
    struct proc *vm=proc_addr(VM_PROC_NR), *rs=proc_addr(RS_PROC_NR);
    if ((p!=vm && p!=rs) || f->cs!=AMD64_NATIVE_UCODE ||
        f->ss!=AMD64_NATIVE_UDATA || (f->psw&0x37200)!=0x200 ||
        f->pc>=kinfo.user_end || f->sp>=kinfo.user_end ||
        switch_user(p,0)!=OK)
        panic("invalid boot kernel call frame");
#ifdef MINIX_AMD64_REAL_VM_ENTRY
    extern void amd64_test_real_vm_progress(struct proc *, int);
    amd64_test_real_vm_progress(p,0);
#endif
    if (ipc) {
        reg_t op=f->retreg;
        struct proc *peer=p==vm ? rs : vm;
        int receive=op==RECEIVE || op==SENDREC;
        /* The production VM enters SEF with RECEIVE(ANY). This is only
         * a receive selector; sending still requires the specific peer.
         * Keep root, privilege, buffer and readiness checks below. */
        if (op==SENDA) {
            int admission=preflight_senda(p,peer,f->si,f->di);
            if (admission==OK) {
                boot_ipc_op=SENDA;
                boot_senda_count=f->di;
                boot_senda_table=f->si;
                admission=do_ipc(op,f->di,f->si);
                boot_ipc_op=0;
                boot_senda_table=0;
                boot_senda_count=0;
            }
            f->retreg=admission;
        } else if (receive && (((endpoint_t)f->di!=peer->p_endpoint &&
            !(op==RECEIVE && (endpoint_t)f->di==ANY)) ||
            !peer->p_seg.p_cr3 || !priv(peer) ||
            (op==RECEIVE && !proc_is_runnable(peer) &&
             !get_sys_bit(priv(p)->s_asyn_pending,priv(peer)->s_id)) ||
            (op==SENDREC && (peer->p_rts_flags!=RTS_RECEIVING ||
             (peer->p_getfrom_e!=p->p_endpoint && peer->p_getfrom_e!=ANY))))) {
            f->retreg=(reg_t)ENOTREADY;
            f->bx=0;
        } else if (receive && check_range(p,f->si,sizeof(message),1)!=OK) {
            f->retreg=(reg_t)EFAULT;
            f->bx=0;
        } else if (op==MINIX_KERNINFO || op==SENDNB || receive) {
            reg_t saved_bx=p->p_reg.bx;
            p->p_reg.bx=0;
            boot_ipc_op=op;
            f->retreg=(reg_t)do_ipc(op,f->di,f->si);
            boot_ipc_op=0;
            f->bx=p->p_reg.bx;
            if (!proc_is_runnable(p)) {
                if (!receive || !RTS_ISSET(p,RTS_RECEIVING) ||
                    !proc_is_runnable(peer)) panic("unexpected boot IPC wait");
                p->p_reg=*f;
                return amd64_boot_resume();
            }
            p->p_reg.bx=saved_bx;
            if (deliver_boot_message(p)!=OK) panic("immediate boot IPC delivery");
        } else {
            f->retreg=(reg_t)ENOTSUP;
            f->bx=0;
        }
    } else {
        message request;
        if (check_range(p,f->di,sizeof(message),1)!=OK)
            panic("invalid boot kernel call buffer");
        boot_rs_priv_input=0;
        boot_rs_diag_input=0;
        boot_rs_diag_length=0;
        if (copy_msg_from_user((message *)f->di,&request)!=OK)
            panic("invalid boot kernel request");
        if (p==rs) {
            int admission=boot_rs_request_allowed(p,&request);
            if (admission!=OK) {
#ifdef MINIX_AMD64_REAL_RS_ENTRY
                extern void amd64_test_real_rs_rejected(const message *, int);
                amd64_test_real_rs_rejected(&request,admission);
#endif
                panic("unsupported early RS kernel call");
            }
        }
        if (p!=rs && (request.m_type==SYS_PRIVCTL ||
            request.m_type==SYS_DIAGCTL))
            panic("unsupported early VM privilege or diagnostic call");
        /* VM's fresh SEF callback reads RS's published process table via
         * a real grant. Do not allow arbitrary cross-root virtual copies. */
        boot_vm_grant=p==vm && request.m_type==SYS_SAFECOPYFROM &&
            request.m_lsys_kern_safecopy.from_to==rs->p_endpoint &&
            request.m_lsys_kern_safecopy.bytes<=NR_SYS_PROCS*sizeof(struct rprocpub);
        kernel_call((message *)f->di,p);
        boot_vm_grant=0;
        boot_rs_priv_input=0;
        boot_rs_diag_input=0;
        boot_rs_diag_length=0;
        f->retreg=0;
#ifdef MINIX_AMD64_REAL_RS_ENTRY
        if (p==rs) {
            message reply;
            int data_verified=1;
            extern void amd64_test_real_rs_result(struct proc *, const message *,
                const message *, int);
            if (copy_msg_from_user((message *)f->di,&reply)!=OK)
                panic("real RS reply copy");
            if (request.m_type==SYS_GETINFO && reply.m_type==OK) {
                switch (request.m_lsys_krn_sys_getinfo.request) {
                case GET_HZ: {
                    unsigned hz;
                    data_verified=copy_vm(p,request.m_lsys_krn_sys_getinfo.val_ptr,
                        &hz,sizeof(hz),0)==OK && hz==system_hz;
                    break;
                }
                case GET_PRIV: {
                    struct proc *target=boot_rs_target(p,request.m_lsys_krn_sys_getinfo.val_len2_e);
                    static struct priv observed;
                    data_verified=target && priv(target) &&
                        copy_vm(p,request.m_lsys_krn_sys_getinfo.val_ptr,
                            &observed,sizeof(observed),0)==OK &&
                        !memcmp(&observed,priv(target),sizeof(observed));
                    break;
                }
                case GET_IMAGE: {
                    static struct boot_image received[NR_BOOT_PROCS];
                    data_verified=copy_vm(p,request.m_lsys_krn_sys_getinfo.val_ptr,
                        received,sizeof(received),0)==OK &&
                        !memcmp(received,image,sizeof(received));
                    break;
                }
                default: break;
                }
            }
            amd64_test_real_rs_result(p,&request,&reply,data_verified);
        }
#endif
    }
#ifdef MINIX_AMD64_REAL_VM_ENTRY
    amd64_test_real_vm_progress(p,1);
#endif
    if (!proc_is_runnable(p) || p!=get_cpulocal_var(proc_ptr) ||
        switch_user(p,1)!=OK)
        panic("boot kernel call cannot resume");
    return f;
}

int
data_copy(endpoint_t from, vir_bytes src, endpoint_t to, vir_bytes dst, size_t n)
{
    return data_copy_vmcheck(get_cpulocal_var(proc_ptr),from,src,to,dst,n);
}

/* Only bytes of one still-inhibited service are readable. The physical
 * source is an offset in a pinned module, never a generic RAM reader. */
static int
amd64_boot_read_service(uint64_t src, void *buf, size_t n)
{
    if (!buf || !n || n>AMD64_BOOTSTRAP_PAGE_SIZE || !amd64_boot_kernel_active()) return EINVAL;
    for (int i=0;i<NR_BOOT_MODULES;i++) {
        /* EFI file order is DS, RS, PM, ...; slot numbers differ. */
        const struct boot_image *ip=&kinfo.boot_procs[NR_TASKS+i];
        if (ip->proc_nr<0 || ip->proc_nr>=NR_BOOT_MODULES ||
            ip->proc_nr==VM_PROC_NR || src<ip->start_addr || src-ip->start_addr>=ip->len ||
            n>ip->len-(src-ip->start_addr)) continue;
        struct proc *target=proc_addr(ip->proc_nr);
        if (target->p_endpoint!=ip->endpoint ||
            !RTS_ISSET(target,RTS_BOOTINHIBIT)) return EPERM;
        for (uint64_t pa=src&~(AMD64_BOOTSTRAP_PAGE_SIZE-1);pa<src+n;pa+=AMD64_BOOTSTRAP_PAGE_SIZE)
            if (amd64_boot_service_page(pa)!=OK) return EFAULT;
        memcpy(buf,(const void *)(AMD64_NATIVE_SERVICE_BASE+src),n);
        return OK;
    }
    return EPERM;
}

/* The first VM needs read-only service ELF input before other endpoints
 * have address spaces. Do not copy from an alias after switching CR3. */
int
virtual_copy_f(struct proc *caller, struct vir_addr *src, struct vir_addr *dst,
    vir_bytes n, int vmcheck)
{
    unsigned char page[AMD64_BOOTSTRAP_PAGE_SIZE];
    if (!vmcheck || !caller || caller!=get_cpulocal_var(proc_ptr) ||
        caller!=proc_addr(VM_PROC_NR) || !src || !dst ||
        dst->proc_nr_e!=caller->p_endpoint) return ENOTSUP;
    if (boot_vm_grant && src->proc_nr_e==proc_addr(RS_PROC_NR)->p_endpoint) {
        struct proc *rs=proc_addr(RS_PROC_NR);
        /* The normal safecopy verifier has already resolved this grant.
         * Validate both complete ranges before writing any destination. */
        if (n>NR_SYS_PROCS*sizeof(struct rprocpub) ||
            check_range(rs,src->offset,n,0)!=OK ||
            check_range(caller,dst->offset,n,1)!=OK) return EFAULT;
        for (size_t off=0;off<n;) {
            size_t chunk=n-off<sizeof(page) ? n-off : sizeof(page);
            int r=copy_vm(rs,src->offset+off,page,chunk,0);
            if (r!=OK) return r;
            r=copy_vm(caller,dst->offset+off,page,chunk,1);
            if (r!=OK) return r;
            off+=chunk;
        }
        return OK;
    }
    if (src->proc_nr_e!=NONE || n>sizeof(page)) return ENOTSUP;
    int r=amd64_boot_read_service(src->offset,page,n);
    if (r!=OK) return r;
    return copy_vm(caller,dst->offset,page,n,1);
}
