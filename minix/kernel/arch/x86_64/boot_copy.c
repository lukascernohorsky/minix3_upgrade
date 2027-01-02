/* Serialized native boot-service dispatcher. Root and leaf ownership are pinned from
 * admission until the bootstrap dispatcher is retired. */
#include "kernel/kernel.h"
#include "native_boot_vm.h"
#include "native_directory_io.h"
#include "native_boot_param_io.h"
#include "native_pm_runctl.h"
#include "native_rs_restrict.h"
#include "native_tty_ioctl.h"
#include "native_startup_io.h"
#include "native_cpu_tables.h"
#include "native_user_return.h"
#include "native_pagefault.h"
#include "kernel/clock.h"
#include "kernel/vm.h"
#include "hw_intr.h"
#include "native_handoff.h"
#include "bootstrap_paging.h"
#include <string.h>
#include <minix/safecopies.h>
#include <minix/rs.h>
#include <minix/callnr.h>
#include <minix/sysinfo.h>
#include <minix/vm.h>
#include <minix/vfsif.h>
#include <sys/signal.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <sys/sysctl.h>
#include <sys/svrctl.h>

static int
switch_user(struct proc *p, int enter)
{
    if (p==proc_addr(VM_PROC_NR)) return amd64_kernel_boot_switch_vm(enter);
    return amd64_boot_switch_service(p,enter);
}

