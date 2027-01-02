#!/bin/sh
# Link the production VM object set with its real libsys/libexec archives.
# This is an ELF64 relocatable dependency gate, not a VM executable or boot.
# libminc and native VM table operations remain explicit link prerequisites.
set -eu
[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS [--minc-partial-host]" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
case "${X86_STARTUP_UTILITIES:-no}" in
    no) ;;
    yes) test -n "${X86_LOGIN_HASH_FILE:-}" || exit 2;;
    *) exit 2;;
esac
if [ -n "${X86_LOGIN_HASH_FILE:-}" ]; then
    test "${X86_TTY_LINK:-no}" = yes
    test -n "${X86_QUALIFICATION_USERLAND:-}"
    test "$#" -eq 3
    umask 077
fi
x86_archive_mode
if [ "$#" -eq 3 ]; then
    [ "$3" = --minc-partial-host ] && [ "$native_archive" = no ] || exit 2
    partial=yes
else
    partial=no
fi
case "${X86_VM_FORK_CLONE_TRIAL:-no}" in
    no) ;;
    yes) test "$partial" = yes || exit 2;;
    *) echo 'X86_VM_FORK_CLONE_TRIAL must be yes or no' >&2; exit 2;;
esac
x86_archive_check_input "$headers"
bits=64; x86_archive_model
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; emu=$emulation; else label='host-model GCC'; emu=elf_x86_64; fi
inc="$headers/ELF64"
grep -Fx "#define MINIX_IPC_CONFIG_PAYLOAD_BYTES $MINIX_IPC_PAYLOAD" "$inc/minix/ipc_abi_config.h" >/dev/null
vm=minix/servers/vm; sys=minix/lib/libsys; execdir=minix/lib/libexec
query()
{
    directory=$1; shift
    MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$directory" \
        MACHINE=amd64 MACHINE_ARCH=x86_64 NETBSDSRCDIR="$root" MAKECONF=/dev/null USETOOLS=no \
        MKPCI=yes MKCOVERAGE=no USE_LIVEUPDATE=yes USE_SYSDEBUG=yes MINIX_IPC_PAYLOAD="$MINIX_IPC_PAYLOAD" "$@"
}
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -Iminix -Ilib/libc/include \
        -fno-builtin -fno-common -fno-pie -fno-pic -fno-stack-protector \
        -std=gnu99 -Wformat -Werror -O2 "$@"
}
check_static_service_headers()
{
    awk -f "$root/releasetools/x86-static-segments.awk" "$1" || {
        echo "Invalid static service segment or stack flags: $1" >&2
        cat "$1" >&2
        return 1
    }
    echo "PASS: actual ELF64 static service has RW/NX stack and no WX load"
}
check_object()
{
    "${READELF:-readelf}" -h "$1" > "$work/object-header"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/object-header"
    grep -Eq 'Type:[[:space:]]+REL' "$work/object-header"
    grep -F 'Advanced Micro Devices X86-64' "$work/object-header" >/dev/null
}
source_list()
{
    query "$1" -V '${SRCS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) {if($i !~ /^[A-Za-z0-9_]+[.]c$/) exit 2; print $i}}' "$work/raw" > "$2"
    test -s "$2"; sort "$2" | uniq -d > "$work/dupes"; test ! -s "$work/dupes"
}
# Do not alter the production service's library order or claim libminc links.
query "$vm" -V '${LDADD}' > "$work/link-order"
test "$(cat "$work/link-order")" = '-nodefaultlibs -lsys -lexec -lsys -lminc'
mkdir "$work/vm" "$work/sys" "$work/exec"
case "${X86_VM_FILE_MMAP_TRIAL:-no}" in
    no) file_mmap_trial=;;
    yes) test "$partial" = yes || exit 2; file_mmap_trial=-DMINIX_AMD64_NATIVE_FILE_MMAP_TRIAL;;
    *) echo 'X86_VM_FILE_MMAP_TRIAL must be yes or no' >&2; exit 2;;
esac
source_list "$vm" "$work/vm.sources"
test "$(wc -l < "$work/vm.sources")" = 32
test "$(grep -Fxc phys_owner.c "$work/vm.sources")" -eq 1
query "$vm" -V '${OBJS}' > "$work/vm.rawobjs"
awk '{for(i=1;i<=NF;i++) print $i}' "$work/vm.rawobjs" > "$work/vm.objs"
sed 's/\.c$/.o/' "$work/vm.sources" > "$work/vm.expected"
cmp "$work/vm.objs" "$work/vm.expected"
set --
while IFS= read -r name; do
    if [ -f "$vm/$name" ]; then src="$vm/$name"; else src="$vm/arch/x86_64/$name"; fi
    test -f "$src"
    obj="$work/vm/${name%.c}.o"
    compile $file_mmap_trial -I"$vm" -I"$vm/arch/x86_64" -c "$src" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done < "$work/vm.sources"
"$target_ld" -m "$emu" -r "$@" -o "$work/vm.rel"
check_object "$work/vm.rel"
source_list "$sys" "$work/sys.sources"
# Coverage is optional and intentionally disabled; PCI, live update and debug
# objects are the actual NBMake graph. Their runtime behavior is not tested here.
test "$(wc -l < "$work/sys.sources")" = 120
set --
while IFS= read -r name; do
    src=
    for path in "$sys/$name" "$sys/arch/x86_64/$name" "$sys/arch/x86/$name" "$sys/arch/i386/$name"; do
        if [ -f "$path" ]; then src=$path; break; fi
    done
    test -n "$src"; obj="$work/sys/${name%.c}.o"
    compile -I"$sys" -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -DUSE_LIVEUPDATE -DUSE_SYSDEBUG \
        -ffreestanding -c "$src" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done < "$work/sys.sources"
"$target_ar" rcs "$work/libsys.a" "$@"
"$target_ranlib" "$work/libsys.a"
"$target_ar" t "$work/libsys.a" > "$work/sys.members"
sed 's/\.c$/.o/' "$work/sys.sources" > "$work/sys.expected"
cmp "$work/sys.expected" "$work/sys.members"
source_list "$execdir" "$work/exec.sources"
test "$(wc -l < "$work/exec.sources")" = 2
set --
while IFS= read -r name; do
    obj="$work/exec/${name%.c}.o"
    compile -I"$execdir" -ffreestanding -c "$execdir/$name" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done < "$work/exec.sources"
"$target_ar" rcs "$work/libexec.a" "$@"
"$target_ranlib" "$work/libexec.a"
"$target_ar" t "$work/libexec.a" > "$work/exec.members"
sed 's/\.c$/.o/' "$work/exec.sources" > "$work/exec.expected"
cmp "$work/exec.expected" "$work/exec.members"
# Follow the real ordered prefix, deliberately stop before unavailable libminc.
"$target_ld" -m "$emu" -r "$work/vm.rel" "$work/libsys.a" "$work/libexec.a" "$work/libsys.a" -o "$work/vm-support.rel"
check_object "$work/vm-support.rel"
nmtool=${NM:-nm}
"$nmtool" -u -P "$work/vm.rel" > "$work/imports.before"
"$nmtool" -g --defined-only -P "$work/vm.rel" > "$work/vm.defs"
awk '$1=="pt_map_in_range" && $2=="T" {n++} END{exit n!=1}' "$work/vm.defs"
awk '$1=="pt_bind" && $2=="T" {n++} END{exit n!=1}' "$work/vm.defs"
"$nmtool" -u -P "$work/vm-support.rel" > "$work/imports.after"
"$nmtool" -g --defined-only -P "$work/libsys.a" "$work/libexec.a" > "$work/definitions"
awk '$2=="U"{print $1}' "$work/imports.before" | sort -u > "$work/strong.before"
awk '$2=="U"{print $1}' "$work/imports.after" | sort -u > "$work/strong.after"
awk '$2 ~ /^[A-Z]$/ {print $1}' "$work/definitions" | sort -u > "$work/exports"
comm -12 "$work/strong.before" "$work/exports" > "$work/resolvable"
# All direct production imports supplied by these archives must be resolved.
# No fabricated weak stubs; require representative real functions from both.
test -s "$work/resolvable"
for symbol in libexec_native_prepare_image sys_vmctl sys_getinfo sef_startup; do grep -Fxq "$symbol" "$work/resolvable"; done
comm -12 "$work/resolvable" "$work/strong.after" > "$work/unresolved.support"
if [ -s "$work/unresolved.support" ]; then cat "$work/unresolved.support" >&2; exit 1; fi
printf 'PASS: %s ELF64 production VM (payload %s) 32 objects + libsys 120 + libexec 2; %s direct imports resolved\n' "$label" "$MINIX_IPC_PAYLOAD" "$(wc -l < "$work/resolvable" | tr -d ' ')"
printf 'NOT FULL LINK: %s remaining strong imports after actual archive prefix\n' "$(wc -l < "$work/strong.after" | tr -d ' ')"
cat "$work/strong.after"

case "${X86_TTY_LINK:-no}:$partial" in yes:no) echo "TTY link requires --minc-partial-host" >&2; exit 2;; yes:yes|no:*) ;; *) exit 2;; esac
[ "$partial" = yes ] || exit 0
# Compile the actual libminc graph in an isolated object directory. Three
# still-unavailable objects are deliberately excluded, not replaced by stubs.
mkdir "$work/minc"
minc_make()
{
    MAKEOBJDIR="$work/minc" MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libminc" \
        MACHINE=amd64 MACHINE_ARCH=x86_64 NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$work/minc" \
        MAKECONF=/dev/null USETOOLS=no USE_BITCODE=no MKUNPRIVED=yes \
        CC="${CC:-cc}" AR="$target_ar" RANLIB="$target_ranlib" NM="$nmtool" \
        MKPIC=no MKPROFILE=no MKLINT=no \
        CFLAGS="-m64 -D__NetBSD__ -D__minix -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -nostdinc -I$inc -isystem $builtin -fno-common -fno-builtin -fno-pie -fno-pic -fno-stack-protector -U_FORTIFY_SOURCE -O2 -Wformat" \
        AFLAGS="-m64 -D__NetBSD__ -D__minix -D_MINIX -D_NETBSD_SOURCE -nostdinc -I$inc -isystem $builtin" "$@"
}
minc_make -V '${OBJS}' > "$work/minc.raw"
awk '{ for(i=1;i<=NF;i++) print $i }' "$work/minc.raw" > "$work/minc.full"
test "$(wc -l < "$work/minc.full")" -eq 143
test "$(grep -Fxc explicit_memset.o "$work/minc.full")" -eq 1
sort "$work/minc.full" | uniq -d > "$work/dupes"; test ! -s "$work/dupes"
for obj in _ucontext.o localtime.o ucontext.o; do
    grep -Fxq "$obj" "$work/minc.full"
done
awk '!/^(_ucontext|localtime|ucontext)[.]o$/' "$work/minc.full" > "$work/minc.selected"
test "$(wc -l < "$work/minc.selected")" -eq 140
set --
while IFS= read -r obj; do set -- "$@" "$obj"; done < "$work/minc.selected"
if ! minc_make -j4 "$@" > "$work/minc-build.log" 2>&1; then
    cat "$work/minc-build.log" >&2; exit 1
fi
set --
while IFS= read -r obj; do
    check_object "$work/minc/$obj"
    set -- "$@" "$work/minc/$obj"
done < "$work/minc.selected"
"$target_ar" rcs "$work/libminc-partial.a" "$@"
"$target_ranlib" "$work/libminc-partial.a"
"$target_ar" t "$work/libminc-partial.a" > "$work/minc.members"
cmp "$work/minc.selected" "$work/minc.members"
# Probe the production checked wrapper closure without replacing it. This
# separate relocatable check also covers compilers that optimize it away.
"$target_ld" -m "$emu" -r -u __strcat_chk -u __strcpy_chk -u __memmove_chk -u __memcpy_chk "$work/vm.rel" "$work/libsys.a" "$work/libexec.a" "$work/libsys.a" "$work/libminc-partial.a" -o "$work/vm-checked.rel"
check_object "$work/vm-checked.rel"
"$nmtool" -u -P "$work/vm-checked.rel" > "$work/checked.imports"
awk '$2=="U"{print $1}' "$work/checked.imports" | sort -u > "$work/checked.strong"
"$target_ld" -m "$emu" -r "$work/vm.rel" "$work/libsys.a" "$work/libexec.a" "$work/libsys.a" "$work/libminc-partial.a" -o "$work/vm-minc.rel"
check_object "$work/vm-minc.rel"
"$nmtool" -u -P "$work/vm-minc.rel" > "$work/minc.imports"
awk '$2=="U"{print $1}' "$work/minc.imports" | sort -u > "$work/minc.strong"
printf '%s\n' _end _etext | sort > "$work/minc.expected"
if ! cmp "$work/minc.expected" "$work/minc.strong"; then
    echo "Unexpected production VM strong imports:" >&2
    "${CC:-cc}" --version >&2
    "$target_ld" --version >&2
    diff -u "$work/minc.expected" "$work/minc.strong" >&2 || :
    cat "$work/minc.strong" >&2
    exit 1
