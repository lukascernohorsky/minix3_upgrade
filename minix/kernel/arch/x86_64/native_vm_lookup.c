#include "kernel/kernel.h"
#include "native_vm_root.h"
#include "bootstrap_paging.h"

#define PAGE AMD64_BOOTSTRAP_PAGE_SIZE
#define LOW AMD64_BOOTSTRAP_LOW_END
#define P AMD64_BOOTSTRAP_PTE_PRESENT
#define W AMD64_BOOTSTRAP_PTE_WRITE
#define U AMD64_BOOTSTRAP_PTE_USER
#define NX AMD64_BOOTSTRAP_PTE_NX
#define A UINT64_C(0x20)
#define D UINT64_C(0x40)
#define PARENT_FLAGS (P|W|U|A|NX)
#define LEAF_FLAGS (PARENT_FLAGS|D)

static int
canonical(uint64_t a)
{
    return (a >> 47) == 0 || (a >> 47) == UINT64_C(0x1ffff);
}

static int
interval(uint64_t base, uint64_t bytes)
{
    return bytes && bytes-1 <= UINT64_MAX-base && canonical(base) &&
        canonical(base+bytes-1) && (base>>47)==((base+bytes-1)>>47);
}

static int
overlap(uint64_t a, uint64_t as, uint64_t b, uint64_t bs)
{
    /* Already validated nonempty representable intervals. */
    return a <= b+bs-1 && b <= a+as-1;
}

static int
geometry(const struct amd64_kernel_root *r)
{
    if (!r || !r->base || !r->words || !r->pages ||
        r->pages > AMD64_ROOT_MAX_TABLES ||
        r->physical_bits < 32 || r->physical_bits > 52 ||
        ((r->base | (uintptr_t)r->words) & (PAGE-1)))
        return 0;
    uint64_t bytes = r->pages*PAGE, limit = UINT64_C(1)<<r->physical_bits;
    return r->base < limit && bytes <= limit-r->base &&
        interval((uintptr_t)r->words, bytes);
}

static int
in_arena(const struct amd64_kernel_root *r, uint64_t frame)
{
    return frame >= r->base && frame-r->base < r->pages*PAGE;
}

static const uint64_t *
table(const struct amd64_kernel_root *r, uint64_t frame)
{
    if ((frame & (PAGE-1)) || !in_arena(r, frame)) return NULL;
    return r->words + ((frame-r->base)/PAGE)*512;
}

static uint64_t
frame_mask(const struct amd64_kernel_root *r)
{
    return ((UINT64_C(1)<<r->physical_bits)-1)&~(PAGE-1);
}

static unsigned
effective(unsigned parent, uint64_t e)
{
    unsigned here = 0;
    if (e&W) here |= AMD64_ROOT_WRITE;
    if (!(e&NX)) here |= AMD64_ROOT_EXEC;
    if (e&U) here |= AMD64_ROOT_USER;
    return parent & here;
}

static int
valid_leaf(const struct amd64_kernel_root *r, uint64_t e, uint64_t va,
    unsigned prot)
{
    uint64_t mask = frame_mask(r), frame=e&mask;
    return (e&P) && !(e&~(mask|LEAF_FLAGS)) && frame &&
        !in_arena(r, frame) && !((e&W) && !(e&NX)) &&
        !((e&U) && va>=LOW) &&
        !(prot&AMD64_ROOT_USER && va>=LOW);
}

struct admission {
    const struct amd64_kernel_root *r;
    const struct amd64_kernel_root_span *spans;
    size_t count;
    unsigned char *seen;
    size_t matched;
    struct amd64_kernel_user_leaf *capture;
    size_t capture_capacity, captured;
};

/* Four bounded levels; seen prevents cycles AND cross-branch table aliases.
 * No table is dereferenced unless within the trusted owned reservation. */
