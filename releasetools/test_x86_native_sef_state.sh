#!/bin/sh
# Actual SEF state lookup/copy wrapper and GETINFO caller. Host-only stub
# records ordinary metadata; no real memory transfer, kernel call or VM.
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
#include <minix/vm.h>
#include <minix/sef.h>
#include <stdint.h>
#include <errno.h>
#include <stdlib.h>
#include <assert.h>

_Static_assert(sizeof(sef_opaque_addr_t)==sizeof(vir_bytes),
    "opaque address follows native word size");
#if MINIX_IPC_CONFIG_NATIVE_AMD64
static const vir_bytes state=UINT64_C(0x100000123);
static const vir_bytes dest=UINT64_C(0x200000456);
static int requests,copies,bad,status;
endpoint_t sef_self_endpoint=12;

int _kernel_call(int call, message *m)
{
    ++requests;
    if (call!=SYS_GETINFO || m->m_lsys_krn_sys_getinfo.request!=GET_PRIV_STATE_TABLE ||
        m->m_lsys_krn_sys_getinfo.val_len!=sizeof(vir_bytes) ||
        m->m_lsys_krn_sys_getinfo.val_len2_e!=23) {
        bad=1; return EINVAL;
    }
    if (status!=OK) return status;
    *(vir_bytes *)m->m_lsys_krn_sys_getinfo.val_ptr=state;
    return OK;
}
int sys_safecopyfrom(endpoint_t ep, cp_grant_id_t grant, vir_bytes off,
    vir_bytes addr,size_t size)
{
    ++copies;
    if (ep!=23 || grant!=SEF_STATE_TRANSFER_GID || off!=state ||
        addr!=dest || size!=128) { bad=1; return EINVAL; }
    return OK;
}
size_t sef_llvm_state_table_size(void) { return 128; }
int sef_llvm_get_ltckpt_offset(void) { return 0; }
int vm_info_region(endpoint_t e,struct vm_region_info *r,int n,vir_bytes *base)
{ (void)e; (void)r; (void)n; (void)base; bad=1; return -1; }
void __assert13(const char *f,int n,const char *fn,const char *x)
{ (void)f; (void)n; (void)fn; (void)x; abort(); }

int main(void)
{
    sef_init_info_t info = { .old_endpoint=23, .copy_flags=0 };
    if (sef_old_state_table_lookup(&info,(void *)dest)!=OK ||
        requests!=1 || copies!=1 || bad) return 1;
    if (sef_copy_state_region_opaque(&info,state,128,dest)!=OK ||
        requests!=1 || copies!=2 || bad) return 2;
    status=EINVAL;
    if (sef_old_state_table_lookup(&info,(void*)dest)!=EINVAL ||
        requests!=2 || copies!=2 || bad) return 3;
    return 0;
}
#endif
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    for src in sef_st sys_getinfo; do
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM \
            -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -DUSE_LIVEUPDATE \
            -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
            -ffunction-sections -fdata-sections -std=gnu99 -Wformat -Werror \
            -Iminix -Ilib/libc/include -c "minix/lib/libsys/$src.c" -o "$work/$src-$bits.o"
        "${READELF:-readelf}" -h "$work/$src-$bits.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
    done
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -ffunction-sections -fdata-sections -std=gnu99 -Wall -Wextra -Werror \
        -Iminix -Ilib/libc/include -c "$work/client.c" -o "$work/client-$bits.o"
    echo "PASS: $label ELF$bits actual SEF state and GETINFO callers; no target execution"
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -Wl,--gc-sections "$work/client-64.o" "$work/sef_st-64.o" "$work/sys_getinfo-64.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 actual SEF narrow state lookup preserves full-width source/destination and error'
fi
