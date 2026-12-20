/*
 * MINIX profile of the native NetBSD x86 EFI boot path.
 *
 * The imported NetBSD EFI front end and the old MINIX BIOS libi386
 * currently have incompatible interfaces. Use EFI Simple File System
 * directly in this profile, and the same NetBSD bootx64/multiboot64.S
 * handoff. No BIOS interrupts, GRUB, or firmware calls after exit.
 */
#include <efi.h>
#include <efilib.h>
#include <elf.h>
#include <stdint.h>

#define PAGE 4096UL
#define LIMIT 0xfffff000ULL
#define MAX_FILE (64UL * 1024 * 1024)
#define MAX_USB_MEMORY_MODULE (896UL * 1024 * 1024)
#define MAP_BYTES (128UL * 1024)
/* The early i386 kernel maps itself high; preserve RSDP below that range. */
#define ACPI_LIMIT 0xf0000000UL
#define MAX_MODULES 12
#define MB_MAGIC 0x2badb002U
#define MB_HEADER 0x1badb002U

/* GNU-EFI releases differ in const qualification of CopyMem's source. */
static void
copy_bytes(void *dst, const void *src, UINTN bytes)
{
    CopyMem(dst, (void *)src, bytes);
}

struct mb_module {
    uint32_t start, end, string, reserved;
};
struct mb_range {
    uint32_t size;
    uint64_t base, length;
    uint32_t type;
} __attribute__((packed));
struct mb_info {
    uint32_t flags, lower, upper, bootdev, cmdline, mods_count, mods_addr;
    uint32_t symbols[4], mmap_length, mmap_addr;
    uint8_t reserved[128]; /* zero all optional Multiboot fields */
};
struct handoff {
    struct mb_info info;
    struct mb_module mods[MAX_MODULES];
    char names[MAX_MODULES][32];
    char cmdline[1024]; /* MINIX pre_init copies all 1024 bytes */
    struct mb_range ranges[MAP_BYTES / sizeof(EFI_MEMORY_DESCRIPTOR) + 2];
};
_Static_assert(sizeof(struct mb_range) == 24, "Multiboot map ABI");
_Static_assert(__builtin_offsetof(struct mb_info, mmap_addr) == 48, "Multiboot info ABI");
_Static_assert(sizeof(struct mb_module) == 16, "Multiboot module ABI");

static const char *const names[MAX_MODULES] = {
    "mod01_ds", "mod02_rs", "mod03_pm", "mod04_sched",
    "mod05_vfs", "mod06_memory", "mod07_tty", "mod08_mib",
    "mod09_vm", "mod10_pfs", "mod11_mfs", "mod12_init"
};
#if defined(MINIX_EFI_CD)
#define BOOT_ARGS "kernel bootcd=1 cdproberoot=1"
#elif defined(MINIX_EFI_USB)
#define BOOT_ARGS "kernel bootramdisk=1 ahci=yes"
#elif defined(MINIX_EFI_INSTALLED)
#define BOOT_ARGS "kernel"
#else
#define BOOT_ARGS "kernel rootdevname=c0d0p0"
#endif
static const char serial_argument[] = " console=tty00 serial_only=1";

/* Prefer the ACPI 2.0+ configuration table and fall back to ACPI 1.0. */
static const EFI_GUID acpi_guids[] = {
    {0x8868e871, 0xe4f1, 0x11d3, {0xbc, 0x22, 0, 0x80, 0xc7, 0x3c, 0x88, 0x81}},
    {0xeb9d2d30, 0x2d88, 0x11d3, {0x9a, 0x16, 0, 0x90, 0x27, 0x3f, 0xc1, 0x4d}},
};

static int
rsdp_checksum(const UINT8 *p, UINTN length)
{
    UINT8 sum = 0;
    while (length--) sum += *p++;
    return sum == 0;
}

static UINTN
rsdp_length(const void *table)
{
    const UINT8 *p = table;
    UINTN addr = (UINTN)table, n, i;
    static const char sig[] = "RSD PTR ";

    if (!addr || addr > ~(UINTN)0 - 20) return 0;
    for (i = 0; i < sizeof(sig) - 1; i++)
        if (p[i] != (UINT8)sig[i]) return 0;
    if (!rsdp_checksum(p, 20)) return 0;
    if (p[15] < 2) return 20;
    if (addr > ~(UINTN)0 - 36) return 0;
    n = p[20] | ((UINTN)p[21] << 8) | ((UINTN)p[22] << 16) |
        ((UINTN)p[23] << 24);
    if (n < 36 || n > PAGE || n > ~(UINTN)0 - addr ||
        !rsdp_checksum(p, n))
        return 0;
    return n;
}

