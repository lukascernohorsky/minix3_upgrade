#include "kernel/kernel.h"
#include "native_boot_vm.h"
#include "bootstrap_paging.h"
#include <sys/exec.h>
#include <machine/elf.h>
#include <string.h>

#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
#define P AMD64_BOOTSTRAP_PAGE_SIZE
#define OLD_BASE UINT64_C(0x100000000)
#define NEW_BASE UINT64_C(0x2000000)
#define MOD_BASE UINT64_C(0x3000000)
#define TABLES 16u
#define PAYLOAD 32u
#define TOTAL (TABLES+PAYLOAD)
#define OLDT 64u
#define KTEXT UINT64_C(0xffff800000001000)
#define UTEXT UINT64_C(0x400000)
#define UDATA UINT64_C(0x402000)
#define STOP UINT64_C(0x800000)
#define PUBLIC_PHYS UINT64_C(0x802000)
extern char usermapped_nonglo_start[], usermapped_end[];
static _Alignas(4096) uint64_t old_tables[OLDT][512];
static unsigned char old_used[OLDT];
static _Alignas(4096) unsigned char reserve[TOTAL][4096];
static _Alignas(4096) unsigned char module_file[3*4096];
static struct pt64_vm_arena active;
static struct amd64_boot_vm_workspace workspace;
static struct amd64_boot_vm boot;
static struct proc target;
/* The production VFS mapping entry uses the kernel process table.
 * Supply its real ABI storage in this isolated host fixture; do not
 * activate the unrelated VFS slot during first-VM admission tests. */
struct proc proc[NR_TASKS + NR_PROCS];
static struct boot_image ip;
vir_bytes minix_kerninfo_user;
int kernel_may_alloc;
__typeof__(__cpu_local_vars) __cpu_local_vars;
static unsigned switch_calls, failure_call;
int __wrap_minix_amd64_cr3_switch(const struct amd64_native_cr3_request *);
int
__wrap_minix_amd64_cr3_switch(const struct amd64_native_cr3_request *req)
{
    if (req->previous!=OLD_BASE || req->next!=OLD_BASE ||
        req->arena_base!=OLD_BASE || req->arena_end!=OLD_BASE+OLDT*P)
        return AMD64_NATIVE_CR3_INVALID;
    if (++switch_calls==failure_call) return AMD64_NATIVE_CR3_MODE;
    return AMD64_NATIVE_CR3_OK;
}
void panic(const char *fmt, ...) { (void)fmt; __builtin_trap(); }
void __assert13(const char *file, int line, const char *func, const char *expr);
void __assert13(const char *file, int line, const char *func, const char *expr)
{ (void)file; (void)line; (void)func; (void)expr; __builtin_trap(); }
static const struct amd64_kernel_root_span supervisor[]={
    {KTEXT,UINT64_C(0x800000),P,AMD64_ROOT_EXEC},
    {KTEXT+P,UINT64_C(0x801000),P,AMD64_ROOT_WRITE},
    {(uintptr_t)usermapped_nonglo_start,PUBLIC_PHYS,P,AMD64_ROOT_WRITE}
};

