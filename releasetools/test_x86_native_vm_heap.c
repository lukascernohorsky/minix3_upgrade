/* Host regression of the production native VM heap controller. The
 * physical allocator and kernel mapping syscall are separately exercised
 * by the native root tests; these doubles inject allocation/map failures
 * and use real host mapped pages to check zeroing and rollback. */
#define _SYSTEM 1
#include <minix/com.h>
#include <minix/syslib.h>
#include <errno.h>
#include <string.h>
#include "proto.h"
#include "glo.h"

struct vmproc vmproc[VMP_NR];
ixfer_kinfo_t kernel_boot_info;
extern int test_host_map(vir_bytes);
extern int test_host_unmap(vir_bytes);

#define NFRAMES 16
static unsigned char allocated[NFRAMES], mapped[NFRAMES];
static int alloc_left=-1, map_left=-1;
static int live;

#define CHECK(x) do { if (!(x)) return __LINE__; } while (0)

void
panic(const char *msg, ...)
{
    (void)msg;
    __builtin_trap();
}

phys_clicks
alloc_vm_self(int count)
{
    if (count!=1 || !alloc_left) return NO_MEM;
    if (alloc_left>0) alloc_left--;
    for (unsigned i=1;i<NFRAMES;i++) {
        if (allocated[i]) continue;
        allocated[i]=1;
        live++;
        return i;
    }
    return NO_MEM;
}

void
free_mem(phys_clicks frame, phys_clicks count)
{
    if (count!=1 || !frame || frame>=NFRAMES ||
        !allocated[frame] || mapped[frame]) __builtin_trap();
    allocated[frame]=0;
    live--;
}

int
_kernel_call(int op, message *m)
{
    phys_clicks frame=m->SVMCTL_PTROOT/VM_PAGE_SIZE;
    vir_bytes va=(vir_bytes)m->SVMCTL_PTROOT_V;
    if (op!=SYS_VMCTL || m->SVMCTL_WHO!=SELF || m->SVMCTL_VALUE!=1 ||
        va<VM_OWN_HEAPBASE || va>=VM_OWN_MMAPBASE ||
        va%VM_PAGE_SIZE || !frame || frame>=NFRAMES || !allocated[frame])
        __builtin_trap();
    if (m->SVMCTL_PARAM==VMCTL_AMD64_MAP_SELF) {
        if (mapped[frame]) __builtin_trap();
        if (!map_left) return EFAULT;
        if (map_left>0) map_left--;
        if (test_host_map(va)) __builtin_trap();
        mapped[frame]=1;
    } else if (m->SVMCTL_PARAM==VMCTL_AMD64_UNMAP_SELF) {
        if (!mapped[frame] || test_host_unmap(va)) __builtin_trap();
        mapped[frame]=0;
    } else __builtin_trap();
    return OK;
}

static int
zero_page(vir_bytes va)
{
    for (size_t i=0;i<VM_PAGE_SIZE;i++)
        if (((unsigned char *)va)[i]) return 0;
    return 1;
}

int
main(void)
{
    const vir_bytes base=VM_OWN_HEAPBASE, p=VM_PAGE_SIZE;
    kernel_boot_info.user_sp=kernel_boot_info.user_end=0x70000000;
    CHECK(vm_native_heap_brk(base+p)==EINVAL);
    vmproc[VM_PROC_NR].vm_pt.state=PT64_VM_KERNEL_OWNED;
    CHECK(vm_native_heap_brk(VM_OWN_HEAPSTART-1)==EINVAL);
    CHECK(vm_native_heap_brk(base+64*1024*1024+1)==ENOMEM);
    CHECK(vm_native_heap_brk(base+1)==OK);
    CHECK(live==1 && get_vm_self_pages()==1 && zero_page(base));
    ((unsigned char *)base)[0]=42;
    alloc_left=1;
    CHECK(vm_native_heap_brk(base+3*p)==ENOMEM);
    CHECK(live==1 && get_vm_self_pages()==1 && ((unsigned char *)base)[0]==42);
    alloc_left=-1; map_left=1;
    CHECK(vm_native_heap_brk(base+3*p)==EFAULT);
    CHECK(live==1 && get_vm_self_pages()==1 && ((unsigned char *)base)[0]==42);
    map_left=-1;
    CHECK(vm_native_heap_brk(base+2*p+1)==OK);
    CHECK(live==3 && get_vm_self_pages()==3 && zero_page(base+p) && zero_page(base+2*p));
    CHECK(vm_native_heap_brk(base+1)==OK);
    CHECK(live==1 && get_vm_self_pages()==1 && ((unsigned char *)base)[0]==42);
    CHECK(vm_native_heap_brk(VM_OWN_HEAPSTART)==OK);
    CHECK(live==0 && get_vm_self_pages()==0);
    CHECK(vm_native_heap_brk(base+1)==OK && zero_page(base));
    CHECK(vm_native_heap_brk(VM_OWN_HEAPSTART)==OK && live==0);
    return 0;
}
