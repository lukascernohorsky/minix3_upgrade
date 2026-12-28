#include "kernel/kernel.h"
#include "kernel/system.h"
#include "native_vm_root.h"
#include "bootstrap_paging.h"
#include "pt64_vm_arena.h"
#include <string.h>

#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
#define N 32u
#define BASE UINT64_C(0x100000000)
#define KTEXT UINT64_C(0xffff800000001000)
#define UTEXT UINT64_C(0x400000)
#define UDATA (UTEXT+4096)
#define P AMD64_BOOTSTRAP_PAGE_SIZE
static _Alignas(4096) uint64_t tables[N][512];
static unsigned char used[N], seen[N];
static struct pt64_vm_arena arena;
static _Alignas(4096) uint64_t replacement_tables[N][512];
static unsigned char replacement_used[N];
static struct pt64_vm_arena replacement_arena;

static struct proc target, other;
static message m;
__typeof__(__cpu_local_vars) __cpu_local_vars;
/* Fatal paths must stop this host test, not emulate kernel success. */
void panic(const char *fmt, ...) { (void)fmt; __builtin_trap(); }
void __assert13(const char *file, int line, const char *func, const char *expr);
void __assert13(const char *file, int line, const char *func, const char *expr)
{ (void)file; (void)line; (void)func; (void)expr; __builtin_trap(); }
static unsigned switch_calls;
static int switch_status;
static struct amd64_native_cr3_request last;
int __wrap_minix_amd64_cr3_switch(const struct amd64_native_cr3_request *);
int
__wrap_minix_amd64_cr3_switch(const struct amd64_native_cr3_request *req)
{
    ++switch_calls;
    last=*req;
    return switch_status;
}
int main(void);
int
main(void)
{
    target.p_magic=other.p_magic=PMAGIC;
    target.p_nr=2; other.p_nr=3;
    arch_proc_reset(&target);
    target.p_rts_flags=RTS_BOOTINHIBIT|RTS_VMINHIBIT;
    const u32_t flags=target.p_rts_flags;
    CHECK(pt64_vm_arena_create(&arena,BASE,48,tables[0],N,used,N)==OK);
    struct amd64_kernel_root root={ .base=BASE,.words=tables[0],.pages=N,.physical_bits=48 };
    struct amd64_kernel_root_span spans[]={
        {KTEXT,UINT64_C(0x300000000),P,AMD64_ROOT_EXEC},
        {KTEXT+P,UINT64_C(0x300001000),P,AMD64_ROOT_WRITE},
        {UTEXT,UINT64_C(0x400000000),P,AMD64_ROOT_USER|AMD64_ROOT_EXEC},
        {UDATA,UINT64_C(0x400001000),2*P,AMD64_ROOT_USER|AMD64_ROOT_WRITE},
        {UDATA+2*P,UINT64_C(0x500000000),P,AMD64_ROOT_USER}
    };
    for (size_t i=0;i<__arraycount(spans);++i)
        for (size_t j=0;j<spans[i].bytes/P;++j) {
            unsigned prot=0;
            if (spans[i].prot&AMD64_ROOT_USER) prot|=VM_PT64_USER;
            if (spans[i].prot&AMD64_ROOT_WRITE) prot|=VM_PT64_WRITE;
            if (spans[i].prot&AMD64_ROOT_EXEC) prot|=VM_PT64_EXEC;
            CHECK(vm_pt64_map(&arena.pt.pt_tree,spans[i].va+j*P,
                spans[i].phys+j*P,prot)==VM_PT64_OK);
        }
    phys_bytes phys=123;
    uint64_t entry=456;
    CHECK(vm_lookup(&target,UTEXT,&phys,&entry)==EFAULT && phys==123 && entry==456);
#define ADMIT() amd64_kernel_admit_root(&target,&root,spans,__arraycount(spans),seen,N)
    target.p_rts_flags=RTS_VMINHIBIT;
    CHECK(ADMIT()==EBUSY);
    target.p_rts_flags=flags;
    get_cpulocal_var(ptproc)=&target;
    CHECK(ADMIT()==EBUSY);
    get_cpulocal_var(ptproc)=&other;
    CHECK(amd64_kernel_admit_root(&target,&root,spans,__arraycount(spans),
        (unsigned char *)tables[0],N)==EINVAL);
    spans[3].bytes=P;
    CHECK(ADMIT()==EFAULT && !target.p_seg.p_cr3); /* hidden leaf */
    spans[3].bytes=2*P;
    spans[4].phys=spans[0].phys;
    CHECK(ADMIT()==EINVAL && !target.p_seg.p_cr3); /* phys alias */
    spans[4].phys=UINT64_C(0x500000000);
    const struct amd64_kernel_public_page public_page={
        spans[1].va,spans[1].phys,spans[4].va};
#define ADMIT_PUBLIC(d) amd64_kernel_admit_root_public(&target,&root,spans, \
        __arraycount(spans),(d),seen,N)
    spans[4].phys=public_page.phys;
    CHECK(ADMIT()==EINVAL && !target.p_seg.p_cr3);
    CHECK(ADMIT_PUBLIC(&public_page)==EFAULT && !target.p_seg.p_cr3);
    struct vm_pt64_mapping old;
    CHECK(vm_pt64_unmap(&arena.pt.pt_tree,spans[4].va,&old)==VM_PT64_OK);
    CHECK(vm_pt64_map(&arena.pt.pt_tree,spans[4].va,spans[4].phys,VM_PT64_USER)==VM_PT64_OK);
    struct amd64_kernel_public_page wrong=public_page;
    wrong.user_va+=P;
    CHECK(ADMIT_PUBLIC(&wrong)==EINVAL && !target.p_seg.p_cr3);
    spans[4].prot|=AMD64_ROOT_WRITE;
    CHECK(ADMIT_PUBLIC(&public_page)==EINVAL && !target.p_seg.p_cr3);
    spans[4].prot=AMD64_ROOT_USER|AMD64_ROOT_EXEC;
    CHECK(ADMIT_PUBLIC(&public_page)==EINVAL && !target.p_seg.p_cr3);
    spans[4].prot=AMD64_ROOT_USER;
    CHECK(ADMIT_PUBLIC(&public_page)==OK && target.p_seg.p_cr3==BASE);
    /* Build genuinely distinct replacement tables and user leaves with
     * only the verified public RO/NX alias shared. The original slot
     * remains inhibited throughout; no host CR3 reload is attempted. */
    struct amd64_kernel_root_span replacement[__arraycount(spans)];
    memcpy(replacement,spans,sizeof(replacement));
    replacement[2].phys+=UINT64_C(0x10000000);
    replacement[3].phys+=UINT64_C(0x10000000);
    const struct amd64_kernel_root next={BASE+N*P,replacement_tables[0],N,48};
    CHECK(pt64_vm_arena_create(&replacement_arena,next.base,48,
        replacement_tables[0],N,replacement_used,N)==OK);
    for (size_t i=0;i<__arraycount(replacement);++i)
        for (size_t j=0;j<replacement[i].bytes/P;++j)
            CHECK(vm_pt64_map(&replacement_arena.pt.pt_tree,replacement[i].va+j*P,
                replacement[i].phys+j*P,replacement[i].prot)==VM_PT64_OK);
    CHECK(pt64_vm_seal(&replacement_arena.pt)==OK);