static int
fresh_boot(void)
{
    /* A fresh isolated simulated boot, never a production release/reuse
     * of a failed reservation. Actual table and boot allocators run. */
    memset(&active,0,sizeof active);
    memset(&workspace,0,sizeof workspace);
    memset(&boot,0,sizeof boot);
    memset(&kinfo,0,sizeof kinfo);
    memset(&minix_kerninfo,0,sizeof minix_kerninfo);
    memset(&kclockinfo,0,sizeof kclockinfo);
    kclockinfo.hz=60;
    minix_kerninfo_user=0;
    memset(&target,0,sizeof target);
    memset(&ip,0,sizeof ip);
    memset(module_file,0,sizeof module_file);
    switch_calls=failure_call=0;
    kernel_may_alloc=1;
    target.p_nr=VM_PROC_NR; target.p_magic=PMAGIC; target.p_endpoint=VM_PROC_NR;
    target.p_rts_flags=RTS_BOOTINHIBIT|RTS_VMINHIBIT|RTS_PROC_STOP;
    arch_proc_reset(&target);
    ip.proc_nr=VM_PROC_NR; ip.endpoint=VM_PROC_NR;
    ip.start_addr=MOD_BASE; ip.len=sizeof module_file; strcpy(ip.proc_name,"vm");
    kinfo.mods_with_kernel=2; kinfo.kern_mod=0;
    kinfo.module_list[0]=(struct minix_amd64_boot_module){UINT64_C(0x100000),UINT64_C(0x101000)};
    kinfo.module_list[1]=(struct minix_amd64_boot_module){MOD_BASE,MOD_BASE+sizeof module_file};
    kinfo.mmap_size=1;
    kinfo.memmap[0]=(struct minix_amd64_boot_memory){NEW_BASE-2*P,(TOTAL+4)*P};
    kinfo.mem_high_phys=NEW_BASE+(TOTAL+2)*P;
    kinfo.user_sp=STOP; kinfo.user_end=STOP;
    kinfo.kernel_allocated_bytes_dynamic=(int)P;
    if (pt64_vm_arena_create(&active,OLD_BASE,48,old_tables[0],OLDT,old_used,OLDT)!=OK) return 1;
    for (size_t i=0;i<TOTAL;++i)
        if (vm_pt64_map(&active.pt.pt_tree,(uintptr_t)reserve[i],NEW_BASE+i*P,VM_PT64_WRITE)!=VM_PT64_OK) return 2;
    for (size_t i=0;i<sizeof module_file/P;++i)
        if (vm_pt64_map(&active.pt.pt_tree,(uintptr_t)module_file+i*P,MOD_BASE+i*P,0)!=VM_PT64_OK) return 3;
    if (vm_pt64_map(&active.pt.pt_tree,KTEXT,supervisor[0].phys,VM_PT64_EXEC)!=VM_PT64_OK ||
        vm_pt64_map(&active.pt.pt_tree,KTEXT+P,supervisor[1].phys,VM_PT64_WRITE)!=VM_PT64_OK ||
        vm_pt64_map(&active.pt.pt_tree,supervisor[2].va,PUBLIC_PHYS,VM_PT64_WRITE)!=VM_PT64_OK) return 4;
    boot.current=(struct amd64_kernel_root){OLD_BASE,old_tables[0],OLDT,48};
    boot.base=NEW_BASE; boot.alias=reserve[0]; boot.table_pages=TABLES; boot.payload_pages=PAYLOAD;
    boot.module_phys=MOD_BASE; boot.module_bytes=sizeof module_file; boot.module_alias=module_file;
    boot.supervisor=supervisor; boot.supervisor_count=__arraycount(supervisor); boot.work=&workspace;
    Elf_Ehdr *eh=(void *)module_file;
    Elf_Phdr *ph=(void *)(module_file+sizeof *eh);
    memcpy(eh->e_ident,ELFMAG,SELFMAG); eh->e_ident[EI_CLASS]=ELF_TARG_CLASS;
    eh->e_ident[EI_DATA]=ELF_TARG_DATA; eh->e_ident[EI_VERSION]=EV_CURRENT;
    eh->e_machine=ELF_TARG_MACH; eh->e_type=ET_EXEC; eh->e_version=EV_CURRENT;
    eh->e_phentsize=sizeof(*ph); eh->e_phoff=sizeof(*eh); eh->e_phnum=2;
    eh->e_entry=UTEXT+4;
    ph[0].p_type=PT_LOAD; ph[0].p_flags=PF_R|PF_X;
    ph[0].p_vaddr=UTEXT; ph[0].p_offset=P; ph[0].p_filesz=32; ph[0].p_memsz=P; ph[0].p_align=P;
    ph[1].p_type=PT_LOAD; ph[1].p_flags=PF_R|PF_W;
    ph[1].p_vaddr=UDATA; ph[1].p_offset=2*P; ph[1].p_filesz=64; ph[1].p_memsz=2*P; ph[1].p_align=P;
    memset(module_file+P,0x5a,32); memset(module_file+2*P,0x7b,64);
    return 0;
}
static int
reserved_map(void)
{
    return kinfo.mmap_size==2 && kinfo.memmap[0].mm_base_addr==NEW_BASE-2*P &&
        kinfo.memmap[0].mm_length==2*P && kinfo.memmap[1].mm_base_addr==NEW_BASE+TOTAL*P &&
        kinfo.memmap[1].mm_length==2*P && kinfo.mem_high_phys==NEW_BASE+(TOTAL+2)*P &&
        kinfo.vm_allocated_bytes==(int)(TOTAL*P) &&
        kinfo.kernel_allocated_bytes_dynamic==(int)((TOTAL+1)*P);
}
int main(void);
int
main(void)
{
    CHECK(fresh_boot()==0);
    struct vm_pt64_mapping old;
    CHECK(vm_pt64_map(&active.pt.pt_tree,UINT64_C(0x900000),NEW_BASE+TABLES*P,VM_PT64_WRITE)==VM_PT64_OK);
    CHECK(amd64_kernel_boot_load_vm(&boot,&kinfo,&ip,&target)==EFAULT &&
        boot.state==AMD64_BOOT_VM_NEW && kinfo.mmap_size==1 && switch_calls==1);
    CHECK(vm_pt64_unmap(&active.pt.pt_tree,UINT64_C(0x900000),&old)==VM_PT64_OK);
    CHECK(vm_pt64_protect(&active.pt.pt_tree,KTEXT,VM_PT64_WRITE)==VM_PT64_OK);
    CHECK(amd64_kernel_boot_load_vm(&boot,&kinfo,&ip,&target)==EFAULT &&
        boot.state==AMD64_BOOT_VM_NEW && kinfo.mmap_size==1);
    CHECK(vm_pt64_protect(&active.pt.pt_tree,KTEXT,VM_PT64_EXEC)==VM_PT64_OK);
    struct minix_amd64_boot_module saved=kinfo.module_list[0];
    kinfo.module_list[0]=(struct minix_amd64_boot_module){NEW_BASE,NEW_BASE+P};
    CHECK(amd64_kernel_boot_load_vm(&boot,&kinfo,&ip,&target)==EINVAL &&
        boot.state==AMD64_BOOT_VM_NEW && !kinfo.vm_allocated_bytes);
    kinfo.module_list[0]=saved;
    switch_calls=0;
    failure_call=1;
    CHECK(amd64_kernel_boot_load_vm(&boot,&kinfo,&ip,&target)==EBUSY &&
        boot.state==AMD64_BOOT_VM_NEW && kinfo.mmap_size==1 && !target.p_seg.p_cr3);
    switch_calls=0; failure_call=0;
    kinfo.memmap[0].mm_length=2*P;
    CHECK(amd64_kernel_boot_load_vm(&boot,&kinfo,&ip,&target)==EINVAL &&
        boot.state==AMD64_BOOT_VM_NEW && !kinfo.vm_allocated_bytes);
    CHECK(fresh_boot()==0);
    failure_call=5; /* second payload alias's post-detach flush fails */
    CHECK(amd64_kernel_boot_load_vm(&boot,&kinfo,&ip,&target)==EIO &&
        boot.state==AMD64_BOOT_VM_FAILED && reserved_map() && !target.p_seg.p_cr3 &&
        boot.writable==NEW_BASE+(TABLES+1)*P && boot.next_payload==2);
    CHECK(vm_pt64_lookup(&active.pt.pt_tree,(uintptr_t)reserve[TABLES],&old)==VM_PT64_MISSING);
    CHECK(vm_pt64_lookup(&active.pt.pt_tree,(uintptr_t)reserve[TABLES+1],&old)==VM_PT64_OK &&
        old.phys==boot.writable);
    CHECK(vm_pt64_lookup(&workspace.arena.pt.pt_tree,UTEXT,&old)==VM_PT64_MISSING);
    CHECK(amd64_kernel_boot_load_vm(&boot,&kinfo,&ip,&target)==EINVAL && reserved_map());
    CHECK(fresh_boot()==0);
    CHECK(amd64_kernel_boot_vm_configure(&boot)==OK);
    CHECK(amd64_kernel_boot_switch_vm(1)==EINVAL);
    arch_boot_proc(&ip,&target);
    CHECK(boot.state==AMD64_BOOT_VM_READY && reserved_map() &&
        target.p_seg.p_cr3==NEW_BASE && target.p_seg.p_cr3_pages==TABLES &&
        target.p_reg.pc==UTEXT+4 && !boot.writable &&
        RTS_ISSET(&target,RTS_BOOTINHIBIT|RTS_VMINHIBIT|RTS_PROC_STOP) &&
        boot.next_payload==19 && switch_calls==1+2*boot.next_payload);
    /* The future native VM transfer consumes logical leaves, not table
     * frames. Exercise the actual kernel walker on the fully built,
     * inactive VM root, including its supervisor mappings. */
    const struct amd64_kernel_root full={target.p_seg.p_cr3,
        target.p_seg.p_cr3_v,target.p_seg.p_cr3_pages,target.p_seg.p_cr3_phys_bits};
    static unsigned char snapshot_seen[TABLES];
    static struct amd64_kernel_user_leaf snapshot[32];
    size_t snapshot_count=0;
    CHECK(amd64_kernel_snapshot_user(&full,snapshot_seen,sizeof(snapshot_seen),
        snapshot,__arraycount(snapshot),&snapshot_count)==OK &&
        snapshot_count==boot.next_payload+1);
    CHECK(snapshot[snapshot_count-1].va==STOP+P &&
        snapshot[snapshot_count-1].phys==PUBLIC_PHYS &&
        snapshot[snapshot_count-1].prot==AMD64_ROOT_USER);
    for (size_t i=0;i<snapshot_count;++i) {
        CHECK(snapshot[i].va<AMD64_BOOTSTRAP_LOW_END &&
            (snapshot[i].prot&AMD64_ROOT_USER) && (!i || snapshot[i-1].va<snapshot[i].va));
        CHECK(vm_pt64_lookup(&workspace.arena.pt.pt_tree,snapshot[i].va,&old)==VM_PT64_OK &&
            old.phys==snapshot[i].phys && old.prot==snapshot[i].prot);
    }
    const struct amd64_kernel_user_leaf first=snapshot[0];
    snapshot_count=77;
    CHECK(amd64_kernel_snapshot_user(&full,snapshot_seen,sizeof(snapshot_seen),
        snapshot,1,&snapshot_count)==ENOMEM && snapshot_count==77 &&
        snapshot[0].va==first.va && snapshot[0].phys==first.phys && snapshot[0].prot==first.prot);
    phys_bytes phys;
    uint64_t entry;
    CHECK(vm_pt64_lookup(&workspace.arena.pt.pt_tree,KTEXT,&old)==VM_PT64_OK &&
        old.phys==supervisor[0].phys && old.prot==VM_PT64_EXEC);
    CHECK(vm_pt64_lookup(&workspace.arena.pt.pt_tree,KTEXT+P,&old)==VM_PT64_OK &&
        old.phys==supervisor[1].phys && old.prot==VM_PT64_WRITE);
    CHECK(vm_lookup(&target,KTEXT,&phys,&entry)==EFAULT &&
        vm_pt64_lookup(&workspace.arena.pt.pt_tree,(uintptr_t)reserve[0],&old)==VM_PT64_MISSING);
    CHECK(vm_lookup(&target,STOP+P,&phys,&entry)==OK && phys==PUBLIC_PHYS &&
        (entry&AMD64_BOOTSTRAP_PTE_NX) && !(entry&AMD64_BOOTSTRAP_PTE_WRITE));
    CHECK(vm_lookup(&target,STOP,&phys,&entry)==EFAULT &&
        vm_lookup(&target,STOP+2*P,&phys,&entry)==EFAULT);
    CHECK(vm_lookup(&target,UTEXT,&phys,&entry)==OK && phys==NEW_BASE+TABLES*P &&
        !(entry&AMD64_BOOTSTRAP_PTE_NX));
    CHECK(reserve[TABLES][0]==0x5a && reserve[TABLES][32]==0);
    CHECK(vm_lookup(&target,UDATA,&phys,&entry)==OK &&
        (entry&AMD64_BOOTSTRAP_PTE_NX) && (entry&AMD64_BOOTSTRAP_PTE_WRITE));
    CHECK(reserve[TABLES+1][0]==0x7b && reserve[TABLES+1][64]==0 &&
        reserve[TABLES+2][0]==0);
    CHECK(vm_lookup(&target,target.p_reg.sp,&phys,NULL)==OK);
    const uintptr_t *args=(const void *)((unsigned char *)reserve+(phys-NEW_BASE));
    CHECK(args[0]==1 && args[2]==0 && args[3]==0);
    CHECK(vm_lookup(&target,args[1],&phys,NULL)==OK &&
        !strcmp((const char *)((unsigned char *)reserve+(phys-NEW_BASE)),"vm"));
    CHECK(vm_lookup(&target,target.p_reg.bx,&phys,NULL)==OK);
    const struct ps_strings *ps=(const void *)((unsigned char *)reserve+(phys-NEW_BASE));
    CHECK(ps->ps_nargvstr==1 && ps->ps_nenvstr==0 &&
        (uintptr_t)ps->ps_argvstr==target.p_reg.sp+sizeof(uintptr_t));
    for (size_t i=0;i<boot.next_payload;++i)
        CHECK(vm_pt64_lookup(&active.pt.pt_tree,(uintptr_t)reserve[TABLES+i],&old)==VM_PT64_MISSING);
    CHECK(vm_pt64_lookup(&active.pt.pt_tree,(uintptr_t)reserve[0],&old)==VM_PT64_OK &&
        vm_pt64_lookup(&active.pt.pt_tree,(uintptr_t)reserve[TABLES+boot.next_payload],&old)==VM_PT64_OK);
    static struct priv rights;
    rights.s_proc_nr=VM_PROC_NR;
    rights.s_flags=VM_F;
    target.p_priv=&rights;
    target.p_priority=SRV_Q;
    target.p_quantum_size_ms=SRV_QT;
    target.p_rts_flags |= RTS_NO_PRIV;
    CHECK(amd64_kernel_boot_prepare_vm(&target)==EINVAL);
    target.p_rts_flags &= ~RTS_NO_PRIV;
    target.p_reg.pc++;
    CHECK(amd64_kernel_boot_prepare_vm(&target)==EINVAL);
    target.p_reg.pc--;
    failure_call=switch_calls+1;
    CHECK(amd64_kernel_boot_prepare_vm(&target)==EBUSY);
    CHECK(target.p_rts_flags==(RTS_BOOTINHIBIT|RTS_VMINHIBIT|RTS_PROC_STOP));
    CHECK(amd64_kernel_boot_prepare_vm(&target)==OK && target.p_rts_flags==RTS_PROC_STOP);
    CHECK(minix_kerninfo_user==STOP+P+((uintptr_t)&minix_kerninfo-supervisor[2].va));
    CHECK(minix_kerninfo.kerninfo_magic==KERNINFO_MAGIC &&
        minix_kerninfo.ki_flags==MINIX_KIF_USERINFO &&
        minix_kerninfo.kuserinfo==(void *)(STOP+P+((uintptr_t)&kuserinfo-supervisor[2].va)) &&
        minix_kerninfo.kclockinfo==(void *)(STOP+P+((uintptr_t)&kclockinfo-supervisor[2].va)) &&
        kuserinfo.kui_user_sp==STOP && kuserinfo.kui_size==sizeof(kuserinfo) &&
        !minix_kerninfo.kinfo && !minix_kerninfo.machine && !minix_kerninfo.kmessages &&
        !minix_kerninfo.loadinfo && !minix_kerninfo.minix_ipcvecs && !minix_kerninfo.arm_frclock);
    /* Translation of the public field reaches the actual live clock. */
    CHECK(vm_lookup(&target,(vir_bytes)minix_kerninfo.kclockinfo,&phys,&entry)==OK &&
        phys==PUBLIC_PHYS+((uintptr_t)&kclockinfo-supervisor[2].va));
    kclockinfo.uptime++;
    CHECK(((struct kclockinfo *)(supervisor[2].va+phys-PUBLIC_PHYS))->uptime==1);

    CHECK(amd64_kernel_boot_prepare_vm(&target)==EINVAL);
    CHECK(amd64_kernel_boot_switch_vm(1)==EINVAL);
    target.p_rts_flags=0;
    CHECK(amd64_kernel_boot_switch_vm(2)==EINVAL);
    target.p_seg.p_cr3_pages++;
    CHECK(amd64_kernel_boot_switch_vm(1)==EINVAL);
    target.p_seg.p_cr3_pages--;
    target.p_seg.p_cr3+=P;
    CHECK(amd64_kernel_boot_switch_vm(1)==EINVAL);
    target.p_seg.p_cr3-=P;
    CHECK(amd64_kernel_boot_vm_configure(&boot)==EINVAL);
    return 0;
}
