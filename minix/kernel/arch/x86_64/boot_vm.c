#include "kernel/system.h"
#include "native_boot_vm.h"
#include "native_handoff.h"
#include "native_root_pool.h"
#include "native_frame_roles.h"
#include "bootstrap_paging.h"
#include <limits.h>
#include <sys/exec.h>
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


/* Linker-delimited data only: never expose neighboring kernel data or
 * derive the shared physical frame from a pointer supplied by VM. */
extern char usermapped_nonglo_start[], usermapped_end[];

static int
public_object(uintptr_t start, const void *object, size_t bytes)
{
    uintptr_t a=(uintptr_t)object;
    return a>=start && a-start<PAGE && bytes<=PAGE-(a-start);
}

static int
public_page(const struct amd64_boot_vm *b, const kinfo_t *info,
    struct amd64_kernel_public_page *out)
{
    uintptr_t va=(uintptr_t)usermapped_nonglo_start;
    if (!va || (va&(PAGE-1)) ||
        (uintptr_t)usermapped_end-va!=PAGE ||
        !public_object(va,&minix_kerninfo,sizeof(minix_kerninfo)) ||
        !public_object(va,&kuserinfo,sizeof(kuserinfo)) ||
        !public_object(va,&kclockinfo,sizeof(kclockinfo)) ||
        !info->user_end || (info->user_end&(PAGE-1)) ||
        info->user_end>AMD64_BOOTSTRAP_LOW_END-2*PAGE)
        return EINVAL;
    /* Preserve the unmapped page at the exclusive stack/user limit. */
    for (size_t i=0;i<b->supervisor_count;++i) {
        const struct amd64_kernel_root_span *s=&b->supervisor[i];
        if (s->prot==AMD64_ROOT_WRITE && va>=s->va &&
            va-s->va<s->bytes && PAGE<=s->bytes-(va-s->va)) {
            *out=(struct amd64_kernel_public_page){
                va,s->phys+(va-s->va),info->user_end+PAGE};
            return OK;
        }
    }
    return EFAULT;
}

static int
map_public_page(struct vm_pt64 *pt, const struct amd64_kernel_public_page *p,
    struct amd64_kernel_root_span *span)
{
    int r=vm_pt64_map(pt,p->user_va,p->phys,VM_PT64_USER);
    if (r!=VM_PT64_OK) return r==VM_PT64_NOMEM ? ENOMEM : EFAULT;
    *span=(struct amd64_kernel_root_span){p->user_va,p->phys,PAGE,AMD64_ROOT_USER};
    return OK;
}

static int
publish_public_page(const struct proc *vm, const struct amd64_kernel_public_page *p)
{
    phys_bytes phys;
    uint64_t leaf;
    if (minix_kerninfo_user || vm_lookup(vm,p->user_va,&phys,&leaf)!=OK ||
        phys!=p->phys || (leaf&AMD64_BOOTSTRAP_PTE_WRITE) ||
        !(leaf&AMD64_BOOTSTRAP_PTE_NX) || !system_hz)
        return EFAULT;
    /* All other ABI fields are intentionally absent in the native page.
     * IPC uses the existing interrupt gate; no executable user mapping. */
    memset(&minix_kerninfo,0,sizeof(minix_kerninfo));
    kuserinfo.kui_size=sizeof(kuserinfo);
    kuserinfo.kui_user_sp=kinfo.user_sp;
    minix_kerninfo.kuserinfo=(void *)(p->user_va+
        ((uintptr_t)&kuserinfo-p->kernel_va));
    minix_kerninfo.kclockinfo=(void *)(p->user_va+
        ((uintptr_t)&kclockinfo-p->kernel_va));
    minix_kerninfo.ki_flags=MINIX_KIF_USERINFO;
    minix_kerninfo.kerninfo_magic=KERNINFO_MAGIC;
    minix_kerninfo_user=p->user_va+((uintptr_t)&minix_kerninfo-p->kernel_va);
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
    status=public_page(b,info,&b->public_page);
    if (status!=OK) return status;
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
    if (count==AMD64_ROOT_MAX_SPANS) { status=E2BIG; goto fail; }
    status=map_public_page(&w->arena.pt.pt_tree,&b->public_page,&w->manifest[count]);
    if (status!=OK) goto fail;
    ++count;
    status=pt64_vm_seal(&w->arena.pt);
    if (status!=OK) goto fail;
    const struct amd64_kernel_root root={
        b->base,(uint64_t *)b->alias,b->table_pages,b->current.physical_bits
    };
    status=amd64_kernel_admit_root_public(p,&root,w->manifest,count,
        &b->public_page,w->seen,sizeof(w->seen));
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

/* The native loader already owns the bootstrap table pool. Validate
 * the handoff's remaining free map, rather than allocate legacy PDEs. */
static int memory_initialized;
void
memory_init(void)
{
    struct amd64_boot_vm *b=configured;
    if (memory_initialized || prepared || !initial_root_matches(b,initial_vm) ||
        kinfo.mmap_size<=0 || kinfo.mmap_size>MAXMEMMAP ||
        kinfo.vm_allocated_bytes<=0 || !b->table_pages || !b->payload_pages)
        panic("native memory initialization state");
    uint64_t last=0;
    struct extent reservation={b->base,(b->table_pages+b->payload_pages)*PAGE};
    struct extent tables={b->current.base,b->current.pages*PAGE};
    for (int i=0;i<kinfo.mmap_size;++i) {
        const struct minix_amd64_boot_memory *m=&kinfo.memmap[i];
        struct extent free={m->mm_base_addr,m->mm_length};
        if (!extent_valid(free) || ((free.start|free.bytes)&(PAGE-1)) ||
            free.start<last || free.start>=LIMIT || free.bytes>LIMIT-free.start ||
            overlap(free,reservation) || overlap(free,tables))
            panic("native memory map contains reserved or invalid range");
        last=free.start+free.bytes;
        for (size_t j=0;j<b->supervisor_count;++j) {
            const struct amd64_kernel_root_span *span=&b->supervisor[j];
            if (overlap(free,(struct extent){span->phys,span->bytes}))
                panic("native memory map contains supervisor span");
        }
    }
    if (last!=kinfo.mem_high_phys)
        panic("native memory map high boundary");
    const struct amd64_native_cr3_request root={
        b->current.base,b->current.base,b->current.base,
        b->current.base+b->current.pages*PAGE,b->current.physical_bits};
    if (minix_amd64_cr3_switch(&root)!=AMD64_NATIVE_CR3_OK)
        panic("native memory root is not active");
    memory_initialized=1;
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
    if (publish_public_page(p,&b->public_page)!=OK) return EFAULT;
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
    if (!prepared || !initial_root_matches(configured,initial_vm)) return 0;
    __asm__ volatile("pushfq; popq %0; mov %%cr3,%1" :
        "=r"(flags),"=r"(cr3) :: "memory");
    return !(flags & 0x200) && cr3==configured->current.base;
}

/* VM owns allocation policy within the normalized boot free map. Only
 * its original, now inactive, root can be edited here. Neither firmware
 * memory, modules, kernel tables nor bootstrap payload are in this map.
 * A non-PCID switch flushed the VM translations before entry. The next
 * switch reloads the edited root before replying in userspace. */
static unsigned char self_frames[LIMIT/PAGE/8];
/* A cache-only frame must remain unavailable even after MFS unmaps it.
 * Keep the existing exclusive mapping bits and an independent cache pin
 * bit per physical frame. Read-only user cache leaves carry counted
 * references independently of either bit. */
static unsigned char cache_frames[LIMIT/PAGE/8];
static uint16_t cache_readers[LIMIT/PAGE];
static struct amd64_native_frame_roles frame_roles={self_frames,cache_frames,
    LIMIT/PAGE,cache_readers};
static struct pt64_vm_boot_page fork_copied[PT64_BOOT_BIND_PAGES];
static size_t fork_count;
static phys_bytes exec_frames[PT64_BOOT_BIND_PAGES];
static size_t exec_count;

void
amd64_boot_exec_reset(void)
{
    exec_count=0;
}

int
amd64_boot_exec_detach(struct proc *target, vir_bytes va, phys_bytes pa)
{
    if (!amd64_boot_exec_authorized(target,0) || exec_count==PT64_BOOT_BIND_PAGES ||
        amd64_boot_vm_self_owned_page(initial_vm,va)!=OK) return EPERM;
    struct vm_pt64_mapping leaf;
    if (vm_pt64_lookup(&configured->work->arena.pt.pt_tree,va,&leaf)!=VM_PT64_OK ||
        leaf.phys!=pa) return EINVAL;
    for (size_t i=0;i<exec_count;++i) if (exec_frames[i]==pa) return EEXIST;
    int r=amd64_boot_vm_self_map(initial_vm,va,pa,1,1);
    if (r==OK) exec_frames[exec_count++]=pa;
    return r;
}

void
amd64_boot_fork_reset(void)
{
    fork_count=0;
}

int
amd64_boot_fork_record(struct proc *parent, vir_bytes va, struct proc *vm,
    vir_bytes alias)
{
    if (amd64_boot_vm_self_owned_page(vm,alias)!=OK ||
        fork_count==PT64_BOOT_BIND_PAGES) return EFAULT;
    struct vm_pt64_mapping dest;
    phys_bytes src;
    uint64_t entry;
    if (vm_lookup(parent,va,&src,&entry)!=OK ||
        vm_pt64_lookup(&configured->work->arena.pt.pt_tree,alias,&dest)!=VM_PT64_OK ||
        (src&~(PAGE-1))==dest.phys) return EFAULT;
    unsigned prot=AMD64_ROOT_USER;
    if (entry&AMD64_BOOTSTRAP_PTE_WRITE) prot|=AMD64_ROOT_WRITE;
    if (!(entry&AMD64_BOOTSTRAP_PTE_NX)) prot|=AMD64_ROOT_EXEC;
    for (size_t i=0;i<fork_count;++i)
        if (fork_copied[i].va==va || fork_copied[i].phys==dest.phys) return EEXIST;
    fork_copied[fork_count++]=(struct pt64_vm_boot_page){va,dest.phys,prot};
    return OK;
}


/* Verify an actual writable NX page in the live VM self mapping.
 * Do not return or accept a raw physical address. */
int
amd64_boot_vm_self_owned_page(struct proc *p, vir_bytes va)
{
    if (!p || p!=initial_vm || p!=get_cpulocal_var(proc_ptr) ||
        !amd64_boot_kernel_active() || !va || (va&(PAGE-1))) return EPERM;
    struct vm_pt64_mapping leaf;
    if (vm_pt64_lookup(&configured->work->arena.pt.pt_tree,va,&leaf)!=VM_PT64_OK ||
        leaf.prot!=(VM_PT64_USER|VM_PT64_WRITE) || !leaf.phys ||
        leaf.phys>=LIMIT || (leaf.phys&(PAGE-1))) return EFAULT;
    uint64_t n=leaf.phys/PAGE;
    return amd64_frame_mapped(&frame_roles,n) &&
        !amd64_frame_cached(&frame_roles,n) &&
        !amd64_frame_readers(&frame_roles,n) ? OK : EPERM;
}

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
            if (!used || amd64_frame_cached(&frame_roles,n) ||
                amd64_frame_readers(&frame_roles,n) ||
                status!=VM_PT64_OK || old.phys!=pa+off ||
                old.prot!=prot) return EFAULT;
        } else if (!amd64_frame_available(&frame_roles,n) ||
            status!=VM_PT64_MISSING) return EEXIST;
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
    if (!remove) {
        for (size_t i=0;i<fork_count;++i)
            if (fork_copied[i].phys>=pa && fork_copied[i].phys-pa<bytes)
                fork_copied[i].phys=0;
        for (size_t i=0;i<exec_count;++i)
            if (exec_frames[i]>=pa && exec_frames[i]-pa<bytes)
                exec_frames[i]=0;
    }
    for (uint64_t off=0;off<bytes;off+=PAGE) {
        uint64_t n=(pa+off)/PAGE;
        self_frames[n/8]^=(unsigned char)(1u<<(n%8));
    }
    return OK;
}

