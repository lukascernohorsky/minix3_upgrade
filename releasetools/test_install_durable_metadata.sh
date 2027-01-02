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
#ifdef INSTALL_TEST_ADAPTERS
/* Include the real declarations first. Compiler-specific fortified
 * aliases must not route ordinary fixture I/O around this boundary. */
#include <unistd.h>
int fixture_fsync(int);
int fixture_close(int);
ssize_t fixture_read(int,void *,size_t);
ssize_t fixture_write(int,const void *,size_t);
#define fsync fixture_fsync
#define close fixture_close
#define read fixture_read
#define write fixture_write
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
static int mode(const char *want)
{
    const char *selected=getenv("INSTALL_IO_TEST");
    return selected && !strcmp(selected,want);
}
static void injected(void)
{
    fprintf(stderr,"fixture injected %s\n",getenv("INSTALL_IO_TEST"));
}
int fixture_fsync(int fd)
{
    static unsigned calls;
    ++calls;
    fprintf(stderr,"fixture flush %u\n",calls);
    if ((mode("flush1") && calls==1) || (mode("flush2") && calls==2)) {
        injected(); errno=EIO; return -1;
    }
    return fsync(fd);
}
int fixture_close(int fd)
{
    int flags=fcntl(fd,F_GETFL);
    int r=close(fd);
    if (r==0 && fd>2 && flags>=0 && (flags&O_ACCMODE)!=O_RDONLY &&
        mode("close-write")) { injected(); errno=EIO; return -1; }
    return r;
}
ssize_t fixture_read(int fd,void *buf,size_t n)
{
    if (fd>2 && ((mode("short-table-read") && n==64) ||
                 (mode("short-signature-read") && n==2))) {
        injected(); return read(fd,buf,n-1);
    }
    return read(fd,buf,n);
}
ssize_t fixture_write(int fd,const void *buf,size_t n)
{
    if (fd>2 && ((mode("short-table-write") && n==64) ||
                 (mode("short-signature-write") && n==2))) {
        injected(); return write(fd,buf,n-1);
    }
    return write(fd,buf,n);
}
C
# Native target-header/object qualification is separate from these local
# host executions of the real tools; no host filesystem device is opened.
build()
{
    flags=$1
    "${CC:-cc}" -std=gnu99 -O2 $flags -c "$work/io.c" -o "$work/io.o"
    "${CC:-cc}" -std=gnu99 -O2 $flags -DINSTALL_TEST_ADAPTERS=1 -include "$work/host.h" \
        -c "$root/minix/commands/partition/partition.c" -o "$work/partition.o"
    "${CC:-cc}" -std=gnu99 -O2 $flags -DINSTALL_TEST_ADAPTERS=1 -include "$work/host.h" \
        -I"$root/minix/usr.sbin/mkfs.mfs/v3" \
        -c "$root/minix/usr.sbin/mkfs.mfs/mkfs.c" -o "$work/mkfs.o"
    "${CC:-cc}" $flags "$work/partition.o" "$work/io.o" -o "$work/partition"
    "${CC:-cc}" $flags "$work/mkfs.o" "$work/io.o" -o "$work/mkfs"
    # Use the actual MINIX AMD64 cmp sources, not the host's cmp binary.
    # Host libc is still distinct; the guest run remains mandatory.
    "${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror $flags -Dlint -D__minix \
        -include "$work/host.h" "$root/usr.bin/cmp/cmp.c" \
        "$root/usr.bin/cmp/regular.c" "$root/usr.bin/cmp/special.c" \
        "$root/usr.bin/cmp/misc.c" -o "$work/cmp"
    # Exercise the identical mapping program in the extracted shell fixture,
    # still using host libc; target link and execution are separate gates.
    "${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -O2 $flags \
        "$root/releasetools/test_amd64_file_mmap.c" -o "$work/file_mmap"
    "${NM:-nm}" -u "$work/cmp" > "$work/cmp-imports"
    if grep -Eq '(^|[[:space:]])(mmap|munmap)(@|$)' "$work/cmp-imports"; then
        echo 'AMD64 cmp must not depend on unqualified file mmap' >&2
        exit 1
    fi
}
fail()
{
    if "$@" > out 2> err; then
        echo "unexpected installer success: $*" >&2
        exit 1
    fi
    # A nonzero program exit cannot pass unless the exact intended fault
    # actually reached the real code under test.
    test "$1" = env
    grep -Fxq "fixture injected ${2#INSTALL_IO_TEST=}" err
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
        awk '/^reason=INSTALL_MFS_CREATE$/ {p=1} /^reason=INSTALL_MFS_FSCK$/ {p=0;n++} p {print} END {if(n!=1)exit 1}' \
            "$root/releasetools/amd64_transfer/installerqa.sh" | sed "s@/archiveqa/@$work/@g" > fragment
        sh -eu fragment
        # Verify an ordinary long comparison across the prior mmap chunk
        # size, exact equal files, mismatch, list mode and short EOF.
        dd if=/dev/zero of=long-a bs=4096 count=257 2>/dev/null
        cp long-a long-b
        "$work/cmp" long-a long-b
        printf x | dd of=long-b bs=1 seek=1048576 conv=notrunc 2>/dev/null
        if "$work/cmp" -l long-a long-b > cmp-list; then exit 1; else test "$?" -eq 1; fi
        test "$(wc -l < cmp-list)" -eq 1
        grep -Eq '^ *1048577 +0 +170$' cmp-list
        printf 'abc' > short-a
        printf 'abcd' > short-b
        if "$work/cmp" -s short-a short-b; then exit 1; else test "$?" -eq 1; fi
        : > empty-a
        : > empty-b
        "$work/cmp" empty-a empty-b
        # Exercise the exact fixed diagnostic classifier on ordinary
        # comparison output; no private guest bytes are logged.
        awk '/^classify_difference\(\)/ {p=1} p {print} p&&/^}/ {n++;p=0} END {if(n!=1)exit 1}' \
            "$root/releasetools/amd64_transfer/installerqa.sh" > classifier
        . ./classifier
        for spec in '1025 SUPER' '8193 BITMAP' '16400 INODE_TIME' '20481 DIRECTORY' '24577 PAYLOAD'; do
            set -- $spec
            printf 'stdin reference differ: char %s, line 1\n' "$1" > comparison
            classify_difference comparison
            test "$reason" = "INSTALL_MFS_CMP_$2"
        done
        awk '/^classify_regular_failure\(\)/ {p=1} p {print} p&&/^}/ {n++;p=0} END {if(n!=1)exit 1}' \
            "$root/releasetools/amd64_transfer/installerqa.sh" > regular-classifier
        . ./regular-classifier
        for spec in 'fstat private.mfs:FSTAT_PRIVATE' 'fstat /archiveqa/reference.mfs:FSTAT_REFERENCE' \
            'fdopen private.mfs:FDOPEN_PRIVATE' 'fdopen /archiveqa/reference.mfs:FDOPEN_REFERENCE' \
            'open private.mfs:OPEN_PRIVATE' 'open /archiveqa/reference.mfs:OPEN_REFERENCE' \
            'read private.mfs:READ_PRIVATE' 'read /archiveqa/reference.mfs:READ_REFERENCE'; do
            printf '\nother diagnostic\ncmp: %s: ordinary error' "${spec%:*}" > comparison
            classify_regular_failure 2 comparison
            test "$reason" = "INSTALL_MFS_CMP_${spec##*:}"
        done
        printf '%s\n' 'cmp: read /archiveqa/reference.mfs: Bad address' > comparison
        classify_regular_failure 2 comparison
        test "$reason" = INSTALL_MFS_CMP_READ_REFERENCE_ADDRESS
        printf '%s\n' 'cmp: read /archiveqa/reference.mfs: Cannot allocate memory' > comparison
        classify_regular_failure 2 comparison
        test "$reason" = INSTALL_MFS_CMP_READ_REFERENCE_MEMORY
        printf '%s\n' 'cmp: read /archiveqa/reference.mfs: Input/output error' > comparison
        classify_regular_failure 2 comparison
        test "$reason" = INSTALL_MFS_CMP_READ_REFERENCE_IO
        printf '%s\n' 'cmp: read /archiveqa/reference.mfs: Bad file descriptor' > comparison
        classify_regular_failure 2 comparison
        test "$reason" = INSTALL_MFS_CMP_READ_REFERENCE_BADFD
        printf '%s\n' 'cmp: read /archiveqa/reference.mfs: Invalid argument' > comparison
        classify_regular_failure 2 comparison
        test "$reason" = INSTALL_MFS_CMP_READ_REFERENCE_ARGUMENT
        printf '%s\n' 'cmp: read /archiveqa/reference.mfs: Operation not supported' > comparison
        classify_regular_failure 2 comparison
        test "$reason" = INSTALL_MFS_CMP_READ_REFERENCE_UNSUPPORTED
        : > comparison
        classify_regular_failure 1 comparison
        test "$reason" = INSTALL_MFS_CMP_REGULAR_DIFFER
        classify_regular_failure 2 comparison
        test "$reason" = INSTALL_MFS_CMP_EMPTY_LOG
        printf 'unclassified error\n' > comparison
        classify_regular_failure 2 comparison
        test "$reason" = INSTALL_MFS_CMP_REGULAR_ERROR
        classify_regular_failure 3 comparison
        test "$reason" = INSTALL_MFS_CMP_REGULAR_STATUS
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
    flags='-D_FORTIFY_SOURCE=2'
    [ "$mode" = normal ] || flags="$flags -fsanitize=undefined -fno-sanitize-recover=all"
    build "$flags"
    trial
    sh "$root/releasetools/test_amd64_split_fixture_layout.sh" "$work/mkfs"
    echo "PASS: $mode real host partition/MFS insertion, prefix/tail preservation and metadata I/O error status"
done
