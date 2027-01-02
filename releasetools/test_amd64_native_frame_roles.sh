#!/bin/sh
# Exercise ordinary native MFS cache ownership transitions independently of
# the hardware root. A cache pin is separate from the live mapping.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include "native_frame_roles.h"
static void mapping(struct amd64_native_frame_roles *r, uint64_t page, int present)
{
    if (present)
        r->mapped[page/8]|=(unsigned char)(1u<<(page%8));
    else
        r->mapped[page/8]&=(unsigned char)~(1u<<(page%8));
}
int main(void)
{
    unsigned char mapped[8]={0}, cache[8]={0};
    uint16_t readers[64]={0};
    struct amd64_native_frame_roles roles={mapped,cache,64,readers};
    unsigned transitions=0;
    for (uint64_t page=0;page<roles.pages;page++) {
        uint64_t other=(page+1)%roles.pages;
        assert(amd64_frame_available(&roles,page));
        assert(amd64_frame_available(&roles,other));
        mapping(&roles,page,1);  /* ordinary MFS allocation */
        assert(amd64_frame_mapped(&roles,page));
        assert(!amd64_frame_available(&roles,page));
        assert(amd64_frame_pin(&roles,page));  /* cache publication */
        assert(amd64_frame_cached(&roles,page));
        assert(!amd64_frame_cache_only(&roles,page));
        mapping(&roles,page,0);  /* MFS returns page to the cache */
        assert(amd64_frame_cache_only(&roles,page));
        assert(!amd64_frame_available(&roles,page));
        mapping(&roles,page,1);  /* MFS requests its cached data */
        assert(amd64_frame_mapped(&roles,page));
        assert(amd64_frame_cached(&roles,page));
        assert(!amd64_frame_cache_only(&roles,page));
        assert(amd64_frame_unpin(&roles,page));  /* eviction while mapped */
        assert(amd64_frame_mapped(&roles,page));
        assert(!amd64_frame_cached(&roles,page));
        assert(!amd64_frame_available(&roles,page));
        assert(amd64_frame_pin(&roles,page));  /* cache again */
        mapping(&roles,page,0);
        assert(amd64_frame_cache_only(&roles,page));
        assert(amd64_frame_unpin(&roles,page));  /* eviction while unmapped */
        assert(amd64_frame_available(&roles,page));
        assert(amd64_frame_available(&roles,other));
        /* Independent lifetimes: aliases in two roots may outlive both
         * the writable filesystem leaf and the cache pin. */
        mapping(&roles,page,1);
        assert(amd64_frame_pin(&roles,page));
        assert(amd64_frame_share(&roles,page));
        assert(amd64_frame_share(&roles,page));
        assert(amd64_frame_readers(&roles,page)==2);
        mapping(&roles,page,0);
        assert(!amd64_frame_cache_only(&roles,page));
        assert(amd64_frame_unpin(&roles,page));
        assert(!amd64_frame_can_share(&roles,page));
        assert(!amd64_frame_available(&roles,page));
        assert(amd64_frame_unshare(&roles,page));
        assert(!amd64_frame_available(&roles,page));
        assert(amd64_frame_unshare(&roles,page));
        assert(amd64_frame_available(&roles,page));
        assert(!amd64_frame_unshare(&roles,page));
        assert(!amd64_frame_share(&roles,roles.pages));
        /* Exhaustion does not wrap or mutate a live counter. */
        mapping(&roles,page,1);
        assert(amd64_frame_pin(&roles,page));
        readers[page]=UINT16_MAX;
        assert(!amd64_frame_share(&roles,page) && readers[page]==UINT16_MAX);
        readers[page]=0;
        assert(amd64_frame_unpin(&roles,page));
        mapping(&roles,page,0);
        transitions++;
    }
    printf("PASS: %u native MFS cache frame lifecycles\n",transitions);
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -Wall -Wextra -Werror $flags \
        -I"$root/minix/kernel/arch/x86_64/include" "$tmp/test.c" -o "$tmp/test"
    "$tmp/test"
done
