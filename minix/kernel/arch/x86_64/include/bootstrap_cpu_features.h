#ifndef MINIX_AMD64_BOOTSTRAP_CPU_FEATURES_H
#define MINIX_AMD64_BOOTSTRAP_CPU_FEATURES_H

#include <stdint.h>

#define AMD64_BOOTSTRAP_CPUID_ADDR_LEAF UINT32_C(0x80000008)
#define AMD64_BOOTSTRAP_CPUID_NX (UINT32_C(1) << 20)
#define AMD64_BOOTSTRAP_CPUID_LM (UINT32_C(1) << 29)

struct amd64_bootstrap_cpu_features {
    uint32_t physical_bits;
    uint32_t linear_bits;
    uint64_t physical_limit;
};

/* Pure feature interpretation and an ordinary read-only CPUID probe.
 * Neither routine changes CPU control state or creates mappings. */
int amd64_bootstrap_cpu_decode(uint32_t max_extended, uint32_t edx_features,
    uint32_t eax_widths, struct amd64_bootstrap_cpu_features *);
int amd64_bootstrap_cpu_probe(struct amd64_bootstrap_cpu_features *);

static inline int
amd64_bootstrap_cpu_range(const struct amd64_bootstrap_cpu_features *cpu,
    uint64_t base, uint64_t bytes)
{
    return bytes && base < cpu->physical_limit &&
        bytes <= cpu->physical_limit - base;
}
#endif
