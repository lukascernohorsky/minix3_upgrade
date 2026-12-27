#include "kernel/kernel.h"
#include "native_boot_vm.h"
#include "native_handoff.h"
#include "bootstrap_paging.h"
#include <limits.h>
#include <string.h>

#define PAGE AMD64_BOOTSTRAP_PAGE_SIZE
#define LIMIT MINIX_AMD64_BOOT_ALLOC_LIMIT
static struct amd64_boot_vm *configured;
static struct proc *initial_vm;
static struct stackframe_s initial_frame;
static int prepared;
_Static_assert((unsigned)AMD64_ROOT_WRITE==(unsigned)VM_PT64_WRITE &&
    (unsigned)AMD64_ROOT_EXEC==(unsigned)VM_PT64_EXEC &&
    (unsigned)AMD64_ROOT_USER==(unsigned)VM_PT64_USER,"shared leaf protection");

struct extent { uintptr_t start; size_t bytes; };
static int
extent_valid(struct extent x)
{
    return x.start && x.bytes && x.bytes-1<=UINTPTR_MAX-x.start;
}
static int
overlap(struct extent a, struct extent b)
{
    return a.start<=b.start+b.bytes-1 && b.start<=a.start+a.bytes-1;
}

/* The free map is the real kernel/VM handoff. Do not silently drop a
 * range or reserve bytes from a hole. Stage complete map first. */
static int
reserve_info(kinfo_t *info, uint64_t base, size_t bytes)
{
    if (!info || info->mmap_size<=0 ||
        info->mmap_size>MINIX_AMD64_BOOT_MAX_RANGES || !base ||
        ((base|bytes)&(PAGE-1)) || !bytes || base>=LIMIT || bytes>LIMIT-base ||
        info->vm_allocated_bytes<0 || info->kernel_allocated_bytes_dynamic<0 ||
        bytes>(size_t)(INT_MAX-info->vm_allocated_bytes) ||
        bytes>(size_t)(INT_MAX-info->kernel_allocated_bytes_dynamic) ||
        info->mods_with_kernel<=0 || info->mods_with_kernel>MINIX_AMD64_MAX_MODULES)
        return EINVAL;
    uint64_t end=base+bytes, last=0;
    for (int i=0;i<info->mods_with_kernel;++i) {
        uint64_t start=info->module_list[i].mod_start, stop=info->module_list[i].mod_end;
        if (!start || start>=stop || stop>LIMIT || (base<stop && start<end))
            return EINVAL;
    }
    struct minix_amd64_boot_memory next[MINIX_AMD64_BOOT_MAX_RANGES];
    size_t count=0;
    int found=0;
    for (int i=0;i<info->mmap_size;++i) {
        const struct minix_amd64_boot_memory *m=&info->memmap[i];
        uint64_t from=m->mm_base_addr, len=m->mm_length;
        if (!from || !len || ((from|len)&(PAGE-1)) || from<last ||
            from>=LIMIT || len>LIMIT-from) return EINVAL;
        uint64_t to=from+len;
        last=to;
        if (base>=from && end<=to) {
            found=1;
            if (from<base) {
                if (count==MINIX_AMD64_BOOT_MAX_RANGES) return ENOMEM;
                next[count++]=(struct minix_amd64_boot_memory){from,base-from};
            }
            if (end<to) {
                if (count==MINIX_AMD64_BOOT_MAX_RANGES) return ENOMEM;
                next[count++]=(struct minix_amd64_boot_memory){end,to-end};
            }
        } else {
            if (base<to && from<end) return EINVAL;
            if (count==MINIX_AMD64_BOOT_MAX_RANGES) return ENOMEM;
            next[count++]=*m;
        }
    }
    if (!found || !count || last!=info->mem_high_phys) return EINVAL;
    for (size_t i=0;i<MAXMEMMAP;++i)
        info->memmap[i]=i<count?next[i]:(struct minix_amd64_boot_memory){ .mm_base_addr=0 };
    info->mmap_size=(int)count;
    info->mem_high_phys=next[count-1].mm_base_addr+next[count-1].mm_length;
    info->vm_allocated_bytes+=(int)bytes;
    info->kernel_allocated_bytes_dynamic+=(int)bytes;
    return OK;
}

