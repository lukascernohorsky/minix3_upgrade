#!/bin/sh
# Qualify compiler-generated wide arithmetic against the actual libc
# compiler_rt source manifest. No host libgcc in the qualification link.
# Optional host-ABI AMD64 execution is not execution of a MINIX guest.
set -eu
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: $0 PATH_TO_NBMAKE [NEW_QUALIFIED_ARCHIVE_DIRECTORY]" >&2; exit 2; }
archive_dir=
if [ "$#" -eq 2 ]; then
    if [ "${X86_NATIVE_NBMAKE_ARCHIVES:-no}" != yes ]; then
        for value in "${X86_TARGET_CLANG:-}" "${X86_BINUTILS32:-}" "${X86_BINUTILS64:-}"; do
            [ -z "$value" ] || { echo "Export only explicit production archive mode" >&2; exit 2; }
        done
    fi
    mkdir "$2"
    archive_dir=$(cd "$2" && pwd -P)
fi
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
native_archive=${X86_NATIVE_NBMAKE_ARCHIVES:-no}
case "$native_archive" in
    no) ;;
    yes) test -n "${X86_TARGET_CLANG:-}" && test -n "${X86_BINUTILS32:-}" &&
         test -n "${X86_BINUTILS64:-}" || {
             echo "Native NBMake archive mode requires actual target Clang and both MINIX binutils" >&2; exit 2;
         };;
    *) exit 2;;
esac
case "${X86_BINUTILS32:-}:${X86_BINUTILS64:-}" in
    :) ;;
    :*|*:) echo "Specify both MINIX binutils directories" >&2; exit 2;;
esac
for bits in 32 64; do
    case "$bits" in
      32) model=i386; triple=i586-elf32-minix; emulation=elf_i386; machine='Intel 80386'; suffix=di;;
      64) model=x86_64; triple=x86_64-elf64-minix; emulation=elf_x86_64; machine='Advanced Micro Devices X86-64'; suffix=ti;;
    esac
    cat > "$work/manifest.mk" <<MAKE