fi
cmp "$work/minc.expected" "$work/checked.strong"
. "$root/releasetools/amd64_transfer/vm_imports.sh"
vm_check_import_prefix "$work/strong.after" "$work"
if grep -Fxq get_bp "$work/strong.after"; then exit 1; fi
comm -23 "$work/strong.after" "$work/minc.strong" > "$work/minc.resolved"
prefix_count=$(wc -l < "$work/strong.after" | tr -d " ")
resolved_count=$(wc -l < "$work/minc.resolved" | tr -d " ")
test "$resolved_count" -eq $((prefix_count-2))
echo "PASS: host-model ELF64 payload $MINIX_IPC_PAYLOAD; actual partial libminc 140/143 objects, $resolved_count/$prefix_count strong imports resolved"
echo 'Relocatable link: two final linker symbols remain; native VM replication is not implemented; context and localtime objects excluded'
cat "$work/minc.strong"
# Run only a local, ordinary numeric conversion test, not a VM executable.
cat > "$work/conversion.c" <<'C'
#include <sys/cdefs.h>
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
int main(void)
{
    char *end;
    const char *s;
    s = " -42tail"; errno = 0;
    if (strtol(s, &end, 10) != -42 || strcmp(end, "tail") || errno) return 1;
    s = "0xABC"; errno = 0;
    if (strtoul(s, &end, 0) != 0xabcUL || *end || errno) return 2;
    s = "9223372036854775807"; errno = 0;
    if (strtol(s, &end, 10) != LONG_MAX || *end || errno) return 3;
    s = "9223372036854775808"; errno = 0;
    if (strtol(s, &end, 10) != LONG_MAX || *end || errno != ERANGE) return 4;
    s = "-9223372036854775808"; errno = 0;
    if (strtol(s, &end, 10) != LONG_MIN || *end || errno) return 5;
    s = "-9223372036854775809"; errno = 0;
    if (strtol(s, &end, 10) != LONG_MIN || *end || errno != ERANGE) return 6;
    s = "18446744073709551615"; errno = 0;
    if (strtoul(s, &end, 10) != ULONG_MAX || *end || errno) return 7;
    s = "18446744073709551616"; errno = 0;
    if (strtoul(s, &end, 10) != ULONG_MAX || *end || errno != ERANGE) return 8;
    s = "nonnumeric"; errno = 0;
    if (strtol(s, &end, 10) != 0 || end != s || errno) return 9;
    s = "2"; errno = 0;
    if (strtoul(s, &end, 1) != 0 || errno != EINVAL) return 10;
    return 0;
}
C
x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 \
    -nostdinc -I"$inc" -isystem "$builtin" -fno-builtin \
    -c "$work/conversion.c" -o "$work/conversion.o"
"${CC:-cc}" -no-pie "$work/conversion.o" "$work/minc/strtol.o" "$work/minc/strtoul.o" \
    "$work/minc/_errno.o" "$work/minc/errno.o" "$work/minc/ctype_.o" -o "$work/conversion"
"$work/conversion"
echo "PASS: host-model production strtol/strtoul, 10 conversion/errno checks"

# Separately try a real final static ELF link using the existing MINIX
# startup units and exactly the same ordered production support archives.
# This is a host-linker diagnostic, not native execution or a substitute
# for the complete target-CSU/libminc build. Never ignore undefined symbols.
if [ "$native_archive" = no ]; then
    mkdir "$work/csu"
    crtcompile() {
        x86_archive_compile -D__NetBSD__ -D__minix -D_MINIX -D_NETBSD_SOURCE -DELFSIZE=64 \
            -nostdinc -I"$inc" -isystem "$builtin" -Ilib/csu/common -I"$work/csu" \
            -ffreestanding -fno-builtin -fno-pie -fno-stack-protector "$@"
    }
    sh usr.bin/genassym/genassym.sh -- "${CC:-cc}" -m64 \
        -D__NetBSD__ -D__minix -D_MINIX -D_NETBSD_SOURCE -DELFSIZE=64 \
        -nostdinc -I"$inc" -isystem "$builtin" \
        < lib/csu/common/sysident_assym.cf > "$work/csu/sysident_assym.h"
    test -s "$work/csu/sysident_assym.h"
    for obj in crt0 crti crtbegin crtend crtn; do
        crtcompile -c "lib/csu/arch/x86_64/$obj.S" -o "$work/csu/$obj.o"
        check_object "$work/csu/$obj.o"
    done
    crtcompile -O2 -std=gnu99 -fPIC -c lib/csu/common/crt0-common.c -o "$work/csu/common.o"
    check_object "$work/csu/common.o"
    set -- "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
        "$work/csu/crtbegin.o" "$work/vm.rel" "$work/libsys.a" "$work/libexec.a" \
        "$work/libsys.a" "$work/libminc-partial.a" "$work/csu/crtend.o" "$work/csu/crtn.o"
    "$target_ld" -m "$emu" -r "$@" -o "$work/csu-vm.rel"
    check_object "$work/csu-vm.rel"
    "$nmtool" -g --defined-only -P "$work/csu-vm.rel" > "$work/csu.defs"
    for symbol in _start __start ___start; do
        awk -v s="$symbol" '$1==s && $2=="T" {n++} END{exit n!=1}' "$work/csu.defs"
    done
    "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
        -z max-page-size=4096 -z common-page-size=4096 \
        "$@" -o "$work/vm-final.elf"
    "$nmtool" -u -P "$work/vm-final.elf" > "$work/final.undefined"
    if awk '$2=="U"{bad=1} END{exit !bad}' "$work/final.undefined"; then exit 1; fi
    echo "PASS: ordinary native VM object set and actual CSU link as ELF64 with zero strong undefined imports (host-link qualification; no VM live update)"

    # Keep explicit experiments isolated; in the normal qualification lane
    # use the exact same object set and verify the loaded ELF is identical.
    if [ "${X86_VM_FORK_CLONE_TRIAL:-no}" = yes ]; then
        compile -I"$vm" -I"$vm/arch/x86_64" -DMINIX_AMD64_FORK_CLONE_TRIAL=1 \
            -c "$vm/fork.c" -o "$work/fork-boot.o"
        check_object "$work/fork-boot.o"
    fi
    if [ "${X86_VM_EXEC_STAGE_TRIAL:-no}" = yes ]; then
        compile -I"$vm" -I"$vm/arch/x86_64" -DMINIX_AMD64_EXEC_STAGE_TRIAL=1 \
            -c "$vm/arch/x86_64/pagetable.c" -o "$work/pagetable-stage.o"
        check_object "$work/pagetable-stage.o"
    fi
    set --
    while IFS= read -r obj; do
        case "$obj" in pagetable.o)
            if [ "${X86_VM_EXEC_STAGE_TRIAL:-no}" = yes ]; then
                set -- "$@" "$work/pagetable-stage.o"
            else
                set -- "$@" "$work/vm/$obj"
            fi;;
        fork.o)
            if [ "${X86_VM_FORK_CLONE_TRIAL:-no}" = yes ]; then
                set -- "$@" "$work/fork-boot.o"
            else
                set -- "$@" "$work/vm/$obj"
            fi;;
        *) set -- "$@" "$work/vm/$obj";; esac
    done < "$work/vm.objs"
    test "$#" -eq 32
    "$target_ld" -m "$emu" -r "$@" -o "$work/vm-boot.rel"
    check_object "$work/vm-boot.rel"
    "$nmtool" -u -P "$work/vm-boot.rel" > "$work/boot.imports"
    if grep -Eq '^pt_ptmap[[:space:]]+U' "$work/boot.imports"; then exit 1; fi
    "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
        -z max-page-size=4096 -z common-page-size=4096 \
        "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
        "$work/csu/crtbegin.o" "$work/vm-boot.rel" "$work/libsys.a" "$work/libexec.a" \
        "$work/libsys.a" "$work/libminc-partial.a" "$work/csu/crtend.o" "$work/csu/crtn.o" \
        -o "$work/vm-boot.elf"
    if [ "${X86_VM_FORK_CLONE_TRIAL:-no}" = no ] && [ "${X86_VM_EXEC_STAGE_TRIAL:-no}" = no ]; then
        cmp "$work/vm-final.elf" "$work/vm-boot.elf"
        echo 'PASS: firmware boot candidate is the ordinary native VM link, without replacement RS or VM objects'
    fi
    "${READELF:-readelf}" -h "$work/vm-boot.elf" > "$work/boot.header"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/boot.header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$work/boot.header"
    grep -F 'Advanced Micro Devices X86-64' "$work/boot.header" >/dev/null
    "$nmtool" -u -P "$work/vm-boot.elf" > "$work/boot.undefined"
    if awk '$2=="U"{bad=1} END{exit !bad}' "$work/boot.undefined"; then exit 1; fi
    "$nmtool" -g --defined-only -P "$work/vm-boot.elf" > "$work/boot.defs"
    for symbol in _start main pt_bind vm_start_boot_services; do
        awk -v s="$symbol" '$1==s && $2=="T" {n++} END{exit n!=1}' "$work/boot.defs"
    done
    "${READELF:-readelf}" -lW "$work/vm-boot.elf" > "$work/boot.phdr"
    check_static_service_headers "$work/boot.phdr"
    # Feed the exact emitted ELF's real header to the in-tree native
    # loader preflight. Run the host test only, never the VM executable.
    vm_file_size=$(wc -c < "$work/vm-boot.elf" | tr -d ' ')
    case "$vm_file_size" in ''|*[!0-9]*) exit 1;; esac
    cat > "$work/boot-preflight.c" <<'C'
#define _SYSTEM 1
#include <minix/type.h>
#include <minix/const.h>
#include <minix/com.h>
#include <sys/param.h>
#include <sys/mman.h>
#include <libexec.h>
#include <stdio.h>
#include "native_handoff.h"
static _Alignas(16) unsigned char header[]={
C
    head -c 4096 "$work/vm-boot.elf" | od -An -v -tu1 | \
        awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/boot-preflight.c"
    cat >> "$work/boot-preflight.c" <<C
};
static struct libexec_native_image_plan plan;
int main(void)
{
    struct exec_info e={.hdr=(char *)header,.hdr_len=sizeof(header),
        .filesize=$vm_file_size,.stack_high=0x70000000,.stack_size=64*1024};
    if (libexec_native_prepare_image(&e,&plan)!=0 || !plan.pc || plan.count<2) return 1;
    size_t pages=(plan.stack_high-plan.stack_low)/4096;
    for (size_t i=0;i<plan.count;++i) {
        const struct libexec_native_segment *s=&plan.segment[i];
        if (s->end<=s->base || (s->prot&(PROT_WRITE|PROT_EXEC))==(PROT_WRITE|PROT_EXEC)) return 2;
        pages+=(s->end-s->base)/4096;
    }
    size_t tables=(NR_BOOT_MODULES-1)*AMD64_NATIVE_SERVICE_TABLE_PAGES;
    if (tables>AMD64_NATIVE_BOOT_PAYLOAD_PAGES ||
        pages>AMD64_NATIVE_BOOT_PAYLOAD_PAGES-tables) return 3;
    printf("PASS: native VM image preflight: %lu segments, %lu payload + %lu service-table pages, %u boot reserve, entry 0x%lx\\n",
        (unsigned long)plan.count,(unsigned long)pages,(unsigned long)tables,
        AMD64_NATIVE_BOOT_PAYLOAD_PAGES,(unsigned long)plan.pc);
    return 0;
}
C
    compile -ffunction-sections -fdata-sections -c "$execdir/exec_elf.c" -o "$work/boot-loader.o"
    compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections \
        -c "$work/boot-preflight.c" -o "$work/boot-preflight.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/boot-preflight.o" "$work/boot-loader.o" -o "$work/boot-preflight"
    "$work/boot-preflight" > "$work/boot-preflight.out"
    cat "$work/boot-preflight.out"
    echo "PASS: actual host-linked static ELF64 VM qualification executable, 32 production units + real CSU/libraries; no strong imports (not executed)"
    echo "LIMIT: optional native VM live update excluded in this explicit boot qualification profile; dynamic VM and target execution still unqualified"
    if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
        mkdir "$X86_VM_BOOT_EXPORT_DIR"
        cp "$work/vm-boot.elf" "$X86_VM_BOOT_EXPORT_DIR/vm-boot.elf"
        cp "$work/boot.header" "$work/boot.phdr" "$X86_VM_BOOT_EXPORT_DIR/"
        (cd "$X86_VM_BOOT_EXPORT_DIR" && sha256sum vm-boot.elf > SHA256SUMS)
    fi

    rs=minix/servers/rs
    # Exercise the actual formatting helper against the staged native
    # headers, including the 64-bit counter limit. Never run RS on host.
    cat > "$work/rs-label.c" <<'C'
