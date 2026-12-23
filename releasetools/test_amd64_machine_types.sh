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
mkdir "$work/amd64/machine"
for dir in sys/arch/amd64/include minix/include/arch/x86_64/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$work/amd64/machine/${header##*/}"
    done
done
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
#include <minix/type.h>
#include <minix/const.h>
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
WIDTH(clock_t, 32);
_Static_assert(DEFAULT_HZ == 60 && CLICK_SIZE == 4096 && CLICK_SHIFT == 12,
    "common x86 configuration");
_Static_assert(CLICK2ABS(3U) == 12288U && ABS2CLICK(12288U) == 3U,
    "ordinary click conversion");
#if TEST_BITS == 64
_Static_assert(CLICK2ABS(0x100000U) == UINT64_C(0x100000000),
    "width before click shift");
_Static_assert(CLICK_FLOOR(UINT64_C(0x100000123)) == UINT64_C(0x100000000),
    "native click floor");
_Static_assert(CLICK_CEIL(UINT64_C(0x100000123)) == UINT64_C(0x100001000),
    "native click ceil");
#endif
_Static_assert(sizeof(struct sigmsg) == (TEST_BITS == 32 ? 32 : 48), "signal data");
_Static_assert(offsetof(struct sigmsg, sm_sighandler) == (TEST_BITS == 32 ? 20 : 24),
    "signal handler pointer");
_Static_assert(sizeof(struct machine) == (TEST_BITS == 32 ? 24 : 32), "machine info");
_Static_assert(offsetof(struct machine, acpi_rsdp) == 16, "machine address offset");
_Static_assert(sizeof(struct boot_image) == (TEST_BITS == 32 ? 32 : 40), "boot image");
_Static_assert(offsetof(struct boot_image, start_addr) == 24, "boot address offset");
_Static_assert(sizeof(struct memory) == 2 * NATIVE_BYTES, "memory range");
_Static_assert(sizeof(struct minix_mem_range) == 2 * NATIVE_BYTES, "native memory range");
_Static_assert(sizeof(struct kuserinfo) == 2 * NATIVE_BYTES, "user info");
_Static_assert(offsetof(struct kuserinfo, kui_user_sp) == NATIVE_BYTES, "initial stack");
_Static_assert(offsetof(struct minix_kerninfo, kinfo) == 24, "kernel info pointer prefix");
_Static_assert(sizeof(struct minix_kerninfo) == 24 + 8 * NATIVE_BYTES,
    "kernel info native pointer layout");
_Static_assert(offsetof(struct kclockinfo, uptime) == 8 &&
    offsetof(struct kclockinfo, realtime) == 16 &&
    offsetof(struct kclockinfo, hz) == 24, "clock information legacy offsets");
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

# Check the actual public libm headers, and compile the existing native
# x86-64 libm implementation. No target libc or kernel is required.
cat > "$work/fenv-check.c" <<'C_FENV'
#include <sys/types.h>
#include <stddef.h>
#include <math.h>
#include <fenv.h>
#include <ieeefp.h>
#include <machine/ieee.h>

_Static_assert(sizeof(fenv_t) == 32, "x87+SSE environment size");
_Static_assert(offsetof(fenv_t, x87.control) == 0, "x87 control offset");
_Static_assert(offsetof(fenv_t, x87.status) == 4, "x87 status offset");
_Static_assert(offsetof(fenv_t, x87.tag) == 8, "x87 tag offset");
_Static_assert(offsetof(fenv_t, x87.others) == 12, "x87 remaining words");
_Static_assert(offsetof(fenv_t, mxcsr) == 28, "SSE control offset");
_Static_assert(sizeof(fexcept_t) == 4, "exception flags");
_Static_assert(sizeof(union ieee_ext_u) == sizeof(long double), "IEEE ext ABI");
_Static_assert(EXT_FRACBITS == 64 && EXT_EXPBITS == 15, "extended precision");
_Static_assert(FE_ALL_EXCEPT == 0x3f, "exception mask");
_Static_assert(FP_RN == FE_TONEAREST && FP_RM == FE_DOWNWARD &&
    FP_RP == FE_UPWARD && FP_RZ == FE_TOWARDZERO, "rounding mode mapping");
#if TEST_BITS == 64
_Static_assert(sizeof(((fenv_t *)0)->x87.control) == 4, "reserved bits retained");
_Static_assert(_SSE_ROUNDING_MASK == 0x6000, "SSE rounding mask");
#else
_Static_assert(sizeof(((fenv_t *)0)->x87.control) == 2, "i386 public ABI unchanged");
#endif
C_FENV
for spec in '32 i386' '64 amd64'; do
    set -- $spec
    "${CC:-cc}" -m"$1" -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DTEST_BITS="$1" \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c "$work/fenv-check.c" -o "$work/fenv-check$1.o"
done
"${CC:-cc}" -m64 -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys -Ilib/libm/src \
    -c lib/libm/arch/x86_64/fenv.c -o "$work/fenv64.o"
"${READELF:-readelf}" -h "$work/fenv64.o" | grep -Eq 'Class:[[:space:]]+ELF64'
# Execute only the portable user-space floating-point operations on the
# x86-64 host. Use the actual target header and implementation; host libc
# supplies the startup and memset, not the floating-point environment API.
cat > "$work/fenv-runtime.c" <<'C_RUNTIME'
#include <sys/types.h>
#include <fenv.h>

int main(void)
{
    fenv_t original, saved;
    const int modes[] = { FE_TONEAREST, FE_DOWNWARD, FE_UPWARD, FE_TOWARDZERO };
    unsigned i;
    if (fegetenv(&original) != 0 || feholdexcept(&saved) != 0)
        return 1;
    for (i = 0; i < sizeof(modes) / sizeof(modes[0]); ++i) {
        if (fesetround(modes[i]) != 0 || fegetround() != modes[i])
            return 2;
    }
    if (fesetround(-1) == 0 || fegetround() != FE_TOWARDZERO)
        return 3;
    if (feclearexcept(FE_ALL_EXCEPT) || fetestexcept(FE_ALL_EXCEPT))
        return 4;
    if (feraiseexcept(FE_INEXACT) || !fetestexcept(FE_INEXACT))
        return 5;
    if (fesetenv(&original) != 0)
        return 6;
    return 0;
}
C_RUNTIME
"${CC:-cc}" -m64 -std=gnu99 -Wall -Wextra -Werror -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/fenv-runtime.c" -o "$work/fenv-runtime.o"
"${CC:-cc}" -m64 "$work/fenv-runtime.o" "$work/fenv64.o" -o "$work/fenv-runtime"
"$work/fenv-runtime"
echo 'Actual ELF32/ELF64 libm header layouts and native x86-64 fenv host smoke passed'

# Assemble actual architecture-specific libc leaf routines, keeping the
# user-space-only amd64 entry macros separate from unported kernel assembly.
mkdir "$work/asm64"
for src in lib/libc/arch/x86_64/stdlib/*.S \
    lib/libc/arch/x86_64/string/*.S \
    common/lib/libc/arch/x86_64/gen/*.S \
    common/lib/libc/arch/x86_64/string/*.S; do
    obj="$work/asm64/${src##*/}.o"
    "${CC:-cc}" -m64 -x assembler-with-cpp -DLIBC_SCCS -D__minix \
        -I"$work/amd64" -Wa,--fatal-warnings,--noexecstack -c "$src" -o "$obj"
    LC_ALL=C "${READELF:-readelf}" -h "$obj" | grep -Eq 'Class:[[:space:]]+ELF64'
    LC_ALL=C "${READELF:-readelf}" -h "$obj" | grep -Eq 'Machine:[[:space:]]+Advanced Micro Devices X86-64'
