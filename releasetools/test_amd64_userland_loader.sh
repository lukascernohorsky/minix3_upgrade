#!/bin/sh
# Feed the actual static application headers to MINIX libexec on the host.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 STAGED_HEADERS USERLAND_DIRECTORY" >&2; exit 2; }
inc=$(cd "$1/ELF64" && pwd -P)
dir=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."
export LC_ALL=C
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
. releasetools/x86-native-archive-tools.sh
x86_archive_mode
test "$native_archive" = no
bits=64
x86_archive_model
grep -Fx "ELF64 IPC$MINIX_IPC_PAYLOAD" "$dir/profile"
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -Iminix -Ilib/libc/include \
        -fno-builtin -fno-common -fno-pie -fno-pic -fno-stack-protector \
        -std=gnu99 -Wformat -Werror -O2 -ffunction-sections -fdata-sections "$@"
}
compile -c minix/lib/libexec/exec_elf.c -o "$work/loader.o"
programs="init sh getty"
if [ "${X86_LOGIN_ROOT:-no}" = yes ]; then programs="$programs rcorder login sleep sysenv expr stty"; fi
case "${X86_STARTUP_UTILITIES:-no}" in
    no) ;;
    yes) test "${X86_LOGIN_ROOT:-no}" = yes || exit 2
         programs="$programs date cat mkdir rm mv chmod hostname sync ps printroot ramdisk mount umount readclock id uname fmt cut wc sysctl fsck fsck_mfs minix-service devmand";;
    *) exit 2;;
esac
. releasetools/amd64_shell_stage_inventory.sh
amd64_check_stage_inventory "$dir" $programs
for program in $programs; do
    elf="$dir/$program.elf"
    size=$(wc -c < "$elf" | tr -d ' ')
    test "$size" -ge 4096
    "${READELF:-readelf}" -hW "$elf" > "$work/header"
    entry=$(awk '/Entry point address:/{print $4}' "$work/header")
    cat > "$work/check.c" <<'C'
#include <minix/type.h>
#include <minix/const.h>
#include <minix/com.h>
#include <sys/param.h>
#include <sys/mman.h>
#include <libexec.h>
#include <stdio.h>
static _Alignas(16) unsigned char hdr[]={
C
    od -An -v -N4096 -tu1 "$elf" | awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/check.c"
    cat >> "$work/check.c" <<'C'
};
static struct libexec_native_image_plan plan;
int main(void)
{
    struct exec_info e={.hdr=(char *)hdr,.hdr_len=sizeof hdr,
        .filesize=FILE_BYTES,.stack_high=0x70000000,.stack_size=64*1024};
    if (sizeof hdr!=4096 || libexec_native_prepare_image(&e,&plan)!=0 ||
        plan.pc!=ENTRY || !plan.heap_floor || plan.count<2) return 1;
    size_t pages=(plan.stack_high-plan.stack_low)/4096;
    for (size_t i=0;i<plan.count;i++) {
        const struct libexec_native_segment *s=&plan.segment[i];
        if (s->end<=s->base || (s->prot&(PROT_WRITE|PROT_EXEC))==(PROT_WRITE|PROT_EXEC)) return 2;
        pages+=(s->end-s->base)/4096;
    }
    printf("%lu segments, %lu pages including test stack, entry 0x%lx\n",
        (unsigned long)plan.count,(unsigned long)pages,(unsigned long)plan.pc);
    hdr[0]=0;
    return libexec_native_prepare_image(&e,&plan)==0;
}
C
    compile "-DFILE_BYTES=$size" "-DENTRY=$entry" -c "$work/check.c" -o "$work/check.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/check.o" "$work/loader.o" -o "$work/check"
    printf 'Host libexec preflight %s: ' "$program"
    "$work/check"
done
