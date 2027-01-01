#!/bin/sh
# Measure production zlib's ordinary default compression workspace, not a
# target memory trace. Keep the bounded native exec reservation sufficient.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
zlib="$root/common/dist/zlib"
sed -n '/^#define[[:space:]]*BUFLEN[[:space:]]/p' "$root/usr.bin/gzip/gzip.c" > "$work/limits.h"
sed -n '/^#define PT64_NATIVE_EXEC_HEAP_BYTES /p' "$root/minix/servers/vm/arch/x86_64/pt64_vm_boot_image.h" >> "$work/limits.h"
test "$(wc -l < "$work/limits.h")" -eq 2
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include "limits.h"
#include "zlib.h"
static size_t requested, calls;
static void *counted(void *opaque,unsigned items,unsigned size){
    (void)opaque;
    size_t n=(size_t)items*size;
    requested+=n; calls++;
    return calloc(items,size);
}
static void released(void *opaque,void *p){(void)opaque;free(p);}
int main(void){
    z_stream s={0};
    s.zalloc=counted; s.zfree=released;
    /* Same production gzip window, memory level and default strategy. */
    assert(deflateInit2(&s,6,Z_DEFLATED,-MAX_WBITS,8,Z_DEFAULT_STRATEGY)==Z_OK);
    size_t total=requested+2*BUFLEN;
    assert(deflateEnd(&s)==Z_OK);
    printf("gzip workspace minimum %zu bytes (%zu zlib allocations), native exec heap %lu bytes\n",
        total,calls,(unsigned long)PT64_NATIVE_EXEC_HEAP_BYTES);
    /* Leave at least 64 KiB for ordinary libc/allocator bookkeeping; the
     * actual target must still demonstrate the whole archive round trip. */
    assert(total+65536<=PT64_NATIVE_EXEC_HEAP_BYTES);
    return 0;
}
C
# Only host compatibility macro; exact NetBSD sys/sys/cdefs.h definition.
"${CC:-cc}" -std=c17 -O2 '-D__UNCONST(a)=((void *)(unsigned long)(const void *)(a))' \
    -I"$zlib" "$work/test.c" "$zlib/deflate.c" "$zlib/trees.c" "$zlib/zutil.c" \
    "$zlib/adler32.c" "$zlib/crc32.c" -o "$work/test"
"$work/test"
