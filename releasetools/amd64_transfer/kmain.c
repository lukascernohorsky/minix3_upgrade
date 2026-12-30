#include <minix/ipcconst.h>
#include <minix/callnr.h>
#ifdef MINIX_AMD64_REAL_ROOTFS_CHECK
#include <minix/vfsif.h>
#include <minix/dmap.h>
#include <sys/stat.h>
#include <sys/mman.h>
#ifdef MINIX_AMD64_REAL_INIT_POSTROOT_CHECK
#include <sys/signal.h>
#ifdef MINIX_AMD64_REAL_INIT_FORK_CHECK
#include <sys/sysctl.h>
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
#include <sys/fcntl.h>
#endif
#endif
#endif
#endif
/* QEMU-only platform and terminal checkpoint for the native kmain path. */
#include "kernel/kernel.h"
#include "kernel/clock.h"
#include "native_boot_vm.h"
#include "native_user_return.h"
#include "bootstrap_paging.h"
extern struct proc *amd64_boot_pick(void);
#include "direct_utils.h"
#include <string.h>
#include "runcom_diag.h"

static uint64_t original;
static int vm_self_flush_verified;
void amd64_test_vm_self_flush(void)
{
    if (!amd64_boot_kernel_active())
        panic("VM TLB test did not restore root");
    vm_self_flush_verified=1;
    direct_print("NATIVE: VM SELF TLB ROUNDTRIP VERIFIED\n");
}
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
    amd64_native_save_context(p);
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
#ifdef MINIX_AMD64_REAL_INIT_CHECK
/* Observe only messages actually copied by the native kernel into the
 * receiving production service. An admitted ELF or a sent message alone
 * cannot satisfy the process table synchronization gate. */
static uint64_t pm_table;
static int pm_table_end, pm_table_ack;
#ifdef MINIX_AMD64_REAL_BOOT_HEAP_CHECK
static int mfs_brk_pending, mfs_brk_ok, mfs_init_ok, mfs_ack;
#ifdef MINIX_AMD64_REAL_MEMORY_RESET_CHECK
static int memory_reset_ok, memory_init_ok, memory_ack;
void amd64_test_memory_reset(void)
{
    memory_reset_ok=1;
    direct_print("NATIVE: REAL MEMORY OWN IPC RESET OK\n");
}
#ifdef MINIX_AMD64_REAL_TTY_IRQ_CHECK
static unsigned tty_policy, tty_irq, tty_notify, tty_handled, tty_in, tty_out;
static int tty_init_ok, tty_ack, memory_state_ok, tty_state_ok;
#ifdef MINIX_AMD64_REAL_INIT_ENTRY
static int init_entered, init_pending, init_uid_ok, init_pid_ok;
#ifdef MINIX_AMD64_REAL_ROOTFS_CHECK
static int root_super_pending=-1, root_super_ok, console_lookup_pending=-1;
static int console_lookup_ok, console_access_pending, console_access_ok;
#ifdef MINIX_AMD64_REAL_INIT_POSTROOT_CHECK
static int init_post_pm_op, init_post_sig, init_post_close_fd=-1;
static uint64_t init_post_signals;
static unsigned init_post_closed;
static int init_post_mask_ok;
#ifdef MINIX_AMD64_REAL_INIT_FORK_CHECK
static int init_fork_pending, init_fork_slot=-1, init_fork_pid;
static int init_mib_pending, init_mib_root_ok, init_mib_child_ok, init_mib_level_ok;
static endpoint_t init_fork_child=NONE;
static int init_fork_vfs_ok, init_fork_parent_ok, init_fork_child_ok, init_fork_child_running;
#ifdef MINIX_AMD64_REAL_INIT_EXEC_STAGE_CHECK
static int init_exec_requested, init_exec_forwarded, init_exec_vm_request;
static int init_exec_vm_refused, init_exec_vfs_refused, init_exec_done;
static phys_bytes init_exec_old_root;
#ifdef MINIX_AMD64_REAL_INIT_EXEC_COMMIT_CHECK
static int init_exec_vm_staged, init_exec_pm_new, init_exec_vm_commit, init_exec_vfs_ok;
static int init_exec_published;
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
#include "runcom_files.h"
static int runcom_open_pending, runcom_dup_pending, runcom_fd=-1, runcom_read_ok;
static int runcom_probe_ok, runcom_first_reply;
static size_t runcom_read_requested;
extern int amd64_test_runcom_prefix_matches(struct proc *,vir_bytes,size_t);
static vir_bytes runcom_read_buffer;
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
static int runcom_read_replied,runcom_dup_source=-1,runcom_close_pending,runcom_close_ok;
#endif
static int shell_vfs_op=-1;
static unsigned shell_vfs_reports;
static int shell_vm_op=-1,shell_pm_op=-1,shell_anon_ok;
static unsigned shell_vm_reports,shell_pm_reports;
static size_t shell_anon_pages;
void amd64_test_native_root_recycled(void)
{
    static int reported;
    if (!reported) {
        reported=1;
        direct_print("NATIVE: REAL DYNAMIC ROOT RESERVATION REUSED\n");
    }
}
#endif
#endif
#endif

#ifdef MINIX_AMD64_REAL_INIT_REGIONS_CHECK
static int init_fork_vm_refused, init_fork_parent_refused;
#endif
#endif
#define POST_SIGBIT(sig) (UINT64_C(1) << (sig))
static const uint64_t init_required_signals =
    POST_SIGBIT(SIGABRT)|POST_SIGBIT(SIGUSR1)|POST_SIGBIT(SIGFPE)|
    POST_SIGBIT(SIGILL)|POST_SIGBIT(SIGSEGV)|POST_SIGBIT(SIGBUS)|
    POST_SIGBIT(SIGHUP)|POST_SIGBIT(SIGTERM)|POST_SIGBIT(SIGTSTP)|
    POST_SIGBIT(SIGALRM)|POST_SIGBIT(SIGTTIN)|POST_SIGBIT(SIGTTOU);
