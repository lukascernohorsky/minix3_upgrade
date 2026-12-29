/* Host model for the actual MINIX ramdisk argument parser. Never open a
 * device or send a real ioctl. The production header expresses its own
 * ABI; the host definition here only compiles the unused entry point. */
#include <stdint.h>
#include <assert.h>
#include <sys/ioctl.h>
#ifndef MIOCRAMSIZE
#define MIOCRAMSIZE _IOW('m', 3, uint32_t)
#endif
#define main ramdisk_main
#include "ramdisk.c"
#undef main

int
main(void)
{
    uint32_t v=42;
    assert(parse_size("0",&v)==0 && v==0);
    assert(parse_size("0001",&v)==0 && v==1024);
    assert(parse_size("4194303",&v)==0 && v==UINT32_C(4294966272));
    const char *bad[]={"","-1","+1","1x"," 1","1 ","4194304",
        "4294967295","999999999999999999999999999"};
    for (unsigned i=0;i<sizeof bad/sizeof bad[0];i++) {
        v=42;
        assert(parse_size(bad[i],&v)!=0 && v==42);
    }
    puts("PASS: actual ramdisk decimal size and 32-bit request bounds (no device I/O)");
    return 0;
}