done
"${CC:-cc}" -m32 -x assembler-with-cpp -DLIBC_SCCS -D__minix \
    -I"$work/i386" -Wa,--fatal-warnings,--noexecstack \
    -c lib/libc/arch/i386/stdlib/abs.S -o "$work/abs32.o"
LC_ALL=C "${READELF:-readelf}" -h "$work/abs32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
# Unsupported use must not silently compile assembler with incorrect ABI.
for bad in -m32 -D_KERNEL -D_STANDALONE -DGPROF; do
    if "${CC:-cc}" -m64 "$bad" -x assembler-with-cpp -I"$work/amd64" \
        -c lib/libc/arch/x86_64/stdlib/abs.S -o "$work/asm-bad.o" \
        >"$work/asm-bad.log" 2>&1; then
        echo "amd64 assembler incorrectly accepted $bad" >&2
        exit 1
    fi
    grep -q 'Native amd64' "$work/asm-bad.log"
done

# A small, ordinary host smoke test of the actual existing C ABI leaf
# routines. The system libc provides startup only; our objects provide
# the tested symbols. Do not treat this as target libc qualification.
cat > "$work/asm-runtime.c" <<'C_ASM'
#include <sys/types.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <sys/endian.h>

int main(void)
{
    char a[32], b[32];
    div_t d = div(-19, 4);
    ldiv_t l = ldiv(0x100000005L, 3);
    if (abs(-7) != 7 || labs(-0x100000005L) != 0x100000005L ||
        d.quot != -4 || d.rem != -3 ||
        l.quot != 1431655767L || l.rem != 0)
        return 1;
    volatile uint64_t word = UINT64_C(0x0123456789abcdef);
    if (bswap64(word) != UINT64_C(0xefcdab8967452301))
        return 2;
    if (memset(a, 0, sizeof(a)) != a || strcpy(a, "MINIX") != a ||
        strlen(a) != 5 || strcat(a, "64") != a || strcmp(a, "MINIX64") ||
        strncmp(a, "MINIX32", 5))
        return 3;
    if (memcpy(b, a, 8) != b || memcmp(a, b, 8) ||
        strchr(b, 'X') != b + 4 || strrchr(b, 'I') != b + 3 ||
        memchr(b, '6', 8) != b + 5)
        return 4;
    if (memmove(b + 1, b, 8) != b + 1 || strcmp(b, "MMINIX64"))
        return 5;
    return 0;
}
C_ASM
"${CC:-cc}" -m64 -std=gnu99 -Wall -Wextra -Werror -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/asm-runtime.c" -o "$work/asm-runtime.o"
"${CC:-cc}" -m64 "$work/asm-runtime.o" "$work"/asm64/*.o -o "$work/asm-runtime"
"$work/asm-runtime"
echo 'Actual native ELF64 libc assembly leaf routines and host smoke passed'

# Validate the actual public jump-buffer declarations for both architectures.
# Only the non-signal-saving user-space entry points are host-executed.
cat > "$work/setjmp-layout.c" <<'C_JMP'
#include <setjmp.h>
#include <sys/sigtypes.h>
_Static_assert(sizeof(jmp_buf) == (TEST_BITS == 32 ? 52 : 88), "native jump buffer");
_Static_assert(sizeof(sigjmp_buf) == (TEST_BITS == 32 ? 56 : 96), "native sigjump buffer");
#if TEST_BITS == 64
_Static_assert(_JB_SIGMASK * sizeof(long) + sizeof(sigset_t) <= sizeof(jmp_buf),
    "signal mask fits native buffer");
#endif
C_JMP
for spec in '32 i386' '64 amd64'; do
    set -- $spec
    "${CC:-cc}" -m"$1" -std=gnu99 -ffreestanding -Wall -Wextra -Werror \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DTEST_BITS="$1" \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c "$work/setjmp-layout.c" -o "$work/setjmp-layout$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/setjmp-layout$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
done
# Use private names in the host binary so the host C runtime does not call
# the target implementation accidentally. No target signal system calls.
"${CC:-cc}" -m64 -x assembler-with-cpp -DLIBC_SCCS -D__minix \
    -D_setjmp=minix_port_setjmp -D_longjmp=minix_port_longjmp \
    -I"$work/amd64" -Wa,--fatal-warnings,--noexecstack \
    -c lib/libc/arch/x86_64/gen/_setjmp.S -o "$work/jump64.o"
LC_ALL=C "${READELF:-readelf}" -h "$work/jump64.o" | grep -Eq 'Class:[[:space:]]+ELF64'
cat > "$work/jump-runtime.c" <<'C_JUMP_RUN'
#include <setjmp.h>
static int check(int value, int expected)
{
    jmp_buf env;
    switch (_setjmp(env)) {
    case 0:
        _longjmp(env, value);
    case 1:
        return expected != 1;
    case 7:
        return expected != 7;
    case -3:
        return expected != -3;
    default:
        return 1;
    }
}
int main(void)
{
    return check(0, 1) || check(7, 7) || check(-3, -3);
}
C_JUMP_RUN
for opt in 0 2; do
    "${CC:-cc}" -m64 -O"$opt" -std=gnu99 -Wall -Wextra -Werror -fno-builtin \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -D_setjmp=minix_port_setjmp -D_longjmp=minix_port_longjmp \
        -I"$work/amd64" -Iminix/include -Iinclude -Isys \
        -c "$work/jump-runtime.c" -o "$work/jump-runtime.o"
    "${CC:-cc}" -m64 "$work/jump-runtime.o" "$work/jump64.o" -o "$work/jump-runtime"
    "$work/jump-runtime"
done
echo 'Actual ELF32/ELF64 jump-buffer layouts and native non-signal jump host smoke passed'

# The existing libc Makefiles choose these extended-precision C routines.
# Compile the actual sources for both targets and exercise ordinary IEEE
# classifications on the host without attempting target libc startup.
for spec in '32 i386 i386' '64 amd64 x86_64'; do
    set -- $spec
    mkdir "$work/class$1"
    for src in fpclassifyl isfinitel isinfl isnanl infinityl nanf; do
        "${CC:-cc}" -m"$1" -std=gnu99 -ffreestanding -Wall -Wextra -Werror \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DLIBC_SCCS \
            -I"$work/$2" -Iminix/include -Iinclude -Isys \
            -c "lib/libc/arch/$3/gen/$src.c" -o "$work/class$1/$src.o"
        LC_ALL=C "${READELF:-readelf}" -h "$work/class$1/$src.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    done
    "${CC:-cc}" -m"$1" -std=gnu99 -ffreestanding -Wall -Wextra -Werror \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DLIBC_SCCS \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c lib/libc/gen/signbitl_ieee754.c -o "$work/class$1/signbitl.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/class$1/signbitl.o" | grep -Eq "Class:[[:space:]]+ELF$1"
done
cat > "$work/class-runtime.c" <<'C_CLASS'
#include <math.h>
#include <float.h>
static int check(long double value, int cls, int finite, int inf, int nan, int sign)
{
    return __fpclassifyl(value) != cls || __isfinitel(value) != finite ||
        __isinfl(value) != inf || __isnanl(value) != nan ||
        __signbitl(value) != sign;
}
int main(void)
{
    volatile long double smallest = LDBL_MIN;
    long double subnormal = smallest * 0.5L;
    long double quiet_nan = __builtin_nanl("");
    if (check(0.0L, FP_ZERO, 1, 0, 0, 0) ||
        check(-0.0L, FP_ZERO, 1, 0, 0, 1) ||
        check(1.25L, FP_NORMAL, 1, 0, 0, 0) ||
        check(-1.25L, FP_NORMAL, 1, 0, 0, 1) ||
        check(subnormal, FP_SUBNORMAL, 1, 0, 0, 0) ||
        check(HUGE_VALL, FP_INFINITE, 0, 1, 0, 0) ||
        check(-HUGE_VALL, FP_INFINITE, 0, 1, 0, 1) ||
        check(quiet_nan, FP_NAN, 0, 0, 1, 0))
        return 1;
    return 0;
}
C_CLASS
"${CC:-cc}" -m64 -std=gnu99 -Wall -Wextra -Werror -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/class-runtime.c" -o "$work/class-runtime.o"
"${CC:-cc}" -m64 "$work/class-runtime.o" "$work/class64/"*.o -o "$work/class-runtime"
"$work/class-runtime"
echo 'Actual ELF32/ELF64 libc floating classification sources and native host smoke passed'

# Verify the existing NetBSD disk-label metadata format and native host
# library checksum on valid, in-memory labels only. No disk I/O or native
# MINIX storage/installer runtime is involved.
cat > "$work/disklabel-layout.c" <<'C_LABEL'
#include <sys/types.h>
#include <sys/disklabel.h>
#include <stddef.h>
_Static_assert(LABELUSESMBR == 1 && LABELSECTOR == 1 && LABELOFFSET == 0,
    "label location");
_Static_assert(MAXPARTITIONS == 16 && RAW_PART == 3, "partition count");
_Static_assert(sizeof(struct partition) == 16, "persistent partition width");
_Static_assert(offsetof(struct disklabel, d_magic) == 0, "magic offset");
_Static_assert(offsetof(struct disklabel, d_packname) == 24, "pack name offset");
_Static_assert(offsetof(struct disklabel, d_secsize) == 40, "geometry offset");
_Static_assert(offsetof(struct disklabel, d_magic2) == 132, "second magic offset");
_Static_assert(offsetof(struct disklabel, d_checksum) == 136, "checksum offset");
_Static_assert(offsetof(struct disklabel, d_npartitions) == 138, "count offset");
_Static_assert(offsetof(struct disklabel, d_partitions) == 148, "partition offset");
_Static_assert(offsetof(struct disklabel, d_partitions) + sizeof(((struct disklabel *)0)->d_partitions) == 404,
    "persistent label bytes exclude native trailing padding");
_Static_assert(sizeof(struct disklabel) == (TEST_BITS == 32 ? 404 : 408), "native label alignment");
_Static_assert(DISKUNIT(MAKEDISKDEV(9U, 7U, 12U)) == 7,
    "native disk unit round trip");
_Static_assert(DISKPART(MAKEDISKDEV(9U, 7U, 12U)) == 12,
    "native disk partition round trip");
_Static_assert(DISKMINOR(7U, 12U) == (TEST_BITS == 32 ? 524348U : 124U),
    "historical i386 versus native amd64 minor numbering");
C_LABEL
for spec in '32 i386' '64 amd64'; do
    set -- $spec
    "${CC:-cc}" -m"$1" -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DTEST_BITS="$1" \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c "$work/disklabel-layout.c" -o "$work/disklabel-layout$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/disklabel-layout$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    "${CC:-cc}" -m"$1" -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c lib/libutil/disklabel_dkcksum.c -o "$work/disklabel-checksum$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/disklabel-checksum$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
done
cat > "$work/disklabel-runtime.c" <<'C_LABEL_RUN'
#include <sys/types.h>
#include <sys/disklabel.h>
#include <util.h>
int main(void)
{
    struct disklabel label = { 0 };
    label.d_magic = label.d_magic2 = DISKMAGIC;
    label.d_secsize = 512;
    label.d_npartitions = MAXPARTITIONS;
    label.d_partitions[0].p_size = 100;
    label.d_partitions[0].p_offset = 2048;
    label.d_partitions[RAW_PART].p_size = 16384;
    label.d_checksum = disklabel_dkcksum(&label);
    if (disklabel_dkcksum(&label) != 0)
        return 1;
    label.d_partitions[0].p_size = 101;
    if (disklabel_dkcksum(&label) == 0)
        return 2;
    label.d_checksum = 0;
    label.d_checksum = disklabel_dkcksum(&label);
    if (disklabel_dkcksum(&label) != 0)
        return 3;
    return 0;
}
C_LABEL_RUN
"${CC:-cc}" -m64 -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/disklabel-runtime.c" -o "$work/disklabel-runtime.o"
"${CC:-cc}" -m64 "$work/disklabel-runtime.o" "$work/disklabel-checksum64.o" -o "$work/disklabel-runtime"
"$work/disklabel-runtime"
echo 'Actual ELF32/ELF64 disk-label layout, libutil checksum and amd64 host smoke passed'
if printf '#include <machine/disklabel.h>\n' | "${CC:-cc}" -m32 -x c -E \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys - > "$work/disklabel-wrong.log" 2>&1; then
    echo 'amd64 disk-label header accepted the i386 compiler data model' >&2
    exit 1
fi
grep -q 'Native amd64 disklabel requires the x86-64 LP64 data model' "$work/disklabel-wrong.log"

# Check the actual common libc atomic object for both selected architectures
# and the native amd64 userland API, including newly implemented byte/word CAS.
for spec in '32 i386 i386' '64 amd64 x86_64'; do
    set -- $spec
    "${CC:-cc}" -m"$1" -x assembler-with-cpp -DLIBC_SCCS -D__minix \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -Wa,--fatal-warnings,--noexecstack \
        -c "common/lib/libc/arch/$3/atomic/atomic.S" -o "$work/atomic$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/atomic$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
done
cat > "$work/atomic-runtime.c" <<'C_ATOMIC'
#include <sys/types.h>
#include <sys/atomic.h>

int main(void)
{
    volatile uint8_t bytes[3] = { 11, 200, 33 };
    volatile uint16_t words[3] = { 100, 40000, 300 };
    volatile uint32_t count32 = 3;
    volatile uint64_t count64 = 0x100000005ULL;
    volatile unsigned long native = 0x100000007UL;
    if (atomic_cas_8(&bytes[1], 200, 220) != 200 || bytes[1] != 220 ||
        atomic_cas_8(&bytes[1], 200, 230) != 220 || bytes[1] != 220 ||
        bytes[0] != 11 || bytes[2] != 33)
        return 1;
    if (atomic_cas_16(&words[1], 40000, 42000) != 40000 || words[1] != 42000 ||
        atomic_cas_16(&words[1], 40000, 43000) != 42000 || words[1] != 42000 ||
        words[0] != 100 || words[2] != 300)
        return 2;
    if (atomic_add_32_nv(&count32, 4) != 7 || count32 != 7 ||
        atomic_cas_32(&count32, 7, 9) != 7 || count32 != 9 ||
        atomic_cas_32(&count32, 7, 8) != 9 || count32 != 9)
        return 3;
    if (atomic_add_64_nv(&count64, 2) != 0x100000007ULL ||
        count64 != 0x100000007ULL ||
        atomic_cas_64(&count64, 0x100000007ULL, 0x100000009ULL) !=
            0x100000007ULL || count64 != 0x100000009ULL ||
        atomic_cas_64(&count64, 0x100000007ULL, 0) !=
            0x100000009ULL || count64 != 0x100000009ULL)
        return 4;
    if (atomic_add_long_nv(&native, 3) != 0x10000000aUL ||
        atomic_swap_ulong(&native, 0x200000001UL) != 0x10000000aUL ||
        native != 0x200000001UL)
        return 5;
    membar_enter();
    membar_producer();
    membar_consumer();
    membar_exit();
    membar_sync();
    return 0;
}
C_ATOMIC
"${CC:-cc}" -m64 -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/atomic-runtime.c" -o "$work/atomic-runtime.o"
"${CC:-cc}" -m64 "$work/atomic-runtime.o" "$work/atomic64.o" -o "$work/atomic-runtime"
"$work/atomic-runtime"
echo 'Actual ELF32/ELF64 atomic objects and ordinary native amd64 atomic API host smoke passed'

# Compile actual signal-aware libc jump objects for both native models.
# Execute the amd64 user-space ABI against a local test-only signal-mask
# boundary, not a Linux signal system call and not the native MINIX PM.
for spec in '32 i386 i386' '64 amd64 x86_64'; do
    set -- $spec
    case "$1" in
        32) sources='setjmp sigsetjmp' ;;
        64) sources='__setjmp14 __sigsetjmp14' ;;
    esac
    for src in $sources; do
        "${CC:-cc}" -m"$1" -fPIC -x assembler-with-cpp -DLIBC_SCCS -D__minix \
            -I"$work/$2" -Iminix/include -Iinclude -Isys \
            -Wa,--fatal-warnings,--noexecstack \
            -c "lib/libc/arch/$3/gen/$src.S" -o "$work/$src-$1.o"
        LC_ALL=C "${READELF:-readelf}" -h "$work/$src-$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    done
done
# The ABI boundary checks the normal stack alignment at a function entry,
# then delegates to an ordinary C fixture for balanced save/restore calls.
cat > "$work/jump-mask-boundary.S" <<'ASM_MASK'
#include <machine/asm.h>
ENTRY(__sigprocmask14)
	movq %rsp,%rax
	andl $15,%eax
	cmpl $8,%eax
	jne 1f
	jmp PIC_PLT(_C_LABEL(minix_test_mask))
1:
	movl $-1,%eax
	ret
END(__sigprocmask14)
ASM_MASK
"${CC:-cc}" -m64 -fPIC -x assembler-with-cpp -I"$work/amd64" \
    -Wa,--fatal-warnings,--noexecstack \
    -c "$work/jump-mask-boundary.S" -o "$work/jump-mask-boundary.o"
cat > "$work/jump-mask-runtime.c" <<'C_MASK'
#include <setjmp.h>
#include <sys/sigtypes.h>

static sigset_t state;
static unsigned saves, restores;
int minix_test_mask(int how, const sigset_t *set, sigset_t *old)
{
    if (how == 0 && !set && old) {
        *old = state;
        ++saves;
        return 0;
    }
    if (how == 3 && set && !old) {
        state = *set;
        ++restores;
        return 0;
    }
    return -1;
}

static int check_setjmp(void)
{
    jmp_buf env;
    state.__bits[0] = 4;
    switch (setjmp(env)) {
    case 0:
        state.__bits[0] = 8;
        longjmp(env, 0);
    case 1:
        return state.__bits[0] != 4 || saves != 1 || restores != 1;
    default:
        return 1;
    }
}

static int check_sigsetjmp(int savemask)
{
    sigjmp_buf env;
    saves = restores = 0;
    state.__bits[0] = 4;
    switch (sigsetjmp(env, savemask)) {
    case 0:
        state.__bits[0] = 8;
        siglongjmp(env, 7);
    case 7:
        return state.__bits[0] != (savemask ? 4U : 8U) ||
            saves != (savemask ? 1U : 0U) || restores != (savemask ? 1U : 0U);
    default:
        return 1;
    }
}

int main(void)
{
    return check_setjmp() || check_sigsetjmp(0) || check_sigsetjmp(1);
}
C_MASK
for opt in 0 2; do
    "${CC:-cc}" -m64 -O"$opt" -std=gnu99 -Wall -Wextra -Werror -fno-builtin \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$work/amd64" -Iminix/include -Iinclude -Isys \
        -c "$work/jump-mask-runtime.c" -o "$work/jump-mask-runtime.o"
    "${CC:-cc}" -m64 "$work/jump-mask-runtime.o" \
        "$work/__setjmp14-64.o" "$work/__sigsetjmp14-64.o" \
        "$work/jump-mask-boundary.o" -o "$work/jump-mask-runtime"
    "$work/jump-mask-runtime"
done
echo 'Actual ELF32/ELF64 signal-aware jump objects and amd64 ABI-boundary smoke passed'

# Public context storage and actual libc signal-set routines. These are
# userland metadata and ordinary local bitsets, not signal delivery or a
# kernel context ABI test.
cat > "$work/signal-layout.c" <<'C_SIG_LAYOUT'
#include <signal.h>
#include <sys/ucontext.h>
#include <stddef.h>

_Static_assert(sizeof(sig_atomic_t) == 4, "native signal atomic type");
_Static_assert(sizeof(sigset_t) == 16, "signal mask width");
_Static_assert(sizeof(struct sigaction) == (TEST_BITS == 32 ? 24 : 32), "signal action layout");
_Static_assert(offsetof(struct sigaction, sa_mask) == (TEST_BITS == 32 ? 4 : 8), "signal mask offset");
_Static_assert(sizeof(ucontext_t) == 784, "native context storage");
_Static_assert(offsetof(ucontext_t, uc_mcontext) == (TEST_BITS == 32 ? 36 : 56), "machine context offset");
#if TEST_BITS == 64
_Static_assert(sizeof(__greg_t) == 8 && _NGREG == 26, "native register metadata");
_Static_assert(sizeof(mcontext_t) == 728, "native machine context storage");
_Static_assert(offsetof(mcontext_t, _mc_tlsbase) == 208, "native TLS metadata offset");
_Static_assert(offsetof(mcontext_t, __fpregs) == 216 && sizeof(__fpregset_t) == 512, "opaque FP storage");
#endif
C_SIG_LAYOUT
for spec in '32 i386' '64 amd64'; do
    set -- $spec
    "${CC:-cc}" -m"$1" -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DTEST_BITS="$1" \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c "$work/signal-layout.c" -o "$work/signal-layout$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/signal-layout$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    "${CC:-cc}" -m"$1" -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c lib/libc/gen/sigsetops.c -o "$work/sigsetops$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/sigsetops$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
done
cat > "$work/sigset-runtime.c" <<'C_SIG_RUN'
#include <signal.h>
static int local_errno;
int *__errno(void) { return &local_errno; }
int main(void)
{
    sigset_t set;
    if (sigemptyset(&set) || sigismember(&set, SIGHUP) ||
        sigaddset(&set, SIGHUP) || sigaddset(&set, SIGUSR1) ||
        !sigismember(&set, SIGHUP) || !sigismember(&set, SIGUSR1) ||
        sigismember(&set, SIGUSR2) || sigdelset(&set, SIGHUP) ||
        sigismember(&set, SIGHUP) || !sigismember(&set, SIGUSR1))
        return 1;
    if (sigfillset(&set) || !sigismember(&set, SIGTERM) ||
        sigemptyset(&set) || sigismember(&set, SIGTERM))
        return 2;
    return 0;
}
C_SIG_RUN
"${CC:-cc}" -m64 -std=gnu99 -Werror -Wall -Wextra -ffreestanding -fno-inline \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/sigset-runtime.c" -o "$work/sigset-runtime.o"
"${CC:-cc}" -m64 "$work/sigset-runtime.o" "$work/sigsetops64.o" -o "$work/sigset-runtime"
"$work/sigset-runtime"
echo 'Actual ELF32/ELF64 public signal/context storage and native libc signal-set host smoke passed'
# Wrong-model and kernel-only inclusion must not silently use userland storage.
for hdr in mcontext signal; do
    if printf '#include <machine/%s.h>\n' "$hdr" | "${CC:-cc}" -m32 -x c -E \
        -I"$work/amd64" -Iminix/include -Iinclude -Isys - > "$work/signal-wrong.log" 2>&1; then
        echo "amd64 $hdr header accepted i386 compiler data model" >&2
        exit 1
    fi
    grep -q "Native amd64 $hdr requires the x86-64 LP64 data model" "$work/signal-wrong.log"
done
for hdr in mcontext signal; do
    if printf '#include <machine/%s.h>\n' "$hdr" | "${CC:-cc}" -m64 -D_KERNEL -x c -E \
        -I"$work/amd64" -Iminix/include -Iinclude -Isys - > "$work/signal-kernel.log" 2>&1; then
        echo "amd64 $hdr header unexpectedly qualified kernel ABI" >&2
        exit 1
    fi
    grep -q 'Native amd64 kernel/standalone .* ABI not qualified' "$work/signal-kernel.log"
done

# Public sys/param.h needs the native machine/param.h. Verify ordinary
# unit conversions and the actual existing libc lexical path helpers.
# No filesystem requests or target IPC are executed.
cat > "$work/param.c" <<'C_PARAM'
#define __EXPOSE_STACK
#include <sys/param.h>
#include <sys/aout_mids.h>
_Static_assert(NBPG == 4096 && PGSHIFT == 12 && PGOFSET == 4095,
    "common x86 page unit");
_Static_assert(DEV_BSIZE == 512 && DEV_BSHIFT == 9, "disk conversion unit");
_Static_assert(ctod(2U) == 16U && dtoc(16U) == 2U, "page/disk units");
_Static_assert(ctob(3U) == 12288U && btoc(4097U) == 2U, "page units");
_Static_assert(dbtob(3U) == 1536U && btodb(1536U) == 3U, "disk units");
#if TEST_BITS == 64
_Static_assert(MID_MACHINE == MID_X86_64, "native machine");
_Static_assert(STACK_ALIGNBYTES == 15, "native stack alignment");
_Static_assert(STACK_LEN_ALIGN(17UL, STACK_ALIGNBYTES) == 32UL,
    "native stack length");
_Static_assert(ctob(0x100000UL) == UINT64_C(0x100000000),
    "preserve native width before unit conversion");
_Static_assert(dbtob(0x800000UL) == UINT64_C(0x100000000),
    "preserve native width before disk conversion");
#else
_Static_assert(MID_MACHINE == MID_I386, "unchanged i386 machine");
#endif
const char *native_machine = MACHINE;
const char *native_arch = MACHINE_ARCH;
C_PARAM
for target in "32 i386" "64 amd64"; do
    set -- $target
    "${CC:-cc}" -m"$1" -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
        -DTEST_BITS="$1" -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c "$work/param.c" -o "$work/param$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/param$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    for src in basename dirname; do
        "${CC:-cc}" -m"$1" -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
            -DHAVE_BASENAME=0 -DHAVE_DIRNAME=0 \
            -I"$work/$2" -Iminix/include -Iinclude -Isys -Ilib/libc/include \
            -c "lib/libc/gen/$src.c" -o "$work/$src$1.o"
        LC_ALL=C "${READELF:-readelf}" -h "$work/$src$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    done
done
cat > "$work/path-lexical-runtime.c" <<'C_LEXICAL_RUN'
#include <string.h>
char *_basename(char *);
char *_dirname(char *);

int main(void)
{
    char middle[] = "alpha/beta///";
    char root[] = "///";
    char single[] = "single";
    char empty[] = "";
    if (strcmp(_basename(middle), "beta") ||
        strcmp(_dirname(middle), "alpha"))
        return 1;
    if (strcmp(_basename(root), "/") || strcmp(_dirname(root), "/"))
        return 2;
    if (strcmp(_basename(single), "single") || strcmp(_dirname(single), "."))
        return 3;
    if (strcmp(_basename(empty), ".") || strcmp(_dirname(empty), ".") ||
        strcmp(_basename(0), ".") || strcmp(_dirname(0), "."))
        return 4;
    return 0;
}
C_LEXICAL_RUN
"${CC:-cc}" -m64 -std=gnu99 -Werror -Wall -Wextra -ffreestanding \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/path-lexical-runtime.c" -o "$work/path-lexical-runtime.o"
"${CC:-cc}" -m64 "$work/path-lexical-runtime.o" \
    "$work/basename64.o" "$work/dirname64.o" -o "$work/path-lexical-runtime"
"$work/path-lexical-runtime"
echo 'Actual ELF32/ELF64 sys/param.h and libc lexical path helpers, native host smoke passed'

if printf '#include <machine/param.h>\n' | "${CC:-cc}" -m32 -x c -E \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys - > "$work/param-wrong.log" 2>&1; then
    echo 'amd64 param accepted i386 compiler data model' >&2
    exit 1
fi
grep -q 'Native amd64 param requires the x86-64 LP64 data model' "$work/param-wrong.log"
for context in _KERNEL _STANDALONE; do
    if printf '#include <machine/param.h>\n' | "${CC:-cc}" -m64 -D"$context" -x c -E \
        -I"$work/amd64" -Iminix/include -Iinclude -Isys - > "$work/param-context.log" 2>&1; then
        echo "amd64 param unexpectedly accepted $context" >&2
        exit 1
    fi
    grep -q 'Native amd64 kernel/standalone param ABI not qualified' "$work/param-context.log"
done

# Ordinary existing libc sorting/searching routines: compile with native
# target headers for both models, then host-smoke the actual ELF64 objects.
# Numeric and three-byte records exercise native-long and byte swaps.
for target in "32 i386" "64 amd64"; do
    set -- $target
    for src in qsort bsearch; do
        "${CC:-cc}" -m"$1" -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
            -I"$work/$2" -Iminix/include -Iinclude -Isys \
            -c "lib/libc/stdlib/$src.c" -o "$work/$src$1.o"
        LC_ALL=C "${READELF:-readelf}" -h "$work/$src$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    done
done
cat > "$work/sort-runtime.c" <<'C_SORT_RUN'
#include <stdlib.h>

static int cmp_long(const void *ap, const void *bp)
{
    const long *a = ap, *b = bp;
    return (*a > *b) - (*a < *b);
}
static int cmp_record(const void *ap, const void *bp)
{
    const unsigned char *a = ap, *b = bp;
    return (a[0] > b[0]) - (a[0] < b[0]);
}

int main(void)
{
    long values[] = {
        11L, -0x100000001L, 0x200000002L, 0L,
        11L, 0x100000000L, -42L, 5L, 6L
    };
    const long expected[] = {
        -0x100000001L, -42L, 0L, 5L, 6L, 11L, 11L,
        0x100000000L, 0x200000002L
    };
    unsigned char records[8][3] = {
        {7, 'h', 1}, {2, 'c', 2}, {5, 'f', 3}, {1, 'b', 4},
        {0, 'a', 5}, {6, 'g', 6}, {4, 'e', 7}, {3, 'd', 8}
    };
    long key = 0x100000000L, missing = 108L;
    unsigned int i;
    const unsigned char marks[] = {5, 4, 2, 8, 7, 3, 6, 1};

    qsort(values, sizeof(values) / sizeof(values[0]), sizeof(values[0]), cmp_long);
    for (i = 0; i < sizeof(values) / sizeof(values[0]); i++)
        if (values[i] != expected[i])
            return 1;
    if (bsearch(&key, values, sizeof(values) / sizeof(values[0]),
        sizeof(values[0]), cmp_long) != &values[7] ||
        bsearch(&missing, values, sizeof(values) / sizeof(values[0]),
        sizeof(values[0]), cmp_long) != NULL)
        return 2;
    qsort(records, 8, 3, cmp_record);
    for (i = 0; i < 8; i++)
        if (records[i][0] != i || records[i][1] != 'a' + i ||
            records[i][2] != marks[i])
            return 3;
    return 0;
}
C_SORT_RUN
"${CC:-cc}" -m64 -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/sort-runtime.c" -o "$work/sort-runtime.o"
"${CC:-cc}" -m64 "$work/sort-runtime.o" \
    "$work/qsort64.o" "$work/bsearch64.o" -o "$work/sort-runtime"
"$work/sort-runtime"
echo 'Actual ELF32/ELF64 libc sorting and searching routines and native normal-data host smoke passed'

# Radix-64 number encoding has a 32-bit representation even on LP64.
# Compile the actual library sources for both models, then host-smoke
# their native objects with ordinary numeric conversions.
for target in "32 i386" "64 amd64"; do
    set -- $target
    for src in a64l l64a; do
        "${CC:-cc}" -m"$1" -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
            -I"$work/$2" -Iminix/include -Iinclude -Isys -Ilib/libc/include \
            -c "lib/libc/stdlib/$src.c" -o "$work/$src$1.o"
        LC_ALL=C "${READELF:-readelf}" -h "$work/$src$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    done
done
cat > "$work/radix64-runtime.c" <<'C_RADIX_RUN'
#include <stdlib.h>
#include <string.h>
long _a64l(const char *);
char *_l64a(long);
int _l64a_r(long, char *, int);

int main(void)
{
    char buffer[8];
    if (strcmp(_l64a(0), "") || _a64l("") != 0 ||
        strcmp(_l64a(1), "/") || _a64l("/") != 1 ||
        strcmp(_l64a(64), "./") || _a64l("./") != 64)
        return 1;
    if (strcmp(_l64a(0x7fffffffL), "zzzzz/") ||
        _a64l("zzzzz/") != 0x7fffffffL)
        return 2;
    if (strcmp(_l64a(0x80000000L), ".....0") ||
        _a64l(".....0") != -2147483647L - 1L ||
        strcmp(_l64a(0xffffffffL), "zzzzz1") ||
        _a64l("zzzzz1") != -1L)
        return 3;
    if (strcmp(_l64a(0x100000001L), "/") ||
        strcmp(_l64a(0x100000000L), "") ||
        _a64l(_l64a(0x180000000L)) != -2147483647L - 1L)
        return 4;
    if (_l64a_r(0x100000040L, buffer, sizeof(buffer)) ||
        strcmp(buffer, "./") || _a64l(buffer) != 64)
        return 5;
    return 0;
}
C_RADIX_RUN
"${CC:-cc}" -m64 -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/radix64-runtime.c" -o "$work/radix64-runtime.o"
"${CC:-cc}" -m64 "$work/radix64-runtime.o" \
    "$work/a64l64.o" "$work/l64a64.o" -o "$work/radix64-runtime"
"$work/radix64-runtime"
echo 'Actual ELF32/ELF64 libc radix-64 number conversion and native 32-bit-representation host smoke passed'

# Public native-width bit scans and population counts. Use the actual
# production implementations on both data models and public declarations
# (no local declarations or builtin-only substitution).
for target in "32 i386" "64 amd64"; do
    set -- $target
    for src in ffs ffsl ffsll popcount32 popcount64; do
        "${CC:-cc}" -m"$1" -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding -fno-builtin \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
            -I"$work/$2" -Iminix/include -Iinclude -Isys \
            -c "common/lib/libc/string/$src.c" -o "$work/$src$1.o"
        LC_ALL=C "${READELF:-readelf}" -h "$work/$src$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    done
    cat > "$work/bit-width.c" <<'C_BIT_WIDTH'
#include <sys/types.h>
#include <limits.h>
#include <strings.h>
_Static_assert(sizeof(long)*CHAR_BIT == TEST_BITS, "native long");
_Static_assert(sizeof(long long)*CHAR_BIT == 64, "long long width");
int (*bit_scan_long)(long) = ffsl;
int (*bit_scan_ll)(long long) = ffsll;
unsigned int (*bit_count_long)(unsigned long) = popcountl;
unsigned int (*bit_count_ll)(unsigned long long) = popcountll;
C_BIT_WIDTH
    "${CC:-cc}" -m"$1" -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding -fno-builtin \
        -DTEST_BITS="$1" -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c "$work/bit-width.c" -o "$work/bit-width$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/bit-width$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    printf '#include <strings.h>\nint (*long_scan)(long) = ffsl;\nint (*ll_scan)(long long) = ffsll;\n' | \
        "${CC:-cc}" -m"$1" -x c -std=gnu99 -Werror -Wall -Wextra -ffreestanding -fno-builtin \
        -D__minix -D__NetBSD__ -D_MINIX -D_XOPEN_SOURCE=800 \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c - -o "$work/bit-xopen$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/bit-xopen$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
done

cat > "$work/bit-runtime.c" <<'C_BIT_RUN'
#include <sys/types.h>
#include <limits.h>
#include <strings.h>

/* Force library calls rather than compiler builtin folding. */
int (*volatile first_int)(int) = ffs;
int (*volatile first_long)(long) = ffsl;
int (*volatile first_ll)(long long) = ffsll;
unsigned int (*volatile count32)(uint32_t) = popcount32;
unsigned int (*volatile count64)(uint64_t) = popcount64;
unsigned int (*volatile count_long)(unsigned long) = popcountl;
unsigned int (*volatile count_ll)(unsigned long long) = popcountll;

