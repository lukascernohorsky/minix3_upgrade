#!/bin/sh
# Link the production VM object set with its real libsys/libexec archives.
# This is an ELF64 relocatable dependency gate, not a VM executable or boot.
# libminc and native VM table operations remain explicit link prerequisites.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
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
source_list "$vm" "$work/vm.sources"
test "$(wc -l < "$work/vm.sources")" = 31
query "$vm" -V '${OBJS}' > "$work/vm.rawobjs"
awk '{for(i=1;i<=NF;i++) print $i}' "$work/vm.rawobjs" > "$work/vm.objs"
sed 's/\.c$/.o/' "$work/vm.sources" > "$work/vm.expected"
cmp "$work/vm.objs" "$work/vm.expected"
set --
while IFS= read -r name; do
    if [ -f "$vm/$name" ]; then src="$vm/$name"; else src="$vm/arch/x86_64/$name"; fi
    test -f "$src"
    obj="$work/vm/${name%.c}.o"
    compile -I"$vm" -I"$vm/arch/x86_64" -c "$src" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done < "$work/vm.sources"
"$target_ld" -m "$emu" -r "$@" -o "$work/vm.rel"
check_object "$work/vm.rel"
source_list "$sys" "$work/sys.sources"
# Coverage is optional and intentionally disabled; PCI, live update and debug
# objects are the actual NBMake graph. Their runtime behavior is not tested here.
test "$(wc -l < "$work/sys.sources")" = 114
set --
while IFS= read -r name; do
    src=
    for path in "$sys/$name" "$sys/arch/x86_64/$name" "$sys/arch/x86/$name"; do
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
printf 'PASS: %s ELF64 production VM (payload %s) 31 objects + libsys 114 + libexec 2; %s direct imports resolved\n' "$label" "$MINIX_IPC_PAYLOAD" "$(wc -l < "$work/resolvable" | tr -d ' ')"
printf 'NOT FULL LINK: %s remaining strong imports after actual archive prefix\n' "$(wc -l < "$work/strong.after" | tr -d ' ')"
cat "$work/strong.after"
