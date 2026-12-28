#!/bin/sh
# Produce a deterministic qualification-only MFS filesystem using
# actual checked-out host compatibility and mkfs.mfs code. No target execution.
set -eu
[ "$#" -eq 3 ] || [ "$#" -eq 4 ] || { echo "usage: $0 NBMAKE MFS_ELF OUTPUT_DIRECTORY [USERLAND_DIRECTORY]" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
mfs_dir=$(cd "$(dirname "$2")" && pwd -P)
mfs="$mfs_dir/$(basename "$2")"
test -f "$mfs"
out=$(cd "$3" && pwd -P)
userland=
if [ "$#" -eq 3 ] && [ -n "${X86_QUALIFICATION_USERLAND:-}" ]; then
    set -- "$@" "$X86_QUALIFICATION_USERLAND"
fi
if [ "$#" -eq 4 ]; then userland=$(cd "$4" && pwd -P); fi
for name in imgrd.mfs imgrd.o; do
    if [ -e "$out/$name" ] || [ -L "$out/$name" ]; then exit 1; fi
done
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
    inodes=32; blocks=128
    set -- imgrd.mfs mfs.elf marker
    if [ -n "$userland" ]; then
        grep -Ex 'ELF64 IPC(56|120)' "$userland/profile" >/dev/null
        if [ -n "${X86_IPC_PAYLOAD:-}" ]; then
            grep -Fx "ELF64 IPC$X86_IPC_PAYLOAD" "$userland/profile" >/dev/null
        fi
        for program in sh init getty; do
            cp "$userland/$program.elf" "$program.elf"
        done
        for program in sh init getty mfs; do
            "${READELF:-readelf}" -hW "$program.elf" > header
            grep -Eq 'Class:[[:space:]]+ELF64' header
            grep -Eq 'Type:[[:space:]]+EXEC' header
            grep -F 'Advanced Micro Devices X86-64' header >/dev/null
            "${READELF:-readelf}" -lW "$program.elf" > segments
            if grep -Eq 'INTERP|DYNAMIC' segments; then exit 1; fi
        done
        for src in ttys gettytab rc rc.subr rc.conf rc.minix defaults/rc.conf rc.d/minixrc; do
            cp "$root/etc/$src" "$(echo "$src" | tr / _)"
        done
        set -- "$@" sh.elf init.elf getty.elf ttys gettytab rc rc.subr rc.conf rc.minix defaults_rc.conf rc.d_minixrc
        # Five metadata blocks, 13 directories, 16 free blocks.
        inodes=64; blocks=34
        for file in mfs.elf marker sh.elf init.elf getty.elf ttys gettytab rc rc.subr rc.conf rc.minix defaults_rc.conf rc.d_minixrc; do
            touch -t 202311142213.20 "$file"
            n=$(( ($(wc -c < "$file") + 4095) / 4096 ))
            test "$n" -gt 0 && test "$n" -le 1031 || exit 1
            blocks=$((blocks+n))
            if [ "$n" -gt 7 ]; then blocks=$((blocks+1)); fi
        done
        test "$blocks" -le 4096
    fi
    printf 'boot\n%s %s\n' "$blocks" "$inodes" > proto
    cat >> proto <<'PROTO'
d--755 0 0
 service d--755 0 0
  mfs ---755 0 0 mfs.elf
 $
 marker ---644 0 0 marker
 dev d--755 0 0
  console c--600 0 0 4 0
PROTO
    if [ -n "$userland" ]; then
        cat >> proto <<'PROTO'
  null c--666 0 2 1 3
  tty c--666 0 0 5 0
  ttyc1 c--600 0 4 4 1
  ttyc2 c--600 0 4 4 2
  ttyc3 c--600 0 4 4 3
 $
 bin d--755 0 0
  sh ---755 0 0 sh.elf
 $
 sbin d--755 0 0
  init ---755 0 0 init.elf
 $
 usr d--755 0 0
  libexec d--755 0 0
   getty ---755 0 0 getty.elf
  $
 $
 etc d--755 0 0
  ttys ---644 0 0 ttys
  gettytab ---644 0 0 gettytab
  rc ---755 0 0 rc
  rc.subr ---644 0 0 rc.subr
  rc.conf ---644 0 0 rc.conf
  rc.minix ---755 0 0 rc.minix
  defaults d--755 0 0
   rc.conf ---644 0 0 defaults_rc.conf
  $
  rc.d d--755 0 0
   minixrc ---755 0 0 rc.d_minixrc
  $
 $
 var d--755 0 0
  run d--755 0 0
 $
 $
 tmp d--755 0 0
PROTO
    fi
    printf ' $\n$\n' >> proto
    "$work/mkfs.mfs" -T 1700000000 -B 4096 -l imgrd.mfs proto > layout.txt
    "$work/mkfs.mfs" -T 1700000000 -B 4096 repeat.mfs proto
    cmp imgrd.mfs repeat.mfs
    test "$(wc -c < imgrd.mfs | tr -d ' ')" = "$((blocks*4096))"
    test "$(od -An -v -tx1 -j 1048 -N 2 imgrd.mfs | tr -d ' \n')" = 5a4d
    test "$(od -An -v -tx1 -j 1052 -N 2 imgrd.mfs | tr -d ' \n')" = 0010
    grep -Eq 'Inode[[:space:]]+2: service$' layout.txt
    grep -Eq 'Inode[[:space:]]+3: mfs$' layout.txt
    grep -Eq 'Inode[[:space:]]+4: marker$' layout.txt
    "$work/check-mfs" "$@"
    if [ -n "$userland" ]; then
        mv sh.elf saved-sh
        cp init.elf sh.elf
        if "$work/check-mfs" "$@" >/dev/null 2>&1; then exit 1; fi
        mv saved-sh sh.elf
    fi
    # Inode 6 is the console in both layouts.
    printf "\000" | dd of=imgrd.mfs bs=1 seek=16704 conv=notrunc 2>/dev/null
    if "$work/check-mfs" "$@" >/dev/null 2>&1; then exit 1; fi
    mv repeat.mfs imgrd.mfs
    printf "%s\n" "different fixture value" > marker
    if "$work/check-mfs" "$@" >/dev/null 2>&1; then
        echo "MFS content check falsely accepted different marker" >&2; exit 1
    fi
)
(set -C; cat "$work/image/imgrd.mfs" > "$out/imgrd.mfs")
if [ -z "$userland" ]; then
    echo "PASS: actual host mkfs.mfs, deterministic qualification-only MFS image (524288 bytes)"
else
    echo "PASS: deterministic userland MFS ($(wc -c < "$out/imgrd.mfs") bytes, no boot)"
fi