int main(void)
{
    if (first_int(0) != 0 || first_int(1) != 1 ||
        first_int(INT_MIN) != 32 || first_long(0) != 0 ||
        first_ll(0) != 0)
        return 1;
    if (first_long(1L << 40) != 41 || first_long(LONG_MIN) != 64 ||
        first_ll(1LL << 55) != 56 || first_ll(LLONG_MIN) != 64)
        return 2;
    if (count32(0) != 0 || count32(UINT32_C(0x80000001)) != 2 ||
        count32(UINT32_MAX) != 32 || count64(0) != 0 ||
        count64(UINT64_C(0x8000000100000001)) != 3 ||
        count64(UINT64_MAX) != 64)
        return 3;
    if (count_long(1UL << 50) != 1 ||
        count_long(ULONG_MAX) != sizeof(unsigned long)*CHAR_BIT ||
        count_ll(1ULL << 59) != 1 ||
        count_ll(ULLONG_MAX) != sizeof(unsigned long long)*CHAR_BIT)
        return 4;
    return 0;
}
C_BIT_RUN
"${CC:-cc}" -m64 -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/bit-runtime.c" -o "$work/bit-runtime.o"
"${CC:-cc}" -m64 "$work/bit-runtime.o" \
    "$work/ffs64.o" "$work/ffsl64.o" "$work/ffsll64.o" \
    "$work/popcount3264.o" "$work/popcount6464.o" -o "$work/bit-runtime"
