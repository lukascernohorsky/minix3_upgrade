/* BSP-only setup before enabling IRQ delivery. Keep RSP0 and the emergency
 * stacks in the pinned kernel RW/NX segment shared by every boot root. */
#include "kernel/kernel.h"
#include "native_boot_vm.h"
#include "native_cpu_tables.h"
#include "direct_utils.h"
#include <minix/ipcconst.h>
#include <string.h>

static _Alignas(16) struct amd64_native_gdt gdt;
static _Alignas(16) struct amd64_native_tss tss;
static _Alignas(16) struct gatedesc_s idt[AMD64_NATIVE_IDT_ENTRIES];
static _Alignas(16) unsigned char ring0[32768], emergency[3][16384];
static struct desctableptr_s gdtr, idtr;
static uint64_t boot_root;
extern void amd64_boot_fault(void), amd64_native_irq0(void);
extern void amd64_native_irq3(void), amd64_native_irq4(void);
extern void (*const amd64_native_exception_table[32])(void);
#ifdef MINIX_AMD64_VM_BOOT_TEST
extern void test_gate(void);
extern void amd64_test_tables(uint64_t);
#endif

/* Interrupt/trap entry normalized by native_kcall.S. Only consume
 * architecturally supplied words. Do not walk a potentially damaged
 * stack or fetch data at the fault address. */
struct native_exception_frame {
    uint64_t vector, error, pc, cs, flags;
};

static void
fault_hex(uint64_t v)
{
    static const char digits[]="0123456789abcdef";
    direct_print("0x");
    for (int i=60;i>=0;i-=4) direct_print_char(digits[(v>>i)&15]);
}

void
amd64_native_exception_panic(const struct native_exception_frame *f)
{
    direct_print("NATIVE: CPU EXCEPTION vector=");
    fault_hex(f->vector);
    direct_print(" error=");
    fault_hex(f->error);
    direct_print(" pc=");
    fault_hex(f->pc);
    direct_print(" cs=");
    fault_hex(f->cs);
    if (f->vector==14) {
        uint64_t cr2;
        __asm__ volatile("mov %%cr2,%0":"=r"(cr2));
        direct_print(" address=");
        fault_hex(cr2);
    }
    const struct proc *current=get_cpulocal_var(proc_ptr);
    for (int i=0;i<NR_BOOT_MODULES;i++) {
        if (current!=proc_addr(i)) continue;
        direct_print(" boot-slot=");
        fault_hex((unsigned)i);
        break;
    }
    direct_print("\n");
    panic("CPU exception");
}

void
read_tsc_64(uint64_t *v)
{
    unsigned lo,hi;
    __asm__ volatile("lfence; rdtsc":"=a"(lo),"=d"(hi));
    *v=((uint64_t)hi<<32)|lo;
}

void
cpu_identify(void)
{
    unsigned a,b,c,d, family, model;
    __asm__ volatile("cpuid":"=a"(a),"=b"(b),"=c"(c),"=d"(d):"0"(0),"2"(0));
    if (a<1) panic("native CPUID leaf 1 unavailable");
    /* MINIX machine information ABI vendor values. */
    cpu_info[0].vendor=(b==0x756e6547 && d==0x49656e69 && c==0x6c65746e) ? 0 :
        (b==0x68747541 && d==0x69746e65 && c==0x444d4163) ? 2 : 0xff;
    __asm__ volatile("cpuid":"=a"(a),"=b"(b),"=c"(c),"=d"(d):"0"(1),"2"(0));
    family=(a>>8)&15;
    model=(a>>4)&15;
    if (family==6 || family==15) model|=((a>>16)&15)<<4;
    if (family==15) family+=(a>>20)&255;
    cpu_info[0].family=family>255 ? 255 : family;
    cpu_info[0].model=model;
    cpu_info[0].stepping=a&15;
    cpu_info[0].flags[0]=c;
    cpu_info[0].flags[1]=d;
}

static uint64_t
current_root(void)
{
    uint64_t root,flags;
    __asm__ volatile("pushfq; popq %0; mov %%cr3,%1":
        "=r"(flags),"=r"(root)::"memory");
    if (!root || (flags&0x200)) panic("unexpected early CPU state");
    return root;
}

