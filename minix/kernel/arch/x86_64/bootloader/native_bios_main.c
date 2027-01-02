/* Native BIOS Multiboot shim. Only this firmware-specific translation
 * accesses low physical addresses; the actual ELF and final root producer
 * is shared with the EFI loader. No disk writes or firmware calls. */
#include "native_bios_map.h"
#include <minix/com.h>
#include <minix/type.h>
#include <string.h>
#include "native_boot_serial.h"

#define PAGE MINIX_AMD64_BOOT_PAGE_SIZE
#define ROUND(n) (((n)+PAGE-1)&~(PAGE-1))
#define MBI_MAGIC UINT32_C(0x2badb002)
#define MBI_FLAGS_REQUIRED UINT32_C(0x49) /* memory, modules, E820 map */
#define MBI_PREFIX_BYTES 52u
#define MODULE_BYTES 16u
#define MODULE_MAX_BYTES (64u*1024u*1024u)

extern unsigned char __bios_code_base[],__bios_code_end[];
extern unsigned char __bios_data_base[],__bios_data_end[];

static struct amd64_loader_input in;
static struct amd64_bios_claim claims[AMD64_BIOS_MAX_CLAIMS];
static size_t claim_count;
static struct amd64_bios_map initial;
static unsigned char raw_map[AMD64_BIOS_MMAP_MAX_RECORDS*AMD64_BIOS_MMAP_RECORD_BYTES];
static uint64_t low_end,upper_end;

