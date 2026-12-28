# Optional boot-session qualification, sourced from test_x86_init_link_prefix.sh.
# Uses that test's real libc/CSU archives and the actual host terminfo generators.
# This is a static host model, not an installed or running getty.
getty="$work/getty"
mkdir "$getty" "$getty/term" "$getty/util" "$getty/libc"
test "$(query libexec/getty -V '${SRCS}')" = 'main.c init.c subr.c'
test "$(query libexec/getty -V '${LDADD}')" = '-lutil -lterminfo'
test -n "$nbyacc" && test -n "$nblex"
hosttools=$(dirname "$nbyacc")
test -x "$hosttools/nbperf" && test -x "$hosttools/nbtic"
test "$(dirname "$nblex")" = "$hosttools"
# Build the actual nine-member terminfo archive under the same ABI.
getty_termmake()
{
    MAKEOBJDIR="$getty/term" MAKESYSPATH="$root/share/mk" \
      CPPFLAGS="-I$inc -isystem $builtin" \
      CFLAGS="-m$bits -D__minix -DMINIX_EXPECTED_IPC_PAYLOAD=$MINIX_IPC_PAYLOAD -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Werror -O2" \
      "$nbmake" -m "$root/share/mk" -C "$root/lib/libterminfo" \
      MACHINE="$machine" MACHINE_ARCH="$march" NETBSDSRCDIR="$root" \
      _SRC_TOP_OBJ_="$getty/term" TOOLDIR="$(dirname "$hosttools")" USETOOLS=no MKUNPRIVED=yes MAKECONF=/dev/null \
      CC="${CC:-cc} -m$bits" ACTIVE_CC=gcc AR="$target_ar" RANLIB="$target_ranlib" \
      NM="$nmtool" MKPIC=no MKPROFILE=no MKLINT=no LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
      TOOL_AWK="$(command -v awk)" TOOL_SED="$(command -v sed)" TOOL_SORT="$(command -v sort)" \
      TOOL_NBPERF="$hosttools/nbperf" TOOL_TIC="$hosttools/nbtic" \
      MKPIE=no MKDEBUG=no LEX="$nblex" YACC="$nbyacc" MINIX_IPC_PAYLOAD="$MINIX_IPC_PAYLOAD" "$@"
}
getty_termmake -V '${OBJS}' > "$getty/term-manifest-raw"
awk '{for(i=1;i<=NF;i++)print $i}' "$getty/term-manifest-raw" | sort > "$getty/term-manifest"
printf '%s\n' term.o ti.o setupterm.o curterm.o tparm.o tputs.o hash.o compile.o termcap.o | sort > "$getty/term-expected"
cmp "$getty/term-expected" "$getty/term-manifest"
if ! getty_termmake libterminfo.a > "$getty/term.log" 2>&1; then cat "$getty/term.log"; exit 1; fi
"$target_ar" t "$getty/term/libterminfo.a" > "$getty/members"
sort "$getty/members" > "$getty/sorted-members"
cmp "$getty/term-expected" "$getty/sorted-members"
while IFS= read -r member; do
    check_object "$getty/term/$member"
    "$target_ar" p "$getty/term/libterminfo.a" "$member" > "$getty/member"
    cmp "$getty/member" "$getty/term/$member"
done < "$getty/members"

set --
for name in main init subr; do
    obj="$getty/$name.o"
    compile -D_FORTIFY_SOURCE=2 -Ilibexec/getty -c "libexec/getty/$name.c" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done
"$target_ld" -m "$emu" -r "$@" -o "$getty/application.rel"
imports "$getty/application.rel" "$getty/before"
for symbol in __sigsetjmp14 __siglongjmp14 login_tty pidlock ttyaction estrdup setupterm del_curterm tputs cur_term; do
    grep -Fx "$symbol" "$getty/before" >/dev/null
done
set --
for name in efun pidlock ttyaction; do
    test "$(grep -Fxc "$name.c" "$work/util-sources")" = 1
    obj="$getty/util/$name.o"
    compile -DLIBC_SCCS -D_FORTIFY_SOURCE=2 -Ilib/libutil -c "lib/libutil/$name.c" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
