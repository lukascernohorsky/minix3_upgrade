#!/bin/sh
# CPU-only VirtIO balloon metadata fixture; no guest memory or device actions.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
lib=minix/lib/libvirtio
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include "virtio_balloon_core.h"

static void wire(uint8_t *p, uint64_t value, size_t n)
{
	for (size_t i = 0; i < n; i++) {
		p[i] = (uint8_t)value;
		value >>= 8;
	}
}

static void record(uint8_t *p, uint16_t tag, uint64_t value)
{
	wire(p, tag, 2);
	wire(p + 2, value, 8);
}

static void control_test(void)
{
	struct virtio_balloon_control c;
	struct virtio_balloon_step step, stale;
	/* Every ordinary target, free count and confirmed value in a small
	 * bounded model. This checks planning, not VM allocation or DMA. */
	for (uint32_t confirmed = 0; confirmed <= 8; ++confirmed) {
		for (uint32_t target = 0; target <= 12; ++target) {
			for (uint32_t free_pages = 0; free_pages <= 12; ++free_pages) {
				uint32_t bounded = target > 8 ? 8 : target;
				uint32_t wanted = bounded > confirmed ? bounded-confirmed : confirmed-bounded;
				uint32_t budget = free_pages > 4 ? free_pages-4 : 0;
				if (bounded > confirmed && wanted > budget) wanted = budget;
				if (wanted > 3) wanted = 3;
				assert(virtio_balloon_control_init(&c, 8, 3, 4) == 0);
				c.confirmed_pages = confirmed; /* synthetic fixture count only */
				assert(virtio_balloon_control_target(&c, target) == 0);
				assert(virtio_balloon_control_plan(&c, free_pages, &step) == 0);
				assert(step.pages == wanted && c.confirmed_pages == confirmed);
				assert(step.direction == (!wanted ? VIRTIO_BALLOON_IDLE :
				    bounded > confirmed ? VIRTIO_BALLOON_INFLATE : VIRTIO_BALLOON_DEFLATE));
				if (wanted) {
					assert(virtio_balloon_control_plan(&c, free_pages, &stale) == EBUSY);
					assert(virtio_balloon_control_record(&c, &step, 1) == 0);
					assert(c.confirmed_pages == (bounded > confirmed ? confirmed+wanted : confirmed-wanted));
					assert(virtio_balloon_control_record(&c, &step, 1) == EINVAL);
				} else assert(!step.serial);
			}
		}
	}
	/* Ordinary target reversal while one proposal is pending. A definite
	 * refusal keeps the confirmed count; a timeout freezes the controller. */
	assert(virtio_balloon_control_init(&c, 16, 4, 8) == 0);
	assert(virtio_balloon_control_target(&c, 12) == 0);
	assert(virtio_balloon_control_plan(&c, 20, &step) == 0 && step.pages == 4);
	assert(virtio_balloon_control_target(&c, 0) == 0);
	assert(virtio_balloon_control_record(&c, &step, 1) == 0 && c.confirmed_pages == 4);
	assert(virtio_balloon_control_plan(&c, 0, &step) == 0 && step.direction == VIRTIO_BALLOON_DEFLATE);
	stale = step;
	assert(virtio_balloon_control_record(&c, &step, 0) == 0 && c.confirmed_pages == 4);
	assert(virtio_balloon_control_plan(&c, 0, &step) == 0 && step.serial != stale.serial);
	assert(virtio_balloon_control_record(&c, &stale, 1) == EINVAL && c.confirmed_pages == 4);
	virtio_balloon_control_stop(&c);
	assert(virtio_balloon_control_record(&c, &step, 1) == EBUSY && c.confirmed_pages == 4);
	assert(virtio_balloon_control_plan(&c, 100, &stale) == EBUSY);
	assert(virtio_balloon_control_target(&c, 100) == EBUSY);
	assert(c.pending.serial == step.serial && c.confirmed_pages == 4);
	assert(virtio_balloon_control_init(&c, 16, 4, 8) == 0);
	assert(virtio_balloon_control_target(&c, UINT32_MAX) == 0 && c.target_pages == 16);
	assert(virtio_balloon_control_plan(&c, 8, &step) == 0 && step.direction == VIRTIO_BALLOON_IDLE);
	c.serial = UINT64_MAX;
	assert(virtio_balloon_control_plan(&c, 100, &step) == EOVERFLOW && c.stopped);
	assert(!c.confirmed_pages);
	puts("PASS: Balloon count controller 1521 bounded scenarios, pending/reversal/refusal/stop (no DMA)");
}

