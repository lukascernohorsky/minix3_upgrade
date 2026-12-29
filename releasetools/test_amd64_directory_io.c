/* SPDX-License-Identifier: BSD-2-Clause */
#include <assert.h>
#include <stdio.h>
#include "native_directory_io.h"
int main(void)
{
    const uintptr_t base=4096;
    const size_t length=4096;
    assert(amd64_directory_io_range(base,length,base,length,0,128));
    assert(amd64_directory_io_range(base,length,base,length,128,256));
    assert(amd64_directory_io_range(base,length,base,length,384,3712));
    assert(amd64_directory_io_range(base,length,base,length,length,0));
    assert(!amd64_directory_io_range(base,0,base,0,0,0));
    assert(!amd64_directory_io_range(base,length,base,length/2,0,128));
    assert(!amd64_directory_io_range(base,length,base+16,length,0,128));
    assert(!amd64_directory_io_range(base,length,base,length,4096,1));
    assert(!amd64_directory_io_range(base,length,base,length,4090,7));
    puts("PASS: native directory record ranges and exact caller buffer");
    return 0;
}