done
"$target_ar" rcs "$getty/libutil-extra.a" "$@"
# Normal library selection and omission controls: each actual dependency
# must be pulled by the application, not simply named in a test fixture.
"$target_ld" -m "$emu" -r "$getty/application.rel" "$work/libutil-subset.a" "$getty/libutil-extra.a" \
    "$getty/term/libterminfo.a" -o "$getty/library-prefix.rel"
imports "$getty/library-prefix.rel" "$getty/after-terminal"
"$target_ld" -m "$emu" -r "$getty/application.rel" "$getty/term/libterminfo.a" -o "$getty/no-util.rel"
imports "$getty/no-util.rel" "$getty/no-util.imports"
"$target_ld" -m "$emu" -r "$getty/application.rel" "$work/libutil-subset.a" "$getty/libutil-extra.a" -o "$getty/no-term.rel"
imports "$getty/no-term.rel" "$getty/no-term.imports"
for symbol in login_tty pidlock ttyaction estrdup; do grep -Fx "$symbol" "$getty/no-util.imports" >/dev/null; done
for symbol in setupterm del_curterm tputs cur_term; do grep -Fx "$symbol" "$getty/no-term.imports" >/dev/null; done

# Select inherited actual userland sigsetjmp/siglongjmp for the correct
# architecture. They call the MINIX libc sigprocmask provider from
# the already built libc archive, not the NetBSD kernel syscall ABI.
case "$bits" in 32) sj=sigsetjmp.S;; 64) sj=__sigsetjmp14.S;; esac
cat > "$getty/gen.mk" <<MAKE
RUMPRUN=no
.include "$root/lib/libc/arch/$march/gen/Makefile.inc"
MAKE
"$nbmake" -r -f "$getty/gen.mk" -V '${SRCS}' > "$getty/gen-sources"
tr ' ' '\n' < "$getty/gen-sources" > "$getty/gen-lines"
test "$(grep -Fxc "$sj" "$getty/gen-lines")" = 1
compile -D_LIBC -c "lib/libc/arch/$march/gen/$sj" -o "$getty/libc/sigjmp.o"
check_object "$getty/libc/sigjmp.o"
imports "$getty/libc/sigjmp.o" "$getty/sigjmp.imports"
grep -Fx __sigprocmask14 "$getty/sigjmp.imports" >/dev/null
set -- "$getty/libc/sigjmp.o"
for group in \
 'common/lib/libc/cdb cdbr' \
 'common/lib/libc/stdlib mi_vector_hash strtoi strtou strtoumax' \
 'lib/libc/gen execle fnmatch getcap signal ttyname uname devname fts getdevmajor opendir readdir closedir seekdir telldir initdir alphasort' \
 'lib/libc/termios cfgetospeed cfsetispeed cfsetospeed tcflush' \
 'lib/libc/stdlib merge' \
 'lib/libc/ssp strncpy_chk' \
 'lib/libc/stdio putchar wbuf' \
 'lib/libc/string strndup' \
 'minix/lib/libc/sys chmod chown setrlimit unlink link getdents'; do
    directory=${group%% *}
    for name in ${group#* }; do
        obj="$getty/libc/$name.o"
        compile -D_LIBC -D_NETBSD_SOURCE -D__BUILD_LEGACY -Ilib/libc/gen -c "$directory/$name.c" -o "$obj"
        check_object "$obj"; set -- "$@" "$obj"
    done
done
if [ "$bits" = 32 ]; then
    test "$(grep -Fxc umoddi3.S "$work/rt-declared-lines")" = 1
    directory=sys/external/bsd/compiler_rt/dist/lib/builtins
    obj="$getty/libc/umoddi3.o"
    compile -I"$directory" -c "$directory/i386/umoddi3.S" -o "$obj"
    check_object "$obj"; set -- "$@" "$obj"
fi
"$target_ar" rcs "$getty/libc-extra.a" "$@"
"$target_ld" -m "$emu" -r "$getty/library-prefix.rel" --start-group "$getty/libc-extra.a" \
    "$work/libc-stage3.a" "$work/libc-stage2.a" "$work/libc-subset.a" --end-group -o "$getty/libc-prefix.rel"
check_object "$getty/libc-prefix.rel"
imports "$getty/libc-prefix.rel" "$getty/remaining"
"$nmtool" -g --defined-only -P "$getty/libc-prefix.rel" > "$getty/defined"
for symbol in main login_tty pidlock ttyaction estrdup setupterm del_curterm tputs __sigsetjmp14 __siglongjmp14 __sigprocmask14; do
    awk -v sym="$symbol" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$getty/defined"
done
awk '$1=="cur_term" && ($2=="B" || $2=="D"){ok=1} END{exit !ok}' "$getty/defined"
for symbol in cdbr_close cdbr_find cdbr_get cdbr_open cfgetospeed cfsetispeed cfsetospeed cgetcap cgetent cgetnum cgetstr; do
    awk -v sym="$symbol" '$1==sym && ($2=="T" || $2=="W"){ok=1} END{exit !ok}' "$getty/defined"
done
printf 'GETTY ELF%s payload %s: 3 application + 9 terminfo + 4 util providers + %s additional actual libc objects (shared init archives)\n' "$bits" "$MINIX_IPC_PAYLOAD" "$#"
printf 'GETTY remaining strong imports: %s\n' "$(wc -l < "$getty/remaining")"
cat "$getty/remaining"
# This dependency inventory is intentionally strict. The native signal
# trampoline must be qualified separately before changing this gate.
case "$bits" in 32) test "$#" -eq 38;; 64) test "$#" -eq 37;; esac
printf '%s\n' _end > "$getty/expected"
if [ "$bits" = 64 ]; then printf '%s\n' __sigreturn >> "$getty/expected"; fi
sort "$getty/expected" > "$getty/expected-sorted"
cmp "$getty/expected-sorted" "$getty/remaining"
echo 'PASS: actual getty terminal and inherited signal-mask dependency prefix (no target execution)'
# Explicitly check the public getdents function type in an independent
# consumer, alongside the actual provider compiled above.
cat > "$getty/dirent-consumer.c" <<'CLIENT'
#include <dirent.h>
int (*getdents_signature)(int, char *, size_t) = getdents;
CLIENT
compile -D_NETBSD_SOURCE -c "$getty/dirent-consumer.c" -o "$getty/dirent-consumer.o"
check_object "$getty/dirent-consumer.o"
imports "$getty/dirent-consumer.o" "$getty/dirent-consumer.imports"
grep -Fx __getdents30 "$getty/dirent-consumer.imports" >/dev/null
# Link the real startup and termination objects into the separate getty
# executable candidate; never run it on the host.
"$target_ld" -m "$emu" -r "$csu/crt0.o" "$csu/crti.o" "$csu/crtbegin.o" \
    "$getty/libc-prefix.rel" "$csu/crtend.o" "$csu/crtn.o" "$csu/sysident.o" \
    -o "$getty/csu-prefix.rel"