static int
admit_table(struct admission *a, uint64_t frame, unsigned depth,
    uint64_t prefix, unsigned parent)
{
    const uint64_t *entries=table(a->r, frame);
    if (!entries) return EFAULT;
    size_t index=(size_t)((frame-a->r->base)/PAGE);
    if (a->seen[index]) return EFAULT;
    a->seen[index]=1;
    uint64_t mask=frame_mask(a->r);
    for (unsigned i=0;i<512;++i) {
        uint64_t e=entries[i];
        if (!e) continue;
        uint64_t va=prefix|((uint64_t)i<<(39-9*depth));
        if (depth==0 && i>=256) va|=UINT64_C(0xffff000000000000);
        unsigned prot=effective(parent,e);
        if (depth<3) {
            if (!(e&P) || (e&~(mask|PARENT_FLAGS))) return EFAULT;
            int status=admit_table(a,e&mask,depth+1,va,prot);
            if (status!=OK) return status;
        } else {
            if (!valid_leaf(a->r,e,va,prot) ||
                effective(AMD64_ROOT_WRITE|AMD64_ROOT_EXEC|AMD64_ROOT_USER,e)!=prot) return EFAULT;
            if (!a->spans) {
                if (a->matched==AMD64_ROOT_MAX_LEAVES) return E2BIG;
                ++a->matched;
                if (prot&AMD64_ROOT_USER) {
                    if (!va) return EFAULT;
                    if (a->captured==a->capture_capacity) return ENOMEM;
                    if (a->capture) a->capture[a->captured]=
                        (struct amd64_kernel_user_leaf){va,e&mask,prot};
                    ++a->captured;
                }
                continue;
            }
            size_t j;
            for (j=0;j<a->count;++j) {
                const struct amd64_kernel_root_span *s=&a->spans[j];
                if (va<s->va || va-s->va>=s->bytes) continue;
                if ((e&mask)!=s->phys+(va-s->va) || prot!=s->prot)
                    return EFAULT;
                ++a->matched;
                break;
            }
            if (j==a->count) return EFAULT; /* hidden undeclared leaf */
        }
    }
    return OK;
}

static int
root_from_proc(const struct proc *p, struct amd64_kernel_root *r)
{
    if (!p || !proc_ptr_ok(p) || p->p_nr<0 || p->p_nr>=NR_PROCS ||
        isemptyp(p)) return 0;
    *r=(struct amd64_kernel_root){
        .base=p->p_seg.p_cr3, .words=p->p_seg.p_cr3_v,
        .pages=p->p_seg.p_cr3_pages, .physical_bits=p->p_seg.p_cr3_phys_bits
    };
    return geometry(r);
}

/* Only the exact public leaf can overlap physical backing. In particular
 * neither an extra read-only alias nor any writable/executable user alias
 * is authorized, even when it targets the same public frame. */
static int
public_user(const struct amd64_kernel_root_span *s,
    const struct amd64_kernel_public_page *page)
{
    return page && s->va==page->user_va && s->phys==page->phys &&
        s->bytes==PAGE && s->prot==AMD64_ROOT_USER;
}

static int
public_supervisor(const struct amd64_kernel_root_span *s,
    const struct amd64_kernel_public_page *page)
{
    return page && s->prot==AMD64_ROOT_WRITE && page->kernel_va>=s->va &&
        page->kernel_va-s->va<s->bytes &&
        PAGE<=s->bytes-(page->kernel_va-s->va) &&
        s->phys+(page->kernel_va-s->va)==page->phys;
}

