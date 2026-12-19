#!/bin/sh
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include "nvme_wire.h"
int main(void)
{
    uint8_t id[4096] = {0}, cmd[64], cqe[16] = {0};
    uint64_t blocks = 0, bytes = 0;
    nvme_wire_put(id, UINT64_C(0x1000000), 8);
    nvme_wire_put(id+8, UINT64_C(0x1000000), 8);
    id[130] = 9;
    assert(!nvme_namespace_geometry(id,sizeof(id),&blocks,&bytes));
    assert(blocks == UINT64_C(0x1000000) && bytes == UINT64_C(8589934592));
    assert(nvme_namespace_geometry(id,4095,&blocks,&bytes) == EINVAL);
    id[26]=1; assert(nvme_namespace_geometry(id,sizeof(id),&blocks,&bytes)==EINVAL);
    id[26]=0; id[128]=8;
    assert(nvme_namespace_geometry(id,sizeof(id),&blocks,&bytes)==ENOTSUP);
    id[128]=0; id[130]=12;
    assert(nvme_namespace_geometry(id,sizeof(id),&blocks,&bytes)==ENOTSUP);
    id[130]=9; nvme_wire_put(id,UINT64_MAX,8);
    assert(nvme_namespace_geometry(id,sizeof(id),&blocks,&bytes)==EOVERFLOW);
    assert(!nvme_build_rw(cmd,0,0x1234,3,UINT64_C(0x100000100),
        UINT64_C(0x100000000),256,0x1000,0x2000));
    assert(cmd[0]==2 && cmd[2]==0x34 && cmd[3]==0x12 && cmd[4]==3);
    assert(cmd[44]==1 && cmd[48]==255 && cmd[49]==0 && cmd[50]==0);
    assert(nvme_wire_get(cmd+24,8)==0x1000 && nvme_wire_get(cmd+32,8)==0x2000);
    assert(!nvme_build_rw(cmd,1,7,1,65536,0,65536,4096,8192));
    assert(cmd[0]==1 && cmd[48]==255 && cmd[49]==255);
    assert(nvme_build_rw(cmd,1,7,1,65536,0,65537,4096,8192)==EINVAL);
    assert(nvme_build_rw(cmd,1,7,1,UINT64_MAX,UINT64_MAX-1,2,4096,8192)==EINVAL);
    assert(nvme_build_rw(cmd,0,7,0,10,0,1,4096,0)==EINVAL);
    assert(nvme_build_rw(cmd,0,7,1,10,0,0,4096,0)==EINVAL);
    assert(nvme_build_rw(cmd,0,7,1,10,0,1,4097,0)==EINVAL);
    assert(nvme_completion_status(cqe,1,1,7)==EAGAIN);
    cqe[10]=1; cqe[12]=7; cqe[14]=1;
    assert(!nvme_completion_status(cqe,1,1,7));
    assert(nvme_completion_status(cqe,1,1,8)==EPROTO);
    cqe[14]=3; assert(nvme_completion_status(cqe,1,1,7)==EIO);
    return 0;
}
C
cc -std=c99 -Wall -Wextra -Werror -Iminix/drivers/storage/nvme "$work/test.c" -o "$work/test"
"$work/test"
echo 'NVMe wire fixtures passed'