static const void *
efi_acpi_rsdp(const EFI_SYSTEM_TABLE *system, UINTN *length)
{
    UINTN guid, i;
    *length = 0;
    if (system->ConfigurationTable == NULL) return NULL;
    for (guid = 0; guid < sizeof(acpi_guids) / sizeof(acpi_guids[0]); guid++) {
        for (i = 0; i < system->NumberOfTableEntries; i++) {
            const EFI_CONFIGURATION_TABLE *entry = &system->ConfigurationTable[i];
            if (CompareMem((void *)&entry->VendorGuid,
                          (void *)&acpi_guids[guid], sizeof(EFI_GUID)) != 0)
                continue;
            *length = rsdp_length(entry->VendorTable);
            if (*length && (guid != 0 || *length >= 36))
                return entry->VendorTable;
        }
    }
    *length = 0;
    return NULL;
}

static void
append_acpi_rsdp(char *out, uint32_t address)
{
    static const char prefix[] = " acpirsdp=";
    static const char hex[] = "0123456789abcdef";
    UINTN i;

    copy_bytes(out, prefix, sizeof(prefix) - 1);
    out += sizeof(prefix) - 1;
    for (i = 0; i < 8; i++)
        out[i] = hex[(address >> (28 - i * 4)) & 15];
    out[8] = 0;
}

/* Serialize a validated firmware clock before ExitBootServices.
 * UEFI defines UTC = local time + TimeZone (minutes); the offset already
 * includes any active daylight adjustment. Keep unspecified local time
 * for the guest TZ. The CMOS RTC remains the preferred source. */
static int
efi_clock_arg(const EFI_TIME *t, char *out, UINTN bytes)
{
    static const char prefix[] = " efi_clock=";
    static const unsigned days[] = {31,28,31,30,31,30,31,31,30,31,30,31};
    unsigned vals[6], width, i, j, last;
    int minutes;
    char *p;
    if (t->Year < 1970 || t->Year > 2099 || t->Month < 1 ||
        t->Month > 12 || t->Day < 1 || t->Hour > 23 ||
        t->Minute > 59 || t->Second > 59 ||
        (t->TimeZone != 2047 && (t->TimeZone < -1440 || t->TimeZone > 1440)))
        return 0;
    last = days[t->Month - 1];
    if (t->Month == 2 && t->Year % 4 == 0 &&
        (t->Year % 100 != 0 || t->Year % 400 == 0))
        last++;
    if (t->Day > last || bytes < sizeof(" efi_clock=000000000000.00 efi_clock_utc=1"))
        return 0;
    vals[0] = t->Year; vals[1] = t->Month; vals[2] = t->Day;
    vals[3] = t->Hour; vals[4] = t->Minute; vals[5] = t->Second;
    if (t->TimeZone != 2047) {
        minutes = (int)t->Hour * 60 + t->Minute + t->TimeZone;
        if (minutes < 0) {
            minutes += 1440;
            if (--vals[2] == 0) {
                if (--vals[1] == 0) {
                    vals[1] = 12;
                    if (--vals[0] < 1970) return 0;
                }
                vals[2] = days[vals[1] - 1];
                if (vals[1] == 2 && vals[0] % 4 == 0 &&
                    (vals[0] % 100 != 0 || vals[0] % 400 == 0))
                    vals[2]++;
            }
        } else if (minutes >= 1440) {
            minutes -= 1440;
            if (++vals[2] > last) {
                vals[2] = 1;
                if (++vals[1] > 12) {
                    vals[1] = 1;
                    if (++vals[0] > 2099) return 0;
                }
            }
        }
        vals[3] = (unsigned)minutes / 60;
        vals[4] = (unsigned)minutes % 60;
    }
    copy_bytes(out, prefix, sizeof(prefix) - 1);
    p = out + sizeof(prefix) - 1;
    for (i = 0; i < 6; i++) {
        width = i == 0 ? 4 : 2;
        if (i == 5) *p++ = '.';
        for (j = width; j; j--) {
            p[j-1] = '0' + vals[i] % 10;
            vals[i] /= 10;
        }
        p += width;
    }
    *p = 0;
    if (t->TimeZone != 2047)
        copy_bytes(p, " efi_clock_utc=1", sizeof(" efi_clock_utc=1"));
    return 1;
}

#ifdef MINIX_EFI_CONSOLE_MENU
/* Choose on firmware input before ExitBootServices. A headless machine
 * never waits for the menu; a display boot times out to the screen. */
