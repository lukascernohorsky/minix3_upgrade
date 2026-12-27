#!/bin/sh
# Compile real VFS, fsdriver and MIB production source inventories against
# the selected installed SDK. Do not link or execute target services.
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
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
x86_archive_check_input "$headers"

# Bind compilation to each actual SRCS assignment, including the optional
# VFS coverage translation unit under USE_COVERAGE. Reject omissions/extra
# source files rather than letting an incomplete local glob pass.
manifest()
{
    directory=$1; expected=$2
    awk '
        /^SRCS[[:space:]]*\+?=/ {
            sub(/^SRCS[[:space:]]*\+?=[[:space:]]*/, "")
            active=1
        }
        active {
            more=(sub(/\\[[:space:]]*$/, "")>0)
            for(i=1;i<=NF;i++) {
                if ($i !~ /^[A-Za-z0-9_]+[.]c$/) exit 2
                print $i
            }
            active=more
        }
        END {if(active) exit 2}
    ' "$directory/Makefile" > "$work/raw"
    sort "$work/raw" > "$work/list"
    test "$(wc -l < "$work/list")" -eq "$expected"
    test "$(sort -u "$work/list" | wc -l)" -eq "$expected"
    for src in "$directory/"*.c; do test -f "$src"; printf '%s\n' "${src##*/}"; done |
        sort > "$work/actual"
    cmp "$work/list" "$work/actual"
    while IFS= read -r src; do printf '%s/%s\n' "$directory" "$src"; done < "$work/list"
}
manifest minix/servers/vfs 33 > "$work/sources"
manifest minix/lib/libfsdriver 6 >> "$work/sources"
manifest minix/servers/mib 8 >> "$work/sources"
test "$(wc -l < "$work/sources")" -eq 47

cat > "$work/representation.c" <<'C'
#include <minix/service.h>
#include <minix/boot_proc_count.h>
#include <minix/fsdriver.h>
#include <minix/mbr_partition.h>
#include <uvm/uvm_exp_sysctl.h>
_Static_assert(NR_PARTITIONS==4 && sizeof(struct part_entry)==16 &&
    offsetof(struct part_entry, lowsec)==8, "unchanged common MBR layout");
_Static_assert(sizeof(struct uvmexp_sysctl)==77*8 &&
    offsetof(struct uvmexp_sysctl, ncolors)==76*8, "unchanged VM statistics ABI");
#include "servers/vfs/exec_stack.h"
#include "servers/vfs/elf_core_layout.h"
_Static_assert(sizeof(elf_core_size_t)==sizeof(Elf_Addr), "class-specific ELF segment size");
_Static_assert(NR_BOOT_PROCS == NR_TASKS + LAST_SPECIAL_PROC_NR + 1,
    "common process-count formula unchanged");
_Static_assert(sizeof(((struct fsdriver_data *)0)->ptr) == sizeof(void *),
    "local filesystem buffer uses a native pointer");
