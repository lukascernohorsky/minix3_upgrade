#!/bin/sh
# Check the actual NBMake link dependency manifests. This does not link or
# execute a system service and does not synthesize missing AMD64 fragments.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 NBMAKE" >&2; exit 2; }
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
for arch in i386 x86_64; do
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
        vfs mem_file fdref acl dma_lease dma_lease_vm > "$work/vm-names"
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
    echo "PASS: $arch actual VM common source graph (26 objects; target architecture path, no VM build)"
    if [ ! -f "minix/servers/vm/arch/$arch/pagetable.h" ]; then
        test "$arch" = x86_64
        echo "NOT QUALIFIED: AMD64 VM production page-table header absent"
    fi
    if [ -f "minix/kernel/arch/$arch/Makefile.inc" ]; then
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
