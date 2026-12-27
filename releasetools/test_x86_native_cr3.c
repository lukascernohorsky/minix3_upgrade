#include "native_cr3.h"
#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
int main(void);
int
main(void)
{
    struct amd64_native_cr3_request r = {
        UINT64_C(0x100000000), UINT64_C(0x100001000),
        UINT64_C(0x100000000), UINT64_C(0x100004000), 48
    };
    struct amd64_native_cr3_state s = {
        UINT64_C(0x80010001), r.previous, UINT64_C(0x20),
        UINT64_C(0xd00), UINT64_C(2)
    };
    const struct amd64_native_cr3_request good = r;
    const struct amd64_native_cr3_state mode = s;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_OK);
    r.next = r.previous;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_OK);
    r = good; r.next = r.arena_end;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_INVALID);
    r = good; r.previous--;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_INVALID);
    r = good; r.next |= 1;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_INVALID);
    r = good; r.physical_bits = 32;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_INVALID);
    r = good; r.physical_bits = 53;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_INVALID);
    r = good; r.arena_base = 0;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_INVALID);
    r = good; r.arena_end = r.arena_base;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_INVALID);
    r = good; r.arena_end--;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_INVALID);
    r = good;
    CHECK(minix_amd64_cr3_check(0,&s) == AMD64_NATIVE_CR3_INVALID);
    CHECK(minix_amd64_cr3_check(&r,0) == AMD64_NATIVE_CR3_INVALID);
    s.cr3 = r.next;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_STALE);
    s = mode; s.cr3 |= 8;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_STALE);
    s = mode; s.flags |= UINT64_C(1)<<9;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_MODE);
    s = mode; s.cr0 &= ~(UINT64_C(1)<<16);
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_MODE);
    s = mode; s.cr0 &= ~(UINT64_C(1)<<31);
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_MODE);
    s = mode; s.cr4 = 0;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_MODE);
    s = mode; s.cr4 |= UINT64_C(1)<<7;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_MODE);
    s = mode; s.cr4 |= UINT64_C(1)<<12;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_MODE);
    s = mode; s.cr4 |= UINT64_C(1)<<17;
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_MODE);
    s = mode; s.efer &= ~(UINT64_C(1)<<11);
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_MODE);
    s = mode; s.efer &= ~(UINT64_C(1)<<10);
    CHECK(minix_amd64_cr3_check(&r,&s) == AMD64_NATIVE_CR3_MODE);
    CHECK(r.previous == good.previous && r.next == good.next);
    struct amd64_native_cr3_request vm = {0x400000, 0x400000, 0x400000, 0x480000, 48};
    r = good;
    r.next = r.previous;
    s = mode;
    CHECK(minix_amd64_cr3_cross_check(&r,&vm,&s) == AMD64_NATIVE_CR3_OK);
    CHECK(minix_amd64_cr3_cross_check(&vm,&r,&s) == AMD64_NATIVE_CR3_STALE);
    CHECK(minix_amd64_cr3_cross_check(&r,0,&s) == AMD64_NATIVE_CR3_INVALID);
    CHECK(minix_amd64_cr3_cross_check(&good,&vm,&s) == AMD64_NATIVE_CR3_INVALID);
    CHECK(minix_amd64_cr3_cross_check(&r,&r,&s) == AMD64_NATIVE_CR3_INVALID);
    vm.next = vm.previous = vm.arena_end;
    CHECK(minix_amd64_cr3_cross_check(&r,&vm,&s) == AMD64_NATIVE_CR3_INVALID);
    vm.next = vm.previous = vm.arena_base;
    vm.physical_bits = 47;
    CHECK(minix_amd64_cr3_cross_check(&r,&vm,&s) == AMD64_NATIVE_CR3_INVALID);
    vm.physical_bits = 48;
    vm.arena_end = r.arena_base + 4096;
    CHECK(minix_amd64_cr3_cross_check(&r,&vm,&s) == AMD64_NATIVE_CR3_INVALID);
    vm.arena_end = r.arena_base;
    s.cr3 = vm.previous;
    CHECK(minix_amd64_cr3_cross_check(&vm,&r,&s) == AMD64_NATIVE_CR3_OK);
    s.flags |= UINT64_C(1)<<9;
    CHECK(minix_amd64_cr3_cross_check(&vm,&r,&s) == AMD64_NATIVE_CR3_MODE);
    return 0;
}
