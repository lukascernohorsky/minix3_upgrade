#!/bin/sh
# Compile all common production VM objects; the active page-table backend
# and full VM link/launch are deliberately outside this qualification.
set -eu
[ "$#" -eq 1 ] || exit 2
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
units='acl alloc break cache dma_lease dma_lease_vm phys_owner exit fdref fork main mem_anon mem_anon_contig mem_cache mem_directphys mem_file mem_shared mmap pagefaults pb region regionavl rs slaballoc utility vfs'
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -I"$vm" -I"$vm/arch/$arch" -Iminix \
        -fno-builtin -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -Wformat -Werror "$@"
}
for bits in 32 64; do
    case "$bits" in 32) arch=i386; machine='Intel 80386';; 64) arch=x86_64; machine='Advanced Micro Devices X86-64';; esac
    x86_archive_model
    inc="$headers/ELF$bits"
    count=0
    for unit in $units; do
        obj="$work/$unit.$bits.o"
        compile -c "$vm/$unit.c" -o "$obj"
        "${READELF:-readelf}" -h "$obj" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
        grep -F "$machine" "$work/elf" >/dev/null
        count=$((count+1))
    done
    test "$count" = 26
    compile -O2 -Wall -Wextra -Wmissing-field-initializers -Wconversion -Wshadow -Wstrict-prototypes \
        -c releasetools/test_vm_boot_module_source.c -o "$work/source.$bits.o"
    "${READELF:-readelf}" -h "$work/source.$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    grep -F "$machine" "$work/elf" >/dev/null
    echo "PASS: $label ELF$bits actual VM boot module source bounds; compile-only"
    echo "PASS: $label ELF$bits all 26 actual common VM service objects; no full VM link or execution"
    compile -ffunction-sections -fdata-sections -O2 -c "$vm/alloc.c" -o "$work/bitmap.$bits.o"
    compile -ffunction-sections -fdata-sections -O2 -Wall -Wextra -Wmissing-field-initializers \
        -c releasetools/test_x86_vm_physical_allocator.c -o "$work/bitmap-client.$bits.o"
    if [ "$native_archive" = no ]; then
        case "$bits" in 32) bitmap_emu=elf_i386;; 64) bitmap_emu=elf_x86_64;; esac
        "$target_ld" -m "$bitmap_emu" -e _start --gc-sections \
            "$work/bitmap.$bits.o" "$work/bitmap-client.$bits.o" -o "$work/bitmap.$bits"
        run_bitmap() {
            if [ "$bits" = 32 ] && command -v qemu-i386 >/dev/null 2>&1; then
                qemu-i386 "$@"
            else
                "$@"
            fi
        }
        execute_bitmap=yes
        if [ "$bits" = 32 ]; then
            cat > "$work/probe32.S" <<'ENDPROBE'
.text
.globl _start
_start:
    movl $1, %eax
    xorl %ebx, %ebx
    int $0x80