static int
validate_root(const struct amd64_kernel_root *r,
    const struct amd64_kernel_root_span *spans, size_t count,
    const struct amd64_kernel_public_page *page,
    unsigned char *seen, size_t seen_bytes)
{
#ifdef CONFIG_SMP
    return ENOTSUP;
#endif
    if (!geometry(r) || !spans || !count || count>AMD64_ADMISSION_MAX_SPANS ||
        !seen || seen_bytes<r->pages ||
        !interval((uintptr_t)seen,r->pages) ||
        !interval((uintptr_t)spans,count*sizeof(*spans)) ||
        overlap((uintptr_t)seen,r->pages,(uintptr_t)r->words,r->pages*PAGE) ||
        overlap((uintptr_t)seen,r->pages,(uintptr_t)spans,count*sizeof(*spans)) ||
        overlap((uintptr_t)seen,r->pages,(uintptr_t)r,sizeof(*r)))
        return EINVAL;
    uint64_t limit=UINT64_C(1)<<r->physical_bits;
    size_t total=0;
    unsigned roles=0, public_users=0, public_supervisors=0;
    if (page && (!page->kernel_va || !page->phys || !page->user_va ||
        ((page->kernel_va|page->phys|page->user_va)&(PAGE-1)) ||
        !interval(page->kernel_va,PAGE) || page->user_va>LOW-PAGE ||
        page->phys>=limit || PAGE>limit-page->phys))
        return EINVAL;
    for (size_t i=0;i<count;++i) {
        const struct amd64_kernel_root_span *s=&spans[i];
        if (!s->va || !s->phys || ((s->va|s->phys|s->bytes)&(PAGE-1)) ||
            !interval(s->va,s->bytes) || s->phys>=limit ||
            s->bytes>limit-s->phys ||
            overlap(s->phys,s->bytes,r->base,r->pages*PAGE) ||
            s->bytes/PAGE>AMD64_ROOT_MAX_LEAVES-total ||
            (s->prot&AMD64_ROOT_USER && s->va>=LOW))
            return EINVAL;
        switch (s->prot) {
        case AMD64_ROOT_EXEC: roles|=1; break;
        case AMD64_ROOT_WRITE: roles|=2; break;
        case AMD64_ROOT_USER|AMD64_ROOT_EXEC: roles|=4; break;
        case AMD64_ROOT_USER|AMD64_ROOT_WRITE: roles|=8; break;
        case 0:
        case AMD64_ROOT_USER: break;
        default: return EINVAL;
        }
        total+=(size_t)(s->bytes/PAGE);
        public_users+=public_user(s,page);
        public_supervisors+=public_supervisor(s,page);
        for (size_t j=0;j<i;++j) {
            const struct amd64_kernel_root_span *q=&spans[j];
            if (overlap(s->va,s->bytes,q->va,q->bytes)) return EINVAL;
            if (overlap(s->phys,s->bytes,q->phys,q->bytes) &&
                !((public_user(s,page) && public_supervisor(q,page)) ||
                  (public_user(q,page) && public_supervisor(s,page))))
                return EINVAL;
        }
    }
    if (roles!=15 || (page && (public_users!=1 || public_supervisors!=1)))
        return EINVAL;
    for (size_t i=0;i<r->pages;++i) seen[i]=0;
    struct admission a={ .r=r, .spans=spans, .count=count, .seen=seen };
    int status=admit_table(&a,r->base,0,0,AMD64_ROOT_WRITE|AMD64_ROOT_EXEC|AMD64_ROOT_USER);
    if (status!=OK) return status;
    /* Disjoint spans and a unique four-level path per VA make the
     * leaf-to-manifest mapping injective. Equal cardinality proves
     * coverage without a per-span array on the kernel stack. */
    if (a.matched!=total) return EFAULT;
    return OK;
}

int
amd64_kernel_validate_root_public(const struct amd64_kernel_root *r,
    const struct amd64_kernel_root_span *spans, size_t count,
    const struct amd64_kernel_public_page *page,
    unsigned char *seen, size_t seen_bytes)
{
    if (!page) return EINVAL;
    return validate_root(r,spans,count,page,seen,seen_bytes);
}

static int
admit_root(struct proc *p, const struct amd64_kernel_root *r,
    const struct amd64_kernel_root_span *spans, size_t count,
    const struct amd64_kernel_public_page *page,
    unsigned char *seen, size_t seen_bytes)
{
#ifdef CONFIG_SMP
    return ENOTSUP;
#endif
    if (!p || !proc_ptr_ok(p) || p->p_nr<0 || p->p_nr>=NR_PROCS ||
        isemptyp(p) || !RTS_ISSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT) ||
        p==get_cpulocal_var(ptproc) || p->p_seg.p_cr3 ||
        p->p_seg.p_cr3_v || p->p_seg.p_cr3_pages || p->p_seg.p_cr3_phys_bits)
        return EBUSY;
    if (r && seen && overlap((uintptr_t)seen,r->pages,(uintptr_t)p,sizeof(*p)))
        return EINVAL;
    int result=validate_root(r,spans,count,page,seen,seen_bytes);
    if (result!=OK) return result;
    p->p_seg.p_cr3=r->base;
    p->p_seg.p_cr3_v=r->words;
    p->p_seg.p_cr3_pages=r->pages;
    p->p_seg.p_cr3_phys_bits=r->physical_bits;
    return OK;
}

