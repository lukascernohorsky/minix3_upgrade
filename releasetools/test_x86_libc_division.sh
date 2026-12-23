#!/bin/sh
# Target archive check in both models; ordinary host runtime smoke on amd64.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh releasetools/build_x86_libc_division.sh both "$work"

# Wide division C objects also compile for i386, but their compiler-runtime
# support is not part of this standalone archive. Do not link host libgcc.
for name in lldiv imaxdiv; do
    obj="$work/$name.32.o"
    "${CC:-cc}" -m32 -std=gnu99 -O2 -Wall -Wextra -Werror \
        -ffreestanding -fno-builtin -fno-pic -fno-pie -nostdinc \
        -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -I"$work/obj.i386/target-headers" -Iminix/include -Iinclude -Isys \
        -Ilib/libc/include -c "lib/libc/stdlib/$name.c" -o "$obj"
    LC_ALL=C "${READELF:-readelf}" -h "$obj" > "$work/header"
    grep -Eq 'Class:[[:space:]]+ELF32' "$work/header"
    grep -Eq 'Machine:[[:space:]]+Intel 80386' "$work/header"
    grep -Eq 'Type:[[:space:]]+REL' "$work/header"
    "${NM:-nm}" -u -P "$obj"
    echo "PASS: ELF32 target $name compile-only (compiler-runtime link not qualified)"
done
# No unresolved imports in the AMD64 archive link; host libc supplies startup.
"${CC:-cc}" -m64 -std=gnu99 -Wall -Wextra -Werror -fno-builtin -no-pie \
    releasetools/x86_libc_division_runtime.c \
    "$work/obj.amd64/consumer/libc-division.64.rel" -o "$work/host-smoke"
"$work/host-smoke"
echo "PASS: native amd64 host integer quotient and remainder fixtures"
