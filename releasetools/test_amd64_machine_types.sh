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
ln -s "$PWD/sys/arch/x86/include" "$work/amd64/x86"
cat > "$work/types.c" <<'C_TYPES'
#include <sys/types.h>
#include <sys/stdint.h>
#include <sys/endian.h>
#include <stddef.h>
#include <limits.h>
#include <inttypes.h>
#include <sys/exec_elf.h>
#include <machine/float.h>
#include <minix/addr_types.h>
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
WIDTH(vir_bytes, TEST_BITS);
WIDTH(phys_bytes, TEST_BITS);
WIDTH(endpoint_t, 32);
WIDTH(cp_grant_id_t, 32);
WIDTH(vir_clicks, 32);
WIDTH(phys_clicks, 32);
#define NATIVE_BYTES (TEST_BITS / CHAR_BIT)
_Static_assert(sizeof(struct vir_addr) == 2 * NATIVE_BYTES, "vir_addr");
_Static_assert(offsetof(struct vir_addr, proc_nr_e) == 0, "endpoint offset");
_Static_assert(offsetof(struct vir_addr, offset) == NATIVE_BYTES, "address offset");
_Static_assert(sizeof(struct vir_cp_req) == 5 * NATIVE_BYTES, "copy vector");
_Static_assert(offsetof(struct vir_cp_req, dst) == 2 * NATIVE_BYTES, "dest");
_Static_assert(offsetof(struct vir_cp_req, count) == 4 * NATIVE_BYTES, "count");
_Static_assert(sizeof(struct phys_cp_req) == sizeof(struct vir_cp_req), "alias");
_Static_assert(sizeof(struct vumap_vir) == 2 * NATIVE_BYTES, "VM virtual vector");
_Static_assert(offsetof(struct vumap_vir, vv_grant) == 0, "grant offset");
_Static_assert(offsetof(struct vumap_vir, vv_addr) == 0, "address union");
_Static_assert(offsetof(struct vumap_vir, vv_size) == NATIVE_BYTES, "VM size");
_Static_assert(sizeof(struct vumap_phys) == 2 * NATIVE_BYTES, "VM physical vector");
_Static_assert(offsetof(struct vumap_phys, vp_size) == NATIVE_BYTES, "physical size");
_Static_assert(sizeof(iovec_t) == 2 * NATIVE_BYTES, "native I/O vector");
_Static_assert(offsetof(iovec_t, iov_size) == NATIVE_BYTES, "I/O size");
_Static_assert(sizeof(iovec_s_t) == 2 * NATIVE_BYTES, "grant I/O vector");
_Static_assert(offsetof(iovec_s_t, iov_size) == NATIVE_BYTES, "grant I/O size");
WIDTH(Elf_Addr, TEST_BITS);
WIDTH(Elf_Off, TEST_BITS);
_Static_assert(ARCH_ELFSIZE == TEST_BITS && KERN_ELFSIZE == TEST_BITS,
    "native ELF class");
_Static_assert(sizeof(Elf_Ehdr) == (TEST_BITS == 32 ? 52 : 64), "ELF header");
_Static_assert(sizeof(Elf_Phdr) == (TEST_BITS == 32 ? 32 : 56), "program header");
_Static_assert(sizeof(Elf_Rela) == (TEST_BITS == 32 ? 12 : 24), "relocation record");
_Static_assert(sizeof(long double) == (TEST_BITS == 32 ? 12 : 16),
    "x86 long double storage");
_Static_assert(LDBL_MANT_DIG == 64 && LDBL_MAX_EXP == 16384,
    "x86 extended floating-point format");
#if TEST_BITS == 64
_Static_assert(ELF64_MACHDEP_ID == EM_X86_64 &&
    ELF64_MACHDEP_ENDIANNESS == ELFDATA2LSB, "native amd64 ELF identity");
