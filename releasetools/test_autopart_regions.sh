#!/bin/sh
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include "regions.h"

int main(void)
{
    struct autopart_extent e[4] = {{63, 100, 1}, {200, 300, 1}, {0}};
    int first, last;
    assert(autopart_extents_valid(e, 4, 500));
    e[1].size = 301;
    assert(!autopart_extents_valid(e, 4, 500));
    e[1].size = 0;
    assert(!autopart_extents_valid(e, 4, 500));
    e[1].size = 1; e[1].start = 0;
    assert(!autopart_extents_valid(e, 4, 500));
    e[1].start = 150;
    assert(!autopart_extents_valid(e, 4, 500));
    e[1].start = 163;
    assert(autopart_extents_valid(e, 4, 500));
    e[1].start = UINT32_MAX-10; e[1].size = UINT32_MAX;
    assert(!autopart_extents_valid(e, 4, INT_MAX));
    e[1].start = INT_MAX-1; e[1].size = 1;
    assert(autopart_extents_valid(e, 4, INT_MAX));
    assert(!autopart_extents_valid(e, 4, (uint64_t)INT_MAX+1));
    e[1].used = 0; /* Ignore stale data in deleted slots. */
    e[1].start = UINT64_MAX; e[1].size = UINT64_MAX;
    assert(autopart_extents_valid(e, 4, 500));
    assert(autopart_align_free(63, 320, 63, 100, &first, &last));
    assert(first == 63 && last == 299);
    assert(autopart_align_free(101, 320, 63, 100, &first, &last));
    assert(first == 200 && last == 299);
    assert(!autopart_align_free(101, 199, 63, 100, &first, &last));
    assert(!autopart_align_free(101, 200, 63, 100, &first, &last));
    assert(!autopart_align_free(INT_MAX-4, INT_MAX, 63, 16065, &first, &last));
    assert(!autopart_align_free(63, 320, 63, 0, &first, &last));
    assert(!autopart_align_free(1, 320, 63, 100, &first, &last));
    assert(autopart_parse_index(" 0\n", 4, &first) && first == 0);
    assert(autopart_parse_index("3", 4, &first) && first == 3);
    assert(!autopart_parse_index("4", 4, &first));
    assert(!autopart_parse_index("-1", 4, &first));
    assert(!autopart_parse_index("999999999999999999999999", 4, &first));
    assert(!autopart_parse_index("1junk", 4, &first));
    assert(!autopart_parse_index("", 4, &first));
    /* Repeatedly align tiny gaps near the signed-sector limit. */
    for (uint64_t gap = 1; gap < 20000; gap++) {
        uint64_t start = (uint64_t)INT_MAX - gap;
        if (autopart_align_free(start, INT_MAX, 63, 16065, &first, &last))
            assert((uint64_t)first >= start && last < INT_MAX &&
                   last > first && first % 16065 == 0 &&
                   (last+1) % 16065 == 0);
    }
    puts("autopart extent, alignment and index fixtures passed");
    return 0;
}
C
cc -std=c99 -Wall -Wextra -Werror -Iminix/commands/autopart "$work/test.c" -o "$work/test"
"$work/test"