/* Native public kernel page already exists in VM's pinned root.
 * The legacy enumeration ABI describes that page, and the reply must
 * identify the exact mapping; it cannot install an arbitrary alias. */
int
arch_phys_map(int index, phys_bytes *addr, phys_bytes *len, int *flags)
{
    if (index!=0 || !addr || !len || !flags) return EINVAL;
    if (!amd64_boot_kernel_active() ||
        get_cpulocal_var(proc_ptr)!=initial_vm) return EPERM;
    *addr=configured->public_page.phys;
    *len=PAGE;
    *flags=VMMF_USER;
    return OK;
}

int
arch_phys_map_reply(int index, vir_bytes va)
{
    if (index!=0) return EINVAL;
    if (!amd64_boot_kernel_active() ||
        get_cpulocal_var(proc_ptr)!=initial_vm) return EPERM;
    const struct amd64_kernel_public_page *page=&configured->public_page;
    phys_bytes pa;
    uint64_t leaf;
    if (va!=page->user_va || vm_lookup(initial_vm,va,&pa,&leaf)!=OK ||
        pa!=page->phys || (leaf&AMD64_BOOTSTRAP_PTE_WRITE) ||
        !(leaf&AMD64_BOOTSTRAP_PTE_NX)) return EFAULT;
    return OK;
}

/* Transient supervisor RW/NX scratch page inside the original VM root.
 * Only VM may zero RAM from its own free-map pool. Existing VM aliases,
 * bound service pages and every loader/kernel reservation are excluded.
 * No writable alias persists when the kernel returns to user mode. */
