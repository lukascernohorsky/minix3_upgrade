#include <lib.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <minix/param.h>
#include <minix/priv.h>
#include <minix/com.h>
#include "proto.h"
#include "glo.h"

struct minix_ipcvecs _minix_ipcvecs = { .do_kernel_call=_do_kernel_call_intr };
kinfo_t kernel_boot_info;
int total_pages;
static struct memory chunks[NR_MEMS];

int vm_check(void)
{
    vmctl_pdbr_t pdbr;
    int nodes,pages,largest;
    if (sys_getkinfo(&kernel_boot_info)!=OK ||
        kernel_boot_info.mmap_size<=0 ||
        !minix_amd64_services_valid(kernel_boot_info.module_list,
          kernel_boot_info.mods_with_kernel,kernel_boot_info.kern_mod,NR_BOOT_MODULES))
        return 1;
    get_mem_chunks(chunks);
    mem_init(chunks);
    memstats(&nodes,&pages,&largest);
    if (pages!=total_pages || !nodes || !largest) return 2;
    if (sys_vmctl_get_pdbr(SELF,&pdbr)!=OK || !pdbr || (pdbr&4095)) return 3;
    if (sys_getinfo(GET_KINFO,&kernel_boot_info,1,NULL,0)!=E2BIG ||
        sys_getinfo(GET_HZ,(void *)0x20000000,0,NULL,0)!=EFAULT ||
        sys_getinfo(GET_HZ,(void *)(kernel_boot_info.user_sp-1),0,NULL,0)!=EFAULT)
        return 4;
    return 0;
}

/* Retry delays require a clock service which is not running yet. */
int tickdelay(clock_t ticks) { __builtin_trap(); }
void panic(const char *msg, ...) { __builtin_trap(); }
