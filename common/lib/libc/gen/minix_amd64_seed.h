/* Private AMD64 entropy acquisition shared by MINIX libc and random. */
#ifndef MINIX_AMD64_SEED_H
#define MINIX_AMD64_SEED_H

#include <stdint.h>
#include <string.h>

/* RDSEED supplies conditioned entropy; RDRAND supplies CSPRNG output.
 * Both require a trusted CPU (or trusted hypervisor implementation).
 * Unlike timing and arbitrary writes, a complete batch can seed the pool.
 * Never execute either instruction without its CPUID feature bit.
 */
#define HARDWARE_SEED_ATTEMPTS 10
enum hardware_seed_source { SEED_NONE, SEED_RDSEED, SEED_RDRAND };
static enum hardware_seed_source
hardware_seed_available(void)
{
	unsigned int a, b, c, d;
	__asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d)
	    : "0"(0), "2"(0));
	unsigned int max_leaf = a;
	if (max_leaf >= 7) {
		__asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d)
		    : "0"(7), "2"(0));
		if (b & (1U << 18))
			return SEED_RDSEED;
	}
	if (max_leaf >= 1) {
		__asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d)
		    : "0"(1), "2"(0));
		if (c & (1U << 30))
			return SEED_RDRAND;
	}
	return SEED_NONE;
}

static int
rdseed_word(uint64_t *word)
{
	unsigned char ok;
	uint64_t value;
	__asm__ volatile("rdseed %0; setc %1" : "=&r"(value), "=qm"(ok)
	    : : "cc");
	if (ok)
		*word = value;
	return ok;
}

static int
rdrand_word(uint64_t *word)
{
	unsigned char ok;
	uint64_t value;
	__asm__ volatile("rdrand %0; setc %1" : "=&r"(value), "=qm"(ok)
	    : : "cc");
	if (ok)
		*word = value;
	return ok;
}

/* Do not credit partial batches, a failed instruction or repeated words.
 * This check is not a software entropy estimator: credit relies on the
 * trusted CPU/hypervisor implementation. Bound the total work for each alarm.
 */
static inline int
amd64_seed_batch(uint8_t *outbuf, int (*read_word)(uint64_t *))
{
	uint64_t seed[4] = {0};
	unsigned i, j, attempt;
	int result = 0;

	for (i = 0; i < sizeof(seed) / sizeof(seed[0]); ++i) {
		for (attempt = 0; attempt < HARDWARE_SEED_ATTEMPTS; ++attempt)
			if (read_word(&seed[i]))
				break;
		if (attempt == HARDWARE_SEED_ATTEMPTS)
			goto out;
		for (j = 0; j < i; ++j)
			if (seed[j] == seed[i])
				goto out;
	}
	memcpy(outbuf, seed, sizeof(seed));
	result = 1;
out:
	explicit_memset(seed, 0, sizeof(seed));
	return result;
}

static inline int (*
amd64_seed_reader(void))(uint64_t *)
{
	switch (hardware_seed_available()) {
	case SEED_RDSEED:
		return rdseed_word;
	case SEED_RDRAND:
		return rdrand_word;
	default:
		return 0;
	}
}
#endif