#define AMD64_BOOT_SCRATCH UINT64_C(0xffff930000000000)
int
amd64_boot_vm_phys_memset(struct proc *caller, phys_bytes start, int pattern,
    phys_bytes bytes)
{
    if (!amd64_boot_kernel_active() || caller!=initial_vm ||
        caller!=get_cpulocal_var(proc_ptr) || !amd64_boot_copy_ready(caller))
        return EPERM;
    if (!bytes) return OK;
    if (!start || start>=LIMIT || bytes>LIMIT-start) return EFAULT;
    int covered=0;
    for (int i=0;i<kinfo.mmap_size;++i) {
        const struct minix_amd64_boot_memory *m=&kinfo.memmap[i];
        if (start>=m->mm_base_addr && start-m->mm_base_addr<m->mm_length &&
            bytes<=m->mm_length-(start-m->mm_base_addr)) covered=1;
    }
    if (!covered) return EPERM;
    uint64_t first=start/PAGE, last=(start+bytes-1)/PAGE;
    for (uint64_t bit=first;bit<=last;++bit) {
        if (!amd64_frame_available(&frame_roles,bit)) return EBUSY;
    }
    struct vm_pt64 *pt=&configured->work->arena.pt.pt_tree;
    struct vm_pt64_mapping old;
    if (vm_pt64_lookup(pt,AMD64_BOOT_SCRATCH,&old)!=VM_PT64_MISSING)
        return EBUSY;
    while (bytes) {
        uint64_t page=start&~(uint64_t)(PAGE-1), off=start-page;
        size_t chunk=PAGE-off;
        if (bytes<chunk) chunk=(size_t)bytes;
        int r=vm_pt64_map(pt,AMD64_BOOT_SCRATCH,page,VM_PT64_WRITE);
        if (r!=VM_PT64_OK) return r==VM_PT64_NOMEM ? ENOMEM : EFAULT;
        if (amd64_boot_switch_copy(caller,1)!=OK) {
            if (vm_pt64_unmap(pt,AMD64_BOOT_SCRATCH,&old)!=VM_PT64_OK)
                panic("native scratch rollback");
            return EFAULT;
        }
        memset((void *)(uintptr_t)(AMD64_BOOT_SCRATCH+off),pattern,chunk);
        if (amd64_boot_switch_copy(caller,0)!=OK)
            panic("native scratch root restore");
        if (vm_pt64_unmap(pt,AMD64_BOOT_SCRATCH,&old)!=VM_PT64_OK ||
            old.phys!=page || old.prot!=VM_PT64_WRITE)
            panic("native scratch retirement");
        start+=chunk;
        bytes-=chunk;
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

/* Early UP only. The table reservation is kernel-owned. The VM never
 * supplies table words or kernel aliases. Keep successful roots pinned. */
#define SERVICE_TABLES AMD64_NATIVE_SERVICE_TABLE_PAGES
static struct service_root {
    struct pt64_vm_arena arena;
    unsigned char used[SERVICE_TABLES];
    struct proc *owner;
    endpoint_t endpoint;
    int retired;
    int exec_image;
    int fork_image; /* Committed ordinary PM fork, distinct from exec. */
    /* Nonzero only for a separately allocated private root. */
    size_t private_offset;
    vir_bytes service_heap_limit, service_heap_end;
    struct stackframe_s frame;
} services[NR_PROCS];
/* Two alternating slots per admitted process. A predecessor stays pinned
 * until final SYS_EXEC publishes the new register frame. The serialized
 * in-flight exec transaction remains singular. */
static struct service_root exec_replacements[NR_PROCS];
/* SYS_CLEAR retires the kernel root before VM_EXIT releases its private
 * inventory. Keep the exact dead generation and root until VM confirms
 * that release, so a free kernel slot alone cannot authorize recycling. */
static struct native_exit_receipt {
    endpoint_t endpoint;
    phys_bytes root;
    uint32_t count;
    int checked;
} exit_receipts[NR_PROCS];
/* Bounded kernel-owned journal for exact cleared-root inventories. No
 * allocation or fallible metadata work is done after the root is retired. */
#define NATIVE_EXIT_JOURNAL_PAGES (4u*PT64_BOOT_BIND_PAGES)
_Static_assert(NR_PROCS<65535u,"exit journal owner capacity");
static struct pt64_vm_boot_page exit_journal[NATIVE_EXIT_JOURNAL_PAGES];
static unsigned char exit_journal_role[NATIVE_EXIT_JOURNAL_PAGES];
static uint16_t exit_journal_owner[NATIVE_EXIT_JOURNAL_PAGES];
/* Per-generation completion survives the final register transaction and
 * the later SYS_CLEAR, until the VM acknowledges the detached image. */
static struct native_exec_receipt {
    struct pt64_exec_retirement_receipt_request identity;
    endpoint_t endpoint;
    int completed,checked;
} exec_receipts[NR_PROCS];
static uint64_t last_exec_transaction;

static size_t released_root_offsets[2*NR_PROCS];
static struct amd64_native_root_pool released_roots={
    released_root_offsets,0,__arraycount(released_root_offsets)};

static int
private_root_offset_valid(const struct amd64_boot_vm *b, size_t off)
{
    if (!off || off%PAGE || off/PAGE<b->table_pages ||
        b->next_payload>b->payload_pages) return 0;
    const size_t page=off/PAGE-b->table_pages;
    return page<=b->next_payload && SERVICE_TABLES<=b->next_payload-page;
}

/* Select but do not consume a reservation until the ordinary root commit
 * succeeds. Failed admission leaves the reservation available. */
static int
private_root_candidate(struct amd64_boot_vm *b, size_t *off)
{
    if (b->next_payload>b->payload_pages ||
        released_roots.count>released_roots.capacity) return EFAULT;
    if (released_roots.count) {
        if (!amd64_native_root_pool_peek(&released_roots,off) ||
            !private_root_offset_valid(b,*off)) return EFAULT;
        return OK;
    }
    if (b->payload_pages-b->next_payload<SERVICE_TABLES) return ENOMEM;
    if (b->table_pages>SIZE_MAX/PAGE ||
        b->next_payload>SIZE_MAX/PAGE-b->table_pages) return EFAULT;
    *off=(b->table_pages+b->next_payload)*PAGE;
    return OK;
}

static void
private_root_commit(struct amd64_boot_vm *b, struct service_root *slot,size_t off)
{
    if (slot->private_offset) panic("native dynamic root reservation occupied");
    if (released_roots.count) {
        if (!amd64_native_root_pool_take(&released_roots,off))
            panic("native dynamic root reservation changed");
#ifdef MINIX_AMD64_REAL_RUNCOM_CHECK
        extern void amd64_test_native_root_recycled(void);
        amd64_test_native_root_recycled();
#endif
    } else {
        if (b->next_payload>b->payload_pages ||
            SERVICE_TABLES>b->payload_pages-b->next_payload ||
            off!=(b->table_pages+b->next_payload)*PAGE)
            panic("native dynamic root reservation exhausted");
        b->next_payload+=SERVICE_TABLES;
    }
    slot->private_offset=off;
}
/* Independent kernel classification of the previous image. Keep the
 * role with its checked VA/PA/protection identity across final exec. */
enum native_retire_role {
    NATIVE_RETIRE_OWNED=PT64_EXEC_PREVIOUS_OWNED,
    NATIVE_RETIRE_BORROWED=PT64_EXEC_PREVIOUS_BORROWED
};
static struct {
    endpoint_t endpoint;
    vir_bytes pc, sp, ps;
    struct service_root *prior;
    size_t previous_count;
    uint64_t transaction;
    struct pt64_vm_boot_page previous[PT64_BOOT_BIND_PAGES];
    unsigned char previous_role[PT64_BOOT_BIND_PAGES];
    int pending;
} exec_start;

static int service_matches(struct proc *p);

static struct service_root *
service_slot(struct proc *p)
{
    struct service_root *replacement=&exec_replacements[p->p_nr];
    if (replacement->owner==p && replacement->endpoint==p->p_endpoint)
        return replacement;
    return &services[p->p_nr];
}

/* Snapshot a private root only from the kernel's own reservation and
 * validate its complete payload inventory before any retirement. The
 * shared public page is never owned by an individual process. */
static int
private_root_retire_preflight(struct service_root *slot,
    struct amd64_kernel_user_leaf *leaves, unsigned char *roles, size_t *count)
{
    struct amd64_boot_vm *b=configured;
    if (!slot || !private_root_offset_valid(b,slot->private_offset) ||
        slot->arena.base!=b->base+slot->private_offset ||
        slot->arena.words!=(uint64_t *)(b->alias+slot->private_offset))
        return EFAULT;
    const struct amd64_kernel_root root={slot->arena.base,slot->arena.words,
        SERVICE_TABLES,b->current.physical_bits};
    size_t n;
    int r=amd64_kernel_snapshot_user(&root,b->work->seen,
        sizeof(b->work->seen),leaves,PT64_BOOT_BIND_PAGES+1,&n);
    if (r!=OK || n<2) return EFAULT;
    const struct amd64_kernel_user_leaf *pub=&leaves[--n];
    if (pub->va!=b->public_page.user_va || pub->phys!=b->public_page.phys ||
        pub->prot!=AMD64_ROOT_USER) return EFAULT;
    for (size_t i=0;i<n;++i) {
        phys_bytes pa=leaves[i].phys;
        uint64_t bit=pa/PAGE;
        if (!pa || pa>=LIMIT || (pa&(PAGE-1)) || pa==pub->phys) return EFAULT;
        unsigned readers=amd64_frame_readers(&frame_roles,bit);
        if (readers) {
            roles[i]=NATIVE_RETIRE_BORROWED;
            /* Only admitted user cache leaves can share these frames.
             * Count every alias in this root, including duplicate PAs. */
            if ((!slot->exec_image && !slot->fork_image) ||
                leaves[i].prot!=AMD64_ROOT_USER ||
                leaves[i].va<MINIX_AMD64_USER_ANON_BASE ||
                leaves[i].va>=MINIX_AMD64_USER_ANON_END) return EFAULT;
            size_t refs=1;
            for (size_t j=0;j<i;++j) if (leaves[j].phys==pa) ++refs;
            if (refs>readers) return EFAULT;
        } else {
            roles[i]=NATIVE_RETIRE_OWNED;
            if (!amd64_frame_mapped(&frame_roles,bit) ||
                amd64_frame_cached(&frame_roles,bit)) return EFAULT;
            for (size_t j=0;j<i;++j)
                if (leaves[j].phys==pa) return EFAULT;
        }
    }
    if (!amd64_native_root_pool_can_add(&released_roots,
        &slot->private_offset,1)) return EBUSY;
    *count=n;
    return OK;
}

static int
private_root_inventory_matches(const struct amd64_kernel_user_leaf *live,
    size_t count,const struct pt64_vm_boot_page *expected,size_t expected_count)
{
    if (!live || !expected || !count || count>PT64_BOOT_BIND_PAGES ||
        count!=expected_count) return 0;
    for (size_t i=0;i<count;++i)
        if (live[i].va!=expected[i].va || live[i].phys!=expected[i].phys ||
            live[i].prot!=expected[i].prot) return 0;
    return 1;
}

/* Count independently classified resident leaves. A borrowed leaf owns
 * a read reference, not the physical cache frame. The existing exec
 * admission restriction is enforced separately from this accounting. */
static int private_root_retirement_counts(const unsigned char *roles,
    size_t count, uint32_t *owned, uint32_t *borrowed)
{
    if (!roles || !count || count>PT64_BOOT_BIND_PAGES) return EFAULT;
    uint32_t o=0,b=0;
    for (size_t i=0;i<count;++i) {
        if (roles[i]==NATIVE_RETIRE_OWNED) ++o;
        else if (roles[i]==NATIVE_RETIRE_BORROWED) ++b;
        else return EFAULT;
    }
    if (!o) return EFAULT;
    *owned=o;
    *borrowed=b;
    return OK;
}

/* Retain the kernel-owned snapshot in VA order before clearing a root.
 * Exhaustion or an existing journal leaves the live root unchanged. */
static int native_exit_journal_reserve(int slot,
    const struct amd64_kernel_user_leaf *leaves,const unsigned char *roles,
    size_t count)
{
    if (slot<NR_BOOT_MODULES || slot>=NR_PROCS || !leaves || !roles ||
        !count || count>PT64_BOOT_BIND_PAGES) return EINVAL;
    uint16_t owner=slot+1;
    size_t available=0;
    for (size_t i=0;i<NATIVE_EXIT_JOURNAL_PAGES;++i) {
        if (exit_journal_owner[i]==owner) return EBUSY;
        if (!exit_journal_owner[i]) ++available;
    }
    if (available<count) return ENOMEM;
    size_t copied=0;
    for (size_t i=0;i<NATIVE_EXIT_JOURNAL_PAGES && copied<count;++i) {
        if (exit_journal_owner[i]) continue;
        const struct amd64_kernel_user_leaf *leaf=&leaves[copied];
        exit_journal[i]=(struct pt64_vm_boot_page){leaf->va,leaf->phys,leaf->prot};
        exit_journal_role[i]=roles[copied++];
        exit_journal_owner[i]=owner;
    }
    return OK;
}

static int native_exit_journal_matches(int slot,
    const struct pt64_exit_retirement_request *req)
{
    uint16_t owner=slot+1;
    size_t seen=0;
    for (size_t i=0;i<NATIVE_EXIT_JOURNAL_PAGES;++i) {
        if (exit_journal_owner[i]!=owner) continue;
        if (seen>=req->count) return EFAULT;
        const struct pt64_vm_boot_page *a=&exit_journal[i];
        const struct pt64_vm_boot_page *b=&req->pages[seen];
        if (a->va!=b->va || a->phys!=b->phys || a->prot!=b->prot ||
            exit_journal_role[i]!=req->role[seen]) return EFAULT;
        ++seen;
    }
    return seen==req->count?OK:EFAULT;
}

static void native_exit_journal_release(int slot)
{
    uint16_t owner=slot+1;
    for (size_t i=0;i<NATIVE_EXIT_JOURNAL_PAGES;++i) {
        if (exit_journal_owner[i]!=owner) continue;
        memset(&exit_journal[i],0,sizeof(exit_journal[i]));
        exit_journal_role[i]=0;
        exit_journal_owner[i]=0;
    }
}

/* Called only after the detached root and every payload leaf have passed
 * preflight and no CPU or process can use the old root. */
static void
private_root_retire(struct service_root *slot,
    const struct amd64_kernel_user_leaf *leaves,const unsigned char *roles,size_t count)
{
    size_t off=slot->private_offset;
    memset(slot->arena.words,0,SERVICE_TABLES*PAGE);
    for (size_t i=0;i<count;++i) {
        uint64_t bit=leaves[i].phys/PAGE;
        if (roles[i]==NATIVE_RETIRE_BORROWED) {
            if (!amd64_frame_unshare(&frame_roles,bit))
                panic("native shared root retirement invariant");
        } else {
            if (roles[i]!=NATIVE_RETIRE_OWNED ||
                amd64_frame_readers(&frame_roles,bit) ||
                amd64_frame_cached(&frame_roles,bit) ||
                !amd64_frame_mapped(&frame_roles,bit))
                panic("native exclusive root retirement invariant");
            self_frames[bit/8]&=(unsigned char)~(1u<<(bit%8));
        }
    }
    memset(slot,0,sizeof(*slot));
    if (!amd64_native_root_pool_add(&released_roots,&off,1))
        panic("native dynamic root reservation release invariant");
}

int
amd64_boot_bind_service(struct proc *p, const struct pt64_boot_bind *req)
{
    static struct amd64_kernel_root_span manifest[AMD64_ADMISSION_MAX_SPANS];
    static struct vm_pt64_user_page user[PT64_SERVICE_BIND_PAGES];
    static struct amd64_kernel_user_leaf snapshot[PT64_SERVICE_BIND_PAGES+1];
    static struct vm_pt64_undo undo[PT64_SERVICE_BIND_PAGES*VM_PT64_UNDO_PER_PAGE];
    static struct vm_pt64_page allocated[PT64_SERVICE_BIND_PAGES*VM_PT64_ALLOC_PER_PAGE];
    const struct vm_pt64_workspace space={undo,__arraycount(undo),
        allocated,__arraycount(allocated)};
    _Static_assert(PT64_SERVICE_BIND_PAGES+AMD64_ROOT_MAX_SPANS==
        AMD64_ADMISSION_MAX_SPANS,"service admission capacity");
    struct amd64_boot_vm *b=configured;
    if (!p || !req || !amd64_boot_kernel_active() ||
        get_cpulocal_var(proc_ptr)!=initial_vm || p->p_nr<0 ||
        p->p_nr>=NR_BOOT_MODULES || p->p_nr==VM_PROC_NR ||
        !RTS_ISSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT) ||
        !p->p_seg.fpu_state || p->p_seg.p_cr3) return EINVAL;
    struct service_root *slot=&services[p->p_nr];
    if (slot->owner || slot->retired) return EBUSY;
    const struct boot_image *ip=NULL;
    for (int i=0;i<NR_BOOT_MODULES;i++) {
        const struct boot_image *candidate=&kinfo.boot_procs[NR_TASKS+i];
        if (candidate->proc_nr==p->p_nr) ip=candidate;
    }
    const struct pt64_vm_boot_service *s=&req->service;
    size_t n=s->image.page_count, count=b->supervisor_count;
    if (!ip || ip->endpoint!=p->p_endpoint || !ip->len || !n ||
        n>PT64_SERVICE_BIND_PAGES || s->image.stack_high!=kinfo.user_sp ||
        s->sp<s->image.stack_low || s->sp>=s->ps_strings ||
        s->ps_strings>=s->image.stack_high) return EINVAL;
    vir_bytes heap_end=0;
    if (MINIX_AMD64_BOOT_ALLOC_SERVICE(p->p_nr)) {
        if (!req->service_heap_limit || (req->service_heap_limit&(PAGE-1)) ||
            req->service_heap_limit>=MINIX_AMD64_BOOT_ANON_BASE ||
            MINIX_AMD64_BOOT_HEAP_GROWTH>MINIX_AMD64_BOOT_ANON_BASE-req->service_heap_limit ||
            req->service_heap_limit>=s->image.stack_low ||
            MINIX_AMD64_BOOT_HEAP_GROWTH+PAGE>s->image.stack_low-req->service_heap_limit)
            return EINVAL;
        heap_end=req->service_heap_limit+MINIX_AMD64_BOOT_HEAP_GROWTH;
    } else if (req->service_heap_limit) return EINVAL;
    if (b->next_payload>b->payload_pages ||
        b->payload_pages-b->next_payload<SERVICE_TABLES) return ENOMEM;
    struct amd64_boot_vm_workspace *w=b->work;
    memcpy(manifest,b->supervisor,count*sizeof(*b->supervisor));
    int pc=0,sp=0,ps=0,heap_tail=0;
    for (size_t i=0;i<n;i++) {
        const struct pt64_vm_boot_page *q=&req->pages[i];
        if (i && req->pages[i-1].va>=q->va) return EINVAL;
        if (MINIX_AMD64_BOOT_ALLOC_SERVICE(p->p_nr)) {
            if ((q->va>=MINIX_AMD64_BOOT_ANON_BASE &&
                 q->va<MINIX_AMD64_BOOT_ANON_END) ||
                (q->va>=req->service_heap_limit && q->va<heap_end))
                return EINVAL;
            if (q->va==req->service_heap_limit-PAGE &&
                q->prot==(AMD64_ROOT_USER|AMD64_ROOT_WRITE)) heap_tail=1;
        }
        if (!q->va || !q->phys || ((q->va|q->phys)&(PAGE-1)) ||
            q->va>=kinfo.user_end || PAGE>kinfo.user_end-q->va ||
            q->phys>=LIMIT || (q->prot!=AMD64_ROOT_USER &&
            q->prot!=(AMD64_ROOT_USER|AMD64_ROOT_WRITE) &&
            q->prot!=(AMD64_ROOT_USER|AMD64_ROOT_EXEC))) return EINVAL;
        uint64_t bit=q->phys/PAGE;
        if (!amd64_frame_available(&frame_roles,bit)) return EBUSY;
        int valid=0;
        for (int j=0;j<kinfo.mmap_size;j++) {
            const struct minix_amd64_boot_memory *m=&kinfo.memmap[j];
            if (q->phys>=m->mm_base_addr &&
                q->phys+PAGE<=m->mm_base_addr+m->mm_length) valid=1;
        }
        if (!valid) return EPERM;
        user[i]=(struct vm_pt64_user_page){q->va,q->phys,q->prot};
        for (size_t j=0;j<i;j++)
            if (q->va==req->pages[j].va || q->phys==req->pages[j].phys)
                return EEXIST;
        if (q->prot&AMD64_ROOT_EXEC) pc|=s->image.pc/PAGE==q->va/PAGE;
        if (q->prot&AMD64_ROOT_WRITE) {
            sp|=s->sp/PAGE==q->va/PAGE;
            ps|=s->ps_strings/PAGE==q->va/PAGE;
        }
        struct amd64_kernel_root_span *prev=&manifest[count-1];
        if (prev->prot==q->prot && prev->va+prev->bytes==q->va &&
            prev->phys+prev->bytes==q->phys) {
            prev->bytes+=PAGE;
            continue;
        }
        if (count==AMD64_ADMISSION_MAX_SPANS) return E2BIG;
        manifest[count++]=(struct amd64_kernel_root_span){
            q->va,q->phys,PAGE,q->prot};
    }
    if (!pc || !sp || !ps || (MINIX_AMD64_BOOT_ALLOC_SERVICE(p->p_nr) && !heap_tail))
        return EACCES;
    size_t off=(b->table_pages+b->next_payload)*PAGE;
    struct pt64_vm_arena *a=&slot->arena;
    memset(a,0,sizeof(*a));
    int r=pt64_vm_arena_create(a,b->base+off,b->current.physical_bits,
        (uint64_t *)(b->alias+off),SERVICE_TABLES,slot->used,sizeof(slot->used));
    if (r!=OK) return r;
    /* The VM's canonical user list is already checked against the
     * boot memory map here. Build the supervisor portion as before,
     * then insert user leaves as one transaction in the owned arena. */
    for (size_t i=0;i<b->supervisor_count;i++) {
        const struct amd64_kernel_root_span *m=&manifest[i];
        for (size_t j=0;j<m->bytes;j+=PAGE) {
            int status=vm_pt64_map(&a->pt.pt_tree,m->va+j,m->phys+j,m->prot);
            if (status!=VM_PT64_OK) {
                r=status==VM_PT64_NOMEM ? ENOMEM : EFAULT;
                goto discard;
            }
        }
    }
    int status=vm_pt64_insert_user_pages(&a->pt.pt_tree,user,n,&space);
    if (status!=VM_PT64_OK) {
        r=status==VM_PT64_NOMEM ? ENOMEM : EFAULT;
        goto discard;
    }
    if (count==AMD64_ADMISSION_MAX_SPANS) { r=E2BIG; goto discard; }
    r=map_public_page(&a->pt.pt_tree,&b->public_page,&manifest[count]);
    if (r!=OK) goto discard;
    ++count;
    if (pt64_vm_seal(&a->pt)!=OK) {
        r=EFAULT;
        goto discard;
    }
    const struct amd64_kernel_root root={
        a->base,a->words,a->pages,b->current.physical_bits};
    size_t captured;
    r=amd64_kernel_snapshot_user(&root,w->seen,sizeof(w->seen),snapshot,
        __arraycount(snapshot),&captured);
    if (r!=OK) goto discard;
    if (captured!=n+1 || snapshot[n].va!=b->public_page.user_va ||
        snapshot[n].phys!=b->public_page.phys ||
        snapshot[n].prot!=AMD64_ROOT_USER) { r=EFAULT; goto discard; }
    for (size_t i=0;i<n;++i)
        if (snapshot[i].va!=user[i].va || snapshot[i].phys!=user[i].phys ||
            snapshot[i].prot!=user[i].prot) { r=EFAULT; goto discard; }
    r=amd64_kernel_admit_root_public(p,&root,manifest,count,&b->public_page,
        w->seen,sizeof(w->seen));
    if (r!=OK) goto discard;
    b->next_payload+=SERVICE_TABLES;
    for (size_t i=0;i<n;i++) {
        uint64_t bit=req->pages[i].phys/PAGE;
        self_frames[bit/8]|=(unsigned char)(1u<<(bit%8));
    }
    arch_proc_init(p,s->image.pc,s->sp,s->ps_strings,(char *)ip->proc_name);
    slot->owner=p;
    slot->endpoint=p->p_endpoint;
    slot->frame=p->p_reg;
    slot->service_heap_limit=req->service_heap_limit;
    slot->service_heap_end=heap_end;
    return OK;
discard:
    /* Admission publishes only on success. No CPU has used this root;
     * return the still-uncommitted table reservation to its original
     * boot-private state. Do not release or mutate any payload frame. */
    memset(a->words,0,SERVICE_TABLES*PAGE);
    memset(slot,0,sizeof(*slot));
    return r;
}

/* The live parent root independently determines which resident leaves
 * require an owned child copy. A verified borrowed read-only file leaf
 * is left absent in the child; no physical alias is created by fork. */
static int native_fork_parent_copy_plan(struct proc *parent,
    const struct amd64_kernel_user_leaf *leaves,size_t count,
    size_t *indices,size_t *owned)
{
    if (!count || count>PT64_BOOT_BIND_PAGES) return EFAULT;
    size_t n=0;
    for (size_t i=0;i<count;++i) {
        const struct amd64_kernel_user_leaf *leaf=&leaves[i];
        if (!leaf->phys || leaf->phys>=LIMIT || leaf->phys%PAGE) return EFAULT;
        uint64_t bit=leaf->phys/PAGE;
        unsigned readers=amd64_frame_readers(&frame_roles,bit);
        if (readers) {
            if (parent->p_nr<NR_BOOT_MODULES || leaf->prot!=AMD64_ROOT_USER ||
                leaf->va<MINIX_AMD64_USER_ANON_BASE ||
                leaf->va>=MINIX_AMD64_USER_ANON_END) return EFAULT;
            size_t refs=1;
            for (size_t j=0;j<i;++j) if (leaves[j].phys==leaf->phys) ++refs;
            if (refs>readers) return EFAULT;
            continue;
        }
        if (parent->p_nr>=NR_BOOT_MODULES &&
            (!amd64_frame_mapped(&frame_roles,bit) ||
             amd64_frame_cached(&frame_roles,bit))) return EFAULT;
        indices[n++]=i;
    }
    if (!n) return EFAULT;
    *owned=n;
    return OK;
}

/* Commit one actual PM-requested first-generation user fork. All
 * allocation and manifest validation precede creation of the kernel
 * process slot. The common fork handler and ordinary scheduler remain
 * authoritative; no independent runnable path is introduced. */
int
amd64_boot_commit_fork(struct proc *parent, const struct pt64_fork_bind *req,
    endpoint_t *child, vir_bytes *msgaddr)
{
    static struct amd64_kernel_root_span manifest[AMD64_ADMISSION_MAX_SPANS];
    static struct vm_pt64_user_page user[PT64_BOOT_BIND_PAGES];
    static struct amd64_kernel_user_leaf snapshot[PT64_BOOT_BIND_PAGES+1];
    static struct vm_pt64_undo undo[PT64_BOOT_BIND_PAGES*VM_PT64_UNDO_PER_PAGE];
    static struct vm_pt64_page allocated[PT64_BOOT_BIND_PAGES*VM_PT64_ALLOC_PER_PAGE];
    const struct vm_pt64_workspace space={undo,__arraycount(undo),
        allocated,__arraycount(allocated)};
    _Static_assert(PT64_BOOT_BIND_PAGES+AMD64_ROOT_MAX_SPANS<=
        AMD64_ADMISSION_MAX_SPANS,"service admission capacity");
    struct amd64_boot_vm *b=configured;
    if (!req || !child || !msgaddr ||
        !amd64_boot_fork_authorized(parent,req->child_slot) ||
        !GET_BIT(priv(initial_vm)->s_k_call_mask,SYS_FORK-KERNEL_CALL))
        return EPERM;
    size_t n=req->count, count=b->supervisor_count;
    struct proc *p=proc_addr(req->child_slot);
    struct service_root *slot=&services[req->child_slot];
    struct service_root *replacement=&exec_replacements[req->child_slot];
    if (exit_receipts[req->child_slot].root ||
        exec_receipts[req->child_slot].identity.transaction ||
        slot->owner || slot->retired || slot->private_offset ||
        replacement->owner || replacement->retired || replacement->private_offset ||
        !p->p_seg.fpu_state) return EBUSY;
    if (!n || n>PT64_BOOT_BIND_PAGES || n!=fork_count)
        return EINVAL;
    struct amd64_boot_vm_workspace *w=b->work;
    const struct amd64_kernel_root pr={parent->p_seg.p_cr3,
        parent->p_seg.p_cr3_v,parent->p_seg.p_cr3_pages,parent->p_seg.p_cr3_phys_bits};
    size_t parent_count;
    int r=amd64_kernel_snapshot_user(&pr,w->seen,sizeof(w->seen),snapshot,
        __arraycount(snapshot),&parent_count);
    if (r!=OK || parent_count<2 || snapshot[parent_count-1].va!=b->public_page.user_va ||
        snapshot[parent_count-1].phys!=b->public_page.phys ||
        snapshot[parent_count-1].prot!=AMD64_ROOT_USER) return EFAULT;
    --parent_count;
    static size_t parent_owned[PT64_BOOT_BIND_PAGES];
    size_t owned_count;
    if (native_fork_parent_copy_plan(parent,snapshot,parent_count,parent_owned,
            &owned_count)!=OK || owned_count!=n) return EFAULT;
    memcpy(manifest,b->supervisor,count*sizeof(*b->supervisor));
    int pc=0,sp=0,mail_start=0,mail_end=0;
    vir_bytes mail=parent->p_delivermsg_vir;
    if (!mail || mail>=kinfo.user_end || sizeof(message)>kinfo.user_end-mail)
        return EINVAL;
    for (size_t i=0;i<n;++i) {
        const struct pt64_vm_boot_page *q=&req->pages[i];
        if (!q->va || !q->phys || ((q->va|q->phys)&(PAGE-1)) ||
            q->va!=snapshot[parent_owned[i]].va || q->prot!=snapshot[parent_owned[i]].prot ||
            q->va!=fork_copied[i].va || q->phys!=fork_copied[i].phys ||
            q->prot!=fork_copied[i].prot || q->phys>=LIMIT ||
            (q->prot!=AMD64_ROOT_USER && q->prot!=(AMD64_ROOT_USER|AMD64_ROOT_WRITE) &&
             q->prot!=(AMD64_ROOT_USER|AMD64_ROOT_EXEC))) return EINVAL;
        uint64_t bit=q->phys/PAGE;
        if (!amd64_frame_available(&frame_roles,bit)) return EBUSY;
        for (size_t j=0;j<parent_count;++j)
            if (q->phys==snapshot[j].phys) return EEXIST;
        for (size_t j=0;j<i;++j)
            if (q->phys==req->pages[j].phys) return EEXIST;
        user[i]=(struct vm_pt64_user_page){q->va,q->phys,q->prot};
        if (q->prot&AMD64_ROOT_EXEC) pc|=parent->p_reg.pc/PAGE==q->va/PAGE;
        if (q->prot&AMD64_ROOT_WRITE) {
            sp|=parent->p_reg.sp/PAGE==q->va/PAGE;
            mail_start|=mail/PAGE==q->va/PAGE;
            mail_end|=(mail+sizeof(message)-1)/PAGE==q->va/PAGE;
        }
        struct amd64_kernel_root_span *prev=&manifest[count-1];
        if (prev->prot==q->prot && prev->va+prev->bytes==q->va &&
            prev->phys+prev->bytes==q->phys) {
            prev->bytes+=PAGE;
            continue;
        }
        if (count==AMD64_ADMISSION_MAX_SPANS) return E2BIG;
        manifest[count++]=(struct amd64_kernel_root_span){q->va,q->phys,PAGE,q->prot};
    }
    if (!pc || !sp || !mail_start || !mail_end) return EACCES;
    size_t off;
    r=private_root_candidate(b,&off);
    if (r!=OK) return r;
    struct pt64_vm_arena *a=&slot->arena;
    memset(a,0,sizeof(*a));
    r=pt64_vm_arena_create(a,b->base+off,b->current.physical_bits,
        (uint64_t *)(b->alias+off),SERVICE_TABLES,slot->used,sizeof(slot->used));
    if (r!=OK) return r;
    /* The VM's canonical user list is already checked against the
     * boot memory map here. Build the supervisor portion as before,
     * then insert user leaves as one transaction in the owned arena. */
    for (size_t i=0;i<b->supervisor_count;i++) {
        const struct amd64_kernel_root_span *m=&manifest[i];
        for (size_t j=0;j<m->bytes;j+=PAGE) {
            int status=vm_pt64_map(&a->pt.pt_tree,m->va+j,m->phys+j,m->prot);
            if (status!=VM_PT64_OK) {
                r=status==VM_PT64_NOMEM ? ENOMEM : EFAULT;
                goto discard;
            }
        }
    }
    int status=vm_pt64_insert_user_pages(&a->pt.pt_tree,user,n,&space);
    if (status!=VM_PT64_OK) {
        r=status==VM_PT64_NOMEM ? ENOMEM : EFAULT;
        goto discard;
    }
    if (count==AMD64_ADMISSION_MAX_SPANS) { r=E2BIG; goto discard; }
    r=map_public_page(&a->pt.pt_tree,&b->public_page,&manifest[count]);
    if (r!=OK) goto discard;
    ++count;
    if (pt64_vm_seal(&a->pt)!=OK) {
        r=EFAULT;
        goto discard;
    }
    const struct amd64_kernel_root root={
        a->base,a->words,a->pages,b->current.physical_bits};
    size_t captured;
    r=amd64_kernel_snapshot_user(&root,w->seen,sizeof(w->seen),snapshot,
        __arraycount(snapshot),&captured);
    if (r!=OK) goto discard;
    if (captured!=n+1 || snapshot[n].va!=b->public_page.user_va ||
        snapshot[n].phys!=b->public_page.phys ||
        snapshot[n].prot!=AMD64_ROOT_USER) { r=EFAULT; goto discard; }
    for (size_t i=0;i<n;++i)
        if (snapshot[i].va!=user[i].va || snapshot[i].phys!=user[i].phys ||
            snapshot[i].prot!=user[i].prot) { r=EFAULT; goto discard; }
    r=amd64_kernel_validate_root_public(&root,manifest,count,&b->public_page,
        w->seen,sizeof(w->seen));
    if (r!=OK) goto discard;
    message fork;
    memset(&fork,0,sizeof(fork));
    fork.m_lsys_krn_sys_fork.endpt=parent->p_endpoint;
    fork.m_lsys_krn_sys_fork.slot=req->child_slot;
    fork.m_lsys_krn_sys_fork.flags=PFF_VMINHIBIT;
    r=do_fork(initial_vm,&fork);
    if (r!=OK) goto discard;
    RTS_SET(p,RTS_BOOTINHIBIT);
    if (p->p_endpoint!=fork.m_krn_lsys_sys_fork.endpt ||
        fork.m_krn_lsys_sys_fork.msgaddr!=mail ||
        priv(p)!=priv_addr(USER_PRIV_ID) || (priv(p)->s_flags&SYS_PROC) ||
        !RTS_ISSET(p,RTS_RECEIVING|RTS_NO_QUANTUM|RTS_VMINHIBIT) ||
        amd64_kernel_admit_root_public(p,&root,manifest,count,&b->public_page,
            w->seen,sizeof(w->seen))!=OK)
        panic("native fork root publication invariant");
    private_root_commit(b,slot,off);
    for (size_t i=0;i<n;++i) {
        uint64_t bit=req->pages[i].phys/PAGE;
        self_frames[bit/8]|=(unsigned char)(1u<<(bit%8));
    }
    slot->owner=p;
    slot->endpoint=p->p_endpoint;
    slot->fork_image=1;
    slot->frame=p->p_reg;
    *child=p->p_endpoint;
    *msgaddr=mail;
    amd64_boot_fork_reset();
    RTS_UNSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT);
    return OK;
discard:
    memset(a->words,0,SERVICE_TABLES*PAGE);
    memset(&slot->arena,0,sizeof(slot->arena));
    return r;
}

