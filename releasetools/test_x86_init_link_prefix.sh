#!/bin/sh
# Compile real applications and selected production library objects.
# Host-model static links do not demonstrate guest execution.
set -eu
[ "$#" -eq 3 ] || [ "$#" -eq 5 ] || {
    echo "usage: $0 NBMAKE STAGED_HEADERS 32|64 [NBYACC NBLEX]" >&2; exit 2;
}
case "${X86_STARTUP_UTILITIES:-no}" in
    no) ;;
    yes) test "${X86_LOGIN_ROOT:-no}" = yes && test "$3" = 64 || exit 2;;
    *) exit 2;;
esac
case "${X86_INSTALL_UTILITIES:-no}" in
    no) ;;
    yes) test "${X86_STARTUP_UTILITIES:-no}" = yes && test "$3" = 64 || exit 2;;
    *) exit 2;;
esac
session_cflags=; session_ldflags=
case "${X86_LOGIN_ROOT:-no}" in
    no) ;;
    yes)
        test "${X86_INIT_SHELL:-no}" = yes || exit 2
        session_cflags="-ffunction-sections -fdata-sections"
        if [ "$3" = 64 ]; then
            # Static C-only qualification image. No asynchronous stack tracing.
            session_cflags="$session_cflags -fno-asynchronous-unwind-tables"
        fi
        session_ldflags=--gc-sections;;
    *) exit 2;;
esac
case "${X86_INIT_SHELL:-no}" in
    no) ;;
    yes) test "${X86_INIT_GETTY:-no}" = yes || { echo "Shell requires X86_INIT_GETTY=yes" >&2; exit 2; };;
    *) exit 2;;
esac
case "${X86_INIT_GETTY:-no}" in
    no) ;;
    yes) test "$#" -eq 5 || { echo "Getty qualification requires actual NetBSD host tools" >&2; exit 2; };;
    *) echo "X86_INIT_GETTY must be yes or no" >&2; exit 2;;
