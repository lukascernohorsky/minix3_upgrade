#!/bin/sh
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include "storage_limits.h"
int main(void) {
    uint64_t size=0;
    uint32_t lba=0;
    unsigned long n;
    assert(!usb_storage_capacity(0,512,&size) && size==512);
    assert(!usb_storage_capacity(0x7fffff,512,&size) && size==UINT64_C(4294967296));
    assert(!usb_storage_capacity(0xfffffffe,512,&size) && size==UINT64_C(2199023255040));
    assert(usb_storage_capacity(UINT32_MAX,512,&size)==EOVERFLOW);
    assert(usb_storage_capacity(0,4096,&size)==EINVAL);
    n=4096; assert(!usb_storage_window(512,2048,1024,&n,&lba) && n==1024 && lba==3);
    n=512; assert(!usb_storage_window(512,2048,2048,&n,&lba) && n==0);
    n=512; assert(usb_storage_window(1,2048,0,&n,&lba)==EINVAL);
    n=512; assert(usb_storage_window(UINT64_C(0xfffffffffffffe00),2048,512,&n,&lba)==EOVERFLOW);
    n=1024; assert(usb_storage_window((uint64_t)UINT32_MAX*512,2048,0,&n,&lba)==EOVERFLOW);
}
C
cc -std=c99 -Wall -Wextra -Werror -Iminix/drivers/usb/usb_storage "$work/test.c" -o "$work/test"
"$work/test"
echo 'USB storage capacity/transfer fixtures passed'