static BOOLEAN
efi_choose_serial(void)
{
    EFI_EVENT events[2];
    EFI_INPUT_KEY key;
    EFI_STATUS s;
    UINTN index;
    BOOLEAN serial = FALSE;

    if (ST->ConIn == NULL || ST->ConIn->WaitForKey == NULL)
        return FALSE;
    s = uefi_call_wrapper(BS->CreateEvent, 5, EVT_TIMER, TPL_APPLICATION,
                          NULL, NULL, &events[0]);
    if (EFI_ERROR(s))
        return FALSE;
    s = uefi_call_wrapper(BS->SetTimer, 3, events[0], TimerRelative,
                          50000000ULL); /* 5 seconds in 100 ns units */
    if (!EFI_ERROR(s)) {
        events[1] = ST->ConIn->WaitForKey;
        Print(L"MINIX console: 1 = display (default), 2 = serial [5s]\r\n");
        for (;;) {
            s = uefi_call_wrapper(BS->WaitForEvent, 3, 2, events, &index);
            if (EFI_ERROR(s) || index == 0)
                break;
            s = uefi_call_wrapper(ST->ConIn->ReadKeyStroke, 2, ST->ConIn, &key);
            if (EFI_ERROR(s))
                continue;
            if (key.UnicodeChar == L'2' || key.UnicodeChar == L's' ||
                key.UnicodeChar == L'S') {
                serial = TRUE;
                break;
            }
            if (key.UnicodeChar == L'1' || key.UnicodeChar == L'\r')
                break;
        }
    }
    uefi_call_wrapper(BS->CloseEvent, 1, events[0]);
    return serial;
}
#endif

#ifdef MINIX_EFI_DISPLAY
static char *
append_num(char *out, unsigned int value, unsigned int base)
{
    static const char digits[] = "0123456789abcdef";
    char reverse[10];
    unsigned int n = 0;

    do {
        reverse[n++] = digits[value % base];
        value /= base;
    } while (value);
    while (n) *out++ = reverse[--n];
    return out;
}

/*
 * UEFI's text output stops at ExitBootServices. Carry only the validated
 * linear scanout to the user-space TTY in private boot parameters; the
 * Multiboot handoff, kernel/user ABI and BIOS path do not change.
 */
static BOOLEAN
efi_display(char *args, UINTN bytes)
{
    static EFI_GUID guid = EFI_GRAPHICS_OUTPUT_PROTOCOL_GUID;
    EFI_GRAPHICS_OUTPUT_PROTOCOL *gop;
    EFI_GRAPHICS_OUTPUT_MODE_INFORMATION *m;
    EFI_STATUS s;
    UINTN frame, size, row_bytes;
    static const char prefix[] = " gopfb=";
    char *end;

    s = uefi_call_wrapper(BS->HandleProtocol, 3, ST->ConsoleOutHandle,
                          &guid, (void **)&gop);
    if (EFI_ERROR(s))
        s = uefi_call_wrapper(BS->LocateProtocol, 3, &guid, NULL,
                              (void **)&gop);
    if (EFI_ERROR(s) || gop == NULL || gop->Mode == NULL ||
        gop->Mode->Info == NULL ||
        gop->Mode->SizeOfInfo < sizeof(*m))
        return FALSE;
    m = gop->Mode->Info;
    frame = gop->Mode->FrameBufferBase;
    if (m->PixelFormat != PixelRedGreenBlueReserved8BitPerColor &&
        m->PixelFormat != PixelBlueGreenRedReserved8BitPerColor)
        return FALSE;
    if (m->HorizontalResolution < 640 || m->HorizontalResolution > 8192 ||
        m->VerticalResolution < 400 || m->VerticalResolution > 8192 ||
        m->PixelsPerScanLine < m->HorizontalResolution ||
        m->PixelsPerScanLine > 8192)
        return FALSE;
    row_bytes = (UINTN)m->PixelsPerScanLine * 4;
    size = row_bytes * 400; /* TTY uses only an 80x25 grid */
    if (frame < 0x100000 || (frame & (PAGE - 1)) ||
        frame > LIMIT || size > LIMIT - frame ||
        size > gop->Mode->FrameBufferSize)
        return FALSE;
    if (bytes < 32) return FALSE;
    copy_bytes(args, prefix, sizeof(prefix) - 1);
    end = append_num(args + sizeof(prefix) - 1, (unsigned int)frame, 16);
    *end++ = ',';
    end = append_num(end, m->PixelsPerScanLine, 10);
    *end++ = ',';
    *end++ = '0' + m->PixelFormat;
    *end = 0;
    return TRUE;
}
#endif

