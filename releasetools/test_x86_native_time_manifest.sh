#!/bin/sh
# Qualify the actual libc time manifest and architecture-specific rounding
# provider. Only partial link on the host; no target locale/timezone execution.
set -eu
[ "$#" -eq 6 ] || [ "$#" -eq 7 ] || { echo "usage: $0 NBMAKE RUNTIME STRING STDIO NUMERIC LOCALE [OUTPUT_ARCHIVES]" >&2; exit 2; }
[ "$(uname -m)" = x86_64 ] || exit 2
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
runtime_dir=$(cd "$2" && pwd -P)
string_dir=$(cd "$3" && pwd -P)
stdio_dir=$(cd "$4" && pwd -P)
numeric_dir=$(cd "$5" && pwd -P)
locale_dir=$(cd "$6" && pwd -P)
archive_dir=
if [ "$#" -eq 7 ]; then mkdir -p "$7"; archive_dir=$(cd "$7" && pwd -P); fi
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
x86_archive_mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
for input in "$runtime_dir" "$string_dir" "$stdio_dir" "$numeric_dir" "$locale_dir"; do
    x86_archive_check_input "$input"
done
printf '%s\n' asctime.c difftime.c getdate.c localtime.c strftime.c strptime.c > "$work/expected"
cat > "$work/client.c" <<'C'
#include <time.h>
#include <fenv.h>
double ordinary_calendar(struct tm *value, char *out, size_t size)
{
    char *end = strptime("2026-12-25", "%Y-%m-%d", value);
    if (!end || *end) return -1;
    return difftime((time_t)100, (time_t)40) +
        (double)strftime(out, size, "%Y-%m-%d", value) +
        (double)fegetround();
}
C
cat > "$work/host-client.c" <<'C'
#include <time.h>
#include <fenv.h>
int main(void)
{
    int saved = fegetround();
    if (difftime((time_t)100, (time_t)40) != 60.0 ||
        difftime((time_t)-40, (time_t)100) != -140.0 ||
        difftime((time_t)100, (time_t)100) != 0.0 ||
        difftime((time_t)2147483648LL, (time_t)2147483647LL) != 1.0) return 1;
    if (saved < 0 || fesetround(FE_DOWNWARD) != 0) return 2;
    int down = fegetround();
    if (fesetround(FE_UPWARD) != 0) return 3;
    int up = fegetround();
    if (fesetround(saved) != 0) return 4;
    return down != FE_DOWNWARD || up != FE_UPWARD || fegetround() != saved;
}
C
for bits in 32 64; do
    case "$bits" in
        32) model=i386; machine=i386; elf_machine='Intel 80386'; emulation=elf_i386; fp=i387;;
        64) model=x86_64; machine=amd64; elf_machine='Advanced Micro Devices X86-64'; emulation=elf_x86_64; fp=x86_64;;
    esac
    x86_archive_model
    x86_archive_compile -O2 -ffreestanding -fno-builtin -nostdinc -dM -E -x c /dev/null > "$work/host-macros"
    fortified=no
    if grep -Eq "^#define _FORTIFY_SOURCE [123]$" "$work/host-macros"; then fortified=yes; fi
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    ln -s "$root/sys/sys/fcntl.h" "$work/inc$bits/fcntl.h"
    ln -s "$root/lib/libintl/libintl.h" "$work/inc$bits/libintl.h"
    src="$work/src$bits"; obj="$work/obj$bits"
    mkdir "$src" "$obj"
    cat > "$src/Makefile" <<MAKE
