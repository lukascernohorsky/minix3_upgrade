#include "boot_memory.h"
#include "pt.h"
#include <minix/type.h>
#include <minix/param.h>

_Static_assert(sizeof(((pt_t *)0)->pt_virtop) == 8,
    "native virtual allocation hint");
_Static_assert(sizeof(((struct minix_amd64_boot_memory *)0)->mm_base_addr) == 8,
    "native memory addresses");
_Static_assert(sizeof(((struct minix_amd64_boot_module *)0)->mod_end) == 8,
    "native module addresses");
_Static_assert(PTF_WRITE != PTF_GLOBAL && PTF_GLOBAL != PTF_NOCACHE,
    "distinct logical permissions");
int main(void)
{
    struct minix_amd64_boot_memory map[2] = {{0x1000, 0x1000},
        {0xfffff000ULL, 0x1000}};
    if (!vm_native_boot_memory_valid(map, 2)) return 1;
    if (vm_native_boot_memory_valid(map, 0) ||
        vm_native_boot_memory_valid(map, NR_MEMS+1) ||
        vm_native_boot_memory_valid(0, 1)) return 2;
    map[1].mm_length = 0x2000;
    if (vm_native_boot_memory_valid(map, 2)) return 3;
    map[1].mm_base_addr = 0x100000000ULL;
    if (vm_native_boot_memory_valid(map, 2)) return 4;
    map[1].mm_base_addr = UINT64_MAX;
    if (vm_native_boot_memory_valid(map, 2)) return 5;
    map[1].mm_base_addr = 0x1800;
    if (vm_native_boot_memory_valid(map, 2)) return 6;
    map[1].mm_base_addr = 0x2000; map[1].mm_length = 0x1000;
    if (!vm_native_boot_memory_valid(map, 2)) return 7;
    map[1].mm_length = 0;
    if (vm_native_boot_memory_valid(map, 2)) return 8;
    return 0;
}