esac
nbyacc=; nblex=
if [ "$#" -eq 5 ]; then
    nbyacc=$(command -v "$4")
    nblex=$(command -v "$5")
    if [ -x "$(dirname "$nblex")/nbm4" ]; then
        M4=$(cd "$(dirname "$nblex")" && pwd -P)/nbm4; export M4
    fi
    case "$nbyacc" in /*) ;; *) nbyacc="$PWD/$nbyacc";; esac
    case "$nblex" in /*) ;; *) nblex="$PWD/$nblex";; esac
fi
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
bits=$3
case "$bits" in
    32) machine=i386; march=i386; emu=elf_i386; elf_machine="Intel 80386";;
    64) machine=amd64; march=x86_64; emu=elf_x86_64; elf_machine="Advanced Micro Devices X86-64";;
    *) exit 2;;
esac
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
test "$native_archive" = no
x86_archive_model
inc="$headers/ELF$bits"
grep -Fx "#define MINIX_IPC_CONFIG_PAYLOAD_BYTES $MINIX_IPC_PAYLOAD" "$inc/minix/ipc_abi_config.h" >/dev/null
# The compact service SDK omits these unchanged installed network headers.
# Supplement only named actual in-tree headers, never host headers.
# A complete target SDK takes precedence over this private include view.
for header in altq/if_altq.h net/bpf.h net/dlt.h net/ethertypes.h net/if.h net/if_arp.h net/if_ether.h net/if_media.h net/pfil.h netinet/in.h netinet6/in6.h; do
    if [ ! -f "$inc/$header" ]; then
        test -f "sys/$header"
        mkdir -p "$work/headers/${header%/*}"
        cp "sys/$header" "$work/headers/$header"
    fi
done
query()
{
    directory=$1; shift
    MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$directory" \
      MACHINE="$machine" MACHINE_ARCH="$march" NETBSDSRCDIR="$root" MAKECONF=/dev/null USETOOLS=no \
      MKARGON2=no MINIX_IPC_PAYLOAD="$MINIX_IPC_PAYLOAD" "$@"
}
opt=-O2
compile()
{
    # Host GCC may define _FORTIFY_SOURCE by default. Do not interpose
    # fortified libc wrapper definitions while compiling libc itself;
    # explicit application/library flags below still re-enable fortify.
    x86_archive_compile -U_FORTIFY_SOURCE -D__NetBSD__ -D_MINIX -nostdinc -I"$inc" -I"$work/headers" -isystem "$builtin" \
      -Iminix -Ilib/libc/include -Ilib/libc -Ilib/libc/locale -Ilib/csu/common -Icommon/lib/libc/stdlib \
      -fno-builtin -fno-common -fno-pie -fno-pic -fno-stack-protector \
      -std=gnu99 -Wformat -Werror $session_cflags "$opt" "$@"
}
# GNU ld distinguishes crtbegin/crtend by input filename. Check the
# final constructor arrays contain only non-null executable addresses,
# rather than legacy .ctors/.dtors zero or -1 sentinels.
check_static_arrays()
{
    elf=$1
    "${READELF:-readelf}" -SW "$elf" > "$work/array-sections"
    "${READELF:-readelf}" -lW "$elf" > "$work/array-segments"
    awk '$1=="LOAD" && $0~/[[:space:]]R E[[:space:]]/ {print $3,$6}' \
        "$work/array-segments" > "$work/array-exec"
    test -s "$work/array-exec"
    for array in .preinit_array .init_array .fini_array; do
        if ! awk -v name="$array" '{for(i=1;i<=NF;i++) if($i==name) found=1} END{exit !found}' "$work/array-sections"; then
            test "$array" != .init_array || return 1
            continue
        fi
        "${OBJCOPY:-objcopy}" --dump-section "$array=$work/array.raw" "$elf" "$work/array-copy"
        width=$((bits/8))
        test -s "$work/array.raw"
        test "$(( $(wc -c < "$work/array.raw") % width ))" -eq 0
        od -An -v -t "x$width" "$work/array.raw" | tr ' ' '\n' | sed '/^$/d' > "$work/array-entries"
        test -s "$work/array-entries"
        while IFS= read -r entry; do
            case "$entry" in
                00000000|0000000000000000|ffffffff|ffffffffffffffff)
                    echo "Invalid constructor sentinel in $elf $array" >&2
                    return 1;;
            esac
            found=no
            while read -r base length; do
                if [ "$((0x$entry))" -ge "$((base))" ] &&
                   [ "$((0x$entry - base))" -lt "$((length))" ]; then found=yes; fi
            done < "$work/array-exec"
            test "$found" = yes || {
                echo "Constructor outside executable segment in $elf $array" >&2
                return 1
            }
        done < "$work/array-entries"
        rm -f "$work/array.raw" "$work/array-copy"
    done
    echo "PASS: actual ELF$bits constructor and destructor arrays contain only executable addresses"
}
# Make the stack policy independent of GNU ld's historical default
# for legacy assembler objects missing a GNU-stack note. Reject missing,
# executable or ambiguous stack flags and WX load mappings in every final ELF.
check_static_segments()
{
    "${READELF:-readelf}" -lW "$1" > "$work/static-program-headers"
    awk '
        $1=="INTERP" || $1=="DYNAMIC" {bad=1}
        $1=="LOAD" || $1=="GNU_STACK" {
            flags=""
            for(i=7;i<NF;i++) flags=flags $i
            if ($1=="LOAD") {
                loads++
                if (flags ~ /W/ && flags ~ /E/) bad=1
            } else {
                stacks++
                if (flags!="RW") bad=1
            }
        }
        END {exit bad || loads<2 || stacks!=1}
    ' "$work/static-program-headers" || {
        echo "Invalid static program segment or stack flags: $1" >&2
        cat "$work/static-program-headers" >&2
        return 1
    }
    echo "PASS: actual ELF$bits static application has RW/NX stack and no WX load"
}
check_object()
{
    "${READELF:-readelf}" -h "$1" > "$work/header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
    grep -Eq 'Type:[[:space:]]+REL' "$work/header"
    grep -Eq "Machine:[[:space:]]+$elf_machine" "$work/header"
}
test "$(query sbin/init -V '${SRCS}')" = init.c
test "$(query sbin/init -V '${LDADD}')" = '-lutil -lcrypt'
query sbin/init -V '${CPPFLAGS}' > "$work/init-flags"
for def in MFS_DEV_IF_NO_CONSOLE SUPPORT_UTMP SUPPORT_UTMPX ALTSHELL SECURE CHROOT; do
    grep -F -- "-D$def" "$work/init-flags" >/dev/null
done
compile -D_FORTIFY_SOURCE=2 -DMFS_DEV_IF_NO_CONSOLE -DSUPPORT_UTMP -DSUPPORT_UTMPX \
    -DALTSHELL -DSECURE -DCHROOT -c sbin/init/init.c -o "$work/init.o"
check_object "$work/init.o"
query lib/libutil -V '${SRCS}' > "$work/util-raw"
tr ' ' '\n' < "$work/util-raw" > "$work/util-sources"
mkdir "$work/util" "$work/crypt" "$work/libc"
set --
for name in login_tty logout logoutx logwtmp logwtmpx; do
    test "$(grep -Fxc "$name.c" "$work/util-sources")" = 1
    obj="$work/util/$name.o"
    compile -DLIBC_SCCS -D_FORTIFY_SOURCE=2 -Ilib/libutil -c "lib/libutil/$name.c" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done
"$target_ar" rcs "$work/libutil-subset.a" "$@"
crypt_sources=$(query lib/libcrypt -V '${SRCS}')
test "$crypt_sources" = 'crypt.c md5crypt.c bcrypt.c crypt-sha1.c util.c pw_gensalt.c hmac_sha1.c'
set --; for name in $crypt_sources; do
    obj="$work/crypt/${name%.c}.o"
    case "$name" in crypt.c) extra=-Wno-stringop-overflow;; *) extra=;; esac
    # crypt.c uses the existing per-file GCC exception from libcrypt/Makefile.
    compile -D_FORTIFY_SOURCE=2 -include "$root/lib/libcrypt/namespace.h" $extra -Ilib/libcrypt -c "lib/libcrypt/$name" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done
"$target_ar" rcs "$work/libcrypt.a" "$@"
"$target_ld" -m "$emu" -r "$work/init.o" "$work/libutil-subset.a" "$work/libcrypt.a" -o "$work/init-prefix.rel"
nmtool=${NM:-nm}
imports()
{
    "$nmtool" -u -P "$1" > "$work/raw-symbols"
    awk '$2=="U"{print $1}' "$work/raw-symbols" | sort -u > "$2"
}
imports "$work/init-prefix.rel" "$work/before"
# Preserve the measured application import set. Optimize the additional
# libraries and userland for the fixed AMD64 boot payload budget.
if [ "${X86_INIT_SHELL:-no}" = yes ] && [ "$bits" = 64 ]; then
    opt=-Os
    if [ "${X86_LOGIN_ROOT:-no}" = yes ]; then opt=-Oz; fi
fi
# Query actual MINIX .PATH ordering. These two source names also occur
# in the inherited libc tree, but are not the production MINIX providers.
cat > "$work/gen-provider.mk" <<MAKE
ARCHDIR=$root/lib/libc/arch/$march
NETBSDSRCDIR=$root
__MINIX=yes
RUMPRUN=no
.include "$root/lib/libc/gen/Makefile.inc"
provider: raise.c getpass.c sysconf.c
	@printf '%s\n' \${.ALLSRC}
MAKE
"$nbmake" -r -f "$work/gen-provider.mk" -C "$root/lib/libc" MACHINE_ARCH="$march" provider > "$work/gen-provider"
printf '%s\n' "$root/minix/lib/libc/gen/raise.c" "$root/minix/lib/libc/gen/getpass.c" "$root/lib/libc/gen/sysconf.c" > "$work/gen-provider.expected"
cmp "$work/gen-provider.expected" "$work/gen-provider"
# Actual common NetBSD and MINIX wrapper sources, selected for init's
# normal dependencies. Do not call this subset a complete libc.
set --
for group in \
 'lib/libc/gen alarm execl execv getttyent getpwent utmp utmpx sleep time syslog sysctl sysctlbyname sysctlnametomib waitpid err errx warn verr verrx vwarn ctype_ siglist getprogname warnc warnx vwarnc verrc sysctlgetmibinfo xsyslog syslog_ss lockf vis usleep errlist _errno errno arc4random assert' \
 'minix/lib/libc/gen getpass raise' \
 'lib/libc/string strsignal __strsignal strtok strdup strerror strerror_r strerror_ss strtok_r' \
 'lib/libc/stdlib setenv getenv unsetenv atoi exit getopt _env strtol abort atexit reallocarr qsort malloc' \
 'lib/libc/stdio fparseln fclose fflush fopen fread fwrite rewind fprintf vasprintf vsnprintf vfprintf snprintf_ss vsnprintf_ss findfp fgetln fgetstr fseeko stdio flags makebuf refill wsetup fvwrite fwalk funopen' \
 'lib/libc/db/btree bt_close bt_conv bt_debug bt_delete bt_get bt_open bt_overflow bt_page bt_put bt_search bt_seq bt_split bt_utils' \
 'lib/libc/db/db db dbfile' \
 'lib/libc/db/hash hash hash_bigkey hash_buf hash_func hash_log2 hash_page ndbmdatum ndbm' \
 'lib/libc/db/mpool mpool' \
 'lib/libc/db/recno rec_close rec_delete rec_get rec_open rec_put rec_search rec_seq rec_utils' \
 'lib/libc/ssp fgets_chk memcpy_chk' \
 'common/lib/libc/string explicit_memset memcmp strlcat strlcpy strncpy strpbrk strcspn' \
 'common/lib/libc/stdlib strtoul strtoimax' \
 'common/lib/libc/md md5c' \
 'common/lib/libc/hash/sha1 sha1' \
 'lib/libc/termios tcgetattr tcsetattr' \
 'minix/lib/libc/sys access chdir chroot close dup2 execve fork ftruncate getpid getuid gettimeofday kill lseek nanosleep open read setsid sigaction sigprocmask sigsuspend stat wait4 write _exit setitimer loadname sbrk fcntl geteuid poll select syscall __sysctl environ brk stack_utils ioctl connect socket sendto sendmsg vectorio'; do
    # Split the fixed manifest only, not host or user-provided strings.
    directory=${group%% *}
    for name in ${group#* }; do
        obj="$work/libc/$name.o"
        test ! -e "$obj"
        compile -D_LIBC -D__BUILD_LEGACY -D__DBINTERFACE_PRIVATE -c "$directory/$name.c" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done
done
cat > "$work/string.mk" <<MAKE
ARCHDIR=$root/lib/libc/arch/$march
.include "$root/lib/libc/string/Makefile.inc"
MAKE
asm_sources=$("$nbmake" -r -f "$work/string.mk" -V '${SRCS:M*.S}')
for file in $asm_sources; do
    src=
    for directory in "lib/libc/arch/$march/string" lib/libc/string "common/lib/libc/arch/$march/string"; do
        if [ -f "$directory/$file" ]; then src="$directory/$file"; break; fi
    done
    test -n "$src"
    obj="$work/libc/${file%.S}.o"
    test ! -e "$obj"
    compile -D_LIBC -I"common/lib/libc/arch/$march/string" -c "$src" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done
libc_count=$#
case "$bits" in 32) test "$libc_count" = 190;; 64) test "$libc_count" = 189;; esac
# The selected allocator's optional NetBSD trace transport is not
# available on MINIX. Check the real object, not just a preprocessor flag.
grep -Fx utrace minix/lib/libc/sys/MISSING_SYSCALLS >/dev/null
"${NM:-nm}" -u -P "$work/libc/malloc.o" > "$work/malloc-imports"
if grep -Eq '^(_)?utrace[[:space:]]' "$work/malloc-imports"; then
    echo 'MINIX allocator still imports unavailable utrace' >&2
    exit 1
fi
if [ "$bits" = 64 ]; then
    cat > "$work/malloc.rename" <<'EOF'
malloc qa_malloc
calloc qa_calloc
free qa_free
realloc qa_realloc
posix_memalign qa_posix_memalign
_malloc_message qa_malloc_message
_malloc_options qa_malloc_options
_malloc_prefork qa_malloc_prefork
_malloc_postfork qa_malloc_postfork
_malloc_postfork_child qa_malloc_postfork_child
__errno qa_errno
_getpagesize qa_getpagesize
_brk qa_brk
_sbrk qa_sbrk
_readlink qa_readlink
_getprogname qa_getprogname
issetugid qa_issetugid
mmap qa_mmap
munmap qa_munmap
EOF
    "${OBJCOPY:-objcopy}" --redefine-syms="$work/malloc.rename" \
        "$work/libc/malloc.o" "$work/malloc-test.o"
    "${CC:-cc}" -m64 -std=c99 -Wall -Wextra -Werror -no-pie \
        releasetools/x86_malloc_pagesize_failure.c "$work/malloc-test.o" \
        -o "$work/malloc-test"
    "$work/malloc-test"
fi
"$target_ar" rcs "$work/libc-subset.a" "$@"
"$target_ld" -m "$emu" -r "$work/init-prefix.rel" "$work/libc-subset.a" -o "$work/init-libc-prefix.rel"
check_object "$work/init-libc-prefix.rel"
imports "$work/init-libc-prefix.rel" "$work/after"
comm -23 "$work/before" "$work/after" > "$work/resolved"
comm -12 "$work/before" "$work/after" > "$work/direct-remaining"
"$nmtool" -g --defined-only -P "$work/init-libc-prefix.rel" > "$work/defined"
awk '{print $1}' "$work/defined" | sort -u > "$work/defined-names"
comm -23 "$work/resolved" "$work/defined-names" > "$work/unaccounted"
test ! -s "$work/unaccounted"
test "$(wc -l < "$work/before")" = 86
test "$(wc -l < "$work/resolved")" = 86
# Direct prerequisites must be satisfied by real linked objects, not omitted
# or replaced with fixtures. Other imports stay visible.
for symbol in MD5Init SHA1Init alarm getttyent __getpwnam50 __getutxline50 open read __stat50 __sigaction14 waitpid; do
    grep -Fx "$symbol" "$work/resolved" >/dev/null
done
test ! -s "$work/direct-remaining"
test -s "$work/after"
printf 'ELF%s payload %s: init + 5 libutil + 7 libcrypt + %s libc source objects; %s direct imports resolved; %s remaining strong imports\n' \
    "$bits" "$MINIX_IPC_PAYLOAD" "$libc_count" "$(wc -l < "$work/resolved")" "$(wc -l < "$work/after")"
echo "Remaining direct imports:"
cat "$work/direct-remaining"
echo "All remaining strong imports:"
cat "$work/after"
echo 'PASS: actual init relocatable dependency prefix, not a fully linked native init'
# The next layer is a separate archive: ordinary calendar, formatting,
# locale and file-library providers. Keep the prior direct-import gate.
cat > "$work/stage2.mk" <<MAKE
ARCHDIR=$root/lib/libc/arch/$march
LIBCDIR=$root/lib/libc
__MINIX=yes
RUMPRUN=no
.include "$root/lib/libc/gdtoa/Makefile.inc"
.include "$root/lib/libc/time/Makefile.inc"
.include "$root/lib/libc/arch/$march/gen/Makefile.inc"
MAKE
"$nbmake" -r -f "$work/stage2.mk" MACHINE_ARCH="$march" -V '${SRCS}' > "$work/stage2-declared"
tr ' ' '\n' < "$work/stage2-declared" > "$work/stage2-declared-lines"
for source in strtof.c strtold_px.c strtopx.c strtod.c dtoa.c ldtoa.c hdtoa.c gdtoa.c dmisc.c gethex.c gmisc.c hd_init.c hexnan.c misc.c smisc.c strtodg.c sum.c ulp.c strtord.c asctime.c difftime.c localtime.c getdate.c strftime.c strptime.c alloca.S flt_rounds.S fpclassifyl.c fpclassifyd_ieee754.c; do
    test "$(grep -Fxc "$source" "$work/stage2-declared-lines")" = 1
done
mkdir "$work/next"
if [ ! -f "$inc/libintl.h" ]; then
    mkdir -p "$work/headers"
    cp lib/libintl/libintl.h "$work/headers/libintl.h"
fi
set --
for group in \
 'lib/libc/stdio getdelim fdopen rget fgets fseek mkstemp gettemp' \
 'lib/libc/gen isatty getpagesize gethostname signal vwarnx isctype fpclassifyd_ieee754 tolower_ toupper_' \
 'lib/libc/string wcschr wcslen' \
 'common/lib/libc/string strspn' \
 'common/lib/libc/stdlib strtoi' \
 'common/lib/libc/gen rb' \
 'lib/libc/locale global_locale __mb_cur_max localeconv iswctype_mb multibyte_c90 multibyte_amd1 _wctype _wctrans rune runetable nl_langinfo' \
 'lib/libc/time asctime difftime localtime getdate strftime strptime' \
 'minix/lib/libc/sys fsync getgid issetugid pread pwrite readlink bind unlink mkdir mknod' \
 'lib/libc/net send' \
 'lib/libc/citrus citrus_ctype citrus_ctype_fallback citrus_none' \
 'common/lib/libc/hash/sha2 sha2' \
 'lib/libc/gdtoa strtof strtold_px strtopx strtod dtoa ldtoa hdtoa gdtoa dmisc gethex gmisc hd_init hexnan misc smisc strtodg sum ulp strtord'; do
    directory=${group%% *}
    for name in ${group#* }; do
        obj="$work/next/$name.o"
        test ! -e "$obj"
        compile -D_LIBC -D_NETBSD_SOURCE -D__BUILD_LEGACY -DHonor_FLT_ROUNDS \
          -DUSG_COMPAT -DSUPPORT_POSIX2008 -DWITH_RUNE \
          -Ilib/libc/gdtoa -I"lib/libc/arch/$march/gdtoa" -Ilib/libc/citrus -Ilib/libc/gen \
          -c "$directory/$name.c" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done
done
# The AMD64 base-page unit must have no runtime service dependency.
# Execute only the pure helper in a host-model consumer, not target libc.
imports "$work/next/getpagesize.o" "$work/pagesize-imports"
case "$bits" in
    64)
        test ! -s "$work/pagesize-imports"
        cat > "$work/pagesize-host.c" <<'C'
extern int _getpagesize(void);
int main(void) { return _getpagesize() == 4096 ? 0 : 1; }
C
        "${CC:-cc}" -m64 -std=c99 -Wall -Wextra -Werror -no-pie \
            "$work/pagesize-host.c" "$work/next/getpagesize.o" -o "$work/pagesize-host"
        "$work/pagesize-host"
        echo 'PASS: actual AMD64 base page helper returns 4096 without IPC';;
    32)
        grep -Eq '^_?sysctl$' "$work/pagesize-imports"
        echo 'PASS: legacy i386 getpagesize retains sysctl provider';;
esac
for name in alloca flt_rounds; do
    obj="$work/next/$name.o"
    compile -D_LIBC -c "lib/libc/arch/$march/gen/$name.S" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done
obj="$work/next/fpclassifyl.o"
compile -D_LIBC -c "lib/libc/arch/$march/gen/fpclassifyl.c" -o "$obj"
check_object "$obj"; set -- "$@" "$obj"
"$target_ar" rcs "$work/libc-stage2.a" "$@"
"$target_ld" -m "$emu" -r "$work/init-libc-prefix.rel" --start-group "$work/libc-stage2.a" "$work/libc-subset.a" --end-group -o "$work/init-libc-stage2.rel"
check_object "$work/init-libc-stage2.rel"
imports "$work/init-libc-stage2.rel" "$work/stage2-after"
comm -23 "$work/after" "$work/stage2-after" > "$work/stage2-resolved"
comm -13 "$work/after" "$work/stage2-after" > "$work/stage2-added"
printf 'Stage 2: %s source objects; %s previous imports resolved; %s new imports; %s remaining\n' "$#" "$(wc -l < "$work/stage2-resolved")" "$(wc -l < "$work/stage2-added")" "$(wc -l < "$work/stage2-after")"
cat "$work/stage2-resolved"
echo "Remaining imports:"
cat "$work/stage2-after"
test "$#" = 75
"$nmtool" -g --defined-only -P "$work/init-libc-stage2.rel" > "$work/stage2-defined"
awk '{print $1}' "$work/stage2-defined" | sort -u > "$work/stage2-defined-names"
comm -23 "$work/stage2-resolved" "$work/stage2-defined-names" > "$work/stage2-unaccounted"
test ! -s "$work/stage2-unaccounted"
# Require real linked providers for each essential dependency family.
for symbol in __dtoa __localtime_r50 __tzset50 __getdelim __mb_cur_max _SHA256_Init _lc_global_locale _rb_tree_find_node _pread strftime wcrtomb; do
    grep -Fx "$symbol" "$work/stage2-resolved" >/dev/null
done
# Keep the remaining architecture and service dependencies visible.
case "$bits" in
    32) expected_resolved=52; expected_added=2; expected_remaining=22;;
    64) expected_resolved=53; expected_added=0; expected_remaining=18;;
esac
test "$(wc -l < "$work/stage2-resolved")" = "$expected_resolved"
test "$(wc -l < "$work/stage2-added")" = "$expected_added"
test "$(wc -l < "$work/stage2-after")" = "$expected_remaining"
printf '%s\n' __sigreturn _brksize _minix_ipcvecs minix_get_user_sp __progname __chk_fail > "$work/known-boundary"
while read -r symbol; do grep -Fx "$symbol" "$work/stage2-after" >/dev/null; done < "$work/known-boundary"
echo 'PASS: expanded real init dependency link prefix; full native init and boot remain unqualified'
if [ -z "$nbyacc" ]; then
    echo 'Stage 3 not requested: provide actual NetBSD yacc and lex tools'
    exit 0
fi
# Build the actual NSS parser and lexer with the production prefix and
# scanner-buffer adjustment. Neither the parser nor target program is run.
mkdir "$work/stage3" "$work/nss"
cat > "$work/nss-provider.mk" <<MAKE
ARCHDIR=$root/lib/libc/arch/$march
NETBSDSRCDIR=$root
__MINIX=yes
MKHESIOD=no
USE_INET6=no
.include "$root/lib/libc/net/Makefile.inc"
MAKE
"$nbmake" -r -f "$work/nss-provider.mk" -C "$root/lib/libc" MACHINE_ARCH="$march" -V '${SRCS}' > "$work/nss-declared"
tr ' ' '\n' < "$work/nss-declared" > "$work/nss-declared-lines"
for source in nsdispatch.c nslexer.l nsparser.y; do
    test "$(grep -Fxc "$source" "$work/nss-declared-lines")" = 1
done
for variable in LPREFIX YPREFIX; do
    test "$("$nbmake" -r -f "$work/nss-provider.mk" -C "$root/lib/libc" MACHINE_ARCH="$march" -V "$variable")" = _nsyy
done
(
    cd "$work/nss"
    "$nbyacc" -d -p _nsyy -b nsparser "$root/lib/libc/net/nsparser.y"
    mv nsparser.tab.c nsparser.c
    mv nsparser.tab.h nsparser.h
    "$nblex" -P_nsyy -t "$root/lib/libc/net/nslexer.l" > nslexer.raw
    sed -e '/YY_BUF_SIZE/s/16384/1024/' nslexer.raw > nslexer.c
)
test -s "$work/nss/nsparser.c" && test -s "$work/nss/nslexer.c" && test -s "$work/nss/nsparser.h"
set --
for group in \
 'lib/libc/gen sysconf getnetgrent stringlist' \
 'lib/libc/net nsdispatch' \
 'common/lib/libc/string strcasecmp strncasecmp strstr' \
 'lib/libc/stdlib bsearch' \
 'lib/libc/dlfcn dlfcn_elf' \
 'lib/libc/misc stack_protector initfini' \
 'lib/libc/stdio fputc fputs getc putc printf' \
 'minix/lib/libc/sys getrlimit pathconf fpathconf mmap init kernel_utils'; do
    directory=${group%% *}
    for name in ${group#* }; do
        obj="$work/stage3/$name.o"
        compile -D_LIBC -D_NETBSD_SOURCE -D__BUILD_LEGACY -I"$work/nss" \
          -Ilib/libc/gen -Ilib/libc/misc -Ilibexec/ld.elf_so -c "$directory/$name.c" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done
done
for name in nsparser nslexer; do
    obj="$work/stage3/$name.o"
    compile -D_LIBC -D_NETBSD_SOURCE -I"$work/nss" -c "$work/nss/$name.c" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done
# Select native MINIX's actual syscall entry/IPC interfaces, not the
# unrelated NetBSD syscall ABI. No mapped addresses or replies are faked.
case "$bits" in
    32) arch_path=minix/lib/libc/arch/i386/sys; asm='_ipc _do_kernel_call_intr brksize ipc_minix_kerninfo';;
    64) arch_path=minix/lib/libc/arch/x86_64; asm='_ipc _do_kernel_call_intr brksize';;
esac
for name in $asm; do
    obj="$work/stage3/$name.o"
    compile -D_LIBC -c "$arch_path/$name.S" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done
obj="$work/stage3/atomic.o"
compile -D_LIBC -Icommon/lib/libc/atomic -c "common/lib/libc/arch/$march/atomic/atomic.S" -o "$obj"
check_object "$obj"; set -- "$@" "$obj"
if [ "$bits" = 64 ]; then
    for source in minix/lib/libc/sys/sigreturn.c "$arch_path/sys/__sigreturn.S"; do
        name=${source##*/}
        obj="$work/stage3/${name%.*}.o"
        compile -D_LIBC -c "$source" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done
