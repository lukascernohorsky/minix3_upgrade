#!/bin/sh
# Native build.sh architecture check plus real C data-model evidence.
# No target toolchain or full release is built; no Python or multilib runtime.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

TMPDIR="$work/does-not-exist" sh build.sh -m i386 -a i386 target-check > "$work/i386.log"
grep -q 'MINIX target: i386 / i386' "$work/i386.log"
TMPDIR="$work/does-not-exist" sh build.sh -m i386 target-check > "$work/default.log"
grep -q 'MINIX target: i386 / i386' "$work/default.log"
TMPDIR="$work/does-not-exist" sh build.sh -m amd64 -a x86_64 list-arch > "$work/architectures"
grep -Eq 'MACHINE=amd64[[:space:]]+MACHINE_ARCH=x86_64' "$work/architectures"
test ! -e "$work/does-not-exist"

# The amd64 name is inherited from NetBSD, not proof of a completed port.
# An unqualified target must never start bootstrap or silently run i386.
reject64()
{
    if TMPDIR="$work/does-not-exist" sh build.sh -m amd64 -a x86_64 -U \
        -O "$work/obj.amd64" -D "$work/destdir.amd64" \
        -T "$work/tools.amd64" -R "$work/release.amd64" \
        "$@" > "$work/amd64.log" 2>&1; then
        echo 'unqualified 64-bit target was accepted' >&2
        exit 1
    fi
    grep -q 'Native x86-64 MINIX port is not qualified' "$work/amd64.log"
    for path in minix/kernel/arch/x86_64/Makefile.inc minix/kernel/arch/x86_64/kernel.lds \
        minix/servers/vm/arch/x86_64/Makefile.inc minix/servers/vm/arch/x86_64/pagetable.h \
        minix/servers/vm/arch/x86_64/pagetable.c minix/servers/vm/arch/x86_64/pt_storage.h \
        minix/include/arch/x86_64/include/vm.h \
        minix/include/arch/x86_64/include/elf.h minix/include/arch/x86_64/include/memory.h \
        minix/include/arch/x86_64/include/ipcconst.h minix/lib/libc/arch/x86_64/sys/Makefile.inc \
        minix/lib/libminc/arch/x86_64/Makefile.libc.inc; do
        if [ ! -e "$path" ]; then grep -Fxq "Missing: $path" "$work/amd64.log"; fi
    done
    test ! -e "$work/does-not-exist"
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

mkdir "$work/include" "$work/include/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$work/include/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$work/include/i386"
ln -s "$PWD/sys/arch/x86/include" "$work/include/x86"
ln -s "$PWD/minix/include/minix/ipc_abi/legacy/minix" "$work/include/minix"
mkdir "$work/include64" "$work/include64/machine"
for dir in sys/arch/amd64/include minix/include/arch/x86_64/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$work/include64/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/x86/include" "$work/include64/x86"
ln -s "$PWD/minix/include/minix/ipc_abi/amd64-56/minix" "$work/include64/minix"

# Pull actual payload structs from production IPC headers. C assertions
# compile under both data models, without replacing them with mock layouts.
# Future LP64 port changes must update this evidence deliberately.
{
    printf '#include <minix/ipc_wire.h>\n'
    grep '^#define M_PATH_STRING_MAX' minix/include/minix/ipc_path.h
    sed -n '/^#define CTL_SHORTNAME/,/^#endif/p' minix/include/minix/ipc.h
    printf '#include <sys/types.h>\n#include <sys/stdint.h>\n'
    printf '#include <minix/type.h>\n#include <minix/const.h>\n'
    printf '#include <minix/ipc_payload.h>\n_Static_assert(sizeof(mess_u64) == 56, "mess_u64 actual layout");\n'
    printf '#include <minix/ipc_path.h>\n_Static_assert(sizeof(mess_lc_vfs_path) == 56, "mess_lc_vfs_path actual layout");\n'
    printf '#include <minix/ipc_mount.h>\n_Static_assert(sizeof(mess_lc_vfs_mount) == 56, "mess_lc_vfs_mount actual layout");\n'
    awk '
        BEGIN {
            expected["mess_1"]=56;
            expected["mess_2"]=56;
            expected["mess_3"]=56; expected["mess_4"]=56;
            expected["mess_7"]=56; expected["mess_9"]=56;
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
            expected["mess_lc_vfs_chown"]=56;
            expected["mess_lc_vfs_creat"]=56;
            expected["mess_lc_vfs_fcntl"]=56;
            expected["mess_lc_vfs_fstat"]=56;
            expected["mess_lc_vfs_gcov"]=56;
            expected["mess_lc_vfs_getvfsstat"]=56;
            expected["mess_lc_vfs_ioctl"]=56;
            expected["mess_lc_vfs_link"]=56;
            expected["mess_lc_vfs_mknod"]=56;
            expected["mess_lc_vfs_readlink"]=56;
            expected["mess_lc_vfs_readwrite"]=56;
            expected["mess_lc_vfs_stat"]=56;
            expected["mess_lc_vfs_statvfs1"]=56;
            expected["mess_lc_vfs_truncate"]=56;
            expected["mess_lc_vfs_umount"]=56;
            expected["mess_lc_vfs_select"]=56;
            expected["mess_lc_vfs_sendrecv"]=56;
            expected["mess_lc_vfs_sockaddr"]=56;
            expected["mess_lc_vfs_sockmsg"]=56;
            expected["mess_lc_vfs_sockopt"]=56;
            expected["mess_lc_pm_sysuname"]=56;
            expected["mess_lc_pm_time"]=56;
            expected["mess_lc_pm_wait4"]=56;
            expected["mess_lc_readclock_rtcdev"]=56;
            expected["mess_lc_svrctl"]=56;
            expected["mess_lc_ipc_semctl"]=56;
            expected["mess_lc_ipc_semget"]=56;
            expected["mess_lc_ipc_semop"]=56;
            expected["mess_lc_ipc_shmat"]=56;
            expected["mess_lc_ipc_shmctl"]=56;
            expected["mess_lc_ipc_shmdt"]=56;
            expected["mess_lc_ipc_shmget"]=56;
            expected["mess_lc_vm_brk"]=56;
            expected["mess_lc_vm_shm_unmap"]=56;
            expected["mess_lsys_getsysinfo"]=56;
            expected["mess_lsys_krn_sys_settime"]=56;
            expected["mess_lsys_mib_reply"]=56;
            expected["mess_lsys_vm_rusage"]=56;
            expected["mess_mib_lc_sysctl"]=56;
            expected["mess_mib_lsys_info"]=56;
            expected["mess_pm_lc_time"]=56;
            expected["mess_vfs_utimens"]=56;
            expected["mess_lc_pm_sprof"]=56;
            expected["mess_lsys_krn_sys_sprof"]=56;
            expected["mess_lsys_pm_getepinfo"]=56;
            expected["mess_lsys_vfs_socketpath"]=56;
            expected["mess_lsys_vm_getref"]=56;
            expected["mess_lsys_vm_info"]=56;
            expected["mess_mmap"]=56;
            expected["mess_vfs_fs_breadwrite"]=56;
            expected["mess_vfs_fs_create"]=56;
            expected["mess_vfs_fs_getdents"]=56;
            expected["mess_vfs_fs_link"]=56;
            expected["mess_vfs_fs_mkdir"]=56;
            expected["mess_vfs_fs_mknod"]=56;
            expected["mess_lc_vm_getphys"]=56;
            expected["mess_lsys_kern_safecopy"]=56;
            expected["mess_lsys_kern_vsafecopy"]=56;
            expected["mess_lsys_krn_sys_copy"]=56;
            expected["mess_lsys_krn_sys_memset"]=56;
            expected["mess_lsys_krn_sys_umap"]=56;
            expected["mess_lsys_krn_sys_vumap"]=56;
            expected["mess_lsys_vm_map_phys"]=56;
            expected["mess_lsys_vm_unmap_phys"]=56;
            expected["mess_lsys_vm_vmremap"]=56;
            expected["mess_lc_pm_sigset"]=56;
            expected["mess_lexec_pm_exec_new"]=56;
            expected["mess_lsys_krn_sys_getmcontext"]=56;
            expected["mess_lsys_krn_sys_setmcontext"]=56;
            expected["mess_lsys_krn_sys_statectl"]=56;
            expected["mess_rs_init"]=56;
            expected["mess_rs_pm_exec_restart"]=56;
            expected["mess_rs_req"]=56;
            expected["mess_sigcalls"]=56;
            expected["mess_lsys_krn_readbios"]=56;
            expected["mess_lsys_krn_sys_diagctl"]=56;
            expected["mess_lsys_krn_sys_getinfo"]=56;
            expected["mess_pci_lsys_busc_get_bar"]=56;
            expected["mess_lsys_krn_sys_sdevio"]=56;
            expected["mess_lsys_krn_sys_vdevio"]=56;
            expected["mess_lsys_krn_sys_exec"]=56;
            expected["mess_mib_lsys_call"]=56;
            expected["mess_lsys_vfs_mapdriver"]=56;
            expected["mess_vfs_fs_lookup"]=56;
            expected["mess_lc_mib_sysctl"]=56;
            expected["mess_lsys_fi_ctl"]=56;
            expected["mess_lsys_krn_sys_privctl"]=56;
            expected["mess_lsys_krn_sys_setgrant"]=56;
            expected["mess_lsys_krn_sys_trace"]=56;
            expected["mess_pm_lc_ptrace"]=56;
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
        END { if (count != 126) exit 1 }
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
OFF(mess_lc_vfs_chown, name, 0, 0);
WIDTH(mess_lc_vfs_chown, name);
OFF(mess_lc_vfs_chown, len, 4, 8);
WIDTH(mess_lc_vfs_chown, len);
OFF(mess_lc_vfs_chown, fd, 8, 16);
FIXED_WIDTH(mess_lc_vfs_chown, fd, 32);
OFF(mess_lc_vfs_chown, owner, 12, 20);
FIXED_WIDTH(mess_lc_vfs_chown, owner, 32);
OFF(mess_lc_vfs_chown, group, 16, 24);
FIXED_WIDTH(mess_lc_vfs_chown, group, 32);
OFF(mess_lc_vfs_creat, name, 0, 0);
WIDTH(mess_lc_vfs_creat, name);
OFF(mess_lc_vfs_creat, len, 4, 8);
WIDTH(mess_lc_vfs_creat, len);
OFF(mess_lc_vfs_creat, flags, 8, 16);
FIXED_WIDTH(mess_lc_vfs_creat, flags, 32);
OFF(mess_lc_vfs_creat, mode, 12, 20);
FIXED_WIDTH(mess_lc_vfs_creat, mode, 32);
OFF(mess_lc_vfs_fcntl, fd, 0, 0);
FIXED_WIDTH(mess_lc_vfs_fcntl, fd, 32);
OFF(mess_lc_vfs_fcntl, cmd, 4, 4);
FIXED_WIDTH(mess_lc_vfs_fcntl, cmd, 32);
OFF(mess_lc_vfs_fcntl, arg_int, 8, 8);
FIXED_WIDTH(mess_lc_vfs_fcntl, arg_int, 32);
OFF(mess_lc_vfs_fcntl, arg_ptr, 12, 16);
WIDTH(mess_lc_vfs_fcntl, arg_ptr);
OFF(mess_lc_vfs_fstat, fd, 0, 0);
FIXED_WIDTH(mess_lc_vfs_fstat, fd, 32);
OFF(mess_lc_vfs_fstat, buf, 4, 8);
WIDTH(mess_lc_vfs_fstat, buf);
OFF(mess_lc_vfs_gcov, labellen, 0, 0);
WIDTH(mess_lc_vfs_gcov, labellen);
OFF(mess_lc_vfs_gcov, buflen, 4, 8);
WIDTH(mess_lc_vfs_gcov, buflen);
OFF(mess_lc_vfs_gcov, label, 8, 16);
WIDTH(mess_lc_vfs_gcov, label);
OFF(mess_lc_vfs_gcov, buf, 12, 24);
WIDTH(mess_lc_vfs_gcov, buf);
OFF(mess_lc_vfs_getvfsstat, flags, 0, 0);
FIXED_WIDTH(mess_lc_vfs_getvfsstat, flags, 32);
OFF(mess_lc_vfs_getvfsstat, len, 4, 8);
WIDTH(mess_lc_vfs_getvfsstat, len);
OFF(mess_lc_vfs_getvfsstat, buf, 8, 16);
WIDTH(mess_lc_vfs_getvfsstat, buf);
OFF(mess_lc_vfs_ioctl, fd, 0, 0);
FIXED_WIDTH(mess_lc_vfs_ioctl, fd, 32);
OFF(mess_lc_vfs_ioctl, req, 4, 8);
WIDTH(mess_lc_vfs_ioctl, req);
OFF(mess_lc_vfs_ioctl, arg, 8, 16);
WIDTH(mess_lc_vfs_ioctl, arg);
OFF(mess_lc_vfs_link, name1, 0, 0);
WIDTH(mess_lc_vfs_link, name1);
OFF(mess_lc_vfs_link, name2, 4, 8);
WIDTH(mess_lc_vfs_link, name2);
OFF(mess_lc_vfs_link, len1, 8, 16);
WIDTH(mess_lc_vfs_link, len1);
OFF(mess_lc_vfs_link, len2, 12, 24);
WIDTH(mess_lc_vfs_link, len2);
OFF(mess_lc_vfs_mknod, device, 0, 0);
FIXED_WIDTH(mess_lc_vfs_mknod, device, 64);
OFF(mess_lc_vfs_mknod, name, 8, 8);
WIDTH(mess_lc_vfs_mknod, name);
OFF(mess_lc_vfs_mknod, len, 12, 16);
WIDTH(mess_lc_vfs_mknod, len);
OFF(mess_lc_vfs_mknod, mode, 16, 24);
FIXED_WIDTH(mess_lc_vfs_mknod, mode, 32);
OFF(mess_lc_vfs_readlink, name, 0, 0);
WIDTH(mess_lc_vfs_readlink, name);
OFF(mess_lc_vfs_readlink, namelen, 4, 8);
WIDTH(mess_lc_vfs_readlink, namelen);
OFF(mess_lc_vfs_readlink, buf, 8, 16);
WIDTH(mess_lc_vfs_readlink, buf);
OFF(mess_lc_vfs_readlink, bufsize, 12, 24);
WIDTH(mess_lc_vfs_readlink, bufsize);
OFF(mess_lc_vfs_readwrite, fd, 0, 0);
FIXED_WIDTH(mess_lc_vfs_readwrite, fd, 32);
OFF(mess_lc_vfs_readwrite, buf, 4, 8);
WIDTH(mess_lc_vfs_readwrite, buf);
OFF(mess_lc_vfs_readwrite, len, 8, 16);
WIDTH(mess_lc_vfs_readwrite, len);
OFF(mess_lc_vfs_readwrite, cum_io, 12, 24);
WIDTH(mess_lc_vfs_readwrite, cum_io);
OFF(mess_lc_vfs_stat, len, 0, 0);
WIDTH(mess_lc_vfs_stat, len);
OFF(mess_lc_vfs_stat, name, 4, 8);
WIDTH(mess_lc_vfs_stat, name);
OFF(mess_lc_vfs_stat, buf, 8, 16);
WIDTH(mess_lc_vfs_stat, buf);
OFF(mess_lc_vfs_statvfs1, fd, 0, 0);
FIXED_WIDTH(mess_lc_vfs_statvfs1, fd, 32);
OFF(mess_lc_vfs_statvfs1, flags, 4, 4);
FIXED_WIDTH(mess_lc_vfs_statvfs1, flags, 32);
OFF(mess_lc_vfs_statvfs1, len, 8, 8);
WIDTH(mess_lc_vfs_statvfs1, len);
OFF(mess_lc_vfs_statvfs1, name, 12, 16);
WIDTH(mess_lc_vfs_statvfs1, name);
OFF(mess_lc_vfs_statvfs1, buf, 16, 24);
WIDTH(mess_lc_vfs_statvfs1, buf);
OFF(mess_lc_vfs_truncate, offset, 0, 0);
FIXED_WIDTH(mess_lc_vfs_truncate, offset, 64);
OFF(mess_lc_vfs_truncate, fd, 8, 8);
FIXED_WIDTH(mess_lc_vfs_truncate, fd, 32);
OFF(mess_lc_vfs_truncate, name, 12, 16);
WIDTH(mess_lc_vfs_truncate, name);
OFF(mess_lc_vfs_truncate, len, 16, 24);
WIDTH(mess_lc_vfs_truncate, len);
OFF(mess_lc_vfs_umount, name, 0, 0);
WIDTH(mess_lc_vfs_umount, name);
OFF(mess_lc_vfs_umount, namelen, 4, 8);
WIDTH(mess_lc_vfs_umount, namelen);
OFF(mess_lc_vfs_umount, label, 8, 16);
WIDTH(mess_lc_vfs_umount, label);
OFF(mess_lc_vfs_umount, labellen, 12, 24);
WIDTH(mess_lc_vfs_umount, labellen);
OFF(mess_lc_vfs_select, nfds, 0, 0);
FIXED_WIDTH(mess_lc_vfs_select, nfds, 32);
OFF(mess_lc_vfs_select, readfds, 4, 8);
WIDTH(mess_lc_vfs_select, readfds);
OFF(mess_lc_vfs_select, writefds, 8, 16);
WIDTH(mess_lc_vfs_select, writefds);
OFF(mess_lc_vfs_select, errorfds, 12, 24);
WIDTH(mess_lc_vfs_select, errorfds);
OFF(mess_lc_vfs_select, timeout, 16, 32);
WIDTH(mess_lc_vfs_select, timeout);
OFF(mess_lc_vfs_sendrecv, fd, 0, 0);
FIXED_WIDTH(mess_lc_vfs_sendrecv, fd, 32);
OFF(mess_lc_vfs_sendrecv, buf, 4, 8);
WIDTH(mess_lc_vfs_sendrecv, buf);
OFF(mess_lc_vfs_sendrecv, len, 8, 16);
WIDTH(mess_lc_vfs_sendrecv, len);
OFF(mess_lc_vfs_sendrecv, flags, 12, 24);
FIXED_WIDTH(mess_lc_vfs_sendrecv, flags, 32);
OFF(mess_lc_vfs_sendrecv, addr, 16, 32);
WIDTH(mess_lc_vfs_sendrecv, addr);
OFF(mess_lc_vfs_sendrecv, addr_len, 20, 40);
FIXED_WIDTH(mess_lc_vfs_sendrecv, addr_len, 32);
OFF(mess_lc_vfs_sockaddr, fd, 0, 0);
FIXED_WIDTH(mess_lc_vfs_sockaddr, fd, 32);
OFF(mess_lc_vfs_sockaddr, addr, 4, 8);
WIDTH(mess_lc_vfs_sockaddr, addr);
OFF(mess_lc_vfs_sockaddr, addr_len, 8, 16);
FIXED_WIDTH(mess_lc_vfs_sockaddr, addr_len, 32);
OFF(mess_lc_vfs_sockmsg, fd, 0, 0);
FIXED_WIDTH(mess_lc_vfs_sockmsg, fd, 32);
OFF(mess_lc_vfs_sockmsg, msgbuf, 4, 8);
WIDTH(mess_lc_vfs_sockmsg, msgbuf);
OFF(mess_lc_vfs_sockmsg, flags, 8, 16);
FIXED_WIDTH(mess_lc_vfs_sockmsg, flags, 32);
OFF(mess_lc_vfs_sockopt, fd, 0, 0);
FIXED_WIDTH(mess_lc_vfs_sockopt, fd, 32);
OFF(mess_lc_vfs_sockopt, level, 4, 4);
FIXED_WIDTH(mess_lc_vfs_sockopt, level, 32);
OFF(mess_lc_vfs_sockopt, name, 8, 8);
FIXED_WIDTH(mess_lc_vfs_sockopt, name, 32);
OFF(mess_lc_vfs_sockopt, buf, 12, 16);
WIDTH(mess_lc_vfs_sockopt, buf);
OFF(mess_lc_vfs_sockopt, len, 16, 24);
FIXED_WIDTH(mess_lc_vfs_sockopt, len, 32);
OFF(mess_lc_pm_sysuname, req, 0, 0);
FIXED_WIDTH(mess_lc_pm_sysuname, req, 32);
OFF(mess_lc_pm_sysuname, field, 4, 4);
FIXED_WIDTH(mess_lc_pm_sysuname, field, 32);
OFF(mess_lc_pm_sysuname, len, 8, 8);
WIDTH(mess_lc_pm_sysuname, len);
OFF(mess_lc_pm_sysuname, value, 12, 16);
WIDTH(mess_lc_pm_sysuname, value);
OFF(mess_lc_pm_time, sec, 0, 0);
FIXED_WIDTH(mess_lc_pm_time, sec, 64);
OFF(mess_lc_pm_time, clk_id, 8, 8);
FIXED_WIDTH(mess_lc_pm_time, clk_id, 32);
OFF(mess_lc_pm_time, now, 12, 12);
FIXED_WIDTH(mess_lc_pm_time, now, 32);
OFF(mess_lc_pm_time, nsec, 16, 16);
WIDTH(mess_lc_pm_time, nsec);
OFF(mess_lc_pm_wait4, pid, 0, 0);
FIXED_WIDTH(mess_lc_pm_wait4, pid, 32);
OFF(mess_lc_pm_wait4, options, 4, 4);
FIXED_WIDTH(mess_lc_pm_wait4, options, 32);
OFF(mess_lc_pm_wait4, addr, 8, 8);
WIDTH(mess_lc_pm_wait4, addr);
OFF(mess_lc_readclock_rtcdev, grant, 0, 0);
FIXED_WIDTH(mess_lc_readclock_rtcdev, grant, 32);
OFF(mess_lc_readclock_rtcdev, tm, 4, 8);
WIDTH(mess_lc_readclock_rtcdev, tm);
OFF(mess_lc_readclock_rtcdev, flags, 8, 16);
FIXED_WIDTH(mess_lc_readclock_rtcdev, flags, 32);
OFF(mess_lc_svrctl, request, 0, 0);
WIDTH(mess_lc_svrctl, request);
OFF(mess_lc_svrctl, arg, 4, 8);
WIDTH(mess_lc_svrctl, arg);
OFF(mess_lc_ipc_semctl, id, 0, 0);
FIXED_WIDTH(mess_lc_ipc_semctl, id, 32);
OFF(mess_lc_ipc_semctl, num, 4, 4);
FIXED_WIDTH(mess_lc_ipc_semctl, num, 32);
OFF(mess_lc_ipc_semctl, cmd, 8, 8);
FIXED_WIDTH(mess_lc_ipc_semctl, cmd, 32);
OFF(mess_lc_ipc_semctl, opt, 12, 16);
WIDTH(mess_lc_ipc_semctl, opt);
OFF(mess_lc_ipc_semctl, ret, 16, 24);
FIXED_WIDTH(mess_lc_ipc_semctl, ret, 32);
OFF(mess_lc_ipc_semget, key, 0, 0);
WIDTH(mess_lc_ipc_semget, key);
OFF(mess_lc_ipc_semget, nr, 4, 8);
FIXED_WIDTH(mess_lc_ipc_semget, nr, 32);
OFF(mess_lc_ipc_semget, flag, 8, 12);
FIXED_WIDTH(mess_lc_ipc_semget, flag, 32);
OFF(mess_lc_ipc_semget, retid, 12, 16);
FIXED_WIDTH(mess_lc_ipc_semget, retid, 32);
OFF(mess_lc_ipc_semop, id, 0, 0);
FIXED_WIDTH(mess_lc_ipc_semop, id, 32);
OFF(mess_lc_ipc_semop, ops, 4, 8);
WIDTH(mess_lc_ipc_semop, ops);
OFF(mess_lc_ipc_semop, size, 8, 16);
FIXED_WIDTH(mess_lc_ipc_semop, size, 32);
OFF(mess_lc_ipc_shmat, id, 0, 0);
FIXED_WIDTH(mess_lc_ipc_shmat, id, 32);
OFF(mess_lc_ipc_shmat, addr, 4, 8);
WIDTH(mess_lc_ipc_shmat, addr);
OFF(mess_lc_ipc_shmat, flag, 8, 16);
FIXED_WIDTH(mess_lc_ipc_shmat, flag, 32);
OFF(mess_lc_ipc_shmat, retaddr, 12, 24);
WIDTH(mess_lc_ipc_shmat, retaddr);
OFF(mess_lc_ipc_shmctl, id, 0, 0);
FIXED_WIDTH(mess_lc_ipc_shmctl, id, 32);
OFF(mess_lc_ipc_shmctl, cmd, 4, 4);
FIXED_WIDTH(mess_lc_ipc_shmctl, cmd, 32);
OFF(mess_lc_ipc_shmctl, buf, 8, 8);
WIDTH(mess_lc_ipc_shmctl, buf);
OFF(mess_lc_ipc_shmctl, ret, 12, 16);
FIXED_WIDTH(mess_lc_ipc_shmctl, ret, 32);
OFF(mess_lc_ipc_shmdt, addr, 0, 0);
WIDTH(mess_lc_ipc_shmdt, addr);
OFF(mess_lc_ipc_shmget, key, 0, 0);
WIDTH(mess_lc_ipc_shmget, key);
OFF(mess_lc_ipc_shmget, size, 4, 8);
WIDTH(mess_lc_ipc_shmget, size);
OFF(mess_lc_ipc_shmget, flag, 8, 16);
FIXED_WIDTH(mess_lc_ipc_shmget, flag, 32);
OFF(mess_lc_ipc_shmget, retid, 12, 20);
FIXED_WIDTH(mess_lc_ipc_shmget, retid, 32);
OFF(mess_lc_vm_brk, addr, 0, 0);
WIDTH(mess_lc_vm_brk, addr);
OFF(mess_lc_vm_shm_unmap, forwhom, 0, 0);
FIXED_WIDTH(mess_lc_vm_shm_unmap, forwhom, 32);
OFF(mess_lc_vm_shm_unmap, addr, 4, 8);
WIDTH(mess_lc_vm_shm_unmap, addr);
OFF(mess_lsys_getsysinfo, what, 0, 0);
FIXED_WIDTH(mess_lsys_getsysinfo, what, 32);
OFF(mess_lsys_getsysinfo, where, 4, 8);
WIDTH(mess_lsys_getsysinfo, where);
OFF(mess_lsys_getsysinfo, size, 8, 16);
WIDTH(mess_lsys_getsysinfo, size);
OFF(mess_lsys_krn_sys_settime, sec, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_settime, sec, 64);
OFF(mess_lsys_krn_sys_settime, nsec, 8, 8);
WIDTH(mess_lsys_krn_sys_settime, nsec);
OFF(mess_lsys_krn_sys_settime, now, 12, 16);
FIXED_WIDTH(mess_lsys_krn_sys_settime, now, 32);
OFF(mess_lsys_krn_sys_settime, clock_id, 16, 20);
FIXED_WIDTH(mess_lsys_krn_sys_settime, clock_id, 32);
OFF(mess_lsys_mib_reply, req_id, 0, 0);
FIXED_WIDTH(mess_lsys_mib_reply, req_id, 32);
OFF(mess_lsys_mib_reply, status, 4, 8);
WIDTH(mess_lsys_mib_reply, status);
OFF(mess_lsys_vm_rusage, endpt, 0, 0);
FIXED_WIDTH(mess_lsys_vm_rusage, endpt, 32);
OFF(mess_lsys_vm_rusage, addr, 4, 8);
WIDTH(mess_lsys_vm_rusage, addr);
OFF(mess_lsys_vm_rusage, children, 8, 16);
FIXED_WIDTH(mess_lsys_vm_rusage, children, 32);
OFF(mess_mib_lc_sysctl, oldlen, 0, 0);
WIDTH(mess_mib_lc_sysctl, oldlen);
OFF(mess_mib_lsys_info, req_id, 0, 0);
FIXED_WIDTH(mess_mib_lsys_info, req_id, 32);
OFF(mess_mib_lsys_info, root_id, 4, 4);
FIXED_WIDTH(mess_mib_lsys_info, root_id, 32);
OFF(mess_mib_lsys_info, name_grant, 8, 8);
FIXED_WIDTH(mess_mib_lsys_info, name_grant, 32);
OFF(mess_mib_lsys_info, name_size, 12, 16);
WIDTH(mess_mib_lsys_info, name_size);
OFF(mess_mib_lsys_info, desc_grant, 16, 24);
FIXED_WIDTH(mess_mib_lsys_info, desc_grant, 32);
OFF(mess_mib_lsys_info, desc_size, 20, 32);
WIDTH(mess_mib_lsys_info, desc_size);
OFF(mess_pm_lc_time, sec, 0, 0);
FIXED_WIDTH(mess_pm_lc_time, sec, 64);
OFF(mess_pm_lc_time, nsec, 8, 8);
WIDTH(mess_pm_lc_time, nsec);
OFF(mess_vfs_utimens, atime, 0, 0);
FIXED_WIDTH(mess_vfs_utimens, atime, 64);
OFF(mess_vfs_utimens, mtime, 8, 8);
FIXED_WIDTH(mess_vfs_utimens, mtime, 64);
OFF(mess_vfs_utimens, ansec, 16, 16);
WIDTH(mess_vfs_utimens, ansec);
OFF(mess_vfs_utimens, mnsec, 20, 24);
WIDTH(mess_vfs_utimens, mnsec);
OFF(mess_vfs_utimens, len, 24, 32);
WIDTH(mess_vfs_utimens, len);
OFF(mess_vfs_utimens, name, 28, 40);
WIDTH(mess_vfs_utimens, name);
OFF(mess_vfs_utimens, fd, 32, 48);
FIXED_WIDTH(mess_vfs_utimens, fd, 32);
OFF(mess_vfs_utimens, flags, 36, 52);
FIXED_WIDTH(mess_vfs_utimens, flags, 32);
OFF(mess_lc_pm_sprof, action, 0, 0);
FIXED_WIDTH(mess_lc_pm_sprof, action, 32);
OFF(mess_lc_pm_sprof, freq, 4, 4);
FIXED_WIDTH(mess_lc_pm_sprof, freq, 32);
OFF(mess_lc_pm_sprof, intr_type, 8, 8);
FIXED_WIDTH(mess_lc_pm_sprof, intr_type, 32);
OFF(mess_lc_pm_sprof, ctl_ptr, 12, 16);
WIDTH(mess_lc_pm_sprof, ctl_ptr);
OFF(mess_lc_pm_sprof, mem_ptr, 16, 24);
WIDTH(mess_lc_pm_sprof, mem_ptr);
OFF(mess_lc_pm_sprof, mem_size, 20, 32);
WIDTH(mess_lc_pm_sprof, mem_size);
OFF(mess_lsys_krn_sys_sprof, action, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_sprof, action, 32);
OFF(mess_lsys_krn_sys_sprof, freq, 4, 4);
FIXED_WIDTH(mess_lsys_krn_sys_sprof, freq, 32);
OFF(mess_lsys_krn_sys_sprof, intr_type, 8, 8);
FIXED_WIDTH(mess_lsys_krn_sys_sprof, intr_type, 32);
OFF(mess_lsys_krn_sys_sprof, endpt, 12, 12);
FIXED_WIDTH(mess_lsys_krn_sys_sprof, endpt, 32);
OFF(mess_lsys_krn_sys_sprof, ctl_ptr, 16, 16);
WIDTH(mess_lsys_krn_sys_sprof, ctl_ptr);
OFF(mess_lsys_krn_sys_sprof, mem_ptr, 20, 24);
WIDTH(mess_lsys_krn_sys_sprof, mem_ptr);
OFF(mess_lsys_krn_sys_sprof, mem_size, 24, 32);
WIDTH(mess_lsys_krn_sys_sprof, mem_size);
OFF(mess_lsys_pm_getepinfo, endpt, 0, 0);
FIXED_WIDTH(mess_lsys_pm_getepinfo, endpt, 32);
OFF(mess_lsys_pm_getepinfo, groups, 4, 8);
WIDTH(mess_lsys_pm_getepinfo, groups);
OFF(mess_lsys_pm_getepinfo, ngroups, 8, 16);
FIXED_WIDTH(mess_lsys_pm_getepinfo, ngroups, 32);
OFF(mess_lsys_vfs_socketpath, endpt, 0, 0);
FIXED_WIDTH(mess_lsys_vfs_socketpath, endpt, 32);
OFF(mess_lsys_vfs_socketpath, grant, 4, 4);
FIXED_WIDTH(mess_lsys_vfs_socketpath, grant, 32);
OFF(mess_lsys_vfs_socketpath, count, 8, 8);
WIDTH(mess_lsys_vfs_socketpath, count);
OFF(mess_lsys_vfs_socketpath, what, 12, 16);
FIXED_WIDTH(mess_lsys_vfs_socketpath, what, 32);
OFF(mess_lsys_vm_getref, endpt, 0, 0);
FIXED_WIDTH(mess_lsys_vm_getref, endpt, 32);
OFF(mess_lsys_vm_getref, addr, 4, 8);
WIDTH(mess_lsys_vm_getref, addr);
OFF(mess_lsys_vm_getref, retc, 8, 16);
FIXED_WIDTH(mess_lsys_vm_getref, retc, 32);
OFF(mess_lsys_vm_info, what, 0, 0);
FIXED_WIDTH(mess_lsys_vm_info, what, 32);
OFF(mess_lsys_vm_info, ep, 4, 4);
FIXED_WIDTH(mess_lsys_vm_info, ep, 32);
OFF(mess_lsys_vm_info, count, 8, 8);
FIXED_WIDTH(mess_lsys_vm_info, count, 32);
OFF(mess_lsys_vm_info, ptr, 12, 16);
WIDTH(mess_lsys_vm_info, ptr);
OFF(mess_lsys_vm_info, next, 16, 24);
WIDTH(mess_lsys_vm_info, next);
OFF(mess_mmap, offset, 0, 0);
FIXED_WIDTH(mess_mmap, offset, 64);
OFF(mess_mmap, addr, 8, 8);
WIDTH(mess_mmap, addr);
OFF(mess_mmap, len, 12, 16);
WIDTH(mess_mmap, len);
OFF(mess_mmap, prot, 16, 24);
FIXED_WIDTH(mess_mmap, prot, 32);
OFF(mess_mmap, flags, 20, 28);
FIXED_WIDTH(mess_mmap, flags, 32);
OFF(mess_mmap, fd, 24, 32);
FIXED_WIDTH(mess_mmap, fd, 32);
OFF(mess_mmap, forwhom, 28, 36);
FIXED_WIDTH(mess_mmap, forwhom, 32);
OFF(mess_mmap, retaddr, 32, 40);
WIDTH(mess_mmap, retaddr);
OFF(mess_vfs_fs_breadwrite, device, 0, 0);
FIXED_WIDTH(mess_vfs_fs_breadwrite, device, 64);
OFF(mess_vfs_fs_breadwrite, seek_pos, 8, 8);
FIXED_WIDTH(mess_vfs_fs_breadwrite, seek_pos, 64);
OFF(mess_vfs_fs_breadwrite, grant, 16, 16);
FIXED_WIDTH(mess_vfs_fs_breadwrite, grant, 32);
OFF(mess_vfs_fs_breadwrite, nbytes, 20, 24);
WIDTH(mess_vfs_fs_breadwrite, nbytes);
OFF(mess_vfs_fs_breadwrite, data, 24, 32);
OFF(mess_vfs_fs_create, inode, 0, 0);
FIXED_WIDTH(mess_vfs_fs_create, inode, 64);
OFF(mess_vfs_fs_create, mode, 8, 8);
FIXED_WIDTH(mess_vfs_fs_create, mode, 32);
OFF(mess_vfs_fs_create, uid, 12, 12);
FIXED_WIDTH(mess_vfs_fs_create, uid, 32);
OFF(mess_vfs_fs_create, gid, 16, 16);
FIXED_WIDTH(mess_vfs_fs_create, gid, 32);
OFF(mess_vfs_fs_create, grant, 20, 20);
FIXED_WIDTH(mess_vfs_fs_create, grant, 32);
OFF(mess_vfs_fs_create, path_len, 24, 24);
WIDTH(mess_vfs_fs_create, path_len);
OFF(mess_vfs_fs_create, data, 28, 32);
OFF(mess_vfs_fs_getdents, inode, 0, 0);
FIXED_WIDTH(mess_vfs_fs_getdents, inode, 64);
OFF(mess_vfs_fs_getdents, seek_pos, 8, 8);
FIXED_WIDTH(mess_vfs_fs_getdents, seek_pos, 64);
OFF(mess_vfs_fs_getdents, grant, 16, 16);
FIXED_WIDTH(mess_vfs_fs_getdents, grant, 32);
OFF(mess_vfs_fs_getdents, mem_size, 20, 24);
WIDTH(mess_vfs_fs_getdents, mem_size);
OFF(mess_vfs_fs_getdents, data, 24, 32);
OFF(mess_vfs_fs_link, inode, 0, 0);
FIXED_WIDTH(mess_vfs_fs_link, inode, 64);
OFF(mess_vfs_fs_link, dir_ino, 8, 8);
FIXED_WIDTH(mess_vfs_fs_link, dir_ino, 64);
OFF(mess_vfs_fs_link, grant, 16, 16);
FIXED_WIDTH(mess_vfs_fs_link, grant, 32);
OFF(mess_vfs_fs_link, path_len, 20, 24);
WIDTH(mess_vfs_fs_link, path_len);
OFF(mess_vfs_fs_link, data, 24, 32);
OFF(mess_vfs_fs_mkdir, inode, 0, 0);
FIXED_WIDTH(mess_vfs_fs_mkdir, inode, 64);
OFF(mess_vfs_fs_mkdir, mode, 8, 8);
FIXED_WIDTH(mess_vfs_fs_mkdir, mode, 32);
OFF(mess_vfs_fs_mkdir, uid, 12, 12);
FIXED_WIDTH(mess_vfs_fs_mkdir, uid, 32);
OFF(mess_vfs_fs_mkdir, gid, 16, 16);
FIXED_WIDTH(mess_vfs_fs_mkdir, gid, 32);
OFF(mess_vfs_fs_mkdir, grant, 20, 20);
FIXED_WIDTH(mess_vfs_fs_mkdir, grant, 32);
OFF(mess_vfs_fs_mkdir, path_len, 24, 24);
WIDTH(mess_vfs_fs_mkdir, path_len);
OFF(mess_vfs_fs_mkdir, data, 28, 32);
OFF(mess_vfs_fs_mknod, device, 0, 0);
FIXED_WIDTH(mess_vfs_fs_mknod, device, 64);
OFF(mess_vfs_fs_mknod, inode, 8, 8);
FIXED_WIDTH(mess_vfs_fs_mknod, inode, 64);
OFF(mess_vfs_fs_mknod, mode, 16, 16);
FIXED_WIDTH(mess_vfs_fs_mknod, mode, 32);
OFF(mess_vfs_fs_mknod, uid, 20, 20);
FIXED_WIDTH(mess_vfs_fs_mknod, uid, 32);
OFF(mess_vfs_fs_mknod, gid, 24, 24);
FIXED_WIDTH(mess_vfs_fs_mknod, gid, 32);
OFF(mess_vfs_fs_mknod, grant, 28, 28);
FIXED_WIDTH(mess_vfs_fs_mknod, grant, 32);
OFF(mess_vfs_fs_mknod, path_len, 32, 32);
WIDTH(mess_vfs_fs_mknod, path_len);
OFF(mess_vfs_fs_mknod, data, 36, 40);
OFF(mess_lc_vm_getphys, endpt, 0, 0);
FIXED_WIDTH(mess_lc_vm_getphys, endpt, 32);
OFF(mess_lc_vm_getphys, addr, 4, 8);
WIDTH(mess_lc_vm_getphys, addr);
OFF(mess_lc_vm_getphys, ret_addr, 8, 16);
WIDTH(mess_lc_vm_getphys, ret_addr);
OFF(mess_lsys_kern_safecopy, from_to, 0, 0);
FIXED_WIDTH(mess_lsys_kern_safecopy, from_to, 32);
OFF(mess_lsys_kern_safecopy, gid, 4, 4);
FIXED_WIDTH(mess_lsys_kern_safecopy, gid, 32);
OFF(mess_lsys_kern_safecopy, offset, 8, 8);
WIDTH(mess_lsys_kern_safecopy, offset);
OFF(mess_lsys_kern_safecopy, address, 12, 16);
WIDTH(mess_lsys_kern_safecopy, address);
OFF(mess_lsys_kern_safecopy, bytes, 16, 24);
WIDTH(mess_lsys_kern_safecopy, bytes);
OFF(mess_lsys_kern_vsafecopy, vec_addr, 0, 0);
WIDTH(mess_lsys_kern_vsafecopy, vec_addr);
OFF(mess_lsys_kern_vsafecopy, vec_size, 4, 8);
FIXED_WIDTH(mess_lsys_kern_vsafecopy, vec_size, 32);
OFF(mess_lsys_krn_sys_copy, src_endpt, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_copy, src_endpt, 32);
OFF(mess_lsys_krn_sys_copy, src_addr, 4, 8);
WIDTH(mess_lsys_krn_sys_copy, src_addr);
OFF(mess_lsys_krn_sys_copy, dst_endpt, 8, 16);
FIXED_WIDTH(mess_lsys_krn_sys_copy, dst_endpt, 32);
OFF(mess_lsys_krn_sys_copy, dst_addr, 12, 24);
WIDTH(mess_lsys_krn_sys_copy, dst_addr);
OFF(mess_lsys_krn_sys_copy, nr_bytes, 16, 32);
WIDTH(mess_lsys_krn_sys_copy, nr_bytes);
OFF(mess_lsys_krn_sys_copy, flags, 20, 40);
FIXED_WIDTH(mess_lsys_krn_sys_copy, flags, 32);
OFF(mess_lsys_krn_sys_memset, base, 0, 0);
WIDTH(mess_lsys_krn_sys_memset, base);
OFF(mess_lsys_krn_sys_memset, count, 4, 8);
WIDTH(mess_lsys_krn_sys_memset, count);
OFF(mess_lsys_krn_sys_memset, pattern, 8, 16);
WIDTH(mess_lsys_krn_sys_memset, pattern);
OFF(mess_lsys_krn_sys_memset, process, 12, 24);
FIXED_WIDTH(mess_lsys_krn_sys_memset, process, 32);
OFF(mess_lsys_krn_sys_umap, src_endpt, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_umap, src_endpt, 32);
OFF(mess_lsys_krn_sys_umap, segment, 4, 4);
FIXED_WIDTH(mess_lsys_krn_sys_umap, segment, 32);
OFF(mess_lsys_krn_sys_umap, src_addr, 8, 8);
WIDTH(mess_lsys_krn_sys_umap, src_addr);
OFF(mess_lsys_krn_sys_umap, dst_endpt, 12, 16);
FIXED_WIDTH(mess_lsys_krn_sys_umap, dst_endpt, 32);
OFF(mess_lsys_krn_sys_umap, nr_bytes, 16, 20);
FIXED_WIDTH(mess_lsys_krn_sys_umap, nr_bytes, 32);
OFF(mess_lsys_krn_sys_vumap, endpt, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_vumap, endpt, 32);
OFF(mess_lsys_krn_sys_vumap, vaddr, 4, 8);
WIDTH(mess_lsys_krn_sys_vumap, vaddr);
OFF(mess_lsys_krn_sys_vumap, vcount, 8, 16);
FIXED_WIDTH(mess_lsys_krn_sys_vumap, vcount, 32);
OFF(mess_lsys_krn_sys_vumap, paddr, 12, 24);
WIDTH(mess_lsys_krn_sys_vumap, paddr);
OFF(mess_lsys_krn_sys_vumap, pmax, 16, 32);
FIXED_WIDTH(mess_lsys_krn_sys_vumap, pmax, 32);
OFF(mess_lsys_krn_sys_vumap, access, 20, 36);
FIXED_WIDTH(mess_lsys_krn_sys_vumap, access, 32);
OFF(mess_lsys_krn_sys_vumap, offset, 24, 40);
WIDTH(mess_lsys_krn_sys_vumap, offset);
OFF(mess_lsys_vm_map_phys, ep, 0, 0);
FIXED_WIDTH(mess_lsys_vm_map_phys, ep, 32);
OFF(mess_lsys_vm_map_phys, phaddr, 4, 8);
WIDTH(mess_lsys_vm_map_phys, phaddr);
OFF(mess_lsys_vm_map_phys, len, 8, 16);
WIDTH(mess_lsys_vm_map_phys, len);
OFF(mess_lsys_vm_map_phys, reply, 12, 24);
WIDTH(mess_lsys_vm_map_phys, reply);
OFF(mess_lsys_vm_unmap_phys, ep, 0, 0);
FIXED_WIDTH(mess_lsys_vm_unmap_phys, ep, 32);
OFF(mess_lsys_vm_unmap_phys, vaddr, 4, 8);
WIDTH(mess_lsys_vm_unmap_phys, vaddr);
OFF(mess_lsys_vm_vmremap, destination, 0, 0);
FIXED_WIDTH(mess_lsys_vm_vmremap, destination, 32);
OFF(mess_lsys_vm_vmremap, source, 4, 4);
FIXED_WIDTH(mess_lsys_vm_vmremap, source, 32);
OFF(mess_lsys_vm_vmremap, dest_addr, 8, 8);
WIDTH(mess_lsys_vm_vmremap, dest_addr);
OFF(mess_lsys_vm_vmremap, src_addr, 12, 16);
WIDTH(mess_lsys_vm_vmremap, src_addr);
OFF(mess_lsys_vm_vmremap, size, 16, 24);
WIDTH(mess_lsys_vm_vmremap, size);
OFF(mess_lsys_vm_vmremap, ret_addr, 20, 32);
WIDTH(mess_lsys_vm_vmremap, ret_addr);
OFF(mess_lc_pm_sigset, how, 0, 0);
FIXED_WIDTH(mess_lc_pm_sigset, how, 32);
OFF(mess_lc_pm_sigset, ctx, 4, 8);
WIDTH(mess_lc_pm_sigset, ctx);
OFF(mess_lc_pm_sigset, set, 8, 16);
FIXED_WIDTH(mess_lc_pm_sigset, set, 128);
OFF(mess_lexec_pm_exec_new, endpt, 0, 0);
FIXED_WIDTH(mess_lexec_pm_exec_new, endpt, 32);
OFF(mess_lexec_pm_exec_new, ptr, 4, 8);
WIDTH(mess_lexec_pm_exec_new, ptr);
OFF(mess_lsys_krn_sys_getmcontext, endpt, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_getmcontext, endpt, 32);
OFF(mess_lsys_krn_sys_getmcontext, ctx_ptr, 4, 8);
WIDTH(mess_lsys_krn_sys_getmcontext, ctx_ptr);
OFF(mess_lsys_krn_sys_setmcontext, endpt, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_setmcontext, endpt, 32);
OFF(mess_lsys_krn_sys_setmcontext, ctx_ptr, 4, 8);
WIDTH(mess_lsys_krn_sys_setmcontext, ctx_ptr);
OFF(mess_lsys_krn_sys_statectl, request, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_statectl, request, 32);
OFF(mess_lsys_krn_sys_statectl, address, 4, 8);
WIDTH(mess_lsys_krn_sys_statectl, address);
OFF(mess_lsys_krn_sys_statectl, length, 8, 16);
FIXED_WIDTH(mess_lsys_krn_sys_statectl, length, 32);
OFF(mess_rs_init, result, 0, 0);
FIXED_WIDTH(mess_rs_init, result, 32);
OFF(mess_rs_init, type, 4, 4);
FIXED_WIDTH(mess_rs_init, type, 32);
OFF(mess_rs_init, rproctab_gid, 8, 8);
FIXED_WIDTH(mess_rs_init, rproctab_gid, 32);
OFF(mess_rs_init, old_endpoint, 12, 12);
FIXED_WIDTH(mess_rs_init, old_endpoint, 32);
OFF(mess_rs_init, restarts, 16, 16);
FIXED_WIDTH(mess_rs_init, restarts, 32);
OFF(mess_rs_init, flags, 20, 20);
FIXED_WIDTH(mess_rs_init, flags, 32);
OFF(mess_rs_init, buff_addr, 24, 24);
WIDTH(mess_rs_init, buff_addr);
OFF(mess_rs_init, buff_len, 28, 32);
WIDTH(mess_rs_init, buff_len);
OFF(mess_rs_init, prepare_state, 32, 40);
FIXED_WIDTH(mess_rs_init, prepare_state, 32);
OFF(mess_rs_pm_exec_restart, endpt, 0, 0);
FIXED_WIDTH(mess_rs_pm_exec_restart, endpt, 32);
OFF(mess_rs_pm_exec_restart, result, 4, 4);
FIXED_WIDTH(mess_rs_pm_exec_restart, result, 32);
OFF(mess_rs_pm_exec_restart, pc, 8, 8);
WIDTH(mess_rs_pm_exec_restart, pc);
OFF(mess_rs_pm_exec_restart, ps_str, 12, 16);
WIDTH(mess_rs_pm_exec_restart, ps_str);
OFF(mess_rs_req, len, 0, 0);
FIXED_WIDTH(mess_rs_req, len, 32);
OFF(mess_rs_req, name_len, 4, 4);
FIXED_WIDTH(mess_rs_req, name_len, 32);
OFF(mess_rs_req, endpoint, 8, 8);
FIXED_WIDTH(mess_rs_req, endpoint, 32);
OFF(mess_rs_req, addr, 12, 16);
WIDTH(mess_rs_req, addr);
OFF(mess_rs_req, name, 16, 24);
WIDTH(mess_rs_req, name);
OFF(mess_rs_req, subtype, 20, 32);
FIXED_WIDTH(mess_rs_req, subtype, 32);
#if MINIX_IPC_CONFIG_NATIVE_AMD64
_Static_assert(__builtin_offsetof(mess_rs_req, inline_name)==36, "native RS lookup name offset");
_Static_assert(sizeof(((mess_rs_req *)0)->inline_name)==16, "native RS lookup name size");
#endif
OFF(mess_sigcalls, map, 0, 0);
FIXED_WIDTH(mess_sigcalls, map, 128);
OFF(mess_sigcalls, endpt, 16, 16);
FIXED_WIDTH(mess_sigcalls, endpt, 32);
OFF(mess_sigcalls, sig, 20, 20);
FIXED_WIDTH(mess_sigcalls, sig, 32);
OFF(mess_sigcalls, sigctx, 24, 24);
WIDTH(mess_sigcalls, sigctx);
OFF(mess_lsys_krn_readbios, size, 0, 0);
WIDTH(mess_lsys_krn_readbios, size);
OFF(mess_lsys_krn_readbios, addr, 4, 8);
WIDTH(mess_lsys_krn_readbios, addr);
OFF(mess_lsys_krn_readbios, buf, 8, 16);
WIDTH(mess_lsys_krn_readbios, buf);
OFF(mess_lsys_krn_sys_diagctl, code, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_diagctl, code, 32);
OFF(mess_lsys_krn_sys_diagctl, buf, 4, 8);
WIDTH(mess_lsys_krn_sys_diagctl, buf);
OFF(mess_lsys_krn_sys_diagctl, len, 8, 16);
FIXED_WIDTH(mess_lsys_krn_sys_diagctl, len, 32);
OFF(mess_lsys_krn_sys_diagctl, endpt, 12, 20);
FIXED_WIDTH(mess_lsys_krn_sys_diagctl, endpt, 32);
OFF(mess_lsys_krn_sys_getinfo, request, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_getinfo, request, 32);
OFF(mess_lsys_krn_sys_getinfo, endpt, 4, 4);
FIXED_WIDTH(mess_lsys_krn_sys_getinfo, endpt, 32);
OFF(mess_lsys_krn_sys_getinfo, val_ptr, 8, 8);
WIDTH(mess_lsys_krn_sys_getinfo, val_ptr);
OFF(mess_lsys_krn_sys_getinfo, val_len, 12, 16);
FIXED_WIDTH(mess_lsys_krn_sys_getinfo, val_len, 32);
OFF(mess_lsys_krn_sys_getinfo, val_ptr2, 16, 24);
WIDTH(mess_lsys_krn_sys_getinfo, val_ptr2);
OFF(mess_lsys_krn_sys_getinfo, val_len2_e, 20, 32);
FIXED_WIDTH(mess_lsys_krn_sys_getinfo, val_len2_e, 32);
OFF(mess_pci_lsys_busc_get_bar, base, 0, 0);
FIXED_WIDTH(mess_pci_lsys_busc_get_bar, base, 32);
OFF(mess_pci_lsys_busc_get_bar, size, 4, 8);
WIDTH(mess_pci_lsys_busc_get_bar, size);
OFF(mess_pci_lsys_busc_get_bar, flags, 8, 16);
FIXED_WIDTH(mess_pci_lsys_busc_get_bar, flags, 32);
OFF(mess_lsys_krn_sys_sdevio, request, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_sdevio, request, 32);
OFF(mess_lsys_krn_sys_sdevio, port, 4, 8);
WIDTH(mess_lsys_krn_sys_sdevio, port);
OFF(mess_lsys_krn_sys_sdevio, vec_endpt, 8, 16);
FIXED_WIDTH(mess_lsys_krn_sys_sdevio, vec_endpt, 32);
OFF(mess_lsys_krn_sys_sdevio, vec_addr, 12, 24);
WIDTH(mess_lsys_krn_sys_sdevio, vec_addr);
OFF(mess_lsys_krn_sys_sdevio, vec_size, 16, 32);
WIDTH(mess_lsys_krn_sys_sdevio, vec_size);
OFF(mess_lsys_krn_sys_sdevio, offset, 20, 40);
WIDTH(mess_lsys_krn_sys_sdevio, offset);
OFF(mess_lsys_krn_sys_vdevio, request, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_vdevio, request, 32);
OFF(mess_lsys_krn_sys_vdevio, vec_size, 4, 4);
FIXED_WIDTH(mess_lsys_krn_sys_vdevio, vec_size, 32);
OFF(mess_lsys_krn_sys_vdevio, vec_addr, 8, 8);
WIDTH(mess_lsys_krn_sys_vdevio, vec_addr);
OFF(mess_lsys_krn_sys_exec, endpt, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_exec, endpt, 32);
OFF(mess_lsys_krn_sys_exec, ip, 4, 8);
WIDTH(mess_lsys_krn_sys_exec, ip);
OFF(mess_lsys_krn_sys_exec, stack, 8, 16);
WIDTH(mess_lsys_krn_sys_exec, stack);
OFF(mess_lsys_krn_sys_exec, name, 12, 24);
WIDTH(mess_lsys_krn_sys_exec, name);
OFF(mess_lsys_krn_sys_exec, ps_str, 16, 32);
WIDTH(mess_lsys_krn_sys_exec, ps_str);
OFF(mess_mib_lsys_call, req_id, 0, 16);
FIXED_WIDTH(mess_mib_lsys_call, req_id, 32);
OFF(mess_mib_lsys_call, root_id, 4, 20);
FIXED_WIDTH(mess_mib_lsys_call, root_id, 32);
OFF(mess_mib_lsys_call, name_grant, 8, 24);
FIXED_WIDTH(mess_mib_lsys_call, name_grant, 32);
OFF(mess_mib_lsys_call, name_len, 12, 28);
FIXED_WIDTH(mess_mib_lsys_call, name_len, 32);
OFF(mess_mib_lsys_call, oldp_grant, 16, 32);
FIXED_WIDTH(mess_mib_lsys_call, oldp_grant, 32);
OFF(mess_mib_lsys_call, oldp_len, 20, 0);
WIDTH(mess_mib_lsys_call, oldp_len);
OFF(mess_mib_lsys_call, newp_grant, 24, 36);
FIXED_WIDTH(mess_mib_lsys_call, newp_grant, 32);
OFF(mess_mib_lsys_call, newp_len, 28, 8);
WIDTH(mess_mib_lsys_call, newp_len);
OFF(mess_mib_lsys_call, user_endpt, 32, 40);
FIXED_WIDTH(mess_mib_lsys_call, user_endpt, 32);
OFF(mess_mib_lsys_call, flags, 36, 44);
FIXED_WIDTH(mess_mib_lsys_call, flags, 32);
OFF(mess_mib_lsys_call, root_ver, 40, 48);
FIXED_WIDTH(mess_mib_lsys_call, root_ver, 32);
OFF(mess_mib_lsys_call, tree_ver, 44, 52);
FIXED_WIDTH(mess_mib_lsys_call, tree_ver, 32);
OFF(mess_lsys_vfs_mapdriver, major, 0, 16);
FIXED_WIDTH(mess_lsys_vfs_mapdriver, major, 32);
OFF(mess_lsys_vfs_mapdriver, labellen, 4, 0);
WIDTH(mess_lsys_vfs_mapdriver, labellen);
OFF(mess_lsys_vfs_mapdriver, label, 8, 8);
WIDTH(mess_lsys_vfs_mapdriver, label);
OFF(mess_lsys_vfs_mapdriver, ndomains, 12, 20);
FIXED_WIDTH(mess_lsys_vfs_mapdriver, ndomains, 32);
OFF(mess_lsys_vfs_mapdriver, domains, 16, 24);
FIXED_WIDTH(mess_lsys_vfs_mapdriver, domains, 256);
OFF(mess_lsys_fi_ctl, gid, 0, 0);
FIXED_WIDTH(mess_lsys_fi_ctl, gid, 32);
OFF(mess_lsys_fi_ctl, size, 4, 8);
WIDTH(mess_lsys_fi_ctl, size);
OFF(mess_lsys_fi_ctl, subtype, 8, 16);
FIXED_WIDTH(mess_lsys_fi_ctl, subtype, 32);
OFF(mess_lsys_krn_sys_privctl, request, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_privctl, request, 32);
OFF(mess_lsys_krn_sys_privctl, endpt, 4, 4);
FIXED_WIDTH(mess_lsys_krn_sys_privctl, endpt, 32);
OFF(mess_lsys_krn_sys_privctl, arg_ptr, 8, 8);
WIDTH(mess_lsys_krn_sys_privctl, arg_ptr);
OFF(mess_lsys_krn_sys_privctl, phys_start, 12, 16);
WIDTH(mess_lsys_krn_sys_privctl, phys_start);
OFF(mess_lsys_krn_sys_privctl, phys_len, 16, 24);
WIDTH(mess_lsys_krn_sys_privctl, phys_len);
OFF(mess_lsys_krn_sys_setgrant, addr, 0, 0);
WIDTH(mess_lsys_krn_sys_setgrant, addr);
OFF(mess_lsys_krn_sys_setgrant, size, 4, 8);
FIXED_WIDTH(mess_lsys_krn_sys_setgrant, size, 32);
OFF(mess_lsys_krn_sys_trace, request, 0, 0);
FIXED_WIDTH(mess_lsys_krn_sys_trace, request, 32);
OFF(mess_lsys_krn_sys_trace, endpt, 4, 4);
FIXED_WIDTH(mess_lsys_krn_sys_trace, endpt, 32);
OFF(mess_lsys_krn_sys_trace, address, 8, 8);
WIDTH(mess_lsys_krn_sys_trace, address);
OFF(mess_lsys_krn_sys_trace, data, 12, 16);
WIDTH(mess_lsys_krn_sys_trace, data);
OFF(mess_pm_lc_ptrace, data, 0, 0);
WIDTH(mess_pm_lc_ptrace, data);
OFF(mess_lc_vfs_path, name, 0, 16);
WIDTH(mess_lc_vfs_path, name);
OFF(mess_lc_vfs_path, len, 4, 0);
WIDTH(mess_lc_vfs_path, len);
OFF(mess_lc_vfs_path, flags, 8, 8);
FIXED_WIDTH(mess_lc_vfs_path, flags, 32);
OFF(mess_lc_vfs_path, mode, 12, 12);
FIXED_WIDTH(mess_lc_vfs_path, mode, 32);
OFF(mess_lc_vfs_path, buf, 16, 16);
FIXED_WIDTH(mess_lc_vfs_path, buf, 320);
OFF(mess_lc_vfs_mount, flags, 0, 0);
FIXED_WIDTH(mess_lc_vfs_mount, flags, 32);
OFF(mess_lc_vfs_mount, devlen, 4, 4);
FIXED_WIDTH(mess_lc_vfs_mount, devlen, 32);
OFF(mess_lc_vfs_mount, pathlen, 8, 8);
FIXED_WIDTH(mess_lc_vfs_mount, pathlen, 32);
OFF(mess_lc_vfs_mount, typelen, 12, 12);
FIXED_WIDTH(mess_lc_vfs_mount, typelen, 32);
OFF(mess_lc_vfs_mount, labellen, 16, 16);
FIXED_WIDTH(mess_lc_vfs_mount, labellen, 32);
OFF(mess_lc_vfs_mount, dev, 20, 24);
WIDTH(mess_lc_vfs_mount, dev);
OFF(mess_lc_vfs_mount, path, 24, 32);
WIDTH(mess_lc_vfs_mount, path);
OFF(mess_lc_vfs_mount, type, 28, 40);
WIDTH(mess_lc_vfs_mount, type);
OFF(mess_lc_vfs_mount, label, 32, 48);
WIDTH(mess_lc_vfs_mount, label);
OFF(mess_vfs_fs_lookup, dir_ino, 0, 0);
FIXED_WIDTH(mess_vfs_fs_lookup, dir_ino, 64);
OFF(mess_vfs_fs_lookup, root_ino, 8, 8);
FIXED_WIDTH(mess_vfs_fs_lookup, root_ino, 64);
OFF(mess_vfs_fs_lookup, flags, 16, 16);
FIXED_WIDTH(mess_vfs_fs_lookup, flags, 32);
OFF(mess_vfs_fs_lookup, path_len, 20, 20);
FIXED_WIDTH(mess_vfs_fs_lookup, path_len, 32);
OFF(mess_vfs_fs_lookup, path_size, 24, 24);
FIXED_WIDTH(mess_vfs_fs_lookup, path_size, 32);
OFF(mess_vfs_fs_lookup, ucred_size, 28, 28);
FIXED_WIDTH(mess_vfs_fs_lookup, ucred_size, 32);
OFF(mess_vfs_fs_lookup, grant_path, 32, 32);
FIXED_WIDTH(mess_vfs_fs_lookup, grant_path, 32);
OFF(mess_vfs_fs_lookup, grant_ucred, 36, 36);
FIXED_WIDTH(mess_vfs_fs_lookup, grant_ucred, 32);
OFF(mess_vfs_fs_lookup, uid, 40, 40);
FIXED_WIDTH(mess_vfs_fs_lookup, uid, 32);
OFF(mess_vfs_fs_lookup, gid, 44, 44);
FIXED_WIDTH(mess_vfs_fs_lookup, gid, 32);
OFF(mess_vfs_fs_lookup, data, 48, 48);
FIXED_WIDTH(mess_vfs_fs_lookup, data, 64);
OFF(mess_lc_mib_sysctl, oldp, 0, 0);
WIDTH(mess_lc_mib_sysctl, oldp);
OFF(mess_lc_mib_sysctl, oldlen, 4, 8);
WIDTH(mess_lc_mib_sysctl, oldlen);
OFF(mess_lc_mib_sysctl, newp, 8, 16);
WIDTH(mess_lc_mib_sysctl, newp);
OFF(mess_lc_mib_sysctl, newlen, 12, 24);
WIDTH(mess_lc_mib_sysctl, newlen);
OFF(mess_lc_mib_sysctl, namelen, 16, 32);
FIXED_WIDTH(mess_lc_mib_sysctl, namelen, 32);
OFF(mess_lc_mib_sysctl, namep, 20, 40);
WIDTH(mess_lc_mib_sysctl, namep);
OFF(mess_lc_mib_sysctl, name, 24, 40);
_Static_assert(sizeof(((mess_lc_mib_sysctl *)0)->name) == (TEST_BITS == 32 ? 32 : 16), "sysctl inline name");
OFF(mess_3, m3i1, 0, 0);
FIXED_WIDTH(mess_3, m3i1, 32);
OFF(mess_3, m3i2, 4, 4);
FIXED_WIDTH(mess_3, m3i2, 32);
#if TEST_BITS == 32
OFF(mess_3, m3p1, 8, 8);
WIDTH(mess_3, m3p1);
#endif
OFF(mess_3, m3ca1, 12, 8);
FIXED_WIDTH(mess_3, m3ca1, 352);
OFF(mess_9, m9ull1, 0, 0);
FIXED_WIDTH(mess_9, m9ull1, 64);
OFF(mess_9, m9ull2, 8, 8);
FIXED_WIDTH(mess_9, m9ull2, 64);
OFF(mess_9, m9l1, 16, 16);
WIDTH(mess_9, m9l1);
OFF(mess_9, m9l2, 20, 24);
WIDTH(mess_9, m9l2);
OFF(mess_9, m9l3, 24, 32);
WIDTH(mess_9, m9l3);
OFF(mess_9, m9l4, 28, 40);
WIDTH(mess_9, m9l4);
OFF(mess_9, m9l5, 32, 48);
WIDTH(mess_9, m9l5);
#if TEST_BITS == 32
OFF(mess_9, m9s1, 36, 56);
FIXED_WIDTH(mess_9, m9s1, 16);
OFF(mess_9, m9s2, 38, 58);
FIXED_WIDTH(mess_9, m9s2, 16);
OFF(mess_9, m9s3, 40, 60);
FIXED_WIDTH(mess_9, m9s3, 16);
OFF(mess_9, m9s4, 42, 62);
FIXED_WIDTH(mess_9, m9s4, 16);
#endif
OFF(mess_2, m2ll1, 0, 0);
FIXED_WIDTH(mess_2, m2ll1, 64);
OFF(mess_2, m2i1, 8, 8);
FIXED_WIDTH(mess_2, m2i1, 32);
OFF(mess_2, m2i2, 12, 12);
FIXED_WIDTH(mess_2, m2i2, 32);
OFF(mess_2, m2i3, 16, 16);
FIXED_WIDTH(mess_2, m2i3, 32);
OFF(mess_2, m2l1, 20, 24);
WIDTH(mess_2, m2l1);
OFF(mess_2, m2l2, 24, 32);
WIDTH(mess_2, m2l2);
OFF(mess_2, m2p1, 28, 40);
WIDTH(mess_2, m2p1);
#if TEST_BITS == 32
OFF(mess_2, sigset, 32, 48);
FIXED_WIDTH(mess_2, sigset, 128);
#endif
OFF(mess_2, m2s1, 48, 48);
FIXED_WIDTH(mess_2, m2s1, 16);
C_LAYOUT
printf '#include "layout.h"\n' >> "$work/probe.c"
for bits in 32 64; do
    inc="$work/include"
    [ "$bits" = 32 ] || inc="$work/include64"
    "${CC:-cc}" -m"$bits" -std=gnu99 -ffreestanding -Wall -Wextra -Werror \
        -DTEST_BITS="$bits" -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$inc" -Iminix/include -Iinclude -Isys \
        -c "$work/probe.c" -o "$work/probe$bits.o"
    "${READELF:-readelf}" -h "$work/probe$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
    echo "ELF$bits actual IPC payload data-model assertions passed"
done

# Exhaustive size census of the isolated production payload declaration block.
# Production ipc.h and its _ASSERT_MSG_SIZE macros are left untouched. In the
# generated probe only, replace each assertion with an explicit size assertion:
# every actual payload must be exactly 56 bytes in both architecture models.
{
    printf '#include <minix/ipc_wire.h>\n'
    printf '#include <sys/types.h>\n#include <sys/stdint.h>\n'
    printf '#include <minix/type.h>\n#include <minix/const.h>\n'
    printf '#include <sys/sigtypes.h>\n'
    printf '#include <minix/ipc_payload.h>\n'
    printf '#include <minix/ipc_path.h>\n_Static_assert(sizeof(mess_lc_vfs_path)==56, "actual native path payload census");\n'
    printf '#include <minix/ipc_mount.h>\n_Static_assert(sizeof(mess_lc_vfs_mount)==56, "actual native mount payload census");\n'
    printf '_Static_assert(sizeof(mess_u8)==56 && sizeof(mess_u16)==56 && sizeof(mess_u32)==56 && sizeof(mess_u64)==56, "actual fixed-width payload census");\n'
    awk '
        /^#define CTL_SHORTNAME[[:space:]]/ { active=1; started=1 }
        active && /^typedef struct noxfer_message/ { ended=1; exit }
        active {
            # One additional native record is declared in its own header.
            # Register only that exact include and require its normal
            # _ASSERT_MSG_SIZE below; no general exemption for unknown types.
            if ($0 == "#include <minix/native_vm_rs_priv.h>") {
                if (declared["mess_native_vm_rs_priv"]++) bad=1;
                declarations++;
            }
            if ($0 ~ /^} mess_[[:alnum:]_]+;$/) {
                name=$2; sub(/;$/, "", name);
                if (declared[name]++) bad=1;
                declarations++;
            }
            if ($0 ~ /^_ASSERT_MSG_SIZE\(mess_[[:alnum:]_]+\);$/) {
                name=$0;
                sub(/^_ASSERT_MSG_SIZE\(/, "", name);
                sub(/\);$/, "", name);
                if (!declared[name] || tracked[name]++) bad=1;
                printf "_Static_assert(sizeof(%s) == MINIX_IPC_PAYLOAD_BYTES, \"%s census\");\n", name, name;
                next;
            }
            print;
        }
        END {
            if (!declared["mess_vmctl_request"] || !declared["mess_vmctl_memreq"] ||
                !declared["mess_vmctl_physmap"] ||
                !declared["mess_native_vm_rs_priv"] ||
                !declared["mess_pm_lsys_srv_fork"]) bad=1;
            if (!started || !ended || declarations != 255)
                bad=1;
            for (name in declared)
                if (tracked[name] != 1) bad=1;
            if (bad) exit 1;
        }
    ' minix/include/minix/ipc.h
    cat <<'C_RS_VM'
#if MINIX_IPC_CONFIG_NATIVE_AMD64
_Static_assert(sizeof(mess_native_vm_rs_priv)==56, "actual native RS/VM record");
_Static_assert(__builtin_offsetof(mess_native_vm_rs_priv,version)==0, "RS/VM version");
_Static_assert(__builtin_offsetof(mess_native_vm_rs_priv,target)==4, "RS/VM target");
_Static_assert(__builtin_offsetof(mess_native_vm_rs_priv,system_process)==8, "RS/VM system flag");
_Static_assert(__builtin_offsetof(mess_native_vm_rs_priv,mask_present)==12, "RS/VM presence");
_Static_assert(__builtin_offsetof(mess_native_vm_rs_priv,mask)==16, "RS/VM mask");
_Static_assert(sizeof(((mess_native_vm_rs_priv *)0)->mask)==8, "RS/VM mask width");
_Static_assert(__builtin_offsetof(mess_native_vm_rs_priv,reserved)==24, "RS/VM reserved");
#endif
C_RS_VM
} > "$work/census.c"
for bits in 32 64; do
    inc="$work/include"
    [ "$bits" = 32 ] || inc="$work/include64"
    "${CC:-cc}" -m"$bits" -std=gnu99 -ffreestanding -Wall -Wextra -Werror \
        -DTEST_BITS="$bits" -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$inc" -Iminix/include -Iinclude -Isys \
        -c "$work/census.c" -o "$work/census$bits.o"
    "${READELF:-readelf}" -h "$work/census$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
done
echo 'IPC size census: i386 257/257 fit; amd64 261/261 fit (56-byte payload)'
sh releasetools/test_amd64_rs_lookup_inline.sh
sh releasetools/test_rs_slot_ownership.sh
sh releasetools/test_rs_service_lifecycle.sh
sh releasetools/test_amd64_libc_entropy.sh
sh releasetools/test_amd64_rs_inventory.sh
sh releasetools/test_amd64_rs_vm_image.sh
sh releasetools/test_amd64_vfs_metadata.sh
sh releasetools/test_rs_reincarnate.sh
sh releasetools/test_rs_publication_status.sh
sh releasetools/test_vfs_sync_status.sh
sh releasetools/test_reboot_transaction.sh
sh releasetools/test_lmfs_writeback_status.sh
sh releasetools/test_mfs_durable_sync.sh
sh releasetools/test_vnd_flush_status.sh
sh releasetools/test_amd64_vm_boot_supervisor.sh
sh releasetools/test_amd64_rs_sched_handoff.sh
sh releasetools/test_amd64_rs_anon.sh
sh releasetools/test_amd64_mfs_grant_direction.sh
sh releasetools/test_amd64_native_frame_roles.sh
sh releasetools/test_amd64_init_anon.sh
sh releasetools/test_amd64_exec_retirement.sh
sh releasetools/test_amd64_fork_topology.sh
sh releasetools/test_amd64_anon_publication.sh
sh releasetools/test_amd64_exec_vm_reap.sh
sh releasetools/test_amd64_login_reexec_probe.sh
sh releasetools/test_amd64_getty_gate.sh
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror -Iminix/kernel/arch/x86_64/include \
    releasetools/test_amd64_pm_runctl.c -o "$work/pm-runctl-test"
"$work/pm-runctl-test"

# Compile the complete production header in both data models.
for bits in 32 64; do
    inc="$work/include"; [ "$bits" = 32 ] || inc="$work/include64"
    printf '#include <minix/ipc.h>\n#include "layout.h"\nmessage native_message;\n' > "$work/ipc$bits.c"
    "${CC:-cc}" -m"$bits" -std=gnu99 -ffreestanding -Wall -Wextra -Werror \
        -DTEST_BITS="$bits" -D__minix -D__NetBSD__ -D_MINIX -I"$inc" \
        -Iminix/include -Iinclude -Isys -c "$work/ipc$bits.c" -o "$work/ipc$bits.o"
    "${READELF:-readelf}" -h "$work/ipc$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
    echo "Complete ELF$bits production IPC header compiled"
done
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
    minix/servers/vfs/sdev.c minix/servers/vm/mem_cache.c \
    minix/servers/vfs/link.c minix/servers/vfs/stadir.c minix/servers/vfs/read.c \
    minix/servers/vfs/write.c minix/servers/vfs/open.c minix/servers/vfs/mount.c \
    minix/lib/libc/sys/read.c minix/lib/libc/sys/write.c \
    minix/lib/libc/sys/stat.c minix/lib/libc/sys/fcntl.c \
    minix/lib/libc/sys/link.c minix/lib/libc/sys/readlink.c \
    minix/lib/libc/sys/getvfsstat.c minix/lib/libc/sys/truncate.c \
    minix/lib/libc/sys/select.c minix/lib/libc/sys/sendto.c \
    minix/lib/libc/sys/recvfrom.c minix/lib/libc/sys/sendmsg.c \
    minix/lib/libc/sys/getsockopt.c minix/lib/libc/sys/getsockname.c \
    minix/servers/vfs/select.c minix/servers/vfs/socket.c \
    minix/lib/libc/sys/clock_gettime.c minix/lib/libc/sys/wait4.c \
    minix/lib/libc/sys/svrctl.c \
    minix/lib/libc/sys/sem.c minix/lib/libc/sys/shmat.c \
    minix/lib/libc/sys/shmget.c minix/lib/libc/sys/shmctl.c \
    minix/lib/libc/sys/brk.c minix/lib/libsys/getsysinfo.c \
    minix/servers/ipc/sem.c minix/servers/ipc/shm.c \
    minix/lib/libc/sys/mmap.c minix/servers/vm/break.c \
    minix/servers/vm/mmap.c \
    minix/lib/libc/sys/clock_getres.c \
    minix/lib/libc/sys/gettimeofday.c \
    minix/lib/libc/sys/futimens.c \
    minix/lib/libc/sys/futimes.c \
    minix/lib/libc/sys/lutimes.c \
    minix/lib/libc/sys/utimensat.c \
    minix/lib/libc/sys/utimes.c \
    minix/lib/libc/sys/__sysctl.c \
    minix/lib/libsys/sys_settime.c \
    minix/lib/libsys/vm_getrusage.c \
    minix/lib/libsys/rmib.c \
    minix/servers/pm/time.c \
    minix/servers/vfs/time.c \
    minix/servers/vm/utility.c \
    minix/servers/mib/main.c \
    minix/servers/mib/remote.c \
    minix/lib/libc/sys/sprofile.c \
    minix/lib/libsys/getepinfo.c \
    minix/lib/libsys/socketpath.c \
    minix/lib/libsys/sys_sprof.c \
    minix/lib/libsys/vm_info.c \
    minix/servers/pm/misc.c \
    minix/servers/pm/profile.c \
    minix/servers/vfs/path.c minix/lib/libfsdriver/lookup.c \
    minix/lib/libsys/arch/i386/sys_umap_remote.c \
    minix/lib/libsys/sys_memset.c \
    minix/lib/libsys/sys_physcopy.c \
    minix/lib/libsys/sys_safecopy.c \
    minix/lib/libsys/sys_umap.c \
    minix/lib/libsys/sys_vircopy.c \
    minix/lib/libsys/sys_vsafecopy.c \
    minix/lib/libsys/sys_vumap.c \
    minix/lib/libsys/vm_map_phys.c \
    minix/lib/libc/sys/sigprocmask.c \
    minix/lib/libc/sys/sigsuspend.c \
    minix/lib/libc/sys/sigreturn.c \
    minix/lib/libc/sys/minix_rs.c \
    minix/lib/libsys/sef_init.c \
    minix/lib/libsys/sef.c \
    minix/lib/libexec/exec_general.c \
    minix/lib/libsys/sys_mcontext.c \
    minix/lib/libsys/sys_statectl.c \
    minix/lib/libsys/sys_getsig.c \
    minix/lib/libsys/sys_endsig.c \
    minix/lib/libsys/sys_sigsend.c \
    minix/lib/libsys/sys_sigreturn.c \
    minix/lib/libsys/sys_kill.c \
    minix/lib/libsys/arch/i386/sys_readbios.c \
    minix/lib/libsys/env_get_prm.c \
    minix/lib/libsys/pci_get_bar.c \
    minix/lib/libsys/sys_diagctl.c \
    minix/lib/libsys/sys_getinfo.c \
    minix/lib/libsys/arch/i386/sys_sdevio.c \
    minix/lib/libsys/arch/i386/sys_vinb.c \
    minix/lib/libsys/arch/i386/sys_vinl.c \
    minix/lib/libsys/arch/i386/sys_vinw.c \
    minix/lib/libsys/arch/i386/sys_voutb.c \
    minix/lib/libsys/arch/i386/sys_voutl.c \
    minix/lib/libsys/arch/i386/sys_voutw.c \
    minix/lib/libsys/sys_exec.c \
    minix/lib/libsys/mapdriver.c \
    minix/servers/vfs/dmap.c \
    minix/lib/libc/sys/ptrace.c \
    minix/lib/libsys/sef_fi.c \
    minix/lib/libsys/sys_privctl.c \
    minix/lib/libsys/sys_setgrant.c \
    minix/lib/libsys/sys_trace.c \
    minix/servers/pm/forkexit.c \
    minix/servers/pm/trace.c \
    minix/servers/rs/utility.c \
    minix/lib/libc/sys/access.c \
    minix/lib/libc/sys/chmod.c \
    minix/lib/libc/sys/loadname.c \
    minix/lib/libc/sys/mkdir.c \
    minix/lib/libc/sys/open.c \
    minix/servers/vfs/protect.c \
    minix/servers/vfs/utility.c \
    minix/lib/libc/sys/mount.c \
    minix/lib/libusb/usb.c \
    minix/lib/libsys/vm_procctl.c \
    minix/servers/vfs/comm.c \
    minix/servers/vm/exit.c \
    minix/lib/libsys/pci_attr_r8.c \
    minix/lib/libsys/pci_attr_r16.c \
    minix/lib/libsys/pci_attr_r32.c \
    minix/lib/libsys/pci_attr_w8.c \
    minix/lib/libsys/pci_attr_w16.c \
    minix/lib/libsys/pci_attr_w32.c; do
    set --
    case "$src" in minix/lib/libsys/*) set -- -D_SYSTEM -Iminix/lib/libsys ;; esac
    case "$src" in minix/lib/libexec/*) set -- -Iminix/lib/libexec ;; esac
    case "$src" in */gcov.c) set -- "$@" -DUSE_COVERAGE ;; esac
    case "$src" in minix/servers/rs/utility.c) set -- "$@" -Wformat=2 -Werror=format ;; esac
    "${CC:-cc}" -m32 -std=gnu99 -ffreestanding -fsyntax-only -Werror \
        -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 "$@" \
        -isystem "$work/include" -isystem minix/include -isystem include \
        -isystem sys -isystem common/include -Iminix -Iminix/servers/vm \
        -Iminix/servers/vm/arch/i386 -Ilib/libc/include "$src"
    echo "i386 IPC consumer compiled: $src"
