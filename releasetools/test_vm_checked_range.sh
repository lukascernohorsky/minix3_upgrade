#!/bin/sh
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include "checked_range.h"
int main(void)
{
    uint64_t b, n;
    uint64_t m = UINT32_MAX;
    assert(vm_checked_page_range(0x1003, 4096, 4096, m, &b, &n));
    assert(b == 0x1000 && n == 8192);
    assert(vm_checked_page_range(0x2000, 1, 4096, m, &b, &n));
    assert(b == 0x2000 && n == 4096);
    assert(!vm_checked_page_range(0x2000, 0, 4096, m, &b, &n));
    assert(!vm_checked_page_range(0x1001, m, 4096, m, &b, &n));
    assert(!vm_checked_page_range(0x1000, m, 4096, m, &b, &n));
    assert(!vm_checked_page_range(0xfffff000, 4096, 4096, m, &b, &n));
    assert(!vm_checked_page_range(m + 1, 1, 4096, m, &b, &n));
    assert(vm_checked_round_up(4097, 4096, m, &n) && n == 8192);
    assert(!vm_checked_round_up(m, 4096, m, &n));
    assert(!vm_checked_round_up(UINT64_MAX, 4096, UINT64_MAX, &n));
    for (uint64_t i = 1; i < 16384; i++) {
        if (vm_checked_page_range(m-i, i, 4096, m, &b, &n))
            assert(b % 4096 == 0 && n % 4096 == 0 &&
                   b <= m-i && n > 0 && n <= m-b);
    }
    assert(vm_unmap_shape(12288, 0, 4096, 4096));
    assert(vm_unmap_shape(12288, 4096, 8192, 4096));
    assert(vm_unmap_shape(12288, 0, 12288, 4096));
    assert(!vm_unmap_shape(12288, 4096, 4096, 4096));
    assert(!vm_unmap_shape(12288, 1, 4096, 4096));
    assert(!vm_unmap_shape(12288, 0, 0, 4096));
    assert(!vm_unmap_shape(12288, UINT64_MAX, 4096, 4096));
    assert(!vm_unmap_shape(12288, 4096, UINT64_MAX, 4096));
    puts("VM checked address and length fixtures passed");
    return 0;
}
C
cc -std=c99 -Wall -Wextra -Werror -Iminix/servers/vm "$work/test.c" -o "$work/test"
"$work/test"