"$work/bit-runtime"
echo 'Actual ELF32/ELF64 public bit-scan and population-count library objects and native numeric smoke passed'

# Public declarations of existing memory/string helpers, as in pinned
# NetBSD. Compile real source objects on both models and host-smoke the
# native implementations with the actual native memcpy leaf object.
for target in "32 i386" "64 amd64"; do
    set -- $target
    for src in lib/libc/string/mempcpy.c common/lib/libc/string/strchrnul.c \
        lib/libc/string/wmemcpy.c lib/libc/string/wmempcpy.c; do
        obj="$work/${src##*/}-$1.o"
        "${CC:-cc}" -m"$1" -std=gnu99 -O2 -Werror -Wall -Wextra \
            -Wmissing-prototypes -Wstrict-prototypes -ffreestanding -fno-builtin \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
            -I"$work/$2" -Iminix/include -Iinclude -Isys -Ilib/libc/include \
            -c "$src" -o "$obj"
        LC_ALL=C "${READELF:-readelf}" -h "$obj" | grep -Eq "Class:[[:space:]]+ELF$1"
    done
    cat > "$work/strings-public.c" <<'C_STR_PUBLIC'
#include <string.h>
#include <wchar.h>
void *(*byte_copy_end)(void *, const void *, size_t) = mempcpy;
char *(*find_or_end)(const char *, int) = strchrnul;
wchar_t *(*wide_copy_end)(wchar_t *, const wchar_t *, size_t) = wmempcpy;
C_STR_PUBLIC
    "${CC:-cc}" -m"$1" -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding -fno-builtin \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c "$work/strings-public.c" -o "$work/strings-public$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/strings-public$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
