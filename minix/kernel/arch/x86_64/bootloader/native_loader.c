#include "native_loader.h"
#include <sys/exec_elf.h>
#include <string.h>
#include <minix/type.h>
#include <minix/com.h>

#define PAGE MINIX_AMD64_BOOT_PAGE_SIZE
#define P AMD64_BOOTSTRAP_PTE_PRESENT
#define W AMD64_BOOTSTRAP_PTE_WRITE
#define NX AMD64_BOOTSTRAP_PTE_NX
#define LIMIT MINIX_AMD64_BOOT_ALLOC_LIMIT

static int interval(uint64_t a,uint64_t n) { return a && n && n-1<=UINT64_MAX-a; }
static int overlap(uint64_t a,uint64_t n,uint64_t b,uint64_t m) { return a<=b+m-1 && b<=a+n-1; }
static int canonical(uint64_t a,uint64_t n) { return interval(a,n) && ((a>>47)==0 || (a>>47)==UINT64_C(0x1ffff)) && (a>>47)==((a+n-1)>>47); }
static int within(uint64_t a,uint64_t n,uint64_t b,uint64_t m) { return interval(a,n)&&interval(b,m)&&a>=b&&a-b<m&&n<=m-(a-b); }

int amd64_loader_plan_kernel(const void *image,size_t size,struct amd64_kernel_load_plan *out)
{
    Elf64_Ehdr e; Elf64_Phdr p;
    struct amd64_kernel_load_plan q;
    const unsigned char *src=image;
    if (!src || !out || size<sizeof(e)) return -1;
    memcpy(&e,src,sizeof(e)); memset(&q,0,sizeof(q));
    if (memcmp(e.e_ident,ELFMAG,SELFMAG) || e.e_ident[EI_CLASS]!=ELFCLASS64 ||
        e.e_ident[EI_DATA]!=ELFDATA2LSB || e.e_ident[EI_VERSION]!=EV_CURRENT ||
        e.e_version!=EV_CURRENT || e.e_type!=ET_EXEC || e.e_machine!=EM_X86_64 ||
        e.e_ehsize!=sizeof(e) || e.e_phentsize!=sizeof(p) || e.e_phnum!=AMD64_KERNEL_LOAD_SEGMENTS ||
        e.e_phoff<sizeof(e) || e.e_phoff>size || sizeof(p)*e.e_phnum>size-e.e_phoff) return -1;
    uint64_t previous=AMD64_KERNEL_LOAD_BASE;
    for (unsigned i=0;i<AMD64_KERNEL_LOAD_SEGMENTS;++i) {
        memcpy(&p,src+e.e_phoff+i*sizeof(p),sizeof(p));
        unsigned expect=i==0?(PF_R|PF_X):i==1?PF_R:(PF_R|PF_W);
        if (p.p_type!=PT_LOAD || p.p_flags!=expect || p.p_align!=PAGE ||
            !p.p_memsz || p.p_filesz>p.p_memsz || (i<2 && (!p.p_filesz || p.p_filesz!=p.p_memsz)) ||
            ((p.p_vaddr|p.p_offset)&(PAGE-1)) || p.p_vaddr<previous ||
            !within(p.p_vaddr,p.p_memsz,AMD64_KERNEL_LOAD_BASE,AMD64_KERNEL_LOAD_BYTES) ||
            p.p_offset<PAGE || p.p_offset>size || p.p_filesz>size-p.p_offset || p.p_memsz>UINT64_MAX-(PAGE-1)) return -1;
        uint64_t rounded=(p.p_memsz+PAGE-1)&~(PAGE-1);
        if (!within(p.p_vaddr,rounded,AMD64_KERNEL_LOAD_BASE,AMD64_KERNEL_LOAD_BYTES)) return -1;
        for (unsigned j=0;j<i;++j)
            if (p.p_filesz && q.segment[j].filesz && overlap(p.p_offset,p.p_filesz,q.segment[j].offset,q.segment[j].filesz)) return -1;
        q.segment[i]=(struct amd64_kernel_load_segment){p.p_vaddr,p.p_offset,p.p_filesz,p.p_memsz,rounded,i==0?AMD64_ROOT_EXEC:i==2?AMD64_ROOT_WRITE:0};
        previous=p.p_vaddr+rounded;
    }
    if (q.segment[0].va!=AMD64_KERNEL_LOAD_BASE || !within(e.e_entry,1,q.segment[0].va,q.segment[0].filesz)) return -1;
    q.entry=e.e_entry; q.bytes=previous-AMD64_KERNEL_LOAD_BASE; *out=q; return 0;
}