#define REPLACE(a,b,c,d,e) amd64_kernel_replace_root_public(&target,(a),(b),(c), \
        __arraycount(spans),(d),(e),N)
    CHECK(REPLACE(&root,&next,replacement,&public_page,seen)==EBUSY);
    target.p_nr=NR_BOOT_MODULES;
    target.p_reg.pc=UTEXT+7;
    target.p_reg.sp=UDATA+32;
    const struct stackframe_s frame=target.p_reg;
    target.p_rts_flags=RTS_RECEIVING|RTS_VMINHIBIT;
    CHECK(REPLACE(&root,&next,replacement,&public_page,seen)==EBUSY &&
        target.p_seg.p_cr3==BASE);
    target.p_rts_flags=flags|RTS_RECEIVING;
    get_cpulocal_var(ptproc)=&target;
    CHECK(REPLACE(&root,&next,replacement,&public_page,seen)==EBUSY &&
        target.p_seg.p_cr3==BASE);
    get_cpulocal_var(ptproc)=&other;
    CHECK(REPLACE(&next,&root,spans,&public_page,seen)==EINVAL &&
        target.p_seg.p_cr3==BASE);
    CHECK(REPLACE(&root,&root,spans,&public_page,seen)==EINVAL &&
        target.p_seg.p_cr3==BASE);
    CHECK(REPLACE(&root,&next,replacement,&public_page,(unsigned char *)tables[0])==EINVAL);
    replacement[3].bytes=P;
    CHECK(REPLACE(&root,&next,replacement,&public_page,seen)==EFAULT &&
        target.p_seg.p_cr3==BASE);
    replacement[3].bytes=2*P;
    CHECK(vm_lookup(&target,UTEXT,&phys,&entry)==OK && phys==spans[2].phys);
    CHECK(REPLACE(&root,&next,replacement,&public_page,seen)==OK &&
        target.p_seg.p_cr3==next.base && target.p_seg.p_cr3_v==next.words &&
        target.p_rts_flags==(flags|RTS_RECEIVING) &&
        !memcmp(&target.p_reg,&frame,sizeof(frame)));
    CHECK(vm_lookup(&target,UTEXT,&phys,&entry)==OK && phys==replacement[2].phys);
    CHECK(vm_lookup(&target,UDATA,&phys,&entry)==OK && phys==replacement[3].phys);
    CHECK(vm_pt64_lookup(&arena.pt.pt_tree,UTEXT,&old)==VM_PT64_OK &&
        old.phys==spans[2].phys);
    CHECK(REPLACE(&next,&root,spans,&public_page,seen)==OK && target.p_seg.p_cr3==BASE);