done

cat > "$work/strings-end-runtime.c" <<'C_STR_RUN'
#include <string.h>
#include <wchar.h>
void *(*volatile copy_end)(void *, const void *, size_t) = mempcpy;
char *(*volatile find_end)(const char *, int) = strchrnul;
wchar_t *(*volatile wide_end)(wchar_t *, const wchar_t *, size_t) = wmempcpy;

int main(void)
{
    const unsigned char src[] = {0, 0x7f, 0x80, 0xff};
    unsigned char dst[] = {1, 2, 3, 4, 5};
    const char text[] = "abc";
    const wchar_t wide_src[] = {L'A', 0x010d, L'Z'};
    wchar_t wide_dst[] = {L'x', L'y', L'z', L'!'};
    size_t i;
    if (copy_end(dst, src, 0) != dst || dst[0] != 1 ||
        copy_end(dst, src, sizeof(src)) != dst + sizeof(src))
        return 1;
    for (i = 0; i < sizeof(src); i++)
        if (dst[i] != src[i])
            return 2;
    if (dst[4] != 5 || find_end(text, 'b') != text + 1 ||
        find_end(text, 'z') != text + 3 || find_end(text, 0) != text + 3)
        return 3;
    if (wide_end(wide_dst, wide_src, 0) != wide_dst || wide_dst[0] != L'x' ||
        wide_end(wide_dst, wide_src, 3) != wide_dst + 3)
        return 4;
    for (i = 0; i < 3; i++)
        if (wide_dst[i] != wide_src[i])
            return 5;
    return wide_dst[3] != L'!';
}
C_STR_RUN
"${CC:-cc}" -m64 -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/strings-end-runtime.c" -o "$work/strings-end-runtime.o"
"${CC:-cc}" -m64 "$work/strings-end-runtime.o" \
    "$work/mempcpy.c-64.o" "$work/strchrnul.c-64.o" \
    "$work/wmemcpy.c-64.o" "$work/wmempcpy.c-64.o" \
    "$work/asm64/memcpy.S.o" -o "$work/strings-end-runtime"
