/* Exercise the exact shared physical module source range helpers. */
#include "boot_module_source.h"
#define CHECK(x) do { if (!(x)) return __LINE__; } while (0)

int main(void);
int main(void)
{
    const phys_bytes max=(phys_bytes)-1;
    struct boot_image module={0};
    phys_bytes address=19;
    size_t hdr=19;
    off_t size=19;
    module.start_addr=123;
    module.len=99;
    CHECK(vm_boot_module_range(&module,0,99,&address)==0 && address==123);
    CHECK(vm_boot_module_range(&module,90,9,&address)==0 && address==213);
    CHECK(vm_boot_module_range(&module,99,0,&address)==0 && address==222);
    CHECK(vm_boot_module_range(&module,99,1,&address)==EINVAL && address==222);
    CHECK(vm_boot_module_range(&module,-1,1,&address)==EINVAL && address==222);
    CHECK(vm_boot_module_range(&module,100,0,&address)==EINVAL && address==222);
    CHECK(vm_boot_module_range(&module,0,(size_t)-1,&address)==EINVAL && address==222);
    CHECK(vm_boot_module_header_bytes(&module,4096,&hdr)==0 && hdr==99);
    CHECK(vm_boot_module_header_bytes(&module,64,&hdr)==0 && hdr==64);
    CHECK(vm_boot_module_header_bytes(&module,0,&hdr)==EINVAL && hdr==64);
    CHECK(vm_boot_module_file_size(&module,&size)==0 && size==99);
    module.start_addr=max-7;
    module.len=7;
    CHECK(vm_boot_module_range(&module,6,1,&address)==0 && address==max-1);
    module.len=8;
    CHECK(vm_boot_module_range(&module,0,1,&address)==EINVAL && address==max-1);
    module.start_addr=0;
    module.len=0;
    CHECK(vm_boot_module_header_bytes(&module,4096,&hdr)==EINVAL && hdr==64);
#if defined(__LP64__)
    {
        module.start_addr=(phys_bytes)UINT64_C(0x100000000);
        module.len=(phys_bytes)UINT64_C(0x100000100);
        CHECK(vm_boot_module_range(&module,INT64_C(0x100000000),256,&address)==0 &&
            (uint64_t)address==UINT64_C(0x200000000));
        module.start_addr=0;
        module.len=(phys_bytes)(UINT64_C(1)<<63);
        CHECK(vm_boot_module_file_size(&module,&size)==EINVAL && size==99);
    }
#endif
    return 0;
}
