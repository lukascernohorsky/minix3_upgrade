#!/bin/sh
# Real libsys caller + common kernel reply encoder, no kernel calls or VM.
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
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <errno.h>

#if MINIX_IPC_CONFIG_NATIVE_AMD64
_Static_assert(sizeof(mess_vmctl_request)==56 &&
    sizeof(mess_vmctl_memreq)==56 && sizeof(mess_vmctl_physmap)==56,
    "both native profiles carry the same typed VMCTL records");
_Static_assert(offsetof(mess_vmctl_memreq,addr)==16 &&
    offsetof(mess_vmctl_memreq,length)==24 &&
    offsetof(mess_vmctl_memreq,requestor)==12 &&
    sizeof(((mess_vmctl_memreq*)0)->requestor)==sizeof(endpoint_t),
    "native VMCTL requestor is an endpoint, not a pointer");
_Static_assert(sizeof(vmctl_pdbr_t)==sizeof(phys_bytes), "full physical root");
#define BASE UINT64_C(0x100000000)
#else
_Static_assert(sizeof(vmctl_pdbr_t)==4, "legacy API retained");
#define BASE UINT32_C(0x10000000)
#endif
static int fail_request, caught_bad;
static const vir_bytes address=(vir_bytes)(BASE+0x1000);
static const vir_bytes length=(vir_bytes)(BASE+0x2000);
static const phys_bytes root=(phys_bytes)(BASE+0x3000);
static const endpoint_t requestor=-7;
static int expect(int b) { if (!b) caught_bad=1; return b; }

int _kernel_call(int call, message *m)
{
    size_t i;
    if (!expect(call==SYS_VMCTL)) return EINVAL;
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    if (!expect(m->m_vmctl_request.reserved==0)) return EINVAL;
    for (i=32; i<MINIX_IPC_PAYLOAD_BYTES; i++)
        if (!expect(m->m_u8.data[i]==0)) return EINVAL;
#else
    (void)i;
#endif
    if (fail_request) return EINVAL;
    switch (m->SVMCTL_PARAM) {
      case VMCTL_MEMREQ_REPLY:
        if (!expect(m->SVMCTL_WHO==12 && m->SVMCTL_VALUE==-5)) return EINVAL;
        return OK;
      case VMCTL_GET_PDBR:
        if (!expect(m->SVMCTL_WHO==12)) return EINVAL;
        m->SVMCTL_PDBR=root; return OK;
      case VMCTL_SETADDRSPACE:
        if (!expect(m->SVMCTL_WHO==12 && (phys_bytes)m->SVMCTL_PTROOT==root &&
                    (vir_bytes)m->SVMCTL_PTROOT_V==address)) return EINVAL;
        return OK;
      case VMCTL_MEMREQ_GET:
        if (!expect(m->SVMCTL_WHO==SELF)) return EINVAL;
#if MINIX_IPC_CONFIG_NATIVE_AMD64
        /* The exact encoder used by the real common do_vmctl producer. */
        minix_vmctl_pack_check(&m->m_vmctl_memreq,12,address,length,1,requestor,NONE);
        for (i=0;i<sizeof(m->m_vmctl_memreq.padding);i++)
            if (!expect(m->m_vmctl_memreq.padding[i]==0)) return EINVAL;
#else
        m->SVMCTL_MRG_TARGET=12; m->SVMCTL_MRG_ADDR=address;
        m->SVMCTL_MRG_LENGTH=length; m->SVMCTL_MRG_FLAG=1;
        m->SVMCTL_MRG_EP2=NONE; m->SVMCTL_MRG_ADDR2=0;
        m->SVMCTL_MRG_REQUESTOR=(void *)(intptr_t)requestor;
#endif
        return VMPTYPE_CHECK;
      case VMCTL_KERN_PHYSMAP:
        if (!expect(m->SVMCTL_WHO==SELF && m->SVMCTL_VALUE==3)) return EINVAL;
        m->SVMCTL_MAP_PHYS_ADDR=root;
        m->SVMCTL_MAP_PHYS_LEN=length;
        m->SVMCTL_MAP_FLAGS=VMMF_WRITE;
        return OK;
      case VMCTL_KERN_MAP_REPLY:
        if (!expect(m->SVMCTL_WHO==SELF && m->SVMCTL_VALUE==3 &&
                    (vir_bytes)m->SVMCTL_MAP_VIR_ADDR==address)) return EINVAL;
        return OK;
      default: caught_bad=1; return EINVAL;
    }
}

int main(void)
{
    vmctl_pdbr_t pdbr=0;
    endpoint_t who=0, who_s=0, req=0;
    vir_bytes mem=0,len=0,mem_s=0;
    phys_bytes phys=0,physlen=0;
    int wr=0,flags=0;
    message pf;
    memset(&pf,0,sizeof(pf));
    pf.m_type=VM_PAGEFAULT;
    pf.VPF_ADDR=address;
    pf.VPF_FLAGS=7;
    if ((vir_bytes)pf.VPF_ADDR!=address || pf.VPF_FLAGS!=7) return 5;
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    _Static_assert(sizeof(pf.VPF_ADDR)==sizeof(vir_bytes),
        "native page fault preserves the full linear address");
#else
    _Static_assert(sizeof(pf.VPF_ADDR)==4, "legacy page fault field retained");
#endif
    if (sys_vmctl(12,VMCTL_MEMREQ_REPLY,(u32_t)-5)!=OK ||
        sys_vmctl_get_pdbr(12,&pdbr)!=OK || pdbr!=root ||
        sys_vmctl_set_addrspace(12,root,(void*)address)!=OK) return 1;
    if (sys_vmctl_get_memreq(&who,&mem,&len,&wr,&who_s,&mem_s,&req)!=VMPTYPE_CHECK ||
        who!=12 || mem!=address || len!=length || wr!=1 ||
        who_s!=NONE || mem_s!=0 || req!=requestor) return 2;
    if (sys_vmctl_get_mapping(3,&phys,&physlen,&flags)!=OK ||
        phys!=root || physlen!=length || flags!=VMMF_WRITE ||
        sys_vmctl_reply_mapping(3,address)!=OK) return 3;
    fail_request=1;
    if (sys_vmctl_get_pdbr(12,&pdbr)!=EINVAL || pdbr!=root ||
        sys_vmctl_get_memreq(&who,&mem,&len,&wr,&who_s,&mem_s,&req)!=EINVAL ||
        who!=12 || mem!=address || len!=length || req!=requestor ||
        sys_vmctl_get_mapping(3,&phys,&physlen,&flags)!=EINVAL ||
        phys!=root || physlen!=length || flags!=VMMF_WRITE || caught_bad) return 4;
    return 0;
}
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -std=gnu99 -Wformat -Werror -Iminix -Ilib/libc/include \
        -c minix/lib/libsys/sys_vmctl.c -o "$work/vmctl-$bits.o"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
        -std=gnu99 -Wall -Wextra -Werror -Iminix -Ilib/libc/include \
        -c "$work/client.c" -o "$work/client-$bits.o"
    "${READELF:-readelf}" -h "$work/vmctl-$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
    echo "PASS: $label ELF$bits actual VMCTL caller and typed kernel reply encoder; no target execution"
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/client-64.o" "$work/vmctl-64.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 actual VMCTL caller preserves addresses, lengths, signed endpoints and status'
fi