/* Commit a fully staged executable only after ordinary PM accepted the
 * VFS newexec request. All old and new roots remain kernel-owned, and
 * the target remains blocked until common SYS_EXEC installs its frame. */
int
amd64_boot_commit_exec(struct proc *p, const struct pt64_exec_bind *req)
{
    static struct amd64_kernel_root_span manifest[AMD64_ADMISSION_MAX_SPANS];
    static struct vm_pt64_user_page user[PT64_BOOT_BIND_PAGES];
    static struct amd64_kernel_user_leaf snapshot[PT64_BOOT_BIND_PAGES+1];
    static struct vm_pt64_undo undo[PT64_BOOT_BIND_PAGES*VM_PT64_UNDO_PER_PAGE];
    static struct vm_pt64_page allocated[PT64_BOOT_BIND_PAGES*VM_PT64_ALLOC_PER_PAGE];
    const struct vm_pt64_workspace space={undo,__arraycount(undo),
        allocated,__arraycount(allocated)};
    _Static_assert(PT64_BOOT_BIND_PAGES+AMD64_ROOT_MAX_SPANS<=
        AMD64_ADMISSION_MAX_SPANS,"service admission capacity");
    struct amd64_boot_vm *b=configured;
    if (!req || !p || p->p_nr<NR_BOOT_MODULES || p->p_nr>=NR_PROCS ||
        p!=proc_addr(p->p_nr) || !amd64_boot_exec_authorized(p,1) ||
        exec_start.pending) return EPERM;
    struct service_root *prior=service_slot(p);
    struct service_root *slot=prior==&services[p->p_nr] ?
        &exec_replacements[p->p_nr] : &services[p->p_nr];
    if (slot->owner || slot->retired || slot->private_offset) return EPERM;
    struct native_exec_receipt *receipt=&exec_receipts[p->p_nr];
    if (receipt->identity.transaction || !req->transaction ||
        req->transaction<=last_exec_transaction) return EBUSY;
    const struct pt64_vm_boot_service *svc=&req->service;
    size_t n=svc->image.page_count, count=b->supervisor_count;
    if (!n || n>PT64_BOOT_BIND_PAGES || n!=exec_count ||
        svc->image.stack_high!=kinfo.user_sp || svc->sp<svc->image.stack_low ||
        svc->sp>=svc->ps_strings || svc->ps_strings>=svc->image.stack_high ||
        sizeof(struct ps_strings)>svc->image.stack_high-svc->ps_strings) return EINVAL;
    if (prior->owner!=p || prior->endpoint!=p->p_endpoint || prior->retired)
        return EBUSY;
    struct amd64_boot_vm_workspace *w=b->work;
    const struct amd64_kernel_root old={p->p_seg.p_cr3,p->p_seg.p_cr3_v,
        p->p_seg.p_cr3_pages,p->p_seg.p_cr3_phys_bits};
    static unsigned char previous_role[PT64_BOOT_BIND_PAGES];
    size_t old_count;
    if (!service_matches(p) || req->previous_root!=prior->arena.base ||
        req->previous_root!=p->p_seg.p_cr3) return EFAULT;
    int r=private_root_retire_preflight(prior,snapshot,previous_role,&old_count);
    if (r!=OK) return r;
    /* Cross-check the VM's accounting with the kernel-owned live root.
     * The old image must remain untouched for any mismatch. */
    if (!private_root_inventory_matches(snapshot,old_count,req->previous,
        req->previous_count) || memcmp(previous_role,req->previous_role,old_count))
        return EFAULT;
    /* The independently matched roles are retained until final SYS_EXEC,
     * then the exact completed retirement receipt is checked by VM.
     * Borrowed leaves retire a reference, not the underlying cache owner. */
    uint32_t old_owned,old_borrowed;
    if (private_root_retirement_counts(previous_role,old_count,&old_owned,
            &old_borrowed)!=OK) return EFAULT;
    memcpy(manifest,b->supervisor,count*sizeof(*b->supervisor));
    int pc=0,sp=0,ps=0,ps_end=0;
    for (size_t i=0;i<n;++i) {
        const struct pt64_vm_boot_page *q=&req->pages[i];
        if (!q->va || !q->phys || ((q->va|q->phys)&(PAGE-1)) ||
            (i && req->pages[i-1].va>=q->va) || q->va>=kinfo.user_end ||
            PAGE>kinfo.user_end-q->va || q->phys>=LIMIT ||
            (q->prot!=AMD64_ROOT_USER && q->prot!=(AMD64_ROOT_USER|AMD64_ROOT_WRITE) &&
             q->prot!=(AMD64_ROOT_USER|AMD64_ROOT_EXEC))) return EINVAL;
        int receipt=0;
        for (size_t j=0;j<exec_count;++j) receipt+=exec_frames[j]==q->phys;
        if (receipt!=1) return EPERM;
        uint64_t bit=q->phys/PAGE;
        if (!amd64_frame_available(&frame_roles,bit)) return EBUSY;
        for (size_t j=0;j<old_count;++j)
            if (q->phys==snapshot[j].phys) return EEXIST;
        for (size_t j=0;j<i;++j)
            if (q->phys==req->pages[j].phys) return EEXIST;
        user[i]=(struct vm_pt64_user_page){q->va,q->phys,q->prot};
        if (q->prot&AMD64_ROOT_EXEC) pc|=svc->image.pc/PAGE==q->va/PAGE;
        if (q->prot&AMD64_ROOT_WRITE) {
            sp|=svc->sp/PAGE==q->va/PAGE;
            ps|=svc->ps_strings/PAGE==q->va/PAGE;
            ps_end|=(svc->ps_strings+sizeof(struct ps_strings)-1)/PAGE==q->va/PAGE;
        }
        struct amd64_kernel_root_span *prev=&manifest[count-1];
        if (prev->prot==q->prot && prev->va+prev->bytes==q->va &&
            prev->phys+prev->bytes==q->phys) {
            prev->bytes+=PAGE;
            continue;
        }
        if (count==AMD64_ADMISSION_MAX_SPANS) return E2BIG;
        manifest[count++]=(struct amd64_kernel_root_span){q->va,q->phys,PAGE,q->prot};
    }
    if (!pc || !sp || !ps || !ps_end) return EACCES;
    size_t off;
    r=private_root_candidate(b,&off);
    if (r!=OK) return r;
    struct pt64_vm_arena *a=&slot->arena;
    memset(a,0,sizeof(*a));
    r=pt64_vm_arena_create(a,b->base+off,b->current.physical_bits,
        (uint64_t *)(b->alias+off),SERVICE_TABLES,slot->used,sizeof(slot->used));
    if (r!=OK) return r;
    /* The VM's canonical user list is already checked against the
     * boot memory map here. Build the supervisor portion as before,
     * then insert user leaves as one transaction in the owned arena. */
    for (size_t i=0;i<b->supervisor_count;i++) {
        const struct amd64_kernel_root_span *m=&manifest[i];
        for (size_t j=0;j<m->bytes;j+=PAGE) {
            int status=vm_pt64_map(&a->pt.pt_tree,m->va+j,m->phys+j,m->prot);
            if (status!=VM_PT64_OK) {
                r=status==VM_PT64_NOMEM ? ENOMEM : EFAULT;
                goto discard;
            }
        }
    }
    int status=vm_pt64_insert_user_pages(&a->pt.pt_tree,user,n,&space);
    if (status!=VM_PT64_OK) {
        r=status==VM_PT64_NOMEM ? ENOMEM : EFAULT;
        goto discard;
    }
    if (count==AMD64_ADMISSION_MAX_SPANS) { r=E2BIG; goto discard; }
    r=map_public_page(&a->pt.pt_tree,&b->public_page,&manifest[count]);
    if (r!=OK) goto discard;
    ++count;
    if (pt64_vm_seal(&a->pt)!=OK) {
        r=EFAULT;
        goto discard;
    }
    const struct amd64_kernel_root root={
        a->base,a->words,a->pages,b->current.physical_bits};
    size_t captured;
    r=amd64_kernel_snapshot_user(&root,w->seen,sizeof(w->seen),snapshot,
        __arraycount(snapshot),&captured);
    if (r!=OK) goto discard;
    if (captured!=n+1 || snapshot[n].va!=b->public_page.user_va ||
        snapshot[n].phys!=b->public_page.phys ||
        snapshot[n].prot!=AMD64_ROOT_USER) { r=EFAULT; goto discard; }
    for (size_t i=0;i<n;++i)
        if (snapshot[i].va!=user[i].va || snapshot[i].phys!=user[i].phys ||
            snapshot[i].prot!=user[i].prot) { r=EFAULT; goto discard; }
    RTS_SET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT);
    r=amd64_kernel_replace_root_public(p,&old,&root,manifest,count,&b->public_page,
        w->seen,sizeof(w->seen));
    if (r!=OK) {
        RTS_UNSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT);
        goto discard;
    }
    /* No fallible work remains. The previous image is quarantined,
     * including all still-owned payloads, and cannot be selected again. */
    prior->owner=NULL;
    prior->endpoint=NONE;
    prior->retired=1;
    private_root_commit(b,slot,off);
    for (size_t i=0;i<n;++i) {
        uint64_t bit=req->pages[i].phys/PAGE;
        self_frames[bit/8]|=(unsigned char)(1u<<(bit%8));
    }
    slot->owner=p;
    slot->endpoint=p->p_endpoint;
    slot->exec_image=1;
    exec_start.prior=prior;
    exec_start.previous_count=old_count;
    exec_start.transaction=req->transaction;
    *receipt=(struct native_exec_receipt){
        .identity={.transaction=req->transaction,
            .old_root=prior->arena.base,.new_root=slot->arena.base,
            .resident_count=old_count,.owned_count=old_owned,
            .borrowed_count=old_borrowed},
        .endpoint=p->p_endpoint
    };
    last_exec_transaction=req->transaction;
    memcpy(exec_start.previous,req->previous,old_count*sizeof(req->previous[0]));
    memcpy(exec_start.previous_role,previous_role,old_count);
    exec_start.endpoint=p->p_endpoint;
    exec_start.pc=svc->image.pc;
    exec_start.sp=svc->sp;
    exec_start.ps=svc->ps_strings;
    exec_start.pending=1;
    amd64_boot_exec_reset();
    return OK;
