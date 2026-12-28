#!/bin/sh
# Native amd64 MINIX libc machine-helper build, using the real BSD make
# source manifest. No target syscall, kernel, VM, full libc or guest.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C

# Use the in-tree host make bootstrap, not the unqualified target build.
# A caller may also supply a previously bootstrapped native nbmake.
if [ -n "${NBMAKE:-}" ]; then
    nbmake=$(command -v "$NBMAKE")
else
    mkdir "$work/hostmake"
    (
        cd "$work/hostmake"
        CC="${HOST_CC:-cc}" CFLAGS=-O2 sh "$root/tools/make/configure" > configure.log 2>&1 ||
            { cat configure.log >&2; exit 1; }
        sh buildmake.sh > build.log 2>&1 ||
            { cat build.log >&2; exit 1; }
    )
    nbmake="$work/hostmake/nbmake"
fi
test -x "$nbmake"
"${READELF:-readelf}" -h "$nbmake" > "$work/host-elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/host-elf"

# Evaluate the actual target selection and libc architecture Makefile
# with the source tree's native make, including its real path expansion.
cat > "$work/manifest.mk" <<'MAKE'
.include "${NETBSDSRCDIR}/lib/libc/libcincludes.mk"
.include "${NETBSDSRCDIR}/minix/lib/libc/arch/${ARCHSUBDIR}/Makefile.inc"
all:
	@echo "${ARCHSUBDIR}"
	@echo "${C_HERE}"
	@echo "${SRCS}"
MAKE
"$nbmake" -r -f "$work/manifest.mk" NETBSDSRCDIR="$root" \
    MACHINE_ARCH=x86_64 MACHINE_CPU=x86_64 all > "$work/manifest"
test "$(sed -n '1p' "$work/manifest")" = x86_64
test "$(sed -n '2p' "$work/manifest")" = "$root/minix/lib/libc/arch/x86_64"
sources=$(sed -n '3p' "$work/manifest")
test "$sources" = "cpu_helpers.c get_bp.S _do_kernel_call_intr.S _ipc.S brksize.S"
echo 'PASS: native nbmake selects real amd64 MINIX libc machine source manifest'

compile_model()
{
    bits=$1
    shift
    builtin=$("${CC:-cc}" "-m$bits" -print-file-name=include)
    "${CC:-cc}" "-m$bits" -ffreestanding -fno-builtin -nostdinc \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_LIBC \
        "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
        -isystem "$builtin" "$@"
}
for bits in 32 64; do
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    compile_model "$bits" -std=gnu99 -O2 -Wall -Wextra -Werror -fPIC \
        -c minix/lib/libc/gen/read_tsc_64.c -o "$work/read_tsc_64.$bits.o"
    "${READELF:-readelf}" -h "$work/read_tsc_64.$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
done
# Existing caller can still obtain the same prototypes through minlib.h.
cat > "$work/i386-client.c" <<'C'
#include <sys/types.h>
#include <minix/minlib.h>
#include <minix/cpu_helpers.h>
void observe(uint64_t *v) { read_tsc_64(v); }
C
compile_model 32 -std=gnu99 -O2 -Wall -Wextra -Werror -fPIC \
    -c "$work/i386-client.c" -o "$work/client.32.o"
compile_model 32 -std=gnu99 -O2 -Wall -Wextra -Werror -fPIC \
    -c minix/lib/libsys/stacktrace.c -o "$work/stacktrace.32.o"
for f in "$work/client.32.o" "$work/stacktrace.32.o"; do
    "${READELF:-readelf}" -h "$f" | grep -Eq 'Class:[[:space:]]+ELF32'
done
echo 'PASS: shared i386 clock helper, existing header client and stacktrace compile'

for source in $sources; do
    case "$source" in
        *.c) compile_model 64 -std=gnu99 -O2 -Wall -Wextra -Werror \
            -fPIC -c "minix/lib/libc/arch/x86_64/$source" -o "$work/${source%.c}.o";;
        *.S) compile_model 64 -fPIC \
            -c "minix/lib/libc/arch/x86_64/$source" -o "$work/${source%.S}.o";;
        *) exit 1;;
    esac