static int
payload_alloc(void *arg, phys_bytes *phys, unsigned char **alias)
{
    struct amd64_boot_vm *b=arg;
    if (b->writable || b->next_payload>=b->payload_pages) return ENOMEM;
    size_t index=b->table_pages+b->next_payload++;
    *phys=b->base+index*PAGE;
    *alias=(unsigned char *)((uintptr_t)b->alias+index*PAGE);
    b->writable=*phys;
    return OK;
}
static int
payload_end(void *arg, phys_bytes phys, unsigned char *alias)
{
    struct amd64_boot_vm *b=arg;
    if (phys!=b->writable || phys<b->base ||
        alias!=(unsigned char *)((uintptr_t)b->alias+(phys-b->base))) return EFAULT;
    int status=amd64_kernel_boot_alias_retire(&b->current,(uintptr_t)alias,phys);
    if (status==OK) b->writable=0;
    return status;
}
static void
payload_release(void *arg, phys_bytes phys)
{
    struct amd64_boot_vm *b=arg;
    /* The complete bootstrap reservation remains withheld even after
     * detach; an unmapped temporary alias is not a reusable allocation. */
    if (phys==b->writable) b->state=AMD64_BOOT_VM_FAILED;
}
static int
module_read(void *arg, phys_bytes source, unsigned char *dest, size_t bytes)
{
    const struct amd64_boot_vm *b=arg;
    if (source<b->module_phys || source-b->module_phys>b->module_bytes ||
        bytes>b->module_bytes-(source-b->module_phys)) return EINVAL;
    memcpy(dest,b->module_alias+(source-b->module_phys),bytes);
    return OK;
}