#undef REPLACE
    target.p_nr=2;
    target.p_rts_flags=flags;
    arch_proc_reset(&target);
    CHECK(target.p_rts_flags==flags);
    CHECK(vm_pt64_unmap(&arena.pt.pt_tree,spans[4].va,&old)==VM_PT64_OK);
    spans[4].phys=UINT64_C(0x500000000);
    CHECK(vm_pt64_map(&arena.pt.pt_tree,spans[4].va,spans[4].phys,VM_PT64_USER)==VM_PT64_OK);
#undef ADMIT_PUBLIC
    uint64_t low=tables[0][0], high=tables[0][256];
    tables[0][0]=UINT64_C(0x700000000)|3;
    CHECK(ADMIT()==EFAULT && !target.p_seg.p_cr3);
    tables[0][0]=BASE|3;
    CHECK(ADMIT()==EFAULT && !target.p_seg.p_cr3); /* root cycle */
    tables[0][0]=low;
    tables[0][257]=high;
    CHECK(ADMIT()==EFAULT && !target.p_seg.p_cr3); /* shared table */
    tables[0][257]=0;
    CHECK(pt64_vm_seal(&arena.pt)==OK);
    CHECK(ADMIT()==OK && target.p_rts_flags==flags &&
        target.p_seg.p_cr3==BASE && target.p_seg.p_cr3_v==tables[0] &&
        target.p_seg.p_cr3_pages==N && target.p_seg.p_cr3_phys_bits==48);
    CHECK(ADMIT()==EBUSY);
    CHECK(vm_lookup(&target,UTEXT+16,&phys,&entry)==OK &&
        phys==spans[2].phys+16 && !(entry&AMD64_BOOTSTRAP_PTE_NX));
    CHECK(vm_lookup(&target,UDATA+17,&phys,&entry)==OK &&
        phys==spans[3].phys+17 && (entry&AMD64_BOOTSTRAP_PTE_NX) &&
        (entry&AMD64_BOOTSTRAP_PTE_WRITE));
    CHECK(vm_lookup(&target,KTEXT,&phys,&entry)==EFAULT && phys==spans[3].phys+17);
    CHECK(vm_lookup(&target,AMD64_BOOTSTRAP_LOW_END,&phys,NULL)==EFAULT);
    CHECK(vm_lookup_range(&target,UDATA+P-16,&phys,P+32)==P+16 &&
        phys==spans[3].phys+P-16);
    CHECK(vm_lookup_range(&target,UINT64_MAX-8,&phys,32)==0 &&
        phys==spans[3].phys+P-16);
    CHECK(vm_lookup_range(&target,AMD64_BOOTSTRAP_LOW_END-1,&phys,2)==0);
    CHECK(umap_virtual(&target,0,UDATA+P-16,32)==spans[3].phys+P-16);
    CHECK(!umap_virtual(&target,0,UDATA+P-16,P+32));
    CHECK(vm_contiguous(&target,UDATA+P-16,32));
    CHECK(!vm_contiguous(&target,UDATA+P-16,P+32));
    /* Effective parent permissions, not raw writable/execute leaf bits. */
    tables[0][0]=low&~AMD64_BOOTSTRAP_PTE_WRITE;
    CHECK(vm_lookup(&target,UDATA,&phys,&entry)==OK && !(entry&AMD64_BOOTSTRAP_PTE_WRITE));
    tables[0][0]=low|AMD64_BOOTSTRAP_PTE_NX;
    CHECK(vm_lookup(&target,UTEXT,&phys,&entry)==OK && (entry&AMD64_BOOTSTRAP_PTE_NX));
    tables[0][0]=low&~AMD64_BOOTSTRAP_PTE_USER;
    CHECK(vm_lookup(&target,UTEXT,&phys,&entry)==EFAULT);
    tables[0][0]=low;
    m.SVMCTL_PARAM=VMCTL_GET_PDBR;
    CHECK(arch_do_vmctl(&m,&target)==OK && m.SVMCTL_PDBR==BASE);
    m.SVMCTL_PARAM=VMCTL_SETADDRSPACE;
    m.SVMCTL_PTROOT=BASE+P;
    m.SVMCTL_PTROOT_V=(void *)UINT64_C(0x400000);
    CHECK(arch_do_vmctl(&m,&target)==ENOTSUP && target.p_seg.p_cr3==BASE &&
        target.p_rts_flags==flags);
    m.SVMCTL_PARAM=VMCTL_FLUSHTLB;
    CHECK(arch_do_vmctl(&m,&target)==EBUSY && !switch_calls);
    get_cpulocal_var(ptproc)=&target;
    CHECK(arch_do_vmctl(&m,&target)==OK && switch_calls==1 &&
        last.previous==BASE && last.next==BASE && last.arena_end==BASE+N*P);
    switch_status=AMD64_NATIVE_CR3_STALE;
    CHECK(arch_do_vmctl(&m,&target)==EAGAIN);
    switch_status=AMD64_NATIVE_CR3_MODE;
    CHECK(arch_do_vmctl(&m,&target)==EBUSY);
    m.SVMCTL_PARAM=VMCTL_I386_INVLPG;
    CHECK(arch_do_vmctl(&m,&target)==ENOTSUP);
    get_cpulocal_var(ptproc)=&other;
    /* Actual arch_proc_init retains kernel-admitted metadata across exec;
     * reset clears it. FPU backing must be initialized before exec. */
    arch_proc_init(&target,UTEXT,UDATA+2*P,UDATA,"rs");
    CHECK(target.p_seg.p_cr3==BASE && target.p_seg.p_cr3_v==tables[0] &&
        target.p_seg.p_cr3_pages==N && target.p_seg.p_cr3_phys_bits==48);
    arch_proc_reset(&target);
    CHECK(!target.p_seg.p_cr3 && !target.p_seg.p_cr3_v &&
        !target.p_seg.p_cr3_pages && !target.p_seg.p_cr3_phys_bits);
    return 0;
}
