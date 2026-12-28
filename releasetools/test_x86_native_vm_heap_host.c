/* Host memory mapping adapter for the VM heap controller regression.
 * No fixed overwrite: the host must actually have the test VA free. */
#define _GNU_SOURCE
#include <stdint.h>
#include <sys/mman.h>
#include <string.h>

int
test_host_map(uintptr_t va)
{
    void *p=mmap((void *)va,4096,PROT_READ|PROT_WRITE,
        MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
    if (p==MAP_FAILED) return -1;
    if (p!=(void *)va) {
        munmap(p,4096);
        return -1;
    }
    memset(p,0xa5,4096);
    return 0;
}

int
test_host_unmap(uintptr_t va)
{
    return munmap((void *)va,4096);
}