"$work/strings-end-runtime"
echo 'Actual ELF32/ELF64 public memory and string helpers with native dependency and ordinary host smoke passed'

# Revisit the ordinary libc source cohort from the preceding native PRs.
# GCC analyzer is checked independently of the strict normal compile
# above; compilers without that optional pass continue the normal tests.
for target in "32 i386" "64 amd64"; do
    set -- $target
    if printf 'int portability_check(void) { return 0; }\n' |
        "${CC:-cc}" -m"$1" -x c -Werror -fanalyzer -c - -o "$work/analyzer-probe$1.o" \
        > "$work/analyzer-probe$1.log" 2>&1; then
        for src in lib/libc/string/mempcpy.c common/lib/libc/string/strchrnul.c \
            lib/libc/string/wmemcpy.c lib/libc/string/wmempcpy.c \
            lib/libc/gen/basename.c lib/libc/gen/dirname.c \
            lib/libc/stdlib/qsort.c lib/libc/stdlib/bsearch.c \
            lib/libc/stdlib/merge.c common/lib/libc/stdlib/heapsort.c \
            lib/libc/stdlib/a64l.c lib/libc/stdlib/l64a.c \
            common/lib/libc/string/ffs.c common/lib/libc/string/ffsl.c \
            common/lib/libc/string/ffsll.c common/lib/libc/string/popcount32.c \
            common/lib/libc/string/popcount64.c; do
            "${CC:-cc}" -m"$1" -std=gnu99 -O0 -Werror -Wall -Wextra -fanalyzer \
                -ffreestanding -fno-builtin -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
                -DHAVE_BASENAME=0 -DHAVE_DIRNAME=0 \
                -I"$work/$2" -Iminix/include -Iinclude -Isys -Ilib/libc/include \
                -c "$src" -o "$work/analyzed-$1-${src##*/}.o"
            LC_ALL=C "${READELF:-readelf}" -h "$work/analyzed-$1-${src##*/}.o" | grep -Eq "Class:[[:space:]]+ELF$1"
        done
        echo "ELF$1 ordinary libc compiler analyzer passed: 17 actual sources"
    else
        echo "ELF$1 optional compiler analyzer unavailable; strict normal compile still required"
    fi
