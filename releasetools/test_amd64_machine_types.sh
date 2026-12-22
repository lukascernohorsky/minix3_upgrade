#!/bin/sh
# Compile real NetBSD/MINIX data-model headers without host libc or target runtime.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/i386" "$work/amd64"
mkdir "$work/i386/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$work/i386/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$work/i386/i386"
ln -s "$PWD/sys/arch/x86/include" "$work/i386/x86"
ln -s "$PWD/sys/arch/amd64/include" "$work/amd64/machine"
cat > "$work/types.c" <<'C_TYPES'
#include <sys/types.h>
#include <sys/stdint.h>
#include <sys/endian.h>
#include <stddef.h>
#include <limits.h>
#define WIDTH(type, bits) _Static_assert(sizeof(type) * CHAR_BIT == (bits), #type)
WIDTH(void *, TEST_BITS);
WIDTH(size_t, TEST_BITS);
WIDTH(ssize_t, TEST_BITS);
WIDTH(ptrdiff_t, TEST_BITS);
WIDTH(register_t, TEST_BITS);
WIDTH(__register_t, TEST_BITS);
WIDTH(vaddr_t, TEST_BITS);
WIDTH(vsize_t, TEST_BITS);
WIDTH(uintptr_t, TEST_BITS);
WIDTH(intptr_t, TEST_BITS);
WIDTH(off_t, 64);
WIDTH(time_t, 64);
WIDTH(dev_t, 64);
WIDTH(ino_t, 64);
WIDTH(uid_t, 32);
WIDTH(gid_t, 32);
WIDTH(uint64_t, 64);
WIDTH(uint32_t, 32);
WIDTH(paddr_t, 64); /* userland i386 also has 64-bit NetBSD physical addresses */
WIDTH(psize_t, 64);
_Static_assert(SIZE_MAX == UINTPTR_MAX, "size and pointer limits");
_Static_assert(SSIZE_MAX == PTRDIFF_MAX, "signed limits");
_Static_assert(LONG_BIT == TEST_BITS && WORD_BIT == 32, "word/long width");
_Static_assert(BYTE_ORDER == LITTLE_ENDIAN, "x86 endian");
_Static_assert(UINT64_C(0x100000000) == 0x100000000ULL, "integer constant");
_Static_assert(bswap64(UINT64_C(0x0123456789abcdef)) ==
    UINT64_C(0xefcdab8967452301), "64-bit endian constant");
#if TEST_BITS == 64
_Static_assert(SIZE_MAX == UINT64_MAX && UINTPTR_MAX == UINT64_MAX,
    "LP64 unsigned limit");
_Static_assert(SSIZE_MAX == INT64_MAX && PTRDIFF_MAX == INT64_MAX,
    "LP64 signed limit");
_Static_assert(__builtin_types_compatible_p(__typeof__(UINT64_C(1)),
    uint_least64_t), "native 64-bit integer constant type");
_Static_assert(__builtin_types_compatible_p(__typeof__(INTMAX_C(1)), intmax_t),
    "native intmax constant type");
#endif
uint64_t swap_native(uint64_t x);
uint64_t swap_native(uint64_t x) { return bswap64(x); }
C_TYPES
compile()
{
    "${CC:-cc}" -m"$1" -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DTEST_BITS="$1" \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c "$work/types.c" -o "$work/types$1.o"
}
compile 32 i386
compile 64 amd64
for bits in 32 64; do
    "${READELF:-readelf}" -h "$work/types$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
    echo "Real MINIX/NetBSD ELF$bits machine data types passed"
done
if compile 32 amd64 >"$work/wrong.log" 2>&1; then
    echo 'amd64 header accepted the i386 compiler data model' >&2
    exit 1
fi
grep -q 'Native amd64 headers require the x86-64 LP64 data model' "$work/wrong.log"
echo 'amd64 headers reject wrong architecture'
