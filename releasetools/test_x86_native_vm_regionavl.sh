#!/bin/sh
# Actual production VM AVL index, independently of the unported AMD64
# page-table backend. Only unprivileged host-model fixture is executed.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
x86_archive_check_input "$headers"
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
vm=minix/servers/vm
cat > "$work/expected-symbols" <<'SYMBOLS'
region_decr_iter
region_get_iter
region_incr_iter
region_init
region_init_iter
region_insert
region_is_empty
region_remove
region_search
region_search_greatest
region_search_least
region_search_root
region_start_iter
region_start_iter_greatest
region_start_iter_least
region_subst
SYMBOLS
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
        -std=gnu99 -Wformat -Werror -I"$vm" "$@"
}
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    for unit in "$vm/regionavl.c" releasetools/test_vm_regionavl.c; do
        object="$work/${unit##*/}.$bits.o"
        compile -c "$unit" -o "$object"
        "${READELF:-readelf}" -h "$object" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
        if [ "$bits" = 32 ]; then machine='Intel 80386'
        else machine='Advanced Micro Devices X86-64'; fi
        grep -F "$machine" "$work/elf" >/dev/null
    done
    "${NM:-nm}" -g --defined-only "$work/regionavl.c.$bits.o" > "$work/raw-symbols"
    awk '{print $NF}' "$work/raw-symbols" > "$work/unsorted-symbols"
    sort "$work/unsorted-symbols" > "$work/symbols"
    cmp "$work/expected-symbols" "$work/symbols"
    "${NM:-nm}" -u "$work/regionavl.c.$bits.o" > "$work/undefined"
    [ ! -s "$work/undefined" ]
    echo "PASS: $label ELF$bits actual VM region AVL 16 public functions; no target execution"
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/regionavl.c.64.o" "$work/test_vm_regionavl.c.64.o" -o "$work/client"
    "$work/client"
    echo 'PASS: host-ABI ELF64 actual VM AVL high-address insertion, search, substitution, iteration and removal'
    # Test the test itself: a disposable copy with a 32-bit comparator must
    # fail on the actual high-address keys. Do not change any tracked source.
    mkdir "$work/narrow"
    cp "$vm"/*.h "$vm/regionavl.c" "$work/narrow/"
    [ "$(grep -c '^#define AVL_COMPARE_KEY_KEY(' "$work/narrow/regionavl_defs.h")" -eq 1 ]
    sed 's/^#define AVL_COMPARE_KEY_KEY.*/#define AVL_COMPARE_KEY_KEY(k1, k2) ((uint32_t)(k1) > (uint32_t)(k2) ? 1 : ((uint32_t)(k1) < (uint32_t)(k2) ? -1 : 0))/' \
        "$work/narrow/regionavl_defs.h" > "$work/narrow/defs.new"
    mv "$work/narrow/defs.new" "$work/narrow/regionavl_defs.h"
    compile -c "$work/narrow/regionavl.c" -o "$work/narrow.o"
    "${CC:-cc}" -m64 -no-pie "$work/narrow.o" "$work/test_vm_regionavl.c.64.o" -o "$work/narrow-client"
    rc=0
    "$work/narrow-client" || rc=$?
    [ "$rc" -ne 0 ] && [ "$rc" -lt 126 ]
    echo 'PASS: host-ABI ELF64 VM AVL rejects a disposable truncated-comparator negative control'
fi