#include <limits.h>
#include <string.h>
#include "detach_label.h"
int main(void)
{
    char out[RS_MAX_LABEL_LEN];
    if (rs_detach_label_format(out,1,"abcdefghijklmno") ||
        strcmp(out,"1.abcdefghijklm")) return 1;
    if (rs_detach_label_format(out,42,"short") || strcmp(out,"42.short")) return 2;
    if (!rs_detach_label_format(out,0,"short") || strcmp(out,"42.short")) return 3;
#if ULONG_MAX > 0xffffffffUL
    if (rs_detach_label_format(out,99999999999999UL,"x") ||
        strcmp(out,"99999999999999.")) return 4;
    if (!rs_detach_label_format(out,100000000000000UL,"x") ||
        strcmp(out,"99999999999999.")) return 5;
#endif
    return 0;
}
C
    compile -I"$rs" -Wformat-truncation=2 -c "$work/rs-label.c" -o "$work/rs-label.o"
    "${CC:-cc}" -m64 -no-pie "$work/rs-label.o" -o "$work/rs-label"
    "$work/rs-label"
    echo 'PASS: actual RS detached labels retain full numeric prefix and truncate only suffix'
    # Actual verbose formatter, inert service record only. Retain the
    # complete fixed-array fields and final numeric flags without overread.
    cat > "$work/rs-verbose.c" <<'C'
#include "inc.h"
struct rproc rproc[NR_SYS_PROCS];
static struct rprocpub pub;
int main(void)
{
    rproc[0].r_pub=&pub;
    memset(pub.label,'L',sizeof(pub.label));
    memset(pub.proc_name,'P',sizeof(pub.proc_name));
    memset(rproc[0].r_cmd,'C',sizeof(rproc[0].r_cmd));
    memset(rproc[0].r_script,'S',sizeof(rproc[0].r_script));
    char *verbose=srv_to_string_gen(&rproc[0],1);
    if (!strstr(verbose,"service 'LLLLLLLLLLLLLLL'") ||
        !strstr(verbose,"proc PPPPPPPPPPPPPPP,") || !strstr(verbose,"sys_flags 0x00)")) return 1;
    size_t commands=0,scripts=0;
    for (const char *c=verbose;*c;++c) {
        if (*c=='C') ++commands;
        if (*c=='S') ++scripts;
    }
    if (commands!=MAX_COMMAND_LEN-1 || scripts!=MAX_SCRIPT_LEN-1) return 2;
    char *short_name=srv_to_string_gen(&rproc[0],0);
    if (short_name==verbose || strstr(short_name,"cmd ") ||
        !strstr(short_name,"service 'LLLLLLLLLLLLLLL'")) return 3;
    if (!strstr(verbose,"sys_flags 0x00)")) return 4;
    return 0;
}
C
    compile -I"$rs" -ffunction-sections -fdata-sections -c "$rs/utility.c" -o "$work/rs-verbose-util.o"
    compile -I"$rs" -ffunction-sections -fdata-sections -c "$work/rs-verbose.c" -o "$work/rs-verbose.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/rs-verbose-util.o" "$work/rs-verbose.o" -o "$work/rs-verbose"
    "$work/rs-verbose"
    echo 'PASS: actual RS verbose fixed-field formatting retains suffix and bounds unterminated arrays'
    mkdir "$work/rs"
    query "$rs" -V '${LDADD}' > "$work/rs.link-order"
    cmp "$work/link-order" "$work/rs.link-order"
    source_list "$rs" "$work/rs.sources"
    test "$(wc -l < "$work/rs.sources")" = 8
    set --
    while IFS= read -r name; do
        obj="$work/rs/${name%.c}.o"
        compile -I"$rs" -DUSE_PCI -c "$rs/$name" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done < "$work/rs.sources"
    "$target_ld" -m "$emu" -r "$@" -o "$work/rs.rel"
    check_object "$work/rs.rel"
    "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
        -z max-page-size=4096 -z common-page-size=4096 \
        "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
        "$work/csu/crtbegin.o" "$work/rs.rel" "$work/libsys.a" "$work/libexec.a" \
        "$work/libsys.a" "$work/libminc-partial.a" "$work/csu/crtend.o" "$work/csu/crtn.o" \
        -o "$work/rs.elf"
    "${READELF:-readelf}" -h "$work/rs.elf" > "$work/rs.header"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/rs.header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$work/rs.header"
    grep -F 'Advanced Micro Devices X86-64' "$work/rs.header" >/dev/null
    "$nmtool" -u -P "$work/rs.elf" > "$work/rs.undefined"
    if awk '$2=="U"{bad=1} END{exit !bad}' "$work/rs.undefined"; then exit 1; fi
    "$nmtool" -g --defined-only -P "$work/rs.elf" > "$work/rs.defs"
    for symbol in _start main; do
        awk -v s="$symbol" '$1==s && $2=="T" {n++} END{exit n!=1}' "$work/rs.defs"
    done
    "${READELF:-readelf}" -lW "$work/rs.elf" > "$work/rs.phdr"
    check_static_service_headers "$work/rs.phdr"
    # The current RS image is a service, not the initial VM reservation.
    # Its actual native loader preflight is the same code, with the service
    # page limit and no extra kernel table carve attributed to this image.
    rs_file_size=$(wc -c < "$work/rs.elf" | tr -d ' ')
    case "$rs_file_size" in ''|*[!0-9]*) exit 1;; esac
    sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/boot-preflight.c" > "$work/rs-preflight.c"
    head -c 4096 "$work/rs.elf" | od -An -v -tu1 | \
        awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/rs-preflight.c"
    bind_header="$vm/arch/x86_64/pt64_vm_boot_image.h"
    bind_pages=$(awk '$2=="PT64_SERVICE_BIND_PAGES" {print $3}' "$bind_header")
    heap_pages=$(awk '$2=="PT64_SERVICE_HEAP_PAGES" {print $3}' "$bind_header")
    cat >> "$work/rs-preflight.c" <<C
};
static struct libexec_native_image_plan plan;
int main(void)
{
    struct exec_info e={.hdr=(char *)header,.hdr_len=sizeof(header),
        .filesize=$rs_file_size,.stack_high=0x70000000,.stack_size=64*1024};
    int result=libexec_native_prepare_image(&e,&plan);
    if (result!=0 || !plan.pc || plan.count<2) {
        printf("native RS image preflight: ELF plan rejected (%d)\n",result);
        return 1;
    }
    size_t pages=(plan.stack_high-plan.stack_low)/4096;
    for (size_t i=0;i<plan.count;++i) {
        const struct libexec_native_segment *s=&plan.segment[i];
        if (s->end<=s->base || (s->prot&(PROT_WRITE|PROT_EXEC))==(PROT_WRITE|PROT_EXEC)) return 2;
        pages+=(s->end-s->base)/4096;
    }
    /* The service loader maps heap pages in addition to the ELF and stack.
     * These VM-allocated frames do not consume kernel table reserve. */
    const size_t heap=plan.heap_floor ? $heap_pages : 0;
    if (pages>$bind_pages || heap>$bind_pages-pages) {
        printf("native RS image preflight: %lu ELF/stack + %lu heap pages exceed %u-page service manifest\n",
            (unsigned long)pages,(unsigned long)heap,$bind_pages);
        return 3;
    }
    printf("PASS: native RS image preflight: %lu segments, %lu payload pages, entry 0x%lx\\n",
        (unsigned long)plan.count,(unsigned long)pages,(unsigned long)plan.pc);
    return 0;
}
C
    compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections \
        -c "$work/rs-preflight.c" -o "$work/rs-preflight.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/rs-preflight.o" "$work/boot-loader.o" -o "$work/rs-preflight"
    "$work/rs-preflight" > "$work/rs-preflight.out"
    cat "$work/rs-preflight.out"
    echo "PASS: actual host-linked static ELF64 RS executable, all 8 production units + real CSU/libraries; no strong imports (not executed)"
    if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
        cp "$work/rs.elf" "$X86_VM_BOOT_EXPORT_DIR/rs.elf"
        cp "$work/rs.header" "$work/rs.phdr" "$X86_VM_BOOT_EXPORT_DIR/"
        (cd "$X86_VM_BOOT_EXPORT_DIR" && sha256sum vm-boot.elf rs.elf > SHA256SUMS)
    fi

    pm=minix/servers/pm; timers=minix/lib/libtimers
    mkdir "$work/pm" "$work/timers"
    query "$pm" -V '${LDADD}' > "$work/pm.link-order"
    test "$(cat "$work/pm.link-order")" = '-nodefaultlibs -lsys -ltimers -lsys -lminc'
    source_list "$pm" "$work/pm.sources"
    test "$(wc -l < "$work/pm.sources")" = 15
    set --
    while IFS= read -r name; do
        obj="$work/pm/${name%.c}.o"
        compile -I"$pm" -c "$pm/$name" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done < "$work/pm.sources"
    "$target_ld" -m "$emu" -r "$@" -o "$work/pm.rel"
    check_object "$work/pm.rel"
    source_list "$timers" "$work/timers.sources"
    test "$(wc -l < "$work/timers.sources")" = 3
    set --
    while IFS= read -r name; do
        obj="$work/timers/${name%.c}.o"
        compile -I"$timers" -c "$timers/$name" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done < "$work/timers.sources"
    "$target_ar" rcs "$work/libtimers.a" "$@"
    "$target_ranlib" "$work/libtimers.a"
    "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
        -z max-page-size=4096 -z common-page-size=4096 \
        "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
        "$work/csu/crtbegin.o" "$work/pm.rel" "$work/libsys.a" "$work/libtimers.a" \
        "$work/libsys.a" "$work/libminc-partial.a" "$work/csu/crtend.o" "$work/csu/crtn.o" \
        -o "$work/pm.elf"
    "${READELF:-readelf}" -h "$work/pm.elf" > "$work/pm.header"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/pm.header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$work/pm.header"
    grep -F 'Advanced Micro Devices X86-64' "$work/pm.header" >/dev/null
    "$nmtool" -u -P "$work/pm.elf" > "$work/pm.undefined"
    if awk '$2=="U"{bad=1} END{exit !bad}' "$work/pm.undefined"; then exit 1; fi
    "$nmtool" -g --defined-only -P "$work/pm.elf" > "$work/pm.defs"
    for symbol in _start main; do
        awk -v s="$symbol" '$1==s && $2=="T" {n++} END{exit n!=1}' "$work/pm.defs"
    done
    "${READELF:-readelf}" -lW "$work/pm.elf" > "$work/pm.phdr"
    check_static_service_headers "$work/pm.phdr"
    pm_file_size=$(wc -c < "$work/pm.elf" | tr -d ' ')
    case "$pm_file_size" in ''|*[!0-9]*) exit 1;; esac
    sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/rs-preflight.c" > "$work/pm-preflight.c"
    head -c 4096 "$work/pm.elf" | od -An -v -tu1 | \
        awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/pm-preflight.c"
    sed -n '/^};$/,$p' "$work/rs-preflight.c" | \
        sed "s/\.filesize=[0-9][0-9]*/.filesize=$pm_file_size/;s/native RS image/native PM image/" >> "$work/pm-preflight.c"
    compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections \
        -c "$work/pm-preflight.c" -o "$work/pm-preflight.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/pm-preflight.o" "$work/boot-loader.o" -o "$work/pm-preflight"
    "$work/pm-preflight" > "$work/pm-preflight.out"
    cat "$work/pm-preflight.out"
    echo "PASS: actual host-linked static ELF64 PM executable, 15 production units + libtimers3 + real CSU/libraries; no strong imports (not executed)"
    cat > "$work/pm-ticks.c" <<'C'