#if !defined(MINIX_EFI_CD) && !defined(MINIX_EFI_USB)
static const char ahci_argument[] = " ahci=yes ahci_verbose=2";
_Static_assert(sizeof("kernel rootesp=00000000000000000000000000000000") +
    sizeof(serial_argument) + sizeof(ahci_argument) + 64 <=
    sizeof(((struct handoff *)0)->cmdline), "AHCI boot command line fits");

#ifdef MINIX_EFI_INSTALLED
/* UEFI Hard Drive Media Device Path: raw MBR disk signature or GPT
 * partition GUID. Keep disk byte order identical to cdprobe -M/-P. */
static EFI_STATUS
boot_identity(EFI_HANDLE device, char *out, UINTN bytes)
{
    static const char hex[] = "0123456789abcdef";
    EFI_DEVICE_PATH *node;
    EFI_STATUS s;
    UINTN i, j, count, prefix_bytes;
    const char *prefix;
    UINT8 nonzero;

    s = uefi_call_wrapper(BS->HandleProtocol, 3, device,
                          &DevicePathProtocol, (void **)&node);
    if (EFI_ERROR(s) || node == NULL) return EFI_NOT_FOUND;
    for (i = 0; i < 64 && !IsDevicePathEnd(node); i++) {
        const UINT8 *raw = (const UINT8 *)node;
        UINTN len = DevicePathNodeLength(node);

        if (len < sizeof(*node)) return EFI_INVALID_PARAMETER;
        if (DevicePathType(node) == MEDIA_DEVICE_PATH &&
            DevicePathSubType(node) == MEDIA_HARDDRIVE_DP) {
            if (len != 42) return EFI_INVALID_PARAMETER;
            if (raw[40] == 1 && raw[41] == 1) {
                prefix = "kernel rootmbr=";
                prefix_bytes = sizeof("kernel rootmbr=") - 1;
                count = 4;
            } else if (raw[40] == 2 && raw[41] == 2) {
                prefix = "kernel rootesp=";
                prefix_bytes = sizeof("kernel rootesp=") - 1;
                count = 16;
            } else return EFI_UNSUPPORTED;
            nonzero = 0;
            for (j = 0; j < count; j++) nonzero |= raw[24+j];
            if (!nonzero) return EFI_UNSUPPORTED;
            if (bytes < prefix_bytes + 2*count + 1)
                return EFI_INVALID_PARAMETER;
            copy_bytes(out, prefix, prefix_bytes);
            out += prefix_bytes;
            for (j = 0; j < count; j++) {
                out[2*j] = hex[raw[24+j] >> 4];
                out[2*j+1] = hex[raw[24+j] & 15];
            }
            out[2*count] = 0;
            return EFI_SUCCESS;
        }
        node = NextDevicePathNode(node);
    }
    return EFI_NOT_FOUND;
}
#endif

/* Use the hardware path of the loaded ESP, never the order in which
 * firmware enumerates filesystems. IDE primary master/slave and AHCI
 * ports are not MINIX device numbers; rootmbr/rootesp resolve the disk. */
static EFI_STATUS
boot_disk(EFI_HANDLE device, BOOLEAN *sata, UINTN *disk)
{
    EFI_DEVICE_PATH *node;
    EFI_STATUS s;
    UINTN i;

    s = uefi_call_wrapper(BS->HandleProtocol, 3, device,
                          &DevicePathProtocol, (void **)&node);
    if (EFI_ERROR(s) || node == NULL) return EFI_NOT_FOUND;
    *sata = FALSE;
    for (i = 0; i < 64 && !IsDevicePathEnd(node); i++) {
        UINTN len = DevicePathNodeLength(node);
        const UINT8 *raw = (const UINT8 *)node;

        if (len < sizeof(*node)) return EFI_INVALID_PARAMETER;
        if (DevicePathType(node) == MESSAGING_DEVICE_PATH) {
            /* UEFI messaging payload follows the four-byte node header.
             * Read bytes to avoid unaligned multi-byte accesses. */
            if (DevicePathSubType(node) == MSG_SATA_DP) {
                if (len != sizeof(SATA_DEVICE_PATH)) return EFI_INVALID_PARAMETER;
                *sata = TRUE;
                *disk = raw[4] | ((UINTN)raw[5] << 8);
                return EFI_SUCCESS;
            }
            if (DevicePathSubType(node) == MSG_ATAPI_DP) {
                if (len != 8 || raw[4] > 1 || raw[5] > 1)
                    return EFI_INVALID_PARAMETER;
                *disk = 2 * raw[4] + raw[5];
                return EFI_SUCCESS;
            }
        }
        node = NextDevicePathNode(node);
    }
    return EFI_UNSUPPORTED;
}
#endif