static int
check_range(struct proc *p, vir_bytes va, size_t n, int write)
{
    if (!amd64_boot_copy_ready(p) ||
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

int
vm_check_range(struct proc *caller, struct proc *target, vir_bytes va,
    size_t n, int writeflag)
{
    if (!caller || caller!=get_cpulocal_var(proc_ptr) ||
        !amd64_boot_copy_ready(caller) || (writeflag!=0 && writeflag!=1))
        return EPERM;
    if ((caller->p_misc_flags&MF_KCALL_RESUME) &&
        caller->p_vmrequest.vmresult!=OK)
        return caller->p_vmrequest.vmresult;
    /* Pinned bootstrap roots do not support general VM fault delivery.
     * Report a missing page explicitly instead of pretending it exists. */
    return check_range(target,va,n,writeflag);
}

int
vm_memset(struct proc *caller, endpoint_t who, phys_bytes addr, int pattern,
    phys_bytes n)
{
    if (!caller || caller!=get_cpulocal_var(proc_ptr) ||
        !amd64_boot_copy_ready(caller)) return EPERM;
    if (who==NONE) return amd64_boot_vm_phys_memset(caller,addr,pattern,n);
    if (who!=SELF && who!=caller->p_endpoint) return EPERM;
    if (!n) return OK;
    if (check_range(caller,addr,n,1)!=OK) return EFAULT;
    uint64_t cr4;
    __asm__ volatile("mov %%cr4,%0":"=r"(cr4));
    if (cr4&(UINT64_C(1)<<21)) return ENOTSUP;
    if (amd64_boot_switch_copy(caller,1)!=OK) return EFAULT;
    memset((void *)(uintptr_t)addr,pattern,n);
    if (amd64_boot_switch_copy(caller,0)!=OK)
        panic("native memset root restore");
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
    if (amd64_boot_switch_copy(p,1)!=OK)
        return EFAULT;
    if (write) memcpy((void *)va,kernel,n);
    else memcpy(kernel,(void *)va,n);
    if (amd64_boot_switch_copy(p,0)!=OK)
        panic("VM copy root restore");
    return OK;
}

/* Internal one-page transfer for the already checked native COW fault.
 * It is not a kernel call and grants no general physical-copy authority. */
int
amd64_boot_cache_cow_transfer(struct proc *p,uint64_t va,void *page,int write)
{
    if (!page || get_cpulocal_var(proc_ptr)!=proc_addr(VM_PROC_NR) ||
        (write!=0 && write!=1) || !amd64_boot_fault_allows_cache_cow(p,va))
        return EPERM;
    return copy_vm(p,va,page,AMD64_BOOTSTRAP_PAGE_SIZE,write);
}

#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
int
amd64_test_script_matches(struct proc *p, vir_bytes address,
    const unsigned char *expected, size_t n)
{
    unsigned char buf[128];
    if (!n || address>=kinfo.user_end || n>kinfo.user_end-address) return 0;
    while (n) {
        size_t chunk=n<sizeof(buf) ? n : sizeof(buf);
        if (copy_vm(p,address,buf,chunk,0)!=OK || memcmp(buf,expected,chunk))
            return 0;
        address+=chunk;
        expected+=chunk;
        n-=chunk;
    }
    return 1;
}

int
amd64_test_runcom_prefix_matches(struct proc *p, vir_bytes address, size_t n)
{
    char bytes[sizeof("#!/bin/sh\n")-1];
    return n && n<=sizeof(bytes) && copy_vm(p,address,bytes,n,0)==OK &&
        !memcmp(bytes,"#!/bin/sh\n",n);
}
#endif

/* These scopes are only usable by PM in a real kernel call. They do
 * not extend the general SYS_VIRCOPY or safecopy peer privileges. */
int
amd64_boot_context_copy(struct proc *caller, struct proc *target,
    vir_bytes va, void *data, size_t n, int write)
{
    if (caller!=proc_addr(PM_PROC_NR) || caller!=get_cpulocal_var(proc_ptr) ||
        !amd64_boot_copy_ready(caller) || !amd64_boot_copy_ready(target) ||
        (target!=caller && !RTS_ISSET(target,RTS_PROC_STOP) &&
         !(RTS_ISSET(target,RTS_RECEIVING) && target->p_getfrom_e==caller->p_endpoint)))
        return EPERM;
    return copy_vm(target,va,data,n,write);
}

int
amd64_boot_context_mapping(struct proc *p, vir_bytes va, int write)
{
    phys_bytes pa;
    uint64_t entry;
    if (check_range(p,va,1,write)!=OK ||
        vm_lookup(p,va,&pa,&entry)!=OK ||
        (write ? !(entry&AMD64_BOOTSTRAP_PTE_NX) :
         !!(entry&(AMD64_BOOTSTRAP_PTE_NX|AMD64_BOOTSTRAP_PTE_WRITE))))
        return EFAULT;
    return OK;
}

/* Walk only validated, read-only snapshots of an admitted user stack.
 * In early startup or while another root is active, report saved registers
 * without dereferencing any user address. */
void
proc_stacktrace(struct proc *p)
{
    if (!p || !proc_ptr_ok(p) || p->p_nr<0 || isemptyp(p)) return;
    printf("%s (%d) PC 0x%lx SP 0x%lx:",p->p_name,p->p_endpoint,
        (unsigned long)p->p_reg.pc,(unsigned long)p->p_reg.sp);
    if (amd64_boot_kernel_active() && amd64_boot_copy_ready(p)) {
        uintptr_t fp=p->p_reg.fp;
        for (unsigned i=0;i<16;++i) {
            uintptr_t frame[2];
            if (fp<p->p_reg.sp || fp&(sizeof(uintptr_t)-1) ||
                copy_vm(p,fp,frame,sizeof(frame),0)!=OK) break;
            phys_bytes phys;
            uint64_t entry;
            if (vm_lookup(p,frame[1],&phys,&entry)!=OK ||
                (entry&(AMD64_BOOTSTRAP_PTE_NX|AMD64_BOOTSTRAP_PTE_WRITE)))
                break;
            printf(" 0x%lx",(unsigned long)frame[1]);
            if (frame[0]<=fp) break;
            fp=frame[0];
        }
    }
    printf("\n");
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

/* The initial VM manages its own signals while RS starts. Transfer to
 * the fixed boot supervisor after the real VM init response and RS startup
 * have completed, before normal rc service edits. No request chooses the
 * new manager and the ordinary privilege-update gate is unchanged. */
_Static_assert(SRV_SM==RS_PROC_NR, "boot supervisor is the static RS");
static int boot_vm_init_received, boot_vm_supervisor_done;

static int
boot_static_vm_rs_ready(struct proc *rs)
{
    struct proc *vm=proc_addr(VM_PROC_NR);
    return rs==proc_addr(RS_PROC_NR) && rs->p_endpoint==RS_PROC_NR &&
        vm->p_endpoint==VM_PROC_NR && priv(rs) && priv(vm) &&
        priv(rs)->s_proc_nr==RS_PROC_NR &&
        priv(vm)->s_proc_nr==VM_PROC_NR &&
        priv(rs)->s_id==static_priv_id(RS_PROC_NR) &&
        priv(vm)->s_id==static_priv_id(VM_PROC_NR) &&
        (priv(rs)->s_flags&(ROOT_SYS_PROC|SYS_PROC))==(ROOT_SYS_PROC|SYS_PROC) &&
        (priv(vm)->s_flags&(VM_SYS_PROC|SYS_PROC))==(VM_SYS_PROC|SYS_PROC) &&
        !RTS_ISSET(rs,RTS_NO_PRIV) && !RTS_ISSET(vm,RTS_NO_PRIV) &&
        amd64_boot_copy_ready(rs) && amd64_boot_copy_ready(vm);
}

static void
boot_vm_note_init(struct proc *rs, const message *msg)
{
    if (rs==proc_addr(RS_PROC_NR) && msg->m_source==VM_PROC_NR &&
        msg->m_type==RS_INIT && msg->m_rs_init.result==OK &&
        boot_static_vm_rs_ready(rs))
        boot_vm_init_received=1;
}

static void
boot_vm_finish_supervisor(struct proc *rs)
{
    struct proc *vm=proc_addr(VM_PROC_NR);
    if (!boot_vm_init_received || boot_vm_supervisor_done ||
        !boot_static_vm_rs_ready(rs) || priv(vm)->s_sig_mgr!=SELF)
        return;
    priv(vm)->s_sig_mgr=SRV_SM;
    boot_vm_supervisor_done=1;
#ifdef MINIX_AMD64_REAL_RS_ENTRY
    extern void amd64_test_rs_edit_stage(const char *);
    amd64_test_rs_edit_stage("VM boot supervisor established");
#endif
}

static vir_bytes boot_rs_priv_input;
static struct priv boot_rs_update_snapshot;
static int boot_rs_update_pending, boot_rs_update_consumed;
/* RS may fetch only the startup descriptor and strings designated by a
 * synchronous requester. RS itself retains its UID and service checks. */
static struct {
    endpoint_t owner;
    vir_bytes descriptor;
    int captured, request_type, priv_read, schedule_pending;
    endpoint_t priv_target;
    sys_id_t priv_id;
    struct rs_start start;
} boot_rs_start;

static int boot_rs_edit_refused(const char *);
static int boot_rs_file_io(struct proc *, int);
static void boot_rs_sched_delivery(struct proc *, const message *);
static void boot_rs_sched_result(struct proc *, const message *, vir_bytes);


static int
rs_label_matches(const struct rss_label *label, vir_bytes src, size_t n)
{
    size_t len=label->l_len;
    if (len>=RS_MAX_LABEL_LEN) len=RS_MAX_LABEL_LEN-1;
    return src==(vir_bytes)label->l_addr && n==len;
}

static int
boot_rs_copy_allowed(struct proc *rs, endpoint_t source, vir_bytes src,
    endpoint_t destination, vir_bytes dst, size_t n)
{
    struct proc *user=endpoint_lookup(source);
    if (rs!=proc_addr(RS_PROC_NR) || rs!=get_cpulocal_var(proc_ptr))
        return boot_rs_edit_refused("copy: RS context");
    if (!(priv(rs)->s_flags&ROOT_SYS_PROC))
        return boot_rs_edit_refused("copy: RS identity");
    if (!user || source!=boot_rs_start.owner)
        return boot_rs_edit_refused("copy: requester context");
    if (user->p_nr<NR_BOOT_MODULES || !amd64_boot_copy_ready(user))
        return boot_rs_edit_refused("copy: requester not ready");
    if (!RTS_ISSET(user,RTS_RECEIVING) || user->p_getfrom_e!=rs->p_endpoint)
        return boot_rs_edit_refused("copy: requester is not awaiting reply");
    if (destination!=SELF && destination!=rs->p_endpoint)
        return boot_rs_edit_refused("copy: destination context");
    if (!src || !n || n>AMD64_BOOTSTRAP_PAGE_SIZE)
        return boot_rs_edit_refused("copy: input bounds");
    const struct rs_start *r=&boot_rs_start.start;
    int match=src==boot_rs_start.descriptor && n==sizeof(*r);
    if (boot_rs_start.captured) {
        match=(src==(vir_bytes)r->rss_cmd && n==r->rss_cmdlen) ||
            (src==(vir_bytes)r->rss_ipc && n==r->rss_ipclen) ||
            (src==(vir_bytes)r->rss_script && n==r->rss_scriptlen) ||
            (src==(vir_bytes)r->rss_progname && n==r->rss_prognamelen) ||
            rs_label_matches(&r->rss_label,src,n);
        for (int i=0;!match && i<r->rss_nr_control && i<RS_NR_CONTROL;i++)
            match=rs_label_matches(&r->rss_control[i],src,n);
    }
    if (!match) return boot_rs_edit_refused(boot_rs_start.captured ?
        "copy: staged field mismatch" : "copy: descriptor mismatch");
    return check_range(user,src,n,0)==OK && check_range(rs,dst,n,1)==OK ? OK : EFAULT;
}
/* One input object designated by the actual INIT request delivered to PM.
 * This is not a general peer-copy permission. Clear it on consumption or
 * another delivery, and retain the normal common kernel-call mask. */
static vir_bytes boot_pm_sigaction_input, boot_pm_sigaction_output;
static endpoint_t boot_pm_sigaction_owner=NONE;
/* Only the actual delivered, named PMGETPARAM request from the blocked
 * ordinary user process. No additional cross-process copy operation. */
static struct amd64_param_scope boot_pm_param;
/* Ordinary native PM signal stops are recorded by full endpoint.
 * Only these exact stops may be resumed by the startup dispatcher. */
static struct amd64_pm_signal_stop boot_pm_signal_stop[NR_PROCS];
static struct amd64_native_fault_record boot_pagefault[NR_PROCS];


/* One bounded process-name read in the admitted ordinary PM SYS_EXEC. */
static vir_bytes boot_pm_exec_name;
struct boot_exec_scope {
    endpoint_t owner;
    vir_bytes path, frame, ps;
    size_t path_len, frame_len;
    int forwarded, vm_staging, pm_pending, pm_approved;
    vir_bytes pm_args;
};
static struct boot_exec_scope boot_exec={.owner=NONE};
/* Pending metadata is only a request snapshot. It authorizes no copy
 * until the corresponding exact PM forwarding is delivered while the
 * serialized native transaction is idle. */
static struct boot_exec_scope boot_exec_waiting[NR_PROCS];

static void boot_exec_clear(void)
{
    memset(&boot_exec,0,sizeof(boot_exec));
    boot_exec.owner=NONE;
    amd64_boot_exec_reset();
}
/* The first normal fork is serialized across actual PM and VM IPC.
 * Only its parent may supply a page for the VM local clone buffer. */
static endpoint_t boot_vm_fork_parent=NONE;
static int boot_vm_fork_slot=-1;
/* One synchronous sysctl, including nested accounting queries. */
static struct {
    endpoint_t owner, provider;
    vir_bytes table;
    size_t table_len;
    vir_bytes input, output, aux;
    size_t input_len, output_len, aux_len;
    int create_root, auth_pending, alloc_pending;
} boot_init_mib;
#ifdef MINIX_AMD64_REAL_INIT_FORK_CHECK
extern void amd64_test_mib_scope(unsigned, unsigned, unsigned, unsigned);
#define MIB_TRACE(phase,a,b,c) amd64_test_mib_scope((phase),(a),(b),(c))
#else
#define MIB_TRACE(phase,a,b,c) ((void)0)
#endif
static vir_bytes boot_diag_input;
static size_t boot_diag_length;
/* Serialized call scopes. The existing IPC and safecopy handlers remain
 * authoritative for flags, endpoint generation, masks, and grant rights. */
static int boot_ipc_op;
static struct proc *grant_owner;
static vir_bytes grant_entry;
static size_t grant_bytes;
static int grant_access;
/*
 * Native file reads and terminal transfers remain mediated by VFS.
 * The recorded request bounds are an additional restriction on the
 * common grant verifier; they do not themselves authorize a copy.
 */
static struct {
    endpoint_t endpoint;
    vir_bytes start;
    size_t length;
    int op, tty_op;
    vir_bytes path, second_path;
    size_t path_len, second_len;
    cp_grant_id_t tty_grant;
    unsigned long tty_request;
    int flock_cmd, flock_read;
} boot_user_io[NR_PROCS];
static struct {
    int op;
    cp_grant_id_t grant;
    size_t bytes;
} boot_pipe_io;
static struct {
    int active, op;
    int awaiting_block, block_id, cache_op;
    endpoint_t driver, cache_vm;
    cp_grant_id_t id;
    size_t length;
} boot_mfs_io;
static struct proc *grant_io_target;
static vir_bytes grant_io_source, grant_io_destination;
static cp_grant_id_t grant_io_id;
static int grant_io_try, grant_io_fault;

static void
reset_grant_scope(void)
{
    grant_owner=NULL;
    grant_entry=0;
    grant_bytes=0;
    grant_access=0;
    grant_io_target=NULL;
    grant_io_source=grant_io_destination=0;
    grant_io_id=GRANT_INVALID;
    grant_io_try=grant_io_fault=0;
}

#define BOOT_COPY_MAX (1024u*1024u)
static vir_bytes boot_senda_table;
static size_t boot_senda_count;
static vir_bytes boot_ipc_msg;
/* One synchronous own-IPC reset on the serialized native boot CPU.
 * The legacy cancel_async clears its registration before scanning;
 * retain only the prevalidated registered tables for this call. */
static struct proc *boot_cancel_destination;
static struct {
    struct proc *owner;
    endpoint_t endpoint;
    vir_bytes table;
    size_t count;
} boot_cancel[NR_SYS_PROCS];

static int
entry_in_table(vir_bytes address, size_t bytes, vir_bytes base,
    size_t count, size_t entry)
{
    return base && count && count<=SIZE_MAX/entry && bytes==entry &&
        address>=base && !( (address-base)%entry ) &&
        (address-base)/entry<count;
}

/* Ordinary, non-instrumented SEF services publish an empty state table
 * after their fresh-init acknowledgement. Execute the common handler
 * for that case only; nonempty live-update metadata is not qualified. */
static int
boot_empty_state_table(struct proc *p, const message *m)
{
    if (!p || isemptyp(p) || p->p_nr<0 || p->p_nr>=NR_BOOT_MODULES ||
        p==proc_addr(INIT_PROC_NR) || !amd64_boot_copy_ready(p) ||
        !priv(p) || priv(p)->s_proc_nr!=p->p_nr ||
        !(priv(p)->s_flags&SYS_PROC))
        return EPERM;
    if (m->m_lsys_krn_sys_statectl.address ||
        m->m_lsys_krn_sys_statectl.length)
        return ENOTSUP;
    return OK;
}

static int
preflight_own_ipc_reset(struct proc *p, const message *m)
{
    if (m->m_lsys_krn_sys_statectl.address ||
        m->m_lsys_krn_sys_statectl.length ||
        p->p_nr<0 || p->p_nr>=NR_BOOT_MODULES ||
        p==proc_addr(INIT_PROC_NR) || !amd64_boot_copy_ready(p) ||
        !(priv(p)->s_flags&SYS_PROC) || priv(p)->s_proc_nr!=p->p_nr)
        return EPERM;
    /* Common clear_ipc_refs visits all live slots. Verify every
     * privilege bitmap it will touch before allowing any mutation. */
    for (struct proc *q=BEG_PROC_ADDR;q<END_PROC_ADDR;q++) {
        if (isemptyp(q)) continue;
        if (!priv(q) || (unsigned)priv(q)->s_id>=NR_SYS_PROCS) return EBUSY;
    }
    size_t total=0;
    for (unsigned id=0;id<NR_SYS_PROCS;id++) {
        if (!get_sys_bit(priv(p)->s_asyn_pending,id)) continue;
        struct priv *sp=priv_addr(id);
        if (!sp || !isokprocn(sp->s_proc_nr)) return EBUSY;
        struct proc *src=proc_addr(sp->s_proc_nr);
        if (isemptyp(src) || priv(src)!=sp || (unsigned)sp->s_id!=id ||
            !(sp->s_flags&SYS_PROC)) return EBUSY;
        size_t count=sp->s_asynsize;
        if (!count) continue; /* common handler consumes stale bit */
        if (!amd64_boot_copy_ready(src) ||
            sp->s_asynendpoint!=src->p_endpoint ||
            count>16*(NR_TASKS+NR_PROCS) ||
            count>(BOOT_COPY_MAX-total)/sizeof(asynmsg_t))
            return EBUSY;
        size_t bytes=count*sizeof(asynmsg_t);
        vir_bytes base=sp->s_asyntab;
        if (check_range(src,base,bytes,1)!=OK) return EFAULT;
        /* Verify that the actual read path works for every registered
         * entry before cancel_async can clear any queue metadata. */
        for (size_t i=0;i<count;i++) {
            asynmsg_t entry;
            if (copy_vm(src,base+i*sizeof(entry),&entry,sizeof(entry),0)!=OK)
                return EFAULT;
        }
        boot_cancel[id].owner=src;
        boot_cancel[id].endpoint=src->p_endpoint;
        boot_cancel[id].table=base;
        boot_cancel[id].count=count;
        total+=bytes;
    }
    boot_cancel_destination=p;
    return OK;
}

static int
async_entry(struct proc *owner, vir_bytes address, size_t n)
{
    if (boot_cancel_destination &&
        boot_cancel_destination==get_cpulocal_var(proc_ptr) && owner && priv(owner)) {
        unsigned id=priv(owner)->s_id;
        /* Scope remains valid when cancel_async temporarily clears
         * s_asyntab/s_asynsize. Endpoint and ownership never change. */
        if (id<NR_SYS_PROCS && boot_cancel[id].owner==owner &&
            boot_cancel[id].endpoint==owner->p_endpoint &&
            priv(owner)->s_asynendpoint==owner->p_endpoint)
            return entry_in_table(address,n,boot_cancel[id].table,
                boot_cancel[id].count,sizeof(asynmsg_t));
    }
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
boot_ipc_target_ready(struct proc *p)
{
    /* A sender may queue to an admitted boot service after RS has
     * allocated privileges but before RS releases NO_PRIV. No copy or
     * execution in that root is authorized until the independent flag
     * clears. This is needed for PM's early VFS synchronization. */
    return amd64_boot_root_ready(p) && priv(p) &&
        (p->p_nr>=NR_BOOT_MODULES ? amd64_boot_copy_ready(p) :
        priv(p)->s_proc_nr==p->p_nr);
}

static int
preflight_senda(struct proc *p, vir_bytes table, size_t count)
{
    if (count>16*(NR_TASKS+NR_PROCS)) return EDOM;
    if (!count) return OK;
    if (check_range(p,table,count*sizeof(asynmsg_t),1)!=OK) return EFAULT;
    for (size_t i=0;i<count;++i) {
        asynmsg_t entry;
        if (copy_vm(p,table+i*sizeof(entry),&entry,sizeof(entry),0)!=OK)
            return EFAULT;
        if (entry.flags && !(entry.flags&AMF_DONE)) {
            struct proc *target=entry.dst==SELF ? p : endpoint_lookup(entry.dst);
            /* Invalid and kernel endpoints receive their usual common
             * per-entry error. Do not queue to an unadmitted live slot. */
            if (target && !iskernelp(target) && !boot_ipc_target_ready(target))
                return ENOTSUP;
        }
    }
    return OK;
}


/* The common IPC filter may inspect just m_type before the message is
 * admitted. Authorize the exact field in the current synchronous buffer
 * or registered async entry; never silently fail that security check. */
static int
ipc_type_field(struct proc *owner, vir_bytes address, size_t bytes)
{
    if (bytes!=sizeof(((message *)0)->m_type)) return 0;
    const size_t field=offsetof(message,m_type);
    if (owner==get_cpulocal_var(proc_ptr) && boot_ipc_msg &&
        (boot_ipc_op==SEND || boot_ipc_op==SENDREC || boot_ipc_op==SENDNB) &&
        address>=boot_ipc_msg && address-boot_ipc_msg==field) return 1;
    const size_t offset=offsetof(asynmsg_t,msg)+field;
    return address>=offset && async_entry(owner,address-offset,sizeof(asynmsg_t));
}

int
data_copy_vmcheck(struct proc *caller, endpoint_t from, vir_bytes src,
    endpoint_t to, vir_bytes dst, size_t n)
{
    struct proc *p=get_cpulocal_var(proc_ptr);
    if (p!=caller || !amd64_boot_copy_ready(p)) return EFAULT;
    if (from==KERNEL && to==p->p_endpoint)
        return copy_vm(p,dst,(void *)src,n,1);

    /* Common pending asynchronous delivery can update a blocked boot
     * service's registered entry, but not any other peer memory. */
    if (from==KERNEL) {
        /* Only the common safecopy soft-fault notification may write
         * this exact field of the currently verified VFS grant. */
        if (grant_io_fault && grant_io_try && grant_owner &&
            to==grant_owner->p_endpoint &&
            dst==grant_entry+offsetof(cp_grant_t,cp_faulted) &&
            n==sizeof(cp_grant_id_t)) {
            cp_grant_id_t value;
            memcpy(&value,(const void *)src,sizeof(value));
            grant_io_fault=0;
            if (value!=grant_io_id ||
                priv(grant_owner)->s_grant_endpoint!=grant_owner->p_endpoint ||
                priv(grant_owner)->s_grant_entries<=0 ||
                !entry_in_table(grant_entry,sizeof(cp_grant_t),
                    priv(grant_owner)->s_grant_table,
                    (size_t)priv(grant_owner)->s_grant_entries,sizeof(cp_grant_t)))
                return EPERM;
            return copy_vm(grant_owner,dst,&value,sizeof(value),1);
        }
        struct proc *target=endpoint_lookup(to);
        if (amd64_boot_copy_ready(target) && async_entry(target,dst,n))
            return copy_vm(target,dst,(void *)src,n,1);
    }
    if (to==KERNEL) {
        struct proc *owner=endpoint_lookup(from);
        if (!amd64_boot_copy_ready(owner)) return EFAULT;
        if (owner==p && p==proc_addr(RS_PROC_NR) && boot_rs_update_pending &&
            boot_rs_priv_input && src==boot_rs_priv_input &&
            n==sizeof(boot_rs_update_snapshot)) {
            /* The common handler consumes precisely the checked object,
             * not another mutable copy of userspace memory. */
            memcpy((void *)dst,&boot_rs_update_snapshot,n);
            boot_rs_update_consumed=1;
            boot_rs_update_pending=0;
            boot_rs_priv_input=0;
            return OK;
        }
        if (async_entry(owner,src,n) || ipc_type_field(owner,src,n))
            return copy_vm(owner,src,(void *)dst,n,0);
        if (owner==p && p==proc_addr(PM_PROC_NR) && boot_pm_exec_name &&
            src==boot_pm_exec_name && n==PROC_NAME_LEN-1) {
            boot_pm_exec_name=0;
            return copy_vm(p,src,(void *)dst,n,0);
        }
        if (owner==p &&
            (p==proc_addr(VM_PROC_NR) ||
             (p==proc_addr(RS_PROC_NR) && boot_rs_priv_input &&
              src==boot_rs_priv_input && n==sizeof(struct priv)) ||
             (boot_diag_input && src==boot_diag_input && n==boot_diag_length)))
            return copy_vm(p,src,(void *)dst,n,0);
        if (grant_owner && owner==grant_owner && src==grant_entry &&
            n==sizeof(cp_grant_t) &&
            priv(owner)->s_grant_endpoint==owner->p_endpoint &&
            priv(owner)->s_grant_entries>0 &&
            entry_in_table(src,n,priv(owner)->s_grant_table,
                (size_t)priv(owner)->s_grant_entries,sizeof(cp_grant_t)))
            return copy_vm(owner,src,(void *)dst,n,0);
    }
    return EFAULT;
}

static void
boot_init_mib_begin(const message *m)
{
    memset(&boot_init_mib,0,sizeof(boot_init_mib));
    struct proc *user=endpoint_lookup(m->m_source);
    if (m->m_type!=MIB_SYSCTL || !user || !amd64_boot_copy_ready(user) ||
        (user!=proc_addr(INIT_PROC_NR) && user->p_nr<NR_BOOT_MODULES) ||
        (priv(user)->s_flags&SYS_PROC)) return;
    boot_init_mib.owner=user->p_endpoint;
    const mess_lc_mib_sysctl *req=&m->m_lc_mib_sysctl;
    if (user!=proc_addr(INIT_PROC_NR)) {
        /* Only the name vector and the user-declared reply are accessible.
         * MIB retains all node and credential checks. IPC56 cannot inline
         * a six-component KERN_PROC2 name. No write or CTL_CREATE here. */
        if (req->newp || req->newlen || !req->namelen ||
            req->namelen>CTL_MAXNAME || req->oldlen>BOOT_COPY_MAX) return;
        if (req->namelen>CTL_INLINE_NAME) {
            boot_init_mib.input=req->namep;
            boot_init_mib.input_len=req->namelen*sizeof(int);
        }
        boot_init_mib.output=req->oldp;
        boot_init_mib.output_len=req->oldp ? req->oldlen : 0;
        return;
    }
    MIB_TRACE(1,req->namelen,(unsigned)req->newlen,(unsigned)req->oldlen);
    if (req->namelen<=CTL_INLINE_NAME)
        MIB_TRACE(6,(unsigned)req->name[0],req->namelen>1 ? (unsigned)req->name[1] : 0,
            !!req->newp+2*!!req->oldp);
    if ((req->namelen==1 && req->name[0]==CTL_CREATE) ||
        (req->namelen==2 && req->name[1]==CTL_CREATE && req->name[0]>=0)) {
        if (!req->newp || req->newlen!=sizeof(struct sysctlnode) ||
            (req->oldp && req->oldlen!=sizeof(struct sysctlnode))) return;
        boot_init_mib.input=req->newp;
        boot_init_mib.input_len=req->newlen;
        boot_init_mib.output=req->oldp;
        boot_init_mib.output_len=req->oldp ? req->oldlen : 0;
        boot_init_mib.create_root=req->namelen==2;
    } else if (amd64_init_mib_query(req,AMD64_BOOTSTRAP_PAGE_SIZE)) {
        /* Permit the actual read-only name query's version descriptor
         * and caller-designated result. No auxiliary pointer is followed;
         * the existing MIB authorization and version checks still apply. */
        boot_init_mib.input=req->newp;
        boot_init_mib.input_len=req->newlen;
        boot_init_mib.output=req->oldp;
        boot_init_mib.output_len=req->oldlen;
    } else if (req->namelen>0 && req->namelen<=CTL_INLINE_NAME &&
        !req->newp && !req->newlen && req->oldp && req->oldlen &&
        req->oldlen<=AMD64_BOOTSTRAP_PAGE_SIZE) {
        /* Ordinary read-only startup queries return their data only
         * into the actual caller-designated result buffer. MIB decides
         * which node exists and whether the caller can read it. */
        boot_init_mib.output=req->oldp;
        boot_init_mib.output_len=req->oldlen;
    }
    MIB_TRACE(2,!!boot_init_mib.input,!!boot_init_mib.output,boot_init_mib.create_root);
}

/* VFS fetches both rename names independently, even for short names.
 * Record only complete input ranges from the delivered request. Neither
 * range is a destination for a grant or a write-back. */
static void
boot_vfs_metadata_paths(struct proc *user, const message *m)
{
    vir_bytes first, second=0;
    size_t len, len2=0;
    int slot=user->p_nr;
    if (slot<0 || slot>=NR_PROCS || user->p_endpoint!=m->m_source ||
        (priv(user)->s_flags&SYS_PROC) || !RTS_ISSET(user,RTS_RECEIVING) ||
        user->p_getfrom_e!=proc_addr(VFS_PROC_NR)->p_endpoint) return;
    switch (m->m_type) {
    case VFS_RENAME:
        first=m->m_lc_vfs_link.name1;
        len=m->m_lc_vfs_link.len1;
        second=m->m_lc_vfs_link.name2;
        len2=m->m_lc_vfs_link.len2;
        if (!second || !len2 || len2>PATH_MAX || second>=kinfo.user_end ||
            len2>kinfo.user_end-second) return;
        break;
    case VFS_UTIMENS:
        first=(vir_bytes)m->m_vfs_utimens.name;
        len=m->m_vfs_utimens.len;
        break;
    case VFS_CHMOD:
        first=m->m_lc_vfs_path.name;
        len=m->m_lc_vfs_path.len;
        if (minix_ipc_path_is_inline(len)) return;
        break;
    default:
        return;
    }
    if (!first || !len || len>PATH_MAX || first>=kinfo.user_end ||
        len>kinfo.user_end-first) return;
    boot_user_io[slot].endpoint=user->p_endpoint;
    boot_user_io[slot].op=m->m_type;
    boot_user_io[slot].path=first;
    boot_user_io[slot].path_len=len;
    boot_user_io[slot].second_path=second;
    boot_user_io[slot].second_len=len2;
}

/* MFS may recycle a buffer between two chunks of one genuine
 * filesystem request. These are nested calls by MFS itself, not
 * permission to access another process or to use an arbitrary grant.
 * VM independently validates the actual cache or unmap operation. */
static int
boot_mfs_nested_vm_request(const message *m)
{
    switch (m->m_type) {
    case VM_MAPCACHEPAGE:
    case VM_SETCACHEPAGE:
    case VM_FORGETCACHEPAGE:
        return 1;
    case VM_MMAP:
        return !m->m_mmap.addr && m->m_mmap.fd==-1 &&
            !m->m_mmap.offset &&
            m->m_mmap.flags==(MAP_PREALLOC|MAP_ANON) &&
            m->m_mmap.prot==(PROT_READ|PROT_WRITE);
    case VM_MUNMAP: {
        vir_bytes va=(vir_bytes)m->VMUM_ADDR;
        vir_bytes bytes=m->VMUM_LEN;
        return va>=MINIX_AMD64_BOOT_ANON_BASE &&
            va<MINIX_AMD64_BOOT_ANON_END && bytes &&
            !(va%AMD64_BOOTSTRAP_PAGE_SIZE) &&
            !(bytes%AMD64_BOOTSTRAP_PAGE_SIZE) &&
            bytes<=MINIX_AMD64_BOOT_ANON_END-va;
    }
    default:
        return 0;
    }
}

/* A cache miss or allocation failure can lead to normal MFS buffer
 * recycling and retry. Complete only an already tracked VM transaction
 * with the expected sender (checked by the caller). Do not carry a
 * pending scope through an unrecognized message. */
static int
boot_mfs_nested_vm_reply(int op, int result)
{
    if (result==OK) return 1;
    if (op==VM_MAPCACHEPAGE)
        return result==ENOENT || result==ENOMEM || result==ENOSYS;
    if (op==VM_SETCACHEPAGE || op==VM_MMAP)
        return result==ENOMEM || result==ENOSYS;
    return 0;
}

static int
deliver_boot_message(struct proc *p)
{
    if (!(p->p_misc_flags&MF_DELIVERMSG)) return OK;
    if (copy_msg_to_user(&p->p_delivermsg,(message *)p->p_delivermsg_vir)!=OK)
        return EFAULT;
    const message *msg=&p->p_delivermsg;
    boot_vm_note_init(p,msg);
    boot_rs_sched_delivery(p,msg);
    if (p==proc_addr(RS_PROC_NR) &&
        (msg->m_type==RS_UP || msg->m_type==RS_EDIT)) {
        memset(&boot_rs_start,0,sizeof(boot_rs_start));
        boot_rs_start.owner=msg->m_source;
        boot_rs_start.request_type=msg->m_type;
        boot_rs_start.descriptor=(vir_bytes)msg->m_rs_req.addr;
    } else if (p->p_endpoint==boot_rs_start.owner &&
        msg->m_source==proc_addr(RS_PROC_NR)->p_endpoint)
        memset(&boot_rs_start,0,sizeof(boot_rs_start));
    /* A provider can only write its own public table to the precise
     * destination of a blocked MIB getsysinfo call. Both servers also
     * check the exact ABI size before copying. */
    if (msg->m_source==proc_addr(MIB_PROC_NR)->p_endpoint &&
        ((p==proc_addr(PM_PROC_NR) && msg->m_type==PM_GETSYSINFO &&
          msg->m_lsys_getsysinfo.what==SI_PROCPUB_TAB) ||
         (p==proc_addr(VFS_PROC_NR) && msg->m_type==VFS_GETSYSINFO &&
          msg->m_lsys_getsysinfo.what==SI_PROCLIGHT_TAB))) {
        boot_init_mib.provider=p->p_endpoint;
        boot_init_mib.table=msg->m_lsys_getsysinfo.where;
        boot_init_mib.table_len=msg->m_lsys_getsysinfo.size;
    }
    if (p==proc_addr(VM_PROC_NR) && msg->m_source==proc_addr(MIB_PROC_NR)->p_endpoint &&
        msg->m_type==VM_INFO && msg->m_lsys_vm_info.what==VMIW_USAGE) {
        boot_init_mib.provider=p->p_endpoint;
        boot_init_mib.table=(vir_bytes)msg->m_lsys_vm_info.ptr;
        boot_init_mib.table_len=sizeof(struct vm_usage_info);
    }
    /* Capture only genuine IPC delivered by the common IPC path.
     * User slots are keyed by their current endpoint generation. */
    if (p==proc_addr(VFS_PROC_NR)) {
        struct proc *user=endpoint_lookup(p->p_delivermsg.m_source);
        if (user && user->p_nr>=0 && user->p_nr<NR_PROCS &&
            amd64_boot_copy_ready(user) &&
            (!(priv(user)->s_flags&SYS_PROC) ||
             boot_rs_file_io(user,p->p_delivermsg.m_type))) {
            const mess_lc_vfs_readwrite *req=&p->p_delivermsg.m_lc_vfs_readwrite;
            memset(&boot_user_io[user->p_nr],0,sizeof(boot_user_io[0]));
            const message *m=&p->p_delivermsg;
            vir_bytes path=0, result=0;
            size_t len=0, capacity=0;
            switch (m->m_type) {
            case VFS_RENAME: case VFS_UTIMENS: case VFS_CHMOD:
                boot_vfs_metadata_paths(user,m);
                break;
            case VFS_CREAT:
                path=m->m_lc_vfs_creat.name;
                len=m->m_lc_vfs_creat.len;
                break;
            case VFS_OPEN:
                path=m->m_lc_vfs_path.name;
                len=m->m_lc_vfs_path.len;
                break;
            case VFS_STAT: case VFS_LSTAT:
                path=m->m_lc_vfs_stat.name;
                len=m->m_lc_vfs_stat.len;
                result=m->m_lc_vfs_stat.buf;
                capacity=sizeof(struct stat);
                break;
            case VFS_FSTAT:
                result=m->m_lc_vfs_fstat.buf;
                capacity=sizeof(struct stat);
                break;
            case VFS_READLINK:
                path=m->m_lc_vfs_readlink.name;
                len=m->m_lc_vfs_readlink.namelen;
                result=m->m_lc_vfs_readlink.buf;
                capacity=m->m_lc_vfs_readlink.bufsize;
                break;
            case VFS_IOCTL: {
                int input;
                if (amd64_tty_ioctl_info(m->m_lc_vfs_ioctl.req,&capacity,&input)) {
                    result=m->m_lc_vfs_ioctl.arg;
                    boot_user_io[user->p_nr].tty_request=m->m_lc_vfs_ioctl.req;
                }
                break;
            }
            case VFS_FCNTL:
                if (amd64_flock_command(m->m_lc_vfs_fcntl.cmd)) {
                    result=m->m_lc_vfs_fcntl.arg_ptr;
                    capacity=sizeof(struct flock);
                    boot_user_io[user->p_nr].flock_cmd=m->m_lc_vfs_fcntl.cmd;
                }
                break;
            }
            if (RTS_ISSET(user,RTS_RECEIVING) && user->p_getfrom_e==p->p_endpoint &&
                (len || capacity)) {
                boot_user_io[user->p_nr].endpoint=user->p_endpoint;
                boot_user_io[user->p_nr].op=m->m_type;
                if (path && len && len<=PATH_MAX && path<kinfo.user_end &&
                    len<=kinfo.user_end-path) {
                    boot_user_io[user->p_nr].path=path;
                    boot_user_io[user->p_nr].path_len=len;
                }
                if (result && capacity && result<kinfo.user_end &&
                    capacity<=kinfo.user_end-result) {
                    boot_user_io[user->p_nr].start=result;
                    boot_user_io[user->p_nr].length=capacity;
                }
            }
            if ((p->p_delivermsg.m_type==VFS_READ ||
                p->p_delivermsg.m_type==VFS_WRITE ||
                p->p_delivermsg.m_type==VFS_GETDENTS) && !req->cum_io &&
                RTS_ISSET(user,RTS_RECEIVING) && user->p_getfrom_e==p->p_endpoint &&
                req->buf && req->buf<kinfo.user_end && req->len &&
                req->len<=kinfo.user_end-req->buf) {
                boot_user_io[user->p_nr].endpoint=user->p_endpoint;
                boot_user_io[user->p_nr].start=req->buf;
                boot_user_io[user->p_nr].length=req->len;
                boot_user_io[user->p_nr].op=p->p_delivermsg.m_type;
            }
        }
    } else if (p->p_nr>=0 && p->p_nr<NR_PROCS &&
        p->p_delivermsg.m_source==proc_addr(VFS_PROC_NR)->p_endpoint) {
        memset(&boot_user_io[p->p_nr],0,sizeof(boot_user_io[0]));
    }
    /* CDEV requests are asynchronous. Bind the driver grant to the
     * blocked user's exact generation and the original VFS direction. */
    const message *io=&p->p_delivermsg;
    if (p==proc_addr(TTY_PROC_NR) && io->m_source==VFS_PROC_NR &&
        (io->m_type==CDEV_READ || io->m_type==CDEV_WRITE)) {
        const mess_vfs_lchardriver_readwrite *rw=&io->m_vfs_lchardriver_readwrite;
        struct proc *user=endpoint_lookup(rw->id);
        if (user && user->p_nr>=0 && user->p_nr<NR_PROCS &&
            boot_user_io[user->p_nr].endpoint==rw->id &&
            boot_user_io[user->p_nr].op==(io->m_type==CDEV_READ ? VFS_READ : VFS_WRITE) &&
            rw->count && rw->count==boot_user_io[user->p_nr].length &&
            GRANT_VALID(rw->grant)) {
            boot_user_io[user->p_nr].tty_op=io->m_type;
            boot_user_io[user->p_nr].tty_grant=rw->grant;
        }
    }
    if (p==proc_addr(TTY_PROC_NR) && io->m_source==VFS_PROC_NR &&
        io->m_type==CDEV_IOCTL) {
        const mess_vfs_lchardriver_readwrite *rw=&io->m_vfs_lchardriver_readwrite;
        struct proc *user=endpoint_lookup(rw->id);
        size_t bytes;
        int input;
        if (user && user->p_nr>=0 && user->p_nr<NR_PROCS &&
            rw->user==rw->id &&
            boot_user_io[user->p_nr].endpoint==rw->id &&
            boot_user_io[user->p_nr].op==VFS_IOCTL &&
            boot_user_io[user->p_nr].tty_request==rw->request &&
            amd64_tty_ioctl_info(rw->request,&bytes,&input) &&
            boot_user_io[user->p_nr].length==bytes && GRANT_VALID(rw->grant)) {
            boot_user_io[user->p_nr].tty_op=CDEV_IOCTL;
            boot_user_io[user->p_nr].tty_grant=rw->grant;
        }
    }
    if (p==proc_addr(VFS_PROC_NR) && io->m_source==TTY_PROC_NR &&
        io->m_type==CDEV_REPLY) {
        struct proc *user=endpoint_lookup(io->m_lchardriver_vfs_reply.id);
        if (user && user->p_nr>=0 && user->p_nr<NR_PROCS &&
            boot_user_io[user->p_nr].endpoint==user->p_endpoint)
            boot_user_io[user->p_nr].tty_op=0;
    }
    if (p==proc_addr(PFS_PROC_NR)) {
        boot_pipe_io.op=0;
        int op=TRNS_DEL_ID(io->m_type);
        if (io->m_source==VFS_PROC_NR && IS_VFS_FS_TRANSID(TRNS_GET_ID(io->m_type)) &&
            (op==REQ_READ || op==REQ_WRITE) && GRANT_VALID(io->m_vfs_fs_readwrite.grant)) {
            boot_pipe_io.op=op;
            boot_pipe_io.grant=io->m_vfs_fs_readwrite.grant;
            boot_pipe_io.bytes=io->m_vfs_fs_readwrite.nbytes;
        } else if (io->m_source==VFS_PROC_NR &&
            IS_VFS_FS_TRANSID(TRNS_GET_ID(io->m_type)) && op==REQ_STAT &&
            GRANT_VALID(io->m_vfs_fs_stat.grant)) {
            /* The pipe filesystem returns the ordinary stat record
             * through the same verified request and grant mechanism. */
            boot_pipe_io.op=REQ_STAT;
            boot_pipe_io.grant=io->m_vfs_fs_stat.grant;
            boot_pipe_io.bytes=sizeof(struct stat);
        }
    }
    /* A cold MFS read or write may consult VM, fetch a RAM disk block and
     * publish cache pages before safecopy. Track each nested synchronous
     * IPC by its actual delivery. ENOENT is a normal VM cache miss. */
    if (p==proc_addr(VM_PROC_NR) && boot_mfs_io.active &&
        p->p_delivermsg.m_source==proc_addr(MFS_PROC_NR)->p_endpoint &&
        !boot_mfs_io.awaiting_block && !boot_mfs_io.cache_op &&
        boot_mfs_nested_vm_request(&p->p_delivermsg) &&
        RTS_ISSET(proc_addr(MFS_PROC_NR),RTS_RECEIVING) &&
        proc_addr(MFS_PROC_NR)->p_getfrom_e==p->p_endpoint) {
        boot_mfs_io.cache_op=p->p_delivermsg.m_type;
        boot_mfs_io.cache_vm=p->p_endpoint;
    }
    if (p==proc_addr(MEM_PROC_NR) && boot_mfs_io.active &&
        p->p_delivermsg.m_source==proc_addr(MFS_PROC_NR)->p_endpoint &&
        !boot_mfs_io.awaiting_block && !boot_mfs_io.cache_op &&
        (p->p_delivermsg.m_type==BDEV_READ ||
         p->p_delivermsg.m_type==BDEV_GATHER ||
         p->p_delivermsg.m_type==BDEV_WRITE ||
         p->p_delivermsg.m_type==BDEV_SCATTER) &&
        RTS_ISSET(proc_addr(MFS_PROC_NR),RTS_RECEIVING) &&
        proc_addr(MFS_PROC_NR)->p_getfrom_e==p->p_endpoint) {
        boot_mfs_io.awaiting_block=1;
        boot_mfs_io.driver=p->p_endpoint;
        boot_mfs_io.block_id=p->p_delivermsg.m_lbdev_lblockdriver_msg.id;
    }
    if (p==proc_addr(MFS_PROC_NR)) {
        const message *m=&p->p_delivermsg;
        if (boot_mfs_io.cache_op && m->m_source==boot_mfs_io.cache_vm &&
            m->m_source==proc_addr(VM_PROC_NR)->p_endpoint &&
            boot_mfs_nested_vm_reply(boot_mfs_io.cache_op,m->m_type))
            boot_mfs_io.cache_op=0;
        else if (boot_mfs_io.awaiting_block && m->m_type==BDEV_REPLY &&
            m->m_source==boot_mfs_io.driver &&
            m->m_source==proc_addr(MEM_PROC_NR)->p_endpoint &&
            m->m_lblockdriver_lbdev_reply.id==boot_mfs_io.block_id &&
            m->m_lblockdriver_lbdev_reply.status>=0)
            boot_mfs_io.awaiting_block=0;
        else
            memset(&boot_mfs_io,0,sizeof(boot_mfs_io));
        if (m->m_source==proc_addr(VFS_PROC_NR)->p_endpoint &&
            IS_VFS_FS_TRANSID(TRNS_GET_ID(m->m_type)) &&
            (TRNS_DEL_ID(m->m_type)==REQ_READ ||
             TRNS_DEL_ID(m->m_type)==REQ_WRITE) &&
            GRANT_VALID(m->m_vfs_fs_readwrite.grant)) {
            boot_mfs_io.active=1;
            boot_mfs_io.op=TRNS_DEL_ID(m->m_type);
            boot_mfs_io.id=m->m_vfs_fs_readwrite.grant;
            boot_mfs_io.length=m->m_vfs_fs_readwrite.nbytes;
        } else if (m->m_source==VFS_PROC_NR && IS_VFS_FS_TRANSID(TRNS_GET_ID(m->m_type))) {
            int op=TRNS_DEL_ID(m->m_type);
            if (op==REQ_STAT || op==REQ_RDLINK) {
                boot_mfs_io.id=op==REQ_STAT ? m->m_vfs_fs_stat.grant :
                    m->m_vfs_fs_rdlink.grant;
                boot_mfs_io.length=op==REQ_STAT ? sizeof(struct stat) :
                    m->m_vfs_fs_rdlink.mem_size;
                boot_mfs_io.op=op;
                boot_mfs_io.active=GRANT_VALID(boot_mfs_io.id);
            } else if (op==REQ_GETDENTS &&
                GRANT_VALID(m->m_vfs_fs_getdents.grant) &&
                m->m_vfs_fs_getdents.mem_size>0) {
                /* A normal directory listing uses its own delivered MFS
                 * request and the corresponding blocked VFS caller.
                 * The common grant verifier remains authoritative. */
                boot_mfs_io.op=REQ_GETDENTS;
                boot_mfs_io.id=m->m_vfs_fs_getdents.grant;
                boot_mfs_io.length=m->m_vfs_fs_getdents.mem_size;
                boot_mfs_io.active=1;
            }
        }
    }
    if (p==proc_addr(VM_PROC_NR)) {
        boot_vm_fork_parent=NONE;
        boot_vm_fork_slot=-1;
        amd64_boot_fork_reset();
        int slot=p->p_delivermsg.VMF_SLOTNO;
        if (p->p_delivermsg.m_source==proc_addr(PM_PROC_NR)->p_endpoint &&
            p->p_delivermsg.m_type==VM_FORK &&
            endpoint_lookup(p->p_delivermsg.VMF_ENDPOINT) &&
            slot>=NR_BOOT_MODULES && slot<NR_PROCS && isemptyp(proc_addr(slot))) {
            boot_vm_fork_parent=p->p_delivermsg.VMF_ENDPOINT;
            boot_vm_fork_slot=slot;
        }
    }
    if (p==proc_addr(PM_PROC_NR)) {
        boot_pm_sigaction_input=boot_pm_sigaction_output=0;
        boot_pm_sigaction_owner=NONE;
        amd64_param_clear(&boot_pm_param);
        if (p->p_delivermsg.m_source==proc_addr(VM_PROC_NR)->p_endpoint) {
            boot_vm_fork_parent=NONE;
            boot_vm_fork_slot=-1;
            amd64_boot_fork_reset();
        }
        if ((boot_init_mib.input || boot_init_mib.output || boot_init_mib.aux) &&
            p->p_delivermsg.m_source==proc_addr(MIB_PROC_NR)->p_endpoint &&
            p->p_delivermsg.m_type==PM_GETEPINFO &&
            p->p_delivermsg.m_lsys_pm_getepinfo.endpt==boot_init_mib.owner &&
            !p->p_delivermsg.m_lsys_pm_getepinfo.ngroups &&
            !p->p_delivermsg.m_lsys_pm_getepinfo.groups)
            boot_init_mib.auth_pending=1;
        if (boot_init_mib.auth_pending) MIB_TRACE(3,1,0,0);
        struct proc *requestor=endpoint_lookup(p->p_delivermsg.m_source);
        if (requestor && (requestor==proc_addr(INIT_PROC_NR) ||
            requestor->p_nr>=NR_BOOT_MODULES) && amd64_boot_copy_ready(requestor) &&
            !(priv(requestor)->s_flags&SYS_PROC) && RTS_ISSET(requestor,RTS_RECEIVING) &&
            requestor->p_getfrom_e==p->p_endpoint) {
            if (p->p_delivermsg.m_type==PM_SIGACTION &&
                (p->p_delivermsg.m_lc_pm_sig.act || p->p_delivermsg.m_lc_pm_sig.oact)) {
                boot_pm_sigaction_owner=requestor->p_endpoint;
                boot_pm_sigaction_input=p->p_delivermsg.m_lc_pm_sig.act;
                boot_pm_sigaction_output=p->p_delivermsg.m_lc_pm_sig.oact;
            }
            if (p->p_delivermsg.m_type==PM_SVRCTL &&
                p->p_delivermsg.m_lc_svrctl.request==PMGETPARAM &&
                priv(requestor)==priv_addr(USER_PRIV_ID) &&
                !RTS_ISSET(requestor,RTS_SENDING) &&
                !(requestor->p_misc_flags&MF_DELIVERMSG))
                amd64_param_begin(&boot_pm_param,requestor->p_endpoint,
                    p->p_delivermsg.m_lc_svrctl.arg);
            if (requestor->p_nr>=NR_BOOT_MODULES && p->p_delivermsg.m_type==PM_EXEC) {
                const message *m=&p->p_delivermsg;
                struct boot_exec_scope *wait=&boot_exec_waiting[requestor->p_nr];
                memset(wait,0,sizeof(*wait));
                wait->owner=NONE;
                if (m->m_lc_pm_exec.namelen>0 &&
                    m->m_lc_pm_exec.namelen<=PATH_MAX &&
                    m->m_lc_pm_exec.framelen>0 &&
                    m->m_lc_pm_exec.framelen<=MINIX_NATIVE_EXEC_STACK_MAX &&
                    check_range(requestor,m->m_lc_pm_exec.name,m->m_lc_pm_exec.namelen,0)==OK &&
                    check_range(requestor,m->m_lc_pm_exec.frame,m->m_lc_pm_exec.framelen,0)==OK) {
                    wait->owner=requestor->p_endpoint;
                    wait->path=m->m_lc_pm_exec.name;
                    wait->path_len=m->m_lc_pm_exec.namelen;
                    wait->frame=m->m_lc_pm_exec.frame;
                    wait->frame_len=m->m_lc_pm_exec.framelen;
                    wait->ps=m->m_lc_pm_exec.ps_str;
                }
            }
        }
    } else if (p->p_endpoint==boot_pm_sigaction_owner &&
        p->p_delivermsg.m_source==proc_addr(PM_PROC_NR)->p_endpoint) {
        boot_pm_sigaction_input=boot_pm_sigaction_output=0;
        boot_pm_sigaction_owner=NONE;
    }
    if (boot_pm_param.phase!=AMD64_PARAM_IDLE &&
        p->p_endpoint==boot_pm_param.owner &&
        p->p_delivermsg.m_source==proc_addr(PM_PROC_NR)->p_endpoint)
        amd64_param_clear(&boot_pm_param);
    if (p==proc_addr(VFS_PROC_NR) && p->p_delivermsg.m_type==VFS_PM_EXEC &&
        p->p_delivermsg.m_source==proc_addr(PM_PROC_NR)->p_endpoint) {
        const message *m=&p->p_delivermsg;
        struct proc *requestor=endpoint_lookup(m->VFS_PM_ENDPT);
        if (boot_exec.owner==NONE && requestor &&
            requestor->p_nr>=NR_BOOT_MODULES && requestor->p_nr<NR_PROCS) {
            struct boot_exec_scope *wait=&boot_exec_waiting[requestor->p_nr];
            if (wait->owner==requestor->p_endpoint &&
                (vir_bytes)m->VFS_PM_PATH==wait->path &&
                (size_t)m->VFS_PM_PATH_LEN==wait->path_len &&
                (vir_bytes)m->VFS_PM_FRAME==wait->frame &&
                (size_t)m->VFS_PM_FRAME_LEN==wait->frame_len &&
                (vir_bytes)m->VFS_PM_PS_STR==wait->ps) {
                boot_exec=*wait;
                boot_exec.forwarded=1;
                memset(wait,0,sizeof(*wait));
                wait->owner=NONE;
            }
        }
    }
    if (p==proc_addr(VM_PROC_NR) && p->p_delivermsg.m_source==VFS_PROC_NR &&
        p->p_delivermsg.m_type==VM_PROCCTL && boot_exec.forwarded &&
        p->p_delivermsg.VMPCTL_WHO==boot_exec.owner &&
        p->p_delivermsg.VMPCTL_PARAM==VMPPARAM_NATIVE_EXEC_STAGE) {
        boot_exec.vm_staging=1;
        boot_exec.pm_pending=boot_exec.pm_approved=0;
        boot_exec.pm_args=0;
        amd64_boot_exec_reset();
    }
    if (p==proc_addr(PM_PROC_NR) && p->p_delivermsg.m_source==VFS_PROC_NR &&
        p->p_delivermsg.m_type==PM_EXEC_NEW && boot_exec.vm_staging &&
        p->p_delivermsg.m_lexec_pm_exec_new.endpt==boot_exec.owner) {
        boot_exec.pm_pending=1;
        boot_exec.pm_args=p->p_delivermsg.m_lexec_pm_exec_new.ptr;
    }
    if (p==proc_addr(VFS_PROC_NR) && boot_exec.pm_pending &&
        p->p_delivermsg.m_source==PM_PROC_NR) {
        boot_exec.pm_approved=p->p_delivermsg.m_type==OK && !boot_exec.pm_args;
        boot_exec.pm_pending=0;
    }
    /* A failed VFS exec has already ended its staging transaction.
     * Successful exec instead completes at the actual PM SYS_EXEC. */
    if (p==proc_addr(PM_PROC_NR) && p->p_delivermsg.m_source==VFS_PROC_NR &&
        p->p_delivermsg.m_type==VFS_PM_EXEC_REPLY &&
        p->p_delivermsg.VFS_PM_ENDPT==boot_exec.owner &&
        p->p_delivermsg.VFS_PM_STATUS!=OK)
        boot_exec_clear();
    if (p->p_nr>=NR_BOOT_MODULES && p->p_nr<NR_PROCS &&
        p->p_delivermsg.m_source==proc_addr(PM_PROC_NR)->p_endpoint) {
        struct boot_exec_scope *wait=&boot_exec_waiting[p->p_nr];
        if (wait->owner==p->p_endpoint) {
            memset(wait,0,sizeof(*wait));
            wait->owner=NONE;
        }
        if (p->p_endpoint==boot_exec.owner)
            boot_exec_clear();
    }
    if (p==proc_addr(VM_PROC_NR) &&
        (boot_init_mib.input || boot_init_mib.output || boot_init_mib.aux) &&
        p->p_delivermsg.m_source==proc_addr(MIB_PROC_NR)->p_endpoint &&
        (p->p_delivermsg.m_type==VM_MMAP || p->p_delivermsg.m_type==VM_BRK ||
         p->p_delivermsg.m_type==VM_MUNMAP) &&
        endpoint_lookup(boot_init_mib.owner) &&
        RTS_ISSET(endpoint_lookup(boot_init_mib.owner),RTS_RECEIVING) &&
        endpoint_lookup(boot_init_mib.owner)->p_getfrom_e==proc_addr(MIB_PROC_NR)->p_endpoint) {
        boot_init_mib.alloc_pending=1;
        MIB_TRACE(7,(unsigned)p->p_delivermsg.m_type,0,0);
    }
    if (p==proc_addr(MIB_PROC_NR)) {
        /* The ordinary MIB credential query is a nested synchronous
         * PM call, not the next sysctl request. Preserve only the exact
         * live caller request across its matching authenticated reply. */
        if (boot_init_mib.table_len &&
            p->p_delivermsg.m_source==boot_init_mib.provider) {
            boot_init_mib.table_len=0;
            boot_init_mib.table=0;
        } else if (boot_init_mib.auth_pending &&
            p->p_delivermsg.m_source==proc_addr(PM_PROC_NR)->p_endpoint) {
            boot_init_mib.auth_pending=0;
            MIB_TRACE(4,(unsigned)p->p_delivermsg.m_type,
                (unsigned)p->p_delivermsg.m_pm_lsys_getepinfo.euid,
                !!boot_init_mib.input+2*!!boot_init_mib.output);
            if (p->p_delivermsg.m_type<0 || (boot_init_mib.owner==proc_addr(INIT_PROC_NR)->p_endpoint &&
                (p->p_delivermsg.m_type!=1 || p->p_delivermsg.m_pm_lsys_getepinfo.euid!=0)))
                memset(&boot_init_mib,0,sizeof(boot_init_mib));
        } else if (boot_init_mib.alloc_pending &&
            p->p_delivermsg.m_source==proc_addr(VM_PROC_NR)->p_endpoint) {
            /* MIB malloc uses VM synchronously while processing CTL_CREATE.
             * The reply is not a new caller request. */
            boot_init_mib.alloc_pending=0;
            MIB_TRACE(8,(unsigned)p->p_delivermsg.m_type,0,0);
        } else {
            boot_init_mib_begin(&p->p_delivermsg);
        }
    }
    else if (p->p_endpoint==boot_init_mib.owner &&
        p->p_delivermsg.m_source==proc_addr(MIB_PROC_NR)->p_endpoint)
        memset(&boot_init_mib,0,sizeof(boot_init_mib));
#ifdef MINIX_AMD64_REAL_INIT_CHECK
    extern void amd64_test_real_init_delivery(struct proc *, const message *);
    amd64_test_real_init_delivery(p,&p->p_delivermsg);
#endif
    p->p_delivermsg.m_source=NONE;
    p->p_misc_flags&=~(MF_DELIVERMSG|MF_MSGFAILED);
    if (!(p->p_misc_flags&MF_CONTEXT_SET)) p->p_reg.retreg=OK;
    return OK;
}

/* Common ready queues, including their priority preemption and tail
 * rotation on quantum expiration. Only pinned boot roots may return to
 * CPL3. A saved frame lives in each process, never on a shared trap stack. */
struct stackframe_s *
amd64_boot_resume(void)
{
    struct proc *current=get_cpulocal_var(proc_ptr);
    struct proc *p;
    if (!amd64_boot_kernel_active()) panic("native scheduler outside kernel root");
    if (current && amd64_boot_copy_ready(current) &&
        proc_is_runnable(current) && !current->p_cpu_time_left &&
        (priv(current)->s_flags&PREEMPTIBLE))
        RTS_SET(current,RTS_PREEMPTED);
    if (current && proc_is_preempted(current)) {
        amd64_boot_requeue_preempted(current);
        current=NULL;
    }
    if (current && amd64_boot_copy_ready(current) &&
        proc_is_runnable(current) && !current->p_cpu_time_left)
        proc_no_time(current);

    for (;;) {
        /* Respect the current non-preempted runnable process, like the
         * common switch_to_user(). Otherwise select the real ready queue. */
        if (current && amd64_boot_copy_ready(current) &&
            proc_is_runnable(current) && current->p_cpu_time_left &&
            !(current->p_misc_flags&MF_DELIVERMSG))
            p=current;
        else p=amd64_boot_pick();
        current=NULL;
        if (!p) {
            /* Interrupts are enabled only in the kernel-root idle window.
             * The IRQ entry returns to this loop, not to an idle user root. */
            struct proc *idle=get_cpulocal_var_ptr(idle_proc);
            get_cpulocal_var(proc_ptr)=idle;
            get_cpulocal_var(bill_ptr)=idle;
            context_stop(proc_addr(KERNEL));
            halt_cpu();
            context_stop(idle);
            continue;
        }
        if (!proc_is_runnable(p) || !amd64_boot_copy_ready(p))
            panic("unadmitted process on native ready queue");
        get_cpulocal_var(proc_ptr)=p;
        if (p->p_misc_flags&(MF_KCALL_RESUME|MF_SC_DEFER|MF_SC_TRACE|MF_SC_ACTIVE))
            panic("native deferred kernel or trace context not qualified");
        if (deliver_boot_message(p)!=OK) panic("boot IPC delivery");
        if (!p->p_cpu_time_left) proc_no_time(p);
        if (!proc_is_runnable(p)) {
            amd64_boot_requeue_preempted(p);
            continue;
        }
        break;
    }
    if (!p->p_cpu_time_left ||
        minix_amd64_user_return_shape(p,&p->p_reg,p->p_endpoint)!=AMD64_USER_RETURN_OK ||
        p->p_reg.pc>=kinfo.user_end || p->p_reg.sp>=kinfo.user_end)
        panic("bad boot service frame");
    phys_bytes pa;
    uint64_t leaf;
    if (vm_lookup(p,p->p_reg.pc,&pa,&leaf)!=OK ||
        (leaf&(AMD64_BOOTSTRAP_PTE_NX|AMD64_BOOTSTRAP_PTE_WRITE)) ||
        vm_lookup(p,p->p_reg.sp,&pa,&leaf)!=OK ||
        !(leaf&AMD64_BOOTSTRAP_PTE_NX) || !(leaf&AMD64_BOOTSTRAP_PTE_WRITE))
        panic("invalid boot resume mapping");
    p->p_misc_flags&=~MF_CONTEXT_SET;
    amd64_native_restore_context(p);
    context_stop(proc_addr(KERNEL));
    if (switch_user(p,1)!=OK) panic("boot service switch");
    return &p->p_reg;
}

/* Return from a CPL3 trap to the pinned supervisor root before walking
 * any user tables; hardware/privilege state is never inferred from CR3. */
static struct proc *
capture_user(struct stackframe_s *f)
{
    struct proc *p=get_cpulocal_var(proc_ptr);
    if (!f || !amd64_boot_copy_ready(p) || !proc_is_runnable(p) ||
        f->cs!=AMD64_NATIVE_UCODE || f->ss!=AMD64_NATIVE_UDATA ||
        !amd64_user_flags_valid(f->psw) || !f->pc || !f->sp ||
        f->pc>=kinfo.user_end || f->sp>=kinfo.user_end ||
        switch_user(p,0)!=OK)
        panic("invalid boot user trap frame");
    context_stop(p);
    amd64_native_save_context(p);
    p->p_reg=*f;
    return p;
}

/* Keep the fault attached to the exact admitted process and its root.
 * The VM must prove successful installation through the existing root
 * walk before a blocked instruction can be resumed. Failed ordinary
 * reads use the existing PM signal path, not an unrestricted kill call. */
static int
boot_pagefault_user(struct proc *p)
{
    return p && p->p_nr>=NR_BOOT_MODULES && p->p_nr<NR_PROCS &&
        amd64_boot_copy_ready(p) && priv(p)==priv_addr(USER_PRIV_ID) &&
        !(priv(p)->s_flags&SYS_PROC) && priv(p)->s_sig_mgr==PM_PROC_NR;
}

/* Authorize only the page of a delivered, still waiting ordinary absent
 * data fault. The caller must additionally validate the VM identity,
 * live root and free physical frame through the existing map operation.
 * A protection fault is not permission to replace a shared or RO leaf. */
int
amd64_boot_fault_allows_private_map(struct proc *p, uint64_t va, int pages)
{
    if (!amd64_boot_kernel_active() || !boot_pagefault_user(p) ||
        !RTS_ISSET(p,RTS_PAGEFAULT) || RTS_ISSET(p,RTS_SENDING) ||
        pages!=1 || (va&(AMD64_BOOTSTRAP_PAGE_SIZE-1)) ||
        va<MINIX_AMD64_USER_ANON_BASE || va>=MINIX_AMD64_USER_ANON_END)
        return 0;
    const struct amd64_native_fault_record *r=&boot_pagefault[p->p_nr];
    return amd64_native_fault_matches(r,p->p_endpoint,p->p_seg.p_cr3,
        AMD64_NATIVE_FAULT_WAIT) && r->address>=va &&
        r->address-va<AMD64_BOOTSTRAP_PAGE_SIZE && r->address<kinfo.user_end &&
        (r->error&AMD64_NATIVE_PF_USER) &&
        !(r->error&AMD64_NATIVE_PF_PRESENT) &&
        !(r->error&~AMD64_NATIVE_PF_DATA_MASK);
}

/* An absent write fault requires private/COW backing, not a read-only
 * alias that would immediately fault again. */
int
amd64_boot_fault_allows_cache_map(struct proc *p,uint64_t va)
{
    return amd64_boot_fault_allows_private_map(p,va,1) &&
        !(boot_pagefault[p->p_nr].error&AMD64_NATIVE_PF_WRITE);
}

/* Only the exact saved ordinary write-protection fault can request
 * COW of its already admitted read-only file leaf. The kernel's map
 * operation separately checks predecessor identity and frame ownership. */
int
amd64_boot_fault_allows_cache_cow(struct proc *p,uint64_t va)
{
    if (!amd64_boot_kernel_active() || !boot_pagefault_user(p) ||
        !RTS_ISSET(p,RTS_PAGEFAULT) || RTS_ISSET(p,RTS_SENDING) ||
        (va&(AMD64_BOOTSTRAP_PAGE_SIZE-1)) ||
        va<MINIX_AMD64_USER_ANON_BASE || va>=MINIX_AMD64_USER_ANON_END)
        return 0;
    const struct amd64_native_fault_record *r=&boot_pagefault[p->p_nr];
    return amd64_native_fault_matches(r,p->p_endpoint,p->p_seg.p_cr3,
        AMD64_NATIVE_FAULT_WAIT) && r->address>=va &&
        r->address-va<AMD64_BOOTSTRAP_PAGE_SIZE && r->address<kinfo.user_end &&
        r->error==(AMD64_NATIVE_PF_USER|AMD64_NATIVE_PF_WRITE|
            AMD64_NATIVE_PF_PRESENT);
}

static int
boot_pagefault_signal_pending(struct proc *p)
{
    return boot_pagefault_user(p) && RTS_ISSET(p,RTS_SIG_PENDING) &&
        amd64_native_fault_matches(&boot_pagefault[p->p_nr],p->p_endpoint,
            p->p_seg.p_cr3,AMD64_NATIVE_FAULT_SIGNAL);
}

void
amd64_boot_forget_pagefault(struct proc *p)
{
    if (p && p->p_nr>=NR_BOOT_MODULES && p->p_nr<NR_PROCS)
        amd64_native_fault_forget(&boot_pagefault[p->p_nr],p->p_endpoint);
}

int
amd64_boot_complete_pagefault(struct proc *p, int result)
{
    if (!amd64_boot_kernel_active() || !boot_pagefault_user(p) ||
        !RTS_ISSET(p,RTS_PAGEFAULT) || RTS_ISSET(p,RTS_SENDING) ||
        (result!=OK && result!=EFAULT)) return EINVAL;
    struct amd64_native_fault_record *r=&boot_pagefault[p->p_nr];
    if (!amd64_native_fault_matches(r,p->p_endpoint,p->p_seg.p_cr3,
            AMD64_NATIVE_FAULT_WAIT)) return EINVAL;
    if (result==OK) {
        phys_bytes pa;
        uint64_t leaf;
        if (r->address>=kinfo.user_end || vm_lookup(p,r->address,&pa,&leaf)!=OK ||
            ((r->error&AMD64_NATIVE_PF_WRITE) && !(leaf&AMD64_BOOTSTRAP_PTE_WRITE)))
            return EFAULT; /* Still blocked, VM must report failure. */
        amd64_native_fault_forget(r,p->p_endpoint);
    } else {
        r->phase=AMD64_NATIVE_FAULT_SIGNAL;
        cause_sig(p->p_nr,SIGSEGV); /* SIG_PENDING blocks before fault clear. */
    }
    RTS_UNSET(p,RTS_PAGEFAULT);
    return OK;
}

static void
boot_publish_pagefault(struct proc *p, uint64_t address, uint64_t error)
{
    struct amd64_native_fault_record *r=&boot_pagefault[p->p_nr];
    if (r->phase!=AMD64_NATIVE_FAULT_NONE && r->endpoint==p->p_endpoint)
        panic("duplicate native page fault");
    *r=(struct amd64_native_fault_record){p->p_endpoint,p->p_seg.p_cr3,
        address,error,AMD64_NATIVE_FAULT_WAIT};
    RTS_SET(p,RTS_PAGEFAULT);
    if (address>=kinfo.user_end) {
        if (amd64_boot_complete_pagefault(p,EFAULT)!=OK)
            panic("native user fault completion");
    } else {
        message m;
        memset(&m,0,sizeof(m));
        m.m_source=p->p_endpoint;
        m.m_type=VM_PAGEFAULT;
        m.VPF_ADDR=address;
        m.VPF_FLAGS=(u32_t)error;
        if (mini_send(p,VM_PROC_NR,&m,FROM_KERNEL)!=OK)
            panic("native VM page fault delivery");
    }
}

struct stackframe_s *
amd64_boot_dispatch_pagefault(const struct amd64_native_fault_frame *fault)
{
    uint64_t address;
    __asm__ volatile("mov %%cr2,%0":"=r"(address)::"memory");
    struct stackframe_s frame;
    struct proc *p=get_cpulocal_var(proc_ptr), *vm=proc_addr(VM_PROC_NR);
    if (!amd64_native_fault_normalize(fault,AMD64_NATIVE_UCODE,
            AMD64_NATIVE_UDATA,&frame) || !boot_vm_supervisor_done ||
        !boot_pagefault_user(p) || !amd64_boot_copy_ready(vm))
        panic("unqualified native user page fault");
    p=capture_user(&frame);
    boot_publish_pagefault(p,address,fault->error);
    return amd64_boot_resume();
}

struct stackframe_s *
amd64_boot_dispatch_irq(struct stackframe_s *f, int irq)
{
    if (!f || (irq!=0 && irq!=3 && irq!=4)) panic("invalid native IRQ frame");
    if (f->cs==AMD64_NATIVE_KCODE) {
        /* IF can be set in the kernel only while the bootstrap is idle. */
        if (get_cpulocal_var(proc_ptr)!=get_cpulocal_var_ptr(idle_proc) ||
            !amd64_boot_kernel_active()) panic("unexpected kernel IRQ");
        context_stop_idle();
        irq_handle(irq);
#ifdef MINIX_AMD64_REAL_TTY_IRQ_CHECK
        extern void amd64_test_real_tty_irq(int);
        amd64_test_real_tty_irq(irq);
#endif
        context_stop(proc_addr(KERNEL));
        return f;
    }
    capture_user(f);
    irq_handle(irq);
#ifdef MINIX_AMD64_REAL_TTY_IRQ_CHECK
    extern void amd64_test_real_tty_irq(int);
    amd64_test_real_tty_irq(irq);
#endif
    return amd64_boot_resume();
}

struct stackframe_s *
amd64_boot_dispatch_irq0(struct stackframe_s *f)
{
    return amd64_boot_dispatch_irq(f,0);
}

static struct proc *
boot_rs_target(struct proc *caller, endpoint_t endpoint)
{
    int nr;
    if (endpoint==SELF) endpoint=caller->p_endpoint;
    if (!isokendpt(endpoint,&nr) || nr<0 || nr>=NR_BOOT_MODULES)
        return NULL;
    struct proc *target=proc_addr(nr);
    if (!amd64_boot_root_ready(target))
        return NULL;
    return target;
}

/* An ordinary service operation is restricted to the authenticated
 * static RS acting on the actual blocked synchronous requester. */
static int
boot_rs_start_active(struct proc *rs)
{
    struct proc *owner=endpoint_lookup(boot_rs_start.owner);
    return rs==proc_addr(RS_PROC_NR) && priv(rs) &&
        (priv(rs)->s_flags&ROOT_SYS_PROC) && (priv(rs)->s_flags&SYS_PROC) &&
        (boot_rs_start.request_type==RS_EDIT || boot_rs_start.request_type==RS_UP) &&
        boot_rs_start.captured && owner && owner->p_nr>=NR_BOOT_MODULES && amd64_boot_copy_ready(owner) &&
        RTS_ISSET(owner,RTS_RECEIVING) && owner->p_getfrom_e==rs->p_endpoint;
}

/* A native privilege edit is additionally tied to its exact RS_EDIT. */
static int
boot_rs_edit_active(struct proc *rs)
{
    return boot_rs_start.request_type==RS_EDIT && boot_rs_start_active(rs);
}

/* read_exec() in RS is an ordinary open/fstat/read of a service image.
 * Capture only this direction of a real RS operation, never write, TTY,
 * arbitrary peer access, or a separately supplied VFS buffer. The
 * ordinary VFS/MFS request and grant checks still apply in full. */
static int
boot_rs_file_io(struct proc *rs, int op)
{
    return (op==VFS_OPEN || op==VFS_FSTAT || op==VFS_READ) &&
        rs==proc_addr(RS_PROC_NR) && rs->p_endpoint==RS_PROC_NR &&
        amd64_boot_copy_ready(rs) &&
        priv(rs)->s_id==static_priv_id(RS_PROC_NR) &&
        priv(rs)->s_proc_nr==RS_PROC_NR && boot_rs_start_active(rs);
}

static int
boot_rs_ipc_restricts(const struct proc *target, const struct priv *next)
{
    const struct priv *old=priv(target);
    for (int id=0;id<NR_SYS_PROCS;++id) {
        /* The common setter clears requests for unused and self slots.
         * For an existing peer neither direction may gain permission. */
        if (!get_sys_bit(next->s_ipc_to,id) || id==old->s_id ||
            id_to_nr(id)==NONE) continue;
        if (!get_sys_bit(old->s_ipc_to,id) ||
            ((priv_addr(id)->s_trap_mask & ~((1 << RECEIVE))) &&
             !get_sys_bit(priv_addr(id)->s_ipc_to,old->s_id))) return 0;
    }
    return 1;
}

/* Qualification-only reason categories. Never print endpoints, pointers,
 * privilege masks or tables, and never change the returned error. */
static int
boot_rs_edit_refused(const char *reason)
{
#ifdef MINIX_AMD64_REAL_RS_ENTRY
    extern void amd64_test_rs_edit_stage(const char *);
    amd64_test_rs_edit_stage(reason);
#else
    (void)reason;
#endif
    return EPERM;
}

/* INIT is the designated root of the common user privilege record,
 * not a dynamic process chosen by RS. Editing it must only restrict
 * this existing record (including the reciprocal IPC checks below).
 * It must never acquire SYS_PROC or a service scheduling handoff. */
static int
boot_rs_edit_identity(struct proc *target)
{
    return target && target->p_endpoint==boot_rs_start.priv_target &&
        priv(target) && priv(target)->s_id==boot_rs_start.priv_id &&
        priv(target)->s_id==static_priv_id(target->p_nr) &&
        priv(target)->s_proc_nr==target->p_nr && amd64_boot_copy_ready(target) &&
        ((priv(target)->s_flags&SYS_PROC) ||
         (target==proc_addr(INIT_PROC_NR) && target->p_endpoint==INIT_PROC_NR &&
          priv(target)==priv_addr(USER_PRIV_ID) &&
          priv(target)->s_sig_mgr==PM_PROC_NR &&
          target->p_scheduler==proc_addr(SCHED_PROC_NR)));
}

static int
boot_rs_restrict_update(struct proc *rs, struct proc *target, vir_bytes address)
{
    static struct priv candidate;
    boot_rs_start.schedule_pending=0;
    if (!boot_rs_edit_active(rs))
        return boot_rs_edit_refused("edit request context not established");
    if (!boot_rs_start.priv_read)
        return boot_rs_edit_refused("current privilege snapshot missing");
    /* Consume the successful privilege read even on a refused update.
     * Retrying a different edit requires a new ordinary read. */
    boot_rs_start.priv_read=0;
    if (!boot_rs_edit_identity(target))
        return boot_rs_edit_refused("existing service or root user identity not verified");
    if (!address || copy_vm(rs,address,&candidate,sizeof(candidate),0)!=OK)
        return boot_rs_edit_refused("checked input unavailable");
    /* Keep an equivalent SELF/explicit primary manager in its actual
     * current representation; this changes neither its destination nor
     * raw live signal configuration. All other policy checks remain. */
#ifdef MINIX_AMD64_REAL_RS_ENTRY
    endpoint_t requested_manager=candidate.s_sig_mgr;
#endif
    amd64_rs_preserve_self_manager(priv(target),&candidate,target->p_endpoint);
#ifdef MINIX_AMD64_REAL_RS_ENTRY
    if (requested_manager!=candidate.s_sig_mgr) {
        extern void amd64_test_rs_edit_stage(const char *);
        amd64_test_rs_edit_stage("equivalent primary signal manager retained");
    }
#endif
    /* The transaction cannot increase existing access. */
    enum amd64_rs_policy_issue issue=amd64_rs_policy_issue(priv(target),&candidate);
    if (issue!=AMD64_RS_POLICY_OK) {
#ifdef MINIX_AMD64_REAL_RS_ENTRY
        switch (issue) {
        case AMD64_RS_POLICY_IDENTITY: return boot_rs_edit_refused("policy: identity");
        case AMD64_RS_POLICY_FLAGS: return boot_rs_edit_refused("policy: service flags");
        case AMD64_RS_POLICY_SIGNAL: return boot_rs_edit_refused("policy: initialization or signal configuration");
        case AMD64_RS_POLICY_TRAPS: return boot_rs_edit_refused("policy: trap mask");
        case AMD64_RS_POLICY_CALLS: return boot_rs_edit_refused("policy: kernel call mask");
        case AMD64_RS_POLICY_IRQ: return boot_rs_edit_refused("policy: IRQ set");
        case AMD64_RS_POLICY_IO: return boot_rs_edit_refused("policy: I/O set");
        case AMD64_RS_POLICY_MEM: return boot_rs_edit_refused("policy: memory set");
        default: break;
        }
#endif
        return boot_rs_edit_refused("requested effective policy not within current policy");
    }
    if (!boot_rs_ipc_restricts(target,&candidate))
        return boot_rs_edit_refused("IPC policy not within current policy");
    boot_rs_update_snapshot=candidate;
    boot_rs_update_pending=1;
    boot_rs_priv_input=address;
#ifdef MINIX_AMD64_REAL_RS_ENTRY
    extern void amd64_test_rs_edit_stage(const char *);
    amd64_test_rs_edit_stage("input accepted for common handler");
#endif
    return OK;
}

static int
boot_rs_update_applied(struct proc *target, const struct priv *expected)
{
    if (!target || !priv(target)) return 0;
    const struct priv *actual=priv(target);
    if (!amd64_rs_policy_restricts(actual,expected) ||
        !amd64_rs_policy_restricts(expected,actual)) return 0;
    for (int id=0;id<NR_SYS_PROCS;++id) {
        int wanted=id!=actual->s_id && id_to_nr(id)!=NONE &&
            get_sys_bit(expected->s_ipc_to,id);
        if (!!get_sys_bit(actual->s_ipc_to,id)!=wanted) return 0;
    }
    return 1;
}

/* This is the scheduling part of a completed restrictive RS edit, not
 * the fresh-service bootstrap admission. The kernel-call result must
 * have proved the same existing service's privilege update. Consume
 * that proof once, even on refusal. The common scheduler and existing
 * kernel-call mask remain authoritative. */
static int
boot_rs_edit_schedule(struct proc *rs, struct proc *target, const message *m)
{
    boot_rs_start.schedule_pending=0;
    if (!boot_rs_edit_active(rs) || !target ||
        target==proc_addr(INIT_PROC_NR) ||
        target->p_endpoint!=boot_rs_start.priv_target || !priv(target) ||
        priv(target)->s_id!=boot_rs_start.priv_id ||
        priv(target)->s_id!=static_priv_id(target->p_nr) ||
        priv(target)->s_proc_nr!=target->p_nr ||
        !(priv(target)->s_flags&SYS_PROC) ||
        RTS_ISSET(target,RTS_NO_PRIV|RTS_NO_QUANTUM) ||
        target->p_scheduler || !target->p_cpu_time_left ||
        target->p_cpu!=0 ||
        boot_rs_start.start.rss_scheduler!=KERNEL ||
        m->m_lsys_krn_schedctl.flags!=SCHEDCTL_FLAG_KERNEL ||
        !amd64_rs_edit_schedule_matches(
            boot_rs_start.start.rss_priority,
            boot_rs_start.start.rss_quantum,
            boot_rs_start.start.rss_cpu,
            m->m_lsys_krn_schedctl.priority,
            m->m_lsys_krn_schedctl.quantum,
            m->m_lsys_krn_schedctl.cpu,
            target->p_cpu,TASK_Q,NR_SCHED_QUEUES))
        return boot_rs_edit_refused("edit scheduling context or policy mismatch");
#ifdef MINIX_AMD64_REAL_RS_ENTRY
    extern void amd64_test_rs_edit_stage(const char *);
    amd64_test_rs_edit_stage("bounded edit scheduling accepted");
#endif
    return OK;
}

/* A scheduler change for a running boot service must originate in the
 * actual delivered RS SCHEDULING_START after its restrictive privilege edit.
 * The endpoint and static privilege identity are checked again at each
 * stage. Once assigned, ordinary scheduling remains scoped by p_scheduler.
 * No PM-originated request or unrelated SCHEDCTL can acquire a service. */
enum { RS_SCHED_PROVED=1, RS_SCHED_DELIVERED, RS_SCHED_CLAIMED };

static int
boot_static_sched_service(struct proc *target)
{
    return target && target->p_nr>=0 && target->p_nr<NR_BOOT_MODULES &&
        target!=proc_addr(RS_PROC_NR) && target!=proc_addr(VM_PROC_NR) &&
        target!=proc_addr(SCHED_PROC_NR) && target!=proc_addr(INIT_PROC_NR) &&
        amd64_boot_copy_ready(target) &&
        priv(target)->s_id==static_priv_id(target->p_nr) &&
        priv(target)->s_proc_nr==target->p_nr &&
        (priv(target)->s_flags&SYS_PROC) && target->p_cpu==0;
}

static int
boot_rs_sched_context(struct proc *sched, struct proc *target)
{
    struct proc *rs=proc_addr(RS_PROC_NR);
    return sched==proc_addr(SCHED_PROC_NR) &&
        amd64_boot_copy_ready(sched) &&
        priv(sched)->s_id==static_priv_id(SCHED_PROC_NR) &&
        (priv(sched)->s_flags&SYS_PROC) &&
        boot_rs_edit_active(rs) && RTS_ISSET(rs,RTS_RECEIVING) &&
        rs->p_getfrom_e==sched->p_endpoint &&
        boot_static_sched_service(target) &&
        target->p_endpoint==boot_rs_start.priv_target &&
        priv(target)->s_id==boot_rs_start.priv_id &&
        boot_rs_start.start.rss_scheduler==sched->p_endpoint &&
        (!target->p_scheduler || target->p_scheduler==sched);
}

static void
boot_rs_sched_delivery(struct proc *p, const message *m)
{
    if (p!=proc_addr(SCHED_PROC_NR) || m->m_source!=RS_PROC_NR ||
        m->m_type!=SCHEDULING_START ||
        boot_rs_start.schedule_pending!=RS_SCHED_PROVED)
        return;
    /* Consume the proof on this attempt, including mismatches. */
    boot_rs_start.schedule_pending=0;
    const mess_lsys_sched_scheduling_start *req=&m->m_lsys_sched_scheduling_start;
    struct proc *target=endpoint_lookup(req->endpoint);
    if (!boot_rs_sched_context(p,target) || req->parent!=RS_PROC_NR ||
        !amd64_rs_edit_schedule_matches(
            boot_rs_start.start.rss_priority,boot_rs_start.start.rss_quantum,
            boot_rs_start.start.rss_cpu,req->maxprio,req->quantum,
            boot_rs_start.start.rss_cpu,target->p_cpu,TASK_Q,NR_SCHED_QUEUES))
        return;
    boot_rs_start.schedule_pending=RS_SCHED_DELIVERED;
}

static int
boot_rs_sched_claim(struct proc *p, struct proc *target, const message *m)
{
    if (boot_rs_start.schedule_pending!=RS_SCHED_DELIVERED ||
        m->m_lsys_krn_schedctl.flags!=0 || !boot_rs_sched_context(p,target))
        return EPERM;
    return OK;
}

static int
boot_rs_sched_initial(struct proc *p, struct proc *target, const message *m)
{
    return boot_rs_start.schedule_pending==RS_SCHED_CLAIMED &&
        boot_rs_sched_context(p,target) && target->p_scheduler==p &&
        m->m_lsys_krn_schedule.priority==boot_rs_start.start.rss_priority &&
        boot_rs_start.start.rss_quantum>0 &&
        m->m_lsys_krn_schedule.quantum==boot_rs_start.start.rss_quantum &&
        m->m_lsys_krn_schedule.cpu>=0 &&
        (unsigned)m->m_lsys_krn_schedule.cpu==target->p_cpu &&
        !!m->m_lsys_krn_schedule.niced==
            (boot_rs_start.start.rss_priority>USER_Q);
}

static void
boot_rs_sched_result(struct proc *p, const message *request, vir_bytes reply_addr)
{
    if (p!=proc_addr(SCHED_PROC_NR)) return;
    if (request->m_type==SYS_SCHEDCTL &&
        boot_rs_start.schedule_pending==RS_SCHED_DELIVERED) {
        struct proc *target=endpoint_lookup(request->m_lsys_krn_schedctl.endpoint);
        message reply;
        if (!boot_rs_sched_context(p,target)) return;
        boot_rs_start.schedule_pending=0;
        if (copy_msg_from_user((message *)reply_addr,&reply)==OK &&
            reply.m_source==SYSTEM && reply.m_type==OK && target->p_scheduler==p)
            boot_rs_start.schedule_pending=RS_SCHED_CLAIMED;
    } else if (request->m_type==SYS_SCHEDULE &&
        boot_rs_start.schedule_pending==RS_SCHED_CLAIMED) {
        struct proc *target=endpoint_lookup(request->m_lsys_krn_schedule.endpoint);
        message reply;
        if (!boot_rs_sched_initial(p,target,request)) return;
        if (copy_msg_from_user((message *)reply_addr,&reply)==OK &&
            reply.m_source==SYSTEM && reply.m_type==OK &&
            !RTS_ISSET(target,RTS_NO_QUANTUM) && target->p_cpu_time_left &&
            target->p_priority==boot_rs_start.start.rss_priority &&
            target->p_quantum_size_ms==(unsigned)boot_rs_start.start.rss_quantum &&
            !!(target->p_misc_flags&MF_NICED)==
                (boot_rs_start.start.rss_priority>USER_Q)) {
            boot_rs_start.schedule_pending=0;
#ifdef MINIX_AMD64_REAL_RS_ENTRY
            extern void amd64_test_rs_edit_stage(const char *);
            amd64_test_rs_edit_stage("userspace service scheduling verified");
#endif
        }
    }
}

/* Only the ordinary fresh-start operations already needed by production
 * RS. The common dispatch checks the caller's kernel-call privilege mask.
 * No general process memory access or grant consumption is enabled here. */
static int preflight_grant(struct proc *, const message *);

static int
boot_rs_request_allowed(struct proc *p, const message *m)
{
    switch (m->m_type) {
    case SYS_VIRCOPY:
        if (m->m_lsys_krn_sys_copy.flags)
            return boot_rs_edit_refused("copy: flags");
        return boot_rs_copy_allowed(p,m->m_lsys_krn_sys_copy.src_endpt,
            m->m_lsys_krn_sys_copy.src_addr,m->m_lsys_krn_sys_copy.dst_endpt,
            m->m_lsys_krn_sys_copy.dst_addr,m->m_lsys_krn_sys_copy.nr_bytes);
    case SYS_GETINFO:
        switch (m->m_lsys_krn_sys_getinfo.request) {
        case GET_WHOAMI: return OK;
        case GET_MACHINE:
            if (!(priv(p)->s_flags&ROOT_SYS_PROC) ||
                (m->m_lsys_krn_sys_getinfo.val_len!=0 &&
                 m->m_lsys_krn_sys_getinfo.val_len!=sizeof(machine))) return EINVAL;
            return check_range(p,m->m_lsys_krn_sys_getinfo.val_ptr,sizeof(machine),1);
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
    case SYS_SETALARM:
        return OK;
    case SYS_TIMES:
        return (m->m_lsys_krn_sys_times.endpt==SELF ||
                m->m_lsys_krn_sys_times.endpt==NONE) ? OK : ENOTSUP;
    case SYS_SCHEDCTL: {
        struct proc *target=boot_rs_target(p,m->m_lsys_krn_schedctl.endpoint);
        if (boot_rs_start.schedule_pending)
            return boot_rs_edit_schedule(p,target,m);
        if (!(priv(p)->s_flags&ROOT_SYS_PROC) || !target ||
            target==p || target==proc_addr(VM_PROC_NR) ||
            target==proc_addr(INIT_PROC_NR) || !priv(target) ||
            priv(target)->s_proc_nr!=target->p_nr ||
            !(priv(target)->s_flags&SYS_PROC) ||
            !RTS_ISSET(target,RTS_NO_PRIV|RTS_NO_QUANTUM) ||
            m->m_lsys_krn_schedctl.flags!=SCHEDCTL_FLAG_KERNEL ||
            m->m_lsys_krn_schedctl.priority<TASK_Q ||
            m->m_lsys_krn_schedctl.priority>=NR_SCHED_QUEUES ||
            m->m_lsys_krn_schedctl.quantum<=0 ||
            (m->m_lsys_krn_schedctl.cpu!=0 && m->m_lsys_krn_schedctl.cpu!=-1))
            return EPERM;
        return OK;
    }
    case SYS_PRIVCTL: {
        struct proc *target=boot_rs_target(p,m->m_lsys_krn_sys_privctl.endpt);
        if (m->m_lsys_krn_sys_privctl.request==SYS_PRIV_ALLOW) {
            if (!(priv(p)->s_flags&ROOT_SYS_PROC) || !target ||
                target==p || target==proc_addr(VM_PROC_NR) ||
                !priv(target) || priv(target)->s_proc_nr!=target->p_nr ||
                !RTS_ISSET(target,RTS_NO_PRIV) ||
                m->m_lsys_krn_sys_privctl.arg_ptr)
                return EPERM;
            if (target==proc_addr(INIT_PROC_NR)) {
                if ((priv(target)->s_flags&SYS_PROC) ||
                    (!RTS_ISSET(target,RTS_NO_QUANTUM) &&
                     (!target->p_cpu_time_left ||
                      target->p_scheduler!=proc_addr(SCHED_PROC_NR) ||
                      target->p_cpu!=0))) return EPERM;
            } else if (!(priv(target)->s_flags&SYS_PROC) ||
                RTS_ISSET(target,RTS_NO_QUANTUM) || !target->p_cpu_time_left ||
                target->p_scheduler || target->p_cpu!=0) return EPERM;
            return OK;
        }
        vir_bytes address=m->m_lsys_krn_sys_privctl.arg_ptr;
        if (m->m_lsys_krn_sys_privctl.request==SYS_PRIV_UPDATE_SYS)
            return boot_rs_restrict_update(p,target,address);
        struct priv requested;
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
        boot_diag_input=address;
        boot_diag_length=(size_t)length;
        return OK;
    }
    case SYS_STATECTL:
        if (m->m_lsys_krn_sys_statectl.request==SYS_STATE_SET_STATE_TABLE)
            return boot_empty_state_table(p,m);
        return m->m_lsys_krn_sys_statectl.request==SYS_STATE_CLEAR_IPC_FILTERS &&
            !m->m_lsys_krn_sys_statectl.address &&
            !m->m_lsys_krn_sys_statectl.length ? OK : ENOTSUP;
    case SYS_SETGRANT: {
        int count=m->m_lsys_krn_sys_setgrant.size;
        if (count<=0 || count>GRANT_MAX_IDX) return EINVAL;
        return check_range(p,m->m_lsys_krn_sys_setgrant.addr,
            (size_t)count*sizeof(cp_grant_t),0);
    }
    case SYS_SAFECOPYFROM: case SYS_SAFECOPYTO:
        return preflight_grant(p,m);
    default: return ENOTSUP;
    }
}

/* A delivered MFS request may read or write ordinary file data. A
 * write's source must be a regular user blocked on its exact VFS_WRITE;
 * other MFS operations may only return data to the original caller. */
static int
boot_mfs_grant_direction(int op, int user_op, int write, int system)
{
    if (write)
        return !system && op==REQ_WRITE && user_op==VFS_WRITE;
    switch (op) {
    case REQ_READ: return user_op==VFS_READ;
    case REQ_STAT: return user_op==VFS_STAT || user_op==VFS_LSTAT ||
        user_op==VFS_FSTAT;
    case REQ_RDLINK: return user_op==VFS_READLINK;
    case REQ_GETDENTS: return user_op==VFS_GETDENTS;
    default: return 0;
    }
}

/* Scope a common safecopy call to one registered direct grant or the
 * exact ordinary VFS -> root MFS I/O transaction. The common verifier
 * remains authoritative for every admitted call. No indirect grant or
 * unrelated cross-process copy is enabled by this boot path. */
static int
preflight_grant(struct proc *p, const message *m)
{
    struct proc *owner=endpoint_lookup(m->m_lsys_kern_safecopy.from_to);
    cp_grant_id_t id=m->m_lsys_kern_safecopy.gid;
    size_t bytes=m->m_lsys_kern_safecopy.bytes;
    if (!(priv(p)->s_flags&SYS_PROC) || owner==p ||
        !amd64_boot_copy_ready(owner) || !GRANT_VALID(id)) return EPERM;
    if (bytes>BOOT_COPY_MAX) return E2BIG;
    struct priv *sp=priv(owner);
    unsigned idx=GRANT_IDX(id);
    if (sp->s_grant_endpoint!=owner->p_endpoint || sp->s_grant_entries<=0 ||
        sp->s_grant_entries>GRANT_MAX_IDX || idx>=(unsigned)sp->s_grant_entries ||
        !sp->s_grant_table || idx>(UINTPTR_MAX-sp->s_grant_table)/sizeof(cp_grant_t))
        return EPERM;
    vir_bytes address=sp->s_grant_table+idx*sizeof(cp_grant_t);
    cp_grant_t entry;
    if (copy_vm(owner,address,&entry,sizeof(entry),0)!=OK) return EPERM;
    if (!(entry.cp_flags&CPF_DIRECT) ||
        (entry.cp_flags&(CPF_INDIRECT|CPF_MAGIC|CPF_TRY))) {
        int tty=p==proc_addr(TTY_PROC_NR);
        int write=m->m_type==SYS_SAFECOPYFROM;
        int required=CPF_MAGIC|CPF_USED|CPF_VALID|(write ? CPF_READ : CPF_WRITE);
        if (owner!=proc_addr(VFS_PROC_NR) ||
            (entry.cp_flags&~CPF_TRY)!=required ||
            entry.cp_seq!=GRANT_SEQ(id) ||
            entry.cp_u.cp_magic.cp_who_to!=p->p_endpoint) return ENOTSUP;
        if (tty) {
            if (entry.cp_flags&CPF_TRY) return ENOTSUP;
        } else if (p==proc_addr(PFS_PROC_NR)) {
            if (boot_pipe_io.grant!=id ||
                boot_pipe_io.bytes!=entry.cp_u.cp_magic.cp_len ||
                (boot_pipe_io.op==REQ_STAT ? write :
                 boot_pipe_io.op!=(write ? REQ_WRITE : REQ_READ)))
                return ENOTSUP;
        } else if (p!=proc_addr(MFS_PROC_NR) ||
            !boot_mfs_io.active || boot_mfs_io.awaiting_block ||
            boot_mfs_io.cache_op || boot_mfs_io.id!=id ||
            entry.cp_u.cp_magic.cp_len!=boot_mfs_io.length)
            return ENOTSUP;
        struct proc *target=endpoint_lookup(entry.cp_u.cp_magic.cp_who_from);
        if (!target || target->p_nr<0 || target->p_nr>=NR_PROCS ||
            !amd64_boot_copy_ready(target) ||
            ((priv(target)->s_flags&SYS_PROC) &&
             (p!=proc_addr(MFS_PROC_NR) || write ||
              !boot_rs_file_io(target,boot_user_io[target->p_nr].op))) ||
            !RTS_ISSET(target,RTS_RECEIVING) ||
            target->p_getfrom_e!=owner->p_endpoint ||
            boot_user_io[target->p_nr].endpoint!=target->p_endpoint)
            return EPERM;
        vir_bytes base=boot_user_io[target->p_nr].start;
        size_t length=boot_user_io[target->p_nr].length;
        vir_bytes start=entry.cp_u.cp_magic.cp_start;
        size_t len=entry.cp_u.cp_magic.cp_len;
        vir_bytes offset=m->m_lsys_kern_safecopy.offset;
        int op=boot_user_io[target->p_nr].op;
        if (p==proc_addr(MFS_PROC_NR) &&
            !boot_mfs_grant_direction(boot_mfs_io.op,op,write,
                !!(priv(target)->s_flags&SYS_PROC)))
            return EPERM;
        if (tty && boot_user_io[target->p_nr].tty_op==CDEV_IOCTL) {
            /* The actual original ordinary TTY ioctl, matching CDEV ioctl
             * and exact common VFS-magic grant; no generic device access. */
            if (op!=VFS_IOCTL || boot_user_io[target->p_nr].tty_grant!=id ||
                !amd64_tty_ioctl_grant_matches(boot_user_io[target->p_nr].tty_request,
                    write,base,length,start,len,offset,bytes))
                return EPERM;
        } else if (p==proc_addr(PFS_PROC_NR) && boot_pipe_io.op==REQ_STAT) {
            /* A pipe stat is exactly one fixed-size fstat result.
             * It has no application path or variable-length data. */
            if (op!=VFS_FSTAT || start!=base || len!=length ||
                length!=sizeof(struct stat) || offset!=0 || bytes!=length)
                return EPERM;
        } else if (p==proc_addr(MFS_PROC_NR) && boot_mfs_io.op==REQ_GETDENTS) {
            /* Directory data may be returned in several consecutive
             * records, but the grant must describe precisely the
             * original directory syscall's buffer and length. */
            if (op!=VFS_GETDENTS ||
                !amd64_directory_io_range(base,length,start,len,offset,bytes))
                return EPERM;
        } else if (p==proc_addr(MFS_PROC_NR) &&
            boot_mfs_io.op!=REQ_READ && boot_mfs_io.op!=REQ_WRITE) {
            if (start!=base) return EPERM;
        } else if (op!=(write ? VFS_WRITE : VFS_READ) ||
            (tty && (boot_user_io[target->p_nr].tty_op!=(write ? CDEV_WRITE : CDEV_READ) ||
                boot_user_io[target->p_nr].tty_grant!=id || start!=base || len!=length)))
            return EPERM;
        if (!length || start<base || start-base>length ||
            len>length-(start-base) || offset>len || bytes>len-offset)
            return EPERM;
        grant_io_target=target;
        vir_bytes local=(vir_bytes)m->m_lsys_kern_safecopy.address;
        grant_io_source=write ? start+offset : local;
        grant_io_destination=write ? local : start+offset;
        grant_io_id=id;
        grant_io_try=!!(entry.cp_flags&CPF_TRY);
    }
    grant_owner=owner;
    grant_entry=address;
    grant_bytes=bytes;
    grant_access=m->m_type==SYS_SAFECOPYFROM ? CPF_READ : CPF_WRITE;
    return OK;
}

/* Until the whole native call table is qualified, return explicit errors
 * for unsupported service calls. The common dispatch still performs all
 * per-service call-mask, endpoint and grant checks on admitted calls. */
static int
boot_tty_irq_allowed(struct proc *p, const message *m)
{
    if (p!=proc_addr(TTY_PROC_NR) || !amd64_boot_copy_ready(p) ||
        !priv(p) || priv(p)->s_proc_nr!=p->p_nr || !(priv(p)->s_flags&SYS_PROC))
        return EPERM;
    int request=m->m_lsys_krn_sys_irqctl.request;
    int id=m->m_lsys_krn_sys_irqctl.hook_id;
    if (request==IRQ_SETPOLICY) {
        int irq=m->m_lsys_krn_sys_irqctl.vector;
        if ((irq!=3 && irq!=4) || id!=irq ||
            m->m_lsys_krn_sys_irqctl.policy!=IRQ_REENABLE)
            return EINVAL;
        struct priv *sp=priv(p);
        if (sp->s_flags&CHECK_IRQ) {
            if (sp->s_nr_irq<0 || sp->s_nr_irq>NR_IRQ) return EPERM;
            int i;
            for (i=0;i<sp->s_nr_irq;i++) if (sp->s_irq_tab[i]==irq) break;
            if (i==sp->s_nr_irq) return EPERM;
        }
        return OK;
    }
    if (request!=IRQ_ENABLE && request!=IRQ_DISABLE && request!=IRQ_RMPOLICY)
        return EINVAL;
    if (id<1 || id>NR_IRQ_HOOKS) return EINVAL;
    const irq_hook_t *hook=&irq_hooks[id-1];
    if (hook->proc_nr_e!=p->p_endpoint ||
        (hook->irq!=3 && hook->irq!=4) || hook->notify_id!=(irq_id_t)hook->irq)
        return EPERM;
    return OK;
}

/* PM remains the authorized service. The ordinary do_copy handler still
 * validates the endpoints, performs the normal kernel call and reaches
 * virtual_copy_f, which rechecks this same scope and the mapped pages. */
static int
boot_pm_param_copy_allowed(struct proc *caller, endpoint_t source,
    vir_bytes src, endpoint_t destination, vir_bytes dst, size_t n)
{
    if (boot_pm_param.phase==AMD64_PARAM_IDLE ||
        caller!=proc_addr(PM_PROC_NR) || caller!=get_cpulocal_var(proc_ptr))
        return EPERM;
    struct proc *user=endpoint_lookup(boot_pm_param.owner);
    if (!user || !amd64_boot_copy_ready(user) ||
        priv(user)!=priv_addr(USER_PRIV_ID) || (priv(user)->s_flags&SYS_PROC) ||
        !RTS_ISSET(user,RTS_RECEIVING) || RTS_ISSET(user,RTS_SENDING) ||
        (user->p_misc_flags&MF_DELIVERMSG) || user->p_getfrom_e!=caller->p_endpoint)
        return EPERM;
    if (source==SELF) source=caller->p_endpoint;
    if (destination==SELF) destination=caller->p_endpoint;
    int input=source==user->p_endpoint && destination==caller->p_endpoint;
    if (!input && (source!=caller->p_endpoint || destination!=user->p_endpoint))
        return EPERM;
    if (!amd64_param_matches(&boot_pm_param,user->p_endpoint,input,
        input ? src : dst,n,sizeof(struct sysgetenv))) return EPERM;
    return check_range(input ? user : caller,src,n,0)==OK &&
        check_range(input ? caller : user,dst,n,1)==OK ? OK : EFAULT;
}

static int
boot_pm_sigaction_copy_allowed(struct proc *caller, endpoint_t source,
    vir_bytes src, endpoint_t destination, vir_bytes dst, size_t n)
{
    struct proc *user=endpoint_lookup(boot_pm_sigaction_owner);
    if (!user || !amd64_boot_copy_ready(user) || (priv(user)->s_flags&SYS_PROC) ||
        caller!=proc_addr(PM_PROC_NR) || caller!=get_cpulocal_var(proc_ptr) ||
        n!=sizeof(struct sigaction) || !RTS_ISSET(user,RTS_RECEIVING) ||
        user->p_getfrom_e!=caller->p_endpoint) return EPERM;
    /* PM returns the old disposition before reading the replacement. */
    if (boot_pm_sigaction_output) {
        if (source!=caller->p_endpoint || destination!=user->p_endpoint ||
            dst!=boot_pm_sigaction_output) return EPERM;
        if (check_range(caller,src,n,0)!=OK || check_range(user,dst,n,1)!=OK)
            return EFAULT;
    } else {
        if (!boot_pm_sigaction_input || source!=user->p_endpoint ||
            destination!=caller->p_endpoint || src!=boot_pm_sigaction_input)
            return EPERM;
        if (check_range(user,src,n,0)!=OK || check_range(caller,dst,n,1)!=OK)
            return EFAULT;
    }
    return OK;
}

static int
boot_table_allowed(struct proc *p, endpoint_t source, vir_bytes src,
    endpoint_t destination, vir_bytes dst, size_t n)
{
    struct proc *mib=proc_addr(MIB_PROC_NR);
    if ((p!=proc_addr(PM_PROC_NR) && p!=proc_addr(VFS_PROC_NR) && p!=proc_addr(VM_PROC_NR)) ||
        p!=get_cpulocal_var(proc_ptr) || boot_init_mib.provider!=p->p_endpoint ||
        (source!=SELF && source!=p->p_endpoint) || destination!=mib->p_endpoint ||
        !RTS_ISSET(mib,RTS_RECEIVING) || mib->p_getfrom_e!=p->p_endpoint ||
        !n || n>BOOT_COPY_MAX || n!=boot_init_mib.table_len ||
        !dst || dst!=boot_init_mib.table) return EPERM;
    return check_range(p,src,n,0)==OK && check_range(mib,dst,n,1)==OK ? OK : EFAULT;
}

static int
boot_mib_subrange(vir_bytes base, size_t len, vir_bytes va, size_t n)
{
    return base && n && va>=base && va-base<len && n<=len-(va-base);
}

static int
boot_mib_copy_allowed(struct proc *caller, endpoint_t source, vir_bytes src,
    endpoint_t destination, vir_bytes dst, size_t n)
{
    struct proc *init=endpoint_lookup(boot_init_mib.owner);
    if (!init || !amd64_boot_copy_ready(init)) return EPERM;
    MIB_TRACE(5,!!boot_init_mib.input+2*!!boot_init_mib.output+4*!!boot_init_mib.aux,
        (source==init->p_endpoint ? 1u : 0u)|(destination==init->p_endpoint ? 2u : 0u)|
        (source==SELF || source==caller->p_endpoint ? 4u : 0u)|
        (destination==SELF || destination==caller->p_endpoint ? 8u : 0u)|
        (RTS_ISSET(init,RTS_RECEIVING) && init->p_getfrom_e==caller->p_endpoint ? 16u : 0u),
        (unsigned)n);
    if (caller!=proc_addr(MIB_PROC_NR) || caller!=get_cpulocal_var(proc_ptr) ||
        !RTS_ISSET(init,RTS_RECEIVING) || init->p_getfrom_e!=caller->p_endpoint ||
        !n || n>AMD64_BOOTSTRAP_PAGE_SIZE) return EPERM;
    if (source==SELF) source=caller->p_endpoint;
    if (destination==SELF) destination=caller->p_endpoint;
    struct proc *from, *to;
    if (source==init->p_endpoint && destination==caller->p_endpoint &&
        ((boot_init_mib.input && src==boot_init_mib.input && n==boot_init_mib.input_len) ||
         boot_mib_subrange(boot_init_mib.aux,boot_init_mib.aux_len,src,n))) {
        from=init; to=caller;
    } else if (source==caller->p_endpoint && destination==init->p_endpoint &&
        boot_mib_subrange(boot_init_mib.output,boot_init_mib.output_len,dst,n)) {
        from=caller; to=init;
    } else return EPERM;
    if (check_range(from,src,n,0)!=OK || check_range(to,dst,n,1)!=OK) return EFAULT;
    return OK;
}

int
amd64_boot_fork_authorized(struct proc *parent, int slot)
{
    struct proc *vm=proc_addr(VM_PROC_NR), *pm=proc_addr(PM_PROC_NR);
    return parent && parent==endpoint_lookup(boot_vm_fork_parent) &&
        (parent==proc_addr(INIT_PROC_NR) || parent->p_nr>=NR_BOOT_MODULES) &&
        parent->p_endpoint==boot_vm_fork_parent &&
        slot==boot_vm_fork_slot && slot>=NR_BOOT_MODULES && slot<NR_PROCS &&
        isemptyp(proc_addr(slot)) && get_cpulocal_var(proc_ptr)==vm &&
        amd64_boot_copy_ready(parent) && priv(parent)==priv_addr(USER_PRIV_ID) &&
        !(priv(parent)->s_flags&SYS_PROC) &&
        RTS_ISSET(parent,RTS_RECEIVING) && !RTS_ISSET(parent,RTS_SENDING) &&
        !(parent->p_misc_flags&MF_DELIVERMSG) && parent->p_getfrom_e==pm->p_endpoint &&
        RTS_ISSET(pm,RTS_RECEIVING) && pm->p_getfrom_e==vm->p_endpoint;
}

static int
boot_vm_fork_copy_allowed(struct proc *caller, endpoint_t source, vir_bytes src,
    endpoint_t destination, vir_bytes dst, size_t n)
{
    struct proc *parent=endpoint_lookup(boot_vm_fork_parent), *pm=proc_addr(PM_PROC_NR);
    if (caller!=proc_addr(VM_PROC_NR) || caller!=get_cpulocal_var(proc_ptr) ||
        !amd64_boot_fork_authorized(parent,boot_vm_fork_slot) ||
        source!=parent->p_endpoint || (destination!=SELF && destination!=caller->p_endpoint) ||
        !RTS_ISSET(parent,RTS_RECEIVING) || parent->p_getfrom_e!=pm->p_endpoint ||
        !RTS_ISSET(pm,RTS_RECEIVING) || pm->p_getfrom_e!=caller->p_endpoint ||
        n!=AMD64_BOOTSTRAP_PAGE_SIZE || ((src|dst)&(AMD64_BOOTSTRAP_PAGE_SIZE-1)))
        return EPERM;
    if (check_range(parent,src,n,0)!=OK || check_range(caller,dst,n,1)!=OK) return EFAULT;
    return amd64_boot_vm_self_owned_page(caller,dst);
}

/* VFS fetch_name uses sys_datacopy_try. The blocked caller supplies the
 * entire pathname, including the terminator checked by fetch_name. */
static int
vfs_path_allowed(struct proc *vfs, endpoint_t source, vir_bytes src,
    endpoint_t destination, vir_bytes dst, size_t n)
{
    struct proc *u=endpoint_lookup(source);
    if (vfs!=proc_addr(VFS_PROC_NR) || vfs!=get_cpulocal_var(proc_ptr) ||
        !u || u->p_nr<0 || u->p_nr>=NR_PROCS || !amd64_boot_copy_ready(u) ||
        ((priv(u)->s_flags&SYS_PROC) &&
         !boot_rs_file_io(u,boot_user_io[u->p_nr].op)) ||
        !RTS_ISSET(u,RTS_RECEIVING) || u->p_getfrom_e!=vfs->p_endpoint ||
        (destination!=SELF && destination!=vfs->p_endpoint) ||
        boot_user_io[u->p_nr].endpoint!=source || !n || n>AMD64_BOOTSTRAP_PAGE_SIZE ||
        !((src==boot_user_io[u->p_nr].path && n==boot_user_io[u->p_nr].path_len) ||
          (boot_user_io[u->p_nr].op==VFS_RENAME &&
           src==boot_user_io[u->p_nr].second_path && n==boot_user_io[u->p_nr].second_len)))
        return EPERM;
    return check_range(u,src,n,0)==OK && check_range(vfs,dst,n,1)==OK ? OK : EFAULT;
}

/* Admit only the original blocked caller's exact struct flock. The
 * common VFS lock handler checks the file descriptor, sharing mode,
 * ownership and lock conflicts. F_GETLK alone has a write-back, after
 * the input was successfully read. F_SETLKW may be retried on revival. */
static int
vfs_try_copy_allowed(struct proc *vfs, endpoint_t source, vir_bytes src,
    endpoint_t destination, vir_bytes dst, size_t n)
{
    if (vfs!=proc_addr(VFS_PROC_NR) || vfs!=get_cpulocal_var(proc_ptr))
        return EPERM;
    if (source==SELF) source=vfs->p_endpoint;
    if (destination==SELF) destination=vfs->p_endpoint;
    int input=destination==vfs->p_endpoint && source!=vfs->p_endpoint;
    if (!input && (source!=vfs->p_endpoint || destination==vfs->p_endpoint))
        return EPERM;
    struct proc *u=endpoint_lookup(input ? source : destination);
    if (!u || u->p_nr<0 || u->p_nr>=NR_PROCS ||
        boot_user_io[u->p_nr].op!=VFS_FCNTL)
        return vfs_path_allowed(vfs,source,src,destination,dst,n);
    if (!amd64_boot_copy_ready(u) || (priv(u)->s_flags&SYS_PROC) ||
        !RTS_ISSET(u,RTS_RECEIVING) || RTS_ISSET(u,RTS_SENDING) ||
        (u->p_misc_flags&MF_DELIVERMSG) || u->p_getfrom_e!=vfs->p_endpoint ||
        boot_user_io[u->p_nr].endpoint!=u->p_endpoint ||
        !amd64_flock_transfer(boot_user_io[u->p_nr].flock_cmd,input,
            boot_user_io[u->p_nr].flock_read,boot_user_io[u->p_nr].start,
            boot_user_io[u->p_nr].length,input ? src : dst,n))
        return EPERM;
    return check_range(input ? u : vfs,src,n,0)==OK &&
        check_range(input ? vfs : u,dst,n,1)==OK ? OK : EFAULT;
}

/* Copy only the original path/frame named by the actual PM_EXEC and
 * its matching forwarded VFS request. Both roots and the entire copy
 * are validated before the normal kernel copy handler runs. */
static int
boot_exec_input_allowed(struct proc *caller, endpoint_t source, vir_bytes src,
    endpoint_t destination, vir_bytes dst, size_t n)
{
    struct proc *from=endpoint_lookup(boot_exec.owner);
    if (caller!=proc_addr(VFS_PROC_NR) || caller!=get_cpulocal_var(proc_ptr) ||
        !boot_exec.forwarded || !from || !amd64_boot_copy_ready(from) ||
        from->p_nr<NR_BOOT_MODULES || source!=from->p_endpoint ||
        (destination!=SELF && destination!=caller->p_endpoint) ||
        !RTS_ISSET(from,RTS_RECEIVING) || from->p_getfrom_e!=proc_addr(PM_PROC_NR)->p_endpoint ||
        !((src==boot_exec.path && n==boot_exec.path_len) ||
          (src==boot_exec.frame && n==boot_exec.frame_len)) || !n)
        return EPERM;
    return check_range(from,src,n,0)==OK && check_range(caller,dst,n,1)==OK ? OK : EFAULT;
}

int
amd64_boot_exec_authorized(struct proc *p, int commit)
{
    return p && get_cpulocal_var(proc_ptr)==proc_addr(VM_PROC_NR) &&
        p->p_endpoint==boot_exec.owner && p->p_nr>=NR_BOOT_MODULES &&
        boot_exec.forwarded && boot_exec.vm_staging &&
        (!commit || boot_exec.pm_approved) && amd64_boot_copy_ready(p) &&
        !(priv(p)->s_flags&SYS_PROC) && RTS_ISSET(p,RTS_RECEIVING) &&
        p->p_getfrom_e==PM_PROC_NR;
}

static int
boot_exec_pm_args_allowed(struct proc *caller, endpoint_t source, vir_bytes src,
    endpoint_t destination, vir_bytes dst, size_t n)
{
    struct proc *vfs=proc_addr(VFS_PROC_NR);
    struct proc *owner=endpoint_lookup(boot_exec.owner);
    if (!owner || !amd64_boot_copy_ready(owner) || !boot_exec.pm_pending ||
        !boot_exec.pm_args || caller!=proc_addr(PM_PROC_NR) ||
        caller!=get_cpulocal_var(proc_ptr) || source!=vfs->p_endpoint ||
        (destination!=SELF && destination!=caller->p_endpoint) ||
        src!=boot_exec.pm_args || n!=sizeof(struct exec_info) ||
        !RTS_ISSET(vfs,RTS_RECEIVING) || vfs->p_getfrom_e!=PM_PROC_NR ||
        !RTS_ISSET(owner,RTS_RECEIVING) || owner->p_getfrom_e!=PM_PROC_NR)
        return EPERM;
    return check_range(vfs,src,n,0)==OK && check_range(caller,dst,n,1)==OK ? OK : EFAULT;
}

static int
boot_service_request_allowed(struct proc *p, const message *m)
{
    switch (m->m_type) {
    case SYS_GETKSIG:
        /* Existing signal-manager handler also checks each target's manager. */
        return p==proc_addr(PM_PROC_NR) && p->p_endpoint==PM_PROC_NR ? OK : EPERM;
    case SYS_ENDKSIG: {
        struct proc *target=endpoint_lookup(m->m_sigcalls.endpt);
        return p==proc_addr(PM_PROC_NR) && p->p_endpoint==PM_PROC_NR &&
            target && priv(target) && priv(target)->s_sig_mgr==PM_PROC_NR &&
            RTS_ISSET(target,RTS_SIG_PENDING) ? OK : EPERM;
    }
    case SYS_CLEAR: {
        struct proc *target=endpoint_lookup(m->m_lsys_krn_sys_clear.endpt);
        if (p!=proc_addr(PM_PROC_NR) || !target || target->p_nr<NR_BOOT_MODULES ||
            !amd64_boot_copy_ready(target) || priv(target)!=priv_addr(USER_PRIV_ID) ||
            (priv(target)->s_flags&SYS_PROC) || !RTS_ISSET(target,RTS_PROC_STOP))
            return EPERM;
        return OK;
    }
    case SYS_RUNCTL: {
        struct proc *target=endpoint_lookup(m->RC_ENDPT);
        if (p!=proc_addr(PM_PROC_NR) || p!=get_cpulocal_var(proc_ptr) ||
            !target || !amd64_boot_copy_ready(target) ||
            priv(target)!=priv_addr(USER_PRIV_ID) || (priv(target)->s_flags&SYS_PROC) ||
            !amd64_pm_runctl_slot(target->p_nr,target->p_endpoint,
                NR_BOOT_MODULES,NR_PROCS,INIT_PROC_NR,
                priv(target)->s_sig_mgr==PM_PROC_NR))
            return EPERM;
        int receiving=RTS_ISSET(target,RTS_RECEIVING);
        int from_pm=target->p_getfrom_e==p->p_endpoint;
        int stopped=RTS_ISSET(target,RTS_PROC_STOP);
        /* Exit/exec stop remains a dynamic-user operation; INIT only
         * participates in the ordinary caught-signal stop/resume pair. */
        if (m->RC_ACTION==RC_STOP && !m->RC_FLAGS)
            return target->p_nr>=NR_BOOT_MODULES && ((receiving && from_pm) ||
                boot_pagefault_signal_pending(target)) ? OK : EPERM;
        /* A normal PM signal stop may interrupt a pending PM or VFS
         * call. Do not admit unrelated running/sending processes here.
         * The common do_runctl handler sets the actual stop/delay flags. */
        if (m->RC_ACTION==RC_STOP && m->RC_FLAGS==RC_DELAY)
            return (amd64_pm_delay_waiting(receiving,from_pm ||
                target->p_getfrom_e==proc_addr(VFS_PROC_NR)->p_endpoint,
                RTS_ISSET(target,RTS_SENDING),stopped) ||
                (boot_pagefault_signal_pending(target) &&
                 !RTS_ISSET(target,RTS_SENDING) && !stopped)) ? OK : EPERM;
        if (m->RC_ACTION==RC_RESUME && !m->RC_FLAGS)
            return amd64_pm_signal_resume_matches(
                &boot_pm_signal_stop[target->p_nr],target->p_endpoint,stopped) ? OK : EPERM;
        return EPERM;
    }
    case SYS_EXEC: {
        const vir_bytes name=m->m_lsys_krn_sys_exec.name;
        if (p!=proc_addr(PM_PROC_NR) ||
            !amd64_boot_exec_ready(endpoint_lookup(m->m_lsys_krn_sys_exec.endpt),
                m->m_lsys_krn_sys_exec.ip,m->m_lsys_krn_sys_exec.stack,
                m->m_lsys_krn_sys_exec.ps_str)) return EPERM;
        if (!name || check_range(p,name,PROC_NAME_LEN-1,0)!=OK) return EFAULT;
        boot_pm_exec_name=name;
        return OK;
    }
    case SYS_DEVIO:
        /* do_devio also checks ownership, range, direction and width. */
        return p==proc_addr(TTY_PROC_NR) ||
            (p->p_nr>=NR_BOOT_MODULES && priv(p) &&
             (priv(p)->s_flags&(SYS_PROC|CHECK_IO_PORT))==(SYS_PROC|CHECK_IO_PORT) &&
             priv(p)->s_nr_io_range==1 && priv(p)->s_io_tab[0].ior_base==0x70 &&
             priv(p)->s_io_tab[0].ior_limit==0x71) ? OK : EPERM;
    case SYS_IRQCTL:
        return boot_tty_irq_allowed(p,m);
    case SYS_GETINFO:
        switch (m->m_lsys_krn_sys_getinfo.request) {
        case GET_WHOAMI: case GET_HZ: case GET_IMAGE: case GET_MONPARAMS:
        case GET_MACHINE: case GET_KINFO: case GET_PROC: case GET_CPUINFO:
        case GET_NCPUONLINE: case GET_LOADINFO: case GET_PROC_SNAPSHOT:
            return (priv(p)->s_flags&SYS_PROC) ? OK : EPERM;
        case GET_PRIV: {
            struct proc *q=m->m_lsys_krn_sys_getinfo.val_len2_e==SELF ?
                p : endpoint_lookup(m->m_lsys_krn_sys_getinfo.val_len2_e);
            return (priv(p)->s_flags&SYS_PROC) && q && priv(q) ?
                OK : EPERM;
        }
        case GET_CPUTICKS:
            return (priv(p)->s_flags&SYS_PROC) &&
                m->m_lsys_krn_sys_getinfo.val_len2_e==0 ? OK : EINVAL;
        default: return ENOTSUP;
        }
    case SYS_TIMES: case SYS_SETALARM:
        return OK;
    case SYS_STIME: case SYS_SETTIME:
        return p==proc_addr(PM_PROC_NR) ? OK : EPERM;
    case SYS_SIGSEND: case SYS_SIGRETURN: case SYS_GETMCONTEXT:
    case SYS_SETMCONTEXT:
        return p==proc_addr(PM_PROC_NR) ? OK : EPERM;
    case SYS_SCHEDCTL: {
        struct proc *target=endpoint_lookup(m->m_lsys_krn_schedctl.endpoint);
        if (boot_static_sched_service(target))
            return boot_rs_sched_claim(p,target,m);
        /* PM requests scheduling through SCHED, which claims INIT first. */
        if (p!=proc_addr(SCHED_PROC_NR) || (!target || (target!=proc_addr(INIT_PROC_NR) && target->p_nr<NR_BOOT_MODULES)) ||
            !boot_ipc_target_ready(target) || (priv(target)->s_flags&SYS_PROC) ||
            !RTS_ISSET(target,RTS_NO_QUANTUM) ||
            (target->p_scheduler && target->p_scheduler!=p) ||
            m->m_lsys_krn_schedctl.flags!=0)
            return EPERM;
        return OK;
    }
    case SYS_SCHEDULE: {
        struct proc *target=endpoint_lookup(m->m_lsys_krn_schedule.endpoint);
        int system=boot_static_sched_service(target);
        if (p!=proc_addr(SCHED_PROC_NR) || !target || target->p_scheduler!=p ||
            (!system && ((target!=proc_addr(INIT_PROC_NR) && target->p_nr<NR_BOOT_MODULES) ||
             !boot_ipc_target_ready(target) || (priv(target)->s_flags&SYS_PROC))) ||
            (system && boot_rs_start.schedule_pending==RS_SCHED_CLAIMED &&
             target->p_endpoint==boot_rs_start.priv_target &&
             !boot_rs_sched_initial(p,target,m)) ||
            m->m_lsys_krn_schedule.priority < -1 ||
            (system && m->m_lsys_krn_schedule.priority==TASK_Q) ||
            (system && m->m_lsys_krn_schedule.quantum>500) ||
            m->m_lsys_krn_schedule.priority >= NR_SCHED_QUEUES ||
            (m->m_lsys_krn_schedule.quantum<=0 &&
             m->m_lsys_krn_schedule.quantum!=-1) ||
            (RTS_ISSET(target,RTS_NO_QUANTUM) &&
             m->m_lsys_krn_schedule.quantum<=0) ||
            (m->m_lsys_krn_schedule.cpu!=0 && m->m_lsys_krn_schedule.cpu!=-1))
            return EPERM;
        return OK;
    }
    case SYS_MEMSET:
        if (m->m_lsys_krn_sys_memset.process==NONE)
            return p==proc_addr(VM_PROC_NR) ? OK : EPERM;
        return m->m_lsys_krn_sys_memset.process==SELF ||
            m->m_lsys_krn_sys_memset.process==p->p_endpoint ? OK : EPERM;
    case SYS_STATECTL:
        if (m->m_lsys_krn_sys_statectl.request==SYS_STATE_CLEAR_IPC_REFS)
            return preflight_own_ipc_reset(p,m);
        if (m->m_lsys_krn_sys_statectl.request==SYS_STATE_SET_STATE_TABLE)
            return boot_empty_state_table(p,m);
        return m->m_lsys_krn_sys_statectl.request==SYS_STATE_CLEAR_IPC_FILTERS &&
            !m->m_lsys_krn_sys_statectl.address &&
            !m->m_lsys_krn_sys_statectl.length ? OK : ENOTSUP;
    case SYS_SETGRANT: {
        int count=m->m_lsys_krn_sys_setgrant.size;
        if (count<=0 || count>GRANT_MAX_IDX) return EINVAL;
        return check_range(p,m->m_lsys_krn_sys_setgrant.addr,
            (size_t)count*sizeof(cp_grant_t),0);
    }
    case SYS_DIAGCTL: {
        int length=m->m_lsys_krn_sys_diagctl.len;
        vir_bytes address=m->m_lsys_krn_sys_diagctl.buf;
        if (m->m_lsys_krn_sys_diagctl.code!=DIAGCTL_CODE_DIAG ||
            !(priv(p)->s_flags&SYS_PROC) || length<1 || length>DIAG_BUFSIZE ||
            check_range(p,address,(size_t)length,0)!=OK)
            return EINVAL;
        boot_diag_input=address;
        boot_diag_length=(size_t)length;
        return OK;
    }
    case SYS_SAFECOPYFROM: case SYS_SAFECOPYTO:
        return preflight_grant(p,m);
    case SYS_VIRCOPY:
        if ((p==proc_addr(PM_PROC_NR) || p==proc_addr(VFS_PROC_NR) || p==proc_addr(VM_PROC_NR)) &&
            !m->m_lsys_krn_sys_copy.flags &&
            m->m_lsys_krn_sys_copy.dst_endpt==proc_addr(MIB_PROC_NR)->p_endpoint)
            return boot_table_allowed(p,m->m_lsys_krn_sys_copy.src_endpt,
                m->m_lsys_krn_sys_copy.src_addr,m->m_lsys_krn_sys_copy.dst_endpt,
                m->m_lsys_krn_sys_copy.dst_addr,m->m_lsys_krn_sys_copy.nr_bytes);
        if (p==proc_addr(VFS_PROC_NR) && m->m_lsys_krn_sys_copy.flags==CP_FLAG_TRY)
            return vfs_try_copy_allowed(p,m->m_lsys_krn_sys_copy.src_endpt,
                m->m_lsys_krn_sys_copy.src_addr,m->m_lsys_krn_sys_copy.dst_endpt,
                m->m_lsys_krn_sys_copy.dst_addr,m->m_lsys_krn_sys_copy.nr_bytes);
        if (p==proc_addr(PM_PROC_NR) && !m->m_lsys_krn_sys_copy.flags &&
            m->m_lsys_krn_sys_copy.src_endpt==VFS_PROC_NR)
            return boot_exec_pm_args_allowed(p,m->m_lsys_krn_sys_copy.src_endpt,
                m->m_lsys_krn_sys_copy.src_addr,m->m_lsys_krn_sys_copy.dst_endpt,
                m->m_lsys_krn_sys_copy.dst_addr,m->m_lsys_krn_sys_copy.nr_bytes);
        if (p==proc_addr(VFS_PROC_NR) && !m->m_lsys_krn_sys_copy.flags &&
            m->m_lsys_krn_sys_copy.src_endpt==boot_exec.owner)
            return boot_exec_input_allowed(p,m->m_lsys_krn_sys_copy.src_endpt,
                m->m_lsys_krn_sys_copy.src_addr,m->m_lsys_krn_sys_copy.dst_endpt,
                m->m_lsys_krn_sys_copy.dst_addr,m->m_lsys_krn_sys_copy.nr_bytes);
        if ((m->m_lsys_krn_sys_copy.src_endpt==SELF ||
             m->m_lsys_krn_sys_copy.src_endpt==p->p_endpoint) &&
            (m->m_lsys_krn_sys_copy.dst_endpt==SELF ||
             m->m_lsys_krn_sys_copy.dst_endpt==p->p_endpoint) &&
            !m->m_lsys_krn_sys_copy.flags) return OK;
        if (p==proc_addr(VM_PROC_NR) && !m->m_lsys_krn_sys_copy.flags &&
            boot_vm_fork_parent!=NONE &&
            m->m_lsys_krn_sys_copy.src_endpt==boot_vm_fork_parent)
            return boot_vm_fork_copy_allowed(p,m->m_lsys_krn_sys_copy.src_endpt,
                m->m_lsys_krn_sys_copy.src_addr,m->m_lsys_krn_sys_copy.dst_endpt,
                m->m_lsys_krn_sys_copy.dst_addr,m->m_lsys_krn_sys_copy.nr_bytes);
        if (p==proc_addr(MIB_PROC_NR) && !m->m_lsys_krn_sys_copy.flags)
            return boot_mib_copy_allowed(p,m->m_lsys_krn_sys_copy.src_endpt,
                m->m_lsys_krn_sys_copy.src_addr,m->m_lsys_krn_sys_copy.dst_endpt,
                m->m_lsys_krn_sys_copy.dst_addr,m->m_lsys_krn_sys_copy.nr_bytes);
        if (p==proc_addr(PM_PROC_NR) && !m->m_lsys_krn_sys_copy.flags &&
            boot_pm_param.phase!=AMD64_PARAM_IDLE &&
            (m->m_lsys_krn_sys_copy.src_endpt==boot_pm_param.owner ||
             m->m_lsys_krn_sys_copy.dst_endpt==boot_pm_param.owner))
            return boot_pm_param_copy_allowed(p,m->m_lsys_krn_sys_copy.src_endpt,
                m->m_lsys_krn_sys_copy.src_addr,m->m_lsys_krn_sys_copy.dst_endpt,
                m->m_lsys_krn_sys_copy.dst_addr,m->m_lsys_krn_sys_copy.nr_bytes);
        if (p==proc_addr(PM_PROC_NR) && !m->m_lsys_krn_sys_copy.flags &&
            boot_pm_sigaction_owner!=NONE &&
            (m->m_lsys_krn_sys_copy.src_endpt==boot_pm_sigaction_owner ||
             m->m_lsys_krn_sys_copy.dst_endpt==boot_pm_sigaction_owner))
            return boot_pm_sigaction_copy_allowed(p,m->m_lsys_krn_sys_copy.src_endpt,
                m->m_lsys_krn_sys_copy.src_addr,m->m_lsys_krn_sys_copy.dst_endpt,
                m->m_lsys_krn_sys_copy.dst_addr,m->m_lsys_krn_sys_copy.nr_bytes);
        return ENOTSUP;
    default: return ENOTSUP;
    }
}

static int
boot_sync_admission(struct proc *p, reg_t op, reg_t endpoint, vir_bytes address)
{
    if (endpoint!=(reg_t)(endpoint_t)endpoint &&
        endpoint!=(uint32_t)(endpoint_t)endpoint) return EINVAL;
    endpoint_t ep=(endpoint_t)endpoint;
    if (ep==ANY) {
        if (op!=RECEIVE) return EINVAL;
    } else {
        struct proc *target=endpoint_lookup(ep);
        if (!target) return EDEADSRCDST;
        if (iskernelp(target)) {
            /* Only notifications from kernel pseudo-tasks are reachable;
             * the actual kernel calls use the native interrupt gate. */
            if (op!=RECEIVE) return ENOTSUP;
        } else if (!boot_ipc_target_ready(target)) return ENOTSUP;
    }
    if (op==NOTIFY) return OK;
    return check_range(p,address,sizeof(message),op==RECEIVE || op==SENDREC);
}

struct stackframe_s *
amd64_boot_dispatch_kcall(struct stackframe_s *f, int ipc)
{
    struct proc *p=capture_user(f);
    struct proc *vm=proc_addr(VM_PROC_NR), *rs=proc_addr(RS_PROC_NR);
#ifdef MINIX_AMD64_REAL_VM_ENTRY
    extern void amd64_test_real_vm_progress(struct proc *, int);
    amd64_test_real_vm_progress(p,0);
#endif
    f=&p->p_reg;
    if (ipc) {
        reg_t op=f->retreg;
        int admission;
        if (p==proc_addr(MFS_PROC_NR) &&
            (op==SEND || op==SENDNB || op==SENDREC) &&
            (endpoint_t)f->di==proc_addr(VFS_PROC_NR)->p_endpoint)
            memset(&boot_mfs_io,0,sizeof(boot_mfs_io));
        if (op==SENDA) {
            admission=preflight_senda(p,f->si,f->di);
            if (admission==OK) {
                boot_ipc_op=SENDA;
                boot_senda_count=f->di;
                boot_senda_table=f->si;
                admission=do_ipc(op,f->di,f->si);
#ifdef MINIX_AMD64_REAL_SEF_CHECK
                if (p==vm && admission==OK) {
                    for (size_t i=0;i<boot_senda_count;++i) {
                        asynmsg_t e;
                        if (copy_vm(p,boot_senda_table+i*sizeof(e),&e,sizeof(e),0)!=OK)
                            panic("real VM SEF async result");
                        if (e.dst==rs->p_endpoint && e.msg.m_type==RS_INIT &&
                            e.msg.m_rs_init.result==OK &&
                            (e.flags&(AMF_VALID|AMF_NOREPLY))==(AMF_VALID|AMF_NOREPLY) &&
                            (((e.flags&AMF_DONE) && e.result==OK &&
                              (rs->p_misc_flags&MF_DELIVERMSG) &&
                              rs->p_delivermsg.m_source==p->p_endpoint &&
                              rs->p_delivermsg.m_type==RS_INIT) ||
                             (!(e.flags&AMF_DONE) &&
                              priv(p)->s_asyntab==boot_senda_table &&
                              priv(p)->s_asynsize==boot_senda_count &&
                              get_sys_bit(priv(rs)->s_asyn_pending,priv(p)->s_id)))) {
                            extern void amd64_test_real_vm_sef_async(void);
                            amd64_test_real_vm_sef_async();
                        }
                    }
                }
#endif
                boot_ipc_op=0;
                boot_senda_table=0;
                boot_senda_count=0;
            }
        } else if (op==MINIX_KERNINFO || op==SEND || op==SENDREC ||
            op==RECEIVE || op==SENDNB || op==NOTIFY) {
            admission=op==MINIX_KERNINFO ? OK :
                boot_sync_admission(p,op,f->di,f->si);
            if (op==RECEIVE || op==SENDREC || op==MINIX_KERNINFO)
                f->bx=0;
            if (admission==OK) {
                boot_ipc_op=op;
                boot_ipc_msg=f->si;
                admission=do_ipc(op,f->di,f->si);
                boot_ipc_msg=0;
                boot_ipc_op=0;
            }
        } else admission=EBADCALL;
#ifdef MINIX_AMD64_REAL_INIT_CHECK
        extern void amd64_test_real_init_error(struct proc *,const char *,int,int);
        amd64_test_real_init_error(p,"IPC",(int)op,admission);
#endif
        f->retreg=(reg_t)admission;
    } else {
        message request;
        if (check_range(p,f->di,sizeof(message),1)!=OK)
            panic("invalid boot kernel call buffer");
        boot_rs_priv_input=0;
        boot_rs_update_pending=0;
        boot_rs_update_consumed=0;
        boot_pm_exec_name=0;
        boot_diag_input=0;
        boot_diag_length=0;
        boot_cancel_destination=NULL;
        memset(boot_cancel,0,sizeof(boot_cancel));
        reset_grant_scope();
        if (copy_msg_from_user((message *)f->di,&request)!=OK)
            panic("invalid boot kernel request");
        int admission;
        if (p==rs) admission=boot_rs_request_allowed(p,&request);
        else if (p==vm && (request.m_type==SYS_VMCTL ||
            request.m_type==SYS_PHYSCOPY)) admission=OK;
        else admission=boot_service_request_allowed(p,&request);
        if (admission==OK) {
            /* Retain the checked target slot only for the duration of
             * this real ordinary PM kernel call, never as authorization. */
            struct proc *run_target=NULL;
            int32_t run_endpoint=NONE;
            int run_slot=-1;
            if (p==proc_addr(PM_PROC_NR) && request.m_type==SYS_RUNCTL)
                run_target=endpoint_lookup(request.RC_ENDPT);
            else if (p==proc_addr(PM_PROC_NR) && request.m_type==SYS_CLEAR)
                run_target=endpoint_lookup(request.m_lsys_krn_sys_clear.endpt);
            if (run_target) {
                run_endpoint=run_target->p_endpoint;
                run_slot=run_target->p_nr;
            }
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
            struct proc *pipe_stat_target=NULL;
            if (p==proc_addr(PFS_PROC_NR) && request.m_type==SYS_SAFECOPYTO &&
                boot_pipe_io.op==REQ_STAT)
                pipe_stat_target=grant_io_target;
            struct proc *tty_ioctl_target=NULL;
            if (p==proc_addr(TTY_PROC_NR) && request.m_type==SYS_SAFECOPYTO &&
                grant_io_target && grant_io_target->p_nr>=0 && grant_io_target->p_nr<NR_PROCS &&
                boot_user_io[grant_io_target->p_nr].tty_op==CDEV_IOCTL &&
                boot_user_io[grant_io_target->p_nr].tty_request==TIOCGLINED)
                tty_ioctl_target=grant_io_target;

#endif
            kernel_call((message *)f->di,p);
            if (p==proc_addr(PM_PROC_NR) && request.m_type==SYS_ENDKSIG) {
                struct proc *target=endpoint_lookup(request.m_sigcalls.endpt);
                message reply;
                if (boot_pagefault_user(target) &&
                    amd64_native_fault_matches(&boot_pagefault[target->p_nr],
                        target->p_endpoint,target->p_seg.p_cr3,AMD64_NATIVE_FAULT_SIGNAL) &&
                    copy_msg_from_user((message *)f->di,&reply)==OK &&
                    reply.m_source==SYSTEM && reply.m_type==OK &&
                    !RTS_ISSET(target,RTS_SIG_PENDING))
                    amd64_boot_forget_pagefault(target);
            }
            boot_rs_sched_result(p,&request,f->di);
            /* RS main requests machine info after its boot-init loop.
             * Use only the successful ordinary reply as readiness evidence. */
            if (p==rs && request.m_type==SYS_GETINFO &&
                request.m_lsys_krn_sys_getinfo.request==GET_MACHINE) {
                message reply;
                if (copy_msg_from_user((message *)f->di,&reply)==OK &&
                    reply.m_source==SYSTEM && reply.m_type==OK)
                    boot_vm_finish_supervisor(p);
            }
            if (p==rs && boot_rs_edit_active(p) &&
                request.m_type==SYS_PRIVCTL &&
                request.m_lsys_krn_sys_privctl.request==SYS_PRIV_UPDATE_SYS) {
                message reply;
                struct proc *target=boot_rs_target(p,
                    request.m_lsys_krn_sys_privctl.endpt);
                boot_rs_start.schedule_pending=0;
                if (target && target->p_endpoint==boot_rs_start.priv_target &&
                    boot_rs_update_consumed &&
                    copy_msg_from_user((message *)f->di,&reply)==OK &&
                    reply.m_source==SYSTEM && reply.m_type==OK &&
                    boot_rs_update_applied(target,&boot_rs_update_snapshot) &&
                    (priv(target)->s_flags&SYS_PROC))
                    boot_rs_start.schedule_pending=RS_SCHED_PROVED;
            }
            if (p==rs && boot_rs_edit_active(p) && request.m_type==SYS_GETINFO &&
                request.m_lsys_krn_sys_getinfo.request==GET_PRIV) {
                message reply;
                static struct priv observed;
                struct proc *target=boot_rs_target(p,request.m_lsys_krn_sys_getinfo.val_len2_e);
                boot_rs_start.priv_read=0;
                boot_rs_start.schedule_pending=0;
                if (target && priv(target) &&
                    copy_msg_from_user((message *)f->di,&reply)==OK &&
                    reply.m_source==SYSTEM && reply.m_type==OK &&
                    copy_vm(p,request.m_lsys_krn_sys_getinfo.val_ptr,
                        &observed,sizeof(observed),0)==OK &&
                    !memcmp(&observed,priv(target),sizeof(observed))) {
                    boot_rs_start.priv_target=target->p_endpoint;
                    boot_rs_start.priv_id=priv(target)->s_id;
                    boot_rs_start.priv_read=1;
                }
            }
            if ((run_slot>=NR_BOOT_MODULES && run_slot<NR_PROCS) ||
                (run_slot==INIT_PROC_NR && run_endpoint==INIT_PROC_NR &&
                 request.m_type==SYS_RUNCTL)) {
                message reply;
                if (copy_msg_from_user((message *)f->di,&reply)!=OK)
                    panic("native PM runctl result copy");
                if (reply.m_source==SYSTEM && reply.m_type==OK) {
                    struct amd64_pm_signal_stop *record=&boot_pm_signal_stop[run_slot];
                    if (request.m_type==SYS_CLEAR || request.RC_ACTION==RC_RESUME)
                        amd64_pm_signal_stop_clear(record,run_endpoint);
                    else if (request.RC_ACTION==RC_STOP && request.RC_FLAGS==RC_DELAY &&
                        run_target->p_endpoint==run_endpoint) {
                        amd64_pm_signal_stopped(record,run_endpoint,1,
                            RTS_ISSET(run_target,RTS_PROC_STOP));
                    }
                }
            }
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
            if (p==proc_addr(PM_PROC_NR) &&
                (request.m_type==SYS_STIME || request.m_type==SYS_SETTIME)) {
                message reply;
                if (copy_msg_from_user((message *)f->di,&reply)!=OK)
                    panic("native PM wall clock test result");
                if (reply.m_source==SYSTEM && reply.m_type==OK) {
                    int exact=0;
                    if (request.m_type==SYS_STIME)
                        exact=get_boottime()==request.m_lsys_krn_sys_stime.boot_time;
                    else if (request.m_lsys_krn_sys_settime.now && system_hz) {
                        const time_t sec=request.m_lsys_krn_sys_settime.sec;
                        const time_t boot=get_boottime();
                        const clock_t ticks=get_realtime();
                        exact=sec>=boot && (uint64_t)sec-(uint64_t)boot==ticks/system_hz &&
                            (uint64_t)request.m_lsys_krn_sys_settime.nsec*system_hz/1000000000U==ticks%system_hz;
                    }
                    if (exact) {
                        extern void amd64_test_real_wall_clock(void);
                        amd64_test_real_wall_clock();
                    }
                }
            }
            if (tty_ioctl_target) {
                message reply;
                if (copy_msg_from_user((message *)f->di,&reply)!=OK)
                    panic("TTY ioctl test result");
                if (reply.m_source==SYSTEM && reply.m_type==OK) {
                    extern void amd64_test_real_tty_ioctl(struct proc *);
                    amd64_test_real_tty_ioctl(tty_ioctl_target);
                }
            }
            if (pipe_stat_target) {
                message reply;
                if (copy_msg_from_user((message *)f->di,&reply)!=OK)
                    panic("pipe stat test result");
                if (reply.m_source==SYSTEM && reply.m_type==OK) {
                    extern void amd64_test_real_pipe_stat(struct proc *);
                    amd64_test_real_pipe_stat(pipe_stat_target);
                }
            }
#endif
            if (p==proc_addr(PM_PROC_NR) && request.m_type==SYS_EXEC) {
                message reply;
                if (copy_msg_from_user((message *)f->di,&reply)!=OK)
                    panic("native exec PM result copy");
                if (reply.m_source==SYSTEM && reply.m_type==OK) {
                    amd64_boot_exec_finish(endpoint_lookup(request.m_lsys_krn_sys_exec.endpt));
                    if (request.m_lsys_krn_sys_exec.endpt==boot_exec.owner)
                        boot_exec_clear();
                }
            }
        } else {
#ifdef MINIX_AMD64_REAL_RS_ENTRY
            if (p==rs) {
                extern void amd64_test_real_rs_rejected(const message *, int);
                amd64_test_real_rs_rejected(&request,admission);
            }
#endif
            /* An unqualified request is not a successful kernel call. */
            message reply=request;
            reply.m_source=SYSTEM;
            reply.m_type=admission;
            if (copy_msg_to_user(&reply,(message *)f->di)!=OK)
                panic("boot rejected kernel reply");
        }
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
        if (p==proc_addr(PM_PROC_NR) && request.m_type==SYS_RUNCTL) {
            message reply;
            struct proc *target=endpoint_lookup(request.RC_ENDPT);
            unsigned state=0;
            if (target) {
                state=1u | (RTS_ISSET(target,RTS_RECEIVING)?2u:0u) |
                    (RTS_ISSET(target,RTS_SENDING)?4u:0u) |
                    (RTS_ISSET(target,RTS_PROC_STOP)?8u:0u) |
                    (target->p_getfrom_e==p->p_endpoint?16u:0u) |
                    (target->p_getfrom_e==proc_addr(VFS_PROC_NR)->p_endpoint?32u:0u);
            }
            if (copy_msg_from_user((message *)f->di,&reply)!=OK)
                panic("native PM runctl diagnostic result");
            extern void amd64_test_real_runctl(endpoint_t,int,int,unsigned,int);
            amd64_test_real_runctl(request.RC_ENDPT,request.RC_ACTION,request.RC_FLAGS,
                state,reply.m_source==SYSTEM?reply.m_type:admission);
        }
#endif
#ifdef MINIX_AMD64_REAL_INIT_CHECK
        message init_reply;
        extern void amd64_test_real_init_error(struct proc *,const char *,int,int);
        if (copy_msg_from_user((message *)f->di,&init_reply)!=OK)
            panic("native init reply copy");
        if (init_reply.m_source==SYSTEM)
            amd64_test_real_init_error(p,"KCALL",request.m_type,init_reply.m_type);
#ifdef MINIX_AMD64_REAL_MEMORY_RESET_CHECK
        if (p==proc_addr(MEM_PROC_NR) && request.m_type==SYS_STATECTL &&
            request.m_lsys_krn_sys_statectl.request==SYS_STATE_CLEAR_IPC_REFS &&
            init_reply.m_source==SYSTEM && init_reply.m_type==OK) {
            extern void amd64_test_memory_reset(void);
            amd64_test_memory_reset();
        }
#endif
#ifdef MINIX_AMD64_REAL_TTY_IRQ_CHECK
        if (request.m_type==SYS_STATECTL &&
            request.m_lsys_krn_sys_statectl.request==SYS_STATE_SET_STATE_TABLE &&
            !request.m_lsys_krn_sys_statectl.address &&
            !request.m_lsys_krn_sys_statectl.length &&
            init_reply.m_source==SYSTEM && init_reply.m_type==OK) {
            extern void amd64_test_empty_state_table(struct proc *);
            if (priv(p)->s_state_table || priv(p)->s_state_entries)
                panic("native empty state table");
            amd64_test_empty_state_table(p);
        }
        if (p==proc_addr(TTY_PROC_NR) && init_reply.m_source==SYSTEM &&
            init_reply.m_type==OK &&
            (request.m_type==SYS_DEVIO || request.m_type==SYS_IRQCTL)) {
            extern void amd64_test_real_tty_call(const message *, const message *);
            amd64_test_real_tty_call(&request,&init_reply);
        }
#endif
#endif
        reset_grant_scope();
        boot_rs_priv_input=0;
        boot_rs_update_pending=0;
        boot_diag_input=0;
        boot_diag_length=0;
        boot_cancel_destination=NULL;
        memset(boot_cancel,0,sizeof(boot_cancel));
        f->retreg=0;
#ifdef MINIX_AMD64_REAL_SEF_CHECK
        if (p==vm && request.m_type==SYS_SAFECOPYFROM &&
            request.m_lsys_kern_safecopy.from_to==rs->p_endpoint &&
            request.m_lsys_kern_safecopy.bytes==sizeof(struct rprocpub)*NR_SYS_PROCS) {
            message reply;
            if (copy_msg_from_user((message *)f->di,&reply)!=OK)
                panic("real VM safecopy reply");
            if (reply.m_source==SYSTEM && reply.m_type==OK) {
                extern void amd64_test_real_vm_sef_grant(void);
                amd64_test_real_vm_sef_grant();
            }
        }
#endif
#ifdef MINIX_AMD64_REAL_RS_ENTRY
        if (p==rs) {
            message reply;
            int data_verified=1;
            extern void amd64_test_real_rs_result(struct proc *, const message *,
                const message *, int);
            if (copy_msg_from_user((message *)f->di,&reply)!=OK)
                panic("real RS reply copy");
            if (request.m_type==SYS_PRIVCTL &&
                request.m_lsys_krn_sys_privctl.request==SYS_PRIV_UPDATE_SYS &&
                admission==OK && reply.m_type!=OK) {
                extern void amd64_test_rs_edit_stage(const char *);
                amd64_test_rs_edit_stage("common handler returned failure");
            }
            if (request.m_type==SYS_PRIVCTL &&
                request.m_lsys_krn_sys_privctl.request==SYS_PRIV_UPDATE_SYS &&
                reply.m_type==OK) {
                struct proc *target=boot_rs_target(p,request.m_lsys_krn_sys_privctl.endpt);
                data_verified=boot_rs_update_consumed &&
                    boot_rs_update_applied(target,&boot_rs_update_snapshot);
            }
            if (request.m_type==SYS_GETINFO && reply.m_type==OK) {
                switch (request.m_lsys_krn_sys_getinfo.request) {
                case GET_MACHINE: {
                    struct machine observed;
                    data_verified=copy_vm(p,request.m_lsys_krn_sys_getinfo.val_ptr,
                        &observed,sizeof(observed),0)==OK &&
                        !memcmp(&observed,&machine,sizeof(observed));
                    break;
                }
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
    return amd64_boot_resume();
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
    if (!vmcheck) {
        struct proc *vfs=proc_addr(VFS_PROC_NR);
        if (!caller && !grant_owner && src && dst && get_cpulocal_var(proc_ptr)==vfs) {
            int r=vfs_try_copy_allowed(vfs,src->proc_nr_e,src->offset,
                dst->proc_nr_e,dst->offset,n);
            if (r!=OK) return r;
            struct proc *from=endpoint_lookup(src->proc_nr_e);
            struct proc *to=endpoint_lookup(dst->proc_nr_e);
            r=copy_vm(from,src->offset,page,n,0);
            if (r!=OK) return r;
            r=copy_vm(to,dst->offset,page,n,1);
            if (r!=OK) return r;
            struct proc *user=from==vfs ? to : from;
            if (boot_user_io[user->p_nr].op==VFS_FCNTL) {
                if (from==vfs) /* one successful F_GETLK writeback */
                    memset(&boot_user_io[user->p_nr],0,sizeof(boot_user_io[0]));
                else boot_user_io[user->p_nr].flock_read=1;
            }
            return OK;
        }
        /* Only the ordinary CPF_TRY operation admitted above may use
         * the existing non-VM-check safecopy entry. */
        if (caller || !grant_io_target || !grant_io_try)
            return ENOTSUP;
        caller=get_cpulocal_var(proc_ptr);
    }
    if (!caller || caller!=get_cpulocal_var(proc_ptr) ||
        !amd64_boot_copy_ready(caller) || !src || !dst)
        return ENOTSUP;
    if (grant_owner) {
        struct proc *from=grant_access==CPF_READ ? grant_owner : caller;
        struct proc *to=grant_access==CPF_READ ? caller : grant_owner;
        if (grant_io_target) {
            /* The common verifier resolved the magic grant. Confirm
             * the exact peer, direction, mode and addresses again. */
            if (!amd64_boot_copy_ready(grant_io_target) ||
                (caller!=proc_addr(TTY_PROC_NR) && caller!=proc_addr(PFS_PROC_NR) &&
                (caller!=proc_addr(MFS_PROC_NR) ||
                 !boot_mfs_io.active || boot_mfs_io.awaiting_block ||
                 boot_mfs_io.cache_op || boot_mfs_io.id!=grant_io_id ||
                 grant_io_target->p_nr<0 || grant_io_target->p_nr>=NR_PROCS ||
                 !boot_mfs_grant_direction(boot_mfs_io.op,
                    boot_user_io[grant_io_target->p_nr].op,
                    grant_access==CPF_READ,
                    !!(priv(grant_io_target)->s_flags&SYS_PROC)))) ||
                !!vmcheck==grant_io_try || src->offset!=grant_io_source ||
                dst->offset!=grant_io_destination ||
                !RTS_ISSET(grant_io_target,RTS_RECEIVING) ||
                grant_io_target->p_getfrom_e!=grant_owner->p_endpoint)
                return EPERM;
            if (grant_access==CPF_READ) from=grant_io_target;
            else to=grant_io_target;
        }
        if (src->proc_nr_e!=from->p_endpoint || dst->proc_nr_e!=to->p_endpoint ||
            n!=grant_bytes) return EPERM;
        if (!n) return OK;
        /* All pages must be mapped before the first write. The
         * ordinary soft-fault contract is preserved on a missing page. */
        if (check_range(from,src->offset,n,0)!=OK) {
            if (grant_io_try) {
                grant_io_fault=1;
                return EFAULT_SRC;
            }
            return EFAULT;
        }
        if (check_range(to,dst->offset,n,1)!=OK) {
            if (grant_io_try) {
                grant_io_fault=1;
                return EFAULT_DST;
            }
            return EFAULT;
        }
        for (size_t off=0;off<n;) {
            size_t chunk=n-off<sizeof(page) ? n-off : sizeof(page);
            int r=copy_vm(from,src->offset+off,page,chunk,0);
            if (r!=OK) return r;
            r=copy_vm(to,dst->offset+off,page,chunk,1);
            if (r!=OK) return r;
            off+=chunk;
        }
        /* The whitelisted TTY ioctl uses one fixed-size transfer.
         * Do not retain its extra admission after successful delivery. */
        if (grant_io_target && caller==proc_addr(TTY_PROC_NR) &&
            grant_io_target->p_nr>=0 && grant_io_target->p_nr<NR_PROCS &&
            boot_user_io[grant_io_target->p_nr].tty_op==CDEV_IOCTL &&
            boot_user_io[grant_io_target->p_nr].tty_grant==grant_io_id)
            boot_user_io[grant_io_target->p_nr].tty_op=0;
        return OK;
    }
    if (caller==proc_addr(RS_PROC_NR)) {
        int r=boot_rs_copy_allowed(caller,src->proc_nr_e,src->offset,
            dst->proc_nr_e,dst->offset,n);
        if (r!=OK) return r;
        r=copy_vm(endpoint_lookup(src->proc_nr_e),src->offset,page,n,0);
        if (r!=OK) return r;
        r=copy_vm(caller,dst->offset,page,n,1);
        if (r==OK && !boot_rs_start.captured) {
            memcpy(&boot_rs_start.start,page,sizeof(boot_rs_start.start));
            boot_rs_start.captured=1;
        }
        return r;
    }
    if ((caller==proc_addr(PM_PROC_NR) || caller==proc_addr(VFS_PROC_NR) || caller==proc_addr(VM_PROC_NR)) &&
        dst->proc_nr_e==proc_addr(MIB_PROC_NR)->p_endpoint) {
        int r=boot_table_allowed(caller,src->proc_nr_e,src->offset,
            dst->proc_nr_e,dst->offset,n);
        if (r!=OK) return r;
        boot_init_mib.table=0;
        for (size_t off=0;off<n;) {
            size_t chunk=n-off<sizeof(page) ? n-off : sizeof(page);
            r=copy_vm(caller,src->offset+off,page,chunk,0);
            if (r!=OK) return r;
            r=copy_vm(proc_addr(MIB_PROC_NR),dst->offset+off,page,chunk,1);
            if (r!=OK) return r;
            off+=chunk;
        }
        return OK;
    }
    if (caller==proc_addr(VM_PROC_NR) && boot_vm_fork_parent!=NONE &&
        src->proc_nr_e==boot_vm_fork_parent) {
        int r=boot_vm_fork_copy_allowed(caller,src->proc_nr_e,src->offset,
            dst->proc_nr_e,dst->offset,n);
        if (r!=OK) return r;
        struct proc *parent=endpoint_lookup(boot_vm_fork_parent);
        r=copy_vm(parent,src->offset,page,n,0);
        if (r!=OK) return r;
        r=copy_vm(caller,dst->offset,page,n,1);
        if (r!=OK) return r;
        return amd64_boot_fork_record(parent,src->offset,
            caller,dst->offset);
    }
    if (caller==proc_addr(MIB_PROC_NR) &&
        (src->proc_nr_e==boot_init_mib.owner ||
         dst->proc_nr_e==boot_init_mib.owner)) {
        int r=boot_mib_copy_allowed(caller,src->proc_nr_e,src->offset,
            dst->proc_nr_e,dst->offset,n);
        if (r!=OK) return r;
        struct proc *init=endpoint_lookup(boot_init_mib.owner);
        int input=src->proc_nr_e==init->p_endpoint;
        r=copy_vm(input ? init : caller,src->offset,page,n,0);
        if (r!=OK) return r;
        r=copy_vm(input ? caller : init,dst->offset,page,n,1);
        if (r==OK && input && src->offset==boot_init_mib.input &&
            n==sizeof(struct sysctlnode)) {
            struct sysctlnode node;
            memcpy(&node,page,sizeof(node));
            boot_init_mib.input=0;
            boot_init_mib.input_len=0;
            /* The second INIT node supplies a bounded initial string.
             * Follow only this designated object in the same requestor. */
            if (boot_init_mib.create_root && SYSCTL_VERS(node.sysctl_flags)==SYSCTL_VERSION &&
                SYSCTL_TYPE(node.sysctl_flags)==CTLTYPE_STRING &&
                (node.sysctl_flags&CTLFLAG_OWNDATA) &&
                !memcmp(node.sysctl_name,"root",sizeof("root")) &&
                node.sysctl_data && node.sysctl_size && node.sysctl_size<=256) {
                boot_init_mib.aux=(vir_bytes)node.sysctl_data;
                boot_init_mib.aux_len=node.sysctl_size;
            }
        }
        return r;
    }
    if (caller==proc_addr(PM_PROC_NR) && src->proc_nr_e==VFS_PROC_NR) {
        int r=boot_exec_pm_args_allowed(caller,src->proc_nr_e,src->offset,
            dst->proc_nr_e,dst->offset,n);
        if (r!=OK) return r;
        r=copy_vm(proc_addr(VFS_PROC_NR),src->offset,page,n,0);
        if (r!=OK) return r;
        r=copy_vm(caller,dst->offset,page,n,1);
        if (r==OK) boot_exec.pm_args=0;
        return r;
    }
    if (caller==proc_addr(VFS_PROC_NR) && src->proc_nr_e==boot_exec.owner) {
        int r=boot_exec_input_allowed(caller,src->proc_nr_e,src->offset,
            dst->proc_nr_e,dst->offset,n);
        if (r!=OK) return r;
        struct proc *from=endpoint_lookup(boot_exec.owner);
        for (size_t off=0;off<n;) {
            size_t chunk=n-off<sizeof(page) ? n-off : sizeof(page);
            r=copy_vm(from,src->offset+off,page,chunk,0);
            if (r!=OK) return r;
            r=copy_vm(caller,dst->offset+off,page,chunk,1);
            if (r!=OK) return r;
            off+=chunk;
        }
        return OK;
    }
    if (caller==proc_addr(PM_PROC_NR) && boot_pm_param.phase!=AMD64_PARAM_IDLE &&
        (src->proc_nr_e==boot_pm_param.owner || dst->proc_nr_e==boot_pm_param.owner)) {
        int r=boot_pm_param_copy_allowed(caller,src->proc_nr_e,src->offset,
            dst->proc_nr_e,dst->offset,n);
        if (r!=OK) return r;
        if (n>sizeof(page)) return E2BIG;
        struct proc *user=endpoint_lookup(boot_pm_param.owner);
        int input=src->proc_nr_e==boot_pm_param.owner;
        enum amd64_param_phase phase=boot_pm_param.phase;
        r=copy_vm(input ? user : caller,src->offset,page,n,0);
        if (r!=OK) return r;
        r=copy_vm(input ? caller : user,dst->offset,page,n,1);
        if (r!=OK) return r;
        if (phase==AMD64_PARAM_DESCRIPTOR) {
            struct sysgetenv desc;
            memcpy(&desc,page,sizeof(desc));
            amd64_param_descriptor_done(&boot_pm_param,(vir_bytes)desc.key,
                desc.keylen,(vir_bytes)desc.val,desc.vallen,PMGETPARAM_KEY_MAX,
                MINIX_BOOT_PARAM_BUF_SIZE);
        } else if (phase==AMD64_PARAM_KEY) {
            amd64_param_key_done(&boot_pm_param);
        } else {
            amd64_param_clear(&boot_pm_param);
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
            extern void amd64_test_real_boot_param(struct proc *);
            amd64_test_real_boot_param(user);
#endif
        }
        return OK;
    }
    if (caller==proc_addr(PM_PROC_NR) && boot_pm_sigaction_owner!=NONE &&
        (src->proc_nr_e==boot_pm_sigaction_owner ||
         dst->proc_nr_e==boot_pm_sigaction_owner)) {
        int r=boot_pm_sigaction_copy_allowed(caller,src->proc_nr_e,src->offset,
            dst->proc_nr_e,dst->offset,n);
        if (r!=OK) return r;
        struct sigaction action;
        struct proc *user=endpoint_lookup(boot_pm_sigaction_owner);
        int output=boot_pm_sigaction_output!=0;
        r=copy_vm(output ? caller : user,src->offset,&action,sizeof(action),0);
        if (r!=OK) return r;
        r=copy_vm(output ? user : caller,dst->offset,&action,sizeof(action),1);
        if (r==OK) {
            if (output) boot_pm_sigaction_output=0;
            else boot_pm_sigaction_input=0;
            if (!boot_pm_sigaction_input) boot_pm_sigaction_owner=NONE;
        }
        return r;
    }
    if (src->proc_nr_e==caller->p_endpoint && dst->proc_nr_e==caller->p_endpoint) {
        if (n>BOOT_COPY_MAX) return E2BIG;
        if (!n) return OK;
        if (check_range(caller,src->offset,n,0)!=OK ||
            check_range(caller,dst->offset,n,1)!=OK) return EFAULT;
        uint64_t cr4;
        __asm__ volatile("mov %%cr4,%0":"=r"(cr4));
        if (cr4&(UINT64_C(1)<<21)) return ENOTSUP;
        if (amd64_boot_switch_copy(caller,1)!=OK) return EFAULT;
        memmove((void *)dst->offset,(void *)src->offset,n);
        if (amd64_boot_switch_copy(caller,0)!=OK) panic("local copy root restore");
        return OK;
    }
    if (caller!=proc_addr(VM_PROC_NR) || src->proc_nr_e!=NONE ||
        dst->proc_nr_e!=caller->p_endpoint || n>sizeof(page))
        return ENOTSUP;
    int r=amd64_boot_read_service(src->offset,page,n);
    if (r!=OK) return r;
    return copy_vm(caller,dst->offset,page,n,1);
}
