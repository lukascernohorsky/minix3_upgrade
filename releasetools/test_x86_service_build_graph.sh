#!/bin/sh
# Check the actual NBMake link dependency manifests. This does not link or
# execute a system service and does not synthesize missing AMD64 fragments.
set -eu
[ "$#" -eq 1 ] || [ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE [i386]" >&2; exit 2; }
arches="i386 x86_64"
if [ "$#" -eq 2 ]; then [ "$2" = i386 ] || exit 2; arches=i386; fi
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
query()
{
    directory=$1; shift
    MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$directory" \
        NETBSDSRCDIR="$root" MACHINE="$machine" MACHINE_ARCH="$arch" USETOOLS=no \
        MAKECONF=/dev/null DESTDIR="$work/stage" "$@"
}
check_link()
{
    directory=$1; prog=$2
    query "$directory" -V '${LDADD}' > "$work/links"
    query "$directory" -V "\${_DPADD.$prog}" > "$work/deps"
    # Preserve the production library order and duplicates; this is only an
    # inventory of dependencies used to trigger the actual program relink.
    awk '{for(i=1;i<=NF;i++) if($i~/^-l[[:alnum:]_]+$/) {
        print "lib" substr($i,3) ".a"
    }}' "$work/links" | sort -u > "$work/wanted"
    test -s "$work/wanted"
    while IFS= read -r lib; do
        awk -v expected="$work/stage/usr/lib/$lib" '
          {for(i=1;i<=NF;i++) if($i==expected) found=1}
          END{exit !found}' "$work/deps" || {
            echo "$arch $directory: missing relink dependency $lib" >&2; exit 1
        }
    done < "$work/wanted"
}
check_vm_backend()
{
    vm_dir="$root/minix/servers/vm"
    # No root-level fallback may make the legacy backend compile for AMD64.
    test ! -e "$vm_dir/pagetable.c"
    test -f "$vm_dir/arch/legacy/pagetable.c"
    test -f "$vm_dir/arch/legacy/pt_storage.h"
    query minix/servers/vm -V ".PATH" > "$work/vm-paths"
    case "$arch" in
        i386|earm)
            expected="$vm_dir/arch/legacy/pagetable.c"
            test -f "$vm_dir/arch/$arch/pt_storage.h"
            awk -v p="$vm_dir/arch/legacy" '{for(i=1;i<=NF;i++) if($i==p) count++} END{exit count!=1}' "$work/vm-paths"
            ;;
        x86_64)
            expected="$vm_dir/arch/x86_64/pagetable.c"
            awk -v legacy="$vm_dir/arch/legacy" -v native="$vm_dir/arch/x86_64" '{for(i=1;i<=NF;i++) {if($i==legacy) bad=1; if($i==native) count++}} END{exit bad || count!=1}' "$work/vm-paths"
            ;;
        *) return 2 ;;
    esac
    test "$(query minix/servers/vm -V '${VM_PAGETABLE_SOURCE}')" = "$expected"
    test "$(query minix/servers/vm -V '${VM_PAGETABLE_SRCS}')" = pagetable.c
    if [ "$arch" = x86_64 ]; then
        mkdir "$work/vm-pt64-object"
        MAKEOBJDIR="$work/vm-pt64-object" query minix/servers/vm -n pt64_core.o > "$work/pt64-command"
        grep -F "$vm_dir/arch/x86_64/pt64_core.c" "$work/pt64-command" >/dev/null
        MAKEOBJDIR="$work/vm-pt64-object" query minix/servers/vm -n pt64_vm_range.o > "$work/pt64-range-command"
        grep -F "$vm_dir/arch/x86_64/pt64_vm_range.c" "$work/pt64-range-command" >/dev/null
        MAKEOBJDIR="$work/vm-pt64-object" query minix/servers/vm -n pt64_vm_boot_image.o > "$work/pt64-boot-image-command"
        grep -F "$vm_dir/arch/x86_64/pt64_vm_boot_image.c" "$work/pt64-boot-image-command" >/dev/null
        MAKEOBJDIR="$work/vm-pt64-object" query minix/servers/vm -n pt64_vm_arena.o > "$work/pt64-arena-command"
        grep -F "$vm_dir/arch/x86_64/pt64_vm_arena.c" "$work/pt64-arena-command" >/dev/null
        MAKEOBJDIR="$work/vm-pt64-object" query minix/servers/vm -n pt64_vm_reservation.o > "$work/pt64-reservation-command"
        grep -F "$vm_dir/arch/x86_64/pt64_vm_reservation.c" "$work/pt64-reservation-command" >/dev/null
    fi
    mkdir "$work/vm-object-$arch"
    if [ -f "$expected" ]; then
        MAKEOBJDIR="$work/vm-object-$arch" query minix/servers/vm -n pagetable.o > "$work/backend-command"
        grep -F "$expected" "$work/backend-command" >/dev/null
    else
        test "$arch" = x86_64
        if MAKEOBJDIR="$work/vm-object-$arch" query minix/servers/vm -n pagetable.o > "$work/backend-command" 2>&1; then
            echo "Missing native backend was accepted by NBMake" >&2
            return 1
        fi
        grep -F "$expected" "$work/backend-command" >/dev/null
        ! grep -F "$vm_dir/arch/legacy/pagetable.c" "$work/backend-command"
    fi
    echo "PASS: $arch actual selected VM page-table source path (no cross-architecture fallback)"
}
for arch in $arches; do
    case "$arch" in i386) machine=i386;; x86_64) machine=amd64;; esac
    query minix/servers -V SUBDIR > "$work/services"
    awk '{for(i=1;i<=NF;i++)print $i}' "$work/services" | sort -u > "$work/list"
    printf '%s\n' devman ds input ipc is mib pm rs sched vfs vm | sort > "$work/expected"
    cmp "$work/list" "$work/expected"
    count=0
    while IFS= read -r svc; do
        check_link "minix/servers/$svc" "$svc"
        count=$((count+1))
    done < "$work/list"
    test "$count" = 11
    # Real common VM source graph, not a VM build or page-table test.
    printf '%s\n' main alloc utility exit fork break mmap slaballoc region pagefaults pagetable \
        rs pb regionavl mem_anon mem_directphys mem_anon_contig mem_shared mem_cache cache \
        vfs mem_file fdref acl dma_lease dma_lease_vm phys_owner > "$work/vm-names"
    if [ "$arch" = x86_64 ]; then
        printf "%s\n" pt64_core pt64_vm_range pt64_vm_boot_image pt64_vm_arena pt64_vm_reservation >> "$work/vm-names"
    fi
    sed 's/$/.c/' "$work/vm-names" > "$work/vm-sources"
    sed 's/$/.o/' "$work/vm-names" > "$work/vm-objects"
    query minix/servers/vm -V '${SRCS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++)print $i}' "$work/raw" > "$work/actual"
    cmp "$work/vm-sources" "$work/actual"
    query minix/servers/vm -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++)print $i}' "$work/raw" > "$work/actual"
    cmp "$work/vm-objects" "$work/actual"
    test "$(query minix/servers/vm -V '${MKPAE}')" = no
    query minix/servers/vm -V '${CPPFLAGS}' > "$work/vm-flags"
    awk -v expected="-I$root/minix/servers/vm/arch/$arch" \
        -v prefix="-I$root/minix/servers/vm/arch/" '
          {for(i=1;i<=NF;i++) if(index($i,prefix)==1) {
              if($i==expected) found++; else bad=1
          }} END{exit bad || found!=1}' "$work/vm-flags"
    echo "PASS: $arch actual VM source graph (25 shared + selected backend and native-only core where applicable; no VM build)"
    check_vm_backend
    if [ "$arch" = x86_64 ]; then
        for path in arch/x86_64/pagetable.c arch/x86_64/pt_storage.h; do
            if [ ! -f "minix/servers/vm/$path" ]; then
                echo "NOT QUALIFIED: AMD64 VM production $path absent"
            fi
        done
    fi
    if [ ! -f "minix/servers/vm/arch/$arch/pagetable.h" ]; then
        test "$arch" = x86_64
        echo "NOT QUALIFIED: AMD64 VM production page-table header absent"
    fi
    if [ "$arch" = x86_64 ]; then
        if query minix/kernel -V '${SRCS}' > "$work/kernel-gate" 2>&1; then
            echo "Unqualified native kernel graph accepted full build" >&2; exit 1
        fi
        grep -F "Native AMD64 kernel full link is not qualified" "$work/kernel-gate" >/dev/null
        query minix/kernel MINIX_AMD64_NATIVE_OBJECTS_ONLY=yes -V '${SRCS}' > "$work/kernel-sources"
        mkdir "$work/kernel-native-object"
        for unit in process pc boot_memory boot_memory_publish native_cr3 native_vm_lookup arch_do_vmctl boot_vm boot_stack native_pre_entry; do
            awk -v file="$unit.c" '{for (i=1;i<=NF;i++) if ($i==file) n++} END{exit n!=1}' "$work/kernel-sources"
            MAKEOBJDIR="$work/kernel-native-object" query minix/kernel MINIX_AMD64_NATIVE_OBJECTS_ONLY=yes -n "$unit.o" > "$work/kernel-command"
            grep -F "$root/minix/kernel/arch/x86_64/$unit.c" "$work/kernel-command" >/dev/null
            grep -F -- "-mno-red-zone" "$work/kernel-command" >/dev/null
            grep -F -- "-mcmodel=kernel" "$work/kernel-command" >/dev/null
        done
        awk '{for (i=1;i<=NF;i++) if ($i=="native_entry.S") n++} END{exit n!=1}' "$work/kernel-sources"
        MAKEOBJDIR="$work/kernel-native-object" query minix/kernel MINIX_AMD64_NATIVE_OBJECTS_ONLY=yes -n native_entry.o > "$work/kernel-command"
        grep -F "$root/minix/kernel/arch/x86_64/native_entry.S" "$work/kernel-command" >/dev/null
        for unit in pt64_core pt64_vm_range pt64_vm_arena pt64_vm_boot_image; do
            awk -v file="$unit.c" '{for (i=1;i<=NF;i++) if ($i==file) n++} END{exit n!=1}' "$work/kernel-sources"
            MAKEOBJDIR="$work/kernel-native-object" query minix/kernel MINIX_AMD64_NATIVE_OBJECTS_ONLY=yes -n "$unit.o" > "$work/kernel-command"
            grep -F "$root/minix/servers/vm/arch/x86_64/$unit.c" "$work/kernel-command" >/dev/null
        done
        echo "PASS: AMD64 actual kernel object graph and fail-closed full-link gate"
        echo "NOT QUALIFIED: AMD64 kernel full link, firmware entry producer and active MMU not qualified"
    elif [ -f "minix/kernel/arch/$arch/Makefile.inc" ]; then
        check_link minix/kernel kernel
        script=$(query minix/kernel -V '${LINKERSCRIPT}')
        test "$script" = "$root/minix/kernel/arch/$arch/kernel.lds"
        awk -v expected="$script" '
          {for(i=1;i<=NF;i++) if($i==expected) found=1}
          END{exit !found}' "$work/deps"
        echo "PASS: $arch production kernel link dependencies include libraries and linker script"
    else
        test "$arch" = x86_64
        echo "NOT QUALIFIED: AMD64 kernel production architecture fragment absent"
    fi
    echo "PASS: $arch $count actual production service link dependency manifests (no target link or execution)"
done
# The default multi-architecture check also preserves the existing ARM backend.
if [ "$arches" != i386 ]; then
    arch=earm
    machine=evbarm
    check_vm_backend
fi