#endif
static int vfs_vm_op, vfs_guard_pending, vfs_guard_reported;
static int vfs_active_map, vfs_active_guard, vfs_active_heap;
static int vfs_brk_ok;
static int mfs_active_map, ds_active_map, rs_active_map;
void amd64_test_boot_active_map(int slot, int heap, int remove)
{
    static int init_active_map;
    if (slot==INIT_PROC_NR && !heap && !remove && !init_active_map) {
        init_active_map=1;
        direct_print("NATIVE: REAL INIT ACTIVE ANON PAGE MAPPED\n");
    }
    if (slot==RS_PROC_NR && !heap && !remove && !rs_active_map) {
        rs_active_map=1;
        direct_print("NATIVE: REAL RS ACTIVE ANON PAGE MAPPED\n");
    }
    if (slot==MFS_PROC_NR && !heap && !remove && !mfs_active_map) {
        mfs_active_map=1;
        direct_print("NATIVE: REAL MFS ACTIVE ANON PAGE MAPPED\n");
    }
    if (slot==DS_PROC_NR && !heap && !remove && !ds_active_map) {
        ds_active_map=1;
        direct_print("NATIVE: REAL DS ACTIVE ANON PAGE MAPPED\n");
    }
    if (slot!=VFS_PROC_NR) return;
    if (heap && !remove && !vfs_active_heap) {
        vfs_active_heap=1;
        direct_print("NATIVE: REAL VFS ACTIVE HEAP PAGE MAPPED\n");
    }
    if (!heap && !remove && !vfs_active_map) {
        vfs_active_map=1;
        direct_print("NATIVE: REAL VFS ACTIVE ANON PAGE MAPPED\n");
    }
    if (!heap && remove && !vfs_active_guard) {
        vfs_active_guard=1;
        direct_print("NATIVE: REAL VFS ACTIVE ANON PAGE UNMAPPED\n");
    }
}
#endif
#endif
static unsigned root_read, root_write, root_denied, root_hole;
static void check_boot_heap_checkpoint(void);
void amd64_test_vm_root_check(struct proc *p, int write, int result)
{
    if (p->p_nr<0 || p->p_nr>=NR_BOOT_MODULES || p->p_nr==VM_PROC_NR)
        return;
    unsigned bit=1u<<p->p_nr;
    if (!write && result==OK) root_read|=bit;
    if (write && result==OK) root_write|=bit;
    if (write && result==EACCES) root_denied|=bit;
    if (!write && result==EFAULT) root_hole|=bit;
    static int reported;
    const unsigned all=((1u<<NR_BOOT_MODULES)-1)&~(1u<<VM_PROC_NR);
    if (!reported && (root_read&root_write&root_denied&root_hole)==all) {
        reported=1;
        direct_print("NATIVE: REAL VM ALL ACTIVE BOOT ROOT PERMISSIONS OK\n");
    }
}
void amd64_test_empty_state_table(struct proc *p)
{
    if (p==proc_addr(MEM_PROC_NR) && memory_ack && !memory_state_ok) {
        memory_state_ok=1;
        direct_print("NATIVE: REAL MEMORY EMPTY STATE TABLE OK\n");
    }
    if (p==proc_addr(TTY_PROC_NR) && tty_ack && !tty_state_ok) {
        tty_state_ok=1;
        direct_print("NATIVE: REAL TTY EMPTY STATE TABLE OK\n");
    }
    check_boot_heap_checkpoint();
}
void amd64_test_real_tty_irq(int irq)
{
    if (irq==3 || irq==4) tty_irq|=1u<<irq;
}
void amd64_test_real_tty_call(const message *request, const message *reply)
{
    if (request->m_type==SYS_IRQCTL &&
        request->m_lsys_krn_sys_irqctl.request==IRQ_SETPOLICY) {
        int irq=request->m_lsys_krn_sys_irqctl.vector;
        int hook=reply->m_krn_lsys_sys_irqctl.hook_id;
        if ((irq==3 || irq==4) && hook>0 && hook<=NR_IRQ_HOOKS &&
            irq_hooks[hook-1].proc_nr_e==TTY_PROC_NR &&
            irq_hooks[hook-1].irq==irq && irq_hooks[hook-1].notify_id==irq)
            tty_policy|=1u<<irq;
    }
    if (request->m_type==SYS_DEVIO) {
        int port=request->m_lsys_krn_sys_devio.port;
        int irq=port>=0x2f8 && port<=0x2ff ? 3 :
            port>=0x3e8 && port<=0x3ef ? 4 : -1;
        if (irq==3 || irq==4) {
            unsigned bit=1u<<irq;
            if (request->m_lsys_krn_sys_devio.request==DIO_OUTPUT_BYTE)
                tty_out|=bit;
            if (request->m_lsys_krn_sys_devio.request==DIO_INPUT_BYTE &&
                reply->m_krn_lsys_sys_devio.value!=0xff) {
                tty_in|=bit;
                /* The real driver reads IIR after a delivered IRQ. */
                if ((tty_notify&bit) &&
                    port==(irq==3 ? 0x2fa : 0x3ea) && !(tty_handled&bit)) {
                    tty_handled|=bit;
                    direct_print(irq==3 ? "NATIVE: REAL TTY UART IRQ3 HANDLED\n" :
                        "NATIVE: REAL TTY UART IRQ4 HANDLED\n");
                }
            }
        }
    }
    check_boot_heap_checkpoint();
}
#endif
#endif
static void check_boot_heap_checkpoint(void)
{
    if (pm_table_ack && mfs_brk_ok && mfs_init_ok && mfs_ack) {
#ifdef MINIX_AMD64_REAL_MEMORY_RESET_CHECK
        static int filesystem_reported;
        if (!filesystem_reported) {
            filesystem_reported=1;
            direct_print("NATIVE: REAL PM VFS AND MFS INIT OK\n");
        }
        if (memory_reset_ok && memory_init_ok && memory_ack) {
#ifdef MINIX_AMD64_REAL_TTY_IRQ_CHECK
            static int memory_reported;
            if (!memory_reported) {
                memory_reported=1;
                direct_print("NATIVE: REAL PM VFS MFS MEMORY INIT OK\n");
            }
            const unsigned both=(1u<<3)|(1u<<4);
            if (tty_init_ok && tty_ack && memory_state_ok && tty_state_ok &&
                (tty_policy&tty_irq&tty_notify&tty_handled&tty_in&tty_out&both)==both) {
#ifdef MINIX_AMD64_REAL_INIT_ENTRY
                static int tty_reported;
                if (!tty_reported) {
                    tty_reported=1;
                    direct_print("NATIVE: REAL TTY UART IRQ3 IRQ4 INIT OK\n");
                }
                if (init_entered && init_uid_ok && init_pid_ok) {
#ifdef MINIX_AMD64_REAL_ROOTFS_CHECK
                    static int init_reported;
                    if (!init_reported) {
                        init_reported=1;
                        direct_print("NATIVE: REAL INIT PID1 ROOT IDENTITY OK\n");
                    }
                    if (root_super_ok && console_lookup_ok && console_access_ok) {
#ifdef MINIX_AMD64_REAL_INIT_POSTROOT_CHECK
                        static int root_reported;
                        if (!root_reported) {
                            root_reported=1;
                            direct_print("NATIVE: REAL ROOT MFS AND INIT CONSOLE ACCESS OK\n");
                        }
                        if ((init_post_signals & init_required_signals)==init_required_signals &&
                            init_post_mask_ok && init_post_closed==7) {
#ifdef MINIX_AMD64_REAL_INIT_FORK_CHECK
                            static int postroot_reported;
                            if (!postroot_reported) {
                                postroot_reported=1;
                                direct_print("NATIVE: REAL INIT POSTROOT SIGNALS AND CLOSE OK\n");
                            }
#ifdef MINIX_AMD64_REAL_INIT_REGIONS_CHECK
                            if (init_mib_root_ok && init_mib_child_ok && init_mib_level_ok &&
                                init_fork_vm_refused && init_fork_parent_refused)
                                stop("NATIVE: REAL INIT REGIONS VERIFIED FORK STILL UNSUPPORTED");
#else
                            if (init_mib_root_ok && init_mib_child_ok && init_mib_level_ok &&
                                init_fork_vfs_ok && init_fork_parent_ok &&
                                init_fork_child_ok && init_fork_child_running) {
#ifdef MINIX_AMD64_REAL_INIT_EXEC_STAGE_CHECK
                                if (init_exec_done)
#ifdef MINIX_AMD64_REAL_INIT_EXEC_COMMIT_CHECK
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
                                    { if (shell_anon_ok && runcom_close_ok) stop("NATIVE: REAL SHELL RUNCOM DUP AND CLOSE OK"); }
#else
                                    {
                                        if (shell_anon_ok && runcom_read_ok && RUNCOM_COMPLETE && !scripts_failed) {
#ifdef MINIX_AMD64_REAL_GETTY_CHECK
                                            static int reported;
                                            if (!reported) {
                                                reported=1;
                                                direct_print("NATIVE: REAL SHELL RUNCOM FILES OK\n");
                                            }
#else
                                            stop("NATIVE: REAL SHELL RUNCOM FILES OK");
#endif
                                        }
                                    }
#endif
#else
                                    stop("NATIVE: REAL INIT CHILD SHELL STARTED");
#endif
#else
                                    stop("NATIVE: REAL INIT CHILD EXEC STAGED OLD ROOT RETAINED");
#endif
#else
                                stop("NATIVE: REAL INIT FORK CHILD RUNNING OK");
#endif
                            }
#endif
#else
                            stop("NATIVE: REAL INIT POSTROOT SIGNALS AND CLOSE OK");
#endif
                        }
#else
                        stop("NATIVE: REAL ROOT MFS AND INIT CONSOLE ACCESS OK");
#endif
                    }
#else
                    stop("NATIVE: REAL INIT PID1 ROOT IDENTITY OK");
#endif
                }
#else
                stop("NATIVE: REAL TTY UART IRQ3 IRQ4 INIT OK");
#endif
            }
#else
            stop("NATIVE: REAL PM VFS MFS MEMORY INIT OK");
#endif
        }
#else
        stop("NATIVE: REAL PM VFS AND MFS INIT OK");
#endif
    }
}
#endif

#ifdef MINIX_AMD64_REAL_INIT_FORK_CHECK
void
amd64_test_mib_scope(unsigned phase, unsigned a, unsigned b, unsigned c)
{
    direct_print("NATIVE: INIT MIB SCOPE phase=");
    rs_hex32(phase);
    direct_print(" a=");
    rs_hex32(a);
    direct_print(" b=");
    rs_hex32(b);
    direct_print(" c=");
    rs_hex32(c);
    direct_print("\n");
}
#endif

/* Only the qualification harness samples repeated diagnostic lines.
 * The existing success/failure observations and kernel behavior are
 * deliberately independent of this bounded log. */
static struct runcom_diag_state runcom_diagnostics;
static void
runcom_diag_report_state(struct runcom_diag_state *state, endpoint_t endpoint,
    const char *kind, int op, int status)
{
    struct runcom_diag_sample sample=runcom_diag_observe(state,
        kind,(int32_t)endpoint,(int32_t)op,(int32_t)status);
    if (!sample.emit) return;
    if (sample.overflow) {
        direct_print("NATIVE: INIT diagnostic signature capacity reached, count=0x");
        rs_hex32(sample.count);
        direct_print("\n");
        return;
    }
    direct_print("NATIVE: INIT ");
    direct_print(kind);
    direct_print(" endpoint=0x");
    rs_hex32((uint32_t)endpoint);
    direct_print(" op=0x");
    rs_hex32((uint32_t)op);
    direct_print(" result=0x");
    rs_hex32((uint32_t)status);
    direct_print(" count=0x");
    rs_hex32(sample.count);
    direct_print("\n");
}

static void
runcom_diag_report(endpoint_t endpoint, const char *kind, int op, int status)
{
    runcom_diag_report_state(&runcom_diagnostics,endpoint,kind,op,status);
}

void
amd64_test_real_init_error(struct proc *p, const char *kind, int op, int status)
{
    if (status!=OK) runcom_diag_report(p->p_endpoint,kind,op,status);
}

#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
/* Separate bounded sampling: repeated service/exec traffic must not
 * exhaust the filesystem diagnostics before the startup shell lists rc.d.
 * Log operation and return status only, not paths, buffers or addresses. */
static struct runcom_diag_state runcom_fs_diagnostics;
static struct runcom_diag_state runctl_diagnostics;
void
amd64_test_real_runctl(endpoint_t target,int action,int flags,unsigned state,int result)
{
    /* A bounded operation/status signature; no guest addresses or content. */
    unsigned op=((unsigned)action&255u)<<16 | ((unsigned)flags&255u)<<8 | state;
    runcom_diag_report_state(&runctl_diagnostics,target,"runcom PM runctl",op,result);
}