extern char multiboot64_start[];
extern uint32_t multiboot64_size;
typedef void (*handoff_fn)(UINTN, UINTN, uint32_t);

struct allocation { EFI_PHYSICAL_ADDRESS addr; UINTN pages; };
static struct allocation allocations[MAX_MODULES + 5];
static UINTN allocated;

static EFI_STATUS
pages(EFI_ALLOCATE_TYPE how, EFI_MEMORY_TYPE type, UINTN bytes,
      EFI_PHYSICAL_ADDRESS *address)
{
    EFI_STATUS s;
    UINTN n = EFI_SIZE_TO_PAGES(bytes);
    if (!n || allocated >= sizeof(allocations) / sizeof(allocations[0]))
        return EFI_OUT_OF_RESOURCES;
    if (how == AllocateMaxAddress)
        *address = type == EfiACPIReclaimMemory ? ACPI_LIMIT - 1 : LIMIT - 1;
    s = uefi_call_wrapper(BS->AllocatePages, 4, how, type, n, address);
    if (!EFI_ERROR(s)) {
        allocations[allocated++] = (struct allocation){*address, n};
    }
    return s;
}

static EFI_STATUS
read_file(EFI_FILE_HANDLE root, const char *name, void **data, UINTN *bytes)
{
    static const CHAR16 prefix[] = L"\\boot\\minix_default\\";
    CHAR16 path[128];
    EFI_FILE_HANDLE f;
    EFI_FILE_INFO *info;
    EFI_STATUS s;
    UINTN i = 0, j = 0, n, limit = MAX_FILE;
#ifdef MINIX_EFI_USB
    if (name == names[5]) limit = MAX_USB_MEMORY_MODULE;
#endif
    *data = NULL;
    while (prefix[i]) { path[i] = prefix[i]; i++; }
    while (name[j] && i + 1 < sizeof(path) / sizeof(path[0]))
        path[i++] = (CHAR16)name[j++];
    if (name[j]) return EFI_INVALID_PARAMETER;
    path[i] = 0;
    s = uefi_call_wrapper(root->Open, 5, root, &f, path,
                          EFI_FILE_MODE_READ, 0);
    if (EFI_ERROR(s)) return s;
    info = LibFileInfo(f);
    if (info == NULL) {
        s = EFI_DEVICE_ERROR;
        goto close;
    }
    if (info->FileSize == 0 || info->FileSize > limit) {
        s = EFI_LOAD_ERROR;
        FreePool(info);
        goto close;
    }
    n = (UINTN)info->FileSize;
    FreePool(info);
    *bytes = n;
    *data = AllocatePool(n);
    if (*data == NULL) {
        s = EFI_OUT_OF_RESOURCES;
        goto close;
    }
    s = uefi_call_wrapper(f->Read, 3, f, &n, *data);
    if (!EFI_ERROR(s) && n != *bytes) s = EFI_LOAD_ERROR;
    if (EFI_ERROR(s)) {
        FreePool(*data);
        *data = NULL;
    }
close:
    uefi_call_wrapper(f->Close, 1, f);
    return s;
}