fi
if [ "$bits" = 32 ]; then
    # The established i386 signal return and arithmetic providers are
    # present in the production manifest; do not copy them to AMD64.
    for source in minix/lib/libc/sys/sigreturn.c "$arch_path/__sigreturn.S" common/lib/libc/gen/bswap64.c; do
        name=${source##*/}
        obj="$work/stage3/${name%.*}.o"
        compile -D_LIBC -c "$source" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done
    cat > "$work/rt-provider.mk" <<MAKE
NETBSDSRCDIR=$root
LIBC_MACHINE_ARCH=$march
LIBC_MACHINE_CPU=$march
MACHINE_ARCH=$march
MACHINE_CPU=$march
HAVE_LIBGCC_EH=yes
MKPROFILE=no
__MINIX=yes
.include "$root/lib/libc/compiler_rt/Makefile.inc"
MAKE
    "$nbmake" -r -f "$work/rt-provider.mk" -V '${SRCS}' > "$work/rt-declared"
    tr ' ' '\n' < "$work/rt-declared" > "$work/rt-declared-lines"
    for name in divdi3 divmoddi4 moddi3 udivdi3 udivmoddi4; do
        directory=sys/external/bsd/compiler_rt/dist/lib/builtins
        case "$name" in
            divdi3|moddi3|udivdi3) source="$directory/i386/$name.S";;
            *) source="$directory/$name.c";;
        esac
        test "$(grep -Fxc "${source##*/}" "$work/rt-declared-lines")" = 1
        obj="$work/stage3/$name.o"
        compile -I"$directory" -c "$source" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done
fi
"$target_ar" rcs "$work/libc-stage3.a" "$@"
"$target_ld" -m "$emu" -r "$work/init-libc-stage2.rel" --start-group "$work/libc-stage3.a" "$work/libc-stage2.a" "$work/libc-subset.a" --end-group -o "$work/init-libc-stage3.rel"
check_object "$work/init-libc-stage3.rel"
imports "$work/init-libc-stage3.rel" "$work/stage3-after"
comm -23 "$work/stage2-after" "$work/stage3-after" > "$work/stage3-resolved"
comm -13 "$work/stage2-after" "$work/stage3-after" > "$work/stage3-added"
printf 'Stage 3: %s source objects; %s previous imports resolved; %s new imports; %s remaining\n' "$#" "$(wc -l < "$work/stage3-resolved")" "$(wc -l < "$work/stage3-added")" "$(wc -l < "$work/stage3-after")"
cat "$work/stage3-resolved"
echo "Remaining imports:"
cat "$work/stage3-after"
"$nmtool" -g --defined-only -P "$work/init-libc-stage3.rel" > "$work/stage3-defined"
awk '{print $1}' "$work/stage3-defined" | sort -u > "$work/stage3-defined-names"
comm -23 "$work/stage3-resolved" "$work/stage3-defined-names" > "$work/stage3-unaccounted"
test ! -s "$work/stage3-unaccounted"
for symbol in __chk_fail __progname __sysconf _nsdispatch _nsyyparse _nsyylex _minix_ipcvecs minix_get_user_sp _libc_init; do
    grep -Fx "$symbol" "$work/stage3-defined-names" >/dev/null
done
case "$bits" in
    32) test "$#" = 37; test "$(wc -l < "$work/stage3-resolved")" = 22;
        printf '%s\n' _end > "$work/stage3-expected";;
    64) test "$#" = 30; test "$(wc -l < "$work/stage3-resolved")" = 18;
        printf '%s\n' _end > "$work/stage3-expected";;