#define _SYSTEM 1
#include "alarm_tick.h"
int main(void)
{
    const clock_t max=TMRDIFF_MAX;
    if (pm_timer_ticks(0,0,100)!=0 || pm_timer_ticks(0,1,100)!=1 ||
        pm_timer_ticks(0,10000,100)!=1 || pm_timer_ticks(0,10001,100)!=2 ||
        pm_timer_ticks(1,1,100)!=101) return 1;
    if (pm_timer_ticks(UINT64_MAX,0,100)!=max ||
        pm_timer_ticks((uint64_t)max/100+1,0,100)!=max ||
        pm_timer_ticks((uint64_t)max/100,999999,100)!=max) return 2;
    if (pm_timer_ticks((uint64_t)max,0,1)!=max ||
        pm_timer_ticks(0,1000000,100)!=max || pm_timer_ticks(0,0,0)!=max) return 3;
    return 0;
}
C
    compile -I"$pm" -c "$work/pm-ticks.c" -o "$work/pm-ticks.o"
    "${CC:-cc}" -m64 -no-pie "$work/pm-ticks.o" -o "$work/pm-ticks"
    "$work/pm-ticks"
    echo 'PASS: actual PM timer conversion uses wrap-safe clock_t limit and rounds up'
    # Run real PM wait bookkeeping in a host-model fixture. Keep external
    # IPC, signal dispatch and rusage copying unavailable in this test.
    compile -I"$pm" -ffunction-sections -fdata-sections \
        -c "$pm/forkexit.c" -o "$work/pm-wait-production.o"
    compile -I"$pm" -ffunction-sections -fdata-sections \
        -c releasetools/test_amd64_pm_wait.c -o "$work/pm-wait-test.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections \
        "$work/pm-wait-test.o" "$work/pm-wait-production.o" -o "$work/pm-wait-test"
    "$work/pm-wait-test"
    compile -I"$pm" -ffunction-sections -fdata-sections \
        -c "$pm/utility.c" -o "$work/pm-rusage-production.o"
    compile -I"$pm" -ffunction-sections -fdata-sections \
        -c releasetools/test_amd64_pm_rusage.c -o "$work/pm-rusage-test.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections \
        "$work/pm-rusage-test.o" "$work/pm-rusage-production.o" -o "$work/pm-rusage-test"
    "$work/pm-rusage-test"
    # Exercise the actual first-phase exit bookkeeping and VFS message
    # construction. The host fixture records boundaries only; no running
    # guest process, kernel stop, VM reclamation or signal is simulated.
    compile -I"$pm" -ffunction-sections -fdata-sections \
        -c releasetools/test_amd64_pm_exit_bookkeeping.c -o "$work/pm-exit-test.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections \
        "$work/pm-exit-test.o" "$work/pm-wait-production.o" \
        "$work/pm-rusage-production.o" -o "$work/pm-exit-test"
    "$work/pm-exit-test"
    compile -I"$pm" -ffunction-sections -fdata-sections \
        -c releasetools/test_amd64_pm_fork_local_state.c -o "$work/pm-fork-state-test.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections \
        "$work/pm-fork-state-test.o" "$work/pm-wait-production.o" \
        "$work/pm-rusage-production.o" "$work/sys/srv_fork.o" -o "$work/pm-fork-state-test"
    "$work/pm-fork-state-test"
    compile -I"$vm" -I"$vm/arch/x86_64" -ffunction-sections -fdata-sections \
        -c "$vm/fork.c" -o "$work/vm-fork-rollback-production.o"
    compile -I"$vm" -I"$vm/arch/x86_64" -ffunction-sections -fdata-sections \
        -c "$vm/regionavl.c" -o "$work/vm-fork-rollback-avl.o"
    compile -I"$vm" -I"$vm/arch/x86_64" -ffunction-sections -fdata-sections \
        -c releasetools/test_amd64_vm_fork_rollback.c -o "$work/vm-fork-rollback-test.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections \
        "$work/vm-fork-rollback-test.o" "$work/vm-fork-rollback-production.o" \
        "$work/vm-fork-rollback-avl.o" -o "$work/vm-fork-rollback-test"
    "$work/vm-fork-rollback-test"
    if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
        cp "$work/pm.elf" "$X86_VM_BOOT_EXPORT_DIR/pm.elf"
        cp "$work/pm.header" "$work/pm.phdr" "$X86_VM_BOOT_EXPORT_DIR/"
        (cd "$X86_VM_BOOT_EXPORT_DIR" && sha256sum vm-boot.elf rs.elf pm.elf > SHA256SUMS)
    fi
    vfs=minix/servers/vfs; mt=minix/lib/libmthread
    mkdir "$work/vfs" "$work/mthread"
    source_list "$vfs" "$work/vfs.sources"
    test "$(wc -l < "$work/vfs.sources")" = 32
    set --
    while IFS= read -r file; do
        obj="$work/vfs/${file%.c}.o"
        compile -D_FORTIFY_SOURCE=2 -I"$vfs" -c "$vfs/$file" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done < "$work/vfs.sources"
    "$target_ld" -m "$emu" -r "$@" -o "$work/vfs.rel"
    # libmthread is a user library with positive errno returns. VFS itself
    # uses negative system errno and explicitly negates it for ownership
    # checks. Preserve the actual library Makefile's compilation domain.
    query "$mt" -V '${CPPFLAGS}' > "$work/mthread.cppflags"
    if grep -Eq '(^|[[:space:]])-D(_SYSTEM|_MINIX_SYSTEM)(=|[[:space:]]|$)' "$work/mthread.cppflags"; then
        echo 'Unexpected system errno flags in production libmthread' >&2
        exit 1
    fi
    query "$mt" -V '${SRCS}' > "$work/mthread.raw"
    awk '{for(i=1;i<=NF;i++)print $i}' "$work/mthread.raw" > "$work/mthread.sources"
    test "$(wc -l < "$work/mthread.sources")" = 13
    sort "$work/mthread.sources" | uniq -d > "$work/mthread.dupes"; test ! -s "$work/mthread.dupes"
    set --
    while IFS= read -r file; do
        case "$file" in
            context.c|switch.S) input="$mt/arch/x86_64/$file";;
            *.c) input="$mt/$file";;
            *) exit 1;;
        esac
        obj="$work/mthread/${file%.*}.o"
        case "$file" in
            *.S) x86_archive_compile -D__NetBSD__ -D_MINIX \
                -nostdinc -I"$inc" -isystem "$builtin" -I"$mt/arch/x86_64" -c "$input" -o "$obj";;
            *) compile -U_SYSTEM -U_MINIX_SYSTEM -D_FORTIFY_SOURCE=2 -I"$mt" -c "$input" -o "$obj";;
        esac
        check_object "$obj"; set -- "$@" "$obj"
    done < "$work/mthread.sources"
    "$target_ar" rcs "$work/libmthread.a" "$@"
    "$target_ranlib" "$work/libmthread.a"
    # Use the actual library's two selected native objects, executing only
    # a normal cooperative host test—not a service or target image.
    "${CC:-cc}" -m64 -O2 -Wall -Wextra -Werror -no-pie \
        -I"$mt/arch/x86_64" releasetools/test_amd64_mthread_context.c \
        "$work/mthread/context.o" "$work/mthread/switch.o" -lm -o "$work/mthread-test"
    "$work/mthread-test"
    # Compile a consumer in the actual VFS errno domain and link the
    # same real mutex and queue objects selected for the service image.
    compile -I"$mt" -c releasetools/test_amd64_mthread_mutex.c -o "$work/mthread-mutex-test.o"
    "${CC:-cc}" -m64 -no-pie "$work/mthread-mutex-test.o" \
        "$work/mthread/mutex.o" "$work/mthread/queue.o" -o "$work/mthread-mutex-test"
    "$work/mthread-mutex-test"
    query "$vfs" -V '${LDADD}' > "$work/vfs.link-order"
    test "$(cat "$work/vfs.link-order")" = '-nodefaultlibs -lsys -ltimers -lexec -lmthread -lsys -lminc'
    "$target_ld" -m "$emu" -r "$work/vfs.rel" "$work/libsys.a" "$work/libtimers.a" "$work/libexec.a" "$work/libmthread.a" "$work/libsys.a" "$work/libminc-partial.a" -o "$work/vfs-support.rel"
    check_object "$work/vfs-support.rel"
    "$nmtool" -u -P "$work/vfs-support.rel" > "$work/vfs-support.imports"
    awk '$2=="U"{print $1}' "$work/vfs-support.imports" | sort -u > "$work/vfs-support.strong"
    printf "%s\n" _end _etext | sort > "$work/vfs-support.expected"
    if ! cmp "$work/vfs-support.expected" "$work/vfs-support.strong"; then
        "${CC:-cc}" --version >&2
        diff -u "$work/vfs-support.expected" "$work/vfs-support.strong" >&2 || :
        cat "$work/vfs-support.strong" >&2
        exit 1
    fi
    "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
        -z max-page-size=4096 -z common-page-size=4096 \
        "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
        "$work/csu/crtbegin.o" "$work/vfs.rel" "$work/libsys.a" "$work/libtimers.a" \
        "$work/libexec.a" "$work/libmthread.a" "$work/libsys.a" "$work/libminc-partial.a" \
        "$work/csu/crtend.o" "$work/csu/crtn.o" -o "$work/vfs.elf"
    "${READELF:-readelf}" -h "$work/vfs.elf" > "$work/vfs.header"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/vfs.header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$work/vfs.header"
    grep -F 'Advanced Micro Devices X86-64' "$work/vfs.header" >/dev/null
    "$nmtool" -u -P "$work/vfs.elf" > "$work/vfs.undefined"
    if awk '$2=="U"{bad=1} END{exit !bad}' "$work/vfs.undefined"; then exit 1; fi
    "$nmtool" -g --defined-only -P "$work/vfs.elf" > "$work/vfs.defs"
    for symbol in _start main mthread_native_init mthread_native_swap; do
        awk -v s="$symbol" '$1==s && $2=="T" {n++} END{exit n!=1}' "$work/vfs.defs"
    done
    "${READELF:-readelf}" -lW "$work/vfs.elf" > "$work/vfs.phdr"
    check_static_service_headers "$work/vfs.phdr"
    vfs_file_size=$(wc -c < "$work/vfs.elf" | tr -d ' ')
    case "$vfs_file_size" in ''|*[!0-9]*) exit 1;; esac
    sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/rs-preflight.c" > "$work/vfs-preflight.c"
    head -c 4096 "$work/vfs.elf" | od -An -v -tu1 | \
        awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/vfs-preflight.c"
    sed -n '/^};$/,$p' "$work/rs-preflight.c" | \
        sed "s/\.filesize=[0-9][0-9]*/.filesize=$vfs_file_size/;s/native RS image/native VFS image/" >> "$work/vfs-preflight.c"
    compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections \
        -c "$work/vfs-preflight.c" -o "$work/vfs-preflight.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/vfs-preflight.o" "$work/boot-loader.o" -o "$work/vfs-preflight"
    "$work/vfs-preflight" > "$work/vfs-preflight.out"
    cat "$work/vfs-preflight.out"
    echo "PASS: actual host-linked static ELF64 VFS executable, 32 production VFS + 13 libmthread objects + real CSU/libraries; no strong imports (not executed)"
    if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
        cp "$work/vfs.elf" "$X86_VM_BOOT_EXPORT_DIR/vfs.elf"
        cp "$work/vfs.header" "$work/vfs.phdr" "$X86_VM_BOOT_EXPORT_DIR/"
        (cd "$X86_VM_BOOT_EXPORT_DIR" && sha256sum vm-boot.elf rs.elf pm.elf vfs.elf > SHA256SUMS)
    fi
    compile -Iminix/servers/mib -c releasetools/test_amd64_mib_wmesg.c -o "$work/mib-wmesg.o"
    "${CC:-cc}" -m64 -no-pie "$work/mib-wmesg.o" "$work/minc/strlcpy.o" -o "$work/mib-wmesg"
    "$work/mib-wmesg"
    for name in ds sched mib; do
        directory=minix/servers/$name
        mkdir "$work/$name"
        case "$name" in ds) count=2;; sched) count=3;; mib) count=8;; esac
        source_list "$directory" "$work/$name.sources"
        test "$(wc -l < "$work/$name.sources")" = "$count"
        query "$directory" -V '${LDADD}' > "$work/$name.link-order"
        test "$(cat "$work/$name.link-order")" = '-nodefaultlibs -lsys -lsys -lminc'
        set --
        while IFS= read -r file; do
            obj="$work/$name/${file%.c}.o"
            if [ "$name/$file" = ds/store.c ]; then
                test "$(query "$directory" -V '${CPPFLAGS.store.c}')" = '-Dregcomp=_regcomp -Dregfree=_regfree'
                compile -D_FORTIFY_SOURCE=2 -I"$directory" -Dregcomp=_regcomp -Dregfree=_regfree -c "$directory/$file" -o "$obj"
            else
                compile -D_FORTIFY_SOURCE=2 -I"$directory" -c "$directory/$file" -o "$obj"
            fi
            check_object "$obj"; set -- "$@" "$obj"
        done < "$work/$name.sources"
        "$target_ld" -m "$emu" -r "$@" -o "$work/$name.rel"
        # Link the actual NBMake-selected service and ordered real support.
        "$target_ld" -m "$emu" -r "$work/$name.rel" "$work/libsys.a" "$work/libsys.a" "$work/libminc-partial.a" -o "$work/$name-support.rel"
        "$nmtool" -u -P "$work/$name-support.rel" > "$work/$name.imports"
        awk '$2=="U"{print $1}' "$work/$name.imports" | sort -u > "$work/$name.strong"
        echo "$name STRONG IMPORTS"; cat "$work/$name.strong"
        "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
            -z max-page-size=4096 -z common-page-size=4096 \
            "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
            "$work/csu/crtbegin.o" "$work/$name.rel" "$work/libsys.a" "$work/libsys.a" \
            "$work/libminc-partial.a" "$work/csu/crtend.o" "$work/csu/crtn.o" -o "$work/$name.elf"
        "${READELF:-readelf}" -h "$work/$name.elf" > "$work/$name.header"
        grep -Eq 'Class:[[:space:]]+ELF64' "$work/$name.header"
        grep -Eq 'Type:[[:space:]]+EXEC' "$work/$name.header"
        "$nmtool" -u -P "$work/$name.elf" > "$work/$name.undefined"
        if awk '$2=="U"{bad=1} END{exit !bad}' "$work/$name.undefined"; then exit 1; fi
        "$nmtool" -g --defined-only -P "$work/$name.elf" > "$work/$name.defs"
        for symbol in _start main; do
            awk -v s="$symbol" '$1==s && $2=="T" {n++} END{exit n!=1}' "$work/$name.defs"
        done
        "${READELF:-readelf}" -lW "$work/$name.elf" > "$work/$name.phdr"
        check_static_service_headers "$work/$name.phdr"
        image_size=$(wc -c < "$work/$name.elf" | tr -d ' ')
        case "$image_size" in ''|*[!0-9]*) exit 1;; esac
        sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/rs-preflight.c" > "$work/$name-preflight.c"
        head -c 4096 "$work/$name.elf" | od -An -v -tu1 | \
            awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/$name-preflight.c"
        sed -n '/^};$/,$p' "$work/rs-preflight.c" | \
            sed "s/\.filesize=[0-9][0-9]*/.filesize=$image_size/;s/native RS image/native $name image/" >> "$work/$name-preflight.c"
        compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections -c "$work/$name-preflight.c" -o "$work/$name-preflight.o"
        "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/$name-preflight.o" "$work/boot-loader.o" -o "$work/$name-preflight"
        "$work/$name-preflight" > "$work/$name-preflight.out"
        cat "$work/$name-preflight.out"
        echo "PASS: actual host-linked static ELF64 $name executable, $count production units plus real CSU/libraries; no strong imports (not executed)"
        if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
            cp "$work/$name.elf" "$X86_VM_BOOT_EXPORT_DIR/$name.elf"
            cp "$work/$name.header" "$work/$name.phdr" "$X86_VM_BOOT_EXPORT_DIR/"
        fi
    done
    if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
        (cd "$X86_VM_BOOT_EXPORT_DIR" && sha256sum vm-boot.elf rs.elf pm.elf vfs.elf ds.elf sched.elf mib.elf > SHA256SUMS)
    fi
    compile -Iminix/lib/libsys/arch/x86_64 -c releasetools/test_amd64_delay.c -o "$work/delay-test.o"
    "${CC:-cc}" -m64 -no-pie "$work/delay-test.o" "$work/sys/delay.o" -o "$work/delay-test"
    "$work/delay-test"
    compile -c releasetools/test_amd64_spin.c -o "$work/spin-test.o"
    "${CC:-cc}" -m64 -no-pie "$work/spin-test.o" "$work/sys/spin.o" -o "$work/spin-test"
    "$work/spin-test"
    for name in fsdriver minixfs bdev; do
        directory=minix/lib/lib$name
        mkdir "$work/$name"
        case "$name" in fsdriver) count=6;; minixfs) count=2;; bdev) count=5;; esac
        source_list "$directory" "$work/$name.sources"
        test "$(wc -l < "$work/$name.sources")" = "$count"
        set --
        while IFS= read -r file; do
            obj="$work/$name/${file%.c}.o"
            compile -D_FORTIFY_SOURCE=2 -I"$directory" -c "$directory/$file" -o "$obj"
            check_object "$obj"; set -- "$@" "$obj"
        done < "$work/$name.sources"
        "$target_ar" rcs "$work/lib$name.a" "$@"
        "$target_ranlib" "$work/lib$name.a"
    done
    # Actual MFS file handling and local fsdriver buffer handling; the
    # cache fixture is local and never uses native cross-process grants.
    compile -Iminix/fs/mfs -ffunction-sections -fdata-sections \
        -c minix/fs/mfs/read.c -o "$work/mfs-file-production.o"
    compile -Iminix/lib/libfsdriver -ffunction-sections -fdata-sections \
        -c minix/lib/libfsdriver/utility.c -o "$work/mfs-file-utility.o"
    compile -Iminix/fs/mfs -ffunction-sections -fdata-sections \
        -c releasetools/test_amd64_mfs_file_io.c -o "$work/mfs-file-test.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections \
        "$work/mfs-file-test.o" "$work/mfs-file-production.o" \
        "$work/mfs-file-utility.o" -o "$work/mfs-file-test"
    "$work/mfs-file-test"
    case "${MFS_FILE_SANITIZE:-no}" in
      no) ;;
      yes)
        # Hosted host-ABI fixture, not a sanitizer-dependent native MFS.
        for unit in minix/fs/mfs/read.c minix/lib/libfsdriver/utility.c releasetools/test_amd64_mfs_file_io.c; do
            name=$(basename "$unit" .c)
            compile -Iminix/fs/mfs -Iminix/lib/libfsdriver -O1 -g \
                -fsanitize=address,undefined -fno-sanitize-recover=all \
                -ffunction-sections -fdata-sections -c "$unit" -o "$work/mfs-sanitized-$name.o"
        done
        "${CC:-cc}" -m64 -no-pie -fsanitize=address,undefined -fno-sanitize-recover=all -Wl,--gc-sections \
            "$work/mfs-sanitized-read.o" "$work/mfs-sanitized-utility.o" \
            "$work/mfs-sanitized-test_amd64_mfs_file_io.o" -o "$work/mfs-file-sanitized"
        "$work/mfs-file-sanitized";;
      *) exit 2;;
    esac
    for name in pfs mfs; do
        directory=minix/fs/$name
        mkdir "$work/$name"
        case "$name" in pfs) count=1; expected='-nodefaultlibs -lfsdriver -lsys -lsys -lminc';; mfs) count=17; expected='-nodefaultlibs -lminixfs -lfsdriver -lbdev -lsys -lsys -lminc';; esac
        source_list "$directory" "$work/$name.sources"
        test "$(wc -l < "$work/$name.sources")" = "$count"
        query "$directory" -V '${LDADD}' > "$work/$name.link-order"
        test "$(cat "$work/$name.link-order")" = "$expected"
        set --
        while IFS= read -r file; do
            obj="$work/$name/${file%.c}.o"
            if [ "$name" = mfs ]; then
                compile -D_FORTIFY_SOURCE=2 -DDEFAULT_NR_BUFS=1024 -I"$directory" -c "$directory/$file" -o "$obj"
            else
                compile -D_FORTIFY_SOURCE=2 -I"$directory" -c "$directory/$file" -o "$obj"
            fi
            check_object "$obj"; set -- "$@" "$obj"
        done < "$work/$name.sources"
        "$target_ld" -m "$emu" -r "$@" -o "$work/$name.rel"
        case "$name" in
          pfs) set -- "$work/libfsdriver.a";;
          mfs) set -- "$work/libminixfs.a" "$work/libfsdriver.a" "$work/libbdev.a";;
        esac
        "$target_ld" -m "$emu" -r "$work/$name.rel" "$@" "$work/libsys.a" "$work/libsys.a" "$work/libminc-partial.a" -o "$work/$name-support.rel"
        "$nmtool" -u -P "$work/$name-support.rel" > "$work/$name.imports"
        awk '$2=="U"{print $1}' "$work/$name.imports" | sort -u > "$work/$name.strong"
        echo "$name STRONG IMPORTS"; cat "$work/$name.strong"
        "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
            -z max-page-size=4096 -z common-page-size=4096 \
            "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
            "$work/csu/crtbegin.o" "$work/$name.rel" "$@" "$work/libsys.a" "$work/libsys.a" \
            "$work/libminc-partial.a" "$work/csu/crtend.o" "$work/csu/crtn.o" -o "$work/$name.elf"
        "${READELF:-readelf}" -h "$work/$name.elf" > "$work/$name.header"
        grep -Eq 'Class:[[:space:]]+ELF64' "$work/$name.header"
        grep -Eq 'Type:[[:space:]]+EXEC' "$work/$name.header"
        "$nmtool" -u -P "$work/$name.elf" > "$work/$name.undefined"
        if awk '$2=="U"{bad=1} END{exit !bad}' "$work/$name.undefined"; then exit 1; fi
        "$nmtool" -g --defined-only -P "$work/$name.elf" > "$work/$name.defs"
        for symbol in _start main; do
            awk -v s="$symbol" '$1==s && $2=="T" {n++} END{exit n!=1}' "$work/$name.defs"
        done
        "${READELF:-readelf}" -lW "$work/$name.elf" > "$work/$name.phdr"
        check_static_service_headers "$work/$name.phdr"
        image_size=$(wc -c < "$work/$name.elf" | tr -d ' ')
        case "$image_size" in ''|*[!0-9]*) exit 1;; esac
        sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/rs-preflight.c" > "$work/$name-preflight.c"
        head -c 4096 "$work/$name.elf" | od -An -v -tu1 | \
            awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/$name-preflight.c"
        sed -n '/^};$/,$p' "$work/rs-preflight.c" | \
            sed "s/\.filesize=[0-9][0-9]*/.filesize=$image_size/;s/native RS image/native $name image/" >> "$work/$name-preflight.c"
        compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections -c "$work/$name-preflight.c" -o "$work/$name-preflight.o"
        "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/$name-preflight.o" "$work/boot-loader.o" -o "$work/$name-preflight"
        "$work/$name-preflight" > "$work/$name-preflight.out"
        cat "$work/$name-preflight.out"
        echo "PASS: actual host-linked static ELF64 $name executable, $count production units plus real FS libraries and CSU; no strong imports (not executed)"
        if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
            cp "$work/$name.elf" "$X86_VM_BOOT_EXPORT_DIR/$name.elf"
            cp "$work/$name.header" "$work/$name.phdr" "$X86_VM_BOOT_EXPORT_DIR/"
        fi
    done
    "${CC:-cc}" -std=gnu11 -Wall -Wextra -Werror -Iminix/lib/libsys \
        releasetools/test_amd64_driver_announce_key.c -o "$work/driver-key"
    "$work/driver-key"
    echo 'PASS: actual shared driver announcement key fits exactly and refuses incomplete labels'
    compile -Iminix/lib/libblockdriver -c releasetools/test_amd64_trace_ticks.c -o "$work/trace-ticks.o"
    "${CC:-cc}" -m64 -no-pie "$work/trace-ticks.o" -o "$work/trace-ticks"
    "$work/trace-ticks"
    echo "PASS: native coarse block trace timing and unavailable sentinel"
    for name in blockdriver chardriver; do
        directory=minix/lib/lib$name
        mkdir "$work/$name"
        case "$name" in blockdriver) count=7;; chardriver) count=1;; esac
        source_list "$directory" "$work/$name.sources"
        test "$(wc -l < "$work/$name.sources")" = "$count"
        set --
        while IFS= read -r file; do
            obj="$work/$name/${file%.c}.o"
            compile -D_FORTIFY_SOURCE=2 -I"$directory" -c "$directory/$file" -o "$obj"
            check_object "$obj"; set -- "$@" "$obj"
        done < "$work/$name.sources"
        "$target_ar" rcs "$work/lib$name.a" "$@"
        "$target_ranlib" "$work/lib$name.a"
    done
    # Separate storage link gate: use actual source and production library
    # order, with the existing real partial libc and CSU. Never run these
    # executables on the host or insert them into the boot service plan.
    case "${X86_STORAGE_LINK:-no}" in
    no) ;;
    yes)
        directory=minix/lib/libacpi
        test "$(query "$directory" -V '${SRCS}')" = acpi.c
        compile -U_SYSTEM -D_FORTIFY_SOURCE=2 -I"$directory" -c "$directory/acpi.c" -o "$work/acpi.o"
        check_object "$work/acpi.o"
        "$target_ar" rcs "$work/libacpi.a" "$work/acpi.o"
        "$target_ranlib" "$work/libacpi.a"
        # devman provides the ordinary device-event filesystem consumed by
        # devmand. Compile and link its actual filesystem dependency, not a stub.
        directory=minix/lib/libvtreefs
        mkdir "$work/vtreefs"
        source_list "$directory" "$work/vtreefs.sources"
        test "$(wc -l < "$work/vtreefs.sources")" = 10
        set --
        while IFS= read -r file; do
            obj="$work/vtreefs/${file%.c}.o"
            compile -D_FORTIFY_SOURCE=2 -I"$directory" -c "$directory/$file" -o "$obj"
            check_object "$obj"; set -- "$@" "$obj"
        done < "$work/vtreefs.sources"
        "$target_ar" rcs "$work/libvtreefs.a" "$@"
        "$target_ranlib" "$work/libvtreefs.a"
        for name in pci ahci devman; do
            mkdir "$work/storage-$name"
            case "$name" in
            pci)
                directory=minix/drivers/bus/pci
                count=7
                order='-nodefaultlibs -lchardriver -lacpi -lsys -lminc'
                ;;
            ahci)
                directory=minix/drivers/storage/ahci
                count=1
                order='-nodefaultlibs -lblockdriver -lsys -ltimers -lmthread -lsys -lminc'
                ;;
            devman)
                directory=minix/servers/devman
                count=4
                order='-nodefaultlibs -lvtreefs -lfsdriver -lsys -lsys -lminc'
                ;;
            esac
            test "$(query "$directory" -V '${LDADD}')" = "$order"
            source_list "$directory" "$work/storage-$name.sources"
            test "$(wc -l < "$work/storage-$name.sources")" = "$count"
            set --
            while IFS= read -r file; do
                obj="$work/storage-$name/${file%.c}.o"
                case "$name/$file" in
                pci/dev_verbose.c) src=sys/dev/dev_verbose.c;;
                pci/pci_subr.c) src=sys/dev/pci/pci_subr.c;;
                *) src=$directory/$file;;
                esac
                flags=
                [ "$name/$file" != pci/pci_subr.c ] || flags=-D_PCI_SERVER
                compile -D_FORTIFY_SOURCE=2 -I"$directory" -Isys $flags -c "$src" -o "$obj"
                check_object "$obj"; set -- "$@" "$obj"
            done < "$work/storage-$name.sources"
            "$target_ld" -m "$emu" -r "$@" -o "$work/storage-$name.rel"
            case "$name" in
            pci) set -- "$work/libchardriver.a" "$work/libacpi.a" "$work/libsys.a" "$work/libminc-partial.a";;
            ahci) set -- "$work/libblockdriver.a" "$work/libsys.a" "$work/libtimers.a" "$work/libmthread.a" "$work/libsys.a" "$work/libminc-partial.a";;
            devman) set -- "$work/libvtreefs.a" "$work/libfsdriver.a" "$work/libsys.a" "$work/libsys.a" "$work/libminc-partial.a";;
            esac
            "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
                -z max-page-size=4096 -z common-page-size=4096 \
                "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
                "$work/csu/crtbegin.o" "$work/storage-$name.rel" "$@" \
                "$work/csu/crtend.o" "$work/csu/crtn.o" -o "$work/storage-$name.elf"
            "${READELF:-readelf}" -h "$work/storage-$name.elf" > "$work/storage-$name.header"
            grep -Eq 'Class:[[:space:]]+ELF64' "$work/storage-$name.header"
            grep -Eq 'Type:[[:space:]]+EXEC' "$work/storage-$name.header"
            "$nmtool" -u -P "$work/storage-$name.elf" > "$work/storage-$name.undefined"
            if awk '$2=="U"{bad=1} END{exit !bad}' "$work/storage-$name.undefined"; then exit 1; fi
            "${READELF:-readelf}" -lW "$work/storage-$name.elf" > "$work/storage-$name.phdr"
            check_static_service_headers "$work/storage-$name.phdr"
            echo "PASS: actual host-linked static ELF64 $name executable, $count real units and ordered support libraries; no strong imports (not executed)"
        done
        # The complete ACPICA object build is the same checked native
        # inventory as the toolchain gate; this link-only check does not
        # publish an executable into the boot image.
        directory=minix/drivers/power/acpi
        test "$(query "$directory" -V '${LDADD}')" = '-nodefaultlibs -lsys -lsys -lminc'
        mkdir "$work/acpi-link"
        X86_ACPICA_LINK_EXPORT_DIR="$work/acpi-link" \
            sh releasetools/test_x86_native_acpica.sh "$nbmake" "$headers"
        check_object "$work/acpi-link/acpica.rel"
        "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
            -z max-page-size=4096 -z common-page-size=4096 \
            "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
            "$work/csu/crtbegin.o" "$work/acpi-link/acpica.rel" \
            "$work/libsys.a" "$work/libsys.a" "$work/libminc-partial.a" \
            "$work/csu/crtend.o" "$work/csu/crtn.o" -o "$work/acpi-link/acpi.elf"
        "${READELF:-readelf}" -h "$work/acpi-link/acpi.elf" > "$work/acpi-link/header"
        grep -Eq 'Class:[[:space:]]+ELF64' "$work/acpi-link/header"
        grep -Eq 'Type:[[:space:]]+EXEC' "$work/acpi-link/header"
        "$nmtool" -u -P "$work/acpi-link/acpi.elf" > "$work/acpi-link/undefined"
        if awk '$2=="U"{bad=1} END{exit !bad}' "$work/acpi-link/undefined"; then exit 1; fi
        "${READELF:-readelf}" -lW "$work/acpi-link/acpi.elf" > "$work/acpi-link/phdr"
        check_static_service_headers "$work/acpi-link/phdr"
        echo 'PASS: actual host-linked static ELF64 ACPI executable, 151 production units and ordered support libraries; no strong imports (not executed)'
        # Optional separate storage artifact: no additions to either
        # boot service plan or RAM-root startup. Do not overwrite any
        # existing output or publish a partial set.
        if [ -n "${X86_STORAGE_LINK_EXPORT_DIR:-}" ]; then
            export_dir=$X86_STORAGE_LINK_EXPORT_DIR
            test ! -e "$export_dir" && test ! -L "$export_dir" || exit 2
            mkdir "$work/storage-export"
            for name in pci ahci devman; do
                cp "$work/storage-$name.elf" "$work/storage-export/$name.elf"
            done
            cp "$work/acpi-link/acpi.elf" "$work/storage-export/acpi.elf"
            printf 'ELF64 IPC%s\n' "$MINIX_IPC_PAYLOAD" > "$work/storage-export/profile"
            (cd "$work/storage-export" && sha256sum acpi.elf ahci.elf devman.elf pci.elf profile > SHA256SUMS)
            # Use a new directory and verified inventory. This artifact
            # contains native executables only, no configuration or privileges.
            mkdir "$export_dir"
            cp "$work/storage-export/"* "$export_dir/"
            (cd "$export_dir" && sha256sum -c SHA256SUMS)
            echo 'PASS: separate native storage service artifact; no service enrollment or execution'
        fi
        ;;
    *) echo 'X86_STORAGE_LINK must be yes or no' >&2; exit 2;;
    esac
    # Compile/link the real random driver separately, without enrolling a
    # service, supplying entropy, adding device nodes or changing admission.
    case "${X86_RANDOM_LINK:-no}" in
    no) ;;
    yes)
        directory=minix/drivers/system/random
        test "$(query "$directory" -V '${PROG}')" = random
        test "$(query "$directory" -V '${LDADD}')" = '-nodefaultlibs -lchardriver -lsys -lsys -lminc'
        test "$(query "$directory" -V '${FILES}')" = random.conf
        test "$(query "$directory" -V '${FILESNAME}')" = random
        test "$(query "$directory" -V '${FILESDIR}')" = /etc/system.conf.d
        source_list "$directory" "$work/random.sources"
        test "$(tr '\n' ' ' < "$work/random.sources")" = 'main.c random.c virtio_entropy.c rijndael_api.c rijndael_alg.c '
        mkdir "$work/random-link"
        set --
        while IFS= read -r file; do
            case "$file" in
            rijndael_api.c|rijndael_alg.c) src="$directory/aes/$file";;
            *) src="$directory/$file";;
            esac
            obj="$work/random-link/${file%.c}.o"
            compile -D_FORTIFY_SOURCE=2 -I"$directory" -I"$directory/aes" -c "$src" -o "$obj"
            check_object "$obj"; set -- "$@" "$obj"
        done < "$work/random.sources"
        "$target_ld" -m "$emu" -r "$@" -o "$work/random-link/random.rel"
        "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
            -z max-page-size=4096 -z common-page-size=4096 \
            "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
            "$work/csu/crtbegin.o" "$work/random-link/random.rel" \
            "$work/libchardriver.a" "$work/libsys.a" "$work/libsys.a" "$work/libminc-partial.a" \
            "$work/csu/crtend.o" "$work/csu/crtn.o" -o "$work/random-link/random.elf"
        "${READELF:-readelf}" -h "$work/random-link/random.elf" > "$work/random-link/header"
        grep -Eq 'Class:[[:space:]]+ELF64' "$work/random-link/header"
        grep -Eq 'Type:[[:space:]]+EXEC' "$work/random-link/header"
        "$nmtool" -u -P "$work/random-link/random.elf" > "$work/random-link/undefined"
        if awk '$2=="U"{bad=1} END{exit !bad}' "$work/random-link/undefined"; then exit 1; fi
        "${READELF:-readelf}" -lW "$work/random-link/random.elf" > "$work/random-link/phdr"
        check_static_service_headers "$work/random-link/phdr"
        "$nmtool" -P "$work/random-link/random.elf" > "$work/random-link/symbols"
        for sym in random_init random_isseeded random_getbytes sys_getinfo sys_safecopyto chardriver_task; do
            grep -Eq "^$sym [TW] " "$work/random-link/symbols" || { echo "Missing production random provider: $sym"; exit 1; }
        done
        echo 'PASS: actual host-linked static ELF64 random service, five production units and ordered libraries; not enrolled or executed'
        ;;
    *) echo 'X86_RANDOM_LINK must be yes or no' >&2; exit 2;;
    esac
    directory=minix/drivers/storage/memory
    test "$(query "$directory" -V '${SRCS}')" = 'memory.c imgrd.mfs'
    test "$(query "$directory" -V '${OBJS}')" = 'memory.o imgrd.o'
    test "$(query "$directory" -V '${LDADD}')" = '-nodefaultlibs -lblockdriver -lchardriver -lsys -lminc'
    build_memory_root()
    {
    mkdir "$work/memory"
    case "$#" in
        2) X86_STARTUP_UTILITIES="${X86_STARTUP_UTILITIES:-no}" sh releasetools/build_amd64_qualification_ramdisk.sh "$nbmake" "$work/mfs.elf" "$work/memory" "$@";;
        *) X86_STAGE_LOGIN_ROOT="${X86_LOGIN_ROOT:-no}" \
           X86_STAGE_STARTUP_UTILITIES="${X86_STARTUP_UTILITIES:-no}" \
           X86_STARTUP_UTILITIES=no sh releasetools/build_amd64_qualification_ramdisk.sh "$nbmake" "$work/mfs.elf" "$work/memory" "$@";;
    esac
    (cd "$work/memory" && "${OBJCOPY:-objcopy}" -I binary -B i386:x86-64 -O elf64-x86-64 imgrd.mfs imgrd.o &&
        "${OBJCOPY:-objcopy}" --add-section .note.GNU-stack=/dev/null --set-section-flags .note.GNU-stack=readonly imgrd.o)
    "${READELF:-readelf}" -SW "$work/memory/imgrd.o" > "$work/imgrd.sections"
    awk '/[.]note[.]GNU-stack/ {n++; if ($0 ~ /[[:space:]]X[[:space:]]/) bad=1} END{exit n!=1 || bad}' "$work/imgrd.sections"
    "${OBJCOPY:-objcopy}" -O binary -j .data "$work/memory/imgrd.o" "$work/memory/imgrd.readback"
    cmp "$work/memory/imgrd.mfs" "$work/memory/imgrd.readback"
    check_object "$work/memory/imgrd.o"
    compile -D_FORTIFY_SOURCE=2 -I"$directory" -c "$directory/memory.c" -o "$work/memory/memory.o"
    check_object "$work/memory/memory.o"
    "$target_ld" -m "$emu" -r "$work/memory/memory.o" "$work/memory/imgrd.o" -o "$work/memory.rel"
    "$target_ld" -m "$emu" -r "$work/memory.rel" "$work/libblockdriver.a" "$work/libchardriver.a" "$work/libsys.a" "$work/libminc-partial.a" -o "$work/memory-support.rel"
    "$nmtool" -u -P "$work/memory-support.rel" > "$work/memory.imports"
    awk '$2=="U"{print $1}' "$work/memory.imports" | sort -u > "$work/memory.strong"
    echo "memory STRONG IMPORTS"; cat "$work/memory.strong"
    "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
        -z max-page-size=4096 -z common-page-size=4096 \
        "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
        "$work/csu/crtbegin.o" "$work/memory.rel" "$work/libblockdriver.a" "$work/libchardriver.a" \
        "$work/libsys.a" "$work/libminc-partial.a" "$work/csu/crtend.o" "$work/csu/crtn.o" -o "$work/memory.elf"
    "${READELF:-readelf}" -h "$work/memory.elf" > "$work/memory.header"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/memory.header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$work/memory.header"
    "$nmtool" -u -P "$work/memory.elf" > "$work/memory.undefined"
    if awk '$2=="U"{bad=1} END{exit !bad}' "$work/memory.undefined"; then exit 1; fi
    "$nmtool" -g --defined-only -P "$work/memory.elf" > "$work/memory.defs"
    for symbol in _start main; do
        awk -v s="$symbol" '$1==s && $2=="T" {n++} END{exit n!=1}' "$work/memory.defs"
    done
    "${READELF:-readelf}" -lW "$work/memory.elf" > "$work/memory.phdr"
    check_static_service_headers "$work/memory.phdr"
    image_size=$(wc -c < "$work/memory.elf" | tr -d ' ')
    case "$image_size" in ''|*[!0-9]*) exit 1;; esac
    sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/rs-preflight.c" > "$work/memory-preflight.c"
    head -c 4096 "$work/memory.elf" | od -An -v -tu1 |
        awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/memory-preflight.c"
    sed -n '/^};$/,$p' "$work/rs-preflight.c" |
        sed "s/\.filesize=[0-9][0-9]*/.filesize=$image_size/;s/native RS image/native memory image/" >> "$work/memory-preflight.c"
    compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections -c "$work/memory-preflight.c" -o "$work/memory-preflight.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/memory-preflight.o" "$work/boot-loader.o" -o "$work/memory-preflight"
    if "$work/memory-preflight" > "$work/memory-preflight.out" 2>&1; then
        cat "$work/memory-preflight.out"
    else
        status=$?
        cat "$work/memory-preflight.out" >&2
        exit "$status"
    fi
    echo 'PASS: actual host-linked static ELF64 memory with real block/character libraries and qualification MFS ramdisk; not executed'
    if [ -n "${X86_QUALIFICATION_USERLAND:-}" ]; then
        sh releasetools/check_amd64_embedded_mfs.sh "$work/memory.elf" "$work/memory/imgrd.mfs"
    fi
    if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
        if [ -n "${X86_QUALIFICATION_USERLAND:-}" ]; then
            cp "$work/memory/imgrd.mfs" "$X86_VM_BOOT_EXPORT_DIR/imgrd.mfs"
        fi
        cp "$work/memory.elf" "$X86_VM_BOOT_EXPORT_DIR/memory.elf"
        cp "$work/memory.header" "$work/memory.phdr" "$X86_VM_BOOT_EXPORT_DIR/"
    fi
    if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
        (cd "$X86_VM_BOOT_EXPORT_DIR" && sha256sum vm-boot.elf rs.elf pm.elf vfs.elf ds.elf sched.elf mib.elf pfs.elf mfs.elf memory.elf > SHA256SUMS)
    fi
    }
    build_memory_root
    for fixture in small large; do
        flags=
        if [ "$fixture" = large ]; then flags=-DLARGE_BOOT_IMAGE; fi
        x86_archive_compile -D__NetBSD__ -D_MINIX $flags -fno-pie -nostdinc -I"$inc" -isystem "$builtin" -Iminix \
            -c releasetools/amd64_transfer/service.S -o "$work/fixture-$fixture.o"
        "$target_ld" -m "$emu" -z max-page-size=4096 --fatal-warnings \
            -T releasetools/amd64_transfer/vm.lds "$work/fixture-$fixture.o" -o "$work/fixture-$fixture.elf"
        fixture_size=$(wc -c < "$work/fixture-$fixture.elf" | tr -d ' ')
        sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/rs-preflight.c" > "$work/fixture-$fixture.c"
        head -c 4096 "$work/fixture-$fixture.elf" | od -An -v -tu1 | \
            awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/fixture-$fixture.c"
        sed -n '/^};$/,$p' "$work/rs-preflight.c" | \
            sed "s/\.filesize=[0-9][0-9]*/.filesize=$fixture_size/;s/native RS image/native fixture-$fixture image/" >> "$work/fixture-$fixture.c"
        compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections \
            -c "$work/fixture-$fixture.c" -o "$work/fixture-$fixture-preflight.o"
        "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/fixture-$fixture-preflight.o" "$work/boot-loader.o" -o "$work/fixture-$fixture-preflight"
        "$work/fixture-$fixture-preflight" > "$work/fixture-$fixture-preflight.out"
        cat "$work/fixture-$fixture-preflight.out"
    done
    # Inert, never-executed ELF fixtures exercise the actual service
    # image planner around the larger manifest. The compact old 1280-page
    # ceiling must no longer reject an ordinary image like the hosted
    # expanded MEMORY, while an image above the new bound still fails.
    cat > "$work/service-capacity.S" <<'S'
