#!/bin/sh
# Native build.sh architecture check plus real C data-model evidence.
# No target toolchain or full release is built; no Python or multilib runtime.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

sh build.sh -m i386 -a i386 target-check > "$work/i386.log"
grep -q 'MINIX target: i386 / i386' "$work/i386.log"
sh build.sh -m i386 target-check > "$work/default.log"
grep -q 'MINIX target: i386 / i386' "$work/default.log"
sh build.sh -m amd64 -a x86_64 list-arch > "$work/architectures"
grep -Eq 'MACHINE=amd64[[:space:]]+MACHINE_ARCH=x86_64' "$work/architectures"

# The amd64 name is inherited from NetBSD, not proof of a completed port.
# An unqualified target must never start bootstrap or silently run i386.
reject64()
{
    if sh build.sh -m amd64 -a x86_64 -U \
        -O "$work/obj.amd64" -D "$work/destdir.amd64" \
        -T "$work/tools.amd64" -R "$work/release.amd64" \
        "$@" > "$work/amd64.log" 2>&1; then
        echo 'unqualified 64-bit target was accepted' >&2
        exit 1
    fi
    grep -q 'Native x86-64 MINIX port is not qualified' "$work/amd64.log"
    test ! -e "$work/obj.amd64"
    test ! -e "$work/destdir.amd64"
    test ! -e "$work/tools.amd64"
    test ! -e "$work/release.amd64"
    if grep -q 'Bootstrapping nbmake' "$work/amd64.log"; then
        echo 'gate ran too late' >&2
        exit 1
    fi
}
reject64 target-check
reject64 tools
reject64 release
if sh build.sh -m i386 -a x86_64 target-check > "$work/wrong.log" 2>&1; then
    echo 'mismatched machine and architecture accepted' >&2
    exit 1
fi
if sh build.sh -m i386 -a i386 target-check tools > "$work/multiple.log" 2>&1; then
    echo 'target-check accepted mixed operation' >&2
    exit 1
fi
grep -q 'target-check must be used alone' "$work/multiple.log"

