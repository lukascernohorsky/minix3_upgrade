#!/bin/sh
# Execute MINIX libc's real PRNG and SHA-256 with host I/O boundaries.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh releasetools/prepare_x86_model_headers.sh 64 "$work/inc"
for h in fcntl sha2 stdarg stdbool; do
    ln -s "$PWD/sys/sys/$h.h" "$work/inc/$h.h"
done
compile() {
    "${CC:-cc}" -m64 -D__NetBSD__ -D__minix -D_NETBSD_SOURCE -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$work/inc" -Iminix/include -Iinclude -Isys -Icommon/include \
        -isystem "$("${CC:-cc}" -print-file-name=include)" -Ilib/libc/include \
        -fno-builtin -fno-pie -fno-stack-protector -std=gnu99 -Werror -O2 \
        -ffunction-sections -fdata-sections "$@"
}
cat > "$work/fixture.c" <<'C'
#include <sys/types.h>
#include <sys/fcntl.h>
#include <errno.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include "minix_amd64_seed.h"
static int error, mode, opens, reads, closes, sleeps;
int *__errno(void) { return &error; }
int __wrap_open(const char *path, int flags, ...) {
    if (strcmp(path, "/dev/urandom") || flags != O_RDONLY) __builtin_trap();
    ++opens;
    if (mode == 1) { error = ENOENT; return -1; }
    if (mode == 2) { error = EACCES; return -1; }
    return 17;
}
int __wrap_close(int fd) {
    if (fd != 17) __builtin_trap();
    ++closes;
    return 0;
}
ssize_t _read(int fd, void *buf, size_t n) {
    if (fd != 17 || !n) __builtin_trap();
    ++reads;
    if (mode == 3 && reads > 1) return 0;
    if (mode == 4) { error = EAGAIN; return -1; }
    if (n > 8) n = 8;
    memset(buf, reads, n);
    return n;
}
unsigned _sleep(unsigned seconds) {
    if (seconds != 1) __builtin_trap();
    ++sleeps;
    return 0;
}
int _sysctl(const int *name, unsigned len, void *out, size_t *n,
    const void *in, size_t size) {
    return -1;
}
void *_explicit_memset(void *p, int value, size_t n) { return memset(p,value,n); }
extern void _arc4random_buf(void *, size_t);
extern void exit(int);
void __wrap_abort(void) {
    if (opens == 1 && ((mode == 2 && !reads && !closes) ||
        (mode == 3 && reads == 2 && closes == 1) ||
        (mode == 4 && reads == 181 && sleeps == 180 && closes == 1) ||
        (mode == 1 && hardware_seed_available() == SEED_NONE && !reads && !closes)))
        exit(0);
    __builtin_trap();
}
int main(int argc, char **argv) {
    uint8_t a[32], b[32];
    if (argc != 2) return 1;
    mode = argv[1][0] - '0';
    _arc4random_buf(a, sizeof(a));
    _arc4random_buf(b, sizeof(b));
    if (opens != 2 || !memcmp(a,b,sizeof(a))) return 2;
    if (mode == 0) return reads != 8 || closes != 2;
    if (mode == 1 && hardware_seed_available() != SEED_NONE)
        return reads != 0 || closes != 0;
    return 3;
}
C
for profile in amd64-56 amd64-120; do
    ln -sfn "$PWD/minix/include/minix/ipc_abi/$profile/minix" "$work/inc/minix"
    compile -c lib/libc/gen/arc4random.c -o "$work/arc.o"
    compile -c common/lib/libc/hash/sha2/sha2.c -o "$work/sha.o"
    compile -Icommon/lib/libc/gen -c "$work/fixture.c" -o "$work/fixture.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections,--wrap=open,--wrap=close,--wrap=abort \
        "$work/fixture.o" "$work/arc.o" "$work/sha.o" -o "$work/check"
    for mode in 0 1 2 3 4; do "$work/check" "$mode"; done
    echo "PASS: $profile libc device reads, absent node CPU policy, permission, partial EOF and bounded EAGAIN (host)"
done
