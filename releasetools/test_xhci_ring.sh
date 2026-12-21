#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cc -std=c99 -Wall -Wextra -Werror -Iminix/drivers/usb/usbd/base/i386 \
    -x c - -o "$tmp/ring" <<'C'
#include <assert.h>
#include "xhci_ring.h"
int main(void)
{
	struct xhci_ring r;
	struct xhci_ticket t[15], stale, extra;
	unsigned i;
	assert(xhci_ring_init(&r, 15, 1) == EINVAL);
	assert(xhci_ring_init(&r, 4097, 1) == EINVAL);
	assert(xhci_ring_init(&r, 16, 0) == EINVAL);
	assert(!xhci_ring_init(&r, 16, 1));
	for (i = 0; i < 14; i++)
		assert(!xhci_ring_reserve(&r, &t[i]));
	stale = t[0];
	assert(xhci_ring_reserve(&r, &extra) == EAGAIN);
	assert(xhci_ring_retire(&r, &t[1]) == EINVAL);
	assert(r.used == 14 && r.take == 0 && r.put == 14);
	for (i = 0; i < 3000; i++) {
		unsigned next = i + 14;
		assert(!xhci_ring_retire(&r, &t[i % 15]));
		assert(xhci_ring_retire(&r, &t[i % 15]) == EINVAL);
		assert(!xhci_ring_reserve(&r, &extra));
		assert(extra.index == next % 15);
		assert(extra.cycle == (1U ^ ((next / 15) & 1U)));
		assert(extra.wrap == (extra.index == 14));
		t[next % 15] = extra;
	}
	for (i = 3000; i < 3014; i++)
		assert(!xhci_ring_retire(&r, &t[i % 15]));
	assert(!r.used);
	assert(!xhci_ring_init(&r, 16, 2));
	assert(!xhci_ring_reserve(&r, &extra));
	assert(xhci_ring_retire(&r, &stale) == EINVAL);
	assert(!xhci_ring_retire(&r, &extra));
	assert(xhci_ring_retire(&r, &extra) == EINVAL);
	return 0;
}
C
"$tmp/ring"
echo 'xHCI command ring: bounds, 3000 FIFO cycles and reset passed'
