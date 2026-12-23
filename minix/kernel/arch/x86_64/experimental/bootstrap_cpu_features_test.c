/* Host-only test: decode ordinary AMD64 capability and query local CPUID. */
#include "bootstrap_cpu_features.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
    struct amd64_bootstrap_cpu_features cpu;
    const uint32_t flags = AMD64_BOOTSTRAP_CPUID_NX | AMD64_BOOTSTRAP_CPUID_LM;
    assert(amd64_bootstrap_cpu_decode(AMD64_BOOTSTRAP_CPUID_ADDR_LEAF, flags,
        (48u << 8) | 48u, &cpu) == 0);
    assert(cpu.physical_bits == 48 && cpu.linear_bits == 48 &&
        cpu.physical_limit == (UINT64_C(1) << 48));
    assert(amd64_bootstrap_cpu_range(&cpu, UINT64_C(0x100000000), 4096));

    assert(amd64_bootstrap_cpu_decode(AMD64_BOOTSTRAP_CPUID_ADDR_LEAF, flags,
        (57u << 8) | 52u, &cpu) == 0);
    assert(cpu.physical_bits == 52 && cpu.linear_bits == 57 &&
        cpu.physical_limit == (UINT64_C(1) << 52));

    /* Ordinary unsupported configurations must not qualify this target. */
    assert(amd64_bootstrap_cpu_decode(0x80000001u, flags,
        (48u << 8) | 48u, &cpu) != 0);
    assert(amd64_bootstrap_cpu_decode(AMD64_BOOTSTRAP_CPUID_ADDR_LEAF,
        AMD64_BOOTSTRAP_CPUID_LM, (48u << 8) | 48u, &cpu) != 0);
    assert(amd64_bootstrap_cpu_probe(&cpu) == 0);
    assert(cpu.physical_bits >= 32 && cpu.physical_bits <= 52 &&
        cpu.linear_bits >= 48 && cpu.linear_bits <= 57);
    puts("PASS: native CPU feature discovery (host CPUID only)");
    return 0;
}
