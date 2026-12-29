#!/bin/sh
# Produce the exact install inputs while keeping symbol-rich ELFs for QEMU.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 USERLAND_DIRECTORY" >&2; exit 2; }
cd "$1"
export LC_ALL=C
grep -Ex 'ELF64 IPC(56|120)' profile >/dev/null
case "${X86_STARTUP_UTILITIES:-no}" in
    no) ;;
    yes) test "${X86_LOGIN_ROOT:-no}" = yes || exit 2;;
    *) exit 2;;
esac
programs="init sh getty"
if [ "${X86_LOGIN_ROOT:-no}" = yes ]; then programs="$programs rcorder login sleep sysenv expr stty"; fi
if [ "${X86_STARTUP_UTILITIES:-no}" = yes ]; then programs="$programs date cat mkdir rm mv chmod hostname sync"; fi
for program in $programs; do test -s "$program.elf" || exit 1; done
mkdir install
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/install"
for program in $programs; do
    src=$program.elf
    dst=install/$src
    "${OBJCOPY:-objcopy}" --strip-all "$src" "$dst"
    # Check all mapped bytes except the section-directory fields changed
    # by stripping. Keep ELF entry and the complete program table identical.
    for file in "$src" "$dst"; do
        "${READELF:-readelf}" -lW "$file" > "$work/$file.phdr"
        awk '/Section to Segment/{exit} {print}' "$work/$file.phdr" > "$work/$file.plan"
        awk '$1=="LOAD"{print $2,$5}' "$work/$file.phdr" > "$work/$file.loads"
        test -s "$work/$file.loads"
        (
            while read -r offset size; do
                if [ "$((offset))" -eq 0 ]; then
                    # e_shoff, e_shnum, e_shstrndx may change.
                    dd if="$file" bs=1 count=40 2>/dev/null
                    dd if="$file" bs=1 skip=48 count=12 2>/dev/null
                    offset=64; size=$((size-64))
                fi
                dd if="$file" bs=1 skip="$((offset))" count="$((size))" 2>/dev/null
            done < "$work/$file.loads"
        ) > "$work/$file.mapped"
    done
    cmp "$work/$src.plan" "$work/$dst.plan"
    cmp "$work/$src.mapped" "$work/$dst.mapped"
done
cp profile install/
