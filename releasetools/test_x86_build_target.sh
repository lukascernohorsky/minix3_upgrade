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
typedef uint32_t u32_t;
typedef __SIZE_TYPE__ size_t;
/* MINIX/NetBSD fixed-width types: sys/sys/ansi.h and machine/ansi.h. */
typedef int64_t off_t;
typedef int64_t time_t;
typedef int32_t pid_t;
typedef uint64_t dev_t;
typedef uint64_t ino_t;
typedef uint32_t uid_t;
typedef uint32_t gid_t;
typedef int32_t devminor_t;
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
            expected["mess_fs_vfs_breadwrite"]=56;
            expected["mess_fs_vfs_getdents"]=56;
            expected["mess_fs_vfs_readwrite"]=56;
            expected["mess_fs_vfs_rdlink"]=56;
            expected["mess_vfs_fs_new_driver"]=56;
            expected["mess_vfs_fs_rdlink"]=56;
            expected["mess_vfs_fs_unlink"]=56;
            expected["mess_vfs_fs_readsuper"]=56;
            expected["mess_vfs_fs_readwrite"]=56;
            expected["mess_vfs_fs_rename"]=56;
            expected["mess_vfs_fs_slink"]=56;
            expected["mess_vfs_lchardriver_readwrite"]=56;
            expected["mess_vfs_lsockdriver_ioctl"]=56;
            expected["mess_vfs_lsockdriver_sendrecv"]=56;
            expected["mess_vfs_lsys_gcov"]=56;
            expected["mess_vmmcp"]=56;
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
        END { if (count != 36) exit 1 }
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
OFF(mess_fs_vfs_breadwrite, seek_pos, 0, 0);
FIXED_WIDTH(mess_fs_vfs_breadwrite, seek_pos, 64);
OFF(mess_fs_vfs_breadwrite, nbytes, 8, 8);
WIDTH(mess_fs_vfs_breadwrite, nbytes);
OFF(mess_fs_vfs_getdents, seek_pos, 0, 0);
FIXED_WIDTH(mess_fs_vfs_getdents, seek_pos, 64);
OFF(mess_fs_vfs_getdents, nbytes, 8, 8);
WIDTH(mess_fs_vfs_getdents, nbytes);
OFF(mess_fs_vfs_readwrite, seek_pos, 0, 0);
FIXED_WIDTH(mess_fs_vfs_readwrite, seek_pos, 64);
OFF(mess_fs_vfs_readwrite, nbytes, 8, 8);
WIDTH(mess_fs_vfs_readwrite, nbytes);
OFF(mess_fs_vfs_rdlink, nbytes, 0, 0);
WIDTH(mess_fs_vfs_rdlink, nbytes);
OFF(mess_vfs_fs_new_driver, device, 0, 0);
FIXED_WIDTH(mess_vfs_fs_new_driver, device, 64);
OFF(mess_vfs_fs_new_driver, grant, 8, 8);
FIXED_WIDTH(mess_vfs_fs_new_driver, grant, 32);
OFF(mess_vfs_fs_new_driver, path_len, 12, 16);
WIDTH(mess_vfs_fs_new_driver, path_len);
OFF(mess_vfs_fs_rdlink, inode, 0, 0);
FIXED_WIDTH(mess_vfs_fs_rdlink, inode, 64);
OFF(mess_vfs_fs_rdlink, grant, 8, 8);
FIXED_WIDTH(mess_vfs_fs_rdlink, grant, 32);
OFF(mess_vfs_fs_rdlink, mem_size, 12, 16);
WIDTH(mess_vfs_fs_rdlink, mem_size);
OFF(mess_vfs_fs_readsuper, device, 0, 0);
FIXED_WIDTH(mess_vfs_fs_readsuper, device, 64);
OFF(mess_vfs_fs_readsuper, flags, 8, 8);
FIXED_WIDTH(mess_vfs_fs_readsuper, flags, 32);
OFF(mess_vfs_fs_readsuper, path_len, 12, 16);
WIDTH(mess_vfs_fs_readsuper, path_len);
OFF(mess_vfs_fs_readsuper, grant, 16, 24);
FIXED_WIDTH(mess_vfs_fs_readsuper, grant, 32);
OFF(mess_vfs_fs_readwrite, inode, 0, 0);
FIXED_WIDTH(mess_vfs_fs_readwrite, inode, 64);
OFF(mess_vfs_fs_readwrite, seek_pos, 8, 8);
FIXED_WIDTH(mess_vfs_fs_readwrite, seek_pos, 64);
OFF(mess_vfs_fs_readwrite, grant, 16, 16);
FIXED_WIDTH(mess_vfs_fs_readwrite, grant, 32);
OFF(mess_vfs_fs_readwrite, nbytes, 20, 24);
WIDTH(mess_vfs_fs_readwrite, nbytes);
OFF(mess_vfs_fs_rename, dir_old, 0, 0);
FIXED_WIDTH(mess_vfs_fs_rename, dir_old, 64);
OFF(mess_vfs_fs_rename, dir_new, 8, 8);
FIXED_WIDTH(mess_vfs_fs_rename, dir_new, 64);
OFF(mess_vfs_fs_rename, len_old, 16, 16);
WIDTH(mess_vfs_fs_rename, len_old);
OFF(mess_vfs_fs_rename, len_new, 20, 24);
WIDTH(mess_vfs_fs_rename, len_new);
OFF(mess_vfs_fs_rename, grant_old, 24, 32);
FIXED_WIDTH(mess_vfs_fs_rename, grant_old, 32);
OFF(mess_vfs_fs_rename, grant_new, 28, 36);
FIXED_WIDTH(mess_vfs_fs_rename, grant_new, 32);
OFF(mess_vfs_fs_slink, inode, 0, 0);
FIXED_WIDTH(mess_vfs_fs_slink, inode, 64);
OFF(mess_vfs_fs_slink, path_len, 8, 8);
WIDTH(mess_vfs_fs_slink, path_len);
OFF(mess_vfs_fs_slink, mem_size, 12, 16);
WIDTH(mess_vfs_fs_slink, mem_size);
OFF(mess_vfs_fs_slink, grant_path, 16, 24);
FIXED_WIDTH(mess_vfs_fs_slink, grant_path, 32);
OFF(mess_vfs_fs_slink, grant_target, 20, 28);
FIXED_WIDTH(mess_vfs_fs_slink, grant_target, 32);
OFF(mess_vfs_fs_slink, uid, 24, 32);
FIXED_WIDTH(mess_vfs_fs_slink, uid, 32);
OFF(mess_vfs_fs_slink, gid, 28, 36);
FIXED_WIDTH(mess_vfs_fs_slink, gid, 32);
OFF(mess_vfs_fs_unlink, inode, 0, 0);
FIXED_WIDTH(mess_vfs_fs_unlink, inode, 64);
OFF(mess_vfs_fs_unlink, grant, 8, 8);
FIXED_WIDTH(mess_vfs_fs_unlink, grant, 32);
OFF(mess_vfs_fs_unlink, path_len, 12, 16);
WIDTH(mess_vfs_fs_unlink, path_len);
OFF(mess_vfs_lchardriver_readwrite, pos, 0, 0);
FIXED_WIDTH(mess_vfs_lchardriver_readwrite, pos, 64);
OFF(mess_vfs_lchardriver_readwrite, grant, 8, 8);
FIXED_WIDTH(mess_vfs_lchardriver_readwrite, grant, 32);
OFF(mess_vfs_lchardriver_readwrite, count, 12, 16);
WIDTH(mess_vfs_lchardriver_readwrite, count);
OFF(mess_vfs_lchardriver_readwrite, request, 16, 24);
WIDTH(mess_vfs_lchardriver_readwrite, request);
OFF(mess_vfs_lchardriver_readwrite, flags, 20, 32);
FIXED_WIDTH(mess_vfs_lchardriver_readwrite, flags, 32);
OFF(mess_vfs_lchardriver_readwrite, id, 24, 36);
FIXED_WIDTH(mess_vfs_lchardriver_readwrite, id, 32);
OFF(mess_vfs_lchardriver_readwrite, user, 28, 40);
FIXED_WIDTH(mess_vfs_lchardriver_readwrite, user, 32);
OFF(mess_vfs_lchardriver_readwrite, minor, 32, 44);
FIXED_WIDTH(mess_vfs_lchardriver_readwrite, minor, 32);
OFF(mess_vfs_lsockdriver_ioctl, req_id, 0, 0);
FIXED_WIDTH(mess_vfs_lsockdriver_ioctl, req_id, 32);
OFF(mess_vfs_lsockdriver_ioctl, sock_id, 4, 4);
FIXED_WIDTH(mess_vfs_lsockdriver_ioctl, sock_id, 32);
OFF(mess_vfs_lsockdriver_ioctl, request, 8, 8);
WIDTH(mess_vfs_lsockdriver_ioctl, request);
OFF(mess_vfs_lsockdriver_ioctl, grant, 12, 16);
FIXED_WIDTH(mess_vfs_lsockdriver_ioctl, grant, 32);
OFF(mess_vfs_lsockdriver_ioctl, user_endpt, 16, 20);
FIXED_WIDTH(mess_vfs_lsockdriver_ioctl, user_endpt, 32);
OFF(mess_vfs_lsockdriver_ioctl, sflags, 20, 24);
FIXED_WIDTH(mess_vfs_lsockdriver_ioctl, sflags, 32);
OFF(mess_vfs_lsockdriver_sendrecv, req_id, 0, 0);
FIXED_WIDTH(mess_vfs_lsockdriver_sendrecv, req_id, 32);
OFF(mess_vfs_lsockdriver_sendrecv, sock_id, 4, 4);
FIXED_WIDTH(mess_vfs_lsockdriver_sendrecv, sock_id, 32);
OFF(mess_vfs_lsockdriver_sendrecv, data_grant, 8, 8);
FIXED_WIDTH(mess_vfs_lsockdriver_sendrecv, data_grant, 32);
OFF(mess_vfs_lsockdriver_sendrecv, data_len, 12, 16);
WIDTH(mess_vfs_lsockdriver_sendrecv, data_len);
OFF(mess_vfs_lsockdriver_sendrecv, ctl_grant, 16, 24);
FIXED_WIDTH(mess_vfs_lsockdriver_sendrecv, ctl_grant, 32);
OFF(mess_vfs_lsockdriver_sendrecv, ctl_len, 20, 28);
FIXED_WIDTH(mess_vfs_lsockdriver_sendrecv, ctl_len, 32);
OFF(mess_vfs_lsockdriver_sendrecv, addr_grant, 24, 32);
FIXED_WIDTH(mess_vfs_lsockdriver_sendrecv, addr_grant, 32);
OFF(mess_vfs_lsockdriver_sendrecv, addr_len, 28, 36);
FIXED_WIDTH(mess_vfs_lsockdriver_sendrecv, addr_len, 32);
OFF(mess_vfs_lsockdriver_sendrecv, user_endpt, 32, 40);
FIXED_WIDTH(mess_vfs_lsockdriver_sendrecv, user_endpt, 32);
OFF(mess_vfs_lsockdriver_sendrecv, flags, 36, 44);
FIXED_WIDTH(mess_vfs_lsockdriver_sendrecv, flags, 32);
OFF(mess_vfs_lsys_gcov, grant, 0, 0);
FIXED_WIDTH(mess_vfs_lsys_gcov, grant, 32);
OFF(mess_vfs_lsys_gcov, size, 4, 8);
WIDTH(mess_vfs_lsys_gcov, size);
OFF(mess_vmmcp, dev, 0, 0);
FIXED_WIDTH(mess_vmmcp, dev, 64);
OFF(mess_vmmcp, dev_offset, 8, 8);
FIXED_WIDTH(mess_vmmcp, dev_offset, 64);
OFF(mess_vmmcp, ino_offset, 16, 16);
FIXED_WIDTH(mess_vmmcp, ino_offset, 64);
OFF(mess_vmmcp, ino, 24, 24);
FIXED_WIDTH(mess_vmmcp, ino, 64);
OFF(mess_vmmcp, block, 32, 32);
WIDTH(mess_vmmcp, block);
OFF(mess_vmmcp, flags_ptr, 36, 40);
WIDTH(mess_vmmcp, flags_ptr);
OFF(mess_vmmcp, pages, 40, 48);
FIXED_WIDTH(mess_vmmcp, pages, 8);
OFF(mess_vmmcp, flags, 41, 49);
FIXED_WIDTH(mess_vmmcp, flags, 8);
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
# Compile the production consumers of the newly ported VFS/VM payloads
# with the existing i386 ABI. Mirror the installed NetBSD header aliases.
for name in fcntl poll stdarg stdbool stdint syslog termios rmd160 sha1 sha2 md4 md5; do
    ln -sf "$PWD/sys/sys/$name.h" "$work/include/$name.h"
done
ln -sf "$PWD/sys/sys/exec_elf.h" "$work/include/elf.h"
for src in minix/lib/libfsdriver/call.c minix/servers/vfs/request.c \
    minix/lib/libchardriver/chardriver.c minix/lib/libsockdriver/sockdriver.c \
    minix/lib/libsys/gcov.c minix/lib/libsys/vm_cache.c \
    minix/servers/vfs/cdev.c minix/servers/vfs/gcov.c \
    minix/servers/vfs/sdev.c minix/servers/vm/mem_cache.c; do
    set --
    case "$src" in minix/lib/libsys/*) set -- -D_SYSTEM ;; esac
    case "$src" in */gcov.c) set -- "$@" -DUSE_COVERAGE ;; esac
    "${CC:-cc}" -m32 -std=gnu99 -ffreestanding -fsyntax-only -Werror \
        -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 "$@" \
        -isystem "$work/include" -isystem minix/include -isystem include \
        -isystem sys -isystem common/include -Iminix -Iminix/servers/vm \
        -Iminix/servers/vm/arch/i386 "$src"
    echo "i386 IPC consumer compiled: $src"
done
echo 'Native build.sh architecture selection and IPC data model checks passed'
