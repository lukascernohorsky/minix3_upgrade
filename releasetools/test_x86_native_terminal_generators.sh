#!/bin/sh
# Real host tools and production terminfo, curses, lex and edit archives.
# This deliberately does not qualify target execution, tty access or a shell.
# No target execution; the only executed programs are production host tools.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
x86_archive_check_input "$headers"
hostcc=$(command -v cc)
hostar=$(command -v ar)
hostawk=$(command -v awk)
hostsed=$(command -v sed)
hostsort=$(command -v sort)
hostostype="$(uname -s)-$(uname -r)-$(uname -m)"
tooldir="$work/tools"
mkdir "$tooldir"
for name in compat host-mkdep binstall nbperf tic yacc lex; do mkdir "$work/$name"; done
hostmake()
{
    directory=$1; shift
    MAKEOBJDIR="$work/$directory" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/tools/$directory" \
        MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$root" TOOLDIR="$tooldir" \
        USETOOLS=yes MAKECONF=/dev/null HOST_OSTYPE="$hostostype" HOST_CC="$hostcc" HOST_AR="$hostar" "$@"
}
run_host()
{
    if ! hostmake "$@" > "$work/host.log" 2>&1; then cat "$work/host.log"; exit 1; fi
}
run_host compat all
hostmake compat -V '${OBJS}' > "$work/raw"
awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" | sort > "$work/expected"
test "$(wc -l < "$work/expected")" -eq 111
sort -u "$work/expected" > "$work/unique"; cmp "$work/expected" "$work/unique"
"$hostar" t "$work/compat/libnbcompat.a" > "$work/members"
sort "$work/members" > "$work/sorted"; cmp "$work/expected" "$work/sorted"
while IFS= read -r member; do
    "$hostar" p "$work/compat/libnbcompat.a" "$member" > "$work/member"
    cmp "$work/compat/$member" "$work/member"
done < "$work/members"
run_host host-mkdep all
run_host binstall COMPATOBJ="$work/compat" HOST_MKDEP_OBJ="$work/host-mkdep" all
run_host compat HOST_MKDEP_OBJ="$work/host-mkdep" INSTALL_OBJ="$work/binstall" install
cmp "$work/compat/libnbcompat.a" "$tooldir/lib/libnbcompat.a"
cmp "$work/compat/nbtool_config.h" "$tooldir/include/compat/nbtool_config.h"
cmp "$work/compat/defs.mk" "$tooldir/share/compat/defs.mk"
for program in nbperf tic; do
    run_host "$program" INSTALL="$work/binstall/xinstall" HOST_MKDEP="$work/host-mkdep/host-mkdep" \
        TOOL_AWK="$hostawk" TOOL_SED="$hostsed" TOOL_SORT="$hostsort" \
        TOOL_NBPERF="$tooldir/bin/nbperf" all install
    case "$program" in nbperf) tool=nbperf; count=6;; tic) tool=nbtic; count=3;; esac
    test -x "$tooldir/bin/$tool"
    cmp "$work/$program/$program" "$tooldir/bin/$tool"
    hostmake "$program" TOOL_NBPERF="$tooldir/bin/nbperf" -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" > "$work/objects"
    test "$(wc -l < "$work/objects")" -eq "$count"
    while IFS= read -r member; do test -s "$work/$program/$member"; done < "$work/objects"
