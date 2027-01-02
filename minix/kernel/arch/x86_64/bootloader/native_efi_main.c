/* Native EFI volume reader. Trusted development ESP, no runtime protocols. */
#include "native_efi_finish.h"
#include "native_efi_acpi.h"
#include "native_efi_identity.h"
#include <minix/type.h>
#include <minix/com.h>
#include <string.h>
#include "native_boot_serial.h"

#define PG 4096ULL
#define ROUND(n) (((n)+PG-1)&~(PG-1))
static EFI_BOOT_SERVICES *bs;
static struct amd64_loader_input in;
static struct { EFI_PHYSICAL_ADDRESS addr; UINTN count; } owned[24];
static unsigned used;
static void *pages(UINTN size)
{
    EFI_PHYSICAL_ADDRESS p=0xffffffff;
    UINTN n=ROUND(size)/PG;
    if (!size || used>=24 || EFI_ERROR(bs->AllocatePages(AllocateMaxAddress,
        EfiLoaderData,n,&p))) return NULL;
    owned[used].addr=p;
    owned[used++].count=n;
    if (!p) return NULL;
    memset((void *)(uintptr_t)p,0,n*PG);
    return (void *)(uintptr_t)p;
}

static int read_module(EFI_FILE_HANDLE root,CHAR16 *path,size_t i)
{
    EFI_FILE_HANDLE f;
    UINT64 size;
    int bad=1;
    if (EFI_ERROR(root->Open(root,&f,path,EFI_FILE_MODE_READ,0))) return 1;
    if (EFI_ERROR(f->SetPosition(f,UINT64_MAX)) || EFI_ERROR(f->GetPosition(f,&size)) ||
        size<64 || size>64*1024*1024 || EFI_ERROR(f->SetPosition(f,0))) goto done;
    unsigned char *p=pages(size);
    if (!p) goto done;
    for (UINTN off=0;off<size;) {
        UINTN n=size-off;
        if (EFI_ERROR(f->Read(f,&n,p+off)) || !n || n>size-off) goto done;
        off+=n;
    }
    if (memcmp(p,"\177ELF\002\001",6) || p[18]!=62 || p[19]) goto done;
    in.modules[i]=(struct minix_amd64_boot_module){(uintptr_t)p,(uintptr_t)p+size};
    bad=0;
done:
    f->Close(f);
    return bad;
}

#ifdef MINIX_AMD64_EFI_INSTALLED_PROFILE
/* Build-only installed profile; ordinary development media never use it.
 * Firmware supplies the path and its exact length. No arbitrary boot options
 * or filesystem/disk enumeration fallback are accepted. */
static int installed_identity(EFI_HANDLE device, char *params, size_t capacity)
{
    EFI_GUID device_path=EFI_DEVICE_PATH_PROTOCOL_GUID;
    EFI_GUID utilities_guid=EFI_DEVICE_PATH_UTILITIES_PROTOCOL_GUID;
    EFI_DEVICE_PATH_PROTOCOL *path=NULL;
    EFI_DEVICE_PATH_UTILITIES_PROTOCOL *utils=NULL;
    if (EFI_ERROR(bs->HandleProtocol(device,&device_path,(void **)&path)) ||
        !path || !bs->LocateProtocol ||
        EFI_ERROR(bs->LocateProtocol(&utilities_guid,NULL,(void **)&utils)) ||
        !utils || !utils->GetDevicePathSize) return -1;
    return amd64_efi_sata_identity((const uint8_t *)path,
        utils->GetDevicePathSize(path),params,capacity);
}
#endif