discard:
    memset(a->words,0,SERVICE_TABLES*PAGE);
    memset(&slot->arena,0,sizeof(slot->arena));
    return r;
}

int
amd64_boot_exec_ready(struct proc *p, vir_bytes pc, vir_bytes sp, vir_bytes ps)
{
    if (!p || p->p_nr<NR_BOOT_MODULES || p->p_nr>=NR_PROCS ||
        p!=proc_addr(p->p_nr)) return 0;
    const struct service_root *slot=service_slot(p);
    return slot->exec_image && get_cpulocal_var(proc_ptr)==proc_addr(PM_PROC_NR) &&
        exec_start.pending && p==slot->owner &&
        p->p_endpoint==exec_start.endpoint && p->p_endpoint==slot->endpoint &&
        p->p_seg.p_cr3==slot->arena.base &&
        RTS_ISSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT|RTS_RECEIVING) &&
        !RTS_ISSET(p,RTS_SENDING) && !(priv(p)->s_flags&SYS_PROC) &&
        p->p_getfrom_e==proc_addr(PM_PROC_NR)->p_endpoint &&
        pc==exec_start.pc && sp==exec_start.sp && ps==exec_start.ps;
}

void
amd64_boot_exec_finish(struct proc *p)
{
    if (!p || p->p_nr<NR_BOOT_MODULES || p->p_nr>=NR_PROCS ||
        p!=proc_addr(p->p_nr)) panic("native exec frame slot invariant");
    const struct service_root *slot=service_slot(p);
    if (!slot->exec_image || get_cpulocal_var(proc_ptr)!=proc_addr(PM_PROC_NR) ||
        !exec_start.pending || p!=slot->owner ||
        p->p_endpoint!=exec_start.endpoint || p->p_endpoint!=slot->endpoint ||
        p->p_seg.p_cr3!=slot->arena.base ||
        !RTS_ISSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT) || RTS_ISSET(p,RTS_RECEIVING) ||
        p->p_reg.pc!=exec_start.pc || p->p_reg.sp!=exec_start.sp ||
        p->p_reg.bx!=exec_start.ps)
        panic("native exec frame publication invariant");