static struct runcom_fs_pending runcom_fs_calls[NR_PROCS];
static int runcom_getdents_ok;
static void
runcom_fs_observe(struct proc *p,const message *m)
{
    if (p==proc_addr(VFS_PROC_NR) && IS_VFS_CALL(m->m_type)) {
        const endpoint_t ep=m->m_source;
        const int slot=_ENDPOINT_P(ep);
        const int op=m->m_type;
        const int selected=op==VFS_STAT || op==VFS_FSTAT ||
            op==VFS_LSTAT || op==VFS_GETDENTS || op==VFS_OPEN;
        if (slot<NR_BOOT_MODULES || slot>=NR_PROCS) return;
        runcom_fs_requested(&runcom_fs_calls[slot],ep,op,selected);
        if (selected)
            runcom_diag_report_state(&runcom_fs_diagnostics,ep,
                "runcom ordinary VFS request",op,OK);
    } else if (m->m_source==VFS_PROC_NR &&
        p->p_nr>=NR_BOOT_MODULES && p->p_nr<NR_PROCS) {
        int32_t op;
        if (runcom_fs_replied(&runcom_fs_calls[p->p_nr],p->p_endpoint,&op)) {
            runcom_diag_report_state(&runcom_fs_diagnostics,p->p_endpoint,
                "runcom ordinary VFS reply",op,m->m_type);
            if (op==VFS_GETDENTS && m->m_type>0 && !runcom_getdents_ok) {
                runcom_getdents_ok=1;
                direct_print("NATIVE: REAL RUNCOM GETDENTS REPLY OK\n");
            }
        }
    }
}

void
amd64_test_real_pipe_stat(struct proc *p)
{
    static int reported;
    if (!reported && p->p_name[0]=='r' && p->p_name[1]=='c' &&
        p->p_name[2]=='o' && p->p_name[3]=='r' &&
        p->p_name[4]=='d' && p->p_name[5]=='e' &&
        p->p_name[6]=='r' && !p->p_name[7]) {
        reported=1;
        direct_print("NATIVE: REAL RUNCOM RCORDER PIPE STAT OK\n");
    }
}
void
amd64_test_real_tty_ioctl(struct proc *p)
{
    static int reported;
    if (!reported && p->p_name[0]=='s' && p->p_name[1]=='t' &&
        p->p_name[2]=='t' && p->p_name[3]=='y' && !p->p_name[4]) {
        reported=1;
        direct_print("NATIVE: REAL RUNCOM STTY TERMINAL IOCTL OK\n");
    }
}
void
amd64_test_real_wall_clock(void)
{
    static int reported;
    if (!reported) {
        reported=1;
        direct_print("NATIVE: REAL RUNCOM PM WALL CLOCK UPDATE OK\n");
    }
}
void
amd64_test_real_boot_param(struct proc *p)
{
    static int reported;
    if (!reported && p->p_name[0]=='s' && p->p_name[1]=='y' &&
        p->p_name[2]=='s' && p->p_name[3]=='e' &&
        p->p_name[4]=='n' && p->p_name[5]=='v' && !p->p_name[6]) {
        reported=1;
        direct_print("NATIVE: REAL RUNCOM SYSENV PARAMETER COPY OK\n");
    }
}
#ifdef MINIX_AMD64_REAL_GETTY_CHECK
/* Keep generation-matched getty observations separate from the runcom
 * signature pool. Never log names, tty bytes, paths, or user buffers.
 * These records are diagnostic only. */
