#include <minix/ipcconst.h>
/* QEMU-only platform and terminal checkpoint for the native kmain path. */
#include "kernel/kernel.h"
#include "kernel/clock.h"
#include "native_boot_vm.h"
#include "native_user_return.h"
#include "bootstrap_paging.h"
extern struct proc *amd64_boot_pick(void);
#include "direct_utils.h"
#include <string.h>

static uint64_t original;
static int vm_self_flush_verified;
void amd64_test_vm_self_flush(void)
{
    if (!amd64_boot_kernel_active())
        panic("VM TLB test did not restore root");
    vm_self_flush_verified=1;
    direct_print("NATIVE: VM SELF TLB ROUNDTRIP VERIFIED\n");
}
#ifdef MINIX_AMD64_REAL_TTY_ENTRY
void amd64_test_real_memory_ipc_blocked(unsigned reason, int nr)
{
    if (reason==1)
        direct_print("NATIVE: MEMORY IPC RESET BLOCKED BY PENDING ASYNC\n");
    else if (reason==2) {
        direct_print("NATIVE: MEMORY IPC RESET BLOCKED BY LIVE SLOT 0x");
        unsigned slot=(unsigned)nr;
        for (int i=28;i>=0;i-=4) direct_print_char("0123456789abcdef"[(slot>>i)&15]);
        direct_print("\n");
    }
}
void amd64_test_real_memory_ipc_reset(const message *reply)
{
    if (reply->m_source==SYSTEM && reply->m_type==OK)
        direct_print("NATIVE: REAL MEMORY IPC REFERENCES CLEARED\n");
    /* An explicit refusal remains visible to the real driver. */
}
#endif
#ifdef MINIX_AMD64_REAL_VM_ENTRY
#define TEST_VM_ENTRY MINIX_AMD64_REAL_VM_ENTRY
#else
#define TEST_VM_ENTRY UINT64_C(0x20000000)
#endif


static __dead void stop(const char *msg)
{
    direct_print(msg);
    direct_print("\n");
    for (;;) __asm__ volatile("cli; hlt");
}

void panic(const char *msg, ...)
{
#ifdef MINIX_AMD64_REAL_PM_SYNC_CHECK
    if (strlen(msg)==sizeof("CPU exception")-1 &&
        !memcmp(msg,"CPU exception",sizeof("CPU exception")-1)) {
        /* Only the known boot slot number, not arbitrary pointers or
         * process memory. The QEMU exception trace supplies the vector. */
        const struct proc *current=get_cpulocal_var(proc_ptr);
        for (unsigned i=0;i<NR_BOOT_MODULES;++i) {
            if (current==proc_addr(i)) {
                direct_print("\nNATIVE: FAULT BOOT SLOT 0x");
                direct_print_char("0123456789abcdef"[(i>>4)&15]);
                direct_print_char("0123456789abcdef"[i&15]);
                direct_print("\n");
                break;
            }
        }
    }
#endif
    direct_print("\nNATIVE: PANIC ");
    stop(msg);
}

void __assert13(const char *file, int line, const char *func, const char *expr)
{
    direct_print(file);
    direct_print("\nNATIVE: PANIC assertion ");
    stop(expr);
}

void kputc(int c)
{
    static int line_start=1;
    /* Capture actual diagnostic text in the firmware-test terminal. */
    if (c==END_OF_KMESS) {
        if (!line_start) direct_print("\n");
        line_start=1;
        return;
    }
    if (line_start) {
        direct_print("NATIVE: RS DIAGNOSTIC ");
        line_start=0;
    }
    if (c=='\n') line_start=1;
    direct_print_char((c=='\n' || (c>=32 && c<127)) ? (char)c : '.');
}

int printf(const char *fmt, ...)
{
    direct_print(fmt);
    return (int)strlen(fmt);
}

static uint64_t root(void)
{
    uint64_t v;
    __asm__ volatile("mov %%cr3,%0":"=r"(v)::"memory");
    return v;
}

void amd64_test_tables(uint64_t initial)
{
    original=initial;
    direct_print("\nNATIVE: HIGH HALF ENTRY\n");
    direct_print("NATIVE: CPU TABLES OK\n");
}

static vir_bytes vm_initial_sp;

/* Inspect every admitted root, including the guard page and the public
 * page's effective protections. Do not equate root admission with boot. */