int amd64_loader_copy_kernel(const void *image,size_t size,unsigned char *dest,size_t bytes,struct amd64_kernel_load_plan *out)
{
    struct amd64_kernel_load_plan q;
    if (!dest || !out || amd64_loader_plan_kernel(image,size,&q) || q.bytes!=bytes ||
        !interval((uintptr_t)image,size) || !interval((uintptr_t)dest,bytes) || overlap((uintptr_t)image,size,(uintptr_t)dest,bytes)) return -1;
    memset(dest,0,bytes);
    for (unsigned i=0;i<AMD64_KERNEL_LOAD_SEGMENTS;++i) {
        const struct amd64_kernel_load_segment *s=&q.segment[i];
        memcpy(dest+s->va-AMD64_KERNEL_LOAD_BASE,(const unsigned char *)image+s->offset,s->filesz);
    }
    *out=q; return 0;
}

/* The bootstrap tables may map their own frames as kernel-only RW/NX;
 * this is deliberately not the service page-table allocator, which
 * must reject table frames as ordinary payload. */
struct tables { uint64_t *words,phys,mask; size_t pages,used; };
static int map_page(struct tables *t,uint64_t va,uint64_t phys,unsigned prot)
{
    uint64_t *table=t->words;
    if (!canonical(va,PAGE) || !phys || (va|phys)&(PAGE-1) || phys>t->mask || (prot!=0 && prot!=AMD64_ROOT_EXEC && prot!=AMD64_ROOT_WRITE)) return -1;
    for (unsigned shift=39;shift>=21;shift-=9) {
        uint64_t *slot=&table[(va>>shift)&511];
        if (!*slot) {
            if (t->used==t->pages) return -1;
            *slot=(t->phys+t->used++*PAGE)|P|W;
        }
        uint64_t frame=*slot&t->mask;
        if (frame<t->phys || frame-t->phys>=t->used*PAGE) return -1;
        table=t->words+((frame-t->phys)/PAGE)*512;
    }
    uint64_t *slot=&table[(va>>12)&511];
    if (*slot) return -1;
    *slot=phys|P|(prot==AMD64_ROOT_WRITE?W:0)|(prot==AMD64_ROOT_EXEC?0:NX);
    return 0;
}
static int span_map(struct tables *t,const struct amd64_kernel_root_span *s)
{
    if (!canonical(s->va,s->bytes) || !interval(s->phys,s->bytes) || ((s->va|s->phys|s->bytes)&(PAGE-1)) || s->phys>t->mask || s->bytes-PAGE>t->mask-s->phys) return -1;
    for (size_t off=0;off<s->bytes;off+=PAGE) if (map_page(t,s->va+off,s->phys+off,s->prot)) return -1;
    return 0;
}
struct memory_view { const void *map; size_t bytes,stride; };
static void descriptor(const struct memory_view *v,size_t i,struct amd64_efi_memory_descriptor *d) { memcpy(d,(const unsigned char *)v->map+i*v->stride,sizeof(*d)); }
static int owned(const struct memory_view *v,uint64_t a,uint64_t n,unsigned type)
{
    for (size_t i=0;i<v->bytes/v->stride;++i) {
        struct amd64_efi_memory_descriptor d; descriptor(v,i,&d);
        if (d.type==type && !(d.attributes&(UINT64_C(0x23000)|(UINT64_C(1)<<63)|(type==AMD64_EFI_LOADER_CODE?UINT64_C(0x4000):0))) && within(a,n,d.physical_start,d.pages*PAGE)) return 1;
    }
    return 0;
}
static int covers(const struct amd64_native_handoff *h,uint64_t a,uint64_t n,unsigned prot)
{
    for (size_t i=0;i<h->supervisor_count;++i) if (h->supervisor[i].prot==prot && within(a,n,h->supervisor[i].va,h->supervisor[i].bytes)) return 1;
    return 0;
}
static int append(struct amd64_native_handoff *h,struct amd64_kernel_root_span s)
{
    if (h->supervisor_count>=AMD64_BOOT_MAX_RESERVED-1 || !canonical(s.va,s.bytes) || !interval(s.phys,s.bytes) || ((s.va|s.phys|s.bytes)&(PAGE-1))) return -1;
    for (size_t i=0;i<h->supervisor_count;++i) {
        const struct amd64_kernel_root_span *p=&h->supervisor[i];
        if (overlap(p->va,p->bytes,s.va,s.bytes)||overlap(p->phys,p->bytes,s.phys,s.bytes)) return -1;
    }
    h->supervisor[h->supervisor_count++]=s; return 0;
}