done
echo 'PASS: production host libnbcompat (111 objects), nbperf (6 objects), nbtic (3 objects) and actual installation'
# Use the actual checked-out bootstrapping recipes, not system yacc or
# flex: the inherited grammar and scanner use their production dialect.
mkdir "$work/m4"
run_host m4 INSTALL="$work/binstall/xinstall" HOST_MKDEP="$work/host-mkdep/host-mkdep" all install
hostm4="$tooldir/bin/nbm4"
test -x "$hostm4"
for program in yacc lex; do
    run_host "$program" INSTALL="$work/binstall/xinstall" HOST_MKDEP="$work/host-mkdep/host-mkdep" \
        TOOL_M4="$hostm4" TOOL_AWK="$hostawk" TOOL_SED="$hostsed" TOOL_SORT="$hostsort" all install
    case "$program" in yacc) count=14;; lex) count=21;; esac
    cmp "$work/$program/$program" "$tooldir/bin/nb$program"
    test -x "$tooldir/bin/nb$program"
    hostmake "$program" TOOL_M4="$hostm4" -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" | sort > "$work/expected"
    test "$(wc -l < "$work/expected")" -eq "$count"
    find "$work/$program" -maxdepth 1 -name '*.lo' -type f -exec basename {} \; | sort > "$work/actual"
    cmp "$work/expected" "$work/actual"
    while IFS= read -r member; do test -s "$work/$program/$member"; done < "$work/expected"
done
test -s "$work/lex/skel.c"
echo 'PASS: production host nbyacc (14 objects), nblex (21 objects) and actual installation'
case "${X86_INIT_HOST_MEDIA_TOOLS:-no}" in
    no) ;;
    yes)
        mkdir "$work/pax" "$work/makefs"
        run_host pax INSTALL="$work/binstall/xinstall" HOST_MKDEP="$work/host-mkdep/host-mkdep" all install
        run_host makefs INSTALL="$work/binstall/xinstall" HOST_MKDEP="$work/host-mkdep/host-mkdep" TOOL_SED="$hostsed" TOOL_PAX="$tooldir/bin/nbpax" beforedepend all install
        test -x "$tooldir/bin/nbmakefs"
        echo "PASS: actual checked-out NetBSD host nbpax and nbmakefs";;
    *) exit 2;;
esac
# Booting actual init/getty needs these exact checked-out host generators,
# not host substitutes. Export a fresh directory only on request.
if [ -n "${X86_INIT_HOST_TOOLS_EXPORT_DIR:-}" ]; then
    mkdir "$X86_INIT_HOST_TOOLS_EXPORT_DIR"
    extra_tools=
    [ "${X86_INIT_HOST_MEDIA_TOOLS:-no}" = no ] || extra_tools="nbpax nbmakefs"
    for tool in nbyacc nblex nbperf nbtic nbm4 $extra_tools; do
        cp "$tooldir/bin/$tool" "$X86_INIT_HOST_TOOLS_EXPORT_DIR/"
        cmp "$tooldir/bin/$tool" "$X86_INIT_HOST_TOOLS_EXPORT_DIR/$tool"
    done
    exit 0
