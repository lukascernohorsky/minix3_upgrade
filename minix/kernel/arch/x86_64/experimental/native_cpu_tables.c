/* Native ring-0/ring-3 descriptor storage. This is intentionally separate
 * from the legacy 32-bit process tables and the ring-0 bootstrap smoke.
 * It prepares actual hardware encodings; it is not a kernel activation. */
#include "../include/native_cpu_tables.h"
#include "../include/paging_math.h"
#include <string.h>

static int
stack_top(uint64_t address)
{
    return address != 0 && !(address & UINT64_C(15)) &&
        amd64_paging_canonical_4level(address);
}

static struct segdesc_s
flat_segment(uint8_t access, uint8_t granularity)
{
    struct segdesc_s entry = {0xffff, 0, 0, access, granularity, 0};
    return entry;
}

int
minix_amd64_native_cpu_tables(struct amd64_native_gdt *gdt,
    struct amd64_native_tss *tss, uint64_t tss_linear, uint64_t rsp0,
    const uint64_t ist[AMD64_NATIVE_IST_ENTRIES])
{
    struct amd64_native_gdt g;
    struct amd64_native_tss t;
    unsigned i;
    if (!gdt || !tss || !ist || !tss_linear || (tss_linear & 7) ||
        tss_linear > UINT64_MAX - (sizeof(t)-1) ||
        !amd64_paging_canonical_4level(tss_linear) ||
        !amd64_paging_canonical_4level(tss_linear+sizeof(t)-1) ||
        !stack_top(rsp0)) return -1;
    /* The old native Clang's strict aggregate initializer warnings do not
     * exempt {0} for nested packed structures. Clear every actual byte,
     * including reserved fields, before filling the local candidate. */
    memset(&g,0,sizeof(g));
    memset(&t,0,sizeof(t));
    for (i=0; i<AMD64_NATIVE_IST_ENTRIES; i++) {
        if (ist[i] && !stack_top(ist[i])) return -1;
        t.ist[i]=ist[i];
    }
    t.rsp[0]=rsp0;
    t.iomap_base=sizeof(t);
    /* Accessed bits set; code L=1,D=0; data L=0,D=1. */
    g.kernel_code=flat_segment(0x9b,0xaf);
    g.kernel_data=flat_segment(0x93,0xcf);
    g.user_data=flat_segment(0xf3,0xcf);
    g.user_code=flat_segment(0xfb,0xaf);
    /* Available 64-bit TSS, byte-granular inclusive limit. */
    g.tss.low.limit_low=sizeof(t)-1;
    g.tss.low.base_low=(uint16_t)tss_linear;
    g.tss.low.base_middle=(uint8_t)(tss_linear>>16);
    g.tss.low.access=0x89;
    g.tss.low.base_high=(uint8_t)(tss_linear>>24);
    g.tss.base_upper=(uint32_t)(tss_linear>>32);
    *tss=t;
    *gdt=g;
    return 0;
}

int
minix_amd64_native_interrupt_gate(struct gatedesc_s *gate,
    uint64_t entry, unsigned ist, unsigned dpl, int trap_gate)
{
    struct gatedesc_s result;
    if (!gate || !entry || !amd64_paging_canonical_4level(entry) ||
        ist>AMD64_NATIVE_IST_ENTRIES || (dpl!=0 && dpl!=3) ||
        (trap_gate!=0 && trap_gate!=1)) return -1;
    memset(&result,0,sizeof(result));
    result.offset_low=(uint16_t)entry;
    result.selector=AMD64_NATIVE_KCODE;
    result.ist=(uint8_t)ist;
    result.p_dpl_type=(uint8_t)(0x80 | (dpl<<5) | (trap_gate?0x0f:0x0e));
    result.offset_middle=(uint16_t)(entry>>16);
    result.offset_high=(uint32_t)(entry>>32);
    *gate=result;
    return 0;
}

int
minix_amd64_native_table_pointer(struct desctableptr_s *ptr,
    uint64_t base, unsigned bytes)
{
    if (!ptr || !base || !bytes || bytes>65536 ||
        base>UINT64_MAX-(bytes-1) ||
        !amd64_paging_canonical_4level(base) ||
        !amd64_paging_canonical_4level(base+bytes-1)) return -1;
    ptr->limit=(uint16_t)(bytes-1);
    ptr->base=base;
    return 0;
}