done
echo 'Native build.sh architecture selection and IPC data model checks passed'

# Qualification is a separate, single operation. Dry runs must not create
# a bootstrap directory or inherit the selected payload from the host.
for payload in 56 120; do
    sh build.sh -n -m amd64 -O "$work/out" -V MINIX_IPC_PAYLOAD="$payload" amd64-runcom > "$work/plan"
    grep -Fq "/amd64_transfer/runcom.sh $work/out $payload" "$work/plan"
    test ! -e "$work/out"
done
reject_runcom()
{
    if sh build.sh -n "$@" > "$work/rejected" 2>&1; then
        echo "accepted invalid runcom command $*" >&2
        exit 1
    fi
    grep -q 'ERROR:' "$work/rejected"
}
reject_runcom -m amd64 amd64-runcom
reject_runcom -m i386 -O "$work/out" amd64-runcom
reject_runcom -m amd64 -O "$work/out" -V MINIX_IPC_PAYLOAD=64 amd64-runcom
reject_runcom -m amd64 -O "$work/out" amd64-runcom release
echo 'PASS: isolated amd64-runcom selection, IPC profiles and negative cases'

# Toolchain qualification is explicit, new-output only, and never opens
# the ordinary native release gate. It always qualifies both IPC profiles.
sh build.sh -n -m amd64 -a x86_64 -O "$work/toolchain" -j 4 amd64-toolchain > "$work/plan"
grep -Fq "/releasetools/amd64_toolchain.sh $work/toolchain 4" "$work/plan"
sh build.sh -n -m amd64 -O "$work/toolchain" amd64-toolchain > "$work/plan"
grep -Fq "/releasetools/amd64_toolchain.sh $work/toolchain 2" "$work/plan"
test ! -e "$work/toolchain"
reject_runcom -m amd64 amd64-toolchain
reject_runcom -m i386 -O "$work/toolchain" amd64-toolchain
reject_runcom -m amd64 -O "$work/toolchain" -r amd64-toolchain
reject_runcom -m amd64 -O "$work/toolchain" -j 0 amd64-toolchain
reject_runcom -m amd64 -O "$work/toolchain" -j invalid amd64-toolchain
reject_runcom -m amd64 -O "$work/toolchain" -V MINIX_IPC_PAYLOAD=120 amd64-toolchain
reject_runcom -m amd64 -O "$work/toolchain" amd64-toolchain release
reject_runcom -m amd64 -O "$work/toolchain" amd64-runcom amd64-toolchain
test ! -e "$work/toolchain"