int
amd64_kernel_admit_root(struct proc *p, const struct amd64_kernel_root *r,
    const struct amd64_kernel_root_span *spans, size_t count,
    unsigned char *seen, size_t seen_bytes)
{
    return admit_root(p,r,spans,count,NULL,seen,seen_bytes);
}

int
amd64_kernel_admit_root_public(struct proc *p, const struct amd64_kernel_root *r,
    const struct amd64_kernel_root_span *spans, size_t count,
    const struct amd64_kernel_public_page *page,
    unsigned char *seen, size_t seen_bytes)
{
    if (!page) return EINVAL;
    return admit_root(p,r,spans,count,page,seen,seen_bytes);
}

/* Exec publication is separate from image construction and eventual
 * register replacement. The old root remains authoritative on every
 * error; after full validation the four root metadata fields are
 * published while the process remains inhibited and UP is serialized.
 * Neither the old table storage nor the new pages are released here. */
int
amd64_kernel_replace_root_public(struct proc *p,
    const struct amd64_kernel_root *old, const struct amd64_kernel_root *next,
    const struct amd64_kernel_root_span *spans, size_t count,
    const struct amd64_kernel_public_page *page,
    unsigned char *seen, size_t seen_bytes)
{
#ifdef CONFIG_SMP
    return ENOTSUP;
#endif
    if (!p || !proc_ptr_ok(p) || p->p_nr<NR_BOOT_MODULES ||
        p->p_nr>=NR_PROCS || isemptyp(p) ||
        !RTS_ISSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT) ||
        p==get_cpulocal_var(ptproc)) return EBUSY;
    if (!geometry(old) || !geometry(next) || !page ||
        old->physical_bits!=next->physical_bits ||
        p->p_seg.p_cr3!=old->base || p->p_seg.p_cr3_v!=old->words ||
        p->p_seg.p_cr3_pages!=old->pages ||
        p->p_seg.p_cr3_phys_bits!=old->physical_bits)
        return EINVAL;
    if (overlap(old->base,old->pages*PAGE,next->base,next->pages*PAGE) ||
        overlap((uintptr_t)old->words,old->pages*PAGE,
            (uintptr_t)next->words,next->pages*PAGE) ||
        !seen || seen_bytes<next->pages ||
        !interval((uintptr_t)seen,next->pages) ||
        overlap((uintptr_t)seen,next->pages,(uintptr_t)old->words,old->pages*PAGE) ||
        overlap((uintptr_t)seen,next->pages,(uintptr_t)old,sizeof(*old)) ||
        overlap((uintptr_t)seen,next->pages,(uintptr_t)p,sizeof(*p)) ||
        overlap((uintptr_t)seen,next->pages,(uintptr_t)page,sizeof(*page)))
        return EINVAL;
    int r=validate_root(next,spans,count,page,seen,seen_bytes);
    if (r!=OK) return r;
    /* The complete new manifest has passed representability checks.
     * Its frames may not consume the still-owned original table arena. */
    for (size_t i=0;i<count;++i)
        if (overlap(spans[i].phys,spans[i].bytes,old->base,old->pages*PAGE))
            return EINVAL;
    p->p_seg.p_cr3=next->base;
    p->p_seg.p_cr3_v=next->words;
    p->p_seg.p_cr3_pages=next->pages;
    p->p_seg.p_cr3_phys_bits=next->physical_bits;
    return OK;
}

/* This interface is for trusted, inactive construction/admission and
 * future kernel-coordinated migration only. It is not a VMCTL and never
 * exports raw table pointers. Count/validate first, then emit the same
 * immutable tree; publish the count only after the complete walk. */