NETBSDSRCDIR=$root
LIBC_MACHINE_ARCH=$model
LIBC_MACHINE_CPU=$model
MACHINE_ARCH=$model
MACHINE_CPU=$model
HAVE_LIBGCC_EH=yes
MKPROFILE=no
__MINIX=yes
.include "$root/lib/libc/compiler_rt/Makefile.inc"
MAKE
    sources=$("$nbmake" -r -f "$work/manifest.mk" -V '${SRCS}')
    test -n "$sources"
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    target_ld=${LD:-ld}
    target_ar=${AR:-ar}
    target_ranlib=${RANLIB:-ranlib}
    if [ -n "${X86_BINUTILS32:-}" ]; then
        case "$bits" in
          32) binutils=$X86_BINUTILS32; emulation=elf_i386_minix;;
          64) binutils=$X86_BINUTILS64; emulation=elf_x86_64_minix;;
        esac
        target_ld="$binutils/ld/ld-new"
        target_ar="$binutils/binutils/ar"
        target_ranlib="$binutils/binutils/ranlib"
        for exe in "$target_ld" "$target_ar" "$target_ranlib"; do test -x "$exe"; done
    fi
    if [ -n "${X86_TARGET_CLANG:-}" ]; then
        test -f "${X86_TARGET_BUILTIN_INC:?Specify target builtin headers}/stdbool.h"
        builtin=$X86_TARGET_BUILTIN_INC
    else
        builtin=$("${CC:-cc}" "-m$bits" -print-file-name=include)
    fi
    compile()
    {
        if [ -n "${X86_TARGET_CLANG:-}" ]; then
            "$X86_TARGET_CLANG" -target "$triple" -fintegrated-as \
                -ffreestanding -fno-builtin -fno-pic -fno-pie -nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
                "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
                -isystem "$builtin" "$@"
        else
            compat=
            if [ -n "${X86_BINUTILS32:-}" ]; then compat=-Wa,-mrelax-relocations=no; fi
            "${CC:-cc}" "-m$bits" $compat -ffreestanding -fno-builtin -fno-pic -fno-pie -nostdinc \
                -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
                "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
                -isystem "$builtin" "$@"
        fi
    }
    directory=sys/external/bsd/compiler_rt/dist/lib/builtins
    mkdir "$work/objects$bits"
    set --
    # Complete selected non-trapping integer arithmetic family.
    common="clzsi2 ctzsi2 clzdi2 ctzdi2 ffsdi2 paritysi2 paritydi2 popcountsi2 popcountdi2 divsi3 modsi3 divmodsi4 udivsi3 umodsi3 udivmodsi4"
    case "$bits" in
      32) extra="cmpdi2 ashldi3 ashrdi3 divdi3 divmoddi4 lshrdi3 moddi3 muldi3 negdi2 ucmpdi2 udivdi3 udivmoddi4 umoddi3"; expected=28;;
      64) extra="ashlti3 ashrti3 clzti2 cmpti2 ctzti2 divti3 ffsti2 lshrti3 modti3 multi3 negti2 parityti2 popcountti2 ucmpti2 udivmodti4 udivti3 umodti3"; expected=32;;
    esac
    for stem in $common $extra; do
        file=
        for candidate in $sources; do
            case "$candidate" in
              "$stem.c"|"$stem.S") file=$candidate; break;;
            esac
        done
        test -n "$file"
        source=
        for dir in "$directory/$model" "$directory"; do
            if [ -f "$dir/$file" ]; then source="$dir/$file"; break; fi
        done
        test -n "$source"
        obj="$work/objects$bits/$stem.o"
        # Keep the actual compiler_rt manifest's per-source C flags.
        case "$file" in
          *.c)
            # The manifest's normal warning flags are optional for this
            # freestanding target probe; use the known C configuration.
            compile -O2 -std=gnu99 -Wall -Wextra -Werror -I"$directory" -c "$source" -o "$obj";;
          *.S) compile -I"$directory" -c "$source" -o "$obj";;
        esac
        "${READELF:-readelf}" -h "$obj" > "$work/header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
        grep -Eq "Machine:[[:space:]]+$machine" "$work/header"
        printf 'ELF%s provider: %s\n' "$bits" "$source"
        set -- "$@" "$obj"
    done
    "$target_ar" crD "$work/libcompiler-rt.$bits.a" "$@"
    "$target_ranlib" -D "$work/libcompiler-rt.$bits.a"
    "$target_ar" t "$work/libcompiler-rt.$bits.a" > "$work/members"
    test "$(wc -l < "$work/members")" -eq "$expected"
    for stem in $common $extra; do printf '%s.o\n' "$stem"; done > "$work/expected"
    sort "$work/members" > "$work/members.sorted"
    sort "$work/expected" > "$work/expected.sorted"
    cmp "$work/members.sorted" "$work/expected.sorted"
    qualified_archive="$work/libcompiler-rt.$bits.a"
    # Also exercise production bsd.lib.mk with the real compiler-rt fragment
    # and its per-source flags for the freestanding host cross compiler.
    # Preserve the separate native MINIX Clang/binutils qualification path.
    if [ "$native_archive" = yes ] || { test -z "${X86_TARGET_CLANG:-}" && test -z "${X86_BINUTILS64:-}"; }; then
        model_cc="${CC:-cc}"
        model_flags="-m$bits -D__minix"
        "${CC:-cc}" -dM -E -x c /dev/null > "$work/host-compiler-macros"
        if grep -q '^#define __clang__ ' "$work/host-compiler-macros"; then
            active_cc=clang
        else
            active_cc=gcc
        fi
        if [ "$native_archive" = yes ]; then
            model_cc="$X86_TARGET_CLANG -target $triple -fintegrated-as"
            # Verify the actual target identity without defining it.
            "$X86_TARGET_CLANG" -target "$triple" -dM -E -x c /dev/null > "$work/target-macros"
            grep -Fx '#define __minix__ 3' "$work/target-macros"
            grep -Fx "#define __SIZEOF_POINTER__ $((bits / 8))" "$work/target-macros"
            active_cc=clang
            model_flags=
        fi
        case "$bits" in 32) machine_name=i386;; 64) machine_name=amd64;; esac
        make_src="$work/bsd-src$bits"
        make_obj="$work/bsd-obj$bits"
        mkdir "$make_src" "$make_obj"
        cat > "$make_src/Makefile" <<MAKE