#ifdef MINIX_AMD64_REAL_INIT_EXEC_COMMIT_CHECK
    extern void amd64_test_real_exec_publish(struct proc *);
    amd64_test_real_exec_publish(p);
#endif
    /* The final frame is installed. While still inhibited and under the
     * supervisor root, retire exactly the independently recorded predecessor. */
    struct service_root *prior=exec_start.prior;
    static struct amd64_kernel_user_leaf leaves[PT64_BOOT_BIND_PAGES+1];
    static unsigned char roles[PT64_BOOT_BIND_PAGES];
    size_t count;
    if (!amd64_boot_kernel_active() || !prior ||
        prior!=(slot==&services[p->p_nr] ? &exec_replacements[p->p_nr] : &services[p->p_nr]) ||
        prior->owner || prior->endpoint!=NONE || !prior->retired ||
        prior->arena.base==slot->arena.base || get_cpulocal_var(ptproc)==p ||
        private_root_retire_preflight(prior,leaves,roles,&count)!=OK)
        panic("native exec predecessor release invariant");
    if (!private_root_inventory_matches(leaves,count,exec_start.previous,
        exec_start.previous_count) || memcmp(roles,exec_start.previous_role,count))
        panic("native exec predecessor inventory changed");
    struct native_exec_receipt *receipt=&exec_receipts[p->p_nr];
    uint32_t owned,borrowed;
    if (private_root_retirement_counts(roles,count,&owned,&borrowed)!=OK ||
        receipt->completed || receipt->checked ||
        receipt->endpoint!=p->p_endpoint || !exec_start.transaction ||
        receipt->identity.transaction!=exec_start.transaction ||
        receipt->identity.old_root!=prior->arena.base ||
        receipt->identity.new_root!=slot->arena.base ||
        receipt->identity.resident_count!=count ||
        receipt->identity.owned_count!=owned || receipt->identity.borrowed_count!=borrowed)
        panic("native exec completion receipt invariant");
    private_root_retire(prior,leaves,roles,count);
    receipt->completed=1;
    memset(&exec_start,0,sizeof(exec_start));
    RTS_UNSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT);
}

static int
service_matches(struct proc *p)
{
    if (!p || p->p_nr<0 || p->p_nr>=NR_PROCS) return 0;
    const struct service_root *slot=service_slot(p);
    return slot->owner==p && slot->endpoint==p->p_endpoint &&
        p->p_seg.p_cr3==slot->arena.base && p->p_seg.p_cr3_v==slot->arena.words &&
        p->p_seg.p_cr3_pages==SERVICE_TABLES &&
        p->p_seg.p_cr3_phys_bits==configured->current.physical_bits;
}

/* An eager, ordinary private anonymous mapping for a blocked boot service
 * request. The inactive native service root remains kernel-owned;
 * no supervisor aliases or permissions change. This bounded arena is
 * intentionally separate from unqualified general process lifecycles. */
static int
root_anon_map(struct proc *p, struct service_root *slot, uint64_t va,
    uint64_t pa, int pages, int remove, int user, int cache_remap)
{
    static phys_bytes retired[1024];
    static unsigned char shared[1024];
    if (!p || !slot || p!=proc_addr(p->p_nr) || slot!=service_slot(p) ||
        !amd64_boot_kernel_active() ||
        get_cpulocal_var(proc_ptr)!=initial_vm || !service_matches(p) ||
        (remove!=0 && remove!=1) || pages<1 || pages>1024 ||
        cache_remap<0 || cache_remap>2 ||
        (va&(PAGE-1))) return EINVAL;
    /* The existing synchronous IPC path is unchanged for non-faulting
     * processes. A blocked hardware fault may install exactly its missing
     * private page but cannot remove a leaf, map a cache alias or replace
     * a present mapping. All arena and physical ownership checks follow. */
    if (!(RTS_ISSET(p,RTS_RECEIVING) && p->p_getfrom_e==VM_PROC_NR &&
            !RTS_ISSET(p,RTS_PAGEFAULT)) &&
        !(user && !remove && !cache_remap &&
            amd64_boot_fault_allows_private_map(p,va,pages))) return EINVAL;
    int heap=!user && va>=slot->service_heap_limit && va<slot->service_heap_end;
    uint64_t limit;
    if (user) {
        if (va<MINIX_AMD64_USER_ANON_BASE || va>=MINIX_AMD64_USER_ANON_END)
            return EINVAL;
        limit=MINIX_AMD64_USER_ANON_END;
    } else if (heap) limit=slot->service_heap_end;
    else if (va>=MINIX_AMD64_BOOT_ANON_BASE && va<MINIX_AMD64_BOOT_ANON_END)
        limit=MINIX_AMD64_BOOT_ANON_END;
    else return EINVAL;
    uint64_t bytes=(uint64_t)pages*PAGE;
    if (bytes>limit-va || va>=kinfo.user_end ||
        bytes>kinfo.user_end-va) return EFAULT;
    if (cache_remap && (p!=proc_addr(MFS_PROC_NR) || user || heap || remove))
        return EINVAL;
    if (remove) {
        if (pa) return EINVAL;
    } else {
        if (!pa || (pa&(PAGE-1)) || pa>=LIMIT || bytes>LIMIT-pa)
            return EINVAL;
        int covered=0;
        for (int i=0;i<kinfo.mmap_size;++i) {
            const struct minix_amd64_boot_memory *m=&kinfo.memmap[i];
            if (pa>=m->mm_base_addr &&
                pa-m->mm_base_addr<m->mm_length &&
                bytes<=m->mm_length-(pa-m->mm_base_addr)) covered=1;
        }
        if (!covered) return EPERM;
    }
    struct vm_pt64 *pt=&slot->arena.pt.pt_tree;
    const unsigned prot=VM_PT64_USER|VM_PT64_WRITE;
    for (int i=0;i<pages;++i) {
        struct vm_pt64_mapping old;
        int r=vm_pt64_lookup(pt,va+(uint64_t)i*PAGE,&old);
        retired[i]=0;
        shared[i]=0;
        if (remove) {
            if (r==VM_PT64_MISSING) continue;
            if (r!=VM_PT64_OK || !old.phys || old.phys>=LIMIT) return EFAULT;
            uint64_t n=old.phys/PAGE;
            unsigned readers=amd64_frame_readers(&frame_roles,n);
            if (user && p->p_nr>=NR_BOOT_MODULES &&
                old.prot==VM_PT64_USER && readers) {
                unsigned refs=1;
                for (int j=0;j<i;++j) if (retired[j]==old.phys) ++refs;
                if (refs>readers) return EFAULT;
                shared[i]=1;
            } else if (old.prot!=prot || !amd64_frame_mapped(&frame_roles,n) ||
                ((amd64_frame_cached(&frame_roles,n) || readers) &&
                    p!=proc_addr(MFS_PROC_NR))) return EFAULT;
            retired[i]=old.phys;
        } else {
            uint64_t n=pa/PAGE+i;
            /* Keep the established cache-only and ordinary owned-page
             * transitions unchanged. Reattachment is a different state:
             * an independent pin, live readers, and no existing writer. */
            int eligible=cache_remap==2 ?
                amd64_frame_cache_with_readers(&frame_roles,n) :
                cache_remap==1 ? amd64_frame_cache_only(&frame_roles,n) :
                amd64_frame_available(&frame_roles,n);
            if (r!=VM_PT64_MISSING || !eligible) return EEXIST;
        }
    }
    if (remove) {
        if (vm_pt64_unmap_range(pt,va,(size_t)pages,1)!=VM_PT64_OK)
            panic("native service anon retirement after preflight");
        for (int i=0;i<pages;++i) if (retired[i]) {
            uint64_t n=retired[i]/PAGE;
            if (shared[i]) {
                if (!amd64_frame_unshare(&frame_roles,n))
                    panic("native shared leaf retirement invariant");
            } else self_frames[n/8]&=(unsigned char)~(1u<<(n%8));
        }
    } else {
        for (int i=0;i<pages;++i) {
            uint64_t off=(uint64_t)i*PAGE;
            int r=vm_pt64_map(pt,va+off,pa+off,prot);
            if (r==VM_PT64_OK) continue;
            if (i && vm_pt64_unmap_range(pt,va,(size_t)i,0)!=VM_PT64_OK)
                panic("native service anon rollback");
            return r==VM_PT64_NOMEM ? ENOMEM : EFAULT;
        }
        for (int i=0;i<pages;++i) {
            uint64_t n=pa/PAGE+i;
            self_frames[n/8]|=(unsigned char)(1u<<(n%8));
        }
    }
#ifdef MINIX_AMD64_REAL_ROOTFS_CHECK
    extern void amd64_test_boot_active_map(int, int, int);
    amd64_test_boot_active_map(p->p_nr,heap,remove);
#endif
    /* The next non-PCID switch reloads this inactive root. No frame
     * is returned to the VM allocator until an unmap has succeeded. */
    return OK;
}

