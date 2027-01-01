#!/bin/sh
# Actual partition & mkfs production sources on disposable regular images.
# Ordinary I/O failures are supplied only by test-linked syscall wrappers.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/host.h" <<'C'
#include <sys/param.h>
#include <inttypes.h>
#if defined(__linux__)
#include <sys/sysmacros.h>
#endif
#ifndef __dead
#define __dead __attribute__((noreturn))
#endif
#ifndef __printflike
#define __printflike(a,b) __attribute__((format(printf,a,b)))
#endif
#ifndef __UNCONST
#define __UNCONST(a) ((void *)(unsigned long)(const void *)(a))
#endif
C
cat > "$work/io.c" <<'C'
#include <sys/types.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int __real_fsync(int);
int __real_close(int);
ssize_t __real_read(int,void *,size_t);
ssize_t __real_write(int,const void *,size_t);
static int mode(const char *want)
{
    const char *selected=getenv("INSTALL_IO_TEST");
    return selected && !strcmp(selected,want);
}
int __wrap_fsync(int fd)
{
    static unsigned calls;
    ++calls;
    fprintf(stderr,"fixture flush %u\n",calls);
    if ((mode("flush1") && calls==1) || (mode("flush2") && calls==2)) {
        errno=EIO; return -1;
    }
    return __real_fsync(fd);
}
int __wrap_close(int fd)
{
    int flags=fcntl(fd,F_GETFL);
    int r=__real_close(fd);
    if (r==0 && fd>2 && flags>=0 && (flags&O_ACCMODE)!=O_RDONLY &&
        mode("close-write")) { errno=EIO; return -1; }
    return r;
}
ssize_t __wrap_read(int fd,void *buf,size_t n)
{
    if (fd>2 && ((mode("short-table-read") && n==64) ||
                 (mode("short-signature-read") && n==2)))
        return __real_read(fd,buf,n-1);
    return __real_read(fd,buf,n);
}
ssize_t __wrap_write(int fd,const void *buf,size_t n)
{
    if (fd>2 && ((mode("short-table-write") && n==64) ||
                 (mode("short-signature-write") && n==2)))
        return __real_write(fd,buf,n-1);
    return __real_write(fd,buf,n);
}
C
# Native target-header/object qualification is separate from these local
# host executions of the real tools; no host filesystem device is opened.
build()
{
    flags=$1
    wrap="-Wl,--wrap=fsync,--wrap=close,--wrap=read,--wrap=write"
    "${CC:-cc}" -std=gnu99 -O2 $flags -include "$work/host.h" \
        "$root/minix/commands/partition/partition.c" "$work/io.c" $wrap -o "$work/partition"
    "${CC:-cc}" -std=gnu99 -O2 $flags -include "$work/host.h" \
        -I"$root/minix/usr.sbin/mkfs.mfs/v3" \
        "$root/minix/usr.sbin/mkfs.mfs/mkfs.c" "$work/io.c" $wrap -o "$work/mkfs"
}
fail()
{
    if "$@" > out 2> err; then
        echo "unexpected installer success: $*" >&2
        exit 1
    fi
}
trial()
(
    cd "$work"
    # Private 128 KiB whole-disk file; boot prefix and tail must survive.
    dd if=/dev/zero of=blank bs=512 count=256 2>/dev/null
    printf 'MINIX BOOT PREFIX' | dd of=blank bs=1 conv=notrunc 2>/dev/null
    printf 'MINIX DISK TAIL' | dd of=blank bs=1 seek=131056 conv=notrunc 2>/dev/null
    cp blank disk
    "$work/partition" -m disk 8 81:128 > out 2> err
    test "$(grep -c '^fixture flush ' err)" = 1
    test "$(od -An -v -tx1 -j 450 -N 1 disk | tr -d ' \n')" = 81
    test "$(od -An -v -tx1 -j 454 -N 8 disk | tr -d ' \n')" = 0800000080000000
    test "$(od -An -v -tx1 -j 510 -N 2 disk | tr -d ' \n')" = 55aa
    dd if=disk of=prefix bs=1 count=446 2>/dev/null
    dd if=blank of=expected-prefix bs=1 count=446 2>/dev/null
    cmp prefix expected-prefix
    cp disk partitioned
    "$work/partition" -mn disk 8 81:exist > out 2> err
    test ! -s err
    cmp disk partitioned
    for mode in short-table-read short-signature-read; do
        fail env INSTALL_IO_TEST="$mode" "$work/partition" -mn disk 8 81:exist
        cmp disk partitioned
    done
    for mode in short-table-write short-signature-write flush1 close-write; do
        cp blank failure
        fail env INSTALL_IO_TEST="$mode" "$work/partition" -m failure 8 81:128
        # A failed write/flush is not promised to be atomic.
    done
    printf 'MINIX installer filesystem fixture\n' > payload
    cat > proto <<'PROTO'
boot
16 32
d--755 0 0
 marker ---644 0 0 payload
$
PROTO
    rm -f standalone
    "$work/mkfs" -T 1700000000 -B 4096 standalone proto > out 2> err
    test "$(grep -c '^fixture flush ' err)" = 2
    test "$(wc -c < standalone | tr -d ' ')" = 65536
    test "$(od -An -v -tx1 -j 1048 -N 2 standalone | tr -d ' \n')" = 5a4d
    # Independently decode root and file inodes, directory entry and data
    # (both map blocks, then 64-byte inodes, little-endian MFS v3).
    le32()
    {
        set -- $(od -An -v -tu1 -j "$1" -N 4 standalone)
        test "$#" = 4
        echo "$(($1 + ($2 << 8) + ($3 << 16) + ($4 << 24)))"
    }
    root_zone=$(le32 $((4*4096+24)))
    file_zone=$(le32 $((4*4096+64+24)))
    file_size=$(le32 $((4*4096+64+8)))
    test "$root_zone" -ge 5 && test "$root_zone" -lt 16
    test "$file_zone" -ge 5 && test "$file_zone" -lt 16
    test "$file_zone" != "$root_zone"
    test "$(le32 $((root_zone*4096+128)))" = 2
    test "$(dd if=standalone bs=1 skip=$((root_zone*4096+132)) count=6 2>/dev/null)" = marker
    test "$file_size" = "$(wc -c < payload | tr -d ' ')"
    dd if=standalone of=readback bs=1 skip=$((file_zone*4096)) count="$file_size" 2>/dev/null
    cmp payload readback
    "$work/mkfs" -T 1700000000 -B 4096 -I 4096 disk proto > out 2> err
    test "$(cat out)" = 65536
    test "$(grep -c '^fixture flush ' err)" = 2
    dd if=disk of=inner bs=4096 skip=1 count=16 2>/dev/null
    cmp standalone inner
    dd if=disk of=prefix bs=4096 count=1 2>/dev/null
    dd if=partitioned of=expected-prefix bs=4096 count=1 2>/dev/null
    cmp prefix expected-prefix
    dd if=disk of=tail bs=4096 skip=17 2>/dev/null
    dd if=partitioned of=expected-tail bs=4096 skip=17 2>/dev/null
    cmp tail expected-tail
    # Match the exact guest formatter fragment on a local ordinary file.
    # This host test does not execute the native fsck or target binaries.
    mkdir -p guest-host
    (
        cd guest-host
        printf '%s\n' 'MINIX native installer fixture' > install-payload
        printf '%s\n' boot '8 16' 'd--755 1001 1001' \
            'marker ---644 1001 1001 install-payload' '$' > install-proto
        rm -f "$work/reference.mfs"
        "$work/mkfs" -T 1700000000 -B 4096 "$work/reference.mfs" install-proto > out 2> err
        rm install-payload install-proto
        cp "$work/mkfs" "$work/mkfs_mfs"
        cp "$(command -v cmp)" "$work/cmp"
        awk '/^reason=INSTALL_MFS_CREATE$/ {p=1} /^reason=INSTALL_MFS_FSCK$/ {p=0;n++} p {print} END {if(n!=1)exit 1}' \
            "$root/releasetools/amd64_transfer/archiveqa.sh" | sed "s@/archiveqa/@$work/@g" > fragment
        sh -eu fragment
        # The fragment runs in a child shell and must have produced the
        # complete ordinary image; independent host cmp repeats readback.
        set -- .installqa-*/private.mfs
        test "$#" -eq 1
        cmp "$1" "$work/reference.mfs"
        rm -r .installqa-*
    )
    for mode in flush1 flush2 close-write; do
        cp partitioned failure
        fail env INSTALL_IO_TEST="$mode" "$work/mkfs" -T 1700000000 -B 4096 -I 4096 failure proto
        test ! -s out
        case "$mode" in
            flush1) grep -Fq 'media-test flush' err;;
            flush2) grep -Fq 'final flush' err;;
            close-write) grep -Fq 'mkfs: close' err;;
        esac
    done
)
for mode in normal ubsan; do
    flags=
    [ "$mode" = normal ] || flags='-fsanitize=undefined -fno-sanitize-recover=all'
    build "$flags"
    trial
    echo "PASS: $mode real host partition/MFS insertion, prefix/tail preservation and metadata I/O error status"
done
