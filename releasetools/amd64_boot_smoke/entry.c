/* Experimental native x86-64 EFI execution proof; not a MINIX kernel. */
#if !defined(__x86_64__) || !defined(__LP64__)
#error "amd64 smoke requires the native x86-64 LP64 compiler model"
#endif

#include <stdint.h>
#include <stddef.h>
#include <elf.h>
#include <efi.h>
#include "serial.h"
#include "payload_contract.h"

_Static_assert(sizeof(void *) == 8, "native pointers");
_Static_assert(sizeof(uintptr_t) == 8, "native address model");
_Static_assert(sizeof(Elf64_Ehdr) == 64, "ELF64 header");
_Static_assert(sizeof(Elf64_Phdr) == 56, "ELF64 program header");
_Static_assert(sizeof(EFI_MEMORY_DESCRIPTOR) == sizeof(struct amd64_efi_memory_descriptor), "EFI descriptor ABI");
_Static_assert(EfiLoaderCode == AMD64_EFI_LOADER_CODE && EfiLoaderData == AMD64_EFI_LOADER_DATA && EfiConventionalMemory == AMD64_EFI_CONVENTIONAL_MEMORY, "EFI memory types");

extern __attribute__((noreturn)) void smoke_enter(uint64_t, uint64_t, const struct smoke_handoff *);

static __attribute__((noreturn)) void
halt(void)
{
    __asm__ volatile("cli");
    for (;;) __asm__ volatile("hlt");
}

extern const unsigned char smoke_payload_start[], smoke_payload_end[];

/* The only supported image is the linked-in, one-page test payload.  Copy
 * headers to aligned objects, verify the ranges before reading/copying,
 * and reject anything outside the deliberately restricted format. */
static void
copy_bytes(void *dest, const unsigned char *src, size_t count)
{
    unsigned char *out = dest;
    for (size_t i = 0; i < count; ++i)
        out[i] = src[i];
}