int
amd64_boot_service_anon_map(struct proc *p, uint64_t va, uint64_t pa, int pages,
    int remove)
{
    if (!p || !MINIX_AMD64_BOOT_ALLOC_SERVICE(p->p_nr)) return EINVAL;
    return root_anon_map(p,service_slot(p),va,pa,pages,remove,0,0);
}

/* Pin a page only from a real existing root MFS mapping. The initial
 * VM remains the sole caller of these bookkeeping operations; a pin
 * neither installs an alias nor grants any user access. */
int
amd64_boot_mfs_cache_pin(struct proc *p,uint64_t va,uint64_t pa)
{
    if (p!=proc_addr(MFS_PROC_NR) || p->p_endpoint!=MFS_PROC_NR ||
        !amd64_boot_kernel_active() || get_cpulocal_var(proc_ptr)!=initial_vm ||
        !amd64_boot_copy_ready(p) || !RTS_ISSET(p,RTS_RECEIVING) ||
        p->p_getfrom_e!=VM_PROC_NR || !pa || pa>=LIMIT || ((va|pa)&(PAGE-1)))
        return EPERM;
    struct service_root *slot=service_slot(p);
    if (!((va>=MINIX_AMD64_BOOT_ANON_BASE && va<MINIX_AMD64_BOOT_ANON_END) ||
        (va>=slot->service_heap_limit && va<slot->service_heap_end))) return EINVAL;
    phys_bytes actual;
    uint64_t leaf;
    if (vm_lookup(p,va,&actual,&leaf)!=OK || actual!=pa ||
        !(leaf&AMD64_BOOTSTRAP_PTE_WRITE) || !(leaf&AMD64_BOOTSTRAP_PTE_NX))
        return EFAULT;
    return amd64_frame_pin(&frame_roles,pa/PAGE) ? OK : EBUSY;
}

/* Cache eviction may happen when MFS has no live mapping. VM must
 * release the independent pin before returning the frame to its bitmap.
 * The exclusive mapping bit, if still set, is not touched. */
int
amd64_boot_mfs_cache_unpin(struct proc *p,uint64_t pa)
{
    if (p!=initial_vm || !amd64_boot_kernel_active() ||
        get_cpulocal_var(proc_ptr)!=initial_vm || !pa || pa>=LIMIT ||
        (pa&(PAGE-1))) return EPERM;
    return amd64_frame_unpin(&frame_roles,pa/PAGE) ? OK : EINVAL;
}

int
amd64_boot_mfs_cache_map(struct proc *p,uint64_t va,uint64_t pa,int pages)
{
    if (p!=proc_addr(MFS_PROC_NR) || p->p_endpoint!=MFS_PROC_NR) return EPERM;
    if (pages!=1) return EINVAL;
    return root_anon_map(p,service_slot(p),va,pa,pages,0,0,1);
}

/* Restore the unique MFS writer for its existing, pinned cache frame.
 * The authenticated VM supplies its canonical cache record; the kernel
 * independently checks the exact MFS root and waiting IPC state, bounded
 * cache arena, absent destination, independent pin, and absence of any
 * writer. Existing counted RO/NX aliases are untouched. */
int
amd64_boot_mfs_cache_reattach(struct proc *p,uint64_t va,uint64_t pa,int pages)
{
    if (p!=proc_addr(MFS_PROC_NR) || p->p_endpoint!=MFS_PROC_NR) return EPERM;
    if (pages!=1 || !amd64_boot_copy_ready(p)) return EINVAL;
    return root_anon_map(p,service_slot(p),va,pa,pages,0,0,2);
}

/* Native ordinary post-exec private anonymous memory. The original boot
 * service operation remains unchanged. Only the exact admitted user image
 * can use the separate bounded arena after normal exec completion. */
int
amd64_boot_user_anon_map(struct proc *p, uint64_t va, uint64_t pa, int pages,
    int remove)
{
    if (!p || p->p_nr<0 || p->p_nr>=NR_PROCS ||
        p!=proc_addr(p->p_nr) || exec_start.pending) return EINVAL;
    /* INIT is the designated static ordinary user process, not a
     * dynamically selected service. Its anonymous pages use the same
     * bounded RW/NX user arena and live-root checks as post-exec users. */
    if (p==proc_addr(INIT_PROC_NR)) {
        if (p->p_endpoint!=INIT_PROC_NR || !amd64_boot_copy_ready(p) ||
            priv(p)!=priv_addr(USER_PRIV_ID) ||
            (priv(p)->s_flags&SYS_PROC) || priv(p)->s_sig_mgr!=PM_PROC_NR)
            return EPERM;
        return root_anon_map(p,service_slot(p),va,pa,pages,remove,1,0);
    }
    if (p->p_nr<NR_BOOT_MODULES) return EINVAL;
    struct service_root *slot=service_slot(p);
    if (slot->owner!=p || slot->endpoint!=p->p_endpoint ||
        (!slot->exec_image && !slot->fork_image) || !amd64_boot_copy_ready(p) ||
        priv(p)!=priv_addr(USER_PRIV_ID) || (priv(p)->s_flags&SYS_PROC) ||
        priv(p)->s_sig_mgr!=PM_PROC_NR) return EINVAL;
    return root_anon_map(p,slot,va,pa,pages,remove,1,0);
}

/* Publish one read-only/NX cache alias in a live, ordinary user root.
 * The VM must first authenticate the file mapping and own a reference to
 * the pinned filesystem cache page. No physical alias may be installed
 * without a genuine VM-receive or exact delivered read-fault receipt.
 * Verification is observational only: an existing exact RO/NX leaf
 * has its own live reference, even if the original cache pin is gone. */
int
amd64_boot_user_cache_map(struct proc *p,uint64_t va,uint64_t pa,int verify)
{
    if (!p || p->p_nr<NR_BOOT_MODULES || p->p_nr>=NR_PROCS ||
        p!=proc_addr(p->p_nr) || exec_start.pending ||
        !amd64_boot_kernel_active() || get_cpulocal_var(proc_ptr)!=initial_vm ||
        !amd64_boot_copy_ready(p) || !service_matches(p) ||
        priv(p)!=priv_addr(USER_PRIV_ID) || (priv(p)->s_flags&SYS_PROC) ||
        priv(p)->s_sig_mgr!=PM_PROC_NR) return EPERM;
    struct service_root *slot=service_slot(p);
    if ((!slot->exec_image && !slot->fork_image) ||
        ((va|pa)&(PAGE-1)) || va<MINIX_AMD64_USER_ANON_BASE ||
        va>=MINIX_AMD64_USER_ANON_END || va>=kinfo.user_end ||
        PAGE>kinfo.user_end-va || !pa || pa>=LIMIT ||
        (verify!=0 && verify!=1)) return EINVAL;
    uint64_t bit=pa/PAGE;
    struct vm_pt64 *pt=&slot->arena.pt.pt_tree;
    struct vm_pt64_mapping old;
    if (verify) {
        int status=vm_pt64_lookup(pt,va,&old);
        if (status==VM_PT64_MISSING) return ENOENT;
        return status==VM_PT64_OK && old.phys==pa &&
            old.prot==VM_PT64_USER && amd64_frame_readers(&frame_roles,bit) ?
            OK : EFAULT;
    }
    if (!(RTS_ISSET(p,RTS_RECEIVING) && p->p_getfrom_e==VM_PROC_NR &&
            !RTS_ISSET(p,RTS_PAGEFAULT)) &&
        !amd64_boot_fault_allows_cache_map(p,va)) return EPERM;
    if (!amd64_frame_cached(&frame_roles,bit)) return EPERM;
    if (!amd64_frame_can_share(&frame_roles,bit)) return ENOMEM;
    if (vm_pt64_lookup(pt,va,&old)!=VM_PT64_MISSING) return EEXIST;
    int r=vm_pt64_map(pt,va,pa,VM_PT64_USER);
    if (r!=VM_PT64_OK) return r==VM_PT64_NOMEM ? ENOMEM : EFAULT;
    if (!amd64_frame_share(&frame_roles,bit))
        panic("native shared leaf publication invariant");
    return OK;
}

/* Replace one previously admitted RO/NX cache leaf after a delivered
 * ordinary user write fault. The kernel copies the exact checked source
 * into the VM's newly allocated candidate before committing ownership.
 * The original file frame's cache, writer and other readers are not
 * affected; only this leaf's counted read reference is retired. */
int
amd64_boot_user_cache_cow(struct proc *p,uint64_t va,uint64_t pa,uint64_t old_page)
{
    if (!p || p->p_nr<NR_BOOT_MODULES || p->p_nr>=NR_PROCS ||
        p!=proc_addr(p->p_nr) || exec_start.pending ||
        !amd64_boot_kernel_active() || get_cpulocal_var(proc_ptr)!=initial_vm ||
        !amd64_boot_copy_ready(p) || !service_matches(p) ||
        priv(p)!=priv_addr(USER_PRIV_ID) || (priv(p)->s_flags&SYS_PROC) ||
        priv(p)->s_sig_mgr!=PM_PROC_NR) return EPERM;
    struct service_root *slot=service_slot(p);
    if ((!slot->exec_image && !slot->fork_image) ||
        ((va|pa)&(PAGE-1)) || va<MINIX_AMD64_USER_ANON_BASE ||
        va>=MINIX_AMD64_USER_ANON_END || va>=kinfo.user_end ||
        PAGE>kinfo.user_end-va || !pa || pa>=LIMIT ||
        !old_page || old_page>=LIMIT/PAGE || pa/PAGE==old_page)
        return EINVAL;
    if (!amd64_boot_fault_allows_cache_cow(p,va)) return EPERM;
    struct vm_pt64 *pt=&slot->arena.pt.pt_tree;
    struct vm_pt64_mapping old;
    if (vm_pt64_lookup(pt,va,&old)!=VM_PT64_OK ||
        old.phys!=old_page*PAGE || old.prot!=VM_PT64_USER ||
        !amd64_frame_readers(&frame_roles,old_page)) return EFAULT;
    if (!amd64_frame_available(&frame_roles,pa/PAGE)) return EBUSY;
    int covered=0;
    for (int i=0;i<kinfo.mmap_size;++i) {
        const struct minix_amd64_boot_memory *m=&kinfo.memmap[i];
        if (pa>=m->mm_base_addr &&
            pa-m->mm_base_addr<m->mm_length &&
            PAGE<=m->mm_length-(pa-m->mm_base_addr)) covered=1;
    }
    if (!covered) return EPERM;
    /* The faulting process remains stopped; read only its confirmed old
     * RO leaf before replacing it. The private destination is accessed
     * through the same checked virtual-copy helper, never an arbitrary
     * physical address supplied to a general copy operation. */
    static unsigned char page[PAGE];
    int copied=amd64_boot_cache_cow_transfer(p,va,page,0);
    if (copied!=OK) return copied;
    struct vm_pt64_undo undo[VM_PT64_UNDO_PER_PAGE];
    struct vm_pt64_page allocated[VM_PT64_ALLOC_PER_PAGE];
    const struct vm_pt64_workspace space={undo,__arraycount(undo),
        allocated,__arraycount(allocated)};
    const struct vm_pt64_user_page replacement={va,pa,
        VM_PT64_USER|VM_PT64_WRITE};
    int r=vm_pt64_replace_user_pages(pt,&replacement,1,&space);
    if (r!=VM_PT64_OK) { memset(page,0,sizeof(page)); return r==VM_PT64_NOMEM ? ENOMEM : EFAULT; }
    copied=amd64_boot_cache_cow_transfer(p,va,page,1);
    memset(page,0,sizeof(page));
    if (copied!=OK) {
        const struct vm_pt64_user_page original={va,old.phys,old.prot};
        if (vm_pt64_replace_user_pages(pt,&original,1,&space)!=VM_PT64_OK)
            panic("native file COW copy rollback invariant");
        return copied;
    }
    /* The VM is current, the faulting root remains inactive. Commit the
     * independent owners only after the leaf replacement succeeded. */
    self_frames[(pa/PAGE)/8]|=(unsigned char)(1u<<((pa/PAGE)%8));
    if (!amd64_frame_unshare(&frame_roles,old_page))
        panic("native file COW reader retirement invariant");
    return OK;
}