# Exercise the real entry point, not just echoing its dry-run command.
# An absent or invalid archive, existing output, or source output stops
# before expensive compiler work. The original directory is untouched.
printf '%s\n' invalid > "$work/archive"
mkdir "$work/existing"
printf '%s\n' preserve > "$work/existing/marker"
reject_toolchain()
{
    if MINIX_BINUTILS_ARCHIVE="$1" sh build.sh -m amd64 -O "$2" amd64-toolchain > "$work/rejected" 2>&1; then
        echo 'accepted invalid toolchain preflight' >&2; exit 1
    fi
    grep -Fq "$3" "$work/rejected"
}
reject_toolchain "$work/missing" "$work/toolchain" 'archive missing'
reject_toolchain "$work/archive" "$work/toolchain" 'SHA-256 mismatch'
reject_toolchain "$work/archive" "../toolchain-negative-$$" "SHA-256 mismatch"
test ! -e "../toolchain-negative-$$"
reject_toolchain "$work/archive" "$work/existing" 'output already exists'
reject_toolchain "$work/archive" "$PWD" 'outside source tree'
ln -s "$work/missing" "$work/link"
reject_toolchain "$work/archive" "$work/link" 'output already exists'
test ! -e "$work/toolchain"
grep -qx preserve "$work/existing/marker"
echo 'PASS: explicit AMD64 toolchain entry point, both-profile intent, safe output and archive rejection'

sh releasetools/test_amd64_stage_profiles.sh
