#include "bootstrap_cpu_features.h"

static void
cpuid(uint32_t leaf, uint32_t *a, uint32_t *d)
{
    uint32_t b, c;
    __asm__ volatile("cpuid" : "=a"(*a), "=b"(b), "=c"(c), "=d"(*d)
        : "a"(leaf), "c"(0));
}

int
amd64_bootstrap_cpu_decode(uint32_t max_extended, uint32_t edx_features,
    uint32_t eax_widths, struct amd64_bootstrap_cpu_features *cpu)
{
    const uint32_t phys = eax_widths & 0xffu;
    const uint32_t linear = (eax_widths >> 8) & 0xffu;
    const uint32_t required = AMD64_BOOTSTRAP_CPUID_NX | AMD64_BOOTSTRAP_CPUID_LM;
    if (!cpu || max_extended < AMD64_BOOTSTRAP_CPUID_ADDR_LEAF ||
        (edx_features & required) != required ||
        phys < 32 || phys > 52 || linear < 48 || linear > 57)
        return -1;

    cpu->physical_bits = phys;
    cpu->linear_bits = linear;
    cpu->physical_limit = UINT64_C(1) << phys;
    return 0;
}

int
amd64_bootstrap_cpu_probe(struct amd64_bootstrap_cpu_features *cpu)
{
    uint32_t max_extended, a, d, features;
    cpuid(0x80000000u, &max_extended, &d);
    if (max_extended < AMD64_BOOTSTRAP_CPUID_ADDR_LEAF)
        return -1;
    cpuid(0x80000001u, &a, &features);
    cpuid(AMD64_BOOTSTRAP_CPUID_ADDR_LEAF, &a, &d);
    return amd64_bootstrap_cpu_decode(max_extended, features, a, cpu);
}