done

# Context-aware sorting APIs already implemented in libc. Verify their
# public declarations and real optimized objects on both data models.
for target in "32 i386" "64 amd64"; do
    set -- $target
    for src in qsort merge; do
        "${CC:-cc}" -m"$1" -std=gnu99 -O2 -Werror -Wall -Wextra \
            -Wmissing-prototypes -Wstrict-prototypes -ffreestanding -fno-builtin \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
            -I"$work/$2" -Iminix/include -Iinclude -Isys -Ilib/libc/include \
            -c "lib/libc/stdlib/$src.c" -o "$work/context-$src$1.o"
        LC_ALL=C "${READELF:-readelf}" -h "$work/context-$src$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    done
    "${CC:-cc}" -m"$1" -std=gnu99 -O2 -Werror -Wall -Wextra \
        -Wmissing-prototypes -Wstrict-prototypes -ffreestanding -fno-builtin \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$work/$2" -Iminix/include -Iinclude -Isys -Ilib/libc/include \
        -c common/lib/libc/stdlib/heapsort.c -o "$work/context-heap$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/context-heap$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    cat > "$work/context-sort-public.c" <<'C_CONTEXT_PUBLIC'
#include <stdlib.h>
void (*quick_context)(void *, size_t, size_t,
    int (*)(const void *, const void *, void *), void *) = qsort_r;
