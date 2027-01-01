#!/bin/sh
# Exercise the exact libfsdriver mount/peek/read dispatch in an isolated host
# fixture. No MINIX VM/cache requests or real devices are involved.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/types.h>
typedef int endpoint_t, cp_grant_id_t;
typedef uint32_t u32_t;
typedef struct {
    endpoint_t m_source;
    struct { dev_t device; cp_grant_id_t grant; size_t path_len; unsigned flags; } m_vfs_fs_readsuper;
    struct { ino_t inode; mode_t mode; off_t file_size; uid_t uid; gid_t gid; unsigned flags; } m_fs_vfs_readsuper;
    struct { ino_t inode; off_t seek_pos; size_t nbytes; cp_grant_id_t grant; } m_vfs_fs_readwrite;
    struct { off_t seek_pos; size_t nbytes; } m_fs_vfs_readwrite;
} message;
#include "minix/include/minix/fsdriver.h"
#define __unused __attribute__((unused))
#define OK 0
#define TRUE 1
#define FALSE 0
#define SELF (-1)
#define DS_MAX_KEYLEN 80
#define NONE_MAJOR 0
#define RES_NOFLAGS 000
#define RES_HASPEEK 002
#define RES_64BIT 004
#define VMSF_ONCE 0x01
static int fsdriver_mounted, fsdriver_vmcache;
static dev_t fsdriver_device;
static ino_t fsdriver_root;
static unsigned reads, peeks, cache_sets, cache_clears;
static int fsdriver_getname(endpoint_t ep, cp_grant_id_t grant, size_t len,
    char *label, size_t cap, int not_empty)
{
    assert(ep == 17 && grant == 3 && len == 0 && cap > 0 && !not_empty);
    label[0] = 0;
    return OK;
}
static int vm_set_cacheblock(void *buf, dev_t dev, off_t dev_off, ino_t ino,
    off_t pos, u32_t *flags, int bytes, int setflags)
{
    assert(dev == makedev(0, 1) && dev_off >= 0 && ino == 2 && pos == 0);
    assert(flags != NULL && bytes == 8 && setflags == VMSF_ONCE);
    assert(!memcmp(buf, "data\0\0\0\0", 8));
    cache_sets++;
    return OK;
}
static int vm_clear_cache(dev_t dev)
{
    assert(dev == makedev(0, 1));
    cache_clears++;
    return OK;
}
C
# Copy only complete production functions (exact bodies, no rewrite).
for fn in fsdriver_can_emulate_peek fsdriver_readsuper fsdriver_unmount \
    read_write fsdriver_read builtin_peek fsdriver_peek; do
    awk -v name="$fn" '
        $0 ~ ("^" name "\\(") {if (++found != 1) exit 2; print prev; active=1}
        active {print; if ($0 == "}") active=0}
        {prev=$0}
        END {if (found != 1 || active) exit 3}
    ' minix/lib/libfsdriver/call.c >> "$tmp/test.c"