LIB=compiler-rt-arithmetic-sdk
LIBC_MACHINE_ARCH=$model
LIBC_MACHINE_CPU=$model
MACHINE_ARCH=$model
MACHINE_CPU=$model
HAVE_LIBGCC_EH=yes
MKPROFILE=no
__MINIX=yes
.include <bsd.own.mk>
.include "$root/lib/libc/compiler_rt/Makefile.inc"
WANT=$common $extra
QUALIFIED_SRCS:=
.for f in \${WANT}
QUALIFIED_SRCS:= \${QUALIFIED_SRCS} \${SRCS:M\${f}.c} \${SRCS:M\${f}.S}
.endfor
SRCS:= \${QUALIFIED_SRCS}
.include <bsd.lib.mk>
MAKE
        MAKEOBJDIR="$make_obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
            -m "$root/share/mk" -C "$make_src" MACHINE="$machine_name" \
            MACHINE_ARCH="$model" NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$make_obj" \
            USETOOLS=no MKUNPRIVED=yes CC="$model_cc" ACTIVE_CC="$active_cc" AR="$target_ar" \
            RANLIB="$target_ranlib" NM="${NM:-nm}" MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            AFLAGS="$model_flags -ffreestanding -fno-pic -fno-pie -D__NetBSD__ -D_MINIX" \
            CPPFLAGS="-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/$directory -isystem $builtin" \
            libcompiler-rt-arithmetic-sdk.a
        qualified_archive="$make_obj/libcompiler-rt-arithmetic-sdk.a"
        "$target_ar" t "$qualified_archive" > "$work/bsd-members"
        sort "$work/bsd-members" > "$work/bsd-members.sorted"
        cmp "$work/expected.sorted" "$work/bsd-members.sorted"
        for stem in $common $extra; do
            "${READELF:-readelf}" -h "$make_obj/$stem.o" > "$work/bsd-header"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/bsd-header"
            grep -Eq "Machine:[[:space:]]+$machine" "$work/bsd-header"
        done
        echo "PASS: ELF$bits production bsd.lib.mk static archive ($expected objects)"
        # Qualify the ordinary stdlib component using the real production
        # architecture override and duplicate-removal rule. Its ELF32 wide
        # divisions are deliberately resolved by the compiler-rt archive above.
        stdlib_src="$work/stdlib-src$bits"
        stdlib_obj="$work/stdlib-obj$bits"
        mkdir "$stdlib_src" "$stdlib_obj"
        cat > "$stdlib_src/Makefile" <<MAKE
LIB=libc-stdlib-sdk
LIBCDIR=$root/lib/libc
ARCHDIR=$root/lib/libc/arch/$model
RUMPRUN=no
USE_JEMALLOC=no
__MINIX=yes
.include <bsd.own.mk>
.include "$root/lib/libc/stdlib/Makefile.inc"
.PATH: $root/lib/libc/stdlib
.for check_file in \${SRCS:M*.S} \${NO_SRCS}
unwanted_file := \${SRCS:M\${check_file:.S=.c}}
.if "\${unwanted_file}" != ""
SRCS := \${SRCS:N\${unwanted_file}}
.endif
.endfor
WANT=abs labs llabs imaxabs div ldiv lldiv imaxdiv qsort bsearch qabs qdiv insque remque
QUALIFIED_SRCS:=
.for f in \${WANT}
QUALIFIED_SRCS:= \${QUALIFIED_SRCS} \${SRCS:M\${f}.c} \${SRCS:M\${f}.S}
.endfor
SRCS:= \${QUALIFIED_SRCS}
.include <bsd.lib.mk>
MAKE
        stdlib_make()
        {
            MAKEOBJDIR="$stdlib_obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
                -m "$root/share/mk" -C "$stdlib_src" MACHINE="$machine_name" \
                MACHINE_ARCH="$model" NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$stdlib_obj" \
                USETOOLS=no MKUNPRIVED=yes CC="$model_cc" ACTIVE_CC="$active_cc" AR="$target_ar" \
                RANLIB="$target_ranlib" NM="${NM:-nm}" MKPIC=no MKPROFILE=no MKLINT=no \
                LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
                CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D_LIBC -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
                AFLAGS="$model_flags -ffreestanding -fno-pic -fno-pie -D_LIBC -D__NetBSD__ -D_MINIX" \
                CPPFLAGS="-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/lib/libc/include -isystem $builtin" "$@"
        }
        stdlib_sources=$(stdlib_make -V SRCS)
        printf '%s\n' $stdlib_sources | sort > "$work/stdlib-sources"
        case "$bits" in
          32) printf '%s\n' abs.S bsearch.c div.S imaxdiv.c insque.c labs.S ldiv.S llabs.S lldiv.c qabs.c qdiv.c qsort.c remque.c;;
          64) printf '%s\n' abs.S bsearch.c div.S imaxdiv.c insque.c labs.S ldiv.S lldiv.c qabs.c qdiv.c qsort.c remque.c;;
        esac > "$work/stdlib-expected-sources"
        sort "$work/stdlib-expected-sources" > "$work/stdlib-expected-sorted"
        cmp "$work/stdlib-expected-sorted" "$work/stdlib-sources"
        stdlib_make liblibc-stdlib-sdk.a
        stdlib_archive="$stdlib_obj/liblibc-stdlib-sdk.a"
        "$target_ar" t "$stdlib_archive" > "$work/stdlib-members"
        sort "$work/stdlib-members" > "$work/stdlib-members.sorted"
        sed 's/\.[cS]$/.o/' "$work/stdlib-expected-sorted" > "$work/stdlib-members.raw"
        sort "$work/stdlib-members.raw" > "$work/stdlib-members.expected"
        cmp "$work/stdlib-members.expected" "$work/stdlib-members.sorted"
        while read -r member; do
            "${READELF:-readelf}" -h "$stdlib_obj/$member" > "$work/stdlib-header"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/stdlib-header"
            grep -Eq "Machine:[[:space:]]+$machine" "$work/stdlib-header"
        done < "$work/stdlib-members"
        cat > "$work/stdlib-client.c" <<'STDLIB'