# Pull actual payload structs from production IPC headers. C assertions
# compile under both data models, without replacing them with mock layouts.
# Future LP64 port changes must update this evidence deliberately.
{
    grep '^#define MINIX_IPC_.*_BYTES' minix/include/minix/ipcconst.h
    cat <<'C_TYPES'
typedef __UINT8_TYPE__ uint8_t;
typedef __UINT32_TYPE__ uint32_t;
typedef __INT32_TYPE__ int32_t;
typedef __UINT64_TYPE__ uint64_t;
typedef __INT64_TYPE__ int64_t;
typedef uint64_t u64_t;
typedef uint8_t u8_t;
typedef __SIZE_TYPE__ size_t;
/* MINIX/NetBSD fixed-width types: sys/sys/ansi.h and machine/ansi.h. */
typedef int64_t off_t;
typedef int64_t time_t;
typedef int32_t pid_t;
C_TYPES
    # Native address, grant and endpoint definitions are taken from MINIX.
    grep -E '^typedef .* (phys_bytes|vir_bytes|endpoint_t|cp_grant_id_t);' \
        minix/include/minix/type.h
    awk '
        BEGIN {
            expected["mess_u64"]=56; expected["mess_1"]=56;
            expected["mess_3"]=64; expected["mess_4"]=56;
            expected["mess_7"]=56; expected["mess_9"]=80;
            expected["mess_10"]=56; expected["mess_vmmcp_reply"]=56;
            expected["mess_krn_lsys_schedule"]=56;
            expected["mess_krn_lsys_sys_fork"]=56;
            expected["mess_krn_lsys_sys_trace"]=56;
            expected["mess_krn_lsys_sys_umap"]=56;
            expected["mess_lbdev_lblockdriver_msg"]=56;
            expected["mess_lc_pm_exec"]=56;
            expected["mess_lc_pm_groups"]=56;
            expected["mess_lc_pm_itimer"]=56;
            expected["mess_lc_pm_mcontext"]=56;
            expected["mess_lc_pm_ptrace"]=56;
            expected["mess_lc_pm_rusage"]=56;
            expected["mess_lc_pm_sig"]=56;
        }
        /^typedef struct \{/ { capture=1; block=$0; next }
        capture {
            block=block "\n" $0;
            if ($0 ~ /^} mess_[[:alnum:]_]+;$/) {
                name=$2; sub(/;$/, "", name);
                if (name in expected) {
                    print block;
                    printf "_Static_assert(sizeof(%s) == (TEST_BITS == 32 ? 56 : %d), \"%s layout\");\n", name, expected[name], name;
                    count++;
                }
                capture=0;
            }
        }
        END { if (count != 20) exit 1 }
    ' minix/include/minix/ipc.h
} > "$work/probe.c"
cat <<'C_LAYOUT' > "$work/layout.h"
_Static_assert(sizeof(void *) * 8 == TEST_BITS, "wrong target ABI");
_Static_assert(sizeof(long) * 8 == TEST_BITS, "wrong long width");
#define OFF(type, member, x32, x64) \
    _Static_assert(__builtin_offsetof(type, member) == \
        (TEST_BITS == 32 ? x32 : x64), #type "." #member " offset")
#define WIDTH(type, member) \
    _Static_assert(sizeof(((type *)0)->member) * 8 == TEST_BITS, \
        #type "." #member " native width")
OFF(mess_1, m1ull1, 0, 0);
OFF(mess_1, m1i1, 8, 8);
OFF(mess_1, m1i2, 12, 12);
OFF(mess_1, m1i3, 16, 16);
OFF(mess_1, m1p1, 20, 24);
OFF(mess_1, m1p2, 24, 32);
OFF(mess_1, m1p3, 28, 40);
OFF(mess_1, m1p4, 32, 48);
WIDTH(mess_1, m1p1);
WIDTH(mess_1, m1p2);
WIDTH(mess_1, m1p3);
WIDTH(mess_1, m1p4);
OFF(mess_4, m4ll1, 0, 0);
OFF(mess_4, m4l1, 8, 8);
OFF(mess_4, m4l2, 12, 16);
OFF(mess_4, m4l3, 16, 24);
OFF(mess_4, m4l4, 20, 32);
OFF(mess_4, m4l5, 24, 40);
WIDTH(mess_4, m4l5);
OFF(mess_7, m7i1, 0, 0);
OFF(mess_7, m7i2, 4, 4);
OFF(mess_7, m7i3, 8, 8);
OFF(mess_7, m7i4, 12, 12);
OFF(mess_7, m7i5, 16, 16);
OFF(mess_7, m7p1, 20, 24);
OFF(mess_7, m7p2, 24, 32);
WIDTH(mess_7, m7p1);
WIDTH(mess_7, m7p2);
OFF(mess_10, m10ull1, 0, 0);
OFF(mess_10, m10i1, 8, 8);
OFF(mess_10, m10i2, 12, 12);
OFF(mess_10, m10i3, 16, 16);
OFF(mess_10, m10i4, 20, 20);
OFF(mess_10, m10l1, 24, 24);
OFF(mess_10, m10l2, 28, 32);
OFF(mess_10, m10l3, 32, 40);
WIDTH(mess_10, m10l3);
OFF(mess_vmmcp_reply, addr, 0, 0);
OFF(mess_vmmcp_reply, flags, 4, 8);
WIDTH(mess_vmmcp_reply, addr);
#define FIXED_WIDTH(type, member, bits) \
    _Static_assert(sizeof(((type *)0)->member) * 8 == (bits), \
        #type "." #member " fixed width")
OFF(mess_krn_lsys_schedule, acnt_queue, 0, 0);
FIXED_WIDTH(mess_krn_lsys_schedule, acnt_queue, 64);
OFF(mess_krn_lsys_schedule, acnt_deqs, 8, 8);
WIDTH(mess_krn_lsys_schedule, acnt_deqs);
OFF(mess_krn_lsys_schedule, acnt_ipc_sync, 12, 16);
WIDTH(mess_krn_lsys_schedule, acnt_ipc_sync);
OFF(mess_krn_lsys_schedule, acnt_ipc_async, 16, 24);
WIDTH(mess_krn_lsys_schedule, acnt_ipc_async);
OFF(mess_krn_lsys_schedule, acnt_preempt, 20, 32);
WIDTH(mess_krn_lsys_schedule, acnt_preempt);
OFF(mess_krn_lsys_schedule, acnt_cpu, 24, 40);
FIXED_WIDTH(mess_krn_lsys_schedule, acnt_cpu, 32);
OFF(mess_krn_lsys_schedule, acnt_cpu_load, 28, 44);
FIXED_WIDTH(mess_krn_lsys_schedule, acnt_cpu_load, 32);
OFF(mess_krn_lsys_sys_fork, endpt, 0, 0);
FIXED_WIDTH(mess_krn_lsys_sys_fork, endpt, 32);
OFF(mess_krn_lsys_sys_fork, msgaddr, 4, 8);
WIDTH(mess_krn_lsys_sys_fork, msgaddr);
OFF(mess_krn_lsys_sys_trace, data, 0, 0);
WIDTH(mess_krn_lsys_sys_trace, data);
OFF(mess_krn_lsys_sys_umap, dst_addr, 0, 0);
WIDTH(mess_krn_lsys_sys_umap, dst_addr);
OFF(mess_lbdev_lblockdriver_msg, pos, 0, 0);
FIXED_WIDTH(mess_lbdev_lblockdriver_msg, pos, 64);
OFF(mess_lbdev_lblockdriver_msg, minor, 8, 8);
FIXED_WIDTH(mess_lbdev_lblockdriver_msg, minor, 32);
OFF(mess_lbdev_lblockdriver_msg, id, 12, 12);
FIXED_WIDTH(mess_lbdev_lblockdriver_msg, id, 32);
OFF(mess_lbdev_lblockdriver_msg, access, 16, 16);
FIXED_WIDTH(mess_lbdev_lblockdriver_msg, access, 32);
OFF(mess_lbdev_lblockdriver_msg, count, 20, 20);
FIXED_WIDTH(mess_lbdev_lblockdriver_msg, count, 32);
OFF(mess_lbdev_lblockdriver_msg, grant, 24, 24);
FIXED_WIDTH(mess_lbdev_lblockdriver_msg, grant, 32);
OFF(mess_lbdev_lblockdriver_msg, flags, 28, 28);
FIXED_WIDTH(mess_lbdev_lblockdriver_msg, flags, 32);
OFF(mess_lbdev_lblockdriver_msg, user, 32, 32);
FIXED_WIDTH(mess_lbdev_lblockdriver_msg, user, 32);
OFF(mess_lbdev_lblockdriver_msg, request, 36, 40);
WIDTH(mess_lbdev_lblockdriver_msg, request);
OFF(mess_lc_pm_exec, name, 0, 0);
WIDTH(mess_lc_pm_exec, name);
OFF(mess_lc_pm_exec, namelen, 4, 8);
WIDTH(mess_lc_pm_exec, namelen);
OFF(mess_lc_pm_exec, frame, 8, 16);
WIDTH(mess_lc_pm_exec, frame);
OFF(mess_lc_pm_exec, framelen, 12, 24);
WIDTH(mess_lc_pm_exec, framelen);
OFF(mess_lc_pm_exec, ps_str, 16, 32);
WIDTH(mess_lc_pm_exec, ps_str);
OFF(mess_lc_pm_groups, num, 0, 0);
FIXED_WIDTH(mess_lc_pm_groups, num, 32);
OFF(mess_lc_pm_groups, ptr, 4, 8);
WIDTH(mess_lc_pm_groups, ptr);
OFF(mess_lc_pm_itimer, which, 0, 0);
FIXED_WIDTH(mess_lc_pm_itimer, which, 32);
OFF(mess_lc_pm_itimer, value, 4, 8);
WIDTH(mess_lc_pm_itimer, value);
OFF(mess_lc_pm_itimer, ovalue, 8, 16);
WIDTH(mess_lc_pm_itimer, ovalue);
OFF(mess_lc_pm_mcontext, ctx, 0, 0);
WIDTH(mess_lc_pm_mcontext, ctx);
OFF(mess_lc_pm_ptrace, pid, 0, 0);
FIXED_WIDTH(mess_lc_pm_ptrace, pid, 32);
OFF(mess_lc_pm_ptrace, req, 4, 4);
FIXED_WIDTH(mess_lc_pm_ptrace, req, 32);
OFF(mess_lc_pm_ptrace, addr, 8, 8);
WIDTH(mess_lc_pm_ptrace, addr);
OFF(mess_lc_pm_ptrace, data, 12, 16);
WIDTH(mess_lc_pm_ptrace, data);
OFF(mess_lc_pm_rusage, who, 0, 0);
FIXED_WIDTH(mess_lc_pm_rusage, who, 32);
OFF(mess_lc_pm_rusage, addr, 4, 8);
WIDTH(mess_lc_pm_rusage, addr);
OFF(mess_lc_pm_sig, pid, 0, 0);
FIXED_WIDTH(mess_lc_pm_sig, pid, 32);
OFF(mess_lc_pm_sig, nr, 4, 4);
FIXED_WIDTH(mess_lc_pm_sig, nr, 32);
OFF(mess_lc_pm_sig, act, 8, 8);
WIDTH(mess_lc_pm_sig, act);
OFF(mess_lc_pm_sig, oact, 12, 16);
WIDTH(mess_lc_pm_sig, oact);
OFF(mess_lc_pm_sig, ret, 16, 24);
WIDTH(mess_lc_pm_sig, ret);
C_LAYOUT
printf '#include "layout.h"\n' >> "$work/probe.c"
for bits in 32 64; do
    "${CC:-cc}" -m"$bits" -ffreestanding -Wall -Wextra -Werror -DTEST_BITS="$bits" \
        -c "$work/probe.c" -o "$work/probe$bits.o"
    "${READELF:-readelf}" -h "$work/probe$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
    echo "ELF$bits actual IPC payload data-model assertions passed"
done
# Also compile the complete production i386 header, including every payload
# size assertion and the fixed message header offsets. Use the actual target
# include tree, not the host libc data model.
mkdir "$work/include" "$work/include/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$work/include/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$work/include/i386"
ln -s "$PWD/sys/arch/x86/include" "$work/include/x86"
printf '#include <minix/ipc.h>\n#include "layout.h"\nmessage native_message;\n' > "$work/ipc32.c"
"${CC:-cc}" -m32 -std=gnu99 -ffreestanding -Wall -Wextra -Werror \
    -DTEST_BITS=32 -D__minix -D__NetBSD__ -D_MINIX -I"$work/include" \
    -Iminix/include -Iinclude -Isys -c "$work/ipc32.c" -o "$work/ipc32.o"
"${READELF:-readelf}" -h "$work/ipc32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'Complete i386 IPC header compiled'
echo 'Native build.sh architecture selection and IPC data model checks passed'