int (*merge_context)(void *, size_t, size_t,
    int (*)(const void *, const void *, void *), void *) = mergesort_r;
int (*heap_context)(void *, size_t, size_t,
    int (*)(const void *, const void *, void *), void *) = heapsort_r;
C_CONTEXT_PUBLIC
    "${CC:-cc}" -m"$1" -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding -fno-builtin \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c "$work/context-sort-public.c" -o "$work/context-sort-public$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/context-sort-public$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
    printf '#include <stdlib.h>\nvoid (*q)(void *, size_t, size_t, int (*)(const void *, const void *, void *), void *) = qsort_r;\n' |
        "${CC:-cc}" -m"$1" -x c -std=gnu99 -Werror -Wall -Wextra -ffreestanding -fno-builtin \
        -D__minix -D__NetBSD__ -D_MINIX -D_POSIX_C_SOURCE=202405L \
        -I"$work/$2" -Iminix/include -Iinclude -Isys \
        -c - -o "$work/context-sort-posix$1.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/context-sort-posix$1.o" | grep -Eq "Class:[[:space:]]+ELF$1"
done

cat > "$work/context-sort-runtime.c" <<'C_CONTEXT_RUN'
#include <stdlib.h>

struct item {
    long key;
    unsigned long original;
};

struct context {
    int direction;
    unsigned int comparisons;
};

static int compare(const void *ap, const void *bp, void *cookie)
{
    const struct item *a = ap, *b = bp;
    struct context *ctx = cookie;
    ++ctx->comparisons;
    return ctx->direction * ((a->key > b->key) - (a->key < b->key));
}

/* Normal host allocation is supplied by the host C runtime only. */
static int local_errno;
int *__errno(void) { return &local_errno; }

void (*volatile sort_quick)(void *, size_t, size_t,
    int (*)(const void *, const void *, void *), void *) = qsort_r;
int (*volatile sort_merge)(void *, size_t, size_t,
    int (*)(const void *, const void *, void *), void *) = mergesort_r;
int (*volatile sort_heap)(void *, size_t, size_t,
    int (*)(const void *, const void *, void *), void *) = heapsort_r;

static int compare_plain(const void *ap, const void *bp)
{
    const struct item *a = ap, *b = bp;
    return (a->key > b->key) - (a->key < b->key);
}

int main(void)
{
    struct context down = {-1, 0}, up = {1, 0};
    struct item quick[] = {
        {7, 0}, {-0x100000001L, 1}, {0x200000002L, 2}, {7, 3},
        {0, 4}, {0x100000000L, 5}, {-42, 6}, {5, 7}
    };
    struct item merge[] = {
        {7, 0}, {-0x100000001L, 1}, {0x200000002L, 2}, {7, 3},
        {0, 4}, {0x100000000L, 5}, {-42, 6}, {7, 7}
    };
    const long quick_expected[] = {
        0x200000002L, 0x100000000L, 7, 7, 5, 0, -42, -0x100000001L
    };
    const unsigned long merge_order[] = {1, 6, 4, 0, 3, 7, 5, 2};
    const long merge_expected[] = {
        -0x100000001L, -42, 0, 7, 7, 7, 0x100000000L, 0x200000002L
    };
    unsigned int i;
    sort_quick(quick, 8, sizeof(quick[0]), compare, &down);
    if (!down.comparisons)
        return 1;
    for (i = 0; i < 8; i++)
        if (quick[i].key != quick_expected[i])
            return 2;
    up.comparisons = 0;
    if (sort_heap(quick, 8, sizeof(quick[0]), compare, &up) || !up.comparisons)
        return 5;
    for (i = 1; i < 8; i++)
        if (quick[i-1].key > quick[i].key)
            return 6;
    quick[3].key = -0x300000003L;
    if (heapsort(quick, 8, sizeof(quick[0]), compare_plain))
        return 7;
    for (i = 1; i < 8; i++)
        if (quick[i-1].key > quick[i].key)
            return 8;
    up.comparisons = 0;
    if (sort_merge(merge, 8, sizeof(merge[0]), compare, &up) ||
        !up.comparisons)
        return 3;
    for (i = 0; i < 8; i++)
        if (merge[i].key != merge_expected[i] ||
            merge[i].original != merge_order[i])
            return 4;
    return 0;
}
C_CONTEXT_RUN
"${CC:-cc}" -m64 -std=gnu99 -O2 -Werror -Wall -Wextra -ffreestanding -fno-builtin \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -I"$work/amd64" -Iminix/include -Iinclude -Isys \
    -c "$work/context-sort-runtime.c" -o "$work/context-sort-runtime.o"
"${CC:-cc}" -m64 "$work/context-sort-runtime.o" \
    "$work/context-qsort64.o" "$work/context-merge64.o" "$work/context-heap64.o" -o "$work/context-sort-runtime"
"$work/context-sort-runtime"
echo 'Actual ELF32/ELF64 public context-aware sorts and native ordinary stable-sort host smoke passed'
