#!/bin/sh
# Compile and relocatably link existing user-space startup sources.
# This is not a native guest executable or a profiling implementation.
set -eu
LC_ALL=C
export LC_ALL
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

check_object()
{
    "${READELF:-readelf}" -h "$1" > "$work/elf.txt"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf.txt"
    grep -Eq "Machine:[[:space:]]+$machine" "$work/elf.txt"
    grep -Eq "Type:[[:space:]]+REL" "$work/elf.txt"
}

# For the stream stage report the exact assertion and observed symbol.
# A missing or differently typed symbol must still fail the test.
require_stream_symbol()
{
    if ! awk -v sym="$3" -v kind="$2" \
        '$1==sym && $2==kind {ok=1} END {exit !ok}' "$1"; then
        printf 'FAIL: ELF%s stream stage: expected %s %s in %s\n' \
            "$bits" "$3" "$2" "${1##*/}" >&2
        awk -v sym="$3" '$1==sym {print "observed:", $0}' "$1" >&2
        return 1
    fi
}

require_stream_object_size()
{
    if ! awk -v sym="$2" -v size="$3" \
        '$8==sym && $3==size && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' "$1"; then
        printf 'FAIL: ELF%s stream stage: expected %s OBJECT size %s\n' \
            "$bits" "$2" "$3" >&2
        awk -v sym="$2" '$8==sym {print "observed:", $0}' "$1" >&2
        return 1
    fi
}

sh releasetools/test_minix_errno_table.sh

# Optional separately built, pinned MINIX binutils for both targets.
# Never silently fall back for an explicitly selected target pair.
case "${X86_BINUTILS32:-}:${X86_BINUTILS64:-}" in
    :) ;;
    :*|*:) echo "Specify both X86_BINUTILS32 and X86_BINUTILS64" >&2; exit 2;;
esac

for bits in 32 64; do
    case "$bits" in
      32) model=i386; ldmodel=elf_i386; machine="Intel 80386"; width=4; X86_TARGET_TRIPLE=i586-elf32-minix ;;
      64) model=x86_64; ldmodel=elf_x86_64; machine="Advanced Micro Devices X86-64"; width=8; X86_TARGET_TRIPLE=x86_64-elf64-minix ;;
    esac
    target_cc=${CC:-cc}
    target_ld=${LD:-ld}
    target_ar=${AR:-ar}
    target_ranlib=${RANLIB:-ranlib}
    target_readelf=
    if [ -n "${X86_BINUTILS32:-}" ]; then
        case "$bits" in
            32) binutils=$X86_BINUTILS32; ldmodel=elf_i386_minix;;
            64) binutils=$X86_BINUTILS64; ldmodel=elf_x86_64_minix;;
        esac
        binutils=$(CDPATH= cd -- "$binutils" && pwd -P)
        sh releasetools/test_x86_minix_binutils.sh "$bits" "$binutils"
        target_ld="$binutils/ld/ld-new"
        target_ar="$binutils/binutils/ar"
        target_ranlib="$binutils/binutils/ranlib"
        target_readelf="$binutils/binutils/readelf"
        for exe in "$target_ld" "$target_ar" "$target_ranlib" "$target_readelf"; do
            test -x "$exe"
        done
        echo "Using actual MINIX linker and archive tools ($ldmodel)"
    fi
    minix_define=-D__minix
    assym_flags=
    assembler_compat=
    if [ -n "${X86_TARGET_CLANG:-}" ]; then
        test -x "$X86_TARGET_CLANG"
        test -f "${X86_TARGET_BUILTIN_INC:?Specify actual Clang builtin headers}/stdbool.h"
        export X86_TARGET_CLANG X86_TARGET_TRIPLE
        # Preserve the exact MINIX triple rather than deriving it from the
        # host or changing it through an additional -m32/-m64 option.
        target_cc="$work/target-clang.$bits"
        cat > "$target_cc" <<'EOF_CC'