done
cat >> "$tmp/test.c" <<'C'
static int fake_mount(dev_t dev, unsigned flags,
    struct fsdriver_node *root, unsigned *res)
{
    (void)dev;
    assert(flags == 1);
    memset(root, 0, sizeof(*root));
    root->fn_ino_nr = 1;
    root->fn_mode = S_IFDIR | 0555;
    *res = RES_64BIT;
    return OK;
}
static ssize_t fake_read(ino_t ino, struct fsdriver_data *data,
    size_t bytes, off_t pos, int call)
{
    assert(ino == 2 && pos == 0 && call == FSC_READ && bytes == 8);
    assert(data->size == bytes);
    reads++;
    if (data->endpt == SELF)
        memcpy(data->ptr, "data", 4);
    else
        assert(data->endpt == 17 && data->grant == 4);
    return 4;
}
static ssize_t fake_peek(ino_t ino, struct fsdriver_data *data,
    size_t bytes, off_t pos, int call)
{
    assert(ino == 2 && data == NULL && bytes == 8 && pos == 0 && call == FSC_PEEK);
    peeks++;
    return bytes;
}
static ssize_t fake_bpeek(dev_t dev, struct fsdriver_data *data,
    size_t bytes, off_t pos, int call)
{
    (void)dev; (void)data; (void)bytes; (void)pos; (void)call;
    assert(!"unexpected block peek");
    return ENOSYS;
}
static void mount_fixture(const struct fsdriver *fdp, dev_t dev, unsigned expected)
{
    message in = {0}, out = {0};
    in.m_source = 17;
    in.m_vfs_fs_readsuper.device = dev;
    in.m_vfs_fs_readsuper.grant = 3;
    in.m_vfs_fs_readsuper.flags = 1;
    assert(fsdriver_readsuper(fdp, &in, &out) == OK);
    assert(out.m_fs_vfs_readsuper.flags == expected);
    assert(fsdriver_mounted && fsdriver_device == dev && fsdriver_root == 1);
}
int main(void)
{
    struct fsdriver table = {.fdr_mount=fake_mount, .fdr_read=fake_read,
        .fdr_flags=FSDRIVER_NO_EMULATED_PEEK};
    message in = {0}, out = {0};
    in.m_source = 17;
    in.m_vfs_fs_readwrite.inode = 2;
    in.m_vfs_fs_readwrite.grant = 4;
    in.m_vfs_fs_readwrite.nbytes = 8;
    mount_fixture(&table, makedev(0, 1), RES_64BIT);
    out.m_fs_vfs_readwrite.nbytes = 99;
    assert(fsdriver_peek(&table, &in, &out) == ENOSYS);
    assert(out.m_fs_vfs_readwrite.nbytes == 99 && !reads && !peeks && !cache_sets);
    assert(fsdriver_read(&table, &in, &out) == OK);
    assert(out.m_fs_vfs_readwrite.nbytes == 4 && out.m_fs_vfs_readwrite.seek_pos == 4);
    assert(reads == 1 && !cache_sets);
    assert(fsdriver_unmount(&table, &in, &out) == OK && !cache_clears);
    /* Defaults remain compatible: device-less FS may emulate peek. */
    table.fdr_flags = 0;
    mount_fixture(&table, makedev(0, 1), RES_64BIT | RES_HASPEEK);
    assert(fsdriver_peek(&table, &in, &out) == OK);
    assert(out.m_fs_vfs_readwrite.nbytes == 8 && reads == 2 && cache_sets == 1);
    assert(fsdriver_unmount(&table, &in, &out) == OK && cache_clears == 1);
    /* Block-backed FS with no explicit peek may not emulate it. */
    mount_fixture(&table, makedev(3, 1), RES_64BIT);
    assert(fsdriver_peek(&table, &in, &out) == ENOSYS);
    assert(reads == 2 && cache_sets == 1);
    assert(fsdriver_unmount(&table, &in, &out) == OK && cache_clears == 1);
    /* Opt-out does not disable explicit supported peek callbacks. */
    table.fdr_flags = FSDRIVER_NO_EMULATED_PEEK;
    table.fdr_peek = fake_peek;
    table.fdr_bpeek = fake_bpeek;
    mount_fixture(&table, makedev(0, 1), RES_64BIT | RES_HASPEEK);
    assert(fsdriver_peek(&table, &in, &out) == OK);
    assert(out.m_fs_vfs_readwrite.nbytes == 8 && peeks == 1);
    assert(reads == 2 && cache_sets == 1);
    assert(fsdriver_unmount(&table, &in, &out) == OK && cache_clears == 1);
    puts("PASS: actual fsdriver READSUPER, PEEK and READ dispatch opt-out/default/explicit policy");
    return 0;
}
C
case "${FSDRIVER_UBSAN:-0}" in
  0) set --;;
  1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
  *) exit 2;;
esac
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -Wno-unused-parameter "$@" -I. "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
