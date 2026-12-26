#!/bin/sh
# Compile-only regression of the MINIX i386 makecontext declaration and
# the actual production bsd.lib.mk archive rule, using benign fixtures.
# No target execution, kernel build, VM or filesystem modifications.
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
  *) echo "Unsupported local C compiler" >&2; exit 2;;
esac

# Use actual checked-in i386 and MINIX machine headers. The compiler's
# builtin headers are allowed but never the host OS's system headers.
mkdir -p "$work/inc/machine"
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
cat > "$work/context.c" <<'C'
#include <ucontext.h>
_Static_assert(sizeof(void *) == 4, "i386 pointer width");
static void callback(void) {}
void f(ucontext_t *);
void f(ucontext_t *ctx)
{
    void (*fn)(ucontext_t *, void (*)(void), int, ...) = makecontext;
    fn(ctx, callback, 0);
}
C
"$cc" -m32 -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -nostdinc "-I$work/inc" "-I$root/include" "-I$root/sys" -isystem "$builtin" \
    -std=gnu99 -Wall -Wextra -Wstrict-prototypes -Werror \
    -c "$work/context.c" -o "$work/context.o"
readelf -h "$work/context.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF32$' "$work/elf"
grep -Eq 'Machine:[[:space:]]+Intel 80386$' "$work/elf"
nm -u -P "$work/context.o" > "$work/imports"
awk '$1 == "makecontext" && $2 == "U" {found=1} END {exit !found}' "$work/imports"
echo "PASS: real i386 MINIX makecontext prototype with strict diagnostics (compile-only)"

# Compile the actual DDEKit call expression against the public declaration.
# Keep the fixture limited to the types needed by that expression; target
# context creation and scheduling are not exercised by this host-side gate.
ddekit_call=$(grep -F 'makecontext(&th->ctx,' "$root/minix/lib/libddekit/src/thread.c")
test "$(printf '%s\n' "$ddekit_call" | wc -l)" -eq 1
{
    cat <<'C'
#include <ucontext.h>
typedef struct { ucontext_t ctx; } ddekit_thread_t;
static void _ddekit_thread_start(ddekit_thread_t *th) { (void)th; }
void f(ddekit_thread_t *);
void f(ddekit_thread_t *th)
{
C
    printf '%s\n' "$ddekit_call"
    printf '}\n'
} > "$work/ddekit-context.c"
"$cc" -m32 -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
    -nostdinc "-I$work/inc" "-I$root/include" "-I$root/sys" -isystem "$builtin" \
    -std=gnu99 -Wall -Wextra -Wstrict-prototypes -Werror \
    -c "$work/ddekit-context.c" -o "$work/ddekit-context.o"
readelf -h "$work/ddekit-context.o" > "$work/ddekit-elf"
grep -Eq 'Class:[[:space:]]+ELF32$' "$work/ddekit-elf"
grep -Eq 'Machine:[[:space:]]+Intel 80386$' "$work/ddekit-elf"
nm -u -P "$work/ddekit-context.o" > "$work/ddekit-imports"
awk '$1 == "makecontext" && $2 == "U" {found=1} END {exit !found}' "$work/ddekit-imports"
echo "PASS: actual DDEKit variadic makecontext call with strict diagnostics (compile-only)"

mkdir "$work/src" "$work/obj"
cat > "$work/src/Makefile" <<'MAKE'
LIB=toy
SRCS=alpha.c beta.c
.if defined(TOY_DUPLICATE)
SRCS+=alpha.c
.endif
.include <bsd.lib.mk>
MAKE
printf '%s\n' 'int beta(void); int alpha(void); int alpha(void) { return beta() + 1; }' > "$work/src/alpha.c"
printf '%s\n' 'int beta(void); int beta(void) { return 2; }' > "$work/src/beta.c"
cat > "$work/tsort-bad" <<'BAD'
#!/bin/sh
printf '%s\n' alpha.o alpha.o
BAD
cat > "$work/tsort-error" <<'BAD'
#!/bin/sh
printf '%s\n' alpha.o beta.o
exit 2
BAD
cat > "$work/tsort-host-cycle" <<'BAD'
#!/bin/sh
printf '%s\n' alpha.o beta.o
exit 1
BAD
cat > "$work/nm-error" <<'BAD'
#!/bin/sh
exit 7
BAD
cat > "$work/ar-empty" <<'BAD'
#!/bin/sh
case "$1" in crs|crsD) exec ar "$1" "$2";; esac
exec ar "$@"
BAD
chmod +x "$work/tsort-bad" "$work/tsort-error" "$work/tsort-host-cycle" "$work/nm-error" "$work/ar-empty"
make_archive()
{
    MAKEOBJDIR="$work/obj" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$work/src" MACHINE=i386 MACHINE_ARCH=i386 \
        NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$work/obj" USETOOLS=no MKUNPRIVED=yes \
        CC="$cc" ACTIVE_CC="$active_cc" MKPIC=no MKPROFILE=no MKLINT=no \
        LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort CFLAGS="-m32 -O2 -Wall -Werror" "$@" libtoy.a
}
build_good()
{
    rm -f "$work/obj/libtoy.a"
    make_archive "$@" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
    ar t "$work/obj/libtoy.a" > "$work/actual"
    printf '%s\n' alpha.o beta.o > "$work/expected"
    cmp "$work/actual" "$work/expected"
    for member in alpha beta; do
        ar p "$work/obj/libtoy.a" "$member.o" > "$work/$member.o"
        cmp "$work/$member.o" "$work/obj/$member.o"
        readelf -h "$work/$member.o" > "$work/elf"
        grep -Eq 'Class:[[:space:]]+ELF32$' "$work/elf"
        grep -Eq 'Machine:[[:space:]]+Intel 80386$' "$work/elf"
    done
}
reject()
{
    rm -f "$work/obj/libtoy.a"
    if make_archive "$@" > "$work/failure.log" 2>&1; then
        cat "$work/failure.log"; echo "unexpected archive success: $*" >&2; exit 1
    fi
    test ! -e "$work/obj/libtoy.a"
    rejected=$((rejected+1))
}
rejected=0
build_good
rc=0
NM="$work/nm-error" sh "$root/usr.bin/lorder/lorder.sh" \
    "$work/obj/alpha.o" "$work/obj/beta.o" > "$work/lorder-error.log" 2>&1 || rc=$?