fi
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386';;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64';;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"; component_dir=lib/libterminfo; obj="$work/term$bits"; mkdir "$obj"
    test -L "$inc/cdbr.h" && test "$(readlink "$inc/cdbr.h")" = sys/cdbr.h
    cmp "$inc/cdbr.h" "$root/sys/sys/cdbr.h"
    if [ "$native_archive" = yes ]; then
        label='actual MINIX Clang'; active_cc=clang; target_objcopy="$binutils/binutils/objcopy"
    else
        label='host-model GCC'; active_cc=gcc; target_objcopy=objcopy; model_cc="$model_cc -m$bits"
    fi
    language_mode=-ffreestanding
    termmake()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-I$inc -isystem $builtin" \
            CFLAGS="$model_flags $language_mode -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/$component_dir" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" TOOLDIR="$tooldir" USETOOLS=no MKUNPRIVED=yes MAKECONF=/dev/null \
            CC="$model_cc" ACTIVE_CC="$active_cc" AR="$target_ar" RANLIB="$target_ranlib" \
            OBJCOPY="$target_objcopy" NM="${NM:-nm}" MKPIC=no MKPROFILE=no MKLINT=no \
            LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            TOOL_AWK="$hostawk" TOOL_SED="$hostsed" TOOL_SORT="$hostsort" \
            TOOL_NBPERF="$tooldir/bin/nbperf" TOOL_TIC="$tooldir/bin/nbtic" \
            MKPIE=no MKDEBUG=no LEX="$tooldir/bin/nblex" YACC="$tooldir/bin/nbyacc" "$@"
    }
    termmake -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" | sort > "$work/actual"
    printf '%s\n' term.o ti.o setupterm.o curterm.o tparm.o tputs.o hash.o compile.o termcap.o | sort > "$work/expected"
    cmp "$work/actual" "$work/expected"
    if ! termmake libterminfo.a > "$work/target.log" 2>&1; then
        cat "$work/target.log"; exit 1
    fi
    x86_archive_check_compiles "$work/target.log" 9
    "$target_ar" t "$obj/libterminfo.a" > "$work/members"
    sort "$work/members" > "$work/sorted"
    cmp "$work/expected" "$work/sorted"
    for name in term ti setupterm curterm tparm tputs hash compile termcap; do
        "${READELF:-readelf}" -h "$obj/$name.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq "Type:[[:space:]]+REL" "$work/elf"
        "$target_ar" p "$obj/libterminfo.a" "$name.o" > "$work/member.o"
        cmp "$obj/$name.o" "$work/member.o"
    done
    # Exercise the actual staged public interfaces in an ordinary typed
    # relocatable link. Do not initialize a terminal or run target code.
    cmp "$inc/term.h" "$root/lib/libterminfo/term.h"
    cmp "$inc/termcap.h" "$root/lib/libterminfo/termcap.h"
    cmp "$inc/curses.h" "$root/lib/libcurses/curses.h"
    cat > "$work/client.c" <<'CLIENT'
#include <term.h>
#include <termcap.h>
#include <curses.h>
int ordinary_term_client(TERMINAL *, const char *);
int ordinary_term_client(TERMINAL *term, const char *cap)
{
    return ti_getflag(term, cap) + ti_getnum(term, cap) +
        (ti_getstr(term, cap) != 0) + (ti_tiparm(term, cap, 1) != 0) +
        tgetnum(cap);
}
CLIENT
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        "-I$inc" -isystem "$builtin" -ffreestanding -fno-builtin -fno-pie -fno-pic \
        -std=gnu99 -Wall -Wextra -Werror -c "$work/client.c" -o "$work/client.o"
    case "$bits" in
      32) host_emulation=elf_i386;;
      64) host_emulation=elf_x86_64;;
    esac
    if [ "$native_archive" = no ]; then emulation=$host_emulation; fi
    "$target_ld" -m "$emulation" -r "$work/client.o" "$obj/libterminfo.a" -o "$work/linked.o"
    "${NM:-nm}" -g -P "$work/linked.o" > "$work/symbols"
    for sym in ordinary_term_client ti_getflag ti_getnum ti_getstr ti_tiparm tgetnum setupterm; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
    done
    # Libc and OS interfaces must remain real undefined imports, not
    # replaced by test stubs or silently omitted.
    for sym in ioctl tcgetattr cdbr_open free; do
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/symbols"
    done
    echo "PASS: $label ELF$bits complete production terminfo archive and staged-header demand link (OS imports retained)"

    for generated in hash.c termcap_hash.c compiled_terms.c; do test -s "$obj/$generated"; done
    cmp "$work/tic/hash.c" "$obj/hash.c"
    for name in ansi dumb minix xterm; do grep -F "\"$name\"," "$obj/compiled_terms.c" >/dev/null; done
    termlib="$obj/libterminfo.a"
    inspect_manifest()
    {
        termmake -V '${OBJS}' > "$work/raw"
        awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" | sort > "$work/expected"
        test "$(wc -l < "$work/expected")" -eq "$1"
        sort -u "$work/expected" > "$work/unique"
        cmp "$work/expected" "$work/unique"
    }
    build_component()
    {
        archive=$1; count=$2
        inspect_manifest "$count"
        if ! termmake "$archive" > "$work/target.log" 2>&1; then
            cat "$work/target.log"; exit 1
        fi
        x86_archive_check_compiles "$work/target.log" "$count"
        "$target_ar" t "$obj/$archive" > "$work/members"
        sort "$work/members" > "$work/sorted"; cmp "$work/expected" "$work/sorted"
        while IFS= read -r member; do
            "${READELF:-readelf}" -h "$obj/$member" > "$work/elf"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
            grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
            grep -Eq "Type:[[:space:]]+REL" "$work/elf"
            "$target_ar" p "$obj/$archive" "$member" > "$work/member.o"
            cmp "$obj/$member" "$work/member.o"
        done < "$work/members"
    }
    component_dir=lib/libcurses; obj="$work/curses$bits"; mkdir "$obj"
    # The tracked historical fileio.h had version 7.0 whereas the
    # actual shlib_version is 9.2. It also let NBMake regenerate the
    # header in the source directory instead of the private object dir.
    test ! -e "$root/lib/libcurses/fileio.h"
    build_component libcurses.a 92
    test ! -e "$root/lib/libcurses/fileio.h"
    "$hostawk" -f "$root/lib/libcurses/genfileioh.awk" < "$root/lib/libcurses/shlib_version" > "$work/expected-fileio.h"
    test -s "$obj/fileio.h"
    cmp "$work/expected-fileio.h" "$obj/fileio.h"
    echo "PASS: ELF$bits curses fileio version header generated in private object directory from shlib_version"
    curseslib="$obj/libcurses.a"
    cmp "$inc/unctrl.h" "$root/lib/libcurses/unctrl.h"
    cat > "$work/curses-client.c" <<'CLIENT'