static uint32_t
get32(const unsigned char *p)
{
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 |
        (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}

static __attribute__((noreturn)) void
reject(const char *reason)
{
    serial_write("NATIVE: BIOS REJECTED "); serial_write(reason); serial_write("\r\n");
    for (;;) __asm__ volatile("cli; hlt");
}

/* Before examining the full E820 inventory, bootloader metadata is read
 * only within the contiguous conventional-memory bounds supplied in the
 * mandatory Multiboot prefix. The prefix itself is a trusted bootloader
 * pointer (not a firmware pointer or an arbitrary native address). */
static int
readable(uint64_t a,uint64_t n)
{
    return a>=PAGE&&n&&((a<low_end&&n<=low_end-a)||
        (a>=AMD64_BIOS_RAM_BASE&&a<upper_end&&n<=upper_end-a));
}

static void
claim(uint64_t base,uint64_t end,enum amd64_bios_claim_kind kind)
{
    if (claim_count==AMD64_BIOS_MAX_CLAIMS||base>=end) reject("claim capacity");
    claims[claim_count++]=(struct amd64_bios_claim){base,end,kind};
}

static uint64_t
allocate(uint64_t bytes)
{
    for (size_t i=0;i<initial.count;++i) {
        const struct amd64_efi_memory_descriptor *d=&initial.descriptors[i];
        uint64_t base=d->physical_start,end=base+d->pages*PAGE;
        if (d->type!=AMD64_EFI_CONVENTIONAL_MEMORY||base>=MINIX_AMD64_BOOT_ALLOC_LIMIT) continue;
        if (end>MINIX_AMD64_BOOT_ALLOC_LIMIT) end=MINIX_AMD64_BOOT_ALLOC_LIMIT;
        if (bytes<=end-base) {
            claim(base,base+bytes,AMD64_BIOS_CLAIM_DATA);
            return base;
        }
    }
    reject("native destination space");
}

__attribute__((noreturn)) void
amd64_native_bios_main(uint32_t magic,uint32_t info)
{
    port_write(UART+1,0); port_write(UART+3,128); port_write(UART,1);
    port_write(UART+1,0); port_write(UART+3,3); port_write(UART+2,7); port_write(UART+4,3);
    serial_write("\r\nNATIVE: BIOS LONG MODE ENTRY\r\n");
    if (magic!=MBI_MAGIC||info<PAGE||(info&3)||
        info>UINT32_MAX-MBI_PREFIX_BYTES) reject("Multiboot prefix");
    unsigned char mbi[MBI_PREFIX_BYTES];
    memcpy(mbi,(const void *)(uintptr_t)info,sizeof(mbi));
    if ((get32(mbi)&MBI_FLAGS_REQUIRED)!=MBI_FLAGS_REQUIRED) reject("Multiboot flags");
    low_end=(uint64_t)get32(mbi+4)*1024;
    upper_end=AMD64_BIOS_RAM_BASE+(uint64_t)get32(mbi+8)*1024;
    if (low_end>640*1024||upper_end>MINIX_AMD64_BOOT_ALLOC_LIMIT||
        !readable(info,sizeof(mbi))) reject("Multiboot basic memory");
    size_t map_bytes=get32(mbi+44);
    uint32_t map_addr=get32(mbi+48),mods_addr=get32(mbi+24);
    in.module_count=get32(mbi+20);
    if (in.module_count!=NR_BOOT_MODULES+1||in.module_count>MINIX_AMD64_MAX_MODULES||
        !map_bytes||map_bytes>sizeof(raw_map)||!readable(map_addr,map_bytes)||
        !readable(mods_addr,in.module_count*MODULE_BYTES)) reject("Multiboot lists");
    memcpy(raw_map,(const void *)(uintptr_t)map_addr,map_bytes);
    claim((uintptr_t)__bios_code_base,(uintptr_t)__bios_code_end,AMD64_BIOS_CLAIM_CODE);
    claim((uintptr_t)__bios_data_base,(uintptr_t)__bios_data_end,AMD64_BIOS_CLAIM_RESERVED);
    for (size_t i=0;i<in.module_count;++i) {
        unsigned char module[MODULE_BYTES];
        memcpy(module,(const void *)(uintptr_t)(mods_addr+i*MODULE_BYTES),sizeof(module));
        uint64_t base=get32(module),end=get32(module+4);
        if (base<AMD64_BIOS_RAM_BASE||(base&(PAGE-1))||end<=base||end-base<64||
            end-base>MODULE_MAX_BYTES||!readable(base,end-base)) reject("module interval");
        in.modules[i]=(struct minix_amd64_boot_module){base,end};
        claim(base,ROUND(end),AMD64_BIOS_CLAIM_DATA);
    }
    /* Metadata (including command lines and optional structures, which
     * are not used) is abandoned before allocating any destinations. The
     * validated lists now live entirely inside the owned shim. */
    unsigned a,b,c,d;
    __asm__ volatile("cpuid":"=a"(a),"=b"(b),"=c"(c),"=d"(d):"a"(0x80000008u));
    in.physical_bits=a&255;
    if (amd64_bios_owned_map(raw_map,map_bytes,in.physical_bits,claims,claim_count,&initial))
        reject("E820 or boot ownership");
    for (size_t i=0;i<in.module_count;++i) {
        const unsigned char *p=(const void *)(uintptr_t)in.modules[i].mod_start;
        if (memcmp(p,"\177ELF\002\001",6)||p[18]!=62||p[19]) reject("native module");
    }
    in.image=(const void *)(uintptr_t)in.modules[0].mod_start;
    in.image_bytes=in.modules[0].mod_end-in.modules[0].mod_start;
    struct amd64_kernel_load_plan plan;
    if (amd64_loader_plan_kernel(in.image,in.image_bytes,&plan)) reject("kernel ELF");
    in.kernel_bytes=plan.bytes;
    in.table_pages=128;
    in.state_bytes=AMD64_NATIVE_STATE_WINDOW;
    in.stack_bytes=256*1024;
    uint64_t bytes=in.kernel_bytes+in.table_pages*PAGE+in.state_bytes+in.stack_bytes+
        ROUND(sizeof(struct amd64_native_handoff));
    uint64_t base=allocate(bytes);
    in.kernel_phys=base; in.kernel_copy=(void *)(uintptr_t)base;
    base+=in.kernel_bytes;
    in.table_phys=in.table_va=base; in.table_copy=(void *)(uintptr_t)base;
    base+=in.table_pages*PAGE;
    in.state_va=base; base+=in.state_bytes;
    in.stack_va=base; base+=in.stack_bytes;
    in.handoff_va=base;
    memset((void *)(uintptr_t)in.state_va,0,in.state_bytes);
    memset((void *)(uintptr_t)in.stack_va,0,in.stack_bytes);
    memset((void *)(uintptr_t)in.handoff_va,0,ROUND(sizeof(struct amd64_native_handoff)));
    in.transition_phys=(uintptr_t)amd64_native_loader_transfer&~(PAGE-1);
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
#ifdef MINIX_AMD64_BIOS_SEPARATE_SERIAL
    static const char console_params[]="console=tty01\0serial_only=1\0cttyline=0\0";
#else
    static const char console_params[]="console=tty00\0serial_only=1\0";
#endif
    _Static_assert(sizeof(console_params)<=sizeof(in.params),"BIOS console parameters");
    memcpy(in.params,console_params,sizeof(console_params));
    struct amd64_native_handoff *h=(void *)(uintptr_t)in.handoff_va;
    uint64_t entry;
    if (amd64_loader_prepare_bios(&in,raw_map,map_bytes,claims,claim_count,h,&entry))
        reject("native handoff");
    serial_write("NATIVE: BIOS OWNED ROOT READY\r\n");
    amd64_native_loader_transfer(h->current.base,entry,h->stack_base+h->stack_bytes,
        in.handoff_va,in.state_va);
}
