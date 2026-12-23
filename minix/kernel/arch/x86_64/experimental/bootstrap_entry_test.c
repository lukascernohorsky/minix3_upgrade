/* Host-only test: verify ordinary native ABI state, never enter the kernel. */
#include "bootstrap_entry_abi.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
    const uint64_t base = UINT64_C(0x100000000);
    const uint64_t size = 16384;
    const uint64_t sp = base + size - 8;
    const uint64_t flags = AMD64_BOOTSTRAP_RFLAGS_FIXED;
    assert(amd64_bootstrap_entry_valid(sp, flags, base, size));
    assert(!amd64_bootstrap_entry_valid(sp - 8, flags, base, size));
    assert(!amd64_bootstrap_entry_valid(sp, flags | AMD64_BOOTSTRAP_RFLAGS_IF, base, size));
    assert(!amd64_bootstrap_entry_valid(sp, flags | AMD64_BOOTSTRAP_RFLAGS_DF, base, size));
    assert(!amd64_bootstrap_entry_valid(sp, flags, base, 0));
    assert(!amd64_bootstrap_entry_valid(base - 8, flags, base, size));
    puts("PASS: native SysV entry ABI state (host-only fixture)");
    return 0;
}
