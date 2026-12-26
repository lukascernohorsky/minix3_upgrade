#!/bin/sh
# Actual read-only common process exporter (legacy real kernel type),
# native public snapshot and GETINFO client, not native kernel execution.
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
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
x86_archive_check_input "$headers"
cat > "$work/client.c" <<'C'
#define _SYSTEM 1
#include <minix/com.h>
#include <minix/syslib.h>
#include <minix/proc_snapshot.h>
#include <minix/const.h>
#include <string.h>
#include <stddef.h>
#include <errno.h>

_Static_assert(sizeof(((struct minix_proc_snapshot*)0)->p_cycles)==8 &&
    sizeof(((struct minix_proc_snapshot*)0)->p_rts_flags)==4 &&
    sizeof(((struct minix_proc_snapshot*)0)->p_endpoint)==sizeof(endpoint_t) &&
    sizeof(((struct minix_proc_snapshot*)0)->p_name)==PROC_NAME_LEN,
    "actual native accounting fields");
#if !MINIX_IPC_CONFIG_NATIVE_AMD64
#include <machine/archtypes.h>
#include <minix/timers.h>
#include "kernel/proc_snapshot_export.h"
void proof_export(struct minix_proc_snapshot *out,const struct proc *actual)
{
    minix_proc_snapshot_export(out,actual);
}
#else
static int fail_request, bad;
static const uint64_t cycles=UINT64_C(0x100000055);
int _kernel_call(int call,message *m)
{
    struct minix_proc_snapshot *records;
    if (call!=SYS_GETINFO || m->m_lsys_krn_sys_getinfo.request!=GET_PROC_SNAPSHOT ||
        m->m_lsys_krn_sys_getinfo.val_len!=2*sizeof(*records)) {
        bad=1; return EINVAL;
    }
    if (fail_request) return EINVAL;
    records=(struct minix_proc_snapshot *)m->m_lsys_krn_sys_getinfo.val_ptr;
    memset(records,0,2*sizeof(*records));
    records[0].p_magic=PMAGIC; records[0].p_endpoint=-7;
    records[0].p_blocked_on=NONE; records[0].p_cycles=cycles;
    records[0].p_rts_flags=RTS_PAGEFAULT; records[0].p_priority=5;
    records[0].p_cpuavg.ca_run=31; records[0].p_cpuavg.ca_avg=42;
    records[0].p_kipc_cycles=cycles+1; records[0].p_kcall_cycles=cycles+2;
    memcpy(records[0].p_name,"worker",7);
    records[1].p_magic=PMAGIC; records[1].p_endpoint=12;
    records[1].p_blocked_on=-7; records[1].p_rts_flags=RTS_SENDING;
    return OK;
}
int main(void)
{
    struct minix_proc_snapshot records[2];
    if (sys_getproc_snapshot(records,sizeof(records))!=OK || bad ||
        records[0].p_magic!=PMAGIC || records[0].p_endpoint!=-7 ||
        records[0].p_blocked_on!=NONE || records[0].p_cycles!=cycles ||
        records[0].p_kipc_cycles!=cycles+1 || records[0].p_kcall_cycles!=cycles+2 ||
        records[0].p_rts_flags!=RTS_PAGEFAULT || records[0].p_priority!=5 ||
        records[0].p_cpuavg.ca_run!=31 || records[0].p_cpuavg.ca_avg!=42 ||
        strcmp(records[0].p_name,"worker") ||
        records[1].p_magic!=PMAGIC || records[1].p_endpoint!=12 ||
        records[1].p_blocked_on!=-7 || records[1].p_rts_flags!=RTS_SENDING) return 1;
    fail_request=1;
    if (sys_getproc_snapshot(records,sizeof(records))!=EINVAL ||
        records[0].p_cycles!=cycles || bad) return 2;
    return 0;
}
#endif
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -nostdinc -I"$inc" \
        -isystem "$builtin" -ffreestanding -fno-builtin -std=gnu99 \
        -Wformat -Werror -Iminix -Ilib/libc/include \
        -c "$work/client.c" -o "$work/client-$bits.o"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -std=gnu99 -Wformat -Werror -Iminix -Ilib/libc/include \
        -c minix/lib/libsys/sys_getinfo.c -o "$work/getinfo-$bits.o"
    "${READELF:-readelf}" -h "$work/client-$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
done
echo "PASS: $label ELF32 real kernel process snapshot exporter and ELF64 typed GETINFO client; no target execution"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/client-64.o" "$work/getinfo-64.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 actual snapshot GETINFO caller retains two records, full counters and errors'
fi
