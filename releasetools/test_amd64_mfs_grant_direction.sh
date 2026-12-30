#!/bin/sh
# Exercise the exact native MFS grant direction policy with inert data.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat >"$tmp/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
enum {REQ_READ=1,REQ_WRITE,REQ_STAT,REQ_RDLINK,REQ_GETDENTS};
enum {VFS_READ=10,VFS_WRITE,VFS_STAT,VFS_LSTAT,VFS_FSTAT,VFS_READLINK,VFS_GETDENTS};
C
awk '/^boot_mfs_grant_direction\(/ {p=1;print "static int"} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_copy.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
int main(void)
{
    assert(boot_mfs_grant_direction(REQ_WRITE,VFS_WRITE,1,0));
    assert(!boot_mfs_grant_direction(REQ_WRITE,VFS_WRITE,0,0));
    assert(!boot_mfs_grant_direction(REQ_WRITE,VFS_READ,1,0));
    assert(!boot_mfs_grant_direction(REQ_WRITE,VFS_WRITE,1,1));
    assert(!boot_mfs_grant_direction(REQ_READ,VFS_WRITE,1,0));
    assert(!boot_mfs_grant_direction(REQ_READ,VFS_READ,1,0));
    assert(boot_mfs_grant_direction(REQ_READ,VFS_READ,0,0));
    assert(boot_mfs_grant_direction(REQ_READ,VFS_READ,0,1));
    assert(boot_mfs_grant_direction(REQ_STAT,VFS_FSTAT,0,1));
    assert(boot_mfs_grant_direction(REQ_STAT,VFS_STAT,0,0));
    assert(boot_mfs_grant_direction(REQ_STAT,VFS_LSTAT,0,0));
    assert(boot_mfs_grant_direction(REQ_RDLINK,VFS_READLINK,0,0));
    assert(boot_mfs_grant_direction(REQ_GETDENTS,VFS_GETDENTS,0,0));
    for (int op=REQ_STAT;op<=REQ_GETDENTS;++op)
        assert(!boot_mfs_grant_direction(op,VFS_WRITE,1,0));
    assert(!boot_mfs_grant_direction(999,VFS_WRITE,1,0));
    assert(!boot_mfs_grant_direction(999,VFS_READ,0,0));
    puts("PASS: native root MFS read/write grant direction, ordinary users only for writes");
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
