#include <minix/type.h>
#include <minix/param.h>
#include "boot_memory.h"
#include "arch/x86_64/boot_memory.h" /* VM's independent consumer */
#define P MINIX_AMD64_BOOT_PAGE_SIZE
#define L MINIX_AMD64_BOOT_ALLOC_LIMIT

int main(void);
static int bytes_equal(const void *va, const void *vb, size_t n)
{
    const unsigned char *a = va, *b = vb;
    for (size_t i = 0; i < n; ++i)
        if (a[i] != b[i]) return 0;
    return 1;
}
static void fill(void *v, size_t n, unsigned char c)
{
    unsigned char *a = v;
    for (size_t i = 0; i < n; ++i) a[i] = c;
}
int main(void)
{
    struct amd64_bootstrap_inventory in = {.descriptor_count = 0};
    struct amd64_boot_memory_plan p, before;
    struct amd64_boot_reservation r[AMD64_BOOT_MAX_RESERVED] = {
        {7*P+3, 9*P+1}, {6*P, 8*P}, {L+P,L+2*P}
    };
    struct minix_amd64_boot_module mods[2] = {{2*P+1, 3*P+1}, {4*P, 5*P}};
    kinfo_t info, saved;
    in.region_count = 3;
    in.regions[0] = (struct amd64_bootstrap_region){0, 16*P, 8};
    in.regions[1] = (struct amd64_bootstrap_region){32*P, 35*P, UINT64_C(1)<<63};
    in.regions[2] = (struct amd64_bootstrap_region){L-2*P, L+3*P, 8};
    in.conventional_pages = 24;
    if (amd64_boot_memory_plan(&in, L*2, r, 3, mods, 2, 1, &p)) return 1;
    if (p.map_count != 4 || p.map[0].mm_base_addr != P ||
        p.map[0].mm_length != P || p.map[1].mm_base_addr != 5*P ||
        p.map[1].mm_length != P || p.map[2].mm_base_addr != 10*P ||
        p.map[2].mm_length != 6*P || p.map[3].mm_base_addr != L-2*P ||
        p.map[3].mm_length != 2*P || p.admitted_pages != 10 ||
        p.high_pages != 3 || p.withheld_low_pages != 11 || p.high_phys != L ||
        p.module_count != 2 || p.kernel_index != 1)
        return 2;
    if (!vm_native_boot_memory_valid(p.map,p.map_count)) return 3;
    /* Separate ACPI reclaim and NVS metadata never enters the VM map. */
    in.acpi_region_count=2;
    in.acpi_regions[0]=(struct amd64_bootstrap_acpi_region){16*P,18*P,8,AMD64_EFI_ACPI_RECLAIM_MEMORY};
    in.acpi_regions[1]=(struct amd64_bootstrap_acpi_region){18*P,20*P,8,AMD64_EFI_ACPI_MEMORY_NVS};
    if (amd64_boot_memory_plan(&in,L*2,r,3,mods,2,1,&p) ||
        p.admitted_pages!=10 || p.map_count!=4) return 13;
    fill(&info, sizeof(info), 0x5a);
    saved = info;
    if (amd64_kernel_prepare_boot_memory(&info,&in,L*2,r,3,mods,2,1)) return 4;
    if (info.mmap_size != 4 || info.mods_with_kernel != 2 || info.kern_mod != 1 ||
        info.mem_high_phys != L || !bytes_equal(info.memmap,p.map,4*sizeof(p.map[0])) ||
        !bytes_equal(info.module_list,mods,sizeof(mods)) ||
        !bytes_equal(info.param_buf,saved.param_buf,sizeof(info.param_buf)) ||
        info.user_sp != saved.user_sp) return 5;
    for (size_t i = 4; i < MAXMEMMAP; ++i)
        if (info.memmap[i].mm_base_addr || info.memmap[i].mm_length) return 6;
    for (size_t i = 2; i < MINIX_AMD64_MAX_MODULES; ++i)
        if (info.module_list[i].mod_start || info.module_list[i].mod_end) return 7;
    /* Every rejected input must preserve exact caller-owned output bytes. */
    fill(&p,sizeof(p),0x92); before=p; saved=info;
#define REJECT(call) do { if ((call) == 0 || !bytes_equal(&p,&before,sizeof(p))) return 8; } while (0)
    REJECT(amd64_boot_memory_plan(&in,L*2,r,AMD64_BOOT_MAX_RESERVED+1,mods,2,1,&p));
    REJECT(amd64_boot_memory_plan(&in,L*2,r,3,mods,2,2,&p));
    REJECT(amd64_boot_memory_plan(&in,L*2,r,3,mods,0,0,&p));
    REJECT(amd64_boot_memory_plan(&in,L*2,r,3,mods,MINIX_AMD64_MAX_MODULES+1,0,&p));
    REJECT(amd64_boot_memory_plan(&in,L-1,r,3,mods,2,1,&p));
    REJECT(amd64_boot_memory_plan(&in,UINT64_MAX,r,3,mods,2,1,&p));
    REJECT(amd64_boot_memory_plan(&in,L*2,0,1,mods,2,1,&p));
    r[0].end=UINT64_MAX;
    REJECT(amd64_boot_memory_plan(&in,L*2,r,3,mods,2,1,&p));
    r[0].end=9*P+1;
    mods[1].mod_start=3*P;
    REJECT(amd64_boot_memory_plan(&in,L*2,r,3,mods,2,1,&p));
    mods[1].mod_start=4*P; mods[1].mod_end=L+P;
    REJECT(amd64_boot_memory_plan(&in,L*2,r,3,mods,2,1,&p));
    mods[1].mod_end=5*P; in.conventional_pages++;
    REJECT(amd64_boot_memory_plan(&in,L*2,r,3,mods,2,1,&p));
    if (amd64_kernel_prepare_boot_memory(&info,&in,L*2,r,3,mods,2,1)==0 ||
        !bytes_equal(&info,&saved,sizeof(info))) return 9;
    in.conventional_pages--;
    in.regions[1].base=15*P;
    REJECT(amd64_boot_memory_plan(&in,L*2,r,3,mods,2,1,&p));
    in.regions[1].base=32*P+1;
    REJECT(amd64_boot_memory_plan(&in,L*2,r,3,mods,2,1,&p));
    in.region_count=1; in.regions[0].end=100*P; in.conventional_pages=100;
    for (size_t i=0;i<17;i++) r[i]=(struct amd64_boot_reservation){(10+2*i)*P,(11+2*i)*P};
    REJECT(amd64_boot_memory_plan(&in,L*2,r,17,mods,2,1,&p));
    in.regions[0]=(struct amd64_bootstrap_region){L,L+P,8}; in.conventional_pages=1;
    REJECT(amd64_boot_memory_plan(&in,L*2,0,0,mods,2,1,&p));
#undef REJECT

    /* Adjacent ranges with different writable attributes are coalesced, and
     * independent VM validation rejects page zero and unaligned intervals. */
    in.region_count=2; in.conventional_pages=4;
    in.regions[0]=(struct amd64_bootstrap_region){10*P,12*P,8};
    in.regions[1]=(struct amd64_bootstrap_region){12*P,14*P,0x4000};
    if (amd64_boot_memory_plan(&in,L*2,0,0,mods,2,1,&p) ||
        p.map_count != 1 || p.map[0].mm_base_addr != 10*P ||
        p.map[0].mm_length != 4*P) return 10;
    p.map[0].mm_base_addr=0;
    if (vm_native_boot_memory_valid(p.map,1)) return 11;
    p.map[0].mm_base_addr=P; p.map[0].mm_length=P+1;
    if (vm_native_boot_memory_valid(p.map,1)) return 12;
    return 0;
}
