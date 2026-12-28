#include "kernel/kernel.h"
#include "native_pre_entry.h"
#include "native_stacktrace.h"
#include "bootstrap_entry_abi.h"
#include "bootstrap_paging.h"
#include <string.h>
#include <limits.h>

#define PAGE AMD64_BOOTSTRAP_PAGE_SIZE
#define LOW AMD64_BOOTSTRAP_LOW_END
#define LIMIT MINIX_AMD64_BOOT_ALLOC_LIMIT
static int entered;
static uintptr_t trace_stack_low,trace_stack_high;

int
amd64_native_boot_stack_bounds(uintptr_t sp, uintptr_t *low, uintptr_t *high)
{
    if (!entered || !low || !high || trace_stack_low>=trace_stack_high || sp<trace_stack_low || sp>=trace_stack_high)
        return 0;
    *low=trace_stack_low;
    *high=trace_stack_high;
    return 1;
}

static int
interval(uint64_t a, uint64_t n)
{
    return a && n && n-1<=UINT64_MAX-a &&
        ((a>>47)==0 || (a>>47)==UINT64_C(0x1ffff)) &&
        a>>47==(a+n-1)>>47;
}
static int
overlap(uint64_t a, uint64_t n, uint64_t b, uint64_t m)
{
    return a<=b+m-1 && b<=a+n-1;
}
static int
covers(const struct amd64_native_handoff *h, uint64_t a, uint64_t n, unsigned prot)
{
    if (!interval(a,n)) return 0;
    for (size_t i=0;i<h->supervisor_count;++i) {
        const struct amd64_kernel_root_span *s=&h->supervisor[i];
        if (s->prot==prot && a>=s->va && a-s->va<s->bytes &&
            n<=s->bytes-(a-s->va)) return 1;
    }
    return 0;
}

/* The kernel's get_value scans NUL-separated name=value records up to
 * a blank record. Require a terminator within the bounded array and do
 * not allow loader strings to spoof the architecture or board. */
static int
params(const char *src, char *dst)
{
    static const char defaults[]="arch=amd64\0board=X86-I586-GENERIC-GENERIC-GENERIC\0";
    size_t off=0, used=sizeof(defaults)-1;
    memcpy(dst,defaults,used);
    while (off<MINIX_BOOT_PARAM_BUF_SIZE && src[off]) {
        size_t start=off, eq=0;
        while (off<MINIX_BOOT_PARAM_BUF_SIZE && src[off]) {
            unsigned char c=(unsigned char)src[off];
            if (c<32 || c>126) return -1;
            if (!eq && c=='=') eq=off-start+1;
            ++off;
        }
        if (off==MINIX_BOOT_PARAM_BUF_SIZE || eq<2 ||
            (eq==5 && !memcmp(src+start,"arch=",5)) ||
            (eq==6 && !memcmp(src+start,"board=",6))) return -1;
        /* Duplicate names make first-match semantics ambiguous. */
        for (size_t p=0;p<start;) {
            size_t len=0;
            while (src[p+len]!='=') ++len;
            if (len==eq-1 && !memcmp(src+p,src+start,len)) return -1;
            while (src[p++]) {};
        }
        size_t n=off-start+1;
        if (n>=MINIX_BOOT_PARAM_BUF_SIZE-used) return -1;
        memcpy(dst+used,src+start,n); used+=n; ++off;
    }
    if (off==MINIX_BOOT_PARAM_BUF_SIZE) return -1;
    for (size_t i=off;i<MINIX_BOOT_PARAM_BUF_SIZE;++i) if (src[i]) return -1;
    dst[used]=0;
    return 0;
}

