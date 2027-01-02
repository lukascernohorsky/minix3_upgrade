#include "native_efi_finish.h"
#include "native_efi_acpi.h"
#ifdef MINIX_LOADER_DIAGNOSTICS
#include "native_boot_serial.h"
#define CHECK_STAGE(s) serial_write("NATIVE: " s "\r\n")
#else
#define CHECK_STAGE(s) ((void)0)
#endif

static int distinct(const void *a,size_t n,const void *b,size_t m)
{
    uintptr_t x=(uintptr_t)a,y=(uintptr_t)b;
    return x&&y&&n&&m&&n-1<=UINTPTR_MAX-x&&m-1<=UINTPTR_MAX-y&&
        (x>y+m-1||y>x+n-1);
}
static __attribute__((noreturn)) void stop(void)
{
    __asm__ volatile("cli" ::: "memory");
    for (;;) __asm__ volatile("hlt");
}
EFI_STATUS amd64_native_efi_finish(EFI_HANDLE image,EFI_BOOT_SERVICES *bs,
    struct amd64_loader_input *in,struct amd64_native_handoff *handoff,void *map,size_t capacity)
{
    if (!bs||!in||!handoff||!map||!bs->GetMemoryMap||!bs->ExitBootServices||
        !distinct(map,capacity,in,sizeof(*in))||!distinct(map,capacity,handoff,sizeof(*handoff))||
        !distinct(in,sizeof(*in),handoff,sizeof(*handoff))||
        !capacity||capacity>AMD64_BOOTSTRAP_MAX_MAP_BYTES||((uintptr_t)map&7)||
        in->kernel_index>=in->module_count||in->module_count>MINIX_AMD64_MAX_MODULES) return EFI_INVALID_PARAMETER;
    CHECK_STAGE("BUFFERS VALID");
    if ((uintptr_t)in->kernel_copy!=in->kernel_phys||(uintptr_t)in->table_copy!=in->table_phys||
        (uintptr_t)in->image!=in->modules[in->kernel_index].mod_start) return EFI_INVALID_PARAMETER;
    CHECK_STAGE("ALIASES VALID");
    if (!in->transition_bytes||in->transition_phys>UINT64_MAX-in->transition_bytes||
        (uintptr_t)amd64_native_loader_transfer<in->transition_phys||
        (uintptr_t)amd64_native_loader_transfer_end>in->transition_phys+in->transition_bytes||
        in->extra_count>AMD64_ROOT_MAX_SPANS||in->stack_va>UINT64_MAX-in->stack_bytes)
        return EFI_INVALID_PARAMETER;
    CHECK_STAGE("TRANSFER VALID");
    int handoff_owned=0;
    for (size_t i=0;i<in->extra_count;++i) {
        const struct amd64_kernel_root_span *s=&in->extra[i];
        if (!s->prot&&in->handoff_va>=s->va&&in->handoff_va-s->va<s->bytes&&
            sizeof(*handoff)<=s->bytes-(in->handoff_va-s->va)&&
            s->phys<=UINT64_MAX-(in->handoff_va-s->va)&&
            (uintptr_t)handoff==s->phys+(in->handoff_va-s->va)) ++handoff_owned;
    }
    if (handoff_owned!=1) return EFI_INVALID_PARAMETER;
    CHECK_STAGE("HANDOFF VALID");
    uint64_t entry=0;
    for (unsigned attempt=0;attempt<3;++attempt) {
        UINTN bytes=capacity,key=0,stride=0;
        UINT32 version=0;
        EFI_STATUS status=bs->GetMemoryMap(&bytes,map,&key,&stride,&version);
        if (EFI_ERROR(status)||!bytes||bytes>capacity||stride<sizeof(EFI_MEMORY_DESCRIPTOR)||stride%8||bytes%stride||version!=1) {
            if (attempt) stop();
            return EFI_LOAD_ERROR;
        }
        CHECK_STAGE("MAP VALID");
        in->efi_map=map; in->efi_bytes=bytes; in->efi_stride=stride; in->efi_version=version;
        /* No allocations/protocol calls after fetching this map. The
         * producer only writes buffers already allocated by the caller. */
        if (amd64_loader_prepare(in,handoff,&entry)) {
            if (attempt) stop();
            return EFI_LOAD_ERROR;
        }
        if (handoff->inventory.acpi_region_count)
            CHECK_STAGE("ACPI MEMORY INVENTORY PRESENT");
        else
            CHECK_STAGE("ACPI MEMORY INVENTORY EMPTY");
        int root_verified;
        unsigned catalog;
        int catalog_verified = efi_acpi_catalog_valid(&handoff->inventory,
            in->acpi_rsdp_candidate,in->acpi_generation,&root_verified,&catalog);
        if (root_verified)
            CHECK_STAGE("ACPI ROOT TABLE VERIFIED");
        else
            CHECK_STAGE("ACPI ROOT TABLE UNAVAILABLE");
        if (catalog_verified) {
            CHECK_STAGE("ACPI CHILD CATALOG VERIFIED");
            CHECK_STAGE("ACPI RESOURCE TABLE LAYOUT VERIFIED");
            if (catalog & EFI_ACPI_CATALOG_MCFG)
                CHECK_STAGE("ACPI MCFG PRESENT");
            else
                CHECK_STAGE("ACPI MCFG ABSENT");
        } else
            CHECK_STAGE("ACPI CHILD CATALOG UNAVAILABLE");
        CHECK_STAGE("ROOT READY");
        status=bs->ExitBootServices(image,key);
        if (status==EFI_SUCCESS) {
            amd64_native_loader_transfer(handoff->current.base,entry,
                handoff->stack_base+handoff->stack_bytes,in->handoff_va,in->state_va);
        }
        if (status!=EFI_INVALID_PARAMETER) stop();
    }
    stop();
}
