#!/bin/sh
# Called from the source root with a private build directory.
set -eu
out=$1
src=releasetools/amd64_boot_pair
inc=minix/include/minix
mkdir -p "$out/sys"
echo '#include <stdint.h>' > "$out/sys/stdint.h"
# Extract the exact production payload, without importing unrelated SDK types.
cat > "$out/wire.h" <<'HEADER'
typedef uintptr_t vir_bytes;
typedef int endpoint_t;
HEADER
awk '/^typedef struct \{/ {block=""} {block=block $0 ORS}
     /^} mess_lc_vfs_readwrite;$/ {print block; found++}
     END {exit found!=1}' "$inc/ipc.h" >> "$out/wire.h"
grep -E '^#define[[:space:]]+(VFS_BASE|VFS_WRITE)[[:space:]]' "$inc/callnr.h" >> "$out/wire.h"
grep -E '^#define[[:space:]]+VFS_PROC_NR[[:space:]]' "$inc/com.h" >> "$out/wire.h"
printf '#include "pair.h"\nint _syscall(int, int, message *);\n' > "$out/lib.h"
: > "$out/namespace.h"
# Do not pull in the build host's fortified stdio/locale wrappers.
mkdir "$out/user"
cat > "$out/user/stdio.h" <<'HEADER'
typedef struct boot_stream FILE;
#define stdout ((FILE *)0)
int printf(const char *, ...);
int putchar(int);
int fflush(FILE *);
int ferror(FILE *);
HEADER
printf '#define LC_ALL 0\nchar *setlocale(int, const char *);\n' > "$out/user/locale.h"
echo 'void setprogname(const char *);' > "$out/prog.h"
build()
{
    "${CC:-cc}" -std=c11 -m64 -Os -fpie -ffreestanding -fno-builtin \
        -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone \
        -mgeneral-regs-only -Wall -Werror -I"$out/user" -I"$out" -I"$src" -c "$@"
}
build -Dlint -include "$out/prog.h" bin/echo/echo.c -o "$out/echo.o"
build minix/lib/libc/sys/write.c -o "$out/write.o"
build "$src/runtime.c" -o "$out/runtime.o"
if [ -n "${MINIX_CORE_SDK:-}" ]; then
    build -DBOOT_MONITOR "$src/start.S" -o "$out/start.o"
    build "$src/monitor.c" -o "$out/monitor.o"
else
    build "$src/start.S" -o "$out/start.o"
fi
if [ -n "${MINIX_CORE_SDK:-}" ]; then
    build -DBOOT_MONITOR "$src/console.c" -o "$out/console.o"
else
    build "$src/console.c" -o "$out/console.o"
fi
for name in echo console; do
    set -- "$out/$name.o"
    if [ "$name" = echo ]; then
        if [ -n "${MINIX_CORE_SDK:-}" ]; then set -- "$@" "$out/monitor.o"; fi
        set -- "$@" "$out/runtime.o" "$out/write.o" "$out/start.o"
    fi
    for addr in 1000 200000; do
        sed "s/0x1000/0x$addr/g" "$src/user.lds" > "$out/user.ld"
        "${LD:-ld}" -m elf_x86_64 -nostdlib --fatal-warnings -T "$out/user.ld" \
            -o "$out/$name-$addr.elf" "$@"
        "${OBJCOPY:-objcopy}" -O binary -j .text "$out/$name-$addr.elf" "$out/$name-$addr.bin"
    done
    cmp "$out/$name-1000.bin" "$out/$name-200000.bin"
    cp "$out/$name-1000.bin" "$out/$name.bin"
done
"${CC:-cc}" -m64 -Wa,-I,"$out" -c "$src/modules.S" -o "$out/modules.o"