static void
check_public_root(struct proc *p)
{
    phys_bytes actual, reference;
    uint64_t leaf;
    vir_bytes va=kinfo.user_end+AMD64_BOOTSTRAP_PAGE_SIZE;
    if (minix_kerninfo_user<va ||
        minix_kerninfo_user-va>=AMD64_BOOTSTRAP_PAGE_SIZE ||
        vm_lookup(proc_addr(VM_PROC_NR),va,&reference,NULL)!=OK ||
        vm_lookup(p,va,&actual,&leaf)!=OK || actual!=reference ||
        (leaf&AMD64_BOOTSTRAP_PTE_WRITE) || !(leaf&AMD64_BOOTSTRAP_PTE_NX) ||
        vm_lookup(p,kinfo.user_end,&actual,NULL)==OK ||
        vm_lookup(p,va+AMD64_BOOTSTRAP_PAGE_SIZE,&actual,NULL)==OK)
        panic("public kernel page or guard mapping");
}

void test_trap(uint64_t cookie, const uint64_t *frame)
{
    struct proc *p=proc_addr(VM_PROC_NR);
    struct proc *rs=proc_addr(RS_PROC_NR);
    if (get_cpulocal_var(proc_ptr)==rs) {
        if (cookie!=0x5253 || frame[1]!=AMD64_NATIVE_UCODE ||
            frame[4]!=AMD64_NATIVE_UDATA || frame[3]!=rs->p_reg.sp ||
            frame[0]<=0x20000000 || frame[0]>=0x20001000 ||
            root()!=rs->p_seg.p_cr3 || amd64_boot_switch_service(rs,0)!=OK ||
            root()!=original) panic("RS trap or return");
        stop("NATIVE: RS FIXTURE CPL3 AND KERNEL RETURN OK");
    }
    if (cookie!=0x564d) {
        direct_print("NATIVE: VM CHECK FAILED 0x");
        for (int i=28;i>=0;i-=4) direct_print_char("0123456789abcdef"[(cookie>>i)&15]);
        panic("VM qualification");
    }
    if (frame[1]!=AMD64_NATIVE_UCODE ||
        frame[4]!=AMD64_NATIVE_UDATA || frame[3]!=vm_initial_sp ||
        frame[0]<=0x20000000 || frame[0]>=0x20001000 ||
        root()!=p->p_seg.p_cr3 || amd64_kernel_boot_switch_vm(0)!=OK ||
        root()!=original || amd64_kernel_boot_switch_vm(0)==OK)
        panic("VM trap or return");
    if (get_monotonic()<2 || p->p_user_time<2) panic("IRQ0 accounting");
    if (!vm_self_flush_verified) panic("VM TLB roundtrip missing");
    direct_print("NATIVE: PIT IRQ0 AND SYS_TIMES OK\n");
    direct_print("NATIVE: VM GETINFO ALLOCATOR VMCTL PT INIT SELF MAP IPC PRIVATE ROOT SERVICE ELF OK\n");
    direct_print("NATIVE: VM FIXTURE CPL3 AND KERNEL RETURN OK\n");
    for (int i=0;i<NR_BOOT_MODULES;i++) {
        struct proc *q=proc_addr(i);
        if (!q->p_seg.p_cr3 || q->p_seg.p_cr3==original ||
            (q->p_rts_flags&(RTS_VMINHIBIT|RTS_BOOTINHIBIT)) ||
            (q!=p && q!=rs && !RTS_ISSET(q,RTS_NO_PRIV|RTS_NO_QUANTUM)))
            panic("boot service state");
        check_public_root(q);
        for (int j=0;j<i;j++)
            if (proc_addr(j)->p_seg.p_cr3==q->p_seg.p_cr3)
                panic("shared boot root");
    }
    phys_bytes large;
    if (vm_lookup(proc_addr(INIT_PROC_NR),0x20111000,&large,NULL)!=OK ||
        vm_lookup(rs,0x20111000,&large,NULL)==OK)
        panic("large BSS mapping");
    direct_print("NATIVE: ALL BOOT SLOT ROOTS DISTINCT AND PRIVILEGES OK\n");
    RTS_SET(p,RTS_PROC_STOP);
    if (!proc_is_runnable(rs) || amd64_boot_pick()!=rs || rs->p_nextready ||
        !priv(rs) || strncmp(rs->p_name,"rs",3) ||
        !(rs->p_misc_flags&MF_DELIVERMSG) || rs->p_delivermsg.m_source!=VM_PROC_NR)
        panic("RS reply selection");
    direct_print("NATIVE: VM RECEIVE AND RS SENDREC RESUME OK\n");
    amd64_boot_enter();
}

