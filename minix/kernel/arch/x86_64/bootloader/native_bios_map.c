#include "native_bios_map.h"

#define PAGE MINIX_AMD64_BOOT_PAGE_SIZE
#define RESERVED 0u
#define E820_RAM 1u
#define E820_ACPI_RECLAIM 3u
#define E820_ACPI_NVS 4u

struct range { uint64_t base,end; uint32_t type; };

static uint32_t
le32(const unsigned char *p)
{
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 |
        (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}

static uint64_t
le64(const unsigned char *p)
{
    return le32(p) | (uint64_t)le32(p+4)<<32;
}

static int
emit(struct amd64_bios_map *m,uint64_t base,uint64_t end,uint32_t type)
{
    if (base==end) return 0;
    if (base>end || ((base|end)&(PAGE-1))) return -1;
    if (m->count) {
        struct amd64_efi_memory_descriptor *d=&m->descriptors[m->count-1];
        uint64_t previous=d->physical_start+d->pages*PAGE;
        if (previous>base) return -1;
        if (previous==base && d->type==type) {
            d->pages+=(end-base)/PAGE;
            return 0;
        }
    }
    if (m->count==AMD64_BIOS_MAP_MAX) return -1;
    m->descriptors[m->count++]=(struct amd64_efi_memory_descriptor){
        .type=type,.physical_start=base,.pages=(end-base)/PAGE};
    return 0;
}

int
amd64_bios_owned_map(const void *wire,size_t bytes,unsigned physical_bits,
    const struct amd64_bios_claim *claims,size_t count,struct amd64_bios_map *out)
{
    struct range ranges[AMD64_BIOS_MMAP_MAX_RECORDS];
    struct amd64_bios_claim sorted[AMD64_BIOS_MAX_CLAIMS];
    struct amd64_bios_map q={.count = 0};
    size_t nr=0,next=0;
    if (!wire||!out||!bytes||bytes%AMD64_BIOS_MMAP_RECORD_BYTES||
        bytes/AMD64_BIOS_MMAP_RECORD_BYTES>AMD64_BIOS_MMAP_MAX_RECORDS||
        physical_bits<32||physical_bits>52||count>AMD64_BIOS_MAX_CLAIMS||
        (count&&!claims)) return -1;
    uint64_t limit=UINT64_C(1)<<physical_bits;

    /* Reject ambiguous/overlapping raw descriptions even when one is
     * reserved. Never convert an overlap into usable RAM. */
    for (size_t off=0;off<bytes;off+=AMD64_BIOS_MMAP_RECORD_BYTES) {
        const unsigned char *p=(const unsigned char *)wire+off;
        if (le32(p)!=20) return -1;
        uint64_t base=le64(p+4),length=le64(p+12);
        if (!length||base>=limit||length>limit-base) return -1;
        struct range r={base,base+length,le32(p+20)};
        size_t pos=nr++;
        while (pos&&ranges[pos-1].base>base) {
            ranges[pos]=ranges[pos-1]; --pos;
        }
        ranges[pos]=r;
    }
    size_t merged=0;
    for (size_t i=0;i<nr;++i) {
        if (merged&&ranges[merged-1].end>ranges[i].base) return -1;
        if (merged&&ranges[merged-1].end==ranges[i].base&&
            ranges[merged-1].type==ranges[i].type)
            ranges[merged-1].end=ranges[i].end;
        else ranges[merged++]=ranges[i];
    }
    for (size_t i=0;i<count;++i) {
        struct amd64_bios_claim c=claims[i];
        if (c.base<AMD64_BIOS_RAM_BASE||c.base>=c.end||
            c.end>MINIX_AMD64_BOOT_ALLOC_LIMIT||((c.base|c.end)&(PAGE-1))||
            (c.kind!=AMD64_BIOS_CLAIM_RESERVED&&c.kind!=AMD64_BIOS_CLAIM_CODE&&
             c.kind!=AMD64_BIOS_CLAIM_DATA)) return -1;
        size_t pos=i;
        while (pos&&sorted[pos-1].base>c.base) {
            sorted[pos]=sorted[pos-1]; --pos;
        }
        sorted[pos]=c;
    }
    for (size_t i=1;i<count;++i)
        if (sorted[i-1].end>sorted[i].base) return -1;

    for (size_t i=0;i<merged;++i) {
        const struct range *r=&ranges[i];
        /* Only full pages of a single type enter the inventory. Missing,
         * partial, unknown and reserved intervals remain unavailable.
         * In particular, never infer writable RAM below 1 MiB from E820:
         * BIOS vectors, EBDA and loader scratch belong to firmware. */
        uint64_t base=(r->base+PAGE-1)&~(PAGE-1),end=r->end&~(PAGE-1);
        if (base>=end) continue;
        if (r->type==E820_ACPI_RECLAIM||r->type==E820_ACPI_NVS) {
            if (emit(&q,base,end,r->type==E820_ACPI_RECLAIM?
                AMD64_EFI_ACPI_RECLAIM_MEMORY:AMD64_EFI_ACPI_MEMORY_NVS)) return -1;
            continue;
        }
        if (r->type!=E820_RAM) continue;
        if (base<AMD64_BIOS_RAM_BASE) base=AMD64_BIOS_RAM_BASE;
        if (base>=end) continue;
        /* Do not assume that E820 available pages belong to this loader.
         * Only explicit disjoint claims wholly within validated RAM get
         * loader code/data ownership. Unclaimed full RAM is conventional. */
        while (next<count&&sorted[next].base<end) {
            const struct amd64_bios_claim *c=&sorted[next++];
            if (c->base<base||c->end>end) return -1;
            uint32_t type=c->kind==AMD64_BIOS_CLAIM_CODE?AMD64_EFI_LOADER_CODE:
                c->kind==AMD64_BIOS_CLAIM_DATA?AMD64_EFI_LOADER_DATA:RESERVED;
            if (emit(&q,base,c->base,AMD64_EFI_CONVENTIONAL_MEMORY)||
                emit(&q,c->base,c->end,type)) return -1;
            base=c->end;
        }
        if (emit(&q,base,end,AMD64_EFI_CONVENTIONAL_MEMORY)) return -1;
    }
    if (next!=count||!q.count) return -1;
    *out=q;
    return 0;
}

int
amd64_loader_prepare_bios(const struct amd64_loader_input *in,
    const void *wire,size_t bytes,const struct amd64_bios_claim *claims,
    size_t count,struct amd64_native_handoff *out,uint64_t *entry)
{
    struct amd64_bios_map map;
    if (!in||in->efi_map||in->efi_bytes||in->efi_stride||in->efi_version||
        amd64_bios_owned_map(wire,bytes,in->physical_bits,claims,count,&map)) return -1;
    return amd64_loader_prepare_owned_map(in,map.descriptors,
        map.count*sizeof(map.descriptors[0]),sizeof(map.descriptors[0]),out,entry);
}