#include <stdlib.h>
#include <inttypes.h>
#include <search.h>
static int compare_int(const void *a, const void *b) {
    const int x = *(const int *)a, y = *(const int *)b;
    return (x > y) - (x < y);
}
static int compare_reverse(const void *a, const void *b, void *ctx) {
    return compare_int(a,b) * *(const int *)ctx;
}
int main(void) {
    volatile int n = -17, d = 5;
    volatile long long wide = -5000000017LL;
    div_t dr = div(n,d);
    ldiv_t lr = ldiv(n,d);
    lldiv_t llr = lldiv(wide,d);
    imaxdiv_t imr = imaxdiv(wide,d);
    if (dr.quot != -3 || dr.rem != -2 || lr.quot != -3 || lr.rem != -2 ||
        llr.quot != -1000000003LL || llr.rem != -2 ||
        imr.quot != -1000000003LL || imr.rem != -2) return 1;
    if (abs(n) != 17 || labs(n) != 17 || llabs(wide) != 5000000017LL ||
        imaxabs(wide) != 5000000017LL) return 2;
    int a[] = {4,-2,7,4,0}, expected[] = {-2,0,4,4,7};
    qsort(a,5,sizeof(a[0]),compare_int);
    for (unsigned i=0;i<5;i++) if (a[i]!=expected[i]) return 3;
    int present = 7, absent = 1;
    if (bsearch(&present,a,5,sizeof(a[0]),compare_int) != &a[4] ||
        bsearch(&absent,a,5,sizeof(a[0]),compare_int) != NULL) return 4;
    int direction = -1;
    qsort_r(a,5,sizeof(a[0]),compare_reverse,&direction);
    for (unsigned i=0;i<5;i++) if (a[i]!=expected[4-i]) return 5;
    qdiv_t qr = qdiv(wide,d);
    if (qr.quot != -1000000003LL || qr.rem != -2 ||
        qabs(wide) != 5000000017LL) return 6;
    struct node { struct node *next, *prev; int value; } head, middle, tail;
    head.value=1; middle.value=2; tail.value=3;
    insque(&head,NULL);
    insque(&tail,&head);
    insque(&middle,&head);
    if (head.prev != NULL || head.next != &middle || middle.prev != &head ||
        middle.next != &tail || tail.prev != &middle || tail.next != NULL ||
        head.next->value != 2) return 7;
    remque(&middle);
    if (head.next != &tail || tail.prev != &head || tail.next != NULL) return 8;
    remque(&tail);
    if (head.next != NULL || head.prev != NULL) return 9;
    return 0;
}
STDLIB
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -c "$work/stdlib-client.c" -o "$work/stdlib-client.$bits.o"
        "$target_ld" -m "$emulation" -r "$work/stdlib-client.$bits.o" \
            --whole-archive "$stdlib_archive" --no-whole-archive "$qualified_archive" -o "$work/stdlib-linked.$bits.o"
        "${NM:-nm}" -u "$work/stdlib-linked.$bits.o" > "$work/stdlib-undefined"
        test ! -s "$work/stdlib-undefined"
        "${NM:-nm}" -g -P "$work/stdlib-linked.$bits.o" > "$work/stdlib-symbols"
        for sym in abs labs llabs imaxabs div ldiv lldiv imaxdiv qsort qsort_r bsearch qabs qdiv insque remque; do
            awk -v sym="$sym" '$1==sym && ($2=="T" || $2=="W") {ok=1} END{exit !ok}' "$work/stdlib-symbols"
        done
        stdlib_count=$(wc -l < "$work/stdlib-members" | tr -d '[:space:]')
        echo "PASS: ELF$bits production stdlib component ($stdlib_count objects), exact manifest and closed runtime link"
        if [ -n "$archive_dir" ]; then cp "$stdlib_archive" "$archive_dir/libc-stdlib.$bits.a"; fi
        if [ "$native_archive" = yes ]; then
            echo "PASS: actual MINIX Clang + MINIX binutils ELF$bits production NBMake arithmetic and stdlib archives"
        fi
        if test "$native_archive" = no && test "$bits" = 64 && test "$(uname -m)" = x86_64; then
            "${CC:-cc}" -m64 -no-pie "$work/stdlib-linked.$bits.o" -o "$work/stdlib-host"
            "$work/stdlib-host"
            echo 'PASS: host-ABI ELF64 production stdlib arithmetic, sorting/search and queue operations'
        fi
    fi
    cat > "$work/client.c" <<'CLIENT'
