#!/bin/sh
# Build the real NetBSD host compatibility archive and host install/stat
# tools; then install selected architecture and MI headers into private SDKs.
# This is not a complete host-tool or target release build.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 PATH_TO_NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
root=$PWD
. "$root/releasetools/require_tool_output.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
sh "$root/releasetools/test_require_tool_output.sh"
command -v "${FLEX:-flex}" >/dev/null 2>&1 || { echo "Native host flex required for scanner fixture" >&2; exit 1; }
cat > "$work/client.c" <<'CLIENT'
#include "nbtool_config.h"
#include <cdbr.h>
#include <cdbw.h>
#include <fcntl.h>
#include <unistd.h>
int main(int argc, char **argv)
{
    const char key[] = "metadata";
    const char data[] = "ordinary payload";
    char description[16] = "host-test";
    struct cdbw *w;
    struct cdbr *r;
    const void *value;
    size_t size;
    int fd;
    if (argc != 2 || !(w = cdbw_open())) return 1;
    fd = open(argv[1], O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0 || cdbw_put(w, key, sizeof key, data, sizeof data) ||
        cdbw_output(w, fd, description, cdbw_stable_seeder) ||
        close(fd)) return 2;
    cdbw_close(w);
    r = cdbr_open(argv[1], CDBR_DEFAULT);
    if (!r || cdbr_entries(r) != 1 ||
        cdbr_find(r, key, sizeof key, &value, &size) ||
        size != sizeof data || memcmp(value, data, size)) return 3;
    cdbr_close(r);
    return 0;
}
CLIENT
for machine in i386 amd64; do
    case "$machine" in i386) arch=i386;; amd64) arch=x86_64;; esac
    obj="$work/$machine"
    mkdir "$obj"
    MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
        -m "$root/share/mk" -C "$root/tools/compat" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$obj" USETOOLS=yes HOST_CC="${HOST_CC:-cc}" \
        HOST_CFLAGS="-O2 -Werror=implicit-function-declaration" \
        all
    "${HOST_CC:-cc}" -DHAVE_NBTOOL_CONFIG_H=1 -D_FILE_OFFSET_BITS=64 \
        -I"$obj" -I"$obj/include" -I"$root/tools/compat" -I"$root/tools/compat/sys" \
        "$work/client.c" "$obj/libnbcompat.a" -o "$obj/client"
    "$obj/client" "$obj/ordinary.cdb"
    echo "PASS: $machine native host compat archive and actual CDB roundtrip"

    # Both targets use the same host-native installer and stat utility.
    # Use the first real compatibility archive to build these host tools.
    if [ "$machine" = i386 ]; then
        mkdir "$work/install" "$work/stat" "$work/tsort" "$work/lorder" "$work/tools"
        hostmake()
        {
            hostobj=$1; dir=$2; shift 2
            MAKEOBJDIR="$hostobj" MAKESYSPATH="$root/share/mk" "$nbmake" \
                -m "$root/share/mk" -C "$root/$dir" \
                MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$root" \
                _SRC_TOP_OBJ_="$hostobj" USETOOLS=yes TOOLDIR="$work/tools" \
                HOST_CC="${HOST_CC:-cc}" "$@"
        }
        hostmake "$work/install" tools/binstall COMPATOBJ="$obj" xinstall
        hostmake "$obj" tools/compat INSTALL="$work/install/xinstall" install
        hostmake "$work/stat" tools/stat stat
        test -x "$work/install/xinstall"
        test -x "$work/stat/stat"
        # bsd.lib.mk orders object dependencies using the native BSD
        # tools. The host GNU tsort does not implement NetBSD's -q mode.
        hostmake "$work/tsort" tools/tsort tsort
        hostmake "$work/lorder" tools/lorder TOOL_SED=sed TOOL_JOIN=join \
            TOOL_MKTEMP=mktemp NM="${NM:-nm}" HOST_BSHELL=/bin/sh lorder
        test -x "$work/tsort/tsort"
        test -s "$work/lorder/lorder"
        mkdir "$work/yacc"
        hostmake "$work/yacc" tools/yacc yacc
        test -x "$work/yacc/yacc"
        YACC="$work/yacc/yacc"
        cat > "$work/ordinary.y" <<'GRAMMAR'
%{
#include <stdio.h>
static int result;
int yylex(void);
void yyerror(const char *s);
%}
%token NUMBER
%%
expr : NUMBER '+' NUMBER { result = $1 + $3; } ;
%%
int yylex(void) {
    static int i;
    if (i++ == 0) { yylval = 19; return NUMBER; }
    if (i == 2) return '+';
    if (i == 3) { yylval = 23; return NUMBER; }
    return 0;
}
void yyerror(const char *s) { (void)s; }
int main(void) { return yyparse() != 0 || result != 42; }
GRAMMAR
        (cd "$work"; "$YACC" ordinary.y; "${HOST_CC:-cc}" -O2 -Wall -Wextra y.tab.c -o ordinary-parser; ./ordinary-parser)
        echo "PASS: actual native NetBSD yacc host tool and ordinary generated parser"
        mkdir "$work/m4"
        hostmake "$work/m4" tools/m4 m4
        test -x "$work/m4/m4"
        printf "%s\n" "define(name,forty-two)dnl" "name" | "$work/m4/m4" > "$work/m4/result"
        printf "%s\n" forty-two | cmp - "$work/m4/result"
        echo "PASS: actual native NetBSD M4 host tool and ordinary macro expansion"
    fi

    sdk="$work/sdk-$machine"
    mkdir -p "$sdk/usr/include/$machine" "$sdk/usr/include/x86"
    headmake()
    {
        dir=$1; shift
        MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes DESTDIR="$sdk" \
            MINIX_IPC_PAYLOAD=56 MINIX_EXPECTED_IPC_PAYLOAD=56 \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" "$@"
    }
    count=0
    for dir in "sys/arch/$machine/include" "minix/include/arch/$arch/include" sys/arch/x86/include; do
        headmake "$dir" includes
        dst=$(headmake "$dir" -V INCSDIR)
        headers=$(headmake "$dir" -V '${INCS}')
        for header in $headers; do
            cmp "$root/$dir/$header" "$sdk$dst/$header"
            count=$((count+1))
        done
    done
    headmake sys/arch incinstall
    link_target=$(readlink "$sdk/usr/include/machine")
    test "$link_target" = "$machine"
    link_target=$(readlink "$sdk/usr/include/float.h")
    test "$link_target" = machine/float.h
    test -s "$sdk/METALOG"
    capture_tool_output "$obj/arch-header-list" find "$sdk/usr/include" -type f
    test "$(wc -l < "$obj/arch-header-list")" -eq "$count"
    echo "PASS: $machine actual nbmake installed $count architecture headers and two relative aliases"

    # Install real machine-independent public header manifests and the
    # MINIX-specific leaf manifests, without recursing into unrelated SDKs.
    mkdir -p "$sdk/usr/include/sys" "$sdk/usr/include/arpa" \
        "$sdk/usr/include/protocols" "$sdk/usr/include/rpcsvc" \
        "$sdk/usr/include/ssp" "$sdk/usr/include/minix" \
        "$sdk/usr/include/net/gen" "$sdk/usr/include/uvm"
    headmake sys/sys includes
    headmake sys/uvm includes
    headmake include incinstall
    headmake minix/include incinstall
    for dir in minix/include/minix minix/include/sys minix/include/net; do
        headmake "$dir" includes
    done
    mi_count=0
    for dir in sys/sys sys/uvm include minix/include minix/include/minix \
        minix/include/sys minix/include/net minix/include/net/gen; do
        dst=$(headmake "$dir" -V INCSDIR)
        headers=$(headmake "$dir" -V '${INCS}')
        for header in $headers; do
            source="$root/$dir/$header"
            if [ "$dir/$header" = minix/include/minix/ipc_abi_config.h ]; then
                profile=legacy; [ "$arch" != x86_64 ] || profile=amd64-56
                source="$root/$dir/ipc_abi/$profile/minix/$header"
            fi
            cmp "$source" "$sdk$dst/$header"
            mi_count=$((mi_count+1))
        done
    done
    link_target=$(readlink "$sdk/usr/include/stdint.h")
    test "$link_target" = sys/stdint.h
    link_target=$(readlink "$sdk/usr/include/stdarg.h")
    test "$link_target" = sys/stdarg.h
    capture_tool_output "$obj/mi-header-list" find "$sdk/usr/include" -type f
    test "$(wc -l < "$obj/mi-header-list")" -eq "$((count+mi_count))"
    echo "PASS: $machine installed $mi_count selected MI headers and native stdint/stdarg aliases"

    # Compile a real ordinary libc provider using only installed public
    # target headers, plus the libc-private namespace include directory.
    case "$machine" in
        i386) bits=32; width=4; emulation=elf_i386;;
        amd64) bits=64; width=8; emulation=elf_x86_64;;
    esac
    compile()
    {
        "${CC:-cc}" "-m$bits" -ffreestanding -fno-builtin -nostdinc \
            -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
            "-I$sdk/usr/include" -std=gnu99 -Wall -Wextra -Werror -O2 "$@"
    }
    # Actual installed public page-unit contract; no native VM backend.
    cmp "$root/sys/arch/$machine/include/vmparam.h" "$sdk/usr/include/machine/vmparam.h"
    grep -F "./usr/include/$machine/vmparam.h " "$sdk/METALOG" >/dev/null
    cat > "$obj/page-client.c" <<'CLIENT'