int
amd64_kernel_boot_load_vm(struct amd64_boot_vm *b, kinfo_t *info,
    const struct boot_image *ip, struct proc *p)
{
#ifdef CONFIG_SMP
    return ENOTSUP;
#endif
    if (!kernel_may_alloc || !b || !info || !ip || !p ||
        b->state!=AMD64_BOOT_VM_NEW || !b->work || b->next_payload || b->writable ||
        b->work->arena.pt.state!=PT64_VM_EMPTY || b->work->arena.pages ||
        !b->table_pages || b->table_pages>AMD64_BOOT_VM_TABLE_LIMIT ||
        !b->payload_pages || b->payload_pages>PT64_VM_BOOT_MAX_PAGES ||
        !b->supervisor || !b->supervisor_count ||
        b->supervisor_count>=AMD64_ROOT_MAX_SPANS ||
        !b->module_bytes || b->module_bytes>AMD64_ROOT_MAX_LEAVES*PAGE ||
        ((b->module_phys|(uintptr_t)b->module_alias)&(PAGE-1)) ||
        ip->proc_nr!=VM_PROC_NR || p->p_nr!=VM_PROC_NR ||
        ip->start_addr!=b->module_phys || ip->len!=b->module_bytes ||
        !proc_ptr_ok(p) || isemptyp(p) ||
        !RTS_ISSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT) ||
        p->p_seg.p_cr3 || p->p_seg.p_cr3_v || p->p_seg.p_cr3_pages ||
        p->p_seg.p_cr3_phys_bits || !p->p_seg.fpu_state ||
        p==get_cpulocal_var(ptproc) ||
        !b->current.pages || b->current.pages>AMD64_ROOT_MAX_TABLES ||
        b->current.base>UINT64_MAX-b->current.pages*PAGE || !info->user_sp ||
        info->user_sp>info->user_end || info->user_end>AMD64_BOOTSTRAP_LOW_END)
        return EINVAL;
    const size_t total=b->table_pages+b->payload_pages, bytes=total*PAGE;
    size_t module_rounded=(b->module_bytes+PAGE-1)&~(PAGE-1);
    /* Every writable scratch object and control record is distinct from
     * both the raw module and the reservation and active table words. */
    const struct extent objects[]={
        {(uintptr_t)b,sizeof(*b)},{(uintptr_t)info,sizeof(*info)},
        {(uintptr_t)ip,sizeof(*ip)},{(uintptr_t)p,sizeof(*p)},
        {(uintptr_t)b->work,sizeof(*b->work)},
        {(uintptr_t)b->supervisor,b->supervisor_count*sizeof(*b->supervisor)},
        {(uintptr_t)b->alias,bytes},{(uintptr_t)b->module_alias,module_rounded},
        {(uintptr_t)b->current.words,b->current.pages*PAGE}
    };
    for (size_t i=0;i<__arraycount(objects);++i) {
        if (!extent_valid(objects[i])) return EINVAL;
        for (size_t j=0;j<i;++j)
            if (overlap(objects[i],objects[j])) return EINVAL;
    }
    if (b->base>=LIMIT || bytes>LIMIT-b->base || b->module_phys>=LIMIT ||
        module_rounded>LIMIT-b->module_phys ||
        overlap((struct extent){b->base,bytes},
            (struct extent){b->module_phys,module_rounded}))
        return EINVAL;
    if (info->mods_with_kernel<=0 || info->mods_with_kernel>MINIX_AMD64_MAX_MODULES ||
        info->kern_mod<0 || info->kern_mod>=info->mods_with_kernel) return EINVAL;
    int module_found=0;
    for (int i=0;i<info->mods_with_kernel;++i)
        if (i!=info->kern_mod && info->module_list[i].mod_start==ip->start_addr &&
            info->module_list[i].mod_end==ip->start_addr+ip->len) ++module_found;
    if (module_found!=1) return EINVAL;
    const struct amd64_native_cr3_request req={
        .previous=b->current.base,.next=b->current.base,.arena_base=b->current.base,
        .arena_end=b->current.base+b->current.pages*PAGE,.physical_bits=b->current.physical_bits
    };
    if (minix_amd64_cr3_switch(&req)!=AMD64_NATIVE_CR3_OK) return EBUSY;
    int status=amd64_kernel_boot_aliases_check(&b->current,b->base,
        (uintptr_t)b->alias,total,b->work->seen,sizeof(b->work->seen));
    if (status!=OK) return status;
    for (size_t i=0;i<module_rounded;i+=PAGE) {
        status=amd64_kernel_boot_alias_readable(&b->current,
            (uintptr_t)b->module_alias+i,b->module_phys+i);
        if (status!=OK) return status;
    }
    size_t supervisor_pages=0;
    for (size_t i=0;i<b->supervisor_count;++i) {
        const struct amd64_kernel_root_span *s=&b->supervisor[i];
        if (!s->bytes || !s->va || !s->phys || ((s->va|s->phys|s->bytes)&(PAGE-1)) ||
            s->bytes/PAGE>AMD64_ROOT_MAX_LEAVES-supervisor_pages ||
            s->phys>=UINT64_MAX-s->bytes || s->va>=UINT64_MAX-s->bytes ||
            (s->prot&AMD64_ROOT_USER) || (s->prot&~(AMD64_ROOT_WRITE|AMD64_ROOT_EXEC)) ||
            s->prot==(AMD64_ROOT_WRITE|AMD64_ROOT_EXEC) ||
            overlap((struct extent){s->phys,s->bytes},(struct extent){b->base,bytes}) ||
            overlap((struct extent){s->phys,s->bytes},(struct extent){b->module_phys,module_rounded}))
            return EINVAL;
        supervisor_pages+=s->bytes/PAGE;
        for (size_t off=0;off<s->bytes;off+=PAGE) {
            status=amd64_kernel_boot_supervisor(&b->current,s->va+off,s->phys+off,s->prot);
            if (status!=OK) return status;
        }
        for (size_t j=0;j<i;++j) {
            const struct amd64_kernel_root_span *q=&b->supervisor[j];
            if (overlap((struct extent){s->va,s->bytes},(struct extent){q->va,q->bytes}) ||
                overlap((struct extent){s->phys,s->bytes},(struct extent){q->phys,q->bytes}))
                return EINVAL;
        }
    }
    status=reserve_info(info,b->base,bytes);
    if (status!=OK) return status;
    b->state=AMD64_BOOT_VM_RESERVED;
    struct amd64_boot_vm_workspace *w=b->work;
    status=pt64_vm_arena_create(&w->arena,b->base,b->current.physical_bits,
        (uint64_t *)b->alias,b->table_pages,w->table_used,sizeof(w->table_used));
    if (status!=OK) goto fail;
    for (size_t i=0;i<b->supervisor_count;++i) {
        const struct amd64_kernel_root_span *s=&b->supervisor[i];
        w->manifest[i]=*s;
        for (size_t off=0;off<s->bytes;off+=PAGE) {
            if (vm_pt64_map(&w->arena.pt.pt_tree,s->va+off,s->phys+off,s->prot)!=VM_PT64_OK) {
                status=EFAULT; goto fail;
            }
        }
    }
    const struct pt64_vm_boot_module_ops ops={payload_alloc,payload_end,payload_release,module_read};
    struct pt64_vm_boot_service service;
    status=pt64_vm_load_boot_module(&w->arena.pt,ip,info->user_sp,
        AMD64_BOOT_VM_STACK_BYTES,&ops,b,w->header,sizeof(w->header),
        &w->plan,w->pages,b->payload_pages,w->stack,sizeof(w->stack),&service);
    if (status!=OK || b->writable || b->state==AMD64_BOOT_VM_FAILED) {
        if (status==OK) status=EFAULT;
        goto fail;
    }
    size_t count=b->supervisor_count;
    for (size_t i=0;i<service.image.page_count;++i) {
        const struct pt64_vm_boot_page *page=&w->pages[i];
        if (count>b->supervisor_count) {
            struct amd64_kernel_root_span *prev=&w->manifest[count-1];
            if (prev->va+prev->bytes==page->va &&
                prev->phys+prev->bytes==page->phys && prev->prot==page->prot) {
                prev->bytes+=PAGE; continue;
            }
        }
        if (count==AMD64_ROOT_MAX_SPANS) { status=E2BIG; goto fail; }
        w->manifest[count++]=(struct amd64_kernel_root_span){
            page->va,page->phys,PAGE,page->prot
        };
    }
    status=pt64_vm_seal(&w->arena.pt);
    if (status!=OK) goto fail;
    const struct amd64_kernel_root root={
        b->base,(uint64_t *)b->alias,b->table_pages,b->current.physical_bits
    };
    status=amd64_kernel_admit_root(p,&root,w->manifest,count,w->seen,sizeof(w->seen));
    if (status!=OK) goto fail;
    arch_proc_init(p,service.image.pc,service.sp,service.ps_strings,(char *)ip->proc_name);
    b->state=AMD64_BOOT_VM_READY;
    return OK;