int main(void)
{
	struct virtio_balloon_config_metadata config;
	struct virtio_balloon_statistics stats, prior;
	struct virtio_balloon_counter_delta delta;
	struct virtio_balloon_memory_summary summary;
	uint8_t frame[VIRTIO_BALLOON_BASE_CONFIG_BYTES];
	uint8_t records[4 * VIRTIO_BALLOON_STAT_BYTES];
	uint32_t pages = 0;
	const uint64_t maxbytes = UINT64_C(0xffffffff000);

	assert(virtio_balloon_pages_to_bytes(0) == 0);
	assert(virtio_balloon_pages_to_bytes(1) == 4096);
	assert(virtio_balloon_pages_to_bytes(UINT32_MAX) == maxbytes);
	assert(virtio_balloon_bytes_to_pages(UINT64_C(0x100000000), &pages) == 0 &&
	    pages == UINT32_C(0x100000));
	assert(virtio_balloon_bytes_to_pages(maxbytes, &pages) == 0 &&
	    pages == UINT32_MAX);
	assert(virtio_balloon_bytes_to_pages(maxbytes + 4096, &pages) == EOVERFLOW &&
	    pages == UINT32_MAX);

	/* Normal status reports above 4 GiB, then equal and reversed
	 * counts. The signed difference is pure reporting metadata.
	 */
	wire(frame, UINT64_C(0x140000), 4);
	wire(frame + 4, UINT64_C(0x100000), 4);
	assert(virtio_balloon_config_decode(frame, sizeof(frame), &config) == 0 &&
	    config.requested_pages == 0x140000 && config.reported_pages == 0x100000 &&
	    config.requested_bytes == UINT64_C(0x140000000) &&
	    config.reported_bytes == UINT64_C(0x100000000) &&
	    config.difference_bytes == INT64_C(0x40000000));
	wire(frame, UINT64_C(0x100000), 4);
	assert(virtio_balloon_config_decode(frame, sizeof(frame), &config) == 0 &&
	    config.difference_bytes == 0);
	wire(frame, UINT64_C(0x80000), 4);
	assert(virtio_balloon_config_decode(frame, sizeof(frame), &config) == 0 &&
	    config.difference_bytes == -INT64_C(0x80000000));

	/* Basic stats are wire values, not memory operations. A normal
	 * optional tag outside this subset does not change basic output.
	 */
	record(records, VIRTIO_BALLOON_STAT_TOTAL_MEMORY, UINT64_C(0x200000000));
	record(records + 10, VIRTIO_BALLOON_STAT_FREE_MEMORY, UINT64_C(0x180000000));
	record(records + 20, VIRTIO_BALLOON_STAT_MAJOR_FAULTS, 37);
	record(records + 30, 8, 12);
	assert(virtio_balloon_statistics_decode(records, sizeof(records), &stats) == 0 &&
	    stats.valid == ((1U << VIRTIO_BALLOON_STAT_TOTAL_MEMORY) |
	    (1U << VIRTIO_BALLOON_STAT_FREE_MEMORY) |
	    (1U << VIRTIO_BALLOON_STAT_MAJOR_FAULTS)) &&
	    stats.value[VIRTIO_BALLOON_STAT_TOTAL_MEMORY] == UINT64_C(0x200000000) &&
	    stats.value[VIRTIO_BALLOON_STAT_FREE_MEMORY] == UINT64_C(0x180000000) &&
	    stats.value[VIRTIO_BALLOON_STAT_MAJOR_FAULTS] == 37 &&
	    stats.value[VIRTIO_BALLOON_STAT_CACHES] == 0);
	/* Separate bytes gauges from event counters and distinguish
	 * the reported free gauge from the optional available gauge. */
	assert(virtio_balloon_memory_summary(&stats, &summary) == 0 &&
	    summary.valid == ((1U << VIRTIO_BALLOON_STAT_TOTAL_MEMORY) |
	    (1U << VIRTIO_BALLOON_STAT_FREE_MEMORY)) &&
	    summary.total_bytes == UINT64_C(0x200000000) &&
	    summary.free_bytes == UINT64_C(0x180000000) &&
	    summary.complement_present &&
	    summary.total_minus_free_bytes == UINT64_C(0x80000000) &&
	    summary.available_bytes == 0);
	/* A usual partial report preserves its own available/caches
	 * and does not invent the complement or substitute free bytes. */
	record(records, VIRTIO_BALLOON_STAT_AVAILABLE_MEMORY, UINT64_C(0x100000000));
	record(records + 10, VIRTIO_BALLOON_STAT_CACHES, UINT64_C(0x20000000));
	assert(virtio_balloon_statistics_decode(records,
	    2 * VIRTIO_BALLOON_STAT_BYTES, &stats) == 0);
	assert(virtio_balloon_memory_summary(&stats, &summary) == 0 &&
	    summary.valid == ((1U << VIRTIO_BALLOON_STAT_AVAILABLE_MEMORY) |
	    (1U << VIRTIO_BALLOON_STAT_CACHES)) &&
	    summary.available_bytes == UINT64_C(0x100000000) &&
	    summary.cache_bytes == UINT64_C(0x20000000) &&
	    !summary.complement_present && summary.total_minus_free_bytes == 0);

	/* Ordinary consecutive numeric statistics. Keep byte and event
	 * counters separate, and never treat changing gauges as counters. */
	record(records, VIRTIO_BALLOON_STAT_SWAP_IN, UINT64_C(0x100000000));
	record(records + 10, VIRTIO_BALLOON_STAT_SWAP_OUT, 8192);
	record(records + 20, VIRTIO_BALLOON_STAT_MAJOR_FAULTS, 37);
	record(records + 30, VIRTIO_BALLOON_STAT_FREE_MEMORY, 1048576);
	assert(virtio_balloon_statistics_decode(records, sizeof(records), &prior)
	    == 0);
	record(records, VIRTIO_BALLOON_STAT_SWAP_IN, UINT64_C(0x100002000));
	record(records + 10, VIRTIO_BALLOON_STAT_SWAP_OUT, 8192);
	record(records + 20, VIRTIO_BALLOON_STAT_MAJOR_FAULTS, 42);
	record(records + 30, VIRTIO_BALLOON_STAT_FREE_MEMORY, 2097152);
	assert(virtio_balloon_statistics_decode(records, sizeof(records), &stats)
	    == 0);
	assert(virtio_balloon_counter_delta(&prior, &stats, &delta) == 0 &&
	    delta.valid == 7 &&
	    delta.value[VIRTIO_BALLOON_STAT_SWAP_IN] == 8192 &&
	    delta.value[VIRTIO_BALLOON_STAT_SWAP_OUT] == 0 &&
	    delta.value[VIRTIO_BALLOON_STAT_MAJOR_FAULTS] == 5 &&
	    delta.value[VIRTIO_BALLOON_STAT_MINOR_FAULTS] == 0);
	/* A lower counter or absent statistic gives no comparable delta. */
	record(records, VIRTIO_BALLOON_STAT_SWAP_IN, 0);
	assert(virtio_balloon_statistics_decode(records,
	    3 * VIRTIO_BALLOON_STAT_BYTES, &stats) == 0);
	assert(virtio_balloon_counter_delta(&prior, &stats, &delta) == 0 &&
	    delta.valid == 6 && delta.value[VIRTIO_BALLOON_STAT_SWAP_IN] == 0);
	assert(virtio_balloon_statistics_decode(NULL, 0, &stats) == 0 &&
	    stats.valid == 0);
	control_test();
	puts("VirtIO balloon CPU-only page-unit and metadata fixtures passed");
	return 0;
}
C
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_balloon_core.c" -o "$tmp/test"
"$tmp/test"
mkdir "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$tmp/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$tmp/i386"
ln -s "$PWD/sys/arch/x86/include" "$tmp/x86"
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"
"${CC:-cc}" -m32 -std=gnu99 -ffreestanding -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -I"$tmp" -Iminix/include -Iinclude -Isys -I"$lib" \
    -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes -Wshadow -Werror \
    -c "$lib/virtio_balloon_core.c" -o "$tmp/balloon32.o"