kinfo_t *
amd64_kernel_pre_entry(const struct amd64_native_handoff *h,
    struct amd64_native_pre_entry_state *s, uint64_t sp, uint64_t flags)
{
#ifdef CONFIG_SMP
    return NULL;
#endif
    /* The incoming pointer and initial current table alias are trusted
     * native loader capabilities, not firmware input or a VM message. */
    if (entered || !h || !s || ((uintptr_t)h%_Alignof(struct amd64_native_handoff)) ||
        ((uintptr_t)s%_Alignof(struct amd64_native_pre_entry_state)) || h->magic!=AMD64_NATIVE_HANDOFF_MAGIC ||
        h->version!=AMD64_NATIVE_HANDOFF_VERSION || h->bytes!=sizeof(*h) ||
        !interval((uintptr_t)h,sizeof(*h)) || !interval((uintptr_t)s,sizeof(*s)) ||
        overlap((uintptr_t)h,sizeof(*h),(uintptr_t)s,sizeof(*s)) ||
        !h->supervisor_count || h->supervisor_count>=AMD64_ROOT_MAX_SPANS ||
        h->reserved_count>=AMD64_BOOT_MAX_RESERVED ||
        h->supervisor_count>AMD64_BOOT_MAX_RESERVED-h->reserved_count-1 ||
        h->module_count>MINIX_AMD64_MAX_MODULES || h->kernel_index>=h->module_count ||
        !minix_amd64_services_valid(h->modules,(int)h->module_count,(int)h->kernel_index,NR_BOOT_MODULES) ||
        !h->current.words || !h->current.pages || h->current.pages>AMD64_ROOT_MAX_TABLES ||
        h->current.physical_bits<32 || h->current.physical_bits>52 ||
        !h->current.base || h->current.base>UINT64_MAX-h->current.pages*PAGE ||
        ((h->current.base|(uintptr_t)h->current.words)&(PAGE-1)) ||
        !interval((uintptr_t)h->current.words,h->current.pages*PAGE) ||
        !amd64_bootstrap_entry_valid(sp,flags,h->stack_base,h->stack_bytes) ||
        h->stack_bytes<AMD64_BOOT_VM_STACK_BYTES || sp-h->stack_base!=h->stack_bytes-8 ||
        !covers(h,h->stack_base,h->stack_bytes,AMD64_ROOT_WRITE) ||
        !covers(h,(uintptr_t)s,sizeof(*s),AMD64_ROOT_WRITE) ||
        !covers(h,(uintptr_t)h,sizeof(*h),0) ||
        !covers(h,h->kernel_va,1,AMD64_ROOT_EXEC) ||
        overlap((uintptr_t)s,sizeof(*s),h->stack_base,h->stack_bytes) ||
        !h->user_sp || h->user_sp>h->user_end || h->user_end>LOW || h->kernel_va<h->user_end ||
        (h->user_sp&15) || h->user_sp<AMD64_BOOT_VM_STACK_BYTES ||
        !h->vm_table_pages || h->vm_table_pages>AMD64_BOOT_VM_TABLE_LIMIT ||
        !h->vm_payload_pages || h->vm_payload_pages>PT64_VM_BOOT_MAX_PAGES ||
        !h->vm_alias || !h->vm_module_alias || !h->vm_base ||
        ((h->vm_base|(uintptr_t)h->vm_alias|(uintptr_t)h->vm_module_alias)&(PAGE-1))) return NULL;
    const uint64_t limit=UINT64_C(1)<<h->current.physical_bits;
    const size_t vm_bytes=(h->vm_table_pages+h->vm_payload_pages)*PAGE;
    const uint64_t root_bytes=h->current.pages*PAGE;
    if (h->current.base>=limit || root_bytes>limit-h->current.base ||
        h->vm_base>=LIMIT || vm_bytes>LIMIT-h->vm_base ||
        !interval((uintptr_t)h->vm_alias,vm_bytes) ||
        overlap((uintptr_t)s,sizeof(*s),(uintptr_t)h->vm_alias,vm_bytes) ||
        overlap((uintptr_t)h,sizeof(*h),(uintptr_t)h->vm_alias,vm_bytes) ||
        overlap((uintptr_t)s,sizeof(*s),(uintptr_t)h->current.words,root_bytes) ||
        overlap((uintptr_t)h,sizeof(*h),(uintptr_t)h->current.words,root_bytes)) return NULL;
    const struct amd64_native_cr3_request req={
        .previous=h->current.base,.next=h->current.base,.arena_base=h->current.base,
        .arena_end=h->current.base+root_bytes,.physical_bits=h->current.physical_bits
    };
    if (minix_amd64_cr3_switch(&req)!=AMD64_NATIVE_CR3_OK) return NULL;
    struct amd64_boot_reservation reserved[AMD64_BOOT_MAX_RESERVED];
    size_t count=h->reserved_count;
    uint64_t static_bytes=root_bytes;
    memcpy(reserved,h->reserved,count*sizeof(*reserved));
    reserved[count++]=(struct amd64_boot_reservation){h->current.base,h->current.base+root_bytes};
    for (size_t i=0;i<h->supervisor_count;++i) {
        const struct amd64_kernel_root_span *p=&h->supervisor[i];
        if (!interval(p->va,p->bytes) || !p->phys || p->phys>=limit || p->bytes>limit-p->phys ||
            ((p->va|p->phys|p->bytes)&(PAGE-1)) || p->bytes/PAGE>AMD64_ROOT_MAX_LEAVES ||
            (p->prot!=0 && p->prot!=AMD64_ROOT_EXEC && p->prot!=AMD64_ROOT_WRITE)) return NULL;
        for (size_t j=0;j<i;++j) {
            const struct amd64_kernel_root_span *q=&h->supervisor[j];
            if (overlap(p->va,p->bytes,q->va,q->bytes) || overlap(p->phys,p->bytes,q->phys,q->bytes)) return NULL;
        }
        for (size_t off=0;off<p->bytes;off+=PAGE)
            if (amd64_kernel_boot_supervisor(&h->current,p->va+off,p->phys+off,p->prot)!=OK) return NULL;
        if (overlap(p->phys,p->bytes,h->current.base,root_bytes)) {
            if (p->phys!=h->current.base || p->bytes!=root_bytes ||
                p->va!=(uintptr_t)h->current.words || p->prot!=AMD64_ROOT_WRITE) return NULL;
        } else {
            if (p->bytes>(uint64_t)INT_MAX-static_bytes) return NULL;
            static_bytes+=p->bytes;
        }
        reserved[count++]=(struct amd64_boot_reservation){p->phys,p->phys+p->bytes};
    }
    int idx=minix_amd64_service_index(VM_PROC_NR,(int)h->module_count,(int)h->kernel_index);
    if (idx<0) return NULL;
    const struct minix_amd64_boot_module *m=&h->modules[idx];
    size_t mbytes=m->mod_end-m->mod_start, rounded=(mbytes+PAGE-1)&~(PAGE-1);
    if (!interval((uintptr_t)h->vm_module_alias,rounded) ||
        overlap((uintptr_t)s,sizeof(*s),(uintptr_t)h->vm_module_alias,rounded) ||
        overlap((uintptr_t)h,sizeof(*h),(uintptr_t)h->vm_module_alias,rounded) ||
        overlap((uintptr_t)h->vm_alias,vm_bytes,(uintptr_t)h->vm_module_alias,rounded)) return NULL;
    for (size_t off=0;off<rounded;off+=PAGE)
        if (amd64_kernel_boot_alias_readable(&h->current,(uintptr_t)h->vm_module_alias+off,m->mod_start+off)!=OK) return NULL;
    kinfo_t info;
    memset(&info,0,sizeof(info));
    if (params(h->params,info.param_buf) || amd64_kernel_prepare_boot_memory(&info,
        &h->inventory,limit,reserved,count,h->modules,h->module_count,h->kernel_index)) return NULL;
    int available=0;
    for (int i=0;i<info.mmap_size;++i) {
        const struct minix_amd64_boot_memory *p=&info.memmap[i];
        if (h->vm_base>=p->mm_base_addr && h->vm_base-p->mm_base_addr<p->mm_length &&
            vm_bytes<=p->mm_length-(h->vm_base-p->mm_base_addr)) ++available;
    }
    if (available!=1) return NULL;
    /* State is permanent and disjoint. Only publish after validating the
     * exact occupied map; arch_boot_proc performs the authoritative carve. */
    memset(s,0,sizeof(*s));
    if (amd64_kernel_boot_aliases_check(&h->current,h->vm_base,
        (uintptr_t)h->vm_alias,vm_bytes/PAGE,s->workspace.seen,sizeof(s->workspace.seen))!=OK) return NULL;
    info.kmess=&s->messages;
    info.serial_debug_baud=115200; info.do_serial_debug=1;
    info.kernel_allocated_bytes=(int)static_bytes;
    info.user_sp=h->user_sp; info.user_end=h->user_end; info.vir_kern_start=h->kernel_va;
    s->info=info;
    memcpy(s->supervisor,h->supervisor,h->supervisor_count*sizeof(*s->supervisor));
    s->vm=(struct amd64_boot_vm){.current=h->current,.base=h->vm_base,.alias=h->vm_alias,
        .table_pages=h->vm_table_pages,.payload_pages=h->vm_payload_pages,
        .module_phys=m->mod_start,.module_bytes=mbytes,.module_alias=h->vm_module_alias,
        .supervisor=s->supervisor,.supervisor_count=h->supervisor_count,.work=&s->workspace};
    if (amd64_kernel_boot_vm_configure(&s->vm)!=OK) return NULL;
    /* Existing validation established the exact owned supervisor stack. */
    trace_stack_low=h->stack_base;
    trace_stack_high=h->stack_base+h->stack_bytes;
    entered=1;
    return &s->info;
}