#include <curses.h>
SCREEN *(*const ordinary_curses_screen)(const char *, FILE *, FILE *) = newterm;
int ordinary_curses_client(cchar_t *, wchar_t *);
int ordinary_curses_client(cchar_t *c, wchar_t *s)
{
    attr_t attr = 0;
    short pair = 0;
    return (curses_version() != 0) + setcchar(c, s, attr, pair, 0) +
        getcchar(c, s, &attr, &pair, 0) + (unctrl('A') != 0);
}
CLIENT
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        "-I$inc" -isystem "$builtin" -ffreestanding -fno-builtin -fno-pie -fno-pic \
        -std=gnu99 -Wall -Wextra -Werror -c "$work/curses-client.c" -o "$work/client.o"
    "$target_ld" -m "$emulation" -r "$work/client.o" \
        --start-group "$curseslib" "$termlib" --end-group -o "$work/linked.o"
    "${NM:-nm}" -g -P "$work/linked.o" > "$work/symbols"
    for sym in ordinary_curses_client curses_version setcchar getcchar newterm ti_setupterm; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
    done
    for sym in ioctl tcgetattr free; do
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/symbols"
    done
    echo "PASS: $label ELF$bits complete production libcurses archive (92 objects) and terminfo-linked staged client"

    # Qualify the entire ordinary terminal UI libraries, not a few
    # hand-selected objects. The actual source install manifest supplied
    # form.h, menu.h and eti.h in the same private target header stage.
    component_dir=lib/libform; obj="$work/form$bits"; mkdir "$obj"
    build_component libform.a 14
    formlib="$obj/libform.a"
    component_dir=lib/libmenu; obj="$work/menu$bits"; mkdir "$obj"
    build_component libmenu.a 7
    menulib="$obj/libmenu.a"
    cmp "$inc/form.h" "$root/lib/libform/form.h"
    cmp "$inc/menu.h" "$root/lib/libmenu/menu.h"
    cmp "$inc/eti.h" "$root/lib/libmenu/eti.h"
    cat > "$work/form-menu-client.c" <<'CLIENT'