#if defined(__x86_64__) && defined(__LP64__)
#if defined(KERN_CALL_VECTOR_ORIG) || defined(IPC_VECTOR_ORIG) || defined(VECTOR)
#error Common services must not invent native trap or IRQ routing
#endif
#endif
int main(void)
{
#if defined(__LP64__)
    const vir_bytes base = (vir_bytes)UINT64_C(0x100000000);
#else
    const vir_bytes base = (vir_bytes)0x70000000U;
#endif
    vir_bytes addr=0;
    int offset=-1;
    struct fsdriver_data data;
    if (!vfs_exec_arg0_position(base,base+64,128,5,&offset,&addr) ||
        offset!=64 || addr!=base+59) return 1;
    /* An ordinary malformed or missing argument is rejected before use. */
    if (vfs_exec_arg0_position(base,base,128,5,&offset,&addr) ||
        vfs_exec_arg0_position(base,base+128,128,5,&offset,&addr) ||
        vfs_exec_arg0_position(base,base+64,4,5,&offset,&addr) ||
        vfs_exec_arg0_position(base,base+64,128,0,&offset,&addr)) return 2;
    if (offset!=64 || addr!=base+59) return 3;
    data.endpt=SELF;
    data.ptr=(char *)(base+64);
    data.size=128;
    if ((vir_bytes)data.ptr!=base+64 || data.endpt!=SELF || data.size!=128)
        return 4;
    {
        Elf_Ehdr eh;
        Elf_Phdr ph;
        const elf_core_size_t bytes = (elf_core_size_t)base + 1;
        fill_elf_header(&eh, 2);
        fill_prog_header(&ph, PT_LOAD, (Elf_Off)bytes, (Elf_Addr)base,
            PF_R | PF_W, bytes, bytes + 1);
        if (eh.e_ident[EI_CLASS] != ELF_TARG_CLASS ||
            eh.e_machine != ELF_TARG_MACH || eh.e_type != ET_CORE ||
            eh.e_ehsize != sizeof(eh) || eh.e_phentsize != sizeof(ph) ||
            eh.e_phoff != sizeof(eh) || eh.e_phnum != 2 ||
            ph.p_type != PT_LOAD || ph.p_offset != (Elf_Off)bytes ||
            ph.p_vaddr != (Elf_Addr)base || ph.p_flags != (PF_R | PF_W) ||
            ph.p_filesz != bytes || ph.p_memsz != bytes + 1 ||
            ph.p_paddr != 0 || ph.p_align != 0) return 5;
        {
            Elf_Phdr pair[2];
            fill_prog_header(&pair[0], PT_NOTE, 0, 0, PF_R, bytes, 0);
            fill_prog_header(&pair[1], PT_LOAD, 0, (Elf_Addr)base, PF_R, 8, 8);
            if (!elf_core_assign_offsets(pair, 2) ||
                pair[0].p_offset != sizeof(Elf_Ehdr)+2*sizeof(Elf_Phdr) ||
                pair[1].p_offset != pair[0].p_offset+bytes) return 6;
            pair[0].p_filesz = (elf_core_size_t)~(elf_core_size_t)0;
            if (elf_core_assign_offsets(pair, 2)) return 7;
            pair[0].p_filesz = 1;
            pair[1].p_vaddr = (Elf_Addr)~(Elf_Addr)0-1;
            if (elf_core_assign_offsets(pair, 2)) return 8;
        }
    }
    return 0;
}
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    count=0; blocked=0
    while IFS= read -r src; do
        set --; case "$src" in */gcov.c) set -- -DUSE_COVERAGE;; esac
        obj="$work/$(printf '%s' "$src"|tr / _).$bits.o"
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
            -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 "$@" -nostdinc -I"$inc" \
            -isystem "$builtin" -ffreestanding -fno-builtin -std=gnu99 -Wformat -Werror \
            -Iminix -Ilib/libc/include -c "$src" -o "$obj"
        "${READELF:-readelf}" -h "$obj" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
        count=$((count+1))
    done < "$work/sources"
    case "$bits" in 32) test "$count:$blocked" = 47:0;; 64) test "$count:$blocked" = 47:0;; esac
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -nostdinc \
        -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin -std=gnu99 \
        -Wall -Wextra -Werror -Iminix -Ilib/libc/include \
        -c "$work/representation.c" -o "$work/representation$bits.o"
    "${READELF:-readelf}" -h "$work/representation$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    echo "PASS: $label ELF$bits actual VFS/fsdriver/MIB $count/47 objects; $blocked named native dependencies"
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/representation64.o" -o "$work/host"
    "$work/host"
    echo 'PASS: host-ABI ELF64 actual native argument-offset helper and filesystem local data representation'
fi

sh "$root/releasetools/test_x86_native_libexec.sh" "$headers"

sh "$root/releasetools/test_x86_native_vmctl_wire.sh" "$headers"

sh "$root/releasetools/test_x86_native_sef_state.sh" "$headers"

sh "$root/releasetools/test_x86_native_proc_snapshot.sh" "$headers"

sh "$root/releasetools/test_x86_native_saved_frame.sh" "$headers"

sh "$root/releasetools/test_x86_native_proc_layout.sh" "$headers"

sh "$root/releasetools/test_x86_native_cpu_tables.sh" "$headers"

sh "$root/releasetools/test_x86_native_user_return.sh" "$headers"

sh "$root/releasetools/test_x86_native_clock_width.sh" "$headers"

sh "$root/releasetools/test_x86_native_vm_regionavl.sh" "$headers"

sh "$root/releasetools/test_x86_native_vm_pt64.sh" "$headers"
sh "$root/releasetools/test_x86_native_boot_image.sh" "$headers"
sh "$root/releasetools/test_x86_native_boot_memory.sh" "$headers"
sh "$root/releasetools/test_x86_native_cr3.sh" "$headers"
sh "$root/releasetools/test_x86_native_kernel_vm_root.sh" "$headers"
sh "$root/releasetools/test_x86_initial_vm_boot.sh" "$headers"
sh "$root/releasetools/test_x86_native_loader.sh" "$headers"
sh "$root/releasetools/test_x86_native_vm_service_objects.sh" "$headers"
sh "$root/releasetools/test_x86_native_stack_width.sh" "$headers"
