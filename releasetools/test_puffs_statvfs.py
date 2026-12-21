#!/usr/bin/env python3
"""Check real PUFFS statvfs structures, initialisation and MINIX adapter."""
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
stat = (ROOT / "sys/sys/statvfs.h").read_text()
msg = (ROOT / "sys/fs/puffs/puffs_msgif.h").read_text()
source = (ROOT / "minix/lib/libpuffs/stadir.c").read_text()
init = (ROOT / "lib/libpuffs/puffs.c").read_text()
subr = (ROOT / "lib/libpuffs/subr.c").read_text()
# Extract target structures and the actual conversion functions, treating
# the target ABI types as separate from the host's POSIX statvfs.
stat = stat[stat.index("#define\t_VFS_NAMELEN"):stat.index("#ifndef\tfsblkcnt_t")] + (
    stat[stat.index("struct statvfs {"):stat.index("};", stat.index("struct statvfs {")) + 2]
)
msg = msg[msg.index("struct puffs_statvfs {"):msg.index("/* \n * Just a weak typedef")]
adapter = source[source.index("int fs_statvfs("):]
zero = subr[subr.index("int\npuffs_fsnop_statvfs("):subr.index("/*ARGSUSED3*/", subr.index("int\npuffs_fsnop_statvfs("))]
zero += subr[subr.index("void\npuffs_zerostatvfs("):subr.index("/*\n * Set vattr", subr.index("void\npuffs_zerostatvfs("))]
init = init[init.index("puffs_init(struct puffs_ops"):]
decl = init[init.index("\tstruct puffs_kargs *pargs;"):init.index("\n\tint sverrno;")]
lines = init[init.index("\tpuffs_zerostatvfs("):init.index("\tpargs->pa_root_cookie")]
shim = """
#include <assert.h>
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
typedef uint64_t fsblkcnt_t, fsfilcnt_t;
typedef uint32_t uid_t;
typedef struct { int32_t val[2]; } fsid_t;
#define ST_NOTRUNC 0x100
#define OK 0
#define DEV_BSIZE 512
#define MAXNAMLEN 255
"""
support = """
struct puffs_usermount {
    struct { int (*puffs_fs_statvfs)(struct puffs_usermount *,
        struct puffs_statvfs *); } pu_ops;
};
static struct puffs_usermount mount, *global_pu = &mount;
#define lpuffs_debug(...) ((void)0)
struct puffs_kargs { struct statvfs pa_svfsb; };
"""
probe = """
static int fill(struct puffs_usermount *pu, struct puffs_statvfs *st)
{
    assert(pu == global_pu && st->f_bfree == 0 && st->f_owner == 0);
    st->f_bsize = 4096;
    st->f_blocks = UINT64_C(0x100000002);
    st->f_bfree = 234;
    st->f_flag = 1;
    st->f_owner = 33;
    st->f_fsidx.val[1] = 77;
    memcpy(st->f_fstypename, "puffs", 6);
    return 0;
}
static int fail(struct puffs_usermount *pu, struct puffs_statvfs *st)
{
    (void)pu;
    st->f_bsize = 999;
    return EIO;
}
int main(void)
{
    struct statvfs result;
    struct puffs_kargs args = {0};
    memset(&result, 0, sizeof(result));
    initialize(&args);
    assert(args.pa_svfsb.f_bsize == DEV_BSIZE);
    assert(args.pa_svfsb.f_namemax == MAXNAMLEN);
    assert(args.pa_svfsb.f_flag == 0 && args.pa_svfsb.f_blocks == 0);
    mount.pu_ops.puffs_fs_statvfs = fill;
    assert(fs_statvfs(&result) == OK);
    assert(result.f_bsize == 4096 && result.f_blocks == UINT64_C(0x100000002));
    assert(result.f_bfree == 234 && result.f_owner == 33);
    assert(result.f_flag == (1 | ST_NOTRUNC) && result.f_fsidx.val[1] == 77);
    assert(strcmp(result.f_fstypename, "puffs") == 0);
    mount.pu_ops.puffs_fs_statvfs = fail;
    assert(fs_statvfs(&result) == EINVAL && result.f_bsize == 4096);
    mount.pu_ops.puffs_fs_statvfs = NULL;
    assert(fs_statvfs(&result) == EINVAL);
    return 0;
}
"""
initialization = ("static void initialize(struct puffs_kargs *arg) {\n" +
                  decl + "\npargs = arg;\n" + lines + "\n}\n")
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "probe.c"
    path.write_text(shim + stat + "\n" + msg + support + zero +
                    adapter + "\n" + initialization + probe)
    subprocess.run(
        [os.environ.get("CC", "cc"), "-std=c99", "-Wall", "-Wextra",
         "-Werror", "-Wno-unused-parameter",
         "-fsanitize=undefined", "-fno-sanitize-recover=all",
         str(path), "-o", str(Path(tmp) / "probe")], check=True,
    )
    subprocess.run([str(Path(tmp) / "probe")], check=True)
print("PUFFS native statvfs adapter and initialisation OK")