.section .text.start,"ax"
.globl _start
_start: ret
.section .data,"aw"
.byte 1
.section .bss,"aw",@nobits
.balign 4096
.skip SERVICE_CAPACITY_PAGES*4096
.section .note.GNU-stack,"",@progbits
S
    for fixture in near over; do
        case "$fixture" in near) fixture_pages=$((${bind_pages%u}-${heap_pages%u}-32));; over) fixture_pages=${bind_pages%u};; esac
        x86_archive_compile -D__NetBSD__ -D_MINIX -DSERVICE_CAPACITY_PAGES="$fixture_pages" \
            -c "$work/service-capacity.S" -o "$work/capacity-$fixture.o"
        "$target_ld" -m "$emu" -z max-page-size=4096 --fatal-warnings \
            -T releasetools/amd64_transfer/vm.lds "$work/capacity-$fixture.o" -o "$work/capacity-$fixture.elf"
        fixture_size=$(wc -c < "$work/capacity-$fixture.elf" | tr -d ' ')
        sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/rs-preflight.c" > "$work/capacity-$fixture.c"
        head -c 4096 "$work/capacity-$fixture.elf" | od -An -v -tu1 | \
            awk '{for(i=1;i<=NF;i++) printf "%s,", $i; print ""}' >> "$work/capacity-$fixture.c"
        sed -n '/^};$/,$p' "$work/rs-preflight.c" | \
            sed "s/\.filesize=[0-9]*/.filesize=$fixture_size/;s/native RS image/native capacity-$fixture image/g" >> "$work/capacity-$fixture.c"
        compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections \
            -c "$work/capacity-$fixture.c" -o "$work/capacity-$fixture-model.o"
        "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/capacity-$fixture-model.o" "$work/boot-loader.o" -o "$work/capacity-$fixture-model"
        if [ "$fixture" = near ]; then
            "$work/capacity-$fixture-model" > "$work/capacity-$fixture.out"
            cat "$work/capacity-$fixture.out"
            awk -v heap="${heap_pages%u}" -v cap="${bind_pages%u}" '/^PASS: native capacity-near image preflight:/ {if ($8+heap<=1280 || $8+heap>cap)exit 2; ++n} END{if(n!=1)exit 1}' "$work/capacity-$fixture.out"
        else
            if "$work/capacity-$fixture-model" > "$work/capacity-$fixture.out" 2>&1; then
                echo "oversized service image incorrectly accepted" >&2; exit 1
            else
                test "$?" -eq 3
            fi
            grep -F "exceed ${bind_pages%u}-page service manifest" "$work/capacity-$fixture.out"
        fi
    done
    # The actual native transfer test loads ten real images, one
    # small peer image and one large init fixture. Every loader plan
    # includes segment and stack pages; VM also reserves service tables.
    page_count()
    {
        awk '/^PASS: native .* image preflight:/ {if ($8 !~ /^[0-9]+$/ || ++n!=1)exit 2; v=$8} END{if(n!=1)exit 1; print v}' "$1"
    }
    total=$(page_count "$work/boot-preflight.out")
    tables=$(awk '/^PASS: native VM image preflight:/ {if ($11 !~ /^[0-9]+$/ || ++n!=1)exit 2; v=$11} END{if(n!=1)exit 1; print v}' "$work/boot-preflight.out")
    total=$((total+tables))
    for name in rs pm vfs ds sched mib pfs mfs memory; do
        pages=$(page_count "$work/$name-preflight.out")
        total=$((total+pages))
    done
    fixture_small=$(page_count "$work/fixture-small-preflight.out")
    fixture_large=$(page_count "$work/fixture-large-preflight.out")
    total=$((total+fixture_small+fixture_large))
    reserve=$(awk '$1=="#define" && $2=="AMD64_NATIVE_BOOT_PAYLOAD_PAGES" {sub(/u$/,"",$3); if($3 !~ /^[0-9]+$/ || ++n!=1)exit 2; v=$3} END{if(n!=1)exit 1; print v}' minix/kernel/arch/x86_64/include/native_handoff.h)
    # The expanded root plus actual TTY and INIT does not load either
    # fixture. Keep its hypothetical footprint visible but enforce the
    # reserve on the precise twelve-image plan below. All legacy fixture
    # configurations retain their original admission check.
    if [ -n "${X86_QUALIFICATION_USERLAND:-}" ] && [ "${X86_TTY_LINK:-no}" = yes ]; then
        printf 'REFERENCE: unused ten-service + two-fixture loader plan needs %s pages; reserve %s pages\n' "$total" "$reserve"
    else
        test "$total" -le "$reserve" || { echo "aggregate boot image pages $total exceed reserve $reserve" >&2; exit 1; }
        printf 'PASS: actual ten-service + two-fixture loader plan needs %s pages including %s service-table pages; reserve %s pages\n' "$total" "$tables" "$reserve"
    fi