LIB=libc-time-sdk
LIBCDIR=$root/lib/libc
ARCHDIR=$root/lib/libc/arch/$model
LIBC_MACHINE_ARCH=$model
LIBC_MACHINE_CPU=$model
__MINIX=yes
CPPFLAGS=-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/lib/libc/include -I$root/lib/libc/locale -I$root/lib/libc/time -isystem $builtin
.include <bsd.own.mk>
.include "$root/lib/libc/time/Makefile.inc"
.PATH: $root/lib/libc/time
.include <bsd.lib.mk>
MAKE
    component_make()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
            -m "$root/share/mk" -C "$src" MACHINE="$machine" MACHINE_ARCH="$model" \
            NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes \
            CC="$model_cc" AR="$target_ar" RANLIB="$target_ranlib" NM="${NM:-nm}" \
            MKPIC=no MKPROFILE=no MKLINT=no LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D_LIBC -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" "$@"
    }
    sources=$(component_make -V SRCS)
    printf '%s\n' $sources | sort > "$work/actual"
    cmp "$work/expected" "$work/actual"
    flags=$(component_make -V '${CPPFLAGS}')
    for flag in -DUSG_COMPAT -DSUPPORT_POSIX2008; do
        case " $flags " in *" $flag "*) ;; *) echo "Missing production time flag: $flag" >&2; exit 1;; esac
    done
    if ! component_make liblibc-time-sdk.a > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 6
    time_archive="$obj/liblibc-time-sdk.a"
    "$target_ar" t "$time_archive" > "$work/members"
    sort "$work/members" > "$work/members.sorted"
    sed 's/\.c$/.o/' "$work/expected" > "$work/members.expected"
    cmp "$work/members.expected" "$work/members.sorted"
    while read -r member; do
        input="$root/lib/libc/time/${member%.o}.c"
        test "$(grep -F -c "$input -o $member" "$work/compile.log")" -eq 1
        "${READELF:-readelf}" -h "$obj/$member" > "$work/header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
        grep -Eq "Machine:[[:space:]]+$elf_machine" "$work/header"
    done < "$work/members"
    # Select the actual fenv.c provider from the existing x86 libm manifest.
    mathsrc="$root/lib/libm"
    declared=$(MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" \
        -C "$mathsrc" MACHINE="$machine" MACHINE_ARCH="$model" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$obj" USETOOLS=no MKPIC=no MKPROFILE=no MKLINT=no -V COMMON_SRCS)
    test "$(printf '%s\n' $declared | grep -c '^fenv\.c$')" -eq 1
    search=$(MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" \
        -C "$mathsrc" MACHINE="$machine" MACHINE_ARCH="$model" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$obj" USETOOLS=no MKPIC=no MKPROFILE=no MKLINT=no -V .PATH)
    found=
    for directory in $search; do
        if [ -f "$directory/fenv.c" ]; then found="$directory/fenv.c"; break; fi
    done
    test "$found" = "$mathsrc/arch/$fp/fenv.c" || { echo "Wrong manifest rounding source: $found" >&2; exit 1; }
    # Unlike libc, libm uses its own namespace.h and rounding flags.
    # The real libm makefile applies -frounding-math only with GCC.
    # Query the manifest for the selected compiler rather than passing an
    # unsupported option to the historical target Clang.
    if [ "$native_archive" = yes ]; then selected_cc=clang; else selected_cc=gcc; fi
    rounding=$(MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" \
        -C "$mathsrc" MACHINE="$machine" MACHINE_ARCH="$model" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$obj" USETOOLS=no MKPIC=no MKPROFILE=no MKLINT=no ACTIVE_CC="$selected_cc" -V '${COPTS}')
    case "$selected_cc:$rounding" in
        gcc:*'-frounding-math'*) rounding_flag=-frounding-math;;
        clang:*'-frounding-math'*) echo 'Unexpected native rounding flag' >&2; exit 1;;
        clang:*) rounding_flag=;;
        *) echo 'Missing host rounding flag' >&2; exit 1;;
    esac
    x86_archive_compile -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector \
        -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2 $rounding_flag \
        -I"$work/inc$bits" -I"$root/minix/include" -I"$root/include" -I"$root/sys" -I"$mathsrc/src" \
        -isystem "$builtin" -c "$mathsrc/arch/$fp/fenv.c" -o "$obj/fenv.o"
    "${READELF:-readelf}" -h "$obj/fenv.o" > "$work/header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
    grep -Eq "Machine:[[:space:]]+$elf_machine" "$work/header"
    x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
        -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -Iminix/include -Iinclude -Isys \
        -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    "${NM:-nm}" -u -P "$work/client.$bits.o" > "$work/client-imports"
    for sym in __difftime50 strftime strptime fegetround; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END{exit !ok}' "$work/client-imports" || { echo "Missing typed client reference: $sym" >&2; exit 1; }
    done
    stdlib_archive="$runtime_dir/libc-stdlib.$bits.a"
    runtime_archive="$runtime_dir/compiler-rt.$bits.a"
    string_archive="$string_dir/libc-string.$bits.a"
    stdio_archive="$stdio_dir/libc-stdio.$bits.a"
    numeric_archive="$numeric_dir/libc-numeric.$bits.a"
    locale_archive="$locale_dir/libc-locale.$bits.a"
    "$target_ld" -m "$emulation" -r --whole-archive "$stdlib_archive" "$runtime_archive" "$string_archive" \
        "$stdio_archive" "$numeric_archive" "$locale_archive" --no-whole-archive -o "$work/baseline.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" "$obj/fenv.o" --whole-archive \
        "$stdlib_archive" "$runtime_archive" "$string_archive" "$stdio_archive" "$numeric_archive" \
        "$locale_archive" "$time_archive" --no-whole-archive -o "$work/combined.$bits.o"
    "${NM:-nm}" -g -P "$work/combined.$bits.o" > "$work/symbols"
    for sym in strftime _strftime_l strptime _strptime_l asctime __difftime50 __locatime50 __mktime50 getdate fegetround fesetround; do
        awk -v sym="$sym" '$1==sym && ($2=="T" || $2=="W") {ok=1} END{exit !ok}' "$work/symbols" || { echo "Missing expected provider: $sym" >&2; exit 1; }
    done
    "${NM:-nm}" -u -P "$work/baseline.$bits.o" > "$work/before.raw"
    "${NM:-nm}" -u -P "$work/combined.$bits.o" > "$work/after.raw"
    awk 'NF>1 {print $1}' "$work/before.raw" | sort -u > "$work/before"
    awk 'NF>1 {print $1}' "$work/after.raw" | sort -u > "$work/after"
    test -s "$work/before" && test -s "$work/after"
    comm -23 "$work/before" "$work/after" > "$work/resolved"
    comm -13 "$work/before" "$work/after" > "$work/new"
    printf '%s\n' _strftime_l fegetround > "$work/expected-resolved"
    printf '%s\n' __time50 access > "$work/expected-new"
    if [ "$fortified" = yes ]; then
        printf '%s\n' __memmove_chk __strcpy_chk __time50 access > "$work/expected-new"
    fi
    cmp "$work/expected-resolved" "$work/resolved"
    cmp "$work/expected-new" "$work/new" || { echo "Observed time imports:" >&2; cat "$work/new" >&2; exit 1; }
    echo "Resolved ELF$bits original imports:"
    cat "$work/resolved"
    echo "New ELF$bits transitive imports:"
    cat "$work/new"
    echo "Remaining ELF$bits external target imports ($(wc -l < "$work/after" | tr -d '[:space:]')):"
    cat "$work/after"
    printf 'PASS: ELF%s production time and rounding components (6+1 objects)\n' "$bits"
    if [ "$bits" -eq 64 ] && [ "$native_archive" = no ]; then
        x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
            -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -Iminix/include -Iinclude -Isys \
            -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/host-client.c" -o "$work/host-client.o"
        "${CC:-cc}" -m64 -no-pie "$work/host-client.o" "$obj/difftime.o" "$obj/fenv.o" -o "$work/host-client"
        "$work/host-client"
        echo "PASS: host-ABI ELF64 production difftime and ordinary floating-point rounding"
    fi
    # Actual ordinary CLI and allocation API utilities, selected from the
    # production gen/stdlib manifests. No allocator implementation is built.
    util_stdlib='a64l l64a getopt_long getsubopt reallocarr reallocarray merge radixsort'
    util_common='getopt heapsort'
    util_gen='basename dirname humanize_number dehumanize_number getprogname setprogname warnx vwarnx'
    util_want="$util_stdlib $util_common $util_gen"
    for name in $util_want; do printf '%s.c\n' "$name"; done | sort > "$work/util.expected"
    test "$(wc -l < "$work/util.expected")" -eq 18
    src="$work/util-src$bits"; obj="$work/util-obj$bits"
    mkdir "$src" "$obj"
    cat > "$src/Makefile" <<MAKE
