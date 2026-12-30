#!/bin/sh
# Produce the exact install inputs while keeping symbol-rich ELFs for QEMU.
# Publish only a fully checked qualification directory; no target execution.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 USERLAND_DIRECTORY" >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
. "$here/amd64_shell_stage_inventory.sh"
cd "$1"
export LC_ALL=C
[ -f profile ] && [ ! -L profile ] || exit 1
profile=$(cat profile)
case "$profile" in 'ELF64 IPC56'|'ELF64 IPC120') ;; *) exit 1;; esac
# One exact record, not a match anywhere in a longer/ambiguous file.
[ "$(wc -l < profile | tr -d ' ')" -eq 1 ] || exit 1
if [ -n "${X86_IPC_PAYLOAD:-}" ]; then
    [ "$profile" = "ELF64 IPC$X86_IPC_PAYLOAD" ] || exit 1
fi
case "${X86_STARTUP_UTILITIES:-no}" in
    no) ;;
    yes) test "${X86_LOGIN_ROOT:-no}" = yes || exit 2;;
    *) exit 2;;
esac
case "${X86_LOGIN_ROOT:-no}" in no|yes) ;; *) exit 2;; esac
programs="init sh getty"
if [ "${X86_LOGIN_ROOT:-no}" = yes ]; then programs="$programs rcorder login sleep sysenv expr stty"; fi
if [ "${X86_STARTUP_UTILITIES:-no}" = yes ]; then programs="$programs date cat mkdir rm mv chmod hostname sync ps printroot ramdisk mount umount readclock id uname fmt cut wc sysctl fsck fsck_mfs minix-service devmand"; fi
for program in $programs; do
    [ -f "$program.elf" ] && [ ! -L "$program.elf" ] && [ -s "$program.elf" ] || exit 1
done
# Serialise publishers in this directory. Keep an existing completed stage.
[ ! -e install ] && [ ! -L install ] || { echo 'install already exists' >&2; exit 1; }
lock=.install.lock
mkdir "$lock" || exit 1
work=; stage=
cleanup()
{
    [ -z "$work" ] || rm -rf "$work"
    [ -z "$stage" ] || rm -rf "$stage"
    rmdir "$lock"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
[ ! -e install ] && [ ! -L install ] || exit 1
stage=$(mktemp -d .install.XXXXXX)
work=$(mktemp -d)
readelf=${READELF:-readelf}
objcopy=${OBJCOPY:-objcopy}
check_elf()
{
    file=$1; prefix=$2
    "$readelf" -hW "$file" > "$work/$prefix.header"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/$prefix.header"
    grep -Eq 'Data:.*little endian' "$work/$prefix.header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$work/$prefix.header"
    grep -Eq 'Machine:[[:space:]]+Advanced Micro Devices X86-64' "$work/$prefix.header"
    "$readelf" -nW "$file" > "$work/$prefix.notes"
    grep -Eq '^[[:space:]]*Minix[[:space:]]' "$work/$prefix.notes"
    "$readelf" -lW "$file" > "$work/$prefix.phdr"
    if grep -Eq '^[[:space:]]*(INTERP|DYNAMIC)[[:space:]]' "$work/$prefix.phdr"; then exit 1; fi
    awk '/Section to Segment/{exit} {print}' "$work/$prefix.phdr" > "$work/$prefix.plan"
    awk '$1=="LOAD"{print $2,$5,$6}' "$work/$prefix.phdr" > "$work/$prefix.loads"
    test -s "$work/$prefix.loads"
    bytes=$(wc -c < "$file" | tr -d ' ')
    # Reject incomplete mapped segments rather than accepting a short dd read.
    (
        while read -r offset size memory; do
            offset=$((offset)); size=$((size)); memory=$((memory))
            [ "$offset" -ge 0 ] && [ "$size" -ge 0 ] && [ "$memory" -ge "$size" ] || exit 1
            [ "$offset" -le "$bytes" ] && [ "$size" -le "$((bytes-offset))" ] || exit 1
            if [ "$offset" -eq 0 ]; then
                [ "$size" -ge 64 ] || exit 1
                # e_shoff, e_shnum, e_shstrndx may change when stripped.
                dd if="$file" bs=1 count=40 2>/dev/null
                dd if="$file" bs=1 skip=48 count=12 2>/dev/null
                offset=64; size=$((size-64))
            fi
            tail -c "+$((offset+1))" "$file" > "$work/$prefix.tail"
            head -c "$size" "$work/$prefix.tail" > "$work/$prefix.range"
            [ "$(wc -c < "$work/$prefix.range")" -eq "$size" ] || exit 1
            cat "$work/$prefix.range"
        done < "$work/$prefix.loads"
    ) > "$work/$prefix.mapped"
}
for program in $programs; do
    src=$program.elf
    dst=$stage/$src
    check_elf "$src" source
    "$objcopy" --strip-all "$src" "$dst"
    [ -f "$dst" ] && [ ! -L "$dst" ] && [ -s "$dst" ] || exit 1
    check_elf "$dst" installed
    # Keep ELF entry and complete program table identical; every mapped byte
    # except the ELF section-directory fields must remain identical.
    cmp "$work/source.plan" "$work/installed.plan"
    cmp "$work/source.mapped" "$work/installed.mapped"
done
printf '%s\n' "$profile" > "$stage/profile"
amd64_stage_inventory "$stage" $programs > "$stage/inventory.sha256"
amd64_check_stage_inventory "$stage" $programs
chmod 0755 "$stage"
[ ! -e install ] && [ ! -L install ] || exit 1
mv "$stage" install
stage=