static EFI_STATUS
load_kernel(const void *data, UINTN length, uint32_t *entry)
{
    const Elf32_Ehdr *e = data;
    const Elf32_Phdr *p;
    EFI_PHYSICAL_ADDRESS base = LIMIT, end = 0, address;
    EFI_STATUS s;
    UINTN i, j;
    int header = 0, executable_entry = 0;

    /* Only the actual MINIX ELF32/Multiboot1 format is accepted. */
    if (length < sizeof(*e) || e->e_ident[EI_MAG0] != ELFMAG0 ||
        e->e_ident[EI_MAG1] != ELFMAG1 || e->e_ident[EI_MAG2] != ELFMAG2 ||
        e->e_ident[EI_MAG3] != ELFMAG3 ||
        e->e_ident[EI_CLASS] != ELFCLASS32 ||
        e->e_ident[EI_DATA] != ELFDATA2LSB ||
        e->e_ident[EI_VERSION] != EV_CURRENT ||
        e->e_version != EV_CURRENT || e->e_type != ET_EXEC ||
        e->e_machine != EM_386 || e->e_phentsize != sizeof(*p) ||
        e->e_phoff > length || e->e_phnum == 0 ||
        e->e_phnum > (length - e->e_phoff) / sizeof(*p))
        return EFI_LOAD_ERROR;
    for (i = 0; i + 12 <= length && i + 12 <= 8192; i += 4) {
        uint32_t words[3];
        copy_bytes(words, (const char *)data + i, sizeof(words));
        if (words[0] == MB_HEADER && words[0] + words[1] + words[2] == 0 &&
            (words[1] & ~3U) == 0) {
            header = 1;
            break;
        }
    }
    if (!header) return EFI_LOAD_ERROR;
    p = (const Elf32_Phdr *)((const char *)data + e->e_phoff);
    for (i = 0; i < e->e_phnum; i++) {
        uint64_t start, stop;
        if (p[i].p_type != PT_LOAD || !p[i].p_memsz) continue;
        start = p[i].p_paddr;
        stop = start + p[i].p_memsz;
        if (start < 0x100000 || stop > LIMIT ||
            p[i].p_filesz > p[i].p_memsz || p[i].p_offset > length ||
            p[i].p_filesz > length - p[i].p_offset)
            return EFI_LOAD_ERROR;
        for (j = 0; j < i; j++) {
            if (p[j].p_type == PT_LOAD && p[j].p_memsz &&
                start < (uint64_t)p[j].p_paddr + p[j].p_memsz &&
                p[j].p_paddr < stop)
                return EFI_LOAD_ERROR;
        }
        if (start < base) base = start;
        if (stop > end) end = stop;
        if ((p[i].p_flags & PF_X) && e->e_entry >= p[i].p_vaddr &&
            (uint64_t)e->e_entry < (uint64_t)p[i].p_vaddr + p[i].p_filesz) {
            *entry = p[i].p_paddr + (e->e_entry - p[i].p_vaddr);
            executable_entry = 1;
        }
    }
    if (!executable_entry || end <= base) return EFI_LOAD_ERROR;
    base &= ~(PAGE - 1);
    end = (end + PAGE - 1) & ~(PAGE - 1);
    if (end - base > MAX_FILE) return EFI_LOAD_ERROR;
    address = base;
    s = pages(AllocateAddress, EfiLoaderData, end - base, &address);
    if (EFI_ERROR(s)) return s;
    SetMem((void *)(UINTN)base, end - base, 0);
    for (i = 0; i < e->e_phnum; i++) {
        if (p[i].p_type != PT_LOAD || !p[i].p_filesz) continue;
        copy_bytes((void *)(UINTN)p[i].p_paddr,
                (const char *)data + p[i].p_offset, p[i].p_filesz);
    }
    return EFI_SUCCESS;
}

static uint32_t
memory_type(const EFI_MEMORY_DESCRIPTOR *d)
{
    switch (d->Type) {
    case EfiLoaderCode:
    case EfiLoaderData:
    case EfiBootServicesCode:
    case EfiBootServicesData:
    case EfiConventionalMemory:
        return (d->Attribute & EFI_MEMORY_WB) ? 1 : 2;
    case EfiACPIReclaimMemory: return 3;
    case EfiACPIMemoryNVS: return 4;
    case EfiUnusableMemory: return 5;
    default: return 2;
    }
}

static EFI_STATUS
make_map(struct handoff *h, const void *map, UINTN bytes, UINTN stride)
{
    UINTN i, n = 0, j, merged = 0;
    struct mb_range *r = h->ranges;
    if (stride < sizeof(EFI_MEMORY_DESCRIPTOR) || bytes % stride)
        return EFI_LOAD_ERROR;
    for (i = 0; i < bytes; i += stride) {
        const EFI_MEMORY_DESCRIPTOR *d =
            (const EFI_MEMORY_DESCRIPTOR *)((const char *)map + i);
        uint64_t start = d->PhysicalStart, len;
        if (start >= LIMIT || d->NumberOfPages == 0) continue;
        len = d->NumberOfPages > (LIMIT - start) / PAGE ?
              LIMIT - start : d->NumberOfPages * PAGE;
        if (n == sizeof(h->ranges) / sizeof(r[0])) return EFI_OUT_OF_RESOURCES;
        r[n++] = (struct mb_range){20, start, len, memory_type(d)};
    }
    /* Firmware is not required to return descriptors in address order. */
    for (i = 1; i < n; i++) {
        struct mb_range v = r[i];
        for (j = i; j && r[j-1].base > v.base; j--) r[j] = r[j-1];
        r[j] = v;
    }
    for (i = 0; i < n; i++) {
        if (merged && r[merged-1].base + r[merged-1].length == r[i].base &&
            r[merged-1].type == r[i].type)
            r[merged-1].length += r[i].length;
        else
            r[merged++] = r[i];
    }
    h->info.lower = h->info.upper = 0;
    for (i = 0; i < merged; i++) {
        uint64_t stop = r[i].base + r[i].length;
        if (r[i].type != 1) continue;
        if (r[i].base == 0)
            h->info.lower = (stop < 0xa0000 ? stop : 0xa0000) / 1024;
        if (r[i].base <= 0x100000 && stop > 0x100000)
            h->info.upper = (stop - 0x100000) / 1024;
    }
    h->info.mmap_addr = (uint32_t)(UINTN)r;
    h->info.mmap_length = merged * sizeof(r[0]);
    return merged ? EFI_SUCCESS : EFI_LOAD_ERROR;
}