static EFI_STATUS
execute_payload(EFI_HANDLE image_handle, EFI_BOOT_SERVICES *bs)
{
    const unsigned char *image = smoke_payload_start;
    uintptr_t begin = (uintptr_t)image, end = (uintptr_t)smoke_payload_end;
    Elf64_Ehdr eh;
    Elf64_Phdr ph;
    EFI_PHYSICAL_ADDRESS addr = 0, data = 0;
    EFI_STATUS status;
    struct smoke_handoff *info;
    UINTN map_size, key, descriptor_size;
    UINT32 descriptor_version;
    size_t size;

    if (end < begin || end - begin > SMOKE_MAX_FILE_SIZE ||
        end - begin < sizeof(eh))
        return EFI_LOAD_ERROR;
    size = (size_t)(end - begin);
    copy_bytes(&eh, image, sizeof(eh));
    if (eh.e_ident[EI_MAG0] != ELFMAG0 || eh.e_ident[EI_MAG1] != ELFMAG1 ||
        eh.e_ident[EI_MAG2] != ELFMAG2 || eh.e_ident[EI_MAG3] != ELFMAG3 ||
        eh.e_ident[EI_CLASS] != ELFCLASS64 || eh.e_ident[EI_DATA] != ELFDATA2LSB ||
        eh.e_ident[EI_VERSION] != EV_CURRENT || eh.e_version != EV_CURRENT ||
        eh.e_type != ET_EXEC || eh.e_machine != EM_X86_64 ||
        eh.e_ehsize != sizeof(eh) || eh.e_phentsize != sizeof(ph) ||
        eh.e_phnum != 1 || eh.e_phoff != sizeof(eh) ||
        eh.e_phoff > size || size - eh.e_phoff < sizeof(ph))
        return EFI_LOAD_ERROR;
    copy_bytes(&ph, image + eh.e_phoff, sizeof(ph));
    if (ph.p_type != PT_LOAD || ph.p_flags != (PF_R | PF_X) ||
        ph.p_vaddr != SMOKE_VADDR || ph.p_paddr != SMOKE_VADDR ||
        ph.p_align != SMOKE_PAGE_SIZE || ph.p_offset != SMOKE_PAGE_SIZE ||
        ph.p_filesz == 0 || ph.p_filesz != ph.p_memsz ||
#ifdef MINIX_BOOT_CORE
        ph.p_filesz > AMD64_CORE_RX_PAGES * SMOKE_PAGE_SIZE ||
#endif
        ph.p_filesz > SMOKE_CODE_BYTES || ph.p_offset > size ||
        ph.p_filesz > size - ph.p_offset || eh.e_entry < ph.p_vaddr ||
        eh.e_entry - ph.p_vaddr >= ph.p_filesz)
        return EFI_LOAD_ERROR;

    status = bs->AllocatePages(AllocateAnyPages, EfiLoaderCode, SMOKE_CODE_PAGES, &addr);
    if (EFI_ERROR(status))
        return status;
    if (!addr || addr > UINTPTR_MAX - SMOKE_CODE_BYTES ||
        (addr & (SMOKE_PAGE_SIZE - 1)) != 0) {
        bs->FreePages(addr, SMOKE_CODE_PAGES);
        return EFI_LOAD_ERROR;
    }
#ifdef MINIX_NATIVE_USER_SMOKE
    for (size_t i = 0; i < SMOKE_CODE_BYTES; ++i)
        ((volatile unsigned char *)(uintptr_t)addr)[i] = 0;
#endif
    copy_bytes((void *)(uintptr_t)addr, image + ph.p_offset, (size_t)ph.p_filesz);

    status = bs->AllocatePages(AllocateAnyPages, EfiLoaderData, SMOKE_DATA_PAGES, &data);
    if (EFI_ERROR(status)) {
        bs->FreePages(addr, SMOKE_CODE_PAGES);
        return status;
    }
    if (!data || data > UINT64_MAX - SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE ||
        (data & (SMOKE_PAGE_SIZE - 1)) != 0) {
        bs->FreePages(data, SMOKE_DATA_PAGES);
        bs->FreePages(addr, SMOKE_CODE_PAGES);
        return EFI_LOAD_ERROR;
    }
    info = (void *)(uintptr_t)data;
    info->magic = SMOKE_MAGIC;
    info->data_base = data;
    info->code_base = addr;
    info->map_addr = data + SMOKE_PAGE_SIZE;
    info->stack_base = info->map_addr + SMOKE_MAP_BYTES;
    info->reserved = 0;

    /* All allocations precede the final snapshot. On an invalid key, the
     * only subsequent firmware operations are the bounded map/exit retry.
     * Once ExitBootServices has been attempted, do not return to firmware. */
    for (unsigned int attempt = 0; attempt < 3; ++attempt) {
        map_size = SMOKE_MAP_BYTES;
        status = bs->GetMemoryMap(&map_size,
            (void *)(uintptr_t)info->map_addr, &key,
            &descriptor_size, &descriptor_version);
        if (EFI_ERROR(status) || map_size == 0 || map_size > SMOKE_MAP_BYTES ||
            descriptor_size < sizeof(EFI_MEMORY_DESCRIPTOR) ||
            descriptor_size % 8 != 0 || map_size % descriptor_size != 0 ||
            descriptor_version != SMOKE_MEMORY_DESCRIPTOR_VERSION) {
            if (attempt != 0)
                halt();
            bs->FreePages(data, SMOKE_DATA_PAGES);
            bs->FreePages(addr, SMOKE_CODE_PAGES);
            return EFI_LOAD_ERROR;
        }
        info->map_size = map_size;
        info->descriptor_size = descriptor_size;
        info->descriptor_version = descriptor_version;
        status = bs->ExitBootServices(image_handle, key);
        if (status == EFI_SUCCESS) {
            __asm__ volatile("cli" : : : "memory");
            if (serial_write("\r\nMINIX AMD64 EFI SMOKE: EXITED BOOT SERVICES\r\n") != 0)
                halt();
            smoke_enter(info->stack_base + SMOKE_STACK_PAGES * SMOKE_PAGE_SIZE,
                addr + (eh.e_entry - ph.p_vaddr), info);
        }
        if (status != EFI_INVALID_PARAMETER)
            halt();
    }
    halt();

}

EFI_STATUS EFIAPI efi_main(EFI_HANDLE, EFI_SYSTEM_TABLE *);
/* An absolute reference supplies a real PE/COFF DIR64 base relocation. */
__attribute__((used)) static __typeof__(&efi_main) volatile entry_reloc = efi_main;

EFI_STATUS EFIAPI
efi_main(EFI_HANDLE image_handle, EFI_SYSTEM_TABLE *st)
{
    if (entry_reloc != efi_main || !st || !st->BootServices ||
        !st->BootServices->AllocatePages || !st->BootServices->FreePages ||
        !st->BootServices->GetMemoryMap || !st->BootServices->ExitBootServices)
        return EFI_DEVICE_ERROR;

    /* 115200 baud, 8N1, no UART interrupts. */
    port_write(UART + 1u, 0);
    port_write(UART + 3u, 0x80u);
    port_write(UART, 1);
    port_write(UART + 1u, 0);
    port_write(UART + 3u, 3);
    port_write(UART + 2u, 7);
    port_write(UART + 4u, 3);
    if (serial_write("\r\nMINIX AMD64 EFI SMOKE: ENTRY\r\n") != 0)
        return EFI_DEVICE_ERROR;
    return execute_payload(image_handle, st->BootServices);
}