LIB=libc-utility-sdk
LIBCDIR=$root/lib/libc
ARCHDIR=$root/lib/libc/arch/$model
LIBC_MACHINE_ARCH=$model
LIBC_MACHINE_CPU=$model
RUMPRUN=no
USE_JEMALLOC=no
__MINIX=yes
CPPFLAGS=-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/lib/libc/include -I$root/lib/libc/locale -I$root/lib/csu/common -isystem $builtin
.include <bsd.own.mk>
.include "$root/common/lib/libc/Makefile.inc"
.include "$root/lib/libc/gen/Makefile.inc"
.include "$root/lib/libc/stdlib/Makefile.inc"
.PATH: $root/lib/libc/stdlib $root/lib/libc/gen $root/common/lib/libc/stdlib
.for check_file in \${SRCS:M*.S} \${NO_SRCS}
unwanted_file := \${SRCS:M\${check_file:.S=.c}}
.if "\${unwanted_file}" != ""
SRCS := \${SRCS:N\${unwanted_file}}
.endif
.endfor
WANT=$util_want
QUALIFIED_SRCS:=
.for f in \${WANT}
QUALIFIED_SRCS:= \${QUALIFIED_SRCS} \${SRCS:M\${f}.c}
.endfor
SRCS:= \${QUALIFIED_SRCS}
DPSRCS:= \${DPSRCS:NLint*}
LSRCS:= \${LSRCS:NLint*}
.include <bsd.lib.mk>
MAKE
    sources=$(component_make -V SRCS)
    printf '%s\n' $sources | sort > "$work/util.actual"
    cmp "$work/util.expected" "$work/util.actual"
    if ! component_make liblibc-utility-sdk.a > "$work/util.log" 2>&1; then
        cat "$work/util.log"; exit 1
    fi
    x86_archive_check_compiles "$work/util.log" 18
    util_archive="$obj/liblibc-utility-sdk.a"
    "$target_ar" t "$util_archive" > "$work/util.members"
    sort "$work/util.members" > "$work/util.sorted"
    sed 's/\.c$/.o/' "$work/util.expected" > "$work/util.members.expected"
    cmp "$work/util.members.expected" "$work/util.sorted"
    while read -r member; do
        name=${member%.o}
        case " $util_stdlib " in *" $name "*) input="$root/lib/libc/stdlib/$name.c";;
            *) case " $util_gen " in *" $name "*) input="$root/lib/libc/gen/$name.c";;
                *) input="$root/common/lib/libc/stdlib/$name.c";; esac;; esac
        test "$(grep -F -c "$input -o $member" "$work/util.log")" -eq 1 || { echo "Wrong utility input: $input" >&2; exit 1; }
        "${READELF:-readelf}" -h "$obj/$member" > "$work/header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
        grep -Eq "Machine:[[:space:]]+$elf_machine" "$work/header"
    done < "$work/util.members"
    cat > "$work/util-client.c" <<'C'
