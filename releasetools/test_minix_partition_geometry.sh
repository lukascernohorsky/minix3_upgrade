#!/bin/sh
# Actual native partition geometry path, with ordinary local data only.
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
#include <machine/partition.h>
#include <minix/partition.h>
#include <sys/ioctl.h>
#include <sys/ioc_disk.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
extern char *arg0, *device;
extern struct part_entry primary;
extern int heads,sectors,cylinders,pad,mflag;
extern void geometry(void);
static int error_value, scenario, opens, stats, queries, closes;
int *__errno(void) { return &error_value; }
/* Native stdio objects are not host FILEs. Redirect only fixture diagnostics. */
FILE __sF[3];
int __wrap_fprintf(FILE *f,const char *fmt,...)
{
    if(f!=stderr) __builtin_trap();
    va_list ap;va_start(ap,fmt);int r=vprintf(fmt,ap);va_end(ap);return r;
}
int __wrap_open(const char *p,int flags,...)
{
    if(strcmp(p,"ordinary-image") || flags!=O_RDONLY) __builtin_trap();
    opens++;return 17;
}
int fstat(int fd,struct stat *st)
{
    if(fd!=17) __builtin_trap();
    stats++;
    if(scenario==3) { errno=EIO; return -1; }
    memset(st,0,sizeof(*st));
    st->st_mode=scenario==0?S_IFREG:S_IFBLK;
    st->st_size=UINT64_C(0x100000200);
    return 0;
}
int __wrap_ioctl(int fd,unsigned long req,...)
{
    if(fd!=17 || req!=DIOCGETP) __builtin_trap();
    queries++;
    if(scenario==2) { errno=EIO; return -1; }
    va_list ap;va_start(ap,req);
    struct part_geom *p=va_arg(ap,struct part_geom *);
    va_end(ap);
    memset(p,0,sizeof(*p));
    p->base=4096;p->size=UINT64_C(0x200000400);
    p->cylinders=8192;p->heads=64;p->sectors=32;
    return 0;
}
int __wrap_close(int fd)
{
    if(fd!=17) __builtin_trap();
    closes++;return 0;
}
#define CHECK(x) do { if(!(x)) {printf("geometry check %d: %s\n",__LINE__,#x);return 1;} } while(0)
int main(int argc,char **argv)
{
    arg0="partition-fixture"; device="ordinary-image"; mflag=0;
    if(argc==2) {
        if(!strcmp(argv[1],"query-error")) scenario=2;
        else if(!strcmp(argv[1],"stat-error")) scenario=3;
        else return 2;
        geometry();
        return 2; /* actual utility must exit failure, not return */
    }
    for(scenario=0;scenario<2;scenario++) {
        opens=stats=queries=closes=0;
        geometry();
        CHECK(opens==1 && stats==1 && closes==1 && queries==scenario);
        CHECK(primary.lowsec==(scenario==0?0:8));
        CHECK(primary.size==(scenario==0?UINT64_C(0x100000200)/512:UINT64_C(0x200000400)/512));
        CHECK(heads==64 && sectors==32 && pad==(scenario==0));
    }
    puts("PASS: actual native partition regular-file/device geometry");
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
    compile -c minix/commands/partition/partition.c -o "$work/partition-$bits.o"
    readelf -h "$work/partition-$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
    if [ "$bits" = 64 ]; then
        for mode in normal ubsan; do
            flags=
            [ "$mode" = normal ] || flags='-fsanitize=undefined -fno-sanitize-recover=all'
            compile $flags -Dmain=partition_tool_main -c minix/commands/partition/partition.c -o "$work/partition-run.o"
            compile $flags -c "$work/check.c" -o "$work/check.o"
            "$cc" -m64 -no-pie $flags -Wl,--gc-sections,--wrap=open,--wrap=ioctl,--wrap=close,--wrap=fprintf \
                "$work/partition-run.o" "$work/check.o" -o "$work/check"
            "$work/check"
            for failure in query-error stat-error; do
                status=0
                "$work/check" "$failure" > "$work/out" 2> "$work/err" || status=$?
                test "$status" = 1
                grep -Fq 'partition-fixture: ordinary-image:' "$work/out"
            done
        done
    fi
done
