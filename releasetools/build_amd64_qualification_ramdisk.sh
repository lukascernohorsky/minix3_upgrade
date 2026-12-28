#!/bin/sh
# Produce a small deterministic qualification-only MFS filesystem using
# actual checked-out host compatibility and mkfs.mfs code. No target execution.
set -eu
[ "$#" -eq 3 ] || { echo "usage: $0 NBMAKE MFS_ELF OUTPUT_DIRECTORY" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
mfs_dir=$(cd "$(dirname "$2")" && pwd -P)
mfs="$mfs_dir/$(basename "$2")"
test -f "$mfs"
out=$(cd "$3" && pwd -P)
test ! -e "$out/imgrd.mfs" && test ! -e "$out/imgrd.o"
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C TZ=UTC0
hostcc=$(command -v cc)
hostar=$(command -v ar)
hostostype="$(uname -s)-$(uname -r)-$(uname -m)"
tooldir="$work/tools"
mkdir "$tooldir" "$work/compat" "$work/host-mkdep" "$work/binstall"
hostmake()
{
    directory=$1; shift
    MAKEOBJDIR="$work/$directory" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/tools/$directory" \
        MACHINE=i386 MACHINE_ARCH=i386 MINIX_IPC_PAYLOAD=56 MINIX_EXPECTED_IPC_PAYLOAD=56 NETBSDSRCDIR="$root" TOOLDIR="$tooldir" \
        USETOOLS=yes MAKECONF=/dev/null HOST_OSTYPE="$hostostype" HOST_CC="$hostcc" HOST_AR="$hostar" "$@"
}
run_host()
{
    if ! hostmake "$@" > "$work/host.log" 2>&1; then cat "$work/host.log"; exit 1; fi
}
run_host compat all
run_host host-mkdep all
run_host binstall COMPATOBJ="$work/compat" HOST_MKDEP_OBJ="$work/host-mkdep" all
run_host compat HOST_MKDEP_OBJ="$work/host-mkdep" INSTALL_OBJ="$work/binstall" install
cmp "$work/compat/libnbcompat.a" "$tooldir/lib/libnbcompat.a"
cmp "$work/compat/nbtool_config.h" "$tooldir/include/compat/nbtool_config.h"
mkfs="$root/minix/usr.sbin/mkfs.mfs"
"$hostcc" -I"$mkfs/v3" -I"$tooldir/include/compat" -I"$root/tools/compat" \
    -DHAVE_NBTOOL_CONFIG_H=1 -O2 "$mkfs/mkfs.c" "$tooldir/lib/libnbcompat.a" -o "$work/mkfs.mfs"
 "$hostcc" -std=c11 -O2 -Wall -Wextra -Werror "$root/releasetools/test_amd64_qualification_mfs.c" -o "$work/check-mfs"
mkdir "$work/image"
cp "$mfs" "$work/image/mfs.elf"
printf '%s\n' 'MINIX amd64 qualification only' > "$work/image/marker"
# -T and -d are mutually exclusive in mkfs; set source timestamp as well.
touch -t 202311142213.20 "$work/image/mfs.elf" "$work/image/marker"
(
    cd "$work/image"
    cat > proto <<'PROTO'
boot
128 32
d--755 0 0
 service d--755 0 0
  mfs ---755 0 0 mfs.elf
 $
 marker ---644 0 0 marker
 dev d--755 0 0
  console c--600 0 0 4 0
 $
$
PROTO
    "$work/mkfs.mfs" -T 1700000000 -B 4096 -l imgrd.mfs proto > layout.txt
    "$work/mkfs.mfs" -T 1700000000 -B 4096 repeat.mfs proto
    cmp imgrd.mfs repeat.mfs
    test "$(wc -c < imgrd.mfs | tr -d ' ')" = 524288
    test "$(od -An -v -tx1 -j 1048 -N 2 imgrd.mfs | tr -d ' \n')" = 5a4d
    test "$(od -An -v -tx1 -j 1052 -N 2 imgrd.mfs | tr -d ' \n')" = 0010
    grep -Eq 'Inode[[:space:]]+2: service$' layout.txt
    grep -Eq 'Inode[[:space:]]+3: mfs$' layout.txt
    grep -Eq 'Inode[[:space:]]+4: marker$' layout.txt
    "$work/check-mfs" imgrd.mfs mfs.elf marker
    printf "%s\n" "different fixture value" > wrong-marker
    if "$work/check-mfs" imgrd.mfs mfs.elf wrong-marker >/dev/null 2>&1; then
        echo "MFS content check falsely accepted different marker" >&2; exit 1
    fi
)
cp "$work/image/imgrd.mfs" "$out/imgrd.mfs"
printf 'PASS: actual host mkfs.mfs, deterministic qualification-only MFS image (524288 bytes)\n'