fi

# Link the actual PC TTY service only when explicitly requested. A
# separate QEMU-only trial may admit this checked image instead of the
# RS fixture. Native hardware/IRQ and runtime mapping remain unqualified;
# no production release or permission change is implied.
case "${X86_TTY_LINK:-no}" in
no) ;;
yes)
    # Native service panic diagnostics must not treat an omitted RBP
    # frame as a pointer. Execute only an ordinary host caller, never
    # the candidate MINIX service in the host process.
    compile -DUSE_SYSDEBUG=1 -fomit-frame-pointer -c "$sys/stacktrace.c" -o "$work/stacktrace-host.o"
    "$nmtool" -u -P "$work/stacktrace-host.o" > "$work/stacktrace-host.imports"
    if grep -Eq '^get_bp[[:space:]]+U' "$work/stacktrace-host.imports"; then exit 1; fi
    cat > "$work/stacktrace-host.c" <<'C'
void util_stacktrace(void);
int main(void)
{
    util_stacktrace();
    return 0;
}
C
    "${CC:-cc}" -m64 -O2 -fomit-frame-pointer -no-pie "$work/stacktrace-host.c" \
        "$work/stacktrace-host.o" -o "$work/stacktrace-host"
    "$work/stacktrace-host" > "$work/stacktrace-host.out"
    grep -Eq '^0x[0-9a-f]+ \(AMD64 full unwind unavailable\)$' "$work/stacktrace-host.out"
    echo 'PASS: actual native-width service panic trace reports immediate caller without unverified frame walk'
    tty=minix/drivers/tty/tty
    # Exercise actual input logic with an ordinary local delivery fixture.
    compile -I"$tty" -I"$root" -Dmain=tty_service_main -ffunction-sections -fdata-sections \
        -c "$tty/tty.c" -o "$work/tty-input-production.o"
    compile -I"$tty" -I"$root" -ffunction-sections -fdata-sections \
        -c releasetools/test_amd64_tty_input.c -o "$work/tty-input-test.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections \
        "$work/tty-input-test.o" "$work/tty-input-production.o" -o "$work/tty-input-test"
    "$work/tty-input-test"
    test "$(query "$tty" -V '${SRCS}')" = 'console.c keyboard.c rs232.c gop_font.S tty.c tty_output.c'
    test "$(query "$tty" -V '${LDADD}')" = '-nodefaultlibs -lchardriver -lsys -ltimers -lsys -lminc'
    mkdir "$work/tty"
    set --
    for file in console.c keyboard.c rs232.c gop_font.S tty.c tty_output.c; do
        case "$file" in tty.c|tty_output.c) src="$tty/$file";; *) src="$tty/arch/i386/$file";; esac
        obj="$work/tty/${file%.*}.o"
        compile -D_FORTIFY_SOURCE=2 -I"$tty" -I"$root" \
            "-DGOP_FONT_FILE=\"$root/etc/fonts/cp437.fnt\"" -c "$src" -o "$obj"
        check_object "$obj"
        set -- "$@" "$obj"
    done
    "$target_ld" -m "$emu" -r "$@" -o "$work/tty.rel"
    "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
        -z max-page-size=4096 -z common-page-size=4096 \
        "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
        "$work/csu/crtbegin.o" "$work/tty.rel" "$work/libchardriver.a" \
        "$work/libsys.a" "$work/libtimers.a" "$work/libsys.a" \
        "$work/libminc-partial.a" "$work/csu/crtend.o" "$work/csu/crtn.o" \
        -o "$work/tty.elf"
    "${READELF:-readelf}" -h "$work/tty.elf" > "$work/tty.header"
    "${READELF:-readelf}" -lW "$work/tty.elf" > "$work/tty.phdr"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/tty.header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$work/tty.header"
    "$nmtool" -u -P "$work/tty.elf" > "$work/tty.undefined"
    if awk '$2=="U"{bad=1} END{exit !bad}' "$work/tty.undefined"; then exit 1; fi
    check_static_service_headers "$work/tty.phdr"
    # Account for the exact actual TTY ELF rather than the small fixture.
    tty_size=$(wc -c < "$work/tty.elf" | tr -d ' ')
    case "$tty_size" in ''|*[!0-9]*) exit 1;; esac
    sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/rs-preflight.c" > "$work/tty-preflight.c"
    head -c 4096 "$work/tty.elf" | od -An -v -tu1 |
        awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/tty-preflight.c"
    sed -n '/^};$/,$p' "$work/rs-preflight.c" |
        sed "s/\.filesize=[0-9][0-9]*/.filesize=$tty_size/;s/native RS image/native TTY image/" >> "$work/tty-preflight.c"
    compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections \
        -c "$work/tty-preflight.c" -o "$work/tty-preflight.o"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/tty-preflight.o" "$work/boot-loader.o" -o "$work/tty-preflight"
    "$work/tty-preflight" > "$work/tty-preflight.out"
    cat "$work/tty-preflight.out"
    tty_pages=$(page_count "$work/tty-preflight.out")
    tty_total=$((total-fixture_small+tty_pages))
    if [ -n "${X86_QUALIFICATION_USERLAND:-}" ]; then
        printf 'REFERENCE: unused eleven-service + one-fixture loader plan needs %s pages; reserve %s pages\n' "$tty_total" "$reserve"
    else
        test "$tty_total" -le "$reserve" || { echo "eleven-service image pages $tty_total exceed reserve $reserve" >&2; exit 1; }
        printf 'PASS: actual eleven-service + one-fixture loader plan needs %s pages including %s service-table pages; reserve %s pages\n' "$tty_total" "$tables" "$reserve"
    fi
    # In the expanded root trial the real installed INIT replaces the
    # large fixture. The staging test has compared every mapped byte and
    # program header to the unstripped ELF used by the firmware.
    if [ -n "${X86_QUALIFICATION_USERLAND:-}" ]; then
        init_elf="$X86_QUALIFICATION_USERLAND/init.elf"
        init_size=$(wc -c < "$init_elf" | tr -d ' ')
        case "$init_size" in ''|*[!0-9]*) exit 1;; esac
        sed -n '1,/static _Alignas(16) unsigned char header\[\]={/p' "$work/rs-preflight.c" > "$work/init-preflight.c"
        head -c 4096 "$init_elf" | od -An -v -tu1 |
            awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}' >> "$work/init-preflight.c"
        init_stack=$(awk '$2=="PT64_NATIVE_INIT_STACK_BYTES" {sub(/u$/, "", $3); print $3}' "$bind_header")
        case "$init_stack" in ''|*[!0-9]*) exit 1;; esac
        test "$init_stack" -ge 131072 && test $((init_stack % 4096)) -eq 0
        sed -n '/^};$/,$p' "$work/rs-preflight.c" |
            sed "s/\.filesize=[0-9][0-9]*/.filesize=$init_size/;s/stack_size=64\*1024/stack_size=$init_stack/;s/native RS image/native INIT image/" >> "$work/init-preflight.c"
        compile -Iminix/kernel/arch/x86_64/include -ffunction-sections -fdata-sections -c "$work/init-preflight.c" -o "$work/init-preflight.o"
        "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/init-preflight.o" "$work/boot-loader.o" -o "$work/init-preflight"
        "$work/init-preflight" > "$work/init-preflight.out"
        cat "$work/init-preflight.out"
        init_pages=$(page_count "$work/init-preflight.out")
        full_total=$((tty_total-fixture_large+init_pages))
        test "$full_total" -le "$reserve" || { echo "twelve-service image pages $full_total exceed reserve $reserve" >&2; exit 1; }
        printf 'PASS: actual twelve-service loader plan needs %s pages including %s service-table pages; reserve %s pages\n' "$full_total" "$tables" "$reserve"
        # The login image is only used with the real INIT and TTY. Retain
        # both earlier fixture gates and the ordinary twelve-service check.
        if [ -n "${X86_LOGIN_HASH_FILE:-}" ]; then
            if [ "${X86_STARTUP_UTILITIES:-no}" = yes ]; then
                rtc=minix/drivers/clock/readclock
                test "$(query "$rtc" -V '${SRCS}')" = "readclock.c forward.c forward.h arch_readclock.c"
                mkdir "$work/rtc"
                for unit in readclock forward arch/i386/arch_readclock; do
                    obj="$work/rtc/${unit##*/}.o"
                    compile -D_FORTIFY_SOURCE=2 -I"$rtc" -iquote minix/include/arch/i386/include \
                        -c "$rtc/$unit.c" -o "$obj"
                    check_object "$obj"
                done
                "$target_ld" -m "$emu" -static --no-undefined -e _start -z noexecstack \
                    -z max-page-size=4096 -z common-page-size=4096 \
                    "$work/csu/crt0.o" "$work/csu/common.o" "$work/csu/crti.o" \
                    "$work/csu/crtbegin.o" "$work/rtc/"*.o --start-group \
                    "$work/libsys.a" "$work/libtimers.a" "$work/libminc-partial.a" \
                    --end-group "$work/csu/crtend.o" "$work/csu/crtn.o" -o "$work/readclock.drv.elf"
                "$nmtool" -u -P "$work/readclock.drv.elf" > "$work/rtc.undefined"
                awk '$2=="U"{exit 1}' "$work/rtc.undefined"
                "${READELF:-readelf}" -lW "$work/readclock.drv.elf" > "$work/rtc.phdr"
                check_static_service_headers "$work/rtc.phdr"
            fi
            before=$(page_count "$work/memory-preflight.out")
            mv "$work/memory" "$work/shell-memory"
            directory=minix/drivers/storage/memory
            # The expanded root embeds the smaller earlier MEMORY service.
            # Both independent variants must use that exact same input:
            # never recursively embed the archive-enlarged RAM disk.
            if [ -n "${X86_VM_INSTALL_EXPORT_DIR:-}" ]; then
                test "${X86_ARCHIVE_GUEST_CHECK:-no}" = yes
                test -n "${X86_VM_BOOT_EXPORT_DIR:-}"
                test "$X86_VM_INSTALL_EXPORT_DIR" != "$X86_VM_BOOT_EXPORT_DIR"
                cp "$work/memory.elf" "$work/shell-memory.elf"
            fi
            case "${X86_STORAGE_LINK_STAGING:-no}" in
                no) build_memory_root "$X86_QUALIFICATION_USERLAND" "$X86_LOGIN_HASH_FILE";;
                yes) test "${X86_STORAGE_LINK:-no}" = yes
                     test -n "${X86_STORAGE_LINK_EXPORT_DIR:-}"
                     test "${X86_ARCHIVE_GUEST_CHECK:-no}" = no
                     test -z "${X86_VM_INSTALL_EXPORT_DIR:-}"
                     (
                         export X86_ARCHIVE_GUEST_CHECK=storage
                         export X86_QUALIFICATION_STORAGE_DIR="$X86_STORAGE_LINK_EXPORT_DIR"
                         build_memory_root "$X86_QUALIFICATION_USERLAND" "$X86_LOGIN_HASH_FILE"
                     );;
                *) exit 2;;
            esac
            after=$(page_count "$work/memory-preflight.out")
            login_total=$((full_total-before+after))
            test "$login_total" -le "$reserve" || {
                echo "login root requires $login_total pages, reserve $reserve" >&2
                exit 1
            }
            printf 'PASS: login root, twelve real images, %s pages including %s table pages, reserve %s\n' "$login_total" "$tables" "$reserve"
            if [ -n "${X86_VM_INSTALL_EXPORT_DIR:-}" ]; then
                mkdir "$X86_VM_INSTALL_EXPORT_DIR"
                for name in vm-boot rs pm vfs ds sched mib pfs mfs; do
                    cp "$X86_VM_BOOT_EXPORT_DIR/$name.elf" "$X86_VM_INSTALL_EXPORT_DIR/$name.elf"
                done
                mv "$work/memory" "$work/archive-memory"
                cp "$work/shell-memory.elf" "$work/memory.elf"
                (
                    export X86_ARCHIVE_GUEST_CHECK=installer
                    export X86_VM_BOOT_EXPORT_DIR="$X86_VM_INSTALL_EXPORT_DIR"
                    build_memory_root "$X86_QUALIFICATION_USERLAND" "$X86_LOGIN_HASH_FILE"
                )
                after=$(page_count "$work/memory-preflight.out")
                installer_total=$((full_total-before+after))
                test "$installer_total" -le "$reserve" || {
                    echo "installer root requires $installer_total pages, reserve $reserve" >&2
                    exit 1
                }
                printf 'PASS: installer-only login root, twelve real images, %s pages including %s table pages, reserve %s\n' "$installer_total" "$tables" "$reserve"
            fi
        fi
    fi
    if [ -n "${X86_VM_BOOT_EXPORT_DIR:-}" ]; then
        cp "$work/tty.elf" "$work/tty.header" "$work/tty.phdr" "$X86_VM_BOOT_EXPORT_DIR/"
        (cd "$X86_VM_BOOT_EXPORT_DIR" && sha256sum tty.elf >> SHA256SUMS)
    fi
    if [ -n "${X86_VM_INSTALL_EXPORT_DIR:-}" ]; then
        cp "$work/tty.elf" "$X86_VM_INSTALL_EXPORT_DIR/tty.elf"
        (cd "$X86_VM_INSTALL_EXPORT_DIR" && sha256sum tty.elf >> SHA256SUMS)
        test "$(wc -l < "$X86_VM_INSTALL_EXPORT_DIR/SHA256SUMS")" -eq 11
        (cd "$X86_VM_INSTALL_EXPORT_DIR" && sha256sum -c SHA256SUMS)
    fi
    echo 'PASS: actual host-linked static ELF64 TTY executable, five production C units + font + real libraries; not executed'
    ;;
*) echo 'X86_TTY_LINK must be yes or no' >&2; exit 2;;
esac