esac
cmp "$work/stage3-expected" "$work/stage3-after"
test "$(wc -l < "$work/stage3-added")" = 1
# Use the actual NBMake CSU all build, then combine the real startup and
# termination objects with the already selected application dependency graph.
X86_CSU_EXPORT_DIR="$work/csu" sh "$root/releasetools/test_x86_native_csu_build.sh" "$nbmake" --host-check
csu="$work/csu/ELF$bits"
"$target_ld" -m "$emu" -r "$csu/crt0.o" "$csu/crti.o" "$csu/crtbegin.o" \
    "$work/init-libc-stage3.rel" "$csu/crtend.o" "$csu/crtn.o" "$csu/sysident.o" \
    -o "$work/init-csu-prefix.rel"
check_object "$work/init-csu-prefix.rel"
imports "$work/init-csu-prefix.rel" "$work/csu-after"
"$nmtool" -g --defined-only -P "$work/init-csu-prefix.rel" > "$work/csu-defined"
awk '{print $1}' "$work/csu-defined" | sort -u > "$work/csu-defined-names"
for symbol in _start __start ___start main _libc_init __progname; do
    grep -Fx "$symbol" "$work/csu-defined-names" >/dev/null
done
printf '%s\n' _GLOBAL_OFFSET_TABLE_ __fini_array_start __init_array_start __preinit_array_start _end > "$work/csu-expected"
sort "$work/csu-expected" > "$work/csu-expected-sorted"
cmp "$work/csu-expected-sorted" "$work/csu-after"
echo "Remaining actual startup-linked strong imports:"
cat "$work/csu-after"
printf 'CSU startup-linked prefix: %s remaining strong imports\n' "$(wc -l < "$work/csu-after")"
# Require a real static final link for either architecture, without
# treating it as a guest execution or complete installed MINIX image.
# Do not flatten the startup objects in the final link: the GNU linker
# excludes legacy constructor boundary objects by their input names.
"$target_ld" -m "$emu" -static --no-undefined $session_ldflags -z noexecstack -e _start \
    "$csu/crt0.o" "$csu/crti.o" "$csu/crtbegin.o" \
    "$work/init-libc-stage3.rel" "$csu/crtend.o" "$csu/crtn.o" "$csu/sysident.o" \
    -o "$work/init-static" > "$work/final-link.log" 2>&1 || {
    cat "$work/final-link.log"; exit 1;
}
"${READELF:-readelf}" -h "$work/init-static" > "$work/final-header"
grep -Eq "Class:[[:space:]]+ELF$bits" "$work/final-header"
grep -Eq 'Type:[[:space:]]+EXEC' "$work/final-header"
grep -F "$elf_machine" "$work/final-header" >/dev/null
imports "$work/init-static" "$work/final-imports"
test ! -s "$work/final-imports"
"${READELF:-readelf}" -l "$work/init-static" > "$work/final-program-headers"
if grep -Eq 'INTERP|DYNAMIC' "$work/final-program-headers"; then exit 1; fi
check_static_segments "$work/init-static"
check_static_arrays "$work/init-static"
if [ -n "${X86_INIT_EXPORT_DIR:-}" ]; then
    mkdir -p "$X86_INIT_EXPORT_DIR"
    cp "$work/init-static" "$X86_INIT_EXPORT_DIR/init.elf"
fi
echo "PASS: actual ELF$bits static host-model init link (not target execution)"
# Optional boot-session continuation. The same real selected libc
# archives are reused; the applications themselves are never combined.
case "${X86_INIT_GETTY:-no}" in
    no) ;;
    yes) . "$root/releasetools/x86-getty-link-prefix.inc";;
    *) echo 'X86_INIT_GETTY must be yes or no' >&2; exit 2;;
esac
if [ "${X86_INIT_SHELL:-no}" = yes ]; then . "$root/releasetools/x86-shell-link.inc"; fi
if [ "${X86_LOGIN_ROOT:-no}" = yes ]; then . "$root/releasetools/x86-login-link.inc"; fi
if [ "${X86_STARTUP_UTILITIES:-no}" = yes ]; then . "$root/releasetools/x86-startup-utilities.inc"; fi