static EFI_STATUS run(EFI_HANDLE image)
{
    EFI_GUID loaded=EFI_LOADED_IMAGE_PROTOCOL_GUID,fs=EFI_SIMPLE_FILE_SYSTEM_PROTOCOL_GUID;
    EFI_LOADED_IMAGE *li;
    EFI_FILE_IO_INTERFACE *volume;
    EFI_FILE_HANDLE root;
    CHAR16 names[][16]={L"\\kernel",L"\\ds",L"\\rs",L"\\pm",L"\\sched",L"\\vfs",
        L"\\memory",L"\\tty",L"\\mib",L"\\vm",L"\\pfs",L"\\mfs",L"\\init"};
    _Static_assert(sizeof(names)/sizeof(names[0])==NR_BOOT_MODULES+1,"boot image order");
    if (EFI_ERROR(bs->HandleProtocol(image,&loaded,(void **)&li)) || !li)
        return EFI_NOT_FOUND;
#ifdef MINIX_AMD64_EFI_INSTALLED_PROFILE
    char selector[64];
    int selector_bytes=installed_identity(li->DeviceHandle,selector,sizeof(selector));
    if (selector_bytes<0) {
        serial_write("NATIVE: INSTALLED SATA IDENTITY UNAVAILABLE\r\n");
        return EFI_UNSUPPORTED;
    }
#endif
    if (EFI_ERROR(bs->HandleProtocol(li->DeviceHandle,&fs,(void **)&volume)) ||
        EFI_ERROR(volume->OpenVolume(volume,&root))) return EFI_NOT_FOUND;
    in.module_count=NR_BOOT_MODULES+1;
    for (size_t i=0;i<in.module_count;i++) if (read_module(root,names[i],i)) {
        root->Close(root);
        serial_write("NATIVE: MODULE REJECTED\r\n");
        return EFI_LOAD_ERROR;
    }
    root->Close(root);
    serial_write("NATIVE: ESP MODULES LOADED\r\n");
    in.image=(void *)(uintptr_t)in.modules[0].mod_start;
    in.image_bytes=in.modules[0].mod_end-in.modules[0].mod_start;
    struct amd64_kernel_load_plan plan;
    if (amd64_loader_plan_kernel(in.image,in.image_bytes,&plan)) return EFI_LOAD_ERROR;
    unsigned a,b,c,d;
    __asm__ volatile("cpuid":"=a"(a),"=b"(b),"=c"(c),"=d"(d):"a"(0x80000000u));
    if (a<0x80000008u) return EFI_UNSUPPORTED;
    __asm__ volatile("cpuid":"=a"(a),"=b"(b),"=c"(c),"=d"(d):"a"(0x80000008u));
    in.physical_bits=a&255;
    in.kernel_bytes=plan.bytes;
    in.kernel_copy=pages(plan.bytes);
    in.kernel_phys=(uintptr_t)in.kernel_copy;
    in.table_pages=128;
    in.table_copy=pages(in.table_pages*PG);
    in.table_va=in.table_phys=(uintptr_t)in.table_copy;
    in.state_bytes=AMD64_NATIVE_STATE_WINDOW;
    in.state_va=(uintptr_t)pages(in.state_bytes);
    in.stack_bytes=256*1024;
    in.stack_va=(uintptr_t)pages(in.stack_bytes);
    in.handoff_va=(uintptr_t)pages(sizeof(struct amd64_native_handoff));
    void *map=pages(AMD64_BOOTSTRAP_MAX_MAP_BYTES);
    if (!in.kernel_copy||!in.table_copy||!in.state_va||!in.stack_va||!in.handoff_va||!map)
        return EFI_OUT_OF_RESOURCES;
    in.transition_phys=(uintptr_t)amd64_native_loader_transfer&~(PG-1);
    in.transition_bytes=ROUND((uintptr_t)amd64_native_loader_transfer_end)-in.transition_phys;
    in.extra[0]=(struct amd64_kernel_root_span){in.transition_phys,in.transition_phys,in.transition_bytes,AMD64_ROOT_EXEC};
    in.extra[1]=(struct amd64_kernel_root_span){in.state_va,in.state_va,in.state_bytes,AMD64_ROOT_WRITE};
    in.extra[2]=(struct amd64_kernel_root_span){in.stack_va,in.stack_va,in.stack_bytes,AMD64_ROOT_WRITE};
    in.extra[3]=(struct amd64_kernel_root_span){in.handoff_va,in.handoff_va,ROUND(sizeof(struct amd64_native_handoff)),0};
    in.extra_count=4;
    in.vm_alias_va=UINT64_C(0xffff900000000000);
    in.vm_module_va=UINT64_C(0xffff910000000000);
    in.vm_table_pages=128;
    in.vm_payload_pages=AMD64_NATIVE_BOOT_PAYLOAD_PAGES;
    in.user_sp=in.user_end=UINT64_C(0x70000000);
    /* This native EFI loader currently transports the serial console,
     * not a GOP framebuffer. Tell TTY explicitly instead of falling
     * through to legacy BIOS VGA discovery on a UEFI boot. A future
     * validated GOP handoff can select the graphical console. */
#if defined(MINIX_AMD64_TTY_IRQ_TEST) || defined(MINIX_AMD64_EFI_SEPARATE_SERIAL)
    /* Qualification uses real separate UARTs: COM1 stays kernel debug,
     * the user console is COM2 and COM3 exercises the second IRQ line. */
    static const char console_params[]="console=tty01\0serial_only=1\0cttyline=0\0";
#else
    static const char console_params[]="console=tty00\0serial_only=1\0";
#endif
    _Static_assert(sizeof(console_params)<=sizeof(in.params),"EFI console parameters");
    memcpy(in.params,console_params,sizeof(console_params));
#ifdef MINIX_AMD64_EFI_INSTALLED_PROFILE
    /* Replace only the final empty field of the fixed console arguments. */
    if ((size_t)selector_bytes>sizeof(in.params)-(sizeof(console_params)-1))
        return EFI_INVALID_PARAMETER;
    memcpy(in.params+sizeof(console_params)-1,selector,(size_t)selector_bytes);
    serial_write("NATIVE: INSTALLED SATA IDENTITY PREPARED\r\n");
#endif
    serial_write("NATIVE: ALLOCATION READY\r\n");
    return amd64_native_efi_finish(image,bs,&in,(void *)(uintptr_t)in.handoff_va,
        map,AMD64_BOOTSTRAP_MAX_MAP_BYTES);
}

EFI_STATUS EFIAPI efi_main(EFI_HANDLE,EFI_SYSTEM_TABLE *);
static __typeof__(&efi_main) volatile reloc=efi_main;
EFI_STATUS EFIAPI efi_main(EFI_HANDLE image,EFI_SYSTEM_TABLE *st)
{
    if (!st||!st->BootServices||reloc!=efi_main) return EFI_DEVICE_ERROR;
    bs=st->BootServices;
    memset(&in,0,sizeof(in));
    in.acpi_rsdp_candidate=efi_acpi_root_pointer(st,&in.acpi_generation);
    used=0;
    port_write(UART+1,0); port_write(UART+3,128); port_write(UART,1);
    port_write(UART+1,0); port_write(UART+3,3); port_write(UART+2,7); port_write(UART+4,3);
    serial_write("\r\nNATIVE: EFI ENTRY\r\n");
    EFI_STATUS status=run(image);
    serial_write("NATIVE: ABORT BEFORE EXIT\r\n");
    while (used) {
        --used;
        bs->FreePages(owned[used].addr,owned[used].count);
    }
    return status;
}