test "$rc" -eq 7
reject LORDER=false
reject "NM=$work/nm-error"
reject TSORT=false
reject TSORT=:
reject "TSORT=$work/tsort-bad"
reject "TSORT=$work/tsort-error"
reject "AR=$work/ar-empty"
# A host tsort exit 1 (cycles) is accepted only with the full verified
# inventory. A different failure status is rejected above.
build_good "TSORT=$work/tsort-host-cycle"
grep -F 'host tsort returned 1; complete object inventory verified' "$work/build.log" >/dev/null
# NBMake's OBJS manifest can repeat entries from duplicate SRCS. Confirm
# the actual dependency list used by the archive recipe is deduplicated.
make_archive TOY_DUPLICATE=yes -V '${OBJS}' > "$work/duplicate-objs"
awk '{ for(i=1;i<=NF;i++) if($i=="alpha.o") a++; else if($i=="beta.o") b++ } END { exit !(a==2 && b==1) }' "$work/duplicate-objs"
build_good TOY_DUPLICATE=yes
build_good
test "$rejected" -eq 7
echo "PASS: actual i386 two-member archive, seven failures rejected, full host status-1 inventory and deduplicated dependencies"

# Query the actual production libc manifest in both existing RUMPRUN
# configurations. No target build is necessary to detect duplicates.
for rump in no yes; do
    mkdir "$work/libc-obj.$rump"
    MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/lib/libc" \
        MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$work/libc-obj.$rump" DESTDIR="$work/libc-dest.$rump" \
        TOOLDIR="$work/libc-tools.$rump" MAKECONF=/dev/null USETOOLS=yes \
        MKOBJDIRS=yes HAVE_GOLD=no RUMPRUN="$rump" -V '${OBJS}' > "$work/libc.$rump.raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/libc.$rump.raw" > "$work/libc.$rump.objects"
    test -s "$work/libc.$rump.objects"
    sort "$work/libc.$rump.objects" > "$work/libc.$rump.sorted"
    uniq -d "$work/libc.$rump.sorted" > "$work/libc.$rump.duplicates"
    if [ -s "$work/libc.$rump.duplicates" ]; then
        echo "duplicate libc objects (RUMPRUN=$rump):" >&2
        cat "$work/libc.$rump.duplicates" >&2
        exit 1
    fi
    for object in daemon.o nsap_addr.o imaxdiv.o; do
        test "$(grep -Fxc "$object" "$work/libc.$rump.sorted")" -eq 1
    done
    echo "PASS: actual i386 libc OBJS RUMPRUN=$rump: $(wc -l < "$work/libc.$rump.sorted" | tr -d ' ') unique entries"
done
# Both existing selections have identical shared sources, except the
# established non-rumprun errno and malloc objects.
comm -23 "$work/libc.no.sorted" "$work/libc.yes.sorted" > "$work/libc.extra"
printf '%s\n' _errno.o malloc.o > "$work/libc.extra.expected"
cmp "$work/libc.extra" "$work/libc.extra.expected"
comm -13 "$work/libc.no.sorted" "$work/libc.yes.sorted" > "$work/libc.rump-extra"
test ! -s "$work/libc.rump-extra"
