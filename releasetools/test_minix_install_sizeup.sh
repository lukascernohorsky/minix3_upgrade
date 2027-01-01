#!/bin/sh
# Actual target-header libc size helper, with local inert syscall boundaries.
set -eu
[ "$#" -eq 1 ] || exit 2
sdk=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cc=${CC:-cc}
cat > "$work/check.c" <<'C'
#include <sys/types.h>
#include <sys/stat.h>
#include <minix/partition.h>
#include <sys/ioctl.h>
#include <sys/ioc_disk.h>
#include <fcntl.h>
#include <errno.h>
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
static int error_value, scenario, opens, stats, queries, closes;
int *__errno(void) { return &error_value; }
int __wrap_open(const char *p,int flags,...)
{
    if(strcmp(p,"ordinary-image") || flags!=O_RDONLY) __builtin_trap();
    opens++;
    if(scenario==5) { errno=ENOENT; return -1; }
    return 17;
}
int fstat(int fd,struct stat *st)
{
    if(fd!=17) __builtin_trap();
    stats++;
    if(scenario==3) { errno=EIO; return -1; }
    memset(st,0,sizeof(*st));
    st->st_mode=(scenario==0 || scenario==4)?S_IFREG:S_IFBLK;
    st->st_size=UINT64_C(0x100000200);
    return 0;
}
int __wrap_ioctl(int fd,unsigned long req,...)
{
    if(fd!=17 || req!=DIOCGETP) __builtin_trap();
    queries++;
    if(scenario==2) { errno=EIO; return -1; }
    va_list ap; va_start(ap,req);
    struct part_geom *p=va_arg(ap,struct part_geom *);
    va_end(ap);
    memset(p,0,sizeof(*p));p->size=UINT64_C(0x200000400);return 0;
}
int __wrap_close(int fd)
{
    if(fd!=17) __builtin_trap();
    closes++;
    if(scenario==4 || scenario==2) { errno=EINTR; return -1; }
    return 0;
}
#define CHECK(x) do { if(!(x)) {printf("sizeup check %d: %s\n",__LINE__,#x);return 1;} } while(0)
int main(void)
{
    for(scenario=0;scenario<6;scenario++) {
        u64_t bytes=UINT64_C(12345);
        opens=stats=queries=closes=0;errno=0;
        int r=minix_sizeup("ordinary-image",&bytes);
        CHECK(opens==1);
        CHECK(stats==(scenario==5?0:1) && closes==(scenario==5?0:1));
        CHECK(queries==(scenario==1 || scenario==2?1:0));
        if(scenario==0) CHECK(r==0 && bytes==UINT64_C(0x100000200));
        else if(scenario==1) CHECK(r==0 && bytes==UINT64_C(0x200000400));
        else {
            CHECK(r==-1 && bytes==UINT64_C(12345));
            CHECK(errno==(scenario==5?ENOENT:scenario==4?EINTR:EIO));
        }
    }
    puts("PASS: actual MINIX sizeup regular-image and device geometry, exact cleanup and first error");
    return 0;
}
C
for bits in 32 64; do
    case "$bits" in 32) arch=i386; ipc=56;; 64) arch=x86_64; ipc=${X86_IPC_PAYLOAD:-56};; esac
    builtin=$("$cc" -m"$bits" -print-file-name=include)
    compile()
    {
        "$cc" -m"$bits" -D__NetBSD__ -D__minix -D_MINIX -D_NETBSD_SOURCE \
            -DMINIX_EXPECTED_IPC_PAYLOAD=$ipc -nostdinc -I"$sdk/ELF$bits" \
            -isystem "$builtin" -Iminix -Ilib/libc/include -I"minix/kernel/arch/$arch/include" \
            -std=gnu99 -Werror -O2 -fno-pie -fno-pic -fno-builtin \
            -ffunction-sections -fdata-sections "$@"
    }
    compile -c minix/lib/libc/sys/sizeup.c -o "$work/sizeup-$bits.o"
    readelf -h "$work/sizeup-$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
    if [ "$bits" = 64 ]; then
        for mode in normal ubsan; do
            flags=
            [ "$mode" = normal ] || flags='-fsanitize=undefined -fno-sanitize-recover=all'
            compile $flags -c minix/lib/libc/sys/sizeup.c -o "$work/sizeup-run.o"
            compile $flags -c "$work/check.c" -o "$work/check.o"
            "$cc" -m64 -no-pie $flags -Wl,--gc-sections,--wrap=open,--wrap=ioctl,--wrap=close \
                "$work/sizeup-run.o" "$work/check.o" -o "$work/check"
            "$work/check"
        done
    fi
done