#if TEST_BITS == 32
typedef long long signed_wide;
typedef unsigned long long unsigned_wide;
#else
typedef __int128 signed_wide;
typedef unsigned __int128 unsigned_wide;
#endif
signed_wide signed_div(signed_wide a, signed_wide b) { return a/b; }
signed_wide signed_mod(signed_wide a, signed_wide b) { return a%b; }
unsigned_wide unsigned_div(unsigned_wide a, unsigned_wide b) { return a/b; }
unsigned_wide unsigned_mod(unsigned_wide a, unsigned_wide b) { return a%b; }
#define NAME_I(prefix,suffix,num) __##prefix##suffix##num
#define NAME(prefix,suffix,num) NAME_I(prefix,suffix,num)
#if TEST_BITS == 32
#define WORD di
#define HALF 32
#else
#define WORD ti
#define HALF 64
#endif
extern signed_wide NAME(ashl,WORD,3)(signed_wide,int);
extern signed_wide NAME(ashr,WORD,3)(signed_wide,int);
extern unsigned_wide NAME(lshr,WORD,3)(unsigned_wide,int);
extern signed_wide NAME(mul,WORD,3)(signed_wide,signed_wide);
extern int NAME(cmp,WORD,2)(signed_wide,signed_wide);
extern int NAME(ucmp,WORD,2)(unsigned_wide,unsigned_wide);
extern int NAME(ctz,WORD,2)(unsigned_wide);
extern int NAME(popcount,WORD,2)(unsigned_wide);
extern unsigned_wide NAME(udivmod,WORD,4)(unsigned_wide,unsigned_wide,unsigned_wide *);
extern int __clzsi2(unsigned);
extern int __ctzsi2(unsigned);
extern int __paritysi2(unsigned);
extern int __popcountsi2(unsigned);
extern int __clzdi2(unsigned long long);
extern int __ctzdi2(unsigned long long);
extern int __ffsdi2(unsigned long long);
extern int __paritydi2(unsigned long long);
extern int __popcountdi2(unsigned long long);
extern int __divsi3(int,int), __modsi3(int,int), __divmodsi4(int,int,int *);
extern unsigned __udivsi3(unsigned,unsigned), __umodsi3(unsigned,unsigned),
    __udivmodsi4(unsigned,unsigned,unsigned *);
