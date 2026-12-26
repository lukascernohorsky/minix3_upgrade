#!/bin/sh
# Linux x86, no host libc or multilib startup files.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/sys" "$work/minix"
for h in sys/cdefs sys/types assert string unistd wchar limits minix/const \
    minix/u64 minix/minlib minix/endpoint; do
    : > "$work/$h.h"
done
cp minix/include/minix/timers.h "$work/minix/"
cat > "$work/model.h" <<'HEADER'
#define NULL ((void *)0)
#define TRUE 1
#define FALSE 0
#define INT_MAX __INT_MAX__
#define _DIAGASSERT(e) do { if (!(e)) __builtin_trap(); } while (0)
#define __UNCONST(p) ((void *)(p))
typedef __SIZE_TYPE__ size_t;
typedef __PTRDIFF_TYPE__ ssize_t;
typedef __WCHAR_TYPE__ wchar_t;
typedef unsigned int clock_t;
size_t strlen(const char *);
size_t wcslen(const wchar_t *);
int memcmp(const void *, const void *, size_t);
int strncmp(const char *, const char *, size_t);
void *memmove(void *, const void *, size_t);
void *memmem(const void *, size_t, const void *, size_t);
char *strnstr(const char *, const char *, size_t);
size_t strnlen(const char *, size_t);
size_t strlcpy(char *, const char *, size_t);
size_t strlcat(char *, const char *, size_t);
size_t wcslcpy(wchar_t *, const wchar_t *, size_t);
size_t wcslcat(wchar_t *, const wchar_t *, size_t);
wchar_t *wmemmove(wchar_t *, const wchar_t *, size_t);
void swab(const void *, void *, ssize_t);
HEADER
mkdir "$work/core"
# Isolate the definition (skip forward declarations) and stub OS boundaries.
sed -n '/^static void dump_segments(.*int phnum)$/,/^}/p' \
    minix/servers/vfs/coredump.c > "$work/core/dump.inc"
test -s "$work/core/dump.inc"
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror -I"$work/core" \
    releasetools/migration/core.c -o "$work/segments"
timeout 15 "$work/segments"
echo "PASS VFS core file sizes, partial copies, holes and offsets above 4 GiB"
v=lib/libcurses/shlib_version
awk -f lib/libcurses/genfileioh.awk < "$v" > "$work/fileio.h"
for key in major minor; do
    value=$(sed -n "s/^$key=//p" "$v")
    case "$value" in ''|*[!0-9]*) exit 1 ;; esac
    macro=$(echo "$key" | tr '[:lower:]' '[:upper:]')
    test "$(awk -v k="CURSES_LIB_$macro" '$1=="#define" && $2==k {print $3}' "$work/fileio.h")" = "$value"
done
echo "PASS libcurses fileio version"
common=common/lib/libc/string
lib=lib/libc/string
timers=minix/lib/libtimers
"${CC:-cc}" -O1 -fsanitize=address -no-pie -fno-builtin -Dwcslcat=model_wcslcat \
    -D'_DIAGASSERT(e)=((void)0)' "$lib/wcslcat.c" releasetools/migration/wide.c \
    -o "$work/wide"
timeout 15 "$work/wide"
echo "PASS wcslcat exact capacity (host ASan)"
for bits in 32 64; do
    for opt in O2 Os; do
        "${CC:-cc}" -m"$bits" -"$opt" -std=c11 -Wall -Wextra -Werror \
            -nostdinc -I"$work" -include "$work/model.h" -ffreestanding \
            -fno-builtin -fno-strict-aliasing -fno-stack-protector -fno-pie \
            -nostdlib -static -Wl,-e,_start -DBITS="$bits" \
            "$common"/memmove.c "$common"/strlcpy.c "$common"/strlcat.c \
            "$common"/strnlen.c "$lib"/memmem.c "$lib"/strnstr.c \
            "$lib"/wcslcpy.c "$lib"/wcslcat.c "$lib"/wmemmove.c "$lib"/swab.c \
            "$timers"/tmrs_set.c "$timers"/tmrs_clr.c "$timers"/tmrs_exp.c \
            releasetools/migration/models.c -o "$work/check"
        set --
        if [ "$bits" = 32 ]; then
            case ${ELF32_RUNNER:-native} in
                native) ;;
                qemu-i386) set -- qemu-i386 ;;
                compile) echo "SKIP ELF32 -$opt execution (compiled only)"; continue ;;
                *) exit 2 ;;
            esac
        fi
        timeout 15 "$@" "$work/check" || {
            status=$?
            echo "FAIL ELF$bits -$opt (check line or process status $status)" >&2
            exit "$status"
        }
        echo "PASS ELF$bits -$opt libc and MINIX timers"
    done
done