#include <sys/types.h>
#include <stdint.h>
#include <machine/param.h>
#include <machine/vmparam.h>
#include <uvm/uvm_param.h>
_Static_assert(PAGE_SHIFT == PGSHIFT && PAGE_SIZE == NBPG && PAGE_MASK == PGOFSET, "page aliases");
_Static_assert(round_page((size_t)4097) == 8192 && trunc_page((size_t)4097) == 4096, "page arithmetic");
#if defined(__LP64__)
_Static_assert(round_page(UINT64_C(0x100000001)) == UINT64_C(0x100001000), "wide round");
_Static_assert(trunc_page(UINT64_C(0x100000001)) == UINT64_C(0x100000000), "wide truncate");
#endif
int main(void)
{
    volatile size_t n = 4097;
    if (round_page(n) != 8192 || trunc_page(n) != 4096) return 1;
#if defined(__LP64__)
    n = UINT64_C(0x100000001);
    if (round_page(n) != UINT64_C(0x100001000) ||
        trunc_page(n) != UINT64_C(0x100000000)) return 2;
#endif
    return 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/page-client.c" -o "$obj/page-client.o"
    capture_tool_output "$obj/page-client.header" "${READELF:-readelf}" -h "$obj/page-client.o"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$obj/page-client.header"
    capture_tool_output "$obj/page-client.o.undefined" "${NM:-nm}" -u "$obj/page-client.o"
    test ! -s "$obj/page-client.o.undefined"
    echo "PASS: $machine ELF$bits installed native public VM page-unit contract"
    if [ "$machine" = amd64 ]; then
        "${CC:-cc}" -m64 -no-pie "$obj/page-client.o" -o "$obj/page-host"
        "$obj/page-host"
        printf '%s\n' '#include <machine/vmparam.h>' > "$obj/page-guard.c"
        for mode in _KERNEL _STANDALONE; do
            if compile -D"$mode" -E "$obj/page-guard.c" > "$obj/page-guard.out" 2> "$obj/page-guard.err"; then
                echo "Unsupported AMD64 VM mode accepted: $mode" >&2
                exit 1
            fi
            grep -F 'Native amd64 kernel/standalone VM layout not qualified' "$obj/page-guard.err" >/dev/null
        done
        echo "PASS: AMD64 ordinary host page arithmetic and unsupported kernel/standalone guards"
    fi
    cat > "$obj/sdk-client.c" <<'CLIENT'
#include <stdint.h>
#include <stdarg.h>
#include <float.h>
#include <string.h>
#include <configfile.h>
#include <minix/clock_helpers.h>
char sdk_pointer_width[sizeof(void *)];
char sdk_size_width[sizeof(size_t)];
size_t sdk_copy(char *out, const char *in, size_t size)
{
    return strlcpy(out, in, size);
}
CLIENT
    compile -c "$obj/sdk-client.c" -o "$obj/sdk-client.o"
    compile -D_LIBC -Ilib/libc/include -c common/lib/libc/string/strlcpy.c \
        -o "$obj/sdk-strlcpy.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/sdk-client.o" "$obj/sdk-strlcpy.o" \
        -o "$obj/sdk-linked.o"
    "${READELF:-readelf}" -h "$obj/sdk-linked.o" > "$obj/sdk-header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$obj/sdk-header"
    "${READELF:-readelf}" -sW "$obj/sdk-linked.o" > "$obj/sdk-symbols"
    for sym in sdk_pointer_width sdk_size_width; do
        awk -v sym="$sym" -v width="$width" '$8==sym && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' "$obj/sdk-symbols"
    done
    awk '$8=="strlcpy" && $4=="FUNC" && $7!="UND" {ok=1} END {exit !ok}' "$obj/sdk-symbols"
    echo "PASS: $machine ELF$bits ordinary libc link using installed public SDK headers"

    # Build and install the real production MINIX timer library using
    # its existing Makefile and bsd.lib.mk, not a bespoke source loop.
    timer_obj="$obj/timers"
    mkdir "$timer_obj" "$sdk/usr/lib"
    sdkmake()
    {
        sdkobj=$1; sdksrc=$2; shift 2
        MAKEOBJDIR="$sdkobj" MAKESYSPATH="$root/share/mk" "$nbmake" \
            -m "$root/share/mk" -C "$root/$sdksrc" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            CPPFLAGS="-I$sdk/usr/include" "$@"
    }
    timermake()
    {
        sdkmake "$timer_obj" minix/lib/libtimers "$@"
    }
    # The target's own Make policy still disables SSP; do not inherit
    # the host compiler's default in this isolated freestanding build.
    ssp=$(timermake -V USE_SSP)
    test "$ssp" = no
    timermake libtimers.a
    timermake libinstall
    cmp "$timer_obj/libtimers.a" "$sdk/usr/lib/libtimers.a"
    grep -F './usr/lib/libtimers.a ' "$sdk/METALOG" >/dev/null
    capture_tool_output "$obj/timer-members.raw" "${AR:-ar}" t "$sdk/usr/lib/libtimers.a"
    sort "$obj/timer-members.raw" > "$obj/timer-members"
    printf '%s\n' tmrs_clr.o tmrs_exp.o tmrs_set.o > "$obj/timer-expected"
    cmp "$obj/timer-members" "$obj/timer-expected"
    for fn in tmrs_clr tmrs_exp tmrs_set; do
        "${READELF:-readelf}" -h "$timer_obj/$fn.o" > "$obj/timer-header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$obj/timer-header"
    done
    cat > "$obj/timer-client.c" <<'CLIENT'
#include <minix/timers.h>
static int calls;
static int arguments[3];
static void record(int value)
{
    if (calls < 3) arguments[calls++] = value;
}
int main(void)
{
    minix_timer_t a, b, c;
    minix_timer_t *queue = NULL;
    clock_t old = 0, next = 0;
    tmr_inittimer(&a);
    tmr_inittimer(&b);
    tmr_inittimer(&c);
    if (tmrs_settimer(&queue, &a, 30, record, 1, &old, &next) ||
        queue != &a || next != 30) return 1;
    if (!tmrs_settimer(&queue, &b, 10, record, 2, &old, &next) ||
        old != 30 || queue != &b || next != 10) return 2;
    if (!tmrs_settimer(&queue, &c, 20, record, 3, &old, &next) ||
        old != 10 || next != 10) return 3;
    if (!tmrs_settimer(&queue, &a, 15, record, 1, &old, &next) ||
        queue != &b || b.tmr_next != &a || next != 10) return 4;
    if (!tmrs_clrtimer(&queue, &c, &old, &next) || tmr_is_set(&c) ||
        old != 10 || next != 10) return 5;
    if (!tmrs_exptimers(&queue, 9, &next) || calls != 0 ||
        next != 10) return 6;
    if (!tmrs_exptimers(&queue, 10, &next) || calls != 1 ||
        arguments[0] != 2 || tmr_is_set(&b) || next != 15) return 7;
    if (tmrs_exptimers(&queue, 15, &next) || queue != NULL ||
        calls != 2 || arguments[1] != 1 || tmr_is_set(&a)) return 8;
    return 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/timer-client.c" -o "$obj/timer-client.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/timer-client.o" "$sdk/usr/lib/libtimers.a" \
        -o "$obj/timer-linked.o"
    "${NM:-nm}" -u "$obj/timer-linked.o" > "$obj/timer-undefined"
    if [ -s "$obj/timer-undefined" ]; then
        cat "$obj/timer-undefined" >&2
        echo "$machine timer archive: unexpected undefined symbols" >&2
        exit 1
    fi
    "${NM:-nm}" -g -P "$obj/timer-linked.o" > "$obj/timer-symbols"
    for fn in tmrs_settimer tmrs_clrtimer tmrs_exptimers; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/timer-symbols"
    done
    echo "PASS: $machine ELF$bits production nbmake libtimers archive and libinstall (3 objects)"
    # These are ordinary caller-owned timer queues, not hardware timers.
    # Run only the matching host C ABI with the host runtime startup.
    if [ "$machine" = amd64 ]; then
        "${CC:-cc}" -m64 -no-pie "$obj/timer-client.o" "$sdk/usr/lib/libtimers.a" \
            -o "$obj/timer-host-client"
        "$obj/timer-host-client" || { echo "timer queue semantic client status $?" >&2; exit 1; }
        echo "PASS: amd64 libtimers ordinary queue semantics through host ABI"
    fi

    # Build a portable wide-character libc archive from the real string
    # manifest, using the installed SDK instead of source public includes.
    # This is a deliberately bounded component, not a complete libc.
    cat > "$obj/wide-manifest.mk" <<MAKE
ARCHDIR=$root/lib/libc/arch/$arch
.include "$root/lib/libc/string/Makefile.inc"
MAKE
    wide_manifest=$("$nbmake" -r -f "$obj/wide-manifest.mk" -V '${SRCS:M*.c}')
    wide_fail()
    {
        echo "$machine wide SDK: $*" >&2
        exit 1
    }
    # Match the existing MINIX target make policy for this freestanding
    # archive, not the host distribution's compiler default. If the
    # target enables SSP later, qualify its runtime in a separate stage.
    test "$(headmake sys/sys -V USE_SSP)" = no ||
        wide_fail "target SSP policy changed; qualify target runtime first"
    echo "$machine wide SDK: compiling selected providers (USE_SSP=no)"
    mkdir "$obj/wide-objects"
    wide_sources="wcscat wcschr wcscpy wcslen wcsncat wcsnlen wcsncpy wcspbrk wcsrchr wcsspn wcsstr wmemchr wmemset wcslcat wcslcpy wcscspn wmemcpy wmemmove"
    set --
    for fn in $wide_sources memcpy memmove memset; do
        case " $wide_manifest " in *" $fn.c "*) ;; *) wide_fail "missing manifest entry $fn.c";; esac
        case "$fn" in
            memcpy|memmove|memset) source="common/lib/libc/string/$fn.c";;
            *) source="lib/libc/string/$fn.c";;
        esac
        provider="$obj/wide-objects/$fn.o"
        compile -fno-pie -fno-pic -fno-stack-protector -D_LIBC -Ilib/libc/include -c "$source" -o "$provider"
        set -- "$@" "$provider"
    done
    "${AR:-ar}" crD "$obj/libwide-sdk.a" "$@"
    "${RANLIB:-ranlib}" -D "$obj/libwide-sdk.a"
    "${AR:-ar}" t "$obj/libwide-sdk.a" > "$obj/wide-members"
    test "$(wc -l < "$obj/wide-members")" -eq "$#" || wide_fail "archive member count mismatch"
    "$work/install/xinstall" -m 644 "$obj/libwide-sdk.a" "$sdk/usr/lib/libwide-sdk.a"
    cmp "$obj/libwide-sdk.a" "$sdk/usr/lib/libwide-sdk.a"

    cat > "$obj/wide-client.c" <<'CLIENT'
