/* SPDX-License-Identifier: BSD-2-Clause */
#include <assert.h>
#include <stdio.h>
#include "native_boot_param_io.h"

int main(void)
{
    struct amd64_param_scope s={0};
    const int32_t owner=0x800e;
    const size_t descriptor_size=32;
    amd64_param_begin(&s,owner,4096);
    assert(amd64_param_matches(&s,owner,1,4096,32,descriptor_size));
    assert(!amd64_param_matches(&s,owner+1,1,4096,32,descriptor_size));
    assert(!amd64_param_matches(&s,owner,0,4096,32,descriptor_size));
    assert(!amd64_param_matches(&s,owner,1,4097,32,descriptor_size));
    assert(!amd64_param_matches(&s,owner,1,4096,31,descriptor_size));
    assert(!amd64_param_matches(&s,owner,1,4096,33,descriptor_size));
    amd64_param_descriptor_done(&s,8192,5,12288,2048,64,1024);
    assert(s.phase==AMD64_PARAM_KEY && s.valuecap==1024);
    assert(amd64_param_matches(&s,owner,1,8192,5,descriptor_size));
    assert(!amd64_param_matches(&s,owner,1,8192,4,descriptor_size));
    assert(!amd64_param_matches(&s,owner,0,12288,5,descriptor_size));
    amd64_param_key_done(&s);
    assert(amd64_param_matches(&s,owner,0,12288,1,descriptor_size));
    assert(amd64_param_matches(&s,owner,0,12288,1024,descriptor_size));
    assert(!amd64_param_matches(&s,owner,0,12289,1,descriptor_size));
    assert(!amd64_param_matches(&s,owner,0,12288,1025,descriptor_size));
    assert(!amd64_param_matches(&s,owner,1,8192,5,descriptor_size));
    amd64_param_clear(&s);
    assert(!amd64_param_matches(&s,owner,0,12288,1,descriptor_size));
    for (int i=0;i<5;i++) {
        amd64_param_begin(&s,owner,4096);
        amd64_param_descriptor_done(&s,i==0?0:8192,i==1?0:i==2?65:5,
            i==3?0:12288,i==4?0:1024,64,1024);
        assert(s.phase==AMD64_PARAM_IDLE);
    }
    amd64_param_begin(&s,owner,0);
    assert(s.phase==AMD64_PARAM_IDLE);
    puts("PASS: exact named boot parameter descriptor, key, result phases and bounds");
    return 0;
}
