#!/bin/sh
# Build the actual production thread archives on both x86 models.
# Context declarations, archive member inventory, and native symbol closure
# are qualified without executing target contexts.
set -eu
[ "$#" -eq 1 ] || [ "$#" -eq 2 ] || {
    echo "usage: $0 NBMAKE [--host-check]" >&2; exit 2
}
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$#" -eq 2 ]; then
    [ "$2" = --host-check ] && [ "$native_archive" = no ] || exit 2
    label='host-model GCC'
else
    [ "$native_archive" = yes ] || exit 2
    label='actual MINIX Clang + MINIX binutils'
fi
cat > "$work/prototype.c" <<'CLIENT'
#include <ucontext.h>
/* The actual MINIX libc definition uses this complete prototype. This
 * checks a declaration and a function reference, without calling it. */
typedef void (*context_prototype)(ucontext_t *, void (*)(void), int, ...);
context_prototype public_makecontext = makecontext;
CLIENT
# Compile the actual DDEKit source expression with only the types needed
# by the variadic prototype. Never execute a target context or claim the
# AMD64 context runtime works because this declaration compiles.
ddekit_call=$(grep -F 'makecontext(&th->ctx,' "$root/minix/lib/libddekit/src/thread.c")
test "$(printf '%s\n' "$ddekit_call" | wc -l)" -eq 1
{
    cat <<'CLIENT'
#include <ucontext.h>
typedef struct { ucontext_t ctx; } ddekit_thread_t;
static void _ddekit_thread_start(ddekit_thread_t *th) { (void)th; }
void f(ddekit_thread_t *);
void f(ddekit_thread_t *th)
{
CLIENT
    printf '%s\n' "$ddekit_call"
    printf '}\n'
} > "$work/ddekit-context.c"
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386;;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        "-I$work/inc$bits" "-I$root/minix/include" "-I$root/include" "-I$root/sys" \
        -isystem "$builtin" -std=gnu99 -Wall -Wstrict-prototypes -Werror \
        -c "$work/prototype.c" -o "$work/prototype.$bits.o"
    "${NM:-nm}" -u -P "$work/prototype.$bits.o" > "$work/prototype.imports"
    awk '$1=="makecontext" && $2=="U"{ok=1} END{exit !ok}' "$work/prototype.imports"
    "${READELF:-readelf}" -h "$work/prototype.$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
    grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    echo "PASS: $label ELF$bits complete MINIX makecontext declaration"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        "-I$work/inc$bits" "-I$root/minix/include" "-I$root/include" "-I$root/sys" \
        -isystem "$builtin" -std=gnu99 -Wall -Wextra -Wstrict-prototypes -Werror \
        -c "$work/ddekit-context.c" -o "$work/ddekit-context.$bits.o"
    "${NM:-nm}" -u -P "$work/ddekit-context.$bits.o" > "$work/ddekit.imports"
    awk '$1=="makecontext" && $2=="U"{ok=1} END{exit !ok}' "$work/ddekit.imports"
    "${READELF:-readelf}" -h "$work/ddekit-context.$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
    grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    echo "PASS: $label ELF$bits actual DDEKit variadic makecontext declaration (compile-only)"
    if [ "$native_archive" = yes ]; then active_cc=clang; target_objcopy="$binutils/binutils/objcopy"; test -x "$target_objcopy"; else active_cc=gcc; model_cc="$model_cc $model_flags"; target_objcopy=${OBJCOPY:-objcopy}; fi
    obj="$work/obj$bits"; mkdir "$obj"
    mthread_make()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/common/include -isystem $builtin" \
            CFLAGS="-ffreestanding -fno-builtin -fno-stack-protector -fno-pie -fno-pic -std=gnu99 -Wall -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libmthread" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes CC="$model_cc" \
            ACTIVE_CC="$active_cc" AR="$target_ar" RANLIB="$target_ranlib" \
            LD="$target_ld -m $emulation" OBJCOPY="$target_objcopy" MKPIC=no MKPROFILE=no MKDEBUG=no \
            LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort "$@"
    }
    printf '%s\n' allocate.o attribute.o condition.o event.o key.o misc.o mutex.o \
        pthread_compat.o queue.o rwlock.o scheduler.o > "$work/expected"
    count=11
    if [ "$bits" = 64 ]; then
        printf "%s\n" context.o switch.o >> "$work/expected"
        count=13
    fi
    sort "$work/expected" > "$work/sorted"; mv "$work/sorted" "$work/expected"
    mthread_make -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" | sort > "$work/actual"
    cmp "$work/expected" "$work/actual"
    if ! mthread_make libmthread.a > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" "$count"
    "$target_ar" t "$obj/libmthread.a" > "$work/members"
    sort "$work/members" > "$work/actual"
    cmp "$work/expected" "$work/actual"
    for name in $(cat "$work/members"); do
        "$target_ar" p "$obj/libmthread.a" "$name" > "$work/member.o"
        cmp "$obj/$name" "$work/member.o"
        "${READELF:-readelf}" -h "$work/member.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
    done
    # Native symbol closure must pass before publishing the archive marker.
    if [ "$bits" = 64 ]; then
        "$target_ld" -m "$emulation" -r --whole-archive "$obj/libmthread.a" --no-whole-archive -o "$work/mthread-native.o"
        "${NM:-nm}" -g -P "$work/mthread-native.o" > "$work/native-symbols"
        for sym in mthread_native_init mthread_native_swap mthread_native_returned mthread_schedule mthread_suspend; do
            awk -v sym="$sym" '$1==sym && $2=="T"{ok=1} $1==sym && $2=="U"{bad=1} END{exit bad || !ok}' "$work/native-symbols"
        done
        awk '$1=="getcontext" || $1=="setcontext" || $1=="swapcontext" || $1=="makecontext" || $1=="mthread_getcontext"{bad=1} END{exit bad}' "$work/native-symbols"
    fi
    echo "PASS: $label ELF$bits complete production libmthread archive ($count objects; no execution)"
done
