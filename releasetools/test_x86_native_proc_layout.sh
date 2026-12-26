#!/bin/sh
# Actual native struct proc and genassym source, baseline FXSAVE64 shape.
# Host-only fixture uses ordinary local memory, no scheduler or trap activation.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
x86_archive_check_input "$headers"
bits=64
x86_archive_model
if [ "$native_archive" = yes ]; then
    label='actual MINIX Clang'; compiler="$X86_TARGET_CLANG -target $triple"; genflags=-no-integrated-as
else
    label='host-model GCC'; compiler="$model_cc $model_flags"; genflags=
fi
inc="$headers/ELF64"
cf="$root/minix/kernel/arch/x86_64/procoffsets.cf"
gen="$root/usr.bin/genassym/genassym.sh"
# Validate exact 30 generated names and independently compile every offset
# against the real native kernel struct proc for UP and SMP layouts.
for layout in up smp; do
    set --
    [ "$layout" = up ] || set -- -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
    # shellcheck disable=SC2086
    sh "$gen" -- $compiler $genflags -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -DMINIX_EXPECTED_IPC_PAYLOAD="$MINIX_IPC_PAYLOAD" "$@" \
        -ffreestanding -nostdinc -I"$inc" -isystem "$builtin" -Iminix -Ilib/libc/include \
        < "$cf" > "$work/offsets-$layout.h"
    test "$(grep -c '^#define ' "$work/offsets-$layout.h")" -eq 30
    test "$(awk '/^#define /{print $2}' "$work/offsets-$layout.h" | sort -u | wc -l)" -eq 30
    {
        printf '#include "kernel/arch/x86_64/include/proc_layout.h"\n'
        printf '#include "offsets-%s.h"\n' "$layout"
        printf '_Static_assert(proc_SIZEOF==sizeof(struct proc), "actual proc stride");\n'
        awk '/^member /{printf "_Static_assert(%s==offsetof(struct proc,%s), \"%s actual offset\");\n",$2,$3,$2}' "$cf"
        printf '_Static_assert(P_CR3==AMD64_FRAME_BYTES && R15REG==0 && PCREG==AMD64_FRAME_PC, "saved frame starts actual proc");\n'
    } > "$work/probe.c"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 "$@" \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -std=gnu99 -Wformat -Werror -Iminix -Ilib/libc/include -I"$work" \
        -c "$work/probe.c" -o "$work/probe-$layout.o"
    "${READELF:-readelf}" -h "$work/probe-$layout.o" > "$work/elf"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
    grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
    echo "PASS: $label actual AMD64 proc genassym $layout payload $MINIX_IPC_PAYLOAD: $(grep '^#define proc_SIZEOF ' "$work/offsets-$layout.h"); 30 verified definitions"
done
! cmp -s "$work/offsets-up.h" "$work/offsets-smp.h"
x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -nostdinc -I"$inc" -isystem "$builtin" -Werror \
    -c minix/kernel/arch/x86_64/experimental/native_fpu.S -o "$work/fpu.o"
"${READELF:-readelf}" -h "$work/fpu.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
"${NM:-nm}" -u "$work/fpu.o" > "$work/undef"
test ! -s "$work/undef"
# Independently verify the exact REX.W save/restore encodings, including
# both RETs, with the matching target objcopy. A missing REX.W changes the
# 64-bit FPU instruction/data pointer format even when a test uses a low VA.
if [ "$native_archive" = yes ]; then objcopy="$binutils/binutils/objcopy"; else objcopy=${OBJCOPY:-objcopy}; fi
"$objcopy" -O binary --only-section=.text "$work/fpu.o" "$work/fpu.bin"
printf '\110\017\256\007\303\110\017\256\017\303' > "$work/expected-fpu.bin"
cmp "$work/fpu.bin" "$work/expected-fpu.bin"
echo "PASS: $label exact REX.W FXSAVE64 and FXRSTOR64 instruction encodings"

cat > "$work/client.c" <<'C'
#include "kernel/arch/x86_64/include/proc_layout.h"
#include "kernel/proc_snapshot_export.h"
#include <machine/fpu.h>
#include <string.h>
#include <stdint.h>

extern void fx_roundtrip(struct xfp_save *, struct xfp_save *);

int main(void)
{
    struct proc p;
    struct minix_proc_snapshot snapshot;
    struct xfp_save a,b;
    memset(&p,0,sizeof(p)); memset(&a,0,sizeof(a)); memset(&b,0,sizeof(b));
    p.p_magic=PMAGIC; p.p_endpoint=12;
    p.p_rts_flags=RTS_RECEIVING|RTS_SENDING;
    p.p_sendto_e=23; p.p_getfrom_e=45;
    p.p_seg.p_cr3=UINT64_C(0x100003000);
    p.p_reg.pc=UINT64_C(0x200000123);
    p.p_cycles=UINT64_C(0x300000456);
    p.p_cpuavg.ca_run=31;
    memcpy(p.p_name,"worker",7);
    minix_proc_snapshot_export(&snapshot,&p);
    if (snapshot.p_magic!=PMAGIC || snapshot.p_endpoint!=12 ||
        snapshot.p_blocked_on!=23 || snapshot.p_cycles!=p.p_cycles ||
        snapshot.p_cpuavg.ca_run!=31 || strcmp(snapshot.p_name,"worker")) return 1;
    p.p_rts_flags=RTS_RECEIVING;
    minix_proc_snapshot_export(&snapshot,&p);
    if (snapshot.p_blocked_on!=45) return 2;
    p.p_rts_flags=0;
    minix_proc_snapshot_export(&snapshot,&p);
    if (snapshot.p_blocked_on!=NONE || snapshot.p_rts_flags!=0) return 3;
    /* Capture current user-mode FPU state, immediately restore that same
     * valid state and capture again. No privileged instructions here. */
    fx_roundtrip(&a,&b);
    if (a.fp_control!=b.fp_control || a.fp_status!=b.fp_status ||
        a.fp_mxcsr!=b.fp_mxcsr || a.fp_mxcsr_mask!=b.fp_mxcsr_mask ||
        memcmp(a.fp_st_regs,b.fp_st_regs,sizeof(a.fp_st_regs)) ||
        memcmp(a.fp_xmm_regs,b.fp_xmm_regs,sizeof(a.fp_xmm_regs))) return 4;
    return 0;
}
C
cat > "$work/roundtrip.S" <<'ASM'
.text
.globl fx_roundtrip
.type fx_roundtrip,@function
fx_roundtrip:
    pushq %r12
    pushq %r13
    subq $8,%rsp
    movq %rdi,%r12
    movq %rsi,%r13
    call minix_amd64_fxsave
    movq %r12,%rdi
    call minix_amd64_fxrstor
    movq %r13,%rdi
    call minix_amd64_fxsave
    addq $8,%rsp
    popq %r13
    popq %r12
    ret
.size fx_roundtrip,.-fx_roundtrip
.section .note.GNU-stack,"",@progbits
ASM
x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
    -std=gnu99 -Wall -Wextra -Werror -Iminix -Ilib/libc/include \
    -c "$work/client.c" -o "$work/client.o"
x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -Werror \
    -c "$work/roundtrip.S" -o "$work/roundtrip.o"
echo "PASS: $label actual AMD64 proc object, common snapshot exporter and native FXSAVE64 primitives; no target execution"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/client.o" "$work/roundtrip.o" "$work/fpu.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 real proc snapshot status/precedence and ordinary FXSAVE64 round trip'
fi
