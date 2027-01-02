#include <lib.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <minix/param.h>
#include <minix/priv.h>
#include <minix/com.h>
#include "proto.h"
#include "glo.h"
#include "pt64_vm_boot_image.h"

extern void __minix_init(void);
extern struct minix_kerninfo *_minix_kerninfo;

/* The independent boot-only VM executable has no filesystem or file
 * regions. The real pt_writemap() compares these memory-type identities
 * even when its cache paths are unreachable here. Provide distinct
 * fixture identities, with no callbacks or backing memory; production
 * VM links the real types from mem_cache.c and mem_file.c instead. */
#if !defined(MINIX_AMD64_VM_BOOT_FIXTURE)
#error This VM fixture must not be used as the production VM
#endif
mem_type_t mem_type_cache = { .name = "unavailable fixture cache" };
mem_type_t mem_type_mappedfile = { .name = "unavailable fixture file" };
mem_type_t mem_type_anon = { .name = "unavailable fixture anonymous region" };

/* The independent boot fixture has no file cache. A lookup can never
 * supply backing data or satisfy the real native publication check. */
struct cached_page *find_cached_page_byino(dev_t dev, ino_t ino,
    u64_t offset, int touchlru)
{
    (void)dev; (void)ino; (void)offset; (void)touchlru;
    return NULL;
}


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
    /* Execute the real libc retrieval from CPL3, then read the live
     * kernel clock directly across two PIT ticks. */
    if (!_minix_kerninfo || _minix_kerninfo->kerninfo_magic!=KERNINFO_MAGIC ||
        _minix_kerninfo->ki_flags!=MINIX_KIF_USERINFO ||
        !_minix_kerninfo->kuserinfo || !_minix_kerninfo->kclockinfo ||
        _minix_kerninfo->kuserinfo->kui_user_sp!=kernel_boot_info.user_sp ||
        (vir_bytes)_minix_kerninfo<kernel_boot_info.user_end+4096 ||
        (vir_bytes)_minix_kerninfo>=kernel_boot_info.user_end+8192)
        return 28;
    clock_t start,now,user;
    const clock_t public_start=_minix_kerninfo->kclockinfo->uptime;
    if (sys_times(SELF,NULL,NULL,&start,NULL)!=OK) return 23;
    for (unsigned attempt=0;;attempt++) {
        if (attempt==100000 || sys_times(SELF,&user,NULL,&now,NULL)!=OK)
            return 24;
        if (now-start>=2 && user>=2) break;
        for (unsigned j=0;j<64;j++) __asm__ volatile ("pause");
    }
    if (_minix_kerninfo->kclockinfo->uptime-public_start<2 ||
        sys_getinfo(GET_HZ,(void *)_minix_kerninfo,0,NULL,0)!=EFAULT)
        return 29;
    message probe={0};
    /* No admitted RS root exists yet. The native boot guard must refuse
     * even nonblocking IPC; do not bypass it just to reach mini_send. */
    if (ipc_sendnb(RS_PROC_NR,&probe)!=ENOTSUP) return 10;
    if (ipc_sendnb(ANY,&probe)!=EINVAL) return 30;
    if (!pt_writable(&vmproc[VM_PROC_NR],(vir_bytes)&kernel_boot_info) ||
        pt_checkrange(&vmproc[VM_PROC_NR].vm_pt,0x20000000,1,1)!=EACCES ||
        pt_checkrange(&vmproc[VM_PROC_NR].vm_pt,0x20000000,0x10001,0)!=EFAULT) return 5;
    memstats(&nodes,&pages,&largest);
    if (pages!=total_pages || !nodes || !largest) return 2;
    if (sys_vmctl_get_pdbr(SELF,&pdbr)!=OK || !pdbr ||
        pdbr!=vmproc[VM_PROC_NR].vm_pt.pt_tree.root.phys || (pdbr&4095)) return 3;
    if (pt_bind(&vmproc[VM_PROC_NR].vm_pt,&vmproc[VM_PROC_NR])!=OK) return 25;
    if (sys_vmctl(SELF,VMCTL_FLUSHTLB,0)!=OK ||
        sys_vmctl(SELF,VMCTL_FLUSHTLB,1)!=EINVAL)
        return 32;
    if (sys_getinfo(GET_KINFO,&kernel_boot_info,1,NULL,0)!=E2BIG ||
        sys_getinfo(GET_HZ,(void *)0x20000000,0,NULL,0)!=EFAULT ||
        sys_getinfo(GET_HZ,(void *)(kernel_boot_info.user_sp-1),0,NULL,0)!=EFAULT)
        return 4;
    phys_bytes pa;
    volatile uint64_t *a=vm_allocpages(&pa,VMP_SLAB,2);
    if (!a || get_vm_self_pages()!=2 || a[0] || a[1023]) return 6;
    a[0]=42; a[1023]=43;
    if (a[0]!=42 || a[1023]!=43 || vm_mappages(pa,1) || vm_mappages(pdbr,1)) return 7;
    struct vmproc *rs=vm_init_boot_proc(RS_PROC_NR);
    if (rs!=&vmproc[RS_PROC_NR] || rs->vm_boot->proc_nr!=RS_PROC_NR ||
        rs->vm_boot->proc_name[0]!='r' || rs->vm_boot->proc_name[1]!='s')
        return 16;
    pt_t *pt=&rs->vm_pt;
    vir_bytes base=0x3ff000; /* cross a page-table boundary */
    u32_t rw=PTF_PRESENT|PTF_USER|PTF_WRITE;
    if (pt_new(pt)!=OK || pt_new(pt)!=EBUSY) return 11;
    if (pt_bind(pt,rs)!=ENOTSUP) return 26;
    pt_assert(pt);
    if (pt_writemap(rs,pt,base,pt->pt_tree.root.phys,4096,rw,0)!=EINVAL ||
        pt_writemap(rs,pt,base,pa,8192,rw|PTF_EXEC,0)!=EINVAL ||
        pt_writemap(rs,pt,base,pa,8192,rw,0)!=OK ||
        pt_writemap(rs,pt,base,pa,8192,rw,WMF_VERIFY)!=OK ||
        pt_checkrange(pt,base+4095,2,1)!=OK ||
        pt_writemap(rs,pt,base,MAP_NONE,8192,0,WMF_OVERWRITE)!=OK ||
        pt_checkrange(pt,base,1,0)!=EFAULT) return 12;
    static struct pt64_vm_boot_page loaded[128];
    struct pt64_vm_boot_service service;
    if (sys_physcopy(NONE,rs->vm_boot->start_addr+rs->vm_boot->len-1,
            SELF,(vir_bytes)&service,2,0)!=EPERM ||
        sys_physcopy(NONE,pdbr,SELF,(vir_bytes)&service,8,0)!=EPERM) return 13;
    int result=pt_prepare_service(rs,loaded,__arraycount(loaded),&service);
    if (result!=OK) return 0x10000 | (result&65535);
    if (service.image.pc!=0x20000000 || service.image.page_count!=19+64 ||
        pt_checkrange(pt,service.image.pc,1,1)!=EACCES ||
        !pt_writable(rs,service.sp) || !pt_writable(rs,service.ps_strings) ||
        !rs->vm_boot_heap_floor || rs->vm_boot_heap_brk!=rs->vm_boot_heap_floor ||
        !pt_writable(rs,rs->vm_boot_heap_floor) ||
        !pt_writable(rs,rs->vm_boot_heap_limit-1) ||
        pt_writable(rs,rs->vm_boot_heap_limit))
        return 14;
    if (sys_vmctl(RS_PROC_NR,VMCTL_BOOTINHIBIT_CLEAR,0)!=ENOTSUP) return 17;
    struct pt64_vm_boot_service bad=service;
    bad.image.pc=bad.sp;
    if (pt_bind_boot(rs,loaded,&bad)!=EACCES ||
        sys_vmctl_get_pdbr(RS_PROC_NR,&pdbr)!=OK || pdbr) return 18;
    for (size_t i=0;i<service.image.page_count;i++) {
        struct vm_pt64_mapping old;
        if (vm_pt64_unmap(&pt->pt_tree,loaded[i].va,&old)!=VM_PT64_OK ||
            old.phys!=loaded[i].phys) return 15;
        free_mem(old.phys/VM_PAGE_SIZE,1);
    }
    pt_free(pt);
    vm_freepages((vir_bytes)a,2);
    if (get_vm_self_pages() || vm_addrok((void *)a,0)) return 8;
    memstats(&nodes,&pages,&largest);
    if (pages!=total_pages) return 9;
    clear_proc(rs);
    vm_start_boot_services();
    /* The admitted RS is now a valid IPC target, but the fixture has
     * not received (it must first send a request to VM). Check the
     * actual common nonblocking send result after root admission. */
    if (ipc_sendnb(RS_PROC_NR,&probe)!=ENOTREADY) return 31;
    struct vm_pt64_mapping code;
    if (vm_pt64_lookup(&pt->pt_tree,service.image.pc,&code)!=VM_PT64_OK ||
        vm_mappages(code.phys,1) ||
        sys_vmctl(RS_PROC_NR,VMCTL_BOOTINHIBIT_CLEAR,0)!=ENOTSUP ||
        sys_physcopy(NONE,rs->vm_boot->start_addr,SELF,(vir_bytes)&service,8,0)!=EPERM)
        return 19;
    for (int i=0;i<NR_BOOT_MODULES;i++) {
        if (i==VM_PROC_NR) continue;
        struct vmproc *vmp=&vmproc[i];
        if (vmp->vm_endpoint!=i || sys_vmctl_get_pdbr(i,&pdbr)!=OK || !pdbr ||
            pdbr==vmp->vm_pt.pt_tree.root.phys) return 20;
        if (pt_bind(&vmp->vm_pt,vmp)!=OK) return 27;
    }
    int status=0;
    if (ipc_receive(ANY,&probe,&status)!=OK ||
        IPC_STATUS_CALL(status)!=SENDREC || probe.m_source!=RS_PROC_NR ||
        probe.m_type!=0x5253) return 21;
    probe.m_type=0x564d;
    if (ipc_sendnb(RS_PROC_NR,&probe)!=OK) return 22;
    return 0;
}

/* Retry delays require a clock service which is not running yet. */
int tickdelay(clock_t ticks) { __builtin_trap(); }
void panic(const char *msg, ...)
{
    __asm__ volatile ("int $0xf4" :: "a"(0x20000) : "memory");
    __builtin_trap();
}
void __assert13(const char *file, int line, const char *fn, const char *expr)
{ __builtin_trap(); }
