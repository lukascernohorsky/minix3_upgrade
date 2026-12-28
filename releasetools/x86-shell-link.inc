# Source after getty. Use the same host-model compile profile as libc,
# separate from the strict MINIX Clang terminal archive qualification.
shell="$work/shell"
mkdir "$shell" "$shell/edit" "$shell/sh" "$shell/lex" "$shell/providers"
component_mode=
component=external/bsd/flex/lib
component_obj="$shell/lex"
getty_termmake libl.a
"$target_ar" t "$component_obj/libl.a" > "$shell/lex.list"
test "$(wc -l < "$shell/lex.list")" -eq 2
manifest()
{
    getty_termmake -V '${OBJS}' > "$shell/raw"
    awk '{for(i=1;i<=NF;i++)print $i}' "$shell/raw" | sort -u > "$shell/$1.list"
    test "$(wc -l < "$shell/$1.list")" -eq "$2"
}
component=lib/libedit
component_obj="$shell/edit"
manifest edit 25
getty_termmake vi.h emacs.h common.h fcns.h func.h help.h
while read -r member; do
    compile -D_NETBSD_SOURCE -I"$shell/edit" -Ilib/libedit -c "lib/libedit/${member%.o}.c" -o "$shell/edit/$member"
    check_object "$shell/edit/$member"
done < "$shell/edit.list"
"$target_ar" rcs "$shell/libedit.a" "$shell/edit/"*.o
component=bin/sh
component_obj="$shell/sh"
manifest sh 31
getty_termmake token.h builtins.h builtins.c nodes.h nodes.c init.c arith.c arith.h arith_lex.c
while read -r member; do
    case "$member" in
        arith.o|arith_lex.o|builtins.o|init.o|nodes.o) dir="$shell/sh";;
        echo.o) dir=bin/sh/bltin;;
        test.o) dir=bin/test;;
        kill.o) dir=bin/kill;;
        printf.o) dir=usr.bin/printf;;
        *) dir=bin/sh;;
    esac
    compile -D_NETBSD_SOURCE -DSHELL -I"$shell/sh" -Ibin/sh -c "$dir/${member%.o}.c" -o "$shell/sh/$member"
    check_object "$shell/sh/$member"
done < "$shell/sh.list"
for group in \
 'lib/libc/stdlib reallocarray' \
 'lib/libc/citrus citrus_bcs citrus_bcs_strtol citrus_db citrus_db_hash citrus_lookup citrus_memstream citrus_mmap citrus_lc_time citrus_lc_ctype citrus_lc_numeric citrus_lc_monetary citrus_lc_messages' \
 'minix/lib/libc/sys getrusage __getcwd getegid getgroups pipe setgid setpgid setuid umask' \
 'lib/libc/gen execvp rewinddir execlp getcwd setmode siginterrupt signame times unvis' \
 'lib/libc/termios cfgetispeed' \
 'lib/libc/regex regcomp regexec regfree' \
 'lib/libc/locale fix_grouping dummy_lc_collate generic_lc_all setlocale wcstol' \
 'lib/libc/string wmemcpy strcoll wcscmp wcscspn wcsdup wcsncmp wcsncpy wcsstr' \
 'lib/libc/stdio ftell getline' \
 'common/lib/libc/stdlib strtoll'; do
    set -- $group
    dir=$1; shift
    for name; do
        obj="$shell/providers/$name.o"
        compile -D_LIBC -D_NETBSD_SOURCE -D__BUILD_LEGACY -DPOSIX_MISTAKE -Ilib/libc/citrus -Ilib/libc/gen -c "$dir/$name.c" -o "$obj"
        check_object "$obj"
    done
done
compile -D_LIBC -c "lib/libc/arch/$march/gen/_setjmp.S" -o "$shell/providers/_setjmp.o"
check_object "$shell/providers/_setjmp.o"
"$target_ar" rcs "$shell/libproviders.a" "$shell/providers/"*.o
"$target_ar" t "$shell/libproviders.a" > "$shell/providers.list"
test "$(wc -l < "$shell/providers.list")" -eq 52
set -- "$shell/sh/"*.o --start-group "$shell/lex/libl.a" "$shell/libedit.a" \
    "$getty/term/libterminfo.a" "$shell/libproviders.a" "$getty/libc-extra.a" \
    "$work/libc-stage3.a" "$work/libc-stage2.a" "$work/libc-subset.a" \
    "$work/libutil-subset.a" --end-group
"$target_ld" -m "$emu" -r "$@" -o "$shell/prefix.rel"
imports "$shell/prefix.rel" "$shell/remaining"
cat "$shell/remaining"
printf '_end\n' > "$shell/expected"
cmp "$shell/expected" "$shell/remaining"
elf="$shell/sh.elf"
"$target_ld" -m "$emu" -static --no-undefined $session_ldflags -z noexecstack -e _start -Map="$shell/link.map" \
    "$csu/crt0.o" "$csu/crti.o" "$csu/crtbegin.o" "$@" \
    "$csu/crtend.o" "$csu/crtn.o" "$csu/sysident.o" -o "$elf"
imports "$elf" "$shell/remaining"
test ! -s "$shell/remaining"
"${READELF:-readelf}" -hW "$elf" > "$shell/header"
grep -Eq "Class:[[:space:]]+ELF$bits" "$shell/header"
grep -F "$elf_machine" "$shell/header" >/dev/null
grep -Eq 'Type:[[:space:]]+EXEC' "$shell/header"
entry=$(awk '/Entry point address:/{print $4}' "$shell/header")
"$nmtool" -P "$elf" > "$shell/symbols"
start=$(awk '$1=="_start" && $2=="T"{print "0x"$3}' "$shell/symbols")
test -n "$start" && test -n "$entry" || exit 1
test "$((start))" -eq "$((entry))"
"${READELF:-readelf}" -lW "$elf" > "$shell/segments"
if grep -Eq 'INTERP|DYNAMIC|RWE' "$shell/segments"; then exit 1; fi
awk '$1=="LOAD"{print $3,$5,$6,$7,$8}' "$shell/segments" > "$shell/loads"
code=no; data=no
while read -r addr filesz memsz flags extra; do
    test "$((memsz))" -ge "$((filesz))"
    if [ "$flags $extra" = "R E" ] && [ "$((entry))" -ge "$((addr))" ] &&
        [ "$((entry))" -lt "$((addr+filesz))" ]; then code=yes; fi
    if [ "$flags" = RW ]; then data=yes; fi
done < "$shell/loads"
test "$code" = yes
test "$data" = yes
check_static_segments "$elf"
check_static_arrays "$elf"
if [ -n "${X86_INIT_EXPORT_DIR:-}" ]; then
    cp "$elf" "$X86_INIT_EXPORT_DIR/sh.elf"
    cp "$shell/"*.list "$getty/term-manifest" "$X86_INIT_EXPORT_DIR/"
    for archive in "$work/"*.a "$getty/"*.a; do
        "$target_ar" t "$archive" > "$X86_INIT_EXPORT_DIR/${archive##*/}.list"
    done
    sed "s|$work/||g" "$shell/link.map" > "$X86_INIT_EXPORT_DIR/sh.map"
    printf 'ELF%s IPC%s\n' "$bits" "$MINIX_IPC_PAYLOAD" > "$X86_INIT_EXPORT_DIR/profile"
fi
echo "PASS: static host-model ELF$bits sh IPC$MINIX_IPC_PAYLOAD (no target execution)"
