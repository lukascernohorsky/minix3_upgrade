#!/bin/sh
# Called by test_amd64_machine_libc.sh with its host make and qualified
# machine-libc archive. Pure shared clock arithmetic, no service/IPC calls.
set -eu
[ "$#" -eq 2 ] || {
    echo 'Run test_amd64_machine_libc.sh for the combined machine build.' >&2
    exit 2
}
nbmake=$1
machine_libc=$2
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C

# Evaluate the actual native architecture manifest as a libsys include,
# in the source directory that supplies .CURDIR in the real build.
cat > "$work/manifest.mk" <<'MAKE'
.include "arch/x86_64/Makefile.inc"
all:
	@echo "${X86_LIBSYS_HERE}"
	@echo "${SRCS}"
MAKE
(cd minix/lib/libsys; "$nbmake" -r -f "$work/manifest.mk" all) > "$work/manifest"
test "$(sed -n '1p' "$work/manifest")" = "$root/minix/lib/libsys/arch/x86"
test "$(sed -n '2p' "$work/manifest")" = "clock_core.c delay.c sys_in.c sys_out.c sys_voutb.c sys_readbios.c"
echo 'PASS: native nbmake selects real amd64 libsys common clock and native delay sources'

cat > "$work/halves.c" <<'C'
#include <minix/u64.h>

unsigned long observed_low(uint64_t value) { return ex64lo(value); }
unsigned long observed_high(uint64_t value) { return ex64hi(value); }
uint64_t observed_join(unsigned long low, unsigned long high)
{ return make64(low, high); }
C
compile_model()
{
    bits=$1
    shift
    builtin=$("${CC:-cc}" "-m$bits" -print-file-name=include)
    "${CC:-cc}" "-m$bits" -ffreestanding -fno-builtin -nostdinc \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM \
        "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
        -isystem "$builtin" -std=gnu99 -O2 -Wall -Wextra -Werror -fPIC "$@"
}
for bits in 32 64; do
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    compile_model "$bits" -c minix/lib/libsys/arch/x86/clock_core.c \
        -o "$work/clock.$bits.o"
    compile_model "$bits" -c "$work/halves.c" -o "$work/halves.$bits.o"
    for obj in clock halves; do
        "${READELF:-readelf}" -h "$work/$obj.$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
    done
done
# Compile the actual existing i386 calibrated wrapper against the common
# source interface. Native calibration and IPC still require their port.
compile_model 32 -Iminix/lib/libsys -c minix/lib/libsys/arch/i386/tsc_util.c \
    -o "$work/tsc.32.o"
"${LD:-ld}" -m elf_i386 -r "$work/clock.32.o" "$work/tsc.32.o" \
    -o "$work/clock-i386.rel"
"${NM:-nm}" -g -P "$work/clock-i386.rel" > "$work/i386-symbols"
for sym in read_frclock_64 delta_frclock_64 frclock_64_to_micros tsc_64_to_micros minix_clock_cycles_to_micros; do
    awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/i386-symbols"
done
echo 'PASS: shared clock arithmetic and real i386 wrapper ELF32 partial link'

"${AR:-ar}" crD "$work/libminix-clock.a" "$work/clock.64.o"
"${LD:-ld}" -m elf_x86_64 -r --whole-archive "$work/libminix-clock.a" \
    "$machine_libc" --no-whole-archive "$work/halves.64.o" -o "$work/clock.rel"
"${READELF:-readelf}" -h "$work/clock.rel" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
"${NM:-nm}" -g -P "$work/clock.rel" > "$work/symbols"
for sym in read_frclock_64 delta_frclock_64 minix_clock_cycles_to_micros read_tsc_64 observed_low observed_high observed_join; do
    awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
done
test -z "$("${NM:-nm}" -u "$work/clock.rel")"
echo 'PASS: actual AMD64 machine libsys archive and libc clock partial link'

cat > "$work/host.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <minix/clock_helpers.h>
#include "clock_core.h"

extern unsigned long observed_low(uint64_t);
extern unsigned long observed_high(uint64_t);
extern uint64_t observed_join(unsigned long, unsigned long);

int main(void)
{
    uint32_t micros;
    const uint64_t values[] = {
        UINT64_C(0), UINT64_C(4096), UINT64_C(0x100000000),
        UINT64_C(0x12345678abcdef01), UINT64_MAX
    };
    for (unsigned i=0; i<sizeof values/sizeof values[0]; i++) {
        const uint64_t v = values[i];
        assert(observed_low(v) == (uint32_t)v);
        assert(observed_high(v) == (uint32_t)(v >> 32));
        assert(observed_join(observed_low(v), observed_high(v)) == v);
    }
    assert(observed_join(0x100000000UL + 512UL, 1UL) == UINT64_C(0x100000200));
    assert(delta_frclock_64(1000, 1120) == 120);
    assert(delta_frclock_64(UINT64_MAX - 9, 5) == 15);
    assert(minix_clock_cycles_to_micros(3000000, 3000, &micros) == 0 &&
        micros == 1000);
    assert(minix_clock_cycles_to_micros(2999, 3000, &micros) == 0 &&
        micros == 0);
    assert(minix_clock_cycles_to_micros(UINT64_C(4294967295) * 1000,
        1000, &micros) == 0 && micros == UINT32_MAX);
    assert(minix_clock_cycles_to_micros(0, 3000, &micros) == 0 && micros == 0);
    assert(minix_clock_cycles_to_micros(1, 0, &micros) == -1 && micros == 0);
    return 0;
}
C
"${CC:-cc}" -m64 -std=c99 -O2 -Wall -Wextra -Werror -fno-builtin \
    -Iminix/include -Iminix/lib/libsys/arch/x86 "$work/host.c" "$work/clock.rel" -o "$work/host"
"$work/host"
echo 'PASS: native ELF64 ordinary split/join and clock conversion fixtures'
