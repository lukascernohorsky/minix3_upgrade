#!/bin/sh
# Real production bsd.lib.mk build with benign ordinary fixture objects.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/src" "$work/obj"
cat > "$work/src/Makefile" <<'MAKE'
LIB=toy
SRCS=alpha.c beta.c
.include <bsd.lib.mk>
MAKE
printf '%s\n' 'int alpha(void); int alpha(void) { return 1; }' > "$work/src/alpha.c"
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
cat > "$work/nm-error" <<'BAD'
#!/bin/sh
exit 7
BAD
cat > "$work/ar-empty" <<'BAD'
#!/bin/sh
case "$1" in crs|crsD) exec ar "$1" "$2";; esac
exec ar "$@"
BAD
chmod +x "$work/tsort-bad" "$work/tsort-error" "$work/nm-error" "$work/ar-empty"
make_archive()
{
    MAKEOBJDIR="$work/obj" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$work/src" MACHINE=amd64 MACHINE_ARCH=x86_64 \
        NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$work/obj" USETOOLS=no MKUNPRIVED=yes \
        CC="${CC:-cc}" ACTIVE_CC=gcc MKPIC=no MKPROFILE=no MKLINT=no \
        LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort CFLAGS="-O2 -Wall -Werror" "$@" libtoy.a
}
build_good()
{
    rm -f "$work/obj/libtoy.a"
    make_archive > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
    ar t "$work/obj/libtoy.a" > "$work/actual"
    sort "$work/actual" > "$work/actual.sorted"
    printf '%s\n' alpha.o beta.o > "$work/expected"
    cmp "$work/actual.sorted" "$work/expected"
}
reject()
{
    # Force the archive rule, not an up-to-date cached archive.
    rm -f "$work/obj/libtoy.a"
    if make_archive "$@" > "$work/failure.log" 2>&1; then
        cat "$work/failure.log"; echo "unexpected archive success: $*" >&2; exit 1
    fi
    test ! -e "$work/obj/libtoy.a"
    rejected=$((rejected+1))
}
rejected=0
build_good
reject LORDER=false
reject "NM=$work/nm-error"
reject TSORT=false
reject TSORT=:
reject "TSORT=$work/tsort-bad"
reject "TSORT=$work/tsort-error"
reject "AR=$work/ar-empty"
build_good
test "$rejected" -eq 7
echo "PASS: actual archive recipe two-object build and seven failed ordering/tool/member cases"
