#include <minix/ipcconst.h>
/* QEMU-only platform and terminal checkpoint for the native kmain path. */
#include "kernel/kernel.h"
#include "native_boot_vm.h"
#include "native_user_return.h"
extern struct proc *amd64_boot_pick(void);
#include "direct_utils.h"
#include <string.h>

static _Alignas(16) struct amd64_native_gdt gdt;
static _Alignas(16) struct amd64_native_tss tss;
static _Alignas(16) struct gatedesc_s idt[256];
static _Alignas(16) unsigned char stack[32768];
static struct desctableptr_s gdtr, idtr;
static uint64_t original;
extern void test_gate(void), test_fault(void);
extern __dead void test_launch(struct stackframe_s *);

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

int printf(const char *fmt, ...)
{
    direct_print(fmt);
    return (int)strlen(fmt);
}

void read_tsc_64(uint64_t *v)
{
    unsigned lo,hi;
    __asm__ volatile("rdtsc":"=a"(lo),"=d"(hi));
    *v=((uint64_t)hi<<32)|lo;
}

static uint64_t root(void)
{
    uint64_t v;
    __asm__ volatile("mov %%cr3,%0":"=r"(v)::"memory");
    return v;
}

void prot_init(void)
{
    direct_print("\nNATIVE: HIGH HALF ENTRY\n");
    original=root();
    uint64_t ist[7]={0};
    for (unsigned i=0;i<256;i++)
        if (minix_amd64_native_interrupt_gate(&idt[i],
            (uintptr_t)(i==KERVEC_INTR ? amd64_native_kcall :
                i==IPCVEC_INTR ? amd64_native_ipc : i==0xf4 ? test_gate : test_fault),0,
            (i==KERVEC_INTR || i==IPCVEC_INTR || i==0xf4) ? 3 : 0,0))
            panic("gate");
    if (minix_amd64_native_cpu_tables(&gdt,&tss,(uintptr_t)&tss,
            (uintptr_t)(stack+sizeof(stack)),ist) ||
        minix_amd64_native_table_pointer(&gdtr,(uintptr_t)&gdt,sizeof(gdt)) ||
        minix_amd64_native_table_pointer(&idtr,(uintptr_t)idt,sizeof(idt)) ||
        minix_amd64_activate_cpu_tables(&gdtr,&idtr))
        panic("tables");
}

void arch_init(void)
{
    struct desctableptr_s g,i;
    if (minix_amd64_read_cpu_tables(&g,&i)!=AMD64_NATIVE_TSS ||
        memcmp(&g,&gdtr,sizeof(g)) || memcmp(&i,&idtr,sizeof(i)))
        panic("table readback");
    direct_print("NATIVE: CPU TABLES OK\n");
}

static vir_bytes vm_initial_sp;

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
    direct_print("NATIVE: VM GETINFO ALLOCATOR VMCTL PT INIT SELF MAP IPC PRIVATE ROOT SERVICE ELF OK\n");
    direct_print("NATIVE: VM FIXTURE CPL3 AND KERNEL RETURN OK\n");
    for (int i=0;i<NR_BOOT_MODULES;i++) {
        struct proc *q=proc_addr(i);
        if (!q->p_seg.p_cr3 || q->p_seg.p_cr3==original ||
            (q->p_rts_flags&(RTS_VMINHIBIT|RTS_BOOTINHIBIT)) ||
            (q!=p && q!=rs && !RTS_ISSET(q,RTS_NO_PRIV|RTS_NO_QUANTUM)))
            panic("boot service state");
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
    test_launch(amd64_boot_resume());
}

void amd64_test_vm_ready(void)
{
    struct proc *p=proc_addr(VM_PROC_NR);
    for (int i=0;i<NR_BOOT_PROCS-NR_TASKS;++i)
        if (i!=VM_PROC_NR && !RTS_ISSET(proc_addr(i),RTS_BOOTINHIBIT|RTS_VMINHIBIT))
            panic("unexpected service release");
    phys_bytes pa;
    if (amd64_boot_pick()!=p || !proc_is_runnable(p) || p->p_nextready ||
        amd64_kernel_boot_prepare_vm(p)==OK ||
        minix_amd64_user_return_shape(p,&p->p_reg,p->p_endpoint)!=AMD64_USER_RETURN_OK ||
        !priv(p) || strncmp(p->p_name,"vm",3) || kinfo.vm_allocated_bytes<=0 ||
        p->p_reg.pc!=0x20000000 || p->p_reg.psw!=0x202 ||
        p->p_reg.cs!=AMD64_NATIVE_UCODE || p->p_reg.ss!=AMD64_NATIVE_UDATA ||
        !p->p_seg.p_cr3 || p->p_seg.p_cr3==original ||
        vm_lookup(p,p->p_reg.pc,&pa,NULL)!=OK ||
        vm_lookup(p,p->p_reg.sp,&pa,NULL)!=OK ||
        vm_lookup(p,p->p_reg.bx,&pa,NULL)!=OK ||
        vm_lookup(p,kinfo.user_sp,&pa,NULL)==OK)
        panic("VM process or mappings");
    direct_print("NATIVE: KMAIN VM READY\n");
    direct_print("NATIVE: FIRST RUNNABLE VM SELECTED\n");
    /* Single isolated dispatch from the real queue, no IRQ delivery. */
    vm_initial_sp=p->p_reg.sp;
    system_init();
    get_cpulocal_var(proc_ptr)=p;
    struct stackframe_s f=p->p_reg;
    f.psw=2;
    if (amd64_kernel_boot_switch_vm(1)!=OK || root()!=p->p_seg.p_cr3 ||
        amd64_kernel_boot_switch_vm(1)==OK)
        panic("VM switch");
    test_launch(&f);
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
void get_cpu_ticks(unsigned int cpu, uint64_t ticks[MINIX_CPUSTATES])
{ panic("unexpected CPU accounting request"); }
int arch_phys_map(int i, phys_bytes *a, phys_bytes *n, int *flags)
{ return ENOTSUP; }
int arch_phys_map_reply(int i, vir_bytes a) { return ENOTSUP; }
void util_stacktrace(void) { panic("kernel stack trace"); }
void proc_stacktrace(struct proc *p) { panic("process stack trace"); }