int
amd64_kernel_snapshot_user(const struct amd64_kernel_root *r,
    unsigned char *seen, size_t seen_bytes, struct amd64_kernel_user_leaf *out,
    size_t capacity, size_t *count)
{
    if (!geometry(r) || !seen || seen_bytes<r->pages || !out || !count ||
        !capacity || capacity>AMD64_ROOT_MAX_LEAVES)
        return EINVAL;
    struct { uintptr_t base; size_t bytes; } objects[]={
        {(uintptr_t)r,sizeof(*r)},
        {(uintptr_t)r->words,r->pages*PAGE},
        {(uintptr_t)seen,r->pages},
        {(uintptr_t)out,capacity*sizeof(*out)},
        {(uintptr_t)count,sizeof(*count)}
    };
    for (size_t i=0;i<__arraycount(objects);++i) {
        if (!interval(objects[i].base,objects[i].bytes)) return EINVAL;
        for (size_t j=0;j<i;++j)
            if (overlap(objects[i].base,objects[i].bytes,
                objects[j].base,objects[j].bytes)) return EINVAL;
    }
    for (size_t i=0;i<r->pages;++i) seen[i]=0;
    struct admission a={.r=r,.seen=seen,.capture_capacity=capacity};
    int status=admit_table(&a,r->base,0,0,
        AMD64_ROOT_WRITE|AMD64_ROOT_EXEC|AMD64_ROOT_USER);
    if (status!=OK) return status;
    const size_t leaves=a.captured,total=a.matched;
    for (size_t i=0;i<r->pages;++i) seen[i]=0;
    a.capture=out;
    a.captured=a.matched=0;
    status=admit_table(&a,r->base,0,0,
        AMD64_ROOT_WRITE|AMD64_ROOT_EXEC|AMD64_ROOT_USER);
    if (status!=OK) return status;
    if (a.captured!=leaves || a.matched!=total) return EFAULT;
    *count=leaves;
    return OK;
}

/* Return full native leaf address plus effective permission bits.
 * No raw VM virtual pointer or 32-bit physical/entry narrowing. */
int
vm_lookup(const struct proc *proc, vir_bytes va, phys_bytes *physical,
    uint64_t *ptent)
{
    struct amd64_kernel_root r;
    if (!physical || !va || va>=LOW || !root_from_proc(proc,&r))
        return EFAULT;
    uint64_t frame=r.base, mask=frame_mask(&r), entry=0, visited[4];
    unsigned prot=AMD64_ROOT_WRITE|AMD64_ROOT_EXEC|AMD64_ROOT_USER;
    for (unsigned depth=0;depth<4;++depth) {
        const uint64_t *entries=table(&r,frame);
        if (!entries) return EFAULT;
        for (unsigned i=0;i<depth;++i)
            if (visited[i]==frame) return EFAULT;
        visited[depth]=frame;
        entry=entries[(va>>(39-9*depth))&511];
        if (!(entry&P)) return EFAULT;
        prot=effective(prot,entry);
        if (depth<3) {
            if (entry&~(mask|PARENT_FLAGS)) return EFAULT;
            frame=entry&mask;
        }
    }
    if (!valid_leaf(&r,entry,va,prot) || !(prot&AMD64_ROOT_USER)) return EFAULT;
    uint64_t result=(entry&mask)+(va&(PAGE-1));
    if (!(prot&AMD64_ROOT_WRITE)) entry&=~W;
    if (!(prot&AMD64_ROOT_EXEC)) entry|=NX;
    *physical=result;
    if (ptent) *ptent=entry;
    return OK;
}

size_t
vm_lookup_range(const struct proc *proc, vir_bytes va, phys_bytes *out,
    size_t bytes)
{
    if (!bytes || !va || va>=LOW || bytes>LOW-va) return 0;
    phys_bytes first, next;
    if (vm_lookup(proc,va,&first,NULL)!=OK) return 0;
    size_t len=(size_t)(PAGE-(va&(PAGE-1)));
    if (len>bytes) len=bytes;
    while (len<bytes) {
        if (vm_lookup(proc,va+len,&next,NULL)!=OK || next!=first+len)
            break;
        size_t remain=bytes-len;
        len+=remain<PAGE?remain:(size_t)PAGE;
    }
    if (out) *out=first;
    return len;
}

int
vm_contiguous(const struct proc *p, vir_bytes va, size_t bytes)
{
    return bytes && vm_lookup_range(p,va,NULL,bytes)==bytes;
}

