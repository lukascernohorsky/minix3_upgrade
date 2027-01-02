#!/bin/sh
# Actual read-only root locator on ordinary private image files, never a
# physical device. Test-only adapters map the fixed device names to fixtures.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/adapter.h" <<'C'
#include <fcntl.h>
#include <unistd.h>
int fixture_open(const char *,int,...);
int fixture_close(int);
#define open fixture_open
#define close fixture_close
C
cat > "$work/io.c" <<'C'
#include <sys/types.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static int watched=-1;
int fixture_open(const char *path,int flags,...)
{
    char local[1024];
    const char *dir=getenv("ROOT_ID_FIXTURE");
    if (!dir || (flags&O_ACCMODE)!=O_RDONLY) { errno=EPERM; return -1; }
    if (strlen(path)==9 && !memcmp(path,"/dev/c",6) &&
        (path[6]=='0' || path[6]=='1') && path[7]=='d' && path[8]>='0' && path[8]<='7') {
        int n=snprintf(local,sizeof(local),"%s/slot%c%c.img",dir,path[6],path[8]);
        if(n<0 || (size_t)n>=sizeof(local)) {errno=ENAMETOOLONG;return -1;}
    } else {
        /* The offline -G reader can only access the exact test image. */
        int n=snprintf(local,sizeof(local),"%s/offline.img",dir);
        if(n<0 || (size_t)n>=sizeof(local) || strcmp(path,local)) {errno=EPERM;return -1;}
    }
    int fd=open(local,flags);
    if(fd>=0 && getenv("ROOT_ID_CLOSE_FAIL")) watched=fd;
    return fd;
}
int fixture_close(int fd)
{
    int r=close(fd);
    if (r==0 && fd==watched) {
        watched=-1;
        fputs("fixture injected close failure\n",stderr);
        errno=EIO; return -1;
    }
    return r;
}
C
for mode in normal ubsan; do
    flags='-D_FORTIFY_SOURCE=2'
    [ "$mode" = normal ] || flags="$flags -fsanitize=undefined -fno-sanitize-recover=all"
    "${CC:-cc}" -std=gnu99 -O2 $flags -c "$work/io.c" -o "$work/io.o"
    for src in cdprobe gpt; do
        "${CC:-cc}" -std=gnu99 -O2 $flags -I"$root/minix/include" -include "$work/adapter.h" \
            -c "minix/commands/cdprobe/$src.c" -o "$work/$src.o"
    done
    "${CC:-cc}" $flags "$work/cdprobe.o" "$work/gpt.o" "$work/io.o" -o "$work/cdprobe"
    "${CC:-cc}" -std=gnu99 -O2 $flags -I"$root/minix/include" \
      minix/commands/gptsetup/gptsetup.c -o "$work/gptsetup"
    "${CC:-cc}" -std=gnu99 -O2 $flags minix/commands/partition/partition.c -o "$work/partition"
    export ROOT_ID_FIXTURE="$work"
    reject()
    {
        if "$@" > "$work/out" 2> "$work/err"; then
            echo "unexpected root-locator success: $*" >&2; exit 1
        fi
        test ! -s "$work/out"
        if [ "$1" = env ]; then
            grep -Fxq 'fixture injected close failure' "$work/err"
        fi
    }
    # Clean MBR with real partition tool and exact ordinary disk identity.
    rm -f "$work"/slot*.img "$work/offline.img"
    dd if=/dev/zero of="$work/slot00.img" bs=512 count=256 2>/dev/null
    "$work/partition" -m "$work/slot00.img" 8 81:128 EF:64 >/dev/null
    printf '\022\064\126\170' | dd of="$work/slot00.img" bs=1 seek=440 conv=notrunc 2>/dev/null
    test "$("$work/cdprobe" -M 12345678)" = /dev/c0d0p0s0
    mv "$work/slot00.img" "$work/slot03.img"
    test "$("$work/cdprobe" -M 12345678)" = /dev/c0d3p0s0
    reject env ROOT_ID_CLOSE_FAIL=yes "$work/cdprobe" -M 12345678
    cp "$work/slot03.img" "$work/slot01.img"
    reject "$work/cdprobe" -M 12345678
    rm "$work/slot01.img" "$work/slot03.img"

    # Actual GPT installer tool creates a valid sparse whole-disk file.
    # No external command is passed to the guest or physical disk opened.
    truncate -s 512M "$work/slot00.img"
    set -- $("$work/gptsetup" create "$work/slot00.img" 128 64 128 "$work/slot00.img")
    test "$#" -eq 5
    guid=$5
    test "$("$work/cdprobe" -P "$guid")" = /dev/c0d0p1
    mv "$work/slot00.img" "$work/slot03.img"
    test "$("$work/cdprobe" -P "$guid")" = /dev/c0d3p1
    reject env ROOT_ID_CLOSE_FAIL=yes "$work/cdprobe" -P "$guid"
    mv "$work/slot03.img" "$work/offline.img"
    test "$("$work/cdprobe" -G "$work/offline.img" 1048576 "$guid")" = '2048 131072'
    reject env ROOT_ID_CLOSE_FAIL=yes "$work/cdprobe" -G "$work/offline.img" 1048576 "$guid"
    # Two local directory entries referring to the same valid image model
    # a duplicate disk identity without making another 512 MiB copy.
    mv "$work/offline.img" "$work/slot03.img"
    ln "$work/slot03.img" "$work/slot01.img"
    reject "$work/cdprobe" -P "$guid"
    rm "$work/slot01.img" "$work/slot03.img"
    echo "PASS: $mode real root locator selects unique moved MBR/GPT disk, refuses duplicates and close errors"
done
