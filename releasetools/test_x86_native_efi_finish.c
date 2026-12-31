#include "native_efi_finish.h"
#include "native_efi_acpi.h"
#include <string.h>
#define CHECK(x) do { if (!(x)) return __LINE__; } while(0)
static struct amd64_native_handoff handoff;
static struct amd64_loader_input in;
static struct amd64_efi_memory_descriptor descriptor;
static unsigned maps, exits, scenario;
static EFI_STATUS EFIAPI mock_map(UINTN *bytes,EFI_MEMORY_DESCRIPTOR *map,UINTN *key,UINTN *stride,UINT32 *version)
{
    ++maps;
    if(scenario==0) return EFI_BUFFER_TOO_SMALL;
    *bytes=sizeof descriptor; *key=100; *stride=sizeof descriptor;
    *version=scenario==1?2:1;
    memcpy(map,&descriptor,sizeof descriptor);
    return EFI_SUCCESS;
}
static EFI_STATUS EFIAPI mock_exit(EFI_HANDLE image,UINTN key)
{ (void)image; (void)key; ++exits; return EFI_DEVICE_ERROR; }
static unsigned char acpi_fixture[4096] __attribute__((aligned(4096)));
static void seal(unsigned char *p,size_t n,size_t at)
{
    unsigned sum=0;
    p[at]=0;
    for(size_t i=0;i<n;++i) sum=(sum+p[i])&255u;
    p[at]=(unsigned char)(0u-sum);
}
static int ordinary_acpi_fixture(void)
{
    struct amd64_bootstrap_inventory inv={.descriptor_count = 0};
    EFI_CONFIGURATION_TABLE config[1];
    EFI_SYSTEM_TABLE system;
    unsigned generation;
    uint64_t addr=(uintptr_t)acpi_fixture, root=addr+128;
    unsigned char *p=acpi_fixture, *t=p+128;
    EFI_GUID modern=ACPI_20_TABLE_GUID, legacy=ACPI_TABLE_GUID;
    memset(&system,0,sizeof system);
    config[0].VendorGuid=modern; config[0].VendorTable=p;
    system.ConfigurationTable=config; system.NumberOfTableEntries=1;
    CHECK(efi_acpi_root_pointer(&system,&generation)==addr && generation==2);
    memcpy(p,"RSD PTR ",8); p[15]=2; p[20]=36;
    for(unsigned i=0;i<8;++i) p[24+i]=(unsigned char)(root>>(8*i));
    seal(p,20,8); seal(p,36,32);
    memcpy(t,"XSDT",4); t[4]=44; t[8]=1;
    for(unsigned i=0;i<8;++i) t[36+i]=(unsigned char)((addr+256)>>(8*i));
    seal(t,44,9);
    inv.acpi_region_count=1;
    inv.acpi_regions[0]=(struct amd64_bootstrap_acpi_region){addr,addr+sizeof acpi_fixture,8,AMD64_EFI_ACPI_RECLAIM_MEMORY};
    CHECK(efi_acpi_root_valid(&inv,addr,generation));
    CHECK(addr<=UINT32_MAX-4096);
    config[0].VendorGuid=legacy;
    CHECK(efi_acpi_root_pointer(&system,&generation)==addr && generation==1);
    memset(p,0,36); memset(t,0,44);
    memcpy(p,"RSD PTR ",8);
    for(unsigned i=0;i<4;++i) p[16+i]=(unsigned char)(root>>(8*i));
    seal(p,20,8); memcpy(t,"RSDT",4); t[4]=40; t[8]=1;
    for(unsigned i=0;i<4;++i) t[36+i]=(unsigned char)((addr+256)>>(8*i));
    seal(t,40,9);
    CHECK(efi_acpi_root_valid(&inv,addr,generation));
    inv.acpi_regions[0].attributes=EFI_MEMORY_RP;
    CHECK(!efi_acpi_root_valid(&inv,addr,generation));
    inv.acpi_regions[0].attributes=8;
    inv.acpi_region_count=0;
    CHECK(!efi_acpi_root_valid(&inv,addr,generation));
    system.NumberOfTableEntries=0;
    CHECK(!efi_acpi_root_pointer(&system,&generation) && generation==0);
    CHECK(!efi_acpi_root_valid(&inv,0,generation));
    return 0;
}
static void put_le(unsigned char *p, uint64_t value, unsigned bytes)
{
    for (unsigned i=0;i<bytes;++i) p[i]=(unsigned char)(value>>(8*i));
}
static void table_header(unsigned char *p,const char *sig,size_t bytes)
{
    memset(p,0,bytes);
    memcpy(p,sig,4);
    put_le(p+4,bytes,4);
    p[8]=1;
    seal(p,bytes,9);
}
static void directory(unsigned char *p, unsigned width,
    const uint64_t *entries, size_t count)
{
    size_t bytes=36+width*count;
    table_header(p,width==8?"XSDT":"RSDT",bytes);
    for(size_t i=0;i<count;++i) put_le(p+36+i*width,entries[i],width);
    seal(p,bytes,9);
}
static int ordinary_catalog_fixture(void)
{
    struct amd64_bootstrap_inventory inv={.descriptor_count = 0};
    unsigned char *p=acpi_fixture,*root=p+128,*fadt=p+256;
    unsigned char *madt=p+512,*mcfg=p+768,*ssdt=p+1024;
    uint64_t addr=(uintptr_t)p;
    uint64_t entries[4]={(uintptr_t)fadt,(uintptr_t)madt,
        (uintptr_t)ssdt,(uintptr_t)mcfg};
    unsigned catalog;
    int root_verified;
    CHECK(addr<=UINT32_MAX-sizeof acpi_fixture);
    inv.acpi_region_count=1;
    inv.acpi_regions[0]=(struct amd64_bootstrap_acpi_region){
        addr,addr+sizeof acpi_fixture,8,AMD64_EFI_ACPI_RECLAIM_MEMORY};
    for(unsigned generation=1;generation<=2;++generation) {
        unsigned width=generation==2?8:4;
        memset(p,0,sizeof acpi_fixture);
        memcpy(p,"RSD PTR ",8);
        if(generation==2) {
            p[15]=2; p[20]=36;
            put_le(p+24,(uintptr_t)root,8);
        } else put_le(p+16,(uintptr_t)root,4);
        seal(p,20,8);
        if(generation==2) seal(p,36,32);
        table_header(fadt,"FACP",116);
        table_header(madt,"APIC",44);
        table_header(mcfg,"MCFG",60);
        table_header(ssdt,"SSDT",40);

        directory(root,width,entries,4);
        CHECK(efi_acpi_catalog_valid(&inv,addr,generation,
            &root_verified,&catalog));
        CHECK(root_verified && catalog==(EFI_ACPI_CATALOG_FADT |
            EFI_ACPI_CATALOG_MADT | EFI_ACPI_CATALOG_MCFG));
        directory(root,width,entries,3);
        inv.acpi_regions[0].type=AMD64_EFI_ACPI_MEMORY_NVS;
        CHECK(efi_acpi_catalog_valid(&inv,addr,generation,
            &root_verified,&catalog));
        CHECK(root_verified && catalog==(EFI_ACPI_CATALOG_FADT |
            EFI_ACPI_CATALOG_MADT));
        inv.acpi_regions[0].type=AMD64_EFI_ACPI_RECLAIM_MEMORY;

        /* Ordinary metadata errors in owned storage do not publish a
         * partially recognized catalog. The unknown SSDT is checked too. */
        ++ssdt[9];
        CHECK(!efi_acpi_catalog_valid(&inv,addr,generation,
            &root_verified,&catalog) && root_verified && !catalog);
        seal(ssdt,40,9);
        directory(root,width,entries,1);
        CHECK(!efi_acpi_catalog_valid(&inv,addr,generation,
            &root_verified,&catalog) && root_verified && !catalog);
        directory(root,width,entries,3);
        inv.acpi_regions[0].end=(uintptr_t)madt+36;
        CHECK(!efi_acpi_catalog_valid(&inv,addr,generation,
            &root_verified,&catalog) && root_verified && !catalog);
        inv.acpi_regions[0].end=addr+sizeof acpi_fixture;
        table_header(ssdt,"APIC",44);
        CHECK(!efi_acpi_catalog_valid(&inv,addr,generation,
            &root_verified,&catalog) && root_verified && !catalog);
        table_header(ssdt,"SSDT",40);
        inv.acpi_regions[0].attributes=EFI_MEMORY_RP;
        CHECK(!efi_acpi_catalog_valid(&inv,addr,generation,
            &root_verified,&catalog) && !root_verified && !catalog);
        inv.acpi_regions[0].attributes=8;
        CHECK(efi_acpi_catalog_valid(&inv,addr,generation,
            &root_verified,&catalog) && root_verified);
    }
    return 0;
}
static int ordinary_resource_layout_fixture(void)
{
    unsigned char table[256] = {0};
    CHECK(efi_acpi_resource_table_layout(table,116,EFI_ACPI_CATALOG_FADT));
    CHECK(efi_acpi_resource_table_layout(table,244,EFI_ACPI_CATALOG_FADT));
    CHECK(!efi_acpi_resource_table_layout(table,115,EFI_ACPI_CATALOG_FADT));
    /* Two ordinary subtable records, including a future unknown type.
     * Only the record envelope is checked at this stage. */
    table[44]=0; table[45]=8;
    table[52]=127; table[53]=4;
    CHECK(efi_acpi_resource_table_layout(table,56,EFI_ACPI_CATALOG_MADT));
    CHECK(!efi_acpi_resource_table_layout(table,55,EFI_ACPI_CATALOG_MADT));
    CHECK(!efi_acpi_resource_table_layout(table,43,EFI_ACPI_CATALOG_MADT));
    memset(table,0,sizeof table);
    table[54]=0; table[55]=63;
    table[70]=64; table[71]=127;
    CHECK(efi_acpi_resource_table_layout(table,60,EFI_ACPI_CATALOG_MCFG));
    CHECK(efi_acpi_resource_table_layout(table,76,EFI_ACPI_CATALOG_MCFG));
    CHECK(!efi_acpi_resource_table_layout(table,75,EFI_ACPI_CATALOG_MCFG));
    CHECK(!efi_acpi_resource_table_layout(table,44,EFI_ACPI_CATALOG_MCFG));
    table[70]=128;
    CHECK(!efi_acpi_resource_table_layout(table,76,EFI_ACPI_CATALOG_MCFG));
    return 0;
}
int main(void)
{
    CHECK(ordinary_acpi_fixture()==0);
    CHECK(ordinary_catalog_fixture()==0);
    CHECK(ordinary_resource_layout_fixture()==0);
    EFI_BOOT_SERVICES bs;
    memset(&bs,0,sizeof bs);
    bs.GetMemoryMap=mock_map; bs.ExitBootServices=mock_exit;
    in.kernel_copy=(void *)(uintptr_t)0x100000; in.kernel_phys=0x100000;
    in.table_copy=(void *)(uintptr_t)0x200000; in.table_phys=0x200000;
    in.image=(void *)(uintptr_t)0x300000; in.module_count=1; in.kernel_index=0;
    in.modules[0].mod_start=0x300000; in.modules[0].mod_end=0x301000;
    in.transition_phys=(uintptr_t)amd64_native_loader_transfer&~UINT64_C(4095);
    in.transition_bytes=(((uintptr_t)amd64_native_loader_transfer_end+4095)&~UINT64_C(4095))-in.transition_phys;
    in.handoff_va=(uintptr_t)&handoff;
    in.extra[0]=(struct amd64_kernel_root_span){in.handoff_va,in.handoff_va,sizeof handoff,0};
    in.extra_count=1;
    CHECK(amd64_native_efi_finish(NULL,&bs,&in,&handoff,&descriptor,0)==EFI_INVALID_PARAMETER&&!maps&&!exits);
    CHECK(amd64_native_efi_finish(NULL,&bs,&in,&handoff,&in,sizeof descriptor)==EFI_INVALID_PARAMETER&&!maps&&!exits);
    for(scenario=0;scenario<3;++scenario) {
        CHECK(amd64_native_efi_finish(NULL,&bs,&in,&handoff,&descriptor,sizeof descriptor)==EFI_LOAD_ERROR);
        CHECK(maps==scenario+1&&!exits&&!handoff.magic);
    }
    return 0;
}