EFI_STATUS
efi_main(EFI_HANDLE image, EFI_SYSTEM_TABLE *system)
{
    EFI_LOADED_IMAGE *loaded;
    EFI_FILE_HANDLE root = NULL;
    EFI_STATUS s;
    EFI_PHYSICAL_ADDRESS hpa = 0, mpa = 0, tpa = 0, addr;
    struct handoff *h;
    void *file = NULL;
    UINTN bytes, i, map_bytes, key, stride, arg_end;
    UINT32 version;
    uint32_t entry = 0;

    InitializeLib(image, system);
    Print(L"MINIX native NetBSD EFI profile (Multiboot1)\r\n");
    s = uefi_call_wrapper(BS->HandleProtocol, 3, image,
                          &LoadedImageProtocol, (void **)&loaded);
    if (EFI_ERROR(s)) goto fail;
    root = LibOpenRoot(loaded->DeviceHandle);
    if (root == NULL) { s = EFI_NOT_FOUND; goto fail; }

    s = read_file(root, "kernel", &file, &bytes);
    if (EFI_ERROR(s)) goto fail;
    s = load_kernel(file, bytes, &entry);
    FreePool(file); file = NULL;
    if (EFI_ERROR(s)) goto fail;

    s = pages(AllocateMaxAddress, EfiLoaderData, sizeof(*h), &hpa);
    if (EFI_ERROR(s)) goto fail;
    h = (void *)(UINTN)hpa;
    SetMem(h, sizeof(*h), 0);
    copy_bytes(h->cmdline, BOOT_ARGS, sizeof(BOOT_ARGS));
    arg_end = sizeof(BOOT_ARGS) - 1;
#if !defined(MINIX_EFI_CD) && !defined(MINIX_EFI_USB)
    BOOLEAN sata = FALSE;
    UINTN disk = 0;
    s = boot_disk(loaded->DeviceHandle, &sata, &disk);
#ifdef MINIX_EFI_INSTALLED
    if (EFI_ERROR(s)) {
        Print(L"MINIX: unsupported installed boot device\r\n");
        s = EFI_UNSUPPORTED;
        goto fail;
    }
    s = boot_identity(loaded->DeviceHandle, h->cmdline, sizeof(h->cmdline));
    if (EFI_ERROR(s)) {
        Print(L"MINIX: installed ESP lacks a valid disk identity\r\n");
        goto fail;
    }
    arg_end = 0;
    while (h->cmdline[arg_end]) arg_end++;
#endif
    if (!EFI_ERROR(s) && sata) {
        copy_bytes(h->cmdline + arg_end, ahci_argument,
                sizeof(ahci_argument));
        arg_end += sizeof(ahci_argument) - 1;
        Print(L"MINIX: using AHCI for SATA boot disk\r\n");
    }
#endif
#ifdef MINIX_EFI_DISPLAY
    if (efi_display(h->cmdline + arg_end, sizeof(h->cmdline) - arg_end)) {
#ifdef MINIX_EFI_CONSOLE_MENU
        if (efi_choose_serial()) {
            /* Replace the tentative GOP argument rather than appending
             * two mutually exclusive console requests to the kernel. */
            copy_bytes(h->cmdline + arg_end, serial_argument,
                       sizeof(serial_argument));
            Print(L"MINIX: using the serial console\r\n");
        } else
#endif
            Print(L"MINIX: using the UEFI display and PC keyboard\r\n");
    } else {
        Print(L"MINIX: no compatible UEFI framebuffer; using serial\r\n");
        copy_bytes(h->cmdline + arg_end, serial_argument, sizeof(serial_argument));
    }
#else
    copy_bytes(h->cmdline + arg_end, serial_argument, sizeof(serial_argument));
#endif
    /* Preserve RSDP beyond ExitBootServices in memory excluded from RAM
     * allocation by make_map(). The ACPI tables remain in firmware memory. */
    {
        UINTN rsdp_bytes = 0;
        const void *rsdp = efi_acpi_rsdp(system, &rsdp_bytes);
        if (rsdp != NULL) {
            s = pages(AllocateMaxAddress, EfiACPIReclaimMemory, rsdp_bytes, &addr);
            if (!EFI_ERROR(s)) {
                SetMem((void *)(UINTN)addr, PAGE, 0);
                copy_bytes((void *)(UINTN)addr, rsdp, rsdp_bytes);
                arg_end = 0;
                while (h->cmdline[arg_end]) arg_end++;
                if (sizeof(h->cmdline) - arg_end >= sizeof(" acpirsdp=00000000")) {
                    append_acpi_rsdp(h->cmdline + arg_end, (uint32_t)addr);
#ifdef MINIX_EFI_ACPI_SERVICE
                    /* Experimental userspace ACPICA: opt in only after
                     * passing a validated RSDP, not merely on UEFI boot. */
                    arg_end += sizeof(" acpirsdp=00000000") - 1;
                    if (sizeof(h->cmdline) - arg_end >= sizeof(" acpi=yes"))
                        copy_bytes(h->cmdline + arg_end, " acpi=yes", sizeof(" acpi=yes"));
#endif
                    Print(L"MINIX: ACPI RSDP from UEFI configuration table\r\n");
                }
            } else {
                Print(L"MINIX: unable to preserve ACPI RSDP\r\n");
            }
        } else {
            Print(L"MINIX: no usable UEFI ACPI configuration table\r\n");
        }
    }
    {
        EFI_TIME now;
        arg_end = 0;
        while (h->cmdline[arg_end]) arg_end++;
        if (!EFI_ERROR(uefi_call_wrapper(system->RuntimeServices->GetTime,
                                         2, &now, NULL)))
            (void)efi_clock_arg(&now, h->cmdline + arg_end,
                                sizeof(h->cmdline) - arg_end);
    }
    h->info.flags = 0x4d; /* memory, command line, modules, memory map */
    h->info.cmdline = (uint32_t)(UINTN)h->cmdline;
    h->info.mods_count = MAX_MODULES;
    h->info.mods_addr = (uint32_t)(UINTN)h->mods;
    for (i = 0; i < MAX_MODULES; i++) {
        UINTN j = 0;
        s = read_file(root, names[i], &file, &bytes);
        if (EFI_ERROR(s)) goto fail;
        s = pages(AllocateMaxAddress, EfiLoaderData, bytes, &addr);
        if (EFI_ERROR(s)) goto fail;
        copy_bytes((void *)(UINTN)addr, file, bytes);
        FreePool(file); file = NULL;
        while (names[i][j]) { h->names[i][j] = names[i][j]; j++; }
        h->mods[i].start = (uint32_t)addr;
        h->mods[i].end = (uint32_t)(addr + bytes);
        h->mods[i].string = (uint32_t)(UINTN)h->names[i];
    }
    uefi_call_wrapper(root->Close, 1, root);
    root = NULL;

    if (!multiboot64_size || multiboot64_size > PAGE) {
        s = EFI_LOAD_ERROR;
        goto fail;
    }
    s = pages(AllocateMaxAddress, EfiLoaderCode, PAGE, &tpa);
    if (EFI_ERROR(s)) goto fail;
    copy_bytes((void *)(UINTN)tpa, multiboot64_start, multiboot64_size);
    s = pages(AllocateMaxAddress, EfiLoaderData, MAP_BYTES, &mpa);
    if (EFI_ERROR(s)) goto fail;
    Print(L"MINIX: kernel and 12 modules loaded; exiting boot services\r\n");

    /* No allocation, printing, or file I/O between GetMemoryMap and exit. */
    for (i = 0; i < 4; i++) {
        map_bytes = MAP_BYTES;
        s = uefi_call_wrapper(BS->GetMemoryMap, 5, &map_bytes,
                              (void *)(UINTN)mpa, &key, &stride, &version);
        if (EFI_ERROR(s)) break;
        s = make_map(h, (const void *)(UINTN)mpa, map_bytes, stride);
        if (EFI_ERROR(s)) break;
        s = uefi_call_wrapper(BS->ExitBootServices, 2, image, key);
        if (!EFI_ERROR(s)) {
            ((handoff_fn)(UINTN)tpa)(entry, hpa, MB_MAGIC);
            break;
        }
        if (s != EFI_INVALID_PARAMETER) break;
    }
    /* Firmware may have partially shut down even if exit failed. */
    for (;;) __asm__ volatile ("cli; hlt");
fail:
    Print(L"MINIX EFI load failed: %r\r\n", s);
    if (file != NULL) FreePool(file);
    if (root != NULL) uefi_call_wrapper(root->Close, 1, root);
    while (allocated) {
        allocated--;
        uefi_call_wrapper(BS->FreePages, 2, allocations[allocated].addr,
                          allocations[allocated].pages);
    }
    return s;
}