phys_bytes
umap_virtual(struct proc *p, int seg, vir_bytes va, vir_bytes bytes)
{
    (void)seg;
    phys_bytes phys;
    if (!bytes) return vm_lookup(p,va,&phys,NULL)==OK?phys:0;
    return vm_lookup_range(p,va,&phys,bytes)==bytes?phys:0;
}

int
amd64_kernel_vm_flush_request(const struct proc *p, const struct proc *current,
    struct amd64_native_cr3_request *out)
{
#ifdef CONFIG_SMP
    return ENOTSUP;
#endif
    struct amd64_kernel_root r;
    if (!out || !p || p!=current) return EBUSY;
    if (!root_from_proc(p,&r)) return EFAULT;
    *out=(struct amd64_native_cr3_request){
        .previous=r.base,.next=r.base,.arena_base=r.base,
        .arena_end=r.base+r.pages*PAGE,.physical_bits=r.physical_bits
    };
    return OK;
}

/* Kernel bootstrap mapper: only 4 KiB leaves in a trusted, owned initial
 * table arena. The bootstrap root may map its own tables as supervisor
 * data; they are outside the NEW service reservation. */
#define BOOT_LEAF_FLAGS (LEAF_FLAGS|UINT64_C(0x18)|UINT64_C(0x100))
struct boot_alias_check {
    const struct amd64_kernel_root *r;
    uint64_t phys, va;
    size_t pages, matched;
    unsigned char *seen;
};

static int
boot_alias_scan(struct boot_alias_check *c, uint64_t frame,
    unsigned depth, uint64_t prefix, unsigned parent)
{
    const uint64_t *entries=table(c->r,frame);
    if (!entries) return EFAULT;
    size_t index=(size_t)((frame-c->r->base)/PAGE);
    if (c->seen[index]) return EFAULT;
    c->seen[index]=1;
    uint64_t mask=frame_mask(c->r);
    for (unsigned i=0;i<512;++i) {
        uint64_t e=entries[i];
        if (!e) continue;
        if (!(e&P)) return EFAULT;
        uint64_t va=prefix|((uint64_t)i<<(39-9*depth));
        if (depth==0 && i>=256) va|=UINT64_C(0xffff000000000000);
        unsigned prot=effective(parent,e);
        uint64_t phys=e&mask;
        if (depth<3) {
            if (e&~(mask|PARENT_FLAGS)) return EFAULT;
            int status=boot_alias_scan(c,phys,depth+1,va,prot);
            if (status!=OK) return status;
        } else {
            if (e&~(mask|BOOT_LEAF_FLAGS)) return EFAULT;
            if (phys<c->phys || phys-c->phys>=c->pages*PAGE) continue;
            if (va!=c->va+(phys-c->phys) || prot!=AMD64_ROOT_WRITE ||
                (e&(W|U|NX))!=(W|NX) || (e&~(mask|LEAF_FLAGS)))
                return EFAULT;
            ++c->matched;
        }
    }
    return OK;
}

int
amd64_kernel_boot_aliases_check(const struct amd64_kernel_root *r,
    uint64_t phys, uint64_t va, size_t pages, unsigned char *seen,
    size_t seen_bytes)
{
#ifdef CONFIG_SMP
    return ENOTSUP;
#endif
    if (!geometry(r) || !seen || seen_bytes<r->pages ||
        !pages || pages>AMD64_ROOT_MAX_LEAVES || !phys ||
        ((phys|va)&(PAGE-1)) || !interval(va,pages*PAGE) ||
        phys>frame_mask(r) || pages*PAGE-1>frame_mask(r)+PAGE-1-phys ||
        overlap(phys,pages*PAGE,r->base,r->pages*PAGE) ||
        !interval((uintptr_t)seen,r->pages) ||
        overlap((uintptr_t)seen,r->pages,(uintptr_t)r->words,r->pages*PAGE) ||
        overlap((uintptr_t)seen,r->pages,va,pages*PAGE) ||
        overlap((uintptr_t)seen,r->pages,(uintptr_t)r,sizeof(*r)))
        return EINVAL;
    for (size_t i=0;i<r->pages;++i) seen[i]=0;
    struct boot_alias_check c={ .r=r,.phys=phys,.va=va,.pages=pages,.seen=seen };
    int status=boot_alias_scan(&c,r->base,0,0,
        AMD64_ROOT_WRITE|AMD64_ROOT_EXEC|AMD64_ROOT_USER);
    if (status!=OK) return status;
    return c.matched==pages?OK:EFAULT;
}