#include <wchar.h>
#include <string.h>
int main(void)
{
    wchar_t a[16], b[16];
    char bytes[8];
    /* Request the actual public providers through typed function addresses.
     * Host FORTIFY wrappers or compiler builtins may otherwise lower a
     * constant-size direct call into inline operations. The volatile
     * pointer loads keep the ordinary calls out of line. */
    void *(*volatile fill)(void *, int, size_t) = memset;
    void *(*volatile copy)(void *, const void *, size_t) = memcpy;
    void *(*volatile move)(void *, const void *, size_t) = memmove;
    const wchar_t sample[] = {L'a', 0x010d, L'Z', 0};
    if (wcscpy(a, sample) != a || wcslen(a) != 3 || wcsnlen(a, 2) != 2) return 1;
    if (wcscat(a, L"a") != a || wcsrchr(a, L'a') != a+3 || wcschr(a, 0x010d) != a+1) return 2;
    if (wcsncpy(b, a, 6) != b || b[4] != 0 || b[5] != 0) return 3;
    if (wcsncat(b, L"xy", 1) != b || b[4] != L'x' || b[5] != 0) return 4;
    if (wcslcpy(b, sample, 2) != 3 || b[0] != L'a' || b[1] != 0) return 5;
    if (wcslcat(b, L"bc", 4) != 3 || b[2] != L'c' || b[3] != 0) return 6;
    if (wcspbrk(a, L"Z") != a+2 || wcsstr(a, L"Za") != a+2 || wcscspn(a, L"Z") != 2 || wcsspn(a, L"a") != 1) return 7;
    if (wmemset(b, L'q', 6) != b || wmemcpy(b, sample, 4) != b || wmemchr(b, L'Z', 4) != b+2) return 8;
    if (wmemmove(b+1, b, 4) != b+1 || b[1] != L'a' || b[2] != 0x010d || b[3] != L'Z' || b[4] != 0) return 9;
    if (fill(bytes, 'x', sizeof bytes) != bytes ||
        copy(bytes, "ab", 2) != bytes ||
        move(bytes+1, bytes, 2) != bytes+1 ||
        bytes[1] != 'a' || bytes[2] != 'b' || bytes[3] != 'x') return 10;
    return 0;
}
CLIENT
    echo "$machine wide SDK: linking installed archive"
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/wide-client.c" -o "$obj/wide-client.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/wide-client.o" "$sdk/usr/lib/libwide-sdk.a" \
        -o "$obj/wide-linked.o"
    "${READELF:-readelf}" -h "$obj/wide-linked.o" > "$obj/wide-header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$obj/wide-header" || wide_fail "wrong ELF class"
    "${NM:-nm}" -u "$obj/wide-linked.o" > "$obj/wide-undefined"
    if [ -s "$obj/wide-undefined" ]; then
        cat "$obj/wide-undefined" >&2
        wide_fail "unexpected undefined symbols"
    fi
    "${NM:-nm}" -g -P "$obj/wide-linked.o" > "$obj/wide-symbols"
    for fn in $wide_sources memcpy memmove memset; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/wide-symbols" ||
            wide_fail "missing defined provider $fn"
    done
    echo "PASS: $machine ELF$bits installed portable wide libc archive ($# objects), no unresolved symbols"
    # The pure C providers share the x86-64 C calling convention. Run the
    # ordinary semantic client as a host executable through the host CRT,
    # not as a MINIX executable. i386 is link-only on this build host.
    if [ "$machine" = amd64 ]; then
        "${CC:-cc}" -m64 -no-pie "$obj/wide-client.o" "$sdk/usr/lib/libwide-sdk.a" -o "$obj/wide-host-client"
        "$obj/wide-host-client" || wide_fail "host semantic client exit status $?"
        echo "PASS: amd64 portable wide libc ordinary host C ABI semantics"
    fi

    # A complete ordinary static compression library through the real
    # lib/libz production Makefile, including its own public headers.
    # No substitute implementation or host libz is used.
    zobj="$obj/zlib"
    mkdir "$zobj"
    zmake()
    {
        sdkmake "$zobj" lib/libz "$@"
    }
    ssp=$(zmake -V USE_SSP)
    test "$ssp" = no
    zmake includes
    zmake libz.a
    zmake libinstall
    for header in zlib.h zconf.h; do
        cmp "$root/common/dist/zlib/$header" "$sdk/usr/include/$header"
        grep -F "./usr/include/$header " "$sdk/METALOG" >/dev/null
    done
    cmp "$zobj/libz.a" "$sdk/usr/lib/libz.a"
    grep -F './usr/lib/libz.a ' "$sdk/METALOG" >/dev/null
    # Compare archive membership against the actual source manifest.
    zsources=$(zmake -V '${SRCS}')
    for source in $zsources; do
        printf '%s.o\n' "${source%.c}"
    done | sort > "$obj/zlib-expected"
    capture_tool_output "$obj/zlib-members.raw" "${AR:-ar}" t "$sdk/usr/lib/libz.a"
    sort "$obj/zlib-members.raw" > "$obj/zlib-members"
    cmp "$obj/zlib-members" "$obj/zlib-expected"
    test "$(wc -l < "$obj/zlib-members")" -eq 15
    for member in $(cat "$obj/zlib-members"); do
        "${READELF:-readelf}" -h "$zobj/$member" > "$obj/zlib-header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$obj/zlib-header"
    done
    cat > "$obj/zlib-client.c" <<'CLIENT'
