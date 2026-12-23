/* Host only: validate ordinary descriptor layout, never install CPU tables. */
#include "cpu_tables.h"
#include <assert.h>
#include <stdio.h>

_Alignas(4096) static uint64_t area[SMOKE_CPU_TABLE_PAGES * SMOKE_PAGE_SIZE / sizeof(uint64_t)];
_Alignas(4096) static unsigned char code[SMOKE_PAGE_SIZE];

int main(void)
{
    const uint64_t base = (uintptr_t)area;
    const uint64_t test_entry = (uintptr_t)code + 128;
    assert(smoke_prepare_cpu_tables(base, (uintptr_t)code, test_entry) == 0);
    assert(area[0] == 0 && area[1] == UINT64_C(0x00af9b000000ffff) &&
        area[2] == UINT64_C(0x00cf93000000ffff));
    const struct amd64_idt_gate *idt = (void *)(uintptr_t)(base + SMOKE_PAGE_SIZE);
    for (unsigned i = 0; i < 256; ++i) {
        const struct amd64_idt_gate *gate = &idt[i];
        uint64_t off = gate->offset_low | (uint64_t)gate->offset_mid << 16 | (uint64_t)gate->offset_high << 32;
        assert(gate->ist == 0 && gate->reserved == 0);
        if (i == SMOKE_LOCAL_VECTOR) {
            assert(off == test_entry && gate->selector == AMD64_BOOTSTRAP_CODE_SELECTOR && gate->type_attr == 0x8e);
        } else {
            assert(off == 0 && gate->selector == 0 && gate->type_attr == 0);
        }
    }
    /* Verify every byte of the split offset using an ordinary 64-bit
     * synthetic address; do not install or dereference it. */
    struct amd64_idt_gate gate = {0};
    amd64_bootstrap_interrupt_gate(&gate, UINT64_C(0x0000123456789abc));
    assert(gate.offset_low == 0x9abc && gate.offset_mid == 0x5678 &&
        gate.offset_high == 0x1234 && gate.reserved == 0 &&
        gate.ist == 0 && gate.type_attr == 0x8e &&
        gate.selector == AMD64_BOOTSTRAP_CODE_SELECTOR);
    assert(smoke_prepare_cpu_tables(base + 1, (uintptr_t)code, test_entry) != 0);
    puts("PASS: native GDT/IDT descriptor layout (host fixture, no installation)");
    return 0;
}
