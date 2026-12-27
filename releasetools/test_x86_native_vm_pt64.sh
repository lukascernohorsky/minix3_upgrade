#!/bin/sh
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
bits=64
x86_archive_model
path=minix/servers/vm/arch/x86_64
inc="$headers/ELF64"
x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
    -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -O2 -Wall -Wextra -Wmissing-field-initializers -Werror \
    -Wformat -Wconversion -Wshadow -Wstrict-prototypes -Wmissing-prototypes \
    -c "$path/pt64_core.c" -o "$work/pt64.o"
"${READELF:-readelf}" -h "$work/pt64.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
grep -F 'Advanced Micro Devices X86-64' "$work/elf" >/dev/null
"${NM:-nm}" -g --defined-only "$work/pt64.o" > "$work/raw-symbols"
awk '{print $NF}' "$work/raw-symbols" > "$work/unsorted-symbols"
sort "$work/unsorted-symbols" > "$work/symbols"
printf '%s\n' vm_pt64_check_range vm_pt64_count_user_pages vm_pt64_init vm_pt64_insert_user_pages vm_pt64_lookup vm_pt64_map vm_pt64_map_range vm_pt64_protect vm_pt64_protect_range vm_pt64_release_empty_tables vm_pt64_replace_user_pages vm_pt64_reserve_tables vm_pt64_snapshot_user vm_pt64_unmap vm_pt64_unmap_range > "$work/expected-symbols"
cmp "$work/expected-symbols" "$work/symbols"
"${NM:-nm}" -u "$work/pt64.o" > "$work/undefined"
[ ! -s "$work/undefined" ]
echo "PASS: $label ELF64 actual VM four-level construction core, fifteen public functions, no target execution"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie -I"$path" "$work/pt64.o" releasetools/test_amd64_vm_pt64.c -o "$work/client"
    "$work/client" > "$work/host-log"
    [ "$(grep -c '^PASS: ' "$work/host-log")" -eq 21 ]
    cat "$work/host-log"
fi
compile_adapter()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -Iminix/servers/vm -I"$path" \
        -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
        -std=gnu99 -O2 -Wall -Wextra -Wmissing-field-initializers -Werror -Wformat -Wconversion -Wshadow \
        -Wstrict-prototypes -Wmissing-prototypes "$@"
}
compile_adapter -c "$path/pt64_vm_range.c" -o "$work/adapter.o"
compile_adapter -c releasetools/test_x86_native_vm_range.c -o "$work/range-client.o"
"${READELF:-readelf}" -h "$work/adapter.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
"${NM:-nm}" -g --defined-only "$work/adapter.o" > "$work/adapter-symbols"
awk '{print $NF}' "$work/adapter-symbols" > "$work/adapter-unsorted"
sort "$work/adapter-unsorted" > "$work/adapter-actual"
printf '%s\n' pt64_vm_check pt64_vm_prepare pt64_vm_prepare_activation pt64_vm_reserve_tables pt64_vm_seal pt64_vm_write > "$work/adapter-expected"
cmp "$work/adapter-expected" "$work/adapter-actual"
if [ "$native_archive" = yes ]; then range_emulation=$emulation; else range_emulation=elf_x86_64; fi
"$target_ld" -m "$range_emulation" -r "$work/adapter.o" "$work/pt64.o" "$work/range-client.o" -o "$work/range-joined.o"
"${NM:-nm}" -u "$work/range-joined.o" > "$work/range-imports"
test ! -s "$work/range-imports"
echo "PASS: $label ELF64 actual VM logical range adapter linked to four-level core; no target execution"
echo "PASS: $label ELF64 actual VM activation preparation and physical root publication"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/range-joined.o" -o "$work/range-client"
    "$work/range-client"
    echo 'PASS: host-ABI native VM adapter actual prepare, permissions, COW verify, clear and sealed lifecycle'
    echo "PASS: actual native VM activation rejects missing roles, wrong frames, COW write and overlapping spans; seals only complete exact mappings"
fi
compile_adapter -c "$path/pt64_vm_arena.c" -o "$work/arena.o"
compile_adapter -c releasetools/test_x86_native_vm_arena.c -o "$work/arena-client.o"
"${READELF:-readelf}" -h "$work/arena.o" > "$work/arena-elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/arena-elf"
grep -F 'Advanced Micro Devices X86-64' "$work/arena-elf" >/dev/null
"$target_ld" -m "$range_emulation" -r "$work/arena.o" "$work/adapter.o" \
    "$work/pt64.o" "$work/arena-client.o" -o "$work/arena-joined.o"
"${NM:-nm}" -u "$work/arena-joined.o" > "$work/arena-imports"
if grep -E ' (pt64_vm_|vm_pt64_)' "$work/arena-imports"; then exit 1; fi
echo "PASS: $label ELF64 actual VM owned root and reserved table-frame allocator linked"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/arena-joined.o" -o "$work/arena-client"
    "$work/arena-client"
    echo 'PASS: actual owned root allocation, reserved-frame exclusion, exhaustion rollback, pruning, empty release and sealed retention'
    sed 's/return (phys >= pt->reserved_base && phys < pt->reserved_end) ||/return /' "$path/pt64_core.c" > "$work/no-reservation.c"
    ! cmp -s "$path/pt64_core.c" "$work/no-reservation.c"
    compile_adapter -c "$work/no-reservation.c" -o "$work/no-reservation.o"
    "${CC:-cc}" -m64 -no-pie "$work/no-reservation.o" "$work/arena.o"  "$work/adapter.o" "$work/arena-client.o" -o "$work/no-reservation"
    if "$work/no-reservation"; then exit 1; fi
    echo 'PASS: actual arena fixture rejects mapping unallocated reservation when guard is removed'
fi