int amd64_loader_prepare(const struct amd64_loader_input *in,struct amd64_native_handoff *out,uint64_t *entry)
{
    if (!in||in->efi_version!=1) return -1;
    return amd64_loader_prepare_owned_map(in,in->efi_map,in->efi_bytes,
        in->efi_stride,out,entry);
}

int amd64_loader_prepare_owned_map(const struct amd64_loader_input *in,
    const void *map,size_t bytes,size_t stride,struct amd64_native_handoff *out,uint64_t *entry)
{
    struct amd64_native_handoff h;
    struct amd64_kernel_load_plan plan;
    struct amd64_boot_memory_plan memory;
    struct memory_view view={map,bytes,stride};
    if (!in||!out||!entry||!interval((uintptr_t)map,bytes)||bytes>AMD64_BOOTSTRAP_MAX_MAP_BYTES||
        stride<sizeof(struct amd64_efi_memory_descriptor)||stride%8||bytes%stride||
        in->physical_bits<32||in->physical_bits>52||!in->table_copy||!in->table_pages||in->table_pages>AMD64_LOADER_MAX_TABLES||
        !in->kernel_copy||!in->kernel_phys||!in->table_phys||((in->kernel_phys|in->table_phys|(uintptr_t)in->table_copy)&(PAGE-1))||
        in->module_count>MINIX_AMD64_MAX_MODULES||in->kernel_index>=in->module_count||
        !minix_amd64_services_valid(in->modules,(int)in->module_count,(int)in->kernel_index,NR_BOOT_MODULES)||
        in->extra_count>AMD64_BOOT_MAX_RESERVED-7||!in->vm_table_pages||in->vm_table_pages>4096||!in->vm_payload_pages||in->vm_payload_pages>16384||
        in->state_bytes!=AMD64_NATIVE_STATE_WINDOW||in->stack_bytes<AMD64_NATIVE_STACK_MIN||
        !in->user_sp||in->user_sp>in->user_end||in->user_end>AMD64_BOOTSTRAP_LOW_END||in->user_sp%16||
        amd64_loader_plan_kernel(in->image,in->image_bytes,&plan)||plan.bytes!=in->kernel_bytes) return -1;
    uint64_t limit=UINT64_C(1)<<in->physical_bits, table_bytes=in->table_pages*PAGE;
    size_t vmbytes=(in->vm_table_pages+in->vm_payload_pages)*PAGE;
    /* Validate every descriptor, not just conventional RAM. Firmware map
     * order is arbitrary; no overlapping physical descriptions allowed. */
    for(size_t i=0;i<bytes/stride;++i) {
        struct amd64_efi_memory_descriptor d; descriptor(&view,i,&d);
        if (!d.pages||d.physical_start%PAGE||d.physical_start>=limit||d.pages>(limit-d.physical_start)/PAGE) return -1;
        for(size_t j=0;j<i;++j) { struct amd64_efi_memory_descriptor x; descriptor(&view,j,&x); if(overlap(d.physical_start,d.pages*PAGE,x.physical_start,x.pages*PAGE)) return -1; }
    }
    memset(&h,0,sizeof(h));
    if (!owned(&view,in->kernel_phys,in->kernel_bytes,AMD64_EFI_LOADER_DATA)||
        !owned(&view,in->table_phys,table_bytes,AMD64_EFI_LOADER_DATA)||
        amd64_bootstrap_inventory(map,bytes,stride,in->transition_phys,in->transition_bytes,in->table_phys,table_bytes,&h.inventory)) return -1;
    for(unsigned i=0;i<AMD64_KERNEL_LOAD_SEGMENTS;++i) {
        const struct amd64_kernel_load_segment *s=&plan.segment[i];
        if(append(&h,(struct amd64_kernel_root_span){s->va,in->kernel_phys+(s->va-AMD64_KERNEL_LOAD_BASE),s->mapped_bytes,s->prot})) return -1;
    }
    if(append(&h,(struct amd64_kernel_root_span){in->table_va,in->table_phys,table_bytes,AMD64_ROOT_WRITE})) return -1;
    for(size_t i=0;i<in->extra_count;++i) {
        const struct amd64_kernel_root_span *s=&in->extra[i];
        if(!interval(s->phys,s->bytes)||overlap(s->phys,s->bytes,in->kernel_phys,in->kernel_bytes)) return -1;
        if(!owned(&view,s->phys,s->bytes,s->prot==AMD64_ROOT_EXEC?AMD64_EFI_LOADER_CODE:AMD64_EFI_LOADER_DATA)||append(&h,*s)) return -1;
    }
    int transition_owned=0;
    for(size_t i=0;i<h.supervisor_count;++i) {
        const struct amd64_kernel_root_span *s=&h.supervisor[i];
        if(s->prot==AMD64_ROOT_EXEC && s->phys==s->va && within(in->transition_phys,in->transition_bytes,s->va,s->bytes)) ++transition_owned;
    }
    if(transition_owned!=1) return -1;
    if(!covers(&h,in->state_va,in->state_bytes,AMD64_ROOT_WRITE)||!covers(&h,in->stack_va,in->stack_bytes,AMD64_ROOT_WRITE)||
        !covers(&h,in->handoff_va,sizeof(h),0)||!covers(&h,in->transition_phys,in->transition_bytes,AMD64_ROOT_EXEC)) return -1;
    for(size_t i=0;i<in->module_count;++i) {
        const struct minix_amd64_boot_module *m=&in->modules[i];
        uint64_t base=m->mod_start&~(PAGE-1), n=((m->mod_end+PAGE-1)&~(PAGE-1))-base;
        if(!owned(&view,base,n,AMD64_EFI_LOADER_DATA)) return -1;
        if(overlap(base,n,in->kernel_phys,in->kernel_bytes)) return -1;
        for(size_t j=0;j<h.supervisor_count;++j) if(overlap(base,n,h.supervisor[j].phys,h.supervisor[j].bytes)) return -1;
    }
    if(in->modules[in->kernel_index].mod_end-in->modules[in->kernel_index].mod_start!=in->image_bytes) return -1;
    struct amd64_boot_reservation reservations[AMD64_BOOT_MAX_RESERVED];
    h.reserved[0]=(struct amd64_boot_reservation){in->kernel_phys,in->kernel_phys+in->kernel_bytes}; h.reserved_count=1;
    reservations[0]=h.reserved[0];
    for(size_t i=0;i<h.supervisor_count;++i) reservations[i+1]=(struct amd64_boot_reservation){h.supervisor[i].phys,h.supervisor[i].phys+h.supervisor[i].bytes};
    if(amd64_boot_memory_plan(&h.inventory,limit,reservations,h.supervisor_count+1,in->modules,in->module_count,in->kernel_index,&memory)) return -1;
    uint64_t vmphys=0;
    for(size_t i=0;i<memory.map_count;++i) if(memory.map[i].mm_length>=vmbytes) { vmphys=memory.map[i].mm_base_addr; break; }
    if(!vmphys) return -1;
    int idx=minix_amd64_service_index(VM_PROC_NR,(int)in->module_count,(int)in->kernel_index);
    const struct minix_amd64_boot_module *vm=&in->modules[idx];
    uint64_t vmsize=(vm->mod_end-vm->mod_start+PAGE-1)&~(PAGE-1);
    if(!canonical(in->vm_alias_va,vmbytes)||!canonical(in->vm_module_va,vmsize)||overlap(in->vm_alias_va,vmbytes,in->vm_module_va,vmsize)) return -1;
    /* Inactive private tables; no CR3 switch, no firmware calls. */
    if(!interval((uintptr_t)in->table_copy,table_bytes)||!interval((uintptr_t)in->kernel_copy,in->kernel_bytes)||
        overlap((uintptr_t)in->table_copy,table_bytes,(uintptr_t)in->kernel_copy,in->kernel_bytes)||
        overlap((uintptr_t)in->table_copy,table_bytes,(uintptr_t)out,sizeof(*out))||overlap((uintptr_t)in->kernel_copy,in->kernel_bytes,(uintptr_t)out,sizeof(*out))||
        overlap((uintptr_t)in->table_copy,table_bytes,(uintptr_t)in->image,in->image_bytes)||
        overlap((uintptr_t)in->table_copy,table_bytes,(uintptr_t)in,sizeof(*in))||overlap((uintptr_t)in->kernel_copy,in->kernel_bytes,(uintptr_t)in,sizeof(*in))||
        overlap((uintptr_t)in->table_copy,table_bytes,(uintptr_t)entry,sizeof(*entry))||overlap((uintptr_t)in->kernel_copy,in->kernel_bytes,(uintptr_t)entry,sizeof(*entry))||
        overlap((uintptr_t)out,sizeof(*out),(uintptr_t)entry,sizeof(*entry))||overlap((uintptr_t)out,sizeof(*out),(uintptr_t)in,sizeof(*in))||
        overlap((uintptr_t)in->table_copy,table_bytes,(uintptr_t)map,bytes)||overlap((uintptr_t)in->kernel_copy,in->kernel_bytes,(uintptr_t)map,bytes)) return -1;
    memset(in->table_copy,0,table_bytes);
    size_t supervisor_pages=0;
    for(size_t i=0;i<h.supervisor_count;++i) {
        size_t pages=h.supervisor[i].bytes/PAGE;
        if(pages>AMD64_ROOT_MAX_LEAVES-supervisor_pages) return -1;
        supervisor_pages+=pages;
    }
    struct tables tables={in->table_copy,in->table_phys,(limit-1)&~(PAGE-1),in->table_pages,1};
    for(size_t i=0;i<h.supervisor_count;++i) if(span_map(&tables,&h.supervisor[i])) return -1;
    if(span_map(&tables,&(struct amd64_kernel_root_span){in->vm_alias_va,vmphys,vmbytes,AMD64_ROOT_WRITE})||
        span_map(&tables,&(struct amd64_kernel_root_span){in->vm_module_va,vm->mod_start,vmsize,0})||
        amd64_loader_copy_kernel(in->image,in->image_bytes,in->kernel_copy,in->kernel_bytes,&plan)) return -1;
    /* File aliases for VM's bounded boot reads. These are deliberately
     * absent from the supervisor manifest inherited by user roots. */
    for (size_t i=0;i<in->module_count;i++) {
        if (i==in->kernel_index || i==(size_t)idx) continue;
        const struct minix_amd64_boot_module *m=&in->modules[i];
        uint64_t base=m->mod_start&~(PAGE-1);
        uint64_t n=((m->mod_end+PAGE-1)&~(PAGE-1))-base;
        if (span_map(&tables,&(struct amd64_kernel_root_span){
                AMD64_NATIVE_SERVICE_BASE+base,base,n,0})) return -1;
    }
    h.magic=AMD64_NATIVE_HANDOFF_MAGIC; h.version=AMD64_NATIVE_HANDOFF_VERSION; h.bytes=sizeof(h);
    h.current=(struct amd64_kernel_root){in->table_phys,(uint64_t *)(uintptr_t)in->table_va,in->table_pages,in->physical_bits};
    memcpy(h.modules,in->modules,in->module_count*sizeof(h.modules[0])); h.module_count=in->module_count; h.kernel_index=in->kernel_index;
    h.stack_base=in->stack_va; h.stack_bytes=in->stack_bytes; h.kernel_va=AMD64_KERNEL_LOAD_BASE; h.user_sp=in->user_sp; h.user_end=in->user_end;
    h.vm_base=vmphys; h.vm_alias=(void *)(uintptr_t)in->vm_alias_va; h.vm_table_pages=in->vm_table_pages; h.vm_payload_pages=in->vm_payload_pages;
    h.vm_module_alias=(const void *)(uintptr_t)in->vm_module_va; memcpy(h.params,in->params,sizeof(h.params));
    *out=h; *entry=plan.entry; return 0;
}