#include <form.h>
#include <menu.h>
FORM *(*const ordinary_form_new)(FIELD **) = new_form;
MENU *(*const ordinary_menu_new)(ITEM **) = new_menu;
int ordinary_form_menu(FORM *, MENU *);
int ordinary_form_menu(FORM *f, MENU *m)
{
    return post_form(f) + post_menu(m);
}
CLIENT
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        "-I$inc" -isystem "$builtin" -ffreestanding -fno-builtin -fno-pie -fno-pic \
        -std=gnu99 -Wall -Wextra -Werror -c "$work/form-menu-client.c" -o "$work/client.o"
    "$target_ld" -m "$emulation" -r "$work/client.o" \
        --start-group "$formlib" "$menulib" "$curseslib" "$termlib" --end-group -o "$work/linked.o"
    "${NM:-nm}" -g -P "$work/linked.o" > "$work/symbols"
    for sym in ordinary_form_menu new_form new_menu post_form post_menu wmove wrefresh ti_setupterm; do
        awk -v sym="$sym" '$1==sym && $2=="T"{ok=1} END{exit !ok}' "$work/symbols"
    done
    for sym in ioctl malloc free; do
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/symbols"
    done
    for omitted in form menu curses terminfo; do
        set --
        for dependency in form menu curses terminfo; do
            [ "$dependency" != "$omitted" ] || continue
            case "$dependency" in
                form) path="$formlib";; menu) path="$menulib";;
                curses) path="$curseslib";; terminfo) path="$termlib";;
            esac
            set -- "$@" "$path"
        done
        case "$omitted" in form) sym=new_form;; menu) sym=new_menu;; curses) sym=wmove;; terminfo) sym=ti_setupterm;; esac
        "$target_ld" -m "$emulation" -r "$work/client.o" --start-group "$@" --end-group -o "$work/without.o"
        "${NM:-nm}" -g -P "$work/without.o" > "$work/symbols"
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/symbols"
    done
    echo "PASS: $label ELF$bits complete production form (14) and menu (7) archives, four terminal dependency omission controls"

    component_dir=external/bsd/flex/lib; obj="$work/lex$bits"; mkdir "$obj"
    # libl includes the ordinary program entry point main(), not a
    # freestanding kernel entry. Match the hosted userland compiler mode
    # while retaining the actual target, staged headers and strict warnings.
    language_mode=
    x86_archive_compile -fno-builtin -dM -E -x c /dev/null > "$work/hosted-macros"
    grep -Fx "#define __STDC_HOSTED__ 1" "$work/hosted-macros" >/dev/null
    build_component libl.a 2
    lexlib="$obj/libl.a"
    # Check that the actual production compile used that choice.
    grep -F 'libmain.c' "$work/target.log" > "$work/main-compile"
    grep -F -- '-Wmissing-prototypes' "$work/main-compile" >/dev/null
    if grep -F -- '-ffreestanding' "$work/main-compile" >/dev/null; then exit 1; fi
    echo "PASS: $label ELF$bits production lexer main uses hosted mode with strict prototypes"
    language_mode=-ffreestanding
    termmake -V '${LINKS}' > "$work/raw"
    grep -Eq '/libl\.a[[:space:]]+[^ ]*/libfl\.a' "$work/raw"
    "$target_ld" -m "$emulation" -r --whole-archive "$obj/libl.a" --no-whole-archive -o "$work/linked.o"
    "${NM:-nm}" -g -P "$work/linked.o" > "$work/symbols"
    for sym in main yywrap; do
        awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
    done
    awk '$1=="yylex" && $2=="U"{ok=1} END{exit !ok}' "$work/symbols"
    echo "PASS: $label ELF$bits complete production libl archive (2 objects), libfl alias manifest and lexer import"

    component_dir=lib/libedit; obj="$work/edit$bits"; mkdir "$obj"
    inspect_manifest 25
    if ! termmake vi.h emacs.h common.h fcns.h func.h help.h > "$work/edit-gen.log" 2>&1; then
        cat "$work/edit-gen.log"; exit 1
    fi
    for generated in vi.h emacs.h common.h fcns.h func.h help.h; do test -s "$obj/$generated"; done
    cmp "$inc/histedit.h" "$root/lib/libedit/histedit.h"
    if [ "$native_archive" = yes ]; then
        # The production GCC warning profile (-Wconversion) reports many
        # inherited signed-conversion warnings. Do not mask them in the host
        # model or substitute a compiler; qualify the actual Clang archive.
        build_component libedit.a 25
        editlib="$obj/libedit.a"
        cat > "$work/edit-client.c" <<'CLIENT'