/* Root identity is pinned by admission; the presence of a CR3 value alone
 * is not authorization. Initial VM and other boot slots have different
 * reservation owners. Do not clear any independent runtime inhibit. */
int
amd64_boot_root_ready(struct proc *p)
{
    if (!prepared || !p || !proc_ptr_ok(p) || p->p_nr<0 ||
        p->p_nr>=NR_PROCS || isemptyp(p) ||
        (p->p_rts_flags&(RTS_BOOTINHIBIT|RTS_VMINHIBIT|RTS_NO_ENDPOINT)))
        return 0;
    return p==initial_vm ? initial_root_matches(configured,p) :
        service_matches(p);
}

int
amd64_boot_copy_ready(struct proc *p)
{
    return amd64_boot_root_ready(p) && priv(p) &&
        !(p->p_rts_flags&RTS_NO_PRIV) &&
        (p->p_nr>=NR_BOOT_MODULES ?
            priv(p)==priv_addr(USER_PRIV_ID) && !(priv(p)->s_flags&SYS_PROC) :
            priv(p)->s_proc_nr==p->p_nr);
}

int
amd64_boot_service_ready(struct proc *p)
{
    return service_matches(p) && amd64_boot_kernel_active() &&
        get_cpulocal_var(proc_ptr)==initial_vm &&
        RTS_ISSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT) &&
        !memcmp(&p->p_reg,&service_slot(p)->frame,sizeof(p->p_reg));
}

int
amd64_boot_switch_service(struct proc *p, int enter)
{
    if (!amd64_boot_copy_ready(p) || p==initial_vm || p!=get_cpulocal_var(proc_ptr) ||
        (enter!=0 && enter!=1) || (enter && !proc_is_runnable(p))) return EINVAL;
    const struct amd64_kernel_root *k=&configured->current;
    const struct amd64_native_cr3_request kernel={
        k->base,k->base,k->base,k->base+k->pages*PAGE,k->physical_bits};
    const struct pt64_vm_arena *a=&service_slot(p)->arena;
    const struct amd64_native_cr3_request service={
        a->base,a->base,a->base,a->end,k->physical_bits};
    int r=enter ? minix_amd64_cr3_cross(&kernel,&service) :
        minix_amd64_cr3_cross(&service,&kernel);
    return r==AMD64_NATIVE_CR3_OK ? OK : EFAULT;
}

/* Scoped kernel copy between pinned, admitted boot roots. Unlike
 * a scheduling transition, copying a checked buffer must work while the
 * owner is blocked in IPC or the caller has been preempted. Never change
 * proc_ptr or make the owner runnable. */
int
amd64_boot_switch_copy(struct proc *p, int enter)
{
    struct proc *current=get_cpulocal_var(proc_ptr);
    if (!current || (enter!=0 && enter!=1) ||
        !amd64_boot_copy_ready(current) || !amd64_boot_copy_ready(p))
        return EINVAL;
    struct amd64_boot_vm *b=configured;
    const struct amd64_native_cr3_request kernel={
        b->current.base,b->current.base,b->current.base,
        b->current.base+b->current.pages*PAGE,b->current.physical_bits};
    struct amd64_native_cr3_request peer;
    if (p==initial_vm && initial_root_matches(b,p)) {
        peer=(struct amd64_native_cr3_request){
            b->base,b->base,b->base,b->base+b->table_pages*PAGE,
            b->current.physical_bits};
    } else if (service_matches(p)) {
        const struct pt64_vm_arena *a=&service_slot(p)->arena;
        peer=(struct amd64_native_cr3_request){
            a->base,a->base,a->base,a->end,b->current.physical_bits};
    } else return EINVAL;
    int r=enter ? minix_amd64_cr3_cross(&kernel,&peer) :
        minix_amd64_cr3_cross(&peer,&kernel);
    return r==AMD64_NATIVE_CR3_OK ? OK : EFAULT;
}

/* A completed receipt verifies only an already retired ordinary image.
 * It carries no mapping authority, nor a pointer into retired tables.
 * A subsequent SYS_CLEAR may precede VM's acknowledgment; its separate
 * exit receipt then proves the exact current root's dead generation. */
int
amd64_boot_exec_receipt(endpoint_t endpoint,
    const struct pt64_exec_retirement_receipt_request *req)
{
    int slot=_ENDPOINT_P(endpoint);
    if (!req || !amd64_boot_kernel_active() ||
        get_cpulocal_var(proc_ptr)!=initial_vm ||
        slot<NR_BOOT_MODULES || slot>=NR_PROCS || !req->transaction ||
        !req->old_root || !req->new_root || req->old_root==req->new_root ||
        !req->resident_count || req->resident_count>PT64_BOOT_BIND_PAGES ||
        req->ack>1) return EPERM;
    struct native_exec_receipt *receipt=&exec_receipts[slot];
    const struct pt64_exec_retirement_receipt_request *id=&receipt->identity;
    struct proc *p=proc_addr(slot);
    if (!receipt->completed || receipt->endpoint!=endpoint ||
        p->p_endpoint!=endpoint || id->transaction!=req->transaction ||
        id->old_root!=req->old_root || id->new_root!=req->new_root ||
        id->resident_count!=req->resident_count ||
        id->owned_count!=req->owned_count || id->borrowed_count!=req->borrowed_count)
        return EBUSY;
    if (isemptyp(p)) {
        const struct native_exit_receipt *exit=&exit_receipts[slot];
        if (p->p_seg.p_cr3 || p->p_seg.p_cr3_v || p->p_seg.p_cr3_pages ||
            p->p_seg.p_cr3_phys_bits || exit->endpoint!=endpoint ||
            exit->root!=id->new_root) return EBUSY;
    } else if (!service_matches(p) || p->p_seg.p_cr3!=id->new_root) {
        return EBUSY;
    }
    if (req->ack) {
        if (!receipt->checked) return EPERM;
        memset(receipt,0,sizeof(*receipt));
    } else receipt->checked=1;
    return OK;
}

/* Only the actual VM may confirm an exact empty dynamic slot. This does
 * not make a process runnable, permit a copy, or return a physical address.
 * A failed check or acknowledgment leaves the receipt and slot reuse
 * guard intact. VM acknowledges after its owned frames have been freed. */
int
amd64_boot_exit_receipt(endpoint_t endpoint,
    const struct pt64_exit_retirement_request *req)
{
    int slot=_ENDPOINT_P(endpoint);
    if (!amd64_boot_kernel_active() ||
        get_cpulocal_var(proc_ptr)!=initial_vm ||
        slot<NR_BOOT_MODULES || slot>=NR_PROCS || !req || !req->root ||
        !req->count || req->count>PT64_BOOT_BIND_PAGES || req->ack>1) return EPERM;
    struct proc *p=proc_addr(slot);
    struct native_exit_receipt *receipt=&exit_receipts[slot];
    if (!isemptyp(p) || p->p_endpoint!=endpoint ||
        p->p_seg.p_cr3 || p->p_seg.p_cr3_v || p->p_seg.p_cr3_pages ||
        p->p_seg.p_cr3_phys_bits || receipt->endpoint!=endpoint ||
        receipt->root!=req->root || receipt->count!=req->count) return EBUSY;
    if (native_exit_journal_matches(slot,req)!=OK) return EFAULT;
    if (req->ack) {
        if (!receipt->checked || exec_receipts[slot].identity.transaction)
            return EPERM;
        native_exit_journal_release(slot);
        memset(receipt,0,sizeof(*receipt));
    } else receipt->checked=1;
    return OK;
}

/* On UP a stopped dynamic process can return its zeroed kernel table
 * reservation after normal SYS_CLEAR. The VM still owns its construction
 * tree and payload release. Static boot frames remain quarantined. */
int
release_address_space(struct proc *p)
{
    if (!p || !proc_ptr_ok(p) || p->p_nr<0 || p->p_nr>=NR_PROCS ||
        p==initial_vm || p==get_cpulocal_var(proc_ptr) ||
        !amd64_boot_kernel_active()) return EPERM;
    if (!p->p_seg.p_cr3) {
        if (p->p_seg.p_cr3_v || p->p_seg.p_cr3_pages ||
            p->p_seg.p_cr3_phys_bits) return EFAULT;
        return OK;
    }
    if (!service_matches(p)) return EFAULT;
    struct service_root *slot=service_slot(p);
    /* VM_EXIT follows PM's successful SYS_CLEAR. Any predecessor of
     * an exec has already been retired at final SYS_EXEC. */
    if (p->p_nr>=NR_BOOT_MODULES) {
        static struct amd64_kernel_user_leaf leaves[PT64_BOOT_BIND_PAGES+1];
        static unsigned char roles[PT64_BOOT_BIND_PAGES];
        size_t count;
        struct service_root *other=slot==&services[p->p_nr] ?
            &exec_replacements[p->p_nr] : &services[p->p_nr];
        struct native_exit_receipt *receipt=&exit_receipts[p->p_nr];
        const struct native_exec_receipt *predecessor=&exec_receipts[p->p_nr];
        if (predecessor->identity.transaction &&
            (!predecessor->completed || predecessor->endpoint!=p->p_endpoint ||
             predecessor->identity.new_root!=slot->arena.base)) return EBUSY;
        if (receipt->root || slot->retired || other->owner || other->retired ||
            other->private_offset || exec_start.pending ||
            get_cpulocal_var(proc_ptr)!=proc_addr(PM_PROC_NR) ||
            !RTS_ISSET(p,RTS_PROC_STOP) || priv(p)!=priv_addr(USER_PRIV_ID) ||
            (priv(p)->s_flags&SYS_PROC)) return EPERM;
        int r=private_root_retire_preflight(slot,leaves,roles,&count);
        if (r!=OK) return r;
        /* Capture identity before private_root_retire clears the root.
         * The receipt is not usable until do_clear marks the slot FREE. */
        const phys_bytes root=slot->arena.base;
        r=native_exit_journal_reserve(p->p_nr,leaves,roles,count);
        if (r!=OK) return r;
        private_root_retire(slot,leaves,roles,count);
        *receipt=(struct native_exit_receipt){.endpoint=p->p_endpoint,
            .root=root,.count=count};
    } else {
        memset(slot->arena.words,0,SERVICE_TABLES*PAGE);
        slot->owner=NULL;
        slot->endpoint=NONE;
        slot->retired=1;
    }
    p->p_seg.p_cr3=0;
    p->p_seg.p_cr3_v=NULL;
    p->p_seg.p_cr3_pages=0;
    p->p_seg.p_cr3_phys_bits=0;
    if (get_cpulocal_var(ptproc)==p) get_cpulocal_var(ptproc)=NULL;
    return OK;
}