#ifdef MINIX_AMD64_REAL_VM_ENTRY
#ifdef MINIX_AMD64_REAL_RS_ENTRY
static unsigned rs_boot_progress;
static void rs_hex32(uint32_t value)
{
    for (int i=28;i>=0;i-=4) direct_print_char("0123456789abcdef"[(value>>i)&15]);
}
/* QEMU diagnostic: operation numbers and status only; no addresses or
 * privilege contents. The normal kernel authorization is unchanged. */
void
amd64_test_real_rs_rejected(const message *request, int admission)
{
    direct_print("NATIVE: RS REJECTED type=0x");
    rs_hex32((uint32_t)request->m_type);
    direct_print(" status=0x");
    rs_hex32((uint32_t)admission);
    if (request->m_type==SYS_GETINFO) {
        direct_print(" getinfo=0x");
        rs_hex32((uint32_t)request->m_lsys_krn_sys_getinfo.request);
        if (request->m_lsys_krn_sys_getinfo.request==GET_PRIV) {
            direct_print(" endpoint=0x");
            rs_hex32((uint32_t)request->m_lsys_krn_sys_getinfo.val_len2_e);
        }
    } else if (request->m_type==SYS_PRIVCTL) {
        direct_print(" privctl=0x");
        rs_hex32((uint32_t)request->m_lsys_krn_sys_privctl.request);
        direct_print(" endpoint=0x");
        rs_hex32((uint32_t)request->m_lsys_krn_sys_privctl.endpt);
    }
    direct_print("\n");
}
static uint64_t rs_priv_set, rs_priv_read;
#ifdef MINIX_AMD64_REAL_SEF_CHECK
static int vm_sef_grant, vm_sef_async, pm_scheduled, pm_released;
#ifdef MINIX_AMD64_REAL_PM_CHECK
static int pm_identified, sef_reported;
#ifdef MINIX_AMD64_REAL_PM_SYNC_CHECK
static int pm_image_verified, pm_sync_end, pm_sync_reply, pm_identity_reported;
static uint64_t vfs_slots;

void
amd64_test_real_pm_image(const message *reply, int data_verified)
{
    if (!pm_identified || reply->m_source!=SYSTEM || reply->m_type!=OK ||
        !data_verified)
        panic("real PM image reply");
    pm_image_verified=1;
    direct_print("NATIVE: REAL PM BOOT IMAGE VERIFIED\n");
}

/* Observe actual messages only after the normal copy to the receiving
 * service has succeeded. No test-generated IPC or authorization changes. */