ENDPROBE
            "${CC:-cc}" -m32 -c "$work/probe32.S" -o "$work/probe32.o"
            "$target_ld" -m elf_i386 -e _start "$work/probe32.o" -o "$work/probe32"
            if run_bitmap "$work/probe32" > "$work/probe32.log" 2>&1; then :; else
                rc=$?
                if [ "$rc" = 126 ] && grep -qi 'exec format error' "$work/probe32.log"; then
                    execute_bitmap=no
                    echo 'SKIP: host cannot execute ELF32 (no usable emulator); actual allocator linked'
                else
                    cat "$work/probe32.log"
                    exit "$rc"
                fi
            fi
        fi
        if [ "$execute_bitmap" = yes ]; then
            run_bitmap "$work/bitmap.$bits"
            echo "PASS: actual ELF$bits VM physical allocator fallback scan and exhaustion"
        fi
        # Restore the historical signed return plus LP64 receiving type.
        printf '#line 1 "%s"\n' "$vm/alloc.c" > "$work/bitmap-old.c"
        sed -e 's/static phys_clicks findbit(/static int findbit(/' \
            -e 's/static phys_clicks alloc_pages(/static phys_bytes alloc_pages(/' \
            -e 's/phys_clicks mem = NO_MEM, i;/phys_bytes mem = NO_MEM, i;/' \
            "$vm/alloc.c" >> "$work/bitmap-old.c"
        ! cmp -s "$vm/alloc.c" "$work/bitmap-old.c"
        compile -ffunction-sections -fdata-sections -O2 -c "$work/bitmap-old.c" -o "$work/bitmap-old.$bits.o"
        "$target_ld" -m "$bitmap_emu" -e _start --gc-sections \
            "$work/bitmap-old.$bits.o" "$work/bitmap-client.$bits.o" -o "$work/bitmap-old.$bits"
        if [ "$bits" = 32 ]; then
            if [ "$execute_bitmap" = yes ]; then
                run_bitmap "$work/bitmap-old.$bits"
                echo 'PASS: historical ELF32 allocator behavior remains identical'
            fi
        else
            expected=$(awk '/CHECK\(third == 136/{print NR}' releasetools/test_x86_vm_physical_allocator.c)
            if "$work/bitmap-old.$bits"; then exit 1; else rc=$?; fi
            test "$rc" = "$expected"
            echo 'PASS: historical signed sentinel failure reproduced on ELF64'
        fi
    fi
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/source.64.o" -o "$work/source"
    "$work/source"
    echo 'PASS: actual VM module source bounds, short headers, physical and file overflow host cases'
fi
compile -c releasetools/test_x86_native_vm_boot_memory.c -o "$work/boot.o"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/boot.o" -o "$work/client"
    "$work/client"
    echo 'PASS: native VM boot memory range validator positive and negative host cases'
fi
compile -c releasetools/test_x86_native_boot_modules.c -o "$work/modules.o"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/modules.o" -o "$work/modules"
    "$work/modules"
    echo 'PASS: native kernel and VM module order, page ownership and 4 GiB limit'
fi
# Link the production physical allocator to the native root reservation.
# Host-only mapper fixtures model private aliases; the bitmap is actual VM
# alloc.c, not a second allocator. Native lane still checks exact ELF64 objects.
for unit in pt64_core pt64_vm_range pt64_vm_arena pt64_vm_reservation; do
    compile -ffunction-sections -fdata-sections -O2 -Wall -Wextra -Wmissing-field-initializers \
        -c "$vm/arch/$arch/$unit.c" -o "$work/$unit.o"
done
compile -ffunction-sections -fdata-sections -O2 -c "$vm/alloc.c" -o "$work/physical-alloc.o"
compile -ffunction-sections -fdata-sections -O2 -Wall -Wextra -Wmissing-field-initializers \
    -c releasetools/test_x86_native_vm_reservation.c -o "$work/reservation-client.o"
"${READELF:-readelf}" -h "$work/pt64_vm_reservation.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
grep -F 'Advanced Micro Devices X86-64' "$work/elf" >/dev/null
if [ "$native_archive" = yes ]; then reservation_emu=$emulation; else reservation_emu=elf_x86_64; fi
"$target_ld" -m "$reservation_emu" -r "$work/pt64_core.o" "$work/pt64_vm_range.o" \
    "$work/pt64_vm_arena.o" "$work/pt64_vm_reservation.o" "$work/physical-alloc.o" \
    -o "$work/reservation-joined.o"
"${NM:-nm}" -u "$work/reservation-joined.o" > "$work/reservation-imports"
if grep -E ' (pt64_vm_|vm_pt64_|alloc_mem$|free_mem$)' "$work/reservation-imports"; then exit 1; fi
echo "PASS: $label ELF64 actual VM physical allocator and native root reservation linked"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/reservation-joined.o" \
        "$work/reservation-client.o" -o "$work/reservation-client"
    "$work/reservation-client"
    echo 'PASS: actual VM bitmap ownership, allocation exhaustion, map/unmap failures, retained reservation and sealed root lifetime'
fi
