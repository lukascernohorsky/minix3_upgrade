#include <lib.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <minix/param.h>
#include <minix/priv.h>
#include <minix/com.h>
#include "proto.h"
#include "glo.h"

extern void __minix_init(void);

int vm_check(void)
{
    vmctl_pdbr_t pdbr;
    int nodes,pages,largest;
    if (sys_getkinfo(&kernel_boot_info)!=OK ||
        kernel_boot_info.mmap_size<=0 ||
        !minix_amd64_services_valid(kernel_boot_info.module_list,
          kernel_boot_info.mods_with_kernel,kernel_boot_info.kern_mod,NR_BOOT_MODULES))
        return 1;
    vm_init_boot_tables();
    __minix_init();
    message probe={0};
    if (ipc_sendnb(RS_PROC_NR,&probe)!=ENOTREADY ||
        ipc_sendnb(ANY,&probe)!=EINVAL) return 10;
    if (!pt_writable(&vmproc[VM_PROC_NR],(vir_bytes)&kernel_boot_info) ||
        pt_checkrange(&vmproc[VM_PROC_NR].vm_pt,0x20000000,1,1)!=EACCES ||
        pt_checkrange(&vmproc[VM_PROC_NR].vm_pt,0x20000000,0x10001,0)!=EFAULT) return 5;
    memstats(&nodes,&pages,&largest);
    if (pages!=total_pages || !nodes || !largest) return 2;
    if (sys_vmctl_get_pdbr(SELF,&pdbr)!=OK || !pdbr ||
        pdbr!=vmproc[VM_PROC_NR].vm_pt.pt_tree.root.phys || (pdbr&4095)) return 3;
    if (sys_getinfo(GET_KINFO,&kernel_boot_info,1,NULL,0)!=E2BIG ||
        sys_getinfo(GET_HZ,(void *)0x20000000,0,NULL,0)!=EFAULT ||
        sys_getinfo(GET_HZ,(void *)(kernel_boot_info.user_sp-1),0,NULL,0)!=EFAULT)
        return 4;
    phys_bytes pa;
    volatile uint64_t *a=vm_allocpages(&pa,VMP_SLAB,2);
    if (!a || get_vm_self_pages()!=2 || a[0] || a[1023]) return 6;
    a[0]=42; a[1023]=43;
    if (a[0]!=42 || a[1023]!=43 || vm_mappages(pa,1) || vm_mappages(pdbr,1)) return 7;
    vm_freepages((vir_bytes)a,2);
    if (get_vm_self_pages() || vm_addrok((void *)a,0)) return 8;
    memstats(&nodes,&pages,&largest);
    if (pages!=total_pages) return 9;
    return 0;
}

/* Retry delays require a clock service which is not running yet. */
int tickdelay(clock_t ticks) { __builtin_trap(); }
void panic(const char *msg, ...) { __builtin_trap(); }
void __assert13(const char *file, int line, const char *fn, const char *expr)
{ __builtin_trap(); }
