#!/bin/sh
# Build the actual freestanding EFI loader, not a probe or installer.
set -eu
[ "$#" = 2 ] || { echo "usage: $0 NBMAKE SDK" >&2; exit 2; }
nbmake=$(realpath "$1")
sdk=$(cd "$2/ELF64" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
cleanup()
{
    rc=$?
    trap - EXIT
    if [ "$rc" -ne 0 ]; then
        echo "ERROR: native PE32+ EFI build/validation failed (status $rc)" >&2
        for f in build.log pe sections pe-symbols relocations; do
            if [ -f "$work/$f" ]; then
                echo "--- $f ---" >&2
                cat "$work/$f" >&2
            fi
        done
    fi
    rm -rf "$work"
    exit "$rc"
}
trap cleanup EXIT
check()
{
    label=$1; shift
    if ! "$@"; then
        echo "ERROR: EFI validation: $label" >&2
        exit 1
    fi
}
arch=$root/minix/kernel/arch/x86_64
loader=$arch/bootloader
cc=${CC:-cc}; ld=${LD:-ld}; readelf=${READELF:-readelf}
builtin=$("$cc" -print-file-name=include)
payload=$(awk '$1=="#define" && $2=="MINIX_IPC_CONFIG_PAYLOAD_BYTES" {print $3}' "$sdk/minix/ipc_abi_config.h")
case "$payload" in 56|120) ;; *) exit 2;; esac
cppflags="-D__NetBSD__ -D__minix -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ -nostdinc -I$sdk -isystem $builtin -I$root/minix -I$arch/include -I$arch -I$loader -I$root/sys -I$root/sys/external/bsd/gnu-efi/dist/inc -DGNU_EFI_USE_MS_ABI -DMINIX_AMD64_EFI_SEPARATE_SERIAL"
case "${AMD64_BMAKE_EFI_PROFILE:-development}" in
    development) ;;
    installed)
        # Qualification-only build. Never export via the existing RAM-root
        # media path or advertise an installed-disk boot.
        [ -z "${AMD64_BMAKE_EFI_EXPORT_DIR:-}" ] || exit 2
        cppflags="$cppflags -DMINIX_AMD64_EFI_INSTALLED_PROFILE";;
    *) exit 2;;
esac
cflags="-m64 -std=gnu99 -fshort-wchar -ffreestanding -fpie -fvisibility=hidden -fno-ident -fno-builtin -fno-stack-protector -U_FORTIFY_SOURCE -mno-red-zone -mgeneral-regs-only -fno-asynchronous-unwind-tables -O2 -Werror"
"$nbmake" -r -C "$work" -f "$loader/Makefile.efi" SRCTOP="$root" \
    CC="$cc" LD="$ld" NM="${NM:-nm}" READELF="$readelf" CPPFLAGS="$cppflags" CFLAGS="$cflags" > "$work/build.log" 2>&1
image="$work/BOOTX64.EFI"
"${OBJDUMP:-objdump}" -p "$image" > "$work/pe"
check 'x86-64 PE format' grep -Fq 'file format pei-x86-64' "$work/pe"
check 'PE32+ optional header' grep -Eq 'Magic[[:space:]]+020b' "$work/pe"
check 'EFI application subsystem' grep -Eq 'Subsystem[[:space:]]+0*0a[[:space:]]+\(EFI application\)' "$work/pe"
check 'nonzero entry point' grep -Eq 'AddressOfEntryPoint[[:space:]]+0*[1-9a-fA-F][0-9a-fA-F]*' "$work/pe"
if grep -q 'DLL Name:' "$work/pe"; then
    echo 'ERROR: EFI loader imports a DLL' >&2
    exit 1
fi
# The ELF aggregate was already linked with fatal warnings and verified
# to have zero undefined symbols. PE linkers may print artificial section
# boundary symbols as undefined in the COFF symbol table, regardless of
# the executable import table. Record them for diagnostics, not as imports.
check 'closed ELF aggregate' test ! -s "$work/imports"
"${NM:-nm}" -u "$image" > "$work/pe-symbols"
"${OBJDUMP:-objdump}" -h "$image" > "$work/sections"
# Do not require a DIR64 relocation in fully position-independent code.
# When the linked ELF uses absolute pointers, verify that the PE exposes
# firmware base relocations rather than silently accepting fixed addresses.
"$readelf" -rW "$work/loader.elf" > "$work/relocations"
if grep -Eq '[[:space:]]R_X86_64_64[[:space:]]' "$work/relocations"; then
    check 'absolute pointer base relocations' grep -Eq 'DIR64' "$work/pe"
    check 'relocation section' grep -Eq '[[:space:]][.]reloc[[:space:]]' "$work/sections"
    check 'nonempty relocation directory' grep -Eq 'Entry 5[[:space:]]+0*[1-9a-fA-F][0-9a-fA-F]*[[:space:]]+0*[1-9a-fA-F][0-9a-fA-F]*[[:space:]]+Base Relocation Directory' "$work/pe"
fi
if [ -n "${AMD64_BMAKE_EFI_EXPORT_DIR:-}" ]; then
    mkdir "$AMD64_BMAKE_EFI_EXPORT_DIR"
    cp "$image" "$work/pe" "$work/sections" "$AMD64_BMAKE_EFI_EXPORT_DIR/"
fi
if [ "${AMD64_BMAKE_EFI_PROFILE:-development}" = installed ]; then
    echo "PASS: native PE32+ installed SATA selector loader/IPC$payload (build only, not a released image)"
else
    echo "PASS: real NetBSD memory functions and NBMake native PE32+ EFI loader/IPC$payload (build only)"
fi