. releasetools/virtio_verify_elf.sh
verify_elf "$tmp/balloon32.o" 32 "Intel 80386"
echo 'VirtIO balloon production core ELF32 compile passed'
"${CC:-cc}" -m32 -std=gnu99 -ffreestanding -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 \
    -I"$tmp" -Iminix/include -Iinclude -Isys -I"$lib" \
    -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes -Wshadow -Werror \
    -c "$lib/virtio_balloon_core.c" -o "$tmp/balloon32-smp.o"
verify_elf "$tmp/balloon32-smp.o" 32 "Intel 80386"
echo "VirtIO balloon production control core ELF32 SMP compile passed"
for profile in amd64-56 amd64-120; do
    sdk="$tmp/$profile"
    sh releasetools/prepare_x86_model_headers.sh 64 "$sdk"
    ln -sfn "$PWD/minix/include/minix/ipc_abi/$profile/minix" "$sdk/minix"
    for mode in UP SMP; do
        flags=; [ "$mode" != SMP ] || flags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
        "${CC:-cc}" -m64 -std=gnu99 -ffreestanding -fno-builtin \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 $flags \
            -I"$sdk" -Iminix/include -Iinclude -Isys -I"$lib" \
            -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes -Wshadow -Werror \
            -c "$lib/virtio_balloon_core.c" -o "$sdk/$mode.o"
        verify_elf "$sdk/$mode.o" 64 'Advanced Micro Devices X86-64'
        echo "VirtIO balloon production control core ELF64 $profile $mode compile passed"
    done
done
