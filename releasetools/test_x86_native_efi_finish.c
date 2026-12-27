#include "native_efi_finish.h"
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
int main(void)
{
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