_Static_assert(R_TYPE(64) == 1 && R_TYPE(PC32) == 2 &&
    R_TYPE(RELATIVE) == 8 && R_TYPE(IRELATIVE) == 37, "ELF64 ABI numbers");
#define ELF_RELOC(name, number) _Static_assert(name == (number), #name);
#include <llvm/Support/ELFRelocs/x86_64.def>
#undef ELF_RELOC

#else
_Static_assert(ELF32_MACHDEP_ID == EM_386 &&
    ELF32_MACHDEP_ENDIANNESS == ELFDATA2LSB, "native i386 ELF identity");
#endif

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
/* Format-only declarations exercise compiler checks without linking libc. */
extern int test_printf(const char *, ...) __attribute__((format(printf, 1, 2)));
extern int test_scanf(const char *, ...) __attribute__((format(scanf, 1, 2)));
#define TEST_FMT(suffix, signed_type, unsigned_type) do { \
    signed_type a = 0; unsigned_type b = 0; \
    test_printf("%" PRId##suffix " %" PRIi##suffix " %" PRIo##suffix \
        " %" PRIu##suffix " %" PRIx##suffix " %" PRIX##suffix, a, a, b, b, b, b); \
    test_scanf("%" SCNd##suffix " %" SCNi##suffix " %" SCNo##suffix \
        " %" SCNu##suffix " %" SCNx##suffix, &a, &a, &b, &b, &b); \
} while (0)
void check_formats(void);
void check_formats(void)
{
    TEST_FMT(8, int8_t, uint8_t);
    TEST_FMT(16, int16_t, uint16_t);
    TEST_FMT(32, int32_t, uint32_t);
    TEST_FMT(64, int64_t, uint64_t);
    TEST_FMT(LEAST8, int_least8_t, uint_least8_t);
    TEST_FMT(LEAST16, int_least16_t, uint_least16_t);
    TEST_FMT(LEAST32, int_least32_t, uint_least32_t);
    TEST_FMT(LEAST64, int_least64_t, uint_least64_t);
    TEST_FMT(MAX, intmax_t, uintmax_t);
    TEST_FMT(PTR, intptr_t, uintptr_t);
#if TEST_BITS == 64
    /* i386's historical fallback fast scanf formats are outside this port. */
    TEST_FMT(FAST8, int_fast8_t, uint_fast8_t);
    TEST_FMT(FAST16, int_fast16_t, uint_fast16_t);
    TEST_FMT(FAST32, int_fast32_t, uint_fast32_t);
    TEST_FMT(FAST64, int_fast64_t, uint_fast64_t);
#endif
}
uint64_t swap_native(uint64_t x);
uint64_t swap_native(uint64_t x) { return bswap64(x); }
C_TYPES
compile()
{
    "${CC:-cc}" -m"$1" -std=gnu99 -Werror -Wall -Wextra -Wformat=2 -ffreestanding \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DTEST_BITS="$1" \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -Iexternal/bsd/llvm/dist/llvm/include \
        -c "$work/types.c" -o "$work/types$1.o"
}
compile 32 i386
compile 64 amd64
for bits in 32 64; do
    "${READELF:-readelf}" -h "$work/types$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
    if [ "$bits" = 32 ]; then
        LC_ALL=C "${READELF:-readelf}" -h "$work/types$bits.o" | grep -Eq 'Machine:[[:space:]]+Intel 80386'
    else
        LC_ALL=C "${READELF:-readelf}" -h "$work/types$bits.o" | grep -Eq 'Machine:[[:space:]]+Advanced Micro Devices X86-64'
    fi
    echo "Real MINIX/NetBSD ELF$bits types, formats and native ELF metadata passed"
done
if compile 32 amd64 >"$work/wrong.log" 2>&1; then
    echo 'amd64 header accepted the i386 compiler data model' >&2
    exit 1
fi
grep -q 'Native amd64 headers require the x86-64 LP64 data model' "$work/wrong.log"
echo 'amd64 headers reject wrong architecture'
