#!/bin/sh
# Test actual MINIX-target GAS, LD and readelf produced by the component
# build. Trivial ELF objects/executables are inspected, never executed.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 32|64 built-binutils-directory" >&2; exit 2; }
bits=$1
case "$bits" in
    32) target=i586-elf32-minix; emulation=elf_i386_minix; machine='Intel 80386'; reg=eax ;;
    64) target=x86_64-elf64-minix; emulation=elf_x86_64_minix; machine='Advanced Micro Devices X86-64'; reg=eax ;;
    *) exit 2;;
esac
build=$(CDPATH= cd -- "$2" && pwd -P)
as="$build/gas/as-new"
ld="$build/ld/ld-new"
readelf="$build/binutils/readelf"
for exe in "$as" "$ld" "$readelf"; do test -x "$exe"; done
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C

"$as" --version | grep -F "$target"
"$ld" -V > "$work/emulations"
actual=$(awk '/Supported emulations:/ {getline; print $1; exit}' "$work/emulations")
test "$actual" = "$emulation"

cat > "$work/callee.s" <<EOF_ASM
.text
.globl ordinary_value
.type ordinary_value,@function
ordinary_value:
    movl \$42, %$reg
    ret
.size ordinary_value, .-ordinary_value
EOF_ASM
cat > "$work/caller.s" <<'EOF_ASM'
.text
.globl ordinary_entry
.type ordinary_entry,@function
ordinary_entry:
    call ordinary_value
    ret
.size ordinary_entry, .-ordinary_entry
EOF_ASM

# Validate the actual MINIX identification note generated from in-tree
# definitions using target headers and the default target assembler.
sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc"
sh usr.bin/genassym/genassym.sh -- "${CC:-cc}" "-m$bits" \
    -ffreestanding -fno-builtin -nostdinc -D__minix -D__NetBSD__ -D_MINIX \
    -D_NETBSD_SOURCE "-DELFSIZE=$bits" "-I$work/inc" -Iminix/include \
    -Iinclude -Isys -Icommon/include \
    < lib/csu/common/sysident_assym.cf > "$work/inc/sysident_assym.h"
"${CC:-cc}" "-m$bits" -E -x assembler-with-cpp -nostdinc \
    -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE "-DELFSIZE=$bits" \
    "-I$work/inc" -Iminix/include -Iinclude -Isys -Icommon/include \
    lib/csu/common/sysident.S -o "$work/note.s"

"$as" -o "$work/caller.o" "$work/caller.s"
"$as" "--$bits" -o "$work/callee.o" "$work/callee.s"
"$as" -o "$work/note.o" "$work/note.s"
"$ld" -r -o "$work/combined.o" "$work/caller.o" "$work/callee.o" "$work/note.o"
"$ld" -m "$emulation" -e ordinary_entry -o "$work/ordinary.elf" "$work/combined.o"
for file in caller.o callee.o note.o combined.o ordinary.elf; do
    "$readelf" -h "$work/$file" > "$work/header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
    grep -Eq "Machine:[[:space:]]+$machine" "$work/header"
done
"$readelf" -h "$work/combined.o" | grep -Eq 'Type:[[:space:]]+REL'
"$readelf" -h "$work/ordinary.elf" | grep -Eq 'Type:[[:space:]]+EXEC'
"$readelf" -sW "$work/combined.o" > "$work/symbols"
for sym in ordinary_value ordinary_entry; do
    awk -v sym="$sym" '$8==sym && $4=="FUNC" && $7!="UND" {found=1} END{exit !found}' "$work/symbols"
done
"$readelf" -n "$work/ordinary.elf" > "$work/notes"
grep -Eq 'Minix[[:space:]]+0x00000004' "$work/notes"
echo "PASS: actual $target default and explicit GAS, default LD partial link, $emulation static ELF$bits link and MINIX note (not executed)"
