#!/bin/sh
# Compile the same pure VirtIO core sources for i386 and host x86-64.
# A host ELF64 object does not establish a native MINIX amd64 service.
# Optional MINIX_AMD64_HEADER_REF selects a full immutable commit already
# fetched into the local Git store. No checkout or network access occurs.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
lib=minix/lib/libvirtio
sh releasetools/virtio_core_inventory.sh "$lib" > "$tmp/sources"
mkdir "$tmp/fixture"
cp "$lib/Makefile" "$tmp/fixture/Makefile"
while IFS= read -r name; do : > "$tmp/fixture/$name"; done < "$tmp/sources"
sh releasetools/virtio_core_inventory.sh "$tmp/fixture" > "$tmp/fixture-list"
cmp "$tmp/sources" "$tmp/fixture-list"
missing=$(sed -n 1p "$tmp/sources")
rm "$tmp/fixture/$missing"
if sh releasetools/virtio_core_inventory.sh "$tmp/fixture" > "$tmp/reject" 2>&1; then
    echo "Missing source was accepted" >&2; exit 1
fi
: > "$tmp/fixture/$missing"
: > "$tmp/fixture/virtio_extra_core.c"
if sh releasetools/virtio_core_inventory.sh "$tmp/fixture" > "$tmp/reject" 2>&1; then
    echo "Unexpected source was accepted" >&2; exit 1
fi
rm "$tmp/fixture/virtio_extra_core.c"
sed "s/$missing//" "$lib/Makefile" > "$tmp/fixture/Makefile"
if sh releasetools/virtio_core_inventory.sh "$tmp/fixture" > "$tmp/reject" 2>&1; then
    echo "Missing manifest provider was accepted" >&2; exit 1
fi
echo "PASS: exact 11 production VirtIO cores; missing manifest and missing/unexpected source rejected"

verify_elf()
{
    object=$1; bits=$2; machine=$3
    LC_ALL=C "${READELF:-readelf}" -h "$object" > "$tmp/elf.raw" || return 1
    grep -Eq "Class:[[:space:]]+ELF$bits" "$tmp/elf.raw" || return 1
    grep -Eq "Machine:[[:space:]]+$machine$" "$tmp/elf.raw" || return 1
    grep -Eq "Type:[[:space:]]+REL" "$tmp/elf.raw" || return 1
}
cat > "$tmp/readelf-failure" <<'ELF'
#!/bin/sh
printf "%s\n" "  Class: ELF32" "  Machine: Intel 80386" "  Type: REL"
exit 7
ELF
chmod +x "$tmp/readelf-failure"
if READELF="$tmp/readelf-failure" verify_elf ignored 32 "Intel 80386"; then
    echo "Failed readelf command was accepted" >&2; exit 1
fi
echo "PASS: failed ELF metadata tool cannot report success"

compiler_headers32=$("${CC:-cc}" -m32 -print-file-name=include)
test -d "$compiler_headers32"


mkdir "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$tmp/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$tmp/i386"
ln -s "$PWD/sys/arch/x86/include" "$tmp/x86"
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"

header_ref=${MINIX_AMD64_HEADER_REF:-}
if [ -n "$header_ref" ]; then
    # Require the full object identity, not a mutable branch name.
    resolved=$(git rev-parse --verify "$header_ref^{commit}")
    [ "$resolved" = "$header_ref" ] || {
        echo 'MINIX_AMD64_HEADER_REF must be the full commit object ID' >&2
        exit 1
    }
    mkdir "$tmp/headers64" "$tmp/amd64" "$tmp/amd64/machine"
    # Every target include comes from the same commit, rather than a mixed
    # tree. git archive is local and cannot change the active checkout.
    git archive --format=tar -o "$tmp/headers64.tar" "$resolved" \
        include minix/include sys/sys sys/arch/amd64/include sys/arch/x86/include
    tar -xf "$tmp/headers64.tar" -C "$tmp/headers64"
    for dir in sys/arch/amd64/include minix/include/arch/x86_64/include; do
        [ -d "$tmp/headers64/$dir" ] || exit 1
        for header in "$tmp/headers64/$dir/"*; do
            ln -sf "$header" "$tmp/amd64/machine/${header##*/}"
        done
    done
    ln -s "$tmp/headers64/sys/arch/amd64/include" "$tmp/amd64/amd64"
    ln -s "$tmp/headers64/sys/arch/x86/include" "$tmp/amd64/x86"
    ln -s "$tmp/headers64/sys/sys/stdint.h" "$tmp/amd64/stdint.h"
    compiler_headers=$("${CC:-cc}" -print-file-name=include)
    echo "MINIX amd64 target headers from $resolved"
fi

for source in "$lib"/virtio_*_core.c; do
    name=${source##*/}
    # The i386 object uses actual MINIX target headers.
    "${CC:-cc}" -m32 -std=gnu99 -ffreestanding -fno-builtin \
        -nostdinc -isystem "$compiler_headers32" \
        -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -I"$tmp" -Iminix/include -Iinclude -Isys -I"$lib" \
        -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes \
        -Wshadow -Werror -c "$source" -o "$tmp/$name.32.o"
    verify_elf "$tmp/$name.32.o" 32 "Intel 80386"

    # This proves that the same source compiles on a host LP64 data model,
    # without pretending the separate MINIX amd64 header port is in i386.
    "${CC:-cc}" -m64 -std=c99 -ffreestanding -fno-builtin \
        -I"$lib" -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes \
        -Wshadow -Werror -pedantic -c "$source" -o "$tmp/$name.64.o"
    verify_elf "$tmp/$name.64.o" 64 "Advanced Micro Devices X86-64"
    echo "$name: MINIX i386 ELF32 + host x86-64 ELF64"
    if [ -n "$header_ref" ]; then
        # Compiler-private headers only; no fallback to host libc headers.
        "${CC:-cc}" -m64 -std=gnu99 -ffreestanding -fno-builtin \
            -nostdinc -isystem "$compiler_headers" \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
            -I"$tmp/amd64" -I"$tmp/headers64/minix/include" \
            -I"$tmp/headers64/include" -I"$tmp/headers64/sys" -I"$lib" \
            -Wall -Wextra -Wstrict-prototypes -Wmissing-prototypes \
            -Wshadow -Werror -c "$source" -o "$tmp/$name.target64.o"
        verify_elf "$tmp/$name.target64.o" 64 "Advanced Micro Devices X86-64"
        echo "$name: MINIX amd64 target-header ELF64"
    fi
done < "$tmp/sources"