check_object "$getty/csu-prefix.rel"
if [ "$bits" = 32 ]; then
    "$target_ld" -m "$emu" -static --no-undefined -e _start "$getty/csu-prefix.rel" \
        -o "$getty/static" > "$getty/final-link.log" 2>&1 || { cat "$getty/final-link.log"; exit 1; }
    "${READELF:-readelf}" -h "$getty/static" > "$getty/static-header"
    grep -Eq 'Class:[[:space:]]+ELF32' "$getty/static-header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$getty/static-header"
    grep -Eq 'Machine:[[:space:]]+Intel 80386' "$getty/static-header"
    imports "$getty/static" "$getty/static-imports"
    test ! -s "$getty/static-imports"
    "${READELF:-readelf}" -l "$getty/static" > "$getty/static-segments"
    if grep -Eq 'INTERP|DYNAMIC' "$getty/static-segments"; then exit 1; fi
    echo 'PASS: actual ELF32 static host-model getty link (not target execution)'
else
    if "$target_ld" -m "$emu" -static --no-undefined -e _start "$getty/csu-prefix.rel" \
        -o "$getty/static" > "$getty/final-link.log" 2>&1; then
        echo 'Unexpectedly successful AMD64 getty link; requalify the native signal ABI' >&2; exit 1
    fi
    cat "$getty/final-link.log"
    grep -F 'undefined reference' "$getty/final-link.log" > "$getty/final-link-undefined"
    grep -F __sigreturn "$getty/final-link-undefined" >/dev/null
    if grep -Fv __sigreturn "$getty/final-link-undefined"; then exit 1; fi
    echo 'PASS: actual AMD64 static host-model getty link blocked only by __sigreturn'
fi
