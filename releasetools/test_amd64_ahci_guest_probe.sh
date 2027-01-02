#!/bin/sh
# Execute the actual guest branch against one regular scratch file through
# controlled block-device metadata/flush adapters. No real device or QEMU.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$work/include/minix" "$work/include/sys"
cat > "$work/include/minix/partition.h" <<'HEADER'
#ifndef TEST_PART_GEOM_H
#define TEST_PART_GEOM_H
#include <stdint.h>
typedef uint64_t u64_t;
struct part_geom { u64_t base, size; };
#endif
HEADER
cat > "$work/include/sys/ioc_disk.h" <<'HEADER'
#define DIOCGETP 1001UL
#define DIOCFLUSH 1002UL
HEADER
cat > "$work/guest.c" <<'C'
#define _POSIX_C_SOURCE 200809L
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/ioctl.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <minix/partition.h>
#include <sys/ioc_disk.h>

static int read_only, opened, writes, flushes, geometry;
static int fixture_open(const char *path, int flags, ...)
{
    if (strcmp(path, "/dev/c0d0") || opened++ ||
        flags != ((read_only ? O_RDONLY : O_RDWR) | O_NOFOLLOW)) {
        errno = EINVAL;
        return -1;
    }
    if (getenv("NO_DEVICE")) { errno = ENXIO; return -1; }
    return open(getenv("FIXTURE_IMAGE"), flags);
}
static int fixture_stat(int fd, struct stat *st)
{
    if (fstat(fd, st) || !S_ISREG(st->st_mode)) return -1;
    st->st_mode = (st->st_mode & 0777) | 0060000; /* S_IFBLK */
    return 0;
}
static ssize_t fixture_write(int fd, const void *buf, size_t n, off_t off)
{
    if (read_only || geometry != 1) abort();
    ++writes;
    return pwrite(fd, buf, n, off);
}
static int fixture_ioctl(int fd, unsigned long req, ...)
{
    if (req == DIOCGETP) {
        va_list ap;
        struct part_geom *g;
        struct stat st;
        ++geometry;
        if (getenv("FAIL_GEOMETRY")) { errno = EIO; return -1; }
        va_start(ap, req);
        g = va_arg(ap, struct part_geom *);
        va_end(ap);
        if (fstat(fd, &st)) return -1;
        g->base = getenv("BAD_GEOMETRY") ? 512 : 0;
        g->size = (u64_t)st.st_size;
        return 0;
    }
    if (req == DIOCFLUSH) {
        if (read_only || writes != 2 || ++flushes != 1) abort();
        if (getenv("FAIL_FLUSH")) { errno = EIO; return -1; }
        return fsync(fd);
    }
    abort();
}
#define __minix 1
#define open fixture_open
#define fstat fixture_stat
#define pwrite fixture_write
#define ioctl fixture_ioctl
#define main actual_probe
#include "amd64_ahci_data_probe.c"
#undef main
#undef open
#undef fstat
#undef pwrite
#undef ioctl
int main(int argc, char **argv)
{
    int rc;
    read_only = argc == 4 && (!strcmp(argv[1], "--verify-only") ||
        !strcmp(argv[1], "--check-only"));
    rc = actual_probe(argc, argv);
    if (!rc && (opened != 1 || geometry != 1 ||
        writes != (read_only ? 0 : 2) ||
        flushes != (read_only ? 0 : 1))) abort();
    return rc;
}
C
cc=${CC:-cc}
"$cc" -std=c17 -Wall -Wextra -Werror -pedantic -O2 \
    -I"$work/include" -I"$root/releasetools" "$work/guest.c" -o "$work/guest"
"$cc" -std=c17 -Wall -Wextra -Werror -pedantic -O2 \
    releasetools/amd64_ahci_data_probe.c -o "$work/host"
nonce=0123456789abcdef0123456789abcdef
export FIXTURE_IMAGE="$work/scratch.img"
host() { "$work/host" "$@" "$FIXTURE_IMAGE" "$nonce"; }
guest() { "$work/guest" "$@" /dev/c0d0 "$nonce"; }
fresh() { rm -f "$FIXTURE_IMAGE"; host create; }
reject() {
    rc=0
    guest "$@" > "$work/log" 2>&1 || rc=$?
    if [ "$rc" -ne 1 ] ||
        grep -Eq '^MINIX_AHCI_(INITIAL_READ|PERSISTED_READ|READ_WRITE_FLUSH)_OK$' "$work/log"; then
        echo "Unexpected guest probe success: $*" >&2
        exit 1
    fi
}
fresh
reject --verify-only
host verify-empty
cp "$FIXTURE_IMAGE" "$work/empty.img"
NO_DEVICE=1 reject --check-only
grep -Fq 'AHCI scratch open:' "$work/log"
FAIL_GEOMETRY=1 reject --check-only
grep -Fq 'AHCI scratch DIOCGETP:' "$work/log"
BAD_GEOMETRY=1 reject --check-only
grep -Fq 'AHCI scratch geometry not verified' "$work/log"
guest --check-only > "$work/log"
grep -Fxq MINIX_AHCI_INITIAL_READ_OK "$work/log"
cmp "$FIXTURE_IMAGE" "$work/empty.img"
BAD_GEOMETRY=1 reject
host verify-empty
guest > "$work/log"
grep -Fxq MINIX_AHCI_READ_WRITE_FLUSH_OK "$work/log"
host verify
cp "$FIXTURE_IMAGE" "$work/before.img"
guest --verify-only > "$work/log"
grep -Fxq MINIX_AHCI_PERSISTED_READ_OK "$work/log"
cmp "$FIXTURE_IMAGE" "$work/before.img"
reject --check-only
cmp "$FIXTURE_IMAGE" "$work/before.img"
BAD_GEOMETRY=1 reject --verify-only
rc=0
"$work/guest" --verify-only /dev/c0d0 fedcba9876543210fedcba9876543210 > "$work/log" 2>&1 || rc=$?
test "$rc" -eq 1
if grep -Eq '^MINIX_AHCI_(INITIAL_READ|PERSISTED_READ|READ_WRITE_FLUSH)_OK$' "$work/log"; then exit 1; fi
reject
cmp "$FIXTURE_IMAGE" "$work/before.img"
printf X | dd of="$FIXTURE_IMAGE" bs=1 seek=9000 conv=notrunc 2>/dev/null
reject --verify-only
fresh
FAIL_FLUSH=1 reject
# An unsuccessful write/flush command must never supply its success receipt;
# subsequent read-only qualification does not replace that receipt.
echo 'PASS: actual guest scratch probe write/flush and independent read-only validation with inert adapters (not actual AHCI)'
