#!/bin/sh
# Compile the actual i386 production libsys utility provider objects
# and verify that the legacy public sysutil interface remains compatible.
# No target execution, system call, IPC provider or kernel work.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
cc=${CC:-cc}
case "$("$cc" --version)" in
  *clang*) active_cc=clang;;
  *GCC*|*gcc*|*'Free Software Foundation'*) active_cc=gcc;;
  *) exit 2;;
esac
mkdir -p "$work/inc/machine" "$work/obj"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$root/$dir/"*; do
        ln -sf "$header" "$work/inc/machine/${header##*/}"
    done
done
ln -s "$root/sys/arch/i386/include" "$work/inc/i386"
ln -s "$root/sys/arch/x86/include" "$work/inc/x86"
ln -s "$root/minix/include/minix/ipc_abi/legacy/minix" "$work/inc/minix"
ln -s "$root/sys/sys/stdint.h" "$work/inc/stdint.h"
builtin=$("$cc" -m32 -print-file-name=include)
test -d "$builtin"
cpp="-nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM -I$work/inc -I$root/minix/include -I$root/include -I$root/sys -I$root/common/include -isystem $builtin"
query()
{
    dir=$1; shift
    MAKEOBJDIR="$work/obj" MAKESYSPATH="$root/share/mk" CPPFLAGS="$cpp" \
      CFLAGS="-ffreestanding -fno-builtin -fno-stack-protector -fno-pie -fno-pic -std=gnu99 -Wall -Werror -O2" \
      "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
      MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$root" \
      _SRC_TOP_OBJ_="$work/obj" USETOOLS=no MKUNPRIVED=yes \
      CC="$cc -m32 -D__minix" ACTIVE_CC="$active_cc" \
      MKPIC=no MKPROFILE=no MKDEBUG=no "$@"
}
query minix/include/minix -V '${INCS}' > "$work/raw"
awk '{ for(i=1;i<=NF;i++) print $i }' "$work/raw" > "$work/headers"
test "$(grep -Fxc utility_helpers.h "$work/headers")" -eq 1
test "$(grep -Fxc sysutil.h "$work/headers")" -eq 1
# An installed public header equally needs a release-set entry. checkflist
# runs much later in a complete build; detect missing/duplicate entries now.
awk '{print "./usr/include/minix/" $0}' "$work/headers" > "$work/expected-set"
awk 'NR==FNR {needed[$1]=1; next}
     $1 in needed {if ($2=="minix-comp" && NF==2) seen[$1]++; else bad=1}
     END {for (path in needed) if (seen[path]!=1) {
         print "Missing or duplicate MINIX release-set header: " path > "/dev/stderr"; bad=1
     } exit bad}' "$work/expected-set" "$root/distrib/sets/lists/minix-comp/mi"
echo "PASS: actual MINIX public header installation manifest covered exactly once by minix-comp set"
query minix/lib/libsys -V '${OBJS}' > "$work/raw"
awk '{ for(i=1;i<=NF;i++) print $i }' "$work/raw" > "$work/objects"
for name in env_parse sqrt_approx; do
    test "$(grep -Fxc "$name.o" "$work/objects")" -eq 1
done
if ! query minix/lib/libsys env_parse.o sqrt_approx.o > "$work/build.log" 2>&1; then
    cat "$work/build.log"; exit 1
fi
for name in env_parse sqrt_approx; do
    readelf -h "$work/obj/$name.o" > "$work/elf"
    grep -Eq 'Class:[[:space:]]+ELF32$' "$work/elf"
    grep -Eq 'Machine:[[:space:]]+Intel 80386$' "$work/elf"
    grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
    nm -g -P "$work/obj/$name.o" > "$work/symbols"
    awk -v sym="$name" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
done
nm -u -P "$work/obj/env_parse.o" > "$work/imports"
for sym in env_get_param env_panic; do
    awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/imports"
done
cat > "$work/consumer.c" <<'CLIENT'
#include <minix/sysutil.h>
#include <minix/utility_helpers.h>
_Static_assert(sizeof(u32_t)==sizeof(uint32_t), "exact legacy type");
_Static_assert(EP_BUF_SIZE==128 && EP_UNSET==0 && EP_OFF==1 &&
    EP_ON==2 && EP_SET==3 && EP_EGETKENV==4, "legacy return values");
u32_t (*legacy_sqrt_call)(u32_t) = sqrt_approx;
int (*legacy_env_call)(const char *,const char *,int,long *,long,long) = env_parse;
CLIENT
# The native compiler supplies no host OS headers.
"$cc" -m32 -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_MINIX_SYSTEM -D_SYSTEM \
    -nostdinc "-I$work/inc" "-I$root/minix/include" "-I$root/include" "-I$root/sys" \
    "-I$root/common/include" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
    -c "$work/consumer.c" -o "$work/consumer.o"
readelf -h "$work/consumer.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF32$' "$work/elf"
nm -u -P "$work/consumer.o" > "$work/imports"
for sym in sqrt_approx env_parse; do
    awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/imports"
done
echo 'PASS: actual i386 production env_parse and sqrt_approx objects, installed header manifest and legacy public API (compile-only)'
# The same inherited request-number regression is used by the native
# x86 compiler lanes; this compile-only i386 check uses source headers.
. "$root/releasetools/x86-ioctl-header-cases.sh"
ioctl_compile()
{
    "$cc" -m32 -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -nostdinc "-I$work/inc" "-I$root/minix/include" "-I$root/include" "-I$root/sys" \
        "-I$root/common/include" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
        -fsyntax-only "$1"
}
x86_ioctl_header_cases
echo 'PASS: i386 eight inherited ioctl header orders preserve request values (strict compile-only)'
