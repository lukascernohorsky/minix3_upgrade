#!/bin/sh
# Build the actual freestanding EFI loader, not a probe or installer.
set -eu
[ "$#" = 2 ] || { echo "usage: $0 NBMAKE SDK" >&2; exit 2; }
nbmake=$(realpath "$1")
sdk=$(cd "$2/ELF64" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
arch=$root/minix/kernel/arch/x86_64
loader=$arch/bootloader
cc=${CC:-cc}; ld=${LD:-ld}; readelf=${READELF:-readelf}
builtin=$("$cc" -print-file-name=include)
payload=$(awk '$1=="#define" && $2=="MINIX_IPC_CONFIG_PAYLOAD_BYTES" {print $3}' "$sdk/minix/ipc_abi_config.h")
case "$payload" in 56|120) ;; *) exit 2;; esac
cppflags="-D__NetBSD__ -D__minix -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ -nostdinc -I$sdk -isystem $builtin -I$root/minix -I$arch/include -I$arch -I$loader -I$root/sys -I$root/sys/external/bsd/gnu-efi/dist/inc -DGNU_EFI_USE_MS_ABI -DMINIX_AMD64_EFI_SEPARATE_SERIAL"
cflags="-m64 -std=gnu99 -fshort-wchar -ffreestanding -fpie -fvisibility=hidden -fno-ident -fno-builtin -fno-stack-protector -U_FORTIFY_SOURCE -mno-red-zone -mgeneral-regs-only -fno-asynchronous-unwind-tables -O2 -Werror"
"$nbmake" -r -C "$work" -f "$loader/Makefile.efi" SRCTOP="$root" \
    CC="$cc" LD="$ld" NM="${NM:-nm}" READELF="$readelf" CPPFLAGS="$cppflags" CFLAGS="$cflags" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
image="$work/BOOTX64.EFI"
"${OBJDUMP:-objdump}" -p "$image" > "$work/pe"
grep -Fq 'file format pei-x86-64' "$work/pe"
grep -Eq 'Magic[[:space:]]+020b' "$work/pe"
grep -Eq 'Subsystem[[:space:]]+0000000a[[:space:]]+\(EFI application\)' "$work/pe"
grep -Eq 'AddressOfEntryPoint[[:space:]]+0*[1-9a-fA-F][0-9a-fA-F]*' "$work/pe"
if grep -q 'DLL Name:' "$work/pe"; then exit 1; fi
"${NM:-nm}" -u "$image" > "$work/imports"
awk '$2 !~ /^(___tls_end__|___tls_start__|__data_end__|__data_start__|__end__)$/{bad=1} END{exit bad}' "$work/imports"
"${OBJDUMP:-objdump}" -h "$image" > "$work/sections"
# PE relocation directory must exist to support firmware placement.
grep -Eq "DIR64" "$work/pe"
grep -Eq '[[:space:]][.]reloc[[:space:]]' "$work/sections"
if [ -n "${AMD64_BMAKE_EFI_EXPORT_DIR:-}" ]; then
    mkdir "$AMD64_BMAKE_EFI_EXPORT_DIR"
    cp "$image" "$work/pe" "$work/sections" "$AMD64_BMAKE_EFI_EXPORT_DIR/"
fi
echo "PASS: real NetBSD memory functions and NBMake native PE32+ EFI loader/IPC$payload (build only)"