#include <zlib.h>
int main(void)
{
    static const unsigned char sample[] = "123456789";
    unsigned char compressed[64], restored[sizeof(sample)];
    uLongf compressed_size = sizeof compressed;
    uLongf restored_size = sizeof restored;
    unsigned int i;
    if (crc32(0, sample, sizeof sample - 1) != 0xcbf43926UL ||
        adler32(1, sample, sizeof sample - 1) != 0x091e01deUL) return 1;
    if (compress2(compressed, &compressed_size, sample, sizeof sample, Z_BEST_COMPRESSION) != Z_OK || !compressed_size) return 2;
    if (uncompress(restored, &restored_size, compressed, compressed_size) != Z_OK || restored_size != sizeof sample) return 3;
    for (i = 0; i < sizeof sample; i++) if (restored[i] != sample[i]) return 4;
    return 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/zlib-client.c" -o "$obj/zlib-client.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/zlib-client.o" "$sdk/usr/lib/libz.a" \
        "$sdk/usr/lib/libwide-sdk.a" -o "$obj/zlib-linked.o"
    "${READELF:-readelf}" -h "$obj/zlib-linked.o" > "$obj/zlib-linked-header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$obj/zlib-linked-header"
    "${NM:-nm}" -g -P "$obj/zlib-linked.o" > "$obj/zlib-symbols"
    for fn in adler32 crc32 compress2 uncompress deflate inflate; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/zlib-symbols" ||
            { echo "$machine zlib: missing provider $fn" >&2; exit 1; }
    done
    # The previously built libc memory providers satisfy the ordinary
    # memory operations. Native allocator support is still outstanding.
    capture_tool_output "$obj/zlib-undefined.raw" "${NM:-nm}" -u "$obj/zlib-linked.o"
    awk '{print $NF}' "$obj/zlib-undefined.raw" > "$obj/zlib-undefined.names"
    sort "$obj/zlib-undefined.names" > "$obj/zlib-undefined"
    printf '%s\n' free malloc > "$obj/zlib-expected-undefined"
    cmp "$obj/zlib-undefined" "$obj/zlib-expected-undefined" ||
        { echo "$machine zlib: unexpected unresolved dependencies" >&2; cat "$obj/zlib-undefined" >&2; exit 1; }
    echo "PASS: $machine ELF$bits production nbmake libz archive and includes/libinstall (15 objects, only allocator imports)"
    if [ "$machine" = amd64 ]; then
        # The host CRT/allocator is used solely for the normal in-memory
        # C ABI semantic test, not to represent a native MINIX runtime.
        "${CC:-cc}" -m64 -no-pie "$obj/zlib-client.o" "$sdk/usr/lib/libz.a" \
            "$sdk/usr/lib/libwide-sdk.a" -o "$obj/zlib-host-client"
        "$obj/zlib-host-client" || { echo "zlib host semantic client status $?" >&2; exit 1; }
        echo "PASS: amd64 zlib checksum and compression roundtrip through host ABI"
    fi

    # Qualify the complete production static math library. i387 fenv
    # needs the actual sys/uvm public headers installed above. Supply
    # target flags to both assembly and C (COMPILE.S does not use CFLAGS).
    # Environment flags allow the Makefile to retain its own CPPFLAGS,
    # warnings, rounding and per-source options.
    mathobj="$obj/math"
    mkdir "$mathobj"
    "${CC:-cc}" -dM -E -x c /dev/null > "$obj/compiler-macros"
    if grep -q '^#define __clang__ ' "$obj/compiler-macros"; then
        mathcc=clang
    elif grep -q '^#define __GNUC__ ' "$obj/compiler-macros"; then
        mathcc=gcc
    else
        echo "$machine libm: unsupported model compiler" >&2
        exit 1
    fi
    mathmake()
    {
        MAKEOBJDIR="$mathobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-I$sdk/usr/include" \
            AFLAGS="-m$bits -nostdinc -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/lib/libm" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" ACTIVE_CC="$mathcc" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" "$@"
    }
    # Match the existing MINIX target policy for the isolated model.
    ssp=$(mathmake -V USE_SSP)
    test "$ssp" = no
    mathmake libm.a
    mathmake libinstall
    cmp "$mathobj/libm.a" "$sdk/usr/lib/libm.a"
    grep -F './usr/lib/libm.a ' "$sdk/METALOG" >/dev/null
    mathsources=$(mathmake -V '${SRCS}')
    for source in $mathsources; do
        printf '%s.o\n' "${source%.*}"
    done | sort > "$obj/libm-expected"
    capture_tool_output "$obj/libm-members.raw" "${AR:-ar}" t "$sdk/usr/lib/libm.a"
    sort "$obj/libm-members.raw" > "$obj/libm-members"
    cmp "$obj/libm-members" "$obj/libm-expected"
    test "$(wc -l < "$obj/libm-members")" -eq 317
    # Validate every installed archive member. A successful archive
    # command by itself does not detect mixed C/assembly ELF classes.
    "${READELF:-readelf}" -h "$sdk/usr/lib/libm.a" > "$obj/libm-header"
    case "$bits" in 32) machdesc="Intel 80386";; 64) machdesc="Advanced Micro Devices X86-64";; esac
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        END {exit bad || classes!=317 || machines!=317}
    ' "$obj/libm-header" ||
        { echo "$machine libm: mixed or missing archive ELF members" >&2; exit 1; }

    cat > "$obj/libm-client.c" <<'CLIENT'
