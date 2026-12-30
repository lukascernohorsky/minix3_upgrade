/* SPDX-License-Identifier: BSD-2-Clause */
#include <assert.h>
#include <stdio.h>
#include "amd64_transfer/runcom_diag.h"

int main(void)
{
    struct runcom_diag_state state={0};
    unsigned emitted=0;
    for (uint32_t i=1;i<=100000;++i) {
        struct runcom_diag_sample s=runcom_diag_observe(&state,"KCALL",1,15,-1);
        assert(s.count==i && !s.overflow);
        assert(s.emit==((i&(i-1))==0));
        emitted+=(unsigned)s.emit;
    }
    assert(emitted==17 && state.used==1);
    struct runcom_diag_sample s=runcom_diag_observe(&state,"KCALL",1,15,-2);
    assert(s.emit && s.count==1 && state.used==2);
    s=runcom_diag_observe(&state,"stage",1,15,-1);
    assert(s.emit && s.count==1 && state.used==3);
    for (unsigned i=3;i<RUNCOM_DIAG_CAPACITY;++i) {
        s=runcom_diag_observe(&state,"reply",(int32_t)i,0,0);
        assert(s.emit && s.count==1 && !s.overflow);
    }
    s=runcom_diag_observe(&state,"overflow",999,0,0);
    assert(s.emit && s.overflow && s.count==1);
    s=runcom_diag_observe(&state,"overflow",999,0,0);
    assert(s.emit && s.overflow && s.count==2);
    s=runcom_diag_observe(&state,"overflow",999,0,0);
    assert(!s.emit && s.overflow && s.count==3);
    state.entries[0].count=UINT32_MAX;
    s=runcom_diag_observe(&state,"KCALL",1,15,-1);
    assert(!s.emit && !s.overflow && s.count==UINT32_MAX);
    struct runcom_fs_pending pending={0};
    int32_t op=-1;
    assert(!runcom_fs_replied(&pending,1,&op) && op==-1);
    runcom_fs_requested(&pending,1234,100,1);
    assert(!runcom_fs_replied(&pending,1235,&op) && op==-1);
    assert(runcom_fs_replied(&pending,1234,&op) && op==100);
    assert(!runcom_fs_replied(&pending,1234,&op));
    runcom_fs_requested(&pending,1234,101,1);
    runcom_fs_requested(&pending,1234,102,0);
    assert(!runcom_fs_replied(&pending,1234,&op));
    runcom_fs_requested(&pending,1234,103,1);
    runcom_fs_requested(&pending,5678,104,1);
    assert(!runcom_fs_replied(&pending,1234,&op));
    assert(runcom_fs_replied(&pending,5678,&op) && op==104);
    struct runcom_diag_state getty={0};
    assert(runcom_getty_endpoint_match(1,1234,1234));
    assert(!runcom_getty_endpoint_match(0,1234,1234));
    assert(!runcom_getty_endpoint_match(1,1234,1235));
    s=runcom_diag_observe(&getty,"getty PM exec",1234,14,0);
    assert(s.emit && !s.overflow && getty.used==1);
    s=runcom_diag_observe(&getty,"getty VM stage",1234,5,-22);
    assert(s.emit && !s.overflow && getty.used==2);
    assert(state.used==RUNCOM_DIAG_CAPACITY);
    puts("PASS: independent getty diagnostics after saturated runcom, exact endpoint");
    puts("PASS: ordinary VFS request correlation, repeat, untracked replacement and endpoint reuse");
    puts("PASS: runcom diagnostics first/distinct signatures, 100000 repeats, bounded overflow and saturation");
    return 0;
}
