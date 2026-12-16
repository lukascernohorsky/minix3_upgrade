#include "../minix_mb1.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

int main(void)
{
	struct mb1_mmap32 m;
	struct mb1_module32 mod;
	struct mb1_info32 info = {0};
	assert(sizeof(info) == 120 && info.flags == 0);
	assert(mb1_convert_range(&m, MB1_EFI_CONVENTIONAL,
	    0x100000, 256, MB1_EFI_WB) == 1);
	assert(m.type == 1 && m.size == 20 && m.length == 0x100000);
	assert(mb1_convert_range(&m, MB1_EFI_LOADER_DATA,
	    0x100000, 1, MB1_EFI_WB) == 1 && m.type == 2);
	assert(mb1_convert_range(&m, MB1_EFI_RUNTIME_CODE,
	    0x100000, 1, MB1_EFI_WB) == 1 && m.type == 2);
	assert(mb1_convert_range(&m, MB1_EFI_CONVENTIONAL,
	    0x100000, 1, MB1_EFI_RUNTIME | MB1_EFI_WB) == 1 && m.type == 2);
	assert(mb1_convert_range(&m, MB1_EFI_CONVENTIONAL,
	    0x100000, 1, 0) == 1 && m.type == 2);
	assert(mb1_convert_range(&m, MB1_EFI_ACPI_RECLAIM,
	    0x100000, 1, 0) == 1 && m.type == 3);
	assert(mb1_convert_range(&m, MB1_EFI_ACPI_NVS,
	    0x100000, 1, 0) == 1 && m.type == 4);
	assert(mb1_convert_range(&m, MB1_EFI_UNUSABLE,
	    0x100000, 1, 0) == 1 && m.type == 5);
	assert(mb1_convert_range(&m, MB1_EFI_BOOT_DATA,
	    0x100000, 1, MB1_EFI_WB) == 1 && m.type == 1);
	assert(mb1_convert_range(&m, 99, 0x100000, 1, 0) == 1 && m.type == 2);
	assert(mb1_convert_range(&m, MB1_EFI_CONVENTIONAL,
	    UINT64_C(0xfffff000), 2, MB1_EFI_WB) == 1 && m.length == 4096);
	assert(mb1_convert_range(&m, MB1_EFI_CONVENTIONAL,
	    MB1_LIMIT, 1, MB1_EFI_WB) == 0);
	assert(mb1_convert_range(&m, MB1_EFI_CONVENTIONAL,
	    0x100000, 0, MB1_EFI_WB) == 0);
	assert(mb1_convert_range(&m, MB1_EFI_CONVENTIONAL,
	    0x100001, 1, MB1_EFI_WB) == -1);
	assert(mb1_convert_range(&m, MB1_EFI_CONVENTIONAL,
	    0x100000, UINT64_MAX, MB1_EFI_WB) == -1);
	assert(mb1_module_init(&mod, 0x100000, 0x102000, 0x110000) == 0);
	assert(mod.start == 0x100000 && mod.end == 0x102000 &&
	    mod.string == 0x110000 && mod.reserved == 0);
	assert(mb1_module_init(&mod, 0x100001, 0x102000, 0) == -1);
	assert(mb1_module_init(&mod, 0x100000, MB1_LIMIT, 0) == -1);
	assert(mb1_module_init(&mod, 0x100000, 0x100000, 0) == -1);
	assert(mb1_module_init(&mod, 0x100000, 0x102000, MB1_LIMIT) == -1);
	puts("MINIX Multiboot 1 wire and memory-map checks passed");
	return 0;
}