static struct runcom_diag_state getty_exec_diagnostics;
static struct runcom_diag_state getty_stdio_diagnostics;
static struct runcom_fs_pending getty_stdio_calls[NR_PROCS];
static int
runcom_observed_getty(endpoint_t ep)
{
    int slot=_ENDPOINT_P(ep);
    return slot>=NR_BOOT_MODULES && slot<NR_PROCS &&
        runcom_getty_endpoint_match(runcom_execs[slot].getty_entered,
            runcom_execs[slot].endpoint,ep);
}
static void
runcom_getty_stdio_observe(struct proc *p,const message *m)
{
    if (p==proc_addr(VFS_PROC_NR) && IS_VFS_CALL(m->m_type) &&
        runcom_observed_getty(m->m_source)) {
        int op=m->m_type;
        int slot=_ENDPOINT_P(m->m_source);
        int selected=op==VFS_IOCTL || op==VFS_READ;
        runcom_fs_requested(&getty_stdio_calls[slot],m->m_source,op,selected);
        if (selected)
            runcom_diag_report_state(&getty_stdio_diagnostics,m->m_source,
                "getty VFS request",op,OK);
    } else if (m->m_source==VFS_PROC_NR &&
        p->p_nr>=NR_BOOT_MODULES && p->p_nr<NR_PROCS &&
        runcom_observed_getty(p->p_endpoint)) {
        int32_t op;
        if (runcom_fs_replied(&getty_stdio_calls[p->p_nr],p->p_endpoint,&op))
            runcom_diag_report_state(&getty_stdio_diagnostics,p->p_endpoint,
                "getty VFS reply",op,m->m_type);
    }
    if (p==proc_addr(PM_PROC_NR) && runcom_observed_getty(m->m_source) &&
        m->m_type==PM_EXIT)
        runcom_diag_report_state(&getty_exec_diagnostics,m->m_source,
            "getty PM exit",PM_EXIT,m->m_lc_pm_exit.status);
    if (p==proc_addr(VFS_PROC_NR) && m->m_source==PM_PROC_NR &&
        (m->m_type==VFS_PM_EXIT || m->m_type==VFS_PM_DUMPCORE) &&
        runcom_observed_getty(m->VFS_PM_ENDPT))
        runcom_diag_report_state(&getty_exec_diagnostics,m->VFS_PM_ENDPT,
            "getty VFS exit request",m->m_type,OK);
}
#endif
static void
runcom_exec_observe(struct proc *p,const message *m)
{
    endpoint_t endpoint=NONE;
    const char *kind=NULL;
    int op=m->m_type, status=OK;
    if (p==proc_addr(PM_PROC_NR) && m->m_type==PM_EXEC) {
        endpoint=m->m_source; kind="runcom PM exec";
    } else if (p==proc_addr(VFS_PROC_NR) && m->m_source==PM_PROC_NR &&
        m->m_type==VFS_PM_EXEC) {
        endpoint=m->VFS_PM_ENDPT; kind="runcom VFS exec";
    } else if (p==proc_addr(VM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        m->m_type==VM_PROCCTL &&
        (m->VMPCTL_PARAM==VMPPARAM_NATIVE_EXEC_STAGE ||
         m->VMPCTL_PARAM==VMPPARAM_NATIVE_EXEC_COMMIT ||
         m->VMPCTL_PARAM==VMPPARAM_NATIVE_EXEC_ABORT)) {
        endpoint=m->VMPCTL_WHO; op=m->VMPCTL_PARAM;
        kind="runcom VM exec phase";
    } else if (p==proc_addr(PM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        m->m_type==VFS_PM_EXEC_REPLY) {
        endpoint=m->VFS_PM_ENDPT; status=m->VFS_PM_STATUS;
        kind="runcom VFS exec result";
#ifdef MINIX_AMD64_REAL_GETTY_CHECK
    } else if (p==proc_addr(PM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        m->m_type==PM_EXEC_NEW && runcom_observed_getty(m->m_lexec_pm_exec_new.endpt)) {
        endpoint=m->m_lexec_pm_exec_new.endpt; kind="getty PM newexec";
#endif
    }
    if (kind!=NULL && _ENDPOINT_P(endpoint)>=NR_BOOT_MODULES &&
        _ENDPOINT_P(endpoint)<NR_PROCS) {
        runcom_diag_report(endpoint,kind,op,status);
#ifdef MINIX_AMD64_REAL_GETTY_CHECK
        if (runcom_observed_getty(endpoint))
            runcom_diag_report_state(&getty_exec_diagnostics,endpoint,kind,op,status);
#endif
    }
#ifdef MINIX_AMD64_REAL_GETTY_CHECK
    runcom_getty_stdio_observe(p,m);
#endif
}
#endif

void
amd64_test_real_init_delivery(struct proc *p, const message *m)
{
#ifdef MINIX_AMD64_REAL_BOOT_HEAP_CHECK
    if (p==proc_addr(VM_PROC_NR) && m->m_source==MFS_PROC_NR &&
        m->m_type==VM_BRK) mfs_brk_pending=1;
    if (p==proc_addr(MFS_PROC_NR) && m->m_source==VM_PROC_NR && mfs_brk_pending) {
        mfs_brk_pending=0;
        if (m->m_type==OK && !mfs_brk_ok) {
            mfs_brk_ok=1;
            direct_print("NATIVE: REAL MFS VM BRK REPLY OK\n");
        }
    }
    /* The MFS fresh callback allocates both buffer arrays before
     * sending the SEF response. Observe real delivery and RS reply. */
    if (p==proc_addr(RS_PROC_NR) && m->m_source==MFS_PROC_NR &&
        m->m_type==RS_INIT && m->m_rs_init.result==OK) {
        mfs_init_ok=1;
        direct_print("NATIVE: REAL MFS FRESH INIT RESPONSE OK\n");
    }
    if (p==proc_addr(MFS_PROC_NR) && m->m_source==RS_PROC_NR &&
        mfs_init_ok && m->m_type==OK) {
        mfs_ack=1;
        direct_print("NATIVE: REAL MFS RS INIT ACK DELIVERED\n");
        check_boot_heap_checkpoint();
    }
#ifdef MINIX_AMD64_REAL_MEMORY_RESET_CHECK
    if (p==proc_addr(RS_PROC_NR) && m->m_source==MEM_PROC_NR &&
        m->m_type==RS_INIT && m->m_rs_init.result==OK) {
        memory_init_ok=1;
        direct_print("NATIVE: REAL MEMORY FRESH INIT RESPONSE OK\n");
    }
    if (p==proc_addr(MEM_PROC_NR) && m->m_source==RS_PROC_NR &&
        memory_init_ok && m->m_type==OK) {
        memory_ack=1;
        direct_print("NATIVE: REAL MEMORY RS INIT ACK DELIVERED\n");
        check_boot_heap_checkpoint();
    }
#ifdef MINIX_AMD64_REAL_TTY_IRQ_CHECK
#ifdef MINIX_AMD64_REAL_INIT_ENTRY
    if (p==proc_addr(PM_PROC_NR) && m->m_source==INIT_PROC_NR &&
        (m->m_type==PM_GETUID || m->m_type==PM_GETPID))
        init_pending=m->m_type;
    if (p==proc_addr(INIT_PROC_NR) && m->m_source==PM_PROC_NR) {
        if (init_pending==PM_GETUID && m->m_type==0 &&
            m->m_pm_lc_getuid.euid==0 && !init_uid_ok) {
            init_uid_ok=1;
            direct_print("NATIVE: REAL INIT UID0 REPLY DELIVERED\n");
        }
        if (init_pending==PM_GETPID && m->m_type==1 && !init_pid_ok) {
            init_pid_ok=1;
            direct_print("NATIVE: REAL INIT PID1 REPLY DELIVERED\n");
        }
        init_pending=0;
    }
#endif
#ifdef MINIX_AMD64_REAL_ROOTFS_CHECK
    /* Every marker comes from a delivered production message. Match the
     * filesystem transaction and verify the actual fixture inode/device. */
    if (p==proc_addr(MFS_PROC_NR) && m->m_source==VFS_PROC_NR &&
        TRNS_DEL_ID(m->m_type)==REQ_READSUPER &&
        m->m_vfs_fs_readsuper.device==DEV_IMGRD &&
        (m->m_vfs_fs_readsuper.flags&REQ_ISROOT)) {
        root_super_pending=TRNS_GET_ID(m->m_type);
        direct_print("NATIVE: REAL VFS ROOT READSUPER REQUEST DELIVERED\n");
    }
    if (p==proc_addr(VFS_PROC_NR) && m->m_source==MFS_PROC_NR &&
        root_super_pending>=0 && TRNS_GET_ID(m->m_type)==root_super_pending) {
        root_super_pending=-1;
        if (TRNS_DEL_ID(m->m_type)==OK &&
            m->m_fs_vfs_readsuper.inode==1 &&
            S_ISDIR(m->m_fs_vfs_readsuper.mode)) {
            root_super_ok=1;
            direct_print("NATIVE: REAL MFS ROOT READSUPER REPLY OK\n");
        }
    }
    if (p==proc_addr(VFS_PROC_NR) && m->m_source==INIT_PROC_NR &&
        m->m_type==VFS_ACCESS && m->m_lc_vfs_path.mode==0 &&
        m->m_lc_vfs_path.len==sizeof("/dev/console") &&
        !memcmp(m->m_lc_vfs_path.buf,"/dev/console",sizeof("/dev/console"))) {
        console_access_pending=1;
        direct_print("NATIVE: REAL INIT CONSOLE ACCESS REQUEST DELIVERED\n");
    }
    if (root_super_ok && console_access_pending &&
        p==proc_addr(MFS_PROC_NR) && m->m_source==VFS_PROC_NR &&
        TRNS_DEL_ID(m->m_type)==REQ_LOOKUP)
        console_lookup_pending=TRNS_GET_ID(m->m_type);
    if (p==proc_addr(VFS_PROC_NR) && m->m_source==MFS_PROC_NR &&
        console_lookup_pending>=0 && TRNS_GET_ID(m->m_type)==console_lookup_pending) {
        console_lookup_pending=-1;
        if (TRNS_DEL_ID(m->m_type)==OK &&
            S_ISCHR(m->m_fs_vfs_lookup.mode) &&
            m->m_fs_vfs_lookup.device==((TTY_MAJOR<<8)|CONS_MINOR)) {
            console_lookup_ok=1;
            direct_print("NATIVE: REAL MFS CONSOLE LOOKUP REPLY OK\n");
        }
    }
    if (p==proc_addr(INIT_PROC_NR) && m->m_source==VFS_PROC_NR &&
        console_access_pending) {
        console_access_pending=0;
        if (m->m_type==OK && root_super_ok && console_lookup_ok) {
            console_access_ok=1;
            direct_print("NATIVE: REAL INIT CONSOLE ACCESS REPLY OK\n");
        }
    }

#ifdef MINIX_AMD64_REAL_INIT_POSTROOT_CHECK
    if (console_access_ok && p==proc_addr(PM_PROC_NR) && m->m_source==INIT_PROC_NR) {
        init_post_pm_op=0;
        if (m->m_type==PM_SIGACTION && m->m_lc_pm_sig.act &&
            m->m_lc_pm_sig.nr>0 && m->m_lc_pm_sig.nr<64) {
            init_post_pm_op=PM_SIGACTION;
            init_post_sig=m->m_lc_pm_sig.nr;
        } else if (m->m_type==PM_SIGPROCMASK &&
            m->m_lc_pm_sigset.how==SIG_SETMASK)
            init_post_pm_op=PM_SIGPROCMASK;
    }
    if (p==proc_addr(INIT_PROC_NR) && m->m_source==PM_PROC_NR && init_post_pm_op) {
        if (m->m_type==OK) {
            if (init_post_pm_op==PM_SIGACTION) {
                init_post_signals|=POST_SIGBIT(init_post_sig);
                if ((init_post_signals & init_required_signals)==init_required_signals)
                    direct_print("NATIVE: REAL INIT SIGNAL HANDLERS REGISTERED\n");
            } else {
                init_post_mask_ok=1;
                direct_print("NATIVE: REAL INIT SIGNAL MASK SET\n");
            }
        } else
            amd64_test_real_init_error(p,"postroot PM reply",init_post_pm_op,m->m_type);
        init_post_pm_op=0;
    }
    if (console_access_ok && p==proc_addr(VFS_PROC_NR) && m->m_source==INIT_PROC_NR) {
        init_post_close_fd=-1;
        if (m->m_type==VFS_CLOSE && m->m_lc_vfs_close.fd>=0 &&
            m->m_lc_vfs_close.fd<=2)
            init_post_close_fd=m->m_lc_vfs_close.fd;
    }
    if (p==proc_addr(INIT_PROC_NR) && m->m_source==VFS_PROC_NR && init_post_close_fd>=0) {
        /* INIT deliberately closes descriptors even if they were never opened. */
        if (m->m_type==OK || m->m_type==EBADF) {
            init_post_closed|=1u<<init_post_close_fd;
            if (init_post_closed==7)
                direct_print("NATIVE: REAL INIT STANDARD DESCRIPTORS CLOSED\n");
        } else
            amd64_test_real_init_error(p,"postroot VFS reply",VFS_CLOSE,m->m_type);
        init_post_close_fd=-1;
    }
#endif
#ifdef MINIX_AMD64_REAL_INIT_FORK_CHECK
    if (init_post_closed==7 && p==proc_addr(MIB_PROC_NR) &&
        m->m_source==INIT_PROC_NR && m->m_type==MIB_SYSCTL) {
        const mess_lc_mib_sysctl *req=&m->m_lc_mib_sysctl;
        init_mib_pending=0;
        if (req->namelen==1 && req->name[0]==CTL_CREATE)
            init_mib_pending=1;
        else if (req->namelen==2 && req->name[1]==CTL_CREATE)
            init_mib_pending=2;
        else if (req->namelen==2 && req->name[0]==CTL_KERN && req->name[1]==KERN_SECURELVL)
            init_mib_pending=3;
    }
    if (init_mib_pending && p==proc_addr(INIT_PROC_NR) && m->m_source==MIB_PROC_NR) {
        if (m->m_type==OK) {
            if (init_mib_pending==1 && m->m_mib_lc_sysctl.oldlen==sizeof(struct sysctlnode)) {
                init_mib_root_ok=1;
                direct_print("NATIVE: REAL INIT MIB ROOT NODE CREATED\n");
            } else if (init_mib_pending==2) {
                init_mib_child_ok=1;
                direct_print("NATIVE: REAL INIT MIB ROOT PATH NODE CREATED\n");
            } else if (init_mib_pending==3 && m->m_mib_lc_sysctl.oldlen==sizeof(int)) {
                init_mib_level_ok=1;
                direct_print("NATIVE: REAL INIT MIB SECURELEVEL READ OK\n");
            }
        } else amd64_test_real_init_error(p,"startup MIB reply",MIB_SYSCTL,m->m_type);
        init_mib_pending=0;
    }
    if (init_post_closed==7 && p==proc_addr(PM_PROC_NR) &&
        m->m_source==INIT_PROC_NR && m->m_type==PM_FORK && !init_fork_pending) {
        init_fork_pending=1;
        direct_print("NATIVE: REAL INIT PM FORK REQUEST DELIVERED\n");
    }
    if (init_fork_pending && p==proc_addr(VM_PROC_NR) &&
        m->m_source==PM_PROC_NR && m->m_type==VM_FORK &&
        m->VMF_ENDPOINT==INIT_PROC_NR &&
        m->VMF_SLOTNO>=NR_BOOT_MODULES && m->VMF_SLOTNO<NR_PROCS) {
        init_fork_slot=m->VMF_SLOTNO;
        direct_print("NATIVE: REAL INIT VM FORK REQUEST DELIVERED\n");
    }
    if (init_fork_pending && init_fork_slot>=0 && init_fork_child==NONE &&
        p==proc_addr(PM_PROC_NR) && m->m_source==VM_PROC_NR) {
        if (m->m_type==OK && _ENDPOINT_P(m->VMF_CHILD_ENDPOINT)==init_fork_slot &&
            proc_addr(init_fork_slot)->p_endpoint==m->VMF_CHILD_ENDPOINT &&
            !isemptyp(proc_addr(init_fork_slot))) {
            struct proc *parent=proc_addr(INIT_PROC_NR);
            struct proc *child=proc_addr(init_fork_slot);
            const vir_bytes probes[]={parent->p_reg.pc,parent->p_reg.sp,
                parent->p_delivermsg_vir,parent->p_delivermsg_vir+sizeof(message)-1};
            if (!child->p_seg.p_cr3 || child->p_seg.p_cr3==parent->p_seg.p_cr3 ||
                priv(child)!=priv(parent) || (priv(child)->s_flags&SYS_PROC) ||
                !RTS_ISSET(child,RTS_RECEIVING|RTS_NO_QUANTUM))
                panic("native fork independent root/blocked state");
            for (size_t i=0;i<__arraycount(probes);++i) {
                phys_bytes a,b;
                uint64_t ae,be;
                if (vm_lookup(parent,probes[i],&a,&ae)!=OK ||
                    vm_lookup(child,probes[i],&b,&be)!=OK ||
                    (a/AMD64_BOOTSTRAP_PAGE_SIZE)==(b/AMD64_BOOTSTRAP_PAGE_SIZE) ||
                    ((ae^be)&(AMD64_BOOTSTRAP_PTE_USER|AMD64_BOOTSTRAP_PTE_WRITE|
                     AMD64_BOOTSTRAP_PTE_NX)))
                    panic("native fork code/stack/reply page independence");
            }
            direct_print("NATIVE: REAL INIT FORK SEPARATE ROOT AND LEAVES OK\n");
            init_fork_child=m->VMF_CHILD_ENDPOINT;
            direct_print("NATIVE: REAL INIT VM FORK REPLY OK\n");
        } else {
#ifdef MINIX_AMD64_REAL_INIT_REGIONS_CHECK
            if (m->m_type==ENOTSUP) {
                init_fork_vm_refused=1;
                direct_print("NATIVE: REAL INIT VM FORK UNSUPPORTED REPLY\n");
            }
#endif
            amd64_test_real_init_error(p,"fork VM reply",VM_FORK,m->m_type);
            init_fork_slot=-1;
        }
    }
    if (init_fork_child!=NONE && p==proc_addr(VFS_PROC_NR) &&
        m->m_source==PM_PROC_NR && m->m_type==VFS_PM_FORK &&
        m->VFS_PM_ENDPT==init_fork_child && m->VFS_PM_PENDPT==INIT_PROC_NR &&
        m->VFS_PM_CPID>1) init_fork_pid=m->VFS_PM_CPID;
    if (init_fork_pid>1 && p==proc_addr(PM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        m->m_type==VFS_PM_FORK_REPLY && m->VFS_PM_ENDPT==init_fork_child &&
        m->VFS_PM_STATUS==OK) {
        init_fork_vfs_ok=1;
        direct_print("NATIVE: REAL INIT VFS FORK REPLY OK\n");
    }
    if (init_fork_pending && p==proc_addr(INIT_PROC_NR) && m->m_source==PM_PROC_NR) {
        init_fork_pending=0;
        if (init_fork_vfs_ok && m->m_type==init_fork_pid) {
            init_fork_parent_ok=1;
            direct_print("NATIVE: REAL INIT FORK PARENT PID REPLY OK\n");
        } else {
#ifdef MINIX_AMD64_REAL_INIT_REGIONS_CHECK
            if (init_fork_vm_refused && m->m_type==ENOTSUP) {
                init_fork_parent_refused=1;
                direct_print("NATIVE: REAL INIT PM FORK UNSUPPORTED REPLY\n");
            }
#endif
            amd64_test_real_init_error(p,"fork PM reply",PM_FORK,m->m_type);
        }
    }
    if (init_fork_vfs_ok && !init_fork_child_ok && p->p_endpoint==init_fork_child &&
        m->m_source==PM_PROC_NR && m->m_type==OK) {
        init_fork_child_ok=1;
        direct_print("NATIVE: REAL INIT FORK CHILD ZERO REPLY OK\n");
    }
    if (init_fork_child_ok && !init_fork_child_running && p==proc_addr(PM_PROC_NR) &&
        m->m_source==init_fork_child && m->m_type==PM_SIGACTION) {
        init_fork_child_running=1;
        direct_print("NATIVE: REAL INIT CHILD IPC DELIVERED\n");
    }
#ifdef MINIX_AMD64_REAL_INIT_EXEC_STAGE_CHECK
    if (init_fork_child_running && p==proc_addr(PM_PROC_NR) &&
        m->m_source==init_fork_child && m->m_type==PM_EXEC) {
        init_exec_old_root=proc_addr(init_fork_slot)->p_seg.p_cr3;
        init_exec_requested=1;
        direct_print("NATIVE: REAL CHILD EXEC REQUEST DELIVERED\n");
    }
    if (init_exec_requested && p==proc_addr(VFS_PROC_NR) &&
        m->m_source==PM_PROC_NR && m->m_type==VFS_PM_EXEC &&
        m->VFS_PM_ENDPT==init_fork_child) {
        init_exec_forwarded=1;
        direct_print("NATIVE: REAL CHILD VFS EXEC FORWARDED\n");
    }
    if (init_exec_forwarded && p==proc_addr(VM_PROC_NR) &&
        m->m_source==VFS_PROC_NR && m->m_type==VM_PROCCTL &&
        m->VMPCTL_WHO==init_fork_child && m->VMPCTL_PARAM==VMPPARAM_NATIVE_EXEC_STAGE) {
        init_exec_vm_request=1;
        direct_print("NATIVE: REAL CHILD VM EXEC STAGE REQUEST\n");
    }
#ifdef MINIX_AMD64_REAL_INIT_EXEC_COMMIT_CHECK
    if (init_exec_vm_request && !init_exec_vm_staged && p==proc_addr(VFS_PROC_NR) &&
        m->m_source==VM_PROC_NR && m->m_type==OK) {
        init_exec_vm_staged=1;
        direct_print("NATIVE: REAL CHILD VM EXEC IMAGE STAGED OK\n");
    }
    if (init_exec_vm_staged && p==proc_addr(PM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        m->m_type==PM_EXEC_NEW && m->m_lexec_pm_exec_new.endpt==init_fork_child) {
        init_exec_pm_new=1;
        direct_print("NATIVE: REAL CHILD PM NEWEXEC RECEIVED\n");
    }
    if (init_exec_pm_new && p==proc_addr(VM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        m->m_type==VM_PROCCTL && m->VMPCTL_WHO==init_fork_child &&
        m->VMPCTL_PARAM==VMPPARAM_NATIVE_EXEC_COMMIT) {
        init_exec_vm_commit=1;
        direct_print("NATIVE: REAL CHILD VM EXEC COMMIT REQUEST\n");
    }
    if (init_exec_vm_commit && p==proc_addr(PM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        m->m_type==VFS_PM_EXEC_REPLY && m->VFS_PM_ENDPT==init_fork_child &&
        m->VFS_PM_STATUS==OK) {
        init_exec_vfs_ok=1;
        direct_print("NATIVE: REAL CHILD VFS EXEC REPLY OK\n");
    }
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
    if (init_exec_done) {
        runcom_exec_observe(p,m);
        runcom_fs_observe(p,m);
    }
#ifdef MINIX_AMD64_RUNCOM_INIT_WAIT_CHECK
#ifdef MINIX_AMD64_REAL_GETTY_CHECK
    if (init_runcom_wait.complete && p==proc_addr(PM_PROC_NR) &&
        m->m_source==INIT_PROC_NR && m->m_type==PM_KILL &&
        m->m_lc_pm_sig.nr==SIGABRT) {
        struct proc *init=proc_addr(INIT_PROC_NR);
        /* Qualification printf is deliberately minimal. Report only
         * bounded executable-address candidates from the actual stack,
         * never raw stack data; optimized userland may omit frames. */
        direct_print("NATIVE: INIT POSTRUNCOM SIGABRT PC 0x");
        rs_hex32((uint32_t)(init->p_reg.pc>>32));
        rs_hex32((uint32_t)init->p_reg.pc);
        direct_print("\n");
        for (size_t i=0;i<128;++i) {
            uint64_t candidate;
            vir_bytes address=init->p_reg.sp+i*sizeof(candidate);
            if (address<init->p_reg.sp ||
                amd64_boot_context_copy(p,init,address,&candidate,sizeof(candidate),0)!=OK)
                break;
            if (amd64_boot_context_mapping(init,candidate,0)!=OK)
                continue;
            direct_print("NATIVE: INIT SIGABRT STACK CODE CANDIDATE 0x");
            rs_hex32((uint32_t)(candidate>>32));
            rs_hex32((uint32_t)candidate);
            direct_print("\n");
        }
    }
#endif
    if (init_fork_parent_ok && p==proc_addr(PM_PROC_NR) &&
        m->m_source==INIT_PROC_NR && m->m_type==PM_WAIT4)
        runcom_wait_requested(&init_runcom_wait);
    if (p==proc_addr(INIT_PROC_NR) && m->m_source==PM_PROC_NR &&
        init_runcom_wait.pending) {
        const int status=m->m_pm_lc_wait4.status;
        const enum runcom_wait_result outcome=runcom_wait_replied(
            &init_runcom_wait,init_fork_pid,m->m_type,status);
        if (outcome!=RUNCOM_WAIT_NONE) {
            direct_print("NATIVE: REAL INIT RUNCOM WAIT STATUS 0x");
            rs_hex32((uint32_t)status);
            direct_print("\n");
        }
        if (outcome==RUNCOM_WAIT_FAILED)
            panic("INIT runcom child did not exit successfully");
        if (outcome==RUNCOM_WAIT_COMPLETE) {
            direct_print("NATIVE: REAL INIT RUNCOM EXIT ZERO\n");
            check_boot_heap_checkpoint();
        }
    }
#endif
#ifdef MINIX_AMD64_RUNCOM_EXIT_CHECK
    if (pipeline_done && p==proc_addr(VM_PROC_NR) && m->m_source==PM_PROC_NR &&
        m->m_type==VM_EXIT && m->VME_ENDPOINT==init_fork_child) shell_exit_pending=1;
    if (shell_exit_pending && p==proc_addr(PM_PROC_NR) && m->m_source==VM_PROC_NR) {
        if (m->m_type!=OK) panic("shell VM_EXIT failed");
        shell_exit_pending=0;
        shell_released=1;
        direct_print("NATIVE: REAL RUNCOM EXEC ROOT RELEASED\n");
        check_boot_heap_checkpoint();
    }
#endif
    if (init_exec_done && !pipeline_done) {
        observe_pipeline(p,m,shell_pm_op);
        if (pipeline_done) check_boot_heap_checkpoint();
    }
    /* Observe real ordinary PM/VM calls by the admitted shell only.
     * No user addresses, payload data, or system-call modifications. */
    if (init_exec_done && p==proc_addr(VM_PROC_NR) &&
        m->m_source==init_fork_child) {
        shell_vm_op=m->m_type;
        shell_anon_pages=0;
        if (m->m_type==VM_MMAP && !m->m_mmap.addr &&
            m->m_mmap.prot==(PROT_READ|PROT_WRITE) &&
            m->m_mmap.flags==(MAP_ANON|MAP_PRIVATE) &&
            m->m_mmap.fd==-1 && !m->m_mmap.offset &&
            m->m_mmap.forwhom==SELF && m->m_mmap.len>0 &&
            m->m_mmap.len<=1024*AMD64_BOOTSTRAP_PAGE_SIZE)
            shell_anon_pages=(m->m_mmap.len+AMD64_BOOTSTRAP_PAGE_SIZE-1)/
                AMD64_BOOTSTRAP_PAGE_SIZE;
        if (shell_vm_reports<24) {
            direct_print("NATIVE: SHELL VM REQUEST 0x");
            rs_hex32((uint32_t)shell_vm_op);
            direct_print("\n");
        }
    }
    if (init_exec_done && p->p_endpoint==init_fork_child &&
        m->m_source==VM_PROC_NR && shell_vm_op>=0) {
        if (shell_vm_reports++<24) {
            direct_print("NATIVE: SHELL VM REPLY 0x");
            rs_hex32((uint32_t)shell_vm_op);
            direct_print(" result=0x");
            rs_hex32((uint32_t)m->m_type);
            direct_print("\n");
        }
        if (shell_vm_op==VM_MMAP && shell_anon_pages && m->m_type==OK) {
            vir_bytes va=(vir_bytes)m->m_mmap.retaddr;
            if (va<MINIX_AMD64_USER_ANON_BASE || va>=MINIX_AMD64_USER_ANON_END ||
                va%AMD64_BOOTSTRAP_PAGE_SIZE ||
                shell_anon_pages>(MINIX_AMD64_USER_ANON_END-va)/
                    AMD64_BOOTSTRAP_PAGE_SIZE)
                panic("native user mmap reply shape");
            for (size_t i=0;i<shell_anon_pages;++i) {
                phys_bytes pa;
                uint64_t flags;
                if (vm_lookup(p,va+i*AMD64_BOOTSTRAP_PAGE_SIZE,&pa,&flags)!=OK ||
                    !(flags&AMD64_BOOTSTRAP_PTE_USER) ||
                    !(flags&AMD64_BOOTSTRAP_PTE_WRITE) ||
                    !(flags&AMD64_BOOTSTRAP_PTE_NX))
                    panic("native user mmap reply leaf");
            }
            if (!shell_anon_ok) {
                shell_anon_ok=1;
                direct_print("NATIVE: REAL SHELL ANON MAP REPLY OK\n");
            }
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
            if (runcom_close_ok) check_boot_heap_checkpoint();
#else
            if (runcom_read_ok) check_boot_heap_checkpoint();
#endif
        }
        shell_vm_op=-1;
        shell_anon_pages=0;
    }
    if (init_exec_done && p==proc_addr(PM_PROC_NR) &&
        m->m_source==init_fork_child && IS_PM_CALL(m->m_type)) {
        shell_pm_op=m->m_type;
        if (shell_pm_reports<24) {
            direct_print("NATIVE: SHELL PM REQUEST 0x");
            rs_hex32((uint32_t)shell_pm_op);
            direct_print("\n");
        }
    }
    if (init_exec_done && p->p_endpoint==init_fork_child &&
        m->m_source==PM_PROC_NR && shell_pm_op>=0) {
        if (shell_pm_reports++<24) {
            direct_print("NATIVE: SHELL PM REPLY 0x");
            rs_hex32((uint32_t)shell_pm_op);
            direct_print(" result=0x");
            rs_hex32((uint32_t)m->m_type);
            direct_print("\n");
        }
        shell_pm_op=-1;
    }
    /* Observe only the actual runcom process after exec. In this trial
     * the descriptor is followed only across ordinary non-replacing
     * VFS operations. The first successful file read must also match
     * the fixed public startup-script prefix in the actual user buffer. */
    if (init_exec_done && p==proc_addr(VFS_PROC_NR) &&
        m->m_source==init_fork_child && IS_VFS_CALL(m->m_type)) {
        const int op=m->m_type;
        script_request(m);
        shell_vfs_op=op;
        runcom_open_pending=0;
        runcom_dup_pending=0;
        runcom_read_requested=0;
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
        runcom_close_pending=0;
#endif
        if (op==VFS_OPEN && m->m_lc_vfs_path.len==sizeof("/etc/rc") &&
            (m->m_lc_vfs_path.flags&O_ACCMODE)==O_RDONLY &&
            !memcmp(m->m_lc_vfs_path.buf,"/etc/rc",sizeof("/etc/rc"))) {
            runcom_fd=-1;
            runcom_first_reply=runcom_probe_ok=0;
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
            runcom_read_replied=0;
            runcom_dup_source=-1;
#endif
            runcom_open_pending=1;
            direct_print("NATIVE: REAL SHELL RUNCOM OPEN REQUEST\n");
        } else if (op==VFS_READ && runcom_fd>=0 &&
            m->m_lc_vfs_readwrite.fd==runcom_fd &&
            m->m_lc_vfs_readwrite.len>0) {
            runcom_read_requested=m->m_lc_vfs_readwrite.len;
            runcom_read_buffer=m->m_lc_vfs_readwrite.buf;
            direct_print("NATIVE: REAL SHELL RUNCOM READ REQUEST\n");
        } else if (op==VFS_FCNTL && runcom_fd>=0 &&
            m->m_lc_vfs_fcntl.fd==runcom_fd &&
            (m->m_lc_vfs_fcntl.cmd==F_DUPFD ||
                m->m_lc_vfs_fcntl.cmd==F_DUPFD_CLOEXEC)) {
            runcom_dup_pending=1;
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
        } else if (op==VFS_CLOSE && runcom_fd>=0 && runcom_dup_source>=0 &&
            m->m_lc_vfs_close.fd==runcom_dup_source && runcom_read_replied) {
            runcom_close_pending=1;
            direct_print("NATIVE: REAL SHELL RUNCOM ORIGINAL CLOSE REQUEST\n");
#endif
        } else if (op==VFS_CLOSE && m->m_lc_vfs_close.fd!=runcom_fd) {
            /* Closing an unrelated descriptor preserves this association. */
        } else if (op!=VFS_FSTAT && op!=VFS_LSEEK &&
            !(op==VFS_FCNTL && (m->m_lc_vfs_fcntl.cmd==F_GETFD ||
                m->m_lc_vfs_fcntl.cmd==F_SETFD))) {
            /* Unrelated requests can close or replace this descriptor.
             * Fail conservatively rather than correlate a reused fd. */
            runcom_fd=-1;
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
            runcom_read_replied=0;
            runcom_dup_source=-1;
#endif
        }
        if (shell_vfs_reports<24) {
            direct_print("NATIVE: SHELL VFS REQUEST 0x");
            rs_hex32((uint32_t)op);
            direct_print("\n");
        }
    }
    if (init_exec_done && p->p_endpoint==init_fork_child &&
        m->m_source==VFS_PROC_NR && shell_vfs_op>=0) {
        script_reply(p,shell_vfs_op,m->m_type);
        if (shell_vfs_reports++<24) {
            direct_print("NATIVE: SHELL VFS REPLY 0x");
            rs_hex32((uint32_t)shell_vfs_op);
            direct_print(" result=0x");
            rs_hex32((uint32_t)m->m_type);
            direct_print("\n");
        }
        if (runcom_open_pending && m->m_type>=0) {
            runcom_fd=m->m_type;
            direct_print("NATIVE: REAL SHELL RUNCOM OPEN REPLY OK\n");
        }
        if (runcom_dup_pending && m->m_type>=0) {
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
            if (m->m_type!=runcom_fd && runcom_read_replied) {
                runcom_dup_source=runcom_fd;
                direct_print("NATIVE: REAL SHELL RUNCOM DUP REPLY OK\n");
            }
#endif
            runcom_fd=m->m_type;
        }
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
        if (runcom_read_requested) {
            runcom_read_replied=1;
            direct_print("NATIVE: REAL SHELL RUNCOM READ REPLY OBSERVED\n");
        }
        if (runcom_close_pending && m->m_type==OK) {
            runcom_close_ok=1;
            direct_print("NATIVE: REAL SHELL RUNCOM ORIGINAL CLOSE REPLY OK\n");
        }
        runcom_close_pending=0;
#endif
        /* setinputfile checks for ELF before rewinding and buffering.
         * A later cache hit must never mask a failed initial read. */
        if (runcom_read_requested && !runcom_first_reply) {
            runcom_first_reply=1;
            if (runcom_read_requested==4 && m->m_type==4 &&
                amd64_test_runcom_prefix_matches(p,runcom_read_buffer,4)) {
                runcom_probe_ok=1;
                direct_print("NATIVE: REAL SHELL RUNCOM PROBE VERIFIED\n");
            } else {
                direct_print("NATIVE: REAL SHELL RUNCOM PROBE FAILED\n");
            }
        }
        if (runcom_probe_ok && runcom_read_requested>=sizeof("#!/bin/sh\n")-1 &&
            m->m_type>=(int)(sizeof("#!/bin/sh\n")-1) &&
            (size_t)m->m_type<=runcom_read_requested) {
            if (!runcom_read_ok &&
                amd64_test_runcom_prefix_matches(p,runcom_read_buffer,
                    sizeof("#!/bin/sh\n")-1)) {
                runcom_read_ok=1;
                direct_print("NATIVE: REAL SHELL RUNCOM CONTENT VERIFIED\n");
                direct_print("NATIVE: REAL SHELL RUNCOM READ REPLY OK\n");
            }
        }
        shell_vfs_op=-1;
        runcom_open_pending=0;
        runcom_dup_pending=0;
        runcom_read_requested=0;
#ifdef MINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK
        if (runcom_close_ok) check_boot_heap_checkpoint();
#else
        if (runcom_read_ok) check_boot_heap_checkpoint();
#endif
    }
#endif
#else
    if (init_exec_vm_request && p==proc_addr(VFS_PROC_NR) &&
        m->m_source==VM_PROC_NR && m->m_type==ENOTSUP)
        init_exec_vm_refused=1;
    if (init_exec_vm_refused && p==proc_addr(PM_PROC_NR) &&
        m->m_source==VFS_PROC_NR && m->m_type==VFS_PM_EXEC_REPLY &&
        m->VFS_PM_ENDPT==init_fork_child && m->VFS_PM_STATUS==ENOTSUP) {
        init_exec_vfs_refused=1;
        direct_print("NATIVE: REAL CHILD VFS EXEC STAGE REFUSED REPLACEMENT\n");
    }
    if (init_exec_vfs_refused && p->p_endpoint==init_fork_child &&
        m->m_source==PM_PROC_NR && m->m_type==ENOTSUP) {
        if (!init_exec_old_root || p->p_seg.p_cr3!=init_exec_old_root ||
            !amd64_boot_root_ready(p))
            panic("native exec staged image changed old root");
        init_exec_done=1;
    }
#endif
#endif
#endif
    /* Locate any VM allocation failure in actual VFS startup, without
     * changing that request or its return value. */
    if (p==proc_addr(VM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        (m->m_type==VM_BRK || m->m_type==VM_MMAP)) {
        vfs_vm_op=m->m_type;
        vfs_guard_pending=m->m_type==VM_MMAP && m->m_mmap.prot==PROT_NONE &&
            (m->m_mmap.flags&MAP_FIXED);
        direct_print("NATIVE: VFS VM REQUEST 0x");
        rs_hex32((uint32_t)vfs_vm_op);
        direct_print("\n");
    }
    if (p==proc_addr(VFS_PROC_NR) && m->m_source==VM_PROC_NR && vfs_vm_op) {
        direct_print("NATIVE: VFS VM REPLY 0x");
        rs_hex32((uint32_t)vfs_vm_op);
        direct_print(" result=0x");
        rs_hex32((uint32_t)m->m_type);
        direct_print("\n");
        if (vfs_vm_op==VM_BRK && m->m_type==OK && !vfs_brk_ok) {
            vfs_brk_ok=1;
            direct_print("NATIVE: REAL VFS BRK REPLY OK\n");
        }
        if (vfs_guard_pending && m->m_type==OK && !vfs_guard_reported) {
            vfs_guard_reported=1;
            direct_print("NATIVE: REAL VFS GUARD MMAP REPLY OK\n");
        }
        vfs_guard_pending=0;
        vfs_vm_op=0;
    }
#endif
    if (p==proc_addr(RS_PROC_NR) && m->m_source==TTY_PROC_NR &&
        m->m_type==RS_INIT && m->m_rs_init.result==OK) {
        tty_init_ok=1;
        direct_print("NATIVE: REAL TTY FRESH INIT RESPONSE OK\n");
    }
    if (p==proc_addr(TTY_PROC_NR) && m->m_source==RS_PROC_NR &&
        tty_init_ok && m->m_type==OK) {
        tty_ack=1;
        direct_print("NATIVE: REAL TTY RS INIT ACK DELIVERED\n");
    }
    if (p==proc_addr(TTY_PROC_NR) && m->m_source==HARDWARE && is_notify(m->m_type))
        tty_notify|=(unsigned)m->m_notify.interrupts & tty_policy;
    check_boot_heap_checkpoint();
#endif
#endif
#endif
    if (p==proc_addr(VFS_PROC_NR) && m->m_source==PM_PROC_NR &&
        m->m_type==VFS_PM_INIT) {
        if (pm_table_end) panic("PM init table after terminator");
        if (m->VFS_PM_ENDPT==NONE) {
            if (pm_table!=((UINT64_C(1)<<NR_BOOT_MODULES)-1))
                panic("PM init table incomplete");
            pm_table_end=1;
            direct_print("NATIVE: REAL PM BOOT TABLE DELIVERED TO VFS\n");
        } else {
            int nr=m->VFS_PM_SLOT;
            if (nr<0 || nr>=NR_BOOT_MODULES ||
                proc_addr(nr)->p_endpoint!=m->VFS_PM_ENDPT ||
                m->VFS_PM_PID<=0 || (pm_table&(UINT64_C(1)<<nr)))
                panic("PM init table invalid entry");
            pm_table|=UINT64_C(1)<<nr;
        }
    }
    if (p==proc_addr(PM_PROC_NR) && m->m_source==VFS_PROC_NR &&
        pm_table_end && !pm_table_ack) {
        if (m->m_type!=OK) panic("VFS init table reply failed");
        pm_table_ack=1;
#ifdef MINIX_AMD64_REAL_BOOT_HEAP_CHECK
        direct_print("NATIVE: REAL PM VFS BOOT TABLE SYNC OK\n");
        check_boot_heap_checkpoint();
#else
        stop("NATIVE: REAL PM VFS BOOT TABLE SYNC OK");
#endif
    }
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
amd64_test_rs_edit_stage(const char *reason)
{
    /* Fixed categories from the qualification dispatcher, not user data. */
    direct_print("NATIVE: RS EDIT CHECK: ");
    direct_print(reason);
    direct_print("\n");
}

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
        case GET_MACHINE:
            direct_print("NATIVE: REAL RS MACHINE INFO REPLY VERIFIED\n");
            break;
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
            !proc_addr(nr)->p_cpu_time_left ||
            proc_addr(nr)->p_scheduler ||
            proc_addr(nr)->p_priority!=request->m_lsys_krn_schedctl.priority ||
            proc_addr(nr)->p_quantum_size_ms!=
                (unsigned)request->m_lsys_krn_schedctl.quantum ||
            (request->m_lsys_krn_schedctl.cpu!=-1 &&
             proc_addr(nr)->p_cpu!=request->m_lsys_krn_schedctl.cpu))
            panic("RS scheduling did not apply the requested kernel schedule");
        if (nr==RS_PROC_NR)
            direct_print("NATIVE: REAL RS EDIT SCHEDULING VERIFIED\n");
        if (nr==PM_PROC_NR) {
            pm_scheduled=1;
            direct_print("NATIVE: REAL RS PM QUANTUM VERIFIED\n");
        }
        break;
    }
    case SYS_SETALARM:
    case SYS_VIRCOPY:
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
        if (request->m_lsys_krn_sys_privctl.request==SYS_PRIV_UPDATE_SYS) {
            endpoint_t target=request->m_lsys_krn_sys_privctl.endpt;
            if (target==SELF) target=p->p_endpoint;
            if (!isokendpt(target,&nr) || nr<0 || nr>=NR_BOOT_MODULES ||
                !priv(proc_addr(nr)) || priv(proc_addr(nr))->s_proc_nr!=nr ||
                RTS_ISSET(proc_addr(nr),RTS_NO_PRIV))
                panic("real RS existing privilege update target");
            direct_print("NATIVE: REAL RS RESTRICTIVE EDIT VERIFIED\n");
            break;
        }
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
#ifdef MINIX_AMD64_REAL_INIT_EXEC_COMMIT_CHECK
void
amd64_test_real_exec_publish(struct proc *p)
{
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
    if (p->p_endpoint!=init_fork_child) {
        /* Keep the original INIT-to-shell proof strict. Later ordinary
         * executions have their own process identities and ELF entries. */
        if (!init_exec_done || p->p_nr<NR_BOOT_MODULES || p->p_nr>=NR_PROCS ||
            p!=proc_addr(p->p_nr) || (priv(p)->s_flags&SYS_PROC) ||
            !p->p_seg.p_cr3 || runcom_execs[p->p_nr].pending)
            panic("native subsequent exec process identity");
        phys_bytes pa;
        uint64_t flags;
        if (vm_lookup(p,p->p_reg.pc,&pa,&flags)!=OK ||
            !(flags&AMD64_BOOTSTRAP_PTE_USER) ||
            (flags&(AMD64_BOOTSTRAP_PTE_NX|AMD64_BOOTSTRAP_PTE_WRITE)) ||
            vm_lookup(p,p->p_reg.sp,&pa,&flags)!=OK ||
            !(flags&AMD64_BOOTSTRAP_PTE_USER) ||
            !(flags&AMD64_BOOTSTRAP_PTE_WRITE) || !(flags&AMD64_BOOTSTRAP_PTE_NX))
            panic("native subsequent exec final permissions");
#ifdef MINIX_AMD64_REAL_GETTY_CHECK
        if (init_runcom_wait.complete && !memcmp(p->p_name,"getty",sizeof("getty")) &&
            p->p_reg.pc!=MINIX_AMD64_REAL_GETTY_ENTRY)
            panic("native getty actual ELF entry mismatch");
#endif
        struct runcom_exec_observation *o=&runcom_execs[p->p_nr];
        int login_reexec=0,auth_shell_reexec=0;
#ifdef MINIX_AMD64_REAL_LOGIN_REEXEC_CHECK
        if (o->getty_entered && o->endpoint==p->p_endpoint &&
            !memcmp(p->p_name,"login",sizeof("login"))) {
            if (o->root==p->p_seg.p_cr3 ||
                p->p_reg.pc!=MINIX_AMD64_REAL_LOGIN_ENTRY)
                panic("native login did not replace getty root");
            login_reexec=1;
        }
#endif
#ifdef MINIX_AMD64_REAL_AUTH_SHELL_CHECK
        if (o->login_entered && o->endpoint==p->p_endpoint &&
            !memcmp(p->p_name,"sh",sizeof("sh"))) {
            if (o->root==p->p_seg.p_cr3 ||
                p->p_reg.pc!=MINIX_AMD64_REAL_EXEC_SHELL_ENTRY)
                panic("native shell did not replace login root");
            auth_shell_reexec=1;
        }
#endif
        *o=(struct runcom_exec_observation){.endpoint=p->p_endpoint,
            .root=p->p_seg.p_cr3,.pending=1,.login_reexec=login_reexec,
            .auth_shell_reexec=auth_shell_reexec};
        return;
    }
#endif
    if (!init_exec_vfs_ok || p->p_endpoint!=init_fork_child ||
        !init_exec_old_root || p->p_seg.p_cr3==init_exec_old_root ||
        (priv(p)->s_flags&SYS_PROC))
        panic("native exec actual shell root/process identity");
    if (p->p_reg.pc!=MINIX_AMD64_REAL_EXEC_SHELL_ENTRY)
        panic("native exec actual shell ELF entry");
    if (p->p_name[0]!='s' || p->p_name[1]!='h' || p->p_name[2])
        panic("native exec actual shell process name");
    phys_bytes pa;
    uint64_t flags;
    if (vm_lookup(p,p->p_reg.pc,&pa,&flags)!=OK ||
        (flags&(AMD64_BOOTSTRAP_PTE_NX|AMD64_BOOTSTRAP_PTE_WRITE)) ||
        vm_lookup(p,p->p_reg.sp,&pa,&flags)!=OK ||
        !(flags&AMD64_BOOTSTRAP_PTE_WRITE) || !(flags&AMD64_BOOTSTRAP_PTE_NX))
        panic("native exec final shell permissions");
    init_exec_published=1;
    direct_print("NATIVE: REAL CHILD SYS_EXEC SHELL ENTRY PUBLISHED\n");
}
#endif
void
amd64_test_real_vm_progress(struct proc *p, int completed)
{
    static int entered;
#ifdef MINIX_AMD64_REAL_INIT_EXEC_COMMIT_CHECK
    if (!completed && init_exec_published && !init_exec_done && p->p_endpoint==init_fork_child) {
        if (p->p_seg.p_cr3==init_exec_old_root || !amd64_boot_copy_ready(p))
            panic("native shell did not enter new root");
        init_exec_done=1;
        direct_print("NATIVE: REAL CHILD SHELL CPL3 KERNEL GATE\n");
        check_boot_heap_checkpoint();
    }
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
    if (!completed && p->p_nr>=NR_BOOT_MODULES && p->p_nr<NR_PROCS &&
        runcom_execs[p->p_nr].pending) {
        struct runcom_exec_observation *o=&runcom_execs[p->p_nr];
        if (p->p_endpoint!=o->endpoint || p->p_seg.p_cr3!=o->root ||
            !amd64_boot_copy_ready(p))
            panic("native subsequent exec did not enter its admitted root");
        o->pending=0;
#ifdef MINIX_AMD64_REAL_GETTY_CHECK
        if (init_runcom_wait.complete && !memcmp(p->p_name,"getty",sizeof("getty"))) {
            o->getty_entered=1;
            direct_print("NATIVE: REAL GETTY CPL3 KERNEL GATE\n");
        }
#ifdef MINIX_AMD64_REAL_LOGIN_REEXEC_CHECK
        if (o->login_reexec) {
            o->login_entered=1;
            direct_print("NATIVE: REAL GETTY LOGIN REEXEC CPL3\n");
        }
#ifdef MINIX_AMD64_REAL_AUTH_SHELL_CHECK
        if (o->auth_shell_reexec)
            direct_print("NATIVE: REAL LOGIN SHELL REEXEC CPL3\n");
#endif
#endif
#endif
        if (p->p_name[0]=='p' && p->p_name[1]=='s' && !p->p_name[2])
            direct_print("NATIVE: REAL RUNCOM PS CPL3 KERNEL GATE\n");
        if (p->p_name[0]=='r' && p->p_name[1]=='c' &&
            p->p_name[2]=='o' && p->p_name[3]=='r' &&
            p->p_name[4]=='d' && p->p_name[5]=='e' &&
            p->p_name[6]=='r' && !p->p_name[7])
            direct_print("NATIVE: REAL RUNCOM RCORDER CPL3 KERNEL GATE\n");
        if (p->p_name[0]=='p' && p->p_name[1]=='r' &&
            p->p_name[2]=='i' && p->p_name[3]=='n' &&
            p->p_name[4]=='t' && p->p_name[5]=='r' &&
            p->p_name[6]=='o' && p->p_name[7]=='o' &&
            p->p_name[8]=='t' && !p->p_name[9])
            direct_print("NATIVE: REAL RUNCOM PRINTROOT CPL3 KERNEL GATE\n");
        if (runcom_exec_completed==0) {
            runcom_first_exec=p->p_endpoint;
            runcom_exec_completed=1;
        } else if (p->p_endpoint!=runcom_first_exec && runcom_exec_completed==1) {
            runcom_exec_completed=2;
            direct_print("NATIVE: REAL RUNCOM REPEATED CHILD EXEC CPL3 OK\n");
            check_boot_heap_checkpoint();
        }
    }
#endif
#endif
#ifdef MINIX_AMD64_REAL_RS_ENTRY
#ifdef MINIX_AMD64_REAL_SEF_CHECK
    if (completed && vm_sef_grant && vm_sef_async && pm_scheduled && pm_released) {
#ifdef MINIX_AMD64_REAL_INIT_CHECK
        static int release_reported;
        if (!release_reported) {
            release_reported=1;
            direct_print("NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK\n");
        }
#else
        stop("NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK");
#endif
    }
#endif
    static int admitted, entered_rs, metadata_reported;
#ifdef MINIX_AMD64_REAL_INIT_ENTRY
    if (p==proc_addr(INIT_PROC_NR) && !init_entered) {
        if (!admitted || (priv(p)->s_flags&SYS_PROC))
            panic("native INIT not admitted as user process");
        init_entered=1;
        direct_print("NATIVE: REAL INIT CPL3 KERNEL GATE\n");
    }
#endif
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
#ifdef MINIX_AMD64_REAL_INIT_ENTRY
        if (proc_addr(INIT_PROC_NR)->p_reg.pc!=MINIX_AMD64_REAL_INIT_ENTRY)
            panic("real INIT initial entry differs");
        direct_print("NATIVE: TWELVE REAL BOOT IMAGES ADMITTED\n");
#endif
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
#ifdef MINIX_AMD64_TTY_IRQ_TEST
    const char *reserved=env_get("cttyline");
    if (!reserved || reserved[0]!='0' || reserved[1])
        panic("native EFI debug UART reservation");
    const char expected[]="tty01";
#else
    const char expected[]="tty00";
#endif
    if (!console || strlen(console)!=sizeof(expected)-1 ||
        memcmp(console,expected,sizeof(expected)-1) ||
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
    get_cpulocal_var(proc_ptr)=p;
    if (amd64_kernel_boot_switch_vm(1)!=OK || root()!=p->p_seg.p_cr3 ||
        amd64_kernel_boot_switch_vm(1)==OK || amd64_kernel_boot_switch_vm(0)!=OK)
        panic("VM switch");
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