done
"${AR:-ar}" crD "$work/libminix-machine.a" \
    "$work/cpu_helpers.o" "$work/get_bp.o" "$work/read_tsc_64.64.o"
"${LD:-ld}" -m elf_x86_64 -r --whole-archive "$work/libminix-machine.a" \
    --no-whole-archive -o "$work/machine.rel"
"${READELF:-readelf}" -h "$work/machine.rel" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
grep -Eq 'Machine:[[:space:]]+Advanced Micro Devices X86-64' "$work/elf"
"${NM:-nm}" -g -P "$work/machine.rel" > "$work/symbols"
for sym in _cpuid _cpufeature getprocessor get_bp read_tsc read_tsc_64; do
    awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
done
test -z "$("${NM:-nm}" -u "$work/machine.rel")"
echo 'PASS: actual amd64 MINIX machine libc archive and six resolved definitions'

# Host-only ordinary CPUID queries and fixed-width counter return contracts.
cat > "$work/host.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <cpuid.h>
#include <minix/cpu_helpers.h>
#include <minix/cpufeature.h>

int main(void)
{
    uint32_t a, b, c, d, aa, bb, cc, dd;
    uint32_t family;
    uint64_t counter;
    struct { uint32_t before, high, low, after; } sample =
        {123U, 0, 0, 456U};

    __cpuid_count(0, 0, a, b, c, d);
    aa = bb = cc = dd = 0;
    _cpuid(&aa, &bb, &cc, &dd);
    assert(a == aa && b == bb && c == cc && d == dd);
    assert(a >= 1);
    __cpuid_count(1, 0, a, b, c, d);
    family = (a >> 8) & 15U;
    if (family == 15U) family = 6;
    assert(getprocessor() == (int)(family * 100U + 86U));
    assert(!!_cpufeature(_CPUF_I386_FPU) == !!(d & 1U));
    assert(!!_cpufeature(_CPUF_I386_SSE2) == !!(d & bit_SSE2));
    assert(!!_cpufeature(_CPUF_I386_SSE3) == !!(c & bit_SSE3));
    assert(_cpufeature(_CPUF_I386_HTT_MAX_NUM) == (int)((b >> 16) & 255U));
    assert(_cpufeature(_CPUF_I386_SYSENTER) == 0);
    assert(_cpufeature(_CPUF_I386_SYSCALL) == 0);
    if (_cpufeature(_CPUF_I386_TSC)) {
        read_tsc(&sample.high, &sample.low);
        assert(sample.before == 123U && sample.after == 456U);
        read_tsc_64(&counter);
        (void)counter;
    }
    return 0;
}
C
"${CC:-cc}" -m64 -std=c99 -O2 -Wall -Wextra -Werror -fno-builtin \
    -Iminix/include "$work/host.c" "$work/machine.rel" -o "$work/host"
"$work/host"
echo 'PASS: actual native ELF64 machine helpers on host (ordinary CPU observation)'

sh releasetools/test_amd64_machine_libsys.sh "$nbmake" "$work/libminix-machine.a"
sh releasetools/test_x86_minix_toolchain_config.sh "$nbmake"

# Adding one production manifest must not imply that the target is ready.
sh build.sh -m i386 -a i386 target-check > "$work/i386-readiness"
if sh build.sh -m amd64 -a x86_64 target-check > "$work/readiness" 2>&1; then
    echo 'Unexpected native amd64 release readiness' >&2
    exit 1
fi
grep -Fq 'Native x86-64 MINIX port is not qualified' "$work/readiness"
test -f minix/lib/libc/arch/x86_64/sys/Makefile.inc
if grep -Fq 'Missing: minix/lib/libc/arch/x86_64/sys/Makefile.inc' "$work/readiness"; then exit 1; fi
if grep -Fqx 'Missing: minix/lib/libc/arch/x86_64/Makefile.inc' "$work/readiness"; then
    exit 1
fi
echo 'PASS: i386 target selection and explicit remaining amd64 syscall/kernel/VM gate'