void
prot_init(void)
{
    uint64_t ist[AMD64_NATIVE_IST_ENTRIES]={0};
    if (boot_root) panic("repeated BSP initialization");
    boot_root=current_root();
    for (unsigned i=0;i<__arraycount(emergency);i++)
        ist[i]=(uintptr_t)(emergency[i]+sizeof(emergency[i]));
    for (unsigned i=0;i<__arraycount(idt);i++) {
        void (*entry)(void)=i<32 ? amd64_native_exception_table[i] : amd64_boot_fault;
        /* Double fault, NMI and machine check have independent stacks. */
        unsigned index=i==8 ? 1 : i==2 ? 2 : i==18 ? 3 : 0;
        if (i==AMD64_PIC_VECTOR) entry=amd64_native_irq0;
        if (i==AMD64_PIC_VECTOR+3) entry=amd64_native_irq3;
        if (i==AMD64_PIC_VECTOR+4) entry=amd64_native_irq4;
        if (i==KERVEC_INTR) entry=amd64_native_kcall;
        if (i==IPCVEC_INTR) entry=amd64_native_ipc;
#ifdef MINIX_AMD64_VM_BOOT_TEST
        if (i==0xf4) entry=test_gate;
#endif
        if (minix_amd64_native_interrupt_gate(&idt[i],(uintptr_t)entry,
            index,(i<32 || entry==amd64_boot_fault || entry==amd64_native_irq0 ||
                entry==amd64_native_irq3 || entry==amd64_native_irq4) ? 0 : 3,0))
            panic("native IDT construction");
    }
    if (minix_amd64_native_cpu_tables(&gdt,&tss,(uintptr_t)&tss,
            (uintptr_t)(ring0+sizeof(ring0)),ist) ||
        minix_amd64_native_table_pointer(&gdtr,(uintptr_t)&gdt,sizeof(gdt)) ||
        minix_amd64_native_table_pointer(&idtr,(uintptr_t)idt,sizeof(idt)) ||
        minix_amd64_activate_cpu_tables(&gdtr,&idtr))
        panic("native descriptor activation");
}

void
arch_init(void)
{
    struct desctableptr_s g,i;
    if (current_root()!=boot_root ||
        minix_amd64_read_cpu_tables(&g,&i)!=AMD64_NATIVE_TSS ||
        memcmp(&g,&gdtr,sizeof(g)) || memcmp(&i,&idtr,sizeof(i)))
        panic("native descriptor readback");
#ifdef MINIX_AMD64_VM_BOOT_TEST
    amd64_test_tables(boot_root);
#endif
}

void
arch_post_init(void)
{
    /* Validate bootstrap publication before the scheduler can run. */
    if (current_root()!=boot_root) panic("changed BSP root");
    for (int i=0;i<NR_BOOT_MODULES;i++) {
        struct proc *p=proc_addr(i);
        if (!proc_ptr_ok(p) || p->p_nr!=i || isemptyp(p) ||
            !RTS_ISSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT|RTS_PROC_STOP) ||
            (p->p_seg.p_cr3!=0)!=(i==VM_PROC_NR) || p->p_seg.p_cr3==boot_root)
            panic("unexpected native boot slot");
    }
}

/* Only walk frames within the known supervisor interrupt stacks. In
 * the loader's initial stack, report the immediate return PC only. */
void
util_stacktrace(void)
{
    uintptr_t fp=(uintptr_t)__builtin_frame_address(0), low=0, high=0;
    uintptr_t ret=(uintptr_t)__builtin_return_address(0);
    printf("kernel trace: 0x%lx",(unsigned long)ret);
    if (fp>=(uintptr_t)ring0 && fp<(uintptr_t)(ring0+sizeof(ring0))) {
        low=(uintptr_t)ring0;
        high=low+sizeof(ring0);
    }
    for (unsigned i=0;i<__arraycount(emergency);++i) {
        uintptr_t start=(uintptr_t)emergency[i];
        if (fp>=start && fp<start+sizeof(emergency[i])) {
            low=start;
            high=start+sizeof(emergency[i]);
        }
    }
    for (unsigned i=0;high && i<16;++i) {
        if (fp<low || fp>high-2*sizeof(uintptr_t) ||
            fp&(sizeof(uintptr_t)-1)) break;
        const uintptr_t *frame=(const uintptr_t *)fp;
        uintptr_t next=frame[0], pc=frame[1];
        if (i && pc) printf(" 0x%lx",(unsigned long)pc);
        if (next<=fp) break;
        fp=next;
    }
    printf("\n");
}