extern signed_wide NAME(neg,WORD,2)(signed_wide);
#if TEST_BITS == 32
extern signed_wide __divmoddi4(signed_wide,signed_wide,signed_wide *);
#else
extern int __clzti2(unsigned_wide), __ffsti2(signed_wide), __parityti2(unsigned_wide);
#endif
int main(void)
{
    volatile unsigned_wide base = (unsigned_wide)1 << HALF;
    volatile unsigned_wide numerator = base * 5 + 17;
    volatile unsigned_wide divisor = base + 3;
    unsigned_wide remainder = 0;
    if (signed_div((signed_wide)numerator, (signed_wide)divisor) != 5 ||
        signed_mod(-(signed_wide)numerator, (signed_wide)divisor) != -2 ||
        unsigned_div(numerator, divisor) != 5 || unsigned_mod(numerator, divisor) != 2)
        return 1;
    if (NAME(udivmod,WORD,4)(numerator, divisor, &remainder) != 5 || remainder != 2)
        return 2;
    if ((unsigned_wide)NAME(ashl,WORD,3)(1, HALF) != base ||
        NAME(ashr,WORD,3)(-16, 2) != -4 ||
        NAME(lshr,WORD,3)(base, HALF) != 1)
        return 3;
    if ((unsigned_wide)NAME(mul,WORD,3)((signed_wide)base, 3) !=
        (base + base + base))
        return 4;
    if (NAME(cmp,WORD,2)(-2, 1) != 0 || NAME(cmp,WORD,2)(1, 1) != 1 ||
        NAME(ucmp,WORD,2)(base, 3) != 2)
        return 5;
    if (NAME(ctz,WORD,2)(base) != HALF || NAME(popcount,WORD,2)(base + 3) != 3)
        return 6;
    if (__clzsi2(1U) != 31 || __ctzsi2(16U) != 4 ||
        __paritysi2(7U) != 1 || __popcountsi2(15U) != 4 ||
        __clzdi2(1ULL) != 63 || __ctzdi2(1ULL << 40) != 40 ||
        __ffsdi2(1ULL << 40) != 41 || __paritydi2(3ULL) != 0 ||
        __popcountdi2((1ULL << 40) | 3ULL) != 3)
        return 7;
    int signed_remainder = 0;
    unsigned unsigned_remainder = 0;
    if (__divsi3(-17,5) != -3 || __modsi3(-17,5) != -2 ||
        __divmodsi4(-17,5,&signed_remainder) != -3 || signed_remainder != -2 ||
        __udivsi3(17,5) != 3 || __umodsi3(17,5) != 2 ||
        __udivmodsi4(17,5,&unsigned_remainder) != 3 || unsigned_remainder != 2 ||
        NAME(neg,WORD,2)(5) != -5)
        return 8;
#if TEST_BITS == 32
    signed_wide wide_remainder = 0;
    if (__divmoddi4(-(signed_wide)numerator,(signed_wide)divisor,&wide_remainder) != -5 ||
        wide_remainder != -2) return 9;
#else
    if (__clzti2(base) != HALF-1 || __ffsti2((signed_wide)base) != HALF+1 ||
        __parityti2(base+1) != 0) return 9;
#endif
    return 0;
}
CLIENT
    compile -O2 -std=gnu99 -Wall -Wextra -Werror "-DTEST_BITS=$bits" -c "$work/client.c" -o "$work/client.$bits.o"
    "${NM:-nm}" -u -P "$work/client.$bits.o" > "$work/imports"
    for sym in "__div${suffix}3" "__mod${suffix}3" "__udiv${suffix}3" "__umod${suffix}3"; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END{exit !ok}' "$work/imports"
    done
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --whole-archive "$qualified_archive" --no-whole-archive -o "$work/linked.$bits.o"
    "${NM:-nm}" -g -P "$work/linked.$bits.o" > "$work/symbols"
    for sym in "__div${suffix}3" "__mod${suffix}3" "__udiv${suffix}3" "__umod${suffix}3"; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
    done
    "${NM:-nm}" -u "$work/linked.$bits.o" > "$work/unresolved"
    if test -s "$work/unresolved"; then
        cat "$work/unresolved" >&2
        echo 'Unresolved wide arithmetic provider' >&2; exit 1
    fi
    for stem in $common $extra; do
        awk -v sym="__$stem" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
    done
    "${READELF:-readelf}" -h "$work/linked.$bits.o" > "$work/header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
    grep -Eq 'Type:[[:space:]]+REL' "$work/header"
    echo "PASS: ELF$bits $expected arithmetic providers link as a whole archive without unresolved symbols"
    if test -n "$archive_dir"; then
        cp "$qualified_archive" "$archive_dir/compiler-rt.$bits.a"
    fi
    if test "$bits" = 64 && test -z "${X86_TARGET_CLANG:-}" &&
        test -z "${X86_BINUTILS64:-}" && test "$(uname -m)" = x86_64; then
        "${CC:-cc}" -m64 -no-pie "$work/linked.$bits.o" -o "$work/host-arithmetic"
        "$work/host-arithmetic"
        echo 'PASS: host-ABI ELF64 arithmetic expected-value cases (not MINIX runtime)'
    fi
done
x86_archive_export