#include <math.h>
int main(void)
{
    volatile double value = -3.25;
    double integer;
    if (ceil(value) != -3.0 || floor(value) != -4.0) return 1;
    if (round(value) != -3.0 || trunc(value) != -3.0) return 2;
    if (copysign(2.0, value) != -2.0) return 3;
    if (modf(value, &integer) != -0.25 || integer != -3.0) return 4;
    if (fmax(value, 2.0) != 2.0 || fmin(value, 2.0) != -3.25) return 5;
    return 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/libm-client.c" -o "$obj/libm-client.o"
    # round() requires the normal libc double classifier. Reuse its
    # real source, not a stub or a host libm function.
    compile -fno-pie -fno-pic -fno-stack-protector -D_LIBC \
        -c lib/libc/gen/fpclassifyd_ieee754.c -o "$obj/libm-fpclass.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/libm-client.o" "$sdk/usr/lib/libm.a" \
        "$obj/libm-fpclass.o" -o "$obj/libm-linked.o"
    "${NM:-nm}" -u "$obj/libm-linked.o" > "$obj/libm-undefined"
    if [ -s "$obj/libm-undefined" ]; then
        cat "$obj/libm-undefined" >&2
        echo "$machine libm: unexpected client imports" >&2
        exit 1
    fi
    "${NM:-nm}" -g -P "$obj/libm-linked.o" > "$obj/libm-symbols"
    for fn in ceil floor round trunc copysign modf fmax fmin __fpclassifyd; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/libm-symbols" ||
            { echo "$machine libm: missing provider $fn" >&2; exit 1; }
    done
    echo "PASS: $machine ELF$bits production nbmake libm archive and libinstall (317 objects, resolved client)"
    # The normal semantic client uses the matching host CRT only.
    if [ "$machine" = amd64 ]; then
        "${CC:-cc}" -m64 -no-pie "$obj/libm-client.o" "$sdk/usr/lib/libm.a" \
            "$obj/libm-fpclass.o" -o "$obj/libm-host-client"
        "$obj/libm-host-client" || { echo "libm host semantic client status $?" >&2; exit 1; }
        echo "PASS: amd64 libm rounding and ordinary arithmetic through host ABI"
    fi

    # Build the production bzip2 archive with the library Makefile's
    # existing intentional switch fallthrough exception. The host-model
    # nbmake invocation lacks the configured compiler capability probes.
    bzobj="$obj/bzip2"
    mkdir "$bzobj"
    bzmake()
    {
        MAKEOBJDIR="$bzobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-I$sdk/usr/include" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/lib/libbz2" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" ACTIVE_CC="$mathcc" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" \
            CC_WNO_IMPLICIT_FALLTHROUGH=-Wno-implicit-fallthrough "$@"
    }
    ssp=$(bzmake -V USE_SSP)
    test "$ssp" = no
    bzmake includes
    bzmake libbz2.a
    bzmake libinstall
    cmp "$root/external/bsd/bzip2/dist/bzlib.h" "$sdk/usr/include/bzlib.h"
    grep -F './usr/include/bzlib.h ' "$sdk/METALOG" >/dev/null
    cmp "$bzobj/libbz2.a" "$sdk/usr/lib/libbz2.a"
    grep -F './usr/lib/libbz2.a ' "$sdk/METALOG" >/dev/null
    bzsources=$(bzmake -V '${SRCS}')
    for source in $bzsources; do
        printf '%s.o\n' "${source%.*}"
    done | sort > "$obj/bzip2-expected"
    capture_tool_output "$obj/bzip2-members.raw" "${AR:-ar}" t "$sdk/usr/lib/libbz2.a"
    sort "$obj/bzip2-members.raw" > "$obj/bzip2-members"
    cmp "$obj/bzip2-members" "$obj/bzip2-expected"
    test "$(wc -l < "$obj/bzip2-members")" -eq 7
    "${READELF:-readelf}" -h "$sdk/usr/lib/libbz2.a" > "$obj/bzip2-header"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        END {exit bad || classes!=7 || machines!=7}
    ' "$obj/bzip2-header"
    cat > "$obj/bzip2-client.c" <<'CLIENT'
#include <bzlib.h>
int main(void)
{
    char sample[] = "ordinary compression data 123456789 ordinary compression data";
    char compressed[256], restored[sizeof sample];
    unsigned int cs = sizeof compressed, rs = sizeof restored, i;
    if (BZ2_bzBuffToBuffCompress(compressed, &cs, sample, sizeof sample, 9, 0, 30) != BZ_OK || !cs) return 1;
    if (BZ2_bzBuffToBuffDecompress(restored, &rs, compressed, cs, 0, 0) != BZ_OK || rs != sizeof sample) return 2;
    for (i = 0; i < rs; i++) if (sample[i] != restored[i]) return 3;
    return 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/bzip2-client.c" -o "$obj/bzip2-client.o"
    # Supply the ordinary portable libc string providers as real objects.
    for fn in strcat strcmp; do
        compile -fno-pie -fno-pic -fno-stack-protector -D_LIBC -Ilib/libc/include \
            -c "common/lib/libc/string/$fn.c" -o "$obj/bzip2-$fn.o"
    done
    "${LD:-ld}" -m "$emulation" -r "$obj/bzip2-client.o" "$sdk/usr/lib/libbz2.a" \
        "$sdk/usr/lib/libwide-sdk.a" "$obj/bzip2-strcat.o" "$obj/bzip2-strcmp.o" -o "$obj/bzip2-linked.o"
    "${NM:-nm}" -g -P "$obj/bzip2-linked.o" > "$obj/bzip2-symbols"
    for fn in BZ2_bzBuffToBuffCompress BZ2_bzBuffToBuffDecompress BZ2_bzCompress BZ2_bzDecompress; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/bzip2-symbols" || exit 1
    done
    # The complete bzlib object also provides stdio-based entry points.
    # Record their true target libc dependency instead of substituting
    # Linux FILE or ctype layouts to pretend this is a native executable.
    capture_tool_output "$obj/bzip2-undefined.raw" "${NM:-nm}" -u "$obj/bzip2-linked.o"
    awk '{print $NF}' "$obj/bzip2-undefined.raw" > "$obj/bzip2-undefined.names"
    sort "$obj/bzip2-undefined.names" > "$obj/bzip2-undefined"
    printf '%s\n' __sF _ctype_tab_ exit fclose fdopen fflush fgetc fopen fprintf fread free fwrite malloc ungetc > "$obj/bzip2-expected-undefined"
    cmp "$obj/bzip2-undefined" "$obj/bzip2-expected-undefined" || {
        cat "$obj/bzip2-undefined" >&2; exit 1;
    }
    echo "PASS: $machine ELF$bits production nbmake libbz2 archive and installed header (7 objects, target libc imports)"
    if [ "$machine" = amd64 ]; then
        # Independently build the same genuine source set against host
        # headers for the ordinary in-memory semantic roundtrip. The
        # NetBSD __dead annotation is the only host declaration adapter.
        bzdist="$root/external/bsd/bzip2/dist"
        set --
        for source in $bzsources; do set -- "$@" "$bzdist/$source"; done
        "${HOST_CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -Wno-implicit-fallthrough \
            -Wno-unused-parameter '-D__dead=__attribute__((__noreturn__))' -O2 \
            -I"$bzdist" "$obj/bzip2-client.c" "$@" -o "$obj/bzip2-host-client"
        "$obj/bzip2-host-client"
        echo "PASS: bzip2 ordinary compression roundtrip with same source set and host libc"
    fi

    # Build the existing Expat production library with its own configured
    # headers, include paths and per-source compiler options.
    expobj="$obj/expat"
    mkdir "$expobj"
    expmake()
    {
        MAKEOBJDIR="$expobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-I$sdk/usr/include" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/external/mit/expat/lib/libexpat" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" ACTIVE_CC="$mathcc" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" "$@"
    }
    ssp=$(expmake -V USE_SSP)
    test "$ssp" = no
    expmake includes
    expmake libexpat.a
    expmake libinstall
    expdist="$root/external/mit/expat/dist/lib"
    for header in expat.h expat_external.h; do
        cmp "$expdist/$header" "$sdk/usr/include/$header"
        grep -F "./usr/include/$header " "$sdk/METALOG" >/dev/null
    done
    cmp "$expobj/libexpat.a" "$sdk/usr/lib/libexpat.a"
    grep -F './usr/lib/libexpat.a ' "$sdk/METALOG" >/dev/null
    expsources=$(expmake -V '${SRCS}')
    for source in $expsources; do
        printf '%s.o\n' "${source%.*}"
    done | sort > "$obj/expat-expected"
    capture_tool_output "$obj/expat-members.raw" "${AR:-ar}" t "$sdk/usr/lib/libexpat.a"
    sort "$obj/expat-members.raw" > "$obj/expat-members"
    cmp "$obj/expat-members" "$obj/expat-expected"
    test "$(wc -l < "$obj/expat-members")" -eq 3
    "${READELF:-readelf}" -h "$sdk/usr/lib/libexpat.a" > "$obj/expat-header"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        END {exit bad || classes!=3 || machines!=3}
    ' "$obj/expat-header"
    cat > "$obj/expat-client.c" <<'CLIENT'
#include <expat.h>
#include <string.h>
struct counts { unsigned starts, ends, text; };
static void XMLCALL start(void *opaque, const XML_Char *name, const XML_Char **atts)
{
    struct counts *c = opaque;
    if (strcmp(name, "item") == 0 && atts[0] && atts[1] &&
        strcmp(atts[0], "id") == 0 && strcmp(atts[1], "42") == 0) c->starts++;
}
static void XMLCALL end(void *opaque, const XML_Char *name)
{
    struct counts *c = opaque;
    if (strcmp(name, "item") == 0) c->ends++;
}
static void XMLCALL data(void *opaque, const XML_Char *value, int n)
{
    struct counts *c = opaque;
    int i;
    for (i = 0; i < n; i++) if (value[i] == 'x') c->text++;
}
int main(void)
{
    struct counts c = {0, 0, 0};
    const char sample[] = "<item id=\"42\">xxx</item>";
    XML_Parser p = XML_ParserCreate(0);
    if (!p) return 1;
    XML_SetUserData(p, &c);
    XML_SetElementHandler(p, start, end);
    XML_SetCharacterDataHandler(p, data);
    if (XML_Parse(p, sample, 10, 0) != XML_STATUS_OK ||
        XML_Parse(p, sample + 10, sizeof sample - 1 - 10, 1) != XML_STATUS_OK) {
        XML_ParserFree(p);
        return 2;
    }
    XML_ParserFree(p);
    return c.starts != 1 || c.ends != 1 || c.text != 3;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/expat-client.c" -o "$obj/expat-client.o"
    compile -fno-pie -fno-pic -fno-stack-protector -D_LIBC -Ilib/libc/include \
        -c common/lib/libc/string/memcmp.c -o "$obj/expat-memcmp.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/expat-client.o" "$sdk/usr/lib/libexpat.a" \
        "$sdk/usr/lib/libwide-sdk.a" "$obj/bzip2-strcmp.o" "$obj/expat-memcmp.o" -o "$obj/expat-linked.o"
    "${NM:-nm}" -g -P "$obj/expat-linked.o" > "$obj/expat-symbols"
    for fn in XML_ParserCreate XML_ParserFree XML_Parse XML_SetElementHandler XML_SetCharacterDataHandler; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/expat-symbols" || exit 1
    done
    capture_tool_output "$obj/expat-undefined.raw" "${NM:-nm}" -u "$obj/expat-linked.o"
    awk '{print $NF}' "$obj/expat-undefined.raw" > "$obj/expat-undefined.names"
    sort "$obj/expat-undefined.names" > "$obj/expat-undefined"
    # Report the actual remaining libc/32-bit arithmetic runtime imports.
    # No host substitutes, allocator shims or target execution.
    {
        printf '%s\n' __assert13 __time50 free malloc rand realloc srand
        if [ "$machine" = i386 ]; then printf '%s\n' __moddi3; fi
    } | sort > "$obj/expat-expected-undefined"
    cmp "$obj/expat-undefined" "$obj/expat-expected-undefined" || {
        cat "$obj/expat-undefined" >&2; exit 1;
    }
    echo "PASS: $machine ELF$bits production nbmake libexpat archive and installed headers (3 objects, target runtime imports)"
    if [ "$machine" = amd64 ]; then
        # Independently compile the same sources against the ordinary
        # host libc; the Makefile explicitly leaves existing warnings
        # nonfatal for all three upstream source files.
        set --
        for source in $expsources; do set -- "$@" "$expdist/$source"; done
        "${HOST_CC:-cc}" -std=gnu99 -Wall -Wextra -O2 -DHAVE_EXPAT_CONFIG_H \
            -I"$expdist" -I"$root/external/mit/expat/lib/libexpat" \
            "$obj/expat-client.c" "$@" -o "$obj/expat-host-client"
        "$obj/expat-host-client"
        echo "PASS: Expat ordinary incremental XML element callbacks with host libc"
    fi
    intlobj="$obj/intl"
    mkdir "$intlobj"
    intlmake()
    {
        MAKEOBJDIR="$intlobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-I$sdk/usr/include" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/lib/libintl" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" ACTIVE_CC="$mathcc" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" "$@"
    }
    ssp=$(intlmake -V USE_SSP)
    test "$ssp" = no
    intlmake includes
    intlmake libintl.a
    intlmake libinstall
    cmp "$root/lib/libintl/libintl.h" "$sdk/usr/include/libintl.h"
    grep -F './usr/include/libintl.h ' "$sdk/METALOG" >/dev/null
    cmp "$intlobj/libintl.a" "$sdk/usr/lib/libintl.a"
    grep -F './usr/lib/libintl.a ' "$sdk/METALOG" >/dev/null
    intlsources=$(intlmake -V '${SRCS}')
    for source in $intlsources; do printf '%s.o\n' "${source%.*}"; done |
        sort > "$obj/intl-expected"
    capture_tool_output "$obj/intl-members.raw" "${AR:-ar}" t "$sdk/usr/lib/libintl.a"
    sort "$obj/intl-members.raw" > "$obj/intl-members"
    cmp "$obj/intl-members" "$obj/intl-expected"
    test "$(wc -l < "$obj/intl-members")" -eq 7
    "${READELF:-readelf}" -h "$sdk/usr/lib/libintl.a" > "$obj/intl-header"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        END {exit bad || classes!=7 || machines!=7}
    ' "$obj/intl-header"
    cat > "$obj/intl-client.c" <<'CLIENT'
#include <libintl.h>
#include <string.h>
int main(void)
{
    const char *name = "ordinary-domain", *path = "/tmp/ordinary-locale";
    if (strcmp(textdomain(name), name) || strcmp(textdomain(0), name)) return 1;
    if (strcmp(bindtextdomain(name, path), path) || strcmp(bindtextdomain(name, 0), path)) return 2;
    if (strcmp(bind_textdomain_codeset(name, "UTF-8"), "UTF-8")) return 3;
    if (strcmp(bind_textdomain_codeset(name, 0), "UTF-8")) return 4;
    return strcmp(textdomain(""), "messages") != 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/intl-client.c" -o "$obj/intl-client.o"
    compile -fno-pie -fno-pic -fno-stack-protector -D_LIBC -Ilib/libc/include \
        -c common/lib/libc/string/strlen.c -o "$obj/intl-strlen.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/intl-client.o" "$sdk/usr/lib/libintl.a" \
        "$sdk/usr/lib/libwide-sdk.a" "$obj/bzip2-strcmp.o" "$obj/sdk-strlcpy.o" "$obj/intl-strlen.o" -o "$obj/intl-linked.o"
    "${NM:-nm}" -g -P "$obj/intl-linked.o" > "$obj/intl-symbols"
    for fn in textdomain bindtextdomain bind_textdomain_codeset; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/intl-symbols" || exit 1
    done
    capture_tool_output "$obj/intl-undefined.raw" "${NM:-nm}" -u "$obj/intl-linked.o"
    awk '{print $NF}' "$obj/intl-undefined.raw" > "$obj/intl-undefined.names"
    sort "$obj/intl-undefined.names" > "$obj/intl-undefined"
    printf '%s\n' free malloc strdup > "$obj/intl-expected-undefined"
    cmp "$obj/intl-undefined" "$obj/intl-expected-undefined" || {
        cat "$obj/intl-undefined" >&2; exit 1;
    }
    echo "PASS: $machine ELF$bits production nbmake libintl archive and installed header (7 objects)"
    if [ "$machine" = amd64 ]; then
        # The selected domain helpers use only ordinary C allocator/string
        # interfaces, no locale files or target-specific libc structures at the boundary.
        "${CC:-cc}" -m64 -no-pie "$obj/intl-linked.o" -o "$obj/intl-host-client"
        "$obj/intl-host-client"
        echo "PASS: amd64 libintl ordinary textdomain and binding operations through host ABI"
    fi
    asynobj="$obj/asyn"
    mkdir "$asynobj"
    asynmake()
    {
        MAKEOBJDIR="$asynobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-I$sdk/usr/include" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libasyn" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" ACTIVE_CC="$mathcc" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" "$@"
    }
    ssp=$(asynmake -V USE_SSP)
    test "$ssp" = no
    asynmake includes
    asynmake libasyn.a
    asynmake libinstall
    cmp "$root/minix/lib/libasyn/asynchio.h" "$sdk/usr/include/sys/asynchio.h"
    grep -F './usr/include/sys/asynchio.h ' "$sdk/METALOG" >/dev/null
    cmp "$asynobj/libasyn.a" "$sdk/usr/lib/libasyn.a"
    grep -F './usr/lib/libasyn.a ' "$sdk/METALOG" >/dev/null
    asynsources=$(asynmake -V '${SRCS}')
    for source in $asynsources; do printf '%s.o\n' "${source%.*}"; done |
        sort > "$obj/asyn-expected"
    capture_tool_output "$obj/asyn-members.raw" "${AR:-ar}" t "$sdk/usr/lib/libasyn.a"
    sort "$obj/asyn-members.raw" > "$obj/asyn-members"
    cmp "$obj/asyn-members" "$obj/asyn-expected"
    test "$(wc -l < "$obj/asyn-members")" -eq 9
    "${READELF:-readelf}" -h "$sdk/usr/lib/libasyn.a" > "$obj/asyn-header"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        END {exit bad || classes!=9 || machines!=9}
    ' "$obj/asyn-header"
    echo "PASS: $machine ELF$bits production nbmake libasyn archive and installed header (9 objects)"
    cat > "$obj/asyn-client.c" <<'CLIENT'
#include <sys/types.h>
#include <sys/asynchio.h>
#include <string.h>
int main(void)
{
    asynchio_t state;
    unsigned char *p = (unsigned char *)&state;
    size_t i;
    memset(&state, 0x7f, sizeof state);
    asyn_init(&state);
    for (i = 0; i < sizeof state; i++) if (p[i] != 0) return 1;
    return state.asyn_more != 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/asyn-client.c" -o "$obj/asyn-client.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/asyn-client.o" "$sdk/usr/lib/libasyn.a" \
        "$sdk/usr/lib/libwide-sdk.a" -o "$obj/asyn-linked.o"
    "${NM:-nm}" -g -P "$obj/asyn-linked.o" > "$obj/asyn-symbols"
    awk '$1=="asyn_init" && $2=="T" {ok=1} END {exit !ok}' "$obj/asyn-symbols"
    capture_tool_output "$obj/asyn-linked.o.undefined" "${NM:-nm}" -u "$obj/asyn-linked.o"
    test ! -s "$obj/asyn-linked.o.undefined"
    if [ "$machine" = amd64 ]; then
        "${CC:-cc}" -m64 -no-pie "$obj/asyn-linked.o" -o "$obj/asyn-host-client"
        "$obj/asyn-host-client"
        echo "PASS: amd64 libasyn ordinary state initialization through host ABI"
    fi
    if [ "$machine" = amd64 ]; then
        # Independently build the same nine production files with the host's
        # normal libc and installed public library header. Exercise a local
        # pipe and verify the caller's signal mask and file flags are restored.
        mkdir -p "$obj/asyn-host/include/sys"
        cp "$sdk/usr/include/sys/asynchio.h" "$obj/asyn-host/include/sys/"
        cat > "$obj/asyn-host/client.c" <<'CLIENT'
#include <sys/types.h>
#include <sys/asynchio.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>
static int blocked(void)
{
    sigset_t current;
    return sigprocmask(SIG_SETMASK, NULL, &current) == 0 &&
        sigismember(&current, SIGUSR1) == 1;
}
int main(void)
{
    asynchio_t state;
    sigset_t block, previous;
    const char message[] = "ordinary local pipe";
    char received[sizeof message];
    int fd[2], flags[2], result;

    if (pipe(fd) || fd[0] >= FD_SETSIZE || fd[1] >= FD_SETSIZE) return 1;
    flags[0] = fcntl(fd[0], F_GETFL);
    flags[1] = fcntl(fd[1], F_GETFL);
    if (flags[0] < 0 || flags[1] < 0 || sigemptyset(&block) ||
        sigaddset(&block, SIGUSR1) || sigprocmask(SIG_BLOCK, &block, &previous)) return 2;
    asyn_init(&state);
    if (asyn_write(&state, fd[1], message, sizeof message) != -1 || errno != EAGAIN) return 3;
    if (asyn_wait(&state, ASYN_NONBLOCK, NULL) < 0 ||
        asyn_write(&state, fd[1], message, sizeof message) != sizeof message || !blocked()) return 4;
    if (asyn_read(&state, fd[0], received, sizeof received) != -1 || errno != EAGAIN) return 5;
    if (asyn_wait(&state, ASYN_NONBLOCK, NULL) < 0 ||
        asyn_wait(&state, ASYN_NONBLOCK, NULL) < 0 ||
        asyn_read(&state, fd[0], received, sizeof received) != sizeof received ||
        memcmp(received, message, sizeof message) || !blocked()) return 6;
    if (fcntl(fd[0], F_GETFL) != flags[0] || fcntl(fd[1], F_GETFL) != flags[1]) return 7;
    /* Exercise the caller-operation pair on a new local pipe state. */
    asyn_init(&state);
    result = asyn_special(&state, fd[1], SEL_WRITE);
    if (result != 1 || asyn_result(&state, fd[1], SEL_WRITE, 0) != 0 ||
        !blocked() || fcntl(fd[1], F_GETFL) != flags[1]) return 8;
    if (sigprocmask(SIG_SETMASK, &previous, NULL) || close(fd[0]) || close(fd[1])) return 9;
    return 0;
}
CLIENT
        set --
        for source in $asynsources; do
            set -- "$@" "$root/minix/lib/libasyn/$source"
        done
        "${HOST_CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -Wno-unused-parameter \
            -Wno-sign-compare -O2 -I"$obj/asyn-host/include" \
            "$obj/asyn-host/client.c" "$@" -o "$obj/asyn-host/client"
        "$obj/asyn-host/client"
        echo "PASS: libasyn ordinary local pipe and caller signal/file flag restoration with host libc"
    fi
    # libmthread is required before libc by the production build order.
    # i386 qualifies the full library. AMD64 can qualify ordinary portable
    # attributes and compatibility objects with the same production Makefile,
    # but allocate.c still requires native stack setup/reset,
    # and the native context implementation is not qualified. Do not install
    # a partial AMD64 libmthread or bypass those architecture gates.
    # Treat installed public headers as system headers, including the legacy
    # standard makecontext callback type; keep source warnings and Werror.
    mtobj="$obj/mthread"
    mkdir "$mtobj"
    mtmake()
    {
        MAKEOBJDIR="$mtobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-isystem $sdk/usr/include" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libmthread" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" ACTIVE_CC="$mathcc" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" "$@"
    }
    ssp=$(mtmake -V USE_SSP)
    test "$ssp" = no
    cmp "$root/minix/include/minix/mthread.h" "$sdk/usr/include/minix/mthread.h"
    grep -F './usr/include/minix/mthread.h ' "$sdk/METALOG" >/dev/null
    mtsources=$(mtmake -V '${SRCS}')
    for source in $mtsources; do printf '%s.o\n' "${source%.*}"; done |
        sort > "$obj/mthread-expected"
    if [ "$machine" = i386 ]; then
        mtmake libmthread.a
        mtmake libinstall
        mtinput="$sdk/usr/lib/libmthread.a"
        cmp "$mtobj/libmthread.a" "$mtinput"
        grep -F './usr/lib/libmthread.a ' "$sdk/METALOG" >/dev/null
        capture_tool_output "$obj/mthread-members.raw" "${AR:-ar}" t "$mtinput"
        sort "$obj/mthread-members.raw" > "$obj/mthread-members"
        cmp "$obj/mthread-members" "$obj/mthread-expected"
        test "$(wc -l < "$obj/mthread-members")" -eq 11
        "${READELF:-readelf}" -h "$mtinput" > "$obj/mthread-header"
        "${AR:-ar}" p "$mtinput" pthread_compat.o > "$obj/mthread-compat.o"
        "${AR:-ar}" p "$mtinput" mutex.o > "$obj/mthread-mutex.o"
        mtcount=11
    else
        # Compile ordinary source objects; native context imports remain unresolved.
        # Do not compile allocate or override SRCS or fake an archive.
        for member in attribute.o condition.o event.o key.o mutex.o pthread_compat.o queue.o rwlock.o misc.o scheduler.o; do
            grep -Fx "$member" "$obj/mthread-expected" >/dev/null
        done
        mtmake attribute.o condition.o event.o key.o mutex.o pthread_compat.o queue.o rwlock.o misc.o scheduler.o
        mtinput="$mtobj/attribute.o"
        "${READELF:-readelf}" -h "$mtobj/attribute.o" "$mtobj/condition.o" "$mtobj/event.o" "$mtobj/key.o" \
            "$mtobj/mutex.o" "$mtobj/pthread_compat.o" "$mtobj/queue.o" "$mtobj/rwlock.o" "$mtobj/misc.o" "$mtobj/scheduler.o" > "$obj/mthread-header"
        cp "$mtobj/pthread_compat.o" "$obj/mthread-compat.o"
        cp "$mtobj/mutex.o" "$obj/mthread-mutex.o"
        test ! -e "$sdk/usr/lib/libmthread.a"
        mtcount=10
    fi
    awk -v class="ELF$bits" -v mach="$machdesc" -v count="$mtcount" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        END {exit bad || classes!=count || machines!=count}
    ' "$obj/mthread-header"

    # Check that the ordinary pthread compatibility wrapper is routed to
    # its actual library implementation rather than to itself.
    "${NM:-nm}" -g -P "$obj/mthread-compat.o" > "$obj/mthread-compat-symbols"
    awk '$1=="pthread_mutex_trylock" && $2=="T" {def=1}
         $1=="mthread_mutex_trylock" && $2=="U" {dep=1}
         END {exit !(def && dep)}' "$obj/mthread-compat-symbols"
    "${NM:-nm}" -g -P "$obj/mthread-mutex.o" > "$obj/mthread-mutex-symbols"
    awk '$1=="mthread_mutex_trylock" && $2=="T" {ok=1} END {exit !ok}' "$obj/mthread-mutex-symbols"
    "${LD:-ld}" -m "$emulation" -r "$obj/mthread-compat.o" "$obj/mthread-mutex.o" -o "$obj/mthread-compat-linked.o"
    "${NM:-nm}" -g -P "$obj/mthread-compat-linked.o" > "$obj/mthread-compat-linked-symbols"
    awk '$1=="pthread_mutex_trylock" && $2=="T" {api=1}
         $1=="mthread_mutex_trylock" && $2=="T" {impl=1}
         END {exit !(api && impl)}' "$obj/mthread-compat-linked-symbols"

    cat > "$obj/mthread-client.c" <<'CLIENT'
#include <minix/mthread.h>
int main(void)
{
    mthread_attr_t a = NULL;
    int detach;
    size_t size;
    void *addr;
    char stack[2 * MTHREAD_STACK_MIN];
    if (mthread_attr_init(&a)) return 1;
    if (mthread_attr_getdetachstate(&a, &detach) || detach != MTHREAD_CREATE_JOINABLE) return 2;
    if (mthread_attr_setdetachstate(&a, MTHREAD_CREATE_DETACHED) ||
        mthread_attr_getdetachstate(&a, &detach) || detach != MTHREAD_CREATE_DETACHED) return 3;
    if (mthread_attr_getstack(&a, &addr, &size) || addr != NULL || size != 0) return 4;
    if (mthread_attr_setstack(&a, stack, sizeof stack / 2) ||
        mthread_attr_getstack(&a, &addr, &size) || addr != stack || size != sizeof stack / 2) return 5;
    if (mthread_attr_setstacksize(&a, sizeof stack) ||
        mthread_attr_getstacksize(&a, &size) || size != sizeof stack) return 6;
    if (mthread_attr_destroy(&a) || a != NULL) return 7;
    return 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/mthread-client.c" -o "$obj/mthread-client.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/mthread-client.o" "$mtinput" -o "$obj/mthread-linked.o"
    "${NM:-nm}" -g -P "$obj/mthread-linked.o" > "$obj/mthread-symbols"
    for fn in mthread_attr_init mthread_attr_destroy mthread_attr_getstack mthread_attr_setstack; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/mthread-symbols"
    done
    capture_tool_output "$obj/mthread-undefined.raw" "${NM:-nm}" -u "$obj/mthread-linked.o"
    awk '{print $NF}' "$obj/mthread-undefined.raw" > "$obj/mthread-undefined.names"
    sort "$obj/mthread-undefined.names" > "$obj/mthread-undefined"
    printf '%s\n' free malloc > "$obj/mthread-expected-undefined"
    cmp "$obj/mthread-undefined" "$obj/mthread-expected-undefined"
    if [ "$machine" = i386 ]; then
        echo "PASS: i386 ELF32 production nbmake libmthread archive (11 objects), ordinary attributes and pthread wrapper link"
    else
        echo "PASS: amd64 ELF64 production nbmake libmthread compile-only subset (10 objects), ordinary attributes and pthread wrapper link"
        echo "LIMIT: full AMD64 libmthread needs native stack setup/reset, VM and context implementation; not installed or executed"
    fi
    if [ "$machine" = amd64 ]; then
        # The selected attribute object depends only on ordinary malloc
        # and free. This does not execute target context/scheduler code.
        "${CC:-cc}" -m64 -no-pie "$obj/mthread-linked.o" -o "$obj/mthread-host-client"
        "$obj/mthread-host-client"
        echo "PASS: amd64 libmthread ordinary thread-attribute lifecycle through host ABI"
    fi
    if [ "$machine" = amd64 ]; then
        # Independently link the actual ten production objects (compile/link only);
        # unresolved target runtime and scheduler imports remain genuine.
        "${LD:-ld}" -m "$emulation" -r "$mtobj/attribute.o" "$mtobj/condition.o" \
            "$mtobj/event.o" "$mtobj/key.o" "$mtobj/mutex.o" "$mtobj/pthread_compat.o" \
            "$mtobj/queue.o" "$mtobj/rwlock.o" "$mtobj/misc.o" "$mtobj/scheduler.o" -o "$obj/mthread-portable-linked.o"
        "${NM:-nm}" -g -P "$obj/mthread-portable-linked.o" > "$obj/mthread-portable-symbols"
        for sym in mthread_cond_init mthread_event_init mthread_key_create \
            mthread_queue_init mthread_rwlock_init pthread_mutex_trylock mthread_mutex_trylock mthread_getcontext mthread_schedule \
            mthread_suspend mthread_unsuspend mthread_panic_s mthread_stacktrace; do
            awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/mthread-portable-symbols"
        done
        for sym in getcontext swapcontext; do
            awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$obj/mthread-portable-symbols"
        done
        "${NM:-nm}" -u "$obj/mthread-portable-linked.o"
        echo "PASS: AMD64 ten actual production libmthread objects and ordinary API providers"
        echo "LIMIT: key runtime requires native thread context; no host key lifecycle claimed"
    fi
    # Qualify the portable production formatting providers without claiming
    # the complete libutil archive or its system-dependent components.
    utilobj="$obj/util-format"
    mkdir "$utilobj"
    utilmake()
    {
        MAKEOBJDIR="$utilobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-isystem $sdk/usr/include" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/lib/libutil" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" ACTIVE_CC="$mathcc" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no YACC="$YACC" \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" "$@"
    }
    utilsources=$(utilmake -V '${SRCS}')
    printf '%s\n' $utilsources > "$obj/util-sources"
    for source in strpct.c snprintb.c parsedate.y; do
        grep -Fx "$source" "$obj/util-sources" >/dev/null
    done
    cmp "$root/include/util.h" "$sdk/usr/include/util.h"
    grep -F './usr/include/util.h ' "$sdk/METALOG" >/dev/null
    utilmake strpct.o snprintb.o parsedate.o
    test -s "$utilobj/parsedate.c"
    "${READELF:-readelf}" -h "$utilobj/strpct.o" "$utilobj/snprintb.o" "$utilobj/parsedate.o" > "$obj/util-header"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        END {exit bad || classes!=3 || machines!=3}
    ' "$obj/util-header"
    cat > "$obj/util-client.c" <<'CLIENT'
#include <sys/types.h>
#include <util.h>
#include <string.h>
#include <time.h>
int main(void)
{
    char buf[64];
    if (strcmp(strpct(buf, sizeof buf, 1, 16, 3), "6.250")) return 1;
    if (strcmp(strpct(buf, sizeof buf, 1, 2, 0), "50")) return 2;
    if (strcmp(strpct_r(buf, sizeof buf, 2, 3, 2, STRPCT_RTN), "66.67")) return 3;
    if (strcmp(strpct_r(buf, sizeof buf, 2, 3, 2, STRPCT_RTZ), "66.66")) return 4;
    if (snprintb(buf, sizeof buf, "\010\002BITTWO\001BITONE", 3) < 0 ||
        strcmp(buf, "03<BITTWO,BITONE>")) return 5;
    time_t now = 0;
    int zone = 0;
    if (parsedate("1970-01-02 00:00 UTC", &now, &zone) != 86400) return 6;
    return 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/util-client.c" -o "$obj/util-client.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/util-client.o" "$utilobj/strpct.o" "$utilobj/snprintb.o" "$utilobj/parsedate.o" -o "$obj/util-linked.o"
    "${NM:-nm}" -g -P "$obj/util-linked.o" > "$obj/util-symbols"
    for fn in strpct strpct_r snprintb __parsedate50; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/util-symbols"
    done
    for sym in __mktime_z50 __time50; do
        awk -v sym="$sym" '$1 == sym && $2 == "U" {ok=1} END {exit !ok}' "$obj/util-symbols"
    done
    "${NM:-nm}" -u "$obj/util-linked.o"
    test ! -e "$sdk/usr/lib/libutil.a"
    echo "PASS: $machine ELF$bits production nbmake libutil formatting and date parser objects, public header and ordinary client link (3 objects)"
    # The target's own libc is not complete. Validate the same snprintb
    # implementation in the genuine host compatibility archive.
    if [ "$machine" = amd64 ]; then
        cat > "$obj/util-host-client.c" <<'CLIENT'
#include "nbtool_config.h"
#include <stdio.h>
#include <string.h>
int main(void)
{
    char buf[64];
    return snprintb(buf, sizeof buf, "\010\002BITTWO\001BITONE", 3) < 0 ||
        strcmp(buf, "03<BITTWO,BITONE>");
}
CLIENT
        "${HOST_CC:-cc}" -DHAVE_NBTOOL_CONFIG_H=1 -D_FILE_OFFSET_BITS=64 \
            -I"$obj" -I"$obj/include" -I"$root/tools/compat" -I"$root/tools/compat/sys" \
            "$obj/util-host-client.c" "$obj/libnbcompat.a" -o "$obj/util-host-client"
        "$obj/util-host-client"
        echo "PASS: actual host libnbcompat snprintb ordinary formatting"
    fi
    # Build the complete production Flex runtime archive, including its
    # installation alias, and link a scanner generated by real host flex.
    flobj="$obj/flex-runtime"
    mkdir "$flobj"
    flmake()
    {
        MAKEOBJDIR="$flobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-isystem $sdk/usr/include" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/external/bsd/flex/lib" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" ACTIVE_CC="$mathcc" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no MKDEBUGLIB=no \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" "$@"
    }
    flmake libl.a linksinstall
    cmp "$flobj/libl.a" "$sdk/usr/lib/libl.a"
    cmp "$sdk/usr/lib/libl.a" "$sdk/usr/lib/libfl.a"
    grep -F './usr/lib/libl.a ' "$sdk/METALOG" >/dev/null
    grep -F './usr/lib/libfl.a ' "$sdk/METALOG" >/dev/null
    capture_tool_output "$obj/flex-members.raw" "${AR:-ar}" t "$sdk/usr/lib/libl.a"
    sort "$obj/flex-members.raw" > "$obj/flex-members"
    printf '%s\n' libmain.o libyywrap.o | cmp - "$obj/flex-members"
    "${READELF:-readelf}" -h "$sdk/usr/lib/libl.a" > "$obj/flex-headers"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        END {exit bad || classes!=2 || machines!=2}
    ' "$obj/flex-headers"
    cat > "$obj/ordinary.l" <<'LEX'
%option noinput nounput never-interactive
%{
#include <stdio.h>
%}
%%
[[:alpha:]]+  { puts("word"); return 1; }
[[:digit:]]+  { puts("number"); return 1; }
[ \t\n]+  ;
. { puts("other"); return 1; }
%%
LEX
    "${FLEX:-flex}" -t "$obj/ordinary.l" > "$obj/ordinary.c"
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/ordinary.c" -o "$obj/flex-client.o"
    # Model the startup reference to main in a relocatable target link.
    "${LD:-ld}" -m "$emulation" -r -u main "$obj/flex-client.o" "$sdk/usr/lib/libfl.a" -o "$obj/flex-linked.o"
    "${NM:-nm}" -g -P "$obj/flex-linked.o" > "$obj/flex-symbols"
    for fn in main yylex yywrap; do
        awk -v sym="$fn" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$obj/flex-symbols"
    done
    echo "PASS: $machine ELF$bits production nbmake libl+libfl archive (2 members) and generated scanner link"
    if [ "$machine" = amd64 ]; then
        # Independently build the same two source files with host libc;
        # run the generated scanner through the library's real main loop.
        "${HOST_CC:-cc}" -std=gnu99 -O2 -Wall -Wextra -Werror \
            "$obj/ordinary.c" "$root/external/bsd/flex/dist/libmain.c" \
            "$root/external/bsd/flex/dist/libyywrap.c" -o "$obj/flex-host"
        printf 'alpha 17 beta\n' | "$obj/flex-host" > "$obj/flex-output"
        printf '%s\n' word number word | cmp - "$obj/flex-output"
        echo "PASS: real generated host scanner through Flex library main and EOF"
    fi
    # Actual ELFToolChain generators, public headers and portable lexical object.
    elfobj="$obj/elf"
    mkdir "$elfobj"
    elfmake()
    {
        MAKEOBJDIR="$elfobj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-isystem $sdk/usr/include" \
            CFLAGS="-m$bits -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -U__linux__ -U__linux -Ulinux -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/external/bsd/elftoolchain/lib/libelf" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no DESTDIR="$sdk" MKUNPRIVED=yes \
            INSTALL="$work/install/xinstall" TOOL_STAT="$work/stat/stat" \
            CC="${CC:-cc}" ACTIVE_CC="$mathcc" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
            NM="${NM:-nm}" OBJCOPY="${OBJCOPY:-objcopy}" \
            MKPIC=no MKPROFILE=no MKLINT=no MKDEBUGLIB=no TOOL_M4="$work/m4/m4" \
            LORDER="sh $work/lorder/lorder" TSORT="$work/tsort/tsort -q" "$@"
    }
    elfmake includes
    for header in libelf.h gelf.h; do
        cmp "$root/external/bsd/elftoolchain/dist/libelf/$header" "$sdk/usr/include/$header"
        grep -F "./usr/include/$header " "$sdk/METALOG" >/dev/null
    done
    elfmake libelf_fsize.c libelf_msize.c libelf_convert.c elf_hash.o
    for generated in libelf_fsize.c libelf_msize.c libelf_convert.c; do
        test -s "$elfobj/$generated"
    done
    test ! -e "$sdk/usr/lib/libelf.a"
    "${READELF:-readelf}" -h "$elfobj/elf_hash.o" > "$obj/elf-header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$obj/elf-header"
    grep -F "$machdesc" "$obj/elf-header" >/dev/null
    cat > "$obj/elf-hash-client.c" <<'CLIENT'
#include <libelf.h>
int main(void)
{
    if (elf_hash("") != 0 || elf_hash("foo") != 27999UL ||
        elf_hash("bar") != 26754UL) return 1;
    return 0;
}
CLIENT
    compile -fno-pie -fno-pic -fno-stack-protector -c "$obj/elf-hash-client.c" -o "$obj/elf-hash-client.o"
    "${LD:-ld}" -m "$emulation" -r "$obj/elf-hash-client.o" "$elfobj/elf_hash.o" -o "$obj/elf-hash-linked.o"
    capture_tool_output "$obj/elf-hash-linked.o.undefined" "${NM:-nm}" -u "$obj/elf-hash-linked.o"
    test ! -s "$obj/elf-hash-linked.o.undefined"
    capture_tool_output "$obj/elf-hash-symbols" "${NM:-nm}" -g -P "$obj/elf-hash-linked.o"
    awk '$1=="elf_hash" && $2=="T" {ok=1} END {exit !ok}' "$obj/elf-hash-symbols"
    echo "PASS: $machine ELF$bits production libelf generators (3), installed headers and ordinary lexical object/client"
    echo "LIMIT: full libelf archive remains unqualified; legacy target compilation diagnostics require separate review"
    if [ "$machine" = amd64 ]; then
        "${HOST_CC:-cc}" -m64 -no-pie "$obj/elf-hash-linked.o" -o "$obj/elf-hash-host"
        "$obj/elf-hash-host"
        echo "PASS: actual AMD64 ELF symbol-name hash through host ABI"
    fi
done
