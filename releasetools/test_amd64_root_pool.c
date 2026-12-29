/* Test the actual passive kernel reservation bookkeeping, not a boot. */
#include "native_root_pool.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

int
main(void)
{
    size_t storage[4]={0};
    struct amd64_native_root_pool p={storage,0,4};
    size_t off=123;
    assert(!amd64_native_root_pool_peek(&p,&off) && off==123);
    assert(!amd64_native_root_pool_take(&p,123));
    const size_t pair[]={32768,65536};
    assert(amd64_native_root_pool_add(&p,pair,2));
    const size_t duplicate[]={131072,131072};
    const size_t existing[]={98304,32768};
    const size_t zero[]={0};
    size_t before[4];
    memcpy(before,storage,sizeof before);
    assert(!amd64_native_root_pool_add(&p,duplicate,2));
    assert(!amd64_native_root_pool_add(&p,existing,2));
    assert(!amd64_native_root_pool_add(&p,zero,1));
    assert(!amd64_native_root_pool_add(&p,pair,0));
    assert(!amd64_native_root_pool_take(&p,32768));
    assert(p.count==2 && !memcmp(before,storage,sizeof before));
    assert(amd64_native_root_pool_peek(&p,&off) && off==65536);
    /* A failed admission only peeks: a later attempt can use the same
     * reservation without consuming it or another process's record. */
    assert(amd64_native_root_pool_peek(&p,&off) && off==65536 && p.count==2);
    assert(amd64_native_root_pool_take(&p,65536) && p.count==1 && !storage[1]);
    assert(amd64_native_root_pool_take(&p,32768) && p.count==0 && !storage[0]);
    /* Successive process slots can release and reuse the exact same
     * bounded kernel reservations without consuming boot memory again. */
    for (unsigned i=0;i<10000;++i) {
        assert(amd64_native_root_pool_add(&p,pair,2));
        assert(amd64_native_root_pool_peek(&p,&off) && off==pair[1]);
        assert(amd64_native_root_pool_take(&p,off));
        assert(amd64_native_root_pool_take(&p,pair[0]));
        assert(!p.count);
    }
    const size_t all[]={32768,65536,98304,131072}, extra[]={163840};
    assert(amd64_native_root_pool_add(&p,all,4));
    memcpy(before,storage,sizeof before);
    assert(!amd64_native_root_pool_add(&p,extra,1));
    assert(p.count==4 && !memcmp(before,storage,sizeof before));
    puts("PASS: actual dynamic kernel reservation pool, batch refusal, rollback and 10000 reuse cycles");
    return 0;
}