#!/bin/sh
case "$1" in -m32|-m64) shift;; esac
exec "$X86_TARGET_CLANG" -target "$X86_TARGET_TRIPLE" -fintegrated-as "$@"
EOF_CC
        chmod +x "$target_cc"
        # Clang defines __minix=3 itself.  The genassym generator needs
        # textual assembler output, not integrated assembler validation.
        minix_define=
        assym_flags=-fno-integrated-as
        builtin_inc=$X86_TARGET_BUILTIN_INC
        echo "Using actual target Clang for $X86_TARGET_TRIPLE"
    else
        builtin_inc=$("$target_cc" "-m$bits" -print-file-name=include)
        # When using the modern host GCC only as a cross-source probe,
        # request relocations understood by the pinned 2.23.2 linker.
        # The real MINIX-target Clang uses its own integrated assembler.
        if [ -n "$target_readelf" ]; then
            assembler_compat=-Wa,-mrelax-relocations=no
        fi
    fi
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    compile()
    {
        "$target_cc" "-m$bits" $assembler_compat -ffreestanding -fno-builtin -nostdinc \
            $minix_define -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE "-DELFSIZE=$bits" \
            "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
            -Ilib/csu/common "$@"
    }
    compile -c "lib/csu/arch/$model/crt0.S" -o "$work/start.$bits.o"
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC \
        -c lib/csu/common/crt0-common.c -o "$work/common.$bits.o"
    "$target_ld" -m "$ldmodel" -r "$work/start.$bits.o" "$work/common.$bits.o" \
        -o "$work/crt0.$bits.o"
    for obj in start common crt0; do check_object "$work/$obj.$bits.o"; done
    "${NM:-nm}" -g -P "$work/crt0.$bits.o" > "$work/symbols"
    for symbol in _start __start ___start; do
        awk -v sym="$symbol" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
    done
    awk '$1=="_start" {a=$3} $1=="__start" {b=$3} END {exit !(a!="" && a==b)}' "$work/symbols"
    "${READELF:-readelf}" -sW "$work/crt0.$bits.o" > "$work/elf-symbols"
    for symbol in environ __progname __ps_strings; do
        awk -v sym="$symbol" -v width="$width" \
            '$8==sym && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
            "$work/elf-symbols"
    done
    # Common startup is resolved by the partial link; libc and executable
    # entry dependencies are deliberately left for the native target link.
    for symbol in main _libc_init _exit exit atexit; do
        awk -v sym="$symbol" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/symbols"
    done
    awk '$1=="___start" && $2=="U" {bad=1} END {exit bad}' "$work/symbols"
    echo "PASS: ELF$bits actual crt0 relocatable link and native-width startup globals"

    # Generate the identification constants using the same in-tree tool
    # and source manifest used by the production CSU Makefile.
    sh usr.bin/genassym/genassym.sh -- "$target_cc" "-m$bits" \
        $assym_flags -ffreestanding -fno-builtin -nostdinc \
        $minix_define -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE "-DELFSIZE=$bits" \
        "-I$work/inc$bits" -Iminix/include -Iinclude -Isys -Icommon/include \
        < lib/csu/common/sysident_assym.cf > "$work/inc$bits/sysident_assym.h"
    test -s "$work/inc$bits/sysident_assym.h"
    for obj in crti crtbegin crtend crtn; do
        compile -c "lib/csu/arch/$model/$obj.S" -o "$work/$obj.$bits.o"
        check_object "$work/$obj.$bits.o"
    done
    compile -DSHARED -fPIC -c "lib/csu/arch/$model/crtbegin.S" \
        -o "$work/crtbeginS.$bits.o"
    check_object "$work/crtbeginS.$bits.o"
    compile -c lib/csu/common/sysident.S -o "$work/sysident.$bits.o"
    check_object "$work/sysident.$bits.o"
    "${READELF:-readelf}" -n "$work/sysident.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    for begin in crtbegin crtbeginS; do
        # The production order places the init/fini prologue before the
        # constructor/destructor object and the epilogue last.
        "$target_ld" -m "$ldmodel" -r "$work/crt0.$bits.o" \
            "$work/crti.$bits.o" "$work/$begin.$bits.o" \
            "$work/crtend.$bits.o" "$work/crtn.$bits.o" \
            -o "$work/csu-$begin.$bits.o"
        check_object "$work/csu-$begin.$bits.o"
        "${READELF:-readelf}" -n "$work/csu-$begin.$bits.o" > "$work/notes"
        grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
        "${NM:-nm}" -g -P "$work/csu-$begin.$bits.o" > "$work/symbols"
        for sym in _init _fini; do
            awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
        done
        awk '$1=="__CTOR_LIST_END__" && $2=="D" {ok=1} END {exit !ok}' "$work/symbols"
        "${READELF:-readelf}" -sW "$work/csu-$begin.$bits.o" > "$work/elf-symbols"
        awk -v width="$width" \
            '$8=="__dso_handle" && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
            "$work/elf-symbols"
        awk '$2=="U" && ($1=="_init" || $1=="_fini" || $1=="___start" || $1=="__CTOR_LIST_END__") {bad=1} END {exit bad}' "$work/symbols"
        echo "PASS: ELF$bits full ordinary CSU object set ($begin) partial link and MINIX ELF note"
    done

    # Resolve ordinary libc lifecycle references with actual production
    # implementations, not host libc. MINIX's libc Makefile sets _LIBC,
    # without _REENTRANT. Import only the compiler's builtin headers for
    # stdbool.h (the target header view supplies the libc/system headers).
    test -f "$builtin_inc/stdbool.h"
    for pair in misc/initfini stdlib/atexit stdlib/exit gen/getprogname; do
        obj=${pair##*/}
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/stdlib \
            -c "lib/libc/$pair.c" -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/ordinary-main.c" <<'EOF'
#include <stdlib.h>

static void
done(void)
{
}

int
main(int argc, char **argv, char **envp)
{
    (void)argv;
    (void)envp;
    if (atexit(done) != 0)
        return 1;
    return argc < 1 || getprogname() == NULL;
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror \
        -c "$work/ordinary-main.c" -o "$work/ordinary-main.$bits.o"
    check_object "$work/ordinary-main.$bits.o"
    "${NM:-nm}" -u -P "$work/ordinary-main.$bits.o" > "$work/main-imports"
    for sym in atexit getprogname; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/main-imports"
    done
    "$target_ld" -m "$ldmodel" -r "$work/csu-crtbegin.$bits.o" \
        "$work/libc-initfini.$bits.o" "$work/libc-atexit.$bits.o" \
        "$work/libc-exit.$bits.o" "$work/libc-getprogname.$bits.o" \
        "$work/ordinary-main.$bits.o" -o "$work/ordinary-program.$bits.o"
    check_object "$work/ordinary-program.$bits.o"
    "${NM:-nm}" -g -P "$work/ordinary-program.$bits.o" > "$work/symbols"
    for sym in _libc_init atexit exit __cxa_atexit __cxa_finalize _getprogname main; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
    done
    awk '$1=="getprogname" && $2=="W" {ok=1} END {exit !ok}' "$work/symbols"
    # Allocation and process termination still require the remaining
    # native libc; this is intentionally a relocatable link, not ET_EXEC.
    for sym in _exit malloc free; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/symbols"
    done
    "${READELF:-readelf}" -sW "$work/ordinary-program.$bits.o" > "$work/elf-symbols"
    for sym in environ __progname __ps_strings __cleanup; do
        awk -v sym="$sym" -v width="$width" \
            '$8==sym && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
            "$work/elf-symbols"
    done
    "${READELF:-readelf}" -n "$work/ordinary-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits ordinary main and native libc lifecycle partial link"

    # Ordinary command-line programs also need the target's actual option
    # parser and its shared state. Keep the existing lifecycle-only check
    # above, then link another main using the real short and long parsers
    # with the portable string leaves they import.
    for pair in lib/libc/stdlib/getopt lib/libc/stdlib/getopt_long \
        common/lib/libc/string/strchr common/lib/libc/string/strlen \
        common/lib/libc/string/strncmp; do
        obj=${pair##*/}
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/stdlib \
            -c "$pair.c" -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/options-main.c" <<'EOF'
#include <getopt.h>
#include <stdlib.h>
#include <unistd.h>

int
main(int argc, char **argv, char **envp)
{
    static const struct option options[] = {
        { "verbose", no_argument, NULL, 'v' },
        { "output", required_argument, NULL, 'o' },
        { NULL, 0, NULL, 0 }
    };
    int c;

    (void)envp;
    opterr = 0;
    if (argc > 1 && argv[1][0] == '-' && argv[1][1] == '-')
        c = getopt_long(argc, argv, "vo:", options, NULL);
    else
        c = getopt(argc, argv, "vo:");
    return c == '?' || (c == 'o' && optarg == NULL);
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror \
        -c "$work/options-main.c" -o "$work/options-main.$bits.o"
    check_object "$work/options-main.$bits.o"
    "${NM:-nm}" -u -P "$work/options-main.$bits.o" > "$work/main-imports"
    for sym in getopt getopt_long opterr optarg; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/main-imports"
    done
    "$target_ld" -m "$ldmodel" -r "$work/csu-crtbegin.$bits.o" \
        "$work/libc-initfini.$bits.o" "$work/libc-atexit.$bits.o" \
        "$work/libc-exit.$bits.o" "$work/libc-getprogname.$bits.o" \
        "$work/libc-getopt.$bits.o" "$work/libc-getopt_long.$bits.o" \
        "$work/libc-strchr.$bits.o" "$work/libc-strlen.$bits.o" \
        "$work/libc-strncmp.$bits.o" "$work/options-main.$bits.o" \
        -o "$work/options-program.$bits.o"
    check_object "$work/options-program.$bits.o"
    "${NM:-nm}" -g -P "$work/options-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init _getopt _getopt_long _getprogname strchr strlen strncmp; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
    done
    for sym in getopt getopt_long; do
        awk -v sym="$sym" '$1==sym && $2=="W" {ok=1} END {exit !ok}' "$work/symbols"
    done
    # These imports are deliberately not satisfied by host libc.
    for sym in _exit getenv fprintf _warnx; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/symbols"
    done
    "${READELF:-readelf}" -sW "$work/options-program.$bits.o" > "$work/elf-symbols"
    awk -v width="$width" \
        '$8=="optarg" && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
        "$work/elf-symbols"
    for sym in opterr optind optopt optreset; do
        awk -v sym="$sym" \
            '$8==sym && $3==4 && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
            "$work/elf-symbols"
    done
    "${READELF:-readelf}" -n "$work/options-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits ordinary command-line program and target getopt/getopt_long partial link"

    # Resolve the environment lookup imported by getopt_long and check
    # another typed caller of the public getenv/getenv_r interfaces.
    # The existing environment implementation also references allocation
    # and errno; leave those imports for the full native libc.
    for pair in lib/libc/stdlib/getenv lib/libc/stdlib/_env \
        common/lib/libc/gen/rb common/lib/libc/string/strcspn \
        common/lib/libc/string/strspn \
        common/lib/libc/string/strlcpy common/lib/libc/string/memcpy \
        common/lib/libc/string/memset; do
        obj=${pair##*/}
        # Two existing sources have unused callback/context parameters
        # by design. Retain the strict diagnostics for all other cases.
        case "$obj" in
            _env|rb) extra=-Wno-unused-parameter ;;
            *) extra= ;;
        esac
        compile -O2 -std=gnu99 -Wall -Wextra -Werror ${extra:+"$extra"} -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/stdlib \
            -c "$pair.c" -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    # The common library selects the strcspn implementation by native
    # unsigned-long width. ELF64 uses the combined strspn.c version.
    case "$bits" in
        32) span_provider=strcspn; other_span=strspn ;;
        64) span_provider=strspn; other_span=strcspn ;;
    esac
    "${NM:-nm}" -g --defined-only -P "$work/libc-$span_provider.$bits.o" > "$work/span-symbols"
    awk '$1=="strcspn" && $2=="T" {ok=1} END {exit !ok}' "$work/span-symbols"
    "${NM:-nm}" -g --defined-only -P "$work/libc-$other_span.$bits.o" > "$work/span-symbols"
    awk '$1=="strcspn" {bad=1} END {exit bad}' "$work/span-symbols"
    cat > "$work/environment-client.c" <<'EOF'
#include <stdlib.h>

int
read_default_option(char *value, size_t size)
{
    if (getenv("MINIX_DEFAULT_OPTION") == NULL)
        return 1;
    return getenv_r("MINIX_DEFAULT_OPTION", value, size);
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror \
        -c "$work/environment-client.c" -o "$work/environment-client.$bits.o"
    check_object "$work/environment-client.$bits.o"
    "${NM:-nm}" -u -P "$work/environment-client.$bits.o" > "$work/environment-imports"
    for sym in getenv getenv_r; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/environment-imports"
    done
    "$target_ld" -m "$ldmodel" -r "$work/options-program.$bits.o" \
        "$work/libc-getenv.$bits.o" "$work/libc-_env.$bits.o" \
        "$work/libc-rb.$bits.o" "$work/libc-strcspn.$bits.o" "$work/libc-strspn.$bits.o" \
        "$work/libc-strlcpy.$bits.o" "$work/libc-memcpy.$bits.o" \
        "$work/libc-memset.$bits.o" "$work/environment-client.$bits.o" \
        -o "$work/environment-program.$bits.o"
    check_object "$work/environment-program.$bits.o"
    "${NM:-nm}" -g -P "$work/environment-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init _getopt_long getenv _getenv_r __envvarnamelen \
        __findenvvar _rb_tree_find_node _rb_tree_insert_node _rb_tree_iterate \
        _rb_tree_remove_node strcspn strspn _strlcpy memcpy memset read_default_option; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
    done
    awk '$1=="getenv_r" && $2=="W" {ok=1} END {exit !ok}' "$work/symbols"
    for sym in _exit __errno _reallocarr malloc free fprintf _warnx; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/symbols"
    done
    "${READELF:-readelf}" -sW "$work/environment-program.$bits.o" > "$work/elf-symbols"
    for sym in environ optarg; do
        awk -v sym="$sym" -v width="$width" \
            '$8==sym && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
            "$work/elf-symbols"
    done
    "${READELF:-readelf}" -n "$work/environment-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits command-line startup and native environment lookup partial link"

    # Resolve the environment implementation's errno and reallocarr
    # imports with the actual MINIX non-reentrant libc objects. The
    # allocator itself remains outside this compile/link qualification.
    for pair in lib/libc/gen/_errno lib/libc/gen/errno \
        lib/libc/stdlib/reallocarr lib/libc/stdlib/reallocarray; do
        obj=${pair##*/}
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/stdlib \
            -c "$pair.c" -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/array-client.c" <<'EOF'
#include <errno.h>
#include <stdlib.h>

int
resize_options(char ***options, size_t count)
{
    errno = 0;
    return reallocarr(options, count, sizeof(**options));
}

char **
resize_names(char **names, size_t count)
{
    return reallocarray(names, count, sizeof(*names));
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror \
        -c "$work/array-client.c" -o "$work/array-client.$bits.o"
    check_object "$work/array-client.$bits.o"
    "${NM:-nm}" -u -P "$work/array-client.$bits.o" > "$work/array-imports"
    for sym in __errno reallocarr reallocarray; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/array-imports"
    done
    "$target_ld" -m "$ldmodel" -r "$work/environment-program.$bits.o" \
        "$work/libc-_errno.$bits.o" "$work/libc-errno.$bits.o" \
        "$work/libc-reallocarr.$bits.o" "$work/libc-reallocarray.$bits.o" \
        "$work/array-client.$bits.o" -o "$work/array-program.$bits.o"
    check_object "$work/array-program.$bits.o"
    "${NM:-nm}" -g -P "$work/array-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init _getopt_long getenv _getenv_r __errno \
        _reallocarr reallocarray resize_options resize_names; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
    done
    awk '$1=="reallocarr" && $2=="W" {ok=1} END {exit !ok}' "$work/symbols"
    for sym in _exit malloc realloc free fprintf _warnx; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/symbols"
    done
    "${READELF:-readelf}" -sW "$work/array-program.$bits.o" > "$work/elf-symbols"
    awk '$8=="errno" && $3==4 && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' "$work/elf-symbols"
    for sym in environ optarg; do
        awk -v sym="$sym" -v width="$width" \
            '$8==sym && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
            "$work/elf-symbols"
    done
    "${READELF:-readelf}" -n "$work/array-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native errno and array-allocation wrapper partial link"

    # Resolve the prior command-line program's ordinary text and
    # diagnostic output imports. Use the actual stdio wrappers and
    # shared formatter, the stream table, and their string dependencies.
    # The stream backend and locale/number formatting dependencies remain
    # external; none of these functions is run by this test.
    for pair in lib/libc/stdio/fprintf lib/libc/stdio/printf \
        lib/libc/stdio/vfprintf lib/libc/stdio/findfp lib/libc/stdio/fputs \
        lib/libc/stdio/fputc lib/libc/stdio/puts lib/libc/gen/warnx \
        lib/libc/gen/vwarnx lib/libc/string/strdup \
        common/lib/libc/string/memchr; do
        obj=${pair##*/}
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/stdio \
            -Ilib/libc/gdtoa -Ilib/libc/locale \
            -c "$pair.c" -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/stdio-client.c" <<'EOF'
#include <err.h>
#include <stdio.h>

/* A size witness computed from the actual target FILE declaration. */
unsigned char stdio_file_layout[sizeof(FILE)];

int
write_status(FILE *stream, const char *label)
{
    if (fputs(label, stream) == EOF || fputc('\n', stream) == EOF)
        return EOF;
    return fprintf(stream, "%s", label);
}

int
print_status(const char *label)
{
    warnx("%s", label);
    if (printf("%s\n", label) < 0)
        return EOF;
    return puts(label);
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -isystem "$builtin_inc" \
        -c "$work/stdio-client.c" -o "$work/stdio-client.$bits.o"
    check_object "$work/stdio-client.$bits.o"
    "${NM:-nm}" -u -P "$work/stdio-client.$bits.o" > "$work/stdio-imports"
    for sym in fputs fputc fprintf warnx printf puts; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/stdio-imports"
    done
    "$target_ld" -m "$ldmodel" -r "$work/array-program.$bits.o" \
        "$work/libc-fprintf.$bits.o" "$work/libc-printf.$bits.o" \
        "$work/libc-vfprintf.$bits.o" "$work/libc-findfp.$bits.o" \
        "$work/libc-fputs.$bits.o" "$work/libc-fputc.$bits.o" \
        "$work/libc-puts.$bits.o" "$work/libc-warnx.$bits.o" \
        "$work/libc-vwarnx.$bits.o" "$work/libc-strdup.$bits.o" \
        "$work/libc-memchr.$bits.o" "$work/stdio-client.$bits.o" \
        -o "$work/stdio-program.$bits.o"
    check_object "$work/stdio-program.$bits.o"
    "${NM:-nm}" -g -P "$work/stdio-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init _getopt_long fprintf printf vfprintf \
        fputs fputc puts _warnx _vwarnx __sinit __sfp _strdup memchr \
        write_status print_status; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END {exit !ok}' "$work/symbols"
    done
    for sym in warnx vwarnx; do
        awk -v sym="$sym" '$1==sym && $2=="W" {ok=1} END {exit !ok}' "$work/symbols"
    done
    awk '$1=="__sF" && $2=="D" {ok=1} END {exit !ok}' "$work/symbols"
    for sym in _exit malloc realloc free fflush __sread __swrite \
        __sclose __sfvwrite __swsetup __swbuf __dtoa _lc_global_locale; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/symbols"
    done
    "${READELF:-readelf}" -sW "$work/stdio-program.$bits.o" > "$work/elf-symbols"
    awk '
        $8=="stdio_file_layout" && $4=="OBJECT" && $7!="UND" { size=$3 }
        $8=="__sF" && $4=="OBJECT" && $7!="UND" { streams=$3 }
        END { exit !(size>0 && streams==3*size) }
    ' "$work/elf-symbols"
    awk '$8=="__sdidinit" && $3==4 && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' "$work/elf-symbols"
    for sym in environ optarg __cleanup; do
        awk -v sym="$sym" -v width="$width" \
            '$8==sym && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' \
            "$work/elf-symbols"
    done
    "${READELF:-readelf}" -n "$work/stdio-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native stdio and diagnostic-output partial link"

    # Add the actual stdio buffer, flush and stream-callback objects.
    # sys/sys/Makefile installs this public header at /usr/include/fcntl.h;
    # reproduce that mapping in the temporary target include view.
    ln -s "$(pwd)/sys/sys/fcntl.h" "$work/inc$bits/fcntl.h"
    for pair in stdio fvwrite wsetup wbuf fflush makebuf fwalk \
        setvbuf setbuf fileno ferror clrerr feof; do
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/stdio \
            -c "lib/libc/stdio/$pair.c" -o "$work/libc-$pair.$bits.o"
        check_object "$work/libc-$pair.$bits.o"
    done
    # Ubuntu GCC's default fortify configuration can retain the public
    # snprintf import in makebuf.c, whereas other compilers use libc's
    # namespace alias _snprintf. Both must remain external to this stream
    # partial link. Verify their actual target provider has a strong
    # implementation and an identical weak alias; do not link that object
    # into this particular test or change the compiler's fortify settings.
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
        -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/stdio \
        -Ilib/libc/locale -c lib/libc/stdio/vsnprintf.c \
        -o "$work/libc-vsnprintf-alias.$bits.o"
    check_object "$work/libc-vsnprintf-alias.$bits.o"
    "${NM:-nm}" -g -P "$work/libc-vsnprintf-alias.$bits.o" > "$work/snprintf-alias"
    if ! awk '
        $1=="_snprintf" && $2=="T" { impl=$3; implsize=$4 }
        $1=="snprintf" && $2=="W" { alias=$3; aliassize=$4 }
        END { exit !(impl!="" && implsize!="" && implsize!="0" &&
            alias==impl && aliassize==implsize) }
    ' "$work/snprintf-alias"; then
        printf 'FAIL: ELF%s stream stage: expected identical snprintf/_snprintf provider aliases\n' "$bits" >&2
        awk '$1=="snprintf" || $1=="_snprintf" {print "observed:", $0}' \
            "$work/snprintf-alias" >&2
        exit 1
    fi
    "${NM:-nm}" -u -P "$work/libc-makebuf.$bits.o" > "$work/makebuf-imports"
    if ! snprintf_import=$(awk '
        ($1=="snprintf" || $1=="_snprintf") && $2=="U" { count++; name=$1 }
        END { if (count==1) print name; else exit 1 }
    ' "$work/makebuf-imports"); then
        printf 'FAIL: ELF%s stream stage: expected exactly one snprintf or _snprintf import from makebuf\n' "$bits" >&2
        cat "$work/makebuf-imports" >&2
        exit 1
    fi
    cat > "$work/stream-client.c" <<'EOF'
#include <stdio.h>
#include <sys/types.h>

/* Preserve the native public offset and size type contracts. */
unsigned char stream_offset_layout[sizeof(off_t)];
unsigned char stream_size_layout[sizeof(size_t)];

int
configure_stream(FILE *stream, char *buffer, size_t size)
{
    if (setvbuf(stream, buffer, _IOFBF, size) != 0)
        return EOF;
    if (fflush(stream) != 0)
        return EOF;
    return (fileno)(stream);
}

int
read_stream_status(FILE *stream)
{
    /* Select the exported functions rather than the header fast macros. */
    int status = (ferror)(stream) || (feof)(stream);
    (clearerr)(stream);
    return status;
}

void
configure_default_buffer(FILE *stream, char buffer[BUFSIZ])
{
    setbuf(stream, buffer);
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -isystem "$builtin_inc" \
        -c "$work/stream-client.c" -o "$work/stream-client.$bits.o"
    check_object "$work/stream-client.$bits.o"
    "${NM:-nm}" -u -P "$work/stream-client.$bits.o" > "$work/stream-imports"
    for sym in setvbuf setbuf fflush fileno ferror feof clearerr; do
        require_stream_symbol "$work/stream-imports" U "$sym"
    done
    "$target_ld" -m "$ldmodel" -r "$work/stdio-program.$bits.o" \
        "$work/libc-stdio.$bits.o" "$work/libc-fvwrite.$bits.o" \
        "$work/libc-wsetup.$bits.o" "$work/libc-wbuf.$bits.o" \
        "$work/libc-fflush.$bits.o" "$work/libc-makebuf.$bits.o" \
        "$work/libc-fwalk.$bits.o" "$work/libc-setvbuf.$bits.o" \
        "$work/libc-setbuf.$bits.o" "$work/libc-fileno.$bits.o" \
        "$work/libc-ferror.$bits.o" "$work/libc-clrerr.$bits.o" \
        "$work/libc-feof.$bits.o" "$work/stream-client.$bits.o" \
        -o "$work/stream-program.$bits.o"
    check_object "$work/stream-program.$bits.o"
    "${NM:-nm}" -g -P "$work/stream-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init fprintf vfprintf __sread __swrite \
        __sseek __sclose __sfvwrite __swsetup __swbuf __sflush fflush \
        __smakebuf __swhatbuf _fwalk setvbuf setbuf _fileno ferror \
        feof clearerr configure_stream read_stream_status configure_default_buffer; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    require_stream_symbol "$work/symbols" W fileno
    # Real target file operations, locale/number formatting and allocation
    # still require native libc/kernel support; do not link host substitutes.
    for sym in _exit malloc realloc free _read write _lseek close \
        __fstat50 _isatty _strtoi __dtoa _lc_global_locale "$snprintf_import"; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    if ! awk '
        $1=="snprintf" || $1=="_snprintf" { count++; if ($2!="U") bad=1 }
        END { exit !(count==1 && !bad) }
    ' "$work/symbols"; then
        printf 'FAIL: ELF%s stream stage: snprintf alias must remain the single external import\n' "$bits" >&2
        awk '$1=="snprintf" || $1=="_snprintf" {print "observed:", $0}' "$work/symbols" >&2
        exit 1
    fi
    printf 'PASS: ELF%s makebuf import %s matches verified target snprintf provider aliases\n' \
        "$bits" "$snprintf_import"
    "${READELF:-readelf}" -sW "$work/stream-program.$bits.o" > "$work/elf-symbols"
    require_stream_object_size "$work/elf-symbols" stream_offset_layout 8
    for sym in environ optarg __cleanup stream_size_layout; do
        require_stream_object_size "$work/elf-symbols" "$sym" "$width"
    done
    if ! awk '
        $8=="stdio_file_layout" && $4=="OBJECT" && $7!="UND" { size=$3 }
        $8=="__sF" && $4=="OBJECT" && $7!="UND" { streams=$3 }
        END { exit !(size>0 && streams==3*size) }
    ' "$work/elf-symbols"; then
        printf 'FAIL: ELF%s stream stage: expected three target FILE objects\n' "$bits" >&2
        awk '$8=="stdio_file_layout" || $8=="__sF" {print "observed:", $0}' \
            "$work/elf-symbols" >&2
        exit 1
    fi
    "${READELF:-readelf}" -n "$work/stream-program.$bits.o" > "$work/notes"
    if ! grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"; then
        printf 'FAIL: ELF%s stream stage: expected MINIX ELF note\n' "$bits" >&2
        cat "$work/notes" >&2
        exit 1
    fi
    echo "PASS: ELF$bits native stdio stream buffering and callback partial link"

    # Resolve the buffer formatting dependency using the actual target
    # snprintf/vsnprintf and allocated-string implementations.
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
        -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/stdio \
        -Ilib/libc/locale -c lib/libc/stdio/vasprintf.c \
        -o "$work/libc-vasprintf.$bits.o"
    check_object "$work/libc-vasprintf.$bits.o"
    cat > "$work/format-client.c" <<'EOF'
#include <stdio.h>
#include <stdarg.h>

int
format_number(char *buffer, size_t size, long value)
{
    return (snprintf)(buffer, size, "%ld", value);
}

int
format_v(char *buffer, size_t size, const char *fmt, va_list ap)
{
    return (vsnprintf)(buffer, size, fmt, ap);
}

int
format_allocated(char **result, long value)
{
    return (asprintf)(result, "%ld", value);
}

int
format_allocated_v(char **result, const char *fmt, va_list ap)
{
    return (vasprintf)(result, fmt, ap);
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -isystem "$builtin_inc" \
        -c "$work/format-client.c" -o "$work/format-client.$bits.o"
    check_object "$work/format-client.$bits.o"
    "${NM:-nm}" -u -P "$work/format-client.$bits.o" > "$work/format-imports"
    for sym in snprintf vsnprintf asprintf vasprintf; do
        require_stream_symbol "$work/format-imports" U "$sym"
    done
    "$target_ld" -m "$ldmodel" -r "$work/stream-program.$bits.o" \
        "$work/libc-vsnprintf-alias.$bits.o" "$work/libc-vasprintf.$bits.o" \
        "$work/format-client.$bits.o" -o "$work/format-program.$bits.o"
    check_object "$work/format-program.$bits.o"
    "${NM:-nm}" -g -P "$work/format-program.$bits.o" > "$work/symbols"
    for sym in snprintf snprintf_l vsnprintf vsnprintf_l asprintf asprintf_l vasprintf vasprintf_l; do
        if ! awk -v sym="$sym" '
            $1=="_" sym && $2=="T" { impl=$3; implsize=$4 }
            $1==sym && $2=="W" { alias=$3; aliassize=$4 }
            END { exit !(impl!="" && implsize!="" && implsize!="0" &&
                alias==impl && aliassize==implsize) }
        ' "$work/symbols"; then
            printf 'FAIL: ELF%s formatting stage: expected identical %s/_%s aliases\n' \
                "$bits" "$sym" "$sym" >&2
            awk -v sym="$sym" '$1==sym || $1=="_" sym {print "observed:", $0}' \
                "$work/symbols" >&2
            exit 1
        fi
    done
    for sym in main _libc_init format_number format_v format_allocated format_allocated_v; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    # Formatting is linked, but native locale, dtoa, allocator and file
    # syscall support are still dependencies, not host substitutes.
    for sym in _exit malloc realloc free _read write _lseek close __dtoa _lc_global_locale; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    "${READELF:-readelf}" -sW "$work/format-program.$bits.o" > "$work/elf-symbols"
    require_stream_object_size "$work/elf-symbols" stream_offset_layout 8
    for sym in environ optarg __cleanup stream_size_layout; do
        require_stream_object_size "$work/elf-symbols" "$sym" "$width"
    done
    "${READELF:-readelf}" -n "$work/format-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native buffer and allocated-string formatting partial link"

    # Resolve the current-locale reference against actual native locale
    # objects rather than a host locale or a synthetic replacement.
    for obj in global_locale localeconv nl_langinfo; do
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/locale \
            -c "lib/libc/locale/$obj.c" -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/locale-client.c" <<'EOF'
#include <sys/types.h>
#include <locale.h>
#include <langinfo.h>
#include "setlocale_local.h"

unsigned char locale_layout[sizeof(struct _locale)];
unsigned char locale_cache_layout[sizeof(struct _locale_cache_t)];
unsigned char locale_handle_layout[sizeof(locale_t)];

struct lconv *
read_locale_data(void)
{
    return localeconv();
}

struct lconv *
read_locale_data_l(locale_t loc)
{
    return localeconv_l(loc);
}

char *
read_decimal_char(void)
{
    return nl_langinfo(RADIXCHAR);
}

char *
read_decimal_char_l(locale_t loc)
{
    return nl_langinfo_l(RADIXCHAR, loc);
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -isystem "$builtin_inc" \
        -Ilib/libc/locale -c "$work/locale-client.c" -o "$work/locale-client.$bits.o"
    check_object "$work/locale-client.$bits.o"
    "${NM:-nm}" -u -P "$work/locale-client.$bits.o" > "$work/locale-imports"
    for sym in localeconv localeconv_l nl_langinfo nl_langinfo_l; do
        require_stream_symbol "$work/locale-imports" U "$sym"
    done
    "$target_ld" -m "$ldmodel" -r "$work/format-program.$bits.o" \
        "$work/libc-global_locale.$bits.o" "$work/libc-localeconv.$bits.o" \
        "$work/libc-nl_langinfo.$bits.o" "$work/locale-client.$bits.o" \
        -o "$work/locale-program.$bits.o"
    check_object "$work/locale-program.$bits.o"
    "${NM:-nm}" -g -P "$work/locale-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init localeconv localeconv_l nl_langinfo _nl_langinfo_l \
        read_locale_data read_locale_data_l read_decimal_char read_decimal_char_l; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    require_stream_symbol "$work/symbols" W nl_langinfo_l
    require_stream_symbol "$work/symbols" D _lc_global_locale
    # The locale data link has not yet qualified character conversion,
    # error strings, number conversion, allocation or file syscalls.
    for sym in _exit malloc realloc free _read write _lseek close __dtoa _DefaultRuneLocale __sys_errlist14; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    "${READELF:-readelf}" -sW "$work/locale-program.$bits.o" > "$work/elf-symbols"
    if ! awk '
        $4=="OBJECT" && $7!="UND" {
            if ($8=="locale_layout") loc=$3
            if ($8=="locale_cache_layout") cache=$3
            if ($8=="_lc_global_locale") global=$3
            if ($8=="_lc_C_locale") c_loc=$3
            if ($8=="_C_cache") c_cache=$3
        }
        END { exit !(loc>0 && cache>0 && global==loc &&
            c_loc==loc && c_cache==cache) }
    ' "$work/elf-symbols"; then
        printf 'FAIL: ELF%s locale stage: target locale and cache layouts differ\n' "$bits" >&2
        awk '$8=="locale_layout" || $8=="locale_cache_layout" || $8=="_lc_global_locale" || $8=="_lc_C_locale" || $8=="_C_cache"' "$work/elf-symbols" >&2
        exit 1
    fi
    require_stream_object_size "$work/elf-symbols" stream_offset_layout 8
    for sym in environ optarg __cleanup stream_size_layout locale_handle_layout; do
        require_stream_object_size "$work/elf-symbols" "$sym" "$width"
    done
    "${READELF:-readelf}" -n "$work/locale-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native locale data and query partial link"

    # Resolve the current-locale reference to the actual checked-in
    # historical public error table without changing its size or messages.
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
        -isystem "$builtin_inc" -Ilib/libc/include -c lib/libc/gen/errlist.c \
        -o "$work/libc-errlist.$bits.o"
    check_object "$work/libc-errlist.$bits.o"
    cat > "$work/errno-table-client.c" <<'EOF'
#include <errno.h>

const char *
ordinary_errno_message(void)
{
    return sys_errlist[EINVAL];
}

int
ordinary_errno_count(void)
{
    return sys_nerr;
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -isystem "$builtin_inc" \
        -c "$work/errno-table-client.c" -o "$work/errno-table-client.$bits.o"
    check_object "$work/errno-table-client.$bits.o"
    "${NM:-nm}" -u -P "$work/errno-table-client.$bits.o" > "$work/errno-table-imports"
    for sym in __sys_errlist14 __sys_nerr14; do
        require_stream_symbol "$work/errno-table-imports" U "$sym"
    done
    "$target_ld" -m "$ldmodel" -r "$work/locale-program.$bits.o" \
        "$work/libc-errlist.$bits.o" "$work/errno-table-client.$bits.o" \
        -o "$work/errno-table-program.$bits.o"
    check_object "$work/errno-table-program.$bits.o"
    "${NM:-nm}" -g -P "$work/errno-table-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init ordinary_errno_message ordinary_errno_count; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    require_stream_symbol "$work/symbols" D __sys_errlist14
    require_stream_symbol "$work/symbols" R __sys_nerr14
    "${READELF:-readelf}" -sW "$work/errno-table-program.$bits.o" > "$work/elf-symbols"
    require_stream_object_size "$work/elf-symbols" __sys_nerr14 4
    require_stream_object_size "$work/elf-symbols" __sys_errlist14 "$width"
    require_stream_object_size "$work/elf-symbols" errlist "$((99 * width))"
    require_stream_object_size "$work/elf-symbols" stream_offset_layout 8
    for sym in environ optarg __cleanup stream_size_layout locale_handle_layout; do
        require_stream_object_size "$work/elf-symbols" "$sym" "$width"
    done
    for sym in _exit malloc realloc free _read write _lseek close __dtoa _DefaultRuneLocale; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    "${READELF:-readelf}" -n "$work/errno-table-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native historical errno table and locale partial link"

    # Resolve the C locale's default rune object with the actual native
    # table and multibyte-size variables. Character conversion data and
    # implementation remain unresolved at this stage.
    for obj in runetable __mb_cur_max; do
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/locale \
            -Ilib/libc/citrus -c "lib/libc/locale/$obj.c" \
            -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/rune-client.c" <<'EOF'
#include <sys/types.h>
#include <stdlib.h>
#include <locale.h>
#include "runetype_local.h"

unsigned char rune_layout[sizeof(_RuneLocale)];
unsigned char mb_limit_layout[sizeof(size_t)];

const _RuneLocale *
ordinary_default_rune(void)
{
    return &_DefaultRuneLocale;
}

size_t
ordinary_mb_limit(void)
{
    return MB_CUR_MAX;
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -isystem "$builtin_inc" \
        -Ilib/libc/locale -c "$work/rune-client.c" -o "$work/rune-client.$bits.o"
    check_object "$work/rune-client.$bits.o"
    "${NM:-nm}" -u -P "$work/rune-client.$bits.o" > "$work/rune-imports"
    for sym in _DefaultRuneLocale __mb_cur_max; do
        require_stream_symbol "$work/rune-imports" U "$sym"
    done
    "$target_ld" -m "$ldmodel" -r "$work/errno-table-program.$bits.o" \
        "$work/libc-runetable.$bits.o" "$work/libc-__mb_cur_max.$bits.o" \
        "$work/rune-client.$bits.o" -o "$work/rune-program.$bits.o"
    check_object "$work/rune-program.$bits.o"
    "${NM:-nm}" -g -P "$work/rune-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init ordinary_default_rune ordinary_mb_limit; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    for sym in __mb_cur_max __mb_len_max_runtime; do
        require_stream_symbol "$work/symbols" D "$sym"
    done
    for sym in _exit malloc realloc free _read write _lseek close __dtoa \
        _citrus_ctype_default _C_ctype_tab_ _C_tolower_tab_ _C_toupper_tab_; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    "${READELF:-readelf}" -sW "$work/rune-program.$bits.o" > "$work/elf-symbols"
    if ! awk '
        $4=="OBJECT" && $7!="UND" {
            if ($8=="rune_layout") layout=$3
            if ($8=="_DefaultRuneLocale" && $6=="HIDDEN") table=$3
        }
        END { exit !(layout>0 && table==layout) }
    ' "$work/elf-symbols"; then
        printf 'FAIL: ELF%s rune stage: default rune object layout or visibility\n' "$bits" >&2
        awk '$8=="rune_layout" || $8=="_DefaultRuneLocale"' "$work/elf-symbols" >&2
        exit 1
    fi
    require_stream_object_size "$work/elf-symbols" __sys_nerr14 4
    require_stream_object_size "$work/elf-symbols" errlist "$((99 * width))"
    require_stream_object_size "$work/elf-symbols" stream_offset_layout 8
    for sym in __sys_errlist14 environ optarg __cleanup stream_size_layout \
        locale_handle_layout mb_limit_layout __mb_cur_max __mb_len_max_runtime; do
        require_stream_object_size "$work/elf-symbols" "$sym" "$width"
    done
    "${READELF:-readelf}" -n "$work/rune-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native default rune object and multibyte size partial link"

    # Resolve ordinary static C locale classification and case conversion
    # through the existing libc tables and public target ctype.h inlines.
    # Shared libc guard-page policy and character conversion are not
    # exercised here.
    for obj in ctype_ tolower_ toupper_; do
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/locale \
            -c "lib/libc/gen/$obj.c" -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/ctype-client.c" <<'EOF'
#include <ctype.h>

int
ordinary_ctype(unsigned char c)
{
    return !!isalpha(c) + !!isdigit(c) + !!isspace(c);
}

int
ordinary_lower(unsigned char c)
{
    return tolower(c);
}

int
ordinary_upper(unsigned char c)
{
    return toupper(c);
}
EOF
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -isystem "$builtin_inc" \
        -c "$work/ctype-client.c" -o "$work/ctype-client.$bits.o"
    check_object "$work/ctype-client.$bits.o"
    "${NM:-nm}" -u -P "$work/ctype-client.$bits.o" > "$work/ctype-imports"
    for sym in _ctype_tab_ _tolower_tab_ _toupper_tab_; do
        require_stream_symbol "$work/ctype-imports" U "$sym"
    done
    "$target_ld" -m "$ldmodel" -r "$work/rune-program.$bits.o" \
        "$work/libc-ctype_.$bits.o" "$work/libc-tolower_.$bits.o" \
        "$work/libc-toupper_.$bits.o" "$work/ctype-client.$bits.o" \
        -o "$work/ctype-program.$bits.o"
    check_object "$work/ctype-program.$bits.o"
    "${NM:-nm}" -g -P "$work/ctype-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init ordinary_ctype ordinary_lower ordinary_upper; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    for sym in _C_ctype_tab_ _C_tolower_tab_ _C_toupper_tab_; do
        require_stream_symbol "$work/symbols" R "$sym"
    done
    for sym in _ctype_tab_ _tolower_tab_ _toupper_tab_; do
        require_stream_symbol "$work/symbols" D "$sym"
    done
    for sym in _exit malloc realloc free _read write _lseek close __dtoa \
        _citrus_ctype_default; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    "${READELF:-readelf}" -sW "$work/ctype-program.$bits.o" > "$work/elf-symbols"
    # The static tables contain EOF plus all 256 ordinary byte values.
    for sym in _C_ctype_tab_ _C_tolower_tab_ _C_toupper_tab_; do
        require_stream_object_size "$work/elf-symbols" "$sym" 514
    done
    for sym in _ctype_tab_ _tolower_tab_ _toupper_tab_ environ optarg \
        __cleanup stream_size_layout locale_handle_layout __mb_cur_max \
        __mb_len_max_runtime __sys_errlist14; do
        require_stream_object_size "$work/elf-symbols" "$sym" "$width"
    done
    require_stream_object_size "$work/elf-symbols" __sys_nerr14 4
    require_stream_object_size "$work/elf-symbols" stream_offset_layout 8
    "${READELF:-readelf}" -n "$work/ctype-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native static C locale character tables partial link"
    # Resolve the actual non-dynamic C locale provider, rather than a stub.
    # These imported sources mark intentionally unused callback arguments.
    for obj in citrus_ctype citrus_none; do
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -Wno-unused-parameter \
            -fPIC -D_LIBC -isystem "$builtin_inc" -Ilib/libc/include \
            -Ilib/libc/citrus -c "lib/libc/citrus/$obj.c" \
            -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/citrus-client.c" <<'EOF_CLIENT'
#include <sys/types.h>
#include <assert.h>
#include <wchar.h>
#include "citrus_module.h"
#include "citrus_ctype.h"

unsigned char citrus_layout[sizeof(_citrus_ctype_rec_t)];
unsigned char citrus_ops_layout[sizeof(_citrus_ctype_ops_rec_t)];

unsigned
ordinary_citrus_limit(void)
{
    return _citrus_ctype_get_mb_cur_max(&_citrus_ctype_default);
}

int
ordinary_citrus_ascii(wchar_t *out, size_t *count)
{
    return _citrus_ctype_mbrtowc(&_citrus_ctype_default, out, "A", 1, NULL, count);
}
EOF_CLIENT
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -isystem "$builtin_inc" \
        -Ilib/libc/citrus -c "$work/citrus-client.c" -o "$work/citrus-client.$bits.o"
    check_object "$work/citrus-client.$bits.o"
    "${NM:-nm}" -u -P "$work/citrus-client.$bits.o" > "$work/citrus-imports"
    require_stream_symbol "$work/citrus-imports" U _citrus_ctype_default
    "$target_ld" -m "$ldmodel" -r "$work/ctype-program.$bits.o" \
        "$work/libc-citrus_ctype.$bits.o" "$work/libc-citrus_none.$bits.o" \
        "$work/citrus-client.$bits.o" -o "$work/citrus-program.$bits.o"
    check_object "$work/citrus-program.$bits.o"
    "${NM:-nm}" -g -P "$work/citrus-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init ordinary_citrus_limit ordinary_citrus_ascii \
        _citrus_ctype_open _citrus_ctype_close; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    for sym in _citrus_ctype_default _citrus_NONE_ctype_ops _citrus_NONE_stdenc_ops; do
        require_stream_symbol "$work/symbols" D "$sym"
    done
    for sym in _exit malloc realloc free _read write _lseek close __dtoa; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    "${READELF:-readelf}" -sW "$work/citrus-program.$bits.o" > "$work/elf-symbols"
    awk '
        $4=="OBJECT" && $7!="UND" {
            if ($8=="citrus_layout") layout=$3
            if ($8=="citrus_ops_layout") opslayout=$3
            if ($8=="_citrus_ctype_default") actual=$3
            if ($8=="_citrus_NONE_ctype_ops") ops=$3
        }
        END { exit !(layout>0 && opslayout>0 && actual==layout && ops==opslayout) }
    ' "$work/elf-symbols"
    for sym in _C_ctype_tab_ _C_tolower_tab_ _C_toupper_tab_; do
        require_stream_object_size "$work/elf-symbols" "$sym" 514
    done
    for sym in _ctype_tab_ _tolower_tab_ _toupper_tab_ environ optarg \
        __cleanup stream_size_layout locale_handle_layout __mb_cur_max \
        __mb_len_max_runtime __sys_errlist14; do
        require_stream_object_size "$work/elf-symbols" "$sym" "$width"
    done
    require_stream_object_size "$work/elf-symbols" __sys_nerr14 4
    require_stream_object_size "$work/elf-symbols" stream_offset_layout 8
    "${READELF:-readelf}" -n "$work/citrus-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits static native Citrus default locale provider partial link"

    # Resolve the real shared libc string comparison used by Citrus'
    # static default-locale selection, not a host or dummy provider.
    "${NM:-nm}" -u -P "$work/libc-citrus_ctype.$bits.o" > "$work/strcmp-imports"
    require_stream_symbol "$work/strcmp-imports" U strcmp
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
        -isystem "$builtin_inc" -Ilib/libc/include \
        -c common/lib/libc/string/strcmp.c -o "$work/libc-strcmp.$bits.o"
    check_object "$work/libc-strcmp.$bits.o"
    cat > "$work/strcmp-client.c" <<'EOF_CLIENT'
#include <string.h>

int
ordinary_compare(const char *a, const char *b)
{
    return strcmp(a, b);
}
EOF_CLIENT
    compile -O2 -std=gnu99 -Wall -Wextra -Werror \
        -c "$work/strcmp-client.c" -o "$work/strcmp-client.$bits.o"
    check_object "$work/strcmp-client.$bits.o"
    "${NM:-nm}" -u -P "$work/strcmp-client.$bits.o" > "$work/strcmp-imports"
    require_stream_symbol "$work/strcmp-imports" U strcmp
    "$target_ld" -m "$ldmodel" -r "$work/citrus-program.$bits.o" \
        "$work/libc-strcmp.$bits.o" "$work/strcmp-client.$bits.o" \
        -o "$work/comparison-program.$bits.o"
    check_object "$work/comparison-program.$bits.o"
    "${NM:-nm}" -g -P "$work/comparison-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init ordinary_compare strcmp _citrus_ctype_open \
        _citrus_ctype_close; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    for sym in _exit malloc realloc free _read write _lseek close __dtoa; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    "${READELF:-readelf}" -sW "$work/comparison-program.$bits.o" > "$work/elf-symbols"
    for sym in _C_ctype_tab_ _C_tolower_tab_ _C_toupper_tab_; do
        require_stream_object_size "$work/elf-symbols" "$sym" 514
    done
    for sym in _ctype_tab_ _tolower_tab_ _toupper_tab_ environ optarg \
        __cleanup stream_size_layout locale_handle_layout __mb_cur_max \
        __mb_len_max_runtime __sys_errlist14; do
        require_stream_object_size "$work/elf-symbols" "$sym" "$width"
    done
    require_stream_object_size "$work/elf-symbols" __sys_nerr14 4
    require_stream_object_size "$work/elf-symbols" stream_offset_layout 8
    "${READELF:-readelf}" -n "$work/comparison-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native Citrus string comparison provider partial link"

    # Compile the actual public conversion surface from the existing
    # libc locale source manifest, using the target mbstate_t ABI and
    # the native Citrus provider already linked above.
    for obj in multibyte_c90 multibyte_amd1; do
        compile -O2 -std=gnu11 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/locale \
            -Ilib/libc/citrus -c "lib/libc/locale/$obj.c" \
            -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/multibyte-client.c" <<'EOF_CLIENT'
#include <stdlib.h>
#include <wchar.h>

char mbstate_layout[sizeof(mbstate_t)];
char wchar_layout[sizeof(wchar_t)];

int
ordinary_plain_conversion(void)
{
    mbstate_t state = {0};
    wchar_t wc;
    char text[8];
    if (mbrtowc(&wc, "A", 1, &state) != 1 || !mbsinit(&state)) return -1;
    if (wcrtomb(text, wc, &state) != 1) return -1;
    return text[0] == 'A' ? 0 : -1;
}
EOF_CLIENT
    compile -O2 -std=gnu11 -Wall -Wextra -Werror \
        -c "$work/multibyte-client.c" -o "$work/multibyte-client.$bits.o"
    check_object "$work/multibyte-client.$bits.o"
    "${NM:-nm}" -u -P "$work/multibyte-client.$bits.o" > "$work/mb-imports"
    for sym in mbrtowc mbsinit wcrtomb; do
        require_stream_symbol "$work/mb-imports" U "$sym"
    done
    "$target_ld" -m "$ldmodel" -r "$work/comparison-program.$bits.o" \
        "$work/libc-multibyte_c90.$bits.o" "$work/libc-multibyte_amd1.$bits.o" \
        "$work/multibyte-client.$bits.o" -o "$work/multibyte-program.$bits.o"
    check_object "$work/multibyte-program.$bits.o"
    "${NM:-nm}" -g -P "$work/multibyte-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init ordinary_plain_conversion strcmp \
        mblen mbstowcs mbtowc wcstombs wcsnrtombs wctomb mbrlen mbrtowc \
        mbsinit mbsrtowcs mbsnrtowcs wcrtomb wcsrtombs btowc wctob \
        _mb_cur_max_l mblen_l mbstowcs_l mbtowc_l wcstombs_l wcsnrtombs_l \
        wctomb_l mbrlen_l mbrtowc_l mbsinit_l mbsrtowcs_l mbsnrtowcs_l \
        wcrtomb_l wcsrtombs_l btowc_l wctob_l; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    for sym in _exit malloc realloc free _read write _lseek close __dtoa; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    "${READELF:-readelf}" -sW "$work/multibyte-program.$bits.o" > "$work/elf-symbols"
    require_stream_object_size "$work/elf-symbols" mbstate_layout 128
    require_stream_object_size "$work/elf-symbols" wchar_layout 4
    for sym in environ optarg __cleanup locale_handle_layout; do
        require_stream_object_size "$work/elf-symbols" "$sym" "$width"
    done
    "${READELF:-readelf}" -n "$work/multibyte-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native public multibyte conversion surface partial link"

    # Resolve stdio's real decimal conversion provider with the production
    # gdtoa source subset and each architecture's existing rounding layout.
    # Honor_FLT_ROUNDS comes from gdtoa/Makefile.inc; the floating-point
    # environment and allocator remain separate runtime dependencies.
    for obj in dtoa dmisc misc; do
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -DHonor_FLT_ROUNDS -isystem "$builtin_inc" -Ilib/libc/include \
            -Ilib/libc/gdtoa -Ilib/libc/locale "-Ilib/libc/arch/$model/gdtoa" \
            -c "lib/libc/gdtoa/$obj.c" -o "$work/libc-gdtoa-$obj.$bits.o"
        check_object "$work/libc-gdtoa-$obj.$bits.o"
    done
    # Form an actual archive, with ordinary demand-based extraction
    # rather than supplying all objects to the linker unconditionally.
    "$target_ar" crD "$work/libgdtoa.$bits.a" \
        "$work/libc-gdtoa-dtoa.$bits.o" "$work/libc-gdtoa-dmisc.$bits.o" \
        "$work/libc-gdtoa-misc.$bits.o"
    "$target_ranlib" -D "$work/libgdtoa.$bits.a"
    "$target_ar" t "$work/libgdtoa.$bits.a" > "$work/archive-members"
    printf '%s\n' "libc-gdtoa-dtoa.$bits.o" "libc-gdtoa-dmisc.$bits.o" \
        "libc-gdtoa-misc.$bits.o" > "$work/archive-want"
    cmp "$work/archive-want" "$work/archive-members"
    "$target_ld" -m "$ldmodel" -r "$work/multibyte-program.$bits.o" \
        "$work/libgdtoa.$bits.a" -o "$work/decimal-program.$bits.o"
    check_object "$work/decimal-program.$bits.o"
    "${NM:-nm}" -g -P "$work/decimal-program.$bits.o" > "$work/symbols"
    for sym in main _libc_init vfprintf __dtoa __freedtoa __Balloc_D2A \
        __Bfree_D2A __quorem_D2A; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    for sym in _exit malloc realloc free _read write _lseek close; do
        require_stream_symbol "$work/symbols" U "$sym"
    done
    require_stream_symbol "$work/symbols" w fegetround
    "${READELF:-readelf}" -sW "$work/decimal-program.$bits.o" > "$work/elf-symbols"
    require_stream_object_size "$work/elf-symbols" __dtoa_result_D2A "$width"
    "${READELF:-readelf}" -n "$work/decimal-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    if [ -n "$target_readelf" ]; then
        "$target_readelf" -h "$work/decimal-program.$bits.o" > "$work/minix-elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/minix-elf"
        grep -Eq "Machine:[[:space:]]+$machine" "$work/minix-elf"
        grep -Eq "Type:[[:space:]]+REL" "$work/minix-elf"
        "$target_readelf" -n "$work/decimal-program.$bits.o" > "$work/minix-notes"
        grep -Eq 'Minix[[:space:]]+0x00000004' "$work/minix-notes"
    fi
    echo "PASS: ELF$bits native decimal archive demand-based partial link"

    # libm/Makefile selects arch/x86_64 first for amd64 and arch/i387
    # for i386. Verify weak gdtoa dependency does not alone pull its
    # provider from a real archive, but a normal public reference does.
    case "$bits" in 32) fenv_arch=i387;; 64) fenv_arch=x86_64;; esac
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC \
        -isystem "$builtin_inc" -Ilib/libm/src \
        -c "lib/libm/arch/$fenv_arch/fenv.c" -o "$work/fenv.$bits.o"
    check_object "$work/fenv.$bits.o"
    "$target_ar" crD "$work/libm-fenv.$bits.a" "$work/fenv.$bits.o"
    "$target_ranlib" -D "$work/libm-fenv.$bits.a"
    "$target_ld" -m "$ldmodel" -r "$work/decimal-program.$bits.o" \
        "$work/libm-fenv.$bits.a" -o "$work/weak-fenv.$bits.o"
    "${NM:-nm}" -g -P "$work/weak-fenv.$bits.o" > "$work/symbols"
    require_stream_symbol "$work/symbols" w fegetround
    cat > "$work/round-client.c" <<'EOF_ROUND'
#include <fenv.h>
int ordinary_round_mode(void) { return fegetround(); }
EOF_ROUND
    compile -O2 -std=gnu99 -Wall -Wextra -Werror \
        -c "$work/round-client.c" -o "$work/round-client.$bits.o"
    "$target_ld" -m "$ldmodel" -r "$work/decimal-program.$bits.o" \
        "$work/round-client.$bits.o" "$work/libm-fenv.$bits.a" \
        -o "$work/round-program.$bits.o"
    check_object "$work/round-program.$bits.o"
    "${NM:-nm}" -g -P "$work/round-program.$bits.o" > "$work/symbols"
    for sym in __dtoa __freedtoa ordinary_round_mode _fegetround _fesetround; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    require_stream_symbol "$work/symbols" W fegetround
    require_stream_symbol "$work/symbols" W fesetround
    awk '$1=="fegetround" {a=$3} $1=="_fegetround" {b=$3} END {exit !(a!="" && a==b)}' "$work/symbols"
    "${READELF:-readelf}" -sW "$work/round-program.$bits.o" > "$work/elf-symbols"
    require_stream_object_size "$work/elf-symbols" __fe_dfl_env 32
    "${READELF:-readelf}" -n "$work/round-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits actual libm fenv archive demand and weak-link contract"

    # Resolve stdio's ordinary integer conversion dependency from the
    # production stdlib manifest, preserving native intmax_t and long.
    set --
    for obj in strtoi strtou strtoimax strtoumax; do
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/locale \
            -Icommon/lib/libc/stdlib -c "common/lib/libc/stdlib/$obj.c" \
            -o "$work/libc-int-$obj.$bits.o"
        check_object "$work/libc-int-$obj.$bits.o"
        set -- "$@" "$work/libc-int-$obj.$bits.o"
    done
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
        -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/locale \
        -Icommon/lib/libc/stdlib -c lib/libc/stdlib/strtol.c -o "$work/libc-int-strtol.$bits.o"
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
        -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/locale \
        -c lib/libc/gen/isctype.c -o "$work/libc-int-isctype.$bits.o"
    check_object "$work/libc-int-strtol.$bits.o"
    check_object "$work/libc-int-isctype.$bits.o"
    cat > "$work/int-client.c" <<'EOF_INT'
#include <stdlib.h>
#include <inttypes.h>
char integer_max_width[sizeof(intmax_t)];
char integer_long_width[sizeof(long)];
intmax_t ordinary_integer(void)
{
    int error;
    return strtoi("42", NULL, 10, 0, 100, &error) +
        (intmax_t)strtoumax("123", NULL, 10) + strtol("42", NULL, 10);
}
EOF_INT
    compile -O2 -std=gnu99 -Wall -Wextra -Werror \
        -c "$work/int-client.c" -o "$work/int-client.$bits.o"
    "$target_ld" -m "$ldmodel" -r "$work/round-program.$bits.o" \
        "$@" "$work/libc-int-strtol.$bits.o" "$work/libc-int-isctype.$bits.o" \
        "$work/int-client.$bits.o" -o "$work/integer-program.$bits.o"
    check_object "$work/integer-program.$bits.o"
    "${NM:-nm}" -g -P "$work/integer-program.$bits.o" > "$work/symbols"
    for sym in strtoi strtou strtoimax strtoumax strtoi_l strtou_l strtoimax_l strtoumax_l; do
        require_stream_symbol "$work/symbols" T "_$sym"
        require_stream_symbol "$work/symbols" W "$sym"
        awk -v sym="$sym" '$1==sym {a=$3} $1=="_"sym {b=$3} END {exit !(a!="" && a==b)}' "$work/symbols"
    done
    for sym in strtol strtol_l ordinary_integer; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    "${READELF:-readelf}" -sW "$work/integer-program.$bits.o" > "$work/elf-symbols"
    require_stream_object_size "$work/elf-symbols" integer_max_width 8
    require_stream_object_size "$work/elf-symbols" integer_long_width "$width"
    "${READELF:-readelf}" -n "$work/integer-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits actual native integer conversion providers and ABI widths"

    # Native lightweight formatting resolves the actual isctype dependency.
    "${NM:-nm}" -u -P "$work/libc-int-isctype.$bits.o" > "$work/ss-imports"
    require_stream_symbol "$work/ss-imports" U _snprintf_ss
    for obj in snprintf_ss vsnprintf_ss; do
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -D_LIBC \
            -isystem "$builtin_inc" -Ilib/libc/include -Ilib/libc/stdio \
            -c "lib/libc/stdio/$obj.c" -o "$work/libc-$obj.$bits.o"
        check_object "$work/libc-$obj.$bits.o"
    done
    cat > "$work/ss-client.c" <<'EOF_SS'
#include <stdio.h>
#include <stdarg.h>
#include <inttypes.h>
int ordinary_ss(char *out, size_t n)
{
    return snprintf_ss(out, n, "%s %jd", "MINIX", (intmax_t)42);
}
int ordinary_ss_v(char *out, size_t n, const char *fmt, ...)
{
    va_list ap;
    int rc;
    va_start(ap, fmt);
    rc = vsnprintf_ss(out, n, fmt, ap);
    va_end(ap);
    return rc;
}
EOF_SS
    compile -O2 -std=gnu99 -Wall -Wextra -Werror -isystem "$builtin_inc" \
        -c "$work/ss-client.c" -o "$work/ss-client.$bits.o"
    "$target_ld" -m "$ldmodel" -r "$work/integer-program.$bits.o" \
        "$work/libc-snprintf_ss.$bits.o" "$work/libc-vsnprintf_ss.$bits.o" \
        "$work/ss-client.$bits.o" -o "$work/lightweight-format-program.$bits.o"
    check_object "$work/lightweight-format-program.$bits.o"
    "${NM:-nm}" -g -P "$work/lightweight-format-program.$bits.o" > "$work/symbols"
    for sym in snprintf_ss vsnprintf_ss; do
        require_stream_symbol "$work/symbols" T "_$sym"
        require_stream_symbol "$work/symbols" W "$sym"
        awk -v sym="$sym" '$1==sym {a=$3; as=$4} $1=="_"sym {b=$3; bs=$4} END {exit !(a!="" && a==b && as!="" && as!="0" && as==bs)}' "$work/symbols"
    done
    for sym in ordinary_ss ordinary_ss_v main _libc_init; do
        require_stream_symbol "$work/symbols" T "$sym"
    done
    "${READELF:-readelf}" -sW "$work/lightweight-format-program.$bits.o" > "$work/elf-symbols"
    require_stream_object_size "$work/elf-symbols" integer_max_width 8
    require_stream_object_size "$work/elf-symbols" integer_long_width "$width"
    "${READELF:-readelf}" -n "$work/lightweight-format-program.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    echo "PASS: ELF$bits native lightweight stdio formatter providers and public aliases"

    # Host-only smoke of the exact native ELF64 provider; rename the public
    # symbol to avoid interposing on the host C runtime's strcmp.
    if [ "$bits" = 64 ]; then
        "${OBJCOPY:-objcopy}" --redefine-sym strcmp=minix_fixture_strcmp \
            "$work/libc-strcmp.64.o" "$work/strcmp-host.64.o"
        "${NM:-nm}" -g -P "$work/strcmp-host.64.o" > "$work/symbols"
        require_stream_symbol "$work/symbols" T minix_fixture_strcmp
        cat > "$work/strcmp-host.c" <<'EOF_HOST'
#include <assert.h>

extern int minix_fixture_strcmp(const char *, const char *);

int
main(void)
{
    assert(minix_fixture_strcmp("", "") == 0);
    assert(minix_fixture_strcmp("C", "C") == 0);
    assert(minix_fixture_strcmp("C", "POSIX") < 0);
    assert(minix_fixture_strcmp("POSIX", "C") > 0);
    assert(minix_fixture_strcmp("file", "filename") < 0);
    assert(minix_fixture_strcmp("filename", "file") > 0);
    assert(minix_fixture_strcmp("zaba", "\xC5\xBE" "aba") < 0);
    assert(minix_fixture_strcmp("\xC5\xBE" "aba", "zaba") > 0);
    assert(minix_fixture_strcmp("\xC5\xBE" "aba", "\xC5\xBE" "aba") == 0);
    return 0;
}
EOF_HOST
        "${CC:-cc}" -m64 -std=c99 -O2 -Wall -Wextra -Werror -fno-builtin \
            "$work/strcmp-host.c" "$work/strcmp-host.64.o" -o "$work/strcmp-host"
        "$work/strcmp-host"
        echo "PASS: native amd64 host ordinary string comparison fixtures"
    fi


    if [ "$bits" = 32 ]; then
        compile -O2 -std=gnu99 -Wall -Wextra -Werror -fPIC -DMCRT0 \
            -c lib/csu/common/crt0-common.c -o "$work/gcrt0-common.32.o"
        "$target_ld" -m "$ldmodel" -r "$work/start.32.o" "$work/gcrt0-common.32.o" \
            -o "$work/gcrt0.32.o"
        check_object "$work/gcrt0.32.o"
        "${NM:-nm}" -u -P "$work/gcrt0.32.o" > "$work/profile-imports"
        for symbol in monstartup _mcleanup; do
            awk -v sym="$symbol" '$1==sym && $2=="U" {ok=1} END {exit !ok}' "$work/profile-imports"
        done
        echo "PASS: ELF32 existing profiling startup object preserved"
    fi
done
echo "AMD64 profiling startup and complete guest executable link are not qualified."