fail:
    b->state=AMD64_BOOT_VM_FAILED;
    return status;
}

int
amd64_kernel_boot_vm_configure(struct amd64_boot_vm *b)
{
    if (!b || configured || b->state!=AMD64_BOOT_VM_NEW) return EINVAL;
    configured=b;
    return OK;
}

void
arch_boot_proc(struct boot_image *ip, struct proc *p)
{
    if (p->p_nr!=VM_PROC_NR) return;
    if (!configured || amd64_kernel_boot_load_vm(configured,&kinfo,ip,p)!=OK)
        panic("native initial VM boot reservation or image failed");
    initial_frame=p->p_reg;
    initial_vm=p;
}

static int
initial_root_matches(const struct amd64_boot_vm *b, const struct proc *p)
{
    return b && p && p==initial_vm && proc_ptr_ok(p) && p->p_nr==VM_PROC_NR &&
        p->p_endpoint==_ENDPOINT(0,VM_PROC_NR) && b->state==AMD64_BOOT_VM_READY &&
        p->p_seg.p_cr3==b->base && (void *)p->p_seg.p_cr3_v==b->alias &&
        p->p_seg.p_cr3_pages==b->table_pages &&
        p->p_seg.p_cr3_phys_bits==b->current.physical_bits;
}

/* Called once under the BSP lock before releasing RTS_PROC_STOP. Never
 * clear an independent reason for blocking, or enqueue from this helper. */
int
amd64_kernel_boot_prepare_vm(struct proc *p)
{
    const struct amd64_boot_vm *b=configured;
    if (prepared || !initial_root_matches(b,p) ||
        p->p_rts_flags!=(RTS_BOOTINHIBIT|RTS_VMINHIBIT|RTS_PROC_STOP) ||
        !priv(p) || priv(p)->s_proc_nr!=VM_PROC_NR || priv(p)->s_flags!=VM_F ||
        p->p_cpu!=0 || p->p_priority!=SRV_Q || !p->p_quantum_size_ms ||
        memcmp(&initial_frame,&p->p_reg,sizeof(initial_frame)))
        return EINVAL;
    /* Software table walks require the live bootstrap alias. */
    const struct amd64_native_cr3_request kernel={
        b->current.base,b->current.base,b->current.base,
        b->current.base+b->current.pages*PAGE,b->current.physical_bits
    };
    if (minix_amd64_cr3_switch(&kernel)!=AMD64_NATIVE_CR3_OK) return EBUSY;
    phys_bytes pa;
    uint64_t e;
    if (vm_lookup(p,p->p_reg.pc,&pa,&e)!=OK ||
        (e&(AMD64_BOOTSTRAP_PTE_NX|AMD64_BOOTSTRAP_PTE_WRITE)) ||
        vm_lookup(p,p->p_reg.sp,&pa,&e)!=OK ||
        !(e&AMD64_BOOTSTRAP_PTE_NX) || !(e&AMD64_BOOTSTRAP_PTE_WRITE) ||
        vm_lookup(p,p->p_reg.bx,&pa,&e)!=OK ||
        !(e&AMD64_BOOTSTRAP_PTE_NX) || !(e&AMD64_BOOTSTRAP_PTE_WRITE))
        return EFAULT;
    prepared=1;
    p->p_rts_flags &= ~(RTS_BOOTINHIBIT|RTS_VMINHIBIT);
    return OK;
}

/* Only the original kernel and the admitted initial VM may participate.
 * The VM root omits its own writable table alias. Restore the kernel root
 * before dereferencing p_cr3_v or performing any software page walk. */
