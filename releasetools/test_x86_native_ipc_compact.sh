#!/bin/sh
# Actual compact declarations and syscall wrapper; only the host mock
# exercises representation, never target IPC, VM, filesystem or a service.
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
cat > "$work/compact.c" <<'C'
#include <minix/ipc.h>
#include <minix/com.h>
#include <minix/vfsif.h>
#include <limits.h>
_Static_assert(sizeof(mess_2)==56 && sizeof(mess_3)==56 &&
    sizeof(mess_9)==56 && sizeof(mess_vfs_fs_lookup)==56 &&
    sizeof(mess_lc_mib_sysctl)==56, "five production payloads");
_Static_assert(sizeof(((mess_vfs_fs_lookup *)0)->path_len)==4 &&
    sizeof(((mess_vfs_fs_lookup *)0)->path_size)==4 &&
    sizeof(((mess_vfs_fs_lookup *)0)->ucred_size)==4, "bounded lookup lengths");
_Static_assert(PATH_MAX+1 <= UINT32_MAX && sizeof(vfs_ucred_t)<=UINT32_MAX,
    "lookup lengths fit");
_Static_assert(sizeof(((mess_2 *)0)->m2l1)==sizeof(long) &&
    sizeof(((mess_2 *)0)->m2p1)==sizeof(void *) &&
    sizeof(((mess_3 *)0)->m3ca1)==44 &&
    sizeof(((mess_9 *)0)->m9l5)==sizeof(long), "retained fields");
int __sysctl(const int *, unsigned int, void *, size_t *, const void *, size_t);
#ifdef __LP64__
static const int *expected_name;
static unsigned expected_len;
static int failure;
static size_t old_out;
static char old_buf, new_buf;
int _syscall(endpoint_t who, int call, message *m)
{
    const int *actual_name;
    unsigned i;
    if (who != MIB_PROC_NR || call != MIB_SYSCTL ||
        m->m_lc_mib_sysctl.namelen != expected_len ||
        m->m_lc_mib_sysctl.oldp != (vir_bytes)&old_buf ||
        m->m_lc_mib_sysctl.newp != (vir_bytes)&new_buf ||
        m->m_lc_mib_sysctl.oldlen != (size_t)UINT64_C(0x100000001) ||
        m->m_lc_mib_sysctl.newlen != (size_t)UINT64_C(0x200000002)) failure=1;
    actual_name = expected_len <= CTL_INLINE_NAME ?
        m->m_lc_mib_sysctl.name : (const int *)m->m_lc_mib_sysctl.namep;
    if (expected_len > CTL_INLINE_NAME && expected_len <= CTL_SHORTNAME &&
        actual_name == expected_name) failure=2;
    if (expected_len > CTL_SHORTNAME && actual_name != expected_name) failure=3;
    for (i=0; i<expected_len; ++i)
        if (actual_name[i] != expected_name[i]) failure=4;
    m->m_mib_lc_sysctl.oldlen = old_out;
    return -1;
}
int main(void)
{
    static int name[9] = {1,2,3,4,5,6,7,8,9};
    message m;
    size_t i, n;
    expected_name=name;
    old_out=(size_t)UINT64_C(0x300000003);
    for (i=0; i<=9; ++i) {
        expected_len=(unsigned)i;
        n=(size_t)UINT64_C(0x100000001);
        if (__sysctl(name, expected_len, &old_buf, &n, &new_buf,
            (size_t)UINT64_C(0x200000002)) != -1 || n != old_out || failure) return 1;
    }
    m.m2_l1 = (long)INT64_C(0x100000001);
    m.m2_l2 = (long)-INT64_C(0x200000002);
    m.m2_p1 = &old_buf; m.m2_s1=123;
    if (m.m2_l1 != INT64_C(0x100000001) || m.m2_l2 != -INT64_C(0x200000002) ||
        m.m2_p1 != &old_buf || m.m2_s1 != 123) return 2;
    for (i=0;i<sizeof(m.m3_ca1);++i) m.m3_ca1[i]=(char)i;
    for (i=0;i<sizeof(m.m3_ca1);++i) if (m.m3_ca1[i]!=(char)i) return 3;
    m.m9_ull1=UINT64_C(0x100000001); m.m9_ull2=UINT64_C(0x200000002);
    m.m9_l1=3; m.m9_l2=4; m.m9_l3=INT64_C(0x300000003); m.m9_l4=INT64_C(0x400000004); m.m9_l5=5;
    if (m.m9_ull1 != UINT64_C(0x100000001) || m.m9_ull2 != UINT64_C(0x200000002) ||
        m.m9_l1!=3 || m.m9_l2!=4 || m.m9_l3!=INT64_C(0x300000003) ||
        m.m9_l4!=INT64_C(0x400000004) || m.m9_l5!=5) return 4;
    return 0;
}
#endif
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin -std=gnu99 \
        -Wall -Wextra -Werror -c "$work/compact.c" -o "$work/compact$bits.o"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -nostdinc \
        -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin -std=gnu99 \
        -Werror -Iminix -Ilib/libc/include -c minix/lib/libc/sys/__sysctl.c -o "$work/sysctl$bits.o"
    "${READELF:-readelf}" -h "$work/sysctl$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    "${NM:-nm}" -u "$work/sysctl$bits.o" > "$work/imports"
    awk '$NF=="_syscall" && $(NF-1)=="U"{yes=1} END{exit !yes}' "$work/imports"
    echo "PASS: $label ELF$bits five actual compact payloads and actual sysctl sender object; no target execution"
    if [ "$bits" = 32 ]; then
        for source in minix/servers/vfs/request.c minix/lib/libfsdriver/lookup.c minix/servers/mib/main.c; do
            x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
                -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -nostdinc -I"$inc" \
                -isystem "$builtin" -ffreestanding -std=gnu99 -Werror -fsyntax-only \
                -Iminix -Iminix/servers/vm -Iminix/servers/vm/arch/i386 -Ilib/libc/include "$source"
        done
        echo "PASS: $label ELF32 actual VFS lookup and MIB producer/consumer syntax"
    fi
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/compact64.o" "$work/sysctl64.o" -o "$work/host"
    "$work/host"
    echo "PASS: host-ABI ELF64 actual sysctl sender with synchronous local mock, lengths 0..9 and full-width values; legacy retained fields"
fi