#include <stdlib.h>
#include <getopt.h>
#include <libgen.h>
#include <util.h>
int ordinary_utilities(int argc, char **argv, char *path, char *buf, size_t size)
{
    struct option options[] = {{ "help", no_argument, 0, 'h' }, {0, 0, 0, 0}};
    int64_t value = 0;
    int opt = getopt_long(argc, argv, "h", options, 0);
    int base = basename(path) != 0;
    int dir = dirname(path) != 0;
    int human = humanize_number(buf, size, 2048, "B", 1, 0);
    int dehuman = dehumanize_number("2K", &value);
    return opt + base + dir + human + dehuman + (int)(value == 2048);
}
C
    x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
        -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -Iminix/include -Iinclude -Isys \
        -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/util-client.c" -o "$work/util-client.$bits.o"
    "${NM:-nm}" -u -P "$work/util-client.$bits.o" > "$work/util-client-imports"
    for sym in getopt_long basename dirname humanize_number dehumanize_number; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END{exit !ok}' "$work/util-client-imports" || { echo "Missing utility reference: $sym" >&2; exit 1; }
    done
    "$target_ld" -m "$emulation" -r "$work/combined.$bits.o" "$work/util-client.$bits.o" \
        --whole-archive "$util_archive" --no-whole-archive -o "$work/utility.$bits.o"
    "${NM:-nm}" -g -P "$work/utility.$bits.o" > "$work/util.symbols"
    for sym in a64l l64a getopt getopt_long getsubopt reallocarr _reallocarr reallocarray mergesort heapsort radixsort basename dirname humanize_number dehumanize_number getprogname setprogname warnx vwarnx; do
        awk -v sym="$sym" '$1==sym && ($2=="T" || $2=="W") {ok=1} END{exit !ok}' "$work/util.symbols" || { echo "Missing expected utility: $sym" >&2; exit 1; }
    done
    "${NM:-nm}" -u -P "$work/utility.$bits.o" > "$work/util.after.raw"
    awk 'NF>1 {print $1}' "$work/util.after.raw" | sort -u > "$work/util.after"
    comm -23 "$work/after" "$work/util.after" > "$work/util.resolved"
    comm -13 "$work/after" "$work/util.after" > "$work/util.new"
    printf '%s\n' _reallocarr > "$work/util.expected.resolved"
    printf '%s\n' __progname > "$work/util.expected.new"
    cmp "$work/util.expected.resolved" "$work/util.resolved"
    cmp "$work/util.expected.new" "$work/util.new" || { echo "Observed utility imports:" >&2; cat "$work/util.new" >&2; exit 1; }
    before_count=$(wc -l < "$work/before")
    after_count=$(wc -l < "$work/util.after")
    if [ "$fortified" = yes ]; then
        test "$after_count" -eq "$((before_count + 2))"
    else
        test "$after_count" -eq "$before_count"
    fi
    echo "Resolved ELF$bits prior imports by ordinary utilities:"
    cat "$work/util.resolved"
    echo "New ELF$bits transitive imports by ordinary utilities:"
    cat "$work/util.new"
    echo "Final ELF$bits external target imports ($(wc -l < "$work/util.after" | tr -d '[:space:]')):"
    cat "$work/util.after"
    printf 'PASS: ELF%s production ordinary utility component (18 objects)\n' "$bits"
    if [ "$native_archive" = yes ]; then
        echo "PASS: actual MINIX Clang + MINIX binutils ELF$bits production NBMake time and utility archives with rounding provider"
    fi
    if [ -n "$archive_dir" ]; then
        cp "$time_archive" "$archive_dir/libc-time.$bits.a"
        cp "$util_archive" "$archive_dir/libc-utility.$bits.a"
        cp "$work/obj$bits/fenv.o" "$archive_dir/fenv.$bits.o"
    fi
done
x86_archive_export