int
amd64_kernel_boot_switch_vm(int enter)
{
    const struct amd64_boot_vm *b=configured;
    const struct proc *p=initial_vm;
    if (!initial_root_matches(b,p) || !prepared || (enter!=0 && enter!=1) ||
        (enter && !proc_is_runnable(p)))
        return EINVAL;
    const struct amd64_native_cr3_request kernel={
        b->current.base,b->current.base,b->current.base,
        b->current.base+b->current.pages*PAGE,b->current.physical_bits
    };
    const struct amd64_native_cr3_request vm={
        b->base,b->base,b->base,b->base+b->table_pages*PAGE,b->current.physical_bits
    };
    int status=enter ? minix_amd64_cr3_cross(&kernel,&vm) :
        minix_amd64_cr3_cross(&vm,&kernel);
    return status==AMD64_NATIVE_CR3_OK ? OK : EFAULT;
}

int
amd64_boot_kernel_active(void)
{
    uint64_t cr3,flags;
    __asm__ volatile("pushfq; popq %0; mov %%cr3,%1" :
        "=r"(flags),"=r"(cr3) :: "memory");
    return prepared && initial_root_matches(configured,initial_vm) &&
        !(flags & 0x200) && cr3==configured->current.base;
}

/* VM owns allocation policy within the normalized boot free map. Only
 * its original, now inactive, root can be edited here. Neither firmware
 * memory, modules, kernel tables nor bootstrap payload are in this map.
 * A non-PCID switch flushed the VM translations before entry. The next
 * switch reloads the edited root before replying in userspace. */
static unsigned char self_frames[LIMIT/PAGE/8];

int
amd64_boot_vm_self_map(struct proc *p, uint64_t va, uint64_t pa, int pages,
    int remove)
{
    if (!p || p!=initial_vm || !amd64_boot_kernel_active() ||
        p!=get_cpulocal_var(proc_ptr) || !proc_is_runnable(p) ||
        pages<1 || pages>1024 || !va || !pa || ((va|pa)&(PAGE-1)))
        return EINVAL;
    const uint64_t bytes=(uint64_t)pages*PAGE;
    if (pa>=LIMIT || bytes>LIMIT-pa || va>=kinfo.user_end ||
        bytes>kinfo.user_end-va ||
        (remove && p->p_delivermsg_vir<va+bytes &&
         va<p->p_delivermsg_vir+sizeof(message)))
        return EFAULT;
    int allowed=0;
    for (int i=0;i<kinfo.mmap_size;++i) {
        const struct minix_amd64_boot_memory *m=&kinfo.memmap[i];
        if (pa>=m->mm_base_addr && pa+bytes<=m->mm_base_addr+m->mm_length)
            allowed=1;
    }
    if (!allowed) return EPERM;
    struct vm_pt64 *pt=&configured->work->arena.pt.pt_tree;
    const unsigned prot=VM_PT64_USER|VM_PT64_WRITE;
    for (uint64_t off=0;off<bytes;off+=PAGE) {
        uint64_t n=(pa+off)/PAGE;
        int used=(self_frames[n/8]>>(n%8))&1;
        struct vm_pt64_mapping old;
        int status=vm_pt64_lookup(pt,va+off,&old);
        if (remove) {
            if (!used || status!=VM_PT64_OK || old.phys!=pa+off ||
                old.prot!=prot) return EFAULT;
        } else if (used || status!=VM_PT64_MISSING) return EEXIST;
    }
    if (remove) {
        if (vm_pt64_unmap_range(pt,va,(size_t)pages,0)!=VM_PT64_OK)
            panic("VM self unmap after preflight");
    } else {
        for (int i=0;i<pages;++i) {
            uint64_t off=(uint64_t)i*PAGE;
            int r=vm_pt64_map(pt,va+off,pa+off,prot);
            if (r==VM_PT64_OK) continue;
            if (i && vm_pt64_unmap_range(pt,va,(size_t)i,0)!=VM_PT64_OK)
                panic("VM self map rollback");
            return r==VM_PT64_NOMEM ? ENOMEM : EFAULT;
        }
    }
    for (uint64_t off=0;off<bytes;off+=PAGE) {
        uint64_t n=(pa+off)/PAGE;
        self_frames[n/8]^=(unsigned char)(1u<<(n%8));
    }
    return OK;
}

int
amd64_boot_service_page(uint64_t pa)
{
    if (!amd64_boot_kernel_active()) return EBUSY;
    return amd64_kernel_boot_supervisor(&configured->current,
        AMD64_NATIVE_SERVICE_BASE+pa,pa,0);
}