void
amd64_test_real_pm_vfs_delivery(struct proc *p, const message *m)
{
    if (p==proc_addr(VFS_PROC_NR) && m->m_source==PM_PROC_NR &&
        m->m_type==VFS_PM_INIT) {
        if (!pm_image_verified || pm_sync_end)
            panic("unexpected PM VFS initialization order");
        if (m->VFS_PM_ENDPT==NONE) {
            if (vfs_slots!=((UINT64_C(1)<<NR_BOOT_MODULES)-1))
                panic("PM VFS initialization slots incomplete");
            pm_sync_end=1;
            direct_print("NATIVE: REAL VFS ALL PM BOOT SLOTS RECEIVED\n");
        } else {
            int nr=m->VFS_PM_SLOT;
            if (nr<0 || nr>=NR_BOOT_MODULES ||
                m->VFS_PM_ENDPT!=proc_addr(nr)->p_endpoint ||
                m->VFS_PM_PID<=0 || (vfs_slots&(UINT64_C(1)<<nr)))
                panic("invalid PM VFS boot slot");
            vfs_slots|=UINT64_C(1)<<nr;
        }
    }
    if (p==proc_addr(PM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        pm_sync_end && !pm_sync_reply) {
        if (m->m_type!=OK) panic("real VFS synchronization reply");
        pm_sync_reply=1;
        direct_print("NATIVE: REAL PM VFS SYNCHRONIZATION REPLY DELIVERED\n");
    }
}
#endif

void
amd64_test_real_pm_identity(struct proc *p, const message *reply)
{
    if (p!=proc_addr(PM_PROC_NR) || !pm_scheduled || !pm_released ||
        reply->m_source!=SYSTEM || reply->m_type!=OK ||
        reply->m_krn_lsys_sys_getwhoami.endpt!=p->p_endpoint ||
        strncmp(reply->m_krn_lsys_sys_getwhoami.name,p->p_name,3) ||
        reply->m_krn_lsys_sys_getwhoami.privflags!=priv(p)->s_flags ||
        !(priv(p)->s_flags&SYS_PROC) ||
        (priv(p)->s_flags&ROOT_SYS_PROC) ||
        reply->m_krn_lsys_sys_getwhoami.initflags!=priv(p)->s_init_flags)
        panic("real PM identity reply");
    pm_identified=1;
    direct_print("NATIVE: REAL PM WHOAMI REPLY VERIFIED\n");
}
#endif
void amd64_test_real_vm_sef_grant(void)
{
    vm_sef_grant=1;
    direct_print("NATIVE: REAL VM RS GRANT COPIED\n");
}
void amd64_test_real_vm_sef_async(void)
{
    if (!vm_sef_grant) panic("VM SEF response before direct grant");
    vm_sef_async=1;
    direct_print("NATIVE: REAL VM SEF INIT ASYNC ACCEPTED\n");
}
#endif
#define RS_PRIV_TARGETS (((UINT64_C(1)<<NR_BOOT_MODULES)-1) & ~((UINT64_C(1)<<VM_PROC_NR)|(UINT64_C(1)<<RS_PROC_NR)))
#define RS_IDENTIFIED 1U
#define RS_FILTER_RESET 2U
#define RS_GRANT_READY 4U
#define RS_CLOCK_READY 8U
#define RS_IMAGE_READY 16U
#define RS_METADATA_READY 31U
void
amd64_test_real_rs_result(struct proc *p, const message *request,
    const message *reply, int data_verified)
{
    if (p!=proc_addr(RS_PROC_NR) || reply->m_source!=SYSTEM ||
        reply->m_type!=OK || !data_verified)
        panic("real RS bootstrap reply");
    switch (request->m_type) {
    case SYS_GETINFO:
        switch (request->m_lsys_krn_sys_getinfo.request) {
        case GET_WHOAMI:
            if (reply->m_krn_lsys_sys_getwhoami.endpt!=p->p_endpoint ||
                strncmp(reply->m_krn_lsys_sys_getwhoami.name,p->p_name,3) ||
                reply->m_krn_lsys_sys_getwhoami.privflags!=priv(p)->s_flags ||
                !(priv(p)->s_flags&ROOT_SYS_PROC) ||
                reply->m_krn_lsys_sys_getwhoami.initflags!=priv(p)->s_init_flags)
                panic("real RS identity reply");
            rs_boot_progress|=RS_IDENTIFIED;
            direct_print("NATIVE: REAL RS WHOAMI REPLY VERIFIED\n");
            break;
        case GET_PRIV: {
            int nr;
            endpoint_t target=request->m_lsys_krn_sys_getinfo.val_len2_e;
            if (target==SELF) target=p->p_endpoint;
            if (!isokendpt(target,&nr) || nr<0 || nr>=NR_BOOT_MODULES)
                panic("real RS privilege read endpoint");
            if (rs_priv_set&(UINT64_C(1)<<nr))
                rs_priv_read|=UINT64_C(1)<<nr;
            break;
        }
        case GET_HZ: rs_boot_progress|=RS_CLOCK_READY;
            direct_print("NATIVE: REAL RS CLOCK HZ VERIFIED\n"); break;
        case GET_IMAGE: rs_boot_progress|=RS_IMAGE_READY;
            direct_print("NATIVE: REAL RS BOOT IMAGE VERIFIED\n"); break;
        default: break;
        }
        break;
    case SYS_TIMES:
        break;
    case SYS_DIAGCTL:
        if (request->m_lsys_krn_sys_diagctl.code!=DIAGCTL_CODE_DIAG)
            panic("unexpected RS diagnostic subtype");
        direct_print("\nNATIVE: REAL RS DIAGNOSTIC REPLY VERIFIED\n");
        break;
#ifdef MINIX_AMD64_REAL_SEF_CHECK
    case SYS_SCHEDCTL: {
        int nr;
        if (!isokendpt(request->m_lsys_krn_schedctl.endpoint,&nr) ||
            nr<0 || nr>=NR_BOOT_MODULES ||
            (proc_addr(nr)->p_rts_flags&RTS_NO_QUANTUM) ||
            !proc_addr(nr)->p_cpu_time_left)
            panic("RS scheduling did not set a quantum");
        if (nr==PM_PROC_NR) {
            pm_scheduled=1;
            direct_print("NATIVE: REAL RS PM QUANTUM VERIFIED\n");
        }
        break;
    }
    case SYS_SETALARM:
    case SYS_SAFECOPYFROM: case SYS_SAFECOPYTO:
        break;
#endif
    case SYS_PRIVCTL: {
        int nr;
#ifdef MINIX_AMD64_REAL_SEF_CHECK
        if (request->m_lsys_krn_sys_privctl.request==SYS_PRIV_ALLOW) {
            if (!isokendpt(request->m_lsys_krn_sys_privctl.endpt,&nr) ||
                nr<0 || nr>=NR_BOOT_MODULES ||
                RTS_ISSET(proc_addr(nr),RTS_NO_PRIV))
                panic("RS privilege release did not clear inhibit");
            if (nr==PM_PROC_NR) {
                if (!pm_scheduled) panic("PM released without scheduler");
                pm_released=1;
                direct_print("NATIVE: REAL RS PM PRIVILEGE RELEASE VERIFIED\n");
            }
            break;
        }
#endif
        if (request->m_lsys_krn_sys_privctl.request!=SYS_PRIV_SET_SYS ||
            !isokendpt(request->m_lsys_krn_sys_privctl.endpt,&nr) ||
            nr<0 || nr>=NR_BOOT_MODULES ||
            !(RS_PRIV_TARGETS&(UINT64_C(1)<<nr)))
            panic("real RS privilege target");
        struct proc *q=proc_addr(nr);
        if (!priv(q) || priv(q)->s_id!=static_priv_id(nr) ||
            priv(q)->s_proc_nr!=nr || (priv(q)->s_flags&ROOT_SYS_PROC) ||
            !RTS_ISSET(q,RTS_NO_PRIV) || !RTS_ISSET(q,RTS_NO_QUANTUM))
            panic("real RS assigned boot privileges");
        rs_priv_set|=UINT64_C(1)<<nr;
        break;
    }
    case SYS_STATECTL:
        if (priv(p)->s_ipcf!=NULL) panic("real RS IPC filter state");
        rs_boot_progress|=RS_FILTER_RESET;
        direct_print("NATIVE: REAL RS FILTER RESET VERIFIED\n");
        break;
    case SYS_SETGRANT:
        if (priv(p)->s_grant_table!=request->m_lsys_krn_sys_setgrant.addr ||
            priv(p)->s_grant_entries!=request->m_lsys_krn_sys_setgrant.size ||
            priv(p)->s_grant_endpoint!=p->p_endpoint)
            panic("real RS own grant table state");
        rs_boot_progress|=RS_GRANT_READY;
        direct_print("NATIVE: REAL RS GRANT TABLE VERIFIED\n");
        break;
    default: panic("unqualified RS bootstrap response");
    }
}
#endif
/* A real linked VM ran through the validated CPL3 gate. Only count
 * initial-service admission when the actual kernel roots and flags
 * establish completion; no fixture syscall or synthetic marker. */
void
amd64_test_real_vm_progress(struct proc *p, int completed)
{
    static int entered;
#ifdef MINIX_AMD64_REAL_RS_ENTRY
#ifdef MINIX_AMD64_REAL_SEF_CHECK
    if (completed && vm_sef_grant && vm_sef_async && pm_scheduled && pm_released) {
#ifdef MINIX_AMD64_REAL_PM_CHECK
        if (!sef_reported) {
            sef_reported=1;
            direct_print("NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK\n");
        }
        if (pm_identified) {
#ifdef MINIX_AMD64_REAL_PM_SYNC_CHECK
            if (!pm_identity_reported) {
                pm_identity_reported=1;
                direct_print("NATIVE: REAL PM SEF STARTUP IDENTITY OK\n");
            }
#else
            stop("NATIVE: REAL PM SEF STARTUP IDENTITY OK");
#endif
        }
#else
        stop("NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK");
#endif
    }
#endif
#ifdef MINIX_AMD64_REAL_PM_SYNC_CHECK
    if (p==proc_addr(PM_PROC_NR) && !completed && pm_sync_reply &&
        pm_identity_reported)
        stop("NATIVE: REAL PM VFS BOOT SYNCHRONIZATION OK");
#endif
    static int admitted, entered_rs, metadata_reported;
    if (p==proc_addr(RS_PROC_NR)) {
        if (!admitted) panic("real RS ran before admission");
        if (!entered_rs) {
            entered_rs=1;
            direct_print("NATIVE: REAL RS CPL3 KERNEL GATE\n");
        }
        if (!completed && rs_boot_progress==RS_METADATA_READY && !metadata_reported) {
            metadata_reported=1;
            direct_print("NATIVE: REAL RS BOOT METADATA RETURNED TO USER\n");
        }
        if (!completed && rs_priv_set==RS_PRIV_TARGETS && rs_priv_read==RS_PRIV_TARGETS) {
#ifdef MINIX_AMD64_REAL_SEF_CHECK
            static int reported;
            if (!reported) {
                reported=1;
                direct_print("NATIVE: REAL RS ALL BOOT PRIVILEGES RETURNED\n");
            }
#else
            stop("NATIVE: REAL RS ALL BOOT PRIVILEGES RETURNED");
#endif
        }
        return;
    }
#endif
    if (p!=proc_addr(VM_PROC_NR)) return;
    if (!entered) {
        entered=1;
        direct_print("NATIVE: REAL VM CPL3 KERNEL GATE\n");
    }
    if (!completed) return;
    for (int i=0;i<NR_BOOT_MODULES;++i) {
        struct proc *q=proc_addr(i);
        if (!q->p_seg.p_cr3 || q->p_seg.p_cr3==original ||
            (q->p_rts_flags&(RTS_VMINHIBIT|RTS_BOOTINHIBIT))) return;
        for (int j=0;j<i;++j)
            if (proc_addr(j)->p_seg.p_cr3==q->p_seg.p_cr3)
                panic("shared real VM boot root");
        check_public_root(q);
    }
#ifdef MINIX_AMD64_REAL_RS_ENTRY
    if (!admitted) {
        if (proc_addr(RS_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_RS_ENTRY)
            panic("real RS initial entry differs");
#ifdef MINIX_AMD64_REAL_PM_ENTRY
        if (proc_addr(PM_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_PM_ENTRY ||
            proc_addr(VFS_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_VFS_ENTRY)
            panic("real PM or VFS initial entry differs");
        direct_print("NATIVE: REAL VM RS PM VFS IMAGES ADMITTED\n");
#ifdef MINIX_AMD64_REAL_DS_ENTRY
        if (proc_addr(DS_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_DS_ENTRY ||
            proc_addr(SCHED_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_SCHED_ENTRY ||
            proc_addr(MIB_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_MIB_ENTRY)
            panic("real DS, SCHED or MIB initial entry differs");
        direct_print("NATIVE: SEVEN REAL SERVICE IMAGES ADMITTED\n");
#ifdef MINIX_AMD64_REAL_PFS_ENTRY
        if (proc_addr(PFS_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_PFS_ENTRY ||
            proc_addr(MFS_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_MFS_ENTRY)
            panic("real PFS or MFS initial entry differs");
        direct_print("NATIVE: NINE REAL SERVICE IMAGES ADMITTED\n");
#ifdef MINIX_AMD64_REAL_MEMORY_ENTRY
        if (proc_addr(MEM_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_MEMORY_ENTRY)
            panic("real MEMORY initial entry differs");
        direct_print("NATIVE: TEN REAL SERVICE IMAGES ADMITTED\n");
#ifdef MINIX_AMD64_REAL_TTY_ENTRY
        if (proc_addr(TTY_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_TTY_ENTRY)
            panic("real TTY initial entry differs");
        direct_print("NATIVE: ELEVEN REAL SERVICE IMAGES ADMITTED\n");
#endif
#endif
#endif
#endif
#endif
        admitted=1;
        direct_print("NATIVE: REAL VM AND RS IMAGES ADMITTED\n");
    }
#else
    stop("NATIVE: REAL VM INITIAL SERVICES ADMITTED");
#endif
}
#endif

void amd64_test_vm_ready(void)
{
    const char *console=env_get("console"), *serial=env_get("serial_only");
    if (!console || strlen(console)!=sizeof("tty00")-1 ||
        memcmp(console,"tty00",sizeof("tty00")-1) ||
        !serial || strlen(serial)!=1 || serial[0]!='1')
        panic("native EFI serial console parameters");
    direct_print("NATIVE: EFI SERIAL CONSOLE PARAMS VERIFIED\n");
    struct proc *p=proc_addr(VM_PROC_NR);
    for (int i=0;i<NR_BOOT_PROCS-NR_TASKS;++i)
        if (i!=VM_PROC_NR && !RTS_ISSET(proc_addr(i),RTS_BOOTINHIBIT|RTS_VMINHIBIT))
            panic("unexpected service release");
    phys_bytes pa;
    if (amd64_boot_pick()!=p || !proc_is_runnable(p) || p->p_nextready ||
        amd64_kernel_boot_prepare_vm(p)==OK ||
        minix_amd64_user_return_shape(p,&p->p_reg,p->p_endpoint)!=AMD64_USER_RETURN_OK ||
        !priv(p) || strncmp(p->p_name,"vm",3) || kinfo.vm_allocated_bytes<=0 ||
        p->p_reg.pc!=TEST_VM_ENTRY || p->p_reg.psw!=0x202 ||
        p->p_reg.cs!=AMD64_NATIVE_UCODE || p->p_reg.ss!=AMD64_NATIVE_UDATA ||
        !p->p_seg.p_cr3 || p->p_seg.p_cr3==original ||
        vm_lookup(p,p->p_reg.pc,&pa,NULL)!=OK ||
        vm_lookup(p,p->p_reg.sp,&pa,NULL)!=OK ||
        vm_lookup(p,p->p_reg.bx,&pa,NULL)!=OK ||
        vm_lookup(p,kinfo.user_sp,&pa,NULL)==OK)
        panic("VM process or mappings");
    check_public_root(p);
    direct_print("NATIVE: KMAIN VM READY\n");
    direct_print("NATIVE: FIRST RUNNABLE VM SELECTED\n");
    /* Arm IRQ0 before the first IRET enables interrupts. */
    vm_initial_sp=p->p_reg.sp;
    system_init();
    cpu_identify();
    machine.processors_count=1;
    machine.bsp_id=0;
    machine.apic_enabled=0;
    cycles_accounting_init();
    fpu_init();
    if (boot_cpu_init_timer(system_hz)) panic("PIT startup");
    get_cpulocal_var(proc_ptr)=p;
    if (amd64_kernel_boot_switch_vm(1)!=OK || root()!=p->p_seg.p_cr3 ||
        amd64_kernel_boot_switch_vm(1)==OK || amd64_kernel_boot_switch_vm(0)!=OK)
        panic("VM switch");
    amd64_boot_enter();
}

/* Minimal freestanding runtime for this test image. */
int strncmp(const char *a,const char *b,size_t n)
{
    for (size_t i=0;i<n;++i)
        if (!a[i] || a[i]!=b[i]) return (unsigned char)a[i]-(unsigned char)b[i];
    return 0;
}
size_t strlcpy(char *d,const char *s,size_t n)
{
    size_t len=strlen(s);
    if (n) {
        size_t used=len<n ? len : n-1;
        memcpy(d,s,used);
        d[used]=0;
    }
    return len;
}
char *strncpy(char *d,const char *s,size_t n)
{
    for (size_t i=0;i<n;++i) d[i]=*s ? *s++ : 0;
    return d;
}
int atoi(const char *s)
{
    unsigned v=0;
    while (*s>='0' && *s<='9') v=v*10+(*s++-'0');
    return (int)v;
}

/* Unavailable platform paths must not produce successful replies. */
int arch_phys_map(int i, phys_bytes *a, phys_bytes *n, int *flags)
{ return ENOTSUP; }
int arch_phys_map_reply(int i, vir_bytes a) { return ENOTSUP; }
void util_stacktrace(void) { panic("kernel stack trace"); }
void proc_stacktrace(struct proc *p) { panic("process stack trace"); }