/* Return a kernel-owned leaf slot only for the precise physical alias.
 * No general arbitrary-address write primitive is exported. */
static int
boot_alias_slot(const struct amd64_kernel_root *r, uint64_t va,
    uint64_t phys, int expected, int allow_table, uint64_t **slot)
{
    if (!geometry(r) || !phys || ((va|phys)&(PAGE-1)) || !canonical(va) ||
        phys>frame_mask(r) || (!allow_table && in_arena(r,phys))) return EINVAL;
    uint64_t frame=r->base, mask=frame_mask(r), visited[4];
    unsigned prot=AMD64_ROOT_WRITE|AMD64_ROOT_EXEC|AMD64_ROOT_USER;
    for (unsigned depth=0;depth<4;++depth) {
        const uint64_t *entries=table(r,frame);
        if (!entries) return EFAULT;
        for (unsigned i=0;i<depth;++i)
            if (visited[i]==frame) return EFAULT;
        visited[depth]=frame;
        size_t index=(size_t)((va>>(39-9*depth))&511);
        uint64_t e=entries[index];
        if (!(e&P)) return EFAULT;
        prot=effective(prot,e);
        if (depth<3) {
            if (e&~(mask|PARENT_FLAGS)) return EFAULT;
            frame=e&mask;
        } else {
            if ((e&mask)!=phys || (e&~(mask|LEAF_FLAGS)) || (e&U) ||
                (prot&AMD64_ROOT_USER) ||
                (expected<0 ? ((e&NX)==0 || (prot&AMD64_ROOT_EXEC)) :
                (prot!=(unsigned)expected || effective(AMD64_ROOT_WRITE|AMD64_ROOT_EXEC|AMD64_ROOT_USER,e)!=prot)))
                return EFAULT;
            if (slot) *slot=r->words+((frame-r->base)/PAGE)*512+index;
        }
    }
    return OK;
}

int
amd64_kernel_boot_alias_readable(const struct amd64_kernel_root *r,
    uint64_t va, uint64_t phys)
{
    return boot_alias_slot(r,va,phys,-1,0,NULL);
}

int
amd64_kernel_boot_alias_retire(const struct amd64_kernel_root *r,
    uint64_t va, uint64_t phys)
{
#ifdef CONFIG_SMP
    return ENOTSUP;
#endif
    if (!geometry(r)) return EINVAL;
    uint64_t *slot;
    /* Check actual active root and CPU mode before modifying any PTE.
     * Same-root reload flushes local translations with PCID/PGE rejected.
     * Caller established unique alias and external serialization. */
    const struct amd64_native_cr3_request req={
        .previous=r->base,.next=r->base,.arena_base=r->base,
        .arena_end=r->base+r->pages*PAGE,.physical_bits=r->physical_bits
    };
    if (minix_amd64_cr3_switch(&req)!=AMD64_NATIVE_CR3_OK) return EBUSY;
    int status=boot_alias_slot(r,va,phys,AMD64_ROOT_WRITE,0,&slot);
    if (status!=OK) return status;
    uint64_t saved=*slot;
    *slot=0;
    if (minix_amd64_cr3_switch(&req)!=AMD64_NATIVE_CR3_OK) {
        /* Preserve the original mapping; caller must quarantine the page,
         * never expose it executable or return it to the free allocator. */
        *slot=saved;
        return EIO;
    }
    return OK;
}

int
amd64_kernel_boot_supervisor(const struct amd64_kernel_root *r,
    uint64_t va, uint64_t phys, unsigned prot)
{
    if (prot!=0 && prot!=AMD64_ROOT_WRITE && prot!=AMD64_ROOT_EXEC)
        return EINVAL;
    return boot_alias_slot(r,va,phys,(int)prot,1,NULL);
}