#include <histedit.h>
EditLine *(*const ordinary_edit_init)(const char *, FILE *, FILE *, FILE *) = el_init;
int ordinary_edit_client(const char *);
int ordinary_edit_client(const char *text)
{
    History *h = history_init();
    HistEvent event;
    Tokenizer *t = tok_init(0);
    int argc = 0;
    const char **argv = 0;
    int result = history(h, &event, H_ENTER, text) + tok_str(t, text, &argc, &argv);
    tok_end(t);
    history_end(h);
    return result;
}
CLIENT
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
            "-I$inc" -isystem "$builtin" -ffreestanding -fno-builtin -fno-pie -fno-pic \
            -std=gnu99 -Wall -Wextra -Werror -c "$work/edit-client.c" -o "$work/client.o"
        "$target_ld" -m "$emulation" -r "$work/client.o" \
            --start-group "$obj/libedit.a" "$termlib" --end-group -o "$work/linked.o"
        "${NM:-nm}" -g -P "$work/linked.o" > "$work/symbols"
        for sym in ordinary_edit_client history_init history history_end tok_init tok_str tok_end el_init; do
            awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
        done
        for sym in malloc free; do
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/symbols"
        done
        echo "PASS: actual MINIX Clang ELF$bits complete production libedit archive (25 objects) and staged-client demand link"
    else
        echo "PASS: ELF$bits production libedit 25-object manifest and six generated headers (host GCC archive not qualified)"
    fi

    # The shell is the ordinary integration consumer of these libraries.
    # Compile/link objects only: no target shell process is executed.
    component_dir=bin/sh; obj="$work/sh$bits"; mkdir "$obj"
    language_mode=
    test "$(termmake -V PROG)" = sh
    inspect_manifest 31
    cp "$work/expected" "$work/shell-manifest$bits"
    termmake -V '${LDADD}' > "$work/raw"
    for dep in -ll -ledit -lterminfo; do
        awk -v dep="$dep" '{for(i=1;i<=NF;i++) if($i==dep) n++} END{exit n!=1}' "$work/raw"
    done
    case " $(termmake -V '${CFLAGS}') " in *" -ffreestanding "*) exit 1;; esac
    if ! termmake token.h builtins.h builtins.c nodes.h nodes.c init.c arith.c arith.h arith_lex.c > "$work/shell-gen.log" 2>&1; then
        cat "$work/shell-gen.log"; exit 1
    fi
    for generated in token.h builtins.h builtins.c nodes.h nodes.c init.c arith.c arith.h arith_lex.c; do
        test -s "$obj/$generated"
    done
    echo "PASS: ELF$bits production shell 31-object manifest, three terminal dependencies and nine generated files"
    if [ "$native_archive" = yes ]; then
        # The host GCC model reports inherited comma-expression warnings
        # in the shell's builtin output macros. Do not mask the warning
        # or use the host shell as proof of the target program.
        set --
        while IFS= read -r member; do set -- "$@" "$member"; done < "$work/shell-manifest$bits"
        if ! termmake "$@" > "$work/shell-build.log" 2>&1; then
            cat "$work/shell-build.log"; exit 1
        fi
        x86_archive_check_compiles "$work/shell-build.log" 31
        find "$obj" -maxdepth 1 -name '*.o' -type f -exec basename {} \; | sort > "$work/actual"
        cmp "$work/shell-manifest$bits" "$work/actual"
        set --
        while IFS= read -r member; do
            "${READELF:-readelf}" -h "$obj/$member" > "$work/elf"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
            grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
            grep -Eq "Type:[[:space:]]+REL" "$work/elf"
            set -- "$@" "$obj/$member"
        done < "$work/shell-manifest$bits"
        "$target_ld" -m "$emulation" -r "$@" --start-group "$lexlib" "$editlib" "$termlib" --end-group -o "$work/shell-linked.o"
        "${NM:-nm}" -g -P "$work/shell-linked.o" > "$work/symbols"
        for sym in main yyparse yylex yywrap el_init history_init tgetent; do
            awk -v sym="$sym" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
        done
        for sym in malloc free; do
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/symbols"
        done
        for sym in yywrap el_init tgetent; do
            case "$sym" in
                yywrap) "$target_ld" -m "$emulation" -r "$@" --start-group "$editlib" "$termlib" --end-group -o "$work/shell-omitted.o";;
                el_init) "$target_ld" -m "$emulation" -r "$@" --start-group "$lexlib" "$termlib" --end-group -o "$work/shell-omitted.o";;
                tgetent) "$target_ld" -m "$emulation" -r "$@" --start-group "$lexlib" "$editlib" --end-group -o "$work/shell-omitted.o";;
            esac
            "${NM:-nm}" -g -P "$work/shell-omitted.o" > "$work/symbols"
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/symbols"
        done
        echo "PASS: actual MINIX Clang ELF$bits all 31 production shell objects and terminal dependency links (no execution)"
    else
        # The complete native lane above includes all objects. In the
        # host GCC model, keep strict checks for the 28 unaffected
        # objects, including eval.o (public sysctl/uvm include closure).
        # echo/kill/printf have an inherited unused-comma-value warning.
        awk '$0!="echo.o" && $0!="kill.o" && $0!="printf.o"' "$work/shell-manifest$bits" > "$work/host-shell"
        test "$(wc -l < "$work/host-shell")" -eq 28
        set --
        while IFS= read -r member; do set -- "$@" "$member"; done < "$work/host-shell"
        if ! termmake "$@" > "$work/shell-host.log" 2>&1; then
            cat "$work/shell-host.log"; exit 1
        fi
        find "$obj" -maxdepth 1 -name '*.o' -type f -exec basename {} \; | sort > "$work/actual"
        cmp "$work/host-shell" "$work/actual"
        while IFS= read -r member; do
            "${READELF:-readelf}" -h "$obj/$member" > "$work/elf"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
            grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
            grep -Eq "Type:[[:space:]]+REL" "$work/elf"
        done < "$work/host-shell"
        echo "PASS: host-model GCC ELF$bits strict 28 shell objects including eval (three inherited warning blockers excluded, native requires 31)"
    fi
done
for generated in hash.c termcap_hash.c compiled_terms.c; do
    cmp "$work/term32/$generated" "$work/term64/$generated"
done
echo 'PASS: actual production terminfo generators emit identical hash, termcap and compiled terminal tables for both x86 paths'
for generated in vi.h emacs.h common.h fcns.h func.h help.h; do
    cmp "$work/edit32/$generated" "$work/edit64/$generated"
done
echo 'PASS: actual production libedit generators emit identical six headers for both x86 paths'

cmp "$work/shell-manifest32" "$work/shell-manifest64"
for generated in token.h builtins.h builtins.c nodes.h nodes.c init.c arith.c arith.h arith_lex.c; do
    cmp "$work/sh32/$generated" "$work/sh64/$generated"
done
echo 'PASS: actual production shell generators emit identical nine files and object manifests for both x86 paths'
